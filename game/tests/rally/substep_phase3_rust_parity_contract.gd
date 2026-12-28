extends SceneTree
## substep_phase3_rust_parity_contract.gd — Contrato de Fase 3:
##   1. Verifica que _prepare_wheel_chassis(h, dt_elasto) recalcula el coeficiente de
##      elastocinemática al cambiar h (120 -> 240 -> 480 Hz).
##   2. Paridad Rust vs GDScript a 240/240/240 Hz (Perfil C), 240/120/120 Hz (Perfil A con caché
##      nativa step_wheels_4_cached), 240/240/120 Hz (Perfil B) y 120/60/120 Hz.
##   3. Confirma 100 % de ejecución nativa Rust (non_native_substeps == 0) en todos los perfiles.
##   4. Prueba aterrizaje de rueda entre dos consultas geométricas a 240 Hz internos (Rust vs GDScript).
##
## Uso:
##   godot --headless --fixed-fps 120 --path game --script res://tests/rally/substep_phase3_rust_parity_contract.gd

const SCENE := preload("res://scenes/rally/rally_proving_ground_fulvia.tscn")
const SubstepOrchestrator := preload("res://scripts/physics/vehicle_substep_orchestrator.gd")

var failures: Array[String] = []


func _initialize() -> void:
	call_deferred("_run")


func _check(ok: bool, label: String) -> void:
	if not ok:
		failures.append(label)
		push_error("PHASE3_FAIL: " + label)
	else:
		print("  PASS: " + label)


func _run() -> void:
	Engine.physics_ticks_per_second = 120
	print("=== FASE 3: CONTRATO DE PARIDAD RUST MULTIFRECUENCIA Y CACHÉ ===")
	await _test_elasto_coeff_updates_with_dt()
	await _test_rust_vs_gdscript_profiles()
	await _test_fast_tires_and_backend_switch()
	print("SUBSTEP_PHASE3_CONTRACT_STATUS ", "PASS" if failures.is_empty() else ("FAIL (%d)" % failures.size()))
	quit(0 if failures.is_empty() else 1)


func _test_elasto_coeff_updates_with_dt() -> void:
	print("\n[1] Recálculo del coeficiente de elastocinemática en _prepare_wheel_chassis...")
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
	var tau0: float = sim.suspension_model._comp_tau[0]
	for hz in [120, 240, 480, 120]:
		var h := 1.0 / float(hz)
		sim._prepare_wheel_chassis(h, h)
		var got: float = sim._wheel_chassis[13]
		var exp: float = 1.0 - exp(-h / tau0)
		_check(
			absf(got - exp) < 1.0e-9 and absf(float(sim._wheel_chassis[80]) - h) < 1.0e-12,
			"_prepare_wheel_chassis(%d Hz) alpha=%.6f exp=%.6f" % [hz, got, exp],
		)
	scene.queue_free()
	await process_frame


