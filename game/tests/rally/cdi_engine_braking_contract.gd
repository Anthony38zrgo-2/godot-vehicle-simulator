extends SceneTree

func _init() -> void:
	var registry: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/vehicles/registry.json"))
	var menu: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/ui/menus/countries_stages.json"))
	var failures := 0
	for id in menu.cdi_cars:
		var path := "res://data/vehicles/%s/vehicle.json" % registry.vehicles[id].Profile
		var loaded := VehicleProfileLoader.load_profile(path)
		var model := VehiclePowertrainModel.new()
		if not loaded.ok or not model.configure(loaded.domains).ok:
			push_error(path)
			failures += 1
			continue
		var old_drag := float({"gaz24": 0.020, "porsche911": 0.036}.get(id, 0.038))
		var legacy := VehiclePowertrainModel.new()
		var domains: Dictionary = loaded.domains.duplicate(true)
		domains.powertrain.powertrain.erase("mean_value_engine")
		if not legacy.configure(domains).ok or model.displacement_l <= 0.0:
			failures += 1
			continue
		model.set_engine_environment(0.0, 90.0)
		for point in [Vector2(1250, 0), Vector2(2000, 8), Vector2(3000, 12), Vector2(4000, 16), Vector2(4500, 18), Vector2(5000, 20), Vector2(6000, 23)]:
			var speed: float = model.stroke_m * point.x / 30.0
			var baseline_kpa: float = 25.0 + 2.0 * speed + 0.12 * speed * speed + 101.325 * point.x / (point.x + 600.0 / 0.82)
			var expected: float = -baseline_kpa * model.displacement_l / (2.0 * TAU) * (1.0 + point.y / 100.0)
			if not is_equal_approx(model.engine_torque_at_rpm(point.x, 0.0), expected):
				push_error("Coast calibration %s at %s rpm" % [id, point.x])
				failures += 1
		for step in range(35, 101):
			var rpm := model.maximum_rpm * step / 100.0
			model.set_engine_environment(0.0, 90.0)
			var full := model.engine_torque_at_rpm(rpm, 1.0)
			var closed := model.engine_torque_at_rpm(rpm, 0.0)
			model.set_engine_environment(4800.0, 90.0)
			var high := model.engine_torque_at_rpm(rpm, 0.0)
			model.set_engine_environment(0.0, 20.0)
			var cold := model.engine_torque_at_rpm(rpm, 0.0)
			if not is_equal_approx(full, legacy.engine_torque_at_rpm(rpm, 1.0)) or not (cold < closed and closed < high and high < 0.0) or not is_equal_approx(model.mechanical_drag_ratio, old_drag * 0.15):
				push_error("%s at %s rpm" % [id, rpm])
				failures += 1
		model.set_engine_environment(0.0, 90.0)
		model.engine_rpm = 3000.0
		for i in 120:
			model._advance_engine_torque(1.0 / 120.0, 1.0, 1.0)
		var opened := model.manifold_pressure_kpa
		model._advance_engine_torque(1.0 / 120.0, 0.0, 1.0)
		var transient := model.manifold_pressure_kpa
		for i in 120:
			model._advance_engine_torque(1.0 / 120.0, 0.0, 1.0)
		if not (opened > transient and transient > model.manifold_pressure_kpa and is_equal_approx(model.engine_torque_nm, model.engine_torque_at_rpm(3000.0, 0.0))):
			push_error("MAP %s" % id)
			failures += 1
		model.current_gear = 3
		model.engine_rpm = 1000.0
		model.resolve_freewheel(0.0, 4800.0 * TAU / 60.0 / (model.gear_ratios[2] * model.final_drive_ratio))
		if model.freewheel_active != (id == "rt-saab-96-v4"):
			push_error("Freewheel %s" % id)
			failures += 1
		if id == "rt-saab-96-v4":
			var carrier := 4000.0 * TAU / 60.0 / (model.gear_ratios[2] * model.final_drive_ratio)
			model.toggle_freewheel_lock(false)
			model.resolve_freewheel(1.0, carrier)
			if model.freewheel_locked or not model.freewheel_active:
				failures += 1
			model.engine_rpm = 4000.0
			model.input_shaft_omega_rad_s = 4000.0 * TAU / 60.0
			model.resolve_freewheel(1.0, carrier)
			if not model.freewheel_locked or model.freewheel_active:
				failures += 1
			model.toggle_freewheel_lock(false)
			if model.freewheel_locked or model.freewheel_lock_requested:
				failures += 1
			var sim := FordRallyVehicleSimulation.new()
			sim.powertrain_model = model
			var weather := RallyWeatherController.new()
			weather.current_blend = {"altitude_m": 4800.0}
			sim.weather_controller = weather
			sim.thermal_model.oil_temperature_c = 42.0
			sim._prepare_powertrain(1.0 / 120.0, {})
			if absf(model.atmospheric_pressure_kpa - 55.5) > 0.3 or model.oil_c != 42.0:
				push_error("Stage pressure or oil temperature")
				failures += 1
			for native in [false, true]:
				for locked in [false, true]:
					for driving in [false, true]:
						var m := VehiclePowertrainModel.new()
						m.configure(loaded.domains)
						m.use_rust_backend = native
						if native and m._ensure_rust_solver() == null:
							failures += 1
						m.driveline_compliance_enabled = false
						m.current_gear = 3
						m.engine_rpm = 5000.0 if driving else 1500.0
						m.input_shaft_omega_rad_s = m.engine_rpm * TAU / 60.0
						m.clutch_engagement = 1.0
						var w := 3500.0 * TAU / 60.0 / (m.gear_ratios[2] * m.final_drive_ratio)
						if locked:
							m.toggle_freewheel_lock(true)
						m.resolve_freewheel(1.0, w)
						var spins: Array[float] = [w,w,w,w]
						var inertia: Array[float] = [1.5,1.5,1.5,1.5]
						var zeros: Array[float] = [0.0,0.0,0.0,0.0]
						var torque := float(m.solve_rotation(0.002, spins, inertia, zeros, zeros).shaft_torque_nm)
						if not (torque > 0.0 if driving else (torque < 0.0 if locked else is_zero_approx(torque))):
							push_error("native=%s locked=%s drive=%s torque=%s" % [native,locked,driving,torque])
							failures += 1
	print("CDI engine braking: %d profiles, %d failures" % [menu.cdi_cars.size(), failures])
	quit(1 if failures else 0)
