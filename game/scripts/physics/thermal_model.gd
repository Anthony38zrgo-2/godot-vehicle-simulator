class_name VehicleThermalModel
extends RefCounted

const NATURAL_WEAR_MULTIPLIER := 4.0
const BRAKE_WEAR_MULTIPLIER := 2.0
const MECHANICAL_ENGINE_DAMAGE_MULTIPLIER := 2.0
const DIRT_RADIATOR_BLOCKAGE := 0.65
const DIRT_BRAKE_BLOCKAGE := 0.75
const AIR_COOLED_BLOCK_OPTIMAL_MIN_C := 80.0
const AIR_COOLED_BLOCK_OPTIMAL_MAX_C := 120.0
const AIR_COOLED_BLOCK_DERATING_C := 140.0
const AIR_COOLED_BLOCK_CRITICAL_C := 185.0

var engine_config: Dictionary = {}
var tire_config: Dictionary = {}
var tire_config_front: Dictionary = {}
var tire_config_rear: Dictionary = {}
var pressure_config: Dictionary = {}
var pressure_config_front: Dictionary = {}
var pressure_config_rear: Dictionary = {}
var pressure_mechanics: Dictionary = {}
var pressure_mechanics_front: Dictionary = {}
var pressure_mechanics_rear: Dictionary = {}
var powertrain_aero: VehicleAerodynamicModel
var engine_block_temperature_c: float = 0.0
var water_temperature_c: float = 0.0
var oil_temperature_c: float = 0.0
var available_engine_torque_fraction: float = 1.0
var dirt_cooler: float = 0.0
var dirt_brakes: Array[float] = [0.0, 0.0, 0.0, 0.0]

var cooling_system: Dictionary = {}
var displacement_l := 0.0
var stroke_m := 0.0
var oil_valve := 0.0
var air_flap := 0.0
var pump_flow := 0.0
var friction_w := 0.0
var combustion_w := 0.0
var ambient_pressure_kpa := 101.325
var thermostat_opening := 0.0
var radiator_mode := 0
var _stock_inlet := 0.0
var water_cooling_conductance_w_k: float = 0.0
var oil_cooling_conductance_w_k: float = 0.0
var cooling_drag_force_n: float = 0.0
var tire_states: Array[Dictionary] = []
var fuel_remaining_litres: float = 0.0
var fuel_capacity_litres: float = 0.0
var fuel_density_kg_litre: float = 0.74
var fuel_specific_kg_kwh := 0.35
var fuel_idle_kg_hour := 3.0
var fuel_burned_litres: float = 0.0
var ambient_temperature_c: float = 25.0
var drum_profiles: Array[Dictionary] = []
var brake_thermal_config: Dictionary = {}
# Chassis-mounted consumables: independent of the replaceable tire inventory.
var brake_wear_fraction: Array[float] = [0.0, 0.0, 0.0, 0.0]
var brake_wear_config: Dictionary = {}
var brake_disc_heat_capacity_j_k: Array[float] = []
var brake_disc_area_m2: Array[float] = []
var brake_disc_emissivity: Array[float] = []
var active_compound_id: String = "gravel_normal"
var active_compound: Dictionary = {}
var wheel_compounds: Array[Dictionary] = []
var compound_catalog: Dictionary = {}
var radiator_damage: float = 0.0
var air_cooling_damage: float = 0.0
var engine_damage: float = 0.0
var overheat_exposure_s: float = 0.0
var high_rpm_exposure_s: float = 0.0
# Política de temperatura de salida del compuesto (tire_rules del evento).
var start_temperature_policy: String = "selected_compound_optimum"
var damage_config: Dictionary = {}
var mechanical_damage_config: Dictionary = {}
var oil_pressure_bar: float = 0.0
var oil_healthy_pressure_bar: float = 0.0
# Caché estático por rueda de configuración térmica y escalares calientes (evita clonar dicts a 120 Hz).
var _resolved_wheel_configs: Array[Dictionary] = [{}, {}, {}, {}]
var _resolved_configs_valid: bool = false
var cached_grip_factor: PackedFloat64Array = PackedFloat64Array([1.0, 1.0, 1.0, 1.0])
var cached_pressure_kpa: PackedFloat64Array = PackedFloat64Array([180.0, 180.0, 180.0, 180.0])
var cached_carcass_c: PackedFloat64Array = PackedFloat64Array([25.0, 25.0, 25.0, 25.0])
var cached_optimal_carcass_c: PackedFloat64Array = PackedFloat64Array([60.0, 60.0, 60.0, 60.0])


func configure(domains: Dictionary) -> Dictionary:
	var damage_doc: Dictionary = domains.get("damage", {})
	damage_config = (damage_doc.get("damage", damage_doc) as Dictionary).duplicate(true)
	mechanical_damage_config = (damage_config.get("mechanical", {}) as Dictionary).duplicate(true)
	high_rpm_exposure_s = 0.0
	var powertrain: Dictionary = domains.get("powertrain", {}).get("powertrain", {})
	engine_config = powertrain.get("thermal", {}).duplicate(true)
	if engine_config.is_empty():
		return {"ok": false, "error": "powertrain.thermal configuration is required for the thermal HUD and torque derating."}
	cooling_system = engine_config.get("cooling_system", {})
	var geometry: Dictionary = powertrain.get("mean_value_engine", {})
	displacement_l = float(geometry.get("displacement_cc", 0.0)) * 0.001
	stroke_m = float(geometry.get("stroke_mm", 0.0)) * 0.001
	oil_valve = 0.0
	air_flap = 0.0
	pump_flow = 0.0
	friction_w = 0.0
	combustion_w = 0.0
	ambient_pressure_kpa = 101.325
	radiator_mode = 0
	_stock_inlet = float(engine_config.get("water_cooling_duct", {}).get("opening", 0.0))
	thermostat_opening = 0.0
	engine_block_temperature_c = float(engine_config.get("initial_engine_block_temperature_celsius", 85.0))
	water_temperature_c = float(engine_config.get("initial_water_temperature_celsius", 82.0))
	oil_temperature_c = float(engine_config.get("initial_oil_temperature_celsius", 85.0))
	var merged_tires_doc := RallyTireCompound.merged_tire_domain(domains.get("tires", {}))
	var tires: Dictionary = merged_tires_doc.get("tires", {})
	tire_config = (tires.get("thermal", {}) as Dictionary).duplicate(true)
	pressure_config = (tires.get("pressure", {}) as Dictionary).duplicate(true)
	pressure_mechanics = (tires.get("pressure_mechanics", {}) as Dictionary).duplicate(true)
	var front_tire: Dictionary = tires.get("front", {}) if tires.get("front", {}) is Dictionary else {}
	var rear_tire: Dictionary = tires.get("rear", {}) if tires.get("rear", {}) is Dictionary else {}
	tire_config_front = _merged_config(tire_config, front_tire.get("thermal", {}))
	tire_config_rear = _merged_config(tire_config, rear_tire.get("thermal", {}))
	pressure_config_front = _merged_config(pressure_config, front_tire.get("pressure", {}))
	pressure_config_rear = _merged_config(pressure_config, rear_tire.get("pressure", {}))
	pressure_mechanics_front = _merged_config(pressure_mechanics, front_tire.get("pressure_mechanics", {}))
	pressure_mechanics_rear = _merged_config(pressure_mechanics, rear_tire.get("pressure_mechanics", {}))
	ambient_temperature_c = float(tire_config.get("ambient_fallback_c", 25.0))
	var fuel: Dictionary = domains.get("fuel", {}).get("fuel", {})
	fuel_specific_kg_kwh = maxf(float(fuel.get("brake_specific_consumption_kg_per_kwh", 0.35)), 0.0)
	fuel_idle_kg_hour = maxf(float(fuel.get("idle_consumption_kg_per_hour", 3.0)), 0.0)
	fuel_density_kg_litre = float(fuel.get("density_kg_per_litre", 0.74))
	fuel_capacity_litres = float(fuel.get("capacity_kg", 0.0)) / maxf(fuel_density_kg_litre, 0.000001)
	fuel_remaining_litres = float(fuel.get("initial_kg", fuel.get("capacity_kg", 0.0))) / maxf(fuel_density_kg_litre, 0.000001)
	var brakes: Dictionary = domains.get("brakes", {}).get("brakes", {})
	brake_thermal_config = brakes.get("thermal", {}).duplicate(true)
	if FileAccess.file_exists("res://data/brakes/rally_wear.json"):
		var wear_doc: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/brakes/rally_wear.json"))
		if wear_doc is Dictionary:
			brake_wear_config = wear_doc
	var catalog: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/brakes/rally_brake_types.json"))
	var types: Dictionary = catalog.get("brake_types", {})
	var fitment: Dictionary = brakes.get("fitment", {})
	drum_profiles.clear()
	brake_disc_heat_capacity_j_k.clear()
	brake_disc_area_m2.clear()
	brake_disc_emissivity.clear()
	for axle in ["front", "front", "rear", "rear"]:
		var rotor: Dictionary = brake_thermal_config.get(axle, {})
		var kind: Dictionary = types.get(fitment.get(axle, ""), {})
		var drum: Dictionary = kind.get("thermal", {}) if kind.get("hardware") == "drum" else {}
		drum_profiles.append(drum)
		if not drum.is_empty():
			rotor["installation_airflow_scale"] = drum.installation_airflow_scale
		# Grey cast iron specific heat: 500 J/(kg K), published material value.
		# Area is the two swept faces; hub/rim cooling is not assumed here.
		var radius_outer := float(rotor.get("rotor_outer_diameter_m", 0.0)) * 0.5
		var radius_inner := float(rotor.get("rotor_inner_diameter_m", 0.0)) * 0.5
		var rotor_mass := float(rotor.get("rotor_mass_kg", 0.0))
		var face_area := 2.0 * PI * maxf(radius_outer * radius_outer - radius_inner * radius_inner, 0.0)
		brake_disc_heat_capacity_j_k.append(maxf(rotor_mass * 500.0, 1.0))
		if not drum.is_empty():
			# One outside face and cylindrical shell. The inner track is enclosed.
			face_area = 0.5 * face_area + TAU * radius_outer * float(rotor.get("shell_width_m", drum.shell_width_m))
		brake_disc_area_m2.append(face_area)
		brake_disc_emissivity.append(float(rotor.get("rotor_radiation_emissivity", 0.7)))
	var cold_pressures: Dictionary = pressure_config.get("cold_kpa_gauge", {})
	var reference_temp := float(pressure_config.get("reference_temperature_c", 25.0))
	var initial_tire_temp := float(tire_config.get("initial_temperature_c", ambient_temperature_c))
	var reference_pressure_bar := float(cold_pressures.get("FL", 180.0)) / 100.0
	tire_states.clear()
	for i in 4:
		var wheel_key: String = ["FL", "FR", "RL", "RR"][i]
		reference_pressure_bar = float(cold_pressures.get(wheel_key, 180.0)) / 100.0
		tire_states.append({
			"surface_c": initial_tire_temp,
			"tread_c": initial_tire_temp,
			"tread_zones_c": [initial_tire_temp, initial_tire_temp, initial_tire_temp],
			"carcass_c": initial_tire_temp,
			"gas_c": initial_tire_temp,
			"pressure_bar_gauge": reference_pressure_bar,
			"pressure_reference_bar_gauge": reference_pressure_bar,
			"pressure_reference_temp_c": reference_temp,
			"wear_fraction": 0.0,
			"thermal_damage_fraction": 0.0,
			"brake_body_c": maxf(float(brake_thermal_config.get("initial_temperature_c", ambient_temperature_c)), ambient_temperature_c),
			"brake_disc_c": maxf(float(brake_thermal_config.get("initial_temperature_c", ambient_temperature_c)), ambient_temperature_c),
			"brake_heating_w": 0.0,
			"brake_cooling_w": 0.0,
		})
	_update_torque_derating()
	_rebuild_wheel_config_cache()
	return {"ok": true}


