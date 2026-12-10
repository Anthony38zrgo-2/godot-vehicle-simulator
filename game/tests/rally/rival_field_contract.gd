extends SceneTree

const CompetitionScript := preload("res://scripts/rally/rally_competition.gd")
const RivalField := preload("res://scripts/rally/rally_stage_rival_field.gd")


func _initialize() -> void:
	call_deferred("_verify")


func _require(ok: bool, message: String) -> bool:
	if not ok:
		push_error("RIVAL_FIELD_CONTRACT_FAIL: " + message)
		quit(1)
	return ok


func _make_order(player_pos: int, total: int = 10, interval_s: int = 60) -> Dictionary:
	var entries: Array = []
	var ridx := 1
	for p in range(1, total + 1):
		if p == player_pos:
			entries.append({"position": p, "id": "player", "name": "Jugador"})
		else:
			var rid := "r%02d" % ridx
			ridx += 1
			entries.append({"position": p, "id": rid, "name": "Rival " + rid})
	return {"player_position": player_pos, "interval_seconds": interval_s, "entries": entries}


func _make_rows(entries: Array) -> Array:
	var out: Array = []
	for e_var in entries:
		var e := e_var as Dictionary
		var pid := str(e["id"])
		if pid == "player":
			continue
		out.append({
			"id": pid,
			"name": str(e["name"]),
			"vehicle_id": "rt-lancia-stratos",
			"start_status": "started",
			"retired": false,
			"events": [],
		})
	return out


func _find_row(rows: Array, rid: String) -> Dictionary:
	for r_var in rows:
		var r := r_var as Dictionary
		if str(r["id"]) == rid:
			return r
	return {}


