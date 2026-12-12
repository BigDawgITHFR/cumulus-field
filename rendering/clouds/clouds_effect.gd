@tool
class_name CloudsEffect
extends CompositorEffect

const MAX_TOWERS := 20
const LIGHT_RES := 48
const SHAPE_RES := 128
const DETAIL_RES := 32
const SHADER_DIR := "res://rendering/clouds/shaders/"
const SHADER_FILES := {"noise": "cloud_noise_bake", "light": "cloud_light_bake", "march": "cloud_march", "composite": "cloud_composite"}

@export var sun_color := Color(1.0, 0.95, 0.86)
@export var sun_intensity := 4.0
@export var density_scale := 1.0
@export var extinction := 0.006
@export var ambient_bottom := Color(0.10, 0.13, 0.18)
@export var ambient_top := Color(0.40, 0.45, 0.52)
@export var haze_color := Color(0.62, 0.72, 0.82)
@export var haze_distance := 60000.0
@export var shape_scale := 1.0 / 1200.0
@export var detail_scale := 1.0 / 450.0
@export var erosion := 0.75
@export var billow_warp := 450.0 # m, domain warp of the blob field (cauliflower bulges)
@export var near_fade := 6000.0
@export var far_fade := 37000.0
@export var planet_radius := 6371000.0

# Fed every frame by CloudSystem (main thread).
var sun_direction := Vector3(0.0, 0.34, -0.94)
var tower_data := PackedFloat32Array()
var tower_count := 0
var wind_offset := Vector3.ZERO
var time := 0.0

var rd: RenderingDevice
var _shaders := {}
var _pipelines := {}
var _params_buf: RID
var _towers_buf: RID
var _shape_tex: RID
var _detail_tex: RID
var _light_tex: RID
var _lin_repeat: RID
var _lin_clamp: RID
var _nearest: RID
var _march_tex: RID
var _dist_tex: RID
var _size := Vector2i.ZERO
var _frame := 0
var _bake_tower := 0
var _baked := false
var _prev := {}

func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_POST_TRANSPARENT
	rd = RenderingServer.get_rendering_device()
	RenderingServer.call_on_render_thread(_create_resources)

func _notification(what: int) -> void:
	if what != NOTIFICATION_PREDELETE or rd == null:
		return
	for rid in _owned_rids():
		if rid.is_valid():
			rd.free_rid(rid)
	for s in _shaders.values():
		rd.free_rid(s)

func _owned_rids() -> Array[RID]:
	return [_params_buf, _towers_buf, _shape_tex, _detail_tex, _light_tex, _lin_repeat, _lin_clamp, _nearest, _march_tex, _dist_tex]

# ---------- setup ----------

func _create_resources() -> void:
	for key in ["noise", "light", "march", "composite"]:
		_load_shader(key)
	_params_buf = rd.uniform_buffer_create(256)
	_towers_buf = rd.storage_buffer_create(MAX_TOWERS * 72 * 4)
	_shape_tex = _make_tex3d(SHAPE_RES, SHAPE_RES, SHAPE_RES, RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM)
	_detail_tex = _make_tex3d(DETAIL_RES, DETAIL_RES, DETAIL_RES, RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM)
	_light_tex = _make_tex3d(LIGHT_RES, LIGHT_RES, LIGHT_RES * MAX_TOWERS, RenderingDevice.DATA_FORMAT_R16_SFLOAT)
	_lin_repeat = _make_sampler(RenderingDevice.SAMPLER_REPEAT_MODE_REPEAT, true)
	_lin_clamp = _make_sampler(RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE, true)
	_nearest = _make_sampler(RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE, false)
	_bake_noise()

func _load_shader(key: String) -> void:
	var file: RDShaderFile = load(SHADER_DIR + SHADER_FILES[key] + ".glsl")
	var spirv := file.get_spirv()
	if spirv.compile_error_compute != "":
		push_error("%s.glsl: %s" % [SHADER_FILES[key], spirv.compile_error_compute])
		return
	var s := rd.shader_create_from_spirv(spirv)
	_shaders[key] = s
	_pipelines[key] = rd.compute_pipeline_create(s)

