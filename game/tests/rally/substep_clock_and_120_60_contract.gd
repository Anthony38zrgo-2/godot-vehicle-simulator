extends SceneTree
## substep_clock_and_120_60_contract.gd — Contrato permanente de regresión (Fase 2A).
##
## Verifica:
##   1. Reloj racional entero (CLOCK_BASE = 1440) en 10 s sin eventos:
##      - 120/120 Hz -> 1200 evaluaciones, integrado + pendiente == 10,0 s
##      - 120/60 Hz  -> 600 evaluaciones, integrado + pendiente == 10,0 s
##      - 120/90 Hz  -> 900 evaluaciones (no divisor!), patrón 16,67 / 8,33 / 8,33 ms, integrado + pendiente == 10,0 s
##      - 240/120 Hz -> 1200 evaluaciones, integrado + pendiente == 10,0 s
##      - 120/240 Hz -> 2400 evaluaciones (subpaso rápido), integrado + pendiente == 10,0 s
##   2. Cambio dinámico de mechanical_hz (120 <-> 240 Hz en mitad de ciclo) preservando fase y 900 evals en 10 s.
##   3. Rechazo explícito de configuraciones incompatibles con el integrador.
##   4. Pausa (sin deuda de tiempo), reinicio y evaluación anticipada por evento (descuento exacto de tiempo).
##   5. Vehículo real: reset_dynamics() (incluyendo _engine_thermal_peak_rpm), reconfiguración en caliente
##      (apply_setup_values, reload_tire_catalog_runtime) y corrección del avance doble de tiempo en 120/60 Hz.
##
## Uso:
##   godot --headless --fixed-fps 120 --path game --script res://tests/rally/substep_clock_and_120_60_contract.gd

const SubstepOrchestrator = preload("res://scripts/physics/vehicle_substep_orchestrator.gd")
const SCENE := preload("res://scenes/rally/rally_proving_ground_fulvia.tscn")

var failures: Array[String] = []


func _initialize() -> void:
	call_deferred("_run")


func _check(ok: bool, label: String) -> void:
	if not ok:
		failures.append(label)
		push_error("CLOCK_CONTRACT_FAIL: " + label)
	else:
		print("  PASS: " + label)


func _run() -> void:
	Engine.physics_ticks_per_second = 120
	print("=== FASE 2A: CONTRATO DE RELOJ RACIONAL Y REGRESIÓN 120/60 HZ ===")
	_test_10s_frequencies()
	_test_dynamic_mechanical_hz_switch()
	_test_incompatible_configs_rejected()
	_test_pause_reset_and_early_eval()
	await _test_vehicle_reset_reconfigure_and_120_60()
	print("SUBSTEP_CLOCK_CONTRACT_STATUS ", "PASS" if failures.is_empty() else ("FAIL (%d)" % failures.size()))
	quit(0 if failures.is_empty() else 1)


