#[compute]
#version 450
// Traces every ray of one cascade as far as that cascade reaches. A ray that hits
// nothing continues with the light the next cascade gathered, so the coarsest runs first.
#include "common.glslinc"
#include "field.glslinc"
#include "probe_buffers.glslinc"
layout(local_size_x = 64) in;
layout(set = 1, binding = 0) uniform sampler2D screen_light;
layout(set = 1, binding = 1) uniform sampler2D screen_bounce;
// The last light the camera saw at each voxel, and 1 in alpha where it has seen any.
layout(set = 1, binding = 2, rgba16f) uniform image3D memory;

// A top-down camera rarely sees what the sky side of a distant ray would light.
const float HIGHEST_FAR_RAY = 0.6;

// What the last frame showed at this place, and how far that can be trusted.
vec4 light_on_screen(vec3 position, vec3 normal, vec3 albedo) {
	if (frame.has_last_picture == 0.0) return vec4(0.0);
	vec4 clip = frame.last_world_to_clip * vec4(position, 1.0);
	vec2 place = clip.xy / clip.w * 0.5 + 0.5;
	vec2 border = min(place, 1.0 - place);
	if (clip.w <= 0.0 || min(border.x, border.y) <= 0.0) return vec4(0.0);
	ivec2 texel = ivec2(place * vec2(textureSize(screen_light, 0)));
	vec4 shown = texelFetch(screen_light, texel, 0);
	// The picture already holds bounce light. Taking out what a high intensity added to
	// it keeps light from feeding on itself.
	vec3 boost = albedo * texelFetch(screen_bounce, texel, 0).rgb * max(frame.bounce_intensity - 1.0, 0.0);
	shown.rgb = max(shown.rgb - boost, 0.0);
	float trust = smoothstep(0.0, 0.05, min(border.x, border.y));
	// The far side of a thin wall must not pick up the side the camera sees.
	trust *= smoothstep(0.05, 0.3, dot(normal, normalize(frame.last_eye - position)));
	trust *= 1.0 - smoothstep(0.2, 0.4, abs(clip.w - shown.a));
	return vec4(shown.rgb, trust);
}

// Fills in what is off screen from memory. Places a spell shines on are not remembered,
// because its light would stay behind when it moves on.
vec4 light_seen(vec3 position, vec3 normal, vec3 albedo) {
	vec4 shown = light_on_screen(position, normal, albedo);
	ivec3 size = ivec3(frame.grid) * VOXELS_PER_PROBE;
	ivec3 texel = ((ivec3(floor(position / voxel_size())) % size) + size) % size;
	if (shown.a > 0.99) {
		ivec3 probe = ivec3((position - frame.volume_corner) / frame.probe_spacing + 0.5 * normal);
		uvec2 spells = seen[probe_index(clamp(probe, ivec3(0), grid_at(0) - 1), grid_at(0))];
		if ((spells.x | spells.y) == 0u) imageStore(memory, texel, vec4(shown.rgb, 1.0));
		return shown;
	}
	if (frame.has_last_picture == 0.0) return shown;
	vec4 remembered = imageLoad(memory, texel);
	return vec4(mix(remembered.rgb, shown.rgb, shown.a), max(shown.a, remembered.a));
}

