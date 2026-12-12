#[compute]
#version 450
// clouds_common rev: rounded domes v1

layout(local_size_x = 4, local_size_y = 4, local_size_z = 4) in;
#define NO_LIGHT_VOLUME
#define NO_FIELD_VOLUME
#include "clouds_params.glslinc"
#include "clouds_common.glslinc"

// Bakes one tower's domain-warped metaball field (sum over its blobs) into its slice of the field atlas, so the
// march samples one texture instead of looping over every blob per density sample.
layout(r16f, set = 1, binding = 0) uniform restrict writeonly image3D out_field;
layout(push_constant, std430) uniform PC { int tower; int res; int pad0; int pad1; } pc;

void main() {
	ivec3 id = ivec3(gl_GlobalInvocationID);
	if (any(greaterThanEqual(id, ivec3(pc.res)))) return;
	vec3 lo, hi;
	field_box(pc.tower, lo, hi);
	vec3 p = lo + (vec3(id) + 0.5) / float(pc.res) * (hi - lo);
	float v = warped_field(pc.tower, p);
	// Outside the blobs v is minus the distance. Keep a 2-voxel band of exact zeros first, so
	// trilinear filtering never blends a small positive field with a big negative distance
	// (that produced flat, voxel-aligned faces on the cloud surface).
	vec3 vox = (hi - lo) / float(pc.res);
	if (v < 0.0) v = min(v + 2.0 * max(vox.x, max(vox.y, vox.z)), 0.0);
	imageStore(out_field, id + ivec3(0, 0, pc.tower * pc.res), vec4(v));
}
