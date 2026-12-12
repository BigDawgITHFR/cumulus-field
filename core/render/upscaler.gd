extends Node
## Autoload "Upscaler": anti-aliasing / upscaler mode switch. F4 cycles modes.
##
## Startup mode is DEFAULT_MODE (FSR 4 Quality). FSR2_2 (engine built-in, the project setting) and OFF only change the root viewport's scaling settings.
## The experimental FSR4_* / XESS_* modes render the 3D world through a SubViewport (render size, a
## jittered mirror of the player's camera, use_taa off, bilinear 1.0) and hand its tonemapped colour plus
## depth/velocity (copied by UpscalerCaptureEffect) to the UpscalerBridge GDExtension, which upscales on
## Godot's Vulkan queue right after the frame is submitted (frame_post_draw). The result is drawn by a
## full-screen TextureRect on canvas layer OUTPUT_LAYER, below the film grade (layer 10), one frame later.
## Any failure logs a warning and falls back to FSR2_2.

enum Mode { FSR2_2, FSR4_NATIVE_AA, FSR4_QUALITY, XESS_NATIVE_AA, XESS_QUALITY, OFF }

const MODE_NAMES := {
	Mode.FSR2_2: "FSR 2.2 (built-in)",
	Mode.FSR4_NATIVE_AA: "FSR 4 Native AA",
	Mode.FSR4_QUALITY: "FSR 4 Quality",
	Mode.XESS_NATIVE_AA: "XeSS Native AA",
	Mode.XESS_QUALITY: "XeSS Quality",
	Mode.OFF: "Off (no AA)",
}
## UpscalerBridge.Backend / .Quality values (mirrored so this script parses without the extension).
const BACKEND_NONE := 0
const BACKEND_FSR := 1
const BACKEND_XESS := 2
const QUALITY_NATIVE_AA := 0
const QUALITY_QUALITY := 1
const OUTPUT_LAYER := 5
const BRIDGE_CLASS := "UpscalerBridge"
## Mode applied at startup (user's choice). Falls back to FSR2_2 if the extension can't initialise.
const DEFAULT_MODE := Mode.FSR4_QUALITY

signal mode_changed(mode: Mode)

## Active (applied) mode, and what was last asked for.
var mode := Mode.FSR2_2
var requested := Mode.FSR2_2
## Last failure per mode (Mode -> String), shown in the debug overlay.
var errors := {}
## Proceed with XeSS even though Godot's VkDevice lacks its required extensions (undefined behaviour).
var allow_unsafe_xess := false
## Godot's velocity buffer holds (previous - current) screen position in UV units, jitter included
## (measured: static camera -> velocity * size == -(jitter delta)). FSR/XeSS want pixels toward the
## previous frame, so the scale is +render size. (-1, -1) visibly breaks the history (shimmer).
var mv_sign := Vector2(1.0, 1.0)
## Debug: flips the projection jitter relative to the value reported to the upscaler (should stay (1, 1)).
var jitter_sign := Vector2(1.0, 1.0)
## Debug: report the jitter of frame (n - jitter_lag) to the upscaler (should stay 0).
var jitter_lag := 0
var sharpness := 0.0

var bridge: Object # UpscalerBridge, null when the extension is missing
var _rig: Node
var _sub: SubViewport
var _cam: Camera3D
var _effect: CompositorEffect
var _output_rect: TextureRect
var _source_cam: Camera3D
var _frame := 0
var _reset := true
var _last_display := Vector2i.ZERO

# ------------------------------------------------------------------ pure logic (unit tested)

static func next_mode(m: Mode) -> Mode:
	return ((int(m) + 1) % Mode.size()) as Mode

static func backend_for(m: Mode) -> int:
	match m:
		Mode.FSR4_NATIVE_AA, Mode.FSR4_QUALITY:
			return BACKEND_FSR
		Mode.XESS_NATIVE_AA, Mode.XESS_QUALITY:
			return BACKEND_XESS
	return BACKEND_NONE

