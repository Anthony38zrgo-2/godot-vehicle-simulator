class_name RallyStageProgress
extends RefCounted

const RESCUE_GATE_BACKOFF_M := 12.0

var points: Array[Vector3] = []
var radius_m: float = 8.0
var next_checkpoint: int = 1
var running: bool = false
var finished: bool = false
var elapsed_s: float = 0.0
var last_s: Variant = null
var best_s: Variant = null
var generation: int = -1
var position: Vector3 = Vector3.ZERO
var previous_position: Vector3 = Vector3.ZERO
var splits: Array = []
var checkpoint_times: Array = []
var sector_indices: Array = []
var penalty_s: float = 0.0
var external_start: bool = false
var clock_started: bool = false
var timing_gates: Array = []
var next_timing_gate: int = 0
var route_distances := PackedFloat64Array()
var route_progress_m: float = 0.0
var route_segment: int = 0

func configure(path: String) -> bool:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return false
	var document: Variant = JSON.parse_string(file.get_as_text())
	if not document is Dictionary:
		return false
	radius_m = float(document.get("checkpoint_radius_m", 8.0))
	# The HUD can still hold the previous route while the next scene loads.
	points = []
	for point in document.get("points", []):
		points.append(Vector3(float(point[0]), float(point[1]), float(point[2])))
	# A new route is a new stage, even when the vehicle generation is unchanged.
	# Never carry a previous finish or its official splits into the next green.
	reset_attempt()
	timing_gates.clear()
	last_s = null
	best_s = null
	return points.size() > 1

func reset_attempt() -> void:
	next_checkpoint = 1
	next_timing_gate = 0
	route_progress_m = 0.0
	route_segment = 0
	running = false
	finished = false
	elapsed_s = 0.0
	clock_started = false
	splits.clear()
	checkpoint_times.clear()

func advance(world_position: Vector3, dt: float, session_generation: int, speed_m_s: float) -> void:
	position = world_position
	if session_generation != generation:
		generation = session_generation
		reset_attempt()
		previous_position = world_position
	if points.size() < 2 or finished:
		previous_position = world_position
		return
	if external_start:
		running = clock_started
	elif not running and world_position.distance_to(points[0]) < radius_m and speed_m_s > 1.0:
		running = true
	if not running and not external_start:
		previous_position = world_position
		return
	var step := maxf(dt, 0.0) if running else 0.0
	var displacement := world_position - previous_position
	if not timing_gates.is_empty():
		advance_timing_gates(displacement, step, speed_m_s)
		previous_position = world_position
		return
	var length_squared := displacement.length_squared()
	var last_fraction := 0.0
	# Mandatory ordered controls with swept crossing: high speed cannot skip a gate.
	# Reject large teleports; a rescue never awards checkpoints.
	if displacement.length() <= maxf(50.0, speed_m_s * step * 2.0):
		while next_checkpoint < points.size():
			var fraction := clampf((points[next_checkpoint] - previous_position).dot(displacement) / maxf(length_squared, 0.000001), 0.0, 1.0)
			if fraction < last_fraction or (previous_position + displacement * fraction).distance_to(points[next_checkpoint]) > radius_m:
				break
			var crossing_ms := int(round((elapsed_s + step * fraction) * 1000.0))
			checkpoint_times.append({"index": next_checkpoint, "time_ms": crossing_ms})
			if next_checkpoint in sector_indices:
				splits.append({"checkpoint": next_checkpoint, "time_ms": crossing_ms})
			last_fraction = fraction
			next_checkpoint += 1
	elapsed_s += step
	previous_position = world_position
	if next_checkpoint >= points.size():
		finished = true
		running = false
		elapsed_s = float(checkpoint_times[-1].time_ms) / 1000.0
		last_s = elapsed_s
		best_s = elapsed_s if best_s == null else minf(float(best_s), elapsed_s)

func readout() -> Dictionary:
	var split_positions: Array = []
	for gate: Dictionary in timing_gates:
		split_positions.append(gate.route_position)
	return {"split_positions": split_positions, "points": points, "position": position, "current_s": elapsed_s, "last_s": last_s, "best_s": best_s, "running": running, "finished": finished, "checkpoint": next_checkpoint, "checkpoint_count": points.size(), "generation": generation, "splits": splits, "checkpoint_times": checkpoint_times, "next_partial": next_timing_gate + 1, "route_progress_m": route_progress_m}


