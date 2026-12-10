extends SceneTree

const PROFILE_PATH := "res://data/input/input_profile.json"
const HapticsScript := preload("res://scripts/input/longitudinal_trigger_haptics.gd")


class MockNativeHaptics extends RefCounted:
	var capable := true
	var last_lt := 0.0
	var last_rt := 0.0
	var stop_calls := 0
	var set_calls := 0

	func refresh_devices() -> bool:
		return capable

	func has_impulse_triggers() -> bool:
		return capable

	func set_trigger_vibration(lt: float, rt: float) -> bool:
		if not capable:
			return false
		last_lt = lt
		last_rt = rt
		set_calls += 1
		return true

	func stop() -> void:
		last_lt = 0.0
		last_rt = 0.0
		stop_calls += 1


var failures := 0


func _initialize() -> void:
	call_deferred("_run")


func _check(condition: bool, label: String) -> void:
	if not condition:
		failures += 1
		push_error("FAIL: " + label)


func _run() -> void:
	var profile := InputProfile.load_from_path(PROFILE_PATH)
	_check(profile.is_valid(), "Default input profile with longitudinal_trigger_haptics is valid")
	_check(not profile.longitudinal_trigger_haptics.is_empty(), "Default profile loads longitudinal_trigger_haptics")

	# Backward compatibility when block is omitted
	var doc: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(PROFILE_PATH))
	var legacy_doc: Dictionary = doc.duplicate(true)
	legacy_doc.vibration.erase("longitudinal_trigger_haptics")
	var legacy := InputProfile.new()
	legacy.parse_json_text(JSON.stringify(legacy_doc))
	_check(legacy.is_valid() and legacy.longitudinal_trigger_haptics.is_empty(), "Legacy profile without trigger haptics stays valid")

	# Validation rejects invalid hardware_mode and invalid thresholds
	var bad_mode_doc: Dictionary = doc.duplicate(true)
	bad_mode_doc.vibration.longitudinal_trigger_haptics.hardware_mode = "invalid_mode"
	var bad_mode := InputProfile.new()
	bad_mode.parse_json_text(JSON.stringify(bad_mode_doc))
	_check(not bad_mode.is_valid(), "Invalid hardware_mode is rejected")

	var bad_rel_doc: Dictionary = doc.duplicate(true)
	bad_rel_doc.vibration.longitudinal_trigger_haptics.release_slip_ratio_fraction = 0.90
	var bad_rel := InputProfile.new()
	bad_rel.parse_json_text(JSON.stringify(bad_rel_doc))
	_check(not bad_rel.is_valid(), "Release threshold above engage threshold is rejected")

	var cfg: Dictionary = profile.longitudinal_trigger_haptics.duplicate(true)
	var contacts := PackedFloat64Array([1.0, 1.0, 1.0, 1.0])
	var dt := 1.0 / 120.0

	# 1. Auto mode selects native Impulse Triggers when capable
	var haptics := HapticsScript.new()
	var native := MockNativeHaptics.new()
	native.capable = true
	haptics.set_native_backend(native)
	_check(haptics.resolve_active_mode(cfg) == HapticsScript.MODE_IMPULSE_TRIGGERS, "Auto mode selects impulse_triggers when supported")

	# 2. Pure zero longitudinal slip -> strictly zero output
	var zero_slips := PackedFloat64Array([0.0, 0.0, 0.0, 0.0])
	var r0 := haptics.evaluate(dt, cfg, zero_slips, contacts, 0.0, 60.0, 1.0, 1.0)
	_check(r0.lt_intensity == 0.0 and r0.rt_intensity == 0.0, "Zero longitudinal slip produces zero intensity")
	_check(r0.lt_output == 0.0 and r0.rt_output == 0.0 and r0.weak_motor == 0.0 and r0.strong_motor == 0.0, "Zero longitudinal slip produces zero motor output")

	# 3. LT braking 3-phase curve in Impulse Triggers mode
	var engage_f := float(cfg.engage_slip_ratio_fraction)
	var release_f := float(cfg.release_slip_ratio_fraction)
	var residual_f := float(cfg.residual_slip_ratio_fraction)
	var pre_peak_f := float(cfg.pre_peak_intensity_fraction)
	var imp_lt_max := float(cfg.impulse_triggers.lt_brake.max_magnitude)
	var fb_lt_max := float(cfg.dual_motor_fallback.lt_brake.max_magnitude)
	var fb_rt_max := float(cfg.dual_motor_fallback.rt_throttle.max_magnitude)

	var safe_brake := PackedFloat64Array([-(release_f - 0.10), -(release_f - 0.10), -0.30, -0.30])
	var r_safe := haptics.evaluate(dt, cfg, safe_brake, contacts, 0.0, 70.0, 0.8, 0.0)
	_check(r_safe.lt_intensity == 0.0 and r_safe.lt_output == 0.0, "Braking below engage threshold stays silent")

	var mid_pre := lerpf(engage_f, 1.0, 0.45)
	var approach_brake := PackedFloat64Array([-mid_pre, -(mid_pre - 0.05), -0.40, -0.40])
	var r_app := haptics.evaluate(dt, cfg, approach_brake, contacts, 0.0, 70.0, 0.8, 0.0)
	_check(r_app.lt_intensity > 0.0 and r_app.lt_intensity < pre_peak_f, "Approaching braking peak yields light pre-peak intensity")
	_check(r_app.lt_output > 0.0 and r_app.rt_output == 0.0, "LT braking isolates impulse to LT trigger only")
	_check(r_app.weak_motor == 0.0 and r_app.strong_motor == 0.0, "Impulse trigger mode keeps grip motors silent")

	# Hysteresis holds between release and engage, releases below release
	var mid_hyst := (release_f + engage_f) * 0.5
	var hold_brake := PackedFloat64Array([-mid_hyst, -mid_hyst, -0.30, -0.30])
	var r_hold := haptics.evaluate(dt, cfg, hold_brake, contacts, 0.0, 70.0, 0.8, 0.0)
	_check(r_hold.lt_intensity > 0.0, "LT hysteresis holds above release threshold")
	var rel_brake := PackedFloat64Array([-(release_f - 0.05), -(release_f - 0.05), -0.30, -0.30])
	var r_rel := haptics.evaluate(dt, cfg, rel_brake, contacts, 0.0, 70.0, 0.8, 0.0)
	_check(r_rel.lt_intensity == 0.0 and r_rel.lt_output == 0.0, "LT disengages cleanly below release threshold")

	# Residual grip phase (>= residual_f) reaches max intensity = 1.0
	var residual_brake := PackedFloat64Array([-(residual_f + 0.10), -(residual_f + 0.05), -1.20, -1.20])
	var r_res := haptics.evaluate(dt, cfg, residual_brake, contacts, 0.0, 70.0, 0.9, 0.0)
	_check(is_equal_approx(r_res.lt_intensity, 1.0), "Residual braking grip reaches maximum intensity 1.0")
	_check(is_equal_approx(r_res.lt_output, imp_lt_max), "Residual braking pulse reaches configured max_magnitude in impulse trigger mode")

	# Hardware dispatch sends LT to native backend
	haptics.apply_to_hardware(r_res, 0, dt)
	_check(is_equal_approx(native.last_lt, imp_lt_max) and native.last_rt == 0.0, "Native backend receives isolated LT vibration")

	# Trigger gating: releasing LT silences LT even with wheel lock (e.g. handbrake)
	var r_handbrake := haptics.evaluate(dt, cfg, residual_brake, contacts, 0.0, 70.0, 0.0, 0.0)
	_check(r_handbrake.lt_intensity == 0.0 and r_handbrake.lt_output == 0.0, "Handbrake lockup without LT pressed produces zero LT vibration")

	# Low speed gating for LT (< 6 km/h)
	var r_slow_lt := haptics.evaluate(dt, cfg, residual_brake, contacts, 0.0, 3.0, 1.0, 0.0)
	_check(r_slow_lt.lt_intensity == 0.0, "LT stays silent below lt_min_speed_kmh")

	# 4. RT acceleration: driven-wheel filtering + standstill launch
	haptics.stop()
	var front_spin := PackedFloat64Array([residual_f + 0.15, residual_f + 0.15, 0.0, 0.0])
	var rear_spin := PackedFloat64Array([0.0, 0.0, residual_f + 0.15, residual_f + 0.15])
	# RWD (front_torque_split = 0.0): ignores front spin, responds to rear spin even at 0 km/h
	var r_rwd_ign := haptics.evaluate(dt, cfg, front_spin, contacts, 0.0, 0.0, 0.0, 1.0)
	_check(r_rwd_ign.rt_intensity == 0.0, "RWD ignores undriven front wheel slip")
	var r_rwd_hit := haptics.evaluate(dt, cfg, rear_spin, contacts, 0.0, 0.0, 0.0, 1.0)
	_check(is_equal_approx(r_rwd_hit.rt_intensity, 1.0) and r_rwd_hit.rt_output > 0.0 and r_rwd_hit.lt_output == 0.0, "RWD triggers isolated RT at launch wheelspin")

	# FWD (front_torque_split = 1.0): ignores rear spin, responds to front spin
	haptics.stop()
	var r_fwd_ign := haptics.evaluate(dt, cfg, rear_spin, contacts, 1.0, 40.0, 0.0, 1.0)
	_check(r_fwd_ign.rt_intensity == 0.0, "FWD ignores undriven rear wheel slip")
	var r_fwd_hit := haptics.evaluate(dt, cfg, front_spin, contacts, 1.0, 40.0, 0.0, 1.0)
	_check(is_equal_approx(r_fwd_hit.rt_intensity, 1.0), "FWD triggers RT on front wheelspin")

	# Airborne wheels are ignored
	haptics.stop()
	var air_contacts := PackedFloat64Array([0.0, 0.0, 0.0, 0.0])
	var r_air := haptics.evaluate(dt, cfg, rear_spin, air_contacts, 0.0, 60.0, 0.0, 1.0)
	_check(r_air.rt_intensity == 0.0, "Airborne spinning wheels produce zero RT vibration")

	# 5. Automatic fallback to L/R motor separation when controller lacks Impulse Triggers (e.g. Xbox 360)
	native.capable = false
	haptics.stop()
	_check(haptics.resolve_active_mode(cfg) == HapticsScript.MODE_DUAL_MOTOR_FALLBACK, "Auto mode falls back to dual_motor_fallback on non-impulse controller")
	var r_fb_lt := haptics.evaluate(dt, cfg, residual_brake, contacts, 0.0, 70.0, 1.0, 0.0)
	_check(is_equal_approx(r_fb_lt.strong_motor, fb_lt_max) and r_fb_lt.weak_motor == 0.0, "Fallback LT maps to left strong_motor only")
	haptics.stop()
	var r_fb_rt := haptics.evaluate(dt, cfg, rear_spin, contacts, 0.0, 40.0, 0.0, 1.0)
	_check(is_equal_approx(r_fb_rt.weak_motor, fb_rt_max) and r_fb_rt.strong_motor == 0.0, "Fallback RT maps to right weak_motor only")

	# 6. Discrete micro-pulses (both ON and OFF samples over 0.25s) at 60 Hz and 120 Hz
	for hz in [60, 120]:
		var step_dt := 1.0 / float(hz)
		haptics.stop()
		var saw_on := false
		var saw_off := false
		for _tick in roundi(0.25 * hz):
			var r_p := haptics.evaluate(step_dt, cfg, approach_brake, contacts, 0.0, 70.0, 1.0, 0.0)
			if r_p.strong_motor > 0.0:
				saw_on = true
			else:
				saw_off = true
		_check(saw_on and saw_off, "Micro-pulse train alternates ON/OFF cleanly at %d Hz" % hz)

	# 7. Stop clears native backend cleanly
	native.capable = true
	haptics.stop()
	_check(native.last_lt == 0.0 and native.last_rt == 0.0 and native.stop_calls > 0, "stop() zeroes native trigger motors")

	if failures > 0:
		print("LONGITUDINAL_TRIGGER_HAPTICS_CONTRACT: FAILED (%d failures)" % failures)
		quit(1)
	else:
		print("LONGITUDINAL_TRIGGER_HAPTICS_CONTRACT: PASS")
		quit(0)
