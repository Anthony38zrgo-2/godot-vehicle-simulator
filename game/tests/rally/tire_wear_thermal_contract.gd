extends SceneTree

const WEAR_LEVELS := [0.0, 0.25, 0.50, 0.75, 0.90, 1.0]

var domains: Dictionary
var failures := 0


func check(ok: bool, description: String) -> void:
	if not ok:
		push_error("FAIL: " + description)
		failures += 1


func _make_model(compound: String, wear: float, tread_c: float, carcass_c: float, gas_c: float) -> VehicleThermalModel:
	var tm := VehicleThermalModel.new()
	tm.configure(domains)
	tm.set_compound(compound)
	tm.ambient_temperature_c = 18.0
	tm.ambient_pressure_kpa = 101.325
	var state: Dictionary = tm.tire_states[0]
	state.wear_fraction = wear
	state.tread_zones_c = [tread_c, tread_c, tread_c]
	state.tread_c = tread_c
	state.surface_c = tread_c
	state.carcass_c = carcass_c
	state.gas_c = gas_c
	tm.recalculate_tire_pressure(0)
	return tm


func _snapshot_summary(tm: VehicleThermalModel, extra: String = "") -> String:
	var s := tm.get_tire_thermal_state_snapshot(0)
	return "zones=[%.2f, %.2f, %.2f] tread=%.2f carcass=%.2f gas=%.2f P=%.2fbar grip=%.3f%s" % [
		float(s.tread_inner_c),
		float(s.tread_center_c),
		float(s.tread_outer_c),
		float(s.tread_c),
		float(s.carcass_c),
		float(s.gas_c),
		float(s.pressure_bar_gauge),
		float(s.grip_factor),
		extra,
	]


