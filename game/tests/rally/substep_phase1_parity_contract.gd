extends SceneTree
## substep_phase1_parity_contract.gd — Contrato de Fase 1 del orquestador de subpasos.
##
## Verifica:
##   1. Grafo de dependencias válido y orden topológico exacto de 7 fases.
##   2. Modo sombra (SUBSTEP_PLANNER_SHADOW): 0 discrepancias frente a la ruta legada
##      sin ejecutar dos veces la física.
##   3. Paridad por tick entre SUBSTEP_PLANNER_LEGACY y SUBSTEP_PLANNER_ORCHESTRATOR
##      en los 4 escenarios de referencia a 120/120/120 Hz (cargas, fuerzas, velocidades
##      de rueda, RPM, movimiento del chasis, eventos, llamadas y ruta nativa).
##   4. Coste CPU p50 / p95 / p99 sin instrumentar (3 repeticiones alternadas).
##
## Uso:
##   godot --headless --fixed-fps 120 --path game --script res://tests/rally/substep_phase1_parity_contract.gd

const SCENE := preload("res://scenes/rally/rally_proving_ground_fulvia.tscn")
const SubstepOrchestrator = preload("res://scripts/physics/vehicle_substep_orchestrator.gd")
const SCENARIOS := ["idle_drop", "nose_landing", "straight_brake", "sustained_corner"]
const CPU_REPS := 3

var failed := false


func _initialize() -> void:
	call_deferred("_run")


func _fail(msg: String) -> void:
	failed = true
	push_error("PHASE1_FAIL: " + msg)


func _run() -> void:
	Engine.physics_ticks_per_second = 120

	# 1. Validación estática del grafo de dependencias del orquestador.
	var orch: SubstepOrchestrator = SubstepOrchestrator.new()
	if not orch.graph_valid or orch.phase_order.size() != 7:
		_fail("Invalid orchestrator phase graph: valid=%s order=%s" % [str(orch.graph_valid), str(orch.phase_order)])
	else:
		for i in 7:
			if orch.phase_order[i] != i:
				_fail("Unexpected phase order at %d: %s" % [i, str(orch.phase_order)])
				break
	print("PHASE1_GRAPH ", {"valid": orch.graph_valid, "order": Array(orch.phase_order)})

	# 2 y 3. Paridad por tick: LEGACY vs SHADOW vs ORCHESTRATOR en los 4 escenarios.
	for scenario in SCENARIOS:
		var legacy := await _run_scenario(scenario, FordRallyVehicleSimulation.SUBSTEP_PLANNER_LEGACY, true)
		var shadow := await _run_scenario(scenario, FordRallyVehicleSimulation.SUBSTEP_PLANNER_SHADOW, true)
		var orchestrator := await _run_scenario(scenario, FordRallyVehicleSimulation.SUBSTEP_PLANNER_ORCHESTRATOR, true)

		var expected_ticks: int = legacy["ticks"]
		if int(shadow["shadow_mismatches"]) != 0:
			_fail("Shadow mismatch in %s: count=%d first=%s" % [
				scenario, int(shadow["shadow_mismatches"]), str(shadow["first_shadow_mismatch"])])
		if int(shadow["shadow_tick_comparisons"]) != expected_ticks or int(shadow["shadow_substep_comparisons"]) != expected_ticks:
			_fail("Shadow comparison count in %s: tick=%d substep=%d expected=%d" % [
				scenario, int(shadow["shadow_tick_comparisons"]), int(shadow["shadow_substep_comparisons"]), expected_ticks])

		var peak_shadow := _compare_traces(scenario + ":legacy_vs_shadow", legacy, shadow)
		var peak_orch := _compare_traces(scenario + ":legacy_vs_orchestrator", legacy, orchestrator)
		_compare_audits(scenario + ":legacy_vs_orchestrator", legacy["audit"], orchestrator["audit"])
		_compare_events(scenario + ":legacy_vs_orchestrator", legacy["events"], orchestrator["events"])

		print("PHASE1_PARITY ", JSON.stringify({
			"scenario": scenario,
			"ticks": expected_ticks,
			"shadow_tick_checks": shadow["shadow_tick_comparisons"],
			"shadow_substep_checks": shadow["shadow_substep_comparisons"],
			"shadow_mismatches": shadow["shadow_mismatches"],
			"peak_diff_shadow": peak_shadow,
			"peak_diff_orchestrator": peak_orch,
			"native_legacy": legacy["audit"].get("native_substeps", 0),
			"native_orchestrator": orchestrator["audit"].get("native_substeps", 0),
		}))

	# 4. Comparación de coste CPU sin instrumentación interna (3 reps alternadas).
	var cpu_legacy: Array[int] = []
	var cpu_orch: Array[int] = []
	for scenario in SCENARIOS:
		for rep in CPU_REPS:
			if rep % 2 == 0:
				var l_run := await _run_scenario(scenario, FordRallyVehicleSimulation.SUBSTEP_PLANNER_LEGACY, false)
				var o_run := await _run_scenario(scenario, FordRallyVehicleSimulation.SUBSTEP_PLANNER_ORCHESTRATOR, false)
				for s in l_run["step_us"]:
					cpu_legacy.append(int(s))
				for s in o_run["step_us"]:
					cpu_orch.append(int(s))
			else:
				var o_run := await _run_scenario(scenario, FordRallyVehicleSimulation.SUBSTEP_PLANNER_ORCHESTRATOR, false)
				var l_run := await _run_scenario(scenario, FordRallyVehicleSimulation.SUBSTEP_PLANNER_LEGACY, false)
				for s in o_run["step_us"]:
					cpu_orch.append(int(s))
				for s in l_run["step_us"]:
					cpu_legacy.append(int(s))

	var p_leg := _percentiles(cpu_legacy)
	var p_orc := _percentiles(cpu_orch)
	print("PHASE1_CPU_US ", JSON.stringify({
		"legacy_us": p_leg,
		"orchestrator_us": p_orc,
		"p50_delta_pct": 100.0 * float(int(p_orc["p50"]) - int(p_leg["p50"])) / maxf(float(p_leg["p50"]), 1.0),
		"p95_delta_pct": 100.0 * float(int(p_orc["p95"]) - int(p_leg["p95"])) / maxf(float(p_leg["p95"]), 1.0),
	}))
	print("PHASE1_CONTRACT_STATUS ", "PASS" if not failed else "FAIL")
	quit(1 if failed else 0)


