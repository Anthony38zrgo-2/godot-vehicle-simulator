extends SceneTree
## substep_phase4_profile_benchmark.gd — Benchmark de Fase 4 a igualdad de backend (Rust vs Rust):
##   - Referencia: 120 / 120 / 120 Hz (Rust)
##   - Perfil A:   240 / 120 / 120 Hz (Rust con caché step_wheels_4_cached)
##   - Perfil B:   240 / 240 / 120 Hz (Rust)
##   - Perfil C:   240 / 240 / 240 Hz (Rust)
##
## Mide:
##   - Porcentaje real de ejecuciones nativas Rust y motivos de retorno a GDScript.
##   - Coste CPU por vehículo y tick (p50, p95, p99, max) sin instrumentación interna (3 reps).
##   - Métricas físicas en idle_drop, nose_landing, straight_brake (Perfil B vs C en bloqueo)
##     y sustained_corner.
##
## Uso:
##   godot --headless --fixed-fps 120 --path game --script res://tests/rally/substep_phase4_profile_benchmark.gd

const SCENE := preload("res://scenes/rally/rally_proving_ground_fulvia.tscn")
const SCENARIOS := ["idle_drop", "nose_landing", "straight_brake", "sustained_corner"]
const PROFILES := [
	{"id": "Ref_120_120_120", "mech": 120, "tire": 120, "pt": 120},
	{"id": "A_240_120_120", "mech": 240, "tire": 120, "pt": 120},
	{"id": "B_240_240_120", "mech": 240, "tire": 240, "pt": 120},
	{"id": "C_240_240_240", "mech": 240, "tire": 240, "pt": 240},
]
const CPU_REPS := 3


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	Engine.physics_ticks_per_second = 120
	print("=== FASE 4: COMPARATIVA DE PERFILES A IGUALDAD DE BACKEND RUST ===")
	var all_results := {}
	for p in PROFILES:
		var pid: String = p["id"]
		var cpu_all: Array[int] = []
		var scen_out := {}
		var total_native := 0
		var total_non_native := 0
		var fallback_union := {}
		for scen in SCENARIOS:
			var inst := await _run_one(scen, int(p["mech"]), int(p["tire"]), int(p["pt"]), true)
			var audit: Dictionary = inst["audit"]
			total_native += int(audit.get("native_substeps", 0))
			total_non_native += int(audit.get("non_native_substeps", 0))
			var fb: Dictionary = audit.get("native_fallback_reasons", {})
			for k in fb.keys():
				fallback_union[k] = int(fallback_union.get(k, 0)) + int(fb[k])
			var cpu_s: Array[int] = []
			for _rep in CPU_REPS:
				var u := await _run_one(scen, int(p["mech"]), int(p["tire"]), int(p["pt"]), false)
				for s in u["step_us"]:
					cpu_s.append(int(s))
					cpu_all.append(int(s))
			scen_out[scen] = {
				"metrics": inst["metrics"],
				"cpu_us": _percentiles(cpu_s),
				"native_substeps": int(audit.get("native_substeps", 0)),
				"non_native_substeps": int(audit.get("non_native_substeps", 0)),
				"cached_wheel_calls": audit.get("tire_wheel_cached_calls", []),
				"eval_wheel_calls": audit.get("tire_wheel_eval_calls", []),
			}
		var native_pct := 100.0 * float(total_native) / maxf(float(total_native + total_non_native), 1.0)
		var summary := {
			"profile": pid,
			"native_pct": native_pct,
			"native_substeps": total_native,
			"non_native_substeps": total_non_native,
			"fallback_reasons": fallback_union,
			"cpu_global_us": _percentiles(cpu_all),
			"scenarios": scen_out,
		}
		all_results[pid] = summary
		print("PHASE4_PROFILE ", JSON.stringify(summary))

	print("PHASE4_BENCHMARK_DONE")
	quit(0)


