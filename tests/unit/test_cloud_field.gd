extends "res://tests/test_case.gd"

const CF := preload("res://rendering/clouds/cloud_field.gd")

const SUN := Vector2(-0.574, -0.819) # cumulus_field sun azimuth 215 deg (toward the sun, xz)

func _field(sun := Vector2.ZERO) -> RefCounted:
	var f = CF.new()
	f.sun_dir_xz = sun
	f.generate(7, 32, Vector2.ZERO)
	return f

func test_generates_requested_towers_in_annulus() -> void:
	var f = _field()
	assert_eq(f.towers.size(), 32, "count")
	for t in f.towers:
		var p: Vector3 = t["pos"]
		assert_between(Vector2(p.x, p.z).length(), 6500.0, 30000.0, "distance")

func test_towers_are_broad_and_sink_below_ground() -> void:
	var big := 0
	var small := 0
	for t in _field().towers:
		var lo: Vector3 = t["lo"]
		var hi: Vector3 = t["hi"]
		var width := maxf(hi.x - lo.x, hi.z - lo.z)
		assert_between((hi.y - lo.y) / width, 0.55, 0.95, "broad: AABB height ~0.6-0.9x the width")
		assert_between(width, 2500.0, 10500.0, "multi-km footprint")
		if width > 6000.0:
			big += 1
		elif width < 5000.0:
			small += 1
		var p: Vector3 = t["pos"]
		assert_between(p.y, -600.0, -150.0, "bottom below ground")
		assert_between((t["blobs"] as Array).size(), 16, CF.MAX_BLOBS, "blob count")
	assert_true(big >= 8 and small >= 5, "variety of sizes (big %d, small %d)" % [big, small])

func test_animated_blobs_stay_inside_aabb() -> void:
	var f = _field()
	for t in f.towers:
		var lo: Vector3 = t["lo"]
		var hi: Vector3 = t["hi"]
		var top := 0.0
		for ts in [0.0, 13.0, 47.0, 95.0, 160.0, 333.0]:
			for i in (t["blobs"] as Array).size():
				var bb: Vector4 = f.animated_blob(t, i, ts)
				assert_true(bb.y + bb.w <= hi.y + 0.01, "blob below AABB top")
				assert_true(bb.x - bb.w >= lo.x - 0.01 and bb.x + bb.w <= hi.x + 0.01, "blob inside AABB x")
				assert_true(bb.z - bb.w >= lo.z - 0.01 and bb.z + bb.w <= hi.z + 0.01, "blob inside AABB z")
				top = maxf(top, bb.y + bb.w)
		assert_true(top > hi.y * 0.9, "main dome reaches near the top")

func test_heads_evolve_over_a_minute() -> void:
	var f = _field()
	var t: Dictionary = f.towers[0]
	var max_dr := 0.0
	for i in (t["blobs"] as Array).size():
		var a: Vector4 = f.animated_blob(t, i, 0.0)
		var b: Vector4 = f.animated_blob(t, i, 60.0)
		max_dr = maxf(max_dr, absf(b.w - a.w) / a.w)
		# smooth: nothing jumps between consecutive frames
		var c: Vector4 = f.animated_blob(t, i, 60.0 + 1.0 / 60.0)
		assert_true((c - b).length() < 1.0, "sub-metre change per frame")
	assert_true(max_dr > 0.08, "some blob grew/shrank by >8%% in a minute (%.3f)" % max_dr)

func test_towers_are_multi_headed() -> void:
	# Several separate heads: blobs whose tops sit in the upper half at clearly distinct xz.
	for t in _field().towers:
		var hi: Vector3 = t["hi"]
		var heads: Array[Vector2] = []
		for b in t["blobs"]:
			var bb: Vector4 = b
			if bb.y + bb.w < hi.y * 0.45:
				continue
			var xz := Vector2(bb.x, bb.z)
			var fresh := true
			for h in heads:
				if h.distance_to(xz) < bb.w:
					fresh = false
			if fresh:
				heads.append(xz)
		assert_true(heads.size() >= 2, "at least two raised heads")

