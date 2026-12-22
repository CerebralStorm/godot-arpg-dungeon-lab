class_name GpuTest
extends SceneTree
## Base for tests that need a real GPU. Run with tools/run_tests.sh, never --headless.

var effect: RadianceCascadesEffect
var room: DungeonRoom
var world: RadianceWorld3D
var _failures := 0


func _initialize() -> void:
	# Nodes added before the first frame are not in the tree yet.
	_run.call_deferred()


func _run() -> void:
	assert(false, "Each test overrides _run")


func check(passed: bool, message: String) -> void:
	print("PASS " if passed else "FAIL ", message)
	_failures += int(not passed)


func finish() -> void:
	quit(mini(_failures, 1))


## The test room with its own lighting effect and an overhead camera.
func build_room() -> void:
	effect = RadianceCascadesEffect.new()
	var compositor := Compositor.new()
	compositor.compositor_effects = [effect]
	var camera := Camera3D.new()
	camera.compositor = compositor
	camera.position = Vector3(0, 11.5, 9.8)
	camera.rotation_degrees.x = -50
	camera.fov = 45
	root.add_child(camera)
	room = DungeonRoom.new()
	root.add_child(room)
	world = RadianceWorld3D.new()
	world.effect = effect
	world.geometry_root = room
	root.add_child(world)


func add_spell(place: Vector3, energy: float) -> RadianceEmitter3D:
	var spell := RadianceEmitter3D.new()
	spell.position = place
	spell.color = Color.WHITE
	spell.energy = energy
	spell.light_range = 12.0
	root.add_child(spell)
	return spell


func draw_frames(count: int) -> void:
	while world.is_preparing():
		await process_frame
	for frame: int in count:
		await RenderingServer.frame_post_draw


## Bounce light at a cascade 0 probe, with openness in alpha, one color for each of the six axis directions.
func read_probe(probe: Vector3i) -> Array[Color]:
	var gpu := effect._gpu
	var grid := RadianceGPU.GRID
	var index := probe.x + grid.x * (probe.y + grid.y * probe.z)
	var stride := RadianceGPU.FACES * RadianceGPU.BYTES_PER_LIGHT
	var bytes := RenderingServer.get_rendering_device().buffer_get_data(
		gpu._buffers[RadianceGPU.Binding.BOUNCE_AFTER], index * stride, stride
	)
	var faces: Array[Color] = []
	for face: int in RadianceGPU.FACES:
		var at := face * RadianceGPU.BYTES_PER_LIGHT
		faces.append(Color(
			bytes.decode_half(at), bytes.decode_half(at + 2), bytes.decode_half(at + 4), bytes.decode_half(at + 6)
		))
	return faces


func probe_position(probe: Vector3i) -> Vector3:
	return (Vector3(effect._corner + probe) + Vector3.ONE * 0.5) * effect.probe_spacing
