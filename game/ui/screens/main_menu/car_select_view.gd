class_name CarSelectView
extends VBoxContainer
## Editorial car selector view with livery palette and inline technical specs strip.

const _Tokens := preload("res://scripts/ui/core/ui_token_registry.gd")
const _Theme := preload("res://scripts/ui/core/ui_theme_builder.gd")
const _I18n := preload("res://scripts/ui/services/ui_localization_service.gd")

signal car_pressed(car_key: String)
signal confirm_pressed
signal back_requested
signal livery_selected(livery_id: String)
signal livery_cycled(delta: int)

var car_title: Label
var car_scroll: ScrollContainer
var car_buttons: Array[Button] = []
var btn_back: Button
var btn_confirm: Button

var livery_panel: PanelContainer
var livery_name_label: Label
var livery_hex_label: Label
var livery_buttons: Array[Button] = []
var btn_livery_prev: Button
var btn_livery_next: Button

var preview_car_title: Label
var preview_engine_label: Label
var preview_car_category: Label
var preview_layout_badge: Label
var preview_difficulty_badge_box: PanelContainer
var preview_difficulty_badge: Label
var preview_handling_note: Label

const _DEFAULT_DIFFICULTY_TIERS := [
	{"id": "easy", "label": "FÁCIL", "color_token": "status_success", "order": 1},
	{"id": "medium", "label": "INTERMEDIO", "color_token": "status_warning", "order": 2},
	{"id": "hard", "label": "DIFÍCIL", "color_token": "status_danger", "order": 3},
]

var spec_power_val: Label
var spec_power_sub: Label
var spec_gears_val: Label
var spec_gears_sub: Label
var spec_wb_val: Label
var spec_wb_sub: Label
var spec_track_val: Label
var spec_track_sub: Label
var spec_mass_val: Label
var spec_mass_sub: Label
var spec_layout_val: Label
var spec_layout_sub: Label

var _car_header: HBoxContainer
var _car_sub: Label
var _cars_vbox: VBoxContainer
var _swatch_row: HBoxContainer
var _livery_hint_lbl: Label
var _spec_title_labels: Dictionary = {}
var _tier_header_labels: Dictionary = {}
var _last_specs: Dictionary = {}
var _initialized: bool = false


func _ready() -> void:
	_ensure_nodes()
	_I18n.subscribe(_on_locale_changed)
	refresh_translations()


func _exit_tree() -> void:
	_I18n.unsubscribe(_on_locale_changed)


func _on_locale_changed(_locale_id: String) -> void:
	refresh_translations()


func refresh_translations() -> void:
	if not _initialized:
		return
	if _livery_hint_lbl != null:
		_livery_hint_lbl.text = "◀ / ▶  " + _I18n.t("car_select.livery_change")
	if btn_back != null:
		btn_back.text = _I18n.t("car_select.back")
	if btn_confirm != null:
		btn_confirm.text = _I18n.t("car_select.confirm")
	for key in _spec_title_labels:
		var lbl: Label = _spec_title_labels[key] as Label
		if lbl != null and is_instance_valid(lbl):
			lbl.text = _I18n.t("car_select." + str(key)).to_upper()
	for tid in _tier_header_labels:
		var lbl: Label = _tier_header_labels[tid] as Label
		if lbl != null and is_instance_valid(lbl):
			lbl.text = _tier_label_for(str(tid))
	if not _last_specs.is_empty():
		var gc := int(_last_specs.get("gears_count", 0))
		if gc > 0 and spec_gears_val != null:
			spec_gears_val.text = _I18n.t("car_select.spec_gears_val", {"n": gc})


func _tier_label_for(tid: String, fallback: String = "") -> String:
	var key := "car_select.tier_" + tid.to_lower()
	return _I18n.t(key, {}, fallback if not fallback.is_empty() else tid.to_upper())


