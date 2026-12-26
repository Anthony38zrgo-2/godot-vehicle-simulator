extends RefCounted

const IO := preload("res://scripts/ui/services/tire_tuner_catalog_service.gd")
const Catalog := preload("res://scripts/rally/rally_differential_catalog.gd")
const SCHEMA := "res://data/vehicles/differential_tuner_schema.json"
var specs: Array = IO.read_json_dict(SCHEMA).get("parameters", [])
var source := ""
var folder := ""
var profile := ""
var original := {}
var draft := {}
var routes := {}
var historic := false
var history: Array = []


func load_vehicle(sim: FordRallyVehicleSimulation) -> String:
	routes.clear()
	history.clear()
	source = sim.powertrain_source_path
	profile = sim.active_differential_profile()
	historic = Catalog.differential_mode() == Catalog.MODE_HISTORIC
	folder = source.get_base_dir().path_join("backups/differential/")
	original = IO.read_json_dict(source)
	if specs.is_empty() or not original.get("powertrain") is Dictionary:
		return "No se pudo leer el perfil o el esquema LSD."
	var check := validate(sim, original)
	if not check.ok:
		return check.error
	var split: float = check.values.front_torque_split
	if split != sim.powertrain_model.front_torque_split:
		return "La transmisión cambió. Reinicia la sesión."
	for axle in ["front", "rear"]:
		if (axle == "front" and split <= 0) or (axle == "rear" and split >= 1):
			continue
		var key: String = "differential_" + axle
		if not original.powertrain.has(key):
			key = "differential"
		if not original.powertrain.get(key) is Dictionary:
			routes.clear()
			return "Falta el bloque de diferencial."
		routes[axle] = key
	draft = blocks(original)
	history = IO.read_json_dict(folder + "history.json").get("entries", [])
	return ""


func blocks(doc: Dictionary) -> Dictionary:
	var result := {}
	for key in routes.values():
		result[key] = doc.powertrain[key].duplicate(true)
	return result


func validate(sim: FordRallyVehicleSimulation, doc: Dictionary) -> Dictionary:
	var domains := sim.domains.duplicate()
	domains.powertrain = doc
	return VehiclePowertrainModel.validate_powertrain_config(domains)


func candidate() -> Dictionary:
	var doc := original.duplicate(true)
	doc.powertrain.merge(draft, true)
	return doc


func preset(axle: String, id: String, base: Dictionary) -> Dictionary:
	var resolved := Catalog.resolve(profile, id, {"power": base.power_ratio, "coast": base.coast_ratio})
	if not resolved.ok:
		return {}
	var block: Dictionary = original.powertrain[routes[axle]].duplicate(true)
	block.merge({
		"type": resolved.type, "preset_id": id, "preload_nm": resolved.preload_nm,
		"clutches": float(resolved.active_friction_surfaces),
		"power_ramp_angle_deg": resolved.power_ramp_deg, "coast_ramp_angle_deg": resolved.coast_ramp_deg,
		"clutch_friction_coefficient": resolved.friction_mu_power,
		"coast_friction_coefficient": resolved.friction_mu_coast
	}, true)
	return block


func snapshot(label: String, baseline := false) -> bool:
	var file := "%s-%d.json" % [Time.get_datetime_string_from_system().replace(":", "-"), Time.get_ticks_usec()]
	if baseline:
		file = "baseline.json"
	if not (baseline and FileAccess.file_exists(folder + file)) and not IO.write_json_dict(folder + file, {"source": source, "blocks": blocks(original)}):
		return false
	var entries := history.duplicate()
	entries.push_front({"file": file, "label": Time.get_datetime_string_from_system(false, true) + " · " + label})
	if entries.size() > IO.MAX_HISTORY_ENTRIES:
		var last := entries.size() - 1
		entries.remove_at(last - 1 if entries[last].file == "baseline.json" else last)
	if not IO.write_json_dict(folder + "history.json", {"entries": entries}):
		return false
	history = entries
	return true


func load_snapshot(index: int) -> bool:
	if index < 0 or index >= history.size():
		return false
	var data := IO.read_json_dict(folder + str(history[index].file).get_file())
	if data.get("source") != source or not data.get("blocks") is Dictionary or data.blocks.size() != routes.size():
		return false
	for key in routes.values():
		if not data.blocks.get(key) is Dictionary:
			return false
	draft = data.blocks
	return true


func save(sim: FordRallyVehicleSimulation) -> String:
	if sim == null or sim.powertrain_source_path != source or routes.is_empty():
		return "Cambió el vehículo activo."
	if historic != (Catalog.differential_mode() == Catalog.MODE_HISTORIC):
		return "Cambió el modo del diferencial. Recarga el perfil."
	if original != IO.read_json_dict(source):
		return "Archivo modificado externamente. Descarta y vuelve a cargar."
	var doc := candidate()
	var check := validate(sim, doc)
	if not check.ok:
		return check.error
	var previous := validate(sim, original)
	var changes := PackedStringArray()
	for axle: String in routes:
		var key: String = routes[axle]
		var block: Dictionary = draft[key]
		var old: Dictionary = original.powertrain[key]
		if old == block:
			continue
		if historic and block.get("type") != "open":
			var expected := preset(axle, str(block.get("preset_id", "")), previous.values[axle + "_differential"])
			if block != expected:
				return "Selecciona un preset histórico válido para este vehículo."
		for spec in specs:
			if block.get("type") != "open" and block.has(spec.id) and block[spec.id] != old.get(spec.id) and not historic:
				var n := float(block[spec.id])
				if n < spec.min or n > spec.max or (spec.id == "clutches" and n != floor(n)):
					return "Fuera de rango: " + str(spec.label)
		var keys := old.duplicate()
		keys.merge(block)
		for field in keys:
			if old.get(field) != block.get(field):
				changes.append("%s %s: %s → %s" % [axle, field, old.get(field, "auto"), block.get(field, "auto")])
	if changes.is_empty():
		return "Sin cambios en el perfil."
	if history.is_empty() and not snapshot("Inicial", true):
		return "No se pudo crear el respaldo inicial."
	if not snapshot(", ".join(changes)):
		return "No se pudo registrar el respaldo."
	if IO.read_json_dict(source) != original or not IO.write_json_dict(source, doc):
		return "No se pudo actualizar el archivo. Comprueba la versión en disco."
	sim.apply_differential_calibration(draft, check.values)
	return ""
