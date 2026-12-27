// CDI bakes the exact regional triangle plane into POSITION, the local
// elevation delta into UV.x and the detailed normal's XZ components into UV2.
uniform bool cdi_relief = false;

// The two materials must project identical vertices and cover disjoint pixels.
void cdi_morph(inout vec3 vertex, inout vec3 normal, vec2 delta, vec2 detail_xz, float radius) {
	float weight = max(delta.y, 1.0 - smoothstep(150.0, 350.0, radius));
	vertex.y += delta.x * weight;
	vec3 detail = vec3(detail_xz.x, sqrt(max(0.0, 1.0 - dot(detail_xz, detail_xz))), detail_xz.y);
	normal = normalize(mix(normal, detail, weight));
}

bool cdi_mid_range(vec3 point, vec3 camera) {
	return distance(point.xz, camera.xz) < 350.0;
}
