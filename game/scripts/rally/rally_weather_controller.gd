class_name RallyWeatherController
extends RefCounted
## Controlador climático del evento: lee el cronograma ya generado y el modelo
## de superficie por zona. La posición proyectada sobre la ruta identifica la
## zona (no el tiempo deportivo ni las puertas de pacenotes). Mezcla por
## distancia con smoothstep. El cielo y TCA son adaptadores; no generan una
## segunda secuencia. Un único proveedor físico alimenta materiales,
## precipitación, termodinámica y fricción.

const SchedulerScript := preload("res://scripts/rally/rally_weather_scheduler.gd")
const SurfaceScript := preload("res://scripts/rally/rally_surface_model.gd")
const PRECIPITATION_SPRITE_SHADER := preload("res://shaders/weather/precipitation_sprite.gdshader")
const RAIN_SPRITE := preload("res://assets/vfx/cmr2/rain.png")
const SNOW_SPRITE := preload("res://assets/vfx/cmr4/snwflk_1.png")

var error: String = ""
var stage_id: String = ""
var schedule_entry: Dictionary = {}
var catalog: Dictionary = {}
var route_points: Array[Vector3] = []
var route_distances := PackedFloat64Array()
var route_total_m: float = 1.0
var route_segment: int = 0
var route_progress_m: float = 0.0
var surface := SurfaceScript.new()
var current_zone: int = 0
var current_blend: Dictionary = {}
var visual_smoothing_s: float = 0.0
var visual_state: Dictionary = {}
var last_vehicle_pos: Vector3 = Vector3.ZERO
var has_position: bool = false
var calendar_active: bool = false
var procedural_active: bool = false
var five_sector_snapshot_active: bool = false
var procedural_road_half_width_m: float = 3.0
var procedural_atmosphere: RefCounted = null
var procedural_atmosphere_summary: Dictionary = {}


func configure_procedural_atmosphere(
	for_stage_id: String,
	rally_seed: int,
	season_or_date: String = "",
	start_hour: float = 9.6667,
	regime_override: String = "",
) -> Dictionary:
	var built := SchedulerScript.build_procedural_atmosphere_for_stage(
		for_stage_id, rally_seed, season_or_date, start_hour, regime_override
	)
	if not bool(built.get("ok", false)):
		procedural_atmosphere = null
		procedural_atmosphere_summary = {}
		return built
	procedural_atmosphere = built.get("engine") as RefCounted
	procedural_atmosphere_summary = (built.get("summary", {}) as Dictionary).duplicate(true)
	return built


func sample_procedural_atmosphere(progress_m: float, elapsed_race_s: float) -> Dictionary:
	if procedural_atmosphere == null:
		return {"ok": false}
	var res: Variant = procedural_atmosphere.call("sample_atmosphere_at", progress_m, elapsed_race_s)
	return res as Dictionary if res is Dictionary else {"ok": false}


func progress_to_shader_station(progress_m: float) -> float:
	if procedural_atmosphere == null:
		return progress_m
	return float(procedural_atmosphere.call("progress_to_shader_station", progress_m))


func configure_procedural(
	for_stage_id: String,
	route_path: String,
	rally_seed: int,
	season_or_date: String = "",
	start_hour: float = 9.6667,
	surface_type: String = "asphalt",
	regime_override: String = "",
) -> bool:
	error = ""
	stage_id = for_stage_id
	procedural_active = false
	five_sector_snapshot_active = false
	if catalog.is_empty():
		catalog = _read_json(SchedulerScript.PRESET_CATALOG_PATH)
	var built := configure_procedural_atmosphere(
		for_stage_id, rally_seed, season_or_date, start_hour, regime_override
	)
	if not bool(built.get("ok", false)):
		error = str(built.get("error", "Fallo al configurar atmosfera procedural"))
		return false
	if not surface.configure_procedural(procedural_atmosphere, surface_type):
		error = "Fallo al configurar modelo de superficie procedural para " + for_stage_id
		return false
	surface.loose_gravel_scale = float(SchedulerScript.resolve_procedural_climate_config(stage_id).get("loose_gravel_scale", 1.0))
	route_points.clear()
	if FileAccess.file_exists(route_path):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(route_path))
		if parsed is Dictionary:
			for p in (parsed as Dictionary).get("points", []):
				if p is Array and (p as Array).size() >= 3:
					route_points.append(Vector3(float(p[0]), float(p[1]), float(p[2])))
	if route_points.size() < 2:
		error = "Ruta sin puntos para proyeccion: " + route_path
		return false
	route_distances = PackedFloat64Array([0.0])
	for i in range(1, route_points.size()):
		route_distances.append(route_distances[-1] + route_points[i - 1].distance_to(route_points[i]))
	route_total_m = route_distances[-1]
	route_segment = 0
	route_progress_m = 0.0
	current_zone = 0
	procedural_active = true
	five_sector_snapshot_active = false
	calendar_active = true
	current_blend = surface.blended_state_at_distance(0.0)
	visual_state = current_blend.duplicate(true)
	visual_smoothing_s = 0.0
	has_position = false
	return true


