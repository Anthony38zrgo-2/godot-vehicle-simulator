extends SceneTree

var failures: Array[String] = []


func check(ok: bool, message: String = "") -> bool:
	if not ok:
		var msg := message if not message.is_empty() else "damage_system_contract assertion failed"
		failures.append(msg)
		push_error(msg)
	return ok


func _initialize() -> void:
	call_deferred("run_tests")


func run_tests() -> void:
	print("STARTING DAMAGE SYSTEM CONTRACT...")
	test_profile_loading()
	test_damage_validation()
	test_thermal_damage_mechanics()
	test_oil_model()
	test_impact_zones()
	test_underbody_damage()
	test_wheel_damage()
	test_transmission_damage()
	test_visual_damage()
	test_vfx_and_hud()
	test_quick_repairs()
	if failures.is_empty():
		print("ALL DAMAGE SYSTEM CONTRACT TESTS PASSED!")
	else:
		print("DAMAGE SYSTEM CONTRACT FAILURES: ", failures)
	quit(0 if failures.is_empty() else 1)


func test_profile_loading() -> void:
	var result := VehicleProfileLoader.load_profile("res://data/vehicles/ford-escort-rs2000/vehicle.json")
	check(bool(result.get("ok", false)), "Vehicle profile with damage domain must load successfully")
	var domains: Dictionary = result.get("domains", {})
	check(domains.has("damage"), "Loaded profile must contain damage domain")
	var damage_doc: Dictionary = domains["damage"]
	check(damage_doc.has("collision") and damage_doc.has("landing") and damage_doc.has("thermal") and damage_doc.has("steam"), "damage.json must have all sections")
	var damage_validation := VehicleProfileLoader._validate_damage_domain(damage_doc)
	check(bool(damage_validation.get("ok", false)), "damage domain schema must validate cleanly")
	check(str(result.get("profile_id", "")) == "ford_escort_rs2000_1971", "profile_id must match vehicle manifest")
	print("PASS: test_profile_loading")


func test_damage_validation() -> void:
	# Test schema validation failure on invalid domain
	var bad_collision := {"schema_version": 1, "collision": {"minimum_speed_m_s": 10.0, "full_severity_speed_m_s": 5.0}}
	var res1 := VehicleProfileLoader._validate_damage_domain(bad_collision)
	check(not bool(res1.get("ok", false)), "Should reject minimum_speed >= full_severity_speed")

	var bad_thermal := {
		"schema_version": 1,
		"collision": {"minimum_speed_m_s": 2.0, "full_severity_speed_m_s": 10.0, "maximum_radiator_damage": 0.5, "maximum_engine_damage": 0.3, "severity_exponent": 1.0, "zone_weights": {}},
		"landing": {"minimum_speed_m_s": 2.0, "full_severity_speed_m_s": 10.0, "maximum_radiator_damage": 0.5, "maximum_engine_damage": 0.3, "severity_exponent": 1.0, "zone_weights": {}},
		"thermal": {"minimum_cooling_factor": 0.0, "minimum_torque_factor": 0.6, "damage_start_c": 110.0, "full_rate_temperature_c": 120.0, "grace_seconds": 6.0, "maximum_damage_per_second": 0.015},
		"steam": {"start_damage": 0.25, "continuous_damage": 0.50, "heavy_damage": 0.75}
	}
	var res2 := VehicleProfileLoader._validate_damage_domain(bad_thermal)
	check(not bool(res2.get("ok", false)), "Should reject minimum_cooling_factor <= 0")
	print("PASS: test_damage_validation")


