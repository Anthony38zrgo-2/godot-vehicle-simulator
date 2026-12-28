class_name MainMenuView
extends VBoxContainer
## Shared title, actions, and focus for the standard and CDI main menus.

const _Tokens := preload("res://scripts/ui/core/ui_token_registry.gd")
const _Focus := preload("res://scripts/ui/core/ui_focus_navigator.gd")
const _I18n := preload("res://scripts/ui/services/ui_localization_service.gd")
const _CDI_REFERENCE_FRAME := Rect2(1700, 140, 1040, 900)

signal mode_selected(mode_id: String)
signal options_requested
signal credits_requested
signal exit_requested

var title_label: Label
var btn_race: Button
var btn_options: Button
var btn_credits: Button
var btn_exit: Button
var btn_championship: Button
var buttons_box: BoxContainer
var video_player: VideoStreamPlayer
var cdi_room: TextureRect
var _bar_wrapper: Control
var _bar_margin: MarginContainer


func _ready() -> void:
	_ensure_nodes()
	_I18n.subscribe(_on_locale_changed)
	refresh_translations()


func _exit_tree() -> void:
	_I18n.unsubscribe(_on_locale_changed)


func _ensure_nodes() -> void:
	if buttons_box != null:
		return
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	alignment = BoxContainer.ALIGNMENT_BEGIN
	add_theme_constant_override("separation", 10)

	video_player = get_node_or_null("%MenuVideo") as VideoStreamPlayer
	title_label = get_node_or_null("%TitleLabel") as Label
	if title_label == null:
		title_label = Label.new()
		title_label.name = "TitleLabel"
		add_child(title_label)
	title_label.text = "Rally Inca"
	title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title_label.add_theme_font_override("font", _Tokens.get_font("logo_inline"))
	title_label.add_theme_font_size_override("font_size", 64 if video_player != null else 76)
	title_label.add_theme_color_override("font_color", Color.WHITE)
	title_label.add_theme_color_override("font_outline_color", Color(0.12, 0.07, 0.01, 0.92))
	title_label.add_theme_constant_override("outline_size", 5)
	title_label.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.90))
	title_label.add_theme_constant_override("shadow_offset_x", 0)
	title_label.add_theme_constant_override("shadow_offset_y", 4)
	title_label.add_theme_constant_override("shadow_outline_size", 7)
	_apply_gold_gradient_material(title_label)

	if video_player != null:
		cdi_room = get_node("%CDIRoom") as TextureRect
		var room_material := cdi_room.material as ShaderMaterial
		room_material.set_shader_parameter("video_frame", video_player.get_video_texture())
		buttons_box = get_node("%CDIActions") as VBoxContainer
		_build_actions()
		return

	var line := get_node_or_null("AccentLine") as ColorRect
	if line == null:
		line = ColorRect.new()
		line.name = "AccentLine"
		add_child(line)
	line.custom_minimum_size = Vector2(0, 1)
	line.color = Color(_Tokens.get_color("accent_rally"), 0.45)
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var spacer_top := get_node_or_null("SpacerTop") as Control
	if spacer_top == null:
		spacer_top = Control.new()
		spacer_top.name = "SpacerTop"
		spacer_top.size_flags_vertical = Control.SIZE_EXPAND_FILL
		add_child(spacer_top)

	_bar_wrapper = get_node_or_null("BarWrapper") as Control
	if _bar_wrapper == null:
		_bar_wrapper = Control.new()
		_bar_wrapper.name = "BarWrapper"
		_bar_wrapper.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		_bar_wrapper.custom_minimum_size = Vector2(0, 68)
		add_child(_bar_wrapper)

	var bar_backdrop := _bar_wrapper.get_node_or_null("BarBackdrop") as TextureRect
	if bar_backdrop == null:
		bar_backdrop = TextureRect.new()
		bar_backdrop.name = "BarBackdrop"
		bar_backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		bar_backdrop.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		bar_backdrop.stretch_mode = TextureRect.STRETCH_SCALE
		bar_backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_bar_wrapper.add_child(bar_backdrop)
	var grad := Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 0.16, 0.84, 1.0])
	grad.colors = PackedColorArray([
		Color(0.02, 0.03, 0.05, 0.0),
		Color(0.02, 0.03, 0.05, 0.78),
		Color(0.02, 0.03, 0.05, 0.78),
		Color(0.02, 0.03, 0.05, 0.0),
	])
	var grad_tex := GradientTexture2D.new()
	grad_tex.gradient = grad
	grad_tex.width = 256
	grad_tex.height = 1
	bar_backdrop.texture = grad_tex

	_bar_margin = _bar_wrapper.get_node_or_null("BarMargin") as MarginContainer
	if _bar_margin == null:
		_bar_margin = MarginContainer.new()
		_bar_margin.name = "BarMargin"
		_bar_margin.add_theme_constant_override("margin_left", 48)
		_bar_margin.add_theme_constant_override("margin_right", 48)
		_bar_margin.add_theme_constant_override("margin_top", 8)
		_bar_margin.add_theme_constant_override("margin_bottom", 8)
		_bar_wrapper.add_child(_bar_margin)

	buttons_box = _bar_margin.get_node_or_null("ButtonsBox") as HBoxContainer
	if buttons_box == null:
		buttons_box = HBoxContainer.new()
		buttons_box.name = "ButtonsBox"
		buttons_box.alignment = BoxContainer.ALIGNMENT_CENTER
		buttons_box.add_theme_constant_override("separation", 8)
		_bar_margin.add_child(buttons_box)

	_build_actions()

	_bar_margin.resized.connect(func() -> void: _bar_wrapper.custom_minimum_size = _bar_margin.size)
	_bar_wrapper.custom_minimum_size = _bar_margin.get_combined_minimum_size()

	var spacer_bot := get_node_or_null("SpacerBottom") as Control
	if spacer_bot == null:
		spacer_bot = Control.new()
		spacer_bot.name = "SpacerBottom"
		spacer_bot.custom_minimum_size = Vector2(0, 12)
		add_child(spacer_bot)


