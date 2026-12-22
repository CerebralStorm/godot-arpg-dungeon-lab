extends GpuTest
## Light the plugin knows nothing about must bounce too, and closed corners must be darker than open floor.

const NEAR_RED_WALL := Vector3(-7.25, 0.75, 2.25)
const OPEN_FLOOR := Vector3(-5.75, 0.25, 3.25)
const CORNER := Vector3(-7.75, 0.25, -5.75)


func _run() -> void:
	build_room()
	var lamp := SpotLight3D.new()
	lamp.position = Vector3(-4.0, 2.0, 2.25)
	lamp.rotation_degrees = Vector3(-10.0, 90.0, 0.0)
	lamp.light_energy = 30.0
	lamp.spot_range = 10.0
	root.add_child(lamp)
	await draw_frames(60)
	root.get_texture().get_image().save_png("res://debug_captures/test_scene_light.png")
	# Face 0 looks along +x. Face 1 looks at the red wall, which the lamp shines on.
	var from_wall := _read(NEAR_RED_WALL)[1]
	check(from_wall.r > 0.05, "an ordinary lamp's light bounces off the wall (%.3f)" % from_wall.r)
	check(from_wall.r > from_wall.g * 2.0, "the bounced light is red (%.3f, green %.3f)" % [from_wall.r, from_wall.g])
	# Far more than these walls absorb. Light that fed on itself would never go out again.
	effect.intensity = 40.0
	await draw_frames(90)
	lamp.light_energy = 0.0
	await draw_frames(120)
	var dark := _read(NEAR_RED_WALL)[1]
	check(dark.r < from_wall.r * 0.02, "it goes out with the lamp, even at high intensity (%.4f)" % dark.r)
	var open := _read(OPEN_FLOOR)[2].a
	var corner := _read(CORNER)[2].a
	check(corner < open * 0.8, "a corner is less open than the floor (%.2f and %.2f)" % [corner, open])
	finish()


func _read(place: Vector3) -> Array[Color]:
	return read_probe(Vector3i((place / effect.probe_spacing).floor()) - effect._corner)
