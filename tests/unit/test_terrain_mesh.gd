extends "res://tests/test_case.gd"

const Builder := preload("res://rendering/terrain/terrain_mesh_builder.gd")

func test_rings_reach_twenty_km() -> void:
	var r := Builder.ring_radii(0.5, 1.045, 172)
	assert_eq(r.size(), 172, "ring count")
	assert_near(r[0], 0.5, 1e-6, "first ring")
	assert_true(r[171] > 20000.0, "last ring beyond 20 km, got %f" % r[171])

func test_mesh_vertex_and_index_counts() -> void:
	var mesh := Builder.build(0.5, 1.045, 10, 16)
	var arrays := mesh.surface_get_arrays(0)
	assert_eq((arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size(), 1 + 10 * 16, "verts")
	assert_eq((arrays[Mesh.ARRAY_INDEX] as PackedInt32Array).size(), 16 * 3 + 9 * 16 * 6, "indices")