func engine_torque_factor() -> float:
	return available_engine_torque_fraction


func _ensure_four_compounds(cat: Dictionary, requested_id: String) -> Array[Dictionary]:
	# §closure-3: misma precedencia que TireModel. Validar antes de mutar;
	# al recuperar un catálogo vacío, inicializar faltantes con el activo y
	# su ID; sin activo, usar como base el primer compuesto válido solicitado;
	# copiar por rueda y conservar selecciones existentes.
	var definitions: Dictionary = cat.get("compounds", {})
	var out: Array[Dictionary] = []
	var base_def: Dictionary = {}
	if not active_compound.is_empty() and definitions.has(active_compound_id):
		base_def = (definitions[active_compound_id] as Dictionary).duplicate(true)
		base_def["id"] = active_compound_id
	elif definitions.has(requested_id):
		base_def = (definitions[requested_id] as Dictionary).duplicate(true)
		base_def["id"] = requested_id
	for i in 4:
		if i < wheel_compounds.size():
			var cur: Variant = wheel_compounds[i]
			if cur is Dictionary and not (cur as Dictionary).is_empty():
				var cur_id := str((cur as Dictionary).get("id", ""))
				if definitions.has(cur_id):
					var kept := (definitions[cur_id] as Dictionary).duplicate(true)
					kept["id"] = cur_id
					out.append(kept)
					continue
		out.append(base_def.duplicate(true))
	return out


func set_compound(compound_id: String, catalog: Dictionary = {}) -> bool:
	var cat: Dictionary = catalog if not catalog.is_empty() else compound_catalog
	if cat.is_empty():
		cat = RallyTireCompound.load_catalog()
	var definitions: Dictionary = cat.get("compounds", {})
	if not definitions.has(compound_id):
		push_warning("Unknown tire compound: " + compound_id)
		return false
	active_compound_id = compound_id
	compound_catalog = cat
	active_compound = (definitions[compound_id] as Dictionary).duplicate(true)
	wheel_compounds.clear()
	for i in 4:
		var selected := active_compound.duplicate(true)
		selected["id"] = compound_id
		wheel_compounds.append(selected)
	_rebuild_wheel_config_cache()
	return true


## Refreshes tire thermal/pressure metadata and compound definitions without resetting active thermal/wear state.
func reload_tire_metadata(domains: Dictionary, catalog: Dictionary = {}) -> void:
	var merged_tires_doc := RallyTireCompound.merged_tire_domain(domains.get("tires", {}))
	var tires: Dictionary = merged_tires_doc.get("tires", {})
	tire_config = (tires.get("thermal", {}) as Dictionary).duplicate(true)
	pressure_config = (tires.get("pressure", {}) as Dictionary).duplicate(true)
	pressure_mechanics = (tires.get("pressure_mechanics", {}) as Dictionary).duplicate(true)
	var front_tire: Dictionary = tires.get("front", {}) if tires.get("front", {}) is Dictionary else {}
	var rear_tire: Dictionary = tires.get("rear", {}) if tires.get("rear", {}) is Dictionary else {}
	tire_config_front = _merged_config(tire_config, front_tire.get("thermal", {}))
	tire_config_rear = _merged_config(tire_config, rear_tire.get("thermal", {}))
	pressure_config_front = _merged_config(pressure_config, front_tire.get("pressure", {}))
	pressure_config_rear = _merged_config(pressure_config, rear_tire.get("pressure", {}))
	pressure_mechanics_front = _merged_config(pressure_mechanics, front_tire.get("pressure_mechanics", {}))
	pressure_mechanics_rear = _merged_config(pressure_mechanics, rear_tire.get("pressure_mechanics", {}))
	var cat: Dictionary = catalog if not catalog.is_empty() else RallyTireCompound.load_catalog()
	var definitions: Dictionary = cat.get("compounds", {})
	compound_catalog = cat
	if definitions.has(active_compound_id):
		active_compound = (definitions[active_compound_id] as Dictionary).duplicate(true)
	var prev_ids: Array[String] = []
	for i in 4:
		var cid := active_compound_id
		if i < wheel_compounds.size() and wheel_compounds[i] is Dictionary:
			var prev_id := String(wheel_compounds[i].get("id", active_compound_id))
			if definitions.has(prev_id):
				cid = prev_id
		prev_ids.append(cid)
	wheel_compounds.clear()
	for i in 4:
		var cid := prev_ids[i]
		var selected := (definitions.get(cid, active_compound) as Dictionary).duplicate(true)
		selected["id"] = cid
		wheel_compounds.append(selected)
	_rebuild_wheel_config_cache()


func reset_for_stage(domains: Dictionary) -> void:
	var mounted_tires := tire_states.duplicate(true)
	var remaining_fuel := fuel_remaining_litres
	var previous_radiator_damage := radiator_damage
	var previous_air_cooling_damage := air_cooling_damage
	var previous_engine_damage := engine_damage
	var previous_ambient := ambient_temperature_c
	var previous_mode := radiator_mode
	var previous_brakes := brake_thermal_config
	configure(domains)
	for key in ["front_duct", "rear_duct"]:
		if previous_brakes.has(key) and brake_thermal_config.has(key) and previous_brakes[key].has("opening"):
			brake_thermal_config[key].opening = previous_brakes[key].opening
	set_radiator_mode(previous_mode)
	# El ambiente lo publica el clima (o el fallback de práctica); configure()
	# no debe pisarlo con el fallback genérico de 25 °C.
	ambient_temperature_c = previous_ambient
	# Stage preparation resets temperatures, never repairs permanent damage.
	radiator_damage = previous_radiator_damage
	air_cooling_damage = previous_air_cooling_damage
	engine_damage = previous_engine_damage
	_update_torque_derating()
	# Arranque en frío según ambiente (sistemas de aire): con frío el motor
	# sale por debajo de su óptimo y cuesta calentarlo; en caliente se
	# conserva el precalentamiento de serie. Sin país en la física: solo aire.
	var cold_pull := clampf((20.0 - ambient_temperature_c) * 1.0, 0.0, 40.0)
	engine_block_temperature_c = maxf(engine_block_temperature_c - cold_pull, ambient_temperature_c)
	water_temperature_c = maxf(water_temperature_c - cold_pull, ambient_temperature_c)
	oil_temperature_c = maxf(oil_temperature_c - cold_pull, ambient_temperature_c)
	overheat_exposure_s = 0.0
	high_rpm_exposure_s = 0.0
	oil_pressure_bar = 0.0
	oil_healthy_pressure_bar = 0.0
	fuel_remaining_litres = clampf(remaining_fuel, 0.0, fuel_capacity_litres)
	fuel_burned_litres = 0.0
	water_cooling_conductance_w_k = 0.0
	oil_cooling_conductance_w_k = 0.0
	cooling_drag_force_n = 0.0
	var brake_opt_min := float(brake_thermal_config.get("optimal_min_temperature_c", 150.0))
	var brake_start_ratio := clampf(float(brake_thermal_config.get("stage_start_ratio", 0.7)), 0.0, 1.0)
	var brake_target := brake_opt_min * brake_start_ratio
	# Los discos nacen ligeramente fríos (por debajo del mínimo óptimo) y en
	# clima frío bajan aún más hacia el ambiente; hay que meterlos en ventana frenando.
	brake_target = maxf(
		brake_target - clampf((20.0 - ambient_temperature_c) * 3.0, 0.0, 80.0),
		ambient_temperature_c
	)
	for i in tire_states.size():
		var cfg := _axle_tire_config(i)
		var pressure := _axle_pressure_config(i)
		var tread_opt := float(cfg.get("optimal_tread_temperature_c", 50.0))
		var tread_half := float(cfg.get("optimal_tread_window_c", 40.0)) * 0.5
		var carcass_opt := float(cfg.get("optimal_carcass_temperature_c", 60.0))
		var carcass_half := float(cfg.get("optimal_carcass_window_c", 40.0)) * 0.5
		var tread := maxf(tread_opt - tread_half - 6.0, ambient_temperature_c)
		var carcass := maxf(carcass_opt - carcass_half - 6.0, ambient_temperature_c)
		# Prearranque según tire_rules: arrancan ligeramente por debajo del
		# mínimo óptimo del compuesto (y con environment_weighted se acercan
		# aún más al ambiente en climas fríos).
		var start_compound := compound_for_wheel(i)
		if not start_compound.is_empty():
			var start_temps := RallyTireCompound.start_temperatures(
				start_compound, ambient_temperature_c, start_temperature_policy
			)
			tread = float(start_temps.tread_c)
			carcass = float(start_temps.carcass_c)
		var state: Dictionary = tire_states[i]
		if i < mounted_tires.size():
			state.wear_fraction = float(mounted_tires[i].get("wear_fraction", 0.0))
			state.thermal_damage_fraction = float(mounted_tires[i].get("thermal_damage_fraction", 0.0))
			state.leak_per_second = float(mounted_tires[i].get("leak_per_second", 0.0))
			state.rim_deformation = float(mounted_tires[i].get("rim_deformation", 0.0))
			state.carcass_failure = float(mounted_tires[i].get("carcass_failure", 0.0))
			state.pressure_loss_fraction = float(mounted_tires[i].get("pressure_loss_fraction", 0.0))
		state.surface_c = tread
		state.tread_c = tread
		state.tread_zones_c = [tread, tread, tread]
		state.carcass_c = carcass
		state.gas_c = carcass
		state.brake_disc_c = brake_target
		state.brake_body_c = brake_target
		var cold: Dictionary = pressure.get("cold_kpa_gauge", {})
		var cold_bar := float(cold.get(["FL", "FR", "RL", "RR"][i], 180.0)) / 100.0
		var reference := float(pressure.get("reference_temperature_c", 25.0))
		tire_states[i] = state
		# Misma función común que el garaje: conserva la pérdida existente.
		set_pressure_reference(i, cold_bar, reference)
	_rebuild_wheel_config_cache()


