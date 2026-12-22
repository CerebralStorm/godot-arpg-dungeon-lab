#[compute]
#version 450
// For every second pixel: bounce light from the probes that pixel can see, and one
// bit per spell telling the material shader whether that spell reaches it.
#include "common.glslinc"
#include "probe_buffers.glslinc"
layout(local_size_x = 8, local_size_y = 8) in;
layout(set = 1, binding = 0) uniform sampler2D depth_buffer;
layout(set = 1, binding = 1, rgba16f) uniform writeonly image2D bounce_image;
layout(set = 1, binding = 2, rgba16) uniform writeonly image2D visibility_image;

// World position and distance along the view axis.
vec4 surface_at(ivec2 pixel) {
	pixel = clamp(pixel, ivec2(0), ivec2(frame.screen.zw) - 1);
	vec2 ndc = (vec2(pixel) + 0.5) / frame.screen.zw * 2.0 - 1.0;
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

vec3 bounce_at(vec3 position, vec3 normal) {
	ivec3 grid = grid_at(0);
	vec3 inside = (position - frame.volume.xyz) / frame.volume.w;
	vec3 border = min(inside, vec3(grid) - inside);
	float edge_fade = clamp(min(border.x, border.z) * 0.5, 0.0, 1.0);
	if (edge_fade <= 0.0) return vec3(0.0);
	ivec3 corner;
	vec3 blend;
	surrounding_probes(position, 0, corner, blend);
	vec3 squared = normal * normal;
	vec3 total = vec3(0.0);
	float total_weight = 0.0;
	for (int i = 0; i < 8; ++i) {
		ivec3 offset = corner_offset(i);
		ivec3 probe = corner + offset;
		int index = probe_index(probe, grid);
		vec3 probe_place = probe_position(probe, 0);
		float weight = corner_weight(offset, blend) * in_front(probe_place, position, normal);
		if (weight < 0.01 || (links[index] & INSIDE_WALL) != 0u) continue;
		if (is_blocked(position + normal * 0.03, probe_place)) continue;
		for (int axis = 0; axis < 3; ++axis) {
			int face = axis * 2 + int(normal[axis] < 0.0);
			total += unpack_light(bounce_after[index * FACES + face]).rgb * squared[axis] * weight;
		}
		total_weight += weight;
	}
	return total_weight > 1e-4 ? total / total_weight * edge_fade : vec3(0.0);
}

uvec4 visible_emitters(vec3 position, vec3 normal) {
	uvec4 bits = uvec4(0u);
	for (int i = 0; i < int(frame.moved.w); ++i) {
		Emitter emitter = emitters[i];
		vec3 offset = nearest_emitter_point(emitter, position) - position;
		float reach = length(offset);
		float radius = emitter.start_radius.w;
		if (reach >= emitter.end_range.w || dot(offset, normal) < -radius) continue;
		vec3 target = position + offset * max(1.0 - radius / max(reach, 1e-4), 0.0);
		if (!is_blocked(position + normal * 0.03, target)) bits[i >> 4] |= 1u << (i & 15);
	}
	return bits;
}

void main() {
	ivec2 texel = ivec2(gl_GlobalInvocationID.xy);
	if (any(greaterThanEqual(texel, ivec2(frame.screen.xy)))) return;
	ivec2 pixel = texel * 2;
	if (texelFetch(depth_buffer, min(pixel, ivec2(frame.screen.zw) - 1), 0).r <= 0.0) {
		imageStore(bounce_image, texel, vec4(0.0, 0.0, 0.0, 1e4));
		imageStore(visibility_image, texel, vec4(0.0));
		return;
	}
	vec4 surface = surface_at(pixel);
	vec3 normal = flat_normal(pixel, surface);
	vec3 bounce = bounce_at(surface.xyz, normal);
	imageStore(bounce_image, texel, vec4(bounce, surface.w));
	imageStore(visibility_image, texel, vec4(visible_emitters(surface.xyz, normal)) / 65535.0);
}
