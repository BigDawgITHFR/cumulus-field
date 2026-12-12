extends Node
## Standalone AA/upscaler comparison (started by the Upscaler autoload with `-- --upscaler-bench=<dir>`).
## For every mode: fixed view (yaw 3.75, pitch -0.1), settle, measure uncapped frame time + GPU times,
## save <dir>/aa2_<mode>.jpg, a 2x crop (_zoom), a mid-turn frame (_turn), a temporal-stability
## number (mean abs difference of the crop between consecutive static frames, averaged over 12 pairs, without the film grade,
## wind frozen, 0-255 per channel), then quit.
## Run with --disable-vsync for meaningful frame times.

const YAW := 3.75
const PITCH := -0.1
const SETTLE_FRAMES := 120
const MEASURE_FRAMES := 240
const TURN_SPEED := 1.2 # rad/s
const STABILITY_PAIRS := 12

var out_dir := "user://aa_bench"
var modes: Array = []
## Hold the grass wind still while measuring, so the stability number measures shimmer, not wind.
var freeze_wind := true

func _process(_delta: float) -> void:
	if freeze_wind:
		RenderingServer.global_shader_parameter_set("wind_time", 100.0)

func _ready() -> void:
	process_priority = 2000 # after LiminalScene sets wind_time
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--upscaler-bench-modes="):
			for k in arg.get_slice("=", 1).split(","):
				modes.append(get_parent().Mode[k.to_upper()])
		elif arg == "--upscaler-bench-wind":
			freeze_wind = false
	_run.call_deferred()

func _player() -> Node:
	var scene := get_tree().current_scene
	return scene.get_node_or_null("Player") if scene else null

func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame

func _grab() -> Image:
	await RenderingServer.frame_post_draw
	return get_viewport().get_texture().get_image()

func _crop(img: Image) -> Image:
	var w := img.get_width()
	var h := img.get_height()
	return img.get_region(Rect2i(int(w * 0.375), int(h * 0.6), int(w * 0.25), int(h * 0.25)))

static func mean_abs_diff(a: Image, b: Image) -> float:
	var sum := 0.0
	var n := 0
	for y in range(0, a.get_height(), 2):
		for x in range(0, a.get_width(), 2):
			var ca := a.get_pixel(x, y)
			var cb := b.get_pixel(x, y)
			sum += absf(ca.r - cb.r) + absf(ca.g - cb.g) + absf(ca.b - cb.b)
			n += 3
	return 255.0 * sum / maxf(float(n), 1.0)

## Static camera: Godot's velocity should equal the jitter delta. Records (jitter sent, velocity read).
func _velocity_probe(up: Node) -> Array:
	var rd := RenderingServer.get_rendering_device()
	var tex: RID = up.bridge.get_velocity_texture()
	var fmt := rd.texture_get_format(tex)
	var out := []
	for i in 8:
		if i >= 4:
			_player().yaw += 0.002 # ~0.002 rad/frame: known camera motion for the last 4 samples
		await get_tree().process_frame
		var j: Vector2 = up.bridge.get_jitter(up._frame)
		var data := rd.texture_get_data(tex, 0)
		var sum := Vector2.ZERO
		var n := 0
		for y in range(fmt.height / 2 - 8, fmt.height / 2 + 8, 4):
			for x in range(fmt.width / 2 - 8, fmt.width / 2 + 8, 4):
				var o := (y * fmt.width + x) * 4
				sum += Vector2(data.decode_half(o), data.decode_half(o + 2))
				n += 1
		var v := sum / n
		out.append({"turning": i >= 4, "frame": up._frame, "jitter": [j.x, j.y], "vel_px": [v.x * fmt.width, v.y * fmt.height]})
	var dtex: RID = up.bridge.get_depth_texture()
	var dd := rd.texture_get_data(dtex, 0)
	var c := ((fmt.height / 2) * fmt.width + fmt.width / 2) * 4
	out.append({"depth_center": dd.decode_float(c), "depth_bottom": dd.decode_float(((fmt.height - 4) * fmt.width + fmt.width / 2) * 4),
		"frames_copied": up._effect.frames_copied, "effect_enabled": up._effect.enabled})
	return out

