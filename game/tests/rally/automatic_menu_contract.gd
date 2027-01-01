extends SceneTree


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	# Exercise the real autoload and menu without writing the player's controls.
	var bindings := root.get_node("InputBindings")
	var path := "user://automatic-menu-%d.json" % OS.get_process_id()
	bindings._path = path
	bindings.automatic_transmission = false
	var scene = preload("res://scenes/rally/rally_proving_ground.tscn").instantiate()
	root.add_child(scene)
	for i in 5:
		await physics_frame
	var car = scene.get_node("FordEscortRS2000")
	var pm = car.simulation.powertrain_model
	var menu = preload("res://ui/screens/main_menu/options_view.tscn").instantiate()
	root.add_child(menu)
	menu.show()
	menu._select_tab(1)
	paused = true
	var ok := true
	for enabled in [true, false, true]:
		menu.controls.transmission.pressed.emit()
		print("AUTO_MENU saved=", bindings.automatic_transmission, " car=", car.automatic_transmission, " box=", pm.automatic_transmission)
		if bindings.automatic_transmission != enabled or car.automatic_transmission != enabled or pm.automatic_transmission != enabled or car.driving_assistance_state.automatic_transmission != enabled:
			ok = false
	paused = false
	for i in 180:
		await physics_frame
	if car.current_gear != 1:
		ok = false
	print("AUTO_MENU gear=", car.current_gear, " ok=", ok)
	DirAccess.remove_absolute(path)
	menu.queue_free()
	scene.queue_free()
	quit(0 if ok else 1)
