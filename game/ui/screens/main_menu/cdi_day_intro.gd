extends Control
## Offline, skippable CDI day briefing.

signal finished

const _Tokens := preload("res://scripts/ui/core/ui_token_registry.gd")
const _I18n := preload("res://scripts/ui/services/ui_localization_service.gd")
const _MAP_DIR := "res://ui/assets/stage_maps/"
const _PERU := preload("res://ui/assets/stage_maps/cdi_peru.webp")
const _REGION := preload("res://ui/assets/stage_maps/cdi_itinerary.webp")
const _EVENT := "res://data/competition/events/cdi_rally.json"
const _CANVAS := Vector2(1440, 810)
const _MAP_RECT := Rect2(366, 99, 1014, 676)
const _TOUR_START := 2.55
const _RETURN_START := 5.75
const _STAGE_TIME := 0.42
const _FADE_OUT := 8.75
const _END := 9.5
const _PLAYBACK_SPEED := 0.5
const _INK := Color("#0d141e")
const _GOLD := Color("#f4cb79")
const _GRAVEL := Color("#ffcb78")
const _ASPHALT := Color("#a9e2ff")
const _WHITE := Color("#f5f7fa")
const _MUTED := Color("#acbfd4")
const _START_COLOR := Color("#89e6b3")
const _FINISH_COLOR := Color("#ff9e91")
const _TITLE_FONT := "logo_inline"

var _day: String
var _lima: Vector2
var _stages: Array[Dictionary] = []
var _surface_km: Dictionary = {}
var _total_km := 0.0
var _elapsed := 0.0
var _closing := false


func prepare() -> bool:
	var event := _read_json(_EVENT)
	var days: Array = event.get("itinerary_default", {}).get("days", [])
	var intro := _read_json(_MAP_DIR + "cdi_intro.json")
	var map_data := _read_json(_MAP_DIR + "manifest.json")
	if days.is_empty() or intro.is_empty() or map_data.is_empty():
		return false

	var raw_day := _I18n.resolve_text(days[0]["label"]).to_upper()
	if _I18n.get_locale() == "en" and raw_day.begins_with("DÍA "):
		_day = "DAY " + raw_day.substr(4)
	else:
		_day = raw_day
	_lima = Vector2(float(intro["lima_uv"][0]), float(intro["lima_uv"][1]))
	var region: Array = intro["regional_bounds"]
	for stage_id in days[0]["stage_ids"]:
		var config := _read_json("res://data/competition/stages/%s.json" % stage_id)
		var entry: Dictionary = map_data["stages"].get(stage_id, {})
		if config.is_empty() or entry.is_empty():
			return false
		var route: Dictionary = map_data["routes"][entry["route"]]
		var bounds: Array = route["bounds"]
		var points := PackedVector2Array()
		for uv in route["points"]:
			var east := lerpf(float(bounds[0]), float(bounds[2]), float(uv[0]))
			var north := lerpf(float(bounds[3]), float(bounds[1]), float(uv[1]))
			var x := inverse_lerp(float(region[0]), float(region[2]), east)
			var y := inverse_lerp(float(region[3]), float(region[1]), north)
			points.append(_MAP_RECT.position + Vector2(x, y) * _MAP_RECT.size)
		if points.size() < 2:
			return false

		var km := 0.0
		for length in config["sector_lengths_km"]:
			km += float(length)
		var surface := str(config["surface"]).get_slice("_", 0)
		_surface_km[surface] = float(_surface_km.get(surface, 0.0)) + km
		_total_km += km
		var number := "SS%02d" % (_stages.size() + 1)
		var reverse := bool(entry["reverse"])
		if reverse:
			points.reverse()
		_stages.append({
			"number": number,
			"label": str(config["name"]).get_slice(" · ", 1).trim_prefix(number + " ").trim_suffix(" (reversa)"),
			"points": points,
			"surface": surface,
			"reverse": reverse,
		})
	return not _stages.is_empty() and _total_km > 0.0


func _read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed if parsed is Dictionary else {}


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	clip_contents = true