func test_thermal_damage_mechanics() -> void:
	var profile := VehicleProfileLoader.load_profile("res://data/vehicles/ford-escort-rs2000/vehicle.json")
	var domains: Dictionary = profile["domains"]
	var model := VehicleThermalModel.new()
	model.configure(domains)

	check(model.radiator_damage == 0.0, "Initial radiator damage must be 0")
	check(model.engine_damage == 0.0, "Initial engine damage must be 0")
	check(model.overheat_exposure_s == 0.0, "Initial overheat exposure must be 0")

	# Apply damage
	model.apply_damage(0.40, 0.15)
	check(absf(model.radiator_damage - 0.40) < 0.001, "Radiator damage must equal applied value")
	check(absf(model.engine_damage - 0.15) < 0.001, "Engine damage must equal applied value")

	# Snapshot verification
	var snap := model.get_engine_thermal_state_snapshot()
	check(absf(float(snap["radiator_damage_percent"]) - 40.0) < 0.1, "Snapshot percent must match")
	check(absf(float(snap["engine_damage_percent"]) - 15.0) < 0.1, "Snapshot percent must match")

	# Advance engine below overheat threshold (water temp 85 C): no exposure or permanent damage
	var prev_engine_dmg := model.engine_damage
	model.advance_engine(0.016, 5000.0, 100.0, 20.0, 1.2)
	check(model.overheat_exposure_s == 0.0, "No overheat exposure when water temp is normal")
	check(model.engine_damage == prev_engine_dmg, "No permanent damage accumulation below threshold")

	# Overheat testing: force water temperature to 115 C
	model.water_temperature_c = 115.0
	# Advance 4 seconds (less than grace_seconds = 6.0)
	for i in 250:
		model.advance_engine(0.016, 5000.0, 100.0, 20.0, 1.2)
		model.water_temperature_c = 115.0 # hold hot
	check(model.overheat_exposure_s > 3.8 and model.overheat_exposure_s <= 4.1, "Overheat exposure should accumulate to ~4s")
	check(model.engine_damage == prev_engine_dmg, "Within 6s grace period, no extra permanent damage")

	# Advance 3 more seconds (> 6s grace): damage must now accumulate
	for i in 187:
		model.advance_engine(0.016, 5000.0, 100.0, 20.0, 1.2)
		model.water_temperature_c = 115.0
	check(model.engine_damage > prev_engine_dmg, "Permanent engine damage must accumulate past grace period")

	# Cooling recovery test: cool down at idle
	model.water_temperature_c = 85.0
	model.engine_block_temperature_c = 85.0
	var frozen_damage := model.engine_damage
	for i in 250:
		model.advance_engine(0.016, 900.0, 0.0, 30.0, 1.2)
	check(model.overheat_exposure_s == 0.0, "Overheat exposure counter must recover to 0")
	check(model.engine_damage == frozen_damage, "Permanent damage is preserved upon cooling")

	# Torque floor test under maximum damage
	model.radiator_damage = 1.0
	model.engine_damage = 1.0
	model.water_temperature_c = 125.0
	model.oil_temperature_c = 150.0
	model._update_torque_derating()
	check(model.available_engine_torque_fraction >= 0.599, "Torque must not drop below minimum floor (0.60)")
	check(model.available_engine_torque_fraction <= 0.601, "Torque at max damage and critical temp must be at floor (0.60)")

	# Stage transitions reset thermal/overheat state while preserving permanent mechanical damage.
	var persisted_engine_dmg := model.engine_damage
	model.overheat_exposure_s = 3.5
	model.reset_for_stage(domains)
	check(model.radiator_damage == 1.0 and model.engine_damage == persisted_engine_dmg, "reset_for_stage preserves permanent radiator/engine damage")
	check(model.overheat_exposure_s == 0.0, "reset_for_stage resets overheat exposure to 0")
	print("PASS: test_thermal_damage_mechanics")


