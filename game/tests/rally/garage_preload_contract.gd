extends SceneTree

func _initialize() -> void:
	call_deferred("run")


func run() -> void:
	var scene = load("res://scenes/rally/rally_proving_ground.tscn").instantiate()
	root.add_child(scene)
	current_scene = scene
	var vehicle = scene.get_node("FordEscortRS2000")
	for i in 120:
		await physics_frame
		if vehicle.simulation != null and not vehicle.simulation.domains.is_empty():
			break
	var model = vehicle.simulation.powertrain_model
	assert(model.rear_differential_preload_nm == 15.0)
	vehicle.simulation.use_open_differential_default()
	var panel = load("res://scenes/rally/rally_garage_panel.tscn").instantiate()
	panel.vehicle = vehicle
	scene.add_child(panel)
	panel.open_garage_for_event({})
	panel._set_page(2)
	var path := RallySetupCatalog.PRELOAD_PATH
	var row = panel._powertrain_tab._sliders[path]
	assert(not row.is_visible_in_tree())
	panel._update_value("garage.lsd", 1.0)
	await process_frame
	assert(row.is_visible_in_tree() and row.slider.value == 15.0)
	for key in [RallySetupCatalog.POWER_RAMP_PATH, RallySetupCatalog.COAST_RAMP_PATH]:
		var ramp = panel._powertrain_tab._sliders[key]
		panel.selected_field_path = key
		ramp.slider.value = ramp.slider.min_value
		assert(ramp.value_label.text == "90°" and panel.draft_values[key] == 90.0)
		assert(model.get("rear_differential_" + key.get_slice(".", 2)) == 90.0)
		ramp.plus_button.pressed.emit()
		assert(ramp.get_value() == 85.0)
		panel._adjust_selected(1.0)
		assert(ramp.get_value() == 80.0)
		ramp.slider.value = ramp.slider.max_value
		assert(ramp.value_label.text == "30°" and panel.draft_values[key] == 30.0)
		assert(model.get("rear_differential_" + key.get_slice(".", 2)) == 30.0)
	row.slider.value = 35.0
	panel._select_lsd_preset(3)
	assert(panel._powertrain_tab._sliders[RallySetupCatalog.POWER_RAMP_PATH].get_value() == 50.0)
	assert(panel._powertrain_tab._sliders[RallySetupCatalog.COAST_RAMP_PATH].get_value() == 85.0)
	await process_frame
	assert(panel.draft_values[path] == 35.0)
	assert(row.value_label.text.contains("35 Nm"))
	panel.close_garage(true)
	assert(model.rear_differential_preload_nm == 35.0)
	assert(model.rear_differential_coast_ramp_angle_deg == 85.0)
	panel.open_garage_for_event({})
	assert(panel.draft_values[path] == 35.0)
	panel.close_garage(false)
	var old_setup = vehicle.get_setup_snapshot()
	old_setup.erase(path)
	assert(vehicle.apply_setup_snapshot(old_setup).ok)
	assert(model.rear_differential_preload_nm == 15.0)
	for player in root.find_children("*", "AudioStreamPlayer", true, false):
		player.stop()
	scene.queue_free()
	await create_timer(0.2).timeout
	print("GARAGE_PRELOAD PASS")
	quit()
