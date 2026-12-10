extends RefCounted
## Pure virtual rally field. All official times are integer milliseconds.
## Random streams depend on entry, leg, sector and purpose, never render order.
const VERSION := 1
const DATA := "res://data/competition/"
const EnduranceModel := preload("res://scripts/rally/rally_endurance_model.gd")
var balance: Dictionary = {}
var stage: Dictionary = {}
var competition_profile: Dictionary = {}
var simulator_mode: String = "legacy_v1"
var vehicles_catalog: Dictionary = {}
var player_car_name: String = "Ford Escort RS2000"
var entries: Array = []
var rows: Array = []
var reference: Array = []
var sector: int = 0
var level: float = 1.0
var seed_value: int = 1974
var leg: int = 1
var complete: bool = false
var started: bool = false
var error: String = ""
var player_ms: int = 0
var player_penalty_ms: int = 0
var player_penalties: Array = []
var player_status: String = "En carrera"
var player_retired: bool = false
var player_splits: Array = []
var history: Array = []
var previous_totals: Dictionary = {}
var player_previous_ms: int = 0
var confidence: float = 0.0
var save_path: String = "user://rally_competition_v1.json"
var generation: int = -1
var initial_rows: Array = []
var weather_entry: Dictionary = {}
var weather_compounds: Dictionary = {}
var reference_condition: Dictionary = {}
var initial_level: float = 1.0
var initial_confidence: float = 0.0
var observation_cursor: int = 0
var observation_ms: int = 0
var observed_seconds: float = 0.0
var observed_factors: Array = []
var precomputed_sector_rows: Array = []
var precomputed_final_rows: Array = []
var has_precomputed_endurance: bool = false

func read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		error = "No existe " + path
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not parsed is Dictionary:
		error = "JSON inválido: " + path
		return {}
	return parsed

func _resolve_competition_profile(stage_doc: Dictionary, profile_override: Dictionary) -> Dictionary:
	if not profile_override.is_empty():
		return profile_override.duplicate(true)
	if not competition_profile.is_empty():
		return competition_profile.duplicate(true)
	var sid := str(stage_doc.get("id", ""))
	if sid.begins_with("cdi_"):
		var cdi_evt := read_json(DATA + "events/cdi_rally.json")
		var prof: Variant = cdi_evt.get("competition_profile", {})
		if prof is Dictionary and not (prof as Dictionary).is_empty():
			return (prof as Dictionary).duplicate(true)
	return {}


func configure(stage_path: String = DATA + "stages/russia_stage1.json", race_seed: int = 1974, carried_rows: Array = [], profile_override: Dictionary = {}) -> bool:
	error = ""
	seed_value = race_seed
	stage = read_json(stage_path)
	if not error.is_empty():
		return false
	competition_profile = _resolve_competition_profile(stage, profile_override)
	var balance_path := str(competition_profile.get("balance_path", DATA + "simulation_balance.json"))
	var profiles_path := str(competition_profile.get("profiles_path", DATA + "historical_profiles_1974.json"))
	var entries_path := str(competition_profile.get("entries_path", DATA + "entries.json"))
	balance = read_json(balance_path)
	simulator_mode = str(competition_profile.get("simulator_mode", balance.get("simulator_mode", "legacy_v1")))
	if stage.has("timing_gates_path"):
		stage.timing_gates = read_json(stage.timing_gates_path).get("gates", [])
	var catalog := read_json(profiles_path)
	var field := read_json(entries_path)
	if not error.is_empty():
		return false
	var drivers: Dictionary = {}
	vehicles_catalog.clear()
	for driver: Dictionary in catalog.drivers:
		drivers[driver.id] = driver
	for vehicle: Dictionary in catalog.vehicles:
		vehicles_catalog[vehicle.id] = vehicle
	entries.clear()
	for entry: Dictionary in field.entries:
		if not drivers.has(entry.driver_id) or not vehicles_catalog.has(entry.vehicle_id):
			error = "Inscripción inválida"
			return false
		var driver: Dictionary = drivers[entry.driver_id]
		var ratings: Dictionary = driver.ratings if driver.ratings != null else {}
		if ratings.is_empty():
			if not entry.get("estimated_ratings", null) is Array or entry.estimated_ratings.size() != field.rating_order.size():
				error = "Perfil incompleto: " + str(driver.id)
				return false
			for i in field.rating_order.size():
				ratings[field.rating_order[i]] = entry.estimated_ratings[i]
		for score: Variant in ratings.values():
			if float(score) < 1.0 or float(score) > 100.0:
				error = "Puntuación fuera de rango"
				return false
		var data := entry.duplicate(true)
		data.merge({
			"name": driver.name,
			"alias": str(driver.get("alias", driver.name)),
			"real_name": str(driver.get("real_name", driver.name)),
			"blacklist_rank": int(driver.get("blacklist_rank", 0)),
			"bounty": int(driver.get("bounty", 0)),
			"specialty": str(driver.get("specialty", "")),
			"specialty_id": str(driver.get("specialty_id", "")),
			"ratings": ratings,
			"car": vehicles_catalog[entry.vehicle_id].name,
		})
		entries.append(data)
	var reverse_route := bool(stage.get("reverse_route", false))
	var directional_reference := bool(stage.get("directional_reference", false))
	if reverse_route and not directional_reference:
		stage.sector_lengths_km.reverse()
	var original := read_json(stage.fallback_path)
	reference.clear()
	for i in stage.sector_checkpoint_indices.size():
		var key := "CPUSplit%d" % (stage.sector_checkpoint_indices.size() - 1 - i if (reverse_route and not directional_reference) else i)
		if not original.get("values_seconds", {}).has(key):
			error = "Este tramo no tiene respaldo CPU original"
			return false
		var seconds := float(original.values_seconds[key][int(stage.difficulty)]) * float(stage.reference_scale)
		if seconds <= 0.0:
			error = "Tiempo de referencia inválido"
			return false
		reference.append(seconds)
	if not error.is_empty():
		return false
	level = float(balance.get("initial_level", 1.0))
	begin_stage(carried_rows)
	return true

