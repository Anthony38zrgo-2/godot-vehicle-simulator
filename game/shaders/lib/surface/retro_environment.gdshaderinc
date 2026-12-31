uniform sampler2D paint_env_map : source_color, filter_linear, repeat_enable;

// World-space panorama shared by paint and wet roads.
vec3 retro_environment(vec3 r, float rain) {
	float azimuth = atan(r.z, r.x + 0.00001) * 0.15915494;
	vec2 uv = vec2(azimuth, 0.5 - r.y * 0.49);
	vec3 env = texture(paint_env_map, uv).rgb;
	vec3 sky = mix(rally_ambient_color, rally_sky_horizon, 0.55);
	vec3 tint = mix(rally_haze_color, sky, smoothstep(-0.2, 0.25, r.y));
	env *= clamp(tint * 1.8, vec3(0.05), vec3(1.25));
	env = mix(env, vec3(dot(env, vec3(0.3, 0.59, 0.11))), rain);
	float peak = max(max(env.r, env.g), env.b);
	float band = floor(clamp(peak, 0.0, 1.0) * 4.0 + 0.5) * 0.25;
	env *= band / max(peak, 0.001);
	return env;
}