func _ensure_nodes() -> void:
	if _initialized:
		return
	_initialized = true
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", 12)

	var c_accent := _Tokens.get_color("accent_rally")
	var c_text := _Tokens.get_color("text_primary")
	var c_muted := _Tokens.get_color("text_muted")
	var c_gold_soft := _Tokens.get_color("text_gold_soft")

	_car_header = get_node_or_null("CarHeader") as HBoxContainer
	if _car_header == null:
		_car_header = HBoxContainer.new()
		_car_header.name = "CarHeader"
		add_child(_car_header)

	car_title = _car_header.get_node_or_null("CarTitle") as Label
	if car_title == null:
		car_title = Label.new()
		car_title.name = "CarTitle"
		_car_header.add_child(car_title)
	car_title.text = "Select Car"
	car_title.add_theme_font_override("font", _Tokens.get_font("title"))
	car_title.add_theme_font_size_override("font_size", 18)
	car_title.add_theme_color_override("font_color", c_accent)

	_car_sub = _car_header.get_node_or_null("CarSubtitle") as Label
	if _car_sub == null:
		_car_sub = Label.new()
		_car_sub.name = "CarSubtitle"
		_car_header.add_child(_car_sub)
	_car_sub.text = "   · Selección de vehículo y especificaciones de homologación"
	_car_sub.add_theme_font_override("font", _Tokens.get_font("subtitle"))
	_car_sub.add_theme_font_size_override("font_size", 13)
	_car_sub.add_theme_color_override("font_color", c_muted)

	var main_split := get_node_or_null("MainSplit") as HBoxContainer
	if main_split == null:
		main_split = HBoxContainer.new()
		main_split.name = "MainSplit"
		add_child(main_split)
	main_split.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	main_split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	main_split.add_theme_constant_override("separation", 28)

	# Left column: vehicle list
	var list_vbox := main_split.get_node_or_null("ListColumn") as VBoxContainer
	if list_vbox == null:
		list_vbox = VBoxContainer.new()
		list_vbox.name = "ListColumn"
		main_split.add_child(list_vbox)
	list_vbox.custom_minimum_size = Vector2(280, 0)
	list_vbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
	list_vbox.add_theme_constant_override("separation", 8)

	car_scroll = list_vbox.get_node_or_null("CarScroll") as ScrollContainer
	if car_scroll == null:
		car_scroll = ScrollContainer.new()
		car_scroll.name = "CarScroll"
		list_vbox.add_child(car_scroll)
	car_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	car_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	car_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	car_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	car_scroll.follow_focus = true
	_Theme.apply_scroll_container(car_scroll)

	var cars_margin := car_scroll.get_node_or_null("CarsMargin") as MarginContainer
	if cars_margin == null:
		cars_margin = MarginContainer.new()
		cars_margin.name = "CarsMargin"
		car_scroll.add_child(cars_margin)
	cars_margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cars_margin.add_theme_constant_override("margin_left", 0)
	cars_margin.add_theme_constant_override("margin_right", 8)
	cars_margin.add_theme_constant_override("margin_top", 4)
	cars_margin.add_theme_constant_override("margin_bottom", 4)

	_cars_vbox = cars_margin.get_node_or_null("CarsVBox") as VBoxContainer
	if _cars_vbox == null:
		_cars_vbox = VBoxContainer.new()
		_cars_vbox.name = "CarsVBox"
		cars_margin.add_child(_cars_vbox)
	_cars_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_cars_vbox.add_theme_constant_override("separation", 4)

	# Right column: showroom title, livery bar, specs strip
	var right_vbox := main_split.get_node_or_null("RightColumn") as VBoxContainer
	if right_vbox == null:
		right_vbox = VBoxContainer.new()
		right_vbox.name = "RightColumn"
		main_split.add_child(right_vbox)
	right_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right_vbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right_vbox.add_theme_constant_override("separation", 10)

	var title_bar := right_vbox.get_node_or_null("TitleBar") as HBoxContainer
	if title_bar == null:
		title_bar = HBoxContainer.new()
		title_bar.name = "TitleBar"
		right_vbox.add_child(title_bar)
	title_bar.alignment = BoxContainer.ALIGNMENT_CENTER
	title_bar.add_theme_constant_override("separation", 12)

	var balance_sp := title_bar.get_node_or_null("BalanceSpacer") as Control
	if balance_sp == null:
		balance_sp = Control.new()
		balance_sp.name = "BalanceSpacer"
		title_bar.add_child(balance_sp)
	balance_sp.custom_minimum_size = Vector2(54, 0)
	balance_sp.mouse_filter = Control.MOUSE_FILTER_IGNORE
	balance_sp.hide()

	var title_vbox := title_bar.get_node_or_null("TitleVBox") as VBoxContainer
	if title_vbox == null:
		title_vbox = VBoxContainer.new()
		title_vbox.name = "TitleVBox"
		title_bar.add_child(title_vbox)
	title_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_vbox.add_theme_constant_override("separation", 2)

	preview_car_title = title_vbox.get_node_or_null("PreviewTitle") as Label
	if preview_car_title == null:
		preview_car_title = Label.new()
		preview_car_title.name = "PreviewTitle"
		title_vbox.add_child(preview_car_title)
	preview_car_title.text = "---"
	preview_car_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	preview_car_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	preview_car_title.add_theme_font_override("font", _Tokens.get_font("subtitle"))
	preview_car_title.add_theme_font_size_override("font_size", 30)
	preview_car_title.add_theme_color_override("font_color", _Tokens.get_color("text_white"))
	preview_car_title.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.75))
	preview_car_title.add_theme_constant_override("shadow_offset_y", 2)

	preview_engine_label = title_vbox.get_node_or_null("PreviewEngine") as Label
	if preview_engine_label == null:
		preview_engine_label = Label.new()
		preview_engine_label.name = "PreviewEngine"
		title_vbox.add_child(preview_engine_label)
	preview_engine_label.text = ""
	preview_engine_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	preview_engine_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	preview_engine_label.add_theme_font_override("font", _Tokens.get_font("logo"))
	preview_engine_label.add_theme_font_size_override("font_size", 46)
	preview_engine_label.add_theme_color_override("font_color", c_accent)
	preview_engine_label.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.85))
	preview_engine_label.add_theme_constant_override("shadow_offset_y", 3)

	preview_car_category = title_vbox.get_node_or_null("PreviewCategory") as Label
	if preview_car_category == null:
		preview_car_category = Label.new()
		preview_car_category.name = "PreviewCategory"
		title_vbox.add_child(preview_car_category)
	preview_car_category.text = _I18n.t("car_select.spec_header")
	preview_car_category.add_theme_font_override("font", _Tokens.get_font("regular"))
	preview_car_category.add_theme_font_size_override("font_size", 10)
	preview_car_category.add_theme_color_override("font_color", c_muted)
	preview_car_category.hide()

	var diff_row := title_vbox.get_node_or_null("DifficultyRow") as HBoxContainer
	if diff_row == null:
		diff_row = HBoxContainer.new()
		diff_row.name = "DifficultyRow"
		title_vbox.add_child(diff_row)
	diff_row.alignment = BoxContainer.ALIGNMENT_END
	diff_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	diff_row.add_theme_constant_override("separation", 10)
	diff_row.hide()

	preview_handling_note = diff_row.get_node_or_null("HandlingNote") as Label
	if preview_handling_note == null:
		preview_handling_note = Label.new()
		preview_handling_note.name = "HandlingNote"
		diff_row.add_child(preview_handling_note)
	preview_handling_note.text = ""
	preview_handling_note.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	preview_handling_note.add_theme_font_override("font", _Tokens.get_font("medium"))
	preview_handling_note.add_theme_font_size_override("font_size", 12)
	preview_handling_note.add_theme_color_override("font_color", c_text)
	preview_handling_note.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.80))
	preview_handling_note.add_theme_constant_override("shadow_offset_y", 1)

	preview_difficulty_badge_box = diff_row.get_node_or_null("DifficultyBadgeBox") as PanelContainer
	if preview_difficulty_badge_box == null:
		preview_difficulty_badge_box = PanelContainer.new()
		preview_difficulty_badge_box.name = "DifficultyBadgeBox"
		diff_row.add_child(preview_difficulty_badge_box)

	preview_difficulty_badge = preview_difficulty_badge_box.get_node_or_null("DifficultyBadge") as Label
	if preview_difficulty_badge == null:
		preview_difficulty_badge = Label.new()
		preview_difficulty_badge.name = "DifficultyBadge"
		preview_difficulty_badge_box.add_child(preview_difficulty_badge)
	preview_difficulty_badge.text = _I18n.t("car_select.tier_easy")
	preview_difficulty_badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	preview_difficulty_badge.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	preview_difficulty_badge.add_theme_font_override("font", _Tokens.get_font("subtitle"))
	preview_difficulty_badge.add_theme_font_size_override("font_size", 13)
	_apply_difficulty_badge_style(_I18n.t("car_select.tier_easy"), "status_success")

	var badge_box := title_bar.get_node_or_null("LayoutBadgeBox") as PanelContainer
	if badge_box == null:
		badge_box = PanelContainer.new()
		badge_box.name = "LayoutBadgeBox"
		title_bar.add_child(badge_box)
	badge_box.custom_minimum_size = Vector2(54, 30)
	badge_box.add_theme_stylebox_override(
		"panel",
		_Tokens.get_flat_stylebox(_Tokens.get_color("bg_card"), Color(c_accent, 0.75), 1, _Tokens.get_radius("default"), 8, 2)
	)

	preview_layout_badge = badge_box.get_node_or_null("LayoutBadge") as Label
	if preview_layout_badge == null:
		preview_layout_badge = Label.new()
		preview_layout_badge.name = "LayoutBadge"
		badge_box.add_child(preview_layout_badge)
	preview_layout_badge.text = "FR"
	preview_layout_badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	preview_layout_badge.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	preview_layout_badge.add_theme_font_override("font", _Tokens.get_font("subtitle"))
	preview_layout_badge.add_theme_font_size_override("font_size", 16)
	preview_layout_badge.add_theme_color_override("font_color", c_gold_soft)
	badge_box.hide()

	var showroom_sp := right_vbox.get_node_or_null("ShowroomSpacer") as Control
	if showroom_sp == null:
		showroom_sp = Control.new()
		showroom_sp.name = "ShowroomSpacer"
		right_vbox.add_child(showroom_sp)
	showroom_sp.size_flags_vertical = Control.SIZE_EXPAND_FILL

	# Livery bar
	livery_panel = right_vbox.get_node_or_null("LiveryPanel") as PanelContainer
	if livery_panel == null:
		livery_panel = PanelContainer.new()
		livery_panel.name = "LiveryPanel"
		right_vbox.add_child(livery_panel)
	livery_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	livery_panel.add_theme_stylebox_override(
		"panel",
		_Tokens.get_flat_stylebox(Color(0.04, 0.055, 0.08, 0.90), _Tokens.get_color("border_subtle"), 1, _Tokens.get_radius("default"), 16, 9)
	)

	var livery_vbox := livery_panel.get_node_or_null("LiveryVBox") as VBoxContainer
	if livery_vbox == null:
		livery_vbox = VBoxContainer.new()
		livery_vbox.name = "LiveryVBox"
		livery_panel.add_child(livery_vbox)
	livery_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	livery_vbox.add_theme_constant_override("separation", 7)

	var livery_header := livery_vbox.get_node_or_null("LiveryHeader") as HBoxContainer
	if livery_header == null:
		livery_header = HBoxContainer.new()
		livery_header.name = "LiveryHeader"
		livery_vbox.add_child(livery_header)
	livery_header.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	livery_header.add_theme_constant_override("separation", 10)

	var livery_tag := Label.new()
	livery_tag.text = "COLOR / LIVERY"
	livery_tag.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	livery_tag.add_theme_font_override("font", _Tokens.get_font("medium"))
	livery_tag.add_theme_font_size_override("font_size", 9)
	livery_tag.add_theme_color_override("font_color", c_muted)
	livery_tag.hide()
	livery_header.add_child(livery_tag)

	livery_name_label = Label.new()
	livery_name_label.text = "---"
	livery_name_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	livery_name_label.add_theme_font_override("font", _Tokens.get_font("subtitle"))
	livery_name_label.add_theme_font_size_override("font_size", 15)
	livery_name_label.add_theme_color_override("font_color", c_text)
	livery_name_label.hide()
	livery_header.add_child(livery_name_label)

	livery_hex_label = Label.new()
	livery_hex_label.text = ""
	livery_hex_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	livery_hex_label.add_theme_font_override("font", _Tokens.get_font("medium"))
	livery_hex_label.add_theme_font_size_override("font_size", 10)
	livery_hex_label.add_theme_color_override("font_color", c_gold_soft)
	livery_hex_label.hide()
	livery_header.add_child(livery_hex_label)

	var liv_sp := Control.new()
	liv_sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	livery_header.add_child(liv_sp)

	var livery_hint := Label.new()
	_livery_hint_lbl = livery_hint
	livery_hint.text = "◀ / ▶  " + _I18n.t("car_select.livery_change")
	livery_hint.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	livery_hint.add_theme_font_override("font", _Tokens.get_font("medium"))
	livery_hint.add_theme_font_size_override("font_size", 9)
	livery_hint.add_theme_color_override("font_color", Color(c_muted, 0.80))
	livery_header.add_child(livery_hint)

	btn_livery_prev = Button.new()
	btn_livery_prev.text = "◀"
	btn_livery_prev.custom_minimum_size = Vector2(28, 22)
	btn_livery_prev.focus_mode = Control.FOCUS_NONE
	_Theme.apply_tone_button(btn_livery_prev, "chrome", 11, 4, 2)
	btn_livery_prev.add_theme_color_override("font_hover_color", c_accent)
	btn_livery_prev.add_theme_color_override("font_focus_color", c_accent)
	btn_livery_prev.pressed.connect(func() -> void: livery_cycled.emit(-1))
	livery_header.add_child(btn_livery_prev)

	btn_livery_next = Button.new()
	btn_livery_next.text = "▶"
	btn_livery_next.custom_minimum_size = Vector2(28, 22)
	btn_livery_next.focus_mode = Control.FOCUS_NONE
	_Theme.apply_tone_button(btn_livery_next, "chrome", 11, 4, 2)
	btn_livery_next.add_theme_color_override("font_hover_color", c_accent)
	btn_livery_next.add_theme_color_override("font_focus_color", c_accent)
	btn_livery_next.pressed.connect(func() -> void: livery_cycled.emit(1))
	livery_header.add_child(btn_livery_next)

	_swatch_row = HBoxContainer.new()
	_swatch_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_swatch_row.add_theme_constant_override("separation", 6)
	livery_vbox.add_child(_swatch_row)

	# Technical specs strip
	var specs_panel := right_vbox.get_node_or_null("SpecsPanel") as PanelContainer
	if specs_panel == null:
		specs_panel = PanelContainer.new()
		specs_panel.name = "SpecsPanel"
		right_vbox.add_child(specs_panel)
	specs_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	specs_panel.add_theme_stylebox_override(
		"panel",
		_Tokens.get_flat_stylebox(Color(0.04, 0.055, 0.08, 0.90), _Tokens.get_color("border_subtle"), 1, _Tokens.get_radius("default"), 16, 10)
	)

	var specs_strip := HBoxContainer.new()
	specs_strip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	specs_strip.add_theme_constant_override("separation", 12)
	specs_panel.add_child(specs_strip)

	spec_power_val = Label.new()
	spec_power_sub = Label.new()
	specs_strip.add_child(_make_spec_item(_I18n.t("car_select.spec_power"), spec_power_val, spec_power_sub, 1.0, "spec_power"))
	specs_strip.add_child(_make_spec_divider())

	spec_gears_val = Label.new()
	spec_gears_sub = Label.new()
	specs_strip.add_child(_make_spec_item(_I18n.t("car_select.spec_gears"), spec_gears_val, spec_gears_sub, 1.0, "spec_gears"))
	specs_strip.add_child(_make_spec_divider())

	# Nodos ocultos de Batalla y Trochas (mantenidos por compatibilidad de API)
	spec_wb_val = Label.new()
	spec_wb_sub = Label.new()
	spec_track_val = Label.new()
	spec_track_sub = Label.new()
	var hidden_specs := Control.new()
	hidden_specs.hide()
	hidden_specs.add_child(spec_wb_val)
	hidden_specs.add_child(spec_wb_sub)
	hidden_specs.add_child(spec_track_val)
	hidden_specs.add_child(spec_track_sub)
	specs_strip.add_child(hidden_specs)

	spec_mass_val = Label.new()
	spec_mass_sub = Label.new()
	specs_strip.add_child(_make_spec_item(_I18n.t("car_select.spec_mass"), spec_mass_val, spec_mass_sub, 1.0, "spec_mass"))
	specs_strip.add_child(_make_spec_divider())

	spec_layout_val = Label.new()
	spec_layout_sub = Label.new()
	specs_strip.add_child(_make_spec_item(_I18n.t("car_select.spec_layout"), spec_layout_val, spec_layout_sub, 1.0, "spec_layout"))

	# Bottom bar
	var bottom_bar := get_node_or_null("BottomBar") as HBoxContainer
	if bottom_bar == null:
		bottom_bar = HBoxContainer.new()
		bottom_bar.name = "BottomBar"
		add_child(bottom_bar)
	bottom_bar.add_theme_constant_override("separation", 16)

	btn_back = bottom_bar.get_node_or_null("BackButton") as Button
	if btn_back == null:
		btn_back = Button.new()
		btn_back.name = "BackButton"
		bottom_bar.add_child(btn_back)
	btn_back.text = _I18n.t("car_select.back")
	btn_back.custom_minimum_size = Vector2(140, 42)
	_Theme.apply_tone_button(btn_back, "chrome", 16, 18, 10)
	btn_back.pressed.connect(func() -> void: back_requested.emit())

	var bot_sp := bottom_bar.get_node_or_null("Spacer") as Control
	if bot_sp == null:
		bot_sp = Control.new()
		bot_sp.name = "Spacer"
		bottom_bar.add_child(bot_sp)
	bot_sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	btn_confirm = bottom_bar.get_node_or_null("ConfirmButton") as Button
	if btn_confirm == null:
		btn_confirm = Button.new()
		btn_confirm.name = "ConfirmButton"
		bottom_bar.add_child(btn_confirm)
	btn_confirm.text = _I18n.t("car_select.confirm")
	btn_confirm.custom_minimum_size = Vector2(264, 44)
	_Theme.apply_tone_button(btn_confirm, "gold", 17, 24, 11)
	btn_confirm.pressed.connect(func() -> void: confirm_pressed.emit())


