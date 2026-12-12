extends "res://tests/test_case.gd"

const Layout := preload("res://rendering/grass/grass_layout.gd")
const Blade := preload("res://rendering/grass/grass_blade_mesh.gd")
const System := preload("res://rendering/grass/grass_system.gd")

func _covered(p: Vector2, origins: Array[Vector2], tile: float) -> bool:
	for v in origins:
		if p.x >= v.x and p.x < v.x + tile and p.y >= v.y and p.y < v.y + tile:
			return true
	return false

func _layer(name: String) -> Dictionary:
	for spec in System.LAYERS:
		if spec.name == name:
			return spec
	return {}

func test_ring_origins_snapped() -> void:
	var o := Layout.ring_origins(Vector2(13.7, -5.2), 8.0, Layout.ring_offsets(8.0, 0.0, 30.0))
	for v in o:
		assert_near(fposmod(v.x, 8.0), 0.0, 1e-4, "x snapped")
		assert_near(fposmod(v.y, 8.0), 0.0, 1e-4, "z snapped")

func test_ring_covers_whole_band_from_any_position() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var offsets := Layout.ring_offsets(16.0, 40.0, 120.0)
	for k in 20:
		var c := Vector2(rng.randf_range(-500.0, 500.0), rng.randf_range(-500.0, 500.0))
		var o := Layout.ring_origins(c, 16.0, offsets)
		for a in 72:
			var dir := Vector2.from_angle(a * TAU / 72.0)
			for d in [40.0, 60.0, 90.0, 119.9]:
				assert_true(_covered(c + dir * d, o, 16.0), "point at %.1f m covered" % d)

func test_ring_leaves_out_unreachable_tiles() -> void:
	var full := Layout.ring_offsets(8.0, 0.0, 50.0)
	var square := int(pow(2 * (ceili(50.0 / 8.0) + 1) + 1, 2))
	assert_true(full.size() < square, "corners beyond the radius dropped")
	assert_true(full.has(Vector2i(0, 0)), "player tile kept")
	var hollow := Layout.ring_offsets(16.0, 40.0, 120.0)
	assert_true(not hollow.has(Vector2i(0, 0)), "centre tile skipped when wholly inside inner radius")
	assert_true(hollow.has(Vector2i(2, 0)), "tile reaching 40 m kept")

func test_layer_tile_counts() -> void:
	assert_eq(System.layer_offsets(_layer("cover")).size(), 61, "cover tiles (4 m)")
	assert_eq(System.layer_offsets(_layer("near")).size(), 177, "near tiles (8 m)")
	assert_eq(System.layer_offsets(_layer("mid")).size(), 236, "mid tiles (16 m)")
	assert_eq(System.layer_offsets(_layer("far")).size(), 180, "far tiles (32 m)")

func test_cover_layer_is_short_and_close() -> void:
	var c := _layer("cover")
	assert_eq(c.tile, 4.0, "small tiles")
	assert_true(c.params.height_max <= 0.3 and c.params.height_min >= 0.03, "short blades")
	assert_true(c.params.height_max < _layer("near").params.height_min, "cover stays under the tall grass")
	assert_true(c.fade_out.x >= 10.0 and c.fade_out.y <= 12.5, "fades out by ~12 m")
	assert_true(c.spacing < _layer("near").spacing, "denser than near")

func test_layers_crossfade_over_shared_bands() -> void:
	var names := ["near", "mid", "far"]
	for i in names.size() - 1:
		var a := _layer(names[i])
		var b := _layer(names[i + 1])
		assert_eq(a.fade_out, b.fade_in, "%s fades out where %s fades in" % [names[i], names[i + 1]])
		assert_eq(a.shrink, 0.0, "%s crossfades by density" % names[i])
	assert_true(_layer("near").fade_out.y >= 45.0, "near detail reaches 45+ m")
	assert_true(_layer("far").fade_out.y >= 200.0, "grass reaches 200 m")
	assert_eq(_layer("far").shrink, 1.0, "last layer shrinks into the ground")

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

func test_tall_meadow_heights_match_across_lods() -> void:
	var near := _layer("near")
	assert_true(near.params.height_min >= 0.6 and near.params.height_max >= 1.1, "near blades are tall meadow grass")
	for n in ["mid", "far"]:
		var l := _layer(n)
		assert_eq(l.params.height_min, near.params.height_min, "%s min height matches near" % n)
		assert_eq(l.params.height_max, near.params.height_max, "%s max height matches near" % n)

func test_flower_layers_have_room_for_a_head() -> void:
	for spec in System.LAYERS:
		if spec.params.get("flower_chance", 0.0) > 0.0:
			assert_true(spec.segments >= 3, "%s: stem ring below the head ring" % spec.name)
			assert_true(spec.params.flower_chance <= 0.02, "%s: flowers stay rare" % spec.name)

func test_blade_profile_long_taper() -> void:
	assert_true(Blade.width_profile(0.15) > Blade.width_profile(0.0), "slightly wider above the root")
	assert_true(Blade.width_profile(0.5) < Blade.width_profile(0.15), "narrows past the lower blade")
	assert_true(Blade.width_profile(0.85) < 0.2, "long thin tip")
	assert_near(Blade.width_profile(1.0), 0.0, 1e-6, "pointed tip")
	var prev := -1.0
	for s in 6:
		var t := Blade.ring_t(s, 5)
		assert_true(t > prev, "rings ascend")
		if s >= 2:
			assert_true(t - prev < Blade.ring_t(1, 5), "rings bunch toward the tip")
		prev = t
