extends SceneTree
## substep_phase2b_cache_contract.gd — Contrato de Fase 2B (caché tangencial entre ticks,
## invalidaciones estructurales, evaluación conjunta de 4 ruedas y coherencia térmica).
##
## Uso:
##   godot --headless --fixed-fps 120 --path game --script res://tests/rally/substep_phase2b_cache_contract.gd

const SubstepOrchestrator = preload("res://scripts/physics/vehicle_substep_orchestrator.gd")
const SCENE := preload("res://scenes/rally/rally_proving_ground_fulvia.tscn")

var failures: Array[String] = []


func _initialize() -> void:
	call_deferred("_run")


func _check(ok: bool, label: String) -> void:
	if not ok:
		failures.append(label)
		push_error("PHASE2B_FAIL: " + label)
	else:
		print("  PASS: " + label)


func _run() -> void:
	Engine.physics_ticks_per_second = 120
	print("=== FASE 2B: CONTRATO DE CACHÉ TANGENCIAL E INVALIDACIONES ===")
	_test_structural_invalidations_unit()
	await _test_live_120_60_cache_thermal_and_events()
	print("SUBSTEP_PHASE2B_CONTRACT_STATUS ", "PASS" if failures.is_empty() else ("FAIL (%d)" % failures.size()))
	quit(0 if failures.is_empty() else 1)


func _test_structural_invalidations_unit() -> void:
	print("\n[1] Invalidaciones estructurales por rueda y contadores...")
	var orch: SubstepOrchestrator = SubstepOrchestrator.new()
	_check(orch.configure(0, 120, 120, 60, 0.002), "configure 120/60 ok")
	_check(orch.prepare_tick(1.0 / 120.0, 120), "prepare_tick 120/60 ok")
	_check(orch.tire_cache_enabled, "tire_cache_enabled=true para 120/60 con count=1")

	# Sembrar 4 ruedas en Asfalto sin agua/nieve/barro/pinchazo.
	for i in 4:
		orch.commit_wheel_cache_state(i, true, "Asphalt", false, false, false, 0.0)

	# Sin cambios -> NONE.
	_check(
		orch.inspect_wheel_cache_invalidation(0, true, true, 2500.0, "Asphalt", false, false, false, 0.0)
		== SubstepOrchestrator.InvalidationReason.NONE,
		"estado estable devuelve NONE",
	)
	# Cambio de superficie.
	var r_surf := orch.inspect_wheel_cache_invalidation(1, true, true, 2500.0, "Gravel", false, false, false, 0.0)
	_check(r_surf == SubstepOrchestrator.InvalidationReason.SURFACE_CHANGED, "cambio de superficie -> SURFACE_CHANGED")
	orch.record_invalidation(r_surf)

	# Pinchazo.
	var r_punc := orch.inspect_wheel_cache_invalidation(0, true, true, 2500.0, "Asphalt", false, false, false, 0.35)
	_check(r_punc == SubstepOrchestrator.InvalidationReason.PUNCTURE, "pinchazo -> PUNCTURE")
	orch.record_invalidation(r_punc)

	# Entrada en charco / nieve / barro.
	var r_pud := orch.inspect_wheel_cache_invalidation(2, true, true, 2500.0, "Asphalt", true, false, false, 0.0)
	_check(r_pud == SubstepOrchestrator.InvalidationReason.PUDDLE_TRANSITION, "charco -> PUDDLE_TRANSITION")
	orch.record_invalidation(r_pud)

	var r_snow := orch.inspect_wheel_cache_invalidation(2, true, true, 2500.0, "Asphalt", false, true, false, 0.0)
	_check(r_snow == SubstepOrchestrator.InvalidationReason.SNOW_TRANSITION, "nieve -> SNOW_TRANSITION")
	orch.record_invalidation(r_snow)

	var r_mud := orch.inspect_wheel_cache_invalidation(2, true, true, 2500.0, "Asphalt", false, false, true, 0.0)
	_check(r_mud == SubstepOrchestrator.InvalidationReason.MUD_TRANSITION, "barro -> MUD_TRANSITION")
	orch.record_invalidation(r_mud)

	# Pérdida de contacto -> invalida esa rueda de inmediato y la recuperación dispara CONTACT_RECOVERED.
	var r_lost := orch.inspect_wheel_cache_invalidation(3, false, true, 0.0, "", false, false, false, 0.0)
	_check(r_lost == SubstepOrchestrator.InvalidationReason.NONE, "pérdida de apoyo devuelve NONE (sin forzar batch)")
	_check(orch.contact_lost_invalidations == 1, "contact_lost_invalidations == 1")
	var r_rec := orch.inspect_wheel_cache_invalidation(3, true, true, 2200.0, "Asphalt", false, false, false, 0.0)
	_check(r_rec == SubstepOrchestrator.InvalidationReason.CONTACT_RECOVERED, "recuperación de apoyo -> CONTACT_RECOVERED")
	orch.record_invalidation(r_rec)

	# Cambio de perfil (120/60 -> 240/60).
	orch.sync_config(0, 240, 120, 60, 0.002)
	orch.prepare_tick(1.0 / 120.0, 120)
	var r_prof := orch.inspect_wheel_cache_invalidation(0, true, true, 2500.0, "Asphalt", false, false, false, 0.0)
	_check(r_prof == SubstepOrchestrator.InvalidationReason.PROFILE_CHANGED, "cambio de perfil -> PROFILE_CHANGED")
	orch.record_invalidation(r_prof)
	orch.clear_pending_global_invalidations()

	# Recarga / reconfiguración.
	orch.on_reconfigure()
	var r_recfg := orch.inspect_wheel_cache_invalidation(0, true, true, 2500.0, "Asphalt", false, false, false, 0.0)
	_check(r_recfg == SubstepOrchestrator.InvalidationReason.RECONFIGURE, "reconfiguración -> RECONFIGURE")
	orch.record_invalidation(r_recfg)

	var counts := orch.get_invalidation_counts()
	_check(int(counts.get("surface_changed", 0)) == 1, "contador surface_changed=1")
	_check(int(counts.get("puncture", 0)) == 1, "contador puncture=1")
	_check(int(counts.get("puddle_transition", 0)) == 1, "contador puddle_transition=1")
	_check(int(counts.get("snow_transition", 0)) == 1, "contador snow_transition=1")
	_check(int(counts.get("mud_transition", 0)) == 1, "contador mud_transition=1")
	_check(int(counts.get("contact_recovered", 0)) == 1, "contador contact_recovered=1")
	_check(int(counts.get("profile_changed", 0)) == 1, "contador profile_changed=1")
	_check(int(counts.get("reconfigure", 0)) == 1, "contador reconfigure=1")
	_check(int(counts.get("contact_lost", 0)) == 1, "contador contact_lost=1")


