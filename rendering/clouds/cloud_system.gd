class_name CloudSystem
extends Node

@export var target: Node3D
@export var world_environment: WorldEnvironment
@export var sun: DirectionalLight3D
@export var cloud_seed := 7
@export var tower_count := 32
## Multiplies cloud time (drift + shape evolution). 1 = real time; raise only for debugging/proof shots.
@export var time_scale := 1.0
@export var effect: CloudsEffect

var field := CloudField.new()
var enabled := true
var _time := 0.0
var _wind_offset := Vector3.ZERO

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
	# generate() waits for the first _process: the scene root orients the sun in its own _ready,
	# which runs after ours, and placement needs the sun azimuth (clear sun sector).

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
	var to_sun := sun.global_transform.basis.z
	field.sun_dir_xz = Vector2(to_sun.x, to_sun.z)
	if field.towers.is_empty():
		field.generate(cloud_seed, tower_count, _center())
	var dt := delta * time_scale
	_time += dt
	_wind_offset += field.wind * dt
	field.update(dt, _center())
	effect.tower_data = field.pack(_center())
	effect.tower_count = field.towers.size()
	effect.wind_offset = _wind_offset
	effect.time = _time
	effect.sun_direction = sun.global_transform.basis.z
