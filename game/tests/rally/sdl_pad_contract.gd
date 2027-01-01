extends SceneTree

class FakeSdl:
	var family := "ps"
	var state := PackedInt32Array([1, 26000, 0, 0, 0, 16000, 32767])
	var motors := Vector2.ZERO
	func discover(): return family
	func sample(): return state
	func close(): motors = Vector2.ZERO
	func rumble(low, high, _ms): motors = Vector2(low, high)

class FakeXbox:
	var connected := false
	func read_slot(slot):
		return PackedInt32Array([4096,0,0,0,0,0,255]) if connected and slot == 0 else PackedInt32Array()

var errors := 0
func check(ok: bool, label: String):
	if not ok:
		push_error(label)
		errors += 1

func _initialize():
	call_deferred("run")

func run():
	var bindings = root.get_node("InputBindings")
	bindings.set_process(false)
	var pad := FakeSdl.new()
	var xbox := FakeXbox.new()
	bindings._sdl = pad
	bindings._xinput = xbox
	var view = load("res://ui/screens/main_menu/controls_view.gd").new()
	root.add_child(view)
	for pair in [["DualSense Wireless Controller","ps"],["Nintendo Switch Pro Controller","switch"],["XInput Controller","xbox"],["USB Gamepad","generic"]]:
		check(bindings.family_for_name(pair[0]) == pair[1], pair[0])
	bindings._process(0.016)
	Input.flush_buffered_events()
	check(bindings.pad_family == "ps" and bindings.sdl_output() == pad, "discovery")
	check(Input.is_action_pressed("ui_accept") and Input.get_action_strength("Throttle") > 0.95, "button and trigger")
	check(Input.get_action_strength("Steer Right") > 0.6, "stick")
	var up = view.pads[view.labels.keys().find("Shift Up")]
	var gas = view.pads[view.labels.keys().find("Throttle")]
	check(up.tooltip_text == "Cross" and gas.tooltip_text == "R2", "PS icons")
	var h = load("res://scripts/input/longitudinal_trigger_haptics.gd").new()
	h.set_sdl_output(pad)
	h.apply_to_hardware({"mode":h.resolve_active_mode({})},0,0.016,Vector2(0.5,0.25))
	check(pad.motors == Vector2(0.5,0.25), "dual rumble")
	var saved = pad.state
	pad.state = PackedInt32Array()
	bindings._process(0.016)
	Input.flush_buffered_events()
	check(pad.motors == Vector2.ZERO and not Input.is_action_pressed("ui_accept") and Input.get_action_strength("Throttle")==0.0, "disconnect")
	pad.family = "switch"
	pad.state = saved
	bindings._process(0.016)
	check(up.tooltip_text == "B" and gas.tooltip_text == "ZR", "Switch icons")
	xbox.connected = true
	bindings._retry_ms = 0
	bindings._process(0.016)
	check(bindings._slot == 0 and bindings.sdl_output() == null and bindings.pad_family == "xbox" and up.icon != null,"Xbox priority")
	bindings._release_slot()
	print("SDL PAD CONTRACT errors=",errors)
	quit(errors)
