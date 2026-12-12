class_name GrassSystem
extends Node3D

@export var target: Node3D
@export_range(0.1, 2.0) var density_scale := 1.0

const NEAR_TILE := 8.0
const NEAR_HALF := 4
const MID_TILE := 16.0
const MID_HALF := 8
const MID_SKIP := 1

var _near: Array[MultiMeshInstance3D] = []
var _mid: Array[MultiMeshInstance3D] = []

func _ready() -> void:
	var near_spacing := 0.14 / sqrt(density_scale)
	var mid_spacing := 0.45 / sqrt(density_scale)
	var near_mat := ShaderMaterial.new()
	near_mat.shader = preload("res://rendering/grass/grass.gdshader")
	near_mat.set_shader_parameter("spacing", near_spacing)
	near_mat.set_shader_parameter("fade_in_start", -2.0)
	near_mat.set_shader_parameter("fade_in_end", -1.0)
	near_mat.set_shader_parameter("fade_out_start", 26.0)
	near_mat.set_shader_parameter("fade_out_end", 32.0)
	var mid_mat := near_mat.duplicate() as ShaderMaterial
	mid_mat.set_shader_parameter("spacing", mid_spacing)
	mid_mat.set_shader_parameter("fade_in_start", 26.0)
	mid_mat.set_shader_parameter("fade_in_end", 32.0)
	mid_mat.set_shader_parameter("fade_out_start", 108.0)
	mid_mat.set_shader_parameter("fade_out_end", 124.0)
	mid_mat.set_shader_parameter("width_scale", 2.6)
	_near = _make_layer(NEAR_TILE, NEAR_HALF, 0, near_spacing, GrassBladeMesh.build(5, 0.035), near_mat)
	_mid = _make_layer(MID_TILE, MID_HALF, MID_SKIP, mid_spacing, GrassBladeMesh.build(3, 0.035), mid_mat)

func _make_layer(tile: float, half: int, skip: int, spacing: float, mesh: Mesh, mat: Material) -> Array[MultiMeshInstance3D]:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	var pts := GrassLayout.grid_positions(tile, spacing)
	mm.instance_count = pts.size()
	for k in pts.size():
		mm.set_instance_transform(k, Transform3D(Basis(), Vector3(pts[k].x, 0.0, pts[k].y)))
	var count := GrassLayout.tile_origins(Vector2.ZERO, tile, half, skip).size()
	var out: Array[MultiMeshInstance3D] = []
	for c in count:
		var inst := MultiMeshInstance3D.new()
		inst.multimesh = mm
		inst.material_override = mat
		inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		inst.extra_cull_margin = 3.0
		add_child(inst)
		out.append(inst)
	return out

func _process(_delta: float) -> void:
	if target == null:
		return
	var c := Vector2(target.global_position.x, target.global_position.z)
	_place(_near, GrassLayout.tile_origins(c, NEAR_TILE, NEAR_HALF, 0))
	_place(_mid, GrassLayout.tile_origins(c, MID_TILE, MID_HALF, MID_SKIP))

func _place(layer: Array[MultiMeshInstance3D], origins: Array[Vector2]) -> void:
	for k in origins.size():
		layer[k].global_position = Vector3(origins[k].x, 0.0, origins[k].y)
