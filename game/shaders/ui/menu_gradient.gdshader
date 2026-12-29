shader_type canvas_item;
render_mode unshaded;

uniform sampler2D ramp : source_color, filter_linear, repeat_disable;

void fragment() {
	float t = dot(UV, vec2(0.46, 0.54));
	float noise = fract(52.982 * fract(dot(FRAGCOORD.xy, vec2(0.06711, 0.00584))));
	COLOR.rgb = texture(ramp, vec2(t, 0.5)).rgb + (noise - 0.5) / 255.0;
}
