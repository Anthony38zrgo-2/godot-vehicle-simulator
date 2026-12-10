class_name LongitudinalTriggerHaptics
extends RefCounted

const MODE_IMPULSE_TRIGGERS := "impulse_triggers"
const MODE_DUAL_MOTOR_FALLBACK := "dual_motor_fallback"
const CONTACT_MIN_BLEND := 0.15
const GODOT_PULSE_KEEPALIVE_S := 0.12

var _rust_haptics: RefCounted = null
var _rust_probed := false

var _lt_engaged := false
var _lt_phase := 0.0
var _lt_last_intensity := 0.0

var _rt_engaged := false
var _rt_phase := 0.0
var _rt_last_intensity := 0.0

var _active_mode := ""
var _last_pad := -1
var _last_pad_signature: PackedInt32Array = PackedInt32Array()
var _last_native_lm := -1.0
var _last_native_rm := -1.0
var _last_native_lt := -1.0
var _last_native_rt := -1.0
var _last_fallback_weak := -1.0
var _last_fallback_strong := -1.0
var _fallback_refresh_timer := 0.0
var _native_reprobe_timer := 0.0
var _native_reprobe_attempts := 0

var _slips_scratch := PackedFloat64Array([0.0, 0.0, 0.0, 0.0])
var _contacts_scratch := PackedFloat64Array([0.0, 0.0, 0.0, 0.0])


func _ensure_rust_backend() -> void:
	if _rust_probed:
		return
	_rust_probed = true
	if ClassDB.class_exists(&"RustTriggerHaptics"):
		_rust_haptics = ClassDB.instantiate(&"RustTriggerHaptics") as RefCounted


func set_native_backend(backend: RefCounted) -> void:
	_rust_probed = true
	_rust_haptics = backend


func refresh_devices() -> bool:
	_ensure_rust_backend()
	if _rust_haptics != null and _rust_haptics.has_method(&"refresh_devices"):
		return bool(_rust_haptics.call(&"refresh_devices"))
	return false


func has_native_impulse_triggers() -> bool:
	_ensure_rust_backend()
	if _rust_haptics != null and _rust_haptics.has_method(&"has_impulse_triggers"):
		return bool(_rust_haptics.call(&"has_impulse_triggers"))
	return false


func resolve_active_mode(cfg: Dictionary) -> String:
	var requested := String(cfg.get("hardware_mode", "auto"))
	if requested == MODE_DUAL_MOTOR_FALLBACK:
		return MODE_DUAL_MOTOR_FALLBACK
	if has_native_impulse_triggers():
		return MODE_IMPULSE_TRIGGERS
	return MODE_DUAL_MOTOR_FALLBACK


func get_active_mode() -> String:
	return _active_mode


func update_from_vehicle(
	delta: float,
	profile: InputProfile,
	vehicle: RallyEscortVehicle,
	lt_trigger: float,
	rt_trigger: float,
	active_pad: int,
	connected_pads: Array[int],
	chassis_motors: Vector2 = Vector2.ZERO,
	fallback_duck: float = 0.45,
) -> Dictionary:
	_sync_connected_pads(connected_pads, delta)
	if profile == null or vehicle == null or vehicle.simulation == null or active_pad < 0:
		stop()
		return _empty_result()
	var tire_model := vehicle.simulation.tire_model
	var powertrain := vehicle.simulation.powertrain_model
	if tire_model == null or powertrain == null:
		stop()
		return _empty_result()
	var result: Dictionary
	if profile.longitudinal_trigger_haptics.is_empty():
		_reset_channels()
		result = _empty_result()
		result["mode"] = MODE_IMPULSE_TRIGGERS if has_native_impulse_triggers() else MODE_DUAL_MOTOR_FALLBACK
	else:
		for i in 4:
			var peak_slip := tire_model.get_wheel_longitudinal_peak_slip(i)
			_slips_scratch[i] = tire_model.get_wheel_effective_slip_ratio(i) / peak_slip
			_contacts_scratch[i] = tire_model.get_wheel_contact_blend(i)
		var speed_kmh := absf(vehicle.speed) * 3.6
		result = evaluate(
			delta,
			profile.longitudinal_trigger_haptics,
			_slips_scratch,
			_contacts_scratch,
			powertrain.front_torque_split,
			speed_kmh,
			lt_trigger,
			rt_trigger,
		)
	apply_to_hardware(result, active_pad, delta, chassis_motors, fallback_duck)
	return result