func apply_damage(rad_delta: float, eng_delta: float, air_cooling_delta: float = 0.0) -> void:
	radiator_damage = clampf(radiator_damage + maxf(rad_delta, 0.0), 0.0, 1.0)
	if air_cooling_damage_enabled():
		air_cooling_damage = clampf(air_cooling_damage + maxf(air_cooling_delta, 0.0), 0.0, 1.0)
	engine_damage = clampf(engine_damage + maxf(eng_delta, 0.0), 0.0, 1.0)
	_update_torque_derating()


func cooling_damage_label() -> String:
	if not bool(engine_config.get("air_cooled", false)):
		return "RADIADOR"
	return "VENTILACIÓN" if air_cooling_damage_enabled() else ""


func air_cooling_damage_enabled() -> bool:
	return bool(engine_config.get("air_cooled", false)) and bool(engine_config.get("air_cooling_damage_enabled", false))


func active_cooling_damage() -> float:
	return air_cooling_damage if air_cooling_damage_enabled() else radiator_damage


func quick_repair_cooling(recovery: float) -> bool:
	var damage := active_cooling_damage()
	if damage <= 0.0 or recovery <= 0.0:
		return false
	var target := maxf(0.0, damage - recovery)
	if air_cooling_damage_enabled():
		air_cooling_damage = target
		overheat_exposure_s = 0.0
		return true
	return quick_repair_radiator(target)


func quick_repair_radiator(custom_target: float = -1.0) -> bool:
	if radiator_damage <= 0.0:
		return false
	var target_damage: float = custom_target if custom_target >= 0.0 else maxf(0.0, radiator_damage - 0.20)
	radiator_damage = target_damage
	overheat_exposure_s = 0.0
	if not bool(engine_config.get("air_cooled", false)):
		if water_temperature_c > 92.0:
			water_temperature_c = 90.0
		if oil_temperature_c > 105.0:
			oil_temperature_c = 100.0
	_update_torque_derating()
	return true


func oil_viscosity_factor(oil_c: float) -> float:
	var cfg: Dictionary = engine_config.get("oil_pressure", {})
	var reference := float(cfg.get("viscosity_reference_celsius", 90.0))
	var hot := float(cfg.get("viscosity_hot_celsius", 130.0))
	var hot_factor := float(cfg.get("hot_viscosity_factor", 0.6))
	return lerpf(1.0, hot_factor, clampf((oil_c - reference) / maxf(hot - reference, 1.0), 0.0, 1.0))


func _update_oil_pressure(rpm: float, dt: float) -> void:
	# presion = min(valvula, k*rpm) * viscosidad(T_aceite) * (1 - perdida por dano)
	var cfg: Dictionary = engine_config.get("oil_pressure", {})
	if cfg.is_empty():
		return
	var pump := minf(float(cfg.get("relief_valve_bar", 4.0)), float(cfg.get("bar_per_rpm", 0.0012)) * maxf(rpm, 0.0))
	var loss_at_full := float(damage_config.get("thermal", {}).get("oil_pressure_loss_at_full_engine_damage", 0.0))
	var damage_factor := 1.0 - clampf(loss_at_full, 0.0, 1.0) * engine_damage
	oil_healthy_pressure_bar = pump
	var target := pump * oil_viscosity_factor(oil_temperature_c) * damage_factor
	var response := maxf(float(cfg.get("pressure_response_seconds", 0.25)), 0.001)
	oil_pressure_bar += (target - oil_pressure_bar) * (1.0 - exp(-dt / response))


func oil_pressure_state() -> String:
	var cfg: Dictionary = engine_config.get("oil_pressure", {})
	if cfg.is_empty():
		return "ok"
	var healthy := maxf(oil_healthy_pressure_bar, 0.001)
	var ratio := oil_pressure_bar / healthy
	if oil_pressure_bar < float(cfg.get("warning_pressure_bar", 0.8)) or ratio < float(cfg.get("warning_ratio", 0.5)):
		return "critical"
	if ratio < float(cfg.get("low_ratio", 0.75)):
		return "low"
	return "ok"


func set_radiator_mode(mode: int) -> void:
	var duct: Dictionary = engine_config.get("water_cooling_duct", {})
	if duct.is_empty() or engine_config.get("air_cooled", false):
		return
	radiator_mode = clampi(mode, -1, 4)
	duct["opening"] = clampf(_stock_inlet * RallySetupCatalog.radiator_area_percent(radiator_mode) / 100.0, 0.0, 1.0)


func cooling_air_density(pressure_kpa: float, air_c: float = NAN) -> float:
	var temperature := ambient_temperature_c if is_nan(air_c) else air_c
	return clampf(pressure_kpa * 1000.0 / (287.05 * (273.15 + clampf(temperature, -40.0, 60.0))), 0.5, 1.6)


func _radiator_flow_fraction(dt: float) -> float:
	# Wax valve with a closing curve 2 C below the opening curve.
	# The bypass keeps the block coupled to the coolant even when closed.
	var start := float(engine_config.get("thermostat_start_c", 75.0))
	var full := maxf(start + 1.0, float(engine_config.get("thermostat_full_c", 94.0)))
	var lower := smoothstep(start, full, water_temperature_c)
	var upper := smoothstep(start - 2.0, full - 2.0, water_temperature_c)
	var target := clampf(thermostat_opening, lower, upper)
	thermostat_opening = lerpf(thermostat_opening, target, 1.0 - exp(-dt / 3.0))
	return lerpf(0.04, 1.0, thermostat_opening)


func _fuel_rate_kg_s(power_w: float) -> float:
	if fuel_remaining_litres <= 0.0:
		return 0.0
	return maxf(maxf(power_w, 0.0) * fuel_specific_kg_kwh / 3600000.0, fuel_idle_kg_hour / 3600.0)