func test_oil_model() -> void:
	var profile := VehicleProfileLoader.load_profile("res://data/vehicles/ford-escort-rs2000/vehicle.json")
	var domains: Dictionary = profile["domains"]
	assert(not domains["powertrain"]["powertrain"]["thermal"].has("oil_cooling_duct"), "oil_cooling_duct must be removed")

	# Presion: ralentí caliente sano, aceite muy caliente, motor dañado.
	var model := VehicleThermalModel.new()
	model.configure(domains)
	model.oil_temperature_c = 90.0
	for i in 200:
		model._update_oil_pressure(1000.0, 0.02)
	assert(model.oil_pressure_bar > 1.1 and model.oil_pressure_bar < 1.3, "Hot idle pressure ~1.2 bar, got %f" % model.oil_pressure_bar)
	assert(model.oil_pressure_state() == "ok", "Healthy hot idle must be ok")
	model.oil_temperature_c = 130.0
	for i in 200:
		model._update_oil_pressure(1000.0, 0.02)
	assert(model.oil_pressure_bar < 0.8 and model.oil_pressure_state() == "critical", "Very hot oil at idle must be critical")
	model.oil_temperature_c = 90.0
	model.engine_damage = 1.0
	for i in 200:
		model._update_oil_pressure(3000.0, 0.02)
	assert(absf(model.oil_pressure_bar - 3.6 * 0.65) < 0.05, "Full engine damage must cost 35%% pressure, got %f" % model.oil_pressure_bar)
	model.engine_damage = 0.0
	for i in 200:
		model._update_oil_pressure(7000.0, 0.02)
	check(absf(model.oil_pressure_bar - 4.0) < 0.05, "Relief valve must cap at 4 bar")

	# Acoplamiento: el aceite sigue al agua y un radiador dañado lo calienta.
	var results := {}
	for damage in [0.0, 1.0]:
		var m := VehicleThermalModel.new()
		m.configure(domains)
		m.radiator_damage = damage
		for i in 6000:
			m.advance_engine(0.02, 5500.0, 120.0, 15.0, 1.2)
		results[damage] = [m.water_temperature_c, m.oil_temperature_c]
	print("OIL/WATER healthy=", results[0.0], " damaged=", results[1.0])
	check(results[1.0][1] > results[0.0][1] + 5.0, "Damaged radiator must raise oil temperature")
	check(results[0.0][1] >= results[0.0][0] - 2.0, "Under load oil must not run much colder than water")
	print("PASS: test_oil_model")


func test_impact_zones() -> void:
	var vehicle := RallyEscortVehicle.new()
	var profile := VehicleProfileLoader.load_profile("res://data/vehicles/ford-escort-rs2000/vehicle.json")
	var col_cfg: Dictionary = profile.domains.damage.collision
	# Test impact zone resolver
	check(vehicle._resolve_impact_zone(Vector3(0.0, 0.35, -1.5), Vector3(0, 0, 1)) == "nose", "Must resolve nose")
	check(vehicle._resolve_impact_zone(Vector3(0.0, 0.18, -0.8), Vector3(0, 1, 0)) == "front_underbody", "Must resolve front_underbody")
	check(vehicle._resolve_impact_zone(Vector3(0.75, 0.4, 0.0), Vector3(-1, 0, 0)) == "side", "Must resolve side")
	check(vehicle._resolve_impact_zone(Vector3(-0.75, 0.4, -1.4), Vector3(1, 0, 0)) == "side", "Side-normal hit near front fender must resolve side")
	check(vehicle._resolve_impact_zone(Vector3(0.0, 0.4, 1.6), Vector3(0, 0, -1)) == "rear", "Must resolve rear")
	check(vehicle._directional_collision_scale("nose", col_cfg) <= 1.0, "Frontal collision scale must not amplify frontal damage")
	check(vehicle._directional_collision_scale("side", col_cfg) < 1.5, "Lateral collision scale must stay proportional (simcade)")
	vehicle.free()
	test_simcade_damage_targets()
	print("PASS: test_impact_zones")


func _fresh_damage_vehicle(domains: Dictionary) -> RallyEscortVehicle:
	var vehicle := RallyEscortVehicle.new()
	vehicle.simulation.domains = domains
	vehicle.simulation.thermal_model.configure(domains)
	vehicle.simulation.powertrain_model.configure(domains)
	return vehicle


