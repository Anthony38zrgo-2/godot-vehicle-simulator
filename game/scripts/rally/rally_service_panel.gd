extends CanvasLayer
signal confirmed
signal back_requested

const _Tokens := preload("res://scripts/ui/core/ui_token_registry.gd")
const _Theme := preload("res://scripts/ui/core/ui_theme_builder.gd")
const _Calc := preload("res://scripts/ui/services/service_repair_calculator.gd")
const _Catalog := preload("res://scripts/ui/services/menu_catalog_service.gd")
const _I18n := preload("res://scripts/ui/services/ui_localization_service.gd")
const _MeterScript := preload("res://ui/atoms/ui_progress_meter.gd")

const SERVICE_BG_PATH := "res://assets/rally/garage/service_repairs_inca.jpg"

var PARTS: Dictionary = {}
var WASH_MINUTES: int = 5
var vehicle
var manager
var rows: Array[Dictionary] = []
var tire_actions: Array[Dictionary] = []
var summary: Label
var time_bar: ProgressBar
var commit: Button
var wash_box: CheckBox
var save_error := ""
var limit_minutes := 30.0
var penalty_per_minute := 10
var window_key := ""
var cost_inflate := 2
var cost_rim := 5


func _init() -> void:
	PARTS = _Calc.get_parts_dict()
	WASH_MINUTES = int(_Catalog.get_service_parts().get("wash_minutes", 5))


func _wheel_codes() -> Array[String]:
	return [
		_I18n.t("hud.wheels.fl"),
		_I18n.t("hud.wheels.fr"),
		_I18n.t("hud.wheels.rl"),
		_I18n.t("hud.wheels.rr"),
	]


func _localize_weather_name(raw_name: String) -> String:
	var key := raw_name.strip_edges().to_lower()
	if key.is_empty():
		return raw_name
	return _I18n.t("weather.names." + key, {}, raw_name)


func _load_bg_texture() -> Texture2D:
	if ResourceLoader.exists(SERVICE_BG_PATH):
		var tex := load(SERVICE_BG_PATH) as Texture2D
		if tex != null:
			return tex
	if FileAccess.file_exists(SERVICE_BG_PATH):
		var img := Image.load_from_file(ProjectSettings.globalize_path(SERVICE_BG_PATH))
		if img != null and not img.is_empty():
			return ImageTexture.create_from_image(img)
	return null


func _service_costs(window: Dictionary) -> Dictionary:
	var event_doc: Dictionary = (manager as RallyEventManager).event_doc if manager != null else {}
	return _Calc.resolve_service_costs(window, event_doc)


