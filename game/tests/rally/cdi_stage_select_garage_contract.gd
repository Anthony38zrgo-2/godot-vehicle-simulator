extends SceneTree

const FRONT_DUCT := "garage.front_brake_duct"
const REAR_DUCT := "garage.rear_brake_duct"


func _initialize() -> void:
	call_deferred("_verify")


func _require(ok: bool, message: String) -> bool:
	if not ok:
		push_error(message)
		quit(1)
	return ok


func _verify() -> void:
	preload("res://scripts/ui/services/ui_localization_service.gd").set_locale("es", false)
	var menu := (load("res://scenes/rally/rally_maniac_menu.tscn") as PackedScene).instantiate() as RallyManiacMenu
	root.add_child(menu)
	current_scene = menu
	if not _require(menu.current_screen == "menu" and menu.btn_race != null,
			"CDI did not start on the Rally Inca main menu"):
		return
	menu.btn_race.pressed.emit()
	if not _require(menu.current_screen == "cdi_day_intro", "CDI Race did not open the day intro"):
		return
	var skip := InputEventKey.new()
	skip.keycode = KEY_SPACE
	skip.pressed = true
	Input.parse_input_event(skip)
	await process_frame
	await process_frame
	var release := InputEventKey.new()
	release.keycode = KEY_SPACE
	Input.parse_input_event(release)
	await process_frame
	if not _require(menu.current_screen == "stage_select" and menu.stage_buttons.size() == 8,
			"Skipping the CDI intro did not open eight stages"):
		return
	for i in range(8):
		var stage_id := "cdi_stage%d" % (i + 1)
		menu.stage_buttons[i].pressed.emit()
		if not _require(menu.selected_stage_id == stage_id and menu.current_screen == "car_select"
				and not (menu.stage_routes_cache.get(stage_id) as PackedVector2Array).is_empty(),
				"Stage card did not load its route and open car selection"):
			return
		menu.btn_car_back.pressed.emit()
		if not _require(menu.current_screen == "stage_select" and menu.selected_stage_id == stage_id,
				"Back did not return to the chosen stage"):
			return
	menu.stage_buttons[2].pressed.emit()
	menu.btn_car_confirm.pressed.emit()
	if not _require(menu.current_screen == "weather_select", "Car confirmation did not open weather"):
		return
	menu.btn_weather_confirm.pressed.emit()
	var session: RallyRussiaStageSession
	var strategy: RallyTireStrategyScreen
	for i in range(1800):
		await process_frame
		session = current_scene as RallyRussiaStageSession
		if session != null:
			strategy = session.find_child("RallyTireStrategyScreen", true, false) as RallyTireStrategyScreen
			if strategy != null:
				break
	if not _require(session != null and session.session_track_id == "cdi_stage3"
			and session.stage_place == "Chinchán Asfalto"
			and session.event_manager.stage_order == ["cdi_stage3", "cdi_stage4", "cdi_stage5", "cdi_stage6", "cdi_stage7", "cdi_stage8"]
			and strategy != null and paused and not session.garage_panel.visible,
			"Launching from SS03 did not reach the tire strategy"):
		return
	var expected_cids := ["gravel_normal", "asphalt_dry"]
	if not _require(strategy.allowed_compounds == expected_cids
			and strategy.mounted_compounds.count("asphalt_dry") == 4
			and strategy.service_extra_compounds.count("gravel_normal") == 5
			and strategy.service_extra_compounds.count("asphalt_dry") == 1
			and strategy.spare_compounds == expected_cids,
			"SS03 must default to balanced with asphalt mounted"):
		return
	for step in [[JOY_BUTTON_DPAD_UP, 7], [JOY_BUTTON_DPAD_DOWN, 6], [JOY_BUTTON_DPAD_DOWN, 5]]:
		var event := InputEventJoypadButton.new()
		event.button_index = step[0]
		event.pressed = true
		strategy._input(event)
		var total := strategy.mounted_compounds + strategy.service_extra_compounds + strategy.spare_compounds
		var gravel := int(step[1])
		if not _require(total.count("gravel_normal") == gravel and total.count("asphalt_dry") == 12 - gravel,
				"Invalid CDI tire distribution"):
			return
	if not _require(strategy.spare_compounds.count("asphalt_dry") == 2, "Asphalt plan needs two asphalt spares"):
		return
	strategy._on_confirm()
	for i in range(180):
		await process_frame
		if session.garage_panel.visible:
			break
	var garage := session.garage_panel as RallyGaragePanel
	if not _require(garage.visible and session.awaiting_setup and session.vehicle.freeze and garage.page == 0,
			"Tire confirmation did not open the garage on the stage tab"):
		return
	if not _require(session.vehicle.tire_inventory.total_count() == 12
			and RallyTireInventory.new().restore(session.vehicle.tire_inventory.snapshot()),
			"CDI inventory must restore all twelve tires"):
		return
	if not _require(garage._available_compound_ids() == expected_cids
			and garage._compound_label("gravel_normal") == "Grava"
			and garage._compound_label("gravel_normal", true) == "GRAVA"
			and garage._compound_label("asphalt_dry") == "Asfalto"
			and garage._compound_label("asphalt_dry", true) == "ASFALTO"
			and RallyTireCompound.compound_label("gravel_normal") == "Grava-Seco",
			"CDI garage must restrict and rename compounds without altering global catalog"):
		return
	garage._set_page(4)
	var spare_ids := garage.draft_spare_ids.duplicate()
	garage._unload_spare_slot(1)
	garage._unload_spare_slot(0)
	if not _require(garage.draft_stock_ids.size() == 8 and "stock:7" in garage._page_field_paths
			and garage._strategy_board._slot_for("stock", 7).visible
			and garage.perform_pool_drop(spare_ids[0], "spare", 0)
			and garage.perform_pool_drop(spare_ids[1], "spare", 1)
			and garage.draft_spare_ids == spare_ids, "All eight reserve tires must be accessible"):
		return
	garage._set_page(1)
	if not _require(FRONT_DUCT in garage._page_field_paths and REAR_DUCT in garage._page_field_paths,
			"Chassis tab must expose both duct controls"):
		return
	var thermal := session.vehicle.simulation.thermal_model as VehicleThermalModel
	var front_opening := float(thermal.brake_thermal_config.front_duct.opening)
	var rear_opening := float(thermal.brake_thermal_config.rear_duct.opening)
	garage._update_value(FRONT_DUCT, 0.0)
	garage._update_value(REAR_DUCT, 0.0)
	var front_closed := float(thermal._brake_heat_losses(0, 400.0, 30.0, 20.0).cooling_w)
	var rear_closed := float(thermal._brake_heat_losses(2, 400.0, 30.0, 20.0).cooling_w)
	garage._update_value(FRONT_DUCT, 3.0)
	if not _require(float(thermal._brake_heat_losses(0, 400.0, 30.0, 20.0).cooling_w) > front_closed
			and is_equal_approx(float(thermal._brake_heat_losses(2, 400.0, 30.0, 20.0).cooling_w), rear_closed),
			"Front duct must cool the front brakes independently"):
		return
	garage._update_value(REAR_DUCT, 2.0)
	if not _require(float(thermal._brake_heat_losses(2, 400.0, 30.0, 20.0).cooling_w) > rear_closed,
			"Rear duct must cool the rear brakes"):
		return
	garage.close_garage(true)
	var setup: Dictionary = session.event_manager.setup_values
	if not _require(not session.awaiting_setup and session.event_manager.get_pending_window().is_empty()
			and is_equal_approx(float(setup.get(FRONT_DUCT, 0.0)), 3.0)
			and is_equal_approx(float(setup.get(REAR_DUCT, 0.0)), 2.0),
			"Confirmed duct openings did not persist with the event setup"):
		return
	var legacy_setup := setup.duplicate()
	legacy_setup.erase(FRONT_DUCT)
	legacy_setup.erase(REAR_DUCT)
	if not _require(bool(session.vehicle.apply_setup_values(legacy_setup).get("ok", false))
			and is_equal_approx(float(thermal.brake_thermal_config.front_duct.opening), front_opening)
			and is_equal_approx(float(thermal.brake_thermal_config.rear_duct.opening), rear_opening),
			"An older setup without ducts must use stock openings"):
		return
	print("CDI_STAGE_SELECT_AND_GARAGE_OK")
	var music := root.get_node_or_null("RallyMusic")
	if music != null:
		music.call("on_start_rally")
	session.queue_free()
	await create_timer(0.2).timeout
	quit()
