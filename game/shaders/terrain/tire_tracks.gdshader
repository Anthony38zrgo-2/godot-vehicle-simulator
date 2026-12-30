shader_type spatial;
render_mode unshaded, blend_mul, depth_draw_never, cull_disabled;

// Multiplicative tire track ribbons with asymmetric gravel tread blocks, asphalt grooves,
// age fading, and optional PS1 ordered-dither quantization.

#include "res://shaders/lib/retro/dither_quantize_fn.gdshaderinc"
#include "res://shaders/lib/math/hash_noise.gdshaderinc"

uniform float track_time = 0.0;
uniform float track_opacity_scale : hint_range(0.0, 1.0) = 0.55;
uniform bool psx_enabled = true;
uniform int psx_shade_levels : hint_range(2, 16) = 4;
uniform float psx_dither_strength : hint_range(0.0, 2.0) = 1.05;
uniform float psx_dither_scale : hint_range(1.0, 4.0) = 2.0;

float tread_blocks(vec2 uv) {
	float column = floor(uv.x * 5.0);
	float across = abs(fract(uv.x * 5.0) - 0.5);
	float row = uv.y + mod(column, 2.0) * 0.5 + abs(uv.x - 0.5) * 0.9;
	float along = abs(fract(row) - 0.5);
	float aa_x = min(fwidth(uv.x) * 5.0, 0.20);
	float aa_y = min(fwidth(uv.y), 0.20);
	float across_block = 1.0 - smoothstep(0.36 - aa_x, 0.37 + aa_x, across);
	float along_block = 1.0 - smoothstep(0.30 - aa_y, 0.31 + aa_y, along + across * 0.18);
	return across_block * along_block;
}

void fragment() {
	float life = abs(UV2.y);
	float age = track_time - UV2.x;
	float fade = 1.0 - smoothstep(life * 0.25, life, age);
	float edge = smoothstep(0.0, 0.10, UV.x) * (1.0 - smoothstep(0.90, 1.0, UV.x));
	float asphalt = step(UV2.y, 0.0);
	float grooves = smoothstep(0.04, 0.18, abs(fract(UV.x * 4.0) - 0.5));
	float blocks = mix(tread_blocks(UV), grooves, asphalt);
	float smear = COLOR.b;
	float print_mask = mix(blocks, 0.72, smear);
	float ridge = (1.0 - smoothstep(0.02, 0.095, min(UV.x, 1.0 - UV.x))) * edge;
	float opacity = COLOR.g * fade * track_opacity_scale;
	float shade = 1.0 - (1.0 - COLOR.r) * opacity * edge * print_mask;
	shade += ridge * COLOR.a * opacity * 0.20 * (1.0 - smear * 0.5);
	if (psx_enabled) {
		shade = psx_quantize_scalar(shade, FRAGCOORD.xy, psx_shade_levels, psx_dither_strength, psx_dither_scale);
	}
	// Dry surface codes from RallyTireTracks. Snow and ice retain their own relief.
	bool gravel = abs(COLOR.a - 0.2) < 0.02;
	bool sand = abs(COLOR.a - 0.4) < 0.02;
	bool grass = abs(COLOR.a - 0.8) < 0.02;
	bool dirt = abs(COLOR.a - 0.65) < 0.02;
	if (asphalt < 0.5 && (gravel || sand || grass || dirt)) {
		// Keep the grain attached to the tread, even when the camera moves.
		float grain = value_noise2(UV * (grass ? vec2(10.0, 2.0) : vec2(6.0, 7.0)));
		float margin = min(UV.x, 1.0 - UV.x);
		float soft_edge = smoothstep(0.0, sand ? 0.19 : 0.08 + grain * 0.14, margin);
		float contact = mix(print_mask, 0.78, sand ? 0.60 : 0.22);
		float lift = 0.0;
		vec3 absorption;
		if (gravel) {
			absorption = vec3(0.16, 0.21, 0.26);
			contact *= smoothstep(0.12, 0.54, grain);
			lift = 0.12 * smoothstep(0.72, 0.94, grain);
		} else if (sand) {
			absorption = vec3(0.13, 0.21, 0.33);
			contact *= mix(0.85, 1.0, grain) * smoothstep(0.04, 0.31, margin);
			lift = 0.16 * (1.0 - smoothstep(0.05, 0.17, margin)) * edge;
		} else if (dirt) {
			absorption = vec3(0.17, 0.25, 0.32);
			contact = mix(contact, 0.72, 0.30) * mix(0.65, 1.0, grain);
		} else {
			absorption = vec3(0.25, 0.15, 0.32);
			contact *= mix(0.35, 1.0, grain);
		}
		// Dither the imprint before scaling, so a faint mark fades to neutral.
		if (psx_enabled) {
			float quantized = psx_quantize_scalar(contact, FRAGCOORD.xy, psx_shade_levels, psx_dither_strength * 0.4, psx_dither_scale);
			contact = mix(contact, quantized, 0.25);
		}
		ALBEDO = max(vec3(0.0), vec3(1.0) + 5.0 * opacity * (vec3(lift) - absorption * contact * soft_edge));
#if CURRENT_RENDERER == RENDERER_MOBILE
		// Forward Mobile scales unshaded output by 0.5 before multiplicative blending.
		ALBEDO *= 2.0;
#endif
	} else {
		ALBEDO = vec3(shade);
	}
	ALPHA = 1.0;
}
