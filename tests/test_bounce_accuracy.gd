extends GpuTest
## Compares first-bounce light with a brute-force reference traced on the CPU.

const PLACES: Array[Vector3] = [
	Vector3(-5.5, 1.2, -3.5), Vector3(-1.2, 0.8, -2.0), Vector3(-6.5, 0.8, 1.5), Vector3(-3.5, 1.8, 3.5),
	Vector3(-1.0, 1.2, 4.0), Vector3(1.5, 0.8, 2.0),
]
const RAYS := 1500
const SPELL := Vector3(-3.4, 0.9, -0.6)
const ENERGY := 10.0

var _boxes: Array[AABB] = []
var _albedos: Array[Color] = []


func _run() -> void:
	build_room()
	effect.bounce_falloff = 1.0
	effect.responsiveness = 1.0
	effect.scene_light = false
	var spell := add_spell(SPELL, ENERGY)
	for box: MeshInstance3D in room.find_children("*", "MeshInstance3D", true, false):
		_boxes.append(box.transform * box.mesh.get_aabb())
		var tint: Color = box.get_meta(RadianceWorld3D.ALBEDO_META)
		_albedos.append(tint.srgb_to_linear())
	await draw_frames(30)
	var measured_total := 0.0
	var expected_total := 0.0
	var error_total := 0.0
	for place: Vector3 in PLACES:
		var probe := Vector3i((place / effect.probe_spacing).floor()) - effect._corner
		var measured := read_probe(probe)
		var expected := _reference(probe_position(probe), spell)
		var measured_light := 0.0
		var expected_light := 0.0
		for face: int in RadianceGPU.FACES:
			measured_light += measured[face].get_luminance()
			expected_light += expected[face].get_luminance()
			error_total += absf(measured[face].get_luminance() - expected[face].get_luminance())
		print("  %s cascades %.4f reference %.4f" % [place, measured_light, expected_light])
		measured_total += measured_light
		expected_total += expected_light
	var ratio := measured_total / expected_total
	var error := error_total / expected_total
	check(absf(ratio - 1.0) < 0.15, "total bounce light is %.2f of the reference" % ratio)
	check(error < 0.35, "mean error per direction is %.0f%% of the light" % (error * 100.0))
	finish()


func _reference(origin: Vector3, spell: RadianceEmitter3D) -> Array[Color]:
	var faces: Array[Color] = [Color.BLACK, Color.BLACK, Color.BLACK, Color.BLACK, Color.BLACK, Color.BLACK]
	for ray: int in RAYS:
		# A Fibonacci sphere spreads the rays evenly without noise.
		var y := 1.0 - 2.0 * (ray + 0.5) / RAYS
		var angle := ray * 2.39996323
		var direction := Vector3(cos(angle), 0.0, sin(angle)) * sqrt(1.0 - y * y) + Vector3.UP * y
		var light := _light_from(origin, direction, spell)
		for axis: int in 3:
			var face := axis * 2 + int(direction[axis] < 0.0)
			faces[face] += light * absf(direction[axis]) * 4.0 / RAYS
	return faces


func _light_from(origin: Vector3, direction: Vector3, spell: RadianceEmitter3D) -> Color:
	var nearest := effect.max_distance
	var hit := -1
	for index: int in _boxes.size():
		var point: Variant = _boxes[index].intersects_ray(origin, direction)
		if point is Vector3:
			var place: Vector3 = point
			if origin.distance_to(place) < nearest:
				nearest = origin.distance_to(place)
				hit = index
	if hit < 0:
		return Color.BLACK
	var surface := origin + direction * nearest
	var normal := _box_normal(_boxes[hit], surface)
	var offset := spell.position - surface
	var reach := offset.length()
	var cosine := normal.dot(offset / reach)
	if cosine <= 0.0 or reach >= spell.light_range or _is_blocked(surface + normal * 0.001, spell.position):
		return Color.BLACK
	var window := 1.0 - pow(reach / spell.light_range, 4.0)
	var falloff := window * window / (reach * reach + spell.radius * spell.radius)
	return _albedos[hit] * spell.energy * falloff * cosine


func _box_normal(box: AABB, surface: Vector3) -> Vector3:
	var local := (surface - box.get_center()) / (box.size * 0.5)
	var normal := Vector3.ZERO
	var axis := local.abs().max_axis_index()
	normal[axis] = signf(local[axis])
	return normal


func _is_blocked(from: Vector3, to: Vector3) -> bool:
	for box: AABB in _boxes:
		if box.intersects_segment(from, to) is Vector3:
			return true
	return false
