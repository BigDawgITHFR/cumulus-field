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
		assert_between(Vector2(p.x, p.z).length(), 9000.0, 35000.0, "distance")

func test_towers_are_broad_and_sink_below_ground() -> void:
	for t in _field().towers:
		var lo: Vector3 = t["lo"]
		var hi: Vector3 = t["hi"]
		var width := maxf(hi.x - lo.x, hi.z - lo.z)
		assert_between((hi.y - lo.y) / width, 0.85, 1.4, "broad: AABB 0.9-1.35x taller than wide")
		assert_between(width, 1500.0, 5000.0, "broad footprint width")
		var p: Vector3 = t["pos"]
		assert_between(p.y, -600.0, -150.0, "bottom below ground")
		assert_between((t["blobs"] as Array).size(), 6, CF.MAX_BLOBS - 1, "blob count")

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
	f.towers[0]["pos"] = Vector3(38000.0, -300.0, 0.0)
	f.update(0.0, Vector2.ZERO)
	var p: Vector3 = f.towers[0]["pos"]
	assert_true(p.x < 0.0, "moved to opposite side")
	assert_between(Vector2(p.x, p.z).length(), 30000.0, 37000.0, "respawn distance")

func test_close_tower_respawns_far() -> void:
	var f = _field()
	f.towers[0]["pos"] = Vector3(1000.0, -300.0, 500.0)
	f.update(0.0, Vector2.ZERO)
	var p: Vector3 = f.towers[0]["pos"]
	assert_true(Vector2(p.x, p.z).length() > 30000.0, "respawned far away")

func test_drift_moves_with_wind() -> void:
	var f = _field()
	var before: Vector3 = f.towers[3]["pos"]
	f.update(10.0, Vector2.ZERO)
	var after: Vector3 = f.towers[3]["pos"]
	assert_near((after - before).length(), f.wind.length() * 10.0, 0.01, "drift distance")
