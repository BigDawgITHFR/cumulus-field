extends "res://tests/test_case.gd"

func test_harness_reports_failure() -> void:
	assert_eq(1 + 1, 2, "math")