func populate_vehicles(vehicles: Dictionary, cdi_mode: bool, cdi_cars: Array, difficulty_tiers: Array = []) -> void:
	_ensure_nodes()
	_car_header.visible = false
	_car_sub.visible = false
	for child in _cars_vbox.get_children():
		_cars_vbox.remove_child(child)
		child.queue_free()
	car_buttons.clear()

	var tiers: Array = difficulty_tiers if not difficulty_tiers.is_empty() else _DEFAULT_DIFFICULTY_TIERS
	var sorted_tiers: Array = tiers.duplicate()
	sorted_tiers.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a.get("order", 99)) < int(b.get("order", 99))
	)

	var grouped: Dictionary = {}
	for t in sorted_tiers:
		grouped[str(t.get("id", ""))] = []
	var fallback_tier := str(sorted_tiers[0].get("id", "medium")) if not sorted_tiers.is_empty() else "medium"

	for car_key in vehicles:
		if cdi_mode and car_key not in cdi_cars:
			continue
		var v_data: Dictionary = vehicles[car_key]
		var tid := str(v_data.get("DifficultyTier", fallback_tier))
		if not grouped.has(tid):
			tid = fallback_tier
		(grouped[tid] as Array).append({
			"key": str(car_key),
			"rank": int(v_data.get("DifficultyRank", 999)),
			"data": v_data,
		})

	_tier_header_labels.clear()
	var first_group := true
	for t in sorted_tiers:
		var tid := str(t.get("id", ""))
		var entries: Array = grouped.get(tid, [])
		if entries.is_empty():
			continue
		entries.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			return int(a.get("rank", 999)) < int(b.get("rank", 999))
		)
		var tier_label := _tier_label_for(tid, str(t.get("label", tid.to_upper())))
		var tier_color := _Tokens.get_color(str(t.get("color_token", "accent_rally")))
		var th := _make_tier_header(tier_label, tier_color, first_group)
		var th_lbl := th.find_children("*", "Label", true, false)
		if not th_lbl.is_empty():
			_tier_header_labels[tid] = th_lbl[0]
		_cars_vbox.add_child(th)
		first_group = false

		for entry in entries:
			var k := str(entry.get("key", ""))
			var v_data: Dictionary = entry.get("data", {})
			var btn := Button.new()
			btn.text = str(v_data.get("DisplayName", k))
			btn.set_meta("car_key", k)
			btn.set_meta("difficulty_tier", tid)
			btn.set_meta("difficulty_color", tier_color)
			btn.custom_minimum_size = Vector2(0, 42)
			btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
			btn.pressed.connect(func() -> void: car_pressed.emit(k))

			var strip := ColorRect.new()
			strip.name = "TierStrip"
			strip.color = Color(tier_color, 0.65)
			strip.mouse_filter = Control.MOUSE_FILTER_IGNORE
			strip.set_anchors_preset(Control.PRESET_LEFT_WIDE)
			strip.offset_left = 0.0
			strip.offset_right = 3.0
			strip.offset_top = 6.0
			strip.offset_bottom = -6.0
			btn.add_child(strip)

			_cars_vbox.add_child(btn)
			car_buttons.append(btn)


