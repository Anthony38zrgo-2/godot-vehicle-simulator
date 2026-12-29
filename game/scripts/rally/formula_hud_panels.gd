extends Control

const _I18n := preload("res://scripts/ui/services/ui_localization_service.gd")

## Contextual CMR2-styled HUD panels:
## - Top-left: live 3-row split standings
## - Mid-left: minimalist vehicle damage readout
## - Top-right: segmented sector delta bar + 7-segment stage clock
## - Bottom-left: 2x2 tire/wheel/brake thermal grid + simplified fuel & engine block

const Cmr2Style := preload("res://scripts/rally/cmr2_hud_style.gd")

const FONT_DATA: Font = preload("res://assets/fonts/variants/science_gothic_medium.tres")
const FONT_DATA_BOLD: Font = preload("res://assets/fonts/variants/science_gothic_bold.tres")
const FONT_LABEL: Font = preload("res://assets/fonts/variants/big_shoulders_display_black.tres")
const DIN: Font = FONT_DATA
const DIN_BOLD: Font = FONT_DATA_BOLD

const C_GREEN := Color("#22c55e")
const C_GOLD := Color("#e5a93c")
const C_ORANGE := Color("#f08c35")
const C_ROSE := Color("#ef4444")
const C_BLUE := Color("#5fa8e0")

const DAMAGE_ICON_PATHS := {
	"engine": "res://assets/rally/hud_damage/engine.svg",
	"radiator": "res://assets/rally/hud_damage/temperature.svg",
	"transmission": "res://assets/rally/hud_damage/manual-gearbox.svg",
	"steering": "res://assets/rally/hud_damage/steering-wheel.svg",
	"wheel": "res://assets/rally/hud_damage/wheel.png",
	"brake": "res://assets/rally/hud_damage/brake.svg",
	"headlights": "res://assets/rally/hud_damage/car-light-dimmed.svg",
}
const DAMAGE_ICON_ORDER := ["engine", "radiator", "transmission", "steering", "wheel", "brake", "headlights"]
const DAMAGE_ICON_SIZE := 26.0
const DAMAGE_ICON_GAP := 8.0
const DAMAGE_CAPSULE_PAD_X := 10.0
const DAMAGE_CAPSULE_PAD_Y := 10.0
const DAMAGE_COLOR_HEALTHY := Color("#f1f5f9")
const DAMAGE_COLOR_YELLOW := Color("#facc15")
const DAMAGE_COLOR_ORANGE := Color("#f97316")
const DAMAGE_COLOR_RED := Color("#ef4444")

const STANDINGS_ORIGIN := Vector2(40.0, 20.0)
const STANDINGS_ROW_SIZE := Vector2(500.0, 42.0)
const STANDINGS_ROW_GAP := 3.0

const DAMAGE_RECT := Rect2(88.0, 444.0, 226.0, 114.0)

const TIMING_MARGIN_RIGHT := 40.0
const TIMING_TOP := 20.0
const TIMING_WIDTH := 516.0
const SPLIT_BAR_HEIGHT := 38.0
const CLOCK_PANEL_HEIGHT := 82.0

const BOTTOM_LEFT_X := 40.0
const BOTTOM_LEFT_MARGIN := 20.0
const TIRES_W := 252.0
const VITALS_GAP := 8.0
const VITALS_W := 144.0
const BOTTOM_LEFT_H := 168.0

var snapshot: Dictionary = {}
var thermal_config: Dictionary = {}
var palette: RetroHudConfig = RetroHudConfig.new()


func _enter_tree() -> void:
	_I18n.subscribe(_on_locale_changed)


func _exit_tree() -> void:
	_I18n.unsubscribe(_on_locale_changed)


func _on_locale_changed(_locale: String) -> void:
	queue_redraw()
var _damage_icons: Dictionary = {}
var _damage_capsule_style: StyleBoxFlat = null
var _tach_right_margin: float = 24.0
var _tach_bottom_offset: float = 314.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ensure_damage_icon_assets()


func present(state: Dictionary, limits: Dictionary) -> void:
	snapshot = state
	thermal_config = limits
	queue_redraw()


func set_palette(next_palette: RetroHudConfig) -> void:
	if next_palette == null:
		return
	palette = next_palette
	queue_redraw()


func set_tachometer_anchor(right_margin: float, bottom_offset: float) -> void:
	if is_equal_approx(_tach_right_margin, right_margin) and is_equal_approx(_tach_bottom_offset, bottom_offset):
		return
	_tach_right_margin = right_margin
	_tach_bottom_offset = bottom_offset
	queue_redraw()


