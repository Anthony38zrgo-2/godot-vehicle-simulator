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
		var calibrated := model.variable_drag_ratio
		for fraction in [0.45, 0.65, 0.9]:
			var rpm: float = fraction * model.maximum_rpm
			var expected: float = -model.peak_torque_nm * (model.constant_brake_ratio + fraction * calibrated)
			var full := model.engine_torque_at_rpm(rpm, 1.0)
			var closed := model.engine_torque_at_rpm(rpm, 0.0)
			model.variable_drag_ratio = old_drag
			var baseline := model.engine_torque_at_rpm(rpm, 1.0)
			model.variable_drag_ratio = calibrated
			if not is_equal_approx(full, baseline) or not is_equal_approx(closed, expected) or not is_equal_approx(model.mechanical_drag_ratio, old_drag * 0.15):
				push_error("%s at %s rpm" % [id, rpm])
				failures += 1
		model.current_gear = 3
		model.engine_rpm = 1000.0
		model.resolve_freewheel(0.0, 4800.0 * TAU / 60.0 / (model.gear_ratios[2] * model.final_drive_ratio))
		if model.freewheel_active != (id == "rt-saab-96-v4"):
			push_error("Freewheel %s" % id)
			failures += 1
	print("CDI engine braking: %d profiles, %d failures" % [menu.cdi_cars.size(), failures])
	quit(1 if failures else 0)
