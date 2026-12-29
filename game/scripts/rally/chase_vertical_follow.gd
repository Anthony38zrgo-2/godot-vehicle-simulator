extends RefCounted
## Pitch and camera boom elevation relative to the flat-road framing.
var pitch := 0.0
var height := 0.0

const SPEED_KPH := [0.0, 30.0, 60.0, 100.0, 150.0, 200.0]
const PREVIEW_M := [5.0, 8.0, 12.0, 18.0, 25.0, 32.0]


func preview_metres(speed_kph: float) -> float:
	for i in range(1, SPEED_KPH.size()):
		if speed_kph <= SPEED_KPH[i]:
			return remap(maxf(speed_kph, 0.0), SPEED_KPH[i - 1], SPEED_KPH[i], PREVIEW_M[i - 1], PREVIEW_M[i])
	return PREVIEW_M[-1]


func _point(course: RallyStageProgress, distance: float) -> Vector3:
	var stations := course.route_distances
	var i := clampi(stations.bsearch(distance), 1, stations.size() - 1)
	var span := maxf(0.001, stations[i] - stations[i - 1])
	return course.points[i - 1].lerp(course.points[i], clampf((distance - stations[i - 1]) / span, 0.0, 1.0))


func _grade(course: RallyStageProgress, start: float, end: float) -> float:
	var length := course.route_distances[-1]
	var a := clampf(start, 0.0, length)
	var b := clampf(end, 0.0, length)
	if absf(b - a) < 0.1:
		return 0.0
	# Arc length avoids exaggerated grades on tight bends.
	return asin(clampf((_point(course, b).y - _point(course, a).y) / (b - a), -1.0, 1.0))


func road_pitch(course: RallyStageProgress, position: Vector3, view: Vector3, velocity: Vector3,
		preview: float, fallback: float) -> float:
	if course == null or course.points.size() < 2 or course.route_distances.size() != course.points.size():
		return fallback
	# Project only onto the timing segment. Timing progress itself never decreases
	# and cannot locate the car accurately while reversing.
	var i := clampi(course.route_segment, 0, course.points.size() - 2)
	var a := course.points[i]
	var segment := course.points[i + 1] - a
	var flat := Vector3(segment.x, 0, segment.z)
	var fraction := clampf((position - a).dot(flat) / maxf(flat.length_squared(), 0.001), 0.0, 1.0)
	var distance := position.distance_to(a + segment * fraction)
	var confidence := 1.0 - smoothstep(5.0, 16.0, distance)
	if confidence <= 0.0:
		return fallback
	var station := lerpf(course.route_distances[i], course.route_distances[i + 1], fraction)
	var tangent := flat.normalized()
	var alignment := view.dot(tangent)
	var travel := velocity.dot(tangent)
	var sign_dir := signf(travel) if absf(travel) > 1.0 else signf(alignment)
	var ahead := preview * sign_dir
	var local := _grade(course, station - 6.0 * sign_dir, station + 5.0 * sign_dir)
	var middle := _grade(course, station, station + ahead * 0.5)
	var far := _grade(course, station, station + ahead)
	var available := course.route_distances[-1] - station if sign_dir > 0 else station
	var prediction := lerpf(local, middle * 0.35 + far * 0.65, 0.75 * smoothstep(0.0, 5.0, available))
	return lerpf(fallback, prediction * alignment, confidence)


func update(vehicle: RallyEscortVehicle, course: RallyStageProgress, view: Vector3, profile: Dictionary,
		close: bool, delta: float, snap: bool) -> void:
	var gain := float(profile.get("slope_gain", 0.9 if close else 0.85))
	if gain <= 0.0:
		pitch = 0.0
		height = 0.0
		return
	var normal := Vector3.ZERO
	var sim := vehicle.simulation
	if sim != null:
		for i in 4:
			if sim.wheel_loads[i] > 1.0 and sim.wheel_contact_normals[i].y > 0.45:
				normal += sim.wheel_contact_normals[i]
	var grounded := normal.length_squared() > 0.0
	if not grounded and not snap:
		return # Hold the last road orientation through jumps.
	view.y = 0.0
	view = view.normalized()
	var fallback := atan2(-normal.dot(view), normal.y) if grounded else 0.0
	var velocity := vehicle.linear_velocity
	var preview := preview_metres(Vector2(velocity.x, velocity.z).length() * 3.6) * float(profile.get("preview_scale", 1.0))
	var slope := road_pitch(course, vehicle.global_position, view, velocity, preview, fallback)
	var body := vehicle.global_basis
	if grounded and body.y.y > 0.5:
		var body_pitch := atan2(-body.y.dot(view), body.y.y)
		slope += clampf(body_pitch - fallback, -0.12, 0.12) * (0.08 if close else 0.05)
	var limit_down := deg_to_rad(28.0 if close else 25.0)
	var limit_up := deg_to_rad(22.0 if close else 20.0)
	var target := clampf(slope * gain, -limit_down, limit_up)
	var deadzone := deg_to_rad(0.5 if close else 0.6)
	if absf(target) < deadzone:
		target = 0.0
	var lift := clampf(-sin(target) * float(profile.framing.distance_m), -0.35 if close else -0.5, 0.9 if close else 1.2)
	if snap:
		pitch = target
		height = lift
		return
	pitch = lerpf(pitch, target, 1.0 - exp(-delta / (0.25 if close else 0.32)))
	height = lerpf(height, lift, 1.0 - exp(-delta / (0.32 if close else 0.4)))
