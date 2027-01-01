class_name OptionsView
extends VBoxContainer
## Editorial Options screen with data-driven language selector (ESP default / ENG).

const _Tokens := preload("res://scripts/ui/core/ui_token_registry.gd")
const _Theme := preload("res://scripts/ui/core/ui_theme_builder.gd")
const _Focus := preload("res://scripts/ui/core/ui_focus_navigator.gd")
const _I18n := preload("res://scripts/ui/services/ui_localization_service.gd")

signal language_changed(locale_id: String)
signal back_requested

var general_tab: Button
var controls_tab: Button
var sound_tab := Button.new()
var sound := preload("res://ui/screens/main_menu/sound_view.gd").new()
var camera_tab := Button.new()
var camera := preload("res://ui/screens/main_menu/camera_view.gd").new()
var tabs: Array[Button] = []
var active_tab := 0
var general_panel := VBoxContainer.new()
var controls := preload("res://ui/screens/main_menu/controls_view.gd").new()
var title_label: Label
var section_label: Label
var language_label: Label
var language_option: OptionButton
var language_hint_label: Label
var status_label: Label
var btn_back: Button
var _built := false
var _locale_ids: Array[String] = []


func _ready() -> void:
	_ensure_nodes()
	_I18n.subscribe(_on_locale_changed)
	refresh_translations()


func _exit_tree() -> void:
	_I18n.unsubscribe(_on_locale_changed)


func _ensure_nodes() -> void:
	if _built:
		return
	_built = true
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", 18)

	var header_row := HBoxContainer.new()
	header_row.add_theme_constant_override("separation", 12)
	add_child(header_row)

	title_label = Label.new()
	title_label.name = "OptionsTitle"
	title_label.add_theme_font_override("font", _Tokens.get_font("title"))
	title_label.add_theme_font_size_override("font_size", 24)
	title_label.add_theme_color_override("font_color", _Tokens.get_color("text_primary"))
	header_row.add_child(title_label)
	title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var body := HBoxContainer.new()
	body.size_flags_vertical = SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 32)
	var surface := PanelContainer.new()
	surface.size_flags_vertical = SIZE_EXPAND_FILL
	surface.add_theme_stylebox_override("panel", _Tokens.get_flat_stylebox(
		Color(_Tokens.get_color("bg_surface"), 0.84), _Tokens.get_color("border_card"), 1, 2, 12, 10))
	add_child(surface)
	surface.add_child(body)

	var sidebar := VBoxContainer.new()
	sidebar.add_theme_constant_override("separation", 8)
	body.add_child(sidebar)
	general_tab = Button.new()
	controls_tab = Button.new()
	tabs = [general_tab, controls_tab, sound_tab, camera_tab]
	for tab in tabs:
		sidebar.add_child(tab)
		tab.custom_minimum_size = Vector2(204, 46)
		tab.alignment = HORIZONTAL_ALIGNMENT_LEFT
		tab.focus_entered.connect(_select_tab.bind(tabs.find(tab), false))
		tab.pressed.connect(_select_tab.bind(tabs.find(tab)))

	var divider := ColorRect.new()
	divider.custom_minimum_size.x = 1
	divider.color = _Tokens.get_color("border_subtle")
	divider.mouse_filter = MOUSE_FILTER_IGNORE
	body.add_child(divider)

	body.add_child(general_panel)
	general_panel.custom_minimum_size.x = 840
	var form_col := VBoxContainer.new()
	form_col.size_flags_horizontal = SIZE_EXPAND_FILL
	form_col.add_theme_constant_override("separation", 14)
	general_panel.add_child(form_col)

	section_label = Label.new()
	section_label.name = "SectionGeneral"
	section_label.add_theme_font_override("font", _Tokens.get_font("subtitle"))
	section_label.add_theme_font_size_override("font_size", 14)
	section_label.add_theme_color_override("font_color", _Tokens.get_color("accent_rally"))
	form_col.add_child(section_label)

	var section_rule := ColorRect.new()
	section_rule.custom_minimum_size = Vector2(0, 1)
	section_rule.color = _Tokens.get_color("border_accent")
	section_rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	form_col.add_child(section_rule)

	var lang_row := HBoxContainer.new()
	lang_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lang_row.add_theme_constant_override("separation", 24)
	form_col.add_child(lang_row)

	var lang_text_col := VBoxContainer.new()
	lang_text_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lang_text_col.add_theme_constant_override("separation", 4)
	lang_row.add_child(lang_text_col)

	language_label = Label.new()
	language_label.name = "LanguageLabel"
	language_label.add_theme_font_override("font", _Tokens.get_font("button"))
	language_label.add_theme_font_size_override("font_size", 18)
	language_label.add_theme_color_override("font_color", _Tokens.get_color("text_primary"))
	lang_text_col.add_child(language_label)

	language_hint_label = Label.new()
	language_hint_label.name = "LanguageHint"
	language_hint_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	language_hint_label.add_theme_font_override("font", _Tokens.get_font("regular"))
	language_hint_label.add_theme_font_size_override("font_size", 12)
	language_hint_label.add_theme_color_override("font_color", _Tokens.get_color("text_muted"))
	lang_text_col.add_child(language_hint_label)

	language_option = OptionButton.new()
	language_option.name = "LanguageOption"
	language_option.custom_minimum_size = Vector2(150, 42)
	language_option.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	language_option.focus_mode = Control.FOCUS_ALL
	_Theme.apply_option_button(language_option, 15, 16, 8)
	_populate_languages()
	language_option.item_selected.connect(_on_language_item_selected)
	lang_row.add_child(language_option)

	var row_rule := ColorRect.new()
	row_rule.custom_minimum_size = Vector2(0, 1)
	row_rule.color = _Tokens.get_color("border_subtle")
	row_rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	form_col.add_child(row_rule)

	status_label = Label.new()
	status_label.name = "OptionsStatus"
	status_label.add_theme_font_override("font", _Tokens.get_font("medium"))
	status_label.add_theme_font_size_override("font_size", 12)
	status_label.add_theme_color_override("font_color", _Tokens.get_color("text_gold_soft"))
	status_label.text = ""
	form_col.add_child(status_label)

	controls.custom_minimum_size.x = 840
	body.add_child(controls)
	controls.hide()
	sound.custom_minimum_size.x = 840
	body.add_child(sound)
	sound.hide()
	camera.custom_minimum_size.x = 840
	body.add_child(camera)
	camera.hide()

	var bottom_bar := HBoxContainer.new()
	bottom_bar.add_theme_constant_override("separation", 16)
	add_child(bottom_bar)

	btn_back = Button.new()
	btn_back.name = "BackButton"
	btn_back.custom_minimum_size = Vector2(150, 42)
	btn_back.focus_mode = Control.FOCUS_ALL
	_Theme.apply_tone_button(btn_back, "chrome", 16, 18, 10)
	btn_back.pressed.connect(func() -> void: back_requested.emit())
	bottom_bar.add_child(btn_back)

	var bar_spacer := Control.new()
	bar_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar_spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bottom_bar.add_child(bar_spacer)

	refresh_translations()
	_select_tab(0, false)