// Light arriving where a ray lands: every spell the nearby probes can see, plus the
// light that bounced last frame.
vec3 light_at(vec3 position, vec3 normal) {
	ivec3 corner;
	vec3 blend;
	surrounding_probes(position + normal * 0.5 * frame.probe_spacing, 0, corner, blend);
	vec3 squared = normal * normal;
	vec3 bounced = vec3(0.0);
	float weights[8];
	uvec2 bits[8];
	uvec2 any_bits = uvec2(0u);
	float total_weight = 0.0;
	for (int i = 0; i < 8; ++i) {
		ivec3 offset = corner_offset(i);
		ivec3 probe = corner + offset;
		int index = probe_index(probe, grid_at(0));
		weights[i] = corner_weight(offset, blend) * in_front(probe_position(probe, 0), position, normal);
		if ((links[index] & INSIDE_WALL) != 0u) weights[i] = 0.0;
		if (weights[i] <= 0.0) continue;
		for (int axis = 0; axis < 3; ++axis) {
			int face = axis * 2 + int(normal[axis] < 0.0);
			bounced += bounce_last_time(probe, face).rgb * squared[axis] * weights[i];
		}
		bits[i] = seen[index];
		any_bits |= bits[i];
		total_weight += weights[i];
	}
	if (total_weight <= 1e-4) return vec3(0.0);
	vec3 direct = vec3(0.0);
	for (int word = 0; word < 2; ++word) {
		for (uint left = any_bits[word]; left != 0u; left &= left - 1u) {
			int bit = int(findLSB(left));
			Emitter emitter = emitters[word * 32 + bit];
			vec3 offset = nearest_emitter_point(emitter, position) - position;
			float reach = max(length(offset), 1e-4);
			float cosine = dot(offset, normal) / reach;
			if (cosine <= 0.0) continue;
			float visible = 0.0;
			for (int i = 0; i < 8; ++i) {
				if (weights[i] > 0.0) visible += weights[i] * float((bits[i][word] >> bit) & 1u);
			}
			direct += emitter.light.rgb * emitter_falloff(emitter, reach) * cosine * visible;
		}
	}
	return (direct + bounced * frame.bounce_kept) / total_weight;
}

// Light and openness that the next cascade gathered in this direction.
vec4 light_beyond(vec3 position, int probe, int level, ivec2 cell, ivec2 directions) {
	ivec3 grid = grid_at(level + 1);
	int first = first_ray(level + 1);
	uint mask = links[first_probe(level) + probe];
	ivec3 corner;
	vec3 blend;
	surrounding_probes(position, level + 1, corner, blend);
	vec4 total = vec4(0.0);
	float total_weight = 0.0;
	for (int i = 0; i < 8; ++i) {
		if ((mask & (1u << i)) == 0u) continue;
		ivec3 offset = corner_offset(i);
		float weight = corner_weight(offset, blend);
		int rays = first + probe_index(min(corner + offset, grid - 1), grid) * directions.x * directions.y * 4;
		for (int child = 0; child < 4; ++child) {
			ivec2 child_cell = cell * 2 + ivec2(child & 1, child >> 1);
			total += unpack_light(radiance[rays + child_cell.x + child_cell.y * directions.x * 2]) * weight * 0.25;
		}
		total_weight += weight;
	}
	return total_weight > 1e-4 ? total / total_weight : vec4(0.0, 0.0, 0.0, 1.0);
}

void main() {
	int level = pass_data.cascade.x;
	ivec3 grid = grid_at(level);
	ivec2 directions = BASE_DIRECTIONS << level;
	int direction_count = directions.x * directions.y;
	int index = int(gl_GlobalInvocationID.x);
	if (index >= grid.x * grid.y * grid.z * direction_count) return;
	int probe = index / direction_count;
	ivec2 cell = ivec2(index % direction_count % directions.x, index % direction_count / directions.x);
	vec3 position = probe_position(probe_at(probe, grid), level);
	vec3 direction = ray_direction(cell, directions);
	float reach = min(frame.probe_spacing * 1.5 * float((2 << level) - 1), frame.max_distance);
	bool inside = (links[first_probe(level) + probe] & INSIDE_WALL) != 0u;
	vec4 light = vec4(0.0, 0.0, 0.0, 1.0);
	if (!inside && (level == 0 || direction.y < HIGHEST_FAR_RAY)) {
		// Starts at the probe, not where the finer cascade stopped. That overlap costs
		// little, and without it rays near a floor would begin underneath it.
		float distance = march(position, direction, reach, false);
		if (distance >= reach) {
			if (level + 1 < int(frame.cascade_count)) light = light_beyond(position, probe, level, cell, directions);
		} else {
			vec3 surface = position + direction * distance;
			vec3 normal = field_normal(surface);
			vec3 albedo = field_at(surface).rgb;
			vec4 shown = light_seen(surface, normal, albedo);
			light.rgb = shown.rgb * frame.bounce_kept;
			if (shown.a < 1.0) light.rgb = mix(albedo * light_at(surface, normal), light.rgb, shown.a);
			light.a = min(distance / frame.occlusion_reach, 1.0);
		}
	}
	radiance[first_ray(level) + index] = pack_light(light.rgb, light.a);
}