func _test_10s_frequencies() -> void:
	print("\n[1] Frecuencias 10 s sin eventos (120/120, 120/60, 120/90, 240/120, 120/240)...")
	var cases := [
		{"name": "120/120", "base_hz": 120, "mech_hz": 120, "tire_hz": 120, "expected": 1200},
		{"name": "120/60", "base_hz": 120, "mech_hz": 120, "tire_hz": 60, "expected": 600},
		{"name": "120/90", "base_hz": 120, "mech_hz": 120, "tire_hz": 90, "expected": 900},
		{"name": "240/120", "base_hz": 120, "mech_hz": 240, "tire_hz": 120, "expected": 1200},
		{"name": "120/240", "base_hz": 120, "mech_hz": 120, "tire_hz": 240, "expected": 2400},
	]
	for c in cases:
		var orch: SubstepOrchestrator = SubstepOrchestrator.new()
		var ok_cfg := orch.configure(0, int(c["mech_hz"]), 120, int(c["tire_hz"]), 0.002)
		_check(ok_cfg, "%s configure ok" % c["name"])
		var dt_tick := 1.0 / float(c["base_hz"])
		var ticks := int(c["base_hz"]) * 10
		var dt_samples: Array[float] = []
		for _t in ticks:
			var ok_tick := orch.prepare_tick(dt_tick, int(c["base_hz"]))
			if not ok_tick:
				_check(false, "%s prepare_tick failed: %s" % [c["name"], orch.config_error])
				break
			for _s in orch.substep_count:
				orch.advance_substep_clocks()
				if orch.clock_hits(SubstepOrchestrator.ClockId.TIRE) > 0 and dt_samples.size() < 6:
					dt_samples.append(orch.clock_dt(SubstepOrchestrator.ClockId.TIRE))
			orch.advance_tick_end_clocks()
		var evals := orch.clock_eval_count(SubstepOrchestrator.ClockId.TIRE)
		var integ := orch.clock_integrated_s(SubstepOrchestrator.ClockId.TIRE)
		var pend := orch.clock_pending_s(SubstepOrchestrator.ClockId.TIRE)
		_check(evals == int(c["expected"]), "%s evals=%d expected=%d" % [c["name"], evals, int(c["expected"])])
		_check(absf((integ + pend) - 10.0) <= 1.0e-6, "%s integrado+pendiente=%.9f == 10.0" % [c["name"], integ + pend])
		_check(pend == 0.0, "%s pendiente final=%.9f == 0.0" % [c["name"], pend])
		if c["name"] == "120/90":
			# Patrón esperado de intervalos reales en 120/90 Hz: 2/120, 1/120, 1/120, 2/120, 1/120, 1/120.
			var pattern_ok := (
				dt_samples.size() == 6
				and absf(dt_samples[0] - 2.0 / 120.0) < 1.0e-9
				and absf(dt_samples[1] - 1.0 / 120.0) < 1.0e-9
				and absf(dt_samples[2] - 1.0 / 120.0) < 1.0e-9
				and absf(dt_samples[3] - 2.0 / 120.0) < 1.0e-9
			)
			_check(pattern_ok, "120/90 secuencia de dt reales 16.67/8.33/8.33 ms: %s" % str(dt_samples))


func _test_dynamic_mechanical_hz_switch() -> void:
	print("\n[2] Cambio dinámico de mechanical_hz (120 <-> 240 Hz con target 90 Hz)...")
	var orch: SubstepOrchestrator = SubstepOrchestrator.new()
	_check(orch.configure(0, 120, 120, 90, 0.002), "dynamic switch configure ok")
	var dt_tick := 1.0 / 120.0
	# Alterna en ticks impares (mitad de ciclo de 90 Hz) entre 120 Hz (1 subpaso) y 240 Hz (2 subpasos) durante 10 s.
	for t in 1200:
		var mech_hz := 240 if ((t / 7) % 2 == 1) else 120
		orch.sync_config(0, mech_hz, 120, 90, 0.002)
		orch.prepare_tick(dt_tick, 120)
		for _s in orch.substep_count:
			orch.advance_substep_clocks()
		orch.advance_tick_end_clocks()
	var evals := orch.clock_eval_count(SubstepOrchestrator.ClockId.TIRE)
	var total := orch.clock_integrated_s(SubstepOrchestrator.ClockId.TIRE) + orch.clock_pending_s(SubstepOrchestrator.ClockId.TIRE)
	_check(evals == 900, "dynamic 120<->240 target 90 Hz evals=%d expected=900" % evals)
	_check(absf(total - 10.0) <= 1.0e-6, "dynamic 120<->240 conservación=%.9f == 10.0" % total)
	_check(orch.clock_eval_count(SubstepOrchestrator.ClockId.TIRE_THERMAL) == 600, "dynamic tire_thermal=600")
	_check(orch.clock_eval_count(SubstepOrchestrator.ClockId.ENGINE_THERMAL) == 600, "dynamic engine_thermal=600")
	_check(orch.clock_eval_count(SubstepOrchestrator.ClockId.FUEL) == 1200, "dynamic fuel=1200")