func stream(id: String, purpose: String, index: int = -1) -> RandomNumberGenerator:
	var random := RandomNumberGenerator.new()
	random.seed = ("%d/%d/%s/%s/%d" % [seed_value, leg, id, purpose, index]).hash()
	return random

func begin_stage(carried: Array = []) -> void:
	rows.clear()
	sector = 0
	player_ms = 0
	player_penalty_ms = 0
	player_penalties.clear()
	player_splits.clear()
	player_status = "En carrera"
	player_retired = false
	complete = false
	started = false
	generation = -1
	for entry: Dictionary in entries:
		var health: Dictionary = {}
		for component: String in balance.components:
			health[component] = 1.0
		var retired := false
		var old_events: Array = []
		var carried_tires: Dictionary = {}
		var carried_kits: Array = [true, true]
		var carried_flats := 0
		var carried_service_pen := 0
		var carried_service_pens: Array = []
		for old: Dictionary in carried:
			if old.id == entry.driver_id:
				for component: String in balance.components:
					if old.health.has(component):
						health[component] = float(old.health[component])
				retired = old.retired
				old_events = old.get("events", []).duplicate(true)
				if old.get("tire_state", null) is Dictionary:
					carried_tires = (old.tire_state as Dictionary).duplicate(true)
				if old.get("repair_kits", null) is Array:
					carried_kits = (old.repair_kits as Array).duplicate(true)
				carried_flats = int(old.get("unrepaired_flats", 0))
				carried_service_pen = int(old.get("service_overtime_penalty_ms", 0))
				if carried_service_pen > 0:
					for p: Dictionary in old.get("penalties", []):
						if int(p.get("sector", 0)) == -1:
							carried_service_pens.append(p.duplicate(true))
		var row := {
			"id": entry.driver_id,
			"name": entry.name,
			"alias": str(entry.get("alias", entry.name)),
			"real_name": str(entry.get("real_name", entry.name)),
			"blacklist_rank": int(entry.get("blacklist_rank", 0)),
			"bounty": int(entry.get("bounty", 0)),
			"specialty": str(entry.get("specialty", "")),
			"specialty_id": str(entry.get("specialty_id", "")),
			"car": entry.car,
			"team": entry.team,
			"ratings": entry.ratings,
			"vehicle_id": entry.vehicle_id,
			"support": entry.support,
			"health": health,
			"retired": retired,
			"start_status": "pending",
			"status": "Retirado del rally" if retired else "En carrera",
			"time_ms": 0,
			"penalty_ms": carried_service_pen,
			"penalties": carried_service_pens,
			"service_overtime_penalty_ms": 0,
			"splits": [],
			"events": [],
			"past_events": old_events,
			"fatigue": minf(0.5, (leg - 1) * 0.04),
			"tactic": "BALANCED",
			"repair_kits": carried_kits,
			"unrepaired_flats": carried_flats,
		}
		if simulator_mode == "endurance_rally_v2":
			if carried_tires.is_empty():
				row["tire_state"] = EnduranceModel.init_tire_pool(entry)
				EnduranceModel.fit_tires_for_surface(row, str(stage.get("surface", "gravel_mud")), false)
			else:
				row["tire_state"] = carried_tires
				row["mounted_compound"] = str(carried_tires.get("mounted_compound", "gravel_normal"))
		if not retired:
			var random := stream(row.id, "preparation")
			var lowest := 1.0
			var lowest_component := "engine"
			for component: String in balance.components:
				if float(health[component]) < lowest:
					lowest = float(health[component])
					lowest_component = component
			if lowest < 0.12 or random.randf() < float(balance.dns_probability) * (2.0 - float(row.support)):
				row.retired = true
				row.start_status = "dns"
				row.status = "No tomó la salida — " + str(balance.components[lowest_component])
				row.events.append({"type": "dns", "component": lowest_component, "sector": -1, "loss_ms": 0})
			else:
				row.start_status = "started"
				if stream(row.id, "start_discipline").randf() < float(balance.get("false_start_probability", 0.008)):
					row.penalty_ms = int(row.penalty_ms) + 10000
					row.penalties.append({"reason": "Salida anticipada", "milliseconds": 10000, "sector": 0})
		rows.append(row)
	initial_rows = rows.duplicate(true)
	initial_level = level
	initial_confidence = confidence
	observation_cursor = 0
	observation_ms = 0
	observed_seconds = 0.0
	observed_factors.clear()
	precomputed_sector_rows.clear()
	precomputed_final_rows.clear()
	has_precomputed_endurance = false