func _make_tex3d(w: int, h: int, d: int, fmt: int) -> RID:
	var tf := RDTextureFormat.new()
	tf.texture_type = RenderingDevice.TEXTURE_TYPE_3D
	tf.width = w
	tf.height = h
	tf.depth = d
	tf.format = fmt
	tf.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_STORAGE_BIT
	return rd.texture_create(tf, RDTextureView.new())

func _make_tex2d(size: Vector2i, fmt: int) -> RID:
	var tf := RDTextureFormat.new()
	tf.texture_type = RenderingDevice.TEXTURE_TYPE_2D
	tf.width = size.x
	tf.height = size.y
	tf.format = fmt
	tf.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_STORAGE_BIT
	return rd.texture_create(tf, RDTextureView.new())

func _make_sampler(repeat: int, linear: bool) -> RID:
	var ss := RDSamplerState.new()
	var filter := RenderingDevice.SAMPLER_FILTER_LINEAR if linear else RenderingDevice.SAMPLER_FILTER_NEAREST
	ss.min_filter = filter
	ss.mag_filter = filter
	ss.repeat_u = repeat
	ss.repeat_v = repeat
	ss.repeat_w = repeat
	return rd.sampler_create(ss)

# ---------- uniform helpers ----------

func _u(type: int, binding: int, ids: Array[RID]) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = type
	u.binding = binding
	for id in ids:
		u.add_id(id)
	return u

func _u_image(binding: int, tex: RID) -> RDUniform:
	return _u(RenderingDevice.UNIFORM_TYPE_IMAGE, binding, [tex])

func _u_sampled(binding: int, sampler: RID, tex: RID) -> RDUniform:
	return _u(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, binding, [sampler, tex])

func _common_uniforms(with_light: bool) -> Array[RDUniform]:
	var u: Array[RDUniform] = [
		_u(RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER, 0, [_params_buf]),
		_u(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 1, [_towers_buf]),
		_u_sampled(2, _lin_repeat, _shape_tex),
		_u_sampled(3, _lin_repeat, _detail_tex),
	]
	if with_light:
		u.append(_u_sampled(4, _lin_clamp, _light_tex))
	return u

func _dispatch(key: String, sets: Array, push: PackedByteArray, groups: Vector3i) -> void:
	var cl := rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(cl, _pipelines[key])
	for i in sets.size():
		rd.compute_list_bind_uniform_set(cl, sets[i], i)
	rd.compute_list_set_push_constant(cl, push, push.size())
	rd.compute_list_dispatch(cl, groups.x, groups.y, groups.z)
	rd.compute_list_end()

# ---------- resolution policy (Task 9 changes these four) ----------

func _target_size(full: Vector2i) -> Vector2i:
	return full

func _march_size(full: Vector2i) -> Vector2i:
	return full

func _march_offset() -> Vector2i:
	return Vector2i.ZERO

func _march_stride() -> int:
	return 1

# ---------- per frame ----------

func _bake_noise() -> void:
	for job in [[_shape_tex, SHAPE_RES, 0], [_detail_tex, DETAIL_RES, 1]]:
		var set := UniformSetCacheRD.get_cache(_shaders["noise"], 0, [_u_image(0, job[0])])
		var g := ceili(job[1] / 4.0)
		_dispatch("noise", [set], PackedInt32Array([job[1], job[2], 7, 0]).to_byte_array(), Vector3i(g, g, g))

func _render_callback(_type: int, render_data: RenderData) -> void:
	if _pipelines.size() < 4 or tower_count == 0:
		return
	var buffers := render_data.get_render_scene_buffers() as RenderSceneBuffersRD
	var scene := render_data.get_render_scene_data() as RenderSceneDataRD
	if buffers == null or scene == null:
		return
	var size := buffers.get_internal_size()
	if size.x == 0 or size.y == 0:
		return
	rd.capture_timestamp("clouds_begin")
	_ensure_targets(size)
	_upload(scene, size)
	_bake_light()
	_march()
	_composite(buffers, size)
	rd.capture_timestamp("clouds_end")
	_frame += 1

func _ensure_targets(size: Vector2i) -> void:
	if size == _size:
		return
	_size = size
	for rid in [_march_tex, _dist_tex]:
		if rid.is_valid():
			rd.free_rid(rid)
	var ms := _march_size(size)
	_march_tex = _make_tex2d(ms, RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT)
	_dist_tex = _make_tex2d(ms, RenderingDevice.DATA_FORMAT_R32_SFLOAT)
	_on_resize(size)

