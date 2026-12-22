class_name RadianceTree
extends RefCounted
## Sorts boxes into a tree that compute shaders walk without a stack: nodes are
## stored parent first, each with the index to skip to on a miss.
## Adapted from gomezzz/godot-3d-radiance-cascades (MIT, see LICENSE).

const BINS := 12

## Per node: lower corner, leaf code; upper corner, skip index.
## The leaf code is first position in `order` * 8 + box count, or 0 for a branch.
var nodes := PackedFloat32Array()
## Box indices in the order the leaves refer to them.
var order := PackedInt32Array()

var _boxes: Array[AABB]
var _leaf_size: int


func _init(boxes: Array[AABB], leaf_size: int) -> void:
	_boxes = boxes
	_leaf_size = leaf_size
	if not boxes.is_empty():
		_add_node(PackedInt32Array(range(boxes.size())))


func _add_node(members: PackedInt32Array) -> void:
	var bounds := _boxes[members[0]]
	for member: int in members:
		bounds = bounds.merge(_boxes[member])
	var base := nodes.size()
	var low := bounds.position
	var high := bounds.end
	nodes.append_array([low.x, low.y, low.z, 0.0, high.x, high.y, high.z, 0.0])
	if members.size() <= _leaf_size:
		nodes[base + 3] = order.size() * 8 + members.size()
		order.append_array(members)
	else:
		for half: PackedInt32Array in _split(members):
			_add_node(half)
	nodes[base + 7] = nodes.size() / 8


## Splits where the surface-area cost is lowest over all three axes.
func _split(members: PackedInt32Array) -> Array[PackedInt32Array]:
	var centers := AABB(_boxes[members[0]].get_center(), Vector3.ZERO)
	for member: int in members:
		centers = centers.expand(_boxes[member].get_center())
	var best_cost := INF
	var best_axis := -1
	var best_edge := 0.0
	for axis: int in 3:
		if centers.size[axis] < 0.0001:
			continue
		var bin_size := centers.size[axis] / BINS
		var costs := _edge_costs(members, axis, centers.position[axis], bin_size)
		for edge: int in range(1, BINS):
			if costs[edge] < best_cost:
				best_cost = costs[edge]
				best_axis = axis
				best_edge = centers.position[axis] + bin_size * edge
	var halves: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array()]
	if best_axis >= 0:
		for member: int in members:
			halves[int(_boxes[member].get_center()[best_axis] >= best_edge)].append(member)
	if halves[0].is_empty() or halves[1].is_empty():
		var middle := members.size() / 2
		return [members.slice(0, middle), members.slice(middle)]
	return halves


## Cost of splitting at each edge between bins, from boxes sorted into bins once.
func _edge_costs(members: PackedInt32Array, axis: int, low: float, bin_size: float) -> PackedFloat32Array:
	var bounds: Array[AABB] = []
	bounds.resize(BINS)
	var counts := PackedInt32Array()
	counts.resize(BINS)
	for member: int in members:
		var box := _boxes[member]
		var bin := mini(int((box.get_center()[axis] - low) / bin_size), BINS - 1)
		bounds[bin] = bounds[bin].merge(box) if counts[bin] > 0 else box
		counts[bin] += 1
	var costs := PackedFloat32Array()
	costs.resize(BINS + 1)
	for bins: Array in [range(BINS), range(BINS - 1, -1, -1)]:
		var is_upward: bool = bins[0] == 0
		var box := AABB()
		var count := 0
		for bin: int in bins:
			if counts[bin] > 0:
				box = box.merge(bounds[bin]) if count > 0 else bounds[bin]
				count += counts[bin]
			costs[bin + int(is_upward)] += _half_area(box) * count
	return costs


func _half_area(box: AABB) -> float:
	return box.size.x * box.size.y + box.size.y * box.size.z + box.size.z * box.size.x
