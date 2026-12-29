extends SceneTree

const POSITIONS := ["stiff", "semi_stiff", "balanced", "semi_soft", "soft"]
var checked := 0


func _initialize() -> void:
	var registry: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/vehicles/registry.json"))
	for car in registry.vehicles.values():
		var profile := "res://data/vehicles/%s/vehicle.json" % car.Profile
		var path := "res://assets/rally/%s/manifest.json" % car.Assets
		var asset: Dictionary
		if FileAccess.file_exists(path):
			asset = JSON.parse_string(FileAccess.get_file_as_string(path))
		else:
			print("Using profile geometry for ", car.Profile)
			asset = {"geometry": VehicleProfileLoader.load_profile(profile).domains.chassis.geometry}
		var sim := FordRallyVehicleSimulation.new()
		var result := sim.configure(asset, profile)
		if not result.ok or not check_vehicle(sim):
			push_error("Ride preset failure: %s after %d combinations" % [car.Profile, checked])
			quit(1)
			return
	print("RIDE PRESETS PASSED: ", checked, " combinations")
	quit(0 if checked == registry.vehicles.size() * 125 and checked > 0 else 1)


func check_vehicle(sim: FordRallyVehicleSimulation) -> bool:
	var sm := sim.suspension_model
	var setup := sim.current_setup_values()
	var presets: Dictionary = sim.setup_design_suspension.get("ride_presets", {})
	if presets.size() != 5 or not sim.apply_setup_values(setup).ok:
		return false
	var stock := sm.axle_parameters.duplicate(true)
	# Compare each independent slider with the same car's authored preset.
	var parts := ["height", "spring", "bump", "rebound"]
	for path: String in RallySetupCatalog.AXLE_FIELDS:
		for level in [1, 2, 4, 5, 3]:
			var custom := setup.duplicate()
			custom[path] = float(level)
			var applied := sim.apply_setup_values(custom)
			if not applied.ok or RallySetupCatalog.suspension_level(applied.values, path) != level:
				return false
			for i in 4:
				var axle := "front" if i < 2 else "rear"
				var preset: Dictionary = presets[POSITIONS[level - 1]]
				var ride := preset.merged(preset.get(axle, {}), true)
				var original: Dictionary = stock[i]
				var baseline := [0.0, original.spring_rate, original.bump_damping, original.rebound_damping]
				var target := [-ride.height_delta_mm / 1000.0, original.spring_rate * ride.spring_factor,
					original.bump_damping * ride.bump_damping_factor, original.rebound_damping * ride.rebound_damping_factor]
				var actual := [sm._rest_offset[i], sm._spring_rate[i], sm._bump_damping[i], sm._rebound_damping[i]]
				for j in parts.size():
					var changed: bool = path == "garage." + axle + "_" + parts[j]
					if not is_equal_approx(actual[j], target[j] if changed else baseline[j]):
						push_error("Unexpected coupling: %s level %d wheel %d %s" % [path, level, i, parts[j]])
						return false
	for extreme in [1, 5]:
		var mixed := setup.duplicate()
		for path: String in RallySetupCatalog.AXLE_FIELDS:
			mixed[path] = extreme if path.begins_with("garage.front") else 6 - extreme
		mixed["garage.front_arb"] = extreme
		mixed["garage.rear_arb"] = 6 - extreme
		var restored := sim.apply_setup_values(JSON.parse_string(JSON.stringify(mixed)))
		if not restored.ok:
			return false
		for path in RallySetupCatalog.AXLE_FIELDS + ["garage.front_arb", "garage.rear_arb"]:
			if restored.values.get(path) != mixed[path]:
				return false
		for i in 4:
			if not (sm._spring_rate[i] > 0 and sm._bump_damping[i] > 0 and sm._rebound_damping[i] > 0):
				return false
	var invalid := presets.duplicate(true)
	invalid.balanced.spring_factor = 1.1
	if VehicleSuspensionModel.validate_ride_presets({"ride_presets": invalid}).is_empty():
		return false
	for front in range(1, 6):
		for rear in range(1, 6):
			setup["garage.front_arb"] = float(front)
			setup["garage.rear_arb"] = float(rear)
			setup["garage.suspension"] = 3.0
			if not sim.apply_setup_values(setup).ok:
				return false
			var bars := [sm.front_arb_stiffness_n_per_m, sm.rear_arb_stiffness_n_per_m]
			for level in [1, 2, 5, 4, 3]:
				setup["garage.suspension"] = float(level)
				if not sim.apply_setup_values(setup).ok:
					return false
				if bars != [sm.front_arb_stiffness_n_per_m, sm.rear_arb_stiffness_n_per_m]:
					return false
				if level == 3 and sm.axle_parameters != stock:
					return false
				var preset: Dictionary = presets[POSITIONS[level - 1]]
				for i in 4:
					var side := "front" if i < 2 else "rear"
					var ride := preset.merged(preset.get(side, {}), true)
					var original: Dictionary = stock[i]
					var corner: Dictionary = sm.axle_parameters[i]
					if not is_equal_approx(sm._rest_offset[i], -ride.height_delta_mm / 1000.0):
						return false
					if not is_equal_approx(sm._spring_rate[i], original.spring_rate * ride.spring_factor):
						return false
					if not is_equal_approx(corner.ride_frequency_hz, original.ride_frequency_hz * sqrt(ride.spring_factor)):
						return false
					if not is_equal_approx(sm._bump_damping[i], original.bump_damping * ride.bump_damping_factor):
						return false
					if not is_equal_approx(sm._rebound_damping[i], original.rebound_damping * ride.rebound_damping_factor):
						return false
					if sm._bump_stop_stiffness[i] != original.bump_stop_stiffness:
						return false
				checked += 1
	return true
