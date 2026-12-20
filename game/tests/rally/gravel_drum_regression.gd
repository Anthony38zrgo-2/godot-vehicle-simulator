extends SceneTree

func _initialize() -> void:
	var profile := VehicleProfileLoader.load_profile("res://data/vehicles/ford-escort-rs2000/vehicle.json")
	assert(profile.ok)
	var model := VehicleThermalModel.new()
	model.configure(profile.domains)
	model.set_compound("gravel_normal")
	model.reset_for_stage(profile.domains)
	var cfg := model._axle_tire_config(2)
	assert(is_equal_approx(VehicleThermalModel.ejection_fraction(cfg, "Gravel", -10.0), 0.30))
	assert(VehicleThermalModel.ejection_fraction(cfg, "Asphalt", 20.0) == 0.0)
	assert(VehicleThermalModel.ejection_fraction(cfg, "Gravel", 0.0) == 0.0)
	assert(VehicleThermalModel.ejection_fraction(cfg, "Sand", 100.0) < 0.65)
	assert(VehicleThermalModel.longitudinal_dissipation(1000, 100, 600, 300) == 600)
	assert(VehicleThermalModel.longitudinal_dissipation(1000, 100, 0, 900) == 0)
	assert(model.drum_profiles[0].is_empty() and not model.drum_profiles[2].is_empty())
	var rear := model.tire_states[2]
	var start := float(rear.brake_disc_c)
	var net_j := 0.0
	for i in 250:
		model.advance_tire(2, 0, 20000, 20, 0.02)
		net_j += (rear.brake_heating_w - rear.brake_cooling_w) * 0.02
	var stored := 500.0 * (float(rear.brake_disc_c) - start) + 2000.0 * (float(rear.brake_body_c) - start)
	assert(absf(net_j - stored) < 0.1)
	assert(rear.brake_disc_c > rear.brake_body_c and rear.brake_body_c > start)
	print("Escort 5s 20kW start=", start, " inner=", rear.brake_disc_c, " body=", rear.brake_body_c, " error_J=", stored - net_j)
	var peak := float(rear.brake_disc_c)
	for i in 500:
		model.advance_tire(2, 0, 0, 20, 0.02)
	assert(rear.brake_disc_c < peak and rear.brake_disc_c > rear.brake_body_c)
	model.reset_for_stage(profile.domains)
	assert(model.tire_states[2].brake_body_c == model.tire_states[2].brake_disc_c)
	print("GRAVEL_DRUM PASS")
	quit()
