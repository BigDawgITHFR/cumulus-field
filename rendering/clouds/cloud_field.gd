class_name CloudField
extends RefCounted
## Tower = {pos: Vector3 (base centre, world), lo/hi: Vector3 (AABB relative to pos),
##          blobs: Array[Vector4] (xyz relative to pos, w radius)}
## Each tower is a broad cumulus mass: a flat-ish base of wide blobs plus several merged
## "heads" (columns of blobs capped by a large dome with smaller shoulder bulges).

const MAX_TOWERS := 20
const MAX_BLOBS := 32
const FLOATS_PER_TOWER := (2 + MAX_BLOBS) * 4

var inner_radius := 7000.0
var outer_radius := 28000.0
var respawn_radius := 29500.0
var wrap_radius := 30000.0
var too_close := 1500.0 # m from the camera to the tower's footprint edge
var wind := Vector3(4.0, 0.0, 3.0)
var towers: Array[Dictionary] = []

func generate(seed_value: int, count: int, center: Vector2) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	towers.clear()
	for k in mini(count, MAX_TOWERS):
		var t := _make_tower(rng)
		var half := _half_width(t)
		var at := Vector2.ZERO
		for attempt in 24: # keep big masses from interpenetrating (overlap breaks march order)
			var ang := rng.randf() * TAU
			var r := lerpf(inner_radius, outer_radius, pow(rng.randf(), 1.25)) # biased near: big masses close by
			at = Vector2(center.x + cos(ang) * r, center.y + sin(ang) * r)
			if _clear_of_others(at, half):
				break
		var pos: Vector3 = t["pos"]
		t["pos"] = Vector3(at.x, pos.y, at.y)
		towers.append(t)

func _half_width(t: Dictionary) -> float:
	var lo: Vector3 = t["lo"]
	var hi: Vector3 = t["hi"]
	return 0.5 * maxf(hi.x - lo.x, hi.z - lo.z)

func _clear_of_others(at: Vector2, half: float) -> bool:
	for o in towers:
		var p: Vector3 = o["pos"]
		if at.distance_to(Vector2(p.x, p.z)) < 0.85 * (half + _half_width(o)):
			return false
	return true

