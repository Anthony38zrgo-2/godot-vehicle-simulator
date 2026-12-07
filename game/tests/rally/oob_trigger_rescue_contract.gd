extends SceneTree

const EventManager := preload("res://scripts/rally/rally_event_manager.gd")
const STEP_S := 0.05
const SPEED_M_S := 20.0

var failures: Array[String] = []


func _initialize() -> void:
	call_deferred("_run")


func _check(ok: bool, msg: String) -> bool:
	if not ok:
		failures.append(msg)
		push_error("OOB_CONTRACT_FAIL: " + msg)
	return ok


func _wait_ready(session: RallyRussiaStageSession) -> bool:
	for _i in range(1800):
		await physics_frame
		if session.session_ready and not session.stage_transition_running:
			return true
	return false


func _wait_rescue_finish(session: RallyRussiaStageSession) -> Dictionary:
	var saw_in_progress := false
	var max_alpha := 0.0
	for _i in range(600):
		if session.rescue_in_progress:
			saw_in_progress = true
		var overlay := session.get("_rescue_fade_overlay") as CanvasLayer
		if overlay != null:
			max_alpha = maxf(max_alpha, float(overlay.get("alpha")))
		if saw_in_progress and not session.rescue_in_progress:
			break
		await process_frame
	var end_overlay := session.get("_rescue_fade_overlay") as CanvasLayer
	return {
		"saw_in_progress": saw_in_progress,
		"finished": not session.rescue_in_progress,
		"max_alpha": max_alpha,
		"end_alpha": float(end_overlay.get("alpha")) if end_overlay != null else -1.0,
	}


func _advance_course(session: RallyRussiaStageSession, point: Vector3) -> void:
	session.course.advance(point, STEP_S, session.course.generation, SPEED_M_S)
	session.competition.update(session.course.readout())


func _drive_route_range(session: RallyRussiaStageSession, from_idx: int, to_idx: int) -> void:
	var pts := session.course.points
	var start_i := clampi(from_idx, 0, pts.size() - 1)
	var end_i := clampi(to_idx, start_i, pts.size() - 1)
	for i in range(start_i + 1, end_i + 1):
		var a := pts[i - 1]
		var b := pts[i]
		var steps := maxi(1, ceili(a.distance_to(b)))
		for j in range(1, steps + 1):
			_advance_course(session, a.lerp(b, float(j) / steps))


func _run() -> void:
	await _verify_ss01()
	await _verify_ss03_guardrails_vs_oob()
	await _verify_ss05_reverse_sector_rescue()
	var music := root.get_node_or_null("RallyMusic")
	if music != null and music.has_method("on_start_rally"):
		music.call("on_start_rally")
	print("OOB_TRIGGER_RESCUE_CONTRACT ", "PASS" if failures.is_empty() else str(failures))
	quit(0 if failures.is_empty() else 1)


