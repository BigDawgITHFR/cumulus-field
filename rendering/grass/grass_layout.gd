class_name GrassLayout
extends RefCounted

## Tile offsets (relative to the tile holding the player) of a ring of tiles that covers every
## point at a distance in [inner, outer] from the player, wherever the player is inside its tile.
## Tiles that lie wholly inside `inner` or wholly beyond `outer` are left out.
static func ring_offsets(tile_size: float, inner: float, outer: float) -> Array[Vector2i]:
	var n := ceili(outer / tile_size) + 1
	var out: Array[Vector2i] = []
	for j in range(-n, n + 1):
		for i in range(-n, n + 1):
			var near := tile_size * Vector2(maxi(absi(i) - 1, 0), maxi(absi(j) - 1, 0)).length()
			var far := tile_size * Vector2(absi(i) + 1, absi(j) + 1).length()
			if near < outer and far > inner:
				out.append(Vector2i(i, j))
	return out

## World-space XZ min-corners of the ring tiles around `center`.
static func ring_origins(center: Vector2, tile_size: float, offsets: Array[Vector2i]) -> Array[Vector2]:
	var base := Vector2(floorf(center.x / tile_size), floorf(center.y / tile_size))
	var out: Array[Vector2] = []
	for o in offsets:
		out.append((base + Vector2(o)) * tile_size)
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
