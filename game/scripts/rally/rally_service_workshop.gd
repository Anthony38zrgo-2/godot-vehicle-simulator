extends VBoxContainer
## Fixed inspection board. Slots are semantic destinations shared by drag and pad input.
const Tire3DViewScript := preload("res://scripts/rally/rally_tire_3d_view.gd")
const _Tokens := preload("res://scripts/ui/core/ui_token_registry.gd")
const _Theme := preload("res://scripts/ui/core/ui_theme_builder.gd")
const _I18n := preload("res://scripts/ui/services/ui_localization_service.gd")
const _SliderRowScript := preload("res://ui/molecules/ui_slider_row.gd")
const WHEELS := Tire3DViewScript.WHEELS
const NAMES := ["FL", "FR", "RL", "RR", "RADIADOR", "", ""]
const SLOT_COOLING := 4
const SLOT_BRAKES := 10
const SLOT_ALIGNMENT := 11
const SLOT_HEADLIGHTS := 12
const REPAIR_TARGETS := {SLOT_COOLING: "cooling", SLOT_BRAKES: "brakes", SLOT_ALIGNMENT: "alignment", SLOT_HEADLIGHTS: "headlights"}
const SLOT_SIZE := Vector2(204, 196)
const TOOL_SLOT_SIZE := Vector2(224, 210)
const WHEEL_VIEW_SIZE := Vector2(118, 118)
var host: CanvasLayer
var selected := 0
var held := -1
var _drag_wheel := -1
var category := "wheels"
var board: Control
var info: Label
var buttons: Array[Button] = []
var copies: Array[MeshInstance3D] = []
var pressure_sliders: Dictionary = {}
var _pressure_cost_labels: Dictionary = {}
var pad := false

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	theme = RallyUITheme.build_menu_theme()
	_build()
	_I18n.subscribe(_on_locale_changed)


func _exit_tree() -> void:
	_I18n.unsubscribe(_on_locale_changed)


func _on_locale_changed(_locale: String) -> void:
	if is_inside_tree():
		_build()


func _slot_display_name(index: int) -> String:
	match index:
		0: return _I18n.t("hud.wheels.fl")
		1: return _I18n.t("hud.wheels.fr")
		2: return _I18n.t("hud.wheels.rl")
		3: return _I18n.t("hud.wheels.rr")
		4: return _I18n.t("hud.radiator")
		_: return ""


func _localized_cooling_label(raw_label: String) -> String:
	if raw_label == "VENTILACIÓN":
		return _I18n.t("hud.ventilation")
	if raw_label == "RADIADOR":
		return _I18n.t("hud.radiator")
	return raw_label

func tire_at(index: int) -> Dictionary:
	var inv = host.session.vehicle.tire_inventory
	if index >= 0 and index < 4: return inv.mounted[index]
	if index >= 5 and index - 5 < inv.spares.size(): return inv.spares[index - 5]
	return {}

func _build() -> void:
	for child in get_children():
		remove_child(child)
		child.queue_free()
	buttons.clear()
	copies.clear()
	pressure_sliders.clear()
	_pressure_cost_labels.clear()
	if host != null and host.has_method("set_workshop_tabs"):
		host.set_workshop_tabs(category, func(cat: String) -> void: _category(cat))
	board = Control.new()
	board.custom_minimum_size = Vector2(960, 440)
	board.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	board.size_flags_vertical = Control.SIZE_EXPAND_FILL
	if category == "wheels":
		_add_axle_pressure_bar(true)
	add_child(board)
	var backdrop := ColorRect.new()
	backdrop.color = RallyUITheme.BG_WELL
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	board.add_child(backdrop)
	if category == "wheels":
		var car := Tire3DViewScript.create_vehicle_top_view(host.session.vehicle, Vector2(290, 415), false, copies, SubViewport.UPDATE_ONCE)
		_place(car, 0.50, 0.51, Vector2(290, 415))
		_section_heading(_I18n.t("workshop.trunk"), 0.11, 0.04, 204.0)
		for x in [0.22, 0.78]:
			_add_vertical_divider(x)
		var coords := [
			Vector2(0.335, 0.295),
			Vector2(0.665, 0.295),
			Vector2(0.335, 0.755),
			Vector2(0.665, 0.755),
			Vector2.ZERO,
			Vector2(0.11, 0.295),
			Vector2(0.11, 0.755),
		]
		for index in [0, 1, 2, 3, 5, 6]:
			var tire := tire_at(index)
			var tile := _slot(index, "", coords[index], not tire.is_empty() and _tire_has_problem(tire), SLOT_SIZE)
			_populate_wheel_card(tile, index, _slot_display_name(index), tire)
			for style in ["normal", "hover", "pressed", "focus"]:
				tile.add_theme_stylebox_override(style, StyleBoxEmpty.new())
			tile.damaged = not tire.is_empty() and _tire_has_problem(tire)
			for event in [tile.focus_entered, tile.focus_exited, tile.mouse_entered, tile.mouse_exited]:
				event.connect(tile.refresh_wheel)
			tile.refresh_wheel()
		var bin := _slot(9, _I18n.t("workshop.discard"), Vector2(0.89, 0.52), false, Vector2(176, 190))
		_style_discard_slot(bin)
		_add_axle_pressure_bar(false)
		_refresh_pressure_cost_label()
	else:
		_section_heading(_I18n.t("workshop.trunk"), 0.14, 0.04, 224.0)
		_add_vertical_divider(0.28)
		var car := Tire3DViewScript.create_vehicle_top_view(host.session.vehicle, Vector2(220, 290), false, copies, SubViewport.UPDATE_ONCE)
		_place(car, 0.54, 0.48, Vector2(220, 290))
		if tool_available(7):
			var quick_cost := "+30 s" if host.opened_from_results else _I18n.t("workshop.extra_30s")
			_tool_slot(7, _I18n.t("workshop.quick_kit"), _I18n.t("workshop.quick_health", {"extra": quick_cost}), Vector2(0.14, 0.295), Color("eadcc0"))
		else:
			_caption(_I18n.t("workshop.quick_depleted"), 0.14, 0.295)
		if tool_available(8):
			var heavy_cost := "+60 s" if host.opened_from_results else _I18n.t("workshop.extra_60s")
			_tool_slot(8, _I18n.t("workshop.heavy_kit"), _I18n.t("workshop.heavy_health", {"extra": heavy_cost}), Vector2(0.14, 0.755), Color("f28b87"))
		else:
			_caption(_I18n.t("workshop.heavy_depleted"), 0.14, 0.755)
		var tm = host.session.vehicle.simulation.thermal_model
		var sim = host.session.vehicle.simulation
		var air_cooled := bool(tm.engine_config.get("air_cooled", false))
		var cooling_label: String = host.cooling_damage_label()
		if not cooling_label.is_empty():
			var rad_health := roundi(clampf(1.0 - host.get_cooling_damage(), 0.0, 1.0) * 100.0)
			var radiator := _slot(SLOT_COOLING, "", Vector2(0.54, 0.78 if air_cooled else 0.11), false, Vector2(236, 62))
			_populate_radiator_slot(radiator, rad_health, cooling_label)
		var brake_health := roundi(clampf(1.0 - host.get_brake_collision_damage(), 0.0, 1.0) * 100.0)
		var brake_sub := _damaged_corners_text(sim.brake_collision_loss)
		var brakes_slot := _slot(SLOT_BRAKES, "", Vector2(0.84, 0.34), false, Vector2(220, 84))
		_populate_system_slot(brakes_slot, brake_health, _I18n.t("workshop.brakes"), brake_sub)
		var align_health := roundi(clampf(1.0 - host.get_alignment_damage(), 0.0, 1.0) * 100.0)
		var align_sub := _damaged_corners_text(sim.alignment_collision_damage)
		var align_slot := _slot(SLOT_ALIGNMENT, "", Vector2(0.84, 0.62), false, Vector2(220, 84))
		_populate_system_slot(align_slot, align_health, _I18n.t("workshop.alignment"), align_sub)
		if not host.opened_from_results and host.session.vehicle.headlights_damaged():
			var lights_slot := _slot(SLOT_HEADLIGHTS, "", Vector2(0.54, 0.42), false, Vector2(220, 84))
			_populate_system_slot(lights_slot, 0, _I18n.t("workshop.headlights"), _I18n.t("workshop.any_kit_30s"))
		_add_thermal_strip(0.64, 0.91, -1.0 if air_cooled else tm.water_temperature_c, tm.oil_temperature_c, tm.engine_block_temperature_c)
	info = Label.new()
	info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	info.text = host.notice
	info.visible = not host.notice.is_empty()
	info.add_theme_font_override("font", RallyUITheme.FONT_MEDIUM)
	info.add_theme_font_size_override("font_size", 13)
	add_child(info)
	if not buttons.is_empty(): buttons[0].grab_focus()


