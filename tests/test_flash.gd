extends GpuTest
## A lightning strike must light its surroundings at once and leave no afterglow, while a
## moving spell keeps the easing that makes it look smooth.

const NEAR_SPELL := Vector3(-3.25, 0.75, 1.25)


func _run() -> void:
	build_room()
	await draw_frames(60)
	var spell := add_spell(Vector3(-4.5, 1.0, 0.5), 20.0)
	await draw_frames(6)
	var early := _light()
	await draw_frames(60)
	var full := _light()
	check(early > full * 0.8, "six frames into a flash %.0f%% of the light is there" % (100.0 * early / full))
	spell.energy = 0.0
	await draw_frames(8)
	check(_light() < full * 0.05, "eight frames after it %.0f%% is left" % (100.0 * _light() / full))
	spell.energy = 20.0
	await draw_frames(60)
	for step: int in 30:
		spell.position.x += 0.05
		await RenderingServer.frame_post_draw
	check(effect._flash < 0.05, "a moving spell is no flash (%.3f)" % effect._flash)
	finish()


func _light() -> float:
	return read_probe(Vector3i((NEAR_SPELL / effect.probe_spacing).floor()) - effect._corner)[2].get_luminance()