func mount_cdi_room(overlay: Control) -> void:
	var backdrop_parent := overlay.get_parent()
	cdi_room.reparent(backdrop_parent, false)
	backdrop_parent.move_child(cdi_room, overlay.get_index())
	cdi_room.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	cdi_room.stretch_mode = TextureRect.STRETCH_SCALE

	var reference := get_node("%RoomFraming") as Control
	var room_material := cdi_room.material as ShaderMaterial
	var update_framing := func() -> void:
		var panel := reference.get_global_rect()
		if panel.size.x <= 0.0 or panel.size.y <= 0.0:
			return
		# Fit the old camera frame inside the original right column.
		var fit := minf(panel.size.x / _CDI_REFERENCE_FRAME.size.x,
			panel.size.y / _CDI_REFERENCE_FRAME.size.y)
		var origin := panel.get_center() - _CDI_REFERENCE_FRAME.get_center() * fit
		var projected_size := cdi_room.texture.get_size() * fit
		var uv_offset := (cdi_room.global_position - origin) / projected_size
		var uv_scale := cdi_room.size / projected_size
		room_material.set_shader_parameter("room_uv_rect",
			Vector4(uv_offset.x, uv_offset.y, uv_scale.x, uv_scale.y))
	reference.item_rect_changed.connect(update_framing)
	cdi_room.resized.connect(update_framing)
	update_framing.call_deferred()
	visibility_changed.connect(func() -> void: cdi_room.visible = is_visible_in_tree())
	cdi_room.visible = is_visible_in_tree()


func _build_actions() -> void:
	btn_race = _make_action_btn(_I18n.t("main_menu.race"), func() -> void: mode_selected.emit("championship"))
	btn_championship = btn_race
	buttons_box.add_child(btn_race)
	if video_player == null:
		buttons_box.add_child(_make_sep())
	btn_options = _make_action_btn(_I18n.t("main_menu.options"), func() -> void: options_requested.emit())
	btn_options.disabled = false
	btn_options.focus_mode = Control.FOCUS_ALL
	btn_options.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	buttons_box.add_child(btn_options)
	if video_player == null:
		buttons_box.add_child(_make_sep())
	btn_credits = _make_action_btn(_I18n.t("main_menu.credits"), func() -> void: credits_requested.emit())
	buttons_box.add_child(btn_credits)
	if video_player == null:
		buttons_box.add_child(_make_sep())
	btn_exit = _make_action_btn(_I18n.t("main_menu.exit"), func() -> void: exit_requested.emit())
	buttons_box.add_child(btn_exit)


func _on_locale_changed(_locale_id: String) -> void:
	refresh_translations()