func _add_axle_pressure_bar(is_front: bool) -> void:
	var r := _Tokens.get_radius("default")
	var row_wrap := HBoxContainer.new()
	row_wrap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row_wrap.alignment = BoxContainer.ALIGNMENT_CENTER
	add_child(row_wrap)

	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(560, 0)
	panel.add_theme_stylebox_override("panel", _Tokens.get_flat_stylebox(_Tokens.get_color("bg_card"), _Tokens.get_color("border_subtle"), 1, r, 12, 6))
	row_wrap.add_child(panel)

	var hbox := HBoxContainer.new()
	hbox.add_theme_constant_override("separation", 12)
	hbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.add_child(hbox)

	var path := "garage.front_pressure" if is_front else "garage.rear_pressure"
	var label_text := _I18n.t("workshop.front_pressure") if is_front else _I18n.t("workshop.rear_pressure")
	var slider_row := _SliderRowScript.new()
	slider_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var cur_kpa: float = host.get_axle_pressure_kpa(is_front)
	var base_kpa: float = host.get_opening_axle_pressure_kpa(is_front)
	slider_row.configure(
		path,
		label_text,
		RallySetupCatalog.PRESSURE_MIN,
		RallySetupCatalog.PRESSURE_MAX,
		1.0,
		cur_kpa,
		base_kpa,
		" kPa",
		0,
		false
	)
	slider_row.value_changed.connect(func(_p: String, new_val: float) -> void:
		host.set_axle_pressure_kpa(is_front, new_val)
		_refresh_pressure_cost_label()
		if info != null:
			info.text = host.notice
			info.visible = not host.notice.is_empty()
	)
	hbox.add_child(slider_row)
	slider_row.slider.focus_mode = Control.FOCUS_ALL
	slider_row.slider.focus_entered.connect(slider_row.set_highlighted.bind(true))
	slider_row.slider.focus_exited.connect(slider_row.set_highlighted.bind(false))
	pressure_sliders[path] = slider_row

	var cost_lbl := Label.new()
	cost_lbl.custom_minimum_size = Vector2(96, 0)
	cost_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	cost_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_Theme.apply_label(cost_lbl, "muted", 11, true, true)
	hbox.add_child(cost_lbl)
	_pressure_cost_labels[path] = cost_lbl


func _refresh_pressure_cost_label() -> void:
	for spec in [
		{"path": "garage.front_pressure", "is_front": true},
		{"path": "garage.rear_pressure", "is_front": false},
	]:
		var path: String = str(spec["path"])
		var lbl: Variant = _pressure_cost_labels.get(path)
		if lbl == null or not is_instance_valid(lbl):
			continue
		var is_front: bool = bool(spec["is_front"])
		var modified: bool = absf(roundf(host.get_axle_pressure_kpa(is_front)) - roundf(host.get_opening_axle_pressure_kpa(is_front))) >= 0.5
		if modified:
			(lbl as Label).text = "+30 s"
			(lbl as Label).add_theme_color_override("font_color", _Tokens.get_color("accent_alert"))
		else:
			(lbl as Label).text = _I18n.t("workshop.pressure_penalty")
			(lbl as Label).add_theme_color_override("font_color", _Tokens.get_color("text_muted"))


func _add_vertical_divider(x: float) -> void:
	var line := ColorRect.new()
	line.color = _Tokens.get_color("border_subtle")
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	board.add_child(line)
	line.anchor_left = x
	line.anchor_right = x
	line.anchor_top = 0.04
	line.anchor_bottom = 0.96
	line.offset_left = -0.5
	line.offset_right = 0.5