func _make_tower(rng: RandomNumberGenerator) -> Dictionary:
	var w := rng.randf_range(5400.0, 8400.0) # nominal footprint diameter
	var ea := w * 0.5
	var eb := ea * rng.randf_range(0.75, 0.95)
	var rot := rng.randf() * TAU
	var cs := cos(rot)
	var sn := sin(rot)
	# Each entry: [xz offset, radius, kind, head index, frac]; heights are assigned once the
	# real AABB width is known (height = width * 0.6-0.9).
	var specs: Array = []
	# Heads spread around the footprint (a broad merged crown, not one central column); the
	# main head sits near the middle and is only a little taller than its neighbours.
	var nh := rng.randi_range(4, 5)
	var head_xz: Array[Vector2] = []
	var head_r: Array[float] = []
	var head_top: Array[float] = []
	var a0 := rng.randf() * TAU
	for j in nh:
		var a := a0 + TAU * float(j) / float(nh - 1) + rng.randf_range(-0.35, 0.35)
		var rr := rng.randf_range(0.0, 0.2) if j == 0 else rng.randf_range(0.45, 0.72)
		var e := Vector2(cos(a) * ea * rr, sin(a) * eb * rr)
		var xz := Vector2(e.x * cs - e.y * sn, e.x * sn + e.y * cs)
		head_xz.append(xz)
		head_r.append(w * (rng.randf_range(0.16, 0.19) if j == 0 else rng.randf_range(0.135, 0.165)))
		head_top.append(1.0 if j == 0 else rng.randf_range(0.5, 0.8))
	for j in nh:
		var rh: float = head_r[j]
		specs.append([head_xz[j], rh, "dome", j, 0.0])
		for s in rng.randi_range(1, 2): # round shoulder puffs tucked under the dome (heavy overlap -> smooth convex outline)
			var a := rng.randf() * TAU
			var o := Vector2(cos(a), sin(a)) * rh * rng.randf_range(0.4, 0.6)
			specs.append([head_xz[j] + o, rh * rng.randf_range(0.65, 0.78), "shoulder", j, rng.randf_range(0.3, 1.0)])
		# fat column blob(s) feeding the dome, pulled toward the centre so heads merge; the main
		# (tallest) head gets two so its dome never floats free
		var fracs: Array = [0.3, 0.72] if j == 0 else [0.6]
		for fr: float in fracs:
			var o := -head_xz[j] * 0.25 * (1.0 - fr) + Vector2(rng.randf_range(-0.2, 0.2), rng.randf_range(-0.2, 0.2)) * rh
			specs.append([head_xz[j] + o, rh * rng.randf_range(1.15, 1.3), "column", j, fr])
	for i in 4: # mid layer: a broad shoulder band so the mass narrows gradually (pyramidal)
		var a := TAU * (float(i) + rng.randf_range(-0.3, 0.3)) / 4.0
		var rr := rng.randf_range(0.2, 0.45)
		var e := Vector2(cos(a) * ea * rr, sin(a) * eb * rr)
		specs.append([Vector2(e.x * cs - e.y * sn, e.x * sn + e.y * cs), w * rng.randf_range(0.16, 0.2), "mid", -1, rng.randf_range(0.25, 0.4)])
	var nb := mini(rng.randi_range(5, 7), MAX_BLOBS - specs.size())
	for i in nb: # broad base
		var a := TAU * (float(i) + rng.randf_range(-0.3, 0.3)) / float(nb)
		var rr := rng.randf_range(0.35, 0.68)
		var e := Vector2(cos(a) * ea * rr, sin(a) * eb * rr)
		specs.append([Vector2(e.x * cs - e.y * sn, e.x * sn + e.y * cs), w * rng.randf_range(0.17, 0.23), "base", -1, 0.0])
	var lo := Vector3(INF, 0.0, INF)
	var hi := Vector3(-INF, 0.0, -INF)
	for s in specs:
		var o: Vector2 = s[0]
		var r: float = s[1]
		lo.x = minf(lo.x, o.x - r)
		lo.z = minf(lo.z, o.y - r)
		hi.x = maxf(hi.x, o.x + r)
		hi.z = maxf(hi.z, o.y + r)
	var width := maxf(hi.x - lo.x, hi.z - lo.z)
	var height := width * rng.randf_range(0.6, 0.9)
	hi.y = height
	var blobs: Array[Vector4] = []
	for s in specs:
		var o: Vector2 = s[0]
		var r: float = s[1]
		var y := 0.0
		match s[2]:
			"base":
				y = r * 0.45
			"mid":
				y = height * s[4]
			"dome", "shoulder", "column":
				var j: int = s[3]
				var top: float = maxf(height * head_top[j], head_r[j] * 2.6)
				var dome_y: float = top - head_r[j]
				if s[2] == "dome":
					y = dome_y
				elif s[2] == "shoulder":
					y = dome_y - head_r[j] * lerpf(0.25, 0.7, s[4])
				else:
					y = lerpf(head_r[j] * 0.8, dome_y - head_r[j] * 0.6, s[4])
		y = minf(y, height - r)
		blobs.append(Vector4(o.x, y, o.y, r))
	return {"pos": Vector3(0.0, rng.randf_range(-600.0, -150.0), 0.0), "lo": lo, "hi": hi, "blobs": blobs}

## Horizontal distance from `c` to the tower footprint (0 inside it).
func edge_distance(t: Dictionary, c: Vector2) -> float:
	var pos: Vector3 = t["pos"]
	var lo: Vector3 = pos + (t["lo"] as Vector3)
	var hi: Vector3 = pos + (t["hi"] as Vector3)
	var dx := maxf(maxf(lo.x - c.x, c.x - hi.x), 0.0)
	var dz := maxf(maxf(lo.z - c.y, c.y - hi.z), 0.0)
	return Vector2(dx, dz).length()

func update(delta: float, center: Vector2) -> void:
	for t in towers:
		var pos: Vector3 = t["pos"] + wind * delta
		t["pos"] = pos
		var rel := Vector2(pos.x - center.x, pos.z - center.y)
		var d := rel.length()
		if d > wrap_radius or edge_distance(t, center) < too_close:
			var dir := rel.normalized() if d > 0.001 else Vector2.RIGHT
			rel = -dir * respawn_radius
			t["pos"] = Vector3(center.x + rel.x, pos.y, center.y + rel.y)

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
