extends CanvasLayer

signal results_workshop_closed
var opened_from_results := false

const HudPanelsScript := preload("res://scripts/rally/formula_hud_panels.gd")
const _Glass := preload("res://ui/atoms/ui_menu_glass.gd")
const _Checkers := preload("res://ui/atoms/ui_checkered_backdrop.gd")
const _Tokens := preload("res://scripts/ui/core/ui_token_registry.gd")
const _Theme := preload("res://scripts/ui/core/ui_theme_builder.gd")
const _I18n := preload("res://scripts/ui/services/ui_localization_service.gd")
const _TelemetrySidebarScene := preload("res://ui/screens/pause/pause_telemetry_sidebar.tscn")
const _WorkshopScript := preload("res://scripts/rally/rally_service_workshop.gd")

# Variables públicas y de contrato
var session: Node
var screen: Control
var backdrop: ColorRect
var modal: PanelContainer
var content: VBoxContainer
var selected_wheel: int = 0
var spare_picker: OptionButton
var keep_removed: CheckButton
var notice: String = ""
var pause_button: Button

# Subcomponentes internos de layout
var header_title: Label
var header_subtitle: Label
var header_tabs_sep: ColorRect
var header_tabs_hbox: HBoxContainer
var badge_top: Label
var badge_bottom: Label
var inventory_nav: HBoxContainer
var options_button: Button
var options_screen: ColorRect
var options_view: Control
var close_button: Button
var ambient_temp_label: Label
var track_temp_label: Label
var telemetry_panel: PanelContainer
var telemetry_vbox: VBoxContainer
var content_panel: PanelContainer
var footer_nav_hint: Label
var current_view: String = "menu"

var wheel_action_sound: AudioStreamPlayer
var _pending_rescue_on_resume: bool = false
var _pending_repair_penalty_ms: int = 0
var _opening_front_pressure_kpa: float = 180.0
var _opening_rear_pressure_kpa: float = 180.0
var _pressure_baseline_captured: bool = false
var _damage_strip_container: HBoxContainer
var _ambient_key_lbl: Label
var _track_key_lbl: Label
const AXLE_PRESSURE_PENALTY_MS := 30000


func _exit_tree() -> void:
	_I18n.unsubscribe(_on_locale_changed)


func _on_locale_changed(_locale: String) -> void:
	if pause_button != null:
		pause_button.text = _I18n.t("pause.pause_esc")
	if options_button != null:
		options_button.text = _I18n.t("options.title")
	if _ambient_key_lbl != null:
		_ambient_key_lbl.text = _I18n.t("pause.ambient")
	if _track_key_lbl != null:
		_track_key_lbl.text = _I18n.t("pause.track")
	if modal != null and modal.visible:
		if current_view == "inventory":
			show_inventory()
		else:
			show_menu()


func _wheel_names() -> Array[String]:
	return [
		_I18n.t("hud.wheels.fl_name"),
		_I18n.t("hud.wheels.fr_name"),
		_I18n.t("hud.wheels.rl_name"),
		_I18n.t("hud.wheels.rr_name"),
	]


func _process(_delta: float) -> void:
	var viewport_size := get_viewport().get_visible_rect().size
	var target_size := Vector2(
		minf(1680.0, maxf(viewport_size.x - 24.0, 640.0)),
		minf(940.0, maxf(viewport_size.y - 20.0, 480.0))
	)
	if modal.custom_minimum_size != target_size or modal.size != target_size:
		modal.custom_minimum_size = target_size
		modal.size = target_size
	modal.position = (viewport_size - modal.size) * 0.5
	pause_button.position = Vector2(viewport_size.x - 150, 12)
	pause_button.visible = false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	layer = 100

	wheel_action_sound = AudioStreamPlayer.new()
	wheel_action_sound.bus = "Interface"
	wheel_action_sound.volume_db = -5.0
	wheel_action_sound.stream = preload("res://sounds/rally_service/ClicksSmall.mclick2.wav")
	add_child(wheel_action_sound)

	screen = Control.new()
	screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	screen.mouse_filter = Control.MOUSE_FILTER_IGNORE
	screen.theme = _Theme.get_menu_theme()
	add_child(screen)

	backdrop = ColorRect.new()
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	backdrop.color = _Tokens.get_color("bg_overlay")
	backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	backdrop.visible = false
	_Glass.capture(screen, backdrop)
	_Glass.surface(backdrop, 0.45, true)
	screen.add_child(backdrop)

	pause_button = Button.new()
	pause_button.text = _I18n.t("pause.pause_esc")
	_Theme.apply_tone_button(pause_button, "chrome", 15, 16, 8)
	pause_button.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	pause_button.size = Vector2(140, 36)
	pause_button.visible = false
	pause_button.disabled = true
	pause_button.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pause_button.pressed.connect(toggle)
	screen.add_child(pause_button)

	modal = PanelContainer.new()
	screen.add_child(modal)
	modal.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	modal.custom_minimum_size = Vector2(1680, 940)
	modal.add_theme_stylebox_override("panel", _Theme.make_flat_panel(Color(_Tokens.get_color("bg_shell"), 0.28), "border_card", 1))
	modal.hide()
	var pause_sound := AudioStreamPlayer.new()
	pause_sound.bus = "Interface"
	pause_sound.volume_db = -5.0
	add_child(pause_sound)
	modal.visibility_changed.connect(func() -> void:
		pause_sound.stream = preload("res://sounds/rally_service/WindowOpen.wav") if modal.visible else preload("res://sounds/rally_service/WindowClose.wav")
		pause_sound.play()
	)

	_build_modal_skeleton()
	_I18n.subscribe(_on_locale_changed)


