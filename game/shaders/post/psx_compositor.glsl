#version 450

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0) uniform sampler2D color_tex;
layout(set = 0, binding = 1) uniform sampler2D depth_tex;
layout(rgba16f, set = 0, binding = 2) writeonly uniform image2D out_image;

layout(push_constant, std430) uniform Params {
	vec2 raster_size;
	float fog_begin;
	float fog_end;
	vec4 fog_color_and_max; // rgb: linear fog color, a: max fog factor
	vec4 proj_params;       // x: near, y: far, z: 1/|proj[0][0]|, w: 1/|proj[1][1]|
	vec4 psx_params;        // x: sky_affect, y: fog_bands, z: dither_strength, w: color_bits
    vec4 world_up_view;
} params;

// Authentic PlayStation 1 4x4 ordered dithering matrix.
const float PS1_DITHER_4X4[16] = float[16](
	-4.0,  0.0, -3.0,  1.0,
	 2.0, -2.0,  3.0, -1.0,
	-3.0,  1.0, -4.0,  0.0,
	 3.0, -1.0,  2.0, -2.0
);

void main() {
	ivec2 uv = ivec2(gl_GlobalInvocationID.xy);
	ivec2 size = ivec2(params.raster_size);
	if (uv.x >= size.x || uv.y >= size.y) {
		return;
	}

	vec4 color = texelFetch(color_tex, uv, 0);
	float depth = texelFetch(depth_tex, uv, 0).r;

	// 1. Unified Depth Fog (Reverse-Z: 0.0 = sky/far, 1.0 = near).
	float fog_f = 0.0;
	// Only the Reverse-Z clear value is sky. Distant ridges still have positive depth.
	if (depth == 0.0) {
		fog_f = clamp(params.psx_params.x, 0.0, 1.0);
	} else {
		float z_near = params.proj_params.x;
		float z_far = params.proj_params.y;
		float linear_z = (z_near * z_far) / max(z_near + depth * (z_far - z_near), 0.00001);

		vec2 ndc = ((vec2(uv) + 0.5) / params.raster_size) * 2.0 - 1.0;
		vec3 view_pos = vec3(
			ndc.x * linear_z * params.proj_params.z,
			-ndc.y * linear_z * params.proj_params.w,
			-linear_z
		);
		// Double the world-vertical distance, independent of camera pitch and roll.
		float height = dot(view_pos, params.world_up_view.xyz);
		float dist = sqrt(dot(view_pos, view_pos) + 3.0 * height * height);

		float span = max(params.fog_end - params.fog_begin, 0.001);
		fog_f = clamp((dist - params.fog_begin) / span, 0.0, 1.0);
		fog_f = mix(fog_f, smoothstep(0.0, 1.0, fog_f), 0.5);
		if (params.psx_params.y > 1.0) {
			fog_f = floor(fog_f * params.psx_params.y + 0.5) / params.psx_params.y;
		}
		fog_f *= clamp(params.fog_color_and_max.a, 0.0, 1.0);
	}
	color.rgb = mix(color.rgb, params.fog_color_and_max.rgb, fog_f);

	// 2. PS1 4x4 ordered dithering and configurable color quantization.
	int bits = clamp(int(round(params.psx_params.w)), 2, 8);
	int shift = 8 - bits;
	float dither_strength = params.psx_params.z;

	vec3 srgb = pow(clamp(color.rgb, vec3(0.0), vec3(1.0)), vec3(1.0 / 2.2)) * 255.0;
	if (shift > 0 && dither_strength > 0.0) {
		float pattern = PS1_DITHER_4X4[(uv.y & 3) * 4 + (uv.x & 3)];
		float scale = dither_strength * float(1 << shift) / 8.0;
		srgb += vec3(pattern * scale);
	}

	ivec3 q = ivec3(clamp(srgb, vec3(0.0), vec3(255.0))) >> shift;
	vec3 out_srgb;
	if (bits >= 4) {
		ivec3 rep = (q << shift) | (q >> (bits - shift));
		out_srgb = vec3(rep) / 255.0;
	} else {
		float max_lvl = float((1 << bits) - 1);
		out_srgb = vec3(q) / max_lvl;
	}

	color.rgb = pow(clamp(out_srgb, vec3(0.0), vec3(1.0)), vec3(2.2));
	imageStore(out_image, uv, color);
}
