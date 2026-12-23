extends Control

signal retire_requested
signal retry_requested
signal next_requested
signal workshop_requested
signal new_rally_requested

# Tipografía exclusiva del HUD en pista (preservada sin cambios)
const HUD_FONT: Font = preload("res://fonts/montserrat/Montserrat-Regular.ttf")
const HUD_BOLD: Font = preload("res://fonts/montserrat/Montserrat-Bold.ttf")

const _Checkers := preload("res://ui/atoms/ui_checkered_backdrop.gd")
const _Tokens := preload("res://scripts/ui/core/ui_token_registry.gd")
const _Theme := preload("res://scripts/ui/core/ui_theme_builder.gd")
const _Focus := preload("res://scripts/ui/core/ui_focus_navigator.gd")
const _I18n := preload("res://scripts/ui/services/ui_localization_service.gd")
const _MainMenuView := preload("res://ui/screens/main_menu/main_menu_view.gd")
const _StageResultsViewScene := preload("res://ui/screens/competition/stage_results_view.tscn")
const _FinalPodiumViewScene := preload("res://ui/screens/competition/final_podium_view.tscn")
const SS_FINISH_BG_PATH := "res://assets/photos/rally_inca_ss_finish.jpg"

const BLOCK_RECT := Rect2(1620, 168, 276, 150)

## Live top-right compact standings card is superseded by the top-left CMR2 3-row split standings.
var show_live_corner_block: bool = false

# Nodos principales de interfaz (preservando contrato público)
var results: PanelContainer
var title: Label
var header_subtitle: Label
var _status_badge_panel: PanelContainer
var badge_label: Label
var badge_value: Label

var hero_panel: PanelContainer
var hero_header_label: Label
var hero_content_vbox: VBoxContainer

var table_panel: PanelContainer
var table_title: Label
var table_legend: Label
var table: Tree
var _notice_panel: PanelContainer
var notice: Label

var retry_button: Button
var next_button: Button
var workshop_button: Button
var restart_button: Button
var shortcuts_label: Label
var back_to_summary_button: Button

# Pantalla minimalista de fin de SS
var _details_root: MarginContainer
var ss_summary_root: Control
var ss_bg_rect: TextureRect
var ss_title_label: Label
var ss_pos_value: Label
var ss_time_value: Label
var ss_gap_caption: Label
var ss_gap_value: Label
var ss_btn_car: Button
var ss_btn_times: Button
var ss_btn_continue: Button
var _viewing_times: bool = false

var _stage_results_view: Control = null
var _final_podium_view: Control = null

var last_signature: String = ""
var rows_cache: Array = []
var state_cache: Dictionary = {}


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_stage_results_view = _StageResultsViewScene.instantiate()
	_final_podium_view = _FinalPodiumViewScene.instantiate()
	_build_ui()
	_I18n.subscribe(_on_locale_changed)


func _on_locale_changed(_locale: String) -> void:
	back_to_summary_button.text = _I18n.t("results.back_to_summary")
	retry_button.text = _I18n.t("results.retry_stage")
	workshop_button.text = _I18n.t("results.wheels_repairs")
	ss_btn_car.text = _I18n.t("results.review_car")
	ss_btn_times.text = _I18n.t("results.review_times")
	ss_btn_continue.text = _I18n.t("results.continue")
	ss_pos_value.get_node("../Caption").text = _I18n.t("results.pos_general")
	ss_time_value.get_node("../Caption").text = _I18n.t("results.stage_time")
	if results.visible and not state_cache.is_empty():
		_present_results(state_cache)
	queue_redraw()


func _exit_tree() -> void:
	_I18n.unsubscribe(_on_locale_changed)
	if _stage_results_view != null and not _stage_results_view.is_inside_tree():
		_stage_results_view.free()
	if _final_podium_view != null and not _final_podium_view.is_inside_tree():
		_final_podium_view.free()


