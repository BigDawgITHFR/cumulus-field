shader_type spatial;
render_mode cull_disabled;

#include "res://core/shaders/common/world.gdshaderinc"

uniform float spacing = 0.14;
// Fade-in thins blades out stochastically (density crossfade with the layer inside this one).
uniform float fade_in_start = -2.0;
uniform float fade_in_end = -1.0;
uniform float fade_out_start = 26.0;
uniform float fade_out_end = 32.0;
// 0 = fade out by density (crossfade with the next layer), 1 = fade out by shrinking blades into the ground.
uniform float fade_out_shrink = 0.0;
uniform float height_min = 0.6;
uniform float height_max = 1.2;
// Share of the height that follows the clump noise (rest is per-blade random), and the clump size in metres.
uniform float clump_weight = 0.4;
uniform float clump_scale = 3.0;
uniform float width_scale = 1.0;
// Gust bend at the tip (fraction of height) on top of the steady downwind comb.
uniform float bend_strength = 0.55;
uniform float comb = 0.38;
// Static per-blade lean in a random direction, so blades curve and droop instead of standing like spikes.
uniform float droop = 0.3;
// Twist (radians) of the blade from root to tip, random sign per blade.
uniform float twist = 0.9;
uniform int seed = 0;
// Distant layers are seen side-on, which shows more of the dark lower blade; biasing the colour
// toward the tip keeps their average brightness in line with the layer in front.
uniform float tip_bias = 0.0;
// Share of blades that carry a small flower head, and the head size (m). head_t is the height of the
// blade mesh's last ring (GrassBladeMesh.ring_t), above which the head is drawn.
uniform float flower_chance = 0.0;
uniform float flower_size = 0.03;
uniform float head_t = 0.9;
// Tip brightness multiplier (the ground cover lives in the tall grass's shade).
uniform float tip_shade = 1.0;
uniform vec3 base_color : source_color = vec3(0.012, 0.022, 0.006);
uniform vec3 tip_color : source_color = vec3(0.42, 0.58, 0.13);
uniform vec3 lush_tip_color : source_color = vec3(0.17, 0.4, 0.06);
uniform vec3 dry_tip_color : source_color = vec3(0.66, 0.6, 0.25);

varying float v_t;
varying float v_hue;
varying float v_gust;
varying vec2 v_patch;
varying float v_flower;
varying vec3 v_flower_col;

