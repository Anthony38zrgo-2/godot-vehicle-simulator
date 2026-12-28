extends SceneTree
## substep_phase5_adaptive_contract.gd — Contrato y benchmark de Fase 5:
##   1. Independencia del planificador de contactos (fixed60 + contact_scheduler) respecto
##      a la paridad global de Engine.get_physics_frames().
##   2. FSM adaptativa determinista:
##      NORMAL (120 Hz) -> VUELO (120 Hz + rayo predictivo) -> PREATERRIZAJE (240 Hz)
##      -> IMPACTO (240 Hz) -> ESTABILIZACIÓN (240 Hz) -> NORMAL (120 Hz).
##   3. Histéresis de salida segura sin exigir las 4 ruedas apoyadas (3 ruedas apoyadas).
##   4. Comparativa de aterrizaje y coste CPU frente a 120 Hz fijo y 240 Hz fijo,
##      más determinismo con distintas tasas/desfases de renderizado.
##
## Uso:
##   godot --headless --fixed-fps 120 --path game --script res://tests/rally/substep_phase5_adaptive_contract.gd

const SubstepOrchestrator := preload("res://scripts/physics/vehicle_substep_orchestrator.gd")
const SCENE := preload("res://scenes/rally/rally_proving_ground_fulvia.tscn")

var _failures := 0


func _check(cond: bool, msg: String) -> void:
	if cond:
		print("  PASS: ", msg)
	else:
		_failures += 1
		push_error("FAIL: " + msg)
		print("  FAIL: ", msg)


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	Engine.physics_ticks_per_second = 120
	print("=== FASE 5: CONTACTOS UNIFICADOS Y RESOLUCIÓN ADAPTATIVA ===")

	_test_fsm_unit_and_3wheel_exit()
	await _test_fixed60_local_parity_independence()
	await _test_live_adaptive_vs_fixed()
	await _test_render_rate_determinism()

	print("SUBSTEP_PHASE5_CONTRACT_STATUS ", "PASS" if _failures == 0 else ("FAIL(%d)" % _failures))
	quit(0 if _failures == 0 else 1)


