class_name OptionsView
extends VBoxContainer
## Editorial Options screen with data-driven language selector (ESP default / ENG).

const _Tokens := preload("res://scripts/ui/core/ui_token_registry.gd")
const _Theme := preload("res://scripts/ui/core/ui_theme_builder.gd")
const _Focus := preload("res://scripts/ui/core/ui_focus_navigator.gd")
const _I18n := preload("res://scripts/ui/services/ui_localization_service.gd")

signal language_changed(locale_id: String)
signal back_requested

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

	var top_spacer := Control.new()
	top_spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	top_spacer.custom_minimum_size = Vector2(0, 12)
	top_spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(top_spacer)

	# Centered single-column editorial form (no nested card sprawl)
	var center_hbox := HBoxContainer.new()
	center_hbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	center_hbox.alignment = BoxContainer.ALIGNMENT_CENTER
	add_child(center_hbox)

	var form_col := VBoxContainer.new()
	form_col.custom_minimum_size = Vector2(560, 0)
	form_col.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	form_col.add_theme_constant_override("separation", 14)
	center_hbox.add_child(form_col)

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

	var bottom_spacer := Control.new()
	bottom_spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	bottom_spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bottom_spacer)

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
	wire_focus()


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
	if status_label != null:
		status_label.text = ""


func wire_focus() -> void:
	if language_option != null and btn_back != null:
		_Focus.wire_vertical_cycle([language_option, btn_back])


func get_default_focus_control() -> Control:
	return language_option