func _test_neutral_and_zero_wear_parity() -> void:
	# 1) Unconfigured compound (keys stripped) must be completely invariant to wear_fraction thermally.
	var a0 := _make_model("asphalt_dry", 0.0, 65.0, 60.0, 58.0)
	var a1 := _make_model("asphalt_dry", 1.0, 65.0, 60.0, 58.0)
	for key: String in ["wear_tread_capacity_loss", "wear_block_bending_loss", "wear_tread_carcass_conductance_gain"]:
		a0.wheel_compounds[0].erase(key)
		a1.wheel_compounds[0].erase(key)
	for _step in 600:
		a0.advance_tire(0, 1200.0, 0.0, 25.0, 1.0 / 60.0, 0.02, 0.0, 1.5, "Road", 2600.0, 2800.0, 90.0, 25.0, 0.28, 0.0, 0.0, 25.0, 18.0, false)
		a1.advance_tire(0, 1200.0, 0.0, 25.0, 1.0 / 60.0, 0.02, 0.0, 1.5, "Road", 2600.0, 2800.0, 90.0, 25.0, 0.28, 0.0, 0.0, 25.0, 18.0, false)
		a0.tire_states[0].wear_fraction = 0.0
		a1.tire_states[0].wear_fraction = 1.0
	check(is_equal_approx(float(a0.tire_states[0].tread_c), float(a1.tire_states[0].tread_c)), "Unconfigured compound tread_c invariant to wear")
	check(is_equal_approx(float(a0.tire_states[0].carcass_c), float(a1.tire_states[0].carcass_c)), "Unconfigured compound carcass_c invariant to wear")
	check(is_equal_approx(float(a0.tire_states[0].gas_c), float(a1.tire_states[0].gas_c)), "Unconfigured compound gas_c invariant to wear")

	# 2) Every catalog compound must declare wear-thermal keys, preserve w=0 parity, and cool faster at w=1.0.
	var catalog := RallyTireCompound.load_catalog()
	var definitions: Dictionary = catalog.get("compounds", {})
	check(definitions.size() >= 8, "Expected all catalog compounds loaded")
	for cid: String in definitions:
		var def: Dictionary = definitions[cid]
		var kc := float(def.get("wear_tread_capacity_loss", 0.0))
		var kp := float(def.get("wear_block_bending_loss", 0.0))
		var kg := float(def.get("wear_tread_carcass_conductance_gain", 0.0))
		check(kc > 0.0 and kc <= 0.85, "%s declares valid wear_tread_capacity_loss (%.2f)" % [cid, kc])
		check(kp > 0.0 and kp <= 1.0, "%s declares valid wear_block_bending_loss (%.2f)" % [cid, kp])
		check(kg > 0.0 and kg <= 2.0, "%s declares valid wear_tread_carcass_conductance_gain (%.2f)" % [cid, kg])

		var m0 := _make_model(cid, 0.0, 85.0, 60.0, 58.0)
		var m1 := _make_model(cid, 1.0, 85.0, 60.0, 58.0)
		for _step in 600:
			m0.advance_tire(0, 0.0, 0.0, 26.0, 1.0 / 60.0, 0.0, 0.0, 0.0, "Gravel", 2500.0, 0.0, 92.0, 26.0, 0.28, 0.0, 0.0, 20.0, 18.0, false)
			m1.advance_tire(0, 0.0, 0.0, 26.0, 1.0 / 60.0, 0.0, 0.0, 0.0, "Gravel", 2500.0, 0.0, 92.0, 26.0, 0.28, 0.0, 0.0, 20.0, 18.0, false)
		check(float(m1.tire_states[0].tread_c) < float(m0.tire_states[0].tread_c), "%s worn tread cools faster (%.2f < %.2f)" % [cid, float(m1.tire_states[0].tread_c), float(m0.tire_states[0].tread_c)])

	# 3) gravel_normal with w=0.0 must match gravel_normal with zeroed wear-thermal coefficients.
	var g0 := _make_model("gravel_normal", 0.0, 55.0, 50.0, 48.0)
	var g_disabled := _make_model("gravel_normal", 0.0, 55.0, 50.0, 48.0)
	g_disabled.wheel_compounds[0]["wear_tread_capacity_loss"] = 0.0
	g_disabled.wheel_compounds[0]["wear_block_bending_loss"] = 0.0
	g_disabled.wheel_compounds[0]["wear_tread_carcass_conductance_gain"] = 0.0
	for _step in 600:
		g0.advance_tire(0, 1500.0, 0.0, 22.0, 1.0 / 60.0, 0.0, 0.0, 2.0, "Gravel", 2500.0, 2600.0, 78.0, 22.0, 0.28, 0.0, 0.0, 22.0, 18.0, false)
		g_disabled.advance_tire(0, 1500.0, 0.0, 22.0, 1.0 / 60.0, 0.0, 0.0, 2.0, "Gravel", 2500.0, 2600.0, 78.0, 22.0, 0.28, 0.0, 0.0, 22.0, 18.0, false)
		g0.tire_states[0].wear_fraction = 0.0
		g_disabled.tire_states[0].wear_fraction = 0.0
	check(is_equal_approx(float(g0.tire_states[0].tread_c), float(g_disabled.tire_states[0].tread_c)), "gravel_normal w=0 tread_c matches disabled baseline")
	check(is_equal_approx(float(g0.tire_states[0].carcass_c), float(g_disabled.tire_states[0].carcass_c)), "gravel_normal w=0 carcass_c matches disabled baseline")
	check(is_equal_approx(float(g0.tire_states[0].gas_c), float(g_disabled.tire_states[0].gas_c)), "gravel_normal w=0 gas_c matches disabled baseline")


func _test_internal_energy_conservation() -> void:
	for wear: float in [0.0, 0.5, 1.0]:
		var tm := _make_model("gravel_normal", wear, 90.0, 40.0, 40.0)
		# Isolate wheel completely so only tread <-> carcass exchange occurs.
		var cfg: Dictionary = tm._resolved_wheel_configs[0]
		cfg["tread_to_air_w_k"] = 0.0
		cfg["convection_velocity_gain_w_k"] = 0.0
		cfg["carcass_to_air_w_k"] = 0.0
		cfg["carcass_to_gas_w_k"] = 0.0
		cfg["road_conductance_w_k"] = 0.0
		cfg["tread_solar_absorption"] = 0.0
		cfg["rolling_hysteresis_coef"] = 0.0
		tm.wheel_compounds[0]["gravel_conductance_w_k"] = 0.0

		var c_tread_eff := 4500.0 * (1.0 - 0.45 * wear)
		var c_carcass := 18000.0
		var e0 := c_tread_eff * 90.0 + c_carcass * 40.0
		var dt := 1.0 / 60.0
		for _step in 1800:
			tm.advance_tire(0, 0.0, 0.0, 0.0, dt, 0.0, 0.0, 0.0, "Gravel", 0.0, 0.0, 0.0, 0.0, 0.28, 0.0, 0.0, 20.0, 20.0, false)
		var state: Dictionary = tm.tire_states[0]
		var e1 := c_tread_eff * float(state.tread_c) + c_carcass * float(state.carcass_c)
		var rel_err := absf(e1 - e0) / maxf(absf(e0), 1.0)
		check(rel_err < 1.0e-5, "Internal energy conserved at w=%.2f (rel_err=%.8f)" % [wear, rel_err])
		check(float(state.tread_c) < 90.0 and float(state.carcass_c) > 40.0, "Heat flowed from hot tread to cooler carcass at w=%.2f" % wear)


