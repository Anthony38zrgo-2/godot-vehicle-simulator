shader_type spatial;
// Camino B (recomendado para estética PSX con sombras y sin errores de ordenamiento): opaco.
// Si psx_eval_stylized_glass() usa hint_screen_texture internamente, cambia esta línea por:
// render_mode blend_mix, depth_prepass_alpha, cull_back;
render_mode cull_back;

// --- Texturas base ---
// Sin filtrado anisotrópico para no emborronar la máscara del marco en ángulos rasantes.
uniform sampler2D glass_texture : source_color, filter_linear_mipmap, repeat_disable;
// R: líneas de grieta, G: halo de impacto, B: desplazamiento de astillas (0.5 = neutro)
uniform sampler2D crack_texture : filter_linear_mipmap, repeat_disable, hint_default_black;
// Opcional (Camino B): silueta de habitáculo/salpicadero para falso parallax sin transparencia
uniform sampler2D interior_texture : source_color, filter_linear_mipmap, repeat_disable, hint_default_black;

group_uniforms gameplay_state;
uniform float crack_amount : hint_range(0.0, 1.0) = 0.0;
uniform float rain_intensity : hint_range(0.0, 1.0) = 0.0;
uniform float car_speed_mps : hint_range(0.0, 80.0) = 0.0;
uniform float rain_scroll = 0.0;
uniform float wiper_clear_strength : hint_range(0.0, 1.0) = 0.0;
group_uniforms;

group_uniforms shape_definition;
// false = curvas nítidas por fwidth (recomendado con alfa suavizado/SDF)
// true  = borde pixelado estable alineado a texel_grid (recomendado con alfa duro)
uniform bool use_texel_grid_mask = false;
uniform vec2 texel_grid = vec2(128.0, 64.0);
uniform float frame_cutoff : hint_range(0.1, 0.9) = 0.55;
uniform float inner_bevel_width : hint_range(0.0, 0.25) = 0.08;
// Mantén en 0.0 para evitar grietas contra los pilares A del chasis.
// Sube hacia 0.85 solo si el borde del cristal está cubierto por un marco geométrico opaco.
uniform float border_snap_keep : hint_range(0.0, 1.0) = 0.0;
group_uniforms;

group_uniforms stylized_glass;
uniform vec3 interior_color : source_color = vec3(0.015, 0.02, 0.03);
// Sustituir o sincronizar desde GDScript / global_env_uniforms según hora del día
uniform vec3 sky_tint : source_color = vec3(0.55, 0.68, 0.84);
uniform float interior_parallax : hint_range(0.0, 0.20) = 0.0;
uniform float fresnel_power : hint_range(1.0, 6.0) = 2.8;
uniform float fresnel_bands : hint_range(2.0, 8.0) = 4.0;
uniform float fresnel_strength : hint_range(0.0, 1.0) = 0.40;
uniform float streak_strength : hint_range(0.0, 1.0) = 0.28;
uniform float sunstrip_strength : hint_range(0.0, 1.0) = 0.28;
uniform float glass_roughness : hint_range(0.04, 0.45) = 0.14;
uniform float glass_specular : hint_range(0.0, 1.0) = 0.65;
// Desactiva si tu viewport ya aplica cuantización de 15 bits en postproceso
uniform bool enable_15bit_quantize = true;
group_uniforms;

group_uniforms rain_settings;
// Activa si la malla tiene UV2 uniforme por ventana (elimina heurísticos de normales)
uniform bool use_uv2_rain = false;
uniform float droplet_scale : hint_range(0.5, 2.0) = 1.0;
uniform float drop_normal_strength : hint_range(0.0, 1.0) = 0.30;
uniform float rain_lod_end : hint_range(4.0, 60.0) = 24.0;
group_uniforms;

#include "res://shaders/lib/atmosphere/global_env_uniforms.gdshaderinc"
#include "res://shaders/lib/math/hash_noise.gdshaderinc"
#include "res://shaders/lib/math/coordinates.gdshaderinc"
#include "res://shaders/lib/retro/dither_quantize_fn.gdshaderinc"
#include "res://shaders/lib/retro/psx_projection.gdshaderinc"
#include "res://shaders/lib/vehicle/psx_glass_stylized.gdshaderinc"
#include "res://shaders/lib/vehicle/glass_droplets.gdshaderinc"

