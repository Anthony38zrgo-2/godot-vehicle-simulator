// Terrain Texture2DArray palette sampling, GIS grass/mineral blending, and triplanar cut rock.
// Depends on: lib/math/hash_noise.gdshaderinc, lib/math/coordinates.gdshaderinc, lib/surface/andean_ichu_variation.gdshaderinc

group_uniforms terrain_biome;
uniform sampler2DArray terrain_palette : source_color, filter_nearest_mipmap_anisotropic, repeat_enable;
uniform sampler2DArray dem_palette : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D grass_gis : filter_linear, repeat_disable;
uniform vec4 grass_gis_bounds;
uniform vec3 grass_dense_tone : source_color = vec3(0.6196, 0.5294, 0.3882);   // #9E8763
uniform vec3 grass_sparse_tone : source_color = vec3(0.7490, 0.6549, 0.4980);  // #BFA77F
uniform vec3 grass_olive_tone : source_color = vec3(0.4784, 0.4588, 0.3373);   // #7A7556
uniform vec3 grass_mineral_tone : source_color = vec3(0.5608, 0.4000, 0.3333); // #8F6655
group_uniforms;

vec3 palette_layer(vec2 uv, float layer) {
	#ifdef DEM_LINEAR
	return texture(dem_palette, vec3(uv, layer)).rgb;
#else
	return texture(terrain_palette, vec3(uv, layer)).rgb;
#endif
}

vec3 palette_mix(vec2 uv, float first, float count, float mask) {
	float slot = clamp((mask - 0.17) / 0.66, 0.0, 1.0) * (count - 1.0);
	float lower = floor(slot);
	return mix(
		palette_layer(uv, first + lower),
		palette_layer(uv, first + min(lower + 1.0, count - 1.0)),
		smoothstep(0.15, 0.85, fract(slot))
	);
}

vec2 terrain_warp(vec2 point) {
	const mat2 ROT = mat2(vec2(0.80, -0.60), vec2(0.60, 0.80));
	return vec2(
		simplex_noise2(point * 0.10 + vec2(43.0, 15.0)),
		simplex_noise2(ROT * point * 0.10 + vec2(11.0, 71.0))
	) - 0.5;
}

float terrain_macro_tone(vec2 point) {
	const mat2 ROT = mat2(vec2(0.80, -0.60), vec2(0.60, 0.80));
	float m = simplex_noise2(point * 0.024 + vec2(41.0, 26.0)) * 0.65
		+ simplex_noise2(ROT * point * 0.055 + vec2(13.0, 67.0)) * 0.35;
	return mix(0.85, 1.12, m);
}

vec4 grass_coverage(vec3 p) {
	vec2 raw_uv = (p.xz - grass_gis_bounds.xy) / grass_gis_bounds.zw;
	vec2 edge = min(raw_uv, 1.0 - raw_uv) * grass_gis_bounds.zw;
	float coverage = smoothstep(0.0, 180.0, min(edge.x, edge.y));
	// Domain-warp the 10m/texel GIS lookup with isotropic simplex noise so texel squares never show.
	const mat2 ROT = mat2(vec2(0.80, -0.60), vec2(0.60, 0.80));
	vec2 gis_warp = vec2(
		simplex_noise2(p.xz * 0.032 + vec2(19.3, 47.1)) - 0.5,
		simplex_noise2(ROT * p.xz * 0.032 + vec2(73.9, 11.7)) - 0.5
	) * 24.0 + vec2(
		simplex_noise2(ROT * p.xz * 0.085 + vec2(5.7, 91.2)) - 0.5,
		simplex_noise2(p.xz * 0.085 + vec2(61.4, 29.8)) - 0.5
	) * 7.0;
	vec2 uv = clamp((p.xz + gis_warp - grass_gis_bounds.xy) / grass_gis_bounds.zw, vec2(0.0), vec2(1.0));
	return vec4(texture(grass_gis, uv).rgb, coverage);
}

vec3 grass_macro_color(vec3 weights) {
	vec3 grass = mix(grass_dense_tone, grass_sparse_tone, weights.r);
	grass = mix(grass, grass_olive_tone, weights.g);
	return mix(grass, grass_mineral_tone, weights.b);
}

float grass_detail(vec3 sample_color, float reference) {
	float luma = luma_rec709(sample_color);
	return clamp(1.0 + (luma - reference) * 2.05, 0.56, 1.44);
}

