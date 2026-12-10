class_name RallyStageRivalField
extends Node3D
## Spawns pre-computed rival incidents along Caminos del Inca (CDI) Special Stages
## (100% damage smoking cars, rolled-over wrecks, and recent puncture wheel repairs)
## plus up to 3 arrived cars parked off the side of the road at the finish line.

const MAX_FINISH_CARS := 3
const PUNCTURE_RECENT_WINDOW_POSITIONS := 3
const PUNCTURE_TIME_MARGIN_S := 15.0
const VISIBLE_RADIUS_M := 400.0
const SMOKE_RADIUS_M := 260.0
const ROAD_CLEARANCE_M := 3.05
const CAR_HALF_LENGTH_M := 2.20
const CAR_HALF_WIDTH_M := 0.90
const MAX_ROAD_HEIGHT_DIFF_M := 1.25
const MAX_ROLLOVER_HEIGHT_DIFF_M := 2.40

const CarFactory := preload("res://scripts/rally/rally_static_car_factory.gd")

var _route: Array[Vector3] = []
var _distances := PackedFloat64Array()
var _road_mask: int = 1
var _occupied: Array[Vector3] = []
var _placed_positions: Array[Vector3] = []

var incident_bodies: Array[StaticBody3D] = []
var finish_bodies: Array[StaticBody3D] = []
var incident_records: Array[Dictionary] = []
var finish_records: Array[Dictionary] = []
var _all_entries: Array[Dictionary] = []


static func _is_zero_car(pid: String, meta: Dictionary = {}) -> bool:
	var low := pid.strip_edges().to_lower()
	if low in ["0", "car_0", "car_zero", "zero_car", "auto_0", "auto_cero"]:
		return true
	if bool(meta.get("zero_car", false)) or bool(meta.get("is_zero_car", false)):
		return true
	var role := str(meta.get("role", "")).strip_edges().to_lower()
	return role in ["zero_car", "auto_cero", "course_car"]


static func reference_time_at_km(distance_km: float, reference_s: Array, sector_lengths_km: Array) -> float:
	if reference_s.is_empty() or sector_lengths_km.is_empty():
		return maxf(0.0, distance_km) * 45.0
	var rem_km := maxf(0.0, distance_km)
	var acc_s := 0.0
	var count := mini(reference_s.size(), sector_lengths_km.size())
	for i in count:
		var seg_km := maxf(0.001, float(sector_lengths_km[i]))
		var seg_s := float(reference_s[i])
		if rem_km <= seg_km:
			return acc_s + seg_s * (rem_km / seg_km)
		acc_s += seg_s
		rem_km -= seg_km
	return acc_s


