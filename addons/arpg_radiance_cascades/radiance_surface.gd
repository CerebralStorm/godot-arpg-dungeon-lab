class_name RadianceSurface
extends RefCounted
## The triangles of one mesh surface, copied from the GPU in the background.
##
## Mesh.surface_get_arrays() makes the game wait until the GPU has finished every frame in its queue.
## The copy asked for here arrives a few frames later, and nothing waits. It needs Godot 4.8. Older
## versions, and the few meshes this cannot decode, use surface_get_arrays().

const VERTEX_BUFFER := &"mesh_surface_get_vertex_buffer_rd_rid"
const INDEX_BUFFER := &"mesh_surface_get_index_buffer_rd_rid"
const BYTES_PER_POINT := 12
const LARGEST_SHORT := 65535.0

var _corner_count := 0
var _index_count := 0
var _is_compressed := false
var _bounds := AABB()
var _mutex := Mutex.new()
var _awaited := 0
var _vertices := PackedByteArray()
var _indices := PackedByteArray()
var _arrays := []


## Call on the main thread.
func _init(mesh: Mesh, surface: int) -> void:
	var stored := mesh as ArrayMesh
	if not stored or not _can_copy(stored, surface):
		_arrays = mesh.surface_get_arrays(surface)
		return
	_corner_count = stored.surface_get_array_len(surface)
	_index_count = stored.surface_get_array_index_len(surface)
	_is_compressed = stored.surface_get_format(surface) & Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES
	_bounds = stored.get_aabb()
	_awaited = 2 if _index_count > 0 else 1
	# A function that names a member keeps this object alive until it has run.
	RenderingServer.call_on_render_thread(func() -> void:
		_copy(VERTEX_BUFFER, stored, surface, func(bytes: PackedByteArray) -> void: _receive(bytes, false))
		if _index_count > 0:
			_copy(INDEX_BUFFER, stored, surface, func(bytes: PackedByteArray) -> void: _receive(bytes, true)))


func is_read() -> bool:
	_mutex.lock()
	var is_complete := _awaited == 0
	_mutex.unlock()
	return is_complete


## Vertex and index arrays like those from surface_get_arrays(). Runs on any thread once is_read().
func arrays() -> Array:
	if not _arrays.is_empty():
		return _arrays
	var decoded := []
	decoded.resize(Mesh.ARRAY_MAX)
	decoded[Mesh.ARRAY_VERTEX] = _decode_corners()
	if _index_count > 0:
		decoded[Mesh.ARRAY_INDEX] = _decode_indices()
	return decoded


## Compressed corners are stored relative to the surface's own bounds, which Godot only
## tells for the mesh as a whole.
static func _can_copy(mesh: ArrayMesh, surface: int) -> bool:
	var is_compressed := mesh.surface_get_format(surface) & Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES
	return RenderingServer.has_method(VERTEX_BUFFER) and (not is_compressed or mesh.get_surface_count() == 1)


func _copy(buffer: StringName, mesh: ArrayMesh, surface: int, receive: Callable) -> void:
	var source: RID = RenderingServer.call(buffer, mesh.get_rid(), surface)
	RenderingServer.get_rendering_device().buffer_get_data_async(source, receive)


func _receive(bytes: PackedByteArray, is_index: bool) -> void:
	_mutex.lock()
	if is_index:
		_indices = bytes
	else:
		_vertices = bytes
	_awaited -= 1
	_mutex.unlock()


func _decode_corners() -> PackedVector3Array:
	if not _is_compressed:
		return _vertices.slice(0, _corner_count * BYTES_PER_POINT).to_vector3_array()
	var corners := PackedVector3Array()
	corners.resize(_corner_count)
	var scale := _bounds.size / LARGEST_SHORT
	for index: int in _corner_count:
		var at := index * 8
		var steps := Vector3(_vertices.decode_u16(at), _vertices.decode_u16(at + 2), _vertices.decode_u16(at + 4))
		corners[index] = _bounds.position + steps * scale
	return corners


func _decode_indices() -> PackedInt32Array:
	if _corner_count > LARGEST_SHORT + 1:
		return _indices.slice(0, _index_count * 4).to_int32_array()
	var indices := PackedInt32Array()
	indices.resize(_index_count)
	for index: int in _index_count:
		indices[index] = _indices.decode_u16(index * 2)
	return indices