func _build_ui() -> void:
	var c_base := _Tokens.get_color("bg_base")
	var c_header := _Tokens.get_color("bg_header")
	var c_well := _Tokens.get_color("bg_well")
	var c_border := _Tokens.get_color("border_card")
	var c_text := _Tokens.get_color("text_primary")
	var c_muted := _Tokens.get_color("text_muted")
	var c_accent := _Tokens.get_color("accent_rally")
	var c_info := _Tokens.get_color("status_info")
	var r := _Tokens.get_radius("default")

	results = PanelContainer.new()
	results.theme = _Theme.get_menu_theme()
	results.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	results.mouse_filter = Control.MOUSE_FILTER_STOP
	results.add_theme_stylebox_override("panel", _Tokens.get_flat_stylebox(c_base, _Tokens.get_color("transparent"), 0, 0))
	add_child(results)

	var root_margin := MarginContainer.new()
	_details_root = root_margin
	root_margin.add_theme_constant_override("margin_left", 28)
	root_margin.add_theme_constant_override("margin_right", 28)
	root_margin.add_theme_constant_override("margin_top", 18)
	root_margin.add_theme_constant_override("margin_bottom", 18)
	_Checkers.mount(results)
	results.add_child(root_margin)

	var root_vbox := VBoxContainer.new()
	root_vbox.add_theme_constant_override("separation", 12)
	root_margin.add_child(root_vbox)

	# 1. Cabecera
	var header_panel := PanelContainer.new()
	header_panel.add_theme_stylebox_override("panel", _Tokens.get_flat_stylebox(c_header, c_border, 1, r, 18, 10))
	root_vbox.add_child(header_panel)

	var header_hbox := HBoxContainer.new()
	header_hbox.add_theme_constant_override("separation", 16)
	header_panel.add_child(header_hbox)

	var title_vbox := VBoxContainer.new()
	title_vbox.add_theme_constant_override("separation", 2)
	header_hbox.add_child(title_vbox)

	title = Label.new()
	title.add_theme_font_override("font", _Tokens.get_font("title"))
	title.add_theme_font_size_override("font_size", 23)
	title.add_theme_color_override("font_color", c_text)
	title_vbox.add_child(title)

	header_subtitle = Label.new()
	header_subtitle.add_theme_font_override("font", _Tokens.get_font("medium"))
	header_subtitle.add_theme_font_size_override("font_size", 10)
	header_subtitle.add_theme_color_override("font_color", c_muted)
	header_subtitle.hide()
	title_vbox.add_child(header_subtitle)

	var header_spacer := Control.new()
	header_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header_hbox.add_child(header_spacer)

	_status_badge_panel = PanelContainer.new()
	_status_badge_panel.add_theme_stylebox_override("panel", _Tokens.get_flat_stylebox(c_well, c_border, 1, r, 14, 4))
	_status_badge_panel.hide()
	header_hbox.add_child(_status_badge_panel)

	var status_vbox := VBoxContainer.new()
	status_vbox.add_theme_constant_override("separation", 1)
	_status_badge_panel.add_child(status_vbox)

	badge_label = Label.new()
	badge_label.text = _I18n.t("results.badge_top")
	badge_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	badge_label.add_theme_font_override("font", _Tokens.get_font("subtitle"))
	badge_label.add_theme_font_size_override("font_size", 11)
	badge_label.add_theme_color_override("font_color", c_muted)
	status_vbox.add_child(badge_label)

	badge_value = Label.new()
	badge_value.text = _I18n.t("results.badge_official")
	badge_value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	badge_value.add_theme_font_override("font", _Tokens.get_font("data_bold_tight"))
	badge_value.add_theme_font_size_override("font_size", 13)
	badge_value.add_theme_color_override("font_color", c_info)
	status_vbox.add_child(badge_value)

	# 2. Cuerpo dividido (Hero Cards + Tabla)
	var body_hbox := HBoxContainer.new()
	body_hbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body_hbox.add_theme_constant_override("separation", 14)
	root_vbox.add_child(body_hbox)

	hero_panel = PanelContainer.new()
	hero_panel.custom_minimum_size = Vector2(360, 0)
	hero_panel.add_theme_stylebox_override("panel", _Theme.make_panel_from_preset("panel.window"))
	body_hbox.add_child(hero_panel)

	var hero_margin := MarginContainer.new()
	hero_margin.add_theme_constant_override("margin_left", 14)
	hero_margin.add_theme_constant_override("margin_right", 14)
	hero_margin.add_theme_constant_override("margin_top", 12)
	hero_margin.add_theme_constant_override("margin_bottom", 12)
	hero_panel.add_child(hero_margin)

	var hero_vbox := VBoxContainer.new()
	hero_vbox.add_theme_constant_override("separation", 10)
	hero_margin.add_child(hero_vbox)

	hero_header_label = Label.new()
	hero_header_label.text = _I18n.t("results.driver_summary")
	hero_header_label.add_theme_font_override("font", _Tokens.get_font("subtitle"))
	hero_header_label.add_theme_font_size_override("font_size", 15)
	hero_header_label.add_theme_color_override("font_color", c_accent)
	hero_vbox.add_child(hero_header_label)

	var hero_line := ColorRect.new()
	hero_line.custom_minimum_size = Vector2(0, 1)
	hero_line.color = Color(_Tokens.get_color("border_hover"), 0.25)
	hero_vbox.add_child(hero_line)

	var hero_scroll := ScrollContainer.new()
	hero_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	hero_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	hero_vbox.add_child(hero_scroll)

	hero_content_vbox = VBoxContainer.new()
	hero_content_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hero_content_vbox.add_theme_constant_override("separation", 8)
	hero_scroll.add_child(hero_content_vbox)

	# Panel Derecho (Tabla + Aviso)
	table_panel = PanelContainer.new()
	table_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	table_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	table_panel.add_theme_stylebox_override("panel", _Theme.make_panel_from_preset("panel.window"))
	body_hbox.add_child(table_panel)

	var table_margin := MarginContainer.new()
	table_margin.add_theme_constant_override("margin_left", 14)
	table_margin.add_theme_constant_override("margin_right", 14)
	table_margin.add_theme_constant_override("margin_top", 12)
	table_margin.add_theme_constant_override("margin_bottom", 12)
	table_panel.add_child(table_margin)

	var table_vbox := VBoxContainer.new()
	table_vbox.add_theme_constant_override("separation", 8)
	table_margin.add_child(table_vbox)

	var table_header_hbox := HBoxContainer.new()
	table_vbox.add_child(table_header_hbox)

	table_title = Label.new()
	table_title.text = _I18n.t("results.official_standings")
	table_title.add_theme_font_override("font", _Tokens.get_font("subtitle"))
	table_title.add_theme_font_size_override("font_size", 15)
	table_title.add_theme_color_override("font_color", c_text)
	table_header_hbox.add_child(table_title)

	var table_spacer := Control.new()
	table_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	table_header_hbox.add_child(table_spacer)

	table_legend = Label.new()
	table_legend.text = _I18n.t("results.table_legend")
	table_legend.add_theme_font_override("font", _Tokens.get_font("medium"))
	table_legend.add_theme_font_size_override("font_size", 10)
	table_legend.add_theme_color_override("font_color", c_accent)
	table_legend.hide()
	table_header_hbox.add_child(table_legend)

	table = Tree.new()
	table.focus_mode = Control.FOCUS_NONE
	table.columns = 6
	table.hide_root = true
	table.column_titles_visible = true
	table.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_Theme.apply_tree(table, 12)
	table.add_theme_font_override("font", _Tokens.get_font("medium_tight"))
	table.add_theme_font_size_override("title_button_font_size", 13)
	table.add_theme_color_override("title_button_color", c_text)
	table.add_theme_constant_override("v_separation", 4)
	table.add_theme_constant_override("h_separation", 8)
	table.add_theme_constant_override("item_margin", 6)
	var headers := [
		_I18n.t("results.col_pos"),
		_I18n.t("results.col_driver"),
		_I18n.t("results.col_car_team"),
		_I18n.t("results.col_stage_time"),
		_I18n.t("results.col_total_time"),
		_I18n.t("results.col_status"),
	]
	for i in headers.size():
		table.set_column_title(i, headers[i])
		table.set_column_expand(i, true)
		table.set_column_clip_content(i, true)
		table.set_column_custom_minimum_width(i, [55, 145, 200, 130, 145, 200][i])
		table.set_column_expand_ratio(i, [1, 3, 5, 2, 2, 5][i])
	table_vbox.add_child(table)

	_notice_panel = PanelContainer.new()
	_notice_panel.add_theme_stylebox_override("panel", _Tokens.get_flat_stylebox(c_well, c_border, 1, r, 12, 6))
	_notice_panel.hide()
	table_vbox.add_child(_notice_panel)

	notice = Label.new()
	notice.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	notice.add_theme_font_override("font", _Tokens.get_font("regular"))
	notice.add_theme_font_size_override("font_size", 10)
	notice.add_theme_color_override("font_color", c_text)
	_notice_panel.add_child(notice)

	# 3. Pie de página
	var footer_panel := PanelContainer.new()
	footer_panel.add_theme_stylebox_override("panel", _Tokens.get_flat_stylebox(c_header, c_border, 1, r, 18, 8))
	root_vbox.add_child(footer_panel)

	var footer_hbox := HBoxContainer.new()
	footer_hbox.add_theme_constant_override("separation", 14)
	footer_panel.add_child(footer_hbox)

	back_to_summary_button = Button.new()
	back_to_summary_button.text = _I18n.t("results.back_to_summary")
	_Theme.apply_tone_button(back_to_summary_button, "chrome", 15, 18, 8)
	back_to_summary_button.hide()
	back_to_summary_button.pressed.connect(_on_back_to_summary_pressed)
	footer_hbox.add_child(back_to_summary_button)

	retry_button = Button.new()
	retry_button.text = _I18n.t("results.retry_stage")
	_Theme.apply_tone_button(retry_button, "chrome", 15, 18, 8)
	retry_button.pressed.connect(func(): retry_requested.emit())
	footer_hbox.add_child(retry_button)

	var footer_spacer1 := Control.new()
	footer_spacer1.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer_hbox.add_child(footer_spacer1)

	shortcuts_label = Label.new()
	shortcuts_label.text = _I18n.t("results.shortcuts_bar")
	shortcuts_label.add_theme_font_override("font", _Tokens.get_font("regular"))
	shortcuts_label.add_theme_font_size_override("font_size", 10)
	shortcuts_label.add_theme_color_override("font_color", Color(c_muted, 0.8))
	shortcuts_label.hide()
	footer_hbox.add_child(shortcuts_label)

	var footer_spacer2 := Control.new()
	footer_spacer2.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer_hbox.add_child(footer_spacer2)

	restart_button = Button.new()
	restart_button.text = _I18n.t("results.new_rally")
	_style_muted_button(restart_button)
	restart_button.pressed.connect(func(): new_rally_requested.emit())
	footer_hbox.add_child(restart_button)

	workshop_button = Button.new()
	workshop_button.text = _I18n.t("results.wheels_repairs")
	_Theme.apply_tone_button(workshop_button, "gold", 16, 24, 8)
	workshop_button.hide()
	workshop_button.pressed.connect(func(): workshop_requested.emit())
	footer_hbox.add_child(workshop_button)

	next_button = Button.new()
	next_button.text = _I18n.t("results.continue_next")
	_Theme.apply_tone_button(next_button, "gold", 16, 24, 8)
	next_button.pressed.connect(func(): next_requested.emit())
	footer_hbox.add_child(next_button)

	_build_ss_summary_overlay()
	results.visible = false