func _verify() -> void:
	var ref_s := [30.0, 30.0, 30.0, 30.0, 30.0, 30.0, 30.0, 30.0, 30.0, 30.0]
	var sec_km := [0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5]
	var stage_len_m := 5000.0

	# 1. Pre-computation in endurance_rally_v2 matches sector-by-sector replay and persists across reset_attempt()
	var comp := CompetitionScript.new()
	comp.save_path = ""
	var ok_cfg := comp.configure("res://data/competition/stages/cdi_stage1.json", 1974)
	if not _require(ok_cfg, "Could not configure CDI competition: " + comp.error):
		return
	comp.precompute_endurance_stage()
	if not _require(comp.has_precomputed_endurance, "precompute_endurance_stage must set has_precomputed_endurance"):
		return
	if not _require(comp.precomputed_sector_rows.size() == comp.reference.size(),
			"Expected one precomputed snapshot per sector"):
		return
	var expected_final: Array = comp.precomputed_final_rows.duplicate(true)
	for _s in comp.reference.size():
		comp.advance_sector()
	if not _require(comp.rows.size() == expected_final.size(), "Replayed rows size mismatch"):
		return
	for i in comp.rows.size():
		var a := comp.rows[i] as Dictionary
		var b := expected_final[i] as Dictionary
		if not _require(int(a["time_ms"]) == int(b["time_ms"]) and bool(a["retired"]) == bool(b["retired"]),
				"Replayed row %s must match precomputed_final_rows" % str(a["id"])):
			return
	comp.reset_attempt()
	if not _require(comp.has_precomputed_endurance and comp.sector == 0,
			"reset_attempt must preserve precomputed snapshots and reset sector to 0"):
		return

	# 2. Player P1 -> 0 incidents, 0 finishers
	var o1 := _make_order(1, 10)
	var r1 := _make_rows(o1["entries"])
	var p1 := RivalField.resolve_stage_placements(o1, r1, ref_s, sec_km, stage_len_m, 3)
	if not _require((p1["incidents"] as Array).is_empty() and (p1["finishers"] as Array).is_empty(),
			"Player P1 must have 0 incidents and 0 finish cars"):
		return

	# 3. Player P6: P4 (r04) has mechanical_dnf -> smoke_dnf on stage; finish backfills to 3 with r05, r03, r02
	var o6 := _make_order(6, 10)
	var r6 := _make_rows(o6["entries"])
	var row4 := _find_row(r6, "r04")
	row4["retired"] = true
	row4["events"] = [{"type": "mechanical_dnf", "component": "engine", "distance_km": 2.4, "loss_ms": 0, "severity": 1.0}]
	# Also inject a retirement AFTER player (r07 at pos 8) -> must NEVER appear on stage
	var row7 := _find_row(r6, "r07")
	row7["retired"] = true
	row7["events"] = [{"type": "crash", "component": "driver", "distance_km": 1.2, "loss_ms": 0, "severity": 0.95}]

	var p6 := RivalField.resolve_stage_placements(o6, r6, ref_s, sec_km, stage_len_m, 3)
	var inc6: Array = p6["incidents"]
	var fin6: Array = p6["finishers"]
	if not _require(inc6.size() == 1 and str((inc6[0] as Dictionary)["id"]) == "r04" and str((inc6[0] as Dictionary)["kind"]) == "smoke_dnf",
			"Expected exactly 1 smoke_dnf incident for r04"):
		return
	if not _require(fin6.size() == 3, "Expected 3 finishers backfilled at finish, got %d" % fin6.size()):
		return
	var fin6_ids := [str((fin6[0] as Dictionary)["id"]), str((fin6[1] as Dictionary)["id"]), str((fin6[2] as Dictionary)["id"])]
	if not _require(fin6_ids == ["r05", "r03", "r02"],
			"Expected backfilled finishers [r05, r03, r02], got " + str(fin6_ids)):
		return

	# 4. Player P6: P5 (r05, delta=60s) has crash -> rollover; P4 (r04, delta=120s) has timely puncture (loss=115s);
	#    P1 (r01, delta=300s, outside top 3 recent) has puncture -> ignored;
	#    P3 (r03, delta=180s) has short puncture (loss=80s, already done before player arrives) -> NOT on stage!
	var r6b := _make_rows(o6["entries"])
	var b5 := _find_row(r6b, "r05")
	b5["retired"] = true
	b5["events"] = [{"type": "crash", "component": "driver", "distance_km": 3.1, "loss_ms": 0, "severity": 0.92}]

	var b4 := _find_row(r6b, "r04")
	# At 2.0 km, ref_player_s = 120s. arrive_s = 120s, delta = 120s, loss = 115s -> win = [-15, 130] -> overlaps 120s!
	b4["events"] = [{"type": "puncture", "component": "tyres", "distance_km": 2.0, "arrive_ms": 120000, "loss_ms": 115000, "severity": 0.5}]

	var b3 := _find_row(r6b, "r03")
	# At 2.0 km, ref_player_s = 120s. arrive_s = 120s, delta = 180s, loss = 80s -> win = [-75, 35] -> does NOT overlap 120s!
	b3["events"] = [{"type": "puncture", "component": "tyres", "distance_km": 2.0, "arrive_ms": 120000, "loss_ms": 80000, "severity": 0.5}]

	var b1 := _find_row(r6b, "r01")
	# P1 is 5 positions ahead (outside 3 recent starters) -> must NOT be placed on stage even with huge loss_ms.
	b1["events"] = [{"type": "puncture", "component": "tyres", "distance_km": 2.0, "arrive_ms": 120000, "loss_ms": 400000, "severity": 0.5}]

	var p6b := RivalField.resolve_stage_placements(o6, r6b, ref_s, sec_km, stage_len_m, 3)
	var inc6b: Array = p6b["incidents"]
	var fin6b: Array = p6b["finishers"]
	if not _require(inc6b.size() == 2, "Expected 2 incidents (r04 puncture_repair + r05 rollover), got %d" % inc6b.size()):
		return
	var kinds_by_id := {}
	for iv in inc6b:
		kinds_by_id[str((iv as Dictionary)["id"])] = str((iv as Dictionary)["kind"])
	if not _require(kinds_by_id.get("r05", "") == "rollover" and kinds_by_id.get("r04", "") == "puncture_repair",
			"Unexpected incident mapping: " + str(kinds_by_id)):
		return
	# Finishers should backfill to [r03, r02, r01] (neither r05 nor r04 duplicated!)
	var fin6b_ids := [str((fin6b[0] as Dictionary)["id"]), str((fin6b[1] as Dictionary)["id"]), str((fin6b[2] as Dictionary)["id"])]
	if not _require(fin6b_ids == ["r03", "r02", "r01"],
			"Expected finishers [r03, r02, r01] without duplicating on-stage cars, got " + str(fin6b_ids)):
		return

	print("RIVAL_FIELD_CONTRACT_PASS")
	quit(0)