func _metal_edge(rect: Rect2, strength: float) -> void:
	var alpha := palette.chrome_strength * strength
	draw_line(rect.position, Vector2(rect.end.x, rect.position.y), Color(Cmr2Style.TACHO_SILVER, alpha), 1.0)
	draw_line(Vector2(rect.position.x, rect.end.y), rect.end, Color(Color.BLACK, alpha), 1.0)


func _draw() -> void:
	var factor := minf(size.x / 1920.0, size.y / 1080.0)
	var safe_factor := maxf(factor, 0.01)
	var logical_w := size.x / safe_factor
	var logical_h := size.y / safe_factor
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE * factor)

	_draw_split_standings()

	var right_x := maxf(logical_w - TIMING_MARGIN_RIGHT - TIMING_WIDTH, 640.0)
	_draw_timing(Vector2(right_x, TIMING_TOP))

	var bottom_y := logical_h - BOTTOM_LEFT_H - BOTTOM_LEFT_MARGIN
	_draw_tires(Rect2(BOTTOM_LEFT_X, bottom_y, TIRES_W, BOTTOM_LEFT_H))
	_draw_fuel_and_engine(Rect2(BOTTOM_LEFT_X + TIRES_W + VITALS_GAP, bottom_y, VITALS_W, BOTTOM_LEFT_H))
	_draw_damage_icons_column(logical_w, logical_h)

	draw_set_transform(Vector2.ZERO)


# =============================================================================
# CLASIFICACIÓN PARCIAL (ARRIBA-IZQUIERDA)
# =============================================================================


func _draw_split_standings() -> void:
	var competition: Dictionary = snapshot.get("competition", {})
	var rows: Array = competition.get("split_standings", [])
	if rows.is_empty():
		return

	var count := mini(rows.size(), 3)
	for i in count:
		var entry: Dictionary = rows[i]
		var y := STANDINGS_ORIGIN.y + float(i) * (STANDINGS_ROW_SIZE.y + STANDINGS_ROW_GAP)
		var row_rect := Rect2(STANDINGS_ORIGIN.x, y, STANDINGS_ROW_SIZE.x, STANDINGS_ROW_SIZE.y)
		var is_player := bool(entry.get("player", false))
		var bg := Cmr2Style.TACHO_CMR_PLAYER_BG if is_player else Cmr2Style.TACHO_PANEL_BG
		var border := Cmr2Style.TACHO_CMR_PLAYER_BORDER if is_player else Cmr2Style.TACHO_BORDER
		var fg := Cmr2Style.TEXT_WHITE if is_player else Cmr2Style.TEXT_STANDING
		Cmr2Style.draw_panel(self, row_rect, bg, border)

		var pos_text := str(int(entry.get("position", i + 1)))
		var code_text := Cmr2Style.driver_code(_I18n.t("hud.player") if is_player else str(entry.get("name", "")))
		var time_text := Cmr2Style.format_stage_time_ms(entry.get("time_ms"))

		Cmr2Style.draw_box_text(self, Rect2(row_rect.position.x + 12.0, y, 36.0, row_rect.size.y), pos_text, 22, fg, true, HORIZONTAL_ALIGNMENT_LEFT, FONT_DATA_BOLD)
		Cmr2Style.draw_box_text(self, Rect2(row_rect.position.x + 50.0, y, 220.0, row_rect.size.y), code_text, 22, fg, true, HORIZONTAL_ALIGNMENT_LEFT, FONT_DATA_BOLD)
		Cmr2Style.draw_box_text(self, Rect2(row_rect.position.x + 260.0, y, row_rect.size.x - 274.0, row_rect.size.y), time_text, 22, fg, true, HORIZONTAL_ALIGNMENT_RIGHT, FONT_DATA_BOLD)


# =============================================================================
# DAÑOS MINIMALISTAS (IZQUIERDA-CENTRAL)
# =============================================================================