func configure_five_sector_snapshot(
	for_stage_id: String,
	route_path: String,
	rally_seed: int,
	season_or_date: String = "",
	base_abs_seconds: float = 34800.0,
	effective_abs_seconds: float = -1.0,
	surface_type: String = "asphalt",
	regime_override: String = "",
	water_retention_override: int = -1,
) -> bool:
	error = ""
	stage_id = for_stage_id
	procedural_active = false
	five_sector_snapshot_active = false
	procedural_atmosphere = null
	procedural_atmosphere_summary = {}
	if catalog.is_empty():
		catalog = _read_json(SchedulerScript.PRESET_CATALOG_PATH)
	var built := SchedulerScript.build_five_sector_snapshot_for_stage(
		for_stage_id,
		rally_seed,
		season_or_date,
		base_abs_seconds,
		effective_abs_seconds,
		surface_type,
		regime_override,
		water_retention_override,
	)
	if not bool(built.get("ok", false)):
		error = str(built.get("error", "Fallo al configurar clima de cinco sectores"))
		return false
	procedural_atmosphere = built.get("engine") as RefCounted
	procedural_atmosphere_summary = (built.get("summary", {}) as Dictionary).duplicate(true)
	if not surface.configure_five_sector_snapshot(procedural_atmosphere, surface_type):
		error = "Fallo al configurar instantanea de superficie para " + for_stage_id
		return false
	surface.loose_gravel_scale = float(SchedulerScript.resolve_procedural_climate_config(stage_id).get("loose_gravel_scale", 1.0))
	route_points.clear()
	if FileAccess.file_exists(route_path):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(route_path))
		if parsed is Dictionary:
			for p in (parsed as Dictionary).get("points", []):
				if p is Array and (p as Array).size() >= 3:
					route_points.append(Vector3(float(p[0]), float(p[1]), float(p[2])))
	if route_points.size() < 2:
		error = "Ruta sin puntos para proyeccion: " + route_path
		return false
	route_distances = PackedFloat64Array([0.0])
	for i in range(1, route_points.size()):
		route_distances.append(route_distances[-1] + route_points[i - 1].distance_to(route_points[i]))
	route_total_m = route_distances[-1]
	route_segment = 0
	route_progress_m = 0.0
	current_zone = 0
	procedural_active = true
	five_sector_snapshot_active = true
	calendar_active = true
	current_blend = surface.blended_state_at_distance(0.0)
	visual_state = current_blend.duplicate(true)
	visual_smoothing_s = 0.0
	has_position = false
	return true


func compute_puddle_fills(
	distances: PackedFloat32Array,
	twis: PackedFloat32Array,
	min_waters: PackedFloat32Array,
	retentions: PackedFloat32Array,
) -> PackedFloat32Array:
	if five_sector_snapshot_active and procedural_atmosphere != null and procedural_atmosphere.has_method("compute_puddle_fills"):
		return procedural_atmosphere.call("compute_puddle_fills", distances, twis, min_waters, retentions) as PackedFloat32Array
	return PackedFloat32Array()


func sector_summary() -> Array:
	if five_sector_snapshot_active and procedural_atmosphere != null and procedural_atmosphere.has_method("sector_summary"):
		return procedural_atmosphere.call("sector_summary") as Array
	return []


func water_retention_status() -> Dictionary:
	if five_sector_snapshot_active and procedural_atmosphere != null and procedural_atmosphere.has_method("water_retention_status"):
		var res: Variant = procedural_atmosphere.call("water_retention_status")
		return res as Dictionary if res is Dictionary else {"ok": false}
	return {"ok": false, "enabled": false, "active": false}


func inspect_water_retention_profile(step_m: float = 25.0) -> Dictionary:
	if five_sector_snapshot_active and procedural_atmosphere != null and procedural_atmosphere.has_method("inspect_water_retention_profile"):
		var res: Variant = procedural_atmosphere.call("inspect_water_retention_profile", step_m)
		return res as Dictionary if res is Dictionary else {"ok": false}
	return {"ok": false}


func local_surface_state_at_distance(distance: float, lateral_t: float = 0.0) -> Dictionary:
	if not calendar_active or not surface.valid:
		return {}
	return surface.blended_state_at_distance(distance, lateral_t)


func procedural_telemetry(step_m: float = 250.0) -> Dictionary:
	if not procedural_active:
		return {"ok": false}
	return surface.telemetry_profile(step_m)


func uses_localized_road_ice() -> bool:
	return five_sector_snapshot_active and stage_id in ["cdi_stage1", "cdi_stage4"]


func surface_field_packet(known_revision: int = -1) -> Dictionary:
	if not procedural_active:
		return {"ok": false}
	var packet := surface.surface_field_packet(known_revision)
	if packet.has("rgba8"):
		packet["loose_gravel_scale"] = surface.loose_gravel_scale
	# Keep continuous carriageway ice disabled while preserving central-crown + roadside snow on all highland stages (Rajuntay & Ticlio).
	if uses_localized_road_ice() and packet.has("rgba8"):
		var pixels: PackedByteArray = packet["rgba8"]
		for i in range(0, pixels.size(), 4):
			pixels[i + 2] = 0
		packet["rgba8"] = pixels
	return packet


