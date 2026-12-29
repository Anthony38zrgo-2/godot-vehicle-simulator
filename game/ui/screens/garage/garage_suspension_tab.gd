extends Control

const _Tokens := preload("res://scripts/ui/core/ui_token_registry.gd")
const _Theme := preload("res://scripts/ui/core/ui_theme_builder.gd")
const _I18n := preload("res://scripts/ui/services/ui_localization_service.gd")
signal value_changed(path: String, new_value: float)
signal field_selected(path: String)

signal reset_requested

var _reset: Button
var _tuning := {}
var _help: Label


func _ready() -> void:
	size = Vector2(1280.0, 800.0)
	mouse_filter = Control.MOUSE_FILTER_IGNORE

	var r := _Tokens.get_radius("default")
	var c_card := _Tokens.get_color("bg_card")
	var c_well := _Tokens.get_color("bg_well")
	var c_subtle := _Tokens.get_color("border_subtle")

	var panel := preload("res://ui/screens/garage/garage_chassis_tab.gd")._make_group(Rect2(36, 156, 1208, 518), _I18n.t("garage.section_susp"), c_card, c_subtle, r)
	add_child(panel)
	var body: VBoxContainer = panel.get_meta("body")
	var columns := HBoxContainer.new()
	columns.add_theme_constant_override("separation", 40)
	columns.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(columns)
	for axle in ["rear", "front"]:
		var column := VBoxContainer.new()
		column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		columns.add_child(column)
		var title := Label.new()
		title.text = _I18n.t("garage.tuning." + axle).to_upper()
		_Theme.apply_label(title, "accent", 17, false, true)
		column.add_child(title)
		for part in ["height", "spring", "bump", "rebound", "arb"]:
			_tuning_row(column, axle, part)
	_help = Label.new()
	_Theme.apply_label(_help, "muted", 14, false, false)
	body.add_child(_help)
	var actions := HBoxContainer.new()
	body.add_child(actions)
	_reset = Button.new()
	_reset.text = _I18n.t("garage.tuning.reset").to_upper()
	_reset.focus_mode = Control.FOCUS_NONE
	_reset.custom_minimum_size = Vector2(290, 40)
	_reset.pressed.connect(func(): reset_requested.emit())
	actions.alignment = BoxContainer.ALIGNMENT_END
	actions.add_child(_reset)


func _tuning_row(column: VBoxContainer, axle: String, part: String) -> void:
	var path := "garage." + axle + "_" + part
	var row := HBoxContainer.new()
	row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(row)
	var label := Label.new()
	var scale := "low" if part == "height" else ("firm" if part in ["bump", "rebound"] else "soft")
	label.text = _I18n.t("garage.tuning." + part) + "\n" + _I18n.t("garage.tuning." + scale)
	label.custom_minimum_size.x = 158
	_Theme.apply_label(label, "primary", 14, false, false)
	row.add_child(label)
	var slider := HSlider.new()
	slider.min_value = -2
	slider.max_value = 2
	slider.step = 1
	slider.tick_count = 5
	slider.focus_mode = Control.FOCUS_NONE
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	slider.value_changed.connect(func(v: float):
		field_selected.emit(path)
		value_changed.emit(path, 3.0 + v if part == "height" else 3.0 - v)
	)
	row.add_child(slider)
	var number := Label.new()
	number.custom_minimum_size.x = 44
	number.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_Theme.apply_label(number, "accent", 18, false, true)
	row.add_child(number)
	_tuning[path] = [slider, label, number]


func sync_values(values: Dictionary, selected: String) -> void:
	_Theme.apply_tone_button(_reset, "gold" if selected == "reset" else "chrome", 14, 12, 6)
	_help.text = ""
	for path: String in _tuning:
		var controls: Array = _tuning[path]
		var level := RallySetupCatalog.suspension_level(values, path)
		var offset := int(level - 3 if path.ends_with("_height") else 3 - level)
		controls[0].set_value_no_signal(offset)
		controls[1].add_theme_color_override("font_color", _Tokens.get_color("accent_rally" if selected == path else "text_primary"))
		controls[2].text = "%+d" % offset if offset else "0"
		if selected == path:
			_help.text = _I18n.t("garage.tuning." + path.get_slice("_", 1) + "_help")
