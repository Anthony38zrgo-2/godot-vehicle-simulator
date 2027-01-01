extends SceneTree

const View := preload("res://scripts/rally/rally_tire_3d_view.gd")

func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var car = preload("res://scenes/rally/ford_escort_rs2000_1971.tscn").instantiate()
	root.add_child(car)
	await physics_frame
	car.freeze = true
	car.ensure_tire_inventory()
	var inventory = car.tire_inventory
	for i in 4:
		inventory.service_stock.append(inventory.item("gravel_wet", {}))
	var garage = preload("res://scripts/rally/rally_garage_panel.gd").new()
	garage.vehicle = car
	garage._sync_draft_pool_from_inventory()
	var strategy = preload("res://scripts/rally/rally_tire_strategy_screen.gd").new()
	strategy.vehicle = car
	strategy.allowed_compounds = ["gravel_normal", "gravel_wet"]
	var pool := RallyGarageStrategyBoard.new()
	pool.garage = garage
	var plan := RallyStrategyScreen3DBoard.new()
	plan.screen = strategy
	for board in [pool, plan]:
		root.add_child(board)
		if board == pool:
			pool.sync_from_garage()
			pool._active_drag_tire_id = garage.draft_mounted_ids[0]
			pool._refresh_all_highlights()
		else:
			plan.sync_from_screen()
			plan._drag_type = "strategy_pool_slot"
			plan._drag_src_kind = "mounted"
			plan._drag_src_index = 0
			plan._refresh_highlights()
		var source = board._mounted_slots[0]
		var target = board._mounted_slots[1]
		target._hovered = true
		target.refresh_visual_style()
		var frame = source.panel_bg.get_node("TireHighlight")
		var dst = target.panel_bg.get_node("TireHighlight")
		assert(frame.state == "held" and dst.state == "target")
		assert(frame.mouse_filter == Control.MOUSE_FILTER_IGNORE)
		assert(View.get_world(source.wheel_view).get_node("Rim").light_energy > 0.4)
		assert(source.wheel_view.modulate == Color.WHITE)
		await create_timer(0.18).timeout
		if DisplayServer.get_name() != "headless" and "--capture" in OS.get_cmdline_user_args():
			await RenderingServer.frame_post_draw
			root.get_texture().get_image().save_png(OS.get_environment("TEMP") + ("/garage-light.png" if board == pool else "/strategy-light.png"))
		board.play_settle("mounted", 1)
		await create_timer(0.4).timeout
		assert(not View.get_pivot(target.wheel_view).get_node("CompoundRing").material_override.emission_enabled)
		assert(View.get_pivot(target.wheel_view).rotation.is_equal_approx(target.base_model_rotation))
		assert(View.get_viewport(target.wheel_view).render_target_update_mode != SubViewport.UPDATE_ALWAYS)
		board.free()
	garage.free()
	strategy.free()
	car.free()
	print("TIRE_HIGHLIGHT PASS")
	quit()
