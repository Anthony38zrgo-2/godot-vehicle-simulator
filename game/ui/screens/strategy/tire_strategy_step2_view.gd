class_name TireStrategyStep2View
extends Control
## Controles de maletero y reserva en el tablero de neumáticos.

const _Tokens := preload("res://scripts/ui/core/ui_token_registry.gd")
const _Theme := preload("res://scripts/ui/core/ui_theme_builder.gd")
const _I18n := preload("res://scripts/ui/services/ui_localization_service.gd")

signal spare_count_selected(count: int)

var _mass_label: Label
var _trunk_title: Label
var _stock_title: Label
var _count_buttons: Array[Button] = []
var _initialized: bool = false


func _ready() -> void:
	_ensure_nodes()
	_I18n.subscribe(_on_locale_changed)


func _exit_tree() -> void:
	_I18n.unsubscribe(_on_locale_changed)


func _on_locale_changed(_locale: String) -> void:
	if _trunk_title != null:
		_trunk_title.text = _I18n.t("strategy.trunk_title")
	if _stock_title != null:
		_stock_title.text = _I18n.t("strategy.reserve_title")
	for c in _count_buttons.size():
		_count_buttons[c].text = _I18n.t("strategy.spare_btn", {"n": c})


func _ensure_nodes() -> void:
	if _initialized:
		return
	_initialized = true
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	size = Vector2(1280.0, 800.0)

	var r := _Tokens.get_radius("default")
	var c_surf := _Tokens.get_color("bg_surface")
	var c_border := _Tokens.get_color("border_card")

	## Trunk panel
	var trunk_panel := _make_box_panel(Rect2(56, 430, 338, 238), c_surf, c_border, r)
	trunk_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(trunk_panel)
	var trunk_vbox := VBoxContainer.new()
	trunk_vbox.add_theme_constant_override("separation", 5)
	trunk_vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	trunk_panel.add_child(trunk_vbox)

	var trunk_head := HBoxContainer.new()
	trunk_head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	trunk_vbox.add_child(trunk_head)
	_trunk_title = Label.new()
	_trunk_title.text = _I18n.t("strategy.trunk_title")
	_trunk_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_Theme.apply_label(_trunk_title, "muted", 14, false, true)
	trunk_head.add_child(_trunk_title)
	_mass_label = Label.new()
	_mass_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_Theme.apply_label(_mass_label, "accent", 11, true, true)
	trunk_head.add_child(_mass_label)

	var count_row := HBoxContainer.new()
	count_row.add_theme_constant_override("separation", 10)
	count_row.custom_minimum_size = Vector2(0, 32)
	trunk_vbox.add_child(count_row)
	_count_buttons.clear()
	for c in [0, 1, 2]:
		var btn := Button.new()
		btn.text = _I18n.t("strategy.spare_btn", {"n": c})
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.size_flags_vertical = Control.SIZE_EXPAND_FILL
		btn.focus_mode = Control.FOCUS_NONE
		var target_c: int = c
		btn.pressed.connect(func() -> void: spare_count_selected.emit(target_c))
		count_row.add_child(btn)
		_count_buttons.append(btn)

	## Stock bay
	var stock_panel := _make_box_panel(Rect2(404, 430, 442, 238), c_surf, c_border, r)
	stock_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(stock_panel)
	_stock_title = Label.new()
	_stock_title.text = _I18n.t("strategy.reserve_title")
	_stock_title.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	_Theme.apply_label(_stock_title, "muted", 15, false, true)
	_stock_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stock_panel.add_child(_stock_title)

	var rules := Label.new()
	rules.position = Vector2(72, 630)
	rules.text = ""
	rules.hide()
	_Theme.apply_label(rules, "muted", 10, false, false)
	add_child(rules)


func update_view(carried_spares_count: int, focus_id: String) -> void:
	_ensure_nodes()
	var mass_kg := carried_spares_count * 18.0
	_mass_label.text = _I18n.t("strategy.extra_weight", {"kg": "%0.0f" % mass_kg})
	_mass_label.add_theme_color_override("font_color", _Tokens.get_color("accent_rally") if carried_spares_count > 0 else _Tokens.get_color("status_info"))

	var r := _Tokens.get_radius("default")
	var c_gold := _Tokens.get_color("accent_rally")
	var c_card := _Tokens.get_color("bg_card")
	var c_border := _Tokens.get_color("border_card")
	var c_focus := _Tokens.get_color("border_focus")
	var c_bg := _Tokens.get_color("bg_base")
	var c_text := _Tokens.get_color("text_primary")
	for c in _count_buttons.size():
		var btn := _count_buttons[c]
		var sel := carried_spares_count == c
		preload("res://ui/atoms/ui_button_finish.gd").apply(btn, "segment", 0.45)
		var is_focused := focus_id == ("count:%d" % c)
		var sb := _Tokens.get_flat_stylebox(c_gold if sel else c_card, c_focus if is_focused else (Color("#f6c96e") if sel else c_border), 2 if is_focused else 1, r, 8, 4)
		for st in ["normal", "hover", "pressed", "focus"]:
			btn.add_theme_stylebox_override(st, sb)
		btn.add_theme_font_override("font", _Tokens.get_font("button"))
		btn.add_theme_font_size_override("font_size", 13)
		btn.add_theme_color_override("font_color", c_bg if sel else c_text)
		btn.add_theme_color_override("font_hover_color", c_bg if sel else Color.WHITE)


func _make_box_panel(rect: Rect2, bg: Color, border: Color, radius: int) -> PanelContainer:
	var p := PanelContainer.new()
	p.position = rect.position
	p.size = rect.size
	p.add_theme_stylebox_override("panel", _Tokens.get_flat_stylebox(bg, border, 1, radius, 14, 10))
	return p
