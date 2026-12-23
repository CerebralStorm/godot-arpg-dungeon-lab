#[compute]
#version 450
// For every second pixel: bounce light from the probes that pixel can see, and the sum
// of all spells that reach it. Materials then do the same small amount of work
// however many spells there are.
#include "common.glslinc"
#include "field.glslinc"
#include "probe_buffers.glslinc"
layout(local_size_x = 8, local_size_y = 8) in;
// Shadows this close, in meters, come from the depth image. It holds everything on
// screen in full detail, characters included.
#define CONTACT_DISTANCE 0.35
#define CONTACT_STEPS 10
// The depth image does not say how thick things are. Leaves should not shade like walls.
#define ASSUMED_THICKNESS 0.12
// Spells that add less than this share of the light at a pixel get no shadow ray there.
#define FAINT_SHARE 0.1
layout(set = 1, binding = 0) uniform sampler2D depth_buffer;
layout(set = 1, binding = 1, rgba16f) uniform writeonly image2D bounce_image;
layout(set = 1, binding = 2, rgba16f) uniform writeonly image2D direct_image;
layout(set = 1, binding = 3, rgba16f) uniform writeonly image2D direction_image;

// World position and distance along the view axis.
vec4 surface_at(ivec2 pixel) {
	pixel = clamp(pixel, ivec2(0), ivec2(frame.full_size) - 1);
	vec2 ndc = (vec2(pixel) + 0.5) / frame.full_size * 2.0 - 1.0;
	// Godot's view projection already matches the reversed depth buffer.
	vec4 world = frame.clip_to_world * vec4(ndc, texelFetch(depth_buffer, pixel, 0).r, 1.0);
	return vec4(world.xyz, 1.0) / world.w;
}

// The unbumped normal. Takes the closer neighbor on each axis, so edges stay sharp.
vec3 flat_normal(ivec2 pixel, vec4 surface) {
	vec4 left = surface_at(pixel - ivec2(1, 0));
	vec4 right = surface_at(pixel + ivec2(1, 0));
	vec4 above = surface_at(pixel - ivec2(0, 1));
	vec4 below = surface_at(pixel + ivec2(0, 1));
	vec3 across = abs(left.w - surface.w) < abs(right.w - surface.w) ? surface.xyz - left.xyz : right.xyz - surface.xyz;
	vec3 down = abs(above.w - surface.w) < abs(below.w - surface.w) ? surface.xyz - above.xyz : below.xyz - surface.xyz;
	return normalize(cross(down, across));
}

// Bounce light, and in alpha how open the surroundings are.
vec4 bounce_at(vec3 position, vec3 normal) {
	ivec3 grid = grid_at(0);
	vec3 inside = (position - frame.volume_corner) / frame.probe_spacing;
	vec3 border = min(inside, vec3(grid) - inside);
	float edge_fade = clamp(min(border.x, border.z) * 0.5, 0.0, 1.0);
	if (edge_fade <= 0.0) return vec4(0.0, 0.0, 0.0, 1.0);
	ivec3 corner;
	vec3 blend;
	surrounding_probes(position, 0, corner, blend);
	float weights[8];
	uint wanted = 0u;
	for (int i = 0; i < 8; ++i) {
		ivec3 offset = corner_offset(i);
		ivec3 probe = corner + offset;
		// Skips probes that barely count, faded so none of them pops in or out.
		float weight = corner_weight(offset, blend) * in_front(probe_position(probe, 0), position, normal);
		weights[i] = max(weight - 0.04, 0.0);
		if (weights[i] > 0.0 && (links[probe_index(probe, grid)] & INSIDE_WALL) == 0u) wanted |= 1u << i;
	}
	vec3 squared = normal * normal;
	vec4 total = vec4(0.0);
	float total_weight = 0.0;
	for (; wanted != 0u; wanted &= wanted - 1u) {
		int i = int(findLSB(wanted));
		ivec3 probe = corner + corner_offset(i);
		if (is_far_blocked(position + normal * voxel_size(), probe_position(probe, 0))) continue;
		int index = probe_index(probe, grid);
		for (int axis = 0; axis < 3; ++axis) {
			int face = axis * 2 + int(normal[axis] < 0.0);
			total += unpack_light(bounce_after[index * FACES + face]) * squared[axis] * weights[i];
		}
		total_weight += weights[i];
	}
	if (total_weight <= 1e-4) return vec4(0.0, 0.0, 0.0, 1.0);
	return mix(vec4(0.0, 0.0, 0.0, 1.0), total / total_weight, edge_fade);
}

