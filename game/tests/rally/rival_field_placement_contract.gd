extends SceneTree

const EventManager := preload("res://scripts/rally/rally_event_manager.gd")


func _initialize() -> void:
	call_deferred("_verify")


func _require(ok: bool, message: String) -> bool:
	if not ok:
		push_error("RIVAL_FIELD_PLACEMENT_FAIL: " + message)
		quit(1)
	return ok


func _build_standings_with_player_at(pos_1_based: int) -> Array:
	var cdi_doc: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/competition/cdi_blacklist_entries.json"))
	var rival_ids: Array[String] = []
	for e in cdi_doc.get("entries", []):
		rival_ids.append(str((e as Dictionary).get("driver_id", "")))
	var ordered: Array = []
	var idx := 0
	for p in range(1, rival_ids.size() + 2):
		if p == pos_1_based:
			ordered.append("player")
		else:
			ordered.append(rival_ids[idx])
			idx += 1
	return ordered


func _load_session(stage_id: String, player_pos: int) -> RallyRussiaStageSession:
	var session := (load("res://scenes/rally/cdi_stage1.tscn") as PackedScene).instantiate() as RallyRussiaStageSession
	var event := EventManager.new()
	var ok := event.begin_event({
		"event_path": "res://data/competition/events/cdi_rally.json",
		"save_path": "",
		"seed": 42,
		"setup_accepted": true,
		"start_stage_id": stage_id,
		"championship_standings": _build_standings_with_player_at(player_pos),
	})
	if not _require(ok, "Could not start CDI event for %s: %s" % [stage_id, event.error]):
		return null
	session.begin_event_session(event, stage_id)
	root.add_child(session)
	for _i in range(1800):
		await physics_frame
		if session.session_ready:
			break
	if not _require(session.session_ready, "Session did not finish loading: " + stage_id):
		return null
	session.set_physics_process(false)
	await physics_frame
	return session


func _verify_synthetic_field(session: RallyRussiaStageSession, label: String) -> bool:
	var finish_m: float = float(session.course.route_distances[-1])
	var override_plan := {
		"incidents": [
			{"id": "razor", "name": "Razor", "vehicle_id": "rt-lancia-stratos", "position": 1, "kind": "smoke_dnf", "station_m": finish_m * 0.25, "severity": 1.0, "smoke_100pct": true},
			{"id": "bull", "name": "Bull", "vehicle_id": "fiat131", "position": 2, "kind": "rollover", "station_m": finish_m * 0.50, "severity": 0.95, "smoke_100pct": true},
			{"id": "ronnie", "name": "Ronnie", "vehicle_id": "porsche911", "position": 3, "kind": "puncture_repair", "station_m": finish_m * 0.72, "severity": 0.5, "smoke_100pct": false},
		],
		"finishers": [
			{"id": "jv", "name": "JV", "vehicle_id": "escort", "position": 4, "kind": "finish_parked"},
			{"id": "webster", "name": "Webster", "vehicle_id": "rt-alpine-a110", "position": 5, "kind": "finish_parked"},
			{"id": "ming", "name": "Ming", "vehicle_id": "fulvia", "position": 6, "kind": "finish_parked"},
		],
	}
	var occupied: Array[Vector3] = []
	var res: Dictionary = session.rival_field.build(
		session.course,
		session.track_collision.collision_layer,
		session.resolved_stage,
		occupied,
		session.event_manager,
		session.competition,
		override_plan
	)
	if not _require(int(res["incidents"]) == 3, "%s: expected 3 placed incidents, got %d" % [label, int(res["incidents"])]):
		return false
	if not _require(int(res["finishers"]) == 3, "%s: expected 3 placed finish cars, got %d" % [label, int(res["finishers"])]):
		return false

	for i in session.rival_field.incident_bodies.size():
		var b: StaticBody3D = session.rival_field.incident_bodies[i]
		var rec: Dictionary = session.rival_field.incident_records[i]
		if not _require(b is StaticBody3D and b.collision_layer == session.track_collision.collision_layer,
				"%s incident[%d]: must be solid StaticBody3D" % [label, i]):
			return false
		if not _require(b.get_node_or_null("BodyCollision") != null and b.get_node_or_null("VehicleAudio") == null,
				"%s incident[%d]: must have BodyCollision and no VehicleAudio" % [label, i]):
			return false
		if not _require(float(rec["road_distance_m"]) >= 3.0,
				"%s incident[%d]: must stay off driving lane (road_dist=%.2f)" % [label, i, float(rec["road_distance_m"])]):
			return false
		var kind := str(rec["kind"])
		if kind == "smoke_dnf":
			if not _require(b.get_node_or_null("DamageSmoke100") is GPUParticles3D,
					"%s smoke_dnf: must have DamageSmoke100 GPUParticles3D" % label):
				return false
		elif kind == "rollover":
			if not _require(absf(float(b.get_meta("roll_angle_deg", 0.0))) >= 90.0,
					"%s rollover: must have rollover angle >= 90 deg" % label):
				return false
		elif kind == "puncture_repair":
			if not _require(b.has_meta("detached_wheel") and b.get_node_or_null("RoadsideJack") != null and b.get_node_or_null("TireRepairCrew") != null,
					"%s puncture_repair: must have detached wheel, jack and crew sprite" % label):
				return false

	for i in session.rival_field.finish_bodies.size():
		var fb: StaticBody3D = session.rival_field.finish_bodies[i]
		var frec: Dictionary = session.rival_field.finish_records[i]
		if not _require(fb is StaticBody3D and fb.get_node_or_null("BodyCollision") != null and fb.get_node_or_null("VehicleAudio") == null,
				"%s finisher[%d]: must be solid StaticBody3D without VehicleAudio" % [label, i]):
			return false
		if not _require(float(frec["road_distance_m"]) >= 3.0,
				"%s finisher[%d]: must stay off driving lane (road_dist=%.2f)" % [label, i, float(frec["road_distance_m"])]):
			return false
	return true


func _verify() -> void:
	# 1. SS01 with player P1/16 -> 0 incidents, 0 finishers
	var s1_p1 := await _load_session("cdi_stage1", 1)
	if s1_p1 == null:
		return
	if not _require(bool(s1_p1.competition.has_precomputed_endurance), "SS01 must precompute endurance outcomes"):
		return
	if not _require(s1_p1.rival_field.incident_bodies.is_empty() and s1_p1.rival_field.finish_bodies.is_empty(),
			"P1/16 must spawn 0 incidents and 0 finish cars"):
		return
	# Also verify all 3 incident types + 3 finishers on SS01 forward terrain
	if not _verify_synthetic_field(s1_p1, "SS01_FWD"):
		return
	root.remove_child(s1_p1)
	s1_p1.queue_free()
	await physics_frame

	# 2. SS05 (reverse of cdi_stage4) with player P8/16 -> real precomputed finishers + synthetic incidents/finishers
	var s5_p8 := await _load_session("cdi_stage5", 8)
	if s5_p8 == null:
		return
	if not _require(s5_p8.rival_field.finish_bodies.size() == 3,
			"SS05 P8/16 must place 3 arrived finish cars, got %d" % s5_p8.rival_field.finish_bodies.size()):
		return
	if not _verify_synthetic_field(s5_p8, "SS05_REV"):
		return
	root.remove_child(s5_p8)
	s5_p8.queue_free()
	await physics_frame

	print("RIVAL_FIELD_PLACEMENT_CONTRACT_PASS")
	quit(0)
