class_name GrassSystem
extends Node3D
## Camera-centred grass layers sharing one shader, from short dense ground cover at the feet to
## sparse wide blades at 200 m. Neighbouring layers crossfade by density over the same distance
## band, so coverage never dips; the last layer shrinks into the ground, where the terrain shader
## has already blended to the grass's average colour.

@export var target: Node3D
@export_range(0.1, 2.0) var density_scale := 1.0

## tile: tile size (m); each layer only has the ring of tiles that can reach its fade band;
## spacing: blade spacing (m); segments / width: blade mesh; fade_in / fade_out: distance bands (m);
## shrink: 1 = fade out by shrinking into the ground, 0 = by density; params: extra shader uniforms.
const LAYERS := [
	{"name": "cover", "tile": 4.0, "spacing": 0.055, "segments": 3, "width": 0.046,
		"fade_in": Vector2(-2.0, -1.0), "fade_out": Vector2(10.0, 12.0), "shrink": 1.0,
		"params": {"height_min": 0.05, "height_max": 0.3, "clump_weight": 0.75, "clump_scale": 0.8,
			"bend_strength": 0.3, "comb": 0.15, "droop": 0.5, "twist": 0.5, "seed": 1,
			"flower_chance": 0.012, "flower_size": 0.02, "tip_shade": 0.6}},
	{"name": "near", "tile": 8.0, "spacing": 0.14, "segments": 5, "width": 0.036,
		"fade_in": Vector2(-2.0, -1.0), "fade_out": Vector2(40.0, 50.0), "shrink": 0.0,
		"params": {"height_min": 0.6, "height_max": 1.2, "flower_chance": 0.006, "flower_size": 0.038}},
	{"name": "mid", "tile": 16.0, "spacing": 0.45, "segments": 2, "width": 0.04,
		"fade_in": Vector2(40.0, 50.0), "fade_out": Vector2(105.0, 120.0), "shrink": 0.0,
		"params": {"height_min": 0.6, "height_max": 1.2, "width_scale": 2.6, "seed": 2, "tip_bias": 0.35}},
	{"name": "far", "tile": 32.0, "spacing": 0.9, "segments": 2, "width": 0.04,
		"fade_in": Vector2(105.0, 120.0), "fade_out": Vector2(175.0, 205.0), "shrink": 1.0,
		"params": {"height_min": 0.6, "height_max": 1.2, "width_scale": 5.0, "seed": 3, "tip_bias": 0.5}},
]

## Finest tile size; every other layer's tile is a multiple of it.
const MIN_TILE := 4.0

var layers: Array = []  # Array of Array[MultiMeshInstance3D], same order as LAYERS
var _offsets: Array = []  # Array of Array[Vector2i], same order as LAYERS
var _last_key := Vector2i(1 << 30, 1 << 30)

## Tile offsets for one layer spec: the ring that covers its whole fade band (plus blade jitter).
static func layer_offsets(spec: Dictionary) -> Array[Vector2i]:
	var inner := maxf(spec.fade_in.x - spec.spacing, 0.0)
	var outer: float = spec.fade_out.y + spec.spacing
	return GrassLayout.ring_offsets(spec.tile, inner, outer)

func _ready() -> void:
	var shader := preload("res://rendering/grass/grass.gdshader")
	for spec in LAYERS:
		var spacing: float = spec.spacing / sqrt(density_scale)
		var mat := ShaderMaterial.new()
		mat.shader = shader
		mat.set_shader_parameter("spacing", spacing)
		mat.set_shader_parameter("fade_in_start", spec.fade_in.x)
		mat.set_shader_parameter("fade_in_end", spec.fade_in.y)
		mat.set_shader_parameter("fade_out_start", spec.fade_out.x)
		mat.set_shader_parameter("fade_out_end", spec.fade_out.y)
		mat.set_shader_parameter("fade_out_shrink", spec.shrink)
		mat.set_shader_parameter("head_t", GrassBladeMesh.ring_t(spec.segments - 1, spec.segments))
		mat.set_shader_parameter("stem_t", GrassBladeMesh.ring_t(spec.segments - 2, spec.segments))
		for k in spec.params:
			mat.set_shader_parameter(k, spec.params[k])
		var mesh := GrassBladeMesh.build(spec.segments, spec.width)
		var offsets := layer_offsets(spec)
		_offsets.append(offsets)
		layers.append(_make_layer(spec.tile, offsets.size(), spacing, mesh, mat))

func _make_layer(tile: float, count: int, spacing: float, mesh: Mesh, mat: Material) -> Array[MultiMeshInstance3D]:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	var pts := GrassLayout.grid_positions(tile, spacing)
	mm.instance_count = pts.size()
	for k in pts.size():
		mm.set_instance_transform(k, Transform3D(Basis(), Vector3(pts[k].x, 0.0, pts[k].y)))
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
	# Tiles only move when the player crosses a boundary of the finest grid.
	var key := Vector2i(floori(c.x / MIN_TILE), floori(c.y / MIN_TILE))
	if key == _last_key:
		return
	_last_key = key
	for i in LAYERS.size():
		_place(layers[i], GrassLayout.ring_origins(c, LAYERS[i].tile, _offsets[i]))

func _place(layer: Array[MultiMeshInstance3D], origins: Array[Vector2]) -> void:
	for k in origins.size():
		layer[k].global_position = Vector3(origins[k].x, 0.0, origins[k].y)

## Show or hide one layer by its LAYERS name (e.g. "cover"); returns whether the name exists.
func set_layer_visible(layer_name: String, on: bool) -> bool:
	for i in LAYERS.size():
		if LAYERS[i].name == layer_name:
			for inst in layers[i]:
				inst.visible = on
			return true
	return false