func _test_rust_vs_gdscript_profiles() -> void:
	print("\n[2] Paridad Rust vs GDScript por perfil (A=240/120/120, B=240/240/120, C=240/240/240, 120/60/120)...")
	var cases := [
		{"name": "A_corner", "scenario": "sustained_corner", "mech": 240, "tire": 120, "pt": 120, "ticks": 180},
		{"name": "B_brake", "scenario": "straight_brake", "mech": 240, "tire": 240, "pt": 120, "ticks": 180},
		{"name": "C_landing_between_queries", "scenario": "moving_drop", "mech": 240, "tire": 240, "pt": 240, "ticks": 120},
		{"name": "C_corner", "scenario": "sustained_corner", "mech": 240, "tire": 240, "pt": 240, "ticks": 180},
		{"name": "120_60_cached", "scenario": "sustained_corner", "mech": 120, "tire": 60, "pt": 120, "ticks": 180},
	]
	for c in cases:
		var rust_run := await _run_profile(c["scenario"], int(c["mech"]), int(c["tire"]), int(c["pt"]), int(c["ticks"]), true)
		var gd_run := await _run_profile(c["scenario"], int(c["mech"]), int(c["tire"]), int(c["pt"]), int(c["ticks"]), false)
		var expected_substeps: int = int(c["ticks"]) * (int(c["mech"]) / 120)
		var nat_steps: int = int(rust_run["audit"]["native_substeps"])
		var non_nat: int = int(rust_run["audit"]["non_native_substeps"])
		_check(
			nat_steps == expected_substeps and non_nat == 0,
			"%s 100%% Rust nativo (%d/%d, fallbacks=%s)" % [c["name"], nat_steps, expected_substeps, str(rust_run["audit"]["native_fallback_reasons"])],
		)
		if int(c["tire"]) < int(c["mech"]):
			var cached0: int = int((rust_run["audit"]["tire_wheel_cached_calls"] as Array)[0])
			_check(cached0 > 0, "%s usó caché nativa step_wheels_4_cached (cached_FL=%d)" % [c["name"], cached0])

		var max_rel := 0.0
		var max_abs := 0.0
		var worst_field := -1
		var worst_tick := -1
		var first_diff_info := ""
		var rows_r: Array = rust_run["rows"]
		var rows_g: Array = gd_run["rows"]
		for t in mini(rows_r.size(), rows_g.size()):
			var rr: Array = rows_r[t]
			var rg: Array = rows_g[t]
			for k in rr.size():
				var a := float(rr[k])
				var b := float(rg[k])
				var d := absf(a - b)
				var rel := d / maxf(maxf(absf(a), absf(b)), 1.0)
				if d > 1.0e-6 and first_diff_info.is_empty():
					first_diff_info = "first_diff tick=%d field=%d rust=%.9f gd=%.9f" % [t, k, a, b]
				if rel > max_rel:
					max_rel = rel
					max_abs = d
					worst_field = k
					worst_tick = t
		if not first_diff_info.is_empty():
			print("  DIAG ", c["name"], " ", first_diff_info)
		# Tolerancia estricta (1e-4 relativo) por diferencias mínimas de orden f32/f64 en vectorización.
		_check(
			max_rel < 1.0e-4,
			"%s paridad Rust vs GDScript (max_rel=%.7f max_abs=%.7f tick=%d field=%d)" % [c["name"], max_rel, max_abs, worst_tick, worst_field],
		)


func _test_fast_tires_and_backend_switch() -> void:
	# El reloj aislado puede registrar 240 vencimientos aunque Brush solo avance 120 veces.
	for use_native in [true, false]:
		var fast := await _run_profile("straight_brake", 120, 240, 120, 120, use_native)
		var audit: Dictionary = fast.audit
		_check(fast.tire_hits == 240 and absf(float(fast.tire_elapsed) - 1.0) < 1e-6
			and int(audit.native_substeps if use_native else audit.non_native_substeps) == 240,
			"120/240: 240 cierres y 1 s de reloj en la ruta solicitada")
		for i in 4:
			var calls := int(audit.tire_wheel_eval_calls[i])
			var elapsed := float(audit.tire_wheel_integrated_s[i])
			# Se permiten los primeros pasos sin carga al soltar el coche.
			_check(calls >= 230 and calls <= 240 and absf(elapsed - calls / 240.0) < 1e-6,
				"120/240 native=%s rueda=%d: %d evaluaciones cargadas, %.6f s" % [use_native, i, calls, elapsed])

	for scenario in ["straight_brake", "sustained_corner"]:
		var reference := await _run_profile(scenario, 120, 60, 120, 120, true)
		var mixed := await _run_profile(scenario, 120, 60, 120, 120, true, true)
		_check(mixed.audit.native_substeps > 40 and mixed.audit.non_native_substeps > 40
			and mixed.audit.tire_wheel_cached_calls[0] > 40, scenario + " alterna rutas con caché")
		var worst := 0.0
		for t in 120:
			for k in 10: # Posición, velocidades y par de dirección en cada tick.
				var a := float(reference.rows[t][k])
				var b := float(mixed.rows[t][k])
				worst = maxf(worst, absf(a - b) / maxf(1.0, absf(a)))
		_check(worst < 1e-4, "%s Rust -> GDScript en reutilización: error %.9f" % [scenario, worst])


