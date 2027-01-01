extends SceneTree

func _initialize() -> void:
	call_deferred("_check")

func _check() -> void:
	var bindings = root.get_node("InputBindings")
	bindings._slot = 0
	bindings._forward_xinput(PackedInt32Array([4096, 26000, 0, 0, 0, 128, 230]))
	Input.flush_buffered_events()
	var ok := Input.is_action_pressed("ui_accept") and Input.get_action_strength("Throttle") > 0.85
	ok = ok and Input.get_action_strength("Brakes") > 0.4 and Input.get_action_strength("Steer Right") > 0.7
	ok = ok and Input.get_joy_axis(0, JOY_AXIS_LEFT_X) > 0.7 and bindings.connected_pads().has(0)
	bindings._release_slot()
	Input.flush_buffered_events()
	for action in ["Throttle", "Brakes", "Steer Right", "ui_accept"]:
		ok = ok and not Input.is_action_pressed(action)
	print("XINPUT CONTRACT ", "PASSED" if ok else "FAILED")
	quit(0 if ok else 1)
