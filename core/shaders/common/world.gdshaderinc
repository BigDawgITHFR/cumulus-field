global uniform vec3 player_position;
global uniform float wind_time;

const float PLANET_RADIUS = 6371000.0;
const float TERRAIN_AMP = 1.2;
const vec2 WIND_DIR = vec2(0.8, 0.6);
const float GUST_SCALE = 70.0;
const float GUST_SPEED = 3.2;
// Rolling wave bands across the field (wavelength m), riding the same travelling frame as the gusts.
const float WAVE_LENGTH = 22.0;

float wm_hash2(int ix, int iz) {
	uint h = uint(ix) * 374761393u + uint(iz) * 668265263u;
	h = (h ^ (h >> 13u)) * 1274126177u;
	h = h ^ (h >> 16u);
	return float(h & 16777215u) / 16777216.0;
}

float value_noise(vec2 p) {
	ivec2 i = ivec2(floor(p));
	vec2 f = p - floor(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = wm_hash2(i.x, i.y);
	float b = wm_hash2(i.x + 1, i.y);
	float c = wm_hash2(i.x, i.y + 1);
	float d = wm_hash2(i.x + 1, i.y + 1);
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float terrain_height(vec2 xz) {
	float n = 0.7 * value_noise(xz / 180.0) + 0.3 * value_noise(xz / 45.0 + vec2(17.3, 9.1));
	return (n - 0.5) * 2.0 * TERRAIN_AMP;
}

float curvature_drop(float dist) {
	return dist * dist / (2.0 * PLANET_RADIUS);
}

float wind_gust(vec2 xz, float t) {
	vec2 q = xz - WIND_DIR * GUST_SPEED * t;
	vec2 p = q / GUST_SCALE;
	float g = 0.7 * value_noise(p) + 0.3 * value_noise(p * 2.1 + vec2(5.2, 1.7));
	// Soft crests travelling downwind, strongest inside gusts: the field visibly rolls in waves.
	float along = dot(q, WIND_DIR) / WAVE_LENGTH + 0.6 * value_noise(q / 31.0 + vec2(3.1, 8.4));
	float wave = 0.5 + 0.5 * sin(along * 6.2831853);
	float w = mix(g, wave * (0.35 + g), 0.45);
	return smoothstep(0.18, 0.85, w);
}

// Low-frequency meadow patches, green only: x = fresh/light-green share, y = lush/dark-green share
// (never both high).
vec2 meadow_patch(vec2 xz) {
	float n = 0.65 * value_noise(xz / 55.0 + vec2(7.0, 7.0)) + 0.35 * value_noise(xz / 19.0 + vec2(41.0, 13.0));
	return vec2(smoothstep(0.54, 0.72, n), 1.0 - smoothstep(0.3, 0.46, n));
}