func _on_resize(_full: Vector2i) -> void:
	pass

func _sky_depth() -> float:
	return 0.0 if Engine.get_version_info().hex >= 0x040300 else 1.0

func _v4(f: PackedFloat32Array, v: Vector3, w: float) -> void:
	f.append_array([v.x, v.y, v.z, w])

func _c3(c: Color) -> Vector3:
	return Vector3(c.r, c.g, c.b)

func _upload(scene: RenderSceneDataRD, size: Vector2i) -> void:
	var cam := scene.get_cam_transform()
	var proj := scene.get_cam_projection()
	var cur := {
		"pos": cam.origin, "right": cam.basis.x.normalized(), "up": cam.basis.y.normalized(),
		"fwd": -cam.basis.z.normalized(),
		# abs(): the render projection is Y-flipped in 4.7 (proj.y.y < 0).
		"tx": absf(1.0 / proj.x.x), "ty": absf(1.0 / proj.y.y),
	}
	if _prev.is_empty():
		_prev = cur
	var ts := _target_size(size)
	var f := PackedFloat32Array()
	_v4(f, cur["pos"], time)
	_v4(f, cur["right"], cur["tx"])
	_v4(f, cur["up"], cur["ty"])
	_v4(f, cur["fwd"], float(_frame))
	_v4(f, _prev["pos"], far_fade)
	_v4(f, _prev["right"], _prev["tx"])
	_v4(f, _prev["up"], _prev["ty"])
	_v4(f, _prev["fwd"], 0.0)
	_v4(f, sun_direction.normalized(), float(tower_count))
	_v4(f, _c3(sun_color) * sun_intensity, density_scale)
	_v4(f, _c3(ambient_bottom), extinction)
	_v4(f, _c3(ambient_top), haze_distance)
	_v4(f, _c3(haze_color), billow_warp)
	_v4(f, wind_offset, shape_scale)
	f.append_array([detail_scale, erosion, near_fade, planet_radius])
	f.append_array([size.x, size.y, ts.x, ts.y])
	rd.buffer_update(_params_buf, 0, f.size() * 4, f.to_byte_array())
	var td := tower_data
	if td.size() > 0:
		rd.buffer_update(_towers_buf, 0, td.size() * 4, td.to_byte_array())
	_prev = cur

func _bake_light() -> void:
	var todo := tower_count if not _baked else 1
	var set0 := UniformSetCacheRD.get_cache(_shaders["light"], 0, _common_uniforms(false))
	var set1 := UniformSetCacheRD.get_cache(_shaders["light"], 1, [_u_image(0, _light_tex)])
	var g := ceili(LIGHT_RES / 4.0)
	for i in todo:
		_bake_tower = (_bake_tower + 1) % tower_count
		_dispatch("light", [set0, set1], PackedInt32Array([_bake_tower, LIGHT_RES, 0, 0]).to_byte_array(), Vector3i(g, g, g))
	_baked = true

func _march() -> void:
	var set0 := UniformSetCacheRD.get_cache(_shaders["march"], 0, _common_uniforms(true))
	var set1 := UniformSetCacheRD.get_cache(_shaders["march"], 1, [_u_image(0, _march_tex), _u_image(1, _dist_tex)])
	var off := _march_offset()
	var st := _march_stride()
	var ms := _march_size(_size)
	_dispatch("march", [set0, set1], PackedInt32Array([off.x, off.y, st, st]).to_byte_array(), Vector3i(ceili(ms.x / 8.0), ceili(ms.y / 8.0), 1))
	_after_march()

func _after_march() -> void:
	pass

func _composite_source() -> RID:
	return _march_tex

func _composite(buffers: RenderSceneBuffersRD, size: Vector2i) -> void:
	for view in buffers.get_view_count():
		var color := buffers.get_color_layer(view)
		var depth := buffers.get_depth_layer(view)
		var set := UniformSetCacheRD.get_cache(_shaders["composite"], 0, [
			_u_image(0, color), _u_sampled(1, _nearest, depth), _u_sampled(2, _lin_clamp, _composite_source())])
		_dispatch("composite", [set], PackedFloat32Array([size.x, size.y, _sky_depth(), 0.0]).to_byte_array(), Vector3i(ceili(size.x / 8.0), ceili(size.y / 8.0), 1))

