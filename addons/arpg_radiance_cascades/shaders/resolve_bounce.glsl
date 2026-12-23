#[compute]
#version 450
// Folds cascade 0 into six directional averages per probe and eases them in over time.
#include "common.glslinc"
#include "probe_buffers.glslinc"
layout(local_size_x = 64) in;

void main() {
	ivec3 grid = grid_at(0);
	int index = int(gl_GlobalInvocationID.x);
	if (index >= grid.x * grid.y * grid.z) return;
	int ray_count = BASE_DIRECTIONS.x * BASE_DIRECTIONS.y;
	ivec3 probe = probe_at(index, grid);
	// Probes that just came into the volume have no history to ease from.
	ivec3 before = probe + ivec3(frame.moved.xyz);
	bool known = all(greaterThanEqual(before, ivec3(0))) && all(lessThan(before, grid));
	for (int face = 0; face < FACES; ++face) {
		vec4 total = vec4(0.0);
		float total_weight = 0.0;
		for (int ray = 0; ray < ray_count; ++ray) {
			ivec2 cell = ivec2(ray % BASE_DIRECTIONS.x, ray / BASE_DIRECTIONS.x);
			float weight = max(dot(ray_direction(cell, BASE_DIRECTIONS), face_direction(face)), 0.0);
			total += unpack_light(radiance[index * ray_count + ray]) * weight;
			total_weight += weight;
		}
		vec4 light = total / total_weight;
		if (known) light = mix(bounce_last_time(probe, face), light, frame.transport.y);
		bounce_after[index * FACES + face] = pack_light(light.rgb, light.a);
	}
}
