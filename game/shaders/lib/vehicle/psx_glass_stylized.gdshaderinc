// Standardized PSX stylized automotive glass module.
// Pattern:
// - Windshield / rear glass: deep dark cabin center with slim, crisp low-res stepped reflection
//   bands curving along the left and right pillar flanks.
// - Side windows: crisp horizontal low-res stepped bands fading from a muted upper sky reflection
//   down into the dark cabin beltline.
// - Uniform muted dark slate-blue tint, low-res 3D texel snapping (authentic PS1 stair-stepping
//   without noisy polka-dot dithering), and RGB555 quantization.
//
// Depends on: global_env_uniforms, dither_quantize_fn, psx_projection

group_uniforms psx_glass;
uniform bool use_glass_reflection = false;
uniform bool glass_full_surface = false;
uniform sampler2D glass_reflection_mask : filter_nearest, repeat_disable, hint_default_black;
uniform vec2 glass_window_y_range = vec2(0.86, 1.26);
uniform float glass_cabin_half_width = 0.60;
uniform vec3 glass_base_dark : source_color = vec3(0.012, 0.022, 0.036);
uniform vec3 glass_mid_tint : source_color = vec3(0.052, 0.105, 0.165);
uniform vec3 glass_sky_color : source_color = vec3(0.155, 0.275, 0.395);
uniform vec3 glass_glint_color : source_color = vec3(0.310, 0.470, 0.610);
uniform vec3 glass_gasket_color : source_color = vec3(0.014, 0.017, 0.022);
uniform float glass_flank_width : hint_range(0.15, 0.80) = 0.44;
uniform float glass_side_band_height : hint_range(0.20, 0.90) = 0.66;
uniform float glass_texel_density : hint_range(16.0, 96.0) = 34.0;
uniform float glass_step_count : hint_range(3.0, 8.0) = 6.0;
uniform float glass_dither_strength : hint_range(0.0, 1.0) = 0.08;
uniform float glass_tint_override : hint_range(0.0, 1.0) = 0.94;
group_uniforms;

varying vec3 v_glass_local_pos;
varying vec3 v_glass_local_normal;

// Compute scene light multiplier from global sun/ambient uniforms with safe menu/showroom fallback.
float psx_glass_scene_light_scale() {
	vec3 env_sum = rally_sun_color + rally_ambient_color;
	float env_luma = dot(env_sum, vec3(0.299, 0.587, 0.114));
	if (env_luma < 0.02) {
		return 0.96;
	}
	return clamp(0.56 + env_luma * 0.44, 0.50, 1.12);
}

