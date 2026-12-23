extends GpuTest
## Meshes copied in the background must match what Godot reads itself, in every storage format.

const LONGEST_WAIT := 10


func _run() -> void:
	build_room()
	var sphere := SphereMesh.new().get_mesh_arrays()
	var dense := SphereMesh.new()
	dense.radial_segments = 300
	dense.rings = 300
	var unindexed := sphere.duplicate()
	unindexed[Mesh.ARRAY_VERTEX] = (sphere[Mesh.ARRAY_VERTEX] as PackedVector3Array).slice(0, 99)
	for array: int in range(1, Mesh.ARRAY_MAX):
		unindexed[array] = null
	await _compare("plain", [sphere], 0)
	await _compare("compressed", [sphere], Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES)
	await _compare("dense", [dense.get_mesh_arrays()], 0)
	await _compare("unindexed", [unindexed], 0)
	await _compare("two surfaces", [sphere, unindexed], 0)
	await _compare("two compressed surfaces", [sphere, sphere], Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES)
	finish()


func _compare(title: String, surfaces: Array[Array], flags: int) -> void:
	var mesh := ArrayMesh.new()
	for arrays: Array in surfaces:
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, flags)
	for index: int in mesh.get_surface_count():
		var surface := RadianceSurface.new(mesh, index)
		var waited := 0
		while not surface.is_read() and waited < LONGEST_WAIT:
			await RenderingServer.frame_post_draw
			waited += 1
		check(surface.is_read(), "%s surface %d arrives, after %d frames" % [title, index, waited])
		if surface.is_read():
			var copied := surface.arrays()
			var expected := mesh.surface_get_arrays(index)
			check(_farthest(copied, expected) < 0.0001, "its corners match")
			check([copied[Mesh.ARRAY_INDEX]] == [expected[Mesh.ARRAY_INDEX]], "its triangles match")


func _farthest(copied: Array, expected: Array) -> float:
	var corners: PackedVector3Array = copied[Mesh.ARRAY_VERTEX]
	var places: PackedVector3Array = expected[Mesh.ARRAY_VERTEX]
	if corners.size() != places.size():
		return INF
	var most := 0.0
	for index: int in corners.size():
		most = maxf(most, corners[index].distance_to(places[index]))
	return most
