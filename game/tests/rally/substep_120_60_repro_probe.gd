extends SceneTree
## substep_120_60_repro_probe.gd — Prueba aislada de Fase 0 para el caso mínimo 120/60 Hz
## e inventario de desfases de un paso.
##
## Uso:
##   godot --headless --fixed-fps 120 --path game --script res://tests/rally/substep_120_60_repro_probe.gd
##   godot --headless --fixed-fps 120 --path game --script res://tests/rally/substep_120_60_repro_probe.gd -- --expect-fixed

const SCENE := preload("res://scenes/rally/rally_proving_ground_fulvia.tscn")
const SIM_TICKS := 1200 # 10.0 s exactos a 120 Hz
const SETTLE_TICKS := 60


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	Engine.physics_ticks_per_second = 120
	var expect_fixed := OS.get_cmdline_user_args().has("--expect-fixed") or FordRallyVehicleSimulation._default_substep_planner_mode() == FordRallyVehicleSimulation.SUBSTEP_PLANNER_ORCHESTRATOR
	var ctrl := await _run_case("control_120_120", 120)
	var repro := await _run_case("case_120_60", 60)
	var payload := {
		"expect_fixed": expect_fixed,
		"sim_ticks": SIM_TICKS,
		"sim_seconds_expected": float(SIM_TICKS) / 120.0,
		"control_120_120": ctrl,
		"case_120_60": repro,
	}
	print("SUBSTEP_REPRO_120_60 ", JSON.stringify(payload))

	var ok := true
	if ctrl.is_empty() or repro.is_empty():
		push_error("Failed to initialize proving ground")
		quit(1)
		return

	# Control 120/120 Hz debe integrar exactamente 10.0 s en 1200 evaluaciones y 100 % nativo.
	var ctrl_evals: Array = ctrl["audit"]["tire_wheel_eval_calls"]
	var ctrl_int: Array = ctrl["audit"]["tire_wheel_integrated_s"]
	for i in 4:
		if int(ctrl_evals[i]) != SIM_TICKS:
			push_error("Control 120/120 wheel %d evals=%d expected=%d" % [i, int(ctrl_evals[i]), SIM_TICKS])
			ok = false
		if absf(float(ctrl_int[i]) - 10.0) > 0.02:
			push_error("Control 120/120 wheel %d integrated_s=%.4f expected=10.0" % [i, float(ctrl_int[i])])
			ok = false
	if int(ctrl["audit"]["native_substeps"]) != SIM_TICKS:
		push_error("Control 120/120 native_substeps=%d expected=%d" % [int(ctrl["audit"]["native_substeps"]), SIM_TICKS])
		ok = false

	# Verificar que los 4 desfases de un paso del inventario tienen actividad real en pista.
	var lags: Dictionary = ctrl["one_step_lags"]
	for key in ["max_abs_front_road_torque_nm", "max_abs_chassis_reaction_nm", "max_abs_compliance_toe_rad", "max_abs_wheel_spin_rad_s"]:
		if float(lags.get(key, 0.0)) <= 1.0e-5:
			push_error("Expected non-zero one-step lag state for %s (got %.6f)" % [key, float(lags.get(key, 0.0))])
			ok = false

	var r_evals: Array = repro["audit"]["tire_wheel_eval_calls"]
	var r_cached: Array = repro["audit"]["tire_wheel_cached_calls"]
	var r_int: Array = repro["audit"]["tire_wheel_integrated_s"]
	if expect_fixed:
		for i in 4:
			if int(r_evals[i]) != 600:
				push_error("Fixed 120/60 wheel %d evals=%d expected=600" % [i, int(r_evals[i])])
				ok = false
			if int(r_cached[i]) != 600:
				push_error("Fixed 120/60 wheel %d cached=%d expected=600" % [i, int(r_cached[i])])
				ok = false
			if absf(float(r_int[i]) - 10.0) > 0.02:
				push_error("Fixed 120/60 wheel %d integrated_s=%.4f expected=10.0" % [i, float(r_int[i])])
				ok = false
	else:
		# Fase 0: confirmar que reproducimos el defecto exacto documentado en el plan.
		for i in 4:
			if int(r_evals[i]) != SIM_TICKS:
				push_error("Repro 120/60 expected bug evals=%d got=%d" % [SIM_TICKS, int(r_evals[i])])
				ok = false
			if int(r_cached[i]) != 0:
				push_error("Repro 120/60 expected blocked cache=0 got=%d" % int(r_cached[i]))
				ok = false
			if absf(float(r_int[i]) - 20.0) > 0.05:
				push_error("Repro 120/60 expected ~20.0s double integration got=%.4f" % float(r_int[i]))
				ok = false
		var reasons: Dictionary = repro["audit"]["native_fallback_reasons"]
		if int(reasons.get("tire_stride_gt_1", 0)) != SIM_TICKS:
			push_error("Repro 120/60 expected tire_stride_gt_1=%d got=%s" % [SIM_TICKS, str(reasons)])
			ok = false

	print("SUBSTEP_REPRO_120_60_STATUS ", "PASS" if ok else "FAIL")
	quit(0 if ok else 1)