func _build_modal_skeleton() -> void:
	var c_border := _Tokens.get_color("border_subtle")
	var c_text := _Tokens.get_color("text_primary")

	var root_vbox := VBoxContainer.new()
	root_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root_vbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root_vbox.add_theme_constant_override("separation", 0)
	_Checkers.mount(modal, 0.28)
	modal.add_child(root_vbox)

	# 1. Cabecera integrada (sin doble marco)
	var header_margin := MarginContainer.new()
	header_margin.add_theme_constant_override("margin_left", 22)
	header_margin.add_theme_constant_override("margin_right", 18)
	header_margin.add_theme_constant_override("margin_top", 12)
	header_margin.add_theme_constant_override("margin_bottom", 12)
	root_vbox.add_child(header_margin)
	_Glass.panel(header_margin, 0.70, true)

	var header_hbox := HBoxContainer.new()
	header_hbox.add_theme_constant_override("separation", 18)
	header_margin.add_child(header_hbox)

	header_title = Label.new()
	header_title.text = _I18n.t("pause.title")
	header_title.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	header_title.add_theme_font_override("font", _Tokens.get_font("title"))
	header_title.add_theme_font_size_override("font_size", 32)
	header_title.add_theme_color_override("font_color", c_text)
	header_hbox.add_child(header_title)

	header_tabs_sep = ColorRect.new()
	header_tabs_sep.custom_minimum_size = Vector2(1, 24)
	header_tabs_sep.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	header_tabs_sep.color = c_border
	header_tabs_sep.visible = false
	header_hbox.add_child(header_tabs_sep)

	header_tabs_hbox = HBoxContainer.new()
	header_tabs_hbox.add_theme_constant_override("separation", 8)
	header_tabs_hbox.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	header_tabs_hbox.visible = false
	header_hbox.add_child(header_tabs_hbox)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header_hbox.add_child(spacer)

	var temp_hbox := HBoxContainer.new()
	temp_hbox.add_theme_constant_override("separation", 16)
	temp_hbox.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	header_hbox.add_child(temp_hbox)

	var amb_pair := _add_header_temp_item(temp_hbox, _I18n.t("pause.ambient"))
	_ambient_key_lbl = amb_pair["key"] as Label
	ambient_temp_label = amb_pair["val"] as Label
	var temp_sep := ColorRect.new()
	temp_sep.custom_minimum_size = Vector2(1, 18)
	temp_sep.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	temp_sep.color = c_border
	temp_hbox.add_child(temp_sep)
	var trk_pair := _add_header_temp_item(temp_hbox, _I18n.t("pause.track"))
	_track_key_lbl = trk_pair["key"] as Label
	track_temp_label = trk_pair["val"] as Label

	options_button = Button.new()
	options_button.text = _I18n.t("options.title")
	options_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_Theme.apply_tone_button(options_button, "chrome", 17, 16, 8)
	options_button.pressed.connect(_open_options)
	header_hbox.add_child(options_button)

	close_button = Button.new()
	close_button.text = "X"
	close_button.custom_minimum_size = Vector2(40, 40)
	close_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_Theme.apply_tone_button(close_button, "gold", 20, 10, 4)
	close_button.pressed.connect(toggle)
	header_hbox.add_child(close_button)

	var header_div := ColorRect.new()
	header_div.custom_minimum_size = Vector2(0, 1)
	header_div.color = c_border
	root_vbox.add_child(header_div)

	# 2. Cuerpo dividido: PauseTelemetrySidebar + Panel derecho de acciones (sin borde redundante)
	var body_hbox := HBoxContainer.new()
	body_hbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body_hbox.add_theme_constant_override("separation", 12)
	root_vbox.add_child(body_hbox)

	var sidebar := _TelemetrySidebarScene.instantiate()
	body_hbox.add_child(sidebar)
	telemetry_panel = sidebar as PanelContainer
	_Glass.panel(telemetry_panel, 0.80, true)
	telemetry_vbox = sidebar.telemetry_vbox

	content_panel = PanelContainer.new()
	content_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	content_panel.add_theme_stylebox_override("panel", _Tokens.get_flat_stylebox(
		Color(_Tokens.get_color("bg_surface"), 0.82), _Tokens.get_color("border_card"), 1, 2, 0, 0))
	body_hbox.add_child(content_panel)
	_Glass.panel(content_panel, 0.78, true)

	var content_margin := MarginContainer.new()
	content_margin.add_theme_constant_override("margin_left", 18)
	content_margin.add_theme_constant_override("margin_right", 18)
	content_margin.add_theme_constant_override("margin_top", 12)
	content_margin.add_theme_constant_override("margin_bottom", 14)
	content_panel.add_child(content_margin)

	var content_scroll := ScrollContainer.new()
	content_scroll.follow_focus = true
	content_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	content_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	content_margin.add_child(content_scroll)

	content = VBoxContainer.new()
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	content.add_theme_constant_override("separation", 10)
	content_scroll.add_child(content)


func set_workshop_tabs(active_category: String, on_select: Callable) -> void:
	if header_tabs_hbox == null:
		return
	for child in header_tabs_hbox.get_children():
		header_tabs_hbox.remove_child(child)
		child.queue_free()
	var specs := [
		{"id": "wheels", "label": _I18n.t("pause.tab_wheels")},
		{"id": "repairs", "label": _I18n.t("pause.tab_repairs")},
	]
	var normalized_cat := "repairs" if active_category == "radiator" else active_category
	for spec in specs:
		var tab_id := str(spec["id"])
		var btn := Button.new()
		btn.set_meta("custom_button_sound", true)
		btn.text = str(spec["label"])
		btn.custom_minimum_size = Vector2(118, 36)
		var is_active := (tab_id == normalized_cat)
		_Theme.apply_tone_button(btn, "active_tab" if is_active else "muted", 16, 18, 6)
		btn.pressed.connect(func() -> void: on_select.call(tab_id))
		header_tabs_hbox.add_child(btn)
	header_tabs_sep.visible = true
	header_tabs_hbox.visible = true


func _hide_workshop_tabs() -> void:
	if header_tabs_sep != null:
		header_tabs_sep.visible = false
	if header_tabs_hbox != null:
		header_tabs_hbox.visible = false


