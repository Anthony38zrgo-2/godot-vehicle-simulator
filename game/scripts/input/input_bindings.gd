extends Node

signal transmission_selected(enabled: bool)

const INPUT_PROFILE_PATH := "res://data/input/input_profile.json"

const THROTTLE := "Throttle"
const BRAKES := "Brakes"
const STEER_LEFT := "Steer Left"
const STEER_RIGHT := "Steer Right"
const HANDBRAKE := "Handbrake"
const CLUTCH := "Clutch"
const SHIFT_UP := "Shift Up"
const SHIFT_DOWN := "Shift Down"
const TOGGLE_HEADLIGHTS := "Toggle Headlights"
const TOGGLE_TRANSMISSION := "Toggle Transmission"
const TOGGLE_TRACTION_CONTROL := "Toggle Traction Control"
const AID_1 := "aid_1"
const AID_2 := "aid_2"
const AID_3 := "aid_3"
const AID_4 := "aid_4"
const AID_5 := "aid_5"
const UI_BACK_TO_MENU := "ui_back_to_menu"
const SHOW_DEBUG := "ShowDebug"
const DEBUG_NEXT := "DebugNext"
const DEBUG_PREVIOUS := "DebugPrevious"
const RESET_VEHICLE := "Reset Vehicle"
const LOOK_LEFT := "Look Left"
const LOOK_RIGHT := "Look Right"
const TOGGLE_CAMERA := "Toggle Camera"
const TOGGLE_GARAGE := "Toggle Garage"
const PIT_FIELD_UP := "Pit Field Up"
const PIT_FIELD_DOWN := "Pit Field Down"
const PIT_VALUE_LEFT := "Pit Value Left"
const PIT_VALUE_RIGHT := "Pit Value Right"
const PIT_CONFIRM := "Pit Confirm"
const PIT_TOGGLE_MENU := "Pit Toggle Menu"

const WORKSHOP_WHEELS := "Workshop Wheels"
const WORKSHOP_REPAIRS := "Workshop Repairs"
const WORKSHOP_QUICK_REPAIR := "Workshop Quick Repair"

const DEFAULT_AUTOMATIC_TRANSMISSION := false
const USER_PATH := "user://input_bindings.json"

var input_profile: InputProfile
var _base: Dictionary
var _changes: Dictionary = {}
var automatic_transmission := DEFAULT_AUTOMATIC_TRANSMISSION
var _path: String
var _contexts := {}
var hold_seconds := {}
var reserved_actions: Array[String] = []


func _init(path := USER_PATH) -> void:
	_path = path
	var source: Variant = JSON.parse_string(FileAccess.get_file_as_string(INPUT_PROFILE_PATH))
	if not source is Dictionary or source.get("schema_version") != 1 or not source.get("actions") is Array:
		_apply(InputProfile.load_from_path(INPUT_PROFILE_PATH))
		return
	_base = source
	# Keep menu navigation available even after rebinding all driving buttons.
	for action in _base.get("menu_buttons", {}):
		var button := InputEventJoypadButton.new()
		button.button_index = int(_base.menu_buttons[action])
		button.device = -1
		if InputMap.has_action(action) and not InputMap.action_has_event(action, button):
			InputMap.action_add_event(action, button)
	for action in _base.actions:
		_contexts[action.name] = action.get("context", "driving")
		var activation: Variant = action.get("gamepad_activation", {})
		if activation is Dictionary and activation.get("type") == "hold":
			hold_seconds[action.name] = clampf(float(activation.get("seconds", 1.5)), 0.1, 10.0)
		if action.get("reserved", false):
			reserved_actions.append(action.name)
	if FileAccess.file_exists(path):
		var saved: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
		if saved is Dictionary and saved.get("schema_version") == 1 and saved.get("actions") is Dictionary:
			_changes = saved.actions
			if saved.get("automatic_transmission") is bool:
				automatic_transmission = saved.automatic_transmission
	var candidate := _profile_with(_changes)
	if candidate == null:
		push_warning("Invalid control overrides. Using default bindings.")
		_changes = {}
		candidate = InputProfile.load_from_path(INPUT_PROFILE_PATH)
	_apply(candidate)


func _apply(profile: InputProfile) -> void:
	input_profile = profile
	for rejection_message in input_profile.errors:
		push_error("Input profile rejected an entry: " + rejection_message)
	for action_name in input_profile.action_definitions:
		var definition: Dictionary = input_profile.action_definitions[action_name]
		_register(action_name, float(definition["deadzone"]), definition["events"])


