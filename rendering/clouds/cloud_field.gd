class_name CloudField
extends RefCounted
## Tower = {pos: Vector3 (base centre, world), lo/hi: Vector3 (AABB relative to pos),
##          blobs: Array[Vector4] (xyz relative to pos, w radius)}
## Each tower is a broad cumulus mass: a flat-ish base of wide blobs plus several merged
## "heads" (columns of blobs capped by a large dome with smaller shoulder bulges).

const MAX_TOWERS := 32
const MAX_BLOBS := 32
const FLOATS_PER_TOWER := (2 + MAX_BLOBS) * 4
## Same direction as the grass wind (core/world/world_math.gd WIND_DIR; duplicated, not shared).
const WIND_DIR := Vector2(0.8, 0.6)
const FADE_IN_TIME := 25.0 # s: opacity ramp after a (re)spawn, on top of the shader's far fade

var inner_radius := 6500.0
var outer_radius := 30000.0
var respawn_radius := 33500.0
var wrap_radius := 34000.0
var too_close := 1500.0 # m from the camera to the tower's footprint edge
var wind := Vector3(WIND_DIR.x, 0.0, WIND_DIR.y) * 12.0 # m/s at cloud altitude
## Horizontal direction toward the sun (zero = no clear sector). Cloud towers are faded out
## (whole, by opacity) when any part of their footprint is within sun_clear_deg of its azimuth.
var sun_dir_xz := Vector2.ZERO
var sun_clear_deg := 33.0
var sun_soft_deg := 12.0
var big_fraction := 0.5 # share of big 5.4-8.4 km towers; the rest are 3.2-5.4 km
var time := 0.0
var towers: Array[Dictionary] = []
var _rng := RandomNumberGenerator.new()

func generate(seed_value: int, count: int, center: Vector2) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	_rng.seed = seed_value * 7919 + 13
	towers.clear()
	for k in mini(count, MAX_TOWERS):
		var big := float(k) < float(count) * big_fraction
		var t := _make_tower(rng, Vector2(5400.0, 8400.0) if big else Vector2(3200.0, 5400.0))
		var half := _half_width(t)
		var at := Vector2.ZERO
		for attempt in 48: # keep masses apart (overlap breaks march order) and out of the sun sector
			var ang := rng.randf() * TAU
			var r := lerpf(inner_radius, outer_radius, pow(rng.randf(), 1.1 if big else 0.8))
			at = Vector2(center.x + cos(ang) * r, center.y + sin(ang) * r)
			if _clear_of_others(at, half, t) and sun_fade(at, half, center) >= 1.0:
				break
		var pos: Vector3 = t["pos"]
		t["pos"] = Vector3(at.x, pos.y, at.y)
		t["age"] = FADE_IN_TIME # initial sky is fully present
		towers.append(t)

func _half_width(t: Dictionary) -> float:
	var lo: Vector3 = t["lo"]
	var hi: Vector3 = t["hi"]
	return 0.5 * maxf(hi.x - lo.x, hi.z - lo.z)

func _clear_of_others(at: Vector2, half: float, self_t: Dictionary = {}) -> bool:
	for o in towers:
		if is_same(o, self_t):
			continue
		var p: Vector3 = o["pos"]
		if at.distance_to(Vector2(p.x, p.z)) < 0.85 * (half + _half_width(o)):
			return false
	return true

## 0 inside the clear sun sector, 1 outside it (soft edge). `at` = tower centre (xz), `half` =
## footprint half width: the whole footprint has to leave the sector before the tower shows.
func sun_fade(at: Vector2, half: float, center: Vector2) -> float:
	if sun_dir_xz.length_squared() < 1e-6:
		return 1.0
	var rel := at - center
	var d := rel.length()
	if d < 1.0:
		return 0.0
	var ang := rad_to_deg(absf(rel.angle_to(sun_dir_xz)))
	var ang_half := rad_to_deg(asin(clampf(half / d, 0.0, 1.0)))
	return smoothstep(sun_clear_deg, sun_clear_deg + sun_soft_deg, ang - ang_half)

## Overall opacity of tower t this frame: sun-sector fade x fade-in after a respawn.
func opacity(t: Dictionary, center: Vector2) -> float:
	var pos: Vector3 = t["pos"]
	var age: float = t.get("age", FADE_IN_TIME)
	return sun_fade(Vector2(pos.x, pos.z), _half_width(t), center) * smoothstep(0.0, FADE_IN_TIME, age)