func _section_heading(text: String, x: float, y: float, width: float) -> void:
	var box := VBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override("separation", 4)
	var lbl := Label.new()
	lbl.text = text
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	lbl.add_theme_font_override("font", _Tokens.get_font("data_bold_tight"))
	lbl.add_theme_font_size_override("font_size", 13)
	lbl.add_theme_color_override("font_color", _Tokens.get_color("text_muted"))
	box.add_child(lbl)
	var underline := ColorRect.new()
	underline.custom_minimum_size = Vector2(0, 1)
	underline.color = _Tokens.get_color("border_subtle")
	underline.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(underline)
	_place(box, x, y, Vector2(width, 24))


func _populate_wheel_card(tile: Button, index: int, slot_label: String, tire: Dictionary) -> void:
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_theme_constant_override("margin_left", 10)
	margin.add_theme_constant_override("margin_right", 10)
	margin.add_theme_constant_override("margin_top", 6)
	margin.add_theme_constant_override("margin_bottom", 8)
	tile.add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_theme_constant_override("separation", 3)
	margin.add_child(vbox)

	if not slot_label.is_empty():
		var name_lbl := Label.new()
		name_lbl.text = slot_label
		name_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		name_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		RallyUITheme.style_label(name_lbl, "primary", 15, true, true)
		vbox.add_child(name_lbl)

	if tire.is_empty():
		return

	var dmg_tags := _tire_damage_tags(tire)
	var view_dim := 88.0 if not dmg_tags.is_empty() else (98.0 if not slot_label.is_empty() else 112.0)
	var view := _wheel_view(index, false, Vector2(view_dim, view_dim))
	view.name = "WheelView"
	view.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	view.size_flags_vertical = Control.SIZE_EXPAND | Control.SIZE_SHRINK_CENTER
	vbox.add_child(view)

	var sep := ColorRect.new()
	sep.custom_minimum_size = Vector2(0, 1)
	sep.color = _Tokens.get_color("border_subtle")
	sep.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(sep)

	var health_lbl := Label.new()
	health_lbl.text = _I18n.t("workshop.id_health", {"id": int(tire.get("id", 0)), "pct": _tire_health_pct(tire)})
	health_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	health_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	RallyUITheme.style_label(health_lbl, "white", 13, true, false)
	health_lbl.add_theme_font_override("font", RallyUITheme.FONT_DATA_BOLD_TIGHT)
	vbox.add_child(health_lbl)

	var type_lbl := Label.new()
	type_lbl.text = _tire_type_label(tire)
	type_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	type_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	type_lbl.add_theme_font_override("font", RallyUITheme.FONT_MEDIUM_TIGHT)
	type_lbl.add_theme_font_size_override("font_size", 12)
	type_lbl.add_theme_color_override("font_color", _Tokens.get_color("text_gold_soft"))
	vbox.add_child(type_lbl)

	if not dmg_tags.is_empty():
		var dmg_lbl := Label.new()
		dmg_lbl.text = " · ".join(dmg_tags)
		dmg_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		dmg_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		dmg_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		dmg_lbl.add_theme_font_override("font", RallyUITheme.FONT_DATA_BOLD_TIGHT)
		dmg_lbl.add_theme_font_size_override("font_size", 11)
		dmg_lbl.add_theme_color_override("font_color", Color("#f87171"))
		vbox.add_child(dmg_lbl)


func _populate_radiator_slot(btn: Button, health_pct: int, cooling_label: String) -> void:
	var r := _Tokens.get_radius("default")
	var accent_col := _Tokens.get_color("status_success")
	if health_pct < 35:
		accent_col = _Tokens.get_color("status_danger")
	elif health_pct < 70:
		accent_col = _Tokens.get_color("accent_alert")
	btn.add_theme_stylebox_override("normal", _Tokens.get_flat_stylebox(Color(_Tokens.get_color("bg_card"), 0.94), accent_col, 1, r, 12, 8))
	btn.add_theme_stylebox_override("hover", _Tokens.get_flat_stylebox(Color(_Tokens.get_color("bg_hover"), 0.98), accent_col, 2, r, 12, 8))
	btn.add_theme_stylebox_override("focus", _Tokens.get_flat_stylebox(Color(_Tokens.get_color("bg_elevated"), 0.98), _Tokens.get_color("border_focus"), 2, r, 12, 8))
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_theme_constant_override("margin_left", 12)
	margin.add_theme_constant_override("margin_right", 12)
	margin.add_theme_constant_override("margin_top", 6)
	margin.add_theme_constant_override("margin_bottom", 6)
	btn.add_child(margin)
	var vbox := VBoxContainer.new()
	vbox.alignment = BoxContainer.ALIGNMENT_CENTER
	vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_theme_constant_override("separation", 2)
	margin.add_child(vbox)
	var title_lbl := Label.new()
	title_lbl.text = _localized_cooling_label(cooling_label)
	title_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	title_lbl.add_theme_font_override("font", _Tokens.get_font("medium"))
	title_lbl.add_theme_font_size_override("font_size", 12)
	title_lbl.add_theme_color_override("font_color", _Tokens.get_color("text_muted"))
	vbox.add_child(title_lbl)
	var val_lbl := Label.new()
	val_lbl.text = _I18n.t("workshop.damage_pct", {"pct": 100 - health_pct}) if cooling_label == "VENTILACIÓN" else _I18n.t("workshop.health_pct", {"pct": health_pct})
	val_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	val_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	val_lbl.add_theme_font_override("font", _Tokens.get_font("data_bold_tight"))
	val_lbl.add_theme_font_size_override("font_size", 18)
	val_lbl.add_theme_color_override("font_color", accent_col)
	vbox.add_child(val_lbl)


