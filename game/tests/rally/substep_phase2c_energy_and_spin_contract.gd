extends SceneTree
## substep_phase2c_energy_and_spin_contract.gd — Contrato de Fase 2C:
##   1. Auditoría analítica de spin_damping (K_tors separado de h_pt) en las 3 rutas
##      activas: _solve_wheel_rotation (carcass_windup), powertrain_model GDScript y Rust.
##   2. Conservación exacta de trabajo de frenado ante entrada constante (60 / 120 / 240 Hz).
##   3. Convergencia multifrecuencia (120/120/120, 240/120/120, 120/120/240, 240/240/240)
##      en bloqueo de frenos, aceleración/diferencial, baja velocidad y freno motor.
##   4. Balance de impulsos verticales (M*g*T) y energías térmicas sin doble contabilización.
##
## Uso:
##   godot --headless --fixed-fps 120 --path game --script res://tests/rally/substep_phase2c_energy_and_spin_contract.gd

const SCENE := preload("res://scenes/rally/rally_proving_ground_fulvia.tscn")

var failures: Array[String] = []


func _initialize() -> void:
	call_deferred("_run")


func _check(ok: bool, label: String) -> void:
	if not ok:
		failures.append(label)
		push_error("PHASE2C_FAIL: " + label)
	else:
		print("  PASS: " + label)


func _run() -> void:
	Engine.physics_ticks_per_second = 120
	print("=== FASE 2C: AUDITORÍA DE SPIN_DAMPING, CONVERGENCIA Y ENERGÍA ===")
	await _test_analytical_spin_damping_and_brake_work()
	await _test_multifreq_convergence_and_energy()
	print("SUBSTEP_PHASE2C_CONTRACT_STATUS ", "PASS" if failures.is_empty() else ("FAIL (%d)" % failures.size()))
	quit(0 if failures.is_empty() else 1)


