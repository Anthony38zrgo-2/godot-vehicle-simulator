class_name RallyEnduranceModel
extends RefCounted
## Pure endurance rally AI simulation model (endurance_rally_v2).
## Deterministic by (seed, leg, driver_id, purpose, sector). Zero scene/physics dependencies.
## Models: vehicle physics deltas, Andean altitude & grades, 10-tire pool & spares,
## tactical push modes, contextual subsystem wear, cascading failures, emergency kits,
## and 30-minute service park triage with overtime penalties.

const PRIORITY_REPAIR_ORDER := [
	"cooling",
	"engine",
	"brakes",
	"transmission",
	"suspension",
	"steering",
	"electrical",
	"structure",
	"tyres",
]


static func init_tire_pool(entry: Dictionary) -> Dictionary:
	var plan: Dictionary = entry.get("tire_pool_plan", {"gravel_normal": 4, "asphalt_dry": 2, "asphalt_mixed": 4})
	var pool: Array = []
	var next_id := 1
	for cid: String in ["gravel_normal", "asphalt_mixed", "asphalt_dry"]:
		var count := int(plan.get(cid, 0))
		for _i in count:
			pool.append({"id": next_id, "compound": cid, "wear": 0.0, "punctured": false})
			next_id += 1
	while pool.size() < 10:
		pool.append({"id": next_id, "compound": "gravel_normal", "wear": 0.0, "punctured": false})
		next_id += 1
	return {
		"pool": pool,
		"mounted_ids": [],
		"spare_ids": [],
		"mounted_compound": "gravel_normal",
		"spares_target": clampi(int(entry.get("spares_carried", 2)), 1, 2),
	}


static func fit_tires_for_surface(row: Dictionary, target_surface: String, repair_punctures: bool = false) -> int:
	## Selects 4 mounted tires + up to spares_target spares from the fixed 10-tire pool.
	## Returns the number of wheel changes performed (for service park time accounting).
	var tstate: Dictionary = row.get("tire_state", {})
	if tstate.is_empty():
		return 0
	var pool: Array = tstate.get("pool", [])
	if repair_punctures:
		for tire: Dictionary in pool:
			if bool(tire.get("punctured", false)) and float(tire.get("wear", 0.0)) < 0.92:
				tire["punctured"] = false

	var ratings: Dictionary = row.get("ratings", {})
	var risk := float(ratings.get("risk_appetite", 50.0)) / 100.0
	var desired_order: Array[String] = []
	if target_surface == "gravel_mud":
		desired_order = ["gravel_normal", "asphalt_mixed", "asphalt_dry"]
	elif target_surface == "asphalt_snow":
		desired_order = ["asphalt_mixed", "gravel_normal", "asphalt_dry"]
	else:
		# Upcoming asphalt loop in CDI includes Abra Ticlio snow (SS04/SS05).
		# High-risk tarmac attackers gamble on asphalt_dry; safer drivers take asphalt_mixed.
		if risk >= 0.72:
			desired_order = ["asphalt_dry", "asphalt_mixed", "gravel_normal"]
		else:
			desired_order = ["asphalt_mixed", "asphalt_dry", "gravel_normal"]

	var chosen_compound := desired_order[0]
	for cid in desired_order:
		var usable := 0
		for tire: Dictionary in pool:
			if str(tire.get("compound", "")) == cid and not bool(tire.get("punctured", false)) and float(tire.get("wear", 0.0)) < 0.95:
				usable += 1
		if usable >= 4:
			chosen_compound = cid
			break

	# Rank all usable tires: prefer chosen_compound first, then lowest wear.
	var candidates: Array = []
	for tire: Dictionary in pool:
		if bool(tire.get("punctured", false)) or float(tire.get("wear", 0.0)) >= 0.99:
			continue
		var cid := str(tire.get("compound", ""))
		var match_rank := 0 if cid == chosen_compound else (1 if cid == desired_order[1] else 2)
		candidates.append({"id": int(tire["id"]), "rank": match_rank, "wear": float(tire["wear"]), "compound": cid})
	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a["rank"]) != int(b["rank"]):
			return int(a["rank"]) < int(b["rank"])
		if not is_equal_approx(float(a["wear"]), float(b["wear"])):
			return float(a["wear"]) < float(b["wear"])
		return int(a["id"]) < int(b["id"])
	)

	var old_mounted: Array = tstate.get("mounted_ids", [])
	var new_mounted: Array = []
	var new_spares: Array = []
	var spares_target := clampi(int(tstate.get("spares_target", 2)), 1, 2)
	for c: Dictionary in candidates:
		if new_mounted.size() < 4:
			new_mounted.append(int(c["id"]))
		elif new_spares.size() < spares_target:
			new_spares.append(int(c["id"]))

	var changes := 0
	for tid in new_mounted:
		if not old_mounted.has(tid):
			changes += 1
	tstate["mounted_ids"] = new_mounted
	tstate["spare_ids"] = new_spares
	tstate["mounted_compound"] = chosen_compound
	row["tire_state"] = tstate
	row["mounted_compound"] = chosen_compound
	return changes


