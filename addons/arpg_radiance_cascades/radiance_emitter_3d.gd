class_name RadianceEmitter3D
extends Node3D
## A glowing sphere, capsule or burst that lights its surroundings.
## Add it to a spell, move it freely, and free it with the spell.

enum Shape { SPHERE, CAPSULE, BURST }

const GROUP := &"radiance_emitters"
## Three RGBA texels: start and radius, end and range, light.
const FLOATS_PER_EMITTER := 12
const LIGHT_AT := 8

@export var shape := Shape.SPHERE
@export var color := Color(1.0, 0.45, 0.14)
## Same scale as OmniLight3D.light_energy.
@export_range(0.0, 64.0, 0.1, "or_greater") var energy := 4.0
@export_range(0.01, 4.0, 0.01, "or_greater") var radius := 0.2
## Distance at which the light has faded out completely.
@export_range(0.1, 40.0, 0.1) var light_range := 8.0
## Capsule only: length between the two end centers, along local Y.
@export_range(0.0, 20.0, 0.1) var length := 1.0
## Burst only: the radius grows this much while the light fades out.
@export_range(1.0, 20.0, 0.1) var burst_growth := 5.0
## Burst only.
@export_range(0.05, 10.0, 0.05) var burst_seconds := 0.6

var _burst_age := 0.0


func _enter_tree() -> void:
	add_to_group(GROUP)


func _process(delta: float) -> void:
	_burst_age += delta


## Starts a burst again from full brightness.
func restart_burst() -> void:
	_burst_age = 0.0


func is_lit() -> bool:
	return is_visible_in_tree() and energy > 0.0 and _fade() > 0.0


func pack_into(data: PackedFloat32Array, offset: int) -> void:
	var half := global_basis.y * length * 0.5 if shape == Shape.CAPSULE else Vector3.ZERO
	var start := global_position - half
	var end := global_position + half
	var fade := _fade()
	var size := radius * lerpf(burst_growth, 1.0, fade) if shape == Shape.BURST else radius
	var light := color.srgb_to_linear() * energy * fade * fade
	var values: Array[float] = [
		start.x, start.y, start.z, size,
		end.x, end.y, end.z, light_range,
		light.r, light.g, light.b, 0.0,
	]
	for index: int in FLOATS_PER_EMITTER:
		data[offset + index] = values[index]


func _fade() -> float:
	return maxf(1.0 - _burst_age / burst_seconds, 0.0) if shape == Shape.BURST else 1.0
