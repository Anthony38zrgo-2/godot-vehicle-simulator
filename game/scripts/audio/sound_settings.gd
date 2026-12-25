extends Node

const CONFIG := "res://data/audio_settings.json"
const SAVE := "user://audio_settings.json"
var channels: Dictionary
var presets: Dictionary
var levels := {}
var preset := "original"
var camera := 1
var path := SAVE


func _ready() -> void:
	process_mode = PROCESS_MODE_ALWAYS
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(CONFIG))
	channels = data.channels
	presets = data.presets
	for id in channels:
		var bus: String = channels[id].bus
		if AudioServer.get_bus_index(bus) < 0:
			var index := AudioServer.bus_count
			AudioServer.add_bus()
			AudioServer.set_bus_name(index, bus)
			AudioServer.set_bus_send(index, "Vehicle" if bus.begins_with("Mix_") else "Master")
	reload_settings()


func reload_settings() -> void:
	var saved: Variant = {}
	if FileAccess.file_exists(path):
		saved = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not saved is Dictionary or saved.get("schema_version") != 1 or not saved.get("levels") is Dictionary:
		saved = {}
	preset = str(saved.get("preset", "original"))
	if not presets.has(preset):
		preset = "custom"
	_load_levels(saved.get("levels", {}))


func _load_levels(values: Dictionary) -> void:
	for id in channels:
		var value: Variant = values.get(id, 100)
		var pair: Array = value if value is Array else [value, value]
		for i in (2 if channels[id].vehicle else 1):
			var v: Variant = pair[i] if i < pair.size() else 100
			levels[slot(id, i)] = clampi(int(v), 0, 100) if v is float or v is int else 100
		_apply(id)


func slot(id: String, column: int) -> String:
	return id + ("_bonnet" if column == 0 else "_chase") if channels[id].vehicle else id


func set_camera(onboard: bool) -> void:
	camera = 0 if onboard else 1
	for id in channels:
		if channels[id].vehicle:
			_apply(id)


func _apply(id: String) -> void:
	var index := AudioServer.get_bus_index(channels[id].bus)
	var value: int = levels[slot(id, camera)]
	AudioServer.set_bus_mute(index, value == 0)
	AudioServer.set_bus_volume_db(index, linear_to_db(maxf(0.001, value / 100.0)))


func change(id: String, column: int, value: int) -> bool:
	levels[slot(id, column)] = clampi(value, 0, 100)
	preset = "custom"
	_apply(id)
	return _save()


func select_preset(id: String) -> bool:
	if not presets.has(id):
		return false
	preset = id
	_load_levels(presets[id])
	return _save()


func _save() -> bool:
	var values := {}
	for id in channels:
		values[id] = [levels[slot(id, 0)], levels[slot(id, 1)]] if channels[id].vehicle else levels[id]
	var file := FileAccess.open(path + ".tmp", FileAccess.WRITE)
	if file == null:
		return false
	var ok := file.store_string(JSON.stringify({"schema_version": 1, "preset": preset, "levels": values}, "  "))
	file.close()
	return ok and DirAccess.rename_absolute(path + ".tmp", path) == OK