func _make_tier_header(label_text: String, tier_color: Color, is_first: bool) -> Control:
	var margin := MarginContainer.new()
	margin.name = "TierHeader_" + label_text
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_theme_constant_override("margin_top", 2 if is_first else 10)
	margin.add_theme_constant_override("margin_bottom", 2)
	margin.add_theme_constant_override("margin_left", 2)
	margin.add_theme_constant_override("margin_right", 2)

	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 8)
	margin.add_child(row)

	var bar := ColorRect.new()
	bar.custom_minimum_size = Vector2(4, 13)
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar.color = tier_color
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(bar)

	var lbl := Label.new()
	lbl.text = label_text
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	lbl.add_theme_font_override("font", _Tokens.get_font("subtitle"))
	lbl.add_theme_font_size_override("font_size", 13)
	lbl.add_theme_color_override("font_color", tier_color)
	row.add_child(lbl)

	var line := ColorRect.new()
	line.custom_minimum_size = Vector2(0, 1)
	line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	line.color = Color(tier_color, 0.30)
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(line)
	return margin


func _apply_difficulty_badge_style(label_text: String, color_token: String) -> void:
	if preview_difficulty_badge == null or preview_difficulty_badge_box == null:
		return
	var tier_color := _Tokens.get_color(color_token)
	preview_difficulty_badge.text = label_text
	preview_difficulty_badge.add_theme_color_override("font_color", tier_color)
	preview_difficulty_badge_box.add_theme_stylebox_override(
		"panel",
		_Tokens.get_flat_stylebox(Color(tier_color, 0.16), Color(tier_color, 0.75), 1, _Tokens.get_radius("pill"), 10, 3)
	)


