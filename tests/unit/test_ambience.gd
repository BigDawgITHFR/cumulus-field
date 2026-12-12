extends "res://tests/test_case.gd"

const Amb := preload("res://core/audio/ambience.gd")

func test_levels_rise_with_gust() -> void:
	var calm: Vector2 = Amb.levels_for_gust(0.0)
	var mid: Vector2 = Amb.levels_for_gust(0.5)
	var strong: Vector2 = Amb.levels_for_gust(1.0)
	assert_true(calm.x < mid.x and mid.x < strong.x, "wind rises")
	assert_true(calm.y < mid.y and mid.y < strong.y, "rustle rises")
	assert_true(calm.x > 0.0, "never fully silent")
	assert_true(strong.x <= 1.0 and strong.y <= 1.0, "no clipping gain")