func test_underbody_damage() -> void:
	var profile := VehicleProfileLoader.load_profile("res://data/vehicles/ford-escort-rs2000/vehicle.json")
	var cfg: Dictionary = profile.domains.damage.collision
	var car := _fresh_damage_vehicle(profile.domains)
	var thermal := car.simulation.thermal_model
	var drive := car.simulation.powertrain_model
	var front := Vector3.FORWARD
	var dt := 1.0 / 120.0
	car._update_underbody_damage(dt, 0.6, 0.8, 0.0, front, cfg)
	check(thermal.engine_damage == 0.0, "Light touch")
	car._update_underbody_damage(dt, 0.6, 3.0, 0.0, front, cfg)
	var first := thermal.engine_damage
	check(first > 0.0 and thermal.radiator_damage > 0.0, "Grounded front strike")
	car._update_underbody_damage(dt, 0.6, 3.0, 0.0, front, cfg)
	check(thermal.engine_damage == first, "Repeated manifold")
	car._landing_guard = 0.15
	car._update_underbody_damage(dt, 1.0, 6.0, 20.0, front, cfg)
	check(thermal.engine_damage == first, "Landing guard")
	for i in 24:
		car._update_underbody_damage(dt, 0.0, 0.0, 0.0, front, cfg)
	var before := drive.transmission_damage
	for i in 120:
		car._update_underbody_damage(dt, 3.0 * dt, 0.0, 60.0 * dt, Vector3.ZERO, cfg)
	check(is_equal_approx(drive.transmission_damage - before, 60.0 * 0.00015 * 0.35), "Sliding wear")
	car._update_underbody_damage(dt, 0.6, 3.0, 0.0, front, cfg)
	check(is_equal_approx(thermal.engine_damage, 2.0 * first), "Rearmed strike")
	var corner := Vector3(0.75, 0.0, -1.2)
	car.simulation.wheel_positions_local.assign([front + Vector3.LEFT, corner, Vector3.BACK + Vector3.LEFT, Vector3.BACK + Vector3.RIGHT])
	var suspension := car.simulation.suspension_model
	for i in 4:
		suspension.axle_parameters.append({"bump_m": 0.2})
	var alignment := car.simulation.alignment_collision_damage
	car._update_underbody_damage(dt, 0.03, 0.0, 10.0, corner, cfg)
	car._update_underbody_damage(dt, 1.0, 9.0, 0.0, corner, cfg)
	car._apply_vertical_alignment(9.0, 1.0, corner)
	check(alignment.max() == 0.0, "Scraping, side floor transfer and remaining travel spare alignment")
	suspension.compression.fill(0.2)
	car._apply_vertical_alignment(4.5, 1.0, corner)
	car._apply_vertical_alignment(9.0, 0.79, corner)
	check(alignment.max() == 0.0, "Both vertical gates required")
	car._landing_guard = 0.15
	car._apply_vertical_alignment(6.75, 0.8, corner)
	car._apply_vertical_alignment(6.75, 0.8, corner)
	check(is_equal_approx(alignment[1], 0.0375), "Quadratic damage once during landing")
	car._apply_vertical_alignment(12.0, 1.0, Vector3.BACK)
	check(is_equal_approx(alignment[1], 0.15) and alignment[0] + alignment[2] + alignment[3] == 0.0, "Single corner and peak cap")
	for i in 12:
		car._update_underbody_damage(dt, 0.0, 0.0, 0.0, corner, cfg)
	car._apply_vertical_alignment(9.0, 1.0, Vector3.BACK + Vector3.LEFT)
	check(is_equal_approx(alignment[2], 0.15), "New strike rearms at nearest wheel")
	car._apply_chassis_damage("side", 1.0, -1.0, cfg)
	check(is_equal_approx(alignment[0], 0.15), "Direct side impacts retain alignment transfer")
	car.free()