func advance_engine(delta: float, rpm: float, torque_nm: float, speed_m_s: float, air_density_kg_m3: float, irradiance_w_m2: float = 0.0, design_max_rpm: float = 0.0, peak_rpm: float = -1.0, mean_power_w: float = -1.0) -> void:
	var detailed := not cooling_system.is_empty()
	var dt := clampf(delta, 0.001, 0.05)
	var air_cooled := bool(engine_config.get("air_cooled", false))
	var rpm_ratio := clampf(rpm / (design_max_rpm if design_max_rpm > 0.0 else 6000.0), 0.0, 1.0)
	var density_scale := sqrt(maxf(air_density_kg_m3, 0.0) / 1.225)
	var fan_damage := lerpf(1.0, 0.45, air_cooling_damage) if air_cooled else 1.0
	var flow := clampf(absf(speed_m_s) / 30.0 + rpm_ratio * fan_damage, 0.0, 1.0) * density_scale
	var water_duct: Dictionary = engine_config.get("water_cooling_duct", {})
	var water_flow := _cooling_duct(water_duct, air_density_kg_m3, speed_m_s)
	var thermal_damage_cfg: Dictionary = damage_config.get("thermal", {})
	var min_cooling_factor := float(thermal_damage_cfg.get("minimum_cooling_factor", 0.45))
	var cooling_damage_factor := lerpf(1.0, min_cooling_factor, radiator_damage)
	water_cooling_conductance_w_k = (float(water_duct.get("base_cooling_conductance_watts_per_kelvin", 0.0)) + float(water_flow.conductance) * (1.0 - DIRT_RADIATOR_BLOCKAGE * dirt_cooler)) * cooling_damage_factor
	oil_cooling_conductance_w_k = float(engine_config.get("oil_sump_cooling_conductance_watts_per_kelvin", 0.0))
	pump_flow = 1.0
	if detailed:
		if air_cooled:
			pump_flow = 0.0
			var start := float(cooling_system.air_start_c)
			air_flap = lerpf(air_flap, smoothstep(start, start + 25.0, engine_block_temperature_c), 1.0 - exp(-dt / 4.0))
		else:
			# Shaft-driven pump and fan. Ram air progressively dominates fan flow.
			pump_flow = 0.18 + 0.82 * sqrt(minf(rpm_ratio / 0.65, 1.0))
			var forced := float(cooling_system.fan_w_k) * rpm_ratio * density_scale
			var ram := float(water_flow.conductance)
			water_cooling_conductance_w_k += (sqrt(ram * ram + forced * forced) - ram) * cooling_damage_factor * (1.0 - DIRT_RADIATOR_BLOCKAGE * dirt_cooler)
			water_cooling_conductance_w_k *= pump_flow
		if float(cooling_system.oil_cooler_w_k) > 0.0:
			var start := float(cooling_system.oil_start_c)
			oil_valve = lerpf(oil_valve, smoothstep(start, start + 15.0, oil_temperature_c), 1.0 - exp(-dt / 3.0))
			oil_cooling_conductance_w_k += oil_valve * float(cooling_system.oil_cooler_w_k) * flow * minf(rpm_ratio * 3.0, 1.0)
	cooling_drag_force_n = float(water_flow.drag)
	var engine_omega := maxf(rpm, 0.0) * TAU / 60.0
	var mechanical_power := maxf(torque_nm * engine_omega, 0.0)
	var generated_heat := float(engine_config.get("idle_heat_generation_watts", 0.0)) + mechanical_power * float(engine_config.get("heat_generation_per_mechanical_power", 0.0))
	if detailed:
		var useful_w := mean_power_w if mean_power_w >= 0.0 else mechanical_power
		combustion_w = _fuel_rate_kg_s(useful_w) * 43000000.0
		friction_w = VehiclePowertrainModel.fmep_torque(displacement_l, stroke_m, rpm, oil_temperature_c) * engine_omega
		# Subtract friction before partitioning combustion waste. On overrun the
		# wheels supply friction work, so it remains present even with no fuel.
		var losses := maxf(combustion_w - useful_w - minf(friction_w, useful_w), 0.0)
		var shares := float(engine_config.engine_block_heat_fraction) + float(engine_config.get("water_heat_fraction", 0.0)) + float(engine_config.oil_heat_fraction)
		generated_heat = losses * float(cooling_system.combustion_heat_share) / maxf(shares, 0.001)
	elif design_max_rpm > 0.0:
		var rpm_norm := clampf(maxf(rpm, 0.0) / design_max_rpm, 0.0, 1.35)
		var friction_heat := float(engine_config.get("rpm_friction_heat_watts", 2200.0)) * rpm_norm * rpm_norm
		generated_heat += friction_heat
	# Calor solar del vano motor: pequeño frente al idle, pero sube el techo
	# en paradas al sol (Kenia) y desaparece con cielo frío/nublado (Suecia).
	generated_heat += float(engine_config.get("solar_heat_gain_w_per_kw_m2", 0.0)) * maxf(irradiance_w_m2, 0.0) / 1000.0
	var block_c := engine_block_temperature_c
	if not air_cooled:
		water_cooling_conductance_w_k *= _radiator_flow_fraction(dt)
	var air_rejected := 0.0
	if air_cooled:
		var fan_speed := rpm_ratio
		var airflow := sqrt(maxf(air_density_kg_m3, 0.0) / 1.225)
		var air_conductance := float(engine_config.get("air_idle_conductance_watts_per_kelvin", 0.0))
		air_conductance += fan_speed * float(engine_config.get("air_fan_conductance_watts_per_kelvin", 0.0))
		air_conductance += absf(speed_m_s) * float(engine_config.get("air_speed_conductance_per_mps", 0.0))
		air_conductance *= lerpf(1.0, min_cooling_factor, engine_damage)
		air_conductance *= lerpf(1.0, min_cooling_factor, air_cooling_damage)
		if detailed:
			air_conductance *= lerpf(0.24, 1.0, air_flap)
		air_rejected = air_conductance * airflow * (block_c - ambient_temperature_c)
	var water_c := water_temperature_c
	var oil_c := oil_temperature_c
	var to_water := float(engine_config.get("engine_to_water_conductance_watts_per_kelvin", 0.0)) * pump_flow * (block_c - water_c)
	var to_oil := float(engine_config.get("engine_to_oil_conductance_watts_per_kelvin", 0.0)) * (block_c - oil_c)
	var oil_to_water := float(engine_config.get("oil_to_water_conductance_watts_per_kelvin", 0.0)) * pump_flow * (oil_c - water_c)
	var generated_block := generated_heat * float(engine_config.get("engine_block_heat_fraction", 1.0))
	var generated_water := generated_heat * float(engine_config.get("water_heat_fraction", 0.0))
	var generated_oil := generated_heat * float(engine_config.get("oil_heat_fraction", 0.0))
	generated_block += friction_w * 0.65
	generated_oil += friction_w * 0.35
	var water_rejected := water_cooling_conductance_w_k * (water_c - ambient_temperature_c)
	var oil_rejected := oil_cooling_conductance_w_k * (oil_c - ambient_temperature_c)
	engine_block_temperature_c = block_c + (generated_block - to_water - to_oil - air_rejected) / maxf(float(engine_config.get("engine_block_heat_capacity_joules_per_kelvin", 1.0)), 1.0) * dt
	water_temperature_c = water_c + (generated_water + to_water + oil_to_water - water_rejected) / maxf(float(engine_config.get("water_heat_capacity_joules_per_kelvin", 1.0)), 1.0) * dt
	oil_temperature_c = oil_c + (generated_oil + to_oil - oil_to_water - oil_rejected) / maxf(float(engine_config.get("oil_heat_capacity_joules_per_kelvin", 1.0)), 1.0) * dt
	_update_oil_pressure(rpm, dt)

	var damage_start_c := float(thermal_damage_cfg.get("damage_start_c", 110.0))
	var full_rate_temp_c := float(thermal_damage_cfg.get("full_rate_temperature_c", 120.0))
	var grace_seconds := float(thermal_damage_cfg.get("grace_seconds", 6.0))
	var max_damage_rate := float(thermal_damage_cfg.get("maximum_damage_per_second", 0.015))
	var recovery_rate := float(thermal_damage_cfg.get("recovery_rate_per_second", 2.0))
	var overheat_c := engine_block_temperature_c if air_cooled else water_temperature_c
	if overheat_c > damage_start_c:
		overheat_exposure_s += dt
		if overheat_exposure_s > grace_seconds:
			var excess_ratio := clampf((overheat_c - damage_start_c) / maxf(full_rate_temp_c - damage_start_c, 0.001), 0.0, 1.0)
			var damage_rate := max_damage_rate * excess_ratio
			engine_damage = clampf(engine_damage + damage_rate * dt, 0.0, 1.0)
	else:
		overheat_exposure_s = maxf(overheat_exposure_s - recovery_rate * dt, 0.0)

	if design_max_rpm > 0.0:
		_advance_high_rpm_wear(dt, rpm, peak_rpm, design_max_rpm)

	_update_torque_derating()


func _advance_high_rpm_wear(dt: float, rpm: float, peak_rpm: float, design_max_rpm: float) -> void:
	var cfg := mechanical_damage_config
	var start_frac := clampf(float(cfg.get("high_rpm_start_fraction", 0.92)), 0.5, 0.999)
	var grace_s := maxf(float(cfg.get("high_rpm_grace_seconds", 3.0)), 0.0)
	var max_rate := maxf(float(cfg.get("high_rpm_damage_per_second", 0.004)), 0.0)
	var rec_rate := maxf(float(cfg.get("high_rpm_recovery_per_second", 1.5)), 0.0)
	var exponent := maxf(float(cfg.get("high_rpm_exponent", 2.0)), 0.1)
	var effective_rpm := maxf(rpm, peak_rpm) if peak_rpm > 0.0 else maxf(rpm, 0.0)
	var rpm_ratio := maxf(rpm, 0.0) / design_max_rpm
	var spike_ratio := effective_rpm / design_max_rpm
	if rpm_ratio >= start_frac or spike_ratio >= 1.0:
		high_rpm_exposure_s += dt
		if high_rpm_exposure_s > grace_s or spike_ratio >= float(cfg.get("overrev_start_fraction", 1.03)):
			var band := maxf(1.0 - start_frac, 0.01)
			var excess := clampf((maxf(rpm_ratio, spike_ratio) - start_frac) / band, 0.0, 1.5)
			var severity := pow(excess, exponent)
			var oil_opt_min := float(engine_config.get("oil_optimal_minimum_temperature_celsius", 80.0))
			var cold_mult := maxf(float(cfg.get("cold_oil_wear_multiplier", 2.0)), 1.0)
			var cold_severity := clampf((oil_opt_min - oil_temperature_c) / 40.0, 0.0, 1.0)
			var oil_mult := lerpf(1.0, cold_mult, cold_severity)
			var low_press_mult := maxf(float(cfg.get("low_oil_pressure_multiplier", 2.5)), 1.0)
			var p_state := oil_pressure_state()
			if p_state == "critical":
				oil_mult *= low_press_mult
			elif p_state == "low":
				oil_mult *= lerpf(1.0, low_press_mult, 0.5)
			var eng_mult := MECHANICAL_ENGINE_DAMAGE_MULTIPLIER * maxf(float(cfg.get("engine_damage_multiplier", 1.0)), 0.0)
			engine_damage = clampf(engine_damage + max_rate * severity * oil_mult * eng_mult * dt, 0.0, 1.0)
	else:
		high_rpm_exposure_s = maxf(high_rpm_exposure_s - rec_rate * dt, 0.0)


# Allocate only dissipated contact work, excluding rolling and stored patch energy.
static func longitudinal_dissipation(total: float, rolling: float, px: float, py: float) -> float:
	var positive_x := maxf(px, 0.0)
	var combined := positive_x + maxf(py, 0.0)
	return maxf(total - absf(rolling), 0.0) * positive_x / combined if combined > 0.0 else 0.0


static func ejection_fraction(config: Dictionary, surface: String, slip: float) -> float:
	var profile: Dictionary = config.get("ejection", {}).get(surface, {})
	if profile.is_empty():
		return 0.0
	var speed := absf(slip)
	return clampf(profile.max_loss, 0.0, 1.0) * speed / (speed + maxf(profile.half_speed_ms, 0.001))


# Normalized contact area proxy. The solver already accounts for load in
# patch length, so blend it geometrically with normalized vertical force.
static func ground_contact_scale(load_n: float, patch_ratio: float = 1.0) -> float:
	if load_n <= 0.0:
		return 0.0
	return minf(sqrt(load_n / 2500.0 * clampf(patch_ratio, 0.70, 1.45)), 1.6)


