class_name RallyStartQueue
extends Node3D
## Spawns up to 3 waiting rival cars in a queue behind the player at the start
## of Caminos del Inca (CDI) Special Stages, following the official start order.
## Each car is a lightweight StaticBody3D with solid BoxShape3D collision (for
## reversing impacts), visual chassis/wheels, PSX livery and blob shadow.

const MAX_WAITING_CARS := 3
const SLOT_DISTANCES_M := [8.0, 15.5, 23.0]
const HIDE_DISTANCE_M := 350.0
const TRACE_STEP_M := 1.5
const TRACE_MAX_M := 28.0

const CarFactory := preload("res://scripts/rally/rally_static_car_factory.gd")

var _start_origin: Vector3 = Vector3.ZERO
var _road_mask: int = 1
var waiting_rivals: Array[Dictionary] = []
var placed_rivals: Array[Dictionary] = []
var placed_bodies: Array[StaticBody3D] = []


static func load_registry(force_reload: bool = false) -> Dictionary:
	return CarFactory.load_registry(force_reload)


static func resolve_registry_entry(vehicle_id: String, registry: Dictionary = {}) -> Dictionary:
	return CarFactory.resolve_registry_entry(vehicle_id, registry)


static func _is_zero_car(pid: String, meta: Dictionary = {}) -> bool:
	var low := pid.strip_edges().to_lower()
	if low in ["0", "car_0", "car_zero", "zero_car", "auto_0", "auto_cero"]:
		return true
	if bool(meta.get("zero_car", false)) or bool(meta.get("is_zero_car", false)):
		return true
	var role := str(meta.get("role", "")).strip_edges().to_lower()
	return role in ["zero_car", "auto_cero", "course_car"]


## Resolves up to `max_count` active rivals starting immediately behind the player.
## Returns an empty array when the player starts last.
static func resolve_waiting_rivals(
	start_order: Dictionary,
	competition_rows: Array,
	max_count: int = MAX_WAITING_CARS
) -> Array[Dictionary]:
	var row_by_id: Dictionary = {}
	for row_var in competition_rows:
		if not (row_var is Dictionary):
			continue
		var row := row_var as Dictionary
		var rid := str(row.get("id", ""))
		if not rid.is_empty():
			row_by_id[rid] = row

	var out: Array[Dictionary] = []
	var entries_var: Variant = start_order.get("entries", [])
	if entries_var is Array and not (entries_var as Array).is_empty():
		var entries := entries_var as Array
		var player_pos := int(start_order.get("player_position", 0))
		if player_pos <= 0:
			for e_var in entries:
				if e_var is Dictionary and str((e_var as Dictionary).get("id", "")) == "player":
					player_pos = int((e_var as Dictionary).get("position", 0))
					break
		if player_pos <= 0:
			return out
		for e_var in entries:
			if not (e_var is Dictionary):
				continue
			var entry := e_var as Dictionary
			var pos := int(entry.get("position", 0))
			if pos <= player_pos:
				continue
			var pid := str(entry.get("id", ""))
			if pid.is_empty() or pid == "player" or _is_zero_car(pid, entry):
				continue
			var row: Dictionary = row_by_id.get(pid, {}) as Dictionary
			if not row.is_empty():
				if bool(row.get("retired", false)) or str(row.get("start_status", "")) == "dns":
					continue
			var vehicle_id := str(row.get("vehicle_id", entry.get("vehicle_id", ""))).strip_edges()
			if vehicle_id.is_empty():
				continue
			out.append({
				"id": pid,
				"name": str(entry.get("name", row.get("name", pid))),
				"vehicle_id": vehicle_id,
				"position": pos,
			})
			if out.size() >= max_count:
				break
		return out

	# Fallback for CDI single-stage sessions without a frozen event start order.
	var fallback_pos := 2
	for row_var in competition_rows:
		if not (row_var is Dictionary):
			continue
		var row := row_var as Dictionary
		var pid := str(row.get("id", ""))
		if pid.is_empty() or pid == "player" or _is_zero_car(pid, row):
			continue
		if bool(row.get("retired", false)) or str(row.get("start_status", "")) == "dns":
			continue
		var vehicle_id := str(row.get("vehicle_id", "")).strip_edges()
		if vehicle_id.is_empty():
			continue
		out.append({
			"id": pid,
			"name": str(row.get("name", pid)),
			"vehicle_id": vehicle_id,
			"position": fallback_pos,
		})
		fallback_pos += 1
		if out.size() >= max_count:
			break
	return out


static func choose_livery_id(driver_id: String, used_liveries: Array[String]) -> String:
	return CarFactory.choose_livery_id(driver_id, used_liveries)


