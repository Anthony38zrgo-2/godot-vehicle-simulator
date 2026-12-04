class_name RallySurfaceModel
extends RefCounted
## Modelo local de superficie por zona: temperatura de superficie (suelo),
## agua superficial (mm), saturación del suelo, nieve acumulada (mm eq. agua)
## y nieve efectiva sobre el contacto. La humedad relativa del aire es otro
## dato; no equivale a carretera mojada.
##
## Evoluciona por balance de energía (aporte solar menos intercambio con
## aire, lluvia/nieve y evaporación) y balance hídrico (precipitación/deshielo
## menos drenaje/evaporación). Todas las zonas evolucionan según el reloj
## ambiental común, incluyendo las no visitadas, con pasos acotados
## independientes del FPS. En pausa/reglaje/carga no avanza.

const ROAD_SURFACE_WATER_SCALE := 0.5
const ROAD_MAX_WATER_MM := 7.5

var zones: Array = []
var surface_profiles: Dictionary = {}
var regional_id: String = "russia_summer"
var valid: bool = false
var procedural_mode: bool = false
var fixed_snapshot_mode: bool = false
var procedural_engine: RefCounted = null
var procedural_surface_type: String = "asphalt"
var loose_gravel_scale := 1.0


func configure_from_schedule(entry: Dictionary, catalog: Dictionary) -> bool:
	zones.clear()
	surface_profiles.clear()
	procedural_mode = false
	fixed_snapshot_mode = false
	procedural_engine = null
	valid = false
	if entry.is_empty():
		return false
	regional_id = str(entry.get("regional_profile", "russia_summer"))
	var regional: Dictionary = ((catalog.get("regional_profiles", {}) as Dictionary).get(regional_id, {}) as Dictionary)
	if regional.is_empty():
		return false
	surface_profiles = ((regional.get("surface_profiles", {}) as Dictionary).duplicate(true))
	for z in (entry.get("zones", []) as Array):
		var zd: Dictionary = (z as Dictionary).duplicate(true)
		zones.append({
			"zone_index": int(zd.get("zone_index", 0)),
			"air_c": float(zd.get("initial_air_c", 15.0)),
			"ground_c": float(zd.get("initial_ground_c", 15.0)),
			"water_mm": float(zd.get("initial_water_mm", 0.0)),
			"saturation": clampf(float(zd.get("initial_saturation", 0.1)), 0.0, 1.0),
			"snow_mm": float(zd.get("initial_snow_mm", 0.0)),
			"climate": (zd.get("climate", {}) as Dictionary).duplicate(true),
			"precipitation_kind": str(zd.get("precipitation_kind", "none")),
			"start_distance_m": float(zd.get("start_distance_m", 0.0)),
			"end_distance_m": float(zd.get("end_distance_m", 0.0)),
			"length_m": float(zd.get("length_m", 1.0)),
			"blend_length_m": float(zd.get("blend_length_m", 50.0)),
		})
	valid = zones.size() == 3
	return valid


func configure_procedural(engine: RefCounted, surface_type: String = "asphalt") -> bool:
	zones.clear()
	surface_profiles.clear()
	valid = false
	procedural_mode = false
	fixed_snapshot_mode = false
	procedural_engine = null
	if engine == null or not bool(engine.call("is_configured")):
		return false
	var res: Variant = engine.call("configure_surface", surface_type)
	if not res is Dictionary or not bool((res as Dictionary).get("ok", false)):
		return false
	procedural_engine = engine
	procedural_surface_type = surface_type
	procedural_mode = true
	fixed_snapshot_mode = false
	valid = true
	return true


func configure_five_sector_snapshot(engine: RefCounted, surface_type: String = "asphalt") -> bool:
	zones.clear()
	surface_profiles.clear()
	valid = false
	procedural_mode = false
	fixed_snapshot_mode = false
	procedural_engine = null
	if engine == null or not bool(engine.call("is_configured")):
		return false
	procedural_engine = engine
	procedural_surface_type = surface_type
	procedural_mode = true
	fixed_snapshot_mode = true
	valid = true
	return true


func zone_count() -> int:
	return zones.size()


static func _project_road_water_state(state: Dictionary) -> Dictionary:
	var raw_water := maxf(float(state.get("water_mm", 0.0)), 0.0)
	state["puddle_water_mm"] = raw_water
	state["water_mm"] = clampf(raw_water * ROAD_SURFACE_WATER_SCALE, 0.0, ROAD_MAX_WATER_MM)
	return state


func state_for_zone(zi: int) -> Dictionary:
	if zi < 0 or zi >= zones.size():
		return {}
	return _project_road_water_state((zones[zi] as Dictionary).duplicate(true))


