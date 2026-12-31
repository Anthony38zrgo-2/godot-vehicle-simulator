extends SceneTree

const PowertrainModel := preload("res://scripts/physics/powertrain_model.gd")

var failures: int = 0


func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("FAIL: " + message)
	else:
		print("PASS: " + message)


func _load_escort_domains() -> Dictionary:
	var loaded := VehicleProfileLoader.load_profile("res://data/vehicles/ford-escort-rs2000/vehicle.json")
	check(bool(loaded.get("ok", false)), "load escort profile")
	return loaded["domains"]


func _make_escort_powertrain() -> PowertrainModel:
	var pm := PowertrainModel.new()
	var res := pm.configure(_load_escort_domains())
	check(bool(res.get("ok", false)), "configure escort powertrain")
	return pm


func _step_shift(
	pm: PowertrainModel,
	carrier_omega: float,
	throttle: float,
	auto_clutch: bool,
	clutch_input: float = 1.0,
	dt: float = 0.002,
	max_time: float = 2.0,
	car: RallyEscortVehicle = null,
) -> Dictionary:
	var spins: Array[float] = [carrier_omega, carrier_omega, carrier_omega, carrier_omega]
	var inertias: Array[float] = [1.0, 1.0, 1.0, 1.0]
	var tire_torques: Array[float] = [0.0, 0.0, 0.0, 0.0]
	var brakes: Array[float] = [0.0, 0.0, 0.0, 0.0]
	var elapsed := 0.0
	var closing_elapsed := 0.0
	var peak_neg_clutch_torque := 0.0
	var peak_rpm := pm.engine_rpm
	var cut_seen_open_sync := false
	var cut_seen_closing := false
	var engagement_at_idle := 0.0
	while elapsed < max_time and pm.shift_phase != "idle":
		var phase_before := pm.shift_phase
		if car != null:
			car._update_clutch_input()
			clutch_input = car.clutch_amount
		pm.advance(dt, throttle, clutch_input, 1.0, carrier_omega, auto_clutch)
		if car != null and phase_before == "synchronizing" and not pm.upshift_throttle_cut_active:
			check(false, "Throttle cut interrupted during synchronization")
			break
		if (phase_before == "opening" or phase_before == "synchronizing") and pm.upshift_throttle_cut_active:
			cut_seen_open_sync = true
		if phase_before == "closing":
			closing_elapsed += dt
			if pm.upshift_throttle_cut_active:
				cut_seen_closing = true
		if pm.shift_phase == "idle":
			engagement_at_idle = pm.clutch_engagement
		pm.solve_rotation(dt, spins, inertias, tire_torques, brakes)
		# Keep carrier speed approximately constant to isolate clutch engagement dynamics.
		for i in 4:
			spins[i] = carrier_omega
		peak_neg_clutch_torque = minf(peak_neg_clutch_torque, pm.clutch_torque_nm)
		peak_rpm = maxf(peak_rpm, pm.engine_rpm)
		elapsed += dt
	return {
		"elapsed": elapsed,
		"closing_elapsed": closing_elapsed,
		"peak_neg_clutch_torque": peak_neg_clutch_torque,
		"peak_rpm": peak_rpm,
		"cut_seen_open_sync": cut_seen_open_sync,
		"cut_seen_closing": cut_seen_closing,
		"engagement_at_idle": engagement_at_idle,
	}