func _build_ss_summary_overlay() -> void:
	ss_summary_root = Control.new()
	ss_summary_root.name = "SSFinishSummary"
	ss_summary_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	ss_summary_root.mouse_filter = Control.MOUSE_FILTER_STOP
	ss_summary_root.hide()
	results.add_child(ss_summary_root)

	ss_bg_rect = TextureRect.new()
	ss_bg_rect.name = "SSFinishBackground"
	ss_bg_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	ss_bg_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	ss_bg_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	ss_bg_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ss_bg_rect.texture = _load_ss_finish_texture()
	ss_summary_root.add_child(ss_bg_rect)

	# Gradiente vertical sutil para legibilidad arriba (resumen) y abajo (dock)
	var shade_rect := TextureRect.new()
	shade_rect.name = "SSFinishShade"
	shade_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	shade_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	shade_rect.stretch_mode = TextureRect.STRETCH_SCALE
	shade_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var vgrad := Gradient.new()
	vgrad.offsets = PackedFloat32Array([0.0, 0.28, 0.70, 1.0])
	vgrad.colors = PackedColorArray([
		Color(0.02, 0.03, 0.05, 0.78),
		Color(0.02, 0.03, 0.05, 0.18),
		Color(0.02, 0.03, 0.05, 0.16),
		Color(0.02, 0.03, 0.05, 0.80),
	])
	var vgrad_tex := GradientTexture2D.new()
	vgrad_tex.gradient = vgrad
	vgrad_tex.fill_from = Vector2(0.5, 0.0)
	vgrad_tex.fill_to = Vector2(0.5, 1.0)
	vgrad_tex.width = 1
	vgrad_tex.height = 256
	shade_rect.texture = vgrad_tex
	ss_summary_root.add_child(shade_rect)
	_Checkers.mount(ss_summary_root)

	var outer_margin := MarginContainer.new()
	outer_margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	outer_margin.add_theme_constant_override("margin_left", 48)
	outer_margin.add_theme_constant_override("margin_right", 48)
	outer_margin.add_theme_constant_override("margin_top", 28)
	outer_margin.add_theme_constant_override("margin_bottom", 26)
	ss_summary_root.add_child(outer_margin)

	var vbox := VBoxContainer.new()
	vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vbox.add_theme_constant_override("separation", 12)
	outer_margin.add_child(vbox)

	# Título superior minimalista
	ss_title_label = Label.new()
	ss_title_label.name = "SSTitleLabel"
	ss_title_label.text = _I18n.t("results.stage_completed_generic")
	ss_title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	ss_title_label.add_theme_font_override("font", _Tokens.get_font("logo_inline"))
	ss_title_label.add_theme_font_size_override("font_size", 42)
	ss_title_label.add_theme_color_override("font_color", _Tokens.get_color("text_white"))
	ss_title_label.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.8))
	ss_title_label.add_theme_constant_override("shadow_offset_x", 0)
	ss_title_label.add_theme_constant_override("shadow_offset_y", 2)
	vbox.add_child(ss_title_label)

	var top_line := ColorRect.new()
	top_line.custom_minimum_size = Vector2(0, 1)
	top_line.color = Color(_Tokens.get_color("accent_rally"), 0.5)
	top_line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(top_line)

	# Franja minimalista con los 3 datos esenciales: General, Tiempo tramo, Diferencia / Ventaja
	var stats_wrapper := Control.new()
	stats_wrapper.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	vbox.add_child(stats_wrapper)

	var stats_bg := TextureRect.new()
	stats_bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	stats_bg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	stats_bg.stretch_mode = TextureRect.STRETCH_SCALE
	stats_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stats_bg.texture = _make_horizontal_fade_texture(0.62)
	stats_wrapper.add_child(stats_bg)

	var stats_margin := MarginContainer.new()
	stats_margin.add_theme_constant_override("margin_left", 52)
	stats_margin.add_theme_constant_override("margin_right", 52)
	stats_margin.add_theme_constant_override("margin_top", 12)
	stats_margin.add_theme_constant_override("margin_bottom", 12)
	stats_wrapper.add_child(stats_margin)

	var stats_hbox := HBoxContainer.new()
	stats_hbox.alignment = BoxContainer.ALIGNMENT_CENTER
	stats_hbox.add_theme_constant_override("separation", 32)
	stats_margin.add_child(stats_hbox)

	var pos_col := _make_ss_stat_column(_I18n.t("results.pos_general"))
	ss_pos_value = pos_col.get_node("Value") as Label
	stats_hbox.add_child(pos_col)
	stats_hbox.add_child(_make_ss_sep(34))

	var time_col := _make_ss_stat_column(_I18n.t("results.stage_time"))
	ss_time_value = time_col.get_node("Value") as Label
	stats_hbox.add_child(time_col)
	stats_hbox.add_child(_make_ss_sep(34))

	var gap_col := _make_ss_stat_column(_I18n.t("results.gap_leader"))
	ss_gap_caption = gap_col.get_node("Caption") as Label
	ss_gap_value = gap_col.get_node("Value") as Label
	stats_hbox.add_child(gap_col)

	stats_margin.resized.connect(func() -> void: stats_wrapper.custom_minimum_size = stats_margin.size)
	stats_wrapper.custom_minimum_size = stats_margin.get_combined_minimum_size()

	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(spacer)

	# Dock inferior central minimalista (mismo arte que MainMenuView)
	var bar_wrapper := Control.new()
	bar_wrapper.name = "SSBarWrapper"
	bar_wrapper.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	bar_wrapper.custom_minimum_size = Vector2(0, 68)
	vbox.add_child(bar_wrapper)

	var bar_bg := TextureRect.new()
	bar_bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bar_bg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	bar_bg.stretch_mode = TextureRect.STRETCH_SCALE
	bar_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar_bg.texture = _make_horizontal_fade_texture(0.64)
	bar_wrapper.add_child(bar_bg)

	var bar_margin := MarginContainer.new()
	bar_margin.add_theme_constant_override("margin_left", 48)
	bar_margin.add_theme_constant_override("margin_right", 48)
	bar_margin.add_theme_constant_override("margin_top", 8)
	bar_margin.add_theme_constant_override("margin_bottom", 8)
	bar_wrapper.add_child(bar_margin)

	var buttons_box := HBoxContainer.new()
	buttons_box.alignment = BoxContainer.ALIGNMENT_CENTER
	buttons_box.add_theme_constant_override("separation", 8)
	bar_margin.add_child(buttons_box)

	ss_btn_car = _make_ss_action_btn(_I18n.t("results.review_car"), func() -> void: workshop_requested.emit())
	buttons_box.add_child(ss_btn_car)
	buttons_box.add_child(_make_ss_sep(28))

	ss_btn_times = _make_ss_action_btn(_I18n.t("results.review_times"), _on_view_times_pressed)
	buttons_box.add_child(ss_btn_times)
	buttons_box.add_child(_make_ss_sep(28))

	ss_btn_continue = _make_ss_action_btn(_I18n.t("results.continue"), func() -> void: next_requested.emit())
	buttons_box.add_child(ss_btn_continue)

	bar_margin.resized.connect(func() -> void: bar_wrapper.custom_minimum_size = bar_margin.size)
	bar_wrapper.custom_minimum_size = bar_margin.get_combined_minimum_size()