func _draw_damage(rect: Rect2) -> void:
	Cmr2Style.draw_panel(self, rect, Cmr2Style.PANEL_GAUGE_BG, Cmr2Style.PANEL_BORDER)

	var header_rect := Rect2(rect.position.x + 10.0, rect.position.y + 4.0, rect.size.x - 20.0, 16.0)
	Cmr2Style.draw_box_text(self, header_rect, _I18n.t("hud.damage"), 12, Cmr2Style.TEXT_WHITE, true, HORIZONTAL_ALIGNMENT_LEFT, FONT_LABEL)
	draw_rect(Rect2(rect.position.x + 8.0, rect.position.y + 22.0, rect.size.x - 16.0, 1.0), Cmr2Style.PANEL_DIVIDER)

	var dmg: Dictionary = snapshot.get("damage", {})
	var eng_snap: Dictionary = snapshot.get("engine", {})
	var cooling_label := str(eng_snap.get("cooling_damage_label", "RADIADOR"))
	var rows := [
		{"label": _cooling_text(cooling_label), "ratio": cooling_damage_ratio(dmg, eng_snap)},
		{"label": _I18n.t("hud.engine"), "ratio": clampf(float(dmg.get("engine", eng_snap.get("engine_damage", 0.0))), 0.0, 1.0)},
		{"label": _I18n.t("hud.transmission"), "ratio": clampf(float(dmg.get("transmission", 0.0)), 0.0, 1.0)},
	]

	var row_start_y := rect.position.y + 27.0
	if cooling_label.is_empty():
		rows.remove_at(0)
	var row_step := 28.0
	var inner_w := rect.size.x - 20.0
	for i in rows.size():
		var row: Dictionary = rows[i]
		var y := row_start_y + float(i) * row_step
		var ratio := float(row.ratio)
		var bar_color := _damage_color(ratio)
		var value_color := Cmr2Style.TEXT_WHITE if ratio < 0.05 else bar_color

		Cmr2Style.draw_box_text(self, Rect2(rect.position.x + 10.0, y, 120.0, 14.0), str(row.label), 12, Cmr2Style.TEXT_WHITE, true, HORIZONTAL_ALIGNMENT_LEFT, FONT_LABEL)
		Cmr2Style.draw_box_text(self, Rect2(rect.end.x - 66.0, y, 56.0, 14.0), "%d%%" % roundi(ratio * 100.0), 12, value_color, true, HORIZONTAL_ALIGNMENT_RIGHT, FONT_DATA_BOLD)

		var track := Rect2(rect.position.x + 10.0, y + 16.0, inner_w, 6.0)
		draw_rect(track, Cmr2Style.PANEL_WELL_BG)
		if ratio > 0.005:
			var fill_w := maxf(track.size.x * ratio, 3.0)
			draw_rect(Rect2(track.position, Vector2(fill_w, track.size.y)), bar_color)


func _damage_color(ratio: float) -> Color:
	if ratio < 0.25:
		return C_GREEN
	if ratio < 0.50:
		return C_GOLD
	if ratio < 0.75:
		return C_ORANGE
	return C_ROSE


# =============================================================================
# ICONOS VERTICALES DE DAÑO SOBRE EL TACÓMETRO (DERECHA)
# =============================================================================


func _ensure_damage_icon_assets() -> void:
	if _damage_capsule_style == null:
		_damage_capsule_style = StyleBoxFlat.new()
		_damage_capsule_style.bg_color = Color(0.06, 0.07, 0.09, 0.42)
		_damage_capsule_style.set_border_width_all(0)
		_damage_capsule_style.set_corner_radius_all(8)
		_damage_capsule_style.shadow_color = Color(0.0, 0.0, 0.0, 0.28)
		_damage_capsule_style.shadow_size = 6
		_damage_capsule_style.shadow_offset = Vector2(0.0, 2.0)

	if not _damage_icons.is_empty():
		return
	for key in DAMAGE_ICON_ORDER:
		var path: String = str(DAMAGE_ICON_PATHS.get(key, ""))
		var tex: Texture2D = null
		if ResourceLoader.exists(path):
			tex = load(path) as Texture2D
		elif FileAccess.file_exists(path):
			var img := Image.load_from_file(ProjectSettings.globalize_path(path))
			if img != null and not img.is_empty():
				tex = ImageTexture.create_from_image(img)
		_damage_icons[key] = tex


static func damage_icon_color(ratio: float) -> Color:
	var r := clampf(ratio, 0.0, 1.0)
	if r <= 0.005:
		return DAMAGE_COLOR_HEALTHY
	# Ligero impulso inicial para que un daño leve ya se distinga del blanco humo
	var t := clampf(pow(r, 0.82), 0.08, 1.0)
	if t <= 0.30:
		return DAMAGE_COLOR_HEALTHY.lerp(DAMAGE_COLOR_YELLOW, t / 0.30)
	if t <= 0.65:
		return DAMAGE_COLOR_YELLOW.lerp(DAMAGE_COLOR_ORANGE, (t - 0.30) / 0.35)
	return DAMAGE_COLOR_ORANGE.lerp(DAMAGE_COLOR_RED, clampf((t - 0.65) / 0.25, 0.0, 1.0))


