class_name GrassBladeMesh
extends RefCounted

## Tapered blade, height 0..1 on Y (scaled in the shader), width on X. Rings bunch toward the tip,
## where the blade bends most; the profile swells slightly above the base and then tapers long.
static func build(segments: int, base_width: float) -> ArrayMesh:
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var idx := PackedInt32Array()
	for s in segments:
		var t := ring_t(s, segments)
		var w := base_width * width_profile(t) * 0.5
		verts.append(Vector3(-w, t, 0.0))
		verts.append(Vector3(w, t, 0.0))
		uvs.append(Vector2(0.0, t))
		uvs.append(Vector2(1.0, t))
		normals.append(Vector3.BACK)
		normals.append(Vector3.BACK)
	verts.append(Vector3(0.0, 1.0, 0.0))
	uvs.append(Vector2(0.5, 1.0))
	normals.append(Vector3.BACK)
	for s in segments - 1:
		var a := s * 2
		idx.append_array([a, a + 1, a + 2, a + 1, a + 3, a + 2])
	var last := (segments - 1) * 2
	idx.append_array([last, last + 1, segments * 2])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

## Height (0..1) of ring `s` of `segments`; rings get closer together toward the tip.
static func ring_t(s: int, segments: int) -> float:
	return 1.0 - pow(1.0 - float(s) / float(segments), 1.4)

## Width relative to base_width at height t: ~0.7 at the root, widest (~0.8) low on the blade, long taper to 0.
static func width_profile(t: float) -> float:
	return (0.7 + 2.0 * t) * pow(1.0 - t, 1.5)
