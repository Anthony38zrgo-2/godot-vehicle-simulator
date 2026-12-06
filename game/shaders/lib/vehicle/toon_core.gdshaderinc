// Shared stylized toon vehicle surface core (used by vehicle_toon, vehicle_toon_cutout, vehicle_louver).
// Depends on: global_env_uniforms, hash_noise, dither_quantize_fn, psx_projection, base_albedo_contract, dirt_overlay, paint_bands, psx_glass_stylized

#ifdef TOON_ALPHA_CUTOUT
uniform float alpha_cutoff = 0.5;
#endif

group_uniforms toon_shading;
uniform float rim_strength = 0.10;
uniform vec3 rim_color : source_color = vec3(0.82, 0.90, 1.0);
uniform bool use_wheel_livery = false;
uniform sampler2D wheel_livery_mask : filter_linear_mipmap, repeat_disable;
uniform vec4 wheel_livery_color : source_color = vec4(1.0);
uniform float edge_wobble = 0.04;
uniform float wobble_scale = 3.0;
uniform vec3 wobble_anisotropy = vec3(1.0);
uniform bool wobble_in_world = false;
uniform vec3 shade_tint : source_color = vec3(0.67, 0.69, 0.82);
uniform float shadow_tint_floor : hint_range(0.0, 0.6) = 0.25;
uniform bool use_ramp = false;
uniform sampler2D ramp : source_color, filter_linear, repeat_disable, hint_default_white;
uniform float toon_blend : hint_range(0.0, 1.0) = 1.0;
uniform bool crisp_shadows = false;
uniform float crisp_shadow_dither : hint_range(0.0, 1.0) = 0.5;
group_uniforms;

group_uniforms toon_bands;
uniform bool use_height_ramp = false;
// Textura 1xN en sRGB: permite pintar tanto brillo como tinte (asfalto -> horizonte -> cielo) por banda
uniform sampler2D height_ramp : source_color, filter_nearest, repeat_disable, hint_default_white;
uniform float band_light_shift = 0.035;
uniform float band_view_shift : hint_range(0.0, 0.25) = 0.0;
uniform float band_dither : hint_range(0.0, 1.0) = 0.20;
uniform bool baked_bands_directional_only = true;
group_uniforms;

group_uniforms vehicle_reflections;
uniform bool enable_vehicle_reflections = false;
uniform float paint_spec_strength : hint_range(0.0, 1.0) = 0.0;
uniform float paint_spec_threshold : hint_range(0.5, 0.99) = 0.88;
uniform vec3 paint_spec_color : source_color = vec3(1.0, 0.97, 0.90);
uniform float paint_env_strength : hint_range(0.0, 1.0) = 0.0;
uniform sampler2D paint_env_map : source_color, filter_linear, repeat_disable;
uniform sampler2D paint_env_mask : hint_default_white, filter_nearest, repeat_disable;
uniform float paint_env_mask_threshold = 0.30;
group_uniforms;

varying vec3 v_up_view;
varying float v_reflection_dither;
varying float v_body_paint_coverage;
varying float v_painted_edge;
varying float v_dirt_alpha;
varying float v_glass_mask;