static func _cooling_text(label: String) -> String:
	match label:
		"RADIADOR": return _I18n.t("hud.radiator")
		"VENTILACIÓN": return _I18n.t("hud.ventilation")
	return label


static func cooling_damage_ratio(damage: Dictionary, engine: Dictionary) -> float:
	if bool(engine.get("air_cooled", false)):
		return clampf(float(damage.get("air_cooling", engine.get("air_cooling_damage", 0.0))), 0.0, 1.0)
	return clampf(float(damage.get("radiator", engine.get("radiator_damage", 0.0))), 0.0, 1.0)


static func is_punctured(wheel: Dictionary) -> bool:
	return (
		float(wheel.get("carcass_failure", 0.0)) >= 1.0
		or float(wheel.get("leak_per_second", 0.0)) > 0.0
		or float(wheel.get("pressure_loss_fraction", 0.0)) > 0.85
	)


func _wheel_icon_color(wheels: Array) -> Color:
	var has_rim := false
	for wheel_var in wheels:
		if not (wheel_var is Dictionary):
			continue
		var wheel: Dictionary = wheel_var
		if is_punctured(wheel):
			return DAMAGE_COLOR_RED
		if float(wheel.get("rim_deformation", 0.0)) > 0.005:
			has_rim = true
	if has_rim:
		return DAMAGE_COLOR_YELLOW
	return DAMAGE_COLOR_HEALTHY


func _steering_icon_color(wheels: Array) -> Color:
	var worst_align := 0.0
	for wheel_var in wheels:
		if not (wheel_var is Dictionary):
			continue
		var wheel: Dictionary = wheel_var
		worst_align = maxf(worst_align, float(wheel.get("alignment_collision_damage", 0.0)))
	return damage_icon_color(worst_align)


func _brake_icon_color(wheels: Array) -> Color:
	var sum := 0.0
	var count := 0
	for wheel_var in wheels:
		if not (wheel_var is Dictionary):
			continue
		var wheel: Dictionary = wheel_var
		var collision := clampf(float(wheel.get("brake_collision_loss", 0.0)), 0.0, 1.0)
		var wear := clampf(float(wheel.get("brake_wear_fraction", 0.0)), 0.0, 1.0)
		var combined := 1.0 - (1.0 - collision) * (1.0 - wear)
		sum += combined
		count += 1
	if count == 0:
		return DAMAGE_COLOR_HEALTHY
	return damage_icon_color(sum / float(count))


func _draw_damage_icons_column(logical_w: float, logical_h: float) -> void:
	_ensure_damage_icon_assets()
	var eng_snap: Dictionary = snapshot.get("engine", {})
	var keys := DAMAGE_ICON_ORDER.duplicate()
	if str(eng_snap.get("cooling_damage_label", "RADIADOR")).is_empty():
		keys.erase("radiator")
	var dmg: Dictionary = snapshot.get("damage", {})
	if not dmg.has("headlights"):
		keys.erase("headlights")
	var count := keys.size()
	var capsule_w := DAMAGE_ICON_SIZE + DAMAGE_CAPSULE_PAD_X * 2.0
	var capsule_h := float(count) * DAMAGE_ICON_SIZE + float(count - 1) * DAMAGE_ICON_GAP + DAMAGE_CAPSULE_PAD_Y * 2.0
	var capsule_x := logical_w - _tach_right_margin - capsule_w
	var capsule_y := logical_h - _tach_bottom_offset - capsule_h - 12.0
	var capsule_rect := Rect2(capsule_x, capsule_y, capsule_w, capsule_h)

	if _damage_capsule_style != null:
		draw_style_box(_damage_capsule_style, capsule_rect)

	var wheels: Array = snapshot.get("wheels", [])
	var cooling_damage := cooling_damage_ratio(dmg, eng_snap)

	var colors := {
		"engine": damage_icon_color(float(dmg.get("engine", eng_snap.get("engine_damage", 0.0)))),
		"radiator": damage_icon_color(cooling_damage),
		"transmission": damage_icon_color(float(dmg.get("transmission", 0.0))),
		"steering": _steering_icon_color(wheels),
		"wheel": _wheel_icon_color(wheels),
		"brake": _brake_icon_color(wheels),
		"headlights": damage_icon_color(float(dmg.get("headlights", 0.0))),
	}

	var shadow_col := Color(0.0, 0.0, 0.0, 0.65)
	var shadow_off := Vector2(1.5, 1.5)
	for i in count:
		var key: String = keys[i]
		var tex: Texture2D = _damage_icons.get(key) as Texture2D
		if tex == null:
			continue
		var icon_pos := Vector2(
			capsule_x + DAMAGE_CAPSULE_PAD_X,
			capsule_y + DAMAGE_CAPSULE_PAD_Y + float(i) * (DAMAGE_ICON_SIZE + DAMAGE_ICON_GAP)
		)
		var icon_rect := Rect2(icon_pos, Vector2(DAMAGE_ICON_SIZE, DAMAGE_ICON_SIZE))
		draw_texture_rect(tex, Rect2(icon_pos + shadow_off, icon_rect.size), false, shadow_col)
		draw_texture_rect(tex, icon_rect, false, colors.get(key, DAMAGE_COLOR_HEALTHY))


