#[compute]
#version 450
// Writes the distance to the nearest surface, and its color, into the voxels around
// the camera. Runs only for voxels that came into the volume or whose level changed.
#include "common.glslinc"
layout(local_size_x = 4, local_size_y = 4, local_size_z = 4) in;
layout(set = 1, binding = 0, rgba8) uniform writeonly image3D field_image;
layout(set = 1, binding = 1, rgba16f) uniform writeonly image3D memory;

// First image layer to look at, and whether to redo voxels that were already known.
layout(push_constant, std430) uniform Pass { ivec4 layer_redo; } pass_data;

float box_distance(Node box, vec3 point) {
	return length(max(max(box.low_leaf.xyz - point, point - box.high_skip.xyz), 0.0));
}

// Distance from the origin to a triangle, by its face or else its nearest edge.
float triangle_distance(vec3 a, vec3 b, vec3 c) {
	vec3 ab = b - a;
	vec3 bc = c - b;
	vec3 ca = a - c;
	vec3 normal = cross(ab, bc);
	bool above_face = dot(cross(ab, normal), a) >= 0.0 && dot(cross(bc, normal), b) >= 0.0
			&& dot(cross(ca, normal), c) >= 0.0;
	if (above_face) return abs(dot(normal, a)) / max(length(normal), 1e-12);
	vec3 on_ab = a + ab * clamp(-dot(a, ab) / max(dot(ab, ab), 1e-12), 0.0, 1.0);
	vec3 on_bc = b + bc * clamp(-dot(b, bc) / max(dot(bc, bc), 1e-12), 0.0, 1.0);
	vec3 on_ca = c + ca * clamp(-dot(c, ca) / max(dot(ca, ca), 1e-12), 0.0, 1.0);
	return sqrt(min(dot(on_ab, on_ab), min(dot(on_bc, on_bc), dot(on_ca, on_ca))));
}

void search_shape(int index, vec3 point, inout float nearest, inout int nearest_placement) {
	Placement placement = placements[index];
	vec3 local = to_space(placement.to_shape, vec4(point, 1.0));
	int first_node = int(placement.range.x);
	int node = first_node;
	while (node < int(placement.range.y)) {
		Node box = shape_nodes[node];
		// A stretched shape is never closer than its smallest scale allows.
		if (box_distance(box, local) * placement.range.w >= nearest) {
			node = first_node + int(box.high_skip.w);
			continue;
		}
		int leaf = int(box.low_leaf.w);
		int start = int(placement.range.z) + (leaf >> 3);
		for (int triangle = start; triangle < start + (leaf & 7); ++triangle) {
			Triangle candidate = triangles[triangle];
			vec3 a = to_space(placement.to_world, vec4(candidate.corner.xyz, 1.0)) - point;
			vec3 b = a + to_space(placement.to_world, vec4(candidate.first.xyz, 0.0));
			vec3 c = a + to_space(placement.to_world, vec4(candidate.second.xyz, 0.0));
			float reach = triangle_distance(a, b, c);
			if (reach < nearest) {
				nearest = reach;
				nearest_placement = index;
			}
		}
		node++;
	}
}

void main() {
	ivec3 size = ivec3(frame.grid) * VOXELS_PER_PROBE;
	// The image wraps around, so voxels keep their place while the volume moves.
	ivec3 texel = ivec3(gl_GlobalInvocationID) + ivec3(0, 0, pass_data.layer_redo.x);
	ivec3 corner = ivec3(round(frame.volume_corner / frame.probe_spacing)) * VOXELS_PER_PROBE;
	ivec3 voxel = ((texel - corner) % size + size) % size;
	ivec3 before = voxel + ivec3(frame.moved) * VOXELS_PER_PROBE;
	bool known = all(greaterThanEqual(before, ivec3(0))) && all(lessThan(before, size));
	if (known && pass_data.layer_redo.y == 0) return;
	vec3 point = frame.volume_corner + (vec3(voxel) + 0.5) * voxel_size();
	float nearest = FIELD_REACH;
	int nearest_placement = -1;
	int node = 0;
	while (node < int(frame.node_count)) {
		Node box = nodes[node];
		if (box_distance(box, point) >= nearest) {
			node = int(box.high_skip.w);
			continue;
		}
		int leaf = int(box.low_leaf.w);
		if (leaf != 0) search_shape(leaf >> 3, point, nearest, nearest_placement);
		node++;
	}
	vec3 albedo = nearest_placement < 0 ? vec3(0.0) : placements[nearest_placement].albedo.rgb;
	imageStore(memory, texel, vec4(0.0));
	imageStore(field_image, texel, vec4(albedo, nearest / FIELD_REACH));
}
