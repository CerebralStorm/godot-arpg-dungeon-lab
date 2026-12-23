#[compute]
#version 450
// Notes which spells each cascade 0 probe can see, one bit per spell. Rays use the
// probes around the point they hit instead of casting shadow rays of their own.
#include "common.glslinc"
#include "field.glslinc"
#include "probe_buffers.glslinc"
layout(local_size_x = 64) in;

void main() {
	ivec3 grid = grid_at(0);
	int index = int(gl_GlobalInvocationID.x);
	if (index >= grid.x * grid.y * grid.z) return;
	vec3 position = probe_position(probe_at(index, grid), 0);
	uvec2 bits = uvec2(0u);
	bool inside = (links[index] & INSIDE_WALL) != 0u;
	for (int i = 0; i < int(frame.emitter_count) && !inside; ++i) {
		vec3 target = nearest_emitter_point(emitters[i], position);
		if (distance(position, target) >= emitters[i].end_range.w + frame.probe_spacing) continue;
		if (!is_far_blocked(position, target)) bits[i >> 5] |= 1u << (i & 31);
	}
	seen[index] = bits;
}
