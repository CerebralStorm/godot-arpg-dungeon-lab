class_name RadianceGPU
extends RefCounted
## Owns the compute shaders and buffers. Every method runs on the render thread.

const GRID := Vector3i(40, 12, 40)
const MAX_EMITTERS := 64
const BASE_DIRECTIONS := 32
const FACES := 6
const BYTES_PER_LIGHT := 8
const GROUP_SIZE := 64
const SMALLEST_BUFFER := 128
const FRAME_FLOATS := 76
## Must match common.glslinc.
const VOXELS_PER_PROBE := 4
## A changed level is written into the distance field over this many frames.
const REFILL_FRAMES := 8
const SHADERS: Dictionary[StringName, RDShaderFile] = {
	&"fill": preload("shaders/fill_field.glsl"),
	&"gather": preload("shaders/gather_screen.glsl"),
	&"link": preload("shaders/link_probes.glsl"),
	&"watch": preload("shaders/watch_emitters.glsl"),
	&"trace": preload("shaders/trace_cascade.glsl"),
	&"resolve": preload("shaders/resolve_bounce.glsl"),
	&"screen": preload("shaders/light_screen.glsl"),
}
const FIELD_READERS: Array[StringName] = [&"link", &"watch", &"trace", &"screen"]

enum Binding {
	FRAME, NODES, TRIANGLES, EMITTERS, LINKS, SEEN, RADIANCE, BOUNCE_BEFORE, BOUNCE_AFTER,
	SHAPE_NODES, PLACEMENTS,
}

var bounce_image: RID
var direct_image: RID
var direction_image: RID
## Size of the tree over everything that blocks light.
var node_count := 0
var _screen_light: RID
var _screen_bounce: RID
var _field_image: RID
var _memory_image: RID

var _device := RenderingServer.get_rendering_device()
var _shaders: Dictionary[StringName, RID] = {}
var _pipelines: Dictionary[StringName, RID] = {}
var _buffers: Dictionary[Binding, RID] = {}
var _sampler: RID
var _field_sampler: RID
var _cascade_count: int
var _turn := 0
var _screen_size := Vector2i.ZERO


func _init(cascade_count: int) -> void:
	_cascade_count = cascade_count
	for key: StringName in SHADERS:
		_shaders[key] = _device.shader_create_from_spirv(SHADERS[key].get_spirv())
		_pipelines[key] = _device.compute_pipeline_create(_shaders[key])
	_sampler = _device.sampler_create(RDSamplerState.new())
	var smooth := RDSamplerState.new()
	smooth.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	smooth.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	smooth.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_REPEAT
	smooth.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_REPEAT
	smooth.repeat_w = RenderingDevice.SAMPLER_REPEAT_MODE_REPEAT
	_field_sampler = _device.sampler_create(smooth)
	_field_image = _volume(RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM)
	_memory_image = _volume(RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT)
	var probes := 0
	var rays := 0
	for level: int in cascade_count:
		probes += _probe_count(level)
		rays += _ray_count(level)
	var light_bytes := _probe_count(0) * FACES * BYTES_PER_LIGHT
	_buffers[Binding.FRAME] = _device.uniform_buffer_create(FRAME_FLOATS * 4)
	_buffers[Binding.EMITTERS] = _storage(MAX_EMITTERS * RadianceEmitter3D.FLOATS_PER_EMITTER * 4)
	_buffers[Binding.LINKS] = _storage(probes * 4)
	_buffers[Binding.SEEN] = _storage(_probe_count(0) * 8)
	_buffers[Binding.RADIANCE] = _storage(rays * BYTES_PER_LIGHT)
	_buffers[Binding.BOUNCE_BEFORE] = _storage(light_bytes)
	_buffers[Binding.BOUNCE_AFTER] = _storage(light_bytes)
	set_geometry(null)


func free_resources() -> void:
	for group: Dictionary in [_buffers, _shaders]:
		for rid: RID in group.values():
			_device.free_rid(rid)
	_device.free_rid(_sampler)
	_device.free_rid(_field_sampler)
	free_images([_field_image, _memory_image])
	free_images(screen_images())


func free_images(images: Array[RID]) -> void:
	for image: RID in images:
		if image.is_valid():
			_device.free_rid(image)


