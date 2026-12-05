class_name VehicleBrakeModel
extends RefCounted

const BRAKE_TYPES_PATH := "res://data/brakes/rally_brake_types.json"

var maximum_brake_torque_nm: float = 0.0
var front_brake_bias: float = 0.5
var handbrake_torque_fraction: float = 0.0
var handbrake_rear_only: bool = true
var pedal_exponent: float = 1.32
var pedal_free_travel: float = 0.0
var proportioning_knee: float = 0.68
var proportioning_slope: float = 0.55
var balance_knees: Array = []
var force_scale := 1.0
var balance_position := 0
var stock_balance_position := 0
var service_capacity_nm := Vector2.ZERO
var smoothed_service_input: float = 0.0
var smoothed_handbrake_input: float = 0.0
var _has_axle_fitment := false
var _apply_tau_s := Vector2.ZERO
var _release_tau_s := Vector2.ZERO
var _bite_exponent := Vector2.ONE
var _axle_service := Vector2.ZERO


func configure(domains: Dictionary) -> void:
	var brakes: Dictionary = domains.get("brakes", { }).get("brakes", { })
	var powertrain: Dictionary = domains.get("powertrain", { }).get("powertrain", { })
	var aids: Dictionary = domains.get("driving_assistance", { }).get("aids", { })
	maximum_brake_torque_nm = float(brakes.get("max_brake_torque", 0.0))
	front_brake_bias = clampf(float(brakes.get("front_brake_bias", 0.5)), 0.0, 1.0)
	handbrake_torque_fraction = float(
		powertrain.get("handbrake_torque_fraction", brakes.get("handbrake_torque_fraction", 1.0))
	)
	handbrake_rear_only = bool(aids.get("handbrake_rear_only", true))
	pedal_exponent = clampf(float(brakes.get("pedal_exponent", 1.32)), 1.0, 2.2)
	pedal_free_travel = clampf(float(brakes.get("pedal_free_travel", 0.0)), 0.0, 0.2)
	proportioning_knee = clampf(float(brakes.get("proportioning_knee", 0.68)), 0.35, 1.0)
	proportioning_slope = clampf(float(brakes.get("proportioning_slope", 0.55)), 0.2, 1.0)
	var chassis: Dictionary = domains.get("chassis", {}).get("chassis", {})
	_configure_axle_fitment(brakes, str(chassis.get("vehicle_name", "vehicle")))
	var setup: Dictionary = brakes.get("setup", {})
	balance_knees = setup.get("balance_knees", [proportioning_knee])
	stock_balance_position = int(setup.get("stock_balance_position", 0))
	balance_position = stock_balance_position
	force_scale = 1.0
	service_capacity_nm = Vector2(
		float(setup.get("front_capacity_nm", maximum_brake_torque_nm * front_brake_bias)),
		float(setup.get("rear_capacity_nm", maximum_brake_torque_nm * (1.0 - front_brake_bias)))
	)
	reset()


func _configure_axle_fitment(brakes: Dictionary, vehicle_name: String) -> void:
	_has_axle_fitment = false
	if not brakes.has("fitment"):
		return
	var fitment: Variant = brakes["fitment"]
	if not fitment is Dictionary:
		push_error("%s: brake fitment must specify front and rear brake types" % vehicle_name)
		return
	var catalog: Variant = JSON.parse_string(FileAccess.get_file_as_string(BRAKE_TYPES_PATH))
	if not catalog is Dictionary or catalog.get("format_version") != 1:
		push_error("%s: could not load brake types catalog v1" % vehicle_name)
		return
	var brake_types: Dictionary = catalog.get("brake_types", {})
	var axle_bite_exponents: Dictionary = brakes.get("axle_bite_exponent", {})
	var axle_response: Dictionary = brakes.get("axle_response", {})
	for axle in 2:
		var axle_name := "front" if axle == 0 else "rear"
		var type_id := str(fitment.get(axle_name, ""))
		if not brake_types.has(type_id):
			push_error("%s: unknown %s brake type '%s'" % [vehicle_name, axle_name, type_id])
			return
		var response: Dictionary = brake_types[type_id].get("response", {})
		var axle_override: Dictionary = axle_response.get(axle_name, {})
		_apply_tau_s[axle] = maxf(float(axle_override.get("apply_tau_s", response.get("apply_tau_s", 0.0))), 0.0)
		_release_tau_s[axle] = maxf(float(axle_override.get("release_tau_s", response.get("release_tau_s", 0.0))), 0.0)
		var default_bite := float(response.get("bite_exponent", 1.0))
		_bite_exponent[axle] = clampf(float(axle_bite_exponents.get(axle_name, default_bite)), 0.5, 2.0)
	_has_axle_fitment = true


func reset() -> void:
	smoothed_service_input = 0.0
	smoothed_handbrake_input = 0.0
	_axle_service = Vector2.ZERO


func pedal_target(position: float) -> float:
	var demand := maxf(clampf(position, 0.0, 1.0) - pedal_free_travel, 0.0) / (1.0 - pedal_free_travel)
	return pow(demand, pedal_exponent)