func test_downshift_vs_upshift_and_bite_full_completion() -> void:
	var pm_down := _make_escort_powertrain()
	pm_down.current_gear = 3
	pm_down.clutch_engagement = 1.0
	var ratio3 := pm_down.gear_ratio() * pm_down.final_drive_ratio
	var carrier_down := (3800.0 * TAU / 60.0) / ratio3
	pm_down.engine_rpm = 3800.0
	pm_down.input_shaft_omega_rad_s = 3800.0 * TAU / 60.0
	pm_down.output_shaft_omega_rad_s = carrier_down
	check(pm_down.request_shift(-1), "downshift 3->2 accepted")
	var down_res := _step_shift(pm_down, carrier_down, 0.0, true)

	var pm_up := _make_escort_powertrain()
	pm_up.current_gear = 2
	pm_up.clutch_engagement = 1.0
	var ratio2 := pm_up.gear_ratio() * pm_up.final_drive_ratio
	var carrier_up := (6200.0 * TAU / 60.0) / ratio2
	pm_up.engine_rpm = 6200.0
	pm_up.input_shaft_omega_rad_s = 6200.0 * TAU / 60.0
	pm_up.output_shaft_omega_rad_s = carrier_up
	check(pm_up.request_shift(1), "upshift 2->3 accepted")
	var up_res := _step_shift(pm_up, carrier_up, 0.0, true)

	check(pm_down.current_gear == 2 and pm_down.shift_phase == "idle", "downshift finished cleanly")
	check(pm_up.current_gear == 3 and pm_up.shift_phase == "idle", "upshift finished cleanly")
	check(
		float(down_res["closing_elapsed"]) > float(up_res["closing_elapsed"]) * 1.4,
		"downshift closing (%.3fs) is significantly more progressive than upshift closing (%.3fs)"
		% [float(down_res["closing_elapsed"]), float(up_res["closing_elapsed"])],
	)
	check(
		float(down_res["engagement_at_idle"]) >= pm_down.clutch_bite_full - 0.002
		and float(down_res["engagement_at_idle"]) < 0.90,
		"shift returns to idle at bite_full (%.3f) without dead-zone lockup" % float(down_res["engagement_at_idle"]),
	)
	# Immediately requesting a second downshift (2->1) must be accepted right at bite_full.
	check(pm_down.request_shift(-1), "double downshift 2->1 accepted immediately after bite_full")

	# On a fresh shift that stays idle, clutch_engagement finishes ramping to 1.0 quickly.
	for _i in 20:
		pm_up.advance(0.002, 0.0, 1.0, 1.0, carrier_up, true)
	check(pm_up.clutch_engagement >= 0.999, "clutch finishes post-lockup travel to 1.0")


func test_high_slip_downshift_scales_beyond_old_cap() -> void:
	var pm_mod := _make_escort_powertrain()
	pm_mod.current_gear = 3
	pm_mod.clutch_engagement = 1.0
	var r3 := pm_mod.gear_ratio() * pm_mod.final_drive_ratio
	# Moderate mismatch (~1400 RPM jump into 2nd).
	var carrier_mod := (3200.0 * TAU / 60.0) / r3
	pm_mod.engine_rpm = 3200.0
	pm_mod.input_shaft_omega_rad_s = 3200.0 * TAU / 60.0
	pm_mod.output_shaft_omega_rad_s = carrier_mod
	pm_mod.request_shift(-1)
	var res_mod := _step_shift(pm_mod, carrier_mod, 0.0, true)

	var pm_high := _make_escort_powertrain()
	pm_high.current_gear = 3
	pm_high.clutch_engagement = 1.0
	# Large mismatch (~2600 RPM jump into 2nd).
	var carrier_high := (4800.0 * TAU / 60.0) / r3
	pm_high.engine_rpm = 4800.0
	pm_high.input_shaft_omega_rad_s = 4800.0 * TAU / 60.0
	pm_high.output_shaft_omega_rad_s = carrier_high
	pm_high.request_shift(-1)
	var res_high := _step_shift(pm_high, carrier_high, 0.0, true)

	check(
		float(res_high["closing_elapsed"]) > float(res_mod["closing_elapsed"]) + 0.04,
		"high-slip downshift (%.3fs) stretches closing beyond moderate-slip (%.3fs)"
		% [float(res_high["closing_elapsed"]), float(res_mod["closing_elapsed"])],
	)


func test_upshift_throttle_cut() -> void:
	# With auto_clutch = true, flat-out upshift cuts throttle and avoids slamming into rev limiter.
	var pm_cut := _make_escort_powertrain()
	pm_cut.current_gear = 2
	pm_cut.clutch_engagement = 1.0
	var r2 := pm_cut.gear_ratio() * pm_cut.final_drive_ratio
	var carrier := (6600.0 * TAU / 60.0) / r2
	pm_cut.engine_rpm = 6600.0
	pm_cut.input_shaft_omega_rad_s = 6600.0 * TAU / 60.0
	pm_cut.output_shaft_omega_rad_s = carrier
	pm_cut.request_shift(1)
	var res_cut := _step_shift(pm_cut, carrier, 1.0, true)

	# With auto_clutch = false, throttle is NOT cut.
	var pm_nocut := _make_escort_powertrain()
	pm_nocut.current_gear = 2
	pm_nocut.clutch_engagement = 1.0
	pm_nocut.engine_rpm = 6600.0
	pm_nocut.input_shaft_omega_rad_s = 6600.0 * TAU / 60.0
	pm_nocut.output_shaft_omega_rad_s = carrier
	pm_nocut.request_shift(1)
	var res_nocut := _step_shift(pm_nocut, carrier, 1.0, false)

	check(bool(res_cut["cut_seen_open_sync"]), "auto-clutch upshift cuts throttle during opening/synchronizing")
	check(bool(res_cut["cut_seen_closing"]), "auto-clutch upshift blends throttle during closing")
	check(not bool(res_nocut["cut_seen_open_sync"]) and not bool(res_nocut["cut_seen_closing"]), "manual clutch disables auto upshift throttle cut")
	check(
		float(res_cut["peak_rpm"]) < float(res_nocut["peak_rpm"]) - 200.0,
		"upshift throttle cut prevents rev-flare (cut peak=%.0f rpm vs no-cut=%.0f rpm)"
		% [float(res_cut["peak_rpm"]), float(res_nocut["peak_rpm"])],
	)


