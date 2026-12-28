extends SceneTree
## substep_phase0_baseline_probe.gd — Referencia reproducible de Fase 0 a 120 Hz.
##
## Mide 4 escenarios deterministas x 3 repeticiones con instrumentación desactivada
## (solo temporizador externo mínimo de step) y activada (audit + profile_tire_transients).
##
## Uso:
##   godot --headless --fixed-fps 120 --path game --script res://tests/rally/substep_phase0_baseline_probe.gd

const SCENE := preload("res://scenes/rally/rally_proving_ground_fulvia.tscn")
const REPS := 3
const SCENARIOS := ["idle_drop", "nose_landing", "straight_brake", "sustained_corner"]


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	Engine.physics_ticks_per_second = 120
	var meta := {
		"godot_version": Engine.get_version_info().get("string", ""),
		"physics_engine": str(ProjectSettings.get_setting("physics/3d/physics_engine", "")),
		"physics_ticks_per_second": Engine.physics_ticks_per_second,
		"scene": "res://scenes/rally/rally_proving_ground_fulvia.tscn",
		"vehicle": "lancia_fulvia_1600_hf",
		"contact_mode": "original",
		"native_wheels": true,
		"reps": REPS,
		"scenarios": SCENARIOS,
	}
	print("PHASE0_META ", JSON.stringify(meta))

	var all_cpu_uninst: Array[int] = []
	var all_cpu_inst: Array[int] = []

	for scenario in SCENARIOS:
		var uninst_runs: Array[Dictionary] = []
		var inst_runs: Array[Dictionary] = []
		for rep in REPS:
			# Alternar orden para evitar sesgos de calentamiento.
			if rep % 2 == 0:
				uninst_runs.append(await _run_scenario(scenario, false))
				inst_runs.append(await _run_scenario(scenario, true))
			else:
				inst_runs.append(await _run_scenario(scenario, true))
				uninst_runs.append(await _run_scenario(scenario, false))
		var cpu_u: Array[int] = []
		var cpu_i: Array[int] = []
		for r in uninst_runs:
			for s in r["step_us"]:
				cpu_u.append(int(s))
				all_cpu_uninst.append(int(s))
		for r in inst_runs:
			for s in r["step_us"]:
				cpu_i.append(int(s))
				all_cpu_inst.append(int(s))

		var summary := {
			"scenario": scenario,
			"cpu_uninstrumented_us": _percentiles(cpu_u),
			"cpu_instrumented_us": _percentiles(cpu_i),
			"metrics_instrumented": _summarize_metrics(inst_runs),
			"metrics_uninstrumented": _summarize_metrics(uninst_runs),
			"audit_rep0": inst_runs[0]["audit"],
		}
		print("PHASE0_SCENARIO ", JSON.stringify(summary))

	var cpu_global := {
		"uninstrumented_us": _percentiles(all_cpu_uninst),
		"instrumented_us": _percentiles(all_cpu_inst),
	}
	print("PHASE0_CPU_SUMMARY ", JSON.stringify(cpu_global))
	quit(0)