func _verify_ss01() -> void:
	var session := (load("res://scenes/rally/cdi_stage1.tscn") as PackedScene).instantiate() as RallyRussiaStageSession
	session.practice_mode = true
	session.weather_enabled = false
	session.competition.save_path = ""
	root.add_child(session)
	if not _check(await _wait_ready(session), "SS01 did not finish loading"):
		session.queue_free()
		return
	session.set_physics_process(false)
	await physics_frame
	await physics_frame

	var track := session.get_node("TrackCollision") as RallyTrackCollisionBuilder
	var oob := track.get_node_or_null("TrackCollision_Collision_Barrier_Rajuntay")
	_check(oob is Area3D, "SS01 Collision_Barrier_Rajuntay must be an Area3D trigger, not StaticBody3D")
	if oob is Area3D:
		var area := oob as Area3D
		_check((area.collision_layer & 1) == 0, "OOB trigger must not occupy solid layer 1")
		_check((area.collision_layer & RallyTrackCollisionBuilder.OOB_TRIGGER_QUERY_LAYER) != 0, "OOB trigger must occupy dedicated query layer")
		_check((area.collision_mask & 2) != 0, "OOB trigger must monitor vehicle layer 2")
		_check(bool(area.get_meta("is_oob_trigger", false)), "OOB trigger must have is_oob_trigger metadata")
		var shape_node := area.get_node_or_null("TrackCollisionShape") as CollisionShape3D
		_check(shape_node != null and shape_node.shape is ConcavePolygonShape3D, "OOB trigger must keep ConcavePolygonShape3D")
		if shape_node != null and shape_node.shape is ConcavePolygonShape3D:
			var faces := (shape_node.shape as ConcavePolygonShape3D).get_faces()
			var p := shape_node.to_global((faces[0] + faces[1] + faces[2]) / 3.0)
			var normal := (faces[1] - faces[0]).cross(faces[2] - faces[0]).normalized()
			var space := track.get_world_3d().direct_space_state
			var solid_ray := PhysicsRayQueryParameters3D.create(p + normal * 2.0, p - normal * 2.0, 1)
			solid_ray.hit_back_faces = true
			var solid_hit := space.intersect_ray(solid_ray)
			_check(solid_hit.is_empty() or solid_hit.get("collider") != area, "Solid layer 1 ray must pass through OOB trigger without collision")
			_check(track.intersects_oob_segment(p + normal * 2.0, p - normal * 2.0), "Swept OOB segment query must detect crossing OOB trigger")

	# 1) Sector 0 OOB rescue: nearest point near points[40], with fade + +30s
	session.course.external_start = true
	session.course.clock_started = true
	session.course.running = true
	session.course.elapsed_s = 10.0
	_drive_route_range(session, 0, 40)
	var p40: Vector3 = session.course.points[40]
	var progress_at_40 := session.course.route_progress_m
	session.vehicle.global_position = p40 + Vector3(14.0, 0.0, 0.0)
	session.vehicle.simulation.thermal_model.fuel_remaining_litres = 14.25
	session.vehicle.simulation.thermal_model.tire_states[0].wear_fraction = 0.22
	var elapsed_before := session.course.elapsed_s
	session._on_oob_trigger_entered(session.vehicle, oob as Area3D)
	var fade_stats := await _wait_rescue_finish(session)
	_check(fade_stats.saw_in_progress and fade_stats.finished, "Sector 0 OOB rescue must complete state machine")
	_check(fade_stats.max_alpha >= 0.99 and fade_stats.end_alpha <= 0.01, "Rescue must fade out to black and fade back in")
	_check(session.competition.player_penalty_ms == 30000, "Sector 0 OOB rescue must add +30000 ms penalty")
	_check(is_equal_approx(session.course.elapsed_s, elapsed_before), "Rescue must preserve course.elapsed_s")
	_check(absf(session.vehicle.simulation.thermal_model.fuel_remaining_litres - 14.25) < 0.05, "Rescue must preserve fuel")
	_check(absf(float(session.vehicle.simulation.thermal_model.tire_states[0].wear_fraction) - 0.22) < 0.01, "Rescue must preserve tire wear")
	_check(session.vehicle.global_position.distance_to(p40) < 20.0, "Sector 0 rescue must return near off-road point p40, dist=%.2f" % session.vehicle.global_position.distance_to(p40))
	_check(session.vehicle.global_position.distance_to(session.start_position) > 50.0, "Nearest-point rescue must not send car all the way back to start")
	_check(session.course.route_progress_m <= progress_at_40 + 0.5 and session.course.next_timing_gate == 0, "Rescue must not advance progress beyond legitimate reach")

	# 2) Anti-shortcut guard: placing car near points[120] while progress is still ~p40 must NOT teleport forward
	session.rescue_fade_enabled = false
	session._rescue_cooldown_s = 0.0
	var p120: Vector3 = session.course.points[120]
	session.vehicle.global_position = p120 + Vector3(8.0, 0.0, 0.0)
	session.on_vehicle_reset_requested()
	_check(session.course.route_progress_m <= progress_at_40 + 0.5, "Anti-shortcut guard must cap rescue at legitimate route_progress_m")
	_check(session.vehicle.global_position.distance_to(p120) > 100.0, "Anti-shortcut guard must prevent jumping ahead to p120")

	# 3) Anti-gate-skip guard: approach split_01, slide PAST split_01 off-road without crossing -> rescue must stay >=12m BEFORE split_01
	var gate0: Dictionary = session.course.timing_gates[0]
	var gate0_idx := int(gate0.route_index)
	_drive_route_range(session, session.course.route_segment, gate0_idx - 1)
	_advance_course(session, (gate0.origin as Vector3) - (gate0.forward as Vector3) * 1.0)
	_check(session.course.next_timing_gate == 0, "Still in Sector 0 right before split_01")
	session.vehicle.global_position = (gate0.origin as Vector3) + (gate0.forward as Vector3) * 20.0 + (gate0.right as Vector3) * 18.0
	session._rescue_cooldown_s = 0.0
	session.on_vehicle_reset_requested()
	_check(session.course.next_timing_gate == 0, "Rescue past uncrossed split_01 must keep Sector 0 pending")
	_check(session.course.route_progress_m <= float(gate0.route_distance_m) - RallyStageProgress.RESCUE_GATE_BACKOFF_M + 0.5,
			"Rescue must stay at least 12m before uncrossed split_01 (progress=%.1f, gate=%.1f)" % [session.course.route_progress_m, float(gate0.route_distance_m)])
	# Now drive forward from the rescued position and cross split_01 cleanly!
	_drive_route_range(session, session.course.route_segment, gate0_idx + 1)
	_advance_course(session, (gate0.origin as Vector3) + (gate0.forward as Vector3) * 2.0)
	_check(session.course.next_timing_gate == 1 and session.competition.sector == 1, "After anti-skip rescue, driving forward must cleanly cross split_01")

	# 4) Sector 1 nearest-point rescue + full sequential completion to finish
	var s1_idx := mini(gate0_idx + 50, session.course.points.size() - 2)
	_drive_route_range(session, gate0_idx + 1, s1_idx)
	var p_s1: Vector3 = session.course.points[s1_idx]
	session.vehicle.global_position = p_s1 + Vector3(12.0, 0.0, 0.0)
	session._rescue_cooldown_s = 0.0
	session.rescue_fade_enabled = true
	session._on_oob_trigger_entered(session.vehicle, oob as Area3D)
	var fade_s1 := await _wait_rescue_finish(session)
	_check(fade_s1.saw_in_progress and fade_s1.finished, "Sector 1 OOB rescue must complete")
	_check(session.vehicle.global_position.distance_to(p_s1) < 20.0, "Sector 1 rescue must return near off-road point p_s1, dist=%.2f" % session.vehicle.global_position.distance_to(p_s1))
	_check(session.course.next_timing_gate == 1, "Sector 1 rescue must keep Sector 1 pending")
	_drive_route_range(session, session.course.route_segment, session.course.points.size() - 1)
	var finish_gate: Dictionary = session.course.timing_gates[-1]
	_advance_course(session, (finish_gate.origin as Vector3) + (finish_gate.forward as Vector3) * 2.0)
	_check(session.course.finished and session.competition.complete and session.course.splits.size() == 4, "After Sector 1 nearest-point rescue, driving remaining sectors must register all 4 splits and finish")

	# 5) Post-finish OOB trigger must be ignored
	session._rescue_cooldown_s = 0.0
	var pen_before_post: int = int(session.competition.player_penalty_ms)
	session._on_oob_trigger_entered(session.vehicle, oob as Area3D)
	await process_frame
	_check(not session.rescue_in_progress and session.competition.player_penalty_ms == pen_before_post, "Post-finish OOB trigger must not rescue or penalize")

	session.queue_free()
	await process_frame


