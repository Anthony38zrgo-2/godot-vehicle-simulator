extends SceneTree
## substep_phase4_cache_calibration.gd — Calibración de umbrales continuos de invalidación
## de caché (Fase 4) sobre terreno real de Ticlio SS03 (km 5.72 aterrizaje + grava irregular)
## y escenarios de frenada/curva en proving ground.
##
## Uso:
##   godot --headless --fixed-fps 120 --path game --script res://tests/rally/substep_phase4_cache_calibration.gd

const CAR_SCENE := preload("res://scenes/rally/lancia_fulvia.tscn")
const PROVING_SCENE := preload("res://scenes/rally/rally_proving_ground_fulvia.tscn")
const SS03_ROAD := "res://assets/rally/cdi_stage3/cdi_stage3_collision.glb"

const SS03_POSE := Transform3D(
	Vector3(0.6629731, -0.022078091, 0.74831766),
	Vector3(-0.02232928, 0.9985372, 0.04924314),
	Vector3(-0.74831015, -0.04935627, 0.66151035),
	Vector3(2647.0889, 134.15, 1032.112),
)
const SS03_VEL := Vector3(16.0, -0.8, -14.0)

const PRESETS := [
	{"id": "C_ref_240", "mech": 240, "tire": 240, "pt": 240, "fz": 0.0, "norm": 0.0, "press": 0.0, "lock": 0.0},
	{"id": "A_off", "mech": 240, "tire": 120, "pt": 120, "fz": 0.0, "norm": 0.0, "press": 0.0, "lock": 0.0},
	{"id": "A_strict_35_5deg", "mech": 240, "tire": 120, "pt": 120, "fz": 0.35, "norm": 0.9961947, "press": 0.05, "lock": 2.5},
	{"id": "A_mod_50_10deg", "mech": 240, "tire": 120, "pt": 120, "fz": 0.50, "norm": 0.9848078, "press": 0.05, "lock": 2.5},
]


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	Engine.physics_ticks_per_second = 120
	print("=== FASE 4: CALIBRACIÓN DE UMBRALES CONTINUOS DE CACHÉ (TICLIO SS03 + BRAKE/CORNER) ===")
	var track := RallyTrackCollisionBuilder.new()
	track.collision_scene_path = SS03_ROAD
	track.terrain_surface_group = "Road"
	root.add_child(track)
	if not track.build_collision():
		push_error("No se pudo construir colisión de Ticlio SS03")
		quit(1)
		return
	await physics_frame

	for p in PRESETS:
		var ticlio := await _run_ticlio_ss03(track, p)
		var brake := await _run_proving("straight_brake", p)
		var corner := await _run_proving("sustained_corner", p)
		print("PHASE4_CALIB ", JSON.stringify({
			"preset": p["id"],
			"ticlio_ss03": ticlio,
			"straight_brake": brake,
			"sustained_corner": corner,
		}))

	track.queue_free()
	await physics_frame
	print("PHASE4_CALIBRATION_DONE")
	quit(0)


func _apply_preset(sim, p: Dictionary) -> void:
	sim.configure_contact_schedule("", "original")
	sim.configured_substeps_per_tick = 0
	sim.substep_orchestrator.adaptive_substeps_enabled = false
	sim.configured_substep_hz = int(p["mech"])
	sim.configured_tangential_tire_hz = int(p["tire"])
	sim.configured_powertrain_hz = int(p["pt"])
	sim.native_wheels = true
	sim.substep_planner_mode = FordRallyVehicleSimulation.SUBSTEP_PLANNER_ORCHESTRATOR
	sim.substep_orchestrator.cache_fz_rel_threshold = float(p["fz"])
	sim.substep_orchestrator.cache_normal_cos_threshold = float(p["norm"])
	sim.substep_orchestrator.cache_pressure_rel_threshold = float(p["press"])
	sim.substep_orchestrator.cache_lockup_spin_threshold = float(p["lock"])
	sim.audit_substep_metrics = true
	sim.reset_substep_audit()


func _run_ticlio_ss03(track: Node, p: Dictionary) -> Dictionary:
	var car := CAR_SCENE.instantiate() as RallyEscortVehicle
	root.add_child(car)
	car.diagnostic_body_contacts_enabled = true
	car.prepare_for_stage()
	track.install_cdi_underbody(car)
	var sim = car.simulation
	_apply_preset(sim, p)
	car._reset_to_transform(SS03_POSE)
	car.freeze = false
	car._reset_pending = false
	car.automatic_transmission = false
	car.linear_velocity = SS03_VEL
	car.angular_velocity = Vector3.ZERO
	var init_spin := SS03_VEL.length() / maxf(float(sim.wheel_radii[0]), 0.1)
	for i in 4:
		sim.wheel_spins[i] = init_spin
		sim.tire_belt_spins[i] = init_spin
	sim.powertrain_model.current_gear = 2
	sim.reset_substep_audit()

	var peak_fz := 0.0
	var peak_yaw := 0.0
	var peak_body_ns := 0.0
	var peak_up := -999.0
	var first_lockup := -1

	for t in 300:
		car.throttle_input = 0.35 if t < 120 else (0.0 if t < 240 else 0.4)
		car.brake_input = 0.85 if (t >= 120 and t < 240) else 0.0
		car.steering_input = 0.25 if t >= 240 else 0.0
		await physics_frame
		peak_up = maxf(peak_up, car.linear_velocity.y)
		peak_yaw = maxf(peak_yaw, absf(car.angular_velocity.y))
		for i in 4:
			peak_fz = maxf(peak_fz, float(sim.wheel_loads[i]))
			if first_lockup < 0 and t >= 120 and car.linear_velocity.length() > 4.0 and absf(float(sim.wheel_spins[i])) < 1.0:
				first_lockup = t
		peak_body_ns = maxf(peak_body_ns, float(car.last_body_contact_vertical_impulse_ns))

	var audit: Dictionary = sim.substep_audit.duplicate(true)
	var inv: Dictionary = sim.substep_orchestrator.get_invalidation_counts()
	var eval_fl := int((audit["tire_wheel_eval_calls"] as Array)[0])
	var cached_fl := int((audit["tire_wheel_cached_calls"] as Array)[0])
	var cache_pct := 100.0 * float(cached_fl) / maxf(float(eval_fl + cached_fl), 1.0)
	var native_n := int(audit.get("native_substeps", 0))
	var non_native_n := int(audit.get("non_native_substeps", 0))
	var out := {
		"final_speed_m_s": car.linear_velocity.length(),
		"peak_fz_n": peak_fz,
		"peak_up_m_s": peak_up,
		"peak_yaw_rad_s": peak_yaw,
		"peak_body_ns": peak_body_ns,
		"first_lockup_tick": first_lockup,
		"eval_fl": eval_fl,
		"cached_fl": cached_fl,
		"cache_hit_pct": cache_pct,
		"native_pct": 100.0 * float(native_n) / maxf(float(native_n + non_native_n), 1.0),
		"invalidations": inv,
	}
	car.queue_free()
	await physics_frame
	return out


