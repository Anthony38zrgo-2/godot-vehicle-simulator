// Parameterized winter snow accumulation over terrain (triplanar textures + GIS snow mask).
// Depends on: lib/math/hash_noise.gdshaderinc, lib/math/coordinates.gdshaderinc, lib/surface/terrain_palette_gis.gdshaderinc

group_uniforms snow_accumulation;
uniform bool ticlio_snow_enabled = false;
uniform sampler2D ticlio_snow_coverage : filter_linear, repeat_disable;
uniform sampler2DArray ticlio_snow_textures : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec2 snow_altitude_range_m = vec2(76.0, 292.0);
uniform vec2 snow_gate_range_m = vec2(64.0, 105.0);
uniform vec3 snow_shadow_tint : source_color = vec3(0.52, 0.55, 0.58);
uniform vec3 snow_bright_tint : source_color = vec3(0.68, 0.70, 0.72);
group_uniforms;

vec3 ticlio_triplanar(vec3 p, vec3 n, float layer) {
	vec3 weights = triplanar_weights(n);
	vec2 warp = terrain_warp(p.xz * 0.94) * 1.20 + terrain_warp(p.xz * 2.40) * 0.24;
	vec3 q = p / 4.3 + vec3(warp.x, 0.3 * (warp.x - warp.y), warp.y);
	mat2 turn = mat2(vec2(0.8387, 0.5446), vec2(-0.5446, 0.8387));
	return texture(ticlio_snow_textures, vec3(turn * q.zy, layer)).rgb * weights.x
		+ texture(ticlio_snow_textures, vec3(turn * q.xz, layer)).rgb * weights.y
		+ texture(ticlio_snow_textures, vec3(turn * q.xy, layer)).rgb * weights.z;
}

