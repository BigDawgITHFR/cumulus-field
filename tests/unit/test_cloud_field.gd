extends "res://tests/test_case.gd"

const CF := preload("res://rendering/clouds/cloud_field.gd")

func _field() -> RefCounted:
	var f = CF.new()
	f.generate(7, 16, Vector2.ZERO)
	return f

func test_generates_requested_towers_in_annulus() -> void:
	var f = _field()
	assert_eq(f.towers.size(), 16, "count")
	for t in f.towers:
		var p: Vector3 = t["pos"]
		assert_between(Vector2(p.x, p.z).length(), 7000.0, 28000.0, "distance")

func test_towers_are_broad_and_sink_below_ground() -> void:
	for t in _field().towers:
		var lo: Vector3 = t["lo"]
		var hi: Vector3 = t["hi"]
		var width := maxf(hi.x - lo.x, hi.z - lo.z)
		assert_between((hi.y - lo.y) / width, 0.6, 0.9, "broad: AABB height 0.6-0.9x the width")
		assert_between(width, 4000.0, 9500.0, "big multi-km footprint")
		var p: Vector3 = t["pos"]
		assert_between(p.y, -600.0, -150.0, "bottom below ground")
		assert_between((t["blobs"] as Array).size(), 16, CF.MAX_BLOBS, "blob count")

func test_blobs_stay_inside_aabb_height() -> void:
	for t in _field().towers:
		var hi: Vector3 = t["hi"]
		var top := 0.0
		for b in t["blobs"]:
			var bb: Vector4 = b
			assert_true(bb.y + bb.w <= hi.y + 0.01, "blob below AABB top")
			top = maxf(top, bb.y + bb.w)
		assert_near(top, hi.y, 1.0, "main dome reaches the top")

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

func test_far_tower_wraps_to_opposite_side() -> void:
	var f = _field()
	f.towers[0]["pos"] = Vector3(31000.0, -300.0, 0.0)
	f.update(0.0, Vector2.ZERO)
	var p: Vector3 = f.towers[0]["pos"]
	assert_true(p.x < 0.0, "moved to opposite side")
	assert_between(Vector2(p.x, p.z).length(), 28000.0, 30000.0, "respawn distance")

func test_close_tower_respawns_far() -> void:
	var f = _field()
	f.towers[0]["pos"] = Vector3(1000.0, -300.0, 500.0)
	f.update(0.0, Vector2.ZERO)
	var p: Vector3 = f.towers[0]["pos"]
	assert_true(Vector2(p.x, p.z).length() > 28000.0, "respawned far away")

func test_tower_whose_edge_nears_player_respawns() -> void:
	# Centre is far, but the broad footprint reaches within too_close of the player.
	var f = _field()
	var t: Dictionary = f.towers[0]
	var lo: Vector3 = t["lo"]
	t["pos"] = Vector3(-lo.x + 1000.0, -300.0, 0.0)
	f.update(0.0, Vector2.ZERO)
	var p: Vector3 = f.towers[0]["pos"]
	assert_true(Vector2(p.x, p.z).length() > 28000.0, "respawned far away")

func test_far_fade_band_covers_respawn() -> void:
	var f = _field()
	assert_true(f.respawn_radius > f.outer_radius and f.respawn_radius < f.wrap_radius, "respawn between spawn annulus and wrap")

func test_drift_moves_with_wind() -> void:
	var f = _field()
	var before: Vector3 = f.towers[3]["pos"]
	f.update(10.0, Vector2.ZERO)
	var after: Vector3 = f.towers[3]["pos"]
	assert_near((after - before).length(), f.wind.length() * 10.0, 0.01, "drift distance")