func _populate_system_slot(btn: Button, health_pct: int, title_text: String, detail_text: String) -> void:
	var r := _Tokens.get_radius("default")
	var accent_col := _Tokens.get_color("status_success")
	if health_pct < 35:
		accent_col = _Tokens.get_color("status_danger")
	elif health_pct < 70:
		accent_col = _Tokens.get_color("accent_alert")
	btn.add_theme_stylebox_override("normal", _Tokens.get_flat_stylebox(Color(_Tokens.get_color("bg_card"), 0.94), accent_col, 1, r, 12, 8))
	btn.add_theme_stylebox_override("hover", _Tokens.get_flat_stylebox(Color(_Tokens.get_color("bg_hover"), 0.98), accent_col, 2, r, 12, 8))
	btn.add_theme_stylebox_override("focus", _Tokens.get_flat_stylebox(Color(_Tokens.get_color("bg_elevated"), 0.98), _Tokens.get_color("border_focus"), 2, r, 12, 8))
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_theme_constant_override("margin_left", 12)
	margin.add_theme_constant_override("margin_right", 12)
	margin.add_theme_constant_override("margin_top", 6)
	margin.add_theme_constant_override("margin_bottom", 6)
	btn.add_child(margin)
	var vbox := VBoxContainer.new()
	vbox.alignment = BoxContainer.ALIGNMENT_CENTER
	vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_theme_constant_override("separation", 2)
	margin.add_child(vbox)
	var title_lbl := Label.new()
	title_lbl.text = title_text
	title_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	title_lbl.add_theme_font_override("font", _Tokens.get_font("medium"))
	title_lbl.add_theme_font_size_override("font_size", 12)
	title_lbl.add_theme_color_override("font_color", _Tokens.get_color("text_muted"))
	vbox.add_child(title_lbl)
	var val_lbl := Label.new()
	val_lbl.text = _I18n.t("workshop.health_pct", {"pct": health_pct})
	val_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	val_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	val_lbl.add_theme_font_override("font", _Tokens.get_font("data_bold_tight"))
	val_lbl.add_theme_font_size_override("font_size", 18)
	val_lbl.add_theme_color_override("font_color", accent_col)
	vbox.add_child(val_lbl)
	var sub_lbl := Label.new()
	sub_lbl.text = detail_text
	sub_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sub_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sub_lbl.add_theme_font_override("font", _Tokens.get_font("medium"))
	sub_lbl.add_theme_font_size_override("font_size", 11)
	sub_lbl.add_theme_color_override("font_color", _Tokens.get_color("text_muted"))
	vbox.add_child(sub_lbl)


func _damaged_corners_text(values: Array) -> String:
	var affected: Array[String] = []
	for i in mini(values.size(), 4):
		if float(values[i]) > 0.005:
			affected.append(_slot_display_name(i))
	return _I18n.t("workshop.no_damage") if affected.is_empty() else " · ".join(affected)


func _repair_target_damage(slot_index: int) -> float:
	match slot_index:
		SLOT_COOLING:
			return host.get_cooling_damage()
		SLOT_BRAKES:
			return host.get_brake_collision_damage()
		SLOT_ALIGNMENT:
			return host.get_alignment_damage()
		SLOT_HEADLIGHTS:
			return host.get_headlights_damage() if not host.opened_from_results else 0.0
		_:
			return 0.0


func _add_thermal_strip(x: float, y: float, water_c: float, oil_c: float, engine_c: float) -> void:
	var panel := PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_theme_stylebox_override(
		"panel",
		_Tokens.get_flat_stylebox(Color(_Tokens.get_color("bg_surface"), 0.90), _Tokens.get_color("border_subtle"), 1, _Tokens.get_radius("default"), 18, 8)
	)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 18)
	panel.add_child(row)
	var items := [
		{"k": _I18n.t("workshop.water"), "v": "%.0f %s" % [water_c, _I18n.t("hud.units.celsius")]},
		{"k": _I18n.t("workshop.oil"), "v": "%.0f %s" % [oil_c, _I18n.t("hud.units.celsius")]},
		{"k": _I18n.t("workshop.engine"), "v": "%.0f %s" % [engine_c, _I18n.t("hud.units.celsius")]},
	]
	if water_c < 0.0:
		items.remove_at(0)
	for idx in items.size():
		if idx > 0:
			var sep := ColorRect.new()
			sep.custom_minimum_size = Vector2(1, 16)
			sep.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			sep.color = _Tokens.get_color("border_subtle")
			sep.mouse_filter = Control.MOUSE_FILTER_IGNORE
			row.add_child(sep)
		var cell := HBoxContainer.new()
		cell.mouse_filter = Control.MOUSE_FILTER_IGNORE
		cell.add_theme_constant_override("separation", 7)
		row.add_child(cell)
		var k_lbl := Label.new()
		k_lbl.text = str(items[idx]["k"])
		k_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		k_lbl.add_theme_font_override("font", _Tokens.get_font("medium"))
		k_lbl.add_theme_font_size_override("font_size", 12)
		k_lbl.add_theme_color_override("font_color", _Tokens.get_color("text_muted"))
		cell.add_child(k_lbl)
		var v_lbl := Label.new()
		v_lbl.text = str(items[idx]["v"])
		v_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		v_lbl.add_theme_font_override("font", _Tokens.get_font("data_bold_tight"))
		v_lbl.add_theme_font_size_override("font_size", 15)
		v_lbl.add_theme_color_override("font_color", _Tokens.get_color("text_primary"))
		cell.add_child(v_lbl)
	_place(panel, x, y, Vector2(440, 40))


func _tool_slot(index: int, title: String, detail: String, point: Vector2, paint: Color) -> void:
	var tile := _slot(index, "", point, false, TOOL_SLOT_SIZE)
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_theme_constant_override("margin_left", 10)
	margin.add_theme_constant_override("margin_right", 10)
	margin.add_theme_constant_override("margin_top", 8)
	margin.add_theme_constant_override("margin_bottom", 8)
	tile.add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_theme_constant_override("separation", 4)
	margin.add_child(vbox)

	var view := _tool_view(paint)
	view.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vbox.add_child(view)

	var sep := ColorRect.new()
	sep.custom_minimum_size = Vector2(0, 1)
	sep.color = _Tokens.get_color("border_subtle")
	sep.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(sep)

	var title_lbl := Label.new()
	title_lbl.text = title
	title_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	title_lbl.add_theme_font_override("font", RallyUITheme.FONT_DATA_BOLD_TIGHT)
	title_lbl.add_theme_font_size_override("font_size", 13)
	title_lbl.add_theme_color_override("font_color", _Tokens.get_color("text_primary"))
	vbox.add_child(title_lbl)

	var detail_lbl := Label.new()
	detail_lbl.text = detail
	detail_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	detail_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	detail_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	detail_lbl.add_theme_font_override("font", RallyUITheme.FONT_MEDIUM_TIGHT)
	detail_lbl.add_theme_font_size_override("font_size", 11)
	detail_lbl.add_theme_color_override("font_color", _Tokens.get_color("text_muted"))
	vbox.add_child(detail_lbl)