func _compare_traces(label: String, a: Dictionary, b: Dictionary) -> float:
	var rows_a: Array = a["rows"]
	var rows_b: Array = b["rows"]
	if rows_a.size() != rows_b.size() or rows_a.is_empty():
		_fail("%s row count mismatch %d vs %d" % [label, rows_a.size(), rows_b.size()])
		return 1.0e9
	var peak := 0.0
	for tick in rows_a.size():
		var ra: Array = rows_a[tick]
		var rb: Array = rows_b[tick]
		for k in ra.size():
			var va := float(ra[k])
			var vb := float(rb[k])
			var diff := absf(va - vb)
			peak = maxf(peak, diff)
			if not is_finite(va) or not is_finite(vb) or not is_equal_approx(va, vb):
				_fail("%s first divergence tick=%d field=%d a=%.12f b=%.12f diff=%.12g" % [label, tick, k, va, vb, diff])
				return peak
	return peak


func _compare_audits(label: String, a: Dictionary, b: Dictionary) -> void:
	for key in [
		"ticks", "mechanical_substeps", "powertrain_calls",
		"tire_thermal_calls", "engine_thermal_calls", "fuel_calls",
		"native_substeps", "non_native_substeps",
		"contact_queries", "contact_overlap_queries", "held_wheel_slots",
	]:
		if int(a.get(key, -1)) != int(b.get(key, -2)):
			_fail("%s audit[%s] mismatch: %s vs %s" % [label, key, str(a.get(key)), str(b.get(key))])
	for arr_key in ["tire_wheel_eval_calls", "tire_wheel_unloaded_eval_calls", "tire_wheel_cached_calls"]:
		var aa: Array = a.get(arr_key, [])
		var bb: Array = b.get(arr_key, [])
		if aa != bb:
			_fail("%s audit[%s] mismatch: %s vs %s" % [label, arr_key, str(aa), str(bb)])


func _compare_events(label: String, a: Dictionary, b: Dictionary) -> void:
	for key in ["first_body_tick", "first_lockup_tick"]:
		if int(a.get(key, -99)) != int(b.get(key, -98)):
			_fail("%s event[%s] mismatch: %s vs %s" % [label, key, str(a.get(key)), str(b.get(key))])