func advance_tire(index: int, friction_power_w: float, braking_power_w: float, speed_m_s: float, delta: float, camber_rad: float = 0.0, radial_damping_power_w: float = 0.0, longitudinal_slip_speed_m_s: float = 0.0, surface_name: String = "Gravel", normal_load_n: float = 0.0, lateral_force_n: float = 0.0, wheel_omega_rad_s: float = 0.0, longitudinal_speed_m_s: float = 0.0, wheel_radius_m: float = 0.28, water_mm: float = 0.0, snow_mm: float = 0.0, ground_c: float = 9999.0, air_c: float = 9999.0, advance_pressure_leak: bool = true, irradiance_w_m2: float = 0.0, longitudinal_loss_w: float = -1.0, mean_contact_scale: float = -1.0) -> void:
	if index < 0 or index >= tire_states.size():
		return
	var compound := compound_for_wheel(index)
	var axle_cfg := _axle_tire_config(index)
	var state: Dictionary = tire_states[index]
	var dt := maxf(delta, 0.0)
	# Condiciones locales por contacto (mismas que alimentan el grip).
	var local_ground := float(axle_cfg.get("track_fallback_c", ambient_temperature_c)) if ground_c > 9000.0 else ground_c
	var local_air := ambient_temperature_c if air_c > 9000.0 else air_c
	var contact := mean_contact_scale if mean_contact_scale >= 0.0 else ground_contact_scale(normal_load_n)
	var local_water := clampf(water_mm, 0.0, 12.0) if contact > 0.0 else 0.0
	var local_snow := clampf(snow_mm, 0.0, 8.0) if contact > 0.0 else 0.0
	if contact == 0.0:
		local_ground = local_air
	var zones: Array = state.get("tread_zones_c", [state.tread_c, state.tread_c, state.tread_c]).duplicate()
	var tread := (float(zones[0]) + float(zones[1]) + float(zones[2])) / 3.0
	var carcass := float(state.carcass_c)
	var gas := float(state.gas_c)
	var wear := clampf(float(state.get("wear_fraction", 0.0)), 0.0, 1.0)
	var wear_capacity_loss := clampf(float(compound.get("wear_tread_capacity_loss", 0.0)), 0.0, 0.85)
	var wear_block_loss := clampf(float(compound.get("wear_block_bending_loss", 0.0)), 0.0, 1.0)
	var wear_conductance_gain := clampf(float(compound.get("wear_tread_carcass_conductance_gain", 0.0)), 0.0, 2.0)
	var effective_tread_to_carcass_w_k := maxf(float(axle_cfg.get("tread_to_carcass_w_k", 0.0)), 0.0) * (1.0 + wear_conductance_gain * wear)
	var tread_to_carcass := effective_tread_to_carcass_w_k * (tread - carcass)
	var carcass_to_gas := float(axle_cfg.get("carcass_to_gas_w_k", 0.0)) * (carcass - gas)
	# Direct callers without a split supply longitudinal power only.
	var loss := longitudinal_loss_w
	if loss < 0.0:
		loss = friction_power_w * ejection_fraction(axle_cfg, surface_name, longitudinal_slip_speed_m_s)
	var slip_heat := maxf(friction_power_w - loss, 0.0) * float(axle_cfg.get("slip_heat_efficiency", 0.0))
	var effective_tread_capacity_total := float(axle_cfg.get("tread_zone_heat_capacity_j_k", 1.0)) * (1.0 - wear_capacity_loss * wear)
	var tread_capacity := maxf(effective_tread_capacity_total / 3.0, 1.0)
	var carcass_capacity := maxf(float(axle_cfg.get("carcass_heat_capacity_j_k", 1.0)), 1.0)
	var gas_capacity := maxf(float(axle_cfg.get("gas_heat_capacity_j_k", 1.0)), 1.0)
	# Camber changes shoulder loading. Positive physical camber biases heat outward;
	# the center remains nearly neutral and total generated heat stays conserved.
	var shoulder_bias := clampf(camber_rad / deg_to_rad(8.0), -1.0, 1.0) * 0.18
	var heat_shares := [1.0 / 3.0 - shoulder_bias, 1.0 / 3.0, 1.0 / 3.0 + shoulder_bias]
	# Opcion 5c: conveccion dependiente de la velocidad del aire.
	# Combina avance del coche y centrifugacion de la rueda. Sin ganancia
	# configurada se conserva el comportamiento legacy constante.
	var base_air_total := float(axle_cfg.get("tread_to_air_w_k", 0.0))
	var conv_gain := maxf(float(axle_cfg.get("convection_velocity_gain_w_k", 0.0)), 0.0)
	var conv_alpha := clampf(float(axle_cfg.get("convection_alpha_airflow", 0.6)), 0.0, 1.0)
	var conv_ref := maxf(float(axle_cfg.get("convection_ref_speed_m_s", 20.0)), 1.0)
	var dyn_air_total := 0.0
	if conv_gain > 1e-9:
		var rim_speed := absf(wheel_omega_rad_s) * maxf(wheel_radius_m, 0.05)
		var v_air := conv_alpha * absf(speed_m_s) + (1.0 - conv_alpha) * rim_speed
		dyn_air_total = conv_gain * pow(v_air / conv_ref, 0.8)
	# Natural and forced convection relative to the reference air density.
	var relative_density := cooling_air_density(ambient_pressure_kpa, local_air) / 1.225
	var natural_scale := sqrt(relative_density)
	var air_conductance := (base_air_total * natural_scale + dyn_air_total * pow(relative_density, 0.8)) / 3.0
	var road_conductance := float(axle_cfg.get("road_conductance_w_k", 0.0)) / 3.0
	if surface_name == "Gravel" and compound.has("gravel_conductance_w_k"):
		road_conductance = float(compound.gravel_conductance_w_k) / 3.0
	road_conductance *= contact
	var carcass_conductance := effective_tread_to_carcass_w_k / 3.0
	var lateral_conductance := float(axle_cfg.get("lateral_tread_conductance_w_k", 0.0)) / 2.0
	# Balance por compuesto: el agua residual enfría aunque haya dejado de llover;
	# la nieve ligera/moderada también enfría. Ganancias por compuesto.
	var water_gain := 1.0
	var snow_gain := 1.0
	var deform_gain := 1.0
	if not compound.is_empty():
		water_gain = float(compound.get("water_cooling_gain", 1.0))
		snow_gain = float(compound.get("snow_cooling_gain", 1.0))
		# Lluvia acumula más calor en seco por deformación del dibujo.
		if local_water < 0.4 and local_snow < 0.3:
			deform_gain = float(compound.get("deformation_heating_dry", 1.0))
		else:
			deform_gain = float(compound.get("deformation_heating_wet", 1.0))
	# Opcion 5b: flexion lateral de tacos. Calor viscoelastico por deriva.
	var block_power := maxf(float(axle_cfg.get("block_bending_power_w", 0.0)), 0.0) * (1.0 - wear_block_loss * wear)
	var p_block := block_power * pow(absf(lateral_force_n) / 3000.0, 2.0) * (absf(wheel_omega_rad_s) / 90.0) * deform_gain
	var block_tread := p_block * clampf(float(compound.get("block_tread_fraction", 0.0)), 0.0, 1.0)
	var water_cool_w_k := local_water * 9.0 * water_gain * contact
	var snow_cool_w_k := local_snow * 7.0 * snow_gain * contact
	# Carga solar directa sobre la banda (superficie, no aire): el sol
	# caliente impide bajar la temperatura aunque se vaya rápido; en
	# climas fríos/nublados aporta casi nada.
	var solar_w := maxf(float(axle_cfg.get("tread_solar_absorption", 0.0)), 0.0) \
		* maxf(irradiance_w_m2, 0.0) \
		* maxf(float(axle_cfg.get("tread_solar_area_m2", 0.0)), 0.0)
	var prev_zones := zones.duplicate()
	for zone_index in 3:
		var zone_temperature := float(prev_zones[zone_index])
		var lateral_heat := 0.0
		if zone_index > 0:
			lateral_heat += lateral_conductance * (float(prev_zones[zone_index - 1]) - zone_temperature)
		if zone_index < 2:
			lateral_heat += lateral_conductance * (float(prev_zones[zone_index + 1]) - zone_temperature)
		var zone_to_carcass := carcass_conductance * (zone_temperature - carcass)
		var zone_heat := (slip_heat + block_tread) * float(heat_shares[zone_index]) + solar_w - zone_to_carcass
		zone_heat -= air_conductance * (zone_temperature - local_air)
		zone_heat -= road_conductance * (zone_temperature - local_ground)
		zone_heat -= (water_cool_w_k / 3.0) * (zone_temperature - minf(local_ground, local_air))
		zone_heat -= (snow_cool_w_k / 3.0) * (zone_temperature - minf(local_ground, 2.0))
		zone_heat += lateral_heat
		zones[zone_index] = clampf(zone_temperature + dt * zone_heat / tread_capacity, minf(zone_temperature, minf(local_air, local_ground) - 5.0), 150.0)
	tread = (float(zones[0]) + float(zones[1]) + float(zones[2])) / 3.0
	var hysteresis_eff := clampf(float(axle_cfg.get("carcass_hysteresis_efficiency", 0.55)), 0.0, 1.0)
	# Opcion 5a: histeresis de rodadura por carga vertical. Calienta el eje
	# cargado (delantero en frenada/apoyo) aunque no patine.
	var roll_hyst_coef := maxf(float(axle_cfg.get("rolling_hysteresis_coef", 0.0)), 0.0)
	var p_roll_hyst := roll_hyst_coef * maxf(normal_load_n, 0.0) * absf(longitudinal_speed_m_s) * deform_gain
	var next_carcass := carcass + dt * (tread_to_carcass + maxf(radial_damping_power_w, 0.0) * hysteresis_eff + p_roll_hyst + (p_block - block_tread) - carcass_to_gas - float(axle_cfg.get("carcass_to_air_w_k", 0.0)) * natural_scale * (carcass - local_air)) / carcass_capacity
	var next_gas := gas + dt * carcass_to_gas / gas_capacity
	state.tread_zones_c = zones
	state.tread_c = tread
	state.surface_c = state.tread_c
	state.carcass_c = clampf(next_carcass, -60.0, 180.0)
	state.gas_c = clampf(next_gas, -60.0, 180.0)
	advance_tire_pressure(index, dt if advance_pressure_leak else 0.0)
	var pressure_loss := float(state.pressure_loss_fraction)
	var carcass_failure := float(state.get("carcass_failure", 0.0))
	if pressure_loss >= 0.85 and normal_load_n > 0.0:
		var speed_factor := smoothstep(4.0, 22.0, speed_m_s)
		var load_factor := clampf(normal_load_n / 2500.0, 0.0, 2.0)
		var sliding := clampf(maxf(absf(longitudinal_slip_speed_m_s) / 5.0, friction_power_w / 3500.0), 0.0, 1.0)
		carcass_failure = minf(1.0, carcass_failure + dt * speed_factor * load_factor * lerpf(0.012, 0.16, sliding))
		state.carcass_failure = carcass_failure
		if carcass_failure >= 1.0:
			state.rim_deformation = minf(1.0, float(state.get("rim_deformation", 0.0)) + dt * speed_factor * maxf(load_factor - 1.25, 0.0) * 0.2)
	accumulate_tire_damage(state, friction_power_w, dt, compound, local_water)
	advance_brake_heat(index, braking_power_w, speed_m_s, dt, local_air, irradiance_w_m2)
	refresh_wheel_scalar_cache(index)