func open(car, event_manager, window: Dictionary) -> void:
	var music := get_node_or_null("/root/RallyMusic")
	if music != null and music.has_method("on_enter_service"):
		music.call("on_enter_service")
	elif music != null and music.has_method("on_enter_garage"):
		music.call("on_enter_garage")
	elif music != null and music.has_method("play_menu_music"):
		music.call("play_menu_music")
	vehicle = car
	manager = event_manager
	window_key = str(window.get("window_key", ""))
	limit_minutes = maxf(float(window.get("repair_minutes", 30.0)), 0.0)
	penalty_per_minute = maxi(int(window.get("repair_penalty_seconds_per_minute", 10)), 0)
	var costs := _service_costs(window)
	cost_inflate = int(costs.get("inflate", 2))
	cost_rim = int(costs.get("rim", 5))
	layer = 110
	process_mode = Node.PROCESS_MODE_ALWAYS

	var c_white := _Tokens.get_color("text_white")
	var c_text := _Tokens.get_color("text_primary")
	var c_muted := _Tokens.get_color("text_muted")
	var c_accent := _Tokens.get_color("accent_rally")
	var c_info := _Tokens.get_color("status_info")
	var c_success := _Tokens.get_color("status_success")

	# 1. Foto de servicio a pantalla completa (despejada a la derecha)
	var bg_rect := TextureRect.new()
	bg_rect.name = "BackgroundImage"
	bg_rect.texture = _load_bg_texture()
	bg_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	bg_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	bg_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg_rect)

	# 2. Degradado horizontal suave: fondo oscuro limpio a la izquierda, imagen libre a la derecha
	var scrim := TextureRect.new()
	scrim.name = "ServiceLeftScrim"
	scrim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scrim.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	scrim.stretch_mode = TextureRect.STRETCH_SCALE
	scrim.mouse_filter = Control.MOUSE_FILTER_STOP
	scrim.texture = _make_left_scrim_texture()
	add_child(scrim)
	preload("res://ui/atoms/ui_checkered_backdrop.gd").mount(scrim, 0.22)

	# 3. Columna izquierda minimalista de Área de Servicio (~47% del ancho)
	var left_container := MarginContainer.new()
	left_container.name = "ServiceLeftArea"
	left_container.theme = _Theme.get_menu_theme()
	left_container.anchor_left = 0.0
	left_container.anchor_top = 0.0
	left_container.anchor_right = 0.47
	left_container.anchor_bottom = 1.0
	left_container.add_theme_constant_override("margin_left", 38)
	left_container.add_theme_constant_override("margin_right", 28)
	left_container.add_theme_constant_override("margin_top", 28)
	left_container.add_theme_constant_override("margin_bottom", 26)
	scrim.add_child(left_container)

	var panel := VBoxContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	panel.add_theme_constant_override("separation", 10)
	left_container.add_child(panel)

	# Cabecera minimalista
	var title := Label.new()
	title.text = _I18n.t("service.title")
	title.add_theme_font_override("font", _Tokens.get_font("logo_inline"))
	title.add_theme_font_size_override("font_size", 34)
	title.add_theme_color_override("font_color", c_white)
	title.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.75))
	title.add_theme_constant_override("shadow_offset_y", 2)
	panel.add_child(title)

	var accent_line := ColorRect.new()
	accent_line.custom_minimum_size = Vector2(0, 1)
	accent_line.color = Color(c_accent, 0.55)
	accent_line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(accent_line)

	var weather_str := _weather_text()
	if not weather_str.is_empty():
		var weather_label := Label.new()
		weather_label.text = weather_str
		weather_label.add_theme_font_override("font", _Tokens.get_font("medium"))
		weather_label.add_theme_font_size_override("font_size", 11)
		weather_label.add_theme_color_override("font_color", Color(c_info, 0.9))
		panel.add_child(weather_label)

	# Bloque compacto de presupuesto de tiempo
	var time_header := HBoxContainer.new()
	time_header.add_theme_constant_override("separation", 8)
	panel.add_child(time_header)

	var time_caption := Label.new()
	time_caption.text = _I18n.t("service.time_header")
	time_caption.add_theme_font_override("font", _Tokens.get_font("subtitle"))
	time_caption.add_theme_font_size_override("font_size", 12)
	time_caption.add_theme_color_override("font_color", c_muted)
	time_header.add_child(time_caption)

	var time_spacer := Control.new()
	time_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	time_header.add_child(time_spacer)

	summary = Label.new()
	summary.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	summary.add_theme_font_override("font", _Tokens.get_font("data_bold_tight"))
	summary.add_theme_font_size_override("font_size", 12)
	time_header.add_child(summary)

	var time_meter := _MeterScript.new()
	time_meter.title_label.hide()
	time_meter.value_label.hide()
	time_bar = time_meter.progress_bar
	time_bar.max_value = maxf(limit_minutes, 1.0)
	time_bar.value = 0
	time_bar.show_percentage = false
	time_bar.custom_minimum_size = Vector2(0, 8)
	panel.add_child(time_meter)

	# Lista única organizada y limpia con scroll vertical
	var repair_scroll := ScrollContainer.new()
	repair_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	repair_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	panel.add_child(repair_scroll)

	var repair_list := VBoxContainer.new()
	repair_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	repair_list.add_theme_constant_override("separation", 14)
	repair_scroll.add_child(repair_list)

	# Sección 1: Mecánica y Carrocería
	var mech_section := VBoxContainer.new()
	mech_section.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mech_section.add_theme_constant_override("separation", 4)

	PARTS = _Calc.get_parts_dict()
	var damage: Dictionary = vehicle.damage_snapshot()
	var thermal: VehicleThermalModel = vehicle.simulation.thermal_model
	for key in PARTS:
		if (
			(key == "radiator" and thermal.cooling_damage_label() != "RADIADOR")
			or (key == "air_cooling" and not thermal.air_cooling_damage_enabled())
		):
			continue
		var amount := float(damage.get(key, 0.0)) if key in ["engine", "radiator", "air_cooling", "transmission", "headlights"] else (1.0 if bool(damage.get("visual", {}).get(key, false)) else 0.0)
		_add_row(mech_section, key, str(PARTS[key][0]), amount, float(PARTS[key][1]))
	var w_codes := _wheel_codes()
	for i in 4:
		var code: String = w_codes[i]
		var wear := float(vehicle.simulation.thermal_model.brake_wear_fraction[i])
		var collision := float(vehicle.simulation.brake_collision_loss[i])
		_add_row(mech_section, "brake_%d" % i, _I18n.t("service.brake_wheel", {"wheel": code}), 1.0 - (1.0 - wear) * (1.0 - collision), 15.0)
		_add_row(mech_section, "alignment_%d" % i, _I18n.t("service.suspension_wheel", {"wheel": code}), float(vehicle.simulation.alignment_collision_damage[i]), 12.0)

	if vehicle.simulation.dirt.is_dirty():
		_add_wash_row(mech_section)

	if mech_section.get_child_count() > 0:
		repair_list.add_child(_make_section_header(_I18n.t("service.section_mechanical"), c_accent))
		repair_list.add_child(mech_section)

	# Sección 2: Neumáticos (dañados interactivos + resumen compacto de sanos)
	var tire_section := VBoxContainer.new()
	tire_section.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tire_section.add_theme_constant_override("separation", 6)
	var has_tire_info := _build_tire_repairs(tire_section)
	if has_tire_info:
		repair_list.add_child(_make_section_header(_I18n.t("service.section_tires"), c_accent))
		repair_list.add_child(tire_section)

	if rows.is_empty() and tire_actions.is_empty() and wash_box == null:
		var healthy := Label.new()
		healthy.text = _I18n.t("service.perfect_condition")
		healthy.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		healthy.add_theme_font_override("font", _Tokens.get_font("regular"))
		healthy.add_theme_font_size_override("font_size", 12)
		healthy.add_theme_color_override("font_color", c_success)
		repair_list.add_child(healthy)

	# Pie minimalista: regla de penalización + botón de confirmación
	var footer_line := ColorRect.new()
	footer_line.custom_minimum_size = Vector2(0, 1)
	footer_line.color = Color(c_text, 0.14)
	footer_line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(footer_line)

	var footer_hint := Label.new()
	footer_hint.text = _I18n.t("service.overrun_hint", {"sec": penalty_per_minute, "pmin": cost_inflate, "rmin": cost_rim})
	footer_hint.add_theme_font_override("font", _Tokens.get_font("regular"))
	footer_hint.add_theme_font_size_override("font_size", 10)
	footer_hint.add_theme_color_override("font_color", Color(c_muted, 0.85))
	panel.add_child(footer_hint)

	commit = Button.new()
	commit.text = _I18n.t("service.confirm_continue")
	_Theme.apply_tone_button(commit, "gold", 16, 20, 10)
	commit.pressed.connect(_commit)
	panel.add_child(commit)

	_refresh()
	if not rows.is_empty():
		(rows[0].box as CheckBox).grab_focus()
	elif not tire_actions.is_empty():
		(tire_actions[0].box as CheckBox).grab_focus()
	elif wash_box != null and not wash_box.disabled:
		wash_box.grab_focus()
	else:
		commit.grab_focus()


