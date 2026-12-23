class_name RadianceGeometry
extends RefCounted
## Everything that blocks light, packed for the GPU: the shapes in use, and a tree
## over the places where they stand.

const FLOATS_PER_NODE := 8
const FLOATS_PER_TRIANGLE := 12


class Placement:
	var mesh: Mesh
	var transform: Transform3D
	var albedo: Color

	func _init(placed_mesh: Mesh, at: Transform3D, color: Color) -> void:
		mesh = placed_mesh
		transform = at
		albedo = color


## Nodes and triangles of every shape, one shape after another.
var shape_nodes := PackedFloat32Array()
var triangles := PackedFloat32Array()
## Tree over all placements. Each leaf is one placement.
var nodes := PackedFloat32Array()
## Per placement: world to shape and shape to world, three rows each; first node, last
## node and first triangle of its shape, smallest scale; albedo, 0.
var placements := PackedFloat32Array()


## Every placed mesh needs a finished shape.
func _init(placed: Array[Placement], shapes: Dictionary[Mesh, RadianceShape]) -> void:
	var ranges: Dictionary[Mesh, Vector3i] = {}
	for mesh: Mesh in shapes:
		var first := shape_nodes.size() / FLOATS_PER_NODE
		var triangle := triangles.size() / FLOATS_PER_TRIANGLE
		shape_nodes.append_array(shapes[mesh].nodes)
		triangles.append_array(shapes[mesh].triangles)
		ranges[mesh] = Vector3i(first, shape_nodes.size() / FLOATS_PER_NODE, triangle)
	var solid: Array[Placement] = []
	var boxes: Array[AABB] = []
	for placement: Placement in placed:
		if not shapes[placement.mesh].nodes.is_empty():
			solid.append(placement)
			boxes.append(placement.transform * shapes[placement.mesh].bounds())
	var tree := RadianceTree.new(boxes, 1)
	nodes = tree.nodes
	for index: int in tree.order:
		_add(solid[index], ranges[solid[index].mesh])


func _add(placement: Placement, shape: Vector3i) -> void:
	_add_rows(placement.transform.affine_inverse())
	_add_rows(placement.transform)
	var scales := placement.transform.basis.get_scale().abs()
	placements.append_array([
		shape.x, shape.y, shape.z, scales[scales.min_axis_index()],
		placement.albedo.r, placement.albedo.g, placement.albedo.b, 0.0,
	])


func _add_rows(matrix: Transform3D) -> void:
	for row: int in 3:
		placements.append_array([
			matrix.basis.x[row], matrix.basis.y[row], matrix.basis.z[row], matrix.origin[row],
		])
