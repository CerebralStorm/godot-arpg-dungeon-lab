class_name RadianceWorld3D
extends Node
## Connects a level to the lighting effect: walls and floors once, emitters every frame.

## Set on a node to choose the color of the light its meshes bounce.
const ALBEDO_META := &"radiance_albedo"
const DEFAULT_ALBEDO := Color(0.35, 0.35, 0.35)

## The same effect resource that is in the camera's or WorldEnvironment's Compositor.
@export var effect: RadianceCascadesEffect
## Every visible mesh below this node that casts shadows blocks and bounces light.
@export var geometry_root: Node3D
## Copies in a MultiMesh smaller than this do not block light, in meters.
@export_range(0.0, 4.0, 0.05) var smallest_copy := 0.4

var _placed: Array[RadianceGeometry.Placement] = []
var _shapes: Dictionary[Mesh, RadianceShape] = {}
var _waiting: Array[Mesh] = []
var _reading: Array[RadianceShape] = []
## Running worker tasks, each with the shape it prepares, or null when it packs the level.
var _tasks: Dictionary[int, RadianceShape] = {}
var _is_outdated := false


func _ready() -> void:
	if not effect or not geometry_root:
		push_error("%s does nothing yet: set its Effect and Geometry Root before the scene starts." % name)
		set_process(false)
		return
	rebuild_geometry()


func _process(_delta: float) -> void:
	if is_preparing():
		_prepare_next()
	effect.submit_emitters(_pack_emitters())
	RenderingServer.global_shader_parameter_set(&"radiance_intensity", effect.active_intensity())


func _exit_tree() -> void:
	for task: int in _tasks:
		WorkerThreadPool.wait_for_task_completion(task)
	_tasks.clear()
	RenderingServer.global_shader_parameter_set(&"radiance_intensity", -1.0)


## Call after the level changes. New meshes are prepared in the background, and the
## change takes effect once all of them are ready. Meshes seen before cost nothing.
func rebuild_geometry() -> void:
	# A worker may still be packing the old list.
	_placed = []
	for node: Node in geometry_root.find_children("*", "GeometryInstance3D", true, false):
		var instance := node as GeometryInstance3D
		if _blocks_light(instance):
			_place(instance)
	_queue_shapes()
	_is_outdated = true


## True while a change to the level is being prepared, for example to hold a loading screen.
func is_preparing() -> bool:
	return _is_outdated or not _tasks.is_empty()


func _blocks_light(instance: GeometryInstance3D) -> bool:
	return (
		instance.is_visible_in_tree()
		and instance.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		and not RadianceMaterial.is_cutout(instance.material_override)
	)


func _place(instance: GeometryInstance3D) -> void:
	var single := instance as MeshInstance3D
	var many := instance as MultiMeshInstance3D
	if single and single.mesh:
		var color := _bounce_color(single, single.get_active_material(0))
		_placed.append(RadianceGeometry.Placement.new(single.mesh, single.global_transform, color))
	elif many and many.multimesh and many.multimesh.mesh:
		var batch := many.multimesh
		var material := many.material_override
		var color := _bounce_color(many, material if material else batch.mesh.surface_get_material(0))
		var size := batch.mesh.get_aabb().get_longest_axis_size()
		var count := batch.visible_instance_count if batch.visible_instance_count >= 0 else batch.instance_count
		for index: int in count:
			var place := many.global_transform * batch.get_instance_transform(index)
			if size * place.basis.x.length() >= smallest_copy:
				_placed.append(RadianceGeometry.Placement.new(batch.mesh, place, color))


func _bounce_color(node: Node, material: Material) -> Color:
	var color := DEFAULT_ALBEDO
	if node.has_meta(ALBEDO_META):
		color = node.get_meta(ALBEDO_META)
	elif material is BaseMaterial3D:
		color = (material as BaseMaterial3D).albedo_color
	return color.srgb_to_linear()


## Forgets shapes the level no longer uses and queues the ones it lacks.
func _queue_shapes() -> void:
	var used: Dictionary[Mesh, bool] = {}
	for placement: RadianceGeometry.Placement in _placed:
		used[placement.mesh] = true
	for mesh: Mesh in _shapes.keys():
		if not used.has(mesh):
			_shapes.erase(mesh)
	_waiting.clear()
	for mesh: Mesh in used:
		if not _shapes.has(mesh):
			_waiting.append(mesh)


## Starts reading one mesh per frame, which only the main thread may do. Workers do the rest.
func _prepare_next() -> void:
	if not _waiting.is_empty():
		var mesh: Mesh = _waiting.pop_back()
		_shapes[mesh] = RadianceShape.new(mesh)
		_reading.append(_shapes[mesh])
	for shape: RadianceShape in _reading.filter(func(shape: RadianceShape) -> bool: return shape.is_read()):
		_reading.erase(shape)
		_tasks[WorkerThreadPool.add_task(shape.prepare)] = shape
	for task: int in _tasks.keys():
		if WorkerThreadPool.is_task_completed(task):
			WorkerThreadPool.wait_for_task_completion(task)
			_tasks.erase(task)
	if _is_outdated and _waiting.is_empty() and _reading.is_empty() and _tasks.is_empty():
		_is_outdated = false
		_tasks[WorkerThreadPool.add_task(_submit.bind(_placed, _shapes.duplicate()))] = null


func _submit(placed: Array[RadianceGeometry.Placement], shapes: Dictionary[Mesh, RadianceShape]) -> void:
	effect.submit_geometry(RadianceGeometry.new(placed, shapes))


func _pack_emitters() -> PackedFloat32Array:
	var lit: Array[RadianceEmitter3D] = []
	for node: Node in get_tree().get_nodes_in_group(RadianceEmitter3D.GROUP):
		var emitter := node as RadianceEmitter3D
		if emitter.is_lit():
			lit.append(emitter)
	if lit.size() > RadianceGPU.MAX_EMITTERS:
		_keep_nearest(lit)
	var data := PackedFloat32Array()
	data.resize(lit.size() * RadianceEmitter3D.FLOATS_PER_EMITTER)
	for index: int in lit.size():
		lit[index].pack_into(data, index * RadianceEmitter3D.FLOATS_PER_EMITTER)
	return data


func _keep_nearest(emitters: Array[RadianceEmitter3D]) -> void:
	var camera := get_viewport().get_camera_3d()
	if camera:
		var eye := camera.global_position
		emitters.sort_custom(
			func(a: RadianceEmitter3D, b: RadianceEmitter3D) -> bool:
				return eye.distance_squared_to(a.global_position) < eye.distance_squared_to(b.global_position)
		)
	emitters.resize(RadianceGPU.MAX_EMITTERS)
