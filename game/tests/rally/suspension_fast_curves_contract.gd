extends SceneTree


func _initialize() -> void:
	var registry: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/vehicles/registry.json"))
	var count := 0
	for car in registry.vehicles.values():
		var profile := VehicleProfileLoader.load_profile("res://data/vehicles/%s/vehicle.json" % car.Profile)
		var path := "res://assets/rally/%s/manifest.json" % car.Assets
		var asset: Dictionary
		if FileAccess.file_exists(path):
			asset = JSON.parse_string(FileAccess.get_file_as_string(path))
		else:
			print("Profile geometry only ", car.Id)
			asset = {"geometry": profile.domains.chassis.geometry}
		var mass := VehicleMassModel.new()
		if not profile.ok or not mass.configure(profile.domains, asset).ok:
			push_error(car.Id)
			continue
		var model := VehicleSuspensionModel.new()
		if not model.configure(profile.domains, asset.geometry, mass.resolve(mass.fuel_initial_kg)).ok:
			push_error(car.Id)
			continue
		model.sync_flat_parameters()
		for i in 4:
			var bump := model._fast_factor[i]
			var rebound := model._rebound_fast[i]
			var compression := model.evaluate_damper(i, 2.0, 0.008, 25.0)
			var extension := model.evaluate_damper(i, -2.0, 0.008, 25.0)
			if not (compression > 0 and extension < 0 and bump > 0 and rebound > bump and rebound <= 1):
				push_error(str([car.Id, i, bump, rebound]))
				quit(1)
				return
		print("CURVES ", car.Id, " ", [model._fast_factor[0], model._rebound_fast[0], model._fast_factor[2], model._rebound_fast[2]])
		count += 1
	print("CALIBRATED ", count)
	quit(0 if count == registry.vehicles.size() and count > 0 else 1)