func _wheel_view(index: int, live_update: bool = false, dimensions: Vector2 = WHEEL_VIEW_SIZE) -> SubViewportContainer:
	var mode := SubViewport.UPDATE_ALWAYS if live_update else SubViewport.UPDATE_ONCE
	return Tire3DViewScript.create_wheel_view(
		host.session.vehicle,
		index,
		tire_at(index),
		dimensions,
		Vector3.ZERO,
		true,
		mode,
		false
	)


func _settle_wheel(index: int) -> void:
	for button in buttons:
		if button.index != index:
			continue
		var view := button.find_child("WheelView", true, false) as SubViewportContainer
		if view == null:
			return
		Tire3DViewScript.play_settle_animation(self, view, Vector3.ZERO)
		return


func _tool_view(paint: Color) -> SubViewportContainer:
	var view := _view(Vector2(174, 114), true)
	var world: Node3D = view.get_child(0).get_child(0)
	var model: Node3D = preload("res://assets/rally/service/toolbox/toolbox.scn").instantiate()
	var pivot := Node3D.new()
	pivot.name = "ModelPivot"
	world.add_child(pivot)
	var holder := Node3D.new()
	pivot.add_child(holder)
	holder.add_child(model)
	var bounds := AABB()
	var first := true
	for node in model.find_children("*", "MeshInstance3D", true, false):
		var mesh_node := node as MeshInstance3D
		var local_transform := mesh_node.transform
		var ancestor := mesh_node.get_parent()
		while ancestor != holder:
			if ancestor is Node3D: local_transform = ancestor.transform * local_transform
			ancestor = ancestor.get_parent()
		var box: AABB = local_transform * mesh_node.get_aabb()
		bounds = box if first else bounds.merge(box)
		first = false
		for surface in mesh_node.mesh.get_surface_count():
			var source := mesh_node.get_active_material(surface) as StandardMaterial3D
			if source == null: continue
			var material := ShaderMaterial.new()
			material.shader = preload("res://shaders/props/service_tint.gdshader")
			material.set_shader_parameter("source_color_texture", source.albedo_texture)
			material.set_shader_parameter("paint", paint)
			mesh_node.set_surface_override_material(surface, material)
	var extent := maxf(bounds.size.x, maxf(bounds.size.y, bounds.size.z))
	var factor := 1.0 / maxf(extent, 0.001)
	holder.scale = Vector3.ONE * factor
	holder.position = -bounds.get_center() * factor
	var camera := world.get_child(0) as Camera3D
	camera.size = 1.45
	camera.position = Vector3(1.4, 1.2, 1.8)
	camera.look_at_from_position(camera.position, Vector3.ZERO)
	return view

func _category(value: String, play_sound: bool = true) -> void:
	var normalized := "repairs" if value == "radiator" else value
	if play_sound and category != normalized:
		get_node("/root/UIButtonAudio").play_tab_click()
	category = normalized
	held = -1
	_build()

func _place(control: Control, x: float, y: float, dimensions: Vector2) -> void:
	board.add_child(control)
	control.anchor_left = x
	control.anchor_right = x
	control.anchor_top = y
	control.anchor_bottom = y
	control.offset_left = -dimensions.x/2
	control.offset_right = dimensions.x/2
	control.offset_top = -dimensions.y/2
	control.offset_bottom = dimensions.y/2

func _caption(text: String, x: float, y: float) -> void:
	var label := Label.new()
	label.text = text
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	RallyUITheme.style_label(label, "primary", 13, true, true)
	label.add_theme_font_override("font", RallyUITheme.FONT_DATA_BOLD_TIGHT)
	label.add_theme_stylebox_override(
		"normal",
		RallyUITheme.make_flat_panel(Color(RallyUITheme.BG_WELL, 0.94), RallyUITheme.BORDER_CARD, 1, RallyUITheme.CORNER_RADIUS, 14, 6)
	)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_place(label, x, y, Vector2(182, 30))

func _slot(index: int, title: String, point: Vector2, has_problem: bool = false, dimensions: Vector2 = SLOT_SIZE) -> Button:
	var b := ServiceSlot.new()
	b.workshop = self
	b.index = index
	b.text = title
	b.alignment = HORIZONTAL_ALIGNMENT_CENTER
	b.vertical_icon_alignment = VERTICAL_ALIGNMENT_TOP
	b.add_theme_font_override("font", _Tokens.get_font("button"))
	b.add_theme_font_size_override("font_size", 16)
	b.add_theme_color_override("font_color", _Tokens.get_color("text_primary"))
	b.add_theme_color_override("font_hover_color", _Tokens.get_color("text_white"))
	b.add_theme_color_override("font_focus_color", _Tokens.get_color("text_white"))
	var r := _Tokens.get_radius("default")
	if has_problem:
		var danger := _Tokens.get_color("status_danger")
		b.add_theme_stylebox_override("normal", _Tokens.get_flat_stylebox(Color("#1e1013", 0.94), danger, 2, r, 8, 8))
		b.add_theme_stylebox_override("hover", _Tokens.get_flat_stylebox(Color("#2a1418", 0.96), Color("#f87171"), 3, r, 8, 8))
		b.add_theme_stylebox_override("focus", _Tokens.get_flat_stylebox(Color("#2a1418", 0.98), Color("#f87171"), 3, r, 8, 8))
		b.add_theme_stylebox_override("pressed", _Tokens.get_flat_stylebox(Color("#2a2010", 0.96), _Tokens.get_color("accent_rally"), 2, r, 8, 8))
	else:
		b.add_theme_stylebox_override("normal", _Tokens.get_flat_stylebox(Color(_Tokens.get_color("bg_card"), 0.88), _Tokens.get_color("border_subtle"), 1, r, 8, 8))
		b.add_theme_stylebox_override("hover", _Tokens.get_flat_stylebox(Color(_Tokens.get_color("bg_hover"), 0.96), _Tokens.get_color("border_hover"), 1, r, 8, 8))
		b.add_theme_stylebox_override("focus", _Tokens.get_flat_stylebox(Color(_Tokens.get_color("bg_elevated"), 0.98), _Tokens.get_color("border_focus"), 2, r, 8, 8))
		b.add_theme_stylebox_override("pressed", _Tokens.get_flat_stylebox(Color("#2a2010", 0.96), _Tokens.get_color("accent_rally"), 2, r, 8, 8))
	b.add_theme_stylebox_override("disabled", _Tokens.get_flat_stylebox(Color(_Tokens.get_color("bg_surface"), 0.45), _Tokens.get_color("border_subtle"), 1, r, 8, 8))
	_place(b, point.x, point.y, dimensions)
	b.focus_entered.connect(func(): selected = index)
	b.pressed.connect(func(): selected = index; activate())
	buttons.append(b)
	return b

