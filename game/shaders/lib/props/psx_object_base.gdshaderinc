// Shared PSX stage object surface (opaque / alpha / fog / no-fog wrappers).
// Depends on: lib/math/hash_noise.gdshaderinc, lib/math/coordinates.gdshaderinc,
//             lib/atmosphere/global_env_uniforms.gdshaderinc, lib/retro/psx_projection.gdshaderinc

uniform sampler2D texture_nearest : source_color, hint_default_white, filter_nearest_mipmap, repeat_enable;
uniform sampler2D texture_nearest_clamped : source_color, hint_default_white, filter_nearest_mipmap, repeat_disable;
uniform bool repeat_texture = true;
uniform bool use_texture = false;
uniform vec4 tint : source_color = vec4(1.0);
uniform bool billboard_y = false;
uniform bool use_vertex_color = false;
uniform bool vertex_color_srgb = false;
uniform vec2 uv_scale = vec2(1.0);
uniform vec2 uv_offset = vec2(0.0);
uniform float alpha_cutoff = 0.0;
uniform float roughness_value = 1.0;
uniform float metallic_value = 0.0;
uniform float specular_value = 0.0;
uniform bool unshaded_surface = false;
uniform vec3 emission_tint : source_color = vec3(0.0);
uniform float emission_strength = 0.0;
uniform vec3 backlight_tint : source_color = vec3(0.0);
uniform float world_tint_strength : hint_range(0.0, 1.0) = 0.0;
uniform vec2 world_tint_seed = vec2(0.0, 0.0);
uniform vec3 world_tint_golden : source_color = vec3(1.06, 1.01, 0.90);
uniform vec3 world_tint_olive : source_color = vec3(0.84, 0.92, 0.78);
uniform vec3 world_tint_scorched : source_color = vec3(0.95, 0.84, 0.76);
uniform float world_tint_rain_darken : hint_range(0.0, 0.45) = 0.16;
uniform float world_tint_rain_saturate : hint_range(0.0, 0.45) = 0.14;
uniform bool use_precomputed_world_tint = false;

varying vec3 v_world_tint;
#ifdef PSX_OBJECT_STYLIZED_ICHU
varying float v_ichu_patch;
varying flat float v_ichu_palette_row;
#endif

void vertex() {
#ifdef PSX_OBJECT_STYLIZED_ICHU
	VERTEX.y -= mesh_base_y;
#endif
	bool skip_vertex = false;
#ifdef PSX_OBJECT_VEGETATION_RANGE
	v_vegetation_visible = vegetation_instance_visible(MODEL_MATRIX[3].xz);
	if (v_vegetation_visible < 0.5) {
		skip_vertex = true;
		v_world_tint = vec3(1.0);
		v_vegetation_world_xz = MODEL_MATRIX[3].xz;
#ifdef PSX_OBJECT_STYLIZED_ICHU
		v_ichu_patch = 0.5;
		v_ichu_palette_row = palette_row;
#endif
		POSITION = vec4(2.0, 2.0, 2.0, 1.0);
	}
#endif
	if (!skip_vertex) {
		v_world_tint = vec3(1.0);
		if (world_tint_strength > 0.001) {
			if (use_precomputed_world_tint) {
				v_world_tint = INSTANCE_CUSTOM.rgb;
			} else {
				const mat2 ROT1 = mat2(vec2(0.80, -0.60), vec2(0.60, 0.80));
				const mat2 ROT2 = mat2(vec2(0.5403, -0.8415), vec2(0.8415, 0.5403));
				vec2 pos = MODEL_MATRIX[3].xz + world_tint_seed;
				vec2 warp = vec2(
					simplex_noise2(pos * 0.0095 + vec2(17.3, 41.9)) - 0.5,
					simplex_noise2(ROT1 * pos * 0.0095 + vec2(63.1, 12.7)) - 0.5
				) * 44.0;
				vec2 pw = pos + warp;
				float macro_n = simplex_noise2(pw * 0.0072) * 0.62 + simplex_noise2(ROT1 * pw * 0.0155 + vec2(29.4, 11.2)) * 0.38;
				float meso_n = simplex_noise2(ROT2 * pw * 0.026 + vec2(91.7, 37.3)) * 0.60 + simplex_noise2(ROT1 * pw * 0.058 + vec2(14.8, 57.6)) * 0.40;
				float tuft_n = simplex_noise2(pos * 0.42 + vec2(5.1, 83.2));
				vec3 patch_tint = mix(world_tint_golden, world_tint_olive, smoothstep(0.30, 0.82, macro_n) * 0.72);
				patch_tint = mix(patch_tint, world_tint_scorched, smoothstep(0.32, 0.84, meso_n) * 0.55);
				patch_tint *= mix(0.88, 1.10, tuft_n);
				v_world_tint = mix(vec3(1.0), patch_tint, world_tint_strength);
			}
		}
		if (billboard_y) {
			MODELVIEW_MATRIX = upright_billboard_y(MODEL_MATRIX, VIEW_MATRIX, MAIN_CAM_INV_VIEW_MATRIX[0].xyz);
			MODELVIEW_NORMAL_MATRIX = transpose(inverse(mat3(MODELVIEW_MATRIX)));
		}
		vec4 view_position = MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
#ifdef PSX_OBJECT_VEGETATION_RANGE
		v_vegetation_world_xz = (INV_VIEW_MATRIX * view_position).xz;
#endif
#ifdef PSX_OBJECT_STYLIZED_ICHU
		v_ichu_patch = simplex_noise2(v_vegetation_world_xz / 20.0);
		v_ichu_palette_row = use_instance_palette_row ? INSTANCE_CUSTOM.a : palette_row;
#endif
		vec4 clip = PROJECTION_MATRIX * view_position;
		vec4 psx_pack = psx_affine_pack(clip, UV, 0.25, 1.25);
		v_psx_uv_over_w = psx_pack.xy;
		v_psx_w = psx_pack.z;
		v_psx_affine_weight = psx_pack.w;
		POSITION = psx_snap_clip_range(clip, 0.25, 1.25);
	}
}

