extends Control
## Desglose por superficie y bloques de servicio del Día 1 de CDI.

const _Tokens := preload("res://scripts/ui/core/ui_token_registry.gd")
const _I18n := preload("res://scripts/ui/services/ui_localization_service.gd")
var _gravel := _Tokens.get_color("surface_gravel")
var _asphalt := _Tokens.get_color("surface_asphalt")
var first_surface := ""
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
		if sid == manager.current_stage_id() or first_surface.is_empty():
			first_surface = surface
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
	var muted := _Tokens.get_color("text_muted").lerp(ink, 0.4)
	var border := _Tokens.get_color("border_card")
	draw_style_box(_Tokens.get_flat_stylebox(_Tokens.get_color("bg_surface"), border, 1,
		_Tokens.get_radius("default")), Rect2(Vector2.ZERO, size))
	_text(_I18n.t("strategy.route"), Vector2(24, 45), 26, ink)
	var gravel_pct := roundi(_gravel_km * 100.0 / _total_km)
	_text(_I18n.t("cdi_intro.gravel_pct", {"pct": gravel_pct}), Vector2(24, 108), 23, _gravel)
	_text(_I18n.t("cdi_intro.asphalt_pct", {"pct": 100 - gravel_pct}), Vector2(212, 108), 23, _asphalt)
	var width := size.x - 48.0
	var split := width * _gravel_km / _total_km
	draw_rect(Rect2(24, 128, split, 8), _gravel)
	draw_rect(Rect2(24 + split, 128, width - split, 8), _asphalt)

	var columns := [24.0, 158.0, 288.0]
	_text(_I18n.t("strategy.col_block"), Vector2(columns[0], 203), 18, muted)
	_text(_I18n.t("strategy.col_surface"), Vector2(columns[1], 203), 18, muted)
	_text(_I18n.t("strategy.col_distance"), Vector2(columns[2], 203), 18, muted)
	for i in _blocks.size():
		var block := _blocks[i]
		var y := 257.0 + 74.0 * i
		draw_line(Vector2(18, y - 35), Vector2(size.x - 18, y - 35), border)
		var stages := str(block.first) if block.first == block.last else "%s–%s" % [block.first, block.last]
		var surfaces: Array = block.surfaces
		var surface_label := _I18n.t("strategy.surface_mixed")
		var surface_color := ink
		if surfaces == ["gravel"]:
			surface_label = _I18n.t("strategy.surface_gravel")
			surface_color = _gravel
		elif surfaces == ["asphalt"]:
			surface_label = _I18n.t("strategy.surface_asphalt")
			surface_color = _asphalt
		_text(stages, Vector2(columns[0], y), 21, ink)
		_text(surface_label, Vector2(columns[1], y), 21, surface_color)
		var km_str := ("%.1f" % block.km).replace(".", ",") if _I18n.get_locale() == "es" else ("%.1f" % block.km)
		_text(km_str + " km", Vector2(columns[2], y), 21, ink)


func _text(value: String, baseline: Vector2, font_size: int, color: Color) -> void:
	draw_string(_Tokens.get_font("subtitle"), baseline, value, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, color)
