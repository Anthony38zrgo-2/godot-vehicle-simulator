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