func reset_attempt() -> void:
	# Restores identical preparation and random streams, preventing a DNS reroll.
	rows = initial_rows.duplicate(true)
	level = initial_level
	confidence = initial_confidence
	observation_cursor = 0
	observation_ms = 0
	observed_seconds = 0.0
	observed_factors.clear()
	sector = 0
	player_ms = 0
	player_penalty_ms = 0
	player_penalties.clear()
	player_splits.clear()
	complete = false
	started = false
	player_retired = false
	player_status = "En carrera"
	generation = -1

func update(course: Dictionary) -> void:
	if complete:
		return
	if not started and bool(course.get("running", false)):
		started = true
		save()
	if generation == -1:
		generation = int(course.get("generation", 0))
	elif generation != int(course.get("generation", 0)):
		generation = int(course.get("generation", 0))
		player_penalty_ms += int(balance.reset_penalty_ms)
	observe_progress(course)
	var splits: Array = course.get("splits", [])
	while sector < splits.size() and sector < reference.size():
		var split: Dictionary = splits[sector]
		var elapsed_ms := int(split.time_ms)
		var duration_s := float(elapsed_ms - player_ms) / 1000.0
		var observed := duration_s / float(reference[sector])
		if simulator_mode != "endurance_rally_v2" and float(balance.get("adaptation_alpha", 0.0)) > 0.0:
			if sector == 0 and observed_seconds >= 15.0 and observed_factors.size() >= 10:
				var sorted := observed_factors.duplicate()
				sorted.sort()
				var clean_factor := float(sorted[sorted.size() / 2])
				level = clampf(lerpf(initial_level, clean_factor, float(balance.first_split_calibration_weight)), float(balance.minimum_level), float(balance.maximum_level))
				confidence = 0.75
			# Long stops and accidents remain on the official clock, but never slow rivals.
			if observed >= 0.5 and observed <= 1.8:
				var desired := lerpf(level, observed, float(balance.adaptation_alpha))
				level += clampf(desired - level, -float(balance.adaptation_limit), float(balance.adaptation_limit))
				confidence = minf(1.0, confidence + 0.1)
		else:
			confidence = 1.0
		player_ms = elapsed_ms
		player_splits.append(elapsed_ms + player_penalty_ms)
		advance_sector()
		save()
	if bool(course.get("finished", false)) and sector == reference.size():
		player_ms = int(round(float(course.current_s) * 1000.0))
		finalize()

func observe_progress(course: Dictionary) -> void:
	if sector != 0 or simulator_mode == "endurance_rally_v2":
		return
	var checkpoints: Array = course.get("checkpoint_times", [])
	# Imported stages may only provide official sector reference times.
	# Dense checkpoint references are optional input for early calibration.
	var checkpoint_reference: Array = stage.get("checkpoint_reference_s", [])
	while observation_cursor < checkpoints.size():
		var point: Dictionary = checkpoints[observation_cursor]
		var duration := float(int(point.time_ms) - observation_ms) / 1000.0
		observation_ms = int(point.time_ms)
		observation_cursor += 1
		var index := int(point.index) - 1
		if index < 0 or index >= checkpoint_reference.size():
			continue
		var expected := float(checkpoint_reference[index])
		if not is_finite(expected) or expected <= 0.0:
			continue
		var ratio := duration / maxf(0.001, expected)
		if ratio >= 0.25 and ratio <= 5.0 and duration > 0.0 and duration <= 8.0:
			observed_factors.append(ratio)
			observed_seconds += duration
	if observed_seconds >= 15.0 and observed_factors.size() >= 10:
		var sorted := observed_factors.duplicate()
		sorted.sort()
		var median := float(sorted[sorted.size() / 2])
		confidence = 0.25
		level = initial_level + clampf((median - initial_level) * confidence, -0.15, 0.15)