vec3 ground_cover_varied(vec3 p, vec3 n, float patch, float xz_fp) {
	vec2 tile = p.xz / 3.5 + terrain_warp(p.xz) * 0.72;
	vec2 macro_tile = rotate2d(p.xz / 14.0, 0.8387, 0.5446) + terrain_warp(p.xz * 0.25) * 0.85;
	float variant = simplex_noise2(p.xz * 0.11 + vec2(17.0, 3.0));
	vec4 gis = grass_coverage(p);
	vec3 fallback = vec3(smoothstep(0.24, 0.72, patch), 0.06, 0.18);
	vec3 weights = mix(fallback, gis.rgb, gis.a);
	weights.r = clamp(weights.r * 0.78 + (patch - 0.5) * 0.30, 0.0, 1.0);
	vec3 dense_rgb = palette_mix(tile, 4.0, 3.0, variant);
	vec3 dry_rgb = palette_mix(tile, 7.0, 3.0, variant);
	vec3 olive_rgb = palette_layer(tile, 10.0);
	vec3 mineral_rgb = palette_mix(p.xz / 2.0 + terrain_warp(p.xz) * 0.64, 17.0, 2.0, variant);
	float dense = grass_detail(dense_rgb, 0.34);
	float dry = grass_detail(dry_rgb, 0.46);
	float olive = grass_detail(olive_rgb, 0.18);
	float mineral = grass_detail(mineral_rgb, 0.20);
	float near_detail = mix(mix(mix(dense, dry, weights.r), olive, weights.g), mineral, weights.b);
	vec3 near_rgb = mix(mix(mix(dense_rgb, dry_rgb, weights.r), olive_rgb, weights.g), mineral_rgb, weights.b);
	vec3 macro_grass_rgb = palette_layer(macro_tile, mix(5.0, 8.0, step(0.5, weights.r)));
	vec3 macro_rock_rgb = palette_layer(macro_tile * 1.15, 17.0);
	float macro_grass = grass_detail(macro_grass_rgb, 0.38);
	float macro_rock = grass_detail(macro_rock_rgb, 0.20);
	float mineral_macro_w = clamp(weights.b * 0.75 + 0.20, 0.0, 1.0);
	float macro_detail = mix(macro_grass, macro_rock, mineral_macro_w);
	vec3 macro_rgb = mix(macro_grass_rgb, macro_rock_rgb, mineral_macro_w);
	float detail = clamp(near_detail * mix(1.0, macro_detail, 0.52), 0.52, 1.46);
	vec3 base_tex_rgb = mix(near_rgb, macro_rgb, 0.28);
	return ichu_apply_procedural_layer(base_tex_rgb, detail, grass_macro_color(weights), p, n, weights, grass_gis_bounds, xz_fp);
}

vec3 ground_cover(vec3 p, float patch) {
	return ground_cover_varied(p, vec3(0.0, 1.0, 0.0), patch, 0.0);
}

vec3 zone_layers(float station) {
	float section = floor(station / 215.0);
	float local = station - section * 215.0;
	if (local < 10.0 && section > 0.0) {
		return vec3(section - 1.0, section, smoothstep(-10.0, 10.0, local));
	}
	return vec3(section, section + 1.0, smoothstep(205.0, 225.0, local));
}

vec3 zone_texture(vec2 uv, float first, float count, vec3 zone) {
	vec3 primary = palette_layer(uv, first + mod(zone.x, count));
	vec3 secondary = palette_layer(uv, first + mod(zone.y, count));
	return mix(primary, secondary, zone.z);
}

vec3 zone_shoulder(vec3 p, vec3 zone) {
	return zone_texture(p.xz / 2.5 + terrain_warp(p.xz) * 0.46, 11.0, 2.0, zone);
}

vec3 cut_rock(vec3 p, vec3 n, vec3 zone) {
	vec3 weights = triplanar_weights(n);
	return zone_texture(p.zy / 2.5 + terrain_warp(p.zy) * 0.75, 14.0, 3.0, zone) * weights.x
		+ zone_texture(p.xz / 2.5 + terrain_warp(p.xz) * 0.75, 14.0, 3.0, zone) * weights.y
		+ zone_texture(p.xy / 2.5 + terrain_warp(p.xy) * 0.75, 14.0, 3.0, zone) * weights.z;
}


// World-space scree and bedrock. Use the full pixel footprint on cliffs.
float dem_footprint(vec3 p) {
	return max(length(dFdx(p)), length(dFdy(p)));
}

vec3 dem_stone(vec3 p, vec3 w, float layer) {
	return texture(dem_palette, vec3(p.zy, layer)).rgb * w.x
		+ texture(dem_palette, vec3(p.xz, layer)).rgb * w.y
		+ texture(dem_palette, vec3(p.xy, layer)).rgb * w.z;
}

vec3 dem_slope(vec3 cover, vec3 p, vec3 n, float fp, out float exposed) {
	float slope = 1.0 - abs(n.y);
	exposed = smoothstep(0.0603, 0.3572, slope);
	vec3 w = triplanar_weights(n);
	vec3 scree = dem_stone(p / 3.6, w, 17.0);
	vec3 rock = dem_stone(p / 10.0, w, 15.0);
	float bands = sin(dot(p, vec3(0.14, 0.73, -0.19))) * noise_octave_weight(0.13, fp);
	rock *= 1.0 + 0.10 * bands * smoothstep(0.3572, 0.658, slope);
	return mix(cover, mix(scree, rock, smoothstep(0.181, 0.658, slope)), exposed);
}
