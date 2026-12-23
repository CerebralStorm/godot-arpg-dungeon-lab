extends GpuTest
## Unusual but valid use must neither log errors nor leak.

const SMALL_LEAK := 1_000_000
## In frames. The room has over 200 meshes and one is read per frame.
const LONGEST_LOAD := 400


func _run() -> void:
	build_room()
	await _leave_while_loading()
	await _add_line_drawing()
	await _change_cascade_count()
	await _light_without_camera()
	finish()


func _leave_while_loading() -> void:
	while world._tasks.is_empty():
		await process_frame
	root.remove_child(world)
	root.add_child(world)
	for frame: int in LONGEST_LOAD:
		if world.is_preparing():
			await process_frame
	check(not world.is_preparing(), "it finishes loading after leaving the scene and coming back")


func _add_line_drawing() -> void:
	var points := PackedVector3Array([Vector3.ZERO, Vector3.ONE])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	var lines := ArrayMesh.new()
	lines.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, arrays)
	var drawing := ImmediateMesh.new()
	drawing.surface_begin(Mesh.PRIMITIVE_LINES)
	for point: Vector3 in points:
		drawing.surface_add_vertex(point)
	drawing.surface_end()
	for mesh: Mesh in [lines, drawing, PointMesh.new()]:
		var instance := MeshInstance3D.new()
		instance.mesh = mesh
		room.add_child(instance)
		world.rebuild_geometry()
		await draw_frames(2)
		check(world._shapes[mesh].nodes.is_empty(), "%s without triangles blocks no light" % mesh.get_class())


func _change_cascade_count() -> void:
	await draw_frames(10)
	var before := _gpu_memory()
	for count: int in [3, 4, 3, 4]:
		effect.cascade_count = count
		await draw_frames(10)
	var growth := _gpu_memory() - before
	check(growth < SMALL_LEAK, "changing cascade_count frees the old buffers (%.1f MB left)" % (growth / 1e6))


func _light_without_camera() -> void:
	for index: int in RadianceGPU.MAX_EMITTERS + 1:
		add_spell(Vector3.UP, 1.0)
	root.get_camera_3d().clear_current()
	await process_frame
	await process_frame
	check(root.get_camera_3d() == null, "more spells than fit are fine without a camera")


func _gpu_memory() -> int:
	return RenderingServer.get_rendering_device().get_memory_usage(RenderingDevice.MEMORY_TOTAL)