static func _mounted_avg_wear(row: Dictionary) -> float:
	var tstate: Dictionary = row.get("tire_state", {})
	var pool: Array = tstate.get("pool", [])
	var mounted_ids: Array = tstate.get("mounted_ids", [])
	if mounted_ids.is_empty():
		return 0.0
	var total := 0.0
	var count := 0
	for tire: Dictionary in pool:
		if mounted_ids.has(int(tire.get("id", 0))):
			total += float(tire.get("wear", 0.0))
			count += 1
	return total / float(maxi(1, count))


static func _apply_mounted_tire_wear(row: Dictionary, wear_delta: float) -> void:
	var tstate: Dictionary = row.get("tire_state", {})
	var pool: Array = tstate.get("pool", [])
	var mounted_ids: Array = tstate.get("mounted_ids", [])
	for tire: Dictionary in pool:
		if mounted_ids.has(int(tire.get("id", 0))):
			tire["wear"] = clampf(float(tire.get("wear", 0.0)) + wear_delta, 0.0, 1.0)


static func _consume_spare_on_puncture(row: Dictionary) -> bool:
	var tstate: Dictionary = row.get("tire_state", {})
	var pool: Array = tstate.get("pool", [])
	var mounted_ids: Array = tstate.get("mounted_ids", [])
	var spare_ids: Array = tstate.get("spare_ids", [])
	if mounted_ids.is_empty():
		return false
	var punctured_id := int(mounted_ids[0])
	for tire: Dictionary in pool:
		if int(tire.get("id", 0)) == punctured_id:
			tire["punctured"] = true
			tire["wear"] = clampf(float(tire.get("wear", 0.0)) + 0.18, 0.0, 1.0)
			break
	if spare_ids.is_empty():
		return false
	var replacement_id := int(spare_ids[0])
	spare_ids.remove_at(0)
	mounted_ids[0] = replacement_id
	tstate["mounted_ids"] = mounted_ids
	tstate["spare_ids"] = spare_ids
	row["tire_state"] = tstate
	return true


static func choose_tactic(row: Dictionary, leader_total_ms: int, own_total_ms: int, leg: int, sector_idx: int) -> String:
	var health: Dictionary = row.get("health", {})
	var min_critical := minf(
		minf(float(health.get("engine", 1.0)), float(health.get("cooling", 1.0))),
		minf(float(health.get("brakes", 1.0)), float(health.get("transmission", 1.0)))
	)
	var min_chassis := minf(float(health.get("suspension", 1.0)), float(health.get("steering", 1.0)))
	var avg_tire_wear := _mounted_avg_wear(row)
	if min_critical < 0.30 or min_chassis < 0.25 or avg_tire_wear >= 0.90:
		return "LIMP"

	var ratings: Dictionary = row.get("ratings", {})
	var aggression := float(ratings.get("aggression", 50.0)) / 100.0
	var management := float(ratings.get("mechanical_management", 70.0)) / 100.0
	var risk := float(ratings.get("risk_appetite", 50.0)) / 100.0
	var comeback := float(ratings.get("comeback", 75.0)) / 100.0

	# Preserve if car/tires are stressed and driver values management.
	var preserve_threshold := 0.50 + management * 0.14 - risk * 0.12
	if min_critical < preserve_threshold or avg_tire_wear > (0.68 - management * 0.08):
		return "CONSERVE"

	# Attack if chasing close to the lead or naturally aggressive on opening/final push.
	var gap_s := float(own_total_ms - leader_total_ms) / 1000.0
	if gap_s > 4.0 and gap_s < 45.0 and (aggression + comeback) * 0.5 > 0.72 and min_critical > 0.62:
		return "ATTACK"
	if aggression >= 0.84 and min_critical > 0.55:
		return "ATTACK"
	if leg >= 7 and gap_s > 0.0 and gap_s < 25.0 and comeback > 0.80 and min_critical > 0.55:
		return "ATTACK"
	if gap_s <= -25.0 and management >= 0.78 and sector_idx >= 1:
		return "CONSERVE"
	return "BALANCED"