func _read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		error = "No existe " + path
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not parsed is Dictionary:
		error = "JSON inválido: " + path
		return {}
	return parsed


func configure(for_stage_id: String, entry: Dictionary, route_path: String) -> bool:
	error = ""
	stage_id = for_stage_id
	procedural_active = false
	five_sector_snapshot_active = false
	procedural_atmosphere = null
	procedural_atmosphere_summary = {}
	schedule_entry = (entry as Dictionary).duplicate(true)
	catalog = _read_json(SchedulerScript.PRESET_CATALOG_PATH)
	if catalog.is_empty():
		return false
	if schedule_entry.is_empty():
		error = "Sin cronograma para " + for_stage_id
		return false
	if not surface.configure_from_schedule(schedule_entry, catalog):
		error = "Modelo de superficie incompatible para " + for_stage_id
		return false
	route_points.clear()
	if FileAccess.file_exists(route_path):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(route_path))
		if parsed is Dictionary:
			for p in (parsed as Dictionary).get("points", []):
				if p is Array and (p as Array).size() >= 3:
					route_points.append(Vector3(float(p[0]), float(p[1]), float(p[2])))
	if route_points.size() < 2:
		error = "Ruta sin puntos para proyección: " + route_path
		return false
	route_distances = PackedFloat64Array([0.0])
	for i in range(1, route_points.size()):
		route_distances.append(route_distances[-1] + route_points[i - 1].distance_to(route_points[i]))
	route_total_m = route_distances[-1]
	route_segment = 0
	route_progress_m = 0.0
	current_zone = 0
	current_blend = surface.blended_state_at_distance(0.0)
	visual_state = current_blend.duplicate(true)
	visual_smoothing_s = 0.0
	has_position = false
	calendar_active = true
	return true


func reset_projection() -> void:
	route_segment = 0
	route_progress_m = 0.0
	current_zone = 0
	has_position = false
	visual_smoothing_s = 0.0
	if surface.valid:
		current_blend = surface.blended_state_at_distance(0.0)
		visual_state = current_blend.duplicate(true)


## Proyección sobre la ruta con continuidad de segmento (tolera salida de
## carretera, rescate y reincorporación; distingue curvas cercanas y puentes
## incluyendo altura). Al retroceder se consulta la posición real.
func project_position(world_pos: Vector3) -> Dictionary:
	if route_points.is_empty():
		return {"progress_m": 0.0, "segment": 0, "lateral_m2": 0.0}
	var best_d := INF
	var best_prog := route_progress_m
	var best_seg := route_segment
	var lo := maxi(0, route_segment - 8)
	var hi := mini(route_points.size() - 1, route_segment + 24)
	# Primera fijación: búsqueda amplia.
	if not has_position or world_pos.distance_to(last_vehicle_pos) > 45.0:
		lo = 0
		hi = route_points.size() - 1
	for i in range(lo, hi):
		var a: Vector3 = route_points[i]
		var b: Vector3 = route_points[i + 1]
		var ab := b - a
		var denom := maxf(Vector2(ab.x, ab.z).length_squared(), 0.000001)
		var frac := clampf(Vector2(world_pos.x - a.x, world_pos.z - a.z).dot(Vector2(ab.x, ab.z)) / denom, 0.0, 1.0)
		var projected: Vector3 = a.lerp(b, frac)
		# Puentes y curvas cercanas: exige coherencia en altura.
		if absf(world_pos.y - projected.y) > 12.0:
			continue
		var candidate := lerpf(route_distances[i], route_distances[i + 1], frac)
		# No saltar hacia adelante más de lo físicamente plausible en un paso;
		# hacia atrás siempre se permite (retroceso consulta la posición real).
		if has_position and hi != route_points.size() - 1 and candidate > route_progress_m + 60.0:
			continue
		var lateral := Vector2(world_pos.x, world_pos.z).distance_squared_to(Vector2(a.x, a.z).lerp(Vector2(b.x, b.z), frac))
		if lateral < best_d:
			best_d = lateral
			best_prog = candidate
			best_seg = i
	if best_d <= 35.0 * 35.0:
		# Avance monótono salvo retroceso real: si el coche vuelve atrás, el
		# progreso también vuelve (sin re-sortear ni rebobinar agua/nieve).
		route_progress_m = best_prog
		route_segment = best_seg
		last_vehicle_pos = world_pos
		has_position = true
		return {"progress_m": route_progress_m, "segment": route_segment, "lateral_m2": best_d}
	# Fuera de carretera: mantener la referencia proyectada (no oscila).
	return {"progress_m": route_progress_m, "segment": route_segment, "lateral_m2": best_d}


func zone_index_for_progress(progress_m: float) -> int:
	return surface.zone_index_at_distance(progress_m)


## Actualiza la proyección y devuelve el estado mezclado objetivo (físico,
## inmediato). Lo visual puede ir suavizado tras teletransportes.
func update_vehicle_position(world_pos: Vector3) -> Dictionary:
	var proj := project_position(world_pos)
	current_zone = surface.zone_index_at_distance(float(proj.get("progress_m", 0.0)))
	current_blend = surface.blended_state_at_distance(float(proj.get("progress_m", 0.0)))
	current_blend["route_progress_m"] = float(proj.get("progress_m", 0.0))
	current_blend["zone_index"] = current_zone
	if visual_state.is_empty():
		# Inicializar en el primer fix; después tick_visual aplica la inercia desacoplada.
		visual_state = current_blend.duplicate(true)
	return current_blend.duplicate(true)


