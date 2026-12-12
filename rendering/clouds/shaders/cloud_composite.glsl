#[compute]
#version 450

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
layout(rgba16f, set = 0, binding = 0) uniform image2D color_image;
layout(set = 0, binding = 1) uniform sampler2D depth_tex;
layout(set = 0, binding = 2) uniform sampler2D cloud_tex;
layout(push_constant, std430) uniform PC { vec2 size; float sky_depth; float pad; } pc;

void main() {
	ivec2 px = ivec2(gl_GlobalInvocationID.xy);
	if (px.x >= int(pc.size.x) || px.y >= int(pc.size.y)) return;
	float depth = texelFetch(depth_tex, px, 0).r;
	if (abs(depth - pc.sky_depth) > 1e-6) return;
	vec4 c = textureLod(cloud_tex, (vec2(px) + 0.5) / pc.size, 0.0);
	vec4 scene = imageLoad(color_image, px);
	imageStore(color_image, px, vec4(scene.rgb * c.a + c.rgb, scene.a));
}