func populate_liveries(liveries: Array) -> void:
	_ensure_nodes()
	for child in _swatch_row.get_children():
		_swatch_row.remove_child(child)
		child.queue_free()
	livery_buttons.clear()
	for entry in liveries:
		var lid := str(entry.get("id", ""))
		var lname := str(entry.get("name", lid))
		var lhex := str(entry.get("hex", "#FFFFFF"))
		var sbtn := Button.new()
		sbtn.text = ""
		sbtn.tooltip_text = "%s (%s)" % [lname, lhex]
		sbtn.custom_minimum_size = Vector2(24, 24)
		sbtn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		sbtn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		sbtn.set_meta("livery_id", lid)
		sbtn.set_meta("livery_name", lname)
		sbtn.set_meta("livery_hex", lhex)
		var target_lid := lid
		sbtn.pressed.connect(func() -> void: livery_selected.emit(target_lid))
		sbtn.focus_entered.connect(func() -> void: livery_selected.emit(target_lid))
		_swatch_row.add_child(sbtn)
		livery_buttons.append(sbtn)


func update_car_list_visuals(selected_car_key: String) -> void:
	for btn in car_buttons:
		var is_sel := (str(btn.get_meta("car_key", "")) == selected_car_key)
		_Theme.apply_editorial_item(btn, is_sel, 17, 9)
		btn.add_theme_font_override("font", _Tokens.get_font("subtitle"))
		if is_sel:
			btn.add_theme_font_size_override("font_size", 19)
		var strip := btn.get_node_or_null("TierStrip") as ColorRect
		if strip != null:
			var c: Color = btn.get_meta("difficulty_color", _Tokens.get_color("accent_rally"))
			strip.color = c if is_sel else Color(c, 0.50)


