extends "res://tests/test_case.gd"

const Layout := preload("res://rendering/grass/grass_layout.gd")
const Blade := preload("res://rendering/grass/grass_blade_mesh.gd")

func test_near_layer_tile_count_and_snapping() -> void:
	var o := Layout.tile_origins(Vector2(13.7, -5.2), 8.0, 4, 0)
	assert_eq(o.size(), 64, "8x8 tiles")
	for v in o:
		assert_near(fposmod(v.x, 8.0), 0.0, 1e-4, "x snapped")
		assert_near(fposmod(v.y, 8.0), 0.0, 1e-4, "z snapped")

func test_mid_layer_skips_centre() -> void:
	var o := Layout.tile_origins(Vector2.ZERO, 16.0, 8, 1)
	assert_eq(o.size(), 256 - 4, "16x16 minus 2x2 centre")
	assert_true(not o.has(Vector2(0, 0)), "centre tile skipped")

func test_player_tile_is_covered() -> void:
	var c := Vector2(1003.3, -77.9)
	var o := Layout.tile_origins(c, 8.0, 4, 0)
	var covered := false
	for v in o:
		if c.x >= v.x and c.x < v.x + 8.0 and c.y >= v.y and c.y < v.y + 8.0:
			covered = true
	assert_true(covered, "player inside a near tile")

func test_grid_positions_fill_tile() -> void:
	var p := Layout.grid_positions(8.0, 0.5)
	assert_eq(p.size(), 16 * 16, "count")
	for v in p:
		assert_between(v.x, 0.0, 8.0, "x in tile")
		assert_between(v.y, 0.0, 8.0, "z in tile")

func test_blade_mesh_shape() -> void:
	var m := Blade.build(5, 0.035)
	var a := m.surface_get_arrays(0)
	assert_eq((a[Mesh.ARRAY_VERTEX] as PackedVector3Array).size(), 11, "2 per segment + tip")
	assert_eq((a[Mesh.ARRAY_INDEX] as PackedInt32Array).size(), 4 * 6 + 3, "triangles")