func _test_fsm_unit_and_3wheel_exit() -> void:
	var orch := SubstepOrchestrator.new()
	orch.configure(0, 120, 120, 120, 0.002)
	orch.adaptive_substeps_enabled = true
	orch.adaptive_record_transitions = true
	var dt := 1.0 / 120.0
	var zero_loads: Array[float] = [0.0, 0.0, 0.0, 0.0]
	var three_wheel_loads: Array[float] = [2500.0, 2500.0, 2400.0, 0.0]
	var high_v := PackedFloat64Array([1.2, 1.1, 0.9, 0.0])
	var calm_v := PackedFloat64Array([0.05, 0.04, 0.06, 0.0])

	# 1. Start NORMAL grounded -> 120 Hz
	orch.advance_vehicle_tick()
	orch.update_adaptive_fsm(dt, 0b1111, [2400.0, 2400.0, 2000.0, 2000.0], calm_v, 0.0, false, INF)
	orch.prepare_tick(dt, 120)
	_check(orch.adaptive_state == SubstepOrchestrator.AdaptiveState.NORMAL and orch.mechanical_hz == 120,
		"FSM unit: NORMAL -> 120 Hz")

	# 2. Airborne far from ground -> VUELO stays 120 Hz (NOT 240 Hz during full flight)
	for _k in 5:
		orch.advance_vehicle_tick()
		orch.update_adaptive_fsm(dt, 0, zero_loads, calm_v, 4.0, false, 0.25)
		orch.prepare_tick(dt, 120)
	_check(orch.adaptive_state == SubstepOrchestrator.AdaptiveState.VUELO and orch.mechanical_hz == 120,
		"FSM unit: VUELO permanece a 120 Hz mientras TTI > ventana")

	# 3. Predictive ray reports TTI <= 0.06 s -> PREATERRIZAJE (240 Hz)
	orch.advance_vehicle_tick()
	orch.update_adaptive_fsm(dt, 0, zero_loads, calm_v, 6.0, false, 0.045)
	orch.prepare_tick(dt, 120)
	_check(orch.adaptive_state == SubstepOrchestrator.AdaptiveState.PREATERRIZAJE and orch.mechanical_hz == 240 and orch.adaptive_pre_armed_landings == 1,
		"FSM unit: rayo predictivo pre-arma PREATERRIZAJE (240 Hz)")

	# 4. Touchdown -> IMPACTO (240 Hz)
	orch.advance_vehicle_tick()
	orch.update_adaptive_fsm(dt, 0b0111, three_wheel_loads, high_v, 5.0, false, INF)
	orch.prepare_tick(dt, 120)
	_check(orch.adaptive_state == SubstepOrchestrator.AdaptiveState.IMPACTO and orch.mechanical_hz == 240 and orch.adaptive_late_impact_detections == 0,
		"FSM unit: aterrizaje pre-armado entra en IMPACTO sin detección tardía")

	# 5. Hold impact ticks -> ESTABILIZACION (240 Hz)
	for _k in 8:
		orch.advance_vehicle_tick()
		orch.update_adaptive_fsm(dt, 0b0111, three_wheel_loads, high_v, 0.2, false, INF)
		orch.prepare_tick(dt, 120)
	_check(orch.adaptive_state == SubstepOrchestrator.AdaptiveState.ESTABILIZACION and orch.mechanical_hz == 240,
		"FSM unit: pasa a ESTABILIZACION y no sale mientras v_rel es alta")

	# 6. Settle with ONLY 3 wheels grounded (0b0111) -> must exit cleanly to NORMAL (120 Hz)
	for _k in 35:
		orch.advance_vehicle_tick()
		orch.update_adaptive_fsm(dt, 0b0111, three_wheel_loads, calm_v, 0.0, false, INF)
		orch.prepare_tick(dt, 120)
	_check(orch.adaptive_state == SubstepOrchestrator.AdaptiveState.NORMAL and orch.mechanical_hz == 120,
		"FSM unit: sale de ESTABILIZACION a NORMAL (120 Hz) con solo 3 ruedas apoyadas")

	# 7. Late impact detection (unexpected touchdown from VUELO without pre-arm)
	orch.reset()
	orch.adaptive_substeps_enabled = true
	orch.advance_vehicle_tick()
	orch.update_adaptive_fsm(dt, 0, zero_loads, calm_v, 5.0, false, INF)
	orch.advance_vehicle_tick()
	orch.update_adaptive_fsm(dt, 0b0011, [4000.0, 4000.0, 0.0, 0.0], high_v, 7.2, false, INF)
	_check(orch.adaptive_state == SubstepOrchestrator.AdaptiveState.IMPACTO and orch.adaptive_late_impact_detections == 1 and absf(orch.adaptive_last_late_impact_v_down - 7.2) < 1e-6,
		"FSM unit: impacto tardío sin pre-armado queda registrado (late=%d, v=%.1f)" % [orch.adaptive_late_impact_detections, orch.adaptive_last_late_impact_v_down])


func _run_fixed60_sample(target_parity: int) -> Dictionary:
	while (Engine.get_physics_frames() % 2) != target_parity:
		await physics_frame
	var scene = SCENE.instantiate()
	root.add_child(scene)
	for _f in 240:
		await physics_frame
		if scene.session_ready:
			break
	scene.input_controller.set_physics_process(false)
	var car: RallyEscortVehicle = scene.vehicle
	car.prepare_for_stage()
	var sim = car.simulation
	sim.substep_planner_mode = FordRallyVehicleSimulation.SUBSTEP_PLANNER_ORCHESTRATOR
	sim.configure_contact_schedule("", "fixed60")
	car._reset_to_transform(Transform3D(Basis.IDENTITY, Vector3(-25.0, scene.spawn_position().y, 0.0)))
	car.freeze = false
	car._reset_pending = false
	car.linear_velocity = Vector3(0.0, 0.0, -18.0)
	car.angular_velocity = Vector3.ZERO
	for i in 4:
		var w := 18.0 / maxf(float(sim.wheel_radii[i]), 0.1)
		sim.wheel_spins[i] = w
		sim.tire_belt_spins[i] = w

	var masks: Array[int] = []
	for t in 120:
		car.steering_input = 0.25 if t >= 20 else 0.0
		car.brake_input = 0.6 if t >= 70 else 0.0
		await physics_frame
		masks.append(int(sim.held_wheels))
	var out := {
		"masks": masks,
		"pos": car.global_position,
		"vel": car.linear_velocity,
		"spins": [float(sim.wheel_spins[0]), float(sim.wheel_spins[1]), float(sim.wheel_spins[2]), float(sim.wheel_spins[3])],
	}
	scene.queue_free()
	await physics_frame
	return out