func _run_scenario(scenario: String, planner_mode: int, capture_trace: bool) -> Dictionary:
	var scene = SCENE.instantiate()
	root.add_child(scene)
	for _f in 240:
		await physics_frame
		if scene.session_ready:
			break
	if not scene.session_ready:
		scene.queue_free()
		_fail("Proving ground failed to initialize for %s" % scenario)
		return {"ticks": 0, "rows": [], "audit": {}, "events": {}, "step_us": []}

	scene.input_controller.set_physics_process(false)
	var car = scene.vehicle
	car.diagnostic_body_contacts_enabled = true
	car.prepare_for_stage()
	var sim = car.simulation
	sim.configure_contact_schedule("", "original")
	sim.configured_substeps_per_tick = 0
	sim.substep_orchestrator.adaptive_substeps_enabled = false
	sim.configured_substep_hz = 120
	sim.configured_powertrain_hz = 120
	sim.configured_tangential_tire_hz = 120
	sim.native_wheels = true
	sim.substep_planner_mode = planner_mode
	sim.substep_orchestrator.reset_shadow_stats()

	var spawn_y: float = scene.spawn_position().y
	var ticks := 240
	var start_pos := Vector3(-25.0, spawn_y, 0.0)
	var start_basis := Basis.IDENTITY
	var start_vel := Vector3.ZERO
	var match_wheel_spin_speed := 0.0

	match scenario:
		"idle_drop":
			ticks = 240
			start_pos = Vector3(-25.0, spawn_y + 0.5, 0.0)
		"nose_landing":
			ticks = 120
			start_pos = Vector3(-25.0, spawn_y + 2.0, 0.0)
			start_basis = Basis(Vector3.RIGHT, deg_to_rad(-10.0))
			start_vel = Vector3(0.0, -8.0, -35.0)
		"straight_brake":
			ticks = 300
			start_pos = Vector3(-25.0, spawn_y, 0.0)
			start_vel = Vector3(0.0, 0.0, -25.0)
			match_wheel_spin_speed = 25.0
		"sustained_corner":
			ticks = 480
			start_pos = Vector3(-25.0, spawn_y, 0.0)
			start_vel = Vector3(0.0, 0.0, -14.0)
			match_wheel_spin_speed = 14.0

	car._reset_to_transform(Transform3D(start_basis, start_pos))
	car.freeze = false
	car._reset_pending = false
	car.automatic_transmission = (scenario == "sustained_corner")
	car.linear_velocity = start_vel
	car.angular_velocity = Vector3.ZERO
	car.throttle_input = 0.0
	car.brake_input = 0.0
	car.steering_input = 0.0
	if scenario == "sustained_corner":
		sim.powertrain_model.current_gear = 2
	if match_wheel_spin_speed > 0.0:
		for i in 4:
			var w := match_wheel_spin_speed / maxf(float(sim.wheel_radii[i]), 0.1)
			sim.wheel_spins[i] = w
			sim.tire_belt_spins[i] = w

	sim.audit_step_timing_only = not capture_trace
	sim.audit_substep_metrics = capture_trace
	sim.profile_tire_transients = false
	if capture_trace:
		sim.reset_substep_audit()

	var rows := []
	var step_us: Array[int] = []
	var first_body_tick := -1
	var first_lockup_tick := -1

	for tick in ticks:
		match scenario:
			"idle_drop", "nose_landing":
				car.throttle_input = 0.0
				car.brake_input = 0.0
				car.steering_input = 0.0
			"straight_brake":
				car.throttle_input = 0.0
				car.steering_input = 0.0
				car.brake_input = 0.90 if tick >= 30 else 0.0
			"sustained_corner":
				car.throttle_input = 0.45 if tick >= 30 else 0.15
				car.brake_input = 0.0
				car.steering_input = 0.35 if tick >= 30 else 0.0

		await physics_frame
		if not capture_trace:
			step_us.append(int(sim.audit_last_step_us))
			continue

		var rig = sim.unsprung_rig
		var body_imp: float = car.last_body_contact_vertical_impulse_ns
		if body_imp > 1.0 and first_body_tick < 0:
			first_body_tick = tick
		var row := [
			car.global_position.x, car.global_position.y, car.global_position.z,
			car.linear_velocity.x, car.linear_velocity.y, car.linear_velocity.z,
			car.angular_velocity.x, car.angular_velocity.y, car.angular_velocity.z,
			float(sim.powertrain_model.engine_rpm),
			float(sim.powertrain_model.engine_torque_nm),
			float(sim._last_front_road_torque_nm),
			body_imp,
		]
		for i in 4:
			var sp := float(sim.wheel_spins[i])
			if tick >= 30 and first_lockup_tick < 0 and sp < 1.0:
				first_lockup_tick = tick
			row.append_array([
				float(sim.wheel_loads[i]),
				sp,
				float(rig.q[i]),
				float(rig.s_defl[i]),
				float(sim.wheel_slips[i].x),
				float(sim.wheel_slips[i].y),
				float(sim.suspension_model.ic_hub_forces_n[i]),
				float(sim.suspension_model.compliance_toe_rad[i]),
				float(sim.thermal_model.tire_states[i].get("carcass_c", 0.0)),
			])
		rows.append(row)

	var out := {
		"ticks": ticks,
		"rows": rows,
		"step_us": step_us,
		"audit": sim.substep_audit.duplicate(true) if capture_trace else {},
		"events": {"first_body_tick": first_body_tick, "first_lockup_tick": first_lockup_tick},
		"shadow_tick_comparisons": sim.substep_orchestrator.shadow_tick_comparisons,
		"shadow_substep_comparisons": sim.substep_orchestrator.shadow_substep_comparisons,
		"shadow_mismatches": sim.substep_orchestrator.shadow_mismatches,
		"first_shadow_mismatch": sim.substep_orchestrator.first_shadow_mismatch,
	}
	scene.queue_free()
	await process_frame
	return out


func _percentiles(values: Array[int]) -> Dictionary:
	if values.is_empty():
		return {"n": 0, "p50": 0, "p95": 0, "p99": 0, "max": 0}
	var s := values.duplicate()
	s.sort()
	var n := s.size()
	return {
		"n": n,
		"p50": s[n >> 1],
		"p95": s[int(float(n) * 0.95)],
		"p99": s[int(float(n) * 0.99)],
		"max": s[n - 1],
	}