func _load_ss_finish_texture() -> Texture2D:
	if ResourceLoader.exists(SS_FINISH_BG_PATH):
		var res := load(SS_FINISH_BG_PATH) as Texture2D
		if res != null:
			return res
	if FileAccess.file_exists(SS_FINISH_BG_PATH):
		var img := Image.load_from_file(ProjectSettings.globalize_path(SS_FINISH_BG_PATH))
		if img != null and not img.is_empty():
			return ImageTexture.create_from_image(img)
	return null


func _make_horizontal_fade_texture(center_alpha: float) -> GradientTexture2D:
	var grad := Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 0.16, 0.84, 1.0])
	grad.colors = PackedColorArray([
		Color(0.03, 0.05, 0.08, 0.0),
		Color(0.03, 0.05, 0.08, center_alpha),
		Color(0.03, 0.05, 0.08, center_alpha),
		Color(0.03, 0.05, 0.08, 0.0),
	])
	var tex := GradientTexture2D.new()
	tex.gradient = grad
	tex.width = 256
	tex.height = 1
	return tex


func _make_ss_sep(height_px: int) -> ColorRect:
	var sep := ColorRect.new()
	sep.custom_minimum_size = Vector2(2, height_px)
	sep.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	sep.color = Color(_Tokens.get_color("accent_rally"), 0.72)
	sep.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return sep


func _make_ss_stat_column(caption_text: String) -> VBoxContainer:
	var col := VBoxContainer.new()
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	col.add_theme_constant_override("separation", 2)

	var cap := Label.new()
	cap.name = "Caption"
	cap.text = caption_text
	cap.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	cap.add_theme_font_override("font", _Tokens.get_font("subtitle"))
	cap.add_theme_font_size_override("font_size", 13)
	cap.add_theme_color_override("font_color", Color(_Tokens.get_color("text_primary"), 0.78))
	cap.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.85))
	cap.add_theme_constant_override("shadow_offset_y", 1)
	col.add_child(cap)

	var val := Label.new()
	val.name = "Value"
	val.text = "—"
	val.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	val.add_theme_font_override("font", _Tokens.get_font("data_bold_tight"))
	val.add_theme_font_size_override("font_size", 32)
	val.add_theme_color_override("font_color", _Tokens.get_color("text_white"))
	val.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.9))
	val.add_theme_constant_override("shadow_offset_y", 2)
	col.add_child(val)
	return col


func _make_ss_action_btn(label_text: String, cb: Callable) -> Button:
	var btn := Button.new()
	btn.text = label_text
	btn.custom_minimum_size = Vector2(0, 56)
	btn.alignment = HORIZONTAL_ALIGNMENT_CENTER
	_MainMenuView.apply_minimal_text_style(btn, 26, 30, 10, false)
	btn.pressed.connect(cb)
	return btn


func _on_view_times_pressed() -> void:
	_viewing_times = true
	_sync_ss_overlay_visibility(false)
	if back_to_summary_button != null and back_to_summary_button.visible:
		back_to_summary_button.grab_focus()


func _on_back_to_summary_pressed() -> void:
	_viewing_times = false
	_sync_ss_overlay_visibility(false)
	_focus_ss_default_button()


func _sync_ss_overlay_visibility(is_final: bool) -> void:
	var show_summary := not is_final and not _viewing_times
	if ss_summary_root != null:
		ss_summary_root.visible = show_summary
	if _details_root != null:
		_details_root.visible = not show_summary
	if back_to_summary_button != null:
		back_to_summary_button.visible = not is_final and _viewing_times