varying float v_border;

// Prefijo glass_ para evitar colisiones con símbolos de dither_quantize_fn.gdshaderinc
float glass_bayer2(vec2 p) {
	p = floor(p);
	return fract(p.x * 0.5 + p.y * p.y * 0.75);
}

float glass_bayer4(vec2 p) {
	return glass_bayer2(p * 0.5) * 0.25 + glass_bayer2(p);
}

vec3 to_srgb_approx(vec3 c) {
	return pow(max(c, vec3(0.0)), vec3(1.0 / 2.2));
}

vec3 to_linear_approx(vec3 c) {
	return pow(max(c, vec3(0.0)), vec3(2.2));
}

void vertex() {
	// Reutilizamos los varyings ya declarados en psx_glass_stylized.gdshaderinc
	v_glass_local_pos = VERTEX;
	v_glass_local_normal = NORMAL;
	// COLOR.r = 1.0 en vértices del perímetro (solo tiene efecto si border_snap_keep > 0)
	v_border = COLOR.r;

	vec4 clip = PROJECTION_MATRIX * MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	vec4 psx_pack = psx_affine_pack(clip, UV, 0.25, 1.25);
	v_psx_uv_over_w = psx_pack.xy;
	v_psx_w = psx_pack.z;
	v_psx_affine_weight = psx_pack.w;

	vec4 snapped = psx_snap_clip_range(clip, 0.25, 1.25);
	POSITION = mix(snapped, clip, v_border * border_snap_keep);
}

