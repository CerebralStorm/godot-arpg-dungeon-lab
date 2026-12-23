class_name Orbiter
extends Node3D
## Carries its children around an ellipse, like a circling spell.

@export var radii := Vector2(3.0, 2.0)
@export var seconds_per_lap := 6.0
@export var bob_height := 0.2
@export_range(0.0, 1.0) var start := 0.0

var _center := Vector3.ZERO
var _elapsed := 0.0


func _ready() -> void:
	_center = position


func _process(delta: float) -> void:
	_elapsed += delta
	var angle := TAU * (start + _elapsed / seconds_per_lap)
	position = _center + Vector3(
		cos(angle) * radii.x, sin(angle * 3.0) * bob_height, sin(angle) * radii.y
	)
