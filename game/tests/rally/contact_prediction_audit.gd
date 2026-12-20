extends RefCounted
## Passive one-step forecast. Only measured, unambiguous terrain seeds a plane.
const DISTANCE_MM := 1.0
const ANGLE_DEG := 1.0
var previous := [{}, {}, {}, {}]
var geometry := [{}, {}, {}, {}]
var predicted := [null, null, null, null]
var rows: Array = []
var last_frame := -1
var complexity_map: RefCounted
var phase := "start"

func invalidate() -> void:
	previous.fill({})
	predicted.fill(null)
	last_frame = -1

func predict(i: int, center: Vector3, up: Vector3, axis: Vector3,
		radius: float, width: float, bump: float, travel: float) -> void:
	if i == 0:
		var frame := Engine.get_physics_frames()
		if frame != last_frame + 1:
			invalidate()
		last_frame = frame
	var g := {"center": center, "up": up, "axis": axis.normalized(), "radius": radius, "width": width}
	if complexity_map != null:
		var xz := Vector2(center.x, center.z)
		var prior: Dictionary = geometry[i]
		var delta := Vector2.ZERO
		if not previous[i].is_empty() and not prior.is_empty():
			delta = xz - Vector2(prior.center.x, prior.center.z)
		var sample: Dictionary = complexity_map.sample(xz)
		g["cell"] = sample.risk if sample.known else -1
		g["ahead"] = complexity_map.corridor_risk(xz, xz + delta, Vector2(radius, width * 0.5).length())
	geometry[i] = g
	predicted[i] = null
	var old: Dictionary = previous[i]
	if old.is_empty() or old.g.radius != radius or old.g.width != width:
		return
	var n: Vector3 = old.normal
	if n.dot(up) < 0.25 or n.dot(old.g.up) < 0.25:
		return
	# Calibrate the tangent plane against the previous measured safe fraction.
	# The neutral hub moves by (distance - radius) along -up to contact.
	var plane_offset := (float(old.distance) - radius) * n.dot(old.g.up) + extent(old.g, n)
	var distance := radius + (plane_offset + n.dot(center - old.g.center) - extent(g, n)) / n.dot(up)
	var sweep := distance - radius + bump
	if is_finite(distance) and sweep >= 0.0 and sweep <= travel:
		predicted[i] = distance

static func extent(g: Dictionary, n: Vector3) -> float:
	var dot_axis := absf(n.dot(g.axis))
	return g.radius * sqrt(maxf(0.0, 1.0 - dot_axis * dot_axis)) + 0.5 * g.width * dot_axis

static func reason(c: Dictionary) -> String:
	if not c.get("barrier_hits", []).is_empty(): return "barrier"
	if not c.hit: return "no_support"
	if not (c.collider is StaticBody3D) or c.collider.get_meta("collision_role", "") != "terrain":
		return "other_body"
	if c.collision_count != 1 or c.isolated: return "multiple"
	if c.low_confidence or c.deep_recovery or c.recovered_overlap or c.elevated_m > 0.0 or not c.coherent or not c.is_tread:
		return "recovery"
	return "simple"

func observe(contacts: Array, speed: float, queries: int, overlaps: int) -> void:
	var wheels := []
	for i in 4:
		var c: Dictionary = contacts[i]
		var old: Dictionary = previous[i]
		var kind := reason(c)
		var result := "no_history" if old.is_empty() else "invalid_plane"
		var mm = null
		var deg = null
		var hold = null
		if predicted[i] != null:
			result = kind
			if kind == "simple":
				if c.collider.get_instance_id() != old.id or c.surface != old.surface or c.winter_layer_id != old.winter:
					result = "transition"
				else:
					mm = absf(predicted[i] - c.distance) * 1000.0
					hold = absf(old.distance - c.distance) * 1000.0
					deg = rad_to_deg(Vector3(old.normal).angle_to(c.normal))
					result = "within" if mm < DISTANCE_MM and deg < ANGLE_DEG else "outside"
		previous[i] = {}
		if kind == "simple":
			previous[i] = {"g": geometry[i], "distance": c.distance, "normal": c.normal,
				"id": c.collider.get_instance_id(), "surface": c.surface, "winter": c.winter_layer_id}
		var center: Vector3 = geometry[i].center
		wheels.append([kind, result, mm, deg, hold, center.x, center.z, c.get("surface", ""), c.get("collision_count", 0)])
		if complexity_map != null:
			wheels[-1].append_array([geometry[i].cell, geometry[i].ahead])
	rows.append([phase, speed * 3.6, queries, overlaps, wheels])