func configure_timing_gates(definitions: Array) -> bool:
	if definitions.is_empty() or points.size() < 2:
		return false
	timing_gates.clear()
	for definition: Dictionary in definitions:
		var gate := definition.duplicate(true)
		for key in ["origin", "forward", "right", "up", "route_position"]:
			var xyz: Array = gate.get(key, [])
			if xyz.size() != 3:
				return false
			gate[key] = Vector3(float(xyz[0]), float(xyz[1]), float(xyz[2]))
		timing_gates.append(gate)
	# The original reset nodes stop before the actual finish trigger/banner.
	var last: Vector3 = timing_gates[-1].route_position
	if points[-1].distance_to(last) > 0.1:
		points.append(last)
	route_distances = PackedFloat64Array([0.0])
	for i in range(1, points.size()):
		route_distances.append(route_distances[-1] + points[i - 1].distance_to(points[i]))
	return true

## Keeps the source map in its authored order and derives the race from its gates.
func configure_reverse(source: RallyStageProgress, finish_origin: Vector3, finish_forward: Vector3) -> void:
	radius_m = source.radius_m
	points.assign(source.points)
	points.reverse()
	points[-1] = finish_origin
	reset_attempt()
	last_s = null
	best_s = null
	sector_indices = []
	route_distances = PackedFloat64Array([0.0])
	for i in range(1, points.size()):
		route_distances.append(route_distances[-1] + points[i - 1].distance_to(points[i]))
	timing_gates.clear()
	for i in range(source.timing_gates.size() - 2, -1, -1):
		var gate: Dictionary = source.timing_gates[i].duplicate()
		var index := points.size() - 1 - int(gate.route_index)
		gate.forward = -gate.forward
		gate.right = -gate.right
		gate.id = "split_%02d" % (timing_gates.size() + 1)
		gate.route_index = index
		gate.route_distance_m = route_distances[index]
		timing_gates.append(gate)
		sector_indices.append(index)
	var finish: Dictionary = source.timing_gates[-1].duplicate()
	finish.origin = finish_origin
	finish.route_position = finish_origin
	finish.forward = finish_forward
	finish.right = finish_forward.cross(Vector3.UP)
	finish.route_index = points.size() - 1
	finish.route_distance_m = route_distances[-1]
	timing_gates.append(finish)
	sector_indices.append(finish.route_index)


func advance_timing_gates(displacement: Vector3, step: float, speed_m_s: float) -> void:
	var old_progress := route_progress_m
	var valid_move := displacement.length() <= maxf(50.0, speed_m_s * step * 2.0)
	if valid_move:
		# Project onto nearby road segments. Missing a dense reset point must not
		# permanently block later official split planes. The search stays local.
		var best_distance := INF
		var best_progress := route_progress_m
		var best_segment := route_segment
		for i in range(maxi(0, route_segment - 8), mini(points.size() - 1, route_segment + 24)):
			var a := Vector2(points[i].x, points[i].z)
			var b := Vector2(points[i + 1].x, points[i + 1].z)
			var p := Vector2(position.x, position.z)
			var fraction := clampf((p - a).dot(b - a) / maxf((b - a).length_squared(), 0.000001), 0.0, 1.0)
			var projected := points[i].lerp(points[i + 1], fraction)
			var candidate := lerpf(route_distances[i], route_distances[i + 1], fraction)
			if candidate > route_progress_m + maxf(40.0, displacement.length() * 2.5) or absf(position.y - projected.y) > 12.0:
				continue
			var lateral := p.distance_squared_to(a.lerp(b, fraction))
			if lateral < best_distance:
				best_distance = lateral
				best_progress = candidate
				best_segment = i
		if best_distance <= 35.0 * 35.0:
			route_progress_m = maxf(route_progress_m, best_progress)
			route_segment = best_segment
		while next_checkpoint < points.size() and route_distances[next_checkpoint] <= route_progress_m + 0.001:
			var fraction := clampf((route_distances[next_checkpoint] - old_progress) / maxf(0.001, route_progress_m - old_progress), 0.0, 1.0)
			checkpoint_times.append({"index": next_checkpoint, "time_ms": int(round((elapsed_s + step * fraction) * 1000.0))})
			next_checkpoint += 1
		var last_fraction := -1.0
		while next_timing_gate < timing_gates.size():
			var gate: Dictionary = timing_gates[next_timing_gate]
			var origin: Vector3 = gate.origin
			var forward: Vector3 = gate.forward
			var before := (previous_position - origin).dot(forward)
			var after := (position - origin).dot(forward)
			if before > 0.001 or after < 0.0 or after - before < 0.000001:
				break
			var fraction := clampf(-before / (after - before), 0.0, 1.0)
			var crossing := previous_position.lerp(position, fraction) - origin
			if fraction < last_fraction or absf(crossing.dot(gate.right)) > float(gate.half_width_m) + 1.0 or absf(crossing.dot(gate.up)) > float(gate.half_height_m) + 1.0:
				break
			if absf(route_progress_m - float(gate.route_distance_m)) > 100.0:
				break
			var crossing_ms := int(round((elapsed_s + step * fraction) * 1000.0))
			splits.append({"gate_id": gate.id, "checkpoint": next_checkpoint - 1, "time_ms": crossing_ms})
			next_timing_gate += 1
			last_fraction = fraction
	elapsed_s += step
	if next_timing_gate == timing_gates.size():
		finished = true
		running = false
		elapsed_s = float(splits[-1].time_ms) / 1000.0
		last_s = elapsed_s
		best_s = elapsed_s if best_s == null else minf(float(best_s), elapsed_s)