func test_simcade_damage_targets() -> void:
	var profile := VehicleProfileLoader.load_profile("res://data/vehicles/ford-escort-rs2000/vehicle.json")
	var domains: Dictionary = profile.domains
	var cfg: Dictionary = domains.damage.collision
	# Piedra lateral a 30 km/h: penaliza, pero lejos del rojo.
	var v := _fresh_damage_vehicle(domains)
	var side_sev := clampf(v._collision_severity(30.0 / 3.6, cfg) * v._directional_collision_scale("side", cfg), 0.0, 1.0)
	v._apply_chassis_damage("side", side_sev, 0.8, cfg)
	var th := v.simulation.thermal_model
	print("SIMCADE side30 rad=%.3f eng=%.3f trans=%.3f" % [th.radiator_damage, th.engine_damage, v.simulation.powertrain_model.transmission_damage])
	check(side_sev > 0.0, "30 km/h side hit must still register damage")
	check(th.radiator_damage < 0.15 and th.engine_damage < 0.15 and v.simulation.powertrain_model.transmission_damage < 0.15, "30 km/h side hit must stay low")
	v.free()
	# Frontal a 120 km/h: daño medio-alto.
	v = _fresh_damage_vehicle(domains)
	var front_sev := clampf(v._collision_severity(120.0 / 3.6, cfg) * v._directional_collision_scale("nose", cfg), 0.0, 1.0)
	v._apply_chassis_damage("nose", front_sev, 0.0, cfg)
	th = v.simulation.thermal_model
	print("SIMCADE front120 rad=%.3f eng=%.3f trans=%.3f" % [th.radiator_damage, th.engine_damage, v.simulation.powertrain_model.transmission_damage])
	check(th.radiator_damage >= 0.45 and th.radiator_damage <= 0.85, "120 km/h frontal must leave radiator medium-high")
	check(th.engine_damage >= 0.30, "120 km/h frontal must damage the engine noticeably")
	v.free()
	# Golpe directo de rueda delantera contra piedra: transfiere algo de daño mecánico.
	v = _fresh_damage_vehicle(domains)
	var contact: Array[bool] = [true, false, false, false]
	var speed: Array[float] = [60.0 / 3.6, 0.0, 0.0, 0.0]
	var lateral: Array[float] = [0.0, 0.0, 0.0, 0.0]
	v._apply_wheel_impacts(contact, speed, domains.damage.wheel_collision, lateral)
	check(v.simulation.thermal_model.engine_damage > 0.0, "frontal wheel/rock hit must transfer some chassis damage")
	check(v.simulation.thermal_model.engine_damage < 0.15, "wheel/rock transfer must stay moderate")
	v.free()
	print("PASS: test_simcade_damage_targets")


func test_wheel_damage() -> void:
	var vehicle := RallyEscortVehicle.new()
	var profile := VehicleProfileLoader.load_profile("res://data/vehicles/ford-escort-rs2000/vehicle.json")
	var cfg: Dictionary = profile.domains.damage.wheel_collision
	var thermal := vehicle.simulation.thermal_model
	thermal.configure(profile.domains)
	var contact: Array[bool] = [false, true, false, false]
	var speed: Array[float] = [0.0, 3.0, 0.0, 0.0]
	vehicle._apply_wheel_impacts(contact, speed, cfg)
	check(is_zero_approx(float(thermal.tire_states[1].get("leak_per_second", 0.0))), "below puncture threshold has no leak")
	speed[1] = 6.0
	vehicle._apply_wheel_impacts(contact, speed, cfg)
	check(float(thermal.tire_states[1].get("rim_deformation", 0.0)) > 0.0, "rim takes damage before tire punctures")
	check(is_zero_approx(float(thermal.tire_states[1].get("leak_per_second", 0.0))), "moderate hit damages rim without puncturing tire")
	check(is_zero_approx(vehicle.simulation.brake_collision_loss[1]), "below brake damage speed preserves brake")
	speed[1] = 9.0
	vehicle._apply_wheel_impacts(contact, speed, cfg)
	var pressure_before := float(thermal.tire_states[1].pressure_bar_gauge)
	thermal.advance_tire(1, 0.0, 0.0, 0.0, 1.0)
	check(float(thermal.tire_states[1].pressure_bar_gauge) < pressure_before, "punctured tire loses pressure")
	check(is_equal_approx(float(thermal.tire_states[1].pressure_loss_fraction), float(cfg.slow_leak_per_second)), "slow leak fraction updated")
	speed[1] = 18.0
	vehicle._apply_wheel_impacts(contact, speed, cfg)
	var brake_loss := vehicle.simulation.brake_collision_loss[1]
	var rim := float(thermal.tire_states[1].rim_deformation)
	var alignment := vehicle.simulation.alignment_collision_damage[1]
	check(rim > 0.0 and is_zero_approx(float(thermal.tire_states[0].get("rim_deformation", 0.0))), "rim deformation isolated to struck wheel")
	check(alignment > 0.0 and is_zero_approx(vehicle.simulation.alignment_collision_damage[0]), "alignment damage isolated to struck wheel")
	check(brake_loss > 0.0 and is_zero_approx(vehicle.simulation.brake_collision_loss[0]), "brake damage isolated to struck wheel")
	vehicle._apply_wheel_impacts(contact, speed, cfg)
	check(is_equal_approx(vehicle.simulation.brake_collision_loss[1], brake_loss), "repeat low-impulse contact does not double brake loss")
	check(is_equal_approx(float(thermal.tire_states[1].rim_deformation), rim), "repeat contact preserves rim deformation")
	check(is_equal_approx(vehicle.simulation.alignment_collision_damage[1], alignment), "repeat contact preserves alignment damage")
	thermal.advance_tire(1, 0.0, 0.0, 0.0, 0.5)
	check(is_zero_approx(float(thermal.tire_states[1].pressure_bar_gauge)), "cut tire deflates completely")
	check(is_zero_approx(float(thermal.tire_states[0].get("leak_per_second", 0.0))), "other corner remains intact")
	vehicle.free()
	print("PASS: test_wheel_damage")