func tick_visual(delta_s: float) -> void:
	if current_blend.is_empty():
		return
	if visual_state.is_empty() or delta_s >= 2.0:
		visual_state = current_blend.duplicate(true)
		visual_smoothing_s = 0.0
		return

	if visual_smoothing_s > 0.0:
		visual_smoothing_s = maxf(visual_smoothing_s - delta_s, 0.0)
		var t := 1.0 - clampf(visual_smoothing_s / 2.0, 0.0, 1.0)
		t = t * t * (3.0 - 2.0 * t)
		visual_state = SurfaceScript._lerp_states(visual_state, current_blend, clampf(t * 0.3 + 0.1, 0.0, 1.0))
		if visual_smoothing_s <= 0.0:
			visual_state = current_blend.duplicate(true)
		return

	# Inercia visual desacoplada por componente atmosférico (anti-muro de clima):
	# Cielo y nubes: adaptación lenta (~7.0s)
	# Niebla: adaptación media (~5.0s)
	# Precipitación (lluvia + nieve por separado) y viento: fade-in/fade-out suave (~3.5s)
	var tgt_climate: Dictionary = current_blend.get("climate", {})
	var cur_climate: Dictionary = visual_state.get("climate", tgt_climate.duplicate(true))
	var new_climate := cur_climate.duplicate(true)

	var tau_sky := 7.0
	var alpha_sky := clampf(1.0 - exp(-delta_s / tau_sky), 0.0, 1.0)
	for k in ["cumulus_coverage", "cirrus_coverage", "irradiance_w_m2", "air_temperature_c"]:
		if tgt_climate.has(k):
			new_climate[k] = lerpf(float(cur_climate.get(k, tgt_climate[k])), float(tgt_climate[k]), alpha_sky)

	var tau_fog := 5.0
	var alpha_fog := clampf(1.0 - exp(-delta_s / tau_fog), 0.0, 1.0)
	if tgt_climate.has("fog_density"):
		new_climate["fog_density"] = lerpf(float(cur_climate.get("fog_density", tgt_climate["fog_density"])), float(tgt_climate["fog_density"]), alpha_fog)

	var tau_precip := 3.5
	var alpha_precip := clampf(1.0 - exp(-delta_s / tau_precip), 0.0, 1.0)
	var tgt_rain := float(current_blend.get("rain_mm_h", tgt_climate.get("rain_mm_h", -1.0)))
	var tgt_snow := float(current_blend.get("snow_mm_h", tgt_climate.get("snow_mm_h", -1.0)))
	if tgt_rain >= 0.0 and tgt_snow >= 0.0:
		var cur_rain := float(visual_state.get("rain_mm_h", cur_climate.get("rain_mm_h", tgt_rain)))
		var cur_snow := float(visual_state.get("snow_mm_h", cur_climate.get("snow_mm_h", tgt_snow)))
		var sm_rain := lerpf(cur_rain, tgt_rain, alpha_precip)
		var sm_snow := lerpf(cur_snow, tgt_snow, alpha_precip)
		if sm_rain < 0.002:
			sm_rain = 0.0
		if sm_snow < 0.002:
			sm_snow = 0.0
		var sm_total := sm_rain + sm_snow
		new_climate["rain_mm_h"] = sm_rain
		new_climate["snow_mm_h"] = sm_snow
		new_climate["precipitation_mm_h"] = sm_total
		visual_state["rain_mm_h"] = sm_rain
		visual_state["snow_mm_h"] = sm_snow
		if sm_total <= 0.005:
			visual_state["precipitation_kind"] = "none"
		else:
			var s_frac := sm_snow / sm_total
			visual_state["precipitation_kind"] = "snow" if s_frac >= 0.85 else ("rain" if s_frac <= 0.15 else "mixed")
	else:
		if tgt_climate.has("precipitation_mm_h"):
			new_climate["precipitation_mm_h"] = lerpf(float(cur_climate.get("precipitation_mm_h", tgt_climate["precipitation_mm_h"])), float(tgt_climate["precipitation_mm_h"]), alpha_precip)
		if current_blend.has("precipitation_kind"):
			visual_state["precipitation_kind"] = current_blend.get("precipitation_kind", visual_state.get("precipitation_kind", "none"))

	if tgt_climate.has("wind_m_s"):
		new_climate["wind_m_s"] = lerpf(float(cur_climate.get("wind_m_s", tgt_climate["wind_m_s"])), float(tgt_climate["wind_m_s"]), alpha_precip)

	if tgt_climate.has("wind_direction_deg"):
		var diff := fposmod(float(tgt_climate["wind_direction_deg"]) - float(cur_climate.get("wind_direction_deg", tgt_climate["wind_direction_deg"])) + 180.0, 360.0) - 180.0
		new_climate["wind_direction_deg"] = fposmod(float(cur_climate.get("wind_direction_deg", tgt_climate["wind_direction_deg"])) + diff * alpha_precip, 360.0)

	visual_state["climate"] = new_climate
	for k in ["air_c", "ground_c", "water_mm", "saturation", "snow_mm", "ice_mm"]:
		if current_blend.has(k) or visual_state.has(k):
			visual_state[k] = current_blend.get(k, visual_state.get(k, 0.0))