func _focus_ss_default_button() -> void:
	if ss_btn_continue != null and not ss_btn_continue.disabled:
		ss_btn_continue.grab_focus()
	elif ss_btn_times != null and not ss_btn_times.disabled:
		ss_btn_times.grab_focus()
	elif ss_btn_car != null and not ss_btn_car.disabled:
		ss_btn_car.grab_focus()


func _format_gap(diff_ms: int, sign_prefix: String) -> String:
	var abs_ms: int = abs(diff_ms)
	if abs_ms >= 60000:
		return "%s%d:%02d.%03d" % [sign_prefix, abs_ms / 60000, (abs_ms / 1000) % 60, abs_ms % 1000]
	return "%s%.3f s" % [sign_prefix, float(abs_ms) / 1000.0]


func _populate_ss_summary(state: Dictionary, workshop_available: bool, allow_next: bool) -> void:
	if ss_summary_root == null:
		return
	var num := _stage_number(state)
	ss_title_label.text = _I18n.t("results.ss_completed", {"num": num})

	var rows: Array = state.get("rows", [])
	var player_row: Dictionary = {}
	var first_row: Dictionary = {}
	var second_row: Dictionary = {}
	for r: Dictionary in rows:
		if bool(r.get("player", false)):
			player_row = r
		var pos := int(r.get("position", 0))
		if pos == 1:
			first_row = r
		elif pos == 2:
			second_row = r

	var retired := bool(player_row.get("retired", state.get("event_player_retired", false)))
	var player_pos := int(player_row.get("position", 0))
	var player_stage_ms = player_row.get("stage_ms")
	var player_total_ms = player_row.get("total_ms")

	var c_gold := _Tokens.get_color("accent_rally")
	var c_white := _Tokens.get_color("text_white")
	var c_danger := _Tokens.get_color("status_danger")
	var c_success := _Tokens.get_color("status_success")

	# 1. Posición en la general
	if retired:
		ss_pos_value.text = _I18n.t("results.dnf")
		ss_pos_value.add_theme_color_override("font_color", c_danger)
	elif player_pos > 0:
		ss_pos_value.text = _I18n.t("hud.position", {"rank": player_pos})
		ss_pos_value.add_theme_color_override("font_color", c_gold if player_pos == 1 else c_white)
	else:
		ss_pos_value.text = "—"
		ss_pos_value.add_theme_color_override("font_color", c_white)

	# 2. Tiempo del tramo
	if not retired and player_stage_ms != null:
		ss_time_value.text = clock(player_stage_ms)
		ss_time_value.add_theme_color_override("font_color", c_white)
	else:
		ss_time_value.text = "DNF"
		ss_time_value.add_theme_color_override("font_color", c_danger)

	# 3. Diferencia con la punta (1º) o ventaja con el 2º si el jugador es 1º
	if retired or player_total_ms == null:
		ss_gap_caption.text = _I18n.t("results.gap_leader")
		ss_gap_value.text = "—"
		ss_gap_value.add_theme_color_override("font_color", c_danger)
	elif player_pos == 1:
		ss_gap_caption.text = _I18n.t("results.lead_over_2nd")
		var second_total = second_row.get("total_ms") if not second_row.is_empty() else null
		if second_total != null:
			var lead_ms: int = int(second_total) - int(player_total_ms)
			ss_gap_value.text = _format_gap(lead_ms, "-")
			ss_gap_value.add_theme_color_override("font_color", c_success)
		else:
			ss_gap_value.text = _I18n.t("results.leader")
			ss_gap_value.add_theme_color_override("font_color", c_gold)
	else:
		ss_gap_caption.text = _I18n.t("results.gap_leader")
		var first_total = first_row.get("total_ms") if not first_row.is_empty() else null
		if first_total != null:
			var behind_ms: int = int(player_total_ms) - int(first_total)
			ss_gap_value.text = _format_gap(behind_ms, "+")
			ss_gap_value.add_theme_color_override("font_color", c_gold)
		else:
			ss_gap_value.text = "—"
			ss_gap_value.add_theme_color_override("font_color", c_white)

	# 3 botones inferiores: Revisar coche | Revisar tiempos | Continuar
	ss_btn_car.disabled = not workshop_available
	ss_btn_car.focus_mode = Control.FOCUS_ALL if workshop_available else Control.FOCUS_NONE
	ss_btn_car.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if workshop_available else Control.CURSOR_ARROW

	ss_btn_times.disabled = false
	ss_btn_times.focus_mode = Control.FOCUS_ALL

	var can_continue := allow_next and not _next_disabled(state)
	ss_btn_continue.disabled = not can_continue
	ss_btn_continue.focus_mode = Control.FOCUS_ALL if can_continue else Control.FOCUS_NONE
	ss_btn_continue.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if can_continue else Control.CURSOR_ARROW

	var focusable: Array[Control] = []
	if not ss_btn_car.disabled:
		focusable.append(ss_btn_car)
	focusable.append(ss_btn_times)
	if not ss_btn_continue.disabled:
		focusable.append(ss_btn_continue)
	_Focus.wire_horizontal_cycle(focusable)


func _unhandled_input(event: InputEvent) -> void:
	if not results.visible:
		return
	var focus_owner := get_viewport().gui_get_focus_owner()
	var button_has_focus := (
		focus_owner is BaseButton
		and not (focus_owner as BaseButton).disabled
		and (focus_owner as Control).is_visible_in_tree()
	)
	if event.is_action_pressed("ui_accept"):
		if button_has_focus:
			return
		if workshop_button != null and workshop_button.visible and not workshop_button.disabled:
			workshop_requested.emit()
			get_viewport().set_input_as_handled()
		elif next_button != null and next_button.visible and not next_button.disabled:
			next_requested.emit()
			get_viewport().set_input_as_handled()
		elif restart_button != null and restart_button.visible and not next_button.visible:
			new_rally_requested.emit()
			get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_cancel"):
		if _viewing_times and str(state_cache.get("event_status", "")) != "finished":
			_on_back_to_summary_pressed()
			get_viewport().set_input_as_handled()
		elif not next_button.visible and restart_button != null and restart_button.visible:
			new_rally_requested.emit()
			get_viewport().set_input_as_handled()
	elif event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_R:
			if retry_button != null and retry_button.visible and not retry_button.disabled:
				retry_requested.emit()
				get_viewport().set_input_as_handled()