func advance_brake_heat(index: int, braking_power_w: float, speed_m_s: float, dt: float, local_air: float, irradiance_w_m2: float = 0.0) -> void:
	var state: Dictionary = tire_states[index]
	var disc_temperature := float(state.brake_disc_c)
	var heat_capacity := brake_disc_heat_capacity_j_k[index] if index < brake_disc_heat_capacity_j_k.size() else 2500.0
	var drum := drum_profiles[index]
	var body_c := float(state.get("brake_body_c", disc_temperature)) if not drum.is_empty() else disc_temperature
	var losses := _brake_heat_losses(index, body_c, speed_m_s, local_air, irradiance_w_m2)
	var cooling_w := float(losses.cooling_w)
	var heat_fraction := float(brake_thermal_config.get("braking_heat_fraction", 0.95))
	state.brake_heating_w = maxf(braking_power_w, 0.0) * clampf(heat_fraction, 0.0, 1.0)
	state.brake_cooling_w = cooling_w
	state.brake_convection_w_k = losses.convection_w_k
	var next_disc_temperature := disc_temperature + (float(state.brake_heating_w) - cooling_w) / heat_capacity * dt
	if not drum.is_empty():
		# Exact two-node solution with constant input and external losses over dt.
		var fraction := clampf(drum.inner_capacity_fraction, 0.01, 0.99)
		var inner_capacity := heat_capacity * fraction
		var body_capacity := heat_capacity - inner_capacity
		var rate := maxf(drum.conductance_w_k, 0.001) * (1.0 / inner_capacity + 1.0 / body_capacity)
		var equilibrium := (float(state.brake_heating_w) / inner_capacity + cooling_w / body_capacity) / rate
		var gap := lerpf(disc_temperature - body_c, equilibrium, 1.0 - exp(-rate * dt))
		var mean_c := lerpf(body_c, disc_temperature, fraction) + (float(state.brake_heating_w) - cooling_w) * dt / heat_capacity
		next_disc_temperature = mean_c + (1.0 - fraction) * gap
		body_c = mean_c - fraction * gap
	state.brake_disc_c = clampf(next_disc_temperature, -60.0, 1200.0)
	state.brake_body_c = clampf(body_c, -60.0, 1200.0) if not drum.is_empty() else state.brake_disc_c
	# Actual solver work, not pedal position: holding a stopped wheel causes no wear.
	var hot_start := float(brake_wear_config.get("overheat_start_c", 550.0))
	var hot_full := maxf(float(brake_wear_config.get("overheat_full_c", 800.0)), hot_start + 1.0)
	var heat_severity := clampf((0.5 * (disc_temperature + float(state.brake_disc_c)) - hot_start) / (hot_full - hot_start), 0.0, 1.0)
	var heat_multiplier := lerpf(1.0, maxf(float(brake_wear_config.get("maximum_heat_multiplier", 3.0)), 1.0), heat_severity)
	var wear_energy := maxf(braking_power_w, 0.0) * dt
	var axle_wear_multiplier := maxf(float(brake_wear_config.get("front_wear_multiplier", 1.0)), 0.0) if index < 2 else 1.0
	var wear_rate := maxf(float(brake_wear_config.get("wear_per_j", 2.0e-8)), 0.0) * axle_wear_multiplier
	var wear_increment := wear_energy * wear_rate * heat_multiplier * NATURAL_WEAR_MULTIPLIER * BRAKE_WEAR_MULTIPLIER
	brake_wear_fraction[index] = clampf(brake_wear_fraction[index] + wear_increment, 0.0, 1.0)
	tire_states[index] = state

# Presión manométrica desde referencia en frío (hallazgo 7, §1):
# única función pura del modelo térmico. Entradas: referencia en frío,
# temperatura de referencia, temperatura del gas, presión atmosférica y
# pérdida acumulada. El avance de la fuga va por separado en
# advance_tire_pressure(); el resto de llamadas (garaje, vivo, reset)
# solo fijan referencia y recalculan con la pérdida existente.
static func gauge_pressure_from_reference(
	cold_bar_gauge: float,
	reference_temp_c: float,
	gas_c: float,
	atmosphere_bar: float,
	loss_fraction: float
) -> float:
	var reference_absolute := float(cold_bar_gauge) + float(atmosphere_bar)
	var reference_kelvin := maxf(float(reference_temp_c) + 273.15, 1.0)
	var current_kelvin := maxf(float(gas_c) + 273.15, 1.0)
	var loss := clampf(float(loss_fraction), 0.0, 1.0)
	return (1.0 - loss) * clampf(
		reference_absolute * current_kelvin / reference_kelvin - float(atmosphere_bar),
		0.0,
		4.0
	)


# Recalcula la presión manométrica con la referencia, gas y pérdida
# vigentes, sin avanzar la fuga. Usar tras cambiar referencia o temperatura.
func recalculate_tire_pressure(index: int) -> void:
	if index < 0 or index >= tire_states.size():
		return
	var state: Dictionary = tire_states[index]
	var atmosphere_bar := float(_axle_pressure_config(index).get("atmospheric_pressure_kpa", 101.325)) / 100.0
	state.pressure_bar_gauge = gauge_pressure_from_reference(
		float(state.get("pressure_reference_bar_gauge", 1.8)),
		float(state.get("pressure_reference_temp_c", 25.0)),
		float(state.get("gas_c", 25.0)),
		atmosphere_bar,
		float(state.get("pressure_loss_fraction", 0.0))
	)
	tire_states[index] = state
	refresh_wheel_scalar_cache(index)


# Fija la referencia en frío y recalcula con la pérdida existente.
# Conserva gas, fuga acumulada (pressure_loss_fraction) y tasa de fuga
# (leak_per_second): la rueda montada no pierde ni gana daño por el reglaje.
func set_pressure_reference(index: int, cold_bar_gauge: float, reference_temp_c: float) -> void:
	if index < 0 or index >= tire_states.size():
		return
	var state: Dictionary = tire_states[index]
	state.pressure_reference_bar_gauge = float(cold_bar_gauge)
	state.pressure_reference_temp_c = float(reference_temp_c)
	tire_states[index] = state
	recalculate_tire_pressure(index)


func advance_tire_pressure(index: int, dt: float) -> void:
	var state: Dictionary = tire_states[index]
	var pressure_loss := clampf(float(state.get("pressure_loss_fraction", 0.0)) + float(state.get("leak_per_second", 0.0)) * maxf(dt, 0.0), 0.0, 1.0)
	state.pressure_loss_fraction = pressure_loss
	tire_states[index] = state
	recalculate_tire_pressure(index)


func accumulate_tire_damage(state: Dictionary, friction_power_w: float, dt: float, selected_compound: Dictionary = {}, water_mm: float = 0.0) -> void:
	var compound := active_compound if selected_compound.is_empty() else selected_compound
	dt = maxf(dt, 0.0) / maxf(float(compound_catalog.get("durability_life_scale", 1.0)), 0.01)
	# Power * seconds is joules. The legacy key was misnamed but used /J.
	var wear_rate := maxf(float(compound.get("wear_per_j", compound.get("wear_per_mj", 1.0e-9))), 0.0)
	var abrasion_multiplier := lerpf(maxf(float(compound.get("dry_wear_multiplier", 1.0)), 0.0), maxf(float(compound.get("wet_wear_multiplier", 1.0)), 0.0), smoothstep(0.1, 1.0, water_mm))
	state.wear_fraction = clampf(float(state.get("wear_fraction", 0.0)) + maxf(friction_power_w, 0.0) * maxf(dt, 0.0) * wear_rate * abrasion_multiplier * NATURAL_WEAR_MULTIPLIER, 0.0, 1.0)
	var hottest := float(state.tread_c)
	for temperature in state.get("tread_zones_c", []):
		hottest = maxf(hottest, float(temperature))
	var start := float(compound.get("thermal_damage_start_c", compound.get("overheat_tread_c", 100.0)))
	var reference := maxf(float(compound.get("thermal_damage_excess_reference_c", 20.0)), 0.001)
	var severity := pow(maxf(hottest - start, 0.0) / reference, maxf(float(compound.get("thermal_damage_exponent", 2.0)), 0.1))
	var rate := maxf(float(compound.get("thermal_damage_rate_per_s", 0.0)), 0.0)
	state.thermal_damage_fraction = clampf(float(state.get("thermal_damage_fraction", 0.0)) + severity * rate * maxf(dt, 0.0), 0.0, 1.0)


