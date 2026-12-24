extends SceneTree
## godot --headless --fixed-fps 120 --path game --script res://tests/rally/fulvia_nose_landing_probe.gd
## Each drop starts with a fresh car. Disabling the hull is a diagnostic
## control only. The last case deliberately delays tire contact on flat ground.
const SCENE := preload("res://scenes/rally/rally_proving_ground_fulvia.tscn")

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	Engine.physics_ticks_per_second = 120
	for hull in [true, false]:
		for speed in [8.0, 16.0]:
			if not await _drop(hull, speed):
				push_error("Landing regression, hull=%s speed=%s" % [hull, speed])
				quit(1)
				return
	if not await _drop(false, 12.0, true):
		push_error("Late contact stored excess rim penetration as tire compression")
		quit(1)
		return
	quit()

func _drop(hull: bool, speed: float, late_contact := false) -> bool:
	var scene = SCENE.instantiate()
	root.add_child(scene)
	for frame in 240:
		await physics_frame
		if scene.session_ready:
			break
	if not scene.session_ready:
		push_error("Proving ground failed to initialize")
		return false
	scene.input_controller.set_physics_process(false)
	var car = scene.vehicle
	car.diagnostic_body_contacts_enabled = true
	car.prepare_for_stage()
	var rig = car.simulation.unsprung_rig
	var alternate := OS.get_cmdline_user_args().has("--fixed60")
	if alternate:
		car.simulation.configure_contact_schedule("", "fixed60")
	var resumed := false
	if OS.get_cmdline_user_args().has("--scalar"):
		rig.use_rust_backend = false
		rig._ensure_rust_rig()
	if not hull:
		for child in car.get_children():
			if child is CollisionShape3D:
				child.disabled = true
	# The center lane hits the tree during rebound. Use the clear wheel-parity lane.
	var origin := Vector3(-25, scene.spawn_position().y + 2.0, 0)
	var pitch := -12.0 if late_contact else -10.0
	car._reset_to_transform(Transform3D(Basis(Vector3.RIGHT, deg_to_rad(pitch)), origin))
	car.freeze = false
	car._reset_pending = false
	car.linear_velocity = Vector3(0, -speed, -35)
	var mask: int = car.collision_mask
	if late_contact:
		car.collision_mask = 0
		car.simulation.wheel_spins.fill(115.0)
		car.simulation.tire_belt_spins.fill(115.0)
	var stats := {"hull": hull, "initial_down_m_s": speed, "up_m_s": 0.0,
		"pitch_rad_s": 0.0, "front_q_m": 0.0, "front_deflection_m": 0.0,
		"body_peak_ns": 0.0, "first_body": -1, "first_bump": -1, "min_up_y": 1.0}
	var max_rim_excess := 0.0
	var overlap := 0.0
	for tick in 120:
		await physics_frame
		if late_contact and car.collision_mask == 0:
			var hub: Vector3 = car.global_transform * (car.simulation.wheel_positions_local[0] + Vector3.UP * rig.q[0])
			if hub.y < car.simulation.wheel_radii[0] - 0.42:
				car.collision_mask = mask
		if alternate and car.simulation.held_wheels != 0:
			if car.linear_velocity.y < -2.5:
				push_error("Held wheel during rapid descent")
				return false
			resumed = true
		var impulse: float = car.last_body_contact_vertical_impulse_ns
		if impulse > 1.0 and stats.first_body < 0:
			stats.first_body = tick
		stats.body_peak_ns = maxf(stats.body_peak_ns, impulse)
		stats.up_m_s = maxf(stats.up_m_s, car.linear_velocity.y)
		stats.pitch_rad_s = maxf(stats.pitch_rad_s, absf(car.angular_velocity.x))
		stats.min_up_y = minf(stats.min_up_y, car.global_basis.y.y)
		for wheel in 2:
			overlap = maxf(overlap, rig.t_rim_overlap_m[wheel])
			max_rim_excess = maxf(max_rim_excess, rig.s_defl[wheel] - rig.t_rim_max[wheel])
			stats.front_q_m = maxf(stats.front_q_m, rig.q[wheel])
			stats.front_deflection_m = maxf(stats.front_deflection_m, rig.s_defl[wheel])
			if car.simulation.suspension_model.last_bump_forces_n[wheel] > 0.0 and stats.first_bump < 0:
				stats.first_bump = tick
		if OS.get_cmdline_user_args().has("--trace"):
			print("NOSE_TICK ", [tick, car.linear_velocity.y, car.angular_velocity.x,
				impulse, rig.q[0], rig.s_Fz[0], rig.s_defl[0], rig.t_rim_max[0]])
	stats["overlap_m"] = overlap
	stats["late_contact"] = late_contact
	print("NOSE_DROP ", JSON.stringify(stats))
	scene.queue_free()
	await process_frame
	# Fulvia fixture: 220 mm nominal + 5 mm mechanical clearance.
	# Allow 3 mm geometric error around the current tire's rim limit.
	return (
		stats.front_deflection_m > 0.0 and max_rim_excess < 0.003
		and (not late_contact or overlap > 0.20)
		and (not alternate or resumed)
		and stats.front_q_m <= 0.225001 and (hull or stats.front_q_m > 0.22)
		and (hull == (stats.first_body >= 0)) and stats.min_up_y > 0.0
		and stats.up_m_s < 3.0
	)