## Rescate/teletransporte: suavizar visualmente para no provocar un salto
## brusco de cielo; los contactos consultan inmediatamente la zona correcta.
func on_rescue(world_pos: Vector3) -> void:
	has_position = false
	var proj := project_position(world_pos)
	# Forzar re-proyección amplia en el siguiente paso.
	route_progress_m = float(proj.get("progress_m", route_progress_m))
	current_zone = surface.zone_index_at_distance(route_progress_m)
	current_blend = surface.blended_state_at_distance(route_progress_m)
	visual_smoothing_s = 2.0


## Avance ambiental de todas las zonas (incluidas las no visitadas) con pasos
## acotados. No llamar en pausa/reglaje/carga.
func advance_ambient(delta_s: float, solar_factor: float) -> void:
	surface.advance_ambient(delta_s, solar_factor)
	if procedural_active and surface.valid:
		current_blend = surface.blended_state_at_distance(route_progress_m)


## Factor solar por hora: Soleado de noche no crea luz solar.
func solar_factor_for_hour(hour: float) -> float:
	# Amanece ~6h, pico 13h, anochece ~20h (verano nórdico).
	if hour < 5.0 or hour > 21.0:
		return 0.0
	var t := (hour - 6.0) / 14.0
	return clampf(sin(t * PI), 0.0, 1.0)


var _batch_prog4: PackedFloat32Array = PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
var _batch_lat4: PackedFloat32Array = PackedFloat32Array([0.0, 0.0, 0.0, 0.0])


## Muestreo batch para 4 ruedas sin alocaciones de Dictionary (10 floats/rueda).
## Orden: [air_c, ground_c, water_mm, snow_mm, ice_mm, snow_cov, ice_cov, loose_gravel_cov, mud_factor, irradiance_w_m2].
func sample_4wheels_conditions_packed(positions: PackedVector3Array, loaded_mask: int) -> PackedFloat32Array:
	if not calendar_active or not procedural_active or surface == null or positions.size() < 4:
		return PackedFloat32Array()
	var seg_start := maxi(0, route_segment - 4)
	var seg_end := mini(route_points.size() - 1, route_segment + 5)
	var inv_half_w := 1.0 / maxf(procedural_road_half_width_m, 0.5)
	for wi in 4:
		if (loaded_mask & (1 << wi)) == 0:
			continue
		var wp := positions[wi]
		var distance := route_progress_m
		var lateral_t := 0.0
		var best := INF
		for i in range(seg_start, seg_end):
			var a := route_points[i]
			var ab := route_points[i + 1] - a
			var t := clampf((wp - a).dot(ab) / maxf(ab.length_squared(), 0.0001), 0.0, 1.0)
			var proj := a + ab * t
			if absf(wp.y - proj.y) > 12.0:
				continue
			var d := wp.distance_squared_to(proj)
			if d < best:
				best = d
				distance = lerpf(route_distances[i], route_distances[i + 1], t)
				var fx := ab.x
				var fz := ab.z
				var flen_sq := fx * fx + fz * fz
				if flen_sq > 1.0e-6:
					var inv_flen := 1.0 / sqrt(flen_sq)
					var rx := -fz * inv_flen
					var rz := fx * inv_flen
					var signed_lat := (wp.x - proj.x) * rx + (wp.z - proj.z) * rz
					lateral_t = clampf(signed_lat * inv_half_w, -1.0, 1.0)
		_batch_prog4[wi] = distance
		_batch_lat4[wi] = lateral_t
	var packed := surface.sample_4wheels_packed(_batch_prog4, _batch_lat4, loaded_mask)
	if packed.size() >= 40 and uses_localized_road_ice():
		for wi in 4:
			if (loaded_mask & (1 << wi)) != 0:
				var base := wi * 10
				packed[base + 4] = 0.0
				packed[base + 6] = 0.0
	return packed