func test_towers_do_not_overlap_much() -> void:
	var f = _field()
	var close := 0
	for i in f.towers.size():
		for j in range(i + 1, f.towers.size()):
			var a: Vector3 = f.towers[i]["pos"]
			var b: Vector3 = f.towers[j]["pos"]
			if Vector2(a.x, a.z).distance_to(Vector2(b.x, b.z)) < 1500.0:
				close += 1
	assert_eq(close, 0, "no two tower centres within 1.5 km")

func test_pack_layout() -> void:
	var f = _field()
	var data: PackedFloat32Array = f.pack()
	assert_eq(data.size(), CF.MAX_TOWERS * CF.FLOATS_PER_TOWER, "packed size")
	var t: Dictionary = f.towers[0]
	var lo: Vector3 = (t["pos"] as Vector3) + (t["lo"] as Vector3)
	assert_near(data[0], lo.x, 0.01, "lo.x")
	assert_eq(int(data[3]), (t["blobs"] as Array).size(), "blob count in lo.w")
	assert_near(data[7], f.opacity(t, Vector2.ZERO), 1e-5, "opacity in hi.w")

func test_far_tower_respawns_upwind() -> void:
	var f = _field()
	var wd := Vector2(f.wind.x, f.wind.z).normalized()
	f.towers[0]["pos"] = Vector3(wd.x * 34500.0, -300.0, wd.y * 34500.0) # left downwind edge
	f.update(0.0, Vector2.ZERO)
	var p: Vector3 = f.towers[0]["pos"]
	assert_true(Vector2(p.x, p.z).dot(wd) < 0.0, "respawned on the upwind side")
	assert_between(Vector2(p.x, p.z).length(), 6500.0, f.respawn_radius + 1.0, "respawn distance")
	assert_near(f.towers[0]["age"], 0.0, 0.001, "age reset")
	assert_near(f.opacity(f.towers[0], Vector2.ZERO), 0.0, 0.001, "invisible at respawn")

func test_respawn_fades_in_smoothly() -> void:
	var f = _field()
	var wd := Vector2(f.wind.x, f.wind.z).normalized()
	f.towers[0]["pos"] = Vector3(wd.x * 34500.0, -300.0, wd.y * 34500.0)
	f.update(0.0, Vector2.ZERO)
	var prev := 0.0
	for i in 40:
		f.update(1.0, Vector2.ZERO)
		var o: float = f.opacity(f.towers[0], Vector2.ZERO)
		assert_true(o >= prev - 1e-4 and o - prev < 0.1, "monotonic, gentle fade-in")
		prev = o
	assert_near(prev, 1.0, 0.001, "fully in after FADE_IN_TIME")

func test_sky_never_empties_while_drifting() -> void:
	var f = _field(SUN)
	for step in 400: # 400 x 20 s = 2.2 h of drift: every tower crosses and recycles several times
		f.update(20.0, Vector2.ZERO)
		var visible := 0
		for t in f.towers:
			var p: Vector3 = t["pos"]
			assert_true(Vector2(p.x, p.z).length() <= f.wrap_radius + 1.0, "stays inside the wrap radius")
			if f.opacity(t, Vector2.ZERO) > 0.5:
				visible += 1
		assert_true(visible >= 12, "enough visible towers at step %d (%d)" % [step, visible])

func test_sun_sector_is_clear_at_generation() -> void:
	var f = _field(SUN)
	for t in f.towers:
		var p: Vector3 = t["pos"]
		var at := Vector2(p.x, p.z)
		var half: float = f._half_width(t)
		var ang := rad_to_deg(absf(at.angle_to(SUN))) - rad_to_deg(asin(clampf(half / at.length(), 0.0, 1.0)))
		assert_true(ang >= f.sun_clear_deg, "footprint outside the sun sector (%.1f deg)" % ang)