func add_event(row: Dictionary, kind: String, component: String, loss: int, severity: float, distance_km: float) -> void:
	var offset_km := 0.0
	for i in sector:
		offset_km += float(stage.sector_lengths_km[i])
	row.events.append({"type": kind, "component": component, "sector": sector, "distance_km": offset_km + distance_km, "loss_ms": loss, "severity": severity})

func set_weather_context(entry: Dictionary, compounds: Dictionary = {}) -> void:
	weather_entry = (entry as Dictionary).duplicate(true) if entry is Dictionary else {}
	weather_compounds = (compounds as Dictionary).duplicate(true) if compounds is Dictionary else {}
	# Registrar si la referencia es seca o mojada y calibrar contra ella.
	var w := float(stage.get("wetness", 0.35))
	reference_condition = {"wetness": w, "is_wet": w >= 0.3, "provenance": "stage_config.wetness como referencia; el delta por zona no multiplica la pérdida ya incorporada"}


func _zone_water_for_sector(sector_index: int) -> float:
	if weather_entry.is_empty():
		return 0.0
	var zones: Array = weather_entry.get("zones", [])
	if zones.is_empty():
		return 0.0
	if bool(stage.get("reverse_route", false)):
		var lengths: Array = stage.sector_lengths_km
		var map_distance := float(lengths[sector_index]) * 500.0
		for i in range(sector_index + 1, lengths.size()):
			map_distance += float(lengths[i]) * 1000.0
		for zone: Dictionary in zones:
			if map_distance <= float(zone.get("end_distance_m", 0.0)):
				return float(zone.get("initial_water_mm", 0.0))
		return float(zones[-1].get("initial_water_mm", 0.0))
	# 10 sectores deportivos sobre 3 zonas climáticas: mapeo por fracción.
	var frac := clampf(float(sector_index) / 10.0, 0.0, 0.999)
	var zi := clampi(int(frac * 3.0), 0, 2)
	return float((zones[zi] as Dictionary).get("initial_water_mm", 0.0))


func _rival_compound_factor(pid: String) -> float:
	# Mismo calendario y reglas de compuesto; sin multiplicar pérdidas mojadas.
	var cid := str(weather_compounds.get(pid, "gravel_normal"))
	if cid == "gravel_wet":
		return 0.992
	return 1.0


func advance_sector() -> void:
	if simulator_mode == "endurance_rally_v2":
		_advance_sector_endurance()
		return
	var km := float(stage.sector_lengths_km[sector])
	for row: Dictionary in rows:
		if row.retired:
			continue
		var random := stream(row.id, "sector", sector)
		var ratings: Dictionary = row.ratings
		var vehicle: Dictionary = balance.vehicles[row.vehicle_id]
		var aggression := float(ratings.aggression) / 100.0
		var management := float(ratings.mechanical_management) / 100.0
		var affinity := float(ratings.get(stage.surface, ratings.gravel_mud))
		var damage := 0.0
		for component: String in balance.components:
			damage += (1.0 - float(row.health[component])) * 0.025
		var comeback := 0.0
		if row.time_ms > player_ms and sector > 0:
			comeback = float(ratings.comeback) / 100.0 * 0.008
		var form := stream(row.id, "form").randf_range(-0.012, 0.012)
		var factor := float(vehicle.pace_factor) * exp((96.0 - float(ratings.pace)) * 0.003 + (94.0 - affinity) * 0.0015 + damage + float(row.fatigue) * 0.025 + form - comeback)
		var weather_factor := 1.0 + float(stage.wetness) * (100.0 - affinity) * 0.0008 + (1.0 - float(stage.visibility)) * (100.0 - float(ratings.pace)) * 0.001
		# Delta climático por zona sin duplicar lo ya incorporado: la referencia
		# (seca/mojada) está calibrada; solo se aplica la desviación local.
		if not weather_entry.is_empty():
			var zone_water := _zone_water_for_sector(sector)
			var ref_water := float(stage.get("wetness", 0.35)) * 4.0
			var delta_water := zone_water - ref_water
			var compound_relief := _rival_compound_factor(str(row.get("id", "")))
			weather_factor *= clampf(1.0 + delta_water * 0.008 * (100.0 - affinity) / 40.0, 0.97, 1.06) * compound_relief
		var seconds := float(reference[sector]) * level * factor * weather_factor * random.randf_range(0.992, 1.008)
		for component: String in balance.components:
			var vulnerability := 1.6 if component in vehicle.vulnerable else 1.0
			var exposure := 1.0 + float(stage.roughness) + float(stage.wetness) * 0.4 + float(stage.jumps) * 0.5
			row.health[component] = maxf(0.0, float(row.health[component]) - km * float(balance.wear_per_km) * vulnerability * exposure * (0.7 + aggression - management * 0.4))
			var hazard := float(balance.mechanical_rate_per_km) * vulnerability * exposure * (0.5 + aggression) * (1.5 - management) * (1.0 + (1.0 - float(row.health[component])) * 5.0)
			if random.randf() < 1.0 - exp(-hazard * km) or float(row.health[component]) <= 0.05:
				var severity := 1.0 if float(row.health[component]) <= 0.05 else random.randf()
				var at := random.randf()
				row.health[component] = maxf(0.0, float(row.health[component]) - severity * 0.5)
				if severity > float(balance.terminal_severity) and component != "tyres":
					row.retired = true
					row.status = "Abandono — " + str(balance.components[component])
					add_event(row, "mechanical_dnf", component, 0, severity, km * at)
					seconds *= at
					break
				var loss := int(random.randf_range(8.0, 50.0) * severity * 1000.0)
				seconds += float(loss) / 1000.0
				row.status = "Daños — " + str(balance.components[component])
				add_event(row, "damage", component, loss, severity, km * at)
		if not row.retired:
			var blind := 1.5 if bool(stage.blind_route) else 1.0
			var error_rate := float(balance.error_rate_per_km) * (0.3 + aggression * 2.0) * (2.0 - affinity / 100.0) * blind / maxf(0.3, float(stage.visibility))
			if random.randf() < 1.0 - exp(-error_rate * km):
				var severity := random.randf()
				var terminal := severity > 0.8
				row.retired = terminal
				row.status = "Abandono — accidente" if terminal else "Salida de pista — recuperado"
				var loss := 0 if terminal else int(random.randf_range(5.0, 45.0) * 1000.0)
				seconds = seconds * random.randf() if terminal else seconds + float(loss) / 1000.0
				add_event(row, "crash" if terminal else "off_road", "driver", loss, severity, km * random.randf())
		row.time_ms = int(row.time_ms) + maxi(1, int(round(seconds * 1000.0)))
		if not row.retired:
			row.splits.append(int(row.time_ms) + int(row.get("penalty_ms", 0)))
	sector += 1