static func quality_for(m: Mode) -> int:
	return QUALITY_QUALITY if m in [Mode.FSR4_QUALITY, Mode.XESS_QUALITY] else QUALITY_NATIVE_AA

static func is_custom(m: Mode) -> bool:
	return backend_for(m) != BACKEND_NONE

## Mode that ends up active when `m` was requested and its backend did (`ok`) or did not initialise.
static func resolve_mode(m: Mode, ok: bool) -> Mode:
	return m if (ok or not is_custom(m)) else Mode.FSR2_2

## Camera3D frustum offset (near-plane units) that shifts the image by `jitter_px` render pixels,
## using the FSR/XeSS convention (NDC += (2jx/W, -2jy/H)). fov in degrees, keep-height.
static func jitter_frustum_offset(jitter_px: Vector2, fov_deg: float, near: float, render_size: Vector2i) -> Vector2:
	var h := 2.0 * near * tan(deg_to_rad(fov_deg) * 0.5)
	return Vector2(-jitter_px.x, jitter_px.y) * (h / float(render_size.y))

static func frustum_size(fov_deg: float, near: float) -> float:
	return 2.0 * near * tan(deg_to_rad(fov_deg) * 0.5)

# ------------------------------------------------------------------ runtime

func _ready() -> void:
	process_priority = 1000 # after the player moved its camera
	if ClassDB.class_exists(BRIDGE_CLASS):
		bridge = ClassDB.instantiate(BRIDGE_CLASS)
	get_viewport().size_changed.connect(_on_size_changed)
	var start_mode := DEFAULT_MODE
	# Command line (after "--"): --upscaler=<mode name, e.g. fsr4_native_aa>  --upscaler-bench=<out dir>
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--upscaler="):
			var key := arg.get_slice("=", 1).to_upper()
			if Mode.has(key):
				start_mode = Mode[key]
		elif arg.begins_with("--upscaler-mv="):
			mv_sign = _parse_v2(arg.get_slice("=", 1))
		elif arg.begins_with("--upscaler-fsr-version=") and bridge:
			bridge.set_fsr_version_prefix(arg.get_slice("=", 1)) # e.g. "3." to A/B against FSR 3.1
		elif arg == "--upscaler-debug-view" and bridge:
			bridge.set_debug_view(true)
		elif arg.begins_with("--upscaler-lag="):
			jitter_lag = arg.get_slice("=", 1).to_int()
		elif arg.begins_with("--upscaler-jitter="):
			jitter_sign = _parse_v2(arg.get_slice("=", 1))
		elif arg.begins_with("--upscaler-bench="):
			var bench: Node = load("res://core/render/upscaler_bench.gd").new()
			bench.out_dir = arg.get_slice("=", 1)
			add_child(bench)
	# The project setting (FSR 2.2) is what the engine starts with; switch to the default mode once
	# rendering is up. Skipped headless (tests, imports), where there is no Vulkan device to upscale on.
	if start_mode != Mode.FSR2_2 and DisplayServer.get_name() != "headless":
		_apply_after_frames.call_deferred(start_mode)

static func _parse_v2(s: String) -> Vector2:
	return Vector2(s.get_slice(",", 0).to_float(), s.get_slice(",", 1).to_float())

func _apply_after_frames(m: Mode) -> void:
	for i in 20:
		await get_tree().process_frame
	set_mode(m)

func _exit_tree() -> void:
	_teardown()
	if bridge:
		bridge.destroy()

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.physical_keycode == KEY_F4:
		cycle()
		get_viewport().set_input_as_handled()

func cycle() -> Mode:
	return set_mode(next_mode(requested))

func mode_name(m: Mode = mode) -> String:
	return MODE_NAMES[m]

## Human-readable status line for the F1 overlay.
func status_text() -> String:
	var s := "AA %s (F4)" % mode_name(mode)
	if is_custom(mode) and bridge:
		var st: Dictionary = bridge.get_stats()
		var rs: Vector2i = st.render_size
		s += "  %s %s  %dx%d" % [st.backend, st.version, rs.x, rs.y]
	if requested != mode:
		s += "\n%s failed -> fallback: %s" % [mode_name(requested), str(errors.get(requested, "?")).left(140)]
	return s

