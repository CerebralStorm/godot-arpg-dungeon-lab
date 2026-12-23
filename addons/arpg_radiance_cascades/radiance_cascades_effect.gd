class_name RadianceCascadesEffect
extends CompositorEffect
## Computes spell light, bounce light and ambient occlusion just before opaque objects are drawn.
## Needs a RadianceWorld3D in the scene, and materials that use radiance.gdshaderinc.

## Bounces everything bright on screen: sunlit ground, torches and glowing things. Off, only
## spells bounce, and the effect rests while there are none.
@export var scene_light := true
## Surroundings closer than this darken ambient light, in meters.
@export_range(0.5, 10.0, 0.1) var occlusion_reach := 3.0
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
## Share of new bounce light mixed in each frame. Lower is steadier but slower. Flashes such
## as lightning always show at once.
@export_range(0.05, 1.0, 0.01) var responsiveness := 0.25

## Bounce light has died away this long after the last spell. Then all work stops.
const FRAMES_TO_FADE := 90
## Share of a flash that is left a frame later. It takes a few frames to reach every ray.
const FLASH_KEPT := 0.9

var _gpu: RadianceGPU
var _gpu_cascade_count := 0
var _mutex := Mutex.new()
var _emitters := PackedFloat32Array()
var _new_geometry: RadianceGeometry
var _geometry: RadianceGeometry
var _corner := Vector3i.MAX
var _dark_frames := FRAMES_TO_FADE
var _glow := 0.0
var _flash := 0.0
var _was_idle := true
var _is_screen_usable := false
var _last_world_to_clip := Projection()
var _last_eye := Vector3.ZERO
var _refill_part := RadianceGPU.REFILL_FRAMES
var _published: Dictionary[StringName, Texture2DRD] = {}


func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_PRE_OPAQUE
	access_resolved_depth = true


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _gpu:
		var gpu := _gpu
		RenderingServer.call_on_render_thread(func() -> void: gpu.free_resources())


## Negative until the first frame has produced something for materials to read.
func active_intensity() -> float:
	return intensity if enabled and not _published.is_empty() and not _is_idle() else -1.0


func submit_emitters(data: PackedFloat32Array) -> void:
	_mutex.lock()
	_emitters = data
	_dark_frames = _dark_frames + 1 if data.is_empty() else 0
	_mutex.unlock()


func submit_geometry(geometry: RadianceGeometry) -> void:
	_mutex.lock()
	_new_geometry = geometry
	_mutex.unlock()


func _is_idle() -> bool:
	return not scene_light and _dark_frames >= FRAMES_TO_FADE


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
	var is_idle := _is_idle()
	_mutex.unlock()

	_prepare_gpu(size)
	if new_geometry:
		_geometry = new_geometry
		_gpu.set_geometry(_geometry)
		_refill_part = 0
	if is_idle:
		_was_idle = true
		_is_screen_usable = false
		return
	_gpu.set_emitters(emitters)
	_update_flash(emitters)

	var camera := scene.get_cam_transform()
	var focus := camera.origin - camera.basis.z * focus_distance
	var corner := Vector3i((focus / probe_spacing).round()) - RadianceGPU.GRID / 2
	var moved := corner - _corner if _corner != Vector3i.MAX else RadianceGPU.GRID
	_corner = corner
	var world_to_clip := scene.get_view_projection(0) * Projection(camera.affine_inverse())
	var emitter_count := emitters.size() / RadianceEmitter3D.FLOATS_PER_EMITTER
	_gpu.set_frame(_pack_frame(world_to_clip, corner, moved, emitter_count))
	_last_world_to_clip = world_to_clip
	_last_eye = camera.origin
	if scene_light and _is_screen_usable:
		_gpu.gather_screen(buffers.get_color_texture())
	_is_screen_usable = true
	# After a single step the old light is close enough to blend away unseen.
	var is_jump := moved.length_squared() > 3
	var is_refilled := _update_field(moved, is_jump)
	if is_refilled or _was_idle or moved != Vector3i.ZERO:
		_gpu.link_probes()
	_gpu.update_probes(is_refilled or _was_idle or is_jump)
	_was_idle = false
	_gpu.light_screen(buffers.get_depth_texture())


## Returns true once a changed level is completely in the field.
func _update_field(moved: Vector3i, is_jump: bool) -> bool:
	if is_jump:
		_gpu.fill_field(true)
		_refill_part = RadianceGPU.REFILL_FRAMES
	elif moved != Vector3i.ZERO:
		_gpu.fill_field(false)
	if _refill_part == RadianceGPU.REFILL_FRAMES:
		return false
	_gpu.refill_field(_refill_part)
	_refill_part += 1
	return _refill_part == RadianceGPU.REFILL_FRAMES


## Notices when the spells together become much brighter or darker. Moving them does not count.
func _update_flash(emitters: PackedFloat32Array) -> void:
	var glow := 0.0
	for index: int in range(0, emitters.size(), RadianceEmitter3D.FLOATS_PER_EMITTER):
		var light := index + RadianceEmitter3D.LIGHT_AT
		glow += emitters[light] + emitters[light + 1] + emitters[light + 2]
	var change := absf(glow - _glow) / maxf(maxf(glow, _glow), 0.0001)
	_flash = maxf(change, _flash * FLASH_KEPT)
	_glow = glow


func _prepare_gpu(size: Vector2i) -> void:
	var outdated: RadianceGPU = null
	if not _gpu or _gpu_cascade_count != cascade_count:
		outdated = _gpu
		_gpu = RadianceGPU.new(cascade_count)
		_gpu_cascade_count = cascade_count
		_corner = Vector3i.MAX
		if _geometry:
			_gpu.set_geometry(_geometry)
	var old_images := _gpu.screen_images()
	if _gpu.resize_screen(size):
		_is_screen_usable = false
		_publish({
			&"radiance_bounce": _gpu.bounce_image,
			&"radiance_direct": _gpu.direct_image,
			&"radiance_direction": _gpu.direction_image,
		})
		var gpu := _gpu
		_free_later(func() -> void: gpu.free_images(old_images))
	if outdated:
		_free_later(func() -> void: outdated.free_resources())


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


## Pass a lambda. It keeps the object it frees alive until then, which a plain method does not.
func _free_later(release: Callable) -> void:
	RenderingServer.call_on_render_thread.bind(release).call_deferred()


func _pack_frame(
	world_to_clip: Projection, corner: Vector3i, moved: Vector3i, emitter_count: int
) -> PackedFloat32Array:
	var values := PackedFloat32Array()
	_add_matrix(values, world_to_clip.inverse())
	_add_matrix(values, world_to_clip)
	var origin := Vector3(corner) * probe_spacing
	var grid := RadianceGPU.GRID
	values.append_array([
		origin.x, origin.y, origin.z, probe_spacing,
		grid.x, grid.y, grid.z, cascade_count,
		moved.x, moved.y, moved.z, emitter_count,
		1.0 - bounce_falloff, lerpf(responsiveness, 1.0, _flash), max_distance, _gpu.node_count,
	])
	_add_matrix(values, _last_world_to_clip)
	values.append_array([
		_last_eye.x, _last_eye.y, _last_eye.z, float(scene_light and _is_screen_usable),
		occlusion_reach, intensity, 0.0, 0.0,
	])
	return values


func _add_matrix(values: PackedFloat32Array, matrix: Projection) -> void:
	for column: Vector4 in [matrix.x, matrix.y, matrix.z, matrix.w]:
		values.append_array([column.x, column.y, column.z, column.w])
