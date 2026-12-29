class_name RallySetupCatalog
extends RefCounted

const _I18n := preload("res://scripts/ui/services/ui_localization_service.gd")

const PRESSURE_MIN := 100.0
const PRESSURE_MAX := 200.0
const RAD_TO_DEG := 180.0 / PI
const ANGLE_STEP := PI / 1800.0
const POSITION_LABELS := ["Rígida", "Semi-rígida", "Equilibrada", "Semi-blanda", "Blanda"]
const POSITION_LABEL_KEYS := ["garage.pos.stiff", "garage.pos.semi_stiff", "garage.pos.balanced", "garage.pos.semi_soft", "garage.pos.soft"]
const SPRING_FACTORS := [1.20, 1.10, 1.0, 0.90, 0.80]
const ARB_FACTORS := [1.30, 1.15, 1.0, 0.85, 0.70]
const DIFFERENTIAL_PREFIX := "powertrain.differential."
const DIFFERENTIAL_PRESET_PATH := DIFFERENTIAL_PREFIX + "preset_id"
const LSD_PRESET_PATH := "garage.lsd_preset"
const PRELOAD_PATH := DIFFERENTIAL_PREFIX + "preload_nm"
const DEFAULT_PRELOAD_NM := 15.0
const POWER_RAMP_PATH := DIFFERENTIAL_PREFIX + "power_ramp_angle_deg"
const COAST_RAMP_PATH := DIFFERENTIAL_PREFIX + "coast_ramp_angle_deg"
# Saved setup IDs are the one-based positions in this list. Zero is manual.
const LSD_PRESETS := [
	["@garage.lsd_presets.balanced_name", 50, 50, "@garage.lsd_presets.balanced_desc"],
	["@garage.lsd_presets.traction_name", 30, 70, "@garage.lsd_presets.traction_desc"],
	["@garage.lsd_presets.agile_entry_name", 50, 85, "@garage.lsd_presets.agile_entry_desc"],
	["@garage.lsd_presets.stable_entry_name", 70, 30, "@garage.lsd_presets.stable_entry_desc"],
	["@garage.lsd_presets.soft_lock_name", 75, 75, "@garage.lsd_presets.soft_lock_desc"],
]
const MINIMUM_COOLING_OPENING := 0.03

# Independent settings inherit the combined preset unless explicitly overridden.
const AXLE_FIELDS := [
	"garage.rear_height", "garage.rear_spring", "garage.rear_bump", "garage.rear_rebound",
	"garage.front_height", "garage.front_spring", "garage.front_bump", "garage.front_rebound",
]


static func suspension_level(values: Dictionary, path: String) -> float:
	return float(values.get(path, values.get("garage.suspension", 3.0)))


static func select_suspension(values: Dictionary, level: float) -> void:
	values["garage.suspension"] = level
	for path in AXLE_FIELDS:
		values.erase(path)


static func custom_suspension(values: Dictionary) -> bool:
	return AXLE_FIELDS.any(func(path): return values.has(path))