func _brake_heat_losses(index: int, temperature_c: float, speed_m_s: float, air_c: float, irradiance_w_m2: float = 0.0) -> Dictionary:
	var axle := "front" if index < 2 else "rear"
	var rotor: Dictionary = brake_thermal_config.get(axle, {})
	var length_m := maxf(float(rotor.get("rotor_outer_diameter_m", 0.245)), 0.01)
	var area := brake_disc_area_m2[index]
	var disc_k := temperature_c + 273.15
	var air_k := air_c + 273.15
	var film_k := maxf(0.5 * (disc_k + air_k), 200.0)
	# Same local pressure, different film and intake temperatures.
	var pressure_pa := ambient_pressure_kpa * 1000.0
	var viscosity := 1.716e-5 * pow(film_k / 273.15, 1.5) * 383.55 / (film_k + 110.4)
	var density := pressure_pa / (287.05 * film_k)
	var conductivity := 0.02624 * pow(film_k / 300.0, 0.85)
	var prandtl := 1005.0 * viscosity / conductivity
	var nu := viscosity / density
	var local_speed := absf(speed_m_s) * clampf(float(rotor.get("installation_airflow_scale", 0.6)), 0.0, 1.0)
	var reynolds := local_speed * length_m / nu
	# Flat-plate equivalent for the exposed annular faces, not a duct model.
	# ASHRAE/Incropera average laminar and transitional correlations.
	var forced_nusselt := 0.664 * sqrt(reynolds) * pow(prandtl, 1.0 / 3.0)
	if reynolds > 500000.0:
		forced_nusselt = (0.037 * pow(reynolds, 0.8) - 871.0) * pow(prandtl, 1.0 / 3.0)
	var delta_t := temperature_c - air_c
	var diffusivity := conductivity / (density * 1005.0)
	var rayleigh := 9.80665 * absf(delta_t) * pow(length_m, 3.0) / (film_k * nu * diffusivity)
	# Churchill-Chu vertical-surface approximation for stationary cooling.
	var natural_nusselt := pow(0.825 + 0.387 * pow(rayleigh, 1.0 / 6.0) / pow(1.0 + pow(0.492 / prandtl, 9.0 / 16.0), 8.0 / 27.0), 2.0)
	var conductance := area * conductivity / length_m * maxf(natural_nusselt, forced_nusselt)
	var duct: Dictionary = brake_thermal_config.get(axle + "_duct", {})
	if float(duct.get("opening", 0.0)) > 0.0:
		var flow := _cooling_duct(duct, pressure_pa / maxf(287.05 * air_k, 1.0), speed_m_s)
		conductance += float(flow.conductance) * clampf(float(duct.get("rotor_cooling_fraction", 1.0)), 0.0, 1.0)
	conductance *= 1.0 - DIRT_BRAKE_BLOCKAGE * dirt_brakes[index]
	var view_factor := clampf(float(rotor.get("rotor_radiation_ambient_view_factor", 0.4)), 0.0, 1.0)
	var radiation := brake_disc_emissivity[index] * 5.670374419e-8 * area * view_factor * (pow(disc_k, 4.0) - pow(air_k, 4.0))
	# Soak solar del disco: relevante parado o a baja velocidad; con flujo
	# de aire dominante desaparece. Resta enfriamiento neto (calienta).
	var speed_gate := 1.0 - smoothstep(3.0, 12.0, absf(speed_m_s))
	var solar_w := brake_disc_emissivity[index] * view_factor * maxf(irradiance_w_m2, 0.0) \
		* area * maxf(float(rotor.get("rotor_solar_soak_k", 0.0)), 0.0) * speed_gate
	return {"cooling_w": conductance * delta_t + radiation - solar_w, "convection_w_k": conductance}


func tire_grip_factor(index: int) -> float:
	if index < 0 or index >= tire_states.size():
		return 1.0
	var compound := compound_for_wheel(index)
	var axle_cfg := _axle_tire_config(index)
	var state: Dictionary = tire_states[index]
	var optimum := float(axle_cfg.get("optimal_tread_temperature_c", 50.0))
	var half_window := float(axle_cfg.get("optimal_tread_window_c", 50.0)) * 0.5
	var upper := optimum + half_window
	var lower := optimum - half_window
	var tread := float(state.tread_c)
	var overheat := float(axle_cfg.get("overheat_tread_temperature_c", 100.0))
	var thermal_factor := 1.0
	var cold_ramp := maxf(float(compound.get("cold_grip_ramp_c", 30.0)), 0.001)
	var cold_floor := clampf(float(compound.get("cold_grip_floor", 0.80)), 0.0, 1.0)
	if tread < lower:
		thermal_factor = lerpf(cold_floor, 1.0, clampf((tread - (lower - cold_ramp)) / cold_ramp, 0.0, 1.0))
	elif tread > upper:
		thermal_factor = 1.0 - clampf(float(compound.get("overheat_grip_loss", 0.25)), 0.0, 1.0) * clampf((tread - upper) / maxf(overheat - upper, 1.0), 0.0, 1.0)
	# Exponentes opt-in: default 1.0 = lineal, bit-idéntico al anterior.
	var wear_exp := clampf(float(compound.get("wear_grip_exponent", 1.0)), 0.5, 3.0)
	var wear_factor := 1.0 - clampf(float(compound.get("wear_grip_loss", 0.25)), 0.0, 1.0) * pow(clampf(float(state.wear_fraction), 0.0, 1.0), wear_exp)
	var damage_exp := clampf(float(compound.get("thermal_damage_grip_exponent", 1.0)), 0.5, 3.0)
	var damage_factor := 1.0 - clampf(float(compound.get("thermal_damage_grip_loss", 0.35)), 0.0, 1.0) * pow(clampf(float(state.get("thermal_damage_fraction", 0.0)), 0.0, 1.0), damage_exp)
	var puncture_factor := lerpf(1.0, 0.35, clampf(float(state.get("pressure_loss_fraction", 0.0)), 0.0, 1.0))
	var rim_factor := lerpf(1.0, 0.85, clampf(float(state.get("rim_deformation", 0.0)), 0.0, 1.0))
	var carcass_factor := lerpf(1.0, 0.55, clampf(float(state.get("carcass_failure", 0.0)), 0.0, 1.0))
	if float(state.get("carcass_failure", 0.0)) >= 1.0:
		carcass_factor = 0.30
	return thermal_factor * wear_factor * damage_factor * puncture_factor * rim_factor * carcass_factor


func brake_wear_factor(index: int) -> float:
	var loss := clampf(float(brake_wear_config.get("maximum_torque_loss", 0.65)), 0.0, 1.0)
	var exponent := maxf(float(brake_wear_config.get("response_exponent", 1.5)), 0.1)
	return 1.0 - loss * pow(brake_wear_fraction[index], exponent)


func brake_fade_factor(index: int) -> float:
	var temperature := float(tire_states[index].brake_disc_c)
	var start := float(brake_thermal_config.get("fade_start_temperature_c", 550.0))
	var critical := float(brake_thermal_config.get("critical_temperature_c", 750.0))
	var minimum := float(brake_thermal_config.get("minimum_fade_efficiency", 0.5))
	var cold_efficiency := float(brake_thermal_config.get("cold_efficiency", 0.85))
	var optimal_minimum := float(brake_thermal_config.get("optimal_min_temperature_c", 150.0))
	if temperature < optimal_minimum:
		return lerpf(clampf(cold_efficiency, 0.0, 1.0), 1.0, clampf(temperature / maxf(optimal_minimum, 1.0), 0.0, 1.0))
	if temperature <= start:
		return 1.0
	return lerpf(1.0, clampf(minimum, 0.0, 1.0), clampf((temperature - start) / maxf(critical - start, 1.0), 0.0, 1.0))


func advance_fuel(engine_power_w: float, delta: float) -> float:
	# Profile-specific consumption with an idle floor while fuel is available.
	var kg_per_second := _fuel_rate_kg_s(engine_power_w)
	var burn := kg_per_second * maxf(delta, 0.0) / maxf(fuel_density_kg_litre, 0.000001)
	var actual_burn := minf(fuel_remaining_litres, burn)
	fuel_remaining_litres -= actual_burn
	fuel_burned_litres += actual_burn
	return actual_burn


func get_fuel_state_snapshot() -> Dictionary:
	return {
		"remaining_litres": fuel_remaining_litres,
		"capacity_litres": fuel_capacity_litres,
		"remaining_kg": fuel_remaining_litres * fuel_density_kg_litre,
		"capacity_kg": fuel_capacity_litres * fuel_density_kg_litre,
		"burned_litres": fuel_burned_litres,
	}


func get_engine_thermal_state_snapshot() -> Dictionary:
	var snapshot := {
		"air_cooled": bool(engine_config.get("air_cooled", false)),
		"cooling_damage_label": cooling_damage_label(),
		"cooling": {"oil_valve": oil_valve, "air_flap": air_flap, "pump_flow": pump_flow,
			"combustion_w": combustion_w, "friction_w": friction_w},
		"block": {"temperature_c": engine_block_temperature_c},
		"water": {
			"thermostat_opening": thermostat_opening,
			"radiator_opening": engine_config.get("water_cooling_duct", {}).get("opening", 0.0),
			"temperature_c": water_temperature_c,
			"optimal_min_c": engine_config.get("water_optimal_minimum_temperature_celsius"),
			"optimal_max_c": engine_config.get("water_optimal_maximum_temperature_celsius"),
			"derating_c": engine_config.get("water_hot_derating_temperature_celsius"),
			"critical_c": engine_config.get("water_critical_temperature_celsius"),
		},
		"oil": {
			"temperature_c": oil_temperature_c,
			"pressure_bar": oil_pressure_bar,
			"healthy_pressure_bar": oil_healthy_pressure_bar,
			"pressure_state": oil_pressure_state(),
			"optimal_min_c": engine_config.get("oil_optimal_minimum_temperature_celsius"),
			"optimal_max_c": engine_config.get("oil_optimal_maximum_temperature_celsius"),
			"derating_c": engine_config.get("oil_hot_derating_temperature_celsius"),
			"critical_c": engine_config.get("oil_critical_temperature_celsius"),
		},
		"available_torque_fraction": available_engine_torque_fraction,
		"cooling_drag_force_n": cooling_drag_force_n,
		"radiator_damage": radiator_damage,
		"air_cooling_damage": air_cooling_damage,
		"engine_damage": engine_damage,
		"radiator_damage_percent": radiator_damage * 100.0,
		"engine_damage_percent": engine_damage * 100.0,
		"overheat_exposure_s": overheat_exposure_s,
		"high_rpm_exposure_s": high_rpm_exposure_s,
	}
	if snapshot.air_cooled:
		snapshot.erase("water")
		snapshot["block"] = {
			"temperature_c": engine_block_temperature_c,
			"optimal_min_c": AIR_COOLED_BLOCK_OPTIMAL_MIN_C,
			"optimal_max_c": AIR_COOLED_BLOCK_OPTIMAL_MAX_C,
			"derating_c": AIR_COOLED_BLOCK_DERATING_C,
			"critical_c": AIR_COOLED_BLOCK_CRITICAL_C,
		}
	return snapshot