## GPU ms of the 3D render (+ the upscaler pass for custom modes).
func gpu_ms() -> Dictionary:
	if is_custom(mode) and _sub:
		return {
			"scene": RenderingServer.viewport_get_measured_render_time_gpu(_sub.get_viewport_rid()),
			"upscale": float(bridge.get_stats().gpu_ms) if bridge else -1.0,
		}
	return {"scene": RenderingServer.viewport_get_measured_render_time_gpu(get_viewport().get_viewport_rid()), "upscale": 0.0}

func set_mode(m: Mode) -> Mode:
	requested = m
	_teardown()
	var ok := true
	if is_custom(m):
		ok = _build_custom(m)
		if not ok:
			push_warning("[Upscaler] %s unavailable: %s -- falling back to %s" % [mode_name(m), errors.get(m, ""), mode_name(Mode.FSR2_2)])
			_teardown()
	mode = resolve_mode(m, ok)
	if not is_custom(mode):
		_apply_builtin(mode)
	print("[Upscaler] mode: %s" % mode_name(mode))
	mode_changed.emit(mode)
	return mode

func _apply_builtin(m: Mode) -> void:
	var vp := get_viewport()
	vp.disable_3d = false
	vp.scaling_3d_scale = 1.0
	if m == Mode.OFF:
		vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
		vp.use_taa = false
	else:
		vp.scaling_3d_mode = ProjectSettings.get_setting("rendering/scaling_3d/mode", Viewport.SCALING_3D_MODE_FSR2) as Viewport.Scaling3DMode
		vp.scaling_3d_scale = ProjectSettings.get_setting("rendering/scaling_3d/scale", 1.0)
		vp.use_taa = ProjectSettings.get_setting("rendering/anti_aliasing/quality/use_taa", false)

func _display_size() -> Vector2i:
	return Vector2i(get_viewport().get_visible_rect().size)

func _build_custom(m: Mode) -> bool:
	if bridge == null:
		errors[m] = "UpscalerBridge GDExtension not loaded"
		return false
	_source_cam = get_viewport().get_camera_3d()
	if _source_cam == null:
		errors[m] = "no current Camera3D in the root viewport"
		return false
	var display := _display_size()
	if not bridge.create(backend_for(m), quality_for(m), display, allow_unsafe_xess):
		errors[m] = bridge.get_last_error()
		return false
	var render: Vector2i = bridge.get_render_size()
	_last_display = display

	_rig = Node.new()
	_rig.name = "UpscalerRig"
	add_child(_rig)
	_sub = SubViewport.new()
	_sub.name = "SceneRender"
	_sub.size = render
	_sub.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_sub.use_taa = false
	_sub.msaa_3d = Viewport.MSAA_DISABLED
	_sub.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	_sub.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
	_sub.scaling_3d_scale = 1.0
	_sub.audio_listener_enable_3d = false
	# Upscaling needs a negative mip bias so textures stay as sharp as at display resolution.
	_sub.texture_mipmap_bias = log(float(render.x) / float(display.x)) / log(2.0) if render.x < display.x else 0.0
	_sub.positional_shadow_atlas_size = get_viewport().positional_shadow_atlas_size
	_sub.mesh_lod_threshold = get_viewport().mesh_lod_threshold
	_rig.add_child(_sub)
	RenderingServer.viewport_set_measure_render_time(_sub.get_viewport_rid(), true)

	_cam = Camera3D.new()
	_cam.name = "JitteredCamera"
	_effect = UpscalerCaptureEffect.new()
	_effect.depth_target = bridge.get_depth_texture()
	_effect.velocity_target = bridge.get_velocity_texture()
	var comp := Compositor.new()
	var effects: Array[CompositorEffect] = []
	var we := _find_world_environment()
	if we and we.compositor:
		effects.append_array(we.compositor.compositor_effects) # e.g. clouds: composited in 3D, so upscaled too
	effects.append(_effect)
	comp.compositor_effects = effects
	_cam.compositor = comp
	_sub.add_child(_cam)
	_cam.current = true
	_sync_camera(Vector2.ZERO)

	var layer := CanvasLayer.new()
	layer.layer = OUTPUT_LAYER
	_rig.add_child(layer)
	# 1-px probe: the root canvas samples the SubViewport texture last thing in the frame, so Godot's
	# render graph leaves it in SHADER_READ_ONLY_OPTIMAL, the layout the upscaler reads it in.
	var probe := TextureRect.new()
	probe.texture = _sub.get_texture()
	probe.size = Vector2(1, 1)
	probe.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	probe.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(probe)
	_output_rect = TextureRect.new()
	var tex := Texture2DRD.new()
	tex.texture_rd_rid = bridge.get_output_texture()
	_output_rect.texture = tex
	var mat := ShaderMaterial.new()
	mat.shader = load("res://addons/upscalers/shaders/opaque_output.gdshader")
	_output_rect.material = mat
	_output_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_output_rect.stretch_mode = TextureRect.STRETCH_SCALE
	_output_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_output_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(_output_rect)

	get_viewport().disable_3d = true
	bridge.set_color_input(RenderingServer.texture_get_rd_texture(_sub.get_texture().get_rid()))
	_frame = 0
	_reset = true
	return true