func test_transmission_damage() -> void:
	var profile := VehicleProfileLoader.load_profile("res://data/vehicles/ford-escort-rs2000/vehicle.json")
	var powertrain := VehiclePowertrainModel.new()
	var healthy_shift_seconds := 0.0
	for damage in [0.0, 0.5, 1.0]:
		powertrain.configure(profile["domains"])
		powertrain.transmission_damage = damage
		powertrain.current_gear = 1
		powertrain.set_gear(2)
		var elapsed := 0.0
		while powertrain.shift_phase != "idle" and elapsed < 2.0:
			powertrain.advance(0.005, 0.0, 1.0, 1.0)
			powertrain.solve_rotation(0.005, [0.0, 0.0, 0.0, 0.0], [1.0, 1.0, 1.0, 1.0], [0.0, 0.0, 0.0, 0.0], [0.0, 0.0, 0.0, 0.0])
			elapsed += 0.005
		check(powertrain.current_gear == 2 and powertrain.shift_phase == "idle", "shift finishes")
		if damage == 0.0:
			healthy_shift_seconds = elapsed
		check(absf(elapsed - healthy_shift_seconds - float(damage)) <= 0.01, "damaged shift scales linearly")
	print("PASS: test_transmission_damage")


func test_visual_damage() -> void:
	var vehicle := load("res://scenes/rally/ford_escort_rs2000_1971.tscn").instantiate() as RigidBody3D
	root.add_child(vehicle)
	var controller := vehicle.get_node("VisualDamage")
	var config: Dictionary = vehicle.simulation.domains.damage.visual
	var left: Dictionary = controller._surfaces.headlight_left[0]
	var right: Dictionary = controller._surfaces.headlight_right[0]
	var left_light := controller.get_node("HeadlightLeft") as SpotLight3D
	var right_light := controller.get_node("HeadlightRight") as SpotLight3D
	vehicle.set_stage_headlights(18.0)
	controller._process(0.0)
	check(left_light.visible and right_light.visible, "headlights on at dusk")
	vehicle.set_stage_headlights(6.0)
	controller._process(0.0)
	check(not left_light.visible and not right_light.visible, "headlights off in day")
	vehicle.set_stage_headlights(2.5)
	controller._process(0.0)
	check(left_light.visible and right_light.visible, "headlights on at night")
	controller.register_impact(Vector3(-0.55, 0.5, -1.75), Vector3.BACK, 0.32, config)
	controller._process(0.0)
	check(left.mesh.get_surface_override_material(left.surface) == left.material, "broken left headlight material")
	check(not left_light.visible and right_light.visible, "left light extinguished")
	check(right.mesh.get_surface_override_material(right.surface) == right.lit, "right headlight stays lit")
	vehicle.toggle_headlights()
	controller._process(0.0)
	check(not left_light.visible and not right_light.visible, "toggle off extinguishes right light")
	vehicle.toggle_headlights()
	controller._process(0.0)
	check(not left_light.visible and right_light.visible, "toggle on leaves broken left off")
	check(controller._healthy.hood.visible and controller._healthy.interior.visible, "healthy body panels intact initially")

	controller.register_impact(Vector3(0.0, 0.55, -1.8), Vector3.BACK, 0.50, config)
	controller._process(0.0)
	check(controller._damaged.hood.visible and not controller._healthy.hood.visible, "damaged hood swapped")
	check(controller._healthy.interior.visible, "interior still healthy before heavy hit")

	controller.register_impact(Vector3(0.0, 0.55, -1.8), Vector3.BACK, 0.65, config)
	controller._process(0.0)
	check(not controller._healthy.interior.visible and controller._damaged.interior.visible, "damaged interior swapped")
	var effects := vehicle.get_node("VehicleVFX") as RallyVehicleVFX
	var shards := effects.wheel_particles.particles.filter(func(p): return p.ticks > 0 and p.kind == effects.WHEEL_PARTICLES.Kind.GLASS)
	check(shards.is_empty(), "Windshield damage uses the broken glass material without shards")
	for binding in controller._surfaces.windshield:
		check(binding.mesh.get_surface_override_material(binding.surface) == binding.material, "windshield cracked material")

	for binding in controller._exterior_windows:
		if binding.has("cracked"):
			check(binding.mesh.get_surface_override_material(binding.surface) == binding.tinted_cracked, "exterior window tinted cracked")
	vehicle.set_glass_cockpit_view(true)
	for binding in controller._exterior_windows:
		if binding.has("cracked"):
			check(binding.mesh.get_surface_override_material(binding.surface) == binding.cracked, "cockpit window cracked")
	var steam := vehicle.get_node("VehicleVFX/RadiatorSteam") as GPUParticles3D
	var steam_material := (steam.draw_pass_1 as QuadMesh).material as ShaderMaterial
	check(steam_material.get_shader_parameter("unlit") == null, "steam shader parameter intact")

	controller.register_impact(Vector3(0.0, 0.58, 1.9), Vector3.FORWARD, 0.9, config)
	controller._process(0.0)
	check(controller._damaged.trunk.visible and controller._damaged.body.visible, "damaged trunk and body swapped")
	check(not controller._healthy.body.visible and not controller._healthy.trunk.visible, "healthy body and trunk hidden")
	var damaged_left: Dictionary = controller._surfaces.headlight_left[1]
	check(damaged_left.mesh.get_surface_override_material(damaged_left.surface) == damaged_left.material, "damaged body headlight surface")
	vehicle.reset_to_pose(Vector3.UP, 0.0)
	check(controller._damaged.body.visible and controller._damaged.interior.visible, "pose reset keeps visual damage")
	vehicle.free()
	print("PASS: test_visual_damage")


