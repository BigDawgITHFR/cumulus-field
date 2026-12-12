class_name GrassLayout
extends RefCounted

## World-space XZ min-corners of a (2*half)^2 grid of tiles around `center`,
## skipping the inner (2*skip)^2 tiles when skip > 0.
static func tile_origins(center: Vector2, tile_size: float, half: int, skip: int) -> Array[Vector2]:
	var base := Vector2(floorf(center.x / tile_size), floorf(center.y / tile_size))
	var out: Array[Vector2] = []
	for j in range(-half, half):
		for i in range(-half, half):
			if skip > 0 and i >= -skip and i < skip and j >= -skip and j < skip:
				continue
			out.append((base + Vector2(i, j)) * tile_size)
	return out

## Regular blade roots inside one tile, local coordinates in [0, tile_size).
static func grid_positions(tile_size: float, spacing: float) -> PackedVector2Array:
	var n := maxi(1, int(tile_size / spacing))
	var step := tile_size / float(n)
	var out := PackedVector2Array()
	for j in n:
		for i in n:
			out.append(Vector2((i + 0.5) * step, (j + 0.5) * step))
	return out