void vertex() {
	vec3 root = MODEL_MATRIX[3].xyz;
	int ix = int(floor(root.x * 64.0)) + seed * 7919;
	int iz = int(floor(root.z * 64.0)) - seed * 104729;
	float r1 = wm_hash2(ix, iz);
	float r2 = wm_hash2(ix + 9127, iz - 331);
	float r3 = wm_hash2(ix - 4421, iz + 7719);
	float r4 = wm_hash2(ix + 3301, iz + 5531);
	float r5 = wm_hash2(ix - 7177, iz - 2203);
	vec2 base_xz = root.xz + (vec2(r1, r2) - 0.5) * spacing;
	float dist = length(base_xz - player_position.xz);
	float fin = smoothstep(fade_in_start, fade_in_end, dist);
	float fout = 1.0 - smoothstep(fade_out_start, fade_out_end, dist);
	float fout_density = mix(fout, 1.0, fade_out_shrink);
	// Per-blade threshold: each blade shrinks over a short window of the fade instead of popping.
	float keep = smoothstep(r4, min(r4 + 0.2, 1.0001), fin * fout_density);
	float shrink = mix(1.0, fout, fade_out_shrink);
	v_t = 0.0;
	v_hue = 0.0;
	v_gust = 0.0;
	v_patch = vec2(0.0);
	v_flower = 0.0;
	v_flower_col = vec3(0.0);
	if (keep * shrink <= 0.0) {
		// Outside this layer's band: collapse the blade and skip the noise and wind work.
		VERTEX = vec3(0.0);
	} else {
		float clump = value_noise(base_xz / clump_scale + float(seed) * 3.7);
		vec2 mp = meadow_patch(base_xz);
		// Lush patches grow taller, dry patches shorter.
		float hv = r3 * (1.0 - clump_weight) + clump * clump_weight;
		float h = mix(height_min, height_max, hv) * (1.0 + 0.15 * mp.y - 0.2 * mp.x) * keep * shrink;
		float t = VERTEX.y;
		float w = VERTEX.x * width_scale;
		// Rare flower heads, more of them in loose drifts; the stem pokes a little above the grass.
		float drift = smoothstep(0.35, 0.8, value_noise(base_xz / 9.0 + vec2(19.0, 3.0)));
		bool flower = r5 < flower_chance * (0.3 + 1.7 * drift);
		float stiff = 1.0;
		if (flower) {
			h = max(h, height_max * 0.7) * 1.08 + flower_size;
			stiff = 0.35;
			float fsel = fract(r3 * 13.7 + r1 * 7.3);
			v_flower_col = fsel < 0.45 ? vec3(0.95, 0.93, 0.85) : (fsel < 0.75 ? vec3(0.95, 0.78, 0.18) : vec3(0.62, 0.48, 0.8));
			if (t >= head_t - 0.001) {
				// Last ring becomes the widest point of a small head that ends at the tip.
				float hy = t < 0.999 ? 1.0 - flower_size / max(h, 0.01) : 1.0;
				w = sign(VERTEX.x) * flower_size * 0.6;
				t = hy;
				v_flower = 1.0;
			} else {
				w *= 0.45;
				t *= (1.0 - flower_size / max(h, 0.01)) / head_t;
			}
		}
		float yaw = r1 * 6.2831853 + (r5 - 0.5) * twist * t * 2.0;
		vec2 side = vec2(cos(yaw), sin(yaw));
		float lean_yaw = r2 * 6.2831853;
		vec2 lean_dir = vec2(cos(lean_yaw), sin(lean_yaw));
		float gust = wind_gust(base_xz, wind_time);
		// Gentle per-blade flutter, a little stronger inside gusts.
		float flutter = sin(wind_time * (1.6 + r3) + r2 * 6.28) * (0.025 + 0.04 * gust);
		// Curve grows toward the tip (t^2 plus a t^3 droop).
		float c2 = t * t;
		float c3 = c2 * t;
		vec2 bend = WIND_DIR * (comb + gust * bend_strength + flutter) * stiff * c2
			+ lean_dir * droop * (0.4 + r3) * stiff * c3;
		float b2 = dot(bend, bend);
		vec3 wp;
		wp.xz = base_xz + side * w + bend * h;
		// Keep blade length roughly constant: the more it bends, the lower the tip.
		wp.y = terrain_height(base_xz) - curvature_drop(dist) + t * h * (1.0 - 0.3 * b2);
		VERTEX = wp - root;
		vec3 facing = vec3(-side.y, 0.0, side.x);
		// Bent tops turn toward the sky and catch the light.
		NORMAL = normalize(mix(facing, vec3(0.0, 1.0, 0.0), 0.65 + 0.25 * gust * t));
		v_t = t;
		v_hue = clump * 0.6 + r3 * 0.4;
		v_gust = gust;
		v_patch = mp;
	}
}

void fragment() {
	// cull_disabled makes Godot flip NORMAL on back faces; blades use one up-leaning normal for both sides.
	if (!FRONT_FACING) {
		NORMAL = -NORMAL;
	}
	vec3 tip = mix(tip_color, lush_tip_color, v_patch.y * 0.85);
	tip = mix(tip, dry_tip_color, v_patch.x * 0.75 + v_hue * 0.12);
	// Per-clump hue: some clumps lean yellow-green, others blue-green.
	float hs = v_hue - 0.5;
	tip *= vec3(1.0 + 0.4 * hs, 1.0 + 0.08 * hs, 1.0 - 0.5 * hs) * tip_shade;
	float tt = mix(v_t, 1.0, tip_bias);
	// Near-black roots, deep green through the lower third, light only toward the tip.
	float g = pow(smoothstep(0.0, 0.95, tt), 1.6);
	vec3 col = mix(base_color, tip, g);
	col *= 0.85 + 0.3 * v_hue;
	// Sheen on bent tops inside a gust.
	float sheen = v_gust * tt * tt;
	col *= 1.0 + 0.4 * sheen;
	float fl = smoothstep(0.9, 1.0, v_flower);
	col = mix(col, v_flower_col, fl);
	ALBEDO = col;
	ROUGHNESS = 0.78 - 0.3 * sheen;
	SPECULAR = 0.15 + 0.25 * sheen;
	BACKLIGHT = mix(vec3(0.3, 0.42, 0.08) * g, vec3(0.25), fl);
	AO = mix(0.12, 1.0, smoothstep(0.0, 0.75, tt));
	AO_LIGHT_AFFECT = 0.85;
}