func _style_discard_slot(bin: Button) -> void:
	var r := _Tokens.get_radius("default")
	var danger := _Tokens.get_color("status_danger")
	bin.add_theme_font_size_override("font_size", 18)
	bin.add_theme_color_override("font_color", Color("#fecaca"))
	bin.add_theme_color_override("font_hover_color", _Tokens.get_color("text_white"))
	bin.add_theme_color_override("font_focus_color", _Tokens.get_color("text_white"))
	bin.add_theme_stylebox_override("normal", _Tokens.get_flat_stylebox(Color("#240e12", 0.94), danger, 2, r, 10, 10))
	bin.add_theme_stylebox_override("hover", _Tokens.get_flat_stylebox(Color("#3a141a", 0.98), Color("#f87171"), 2, r, 10, 10))
	bin.add_theme_stylebox_override("focus", _Tokens.get_flat_stylebox(Color("#3a141a", 0.98), Color("#f87171"), 3, r, 10, 10))
	bin.add_theme_stylebox_override("pressed", _Tokens.get_flat_stylebox(Color("#1a090c", 0.98), danger, 2, r, 10, 10))

func _tire_health_pct(tire: Dictionary) -> int:
	var s: Dictionary = tire.get("state", {})
	if float(s.get("carcass_failure", 0.0)) >= 0.99:
		return 0
	return roundi(clampf(1.0 - float(s.get("wear_fraction", 0.0)), 0.0, 1.0) * 100.0)

func _tire_damage_tags(tire: Dictionary) -> Array[String]:
	var s: Dictionary = tire.get("state", {})
	var tags: Array[String] = []
	if float(s.get("leak_per_second", 0.0)) > 0.0 or float(s.get("pressure_loss_fraction", 0.0)) > 0.85 or float(s.get("carcass_failure", 0.0)) >= 0.99:
		tags.append(_I18n.t("workshop.tire_punctured"))
	if RallyEscortVehicle.tire_is_unseated(s):
		tags.append(_I18n.t("workshop.tire_blown"))
	if float(s.get("rim_deformation", 0.0)) > 0.005:
		tags.append(_I18n.t("workshop.tire_rim"))
	return tags

func _tire_has_problem(tire: Dictionary) -> bool:
	if not _tire_damage_tags(tire).is_empty():
		return true
	return _tire_health_pct(tire) <= 30

func _tire_type_label(tire: Dictionary) -> String:
	var cid := str(tire.get("compound_id", RallyTireCompound.DEFAULT_ID))
	var cat := RallyTireCompound.load_catalog()
	var info := RallyTireCompound.get_compound(cat, cid)
	var for_gravel := bool(info.get("for_gravel", false))
	var is_asphalt := bool(info.get("is_asphalt_tire", false))
	var is_wet := cid.contains("wet")
	if for_gravel and is_asphalt:
		return _I18n.t("workshop.comp_mixed_wet") if is_wet else _I18n.t("workshop.comp_mixed")
	if for_gravel:
		return _I18n.t("workshop.comp_gravel_wet") if is_wet else _I18n.t("workshop.comp_gravel")
	if is_asphalt:
		return _I18n.t("workshop.comp_asphalt_wet") if is_wet else _I18n.t("workshop.comp_asphalt")
	if cid.contains("snow"):
		return _I18n.t("workshop.comp_snow")
	return host._compound_label(cid, true)

func _build_tire_info_overlay(tire: Dictionary) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.anchor_left = 0.0
	panel.anchor_right = 1.0
	panel.anchor_top = 1.0
	panel.anchor_bottom = 1.0
	panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	panel.offset_left = 5.0
	panel.offset_right = -5.0
	panel.offset_bottom = -5.0
	panel.add_theme_stylebox_override(
		"panel",
		RallyUITheme.make_flat_panel(
			Color(0.03, 0.045, 0.07, 0.92),
			RallyUITheme.BORDER_SUBTLE,
			1,
			RallyUITheme.CORNER_RADIUS,
			6,
			5
		)
	)
	var vbox := VBoxContainer.new()
	vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_theme_constant_override("separation", 2)
	panel.add_child(vbox)

	var health_lbl := Label.new()
	health_lbl.text = _I18n.t("workshop.id_health", {"id": int(tire.get("id", 0)), "pct": _tire_health_pct(tire)})
	health_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	health_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	RallyUITheme.style_label(health_lbl, "white", 13, true, false)
	health_lbl.add_theme_font_override("font", RallyUITheme.FONT_DATA_BOLD_TIGHT)
	vbox.add_child(health_lbl)

	var type_lbl := Label.new()
	type_lbl.text = _tire_type_label(tire)
	type_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	type_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	type_lbl.add_theme_font_override("font", RallyUITheme.FONT_MEDIUM_TIGHT)
	type_lbl.add_theme_font_size_override("font_size", 12)
	type_lbl.add_theme_color_override("font_color", _Tokens.get_color("text_gold_soft"))
	vbox.add_child(type_lbl)

	for tag in _tire_damage_tags(tire):
		var dmg_lbl := Label.new()
		dmg_lbl.text = tag
		dmg_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		dmg_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		dmg_lbl.add_theme_font_override("font", RallyUITheme.FONT_DATA_BOLD_TIGHT)
		dmg_lbl.add_theme_font_size_override("font_size", 12)
		dmg_lbl.add_theme_color_override("font_color", Color("#f87171"))
		vbox.add_child(dmg_lbl)

	return panel

