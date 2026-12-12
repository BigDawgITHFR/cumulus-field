class_name LiminalPlayer
extends Node3D

@export var walk_speed := 1.4
@export var jog_speed := 3.0
@export var eye_height := 1.7
@export var mouse_sensitivity := 0.0022
@export var accel := 6.0
@export var bob_amount := 0.035

@onready var camera: Camera3D = $Camera

var velocity := Vector3.ZERO
var yaw := 0.0
var pitch := 0.0
var bob_phase := 0.0

func _ready() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	_snap_to_ground()

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		yaw -= event.relative.x * mouse_sensitivity
		pitch = clampf(pitch - event.relative.y * mouse_sensitivity, -1.45, 1.45)
	elif event is InputEventKey and event.pressed and event.physical_keycode == KEY_ESCAPE:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif event is InputEventMouseButton and event.pressed:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func _process(delta: float) -> void:
	var input := Vector2(
		float(Input.is_physical_key_pressed(KEY_D)) - float(Input.is_physical_key_pressed(KEY_A)),
		float(Input.is_physical_key_pressed(KEY_S)) - float(Input.is_physical_key_pressed(KEY_W)))
	var speed := jog_speed if Input.is_physical_key_pressed(KEY_SHIFT) else walk_speed
	velocity = step_velocity(velocity, input, yaw, speed, accel, delta)
	position.x += velocity.x * delta
	position.z += velocity.z * delta
	_snap_to_ground()
	var horiz := Vector2(velocity.x, velocity.z).length()
	bob_phase += horiz * delta * 1.8
	rotation = Vector3(0.0, yaw, 0.0)
	camera.rotation = Vector3(pitch, 0.0, 0.0)
	camera.position = Vector3(0.0, eye_height + bob_offset(bob_phase, horiz / jog_speed, bob_amount), 0.0)
	RenderingServer.global_shader_parameter_set("player_position", global_position)

func _snap_to_ground() -> void:
	position.y = WorldMath.terrain_height(Vector2(position.x, position.z))

static func step_velocity(v: Vector3, input: Vector2, yaw_angle: float, speed: float, acceleration: float, delta: float) -> Vector3:
	var dir := Vector3(input.x, 0.0, input.y)
	if dir.length_squared() > 1.0:
		dir = dir.normalized()
	dir = dir.rotated(Vector3.UP, yaw_angle)
	return v.lerp(dir * speed, clampf(acceleration * delta, 0.0, 1.0))

static func bob_offset(phase: float, intensity: float, amount: float) -> float:
	return sin(phase * 2.0) * amount * clampf(intensity, 0.0, 1.0)
