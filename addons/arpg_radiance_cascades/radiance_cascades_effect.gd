class_name RadianceCascadesEffect
extends CompositorEffect
## Computes spell visibility and bounce light just before opaque objects are drawn.
## Needs a RadianceWorld3D in the scene, and materials that use radiance.gdshaderinc.

## Brightness of bounce light. Each emitter's energy sets its direct light.
@export_range(0.0, 8.0, 0.01) var intensity := 1.0
## Bounce light is not gathered from farther away than this, in meters.
@export_range(1.0, 60.0, 0.5) var max_distance := 16.0
## Each extra cascade doubles the reach of bounce light.
@export_range(2, 5) var cascade_count := 4
## Share of light lost at every bounce, on top of what the surface absorbs.
@export_range(0.0, 1.0, 0.01) var bounce_falloff := 0.2
## Meters between the finest probes. The lit area is 40 x 12 x 40 probes.
@export_range(0.25, 2.0, 0.05) var probe_spacing := 0.5
## Where the lit area is centered, in meters ahead of the camera.
@export_range(0.0, 60.0, 0.5) var focus_distance := 14.0
## Share of new bounce light mixed in each frame. Lower is steadier but slower.
@export_range(0.05, 1.0, 0.01) var responsiveness := 0.25

var _gpu: RadianceGPU
var _gpu_cascade_count := 0
var _mutex := Mutex.new()
var _emitters := PackedFloat32Array()
var _new_geometry: RadianceBVH
var _geometry: RadianceBVH
var _corner := Vector3i.MAX
var _published: Dictionary[StringName, Texture2DRD] = {}


func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_PRE_OPAQUE
	access_resolved_depth = true


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _gpu:
		RenderingServer.call_on_render_thread(_gpu.free_resources)


## Negative until the first frame has produced something for materials to read.
func active_intensity() -> float:
	return intensity if enabled and not _published.is_empty() else -1.0


func submit_emitters(data: PackedFloat32Array) -> void:
	_mutex.lock()
	_emitters = data
	_mutex.unlock()


func submit_geometry(bvh: RadianceBVH) -> void:
	_mutex.lock()
	_new_geometry = bvh
	_mutex.unlock()


func _render_callback(_type: int, render_data: RenderData) -> void:
	var buffers := render_data.get_render_scene_buffers() as RenderSceneBuffersRD
	var scene := render_data.get_render_scene_data()
	var size := buffers.get_internal_size()
	if size.x == 0 or size.y == 0:
		return
	_mutex.lock()
	var emitters := _emitters
	var new_geometry := _new_geometry
	_new_geometry = null
	_mutex.unlock()

	_prepare_gpu(size)
	if new_geometry:
		_geometry = new_geometry
		_gpu.set_geometry(_geometry.nodes, _geometry.triangles)
	_gpu.set_emitters(emitters)

	var camera := scene.get_cam_transform()
	var focus := camera.origin - camera.basis.z * focus_distance
	var corner := Vector3i((focus / probe_spacing).round()) - RadianceGPU.GRID / 2
	var moved := corner - _corner if _corner != Vector3i.MAX else RadianceGPU.GRID
	_corner = corner
	var clip_to_world := (scene.get_view_projection(0) * Projection(camera.affine_inverse())).inverse()
	var emitter_count := emitters.size() / RadianceEmitter3D.FLOATS_PER_EMITTER
	_gpu.set_frame(_pack_frame(clip_to_world, corner, moved, emitter_count))
	if new_geometry or moved != Vector3i.ZERO:
		_gpu.link_probes()
	# After a single step the old light is close enough to blend away unseen.
	var is_jump := moved.length_squared() > 3
	_gpu.update_probes(new_geometry != null or is_jump)
	_gpu.light_screen(buffers.get_depth_texture())


func _prepare_gpu(size: Vector2i) -> void:
	if not _gpu or _gpu_cascade_count != cascade_count:
		var outdated := _gpu
		_gpu = RadianceGPU.new(cascade_count)
		_gpu_cascade_count = cascade_count
		_corner = Vector3i.MAX
		if _geometry:
			_gpu.set_geometry(_geometry.nodes, _geometry.triangles)
		if outdated:
			_free_later(outdated.free_resources)
	var old_images: Array[RID] = [_gpu.bounce_image, _gpu.visibility_image]
	if _gpu.resize_screen(size):
		_publish({
			&"radiance_bounce": _gpu.bounce_image,
			&"radiance_visibility": _gpu.visibility_image,
			&"radiance_emitters": _gpu.emitter_image,
		})
		_free_later(_gpu.free_images.bind(old_images))


## Godot drops a material whose global texture is swapped mid-frame. So new textures
## go out between frames, and the ones they replace are freed only after that.
func _publish(images: Dictionary[StringName, RID]) -> void:
	var textures: Dictionary[StringName, Texture2DRD] = {}
	for key: StringName in images:
		textures[key] = Texture2DRD.new()
		textures[key].texture_rd_rid = images[key]
	var apply := func() -> void:
		for key: StringName in textures:
			RenderingServer.global_shader_parameter_set(key, textures[key])
		_published = textures
	apply.call_deferred()


func _free_later(release: Callable) -> void:
	RenderingServer.call_on_render_thread.bind(release).call_deferred()


func _pack_frame(
	clip_to_world: Projection, corner: Vector3i, moved: Vector3i, emitter_count: int
) -> PackedFloat32Array:
	var values := PackedFloat32Array()
	for column: Vector4 in [clip_to_world.x, clip_to_world.y, clip_to_world.z, clip_to_world.w]:
		values.append_array([column.x, column.y, column.z, column.w])
	var origin := Vector3(corner) * probe_spacing
	var grid := RadianceGPU.GRID
	values.append_array([
		origin.x, origin.y, origin.z, probe_spacing,
		grid.x, grid.y, grid.z, cascade_count,
		moved.x, moved.y, moved.z, emitter_count,
		1.0 - bounce_falloff, responsiveness, max_distance, 0.0,
	])
	return values
