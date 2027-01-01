class_name RallyVehicleInputController
extends Node

signal camera_mode_toggle_requested
signal driving_assistance_changed(state: Dictionary)
signal vehicle_reset_requested
signal garage_menu_requested

@export var vehicle_path: NodePath
@export var action_throttle: String = InputBindings.THROTTLE
@export var action_brakes: String = InputBindings.BRAKES
@export var action_steer_left: String = InputBindings.STEER_LEFT
@export var action_steer_right: String = InputBindings.STEER_RIGHT
@export var action_handbrake: String = InputBindings.HANDBRAKE
@export var action_clutch: String = InputBindings.CLUTCH
@export var action_shift_up: String = InputBindings.SHIFT_UP
@export var action_shift_down: String = InputBindings.SHIFT_DOWN
@export var action_toggle_headlights: String = InputBindings.TOGGLE_HEADLIGHTS
@export var action_toggle_transmission: String = InputBindings.TOGGLE_TRANSMISSION
@export var action_toggle_traction_control: String = InputBindings.TOGGLE_TRACTION_CONTROL
@export var action_reset_vehicle: String = InputBindings.RESET_VEHICLE
@export var action_toggle_camera: String = InputBindings.TOGGLE_CAMERA
@export var action_toggle_garage: String = InputBindings.TOGGLE_GARAGE
@export var action_assistance_1: String = InputBindings.AID_1
@export var action_assistance_2: String = InputBindings.AID_2
@export var action_assistance_3: String = InputBindings.AID_3

const LongitudinalTriggerHapticsScript := preload("res://scripts/input/longitudinal_trigger_haptics.gd")
const ChassisHapticsScript := preload("res://scripts/input/chassis_haptics.gd")

var vehicle: RallyEscortVehicle
var spawn_position: Vector3 = Vector3.ZERO
var spawn_yaw: float = 0.0
var _reset_elapsed := 0.0
var _reset_duration := 0.0
var _reset_indicator: Control
const REVERSE_LIMIT_KMH := 3.0
var _reverse_requested := false
var controls_enabled: bool = true:
	set(value):
		controls_enabled = value
		if not value:
			_reverse_requested = false
var throttle_release_value: float = 0.0
var brake_release_value: float = 0.0
var steering_return_speed_pending: bool = false
var start_handbrake_held: bool = false
var _steering_joypad := -1
var _haptics_joypad := -1
var trigger_haptics := LongitudinalTriggerHapticsScript.new()
var chassis_haptics := ChassisHapticsScript.new()

func _on_transmission_selected(enabled: bool) -> void:
	_reverse_requested = false
	if is_instance_valid(vehicle):
		vehicle.set_automatic_transmission(enabled)


func apply_transmission_preference() -> void:
	if not is_inside_tree():
		return
	var bindings := get_node_or_null("/root/InputBindings")
	if bindings != null:
		_on_transmission_selected(bindings.automatic_transmission)


func arm_start_handbrake() -> void:
	apply_transmission_preference()
	start_handbrake_held = true
	throttle_release_value = 0.0
	brake_release_value = 0.0
	if vehicle != null:
		vehicle.handbrake_input = 1.0
		vehicle.handbrake_amount = 1.0
		vehicle.simulation.brake_model.smoothed_handbrake_input = 1.0

func resolve_start_handbrake(throttle: float, brake: float, handbrake: float) -> float:
	if throttle > 0.0 or brake > 0.0 or handbrake > 0.0:
		if start_handbrake_held and vehicle != null:
			vehicle.simulation.brake_model.smoothed_handbrake_input = handbrake
		start_handbrake_held = false
	return 1.0 if start_handbrake_held else handbrake


func _ready() -> void:
	vehicle = get_node_or_null(vehicle_path) as RallyEscortVehicle
	if vehicle == null:
		push_error("Rally input controller cannot resolve its vehicle: " + str(vehicle_path))
		set_physics_process(false)
		return
	var bindings := get_node_or_null("/root/InputBindings")
	if bindings != null and not bindings.transmission_selected.is_connected(_on_transmission_selected):
		bindings.transmission_selected.connect(_on_transmission_selected)
	call_deferred("apply_transmission_preference")
	set_spawn_pose(vehicle.global_position, vehicle.global_rotation.y)
	steering_return_speed_pending = true
	if not vehicle.tyre_contact_impact.is_connected(_on_vehicle_tyre_contact_impact):
		vehicle.tyre_contact_impact.connect(_on_vehicle_tyre_contact_impact)