func _style_muted_button(btn: Button) -> void:
	var c_danger := _Tokens.get_color("status_danger")
	var r := _Tokens.get_radius("default")
	_Theme.apply_tone_button(btn, "muted", 15, 16, 8, r)
	var hover := _Tokens.get_flat_stylebox(Color("#2b1316"), c_danger, 1, r, 16, 8)
	btn.add_theme_stylebox_override("hover", hover)
	btn.add_theme_stylebox_override("focus", hover)
	btn.add_theme_color_override("font_hover_color", c_danger)
	btn.add_theme_color_override("font_pressed_color", c_danger)


func clock(milliseconds: Variant) -> String:
	if milliseconds == null:
		return "—"
	var value := int(milliseconds)
	return "%d:%02d.%03d" % [value / 60000, (value / 1000) % 60, value % 1000]


func present(state: Dictionary, _viewport_size: Vector2) -> void:
	visible = not state.is_empty()
	if state.is_empty():
		return
	state_cache = state
	rows_cache = state.get("rows", [])
	var was_visible := results.visible
	results.visible = bool(state.complete)
	if results.visible and not was_visible:
		_viewing_times = false
	var signature := JSON.stringify(state)
	if signature == last_signature:
		return
	last_signature = signature
	if results.visible:
		var _rm := get_node_or_null("/root/RallyMusic")
		if _rm != null and _rm.has_method("on_enter_results"):
			_rm.call("on_enter_results")
		_present_results(state)
	queue_redraw()


func _present_results(state: Dictionary) -> void:
	var final_result := str(state.get("event_status", "")) == "finished"
	var allow_next: bool = bool(state.get("allow_next", true))
	var is_single_stage: bool = bool(state.get("single_stage_mode", false))
	var mode_name: String = str(state.get("session_mode", "rally"))
	var workshop_available := not final_result and bool(state.get("allow_workshop", false))
	var focus_workshop := workshop_available and not workshop_button.visible
	workshop_button.visible = workshop_available
	if focus_workshop:
		workshop_button.grab_focus()
	next_button.visible = not final_result and allow_next
	retry_button.visible = (not state.has("event_stage_id") or is_single_stage) and not final_result
	if final_result:
		_viewing_times = false
		_sync_ss_overlay_visibility(true)
		_present_final(state)
		return

	_populate_ss_summary(state, workshop_available, allow_next)
	_sync_ss_overlay_visibility(false)
	if not _viewing_times:
		call_deferred("_focus_ss_default_button")

	title.text = _I18n.t("results.overall_standings_title")
	var num := _stage_number(state)
	header_subtitle.visible = false
	if _status_badge_panel != null:
		_status_badge_panel.visible = false
	if hero_panel != null:
		hero_panel.visible = false
	if table_legend != null:
		table_legend.visible = false
	if _notice_panel != null:
		_notice_panel.visible = false
	if shortcuts_label != null:
		shortcuts_label.visible = false
	restart_button.visible = false

	if is_single_stage:
		retry_button.text = _I18n.t("results.retry_short")
		_Theme.apply_tone_button(retry_button, "chrome", 15, 18, 8)
	next_button.disabled = _next_disabled(state)
	next_button.text = _next_label(state)
	_Theme.apply_tone_button(next_button, "gold", 16, 24, 8)
	_style_muted_button(restart_button)
	restart_button.text = _I18n.t("results.new_rally")
	notice.text = _event_notice(state)

	hero_header_label.text = _I18n.t("results.driver_summary")
	_stage_results_view.populate_stage_cards(hero_content_vbox, state, clock)

	table_title.text = _I18n.t("results.standings_after_ss", {"num": num})
	table.clear()
	table.columns = 6
	var headers := [
		_I18n.t("results.col_pos"),
		_I18n.t("results.col_driver"),
		_I18n.t("results.col_car_team"),
		_I18n.t("results.col_stage_time"),
		_I18n.t("results.col_total_time"),
		_I18n.t("results.col_status"),
	]
	for i in headers.size():
		table.set_column_title(i, headers[i])
		table.set_column_expand(i, true)
		table.set_column_clip_content(i, true)
		table.set_column_custom_minimum_width(i, [45, 130, 160, 95, 95, 120][i])
		table.set_column_expand_ratio(i, [1, 3, 4, 2, 2, 3][i])

	var root := table.create_item()
	var row_idx := 0
	var font_data := _Tokens.get_font("data_bold_tight")
	var c_text := _Tokens.get_color("text_primary")
	var c_dim := _Tokens.get_color("text_muted")
	for row: Dictionary in state.rows:
		var item := table.create_item(root)
		var is_player := bool(row.get("player", false))
		var rank_val := int(row.get("position", 0))
		var rank_str := "%d" % rank_val if rank_val > 0 else "—"
		var driver_name := _localize_driver_text(str(row.get("name", "")))
		var car_team := str(row.get("car", "")) + " - " + _localize_team_text(str(row.get("team", "")))
		var pen := float(row.get("penalty_ms", 0)) / 1000.0
		var status_str := _localize_status_text(str(row.get("status", "")))
		if pen > 0.0:
			status_str += " (+%.0f s)" % pen

		var columns := [
			rank_str, driver_name, car_team,
			clock(row.get("stage_ms")), clock(row.get("total_ms")), status_str
		]
		var base_bg := Color(0.06, 0.09, 0.12, 0.7) if (row_idx % 2 == 0) else Color(0.045, 0.065, 0.085, 0.7)
		for i in columns.size():
			item.set_text(i, columns[i])
			item.set_tooltip_text(i, columns[i])
			if i == 0 or i == 3 or i == 4:
				item.set_custom_font(i, font_data)
			if is_player:
				item.set_custom_color(i, Color("#ffd700"))
				item.set_custom_bg_color(i, Color("#3b3324"))
			else:
				item.set_custom_bg_color(i, base_bg)
				if i == 0:
					item.set_custom_color(0, _rank_color(rank_val))
				elif i == 2:
					item.set_custom_color(2, c_dim)
				else:
					item.set_custom_color(i, c_text)
		row_idx += 1


