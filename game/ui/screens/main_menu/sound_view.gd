extends VBoxContainer

const I18n := preload("res://scripts/ui/services/ui_localization_service.gd")
const Tokens := preload("res://scripts/ui/core/ui_token_registry.gd")
const Styles := preload("res://scripts/ui/core/ui_theme_builder.gd")
const Focus := preload("res://scripts/ui/core/ui_focus_navigator.gd")
@onready var mixer = get_node("/root/SoundSettings")
var preset := OptionButton.new()
var preview := Button.new()
var restore := Button.new()
var hint := Label.new()
var player := AudioStreamPlayer.new()
var timeout := Timer.new()
var labels := {}
var sliders := {}
var columns := [[], []]
var active := "master"
var side := 0
var confirming := false
var repeat_direction := 0
var repeat_delay := 0.0
var scroll := ScrollContainer.new()


func _ready() -> void:
	size_flags_vertical = SIZE_EXPAND_FILL
	add_theme_constant_override("separation", 6)
	var top := _row(self)
	_label(top, "mix", true)
	top.add_child(preset)
	preset.custom_minimum_size.x = 240
	Styles.apply_option_button(preset, 15, 10, 4)
	preset.item_selected.connect(_choose)
	add_child(scroll)
	scroll.follow_focus = true
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = SIZE_EXPAND_FILL
	var list := VBoxContainer.new()
	list.add_theme_constant_override("separation", 1)
	scroll.resized.connect(func():
		# Use the extra space at higher resolutions without clipping at 720p.
		var gap := clampi(floori((scroll.size.y - 14 * 24) / 13.0), 1, 18)
		list.add_theme_constant_override("separation", gap)
	)
	list.size_flags_horizontal = SIZE_EXPAND_FILL
	scroll.add_child(list)
	_label(_row(list), "general", true)
	for id in mixer.channels:
		if not mixer.channels[id].vehicle:
			_channel(list, id, false)
	var header := _row(list)
	_label(header, "vehicle", true)
	for id in ["bonnet", "chase"]:
		var title := _label(header, id, true)
		title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	for id in mixer.channels:
		if mixer.channels[id].vehicle:
			_channel(list, id, true)
	var bottom := _row(self)
	hint.size_flags_horizontal = SIZE_EXPAND_FILL
	hint.add_theme_font_override("font", Tokens.get_font("button"))
	hint.add_theme_font_size_override("font_size", 15)
	hint.add_theme_color_override("font_color", Tokens.get_color("text_muted"))
	bottom.add_child(hint)
	for button in [preview, restore]:
		Styles.apply_tone_button(button, "chrome", 15, 12, 5)
		bottom.add_child(button)
	preview.pressed.connect(_preview)
	restore.pressed.connect(_restore)
	restore.focus_exited.connect(_cancel)
	add_child(player)
	add_child(timeout)
	timeout.one_shot = true
	timeout.timeout.connect(player.stop)
	visibility_changed.connect(_cancel)
	refresh()


func _row(parent: Control) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 18)
	row.custom_minimum_size.y = 24
	parent.add_child(row)
	return row


func _label(parent: Control, id: String, heading := false) -> Label:
	var label := Label.new()
	label.add_theme_font_override("font", Tokens.get_font("button"))
	label.add_theme_font_size_override("font_size", 16)
	if heading:
		label.add_theme_color_override("font_color", Tokens.get_color("accent_rally"))
		label.uppercase = true
	if id in ["bonnet", "chase"]:
		label.size_flags_horizontal = SIZE_EXPAND_FILL
	else:
		label.custom_minimum_size.x = 180
	parent.add_child(label)
	labels[id] = label
	return label


func _channel(parent: Control, id: String, vehicle: bool) -> void:
	var row := _row(parent)
	_label(row, id)
	for i in (2 if vehicle else 1):
		var cell := _row(row)
		cell.size_flags_horizontal = SIZE_EXPAND_FILL
		cell.add_theme_constant_override("separation", 6)
		var slider := HSlider.new()
		slider.size_flags_horizontal = SIZE_EXPAND_FILL
		slider.step = 1
		slider.size_flags_vertical = SIZE_SHRINK_CENTER
		var track := Tokens.get_flat_stylebox(Tokens.get_color("border_subtle"), Color.TRANSPARENT, 0, 2, 0, 3)
		var fill := Tokens.get_flat_stylebox(Tokens.get_color("text_muted"), Color.TRANSPARENT, 0, 2, 0, 3)
		var selected := Tokens.get_flat_stylebox(Tokens.get_color("accent_rally"), Color.TRANSPARENT, 0, 2, 0, 3)
		slider.add_theme_stylebox_override("slider", track)
		slider.add_theme_stylebox_override("grabber_area", fill)
		slider.add_theme_stylebox_override("grabber_area_highlight", selected)
		slider.scrollable = false
		cell.add_child(slider)
		var number := Label.new()
		number.custom_minimum_size.x = 52
		number.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		number.add_theme_font_override("font", Tokens.get_font("button"))
		number.add_theme_font_size_override("font_size", 16)
		cell.add_child(number)
		var key: String = mixer.slot(id, i)
		sliders[key] = [slider, number]
		columns[i].append(slider)
		if not vehicle:
			columns[1].append(slider)
		slider.focus_entered.connect(_focus_channel.bind(id, i))
		slider.focus_entered.connect(func(): number.add_theme_color_override("font_color", Tokens.get_color("accent_rally")))
		slider.focus_exited.connect(func(): number.remove_theme_color_override("font_color"))
		slider.value_changed.connect(_change.bind(id, i, number))


