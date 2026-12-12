extends "res://tests/test_case.gd"

const WM := preload("res://core/world/world_math.gd")

func test_hash_is_deterministic_and_in_range() -> void:
	assert_eq(WM.hash2(12, -7), WM.hash2(12, -7), "deterministic")
	for i in 200:
		assert_between(WM.hash2(i * 31 - 3000, i * -17 + 50), 0.0, 1.0, "hash range")

func test_value_noise_is_continuous() -> void:
	var p := Vector2(123.4, -56.7)
	assert_near(WM.value_noise(p), WM.value_noise(p + Vector2(0.001, 0.0)), 0.01, "continuity")

func test_terrain_height_is_bounded() -> void:
	for i in 1000:
		var p := Vector2(i * 37.3 - 15000.0, i * -11.9 + 4000.0)
		assert_between(WM.terrain_height(p), -WM.TERRAIN_AMP, WM.TERRAIN_AMP, "height")

func test_curvature_drop_at_horizon() -> void:
	assert_near(WM.curvature_drop(4600.0), 1.6607, 0.001, "drop at 4.6 km")
	assert_eq(WM.curvature_drop(0.0), 0.0, "no drop at origin")

func test_wind_gust_range_and_travel() -> void:
	var p := Vector2(10.0, 20.0)
	for i in 100:
		assert_between(WM.wind_gust(p + Vector2(i, i * 2), i * 0.37), 0.0, 1.0, "gust range")
	var t := 3.0
	var moved := p + WM.WIND_DIR * WM.GUST_SPEED * t
	assert_near(WM.wind_gust(moved, t), WM.wind_gust(p, 0.0), 1e-5, "gust pattern travels with wind")