## Pure deterministic resolver: classifies rivals who started BEFORE the player
## into mid-stage incidents (rollover, smoke_dnf, timely puncture_repair) and up
## to 3 finish-line parked cars (backfilling from earlier finishers if one DNF'd).
static func resolve_stage_placements(
	start_order: Dictionary,
	precomputed_final_rows: Array,
	reference_s: Array,
	sector_lengths_km: Array,
	stage_length_m: float,
	max_finish_cars: int = MAX_FINISH_CARS
) -> Dictionary:
	var incidents: Array[Dictionary] = []
	var finishers: Array[Dictionary] = []
	var entries_var: Variant = start_order.get("entries", [])
	if not (entries_var is Array) or (entries_var as Array).is_empty():
		return {"incidents": incidents, "finishers": finishers}

	var entries := entries_var as Array
	var player_pos := int(start_order.get("player_position", 0))
	if player_pos <= 0:
		for e_var in entries:
			if e_var is Dictionary and str((e_var as Dictionary).get("id", "")) == "player":
				player_pos = int((e_var as Dictionary).get("position", 0))
				break
	# Player opens the road -> nobody ran ahead -> 0 incidents and 0 finish cars.
	if player_pos <= 1:
		return {"incidents": incidents, "finishers": finishers}

	var row_by_id: Dictionary = {}
	for r_var in precomputed_final_rows:
		if r_var is Dictionary:
			var r := r_var as Dictionary
			var rid := str(r.get("id", ""))
			if not rid.is_empty():
				row_by_id[rid] = r

	var interval_s := maxf(1.0, float(start_order.get("interval_seconds", 60)))
	var min_station := minf(140.0, stage_length_m * 0.15)
	var max_station := maxf(min_station + 20.0, stage_length_m - 140.0)

	var pre_entries: Array[Dictionary] = []
	for e_var in entries:
		if not (e_var is Dictionary):
			continue
		var entry := e_var as Dictionary
		var pos := int(entry.get("position", 0))
		if pos <= 0 or pos >= player_pos:
			continue
		var pid := str(entry.get("id", ""))
		if pid.is_empty() or pid == "player" or _is_zero_car(pid, entry):
			continue
		pre_entries.append(entry)

	pre_entries.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a.get("position", 0)) < int(b.get("position", 0))
	)

	var on_stage_ids: Dictionary = {}

	for entry in pre_entries:
		var pid := str(entry.get("id", ""))
		var pos := int(entry.get("position", 0))
		var row: Dictionary = row_by_id.get(pid, {}) as Dictionary
		if row.is_empty():
			continue
		# Only rivals who actually started this SS can be on-stage or at finish.
		if str(row.get("start_status", "started")) != "started":
			continue
		var vehicle_id := str(row.get("vehicle_id", entry.get("vehicle_id", ""))).strip_edges()
		if vehicle_id.is_empty():
			continue
		var events: Array = row.get("events", []) as Array

		if bool(row.get("retired", false)):
			var term_ev: Dictionary = {}
			for i in range(events.size() - 1, -1, -1):
				var ev: Dictionary = events[i] as Dictionary
				var etype := str(ev.get("type", ""))
				if etype == "crash" or etype == "mechanical_dnf":
					term_ev = ev
					break
			var etype := str(term_ev.get("type", "mechanical_dnf"))
			var dist_km := float(term_ev.get("distance_km", stage_length_m * 0.0005))
			var severity := float(term_ev.get("severity", 1.0))
			var kind := "rollover" if etype == "crash" else "smoke_dnf"
			incidents.append({
				"id": pid,
				"name": str(entry.get("name", row.get("name", pid))),
				"vehicle_id": vehicle_id,
				"position": pos,
				"kind": kind,
				"station_m": clampf(dist_km * 1000.0, min_station, max_station),
				"severity": severity,
				"smoke_100pct": true if kind == "smoke_dnf" else (severity >= 0.88),
			})
			on_stage_ids[pid] = true
			continue

		# Non-retired rival: show puncture repair ONLY for the 3 rivals who just
		# started before the player AND when their swap window overlaps player passage.
		var pos_gap := player_pos - pos
		if pos_gap >= 1 and pos_gap <= PUNCTURE_RECENT_WINDOW_POSITIONS:
			var delta_start_s := float(pos_gap) * interval_s
			for ev_var in events:
				if not (ev_var is Dictionary):
					continue
				var ev := ev_var as Dictionary
				if str(ev.get("type", "")) != "puncture":
					continue
				var dist_km := float(ev.get("distance_km", 0.0))
				var ref_player_s := reference_time_at_km(dist_km, reference_s, sector_lengths_km)
				var arrive_s := float(int(ev.get("arrive_ms", int(round(ref_player_s * 1000.0))))) / 1000.0
				var loss_s := float(int(ev.get("loss_ms", 90000))) / 1000.0
				var win_start := arrive_s - delta_start_s - PUNCTURE_TIME_MARGIN_S
				var win_end := arrive_s + loss_s - delta_start_s + PUNCTURE_TIME_MARGIN_S
				if ref_player_s >= win_start and ref_player_s <= win_end:
					incidents.append({
						"id": pid,
						"name": str(entry.get("name", row.get("name", pid))),
						"vehicle_id": vehicle_id,
						"position": pos,
						"kind": "puncture_repair",
						"station_m": clampf(dist_km * 1000.0, min_station, max_station),
						"severity": 0.5,
						"smoke_100pct": false,
					})
					on_stage_ids[pid] = true
					break

	# Fill up to `max_finish_cars` walking backwards from player_pos - 1 down to 1,
	# backfilling with the next earlier finisher if one retired or is mid-puncture.
	for i in range(pre_entries.size() - 1, -1, -1):
		var entry := pre_entries[i]
		var pid := str(entry.get("id", ""))
		if on_stage_ids.has(pid):
			continue
		var row: Dictionary = row_by_id.get(pid, {}) as Dictionary
		if row.is_empty():
			continue
		if str(row.get("start_status", "started")) != "started" or bool(row.get("retired", false)):
			continue
		var vehicle_id := str(row.get("vehicle_id", entry.get("vehicle_id", ""))).strip_edges()
		if vehicle_id.is_empty():
			continue
		finishers.append({
			"id": pid,
			"name": str(entry.get("name", row.get("name", pid))),
			"vehicle_id": vehicle_id,
			"position": int(entry.get("position", 0)),
			"kind": "finish_parked",
		})
		if finishers.size() >= max_finish_cars:
			break

	return {"incidents": incidents, "finishers": finishers}