func _open_options() -> void:
	if options_screen == null:
		options_screen = ColorRect.new()
		options_screen.name = "PauseOptionsScreen"
		options_screen.color = _Tokens.get_color("bg_shell")
		options_screen.theme = screen.theme
		_Checkers.mount(options_screen)
		add_child(options_screen)
		options_screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		var margin := MarginContainer.new()
		options_screen.add_child(margin)
		margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		for edge in ["left", "right", "top", "bottom"]:
			margin.add_theme_constant_override("margin_" + edge, 40)
		options_view = preload("res://ui/screens/main_menu/options_view.tscn").instantiate()
		margin.add_child(options_view)
		options_view.back_requested.connect(_close_options)
	screen.hide()
	options_screen.show()
	options_view.show()
	options_view.show_sound()


func _close_options() -> void:
	options_screen.hide()
	options_button.text = _I18n.t("options.title")
	screen.show()
	options_button.grab_focus()


func _input(event: InputEvent) -> void:
	if options_screen != null and options_screen.visible:
		# Give popup menus and rebinding capture first refusal.
		if event.is_action_pressed("ui_cancel") and not options_view.sound.preset.get_popup().visible and not options_view.language_option.get_popup().visible:
			_close_options()
			get_viewport().set_input_as_handled()
		return
	if (event.is_action_pressed("ui_cancel") or event.is_action_pressed(InputBindings.UI_BACK_TO_MENU)) and not event.is_echo():
		if modal.visible:
			if current_view == "inventory":
				for child in content.get_children():
					if child.has_method("cancel_transfer") and child.cancel_transfer():
						get_viewport().set_input_as_handled()
						return
			toggle()
			get_viewport().set_input_as_handled()
		elif allowed() and (event.is_action_pressed(InputBindings.UI_BACK_TO_MENU) or event is InputEventAction):
			toggle()
			get_viewport().set_input_as_handled()


func _unhandled_input(event: InputEvent) -> void:
	_input(event)


func allowed() -> bool:
	var tuner: Variant = session.get("tire_tuner") if session != null else null
	var tuner_open: bool = tuner != null and (tuner as Object).has_method("is_open") and bool((tuner as Object).call("is_open"))
	return session != null and session.session_ready and not session.awaiting_setup and not session.stage_transition_running and not session.competition.complete and not tuner_open and (session.garage_panel == null or not session.garage_panel.visible)


func open_from_results() -> void:
	if modal.visible or get_tree().paused:
		return
	opened_from_results = true
	session.vehicle.ensure_tire_inventory()
	_capture_opening_pressures()
	get_tree().paused = true
	modal.show()
	backdrop.show()
	show_inventory()


func _capture_opening_pressures() -> void:
	_opening_front_pressure_kpa = get_axle_pressure_kpa(true)
	_opening_rear_pressure_kpa = get_axle_pressure_kpa(false)
	_pressure_baseline_captured = true


func get_axle_pressure_kpa(is_front: bool) -> float:
	if session != null:
		var v: Variant = session.get("vehicle")
		if v != null and v.get("simulation") != null:
			var vals: Dictionary = v.simulation.current_setup_values()
			return float(vals.get("garage.front_pressure" if is_front else "garage.rear_pressure", 180.0))
	return 180.0


func get_opening_axle_pressure_kpa(is_front: bool) -> float:
	if not _pressure_baseline_captured:
		_capture_opening_pressures()
	return _opening_front_pressure_kpa if is_front else _opening_rear_pressure_kpa


func get_modified_pressure_axle_count() -> int:
	if not _pressure_baseline_captured:
		return 0
	var count := 0
	if absf(roundf(get_axle_pressure_kpa(true)) - roundf(_opening_front_pressure_kpa)) >= 0.5:
		count += 1
	if absf(roundf(get_axle_pressure_kpa(false)) - roundf(_opening_rear_pressure_kpa)) >= 0.5:
		count += 1
	return count


func get_pending_pressure_penalty_ms() -> int:
	return get_modified_pressure_axle_count() * AXLE_PRESSURE_PENALTY_MS


func set_axle_pressure_kpa(is_front: bool, target_kpa: float) -> float:
	if session == null or session.get("vehicle") == null or session.vehicle.get("simulation") == null:
		return target_kpa
	if not _pressure_baseline_captured:
		_capture_opening_pressures()
	var applied: float = session.vehicle.simulation.set_axle_tire_pressure(is_front, target_kpa)
	session.vehicle.sync_tire_inventory()
	var axle_label := _I18n.t("pause.axle_front") if is_front else _I18n.t("pause.axle_rear")
	var modified_axles := get_modified_pressure_axle_count()
	if opened_from_results:
		if modified_axles > 0:
			var unit_str := _I18n.t("pause.axle_one") if modified_axles == 1 else _I18n.t("pause.axle_many")
			notice = _I18n.t("pause.pressure_on_close", {"axle": axle_label, "kpa": roundi(applied), "sec": modified_axles * 30, "count": modified_axles, "unit": unit_str})
		else:
			notice = _I18n.t("pause.pressure_restored", {"axle": axle_label, "kpa": roundi(applied)})
	else:
		var total_s := get_pending_resume_penalty_seconds()
		if total_s > 0:
			notice = _I18n.t("pause.pressure_on_resume", {"axle": axle_label, "kpa": roundi(applied), "sec": total_s})
		else:
			notice = _I18n.t("pause.pressure_restored", {"axle": axle_label, "kpa": roundi(applied)})
	return applied


func mark_service_change(extra_penalty_ms: int = 0) -> void:
	if not opened_from_results:
		_pending_rescue_on_resume = true
		_pending_repair_penalty_ms += maxi(0, extra_penalty_ms)


func get_pending_resume_penalty_seconds() -> int:
	var pressure_ms := get_pending_pressure_penalty_ms()
	if not _pending_rescue_on_resume and pressure_ms <= 0:
		return 0
	return 30 + int(roundi(float(_pending_repair_penalty_ms + pressure_ms) / 1000.0))


