#[compute]
#version 450
// clouds_common rev: evolve v2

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

	// Nearest MAX_HITS tower intervals along the ray, sorted by entry (small arrays stay in registers).
	const int MAX_HITS = 6;
	vec2 iv[MAX_HITS];
	int ids[MAX_HITS];
	int n = 0;
	int count = int(P.sun_dir.w);
	for (int i = 0; i < count; i++) {
		if (towers[i].hi.w <= 0.0) continue; // fully faded (sun sector / just respawned): no hit slot
		vec2 t = ray_box(ro, inv_rd, towers[i].lo.xyz - vec3(P.haze_color.w, 0.0, P.haze_color.w), towers[i].hi.xyz + vec3(P.haze_color.w)); // padded for the billow warp
		t.y = min(t.y, t_ground);
		if (t.x < t.y && (n < MAX_HITS || t.x < iv[MAX_HITS - 1].x)) {
			int j = min(n, MAX_HITS - 1);
			while (j > 0 && iv[j - 1].x > t.x) { iv[j] = iv[j - 1]; ids[j] = ids[j - 1]; j--; }
			iv[j] = t;
			ids[j] = i;
			n = min(n + 1, MAX_HITS);
		}
	}

	vec3 scatter = vec3(0.0);
	float trans = 1.0;
	float dist_acc = 0.0;
	float w_acc = 0.0;
	for (int k = 0; k < n && trans > 0.015; k++) {
		int ti = ids[k];
		float fade = tower_fade(ti);
		if (fade <= 0.0) continue;
		float len = iv[k].y - iv[k].x;
		// Empty space: coarse steps; once density is found step back and march finely. Fine step
		// grows with distance (pixel footprint) and with depth into the cloud (less visible).
		float dt_fine = clamp(iv[k].x * 0.0032, 26.0, 80.0);
		float dt = dt_fine * 3.0;
		float t = iv[k].x + dt * jitter;
		bool inside = false;
		int empty = 0;
		for (int s = 0; s < 256 && t < iv[k].y && trans > 0.015; s++) {
			vec3 p = ro + rd * t;
			float f = field_at(ti, p);
			if (f < -dt_fine) { // outside every blob: sphere-trace (field stores -distance; warp distorts it a little)
				t += max(-f * 0.6, dt);
				inside = false;
				dt = dt_fine * 3.0;
				continue;
			}
			if (!inside) { // coarse probe with the cheap shape-only density (detail only erodes)
				if (cloud_density_f(ti, p, f, 1.0) > 0.0) { inside = true; t = max(t - dt, iv[k].x); dt = dt_fine; continue; }
				t += dt;
				continue;
			}
			float d = cloud_density_f(ti, p, f, 0.0);
			if (d > 0.001) {
				// Fade by opacity (not density) so near/far-fading masses keep their crisp shape.
				float tr = mix(1.0, exp(-d * sigma * dt), fade);
				float w = trans * (1.0 - tr);
				scatter += w * in_scatter(ti, p, mu, d, jitter);
				dist_acc += t * w;
				w_acc += w;
				trans *= tr;
				empty = 0;
				dt = dt_fine * (1.0 + 1.5 * (1.0 - trans));
			} else if (++empty > 6) {
				inside = false;
				dt = dt_fine * 3.0;
				empty = 0;
			}
			t += dt;
		}
	}
	float dist = w_acc > 0.0 ? dist_acc / w_acc : 1e6;
	float haze = 1.0 - exp(-dist / P.amb_top.w);
	scatter = mix(scatter, P.haze_color.rgb * (1.0 - trans), haze);
	imageStore(out_cloud, id, vec4(scatter, trans));
	imageStore(out_dist, id, vec4(dist));
}