func _test_analytical_spin_damping_and_brake_work() -> void:
	print("\n[1] Verificación analítica de spin_damping (3 rutas) y trabajo de frenado constante...")
	var scene = SCENE.instantiate()
	root.add_child(scene)
	for _f in 240:
		await physics_frame
		if scene.session_ready:
			break
	if not scene.session_ready:
		_check(false, "proving ground inicializado")
		scene.queue_free()
		return
	scene.input_controller.set_physics_process(false)
	var car = scene.vehicle
	car.prepare_for_stage()
	var sim = car.simulation
	var pt = sim.powertrain_model

	# A) Paridad exacta GDScript vs Rust de powertrain_model.solve_rotation con c_spin = h_pt * K_tors
	#    y rueda libre en punto muerto (gear=0, clutch=0, brake=0).
	var k_tors := 8000.0 # N*m/rad
	var road_t := 150.0 # N*m
	var inertias: Array[float] = [0.85, 0.85, 0.90, 0.90]
	for h_raw in [1.0 / 60.0, 1.0 / 120.0, 1.0 / 240.0]:
		var h_pt: float = float(h_raw)
		var c_spin: Array[float] = [h_pt * k_tors, h_pt * k_tors, h_pt * k_tors, h_pt * k_tors]
		var road_arr: Array[float] = [road_t, road_t, road_t, road_t]
		var brk_arr: Array[float] = [0.0, 0.0, 0.0, 0.0]

		# Fórmula analítica esperada del paso implícito de muelle en rueda libre (RL, índice 2, weights[2]=0 en Fulvia FWD):
		# dw = -h_pt * T / (I * (1 + h_pt^2 * K_tors / I))
		var w0 := 40.0
		var expected_w_rl: float = w0 - h_pt * road_t / (inertias[2] * (1.0 + h_pt * h_pt * k_tors / inertias[2]))

		pt.current_gear = 0
		pt.clutch_engagement = 0.0
		pt.reset_compliance()
		var spins_gd: Array[float] = [w0, w0, w0, w0]
		var orig_rust: bool = pt.use_rust_backend
		pt.use_rust_backend = false
		pt.solve_rotation(h_pt, spins_gd, inertias, road_arr, brk_arr, c_spin, Vector3.ZERO)

		pt.reset_compliance()
		var spins_rs: Array[float] = [w0, w0, w0, w0]
		pt.use_rust_backend = orig_rust
		pt.solve_rotation(h_pt, spins_rs, inertias, road_arr, brk_arr, c_spin, Vector3.ZERO)

		_check(
			absf(spins_gd[2] - expected_w_rl) < 1.0e-5,
			"powertrain GDScript h=%.5f coincide con analítico (got=%.6f exp=%.6f)" % [h_pt, spins_gd[2], expected_w_rl],
		)
		var max_rs_diff := 0.0
		for wi in 4:
			max_rs_diff = maxf(max_rs_diff, absf(spins_rs[wi] - spins_gd[wi]))
		_check(
			max_rs_diff < 1.0e-5,
			"powertrain Rust vs GDScript h=%.5f exacto en 4 ruedas (diff=%.9f)" % [h_pt, max_rs_diff],
		)

		# Ruta carcass_windup_enabled = true (_solve_wheel_rotation): verificar que también reduce
		# road_torque con el mismo denominador 1 + h_pt^2 * K_tors / I sin divergencia.
		sim.carcass_windup_enabled = true
		sim.wheel_spins.fill(w0)
		sim.tire_belt_spins.fill(w0)
		sim.tire_windup_rad.fill(0.0)
		pt.reset_compliance()
		sim._solve_wheel_rotation(h_pt, road_arr, brk_arr, c_spin, Vector3.ZERO)
		_check(
			is_finite(sim.wheel_spins[2]) and sim.wheel_spins[2] < w0 and sim.wheel_spins[2] > w0 - 2.0 * (w0 - expected_w_rl) - 0.5,
			"_solve_wheel_rotation (carcass_windup) estable en h=%.5f (w_rl=%.4f)" % [h_pt, sim.wheel_spins[2]],
		)

	# B) Conservación analítica de trabajo de frenado ante par constante durante 1.0 s a 60, 120 y 240 Hz.
	#    En rueda libre no motriz (RL, índice 2), par de freno constante T_b = 180 N*m desde w0 = 60 rad/s,
	#    la energía disipada debe coincidir exactamente con ΔE_cinética = 0.5 * I * (w0^2 - w1^2).
	var t_brake := 180.0
	var w_init := 60.0
	var ref_ke_loss := 0.0
	var zeros_arr: Array[float] = [0.0, 0.0, 0.0, 0.0]
	var tb_arr: Array[float] = [t_brake, t_brake, t_brake, t_brake]
	for hz in [60, 120, 240]:
		var h_pt := 1.0 / float(hz)
		pt.current_gear = 0
		pt.clutch_engagement = 0.0
		pt.reset_compliance()
		var spins: Array[float] = [w_init, w_init, w_init, w_init]
		var total_bw_rl := 0.0
		for _step in hz:
			var r: Dictionary = pt.solve_rotation(
				h_pt, spins, inertias,
				zeros_arr,
				tb_arr,
				zeros_arr,
				Vector3.ZERO,
			)
			total_bw_rl += float((r["brake_work_j"] as Array)[2])
		var ke_loss := 0.5 * inertias[2] * (w_init * w_init - spins[2] * spins[2])
		if hz == 120:
			ref_ke_loss = ke_loss
		var rel_err := absf(total_bw_rl - ke_loss) / maxf(ke_loss, 1.0)
		_check(
			rel_err < 0.005,
			"trabajo de freno constante %d Hz: W=%.2f J vs ΔEc=%.2f J (err=%.4f%%)" % [hz, total_bw_rl, ke_loss, rel_err * 100.0],
		)
	_check(ref_ke_loss > 1000.0, "energía de frenado de referencia no trivial (%.1f J)" % ref_ke_loss)

	scene.queue_free()
	await process_frame