static func _specialty_pace_delta(specialty_id: String, profile: Dictionary, leg: int, sector_idx: int, sector_count: int) -> float:
	var curv := float(profile.get("curvature_index", 0.4))
	var elev := float(profile.get("net_elevation_m", 0.0))
	var surf := str(profile.get("surface", "gravel_mud"))
	match specialty_id:
		"all_rounder":
			return -0.005
		"sprint":
			if sector_idx == 0 or leg == 1:
				return -0.009
			if sector_idx == sector_count - 1:
				return -0.005
			return 0.0
		"high_speed":
			return -0.010 * (1.0 - curv)
		"acceleration":
			return -0.009 if elev > 25.0 or sector_idx == 0 else -0.003
		"evasion":
			return -0.008 if (surf == "asphalt_snow" or curv > 0.55) else 0.0
		"late_braker":
			return -0.008 if surf == "asphalt" else 0.002
		"endurance", "survivor":
			return -0.006 if leg >= 5 else 0.003
		"clean_circuit":
			return -0.005 if surf == "asphalt" else 0.003
		"bruiser", "chaos":
			return -0.006 if curv < 0.45 else 0.002
	return 0.0


static func _failure_label(vehicle: Dictionary, balance: Dictionary, component: String) -> String:
	var notes: Dictionary = vehicle.get("failure_notes", {})
	if notes.has(component) and not str(notes[component]).is_empty():
		return str(notes[component])
	var comps: Dictionary = balance.get("components", {})
	return str(comps.get(component, component))


