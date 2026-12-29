extends SceneTree

var failed := false


func _initialize() -> void:
	run.call_deferred()


func check(ok: bool, label: String) -> void:
	if not ok:
		failed = true
		push_error(label)


func tap(key: int) -> void:
	for state in [true, false]:
		var event := InputEventJoypadButton.new()
		event.button_index = key
		event.pressed = state
		root.push_input(event, true)


func run() -> void:
	var scene = load("res://scenes/rally/rally_proving_ground.tscn").instantiate()
	root.add_child(scene)
	current_scene = scene
	await physics_frame
	var garage = load("res://scenes/rally/rally_garage_panel.tscn").instantiate()
	garage.vehicle = scene.get_node("FordEscortRS2000")
	scene.add_child(garage)
	garage.open_garage()
	await process_frame
	var copy := garage.get_node("GlassBackdropCopy") as BackBufferCopy
	check(copy.is_visible_in_tree(), "Garage glass captures the backdrop while open")
	check(garage._tab_bar.get_tab_button(0).has_focus(), "Initial garage focus")
	tap(JOY_BUTTON_DPAD_UP)
	check(garage._profile_btn.has_focus(), "Profile selector")
	tap(JOY_BUTTON_A)
	check(garage.profile_dropdown_open, "Profile opened")
	tap(JOY_BUTTON_B)
	check(not garage.profile_dropdown_open and garage.visible, "Back closes only the profile list")
	tap(JOY_BUTTON_DPAD_DOWN)
	tap(JOY_BUTTON_DPAD_RIGHT)
	check(garage.page == 1, "Stage to chassis with D-pad")
	tap(JOY_BUTTON_A)
	check(garage.selected_field_path == "garage.brake_force_step", "Chassis starts at brakes")
	tap(JOY_BUTTON_RIGHT_SHOULDER)
	check(garage.page == 2 and garage._suspension_tab._tuning.size() == 10, "Suspension tab")
	check(garage.selected_field_path == "garage.rear_height", "Rear ride height")
	tap(JOY_BUTTON_DPAD_RIGHT)
	check(garage.draft_values.get("garage.rear_height") == 4.0, "Raise rear independently")
	for i in 5:
		tap(JOY_BUTTON_DPAD_DOWN)
	check(garage.selected_field_path == "garage.front_height", "Switch axle")
	for i in 4:
		tap(JOY_BUTTON_DPAD_DOWN)
	check(garage.selected_field_path == "garage.front_arb", "Select front ARB")
	var original: float = garage.draft_values["garage.front_arb"]
	tap(JOY_BUTTON_DPAD_RIGHT if original > 1 else JOY_BUTTON_DPAD_LEFT)
	check(garage.draft_values["garage.front_arb"] != original, "Change ARB")
	tap(JOY_BUTTON_X)
	check(garage.draft_values["garage.front_arb"] == original, "Restore ARB")
	tap(JOY_BUTTON_LEFT_SHOULDER)
	check(garage.draft_values.get("garage.rear_height") == 4.0, "Changing tabs preserves tuning")
	tap(JOY_BUTTON_RIGHT_SHOULDER)
	for i in 10:
		tap(JOY_BUTTON_DPAD_DOWN)
	check(garage.selected_field_path == "reset", "Reach suspension reset")
	tap(JOY_BUTTON_A)
	check(not RallySetupCatalog.custom_suspension(garage.draft_values), "Clear overrides")
	tap(JOY_BUTTON_RIGHT_SHOULDER)
	check(garage.page == 3 and garage.selected_field_path == "powertrain.final_drive", "Drivetrain")
	tap(JOY_BUTTON_RIGHT_SHOULDER)
	check(garage.page == 4 and garage.selected_field_path == "fuel.initial_kg", "Strategy")
	for i in garage._active_nav_paths().size():
		tap(JOY_BUTTON_DPAD_DOWN)
	check(garage.apply_button.has_focus(), "Reach garage footer")
	tap(JOY_BUTTON_DPAD_LEFT)
	check(garage.reset_button.has_focus(), "Reach stock reset")
	garage.close_garage(false, true)
	await create_timer(0.4).timeout
	check(not copy.is_visible_in_tree(), "Garage stops capturing after close")
	if not failed:
		print("GARAGE GAMEPAD PASSED")
	quit(1 if failed else 0)