// Evaluate standardized PSX stylized glass color in linear space.
// Returns vec4(rgb_linear, glass_coverage), where glass_coverage is 1.0 on glass interior,
// intermediate on rubber gasket border, and 0.0 outside glass.
vec4 psx_eval_stylized_glass(
	vec2 tex_uv,
	vec3 view_normal,
	vec3 view_dir,
	mat4 inv_view_mat,
	vec2 frag_xy,
	vec2 viewport_size,
	float body_paint_cov,
	vec3 orig_albedo
) {
	float raw_mask = 0.0;

	if (glass_full_surface) {
		raw_mask = 1.0;
	} else {
		vec2 gm = texture(glass_reflection_mask, tex_uv).rg * (1.0 - body_paint_cov);
		raw_mask = max(gm.x, gm.y);
		if (raw_mask <= 0.02) {
			return vec4(0.0);
		}
	}

	// Preserve dark rubber gasket rim around the glass perimeter.
	float glass_interior = glass_full_surface ? 1.0 : smoothstep(0.14, 0.34, raw_mask);
	float gasket_rim = glass_full_surface ? 0.0 : (smoothstep(0.03, 0.14, raw_mask) * (1.0 - glass_interior));

	// Snap local position to a low-res PS1 virtual texel grid for crisp stair-stepped bands.
	float grid = max(glass_texel_density, 16.0);
	vec3 q_pos = floor(v_glass_local_pos * grid + 0.5) / grid;
	vec3 n_local = normalize(v_glass_local_normal);
	vec3 n_view = normalize(view_normal);
	vec3 v_dir = normalize(view_dir);
	vec3 r_world = normalize((inv_view_mat * vec4(reflect(-v_dir, n_view), 0.0)).xyz);

	float ndv = clamp(dot(n_view, v_dir), 0.0, 1.0);
	float grazing = pow(1.0 - ndv, 1.8);

	// Normalized height inside the cabin window span [0 = beltline, 1 = roof rail].
	float y_span = max(glass_window_y_range.y - glass_window_y_range.x, 0.15);
	float win_h = clamp((q_pos.y - glass_window_y_range.x) / y_span, 0.0, 1.0);

	bool side_facing = abs(n_local.x) > 0.48;
	float tone = 0.0;

	if (side_facing) {
		// Side windows: clean horizontal stepped bands from upper sky reflection down to dark cabin.
		// Subtle sky-view shift keeps reflections responsive without breaking the horizontal banding.
		float h_shift = clamp(win_h + r_world.y * 0.12 + grazing * 0.06, 0.0, 1.0);
		// Slimmer upper reflection band (starts rising higher up so lower glass stays deep dark).
		float band_start = clamp(1.0 - glass_side_band_height, 0.10, 0.80);
		float upper_grad = smoothstep(band_start, 0.94, h_shift);
		// Subtle dark seal shadow right at the top roof drip rail.
		float top_seal_fade = 1.0 - smoothstep(0.94, 1.02, win_h) * 0.22;
		tone = pow(upper_grad, 1.15) * top_seal_fade * 0.92;
	} else {
		// Windshield & rear glass: deep dark cabin center with slimmer stepped bands along left/right flanks.
		float half_w = max(glass_cabin_half_width, 0.35);
		float x_norm = clamp(abs(q_pos.x) / half_w, 0.0, 1.0);
		// Curve-aware flank factor works on both flat (Lada/F100) and wrap-around (Stratos/911) glass.
		float flank_geo = max(x_norm, smoothstep(0.10, 0.52, abs(n_local.x)));
		// Slight horizontal reflection sway as the car/camera rotates.
		float flank_shift = clamp(flank_geo + r_world.x * sign(q_pos.x) * 0.08 + grazing * 0.10, 0.0, 1.0);
		float flank_start = clamp(1.0 - glass_flank_width, 0.25, 0.85);
		float flank_band = smoothstep(flank_start, 0.98, flank_shift);
		// Keep bands slightly thinner and concentrated near the A/C pillars with a moody dark center.
		float vertical_lift = 0.78 + 0.22 * win_h;
		// Very subtle top-edge sky catch along the upper windshield header.
		float header_catch = smoothstep(0.84, 1.0, win_h) * 0.18;
		tone = clamp(pow(flank_band, 1.35) * vertical_lift + header_catch, 0.0, 1.0);
	}

	// Crisp stepped PS1 tonal bands (no harsh screen-space polka dots).
	float steps = max(glass_step_count - 1.0, 2.0);
	float q_tone = floor(clamp(tone, 0.0, 1.0) * steps + 0.5) / steps;

	// Map stepped bands through uniform muted dark slate-blue palette.
	vec3 glass_col;
	if (q_tone < 0.34) {
		glass_col = mix(glass_base_dark, glass_mid_tint, q_tone / 0.34);
	} else if (q_tone < 0.68) {
		glass_col = mix(glass_mid_tint, glass_sky_color, (q_tone - 0.34) / 0.34);
	} else {
		glass_col = mix(glass_sky_color, glass_glint_color, (q_tone - 0.68) / 0.32);
	}

	// Preserve a tiny fraction of underlying detail while enforcing uniform slate-blue tint.
	glass_col = mix(orig_albedo, glass_col, glass_tint_override);

	// Authentic PS1 RGB555 color quantization with ultra-subtle dither.
	vec2 psx_xy = frag_xy * max(psx_snap_resolution, vec2(160.0, 120.0)) / max(viewport_size, vec2(1.0));
	float d_pat = psx_dither_4x4_sample(psx_xy, 1.0);
	glass_col = psx_quantize_rgb_bits_pattern(glass_col, d_pat, 5, glass_dither_strength);

	// Modulate gently by scene daylight/ambient.
	glass_col *= psx_glass_scene_light_scale();

	// Composite crisp dark rubber gasket rim around the glass perimeter.
	vec3 final_col = mix(glass_gasket_color, glass_col, glass_interior);
	float coverage = clamp(glass_interior + gasket_rim, 0.0, 1.0);
	return vec4(final_col, coverage);
}
