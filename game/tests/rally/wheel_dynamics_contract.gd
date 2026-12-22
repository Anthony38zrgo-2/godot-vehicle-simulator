extends SceneTree
## godot --headless --fixed-fps 120 --path game --script res://tests/rally/wheel_dynamics_contract.gd
const SCENE := preload("res://scenes/rally/rally_proving_ground_fulvia.tscn")
var failed := false
var times := [[], []]


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	Engine.physics_ticks_per_second = 120
	for rep in 4:
		for speed in [4, 8, 16, 0]:
			var first := rep % 2
			var a := await _drive(speed, first, rep > 0)
			var b := await _drive(speed, 1 - first, rep > 0)
			if a.size() != b.size() or a.is_empty():
				failed = true
				continue
			var peak := 0.0
			for frame in a.size():
				for k in a[frame].size():
					peak = maxf(peak, absf(a[frame][k] - b[frame][k]))
					if not is_finite(a[frame][k]) or not is_finite(b[frame][k]) or not is_equal_approx(a[frame][k], b[frame][k]):
						if not failed:
							push_error("Mismatch speed=%d frame=%d field=%d values=%s" % [speed, frame, k, [a[frame][k], b[frame][k]]])
						failed = true
			print("WHEEL_PARITY ", [rep, speed, a.size(), peak])
	for mode in 2:
		var samples: Array = times[mode]
		samples.sort()
		if samples.is_empty():
			failed = true
			continue
		print("WHEEL_CPU_US mode,n,p50,p95,p99,max ", [mode, samples.size(), samples[samples.size() >> 1], samples[int(samples.size()*0.95)], samples[int(samples.size()*0.99)], samples.back()])
	quit(1 if failed else 0)


func _drive(speed: int, mode: int, measure: bool) -> Array:
	var scene = SCENE.instantiate()
	root.add_child(scene)
	for frame in 240:
		await physics_frame
		if scene.session_ready:
			break
	if not scene.session_ready:
		scene.queue_free()
		return []
	scene.input_controller.set_physics_process(false)
	# Match the diagonal pair queried by the CDI contact scheduler.
	if Engine.get_physics_frames() % 2 != 0:
		await physics_frame
	var car = scene.vehicle
	car.prepare_for_stage()
	var sim = car.simulation
	sim.profile_tire_transients = true
	sim.native_wheels = mode == 1
	sim.configure_contact_schedule("cdi_stage1", "fixed60")
	var origin := Vector3(-25, scene.spawn_position().y + (2.0 if speed else 0.0), 0)
	car._reset_to_transform(Transform3D(Basis(Vector3.RIGHT, deg_to_rad(-10.0 if speed >= 8 else 0.0)), origin))
	car.freeze = false
	car._reset_pending = false
	car.linear_velocity = Vector3(0, -speed, -35)
	var rows := []
	var start: int = sim.native_wheel_steps
	for tick in 145:
		if speed == 0:
			car.steering_input = 0.25 if tick > 25 else 0.0
			car.brake_input = 0.8 if tick > 80 else 0.0
		await physics_frame
		var a: PackedInt64Array = sim.tire_transient_sample
		if a.is_empty() or a[5] != 1:
			failed = true
			continue
		if a[1] > 5000:
			print("WHEEL_SPIKE mode,speed,tick,sample ", [mode, speed, tick, a])
		if measure and a[6] == 0:
			times[mode].append(a[1])
		var row := [car.linear_velocity.y, car.angular_velocity.x, car.angular_velocity.y, car.global_position.y, sim._last_front_road_torque_nm]
		for i in 4:
			row.append_array([sim.wheel_loads[i], sim.wheel_spins[i], sim.unsprung_rig.q[i], sim.unsprung_rig.s_defl[i], sim.wheel_slips[i].x, sim.wheel_slips[i].y, sim.thermal_model.tire_states[i].carcass_c, sim.suspension_model.ic_hub_forces_n[i]])
		rows.append(row)
	if sim.native_wheel_steps - start != 145 * mode:
		push_error("Unexpected native step count %d" % (sim.native_wheel_steps - start))
		failed = true
	scene.queue_free()
	await process_frame
	return rows