func test_sun_fade_is_soft_and_zero_in_sector() -> void:
	var f = CF.new()
	f.sun_dir_xz = Vector2(0.0, -1.0)
	var c := Vector2.ZERO
	assert_near(f.sun_fade(Vector2(0.0, -20000.0), 3000.0, c), 0.0, 1e-5, "dead ahead of the sun")
	assert_near(f.sun_fade(Vector2(20000.0, 0.0), 3000.0, c), 1.0, 1e-5, "90 deg off the sun")
	assert_near(f.sun_fade(Vector2(0.0, 20000.0), 3000.0, c), 1.0, 1e-5, "behind")
	# sweep azimuth: monotonic, no jump bigger than a soft ramp allows
	var prev := 0.0
	for i in 91:
		var a := deg_to_rad(float(i))
		var v: float = f.sun_fade(Vector2(sin(a), -cos(a)) * 20000.0, 3000.0, c)
		assert_true(v >= prev - 1e-5 and v - prev < 0.15, "soft monotonic edge")
		prev = v
	# a footprint edge within sun_clear_deg is fully suppressed
	var edge_in := deg_to_rad(f.sun_clear_deg - 1.0 + rad_to_deg(asin(3000.0 / 20000.0)))
	assert_near(f.sun_fade(Vector2(sin(edge_in), -cos(edge_in)) * 20000.0, 3000.0, c), 0.0, 1e-5, "edge inside sector")

func test_drifting_towers_fade_out_in_sun_sector() -> void:
	var f = _field(SUN)
	# place a tower 60 deg off the sun and drift it across the sun azimuth
	var t: Dictionary = f.towers[0]
	var perp := Vector2(-SUN.y, SUN.x)
	t["pos"] = Vector3(SUN.x * 20000.0 + perp.x * 15000.0, -300.0, SUN.y * 20000.0 + perp.y * 15000.0)
	f.wind = Vector3(-perp.x, 0.0, -perp.y) * 100.0
	var saw_zero := false
	var prev: float = f.opacity(t, Vector2.ZERO)
	for i in 150:
		f.update(2.0, Vector2.ZERO)
		var o: float = f.opacity(t, Vector2.ZERO)
		assert_true(absf(o - prev) < 0.2, "no popping while crossing the sector")
		prev = o
		var p: Vector3 = t["pos"]
		if absf(rad_to_deg(Vector2(p.x, p.z).angle_to(SUN))) < 10.0:
			assert_near(o, 0.0, 1e-5, "invisible near the sun azimuth")
			saw_zero = true
	assert_true(saw_zero, "crossed the sun azimuth")

func test_respawn_avoids_sun_sector() -> void:
	var f = _field(SUN) # sun is roughly upwind here, so naive upwind respawns would land in it
	var wd := Vector2(f.wind.x, f.wind.z).normalized()
	var good := 0
	for k in 20:
		var t: Dictionary = f.towers[k]
		t["pos"] = Vector3(wd.x * 34500.0, -300.0, wd.y * 34500.0)
		f.respawn(t, Vector2.ZERO)
		var p: Vector3 = t["pos"]
		if f.sun_fade(Vector2(p.x, p.z), f._half_width(t), Vector2.ZERO) > 0.0:
			good += 1
	assert_true(good >= 18, "respawns placed where they can be seen (%d/20)" % good)

func test_close_tower_respawns_far() -> void:
	var f = _field()
	f.towers[0]["pos"] = Vector3(1000.0, -300.0, 500.0)
	f.update(0.0, Vector2.ZERO)
	var p: Vector3 = f.towers[0]["pos"]
	assert_true(Vector2(p.x, p.z).length() > 6500.0, "respawned away from the player")
	assert_near(f.towers[0]["age"], 0.0, 0.001, "fades in again")

func test_tower_whose_edge_nears_player_respawns() -> void:
	# Centre is far, but the broad footprint reaches within too_close of the player.
	var f = _field()
	var t: Dictionary = f.towers[0]
	var lo: Vector3 = t["lo"]
	t["pos"] = Vector3(-lo.x + 1000.0, -300.0, 0.0)
	f.update(0.0, Vector2.ZERO)
	var p: Vector3 = f.towers[0]["pos"]
	assert_true(Vector2(p.x, p.z).length() > 6500.0, "respawned away from the player")
	assert_near(f.towers[0]["age"], 0.0, 0.001, "fades in again")

func test_far_fade_band_covers_respawn() -> void:
	var f = _field()
	assert_true(f.respawn_radius > f.outer_radius and f.respawn_radius < f.wrap_radius, "respawn between spawn annulus and wrap")

func test_drift_moves_with_wind() -> void:
	var f = _field()
	var before: Vector3 = f.towers[3]["pos"]
	f.update(10.0, Vector2.ZERO)
	var after: Vector3 = f.towers[3]["pos"]
	assert_near((after - before).length(), f.wind.length() * 10.0, 0.01, "drift distance")
