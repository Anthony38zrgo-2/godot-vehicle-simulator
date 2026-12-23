extends SceneTree

class Event extends RallyEventManager:
	func save() -> bool:
		return true


func _initialize():
	call_deferred("run")


func run():
	var session = load("res://scenes/rally/cdi_stage1.tscn").instantiate()
	var event := Event.new()
	if not event.begin_event({"event_path":"res://data/competition/events/cdi_rally.json","save_path":"","seed":42,"start_stage_id":"cdi_stage1"}):
		push_error(event.error)
		quit(1)
		return
	session.begin_event_session(event,"cdi_stage1")
	root.add_child(session)
	current_scene = session
	for i in 900:
		await process_frame
		if session.session_ready:
			break
	var screen = root.find_child("RallyTireStrategyScreen", true, false)
	if not screen:
		push_error("missing strategy")
		quit(1)
		return
	screen._set_spare_count(1)
	screen._btn_primary.pressed.emit()
	for i in 8:
		await process_frame
	var garage = session.garage_panel
	if not garage.visible or not garage.mandatory_confirmation:
		push_error("Expected mandatory garage before clicking Back to Tires")
		quit(1)
		return

	var pos = garage.cancel_button.get_global_rect().get_center()
	for down in [true, false]:
		var click = InputEventMouseButton.new()
		click.button_index = MOUSE_BUTTON_LEFT
		click.position = pos
		click.global_position = pos
		click.pressed = down
		root.push_input(click, true)
		await process_frame
	for i in 10:
		await process_frame

	screen = root.find_child("RallyTireStrategyScreen", true, false)
	if screen == null or screen.carried_spares_count != 1 or not paused:
		push_error("back failed")
		quit(1)
		return
	screen._btn_primary.pressed.emit()
	for i in 8:
		await process_frame
	if not garage.visible or not session.awaiting_setup or not paused:
		push_error("Expected mandatory garage after reconfirming tires")
		quit(1)
		return
	print("GARAGE_BACK_TO_TIRES PASS")
	quit()
