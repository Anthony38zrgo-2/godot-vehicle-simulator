extends SceneTree

var profile: Dictionary
var cfg: Dictionary
var failures := 0


func check(ok: bool, description: String) -> void:
	if not ok:
		push_error("FAIL: " + description)
		failures += 1


func _fresh_vehicle(compound: String, wear: float) -> RallyEscortVehicle:
	var v := RallyEscortVehicle.new()
	v.simulation.domains = profile.domains
	v.simulation.thermal_model.configure(profile.domains)
	v.simulation.thermal_model.set_compound(compound)
	v.simulation.thermal_model.tire_states[0].wear_fraction = wear
	return v


func _hit_tread(v: RallyEscortVehicle, effective_puncture_speed: float, lateral_fraction: float = 0.0) -> float:
	var scale := lerpf(0.90, 1.10, lateral_fraction)
	var direct_speed := effective_puncture_speed / scale
	var contacts: Array[bool] = [true, false, false, false]
	var speeds: Array[float] = [direct_speed, 0.0, 0.0, 0.0]
	var lateral: Array[float] = [lateral_fraction, 0.0, 0.0, 0.0]
	v._apply_wheel_impacts(contacts, speeds, cfg, lateral)
	return float(v.simulation.thermal_model.tire_states[0].get("leak_per_second", 0.0))


func _test_tread_threshold_table() -> void:
	var cases := [
		{"wear": 0.00, "puncture": 7.50, "cut": 13.50},
		{"wear": 0.50, "puncture": 6.75, "cut": 12.825},
		{"wear": 0.90, "puncture": 6.15, "cut": 12.285},
		{"wear": 1.00, "puncture": 6.00, "cut": 12.15},
	]
	var slow := float(cfg.slow_leak_per_second)
	var fast := float(cfg.fast_leak_per_second)
	for c: Dictionary in cases:
		var w := float(c.wear)
		var p := float(c.puncture)
		var cut := float(c.cut)

		var v_below_p := _fresh_vehicle("gravel_normal", w)
		var leak_below_p := _hit_tread(v_below_p, p - 0.05, 0.0)
		check(is_zero_approx(leak_below_p), "w=%.2f below puncture (%.2f) stays intact (got %.4f)" % [w, p - 0.05, leak_below_p])
		v_below_p.free()

		var v_above_p := _fresh_vehicle("gravel_normal", w)
		var leak_above_p := _hit_tread(v_above_p, p + 0.05, 0.0)
		check(is_equal_approx(leak_above_p, slow), "w=%.2f above puncture (%.2f) opens slow leak (got %.4f)" % [w, p + 0.05, leak_above_p])
		v_above_p.free()

		var v_below_c := _fresh_vehicle("gravel_normal", w)
		var leak_below_c := _hit_tread(v_below_c, cut - 0.05, 0.0)
		check(is_equal_approx(leak_below_c, slow), "w=%.2f below cut (%.2f) stays slow leak (got %.4f)" % [w, cut - 0.05, leak_below_c])
		v_below_c.free()

		var v_above_c := _fresh_vehicle("gravel_normal", w)
		var leak_above_c := _hit_tread(v_above_c, cut + 0.05, 0.0)
		check(is_equal_approx(leak_above_c, fast), "w=%.2f above cut (%.2f) opens fast leak (got %.4f)" % [w, cut + 0.05, leak_above_c])
		v_above_c.free()

	# Reference scenario from plan: 6.5 m/s effective tread hit -> intact at 0%, slow leak at 90%.
	var v_new := _fresh_vehicle("gravel_normal", 0.0)
	check(is_zero_approx(_hit_tread(v_new, 6.5, 0.0)), "6.5 m/s tread hit leaves new tire intact")
	v_new.free()

	var v_worn := _fresh_vehicle("gravel_normal", 0.90)
	check(is_equal_approx(_hit_tread(v_worn, 6.5, 0.0), slow), "6.5 m/s tread hit opens slow leak at 90% wear")
	v_worn.free()


