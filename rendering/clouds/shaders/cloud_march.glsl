#[compute]
#version 450

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
#include "clouds_params.glslinc"
#include "clouds_common.glslinc"

layout(rgba16f, set = 1, binding = 0) uniform restrict writeonly image2D out_cloud; // rgb inscatter, a transmittance
layout(r32f, set = 1, binding = 1) uniform restrict writeonly image2D out_dist;
layout(push_constant, std430) uniform PC { ivec2 pixel_offset; ivec2 pixel_stride; } pc;

void main() {
	ivec2 id = ivec2(gl_GlobalInvocationID.xy);
	if (any(greaterThanEqual(id, imageSize(out_cloud)))) return;
	ivec2 tpx = id * pc.pixel_stride + pc.pixel_offset;
	vec2 uv = (vec2(tpx) + 0.5) / P.sizes.zw;
	vec3 ro = P.cam_pos.xyz;
	vec3 rd = ray_dir(uv);
	vec3 inv_rd = 1.0 / (rd + vec3(1e-7));
	float t_ground = ray_ground(max(ro.y, 0.5), rd);
	float jitter = ign(vec2(tpx), P.cam_fwd.w);
	float mu = dot(rd, P.sun_dir.xyz);
	float sigma = P.amb_bottom.w;

	vec2 iv[MAX_TOWERS];
	int ids[MAX_TOWERS];
	int n = 0;
	int count = int(P.sun_dir.w);
	for (int i = 0; i < count; i++) {
		vec2 t = ray_box(ro, inv_rd, towers[i].lo.xyz - vec3(P.haze_color.w, 0.0, P.haze_color.w), towers[i].hi.xyz + vec3(P.haze_color.w)); // padded for the billow warp
		t.y = min(t.y, t_ground);
		if (t.x < t.y) {
			int j = n;
			while (j > 0 && iv[j - 1].x > t.x) { iv[j] = iv[j - 1]; ids[j] = ids[j - 1]; j--; }
			iv[j] = t;
			ids[j] = i;
			n++;
		}
	}

	vec3 scatter = vec3(0.0);
	float trans = 1.0;
	float dist_acc = 0.0;
	float w_acc = 0.0;
	for (int k = 0; k < n && trans > 0.01; k++) {
		int ti = ids[k];
		float fade = tower_fade(ti);
		if (fade <= 0.0) continue;
		float len = iv[k].y - iv[k].x;
		int steps = int(clamp(len / 60.0, 24.0, 96.0));
		float dt = len / float(steps);
		float t = iv[k].x + dt * jitter;
		for (int s = 0; s < steps && trans > 0.01; s++, t += dt) {
			vec3 p = ro + rd * t;
			float d = cloud_density(ti, p, 0.0) * fade;
			if (d > 0.001) {
				float tr = exp(-d * sigma * dt);
				float w = trans * (1.0 - tr);
				scatter += w * in_scatter(ti, p, mu, d);
				dist_acc += t * w;
				w_acc += w;
				trans *= tr;
			}
		}
	}
	float dist = w_acc > 0.0 ? dist_acc / w_acc : 1e6;
	float haze = 1.0 - exp(-dist / P.amb_top.w);
	scatter = mix(scatter, P.haze_color.rgb * (1.0 - trans), haze);
	imageStore(out_cloud, id, vec4(scatter, trans));
	imageStore(out_dist, id, vec4(dist));
}