# Convert stick movement to a single press until it returns to neutral.
class MenuStick:
	var directions := [0, 0]

	func translate(event: InputEvent) -> InputEvent:
		if not event is InputEventJoypadMotion or event.axis not in [JOY_AXIS_LEFT_X, JOY_AXIS_LEFT_Y]:
			return event
		var axis: int = event.axis
		if absf(event.axis_value) < 0.35:
			directions[axis] = 0
		var direction := int(signf(event.axis_value))
		if absf(event.axis_value) < 0.65 or directions[axis] == direction:
			return event
		directions[axis] = direction
		var button := InputEventJoypadButton.new()
		button.device = event.device
		if axis == JOY_AXIS_LEFT_X:
			button.button_index = JOY_BUTTON_DPAD_RIGHT if direction > 0 else JOY_BUTTON_DPAD_LEFT
		else:
			button.button_index = JOY_BUTTON_DPAD_DOWN if direction > 0 else JOY_BUTTON_DPAD_UP
		button.pressed = true
		return button


func _register(action: String, deadzone: float, events: Array) -> void:
	if InputMap.has_action(action):
		InputMap.erase_action(action)
	InputMap.add_action(action, deadzone)
	for input_event in events:
		InputMap.action_add_event(action, input_event)


# Overrides replace only the selected device, retaining all other profile settings.
func _profile_with(changes: Dictionary) -> InputProfile:
	var document := _base.duplicate(true)
	var seen := {}
	for action in document.actions:
		var slots: Variant = changes.get(action.name, {})
		if not slots is Dictionary:
			return null
		for device in slots:
			var entry: Variant = slots[device]
			if entry == null and device == "gamepad":
				pass # Moving a button to a previously unbound gamepad slot.
			elif not entry is Dictionary or not entry.get("type") is String:
				return null
			elif device != _device(entry) or not _valid_entry(entry):
				return null
			action.events = action.events.filter(func(e): return _device(e) != device)
			if entry != null:
				action.events.append(entry)
		for event in action.events:
			var id := str(_contexts[action.name]) + JSON.stringify(event)
			if seen.has(id):
				return null
			seen[id] = true
	var profile := InputProfile.new()
	profile.parse_json_text(JSON.stringify(document))
	return profile if profile.is_valid() else null


func _valid_entry(entry: Dictionary) -> bool:
	match entry.type:
		"physical_key":
			return entry.size() == 2 and _index(entry.get("physical_keycode")) and entry.physical_keycode > 0
		"gamepad_button":
			return entry.size() == 2 and _index(entry.get("button_index"))
		"gamepad_axis":
			return entry.size() == 3 and _index(entry.get("axis")) and entry.get("axis_value") in [-1.0, 1.0]
	return false


func _index(value: Variant) -> bool:
	return (value is int or value is float) and value >= 0 and value == int(value)


func _device(entry: Dictionary) -> String:
	return "keyboard" if entry.type == "physical_key" else "gamepad"


func binding(action: String, keyboard: bool) -> InputEvent:
	for event in input_profile.get_action_events(action):
		if (event is InputEventKey) == keyboard:
			return event
	return null


func _encode(event: InputEvent) -> Variant:
	if event is InputEventKey:
		return {"type": "physical_key", "physical_keycode": event.physical_keycode}
	if event is InputEventJoypadButton:
		return {"type": "gamepad_button", "button_index": event.button_index}
	if event is InputEventJoypadMotion:
		return {"type": "gamepad_axis", "axis": event.axis, "axis_value": signf(event.axis_value)}
	return null


func rebind(action: String, event: InputEvent, swap_with := "") -> String:
	var entry: Variant = _encode(event)
	if not input_profile.has_registered_action(action) or entry == null:
		return "error"
	var changes := _changes.duplicate(true)
	var device := _device(entry)
	for other in input_profile.action_definitions:
		if _contexts[other] != _contexts[action]:
			continue
		var assigned := binding(other, device == "keyboard")
		if other == action or _encode(assigned) != entry:
			continue
		if other != swap_with:
			return other
		if not changes.has(other):
			changes[other] = {}
		changes[other][device] = _encode(binding(action, device == "keyboard"))
	if not changes.has(action):
		changes[action] = {}
	changes[action][device] = entry
	return _save(changes)


func restore_defaults() -> String:
	return _save({})


func set_automatic_transmission(enabled: bool) -> String:
	var result := _save(_changes, enabled)
	if result.is_empty():
		# A deliberate selection also overrides a temporary in-stage toggle.
		transmission_selected.emit(enabled)
	return result


func _save(changes: Dictionary, automatic := automatic_transmission) -> String:
	var candidate := _profile_with(changes)
	if candidate == null:
		return "error"
	var temp := _path + ".tmp"
	var file := FileAccess.open(temp, FileAccess.WRITE)
	if file == null:
		return "error"
	var ok := file.store_string(JSON.stringify({"schema_version": 1, "actions": changes, "automatic_transmission": automatic}, "  "))
	file.close()
	if not ok or DirAccess.rename_absolute(temp, _path) != OK:
		return "error"
	automatic_transmission = automatic
	_changes = changes
	_apply(candidate)
	return ""