func wire_focus(tab: Button, back: Button) -> void:
	for column in columns:
		Focus.wire_vertical_cycle([preset] + column + [preview])
	Focus.wire_horizontal_cycle([preview, restore])
	preset.focus_neighbor_top = preset.get_path_to(tab)
	preset.focus_neighbor_left = preset.get_path_to(tab)
	for button in [preview, restore]:
		button.focus_neighbor_bottom = button.get_path_to(back)
	restore.focus_neighbor_top = restore.get_path_to(columns[1].back())


func refresh() -> void:
	for id in labels:
		labels[id].text = I18n.t("sound." + id)
	preset.clear()
	for id in mixer.presets.keys() + ["custom"]:
		preset.add_item(I18n.t("sound." + id))
	preset.set_item_disabled(preset.item_count - 1, true)
	preview.text = "X   " + I18n.t("sound.preview")
	_cancel()
	_sync()


func _sync() -> void:
	preset.select((mixer.presets.keys() + ["custom"]).find(mixer.preset))
	for key in sliders:
		sliders[key][0].set_value_no_signal(mixer.levels[key])
		sliders[key][1].text = str(mixer.levels[key]) + "%"


func _choose(index: int) -> void:
	player.stop()
	if not mixer.select_preset(mixer.presets.keys()[index]):
		hint.text = I18n.t("sound.error")
	_sync()


func _focus_channel(id: String, i: int) -> void:
	active = id
	side = i
	confirming = false
	restore.text = "Y   " + I18n.t("sound.restore")
	hint.text = labels[id].text
	if mixer.channels[id].vehicle:
		hint.text += "   /   " + labels["bonnet" if i == 0 else "chase"].text + "     ·     A / Enter  ⇄"


func _change(value: float, id: String, i: int, number: Label) -> void:
	_focus_channel(id, i)
	number.text = str(int(value)) + "%"
	if not mixer.change(id, i, int(value)):
		hint.text = I18n.t("sound.error")
	preset.select(preset.item_count - 1)
	if player.playing:
		player.stop()


func _preview() -> void:
	player.stop()
	var sample: AudioStream = load(mixer.channels[active].sample)
	if not sample:
		return
	player.stream = sample
	# Audition either camera without changing the live camera's buses.
	player.bus = "Master"
	var gain := 1.0 if active == "master" else float(mixer.levels[mixer.slot(active, side)]) / 100.0
	player.volume_linear = 0.45 * gain
	player.play()
	timeout.start(2.0)


func _restore() -> void:
	if not confirming:
		restore.grab_focus()
		confirming = true
		restore.text = "Y   " + I18n.t("sound.confirm")
		return
	_cancel()
	_choose(mixer.presets.keys().find("original"))


func _cancel() -> void:
	player.stop()
	repeat_direction = 0
	confirming = false
	restore.text = "Y   " + I18n.t("sound.restore")
	hint.text = I18n.t("sound.hint")


func _process(delta: float) -> void:
	if repeat_direction == 0:
		return
	var focus := get_viewport().gui_get_focus_owner()
	var action := "ui_right" if repeat_direction > 0 else "ui_left"
	if not is_visible_in_tree() or not focus is HSlider or not Input.is_action_pressed(action):
		repeat_direction = 0
		return
	repeat_delay -= delta
	if repeat_delay <= 0:
		focus.value += repeat_direction
		repeat_delay = 0.045


func _input(event: InputEvent) -> void:
	if not is_visible_in_tree() or preset.get_popup().visible or not event.is_pressed() or event.is_echo():
		return
	var focus := get_viewport().gui_get_focus_owner()
	if focus is HSlider and event is InputEventJoypadButton and event.button_index in [JOY_BUTTON_DPAD_LEFT, JOY_BUTTON_DPAD_RIGHT]:
		repeat_direction = 1 if event.button_index == JOY_BUTTON_DPAD_RIGHT else -1
		repeat_delay = 0.35
		focus.value += repeat_direction
	elif event.is_action_pressed("ui_accept") and focus is HSlider:
		if mixer.channels[active].vehicle:
			sliders[mixer.slot(active, 1 - side)][0].grab_focus()
		else:
			_preview()
	elif event is InputEventJoypadButton and event.button_index == JOY_BUTTON_X:
		_preview()
	elif event is InputEventJoypadButton and event.button_index == JOY_BUTTON_Y:
		_restore()
	else:
		return
	get_viewport().set_input_as_handled()