// Share of the light that gets past whatever the depth image shows close by. Stops
// halfway to the spell, so a visible fireball does not shade its own light.
float contact_share(vec3 start, vec3 target) {
	vec3 offset = target - start;
	vec3 stride = offset * min(CONTACT_DISTANCE / max(length(offset), 1e-4), 0.5) / float(CONTACT_STEPS);
	float share = 1.0;
	float blocked_before = 0.0;
	for (int i = 1; i <= CONTACT_STEPS; ++i) {
		vec4 clip = frame.world_to_clip * vec4(start + stride * float(i), 1.0);
		vec2 place = clip.xy / clip.w * 0.5 + 0.5;
		if (any(lessThan(place, vec2(0.0))) || any(greaterThanEqual(place, vec2(1.0)))) break;
		float behind = clip.w - surface_at(ivec2(place * frame.full_size)).w;
		// Fades in and out again with depth, since either limit is only a guess.
		float blocked = smoothstep(0.25 * SURFACE_GAP, SURFACE_GAP, behind)
				* (1.0 - smoothstep(0.3 * ASSUMED_THICKNESS, ASSUMED_THICKNESS, behind));
		// A single step behind the edge of something tall is chance, and would show as dots.
		share = min(share, 1.0 - min(blocked, blocked_before));
		blocked_before = blocked;
	}
	return share;
}

// Exact triangles stand in wherever the field does not reach.
float visibility(vec3 position, vec3 normal, vec3 target, float size) {
	vec3 start = position + normal * SURFACE_GAP;
	if (!in_field(position) || !in_field(target)) return float(!is_blocked(start, target));
	float share = visible_share(position + normal * voxel_size(), target, size);
	return share > 0.0 ? share * contact_share(start, target) : 0.0;
}

// Light from one spell as if nothing stood in between, and in `offset` the way to it.
vec3 unshadowed_light(Emitter emitter, vec3 position, vec3 normal, out vec3 offset) {
	offset = nearest_emitter_point(emitter, position) - position;
	float reach = length(offset);
	if (reach >= emitter.end_range.w || dot(offset, normal) < -emitter.start_radius.w) return vec3(0.0);
	return emitter.light.rgb * emitter_falloff(emitter, reach);
}

float strength_of(vec3 light) {
	return dot(light, vec3(0.3, 0.5, 0.2));
}

// Adds up the spells. Their average direction and spread stand in for each of them
// when the material applies its bumps and highlights.
void light_from_spells(vec3 position, vec3 normal, out vec3 light, out vec4 direction_spread) {
	light = vec3(0.0);
	direction_spread = vec4(0.0);
	int count = int(frame.emitter_count);
	vec3 offset;
	float possible = 0.0;
	for (int i = 0; i < count; ++i) {
		possible += strength_of(unshadowed_light(emitters[i], position, normal, offset));
	}
	if (possible <= 0.0) return;
	ivec3 grid = grid_at(0);
	ivec3 probe = ivec3((position - frame.volume_corner) / frame.probe_spacing + 0.5 * normal);
	uvec2 seen_nearby = seen[probe_index(clamp(probe, ivec3(0), grid - 1), grid)];
	float total = 0.0;
	for (int i = 0; i < count; ++i) {
		vec3 arriving = unshadowed_light(emitters[i], position, normal, offset);
		float strength = strength_of(arriving);
		if (strength <= 0.0) continue;
		float size = emitters[i].start_radius.w;
		float reach = max(length(offset), 1e-4);
		// A ray for every spell would cost too much. For faint ones the nearest probe knows enough.
		float share = strength < FAINT_SHARE * possible
				? float((seen_nearby[i >> 5] >> (i & 31)) & 1u)
				: visibility(position, normal, position + offset * max(1.0 - size / reach, 0.0), size);
		light += arriving * share;
		direction_spread += vec4(offset / reach, size / (2.0 * reach)) * strength * share;
		total += strength * share;
	}
	direction_spread /= max(total, 1e-6);
}

// Corners and crevices the probes are too coarse for.
float nearby_openness(vec3 position, vec3 normal) {
	if (!in_field(position + normal * 0.6)) return 1.0;
	float close = field_at(position + normal * 0.25).a / 0.25;
	float wide = field_at(position + normal * 0.6).a / 0.6;
	return clamp(0.5 * (close + wide), 0.0, 1.0);
}

void main() {
	ivec2 texel = ivec2(gl_GlobalInvocationID.xy);
	if (any(greaterThanEqual(texel, ivec2(frame.half_size)))) return;
	ivec2 pixel = texel * 2;
	vec4 bounce = vec4(0.0, 0.0, 0.0, 1.0);
	vec3 direct = vec3(0.0);
	vec4 direction_spread = vec4(0.0);
	float depth = 1e4;
	if (texelFetch(depth_buffer, min(pixel, ivec2(frame.full_size) - 1), 0).r > 0.0) {
		vec4 surface = surface_at(pixel);
		vec3 normal = flat_normal(pixel, surface);
		bounce = bounce_at(surface.xyz, normal);
		bounce.a *= nearby_openness(surface.xyz, normal);
		light_from_spells(surface.xyz, normal, direct, direction_spread);
		depth = surface.w;
	}
	imageStore(bounce_image, texel, vec4(bounce.rgb, depth));
	imageStore(direct_image, texel, vec4(direct, bounce.a));
	imageStore(direction_image, texel, direction_spread);
}