func _make_left_scrim_texture() -> GradientTexture2D:
	var grad := Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 0.42, 0.56, 0.72, 1.0])
	grad.colors = PackedColorArray([
		Color(0.02, 0.03, 0.05, 0.93),
		Color(0.02, 0.03, 0.05, 0.88),
		Color(0.02, 0.03, 0.05, 0.42),
		Color(0.02, 0.03, 0.05, 0.10),
		Color(0.02, 0.03, 0.05, 0.05),
	])
	var tex := GradientTexture2D.new()
	tex.gradient = grad
	tex.fill_from = Vector2(0.0, 0.5)
	tex.fill_to = Vector2(1.0, 0.5)
	tex.width = 256
	tex.height = 1
	return tex


func _make_section_header(label_text: String, accent_color: Color) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	var lbl := Label.new()
	lbl.text = label_text
	lbl.add_theme_font_override("font", _Tokens.get_font("subtitle"))
	lbl.add_theme_font_size_override("font_size", 13)
	lbl.add_theme_color_override("font_color", accent_color)
	box.add_child(lbl)
	var line := ColorRect.new()
	line.custom_minimum_size = Vector2(0, 1)
	line.color = Color(accent_color, 0.25)
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(line)
	return box


func _make_row_divider() -> ColorRect:
	var div := ColorRect.new()
	div.custom_minimum_size = Vector2(0, 1)
	div.color = Color(_Tokens.get_color("text_primary"), 0.08)
	div.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return div


