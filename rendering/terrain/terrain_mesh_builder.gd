class_name TerrainMeshBuilder
extends RefCounted
## Radial grid centred on the origin; ring spacing grows geometrically.

static func ring_radii(first: float, growth: float, count: int) -> PackedFloat32Array:
	var r := PackedFloat32Array()
	var radius := first
	var step := first
	for i in count:
		r.append(radius)
		step *= growth
		radius += step
	return r

static func build(first: float, growth: float, ring_count: int, segments: int) -> ArrayMesh:
	var radii := ring_radii(first, growth, ring_count)
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var indices := PackedInt32Array()
	verts.append(Vector3.ZERO)
	normals.append(Vector3.UP)
	for r in radii:
		for s in segments:
			var a := TAU * float(s) / float(segments)
			verts.append(Vector3(cos(a) * r, 0.0, sin(a) * r))
			normals.append(Vector3.UP)
	for s in segments:
		var s1 := (s + 1) % segments
		indices.append_array([0, 1 + s, 1 + s1])
	for ring in ring_count - 1:
		var a0 := 1 + ring * segments
		var b0 := a0 + segments
		for s in segments:
			var s1 := (s + 1) % segments
			indices.append_array([a0 + s, b0 + s, a0 + s1, a0 + s1, b0 + s, b0 + s1])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
