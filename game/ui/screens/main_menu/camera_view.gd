extends VBoxContainer

const I18n := preload("res://scripts/ui/services/ui_localization_service.gd")
const Tokens := preload("res://scripts/ui/core/ui_token_registry.gd")
const Styles := preload("res://scripts/ui/core/ui_theme_builder.gd")
const Focus := preload("res://scripts/ui/core/ui_focus_navigator.gd")

const CAMERA_ORDER: Array[String] = ["chase", "chase_close", "bonnet"]

@onready var settings := get_node("/root/CameraSettings")

var scroll := ScrollContainer.new()
var hint := Label.new()
var section_labels := {}
var param_labels := {}
var restore_buttons := {}
var sliders := {}
var focus_chain: Array[Control] = []
var active_camera := "chase"
var active_param := ""
var confirming_camera := ""
var repeat_direction := 0
var repeat_delay := 0.0


func _ready() -> void:
	size_flags_vertical = SIZE_EXPAND_FILL
	add_theme_constant_override("separation", 6)

	add_child(scroll)
	scroll.follow_focus = true
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = SIZE_EXPAND_FILL

	var list := VBoxContainer.new()
	list.size_flags_horizontal = SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", 2)
	scroll.resized.connect(func():
		var rows := list.get_child_count()
		var gap := clampi(floori((scroll.size.y - rows * 26) / maxf(1, rows - 1)), 1, 14)
		list.add_theme_constant_override("separation", gap)
	)
	scroll.add_child(list)

	for cam_id in CAMERA_ORDER:
		if not settings.cameras.has(cam_id):
			continue
		_build_camera_section(list, cam_id)

	var bottom := HBoxContainer.new()
	bottom.custom_minimum_size.y = 24
	bottom.add_theme_constant_override("separation", 12)
	add_child(bottom)

	hint.size_flags_horizontal = SIZE_EXPAND_FILL
	hint.add_theme_font_override("font", Tokens.get_font("button"))
	hint.add_theme_font_size_override("font_size", 15)
	hint.add_theme_color_override("font_color", Tokens.get_color("text_muted"))
	bottom.add_child(hint)

	visibility_changed.connect(_cancel)
	refresh()


func _build_camera_section(parent: Control, cam_id: String) -> void:
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 12)
	header.custom_minimum_size.y = 28
	parent.add_child(header)

	var title := Label.new()
	title.size_flags_horizontal = SIZE_EXPAND_FILL
	title.size_flags_vertical = SIZE_SHRINK_CENTER
	title.add_theme_font_override("font", Tokens.get_font("button"))
	title.add_theme_font_size_override("font_size", 16)
	title.add_theme_color_override("font_color", Tokens.get_color("accent_rally"))
	title.uppercase = true
	header.add_child(title)
	section_labels[cam_id] = title

	var restore := Button.new()
	restore.focus_mode = Control.FOCUS_ALL
	Styles.apply_tone_button(restore, "chrome", 13, 10, 3)
	restore.pressed.connect(_restore_camera.bind(cam_id))
	restore.focus_entered.connect(_focus_restore.bind(cam_id))
	restore.focus_exited.connect(_cancel_if_camera.bind(cam_id))
	header.add_child(restore)
	restore_buttons[cam_id] = restore
	focus_chain.append(restore)

	var params: Dictionary = settings.cameras[cam_id].get("params", {})
	for param_id: String in params:
		_build_param_row(parent, cam_id, param_id, params[param_id])


func _build_param_row(parent: Control, cam_id: String, param_id: String, spec: Dictionary) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 16)
	row.custom_minimum_size.y = 24
	parent.add_child(row)

	var label := Label.new()
	label.custom_minimum_size.x = 220
	label.add_theme_font_override("font", Tokens.get_font("button"))
	label.add_theme_font_size_override("font_size", 15)
	row.add_child(label)
	var key := _key(cam_id, param_id)
	param_labels[key] = label

	var slider := HSlider.new()
	slider.size_flags_horizontal = SIZE_EXPAND_FILL
	slider.size_flags_vertical = SIZE_SHRINK_CENTER
	slider.min_value = float(spec.get("min", 0.0))
	slider.max_value = float(spec.get("max", 1.0))
	slider.step = float(spec.get("step", 0.1))
	slider.scrollable = false
	var track := Tokens.get_flat_stylebox(Tokens.get_color("border_subtle"), Color.TRANSPARENT, 0, 2, 0, 3)
	var fill := Tokens.get_flat_stylebox(Tokens.get_color("text_muted"), Color.TRANSPARENT, 0, 2, 0, 3)
	var selected := Tokens.get_flat_stylebox(Tokens.get_color("accent_rally"), Color.TRANSPARENT, 0, 2, 0, 3)
	slider.add_theme_stylebox_override("slider", track)
	slider.add_theme_stylebox_override("grabber_area", fill)
	slider.add_theme_stylebox_override("grabber_area_highlight", selected)
	row.add_child(slider)

	var number := Label.new()
	number.custom_minimum_size.x = 76
	number.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	number.add_theme_font_override("font", Tokens.get_font("button"))
	number.add_theme_font_size_override("font_size", 15)
	row.add_child(number)

	sliders[key] = [slider, number]
	focus_chain.append(slider)

	slider.focus_entered.connect(_focus_param.bind(cam_id, param_id))
	slider.focus_entered.connect(func(): number.add_theme_color_override("font_color", Tokens.get_color("accent_rally")))
	slider.focus_exited.connect(func(): number.remove_theme_color_override("font_color"))
	slider.value_changed.connect(_on_slider_changed.bind(cam_id, param_id, number))