func _view(dimensions: Vector2, wheel: bool) -> SubViewportContainer:
	return Tire3DViewScript.create_viewport_container(
		dimensions,
		0.65 if wheel else 5.2,
		Vector3(0.0, 3.0 if wheel else 8.0, 0.0),
		Vector3.BACK if wheel else Vector3.FORWARD,
		SubViewport.UPDATE_ALWAYS
	)

func _condition(tire: Dictionary) -> String:
	var lines := "%s\n%s" % [_I18n.t("workshop.id_health", {"id": int(tire.get("id", 0)), "pct": _tire_health_pct(tire)}), _tire_type_label(tire)]
	for tag in _tire_damage_tags(tire):
		lines += "\n" + tag
	return lines

func tool_available(index: int) -> bool:
	return index in [7,8] and bool(host.session.vehicle.tire_inventory.repair_kits[index-7])

func compatible(source: int, target: int) -> bool:
	if source in [7, 8]:
		return REPAIR_TARGETS.has(target) and tool_available(source) and _repair_target_damage(target) > 0.001
	if tire_at(source).is_empty(): return false
	if target == 9: return source >= 5
	if REPAIR_TARGETS.has(target): return false
	return target < 4 or (source < 4 and not tire_at(target).is_empty())

func select_slot(index: int) -> void:
	selected = index

func activate() -> void:
	if held < 0:
		if not tire_at(selected).is_empty() or tool_available(selected): held = selected
	elif held == selected: cancel_transfer()
	elif compatible(held,selected):
		var source := held
		held = -1
		if REPAIR_TARGETS.has(selected):
			var target_id: String = REPAIR_TARGETS[selected]
			var heavy := (source == 8)
			var ok := false
			if host.session.has_method("on_quick_repair_requested"):
				ok = bool(host.session.on_quick_repair_requested(target_id, heavy))
			elif target_id == "cooling" and host.session.has_method("on_quick_repair_radiator_requested"):
				ok = bool(host.session.on_quick_repair_radiator_requested(heavy))
			if ok:
				var repair_message := _I18n.t("workshop.repaired_brakes") if target_id == "brakes" else (_I18n.t("workshop.repaired_alignment") if target_id == "alignment" else (_I18n.t("workshop.repaired_ventilation") if host.cooling_damage_label() == "VENTILACIÓN" else _I18n.t("workshop.repaired_radiator")))
				var extra_ms := 60000 if heavy else 30000
				if target_id == "headlights":
					host.notice = _I18n.t("workshop.repaired_headlights_msg")
				elif host.opened_from_results:
					host.notice = _I18n.t("workshop.repaired_extra_msg", {"part": repair_message, "sec": 60 if heavy else 30})
				else:
					host.mark_service_change(extra_ms)
					host.notice = _I18n.t("workshop.repaired_resume_msg", {"part": repair_message, "sec": host.get_pending_resume_penalty_seconds()})
				if target_id != "headlights":
					host.persist()
				if host.has_method("refresh_damage_strip"):
					host.refresh_damage_strip()
			_build()
		elif selected == 9:
			var id: int = tire_at(source).id
			var dialog := ConfirmationDialog.new()
			dialog.dialog_text = _I18n.t("workshop.confirm_discard_spare", {"id": id})
			add_child(dialog)
			dialog.confirmed.connect(func():
				if host.session.vehicle.discard_spare(id):
					host._finish_wheel_action()
				host.show_inventory())
			dialog.canceled.connect(dialog.queue_free)
			dialog.popup_centered()
		else:
			host._on_drop_action({"source_type":"mounted" if source<4 else "spare","index":source if source<4 else source-5,"tire":tire_at(source)},"mounted" if selected<4 else "spare",selected if selected<4 else selected-5)
	_refresh_wheel_states()


func _notification(what: int) -> void:
	if what == NOTIFICATION_DRAG_BEGIN:
		var data: Variant = get_viewport().gui_get_drag_data()
		if data is Dictionary and data.get("slot", -1) in [0, 1, 2, 3, 5, 6]:
			_drag_wheel = data.slot
			_refresh_wheel_states()
	elif what == NOTIFICATION_DRAG_END and _drag_wheel >= 0:
		_drag_wheel = -1
		_refresh_wheel_states()


func _refresh_wheel_states() -> void:
	for b in buttons:
		if not is_instance_valid(b):
			continue
		if b.index in [0, 1, 2, 3, 5, 6]:
			b.refresh_wheel()
		else:
			b.modulate = Color("e5a93c") if b.index == held else (Color("8bdfac") if held>=0 and compatible(held,b.index) else Color.WHITE)

func cancel_transfer() -> bool:
	var was := held >= 0
	held = -1
	_refresh_wheel_states()
	return was


func _move_spatial(dir: Vector2) -> void:
	if buttons.is_empty():
		return
	var cur := buttons[0]
	for b in buttons:
		if is_instance_valid(b) and b.index == selected:
			cur = b
			break
	var origin := cur.position + cur.size * 0.5
	var best: Button = null
	var best_score := 1e12
	for b in buttons:
		if not is_instance_valid(b) or b == cur:
			continue
		var delta := (b.position + b.size * 0.5) - origin
		var proj := delta.dot(dir)
		if proj <= 4.0:
			continue
		var perp := absf(delta.cross(dir))
		var score := proj + perp * 2.5
		if score < best_score:
			best_score = score
			best = b
	if best == null and dir.y != 0:
		_leave_board(dir.y < 0)
		return
	if best == null:
		# Wrap around to the farthest button on the opposite side of dir.
		var worst_proj := 1e12
		for b in buttons:
			if not is_instance_valid(b) or b == cur:
				continue
			var proj := ((b.position + b.size * 0.5) - origin).dot(dir)
			if proj < worst_proj:
				worst_proj = proj
				best = b
	if best != null:
		best.grab_focus()


func _leave_board(up: bool) -> void:
	var path := "garage.front_pressure" if up else "garage.rear_pressure"
	if pressure_sliders.has(path):
		pressure_sliders[path].slider.grab_focus()
	elif up:
		host.options_button.grab_focus()
	else:
		host.inventory_nav.get_child(0).grab_focus()


