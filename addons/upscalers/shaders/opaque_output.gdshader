shader_type canvas_item;
// The upscalers leave alpha undefined (FSR writes 0); show the output fully opaque.
render_mode blend_disabled, unshaded;

void fragment() {
	COLOR = vec4(texture(TEXTURE, UV).rgb, 1.0);
}