func _test_wear_scenarios() -> void:
	# Scenario A: Straight without slip (cooling from hot tread above ambient and carcass).
	print("--- Scenario A: Straight cooling (tread=85C, carcass=60C, env=18C) ---")
	var straight_after_10s: Array[float] = []
	for wear: float in WEAR_LEVELS:
		var tm := _make_model("gravel_normal", wear, 85.0, 60.0, 58.0)
		var return_s := -1.0
		for step in 1800:
			tm.advance_tire(0, 0.0, 0.0, 28.0, 1.0 / 60.0, 0.0, 0.0, 0.0, "Gravel", 2500.0, 0.0, 100.0, 28.0, 0.28, 0.0, 0.0, 20.0, 18.0, false)
			if step == 599:
				straight_after_10s.append(float(tm.tire_states[0].tread_c))
			if return_s < 0.0 and float(tm.tire_states[0].tread_c) <= 70.0:
				return_s = float(step + 1) / 60.0
		print("  w=%3.0f%%: %s" % [wear * 100.0, _snapshot_summary(tm, " t_opt=%.2fs" % return_s)])
	for i in range(1, straight_after_10s.size()):
		check(straight_after_10s[i] < straight_after_10s[i - 1], "Initial cooling accelerates with wear (idx %d: %.3f < %.3f)" % [i, straight_after_10s[i], straight_after_10s[i - 1]])

	# Scenario B: Linked corners (sustained lateral force -> block bending decreases with wear).
	print("--- Scenario B: Linked corners (block bending) ---")
	var corner_treads: Array[float] = []
	var corner_carcass: Array[float] = []
	for wear: float in WEAR_LEVELS:
		var tm := _make_model("gravel_normal", wear, 45.0, 45.0, 45.0)
		for _step in 2400:
			tm.advance_tire(0, 600.0, 0.0, 24.0, 1.0 / 60.0, 0.02, 0.0, 0.5, "Gravel", 2800.0, 3400.0, 86.0, 24.0, 0.28, 0.0, 0.0, 20.0, 18.0, false)
			tm.tire_states[0].wear_fraction = wear
		corner_treads.append(float(tm.tire_states[0].tread_c))
		corner_carcass.append(float(tm.tire_states[0].carcass_c))
		print("  w=%3.0f%%: %s" % [wear * 100.0, _snapshot_summary(tm)])
	check(corner_treads[corner_treads.size() - 1] < corner_treads[0], "Worn tire runs cooler in steady block-bending corners")
	check(corner_carcass[corner_carcass.size() - 1] < corner_carcass[0], "Worn carcass gets less block-bending heat in steady corners")

	# Scenario C: Slide burst followed by cooling (faster spike up AND faster drop down).
	print("--- Scenario C: Slide burst (5s) + cooling (15s) ---")
	var peak_treads: Array[float] = []
	var drop_rates: Array[float] = []
	for wear: float in WEAR_LEVELS:
		var tm := _make_model("gravel_normal", wear, 50.0, 50.0, 50.0)
		for _step in 300:
			tm.advance_tire(0, 6000.0, 0.0, 20.0, 1.0 / 60.0, 0.0, 0.0, 6.0, "Gravel", 2500.0, 1500.0, 72.0, 20.0, 0.28, 0.0, 0.0, 20.0, 18.0, false)
			tm.tire_states[0].wear_fraction = wear
		var peak := float(tm.tire_states[0].tread_c)
		peak_treads.append(peak)
		var return_s := -1.0
		for step in 900:
			tm.advance_tire(0, 0.0, 0.0, 24.0, 1.0 / 60.0, 0.0, 0.0, 0.0, "Gravel", 2500.0, 0.0, 86.0, 24.0, 0.28, 0.0, 0.0, 20.0, 18.0, false)
			if return_s < 0.0 and float(tm.tire_states[0].tread_c) <= 70.0:
				return_s = float(step + 1) / 60.0
		var end_tread := float(tm.tire_states[0].tread_c)
		drop_rates.append(peak - end_tread)
		print("  w=%3.0f%%: peak=%.2f end=%.2f drop=%.2f %s" % [wear * 100.0, peak, end_tread, peak - end_tread, _snapshot_summary(tm, " t_opt=%.2fs" % return_s)])
	check(peak_treads[peak_treads.size() - 1] > peak_treads[0], "Lower tread heat capacity heats faster during slip burst")
	check(drop_rates[drop_rates.size() - 1] > drop_rates[0], "Worn tread loses more temperature during post-slide cooling")

	# Scenario D: Water splash pass.
	print("--- Scenario D: Water pass (3mm water, 8s) ---")
	var wet_end: Array[float] = []
	for wear: float in WEAR_LEVELS:
		var tm := _make_model("gravel_normal", wear, 75.0, 60.0, 58.0)
		for _step in 480:
			tm.advance_tire(0, 0.0, 0.0, 22.0, 1.0 / 60.0, 0.0, 0.0, 0.0, "Gravel", 2500.0, 0.0, 78.0, 22.0, 0.28, 3.0, 0.0, 15.0, 14.0, false)
		wet_end.append(float(tm.tire_states[0].tread_c))
		print("  w=%3.0f%%: %s" % [wear * 100.0, _snapshot_summary(tm)])
	for i in range(1, wet_end.size()):
		check(wet_end[i] < wet_end[i - 1], "Water cooling accelerates with wear (idx %d)" % i)