## Null means that nothing blocks light.
func set_geometry(geometry: RadianceGeometry) -> void:
	var nothing := PackedFloat32Array()
	node_count = geometry.nodes.size() / RadianceGeometry.FLOATS_PER_NODE if geometry else 0
	_replace_storage(Binding.NODES, geometry.nodes if geometry else nothing)
	_replace_storage(Binding.PLACEMENTS, geometry.placements if geometry else nothing)
	_replace_storage(Binding.SHAPE_NODES, geometry.shape_nodes if geometry else nothing)
	_replace_storage(Binding.TRIANGLES, geometry.triangles if geometry else nothing)


func set_emitters(data: PackedFloat32Array) -> void:
	if data.is_empty():
		return
	var bytes := data.to_byte_array()
	_device.buffer_update(_buffers[Binding.EMITTERS], 0, bytes.size(), bytes)


## Returns true when it made new screen images. The caller frees the old ones.
func resize_screen(size: Vector2i) -> bool:
	if size == _screen_size:
		return false
	_screen_size = size
	bounce_image = _image(half_size())
	direct_image = _image(half_size())
	direction_image = _image(half_size())
	_screen_light = _image((_screen_size + Vector2i(7, 7)) / 8)
	_screen_bounce = _image((_screen_size + Vector2i(7, 7)) / 8)
	return true


## Every image whose size follows the screen.
func screen_images() -> Array[RID]:
	return [bounce_image, direct_image, direction_image, _screen_light, _screen_bounce]


func half_size() -> Vector2i:
	return (_screen_size + Vector2i.ONE) / 2


## `values` fills the Frame block in common.glslinc up to the screen sizes, which are added here.
func set_frame(values: PackedFloat32Array) -> void:
	values.append_array([half_size().x, half_size().y, _screen_size.x, _screen_size.y])
	var bytes := values.to_byte_array()
	_device.buffer_update(_buffers[Binding.FRAME], 0, bytes.size(), bytes)


## Measures the voxels that just came into the volume, or all of them.
func fill_field(everything: bool) -> void:
	_fill_layers(0, GRID.z * VOXELS_PER_PROBE, everything)


## Measures one part of the field again after the level changed. The parts keep their
## place in the world while the volume moves, so together they miss nothing.
func refill_field(part: int) -> void:
	var layers := GRID.z * VOXELS_PER_PROBE / REFILL_FRAMES
	_fill_layers(part * layers, layers, true)


func _fill_layers(first: int, count: int, redo: bool) -> void:
	var image: Array[RDUniform] = [
		_uniform(0, RenderingDevice.UNIFORM_TYPE_IMAGE, [_field_image]),
		_uniform(1, RenderingDevice.UNIFORM_TYPE_IMAGE, [_memory_image]),
	]
	var list := _begin(&"fill", [first, int(redo), 0, 0])
	_device.compute_list_bind_uniform_set(list, UniformSetCacheRD.get_cache(_shaders[&"fill"], 1, image), 1)
	_device.compute_list_dispatch(list, GRID.x * VOXELS_PER_PROBE / 4, GRID.y * VOXELS_PER_PROBE / 4, count / 4)
	_device.compute_list_end()


func link_probes() -> void:
	for level: int in _cascade_count:
		_dispatch(&"link", _probe_count(level), level)


## Cascades take turns, so each frame traces half of them. Light needs a few frames
## to pass through all of them. `all_cascades` catches up after a jump.
func update_probes(all_cascades: bool) -> void:
	_turn = 1 - _turn
	var before := _buffers[Binding.BOUNCE_AFTER]
	_buffers[Binding.BOUNCE_AFTER] = _buffers[Binding.BOUNCE_BEFORE]
	_buffers[Binding.BOUNCE_BEFORE] = before
	_dispatch(&"watch", _probe_count(0), 0)
	for level: int in range(_cascade_count - 1, -1, -1):
		if all_cascades or level % 2 == _turn:
			_dispatch(&"trace", _ray_count(level), level)
	_dispatch(&"resolve", _probe_count(0), 0)


## Keeps a small copy of the last finished frame for rays to read.
func gather_screen(color: RID) -> void:
	_dispatch_screen(&"gather", (_screen_size + Vector2i(7, 7)) / 8, [
		_uniform(0, RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, [_sampler, color]),
		_uniform(1, RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, [_sampler, bounce_image]),
		_uniform(2, RenderingDevice.UNIFORM_TYPE_IMAGE, [_screen_light]),
		_uniform(3, RenderingDevice.UNIFORM_TYPE_IMAGE, [_screen_bounce]),
	])