func build(
	start_position: Vector3,
	start_heading: float,
	road_mask: int,
	resolved_stage: Dictionary,
	event_manager: RefCounted,
	competition: RefCounted
) -> int:
	_clear_children()
	_start_origin = start_position
	_road_mask = road_mask
	waiting_rivals.clear()
	placed_rivals.clear()
	placed_bodies.clear()

	var stage_id := str(resolved_stage.get("track_id", ""))
	if not stage_id.begins_with("cdi_stage"):
		return 0

	var start_order: Dictionary = {}
	if event_manager != null and event_manager.has_method("start_order_for_stage"):
		start_order = event_manager.start_order_for_stage(stage_id)
	var comp_rows: Array = competition.rows if competition != null and competition.get("rows") is Array else []
	waiting_rivals = resolve_waiting_rivals(start_order, comp_rows, MAX_WAITING_CARS)
	if waiting_rivals.is_empty():
		print("CDI_START_QUEUE stage=%s waiting=0 placed=0" % stage_id)
		return 0

	var forward := Basis(Vector3.UP, start_heading) * Vector3.FORWARD
	forward.y = 0.0
	if forward.length_squared() < 0.0001:
		forward = Vector3.FORWARD
	forward = forward.normalized()

	var back_path := _build_backward_path(start_position, forward, resolved_stage)
	if back_path.size() < 2:
		push_warning("RallyStartQueue: could not trace road behind start for " + stage_id)
		return 0

	var used_liveries: Array[String] = []
	for slot_idx in mini(waiting_rivals.size(), SLOT_DISTANCES_M.size()):
		var rival: Dictionary = waiting_rivals[slot_idx]
		var target_dist := float(SLOT_DISTANCES_M[slot_idx])
		var sampled := _sample_path(back_path, target_dist)
		if sampled.is_empty():
			break
		var center: Vector3 = sampled["point"]
		var car_forward: Vector3 = sampled["forward"]
		var car_right := car_forward.cross(Vector3.UP).normalized()

		# Subtle deterministic lateral & yaw variation so the queue looks natural.
		var rng := RandomNumberGenerator.new()
		rng.seed = hash("%s/%s/%d" % [stage_id, str(rival["id"]), slot_idx])
		var lateral_jitter := rng.randf_range(-0.14, 0.14)
		var yaw_jitter := deg_to_rad(rng.randf_range(-1.5, 1.5))
		var candidate := center + car_right * lateral_jitter
		var jittered_forward := (Basis(Vector3.UP, yaw_jitter) * car_forward).normalized()

		var ground := _sample_car_ground(candidate, jittered_forward)
		if ground.is_empty():
			continue

		var livery_id := choose_livery_id(str(rival["id"]), used_liveries)
		used_liveries.append(livery_id)

		var body := CarFactory.spawn_car(
			self,
			rival,
			"WaitingCar_%d_%s" % [slot_idx + 1, str(rival.get("id", rival.get("vehicle_id", "")))],
			ground["position"] as Vector3,
			jittered_forward,
			ground["up"] as Vector3,
			_road_mask,
			livery_id,
			{"mode": "parked", "collision_role": "waiting_car"}
		)
		if body != null:
			placed_bodies.append(body)
			var rec := rival.duplicate(true)
			rec["slot"] = slot_idx
			rec["livery_id"] = livery_id
			rec["position_world"] = body.global_position
			placed_rivals.append(rec)

	print("CDI_START_QUEUE stage=%s waiting=%d placed=%d" % [stage_id, waiting_rivals.size(), placed_bodies.size()])
	return placed_bodies.size()


func update_visibility(vehicle_position: Vector3) -> void:
	if placed_bodies.is_empty():
		return
	var should_show := vehicle_position.distance_squared_to(_start_origin) <= HIDE_DISTANCE_M * HIDE_DISTANCE_M
	if visible != should_show:
		visible = should_show


func _clear_children() -> void:
	for child in get_children():
		remove_child(child)
		child.queue_free()