func _verify_ss03_guardrails_vs_oob() -> void:
	var session := (load("res://scenes/rally/cdi_stage3.tscn") as PackedScene).instantiate() as RallyRussiaStageSession
	session.practice_mode = true
	session.weather_enabled = false
	session.competition.save_path = ""
	root.add_child(session)
	if not _check(await _wait_ready(session), "SS03 did not finish loading"):
		session.queue_free()
		return
	session.set_physics_process(false)
	await physics_frame
	var track := session.get_node("TrackCollision") as RallyTrackCollisionBuilder
	var rail := track.get_node_or_null("TrackCollision_Collision_Barrier_Guardrail")
	var oob := track.get_node_or_null("TrackCollision_Collision_Barrier_Rajuntay")
	_check(rail is StaticBody3D and (rail as StaticBody3D).collision_layer == 1 and rail.get_meta("collision_role", "") == "barrier", "SS03 visible guardrail must remain solid StaticBody3D barrier")
	_check(oob is Area3D and bool(oob.get_meta("is_oob_trigger", false)), "SS03 invisible Rajuntay boundary must be Area3D OOB trigger")

	# Verify fall-below-stage triggers rescue instead of retirement (DNF)
	session.course.external_start = true
	session.course.clock_started = true
	session.course.running = true
	session.rescue_fade_enabled = false
	session.vehicle.global_position.y = minf(0.0, track.minimum_collision_height_m) - 65.0
	session._last_vehicle_position_for_oob = session.vehicle.global_position
	session._physics_process(0.016)
	_check(not session.competition.player_retired and not session.competition.complete, "Fall below stage must rescue instead of retiring player")
	_check(session.competition.player_penalty_ms == 30000, "Fall below stage rescue must apply +30000 ms penalty")

	session.queue_free()
	await process_frame


