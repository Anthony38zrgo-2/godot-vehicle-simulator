class_name UILocalizationService
extends RefCounted
## Data-driven UI localization service (ESP default / ENG) backed by JSON dictionaries
## under res://data/ui/i18n/ and persisted in user://ui_settings.json.

const I18N_DIR := "res://data/ui/i18n/"
const SETTINGS_PATH := "user://ui_settings.json"
const DEFAULT_LOCALE := "es"
const SUPPORTED_LOCALES: Array[Dictionary] = [
	{"id": "es", "code": "ESP", "label": "ESP"},
	{"id": "en", "code": "ENG", "label": "ENG"},
]

static var _loaded := false
static var _current_locale: String = DEFAULT_LOCALE
static var _catalogs: Dictionary = {}
static var _listeners: Array[Callable] = []


static func _ensure_loaded(read_disk_settings: bool = true) -> void:
	if _loaded:
		return
	_loaded = true
	for entry in SUPPORTED_LOCALES:
		var code := str(entry["id"])
		var path := I18N_DIR + code + ".json"
		if FileAccess.file_exists(path):
			var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
			if parsed is Dictionary:
				_catalogs[code] = parsed as Dictionary
			else:
				push_error("UILocalizationService: invalid JSON at %s" % path)
		else:
			push_error("UILocalizationService: missing i18n JSON at %s" % path)
	if read_disk_settings:
		_load_settings()


static func reload() -> void:
	_loaded = false
	_catalogs.clear()
	_ensure_loaded(true)


static func _load_settings() -> void:
	if not FileAccess.file_exists(SETTINGS_PATH):
		_current_locale = DEFAULT_LOCALE
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(SETTINGS_PATH))
	if parsed is Dictionary:
		var saved: String = str((parsed as Dictionary).get("locale", DEFAULT_LOCALE)).to_lower()
		if is_supported_locale(saved):
			_current_locale = saved
		else:
			_current_locale = DEFAULT_LOCALE
	else:
		_current_locale = DEFAULT_LOCALE


static func _save_settings() -> void:
	var doc := {
		"schema_version": 1,
		"locale": _current_locale,
	}
	var f := FileAccess.open(SETTINGS_PATH, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(doc, "  "))
		f.close()


static func is_supported_locale(locale_code: String) -> bool:
	var c := locale_code.strip_edges().to_lower()
	for entry in SUPPORTED_LOCALES:
		if str(entry["id"]) == c:
			return true
	return false


static func get_supported_locales() -> Array[Dictionary]:
	return SUPPORTED_LOCALES.duplicate(true)


static func get_locale() -> String:
	_ensure_loaded()
	return _current_locale


static func get_locale_code() -> String:
	_ensure_loaded()
	for entry in SUPPORTED_LOCALES:
		if str(entry["id"]) == _current_locale:
			return str(entry["code"])
	return "ESP"


static func set_locale(locale_code: String, persist: bool = true) -> bool:
	_ensure_loaded()
	var normalized := locale_code.strip_edges().to_lower()
	if normalized == "esp":
		normalized = "es"
	elif normalized == "eng":
		normalized = "en"
	if not is_supported_locale(normalized):
		push_warning("UILocalizationService: unsupported locale '%s'" % locale_code)
		return false
	var changed := (_current_locale != normalized)
	_current_locale = normalized
	if persist:
		_save_settings()
	if changed:
		_notify_listeners()
	return true


static func subscribe(cb: Callable) -> void:
	if not cb.is_valid():
		return
	for existing in _listeners:
		if existing == cb:
			return
	_listeners.append(cb)


static func unsubscribe(cb: Callable) -> void:
	_listeners.erase(cb)


static func _notify_listeners() -> void:
	var alive: Array[Callable] = []
	for cb in _listeners:
		if cb.is_valid():
			alive.append(cb)
	_listeners = alive
	for cb in _listeners:
		cb.call(_current_locale)


static func t(key: String, params: Dictionary = {}, fallback: String = "") -> String:
	_ensure_loaded()
	var val: Variant = _lookup_key(_catalogs.get(_current_locale, {}), key)
	if val == null and _current_locale != DEFAULT_LOCALE:
		val = _lookup_key(_catalogs.get(DEFAULT_LOCALE, {}), key)
	var text: String = str(val) if val != null else (fallback if not fallback.is_empty() else key)
	for pk in params:
		text = text.replace("{" + str(pk) + "}", str(params[pk]))
	return text


static func resolve_text(value: Variant, fallback: String = "") -> String:
	_ensure_loaded()
	if value is Dictionary:
		var d := value as Dictionary
		if d.has(_current_locale):
			return str(d[_current_locale])
		if d.has(DEFAULT_LOCALE):
			return str(d[DEFAULT_LOCALE])
		if d.has("en"):
			return str(d["en"])
		return fallback
	if value is String:
		var s := (value as String)
		if s.begins_with("@"):
			return t(s.substr(1), {}, fallback if not fallback.is_empty() else s)
		return s
	return fallback if not fallback.is_empty() else str(value)


static func _lookup_key(dict: Variant, dotted_key: String) -> Variant:
	if not (dict is Dictionary):
		return null
	var cur: Variant = dict
	for part in dotted_key.split("."):
		if cur is Dictionary and (cur as Dictionary).has(part):
			cur = (cur as Dictionary)[part]
		else:
			return null
	return cur