func pending_sector_index() -> int:
	if not timing_gates.is_empty():
		return clampi(next_timing_gate, 0, timing_gates.size() - 1)
	if not sector_indices.is_empty():
		return clampi(splits.size(), 0, sector_indices.size() - 1)
	return 0


func sector_start_anchor(sector_index: int = -1) -> Dictionary:
	var target_sector := pending_sector_index() if sector_index < 0 else sector_index
	if points.size() < 2:
		return {
			"sector_index": 0,
			"is_stage_start": true,
			"route_index": 0,
			"route_distance_m": 0.0,
			"position": points[0] if not points.is_empty() else Vector3.ZERO,
			"forward": Vector3.FORWARD,
		}
	if target_sector <= 0:
		var start_forward := (points[1] - points[0]).normalized()
		if start_forward.is_zero_approx():
			start_forward = Vector3.FORWARD
		return {
			"sector_index": 0,
			"is_stage_start": true,
			"route_index": 0,
			"route_distance_m": 0.0,
			"position": points[0],
			"forward": start_forward,
		}
	if not timing_gates.is_empty():
		var prev_gate: Dictionary = timing_gates[clampi(target_sector - 1, 0, timing_gates.size() - 1)]
		var route_idx := clampi(int(prev_gate.get("route_index", 0)), 0, points.size() - 1)
		var fallback_dist := float(route_distances[route_idx]) if route_idx < route_distances.size() else 0.0
		var route_dist := float(prev_gate.get("route_distance_m", fallback_dist))
		var pos: Vector3 = prev_gate.get("route_position", prev_gate.get("origin", points[route_idx]))
		var fwd: Vector3 = prev_gate.get("forward", Vector3.FORWARD)
		if fwd.is_zero_approx():
			var next_idx := mini(route_idx + 1, points.size() - 1)
			fwd = (points[next_idx] - points[maxi(0, next_idx - 1)]).normalized()
		return {
			"sector_index": target_sector,
			"is_stage_start": false,
			"route_index": route_idx,
			"route_distance_m": route_dist,
			"position": pos,
			"forward": fwd.normalized(),
		}
	var cp_idx := 0
	if not sector_indices.is_empty():
		cp_idx = clampi(int(sector_indices[clampi(target_sector - 1, 0, sector_indices.size() - 1)]), 0, points.size() - 1)
	var next_cp := mini(cp_idx + 1, points.size() - 1)
	var seg_fwd := (points[next_cp] - points[maxi(0, next_cp - 1)]).normalized()
	if seg_fwd.is_zero_approx():
		seg_fwd = Vector3.FORWARD
	var dist := float(route_distances[cp_idx]) if cp_idx < route_distances.size() else 0.0
	return {
		"sector_index": target_sector,
		"is_stage_start": cp_idx == 0,
		"route_index": cp_idx,
		"route_distance_m": dist,
		"position": points[cp_idx],
		"forward": seg_fwd,
	}