func _input(event: InputEvent) -> void:
	if _closing or not is_visible_in_tree():
		return
	if event is InputEventKey or event is InputEventJoypadButton:
		get_viewport().set_input_as_handled()
		if event.is_pressed() and not event.is_echo():
			_finish()


func _process(delta: float) -> void:
	_elapsed += delta * _PLAYBACK_SPEED
	if _elapsed >= _END:
		_finish()
	else:
		queue_redraw()


func _finish() -> void:
	if _closing:
		return
	_closing = true
	hide()
	finished.emit()


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), _INK)
	var fit := minf(size.x / _CANVAS.x, size.y / _CANVAS.y)
	draw_set_transform((size - _CANVAS * fit) * 0.5, 0.0, Vector2.ONE * fit)
	if _elapsed < _TOUR_START:
		_draw_peru()
	else:
		_draw_itinerary()
	var fade_in := 1.0 - smoothstep(0.0, 0.40, _elapsed)
	var transition := 1.0 - smoothstep(0.0, 0.40,
		minf(absf(_elapsed - _TOUR_START), absf(_elapsed - _RETURN_START)))
	var fade_out := smoothstep(_FADE_OUT, _END, _elapsed)
	draw_rect(Rect2(Vector2.ZERO, _CANVAS), Color(_INK, maxf(maxf(fade_in, transition), fade_out)))


func _draw_peru() -> void:
	var zoom := lerpf(1.0, 2.25, smoothstep(0.15, _TOUR_START, _elapsed))
	var native_size := _PERU.get_size()
	var cover := maxf(_CANVAS.x / native_size.x, _CANVAS.y / native_size.y)
	var image_size := native_size * cover * zoom
	var offset := ((_CANVAS - image_size) * 0.5).lerp(
		Vector2(905, 355) - _lima * image_size, smoothstep(0.2, 2.3, _elapsed))
	draw_texture_rect(_PERU, Rect2(offset, image_size), false, Color(0.62, 0.66, 0.70))
	draw_rect(Rect2(0, 0, 575, 810), Color(_INK, 0.85))
	var title := "RALLY INCA - " + _day
	var font: Font = _Tokens.get_font(_TITLE_FONT)
	var title_size := 40
	var x := 63.0
	for i in title.length():
		var letter := title[i]
		var visible_ratio := smoothstep(0.36 + i * 0.048, 0.82 + i * 0.048, _elapsed)
		_text(letter, Vector2(x, 418 + 24 * (1.0 - visible_ratio)), title_size, Color(_WHITE, visible_ratio), _TITLE_FONT)
		x += font.get_string_size(letter, HORIZONTAL_ALIGNMENT_LEFT, -1, title_size).x
	var pin := offset + _lima * image_size
	var pin_opacity := smoothstep(0.75, 1.25, _elapsed)
	draw_arc(pin, 13.0, 0.0, TAU, 32, Color(_GOLD, pin_opacity), 2.0, true)
	draw_circle(pin, 4.0, Color(_GOLD, pin_opacity), true, -1.0, true)
	_text("LIMA", pin + Vector2(20, -11), 24, Color(_WHITE, pin_opacity), "subtitle")
	_text(_I18n.t("cdi_intro.skip_hint"), Vector2(65, 774), 17, _WHITE)


