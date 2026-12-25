extends SceneTree

var failed := false


func _initialize() -> void:
	run.call_deferred()


func check(ok: bool, label: String) -> void:
	if not ok:
		push_error(label)
		failed = true


func press(button: int) -> void:
	for state in [true, false]:
		var event := InputEventJoypadButton.new()
		event.button_index = button
		event.pressed = state
		root.push_input(event, true)


func run() -> void:
	var mixer = root.get_node("SoundSettings")
	mixer.path = "user://audio-test-%d.json" % OS.get_process_id()
	check(mixer.select_preset("original"), "Save original")
	check(mixer.channels.size() == 12 and mixer.levels.size() == 19, "12 channels, 19 gains")
	for id in mixer.channels:
		check(AudioServer.get_bus_index(mixer.channels[id].bus) >= 0, "Bus " + id)
		check(load(mixer.channels[id].sample) is AudioStream, "Sample " + id)
	for profile in mixer.presets:
		check(mixer.select_preset(profile), "Apply " + profile)
	for id in mixer.channels:
		if mixer.channels[id].vehicle:
			var source := AudioStreamPlayer3D.new()
			var router := preload("res://scripts/audio/vehicle_sound_routing.gd").new()
			router.route(source, "test_" + id, false, id)
			check(AudioServer.get_bus_send(AudioServer.get_bus_index(source.bus)) == mixer.channels[id].bus, "Route " + id)
			source.free()
	mixer.select_preset("original")
	var engine := AudioServer.get_bus_index("Mix_engine")
	check(AudioServer.get_bus_send(engine) == "Vehicle", "Vehicle master retained")
	mixer.change("engine", 0, 0)
	mixer.change("engine", 1, 50)
	mixer.reload_settings()
	mixer.set_camera(true)
	check(AudioServer.is_bus_mute(engine), "Bonnet muted")
	mixer.set_camera(false)
	check(not AudioServer.is_bus_mute(engine) and is_equal_approx(AudioServer.get_bus_volume_linear(engine), 0.5), "Chase level")
	var pause = load("res://scripts/rally/rally_pause_inventory.gd").new()
	root.add_child(pause)
	paused = true
	pause.modal.show()
	pause.options_button.pressed.emit()
	await process_frame
	await process_frame
	var sound = pause.options_view.sound
	check(not pause.modal.is_visible_in_tree() and sound.is_visible_in_tree(), "Standalone sound options")
	check(sound.preset.has_focus(), "Preset focus")
	check(sound.sliders.size() == 19, "Both camera columns populated")
	press(JOY_BUTTON_DPAD_DOWN)
	check(sound.sliders.master[0].has_focus(), "Navigate to master")
	sound.sliders.engine_bonnet[0].grab_focus()
	press(JOY_BUTTON_A)
	check(sound.sliders.engine_chase[0].has_focus(), "Switch column")
	press(JOY_BUTTON_DPAD_LEFT)
	check(mixer.levels.engine_chase < 50 and mixer.levels.engine_bonnet == 0, "Independent slider")
	var right := InputEventJoypadButton.new()
	right.button_index = JOY_BUTTON_DPAD_RIGHT
	right.pressed = true
	Input.parse_input_event(right)
	Input.flush_buffered_events()
	await create_timer(0.5).timeout
	right = right.duplicate()
	right.pressed = false
	Input.parse_input_event(right)
	Input.flush_buffered_events()
	check(mixer.levels.engine_chase > 50, "Held D-pad repeats")
	press(JOY_BUTTON_X)
	check(sound.player.playing, "Audition")
	press(JOY_BUTTON_Y)
	press(JOY_BUTTON_Y)
	check(mixer.preset == "original" and mixer.levels.engine_chase == 100, "Restore")
	press(JOY_BUTTON_B)
	check(paused and pause.modal.is_visible_in_tree() and pause.options_button.has_focus(), "Back to pause")
	pause.free()
	paused = false
	DirAccess.remove_absolute(mixer.path)
	await create_timer(0.3).timeout
	if not failed:
		print("SOUND SETTINGS PASSED")
	quit(1 if failed else 0)