func sector_rescue_bounds(sector_index: int = -1) -> Dictionary:
	var target_sector := pending_sector_index() if sector_index < 0 else sector_index
	if points.size() < 2:
		return {
			"sector_index": target_sector,
			"min_index": 0,
			"max_index": 0,
			"min_distance_m": 0.0,
			"max_distance_m": 0.0,
		}
	var start_anchor := sector_start_anchor(target_sector)
	var min_index := clampi(int(start_anchor.get("route_index", 0)), 0, maxi(0, points.size() - 2))
	var min_distance_m := float(start_anchor.get("route_distance_m", 0.0))
	var max_distance_m := min_distance_m
	var max_index := min_index
	if not timing_gates.is_empty():
		var next_gate: Dictionary = timing_gates[clampi(target_sector, 0, timing_gates.size() - 1)]
		var fallback_end := float(route_distances[-1]) if not route_distances.is_empty() else min_distance_m
		var gate_dist := float(next_gate.get("route_distance_m", fallback_end))
		var gate_limit_m := maxf(min_distance_m, gate_dist - RESCUE_GATE_BACKOFF_M)
		var progress_limit_m := maxf(min_distance_m, route_progress_m)
		max_distance_m = minf(gate_limit_m, progress_limit_m)
		for i in range(min_index, points.size() - 1):
			if i < route_distances.size() and float(route_distances[i]) <= max_distance_m + 0.001:
				max_index = i
			else:
				break
	else:
		var end_cp := points.size() - 1
		if not sector_indices.is_empty():
			end_cp = clampi(int(sector_indices[clampi(target_sector, 0, sector_indices.size() - 1)]), min_index, points.size() - 1)
		max_index = clampi(mini(maxi(min_index, end_cp - 1), maxi(min_index, next_checkpoint - 1)), min_index, maxi(min_index, points.size() - 2))
		max_distance_m = float(route_distances[max_index]) if max_index < route_distances.size() else min_distance_m
	return {
		"sector_index": target_sector,
		"min_index": min_index,
		"max_index": max_index,
		"min_distance_m": min_distance_m,
		"max_distance_m": max_distance_m,
	}


func reset_progress_to_route_point(segment_index: int, distance_m: float, world_position: Vector3) -> void:
	position = world_position
	previous_position = world_position
	if points.size() < 2:
		return
	var seg := clampi(segment_index, 0, maxi(0, points.size() - 2))
	route_segment = seg
	var seg_dist := float(route_distances[seg]) if seg < route_distances.size() else 0.0
	route_progress_m = maxf(0.0, distance_m if is_finite(distance_m) else seg_dist)
	next_checkpoint = mini(seg + 1, points.size())
	var kept: Array = []
	for entry in checkpoint_times:
		if entry is Dictionary and int((entry as Dictionary).get("index", 0)) <= seg:
			kept.append(entry)
	checkpoint_times = kept


func reset_progress_to_sector_start(sector_index: int, world_position: Vector3) -> void:
	position = world_position
	previous_position = world_position
	if points.size() < 2:
		return
	if sector_index <= 0:
		route_segment = 0
		route_progress_m = 0.0
		next_checkpoint = 1
		checkpoint_times.clear()
		return
	var anchor := sector_start_anchor(sector_index)
	var start_idx := clampi(int(anchor.get("route_index", 0)), 0, maxi(0, points.size() - 2))
	route_segment = start_idx
	var fallback_dist := float(route_distances[start_idx]) if start_idx < route_distances.size() else 0.0
	route_progress_m = float(anchor.get("route_distance_m", fallback_dist))
	next_checkpoint = mini(start_idx + 1, points.size())
	var kept: Array = []
	for entry in checkpoint_times:
		if entry is Dictionary and int((entry as Dictionary).get("index", 0)) <= start_idx:
			kept.append(entry)
	checkpoint_times = kept