func update_livery_visuals(selected_livery_id: String, livery_entry: Dictionary) -> void:
	if livery_name_label != null:
		livery_name_label.text = str(livery_entry.get("name", "---")).to_upper()
	if livery_hex_label != null:
		livery_hex_label.text = str(livery_entry.get("hex", ""))
	var accent := _Tokens.get_color("accent_rally")
	var r := _Tokens.get_radius("technical")
	for btn in livery_buttons:
		var lid := str(btn.get_meta("livery_id", ""))
		var lhex := str(btn.get_meta("livery_hex", "#FFFFFF"))
		var swatch_color := Color.from_string(lhex, Color.WHITE)
		var is_sel := (lid == selected_livery_id)
		var normal := _Tokens.get_flat_stylebox(swatch_color, accent if is_sel else Color(1.0, 1.0, 1.0, 0.28), 2 if is_sel else 1, r)
		var hover := _Tokens.get_flat_stylebox(swatch_color, accent if is_sel else Color.WHITE, 2, r)
		var focus := _Tokens.get_flat_stylebox(swatch_color, accent, 2, r)
		btn.add_theme_stylebox_override("normal", normal)
		btn.add_theme_stylebox_override("hover", hover)
		btn.add_theme_stylebox_override("focus", focus)
		btn.add_theme_stylebox_override("pressed", focus)
		btn.add_theme_stylebox_override("disabled", normal)