func _make_tower(rng: RandomNumberGenerator, w_range: Vector2) -> Dictionary:
	var w := rng.randf_range(w_range.x, w_range.y) # nominal footprint diameter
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
	# Slow evolution per blob: anim_a = (radius amplitude, angular rate, phase, vertical bob m),
	# anim_b = (xz drift amplitude x, z (m), angular rate, phase). Heads/shoulders change most, the
	# base barely: over a minute or two the crown's silhouette visibly regrows.
	var anim_a: Array[Vector4] = []
	var anim_b: Array[Vector4] = []
	for s in specs:
		var o: Vector2 = s[0]
		var r: float = s[1]
		var y := 0.0
		var ar := 0.05
		var sh := 0.05
		match s[2]:
			"base":
				y = r * 0.45
			"mid":
				y = height * s[4]
				ar = 0.08
			"dome", "shoulder", "column":
				var j: int = s[3]
				var top: float = maxf(height * head_top[j], head_r[j] * 2.6)
				var dome_y: float = top - head_r[j]
				if s[2] == "dome":
					y = dome_y
					ar = 0.1
					sh = 0.1
				elif s[2] == "shoulder":
					y = dome_y - head_r[j] * lerpf(0.25, 0.7, s[4])
					ar = 0.16
					sh = 0.12
				else:
					y = lerpf(head_r[j] * 0.8, dome_y - head_r[j] * 0.6, s[4])
					ar = 0.06
		y = minf(y, height - r)
		blobs.append(Vector4(o.x, y, o.y, r))
		var bob := r * (0.07 if s[2] in ["dome", "shoulder"] else 0.02)
		anim_a.append(Vector4(ar * rng.randf_range(0.7, 1.0), TAU / rng.randf_range(70.0, 160.0), rng.randf() * TAU, bob))
		var sa := rng.randf() * TAU
		anim_b.append(Vector4(cos(sa) * sh * r, sin(sa) * sh * r, TAU / rng.randf_range(90.0, 200.0), rng.randf() * TAU))
	# The AABB has to hold every blob at its largest/most displaced (field + light volumes map it).
	for b in blobs.size():
		var bb: Vector4 = blobs[b]
		var a: Vector4 = anim_a[b]
		var m: Vector4 = anim_b[b]
		var rmax := bb.w * (1.0 + a.x)
		lo.x = minf(lo.x, bb.x - absf(m.x) - rmax)
		hi.x = maxf(hi.x, bb.x + absf(m.x) + rmax)
		lo.z = minf(lo.z, bb.z - absf(m.y) - rmax)
		hi.z = maxf(hi.z, bb.z + absf(m.y) + rmax)
		hi.y = maxf(hi.y, bb.y + a.w + rmax)
	return {"pos": Vector3(0.0, rng.randf_range(-600.0, -150.0), 0.0), "lo": lo, "hi": hi, "blobs": blobs,
		"anim_a": anim_a, "anim_b": anim_b, "age": FADE_IN_TIME}

## Blob i of tower t at time `at_time` (xyz relative to pos, w radius).
func animated_blob(t: Dictionary, i: int, at_time: float) -> Vector4:
	var bb: Vector4 = t["blobs"][i]
	if not t.has("anim_a"):
		return bb
	var a: Vector4 = t["anim_a"][i]
	var m: Vector4 = t["anim_b"][i]
	var ph := a.y * at_time + a.z
	var sw := sin(m.z * at_time + m.w)
	return Vector4(bb.x + m.x * sw, bb.y + a.w * sin(ph + 1.3), bb.z + m.y * sw, bb.w * (1.0 + a.x * sin(ph)))

## Horizontal distance from `c` to the tower footprint (0 inside it).
func edge_distance(t: Dictionary, c: Vector2) -> float:
	var pos: Vector3 = t["pos"]
	var lo: Vector3 = pos + (t["lo"] as Vector3)
	var hi: Vector3 = pos + (t["hi"] as Vector3)
	var dx := maxf(maxf(lo.x - c.x, c.x - hi.x), 0.0)
	var dz := maxf(maxf(lo.z - c.y, c.y - hi.z), 0.0)
	return Vector2(dx, dz).length()

func update(delta: float, center: Vector2) -> void:
	time += delta
	for t in towers:
		var pos: Vector3 = t["pos"] + wind * delta
		t["pos"] = pos
		t["age"] = float(t.get("age", FADE_IN_TIME)) + delta
		var rel := Vector2(pos.x - center.x, pos.z - center.y)
		if rel.length() > wrap_radius or edge_distance(t, center) < too_close:
			respawn(t, center)

## Recycle tower t to the upwind edge of the field: a random lane parallel to the wind (uniform
## lateral offset -> uniform coverage of the disc over time), entering at respawn_radius. If that
## entry point is inside the clear sun sector it is advanced downwind until it is about to leave
## the sector, so towers are not wasted crossing it invisibly. Fades in from opacity 0.
func respawn(t: Dictionary, center: Vector2) -> void:
	var half := _half_width(t)
	var wd := Vector2(wind.x, wind.z)
	var pos: Vector3 = t["pos"]
	var fallback := Vector2.ZERO
	var fallback_visible := false
	if wd.length_squared() < 1e-6: # no wind: mirror to the opposite side
		var rel := Vector2(pos.x - center.x, pos.z - center.y)
		var dir := rel.normalized() if rel.length() > 0.001 else Vector2.RIGHT
		fallback = center - dir * respawn_radius
	else:
		wd = wd.normalized()
		var perp := Vector2(-wd.y, wd.x)
		for attempt in 32:
			var u := _rng.randf_range(-0.94, 0.94)
			var along := -sqrt(1.0 - u * u) * respawn_radius
			var at := center + perp * (u * respawn_radius) + wd * along
			# walk downwind out of the sun sector (stop before the lane's closest approach)
			while sun_fade(at, half, center) <= 0.0 and (at - center).dot(wd) < -inner_radius:
				at += wd * 500.0
			var visible := sun_fade(at, half, center) > 0.0
			if attempt == 0 or (visible and not fallback_visible):
				fallback = at
				fallback_visible = visible
			if visible and _clear_of_others(at, half, t):
				fallback = at
				break
	# No clear lane: keep the first visible one (may overlap a neighbour) - it fades in from 0 anyway.
	t["pos"] = Vector3(fallback.x, pos.y, fallback.y)
	t["age"] = 0.0

func pack(center: Vector2 = Vector2.ZERO) -> PackedFloat32Array:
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
		out[o + 4] = hi.x; out[o + 5] = hi.y; out[o + 6] = hi.z; out[o + 7] = opacity(t, center)
		for b in blobs.size():
			var bb := animated_blob(t, b, time)
			var bo := o + 8 + b * 4
			out[bo] = pos.x + bb.x; out[bo + 1] = pos.y + bb.y; out[bo + 2] = pos.z + bb.z; out[bo + 3] = bb.w
	return out