func precompute_endurance_stage() -> void:
	precomputed_sector_rows.clear()
	precomputed_final_rows.clear()
	has_precomputed_endurance = false
	if simulator_mode != "endurance_rally_v2" or reference.is_empty():
		return
	var working_rows: Array = initial_rows.duplicate(true)
	var saved_sector := sector
	var event_cb := Callable(self, "add_event")
	var offset_km := 0.0
	for s in reference.size():
		sector = s
		var leader_total_ms := -1
		for r: Dictionary in working_rows:
			if bool(r.get("retired", false)):
				continue
			var t := int(previous_totals.get(str(r.id), 0)) + int(r.time_ms) + int(r.get("penalty_ms", 0))
			if leader_total_ms < 0 or t < leader_total_ms:
				leader_total_ms = t
		if not player_retired and player_previous_ms > 0:
			if leader_total_ms < 0 or player_previous_ms < leader_total_ms:
				leader_total_ms = player_previous_ms
		if leader_total_ms < 0:
			leader_total_ms = 0

		var zone_water := _zone_water_for_sector(s)
		var sector_km := float(stage.sector_lengths_km[s]) if s < (stage.sector_lengths_km as Array).size() else 0.5
		for row: Dictionary in working_rows:
			if row.retired:
				continue
			var before_ms := int(row.time_ms)
			var before_ev_count := (row.events as Array).size()
			var random := stream(row.id, "sector", s)
			var form_rng := stream(row.id, "form")
			var vehicle: Dictionary = vehicles_catalog.get(row.vehicle_id, {})
			var own_total := int(previous_totals.get(str(row.id), 0)) + int(row.time_ms) + int(row.get("penalty_ms", 0))
			var seconds := EnduranceModel.simulate_sector(
				row,
				vehicle,
				stage,
				balance,
				s,
				reference.size(),
				float(reference[s]),
				level,
				leg,
				leader_total_ms,
				own_total,
				zone_water,
				random,
				form_rng,
				event_cb
			)
			# Record arrival time at each newly generated event for accurate roadside timing checks.
			for ev_i in range(before_ev_count, (row.events as Array).size()):
				var ev: Dictionary = row.events[ev_i]
				var local_km := maxf(0.0, float(ev.get("distance_km", offset_km)) - offset_km)
				var frac := clampf(local_km / maxf(0.001, sector_km), 0.0, 1.0)
				var pure_s := maxf(0.0, seconds - float(int(ev.get("loss_ms", 0))) / 1000.0)
				ev["arrive_ms"] = before_ms + int(round(pure_s * frac * 1000.0))
			row.time_ms = int(row.time_ms) + maxi(1, int(round(seconds * 1000.0)))
			if not row.retired:
				row.splits.append(int(row.time_ms) + int(row.get("penalty_ms", 0)))
		offset_km += sector_km
		precomputed_sector_rows.append(working_rows.duplicate(true))
	sector = saved_sector
	precomputed_final_rows = working_rows.duplicate(true)
	has_precomputed_endurance = true


