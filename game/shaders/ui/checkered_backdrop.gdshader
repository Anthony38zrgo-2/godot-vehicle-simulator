shader_type canvas_item;
render_mode unshaded;

uniform bool right_corner;
uniform float angle;
uniform float cell_size;
uniform float softness;
uniform vec2 extent;

void fragment() {
	vec2 uv = UV;
	if (right_corner) {
		uv = vec2(1.0) - uv;
	}
	vec2 pos = uv * extent;
	float c = cos(angle);
	float s = sin(angle);
	vec2 grid = mat2(vec2(c, -s), vec2(s, c)) * pos / cell_size;
	grid += right_corner ? vec2(0.3, 0.15) : vec2(0.12, 0.35);
	// Smooth both edges of each square without sampling a blur texture.
	vec2 wave = sin(PI * grid);
	float edge = min(1.0, PI * softness / cell_size);
	vec2 band = smoothstep(vec2(-edge), vec2(edge), wave);
	float checks = mix(1.0 - band.x, band.x, band.y);
	float fade = 1.0 - smoothstep(0.05, 1.0, length(uv));
	COLOR.a *= (right_corner ? 1.0 - checks : checks) * fade;
}