func _test_incompatible_configs_rejected() -> void:
	print("\n[3] Rechazo explícito de configuraciones incompatibles...")
	var orch: SubstepOrchestrator = SubstepOrchestrator.new()
	_check(not orch.configure(0, 77, 120, 120, 0.002) and not orch.config_error.is_empty(), "rechaza substep_hz=77")
	_check(not orch.configure(0, 100, 120, 120, 0.002) and not orch.config_error.is_empty(), "rechaza substep_hz=100")
	_check(not orch.configure(0, 120, 0, 120, 0.002) and not orch.config_error.is_empty(), "rechaza powertrain_hz=0")
	_check(not orch.configure(0, 120, 120, -10, 0.002) and not orch.config_error.is_empty(), "rechaza tangential_tire_hz=-10")
	_check(orch.configure(0, 180, 120, 120, 0.002), "acepta substep_hz=180 como divisor de 1440")
	_check(not orch.prepare_tick(1.0 / 120.0, 120), "prepare_tick rechaza 180 Hz sobre base 120 Hz (no múltiplo)")
	_check(orch.prepare_tick(1.0 / 60.0, 60), "prepare_tick acepta 180 Hz sobre base 60 Hz (3 subpasos)")
	_check(not orch.prepare_tick(0.0, 120), "prepare_tick rechaza dt=0 (pausa sin deuda)")
	_check(orch.configure(1, 120, 120, 180, 0.002) and orch.prepare_tick(1.0 / 120.0, 120)
		and orch.mechanical_hz == 240, "180 Hz de neumático subdivide el paso explícito de 120 Hz")
	for tick in 120:
		for step in orch.substep_count:
			orch.advance_substep_clocks()
			if orch.clock_hits(SubstepOrchestrator.ClockId.TIRE) > 1:
				_check(false, "varios vencimientos de neumático en el mismo cierre")
				return
	_check(orch.clock_eval_count(SubstepOrchestrator.ClockId.TIRE) == 180
		and orch.clock_eval_count(SubstepOrchestrator.ClockId.POWERTRAIN) == 120,
		"subdividir conserva los objetivos de neumático y transmisión")
	_check(orch.configure(0, 120, 120, 1441, 0.002) and not orch.prepare_tick(1.0 / 120.0, 120),
		"rechaza frecuencias de neumático superiores a la base temporal")