## Condiciones locales por contacto: material real + condiciones de zona.
## Se combina una sola vez aguas abajo (tire_model); aquí no se duplica la
## reducción mojada.
func local_conditions_for_contact(surface_name: String, vehicle_pos: Vector3) -> Dictionary:
	# Query contacts without changing the vehicle/HUD projection cursor.
	var distance := route_progress_m
	var lateral_t := 0.0
	var best := INF
	for i in range(maxi(0, route_segment - 4), mini(route_points.size() - 1, route_segment + 5)):
		var a := route_points[i]
		var ab := route_points[i + 1] - a
		var t := clampf((vehicle_pos - a).dot(ab) / maxf(ab.length_squared(), 0.0001), 0.0, 1.0)
		var proj := a + ab * t
		if absf(vehicle_pos.y - proj.y) > 12.0:
			continue
		var d := vehicle_pos.distance_squared_to(proj)
		if d < best:
			best = d
			distance = lerpf(route_distances[i], route_distances[i + 1], t)
			if procedural_active:
				var fwd := Vector2(ab.x, ab.z).normalized()
				if fwd.length_squared() > 0.01:
					var right := Vector2(-fwd.y, fwd.x)
					var signed_lat := Vector2(vehicle_pos.x - proj.x, vehicle_pos.z - proj.z).dot(right)
					lateral_t = clampf(signed_lat / maxf(procedural_road_half_width_m, 0.5), -1.0, 1.0)
	var st := surface.blended_state_at_distance(distance, lateral_t)
	if uses_localized_road_ice():
		st["ice_mm"] = 0.0
		st["ice_coverage"] = 0.0
	st["surface_name"] = surface_name
	st["procedural_active"] = procedural_active
	if not st.has("water_mm_effective"):
		st["water_mm_effective"] = float(st.get("water_mm", 0.0))
	if not st.has("snow_mm_effective"):
		st["snow_mm_effective"] = float(st.get("snow_mm", 0.0))
	st["route_progress_m"] = distance
	st["zone_index"] = surface.zone_index_at_distance(distance)
	return st


## Lluvia LÍQUIDA en un progreso fijo (solo lectura, para cauces).
## Consulta el clima EN EL PROGRESO DEL CAUCE, no en la posición del coche.
## La nieve queda fuera de la escorrentía; el mixto sin fracción líquida se
## trata explícito (60% líquido, igual que el modelo de superficie).
func liquid_rain_at_distance(progress_m: float) -> float:
	if not calendar_active or not surface.valid:
		return 0.0
	return RallyRiverChannels._liquid_from_state(surface.blended_state_at_distance(progress_m))


## Temperatura de superficie del corredor de ruta (minimapa): misma
## interpolación espacial en límites; al salir de carretera mantiene la
## referencia proyectada.
func surface_temperature_at_vehicle() -> Dictionary:
	if current_blend.is_empty():
		return {"ok": false, "text": "—"}
	if not has_position and route_progress_m <= 0.01:
		# Sin dato válido: mostrar «—», nunca cero como temperatura real.
		pass
	return {"ok": true, "celsius": float(current_blend.get("ground_c", 15.0)), "zone_index": current_zone, "route_progress_m": route_progress_m}


## Aplica el clima a los adaptadores visuales/sonoros desde la fuente única.
## Con calendario activo se desactiva la selección aleatoria autónoma de TCA.
## Builds one camera-facing precipitation quad with the active sprite texture.
func _make_precipitation_pass(
	texture: Texture2D,
	size: Vector2,
	opacity: float,
	near_start_m: float,
	near_end_m: float,
	far_start_m: float,
	far_end_m: float,
	tint: Color,
) -> QuadMesh:
	var material := ShaderMaterial.new()
	material.shader = PRECIPITATION_SPRITE_SHADER
	material.set_shader_parameter("particle_texture", texture)
	material.set_shader_parameter("snow_sway", texture == SNOW_SPRITE)
	material.set_shader_parameter("opacity", opacity)
	material.set_shader_parameter("tint_color", tint)
	material.set_shader_parameter("near_start_m", near_start_m)
	material.set_shader_parameter("near_end_m", near_end_m)
	material.set_shader_parameter("far_start_m", far_start_m)
	material.set_shader_parameter("far_end_m", far_end_m)
	var quad := QuadMesh.new()
	quad.size = size
	quad.material = material
	return quad


func _get_or_create_precipitation_emitter(tca_controller: Node, kind: String) -> GPUParticles3D:
	if tca_controller == null or not is_instance_valid(tca_controller):
		return null
	if catalog.is_empty():
		catalog = _read_json(SchedulerScript.PRESET_CATALOG_PATH)
	var visual: Dictionary = catalog.get("visual_response", {})
	var adapter: Dictionary = catalog.get("precipitation_adapter", {})
	var emitters: Dictionary = tca_controller.get_meta("calendar_emitters", {})
	var cached_emitter: Variant = emitters.get(kind)
	var particles := cached_emitter as GPUParticles3D if is_instance_valid(cached_emitter) else null
	if is_instance_valid(particles) and not particles.is_queued_for_deletion():
		return particles
	particles = null
	var path := str(adapter.get(kind + "_scene", ""))
	if ResourceLoader.exists(path):
		var packed := load(path) as PackedScene
		if packed != null:
			particles = packed.instantiate() as GPUParticles3D
		if particles != null:
			if kind == "rain":
				particles.trail_enabled = false
				particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				particles.draw_passes = 1
				particles.lifetime = float(visual.get("rain_lifetime_s", 0.9))
				particles.draw_pass_1 = _make_precipitation_pass(
					RAIN_SPRITE,
					Vector2(
						float(visual.get("raindrop_width_m", 0.05)),
						float(visual.get("raindrop_height_m", 0.55)),
					),
					float(visual.get("raindrop_opacity", 0.70)),
					float(visual.get("raindrop_near_fade_start_m", 0.05)),
					float(visual.get("raindrop_near_fade_end_m", 0.4)),
					float(visual.get("raindrop_far_fade_start_m", 24.0)),
					float(visual.get("raindrop_far_fade_end_m", 42.0)),
					Color(0.90, 0.94, 1.0),
				)
			elif kind == "snow":
				particles.trail_enabled = false
				particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				particles.draw_passes = 1
				particles.local_coords = false
				particles.visibility_aabb = AABB(Vector3(-80.0, -32.0, -80.0), Vector3(160.0, 40.0, 160.0))
				var snow_process := particles.process_material.duplicate() as ParticleProcessMaterial
				snow_process.emission_box_extents.y = 6.0
				particles.process_material = snow_process
				var snow_size := float(visual.get("snow_size_m", 0.16))
				particles.draw_pass_1 = _make_precipitation_pass(
					SNOW_SPRITE,
					Vector2(snow_size, snow_size),
					float(visual.get("snow_opacity", 0.65)),
					float(visual.get("rain_near_fade_start_m", 0.9)),
					float(visual.get("rain_near_fade_end_m", 3.6)),
					float(visual.get("snow_far_fade_start_m", 24.0)),
					float(visual.get("snow_far_fade_end_m", 45.0)),
					Color(1.0, 1.0, 1.0),
				)
			particles.amount = 500 if kind == "snow" else 400
			tca_controller.add_child(particles)
	if particles != null:
		emitters[kind] = particles
		tca_controller.set_meta("calendar_emitters", emitters)
	return particles