func _present_final(state: Dictionary) -> void:
	header_subtitle.visible = true
	if _status_badge_panel != null:
		_status_badge_panel.visible = true
	if hero_panel != null:
		hero_panel.visible = true
	if table_legend != null:
		table_legend.visible = false
	if _notice_panel != null:
		_notice_panel.visible = false
	if shortcuts_label != null:
		shortcuts_label.visible = false
	restart_button.visible = true
	var rows: Array = state.get("event_final_rows", []).duplicate(true)
	for row: Dictionary in rows:
		row.name = _localize_driver_text(str(row.get("name", "")))
		row.team = _localize_team_text(str(row.get("team", "")))
	var points: Dictionary = state.get("event_points", {})
	var mode_name: String = str(state.get("session_mode", "rally"))
	var event_name: String = str(state.get("event_name", "Rally de Rusia"))
	if event_name == "Rally de Rusia":
		event_name = _I18n.t("hud.russia_rally")
	var total_stages: int = int(state.get("event_total", 10))
	var event_upper := event_name.to_upper()
	title.text = _I18n.t("podium.title", {"event": event_upper})
	header_subtitle.text = _I18n.t("podium.subtitle", {"total": total_stages})

	var winner_id := str(points.get("winner", ""))
	var winner_name := ""
	for row: Dictionary in rows:
		if str(row.id) == winner_id:
			winner_name = str(row.name)

	badge_label.text = _I18n.t("podium.winner_badge")
	badge_value.text = winner_name if not winner_name.is_empty() else _I18n.t("podium.no_winner")
	badge_value.add_theme_color_override("font_color", _Tokens.get_color("accent_rally"))

	notice.text = _I18n.t("results.podium_notice_winner", {"winner": winner_name, "total": total_stages, "event": event_name}) if not winner_name.is_empty() else _I18n.t("results.podium_notice_none")

	restart_button.text = _I18n.t("podium.finish_cta").to_upper()
	_Theme.apply_tone_button(restart_button, "gold", 16, 24, 8)
	shortcuts_label.text = "[ ENTER / ESC ] " + _I18n.t("podium.finish_hint").to_upper()
	table_title.text = _I18n.t("podium.table_header")

	hero_header_label.text = _I18n.t("podium.hero_header")
	_final_podium_view.populate_podium_cards(hero_content_vbox, rows, points, clock)

	table.clear()
	table.columns = 7
	var headers := [
		_I18n.t("podium.col_pos"),
		_I18n.t("podium.col_driver"),
		_I18n.t("podium.col_time"),
		_I18n.t("podium.col_general"),
		_I18n.t("podium.col_sunday"),
		_I18n.t("podium.col_power"),
		_I18n.t("podium.col_points"),
	]
	for i in headers.size():
		table.set_column_title(i, headers[i])
		table.set_column_expand(i, true)
		table.set_column_clip_content(i, true)
		table.set_column_custom_minimum_width(i, [45, 130, 110, 65, 65, 85, 65][i])
		table.set_column_expand_ratio(i, [1, 3, 3, 1, 1, 1, 1][i])

	var root := table.create_item()
	var row_idx := 0
	var font_data := _Tokens.get_font("data_bold_tight")
	var c_text := _Tokens.get_color("text_primary")
	for row: Dictionary in rows:
		var id := str(row.id)
		var is_player := (id == "player")
		var rank_val := int(row.get("position", 0))
		var columns := [str(row.position), str(row.name), clock(row.grand_total_ms)]
		for category in ["general", "sunday", "power", "total"]:
			columns.append(str((points.get(category, {}) as Dictionary).get(id, 0)))

		var item := table.create_item(root)
		var base_bg := Color(0.06, 0.09, 0.12, 0.7) if (row_idx % 2 == 0) else Color(0.045, 0.065, 0.085, 0.7)
		for i in columns.size():
			item.set_text(i, columns[i])
			item.set_tooltip_text(i, columns[i])
			if i == 0 or i >= 2:
				item.set_custom_font(i, font_data)
			if is_player:
				item.set_custom_color(i, Color("#ffd700"))
				item.set_custom_bg_color(i, Color("#3b3324"))
			else:
				item.set_custom_bg_color(i, base_bg)
				item.set_custom_color(i, _rank_color(rank_val) if i == 0 else c_text)
		row_idx += 1


func _rank_color(rank_val: int) -> Color:
	if rank_val == 1:
		return Color("#ffd700")
	if rank_val == 2:
		return _Tokens.get_color("podium_silver")
	if rank_val == 3:
		return _Tokens.get_color("podium_bronze")
	return _Tokens.get_color("text_muted")


func _localize_driver_text(raw: String) -> String:
	return _I18n.t("hud.player") if raw == "Jugador" else raw


func _localize_team_text(raw: String) -> String:
	return _I18n.t("hud.privateer") if raw == "Privado" else raw


func _localize_status_text(raw: String) -> String:
	# Saved races contain Spanish status fragments separated by em dashes.
	var parts := raw.split(" — ")
	for i in parts.size():
		if not parts[i].is_empty():
			parts[i] = _I18n.t("hud.status." + parts[i], {}, parts[i])
	return " — ".join(parts)


func _draw() -> void:
	if not show_live_corner_block or state_cache.is_empty() or results.visible:
		return
	var factor := minf(size.x / 1920.0, size.y / 1080.0)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE * factor)
	draw_style_box(_Tokens.get_flat_stylebox(Color(_Tokens.get_color("bg_header"), 0.90), Color(_Tokens.get_color("border_subtle"), 0.40), 1, 10), BLOCK_RECT)
	var body := Rect2(BLOCK_RECT.position.x + 8, BLOCK_RECT.position.y + 8, BLOCK_RECT.size.x - 16, BLOCK_RECT.size.y - 16)
	draw_rect(body, _Tokens.get_color("bg_well"))
	var c_shadow := Color(0.0, 0.0, 0.0, 0.25)
	var c_hi := _Tokens.get_color("border_hover")
	draw_rect(Rect2(body.position.x, body.position.y, body.size.x, 1), c_shadow)
	draw_rect(Rect2(body.position.x, body.position.y, 1, body.size.y), c_shadow)
	draw_rect(Rect2(body.position.x, body.end.y - 1, body.size.x, 1), c_hi)
	draw_rect(Rect2(body.end.x - 1, body.position.y, 1, body.size.y), c_hi)

	var sector := int(state_cache.get("sector", 0))
	var sector_count := int(state_cache.get("sector_count", 0))
	var heading := _I18n.t("hud.overall") if sector <= 0 else _I18n.t("hud.split", {"index": sector, "total": sector_count})
	_text(Rect2(body.position.x + 4, body.position.y + 2, 210, 14), heading, 9, _Tokens.get_color("status_info"), true)
	draw_rect(Rect2(body.position.x + 3, body.position.y + 18, body.size.x - 6, 1), c_shadow)

	var c_sel := _Tokens.get_color("bg_elevated")
	var c_gold := _Tokens.get_color("accent_rally")
	var c_text := _Tokens.get_color("text_primary")
	var c_dim := _Tokens.get_color("text_muted")
	var visible_rows := _window_rows()
	var row_h := 37.0
	for slot in visible_rows.size():
		var entry: Dictionary = visible_rows[slot]
		var row: Dictionary = entry.row
		var row_rect := Rect2(body.position.x + 3, body.position.y + 21 + float(slot) * (row_h + 1.0), body.size.x - 6, row_h)
		var is_player := bool(row.player)
		if is_player:
			draw_rect(row_rect, c_sel)
			draw_rect(Rect2(row_rect.position.x, row_rect.position.y, 3, row_rect.size.y), c_gold)
			draw_rect(Rect2(row_rect.position.x, row_rect.position.y, row_rect.size.x, 1), c_gold)
			draw_rect(Rect2(row_rect.position.x, row_rect.end.y - 1, row_rect.size.x, 1), c_gold)
			draw_rect(Rect2(row_rect.end.x - 1, row_rect.position.y, 1, row_rect.size.y), c_gold)
		var rank := "%d" % int(row.get("position", 0)) if int(row.get("position", 0)) > 0 else "—"
		_num(Rect2(row_rect.position.x + 8, row_rect.position.y, 22, row_h), rank, 14, c_text if is_player else c_dim)
		_text(Rect2(row_rect.position.x + 32, row_rect.position.y, 130, row_h), _localize_driver_text(str(row.get("name", ""))), 11, c_text if is_player else c_dim, is_player)
		var partial_index := int(row.get("partial_index", 0))
		var partial := clock(row.get("partial_ms")) if partial_index > 0 else "—"
		_num(Rect2(row_rect.position.x + 158, row_rect.position.y, 78, row_h), partial, 13, c_text if is_player else c_dim, HORIZONTAL_ALIGNMENT_RIGHT, 78)
	draw_set_transform(Vector2.ZERO)


