#[compute]
#version 450

layout(local_size_x = 4, local_size_y = 4, local_size_z = 4) in;
layout(rgba8, set = 0, binding = 0) uniform restrict writeonly image3D out_noise;
layout(push_constant, std430) uniform PC { int size; int mode; int seed; int pad; } pc;

vec3 hash33(vec3 p) {
	uvec3 q = uvec3(ivec3(p) + pc.seed * 131) * uvec3(1597334673u, 3812015801u, 2798796415u);
	q = (q.x ^ q.y ^ q.z) * uvec3(1597334673u, 3812015801u, 2798796415u);
	return vec3(q) * (1.0 / 4294967295.0);
}

// Squared-distance Worley: 1 at feature points with a flat, rounded top and sharp creases where
// cells meet -> dome-shaped billows (cauliflower) rather than cones. `sq` = false gives the
// classic linear-distance profile used inside Perlin-Worley.
float worley_cell(vec3 p, float freq, bool sq) {
	vec3 x = p * freq;
	vec3 i = floor(x);
	vec3 f = fract(x);
	float md = 1.0;
	for (int z = -1; z <= 1; z++)
	for (int y = -1; y <= 1; y++)
	for (int k = -1; k <= 1; k++) {
		vec3 o = vec3(k, y, z);
		vec3 pt = o + hash33(mod(i + o, freq)) - f;
		md = min(md, dot(pt, pt));
	}
	return 1.0 - clamp(sq ? md : sqrt(md), 0.0, 1.0);
}

float worley_fbm(vec3 p, float freq) {
	return worley_cell(p, freq, false) * 0.625 + worley_cell(p, freq * 2.0, false) * 0.25 + worley_cell(p, freq * 4.0, false) * 0.125;
}

float billow_fbm(vec3 p, float freq) {
	return worley_cell(p, freq, true) * 0.7 + worley_cell(p, freq * 2.0, true) * 0.3;
}

float gdot(vec3 i, vec3 o, vec3 f, float freq) {
	return dot(normalize(hash33(mod(i + o, freq)) * 2.0 - 1.0 + 1e-4), f - o);
}

float perlin(vec3 p, float freq) {
	vec3 x = p * freq;
	vec3 i = floor(x);
	vec3 f = fract(x);
	vec3 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
	float a = mix(gdot(i, vec3(0, 0, 0), f, freq), gdot(i, vec3(1, 0, 0), f, freq), u.x);
	float b = mix(gdot(i, vec3(0, 1, 0), f, freq), gdot(i, vec3(1, 1, 0), f, freq), u.x);
	float c = mix(gdot(i, vec3(0, 0, 1), f, freq), gdot(i, vec3(1, 0, 1), f, freq), u.x);
	float d = mix(gdot(i, vec3(0, 1, 1), f, freq), gdot(i, vec3(1, 1, 1), f, freq), u.x);
	return mix(mix(a, b, u.y), mix(c, d, u.y), u.z) * 0.5 + 0.5;
}

float perlin_fbm(vec3 p, float freq) {
	float s = 0.0, a = 0.5, tot = 0.0;
	for (int k = 0; k < 4; k++) { s += a * perlin(p, freq); tot += a; freq *= 2.0; a *= 0.5; }
	return s / tot;
}

void main() {
	ivec3 id = ivec3(gl_GlobalInvocationID);
	if (any(greaterThanEqual(id, ivec3(pc.size)))) return;
	vec3 p = (vec3(id) + 0.5) / float(pc.size);
	vec4 o;
	if (pc.mode == 0) {
		float pf = perlin_fbm(p, 4.0);
		float w = worley_fbm(p, 4.0);
		float pw = clamp((pf - (w - 1.0)) / (2.0 - w), 0.0, 1.0); // remap(pf, w-1, 1, 0, 1)
		o = vec4(pw, billow_fbm(p, 6.0), billow_fbm(p, 12.0), 1.0);
	} else {
		o = vec4(billow_fbm(p, 4.0), billow_fbm(p, 8.0), billow_fbm(p, 16.0), 1.0);
	}
	imageStore(out_noise, id, o);
}
