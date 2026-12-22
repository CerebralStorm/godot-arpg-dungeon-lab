#[compute]
#version 450
// Records which coarser probes each probe can see, and which probes sit inside a
// wall. Geometry is static, so this runs only when the volume or the level changes.
#include "common.glslinc"
#include "probe_buffers.glslinc"
layout(local_size_x = 64) in;

void main() {
	int level = pass_data.cascade.x;
	ivec3 grid = grid_at(level);
	int index = int(gl_GlobalInvocationID.x);
	if (index >= grid.x * grid.y * grid.z) return;
	vec3 position = probe_position(probe_at(index, grid), level);
	uint mask = 0u;
	int faces_from_behind = 0;
	for (int face = 0; face < FACES; ++face) {
		Hit hit = trace(position, face_direction(face), NO_HIT, false);
		faces_from_behind += int(hit.triangle >= 0 && hit.from_behind);
	}
	if (faces_from_behind >= 4) mask |= INSIDE_WALL;
	if (level + 1 < int(frame.grid.w)) {
		ivec3 corner;
		vec3 blend;
		surrounding_probes(position, level + 1, corner, blend);
		for (int neighbor = 0; neighbor < 8; ++neighbor) {
			ivec3 above = min(corner + corner_offset(neighbor), grid_at(level + 1) - 1);
			if (!is_blocked(position, probe_position(above, level + 1))) mask |= 1u << neighbor;
		}
	}
	links[first_probe(level) + index] = mask;
}