func _run_scenario(scenario: String, instrumented: bool) -> Dictionary:
	var scene = SCENE.instantiate()
	root.add_child(scene)
	for _f in 240:
		await physics_frame
		if scene.session_ready:
			break
	if not scene.session_ready:
		scene.queue_free()
		return {"metrics": {}, "step_us": [], "audit": {}}

	scene.input_controller.set_physics_process(false)
	var car = scene.vehicle
	car.diagnostic_body_contacts_enabled = true
	car.prepare_for_stage()
	var sim = car.simulation
	sim.configure_contact_schedule("", "original")
	sim.configured_substeps_per_tick = 0
	sim.substep_planner_mode = FordRallyVehicleSimulation.SUBSTEP_PLANNER_LEGACY
	sim.substep_orchestrator.adaptive_substeps_enabled = false
	sim.configured_substep_hz = 120
	sim.configured_powertrain_hz = 120
	sim.configured_tangential_tire_hz = 120
	sim.native_wheels = true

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

	sim.audit_step_timing_only = not instrumented
	sim.audit_substep_metrics = instrumented
	sim.profile_tire_transients = instrumented
	if instrumented:
		sim.reset_substep_audit()

	var step_us: Array[int] = []
	var peak_fz := 0.0
	var peak_q := 0.0
	var peak_defl := 0.0
	var peak_up_m_s := -999.0
	var peak_pitch_rad_s := 0.0
	var peak_yaw_rad_s := 0.0
	var peak_body_ns := 0.0
	var first_body := -1
	var first_lockup_tick := -1
	var min_wheel_spin := 1.0e9
	var min_inside_rear_fz := 1.0e9
	var peak_abs_road_torque := 0.0
	var peak_abs_comp_toe := 0.0
	var total_vertical_impulse_ns := 0.0
	var brake_start_z := 0.0
	var prev_vel := start_vel
	var peak_lat_accel := 0.0
	var dt := 1.0 / 120.0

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
				if tick == 30:
					brake_start_z = car.global_position.z
			"sustained_corner":
				car.throttle_input = 0.45 if tick >= 30 else 0.15
				car.brake_input = 0.0
				car.steering_input = 0.35 if tick >= 30 else 0.0

		await physics_frame
		step_us.append(int(sim.audit_last_step_us))

		var rig = sim.unsprung_rig
		var body_imp: float = car.last_body_contact_vertical_impulse_ns
		if body_imp > 1.0 and first_body < 0:
			first_body = tick
		peak_body_ns = maxf(peak_body_ns, body_imp)
		peak_up_m_s = maxf(peak_up_m_s, car.linear_velocity.y)
		peak_pitch_rad_s = maxf(peak_pitch_rad_s, absf(car.angular_velocity.x))
		peak_yaw_rad_s = maxf(peak_yaw_rad_s, absf(car.angular_velocity.y))
		peak_abs_road_torque = maxf(peak_abs_road_torque, absf(float(sim._last_front_road_torque_nm)))

		var dv: Vector3 = (car.linear_velocity - prev_vel) / dt
		prev_vel = car.linear_velocity
		var local_a: Vector3 = car.global_basis.transposed() * dv
		if tick >= 35:
			peak_lat_accel = maxf(peak_lat_accel, absf(local_a.x))

		for i in 4:
			var fz := float(sim.wheel_loads[i])
			peak_fz = maxf(peak_fz, fz)
			total_vertical_impulse_ns += fz * dt
			peak_q = maxf(peak_q, float(rig.q[i]))
			peak_defl = maxf(peak_defl, float(rig.s_defl[i]))
			peak_abs_comp_toe = maxf(peak_abs_comp_toe, absf(float(sim.suspension_model.compliance_toe_rad[i])))
			if tick >= 30:
				var sp := float(sim.wheel_spins[i])
				min_wheel_spin = minf(min_wheel_spin, sp)
				if first_lockup_tick < 0 and sp < 1.0:
					first_lockup_tick = tick
		if scenario == "sustained_corner" and tick >= 60:
			# Con steering > 0 (izquierda), la rueda trasera interior es RL (indice 2).
			min_inside_rear_fz = minf(min_inside_rear_fz, float(sim.wheel_loads[2]))

	var metrics := {
		"peak_fz_n": peak_fz,
		"peak_q_m": peak_q,
		"peak_defl_m": peak_defl,
		"peak_up_m_s": peak_up_m_s,
		"peak_pitch_rad_s": peak_pitch_rad_s,
		"peak_yaw_rad_s": peak_yaw_rad_s,
		"peak_body_ns": peak_body_ns,
		"first_body_tick": float(first_body),
		"total_vertical_impulse_ns": total_vertical_impulse_ns,
		"final_speed_m_s": car.linear_velocity.length(),
		"final_y_m": car.global_position.y,
		"brake_dist_m": absf(car.global_position.z - brake_start_z) if scenario == "straight_brake" else 0.0,
		"first_lockup_tick": float(first_lockup_tick),
		"min_wheel_spin_rad_s": min_wheel_spin if min_wheel_spin < 1.0e8 else 0.0,
		"min_inside_rear_fz_n": min_inside_rear_fz if min_inside_rear_fz < 1.0e8 else 0.0,
		"peak_lat_accel_m_s2": peak_lat_accel,
		"peak_abs_road_torque_nm": peak_abs_road_torque,
		"peak_abs_comp_toe_rad": peak_abs_comp_toe,
	}
	var audit_copy: Dictionary = sim.substep_audit.duplicate(true) if instrumented else {}
	scene.queue_free()
	await process_frame
	return {"metrics": metrics, "step_us": step_us, "audit": audit_copy}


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


func _summarize_metrics(runs: Array[Dictionary]) -> Dictionary:
	if runs.is_empty():
		return {}
	var keys: Array = runs[0]["metrics"].keys()
	var out := {}
	for k in keys:
		var mn := 1.0e18
		var mx := -1.0e18
		var sum := 0.0
		for r in runs:
			var v := float(r["metrics"][k])
			mn = minf(mn, v)
			mx = maxf(mx, v)
			sum += v
		out[k] = {
			"mean": sum / float(runs.size()),
			"spread": mx - mn,
			"min": mn,
			"max": mx,
		}
	return out
