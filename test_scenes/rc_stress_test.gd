extends Node3D
## Thirty spells of every shape moving through the room at once.

const SPELL_COUNT := 30
const COLORS: Array[Color] = [
	Color(1.0, 0.45, 0.14), Color(0.3, 0.62, 1.0), Color(0.5, 1.0, 0.35), Color(0.75, 0.35, 1.0)
]


func _ready() -> void:
	var random := RandomNumberGenerator.new()
	random.seed = 11
	for index: int in SPELL_COUNT:
		var carrier := Orbiter.new()
		carrier.position = Vector3(random.randf_range(-5, 5), random.randf_range(0.6, 1.6), random.randf_range(-3, 3))
		carrier.radii = Vector2(random.randf_range(0.8, 2.6), random.randf_range(0.8, 2.6))
		carrier.seconds_per_lap = random.randf_range(2.5, 6.0)
		carrier.start = random.randf()
		carrier.add_child(_make_spell(index, random))
		add_child(carrier)


func _make_spell(index: int, random: RandomNumberGenerator) -> RadianceEmitter3D:
	var spell := RadianceEmitter3D.new()
	spell.shape = index % RadianceEmitter3D.Shape.size() as RadianceEmitter3D.Shape
	spell.color = COLORS[index % COLORS.size()]
	spell.energy = 1.6
	spell.radius = 0.12
	spell.light_range = 5.0
	spell.rotation.z = random.randf_range(0.0, PI)
	if spell.shape == RadianceEmitter3D.Shape.BURST:
		var timer := Timer.new()
		timer.wait_time = random.randf_range(0.7, 1.2)
		timer.autostart = true
		timer.timeout.connect(spell.restart_burst)
		spell.add_child(timer)
	spell.add_child(_make_glow(spell))
	return spell


func _make_glow(spell: RadianceEmitter3D) -> MeshInstance3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = Color.BLACK
	material.emission_enabled = true
	material.emission = spell.color
	material.emission_energy_multiplier = 6.0
	var mesh := CapsuleMesh.new()
	mesh.radius = spell.radius
	mesh.height = spell.radius * 2.0 + (spell.length if spell.shape == RadianceEmitter3D.Shape.CAPSULE else 0.0)
	mesh.material = material
	var glow := MeshInstance3D.new()
	glow.mesh = mesh
	glow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return glow
