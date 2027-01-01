extends VBoxContainer

const I18n := preload("res://scripts/ui/services/ui_localization_service.gd")
const Styles := preload("res://scripts/ui/core/ui_theme_builder.gd")
const Tokens := preload("res://scripts/ui/core/ui_token_registry.gd")
const Focus := preload("res://scripts/ui/core/ui_focus_navigator.gd")
const BUTTONS := ["A_Color", "B_Color", "X_Color", "Y_Color", "Share", "", "", "Left_Stick_Click", "Right_Stick_Click", "LB", "RB", "Dpad_Up", "Dpad_Down", "Dpad_Left", "Dpad_Right"]
const AXES := [["L_Left","L_Right"], ["L_UP","L_Down"], ["R_Left","R_Right"], ["R_UP","R_Down"], ["","LT"], ["","RT"]]

@onready var bindings = get_node("/root/InputBindings")
var keys: Array[Button] = []
var pads: Array[Button] = []
var labels := {}
var headings := {}
var transmission := Button.new()
var transmission_label: Label
var reset := Button.new()
var notice: Label
var scroll: ScrollContainer
var pending := ""
var keyboard := false
var confirming := false
var swap_event: InputEvent
var swap_target := ""
var swap_source := ""


func _ready() -> void:
	size_flags_vertical = SIZE_EXPAND_FILL
	add_theme_constant_override("separation", 8)
	var mode := _row(self)
	transmission_label = _label(mode)
	mode.add_child(transmission)
	transmission.custom_minimum_size.x = 392
	Styles.apply_tone_button(transmission, "chrome", 15)
	transmission.pressed.connect(func(): _select_mode(not bindings.automatic_transmission))
	transmission.gui_input.connect(_mode_input)
	transmission.focus_entered.connect(_mode_hint)
	transmission.focus_exited.connect(func(): notice.text = I18n.t("controls.hint"))
	var header := _row(self)
	for id in ["action", "keyboard", "gamepad"]:
		var label := _label(header)
		if id != "action":
			label.size_flags_horizontal = SIZE_SHRINK_CENTER
			label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			label.custom_minimum_size.x = 190
		label.add_theme_color_override("font_color", Tokens.get_color("accent_rally"))
		headings[id] = label
	var space := MarginContainer.new()
	space.size_flags_vertical = SIZE_EXPAND_FILL
	add_child(space)
	scroll = ScrollContainer.new()
	scroll.size_flags_vertical = SIZE_SHRINK_BEGIN
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = true
	space.add_child(scroll)
	space.resized.connect(func():
		# Fit complete 42 px rows plus their 4 px gutters.
		scroll.custom_minimum_size.y = maxf(42, floorf((space.size.y + 4) / 46) * 46 - 4)
	)
	scroll.get_v_scroll_bar().value_changed.connect(_range_changed)
	scroll.resized.connect(_range_changed.bind(0.0))
	var list := VBoxContainer.new()
	list.add_theme_constant_override("separation", 4)
	list.size_flags_horizontal = SIZE_EXPAND_FILL
	scroll.add_child(list)
	for action in bindings.input_profile.action_definitions:
		var row := _row(list)
		labels[action] = _label(row)
		keys.append(_cell(row, action, true))
		pads.append(_cell(row, action, false))
		Focus.wire_horizontal_cycle([keys.back(), pads.back()])
	var bottom := _row(self)
	notice = _label(bottom)
	notice.add_theme_color_override("font_color", Tokens.get_color("text_gold_soft"))
	bottom.add_child(reset)
	Styles.apply_tone_button(reset, "chrome", 15)
	reset.pressed.connect(_restore)
	reset.focus_exited.connect(_cancel_confirmation)
	bindings.pad_family_changed.connect(_refresh_pad_icons)
	visibility_changed.connect(_cancel)
	visibility_changed.connect(func(): scroll.set_deferred("scroll_vertical", 0))
	refresh()


func _range_changed(_value: float) -> void:
	var first := int(scroll.scroll_vertical / 46.0) + 1
	var last := mini(labels.size(), first + maxi(1, int((scroll.size.y + 4) / 46.0)) - 1)
	headings.action.text = "%s    %02d–%02d / %02d" % [I18n.t("controls.action"), first, last, labels.size()]


func _row(parent: Control) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	parent.add_child(row)
	return row


func _label(parent: Control) -> Label:
	var label := Label.new()
	label.size_flags_horizontal = SIZE_EXPAND_FILL
	label.add_theme_font_override("font", Tokens.get_font("button"))
	label.add_theme_font_size_override("font_size", 17)
	parent.add_child(label)
	return label