func _teardown() -> void:
	if _output_rect and _output_rect.texture is Texture2DRD:
		(_output_rect.texture as Texture2DRD).texture_rd_rid = RID()
	if _effect:
		_effect.depth_target = RID()
		_effect.velocity_target = RID()
		_effect.enabled = false
	if _rig:
		_rig.queue_free()
		remove_child(_rig)
	_rig = null
	_sub = null
	_cam = null
	_effect = null
	_output_rect = null
	if bridge and bridge.is_active():
		bridge.destroy()
	get_viewport().disable_3d = false

func _find_world_environment() -> WorldEnvironment:
	var found := get_tree().root.find_children("*", "WorldEnvironment", true, false)
	return found[0] as WorldEnvironment if not found.is_empty() else null

func _sync_camera(jitter_px: Vector2) -> void:
	var src := _source_cam
	_cam.global_transform = src.global_transform
	_cam.cull_mask = src.cull_mask
	_cam.environment = src.environment
	_cam.attributes = src.attributes
	_cam.keep_aspect = Camera3D.KEEP_HEIGHT
	_cam.projection = Camera3D.PROJECTION_FRUSTUM
	_cam.near = src.near
	_cam.far = src.far
	_cam.size = frustum_size(src.fov, src.near)
	_cam.frustum_offset = jitter_frustum_offset(jitter_px, src.fov, src.near, _sub.size)

func _process(delta: float) -> void:
	if not is_custom(mode) or bridge == null or _sub == null:
		return
	if not is_instance_valid(_source_cam) or not _source_cam.is_inside_tree():
		set_mode(Mode.FSR2_2)
		return
	if bridge.get_last_error() != "" and int(bridge.get_stats().dispatch_errors) > 3:
		errors[mode] = bridge.get_last_error()
		var failed := mode
		set_mode(Mode.FSR2_2)
		requested = failed
		return
	_frame += 1
	var jitter: Vector2 = bridge.get_jitter(_frame)
	_sync_camera(jitter * jitter_sign)
	var render: Vector2i = _sub.size
	bridge.submit_frame({
		"jitter": bridge.get_jitter(_frame - jitter_lag) if jitter_lag != 0 else jitter,
		"mv_scale": Vector2(render) * mv_sign,
		"near": _source_cam.near,
		"far": _source_cam.far,
		"fov_y": deg_to_rad(_source_cam.fov),
		"dt_ms": delta * 1000.0,
		"reset": _reset,
		"sharpness": sharpness,
	})
	_reset = false

func _on_size_changed() -> void:
	if is_custom(mode) and _display_size() != _last_display:
		set_mode.call_deferred(mode)