func build(
	course: RallyStageProgress,
	road_mask: int,
	resolved_stage: Dictionary,
	occupied: Array[Vector3],
	event_manager: RefCounted,
	competition: RefCounted,
	placement_override: Dictionary = {}
) -> Dictionary:
	_clear_children()
	incident_bodies.clear()
	finish_bodies.clear()
	incident_records.clear()
	finish_records.clear()
	_all_entries.clear()
	_placed_positions.clear()
	_route.clear()
	_distances = PackedFloat64Array()
	_road_mask = road_mask
	_occupied = occupied.duplicate()

	var stage_id := str(resolved_stage.get("track_id", ""))
	if not stage_id.begins_with("cdi_stage") or course == null or course.points.size() < 2:
		return {"incidents": 0, "finishers": 0}

	_build_route_polyline(course, resolved_stage)
	var finish_m: float = float(course.route_distances[-1]) if not course.route_distances.is_empty() else float(_distances[-1])

	var plan: Dictionary = placement_override
	if plan.is_empty():
		var start_order: Dictionary = {}
		if event_manager != null and event_manager.has_method("start_order_for_stage"):
			start_order = event_manager.start_order_for_stage(stage_id)
		var final_rows: Array = []
		if competition != null:
			if bool(competition.get("has_precomputed_endurance")) and competition.get("precomputed_final_rows") is Array:
				final_rows = competition.get("precomputed_final_rows") as Array
			elif competition.get("rows") is Array:
				final_rows = competition.get("rows") as Array
		var ref_s: Array = competition.reference if competition != null and competition.get("reference") is Array else []
		var sec_km: Array = (competition.stage.get("sector_lengths_km", []) as Array) if competition != null and competition.get("stage") is Dictionary else []
		plan = resolve_stage_placements(start_order, final_rows, ref_s, sec_km, finish_m, MAX_FINISH_CARS)

	var used_liveries: Array[String] = []
	var incidents_list: Array = plan.get("incidents", []) as Array
	for idx in incidents_list.size():
		var inc: Dictionary = incidents_list[idx] as Dictionary
		var kind := str(inc.get("kind", "smoke_dnf"))
		var station_m := float(inc.get("station_m", finish_m * 0.5))
		var is_rollover := (kind == "rollover")
		var spot := _find_roadside_spot(station_m, is_rollover, [0.0, 4.0, -4.0, 8.0, -8.0, 14.0, -14.0, 22.0, -22.0, 32.0, -32.0])
		if spot.is_empty():
			spot = _find_roadside_spot(station_m, is_rollover, [44.0, -44.0, 60.0, -60.0, 80.0, -80.0])
		if spot.is_empty() and not is_rollover:
			spot = _find_roadside_spot(station_m, true, [0.0, 8.0, -8.0, 18.0, -18.0, 32.0, -32.0, 50.0, -50.0])
		if spot.is_empty():
			continue
		var livery_id := CarFactory.choose_livery_id(str(inc.get("id", "")), used_liveries)
		used_liveries.append(livery_id)
		var car_forward: Vector3 = spot["forward"]
		var side_sign: float = float(spot["side"])
		# Slight realistic roadside angle (pulled off slightly toward shoulder).
		var yaw_off := deg_to_rad(side_sign * (18.0 if is_rollover else 6.0))
		car_forward = (Basis(Vector3.UP, yaw_off) * car_forward).normalized()
		var body := CarFactory.spawn_car(
			self,
			inc,
			"StageIncident_%d_%s_%s" % [idx + 1, kind, str(inc.get("id", ""))],
			spot["position"] as Vector3,
			car_forward,
			spot["up"] as Vector3,
			_road_mask,
			livery_id,
			{
				"mode": kind,
				"smoke_100pct": bool(inc.get("smoke_100pct", kind == "smoke_dnf")),
				"collision_role": "rival_incident",
			}
		)
		if body != null:
			incident_bodies.append(body)
			_placed_positions.append(body.global_position)
			var rec := inc.duplicate(true)
			rec["livery_id"] = livery_id
			rec["position_world"] = body.global_position
			rec["road_distance_m"] = float(spot["road_dist"])
			incident_records.append(rec)
			_all_entries.append({
				"body": body,
				"pos": body.global_position,
				"smoke": body.get_node_or_null("DamageSmoke100") as GPUParticles3D,
			})

	var finishers_list: Array = plan.get("finishers", []) as Array
	var finish_stations: Array[float] = [
		finish_m + 10.0,
		finish_m + 18.0,
		finish_m + 26.0,
		finish_m + 34.0,
		finish_m + 42.0,
		finish_m - 12.0,
		finish_m - 22.0,
		finish_m - 34.0,
		finish_m - 48.0,
		finish_m - 64.0,
		finish_m - 82.0,
	]
	for fidx in finishers_list.size():
		var fin: Dictionary = finishers_list[fidx] as Dictionary
		var spot := {}
		for st_base in finish_stations:
			spot = _find_roadside_spot(st_base, false, [0.0, 3.0, -3.0, 6.0, -6.0])
			if not spot.is_empty():
				break
		if spot.is_empty():
			# Fallback for steep mountain finishes: allow slightly steeper shoulder still outside road.
			for st_base in finish_stations:
				spot = _find_roadside_spot(st_base, true, [0.0, 4.0, -4.0, 8.0, -8.0])
				if not spot.is_empty():
					break
		if spot.is_empty():
			continue
		var livery_id := CarFactory.choose_livery_id(str(fin.get("id", "")), used_liveries)
		used_liveries.append(livery_id)
		var body := CarFactory.spawn_car(
			self,
			fin,
			"FinishParked_%d_%s" % [fidx + 1, str(fin.get("id", ""))],
			spot["position"] as Vector3,
			spot["forward"] as Vector3,
			spot["up"] as Vector3,
			_road_mask,
			livery_id,
			{"mode": "parked", "collision_role": "finish_parked_car"}
		)
		if body != null:
			finish_bodies.append(body)
			_placed_positions.append(body.global_position)
			var rec := fin.duplicate(true)
			rec["livery_id"] = livery_id
			rec["position_world"] = body.global_position
			rec["road_distance_m"] = float(spot["road_dist"])
			finish_records.append(rec)
			_all_entries.append({
				"body": body,
				"pos": body.global_position,
				"smoke": null,
			})

	print("CDI_RIVAL_FIELD stage=%s incidents=%d finishers=%d" % [stage_id, incident_bodies.size(), finish_bodies.size()])
	return {"incidents": incident_bodies.size(), "finishers": finish_bodies.size()}