func _test_continuity_and_dt_stability() -> void:
	# Continuity: advancing wear naturally should not cause temperature jumps.
	var tm := _make_model("gravel_normal", 0.0, 60.0, 55.0, 52.0)
	var prev_tread := float(tm.tire_states[0].tread_c)
	var max_step_jump := 0.0
	for _step in 1200:
		tm.advance_tire(0, 3500.0, 0.0, 22.0, 1.0 / 60.0, 0.0, 0.0, 3.0, "Gravel", 2500.0, 2200.0, 78.0, 22.0, 0.28, 0.0, 0.0, 20.0, 18.0, false)
		var cur := float(tm.tire_states[0].tread_c)
		max_step_jump = maxf(max_step_jump, absf(cur - prev_tread))
		prev_tread = cur
	check(max_step_jump < 0.25, "No temperature jump while wear advances (max_step_jump=%.4f C)" % max_step_jump)

	# dt invariance: 1/120, 1/60, 1/50 over 10s heating + 10s cooling at w=0.90.
	var results: Array[float] = []
	for hz: int in [120, 60, 50]:
		var dt := 1.0 / float(hz)
		var m := _make_model("gravel_normal", 0.90, 50.0, 50.0, 50.0)
		for _step in (10 * hz):
			m.advance_tire(0, 4000.0, 0.0, 22.0, dt, 0.0, 0.0, 4.0, "Gravel", 2500.0, 2000.0, 78.0, 22.0, 0.28, 0.0, 0.0, 20.0, 18.0, false)
			m.tire_states[0].wear_fraction = 0.90
		for _step in (10 * hz):
			m.advance_tire(0, 0.0, 0.0, 24.0, dt, 0.0, 0.0, 0.0, "Gravel", 2500.0, 0.0, 86.0, 24.0, 0.28, 0.0, 0.0, 20.0, 18.0, false)
		results.append(float(m.tire_states[0].tread_c))
	check(absf(results[0] - results[1]) < 0.15 and absf(results[1] - results[2]) < 0.15, "dt consistency at 120/60/50Hz (%.3f, %.3f, %.3f)" % [results[0], results[1], results[2]])


func _init() -> void:
	var profile := VehicleProfileLoader.load_profile("res://data/vehicles/ford-escort-rs2000/vehicle.json")
	check(bool(profile.get("ok", false)), "Loaded Ford Escort profile")
	domains = profile.domains

	_test_neutral_and_zero_wear_parity()
	_test_internal_energy_conservation()
	_test_wear_scenarios()
	_test_continuity_and_dt_stability()

	print("TIRE_WEAR_THERMAL_CONTRACT failures=", failures)
	if failures == 0:
		print("TIRE_WEAR_THERMAL_CONTRACT PASS")
	quit(1 if failures > 0 else 0)