func test_config_validation() -> void:
	var domains := _load_escort_domains().duplicate(true)
	domains["powertrain"]["powertrain"]["clutch"]["downshift_friction_zone_scale"] = 9.0
	var pm := PowertrainModel.new()
	var res := pm.configure(domains)
	check(not bool(res.get("ok", false)), "rejects invalid downshift_friction_zone_scale")

	domains = _load_escort_domains().duplicate(true)
	domains["powertrain"]["powertrain"]["clutch"]["slip_time_max_ratio"] = 0.1
	res = pm.configure(domains)
	check(not bool(res.get("ok", false)), "rejects invalid slip_time_max_ratio")


func test_escort_fifth_gear() -> void:
	var pm := _make_escort_powertrain()
	check(pm.maximum_forward_gear == 5, "Escort has five forward gears")
	pm.current_gear = 4
	pm.engine_rpm = 6800.0
	pm.clutch_engagement = 1.0
	pm.input_shaft_omega_rad_s = pm.engine_rpm * TAU / 60.0
	var carrier := pm.input_shaft_omega_rad_s / (pm.gear_ratio() * pm.final_drive_ratio)
	pm.output_shaft_omega_rad_s = carrier
	check(pm.request_shift(1), "Escort 4->5 accepted")
	_step_shift(pm, carrier, 0.0, true)
	check(pm.current_gear == 5 and pm.shift_phase == "idle" and is_equal_approx(pm.gear_ratio(), 0.84), "Escort fifth engaged")
	check(not pm.request_shift(1), "Escort rejects sixth")
	check(pm.request_shift(-1), "Escort 5->4 accepted")
	_step_shift(pm, carrier, 0.0, true)
	check(pm.current_gear == 4 and pm.shift_phase == "idle" and is_equal_approx(pm.gear_ratio(), 1.0), "Escort direct fourth restored")


func test_roster_upshifts() -> void:
	var registry: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/vehicles/registry.json"))
	for key in registry.vehicles:
		var path := "res://data/vehicles/%s/vehicle.json" % registry.vehicles[key].Profile
		var profile := VehicleProfileLoader.load_profile(path)
		var car := RallyEscortVehicle.new()
		var pm := car.simulation.powertrain_model
		if not profile.ok or not pm.configure(profile.domains).ok:
			check(false, "Load " + path)
			car.free()
			continue
		car.simulation.domains = profile.domains
		var auto_clutch := bool(profile.domains.driving_assistance.aids.auto_clutch_default_enabled)
		check(auto_clutch and not pm.downshift_rev_matching_enabled, "%s assists" % key)
		pm.current_gear = 1
		pm.reset_shift()
		var start := pm.maximum_rpm * 0.7
		pm.engine_rpm = start
		pm.clutch_engagement = 1.0
		pm.input_shaft_omega_rad_s = start * TAU / 60.0
		var carrier := pm.input_shaft_omega_rad_s / (pm.gear_ratio() * pm.final_drive_ratio)
		pm.request_shift(1)
		var result := _step_shift(pm, carrier, 1.0, auto_clutch, 1.0, 0.002, 2.0, car)
		check(pm.current_gear == 2 and pm.shift_phase == "idle" and result.peak_rpm <= start + 1.0,
			"%s 1->2 peak rise %.1f rpm" % [key, result.peak_rpm - start])
		car.free()


func _initialize() -> void:
	call_deferred("run_tests")


func run_tests() -> void:
	print("STARTING AUTO-CLUTCH PROGRESSION CONTRACT...")
	test_downshift_vs_upshift_and_bite_full_completion()
	test_high_slip_downshift_scales_beyond_old_cap()
	test_upshift_throttle_cut()
	test_roster_upshifts()
	test_escort_fifth_gear()
	test_config_validation()
	if failures == 0:
		print("ALL AUTO-CLUTCH PROGRESSION CONTRACT TESTS PASSED!")
		quit(0)
	else:
		push_error("AUTO-CLUTCH PROGRESSION CONTRACT FAILED (%d failures)" % failures)
		quit(1)
