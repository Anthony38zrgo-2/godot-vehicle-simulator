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
	var largest_fast_error_m := 0.0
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
					for seed in [-1.0, 0.001, 0.02, 0.15]:
						var fast := TireRadialModel.invert_packed_elastic_fast(packed, load_n, 0.15, seed)
						if not is_finite(fast):
							push_error("Non-finite fast radial deflection")
							quit(1)
							return
						largest_fast_error_m = maxf(largest_fast_error_m, absf(expected - fast))
	print("TIRE_RADIAL_INVERSION max_error_m=", largest_error_m, " fast_max_error_m=", largest_fast_error_m)
	var publication_ok := _check_publication(profile.domains)
	quit(0 if largest_error_m <= 1.0e-8 and largest_fast_error_m <= 1.0e-7 and publication_ok else 1)


func _check_publication(domains: Dictionary) -> bool:
	var tire := TireModel.new()
	tire.configure(domains, {}, [2500.0, 2500.0, 2500.0, 2500.0])
	var ok := true
	for rust_enabled in [false, true]:
		tire.use_rust_backend = rust_enabled
		tire.reset_patch(0)
		var start := tire.fast_deflection_fallback_count
		tire.publish_radial_deflection(0, 0.0)
		_evaluate(tire, 900.0)
		var accepts_zero := (
			tire.fast_deflection_fallback_count == start
			and float(tire.states[0].estimated_carcass_deflection_m) == 0.0
		)
		tire.publish_radial_deflection(0, 0.02)
		_evaluate(tire, 900.0)
		_evaluate(tire, 900.0)
		var holds := tire.fast_deflection_fallback_count == start
		for step in 8:
			_evaluate(tire, 900.0)
		var expires := tire.fast_deflection_fallback_count > start
		var expired_count := tire.fast_deflection_fallback_count
		_evaluate(tire, 900.0)
		var stays_expired := tire.fast_deflection_fallback_count == expired_count + 1
		tire.publish_radial_deflection(0, 0.02)
		_evaluate(tire, 0.0)
		var before_landing := tire.fast_deflection_fallback_count
		_evaluate(tire, 900.0)
		var releases_at_liftoff := tire.fast_deflection_fallback_count == before_landing + 1
		var passed := accepts_zero and holds and expires and stays_expired and releases_at_liftoff
		print("TIRE_RADIAL_PUBLICATION rust_requested=", rust_enabled, " passed=", passed, " cases=", [accepts_zero, holds, expires, stays_expired, releases_at_liftoff])
		ok = ok and passed
	return ok


func _evaluate(tire: TireModel, load_n: float) -> void:
	tire.evaluate(0, load_n, "Gravel", 7.0, 0.0, 25.0, 0.28, 0.0, 1.0, 180.0, 1.0 / 120.0, 60.0)
