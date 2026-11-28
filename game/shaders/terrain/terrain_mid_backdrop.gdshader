shader_type spatial;
render_mode fog_disabled, specular_disabled;

// Mid-range ground cover skirt with snow accumulation and horizontal distance alpha fade.

#include "res://shaders/lib/math/hash_noise.gdshaderinc"
#include "res://shaders/lib/math/coordinates.gdshaderinc"
#include "res://shaders/lib/surface/terrain_palette_gis.gdshaderinc"
#include "res://shaders/lib/surface/snow_accumulation.gdshaderinc"
#include "res://shaders/lib/atmosphere/depth_haze.gdshaderinc"
#include "res://shaders/lib/retro/psx_projection.gdshaderinc"

varying vec3 world_point;
varying vec3 v_world_affine;
varying float v_affine_w;

void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_point = wp;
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
	float patch = value_noise2_sin(p_tex.xz * 0.052) * 0.70
		+ value_noise2_sin(p_tex.xz * 0.82) * 0.30;
	ALBEDO = ground_cover(p_tex, patch) * terrain_macro_tone(p_tex.xz);
	vec3 n = normalize(cross(dFdx(p), dFdy(p)));
	float view_dist = length(VERTEX);
	ALBEDO = ticlio_winter_ground(ALBEDO, p_tex, n, view_dist, 0.0);
	float haze = depth_haze_factor(view_dist);
	ALBEDO = mix(ALBEDO, depth_haze_color, haze);
	EMISSION = depth_haze_color * (0.42 * haze);
	float horizontal_distance = distance(world_point.xz, CAMERA_POSITION_WORLD.xz);
	ALPHA = 1.0 - smoothstep(125.0, 340.0, horizontal_distance);
	ROUGHNESS = 0.95;
}
