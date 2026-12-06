// Near-range painted vegetation stamp layer over grass terrain surfaces.
// Strictly scoped to sparse, asymmetric ichu clusters hugging placed rocks.
// Depends on: lib/math/hash_noise.gdshaderinc, lib/math/coordinates.gdshaderinc,
//             lib/atmosphere/global_env_uniforms.gdshaderinc, lib/surface/andean_ichu_variation.gdshaderinc

group_uniforms near_painted_tufts;
uniform sampler2D painted_tuft_atlas : filter_nearest_mipmap, repeat_disable;
uniform bool painted_tufts_enabled = false;
uniform sampler2D rock_proximity_mask : filter_linear, repeat_disable;
uniform vec4 rock_proximity_bounds = vec4(0.0, 0.0, 1.0, 1.0);
uniform bool rock_proximity_mask_enabled = false;
uniform float painted_tuft_strength : hint_range(0.0, 1.0) = 0.82;
uniform float painted_tuft_density : hint_range(0.0, 1.0) = 0.42;
uniform float painted_tuft_cell_m = 1.15;
uniform float painted_tuft_shadow_strength : hint_range(0.0, 0.5) = 0.26;
uniform float painted_tuft_brightness : hint_range(0.5, 1.8) = 1.02;
uniform float painted_tuft_saturation : hint_range(0.5, 1.8) = 1.08;
uniform float painted_tuft_ground_harmony : hint_range(0.0, 1.0) = 0.52;
uniform float painted_tuft_tip_lift : hint_range(0.8, 1.6) = 1.24;
uniform vec2 painted_tuft_fade_m = vec2(42.0, 88.0);
// Golden and warm beige dry-straw tones around rocks (sRGB -> linear).
uniform vec3 painted_tuft_gold_deep : source_color = vec3(0.74, 0.58, 0.30);
uniform vec3 painted_tuft_gold_mid : source_color = vec3(0.84, 0.71, 0.42);
uniform vec3 painted_tuft_beige_light : source_color = vec3(0.88, 0.81, 0.62);
uniform vec3 painted_tuft_beige_warm : source_color = vec3(0.79, 0.71, 0.51);
group_uniforms;

// Samples one jittered, rotated, anisotropically scaled tuft from the 2x2 stamp atlas.
// Outputs per-tuft random seed in tuft_seed so every tuft gets its own ichu tone.
vec4 _sample_painted_tuft_cell(
	vec2 world_xz,
	float cell_m,
	float seed_off,
	float density_thresh,
	out float tuft_seed
) {
	tuft_seed = 0.0;
	vec2 g = world_xz / cell_m;
	vec2 cell = floor(g);
	vec2 f = fract(g);
	vec2 h = hash22(cell + vec2(seed_off, seed_off * 1.37));
	if (h.x > density_thresh) {
		return vec4(0.0);
	}
	vec2 h2 = hash22(cell * 1.73 + vec2(37.1, 19.4) + seed_off);
	vec2 h3 = hash22(cell * 2.41 + vec2(91.3, 13.7) + seed_off);
	vec2 center = vec2(0.24) + vec2(h.y, h3.x) * 0.52;
	float scale = mix(0.40, 0.98, h2.x * h2.x * 0.45 + h2.x * 0.55);
	float aspect = mix(0.78, 1.26, h3.y);
	vec2 local = (f - center) / scale;
	if (abs(local.x) > 0.65 || abs(local.y) > 0.65) {
		return vec4(0.0);
	}
	float ang = h2.y * 6.2831853;
	vec2 rot_local = rotate2d(local, cos(ang), sin(ang));
	rot_local.x *= aspect;
	rot_local.y /= aspect;
	vec2 rot_uv = rot_local + vec2(0.5);
	if (rot_uv.x <= 0.02 || rot_uv.x >= 0.98 || rot_uv.y <= 0.02 || rot_uv.y >= 0.98) {
		return vec4(0.0);
	}
	float tile_idx = floor(fract((h.x + h2.y) * 11.7) * 4.0);
	vec2 tile_origin = vec2(mod(tile_idx, 2.0), floor(tile_idx * 0.5));
	vec2 atlas_uv = (tile_origin + rot_uv) * 0.5;
	tuft_seed = fract(h2.x * 5.31 + h3.y * 13.17);
	return texture(painted_tuft_atlas, atlas_uv);
}

