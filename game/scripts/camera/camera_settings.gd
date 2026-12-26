extends Node

signal changed

const CONFIG := "res://data/camera_settings.json"
const SAVE := "user://camera_settings.json"
const BASE_CHASE_DISTANCE_M := 6.2
const BASE_CHASE_CLOSE_DISTANCE_M := 4.0

var schema: Dictionary = {}
var cameras: Dictionary = {}
var values: Dictionary = {}
var min_chase_separation_m: float = 0.5
var path := SAVE


func _ready() -> void:
	process_mode = PROCESS_MODE_ALWAYS
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(CONFIG))
	if parsed is Dictionary:
		schema = parsed
		cameras = parsed.get("cameras", {})
		min_chase_separation_m = maxf(float(parsed.get("min_chase_separation_m", 0.5)), 0.1)
	reload_settings()


func reload_settings() -> void:
	var saved: Variant = {}
	if FileAccess.file_exists(path):
		saved = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not (saved is Dictionary) or int(saved.get("schema_version", 0)) != 1 or not (saved.get("cameras") is Dictionary):
		saved = {}
	_load_values(saved.get("cameras", {}))
	changed.emit()


func _load_values(raw: Dictionary) -> void:
	values.clear()
	for cam_id: String in cameras:
		var cam_saved: Dictionary = raw.get(cam_id, {}) if raw.get(cam_id) is Dictionary else {}
		var params: Dictionary = cameras[cam_id].get("params", {})
		var cam_values := {}
		for param_id: String in params:
			var spec: Dictionary = params[param_id]
			cam_values[param_id] = _sanitize(spec, cam_saved.get(param_id, spec.default))
		values[cam_id] = cam_values
	_enforce_invariants()


func _sanitize(spec: Dictionary, raw: Variant) -> float:
	var fallback := float(spec.get("default", 0.0))
	if not (raw is float or raw is int):
		return fallback
	var v := float(raw)
	if not is_finite(v):
		return fallback
	var lo := float(spec.get("min", fallback))
	var hi := float(spec.get("max", fallback))
	var step := float(spec.get("step", 0.0))
	v = clampf(v, lo, hi)
	if step > 0.0:
		v = snappedf(v, step)
		v = clampf(v, lo, hi)
	return v


func _enforce_invariants() -> void:
	if not (values.has("chase") and values.has("chase_close")):
		return
	var d_chase := BASE_CHASE_DISTANCE_M + float(values.chase.get("distance_offset_m", 0.0))
	var d_close := BASE_CHASE_CLOSE_DISTANCE_M + float(values.chase_close.get("distance_offset_m", 0.0))
	if d_chase < d_close + min_chase_separation_m:
		var spec: Dictionary = cameras.chase_close.params.distance_offset_m
		var max_close_offset := (d_chase - min_chase_separation_m) - BASE_CHASE_CLOSE_DISTANCE_M
		values.chase_close["distance_offset_m"] = _sanitize(spec, max_close_offset)


func get_value(cam_id: String, param_id: String) -> float:
	if values.has(cam_id) and values[cam_id].has(param_id):
		return float(values[cam_id][param_id])
	if cameras.has(cam_id) and cameras[cam_id].params.has(param_id):
		return float(cameras[cam_id].params[param_id].default)
	return 0.0


func get_spec(cam_id: String, param_id: String) -> Dictionary:
	if cameras.has(cam_id) and cameras[cam_id].params.has(param_id):
		return cameras[cam_id].params[param_id]
	return {}


func is_camera_default(cam_id: String) -> bool:
	if not cameras.has(cam_id):
		return true
	var params: Dictionary = cameras[cam_id].params
	for param_id: String in params:
		if not is_equal_approx(get_value(cam_id, param_id), float(params[param_id].default)):
			return false
	return true


func set_value(cam_id: String, param_id: String, value: float) -> bool:
	if not (cameras.has(cam_id) and cameras[cam_id].params.has(param_id)):
		return false
	if not values.has(cam_id):
		values[cam_id] = {}
	values[cam_id][param_id] = _sanitize(cameras[cam_id].params[param_id], value)
	_enforce_invariants()
	changed.emit()
	return _save()


func reset_camera(cam_id: String) -> bool:
	if not cameras.has(cam_id):
		return false
	var params: Dictionary = cameras[cam_id].params
	var cam_values := {}
	for param_id: String in params:
		cam_values[param_id] = float(params[param_id].default)
	values[cam_id] = cam_values
	_enforce_invariants()
	changed.emit()
	return _save()


func reset_all() -> bool:
	for cam_id: String in cameras:
		var params: Dictionary = cameras[cam_id].params
		var cam_values := {}
		for param_id: String in params:
			cam_values[param_id] = float(params[param_id].default)
		values[cam_id] = cam_values
	_enforce_invariants()
	changed.emit()
	return _save()


func format_value(cam_id: String, param_id: String, v: float) -> String:
	var spec := get_spec(cam_id, param_id)
	var unit := str(spec.get("unit", ""))
	var step := float(spec.get("step", 1.0))
	var signed := bool(spec.get("signed", false))
	var decimals := 0
	if step < 0.05:
		decimals = 2
	elif step < 0.99:
		decimals = 1
	var fmt := ("%+." if signed else "%.") + str(decimals) + "f"
	var num := fmt % v
	if signed and is_equal_approx(v, 0.0):
		num = ("0" if decimals == 0 else ("0." + "0".repeat(decimals)))
	return (num + " " + unit) if unit == "m" else (num + unit)


func _save() -> bool:
	var payload := {"schema_version": 1, "cameras": values}
	var file := FileAccess.open(path + ".tmp", FileAccess.WRITE)
	if file == null:
		return false
	var ok := file.store_string(JSON.stringify(payload, "  "))
	file.close()
	return ok and DirAccess.rename_absolute(path + ".tmp", path) == OK
