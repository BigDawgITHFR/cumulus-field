class_name WorldMath
extends RefCounted
## CPU twin of core/shaders/common/world.gdshaderinc. Keep both in sync.

const PLANET_RADIUS := 6371000.0
const TERRAIN_AMP := 1.2
const WIND_DIR := Vector2(0.8, 0.6)
const GUST_SCALE := 70.0
const GUST_SPEED := 3.2
const WAVE_LENGTH := 22.0

static func hash2(ix: int, iz: int) -> float:
	var h := (ix * 374761393 + iz * 668265263) & 0xFFFFFFFF
	h = ((h ^ (h >> 13)) * 1274126177) & 0xFFFFFFFF
	h = h ^ (h >> 16)
	return float(h & 0xFFFFFF) / 16777216.0

static func value_noise(p: Vector2) -> float:
	var i := Vector2i(floori(p.x), floori(p.y))
	var f := p - Vector2(i)
	var u := f * f * (Vector2(3.0, 3.0) - 2.0 * f)
	var a := hash2(i.x, i.y)
	var b := hash2(i.x + 1, i.y)
	var c := hash2(i.x, i.y + 1)
	var d := hash2(i.x + 1, i.y + 1)
	return lerpf(lerpf(a, b, u.x), lerpf(c, d, u.x), u.y)

static func terrain_height(xz: Vector2) -> float:
	var n := 0.7 * value_noise(xz / 180.0) + 0.3 * value_noise(xz / 45.0 + Vector2(17.3, 9.1))
	return (n - 0.5) * 2.0 * TERRAIN_AMP

static func curvature_drop(dist: float) -> float:
	return dist * dist / (2.0 * PLANET_RADIUS)

static func wind_gust(xz: Vector2, t: float) -> float:
	var q := xz - WIND_DIR * GUST_SPEED * t
	var p := q / GUST_SCALE
	var g := 0.7 * value_noise(p) + 0.3 * value_noise(p * 2.1 + Vector2(5.2, 1.7))
	var along := q.dot(WIND_DIR) / WAVE_LENGTH + 0.6 * value_noise(q / 31.0 + Vector2(3.1, 8.4))
	var wave := 0.5 + 0.5 * sin(along * TAU)
	var w := lerpf(g, wave * (0.35 + g), 0.55)
	return smoothstep(0.18, 0.85, w)