func _populate_languages() -> void:
	language_option.clear()
	_locale_ids.clear()
	var current := _I18n.get_locale()
	var selected_idx := 0
	var locales := _I18n.get_supported_locales()
	for i in locales.size():
		var entry := locales[i]
		var lid := str(entry.get("id", "es"))
		var code := str(entry.get("code", lid.to_upper()))
		language_option.add_item(code, i)
		_locale_ids.append(lid)
		if lid == current:
			selected_idx = i
	language_option.select(selected_idx)


func _on_language_item_selected(index: int) -> void:
	if index < 0 or index >= _locale_ids.size():
		return
	var target_id := _locale_ids[index]
	_I18n.set_locale(target_id, true)
	if status_label != null:
		status_label.text = _I18n.t("options.saved_notice")
	language_changed.emit(target_id)


func _on_locale_changed(_locale_id: String) -> void:
	refresh_translations()


func refresh_translations() -> void:
	if not _built:
		return
	general_tab.text = _I18n.t("options.section_general")
	controls_tab.text = _I18n.t("controls.title")
	controls.refresh()
	sound_tab.text = _I18n.t("sound.title").to_upper()
	sound.refresh()
	camera_tab.text = _I18n.t("camera.title").to_upper()
	camera.refresh()
	if title_label != null:
		title_label.text = _I18n.t("options.title").to_upper()
	if section_label != null:
		section_label.text = _I18n.t("options.section_general")
	if language_label != null:
		language_label.text = _I18n.t("options.language_label")
	if language_hint_label != null:
		language_hint_label.text = _I18n.t("options.language_hint")
	if btn_back != null:
		btn_back.text = _I18n.t("common.back")
	if language_option != null:
		var current := _I18n.get_locale()
		for i in _locale_ids.size():
			if _locale_ids[i] == current:
				if language_option.selected != i:
					language_option.select(i)
				break


func clear_status() -> void:
	_select_tab(0, false)
	if status_label != null:
		status_label.text = ""


func _input(event: InputEvent) -> void:
	if not is_visible_in_tree() or not controls.pending.is_empty() or language_option.get_popup().visible or sound.preset.get_popup().visible:
		return
	if event is InputEventJoypadButton and event.pressed and event.button_index in [JOY_BUTTON_LEFT_SHOULDER, JOY_BUTTON_RIGHT_SHOULDER]:
		var step := 1 if event.button_index == JOY_BUTTON_RIGHT_SHOULDER else -1
		_select_tab(wrapi(active_tab + step, 0, tabs.size()))
		get_viewport().set_input_as_handled()


func show_sound() -> void:
	_select_tab(2)


func show_camera() -> void:
	_select_tab(3)


func _select_tab(index: int, focus := true) -> void:
	active_tab = index
	general_panel.visible = index == 0
	controls.visible = index == 1
	sound.visible = index == 2
	camera.visible = index == 3
	for i in tabs.size():
		_Theme.apply_tone_button(tabs[i], "accent" if i == index else "muted", 16)
	wire_focus()
	if focus:
		_entry().grab_focus.call_deferred()


func _entry() -> Control:
	if camera.visible:
		return camera.first_focus()
	if sound.visible:
		return sound.preset
	return controls.transmission if controls.visible else language_option


func wire_focus() -> void:
	_Focus.wire_vertical_cycle(tabs + [btn_back])
	for tab in tabs:
		tab.focus_neighbor_right = tab.get_path_to(_entry())
	if camera.visible:
		camera.wire_focus(camera_tab, btn_back)
	elif sound.visible:
		sound.wire_focus(sound_tab, btn_back)
	elif controls.visible:
		controls.wire_focus(controls_tab, btn_back)
	else:
		language_option.focus_neighbor_left = language_option.get_path_to(general_tab)
		language_option.focus_neighbor_top = language_option.get_path_to(general_tab)
		language_option.focus_neighbor_bottom = language_option.get_path_to(btn_back)


func get_default_focus_control() -> Control:
	return tabs[active_tab]