func _test_pause_reset_and_early_eval() -> void:
	print("\n[4] Pausa, reinicio y evaluación anticipada por evento...")
	var orch: SubstepOrchestrator = SubstepOrchestrator.new()
	_check(orch.configure(0, 120, 120, 60, 0.002), "120/60 configure ok")
	var dt_tick := 1.0 / 120.0
	var sim_time := 0.0
	for t in 1200:
		# Simular pausas explícitas (dt <= 0 no genera deuda).
		if t == 100 or t == 500:
			var prev_phase := orch.clock_phase(SubstepOrchestrator.ClockId.TIRE)
			var prev_pend := orch.clock_pending_s(SubstepOrchestrator.ClockId.TIRE)
			var prev_int := orch.clock_integrated_s(SubstepOrchestrator.ClockId.TIRE)
			orch.prepare_tick(0.0, 120)
			_check(
				orch.clock_phase(SubstepOrchestrator.ClockId.TIRE) == prev_phase
				and orch.clock_pending_s(SubstepOrchestrator.ClockId.TIRE) == prev_pend
				and orch.clock_integrated_s(SubstepOrchestrator.ClockId.TIRE) == prev_int,
				"pausa en tick %d no genera deuda" % t,
			)
		orch.prepare_tick(dt_tick, 120)
		orch.advance_substep_clocks()
		sim_time += dt_tick
		# En varios ticks fuera de cadencia, forzar evaluación anticipada (aterrizaje/superficie).
		# t=14 (par, hits=0) invierte paridad -> t=201 (impar, hits=0) invierte -> t=776 (par, hits=0).
		if (t == 14 or t == 201 or t == 776) and orch.clock_hits(SubstepOrchestrator.ClockId.TIRE) == 0:
			var early_dt := orch.trigger_early_eval(SubstepOrchestrator.ClockId.TIRE)
			_check(absf(early_dt - dt_tick) <= 1.0e-9, "early eval en tick %d entrega dt real %.6f" % [t, early_dt])
		var conserved := orch.clock_integrated_s(SubstepOrchestrator.ClockId.TIRE) + orch.clock_pending_s(SubstepOrchestrator.ClockId.TIRE)
		if absf(conserved - sim_time) > 1.0e-6:
			_check(false, "conservación rota en tick %d: %.9f vs %.9f" % [t, conserved, sim_time])
			break
		orch.advance_tick_end_clocks()

	_check(orch.clock_early_count(SubstepOrchestrator.ClockId.TIRE) == 3, "se registraron 3 evaluaciones anticipadas (%d)" % orch.clock_early_count(SubstepOrchestrator.ClockId.TIRE))
	var final_total := orch.clock_integrated_s(SubstepOrchestrator.ClockId.TIRE) + orch.clock_pending_s(SubstepOrchestrator.ClockId.TIRE)
	_check(absf(final_total - 10.0) <= 1.0e-6, "conservación tras eventos anticipados=%.9f == 10.0" % final_total)

	# Reinicio limpia completamente relojes y acumuladores.
	orch.reset()
	_check(
		orch.clock_phase(SubstepOrchestrator.ClockId.TIRE) == 0
		and orch.clock_pending_s(SubstepOrchestrator.ClockId.TIRE) == 0.0
		and orch.clock_integrated_s(SubstepOrchestrator.ClockId.TIRE) == 0.0
		and orch.clock_eval_count(SubstepOrchestrator.ClockId.TIRE) == 0,
		"reset() reinicia todos los acumuladores del reloj",
	)


