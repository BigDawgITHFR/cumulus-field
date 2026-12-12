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
// Ground under the near grass sits in the blades' shadow: darkened close to the player.
uniform float under_grass_dark = 0.3;
uniform float under_grass_end = 55.0;

// Optional textured ground (ground_mode 1); 0 keeps the procedural colour above. World-XZ UVs.
group_uniforms textured_ground;
uniform int ground_mode : hint_range(0, 1) = 0;
uniform sampler2D ground_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D ground_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D ground_orm : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform bool use_ground_normal = false;
uniform bool use_ground_orm = false;
uniform float normal_strength = 1.0;
uniform float uv_scale = 0.35;
// Anti-tiling: a second sample, rotated and offset at a slightly different scale, blended in by
// low-frequency noise (0 = single sample, as in the source projects).
uniform float antitile = 1.0;
uniform float antitile_noise_scale = 7.0;
// Colour controls: contrast around the texture's mean, then a luminance-keeping recolour toward
// tint, then a brightness gain. Patches darken some areas like monastery-mist's terrain shader.
uniform float contrast = 1.0;
uniform vec3 tint : source_color = vec3(0.42, 0.48, 0.16);
uniform float tint_strength = 0.0;
uniform float brightness = 1.0;
uniform float patch_dark = 1.0;
uniform float ground_roughness = 1.0;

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
	TANGENT = normalize(vec3(1.0, 0.0, 0.0) - NORMAL * NORMAL.x);
	BINORMAL = normalize(cross(TANGENT, NORMAL));
}

const float AT_ANGLE = 0.785;
const float AT_SCALE = 0.83;
const vec2 AT_OFFSET = vec2(0.37, 0.61);

vec2 rot2(vec2 p, float a) {
	float c = cos(a);
	float s = sin(a);
	return vec2(c * p.x - s * p.y, s * p.x + c * p.y);
}

void fragment() {
	vec2 xz = world_pos.xz;
	float n1 = value_noise(xz / 9.0);
	float n2 = value_noise(xz / 2.3 + 31.0);
	vec2 mp = meadow_patch(xz);
	float dry = mp.x;
	vec3 col = mix(grass_dark, grass_light, n1 * 0.7 + n2 * 0.3);
	col = mix(col, grass_dry, dry * 0.5);
	float rough = 0.95;
	if (ground_mode == 1) {
		vec2 uv_a = xz * uv_scale;
		vec2 uv_b = rot2(xz * uv_scale * AT_SCALE, AT_ANGLE) + AT_OFFSET;
		float w = antitile * smoothstep(0.3, 0.7, value_noise(xz / antitile_noise_scale + 53.0));
		vec3 a = texture(ground_albedo, uv_a).rgb;
		vec3 b = texture(ground_albedo, uv_b).rgb;
		vec3 tex = mix(a, b, w);
		vec3 mean = textureLod(ground_albedo, vec2(0.5), 12.0).rgb;
		tex = max(mean + (tex - mean) * contrast, vec3(0.0));
		vec3 lw = vec3(0.2126, 0.7152, 0.0722);
		vec3 recol = tint * dot(tex, lw) / max(dot(tint, lw), 1e-4);
		tex = mix(tex, recol, tint_strength) * brightness;
		float pmask = smoothstep(0.5, 0.6, value_noise(xz / 22.0 + 91.0));
		col = tex * mix(1.0, patch_dark, pmask);
		rough = ground_roughness;
		if (use_ground_orm) {
			rough = mix(texture(ground_orm, uv_a).g, texture(ground_orm, uv_b).g, w);
		}
		if (use_ground_normal) {
			vec3 na = texture(ground_normal, uv_a).rgb * 2.0 - 1.0;
			vec3 nb = texture(ground_normal, uv_b).rgb * 2.0 - 1.0;
			nb.xy = rot2(nb.xy, -AT_ANGLE);
			vec3 nm = normalize(mix(na, nb, w));
			NORMAL_MAP = nm * 0.5 + 0.5;
			NORMAL_MAP_DEPTH = normal_strength;
		}
	}
	float pd = length(xz - player_position.xz);
	col *= mix(under_grass_dark, 1.0, smoothstep(20.0, under_grass_end, pd));
	float far = smoothstep(far_blend_start, far_blend_end, pd);
	col = mix(col, mix(far_color, far_dry_color, dry * 0.6), far);
	col *= 1.0 + 0.15 * wind_gust(xz, wind_time);
	ALBEDO = col;
	ROUGHNESS = mix(rough, 0.8, far);
	SPECULAR = mix(0.2, 0.15, far);
}