const FIELDS: Array[Dictionary] = [
	{"path": "garage.suspension", "min": 1, "max": 5, "step": 1, "suffix": "", "scale": 1, "digits": 0},
	{"path": "garage.rear_height", "min": 1, "max": 5, "step": 1, "suffix": "", "scale": 1, "digits": 0},
	{"path": "garage.rear_spring", "min": 1, "max": 5, "step": 1, "suffix": "", "scale": 1, "digits": 0},
	{"path": "garage.rear_bump", "min": 1, "max": 5, "step": 1, "suffix": "", "scale": 1, "digits": 0},
	{"path": "garage.rear_rebound", "min": 1, "max": 5, "step": 1, "suffix": "", "scale": 1, "digits": 0},
	{"path": "garage.front_height", "min": 1, "max": 5, "step": 1, "suffix": "", "scale": 1, "digits": 0},
	{"path": "garage.front_spring", "min": 1, "max": 5, "step": 1, "suffix": "", "scale": 1, "digits": 0},
	{"path": "garage.front_bump", "min": 1, "max": 5, "step": 1, "suffix": "", "scale": 1, "digits": 0},
	{"path": "garage.front_rebound", "min": 1, "max": 5, "step": 1, "suffix": "", "scale": 1, "digits": 0},
	{"path": "garage.front_arb", "min": 1, "max": 5, "step": 1, "suffix": "", "scale": 1, "digits": 0},
	{"path": "garage.rear_arb", "min": 1, "max": 5, "step": 1, "suffix": "", "scale": 1, "digits": 0},
	{"path": "suspension.front.camber", "min": -40.0 * ANGLE_STEP, "max": 0, "step": ANGLE_STEP, "suffix": "°", "scale": RAD_TO_DEG, "digits": 1},
	{"path": "suspension.rear.camber", "min": -40.0 * ANGLE_STEP, "max": 0, "step": ANGLE_STEP, "suffix": "°", "scale": RAD_TO_DEG, "digits": 1},
	{"path": "suspension.front.toe", "min": -10.0 * ANGLE_STEP, "max": 10.0 * ANGLE_STEP, "step": ANGLE_STEP, "suffix": "°", "scale": RAD_TO_DEG, "digits": 1},
	{"path": "suspension.rear.toe", "min": -10.0 * ANGLE_STEP, "max": 10.0 * ANGLE_STEP, "step": ANGLE_STEP, "suffix": "°", "scale": RAD_TO_DEG, "digits": 1},
	{"path": "garage.front_pressure", "min": PRESSURE_MIN, "max": PRESSURE_MAX, "step": 1, "suffix": " kPa", "scale": 1, "digits": 0},
	{"path": "garage.rear_pressure", "min": PRESSURE_MIN, "max": PRESSURE_MAX, "step": 1, "suffix": " kPa", "scale": 1, "digits": 0},
	{"path": "powertrain.max_rpm", "min": 0, "max": 10000, "step": 50, "suffix": " rpm", "scale": 1, "digits": 0},
	{"path": "garage.cooling", "min": -1, "max": 4, "step": 1, "suffix": "", "scale": 1, "digits": 0},
	{"path": "garage.front_brake_duct", "min": 0, "max": 3, "step": 1, "suffix": "", "scale": 1, "digits": 0},
	{"path": "garage.rear_brake_duct", "min": 0, "max": 3, "step": 1, "suffix": "", "scale": 1, "digits": 0},
	{"path": "garage.lsd", "min": 0, "max": 1, "step": 1, "suffix": "", "scale": 1, "digits": 0},
	{"path": LSD_PRESET_PATH, "min": 0, "max": 5, "step": 1, "suffix": "", "scale": 1, "digits": 0},
	{"path": "powertrain.differential.clutches", "min": 2, "max": 6, "step": 2, "suffix": "", "scale": 1, "digits": 0},
	{"path": PRELOAD_PATH, "min": 0, "max": 100, "step": 5, "suffix": " Nm", "scale": 1, "digits": 0},
	{"path": POWER_RAMP_PATH, "min": 30, "max": 90, "step": 5, "suffix": "°", "scale": 1, "digits": 0},
	{"path": COAST_RAMP_PATH, "min": 30, "max": 90, "step": 5, "suffix": "°", "scale": 1, "digits": 0},
	{"page": 1, "label": "@garage.catalog.brake_force", "path": "garage.brake_force_step", "min": 16, "max": 20, "step": 1, "group": "@garage.catalog.group_brakes"},
	{"page": 1, "label": "@garage.catalog.brake_bias", "path": "garage.brake_balance_position", "min": 0, "max": 0, "step": 1, "group": "@garage.catalog.group_brakes"},
	{"page": 2, "label": "@garage.catalog.final_drive", "path": "powertrain.final_drive", "min": 2.0, "max": 6.0, "step": 0.01, "suffix": "", "scale": 1.0, "digits": 2, "group": "@garage.catalog.group_drivetrain"},
	{"page": 3, "label": "@garage.catalog.fuel_initial", "path": "fuel.initial_kg", "min": 5.0, "max": 55.0, "step": 0.5, "suffix": " kg", "scale": 1.0, "digits": 1, "group": "@garage.catalog.group_strategy", "default": 25.0},
]


static func position_label(idx: int) -> String:
	return _I18n.t(POSITION_LABEL_KEYS[clampi(idx, 0, POSITION_LABEL_KEYS.size() - 1)])


static func lsd_preset_name(preset_index: int) -> String:
	var preset: Array = LSD_PRESETS[clampi(preset_index, 0, LSD_PRESETS.size() - 1)]
	return _I18n.resolve_text(preset[0])


