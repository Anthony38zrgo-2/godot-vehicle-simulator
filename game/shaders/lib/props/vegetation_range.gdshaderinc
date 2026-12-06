// Depends on lib/math/hash_noise.gdshaderinc.
uniform vec2 player_xz;
uniform float fade_start_m = 60.0;
uniform float range_m = 70.0;

varying vec2 v_vegetation_world_xz;
varying flat float v_vegetation_visible;

float vegetation_instance_visible(vec2 root_xz) {
	float keep = 1.0 - smoothstep(fade_start_m, range_m, distance(root_xz, player_xz));
	return float(keep > hash12(root_xz));
}

bool vegetation_outside_range() {
	vec2 delta = v_vegetation_world_xz - player_xz;
	return v_vegetation_visible < 0.5 || dot(delta, delta) >= range_m * range_m;
}
