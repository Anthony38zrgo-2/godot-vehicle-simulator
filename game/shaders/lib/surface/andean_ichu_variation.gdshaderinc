// Procedural Andean puna (ichu) chromatic variation layered over base ichu textures.
// Depends on: lib/math/hash_noise.gdshaderinc, lib/atmosphere/global_env_uniforms.gdshaderinc

group_uniforms andean_ichu_variation;
uniform float ichu_variation_strength : hint_range(0.0, 1.0) = 0.78;
uniform float ichu_base_chroma_preserve : hint_range(0.0, 1.0) = 0.58;
uniform vec3 ichu_var_golden : source_color = vec3(0.7529, 0.6431, 0.4000);   // #C0A466
uniform vec3 ichu_var_olive : source_color = vec3(0.4157, 0.4510, 0.2941);    // #6A734B
uniform vec3 ichu_var_scorched : source_color = vec3(0.5569, 0.4039, 0.2784); // #8E6747
uniform vec3 ichu_var_pale : source_color = vec3(0.7137, 0.6745, 0.5529);     // #B6AC8D
uniform float ichu_hue_shift_range : hint_range(0.0, 0.12) = 0.028;
uniform float ichu_sat_variation : hint_range(0.0, 0.45) = 0.18;
uniform float ichu_val_variation : hint_range(0.0, 0.35) = 0.14;
uniform vec2 ichu_color_seed = vec2(0.0, 0.0);
uniform vec2 ichu_altitude_fade_m = vec2(60.0, 280.0);
uniform vec2 ichu_road_fade_m = vec2(28.0, 155.0);
uniform sampler2D road_distance_mask : filter_linear, repeat_disable;
uniform bool road_distance_mask_enabled = false;
uniform float ichu_rain_darken : hint_range(0.0, 0.45) = 0.18;
uniform float ichu_rain_saturate : hint_range(0.0, 0.45) = 0.16;
group_uniforms;

// Smooth, organically warped [0..1] proximity to the stage road (1 near road, 0 on distant DEM).
float ichu_road_proximity(vec3 p, vec4 gis_bounds) {
	if (!road_distance_mask_enabled) {
		return 1.0;
	}
	vec2 uv = (p.xz - gis_bounds.xy) / gis_bounds.zw;
	if (uv.x <= 0.0 || uv.x >= 1.0 || uv.y <= 0.0 || uv.y >= 1.0) {
		return 0.0;
	}
	float dist_m = texture(road_distance_mask, uv).r * 255.0;
	const mat2 ROT = mat2(vec2(0.80, -0.60), vec2(0.60, 0.80));
	vec2 pos = p.xz + ichu_color_seed;
	float edge_n = simplex_noise2(pos * 0.015 + vec2(31.7, 89.2)) * 0.65
		+ simplex_noise2(ROT * pos * 0.039 + vec2(7.3, 19.8)) * 0.35;
	float warped_dist = dist_m + (edge_n - 0.5) * 56.0;
	return 1.0 - smoothstep(ichu_road_fade_m.x, ichu_road_fade_m.y, warped_dist);
}

// Fast luma-preserving hue rotation around (1,1,1) + subtle saturation/value modulation.
vec3 ichu_shift_color(vec3 rgb, float hue_turns, float sat_scale, float val_scale) {
	float angle = hue_turns * 6.2831853;
	float cs = cos(angle);
	float sn = sin(angle);
	const vec3 k = vec3(0.57735027);
	vec3 rotated = rgb * cs + cross(k, rgb) * sn + k * dot(k, rgb) * (1.0 - cs);
	float lum = luma_rec709(rotated);
	vec3 sat = mix(vec3(lum), rotated, sat_scale);
	return clamp(sat * val_scale, vec3(0.0), vec3(1.0));
}

