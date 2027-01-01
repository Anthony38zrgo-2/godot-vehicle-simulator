extends SceneTree

const Bindings := preload("res://scripts/input/input_bindings.gd")
var failed := false

class TestController:
	extends "res://scripts/rally/rally_vehicle_input_controller.gd"
	func _ready() -> void:
		set_physics_process(false)


class TestPause:
	extends "res://scripts/rally/rally_pause_inventory.gd"
	var toggles := 0
	func _ready() -> void:
		modal = PanelContainer.new()
		add_child(modal)
		modal.hide()
	func allowed() -> bool:
		return true
	func toggle() -> void:
		toggles += 1
		modal.visible = not modal.visible


func _initialize() -> void:
	run.call_deferred()


func check(ok: bool, message: String) -> void:
	if not ok:
		failed = true
		push_error(message)


func run() -> void:
	var path := "user://bindings-test-%d.json" % OS.get_process_id()
	var service := Bindings.new(path)
	var view = load("res://ui/screens/main_menu/options_view.tscn").instantiate()
	root.add_child(view)
	view.show()
	view.controls.bindings = service
	view.controls.refresh()
	var navigation := Bindings.MenuStick.new()
	var stick := InputEventJoypadMotion.new()
	stick.axis = JOY_AXIS_LEFT_Y
	stick.axis_value = 0.9
	var direction := navigation.translate(stick)
	check(direction is InputEventJoypadButton and direction.button_index == JOY_BUTTON_DPAD_DOWN, "Stick navigation")
	check(navigation.translate(stick) == stick, "No repeated stick presses")
	var shoulder := InputEventJoypadButton.new()
	shoulder.pressed = true
	shoulder.button_index = JOY_BUTTON_RIGHT_SHOULDER
	root.push_input(shoulder, true)
	check(view.controls.visible, "RB opens Controls")
	shoulder.button_index = JOY_BUTTON_LEFT_SHOULDER
	root.push_input(shoulder, true)
	check(not view.controls.visible, "LB returns to General")
	shoulder.button_index = JOY_BUTTON_RIGHT_SHOULDER
	root.push_input(shoulder, true)
	await process_frame
	await process_frame
	var controls = view.controls
	check(controls.transmission.has_focus(), "Transmission focused")
	check(not service.automatic_transmission, "Manual default")
	controls.transmission.pressed.emit()
	check(service.automatic_transmission, "Automatic selected")
	for fraction in [0.25, 0.75]:
		var click := InputEventMouseButton.new()
		click.button_index = MOUSE_BUTTON_LEFT
		click.position = controls.transmission.global_position + controls.transmission.size * Vector2(fraction, 0.5)
		for pressed in [true, false]:
			click.pressed = pressed
			root.push_input(click, true)
		check(service.automatic_transmission == (fraction > 0.5), "Mouse segment")
	controls.keys[0].grab_focus()
	for action in service.input_profile.action_definitions:
		if service.binding(action, false):
			check(service.binding(action, true) != null, "Missing keyboard binding: " + action)
	check(service.binding(Bindings.WORKSHOP_WHEELS, true).physical_keycode == KEY_PAGEUP, "Workshop wheels")
	check(service.binding(Bindings.WORKSHOP_REPAIRS, true).physical_keycode == KEY_PAGEDOWN, "Workshop repairs")
	check(service.binding(Bindings.WORKSHOP_QUICK_REPAIR, true).physical_keycode == KEY_X, "Workshop quick repair")
	var camera := Bindings.TOGGLE_CAMERA
	var rescue := Bindings.RESET_VEHICLE
	var y := InputEventJoypadButton.new()
	y.button_index = JOY_BUTTON_Y
	y.pressed = true
	var b := InputEventJoypadButton.new()
	b.button_index = JOY_BUTTON_B
	b.pressed = true
	check(y.is_action_pressed(camera) and b.is_action_pressed(rescue), "Y camera, B rescue")
	check(not b.is_action_pressed(Bindings.UI_BACK_TO_MENU), "B does not pause")
	var index: int = controls.labels.keys().find(camera)
	check(controls.pads[index].icon != null, "Xbox image loaded")
	controls.pads[index].grab_focus()
	var accept := InputEventJoypadButton.new()
	accept.button_index = JOY_BUTTON_A
	accept.pressed = true
	root.push_input(accept, true)
	accept.pressed = false
	root.push_input(accept, true)
	check(controls.pending == camera, "Xbox A starts capture")
	root.push_input(b, true)
	check(controls.swap_target == rescue and b.is_action_pressed(rescue), "Conflict waits for confirmation")
	controls.reset.pressed.emit()
	check(b.is_action_pressed(camera) and y.is_action_pressed(rescue), "Confirmed swap")
	var key := InputEventKey.new()
	key.physical_keycode = KEY_V
	key.keycode = KEY_V
	key.pressed = true
	controls.keys[index].pressed.emit()
	root.push_input(key, true)
	check(key.is_action_pressed(camera), "Key capture")
	var axis := InputEventJoypadMotion.new()
	axis.axis = JOY_AXIS_RIGHT_Y
	axis.axis_value = -0.9
	check(service.rebind(Bindings.CLUTCH, axis) == "", "Axis capture")
	service.free()
	service = Bindings.new(path)
	check(service.automatic_transmission, "Automatic persisted")
	controls.bindings = service
	check(key.is_action_pressed(camera) and b.is_action_pressed(camera), "Both devices survive reload")
	check(service.binding(Bindings.CLUTCH, false) != null and service.binding(Bindings.CLUTCH, false).axis_value == -1, "Signed axis survives reload")
	check(service.restore_defaults() == "" and y.is_action_pressed(camera), "Restore defaults")
	check(service.automatic_transmission, "Restore keeps mode")
	service.free()
	view.free()
	for value in ["", ', "automatic_transmission": "false"']:
		var file := FileAccess.open(path, FileAccess.WRITE)
		file.store_string('{"schema_version":1,"actions":{}' + value + '}')
		file.close()
		service = Bindings.new(path)
		check(not service.automatic_transmission, "Legacy or invalid preference")
		service.free()
	service = Bindings.new(path + "/invalid.json")
	check(service.set_automatic_transmission(true) == "error" and not service.automatic_transmission, "Failed write preserves mode")
	service.free()
	var controller := TestController.new()
	root.add_child(controller)
	var car := RallyEscortVehicle.new()
	controller.vehicle = car
	var pause_menu := TestPause.new()
	root.add_child(pause_menu)
	var received := []
	controller.camera_mode_toggle_requested.connect(func(): received.append("camera"))
	controller.vehicle_reset_requested.connect(func(): received.append("reset"))
	root.push_input(y, true)
	root.push_input(b, true)
	check(received == ["camera"], "B press alone cannot rescue")
	controller._tick_reset(0.75, true)
	check(is_equal_approx(controller._reset_indicator.progress, 0.5), "Halfway indicator")
	b.pressed = false
	root.push_input(b, true)
	b.pressed = true
	check(not controller._reset_indicator.visible and received.size() == 1, "Release cancels")
	root.push_input(b, true)
	controller._tick_reset(0.8, true)
	paused = true
	paused = false
	check(not controller._reset_indicator.visible, "Pausing cancels rescue")
	root.push_input(b, true)
	controller._tick_reset(1.49, true)
	check(received.size() == 1, "No early rescue")
	controller._tick_reset(0.01, true)
	check(received == ["camera", "reset"], "Controller dispatch")
	check(pause_menu.toggles == 0, "B never opens pause")
	var start := InputEventJoypadButton.new()
	start.button_index = JOY_BUTTON_START
	start.pressed = true
	root.push_input(start, true)
	root.push_input(b, true)
	check(pause_menu.toggles == 2 and received.size() == 2, "B closes pause without resetting")
	pause_menu.free()
	controller.free()
	car.free()
	await create_timer(0.25).timeout
	DirAccess.remove_absolute(path)
	if not failed:
		print("CONTROL BINDINGS PASSED")
	quit(1 if failed else 0)
