class_name CloudSystem
extends Node

@export var target: Node3D
@export var world_environment: WorldEnvironment
@export var sun: DirectionalLight3D
@export var cloud_seed := 7
@export var tower_count := 16
@export var effect: CloudsEffect

var field := CloudField.new()
var enabled := true
var _time := 0.0

func _ready() -> void:
	if effect == null:
		effect = CloudsEffect.new()
	var comp := world_environment.compositor
	if comp == null:
		comp = Compositor.new()
		world_environment.compositor = comp
	var effects := comp.compositor_effects
	effects.append(effect)
	comp.compositor_effects = effects
	field.generate(cloud_seed, tower_count, _center())

func set_enabled(on: bool) -> void:
	enabled = on
	effect.enabled = on

## Live tuning hook (debug / MCP): set an exported CloudsEffect parameter by name.
func set_effect_param(param: String, value: Variant) -> Variant:
	var cur: Variant = effect.get(param)
	if cur is Color and value is Array:
		value = Color(value[0], value[1], value[2])
	effect.set(param, value)
	return effect.get(param)

func fps() -> float:
	return Engine.get_frames_per_second()

var _mark_frames := 0
var _mark_usec := 0

## Average fps since the previous call (debug / profiling).
func fps_since_mark() -> float:
	var f := Engine.get_frames_drawn()
	var u := Time.get_ticks_usec()
	var out := float(f - _mark_frames) / maxf(float(u - _mark_usec) / 1.0e6, 1e-6)
	_mark_frames = f
	_mark_usec = u
	return out

func gpu_times() -> Dictionary:
	return effect.gpu_times()

func _center() -> Vector2:
	return Vector2(target.global_position.x, target.global_position.z)

func _process(delta: float) -> void:
	_time += delta
	field.update(delta, _center())
	effect.tower_data = field.pack()
	effect.tower_count = field.towers.size()
	effect.wind_offset = field.wind * _time
	effect.time = _time
	effect.sun_direction = sun.global_transform.basis.z
