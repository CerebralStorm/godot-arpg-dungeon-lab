class_name RadianceShape
extends RefCounted
## One mesh, simplified and sorted for tracing. Every copy of the mesh shares it.

## Godot's own estimate, in meters, of how far a simplified mesh may stray. The true
## distance is far smaller: it stays within SURFACE_GAP in common.glslinc.
const LARGEST_ERROR := 0.2
const LEAF_TRIANGLES := 4

var nodes := PackedFloat32Array()
## Per triangle: corner, first edge, second edge, each padded to four floats.
var triangles := PackedFloat32Array()

var _surfaces: Array[RadianceSurface] = []


## Only starts reading the mesh, which must happen on the main thread. Call prepare() once is_read().
func _init(mesh: Mesh) -> void:
	for surface: int in mesh.get_surface_count():
		# Leaves on see-through cards would block light as solid cards.
		if _has_triangles(mesh, surface) and not RadianceMaterial.is_cutout(mesh.surface_get_material(surface)):
			_surfaces.append(RadianceSurface.new(mesh, surface))


func is_read() -> bool:
	return _surfaces.all(func(surface: RadianceSurface) -> bool: return surface.is_read())


## Does the slow part. Runs on any thread.
func prepare() -> void:
	var corners := PackedVector3Array()
	for surface: RadianceSurface in _surfaces:
		corners.append_array(_simplified_corners(surface.arrays()))
	_surfaces.clear()
	var boxes: Array[AABB] = []
	for index: int in range(0, corners.size(), 3):
		var box := AABB(corners[index], Vector3.ZERO)
		boxes.append(box.expand(corners[index + 1]).expand(corners[index + 2]).grow(0.0001))
	var tree := RadianceTree.new(boxes, LEAF_TRIANGLES)
	nodes = tree.nodes
	for triangle: int in tree.order:
		var corner := corners[triangle * 3]
		var first := corners[triangle * 3 + 1] - corner
		var second := corners[triangle * 3 + 2] - corner
		triangles.append_array([
			corner.x, corner.y, corner.z, 0.0,
			first.x, first.y, first.z, 0.0,
			second.x, second.y, second.z, 0.0,
		])


func bounds() -> AABB:
	var low := Vector3(nodes[0], nodes[1], nodes[2])
	return AABB(low, Vector3(nodes[4], nodes[5], nodes[6]) - low)


## Lines and points block no light. Nor does an ImmediateMesh, which is for debug drawing.
static func _has_triangles(mesh: Mesh, surface: int) -> bool:
	var stored := mesh as ArrayMesh
	if stored:
		return stored.surface_get_primitive_type(surface) == Mesh.PRIMITIVE_TRIANGLES
	return not (mesh is ImmediateMesh or mesh is PointMesh)


static func _simplified_corners(source: Array) -> PackedVector3Array:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = source[Mesh.ARRAY_VERTEX]
	arrays[Mesh.ARRAY_INDEX] = source[Mesh.ARRAY_INDEX]
	# Without normals and texture coordinates, corners in the same place become one.
	var tool := SurfaceTool.new()
	tool.create_from_arrays(arrays)
	tool.deindex()
	tool.index()
	var welded := tool.commit_to_arrays()
	var places: PackedVector3Array = welded[Mesh.ARRAY_VERTEX]
	var indices: PackedInt32Array = welded[Mesh.ARRAY_INDEX]
	var simplified := ImporterMesh.new()
	simplified.add_surface(Mesh.PRIMITIVE_TRIANGLES, welded)
	simplified.generate_lods(60.0, 0.0, [])
	for lod: int in simplified.get_surface_lod_count(0):
		if simplified.get_surface_lod_size(0, lod) <= LARGEST_ERROR:
			indices = simplified.get_surface_lod_indices(0, lod)
	var corners := PackedVector3Array()
	for index: int in indices:
		corners.append(places[index])
	return corners
