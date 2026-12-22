#[compute]
#version 450
// Traces every ray of one cascade as far as that cascade reaches. A ray that hits
// nothing continues with the light the next cascade gathered, so the coarsest runs first.
#include "common.glslinc"
#include "probe_buffers.glslinc"
layout(local_size_x = 64) in;

// A top-down camera rarely sees what the sky side of a distant ray would light.
const float HIGHEST_FAR_RAY = 0.6;

// Light arriving where a ray lands: every spell the nearby probes can see, plus the
// light that bounced last frame.
vec3 light_at(vec3 position, vec3 normal) {
	ivec3 corner;
	vec3 blend;
	surrounding_probes(position + normal * 0.5 * frame.volume.w, 0, corner, blend);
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
			bounced += bounce_last_time(probe, face) * squared[axis] * weights[i];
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
	return (direct + bounced * frame.transport.x) / total_weight;
}

vec3 light_beyond(vec3 position, int probe, int level, ivec2 cell, ivec2 directions) {
	ivec3 grid = grid_at(level + 1);
	int first = first_ray(level + 1);
	uint mask = links[first_probe(level) + probe];
	ivec3 corner;
	vec3 blend;
	surrounding_probes(position, level + 1, corner, blend);
	vec3 total = vec3(0.0);
	float total_weight = 0.0;
	for (int i = 0; i < 8; ++i) {
		if ((mask & (1u << i)) == 0u) continue;
		ivec3 offset = corner_offset(i);
		float weight = corner_weight(offset, blend);
		int rays = first + probe_index(min(corner + offset, grid - 1), grid) * directions.x * directions.y * 4;
		for (int child = 0; child < 4; ++child) {
			ivec2 child_cell = cell * 2 + ivec2(child & 1, child >> 1);
			total += unpack_light(radiance[rays + child_cell.x + child_cell.y * directions.x * 2]).rgb * weight * 0.25;
		}
		total_weight += weight;
	}
	return total_weight > 1e-4 ? total / total_weight : vec3(0.0);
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
	float reach = min(frame.volume.w * 1.5 * float((2 << level) - 1), frame.transport.z);
	bool inside = (links[first_probe(level) + probe] & INSIDE_WALL) != 0u;
	vec3 light = vec3(0.0);
	if (!inside && (level == 0 || direction.y < HIGHEST_FAR_RAY)) {
		// Starts at the probe, not where the finer cascade stopped. That overlap costs
		// little, and without it rays near a floor would begin underneath it.
		Hit hit = trace(position, direction, reach, false);
		if (hit.triangle < 0) {
			if (level + 1 < int(frame.grid.w)) light = light_beyond(position, probe, level, cell, directions);
		} else if (!hit.from_behind) {
			Triangle surface = triangles[hit.triangle];
			vec3 normal = normalize(cross(surface.second_blue.xyz, surface.first_green.xyz));
			vec3 albedo = vec3(surface.corner_red.w, surface.first_green.w, surface.second_blue.w);
			light = albedo * light_at(position + direction * hit.distance, normal);
		}
	}
	radiance[first_ray(level) + index] = pack_light(light, 0.0);
}
