class_name TerrainSystem
extends MeshInstance3D

@export var target: Node3D
@export var snap := 4.0

func _ready() -> void:
	mesh = TerrainMeshBuilder.build(0.5, 1.045, 172, 192)
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://rendering/terrain/terrain.gdshader")
	material_override = mat
	custom_aabb = AABB(Vector3(-25000, -100, -25000), Vector3(50000, 200, 50000))
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

func _process(_delta: float) -> void:
	if target:
		global_position = Vector3(snappedf(target.global_position.x, snap), 0.0, snappedf(target.global_position.z, snap))