func _verify_ss05_reverse_sector_rescue() -> void:
	var event := EventManager.new()
	if not _check(event.begin_event({
		"event_path": "cdi", "start_stage_id": "cdi_stage5", "save_path": "", "seed": 19, "setup_accepted": true,
	}), "Could not start CDI event at SS05"):
		return
	var session := (load("res://scenes/rally/cdi_stage4.tscn") as PackedScene).instantiate() as RallyRussiaStageSession
	session.weather_enabled = false
	session.begin_event_session(event, "cdi_stage5")
	root.add_child(session)
	if not _check(await _wait_ready(session), "SS05 did not finish loading"):
		session.queue_free()
		return
	session.set_physics_process(false)
	await physics_frame
	session.course.external_start = true
	session.course.clock_started = true
	session.course.running = true
	session.rescue_fade_enabled = false
	var rev_gate0: Dictionary = session.course.timing_gates[0]
	var rev_gate0_idx := int(rev_gate0.route_index)
	_drive_route_range(session, 0, rev_gate0_idx + 1)
	_advance_course(session, (rev_gate0.origin as Vector3) + (rev_gate0.forward as Vector3) * 2.0)
	_check(session.course.next_timing_gate == 1, "SS05 reverse must advance to Sector 1 after crossing reversed split_01")
	var target_idx := mini(rev_gate0_idx + 40, session.course.points.size() - 2)
	_drive_route_range(session, rev_gate0_idx + 1, target_idx)
	var target_pt: Vector3 = session.course.points[target_idx]
	var expected_fwd := (session.course.points[target_idx + 1] - session.course.points[target_idx]).normalized()
	session.vehicle.global_position = target_pt + Vector3(10.0, 0.0, 0.0)
	session.on_vehicle_reset_requested()
	var dist := session.vehicle.global_position.distance_to(target_pt)
	var car_fwd := -session.vehicle.global_transform.basis.z
	_check(dist < 20.0, "SS05 reverse Sector 1 rescue must return near off-road point, dist=%.2f" % dist)
	_check(car_fwd.normalized().dot(expected_fwd) > 0.75, "SS05 reverse rescued car must face reversed forward direction")
	_check(session.competition.player_penalty_ms == 30000, "SS05 manual rescue must apply +30000 ms penalty")
	session.queue_free()
	await process_frame