# =============================================================================
# BARRA DE SECTORES Y CRONÓMETRO (ARRIBA-DERECHA)
# =============================================================================


func _draw_timing(origin: Vector2) -> void:
	var course: Dictionary = snapshot.get("course", {})
	var competition: Dictionary = snapshot.get("competition", {})
	var sector_deltas: Array = competition.get("sector_deltas_ms", [])
	var split_positions: Array = course.get("split_positions", [])
	var sector_count := maxi(int(competition.get("sector_count", 0)), split_positions.size())

	var clock_y := origin.y
	if sector_count > 0:
		var bar_rect := Rect2(origin.x, origin.y, TIMING_WIDTH, SPLIT_BAR_HEIGHT)
		_draw_split_progress_bar(bar_rect, sector_count, sector_deltas)
		clock_y += SPLIT_BAR_HEIGHT

	var clock_rect := Rect2(origin.x, clock_y, TIMING_WIDTH, CLOCK_PANEL_HEIGHT)
	Cmr2Style.draw_panel(self, clock_rect, Cmr2Style.TACHO_PANEL_BG, Cmr2Style.TACHO_BORDER)
	_metal_edge(clock_rect, 0.16)

	var current_s: Variant = course.get("current_s")
	var current_ms: Variant = null if current_s == null else roundi(float(current_s) * 1000.0)
	var time_str := Cmr2Style.format_stage_time_ms(current_ms)
	var digit_h := 50.0
	var text_y := clock_rect.position.y + (clock_rect.size.y - digit_h) * 0.5
	Cmr2Style.draw_lcd_text(self, Vector2(clock_rect.position.x, text_y), time_str, digit_h, Cmr2Style.TEXT_WHITE, clock_rect.size.x, HORIZONTAL_ALIGNMENT_CENTER, 0.05)


func _draw_split_progress_bar(rect: Rect2, sector_count: int, sector_deltas: Array) -> void:
	var seg_w := rect.size.x / float(sector_count)
	var active_index := sector_deltas.size()
	for i in sector_count:
		var x0 := rect.position.x + float(i) * seg_w
		var next_x := rect.position.x + float(i + 1) * seg_w
		var cell := Rect2(x0, rect.position.y, next_x - x0, rect.size.y)
		if i < active_index:
			var delta_val: Variant = sector_deltas[i]
			var seg_color := Cmr2Style.TACHO_CMR_PLAYER_BG
			if delta_val != null and (delta_val is int or delta_val is float):
				seg_color = Color(Cmr2Style.AHEAD_COLOR.darkened(0.20), 0.90) if int(delta_val) <= 0 else Color(Cmr2Style.BEHIND_COLOR, 0.94)
			draw_rect(cell, seg_color)
		elif i == active_index:
			# Current split highlight mimics RallyData_LayoutPlayerSplitBars on dark HUD
			var upper_h := floorf(cell.size.y * 0.45)
			draw_rect(Rect2(cell.position, Vector2(cell.size.x, upper_h)), Cmr2Style.TACHO_PANEL_ACTIVE)
			draw_rect(Rect2(cell.position.x, cell.position.y + upper_h, cell.size.x, cell.size.y - upper_h), Cmr2Style.TACHO_WELL_BG)
		else:
			draw_rect(cell, Cmr2Style.TACHO_PANEL_DIM)

		if i > 0:
			draw_line(Vector2(x0, rect.position.y), Vector2(x0, rect.end.y), Cmr2Style.TACHO_BORDER, 1.0)
	draw_rect(rect, Cmr2Style.TACHO_BORDER, false, 1.0)


# =============================================================================
# NEUMÁTICOS / RUEDAS / FRENOS 2×2 (ABAJO-IZQUIERDA)
# =============================================================================