func _advance_sector_endurance() -> void:
	if has_precomputed_endurance and sector < precomputed_sector_rows.size():
		rows = (precomputed_sector_rows[sector] as Array).duplicate(true)
		sector += 1
		return
	var leader_total_ms := -1
	for r: Dictionary in rows:
		if bool(r.get("retired", false)):
			continue
		var t := int(previous_totals.get(str(r.id), 0)) + int(r.time_ms) + int(r.get("penalty_ms", 0))
		if leader_total_ms < 0 or t < leader_total_ms:
			leader_total_ms = t
	if not player_retired and player_ms > 0:
		var pt := player_previous_ms + player_ms + player_penalty_ms
		if leader_total_ms < 0 or pt < leader_total_ms:
			leader_total_ms = pt
	if leader_total_ms < 0:
		leader_total_ms = 0

	var zone_water := _zone_water_for_sector(sector)
	var event_cb := Callable(self, "add_event")
	for row: Dictionary in rows:
		if row.retired:
			continue
		var random := stream(row.id, "sector", sector)
		var form_rng := stream(row.id, "form")
		var vehicle: Dictionary = vehicles_catalog.get(row.vehicle_id, {})
		var own_total := int(previous_totals.get(str(row.id), 0)) + int(row.time_ms) + int(row.get("penalty_ms", 0))
		var seconds := EnduranceModel.simulate_sector(
			row,
			vehicle,
			stage,
			balance,
			sector,
			reference.size(),
			float(reference[sector]),
			level,
			leg,
			leader_total_ms,
			own_total,
			zone_water,
			random,
			form_rng,
			event_cb
		)
		row.time_ms = int(row.time_ms) + maxi(1, int(round(seconds * 1000.0)))
		if not row.retired:
			row.splits.append(int(row.time_ms) + int(row.get("penalty_ms", 0)))
	sector += 1

func retire_player(reason: String = "Abandono voluntario") -> void:
	if complete:
		return
	player_retired = true
	player_status = "No tomó la salida — decisión del jugador" if not started and player_ms == 0 and reason == "Abandono voluntario" else reason
	# No player observations after retirement: frozen reference and normal hazards.
	while sector < reference.size():
		advance_sector()
	finalize()

func add_penalty(entry_id: String, milliseconds: int, reason: String) -> void:
	if complete or milliseconds <= 0:
		return
	var event := {"reason": reason, "milliseconds": milliseconds, "sector": sector}
	if entry_id == "player":
		player_penalty_ms += milliseconds
		player_penalties.append(event)
		if reason == "Salida anticipada":
			started = true
	else:
		for row: Dictionary in rows:
			if row.id == entry_id:
				row.penalty_ms = int(row.get("penalty_ms", 0)) + milliseconds
				if not row.has("penalties"):
					row.penalties = []
				row.penalties.append(event)
	save()

func finalize() -> void:
	if complete:
		return
	complete = true
	if not player_retired:
		player_status = "Completado"
	for row: Dictionary in rows:
		if not row.retired:
			row.status = "Completado" if row.events.is_empty() else "Completado — " + str(row.status)
	save()

func next_stage() -> bool:
	if not complete or player_retired:
		return false
	history.append(readout().duplicate(true))
	for row: Dictionary in rows:
		if not row.retired:
			previous_totals[row.id] = int(previous_totals.get(row.id, 0)) + int(row.time_ms) + int(row.get("penalty_ms", 0))
		# Limited team service; retired cars remain retired.
		var service_budget := float(balance.service_seconds) * float(row.support)
		for component: String in balance.components:
			var repair := minf(1.0 - float(row.health[component]), minf(float(balance.service_repair) * float(row.support), service_budget / 1800.0))
			row.health[component] += repair
			service_budget -= repair * 1800.0
	player_previous_ms += player_ms + player_penalty_ms
	leg += 1
	var carried := rows.duplicate(true)
	begin_stage(carried)
	save()
	return true

func stage_reference_total_ms() -> int:
	var total := 0
	for seconds in reference:
		total += int(round(float(seconds) * 1000.0))
	return total

