extends Control

const Tokens := preload("res://scripts/ui/core/ui_token_registry.gd")
const ThemeBuilder := preload("res://scripts/ui/core/ui_theme_builder.gd")
const I18n := preload("res://scripts/ui/services/ui_localization_service.gd")
const CarView := preload("res://scripts/rally/rally_tire_3d_view.gd")
const GRAVEL := "gravel_normal"
const ASPHALT := "asphalt_dry"
const PLANS := ["favor_gravel", "balanced", "favor_asphalt"]

var _screen: Control
var _buttons: Array[Button] = []
var _counts: Array[Label] = []
var _selected := -1
var _mounted := GRAVEL


func configure(screen: Control) -> void:
	_screen = screen
	size = screen.LOGICAL_SIZE
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var event_label := _label(I18n.t("events.cdi_rally").to_upper(), 830, 37, 402, "accent_rally")
	event_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	var panel := Panel.new()
	panel.position = Vector2(24, 112)
	panel.size = Vector2(810, 564)
	panel.add_theme_stylebox_override("panel", Tokens.get_flat_stylebox(
		Tokens.get_color("bg_surface"), Tokens.get_color("border_card"), 1, Tokens.get_radius("default")))
	add_child(panel)
	var route := preload("res://ui/screens/strategy/tire_day_summary.gd").new()
	route.position = Vector2(850, 112)
	route.size = Vector2(406, 564)
	add_child(route)
	route.configure(screen.manager)
	if route.first_surface == "asphalt":
		_mounted = ASPHALT
	if is_instance_valid(screen.vehicle):
		var car := CarView.create_vehicle_top_view(screen.vehicle, Vector2(330, 490), false)
		CarView.get_viewport(car).msaa_3d = Viewport.MSAA_4X
		for light in CarView.get_world(car).get_children():
			if light is DirectionalLight3D:
				light.light_energy *= 0.48
		car.position = Vector2(484, 134)
		add_child(car)
	_label(screen.vehicle_name, 474, 625, 350, "text_primary", true)
	for i in PLANS.size():
		var btn := _button(PLANS[i], Rect2(54, 144 + i * 68, 400, 56))
		btn.focus_entered.connect(_select.bind(i))
		btn.pressed.connect(_select.bind(i))
	_label(I18n.t("strategy.compound_gravel"), 220, 376, 110, "surface_gravel", true)
	_label(I18n.t("strategy.compound_asphalt"), 336, 376, 114, "surface_asphalt", true)
	var rows := ["mounted", "trunk", "service", "total"]
	for i in rows.size():
		var y := 430 + i * 50 + (12 if i == 3 else 0)
		_label(I18n.t("strategy." + rows[i]), 58, y, 156, "text_primary")
		_counts.append(_label("", 220, y, 110, "surface_gravel", true))
		_counts.append(_label("", 336, y, 114, "surface_asphalt", true))
	for label in [_counts[6], _counts[7]]:
		label.add_theme_font_size_override("font_size", 27)
	for y in [418, 580]:
		var line := ColorRect.new()
		line.position = Vector2(54, y)
		line.size = Vector2(400, 1)
		line.color = Tokens.get_color("border_card")
		add_child(line)
	var back := _button("back", Rect2(44, 706, 180, 60))
	back.pressed.connect(screen.back_requested.emit)
	var confirm := _button("confirm", Rect2(982, 706, 254, 60))
	confirm.pressed.connect(screen._on_confirm)
	UIFocusNavigator.wire_vertical_cycle(_buttons)
	UIFocusNavigator.wire_horizontal_cycle([back, confirm])
	var spares: Array = screen.initial_choice.get("spares_compounds", [GRAVEL, ASPHALT])
	_select(spares.count(ASPHALT))
	UIFocusNavigator.new().restore_focus("cdi_strategy", _buttons[_selected])


func _label(value: String, x: int, y: int, width: int, color: String, centered := false) -> Label:
	var label := Label.new()
	label.position = Vector2(x, y)
	label.size = Vector2(width, 36)
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	if centered:
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.text = value
	ThemeBuilder.apply_label(label, "primary", 21, false, true)
	label.add_theme_color_override("font_color", Tokens.get_color(color))
	add_child(label)
	return label


func _button(key: String, rect: Rect2) -> Button:
	var btn := Button.new()
	btn.position = rect.position
	btn.size = rect.size
	btn.text = I18n.t("strategy." + key)
	ThemeBuilder.apply_tone_button(btn, "gold" if key == "confirm" else "chrome", 19)
	add_child(btn)
	_buttons.append(btn)
	return btn


func _select(index: int) -> void:
	if _selected == index:
		return
	_selected = index
	for i in PLANS.size():
		var btn := _buttons[i]
		btn.text = ("▶  " if i == index else "") + I18n.t("strategy." + PLANS[i])
		ThemeBuilder.apply_tone_button(btn, "active_tab" if i == index else "chrome", 19)
	var other := ASPHALT if _mounted == GRAVEL else GRAVEL
	var mounted := [_mounted, _mounted, _mounted, _mounted]
	var spares := [[GRAVEL, GRAVEL], [GRAVEL, ASPHALT], [ASPHALT, ASPHALT]][index] as Array
	var stock := [other, other, other, other, GRAVEL, ASPHALT]
	_screen.mounted_compounds = mounted
	_screen.spare_compounds = spares
	_screen.service_extra_compounds = stock
	var rows := [mounted, spares, stock, mounted + spares + stock]
	for i in rows.size():
		_counts[i * 2].text = str(rows[i].count(GRAVEL))
		_counts[i * 2 + 1].text = str(rows[i].count(ASPHALT))


func handle_input(event: InputEvent) -> void:
	var focus := _buttons.find(get_viewport().gui_get_focus_owner())
	if focus < 0:
		focus = _selected
	var key: int = event.keycode if event is InputEventKey and event.pressed else KEY_NONE
	var joy: int = event.button_index if event is InputEventJoypadButton and event.pressed else -1
	if event.is_action_pressed("ui_cancel"):
		_screen.back_requested.emit()
	elif key == KEY_F5 or joy == JOY_BUTTON_Y:
		_screen._on_confirm()
	elif event.is_action_pressed("ui_accept") or key in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE] or joy == JOY_BUTTON_A:
		if focus == 3:
			_screen.back_requested.emit()
		else:
			_screen._on_confirm()
	elif event.is_action_pressed("ui_down") or key in [KEY_DOWN, KEY_S] or joy == JOY_BUTTON_DPAD_DOWN:
		_buttons[[1, 2, 4, _selected, _selected][focus]].grab_focus()
	elif event.is_action_pressed("ui_up") or key in [KEY_UP, KEY_W] or joy == JOY_BUTTON_DPAD_UP:
		_buttons[[4, 0, 1, _selected, _selected][focus]].grab_focus()
	elif key in [KEY_LEFT, KEY_A] or joy == JOY_BUTTON_DPAD_LEFT:
		_buttons[4 if focus == 3 else 3].grab_focus()
	elif key in [KEY_RIGHT, KEY_D] or joy == JOY_BUTTON_DPAD_RIGHT:
		_buttons[3 if focus == 4 else 4].grab_focus()
	else:
		return
	get_viewport().set_input_as_handled()