func get_tire_thermal_state_snapshot(index: int) -> Dictionary:
	if index < 0 or index >= tire_states.size():
		return {}
	var state: Dictionary = tire_states[index]
	return {
		"surface_c": state.surface_c,
		"tread_c": state.tread_c,
		"tread_inner_c": float(state.tread_zones_c[0]),
		"tread_center_c": float(state.tread_zones_c[1]),
		"tread_outer_c": float(state.tread_zones_c[2]),
		"carcass_c": state.carcass_c,
		"gas_c": state.gas_c,
		"pressure_bar_gauge": state.pressure_bar_gauge,
		"pressure_kpa_gauge": float(state.pressure_bar_gauge) * 100.0,
		"leak_per_second": state.get("leak_per_second", 0.0),
		"rim_deformation": state.get("rim_deformation", 0.0),
		"carcass_failure": state.get("carcass_failure", 0.0),
		"pressure_loss_fraction": state.get("pressure_loss_fraction", 0.0),
		"wear_fraction": state.wear_fraction,
		"thermal_damage_fraction": state.get("thermal_damage_fraction", 0.0),
		"brake_disc_c": state.brake_disc_c,
		"brake_wear_fraction": brake_wear_fraction[index],
		"brake_wear_factor": brake_wear_factor(index),
		"brake_heating_w": state.get("brake_heating_w", 0.0),
		"brake_cooling_w": state.get("brake_cooling_w", 0.0),
		"brake_convection_w_k": state.get("brake_convection_w_k", 0.0),
		"grip_factor": tire_grip_factor(index),
		"brake_fade_factor": brake_fade_factor(index),
	}


func _update_torque_derating() -> void:
	var water_fraction := _temperature_torque_fraction(
		water_temperature_c,
		float(engine_config.get("water_optimal_minimum_temperature_celsius", 80.0)),
		float(engine_config.get("water_hot_derating_temperature_celsius", 110.0)),
		float(engine_config.get("water_critical_temperature_celsius", 120.0)),
		float(engine_config.get("water_minimum_cold_engine_torque_fraction", 0.96))
	)
	var oil_fraction := _temperature_torque_fraction(
		oil_temperature_c,
		float(engine_config.get("oil_optimal_minimum_temperature_celsius", 95.0)),
		float(engine_config.get("oil_hot_derating_temperature_celsius", 130.0)),
		float(engine_config.get("oil_critical_temperature_celsius", 145.0)),
		float(engine_config.get("oil_minimum_cold_engine_torque_fraction", 0.88))
	)
	if bool(engine_config.get("air_cooled", false)):
		water_fraction = _temperature_torque_fraction(
			engine_block_temperature_c, AIR_COOLED_BLOCK_OPTIMAL_MIN_C,
			AIR_COOLED_BLOCK_DERATING_C, AIR_COOLED_BLOCK_CRITICAL_C, 0.96
		)
	var thermal_torque_fraction := clampf(minf(water_fraction, oil_fraction), float(engine_config.get("minimum_hot_engine_torque_fraction", 0.70)), 1.0)
	var thermal_damage_cfg: Dictionary = damage_config.get("thermal", {})
	var permanent_min_factor := float(thermal_damage_cfg.get("permanent_minimum_torque_factor", 0.70))
	var min_torque_floor := float(thermal_damage_cfg.get("minimum_torque_factor", 0.60))
	var permanent_torque_fraction := lerpf(1.0, permanent_min_factor, engine_damage)
	available_engine_torque_fraction = clampf(thermal_torque_fraction * permanent_torque_fraction, min_torque_floor, 1.0)


func _temperature_torque_fraction(temperature: float, optimum_min: float, hot: float, critical: float, minimum_cold: float) -> float:
	var minimum_hot := float(engine_config.get("minimum_hot_engine_torque_fraction", 0.70))
	if temperature < optimum_min:
		var cold_fraction := clampf((optimum_min - temperature) / 45.0, 0.0, 1.0)
		return clampf(1.0 - (1.0 - minimum_cold) * cold_fraction, minimum_hot, 1.0)
	if temperature <= hot:
		return 1.0
	var hot_fraction := pow(clampf((temperature - hot) / maxf(critical - hot, 1.0), 0.0, 1.0), 1.35)
	return clampf(1.0 - (1.0 - minimum_hot) * hot_fraction, minimum_hot, 1.0)


func _cooling_duct(duct: Dictionary, density: float, speed: float) -> Dictionary:
	var rho := clampf(density, 0.5, 1.6)
	var vehicle_speed := absf(speed)
	var opening := clampf(float(duct.get("opening", 0.0)), 0.0, 1.0)
	var area := maxf(float(duct.get("maximum_inlet_area_square_meters", duct.get("max_inlet_area_m2_per_wheel", 0.0))), 0.0) * pow(opening, clampf(float(duct.get("area_response_exponent", 1.0)), 0.05, 5.0))
	var dynamic_pressure := 0.5 * rho * vehicle_speed * vehicle_speed
	var pressure_delta := dynamic_pressure * maxf(float(duct.get("pressure_recovery", 0.0)), 0.0)
	var discharge := maxf(float(duct.get("discharge_coefficient", 0.0)), 0.0)
	var mass_flow := discharge * area * sqrt(2.0 * rho * pressure_delta) if area > 0.0 and pressure_delta > 0.0 else 0.0
	var capacity_rate := mass_flow * maxf(float(duct.get("air_specific_heat_joules_per_kilogram_kelvin", duct.get("air_specific_heat_j_kg_k", 0.0))), 0.0)
	var exchanger := maxf(float(duct.get("heat_exchanger_conductance_watts_per_kelvin", duct.get("heat_exchanger_ua_w_k", 0.0))), 0.0)
	var conductance := capacity_rate * (1.0 - exp(-exchanger / capacity_rate)) if capacity_rate > 1.0e-9 and exchanger > 0.0 else 0.0
	var drag := dynamic_pressure * maxf(float(duct.get("drag_coefficient", 0.0)), 0.0) * area
	return {"conductance": conductance, "drag": drag}


func compound_for_wheel(index: int) -> Dictionary:
	return wheel_compounds[index] if index >= 0 and index < wheel_compounds.size() else active_compound

func set_wheel_compound(index: int, compound_id: String) -> bool:
	if index < 0 or index >= 4:
		push_warning("Invalid wheel index: " + str(index))
		return false
	# Contrato catálogo vacío §4.6: mismo fallback que set_compound.
	var cat: Dictionary = compound_catalog if not compound_catalog.is_empty() else RallyTireCompound.load_catalog()
	var definitions: Dictionary = cat.get("compounds", {})
	if not definitions.has(compound_id):
		push_warning("Unknown wheel compound: " + compound_id)
		return false
	compound_catalog = cat
	wheel_compounds = _ensure_four_compounds(cat, compound_id)
	var selected: Dictionary = (definitions[compound_id] as Dictionary).duplicate(true)
	selected["id"] = compound_id
	wheel_compounds[index] = selected
	if active_compound.is_empty() or not definitions.has(active_compound_id):
		active_compound_id = compound_id
		active_compound = (definitions[compound_id] as Dictionary).duplicate(true)
	_rebuild_wheel_config_cache()
	return true


func _rebuild_wheel_config_cache() -> void:
	for i in 4:
		_resolved_wheel_configs[i] = _build_axle_tire_config(i)
		cached_optimal_carcass_c[i] = float(_resolved_wheel_configs[i].get("optimal_carcass_temperature_c", 60.0))
	_resolved_configs_valid = true
	for i in mini(4, tire_states.size()):
		refresh_wheel_scalar_cache(i)


func refresh_wheel_scalar_cache(index: int) -> void:
	if index < 0 or index >= 4 or index >= tire_states.size():
		return
	var state: Dictionary = tire_states[index]
	cached_pressure_kpa[index] = float(state.get("pressure_bar_gauge", 1.8)) * 100.0
	cached_carcass_c[index] = float(state.get("carcass_c", 25.0))
	cached_grip_factor[index] = tire_grip_factor(index)


func optimal_carcass_temperature(index: int) -> float:
	if _resolved_configs_valid and index >= 0 and index < 4:
		return cached_optimal_carcass_c[index]
	return float(_axle_tire_config(index).get("optimal_carcass_temperature_c", 60.0))


func _axle_tire_config(index: int) -> Dictionary:
	if _resolved_configs_valid and index >= 0 and index < 4:
		return _resolved_wheel_configs[index]
	return _build_axle_tire_config(index)


func _build_axle_tire_config(index: int) -> Dictionary:
	var base := tire_config_front if index < 2 else tire_config_rear
	var cfg: Dictionary = (base if not base.is_empty() else tire_config).duplicate()
	var compound := compound_for_wheel(index)
	var aliases := {"optimal_tread_temperature_c": "tread_optimum_c", "optimal_tread_window_c": "tread_window_c", "overheat_tread_temperature_c": "overheat_tread_c", "optimal_carcass_temperature_c": "carcass_optimum_c"}
	for key in aliases:
		if compound.has(aliases[key]):
			cfg[key] = compound[aliases[key]]
	for key in compound:
		if cfg.has(key):
			cfg[key] = compound[key]
	return cfg


func _axle_pressure_config(index: int) -> Dictionary:
	if index < 2:
		return pressure_config_front if not pressure_config_front.is_empty() else pressure_config
	return pressure_config_rear if not pressure_config_rear.is_empty() else pressure_config


func _axle_pressure_mechanics(index: int) -> Dictionary:
	if index < 2:
		return pressure_mechanics_front if not pressure_mechanics_front.is_empty() else pressure_mechanics
	return pressure_mechanics_rear if not pressure_mechanics_rear.is_empty() else pressure_mechanics


static func _merged_config(global_dict: Dictionary, axle_override: Variant) -> Dictionary:
	var out := (global_dict as Dictionary).duplicate(true) if global_dict is Dictionary else { }
	if axle_override is Dictionary:
		for k in (axle_override as Dictionary):
			out[k] = (axle_override as Dictionary)[k]
	return out