vec3 apply_near_painted_tufts(
	vec3 base_albedo,
	vec3 p_tex,
	vec3 n,
	float grass_mask,
	float cam_dist_m,
	vec4 gis_bounds,
	vec3 gis_weights
) {
	if (!painted_tufts_enabled || !rock_proximity_mask_enabled || grass_mask <= 0.01) {
		return base_albedo;
	}
	float dist_fade = 1.0 - smoothstep(painted_tuft_fade_m.x, painted_tuft_fade_m.y, cam_dist_m);
	if (dist_fade <= 0.001) {
		return base_albedo;
	}

	vec2 pos = p_tex.xz + ichu_color_seed;
	// Domain-warp the rock mask lookup so tufts form asymmetric, jagged tongues around rocks.
	vec2 rock_warp = vec2(
		simplex_noise2(pos * 0.24 + vec2(7.3, 31.9)) - 0.5,
		simplex_noise2(pos * 0.24 + vec2(53.1, 14.6)) - 0.5
	) * 1.85;
	vec2 rock_uv = (p_tex.xz + rock_warp - rock_proximity_bounds.xy) / max(rock_proximity_bounds.zw, vec2(1.0));
	if (rock_uv.x <= 0.0 || rock_uv.x >= 1.0 || rock_uv.y <= 0.0 || rock_uv.y >= 1.0) {
		return base_albedo;
	}
	float rock_prox = texture(rock_proximity_mask, rock_uv).r;
	if (rock_prox <= 0.08) {
		return base_albedo;
	}

	float slope_mask = smoothstep(0.68, 0.88, n.y);
	float rock_zone = smoothstep(0.08, 0.52, rock_prox);
	float area_mask = grass_mask * dist_fade * slope_mask * rock_zone;
	if (area_mask <= 0.001) {
		return base_albedo;
	}

	// Asymmetric patch breakup so only sparse pockets of tufts grow on one side/crevices of each rock.
	const mat2 ROT_B = mat2(vec2(0.7547, -0.6561), vec2(0.6561, 0.7547)); // ~41 deg
	float asym_n = simplex_noise2(pos * 0.32 + vec2(19.3, 71.7)) * 0.62
		+ simplex_noise2(ROT_B * pos * 0.78 + vec2(43.1, 11.4)) * 0.38;
	float asym_mask = smoothstep(0.38, 0.78, asym_n);
	float local_density = clamp(painted_tuft_density * rock_zone * (0.20 + 0.95 * asym_mask), 0.0, 0.72);
	if (local_density <= 0.02) {
		return base_albedo;
	}

	// Domain warp bends the cell grid into organic curves so no rows/columns appear.
	vec2 warp = vec2(
		simplex_noise2(pos * 0.19 + vec2(3.1, 17.4)) - 0.5,
		simplex_noise2(pos * 0.19 + vec2(41.7, 9.2)) - 0.5
	) * 1.15;
	vec2 wpos = pos + warp;

	// Sparse primary tufts + subtle smaller satellite tufts near the rock base.
	float seed1 = 0.0;
	float seed2 = 0.0;
	vec4 s1 = _sample_painted_tuft_cell(wpos, painted_tuft_cell_m, 0.0, local_density, seed1);
	vec2 wpos2 = ROT_B * (pos - warp * 0.60) + vec2(19.7, 43.1);
	vec4 s2 = _sample_painted_tuft_cell(wpos2, painted_tuft_cell_m * 0.58, 53.7, local_density * 0.55, seed2);

	bool use_s1 = s1.a >= s2.a;
	vec4 stamp = use_s1 ? s1 : s2;
	float tuft_seed = use_s1 ? seed1 : seed2;
	float raw_cov = max(s1.a, s2.a * 0.90);
	float cov = smoothstep(0.16, 0.58, raw_cov);

	// Directional contact shadow offset opposite the sun on the primary layer.
	vec2 sun_xz = rally_sun_dir.xz;
	float sun_len = length(sun_xz);
	vec2 shadow_dir = sun_len > 0.05 ? (-sun_xz / sun_len) : vec2(0.7071, 0.7071);
	float dummy_seed = 0.0;
	float shadow_a = _sample_painted_tuft_cell(wpos + shadow_dir * 0.12, painted_tuft_cell_m, 0.0, local_density, dummy_seed).a;
	float shadow = smoothstep(0.12, 0.56, shadow_a) * (1.0 - cov) * painted_tuft_shadow_strength * area_mask;

	vec3 shaded = base_albedo * (1.0 - shadow);
	if (cov <= 0.005) {
		return shaded;
	}

	// Pick a golden or warm beige target hue, then lock its luminance and harmonize with base_albedo.
	float pick = fract(tuft_seed + stamp.b * 0.15);
	vec3 tuft_target;
	if (pick < 0.38) {
		tuft_target = painted_tuft_gold_mid;
	} else if (pick < 0.68) {
		tuft_target = painted_tuft_beige_warm;
	} else if (pick < 0.88) {
		tuft_target = painted_tuft_beige_light;
	} else {
		tuft_target = painted_tuft_gold_deep;
	}

	float base_lum = max(luma_rec709(base_albedo), 0.04);
	float target_lum = max(luma_rec709(tuft_target), 0.04);
	vec3 target_matched = tuft_target * (base_lum / target_lum);
	vec3 ground_warm = base_albedo * vec3(1.07, 1.02, 0.89);
	vec3 body_col = mix(target_matched, ground_warm, painted_tuft_ground_harmony);

	// Grounded root core + sunlit golden-beige tips harmonious with the underlying grass texture.
	float tip_hi = smoothstep(0.24, 0.90, stamp.r);
	float root_ao = smoothstep(0.18, 0.86, stamp.g);
	vec3 root_col = mix(base_albedo, body_col, 0.35) * 0.56;
	vec3 beige_tip_matched = painted_tuft_beige_light * (base_lum / max(luma_rec709(painted_tuft_beige_light), 0.04));
	vec3 tip_col = mix(body_col, beige_tip_matched, 0.38) * painted_tuft_tip_lift;
	vec3 tuft_col = mix(root_col, tip_col, tip_hi);
	tuft_col *= mix(1.0, 0.68, root_ao);
	tuft_col *= mix(0.92, 1.10, fract(tuft_seed * 7.13)) * painted_tuft_brightness;
	float lum = luma_rec709(tuft_col);
	tuft_col = mix(vec3(lum), tuft_col, painted_tuft_saturation);

	float rain = clamp(rally_rain_intensity, 0.0, 1.0);
	if (rain > 0.001) {
		float rl = luma_rec709(tuft_col);
		tuft_col = mix(vec3(rl), tuft_col, 1.0 + rain * ichu_rain_saturate) * (1.0 - rain * ichu_rain_darken);
	}

	return mix(shaded, clamp(tuft_col, vec3(0.0), vec3(1.0)), cov * painted_tuft_strength * area_mask);
}