func refresh_translations() -> void:
	if title_label != null:
		title_label.text = _I18n.t("main_menu.title")
	if btn_race != null:
		btn_race.text = _I18n.t("main_menu.race")
	if btn_options != null:
		btn_options.text = _I18n.t("main_menu.options")
	if btn_credits != null:
		btn_credits.text = _I18n.t("main_menu.credits")
	if btn_exit != null:
		btn_exit.text = _I18n.t("main_menu.exit")


func wire_focus() -> void:
	_ensure_nodes()
	if video_player != null:
		_Focus.wire_vertical_cycle([btn_race, btn_options, btn_credits, btn_exit])
	else:
		_Focus.wire_horizontal_cycle([btn_race, btn_options, btn_credits, btn_exit])


func get_default_focus_control() -> Control:
	return btn_race


func _make_sep() -> ColorRect:
	var sep := ColorRect.new()
	sep.custom_minimum_size = Vector2(2, 28)
	sep.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	sep.color = Color(_Tokens.get_color("accent_rally"), 0.72)
	sep.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return sep


func _make_action_btn(label_text: String, cb: Callable) -> Button:
	var btn := Button.new()
	btn.text = label_text
	btn.custom_minimum_size = Vector2(0, 56)
	btn.alignment = HORIZONTAL_ALIGNMENT_CENTER
	apply_minimal_text_style(btn, 28, 34, 10, false)
	if video_player != null:
		btn.add_theme_color_override("font_focus_color", _Tokens.get_color("accent_rally"))
	btn.pressed.connect(cb)
	return btn


static func apply_minimal_text_style(btn: Button, font_size: int, pad_h: int, pad_v: int, is_selected: bool) -> void:
	var empty := StyleBoxEmpty.new()
	empty.content_margin_left = pad_h
	empty.content_margin_right = pad_h
	empty.content_margin_top = pad_v
	empty.content_margin_bottom = pad_v
	for state_name in ["normal", "hover", "pressed", "focus", "disabled"]:
		btn.add_theme_stylebox_override(state_name, empty)
	btn.add_theme_font_override("font", _Tokens.get_font("menu_option"))
	btn.add_theme_font_size_override("font_size", font_size)
	var accent := _Tokens.get_color("accent_rally")
	var base_color := accent if is_selected else _Tokens.get_color("text_primary")
	btn.add_theme_color_override("font_color", base_color)
	btn.add_theme_color_override("font_focus_color", base_color)
	btn.add_theme_color_override("font_hover_color", accent)
	btn.add_theme_color_override("font_hover_pressed_color", accent)
	btn.add_theme_color_override("font_pressed_color", _Tokens.get_color("accent_rally_dark"))
	btn.add_theme_color_override("font_disabled_color", accent if is_selected else Color(0.70, 0.74, 0.80, 0.80))
	btn.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.88))
	btn.add_theme_constant_override("outline_size", 3)
	btn.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.96))
	btn.add_theme_constant_override("shadow_offset_x", 0)
	btn.add_theme_constant_override("shadow_offset_y", 3)
	btn.add_theme_constant_override("shadow_outline_size", 9)
	btn.mouse_default_cursor_shape = Control.CURSOR_ARROW if is_selected else Control.CURSOR_POINTING_HAND


static func _apply_gold_gradient_material(lbl: Label) -> void:
	var shader := Shader.new()
	shader.code = """shader_type canvas_item;
uniform float label_height = 84.0;
varying float v_y;
void vertex() {
	v_y = VERTEX.y;
}
void fragment() {
	vec4 base = COLOR;
	float t = clamp(v_y / max(label_height, 1.0), 0.0, 1.0);
	vec3 gold_top = vec3(1.00, 0.94, 0.66);
	vec3 gold_mid = vec3(0.95, 0.72, 0.18);
	vec3 gold_bot = vec3(0.68, 0.42, 0.07);
	vec3 gold = mix(gold_top, gold_mid, smoothstep(0.08, 0.52, t));
	gold = mix(gold, gold_bot, smoothstep(0.52, 0.92, t));
	COLOR = vec4(base.rgb * gold, base.a);
}
"""
	var mat := ShaderMaterial.new()
	mat.shader = shader
	mat.set_shader_parameter("label_height", maxf(lbl.size.y, 84.0))
	lbl.material = mat
	lbl.resized.connect(func() -> void:
		if lbl.size.y > 1.0:
			mat.set_shader_parameter("label_height", lbl.size.y)
	)