func _weather_text() -> String:
	if manager == null or (manager as RallyEventManager).weather_schedule.is_empty():
		return ""
	var em := manager as RallyEventManager
	var cur := "—"
	var nxt := "—"
	if em.cursor >= 0 and em.cursor < em.weather_schedule.size():
		var cw := RallyWeatherScheduler.get_stage_dominant_weather(em.weather_schedule[em.cursor])
		cur = "%s %0.0f%s" % [_localize_weather_name(str(cw.get("name", ""))), float(cw.get("temp_c", 18.0)), _I18n.t("hud.units.celsius")]
	if em.cursor + 1 >= 0 and em.cursor + 1 < em.stage_forecasts.size():
		var nw: Dictionary = (em.stage_forecasts[em.cursor + 1] as Dictionary).get("weather", {})
		nxt = "%s %0.0f%s" % [_localize_weather_name(str(nw.get("name", ""))), float(nw.get("temp_c", 15.0)), _I18n.t("hud.units.celsius")]
	elif em.cursor + 1 >= 0 and em.cursor + 1 < em.weather_schedule.size():
		var nw2 := RallyWeatherScheduler.get_stage_dominant_weather(em.weather_schedule[em.cursor + 1])
		nxt = "%s %0.0f%s" % [_localize_weather_name(str(nw2.get("name", ""))), float(nw2.get("temp_c", 15.0)), _I18n.t("hud.units.celsius")]
	return _I18n.t("service.weather_line", {"cur": cur, "next": nxt})


func _build_tire_repairs(list: VBoxContainer) -> bool:
	if vehicle == null or vehicle.tire_inventory == null:
		return false
	vehicle.sync_tire_inventory()
	var inv: RallyTireInventory = vehicle.tire_inventory
	var wheel_codes := _wheel_codes()
	var healthy_mounted_parts: Array[String] = []
	var healthy_spares := 0
	var healthy_stock := 0
	var damaged_count := 0

	for i in mini(inv.mounted.size(), 4):
		var tire: Dictionary = inv.mounted[i]
		if _tire_needs_attention(inv, tire):
			_add_tire_row(list, _I18n.t("service.mounted_prefix", {"wheel": wheel_codes[i]}), tire)
			damaged_count += 1
		else:
			var wear := float((tire.get("state", {}) as Dictionary).get("wear_fraction", 0.0)) * 100.0
			healthy_mounted_parts.append("%s %0.0f%%" % [wheel_codes[i], wear])

	for i in inv.spares.size():
		var tire: Dictionary = inv.spares[i]
		if _tire_needs_attention(inv, tire):
			_add_tire_row(list, _I18n.t("service.trunk_slot", {"n": i + 1}), tire)
			damaged_count += 1
		else:
			healthy_spares += 1

	for i in inv.service_stock.size():
		var tire: Dictionary = inv.service_stock[i]
		if _tire_needs_attention(inv, tire):
			_add_tire_row(list, _I18n.t("service.stock_slot", {"n": i + 1}), tire)
			damaged_count += 1
		else:
			healthy_stock += 1

	var summary_lines: Array[String] = []
	if not healthy_mounted_parts.is_empty():
		summary_lines.append(_I18n.t("service.mounted_ok") + " · ".join(healthy_mounted_parts))
	var reserve_parts: Array[String] = []
	if healthy_spares > 0:
		reserve_parts.append(_I18n.t("service.trunk_count", {"n": healthy_spares}))
	if healthy_stock > 0:
		reserve_parts.append(_I18n.t("service.stock_count", {"n": healthy_stock}))
	if not reserve_parts.is_empty():
		summary_lines.append(_I18n.t("service.reserve_healthy") + " · ".join(reserve_parts))

	if not summary_lines.is_empty():
		var ok_lbl := Label.new()
		ok_lbl.text = "\n".join(summary_lines)
		ok_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		ok_lbl.add_theme_font_override("font", _Tokens.get_font("regular"))
		ok_lbl.add_theme_font_size_override("font_size", 11)
		ok_lbl.add_theme_color_override("font_color", _Tokens.get_color("text_muted"))
		list.add_child(ok_lbl)

	return damaged_count > 0 or not summary_lines.is_empty()