# SDL can miss a Windows controller even while XInput reports a connected slot.
# Forward standard Godot events so menu focus, rebinding and pedal curves still apply.
const XINPUT_MASKS := [4096, 8192, 16384, 32768, 32, 0, 16, 64, 128, 256, 512, 1, 2, 4, 8]
const XINPUT_IDLE := [0, 0, 0, 0, 0, 0, 0]
var _xinput: Object
var _slot := -1
var _retry_ms := 0
var _previous := PackedInt32Array(XINPUT_IDLE)


signal pad_family_changed(family: String)
var pad_family := "xbox"
var _sdl: Object
var _sdl_active := false
var _sdl_scanning := false
var _native_id := -1


static func family_for_name(device_name: String, guid: String = "") -> String:
	var label := device_name.to_lower()
	var vendor := guid.substr(8, 4).to_lower() if guid.length() == 32 else ""
	if vendor == "4c05" or "playstation" in label or "dualshock" in label or "dualsense" in label or "ps4" in label or "ps5" in label:
		return "ps"
	if vendor == "7e05" or "nintendo" in label or "switch" in label or "joy-con" in label:
		return "switch"
	if vendor == "5e04" or "xbox" in label or "xinput" in label:
		return "xbox"
	return "generic"


func _set_family(value: String) -> void:
	if pad_family != value:
		pad_family = value
		pad_family_changed.emit(value)


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	if OS.get_name() != "Windows" or DisplayServer.get_name() == "headless":
		return
	if ClassDB.class_exists("RallyXInput"):
		_xinput = ClassDB.instantiate("RallyXInput")
	if ClassDB.class_exists("RallySdlPad"):
		_sdl = ClassDB.instantiate("RallySdlPad")


func _input(event: InputEvent) -> void:
	if _native_id < 0 or event.device == _native_id:
		return
	if (event is InputEventJoypadButton and event.pressed) or (event is InputEventJoypadMotion and absf(event.axis_value) > 0.5):
		_select_native(event.device)


func _select_native(id: int) -> void:
	_native_id = id
	_set_family(family_for_name(Input.get_joy_name(id), Input.get_joy_guid(id)))


func _process(_delta: float) -> void:
	if not get_window().has_focus():
		_release_slot()
		return
	var native := Input.get_connected_joypads()
	if not native.is_empty():
		_release_slot()
		if not native.has(_native_id):
			_select_native(native[0])
		return
	_native_id = -1
	if _slot < 0 and Time.get_ticks_msec() >= _retry_ms:
		_retry_ms = Time.get_ticks_msec() + 750
		if _xinput != null:
			for index in 4:
				if not _xinput.read_slot(index).is_empty():
					_release_slot()
					_slot = index
					_set_family("xbox")
					print("RALLY_XINPUT connected slot=", index)
					break
		if _slot < 0 and not _sdl_active and _sdl != null:
			_sdl_scanning = true
			var family: String = _sdl.discover()
			if not family.is_empty():
				_sdl_active = true
				_set_family(family)
				print("RALLY_SDL3 connected family=", family)
	if _slot < 0 and not _sdl_active:
		return
	var state: PackedInt32Array = _sdl.sample() if _sdl_active else _xinput.read_slot(_slot)
	if state.is_empty():
		_release_slot()
	elif state != _previous:
		_forward_state(state, _sdl_active)


func _release_slot() -> void:
	if _slot >= 0 or _sdl_active:
		_forward_state(PackedInt32Array(XINPUT_IDLE), _sdl_active)
		_slot = -1
		_sdl_active = false
		_retry_ms = 0
	if _sdl_scanning:
		_sdl.close()
		_sdl_scanning = false


func sdl_output() -> Object:
	return _sdl if _sdl_active else null


func _forward_xinput(state: PackedInt32Array) -> void:
	_forward_state(state, false)


func _forward_state(state: PackedInt32Array, sdl: bool) -> void:
	var old := _previous
	_previous = state
	for axis in 6:
		if state[axis + 1] == old[axis + 1]:
			continue
		var motion := InputEventJoypadMotion.new()
		motion.device = 0
		motion.axis = axis
		motion.axis_value = clampf(state[axis + 1] / (32767.0 if axis < 4 or sdl else 255.0), -1.0, 1.0)
		Input.parse_input_event(motion)
	for index in range(21 if sdl else XINPUT_MASKS.size()):
		var mask: int = (1 << index) if sdl else XINPUT_MASKS[index]
		if (state[0] ^ old[0]) & mask:
			var button := InputEventJoypadButton.new()
			button.device = 0
			button.button_index = index
			button.pressed = (state[0] & mask) != 0
			Input.parse_input_event(button)

func connected_pads() -> Array[int]:
	var pads := Input.get_connected_joypads()
	if pads.is_empty() and (_slot >= 0 or _sdl_active):
		pads.append(0)
	return pads