func _window_rows() -> Array:
	var rows: Array = rows_cache
	if rows.is_empty():
		return []
	var player_index := -1
	for i in rows.size():
		if bool(rows[i].get("player", false)):
			player_index = i
			break
	if player_index < 0:
		player_index = 0
	var result: Array = []
	for offset in [-1, 0, 1]:
		var index: int = player_index + offset
		if index >= 0 and index < rows.size():
			result.append({"row": rows[index], "offset": offset})
	return result


func _num(rect: Rect2, value: String, size_px: int, color: Color, align: HorizontalAlignment = HORIZONTAL_ALIGNMENT_LEFT, width_override: float = -1.0) -> void:
	if value.is_empty():
		return
	var width: float = rect.size.x if width_override < 0.0 else width_override
	var line_height := HUD_BOLD.get_height(size_px)
	var baseline := rect.position.y + (rect.size.y + line_height) * 0.5 - HUD_BOLD.get_descent(size_px)
	draw_string(HUD_BOLD, Vector2(round(rect.position.x), round(baseline)), value, align, width, size_px, color)


func _text(rect: Rect2, value: String, size_px: int, color: Color, bold: bool = false, align: HorizontalAlignment = HORIZONTAL_ALIGNMENT_LEFT, width_override: float = -1.0) -> void:
	if value.is_empty():
		return
	var font: Font = HUD_BOLD if bold else HUD_FONT
	var width: float = rect.size.x if width_override < 0.0 else width_override
	var line_height := font.get_height(size_px)
	var baseline := rect.position.y + (rect.size.y + line_height) * 0.5 - font.get_descent(size_px)
	draw_string(font, Vector2(round(rect.position.x), round(baseline)), value, align, width, size_px, color)


func _stage_number(state: Dictionary) -> int:
	if state.has("event_cursor"):
		return int(state["event_cursor"]) + 1
	return int(state.get("leg", 1))


func _stage_id(state: Dictionary) -> String:
	if state.has("event_stage_id"):
		return str(state["event_stage_id"])
	return "russia_stage%d" % int(state.get("leg", 1))


func _event_title(state: Dictionary) -> String:
	var total := int(state.get("event_total", 10))
	var num := _stage_number(state)
	var sid := _stage_id(state)
	var sched: Dictionary = state.get("event_schedule", {})
	var when := ""
	if not sched.is_empty():
		when = " · %s %s" % [str(sched.get("day_label", "")), str(sched.get("start", ""))]
	return "RESULTADOS · Especial %d/%d · %s%s · Clasificación general" % [num, total, sid, when]


func _next_label(state: Dictionary) -> String:
	if not state.has("event_stage_id"):
		return _I18n.t("results.next_repeat_practice")
	if bool(state.get("event_is_last", false)) or _stage_number(state) >= int(state.get("event_total", 10)):
		return _I18n.t("results.next_view_final")
	if bool(state.get("event_next_is_service", false)):
		return _I18n.t("results.continue_service")
	return _I18n.t("results.continue_stage", {"num": _stage_number(state) + 1})


func _next_disabled(state: Dictionary) -> bool:
	if state.has("event_stage_id"):
		return false
	return bool(state.get("player_retired", false))


func _event_notice(state: Dictionary) -> String:
	if bool(state.get("single_stage_mode", false)):
		var sid := _stage_id(state)
		return "Especial %s completada. Modo Single Stage finalizado. Usa «Reintentar tramo» para reiniciar o «Nuevo Rally» para volver al menú." % sid
	if state.has("event_stage_id"):
		var sid := _stage_id(state)
		var sched: Dictionary = state.get("event_schedule", {})
		var next_info := ""
		if bool(state.get("event_next_is_service", false)):
			next_info = " Área de servicio antes de la próxima especial."
		elif not bool(state.get("event_is_last", false)):
			next_info = " Próxima especial: Stage %d." % (_stage_number(state) + 1)
		else:
			next_info = " Última especial completada: selecciona «Ver resultado final» para la clasificación definitiva."
		var base := "Especial %s completada y cronometrada oficialmente." % sid
		if not sched.is_empty():
			base += " Horario %s %s." % [str(sched.get("day_label", "")), str(sched.get("start", ""))]
		if bool(state.get("event_player_retired", state.get("player_retired", false))):
			var r_pen := int(state.get("rejoin_penalty_s", 300))
			base += " Se ha registrado abandono: aplica reenganche (+%d s) para la siguiente especial." % r_pen
		if not str(state.get("error", "")).is_empty():
			base += "  " + str(state.get("error", ""))
		return base + next_info
	if bool(state.get("player_retired", false)):
		return "El intento de práctica finaliza al abandonar. Usa 'Reintentar especial' para reiniciar con la misma configuración."
	return "Continuar avanza a la siguiente prueba conservando tiempos acumulados; reintentar reinicia la especial de práctica."