func update_specs(display_name: String, specs: Dictionary) -> void:
	_last_specs = specs
	if preview_car_title != null:
		preview_car_title.text = display_name
	if preview_engine_label != null:
		preview_engine_label.text = str(specs.get("engine_type", ""))
	if preview_car_category != null:
		preview_car_category.text = "HISTORIC RALLY SPECIFICATION · " + str(specs.get("layout_name", "")).to_upper()
	if preview_layout_badge != null:
		preview_layout_badge.text = str(specs.get("layout_code", "FR"))
	if preview_handling_note != null:
		preview_handling_note.text = str(specs.get("handling_note", ""))
	if preview_difficulty_badge != null:
		_apply_difficulty_badge_style(
			str(specs.get("difficulty_label", "INTERMEDIO")),
			str(specs.get("difficulty_color_token", "status_warning"))
		)
	if spec_power_val != null:
		var raw_power := str(specs.get("power_str", "---"))
		var paren_idx := raw_power.find("(")
		spec_power_val.text = raw_power.substr(0, paren_idx).strip_edges() if paren_idx != -1 else raw_power
		spec_power_sub.text = ""
	if spec_gears_val != null:
		var gc := int(specs.get("gears_count", 0))
		spec_gears_val.text = _I18n.t("car_select.spec_gears_val", {"n": gc}) if gc > 0 else str(specs.get("gears_str", "---"))
		spec_gears_sub.text = ""
	if spec_wb_val != null:
		spec_wb_val.text = str(specs.get("wb_str", "---"))
		spec_wb_sub.text = ""
	if spec_track_val != null:
		spec_track_val.text = str(specs.get("track_str", "---"))
		spec_track_sub.text = ""
	if spec_mass_val != null:
		spec_mass_val.text = str(specs.get("mass_str", "---"))
		spec_mass_sub.text = ""
	if spec_layout_val != null:
		spec_layout_val.text = str(specs.get("layout_code", "---"))
		spec_layout_sub.text = ""