vec3 ticlio_winter_ground_split(vec3 base, vec3 p_macro, vec3 p_detail, vec3 n, float distance_m, float shelter) {
	if (!ticlio_snow_enabled) {
		return base;
	}
	const mat2 SNOW_ROT = mat2(vec2(0.80, -0.60), vec2(0.60, 0.80));
	vec2 raw_uv = (p_macro.xz - grass_gis_bounds.xy) / grass_gis_bounds.zw;
	vec2 margin = min(raw_uv, 1.0 - raw_uv);
	float mapped = smoothstep(0.0, 0.025, min(margin.x, margin.y));
	float steep = smoothstep(0.055, 0.48, 1.0 - abs(n.y));

	float cover = 0.0;
	float banks = 0.5;
	float snow_tone = 0.5;
	bool has_banks = false;
	if (mapped < 0.999) {
		float gate = smoothstep(snow_gate_range_m.x, snow_gate_range_m.y, p_macro.y);
		if (gate > 0.001) {
			float altitude = smoothstep(snow_altitude_range_m.x, snow_altitude_range_m.y, p_macro.y);
			float high_cap = smoothstep(220.0, 400.0, p_macro.y);
			// Macro mountain-scale variation (~350m) + anisotropic wind-warped drift to avoid periodic spots.
			float macro_snow = simplex_noise2(p_macro.xz * 0.0028 + vec2(71.3, 13.7));
			vec2 wind_uv = (SNOW_ROT * p_macro.xz) * vec2(0.0068, 0.0125)
				+ vec2((macro_snow - 0.5) * 2.1, (macro_snow - 0.5) * 1.4)
				+ vec2(p_macro.y * 0.0045, -p_macro.y * 0.0030);
			float drift = simplex_noise2(wind_uv + vec2(19.1, 51.7));
			banks = simplex_noise2(SNOW_ROT * p_macro.xz * 0.038 + vec2(macro_snow * 2.4, 37.6));
			has_banks = true;
			snow_tone = clamp(macro_snow * 0.45 + drift * 0.30 + banks * 0.25, 0.0, 1.0);
			// Leeward/sun-aspect bias couples snow patches to real ridge orientation.
			float aspect = dot(n.xz, vec2(0.64, 0.77));
			float catchment = macro_snow * 0.38 + drift * 0.44 + banks * 0.18;
			float slope_cut = mix(steep, steep * steep, high_cap);
			float deposit = altitude * 0.72 + high_cap * 0.22
				+ (catchment - 0.5) * mix(0.86, 0.38, high_cap)
				+ aspect * mix(0.18, 0.12, high_cap)
				+ shelter * 0.14 - slope_cut * 0.29;
			float scoured = smoothstep(0.28, 0.54, catchment + aspect * 0.12 + shelter * 0.11 + high_cap * 0.24);
			float scour_floor = mix(0.10, 0.86, high_cap);
			cover = smoothstep(0.24, 0.62, deposit) * gate * mix(scour_floor, 1.0, scoured);
		}
	}

	if (mapped > 0.001) {
		// Single-octave FP16-safe domain warp dissolves 10m/texel GIS squares at low ALU cost.
		vec2 snow_warp = vec2(
			value_noise2(p_macro.xz * 0.028 + vec2(37.4, 12.9)) - 0.5,
			value_noise2(SNOW_ROT * p_macro.xz * 0.028 + vec2(81.2, 54.6)) - 0.5
		) * 24.0;
		vec2 warped_uv = clamp((p_macro.xz + snow_warp - grass_gis_bounds.xy) / grass_gis_bounds.zw, vec2(0.0), vec2(1.0));
		float gis_snow = texture(ticlio_snow_coverage, warped_uv).r;
		float gis_organic = gis_snow;
		float edge_band = smoothstep(0.02, 0.28, gis_snow) * (1.0 - smoothstep(0.72, 0.98, gis_snow));
		if (edge_band > 0.001) {
			float edge_noise = simplex_noise2(p_macro.xz * 0.045 + vec2(9.3, 41.7));
			gis_organic = clamp(gis_snow + ((edge_noise - 0.5) * 0.34 - steep * 0.14) * edge_band, 0.0, 1.0);
		}
		cover = mix(cover, gis_organic, mapped);
	}

	if (cover <= 0.001) {
		return base;
	}
	float core = smoothstep(0.55, 0.87, cover);
	if (!has_banks) {
		banks = simplex_noise2(SNOW_ROT * p_macro.xz * 0.046 + vec2(4.2, 37.6));
		float macro_tint = value_noise2(p_macro.xz * 0.004 + vec2(71.3, 13.7));
		snow_tone = mix(macro_tint, banks, 0.55);
	}
	float detail = 1.0 - smoothstep(120.0, 550.0, distance_m);
	vec3 pure_snow = mix(snow_shadow_tint, snow_bright_tint, snow_tone);
	vec3 transition = mix(base, pure_snow, 0.78);
	if (detail > 0.001) {
		float cell = floor(simplex_noise2(p_detail.xz * 0.012 + vec2(73.2, 18.2)) * 4.0);
		float basin_layer = cell < 1.0 ? 1.0 : (cell < 2.0 ? 3.0 : (cell < 3.0 ? 4.0 : 5.0));
		float rock_layer = banks < 0.48 ? 0.0 : (banks < 0.71 ? 2.0 : 6.0);
		vec3 basin = ticlio_triplanar(p_detail, n, basin_layer);
		vec3 rock = ticlio_triplanar(p_detail, n, rock_layer);
		transition = mix(transition, mix(basin, rock, steep), detail * 0.66 * (1.0 - core));
		float fine_detail = 1.0 - smoothstep(45.0, 190.0, distance_m);
		if (fine_detail > 0.001 && core > 0.001) {
			vec3 snow_grain = ticlio_triplanar(p_detail, n, banks < 0.60 ? 7.0 : 8.0);
			pure_snow = mix(pure_snow, snow_grain * 0.71, fine_detail * 0.78);
		}
	}
	vec3 patch_edge = mix(base, transition, smoothstep(0.03, 0.68, cover) * 0.83);
	return mix(patch_edge, pure_snow, core * 0.98);
}

vec3 ticlio_winter_ground(vec3 base, vec3 p, vec3 n, float distance_m, float shelter) {
	return ticlio_winter_ground_split(base, p, p, n, distance_m, shelter);
}
