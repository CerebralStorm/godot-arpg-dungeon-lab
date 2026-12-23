class_name DungeonRoom
extends Node3D
## A 16 x 12 m stone room: a thin dividing wall with a doorway, pillars and an uneven floor.

const STONE := preload("res://test_scenes/dungeon_stone.gdshader")
const SIZE := Vector2(16.0, 12.0)
const WALL_HEIGHT := 3.0
const DIVIDER_THICKNESS := 0.15
const GRAY := Color(0.36, 0.35, 0.34)
const RED := Color(0.55, 0.14, 0.1)
const TEAL := Color(0.1, 0.36, 0.34)


func _enter_tree() -> void:
	_add_floor()
	var middle := WALL_HEIGHT / 2.0
	_add_box(Vector3(0, middle, -SIZE.y / 2), Vector3(SIZE.x, WALL_HEIGHT, 0.4), GRAY)
	_add_box(Vector3(-SIZE.x / 2, middle, 0), Vector3(0.4, WALL_HEIGHT, SIZE.y), RED)
	_add_box(Vector3(SIZE.x / 2, middle, 0), Vector3(0.4, WALL_HEIGHT, SIZE.y), TEAL)
	# The divider leaves a doorway between z = 1 and z = 3.
	_add_box(Vector3(0, middle, -2.4), Vector3(DIVIDER_THICKNESS, WALL_HEIGHT, 6.8), GRAY)
	_add_box(Vector3(0, middle, 4.5), Vector3(DIVIDER_THICKNESS, WALL_HEIGHT, 3.0), GRAY)
	for place: Vector2 in [Vector2(-4.2, -1.8), Vector2(-2.8, 1.0), Vector2(3.4, -1.4), Vector2(5.2, 0.8)]:
		_add_box(Vector3(place.x, 1.25, place.y), Vector3(0.8, 2.5, 0.8), GRAY)
	_add_box(Vector3(4.2, 0.2, 4.4), Vector3(2.4, 0.4, 1.6), GRAY)
	_add_box(Vector3(4.6, 0.55, 4.8), Vector3(1.4, 0.3, 0.8), GRAY)


func add_wall(center: Vector3, size: Vector3) -> void:
	_add_box(center, size, GRAY)


## Slabs one meter square, each sunk or raised a little.
func _add_floor() -> void:
	var random := RandomNumberGenerator.new()
	random.seed = 7
	for x: int in int(SIZE.x):
		for z: int in int(SIZE.y):
			var center := Vector3(x + 0.5 - SIZE.x / 2, -0.25 + random.randf_range(-0.06, 0.06), z + 0.5 - SIZE.y / 2)
			_add_box(center, Vector3(1.0, 0.5, 1.0), GRAY)


func _add_box(center: Vector3, size: Vector3, tint: Color) -> void:
	var mesh := BoxMesh.new()
	mesh.size = size
	var material := ShaderMaterial.new()
	material.shader = STONE
	material.set_shader_parameter(&"tint", tint)
	mesh.material = material
	var instance := MeshInstance3D.new()
	instance.mesh = mesh
	instance.position = center
	instance.set_meta(RadianceWorld3D.ALBEDO_META, tint)
	add_child(instance)
