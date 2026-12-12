class_name CloudSystem
extends Node

@export var target: Node3D
@export var world_environment: WorldEnvironment
@export var sun: DirectionalLight3D
@export var seed := 7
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
	field.generate(seed, tower_count, _center())

func set_enabled(on: bool) -> void:
	enabled = on
	effect.enabled = on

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