func _draw_itinerary() -> void:
	var is_return := _elapsed >= _RETURN_START
	var phase_start := _RETURN_START if is_return else _TOUR_START
	var stages := _stages.filter(func(stage: Dictionary) -> bool: return stage["reverse"] == is_return)
	if stages.is_empty():
		return
	_text("RALLY INCA - " + _day, Vector2(58, 62), 27, _WHITE, _TITLE_FONT)
	var pass_name := _I18n.t("cdi_intro.pass_return") if is_return else _I18n.t("cdi_intro.pass_outbound")
	_text("%s  ·  %s–%s" % [pass_name, stages.front()["number"], stages.back()["number"]],
		Vector2(366, 65), 23, _GOLD, "subtitle")
	_right_text(_I18n.t("cdi_intro.skip_hint"), Vector2(1380, 65), 17, _MUTED)

	draw_texture_rect(_REGION, _MAP_RECT, false, Color(0.64, 0.66, 0.69))
	draw_rect(_MAP_RECT, Color("#758397"), false, 1.0)
	var current := clampf((_elapsed - phase_start - 0.27) / _STAGE_TIME, 0.0, float(stages.size()))
	for i in stages.size():
		_draw_stage(stages[i], clampf(current - i, 0.0, 1.0))
	for i in stages.size():
		if float(i) < current:
			_draw_stage_details(stages[i], current >= i + 1)

	_text("%.2f km" % _total_km, Vector2(56, 200), 50, _WHITE, "title")
	var gravel := float(_surface_km.get("gravel", 0.0)) / _total_km
	var asphalt := float(_surface_km.get("asphalt", 0.0)) / _total_km
	draw_rect(Rect2(58, 229, 264, 9), Color("#334254"))
	draw_rect(Rect2(58, 229, 264 * gravel, 9), _GRAVEL)
	draw_rect(Rect2(58 + 264 * gravel, 229, 264 * asphalt, 9), _ASPHALT)
	var gravel_pct := roundi(gravel * 100)
	var asphalt_pct := roundi((gravel + asphalt) * 100) - gravel_pct
	_text(_I18n.t("cdi_intro.gravel_pct", {"pct": gravel_pct}), Vector2(58, 269), 20, _GRAVEL)
	_right_text(_I18n.t("cdi_intro.asphalt_pct", {"pct": asphalt_pct}), Vector2(322, 269), 20, _ASPHALT)
	for i in stages.size():
		var stage: Dictionary = stages[i]
		var y := 333.0 + i * 42.0
		var active := floori(current) == i
		if active:
			draw_rect(Rect2(50, y - 23, 288, 34), Color("#26394c"))
		_text(stage["number"], Vector2(58, y), 17, _surface_color(stage["surface"]), "subtitle")
		_text(stage["label"], Vector2(114, y), 19, _WHITE if active else _MUTED, "subtitle")
	_text(_I18n.t("cdi_intro.start"), Vector2(58, 762), 16, _START_COLOR)
	_text(_I18n.t("cdi_intro.finish"), Vector2(178, 762), 16, _FINISH_COLOR)


func _draw_stage(stage: Dictionary, progress: float) -> void:
	if progress <= 0.0:
		return
	var points: PackedVector2Array = stage["points"]
	var count := clampi(ceili(points.size() * progress), 2, points.size())
	var line := points.slice(0, count)
	var tint := _surface_color(stage["surface"])
	draw_polyline(line, Color("#151a21"), 7.0, true)
	draw_polyline(line, tint, 3.5, true)


func _draw_stage_details(stage: Dictionary, complete: bool) -> void:
	var points: PackedVector2Array = stage["points"]
	_draw_endpoint(points[0], _START_COLOR)
	if not complete:
		return
	_draw_endpoint(points[-1], _FINISH_COLOR)
	var label: String = stage["number"]
	var font: Font = _Tokens.get_font("subtitle")
	var width := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, 22).x
	var position := points[points.size() >> 1] + Vector2(-width * 0.5, -14.0)
	draw_string_outline(font, position, label, HORIZONTAL_ALIGNMENT_LEFT, -1, 22, 5, _INK)
	draw_string(font, position, label, HORIZONTAL_ALIGNMENT_LEFT, -1, 22, _WHITE)


func _draw_endpoint(point: Vector2, tint: Color) -> void:
	draw_circle(point, 6.5, _INK, true, -1.0, true)
	draw_circle(point, 4.5, tint, true, -1.0, true)


func _surface_color(surface: String) -> Color:
	match surface:
		"gravel": return _GRAVEL
		"asphalt": return _ASPHALT
		_: return _MUTED


func _text(value: String, position: Vector2, font_size: int, color: Color, font_key := "subtitle") -> void:
	draw_string(_Tokens.get_font(font_key), position, value, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, color)


func _right_text(value: String, position: Vector2, font_size: int, color: Color) -> void:
	var font: Font = _Tokens.get_font("subtitle")
	var width := font.get_string_size(value, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	draw_string(font, position - Vector2(width, 0), value, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, color)