## Muestreo batch nativo para 4 ruedas (40 floats: 10 por rueda) sin VarDictionary.
func sample_4wheels_packed(progress4: PackedFloat32Array, lateral4: PackedFloat32Array, loaded_mask: int) -> PackedFloat32Array:
	if not procedural_mode or procedural_engine == null or not procedural_engine.has_method(&"sample_4wheels_packed"):
		return PackedFloat32Array()
	var packed: PackedFloat32Array = procedural_engine.call("sample_4wheels_packed", progress4, lateral4, loaded_mask)
	if packed.size() >= 40 and not is_equal_approx(loose_gravel_scale, 1.0):
		for i in 4:
			if (loaded_mask & (1 << i)) != 0:
				var base := i * 10
				packed[base + 7] *= loose_gravel_scale
				packed[base + 8] *= loose_gravel_scale
	return packed


## Interpolación espacial continua en límites de zona (smoothstep sobre la franja de
## mezcla). Las franjas son interpolación progresiva, no otra zona.
func blended_state_at_distance(dist_m: float, lateral_t: float = 0.0) -> Dictionary:
	if procedural_mode and procedural_engine != null:
		return _procedural_state_at(dist_m, lateral_t)
	if zones.is_empty():
		return {}
	var zi := zone_index_at_distance(dist_m)
	# Buscar si estamos dentro de la franja de mezcla entre zonas contiguas.
	for boundary_index in range(1, zones.size()):
		var prev_z: Dictionary = zones[boundary_index - 1]
		var next_z: Dictionary = zones[boundary_index]
		var boundary: float = float(next_z.get("start_distance_m", 0.0))
		var blend: float = minf(float(prev_z.get("blend_length_m", 50.0)), float(next_z.get("blend_length_m", 50.0)))
		var c_prev: float = float(prev_z.get("start_distance_m", 0.0)) + float(prev_z.get("length_m", 0.0)) * 0.5
		var c_next: float = float(next_z.get("start_distance_m", 0.0)) + float(next_z.get("length_m", 0.0)) * 0.5
		var span: float = maxf(c_next - c_prev, 10.0)
		blend = clampf(maxf(blend, span * 0.75), 50.0, span)
		var half := blend * 0.5
		if absf(dist_m - boundary) <= half and half > 0.01:
			var t := smoothstep(0.0, 1.0, clampf((dist_m - (boundary - half)) / (half * 2.0), 0.0, 1.0))
			return _project_road_water_state(_lerp_states(prev_z, next_z, t))
	return _project_road_water_state((zones[zi] as Dictionary).duplicate(true))


func zone_index_at_distance(dist_m: float) -> int:
	if procedural_mode or zones.is_empty():
		return 0
	for i in zones.size():
		var z: Dictionary = zones[i]
		if dist_m < float(z.get("end_distance_m", INF)) or i == zones.size() - 1:
			if dist_m >= float(z.get("start_distance_m", 0.0)) or i == 0:
				return i
	# Fuera de rango: sujetar al extremo más próximo (salida de carretera).
	if dist_m < float((zones[0] as Dictionary).get("start_distance_m", 0.0)):
		return 0
	return zones.size() - 1


static func _lerp_states(a: Dictionary, b: Dictionary, t: float) -> Dictionary:
	var out := (a as Dictionary).duplicate(true)
	for k in ["air_c", "ground_c", "water_mm", "saturation", "snow_mm"]:
		out[k] = lerpf(float(a.get(k, 0.0)), float(b.get(k, 0.0)), t)
	# El clima también se mezcla para irradiancia/precipitación visual.
	var ca: Dictionary = a.get("climate", {})
	var cb: Dictionary = b.get("climate", {})
	var mixed := {}
	for ck in ca:
		if cb.has(ck):
			if ck == "wind_direction_deg":
				var diff := fposmod(float(cb[ck]) - float(ca[ck]) + 180.0, 360.0) - 180.0
				mixed[ck] = fposmod(float(ca[ck]) + diff * t, 360.0)
			else:
				mixed[ck] = lerpf(float(ca[ck]), float(cb[ck]), t)
		else:
			mixed[ck] = ca[ck]
	out["climate"] = mixed
	out["blend_t"] = t
	out["blend_from"] = a.get("zone_index", 0)
	out["blend_to"] = b.get("zone_index", 0)
	out["zone_index"] = a.get("zone_index", 0) if t < 0.5 else b.get("zone_index", 0)
	return out