## Pre-instantiates rain and snow GPUParticles3D and briefly emits 1 tiny particle
## off-screen during stage setup so GPU particle pipelines compile before driving.
func prewarm_precipitation(tca_controller: Node) -> void:
	if tca_controller == null or not is_instance_valid(tca_controller):
		return
	if bool(tca_controller.get_meta("calendar_precip_prewarmed", false)):
		return
	tca_controller.set_meta("calendar_precip_prewarmed", true)
	var active_kind := str(tca_controller.get_meta("calendar_particle_kind", ""))
	var warmed: Array[String] = []
	for kind: String in ["rain", "snow"]:
		var emitter := _get_or_create_precipitation_emitter(tca_controller, kind)
		if emitter == null:
			continue
		if kind == active_kind:
			continue
		emitter.global_position = last_vehicle_pos + Vector3(0.0, -180.0, 0.0)
		emitter.amount_ratio = 0.005
		emitter.visible = true
		emitter.emitting = true
		warmed.append(kind)
	if not warmed.is_empty():
		tca_controller.set_meta("calendar_prewarm_pending", warmed)
		tca_controller.set_meta("calendar_prewarm_ticks", 2)


func _tick_precipitation_prewarm(tca_controller: Node) -> void:
	var ticks := int(tca_controller.get_meta("calendar_prewarm_ticks", 0))
	if ticks <= 0:
		return
	ticks -= 1
	tca_controller.set_meta("calendar_prewarm_ticks", ticks)
	if ticks > 0:
		return
	var active_kind := str(tca_controller.get_meta("calendar_particle_kind", ""))
	var emitters: Dictionary = tca_controller.get_meta("calendar_emitters", {})
	var pending: Array = tca_controller.get_meta("calendar_prewarm_pending", [])
	for kind_v in pending:
		var kind := str(kind_v)
		if kind == active_kind:
			continue
		var emitter := emitters.get(kind) as GPUParticles3D
		if is_instance_valid(emitter):
			emitter.emitting = false
			emitter.amount_ratio = 0.0
			emitter.hide()
	tca_controller.set_meta("calendar_prewarm_pending", [])


