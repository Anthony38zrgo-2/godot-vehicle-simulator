extends SceneTree

const Rig := preload("res://scripts/rally/rally_chase_camera_rig.gd")
const Follow := preload("res://scripts/rally/chase_vertical_follow.gd")
var failed := false
var samples := 0


func _initialize() -> void:
	call_deferred("_run")


func check(ok: bool, message: String) -> void:
	if not ok and not failed:
		push_error(message)
		failed = true


func _route(points: Array[Vector3]) -> RallyStageProgress:
	var course := RallyStageProgress.new()
	course.points = points
	course.route_distances = PackedFloat64Array([0.0])
	for i in range(1, points.size()):
		course.route_distances.append(course.route_distances[-1] + points[i - 1].distance_to(points[i]))
	return course


func _run() -> void:
	root.get_node("CameraSettings")._load_values({})
	var vehicle := preload("res://tests/rally/chase_camera_contract.gd").TestVehicle.new()
	vehicle.rally_profile_path = ""
	vehicle.name = "Vehicle"
	root.add_child(vehicle)
	var rig := Rig.new()
	rig.vehicle_path = NodePath("../Vehicle")
	var cam := Camera3D.new()
	cam.name = "Camera3D"
	rig.add_child(cam)
	root.add_child(rig)
	var follow := Follow.new()
	check(follow.preview_metres(0) == 5 and follow.preview_metres(200) == 32, "Preview speed limits")
	var crest := _route([Vector3.BACK * 10, Vector3.FORWARD * 7, Vector3(0,-8,-35)])
	var low := follow.road_pitch(crest, Vector3.ZERO, Vector3.FORWARD, Vector3.ZERO, 5, 0)
	var high := follow.road_pitch(crest, Vector3.ZERO, Vector3.FORWARD, Vector3.ZERO, 25, 0)
	check(is_zero_approx(low) and high < -0.08, "Anticipate descent at crest")
	check(is_zero_approx(follow.road_pitch(crest, Vector3.ZERO, Vector3.FORWARD, Vector3.BACK * 8, 25, 0)), "Reverse travel samples behind")
	check(is_equal_approx(follow.road_pitch(crest, Vector3.RIGHT * 25, Vector3.FORWARD, Vector3.ZERO, 25, 0.15), 0.15), "Off-road fallback")
	for mode in [Rig.Mode.CHASE, Rig.Mode.CHASE_CLOSE]:
		rig.camera_mode = mode
		rig.course = null
		rig.snap_to_target()
		var flat := rig.global_transform
		var profile := rig._active_chase()
		var gain: float = profile.slope_gain
		for direction in [-1.0, 1.0]:
			var slope := Vector3(0, direction * 0.25, -1)
			rig.course = _route([-slope * 12, slope * 48])
			rig.snap_to_target()
			check((rig.global_position.y - flat.origin.y) * direction < 0, "Boom moves opposite grade")
			check((-rig.global_basis.z.y + flat.basis.z.y) * direction > 0.1, "Camera follows slope")
			var held := rig._vertical.pitch
			rig.course = null
			vehicle.rotation.x = 0.5
			rig._update_vertical(0.5, false)
			check(rig._vertical.pitch == held, "Airborne pitch held")
			vehicle.rotation = Vector3.ZERO
			vehicle.simulation.wheel_loads.fill(1800.0)
			rig._update_vertical(1.0 / 120.0, false)
			check(absf(rig._vertical.pitch) < absf(held) and absf(rig._vertical.pitch) > absf(held) * 0.9, "Gradual landing recovery")
			for tick in 240:
				rig._update_vertical(1.0 / 120.0, false)
			check(absf(rig._vertical.pitch) < 0.002 and absf(rig._vertical.height) < 0.01, "Level recovery")
			vehicle.simulation.wheel_loads.fill(0.0)
			rig.course = _route([-slope * 12, slope * 48])
			profile.slope_gain = 0.0
			rig.snap_to_target()
			check(rig.global_transform.is_equal_approx(flat), "Zero restores old framing")
			profile.slope_gain = gain
		for stage in range(1, 5):
			var source := RallyStageProgress.new()
			check(source.configure("res://data/rally/cdi_stage%d_route.json" % stage), "Load CDI route")
			for reverse in [false, true]:
				var points := source.points.duplicate()
				if reverse:
					points.reverse()
				rig.course = _route(points)
				for i in range(points.size() - 1):
					rig.course.route_segment = i
					vehicle.position = points[i]
					var tangent: Vector3 = points[i + 1] - points[i]
					vehicle.rotation.y = atan2(-tangent.x, -tangent.z)
					vehicle.simulation.wheel_loads.fill(1800.0)
					if i == 0:
						rig.snap_to_target()
					else:
						rig._update_chase_follow(vehicle.global_basis, 1.0 / 60.0)
						rig._update_vertical(1.0 / 60.0, false)
						rig._update_camera_transform(vehicle.position)
					check(rig.global_transform.is_finite() and absf(rig._vertical.pitch) <= deg_to_rad(28.01), "Invalid CDI pose")
					samples += 1
		vehicle.simulation.wheel_loads.fill(0.0)
		vehicle.transform = Transform3D.IDENTITY
	if not failed:
		print("VERTICAL FOLLOW PASS poses=", samples)
	quit(1 if failed else 0)
