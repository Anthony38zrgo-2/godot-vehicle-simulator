extends SceneTree
## substep_phase6_coupling_probe.gd — Evaluación aislada de Fase 6 (acoplamiento iterativo
## rueda–neumático acotado con commit único de calor, desgaste, daño y combustible).
##
## Evalúa por separado del planificador:
##   - 120 Hz base (coupling=false)
##   - 120 Hz acoplado (coupling=true, 2 iteraciones provisionales + 1 commit)
##   - 240 Hz referencia (coupling=false)
## en frenada límite/bloqueo, salida con aceleración fuerte y parada a baja velocidad.
##
## Uso:
##   godot --headless --fixed-fps 120 --path game --script res://tests/rally/substep_phase6_coupling_probe.gd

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
	print("=== FASE 6: EVALUACIÓN DE ACOPLAMIENTO ITERATIVO RUEDA-NEUMÁTICO ===")
	var scenarios := ["hard_brake", "hard_launch", "low_speed_settle"]
	var variants := [
		{"id": "base_120_rust", "hz": 120, "coupled": false, "native": true},
		{"id": "coupled_120", "hz": 120, "coupled": true, "native": false},
		{"id": "ref_240_rust", "hz": 240, "coupled": false, "native": true},
	]
	var results := {}
	for v in variants:
		var vid: String = v["id"]
		results[vid] = {}
		var cpu_all: Array[int] = []
		for sc in scenarios:
			var inst := await _run_one(sc, int(v["hz"]), bool(v["coupled"]), bool(v["native"]), true)
			var u := await _run_one(sc, int(v["hz"]), bool(v["coupled"]), bool(v["native"]), false)
			for s in u["step_us"]:
				cpu_all.append(int(s))
			results[vid][sc] = inst
		print("PHASE6_VARIANT ", JSON.stringify({
			"variant": vid,
			"cpu_us": _percentiles(cpu_all),
			"hard_brake": results[vid]["hard_brake"],
			"hard_launch": results[vid]["hard_launch"],
			"low_speed_settle": results[vid]["low_speed_settle"],
		}))

	# Verificar commit único (sin doble contabilización de llamadas, trabajo de freno ni combustible)
	var b_brk: Dictionary = results["base_120_rust"]["hard_brake"]
	var c_brk: Dictionary = results["coupled_120"]["hard_brake"]
	var r_brk: Dictionary = results["ref_240_rust"]["hard_brake"]
	_check(
		int(c_brk["eval_fl"]) == int(b_brk["eval_fl"])
		and int(c_brk["pt_calls"]) == int(b_brk["pt_calls"])
		and int(c_brk["prov_passes"]) > 0,
		"Commit único verificado en hard_brake: eval_fl=%d/%d, pt_calls=%d/%d, prov_passes=%d" % [
			c_brk["eval_fl"], b_brk["eval_fl"], c_brk["pt_calls"], b_brk["pt_calls"], c_brk["prov_passes"],
		],
	)
	var work_ratio := float(c_brk["brake_work_j"]) / maxf(float(b_brk["brake_work_j"]), 1.0)
	_check(
		work_ratio > 0.80 and work_ratio < 1.20,
		"Sin doble contabilización de trabajo de freno (coupled=%.1f J vs base=%.1f J, ref240=%.1f J, ratio=%.3f)" % [
			c_brk["brake_work_j"], b_brk["brake_work_j"], r_brk["brake_work_j"], work_ratio,
		],
	)
	var fuel_b := float(results["base_120_rust"]["hard_launch"]["fuel_used_l"])
	var fuel_c := float(results["coupled_120"]["hard_launch"]["fuel_used_l"])
	var fuel_ratio := fuel_c / maxf(fuel_b, 1.0e-6)
	_check(
		fuel_ratio > 0.85 and fuel_ratio < 1.15,
		"Sin doble contabilización de combustible en hard_launch (coupled=%.6f L vs base=%.6f L, ratio=%.3f)" % [
			fuel_c, fuel_b, fuel_ratio,
		],
	)
	var dist_err_c := absf(float(c_brk["brake_dist_m"]) - float(r_brk["brake_dist_m"]))
	_check(
		dist_err_c < 2.0,
		"Distancia de frenado coherente en coupled_120 (coupled=%.2f m vs base=%.2f m vs ref240=%.2f m)" % [
			c_brk["brake_dist_m"], b_brk["brake_dist_m"], r_brk["brake_dist_m"],
		],
	)

	print("SUBSTEP_PHASE6_PROBE_STATUS ", "PASS" if _failures == 0 else ("FAIL(%d)" % _failures))
	quit(0 if _failures == 0 else 1)


