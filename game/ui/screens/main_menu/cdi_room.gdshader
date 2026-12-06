shader_type canvas_item;
render_mode unshaded;

uniform sampler2D video_frame : filter_linear, repeat_disable, hint_default_black;
uniform sampler2D screen_map : filter_linear, repeat_disable;
uniform float glass_aspect = 1.0;
uniform vec4 room_uv_rect = vec4(0.0, 0.0, 1.0, 1.0);

varying vec3 room_light;

void vertex() {
	// Estimate the CRT output on the GPU from the same frame shown on the glass.
	vec3 average_light = vec3(0.0);
	for (int y = 0; y < 4; y++) {
		for (int x = 0; x < 4; x++) {
			vec2 sample_uv = (vec2(float(x), float(y)) + 0.5) / 4.0;
			vec3 sample_rgb = textureLod(video_frame, sample_uv, 0.0).rgb;
			average_light += pow(sample_rgb, vec3(2.2));
		}
	}
	average_light /= 16.0;
	float luminance = dot(average_light, vec3(0.2126, 0.7152, 0.0722));
	vec3 tint = mix(vec3(luminance), average_light, 0.65);
	room_light = pow(clamp(tint * 2.4, vec3(0.0), vec3(1.0)), vec3(0.42));
}

void fragment() {
	// TEXTURE is the room lit by a white CRT, with all other lights disabled.
	vec2 room_uv = clamp(room_uv_rect.xy + UV * room_uv_rect.zw, vec2(0.0), vec2(1.0));
	vec3 room = texture(TEXTURE, room_uv).rgb * room_light;
	vec4 glass = texture(screen_map, room_uv);
	vec2 video_size = vec2(textureSize(video_frame, 0));
	float video_aspect = video_size.x / max(video_size.y, 1.0);
	vec2 fit = max(vec2(glass_aspect / video_aspect, video_aspect / glass_aspect), vec2(1.0));
	vec2 video_uv = (glass.rg - 0.5) * fit + 0.5;
	float inside = step(0.0, video_uv.x) * step(video_uv.x, 1.0)
		* step(0.0, video_uv.y) * step(video_uv.y, 1.0);
	vec3 screen = texture(video_frame, clamp(video_uv, vec2(0.0), vec2(1.0))).rgb * inside;
	COLOR = vec4(mix(room, screen, glass.a), 1.0);
}
