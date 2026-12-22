extends SceneTree
## godot --headless --fixed-fps 120 --path game --script res://tests/rally/longitudinal_transfer_contract.gd
## Fixed steering input on flat gravel. Compare yaw per metre at similar speeds.


func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	Engine.physics_ticks_per_second = 120
	var scene = load("res://scenes/rally/porsche_911_24s_proving.tscn").instantiate()
	root.add_child(scene)
	current_scene = scene
	for i in 240:
		await physics_frame
		if scene.session_ready:
			break
	if not scene.session_ready:
		quit(1)
		return
	var car = scene.vehicle
	scene.input_controller.set_physics_process(false)
	var sim = car.simulation
	var applied: Dictionary = sim.apply_setup_values(RallySetupCatalog.defaults(sim.domains))
	if not applied.get("ok", false):
		quit(1)
		return
	car.prepare_for_stage()
	# Disable speed-dependent input gain to isolate the tyre response.
	car.steering_filter_minimum_gain = 1.0
	# Stay clear of the trees, ramp and wall on the centre lane.
	car._reset_to_transform(Transform3D(Basis.IDENTITY, Vector3(70, scene.spawn_position().y, 0)))
	car.freeze = false
	car._reset_pending = false
	sim.powertrain_model.set_gear(0)
	for i in 240:
		await physics_frame
	var samples := [Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]
	car.linear_velocity = Vector3.FORWARD * 12
	sim.powertrain_model.set_gear(2)
	for t in 420:
		car.steering_input = 0.17 if t >= 60 else 0.0
		car.throttle_input = 1.0 if t >= 120 and t < 264 else 0.0
		car.brake_input = 0.35 if t >= 336 else 0.0
		await physics_frame
		var phase := 0 if t < 120 else (1 if t < 264 else (2 if t < 336 else 3))
		var end_tick: int = [120, 264, 336, 420][phase]
		if t >= end_tick - 12:
			var speed: float = car.linear_velocity.length()
			var front: float = sim.wheel_loads[0] + sim.wheel_loads[1]
			samples[phase] += Vector3(front, speed, car.angular_velocity.y / maxf(speed, 0.1)) / 12.0
	print("TRANSFER (front N, m/s, yaw rad/m) entry, power, lift, brake ", samples)
	var entry: Vector3 = samples[0]
	var power: Vector3 = samples[1]
	var lift: Vector3 = samples[2]
	var brake: Vector3 = samples[3]
	var ok := power.y > entry.y + 1.0 and absf(lift.y - power.y) < 1.0 and brake.y < lift.y
	ok = ok and power.x < entry.x * 0.9 and lift.x > power.x * 1.15 and brake.x > lift.x
	ok = ok and power.z > 0.0 and power.z < entry.z * 0.9 and lift.z > power.z and brake.z > lift.z
	if not ok:
		push_error("911 longitudinal load transfer or cornering response out of range")
	quit(0 if ok else 1)