func _cell(row: Control, action: String, key: bool) -> Button:
	var cell := Button.new()
	Styles.apply_tone_button(cell, "chrome", 16, 6, 1)
	cell.custom_minimum_size = Vector2(190, 42)
	cell.expand_icon = true
	if not key:
		var badge := Control.new()
		badge.name = "PadIcon"
		badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
		cell.add_child(badge)
		badge.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		badge.draw.connect(_draw_pad_icon.bind(badge))
	cell.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var label: Label = labels[action]
	cell.focus_entered.connect(func(): label.add_theme_color_override("font_color", Tokens.get_color("accent_rally")))
	cell.focus_exited.connect(func(): label.remove_theme_color_override("font_color"))
	cell.pressed.connect(_listen.bind(action, key))
	row.add_child(cell)
	return cell


func wire_focus(tab: Button, back: Button) -> void:
	transmission.focus_neighbor_top = transmission.get_path_to(tab)
	transmission.focus_neighbor_bottom = transmission.get_path_to(keys[0])
	for column in [keys, pads]:
		Focus.wire_vertical_cycle(column + [reset])
		column[0].focus_neighbor_top = column[0].get_path_to(transmission)
	for key in keys:
		key.focus_neighbor_left = key.get_path_to(tab)
	reset.focus_neighbor_left = reset.get_path_to(tab)
	reset.focus_neighbor_bottom = reset.get_path_to(back)


func _mode_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		transmission.accept_event()
		if event.pressed:
			_select_mode(event.position.x >= transmission.size.x * 0.5)
	elif event.is_action_pressed("ui_left") or event.is_action_pressed("ui_right"):
		transmission.accept_event()
		_select_mode(event.is_action_pressed("ui_right"))


func _mode_hint() -> void:
	notice.text = I18n.t("controls.auto_hint" if bindings.automatic_transmission else "controls.hint")


func _select_mode(enabled: bool) -> void:
	if confirming or swap_event != null or not pending.is_empty():
		return
	var result: String = bindings.set_automatic_transmission(enabled)
	refresh()
	if result.is_empty():
		_mode_hint()
	else:
		notice.text = I18n.t("controls.error")


func refresh() -> void:
	transmission_label.text = I18n.t("controls.transmission")
	var manual := I18n.t("controls.manual")
	var automatic := I18n.t("controls.automatic")
	transmission.text = ("%s      |      [ %s ]" if bindings.automatic_transmission else "[ %s ]      |      %s") % [manual, automatic]
	for id in headings:
		headings[id].text = I18n.t("controls." + id)
	var index := 0
	for action in labels:
		labels[action].text = I18n.t("controls.labels." + action, {}, action)
		if action in bindings.reserved_actions:
			labels[action].text += "  ·  " + I18n.t("controls.reserved")
		_show_binding(keys[index], bindings.binding(action, true))
		_show_binding(pads[index], bindings.binding(action, false))
		index += 1
	_cancel()
	_range_changed(0)


const PAD_LABELS := {
	"ps": ["Cross", "Circle", "Square", "Triangle", "Share", "PS", "Options", "L3", "R3", "L1", "R1"],
	"switch": ["B", "A", "Y", "X", "−", "Home", "+", "LS", "RS", "L", "R"],
	"generic": ["1", "2", "3", "4", "Back", "Home", "Start", "LS", "RS", "L1", "R1"],
}
const PAD_TRIGGERS := {"ps": ["L2", "R2"], "switch": ["ZL", "ZR"], "generic": ["L2", "R2"]}


func _refresh_pad_icons(_family: String) -> void:
	var index := 0
	for action in labels:
		_show_binding(pads[index], bindings.binding(action, false))
		index += 1


func _draw_pad_icon(cell: Control) -> void:
	var label: String = cell.get_meta("pad_label", "")
	if label.is_empty():
		return
	var center := cell.size * 0.5
	var color := Color("f2f5fa")
	var shape := PAD_LABELS.ps.find(label)
	if shape >= 0 and shape < 4:
		color = [Color("8fbfff"), Color("ff8588"), Color("ff9adb"), Color("72ebc9")][shape]
		cell.draw_circle(center, 14, Color("202733"))
		cell.draw_circle(center, 14, Color("697382"), false, 1.0, true)
		if shape == 0:
			for sign_x in [-1, 1]:
				var v := Vector2(sign_x * 6, 6)
				cell.draw_line(center - v, center + v, color, 2.5, true)
		elif shape == 1:
			cell.draw_circle(center, 7, color, false, 2.4, true)
		elif shape == 2:
			cell.draw_rect(Rect2(center - Vector2(6, 6), Vector2(12, 12)), color, false, 2.3)
		else:
			cell.draw_polyline(PackedVector2Array([center + Vector2(0,-8), center + Vector2(8,6), center + Vector2(-8,6), center + Vector2(0,-8)]), color, 2.3, true)
		return
	var font := ThemeDB.fallback_font
	var w := maxf(28, font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, 16).x + 14)
	var half := (w - 28) * 0.5
	var fill := Color("dbe3ee")
	cell.draw_line(center - Vector2(half, 0), center + Vector2(half, 0), fill, 28)
	for side in [-1, 1]:
		cell.draw_circle(center + Vector2(half * side, 0), 14, fill, true, -1, true)
	cell.draw_string(font, center + Vector2(-w / 2, 6), label, HORIZONTAL_ALIGNMENT_CENTER, w, 16, Color("151b24"))


