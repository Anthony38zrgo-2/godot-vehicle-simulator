shader_type spatial;
render_mode cull_disabled, specular_disabled;

#include "res://shaders/lib/math/coordinates.gdshaderinc"
#include "res://shaders/lib/retro/psx_projection.gdshaderinc"

uniform vec2 grip;
varying float fold;

void vertex() {
	// Same camera-facing frame as the rider, with the pole pivot at the fist.
	MODELVIEW_MATRIX = upright_billboard_y(MODEL_MATRIX, VIEW_MATRIX, MAIN_CAM_INV_VIEW_MATRIX[0].xyz);
	MODELVIEW_NORMAL_MATRIX = mat3(MODELVIEW_MATRIX);
	float phase = TIME * 4.4;
	float angle = 0.16 + 0.60 * sin(phase);
	float u = max(0.0, (UV.x - 0.05) / 0.95);
	float wave = phase * 2.0 - 8.0 * u + UV.y;
	vec2 local = vec2((UV.x - 0.025) * 0.88, 0.92 - UV.y * 1.10);
	local.y += u * (0.072 * sin(wave) - 0.065);
	fold = 1.0 + 0.18 * u * cos(wave);
	VERTEX = vec3(grip + rotate2d(local, cos(angle), -sin(angle)), -0.025 + 0.075 * u * sin(wave));
	POSITION = psx_snap_clip_range(PROJECTION_MATRIX * MODELVIEW_MATRIX * vec4(VERTEX, 1.0), 0.25, 1.25);
}

void fragment() {
	if (UV.x < 0.05) {
		ALBEDO = vec3(0.22, 0.12, 0.054);
	} else {
		if (UV.y > 0.5) { discard; }
		float check = mod(floor((UV.x - 0.05) * 6.0 / 0.95) + floor(UV.y * 8.0), 2.0);
		ALBEDO = mix(vec3(0.018), vec3(0.81, 0.79, 0.72), check) * fold;
	}
}