func apply_event_service(window_cfg: Dictionary = {}, next_surface: String = "") -> void:
	if simulator_mode == "endurance_rally_v2":
		var surf := next_surface if not next_surface.is_empty() else str(stage.get("surface", "gravel_mud"))
		for row: Dictionary in rows:
			EnduranceModel.apply_service(row, balance, window_cfg, surf)
		return
	for row: Dictionary in rows:
		if bool(row.get("retired", false)):
			continue
		var service_budget := float(balance.get("service_seconds", 900)) * float(row.get("support", 0.65))
		for component: String in balance.get("components", {}):
			var health: Dictionary = row.get("health", {})
			var missing := 1.0 - float(health.get(component, 1.0))
			var repair := minf(missing, minf(float(balance.get("service_repair", 0.3)) * float(row.get("support", 0.65)), service_budget / 1800.0))
			health[component] = float(health.get(component, 1.0)) + repair
			service_budget -= repair * 1800.0

func reconfigure_for_event_stage(stage_path: String, carried_health: Array = []) -> bool:
	var keep_seed := seed_value
	var keep_leg := leg
	var keep_level := level
	var keep_confidence := confidence
	var keep_previous := previous_totals.duplicate(true)
	var keep_player_previous := player_previous_ms
	var keep_profile := competition_profile.duplicate(true)
	var keep_car_name := player_car_name
	if not configure(stage_path, keep_seed, carried_health, keep_profile):
		return false
	leg = keep_leg
	level = keep_level
	confidence = keep_confidence
	previous_totals = keep_previous
	player_previous_ms = keep_player_previous
	player_car_name = keep_car_name
	return true

func _best_rival_split_ms(split_index: int) -> Variant:
	if split_index < 0:
		return null
	var best_rival: Variant = null
	for row: Dictionary in rows:
		var splits: Array = row.get("splits", [])
		if splits.size() <= split_index:
			continue
		var rival_time := int(splits[split_index])
		if best_rival == null or rival_time < int(best_rival):
			best_rival = rival_time
	return best_rival


func partial_delta_ms() -> Variant:
	if player_splits.is_empty():
		return null
	var split_index := player_splits.size() - 1
	var best_rival: Variant = _best_rival_split_ms(split_index)
	return null if best_rival == null else int(player_splits[split_index]) - int(best_rival)


func _build_sector_deltas_ms() -> Array:
	var deltas: Array = []
	for i in player_splits.size():
		var best_rival: Variant = _best_rival_split_ms(i)
		deltas.append(null if best_rival == null else int(player_splits[i]) - int(best_rival))
	return deltas


func _build_split_standings_window() -> Array:
	if player_splits.is_empty():
		return []
	var split_index := player_splits.size() - 1
	var board: Array = []
	for row: Dictionary in rows:
		if bool(row.get("retired", false)):
			continue
		var splits: Array = row.get("splits", [])
		if splits.size() <= split_index:
			continue
		board.append({
			"id": str(row.get("id", "")),
			"name": str(row.get("name", "")),
			"time_ms": int(splits[split_index]),
			"player": false,
		})
	board.append({
		"id": "player",
		"name": "Jugador",
		"time_ms": int(player_splits[split_index]),
		"player": true,
	})
	board.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a.time_ms) != int(b.time_ms):
			return int(a.time_ms) < int(b.time_ms)
		if bool(a.player) != bool(b.player):
			return bool(a.player)
		return str(a.id) < str(b.id))
	var player_idx := 0
	for i in board.size():
		board[i]["position"] = i + 1
		if bool(board[i].player):
			player_idx = i
	if board.size() <= 3:
		return board
	var start_idx := clampi(player_idx - 1, 0, board.size() - 3)
	return board.slice(start_idx, start_idx + 3)