func _test_sidewall_attenuation() -> void:
	# Pure sidewall (lateral=1.0) at w=1.0 with 0.25 residual:
	# puncture threshold = 7.5 * (1 - 0.20 * 0.25) = 7.125 m/s (vs 6.00 on tread).
	# cut threshold = 13.5 * (1 - 0.10 * 0.25) = 13.1625 m/s (vs 12.15 on tread).
	var slow := float(cfg.slow_leak_per_second)
	var fast := float(cfg.fast_leak_per_second)

	var v_mid := _fresh_vehicle("gravel_normal", 1.0)
	check(is_zero_approx(_hit_tread(v_mid, 6.80, 1.0)), "Sidewall hit at 6.80 m/s stays intact at 100% wear (attenuated)")
	v_mid.free()

	var v_over := _fresh_vehicle("gravel_normal", 1.0)
	check(is_equal_approx(_hit_tread(v_over, 7.20, 1.0), slow), "Sidewall hit at 7.20 m/s opens slow leak at 100% wear (soft residual)")
	v_over.free()

	var v_cut_under := _fresh_vehicle("gravel_normal", 1.0)
	check(is_equal_approx(_hit_tread(v_cut_under, 12.80, 1.0), slow), "Sidewall hit at 12.80 m/s stays slow leak at 100% wear")
	v_cut_under.free()

	var v_cut_over := _fresh_vehicle("gravel_normal", 1.0)
	check(is_equal_approx(_hit_tread(v_cut_over, 13.25, 1.0), fast), "Sidewall hit at 13.25 m/s opens fast leak at 100% wear")
	v_cut_over.free()


