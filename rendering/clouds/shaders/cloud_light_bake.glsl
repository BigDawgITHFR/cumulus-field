#[compute]
#version 450

layout(local_size_x = 4, local_size_y = 4, local_size_z = 4) in;
#define NO_LIGHT_VOLUME
#include "clouds_params.glslinc"
#include "clouds_common.glslinc"

layout(r16f, set = 1, binding = 0) uniform restrict writeonly image3D out_light;
layout(push_constant, std430) uniform PC { int tower; int res; int pad0; int pad1; } pc;

void main() {
	ivec3 id = ivec3(gl_GlobalInvocationID);
	if (any(greaterThanEqual(id, ivec3(pc.res)))) return;
	vec3 lo = towers[pc.tower].lo.xyz;
	vec3 hi = towers[pc.tower].hi.xyz;
	vec3 p = lo + (vec3(id) + 0.5) / float(pc.res) * (hi - lo);
	vec3 L = P.sun_dir.xyz;
	float len = max(ray_box(p, 1.0 / (L + sign(L) * 1e-6 + vec3(1e-7)), lo, hi).y, 0.0);
	float od = 0.0;
	const int STEPS = 10;
	for (int s = 0; s < STEPS; s++) {
		float a = float(s) / float(STEPS);
		float b = float(s + 1) / float(STEPS);
		float t0 = a * a * len;
		float t1 = b * b * len;
		od += cloud_density(pc.tower, p + L * (0.5 * (t0 + t1)), 1.0) * (t1 - t0);
	}
	imageStore(out_light, id + ivec3(0, 0, pc.tower * pc.res), vec4(od));
}
