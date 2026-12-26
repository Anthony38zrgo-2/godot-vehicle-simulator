shader_type spatial;
render_mode fog_disabled;

// Near-road terrain, cut slopes (talud), and gravel carriageway with loose lateral gravel/mud.

#include "res://shaders/lib/math/hash_noise.gdshaderinc"
#include "res://shaders/lib/math/coordinates.gdshaderinc"
#include "res://shaders/lib/math/cpu_gpu_parity.gdshaderinc"
#include "res://shaders/lib/atmosphere/global_env_uniforms.gdshaderinc"
#include "res://shaders/lib/surface/andean_ichu_variation.gdshaderinc"
#include "res://shaders/lib/surface/terrain_palette_gis.gdshaderinc"
#include "res://shaders/lib/surface/near_painted_tufts.gdshaderinc"
#include "res://shaders/lib/surface/snow_accumulation.gdshaderinc"
#include "res://shaders/lib/surface/procedural_road_film.gdshaderinc"
#include "res://shaders/lib/retro/psx_projection.gdshaderinc"

uniform int terrain_mode = 0;
uniform float loose_gravel_scale : hint_range(0.0, 1.0) = 1.0;
uniform float shoulder_edge_uv_x = 1.0;
uniform bool shoulder_is_asphalt_road = false;
instance uniform bool road_context_overlay = false;

varying vec3 world_point;
varying vec3 world_normal;
varying vec3 v_world_affine;
varying float v_affine_w;

// Shared dry loose-gravel aggregate used on both Road (mode 2) and Terrain_Dirt_* (mode 1)
// so there is zero color or luminance step across the road-to-shoulder mesh seam.
vec3 proc_dry_loose_gravel(vec3 p, vec3 zone, float tracks) {
	float edge_breakup = value_noise2_sin(p.xz * 0.38 + vec2(13.1, 7.7));
	float fine_pebble = value_noise2_sin(p.xz * 3.6 + vec2(5.2, 19.4));
	float micro_sand = value_noise2_sin(p.xz * 9.2 + vec2(21.7, 3.1));
	vec3 disturbed_soil = zone_shoulder(p, zone) * terrain_macro_tone(p.xz);
	float sand_vs_clay = smoothstep(0.28, 0.74, value_noise2_sin(p.xz * 0.14 + vec2(29.3, 11.4)) * 0.65 + edge_breakup * 0.35);
	vec3 sandy_fill = mix(vec3(0.68, 0.56, 0.41), vec3(0.77, 0.65, 0.48), micro_sand);
	vec3 clayey_fill = mix(vec3(0.55, 0.39, 0.27), vec3(0.67, 0.49, 0.34), fine_pebble);
	vec3 loose_aggregate = mix(clayey_fill, sandy_fill, sand_vs_clay);
	float pebble_fleck = smoothstep(0.62, 0.86, fine_pebble * 0.6 + micro_sand * 0.4);
	vec3 damaged = mix(disturbed_soil * vec3(1.12, 0.96, 0.80), loose_aggregate, 0.65);
	damaged *= mix(1.0, 0.88, tracks * 0.55);
	return mix(damaged, damaged * 1.14, pebble_fleck * 0.45);
}

void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_point = wp;
	world_normal = MODEL_NORMAL_MATRIX * NORMAL;
	vec4 view_position = MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	vec4 clip = PROJECTION_MATRIX * view_position;
	vec4 psx_pack = psx_affine_pack(clip, UV, 0.5, 2.0);
	v_psx_uv_over_w = psx_pack.xy;
	v_psx_w = psx_pack.z;
	v_psx_affine_weight = psx_pack.w;
	float w_eff = max(clip.w, 1.0);
	v_world_affine = wp * w_eff;
	v_affine_w = w_eff;
	POSITION = road_context_overlay ? road_context_clip(clip, view_position, PROJECTION_MATRIX)
		: psx_snap_clip_range(clip, 0.5, 2.0);
}