func _draw_tires(rect: Rect2) -> void:
	var wheels: Array = snapshot.get("wheels", [])
	var codes := [
		_I18n.t("hud.wheels.fl"),
		_I18n.t("hud.wheels.fr"),
		_I18n.t("hud.wheels.rl"),
		_I18n.t("hud.wheels.rr"),
	]
	var gap := 6.0
	var cell_w := (rect.size.x - gap) * 0.5
	var cell_h := (rect.size.y - gap) * 0.5

	for i in 4:
		var col := i % 2
		var row := i / 2
		var x := rect.position.x + float(col) * (cell_w + gap)
		var y := rect.position.y + float(row) * (cell_h + gap)
		var card := Rect2(x, y, cell_w, cell_h)
		Cmr2Style.draw_panel(self, card, Cmr2Style.TACHO_PANEL_BG, Cmr2Style.TACHO_BORDER)
		_metal_edge(card, 0.24)

		var wheel: Dictionary = wheels[i] if wheels.size() > i else {}
		Cmr2Style.draw_box_text(self, Rect2(x + 6.0, y + 3.0, 22.0, 13.0), codes[i], 11, Cmr2Style.TEXT_WHITE, true, HORIZONTAL_ALIGNMENT_LEFT, FONT_LABEL)

		var has_align := float(wheel.get("alignment_collision_damage", 0.0)) > 0.005
		var has_rim := float(wheel.get("rim_deformation", 0.0)) > 0.005
		if has_align:
			Cmr2Style.draw_box_text(self, Rect2(x + 26.0, y + 3.0, 32.0, 13.0), _I18n.t("hud.alignment"), 8, C_ROSE, true, HORIZONTAL_ALIGNMENT_LEFT, FONT_LABEL)
		Cmr2Style.draw_box_text(
			self,
			Rect2(x + 54.0, y + 3.0, cell_w - 60.0, 13.0),
			number(wheel.get("pressure_kpa_gauge")) + " " + _I18n.t("hud.units.kpa"),
			11,
			Cmr2Style.TEXT_WHITE,
			true,
			HORIZONTAL_ALIGNMENT_RIGHT,
			FONT_DATA_BOLD
		)

		var disc_center := Vector2(x + 24.0, y + 43.0)
		var brake_value: Variant = wheel.get("brake_disc_c")
		var disc_color := brake_temp_color(brake_value)
		draw_circle(disc_center, 12.5, Cmr2Style.TACHO_WELL_BG)
		draw_arc(disc_center, 12.5, 0.0, TAU, 24, disc_color, 2.5, true)
		draw_arc(disc_center, 6.5, 0.0, TAU, 16, Color(disc_color, 0.45), 1.5, true)
		Cmr2Style.draw_box_text(self, Rect2(x + 4.0, y + 59.0, 40.0, 14.0), number(brake_value) + "°", 11, disc_color, true, HORIZONTAL_ALIGNMENT_CENTER, FONT_DATA_BOLD)

		if float(wheel.get("brake_collision_loss", 0.0)) > 0.005:
			Cmr2Style.draw_box_text(self, Rect2(x + 5.0, y + 17.0, 42.0, 11.0), _I18n.t("hud.brake"), 8, C_ROSE, true, HORIZONTAL_ALIGNMENT_LEFT, FONT_LABEL)
		else:
			var brake_remaining := 1.0 - clampf(float(wheel.get("brake_wear_fraction", 0.0)), 0.0, 1.0)
			Cmr2Style.draw_box_text(
				self,
				Rect2(x + 5.0, y + 17.0, 42.0, 12.0),
				_I18n.t("hud.brake_remaining") % roundi(brake_remaining * 100.0),
				10,
				C_ROSE if brake_remaining < 0.3 else Cmr2Style.TEXT_MUTED,
				true,
				HORIZONTAL_ALIGNMENT_LEFT,
				FONT_DATA_BOLD
			)

		var tire := Rect2(x + 52.0, y + 30.0, 52.0, 28.0)
		var is_dest := float(wheel.get("carcass_failure", 0.0)) >= 1.0
		var has_leak := float(wheel.get("leak_per_second", 0.0)) > 0.0
		if is_dest or has_leak:
			var warning := _I18n.t("hud.blown") if is_dest else (_I18n.t("hud.flat") if float(wheel.get("pressure_loss_fraction", 0.0)) > 0.85 else _I18n.t("hud.leak"))
			Cmr2Style.draw_box_text(self, Rect2(x + 50.0, y + 16.0, cell_w - 54.0, 11.0), warning, 8, C_ROSE, true, HORIZONTAL_ALIGNMENT_LEFT, FONT_LABEL)
		elif has_rim:
			Cmr2Style.draw_box_text(self, Rect2(x + 50.0, y + 16.0, cell_w - 54.0, 11.0), _I18n.t("hud.rim"), 8, C_ROSE, true, HORIZONTAL_ALIGNMENT_LEFT, FONT_LABEL)

		draw_rect(tire, Cmr2Style.TACHO_WELL_BG)
		draw_rect(tire, Cmr2Style.TACHO_BORDER, false, 1.0)
		var wear: Variant = wheel.get("wear_fraction")
		var wear_val := clampf(float(wear), 0.0, 1.0) if (wear != null and is_finite(float(wear))) else 0.0
		var zone_colors := tire_zone_colors(wheel, i)
		for band in 3:
			var band_rect := Rect2(tire.position.x + 3.0 + float(band) * 16.0, tire.position.y + 3.0, 14.0, tire.size.y - 6.0)
			var spent := floorf(band_rect.size.y * wear_val)
			draw_rect(Rect2(band_rect.position, Vector2(band_rect.size.x, spent)), Color(0.05, 0.07, 0.12, 0.75))
			draw_rect(
				Rect2(band_rect.position.x, band_rect.position.y + spent, band_rect.size.x, band_rect.size.y - spent),
				zone_colors[band]
			)
		var tread_color := tire_color(wheel.get("tread_c"))
		Cmr2Style.draw_box_text(
			self,
			Rect2(x + 48.0, y + 60.0, cell_w - 52.0, 15.0),
			number(wheel.get("tread_c")) + " " + _I18n.t("hud.units.celsius"),
			12,
			tread_color,
			true,
			HORIZONTAL_ALIGNMENT_CENTER,
			FONT_DATA_BOLD
		)