func evaluate(
	delta: float,
	cfg: Dictionary,
	wheel_slips_norm: PackedFloat64Array,
	wheel_contacts: PackedFloat64Array,
	front_torque_split: float,
	speed_kmh: float,
	lt_trigger: float,
	rt_trigger: float,
) -> Dictionary:
	if cfg.is_empty() or not bool(cfg.get("enabled", false)):
		_reset_channels()
		return _empty_result()

	var mode := resolve_active_mode(cfg)
	_active_mode = mode
	var deadzone := float(cfg.get("trigger_deadzone", 0.05))
	var lt_min_speed := float(cfg.get("lt_min_speed_kmh", 6.0))
	var rt_min_speed := float(cfg.get("rt_min_speed_kmh", 0.0))
	var engage_frac := float(cfg.get("engage_slip_ratio_fraction", 0.72))
	var release_frac := float(cfg.get("release_slip_ratio_fraction", 0.65))
	var residual_frac := float(cfg.get("residual_slip_ratio_fraction", 1.65))
	var pre_peak_frac := float(cfg.get("pre_peak_intensity_fraction", 0.35))

	var wheel_count := mini(wheel_slips_norm.size(), wheel_contacts.size())
	var brake_slip := 0.0
	if lt_trigger > deadzone and speed_kmh >= lt_min_speed:
		for i in wheel_count:
			if wheel_contacts[i] >= CONTACT_MIN_BLEND and wheel_slips_norm[i] < 0.0:
				brake_slip = maxf(brake_slip, -wheel_slips_norm[i])

	var accel_slip := 0.0
	if rt_trigger > deadzone and speed_kmh >= rt_min_speed:
		var front_driven := front_torque_split > 0.01
		var rear_driven := front_torque_split < 0.99
		for i in wheel_count:
			var is_driven := (i < 2 and front_driven) or (i >= 2 and rear_driven)
			if is_driven and wheel_contacts[i] >= CONTACT_MIN_BLEND and wheel_slips_norm[i] > 0.0:
				accel_slip = maxf(accel_slip, wheel_slips_norm[i])

	var lt_eval := _evaluate_intensity(brake_slip, _lt_engaged, engage_frac, release_frac, residual_frac, pre_peak_frac)
	_lt_engaged = bool(lt_eval[0])
	var lt_intensity := float(lt_eval[1])

	var rt_eval := _evaluate_intensity(accel_slip, _rt_engaged, engage_frac, release_frac, residual_frac, pre_peak_frac)
	_rt_engaged = bool(rt_eval[0])
	var rt_intensity := float(rt_eval[1])

	var mode_profile: Dictionary = cfg.get(mode, {})
	var lt_cfg: Dictionary = mode_profile.get("lt_brake", {})
	var rt_cfg: Dictionary = mode_profile.get("rt_throttle", {})

	var lt_pulse := _advance_pulse(delta, lt_intensity, _lt_last_intensity, lt_cfg, _lt_phase)
	_lt_phase = float(lt_pulse[1])
	_lt_last_intensity = lt_intensity
	var lt_output := float(lt_pulse[0])

	var rt_pulse := _advance_pulse(delta, rt_intensity, _rt_last_intensity, rt_cfg, _rt_phase)
	_rt_phase = float(rt_pulse[1])
	_rt_last_intensity = rt_intensity
	var rt_output := float(rt_pulse[0])

	var weak_motor := 0.0
	var strong_motor := 0.0
	if mode == MODE_DUAL_MOTOR_FALLBACK:
		strong_motor = lt_output
		weak_motor = rt_output

	return {
		"mode": mode,
		"lt_intensity": lt_intensity,
		"rt_intensity": rt_intensity,
		"lt_output": lt_output,
		"rt_output": rt_output,
		"weak_motor": weak_motor,
		"strong_motor": strong_motor,
	}