func update_proximity(vehicle_position: Vector3) -> void:
	if _all_entries.is_empty():
		return
	var vis_sq := VISIBLE_RADIUS_M * VISIBLE_RADIUS_M
	var smoke_sq := SMOKE_RADIUS_M * SMOKE_RADIUS_M
	for item in _all_entries:
		var body: StaticBody3D = item["body"] as StaticBody3D
		if not is_instance_valid(body):
			continue
		var dist_sq := vehicle_position.distance_squared_to(item["pos"] as Vector3)
		var show_body := dist_sq <= vis_sq
		if body.visible != show_body:
			body.visible = show_body
		var smoke: GPUParticles3D = item["smoke"] as GPUParticles3D
		if smoke != null and is_instance_valid(smoke):
			var emit := dist_sq <= smoke_sq
			if smoke.emitting != emit:
				smoke.emitting = emit


func _clear_children() -> void:
	for child in get_children():
		remove_child(child)
		child.queue_free()


func _build_route_polyline(course: RallyStageProgress, resolved_stage: Dictionary) -> void:
	_route.assign(course.points)
	var is_reverse := bool(resolved_stage.get("reverse_route", false))
	if not is_reverse:
		var route_path := str((resolved_stage.get("paths", {}) as Dictionary).get("route", ""))
		if not route_path.is_empty() and FileAccess.file_exists(route_path):
			var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(route_path))
			if parsed is Dictionary:
				var probes: Variant = (parsed as Dictionary).get("runout_probes", [])
				if probes is Array:
					for p_var in probes as Array:
						if p_var is Array and (p_var as Array).size() >= 3:
							_route.append(Vector3(float(p_var[0]), float(p_var[1]), float(p_var[2])))
	else:
		# Reverse stages finish at the original start, which has 50m of run-in road beyond it.
		var tail_a: Vector3 = _route[-2]
		var tail_b: Vector3 = _route[-1]
		var dir := tail_b - tail_a
		dir.y = 0.0
		if dir.length_squared() > 0.01:
			dir = dir.normalized()
			for step in range(1, 10):
				var guess := tail_b + dir * (float(step) * 5.0)
				var hit := _ray(guess, 12.0)
				if not hit.is_empty():
					_route.append(hit["position"] as Vector3)

	_distances.append(0.0)
	for i in range(1, _route.size()):
		_distances.append(_distances[-1] + _route[i].distance_to(_route[i - 1]))


