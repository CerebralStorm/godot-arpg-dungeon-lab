extends GpuTest
## The plugin must stop working once spell light has died away, and start again with the next spell.

const PLACE := Vector3(-4.5, 0.0, 1.5)


func _run() -> void:
	build_room()
	effect.scene_light = false
	var spell := add_spell(Vector3(-3.4, 0.9, 1.0), 10.0)
	await draw_frames(30)
	check(effect.active_intensity() >= 0.0, "a spell keeps the effect running")
	var lit := _brightness()
	spell.energy = 0.0
	await draw_frames(RadianceCascadesEffect.FRAMES_TO_FADE + 10)
	check(effect.active_intensity() < 0.0, "the effect rests without spells")
	var dark := _brightness()
	spell.energy = 10.0
	await draw_frames(30)
	var again := _brightness()
	check(lit > dark * 1.5, "the spell lights the floor (%.3f, without it %.3f)" % [lit, dark])
	check(absf(again - lit) < lit * 0.05, "light returns after a rest (%.3f)" % again)
	finish()


func _brightness() -> float:
	var pixel := Vector2i(root.get_camera_3d().unproject_position(PLACE))
	return root.get_texture().get_image().get_pixelv(pixel).srgb_to_linear().get_luminance()