## Avanza todas las zonas según el reloj ambiental común. Llamar solo cuando
## el reloj avanza (no en pausa/reglaje/carga). Usa pasos acotados.
func _procedural_state_at(dist_m: float, lateral_t: float = 0.0) -> Dictionary:
	var s_var: Variant = procedural_engine.call("sample_surface_at", dist_m, lateral_t)
	if not s_var is Dictionary:
		return {}
	var s := s_var as Dictionary
	if not bool(s.get("ok", false)):
		return {}
	var cloud := float(s.get("cloud_cover", 0.3))
	var precip_total := float(s.get("precip_total_mm_h", 0.0))
	var air_c := float(s.get("air_c", 10.0))
	var irr := float(s.get("irradiance_w_m2", 0.0))
	var wind_spd := float(s.get("wind_m_s", 0.0))
	var wind_deg := float(s.get("wind_direction_deg", 0.0))
	var fog_est := clampf(cloud * 0.0018 + smoothstep(0.15, 5.5, precip_total) * 0.0028, 0.0001, 0.01)
	return {
		"zone_index": 0,
		"progress_m": float(s.get("progress_m", dist_m)),
		"shader_station_m": float(s.get("shader_station_m", dist_m)),
		"lateral_t": float(s.get("lateral_t", lateral_t)),
		"altitude_m": float(s.get("altitude_m", 0.0)),
		"air_c": air_c,
		"ground_c": float(s.get("ground_c", air_c)),
		"water_mm": float(s.get("water_mm", 0.0)),
		"snow_mm": float(s.get("snow_mm", 0.0)),
		"ice_mm": float(s.get("ice_mm", 0.0)),
		"saturation": float(s.get("saturation", 0.0)),
		"water_coverage": float(s.get("water_coverage", 0.0)),
		"snow_coverage": float(s.get("snow_coverage", 0.0)),
		"ice_coverage": float(s.get("ice_coverage", 0.0)),
		"loose_gravel_coverage": float(s.get("loose_gravel_coverage", 0.0)) * loose_gravel_scale,
		"mud_factor": float(s.get("mud_factor", 0.0)) * loose_gravel_scale,
		"dry_weight": float(s.get("dry_weight", 1.0)),
		"snow_weight": float(s.get("snow_weight", 0.0)),
		"ice_weight": float(s.get("ice_weight", 0.0)),
		"water_mm_effective": float(s.get("water_mm_effective", 0.0)),
		"snow_mm_effective": float(s.get("snow_mm_effective", 0.0)),
		"rain_mm_h": float(s.get("rain_mm_h", 0.0)),
		"snow_mm_h": float(s.get("snow_mm_h", 0.0)),
		"precipitation_kind": str(s.get("precip_kind", "none")),
		"climate": {
			"cumulus_coverage": cloud,
			"cirrus_coverage": cloud * 0.65,
			"irradiance_w_m2": irr,
			"air_temperature_c": air_c,
			"precipitation_mm_h": precip_total,
			"rain_mm_h": float(s.get("rain_mm_h", 0.0)),
			"snow_mm_h": float(s.get("snow_mm_h", 0.0)),
			"fog_density": fog_est,
			"wind_m_s": wind_spd,
			"wind_direction_deg": wind_deg,
			"humidity": float(s.get("humidity", 0.6)),
		},
	}


func advance_ambient(delta_s: float, solar_factor: float = 1.0) -> void:
	if not valid or delta_s <= 0.0:
		return
	if fixed_snapshot_mode:
		return
	if procedural_mode and procedural_engine != null:
		procedural_engine.call("advance_surface", delta_s)
		return
	var max_step := 5.0
	var remaining := delta_s
	while remaining > 0.001:
		var h := minf(remaining, max_step)
		_step_all(h, solar_factor)
		remaining -= h