func toggle() -> void:
	if opened_from_results:
		var between_pressure_ms := get_pending_pressure_penalty_ms()
		opened_from_results = false
		_pending_rescue_on_resume = false
		_pending_repair_penalty_ms = 0
		_pressure_baseline_captured = false
		if between_pressure_ms > 0 and session != null and session.has_method("on_between_stage_pressure_commit"):
			session.on_between_stage_pressure_commit(between_pressure_ms)
		modal.hide()
		backdrop.hide()
		clear()
		get_tree().paused = false
		results_workshop_closed.emit()
		return
	if modal.visible:
		var pressure_ms := get_pending_pressure_penalty_ms()
		var should_rescue := _pending_rescue_on_resume or pressure_ms > 0
		var extra_penalty_ms := _pending_repair_penalty_ms + pressure_ms
		_pending_rescue_on_resume = false
		_pending_repair_penalty_ms = 0
		_pressure_baseline_captured = false
		if pressure_ms > 0:
			persist()
		modal.hide()
		backdrop.hide()
		pause_button.hide()
		clear()
		get_tree().paused = false
		var _pause_out := get_node_or_null("/root/RallyMusic")
		if _pause_out != null and _pause_out.has_method("on_pause_closed"):
			_pause_out.call("on_pause_closed")
		if session != null and session.get("pacenotes") != null:
			session.pacenotes.on_pause(false)
		if should_rescue and session != null and session.has_method("on_vehicle_reset_requested"):
			if extra_penalty_ms > 0:
				session.on_vehicle_reset_requested(extra_penalty_ms)
			else:
				session.on_vehicle_reset_requested()
		return
	if not allowed() or get_tree().paused:
		return
	_pending_rescue_on_resume = false
	_pending_repair_penalty_ms = 0
	if session != null and session.get("vehicle") != null:
		session.vehicle.ensure_tire_inventory()
		session.vehicle.sync_tire_inventory()
	_capture_opening_pressures()
	get_tree().paused = true
	if session != null and session.get("pacenotes") != null:
		session.pacenotes.on_pause(true)
	var _pause_in := get_node_or_null("/root/RallyMusic")
	if _pause_in != null and _pause_in.has_method("on_pause_opened"):
		_pause_in.call("on_pause_opened")
	modal.show()
	backdrop.show()
	pause_button.hide()
	show_inventory()


func clear() -> void:
	for child in content.get_children():
		content.remove_child(child)
		child.queue_free()


func label(text: String, is_header: bool = false) -> void:
	var node := Label.new()
	node.text = text
	node.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	if is_header:
		node.add_theme_font_override("font", _Tokens.get_font("subtitle"))
		node.add_theme_font_size_override("font_size", 15)
		node.add_theme_color_override("font_color", _Tokens.get_color("accent_rally"))
	else:
		node.add_theme_font_override("font", _Tokens.get_font("regular"))
		node.add_theme_font_size_override("font_size", 11)
		node.add_theme_color_override("font_color", _Tokens.get_color("text_primary"))
	content.add_child(node)


func button(text: String, callback: Callable, parent: Node = null, custom_sound: bool = false, tone: String = "chrome") -> void:
	var node := Button.new()
	if custom_sound:
		node.set_meta("custom_button_sound", true)
	node.text = text
	node.pressed.connect(callback)
	node.custom_minimum_size = Vector2(0, 46)
	if tone == "gold":
		_Theme.apply_tone_button(node, "gold", 20, 24, 10)
	elif tone == "danger":
		_Theme.apply_tone_button(node, "danger", 18, 20, 10)
	elif tone == "caution":
		_Theme.apply_tone_button(node, "caution", 18, 20, 10)
	else:
		_Theme.apply_tone_button(node, "chrome", 18, 20, 10)
	(parent if parent != null else content).add_child(node)


func _add_hint_label(text: String) -> void:
	var lbl := Label.new()
	lbl.text = "   ℹ " + text
	lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	lbl.add_theme_font_override("font", _Tokens.get_font("regular"))
	lbl.add_theme_font_size_override("font_size", 11)
	lbl.add_theme_color_override("font_color", _Tokens.get_color("text_primary"))
	content.add_child(lbl)


func cooling_damage_label() -> String:
	var car := session.get("vehicle") as RallyEscortVehicle if session != null else null
	return car.simulation.thermal_model.cooling_damage_label() if car != null else "RADIADOR"


func get_cooling_damage() -> float:
	if session != null:
		var v: Variant = session.get("vehicle")
		if v != null and v.get("simulation") != null and v.simulation.get("thermal_model") != null:
			return float(v.simulation.thermal_model.active_cooling_damage())
	return 0.0


func get_brake_collision_damage() -> float:
	if session != null:
		var v: Variant = session.get("vehicle")
		if v != null and v.get("simulation") != null and v.simulation.get("brake_collision_loss") != null:
			var worst := 0.0
			for val in v.simulation.brake_collision_loss:
				worst = maxf(worst, clampf(float(val), 0.0, 1.0))
			return worst
	return 0.0


func get_alignment_damage() -> float:
	if session != null:
		var v: Variant = session.get("vehicle")
		if v != null and v.get("simulation") != null and v.simulation.get("alignment_collision_damage") != null:
			var worst := 0.0
			for val in v.simulation.alignment_collision_damage:
				worst = maxf(worst, clampf(float(val), 0.0, 1.0))
			return worst
	return 0.0


func has_quick_repairs() -> bool:
	return get_cooling_damage() >= 0.05 or get_brake_collision_damage() >= 0.05 or get_alignment_damage() >= 0.05 or get_headlights_damage() > 0.0


func get_headlights_damage() -> float:
	var car := session.get("vehicle") as RallyEscortVehicle if session != null else null
	return float(car != null and car.headlights_damaged())


func show_menu() -> void:
	current_view = "menu"
	_hide_workshop_tabs()
	if telemetry_panel != null:
		telemetry_panel.visible = true
	clear()
	_update_header(_I18n.t("pause.title"), "")
	_update_telemetry_panel()

	label(_I18n.t("pause.actions_header"), true)
	button(_I18n.t("pause.resume"), toggle, null, false, "gold")
	button(_I18n.t("pause.repairs_workshop"), show_inventory)
	if has_quick_repairs():
		_add_hint_label(_I18n.t("pause.road_damage_hint"))
	button(_I18n.t("pause.rescue"), request_rescue, null, false, "caution")
	_add_hint_label(_I18n.t("pause.rescue_hint"))
	button(_I18n.t("pause.abandon"), abandon_stage, null, false, "danger")
	_add_hint_label(_I18n.t("pause.abandon_hint"))