func _run_proving(scenario: String, p: Dictionary) -> Dictionary:
	var scene = PROVING_SCENE.instantiate()
	root.add_child(scene)
	for _f in 240:
		await physics_frame
		if scene.session_ready:
			break
	scene.input_controller.set_physics_process(false)
	var car: RallyEscortVehicle = scene.vehicle
	car.diagnostic_body_contacts_enabled = true
	car.prepare_for_stage()
	var sim = car.simulation
	_apply_preset(sim, p)
	var spawn_y: float = scene.spawn_position().y
	var total_ticks := 300 if scenario == "straight_brake" else 480
	var start_vel := Vector3(0.0, 0.0, -25.0) if scenario == "straight_brake" else Vector3(0.0, 0.0, -14.0)
	var match_speed := 25.0 if scenario == "straight_brake" else 14.0
	car._reset_to_transform(Transform3D(Basis.IDENTITY, Vector3(-25.0, spawn_y, 0.0)))
	car.freeze = false
	car._reset_pending = false
	car.automatic_transmission = (scenario == "sustained_corner")
	car.linear_velocity = start_vel
	car.angular_velocity = Vector3.ZERO
	sim.powertrain_model.current_gear = 0 if scenario == "straight_brake" else 2
	for i in 4:
		var w := match_speed / maxf(float(sim.wheel_radii[i]), 0.1)
		sim.wheel_spins[i] = w
		sim.tire_belt_spins[i] = w
	sim.reset_substep_audit()

	var brake_start := car.global_position
	var brake_dist := 0.0
	var first_lockup := -1
	var peak_lat := 0.0
	var peak_yaw := 0.0
	var peak_road_torque := 0.0
	var prev_v: Vector3 = car.linear_velocity

	for t in total_ticks:
		if scenario == "straight_brake":
			car.throttle_input = 0.0
			car.brake_input = 1.0 if t >= 30 else 0.0
			car.steering_input = 0.0
		else:
			car.throttle_input = 0.65
			car.brake_input = 0.0
			car.steering_input = minf(0.45, float(t - 20) / 60.0 * 0.45) if t >= 20 else 0.0
		await physics_frame
		if scenario == "straight_brake" and t == 30:
			brake_start = car.global_position
		if scenario == "straight_brake" and t >= 30:
			brake_dist = maxf(brake_dist, Vector2(car.global_position.x - brake_start.x, car.global_position.z - brake_start.z).length())
			if first_lockup < 0 and car.linear_velocity.length() > 3.0:
				for i in 4:
					if absf(float(sim.wheel_spins[i])) < 1.0:
						first_lockup = t
						break
		var dv: Vector3 = (car.linear_velocity - prev_v) * 120.0
		prev_v = car.linear_velocity
		peak_lat = maxf(peak_lat, absf(dv.dot(car.global_basis.x)))
		peak_yaw = maxf(peak_yaw, absf(car.angular_velocity.y))
		peak_road_torque = maxf(peak_road_torque, absf(float(sim._last_front_road_torque_nm)))

	var audit: Dictionary = sim.substep_audit.duplicate(true)
	var inv: Dictionary = sim.substep_orchestrator.get_invalidation_counts()
	var eval_fl := int((audit["tire_wheel_eval_calls"] as Array)[0])
	var cached_fl := int((audit["tire_wheel_cached_calls"] as Array)[0])
	var cache_pct := 100.0 * float(cached_fl) / maxf(float(eval_fl + cached_fl), 1.0)
	var out := {
		"final_speed_m_s": car.linear_velocity.length(),
		"brake_dist_m": brake_dist,
		"first_lockup_tick": first_lockup,
		"peak_lat_m_s2": peak_lat,
		"peak_yaw_rad_s": peak_yaw,
		"peak_road_torque_nm": peak_road_torque,
		"eval_fl": eval_fl,
		"cached_fl": cached_fl,
		"cache_hit_pct": cache_pct,
		"invalidations": inv,
	}
	scene.queue_free()
	await physics_frame
	return out
