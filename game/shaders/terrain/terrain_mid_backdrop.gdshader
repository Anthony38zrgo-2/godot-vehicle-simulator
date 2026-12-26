shader_type spatial;
render_mode fog_disabled, specular_disabled, depth_draw_opaque;

// Mid-range terrain writes opaque depth so the PSX compositor sees the nearest slope.

#include "res://shaders/lib/math/hash_noise.gdshaderinc"
#include "res://shaders/lib/math/coordinates.gdshaderinc"
#include "res://shaders/lib/atmosphere/global_env_uniforms.gdshaderinc"
#include "res://shaders/lib/surface/andean_ichu_variation.gdshaderinc"
#define DEM_LINEAR
#include "res://shaders/lib/surface/terrain_palette_gis.gdshaderinc"
#include "res://shaders/lib/surface/snow_accumulation.gdshaderinc"
#include "res://shaders/lib/retro/psx_projection.gdshaderinc"
#include "res://shaders/lib/retro/dither_quantize_fn.gdshaderinc"

varying vec3 world_point;
varying vec3 world_normal;
varying vec3 v_world_affine;
varying float v_affine_w;

void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_point = wp;
	world_normal = MODEL_NORMAL_MATRIX * NORMAL;
	vec4 clip = PROJECTION_MATRIX * MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	POSITION = psx_snap_clip(clip, 1.0, psx_snap_strength);
	float w_eff = max(clip.w, 4.0);
	v_world_affine = wp * w_eff;
	v_affine_w = w_eff;
}

void fragment() {
	vec3 p = world_point;
	vec3 p_tex = p;
	if (psx_affine_strength > 0.001) {
		vec3 wp_affine = v_world_affine / max(v_affine_w, 0.001);
		vec3 affine_delta = clamp(wp_affine - p, vec3(-12.0), vec3(12.0));
		p_tex = p + affine_delta * psx_affine_strength;
	}
	vec3 n = length(world_normal) > 0.001 ? normalize(world_normal) : normalize(cross(dFdx(p), dFdy(p)));
	if (n.y < 0.0) {
		n = -n;
	}
	float fp = dem_footprint(p);
	float horizontal_distance = distance(world_point.xz, CAMERA_POSITION_WORLD.xz);
	float edge_noise = simplex_noise2(p.xz * 0.020 + vec2(11.3, 57.9)) * 0.65
		+ simplex_noise2(rotate2d(p.xz, 0.80, 0.60) * 0.054 + vec2(43.1, 17.4)) * 0.35;
	float fade_dist = horizontal_distance + (edge_noise - 0.5) * 80.0;
	// Hold uphill silhouettes until the distant fog takes over. Keep the original outer limit.
	float uphill = smoothstep(0.04, 0.16, (p.y - CAMERA_POSITION_WORLD.y) / max(horizontal_distance, 1.0));
	float coverage = 1.0 - smoothstep(mix(95.0, 260.0, uphill), 360.0, fade_dist);
	// Center the 16 Bayer thresholds so zero coverage rejects every pixel.
	float threshold = ps2_bayer4x4_signed(FRAGCOORD.xy) + 0.5 + 0.5 / 16.0;
	if (coverage < threshold) {
		discard;
	}

	float patch = simplex_noise2(p_tex.xz * 0.048) * 0.70
		+ mix(0.5, simplex_noise2(p_tex.xz * 0.72), noise_octave_weight(0.72, fp)) * 0.30;
	vec3 near_cover = ground_cover_varied(p_tex, n, patch, fp) * terrain_macro_tone(p_tex.xz);
	vec4 gis = grass_coverage(p_tex);
	vec3 dem_weights = mix(vec3(0.45, 0.12, 0.10), gis.rgb, gis.a);
	vec3 dem_base = grass_macro_color(dem_weights) * mix(0.90, 1.08, patch);
	float exposed;
	ALBEDO = dem_slope(mix(dem_base, near_cover, smoothstep(0.0, 0.45, coverage)), p, n, fp, exposed);

	float view_dist = length(VERTEX);
	ALBEDO = ticlio_winter_ground(ALBEDO, world_point, n, view_dist, 0.0);
	ROUGHNESS = 0.95;
}