func _run() -> void:
	var up := get_parent()
	DirAccess.make_dir_recursive_absolute(out_dir)
	await _frames(60)
	var player := _player()
	if player == null:
		push_error("bench: no Player")
		get_tree().quit(2)
		return
	var results := {}
	var all_modes: Array = modes if not modes.is_empty() else up.Mode.values()
	for m in all_modes:
		var got: int = up.set_mode(m)
		var key: String = up.Mode.keys()[m].to_lower()
		var r := {"requested": up.mode_name(m), "active": up.mode_name(got), "error": str(up.errors.get(m, ""))}
		player.yaw = YAW
		player.pitch = PITCH
		await _frames(SETTLE_FRAMES)
		# Uncapped frame time + GPU times.
		var t0 := Time.get_ticks_usec()
		var scene_ms := 0.0
		var up_ms := 0.0
		for i in MEASURE_FRAMES:
			await get_tree().process_frame
			var g: Dictionary = up.gpu_ms()
			scene_ms += float(g.scene)
			up_ms += maxf(float(g.upscale), 0.0)
		r["frame_ms"] = float(Time.get_ticks_usec() - t0) / 1000.0 / MEASURE_FRAMES
		r["gpu_scene_ms"] = scene_ms / MEASURE_FRAMES
		r["gpu_upscale_ms"] = up_ms / MEASURE_FRAMES
		if up.bridge and up.is_custom(got):
			r["bridge"] = up.bridge.get_stats()
		if up.bridge and up.is_custom(got):
			r["velocity_probe"] = await _velocity_probe(up)
			player.yaw = YAW
			await _frames(60)
			# Raw textures: what the upscaler wrote vs. the jittered input it read.
			var rd := RenderingServer.get_rendering_device()
			var otex: RID = up.bridge.get_output_texture()
			var ofmt := rd.texture_get_format(otex)
			var oimg := Image.create_from_data(ofmt.width, ofmt.height, false, Image.FORMAT_RGBA8, rd.texture_get_data(otex, 0))
			oimg.save_png(out_dir.path_join("raw_%s_output.png" % key))
			up._sub.get_texture().get_image().save_png(out_dir.path_join("raw_%s_input.png" % key))
			r["root_disable_3d"] = get_viewport().disable_3d
			r["output_alpha_center"] = oimg.get_pixel(ofmt.width / 2, ofmt.height / 2).a
		# Stability: film grain is animated, so hide the grade for the two comparison frames.
		var grade := get_tree().current_scene.get_node_or_null("FilmGrade") as CanvasLayer
		if grade:
			grade.visible = false
		await _frames(2)
		var a := await _grab()
		var a2: Image
		var diff_sum := 0.0
		var diffs := []
		var prev := _crop(a)
		for i in STABILITY_PAIRS:
			a2 = await _grab()
			var cur := _crop(a2)
			var d := mean_abs_diff(prev, cur)
			diffs.append(snappedf(d, 0.01))
			diff_sum += d
			prev = cur
			cur.save_png(out_dir.path_join("stab_%s_%d.png" % [key, i]))
		r["static_crop_diffs"] = diffs
		r["static_crop_diff"] = diff_sum / STABILITY_PAIRS
		if grade:
			grade.visible = true
		await _frames(2)
		var b := await _grab()
		if got == m:
			b.save_jpg(out_dir.path_join("aa2_%s.jpg" % key), 0.92)
			var z := _crop(b)
			z.resize(z.get_width() * 2, z.get_height() * 2, Image.INTERPOLATE_NEAREST)
			z.save_jpg(out_dir.path_join("aa2_%s_zoom.jpg" % key), 0.92)
			# Mid-turn frame (ghosting): turn for ~0.4 s, grab while still turning.
			for i in 24:
				player.yaw += TURN_SPEED * get_process_delta_time()
				await get_tree().process_frame
			player.yaw += TURN_SPEED * get_process_delta_time()
			var t := await _grab()
			t.save_jpg(out_dir.path_join("aa2_%s_turn.jpg" % key), 0.92)
		results[key] = r
		print("[bench] %s: %s" % [key, JSON.stringify(r)])
	var f := FileAccess.open(out_dir.path_join("aa2_results.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify(results, "  "))
	f.close()
	up.set_mode(up.Mode.FSR2_2)
	await _frames(5)
	get_tree().quit(0)