func _test_multifreq_convergence_and_energy() -> void:
	print("\n[2] Convergencia multifrecuencia y balance energético en vehículo real...")
	var profiles := [
		{"name": "120_120_120", "mech": 120, "tire": 120, "pt": 120},
		{"name": "240_120_120", "mech": 240, "tire": 120, "pt": 120},
		{"name": "120_120_240", "mech": 120, "tire": 120, "pt": 240},
		{"name": "240_240_240", "mech": 240, "tire": 240, "pt": 240},
	]

	# Escenario A: Bloqueo de frenos (25 m/s -> brake 0.90)
	var brake_res := {}
	for p in profiles:
		brake_res[p["name"]] = await _run_maneuver("straight_brake", int(p["mech"]), int(p["tire"]), int(p["pt"]))
	var ref_b: Dictionary = brake_res["120_120_120"]
	print("  BRAKE_CONVERGENCE ", JSON.stringify(brake_res))
	for p in profiles:
		var name: String = p["name"]
		var r: Dictionary = brake_res[name]
		var dist_rel := absf(float(r["brake_dist_m"]) - float(ref_b["brake_dist_m"])) / maxf(float(ref_b["brake_dist_m"]), 1.0)
		var bw_rel := absf(float(r["total_brake_work_j"]) - float(ref_b["total_brake_work_j"])) / maxf(float(ref_b["total_brake_work_j"]), 1.0)
		var imp_rel := absf(float(r["vertical_impulse_ns"]) - float(ref_b["vertical_impulse_ns"])) / maxf(float(ref_b["vertical_impulse_ns"]), 1.0)
		_check(dist_rel < 0.05, "brake %s distancia converge (%.2fm vs %.2fm, %.2f%%)" % [name, float(r["brake_dist_m"]), float(ref_b["brake_dist_m"]), dist_rel * 100.0])
		_check(bw_rel < 0.08, "brake %s trabajo de freno sin doble conteo (%.0f J vs %.0f J, %.2f%%)" % [name, float(r["total_brake_work_j"]), float(ref_b["total_brake_work_j"]), bw_rel * 100.0])
		_check(imp_rel < 0.02, "brake %s impulso vertical conservado (%.0f vs %.0f N·s)" % [name, float(r["vertical_impulse_ns"]), float(ref_b["vertical_impulse_ns"])])
		_check(absf(float(r["total_engine_work_j"]) - float(r["total_fuel_work_j"])) <= 1.0e-3, "brake %s engine_work == fuel_work" % name)

	# Escenario B: Aceleración y diferencial
	var accel_res := {}
	for p in profiles:
		accel_res[p["name"]] = await _run_maneuver("accel_diff", int(p["mech"]), int(p["tire"]), int(p["pt"]))
	var ref_a: Dictionary = accel_res["120_120_120"]
	print("  ACCEL_CONVERGENCE ", JSON.stringify(accel_res))
	for p in profiles:
		var name: String = p["name"]
		var r: Dictionary = accel_res[name]
		var spd_rel := absf(float(r["final_speed_m_s"]) - float(ref_a["final_speed_m_s"])) / maxf(float(ref_a["final_speed_m_s"]), 1.0)
		var rpm_rel := absf(float(r["final_rpm"]) - float(ref_a["final_rpm"])) / maxf(float(ref_a["final_rpm"]), 1.0)
		_check(spd_rel < 0.05, "accel_diff %s velocidad converge (%.2f vs %.2f m/s)" % [name, float(r["final_speed_m_s"]), float(ref_a["final_speed_m_s"])])
		_check(rpm_rel < 0.05, "accel_diff %s RPM converge (%.0f vs %.0f)" % [name, float(r["final_rpm"]), float(ref_a["final_rpm"])])

	# Escenario C: Baja velocidad (estabilidad sin oscilación de spin)
	for p in profiles:
		var name: String = p["name"]
		var r := await _run_maneuver("low_speed", int(p["mech"]), int(p["tire"]), int(p["pt"]))
		_check(
			float(r["max_abs_spin_rad_s"]) < 15.0 and float(r["final_speed_m_s"]) < 2.0,
			"low_speed %s estable sin oscilación (max_spin=%.2f final_v=%.3f)" % [name, float(r["max_abs_spin_rad_s"]), float(r["final_speed_m_s"])],
		)

	# Escenario D: Freno motor
	var eb_res := {}
	for p in profiles:
		eb_res[p["name"]] = await _run_maneuver("engine_brake", int(p["mech"]), int(p["tire"]), int(p["pt"]))
	var ref_e: Dictionary = eb_res["120_120_120"]
	print("  ENGINE_BRAKE_CONVERGENCE ", JSON.stringify(eb_res))
	for p in profiles:
		var name: String = p["name"]
		var r: Dictionary = eb_res[name]
		var spd_rel := absf(float(r["final_speed_m_s"]) - float(ref_e["final_speed_m_s"])) / maxf(float(ref_e["final_speed_m_s"]), 1.0)
		_check(spd_rel < 0.05, "engine_brake %s velocidad converge (%.2f vs %.2f m/s)" % [name, float(r["final_speed_m_s"]), float(ref_e["final_speed_m_s"])])

	# Escenario E: Balance de impulso vertical en reposo asentado (M*g*T) en 120/120/120, 240/120/120 y 120/60/120
	for p in [
		{"name": "120_120_120", "mech": 120, "tire": 120, "pt": 120},
		{"name": "240_120_120", "mech": 240, "tire": 120, "pt": 120},
		{"name": "120_60_120", "mech": 120, "tire": 60, "pt": 120},
	]:
		var r := await _run_maneuver("static_weight", int(p["mech"]), int(p["tire"]), int(p["pt"]))
		var expected_imp: float = float(r["expected_weight_impulse_ns"])
		var imp_err := absf(float(r["vertical_impulse_ns"]) - expected_imp) / maxf(expected_imp, 1.0)
		_check(
			imp_err < 0.015,
			"static_weight %s ∫Fz dt=%.1f vs M*g*T=%.1f N·s (err=%.3f%%)" % [p["name"], float(r["vertical_impulse_ns"]), expected_imp, imp_err * 100.0],
		)


