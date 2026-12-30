shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never;
#include "res://shaders/lib/atmosphere/global_env_uniforms.gdshaderinc"
#include "res://shaders/lib/vehicle/paint_reflection.gdshaderinc"
uniform sampler2D atlas : source_color, filter_nearest;

void fragment() {
	// Kadett 1024px atlas: doors, rear panel, roof and bonnet only.
	vec2 p = fract(UV) * 1024.0;
	bool panel = p.y < 200.0 || p.y > 830.0 ||
		(p.x < 325.0 && p.y < 402.0) ||
		(p.x > 360.0 && p.x < 665.0) ||
		(p.x > 665.0 && p.y < 509.0 && (p.y > 252.0 || p.x < 678.0));
	vec3 paint = texture(atlas, UV).rgb;
	if (!panel || max(paint.r, max(paint.g, paint.b)) < 0.015) discard;
	vec3 n = normalize(NORMAL);
	vec3 r = mat3(INV_VIEW_MATRIX) * reflect(-VIEW, n);
	ALBEDO = paint_reflection(r, dot(n, VIEW), paint);
}
