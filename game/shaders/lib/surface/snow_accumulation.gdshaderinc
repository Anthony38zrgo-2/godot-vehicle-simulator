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

vec3 ticlio_coordinates(vec3 p) {
	vec2 warp = terrain_warp(p.xz * 0.94) * 1.20 + terrain_warp(p.xz * 2.40) * 0.24;
	return p / 4.3 + vec3(warp.x, 0.3 * (warp.x - warp.y), warp.y);
}

vec3 ticlio_triplanar(vec3 q, vec3 weights, float layer) {
	mat2 turn = mat2(vec2(0.8387, 0.5446), vec2(-0.5446, 0.8387));
	return texture(ticlio_snow_textures, vec3(turn * q.zy, layer)).rgb * weights.x
		+ texture(ticlio_snow_textures, vec3(turn * q.xz, layer)).rgb * weights.y
		+ texture(ticlio_snow_textures, vec3(turn * q.xy, layer)).rgb * weights.z;
}

vec3 ticlio_winter_ground(vec3 base, vec3 p, vec3 n, float distance_m, float shelter) {
	if (!ticlio_snow_enabled) {
		return base;
	}
	float altitude = smoothstep(snow_altitude_range_m.x, snow_altitude_range_m.y, p.y);
	float steep = smoothstep(0.055, 0.48, 1.0 - abs(n.y));
	// Keep the snow field continuous across lattice boundaries on distant ridges.
	float drift = value_noise2(p.xz * 0.012 + vec2(19.1, 51.7));
	float banks = value_noise2(p.xz * 0.046 + vec2(4.2, 37.6));
	float catchment = drift * 0.68 + banks * 0.32;
	float deposit = altitude * 0.72 + (catchment - 0.5) * 0.83 + shelter * 0.14 - steep * 0.29;
	float gate = smoothstep(snow_gate_range_m.x, snow_gate_range_m.y, p.y);
	float scoured = smoothstep(0.29, 0.54, catchment + shelter * 0.11);
	float cover = smoothstep(0.24, 0.62, deposit) * gate * mix(0.10, 1.0, scoured);
	vec2 uv = (p.xz - grass_gis_bounds.xy) / grass_gis_bounds.zw;
	vec2 margin = min(uv, 1.0 - uv);
	float mapped = smoothstep(0.0, 0.025, min(margin.x, margin.y));
	cover = mix(cover, texture(ticlio_snow_coverage, uv).r, mapped);
	float core = smoothstep(0.55, 0.87, cover);
	if (cover <= 0.001) {
		return base;
	}
	float detail = 1.0 - smoothstep(120.0, 550.0, distance_m);
	vec3 pure_snow = mix(snow_shadow_tint, snow_bright_tint, banks);
	vec3 transition = mix(base, pure_snow, 0.78);
	if (detail > 0.001) {
		vec3 q = ticlio_coordinates(p);
		vec3 weights = triplanar_weights(n);
		float cell = value_noise2(p.xz * 0.012 + vec2(73.2, 18.2));
		// Adjacent pairs share the same layer at the pair boundaries.
		float low = cell < 0.375 ? 1.0 : (cell < 0.625 ? 3.0 : 4.0);
		float high = cell < 0.375 ? 3.0 : (cell < 0.625 ? 4.0 : 5.0);
		float center = cell < 0.375 ? 0.25 : (cell < 0.625 ? 0.5 : 0.75);
		vec3 basin = mix(ticlio_triplanar(q, weights, low), ticlio_triplanar(q, weights, high),
			smoothstep(center - 0.10, center + 0.10, cell));
		float edge = banks < 0.595 ? 0.48 : 0.71;
		vec3 rock = mix(ticlio_triplanar(q, weights, banks < 0.595 ? 0.0 : 2.0),
			ticlio_triplanar(q, weights, banks < 0.595 ? 2.0 : 6.0), smoothstep(edge - 0.09, edge + 0.09, banks));
		transition = mix(transition, mix(basin, rock, steep), detail * 0.66 * (1.0 - core));
		float fine_detail = 1.0 - smoothstep(45.0, 190.0, distance_m);
		if (fine_detail > 0.001 && core > 0.001) {
			vec3 snow_grain = mix(ticlio_triplanar(q, weights, 7.0), ticlio_triplanar(q, weights, 8.0),
				smoothstep(0.50, 0.70, banks));
			pure_snow = mix(pure_snow, snow_grain * 0.71, fine_detail * 0.78);
		}
	}
	vec3 patch_edge = mix(base, transition, smoothstep(0.03, 0.68, cover) * 0.83);
	return mix(patch_edge, pure_snow, core * 0.98);
}
