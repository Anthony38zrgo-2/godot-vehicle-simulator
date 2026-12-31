#include "res://shaders/lib/surface/retro_environment.gdshaderinc"
uniform float paint_env_strength : hint_range(0.0, 1.0) = 0.06;

// World-space panorama. Keep the horizon stable as the chase camera rolls.
vec3 paint_reflection(vec3 r, float facing, vec3 paint_color) {
	float rain = clamp(rally_rain_intensity, 0.0, 1.0);
	vec3 env = retro_environment(r, rain);
	float edge = 1.0 - clamp(facing, 0.0, 1.0);
	float strength = mix(paint_env_strength, 0.24, edge * edge);
	float flash = smoothstep(0.974, 0.998, dot(r, rally_sun_dir));
	return env * mix(paint_color, vec3(1.0), 0.15) * strength * (1.0 + 0.15 * rain)
		+ rally_sun_color * (0.08 * flash * (1.0 - rain));
}