static func simulate_sector(
	row: Dictionary,
	vehicle: Dictionary,
	stage: Dictionary,
	balance: Dictionary,
	sector_idx: int,
	sector_count: int,
	ref_seconds: float,
	level: float,
	leg: int,
	leader_total_ms: int,
	own_total_ms: int,
	weather_water_mm: float,
	random: RandomNumberGenerator,
	form_rng: RandomNumberGenerator,
	add_event_cb: Callable
) -> float:
	var km := float(stage.sector_lengths_km[sector_idx])
	var profiles: Array = stage.get("sector_profiles", [])
	var profile: Dictionary = profiles[sector_idx] if sector_idx < profiles.size() else {
		"surface": str(stage.get("surface", "gravel_mud")),
		"snow_fraction": 0.0,
		"avg_altitude_m": 4500.0,
		"net_elevation_m": 0.0,
		"steep_up_fraction": 0.0,
		"steep_down_fraction": 0.0,
		"curvature_index": 0.4,
		"roughness": float(stage.get("roughness", 0.35)),
		"jumps": float(stage.get("jumps", 0.1)),
	}

	var surf := str(profile.get("surface", stage.get("surface", "gravel_mud")))
	var snow_frac := float(profile.get("snow_fraction", 0.0))
	var avg_alt := float(profile.get("avg_altitude_m", 4500.0))
	var net_elev := float(profile.get("net_elevation_m", 0.0))
	var steep_up := float(profile.get("steep_up_fraction", 0.0))
	var steep_down := float(profile.get("steep_down_fraction", 0.0))
	var curv := float(profile.get("curvature_index", 0.4))
	var roughness := float(profile.get("roughness", stage.get("roughness", 0.35)))
	var jumps := float(profile.get("jumps", stage.get("jumps", 0.1)))

	var ratings: Dictionary = row.get("ratings", {})
	var pace_rating := float(ratings.get("pace", 80.0))
	var asphalt_rating := float(ratings.get("asphalt", 80.0))
	var gravel_rating := float(ratings.get("gravel_mud", 80.0))
	var management := float(ratings.get("mechanical_management", 75.0)) / 100.0
	var tire_mgmt := float(ratings.get("tire_management", 75.0)) / 100.0
	var consistency := float(ratings.get("consistency", 80.0)) / 100.0
	var aggression := float(ratings.get("aggression", 55.0)) / 100.0
	var specialty_id := str(row.get("specialty_id", ""))

	var affinity := asphalt_rating
	if surf == "gravel_mud":
		affinity = gravel_rating
	elif surf == "asphalt_snow":
		affinity = asphalt_rating * 0.45 + gravel_rating * 0.55

	# 1. Tactical push mode
	var tactic := choose_tactic(row, leader_total_ms, own_total_ms, leg, sector_idx)
	row["tactic"] = tactic
	var tactic_map: Dictionary = balance.get("tactic_modifiers", {})
	var tmod: Dictionary = tactic_map.get(tactic, {"pace": 1.0, "wear": 1.0, "hazard": 1.0, "error": 1.0})

	# 2. Vehicle physics pace factor
	var veh_factor := float(vehicle.get("base_pace_factor", 1.0))
	var surf_deltas: Dictionary = vehicle.get("surface_pace_delta", {})
	veh_factor += float(surf_deltas.get(surf, 0.0))

	if not bool(vehicle.get("has_lsd", true)):
		if surf == "gravel_mud":
			veh_factor += float(balance.get("open_diff_loose_pace_penalty", 0.028))
		elif surf == "asphalt_snow":
			veh_factor += float(balance.get("open_diff_snow_pace_penalty", 0.042))
		elif weather_water_mm > 1.5:
			veh_factor += 0.014

	var alt_scale := clampf((avg_alt - 3000.0) / 1800.0, 0.0, 1.2)
	var climb_intensity := clampf(net_elev / 120.0, 0.0, 1.2) + steep_up * 0.5
	veh_factor += float(vehicle.get("altitude_climb_penalty", 0.015)) * alt_scale * (0.45 + climb_intensity)
	veh_factor += float(vehicle.get("hairpin_agility_delta", 0.0)) * curv

	# Spare wheel mass penalty
	var spares_now := ((row.get("tire_state", {}) as Dictionary).get("spare_ids", []) as Array).size()
	veh_factor += float(spares_now) * float(balance.get("spare_mass_pace_penalty_per_wheel", 0.0025))

	# 3. Compound × surface & tire wear factor
	var compound := str(row.get("mounted_compound", "gravel_normal"))
	var cmatrix: Dictionary = balance.get("compound_surface_matrix", {})
	var csurf: Dictionary = ((cmatrix.get(compound, {}) as Dictionary).get(surf, {}) as Dictionary)
	var compound_pace := float(csurf.get("pace", 1.0))
	var compound_wear := float(csurf.get("wear", 1.0))
	var compound_err := float(csurf.get("error", 1.0))
	var compound_punct := float(csurf.get("puncture", 1.0))

	var avg_tire_wear := _mounted_avg_wear(row)
	var wear_pace_penalty := 0.0
	if avg_tire_wear > 0.45:
		wear_pace_penalty = pow((avg_tire_wear - 0.45) / 0.55, 1.5) * 0.075

	# 4. Driver pace, fatigue, specialty & stage form
	var fatigue_rate := 0.016 if specialty_id in ["endurance", "survivor"] else 0.024
	var fatigue := minf(0.45, float(leg - 1) * fatigue_rate)
	row["fatigue"] = fatigue
	var stage_form := form_rng.randf_range(-0.010, 0.010)
	var spec_delta := _specialty_pace_delta(specialty_id, profile, leg, sector_idx, sector_count)
	var driver_exp := (92.0 - pace_rating) * 0.0032 + (90.0 - affinity) * 0.0016 + fatigue * 0.022 + stage_form + spec_delta

	# 5. Component damage pace penalty
	var health: Dictionary = row.get("health", {})
	var damage_penalty := 0.0
	damage_penalty += (1.0 - float(health.get("engine", 1.0))) * 0.095
	damage_penalty += (1.0 - float(health.get("cooling", 1.0))) * (0.060 if float(health.get("cooling", 1.0)) < 0.65 else 0.015)
	damage_penalty += (1.0 - float(health.get("transmission", 1.0))) * 0.075
	damage_penalty += (1.0 - float(health.get("suspension", 1.0))) * 0.045
	damage_penalty += (1.0 - float(health.get("steering", 1.0))) * 0.040
	damage_penalty += (1.0 - float(health.get("brakes", 1.0))) * (0.085 if net_elev < -25.0 or steep_down > 0.25 else 0.025)
	damage_penalty += (1.0 - float(health.get("electrical", 1.0))) * 0.025
	damage_penalty += (1.0 - float(health.get("structure", 1.0))) * 0.030

	# Weather water penalty
	var weather_mult := 1.0 + clampf(weather_water_mm, 0.0, 10.0) * 0.006 * (1.35 - affinity / 100.0)
	var noise := random.randf_range(0.992, 1.008)

	var seconds := ref_seconds * level * veh_factor * exp(driver_exp + damage_penalty + wear_pace_penalty) * compound_pace * float(tmod["pace"]) * weather_mult * noise

	# 6. Tire wear update for mounted set
	var base_tire_wear_km := 0.0135 * compound_wear * (0.75 + roughness * 0.65) * (0.85 + aggression * 0.45 - tire_mgmt * 0.30) * float(tmod["wear"])
	var susp_dir_min := minf(float(health.get("suspension", 1.0)), float(health.get("steering", 1.0)))
	if susp_dir_min < 0.55:
		base_tire_wear_km *= 1.50
	_apply_mounted_tire_wear(row, km * base_tire_wear_km)

	# 7. Contextual subsystem wear, cascades & mechanical hazards
	var vulns: Dictionary = vehicle.get("vulnerabilities", {})
	var base_wear := float(balance.get("base_wear_per_km", 0.0048))
	var base_haz := float(balance.get("base_mechanical_hazard_per_km", 0.00145))
	var term_mech := float(balance.get("terminal_mechanical_severity", 0.86))
	var drum_brakes := bool(vehicle.get("drum_brakes", false))
	var mass_stress := clampf((float(vehicle.get("mass_kg", 1050.0)) - 950.0) / 800.0, 0.0, 1.0)
	var wet_factor := clampf(weather_water_mm / 4.0 + snow_frac * 0.7, 0.0, 1.5)
	var stress_driver := clampf(0.68 + aggression * 0.75 - management * 0.42, 0.35, 1.65) * float(tmod["wear"])
	var hazard_driver := clampf(0.55 + aggression * 0.80, 0.45, 1.55) * (1.42 - management * 0.62) * float(tmod["hazard"])

	for comp: String in PRIORITY_REPAIR_ORDER:
		if not health.has(comp):
			continue
		var vuln := float(vulns.get(comp, 1.0))
		var ctx := 1.0
		match comp:
			"cooling":
				ctx = 0.70 + climb_intensity * 1.15 + alt_scale * 0.35 + (0.25 if surf == "gravel_mud" else 0.0)
			"engine":
				ctx = 0.75 + climb_intensity * 0.85 + alt_scale * 0.30
				if float(health.get("cooling", 1.0)) < 0.55:
					ctx *= 2.35 # Cascading overheat -> engine failure!
			"brakes":
				var desc := clampf(-net_elev / 110.0, 0.0, 1.3) + steep_down * 0.9 + curv * 0.45
				ctx = 0.55 + desc * (1.45 if drum_brakes else 0.95) * (1.0 + mass_stress * 0.55)
			"transmission":
				ctx = 0.75 + climb_intensity * 0.55 + roughness * 0.55 + curv * 0.35
			"suspension":
				ctx = 0.50 + roughness * 1.45 + jumps * 0.90 + mass_stress * 0.30
			"steering":
				ctx = 0.55 + roughness * 1.25 + curv * 0.45
			"structure":
				ctx = 0.40 + roughness * 1.25 + jumps * 1.10
			"electrical":
				ctx = 0.55 + wet_factor * 1.15 + roughness * 0.45
			"tyres":
				ctx = (0.55 + roughness * 1.35 + jumps * 0.45) * compound_punct
				if avg_tire_wear > 0.65:
					ctx *= 1.65

		var cur_h := float(health[comp])
		var delta_wear := km * base_wear * vuln * ctx * stress_driver
		cur_h = maxf(0.0, cur_h - delta_wear)
		health[comp] = cur_h

		var health_amp := 1.0 + (1.0 - cur_h) * 4.2
		var haz := base_haz * vuln * ctx * hazard_driver * health_amp
		if comp == "engine" and float(health.get("cooling", 1.0)) < 0.50:
			haz *= 2.1

		if random.randf() < (1.0 - exp(-haz * km)) or (cur_h <= 0.06 and comp != "tyres"):
			var at := random.randf_range(0.15, 0.92)
			if comp == "tyres":
				# Puncture resolution with real spare wheel pool!
				var swapped := _consume_spare_on_puncture(row)
				if swapped:
					var swap_s := random.randf_range(float(balance.get("puncture_swap_min_s", 75.0)), float(balance.get("puncture_swap_max_s", 115.0)))
					swap_s *= (1.15 - float(row.get("support", 0.7)) * 0.25)
					seconds += swap_s
					health["tyres"] = maxf(0.45, cur_h)
					var label := _failure_label(vehicle, balance, "tyres")
					row["status"] = "Pinchazo (rueda cambiada) — " + label
					add_event_cb.call(row, "puncture", "tyres", int(round(swap_s * 1000.0)), 0.5, km * at)
				else:
					var flats := int(row.get("unrepaired_flats", 0)) + 1
					row["unrepaired_flats"] = flats
					if flats >= 2:
						row["retired"] = true
						row["status"] = "Abandono — sin ruedas de repuesto"
						add_event_cb.call(row, "mechanical_dnf", "tyres", 0, 1.0, km * at)
						seconds *= at
						break
					var limp_s := seconds * 0.35
					seconds += limp_s
					health["suspension"] = maxf(0.0, float(health.get("suspension", 1.0)) - 0.22)
					health["structure"] = maxf(0.0, float(health.get("structure", 1.0)) - 0.15)
					row["status"] = "Rodando en llanta (sin repuesto)"
					add_event_cb.call(row, "damage", "tyres", int(round(limp_s * 1000.0)), 0.82, km * at)
				continue

			var severity := 1.0 if cur_h <= 0.06 else random.randf()
			health[comp] = maxf(0.0, cur_h - severity * 0.42)
			var label := _failure_label(vehicle, balance, comp)

			if severity > term_mech or float(health[comp]) <= 0.02:
				row["retired"] = true
				row["status"] = "Abandono — " + label
				add_event_cb.call(row, "mechanical_dnf", comp, 0, severity, km * at)
				seconds *= at
				break

			# Try emergency roadside repair kit if severe and available
			var kits: Array = row.get("repair_kits", [true, true])
			var used_kit := false
			if severity >= 0.56 and comp in ["cooling", "engine", "transmission", "suspension", "steering", "brakes", "electrical"]:
				for ki in kits.size():
					if bool(kits[ki]):
						kits[ki] = false
						row["repair_kits"] = kits
						var kit_s := random.randf_range(float(balance.get("emergency_kit_min_s", 60.0)), float(balance.get("emergency_kit_max_s", 150.0)))
						seconds += kit_s
						health[comp] = minf(0.75, float(health[comp]) + float(balance.get("emergency_kit_recovery", 0.32)))
						row["status"] = "Reparación en tramo — " + label
						add_event_cb.call(row, "roadside_repair", comp, int(round(kit_s * 1000.0)), severity, km * at)
						used_kit = true
						break
			if not used_kit:
				var loss_s := random.randf_range(10.0, 52.0) * severity
				seconds += loss_s
				row["status"] = "Daños — " + label
				add_event_cb.call(row, "damage", comp, int(round(loss_s * 1000.0)), severity, km * at)

	# 8. Driver error / off-road / crash (decoupled consistency + aggression + brake/chassis cascades)
	if not bool(row.get("retired", false)):
		var base_err := float(balance.get("base_error_rate_per_km", 0.0036))
		var err_rate := base_err * (0.35 + aggression * 1.45) * (1.65 - consistency * 0.90) * (1.60 - affinity / 125.0) * compound_err * float(tmod["error"])
		if surf == "asphalt_snow":
			err_rate *= 1.45
		if float(health.get("brakes", 1.0)) < 0.50:
			err_rate *= 1.75
		if susp_dir_min < 0.55:
			err_rate *= 1.45
		if avg_tire_wear > 0.72:
			err_rate *= 1.35
		if specialty_id == "evasion":
			err_rate *= 0.72
		elif specialty_id == "clean_circuit":
			err_rate *= 0.78

		if random.randf() < (1.0 - exp(-err_rate * km)):
			var severity := random.randf()
			var at := random.randf_range(0.15, 0.92)
			var terminal := severity > float(balance.get("terminal_crash_severity", 0.84))
			if terminal:
				row["retired"] = true
				row["status"] = "Abandono — accidente"
				add_event_cb.call(row, "crash", "driver", 0, severity, km * at)
				seconds *= at
			else:
				var loss_s := random.randf_range(8.0, 48.0) * (0.5 + severity * 0.8)
				seconds += loss_s
				health["structure"] = maxf(0.0, float(health.get("structure", 1.0)) - severity * 0.22)
				health["suspension"] = maxf(0.0, float(health.get("suspension", 1.0)) - severity * 0.16)
				row["status"] = "Salida de pista — recuperado"
				add_event_cb.call(row, "off_road", "driver", int(round(loss_s * 1000.0)), severity, km * at)

	row["health"] = health
	return maxf(1.0, seconds)