func light_screen(depth: RID) -> void:
	_dispatch_screen(&"screen", half_size(), [
		_uniform(0, RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, [_sampler, depth]),
		_uniform(1, RenderingDevice.UNIFORM_TYPE_IMAGE, [bounce_image]),
		_uniform(2, RenderingDevice.UNIFORM_TYPE_IMAGE, [direct_image]),
		_uniform(3, RenderingDevice.UNIFORM_TYPE_IMAGE, [direction_image]),
	])
	_device.capture_timestamp("Radiance end")


func _dispatch_screen(key: StringName, size: Vector2i, images: Array[RDUniform]) -> void:
	var list := _begin(key, [0, 0, 0, 0])
	_device.compute_list_bind_uniform_set(list, UniformSetCacheRD.get_cache(_shaders[key], 1, images), 1)
	_device.compute_list_dispatch(list, ceili(size.x / 8.0), ceili(size.y / 8.0), 1)
	_device.compute_list_end()


func _dispatch(key: StringName, count: int, level: int) -> void:
	var list := _begin(key, [level, 0, 0, 0])
	if key == &"trace":
		var shown: Array[RDUniform] = [
			_uniform(0, RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, [_sampler, _screen_light]),
			_uniform(1, RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, [_sampler, _screen_bounce]),
			_uniform(2, RenderingDevice.UNIFORM_TYPE_IMAGE, [_memory_image]),
		]
		_device.compute_list_bind_uniform_set(list, UniformSetCacheRD.get_cache(_shaders[key], 1, shown), 1)
	_device.compute_list_dispatch(list, ceili(float(count) / GROUP_SIZE), 1, 1)
	_device.compute_list_end()


func _begin(key: StringName, settings: PackedInt32Array) -> int:
	_device.capture_timestamp("Radiance %s %d" % [key, settings[0]])
	var uniforms: Array[RDUniform] = []
	for binding: Binding in _buffers:
		var type := (
			RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER
			if binding == Binding.FRAME
			else RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
		)
		uniforms.append(_uniform(binding, type, [_buffers[binding]]))
	var constants := settings.to_byte_array()
	var list := _device.compute_list_begin()
	_device.compute_list_bind_compute_pipeline(list, _pipelines[key])
	_device.compute_list_bind_uniform_set(
		list, UniformSetCacheRD.get_cache(_shaders[key], 0, uniforms), 0
	)
	if key in FIELD_READERS:
		var field: Array[RDUniform] = [
			_uniform(0, RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, [_field_sampler, _field_image])
		]
		_device.compute_list_bind_uniform_set(list, UniformSetCacheRD.get_cache(_shaders[key], 2, field), 2)
	_device.compute_list_set_push_constant(list, constants, constants.size())
	return list


func _probe_count(level: int) -> int:
	var step := 1 << level
	return ceili(float(GRID.x) / step) * GRID.y * ceili(float(GRID.z) / step)


func _ray_count(level: int) -> int:
	return _probe_count(level) * (BASE_DIRECTIONS << (2 * level))


func _storage(size: int) -> RID:
	var zeros := PackedByteArray()
	zeros.resize(size)
	return _device.storage_buffer_create(size, zeros)


func _replace_storage(binding: Binding, data: PackedFloat32Array) -> void:
	if _buffers.has(binding):
		_device.free_rid(_buffers[binding])
	var bytes := data.to_byte_array()
	if bytes.is_empty():
		bytes.resize(SMALLEST_BUFFER)
	_buffers[binding] = _device.storage_buffer_create(bytes.size(), bytes)


## An image with one texel per voxel of the distance field.
func _volume(data_format: RenderingDevice.DataFormat) -> RID:
	var format := RDTextureFormat.new()
	format.texture_type = RenderingDevice.TEXTURE_TYPE_3D
	format.format = data_format
	format.width = GRID.x * VOXELS_PER_PROBE
	format.height = GRID.y * VOXELS_PER_PROBE
	format.depth = GRID.z * VOXELS_PER_PROBE
	format.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_STORAGE_BIT
	return _device.texture_create(format, RDTextureView.new())


func _image(size: Vector2i) -> RID:
	var format := RDTextureFormat.new()
	format.width = size.x
	format.height = size.y
	format.format = RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
	format.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_STORAGE_BIT
	return _device.texture_create(format, RDTextureView.new())


func _uniform(binding: int, type: RenderingDevice.UniformType, ids: Array[RID]) -> RDUniform:
	var uniform := RDUniform.new()
	uniform.binding = binding
	uniform.uniform_type = type
	for id: RID in ids:
		uniform.add_id(id)
	return uniform
