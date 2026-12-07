extends SceneTree
## Contract + 1,000-rally Monte Carlo calibration check for CDI Blacklist (endurance_rally_v2).

const EventManager := preload("res://scripts/rally/rally_event_manager.gd")
const Competition := preload("res://scripts/rally/rally_competition.gd")

const MONTE_CARLO_RUNS := 1000
var failures: Array[String] = []


func check(ok: bool, msg: String) -> void:
	if not ok:
		failures.append(msg)
		push_error(msg)


func _initialize() -> void:
	call_deferred("_run")


func _simulate_full_cdi_rally(seed_val: int, player_factor: float = 1.0, retire_player_ss1: bool = false) -> Dictionary:
	var ev := EventManager.new()
	var ok := ev.begin_event({
		"event_path": "cdi_rally",
		"save_path": "",
		"seed": seed_val,
		"vehicle_key": "rt-lancia-stratos",
		"setup_accepted": true,
	})
	if not ok:
		return {"ok": false, "error": ev.error}

	var failure_counts: Dictionary = {}
	var overtime_count := 0

	for stg_idx in range(8):
		var sim = ev.sim
		var splits: Array = []
		var elapsed_ms := 0
		if retire_player_ss1 and stg_idx == 0:
			sim.retire_player("Abandono de prueba")
			ev.close_current_stage({
				"measured_ms": 0,
				"elapsed_ms": 0,
				"penalty_ms": 0,
				"retired": true,
				"definitive": false,
				"reason": "Abandono de prueba",
			})
		else:
			for s in sim.reference.size():
				elapsed_ms += int(round(float(sim.reference[s]) * player_factor * 1000.0))
				splits.append({"time_ms": elapsed_ms})
			sim.update({"splits": splits, "current_s": float(elapsed_ms) / 1000.0, "finished": true, "running": true})
			ev.close_current_stage({
				"measured_ms": elapsed_ms,
				"elapsed_ms": elapsed_ms,
				"penalty_ms": 0,
				"retired": false,
				"definitive": false,
			})

		for row: Dictionary in sim.rows:
			var rid := str(row.get("id", ""))
			for e: Dictionary in row.get("events", []):
				var et := str(e.get("type", ""))
				if et in ["damage", "mechanical_dnf", "roadside_repair", "puncture"]:
					var comp := str(e.get("component", ""))
					if not failure_counts.has(rid):
						failure_counts[rid] = {}
					var cmap: Dictionary = failure_counts[rid]
					cmap[comp] = int(cmap.get(comp, 0)) + 1
			for p: Dictionary in row.get("penalties", []):
				if str(p.get("reason", "")).contains("asistencia"):
					overtime_count += 1

		if not ev.is_last_stage():
			ev.advance()

	var final_rows := ev.standings()
	return {
		"ok": true,
		"event": ev,
		"final_rows": final_rows,
		"definitive": ev.definitive_withdrawals.duplicate(),
		"failure_counts": failure_counts,
		"overtime_count": overtime_count,
	}


func _spearman(xs: Array[float], ys: Array[float]) -> float:
	var n := xs.size()
	if n < 2:
		return 0.0
	var rx := _ranks(xs)
	var ry := _ranks(ys)
	var sum_d2 := 0.0
	for i in n:
		var d := rx[i] - ry[i]
		sum_d2 += d * d
	return 1.0 - (6.0 * sum_d2) / float(n * (n * n - 1))


func _ranks(vals: Array[float]) -> Array[float]:
	var idx: Array[int] = []
	for i in vals.size():
		idx.append(i)
	idx.sort_custom(func(a: int, b: int) -> bool: return vals[a] < vals[b])
	var r: Array[float] = []
	r.resize(vals.size())
	for pos in idx.size():
		r[idx[pos]] = float(pos + 1)
	return r