func apply_to_hardware(
	result: Dictionary,
	active_pad: int,
	delta: float,
	chassis_motors: Vector2 = Vector2.ZERO,
	fallback_duck: float = 0.45,
) -> void:
	if active_pad < 0 or result.is_empty():
		stop()
		return
	var chassis_l := clampf(chassis_motors.x, 0.0, 1.0)
	var chassis_r := clampf(chassis_motors.y, 0.0, 1.0)
	var mode := String(result.get("mode", ""))
	if mode == MODE_IMPULSE_TRIGGERS and _rust_haptics != null:
		if _last_pad >= 0 and (_last_fallback_weak > 0.0 or _last_fallback_strong > 0.0):
			Input.stop_joy_vibration(_last_pad)
			_last_fallback_weak = 0.0
			_last_fallback_strong = 0.0
		var lt_out := float(result.get("lt_output", 0.0))
		var rt_out := float(result.get("rt_output", 0.0))
		var changed := (
			not is_equal_approx(chassis_l, _last_native_lm)
			or not is_equal_approx(chassis_r, _last_native_rm)
			or not is_equal_approx(lt_out, _last_native_lt)
			or not is_equal_approx(rt_out, _last_native_rt)
		)
		if changed:
			var ok := false
			if _rust_haptics.has_method(&"set_vibration"):
				ok = bool(_rust_haptics.call(&"set_vibration", chassis_l, chassis_r, lt_out, rt_out))
			else:
				ok = bool(_rust_haptics.call(&"set_trigger_vibration", lt_out, rt_out))
			if ok:
				_last_native_lm = chassis_l
				_last_native_rm = chassis_r
				_last_native_lt = lt_out
				_last_native_rt = rt_out
				_last_pad = active_pad
				return
			# Native call failed (e.g. disconnected): refresh and fall back cleanly.
			refresh_devices()
			_last_native_lm = 0.0
			_last_native_rm = 0.0
			_last_native_lt = 0.0
			_last_native_rt = 0.0
			mode = MODE_DUAL_MOTOR_FALLBACK
		else:
			_last_pad = active_pad
			return

	if mode == MODE_DUAL_MOTOR_FALLBACK:
		if _rust_haptics != null and (_last_native_lm > 0.0 or _last_native_rm > 0.0 or _last_native_lt > 0.0 or _last_native_rt > 0.0):
			_rust_haptics.call(&"stop")
			_last_native_lm = 0.0
			_last_native_rm = 0.0
			_last_native_lt = 0.0
			_last_native_rt = 0.0
		if _last_pad >= 0 and _last_pad != active_pad:
			Input.stop_joy_vibration(_last_pad)
			_last_fallback_weak = -1.0
			_last_fallback_strong = -1.0
		var trig_weak := float(result.get("weak_motor", 0.0))
		var trig_strong := float(result.get("strong_motor", 0.0))
		var duck := clampf(fallback_duck, 0.0, 1.0)
		var strong := clampf(maxf(trig_strong, chassis_l * (duck if trig_strong > 0.0 else 1.0)), 0.0, 1.0)
		var weak := clampf(maxf(trig_weak, chassis_r * (duck if trig_weak > 0.0 else 1.0)), 0.0, 1.0)
		_last_pad = active_pad
		if weak <= 0.0 and strong <= 0.0:
			if _last_fallback_weak != 0.0 or _last_fallback_strong != 0.0:
				Input.stop_joy_vibration(active_pad)
				_last_fallback_weak = 0.0
				_last_fallback_strong = 0.0
			_fallback_refresh_timer = 0.0
			return
		_fallback_refresh_timer += maxf(delta, 0.0)
		var changed := not is_equal_approx(weak, _last_fallback_weak) or not is_equal_approx(strong, _last_fallback_strong)
		if changed or _fallback_refresh_timer >= GODOT_PULSE_KEEPALIVE_S * 0.5:
			Input.start_joy_vibration(active_pad, weak, strong, GODOT_PULSE_KEEPALIVE_S)
			_last_fallback_weak = weak
			_last_fallback_strong = strong
			_fallback_refresh_timer = 0.0