# =============================================================================
# COMBUSTIBLE Y MOTOR SIMPLIFICADOS (ABAJO-IZQUIERDA)
# =============================================================================


func _draw_fuel_and_engine(rect: Rect2) -> void:
	Cmr2Style.draw_panel(self, rect, Cmr2Style.TACHO_PANEL_BG, Cmr2Style.TACHO_BORDER)
	_metal_edge(rect, 0.28)

	var pad := 10.0
	var inner_w := rect.size.x - pad * 2.0
	var fuel: Dictionary = snapshot.get("fuel", {})
	var rem := float(fuel.get("remaining_litres", -1.0))
	var cap := float(fuel.get("capacity_litres", -1.0))
	var has_fuel := rem >= 0.0 and cap > 0.0
	var fuel_frac := clampf(rem / maxf(cap, 0.001), 0.0, 1.0) if has_fuel else 0.0
	var fuel_color := Cmr2Style.CYAN_ACCENT
	if has_fuel:
		if fuel_frac <= 0.10:
			fuel_color = Cmr2Style.REDLINE_ACCENT
		elif fuel_frac <= 0.22:
			fuel_color = Cmr2Style.AMBER_ACCENT

	Cmr2Style.draw_box_text(self, Rect2(rect.position.x + pad, rect.position.y + 7.0, 56.0, 14.0), _I18n.t("hud.fuel"), 12, Cmr2Style.TEXT_WHITE, true, HORIZONTAL_ALIGNMENT_LEFT, FONT_LABEL)
	var unit_l := _I18n.t("hud.units.liters")
	var fuel_text := ("%.1f %s" % [rem, unit_l]) if rem >= 0.0 else ("-- %s" % unit_l)
	Cmr2Style.draw_box_text(self, Rect2(rect.position.x + pad + 50.0, rect.position.y + 6.0, inner_w - 50.0, 16.0), fuel_text, 13, fuel_color if has_fuel else Cmr2Style.TEXT_MUTED, true, HORIZONTAL_ALIGNMENT_RIGHT, FONT_DATA_BOLD)

	var seg_count := 10
	var seg_gap := 2.0
	var seg_w := (inner_w - seg_gap * float(seg_count - 1)) / float(seg_count)
	var bar_y := rect.position.y + 26.0
	var lit_count := int(ceil(fuel_frac * float(seg_count))) if (has_fuel and rem > 0.01) else 0
	for s in seg_count:
		var seg_rect := Rect2(rect.position.x + pad + float(s) * (seg_w + seg_gap), bar_y, seg_w, 12.0)
		draw_rect(seg_rect, fuel_color if s < lit_count else Cmr2Style.TACHO_WELL_BG)

	draw_rect(Rect2(rect.position.x + 8.0, rect.position.y + 49.0, rect.size.x - 16.0, 1.0), Cmr2Style.TACHO_DIVIDER)

	# Mitad inferior: WATER y OIL en columnas verticales separadas por una línea tenue
	var engine: Dictionary = snapshot.get("engine", {})
	var oil: Dictionary = engine.get("oil", {})
	var water: Dictionary = engine.get("water", {})
	var air_cooled := bool(engine.get("air_cooled", false))
	var indicators: Dictionary = snapshot.get("hud_indicators", {})

	var half_w := rect.size.x * 0.5
	var divider_x := rect.position.x + half_w
	draw_line(
		Vector2(divider_x, rect.position.y + 58.0),
		Vector2(divider_x, rect.end.y - 12.0),
		Cmr2Style.TACHO_DIVIDER,
		1.0
	)

	var water_c := float(engine.get("block", {}).get("temperature_c", -1.0)) if air_cooled else float(water.get("temperature_c", -1.0))
	var temperature_color: Color = indicators.get("engine_temperature_color", Cmr2Style.TEXT_STANDING)
	var unit_c := _I18n.t("hud.units.celsius")
	_draw_vital_column(
		Rect2(rect.position.x + 6.0, rect.position.y + 62.0, half_w - 10.0, rect.size.y - 72.0),
		_I18n.t("hud.engine") if air_cooled else _I18n.t("hud.water"),
		("%d %s" % [roundi(water_c), unit_c]) if water_c >= 0.0 else ("-- %s" % unit_c),
		temperature_color
	)

	var oil_bar := float(indicators.get("oil_bar", -1.0))
	var oil_color: Color = indicators.get("oil_color", Cmr2Style.TEXT_STANDING)
	var unit_b := _I18n.t("hud.units.bar_short")
	_draw_vital_column(
		Rect2(divider_x + 4.0, rect.position.y + 62.0, half_w - 10.0, rect.size.y - 72.0),
		_I18n.t("hud.oil"),
		("%.1f %s" % [oil_bar, unit_b]) if oil_bar >= 0.0 else ("-- %s" % unit_b),
		oil_color
	)


