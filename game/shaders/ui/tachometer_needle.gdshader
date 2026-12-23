shader_type canvas_item;
render_mode unshaded;

// Intersect the tapered shaft with the two steeper edges of the tip.
float needle_distance(vec2 p) {
	float shaft = abs(p.x) - (2.5 + (90.0 - p.y) * (1.5 / 96.0));
	float tip = abs(p.x) - (106.0 - p.y) * (2.5 / 16.0);
	return max(max(shaft, tip), -6.0 - p.y);
}

float coverage(float distance_px, float width_px) {
	return 1.0 - smoothstep(-0.65 * width_px, 0.65 * width_px, distance_px);
}

void fragment() {
	vec2 p = vec2((UV.x - 0.5) * 16.0, 110.0 - UV.y * 120.0);
	float d = needle_distance(p);
	float pixel = max(length(vec2(dFdx(p.x), dFdy(p.x))), 0.001);
	float aa = max(fwidth(d), pixel);
	float edge = max(mix(1.35, 1.2, clamp(p.y / 90.0, 0.0, 1.0)), 1.05 * pixel);
	float ridge = p.x + 0.35 * (1.0 - p.y / 106.0);
	float ridge_aa = max(fwidth(ridge), 0.001);
	vec3 steel = mix(vec3(0.84, 0.88, 0.93), vec3(0.46, 0.52, 0.59),
		smoothstep(-0.5 * ridge_aa, 0.5 * ridge_aa, ridge));
	steel = mix(steel, vec3(0.95, 0.97, 1.0), coverage(abs(ridge) - 0.5, ridge_aa));
	// The shadow draw uses black vertex color and the same silhouette.
	if (any(greaterThan(COLOR.rgb, vec3(0.0)))) {
		COLOR.rgb = mix(COLOR.rgb, steel, coverage(d + edge, aa));
	}
	COLOR.a *= coverage(d, aa);
}
