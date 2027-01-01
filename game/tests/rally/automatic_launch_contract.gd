extends SceneTree

func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	var scene = load("res://scenes/rally/rally_proving_ground.tscn").instantiate()
	root.add_child(scene)
	await physics_frame
	await physics_frame
	var car = scene.get_node("FordEscortRS2000")
	var ctl = scene.get_node("RallyInputController")
	await physics_frame
	car.reset_to_pose(scene.spawn_position() + Vector3(55, 0, 0), 0.0)
	var bindings := root.get_node("InputBindings")
	bindings.automatic_transmission = true
	ctl.apply_transmission_preference()
	car.toggle_driving_assistance("automatic_transmission")
	ctl.arm_start_handbrake()
	var peak := 0
	var pm = car.simulation.powertrain_model
	var full := "--full" in OS.get_cmdline_user_args()
	for i in 12 * Engine.physics_ticks_per_second:
		if i >= Engine.physics_ticks_per_second and i < 7 * Engine.physics_ticks_per_second:
			Input.action_press(ctl.action_throttle, 1.0 if full else minf(1.0, 0.45 + float(i) / Engine.physics_ticks_per_second * 0.096))
		if i == 7 * Engine.physics_ticks_per_second:
			Input.action_release(ctl.action_throttle)
			Input.action_press(ctl.action_brakes)
		await physics_frame
		peak = maxi(peak, car.current_gear)
		if i % Engine.physics_ticks_per_second == 0:
			print("AUTO_RUN ", i, " gear=", car.current_gear, " rpm=", int(pm.engine_rpm), " speed=", car.linear_velocity.length(), " road=", int(car.simulation.road_rpm(car.linear_velocity.length(),1)), " max=", pm.maximum_rpm)
	Input.action_release(ctl.action_brakes)
	var ok: bool = peak >= 2 and car.current_gear == 1 and car.linear_velocity.length() < 1.0
	print("AUTO_RUN ok=", ok)
	scene.queue_free()
	quit(0 if ok else 1)
