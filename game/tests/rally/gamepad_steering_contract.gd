extends SceneTree

const PROFILE_PATH := "res://data/input/input_profile.json"

class TestController extends RallyVehicleInputController:
	var stick := 0.0

	func _steering_axis_strength(_bindings: Array, action: String, _pad: int) -> float:
		return maxf(stick if action == action_steer_left else -stick, 0.0)


var failures := 0


func _initialize() -> void:
	call_deferred("_run")


func _check(condition: bool, label: String) -> void:
	if not condition:
		failures += 1
		push_error(label)


func _run() -> void:
	var profile := InputProfile.load_from_path(PROFILE_PATH)
	_check(profile.is_valid(), "Default input profile is valid")
	var doc: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(PROFILE_PATH))
	doc.axis_shaping.erase("gamepad_steering_rise_time_s")
	doc.axis_shaping.erase("gamepad_steering_return_time_s")
	var legacy := InputProfile.new()
	legacy.parse_json_text(JSON.stringify(doc))
	_check(legacy.is_valid() and legacy.gamepad_steering_rise_time_s == 0.0, "Older profiles retain legacy steering")
	doc.axis_shaping.gamepad_steering_rise_time_s = 0.14
	doc.axis_shaping.gamepad_steering_return_time_s = 0.28
	var invalid := InputProfile.new()
	invalid.parse_json_text(JSON.stringify(doc))
	_check(not invalid.is_valid(), "Profile rejects a slower configured return")

	var vehicle := RallyEscortVehicle.new()
	for hz in [60, 120]:
		var dt := 1.0 / float(hz)
		vehicle.steering_input = 0.0
		vehicle.steering_amount = 0.0
		vehicle.set_gamepad_steering_input(1.0, profile.gamepad_steering_rise_time_s, profile.gamepad_steering_return_time_s)
		vehicle._advance_gamepad_steering(1.0, dt)
		var first_step := vehicle.steering_amount
		vehicle._advance_gamepad_steering(1.0, dt)
		_check(vehicle.steering_amount - first_step > first_step, "Initial motion accelerates smoothly")
		for i in range(2, 2 * hz):
			var previous := vehicle.steering_amount
			vehicle._advance_gamepad_steering(1.0, dt)
			_check(vehicle.steering_amount >= previous and vehicle.steering_amount <= 1.0, "Rise is monotonic and bounded")
			if i + 1 == roundi(profile.gamepad_steering_rise_time_s * hz):
				_check(absf(vehicle.steering_amount - 0.9) < 0.03, "Rise reaches 90% near its configured time")
		vehicle.set_gamepad_steering_input(0.0, profile.gamepad_steering_rise_time_s, profile.gamepad_steering_return_time_s)
		for i in roundi(profile.gamepad_steering_return_time_s * hz):
			vehicle._advance_gamepad_steering(0.0, dt)
		_check(absf(vehicle.steering_amount - 0.1) < 0.03, "Return completes 90% near its configured time")

		vehicle.steering_input = 0.0
		vehicle.steering_amount = 0.0
		vehicle.set_gamepad_steering_input(0.7, profile.gamepad_steering_rise_time_s, profile.gamepad_steering_return_time_s)
		for i in 5:
			vehicle._advance_gamepad_steering(0.7, dt)
		for i in hz:
			var previous := vehicle.steering_amount
			vehicle._advance_gamepad_steering(-0.7, dt)
			_check(vehicle.steering_amount <= previous and vehicle.steering_amount >= -0.7, "Mid-rise reversal immediately corrects without overshoot")
		_check(is_equal_approx(vehicle.steering_amount, -0.7), "Reversal settles at the opposite target")

	vehicle.steering_input = 0.0
	vehicle.steering_amount = 0.0
	vehicle.steering_speed = 3.5
	vehicle.set_gamepad_steering_input(1.0, profile.gamepad_steering_rise_time_s, profile.gamepad_steering_return_time_s)
	vehicle._advance_gamepad_steering(1.0, 0.40)
	_check(absf(vehicle.steering_amount - 0.9) < 0.001, "A slower vehicle reaches 90% after 400 ms")
	vehicle._advance_gamepad_steering(1.0, 1.0)
	vehicle._advance_gamepad_steering(0.0, 0.20)
	_check(absf(vehicle.steering_amount - 0.1) < 0.001, "A slower vehicle returns 90% after 200 ms")

	for hz in [60, 120]:
		for direction in [-1.0, 1.0, -1.0]:
			var target: float = direction * 0.7
			vehicle.steering_input = -target
			vehicle.steering_amount = -target
			vehicle.set_gamepad_steering_input(target, profile.gamepad_steering_rise_time_s, profile.gamepad_steering_return_time_s)
			for tick in roundi(0.16 * hz):
				vehicle._advance_gamepad_steering(target, 1.0 / float(hz))
			_check(vehicle.steering_amount * direction >= 0.35, "Fulvia builds half of the opposite steering within 160 ms")

	var controller := TestController.new()
	controller.vehicle = vehicle
	vehicle.steering_amount = 0.0
	controller.stick = 0.7
	controller._apply_steering_input(profile, [0])
	_check(vehicle._gamepad_steering_active and vehicle.steering_input > 0.0, "Bound analog steering selects the filter")
	vehicle._advance_gamepad_steering(vehicle.steering_input, 0.1)
	controller.stick = 0.0
	controller._apply_steering_input(profile, [0])
	_check(vehicle._gamepad_steering_active and vehicle.steering_input == 0.0, "Centered stick keeps the filtered return")
	controller._apply_steering_input(profile, [])
	_check(not vehicle._gamepad_steering_active and vehicle.steering_input == 0.0, "Disconnect clears the pending gamepad order")
	controller.stick = 0.7
	controller._apply_steering_input(profile, [0])
	var key := InputEventKey.new()
	key.physical_keycode = KEY_RIGHT
	key.pressed = true
	Input.parse_input_event(key)
	Input.flush_buffered_events()
	var previous := vehicle.steering_amount
	controller._apply_steering_input(profile, [0])
	_check(not vehicle._gamepad_steering_active and vehicle.steering_input == -1.0, "Keyboard takes control while stick is held")
	_check(vehicle.steering_amount == previous, "Device switch preserves the applied steering angle")
	var release := key.duplicate() as InputEventKey
	release.pressed = false
	Input.parse_input_event(release)
	Input.flush_buffered_events()
	controller._apply_steering_input(profile, [0])
	_check(vehicle._gamepad_steering_stage == previous, "Gamepad resumes from the applied angle")
	controller.set_controls_enabled(false)
	_check(not vehicle._gamepad_steering_active and vehicle.steering_input == 0.0, "Disabling controls clears gamepad steering")
	vehicle.set_gamepad_steering_input(1.0, 0.28, 0.14)
	vehicle.steering_input = -0.5
	_check(not vehicle._gamepad_steering_active, "Direct scripted steering retains legacy handling")

	controller.free()
	vehicle.free()
	if failures == 0:
		print("GAMEPAD STEERING CONTRACT PASSED")
	quit(1 if failures > 0 else 0)