func _test_vehicle_reset_reconfigure_and_120_60() -> void:
	print("\n[5] Vehículo real: reset_dynamics, reconfiguración en caliente y regresión 120/60 Hz...")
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
	sim.configure_contact_schedule("", "original")
	sim.configured_substeps_per_tick = 0
	sim.substep_orchestrator.adaptive_substeps_enabled = false
	sim.configured_substep_hz = 120
	sim.configured_powertrain_hz = 120
	sim.configured_tangential_tire_hz = 60
	sim.substep_planner_mode = FordRallyVehicleSimulation.SUBSTEP_PLANNER_ORCHESTRATOR

	var origin := Vector3(-25.0, scene.spawn_position().y, 0.0)
	car._reset_to_transform(Transform3D(Basis.IDENTITY, origin))
	car.freeze = false
	car._reset_pending = false
	car.automatic_transmission = true
	car.linear_velocity = Vector3(0.0, 0.0, -8.0)
	car.angular_velocity = Vector3.ZERO
	sim.powertrain_model.current_gear = 2
	for i in 4:
		var w := 8.0 / maxf(float(sim.wheel_radii[i]), 0.1)
		sim.wheel_spins[i] = w
		sim.tire_belt_spins[i] = w

	# Asentamiento breve.
	for _s in 60:
		await physics_frame

	# Verificar reset_dynamics() limpia _engine_thermal_peak_rpm y relojes.
	sim._engine_thermal_peak_rpm = 6500.0
	sim.reset_dynamics()
	_check(sim._engine_thermal_peak_rpm == 0.0, "reset_dynamics reinicia _engine_thermal_peak_rpm")
	_check(sim.substep_orchestrator.clock_eval_count(SubstepOrchestrator.ClockId.TIRE) == 0, "reset_dynamics reinicia relojes del orquestador")
	_check(sim._landing_full_ticks == 0 and sim._last_contact_frame == -1, "reset_dynamics reinicia estado de contactos")

	# Re-posicionar para correr 10 s exactos en 120/60 Hz bajo orquestador.
	car._reset_to_transform(Transform3D(Basis.IDENTITY, origin))
	car.freeze = false
	car._reset_pending = false
	car.automatic_transmission = true
	car.linear_velocity = Vector3(0.0, 0.0, -8.0)
	car.angular_velocity = Vector3.ZERO
	sim.powertrain_model.current_gear = 2
	for i in 4:
		var w := 8.0 / maxf(float(sim.wheel_radii[i]), 0.1)
		sim.wheel_spins[i] = w
		sim.tire_belt_spins[i] = w
	for _s in 60:
		await physics_frame

	sim.audit_substep_metrics = true
	sim.reset_substep_audit()
	var tire_int_start: float = sim.substep_orchestrator.clock_integrated_s(SubstepOrchestrator.ClockId.TIRE)
	var tire_pend_start: float = sim.substep_orchestrator.clock_pending_s(SubstepOrchestrator.ClockId.TIRE)
	var reconfig_before: int = sim.substep_orchestrator.reconfigure_count

	for tick in 1200:
		if tick == 400:
			# Reconfiguración en caliente: setup + recarga de catálogo de neumáticos.
			sim._substep_cached_valid.fill(true)
			var setup_vals: Dictionary = sim.current_setup_values()
			setup_vals["brakes.front_brake_bias"] = clampf(float(setup_vals.get("brakes.front_brake_bias", 0.58)) + 0.01, 0.45, 0.75)
			var res: Dictionary = sim.apply_setup_values(setup_vals)
			_check(bool(res.get("ok", false)), "apply_setup_values en caliente ok")
			_check(not sim._substep_cached_valid[0], "apply_setup_values invalida caché tangencial")
			var reloaded: bool = sim.reload_tire_catalog_runtime()
			_check(reloaded, "reload_tire_catalog_runtime en caliente ok")
		car.throttle_input = 0.18 if tick < 300 else 0.10
		car.brake_input = 0.0
		car.steering_input = 0.08 * sin(float(tick) * 0.015)
		await physics_frame

	var tire_int_delta: float = (
		sim.substep_orchestrator.clock_integrated_s(SubstepOrchestrator.ClockId.TIRE)
		+ sim.substep_orchestrator.clock_pending_s(SubstepOrchestrator.ClockId.TIRE)
		- (tire_int_start + tire_pend_start)
	)
	_check(sim.substep_orchestrator.reconfigure_count >= reconfig_before + 2, "reconfigure_count registró setup y catálogo")
	_check(absf(tire_int_delta - 10.0) <= 0.01, "orquestador 120/60 conserva 10,0 s exactos (delta=%.6f)" % tire_int_delta)
	var wheel_int: Array = sim.substep_audit["tire_wheel_integrated_s"]
	for i in 4:
		_check(
			absf(float(wheel_int[i]) - 10.0) <= 0.02,
			"vehículo 120/60 rueda %d integra 10,0 s (no 20,0 s): got=%.4f" % [i, float(wheel_int[i])],
		)
	_check(int(sim.substep_audit["tire_thermal_calls"]) == 600, "vehículo 120/60 tire_thermal_calls=600 (got %d)" % int(sim.substep_audit["tire_thermal_calls"]))
	_check(int(sim.substep_audit["engine_thermal_calls"]) == 600, "vehículo 120/60 engine_thermal_calls=600 (got %d)" % int(sim.substep_audit["engine_thermal_calls"]))
	_check(int(sim.substep_audit["fuel_calls"]) == 1200, "vehículo 120/60 fuel_calls=1200 (got %d)" % int(sim.substep_audit["fuel_calls"]))

	scene.queue_free()
	await process_frame