func _on_vehicle_tyre_contact_impact(wheel_index: int, strength: float) -> void:
	chassis_haptics.notify_wheel_touchdown(wheel_index, strength)


func set_spawn_pose(position: Vector3, yaw: float) -> void:
	spawn_position = position
	spawn_yaw = yaw


func set_controls_enabled(enabled: bool) -> void:
	controls_enabled = enabled
	if not enabled:
		_cancel_reset()
	if not enabled:
		chassis_haptics.reset()
		trigger_haptics.stop()
	if not enabled and vehicle != null:
		vehicle.throttle_input = 0.0
		vehicle.brake_input = 0.0
		_clear_gamepad_steering()
		vehicle.handbrake_input = 0.0
		vehicle.clutch_input = 0.0


func _exit_tree() -> void:
	chassis_haptics.reset()
	trigger_haptics.stop()


func _notification(what: int) -> void:
	if what in [NOTIFICATION_PAUSED, NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_WM_WINDOW_FOCUS_OUT]:
		_cancel_reset()
	if what == NOTIFICATION_PAUSED:
		chassis_haptics.reset()
		trigger_haptics.stop()
		if is_instance_valid(vehicle) and _steering_joypad >= 0:
			_clear_gamepad_steering()


func _clear_gamepad_steering() -> void:
	_steering_joypad = -1
	vehicle.steering_input = 0.0


func _unhandled_input(event: InputEvent) -> void:
	# Only unconsumed presses belong to the car. B/Y also close pause and garage.
	if not controls_enabled or vehicle == null or get_tree().paused:
		return
	if _reset_duration > 0.0 and event.is_action_released(action_reset_vehicle):
		_cancel_reset()
		return
	if process_reset_control(event):
		get_viewport().set_input_as_handled()
	elif _pressed(event, action_toggle_camera):
		camera_mode_toggle_requested.emit()
		get_viewport().set_input_as_handled()
	elif _pressed(event, action_toggle_headlights):
		vehicle.toggle_headlights()
		get_viewport().set_input_as_handled()


func _physics_process(delta: float) -> void:
	if _reset_duration > 0.0:
		_tick_reset(delta, Input.is_action_pressed(action_reset_vehicle))
	if vehicle == null:
		return
	if not get_tree().paused and Input.is_action_just_pressed(action_toggle_garage):
		garage_menu_requested.emit()
	if not controls_enabled:
		return
	if steering_return_speed_pending:
		apply_steering_return_speed()
	var input_profile := active_input_profile()
	var throttle_value := shaped_unsigned_input(action_throttle, input_profile.throttle_curve_exponent if input_profile != null else 1.0)
	throttle_value = apply_pedal_release(throttle_value, false, input_profile, delta)
	var brake_value := shaped_unsigned_input(action_brakes, input_profile.brake_curve_exponent if input_profile != null else 1.0)
	brake_value = apply_pedal_release(brake_value, true, input_profile, delta)
	var handbrake_value := action_strength(action_handbrake)
	handbrake_value = resolve_start_handbrake(action_strength(action_throttle), action_strength(action_brakes), handbrake_value)
	var clutch_value := clampf(action_strength(action_clutch) + handbrake_value, 0.0, 1.0)
	process_transmission_controls()
	process_assistance_controls()
	if vehicle.automatic_transmission:
		request_automatic_direction(throttle_value, Input.is_action_just_pressed(action_shift_down), Input.is_action_just_pressed(action_shift_up))
	var next_gear := resolve_manual_gear_request()
	var bindings := get_node_or_null("/root/InputBindings")
	var connected_pads: Array[int] = bindings.connected_pads() if bindings != null else Input.get_connected_joypads()
	vehicle.throttle_input = throttle_value
	vehicle.brake_input = brake_value
	_apply_steering_input(input_profile, connected_pads)
	vehicle.handbrake_input = handbrake_value
	vehicle.clutch_input = clutch_value
	if next_gear != vehicle.current_gear:
		vehicle.shift(next_gear - vehicle.current_gear)
	trigger_haptics.set_sdl_output(bindings.sdl_output() if bindings != null else null)
	_update_trigger_haptics(delta, input_profile, connected_pads)