static func lsd_preset_description(preset_index: int) -> String:
	var preset: Array = LSD_PRESETS[clampi(preset_index, 0, LSD_PRESETS.size() - 1)]
	return _I18n.resolve_text(preset[3])

const LEGACY_PATHS := [
	"brakes.front_brake_bias",
	"suspension.front.ride_frequency_hz",
	"suspension.rear.ride_frequency_hz",
	"suspension.front.resting_ratio",
	"suspension.rear.resting_ratio",
	"suspension.front.damping_ratio",
	"suspension.rear.damping_ratio",
	"suspension.front.bump_damp_multiplier",
	"suspension.rear.bump_damp_multiplier",
	"suspension.front.rebound_damp_multiplier",
	"suspension.rear.rebound_damp_multiplier",
	"suspension.geometry_physical.front_arb.ratio",
	"suspension.geometry_physical.rear_arb.ratio",
	"suspension.front.bump_stop_multiplier",
	"suspension.rear.bump_stop_multiplier",
	"tires.pressure.cold_kpa_gauge.FL",
	"tires.pressure.cold_kpa_gauge.FR",
	"tires.pressure.cold_kpa_gauge.RL",
	"tires.pressure.cold_kpa_gauge.RR",
	"aero.model.front_wing.incidence_deg",
	"aero.model.rear_wing.incidence_deg",
	"brakes.thermal.front_duct.opening",
	"brakes.thermal.rear_duct.opening",
	"brakes.max_brake_torque",
	"powertrain.gear_ratios.0",
	"powertrain.gear_ratios.1",
	"powertrain.gear_ratios.2",
	"powertrain.gear_ratios.3",
	"powertrain.reverse_ratio",
	"steering.max_steering_angle",
	"steering.steering_speed",
]


static func defaults(domains: Dictionary) -> Dictionary:
	var result := {
		"garage.suspension": 3.0,
		"garage.front_arb": 3.0,
		"garage.rear_arb": 3.0,
		"garage.cooling": 0.0,
		"garage.front_brake_duct": 1.0,
		"garage.rear_brake_duct": 1.0,
	}
	var powertrain: Dictionary = domains.get("powertrain", {}).get("powertrain", {})
	var differential: Dictionary = powertrain.get("differential", {})
	var open := str(differential.get("type", "clutch_lsd")) == "open"
	result["garage.lsd"] = 0.0 if open else 1.0
	for field in FIELDS:
		var path: String = field.path
		if path.begins_with("garage."):
			continue
		var value: Variant = _read_segments(domains, _domain_segments(path), 0)
		if open and path == DIFFERENTIAL_PREFIX + "clutches":
			value = 4.0
		result[path] = float(value) if value is int or value is float else float(field.get("default", 0.0))
	result[LSD_PRESET_PATH] = 0.0
	if open:
		result[PRELOAD_PATH] = DEFAULT_PRELOAD_NM
		select_lsd_preset(result, 1)
	var pressures: Dictionary = domains.get("tires", {}).get("tires", {}).get("pressure", {}).get("cold_kpa_gauge", {})
	result["garage.front_pressure"] = axle_pressure(pressures, "F")
	result["garage.rear_pressure"] = axle_pressure(pressures, "R")
	return result


static func select_lsd_preset(values: Dictionary, preset_id: int) -> void:
	var preset: Array = LSD_PRESETS[preset_id - 1]
	values[LSD_PRESET_PATH] = float(preset_id)
	values[POWER_RAMP_PATH] = float(preset[1])
	values[COAST_RAMP_PATH] = float(preset[2])


static func axle_pressure(pressures: Dictionary, axle: String) -> float:
	return clampf((float(pressures.get(axle + "L", 180.0)) + float(pressures.get(axle + "R", 180.0))) * 0.5, PRESSURE_MIN, PRESSURE_MAX)


# Preserve saved mode IDs. These percentages refer to each car's stock inlet.
static func radiator_area_percent(mode: int) -> int:
	const PERCENT := [70, 100, 115, 130, 150, 175]
	return PERCENT[clampi(mode, -1, 4) + 1]


static func brake_duct_opening_for_mode(mode: int, stock_opening: float) -> float:
	match clampi(mode, 0, 3):
		0:
			return MINIMUM_COOLING_OPENING
		1:
			return stock_opening
		2:
			return clampf(maxf(stock_opening, 0.20) + 0.15, 0.35, 1.0)
		_:
			return 1.0