func readout(extra_player_penalty_ms: int = 0) -> Dictionary:
	var total_player_penalty := player_penalty_ms + extra_player_penalty_ms
	var ordered: Array = []
	for row: Dictionary in rows:
		var result := row.duplicate(true)
		var row_retired := bool(row.get("retired", false))
		var row_time_ms := int(row.get("time_ms", 0))
		var row_penalty_ms := int(row.get("penalty_ms", 0))
		var row_id := str(row.get("id", ""))
		var row_splits: Array = row.get("splits", [])
		result.retired = row_retired
		result.id = row_id
		result.stage_ms = null if row_retired else row_time_ms + row_penalty_ms
		result.total_ms = null if row_retired else int(previous_totals.get(row_id, 0)) + row_time_ms + row_penalty_ms
		result.penalty_ms = row_penalty_ms
		result.partial_index = row_splits.size()
		result.partial_ms = null if row_splits.is_empty() else row_splits[-1]
		result.player = false
		ordered.append(result)
	ordered.append({"id": "player", "name": "Jugador", "car": player_car_name, "team": "Privado", "stage_ms": null if player_retired else player_ms + total_player_penalty, "total_ms": null if player_retired else player_previous_ms + player_ms + total_player_penalty, "retired": player_retired, "status": player_status, "player": true, "penalty_ms": total_player_penalty, "penalties": player_penalties.duplicate(true), "partial_index": player_splits.size(), "partial_ms": null if player_splits.is_empty() else player_ms + total_player_penalty, "splits": player_splits.duplicate()})
	ordered.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if a.retired != b.retired:
			return not a.retired
		if a.total_ms != b.total_ms:
			return int(a.total_ms) < int(b.total_ms)
		return str(a.id) < str(b.id))
	var position := 0
	var previous_time: int = -1
	var previous_position: int = 0
	var player_position := 0
	var leader_ms: int = 0
	for row: Dictionary in ordered:
		if not row.retired:
			position += 1
			row.position = previous_position if int(row.total_ms) == previous_time else position
			previous_time = int(row.total_ms)
			previous_position = int(row.position)
			if position == 1:
				leader_ms = int(row.total_ms)
		else:
			row.position = 0
		if row.player:
			player_position = int(row.position)
	return {"rows": ordered, "sector": sector, "sector_count": reference.size(), "sector_deltas_ms": _build_sector_deltas_ms(), "split_standings": _build_split_standings_window(), "complete": complete, "leg": leg, "player_retired": player_retired, "player_position": player_position, "delta_ms": player_previous_ms + player_ms + total_player_penalty - leader_ms, "confidence": confidence, "fallback": confidence == 0.0, "error": error}

func save() -> bool:
	if save_path.is_empty():
		return true
	var document := {"version": VERSION, "stage_id": stage.id, "seed": seed_value, "leg": leg, "sector": sector, "initial_confidence": initial_confidence, "initial_level": initial_level, "level": level, "confidence": confidence, "complete": complete, "started": started, "rows": rows, "initial_rows": initial_rows, "player_ms": player_ms, "player_penalty_ms": player_penalty_ms, "player_penalties": player_penalties, "player_retired": player_retired, "player_status": player_status, "player_splits": player_splits, "previous_totals": previous_totals, "player_previous_ms": player_previous_ms, "history": history}
	var file := FileAccess.open(save_path + ".tmp", FileAccess.WRITE)
	if file == null:
		error = "No se pudo guardar competición"
		return false
	file.store_string(JSON.stringify(document, "", true, true))
	file.close()
	var result := DirAccess.rename_absolute(ProjectSettings.globalize_path(save_path + ".tmp"), ProjectSettings.globalize_path(save_path))
	if result != OK:
		error = "No se pudo reemplazar guardado"
	return result == OK

func restore() -> bool:
	if not FileAccess.file_exists(save_path):
		return false
	var data := read_json(save_path)
	if int(data.get("version", -1)) != VERSION or data.get("stage_id", "") != stage.id:
		return false
	for key: String in ["leg", "sector", "level", "confidence", "complete", "rows", "initial_rows", "player_ms", "player_penalty_ms", "player_retired", "player_status", "player_splits", "previous_totals", "player_previous_ms", "history"]:
		if not data.has(key):
			return false
	if not data.rows is Array or not data.initial_rows is Array or data.rows.size() != entries.size() or data.initial_rows.size() != entries.size():
		return false
	if int(data.sector) < 0 or int(data.sector) > reference.size() or not is_finite(float(data.level)) or float(data.level) <= 0.0:
		return false
	for collection: Array in [data.rows, data.initial_rows]:
		for i in collection.size():
			var row: Variant = collection[i]
			if not row is Dictionary or row.get("id", "") != entries[i].driver_id:
				return false
			for required: String in ["health", "splits", "events", "status", "retired", "time_ms", "ratings", "support", "vehicle_id", "start_status", "fatigue", "name", "car", "team"]:
				if not row.has(required):
					return false
			if not row.health is Dictionary or not row.splits is Array or not row.events is Array:
				return false
			for component: String in balance.components:
				if not row.health.has(component):
					return false
	seed_value = int(data.seed)
	leg = int(data.leg)
	sector = int(data.sector)
	level = float(data.level)
	initial_level = float(data.get("initial_level", level))
	initial_confidence = float(data.get("initial_confidence", 0.0))
	confidence = float(data.confidence)
	complete = bool(data.complete)
	started = bool(data.get("started", sector > 0))
	rows = data.rows
	initial_rows = data.initial_rows
	player_ms = int(data.player_ms)
	player_penalty_ms = int(data.player_penalty_ms)
	player_penalties = data.get("player_penalties", [])
	player_retired = bool(data.player_retired)
	player_status = data.player_status
	player_splits = data.player_splits
	previous_totals = data.previous_totals
	player_previous_ms = int(data.player_previous_ms)
	history = data.history
	return true