func _service_target(input: float, scale: float, knee: float) -> Vector2:
	var front := input * scale
	var rear := minf(front, knee) + maxf(front - knee, 0.0) * proportioning_slope
	if _has_axle_fitment:
		return Vector2(pow(front, _bite_exponent.x), pow(rear, _bite_exponent.y))
	return Vector2(front, rear)


func preview_service(pedal: float, step: int, position: int) -> Vector2:
	return _service_target(pedal_target(pedal), step * 0.05, float(balance_knees[position])) * service_capacity_nm


func migrate_service(values: Dictionary) -> Vector2i:
	var bias := clampf(float(values.get("brakes.front_brake_bias", front_brake_bias)), 0.0, 1.0)
	var total := maxf(float(values.get("brakes.max_brake_torque", maximum_brake_torque_nm)), 0.0)
	var old := _service_target(1.0, 1.0, proportioning_knee) * Vector2(bias, 1.0 - bias) * total
	var old_total := old.x + old.y
	var old_split := old.x / maxf(old_total, 0.001)
	var best := Vector2i(20, stock_balance_position)
	var split_error := INF
	var torque_error := INF
	for position in balance_knees.size():
		for step in range(16, 21):
			var candidate := preview_service(1.0, step, position)
			var candidate_total := candidate.x + candidate.y
			var split := absf(candidate.x / maxf(candidate_total, 0.001) - old_split)
			var torque := absf(candidate_total - old_total)
			if split < split_error - 0.000001 or (is_equal_approx(split, split_error) and torque < torque_error):
				best = Vector2i(step, position)
				split_error = split
				torque_error = torque
	return best


func _update_axle_service(axle: int, target: float, delta: float) -> float:
	var current := _axle_service[axle]
	var tau := _apply_tau_s[axle] if target > current else _release_tau_s[axle]
	var response := 1.0 - exp(-delta / tau) if tau > 0.0 else 1.0
	current = lerpf(current, target, response)
	_axle_service[axle] = 0.0 if target == 0.0 and current < 0.0001 else current
	return _axle_service[axle]


func evaluate(
	brake_input: float,
	handbrake_input: float,
	fade_factors: Array[float],
	delta: float = 1.0 / 120.0,
) -> Array[float]:
	var target_service := pedal_target(brake_input)
	var target_handbrake := clampf(handbrake_input, 0.0, 1.0)
	var service_rate := 0.38 if target_service > smoothed_service_input else 0.65
	var handbrake_rate := 0.55 if target_handbrake > smoothed_handbrake_input else 0.75
	# Preserve the calibrated response in seconds when the physics tick rate changes.
	service_rate = 1.0 - pow(1.0 - service_rate, delta * 120.0)
	handbrake_rate = 1.0 - pow(1.0 - handbrake_rate, delta * 120.0)
	smoothed_service_input = lerpf(smoothed_service_input, target_service, service_rate)
	if smoothed_service_input < 0.001 and target_service <= 0.0:
		smoothed_service_input = 0.0
	smoothed_handbrake_input = lerpf(smoothed_handbrake_input, target_handbrake, handbrake_rate)
	if smoothed_handbrake_input < 0.001 and target_handbrake <= 0.0:
		smoothed_handbrake_input = 0.0

	var service := _service_target(smoothed_service_input, force_scale, float(balance_knees[balance_position]))
	if _has_axle_fitment:
		service.x = _update_axle_service(0, service.x, delta)
		service.y = _update_axle_service(1, service.y, delta)
	var axle_torque := service * service_capacity_nm
	var front_total := axle_torque.x
	var rear_service_total := axle_torque.y
	var handbrake_total := smoothed_handbrake_input * maximum_brake_torque_nm * handbrake_torque_fraction
	var front_torque := front_total * 0.5
	var rear_torque := rear_service_total * 0.5
	var result: Array[float] = [front_torque, front_torque, rear_torque, rear_torque]

	if handbrake_rear_only:
		var hb_wheel := handbrake_total * 0.5
		var max_rear_cap := maxf(
			maximum_brake_torque_nm * (1.0 - front_brake_bias) * 0.65,
			hb_wheel * 1.15,
		)
		if _has_axle_fitment:
			# Limit the handbrake contribution without clipping service torque.
			max_rear_cap = maxf(max_rear_cap, rear_torque)
		result[2] = minf(maxf(result[2], hb_wheel) + minf(result[2], hb_wheel) * 0.25, max_rear_cap)
		result[3] = minf(maxf(result[3], hb_wheel) + minf(result[3], hb_wheel) * 0.25, max_rear_cap)
	else:
		var hb_all := handbrake_total * 0.25
		for i in 4:
			result[i] = maxf(result[i], hb_all) + minf(result[i], hb_all) * 0.25

	for i in 4:
		var fade := fade_factors[i] if i < fade_factors.size() else 1.0
		result[i] *= clampf(fade, 0.15, 1.0)
	return result