func test_vfx_and_hud() -> void:
	# HUD verification
	var hud_class = load("res://scripts/rally/formula_hud_panels.gd")
	var hud = hud_class.new()
	check(hud.DAMAGE_RECT == Rect2(88, 444, 226, 114), "DAMAGE_RECT coordinates must match minimalist mid-left CMR2 layout")
	check(hud._damage_color(0.10) == hud.C_GREEN, "0-25% should be nominal green")
	check(hud._damage_color(0.35) == hud.C_GOLD, "25-50% should be gold/amber")
	check(hud._damage_color(0.60) == Color("#f08c35"), "50-75% should be warm orange")
	check(hud._damage_color(0.85) == hud.C_ROSE, ">=75% should be critical rose/red")
	hud.free()

	# VFX Shader verification
	var shader = load("res://shaders/vfx/particle_alpha.gdshader")
	check(shader != null, "VFX shader must load cleanly")
	print("PASS: test_vfx_and_hud")


func test_quick_repairs() -> void:
	var profile := VehicleProfileLoader.load_profile("res://data/vehicles/ford-escort-rs2000/vehicle.json")
	var domains: Dictionary = profile["domains"]
	var model := VehicleThermalModel.new()
	model.configure(domains)

	# 1. ThermalModel quick_repair_radiator
	model.radiator_damage = 0.0
	check(not model.quick_repair_radiator(), "Should not repair if radiator damage is 0")
	check(model.radiator_damage == 0.0, "Damage must remain unchanged")

	# Default step recovers 20% radiator damage and normalizes overheat exposure/temperatures
	model.radiator_damage = 0.18
	model.water_temperature_c = 105.0
	check(model.quick_repair_radiator(), "Should repair when radiator damage > 0")
	check(absf(model.radiator_damage - 0.0) < 0.0001, "Radiator damage <= 20% restores to 0% with default step")

	# Heavy damage with explicit custom_target (used by heavy workshop kit)
	model.radiator_damage = 0.92
	model.water_temperature_c = 118.0
	model.oil_temperature_c = 132.0
	model.overheat_exposure_s = 4.8
	var repaired := model.quick_repair_radiator()
	check(repaired, "Should repair successfully on default step from 92%")
	check(absf(model.radiator_damage - 0.72) < 0.0001, "Default quick_repair_radiator step recovers 20% damage")
	var custom_repaired := model.quick_repair_radiator(0.50)
	check(custom_repaired, "Should repair to explicit custom_target")
	check(absf(model.radiator_damage - 0.50) < 0.0001, "Custom target sets exact target damage")
	check(model.overheat_exposure_s == 0.0, "Overheat exposure must reset to 0 after repair")
	check(model.water_temperature_c <= 90.0, "Water temperature must be normalized to operating temperature")
	check(model.oil_temperature_c <= 100.0, "Oil temperature must be normalized")

	# 2. Pause menu inventory logic
	var pause_script = load("res://scripts/rally/rally_pause_inventory.gd")
	var pause_menu = pause_script.new()

	# Create a dummy session with vehicle simulation and competition
	var dummy_script = GDScript.new()
	dummy_script.source_code = "extends Node\nvar vehicle: Node\nvar competition: RefCounted\nvar course: RefCounted\nvar head_up_display = null\nvar camera_rig = null\nvar pacenotes = null\nvar practice_mode: bool = true\nvar event_weather = null\n"
	dummy_script.reload()
	var dummy_session = dummy_script.new()
	var vehicle = RallyEscortVehicle.new()
	dummy_session.vehicle = vehicle
	pause_menu.session = dummy_session

	# With damage < 5%, quick repairs is false
	model.radiator_damage = 0.01
	vehicle.simulation.thermal_model = model
	check(not pause_menu.has_quick_repairs(), "has_quick_repairs must be false when damage < 5%")

	# With damage >= 5%, quick repairs is true
	model.radiator_damage = 0.25
	check(pause_menu.has_quick_repairs(), "has_quick_repairs must be true when damage >= 5%")

	# 3. Session quick repair execution and penalty
	var competition_script = load("res://scripts/rally/rally_competition.gd")
	var comp = competition_script.new()
	comp.configure("res://data/competition/stages/russia_stage1.json", 1974)
	dummy_session.competition = comp
	var course_script = load("res://scripts/rally/rally_stage_progress.gd")
	var crs = course_script.new()
	var sample_pts: Array[Vector3] = [Vector3.ZERO, Vector3(0, 0, 50)]
	crs.points = sample_pts
	dummy_session.course = crs
	var pacenotes_ctrl = load("res://scripts/rally/rally_pacenote_controller.gd").new()
	var weather_ctrl = load("res://scripts/rally/rally_weather_controller.gd").new()
	dummy_session.pacenotes = pacenotes_ctrl
	dummy_session.event_weather = weather_ctrl

	# Test session logic directly via thermal model + competition penalty contract
	var prev_penalties_ms := int(comp.player_penalty_ms)
	model.radiator_damage = 0.85
	check(model.radiator_damage >= 0.70, "Damage is at or above 70%")
	check(model.quick_repair_radiator(0.50), "Heavy quick repair target succeeds")
	check(absf(model.radiator_damage - 0.50) < 0.0001, "Radiator damage restored to 50%")
	comp.add_penalty("player", 60000, "Reparación de radiador")

	check(comp.player_penalty_ms == prev_penalties_ms + 60000, "Must add exactly 60000ms (+1 min) penalty")
	check(comp.player_penalties.size() > 0, "Penalties list must record event")
	check(comp.player_penalties[-1]["reason"] == "Reparación de radiador", "Reason must be 'Reparación de radiador'")
	check(comp.player_penalties[-1]["milliseconds"] == 60000, "Penalty duration must be 60000ms")

	if pacenotes_ctrl is Node:
		pacenotes_ctrl.free()
	if weather_ctrl is Node:
		weather_ctrl.free()
	pause_menu.free()
	vehicle.free()
	dummy_session.free()
	print("PASS: test_quick_repairs")
