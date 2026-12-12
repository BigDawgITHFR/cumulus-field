class_name DebugOverlay
extends CanvasLayer
## F1 stats overlay (FPS, GPU/CPU frame time, clouds GPU time, AA/upscaler mode); F2 toggles grass, F3 toggles clouds.
## F4 (handled by the Upscaler autoload) cycles the AA/upscaler mode.

@export var grass: Node3D
@export var clouds: CloudSystem

@onready var label: Label = $Label

func _ready() -> void:
	visible = false
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)

func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	match event.physical_keycode:
		KEY_F1:
			visible = not visible
		KEY_F2:
			grass.visible = not grass.visible
		KEY_F3:
			clouds.set_enabled(not clouds.enabled)

func _process(_delta: float) -> void:
	if not visible:
		return
	label.text = stats_text()

func stats_text() -> String:
	var vp := get_viewport().get_viewport_rid()
	var size := get_viewport().get_visible_rect().size
	return "FPS %d\nGPU %.2f ms\nCPU %.2f ms\nClouds %.2f ms\nGrass %s (F2)  Clouds %s (F3)\n%dx%d%s" % [
		Engine.get_frames_per_second(),
		RenderingServer.viewport_get_measured_render_time_gpu(vp),
		RenderingServer.viewport_get_measured_render_time_cpu(vp) + RenderingServer.get_frame_setup_time_cpu(),
		clouds_ms(),
		"on" if grass.visible else "off",
		"on" if clouds.enabled else "off",
		int(size.x), int(size.y), upscaler_text()]

## AA / upscaler line from the Upscaler autoload ("" when it is not loaded).
func upscaler_text() -> String:
	var up := get_node_or_null("/root/Upscaler")
	if up == null:
		return ""
	var t: String = "\n" + up.status_text()
	var g: Dictionary = up.gpu_ms()
	if float(g.upscale) > 0.0:
		t += "\n3D %.2f ms + upscale %.2f ms (GPU)" % [g.scene, g.upscale]
	return t

## Milliseconds between two named timestamps given in microseconds; -1 if either is missing.
static func timestamp_delta_ms(names: PackedStringArray, times_usec: PackedInt64Array, begin: String, end: String) -> float:
	var b := names.find(begin)
	var e := names.find(end)
	if b < 0 or e < 0:
		return -1.0
	return float(times_usec[e] - times_usec[b]) / 1000.0

## GPU ms of the clouds pass ("clouds_begin" -> "clouds_end"), via CloudsEffect.gpu_times(); -1 when not captured.
func clouds_ms() -> float:
	if clouds == null or not clouds.enabled:
		return -1.0
	return float(clouds.gpu_times().get("total", -1.0))