static func validate(values: Dictionary, design: Dictionary, stock_suspension: Dictionary, brake_model: VehicleBrakeModel = null) -> Dictionary:
	for raw_key in values:
		var key := str(raw_key)
		if key == DIFFERENTIAL_PRESET_PATH:
			continue
		if not key in LEGACY_PATHS and field_for_path(key).is_empty():
			return {"ok": false, "error": _I18n.t("garage.catalog.err_unknown_field", {"path": key})}
		var value: Variant = values[raw_key]
		if not (value is int or value is float) or not is_finite(float(value)):
			return {"ok": false, "error": _I18n.t("garage.catalog.err_invalid_number", {"path": key})}
	if not values.has("garage.suspension"):
		values = _migrate_suspension(values, stock_suspension)
	if brake_model != null and (values.has("brakes.front_brake_bias") or values.has("brakes.max_brake_torque")):
		var migrated := brake_model.migrate_service(values)
		values = values.duplicate()
		if not values.has("garage.brake_force_step"):
			values["garage.brake_force_step"] = migrated.x
		if not values.has("garage.brake_balance_position"):
			values["garage.brake_balance_position"] = migrated.y
	var balance_max := brake_model.balance_knees.size() - 1 if brake_model != null else 0
	var result := design.duplicate()
	var has_old_preset := values.has(DIFFERENTIAL_PRESET_PATH)
	for field in FIELDS:
		var path: String = field.path
		if not values.has(path) or (has_old_preset and path.begins_with(DIFFERENTIAL_PREFIX)):
			continue
		result[path] = clamp_field(field_for_vehicle(path, design, balance_max), float(values[path]), design)
	var common := suspension_level(result, AXLE_FIELDS[0])
	var uniform := true
	for path in AXLE_FIELDS:
		var level := suspension_level(result, path)
		if level != common:
			uniform = false
		if level == result["garage.suspension"]:
			result.erase(path)
	if uniform:
		select_suspension(result, common)
	var preset_id := int(result.get(LSD_PRESET_PATH, 0))
	if preset_id > 0:
		var preset: Array = LSD_PRESETS[preset_id - 1]
		if not is_equal_approx(result[POWER_RAMP_PATH], float(preset[1])) or not is_equal_approx(result[COAST_RAMP_PATH], float(preset[2])):
			result[LSD_PRESET_PATH] = 0.0
	for axle in ["front", "rear"]:
		var path: String = "garage." + axle + "_pressure"
		var prefix := "tires.pressure.cold_kpa_gauge." + ("F" if axle == "front" else "R")
		if not values.has(path) and values.has(prefix + "L") and values.has(prefix + "R"):
			result[path] = clampf((float(values[prefix + "L"]) + float(values[prefix + "R"])) * 0.5, PRESSURE_MIN, PRESSURE_MAX)
	return {"ok": true, "values": result}


static func _migrate_suspension(values: Dictionary, stock: Dictionary) -> Dictionary:
	var migrated := values.duplicate()
	var spring_sum := 0.0
	var spring_count := 0
	var height_sum := 0.0
	var height_count := 0
	for axle in ["front", "rear"]:
		var tune: Dictionary = stock.get(axle, {})
		var frequency_path: String = "suspension." + axle + ".ride_frequency_hz"
		var frequency := maxf(float(tune.get("ride_frequency_hz", 1.0)), 0.01)
		var spring_factor := pow(float(values.get(frequency_path, frequency)) / frequency, 2.0)
		if values.has(frequency_path):
			spring_sum += spring_factor
			spring_count += 1
		var height_path: String = "suspension." + axle + ".resting_ratio"
		if values.has(height_path):
			height_sum += (float(tune.get("resting_ratio", 0.35)) - float(values[height_path])) * float(tune.get("spring_length", 0.3))
			height_count += 1
		var ratio_path: String = "suspension.geometry_physical." + axle + "_arb.ratio"
		var ratio := float(stock.get("geometry_physical", {}).get(axle + "_arb", {}).get("ratio", 0.0))
		var position_path: String = "garage." + axle + "_arb"
		if not values.has(position_path) and values.has(ratio_path):
			var factors := ARB_FACTORS if ratio > 0.0 else [0.10, 0.05, 0.0, 0.0, 0.0]
			var target := float(values[ratio_path]) * spring_factor
			migrated[position_path] = _nearest_position(factors, target / ratio if ratio > 0.0 else target)
	if not values.has("garage.suspension"):
		var spring_position := _nearest_position(SPRING_FACTORS, spring_sum / spring_count) if spring_count > 0 else 3.0
		if spring_position == 3.0 and height_count > 0:
			spring_position = clampf(3.0 + roundf(height_sum / height_count / 0.006), 1.0, 5.0)
		migrated["garage.suspension"] = spring_position
	return migrated


