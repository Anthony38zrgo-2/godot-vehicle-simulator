shader_type canvas_item;
render_mode unshaded;

uniform vec2 center;
uniform float radius;
uniform float chrome;
uniform float cell_size;
uniform float angle;
varying vec2 pos;

void vertex() {
	pos = VERTEX - center;
}

void fragment() {
	float r = length(pos);
	float d = r - radius;
	if (d > -1.0) {
		// Three bevels facing a fixed soft light above the instrument.
		float light = dot(pos / max(r, 1.0), vec2(-0.6, -0.8));
		float reflection = 0.5 + 0.38 * light + 0.12 * cos(13.0 * light);
		float bevel = mix(reflection, 1.0 - reflection, smoothstep(1.1, 2.1, d));
		float ridge = 1.0 - smoothstep(0.0, 0.8, abs(d - 0.45));
		vec3 metal = mix(vec3(0.11, 0.13, 0.16), vec3(0.82, 0.87, 0.94), bevel);
		metal = mix(metal, vec3(0.96, 0.98, 1.0), ridge * 0.8);
		metal *= 1.0 - 0.82 * smoothstep(2.5, 3.6, d);
		COLOR = vec4(metal, chrome * smoothstep(-1.0, 0.0, d) * (1.0 - smoothstep(3.6, 4.6, d)));
	} else {
		float c = cos(angle);
		float s = sin(angle);
		vec2 wave = sin(mat2(vec2(c, -s), vec2(s, c)) * pos * PI / cell_size);
		vec2 bands = smoothstep(vec2(-0.56), vec2(0.56), wave);
		float checks = mix(1.0 - bands.x, bands.x, bands.y);
		float face = (1.0 - smoothstep(56.0, 70.0, r)) *
			(1.0 - smoothstep(12.0, 59.0, length(pos + vec2(38.0, 35.0))));
		float speed = (1.0 - smoothstep(96.0, 111.0, r)) *
			(1.0 - smoothstep(8.0, 55.0, length(pos - vec2(77.0, 53.0))));
		COLOR.a *= checks * max(face, speed);
	}
}
