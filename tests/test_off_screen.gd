extends GpuTest
## A lit wall must keep lighting the room after the camera has turned away from it, and a
## spell that was there must not.

const NEAR_WALL := Vector3(-5.25, 0.75, 2.25)
const ON_WALL := Vector3(-6.9, 1.4, 2.25)


func _run() -> void:
	build_room()
	# A narrow view, so the wall leaves the picture long before it leaves the lit volume.
	var camera := root.get_camera_3d()
	camera.fov = 30.0
	camera.position.x = -2.0
	var lamp := SpotLight3D.new()
	lamp.position = Vector3(-4.0, 2.0, 2.25)
	lamp.rotation_degrees = Vector3(-10.0, 90.0, 0.0)
	lamp.light_energy = 30.0
	lamp.spot_range = 10.0
	root.add_child(lamp)
	await draw_frames(90)
	check(camera.is_position_in_frustum(ON_WALL), "the wall starts in view")
	var in_view := _light()
	await _pan(3.5)
	check(not camera.is_position_in_frustum(ON_WALL), "the wall is out of view")
	var out_of_view := _light()
	check(out_of_view > in_view * 0.7, "an unseen wall keeps %.0f%% of its glow" % (100.0 * out_of_view / in_view))
	lamp.light_energy = 0.0
	await _pan(-3.5)
	var spell := add_spell(Vector3(-6.8, 1.0, 2.25), 20.0)
	await draw_frames(60)
	var with_spell := _light()
	await _pan(3.5)
	spell.queue_free()
	await draw_frames(90)
	check(_light() < with_spell * 0.02, "a spell leaves %.1f%% of its glow behind" % (100.0 * _light() / with_spell))
	finish()


func _pan(meters: float) -> void:
	for step: int in 60:
		root.get_camera_3d().position.x += meters / 60.0
		await RenderingServer.frame_post_draw
	await draw_frames(60)


func _light() -> float:
	return read_probe(Vector3i((NEAR_WALL / effect.probe_spacing).floor()) - effect._corner)[1].get_luminance()
