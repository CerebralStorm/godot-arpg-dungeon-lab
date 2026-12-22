class_name RadianceBVH
extends RefCounted
## Flattens static meshes into a triangle tree that compute shaders walk without
## a stack: nodes are stored parent first, each with the index to skip to on a miss.
## Adapted from gomezzz/godot-3d-radiance-cascades (MIT, see LICENSE).

## Set on a MeshInstance3D to choose the color of the light it bounces.
const ALBEDO_META := &"radiance_albedo"
const DEFAULT_ALBEDO := Color(0.35, 0.35, 0.35)
const LEAF_TRIANGLES := 4
const BINS := 8

## Per node: lower corner, leaf code; upper corner, skip index.
## The leaf code is first triangle * 8 + triangle count, or 0 for a branch.
var nodes := PackedFloat32Array()
## Per triangle: corner, red; first edge, green; second edge, blue.
var triangles := PackedFloat32Array()

var _corners := PackedVector3Array()
var _albedos := PackedColorArray()
var _bounds: Array[AABB] = []
var _centers := PackedVector3Array()


func build(instances: Array[MeshInstance3D]) -> void:
	for instance: MeshInstance3D in instances:
		_add_mesh(instance)
	if not _centers.is_empty():
		_add_node(PackedInt32Array(range(_centers.size())))


func _add_mesh(instance: MeshInstance3D) -> void:
	var albedo := _bounce_color(instance).srgb_to_linear()
	var faces := instance.mesh.get_faces()
	for index: int in range(0, faces.size(), 3):
		var a := instance.global_transform * faces[index]
		var b := instance.global_transform * faces[index + 1]
		var c := instance.global_transform * faces[index + 2]
		if (b - a).cross(c - a).length_squared() < 1e-12:
			continue
		_corners.append_array([a, b, c])
		_albedos.append(albedo)
		_bounds.append(AABB(a, Vector3.ZERO).expand(b).expand(c).grow(0.0001))
		_centers.append((a + b + c) / 3.0)


func _bounce_color(instance: MeshInstance3D) -> Color:
	if instance.has_meta(ALBEDO_META):
		var chosen: Color = instance.get_meta(ALBEDO_META)
		return chosen
	var material := instance.get_active_material(0) as BaseMaterial3D
	return material.albedo_color if material else DEFAULT_ALBEDO


func _add_node(members: PackedInt32Array) -> void:
	var bounds := _bounds[members[0]]
	for member: int in members:
		bounds = bounds.merge(_bounds[member])
	var base := nodes.size()
	var low := bounds.position
	var high := bounds.end
	nodes.append_array([low.x, low.y, low.z, 0.0, high.x, high.y, high.z, 0.0])
	if members.size() <= LEAF_TRIANGLES:
		nodes[base + 3] = triangles.size() / 12 * 8 + members.size()
		for member: int in members:
			_add_triangle(member)
	else:
		var split := _split(members)
		_add_node(members.slice(0, split))
		_add_node(members.slice(split))
	nodes[base + 7] = nodes.size() / 8


func _add_triangle(member: int) -> void:
	var corner := _corners[member * 3]
	var first := _corners[member * 3 + 1] - corner
	var second := _corners[member * 3 + 2] - corner
	var albedo := _albedos[member]
	triangles.append_array([
		corner.x, corner.y, corner.z, albedo.r,
		first.x, first.y, first.z, albedo.g,
		second.x, second.y, second.z, albedo.b,
	])


## Reorders members around the cheapest surface-area split and returns its position.
func _split(members: PackedInt32Array) -> int:
	var centers := AABB(_centers[members[0]], Vector3.ZERO)
	for member: int in members:
		centers = centers.expand(_centers[member])
	var best_cost := INF
	var best_axis := 0
	var best_edge := 0.0
	for axis: int in 3:
		if centers.size[axis] < 0.0001:
			continue
		for bin: int in range(1, BINS):
			var edge := centers.position[axis] + centers.size[axis] * bin / BINS
			var cost := _split_cost(members, axis, edge)
			if cost < best_cost:
				best_cost = cost
				best_axis = axis
				best_edge = edge
	var left := PackedInt32Array()
	var right := PackedInt32Array()
	for member: int in members:
		if _centers[member][best_axis] < best_edge:
			left.append(member)
		else:
			right.append(member)
	if left.is_empty() or right.is_empty():
		return members.size() / 2
	for index: int in members.size():
		members[index] = left[index] if index < left.size() else right[index - left.size()]
	return left.size()


func _split_cost(members: PackedInt32Array, axis: int, edge: float) -> float:
	var sides: Array[AABB] = [AABB(), AABB()]
	var counts := PackedInt32Array([0, 0])
	for member: int in members:
		var side := 0 if _centers[member][axis] < edge else 1
		sides[side] = sides[side].merge(_bounds[member]) if counts[side] > 0 else _bounds[member]
		counts[side] += 1
	if counts[0] == 0 or counts[1] == 0:
		return INF
	return _half_area(sides[0]) * counts[0] + _half_area(sides[1]) * counts[1]


func _half_area(box: AABB) -> float:
	return box.size.x * box.size.y + box.size.y * box.size.z + box.size.z * box.size.x