func _run_one(scenario: String, hz: int, coupled: bool, use_native: bool, instrumented: bool) -> Dictionary:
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
	sim.configure_contact_schedule("", "original")
	sim.configured_substeps_per_tick = 0
	sim.substep_orchestrator.adaptive_substeps_enabled = false
	sim.configured_substep_hz = hz
	sim.configured_tangential_tire_hz = hz
	sim.configured_powertrain_hz = hz
	sim.native_wheels = use_native
	sim.tire_model.use_rust_backend = use_native
	sim.substep_planner_mode = FordRallyVehicleSimulation.SUBSTEP_PLANNER_ORCHESTRATOR
	sim.wheel_tire_iterative_coupling_enabled = coupled
	sim.wheel_tire_coupling_iterations = 2
	sim._coupled_prov_passes = 0

	var spawn_y: float = scene.spawn_position().y
	var ticks := 240
	var start_vel := Vector3.ZERO
	var match_speed := 0.0
	var gear := 1
	match scenario:
		"hard_brake":
			ticks = 240
			start_vel = Vector3(0.0, 0.0, -25.0)
			match_speed = 25.0
			gear = 0
		"hard_launch":
			ticks = 240
			start_vel = Vector3(0.0, 0.0, -1.0)
			match_speed = 1.0
			gear = 1
		"low_speed_settle":
			ticks = 180
			start_vel = Vector3(0.0, 0.0, -1.5)
			match_speed = 1.5
			gear = 0

	car._reset_to_transform(Transform3D(Basis.IDENTITY, Vector3(-25.0, spawn_y, 0.0)))
	car.freeze = false
	car._reset_pending = false
	car.automatic_transmission = false
	car.linear_velocity = start_vel
	car.angular_velocity = Vector3.ZERO
	car.throttle_input = 0.0
	car.brake_input = 0.0
	car.steering_input = 0.0
	sim.powertrain_model.current_gear = gear
	for i in 4:
		var w := match_speed / maxf(float(sim.wheel_radii[i]), 0.1)
		sim.wheel_spins[i] = w
		sim.tire_belt_spins[i] = w

	var fuel_start := float(sim.thermal_model.fuel_remaining_litres)
	sim.audit_step_timing_only = not instrumented
	sim.audit_substep_metrics = instrumented
	if instrumented:
		sim.reset_substep_audit()

	var step_us: Array[int] = []
	var prev_spin_fl := float(sim.wheel_spins[0])
	var prev_dw_fl := 0.0
	var spin_reversals := 0
	var spin_chatter_tv := 0.0
	var first_lockup := -1
	var brake_start := car.global_position
	var brake_dist := 0.0
	var peak_spin_fl := 0.0

	for t in ticks:
		match scenario:
			"hard_brake":
				car.throttle_input = 0.0
				car.brake_input = 1.0 if t >= 20 else 0.0
			"hard_launch":
				car.throttle_input = 1.0 if t >= 10 else 0.0
				car.brake_input = 0.0
			"low_speed_settle":
				car.throttle_input = 0.0
				car.brake_input = 0.35 if t >= 10 else 0.0
		await physics_frame
		step_us.append(int(sim.audit_last_step_us))
		if scenario == "hard_brake" and t == 20:
			brake_start = car.global_position
		if scenario == "hard_brake" and t >= 20:
			brake_dist = maxf(brake_dist, Vector2(car.global_position.x - brake_start.x, car.global_position.z - brake_start.z).length())
			if first_lockup < 0 and car.linear_velocity.length() > 3.0 and absf(float(sim.wheel_spins[0])) < 1.0:
				first_lockup = t
		var w_fl := float(sim.wheel_spins[0])
		var dw_fl := w_fl - prev_spin_fl
		if t > 20 and prev_dw_fl * dw_fl < -0.05:
			spin_reversals += 1
		if t > 20:
			spin_chatter_tv += absf(dw_fl - prev_dw_fl)
		prev_dw_fl = dw_fl
		prev_spin_fl = w_fl
		peak_spin_fl = maxf(peak_spin_fl, absf(w_fl))

	var audit: Dictionary = sim.substep_audit.duplicate(true) if instrumented else {}
	var fuel_used := maxf(fuel_start - float(sim.thermal_model.fuel_remaining_litres), 0.0)
	var out := {
		"step_us": step_us if not instrumented else [],
		"final_speed_m_s": car.linear_velocity.length(),
		"brake_dist_m": brake_dist,
		"first_lockup_tick": first_lockup,
		"peak_spin_fl": peak_spin_fl,
		"spin_reversals": spin_reversals,
		"spin_chatter_tv": spin_chatter_tv,
		"brake_work_j": float(audit.get("total_brake_work_j", 0.0)),
		"fric_work_j": float(audit.get("total_tire_friction_work_j", 0.0)),
		"fuel_used_l": fuel_used,
		"eval_fl": int((audit.get("tire_wheel_eval_calls", [0]) as Array)[0]),
		"pt_calls": int(audit.get("powertrain_calls", 0)),
		"non_native": int(audit.get("non_native_substeps", 0)),
		"prov_passes": sim._coupled_prov_passes,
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