void vertex() {
	dirt_position = dirt_local_position(VERTEX);
	v_glass_local_pos = VERTEX;
	v_glass_local_normal = NORMAL;

	vec3 pb = paint_bands_vertex_pack(VERTEX, NORMAL);
	v_body_height = pb.x;
	v_body_surface_up = pb.y;
	v_body_surface_side = pb.z;
	v_up_view = normalize(MODELVIEW_NORMAL_MATRIX * vec3(0.0, 1.0, 0.0));

#ifdef VEHICLE_LOUVER_SLATS
	v_louver_xz = VERTEX.xz;
	v_louver_up_view = v_up_view;
#endif

	if (edge_wobble > 0.001) {
		vec3 wp = wobble_in_world ? (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz : VERTEX;
		v_painted_edge = (value_noise3(wp * wobble_scale * wobble_anisotropy) - 0.5) * edge_wobble;
	} else {
		v_painted_edge = 0.0;
	}

	vec4 clip = PROJECTION_MATRIX * MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	vec2 base_uv = UV * uv_scale + uv_offset;
	vec4 psx_pack = psx_affine_pack(clip, base_uv, 0.25, 1.25);
	v_psx_uv_over_w = psx_pack.xy;
	v_psx_w = psx_pack.z;
	v_psx_affine_weight = psx_pack.w;
	POSITION = glass_full_surface ? clip : psx_snap_clip_range(clip, 0.25, 1.25);
}

void fragment() {
	vec2 base_uv = UV * uv_scale + uv_offset;
	vec2 tex_uv = glass_full_surface ? base_uv : psx_resolve_uv(base_uv);
	vec4 paint = sample_vehicle_albedo(tex_uv, COLOR);
	if (use_wheel_livery) {
		vec2 rim_data = texture(wheel_livery_mask, tex_uv).rg;
		paint.rgb = mix(paint.rgb, wheel_livery_color.rgb * rim_data.g, rim_data.r);
	}

	// Máscaras en el mismo tex_uv que el albedo para que vidrio y pintura nunca se deslicen sobre el chasis con el warp afín PSX
	v_body_paint_coverage = use_banded_body_paint
		? step(0.5, texture(body_paint_mask, tex_uv).r)
		: 0.0;

	// Dither disponible siempre que lo necesiten bandas, reflejos o sombras tramadas
	v_reflection_dither = 0.0;
	if ((v_body_paint_coverage > 0.5 && band_dither > 0.0) || enable_vehicle_reflections || crisp_shadows) {
		v_reflection_dither = reflection_ordered_dither(FRAGCOORD.xy, VIEWPORT_SIZE, psx_snap_resolution);
	}

	vec4 dirt = dirt_sample();
	vec4 glass_res = vec4(0.0);

	// NORMAL permanece física y limpia (el doblez artístico hacia abajo ahora ocurre solo en light())
	if (use_glass_reflection) {
		glass_res = psx_eval_stylized_glass(
			tex_uv,
			NORMAL,
			VIEW,
			INV_VIEW_MATRIX,
			FRAGCOORD.xy,
			VIEWPORT_SIZE,
			v_body_paint_coverage,
			paint.rgb
		);
		dirt.a *= 1.0 - step(0.15, glass_res.a);
	}

	v_dirt_alpha = dirt.a;
	v_glass_mask = glass_res.a;

	vec3 surface_albedo = mix(paint.rgb, dirt.rgb, dirt.a);
	SPECULAR = enable_vehicle_reflections ? 0.5 : 0.0;
	ALBEDO = mix(surface_albedo, vec3(0.0), glass_res.a);

	vec3 total_emission = emission_color * emission_energy;
	if (enable_vehicle_reflections && paint_env_strength > 0.001) {
		float coverage = use_banded_body_paint
			? v_body_paint_coverage
			: step(paint_env_mask_threshold, texture(paint_env_mask, tex_uv).r);
		if (coverage > 0.0) {
			vec3 n = normalize(NORMAL);
			// Reflexión en espacio vista (estilo matcap PSX/Dreamcast): no colapsa al girar 360°
			vec3 refl_view = reflect(-VIEW, n);
			vec2 env_uv = clamp(vec2(0.5 + refl_view.x * 0.45, 0.5 - refl_view.y * 0.48), vec2(0.0), vec2(1.0));
			vec3 streak = texture(paint_env_map, env_uv).rgb;
			float grazing = 1.0 - clamp(dot(n, VIEW), 0.0, 1.0);
			float sheen = paint_env_strength * (0.35 + 0.65 * grazing * grazing);
			total_emission += streak * sheen * smoothstep(-0.30, 0.16, v_body_surface_up);
		}
	}

	total_emission = mix(total_emission, glass_res.rgb, glass_res.a);

#ifdef VEHICLE_LOUVER_SLATS
	// v_glass_local_pos conserva la posición local vec3 (evita el desfase de VERTEX en view space)
	total_emission = louver_emission(v_glass_local_pos);
#endif

	EMISSION = total_emission * (1.0 - dirt.a);

#ifdef TOON_ALPHA_CUTOUT
	ALPHA = paint.a;
	ALPHA_SCISSOR_THRESHOLD = alpha_cutoff;
#endif

	if (use_normal) {
		NORMAL_MAP = texture(normal_texture, tex_uv).rgb;
		NORMAL_MAP_DEPTH = normal_strength;
	}
}

void light() {
	float clean_surface = (1.0 - v_dirt_alpha) * (1.0 - v_glass_mask);

	// Doblez artístico de normal hacia abajo en copia local: respeta NORMAL_MAP y no contamina reflejos
	vec3 up_v = normalize(v_up_view);
	vec3 n = NORMAL;
	if (body_paint_downward_normal > 0.0 && v_body_paint_coverage > 0.0) {
		float side = smoothstep(0.45, 0.75, v_body_surface_side);
		float lower = 1.0 - smoothstep(0.24, 0.28, v_body_height);
		float middle = 1.0 - smoothstep(0.53, 0.58, v_body_height);
		float bias = (0.58 * lower + 0.42 * middle) * side * body_paint_downward_normal * clean_surface;
		n = normalize(NORMAL - up_v * bias);
	}

	float facing = max(dot(n, LIGHT), 0.0);
	float band = smoothstep(0.35, 0.49, facing + v_painted_edge);

	// En direccional mantiene un piso sutil para que shade_tint sea visible; en luces locales recorta a 0
	float shadow_floor = LIGHT_IS_DIRECTIONAL ? shadow_tint_floor : 0.0;
	float edge_fade = mix(shadow_floor, 1.0, smoothstep(0.0, 0.20, facing));

	vec3 diffuse_color;
	if (use_ramp) {
		float ramp_position = clamp(facing + v_painted_edge, 0.0, 1.0);
		diffuse_color = textureLod(ramp, vec2(ramp_position, 0.5), 0.0).rgb * edge_fade;
	} else {
		float diffuse = mix(0.32, 0.90, band) * edge_fade;
		diffuse_color = mix(shade_tint, vec3(1.0), band) * diffuse;
	}

	if (toon_blend < 0.999) {
		float smooth_wrap = clamp(facing * 0.72 + 0.28, 0.0, 1.0);
		vec3 smooth_diffuse = mix(shade_tint, vec3(1.0), smooth_wrap) * mix(0.32, 0.94, facing);
		diffuse_color = mix(smooth_diffuse, diffuse_color, toon_blend);
	}

	float reach = ATTENUATION;
	if (crisp_shadows && LIGHT_IS_DIRECTIONAL) {
		float shadow_thresh = 0.5 + (v_reflection_dither - 0.5) * 0.25 * crisp_shadow_dither;
		reach = step(shadow_thresh, reach);
	}

	// Highlights separados del difuso para conservar su color real sobre pinturas oscuras
	vec3 highlights = vec3(0.0);
	if (enable_vehicle_reflections && rim_strength > 0.001) {
		float rim_term = smoothstep(0.57, 0.87, 1.0 - max(dot(n, VIEW), 0.0)) * band * rim_strength;
		highlights += rim_color * rim_term;
	}

	if (enable_vehicle_reflections && paint_spec_strength > 0.001 && facing > 0.0) {
		vec3 half_vec = normalize(LIGHT + VIEW);
		float ndh = max(dot(n, half_vec), 0.0);
		float dab = smoothstep(
			paint_spec_threshold - 0.03,
			paint_spec_threshold + 0.03,
			ndh + v_painted_edge * 0.22
		);
		highlights += paint_spec_color * (dab * paint_spec_strength * band);
	}

	vec3 diffuse_out = diffuse_color;
	if (v_body_paint_coverage > 0.5
			&& (!baked_bands_directional_only || LIGHT_IS_DIRECTIONAL)) {
		float refl_up = dot(reflect(-VIEW, n), up_v);
		float h = v_body_height + band_light_shift * (facing - 0.52) + refl_up * band_view_shift;
		float hd = h;

		vec3 side_tone;
		if (use_height_ramp) {
			side_tone = textureLod(height_ramp, vec2(clamp(hd, 0.0, 1.0), 0.5), 0.0).rgb;
		} else {
			float fw = max(fwidth(h), 0.010);
			float b1 = smoothstep(0.23 - fw, 0.23 + fw, hd);
			float b2 = smoothstep(0.47 - fw, 0.47 + fw, hd);
			float b3 = smoothstep(0.70 - fw, 0.70 + fw, hd);

			vec3 c0 = shade_tint * 0.24;
			vec3 c1 = mix(shade_tint, vec3(1.0), 0.22) * 0.42;
			vec3 c2 = vec3(0.66);
			vec3 c3 = vec3(0.93, 0.96, 1.0);

			side_tone = mix(c0, c1, b1);
			side_tone = mix(side_tone, c2, b2);
			side_tone = mix(side_tone, c3, b3);
		}

		float upward = smoothstep(0.73, 0.94, v_body_surface_up);
		vec3 top_tone = mix(shade_tint * 0.75, vec3(0.95), facing);
		vec3 band_tone = mix(side_tone, top_tone, upward);

		// Evalúa el color de la banda antes de atenuar la luz.
		float band_luma = dot(band_tone, vec3(0.2126, 0.7152, 0.0722));
		float dark_band_weight = 1.0 - smoothstep(0.20, 0.38, band_luma);
		band_tone = max(vec3(0.0), band_tone + vec3(v_reflection_dither * band_dither * dark_band_weight));

		// Evita que la cara totalmente opuesta al sol brille al 60 %
		float directional_gate = mix(shadow_floor, 1.0, smoothstep(0.0, 0.25, facing));
		vec3 banded_diffuse = band_tone * mix(vec3(1.0), diffuse_color, 0.40 * toon_blend) * directional_gate;

		// Donde hay barro vuelve al difuso mate sin bandas de laca
		diffuse_out = mix(diffuse_color, banded_diffuse, clean_surface);

		if (enable_vehicle_reflections && facing > 0.0) {
			float alignment = max(dot(n, normalize(LIGHT + VIEW)), 0.0);
			float shoulder_light = smoothstep(0.61, 0.82, v_body_height);
			float clearcoat = smoothstep(0.942, 0.967, alignment)
				* smoothstep(0.18, 0.38, facing) * shoulder_light;
			highlights += paint_spec_color * (0.42 * reflection_bands_3(clearcoat, v_reflection_dither));
		}
	}

	DIFFUSE_LIGHT += diffuse_out * reach * LIGHT_COLOR / PI;
	// Atenuados por clean_surface para no pintar reflejos blancos sobre barro o vidrio embebido
	SPECULAR_LIGHT += highlights * clean_surface * reach * LIGHT_COLOR;
}
