extends SceneTree

const PROFILE_PATH := "res://data/input/input_profile.json"
const TriggerHapticsScript := preload("res://scripts/input/longitudinal_trigger_haptics.gd")
const ChassisHapticsScript := preload("res://scripts/input/chassis_haptics.gd")


class MockQuadMotorBackend extends RefCounted:
	var capable := true
	var last_lm := 0.0
	var last_rm := 0.0
	var last_lt := 0.0
	var last_rt := 0.0
	var calls := 0

	func refresh_devices() -> bool:
		return capable

	func has_impulse_triggers() -> bool:
		return capable

	func set_vibration(lm: float, rm: float, lt: float, rt: float) -> bool:
		if not capable:
			return false
		last_lm = lm
		last_rm = rm
		last_lt = lt
		last_rt = rt
		calls += 1
		return true

	func stop() -> void:
		last_lm = 0.0
		last_rm = 0.0
		last_lt = 0.0
		last_rt = 0.0


var failures := 0


func _initialize() -> void:
	call_deferred("_run")


func _check(condition: bool, label: String) -> void:
	if not condition:
		failures += 1
		push_error("FAIL: " + label)


func _run() -> void:
	var profile := InputProfile.load_from_path(PROFILE_PATH)
	_check(profile.is_valid(), "Input profile with chassis_haptics is valid")
	_check(not profile.chassis_haptics.is_empty(), "Input profile loads chassis_haptics")

	var doc: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(PROFILE_PATH))
	var legacy_doc: Dictionary = doc.duplicate(true)
	legacy_doc.vibration.erase("chassis_haptics")
	var legacy := InputProfile.new()
	legacy.parse_json_text(JSON.stringify(legacy_doc))
	_check(legacy.is_valid() and legacy.chassis_haptics.is_empty(), "Legacy profile without chassis_haptics stays valid")

	var cfg: Dictionary = profile.chassis_haptics
	var chassis := ChassisHapticsScript.new()
	var dt := 1.0 / 120.0
	var zero4 := PackedFloat64Array([0.0, 0.0, 0.0, 0.0])

	# 1. Dry road -> zero
	var dry := chassis.evaluate(dt, cfg, false, 60.0, zero4, zero4, 0.0, 0.0, 0.0, 0.0)
	_check(dry == Vector2.ZERO, "Dry road with no events yields zero chassis vibration")

	# 2. Puddles: stereo L/R balance + splash entry
	var left_depths := PackedFloat64Array([25.0, 0.0, 25.0, 0.0])
	var left_drags := PackedFloat64Array([700.0, 0.0, 700.0, 0.0])
	var pud_l := chassis.evaluate(dt, cfg, false, 60.0, left_depths, left_drags, 0.0, 0.0, 0.0, 0.0)
	_check(pud_l.x > 0.1 and pud_l.x > pud_l.y, "Left-side puddle biases left grip motor over right")

	chassis.reset()
	var right_depths := PackedFloat64Array([0.0, 25.0, 0.0, 25.0])
	var right_drags := PackedFloat64Array([0.0, 700.0, 0.0, 700.0])
	var pud_r := chassis.evaluate(dt, cfg, false, 60.0, right_depths, right_drags, 0.0, 0.0, 0.0, 0.0)
	_check(pud_r.y > 0.1 and pud_r.y > pud_r.x, "Right-side puddle biases right grip motor over left")

	# 2b. Mud: stereo L/R balance + heavier left-dominant viscous drag
	chassis.reset()
	var left_mud := PackedFloat64Array([0.85, 0.0, 0.85, 0.0])
	var left_mud_drag := PackedFloat64Array([550.0, 0.0, 550.0, 0.0])
	var mud_l := chassis.evaluate(dt, cfg, false, 50.0, zero4, zero4, 0.0, 0.0, 0.0, 0.0, left_mud, left_mud_drag, zero4, zero4)
	_check(mud_l.x > 0.1 and mud_l.x > mud_l.y, "Left-side mud biases left grip motor over right")

	# 2c. Snow: stereo L/R balance + crisper right-motor presence
	chassis.reset()
	var right_snow := PackedFloat64Array([0.0, 28.0, 0.0, 28.0])
	var right_snow_drag := PackedFloat64Array([0.0, 400.0, 0.0, 400.0])
	var snow_r := chassis.evaluate(dt, cfg, false, 50.0, zero4, zero4, 0.0, 0.0, 0.0, 0.0, zero4, zero4, right_snow, right_snow_drag)
	_check(snow_r.y > 0.1 and snow_r.y > snow_r.x, "Right-side snow biases right grip motor over left")

	# 3. Collisions: threshold, directional hit, exponential decay (left lasts longer than right), scrape
	chassis.reset()
	var tiny_hit := chassis.evaluate(dt, cfg, false, 40.0, zero4, zero4, 5.0, 0.0, 0.0, 0.0)
	_check(tiny_hit == Vector2.ZERO, "Impact below min_speed_kph stays silent")

	var hard_left := chassis.evaluate(dt, cfg, false, 50.0, zero4, zero4, 65.0, -0.8, 0.0, 0.0)
	_check(hard_left.x > 0.4 and hard_left.x > hard_left.y, "Left-side collision hits left grip motor harder")
	var after_120ms := hard_left
	for _i in 15:
		after_120ms = chassis.evaluate(dt, cfg, false, 50.0, zero4, zero4, 0.0, 0.0, 0.0, 0.0)
	_check(after_120ms.x < hard_left.x and after_120ms.x > 0.0, "Collision envelope decays smoothly over time")
	_check((after_120ms.y / maxf(hard_left.y, 0.001)) < (after_120ms.x / maxf(hard_left.x, 0.001)), "Right high-freq crunch decays faster than left heavy thump")

	chassis.reset()
	var scrape := chassis.evaluate(dt, cfg, false, 50.0, zero4, zero4, 0.0, 0.0, 0.0, 40000.0)
	_check(scrape.x == 0.0 and scrape.y > 0.05, "Guardrail scrape drives right motor only")

	# 4. Jumps & Landings: airborne silence, wheel touchdown, heavy landing thump
	var airborne := chassis.evaluate(dt, cfg, true, 80.0, left_depths, left_drags, 0.0, 0.0, 0.0, 40000.0)
	_check(airborne == Vector2.ZERO, "Airborne state silences all chassis haptics")

	chassis.notify_wheel_touchdown(0, 0.9)
	var td := chassis.evaluate(dt, cfg, false, 80.0, zero4, zero4, 0.0, 0.0, 0.0, 0.0)
	_check(td.x > 0.15 and td.x > td.y, "Front-left wheel touchdown triggers left-biased thump")

	chassis.reset()
	var land := chassis.evaluate(dt, cfg, false, 80.0, zero4, zero4, 0.0, 0.0, 8.0, 0.0)
	_check(land.x > 0.35 and land.x > land.y, "Heavy jump landing produces deep low-frequency left-dominant thump")

	# 5. Physical separation in 4-motor Xbox One/Series mode: chassis NEVER bleeds into LT/RT triggers
	var triggers := TriggerHapticsScript.new()
	var backend := MockQuadMotorBackend.new()
	triggers.set_native_backend(backend)
	var contacts := PackedFloat64Array([1.0, 1.0, 1.0, 1.0])
	var trig_res := triggers.evaluate(dt, profile.longitudinal_trigger_haptics, zero4, contacts, 0.0, 60.0, 0.0, 0.0)
	triggers.apply_to_hardware(trig_res, 0, dt, land, 0.45)
	_check(is_equal_approx(backend.last_lm, land.x) and is_equal_approx(backend.last_rm, land.y), "Quad-motor backend receives chassis motors on LeftMotor/RightMotor")
	_check(backend.last_lt == 0.0 and backend.last_rt == 0.0, "Chassis events produce zero vibration on LT/RT triggers")

	# Simultaneous LT braking + puddle keeps both buses cleanly isolated on their own motors
	var brake_slips := PackedFloat64Array([-2.0, -2.0, -1.5, -1.5])
	var trig_lt := triggers.evaluate(dt, profile.longitudinal_trigger_haptics, brake_slips, contacts, 0.0, 60.0, 1.0, 0.0)
	var first_lt := float(trig_lt.lt_output)
	trig_lt = triggers.evaluate(dt, profile.longitudinal_trigger_haptics, brake_slips, contacts, 0.0, 60.0, 1.0, 0.0)
	_check(first_lt > 0.0 and first_lt < trig_lt.lt_output, "LT attack starts immediately and ramps over two 120 Hz ticks")
	triggers.apply_to_hardware(trig_lt, 0, dt, pud_l, 0.45)
	_check(is_equal_approx(backend.last_lm, pud_l.x) and is_equal_approx(backend.last_rm, pud_l.y), "Puddle drives grip motors independently during braking")
	_check(is_equal_approx(backend.last_lt, trig_lt.lt_output) and backend.last_rt == 0.0, "LT braking stays isolated on LeftTrigger during puddle")

	if failures > 0:
		print("CHASSIS_HAPTICS_CONTRACT: FAILED (%d failures)" % failures)
		quit(1)
	else:
		print("CHASSIS_HAPTICS_CONTRACT: PASS")
		quit(0)