func show_quick_repairs() -> void:
	show_inventory()
	content.get_child(0)._category("repairs", false)


func repair_radiator() -> void:
	if not modal.visible or not allowed():
		return
	if session.on_quick_repair_radiator_requested():
		mark_service_change(30000)
	toggle()


func request_rescue() -> void:
	if not modal.visible or not allowed():
		return
	var pressure_ms := get_pending_pressure_penalty_ms()
	var extra_penalty_ms := _pending_repair_penalty_ms + pressure_ms
	_pending_rescue_on_resume = false
	_pending_repair_penalty_ms = 0
	_pressure_baseline_captured = false
	if pressure_ms > 0:
		persist()
	toggle()
	if extra_penalty_ms > 0:
		session.on_vehicle_reset_requested(extra_penalty_ms)
	else:
		session.on_vehicle_reset_requested()


func abandon_stage() -> void:
	if not modal.visible or not allowed():
		return
	_pending_rescue_on_resume = false
	_pending_repair_penalty_ms = 0
	_pressure_baseline_captured = false
	toggle()
	session.retire_competition_player()


func description(tire: Dictionary) -> String:
	var state: Dictionary = tire.state
	var compound := _compound_label(str(tire.compound_id), true)
	var puncture := ""
	if float(state.get("leak_per_second", 0.0)) > 0.0:
		puncture = _I18n.t("pause.tire_tag_punctured") if float(state.get("pressure_loss_fraction", 0.0)) > 0.85 else _I18n.t("pause.tire_tag_leak")
	if float(state.get("rim_deformation", 0.0)) > 0.005:
		puncture += _I18n.t("pause.tire_tag_rim")
	return _I18n.t("pause.tire_desc", {
		"id": int(tire.id),
		"compound": compound,
		"wear": "%.1f" % (float(state.get("wear_fraction", 0.0)) * 100.0),
		"heat": "%.1f" % (float(state.get("thermal_damage_fraction", 0.0)) * 100.0),
		"temp": "%.0f" % float(state.get("tread_c", 0.0)),
		"flags": puncture,
	})


func show_inventory() -> void:
	current_view = "inventory"
	telemetry_panel.visible = false
	clear()
	_update_header(_I18n.t("pause.title"), "")
	session.vehicle.sync_tire_inventory()
	var workshop := _WorkshopScript.new()
	workshop.host = self
	workshop.size_flags_vertical = Control.SIZE_EXPAND_FILL
	content.add_child(workshop)
	keep_removed = CheckButton.new()
	keep_removed.button_pressed = true
	keep_removed.hide()
	content.add_child(keep_removed)
	spare_picker = OptionButton.new()
	spare_picker.hide()
	for spare in session.vehicle.tire_inventory.spares:
		spare_picker.add_item(description(spare), int(spare.id))
	content.add_child(spare_picker)
	var is_pool: bool = session.vehicle.tire_inventory != null and session.vehicle.tire_inventory.has_method("is_pool_mode") and bool(session.vehicle.tire_inventory.is_pool_mode())
	if session.may_service_tires() and session.vehicle.tire_inventory.spares.size() < session.vehicle.tire_inventory.capacity:
		if is_pool:
			if not session.vehicle.tire_inventory.service_stock.is_empty():
				var row := HBoxContainer.new()
				content.add_child(row)
				for stock_td in session.vehicle.tire_inventory.service_stock:
					var sd: Dictionary = stock_td
					var sid := int(sd.get("id", 0))
					var scid := str(sd.get("compound_id", ""))
					if not is_compound_allowed_for_session(scid):
						continue
					button("+ #%d %s" % [sid, _compound_label(scid, true)], func(): load_spare_from_stock(sid), row)
		else:
			var row := HBoxContainer.new()
			content.add_child(row)
			for entry in (get_session_allowed_compound_ids() if not get_session_allowed_compound_ids().is_empty() else RallyTireCompound.compound_ids(RallyTireCompound.load_catalog())):
				var cid := str(entry)
				button("+ " + _compound_label(cid), func(): load_spare(cid), row)
	if not opened_from_results:
		_add_minimal_damage_strip()
	var nav_div := ColorRect.new()
	nav_div.custom_minimum_size = Vector2(0, 1)
	nav_div.color = _Tokens.get_color("border_subtle")
	content.add_child(nav_div)
	var nav := HBoxContainer.new()
	nav.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	nav.add_theme_constant_override("separation", 10)
	content.add_child(nav)
	inventory_nav = nav
	if opened_from_results:
		button(_I18n.t("pause.back_to_results"), toggle, nav, false, "chrome")
	else:
		button(_I18n.t("pause.resume"), toggle, nav, false, "gold")
		var nav_spacer := Control.new()
		nav_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		nav.add_child(nav_spacer)
		button(_I18n.t("pause.rescue_with_penalty"), request_rescue, nav, false, "caution")
		button(_I18n.t("pause.abandon_with_penalty"), abandon_stage, nav, false, "danger")


func _add_minimal_damage_strip() -> void:
	var strip_div := ColorRect.new()
	strip_div.custom_minimum_size = Vector2(0, 1)
	strip_div.color = _Tokens.get_color("border_subtle")
	content.add_child(strip_div)

	_damage_strip_container = HBoxContainer.new()
	_damage_strip_container.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_damage_strip_container.alignment = BoxContainer.ALIGNMENT_CENTER
	_damage_strip_container.add_theme_constant_override("separation", 16)
	content.add_child(_damage_strip_container)
	refresh_damage_strip()