func _tire_needs_attention(inv: RallyTireInventory, tire: Dictionary) -> bool:
	return inv.is_carcass_destroyed(tire) or inv.is_punctured(tire) or inv.is_rim_damaged(tire)


func _tire_status(inv: RallyTireInventory, tire: Dictionary) -> String:
	if inv.is_carcass_destroyed(tire):
		return _I18n.t("service.tire_blown")
	if inv.is_punctured(tire) and inv.is_rim_damaged(tire):
		return _I18n.t("service.tire_punctured_rim")
	if inv.is_punctured(tire):
		return _I18n.t("service.tire_punctured")
	if inv.is_rim_damaged(tire):
		return _I18n.t("service.tire_rim_damaged")
	return "OK"


func _add_tire_row(list: VBoxContainer, slot_label: String, tire: Dictionary) -> void:
	var inv: RallyTireInventory = vehicle.tire_inventory
	var tire_id := int(tire.get("id", 0))
	var cid := str(tire.get("compound_id", "gravel_normal"))
	var state: Dictionary = tire.get("state", {})
	var wear := float(state.get("wear_fraction", 0.0)) * 100.0
	var status := _tire_status(inv, tire)
	var is_dest := inv.is_carcass_destroyed(tire)
	var is_punc := inv.is_punctured(tire)
	var is_rim := inv.is_rim_damaged(tire)

	var hbox := HBoxContainer.new()
	hbox.add_theme_constant_override("separation", 10)
	list.add_child(hbox)

	var text_col := VBoxContainer.new()
	text_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text_col.add_theme_constant_override("separation", 1)
	hbox.add_child(text_col)

	var name_lbl := Label.new()
	var comp_label := RallyTireCompound.compound_label(cid, false)
	name_lbl.text = "%s · #%d (%s)" % [slot_label, tire_id, comp_label]
	name_lbl.add_theme_font_override("font", _Tokens.get_font("medium"))
	name_lbl.add_theme_font_size_override("font_size", 12)
	name_lbl.add_theme_color_override("font_color", _Tokens.get_color("text_primary"))
	text_col.add_child(name_lbl)

	var meta_lbl := Label.new()
	meta_lbl.text = _I18n.t("service.tire_wear", {"status": status, "pct": "%0.0f" % wear})
	meta_lbl.add_theme_font_override("font", _Tokens.get_font("regular"))
	meta_lbl.add_theme_font_size_override("font_size", 10)
	meta_lbl.add_theme_color_override("font_color", _Tokens.get_color("status_danger"))
	text_col.add_child(meta_lbl)

	if is_dest:
		var dest_lbl := Label.new()
		dest_lbl.text = _I18n.t("service.irreparable")
		dest_lbl.add_theme_color_override("font_color", _Tokens.get_color("status_danger"))
		dest_lbl.add_theme_font_override("font", _Tokens.get_font("data_bold_tight"))
		dest_lbl.add_theme_font_size_override("font_size", 10)
		hbox.add_child(dest_lbl)
	else:
		if is_punc:
			var cb := _make_repair_checkbox()
			cb.text = _I18n.t("service.inflate_btn", {"min": cost_inflate})
			cb.add_theme_font_override("font", _Tokens.get_font("medium"))
			cb.add_theme_font_size_override("font_size", 11)
			hbox.add_child(cb)
			tire_actions.append({"kind": "inflate", "tire_id": tire_id, "minutes": cost_inflate, "box": cb})
		if is_rim:
			var cb2 := _make_repair_checkbox()
			cb2.text = _I18n.t("service.rim_btn", {"min": cost_rim})
			cb2.add_theme_font_override("font", _Tokens.get_font("medium"))
			cb2.add_theme_font_size_override("font_size", 11)
			hbox.add_child(cb2)
			tire_actions.append({"kind": "rim", "tire_id": tire_id, "minutes": cost_rim, "box": cb2})

	list.add_child(_make_row_divider())