func _panel_direction(event: InputEvent, focused: Control) -> bool:
	var dx := int(event.is_action_pressed("ui_right")) - int(event.is_action_pressed("ui_left"))
	var dy := int(event.is_action_pressed("ui_down")) - int(event.is_action_pressed("ui_up"))
	if dx == 0 and dy == 0:
		return false
	for path in pressure_sliders:
		var row = pressure_sliders[path]
		if focused != row.slider:
			continue
		if dx != 0:
			row.slider.value += dx * row.step_size
		elif dy < 0 and path == "garage.front_pressure":
			host.options_button.grab_focus()
		elif dy > 0 and path == "garage.rear_pressure":
			host.inventory_nav.get_child(0).grab_focus()
		else:
			_focus_slot()
		return true
	var header := [host.options_button, host.close_button]
	var footer := []
	for child in host.inventory_nav.get_children():
		if child is Button and not child.disabled:
			footer.append(child)
	if not focused in header and not focused in footer:
		return false
	var actions := header if focused in header else footer
	if dx != 0:
		actions[posmod(actions.find(focused) + dx, actions.size())].grab_focus()
	elif focused in header and dy < 0:
		footer[0].grab_focus()
	elif focused in footer and dy > 0:
		host.options_button.grab_focus()
	elif pressure_sliders.is_empty():
		_focus_slot()
	else:
		_leave_board(dy > 0)
	return true


func _focus_slot() -> void:
	for slot in buttons:
		if slot.index == selected:
			slot.grab_focus()
			return
	if not buttons.is_empty():
		buttons[0].grab_focus()


var _menu_stick := preload("res://scripts/input/input_bindings.gd").MenuStick.new()


func _input(event: InputEvent) -> void:
	if not host.modal.is_visible_in_tree() or host.current_view != "inventory":
		return
	if event.is_action_pressed(InputBindings.WORKSHOP_WHEELS):
		_category("wheels")
	elif event.is_action_pressed(InputBindings.WORKSHOP_REPAIRS):
		_category("repairs")
	elif event.is_action_pressed(InputBindings.WORKSHOP_QUICK_REPAIR):
		if held in [7, 8]:
			var best_target := SLOT_COOLING
			var best_dmg := -1.0
			for t in REPAIR_TARGETS:
				var dmg := _repair_target_damage(t)
				if dmg > best_dmg:
					best_dmg = dmg
					best_target = t
			selected = best_target
			activate()
	else:
		var nav := _menu_stick.translate(event)
		var focused := get_viewport().gui_get_focus_owner()
		if focused != null and (not focused is Button or not buttons.has(focused)):
			if is_instance_valid(host.inventory_nav) and _panel_direction(nav, focused):
				get_viewport().set_input_as_handled()
			return
		_handle_navigation(nav)
		return
	get_viewport().set_input_as_handled()


func _handle_navigation(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		match (event as InputEventKey).keycode:
			KEY_LEFT:
				_move_spatial(Vector2.LEFT)
			KEY_RIGHT:
				_move_spatial(Vector2.RIGHT)
			KEY_UP:
				_move_spatial(Vector2.UP)
			KEY_DOWN:
				_move_spatial(Vector2.DOWN)
			_:
				return
		get_viewport().set_input_as_handled()
		return
	if event is InputEventJoypadButton and event.pressed:
		match event.button_index:
			JOY_BUTTON_A:
				if not buttons.has(get_viewport().gui_get_focus_owner()): return
				activate()
			JOY_BUTTON_DPAD_RIGHT:
				_move_spatial(Vector2.RIGHT)
			JOY_BUTTON_DPAD_LEFT:
				_move_spatial(Vector2.LEFT)
			JOY_BUTTON_DPAD_DOWN:
				_move_spatial(Vector2.DOWN)
			JOY_BUTTON_DPAD_UP:
				_move_spatial(Vector2.UP)
			_: return
		get_viewport().set_input_as_handled()


const HeldPreviewScript := preload("res://scripts/rally/rally_held_part_preview.gd")

class PartDragPreview extends HeldPreviewScript:
	pass

class ServiceSlot extends Button:
	var workshop: VBoxContainer
	var index: int
	var damaged := false

	func refresh_wheel() -> void:
		var src: int = workshop._drag_wheel if workshop._drag_wheel >= 0 else workshop.held
		var over: bool = is_hovered() or (has_focus() and workshop._drag_wheel < 0)
		var mode := "damage" if damaged else "idle"
		if src == index:
			mode = "held"
		elif src >= 0:
			mode = ("target" if over else "valid") if workshop.compatible(src, index) else "blocked"
		elif over:
			mode = "focus" if has_focus() else "hover"
		var view := find_child("WheelView", true, false) as SubViewportContainer
		Tire3DViewScript.Highlight.style(self, view, mode)

	func _get_drag_data(_pos: Vector2) -> Variant:
		if workshop.tire_at(index).is_empty() and not workshop.tool_available(index): return null
		var preview := PartDragPreview.new()
		if index in [7, 8]:
			preview.model_view = workshop._tool_view(Color("eadcc0") if index == 7 else Color("f28b87"))
		else:
			preview.model_view = workshop._wheel_view(index, true)
		var world: Node3D = preview.model_view.get_child(0).get_child(0)
		preview.pivot = world.get_node("ModelPivot")
		preview.add_child(preview.model_view)
		set_drag_preview(preview)
		return {"slot":index}
	func _can_drop_data(_pos: Vector2,data: Variant) -> bool:
		return data is Dictionary and data.has("slot") and workshop.compatible(int(data.slot),index)
	func _drop_data(_pos: Vector2,data: Variant) -> void:
		workshop.held = int(data.slot)
		workshop.selected = index
		var host: CanvasLayer = workshop.host
		var wheel_id: int = int(workshop.tire_at(int(data.slot)).get("id", -1))
		workshop.activate()
		if wheel_id >= 0 and index in [0, 1, 2, 3, 5, 6]:
			var refreshed = host.content.get_child(0)
			if int(refreshed.tire_at(index).get("id", -1)) == wheel_id:
				refreshed._settle_wheel(index)

