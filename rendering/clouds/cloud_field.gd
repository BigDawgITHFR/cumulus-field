class_name CloudField
extends RefCounted
## Tower = {pos: Vector3 (base centre, world), lo/hi: Vector3 (AABB relative to pos),
##          blobs: Array[Vector4] (xyz relative to pos, w radius)}

const MAX_TOWERS := 20
const MAX_BLOBS := 16
const FLOATS_PER_TOWER := (2 + MAX_BLOBS) * 4

var inner_radius := 9000.0
var outer_radius := 35000.0
var respawn_radius := 36500.0
var wrap_radius := 37000.0
var too_close := 3000.0
var wind := Vector3(4.0, 0.0, 3.0)
var towers: Array[Dictionary] = []

func generate(seed: int, count: int, center: Vector2) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	towers.clear()
	for k in mini(count, MAX_TOWERS):
		var ang := rng.randf() * TAU
		var r := sqrt(lerpf(inner_radius * inner_radius, outer_radius * outer_radius, rng.randf()))
		towers.append(_make_tower(rng, Vector2(center.x + cos(ang) * r, center.y + sin(ang) * r)))

func _make_tower(rng: RandomNumberGenerator, at: Vector2) -> Dictionary:
	# Broad cumulus mass: a wide base of overlapping blobs that narrows into several rounded
	# heads. Footprint first, then height from the real AABB width (0.9-1.35x), so towers
	# read wide and fluffy rather than as tall columns.
	var hw := rng.randf_range(800.0, 1300.0)
	var n := rng.randi_range(9, MAX_BLOBS - 1)
	var rads: Array[float] = []
	var offs: Array[Vector2] = []
	var lo := Vector3(INF, 0.0, INF)
	var hi := Vector3(-INF, 0.0, -INF)
	for i in n:
		var t := float(i) / float(n - 1)
		var rad := hw * lerpf(0.95, 0.55, t) * rng.randf_range(0.75, 1.15)
		var spread := hw * 0.6 * (1.0 - 0.4 * t)
		var o := Vector2(rng.randf_range(-spread, spread), rng.randf_range(-spread, spread))
		rads.append(rad)
		offs.append(o)
		lo.x = minf(lo.x, o.x - rad)
		lo.z = minf(lo.z, o.y - rad)
		hi.x = maxf(hi.x, o.x + rad)
		hi.z = maxf(hi.z, o.y + rad)
	var width := maxf(hi.x - lo.x, hi.z - lo.z)
	var height := width * rng.randf_range(0.9, 1.35)
	hi.y = height
	var blobs: Array[Vector4] = []
	for i in n:
		var t := float(i) / float(n - 1)
		var r := rads[i]
		var y := lerpf(r, height - r, pow(t, 0.85))
		if i < n - 1:  # jitter heads up/down; the last blob pins the top at `height`
			y = clampf(y + rng.randf_range(-0.08, 0.08) * height, r, height - r)
		blobs.append(Vector4(offs[i].x, y, offs[i].y, r))
	return {"pos": Vector3(at.x, rng.randf_range(-600.0, -150.0), at.y), "lo": lo, "hi": hi, "blobs": blobs}

func update(delta: float, center: Vector2) -> void:
	for t in towers:
		var pos: Vector3 = t["pos"] + wind * delta
		var rel := Vector2(pos.x - center.x, pos.z - center.y)
		var d := rel.length()
		if d > wrap_radius or d < too_close:
			var dir := rel.normalized() if d > 0.001 else Vector2.RIGHT
			rel = -dir * respawn_radius
			pos = Vector3(center.x + rel.x, pos.y, center.y + rel.y)
		t["pos"] = pos

func pack() -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(MAX_TOWERS * FLOATS_PER_TOWER)
	out.fill(0.0)
	for k in towers.size():
		var t: Dictionary = towers[k]
		var pos: Vector3 = t["pos"]
		var lo: Vector3 = pos + (t["lo"] as Vector3)
		var hi: Vector3 = pos + (t["hi"] as Vector3)
		var blobs: Array = t["blobs"]
		var o := k * FLOATS_PER_TOWER
		out[o] = lo.x; out[o + 1] = lo.y; out[o + 2] = lo.z; out[o + 3] = float(blobs.size())
		out[o + 4] = hi.x; out[o + 5] = hi.y; out[o + 6] = hi.z; out[o + 7] = float(k)
		for b in blobs.size():
			var bb: Vector4 = blobs[b]
			var bo := o + 8 + b * 4
			out[bo] = pos.x + bb.x; out[bo + 1] = pos.y + bb.y; out[bo + 2] = pos.z + bb.z; out[bo + 3] = bb.w
	return out