func _add_row(list: VBoxContainer, key: String, title: String, damage: float, full_minutes: float) -> void:
	if damage <= 0.0001:
		return
	var minutes := maxi(1, ceili(clampf(damage, 0.0, 1.0) * full_minutes))
	var hbox := HBoxContainer.new()
	hbox.add_theme_constant_override("separation", 10)
	list.add_child(hbox)

	var box := _make_repair_checkbox()
	box.text = title
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_font_override("font", _Tokens.get_font("medium"))
	box.add_theme_font_size_override("font_size", 12)
	box.add_theme_color_override("font_color", _Tokens.get_color("text_primary"))
	hbox.add_child(box)

	var dmg_lbl := Label.new()
	dmg_lbl.text = "%.0f%%" % (clampf(damage, 0.0, 1.0) * 100.0)
	dmg_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	dmg_lbl.custom_minimum_size = Vector2(44, 0)
	dmg_lbl.add_theme_font_override("font", _Tokens.get_font("data_bold_tight"))
	dmg_lbl.add_theme_font_size_override("font_size", 11)
	dmg_lbl.add_theme_color_override("font_color", _Tokens.get_color("status_danger") if damage >= 0.45 else _Tokens.get_color("accent_rally"))
	hbox.add_child(dmg_lbl)

	var min_lbl := Label.new()
	min_lbl.text = "%d min" % minutes
	min_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	min_lbl.custom_minimum_size = Vector2(54, 0)
	min_lbl.add_theme_font_override("font", _Tokens.get_font("data_bold_tight"))
	min_lbl.add_theme_font_size_override("font_size", 11)
	min_lbl.add_theme_color_override("font_color", _Tokens.get_color("text_muted"))
	hbox.add_child(min_lbl)

	list.add_child(_make_row_divider())
	rows.append({"key": key, "minutes": minutes, "box": box})


func _add_wash_row(list: VBoxContainer) -> void:
	var hbox := HBoxContainer.new()
	hbox.add_theme_constant_override("separation", 10)
	list.add_child(hbox)

	wash_box = _make_repair_checkbox()
	wash_box.text = _I18n.t("service.body_wash")
	wash_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	wash_box.add_theme_font_override("font", _Tokens.get_font("medium"))
	wash_box.add_theme_font_size_override("font_size", 12)
	wash_box.add_theme_color_override("font_color", _Tokens.get_color("text_primary"))
	hbox.add_child(wash_box)

	var min_lbl := Label.new()
	min_lbl.text = "%d min" % WASH_MINUTES
	min_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	min_lbl.custom_minimum_size = Vector2(54, 0)
	min_lbl.add_theme_font_override("font", _Tokens.get_font("data_bold_tight"))
	min_lbl.add_theme_font_size_override("font_size", 11)
	min_lbl.add_theme_color_override("font_color", _Tokens.get_color("text_muted"))
	hbox.add_child(min_lbl)

	list.add_child(_make_row_divider())


func _make_repair_checkbox() -> CheckBox:
	var box := CheckBox.new()
	box.set_meta("custom_button_sound", true)
	box.toggled.connect(func(_on: bool): _refresh())
	box.pressed.connect(func():
		var audio := get_node_or_null("/root/UIButtonAudio")
		if audio != null and audio.has_method("play_repair_selection"):
			audio.play_repair_selection()
	)
	return box


func _minutes() -> int:
	var total := 0
	for row in rows:
		if (row.box as CheckBox).button_pressed:
			total += int(row.minutes)
	for tact in tire_actions:
		if (tact.box as CheckBox).button_pressed:
			total += int(tact.minutes)
	return total + (WASH_MINUTES if wash_box != null and wash_box.button_pressed else 0)