void fragment() {
	vec3 p = world_point;
	vec3 p_tex = p;
	if (v_psx_affine_weight > 0.001) {
		vec3 wp_affine = v_world_affine / max(v_affine_w, 0.001);
		vec3 affine_delta = clamp(wp_affine - p, vec3(-2.5), vec3(2.5));
		p_tex = p + affine_delta * v_psx_affine_weight;
	}
	if (terrain_mode == 0) {
		p_tex = mix(p, p_tex, smoothstep(0.64, 0.94, abs(normalize(world_normal).y)));
	}
	vec2 tex_uv = psx_resolve_uv(UV);
	vec3 n = normalize(world_normal);
	float fine = simplex_noise2(p_tex.xz * 0.72);
	float fp = dem_footprint(p);
	if (terrain_mode == 0) {
		fine = mix(0.5, fine, noise_octave_weight(0.72, fp));
	}
	float patch = simplex_noise2(p_tex.xz * 0.048) * 0.70 + fine * 0.30;
	vec3 zone = zone_layers(UV2.y);

	float side_raw = 0.0;
	float verge_field = 0.5;
	float tuft_bite = 0.5;
	float outer_safe = 1.0;
	float cover_luma_ref = 0.38;
	float grass_surface_mask = 0.0;

	if (terrain_mode == 2) {
		float edge = min(UV.x, 1.0 - UV.x);
		float gravel = smoothstep(0.0, 0.085 + fine * 0.030, edge);
		ALBEDO = mix(zone_shoulder(p_tex, zone), zone_texture(tex_uv, 0.0, 4.0, zone), gravel);
	} else {
		vec3 cover = ground_cover_varied(p_tex, n, patch, terrain_mode == 0 ? fp : 0.0);
		cover_luma_ref = luma_rec709(cover);
		if (terrain_mode == 1) {
			const mat2 ROT_S = mat2(vec2(0.80, -0.60), vec2(0.60, 0.80));
			const mat2 ROT_S2 = mat2(vec2(0.5403, -0.8415), vec2(0.8415, 0.5403));
			float side = clamp(UV2.x, 0.0, 1.0);
			side_raw = side;
			// Multi-scale isotropic lobes so the outer verge weaves dramatically in and out
			// instead of forming a parallel stripe, while always terminating before side = 1.0.
			float lobe_macro = simplex_noise2(p_tex.xz * 0.068 + vec2(13.7, 51.2));
			float lobe_meso = simplex_noise2(ROT_S * p_tex.xz * 0.22 + vec2(47.1, 19.4));
			float lobe_micro = simplex_noise2(ROT_S2 * p_tex.xz * 0.82 + vec2(83.2, 11.7));
			tuft_bite = simplex_noise2(ROT_S * p_tex.xz * 2.35 + vec2(19.5, 73.1));
			verge_field = lobe_macro * 0.44 + lobe_meso * 0.34 + lobe_micro * 0.22;
			outer_safe = 1.0 - smoothstep(0.82, 0.96, side);
			float inner_pin = smoothstep(0.02, 0.11, side);

			// Keep rock/soil variation organic and safely inside the mesh boundary,
			// preserving cut-slope (talud) exposure on steeper inclines.
			float side_warped = clamp(side + (verge_field - 0.5) * 0.42 * inner_pin * outer_safe, 0.0, 1.0);
			float incline = degrees(acos(clamp(abs(n.y), 0.0, 1.0)));
			float exposure = smoothstep(11.0, 30.0, incline + (fine - 0.5) * 9.0);
			float rock = exposure * smoothstep(0.06, 0.24, side_warped) * (1.0 - smoothstep(0.58, 0.94, side_warped)) * outer_safe;
			float mineral = simplex_noise2(ROT_S * p_tex.xz * 0.17 + vec2(7.0, 23.0));
			float scree = smoothstep(0.20, 0.64, mineral) * exposure * outer_safe;
			vec3 soil = mix(
				zone_shoulder(p_tex, zone),
				palette_layer(p_tex.xz / 2.5, 13.0),
				exposure * smoothstep(0.0, 0.10, side_warped) * (1.0 - smoothstep(0.58, 0.94, side_warped))
			);
			vec3 debris = zone_texture(p_tex.xz / 2.0 + terrain_warp(p_tex.xz) * 0.64, 17.0, 2.0, zone);
			vec3 verge_base = mix(mix(soil, debris, scree * smoothstep(0.0, 0.12, side_warped)), cut_rock(p_tex, n, zone), rock);

			// Scalloped gravel-to-grass boundary: tighter on flat verges, pushed back on steep
			// taluds so exposed rock and cut earth remain clearly visible, still 100% grass before side = 0.96.
			float flat_reach = mix(0.12, 0.72, smoothstep(0.18, 0.82, verge_field));
			float talud_push = exposure * 0.34;
			float verge_reach = min(flat_reach + talud_push, 0.88);
			float height_bias = (cover_luma_ref - luma_rec709(verge_base)) * 0.22;
			float edge_delta = side - verge_reach + (tuft_bite - 0.5) * 0.15 * inner_pin + height_bias * inner_pin;
			float grass = smoothstep(-0.085, 0.085, edge_delta) * inner_pin;
			grass = max(grass, smoothstep(0.86, 0.97, side));
			grass_surface_mask = grass;
			ALBEDO = mix(verge_base, cover, grass);
		} else {
			float exposed;
			ALBEDO = dem_slope(cover, p, n, fp, exposed);
			grass_surface_mask = 1.0 - exposed;
		}
	}

	ALBEDO *= terrain_macro_tone(p_tex.xz);
	if (terrain_mode != 2 && painted_tufts_enabled && grass_surface_mask > 0.01) {
		float cam_dist_m = length(VERTEX);
		if (cam_dist_m < painted_tuft_fade_m.y) {
			vec4 gis_near = grass_coverage(p_tex);
			vec3 gis_w = mix(vec3(smoothstep(0.24, 0.72, patch), 0.06, 0.18), gis_near.rgb, gis_near.a);
			ALBEDO = apply_near_painted_tufts(ALBEDO, p_tex, n, grass_surface_mask, cam_dist_m, grass_gis_bounds, gis_w);
		}
	}
	float road_roughness = 0.95;
	float road_specular = 0.0;
	vec3 road_emission = vec3(0.0);

	if (terrain_mode == 1) {
		float seam_pin = smoothstep(0.0, 0.05, side_raw);
		// Spill asphalt's pale gravel edge seamlessly across the Road -> Terrain_Dirt seam with a compact natural fringe.
		if (shoulder_is_asphalt_road) {
			float pebble_grain = simplex_noise2(p_tex.xz * 3.2 + vec2(9.1, 27.3));
			vec3 gravel_stone = palette_layer(p_tex.xz / 1.8 + terrain_warp(p_tex.xz) * 0.35, 17.0);
			float stone_luma = luma_rec709(gravel_stone);
			float stone_mod = clamp(0.76 + (stone_luma - 0.20) * 1.35 + (pebble_grain - 0.5) * 0.28, 0.68, 1.32);
			vec3 pale_gravel = vec3(0.138, 0.116, 0.090) * stone_mod;
			float spill_reach = mix(0.04, 0.21, smoothstep(0.18, 0.82, verge_field));
			float spill_pos = side_raw + ((tuft_bite - 0.5) * 0.08 + (cover_luma_ref - 0.38) * 0.08) * seam_pin;
			float spill_mask = (1.0 - smoothstep(spill_reach * 0.35, spill_reach, spill_pos)) * outer_safe;
			ALBEDO = mix(ALBEDO, pale_gravel, spill_mask);
		}
		// Continue procedural road-edge loose gravel, snow, mud, and moisture organically across the outer shoulder.
		if (procedural_surface_enabled) {
			vec3 edge_proc = proc_sample_surface(UV2.y, shoulder_edge_uv_x);
			vec2 edge_loose_mud = proc_sample_loose_gravel_and_mud(UV2.y, shoulder_edge_uv_x, edge_proc.y);
			float mud_vis = 0.0;
			if (!shoulder_is_asphalt_road && edge_loose_mud.x > 0.001) {
				// Compact, irregular fringe outside the road edge (~15% tighter), locked to 1.0 at side_raw == 0.0.
				float loose_reach = mix(0.04, 0.185, smoothstep(0.18, 0.82, verge_field));
				float loose_pos = side_raw + ((tuft_bite - 0.5) * 0.07 + (cover_luma_ref - 0.38) * 0.06) * seam_pin;
				float loose_out = (1.0 - smoothstep(loose_reach * 0.25, loose_reach, loose_pos)) * outer_safe;
				float dry_loose = clamp((edge_loose_mud.x - edge_loose_mud.y) * loose_gravel_scale * loose_out, 0.0, 1.0);
				if (dry_loose > 0.001) {
					vec3 damaged_surface = proc_dry_loose_gravel(p, zone, 0.0);
					ALBEDO = mix(ALBEDO, damaged_surface, dry_loose * 0.88);
				}
				float mud_reach = mix(0.05, 0.24, smoothstep(0.18, 0.82, verge_field));
				float mud_pos = side_raw + ((tuft_bite - 0.5) * 0.09 + (cover_luma_ref - 0.38) * 0.07) * seam_pin;
				float mud_out = (1.0 - smoothstep(mud_reach * 0.20, mud_reach, mud_pos)) * outer_safe;
				mud_vis = clamp(edge_loose_mud.y * loose_gravel_scale * mud_out, 0.0, 1.0);
				if (mud_vis > 0.001) {
					vec3 mud_tint = mix(vec3(0.24, 0.15, 0.10), vec3(0.35, 0.22, 0.14), fine);
					ALBEDO = mix(ALBEDO, mix(ALBEDO * vec3(0.50, 0.40, 0.30), mud_tint, 0.72), mud_vis * 0.92);
					road_roughness = mix(road_roughness, 0.58, mud_vis * 0.65);
				}
			}
			// Always feather road-edge wetness and subtle sky sheen smoothly outward so wet weather
			// never produces a linear seam at the road boundary.
			if (edge_proc.x > 0.01) {
				float wet_reach = mix(0.04, 0.20, smoothstep(0.18, 0.82, verge_field));
				float wet_pos = side_raw + ((tuft_bite - 0.5) * 0.08 + (cover_luma_ref - 0.38) * 0.06) * seam_pin;
				float wet_out = (1.0 - smoothstep(wet_reach * 0.18, wet_reach, wet_pos)) * outer_safe * edge_proc.x;
				ALBEDO *= 1.0 - wet_out * mix(0.22, 0.12, mud_vis);
				road_roughness = mix(road_roughness, 0.68, wet_out * 0.65);
				float grazing = 1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0);
				road_emission = proc_horizon_color * (wet_out * grazing * grazing * 0.04);
			}
			float edge_snow = shoulder_is_asphalt_road
				? clamp(edge_proc.y * 0.90, 0.0, 1.0)
				: clamp(smoothstep(0.0, 0.68, edge_proc.y) * 0.94, 0.0, 1.0);
			if (edge_snow > 0.001) {
				float snow_reach = min(mix(0.10, 0.52, smoothstep(0.16, 0.82, verge_field)) + edge_proc.y * 0.12, 0.74);
				float snow_pos = side_raw + ((tuft_bite - 0.5) * 0.12 + (cover_luma_ref - 0.38) * 0.12) * seam_pin;
				float snow_out = (1.0 - smoothstep(snow_reach * 0.22, snow_reach, snow_pos)) * outer_safe;
				float shoulder_snow = clamp(edge_snow * snow_out, 0.0, 1.0);
				vec3 snow_col = shoulder_is_asphalt_road
					? mix(vec3(0.76, 0.80, 0.84), vec3(0.92, 0.94, 0.97), fine)
					: mix(vec3(0.76, 0.79, 0.82), vec3(0.88, 0.90, 0.92), fine);
				ALBEDO = mix(ALBEDO, snow_col, shoulder_snow);
				road_roughness = mix(road_roughness, 0.96, shoulder_snow);
			}
		}
	}

	if (terrain_mode == 2 && procedural_surface_enabled) {
		vec3 proc = proc_sample_surface(UV2.y, UV.x);
		vec2 loose_mud = proc_sample_loose_gravel_and_mud(UV2.y, UV.x, proc.y);
		float loose_cov = loose_mud.x * loose_gravel_scale;
		float mud_factor = loose_mud.y * loose_gravel_scale;
		float dry_clay_cov = clamp(loose_cov - mud_factor, 0.0, 1.0);

		float local_wetness = proc.x;
		float tracks = 0.0;
		float micro_cavity = clamp(1.0 - fine, 0.0, 1.0);
		proc_transverse_water_distribution(
			UV2.y,
			UV.x,
			p.xz,
			n,
			proc.x,
			0.48,
			local_wetness,
			tracks,
			micro_cavity
		);

		float edge_breakup = value_noise2_sin(p.xz * 0.38 + vec2(13.1, 7.7));
		float fine_pebble = value_noise2_sin(p.xz * 3.6 + vec2(5.2, 19.4));
		float micro_sand = value_noise2_sin(p.xz * 9.2 + vec2(21.7, 3.1));
		float inner_edge_weight = smoothstep(0.0, 0.35, loose_cov) * (1.0 - smoothstep(0.65, 1.0, loose_cov));
		float broken_mask = clamp(
			loose_cov + ((edge_breakup - 0.5) * 0.14 + (fine_pebble - 0.5) * 0.08) * inner_edge_weight,
			0.0,
			1.0
		);
		float damage_vis = smoothstep(0.10, 0.72, broken_mask) * smoothstep(0.0, 0.04, loose_cov);
		float dry_damage_vis = clamp(damage_vis * (1.0 - mud_factor), 0.0, 1.0);
		float fracture_rim = smoothstep(0.04, 0.28, damage_vis) * (1.0 - smoothstep(0.42, 0.78, damage_vis));

		vec3 damaged_surface = proc_dry_loose_gravel(p, zone, tracks);
		ALBEDO *= mix(1.0, 0.86, fracture_rim * (1.0 - mud_factor * 0.5) * 0.55);
		ALBEDO = mix(ALBEDO, damaged_surface, dry_damage_vis * 0.88);

		float mud_vis = clamp(mud_factor * mix(0.82, 1.12, damage_vis), 0.0, 1.0);
		vec3 mud_paste_tint = mix(vec3(0.24, 0.15, 0.10), vec3(0.35, 0.22, 0.14), tracks * 0.5 + fine * 0.5);
		ALBEDO = mix(ALBEDO, mix(ALBEDO * vec3(0.50, 0.40, 0.30), mud_paste_tint, 0.72), mud_vis * 0.92);

		float emergent_stones = smoothstep(0.54, 0.80, fine) * (1.0 - tracks * 0.45) * (1.0 - mud_factor * 0.82);
		float effective_film_wet = clamp(max(local_wetness * (1.0 - emergent_stones * 0.50), mud_factor * 0.65), 0.0, 1.0);
		vec4 wet_opt = proc_wet_surface_optics(
			effective_film_wet,
			mix(0.95, 0.985, dry_clay_cov),
			mix(0.58, 0.48, mud_factor),
			mix(0.24, 0.30, mud_factor),
			micro_cavity,
			tracks,
			dot(NORMAL, VIEW)
		);
		float snow_vis = smoothstep(0.0, 0.68, proc.y) * 0.94;
		float snow_suppress = 1.0 - snow_vis * 0.95;
		float sheen_w = wet_opt.w * 0.65 * snow_suppress * (1.0 - emergent_stones * 0.60);
		vec3 gravel_lit = ALBEDO * mix(wet_opt.x, 1.0, emergent_stones * 0.40);
		vec3 snow_patch = mix(vec3(0.76, 0.79, 0.82), vec3(0.88, 0.90, 0.92), fine);
		gravel_lit = mix(gravel_lit, snow_patch, snow_vis);
		ALBEDO = gravel_lit;
		road_emission = proc_horizon_color * sheen_w;
		road_roughness = mix(wet_opt.y, 0.96, snow_vis);
		road_specular = wet_opt.z * 0.65 * snow_suppress * (1.0 - emergent_stones * 0.50) * (1.0 - dry_clay_cov * 0.45);
	} else if (terrain_mode != 2) {
		float ditch = terrain_mode == 1 ? 1.0 - smoothstep(0.24, 0.73, UV2.x) : 0.0;
		ALBEDO = ticlio_winter_ground(ALBEDO, world_point, n, length(VERTEX), ditch);
	}

	EMISSION = road_emission;
	ROUGHNESS = road_roughness;
	SPECULAR = road_specular;
}