func _key(cam_id: String, param_id: String) -> String:
	return cam_id + ":" + param_id


func first_focus() -> Control:
	for ctrl in focus_chain:
		if ctrl is HSlider:
			return ctrl
	return focus_chain[0] if not focus_chain.is_empty() else null


func wire_focus(tab: Button, back: Button) -> void:
	if focus_chain.is_empty():
		return
	Focus.wire_vertical_cycle(focus_chain)
	focus_chain[0].focus_neighbor_top = focus_chain[0].get_path_to(tab)
	focus_chain[focus_chain.size() - 1].focus_neighbor_bottom = focus_chain[focus_chain.size() - 1].get_path_to(back)
	for cam_id in restore_buttons:
		var btn: Button = restore_buttons[cam_id]
		btn.focus_neighbor_left = btn.get_path_to(tab)


func refresh() -> void:
	if not is_node_ready():
		return
	for cam_id in section_labels:
		section_labels[cam_id].text = I18n.t("camera." + cam_id)
	for key in param_labels:
		var param_id: String = str(key).get_slice(":", 1)
		param_labels[key].text = I18n.t("camera." + param_id)
	_cancel()
	_sync()


func _sync() -> void:
	for cam_id in CAMERA_ORDER:
		if not settings.cameras.has(cam_id):
			continue
		var params: Dictionary = settings.cameras[cam_id].get("params", {})
		for param_id: String in params:
			var key := _key(cam_id, param_id)
			if not sliders.has(key):
				continue
			var v: float = settings.get_value(cam_id, param_id)
			sliders[key][0].set_value_no_signal(v)
			sliders[key][1].text = settings.format_value(cam_id, param_id, v)


func _focus_param(cam_id: String, param_id: String) -> void:
	active_camera = cam_id
	active_param = param_id
	if confirming_camera != "":
		confirming_camera = ""
		_refresh_restore_labels()
	hint.text = I18n.t("camera." + cam_id) + "   /   " + I18n.t("camera." + param_id) + "     ·     Y  " + I18n.t("camera.restore_short")


func _focus_restore(cam_id: String) -> void:
	active_camera = cam_id
	active_param = ""
	if confirming_camera != cam_id:
		confirming_camera = ""
		_refresh_restore_labels()
	hint.text = I18n.t("camera.restore_hint").replace("{camera}", I18n.t("camera." + cam_id))


func _on_slider_changed(value: float, cam_id: String, param_id: String, number: Label) -> void:
	_focus_param(cam_id, param_id)
	if not settings.set_value(cam_id, param_id, value):
		hint.text = I18n.t("camera.error")
	_sync()
	number.text = settings.format_value(cam_id, param_id, settings.get_value(cam_id, param_id))


func _restore_camera(cam_id: String) -> void:
	if not restore_buttons.has(cam_id):
		return
	if confirming_camera != cam_id:
		confirming_camera = cam_id
		_refresh_restore_labels()
		restore_buttons[cam_id].grab_focus()
		hint.text = I18n.t("camera.confirm_hint").replace("{camera}", I18n.t("camera." + cam_id))
		return
	confirming_camera = ""
	_refresh_restore_labels()
	if not settings.reset_camera(cam_id):
		hint.text = I18n.t("camera.error")
	else:
		hint.text = I18n.t("camera.restored").replace("{camera}", I18n.t("camera." + cam_id))
	_sync()


func _refresh_restore_labels() -> void:
	for cam_id in restore_buttons:
		var btn: Button = restore_buttons[cam_id]
		if confirming_camera == cam_id:
			btn.text = "Y   " + I18n.t("camera.confirm")
		else:
			btn.text = I18n.t("camera.restore_short")


func _cancel_if_camera(cam_id: String) -> void:
	if confirming_camera == cam_id:
		confirming_camera = ""
		_refresh_restore_labels()


func _cancel() -> void:
	repeat_direction = 0
	confirming_camera = ""
	_refresh_restore_labels()
	hint.text = I18n.t("camera.hint")


func _process(delta: float) -> void:
	if repeat_direction == 0:
		return
	var focus := get_viewport().gui_get_focus_owner()
	var action := "ui_right" if repeat_direction > 0 else "ui_left"
	if not is_visible_in_tree() or not (focus is HSlider) or not Input.is_action_pressed(action):
		repeat_direction = 0
		return
	repeat_delay -= delta
	if repeat_delay <= 0.0:
		var slider := focus as HSlider
		slider.value = clampf(slider.value + float(repeat_direction) * slider.step, slider.min_value, slider.max_value)
		repeat_delay = 0.05


func _input(event: InputEvent) -> void:
	if not is_visible_in_tree() or not event.is_pressed() or event.is_echo():
		return
	var focus := get_viewport().gui_get_focus_owner()
	if focus is HSlider and event is InputEventJoypadButton and event.button_index in [JOY_BUTTON_DPAD_LEFT, JOY_BUTTON_DPAD_RIGHT]:
		var slider := focus as HSlider
		repeat_direction = 1 if event.button_index == JOY_BUTTON_DPAD_RIGHT else -1
		repeat_delay = 0.35
		slider.value = clampf(slider.value + float(repeat_direction) * slider.step, slider.min_value, slider.max_value)
		get_viewport().set_input_as_handled()
	elif event is InputEventJoypadButton and event.button_index == JOY_BUTTON_Y:
		_restore_camera(active_camera)
		get_viewport().set_input_as_handled()