static func _nearest_position(factors: Array, target: float) -> float:
	var closest := 2
	for i in factors.size():
		if absf(float(factors[i]) - target) < absf(float(factors[closest]) - target):
			closest = i
	return float(closest + 1)


static func apply(domains: Dictionary, values: Dictionary) -> void:
	for path in values:
		if path.begins_with("garage.") or path == "powertrain.max_rpm" or path.begins_with(DIFFERENTIAL_PREFIX):
			continue
		_write_segments(domains, _domain_segments(path), 0, float(values[path]))


static func apply_pressures(domains: Dictionary, values: Dictionary) -> void:
	var tires: Dictionary = domains["tires"]["tires"]
	var pressure: Dictionary = tires.get("pressure", {})
	pressure["cold_kpa_gauge"] = {
		"FL": values["garage.front_pressure"], "FR": values["garage.front_pressure"],
		"RL": values["garage.rear_pressure"], "RR": values["garage.rear_pressure"],
	}
	tires["pressure"] = pressure


static func field_for_path(path: String) -> Dictionary:
	for field in FIELDS:
		if str(field.path) == path:
			return field
	return {}


static func field_for_vehicle(path: String, design: Dictionary, balance_max: int = 0) -> Dictionary:
	var field := field_for_path(path)
	if path == "powertrain.max_rpm" and design.has(path):
		field = field.duplicate()
		field.max = float(design[path])
		field.min = float(field.max) - floorf(float(field.max) * 0.10 / 50.0) * 50.0
	if path == "garage.brake_balance_position":
		field = field.duplicate()
		field.max = float(balance_max)
	return field


static func clamp_field(field: Dictionary, value: float, design: Dictionary) -> float:
	if is_equal_approx(value, float(design.get(field.path, INF))):
		return value
	var minimum := float(field.min)
	var maximum := float(field.max)
	return clampf(minimum + snappedf(clampf(value, minimum, maximum) - minimum, float(field.step)), minimum, maximum)


static func _domain_segments(path: String) -> PackedStringArray:
	var split := path.split(".")
	var domain_name := str(split[0])
	var source_domain := "aerodynamics" if domain_name == "aero" else domain_name
	var result := PackedStringArray([source_domain, domain_name])
	for index in range(1, split.size()):
		result.append(split[index])
	return result


static func _read_segments(node: Variant, segments: PackedStringArray, index: int) -> Variant:
	if index >= segments.size() or node == null:
		return null
	var segment: String = segments[index]
	if node is Dictionary:
		var dict: Dictionary = node
		if not dict.has(segment):
			return null
		return dict[segment] if index == segments.size() - 1 else _read_segments(dict[segment], segments, index + 1)
	elif node is Array:
		var arr: Array = node
		var idx := segment.to_int()
		if idx < 0 or idx >= arr.size():
			return null
		return arr[idx] if index == segments.size() - 1 else _read_segments(arr[idx], segments, index + 1)
	return null


static func _write_segments(node: Variant, segments: PackedStringArray, index: int, value: float) -> void:
	if index >= segments.size() or node == null:
		return
	var segment: String = segments[index]
	if node is Dictionary:
		var dict: Dictionary = node
		if index == segments.size() - 1:
			dict[segment] = value
			return
		var child: Variant = dict.get(segment, null)
		if child == null:
			var next_is_int := (index + 1 < segments.size()) and segments[index + 1].is_valid_int()
			child = [] if next_is_int else {}
			dict[segment] = child
		_write_segments(child, segments, index + 1, value)
		dict[segment] = child
	elif node is Array:
		var arr: Array = node
		var idx := segment.to_int()
		while arr.size() <= idx:
			arr.append(0.0)
		if index == segments.size() - 1:
			arr[idx] = value
			return
		_write_segments(arr[idx], segments, index + 1, value)