func _step_all(h: float, solar_factor: float) -> void:
	for i in zones.size():
		var z: Dictionary = zones[i]
		var climate: Dictionary = z.get("climate", {})
		var profile: Dictionary = _profile_for_surface("Gravel")
		var irr := float(climate.get("irradiance_w_m2", 100.0)) * clampf(solar_factor, 0.0, 1.0)
		var air := float(z.get("air_c", 15.0))
		var ground := float(z.get("ground_c", 15.0))
		var water := float(z.get("water_mm", 0.0))
		var sat := float(z.get("saturation", 0.1))
		var snow := float(z.get("snow_mm", 0.0))
		var precip := float(climate.get("precipitation_mm_h", 0.0))
		var kind := str(z.get("precipitation_kind", "none"))
		# Balance de energía: aporte solar menos intercambio con aire,
		# lluvia/nieve y evaporación. Capacidad térmica por superficie.
		var cap := float(profile.get("thermal_capacity_kj_m2_k", 900.0)) * 1000.0
		var solar_gain := irr * float(profile.get("solar_absorption", 0.62))
		var air_loss := float(profile.get("air_exchange_w_m2_k", 9.0)) * (ground - air)
		var evap_loss := _evaporation_mm_h(irr, water, profile) * 680.0
		var precip_cool := 0.0
		if kind == "rain":
			precip_cool = precip * 4.0 * maxf(ground - air, 0.0) * 0.12
		elif kind in ["snow", "mixed"]:
			precip_cool = (2.0 + precip * 0.8) * maxf(ground - 1.0, 0.0) * 0.2
		var d_ground := (solar_gain - air_loss - evap_loss - precip_cool) / maxf(cap, 1.0) * h
		ground = clampf(ground + d_ground, -12.0, 55.0)
		# Balance hídrico: precipitación/deshielo menos drenaje/evaporación.
		var melt := 0.0
		if snow > 0.0 and ground > 0.5:
			melt = minf(snow, (ground * 0.02 + irr * 0.0004) * h / 3600.0 * 10.0)
			snow -= melt
		var precip_in := 0.0
		if kind == "rain":
			precip_in = precip * h / 3600.0
		elif kind == "mixed":
			precip_in = precip * 0.6 * h / 3600.0
			snow += precip * 0.4 * h / 3600.0
		elif kind == "snow":
			snow += precip * h / 3600.0
		var drain := float(profile.get("drainage_mm_h", 6.0)) * clampf(water / 3.0, 0.0, 1.0) * h / 3600.0
		var evap := _evaporation_mm_h(irr, water, profile) * h / 3600.0
		water = clampf(water + precip_in + melt - drain - evap, 0.0, 15.0)
		sat = clampf(sat + (precip_in + melt) * 0.08 - drain * 0.05 - evap * 0.03, 0.0, 1.0)
		z["ground_c"] = ground
		z["water_mm"] = water
		z["saturation"] = sat
		z["snow_mm"] = snow
		# El aire de la zona sigue al clima resuelto con inercia suave.
		var target_air := float(climate.get("air_temperature_c", air))
		z["air_c"] = lerpf(air, target_air, clampf(h / 240.0, 0.0, 1.0))
		zones[i] = z


func _evaporation_mm_h(irradiance: float, water_mm: float, profile: Dictionary) -> float:
	if water_mm <= 0.001:
		return 0.0
	return float(profile.get("evaporation_mm_h_per_100w", 0.35)) * (irradiance / 100.0) * clampf(water_mm / 2.0, 0.15, 1.0)


func _profile_for_surface(surface: String) -> Dictionary:
	if surface_profiles.has(surface):
		return surface_profiles[surface]
	if surface_profiles.has("Gravel"):
		return surface_profiles["Gravel"]
	return {"solar_absorption": 0.62, "thermal_capacity_kj_m2_k": 900.0, "air_exchange_w_m2_k": 9.0, "evaporation_mm_h_per_100w": 0.35, "drainage_mm_h": 6.0}


## Nieve efectiva sobre el contacto (mm): limita por dibujo disponible.
func effective_snow_mm(state: Dictionary) -> float:
	if state.has("snow_mm_effective"):
		return float(state.get("snow_mm_effective", 0.0))
	return clampf(float(state.get("snow_mm", 0.0)), 0.0, 8.0)


func telemetry_profile(step_m: float = 250.0) -> Dictionary:
	if procedural_mode and procedural_engine != null:
		var res: Variant = procedural_engine.call("surface_telemetry_samples", step_m)
		return res as Dictionary if res is Dictionary else {"ok": false}
	return {"ok": false}


func surface_field_packet(known_revision: int = -1) -> Dictionary:
	if procedural_mode and procedural_engine != null:
		var res: Variant
		if procedural_engine.has_method("surface_field_packet_since"):
			res = procedural_engine.call("surface_field_packet_since", known_revision)
		else:
			res = procedural_engine.call("surface_field_packet")
		return res as Dictionary if res is Dictionary else {"ok": false}
	return {"ok": false}


func snapshot() -> Variant:
	if procedural_mode and procedural_engine != null:
		var snap: Variant = procedural_engine.call("snapshot_surface")
		return {"mode": "procedural", "rust": snap}
	return zones.duplicate(true)


func restore_snapshot(data: Variant) -> void:
	if data is Dictionary and str((data as Dictionary).get("mode", "")) == "procedural":
		if procedural_mode and procedural_engine != null:
			var rust_snap: Variant = (data as Dictionary).get("rust", {})
			if rust_snap is Dictionary:
				valid = bool(procedural_engine.call("restore_surface_snapshot", rust_snap))
		return
	if data is Array:
		zones = (data as Array).duplicate(true)
		valid = zones.size() == 3