func _make_spec_item(title: String, val_label: Label, sub_label: Label, stretch: float, i18n_key: String = "") -> VBoxContainer:
	var item_vbox := VBoxContainer.new()
	item_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	item_vbox.size_flags_stretch_ratio = stretch
	item_vbox.alignment = BoxContainer.ALIGNMENT_CENTER
	item_vbox.add_theme_constant_override("separation", 3)

	var c_muted := _Tokens.get_color("text_muted")
	var lbl_title := Label.new()
	lbl_title.text = title.to_upper()
	if not i18n_key.is_empty():
		_spec_title_labels[i18n_key] = lbl_title
	lbl_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl_title.add_theme_font_override("font", _Tokens.get_font("medium"))
	lbl_title.add_theme_font_size_override("font_size", 10)
	lbl_title.add_theme_color_override("font_color", c_muted)
	item_vbox.add_child(lbl_title)

	val_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	val_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	val_label.add_theme_font_override("font", _Tokens.get_font("data_bold_tight"))
	val_label.add_theme_font_size_override("font_size", 15)
	val_label.add_theme_color_override("font_color", _Tokens.get_color("text_primary"))
	item_vbox.add_child(val_label)

	sub_label.hide()
	item_vbox.add_child(sub_label)
	return item_vbox


func _make_spec_divider() -> ColorRect:
	var div := ColorRect.new()
	div.custom_minimum_size = Vector2(1, 28)
	div.color = Color(1, 1, 1, 0.08)
	div.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	div.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return div