func refresh_damage_strip() -> void:
	if _damage_strip_container == null or not is_instance_valid(_damage_strip_container):
		return
	for child in _damage_strip_container.get_children():
		_damage_strip_container.remove_child(child)
		child.queue_free()

	var metrics := _collect_hud_damage_metrics()
	for idx in metrics.size():
		if idx > 0:
			var vsep := ColorRect.new()
			vsep.custom_minimum_size = Vector2(1, 18)
			vsep.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			vsep.color = _Tokens.get_color("border_subtle")
			_damage_strip_container.add_child(vsep)
		var item: Dictionary = metrics[idx]
		var key := str(item["key"])
		var ratio := clampf(float(item["ratio"]), 0.0, 1.0)
		var col: Color = HudPanelsScript.damage_icon_color(ratio)

		var cell := HBoxContainer.new()
		cell.add_theme_constant_override("separation", 7)
		cell.alignment = BoxContainer.ALIGNMENT_CENTER
		_damage_strip_container.add_child(cell)

		var icon_path := str(HudPanelsScript.DAMAGE_ICON_PATHS.get(key, ""))
		if not icon_path.is_empty() and ResourceLoader.exists(icon_path):
			var icon := TextureRect.new()
			icon.texture = load(icon_path) as Texture2D
			icon.custom_minimum_size = Vector2(22, 22)
			icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			icon.modulate = col
			cell.add_child(icon)

		var name_lbl := Label.new()
		name_lbl.text = str(item["label"])
		name_lbl.add_theme_font_override("font", _Tokens.get_font("medium"))
		name_lbl.add_theme_font_size_override("font_size", 13)
		name_lbl.add_theme_color_override("font_color", _Tokens.get_color("text_muted"))
		cell.add_child(name_lbl)

		var pct_lbl := Label.new()
		pct_lbl.text = "%d%%" % roundi(ratio * 100.0)
		pct_lbl.add_theme_font_override("font", _Tokens.get_font("data_bold_tight"))
		pct_lbl.add_theme_font_size_override("font_size", 16)
		pct_lbl.add_theme_color_override("font_color", col)
		cell.add_child(pct_lbl)


func _collect_hud_damage_metrics() -> Array[Dictionary]:
	var v: Variant = session.get("vehicle") if session != null else null
	var sim: Variant = v.get("simulation") if v != null else null
	var tm: Variant = sim.get("thermal_model") if sim != null else null
	var pm: Variant = sim.get("powertrain_model") if sim != null else null
	var pub: Dictionary = v.get("published_state") if v != null and v.get("published_state") is Dictionary else {}
	var pub_dmg: Dictionary = pub.get("damage", {})
	var pub_eng: Dictionary = pub.get("engine", {})
	var wheels: Array = pub.get("wheels", [])

	var eng_dmg := float(tm.engine_damage) if tm != null and tm.get("engine_damage") != null else float(pub_dmg.get("engine", pub_eng.get("engine_damage", 0.0)))
	var cooling_dmg := float(tm.active_cooling_damage()) if tm != null else HudPanelsScript.cooling_damage_ratio(pub_dmg, pub_eng)
	var trans_dmg := float(pm.transmission_damage) if pm != null and pm.get("transmission_damage") != null else float(pub_dmg.get("transmission", 0.0))

	var worst_align := 0.0
	var brake_sum := 0.0
	var brake_count := 0
	var worst_wheel := 0.0

	if not wheels.is_empty():
		for wheel_var in wheels:
			if not (wheel_var is Dictionary):
				continue
			var wheel: Dictionary = wheel_var
			worst_align = maxf(worst_align, float(wheel.get("alignment_collision_damage", 0.0)))
			var b_col := clampf(float(wheel.get("brake_collision_loss", 0.0)), 0.0, 1.0)
			var b_wear := clampf(float(wheel.get("brake_wear_fraction", 0.0)), 0.0, 1.0)
			brake_sum += 1.0 - (1.0 - b_col) * (1.0 - b_wear)
			brake_count += 1
			var is_puncture := (
				float(wheel.get("carcass_failure", 0.0)) >= 1.0
				or float(wheel.get("leak_per_second", 0.0)) > 0.0
				or float(wheel.get("pressure_loss_fraction", 0.0)) > 0.85
			)
			worst_wheel = 1.0 if is_puncture else maxf(worst_wheel, maxf(float(wheel.get("wear_fraction", 0.0)), float(wheel.get("rim_deformation", 0.0))))
	elif v != null and v.get("tire_inventory") != null and v.tire_inventory.get("mounted") != null:
		var align_arr: Array = sim.alignment_collision_damage if sim != null and sim.get("alignment_collision_damage") != null else []
		var brake_arr: Array = sim.brake_collision_loss if sim != null and sim.get("brake_collision_loss") != null else []
		for i in v.tire_inventory.mounted.size():
			if i < align_arr.size():
				worst_align = maxf(worst_align, float(align_arr[i]))
			if i < brake_arr.size():
				brake_sum += clampf(float(brake_arr[i]), 0.0, 1.0)
				brake_count += 1
			var st: Dictionary = v.tire_inventory.mounted[i].get("state", {})
			if float(st.get("leak_per_second", 0.0)) > 0.0 or float(st.get("pressure_loss_fraction", 0.0)) > 0.85:
				worst_wheel = 1.0
			else:
				worst_wheel = maxf(worst_wheel, maxf(float(st.get("wear_fraction", 0.0)), float(st.get("rim_deformation", 0.0))))

	var brake_dmg := (brake_sum / float(brake_count)) if brake_count > 0 else 0.0
	var cooling_label := cooling_damage_label()
	var cooling_display := _I18n.t("hud.ventilation") if cooling_label == "VENTILACIÓN" else (_I18n.t("hud.radiator") if cooling_label == "RADIADOR" else cooling_label)
	var summary: Array[Dictionary] = [
		{"key": "engine", "label": _I18n.t("pause.engine"), "ratio": eng_dmg},
		{"key": "air_cooling" if cooling_label == "VENTILACIÓN" else "radiator", "label": cooling_display, "ratio": cooling_dmg},
		{"key": "transmission", "label": _I18n.t("pause.transmission"), "ratio": trans_dmg},
		{"key": "steering", "label": _I18n.t("pause.damage_steering"), "ratio": worst_align},
		{"key": "wheel", "label": _I18n.t("pause.damage_wheels"), "ratio": worst_wheel},
		{"key": "brake", "label": _I18n.t("pause.damage_brakes"), "ratio": brake_dmg},
	]
	if cooling_label.is_empty():
		summary.remove_at(1)
	return summary


