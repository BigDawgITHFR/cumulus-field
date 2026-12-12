class_name LiminalScene
extends Node3D
## Base for every liminal scene: fixed sun, wind clock, shared systems.

@export var sun_elevation_deg := 20.0
@export var sun_azimuth_deg := 215.0

@onready var sun: DirectionalLight3D = $Sun

static func wind_time() -> float:
	return Time.get_ticks_msec() / 1000.0

func _ready() -> void:
	sun.rotation = Vector3(deg_to_rad(-sun_elevation_deg), deg_to_rad(sun_azimuth_deg), 0.0)

func _process(_delta: float) -> void:
	RenderingServer.global_shader_parameter_set("wind_time", wind_time())

## Unit vector pointing TOWARD the sun.
func sun_direction() -> Vector3:
	return sun.global_transform.basis.z
