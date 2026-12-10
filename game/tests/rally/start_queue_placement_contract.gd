extends SceneTree

const EventManager := preload("res://scripts/rally/rally_event_manager.gd")
const StartQueue := preload("res://scripts/rally/rally_start_queue.gd")


func _initialize() -> void:
	call_deferred("_verify")


func _require(ok: bool, message: String) -> bool:
	if not ok:
		push_error("START_QUEUE_PLACEMENT_FAIL: " + message)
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


func _assert_queue_geometry(session: RallyRussiaStageSession, expected_count: int, label: String) -> bool:
	if not _require(is_instance_valid(session.start_queue), label + ": start_queue node must exist"):
		return false
	var bodies: Array[StaticBody3D] = session.start_queue.placed_bodies
	if not _require(bodies.size() == expected_count,
			"%s: expected %d waiting cars, got %d" % [label, expected_count, bodies.size()]):
		return false
	var forward := Basis(Vector3.UP, session.start_heading) * Vector3.FORWARD
	forward.y = 0.0
	forward = forward.normalized()
	var prev_dist := 0.0
	for i in bodies.size():
		var b := bodies[i]
		if not _require(b is StaticBody3D, "%s[%d]: must be StaticBody3D" % [label, i]):
			return false
		if not _require(b.collision_layer == session.track_collision.collision_layer,
				"%s[%d]: collision_layer must match stage road mask" % [label, i]):
			return false
		var col := b.get_node_or_null("BodyCollision") as CollisionShape3D
		if not _require(col != null and col.shape is BoxShape3D,
				"%s[%d]: must have solid BoxShape3D collision for reversing" % [label, i]):
			return false
		if not _require(b.get_node_or_null("Chassis") != null, "%s[%d]: missing Chassis visual" % [label, i]):
			return false
		if not _require(b.get_node_or_null("VehicleAudio") == null, "%s[%d]: must not instantiate VehicleAudio" % [label, i]):
			return false
		var delta := b.global_position - session.start_position
		var back_dist := delta.dot(-forward)
		if not _require(back_dist > 5.0, "%s[%d]: must be behind player start (back_dist=%.2f)" % [label, i, back_dist]):
			return false
		if i > 0:
			var sep := b.global_position.distance_to(bodies[i - 1].global_position)
			if not _require(sep >= 5.5, "%s[%d]: cars must not overlap (sep=%.2f)" % [label, i, sep]):
				return false
			if not _require(back_dist > prev_dist + 4.0, "%s[%d]: cars must form an ordered queue behind start" % [label, i]):
				return false
		prev_dist = back_dist
	return true


func _load_session_at_position(stage_id: String, player_pos: int) -> RallyRussiaStageSession:
	var session := (load("res://scenes/rally/cdi_stage1.tscn") as PackedScene).instantiate() as RallyRussiaStageSession
	var event := EventManager.new()
	var standings := _build_standings_with_player_at(player_pos)
	var ok := event.begin_event({
		"event_path": "res://data/competition/events/cdi_rally.json",
		"save_path": "",
		"seed": 42,
		"setup_accepted": true,
		"start_stage_id": stage_id,
		"championship_standings": standings,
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


func _verify() -> void:
	# Case A: SS01 (forward) with player P1/16 -> 3 solid waiting cars behind
	var s1 := await _load_session_at_position("cdi_stage1", 1)
	if s1 == null:
		return
	if not _assert_queue_geometry(s1, 3, "SS01_P1"):
		return
	var state1 := s1.get_session_state()
	if not _require(int(state1.get("start_queue_count", -1)) == 3, "get_session_state must report start_queue_count=3"):
		return
	root.remove_child(s1)
	s1.queue_free()
	await physics_frame

	# Case B: SS05 (reverse of cdi_stage4) with player P1/16 -> 3 solid waiting cars behind
	var s5 := await _load_session_at_position("cdi_stage5", 1)
	if s5 == null:
		return
	if not _assert_queue_geometry(s5, 3, "SS05_REV_P1"):
		return
	root.remove_child(s5)
	s5.queue_free()
	await physics_frame

	# Case C: SS01 with player P15/16 (penultimate) -> 1 waiting car behind
	var s15 := await _load_session_at_position("cdi_stage1", 15)
	if s15 == null:
		return
	if not _assert_queue_geometry(s15, 1, "SS01_P15"):
		return
	root.remove_child(s15)
	s15.queue_free()
	await physics_frame

	# Case D: SS01 with player P16/16 (LAST) -> 0 waiting cars behind
	var s16 := await _load_session_at_position("cdi_stage1", 16)
	if s16 == null:
		return
	if not _assert_queue_geometry(s16, 0, "SS01_P16_LAST"):
		return
	root.remove_child(s16)
	s16.queue_free()
	await physics_frame

	print("START_QUEUE_PLACEMENT_CONTRACT_PASS")
	quit(0)
