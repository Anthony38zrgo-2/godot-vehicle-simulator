shader_type canvas_item;
render_mode unshaded;

uniform sampler2D backdrop : hint_screen_texture, filter_linear_mipmap, repeat_disable;
uniform float blur_lod = 2.8;
uniform float saturation = 0.8;
uniform float sheen = 0.04;
uniform float grain = 0.008;

void fragment() {
	vec3 source = textureLod(backdrop, SCREEN_UV, blur_lod).rgb;
	float luminance = dot(source, vec3(0.2126, 0.7152, 0.0722));
	vec3 smoked = mix(mix(vec3(luminance), source, saturation), COLOR.rgb, COLOR.a);
	float reflection = sheen * pow(1.0 - UV.y, 3.0);
	float noise = fract(52.982 * fract(dot(FRAGCOORD.xy, vec2(0.06711, 0.00584))));
	COLOR = vec4(smoked + reflection * vec3(0.78, 0.9, 1.0) + grain * (noise - 0.5), 1.0);
}
