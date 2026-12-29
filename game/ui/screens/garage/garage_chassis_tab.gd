class_name GarageChassisTab
extends Control
## Real Control tree for Garage Tab 1 (Brakes and wheel alignment).

const _Tokens := preload("res://scripts/ui/core/ui_token_registry.gd")
const _Theme := preload("res://scripts/ui/core/ui_theme_builder.gd")
const _I18n := preload("res://scripts/ui/services/ui_localization_service.gd")
const _SliderRowScript := preload("res://ui/molecules/ui_slider_row.gd")
signal value_changed(path: String, new_value: float)
signal field_selected(path: String)

var _seg_buttons: Dictionary = {}
var _sliders: Dictionary = {}
var _initialized: bool = false


func _ready() -> void:
	_ensure_nodes()


func _ensure_nodes() -> void:
	if _initialized:
		return
	_initialized = true
	size = Vector2(1280.0, 800.0)
	mouse_filter = Control.MOUSE_FILTER_IGNORE

	var r := _Tokens.get_radius("default")
	var c_card := _Tokens.get_color("bg_card")
	var c_well := _Tokens.get_color("bg_well")
	var c_subtle := _Tokens.get_color("border_subtle")

	var brakes_panel := _make_group(Rect2(36, 156, 596, 518), _I18n.t("garage.section_brakes"), c_card, c_subtle, r)
	add_child(brakes_panel)
	var b_body := brakes_panel.get_meta("body") as VBoxContainer
	_add_slider(b_body, "garage.brake_force_step", _I18n.t("garage.brake_force"))
	_add_slider(b_body, "garage.brake_balance_position", _I18n.t("garage.brake_bias"))
	var duct_labels := [_I18n.t("garage.duct_closed"), _I18n.t("garage.duct_medium"), _I18n.t("garage.duct_open"), "100%"]
	_add_segmented_row(b_body, "garage.front_brake_duct", _I18n.t("garage.brake_duct_front"), duct_labels, [0.0, 1.0, 2.0, 3.0])
	_add_segmented_row(b_body, "garage.rear_brake_duct", _I18n.t("garage.brake_duct_rear"), duct_labels, [0.0, 1.0, 2.0, 3.0])

	var geom_panel := _make_group(Rect2(648, 156, 596, 518), _I18n.t("garage.section_geometry"), c_card, c_subtle, r)
	add_child(geom_panel)
	var g_body := geom_panel.get_meta("body") as VBoxContainer
	_add_slider(g_body, "suspension.front.camber", _I18n.t("garage.camber_front"))
	_add_slider(g_body, "suspension.rear.camber", _I18n.t("garage.camber_rear"))
	_add_slider(g_body, "suspension.front.toe", _I18n.t("garage.toe_front"))
	_add_slider(g_body, "suspension.rear.toe", _I18n.t("garage.toe_rear"))

