extends "res://tests/test_case.gd"

const Up := preload("res://core/render/upscaler.gd")

func test_cycle_visits_every_mode_and_wraps() -> void:
	var m: int = Up.Mode.FSR2_2
	var seen := {}
	for i in Up.Mode.size():
		seen[m] = true
		m = Up.next_mode(m)
	assert_eq(seen.size(), Up.Mode.size(), "every mode visited")
	assert_eq(m, Up.Mode.FSR2_2, "wraps back to the default")
	assert_eq(Up.next_mode(Up.Mode.FSR2_2), Up.Mode.FSR4_NATIVE_AA, "F4 from default goes to FSR4 native AA")
	assert_eq(Up.next_mode(Up.Mode.OFF), Up.Mode.FSR2_2, "off -> default")

func test_backend_and_quality_mapping() -> void:
	assert_eq(Up.backend_for(Up.Mode.FSR2_2), Up.BACKEND_NONE, "fsr2 is engine built-in")
	assert_eq(Up.backend_for(Up.Mode.OFF), Up.BACKEND_NONE, "off")
	assert_eq(Up.backend_for(Up.Mode.FSR4_QUALITY), Up.BACKEND_FSR, "fsr4")
	assert_eq(Up.backend_for(Up.Mode.XESS_NATIVE_AA), Up.BACKEND_XESS, "xess")
	assert_eq(Up.quality_for(Up.Mode.FSR4_NATIVE_AA), Up.QUALITY_NATIVE_AA, "native")
	assert_eq(Up.quality_for(Up.Mode.XESS_QUALITY), Up.QUALITY_QUALITY, "quality")

func test_failed_backend_falls_back_to_fsr2() -> void:
	assert_eq(Up.resolve_mode(Up.Mode.FSR4_NATIVE_AA, false), Up.Mode.FSR2_2, "fsr4 failure")
	assert_eq(Up.resolve_mode(Up.Mode.XESS_QUALITY, false), Up.Mode.FSR2_2, "xess failure")
	assert_eq(Up.resolve_mode(Up.Mode.FSR4_QUALITY, true), Up.Mode.FSR4_QUALITY, "success keeps mode")
	assert_eq(Up.resolve_mode(Up.Mode.OFF, false), Up.Mode.OFF, "built-in modes never fall back")

func test_jitter_offset_preserves_fov_and_scales_with_pixels() -> void:
	# Zero jitter == the plain perspective frustum (size = near-plane height for keep-height).
	var h := Up.frustum_size(70.0, 0.05)
	assert_near(h, 2.0 * 0.05 * tan(deg_to_rad(35.0)), 1e-7, "frustum height")
	assert_eq(Up.jitter_frustum_offset(Vector2.ZERO, 70.0, 0.05, Vector2i(1920, 1080)), Vector2.ZERO, "no jitter")
	# Half a pixel of jitter moves the window by half a pixel's worth of near-plane height.
	var o := Up.jitter_frustum_offset(Vector2(0.5, 0.5), 70.0, 0.05, Vector2i(1920, 1080))
	assert_near(o.x, -0.5 * h / 1080.0, 1e-9, "x offset (sign: NDC += 2jx/W)")
	assert_near(o.y, 0.5 * h / 1080.0, 1e-9, "y offset (sign: NDC -= 2jy/H)")

func test_bridge_fails_safe_without_rendering_device() -> void:
	# Tests run --headless: there is no RenderingDevice, so create() must fail cleanly (no crash).
	if not ClassDB.class_exists(Up.BRIDGE_CLASS):
		return # extension binary not built on this machine; covered by the fallback test above
	var b: Object = ClassDB.instantiate(Up.BRIDGE_CLASS)
	assert_true(not b.create(Up.BACKEND_FSR, Up.QUALITY_NATIVE_AA, Vector2i(1280, 720), false), "create fails headless")
	assert_true(b.get_last_error() != "", "error reported")
	assert_true(not b.is_active(), "not active")
	assert_eq(b.get_jitter(3), Vector2.ZERO, "no jitter when inactive")