func _test_fixed60_local_parity_independence() -> void:
	var even_run := await _run_fixed60_sample(0)
	var odd_run := await _run_fixed60_sample(1)
	var masks_even: Array = even_run["masks"]
	var masks_odd: Array = odd_run["masks"]
	var mask_diff := 0
	var held_nonzero := 0
	for i in masks_even.size():
		if int(masks_even[i]) != 0:
			held_nonzero += 1
		if int(masks_even[i]) != int(masks_odd[i]):
			mask_diff += 1
	var pos_diff := (even_run["pos"] as Vector3).distance_to(odd_run["pos"] as Vector3)
	var vel_diff := (even_run["vel"] as Vector3).distance_to(odd_run["vel"] as Vector3)
	_check(held_nonzero > 80 and mask_diff == 0 and pos_diff == 0.0 and vel_diff == 0.0,
		"fixed60 bajo reloj local del orquestador es inmune a paridad global de frames (held=%d, mask_diff=%d, pos_diff=%.9f)" % [held_nonzero, mask_diff, pos_diff])


func _run_scenario(scenario: String, mode_id: String, instrumented: bool) -> Dictionary:
	var scene = SCENE.instantiate()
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
	sim.configure_contact_schedule("", "original")
	sim.configured_substeps_per_tick = 0
	sim.native_wheels = true
	if mode_id == "fixed_120":
		sim.configured_substep_hz = 120
		sim.configured_tangential_tire_hz = 120
		sim.configured_powertrain_hz = 120
		sim.substep_orchestrator.adaptive_substeps_enabled = false
	elif mode_id == "fixed_240":
		sim.configured_substep_hz = 240
		sim.configured_tangential_tire_hz = 240
		sim.configured_powertrain_hz = 240
		sim.substep_orchestrator.adaptive_substeps_enabled = false
	else:
		_check(sim.substep_planner_mode == FordRallyVehicleSimulation.SUBSTEP_PLANNER_ORCHESTRATOR
			and sim.substep_orchestrator.adaptive_substeps_enabled
			and sim.configured_substep_hz == 120 and sim.configured_tangential_tire_hz == 120
			and sim.configured_powertrain_hz == 120, "Perfil adaptativo de serie a 120 Hz")
		sim.substep_orchestrator.adaptive_record_transitions = instrumented

	var spawn_y: float = scene.spawn_position().y
	var ticks := 240
	var start_pos := Vector3(-25.0, spawn_y, 0.0)
	var start_basis := Basis.IDENTITY
	var start_vel := Vector3.ZERO
	var match_speed := 0.0
	var auto_t := false
	var gear := 0
	match scenario:
		"idle_drop":
			ticks = 240
			start_pos = Vector3(-25.0, spawn_y + 0.8, 0.0)
		"nose_landing":
			ticks = 240
			start_pos = Vector3(-25.0, spawn_y + 2.0, 0.0)
			start_basis = Basis(Vector3.RIGHT, deg_to_rad(-10.0))
			start_vel = Vector3(0.0, -8.0, -35.0)
		"sustained_corner":
			ticks = 480
			start_vel = Vector3(0.0, 0.0, -14.0)
			match_speed = 14.0
			auto_t = true
			gear = 2

	car._reset_to_transform(Transform3D(start_basis, start_pos))
	car.freeze = false
	car._reset_pending = false
	car.automatic_transmission = auto_t
	car.linear_velocity = start_vel
	car.angular_velocity = Vector3.ZERO
	car.throttle_input = 0.0
	car.brake_input = 0.0
	car.steering_input = 0.0
	sim.powertrain_model.current_gear = gear
	if match_speed > 0.0:
		for i in 4:
			var w := match_speed / maxf(float(sim.wheel_radii[i]), 0.1)
			sim.wheel_spins[i] = w
			sim.tire_belt_spins[i] = w

	sim.audit_step_timing_only = not instrumented
	sim.audit_substep_metrics = instrumented
	if instrumented:
		sim.reset_substep_audit()

	var step_us: Array[int] = []
	var peak_body := 0.0
	var peak_up := -999.0
	var peak_fz := 0.0
	var peak_q := 0.0
	var peak_pitch := 0.0
	var state_seq: PackedInt32Array = PackedInt32Array()

	for t in ticks:
		if scenario == "sustained_corner":
			car.throttle_input = 0.72
			car.steering_input = 0.35 if t >= 30 else 0.0
		await physics_frame
		step_us.append(int(sim.audit_last_step_us))
		if instrumented:
			state_seq.append(sim.substep_orchestrator.adaptive_state)
			peak_body = maxf(peak_body, float(car.last_body_contact_vertical_impulse_ns))
			peak_up = maxf(peak_up, car.linear_velocity.y)
			peak_pitch = maxf(peak_pitch, absf(car.angular_velocity.x))
			for i in 4:
				peak_fz = maxf(peak_fz, float(sim.wheel_loads[i]))
				peak_q = maxf(peak_q, float(sim.unsprung_rig.q[i]))

	var orch = sim.substep_orchestrator
	var audit: Dictionary = sim.substep_audit.duplicate(true) if instrumented else {}
	var out := {
		"step_us": step_us,
		"peak_body_ns": peak_body,
		"peak_up_m_s": peak_up,
		"peak_fz_n": peak_fz,
		"peak_q_m": peak_q,
		"peak_pitch_rad_s": peak_pitch,
		"final_pos": car.global_position,
		"final_vel": car.linear_velocity,
		"state_seq": state_seq,
		"final_state": SubstepOrchestrator.ADAPTIVE_STATE_NAMES[orch.adaptive_state],
		"ticks_120": orch.adaptive_ticks_at_120hz,
		"ticks_240": orch.adaptive_ticks_at_240hz,
		"pre_armed": orch.adaptive_pre_armed_landings,
		"late_impacts": orch.adaptive_late_impact_detections,
		"pred_rays": orch.adaptive_predictive_ray_calls,
		"transitions": orch.adaptive_transition_log.duplicate(true),
		"native_substeps": int(audit.get("native_substeps", 0)),
		"non_native_substeps": int(audit.get("non_native_substeps", 0)),
	}
	scene.queue_free()
	await physics_frame
	return out


