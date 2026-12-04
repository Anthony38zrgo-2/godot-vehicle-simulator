extends SceneTree


func _initialize() -> void:
	var profile := VehicleProfileLoader.load_profile("res://data/vehicles/ford-escort-rs2000/vehicle.json")
	if not profile.get("ok", false):
		push_error("Unable to load the Escort tire profile")
		quit(1)
		return
	var tires: Dictionary = profile.domains.tires.tires
	var packed: Array[float] = []
	var largest_error_m := 0.0
	for axle in ["front", "rear"]:
		var template := TireRadialModel.prepare_static_template(tires, axle, 60.0)
		for pressure in [0.0, 100.0, 180.0, 300.0]:
			for temperature in [-10.0, 30.0, 60.0, 120.0]:
				TireRadialModel.update_packed_from_template(packed, template, pressure, temperature)
				var coefficients := TireRadialModel.prepare_coefficients(tires, axle, pressure, temperature, 60.0)
				for load_n in [0.0, 0.00011, 100.0, 3000.0, 18000.0, 50000.0, 100000.0]:
					var expected := TireRadialModel.invert_deflection_m(coefficients, load_n, 0.15)
					var actual := TireRadialModel.invert_packed_elastic(packed, load_n, 0.15)
					if not is_finite(actual):
						push_error("Non-finite packed radial deflection")
						quit(1)
						return
					largest_error_m = maxf(largest_error_m, absf(expected - actual))
	print("TIRE_RADIAL_INVERSION max_error_m=", largest_error_m)
	quit(0 if largest_error_m <= 1.0e-8 else 1)
