extends Control
## Desglose por superficie y bloques de servicio del Día 1 de CDI.

const _Tokens := preload("res://scripts/ui/core/ui_token_registry.gd")
const _I18n := preload("res://scripts/ui/services/ui_localization_service.gd")
const _GRAVEL := Color("#ffcb78")
const _ASPHALT := Color("#a9e2ff")

var _blocks: Array[Dictionary] = []
var _gravel_km := 0.0
var _asphalt_km := 0.0
var _total_km := 0.0


func _ready() -> void:
	_I18n.subscribe(_on_locale_changed)


func _exit_tree() -> void:
	_I18n.unsubscribe(_on_locale_changed)


func _on_locale_changed(_locale: String) -> void:
	queue_redraw()


func configure(manager: RallyEventManager) -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	hide()
	if manager == null or manager.event_doc.get("event_id") != "cdi_rally":
		return
	var days: Array = manager.event_doc.get("itinerary_default", {}).get("days", [])
	if days.is_empty():
		return
	var ids: Array = days[0].get("stage_ids", [])
	var service_after: Array = manager.event_doc.get("service", {}).get("after_stage_ids", [])
	var block: Dictionary = {}
	for i in ids.size():
		var sid := str(ids[i])
		var path: String = manager.loader.stage_config_path(sid)
		if not FileAccess.file_exists(path):
			return
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
		if not parsed is Dictionary:
			return
		var km := 0.0
		for sector in parsed.get("sector_lengths_km", []):
			km += float(sector)
		var surface := str(parsed.get("surface", "")).get_slice("_", 0)
		var stage := "SS%02d" % int(sid.get_slice("_stage", 1))
		if block.is_empty():
			block = {"first": stage, "last": stage, "km": 0.0, "surfaces": []}
		block.km += km
		block.last = stage
		if surface not in block.surfaces:
			block.surfaces.append(surface)
		_total_km += km
		match surface:
			"gravel": _gravel_km += km
			"asphalt": _asphalt_km += km
		if sid in service_after or i == ids.size() - 1:
			_blocks.append(block)
			block = {}
	if _total_km > 0.0:
		show()
		queue_redraw()


func _draw() -> void:
	if _blocks.is_empty() or _total_km <= 0.0:
		return
	var ink := _Tokens.get_color("text_primary")
	var muted := _Tokens.get_color("text_muted")
	var border := _Tokens.get_color("border_card")
	draw_style_box(_Tokens.get_flat_stylebox(_Tokens.get_color("bg_surface"), border, 1,
		_Tokens.get_radius("default")), Rect2(Vector2.ZERO, size))
	_text(_I18n.t("strategy.day_title"), Vector2(18, 29), 20, ink)

	var gravel := _gravel_km / _total_km
	var asphalt := _asphalt_km / _total_km
	var center := Vector2(83, 111)
	draw_circle(center, 56.0, border, true, -1.0, true)
	_draw_slice(center, 55.0, -PI * 0.5, gravel, _GRAVEL)
	_draw_slice(center, 55.0, -PI * 0.5 + gravel * TAU, asphalt, _ASPHALT)
	var gravel_pct := roundi(gravel * 100.0)
	var asphalt_pct := roundi((gravel + asphalt) * 100.0) - gravel_pct
	_text(_I18n.t("cdi_intro.gravel_pct", {"pct": gravel_pct}), Vector2(164, 101), 22, _GRAVEL)
	_text(_I18n.t("cdi_intro.asphalt_pct", {"pct": asphalt_pct}), Vector2(164, 134), 22, _ASPHALT)

	var columns := [18.0, 133.0, 259.0]
	_text(_I18n.t("strategy.col_block"), Vector2(columns[0], 205), 13, muted)
	_text(_I18n.t("strategy.col_surface"), Vector2(columns[1], 205), 13, muted)
	_text(_I18n.t("strategy.col_distance"), Vector2(columns[2], 205), 13, muted)
	for i in _blocks.size():
		var block := _blocks[i]
		var y := 238.0 + 37.0 * i
		draw_line(Vector2(18, y - 20), Vector2(size.x - 18, y - 20), border)
		var stages := str(block.first) if block.first == block.last else "%s–%s" % [block.first, block.last]
		var surfaces: Array = block.surfaces
		var surface_label := _I18n.t("strategy.surface_mixed")
		var surface_color := ink
		if surfaces == ["gravel"]:
			surface_label = _I18n.t("strategy.surface_gravel")
			surface_color = _GRAVEL
		elif surfaces == ["asphalt"]:
			surface_label = _I18n.t("strategy.surface_asphalt")
			surface_color = _ASPHALT
		_text(stages, Vector2(columns[0], y), 17, ink)
		_text(surface_label, Vector2(columns[1], y), 17, surface_color)
		var km_str := ("%.1f" % block.km).replace(".", ",") if _I18n.get_locale() == "es" else ("%.1f" % block.km)
		_text(km_str + " km", Vector2(columns[2], y), 17, ink)


func _draw_slice(center: Vector2, radius: float, start: float, fraction: float, color: Color) -> void:
	if fraction <= 0.0:
		return
	if fraction >= 1.0:
		draw_circle(center, radius, color, true, -1.0, true)
		return
	var points := PackedVector2Array([center])
	var segments := maxi(2, ceili(fraction * 120))
	for i in range(segments + 1):
		points.append(center + Vector2.from_angle(start + TAU * fraction * i / segments) * radius)
	draw_colored_polygon(points, color)


func _text(value: String, baseline: Vector2, font_size: int, color: Color) -> void:
	draw_string(_Tokens.get_font("subtitle"), baseline, value, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, color)
