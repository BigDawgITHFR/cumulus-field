shader_type spatial;
render_mode cull_disabled;

#include "res://core/shaders/common/world.gdshaderinc"

uniform vec3 grass_dark : source_color = vec3(0.16, 0.24, 0.07);
uniform vec3 grass_light : source_color = vec3(0.42, 0.48, 0.16);
uniform vec3 grass_dry : source_color = vec3(0.55, 0.5, 0.22);
// Past the near grass the ground blends to the average colour of the grass, so where the far layer
// shrinks into the ground (~175-205 m) there is no darker strip.
uniform vec3 far_color : source_color = vec3(0.41, 0.5, 0.16);
uniform vec3 far_dry_color : source_color = vec3(0.55, 0.54, 0.24);
uniform float far_blend_start = 40.0;
uniform float far_blend_end = 150.0;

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
	float far = smoothstep(far_blend_start, far_blend_end, length(xz - player_position.xz));
	col = mix(col, mix(far_color, far_dry_color, dry * 0.6), far);
	col *= 1.0 + 0.15 * wind_gust(xz, wind_time);
	ALBEDO = col;
	ROUGHNESS = mix(0.95, 0.8, far);
	SPECULAR = mix(0.2, 0.15, far);
}
