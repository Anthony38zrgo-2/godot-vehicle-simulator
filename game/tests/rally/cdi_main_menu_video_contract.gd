extends SceneTree

const MENU_SCENE := preload("res://scenes/rally/rally_maniac_menu.tscn")


func _initialize() -> void:
	_verify.call_deferred()


func _verify() -> void:
	var menu := MENU_SCENE.instantiate() as RallyManiacMenu
	root.add_child(menu)
	current_scene = menu
	await process_frame
	var video := menu.screen_main_menu.get_node_or_null("%MenuVideo") as VideoStreamPlayer
	var music := root.get_node_or_null("RallyMusic")
	if not _require(video != null and video.is_playing() and video.loop and video.bus == &"Music"
			and music != null and music.current_context == "menu_video"
			and not music.is_playing_menu_music(),
			"CDI must use the looping clip audio in the initial menu"):
		return
	var room := (menu.screen_main_menu as MainMenuView).cdi_room
	var room_material := room.material as ShaderMaterial if room != null else null
	if not _require(room_material != null and room.texture != null
			and room_material.get_shader_parameter("screen_map") is Texture2D
			and room_material.get_shader_parameter("video_frame") == video.get_video_texture(),
			"The CRT and room lighting must receive the live CDI frame"):
		return
	if not _require(room.get_global_rect().is_equal_approx(menu.get_global_rect())
			and room.get_parent() == menu and room.get_index() < menu.modal_panel.get_index(),
			"The CDI room must fill the screen behind the existing menu controls"):
		return
	var glass_image := (room_material.get_shader_parameter("screen_map") as Texture2D).get_image()
	var glass_bounds := glass_image.get_used_rect()
	if not _require(glass_image.get_size() == Vector2i(room.texture.get_size())
			and glass_bounds.has_area() and glass_bounds.size.x < glass_image.get_width() / 2.0,
			"The video mask must match the room texture and only cover the CRT glass"):
		return
	if not _require(root.gui_get_focus_owner() == menu.btn_race
			and menu.btn_race.get_parent() is VBoxContainer
			and menu.btn_race.find_valid_focus_neighbor(SIDE_BOTTOM) == menu.btn_options
			and menu.btn_options.find_valid_focus_neighbor(SIDE_BOTTOM) == menu._main_menu_view.btn_credits
			and menu._main_menu_view.btn_credits.find_valid_focus_neighbor(SIDE_BOTTOM) == menu.btn_exit,
			"CDI actions must navigate vertically through Options and Credits"):
		return

	menu.btn_race.pressed.emit()
	if not _require(menu.current_screen == "cdi_day_intro" and not video.is_playing()
			and not room.is_visible_in_tree()
			and music.is_playing_menu_music(),
			"The day intro must hide the CRT, stop the clip, and restore menu music"):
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
	if not _require(menu.current_screen == "stage_select" and not video.is_playing(),
			"Skipping the day intro must open stage selection with the clip stopped"):
		return
	menu.btn_stage_back.pressed.emit()
	await process_frame
	if not _require(menu.current_screen == "menu" and room.is_visible_in_tree() and video.is_playing()
			and not music.is_playing_menu_music(),
			"Returning to the initial menu must restart the clip"):
		return
	video.stop()
	menu.queue_free()
	music.queue_free()
	await create_timer(0.15).timeout
	print("CDI_MAIN_MENU_VIDEO_OK")
	quit()


func _require(condition: bool, message: String) -> bool:
	if not condition:
		push_error(message)
		quit(1)
	return condition
