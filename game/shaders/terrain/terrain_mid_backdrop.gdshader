shader_type spatial;
render_mode fog_disabled, specular_disabled, depth_draw_opaque;

// Mid-range terrain writes opaque depth so the PSX compositor sees the nearest slope.

#include "res://shaders/lib/math/hash_noise.gdshaderinc"
#include "res://shaders/lib/math/coordinates.gdshaderinc"
#include "res://shaders/lib/atmosphere/global_env_uniforms.gdshaderinc"
#include "res://shaders/lib/surface/andean_ichu_variation.gdshaderinc"
#include "res://shaders/lib/surface/terrain_palette_gis.gdshaderinc"
#include "res://shaders/lib/surface/snow_accumulation.gdshaderinc"
#include "res://shaders/lib/retro/psx_projection.gdshaderinc"
#include "res://shaders/lib/retro/dither_quantize_fn.gdshaderinc"

uniform bool permanent_seam = false;
uniform float regional_snap_strength = 0.0;

// Match the unshaded regional material on SS01-03 at the outer edge.
uniform vec3 sun_dir = vec3(-0.52, 0.66, -0.54);
uniform vec3 sun_color = vec3(1.24, 1.17, 1.02);
uniform vec3 ambient_color = vec3(0.48, 0.54, 0.63);

varying vec3 world_point;
varying vec3 world_normal;
varying vec3 v_world_affine;
varying float v_affine_w;

void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_point = wp;
	world_normal = MODEL_NORMAL_MATRIX * NORMAL;
	vec4 clip = PROJECTION_MATRIX * MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	// UV.x on the baked strip runs from the DSM edge to the regional edge.
	if (permanent_seam) {
		float strength = mix(psx_snap_strength, regional_snap_strength, UV.x);
		float range_weight = mix(smoothstep(0.5, 2.0, max(clip.w, 0.0)), 1.0, UV.x);
		POSITION = psx_snap_clip(clip, range_weight, strength);
	} else {
		POSITION = psx_snap_clip(clip, 1.0, psx_snap_strength);
	}
	float w_eff = max(clip.w, 4.0);
	v_world_affine = wp * w_eff;
	v_affine_w = w_eff;
}