func _run_case(label: String, tire_hz: int) -> Dictionary:
	var scene = SCENE.instantiate()
	root.add_child(scene)
	for _f in 240:
		await physics_frame
		if scene.session_ready:
			break
	if not scene.session_ready:
		scene.queue_free()
		return {}
	scene.input_controller.set_physics_process(false)
	var car = scene.vehicle
	car.prepare_for_stage()
	var sim = car.simulation
	sim.configure_contact_schedule("", "original")
	sim.configured_substeps_per_tick = 0
	sim.substep_orchestrator.adaptive_substeps_enabled = false
	sim.configured_substep_hz = 120
	sim.configured_powertrain_hz = 120
	sim.configured_tangential_tire_hz = tire_hz
	sim.native_wheels = true

	var origin := Vector3(-25.0, scene.spawn_position().y, 0.0)
	car._reset_to_transform(Transform3D(Basis.IDENTITY, origin))
	car.freeze = false
	car._reset_pending = false
	car.automatic_transmission = true
	car.linear_velocity = Vector3(0.0, 0.0, -8.0)
	car.angular_velocity = Vector3.ZERO
	car.throttle_input = 0.0
	car.brake_input = 0.0
	car.steering_input = 0.0
	sim.powertrain_model.current_gear = 2
	for i in 4:
		var w := 8.0 / maxf(float(sim.wheel_radii[i]), 0.1)
		sim.wheel_spins[i] = w
		sim.tire_belt_spins[i] = w

	for _s in SETTLE_TICKS:
		await physics_frame

	sim.audit_substep_metrics = true
	sim.reset_substep_audit()

	var lags := {
		"max_abs_front_road_torque_nm": 0.0,
		"max_abs_chassis_reaction_nm": 0.0,
		"max_abs_driveshaft_roll_nm": 0.0,
		"max_abs_compliance_toe_rad": 0.0,
		"max_abs_compliance_camber_rad": 0.0,
		"max_abs_wheel_spin_rad_s": 0.0,
		"max_abs_belt_spin_diff_rad_s": 0.0,
	}

	for tick in SIM_TICKS:
		# Conducción suave y estable que mantiene las 4 ruedas cargadas todo el recorrido.
		car.throttle_input = 0.18 if tick < 300 else 0.10
		car.brake_input = 0.0
		car.steering_input = 0.08 * sin(float(tick) * 0.015)
		await physics_frame
		lags["max_abs_front_road_torque_nm"] = maxf(float(lags["max_abs_front_road_torque_nm"]), absf(float(sim._last_front_road_torque_nm)))
		lags["max_abs_chassis_reaction_nm"] = maxf(float(lags["max_abs_chassis_reaction_nm"]), sim.powertrain_model.chassis_reaction_torque_local_nm.length())
		lags["max_abs_driveshaft_roll_nm"] = maxf(float(lags["max_abs_driveshaft_roll_nm"]), absf(float(sim.powertrain_model.driveshaft_roll_torque_nm)))
		for i in 4:
			lags["max_abs_compliance_toe_rad"] = maxf(float(lags["max_abs_compliance_toe_rad"]), absf(float(sim.suspension_model.compliance_toe_rad[i])))
			lags["max_abs_compliance_camber_rad"] = maxf(float(lags["max_abs_compliance_camber_rad"]), absf(float(sim.suspension_model.compliance_camber_rad[i])))
			lags["max_abs_wheel_spin_rad_s"] = maxf(float(lags["max_abs_wheel_spin_rad_s"]), absf(float(sim.wheel_spins[i])))
			lags["max_abs_belt_spin_diff_rad_s"] = maxf(float(lags["max_abs_belt_spin_diff_rad_s"]), absf(float(sim.wheel_spins[i]) - float(sim.tire_belt_spins[i])))

	var result := {
		"label": label,
		"configured_substep_hz": sim.configured_substep_hz,
		"configured_tangential_tire_hz": sim.configured_tangential_tire_hz,
		"configured_powertrain_hz": sim.configured_powertrain_hz,
		"final_speed_m_s": car.linear_velocity.length(),
		"final_pos": [car.global_position.x, car.global_position.y, car.global_position.z],
		"final_tire_carcass_c": [
			float(sim.thermal_model.tire_states[0].get("carcass_c", 0.0)),
			float(sim.thermal_model.tire_states[1].get("carcass_c", 0.0)),
			float(sim.thermal_model.tire_states[2].get("carcass_c", 0.0)),
			float(sim.thermal_model.tire_states[3].get("carcass_c", 0.0)),
		],
		"audit": sim.substep_audit.duplicate(true),
		"one_step_lags": lags,
	}
	scene.queue_free()
	await process_frame
	return result