func exchange() -> void:
	if spare_picker == null or spare_picker.item_count == 0:
		return
	var id := spare_picker.get_selected_id()
	var spare_compound := spare_compound_for_id(id)
	if not spare_compound.is_empty() and not is_compound_allowed_for_session(spare_compound):
		notice = _I18n.t("pause.compound_not_allowed", {"comp": spare_compound})
		show_inventory()
		return
	var keep: bool = keep_removed.button_pressed if keep_removed != null else true
	if session != null and session.get("vehicle") != null and session.vehicle.exchange_tire(selected_wheel, id, keep):
		notice = _I18n.t("pause.wheel_changed_simple")
		_finish_wheel_action()
	show_inventory()


func discard() -> void:
	if spare_picker == null or spare_picker.item_count == 0:
		return
	var id := spare_picker.get_selected_id()
	if session != null and session.get("vehicle") != null and session.vehicle.discard_spare(id):
		notice = _I18n.t("pause.spare_discarded_mass")
		_finish_wheel_action()
	show_inventory()


func _on_slot_clicked(slot_type: String, index: int, tire_data: Dictionary) -> void:
	if slot_type == "mounted":
		selected_wheel = index
		var wheel_names := _wheel_names()
		notice = _I18n.t("pause.wheel_selected", {"wheel": wheel_names[index]})
		show_inventory()
	elif slot_type == "spare":
		if spare_picker != null and spare_picker.item_count > index:
			spare_picker.select(index)
			notice = _I18n.t("pause.spare_selected", {"id": int(tire_data.get("id", 0))})


func _on_drop_action(data: Dictionary, target_type: String, target_index: int) -> void:
	if session == null or session.get("vehicle") == null:
		return
	var vehicle = session.vehicle
	var inventory = vehicle.tire_inventory
	if inventory == null:
		return

	var src_type: String = str(data.get("source_type", ""))
	var src_idx: int = int(data.get("index", 0))
	var src_tire: Dictionary = data.get("tire", {})
	var src_id: int = int(src_tire.get("id", 0))
	var wheel_names := _wheel_names()

	if src_type == "spare" and target_type == "mounted":
		var dropped_compound := spare_compound_for_id(src_id)
		if not dropped_compound.is_empty() and not is_compound_allowed_for_session(dropped_compound):
			notice = _I18n.t("pause.compound_not_allowed", {"comp": dropped_compound})
			show_inventory()
			return
		var keep: bool = keep_removed.button_pressed if keep_removed != null else true
		if vehicle.exchange_tire(target_index, src_id, keep):
			selected_wheel = target_index
			notice = _I18n.t("pause.wheel_replaced", {"wheel": wheel_names[target_index], "id": src_id})
			_finish_wheel_action()
		show_inventory()
		return

	if src_type == "mounted" and target_type == "mounted":
		if src_idx != target_index and src_idx >= 0 and src_idx < inventory.mounted.size() and target_index >= 0 and target_index < inventory.mounted.size():
			vehicle.sync_tire_inventory()
			var tmp: Dictionary = inventory.mounted[src_idx]
			inventory.mounted[src_idx] = inventory.mounted[target_index]
			inventory.mounted[target_index] = tmp
			vehicle.apply_tire_inventory()
			if vehicle.get("simulation") != null and vehicle.simulation.get("tire_model") != null:
				vehicle.simulation.tire_model.reset_patch(src_idx)
				vehicle.simulation.tire_model.reset_patch(target_index)
			selected_wheel = target_index
			notice = _I18n.t("pause.wheels_rotated", {"w1": wheel_names[src_idx], "w2": wheel_names[target_index]})
			_finish_wheel_action()
		show_inventory()
		return

	if src_type == "mounted" and target_type == "spare":
		if not inventory.spares.is_empty():
			var spare_to_use: int = int(inventory.spares[clampi(target_index, 0, inventory.spares.size() - 1)].id)
			var case3_compound := spare_compound_for_id(spare_to_use)
			if not case3_compound.is_empty() and not is_compound_allowed_for_session(case3_compound):
				notice = _I18n.t("pause.compound_not_allowed", {"comp": case3_compound})
				show_inventory()
				return
			if vehicle.exchange_tire(src_idx, spare_to_use, true):
				selected_wheel = src_idx
				notice = _I18n.t("pause.wheel_stowed_replaced", {"wheel": wheel_names[src_idx], "id": spare_to_use})
				_finish_wheel_action()
		else:
			notice = _I18n.t("pause.no_spares_in_trunk")
		show_inventory()
		return

	if src_type == "spare" and target_type == "bin":
		if vehicle.discard_spare(src_id):
			notice = _I18n.t("pause.spare_discarded_route", {"id": src_id})
			_finish_wheel_action()
		show_inventory()
		return

	if src_type == "mounted" and target_type == "bin":
		if not inventory.spares.is_empty():
			var spare_to_use: int = int(inventory.spares[0].id)
			var case5_compound := spare_compound_for_id(spare_to_use)
			if not case5_compound.is_empty() and not is_compound_allowed_for_session(case5_compound):
				notice = _I18n.t("pause.compound_not_allowed", {"comp": case5_compound})
				show_inventory()
				return
			if vehicle.exchange_tire(src_idx, spare_to_use, false):
				selected_wheel = src_idx
				notice = _I18n.t("pause.mounted_discarded_route", {"wheel": wheel_names[src_idx], "id": spare_to_use})
				_finish_wheel_action()
		else:
			notice = _I18n.t("pause.cannot_discard_without_spare")
		show_inventory()
		return


func _finish_wheel_action() -> void:
	persist()
	if modal.visible and not opened_from_results:
		mark_service_change()
		wheel_action_sound.play()


func get_session_allowed_compound_ids() -> Array:
	if session != null and session.has_method("get_session_allowed_compound_ids"):
		return session.get_session_allowed_compound_ids()
	return []