static func apply_service(
	row: Dictionary,
	balance: Dictionary,
	window_cfg: Dictionary,
	next_surface: String
) -> void:
	if bool(row.get("retired", false)):
		return
	var limit_min := float(window_cfg.get("repair_minutes", balance.get("service_default_minutes", 30.0)))
	var pen_per_min := int(window_cfg.get("repair_penalty_seconds_per_minute", balance.get("service_overtime_penalty_s_per_min", 10)))
	var max_overtime := float(balance.get("service_max_overtime_minutes", 8.0))
	var support := clampf(float(row.get("support", 0.70)), 0.45, 1.0)
	# Works-grade crews repair ~25-30% faster than privateers inside the same 30-min clock.
	var crew_time_mult := 1.18 - support * 0.34
	var ratings: Dictionary = row.get("ratings", {})
	var risk := float(ratings.get("risk_appetite", 50.0)) / 100.0

	var minutes_used := 0.0
	# 1. Tire fitment for next loop surface + puncture repair in service park
	var wheel_changes := fit_tires_for_surface(row, next_surface, true)
	minutes_used += float(wheel_changes) * 1.0
	var repaired_flats := int(row.get("unrepaired_flats", 0))
	if repaired_flats > 0:
		minutes_used += float(repaired_flats) * 4.0
		row["unrepaired_flats"] = 0

	# 2. Triage damaged subsystems in survival priority order
	var full_costs: Dictionary = balance.get("service_repair_minutes_full", {})
	var health: Dictionary = row.get("health", {})
	var allowed_budget := limit_min + (max_overtime if risk >= 0.45 else 3.0)

	for comp: String in PRIORITY_REPAIR_ORDER:
		if not health.has(comp):
			continue
		var cur := float(health[comp])
		var missing := 1.0 - cur
		if missing <= 0.03:
			continue
		var is_critical := comp in ["cooling", "engine", "brakes", "transmission"]
		var cap := allowed_budget if (is_critical and cur < 0.55) else limit_min
		var rem_min := cap - minutes_used
		if rem_min <= 0.25:
			continue
		var full_min := float(full_costs.get(comp, 20.0)) * crew_time_mult
		var needed_min := missing * full_min
		var spend_min := minf(needed_min, rem_min)
		var restored := spend_min / maxf(1.0, full_min)
		health[comp] = minf(1.0, cur + restored)
		minutes_used += spend_min

	row["health"] = health

	# 3. Overtime penalty parity with player (10 s per minute over 30 min)
	if minutes_used > limit_min + 0.05:
		var over_min := int(ceilf(minutes_used - limit_min))
		var pen_ms := over_min * pen_per_min * 1000
		if pen_ms > 0:
			row["service_overtime_penalty_ms"] = int(row.get("service_overtime_penalty_ms", 0)) + pen_ms
			row["penalty_ms"] = int(row.get("penalty_ms", 0)) + pen_ms
			var pens: Array = row.get("penalties", [])
			pens.append({"reason": "Exceso en parque de asistencia (+%d min)" % over_min, "milliseconds": pen_ms, "sector": -1})
			row["penalties"] = pens