func stop() -> void:
	_reset_channels()
	if _rust_haptics != null and _rust_haptics.has_method(&"stop"):
		_rust_haptics.call(&"stop")
	_last_native_lm = 0.0
	_last_native_rm = 0.0
	_last_native_lt = 0.0
	_last_native_rt = 0.0
	if _last_pad >= 0:
		Input.stop_joy_vibration(_last_pad)
	_last_pad = -1
	_last_fallback_weak = 0.0
	_last_fallback_strong = 0.0
	_fallback_refresh_timer = 0.0


func _sync_connected_pads(connected_pads: Array[int], delta: float) -> void:
	var changed := connected_pads.size() != _last_pad_signature.size()
	if not changed:
		for i in connected_pads.size():
			if connected_pads[i] != _last_pad_signature[i]:
				changed = true
				break
	if changed:
		_last_pad_signature.resize(connected_pads.size())
		for i in connected_pads.size():
			_last_pad_signature[i] = connected_pads[i]
		_native_reprobe_timer = 0.0
		if connected_pads.is_empty():
			_native_reprobe_attempts = 0
			refresh_devices()
		elif refresh_devices():
			_native_reprobe_attempts = 0
		else:
			# Windows.Gaming.Input enumerates gamepads asynchronously (~100-250 ms after init).
			_native_reprobe_attempts = 4
	elif _native_reprobe_attempts > 0 and not connected_pads.is_empty():
		_native_reprobe_timer += maxf(delta, 0.0)
		if _native_reprobe_timer >= 0.25:
			_native_reprobe_timer = 0.0
			_native_reprobe_attempts -= 1
			if refresh_devices():
				_native_reprobe_attempts = 0


func _reset_channels() -> void:
	_lt_engaged = false
	_lt_phase = 0.0
	_lt_last_intensity = 0.0
	_rt_engaged = false
	_rt_phase = 0.0
	_rt_last_intensity = 0.0


func _evaluate_intensity(
	slip_norm: float,
	was_engaged: bool,
	engage_frac: float,
	release_frac: float,
	residual_frac: float,
	pre_peak_frac: float,
) -> Array:
	var engaged := was_engaged
	if engaged:
		if slip_norm < release_frac:
			engaged = false
	elif slip_norm >= engage_frac:
		engaged = true
	if not engaged:
		return [false, 0.0]
	var intensity := 0.0
	if slip_norm <= 1.0:
		var t := clampf((slip_norm - release_frac) / maxf(1.0 - release_frac, 0.01), 0.0, 1.0)
		intensity = t * pre_peak_frac
	else:
		var t := clampf((slip_norm - 1.0) / maxf(residual_frac - 1.0, 0.01), 0.0, 1.0)
		intensity = lerpf(pre_peak_frac, 1.0, t)
	return [true, clampf(intensity, 0.0, 1.0)]


func _advance_pulse(
	delta: float,
	intensity: float,
	prev_intensity: float,
	channel_cfg: Dictionary,
	current_phase: float,
) -> Array:
	if intensity <= 0.0 or channel_cfg.is_empty():
		return [0.0, 0.0]
	var min_mag := float(channel_cfg.get("min_magnitude", 0.1))
	var max_mag := float(channel_cfg.get("max_magnitude", 0.7))
	var min_pps := float(channel_cfg.get("min_pulses_per_second", 8.0))
	var max_pps := float(channel_cfg.get("max_pulses_per_second", 18.0))
	var min_duty := float(channel_cfg.get("min_duty_cycle", 0.25))
	var max_duty := float(channel_cfg.get("max_duty_cycle", 0.55))
	var min_dur := float(channel_cfg.get("min_pulse_duration_s", 0.025))

	var pps := lerpf(min_pps, max_pps, intensity)
	var period := 1.0 / maxf(pps, 0.5)
	var duty := clampf(maxf(lerpf(min_duty, max_duty, intensity), min_dur / period), 0.05, 0.92)
	var phase := 0.0 if prev_intensity <= 0.0 else fposmod(current_phase + maxf(delta, 0.0) * pps, 1.0)
	var output := lerpf(min_mag, max_mag, intensity) if phase < duty else 0.0
	return [output, phase]


func _empty_result() -> Dictionary:
	return {
		"mode": "",
		"lt_intensity": 0.0,
		"rt_intensity": 0.0,
		"lt_output": 0.0,
		"rt_output": 0.0,
		"weak_motor": 0.0,
		"strong_motor": 0.0,
	}