// Multi-scale domain-warped procedural puna palette modulated by slope, aspect, altitude and GIS.
// Uses isotropic 2D Simplex noise with rotated octaves to avoid any Cartesian grid artifacts.
vec3 ichu_procedural_tone(vec3 p, vec3 n, vec3 gis_weights, float xz_fp) {
	const mat2 ROT1 = mat2(vec2(0.80, -0.60), vec2(0.60, 0.80));
	const mat2 ROT2 = mat2(vec2(0.5403, -0.8415), vec2(0.8415, 0.5403));
	vec2 pos = p.xz + ichu_color_seed;
	vec2 warp_macro = vec2(
		simplex_noise2(pos * 0.0095 + vec2(17.3, 41.9)) - 0.5,
		simplex_noise2(ROT1 * pos * 0.0095 + vec2(63.1, 12.7)) - 0.5
	) * 44.0;
	vec2 warp_meso = vec2(
		simplex_noise2(ROT2 * pos * 0.028 + vec2(11.4, 73.6)) - 0.5,
		simplex_noise2(ROT1 * pos * 0.028 + vec2(49.2, 21.8)) - 0.5
	) * 14.0;
	vec2 pw = pos + warp_macro + warp_meso;

	float macro_n = xz_fp > 0.0
		? simplex_fbm_aa(pw, 0.0072, xz_fp)
		: (simplex_noise2(pw * 0.0072) * 0.62 + simplex_noise2(ROT1 * pw * 0.0155 + vec2(29.4, 11.2)) * 0.38);
	float meso_n = xz_fp > 0.0
		? simplex_fbm_aa(ROT2 * pw + vec2(91.7, 37.3), 0.026, xz_fp)
		: (simplex_noise2(ROT2 * pw * 0.026 + vec2(91.7, 37.3)) * 0.60 + simplex_noise2(ROT1 * pw * 0.058 + vec2(14.8, 57.6)) * 0.40);
	float micro_w = xz_fp > 0.0 ? noise_octave_weight(0.115, xz_fp) : 1.0;
	float micro_n = mix(0.5, simplex_noise2(ROT1 * (pos + warp_meso * 0.4) * 0.115 + vec2(5.1, 83.2)), micro_w);

	// Topographic cues: flatter hollows retain muted olive; sun-facing slopes dry golden/scorched;
	// higher altitudes fade subtly toward pale dry puna straw.
	float flatness = smoothstep(0.76, 0.98, abs(n.y));
	float slope = 1.0 - flatness;
	vec2 horiz_n = normalize(n.xz + vec2(0.0001));
	float sun_aspect = clamp(dot(horiz_n, normalize(vec2(-0.55, -0.60))) * 0.5 + 0.5, 0.0, 1.0);
	float alt_dry = smoothstep(ichu_altitude_fade_m.x, ichu_altitude_fade_m.y, p.y);

	float olive_w = clamp(
		smoothstep(0.30, 0.82, macro_n) * (0.40 + 0.36 * flatness)
		+ gis_weights.g * 0.48
		+ (1.0 - sun_aspect) * slope * 0.22
		- alt_dry * 0.25,
		0.0,
		0.82
	);
	float scorched_w = clamp(
		smoothstep(0.32, 0.84, meso_n) * (0.34 + 0.30 * slope)
		+ sun_aspect * slope * 0.20
		+ gis_weights.b * 0.25,
		0.0,
		0.70
	);
	float pale_w = clamp(
		smoothstep(0.30, 0.82, (1.0 - macro_n) * 0.55 + gis_weights.r * 0.45) * 0.52
		+ alt_dry * 0.38,
		0.0,
		0.75
	);

	vec3 tone = mix(ichu_var_golden, ichu_var_pale, pale_w);
	tone = mix(tone, ichu_var_olive, olive_w);
	tone = mix(tone, ichu_var_scorched, scorched_w);

	float hue_n = simplex_noise2(ROT1 * pw * 0.017 + vec2(123.4, 71.8)) * 0.70 + micro_n * 0.30;
	float sat_n = simplex_noise2(ROT2 * pw * 0.024 + vec2(44.2, 109.5)) * 0.65 + meso_n * 0.35;
	float val_n = macro_n * 0.45 + meso_n * 0.35 + micro_n * 0.20;

	float hue_turns = (hue_n - 0.5) * 2.0 * ichu_hue_shift_range;
	float sat_scale = 1.0 + (sat_n - 0.5) * 2.0 * ichu_sat_variation;
	float val_scale = 1.0 + (val_n - 0.5) * 2.0 * ichu_val_variation;
	return ichu_shift_color(tone, hue_turns, sat_scale, val_scale);
}

// Applies procedural Andean ichu color variation on top of the sampled base ichu RGB texture.
vec3 ichu_apply_procedural_layer(
	vec3 base_tex_rgb,
	float base_detail,
	vec3 gis_macro_rgb,
	vec3 p,
	vec3 n,
	vec3 gis_weights,
	vec4 gis_bounds,
	float xz_fp
) {
	float road_prox = ichu_road_proximity(p, gis_bounds);
	if (road_prox <= 0.001) {
		return clamp(gis_macro_rgb * base_detail, vec3(0.0), vec3(1.0));
	}
	vec3 proc_tone = ichu_procedural_tone(p, n, gis_weights, xz_fp);
	// Suppress vegetation shift on bare mineral/scree zones so soil/rock stays natural.
	float veg_mask = 1.0 - smoothstep(0.48, 0.88, gis_weights.b);
	vec3 target_tone = mix(gis_macro_rgb, proc_tone, ichu_variation_strength * veg_mask * road_prox);

	// Preserve authentic ichu straw fibers and micro-chroma near the road, converging smoothly to DEM base.
	float base_luma = luma_rec709(base_tex_rgb);
	vec3 base_chroma = clamp(base_tex_rgb / max(base_luma, 0.06), vec3(0.68), vec3(1.42));
	vec3 chroma_mul = mix(vec3(1.0), base_chroma, ichu_base_chroma_preserve * road_prox);
	vec3 color = target_tone * chroma_mul * base_detail;

	// Subtle darkening and saturation lift when rain wets the highland ichu.
	float rain = clamp(rally_rain_intensity, 0.0, 1.0) * road_prox;
	if (rain > 0.001) {
		float r_luma = luma_rec709(color);
		color = mix(vec3(r_luma), color, 1.0 + rain * ichu_rain_saturate);
		color *= 1.0 - rain * ichu_rain_darken;
	}
	return clamp(color, vec3(0.0), vec3(1.0));
}
