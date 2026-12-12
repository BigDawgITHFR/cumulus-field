extends "res://tests/test_case.gd"

const Player := preload("res://core/player/player.gd")

func test_forward_input_moves_toward_negative_z() -> void:
	var v := Vector3.ZERO
	for i in 120:
		v = Player.step_velocity(v, Vector2(0, -1), 0.0, 1.4, 6.0, 1.0 / 60.0)
	assert_near(v.z, -1.4, 0.01, "reaches walk speed forward")
	assert_near(v.x, 0.0, 0.001, "no sideways drift")

func test_diagonal_is_not_faster() -> void:
	var v := Vector3.ZERO
	for i in 240:
		v = Player.step_velocity(v, Vector2(1, -1), 0.7, 3.0, 6.0, 1.0 / 60.0)
	assert_near(v.length(), 3.0, 0.01, "diagonal clamped to speed")

func test_bob_is_zero_when_standing() -> void:
	assert_eq(Player.bob_offset(1.3, 0.0, 0.035), 0.0, "no bob at rest")
	assert_between(Player.bob_offset(0.8, 1.0, 0.035), -0.035, 0.035, "bob amplitude")
