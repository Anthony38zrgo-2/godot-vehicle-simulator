class_name RallyTireCompound
extends RefCounted
## Fuente única de IDs de neumático; catálogo extensible sin listas duplicadas.
## Por contacto: material real + zona → compuesto/agua/nieve/suelo → una sola
## combinación con la curva base y el factor térmico (sin duplicar lo mojado).

const CATALOG_PATH := "res://data/tires/rally_compounds.json"
const DEFAULT_ID := "gravel_normal"
const _I18n := preload("res://scripts/ui/services/ui_localization_service.gd")

static var _cached_catalog: Dictionary = {}


static func load_catalog() -> Dictionary:
	if not _cached_catalog.is_empty():
		return _cached_catalog
	if not FileAccess.file_exists(CATALOG_PATH):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(CATALOG_PATH))
	if parsed is Dictionary:
		_cached_catalog = parsed
	return _cached_catalog


static func invalidate_cache() -> void:
	_cached_catalog = {}


static func default_tire_profile(catalog: Dictionary = {}) -> Dictionary:
	var cat := catalog if not catalog.is_empty() else load_catalog()
	var d: Variant = cat.get("default_tire_profile", {})
	return (d as Dictionary).duplicate(true) if d is Dictionary else {}


static func merge_dict(base: Dictionary, patch: Dictionary) -> Dictionary:
	var out := base.duplicate(true)
	for k in patch:
		var pv: Variant = patch[k]
		if pv is Dictionary and out.get(k) is Dictionary:
			out[k] = merge_dict(out[k] as Dictionary, pv as Dictionary)
		elif pv is Dictionary:
			out[k] = (pv as Dictionary).duplicate(true)
		elif pv is Array:
			out[k] = (pv as Array).duplicate(true)
		else:
			out[k] = pv
	return out


static func merged_tire_domain(tire_doc: Dictionary, catalog: Dictionary = {}) -> Dictionary:
	var defaults: Dictionary = default_tire_profile(catalog).get("tires", {})
	var doc_tires: Dictionary = tire_doc.get("tires", {}) if tire_doc.get("tires", {}) is Dictionary else {}
	return {"tires": merge_dict(defaults, doc_tires)}


static func merged_tire_filter_domain(filter_doc: Dictionary, catalog: Dictionary = {}) -> Dictionary:
	var defaults: Dictionary = default_tire_profile(catalog).get("tire_filters", {})
	var doc_filters: Dictionary = filter_doc.get("tire_filters", {}) if filter_doc.get("tire_filters", {}) is Dictionary else {}
	return {"tire_filters": merge_dict(defaults, doc_filters)}


static func compound_ids(catalog: Dictionary) -> Array:
	return ((catalog.get("compounds", {}) as Dictionary).keys())


static func get_compound(catalog: Dictionary, compound_id: String) -> Dictionary:
	var c: Dictionary = ((catalog.get("compounds", {}) as Dictionary).get(compound_id, {}) as Dictionary)
	return (c as Dictionary).duplicate(true)


static func compound_label(
	compound_id: String,
	short: bool = false,
	label_overrides: Dictionary = {},
	catalog: Dictionary = {},
) -> String:
	var ov: Variant = label_overrides.get(compound_id, null)
	if ov is Dictionary:
		var key := "short_label" if short else "label"
		var text := str((ov as Dictionary).get(key, (ov as Dictionary).get("label", ""))).strip_edges()
		if not text.is_empty():
			var loc_ov := _I18n.t("tires.overrides." + text.to_lower(), {}, "")
			if not loc_ov.is_empty():
				return loc_ov.to_upper() if short else loc_ov
			return text
	elif ov is String and not str(ov).strip_edges().is_empty():
		var text := str(ov).strip_edges()
		var loc_ov := _I18n.t("tires.overrides." + text.to_lower(), {}, "")
		if not loc_ov.is_empty():
			return loc_ov.to_upper() if short else loc_ov
		return text.to_upper() if short else text
	var loc_comp := _I18n.t("tires.compounds." + compound_id + ("_short" if short else ""), {}, "")
	if not loc_comp.is_empty():
		return loc_comp
	var cat := catalog if not catalog.is_empty() else load_catalog()
	var info := get_compound(cat, compound_id)
	return str(info.get("short_label" if short else "label", compound_id))


static func is_valid(compound_id: String) -> bool:
	return not compound_id.is_empty() and (load_catalog().get("compounds", {}) as Dictionary).has(compound_id)


static func validated_id(compound_id: String) -> String:
	return compound_id if is_valid(compound_id) else ""


