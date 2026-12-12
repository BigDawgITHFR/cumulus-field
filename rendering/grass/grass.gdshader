shader_type spatial;
render_mode cull_disabled;

#include "res://core/shaders/common/world.gdshaderinc"

uniform float spacing = 0.14;
uniform float fade_in_start = -2.0;
uniform float fade_in_end = -1.0;
uniform float fade_out_start = 26.0;
uniform float fade_out_end = 32.0;
uniform float height_min = 0.45;
uniform float height_max = 0.9;
uniform float width_scale = 1.0;
uniform float bend_strength = 0.9;
uniform vec3 base_color : source_color = vec3(0.10, 0.17, 0.04);
uniform vec3 tip_color : source_color = vec3(0.46, 0.55, 0.17);
uniform vec3 dry_tip_color : source_color = vec3(0.66, 0.60, 0.26);

varying float v_t;
varying float v_hue;
varying float v_gust;
varying float v_dry;

void vertex() {
	vec3 root = MODEL_MATRIX[3].xyz;
	int ix = int(floor(root.x * 64.0));
	int iz = int(floor(root.z * 64.0));
	float r1 = wm_hash2(ix, iz);
	float r2 = wm_hash2(ix + 9127, iz - 331);
	float r3 = wm_hash2(ix - 4421, iz + 7719);
	vec2 base_xz = root.xz + (vec2(r1, r2) - 0.5) * spacing;
	float dist = length(base_xz - player_position.xz);
	float fade = smoothstep(fade_in_start, fade_in_end, dist) * (1.0 - smoothstep(fade_out_start, fade_out_end, dist));
	float clump = value_noise(base_xz / 3.0);
	float h = mix(height_min, height_max, r3 * 0.6 + clump * 0.4) * fade;
	float yaw = r1 * 6.2831853;
	vec2 side = vec2(cos(yaw), sin(yaw));
	float t = VERTEX.y;
	float gust = wind_gust(base_xz, wind_time);
	float sway = sin(wind_time * 2.3 + r2 * 6.28 + base_xz.x * 0.3) * 0.12;
	float bend = (0.15 + gust * bend_strength + sway) * t * t;
	vec3 wp;
	wp.xz = base_xz + side * VERTEX.x * width_scale + WIND_DIR * bend * h;
	wp.y = terrain_height(base_xz) - curvature_drop(dist) + t * h * (1.0 - 0.35 * bend * bend);
	VERTEX = wp - root;
	vec3 facing = vec3(-side.y, 0.0, side.x);
	NORMAL = normalize(mix(facing, vec3(0.0, 1.0, 0.0), 0.6));
	v_t = t;
	v_hue = clump * 0.6 + r3 * 0.4;
	v_gust = gust;
	v_dry = smoothstep(0.55, 0.85, value_noise(base_xz / 60.0 + 7.0));
}

void fragment() {
	// cull_disabled makes Godot flip NORMAL on back faces; blades use one up-leaning normal for both sides.
	if (!FRONT_FACING) {
		NORMAL = -NORMAL;
	}
	vec3 tip = mix(tip_color, dry_tip_color, v_dry * 0.6 + v_hue * 0.25);
	vec3 col = mix(base_color, tip, smoothstep(0.0, 1.0, v_t));
	col *= 0.85 + 0.3 * v_hue;
	col *= 1.0 + 0.25 * v_gust * v_t;
	ALBEDO = col;
	ROUGHNESS = 0.6 - 0.25 * v_gust;
	SPECULAR = 0.35;
	BACKLIGHT = vec3(0.35, 0.4, 0.1) * v_t;
	AO = mix(0.35, 1.0, v_t);
	AO_LIGHT_AFFECT = 0.6;
}