func _show_binding(cell: Button, event: InputEvent) -> void:
	var stem := ""
	var family: String = bindings.pad_family
	var badge := ""
	var caption := "—"
	if event is InputEventKey:
		caption = OS.get_keycode_string(event.physical_keycode)
		stem = "T_%s_Key_Dark" % {"Escape": "Esc", "Delete": "Del", "Insert": "Ins", "Backspace": "BackSpace"}.get(caption, caption)
	elif event is InputEventJoypadButton:
		caption = "Start" if event.button_index == JOY_BUTTON_START else event.as_text().get_slice(" (", 0)
		if PAD_LABELS.has(family) and event.button_index < PAD_LABELS[family].size():
			badge = PAD_LABELS[family][event.button_index]
		elif event.button_index < BUTTONS.size():
			stem = "T_X_" + BUTTONS[event.button_index]
	elif event is InputEventJoypadMotion:
		caption = "%d%s" % [event.axis, "+" if event.axis_value > 0 else "-"]
		if PAD_TRIGGERS.has(family) and event.axis in [JOY_AXIS_TRIGGER_LEFT, JOY_AXIS_TRIGGER_RIGHT]:
			badge = PAD_TRIGGERS[family][event.axis - JOY_AXIS_TRIGGER_LEFT]
		elif event.axis < AXES.size():
			stem = "T_X_" + AXES[event.axis][int(event.axis_value > 0)]
	var path := "res://assets/input_prompts/%s.png" % stem
	cell.icon = load(path) if ResourceLoader.exists(path) else null
	cell.text = "" if cell.icon else caption
	var icon_layer := cell.get_node_or_null("PadIcon")
	if icon_layer != null:
		icon_layer.set_meta("pad_label", badge)
		icon_layer.queue_redraw()
	if not badge.is_empty():
		caption = badge
		cell.text = ""
	cell.queue_redraw()
	cell.tooltip_text = caption
	cell.accessibility_name = caption


func _listen(action: String, key: bool) -> void:
	pending = action
	keyboard = key
	notice.text = I18n.t("controls.key" if key else "controls.pad", {"action": labels[action].text})


func _input(event: InputEvent) -> void:
	if pending.is_empty() or not is_visible_in_tree():
		return
	if event is InputEventMouseButton and event.pressed:
		_cancel()
		get_viewport().set_input_as_handled()
		return
	if not (event is InputEventKey or event is InputEventJoypadButton or event is InputEventJoypadMotion):
		return
	get_viewport().set_input_as_handled()
	if (event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE) or (keyboard and event.is_action_pressed("ui_cancel")):
		_cancel()
		return
	if keyboard != (event is InputEventKey):
		return
	if event is InputEventJoypadMotion:
		if absf(event.axis_value) < 0.65:
			return
	elif not event.is_pressed() or event.is_echo():
		return
	var result: String = bindings.rebind(pending, event)
	if labels.has(result):
		swap_source = pending
		pending = ""
		swap_target = result
		swap_event = event.duplicate()
		notice.text = I18n.t("controls.conflict", {"action": labels[result].text})
		reset.text = I18n.t("controls.move" if bindings.binding(swap_source, keyboard) == null else "controls.swap")
		reset.grab_focus()
	else:
		_result(result)


func _result(result: String) -> void:
	refresh()
	if result.is_empty():
		notice.text = I18n.t("controls.saved")
	else:
		notice.text = I18n.t("controls.error")


func _restore() -> void:
	if swap_event != null:
		var index := labels.keys().find(swap_source)
		_result(bindings.rebind(swap_source, swap_event, swap_target))
		(keys[index] if keyboard else pads[index]).grab_focus()
	elif confirming:
		_result(bindings.restore_defaults())
	else:
		confirming = true
		reset.text = I18n.t("controls.confirm")


func _cancel_confirmation() -> void:
	confirming = false
	if swap_event != null:
		swap_event = null
		notice.text = I18n.t("controls.hint")
	reset.text = I18n.t("controls.reset")


func _cancel() -> void:
	pending = ""
	_cancel_confirmation()
	notice.text = I18n.t("controls.hint")
