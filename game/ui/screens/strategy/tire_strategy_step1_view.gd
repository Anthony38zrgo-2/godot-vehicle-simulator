class_name TireStrategyStep1View
extends Control
## Pronóstico y aplicación rápida de compuestos en el tablero de neumáticos.

const _Tokens := preload("res://scripts/ui/core/ui_token_registry.gd")
const _Theme := preload("res://scripts/ui/core/ui_theme_builder.gd")
const _I18n := preload("res://scripts/ui/services/ui_localization_service.gd")
const _Tire3DView := preload("res://scripts/rally/rally_tire_3d_view.gd")

signal preset_selected(compound_id: String)

var _s1_value: Label
var _s2_value: Label
var _prob_label: Label
var _selector_title: Label
var _drag_hint: Label
var _preset_row: HBoxContainer
var _preset_buttons: Array[Button] = []
var _initialized: bool = false


func _ready() -> void:
	_ensure_nodes()
	_I18n.subscribe(_on_locale_changed)


func _exit_tree() -> void:
	_I18n.unsubscribe(_on_locale_changed)


func _on_locale_changed(_locale: String) -> void:
	if _drag_hint != null:
		_drag_hint.text = _I18n.t("strategy.drag_hint")


func _ensure_nodes() -> void:
	if _initialized:
		return
	_initialized = true
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	size = Vector2(1280.0, 800.0)

	var r := _Tokens.get_radius("default")
	var c_surf := _Tokens.get_color("bg_surface")
	var c_border := _Tokens.get_color("border_card")
	var weather_panel := _make_box_panel(Rect2(866, 104, 358, 138), c_surf, c_border, r)
	add_child(weather_panel)
	var weather := VBoxContainer.new()
	weather.add_theme_constant_override("separation", 5)
	weather_panel.add_child(weather)
	var title := Label.new()
	title.text = _I18n.t("weather.title")
	_Theme.apply_label(title, "muted", 15, false, true)
	title.hide()
	weather.add_child(title)
	_s1_value = Label.new()
	_Theme.apply_label(_s1_value, "accent", 14, false, true)
	weather.add_child(_s1_value)
	_s2_value = Label.new()
	_Theme.apply_label(_s2_value, "info", 14, false, true)
	weather.add_child(_s2_value)
	_prob_label = Label.new()
	_Theme.apply_label(_prob_label, "muted", 12, false, false)
	_prob_label.hide()
	weather.add_child(_prob_label)

	var selection_panel := Panel.new()
	selection_panel.position = Vector2(56, 104)
	selection_panel.size = Vector2(790, 316)
	selection_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	selection_panel.add_theme_stylebox_override("panel", _Tokens.get_flat_stylebox(c_surf, c_border, 1, r))
	add_child(selection_panel)

	_selector_title = Label.new()
	_selector_title.position = Vector2(72, 108)
	_Theme.apply_label(_selector_title, "muted", 15, false, true)
	_selector_title.hide()
	add_child(_selector_title)

	_drag_hint = Label.new()
	_drag_hint.position = Vector2(72, 108)
	_drag_hint.text = _I18n.t("strategy.drag_hint")
	_Theme.apply_label(_drag_hint, "muted", 13, false, false)
	add_child(_drag_hint)

	_preset_row = HBoxContainer.new()
	_preset_row.position = Vector2(72, 187)
	_preset_row.size = Vector2(757, 30)
	_preset_row.add_theme_constant_override("separation", 10)
	_preset_row.hide()
	add_child(_preset_row)


func update_view(data: Dictionary) -> void:
	_ensure_nodes()
	var s1: Dictionary = data.get("forecast_stage1", {})
	var s2: Dictionary = data.get("forecast_stage2", {})
	var s1_raw := str(s1.get("name", "despejado"))
	var s2_raw := str(s2.get("name", "pronóstico"))
	var s1_name := _I18n.t("weather.names." + s1_raw.to_lower(), {}, s1_raw)
	var s2_name := _I18n.t("weather.names." + s2_raw.to_lower(), {}, s2_raw)
	_s1_value.text = _I18n.t("strategy.current_weather", {"icon": str(s1.get("icon", "")), "name": s1_name.to_upper(), "temp": "%0.0f" % float(s1.get("temp_c", 18.0))})
	_s2_value.text = _I18n.t("strategy.forecast_weather", {"icon": str(s2.get("icon", "")), "name": s2_name.to_upper(), "temp": "%0.0f" % float(s2.get("temp_c", 15.0))})
	_prob_label.text = ""
	_prob_label.hide()

	var allowed: Array = data.get("allowed_compounds", [])
	var labels: Dictionary = data.get("compound_labels", {})
	var mounted: Array = data.get("mounted_compounds", [])
	var focus_id := str(data.get("focus_id", ""))

	var has_wet := false
	for cid in allowed:
		if str(cid).ends_with("_wet"):
			has_wet = true
			break
	_selector_title.text = ""
	_selector_title.hide()

	var count := mini(allowed.size(), 4)
	if _preset_buttons.size() != count:
		for child in _preset_row.get_children():
			_preset_row.remove_child(child)
			child.queue_free()
		_preset_buttons.clear()
		for i in count:
			var btn := Button.new()
			btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			btn.size_flags_vertical = Control.SIZE_EXPAND_FILL
			btn.focus_mode = Control.FOCUS_NONE
			var cid := str(allowed[i])
			btn.pressed.connect(func() -> void: preset_selected.emit(cid))
			_preset_row.add_child(btn)
			_preset_buttons.append(btn)

	var r := _Tokens.get_radius("default")
	var c_card := _Tokens.get_color("bg_card")
	var c_border := _Tokens.get_color("border_card")
	var c_focus := _Tokens.get_color("border_focus")
	var c_text := _Tokens.get_color("text_primary")
	for i in _preset_buttons.size():
		var btn := _preset_buttons[i]
		var cid := str(allowed[i])
		var lbl := str(labels.get(cid, cid)).to_upper()
		btn.text = "4× %s" % lbl
		var all_match := mounted.size() == 4
		for m in mounted:
			if str(m) != cid:
				all_match = false
				break
		var focused := focus_id == ("preset:%d" % i)
		var ring: Color = _Tire3DView.compound_ring_color(cid)
		var sb := _Tokens.get_flat_stylebox(Color(ring, 0.20) if all_match else c_card, c_focus if focused else (ring if all_match else c_border), 2 if (focused or all_match) else 1, r, 8, 6)
		for st in ["normal", "hover", "pressed", "focus"]:
			btn.add_theme_stylebox_override(st, sb)
		btn.add_theme_font_override("font", _Tokens.get_font("button"))
		btn.add_theme_font_size_override("font_size", 14)
		btn.add_theme_color_override("font_color", ring if all_match else c_text)
		btn.add_theme_color_override("font_hover_color", Color.WHITE)


func _make_box_panel(rect: Rect2, bg: Color, border: Color, radius: int) -> PanelContainer:
	var p := PanelContainer.new()
	p.position = rect.position
	p.size = rect.size
	p.add_theme_stylebox_override("panel", _Tokens.get_flat_stylebox(bg, border, 1, radius, 18, 12))
	return p
