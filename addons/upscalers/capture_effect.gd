class_name UpscalerCaptureEffect
extends CompositorEffect
## Post-transparent pass that copies the frame's depth + velocity into the UpscalerBridge's persistent
## textures (RD compute, inside Godot's own command buffer). The bridge reads them after frame submit.

const SHADER_PATH := "res://addons/upscalers/shaders/capture.glsl"

## Bridge-owned RD textures at render size (set by the Upscaler autoload).
var depth_target: RID
var velocity_target: RID
## Frames in which the copy actually ran (debug).
var frames_copied := 0

var _rd: RenderingDevice
var _shader: RID
var _pipeline: RID
var _sampler: RID

func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_POST_TRANSPARENT
	needs_motion_vectors = true
	_rd = RenderingServer.get_rendering_device()
	if _rd == null:
		enabled = false
		return
	var file := load(SHADER_PATH) as RDShaderFile
	var spirv: RDShaderSPIRV = file.get_spirv() if file else null
	if spirv == null or spirv.compile_error_compute != "":
		push_error("upscaler capture shader failed: " + (spirv.compile_error_compute if spirv else SHADER_PATH))
		enabled = false
		return
	_shader = _rd.shader_create_from_spirv(spirv)
	_pipeline = _rd.compute_pipeline_create(_shader)
	var ss := RDSamplerState.new()
	ss.min_filter = RenderingDevice.SAMPLER_FILTER_NEAREST
	ss.mag_filter = RenderingDevice.SAMPLER_FILTER_NEAREST
	_sampler = _rd.sampler_create(ss)

func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _rd != null:
		for r in [_pipeline, _shader, _sampler]:
			if r.is_valid():
				_rd.free_rid(r)

func _render_callback(_type: int, render_data: RenderData) -> void:
	if not (depth_target.is_valid() and velocity_target.is_valid()):
		return
	var buffers := render_data.get_render_scene_buffers() as RenderSceneBuffersRD
	if buffers == null:
		return
	var size := buffers.get_internal_size()
	var fmt := _rd.texture_get_format(depth_target)
	if fmt == null or Vector2i(fmt.width, fmt.height) != size:
		return # rig being rebuilt for a new size
	var velocity := buffers.get_velocity_layer(0, false)
	if not velocity.is_valid():
		return
	var uniforms: Array[RDUniform] = [
		_uniform(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 0, [_sampler, buffers.get_depth_layer(0, false)]),
		_uniform(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 1, [_sampler, velocity]),
		_uniform(RenderingDevice.UNIFORM_TYPE_IMAGE, 2, [depth_target]),
		_uniform(RenderingDevice.UNIFORM_TYPE_IMAGE, 3, [velocity_target]),
	]
	var uset := UniformSetCacheRD.get_cache(_shader, 0, uniforms)
	var push := PackedInt32Array([size.x, size.y, 0, 0]).to_byte_array()
	var cl := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _pipeline)
	_rd.compute_list_bind_uniform_set(cl, uset, 0)
	_rd.compute_list_set_push_constant(cl, push, push.size())
	_rd.compute_list_dispatch(cl, ceili(size.x / 8.0), ceili(size.y / 8.0), 1)
	_rd.compute_list_end()
	frames_copied += 1

func _uniform(type: RenderingDevice.UniformType, binding: int, ids: Array) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = type
	u.binding = binding
	for id in ids:
		u.add_id(id)
	return u
