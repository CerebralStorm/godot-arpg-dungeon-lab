extends GpuTest
## Shuts the doorway while the camera walks. The light must end up as if the door had always been there.

const FAR_SIDE: Array[Vector3] = [
	Vector3(0.75, 0.75, 1.25), Vector3(0.75, 1.25, 1.75), Vector3(0.75, 0.75, 2.25), Vector3(0.75, 1.25, 2.75),
]


func _run() -> void:
	build_room()
	effect.scene_light = false
	add_spell(Vector3(-1.5, 0.9, 2.0), 20.0)
	await draw_frames(60)
	var open := _far_light()
	room.add_wall(Vector3(0, DungeonRoom.WALL_HEIGHT / 2.0, 2.0), Vector3(0.15, DungeonRoom.WALL_HEIGHT, 2.0))
	world.rebuild_geometry()
	while world.is_preparing():
		await process_frame
	for step: int in RadianceGPU.REFILL_FRAMES:
		root.get_camera_3d().position.z += effect.probe_spacing
		await RenderingServer.frame_post_draw
	await draw_frames(90)
	var shut := _far_light()
	check(open > 0.01, "light comes through the open doorway (%.4f)" % open)
	# Forgetting where the volume was makes the effect measure everything again.
	effect._corner = Vector3i.MAX
	await draw_frames(90)
	var expected := _far_light()
	check(shut < open * 0.1, "the new door stops %.0f%% of it, the rest comes over the walls" % (100.0 - 100.0 * shut / open))
	check(absf(shut - expected) < expected * 0.02, "a fresh start gives the same light (%.4f and %.4f)" % [shut, expected])
	finish()


func _far_light() -> float:
	var most := 0.0
	for place: Vector3 in FAR_SIDE:
		var probe := Vector3i((place / effect.probe_spacing).floor()) - effect._corner
		for color: Color in read_probe(probe):
			most = maxf(most, color.get_luminance())
	return most
