shader_type spatial;
render_mode cull_disabled;

#include "res://core/shaders/common/world.gdshaderinc"

uniform vec3 grass_dark : source_color = vec3(0.16, 0.24, 0.07);
uniform vec3 grass_light : source_color = vec3(0.42, 0.48, 0.16);
uniform vec3 grass_dry : source_color = vec3(0.55, 0.5, 0.22);

varying vec3 world_pos;

void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float d = length(wp.xz - player_position.xz);
	wp.y = terrain_height(wp.xz) - curvature_drop(d);
	world_pos = wp;
	float e = 0.5;
	float hx = terrain_height(wp.xz + vec2(e, 0.0)) - terrain_height(wp.xz - vec2(e, 0.0));
	float hz = terrain_height(wp.xz + vec2(0.0, e)) - terrain_height(wp.xz - vec2(0.0, e));
	VERTEX = wp - MODEL_MATRIX[3].xyz;
	NORMAL = normalize(vec3(-hx, 2.0 * e, -hz));
}

void fragment() {
	vec2 xz = world_pos.xz;
	float n1 = value_noise(xz / 9.0);
	float n2 = value_noise(xz / 2.3 + 31.0);
	float dry = smoothstep(0.55, 0.85, value_noise(xz / 60.0 + 7.0));
	vec3 col = mix(grass_dark, grass_light, n1 * 0.7 + n2 * 0.3);
	col = mix(col, grass_dry, dry * 0.5);
	col *= 1.0 + 0.15 * wind_gust(xz, wind_time);
	ALBEDO = col;
	ROUGHNESS = 0.95;
	SPECULAR = 0.2;
}
