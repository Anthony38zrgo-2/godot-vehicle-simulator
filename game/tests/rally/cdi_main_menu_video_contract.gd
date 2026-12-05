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
	if not _require(root.gui_get_focus_owner() == menu.btn_race
			and menu.btn_race.get_parent() is VBoxContainer
			and menu.btn_race.find_valid_focus_neighbor(SIDE_BOTTOM) == menu.btn_exit,
			"CDI actions must navigate vertically past disabled Options"):
		return

	menu.btn_race.pressed.emit()
	if not _require(menu.current_screen == "stage_select" and not video.is_playing()
			and music.is_playing_menu_music(),
			"Stage selection must stop the clip and restore menu music"):
		return
	menu.btn_stage_back.pressed.emit()
	await process_frame
	if not _require(menu.current_screen == "menu" and video.is_playing()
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
