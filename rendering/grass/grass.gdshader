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
uniform float height_min = 0.25;
uniform float height_max = 0.55;
// Share of the height that follows the clump noise (rest is per-blade random), and the clump size in metres.
uniform float clump_weight = 0.4;
uniform float clump_scale = 3.0;
uniform float width_scale = 1.0;
uniform float bend_strength = 0.6;
// Static per-blade lean in a random direction, so blades curve and droop instead of standing like spikes.
uniform float droop = 0.35;
uniform int seed = 0;
// Distant layers are seen side-on, which shows more of the dark lower blade; biasing the colour
// toward the tip keeps their average brightness in line with the layer in front.
uniform float tip_bias = 0.0;
uniform vec3 base_color : source_color = vec3(0.2, 0.29, 0.08);
uniform vec3 tip_color : source_color = vec3(0.43, 0.52, 0.17);
uniform vec3 dry_tip_color : source_color = vec3(0.62, 0.57, 0.26);

varying float v_t;
varying float v_hue;
varying float v_gust;
varying float v_dry;

void vertex() {
	vec3 root = MODEL_MATRIX[3].xyz;
	int ix = int(floor(root.x * 64.0)) + seed * 7919;
	int iz = int(floor(root.z * 64.0)) - seed * 104729;
	float r1 = wm_hash2(ix, iz);
	float r2 = wm_hash2(ix + 9127, iz - 331);
	float r3 = wm_hash2(ix - 4421, iz + 7719);
	float r4 = wm_hash2(ix + 3301, iz + 5531);
	vec2 base_xz = root.xz + (vec2(r1, r2) - 0.5) * spacing;
	float dist = length(base_xz - player_position.xz);
	float fin = smoothstep(fade_in_start, fade_in_end, dist);
	float fout = 1.0 - smoothstep(fade_out_start, fade_out_end, dist);
	float fout_density = mix(fout, 1.0, fade_out_shrink);
	// Per-blade threshold: each blade shrinks over a short window of the fade instead of popping.
	float keep = smoothstep(r4, min(r4 + 0.2, 1.0001), fin * fout_density);
	float shrink = mix(1.0, fout, fade_out_shrink);
	if (keep * shrink <= 0.0) {
		// Outside this layer's band: collapse the blade and skip the noise and wind work.
		VERTEX = vec3(0.0);
		v_t = 0.0;
		v_hue = 0.0;
		v_gust = 0.0;
		v_dry = 0.0;
	} else {
		float clump = value_noise(base_xz / clump_scale);
		float h = mix(height_min, height_max, r3 * (1.0 - clump_weight) + clump * clump_weight) * keep * shrink;
		float yaw = r1 * 6.2831853;
		vec2 side = vec2(cos(yaw), sin(yaw));
		float lean_yaw = r2 * 6.2831853;
		vec2 lean_dir = vec2(cos(lean_yaw), sin(lean_yaw));
		float t = VERTEX.y;
		float gust = wind_gust(base_xz, wind_time);
		float sway = sin(wind_time * 2.3 + r2 * 6.28 + base_xz.x * 0.3) * 0.08;
		float t2 = t * t;
		vec2 bend = WIND_DIR * (0.12 + gust * bend_strength + sway) * t2 + lean_dir * droop * (0.5 + r3) * t2;
		float b2 = dot(bend, bend);
		vec3 wp;
		wp.xz = base_xz + side * VERTEX.x * width_scale + bend * h;
		// Keep blade length roughly constant: the more it bends, the lower the tip.
		wp.y = terrain_height(base_xz) - curvature_drop(dist) + t * h * (1.0 - 0.35 * b2);
		VERTEX = wp - root;
		vec3 facing = vec3(-side.y, 0.0, side.x);
		NORMAL = normalize(mix(facing, vec3(0.0, 1.0, 0.0), 0.8));
		v_t = t;
		v_hue = clump * 0.6 + r3 * 0.4;
		v_gust = gust;
		v_dry = smoothstep(0.55, 0.85, value_noise(base_xz / 60.0 + 7.0));
	}
}

void fragment() {
	// cull_disabled makes Godot flip NORMAL on back faces; blades use one up-leaning normal for both sides.
	if (!FRONT_FACING) {
		NORMAL = -NORMAL;
	}
	vec3 tip = mix(tip_color, dry_tip_color, v_dry * 0.6 + v_hue * 0.25);
	float tt = mix(v_t, 1.0, tip_bias);
	vec3 col = mix(base_color, tip, smoothstep(0.0, 1.0, tt));
	col *= 0.9 + 0.2 * v_hue;
	col *= 1.0 + 0.15 * v_gust * v_t;
	ALBEDO = col;
	ROUGHNESS = 0.8 - 0.1 * v_gust;
	SPECULAR = 0.15;
	BACKLIGHT = vec3(0.3, 0.35, 0.1) * v_t;
	AO = mix(0.8, 1.0, tt);
	AO_LIGHT_AFFECT = 0.4;
}