func apply_to_adapters(sky: Node, tca_controller: Node, wetness: Node, _hour: float, vehicle_velocity: Vector3 = Vector3.ZERO) -> void:
	if not calendar_active or current_blend.is_empty():
		return
	var climate: Dictionary = (visual_state.get("climate", current_blend.get("climate", {})) as Dictionary)
	var visual: Dictionary = catalog.get("visual_response", {})
	var raw_kind := str(visual_state.get("precipitation_kind", current_blend.get("precipitation_kind", "rain")))
	if not procedural_active and current_blend.has("blend_to") and float(current_blend.get("blend_t", 0.0)) >= 0.5:
		var bto := int(current_blend.blend_to)
		if bto >= 0 and bto < surface.zones.size():
			raw_kind = str(surface.zones[bto].get("precipitation_kind", raw_kind))
	if sky != null and sky.has_method("apply_climate"):
		sky.call("apply_climate", climate, visual, raw_kind)
	if tca_controller != null and is_instance_valid(tca_controller):
		tca_controller.set_process(false)
		# Fuente unica: congelar el avance autonomo y la ruleta de climas.
		if tca_controller.get("time_speed_multiplier") != null and float(tca_controller.get("time_speed_multiplier")) != 0.0:
			tca_controller.set("time_speed_multiplier", 0.0)
		_tick_precipitation_prewarm(tca_controller)
		var precip := float(climate.get("precipitation_mm_h", 0.0))
		var rain_rate := float(visual_state.get("rain_mm_h", climate.get("rain_mm_h", -1.0)))
		var snow_rate := float(visual_state.get("snow_mm_h", climate.get("snow_mm_h", -1.0)))
		if rain_rate < 0.0 or snow_rate < 0.0:
			rain_rate = precip if raw_kind == "rain" else (precip * 0.5 if raw_kind == "mixed" else 0.0)
			snow_rate = precip if raw_kind == "snow" else (precip * 0.5 if raw_kind == "mixed" else 0.0)
		var raining := precip >= 0.4
		# Exponer intensidad a los adaptadores que la lean (sonido/particulas).
		tca_controller.set_meta("calendar_precip_mm_h", precip)
		tca_controller.set_meta("calendar_raining", raining)
		tca_controller.set_meta("calendar_precip_kind", raw_kind)
		var adapter: Dictionary = catalog.get("precipitation_adapter", {})
		var full_int := maxf(float(adapter.get("full_intensity_mm_h", 12.0)), 0.01)
		var wind_speed := float(climate.get("wind_m_s", 0.0))
		var wind_deg := float(climate.get("wind_direction_deg", 0.0))
		var wind_rad := deg_to_rad(wind_deg)
		var wind_drift := clampf(wind_speed / 14.0, 0.0, 0.75)
		var fall_dir := Vector3(cos(wind_rad) * wind_drift, -1.0, sin(wind_rad) * wind_drift).normalized()
		var relative_fall := (fall_dir * 21.0 - vehicle_velocity).normalized()
		var light_scale := 1.0
		if sky != null and sky.get("environment") is Environment:
			var env := sky.get("environment") as Environment
			light_scale = clampf(env.ambient_light_energy * 0.95 + 0.18, 0.18, 1.0)
		var emitters: Dictionary = tca_controller.get_meta("calendar_emitters", {})
		var dominant_kind := "snow" if snow_rate > rain_rate else "rain"
		var dominant_emitter: GPUParticles3D = null
		for kind: String in ["rain", "snow"]:
			var kind_rate := rain_rate if kind == "rain" else snow_rate
			var active_kind := kind_rate > 0.01
			var emitter := emitters.get(kind) as GPUParticles3D if is_instance_valid(emitters.get(kind)) else null
			if active_kind and emitter == null:
				emitter = _get_or_create_precipitation_emitter(tca_controller, kind)
				if emitter != null:
					emitter.show()
					emitter.restart()
			if emitter == null:
				continue
			if active_kind and not emitter.visible:
				emitter.show()
			emitter.emitting = active_kind
			var base_ratio := clampf(kind_rate / full_int, 0.0, 1.0)
			var entry_ramp := smoothstep(0.01, 0.55, kind_rate)
			emitter.amount_ratio = clampf(base_ratio * entry_ramp, 0.0, 1.0) if active_kind else 0.0
			var emitter_offset := Vector3.UP * 10.0
			if kind == "snow":
				var horizontal_velocity := Vector3(vehicle_velocity.x, 0.0, vehicle_velocity.z)
				emitter_offset = Vector3.UP * 7.0 + (horizontal_velocity * 1.0).limit_length(38.0)
			emitter.global_position = last_vehicle_pos + emitter_offset
			var pm := emitter.process_material as ParticleProcessMaterial
			if pm != null:
				pm.direction = fall_dir
			for pass_index in emitter.draw_passes:
				var pass_mesh := emitter.get_draw_pass_mesh(pass_index)
				if pass_mesh == null:
					continue
				var pass_material := pass_mesh.surface_get_material(0) as ShaderMaterial
				if pass_material != null:
					pass_material.set_shader_parameter("rain_direction", relative_fall if kind == "rain" else Vector3.ZERO)
					pass_material.set_shader_parameter("ambient_brightness", light_scale)
			if kind == dominant_kind:
				dominant_emitter = emitter
		if dominant_emitter != null:
			tca_controller.set("particle_system", dominant_emitter)
			tca_controller.set_meta("calendar_particle_kind", dominant_kind)
	if wetness != null and is_instance_valid(wetness):
		var w := clampf(float(current_blend.get("water_mm", 0.0)) / 4.0, 0.0, 1.0)
		if wetness.has_method("set_rain_intensity"):
			var precip2 := float(climate.get("precipitation_mm_h", 0.0))
			wetness.call("set_rain_intensity", clampf(precip2 / 6.0, 0.0, 1.0))
		if wetness.has_method("set_zone_wetness"):
			wetness.call("set_zone_wetness", w, current_zone)


func snapshot() -> Dictionary:
	return {
		"stage_id": stage_id,
		"route_progress_m": route_progress_m,
		"route_segment": route_segment,
		"current_zone": current_zone,
		"surface": surface.snapshot(),
		"has_position": has_position,
	}


func restore_snapshot(data: Dictionary) -> void:
	route_progress_m = float(data.get("route_progress_m", 0.0))
	route_segment = int(data.get("route_segment", 0))
	current_zone = int(data.get("current_zone", 0))
	has_position = bool(data.get("has_position", false))
	surface.restore_snapshot(data.get("surface", []))
	current_blend = surface.blended_state_at_distance(route_progress_m)
	visual_state = current_blend.duplicate(true)
	visual_smoothing_s = 0.0