func _refresh() -> void:
	if summary == null:
		return
	var total := _minutes()
	if wash_box != null:
		var other_minutes := total - (WASH_MINUTES if wash_box.button_pressed else 0)
		wash_box.disabled = other_minutes + WASH_MINUTES > limit_minutes
		if wash_box.disabled and wash_box.button_pressed:
			wash_box.set_pressed_no_signal(false)
			total -= WASH_MINUTES
	var excess := maxi(0, ceili(float(total) - limit_minutes))
	var remaining := maxi(0, ceili(limit_minutes - float(total)))
	var penalty_s := _Calc.compute_overtime_penalty_seconds(float(total), limit_minutes, penalty_per_minute)
	if time_bar != null:
		time_bar.max_value = maxf(limit_minutes, 1.0)
		time_bar.value = mini(total, int(limit_minutes))
		if time_bar.has_method("set_fill_color"):
			time_bar.set_fill_color(_Tokens.get_color("status_danger") if excess > 0 else _Tokens.get_color("accent_rally"))
	if excess > 0:
		summary.text = _I18n.t("service.time_overrun", {"used": total, "budget": "%.0f" % limit_minutes, "pen": penalty_s})
	else:
		summary.text = _I18n.t("service.time_remaining", {"used": total, "budget": "%.0f" % limit_minutes, "rem": remaining})
	if not save_error.is_empty():
		summary.text += "\n" + save_error
	summary.add_theme_color_override("font_color", _Tokens.get_color("status_danger") if excess > 0 or not save_error.is_empty() else _Tokens.get_color("status_success"))


func _unhandled_input(event: InputEvent) -> void:
	if not visible or is_queued_for_deletion():
		return
	if event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		back_requested.emit()
	elif event is InputEventJoypadButton and event.pressed and event.button_index == JOY_BUTTON_Y and not commit.disabled:
		get_viewport().set_input_as_handled()
		_commit()


func _commit() -> void:
	if commit.disabled:
		return
	_refresh()
	var washing := wash_box != null and wash_box.button_pressed and _minutes() <= limit_minutes
	var keys: Array[String] = []
	for row in rows:
		if (row.box as CheckBox).button_pressed:
			keys.append(str(row.key))
	var restore_on_save_failure := washing or keys.has("headlights")
	var previous_damage: Dictionary = vehicle.damage_snapshot() if restore_on_save_failure else {}
	var previous_tires: Dictionary = vehicle.tire_inventory.snapshot() if restore_on_save_failure else {}
	var previous_event_damage: Dictionary = manager.vehicle_damage_state
	var previous_event_tires: Dictionary = manager.tire_inventory_state
	var previous_penalties: Dictionary = manager.service_penalties_ms.duplicate() if restore_on_save_failure else {}
	var previous_windows: Dictionary = manager.windows_attended.duplicate() if restore_on_save_failure else {}
	commit.disabled = true
	vehicle.repair_service_components(keys)
	var inv: RallyTireInventory = vehicle.tire_inventory
	for tact in tire_actions:
		if (tact.box as CheckBox).button_pressed:
			var tire := inv.find_tire(int(tact.tire_id))
			if tire.is_empty():
				continue
			if str(tact.kind) == "inflate":
				inv.repair_puncture(tire)
			elif str(tact.kind) == "rim":
				inv.repair_rim(tire)
	vehicle.apply_tire_inventory()
	if washing:
		vehicle.service_clean_dirt()
	var penalty_s := _Calc.compute_overtime_penalty_seconds(float(_minutes()), limit_minutes, penalty_per_minute)
	var stage: String = manager.current_stage_id()
	manager.service_penalties_ms[stage] = int(manager.service_penalties_ms.get(stage, 0)) + penalty_s * 1000
	manager.windows_attended["repairs:" + window_key] = true
	vehicle.sync_tire_inventory()
	manager.vehicle_damage_state = vehicle.damage_snapshot()
	manager.tire_inventory_state = vehicle.tire_inventory.snapshot()
	var saved: bool = manager.save()
	if restore_on_save_failure and not saved:
		manager.vehicle_damage_state = previous_event_damage
		manager.tire_inventory_state = previous_event_tires
		manager.service_penalties_ms = previous_penalties
		manager.windows_attended = previous_windows
		vehicle.tire_inventory.restore(previous_tires)
		vehicle.apply_tire_inventory()
		vehicle.restore_damage(previous_damage)
		save_error = manager.error
		commit.disabled = false
		_refresh()
		return
	confirmed.emit()
	queue_free()
