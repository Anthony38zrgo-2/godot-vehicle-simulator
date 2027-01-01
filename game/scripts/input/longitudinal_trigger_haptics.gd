class_name LongitudinalTriggerHaptics
extends RefCounted

const MODE_IMPULSE_TRIGGERS := "impulse_triggers"
const MODE_DUAL_MOTOR_FALLBACK := "dual_motor_fallback"
const CONTACT_MIN_BLEND := 0.15
const GODOT_PULSE_KEEPALIVE_S := 0.12

var _rust_haptics: RefCounted = null
var _rust_probed := false
var _sdl_output: Object


func set_sdl_output(output: Object) -> void:
	if _sdl_output != output:
		stop()
		_sdl_output = output
		_last_pad_signature.clear()


func _stop_motors(pad: int) -> void:
	if _sdl_output != null:
		_sdl_output.rumble(0.0, 0.0, 0)
	else:
		Input.stop_joy_vibration(pad)


class Channel:
	var engaged_mask := 0
	var levels := PackedFloat64Array([0.0, 0.0, 0.0, 0.0])
	var intensity := 0.0
	var phase := 0.0

	func reset() -> void:
		engaged_mask = 0
		levels.fill(0.0)
		intensity = 0.0
		phase = 0.0


var _lt := Channel.new()
var _rt := Channel.new()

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
	if _sdl_output != null or requested == MODE_DUAL_MOTOR_FALLBACK:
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
		result["mode"] = MODE_IMPULSE_TRIGGERS if _sdl_output == null and has_native_impulse_triggers() else MODE_DUAL_MOTOR_FALLBACK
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
			vehicle.simulation,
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
	sim: FordRallyVehicleSimulation = null,
) -> Dictionary:
	if cfg.is_empty() or not bool(cfg.get("enabled", false)):
		_reset_channels()
		return _empty_result()

	var mode := resolve_active_mode(cfg)
	_active_mode = mode
	var mode_profile: Dictionary = cfg[mode]
	var deadzone := float(cfg.trigger_deadzone)
	var lt_output := 0.0
	var rt_output := 0.0
	if lt_trigger > deadzone and speed_kmh >= cfg.lt_min_speed_kmh:
		lt_output = _evaluate_channel(_lt, delta, cfg.lt_response, mode_profile.lt_brake,
			wheel_slips_norm, wheel_contacts, cfg.single_wheel_weight, sim, true, front_torque_split, cfg.lt_min_speed_kmh)
	else:
		_lt.reset()
	if rt_trigger > deadzone and speed_kmh >= cfg.rt_min_speed_kmh:
		rt_output = _evaluate_channel(_rt, delta, cfg.rt_response, mode_profile.rt_throttle,
			wheel_slips_norm, wheel_contacts, cfg.single_wheel_weight, sim, false, front_torque_split, cfg.rt_min_speed_kmh)
	else:
		_rt.reset()

	var weak_motor := 0.0
	var strong_motor := 0.0
	if mode == MODE_DUAL_MOTOR_FALLBACK:
		strong_motor = lt_output
		weak_motor = rt_output

	return {
		"mode": mode,
		"lt_intensity": _lt.intensity,
		"rt_intensity": _rt.intensity,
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
			_stop_motors(_last_pad)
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
			_stop_motors(_last_pad)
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
				_stop_motors(active_pad)
				_last_fallback_weak = 0.0
				_last_fallback_strong = 0.0
			_fallback_refresh_timer = 0.0
			return
		_fallback_refresh_timer += maxf(delta, 0.0)
		var changed := not is_equal_approx(weak, _last_fallback_weak) or not is_equal_approx(strong, _last_fallback_strong)
		if changed or _fallback_refresh_timer >= GODOT_PULSE_KEEPALIVE_S * 0.5:
			if _sdl_output != null:
				_sdl_output.rumble(strong, weak, int(GODOT_PULSE_KEEPALIVE_S * 1000))
			else:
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
		_stop_motors(_last_pad)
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
	_lt.reset()
	_rt.reset()


func _sample_curve(points: PackedVector2Array, slip: float) -> float:
	if slip <= points[0].x:
		return 0.0
	for i in range(1, points.size()):
		var end := points[i]
		if slip <= end.x:
			var start := points[i - 1]
			return lerpf(start.y, end.y, inverse_lerp(start.x, end.x, slip))
	return points[-1].y


func _evaluate_channel(
	channel: Channel, dt: float, response: Dictionary, pulse: Dictionary,
	slips: PackedFloat64Array, contacts: PackedFloat64Array, single_weight: float,
	sim: FordRallyVehicleSimulation, braking: bool, front_split: float, min_speed_kmh: float,
) -> float:
	var points: PackedVector2Array = response.slip_curve
	var strongest := 0.0
	var second := 0.0
	var count := mini(slips.size(), contacts.size())
	var physical := sim != null and response.has("lock_start_ratio" if braking else "spin_onset_m_s")
	for i in 4:
		var bit := 1 << i
		var driven := front_split > 0.01 if i < 2 else front_split < 0.99
		var eligible := i < count and contacts[i] >= CONTACT_MIN_BLEND and (braking or driven)
		var load_weight := 1.0
		var direction := 1.0
		var vx := 0.0
		if physical and eligible:
			vx = sim.wheel_longitudinal_m_s[i]
			eligible = (i < sim.tire_model.static_wheel_load_n.size()
				and sim.wheel_loads[i] > 0.0 and absf(vx) * 3.6 >= min_speed_kmh)
			if eligible:
				var static_load := maxf(sim.tire_model.static_wheel_load_n[i], 100.0)
				load_weight = sqrt(clampf(sim.wheel_loads[i] / static_load, 0.0, 1.0))
				load_weight *= smoothstep(CONTACT_MIN_BLEND, 1.0, contacts[i])
				if absf(vx) > 0.5:
					direction = signf(vx)
				elif sim.powertrain_model.current_gear < 0:
					direction = -1.0
		if not eligible:
			channel.engaged_mask &= ~bit
			channel.levels[i] = 0.0
			continue

		var slip := slips[i] * direction * (-1.0 if braking else 1.0)
		var lock := 0.0
		if physical and braking:
			# Raw kinematic slip reaches 1 when the rim stops. Relaxed slip can lag a sudden lock.
			lock = smoothstep(response.lock_start_ratio, response.lock_full_ratio, -sim.wheel_slips[i].x * direction)
		var threshold := points[0].x if (channel.engaged_mask & bit) != 0 else float(response.engage_slip_ratio_fraction)
		var target := 0.0
		if slip >= threshold or lock > 0.0:
			channel.engaged_mask |= bit
			target = _sample_curve(points, slip)
			if physical:
				var decay := sim.tire_model.get_wheel_post_peak_decay_lon(i)
				# Longitudinal decay can reinforce a warning, never initiate one from cornering alone.
				target = lerpf(target, points[-1].y, decay * response.post_peak_gain * smoothstep(points[0].x, 1.0, slip))
				if braking:
					target = lerpf(target, 1.0, lock)
				else:
					var excess := sim.wheel_slip_m_s[i] * direction
					var spin := smoothstep(response.spin_onset_m_s, response.spin_full_m_s, excess)
					target = lerpf(target, 1.0, spin * smoothstep(1.0, points[-1].x, slip))
					# Near rest a tiny speed difference can already give a slip ratio near 1.
					target *= smoothstep(response.spin_onset_m_s, response.launch_ramp_m_s, absf(vx) + excess)
		else:
			channel.engaged_mask &= ~bit

		# Full-scale slew times. Losing contact or releasing the trigger bypasses recovery.
		var duration := float(response.attack_s if target > channel.levels[i] else response.recovery_s)
		channel.levels[i] = move_toward(channel.levels[i], target, maxf(dt, 0.0) / duration) if duration > 0.0 else target
		# Mix the two strongest loaded wheels so a single spinning wheel remains perceptible.
		var level := channel.levels[i] * load_weight
		second = maxf(second, minf(strongest, level))
		strongest = maxf(strongest, level)

	return _advance_pulse(channel, pulse, dt, lerpf(second, strongest, single_weight))


func _advance_pulse(channel: Channel, pulse: Dictionary, dt: float, intensity: float) -> float:
	var previous := channel.intensity
	channel.intensity = intensity
	if intensity <= 0.0:
		channel.phase = 0.0
		return 0.0
	var frequency_mix := 1.0 - intensity if pulse.reverse_frequency else intensity
	var pps := lerpf(pulse.min_pulses_per_second, pulse.max_pulses_per_second, frequency_mix)
	var duty := lerpf(pulse.min_duty_cycle, pulse.max_duty_cycle, intensity)
	duty = clampf(maxf(duty, pulse.min_pulse_duration_s * pps), 0.05, 0.92)
	# Keep at least one sample on each side of the pulse at 60 and 120 Hz.
	var step := maxf(dt, 0.0) * pps
	var sample_width := minf(step, 0.5)
	duty = clampf(duty, sample_width, 1.0 - sample_width)
	channel.phase = 0.0 if previous <= 0.0 else fposmod(channel.phase + step, 1.0)
	return lerpf(pulse.min_magnitude, pulse.max_magnitude, intensity) if channel.phase < duty else 0.0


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
