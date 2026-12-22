class_name RadianceGPU
extends RefCounted
## Owns the compute shaders and buffers. Every method runs on the render thread.

const GRID := Vector3i(40, 12, 40)
const MAX_EMITTERS := 64
const BASE_DIRECTIONS := 32
const FACES := 6
const BYTES_PER_LIGHT := 8
const GROUP_SIZE := 64
const SHADERS: Dictionary[StringName, RDShaderFile] = {
	&"link": preload("shaders/link_probes.glsl"),
	&"watch": preload("shaders/watch_emitters.glsl"),
	&"trace": preload("shaders/trace_cascade.glsl"),
	&"resolve": preload("shaders/resolve_bounce.glsl"),
	&"screen": preload("shaders/light_screen.glsl"),
}

enum Binding { FRAME, NODES, TRIANGLES, EMITTERS, LINKS, SEEN, RADIANCE, BOUNCE_BEFORE, BOUNCE_AFTER }

var bounce_image: RID
var visibility_image: RID
var emitter_image: RID

var _device := RenderingServer.get_rendering_device()
var _shaders: Dictionary[StringName, RID] = {}
var _pipelines: Dictionary[StringName, RID] = {}
var _buffers: Dictionary[Binding, RID] = {}
var _sampler: RID
var _cascade_count: int
var _node_count := 0
var _turn := 0
var _screen_size := Vector2i.ZERO


func _init(cascade_count: int) -> void:
	_cascade_count = cascade_count
	for key: StringName in SHADERS:
		_shaders[key] = _device.shader_create_from_spirv(SHADERS[key].get_spirv())
		_pipelines[key] = _device.compute_pipeline_create(_shaders[key])
	_sampler = _device.sampler_create(RDSamplerState.new())
	var probes := 0
	var rays := 0
	for level: int in cascade_count:
		probes += _probe_count(level)
		rays += _ray_count(level)
	var light_bytes := _probe_count(0) * FACES * BYTES_PER_LIGHT
	_buffers[Binding.FRAME] = _device.uniform_buffer_create(36 * 4)
	_buffers[Binding.EMITTERS] = _storage(MAX_EMITTERS * RadianceEmitter3D.FLOATS_PER_EMITTER * 4)
	_buffers[Binding.LINKS] = _storage(probes * 4)
	_buffers[Binding.SEEN] = _storage(_probe_count(0) * 8)
	_buffers[Binding.RADIANCE] = _storage(rays * BYTES_PER_LIGHT)
	_buffers[Binding.BOUNCE_BEFORE] = _storage(light_bytes)
	_buffers[Binding.BOUNCE_AFTER] = _storage(light_bytes)
	set_geometry(PackedFloat32Array(), PackedFloat32Array())
	emitter_image = _image(
		Vector2i(3, MAX_EMITTERS), RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT, false
	)


func free_resources() -> void:
	for group: Dictionary in [_buffers, _shaders]:
		for rid: RID in group.values():
			_device.free_rid(rid)
	_device.free_rid(_sampler)
	free_images([bounce_image, visibility_image, emitter_image])


func free_images(images: Array[RID]) -> void:
	for image: RID in images:
		if image.is_valid():
			_device.free_rid(image)


func set_geometry(nodes: PackedFloat32Array, triangles: PackedFloat32Array) -> void:
	_node_count = nodes.size() / 8
	_replace_storage(Binding.NODES, nodes, 32)
	_replace_storage(Binding.TRIANGLES, triangles, 48)


func set_emitters(data: PackedFloat32Array) -> void:
	if data.is_empty():
		return
	var bytes := data.to_byte_array()
	_device.buffer_update(_buffers[Binding.EMITTERS], 0, bytes.size(), bytes)
	bytes.resize(MAX_EMITTERS * RadianceEmitter3D.FLOATS_PER_EMITTER * 4)
	_device.texture_update(emitter_image, 0, bytes)


## Returns true when it made new screen images. The caller frees the old ones.
func resize_screen(size: Vector2i) -> bool:
	if size == _screen_size:
		return false
	_screen_size = size
	bounce_image = _image(half_size(), RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT, true)
	visibility_image = _image(half_size(), RenderingDevice.DATA_FORMAT_R16G16B16A16_UNORM, true)
	return true


func half_size() -> Vector2i:
	return (_screen_size + Vector2i.ONE) / 2


func set_frame(values: PackedFloat32Array) -> void:
	values[31] = _node_count
	values.append_array([half_size().x, half_size().y, _screen_size.x, _screen_size.y])
	var bytes := values.to_byte_array()
	_device.buffer_update(_buffers[Binding.FRAME], 0, bytes.size(), bytes)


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


func light_screen(depth: RID) -> void:
	var images: Array[RDUniform] = [
		_uniform(0, RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, [_sampler, depth]),
		_uniform(1, RenderingDevice.UNIFORM_TYPE_IMAGE, [bounce_image]),
		_uniform(2, RenderingDevice.UNIFORM_TYPE_IMAGE, [visibility_image]),
	]
	var groups := (half_size() + Vector2i(7, 7)) / 8
	var list := _begin(&"screen", 0)
	_device.compute_list_bind_uniform_set(
		list, UniformSetCacheRD.get_cache(_shaders[&"screen"], 1, images), 1
	)
	_device.compute_list_dispatch(list, groups.x, groups.y, 1)
	_device.compute_list_end()
	_device.capture_timestamp("Radiance end")


func _dispatch(key: StringName, count: int, level: int) -> void:
	var list := _begin(key, level)
	_device.compute_list_dispatch(list, ceili(float(count) / GROUP_SIZE), 1, 1)
	_device.compute_list_end()


func _begin(key: StringName, level: int) -> int:
	_device.capture_timestamp("Radiance %s %d" % [key, level])
	var uniforms: Array[RDUniform] = []
	for binding: Binding in _buffers:
		var type := (
			RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER
			if binding == Binding.FRAME
			else RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
		)
		uniforms.append(_uniform(binding, type, [_buffers[binding]]))
	var constants := PackedInt32Array([level, 0, 0, 0]).to_byte_array()
	var list := _device.compute_list_begin()
	_device.compute_list_bind_compute_pipeline(list, _pipelines[key])
	_device.compute_list_bind_uniform_set(
		list, UniformSetCacheRD.get_cache(_shaders[key], 0, uniforms), 0
	)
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


func _replace_storage(binding: Binding, data: PackedFloat32Array, minimum_size: int) -> void:
	if _buffers.has(binding):
		_device.free_rid(_buffers[binding])
	var bytes := data.to_byte_array()
	if bytes.is_empty():
		bytes.resize(minimum_size)
	_buffers[binding] = _device.storage_buffer_create(bytes.size(), bytes)


func _image(size: Vector2i, data_format: RenderingDevice.DataFormat, is_written_by_gpu: bool) -> RID:
	var format := RDTextureFormat.new()
	format.width = size.x
	format.height = size.y
	format.format = data_format
	format.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
	format.usage_bits |= (
		RenderingDevice.TEXTURE_USAGE_STORAGE_BIT
		if is_written_by_gpu
		else RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT
	)
	return _device.texture_create(format, RDTextureView.new())


func _uniform(binding: int, type: RenderingDevice.UniformType, ids: Array[RID]) -> RDUniform:
	var uniform := RDUniform.new()
	uniform.binding = binding
	uniform.uniform_type = type
	for id: RID in ids:
		uniform.add_id(id)
	return uniform
