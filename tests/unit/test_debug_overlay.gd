extends "res://tests/test_case.gd"

const Dbg := preload("res://core/debug/debug_overlay.gd")

func test_timestamp_delta() -> void:
	var names := PackedStringArray(["frame", "clouds_begin", "x", "clouds_end"])
	var times := PackedInt64Array([0, 1000, 2500, 4250])
	assert_near(Dbg.timestamp_delta_ms(names, times, "clouds_begin", "clouds_end"), 3.25, 1e-6, "delta")
	assert_eq(Dbg.timestamp_delta_ms(names, times, "nope", "clouds_end"), -1.0, "missing name")