func action_strength(action: String) -> float:
	if action.is_empty() or not InputMap.has_action(action):
		return 0.0
	return Input.get_action_strength(action)


func shaped_unsigned_input(action: String, curve_exponent: float) -> float:
	return InputProfile.apply_unsigned_curve(action_strength(action), curve_exponent)


func shaped_steering_input(input_profile: InputProfile) -> float:
	var raw_value := action_strength(action_steer_left) - action_strength(action_steer_right)
	if input_profile == null:
		return clampf(raw_value, -1.0, 1.0)
	var deadzoned := InputProfile.remap_axis_deadzone(raw_value, input_profile.steering_axis_deadzone)
	return InputProfile.apply_signed_curve(deadzoned, input_profile.steering_curve_exponent)


func _apply_steering_input(profile: InputProfile, pads: Array[int]) -> void:
	if profile == null or profile.gamepad_steering_rise_time_s <= 0.0:
		_steering_joypad = -1
		vehicle.steering_input = shaped_steering_input(profile)
		return

	if pads.is_empty() and _steering_joypad < 0:
		vehicle.steering_input = shaped_steering_input(profile)
		return
	var left_bindings := InputMap.action_get_events(action_steer_left) if InputMap.has_action(action_steer_left) else []
	var right_bindings := InputMap.action_get_events(action_steer_right) if InputMap.has_action(action_steer_right) else []

	var selected_pad := -1
	var axis := 0.0
	for pad: int in pads:
		var left := _steering_axis_strength(left_bindings, action_steer_left, pad)
		var right := _steering_axis_strength(right_bindings, action_steer_right, pad)
		var candidate := InputProfile.remap_axis_deadzone(left - right, profile.steering_axis_deadzone)
		if absf(candidate) > absf(axis):
			axis = candidate
			selected_pad = pad

	if selected_pad < 0:
		var action_input := shaped_steering_input(profile)
		if not is_zero_approx(action_input) and (_steering_joypad < 0 or pads.has(_steering_joypad)):
			_steering_joypad = -1
			vehicle.steering_input = action_input
			return
		if _steering_joypad >= 0 and not pads.has(_steering_joypad):
			_clear_gamepad_steering()
			return
		if _steering_joypad >= 0 and not is_zero_approx(vehicle.steering_amount):
			selected_pad = _steering_joypad
	_steering_joypad = selected_pad
	if selected_pad < 0:
		vehicle.steering_input = shaped_steering_input(profile)
		return
	var digital_left := _digital_steering_pressed(left_bindings, pads)
	var digital_right := _digital_steering_pressed(right_bindings, pads)
	if digital_left or digital_right:
		_steering_joypad = -1
		vehicle.steering_input = float(digital_left) - float(digital_right)
		return
	vehicle.set_gamepad_steering_input(
		InputProfile.apply_signed_curve(axis, profile.steering_curve_exponent),
		profile.gamepad_steering_rise_time_s,
		profile.gamepad_steering_return_time_s,
	)


func _steering_axis_strength(bindings: Array, action: String, pad: int) -> float:
	var strength := 0.0
	for event: InputEvent in bindings:
		if event is InputEventJoypadMotion and (event.device <= 0 or event.device == pad):
			strength = maxf(strength, Input.get_joy_axis(pad, event.axis) * signf(event.axis_value))
	return InputProfile.remap_axis_deadzone(strength, InputMap.action_get_deadzone(action)) if strength > 0.0 else 0.0


func _trigger_axis_strength(action: String, pad: int) -> float:
	if action.is_empty() or not InputMap.has_action(action):
		return 0.0
	var strength := 0.0
	for event: InputEvent in InputMap.action_get_events(action):
		if event is InputEventJoypadMotion and (event.device <= 0 or event.device == pad):
			strength = maxf(strength, Input.get_joy_axis(pad, event.axis) * signf(event.axis_value))
	return clampf(strength, 0.0, 1.0)


