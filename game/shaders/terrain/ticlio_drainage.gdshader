shader_type spatial;

#include "res://shaders/lib/retro/psx_projection.gdshaderinc"

uniform sampler2D drainage_texture : source_color, filter_nearest_mipmap_anisotropic, repeat_enable;
uniform vec4 tint : source_color = vec4(0.84, 0.82, 0.79, 1.0);

void vertex() {
	vec4 view_position = MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	vec4 clip = PROJECTION_MATRIX * view_position;
	POSITION = psx_snap_clip_range(clip, 0.5, 2.0);
}

void fragment() {
	ALBEDO = texture(drainage_texture, UV).rgb * tint.rgb;
	ROUGHNESS = 0.95;
}