void fragment() {
#ifdef PSX_OBJECT_VEGETATION_RANGE
	if (vegetation_outside_range()) {
		discard;
	}
#endif
#ifdef PSX_OBJECT_STYLIZED_ICHU
	float tone = clamp((1.0 - UV.y) * 0.72 + v_ichu_patch * 0.28, 0.0, 1.0);
	vec4 color = tint * texture(ichu_palette, vec2(tone, v_ichu_palette_row));
	if (!FRONT_FACING) {
		NORMAL = -NORMAL;
	}
#else
	vec4 color = tint;
	if (use_texture) {
		vec2 tex_uv = psx_resolve_uv(UV) * uv_scale + uv_offset;
		color *= repeat_texture ? texture(texture_nearest, tex_uv) : texture(texture_nearest_clamped, tex_uv);
	}
	if (use_vertex_color) {
		color *= vec4(vertex_color_srgb ? pow(COLOR.rgb, vec3(2.2)) : COLOR.rgb, COLOR.a);
	}
#ifdef PSX_OBJECT_ALPHA_SCISSOR
	if (color.a < alpha_cutoff) {
		discard;
	}
	if (billboard_y) {
		// Subtle root contact darkening grounds upright billboards into sloped soil.
		color.rgb *= mix(1.0, 0.74, smoothstep(0.76, 1.0, UV.y));
	}
#endif
#endif
	if (world_tint_strength > 0.001) {
		color.rgb *= v_world_tint;
		float rain = clamp(rally_rain_intensity, 0.0, 1.0);
		if (rain > 0.001) {
			float rl = luma_rec709(color.rgb);
			color.rgb = mix(vec3(rl), color.rgb, 1.0 + rain * world_tint_rain_saturate) * (1.0 - rain * world_tint_rain_darken);
		}
	}
	ALBEDO = unshaded_surface ? vec3(0.0) : color.rgb;
	EMISSION = emission_tint * emission_strength + (unshaded_surface ? color.rgb : vec3(0.0));
	ROUGHNESS = roughness_value;
	METALLIC = metallic_value;
	SPECULAR = specular_value;
	BACKLIGHT = backlight_tint;
#ifdef PSX_OBJECT_BLEND_ALPHA
	ALPHA = color.a;
#endif
}