func _find_roadside_spot(target_station: float, is_rollover: bool, adjustments: Array) -> Dictionary:
	if _distances.size() < 2:
		return {}
	var max_dist := float(_distances[-1]) - 3.0
	var min_normal_y := 0.85 if is_rollover else 0.935
	var max_height_dev := 0.45 if is_rollover else 0.28
	var offsets := [4.0, 4.6, 5.3, 6.2, 7.2, 8.5, 10.0] if not is_rollover else [4.2, 5.0, 6.0, 7.2, 8.8]
	var max_dh := MAX_ROLLOVER_HEIGHT_DIFF_M if is_rollover else MAX_ROAD_HEIGHT_DIFF_M

	for adj_var in adjustments:
		var station := clampf(target_station + float(adj_var), 4.0, max_dist)
		var i := clampi(_distances.bsearch(station), 1, _route.size() - 1)
		var a := _route[i - 1]
		var b := _route[i]
		var t := inverse_lerp(float(_distances[i - 1]), float(_distances[i]), station)
		var center := a.lerp(b, t)
		var delta := _route[mini(i + 1, _route.size() - 1)] - _route[maxi(i - 2, 0)]
		var forward := Vector3(delta.x, 0.0, delta.z)
		if forward.length_squared() < 0.0001:
			continue
		forward = forward.normalized()
		var right := forward.cross(Vector3.UP).normalized()

		for side in [1.0, -1.0]:
			for offset_var in offsets:
				var offset := float(offset_var)
				var candidate := center + right * float(side) * offset
				if not is_rollover:
					# Reject pull-offs blocked by a roadside barrier.
					var approach := center + right * float(side) * 3.1 + Vector3.UP * 0.65
					var barrier_hit := _ray_segment(approach, candidate + Vector3.UP * 0.65)
					if not barrier_hit.is_empty():
						var col_obj: Object = barrier_hit.get("collider", null)
						if col_obj != null and str(col_obj.get_meta("collision_role", "")) == "barrier":
							continue
				var fit := _fit_spot(candidate, center.y, forward, right, i, min_normal_y, max_height_dev, max_dh)
				if not fit.is_empty():
					fit["forward"] = forward
					fit["side"] = float(side)
					fit["station"] = station
					return fit
	return {}