// Interpolate the regional mineral tint baked into COLOR. Approximate the
// distant relief with the strip normal so the full crag shader stays on the DEM.
vec3 regional_rim(vec3 p, vec3 n, vec4 mineral, vec4 gis, float dist) {
	float fp = max(max(length(dFdx(p.xz)), length(dFdy(p.xz))), 0.25);
	float macro = fbm_aa(p.xz, 0.009, fp) - 0.5;
	float mid = fbm_aa(p.xz, 0.032, fp) - 0.5;
	vec2 warp = vec2(value_noise2_sin(p.xz * 0.0068), value_noise2_sin(p.xz * 0.0068 + vec2(47.2, 19.6)));
	vec2 pw = p.xz + (warp - 0.5) * 32.0;
	vec2 slope = normalize(n.xz + vec2(0.0001));
	float steep = smoothstep(0.19, 0.50, length(n.xz) / max(n.y, 0.05) + macro * 0.15);
	vec2 flow = vec2(dot(pw, vec2(-slope.y, slope.x)) * 1.15, dot(pw, slope) * 0.32 + p.y * 0.48);
	float gully = ridge_aa(flow, 0.025, fp);
	float t = mineral.a + (ridge_aa(pw, 0.016, fp) - 0.5) * 0.38 + macro * 0.22 + mid * 0.10
		- smoothstep(0.55, 0.85, gully) * 0.16 * steep + gis.b * 0.12;
	float width = 0.075 + min(fp * 0.006, 0.18);
	float rock = smoothstep(0.5 - width, 0.5 + width, t);
	float scree = smoothstep(0.30, 0.46, t) * (1.0 - rock);
	float patch = fbm_aa(p.xz, 0.026, fp) * 0.70 + (mid + 0.5) * 0.30;
	vec3 weights = mix(vec3(0.45, 0.12, 0.10), gis.rgb, gis.a);
	float detail = 1.0 - smoothstep(400.0, 2300.0, dist);
	vec3 grass = mix(grass_macro_color(weights), ground_cover_varied_gis(p, n, patch, fp, gis), detail * 0.70 * gis.a);
	grass *= mix(0.90, 1.08, patch);
	float cavity = mix(0.84, 1.0, smoothstep(1350.0, 6000.0, dist));
	vec3 stone = mineral.rgb * cavity;
	vec3 gravel = mix(stone * vec3(1.08, 1.04, 1.00), grass * vec3(0.92, 0.86, 0.80), 0.45);
	vec3 base = mix(mix(grass, gravel, scree * 0.85), stone, rock);
	base = clamp(mix(vec3(luma_rec709(base)), base, 1.16), 0.0, 1.0);
	float sun = clamp(dot(n, normalize(sun_dir)) * 0.72 + 0.28, 0.0, 1.0);
	float sky = (0.72 + 0.28 * n.y) * mix(1.0, cavity, rock);
	return base * (sun_color * sun * 0.88 + ambient_color * sky * 0.56);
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
	float coverage = 1.0;
	if (!permanent_seam) {
		float horizontal_distance = distance(world_point.xz, CAMERA_POSITION_WORLD.xz);
		float edge_noise = simplex_noise2(p.xz * 0.020 + vec2(11.3, 57.9)) * 0.65
			+ simplex_noise2(rotate2d(p.xz, 0.80, 0.60) * 0.054 + vec2(43.1, 17.4)) * 0.35;
		float fade_dist = horizontal_distance + (edge_noise - 0.5) * 80.0;
		// Hold uphill silhouettes until the distant fog takes over. Keep the original outer limit.
		float uphill = smoothstep(0.04, 0.16, (p.y - CAMERA_POSITION_WORLD.y) / max(horizontal_distance, 1.0));
		coverage = 1.0 - smoothstep(mix(95.0, 260.0, uphill), 360.0, fade_dist);
		// Center the 16 Bayer thresholds so zero coverage rejects every pixel.
		float threshold = ps2_bayer4x4_signed(FRAGCOORD.xy) + 0.5 + 0.5 / 16.0;
		if (coverage < threshold) {
			discard;
		}
	}

	if (terrain_shared_palette_enabled) {
		if (permanent_seam) {
			float fp = max(max(length(dFdx(p.xz)), length(dFdy(p.xz))), 0.25);
			vec3 near_color = terrain_shared_cover(p_tex, n, 0.0);
			vec3 rim_color = terrain_shared_cover_gis(p_tex, n, fp, grass_coverage(p));
			ALBEDO = mix(near_color, rim_color, smoothstep(0.0, 1.0, UV.x));
		} else {
			ALBEDO = terrain_shared_cover(p_tex, n, 0.0);
		}
	} else {
		float patch = simplex_noise2(p_tex.xz * 0.048) * 0.70
			+ simplex_noise2(p_tex.xz * 0.72) * 0.30;
		vec3 near_cover = ground_cover_varied(p_tex, n, patch, 0.0) * terrain_macro_tone(p_tex.xz);
		vec4 gis = grass_coverage(p_tex);
		vec3 dem_weights = mix(vec3(0.45, 0.12, 0.10), gis.rgb, gis.a);
		vec3 dem_base = grass_macro_color(dem_weights) * mix(0.90, 1.08, patch);
		if (permanent_seam) {
			// Fade from Godot lighting to the regional manual lighting in one opaque pass.
			ALBEDO = near_cover * (1.0 - UV.x);
			EMISSION = regional_rim(p_tex, n, COLOR, grass_coverage(p), length(VERTEX)) * UV.x;
		} else {
			ALBEDO = mix(dem_base, near_cover, smoothstep(0.0, 0.45, coverage));
		}
	}

	float view_dist = length(VERTEX);
	ALBEDO = ticlio_winter_ground_split(ALBEDO, permanent_seam ? mix(p_tex, p, UV.x) : p_tex, p_tex, n, view_dist, 0.0);
	ROUGHNESS = 0.95;
}