func _test_live_120_60_cache_thermal_and_events() -> void:
	print("\n[2] Vehículo real 120/60 Hz: 600 evals + 600 cachés, coherencia térmica y pinchazo...")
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
	for _s in 60:
		await physics_frame

	sim.audit_substep_metrics = true
	sim.reset_substep_audit()

	var zero_vx_ticks_on_cached := 0
	for tick in 1200:
		car.throttle_input = 0.18 if tick < 300 else 0.10
		car.brake_input = 0.0
		car.steering_input = 0.08 * sin(float(tick) * 0.015)
		await physics_frame
		# Ningún tick con coche en movimiento debe propagar wheel_longitudinal_m_s == 0 por caché.
		if car.linear_velocity.length() > 2.0:
			for i in 4:
				if absf(float(sim.wheel_longitudinal_m_s[i])) < 0.5:
					zero_vx_ticks_on_cached += 1

	var evals: Array = sim.substep_audit["tire_wheel_eval_calls"]
	var cached: Array = sim.substep_audit["tire_wheel_cached_calls"]
	var integ: Array = sim.substep_audit["tire_wheel_integrated_s"]
	for i in 4:
		_check(int(evals[i]) == 600, "120/60 rueda %d evals=%d expected=600" % [i, int(evals[i])])
		_check(int(cached[i]) == 600, "120/60 rueda %d cached=%d expected=600" % [i, int(cached[i])])
		_check(absf(float(integ[i]) - 10.0) <= 0.02, "120/60 rueda %d integrated_s=%.4f == 10.0" % [i, float(integ[i])])
	_check(zero_vx_ticks_on_cached == 0, "coherencia térmica/telemetría en ticks cacheados (zero_vx=%d == 0)" % zero_vx_ticks_on_cached)

	# Ahora provocar un pinchazo en rueda FL exactamente en un tick fuera de cadencia (phase == 0 -> siguiente tick es off-schedule).
	var punc_before: int = sim.substep_orchestrator.invalidation_count(SubstepOrchestrator.InvalidationReason.PUNCTURE)
	var evals_before := int(sim.substep_audit["tire_wheel_eval_calls"][0])
	# Asegurar que el próximo tick sería off-schedule: si phase != 0, avanzar 1 tick para quedar en phase == 0.
	if sim.substep_orchestrator.clock_phase(SubstepOrchestrator.ClockId.TIRE) != 0:
		await physics_frame
		evals_before = int(sim.substep_audit["tire_wheel_eval_calls"][0])
	# Inyectar pinchazo en FL (rueda 0) antes del tick off-schedule.
	var fl_state: Dictionary = sim.thermal_model.tire_states[0]
	fl_state["pressure_loss_fraction"] = 0.50
	sim.thermal_model.tire_states[0] = fl_state
	await physics_frame

	var punc_after: int = sim.substep_orchestrator.invalidation_count(SubstepOrchestrator.InvalidationReason.PUNCTURE)
	_check(punc_after == punc_before + 1, "pinchazo en tick fuera de cadencia disparó invalidación PUNCTURE")
	# Verificar evaluación conjunta de las 4 ruedas ante el pinchazo en FL.
	for i in 4:
		var delta_i := int(sim.substep_audit["tire_wheel_eval_calls"][i]) - evals_before
		_check(delta_i == 1, "pinchazo en FL forzó evaluación conjunta en rueda %d (delta=%d)" % [i, delta_i])

	scene.queue_free()
	await process_frame