static func event_rules_for_stage(stage_id: String) -> Dictionary:
	var country := stage_id.split("_stage")[0].to_lower()
	var path := (
		"res://data/competition/events/%s_rally.json"
		% country
	)
	if not FileAccess.file_exists(path):
		return {}
	var doc: Variant = JSON.parse_string(
		FileAccess.get_file_as_string(path)
	)
	if not doc is Dictionary:
		return {}
	return (
		doc.get("tire_rules", {}) as Dictionary
	).duplicate(true)


## Respuesta de compuesto/agua/nieve/temperatura del suelo (multiplicador
## único). No impone «llueve = frío» ni «sol = caliente»: es balance.
static func grip_response(compound: Dictionary, water_mm: float, snow_mm: float, tread_c: float, ground_c: float) -> Dictionary:
	var w := clampf(water_mm, 0.0, 12.0)
	var s := clampf(snow_mm, 0.0, 8.0)
	var water_loss := float(compound.get("water_grip_loss_per_mm", 0.12))
	var water_floor := float(compound.get("water_grip_floor", 0.6))
	var snow_loss := float(compound.get("snow_grip_loss_per_mm", 0.09))
	var snow_floor := float(compound.get("snow_grip_floor", 0.6))
	var water_factor := maxf(1.0 - w * water_loss, water_floor)
	var snow_factor := maxf(1.0 - s * snow_loss, snow_floor)
	# Curva de fricción según temperatura de superficie: el suelo frío/warm
	# matiza la transferencia, sin sustituir la ventana térmica del neumático.
	var ground_factor := 1.0
	if ground_c < 5.0:
		ground_factor = lerpf(0.92, 1.0, clampf((ground_c + 5.0) / 10.0, 0.0, 1.0))
	elif ground_c > 32.0:
		ground_factor = lerpf(1.0, 0.96, clampf((ground_c - 32.0) / 12.0, 0.0, 1.0))
	# Ventana térmica del compuesto sobre el tread (banda): fuera de ventana
	# pierde grip; sobretemperatura degrada (más en lluvia por dibujo).
	var opt := float(compound.get("tread_optimum_c", 50.0))
	var win := float(compound.get("tread_window_c", 40.0))
	var over := float(compound.get("overheat_tread_c", 95.0))
	var half := win * 0.5
	var thermal := 1.0
	if tread_c < opt - half:
		thermal = clampf(0.82 + 0.18 * clampf((tread_c - (opt - half - 30.0)) / 30.0, 0.0, 1.0), 0.70, 1.0)
	elif tread_c > opt + half:
		var over_loss := float(compound.get("overheat_grip_loss", 0.3))
		thermal = clampf(1.0 - over_loss * clampf((tread_c - (opt + half)) / maxf(over - (opt + half), 1.0), 0.0, 1.0), 0.65, 1.0)
	var combined := clampf(water_factor * snow_factor * ground_factor * thermal, 0.35, 1.0)
	return {
		"water_factor": water_factor,
		"snow_factor": snow_factor,
		"ground_factor": ground_factor,
		"thermal_factor": thermal,
		"combined": combined,
		"is_wet": w >= 0.4,
		"is_snow": s >= 0.3,
	}


## Objetivos térmicos del compuesto (banda y carcasa) para el reinicio tras
## montar neumáticos al inicio de cada stage. Arrancan ligeramente por debajo
## del borde inferior de la ventana óptima (sin bajar de la temperatura ambiente)
## para que haya que calentarlos en los primeros metros. Con policy
## "environment_weighted" se ponderan además hacia el ambiente de la zona.
static func start_temperatures(
	compound: Dictionary,
	environment_c: float = 25.0,
	policy: String = "selected_compound_optimum",
) -> Dictionary:
	var tread_opt := float(compound.get("tread_optimum_c", 50.0))
	var tread_half := float(compound.get("tread_window_c", 40.0)) * 0.5
	var carcass_opt := float(compound.get("carcass_optimum_c", 60.0))
	var carcass_half := float(compound.get("carcass_window_c", 40.0)) * 0.5
	var cold_margin := maxf(float(compound.get("start_below_optimum_margin_c", 6.0)), 0.0)
	var tread := maxf(tread_opt - tread_half - cold_margin, environment_c)
	var carcass := maxf(carcass_opt - carcass_half - cold_margin, environment_c)
	if policy == "environment_weighted":
		tread = lerpf(environment_c, tread, 0.4)
		carcass = lerpf(environment_c, carcass, 0.4)
	return {"tread_c": tread, "carcass_c": carcass, "gas_c": carcass, "surface_c": tread}