func _percentiles(samples: Array[int]) -> Dictionary:
	var s := samples.duplicate()
	s.sort()
	var n := s.size()
	if n == 0:
		return {"n": 0, "p50": 0, "p95": 0, "p99": 0}
	return {
		"n": n,
		"p50": s[n >> 1],
		"p95": s[mini(n - 1, int(floor(float(n) * 0.95)))],
		"p99": s[mini(n - 1, int(floor(float(n) * 0.99)))],
	}


func _test_live_adaptive_vs_fixed() -> void:
	var scenarios := ["idle_drop", "nose_landing", "sustained_corner"]
	var modes := ["fixed_120", "adaptive", "fixed_240"]
	var results := {}
	for m in modes:
		results[m] = {}
		var cpu_all: Array[int] = []
		for sc in scenarios:
			var inst := await _run_scenario(sc, m, true)
			var cpu_s: Array[int] = []
			for _rep in 2:
				var u := await _run_scenario(sc, m, false)
				for v in u["step_us"]:
					cpu_s.append(int(v))
					cpu_all.append(int(v))
			inst["cpu_us"] = _percentiles(cpu_s)
			results[m][sc] = inst
		print("PHASE5_MODE ", JSON.stringify({
			"mode": m,
			"cpu_global_us": _percentiles(cpu_all),
			"idle_drop": {
				"peak_body_ns": results[m]["idle_drop"]["peak_body_ns"],
				"peak_up_m_s": results[m]["idle_drop"]["peak_up_m_s"],
				"ticks_120": results[m]["idle_drop"]["ticks_120"],
				"ticks_240": results[m]["idle_drop"]["ticks_240"],
				"pre_armed": results[m]["idle_drop"]["pre_armed"],
				"late_impacts": results[m]["idle_drop"]["late_impacts"],
				"pred_rays": results[m]["idle_drop"]["pred_rays"],
				"final_state": results[m]["idle_drop"]["final_state"],
				"non_native": results[m]["idle_drop"]["non_native_substeps"],
				"transitions": results[m]["idle_drop"]["transitions"],
			},
			"nose_landing": {
				"peak_body_ns": results[m]["nose_landing"]["peak_body_ns"],
				"peak_up_m_s": results[m]["nose_landing"]["peak_up_m_s"],
				"peak_q_m": results[m]["nose_landing"]["peak_q_m"],
				"ticks_120": results[m]["nose_landing"]["ticks_120"],
				"ticks_240": results[m]["nose_landing"]["ticks_240"],
				"pre_armed": results[m]["nose_landing"]["pre_armed"],
				"late_impacts": results[m]["nose_landing"]["late_impacts"],
				"pred_rays": results[m]["nose_landing"]["pred_rays"],
				"final_state": results[m]["nose_landing"]["final_state"],
				"non_native": results[m]["nose_landing"]["non_native_substeps"],
				"transitions": results[m]["nose_landing"]["transitions"],
			},
			"sustained_corner": {
				"ticks_120": results[m]["sustained_corner"]["ticks_120"],
				"ticks_240": results[m]["sustained_corner"]["ticks_240"],
				"non_native": results[m]["sustained_corner"]["non_native_substeps"],
			},
		}))

	var ad_drop: Dictionary = results["adaptive"]["idle_drop"]
	var f240_drop: Dictionary = results["fixed_240"]["idle_drop"]
	var f120_drop: Dictionary = results["fixed_120"]["idle_drop"]
	_check(int(ad_drop["pre_armed"]) >= 1 and int(ad_drop["late_impacts"]) == 0,
		"idle_drop adaptativo pre-armó el aterrizaje antes del contacto (pre_armed=%d, late=%d)" % [ad_drop["pre_armed"], ad_drop["late_impacts"]])
	_check(int(ad_drop["ticks_120"]) > 0 and int(ad_drop["ticks_240"]) > 0 and str(ad_drop["final_state"]) == "NORMAL",
		"idle_drop adaptativo usa 120 Hz en vuelo/reposo y regresa a NORMAL (120=%d, 240=%d, final=%s)" % [ad_drop["ticks_120"], ad_drop["ticks_240"], ad_drop["final_state"]])
	_check(absf(float(ad_drop["peak_body_ns"]) - float(f240_drop["peak_body_ns"])) < 25.0 and float(ad_drop["peak_body_ns"]) < float(f120_drop["peak_body_ns"]) * 0.75,
		"idle_drop adaptativo replica calidad de aterrizaje de 240 Hz (ad=%.1f, f240=%.1f vs f120=%.1f N·s)" % [ad_drop["peak_body_ns"], f240_drop["peak_body_ns"], f120_drop["peak_body_ns"]])

	var ad_nose: Dictionary = results["adaptive"]["nose_landing"]
	var f240_nose: Dictionary = results["fixed_240"]["nose_landing"]
	_check(int(ad_nose["pre_armed"]) >= 1 and int(ad_nose["late_impacts"]) == 0,
		"nose_landing adaptativo pre-armó el aterrizaje a -8 m/s (pre_armed=%d, late=%d)" % [ad_nose["pre_armed"], ad_nose["late_impacts"]])
	_check(absf(float(ad_nose["peak_up_m_s"]) - float(f240_nose["peak_up_m_s"])) < 0.03 and absf(float(ad_nose["peak_q_m"]) - float(f240_nose["peak_q_m"])) < 0.002,
		"nose_landing adaptativo replica rebote y recorrido de 240 Hz (up=%.4f/%.4f, q=%.4f/%.4f)" % [ad_nose["peak_up_m_s"], f240_nose["peak_up_m_s"], ad_nose["peak_q_m"], f240_nose["peak_q_m"]])

	var ad_corner: Dictionary = results["adaptive"]["sustained_corner"]
	_check(int(ad_corner["ticks_240"]) == 0 and int(ad_corner["ticks_120"]) == 480,
		"sustained_corner adaptativo permanece 100%% a 120 Hz sin falsos disparos (240=%d)" % ad_corner["ticks_240"])
	_check(int(ad_drop["non_native_substeps"]) == 0 and int(ad_nose["non_native_substeps"]) == 0 and int(ad_corner["non_native_substeps"]) == 0,
		"Modo adaptativo ejecuta 100%% en Rust nativo sin fallbacks")


func _test_render_rate_determinism() -> void:
	Engine.max_fps = 60
	var run_a := await _run_scenario("nose_landing", "adaptive", true)
	Engine.max_fps = 144
	var run_b := await _run_scenario("nose_landing", "adaptive", true)
	Engine.max_fps = 0
	var seq_a: PackedInt32Array = run_a["state_seq"]
	var seq_b: PackedInt32Array = run_b["state_seq"]
	var seq_equal := seq_a == seq_b
	var pos_diff := (run_a["final_pos"] as Vector3).distance_to(run_b["final_pos"] as Vector3)
	var vel_diff := (run_a["final_vel"] as Vector3).distance_to(run_b["final_vel"] as Vector3)
	_check(seq_equal and pos_diff == 0.0 and vel_diff == 0.0,
		"Determinismo adaptativo bajo distintas tasas de renderizado (max_fps 60 vs 144): seq=%s pos_diff=%.9f vel_diff=%.9f" % [str(seq_equal), pos_diff, vel_diff])
