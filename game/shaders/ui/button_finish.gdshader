shader_type canvas_item;
render_mode unshaded;

uniform vec2 extent;
uniform float strength = 0.8;
uniform float hover_amount = 0.0;
uniform bool depressed = false;
uniform bool focused = false;
uniform bool inactive = false;
uniform vec4 upper : source_color;
uniform vec4 middle : source_color;
uniform vec4 lower : source_color;
uniform vec4 hover_edge : source_color;
varying vec2 local_pos;

void vertex() {
	local_pos = VERTEX;
	// Flat styleboxes use the white pixel. Only move textured glyphs and icons.
	if (depressed && TEXTURE_PIXEL_SIZE.x < 1.0) {
		VERTEX.y += 1.0;
	}
}

void fragment() {
	if (TEXTURE_PIXEL_SIZE.x == 1.0 && TEXTURE_PIXEL_SIZE.y == 1.0) {
		vec2 d = min(local_pos, extent - local_pos);
		float edge = min(d.x, d.y);
		float y = clamp(local_pos.y / max(extent.y, 1.0), 0.0, 1.0);
		float t = depressed ? 1.0 - y : y;
		float hover = inactive ? 0.0 : hover_amount;
		vec3 ramp = mix(upper.rgb, middle.rgb, smoothstep(0.0, 0.5, t));
		ramp = mix(ramp, lower.rgb, smoothstep(0.5, 1.0, t));
		float rim = focused ? 2.0 : 1.0;
		if (edge >= rim) {
			float shine = (1.0 - smoothstep(0.36, 0.44, y)) * (depressed ? 0.0 : 0.09);
			float lip = (1.0 - smoothstep(rim, rim + 1.2, edge)) * (t < 0.5 ? 0.17 : -0.12);
			float shadow = depressed ? 0.0 : 0.16 * smoothstep(extent.y - 3.0, extent.y - 1.0, local_pos.y);
			vec3 body = mix(COLOR.rgb, ramp, strength);
			body *= 1.0 - strength * shadow;
			body += strength * (shine + lip + hover * 0.08);
			COLOR.rgb = depressed ? body * 0.86 : body;
		} else if (!focused) {
			COLOR.rgb = mix(COLOR.rgb, hover_edge.rgb, hover);
			COLOR.a = max(COLOR.a, hover);
		}
	}
}