func _test_neutral_compound_and_isolation() -> void:
	var slow := float(cfg.slow_leak_per_second)
	var fast := float(cfg.fast_leak_per_second)

	# 1) Unconfigured compound (keys stripped) ignores wear for puncture/cut thresholds.
	var v_neutral := _fresh_vehicle("asphalt_dry", 1.0)
	for key: String in ["wear_puncture_threshold_loss", "wear_cut_threshold_loss", "wear_sidewall_vulnerability_scale"]:
		v_neutral.simulation.thermal_model.wheel_compounds[0].erase(key)
	check(is_zero_approx(_hit_tread(v_neutral, 7.40, 0.0)), "Unconfigured compound at 100% wear keeps 7.5 m/s base threshold")
	v_neutral.free()

	# 1b) Every catalog compound declares valid wear puncture keys and drops threshold at w=1.0.
	var catalog := RallyTireCompound.load_catalog()
	var definitions: Dictionary = catalog.get("compounds", {})
	check(definitions.size() >= 8, "Expected all catalog compounds loaded")
	for cid: String in definitions:
		var def: Dictionary = definitions[cid]
		var p_loss := float(def.get("wear_puncture_threshold_loss", 0.0))
		var c_loss := float(def.get("wear_cut_threshold_loss", 0.0))
		var sw_scale := float(def.get("wear_sidewall_vulnerability_scale", -1.0))
		check(p_loss > 0.0 and p_loss <= 0.5, "%s declares valid wear_puncture_threshold_loss (%.2f)" % [cid, p_loss])
		check(c_loss > 0.0 and c_loss <= 0.5, "%s declares valid wear_cut_threshold_loss (%.2f)" % [cid, c_loss])
		check(sw_scale >= 0.0 and sw_scale <= 1.0, "%s declares valid wear_sidewall_vulnerability_scale (%.2f)" % [cid, sw_scale])
		var expected_p := float(cfg.puncture_speed_m_s) * (1.0 - p_loss)
		var expected_c := float(cfg.cut_speed_m_s) * (1.0 - c_loss)
		var v_under := _fresh_vehicle(cid, 1.0)
		check(is_zero_approx(_hit_tread(v_under, expected_p - 0.05, 0.0)), "%s w=1.0 below puncture (%.2f) stays intact" % [cid, expected_p - 0.05])
		v_under.free()
		var v_over := _fresh_vehicle(cid, 1.0)
		check(is_equal_approx(_hit_tread(v_over, expected_p + 0.05, 0.0), slow), "%s w=1.0 above puncture (%.2f) opens slow leak" % [cid, expected_p + 0.05])
		v_over.free()
		var v_cut := _fresh_vehicle(cid, 1.0)
		check(is_equal_approx(_hit_tread(v_cut, expected_c + 0.05, 0.0), fast), "%s w=1.0 above cut (%.2f) opens fast leak" % [cid, expected_c + 0.05])
		v_cut.free()

	# 2) Bumper-only hit (bumper > direct) never punctures even at 100% wear.
	var v_bumper := _fresh_vehicle("gravel_normal", 1.0)
	var contacts: Array[bool] = [true, false, false, false]
	var direct: Array[float] = [0.0, 0.0, 0.0, 0.0]
	var lateral: Array[float] = [0.0, 0.0, 0.0, 0.0]
	var bumper: Array[float] = [18.0, 0.0, 0.0, 0.0]
	v_bumper._apply_wheel_impacts(contacts, direct, cfg, lateral, bumper)
	check(is_zero_approx(float(v_bumper.simulation.thermal_model.tire_states[0].get("leak_per_second", 0.0))), "Bumper-only impact never punctures at 100% wear")
	v_bumper.free()

	# 3) A later smaller hit never downgrades an existing fast leak.
	var v_mono := _fresh_vehicle("gravel_normal", 0.90)
	check(is_equal_approx(_hit_tread(v_mono, 13.0, 0.0), fast), "Initial cut opens fast leak")
	# Reset peak tracker via 6 quiet frames, then hit with slow-leak speed.
	for _q in 6:
		v_mono._apply_wheel_impacts([false, false, false, false] as Array[bool], [0.0, 0.0, 0.0, 0.0] as Array[float], cfg)
	check(is_equal_approx(_hit_tread(v_mono, 6.5, 0.0), fast), "Subsequent slow-puncture hit never downgrades fast leak")
	v_mono.free()

	# 4) Rim, alignment and brake damage are completely unaffected by tire wear.
	var v0 := _fresh_vehicle("gravel_normal", 0.0)
	var v1 := _fresh_vehicle("gravel_normal", 1.0)
	_hit_tread(v0, 10.0, 0.0)
	_hit_tread(v1, 10.0, 0.0)
	check(is_equal_approx(float(v0.simulation.thermal_model.tire_states[0].rim_deformation), float(v1.simulation.thermal_model.tire_states[0].rim_deformation)), "Rim deformation unaffected by wear")
	check(is_equal_approx(v0.simulation.alignment_collision_damage[0], v1.simulation.alignment_collision_damage[0]), "Alignment damage unaffected by wear")
	check(is_equal_approx(v0.simulation.brake_collision_loss[0], v1.simulation.brake_collision_loss[0]), "Brake collision loss unaffected by wear")
	check(is_equal_approx(float(v0.simulation.thermal_model.tire_states[0].leak_per_second), slow) and is_equal_approx(float(v1.simulation.thermal_model.tire_states[0].leak_per_second), slow), "Both open slow leak at 10.0 m/s")
	v0.free()
	v1.free()

	# 5) Zero contact at 100% wear produces no spontaneous puncture.
	var v_no_hit := _fresh_vehicle("gravel_normal", 1.0)
	v_no_hit._apply_wheel_impacts([false, false, false, false] as Array[bool], [0.0, 0.0, 0.0, 0.0] as Array[float], cfg)
	check(is_zero_approx(float(v_no_hit.simulation.thermal_model.tire_states[0].get("leak_per_second", 0.0))), "100% wear without impact never punctures")
	v_no_hit.free()


func _init() -> void:
	profile = VehicleProfileLoader.load_profile("res://data/vehicles/ford-escort-rs2000/vehicle.json")
	check(bool(profile.get("ok", false)), "Loaded Ford Escort profile")
	cfg = profile.domains.damage.wheel_collision

	_test_tread_threshold_table()
	_test_sidewall_attenuation()
	_test_neutral_compound_and_isolation()

	print("TIRE_WEAR_IMPACT_CONTRACT failures=", failures)
	if failures == 0:
		print("TIRE_WEAR_IMPACT_CONTRACT PASS")
	quit(1 if failures > 0 else 0)
