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

## Ground looks for side-by-side comparison (terrain.gdshader ground_mode). "procedural" is the
## default; the others texture the ground with references copied from earlier projects.
const REF := "res://assets/ground_ref/"
const GROUND_PRESETS := {
	"procedural": {"ground_mode": 0},
	# misty-forest floor as it was there: one sample at uv_floor_scale 0.35, roughness 1, no tint.
	"misty": {"ground_mode": 1, "ground_albedo": REF + "misty_floor_albedo.png", "uv_scale": 0.35,
		"antitile": 0.0, "contrast": 1.0, "tint_strength": 0.0, "brightness": 1.0, "patch_dark": 1.0,
		"ground_roughness": 1.0, "use_ground_normal": false, "use_ground_orm": false},
	# Same floor pulled toward the field's grass tone and brightened, with anti-tiling.
	"misty_tinted": {"ground_mode": 1, "ground_albedo": REF + "misty_floor_albedo.png", "uv_scale": 0.35,
		"antitile": 1.0, "contrast": 0.3, "tint": Color(0.42, 0.48, 0.16), "tint_strength": 0.9,
		"brightness": 6.5, "patch_dark": 1.0, "ground_roughness": 1.0,
		"use_ground_normal": false, "use_ground_orm": false},
	# monastery-mist terrain grass material: triplanar scale 0.3, x0.85 with x0.5 patches, ORM roughness.
	"monastery_grass": {"ground_mode": 1, "ground_albedo": REF + "monastery_grass_albedo.png",
		"ground_normal": REF + "monastery_grass_normal.png", "ground_orm": REF + "monastery_grass_orm.png",
		"uv_scale": 0.3, "antitile": 0.0, "contrast": 1.0, "tint_strength": 0.0, "brightness": 0.85,
		"patch_dark": 0.59, "use_ground_normal": true, "use_ground_orm": true, "normal_strength": 1.0},
	# monastery-mist moss (large tree trunk material) as a ground texture.
	"monastery_moss": {"ground_mode": 1, "ground_albedo": REF + "monastery_moss_albedo.png",
		"ground_normal": REF + "monastery_moss_normal.png", "ground_orm": REF + "monastery_moss_orm.png",
		"uv_scale": 0.5, "antitile": 1.0, "contrast": 1.0, "tint_strength": 0.0, "brightness": 1.0,
		"patch_dark": 1.0, "use_ground_normal": true, "use_ground_orm": true, "normal_strength": 1.0},
}

## Apply one of GROUND_PRESETS (unknown names are ignored); returns whether it applied.
func apply_ground_preset(preset_name: String) -> bool:
	if not GROUND_PRESETS.has(preset_name):
		return false
	var mat := material_override as ShaderMaterial
	var preset: Dictionary = GROUND_PRESETS[preset_name]
	for k in preset:
		var v = preset[k]
		if v is String:
			v = load(v)
		mat.set_shader_parameter(k, v)
	return true

## Set one terrain shader parameter (for live tuning).
func set_ground_param(param: String, value: Variant) -> void:
	(material_override as ShaderMaterial).set_shader_parameter(param, value)