func _run() -> void:
	# 1. Roster & car name check
	var ev := EventManager.new()
	check(ev.begin_event({
		"event_path": "cdi_rally",
		"save_path": "",
		"seed": 42,
		"vehicle_key": "rt-lancia-stratos",
		"setup_accepted": true,
	}), "CDI event begins cleanly: " + ev.error)
	check(ev.sim.simulator_mode == "endurance_rally_v2", "CDI uses endurance_rally_v2")
	check(ev.sim.entries.size() == 15, "CDI has exactly 15 Blacklist rivals")
	check(ev.sim.player_car_name == "Lancia Stratos HF", "Player car name resolved from registry")
	var unique_cars := {}
	for e: Dictionary in ev.sim.entries:
		unique_cars[str(e.vehicle_id)] = true
	check(unique_cars.size() == 15, "All 15 CDI cars are uniquely assigned")

	# 2. Zero rubber-banding check
	var slow := _simulate_full_cdi_rally(101, 1.80)
	var fast := _simulate_full_cdi_rally(101, 0.78)
	check(slow.ok and fast.ok, "Both speed runs succeeded")
	check(is_equal_approx(slow.event.sim.level, 1.0) and is_equal_approx(fast.event.sim.level, 1.0), "No rubber-banding: level stays 1.0 regardless of player pace")
	# Verify Razor's SS01 time is identical between slow and fast player (zero adaptive warp)
	var slow_razor_ss1 := int(slow.event.official.get("razor", {}).get("stages", {}).get("cdi_stage1", {}).get("official_ms", -1))
	var fast_razor_ss1 := int(fast.event.official.get("razor", {}).get("stages", {}).get("cdi_stage1", {}).get("official_ms", -1))
	check(slow_razor_ss1 == fast_razor_ss1, "Razor SS01 time independent of player pace")

	# 3. Severe player rejoin (+600s) vs strict AI retirement check
	var ret_run := _simulate_full_cdi_rally(101, 1.0, true)
	var p_ss1: Dictionary = ret_run.event.official.get("player", {}).get("stages", {}).get("cdi_stage1", {})
	var ref_ss1 := int(round((63.0 * 4.0) * 1000.0))
	check(str(p_ss1.get("status", "")) == "adjudicated" and int(p_ss1.get("official_ms", 0)) >= ref_ss1 + 590000, "Player rejoin applies severe +600s penalty in CDI")
	check(not ret_run.event.definitive_withdrawals.has("player"), "Player is allowed to rejoin CDI after retirement")

	# 4. Determinism check
	var det_a := _simulate_full_cdi_rally(777, 1.0)
	var det_b := _simulate_full_cdi_rally(777, 1.0)
	check(JSON.stringify(det_a.final_rows) == JSON.stringify(det_b.final_rows), "Full 8-stage CDI simulation is deterministic")

	# 5. 1,000-rally Monte Carlo calibration (cached in memory for speed, same EnduranceModel engine)
	var EnduranceModel := preload("res://scripts/rally/rally_endurance_model.gd")
	var base_sim = ev.sim
	var stage_docs: Array = []
	var stage_refs: Array = []
	for snum in range(1, 9):
		var sdoc: Dictionary = base_sim.read_json("res://data/competition/stages/cdi_stage%d.json" % snum)
		var rdoc: Dictionary = base_sim.read_json(str(sdoc.fallback_path))
		var refs: Array = []
		for si in (sdoc.sector_checkpoint_indices as Array).size():
			refs.append(float(rdoc.values_seconds["CPUSplit%d" % si][0]))
		stage_docs.append(sdoc)
		stage_refs.append(refs)

	var service_windows := {
		1: {"repair_minutes": 30, "repair_penalty_seconds_per_minute": 10},
		3: {"repair_minutes": 30, "repair_penalty_seconds_per_minute": 10},
		5: {"repair_minutes": 30, "repair_penalty_seconds_per_minute": 10},
	}

	var stats := {}
	var order_ids: Array[String] = []
	for e: Dictionary in base_sim.entries:
		var did := str(e.driver_id)
		order_ids.append(did)
		stats[did] = {
			"rank": int(e.blacklist_rank),
			"name": str(e.name),
			"car": str(e.car),
			"wins": 0,
			"podiums": 0,
			"finishes": 0,
			"pos_sum": 0.0,
			"time_sum_s": 0.0,
			"comps": {},
		}

	var total_finishers := 0
	var total_overtimes := 0
	var bal: Dictionary = base_sim.balance
	var veh_cat: Dictionary = base_sim.vehicles_catalog

	for run_idx in MONTE_CARLO_RUNS:
		var run_seed := 10000 + run_idx
		# Initialize 15 rivals
		var rrows: Array = []
		var totals := {}
		for e: Dictionary in base_sim.entries:
			var health := {}
			for comp: String in bal.components:
				health[comp] = 1.0
			var row := {
				"id": str(e.driver_id),
				"name": str(e.name),
				"specialty_id": str(e.get("specialty_id", "")),
				"ratings": e.ratings,
				"vehicle_id": str(e.vehicle_id),
				"support": float(e.support),
				"health": health,
				"retired": false,
				"status": "En carrera",
				"time_ms": 0,
				"penalty_ms": 0,
				"penalties": [],
				"service_overtime_penalty_ms": 0,
				"events": [],
				"fatigue": 0.0,
				"tactic": "BALANCED",
				"repair_kits": [true, true],
				"unrepaired_flats": 0,
			}
			row["tire_state"] = EnduranceModel.init_tire_pool(e)
			EnduranceModel.fit_tires_for_surface(row, "gravel_mud", false)
			rrows.append(row)
			totals[str(e.driver_id)] = 0

		for stg_idx in range(8):
			var sdoc: Dictionary = stage_docs[stg_idx]
			var srefs: Array = stage_refs[stg_idx]
			var leg_num := stg_idx + 1
			for row: Dictionary in rrows:
				if bool(row.retired):
					continue
				row["time_ms"] = 0
				row["penalty_ms"] = int(row.get("service_overtime_penalty_ms", 0))
				row["service_overtime_penalty_ms"] = 0
				row["events"] = []
				var prep_rng := RandomNumberGenerator.new()
				prep_rng.seed = ("%d/%d/%s/preparation/-1" % [run_seed, leg_num, row.id]).hash()
				var lowest := 1.0
				for comp: String in bal.components:
					lowest = minf(lowest, float(row.health[comp]))
				if lowest < 0.12 or prep_rng.randf() < float(bal.dns_probability) * (2.0 - float(row.support)):
					row["retired"] = true
					continue
				var sd_rng := RandomNumberGenerator.new()
				sd_rng.seed = ("%d/%d/%s/start_discipline/-1" % [run_seed, leg_num, row.id]).hash()
				if sd_rng.randf() < float(bal.get("false_start_probability", 0.008)):
					row["penalty_ms"] = int(row["penalty_ms"]) + 10000

			for sec_idx in srefs.size():
				var leader_ms := -1
				for r: Dictionary in rrows:
					if bool(r.retired):
						continue
					var t := int(totals[str(r.id)]) + int(r.time_ms) + int(r.penalty_ms)
					if leader_ms < 0 or t < leader_ms:
						leader_ms = t
				if leader_ms < 0:
					leader_ms = 0
				for row: Dictionary in rrows:
					if bool(row.retired):
						continue
					var sec_rng := RandomNumberGenerator.new()
					sec_rng.seed = ("%d/%d/%s/sector/%d" % [run_seed, leg_num, row.id, sec_idx]).hash()
					var form_rng := RandomNumberGenerator.new()
					form_rng.seed = ("%d/%d/%s/form/-1" % [run_seed, leg_num, row.id]).hash()
					var own_t := int(totals[str(row.id)]) + int(row.time_ms) + int(row.penalty_ms)
					var cb := func(r: Dictionary, kind: String, comp: String, loss: int, sev: float, dkm: float) -> void:
						(r.events as Array).append({"type": kind, "component": comp, "loss_ms": loss, "severity": sev, "km": dkm})
					var sec_s := EnduranceModel.simulate_sector(
						row, veh_cat[row.vehicle_id], sdoc, bal, sec_idx, srefs.size(),
						float(srefs[sec_idx]), 1.0, leg_num, leader_ms, own_t, 0.0, sec_rng, form_rng, cb
					)
					row["time_ms"] = int(row["time_ms"]) + maxi(1, int(round(sec_s * 1000.0)))

			for row: Dictionary in rrows:
				var rid := str(row.id)
				var cmap: Dictionary = stats[rid]["comps"]
				for e: Dictionary in row.events:
					if str(e.type) in ["damage", "mechanical_dnf", "roadside_repair", "puncture"]:
						var c := str(e.component)
						cmap[c] = int(cmap.get(c, 0)) + 1
				if not bool(row.retired):
					totals[rid] = int(totals[rid]) + int(row.time_ms) + int(row.penalty_ms)

			if service_windows.has(stg_idx):
				var next_surf := str((stage_docs[stg_idx + 1] as Dictionary).get("surface", "gravel_mud"))
				for row: Dictionary in rrows:
					if bool(row.retired):
						continue
					var before_ot := int(row.get("service_overtime_penalty_ms", 0))
					EnduranceModel.apply_service(row, bal, service_windows[stg_idx], next_surf)
					if int(row.get("service_overtime_penalty_ms", 0)) > before_ot:
						total_overtimes += 1

		var ai_rows: Array = []
		for row: Dictionary in rrows:
			if not bool(row.retired):
				ai_rows.append({"id": str(row.id), "grand_total_ms": int(totals[str(row.id)])})
		ai_rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a.grand_total_ms) < int(b.grand_total_ms))
		total_finishers += ai_rows.size()
		for i in ai_rows.size():
			var pid := str(ai_rows[i].id)
			var st: Dictionary = stats[pid]
			st["finishes"] = int(st["finishes"]) + 1
			st["pos_sum"] = float(st["pos_sum"]) + float(i + 1)
			st["time_sum_s"] = float(st["time_sum_s"]) + float(int(ai_rows[i].grand_total_ms)) / 1000.0
			if i == 0:
				st["wins"] = int(st["wins"]) + 1
			if i < 3:
				st["podiums"] = int(st["podiums"]) + 1

	var avg_finishers := float(total_finishers) / float(MONTE_CARLO_RUNS)
	print("=== CDI BLACKLIST MONTE CARLO (%d RALLIES x 8 STAGES) ===" % MONTE_CARLO_RUNS)
	print("Avg AI finishers: %.2f / 15 | Service overtimes: %d" % [avg_finishers, total_overtimes])
	var bl_ranks: Array[float] = []
	var mean_times: Array[float] = []
	var mean_positions: Array[float] = []
	for did in order_ids:
		var st: Dictionary = stats[did]
		var fin := maxi(1, int(st["finishes"]))
		var m_pos := float(st["pos_sum"]) / float(fin)
		var m_time := float(st["time_sum_s"]) / float(fin)
		bl_ranks.append(float(st["rank"]))
		mean_times.append(m_time)
		mean_positions.append(m_pos)
		var top_comp := "-"
		var top_cnt := 0
		for c in st["comps"]:
			if int(st["comps"][c]) > top_cnt:
				top_cnt = int(st["comps"][c])
				top_comp = str(c)
		print("#%2d %-10s | %-30s | Win:%5.1f%% | Pod:%5.1f%% | Fin:%5.1f%% | AvgPos:%4.2f | AvgTime:%2d:%04.1f | TopFail:%s(%d)" % [
			int(st["rank"]),
			str(st["name"]),
			str(st["car"]).substr(0, 30),
			100.0 * float(st["wins"]) / float(MONTE_CARLO_RUNS),
			100.0 * float(st["podiums"]) / float(MONTE_CARLO_RUNS),
			100.0 * float(st["finishes"]) / float(MONTE_CARLO_RUNS),
			m_pos,
			int(m_time / 60.0),
			fmod(m_time, 60.0),
			top_comp,
			top_cnt,
		])

	var rho_time := _spearman(bl_ranks, mean_times)
	var rho_pos := _spearman(bl_ranks, mean_positions)
	print("Spearman rho (Blacklist vs Mean Time): %.4f | (vs Mean Pos): %.4f" % [rho_time, rho_pos])
	check(rho_time >= 0.85, "Spearman correlation vs Blacklist order >= 0.85 (got %.3f)" % rho_time)
	check(avg_finishers >= 8.0 and avg_finishers <= 13.0, "Realistic attrition: avg finishers in [8.0, 13.0] (got %.2f)" % avg_finishers)
	check(int(stats["razor"]["wins"]) >= int(stats["bull"]["wins"]) * 0.8, "Razor is top contender for wins")
	check(float(stats["sonny"]["finishes"]) > float(stats["kaze"]["finishes"]), "Reliable Sonny/Amazon finishes more often than chaotic Kaze/Vodka")

	print("CDI_BLACKLIST_CALIBRATION ", "PASS" if failures.is_empty() else failures)
	quit(0 if failures.is_empty() else 1)
