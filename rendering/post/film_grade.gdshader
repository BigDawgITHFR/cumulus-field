shader_type canvas_item;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform vec3 lift = vec3(0.05, 0.045, 0.035);
uniform float fade = 0.07;
uniform vec3 warmth = vec3(1.03, 1.0, 0.93);
uniform float saturation = 0.9;
uniform float grain = 0.05;
uniform float vignette = 0.35;
uniform float aberration = 0.6;
uniform float halation = 0.2;

void fragment() {
	vec2 uv = SCREEN_UV;
	vec2 c = uv - 0.5;
	float r2 = dot(c, c);
	vec2 off = c * r2 * aberration * 0.01;
	vec3 col;
	col.r = textureLod(screen_tex, uv + off, 0.0).r;
	col.g = textureLod(screen_tex, uv, 0.0).g;
	col.b = textureLod(screen_tex, uv - off, 0.0).b;
	vec3 blur = textureLod(screen_tex, uv, 4.0).rgb;
	// Threshold on luminance so the blue sky does not bloom; only bright cloud edges glow warm.
	float bl = dot(blur, vec3(0.299, 0.587, 0.114));
	col += max(bl - 0.65, 0.0) * vec3(1.0, 0.45, 0.25) * halation;
	col *= warmth;
	float l = dot(col, vec3(0.299, 0.587, 0.114));
	col = mix(vec3(l), col, saturation);
	col = col * (1.0 - fade) + lift;
	col *= 1.0 - vignette * smoothstep(0.15, 0.5, r2);
	float n = fract(sin(dot(FRAGCOORD.xy + fract(TIME * 13.0) * 100.0, vec2(12.9898, 78.233))) * 43758.5453) - 0.5;
	col += n * grain * (1.0 - l * 0.5);
	COLOR = vec4(col, 1.0);
}