func _update_trigger_haptics(delta: float, profile: InputProfile, pads: Array[int]) -> void:
	if pads.is_empty() or profile == null:
		_haptics_joypad = -1
		chassis_haptics.reset()
		trigger_haptics.stop()
		return
	var active_pad := -1
	var lt_raw := 0.0
	var rt_raw := 0.0
	for pad: int in pads:
		var cand_lt := _trigger_axis_strength(action_brakes, pad)
		var cand_rt := _trigger_axis_strength(action_throttle, pad)
		if cand_lt > 0.0 or cand_rt > 0.0:
			if cand_lt + cand_rt >= lt_raw + rt_raw:
				active_pad = pad
				lt_raw = cand_lt
				rt_raw = cand_rt
	if active_pad >= 0:
		_haptics_joypad = active_pad
	elif _steering_joypad >= 0 and pads.has(_steering_joypad):
		active_pad = _steering_joypad
		_haptics_joypad = _steering_joypad
	elif _haptics_joypad >= 0 and pads.has(_haptics_joypad):
		active_pad = _haptics_joypad
	else:
		_haptics_joypad = -1
	if active_pad < 0:
		chassis_haptics.reset()
		trigger_haptics.stop()
		return
	var chassis_motors := chassis_haptics.update_from_vehicle(delta, profile, vehicle)
	var duck := float(profile.chassis_haptics.get("fallback_duck_when_trigger_active", 0.45))
	trigger_haptics.update_from_vehicle(delta, profile, vehicle, lt_raw, rt_raw, active_pad, pads, chassis_motors, duck)


func _digital_steering_pressed(bindings: Array, pads: Array[int]) -> bool:
	for event: InputEvent in bindings:
		if event is InputEventKey:
			if event.physical_keycode != 0 and Input.is_physical_key_pressed(event.physical_keycode):
				return true
			if event.keycode != 0 and Input.is_key_pressed(event.keycode):
				return true
		elif event is InputEventJoypadButton:
			for pad: int in pads:
				if (event.device <= 0 or event.device == pad) and Input.is_joy_button_pressed(pad, event.button_index):
					return true
	return false


func apply_pedal_release(raw_value: float, is_brake_pedal: bool, input_profile: InputProfile, delta_seconds: float) -> float:
	var release_speed := 0.0
	if input_profile != null:
		release_speed = input_profile.brake_release_speed_per_second if is_brake_pedal else input_profile.throttle_release_speed_per_second
	if is_brake_pedal:
		brake_release_value = InputProfile.apply_release_limit(brake_release_value, raw_value, release_speed, delta_seconds)
		return brake_release_value
	throttle_release_value = InputProfile.apply_release_limit(throttle_release_value, raw_value, release_speed, delta_seconds)
	return throttle_release_value


func active_input_profile() -> InputProfile:
	var bindings := get_node_or_null("/root/InputBindings")
	if bindings == null:
		return null
	var profile: InputProfile = bindings.input_profile
	if profile == null or not profile.is_valid():
		return null
	return profile


func apply_steering_return_speed() -> void:
	steering_return_speed_pending = false
	var input_profile := active_input_profile()
	if input_profile == null:
		return
	vehicle.countersteer_speed = input_profile.steering_return_speed_per_second


func process_transmission_controls() -> void:
	if Input.is_action_just_pressed(action_toggle_transmission):
		_reverse_requested = false
		emit_assistance_state(vehicle.toggle_driving_assistance("automatic_transmission"))
	if Input.is_action_just_pressed(action_toggle_traction_control):
		emit_assistance_state(vehicle.toggle_driving_assistance("traction_control"))


func process_assistance_controls() -> void:
	if Input.is_action_just_pressed(action_assistance_1):
		emit_assistance_state(vehicle.toggle_driving_assistance("stability"))
	if Input.is_action_just_pressed(action_assistance_2):
		emit_assistance_state(vehicle.toggle_driving_assistance("anti_lock_brakes"))
	if Input.is_action_just_pressed(action_assistance_3):
		emit_assistance_state(vehicle.toggle_driving_assistance("countersteer"))