func sync_values(draft_values: Dictionary, field_resolver: Callable, format_cb: Callable, selected_path: String, opening_values: Dictionary = {}, brake_preview: Callable = Callable()) -> void:
	_ensure_nodes()
	var r := _Tokens.get_radius("default")
	var c_accent := _Tokens.get_color("accent_rally")
	var c_gold_hi := _Tokens.get_color("text_gold_soft")
	var c_well := _Tokens.get_color("bg_well")
	var c_subtle := _Tokens.get_color("border_subtle")
	var c_dim := _Tokens.get_color("text_muted")

	for path: String in _seg_buttons:
		var fallback_val := 1.0 if path.ends_with("_brake_duct") else 3.0
		var cur := float(draft_values.get(path, fallback_val))
		var entries: Array = _seg_buttons[path]
		for entry in entries:
			var btn: Button = entry["btn"]
			var val: float = entry["val"]
			var active := is_equal_approx(cur, val)
			preload("res://ui/atoms/ui_button_finish.gd").apply(btn, "segment", 0.45)
			var focused := active and selected_path == path
			var edge := _Tokens.get_color("border_focus") if focused else (c_accent if active else c_subtle)
			var sb := _Tokens.get_flat_stylebox(Color("#2a2010") if active else c_well, edge, 2 if focused else 1, r, 6, 4)
			for st in ["normal", "hover", "pressed", "focus"]:
				btn.add_theme_stylebox_override(st, sb)
			btn.add_theme_color_override("font_color", c_gold_hi if active else c_dim)
			btn.add_theme_color_override("font_hover_color", Color.WHITE)

	var full: Vector2 = brake_preview.call(1.0) if brake_preview.is_valid() else Vector2.ZERO
	for path: String in _sliders:
		var row: Control = _sliders[path]
		var field: Dictionary = field_resolver.call(path)
		if field.is_empty():
			continue
		var cur := float(draft_values.get(path, float(field.get("min", 0.0))))
		var base_v := float(opening_values.get(path, cur))
		var formatted := str(format_cb.call(field, path))
		var fixed := float(field.min) == float(field.max)
		if path == "garage.brake_force_step":
			formatted = "%d Nm" % roundi(full.x + full.y)
		elif path == "garage.brake_balance_position":
			formatted = _format_brake_split(full)
		row.custom_formatter = func(_v: float) -> String: return formatted
		row.configure(
			path,
			str(row.get_meta("label", path)),
			float(field.get("min", 0.0)),
			float(field.get("max", 1.0)),
			float(field.get("step", 0.01)),
			cur,
			base_v, "", 2, fixed
		)
		for button in [row.minus_button, row.plus_button]:
			button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			button.custom_minimum_size = Vector2(34, 38)
		row.minus_button.visible = not fixed
		row.plus_button.visible = not fixed
		row.set_highlighted(path == selected_path)

func _format_brake_split(torque: Vector2) -> String:
	var total := torque.x + torque.y
	if total <= 0.0:
		return "—"
	var front := snappedf(100.0 * torque.x / total, 0.1)
	return "%.1f / %.1f %%" % [front, 100.0 - front]


func _add_segmented_row(parent: VBoxContainer, path: String, label_txt: String, labels: Array, values: Array) -> void:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 6)
	h.size_flags_vertical = Control.SIZE_EXPAND_FILL
	parent.add_child(h)
	var lbl := Label.new()
	lbl.text = label_txt
	lbl.custom_minimum_size = Vector2(162, 0)
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_Theme.apply_label(lbl, "muted", 11, false, false)
	h.add_child(lbl)
	var btns: Array = []
	for i in labels.size():
		var b := Button.new()
		b.text = str(labels[i]).to_upper()
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		b.custom_minimum_size = Vector2(0, 44)
		b.focus_mode = Control.FOCUS_NONE
		b.add_theme_font_override("font", _Tokens.get_font("button"))
		b.add_theme_font_size_override("font_size", 11)
		var target_val: float = float(values[i])
		var target_path := path
		b.pressed.connect(func() -> void:
			field_selected.emit(target_path)
			value_changed.emit(target_path, target_val)
		)
		h.add_child(b)
		btns.append({"btn": b, "val": target_val})
	_seg_buttons[path] = btns


func _add_slider(parent: VBoxContainer, path: String, label_txt: String) -> void:
	var row := _SliderRowScript.new()
	row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	row.set_meta("label", label_txt)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var target_path := path
	row.value_changed.connect(func(_p: String, v: float) -> void:
		field_selected.emit(target_path)
		value_changed.emit(target_path, v)
	)
	parent.add_child(row)
	_sliders[path] = row


static func _make_group(rect: Rect2, caption: String, bg: Color, border: Color, radius: int) -> PanelContainer:
	var p := PanelContainer.new()
	p.position = rect.position
	p.size = rect.size
	p.add_theme_stylebox_override("panel", _Tokens.get_flat_stylebox(bg, border, 1, radius, 14, 10))
	var root_v := VBoxContainer.new()
	root_v.add_theme_constant_override("separation", 6)
	p.add_child(root_v)
	var lbl := Label.new()
	lbl.text = caption
	_Theme.apply_label(lbl, "primary", 14, false, true)
	root_v.add_child(lbl)
	var sep := ColorRect.new()
	sep.custom_minimum_size = Vector2(0, 1)
	sep.color = border
	root_v.add_child(sep)
	var body := VBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 8)
	root_v.add_child(body)
	p.set_meta("body", body)
	return p
