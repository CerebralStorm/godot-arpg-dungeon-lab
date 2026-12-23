extends GpuTest
## Puts a bright spell right behind the thin wall and measures the side it cannot reach.

const HIDDEN: Array[Vector3] = [
	Vector3(0.12, 1.0, -3.5), Vector3(0.12, 2.0, -4.5), Vector3(0.3, 0.1, -4.0), Vector3(0.8, 0.1, -5.0),
]
const LIT: Array[Vector3] = [Vector3(-1.5, 0.1, -4.0), Vector3(-2.0, 0.1, -4.5), Vector3(-2.5, 0.1, -3.0)]


func _run() -> void:
	build_room()
	# Shut the doorway, so any light on the far side is a leak and not a real bounce.
	# A turned and stretched copy in a MultiMesh must block light like any other wall.
	var door := MultiMeshInstance3D.new()
	door.multimesh = MultiMesh.new()
	door.multimesh.transform_format = MultiMesh.TRANSFORM_3D
	door.multimesh.mesh = BoxMesh.new()
	door.multimesh.instance_count = 1
	var size := Vector3(2.0, DungeonRoom.WALL_HEIGHT, DungeonRoom.DIVIDER_THICKNESS)
	var turned := Basis(Vector3.UP, PI / 2.0) * Basis.from_scale(size)
	door.multimesh.set_instance_transform(0, Transform3D(turned, Vector3.ZERO))
	door.position = Vector3(0, DungeonRoom.WALL_HEIGHT / 2.0, 2)
	room.add_child(door)
	world.rebuild_geometry()
	var spell := add_spell(Vector3(-0.7, 0.9, -4.0), 20.0)
	root.get_camera_3d().position = Vector3(3.0, 7.0, 0.5)
	root.get_camera_3d().look_at(Vector3(-0.5, 0.5, -4.0))
	await draw_frames(60)
	var image := root.get_texture().get_image()
	image.save_png("res://debug_captures/test_light_leak.png")
	spell.energy = 0.0
	await draw_frames(60)
	var unlit := root.get_texture().get_image()
	var hidden := _added_light(image, unlit, HIDDEN)
	var lit := _added_light(image, unlit, LIT)
	check(lit > 0.05, "the lit side is bright (%.3f)" % lit)
	check(hidden < lit * 0.01, "the hidden side gets %.2f%% of that light" % (100.0 * hidden / lit))
	finish()


## The most light the spell adds at any of the places.
func _added_light(image: Image, unlit: Image, places: Array[Vector3]) -> float:
	var most := 0.0
	for place: Vector3 in places:
		var pixel := Vector2i(root.get_camera_3d().unproject_position(place))
		var with_spell := image.get_pixelv(pixel).srgb_to_linear().get_luminance()
		most = maxf(most, with_spell - unlit.get_pixelv(pixel).srgb_to_linear().get_luminance())
	return most