func get_session_compound_label_overrides() -> Dictionary:
	if session != null and session.has_method("get_session_compound_label_overrides"):
		return session.get_session_compound_label_overrides()
	return {}


func _compound_label(compound_id: String, short: bool = false) -> String:
	return RallyTireCompound.compound_label(compound_id, short, get_session_compound_label_overrides())


func spare_compound_for_id(spare_id: int) -> String:
	if session == null or session.get("vehicle") == null:
		return ""
	var inventory = session.vehicle.tire_inventory
	if inventory == null:
		return ""
	for spare in inventory.spares:
		if int((spare as Dictionary).get("id", -1)) == spare_id:
			return str((spare as Dictionary).get("compound_id", ""))
	return ""


func is_compound_allowed_for_session(compound_id: String) -> bool:
	var allowed := get_session_allowed_compound_ids()
	if allowed.is_empty():
		return true
	return allowed.has(compound_id)


func load_spare_from_stock(tire_id: int) -> void:
	if session == null or session.get("vehicle") == null:
		return
	var vehicle = session.vehicle
	if vehicle.tire_inventory == null or not session.may_service_tires():
		return
	var td: Dictionary = vehicle.tire_inventory.find_tire(tire_id)
	if td.is_empty():
		return
	var scid := str(td.get("compound_id", ""))
	if not is_compound_allowed_for_session(scid):
		notice = _I18n.t("pause.compound_not_allowed", {"comp": scid})
		show_inventory()
		return
	if vehicle.tire_inventory.move_tire(tire_id, "spares"):
		vehicle.apply_tire_inventory()
		notice = _I18n.t("pause.wheel_moved_stock_to_trunk", {"id": tire_id})
		persist()
	show_inventory()


func load_spare(compound: String) -> void:
	if session == null or session.get("vehicle") == null:
		return
	if not is_compound_allowed_for_session(compound):
		notice = _I18n.t("pause.compound_not_allowed", {"comp": compound})
		show_inventory()
		return
	var vehicle = session.vehicle
	if vehicle.tire_inventory != null and vehicle.tire_inventory.has_method("is_pool_mode") and vehicle.tire_inventory.is_pool_mode():
		notice = _I18n.t("pause.pool_no_replenish", {"n": vehicle.tire_inventory.total_count()})
		show_inventory()
		return
	if session.may_service_tires() and vehicle.tire_inventory.spares.size() < vehicle.tire_inventory.capacity:
		vehicle.tire_inventory.spares.append(vehicle.tire_inventory.item(compound, vehicle.fresh_tire_state(compound)))
		vehicle.apply_tire_inventory()
		persist()
	show_inventory()


func persist() -> void:
	if session == null:
		return
	if session.has_method("_save_mounted_tire_condition"):
		session._save_mounted_tire_condition()
	if session.event_manager != null:
		session.event_manager.save()


func _update_header(title_text: String, subtitle_text: String) -> void:
	if header_title != null:
		header_title.text = title_text
	if header_subtitle != null:
		header_subtitle.text = subtitle_text
		header_subtitle.visible = not subtitle_text.is_empty()
	if badge_bottom != null:
		if session != null and session.get("course") != null and session.course.get("elapsed_s") != null:
			var s: float = float(session.course.elapsed_s)
			var time_str := "%d:%02d.%03d" % [int(s) / 60, int(s) % 60, int(s * 1000.0) % 1000]
			badge_bottom.text = _I18n.t("pause.paused_time", {"time": time_str})
		else:
			badge_bottom.text = _I18n.t("pause.paused_badge")
	_update_header_temperatures()


func _add_header_temp_item(parent: HBoxContainer, title: String) -> Dictionary:
	var item := HBoxContainer.new()
	item.add_theme_constant_override("separation", 8)
	item.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	parent.add_child(item)

	var key_lbl := Label.new()
	key_lbl.text = title
	key_lbl.add_theme_font_override("font", _Tokens.get_font("medium"))
	key_lbl.add_theme_font_size_override("font_size", 15)
	key_lbl.add_theme_color_override("font_color", _Tokens.get_color("text_primary"))
	item.add_child(key_lbl)

	var val_lbl := Label.new()
	val_lbl.text = "—"
	val_lbl.add_theme_font_override("font", _Tokens.get_font("data_bold_tight"))
	val_lbl.add_theme_font_size_override("font_size", 18)
	val_lbl.add_theme_color_override("font_color", _Tokens.get_color("text_primary"))
	item.add_child(val_lbl)
	return {"key": key_lbl, "val": val_lbl}


func _update_header_temperatures() -> void:
	var amb_text := "—"
	var track_text := "—"
	if session != null:
		var ew: Variant = session.get("event_weather")
		var v: Variant = session.get("vehicle")
		var sim: Variant = v.get("simulation") if v != null else null
		var tm: Variant = sim.get("thermal_model") if sim != null else null
		var has_ambient := false
		var amb_c := 0.0

		if ew != null and ew.get("current_blend") is Dictionary:
			var blend: Dictionary = ew.current_blend
			if not blend.is_empty() and blend.has("air_c"):
				amb_c = float(blend["air_c"])
				has_ambient = true
		if not has_ambient and tm != null and tm.get("ambient_temperature_c") != null:
			amb_c = float(tm.ambient_temperature_c)
			has_ambient = true
		if has_ambient:
			amb_text = "%d°C" % roundi(amb_c)

		if ew != null and ew.has_method("surface_temperature_at_vehicle"):
			var surf: Variant = ew.call("surface_temperature_at_vehicle")
			if surf is Dictionary and bool((surf as Dictionary).get("ok", false)):
				track_text = "%d°C" % roundi(float((surf as Dictionary).get("celsius", 0.0)))
		if track_text == "—" and has_ambient:
			track_text = "%d°C" % roundi(amb_c)

	if ambient_temp_label != null:
		ambient_temp_label.text = amb_text
	if track_temp_label != null:
		track_temp_label.text = track_text


func _update_telemetry_panel() -> void:
	if telemetry_panel != null and telemetry_panel.has_method("populate"):
		telemetry_panel.populate(session, _compound_label)