func _pressed(event: InputEvent, action: String) -> bool:
	if event is InputEventJoypadMotion:
		return Input.is_action_just_pressed_by_event(action, event)
	return event.is_action_pressed(action)


func process_reset_control(event: InputEvent = null) -> bool:
	var requested := _pressed(event, action_reset_vehicle) if event else Input.is_action_just_pressed(action_reset_vehicle)
	if not requested:
		return false
	if event is InputEventJoypadButton or event is InputEventJoypadMotion:
		var bindings := get_node("/root/InputBindings")
		_reset_duration = bindings.hold_seconds.get(action_reset_vehicle, 0.0)
		if _reset_duration > 0.0:
			if _reset_indicator == null:
				var layer := CanvasLayer.new()
				layer.layer = 24
				add_child(layer)
				_reset_indicator = preload("res://scripts/rally/reset_hold_indicator.gd").new()
				layer.add_child(_reset_indicator)
			_reset_indicator.call("update_hold", _reset_elapsed, _reset_duration, event)
			return true
	_cancel_reset()
	_reverse_requested = false
	vehicle_reset_requested.emit()
	return true


func _tick_reset(delta: float, held: bool) -> void:
	if not held or not controls_enabled or get_tree().paused:
		_cancel_reset()
		return
	_reset_elapsed += delta
	if _reset_elapsed >= _reset_duration or is_equal_approx(_reset_elapsed, _reset_duration):
		_cancel_reset()
		_reverse_requested = false
		vehicle_reset_requested.emit()
	else:
		_reset_indicator.call("update_hold", _reset_elapsed, _reset_duration)


func _cancel_reset() -> void:
	_reset_duration = 0.0
	_reset_elapsed = 0.0
	if is_instance_valid(_reset_indicator):
		_reset_indicator.hide()


func request_automatic_direction(gas: float, down: bool, up: bool) -> void:
	var pm := vehicle.simulation.powertrain_model
	if pm.shift_phase != "idle":
		return
	var stopped := _can_select_reverse()
	if stopped and gas <= 0.01 and down != up:
		if down and pm.current_gear in [0, 1]:
			pm.set_gear(-1)
			return
		if up and pm.current_gear == -1:
			pm.set_gear(1)
			return
	if pm.current_gear != 0:
		return
	if stopped:
		pm.set_gear(1)
	elif vehicle.linear_velocity.dot(-vehicle.global_basis.z) > 0.0:
		var speed := Vector2(vehicle.linear_velocity.x, vehicle.linear_velocity.z).length()
		for gear in range(1, pm.maximum_forward_gear + 1):
			if vehicle.simulation.road_rpm(speed, gear) < pm.maximum_rpm * 0.85:
				pm.set_gear(gear)
				break


func resolve_manual_gear_request() -> int:
	if vehicle.automatic_transmission:
		_reverse_requested = false
		return vehicle.current_gear
	if Input.is_action_just_pressed(action_shift_up):
		_reverse_requested = false
		if vehicle.current_gear == -1:
			return 0
		if vehicle.current_gear < vehicle.maximum_forward_gear:
			return vehicle.current_gear + 1
	var down := Input.is_action_just_pressed(action_shift_down)
	if not down and not _reverse_requested:
		return vehicle.current_gear
	var transmission := vehicle.simulation.powertrain_model
	# Neutral also appears briefly between forward gears. Only buffer a second
	# press when neutral is the actual destination of the shift.
	if transmission.shift_phase != "idle":
		_reverse_requested = transmission.pending_gear == 0 and _can_select_reverse()
		return vehicle.current_gear
	_reverse_requested = false
	if down and vehicle.current_gear > 0:
		return vehicle.current_gear - 1
	if vehicle.current_gear == 0 and _can_select_reverse():
		return -1
	return vehicle.current_gear


func _can_select_reverse() -> bool:
	var velocity := vehicle.linear_velocity
	return Vector2(velocity.x, velocity.z).length() * 3.6 < REVERSE_LIMIT_KMH


func emit_assistance_state(state: Dictionary) -> void:
	driving_assistance_changed.emit(state)