func _run_one(scenario: String, mech_hz: int, tire_hz: int, pt_hz: int, instrumented: bool) -> Dictionary:
	var scene = SCENE.instantiate()
	root.add_child(scene)
	for _f in 240:
		await physics_frame
		if scene.session_ready:
			break
	scene.input_controller.set_physics_process(false)
	var car = scene.vehicle
	car.diagnostic_body_contacts_enabled = true
	car.prepare_for_stage()
	var sim = car.simulation
	sim.configure_contact_schedule("", "original")
	sim.configured_substeps_per_tick = 0
	sim.substep_orchestrator.adaptive_substeps_enabled = false
	sim.configured_substep_hz = mech_hz
	sim.configured_tangential_tire_hz = tire_hz
	sim.configured_powertrain_hz = pt_hz
	sim.native_wheels = true
	sim.substep_planner_mode = FordRallyVehicleSimulation.SUBSTEP_PLANNER_ORCHESTRATOR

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
			start_pos = Vector3(-25.0, spawn_y + 0.5, 0.0)
		"nose_landing":
			ticks = 120
			start_pos = Vector3(-25.0, spawn_y + 2.0, 0.0)
			start_basis = Basis(Vector3.RIGHT, deg_to_rad(-10.0))
			start_vel = Vector3(0.0, -8.0, -35.0)
		"straight_brake":
			ticks = 300
			start_vel = Vector3(0.0, 0.0, -25.0)
			match_speed = 25.0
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
	sim.profile_tire_transients = false
	if instrumented:
		sim.reset_substep_audit()

	var step_us: Array[int] = []
	var peak_fz := 0.0
	var peak_q := 0.0
	var peak_defl := 0.0
	var peak_up := -999.0
	var peak_pitch := 0.0
	var peak_yaw := 0.0
	var peak_body := 0.0
	var first_body := -1
	var first_lockup := -1
	var min_inside_rear_fz := 1.0e9
	var peak_road_t := 0.0
	var vert_imp := 0.0
	var brake_start_z: float = car.global_position.z
	var prev_vel: Vector3 = start_vel
	var peak_lat_a := 0.0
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
		if not instrumented:
			step_us.append(int(sim.audit_last_step_us))
			continue

		var rig = sim.unsprung_rig
		var body_imp: float = car.last_body_contact_vertical_impulse_ns
		if body_imp > 1.0 and first_body < 0:
			first_body = tick
		peak_body = maxf(peak_body, body_imp)
		peak_up = maxf(peak_up, car.linear_velocity.y)
		peak_pitch = maxf(peak_pitch, absf(car.angular_velocity.x))
		peak_yaw = maxf(peak_yaw, absf(car.angular_velocity.y))
		peak_road_t = maxf(peak_road_t, absf(float(sim._last_front_road_torque_nm)))
		var dv: Vector3 = (car.linear_velocity - prev_vel) / dt
		prev_vel = car.linear_velocity
		var local_a: Vector3 = car.global_basis.transposed() * dv
		if tick >= 35:
			peak_lat_a = maxf(peak_lat_a, absf(local_a.x))
		for i in 4:
			var fz := float(sim.wheel_loads[i])
			peak_fz = maxf(peak_fz, fz)
			vert_imp += fz * dt
			peak_q = maxf(peak_q, float(rig.q[i]))
			peak_defl = maxf(peak_defl, float(rig.s_defl[i]))
			if scenario == "straight_brake" and tick >= 30 and first_lockup < 0 and float(sim.wheel_spins[i]) < 1.0:
				first_lockup = tick
		if scenario == "sustained_corner" and tick >= 60:
			min_inside_rear_fz = minf(min_inside_rear_fz, float(sim.wheel_loads[2]))

	var metrics := {}
	if instrumented:
		metrics = {
			"peak_fz_n": peak_fz,
			"peak_q_m": peak_q,
			"peak_defl_m": peak_defl,
			"peak_up_m_s": peak_up,
			"peak_pitch_rad_s": peak_pitch,
			"peak_yaw_rad_s": peak_yaw,
			"peak_body_ns": peak_body,
			"first_body_tick": first_body,
			"vertical_impulse_ns": vert_imp,
			"final_speed_m_s": car.linear_velocity.length(),
			"brake_dist_m": absf(car.global_position.z - brake_start_z) if scenario == "straight_brake" else 0.0,
			"first_lockup_tick": first_lockup,
			"total_brake_work_j": float(sim.substep_audit.get("total_brake_work_j", 0.0)),
			"min_inside_rear_fz_n": min_inside_rear_fz if min_inside_rear_fz < 1.0e8 else 0.0,
			"peak_lat_accel_m_s2": peak_lat_a,
			"peak_abs_road_torque_nm": peak_road_t,
		}
	var out := {
		"metrics": metrics,
		"step_us": step_us,
		"audit": sim.substep_audit.duplicate(true) if instrumented else {},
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