func _fit_spot(
	candidate: Vector3,
	road_y: float,
	forward: Vector3,
	right: Vector3,
	road_index: int,
	min_normal_y: float,
	max_height_dev: float,
	max_road_dh: float
) -> Dictionary:
	for p in _placed_positions:
		if p.distance_squared_to(candidate) < 6.2 * 6.2:
			return {}
	for p in _occupied:
		var d := p - candidate
		if absf(d.dot(forward)) < CAR_HALF_LENGTH_M + 1.5 and absf(d.dot(right)) < CAR_HALF_WIDTH_M + 1.5:
			return {}

	var center_hit := _ray(candidate, 6.0)
	if center_hit.is_empty():
		return {}
	var collider: Object = center_hit.get("collider", null)
	if collider != null and bool(collider.get_meta("is_stage_road", false)):
		return {}
	var up: Vector3 = center_hit.get("normal", Vector3.UP)
	var pos: Vector3 = center_hit["position"]
	if up.y < min_normal_y or absf(pos.y - road_y) > max_road_dh:
		return {}

	var min_road_dist := INF
	for lon in [-1.0, 0.0, 1.0]:
		for lat in [-1.0, 0.0, 1.0]:
			var shift := forward * (CAR_HALF_LENGTH_M * float(lon)) + right * (CAR_HALF_WIDTH_M * float(lat))
			var p := pos + shift
			var sample := Vector2(p.x, p.z)
			for j in range(maxi(0, road_index - 12), mini(_route.size() - 1, road_index + 12)):
				var seg_a := Vector2(_route[j].x, _route[j].z)
				var seg_b := Vector2(_route[j + 1].x, _route[j + 1].z)
				var closest := Geometry2D.get_closest_point_to_segment(sample, seg_a, seg_b)
				var rdist := sample.distance_to(closest)
				min_road_dist = minf(min_road_dist, rdist)
				if rdist < ROAD_CLEARANCE_M:
					return {}
			var hit := _ray(p, 4.0)
			if hit.is_empty():
				return {}
			var h_col: Object = hit.get("collider", null)
			if h_col != null and bool(h_col.get_meta("is_stage_road", false)):
				return {}
			if (hit.get("normal", Vector3.UP) as Vector3).y < (min_normal_y - 0.04):
				return {}
			var expected_y := pos.y - up.dot(shift) / maxf(up.y, 0.1)
			if absf(float((hit["position"] as Vector3).y) - expected_y) > max_height_dev:
				return {}

	return {"position": pos, "up": up, "road_dist": min_road_dist}


func _ray(point: Vector3, reach: float = 6.0) -> Dictionary:
	var space := get_world_3d().direct_space_state
	if space == null:
		return {}
	var q := PhysicsRayQueryParameters3D.create(point + Vector3.UP * reach, point - Vector3.UP * reach, _road_mask)
	return space.intersect_ray(q)


func _ray_segment(from_pt: Vector3, to_pt: Vector3) -> Dictionary:
	var space := get_world_3d().direct_space_state
	if space == null:
		return {}
	var q := PhysicsRayQueryParameters3D.create(from_pt, to_pt, _road_mask)
	return space.intersect_ray(q)