func _build_backward_path(start_position: Vector3, forward: Vector3, resolved_stage: Dictionary) -> Array[Vector3]:
	var pts: Array[Vector3] = []
	var start_hit := _ray_road(start_position)
	var origin := (start_hit["position"] as Vector3) if not start_hit.is_empty() else start_position
	pts.append(origin)

	if bool(resolved_stage.get("reverse_route", false)):
		var route_path := str((resolved_stage.get("paths", {}) as Dictionary).get("route", ""))
		if not route_path.is_empty() and FileAccess.file_exists(route_path):
			var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(route_path))
			if parsed is Dictionary:
				var probes: Variant = (parsed as Dictionary).get("runout_probes", [])
				if probes is Array:
					var last_pt := origin
					for p_var in probes as Array:
						if p_var is Array and (p_var as Array).size() >= 3:
							var p := Vector3(float(p_var[0]), float(p_var[1]), float(p_var[2]))
							var delta := p - last_pt
							delta.y = 0.0
							if delta.length() >= 0.5 and delta.dot(-forward) > 0.0:
								pts.append(p)
								last_pt = p

	var path_len := _polyline_length(pts)
	if path_len >= 25.0:
		return pts

	# Walk backwards from the last point while recentering on the road surface.
	var cursor: Vector3 = pts[-1]
	var back_dir := -forward
	if pts.size() >= 2:
		var seg := pts[-1] - pts[-2]
		seg.y = 0.0
		if seg.length_squared() > 0.01:
			back_dir = seg.normalized()

	var remaining := TRACE_MAX_M - path_len
	var steps := ceili(remaining / TRACE_STEP_M)
	for _i in steps:
		var next_guess := cursor + back_dir * TRACE_STEP_M
		var right := Vector3(-back_dir.z, 0.0, back_dir.x).normalized()
		var recentered := _find_road_center(next_guess, right)
		if recentered.is_empty():
			break
		var next_pt: Vector3 = recentered["position"]
		var step_delta := next_pt - cursor
		step_delta.y = 0.0
		if step_delta.length() < 0.25:
			break
		back_dir = back_dir.lerp(step_delta.normalized(), 0.45).normalized()
		pts.append(next_pt)
		cursor = next_pt
	return pts


func _find_road_center(guess: Vector3, right: Vector3) -> Dictionary:
	var road_hits: Array[Vector3] = []
	for offset in [-2.6, -1.7, -0.8, 0.0, 0.8, 1.7, 2.6]:
		var hit := _ray_road(guess + right * float(offset), true)
		if not hit.is_empty():
			road_hits.append(hit["position"] as Vector3)
	if not road_hits.is_empty():
		var avg := (road_hits[0] + road_hits[-1]) * 0.5
		var center_hit := _ray_road(avg, true)
		if not center_hit.is_empty():
			return center_hit
		return {"position": avg, "normal": Vector3.UP}
	# Fallback to any surface hit on road_mask if collider lacks is_stage_road meta.
	var fallback := _ray_road(guess, false)
	if not fallback.is_empty():
		return fallback
	return {}


func _polyline_length(pts: Array[Vector3]) -> float:
	var total := 0.0
	for i in range(1, pts.size()):
		total += pts[i].distance_to(pts[i - 1])
	return total


func _sample_path(pts: Array[Vector3], dist: float) -> Dictionary:
	var acc := 0.0
	for i in range(1, pts.size()):
		var a := pts[i - 1]
		var b := pts[i]
		var seg_len := a.distance_to(b)
		if seg_len < 0.001:
			continue
		if acc + seg_len >= dist:
			var t := clampf((dist - acc) / seg_len, 0.0, 1.0)
			var p := a.lerp(b, t)
			# Car faces forward along the stage (opposite of backward path direction).
			var back_dir := b - a
			back_dir.y = 0.0
			var car_forward := (-back_dir).normalized() if back_dir.length_squared() > 0.0001 else Vector3.FORWARD
			return {"point": p, "forward": car_forward}
		acc += seg_len
	return {}


func _sample_car_ground(center: Vector3, car_forward: Vector3) -> Dictionary:
	var center_hit := _ray_road(center, true)
	if center_hit.is_empty():
		center_hit = _ray_road(center, false)
	if center_hit.is_empty():
		return {}
	var right := car_forward.cross(Vector3.UP).normalized()
	var sum_normal: Vector3 = center_hit.get("normal", Vector3.UP)
	var sum_y: float = float((center_hit["position"] as Vector3).y)
	var count := 1
	for lon in [-1.15, 1.15]:
		for lat in [-0.65, 0.65]:
			var probe := center + car_forward * float(lon) + right * float(lat)
			var hit := _ray_road(probe, false)
			if not hit.is_empty():
				sum_normal += hit.get("normal", Vector3.UP) as Vector3
				sum_y += float((hit["position"] as Vector3).y)
				count += 1
	var up := (sum_normal / float(count)).normalized()
	if up.y < 0.7:
		up = Vector3.UP
	var pos := Vector3(center.x, sum_y / float(count), center.z)
	return {"position": pos, "up": up}


func _ray_road(point: Vector3, require_road_meta: bool = false) -> Dictionary:
	var space := get_world_3d().direct_space_state
	if space == null:
		return {}
	var query := PhysicsRayQueryParameters3D.create(
		point + Vector3.UP * 8.0,
		point - Vector3.UP * 12.0,
		_road_mask
	)
	var hit := space.intersect_ray(query)
	if hit.is_empty():
		return {}
	if require_road_meta:
		var collider: Object = hit.get("collider", null)
		if collider == null or not bool(collider.get_meta("is_stage_road", false)):
			return {}
	return hit