void fragment() {
	// -----------------------------------------------------------------
	// 1) SILUETA Y MARCO: UV perspectiva-correcta (sin warp afín)
	// -----------------------------------------------------------------
	vec2 uv_dx = dFdx(UV);
	vec2 uv_dy = dFdy(UV);
	vec4 glass;
	float is_frame;

	if (use_texel_grid_mask) {
		// Borde pixelado estable alineado a la rejilla de téxeles con mipmaps válidos
		vec2 shape_uv = (floor(UV * texel_grid) + 0.5) / texel_grid;
		glass = textureGrad(glass_texture, shape_uv, uv_dx, uv_dy);
		is_frame = step(frame_cutoff, glass.a);
	} else {
		// Borde automotriz definido y antialiasado a ~1 px en pantalla
		glass = textureGrad(glass_texture, UV, uv_dx, uv_dy);
		float m_aa = max(fwidth(glass.a) * 1.15, 0.005);
		is_frame = smoothstep(frame_cutoff - m_aa, frame_cutoff + m_aa, glass.a);
	}

	float glass_mask = 1.0 - is_frame;
	// Sombra de encaje interior junto a la goma del marco
	float inner_seal = (inner_bevel_width > 0.001)
		? smoothstep(frame_cutoff - inner_bevel_width, frame_cutoff, glass.a) * glass_mask
		: 0.0;

	// -----------------------------------------------------------------
	// 2) INTERIOR PSX: el warp afín vive únicamente dentro del cristal
	// -----------------------------------------------------------------
	vec2 fx_uv = psx_resolve_uv(UV);

	// -----------------------------------------------------------------
	// 3) LLUVIA CON LOD POR DISTANCIA Y PROYECCIÓN SIN COSTURAS
	// -----------------------------------------------------------------
	float view_dist = length(VERTEX);
	float rain = rain_intensity * (1.0 - smoothstep(rain_lod_end * 0.6, rain_lod_end, view_dist));

	vec2 lens_normal = vec2(0.0);
	float coverage = 0.0;
	vec3 rim_glint = vec3(0.0);

	if (rain > 0.005 && glass_mask > 0.02) {
		vec3 abs_n = abs(normalize(v_glass_local_normal));
		float side_w = smoothstep(0.35, 0.60, abs_n.x);

		vec2 win_pos;
		if (use_uv2_rain) {
			win_pos = UV2;
		} else {
			vec2 front_uv = vec2(v_glass_local_pos.x, v_glass_local_pos.y * 0.61 + abs(v_glass_local_pos.z) * 0.79);
			vec2 side_uv = vec2(v_glass_local_pos.z, v_glass_local_pos.y);
			win_pos = mix(front_uv, side_uv, side_w);
		}

		// Máscara opcional de arco de limpiaparabrisas (solo en cristal delantero/trasero)
		float wiper_clear = 0.0;
		if (wiper_clear_strength > 0.001 && side_w < 0.5) {
			float d_left = length((UV - vec2(0.30, 0.96)) * vec2(1.0, 1.35));
			float d_right = length((UV - vec2(0.72, 0.96)) * vec2(1.0, 1.35));
			float arc_mask = max(
				smoothstep(0.76, 0.70, d_left) * smoothstep(0.14, 0.20, d_left),
				smoothstep(0.76, 0.70, d_right) * smoothstep(0.14, 0.20, d_right)
			);
			wiper_clear = arc_mask * wiper_clear_strength * (1.0 - side_w);
		}

		float local_rain = rain * (1.0 - wiper_clear * 0.85);
		float speed_norm = clamp(car_speed_mps / 28.0, 0.0, 1.5);
		float total_scroll = rain_scroll * 14.0 + TIME * 0.45;

		// Frecuencias ligeramente más legibles para baja resolución (ajustables con droplet_scale)
		vec3 p1 = ext_persistent_droplets(win_pos, 46.0 * droplet_scale, local_rain * 0.86, 0.9455, 0.3256, 1.0);
		vec3 s1 = ext_sliding_droplets(win_pos, 36.0 * droplet_scale, total_scroll, local_rain * 0.78, speed_norm, 0.9816, 0.1908, 3.0);

		lens_normal = (p1.xy + s1.xy * 0.90) * glass_mask;
		coverage = clamp(max(p1.z, s1.z), 0.0, 1.0) * glass_mask;

		float steepness = clamp(length(lens_normal), 0.0, 1.0);
		float rim_ring = smoothstep(0.50, 0.82, steepness);
		vec2 n_dir = lens_normal / max(steepness, 0.0001);
		float sky_catch = smoothstep(0.52, 0.92, dot(n_dir, normalize(vec2(0.2, 0.98))));
		rim_glint = mix(sky_tint, vec3(1.0), 0.35) * sky_catch * rim_ring * 0.16 * local_rain * glass_mask;
	}

	// -----------------------------------------------------------------
	// 4) PERTURBACIÓN EN ESPACIO TANGENTE REAL (inmediata en fragment)
	// -----------------------------------------------------------------
	vec3 perturbed_n = normalize(
		NORMAL
		- TANGENT * (lens_normal.x * drop_normal_strength * rain)
		- BINORMAL * (lens_normal.y * drop_normal_strength * rain)
	);
	NORMAL = perturbed_n;

	vec4 psx_glass = psx_eval_stylized_glass(
		fx_uv,
		perturbed_n,
		VIEW,
		INV_VIEW_MATRIX,
		FRAGCOORD.xy,
		VIEWPORT_SIZE,
		0.0,
		glass.rgb
	);

	// -----------------------------------------------------------------
	// 5) DEFINICIÓN ÓPTICA: FRESNEL + HORIZONTE + FRANJA MÓVIL + GRIETAS
	// -----------------------------------------------------------------
	float dither = glass_bayer4(FRAGCOORD.xy);

	vec3 ck = (crack_amount > 0.001)
		? textureGrad(crack_texture, UV, uv_dx, uv_dy).rgb
		: vec3(0.0, 0.0, 0.5);

	vec3 world_n = normalize((INV_VIEW_MATRIX * vec4(perturbed_n, 0.0)).xyz);
	vec3 world_v = normalize((INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz);
	vec3 refl_dir = reflect(-world_v, world_n);

	// El canal B de crack_texture desplaza la reflexión por astilla
	float shard_shift = (ck.b - 0.5) * 0.45 * crack_amount * glass_mask;
	refl_dir = normalize(refl_dir + vec3(shard_shift, shard_shift * 0.5, 0.0));

	// Falso parallax del habitáculo (solo activo si interior_parallax > 0)
	vec3 cabin_col = interior_color;
	if (interior_parallax > 0.001 && glass_mask > 0.02) {
		vec3 view_ts = vec3(
			dot(VIEW, TANGENT),
			dot(VIEW, BINORMAL),
			max(dot(VIEW, NORMAL), 0.25)
		);
		vec2 cabin_uv = clamp(UV - (view_ts.xy / view_ts.z) * interior_parallax, vec2(0.0), vec2(1.0));
		cabin_col += textureGrad(interior_texture, cabin_uv, uv_dx, uv_dy).rgb * 0.45;
	}

	// Fresnel cuantizado con tramado Bayer y corte de horizonte definido
	float fres = pow(1.0 - clamp(dot(perturbed_n, VIEW), 0.0, 1.0), fresnel_power);
	float fres_q = floor(fres * fresnel_bands + dither) / fresnel_bands;
	float horizon = smoothstep(-0.04, 0.06, refl_dir.y);
	vec3 band_col = mix(cabin_col, sky_tint, fres_q * (0.35 + 0.65 * horizon));

	// Banda diagonal dinámica ligada al vector de reflexión en espacio mundo
	float diag = fract(dot(refl_dir.xy, vec2(0.72, 1.12)) + refl_dir.z * 0.35);
	float streak_main = smoothstep(0.45, 0.48, diag) * (1.0 - smoothstep(0.54, 0.57, diag));
	float streak_thin = smoothstep(0.60, 0.62, diag) * (1.0 - smoothstep(0.64, 0.66, diag));
	float streak = (streak_main + streak_thin * 0.55) * horizon;
	streak = floor(streak * 2.0 + dither) * 0.5;

	// Banda parasol superior (asume UV.y = 0 en el borde superior del parabrisas)
	float sunstrip = smoothstep(0.18, 0.05, UV.y) * sunstrip_strength;

	vec3 base_glass = psx_glass.rgb * (1.0 - coverage * 0.06) + band_col * fresnel_strength;
	base_glass *= (1.0 - sunstrip * 0.55);
	base_glass *= (1.0 - inner_seal * 0.45);

	vec3 glass_final = base_glass
		+ mix(sky_tint, vec3(1.0), 0.35) * (streak * streak_strength * (0.45 + 0.55 * fres))
		+ rim_glint;

	// Grietas con contorno definido y halo de impacto
	if (crack_amount > 0.001) {
		glass_final = mix(glass_final, vec3(0.85, 0.90, 0.95), ck.r * crack_amount * 0.72);
		glass_final += vec3(0.90) * ck.g * crack_amount * 0.10;
	}

	// -----------------------------------------------------------------
	// 6) CUANTIZACIÓN DE 15 BITS EN ESPACIO sRGB (solo dentro del vidrio)
	// -----------------------------------------------------------------
	if (enable_15bit_quantize) {
		vec3 q_srgb = floor(to_srgb_approx(glass_final) * 31.0 + dither) / 31.0;
		glass_final = to_linear_approx(q_srgb);
	}

	ALBEDO = mix(vec3(0.02), glass.rgb, is_frame);
	EMISSION = mix(glass_final, vec3(0.0), is_frame);
	ROUGHNESS = mix(glass_roughness + coverage * 0.14, 0.65, is_frame);
	SPECULAR = mix(glass_specular * (1.0 - inner_seal), 0.25, is_frame);
}

void light() {
	float ndotl = max(dot(NORMAL, LIGHT), 0.0);
	DIFFUSE_LIGHT += ALBEDO * LIGHT_COLOR * ATTENUATION * ndotl;

	// Destello especular cuantizado de 3 niveles solo sobre la zona de cristal (no en el marco mate)
	float is_glossy = smoothstep(0.50, 0.32, ROUGHNESS);
	vec3 half_vec = normalize(LIGHT + VIEW);
	float spec = pow(max(dot(NORMAL, half_vec), 0.0), 42.0);
	float dither = glass_bayer4(FRAGCOORD.xy);
	float spec_q = floor(spec * 3.0 + dither) / 3.0;

	SPECULAR_LIGHT += LIGHT_COLOR * ATTENUATION * spec_q * 0.65 * is_glossy;
}