func _run_profile(scenario: String, mech_hz: int, tire_hz: int, pt_hz: int, ticks: int, use_native: bool, switch_on_reuse := false) -> Dictionary:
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
	sim.native_wheels = use_native
	sim.substep_planner_mode = FordRallyVehicleSimulation.SUBSTEP_PLANNER_ORCHESTRATOR

	var spawn_y: float = scene.spawn_position().y
	var start_pos := Vector3(-25.0, spawn_y, 0.0)
	var start_vel := Vector3.ZERO
	var auto_t := false
	var gear := 0
	match scenario:
		"moving_drop":
			start_pos = Vector3(-25.0, spawn_y + 0.5, 0.0)
			start_vel = Vector3(0.0, -4.0, -20.0)
		"straight_brake":
			start_vel = Vector3(0.0, 0.0, -25.0)
		"sustained_corner":
			start_vel = Vector3(0.0, 0.0, -14.0)
			auto_t = true
			gear = 2

	car._reset_to_transform(Transform3D(Basis.IDENTITY, start_pos))
	car.freeze = false
	car._reset_pending = false
	car.automatic_transmission = auto_t
	car.linear_velocity = start_vel
	car.angular_velocity = Vector3.ZERO
	car.throttle_input = 0.0
	car.brake_input = 0.0
	car.steering_input = 0.0
	sim.powertrain_model.current_gear = gear
	if start_vel.length() > 0.0:
		for i in 4:
			var w := start_vel.length() / maxf(float(sim.wheel_radii[i]), 0.1)
			sim.wheel_spins[i] = w
			sim.tire_belt_spins[i] = w

	sim.audit_substep_metrics = true
	sim.reset_substep_audit()

	var rows := []
	for tick in ticks:
		if switch_on_reuse:
			sim.native_wheels = tick == 0 or sim.substep_orchestrator.clock_phase(SubstepOrchestrator.ClockId.TIRE) != 0
		match scenario:
			"moving_drop":
				car.throttle_input = 0.0
				car.brake_input = 0.0
				car.steering_input = 0.0
			"straight_brake":
				car.throttle_input = 0.0
				car.steering_input = 0.0
				car.brake_input = 0.90 if tick >= 24 else 0.0
			"sustained_corner":
				car.throttle_input = 0.45 if tick >= 24 else 0.15
				car.brake_input = 0.0
				car.steering_input = 0.35 if tick >= 24 else 0.0
		await physics_frame
		var rig = sim.unsprung_rig
		var row := [
			car.global_position.x, car.global_position.y, car.global_position.z,
			car.linear_velocity.x, car.linear_velocity.y, car.linear_velocity.z,
			car.angular_velocity.x, car.angular_velocity.y, car.angular_velocity.z,
			float(sim._last_front_road_torque_nm),
		]
		for i in 4:
			row.append_array([
				float(sim.wheel_loads[i]),
				float(sim.wheel_spins[i]),
				float(rig.q[i]),
				float(rig.s_defl[i]),
				float(sim.wheel_slips[i].x),
				float(sim.wheel_slips[i].y),
				float(sim.suspension_model.compliance_toe_rad[i]),
				float(sim.thermal_model.tire_states[i].get("carcass_c", 0.0)),
			])
		rows.append(row)

	var out := {
		"rows": rows, "audit": sim.substep_audit.duplicate(true),
		"tire_hits": sim.substep_orchestrator.clock_eval_count(SubstepOrchestrator.ClockId.TIRE),
		"tire_elapsed": sim.substep_orchestrator.clock_integrated_s(SubstepOrchestrator.ClockId.TIRE),
	}
	scene.queue_free()
	await process_frame
	return out