func _run_maneuver(maneuver: String, mech_hz: int, tire_hz: int, pt_hz: int) -> Dictionary:
	var scene = SCENE.instantiate()
	root.add_child(scene)
	for _f in 240:
		await physics_frame
		if scene.session_ready:
			break
	scene.input_controller.set_physics_process(false)
	var car = scene.vehicle
	car.prepare_for_stage()
	var sim = car.simulation
	sim.configure_contact_schedule("", "original")
	sim.configured_substeps_per_tick = 0
	sim.substep_orchestrator.adaptive_substeps_enabled = false
	sim.configured_substep_hz = mech_hz
	sim.configured_tangential_tire_hz = tire_hz
	sim.configured_powertrain_hz = pt_hz
	sim.substep_planner_mode = FordRallyVehicleSimulation.SUBSTEP_PLANNER_ORCHESTRATOR

	var origin := Vector3(-25.0, scene.spawn_position().y, 0.0)
	var init_speed := 0.0
	var ticks := 240
	var gear := 0
	var auto_t := false

	match maneuver:
		"straight_brake":
			init_speed = 25.0
			ticks = 240
			gear = 0
		"accel_diff":
			init_speed = 6.0
			ticks = 240
			gear = 2
			auto_t = true
		"low_speed":
			init_speed = 1.5
			ticks = 180
			gear = 0
		"engine_brake":
			init_speed = 18.0
			ticks = 240
			gear = 2
		"static_weight":
			init_speed = 0.0
			ticks = 240
			gear = 0

	car._reset_to_transform(Transform3D(Basis.IDENTITY, origin))
	car.freeze = false
	car._reset_pending = false
	car.automatic_transmission = auto_t
	car.linear_velocity = Vector3(0.0, 0.0, -init_speed)
	car.angular_velocity = Vector3.ZERO
	car.throttle_input = 0.0
	car.brake_input = 0.0
	car.steering_input = 0.0
	sim.powertrain_model.current_gear = gear
	if init_speed > 0.0:
		for i in 4:
			var w := init_speed / maxf(float(sim.wheel_radii[i]), 0.1)
			sim.wheel_spins[i] = w
			sim.tire_belt_spins[i] = w
	if maneuver == "static_weight":
		for _s in 120:
			await physics_frame

	sim.audit_substep_metrics = true
	sim.reset_substep_audit()

	var dt := 1.0 / 120.0
	var vertical_impulse_ns := 0.0
	var brake_start_z: float = car.global_position.z
	var first_lockup := -1
	var max_abs_spin := 0.0

	for tick in ticks:
		match maneuver:
			"straight_brake":
				car.throttle_input = 0.0
				car.steering_input = 0.0
				car.brake_input = 0.90 if tick >= 24 else 0.0
				if tick == 24:
					brake_start_z = car.global_position.z
			"accel_diff":
				car.throttle_input = 0.70
				car.brake_input = 0.0
				car.steering_input = 0.10
			"low_speed", "engine_brake", "static_weight":
				car.throttle_input = 0.0
				car.brake_input = 0.0
				car.steering_input = 0.0
		await physics_frame
		for i in 4:
			vertical_impulse_ns += float(sim.wheel_loads[i]) * dt
			var sp := float(sim.wheel_spins[i])
			max_abs_spin = maxf(max_abs_spin, absf(sp))
			if maneuver == "straight_brake" and tick >= 24 and first_lockup < 0 and sp < 1.0:
				first_lockup = tick

	var total_mass_kg := float(sim.mass_model.resolve(
		sim.thermal_model.fuel_remaining_litres * sim.mass_model.fuel_density_kg_per_litre
	).get("vehicle_total_mass_kg", 970.0))
	var out := {
		"brake_dist_m": absf(car.global_position.z - brake_start_z),
		"first_lockup_tick": first_lockup,
		"final_speed_m_s": car.linear_velocity.length(),
		"final_rpm": float(sim.powertrain_model.engine_rpm),
		"max_abs_spin_rad_s": max_abs_spin,
		"vertical_impulse_ns": vertical_impulse_ns,
		"expected_weight_impulse_ns": total_mass_kg * 9.80665 * float(ticks) * dt,
		"total_brake_work_j": float(sim.substep_audit["total_brake_work_j"]),
		"total_tire_friction_work_j": float(sim.substep_audit["total_tire_friction_work_j"]),
		"total_radial_work_j": float(sim.substep_audit["total_radial_work_j"]),
		"total_ejection_work_j": float(sim.substep_audit["total_ejection_work_j"]),
		"total_engine_work_j": float(sim.substep_audit["total_engine_work_j"]),
		"total_fuel_work_j": float(sim.substep_audit["total_fuel_work_j"]),
		"powertrain_calls": int(sim.substep_audit["powertrain_calls"]),
		"powertrain_integrated_s": float(sim.substep_audit["powertrain_integrated_s"]),
	}
	scene.queue_free()
	await process_frame
	return out