func _draw_vital_column(rect: Rect2, label: String, value_str: String, value_color: Color) -> void:
	Cmr2Style.draw_box_text(
		self,
		Rect2(rect.position.x, rect.position.y + 6.0, rect.size.x, 18.0),
		label,
		12,
		Cmr2Style.TEXT_WHITE,
		true,
		HORIZONTAL_ALIGNMENT_CENTER,
		FONT_LABEL
	)
	Cmr2Style.draw_box_text(
		self,
		Rect2(rect.position.x, rect.position.y + 34.0, rect.size.x, 28.0),
		value_str,
		15,
		value_color,
		true,
		HORIZONTAL_ALIGNMENT_CENTER,
		FONT_DATA_BOLD
	)


# =============================================================================
# DATOS
# =============================================================================


func brake_temp_color(value: Variant) -> Color:
	if value == null or not is_finite(float(value)):
		return palette.pending_color
	var t := float(value)
	if t < 150.0:
		return palette.thermal_cold_color
	if t <= 450.0:
		return palette.thermal_optimal_color
	if t <= 600.0:
		return palette.thermal_warm_color
	if t <= 750.0:
		return palette.thermal_hot_color
	return palette.thermal_critical_color


func tire_color(value: Variant) -> Color:
	if value == null or not is_finite(float(value)):
		return palette.pending_color
	var optimum := float(thermal_config.get("optimal_tread_temperature_c", 50.0))
	var half_window := float(thermal_config.get("optimal_tread_window_c", 50.0)) * 0.5
	if float(value) <= optimum - half_window:
		return palette.thermal_cold_color
	if float(value) <= optimum + half_window:
		return palette.thermal_optimal_color
	if float(value) <= float(thermal_config.get("overheat_tread_temperature_c", 100.0)):
		return palette.thermal_warm_color
	if float(value) > maxf(float(thermal_config.get("overheat_tread_temperature_c", 100.0)) * 1.3, 130.0):
		return palette.thermal_critical_color
	return palette.thermal_hot_color


func tire_zone_colors(wheel: Dictionary, wheel_index: int) -> Array[Color]:
	var keys := ["tread_outer_c", "tread_center_c", "tread_inner_c"]
	if wheel_index % 2 == 1:
		keys = ["tread_inner_c", "tread_center_c", "tread_outer_c"]
	var colors: Array[Color] = []
	for key in keys:
		colors.append(tire_color(wheel.get(key)))
	return colors


func number(value: Variant) -> String:
	return str(roundi(float(value))) if value != null and is_finite(float(value)) else "--"
