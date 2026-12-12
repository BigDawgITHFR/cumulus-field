#[compute]
#version 450
// Copies Godot's depth (reverse-Z) and velocity of the frame being rendered into the bridge's
// persistent R32F / RG16F textures that the upscaler reads after the frame has been submitted.
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0) uniform sampler2D src_depth;
layout(set = 0, binding = 1) uniform sampler2D src_velocity;
layout(r32f, set = 0, binding = 2) uniform restrict writeonly image2D dst_depth;
layout(rg16f, set = 0, binding = 3) uniform restrict writeonly image2D dst_velocity;

layout(push_constant, std430) uniform Params {
	ivec2 size;
	ivec2 pad;
} params;

void main() {
	ivec2 p = ivec2(gl_GlobalInvocationID.xy);
	if (any(greaterThanEqual(p, params.size))) {
		return;
	}
	imageStore(dst_depth, p, vec4(texelFetch(src_depth, p, 0).r, 0.0, 0.0, 0.0));
	imageStore(dst_velocity, p, vec4(texelFetch(src_velocity, p, 0).rg, 0.0, 0.0));
}
