class_name SceneProbe
extends Node
## Drives a test scene from the command line, after "--":
##   --capture      saves every camera at every shot time, then quits.
##   --benchmark=N  measures N frames with VSync off, logs the result, then quits.
##                  The camera pans at walking pace, so the light volume has to move too.
## With neither argument the scene simply plays.

const OUTPUT_DIR := "res://debug_captures"
const WARM_UP_FRAMES := 90
const PAN_WIDTH := 3.0
const WALKING_SPEED := 4.0

@export var cameras: Array[Camera3D] = []
## Seconds of scene time, in ascending order.
@export var shot_times: PackedFloat32Array = [1.0]

var _elapsed := 0.0


func _ready() -> void:
	for argument: String in OS.get_cmdline_user_args():
		if argument == "--capture":
			_capture.call_deferred()
		elif argument.begins_with("--benchmark="):
			_benchmark.call_deferred(argument.get_slice("=", 1).to_int())


func _process(delta: float) -> void:
	if not get_tree().paused:
		_elapsed += delta


func _capture() -> void:
	for time: float in shot_times:
		while _elapsed < time:
			await get_tree().process_frame
		get_tree().paused = true
		for camera: Camera3D in cameras:
			camera.make_current()
			# Temporal effects such as fog and bounce light settle after a cut.
			for frame: int in 40:
				await RenderingServer.frame_post_draw
			var image := get_viewport().get_texture().get_image()
			var file := "%s/%s_%s_%05.2f.png" % [OUTPUT_DIR, _scene_name(), camera.name, time]
			var error := image.save_png(file)
			assert(error == OK, "Could not save %s" % file)
			print("CAPTURE ", file)
		get_tree().paused = false
	get_tree().quit()


func _benchmark(frame_count: int) -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	cameras[0].make_current()
	for frame: int in WARM_UP_FRAMES:
		await RenderingServer.frame_post_draw
	var intervals := PackedFloat64Array()
	var gpu_passes: Dictionary[String, float] = {}
	var previous := Time.get_ticks_usec()
	var home := cameras[0].position
	for frame: int in frame_count:
		cameras[0].position.x = home.x + pingpong(_elapsed * WALKING_SPEED, PAN_WIDTH)
		await RenderingServer.frame_post_draw
		var now := Time.get_ticks_usec()
		intervals.append((now - previous) / 1000.0)
		previous = now
		_add_gpu_passes(gpu_passes)
	intervals.sort()
	var total := 0.0
	for interval: float in intervals:
		total += interval
	var passes: Dictionary[String, float] = {}
	for pass_name: String in gpu_passes:
		var average := gpu_passes[pass_name] / frame_count
		if average >= 0.05:
			passes[pass_name] = snappedf(average, 0.01)
	var size := get_viewport().get_visible_rect().size
	var report := {
		"scene": _scene_name(),
		"resolution": "%dx%d" % [size.x, size.y],
		"driver": RenderingServer.get_current_rendering_driver_name(),
		"adapter": RenderingServer.get_video_adapter_name(),
		"frames": frame_count,
		"mean_fps": snappedf(1000.0 * frame_count / total, 0.1),
		"median_ms": snappedf(intervals[frame_count / 2], 0.01),
		"p95_ms": snappedf(intervals[int(frame_count * 0.95)], 0.01),
		"p99_ms": snappedf(intervals[int(frame_count * 0.99)], 0.01),
		"gpu_pass_ms": passes,
	}
	print("BENCHMARK ", JSON.stringify(report, "  ", false))
	get_tree().quit()


## Sums the time from each GPU timestamp to the next. Godot 4.7 on Metal reports only zeros.
func _add_gpu_passes(totals: Dictionary[String, float]) -> void:
	var device := RenderingServer.get_rendering_device()
	for index: int in device.get_captured_timestamps_count() - 1:
		var start := device.get_captured_timestamp_gpu_time(index)
		var end := device.get_captured_timestamp_gpu_time(index + 1)
		if end > start:
			var label := device.get_captured_timestamp_name(index)
			totals[label] = totals.get(label, 0.0) + (end - start) / 1_000_000.0


func _scene_name() -> String:
	return get_tree().current_scene.scene_file_path.get_file().get_basename()
