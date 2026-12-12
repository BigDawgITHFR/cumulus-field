#[compute]
#version 450
// clouds_common rev: rounded domes v1

layout(local_size_x = 4, local_size_y = 4, local_size_z = 4) in;
#define NO_LIGHT_VOLUME
#include "clouds_params.glslinc"
#include "clouds_common.glslinc"

// r: sun optical depth from P.light.w (end of the march's short full-detail shadow ray) to the
//    box exit; g: optical depth straight up (sky occlusion for the ambient term).
layout(rg16f, set = 1, binding = 0) uniform restrict writeonly image3D out_light;
layout(push_constant, std430) uniform PC { int tower; int res; int pad0; int pad1; } pc;

float march_od(vec3 p, vec3 dir, float start, float len, int steps) {
	float od = 0.0;
	float span = max(len - start, 0.0);
	for (int s = 0; s < steps; s++) {
		float a = float(s) / float(steps);
		float b = float(s + 1) / float(steps);
		float t0 = start + a * a * span;
		float t1 = start + b * b * span;
		od += cloud_density(pc.tower, p + dir * (0.5 * (t0 + t1)), 0.0) * (t1 - t0);
	}
	return od;
}

void main() {
	ivec3 id = ivec3(gl_GlobalInvocationID);
	if (any(greaterThanEqual(id, ivec3(pc.res)))) return;
	vec3 lo = towers[pc.tower].lo.xyz;
	vec3 hi = towers[pc.tower].hi.xyz;
	vec3 p = lo + (vec3(id) + 0.5) / float(pc.res) * (hi - lo);
	vec3 L = P.sun_dir.xyz;
	float len = max(ray_box(p, 1.0 / (L + sign(L) * 1e-6 + vec3(1e-7)), lo, hi).y, 0.0);
	float od_sun = march_od(p, L, P.light.w, len, 12);
	float od_up = march_od(p, vec3(0.0, 1.0, 0.0), 0.0, min(hi.y - p.y, 2500.0), 6);
	imageStore(out_light, id + ivec3(0, 0, pc.tower * pc.res), vec4(od_sun, od_up, 0.0, 0.0));
}
