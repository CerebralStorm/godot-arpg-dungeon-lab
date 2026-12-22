class_name RadianceWorld3D
extends Node
## Connects a level to the lighting effect: walls and floors once, emitters every frame.

## The same effect resource that is in the camera's or WorldEnvironment's Compositor.
@export var effect: RadianceCascadesEffect
## Every visible mesh below this node blocks and bounces light.
@export var geometry_root: Node3D


func _ready() -> void:
	rebuild_geometry()


func _process(_delta: float) -> void:
	RenderingServer.global_shader_parameter_set(&"radiance_intensity", effect.active_intensity())
	effect.submit_emitters(_pack_emitters())


func _exit_tree() -> void:
	RenderingServer.global_shader_parameter_set(&"radiance_intensity", -1.0)


## Call after the level changes. It walks every triangle, so avoid doing it mid-fight.
func rebuild_geometry() -> void:
	var instances: Array[MeshInstance3D] = []
	for node: Node in geometry_root.find_children("*", "MeshInstance3D", true, false):
		var instance := node as MeshInstance3D
		if instance.mesh and instance.is_visible_in_tree():
			instances.append(instance)
	var bvh := RadianceBVH.new()
	bvh.build(instances)
	effect.submit_geometry(bvh)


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
	var eye := get_viewport().get_camera_3d().global_position
	emitters.sort_custom(
		func(a: RadianceEmitter3D, b: RadianceEmitter3D) -> bool:
			return eye.distance_squared_to(a.global_position) < eye.distance_squared_to(b.global_position)
	)
	emitters.resize(RadianceGPU.MAX_EMITTERS)
