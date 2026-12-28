extends Node3D
## Dense, deterministic roadside grass decoration built once per stage.
##
## Placement is a random point process, not a grid: candidates are drawn at a
## random arc length along the racing line and a random lateral offset, so no
## two rows line up and no visible lattice forms. Three filters shape it into
## something that reads as natural ground cover:
##
## - a low-frequency density field, so tufts clump into patches and leave gaps
##   instead of filling the band at a constant rate;
## - a minimum spacing, so cards never stack on top of each other;
## - one vertical ray against the stage trimesh, accepting only colliders
##   grouped "Grass" that are clear of the road.
##
## The instance budget is driven by arc length, so the density is the same on
## any stage. Everything is bucketed per sector and variant into
## MultiMeshInstance3D, so the whole stage costs one draw call per visible
## sector per variant.

## The source pack ships five grass types over two atlases. Four are used: the
## dry and aged shorts plus both tall types. short_fresh stays exported in the
## pack but is not scattered, so the verge reads dry rather than lush green.
const VARIANTS: Array[PackedScene] = [
	preload("res://assets/rally/grass/short_aged.glb"),
	preload("res://assets/rally/grass/short_dry.glb"),
	preload("res://assets/rally/grass/tall.glb"),
	preload("res://assets/rally/grass/tall_high.glb"),
]

## Lateral distance from the racing line, in metres. The road half-width is
## ~3 m, so anything closer is rejected by the collision test anyway; the list
## is denser near the verge, where the driver actually looks.
const OFFSETS := [2.5, 3.6, 4.8, 6.0, 7.4, 9.0, 10.6, 12.4, 14.4, 17.0, 20.0, 23.5]

## Tufts per metre of stage. The total budget is this times the route length,
## which keeps density identical across stages instead of scaling with length.
const TUFTS_PER_METRE := 3.36
## Hard ceiling on candidates as a multiple of the budget, so a stage whose
## terrain is mostly road or dirt cannot spin here.
const MAX_ATTEMPT_FACTOR := 6.0

## Wavelength of the coarse density field. Around 20-25 m gives patches that
## are readable from a car without turning into a checkerboard.
const NOISE_WAVELENGTH_M := 24.0
## Fraction of the budget that survives in the sparsest part of the field.
## Higher values flatten the field; lower values open bare gaps.
const DENSITY_FLOOR := 0.2
## Resolution of the arc-length table used to place candidates in O(1).
const ARC_TABLE_STEP := 1.0

## Vertical scale range per variant (index matches VARIANTS). The source meshes
## are 0.24 / 0.25 / 0.50 / 1.00 m tall: field-accurate but invisible from a
## car, so each range lifts them into a common 0.5-1.5 m band without letting
## the tall types swamp the verge.
const VARIANT_SCALE := [
	Vector2(1.8, 3.6),
	Vector2(1.8, 3.6),
	Vector2(1.3, 2.6),
	Vector2(0.80, 1.65),
]
## Selection weight per variant (index matches VARIANTS). Weights are relative
## and sum to 100 here: 20 aged / 30 dry / 10 tall low / 40 tall high.
const VARIANT_WEIGHT := [32.0, 38.0, 18.0, 12.0]
const MAX_TILT_DEGREES := 5.0

const SECTOR_LENGTH := 96.0
const TERRAIN_CLEARANCE := 0.02
const RAY_ORIGIN_LIFT := 8.0
const RAY_REACH_BELOW := 7.0
const MIN_SURFACE_UP := 0.72

## Must match RallyStageVisualMaterialAdjuster so scattered grass is shaded
## exactly like the baked stage foliage (per-vertex, unlit backfaces, no
## specular). A higher threshold than the rest of the stage erodes thin blades
## and dissolves the tufts with distance.
const ALPHA_SCISSOR_THRESHOLD := 0.38
const BACKLIGHT_COLOR := Color(0.65, 0.65, 0.65)
const ICHU_CELL_M := 24.0
const ICHU_PRELOAD_M := 82.0
const ICHU_UNLOAD_M := 90.0
const ICHU_VISIBLE_RANGE_M := 70.0
const ICHU_CORRIDOR_MARGIN_S := 1.4
const ICHU_CORRIDOR_MAX_M := 140.0
const ICHU_CORRIDOR_STEP_M := 12.0
const ICHU_CORRIDOR_LATERAL_M := 36.0
const ICHU_STREAM_BUDGET_US := 200
const ICHU_SHADER := preload("res://shaders/props/psx_ichu_cutout.gdshader")
const ADDON_GRASS_SHADER := preload("res://shaders/props/stylized_ichu.gdshader")
const ADDON_GRASS_PALETTE := preload("res://assets/rally/cdi_stage1/vegetacion/stylized_grass/ichu_palette.png")
const ADDON_GRASS_SCENES := [
	preload("res://assets/rally/cdi_stage1/vegetacion/stylized_grass/grass.glb"),
	preload("res://assets/rally/cdi_stage1/vegetacion/stylized_grass/grass2.glb"),
]

var use_rust_backend := true
var aged_only := false
var custom_variants: Array[PackedScene] = []
var custom_variant_weights: Array[float] = []
var custom_variant_scales: Array[Vector2] = []
var snowy_variants: Array[PackedScene] = []
var use_standard_variant_profile := false
var density_scale := 1.0
var infill_density_scale := 0.0
var addon_grass_share := 0.0
var density_floor := DENSITY_FLOOR
var instance_scale := 1.0
var outer_offset_scale := 1.0
var side_bias_strength := 0.0
var extra_height_variation_m := 0.0
var ground_group: StringName = &""
var grass_gis: Callable
var snow_coverage: Callable
var parking_covers: Callable
var collidable_bushes := false
var cluster_scatter := false
var min_spacing_m := 0.0
var variant_group_size := 1
var custom_offsets: Array[float] = []
var variant_no_repeat_radius_m := 0.0
var face_camera := false
var fog_enabled := true
var outline_bush_cards := false
var visual_range_m := 0.0
var world_tint_strength := 0.0
var world_tint_seed := Vector2.ZERO
var use_precomputed_world_tint := true
var merge_addon_palette_batches := true
var reserved_points: Array[Vector3] = []
var sector_stream: RallyVisualSectorStream
var vegetation_player: Node3D
var initial_stream_position := Vector3.INF
var prediction_velocity_override_enabled: bool = false
var prediction_velocity_override := Vector3.ZERO
var ichu_stream_budget_us: int = ICHU_STREAM_BUDGET_US

var _ichu_cells: Dictionary = {}
var _ichu_prepared: Dictionary = {}
var _ichu_active: Dictionary = {}
var _ichu_entries: Array[Dictionary] = []
var _ichu_instance_normals := {} # Vector2i -> Vector3 (temporary during build)
var _ichu_pool_root: Node3D = null
var _ichu_pool: Array[MultiMeshInstance3D] = []
var _ichu_stage_generation: int = 0
var _ichu_last_stream_xz := Vector2.INF
var _ichu_last_player_xz := Vector2.INF
var _ichu_cell_counts: Dictionary = {}
var _ichu_active_instances: int = 0
var _ichu_route_points: Array[Vector3] = []
var _ichu_route_cumulative := PackedFloat64Array()
var _ichu_route_cursor: int = 0
var _ichu_pending_activations: Array[Dictionary] = []
var _ichu_pending_unloads: Array[Vector2i] = []
var _ichu_corridor_keep: Dictionary = {}
var perf_telemetry_enabled: bool = false
var _perf_frame: Dictionary = {}

var _sample_position := Vector3.ZERO
var _sample_base := Vector3.ZERO
var _sample_sector := 0


func _ready() -> void:
	set_process(false)


func set_active_route(points: Array[Vector3]) -> void:
	_ichu_route_points.assign(points)
	_ichu_route_cumulative = _cumulative_lengths(_ichu_route_points) if _ichu_route_points.size() >= 2 else PackedFloat64Array()
	_ichu_route_cursor = 0


func set_prediction_velocity_override(enabled: bool, velocity: Vector3 = Vector3.ZERO) -> void:
	prediction_velocity_override_enabled = enabled
	prediction_velocity_override = velocity


func sync_to_position(world_pos: Vector3) -> void:
	var player_xz := Vector2(world_pos.x, world_pos.z)
	for entry in _ichu_entries:
		var material := entry["material"] as ShaderMaterial
		material.set_shader_parameter("player_xz", player_xz)
		if material.next_pass is ShaderMaterial:
			(material.next_pass as ShaderMaterial).set_shader_parameter("player_xz", player_xz)
	if collidable_bushes or _ichu_prepared.is_empty():
		return
	_ichu_last_stream_xz = Vector2.INF
	_ichu_last_player_xz = player_xz
	_ichu_route_cursor = 0
	_ichu_pending_activations.clear()
	_ichu_pending_unloads.clear()
	_rebuild_stream_plan(player_xz, Vector2.ZERO)
	# Immediately satisfy all urgent + immediate cells on start/recovery/teleport.
	_drain_stream_queues(player_xz, 0, true)


func is_ichu_cell_active(cell: Vector2i) -> bool:
	return _ichu_active.has(cell)


func get_active_ichu_cells() -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	for cell: Vector2i in _ichu_active.keys():
		cells.append(cell)
	return cells


func get_ichu_cell_batches(cell: Vector2i) -> Array[MultiMeshInstance3D]:
	var out: Array[MultiMeshInstance3D] = []
	if _ichu_active.has(cell):
		for batch in (_ichu_active[cell] as Array):
			out.append(batch as MultiMeshInstance3D)
	return out


func get_ichu_source_buffer(cell: Vector2i, slot: int) -> PackedFloat32Array:
	if _ichu_cells.has(cell) and (_ichu_cells[cell] as Dictionary).has(slot):
		return _ichu_cells[cell][slot] as PackedFloat32Array
	return PackedFloat32Array()


func get_ichu_pool_stats() -> Dictionary:
	return {
		"generation": _ichu_stage_generation,
		"pool_free": _ichu_pool.size(),
		"pool_total": _ichu_pool_root.get_child_count() if is_instance_valid(_ichu_pool_root) else 0,
		"active_cells": _ichu_active.size(),
		"prepared_cells": _ichu_prepared.size(),
	}


func _resolve_velocity_xz(player_xz: Vector2, delta: float) -> Vector2:
	if prediction_velocity_override_enabled:
		return Vector2(prediction_velocity_override.x, prediction_velocity_override.z)
	if vegetation_player is RigidBody3D:
		var lv := (vegetation_player as RigidBody3D).linear_velocity
		return Vector2(lv.x, lv.z)
	if _ichu_last_player_xz != Vector2.INF and delta > 0.0001:
		return (player_xz - _ichu_last_player_xz) / delta
	return Vector2.ZERO


func _project_onto_route(player_xz: Vector2) -> Dictionary:
	var n := _ichu_route_points.size()
	if n < 2 or _ichu_route_cumulative.size() != n:
		return {"valid": false}
	var best_seg := _ichu_route_cursor
	var best_t := 0.0
	var best_d2 := INF
	var lo := maxi(0, _ichu_route_cursor - 24)
	var hi := mini(n - 2, _ichu_route_cursor + 24)
	for i in range(lo, hi + 1):
		var a := Vector2(_ichu_route_points[i].x, _ichu_route_points[i].z)
		var b := Vector2(_ichu_route_points[i + 1].x, _ichu_route_points[i + 1].z)
		var ab := b - a
		var len2 := ab.length_squared()
		var t := clampf((player_xz - a).dot(ab) / len2, 0.0, 1.0) if len2 > 1e-6 else 0.0
		var d2 := player_xz.distance_squared_to(a + ab * t)
		if d2 < best_d2:
			best_d2 = d2
			best_seg = i
			best_t = t
	if best_d2 > 1600.0: # > 40 m -> fallback full scan (recovery/teleport/hairpin jump)
		for i in range(0, n - 1):
			var a := Vector2(_ichu_route_points[i].x, _ichu_route_points[i].z)
			var b := Vector2(_ichu_route_points[i + 1].x, _ichu_route_points[i + 1].z)
			var ab := b - a
			var len2 := ab.length_squared()
			var t := clampf((player_xz - a).dot(ab) / len2, 0.0, 1.0) if len2 > 1e-6 else 0.0
			var d2 := player_xz.distance_squared_to(a + ab * t)
			if d2 < best_d2:
				best_d2 = d2
				best_seg = i
				best_t = t
	_ichu_route_cursor = best_seg
	var station_m := lerpf(float(_ichu_route_cumulative[best_seg]), float(_ichu_route_cumulative[best_seg + 1]), best_t)
	var seg_vec := _ichu_route_points[best_seg + 1] - _ichu_route_points[best_seg]
	var tangent := Vector2(seg_vec.x, seg_vec.z)
	if tangent.length_squared() > 1e-6:
		tangent = tangent.normalized()
	else:
		tangent = Vector2.RIGHT
	return {"valid": true, "station_m": station_m, "tangent": tangent, "total_m": float(_ichu_route_cumulative[n - 1])}


func _sample_route_xz(station_m: float) -> Vector2:
	var n := _ichu_route_points.size()
	var total := float(_ichu_route_cumulative[n - 1])
	var s := clampf(station_m, 0.0, total)
	var idx := clampi(_ichu_route_cumulative.bsearch(s) - 1, 0, n - 2)
	var seg_len := maxf(0.0001, float(_ichu_route_cumulative[idx + 1] - _ichu_route_cumulative[idx]))
	var t := clampf((s - float(_ichu_route_cumulative[idx])) / seg_len, 0.0, 1.0)
	var p := _ichu_route_points[idx].lerp(_ichu_route_points[idx + 1], t)
	return Vector2(p.x, p.z)


func _rebuild_stream_plan(player_xz: Vector2, velocity_xz: Vector2) -> void:
	_ichu_last_stream_xz = player_xz
	_ichu_pending_activations.clear()
	_ichu_pending_unloads.clear()
	_ichu_corridor_keep.clear()

	var speed := velocity_xz.length()
	var desired := {}
	var preload_sq := ICHU_PRELOAD_M * ICHU_PRELOAD_M
	var visible_sq := ICHU_VISIBLE_RANGE_M * ICHU_VISIBLE_RANGE_M
	var unload_sq := ICHU_UNLOAD_M * ICHU_UNLOAD_M

	# 1. Immediate protection disc (82 m).
	var extent := Vector2.ONE * ICHU_PRELOAD_M
	var first := _ichu_cell(player_xz - extent)
	var last := _ichu_cell(player_xz + extent)
	for z in range(first.y, last.y + 1):
		for x in range(first.x, last.x + 1):
			var cell := Vector2i(x, z)
			if not _ichu_prepared.has(cell):
				continue
			var d2 := _ichu_cell_distance_squared(cell, player_xz)
			if d2 <= preload_sq:
				var d := sqrt(d2)
				var tier := 0 if d2 <= visible_sq else 1
				var prio := d if tier == 0 else (1000.0 + d)
				desired[cell] = {"cell": cell, "tier": tier, "priority": prio, "dist_sq": d2}

	# 2. Route-following lookahead corridor (70 m + speed * 1.4 s, capped at 140 m).
	var proj := _project_onto_route(player_xz)
	if bool(proj.get("valid", false)):
		var station_m: float = proj["station_m"]
		var total_m: float = proj["total_m"]
		var tangent: Vector2 = proj["tangent"]
		var signed_speed := velocity_xz.dot(tangent)
		var dir := 1.0 if signed_speed >= -1.0 else -1.0
		var along_speed := maxf(absf(signed_speed), speed * 0.5)
		var lookahead_m := clampf(ICHU_VISIBLE_RANGE_M + along_speed * ICHU_CORRIDOR_MARGIN_S, ICHU_VISIBLE_RANGE_M, ICHU_CORRIDOR_MAX_M)
		var steps := maxi(1, ceili(lookahead_m / ICHU_CORRIDOR_STEP_M))
		var lat_extent := Vector2.ONE * ICHU_CORRIDOR_LATERAL_M
		var lat_sq := ICHU_CORRIDOR_LATERAL_M * ICHU_CORRIDOR_LATERAL_M
		for step_i in range(1, steps + 1):
			var frac := float(step_i) / float(steps)
			var target_s := clampf(station_m + dir * lookahead_m * frac, 0.0, total_m)
			var sample_xz := _sample_route_xz(target_s)
			var c_first := _ichu_cell(sample_xz - lat_extent)
			var c_last := _ichu_cell(sample_xz + lat_extent)
			for z in range(c_first.y, c_last.y + 1):
				for x in range(c_first.x, c_last.x + 1):
					var cell := Vector2i(x, z)
					if not _ichu_prepared.has(cell):
						continue
					if _ichu_cell_distance_squared(cell, sample_xz) > lat_sq:
						continue
					_ichu_corridor_keep[cell] = true
					if not desired.has(cell):
						var d2 := _ichu_cell_distance_squared(cell, player_xz)
						var d := sqrt(d2)
						var t_to_vis := maxf(0.0, (d - ICHU_VISIBLE_RANGE_M) / maxf(along_speed, 1.0))
						desired[cell] = {"cell": cell, "tier": 2, "priority": 2000.0 + t_to_vis * 100.0, "dist_sq": d2}

	# Queue missing desired cells sorted by urgency / time-to-visible.
	for item: Dictionary in desired.values():
		if not _ichu_active.has(item["cell"]):
			_ichu_pending_activations.append(item)
	_ichu_pending_activations.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["priority"]) < float(b["priority"]))

	# Queue unloads for cells beyond 90 m AND outside the active corridor.
	for cell: Vector2i in _ichu_active.keys():
		if _ichu_corridor_keep.has(cell):
			continue
		if _ichu_cell_distance_squared(cell, player_xz) > unload_sq:
			_ichu_pending_unloads.append(cell)


func _activate_ichu_cell(cell: Vector2i) -> Dictionary:
	var prepared_slots: Dictionary = _ichu_prepared[cell]
	var active_batches: Array[MultiMeshInstance3D] = []
	var pool_expansions := 0
	var pool_reuses := 0
	for slot: int in prepared_slots:
		var rec: Dictionary = prepared_slots[slot]
		var batch: MultiMeshInstance3D
		if _ichu_pool.is_empty():
			batch = _allocate_pooled_batch()
			pool_expansions += 1
		else:
			batch = _ichu_pool.pop_back()
			pool_reuses += 1
		batch.visible = false
		batch.multimesh = rec["multimesh"]
		batch.material_override = rec["material"]
		batch.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		batch.set_meta("ichu_cell", cell)
		batch.set_meta("ichu_slot", slot)
		batch.visible = true
		active_batches.append(batch)
	_ichu_active[cell] = active_batches
	_ichu_active_instances += int(_ichu_cell_counts.get(cell, 0))
	return {"batches": active_batches.size(), "expansions": pool_expansions, "reuses": pool_reuses}


func _deactivate_ichu_cell(cell: Vector2i) -> int:
	if not _ichu_active.has(cell):
		return 0
	var active_batches: Array = _ichu_active[cell]
	var count := active_batches.size()
	for batch_var in active_batches:
		var batch := batch_var as MultiMeshInstance3D
		if is_instance_valid(batch):
			batch.visible = false
			batch.multimesh = null
			batch.material_override = null
			if batch.has_meta("ichu_cell"):
				batch.remove_meta("ichu_cell")
			if batch.has_meta("ichu_slot"):
				batch.remove_meta("ichu_slot")
			_ichu_pool.append(batch)
	_ichu_active.erase(cell)
	_ichu_active_instances -= int(_ichu_cell_counts.get(cell, 0))
	return count


func _drain_stream_queues(player_xz: Vector2, budget_us: int, drain_all: bool) -> Dictionary:
	var start_us := Time.get_ticks_usec()
	var cells_loaded := 0
	var cells_unloaded := 0
	var batches_activated := 0
	var pool_expansions := 0
	var pool_reuses := 0
	var visible_unprepared := 0
	var load_us := 0
	var unload_us := 0
	var visible_sq := ICHU_VISIBLE_RANGE_M * ICHU_VISIBLE_RANGE_M

	var load_t0 := Time.get_ticks_usec()
	while not _ichu_pending_activations.is_empty():
		var next_item: Dictionary = _ichu_pending_activations[0]
		var cell: Vector2i = next_item["cell"]
		var is_urgent := int(next_item["tier"]) == 0 or _ichu_cell_distance_squared(cell, player_xz) <= visible_sq
		if not drain_all and not is_urgent and budget_us > 0 and (Time.get_ticks_usec() - start_us) >= budget_us:
			break
		_ichu_pending_activations.remove_at(0)
		if _ichu_active.has(cell) or not _ichu_prepared.has(cell):
			continue
		if is_urgent:
			visible_unprepared += 1
		var res := _activate_ichu_cell(cell)
		cells_loaded += 1
		batches_activated += int(res["batches"])
		pool_expansions += int(res["expansions"])
		pool_reuses += int(res["reuses"])
	load_us = Time.get_ticks_usec() - load_t0

	var unload_t0 := Time.get_ticks_usec()
	while not _ichu_pending_unloads.is_empty():
		if not drain_all and budget_us > 0 and (Time.get_ticks_usec() - start_us) >= budget_us:
			break
		var cell: Vector2i = _ichu_pending_unloads.pop_back()
		if _ichu_active.has(cell) and not _ichu_corridor_keep.has(cell):
			if _ichu_cell_distance_squared(cell, player_xz) > ICHU_UNLOAD_M * ICHU_UNLOAD_M:
				_deactivate_ichu_cell(cell)
				cells_unloaded += 1
	unload_us = Time.get_ticks_usec() - unload_t0

	return {
		"cells_loaded": cells_loaded,
		"cells_unloaded": cells_unloaded,
		"batches_activated": batches_activated,
		"pool_expansions": pool_expansions,
		"pool_reuses": pool_reuses,
		"visible_unprepared": visible_unprepared,
		"load_us": load_us,
		"unload_us": unload_us,
	}


func _process(delta: float) -> void:
	if not is_instance_valid(vegetation_player):
		return
	var t0 := Time.get_ticks_usec() if perf_telemetry_enabled else 0
	var position := vegetation_player.global_position
	var player_xz := Vector2(position.x, position.z)
	for entry in _ichu_entries:
		var material := entry["material"] as ShaderMaterial
		material.set_shader_parameter("player_xz", player_xz)
		if material.next_pass is ShaderMaterial:
			(material.next_pass as ShaderMaterial).set_shader_parameter("player_xz", player_xz)
	var t_uniform := Time.get_ticks_usec() if perf_telemetry_enabled else 0
	if collidable_bushes:
		# The shader hides cards while the terrain stream owns their colliders.
		if perf_telemetry_enabled:
			_record_perf_frame(t_uniform - t0, t_uniform - t0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
		return
	var velocity_xz := _resolve_velocity_xz(player_xz, delta)
	_ichu_last_player_xz = player_xz
	if _ichu_last_stream_xz.distance_squared_to(player_xz) >= 16.0:
		_rebuild_stream_plan(player_xz, velocity_xz)
	if _ichu_pending_activations.is_empty() and _ichu_pending_unloads.is_empty():
		if perf_telemetry_enabled:
			_record_perf_frame(Time.get_ticks_usec() - t0, t_uniform - t0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
		return
	var res := _drain_stream_queues(player_xz, ichu_stream_budget_us, false)
	if perf_telemetry_enabled:
		var t_end := Time.get_ticks_usec()
		_record_perf_frame(
			t_end - t0,
			t_uniform - t0,
			int(res["unload_us"]),
			int(res["load_us"]),
			int(res["cells_loaded"]),
			int(res["cells_unloaded"]),
			int(res["batches_activated"]),
			0, # Zero GPU buffer uploads on hot activation (pre-prepared MultiMesh resources).
			int(res["pool_expansions"]),
			int(res["pool_reuses"]),
			int(res["visible_unprepared"]),
		)


func _record_perf_frame(
	total_us: int,
	uniform_us: int,
	unload_us: int,
	load_us: int,
	cells_loaded: int,
	cells_unloaded: int,
	batches_created: int,
	bytes_uploaded: int,
	pool_expansions: int = 0,
	pool_reuses: int = 0,
	visible_unprepared: int = 0,
) -> void:
	if _perf_frame.is_empty():
		_perf_frame = {
			"process_total_us": 0,
			"uniform_update_us": 0,
			"unload_us": 0,
			"load_us": 0,
			"cells_loaded": 0,
			"cells_unloaded": 0,
			"batches_created": 0,
			"bytes_uploaded": 0,
			"pool_expansions": 0,
			"pool_reuses": 0,
			"visible_unprepared": 0,
			"active_cells": 0,
			"cached_cells": 0,
			"active_instances": 0,
		}
	_perf_frame["process_total_us"] = int(_perf_frame["process_total_us"]) + total_us
	_perf_frame["uniform_update_us"] = int(_perf_frame["uniform_update_us"]) + uniform_us
	_perf_frame["unload_us"] = int(_perf_frame["unload_us"]) + unload_us
	_perf_frame["load_us"] = int(_perf_frame["load_us"]) + load_us
	_perf_frame["cells_loaded"] = int(_perf_frame["cells_loaded"]) + cells_loaded
	_perf_frame["cells_unloaded"] = int(_perf_frame["cells_unloaded"]) + cells_unloaded
	_perf_frame["batches_created"] = int(_perf_frame["batches_created"]) + batches_created
	_perf_frame["bytes_uploaded"] = int(_perf_frame["bytes_uploaded"]) + bytes_uploaded
	_perf_frame["pool_expansions"] = int(_perf_frame["pool_expansions"]) + pool_expansions
	_perf_frame["pool_reuses"] = int(_perf_frame["pool_reuses"]) + pool_reuses
	_perf_frame["visible_unprepared"] = int(_perf_frame["visible_unprepared"]) + visible_unprepared
	_perf_frame["active_cells"] = _ichu_active.size()
	_perf_frame["cached_cells"] = _ichu_cells.size()
	_perf_frame["active_instances"] = _ichu_active_instances


func consume_perf_frame() -> Dictionary:
	var out := _perf_frame
	_perf_frame = {}
	return out


func get_population_summary() -> Dictionary:
	var billboard_count := 0
	var addon_count := 0
	var total_bytes := 0
	for variants: Dictionary in _ichu_cells.values():
		for slot: int in variants:
			var buf: PackedFloat32Array = variants[slot]
			total_bytes += buf.size() * 4
			var count := buf.size() / 12
			var entry: Dictionary = _ichu_entries[slot]
			if bool(entry.get("billboard", face_camera)):
				billboard_count += count
			else:
				addon_count += count
	return {
		"cached_cells": _ichu_cells.size(),
		"active_cells": _ichu_active.size(),
		"active_instances": _ichu_active_instances,
		"total_instances": billboard_count + addon_count,
		"billboard_instances": billboard_count,
		"addon_instances": addon_count,
		"buffer_bytes": total_bytes,
	}


func _ichu_cell(world_xz: Vector2) -> Vector2i:
	return Vector2i((world_xz / ICHU_CELL_M).floor())


func _ichu_cell_distance_squared(cell: Vector2i, world_xz: Vector2) -> float:
	var corner := Vector2(cell) * ICHU_CELL_M
	return world_xz.distance_squared_to(world_xz.clamp(corner, corner + Vector2.ONE * ICHU_CELL_M))


func _cache_ichu_buffer(slot: int, buffer: PackedFloat32Array) -> void:
	for offset in range(0, buffer.size(), 12):
		var origin := Vector3(buffer[offset + 3], buffer[offset + 7], buffer[offset + 11])
		var world := to_global(origin)
		var cell := _ichu_cell(Vector2(world.x, world.z))
		if not _ichu_cells.has(cell):
			_ichu_cells[cell] = {}
		var variants: Dictionary = _ichu_cells[cell]
		if not variants.has(slot):
			variants[slot] = [] as Array[float]
		var packed: Array[float] = variants[slot]
		for component in range(offset, offset + 12):
			packed.append(buffer[component])


func _ichu_billboard_bounds(mesh: Mesh, buffer: PackedFloat32Array) -> AABB:
	var mesh_bounds := mesh.get_aabb()
	var radius := mesh_bounds.get_center().length() + mesh_bounds.size.length() * 0.5
	var bounds := AABB()
	for offset in range(0, buffer.size(), 12):
		var origin := Vector3(buffer[offset + 3], buffer[offset + 7], buffer[offset + 11])
		var x := Vector3(buffer[offset], buffer[offset + 4], buffer[offset + 8])
		var y := Vector3(buffer[offset + 1], buffer[offset + 5], buffer[offset + 9])
		var z := Vector3(buffer[offset + 2], buffer[offset + 6], buffer[offset + 10])
		var extent := Vector3.ONE * radius * maxf(x.length(), maxf(y.length(), z.length()))
		var tuft_bounds := AABB(origin - extent, extent * 2.0)
		bounds = tuft_bounds if offset == 0 else bounds.merge(tuft_bounds)
	return bounds


func _ichu_mesh_bounds(mesh: Mesh, buffer: PackedFloat32Array, mesh_base_y: float) -> AABB:
	var mesh_bounds := mesh.get_aabb()
	mesh_bounds.position.y -= mesh_base_y
	var corners: Array[Vector3] = []
	for i in 8:
		corners.append(mesh_bounds.get_endpoint(i))
	var bounds := AABB()
	var first := true
	for offset in range(0, buffer.size(), 12):
		var basis := Basis(
			Vector3(buffer[offset], buffer[offset + 4], buffer[offset + 8]),
			Vector3(buffer[offset + 1], buffer[offset + 5], buffer[offset + 9]),
			Vector3(buffer[offset + 2], buffer[offset + 6], buffer[offset + 10]),
		)
		var origin := Vector3(buffer[offset + 3], buffer[offset + 7], buffer[offset + 11])
		for c in corners:
			var pt := origin + basis * c
			if first:
				bounds = AABB(pt, Vector3.ZERO)
				first = false
			else:
				bounds = bounds.expand(pt)
	return bounds


func _allocate_pooled_batch() -> MultiMeshInstance3D:
	if not is_instance_valid(_ichu_pool_root):
		_ichu_pool_root = Node3D.new()
		_ichu_pool_root.name = "IchuPool"
		add_child(_ichu_pool_root)
	var batch := MultiMeshInstance3D.new()
	batch.visible = false
	batch.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if visual_range_m > 0.0:
		batch.visibility_range_end = visual_range_m
		batch.visibility_range_end_margin = 24.0
	_ichu_pool_root.add_child(batch)
	return batch


func _estimate_ichu_pool_capacity(route: Array[Vector3]) -> int:
	if _ichu_prepared.is_empty():
		return 0
	var max_batches := 0
	var radius := ICHU_UNLOAD_M + 24.0
	var radius_sq := radius * radius
	var extent := Vector2.ONE * radius
	var sampled := 0.0
	for i in range(route.size()):
		if i > 0:
			sampled += route[i - 1].distance_to(route[i])
			if sampled < 12.0 and i < route.size() - 1:
				continue
			sampled = 0.0
		var xz := Vector2(route[i].x, route[i].z)
		var first := _ichu_cell(xz - extent)
		var last := _ichu_cell(xz + extent)
		var count := 0
		for z in range(first.y, last.y + 1):
			for x in range(first.x, last.x + 1):
				var cell := Vector2i(x, z)
				if _ichu_prepared.has(cell) and _ichu_cell_distance_squared(cell, xz) <= radius_sq:
					count += (_ichu_prepared[cell] as Dictionary).size()
		max_batches = maxi(max_batches, count)
	return maxi(64, max_batches + 16)


func _mix_addon_grass(entries: Array[Dictionary]) -> void:
	var meshes: Array[Mesh] = []
	for scene: PackedScene in ADDON_GRASS_SCENES:
		var root := scene.instantiate()
		var visual := root as MeshInstance3D
		if visual == null:
			visual = root.find_children("*", "MeshInstance3D", true, false).front() as MeshInstance3D
		meshes.append(visual.mesh)
		root.free()

	var scale_ratios := PackedFloat32Array()
	for entry in entries:
		var variant: int = entry["variant"]
		var mesh := meshes[variant % meshes.size()]
		var bounds := mesh.get_aabb()
		var material := ShaderMaterial.new()
		material.shader = ADDON_GRASS_SHADER
		ObjectMaterial.apply_verge_projection(material)
		material.set_shader_parameter("ichu_palette", ADDON_GRASS_PALETTE)
		if sector_stream != null:
			material.set_shader_parameter("tint", sector_stream.environment_tint("grass_tint"))
		material.set_shader_parameter("palette_row", (float(variant) + 0.5) / 4.0)
		material.set_shader_parameter("mesh_base_y", bounds.position.y)
		material.set_shader_parameter("world_tint_strength", world_tint_strength)
		material.set_shader_parameter("world_tint_seed", world_tint_seed)
		material.set_shader_parameter("backlight_tint", BACKLIGHT_COLOR)
		_ichu_entries.append({
			"mesh": mesh,
			"material": material,
			"billboard": false,
			"mesh_base_y": bounds.position.y,
			"addon_mesh_idx": variant % meshes.size(),
			"palette_row": (float(variant) + 0.5) / 4.0,
		})
		scale_ratios.append(float(entry["mesh_height"]) / bounds.size.y)

	# Rank existing positions before splitting the buffers so the mix keeps both
	# the exact stage-wide count and the scatter locations across cell reloads.
	var positions: Array[Vector3] = []
	for variants: Dictionary in _ichu_cells.values():
		for buffer: Array[float] in variants.values():
			for offset in range(0, buffer.size(), 12):
				positions.append(Vector3(buffer[offset + 3], buffer[offset + 7], buffer[offset + 11]))
	positions.sort_custom(func(a: Vector3, b: Vector3) -> bool: return hash(a) < hash(b))
	var addon_positions := {}
	var addon_count := roundi(positions.size() * addon_grass_share)
	for index in addon_count:
		addon_positions[positions[index]] = true
	for variants: Dictionary in _ichu_cells.values():
		for slot: int in variants.keys():
			var source: Array[float] = variants[slot]
			var original: Array[float] = []
			var addon: Array[float] = []
			for offset in range(0, source.size(), 12):
				var origin := Vector3(source[offset + 3], source[offset + 7], source[offset + 11])
				if addon_positions.has(origin):
					for component in 12:
						var scale := scale_ratios[slot] if component % 4 != 3 else 1.0
						addon.append(source[offset + component] * scale)
				else:
					for component in 12:
						original.append(source[offset + component])
			if original.is_empty():
				variants.erase(slot)
			else:
				variants[slot] = original
			if not addon.is_empty():
				variants[slot + entries.size()] = addon
	print("RALLY_GRASS_MIX billboard=", positions.size() - addon_count, " addon=", addon_count)


static func _fractf(x: float) -> float:
	return x - floorf(x)


static func _shader_hash12(px: float, py: float) -> float:
	var p3x := _fractf(px * 0.1031)
	var p3y := _fractf(py * 0.1031)
	var p3z := _fractf(px * 0.1031)
	var d := p3x * (p3y + 33.33) + p3y * (p3z + 33.33) + p3z * (p3x + 33.33)
	p3x += d
	p3y += d
	p3z += d
	return _fractf((p3x + p3y) * p3z)


static func _shader_simplex_noise2(px: float, py: float) -> float:
	const K1 := 0.36602540378
	const K2 := 0.21132486540
	var s := (px + py) * K1
	var ix := floorf(px + s)
	var iy := floorf(py + s)
	var t := (ix + iy) * K2
	var ax := px - ix + t
	var ay := py - iy + t
	var ox := 1.0 if ay <= ax else 0.0
	var oy := 1.0 - ox
	var bx := ax - ox + K2
	var by := ay - oy + K2
	var cx := ax - 1.0 + 2.0 * K2
	var cy := ay - 1.0 + 2.0 * K2
	var h0 := maxf(0.5 - (ax * ax + ay * ay), 0.0)
	var h1 := maxf(0.5 - (bx * bx + by * by), 0.0)
	var h2 := maxf(0.5 - (cx * cx + cy * cy), 0.0)
	var g0x := _shader_hash12(ix + 13.71, iy + 47.29) * 2.0 - 1.0
	var g0y := _shader_hash12(ix + 71.13, iy + 29.83) * 2.0 - 1.0
	var g1x := _shader_hash12(ix + ox + 13.71, iy + oy + 47.29) * 2.0 - 1.0
	var g1y := _shader_hash12(ix + ox + 71.13, iy + oy + 29.83) * 2.0 - 1.0
	var g2x := _shader_hash12(ix + 1.0 + 13.71, iy + 1.0 + 47.29) * 2.0 - 1.0
	var g2y := _shader_hash12(ix + 1.0 + 71.13, iy + 1.0 + 29.83) * 2.0 - 1.0
	var h0_4 := h0 * h0 * h0 * h0
	var h1_4 := h1 * h1 * h1 * h1
	var h2_4 := h2 * h2 * h2 * h2
	var n := h0_4 * (ax * g0x + ay * g0y) + h1_4 * (bx * g1x + by * g1y) + h2_4 * (cx * g2x + cy * g2y)
	return clampf(n * 70.0 * 0.5 + 0.5, 0.0, 1.0)


func _compute_world_tint(world_pos: Vector3, normal: Vector3 = Vector3.UP) -> Vector3:
	if world_tint_strength <= 0.001:
		return Vector3.ONE
	# Match Godot's `: source_color` sRGB -> linear uniform conversion in Vulkan Mobile.
	var golden_lin := Color(1.07, 1.01, 0.87).srgb_to_linear()
	var pale_lin := Color(1.04, 1.00, 0.91).srgb_to_linear()
	var olive_lin := Color(0.80, 0.91, 0.73).srgb_to_linear()
	var scorched_lin := Color(0.94, 0.82, 0.72).srgb_to_linear()
	var golden := Vector3(golden_lin.r, golden_lin.g, golden_lin.b)
	var pale := Vector3(pale_lin.r, pale_lin.g, pale_lin.b)
	var olive := Vector3(olive_lin.r, olive_lin.g, olive_lin.b)
	var scorched := Vector3(scorched_lin.r, scorched_lin.g, scorched_lin.b)

	var px := world_pos.x + world_tint_seed.x
	var pz := world_pos.z + world_tint_seed.y
	# GLSL column-major mat2: ROT1 = mat2(vec2(0.80, -0.60), vec2(0.60, 0.80))
	var r1px := 0.80 * px + 0.60 * pz
	var r1pz := -0.60 * px + 0.80 * pz
	var wx := (_shader_simplex_noise2(px * 0.0095 + 17.3, pz * 0.0095 + 41.9) - 0.5) * 44.0
	var wz := (_shader_simplex_noise2(r1px * 0.0095 + 63.1, r1pz * 0.0095 + 12.7) - 0.5) * 44.0
	var pwx := px + wx
	var pwz := pz + wz
	var r1pwx := 0.80 * pwx + 0.60 * pwz
	var r1pwz := -0.60 * pwx + 0.80 * pwz
	# GLSL column-major mat2: ROT2 = mat2(vec2(0.5403, -0.8415), vec2(0.8415, 0.5403))
	var r2pwx := 0.5403 * pwx + 0.8415 * pwz
	var r2pwz := -0.8415 * pwx + 0.5403 * pwz
	var macro_n := _shader_simplex_noise2(pwx * 0.0072, pwz * 0.0072) * 0.62 \
		+ _shader_simplex_noise2(r1pwx * 0.0155 + 29.4, r1pwz * 0.0155 + 11.2) * 0.38
	var meso_n := _shader_simplex_noise2(r2pwx * 0.026 + 91.7, r2pwz * 0.026 + 37.3) * 0.60 \
		+ _shader_simplex_noise2(r1pwx * 0.058 + 14.8, r1pwz * 0.058 + 57.6) * 0.40
	var tuft_n := _shader_simplex_noise2(px * 0.42 + 5.1, pz * 0.42 + 83.2)

	# Synchronize with underlying terrain GIS weights, slope flatness, and altitude.
	var gis_r := 0.0
	var gis_g := 0.0
	var gis_b := 0.0
	if grass_gis.is_valid():
		var gis: Color = grass_gis.call(world_pos)
		gis_r = clampf(gis.r, 0.0, 1.0)
		gis_g = clampf(gis.g, 0.0, 1.0)
		gis_b = clampf(gis.b, 0.0, 1.0)
	var flatness := smoothstep(0.76, 0.98, absf(normal.y))
	var alt_dry := smoothstep(60.0, 280.0, world_pos.y)

	var pale_w := clampf(gis_r * 0.48 + alt_dry * 0.32, 0.0, 0.65)
	var olive_w := clampf(
		smoothstep(0.30, 0.82, macro_n) * (0.38 + 0.34 * flatness)
		+ gis_g * 0.55
		- alt_dry * 0.22,
		0.0,
		0.85
	)
	var scorched_w := clampf(
		smoothstep(0.32, 0.84, meso_n) * 0.40
		+ (1.0 - flatness) * 0.22
		+ gis_b * 0.42,
		0.0,
		0.72
	)
	var patch_tint := golden.lerp(pale, pale_w)
	patch_tint = patch_tint.lerp(olive, olive_w)
	patch_tint = patch_tint.lerp(scorched, scorched_w)
	patch_tint *= lerpf(0.90, 1.09, tuft_n)
	return Vector3.ONE.lerp(patch_tint, world_tint_strength)


func _pack_ichu_render_buffer(source_12: PackedFloat32Array, palette_rows: PackedFloat32Array) -> PackedFloat32Array:
	var inst_count := source_12.size() / 12
	var out := PackedFloat32Array()
	out.resize(inst_count * 16)
	var has_rows := palette_rows.size() == inst_count
	for i in inst_count:
		var s := i * 12
		var d := i * 16
		for c in 12:
			out[d + c] = source_12[s + c]
		var world := to_global(Vector3(source_12[s + 3], source_12[s + 7], source_12[s + 11]))
		var nkey := Vector2i(roundi(world.x * 10.0), roundi(world.z * 10.0))
		var nrm: Vector3 = _ichu_instance_normals.get(nkey, Vector3.UP)
		var tint := _compute_world_tint(world, nrm)
		out[d + 12] = tint.x
		out[d + 13] = tint.y
		out[d + 14] = tint.z
		out[d + 15] = palette_rows[i] if has_rows else 0.0
	return out


func _start_vegetation_stream(route: Array[Vector3]) -> void:
	_ichu_cell_counts.clear()
	_ichu_prepared.clear()
	_ichu_active_instances = 0
	if _ichu_route_points.is_empty() and route.size() >= 2:
		set_active_route(route)

	var precompute_tint := use_precomputed_world_tint and world_tint_strength > 0.001
	var merge_addon := precompute_tint and merge_addon_palette_batches
	var merged_addon_materials := {}
	if precompute_tint:
		for entry in _ichu_entries:
			var sm := entry.get("material") as ShaderMaterial
			if sm != null:
				sm.set_shader_parameter("use_precomputed_world_tint", true)
				if merge_addon and entry.has("addon_mesh_idx"):
					var midx: int = int(entry["addon_mesh_idx"])
					if not merged_addon_materials.has(midx):
						sm.set_shader_parameter("use_instance_palette_row", true)
						merged_addon_materials[midx] = {
							"material": sm,
							"mesh": entry["mesh"],
							"mesh_base_y": float(entry.get("mesh_base_y", 0.0)),
						}

	for cell: Vector2i in _ichu_cells:
		var variants: Dictionary = _ichu_cells[cell]
		var prepared_slots: Dictionary = {}
		var addon_groups := {}
		var cell_total := 0
		for slot: int in variants:
			var packed := PackedFloat32Array(variants[slot])
			variants[slot] = packed
			var inst_count := packed.size() / 12
			cell_total += inst_count
			if inst_count <= 0:
				continue
			var entry: Dictionary = _ichu_entries[slot]
			var is_bb := bool(entry.get("billboard", face_camera))
			if not is_bb and merge_addon and entry.has("addon_mesh_idx"):
				var midx: int = int(entry["addon_mesh_idx"])
				if not addon_groups.has(midx):
					addon_groups[midx] = {
						"buf12": PackedFloat32Array(),
						"rows": PackedFloat32Array(),
						"slots": [] as Array[int],
					}
				var grp: Dictionary = addon_groups[midx]
				var grp_buf12: PackedFloat32Array = grp["buf12"]
				grp_buf12.append_array(packed)
				grp["buf12"] = grp_buf12
				var row_val := float(entry.get("palette_row", 0.125))
				var row_arr := PackedFloat32Array()
				row_arr.resize(inst_count)
				row_arr.fill(row_val)
				var grp_rows: PackedFloat32Array = grp["rows"]
				grp_rows.append_array(row_arr)
				grp["rows"] = grp_rows
				(grp["slots"] as Array[int]).append(slot)
				continue

			var multimesh := MultiMesh.new()
			multimesh.transform_format = MultiMesh.TRANSFORM_3D
			multimesh.mesh = entry["mesh"]
			if precompute_tint:
				multimesh.use_custom_data = true
				multimesh.instance_count = inst_count
				multimesh.buffer = _pack_ichu_render_buffer(packed, PackedFloat32Array())
			else:
				multimesh.instance_count = inst_count
				multimesh.buffer = packed
			if is_bb:
				multimesh.custom_aabb = _ichu_billboard_bounds(multimesh.mesh, packed)
			else:
				multimesh.custom_aabb = _ichu_mesh_bounds(multimesh.mesh, packed, float(entry.get("mesh_base_y", 0.0)))
			prepared_slots[slot] = {
				"multimesh": multimesh,
				"material": entry["material"],
				"instance_count": inst_count,
				"slot": slot,
			}

		for midx: int in addon_groups:
			var grp: Dictionary = addon_groups[midx]
			var buf12: PackedFloat32Array = grp["buf12"]
			var rows: PackedFloat32Array = grp["rows"]
			var inst_count := buf12.size() / 12
			if inst_count <= 0:
				continue
			var meta: Dictionary = merged_addon_materials[midx]
			var multimesh := MultiMesh.new()
			multimesh.transform_format = MultiMesh.TRANSFORM_3D
			multimesh.use_custom_data = true
			multimesh.mesh = meta["mesh"]
			multimesh.instance_count = inst_count
			multimesh.buffer = _pack_ichu_render_buffer(buf12, rows)
			multimesh.custom_aabb = _ichu_mesh_bounds(multimesh.mesh, buf12, float(meta["mesh_base_y"]))
			var merged_slot := 100 + midx
			prepared_slots[merged_slot] = {
				"multimesh": multimesh,
				"material": meta["material"],
				"instance_count": inst_count,
				"slot": merged_slot,
			}

		_ichu_cell_counts[cell] = cell_total
		if not prepared_slots.is_empty():
			_ichu_prepared[cell] = prepared_slots

	if not collidable_bushes and not _ichu_prepared.is_empty():
		var pool_size := _estimate_ichu_pool_capacity(_ichu_route_points if not _ichu_route_points.is_empty() else route)
		for _i in pool_size:
			_ichu_pool.append(_allocate_pooled_batch())
		print("RALLY_ICHU_POOL_READY cells=", _ichu_prepared.size(), " pool=", pool_size, " gen=", _ichu_stage_generation)

	set_process(true)
	if initial_stream_position.is_finite():
		sync_to_position(initial_stream_position)
	elif is_instance_valid(vegetation_player):
		sync_to_position(vegetation_player.global_position)


func build(route: Array[Vector3], stage_seed: int, collision_mask: int) -> void:
	_clear()
	if route.size() < 2:
		push_warning("Stage grass needs at least two route points")
		return
	var entries := _load_variant_entries()
	if entries.is_empty():
		push_error("Stage grass cannot resolve any usable variant mesh")
		return
	if vegetation_player != null:
		_ichu_entries.assign(entries)

	var cumulative := _cumulative_lengths(route)
	var total_length := cumulative[cumulative.size() - 1]
	if total_length <= 0.01:
		push_warning("Stage grass needs a route with length")
		return

	_scatter(route, cumulative, stage_seed, collision_mask, entries, false)
	if vegetation_player != null and not collidable_bushes and infill_density_scale > 0.0:
		# Keep the original seed and positions, and reserve their surroundings for the second pass.
		var original_reservations := reserved_points
		reserved_points = reserved_points.duplicate()
		for variants: Dictionary in _ichu_cells.values():
			for buffer: Array[float] in variants.values():
				for offset in range(0, buffer.size(), 12):
					reserved_points.append(to_global(Vector3(buffer[offset + 3], buffer[offset + 7], buffer[offset + 11])))
		var original_density := density_scale
		var original_floor := density_floor
		var original_spacing := min_spacing_m
		var original_clusters := cluster_scatter
		density_scale = infill_density_scale
		density_floor = 0.35
		min_spacing_m = maxf(min_spacing_m, 0.75)
		cluster_scatter = false
		_scatter(route, cumulative, hash([stage_seed, "grass_infill"]), collision_mask, entries, true)
		density_scale = original_density
		density_floor = original_floor
		min_spacing_m = original_spacing
		cluster_scatter = original_clusters
		reserved_points = original_reservations
	if vegetation_player != null:
		if not collidable_bushes and variant_no_repeat_radius_m > 0.0:
			_decluster_nearby_variants(variant_no_repeat_radius_m, stage_seed)
		if not collidable_bushes:
			_anchor_billboards_to_slopes(get_world_3d().direct_space_state, collision_mask)
		if not collidable_bushes and addon_grass_share > 0.0:
			_mix_addon_grass(entries)
		_start_vegetation_stream(route)
		_ichu_instance_normals.clear()


## Sinks each upright billboard into sloped/banked surfaces proportionally to its
## horizontal half-width and local terrain slope so downhill corners never float,
## and caches surface normals for GIS/slope-synchronized world tinting.
func _anchor_billboards_to_slopes(space: PhysicsDirectSpaceState3D, collision_mask: int) -> void:
	_ichu_instance_normals.clear()
	var base_count := _ichu_entries.size()
	if space == null or base_count == 0 or _ichu_cells.is_empty():
		return
	var query := PhysicsRayQueryParameters3D.new()
	query.collision_mask = collision_mask
	query.collide_with_areas = false
	query.collide_with_bodies = true
	for variants: Dictionary in _ichu_cells.values():
		for slot: int in variants:
			var base_idx := slot % base_count
			var entry: Dictionary = _ichu_entries[base_idx]
			if not bool(entry.get("billboard", face_camera)):
				continue
			var mesh_half_w := float(entry.get("mesh_half_width", 0.35))
			var buf: Array = variants[slot]
			for o in range(0, buf.size(), 12):
				var local_pos := Vector3(float(buf[o + 3]), float(buf[o + 7]), float(buf[o + 11]))
				var world_pos := to_global(local_pos)
				query.from = world_pos + Vector3.UP * 1.6
				query.to = world_pos - Vector3.UP * 2.4
				var hit := space.intersect_ray(query)
				if hit.is_empty():
					continue
				var hit_pos: Vector3 = hit["position"]
				var hit_normal: Vector3 = (hit["normal"] as Vector3).normalized()
				var ny := clampf(absf(hit_normal.y), 0.55, 1.0)
				var tan_slope := sqrt(maxf(0.0, 1.0 - ny * ny)) / ny
				var m0 := float(buf[o + 0])
				var m4 := float(buf[o + 4])
				var m8 := float(buf[o + 8])
				var scale_xz := sqrt(m0 * m0 + m4 * m4 + m8 * m8)
				var slope_sink := clampf(mesh_half_w * scale_xz * tan_slope * 0.90, 0.0, 0.36)
				var anchored_local := to_local(hit_pos - Vector3.UP * (TERRAIN_CLEARANCE + slope_sink))
				buf[o + 3] = anchored_local.x
				buf[o + 7] = anchored_local.y
				buf[o + 11] = anchored_local.z
				var nkey := Vector2i(roundi(hit_pos.x * 10.0), roundi(hit_pos.z * 10.0))
				_ichu_instance_normals[nkey] = hit_normal


## Reassigns nearby identical billboard variants using a 2D spatial hash so two
## identical grass billboards do not repeat within radius_m, while preserving
## each instance's world height via source mesh_height ratio.
func _decluster_nearby_variants(radius_m: float, stage_seed: int) -> void:
	var base_count := _ichu_entries.size()
	if base_count < 2 or _ichu_cells.is_empty():
		return
	var bb_indices: Array[int] = []
	for k in base_count:
		if bool(_ichu_entries[k].get("billboard", face_camera)):
			bb_indices.append(k)
	if bb_indices.size() < 2:
		return

	var items: Array[Dictionary] = []
	for cell: Vector2i in _ichu_cells:
		var variants: Dictionary = _ichu_cells[cell]
		for slot: int in variants:
			var buf: Array = variants[slot]
			var is_snowy := slot >= base_count
			var base_idx := slot % base_count
			var is_bb := bool(_ichu_entries[base_idx].get("billboard", face_camera))
			for o in range(0, buf.size(), 12):
				var m12 := PackedFloat32Array()
				m12.resize(12)
				for c in 12:
					m12[c] = float(buf[o + c])
				items.append({
					"cell": cell,
					"slot": slot,
					"snowy": is_snowy,
					"bb": is_bb,
					"x": m12[3],
					"z": m12[11],
					"m12": m12,
				})

	var rng := RandomNumberGenerator.new()
	rng.seed = stage_seed + 4099
	var r2 := radius_m * radius_m
	var inv_r := 1.0 / maxf(radius_m, 0.1)
	var grid := {} # Vector2i -> Array[Vector3(x, z, slot)]
	var new_cells := {}

	for item in items:
		var cell: Vector2i = item["cell"]
		var old_slot: int = item["slot"]
		var chosen_slot := old_slot
		var m12: PackedFloat32Array = item["m12"]
		if bool(item["bb"]):
			var x: float = item["x"]
			var z: float = item["z"]
			var gx := int(floor(x * inv_r))
			var gz := int(floor(z * inv_r))
			var is_snowy: bool = item["snowy"]
			var slot_off := base_count if is_snowy else 0
			var min_d2 := {}
			for k in bb_indices:
				min_d2[k + slot_off] = INF
			for nx in range(gx - 1, gx + 2):
				for nz in range(gz - 1, gz + 2):
					var bucket: Array = grid.get(Vector2i(nx, nz), [])
					for other: Vector3 in bucket:
						var o_slot := int(other.z)
						if not min_d2.has(o_slot):
							continue
						var dx := x - other.x
						var dz := z - other.y
						var d2 := dx * dx + dz * dz
						if d2 < r2 and d2 < float(min_d2[o_slot]):
							min_d2[o_slot] = d2
			if float(min_d2.get(old_slot, INF)) < r2:
				var free_slots: Array[int] = []
				var best_slot := old_slot
				var best_d2 := -1.0
				for k in bb_indices:
					var cand := k + slot_off
					var d2 := float(min_d2[cand])
					if d2 == INF:
						free_slots.append(cand)
					elif d2 > best_d2:
						best_d2 = d2
						best_slot = cand
				if not free_slots.is_empty():
					chosen_slot = free_slots[rng.randi_range(0, free_slots.size() - 1)]
				else:
					chosen_slot = best_slot
			if chosen_slot != old_slot:
				var old_h := maxf(float(_ichu_entries[old_slot % base_count]["mesh_height"]), 0.01)
				var new_h := maxf(float(_ichu_entries[chosen_slot % base_count]["mesh_height"]), 0.01)
				var ratio := old_h / new_h
				m12[0] *= ratio
				m12[1] *= ratio
				m12[2] *= ratio
				m12[4] *= ratio
				m12[5] *= ratio
				m12[6] *= ratio
				m12[8] *= ratio
				m12[9] *= ratio
				m12[10] *= ratio
			# Slight downward-biased size jitter to break bell-curve uniformity.
			var jitter_s := lerpf(0.82, 1.05, rng.randf() * rng.randf())
			m12[0] *= jitter_s
			m12[1] *= jitter_s
			m12[2] *= jitter_s
			m12[4] *= jitter_s
			m12[5] *= jitter_s
			m12[6] *= jitter_s
			m12[8] *= jitter_s
			m12[9] *= jitter_s
			m12[10] *= jitter_s
			var gkey := Vector2i(gx, gz)
			if not grid.has(gkey):
				grid[gkey] = []
			(grid[gkey] as Array).append(Vector3(x, z, float(chosen_slot)))

		if not new_cells.has(cell):
			new_cells[cell] = {}
		var c_vars: Dictionary = new_cells[cell]
		if not c_vars.has(chosen_slot):
			c_vars[chosen_slot] = [] as Array[float]
		var dst: Array[float] = c_vars[chosen_slot]
		for c in 12:
			dst.append(m12[c])

	_ichu_cells = new_cells


func _scatter(route: Array[Vector3], cumulative: PackedFloat64Array, stage_seed: int,
		collision_mask: int, entries: Array[Dictionary], infill: bool) -> void:
	var started_at := Time.get_ticks_msec()
	var rng := RandomNumberGenerator.new()
	rng.seed = stage_seed
	var space := get_world_3d().direct_space_state
	var total_length := cumulative[cumulative.size() - 1]
	var budget := maxi(1, roundi(total_length * TUFTS_PER_METRE * density_scale))
	var attempt_factor := 10.0 if (cluster_scatter or grass_gis.is_valid()) else MAX_ATTEMPT_FACTOR
	var max_attempts := maxi(budget, roundi(float(budget) * attempt_factor))
	var bins := _offset_bins()
	if collidable_bushes:
		bins = bins.slice(4)
	if _try_build_with_rust(route, stage_seed, collision_mask, entries, started_at, space, budget, max_attempts, bins, infill):
		return
	var arc_table := _arc_table(cumulative, total_length)
	var buckets: Dictionary = {}
	var stats := {
		"placed": 0,
		"clusters": 0,
		"snow_skipped": 0,
		"snow_placed": 0,
		"gis_skipped": 0,
		"min_height_m": INF,
		"max_height_m": 0.0,
		"min_delta_m": INF,
		"max_delta_m": -INF,
	}
	var attempts := 0
	var spacing_cells := {}
	var spacing_m := 3.5 if collidable_bushes else min_spacing_m
	var reservation_radius := 1.5 if infill else (1.25 if collidable_bushes else 0.46)
	var reserved := _reservation_grid(reservation_radius)

	while int(stats["placed"]) < budget and attempts < max_attempts:
		attempts += 1
		if not _sample_point(rng, route, cumulative, arc_table, total_length, bins):
			continue
		var point := _sample_position
		# The density field is the only filter that is not geometry-driven, so
		# it runs before the physics query and shapes the field into patches.
		var density := _density_chance(point.x, point.z)
		if rng.randf() > density:
			continue
		var hit := _raycast_ground(space, collision_mask, point)
		if hit.is_empty():
			continue
		var position: Vector3 = hit.position
		var normal: Vector3 = hit.normal
		var habitat := _evaluate_habitat(position, normal, _sample_base)
		if cluster_scatter or grass_gis.is_valid():
			if rng.randf() > float(habitat["accept"]):
				stats["gis_skipped"] = int(stats["gis_skipped"]) + 1
				continue
		if not reserved.is_empty() and _near_reserved_point(reserved, position, reservation_radius):
			continue
		if spacing_m > 0.0 and not _reserve_position(spacing_cells, position, spacing_m):
			continue

		var lushness: float = habitat["lushness"]
		var parent_slot := _emit_tuft(rng, entries, buckets, stats, position, normal,
			_sample_base, _sample_sector, density, lushness, 0.0, -1)
		if not cluster_scatter or parent_slot < 0:
			continue
		stats["clusters"] = int(stats["clusters"]) + 1
		var parent_group := parent_slot / maxi(1, variant_group_size)
		var cluster_size := clampi(
			roundi(lerpf(2.0, 7.0, density * 0.50 + lushness * 0.50) + rng.randf_range(-1.2, 1.2)),
			2, 7)
		var radius := rng.randf_range(0.65, 2.35)
		var elongation := rng.randf_range(1.0, 1.75)
		var contour := Vector3.UP.cross(normal)
		if contour.length_squared() < 0.01:
			var angle := rng.randf_range(0.0, TAU)
			contour = Vector3(cos(angle), 0.0, sin(angle))
		else:
			contour = contour.normalized()
		var across := Vector3.UP.cross(contour).normalized()

		for _member in range(1, cluster_size):
			if int(stats["placed"]) >= budget:
				break
			var r_frac := (rng.randf() + rng.randf()) * 0.5
			var theta := rng.randf_range(0.0, TAU)
			var offset_vec := (contour * (cos(theta) * r_frac * radius * elongation)
				+ across * (sin(theta) * r_frac * radius))
			var d_hit := _raycast_ground(space, collision_mask, position + offset_vec)
			if d_hit.is_empty():
				continue
			var d_pos: Vector3 = d_hit.position
			if absf(d_pos.y - position.y) > 1.35:
				continue
			var d_normal: Vector3 = d_hit.normal
			var d_habitat := _evaluate_habitat(d_pos, d_normal, _sample_base)
			if rng.randf() > float(d_habitat["accept"]):
				stats["gis_skipped"] = int(stats["gis_skipped"]) + 1
				continue
			if not reserved.is_empty() and _near_reserved_point(reserved, d_pos, reservation_radius):
				continue
			if spacing_m > 0.0 and not _reserve_position(spacing_cells, d_pos, spacing_m):
				continue
			_emit_tuft(rng, entries, buckets, stats, d_pos, d_normal,
				_sample_base, _sample_sector, density, float(d_habitat["lushness"]), r_frac, parent_group)

	if snow_coverage.is_valid() and not infill:
		set_meta("snow_skipped", int(stats["snow_skipped"]))
		set_meta("snow_placed", int(stats["snow_placed"]))
	if float(stats["min_height_m"]) < INF and not infill:
		set_meta("height_stats", {
			"instance_scale": instance_scale,
			"min_height_m": float(stats["min_height_m"]),
			"max_height_m": float(stats["max_height_m"]),
			"min_delta_m": float(stats["min_delta_m"]),
			"max_delta_m": float(stats["max_delta_m"]),
			"clusters": int(stats["clusters"]),
			"gis_skipped": int(stats["gis_skipped"]),
			"min_spacing_m": spacing_m,
		})
	var count := _commit_batches(buckets, entries, collision_mask)
	var outer_offset := bins[0].x + (bins[-1].y - bins[0].x) * outer_offset_scale
	print(_scatter_log_label(infill),
		" instances=", count, " batches=", buckets.size(),
		" variants=", entries.size(), " budget=", budget, " attempts=", attempts,
		" clusters=", int(stats["clusters"]), " band_m=", bins[0].x, "-", outer_offset,
		" build_ms=", Time.get_ticks_msec() - started_at)


func _scatter_log_label(infill: bool) -> String:
	if infill:
		return "RALLY_GRASS_INFILL_READY"
	return "RALLY_BUSHES_READY" if collidable_bushes else "RALLY_GRASS_READY"


func _resolve_rust_gis() -> Dictionary:
	var sampler: RefCounted = null
	for cb: Callable in [grass_gis, snow_coverage]:
		if not cb.is_valid():
			continue
		var obj: Object = cb.get_object()
		if obj == null or not obj.has_method(&"get_rust_gis"):
			return {"ok": false, "sampler": null}
		var s: RefCounted = obj.call(&"get_rust_gis") as RefCounted
		if s == null:
			return {"ok": false, "sampler": null}
		sampler = s
	return {"ok": true, "sampler": sampler}


func _resolve_parking_rects() -> Dictionary:
	if not parking_covers.is_valid():
		return {"ok": true, "rects": PackedFloat32Array()}
	var obj: Object = parking_covers.get_object()
	if obj == null:
		return {"ok": false, "rects": PackedFloat32Array()}
	var raw_spaces: Variant = obj.get(&"_spaces")
	if not (raw_spaces is Array):
		return {"ok": false, "rects": PackedFloat32Array()}
	var spaces: Array = raw_spaces as Array
	var flat := PackedFloat32Array()
	flat.resize(spaces.size() * 11)
	for i in spaces.size():
		var site: Dictionary = spaces[i] as Dictionary
		var pt: Vector3 = site["point"] as Vector3
		var fwd: Vector3 = site["forward"] as Vector3
		var rgt: Vector3 = site["right"] as Vector3
		var base_i: int = i * 11
		flat[base_i] = pt.x
		flat[base_i + 1] = pt.y
		flat[base_i + 2] = pt.z
		flat[base_i + 3] = fwd.x
		flat[base_i + 4] = fwd.y
		flat[base_i + 5] = fwd.z
		flat[base_i + 6] = rgt.x
		flat[base_i + 7] = rgt.y
		flat[base_i + 8] = rgt.z
		flat[base_i + 9] = float(site["length"])
		flat[base_i + 10] = float(site["width"])
	return {"ok": true, "rects": flat}


func _batch_raycast(
	space: PhysicsDirectSpaceState3D,
	candidates: PackedVector3Array,
	query: PhysicsRayQueryParameters3D,
	required_group: StringName,
	collider_cache: Dictionary,
	up_lift: Vector3,
	down_reach: Vector3,
) -> Array:
	var count: int = candidates.size()
	var hit_pos := PackedVector3Array()
	var hit_norm := PackedVector3Array()
	var hit_flags := PackedByteArray()
	hit_pos.resize(count)
	hit_norm.resize(count)
	hit_flags.resize(count)
	for i in count:
		var pt: Vector3 = candidates[i]
		query.from = pt + up_lift
		query.to = pt - down_reach
		var hit: Dictionary = space.intersect_ray(query)
		if hit.is_empty():
			continue
		var nrm: Vector3 = hit["normal"] as Vector3
		if nrm.y < MIN_SURFACE_UP:
			continue
		var col_obj: Variant = hit.get("collider")
		if col_obj == null or not (col_obj is Node):
			continue
		var cid: int = (col_obj as Object).get_instance_id()
		var accepted: Variant = collider_cache.get(cid)
		if accepted == null:
			var cnode := col_obj as Node
			accepted = cnode.is_in_group(required_group) and not bool(cnode.get_meta("is_stage_road", false))
			collider_cache[cid] = accepted
		if not bool(accepted):
			continue
		hit_pos[i] = hit["position"] as Vector3
		hit_norm[i] = nrm
		hit_flags[i] = 1
	return [hit_pos, hit_norm, hit_flags]


func _try_build_with_rust(
	route: Array[Vector3],
	stage_seed: int,
	collision_mask: int,
	entries: Array[Dictionary],
	started_at: int,
	space: PhysicsDirectSpaceState3D,
	budget: int,
	max_attempts: int,
	bins: Array[Vector2],
	infill: bool,
) -> bool:
	if not use_rust_backend or not ClassDB.class_exists(&"RustStageGrassPlanner"):
		return false
	var gis_info: Dictionary = _resolve_rust_gis()
	if not bool(gis_info["ok"]):
		return false
	var parking_info: Dictionary = _resolve_parking_rects()
	if not bool(parking_info["ok"]):
		return false

	var planner: RefCounted = ClassDB.instantiate(&"RustStageGrassPlanner") as RefCounted
	var bins_flat := PackedFloat32Array()
	bins_flat.resize(bins.size() * 2)
	for bi in bins.size():
		bins_flat[bi * 2] = bins[bi].x
		bins_flat[bi * 2 + 1] = bins[bi].y
	planner.call("set_route", PackedVector3Array(route), bins_flat, stage_seed, budget, max_attempts)

	var spacing_m := 3.5 if collidable_bushes else min_spacing_m
	var reservation_radius := 1.5 if infill else (1.25 if collidable_bushes else 0.46)
	var params := PackedFloat32Array([
		density_floor,
		instance_scale,
		outer_offset_scale,
		side_bias_strength,
		spacing_m,
		reservation_radius,
		MAX_TILT_DEGREES,
		TERRAIN_CLEARANCE,
		SECTOR_LENGTH,
		MIN_SURFACE_UP,
	])
	var flags := PackedInt32Array([
		1 if cluster_scatter else 0,
		1 if grass_gis.is_valid() else 0,
		1 if snow_coverage.is_valid() else 0,
		1 if face_camera else 0,
		1 if outline_bush_cards else 0,
		1 if collidable_bushes else 0,
		maxi(1, variant_group_size),
	])
	planner.call("set_scatter_params", params, flags, global_transform.affine_inverse())

	var v_count: int = entries.size()
	var v_weights := PackedFloat32Array()
	var v_scales := PackedFloat32Array()
	var v_heights := PackedFloat32Array()
	var v_hnorms := PackedFloat32Array()
	var v_snow := PackedInt32Array()
	var v_aabb_pos := PackedVector3Array()
	var v_aabb_size := PackedVector3Array()
	v_weights.resize(v_count)
	v_scales.resize(v_count * 2)
	v_heights.resize(v_count)
	v_hnorms.resize(v_count)
	v_snow.resize(v_count)
	v_aabb_pos.resize(v_count)
	v_aabb_size.resize(v_count)
	for vi in v_count:
		var entry: Dictionary = entries[vi]
		v_weights[vi] = float(entry["weight"])
		var sc: Vector2 = entry["scale"] as Vector2
		v_scales[vi * 2] = sc.x
		v_scales[vi * 2 + 1] = sc.y
		v_heights[vi] = float(entry["mesh_height"])
		v_hnorms[vi] = float(entry["height_norm"])
		v_snow[vi] = 1 if entry.has("snow_material") else 0
		var mesh_aabb: AABB = (entry["mesh"] as Mesh).get_aabb()
		v_aabb_pos[vi] = mesh_aabb.position
		v_aabb_size[vi] = mesh_aabb.size
	planner.call("set_variants", v_weights, v_scales, v_heights, v_hnorms, v_snow, v_aabb_pos, v_aabb_size)

	if not reserved_points.is_empty():
		planner.call("set_reserved_points", PackedVector3Array(reserved_points))
	var sampler_ref: RefCounted = gis_info["sampler"] as RefCounted
	if sampler_ref != null:
		planner.call("set_gis_sampler", sampler_ref)
	var p_rects: PackedFloat32Array = parking_info["rects"] as PackedFloat32Array
	if not p_rects.is_empty():
		planner.call("set_parking_rects", p_rects)

	var sector_paths: Array[String] = []
	if sector_stream != null:
		var sinfo: Dictionary = sector_stream.get_sectors_for_rust()
		sector_paths = sinfo["paths"] as Array[String]
		if not sector_paths.is_empty():
			planner.call("set_sectors", float(sinfo["cell_m"]), sinfo["grid_coords"] as PackedInt32Array, sinfo["rects_flat"] as PackedFloat32Array)

	var query := PhysicsRayQueryParameters3D.new()
	query.collision_mask = collision_mask
	var required_group: StringName = ground_group
	if required_group.is_empty():
		required_group = &"RauraGrassGround" if aged_only else &"Grass"
	var up_lift := Vector3.UP * RAY_ORIGIN_LIFT
	var down_reach := Vector3.UP * RAY_REACH_BELOW
	var collider_cache := {}

	while not bool(planner.call("is_done")):
		var candidates: PackedVector3Array = planner.call("generate_parent_candidates", 2048) as PackedVector3Array
		if candidates.is_empty():
			break
		var hits: Array = _batch_raycast(space, candidates, query, required_group, collider_cache, up_lift, down_reach)
		var d_candidates: PackedVector3Array = planner.call("process_parent_hits", hits[0], hits[1], hits[2]) as PackedVector3Array
		if not d_candidates.is_empty():
			var d_hits: Array = _batch_raycast(space, d_candidates, query, required_group, collider_cache, up_lift, down_reach)
			planner.call("process_daughter_hits", d_hits[0], d_hits[1], d_hits[2])

	var st: PackedFloat32Array = planner.call("get_stats_array") as PackedFloat32Array
	var total_instances: int = int(st[0])
	var attempts_done: int = int(st[2])
	var clusters_done: int = int(st[3])
	if snow_coverage.is_valid() and not infill:
		set_meta("snow_skipped", int(st[4]))
		set_meta("snow_placed", int(st[5]))
	if st[7] >= 0.0 and not infill:
		set_meta("height_stats", {
			"instance_scale": instance_scale,
			"min_height_m": float(st[7]),
			"max_height_m": float(st[8]),
			"min_delta_m": float(st[9]),
			"max_delta_m": float(st[10]),
			"clusters": clusters_done,
			"gis_skipped": int(st[6]),
			"min_spacing_m": spacing_m,
		})

	var keys_flat: PackedInt32Array = planner.call("finalize_buckets") as PackedInt32Array
	var num_buckets: int = keys_flat.size() / 2
	if vegetation_player != null and not collidable_bushes:
		for bi in num_buckets:
			var slot := keys_flat[bi * 2 + 1] % entries.size()
			_cache_ichu_buffer(slot, planner.call("get_bucket_multimesh_buffer", bi))
	elif sector_stream == null or sector_paths.is_empty():
		for bi in num_buckets:
			var kx: int = keys_flat[bi * 2]
			var ky: int = keys_flat[bi * 2 + 1]
			var buf: PackedFloat32Array = planner.call("get_bucket_multimesh_buffer", bi) as PackedFloat32Array
			if buf.is_empty():
				continue
			var entry: Dictionary = _resolve_variant_entry(entries, ky)
			var b_aabb: AABB = planner.call("get_bucket_aabb", bi) as AABB
			var coll_flat: PackedFloat32Array = planner.call("get_bucket_bush_colliders", bi) as PackedFloat32Array if collidable_bushes else PackedFloat32Array()
			_create_batch_from_buffer(self, Vector2i(kx, ky), entry, buf, b_aabb, coll_flat, collision_mask)
	else:
		var last_kx: int = -1
		var sector_counter: int = -1
		for bi in num_buckets:
			var kx: int = keys_flat[bi * 2]
			var ky: int = keys_flat[bi * 2 + 1]
			var buf: PackedFloat32Array = planner.call("get_bucket_multimesh_buffer", bi) as PackedFloat32Array
			if buf.is_empty() or kx < 0 or kx >= sector_paths.size():
				continue
			if kx != last_kx:
				last_kx = kx
				sector_counter += 1
			var entry: Dictionary = _resolve_variant_entry(entries, ky)
			var b_aabb: AABB = planner.call("get_bucket_aabb", bi) as AABB
			var coll_flat: PackedFloat32Array = planner.call("get_bucket_bush_colliders", bi) as PackedFloat32Array if collidable_bushes else PackedFloat32Array()
			var batch_key := Vector2i(sector_counter, ky)
			sector_stream.register_content(
				sector_paths[kx],
				_create_batch_from_buffer.bind(batch_key, entry, buf, b_aabb, coll_flat, collision_mask),
			)

	var outer_offset := bins[0].x + (bins[-1].y - bins[0].x) * outer_offset_scale
	print(_scatter_log_label(infill),
		" instances=", total_instances, " batches=", num_buckets,
		" variants=", entries.size(), " budget=", budget, " attempts=", attempts_done,
		" clusters=", clusters_done, " band_m=", bins[0].x, "-", outer_offset,
		" build_ms=", Time.get_ticks_msec() - started_at)
	return true


func _resolve_variant_entry(entries: Array[Dictionary], variant_slot: int) -> Dictionary:
	var entry: Dictionary = entries[variant_slot % entries.size()]
	if variant_slot >= entries.size():
		entry = entry.duplicate()
		entry["material"] = entry["snow_material"]
	return entry


func _create_batch_from_buffer(
	parent: Node3D,
	key: Vector2i,
	entry: Dictionary,
	buffer: PackedFloat32Array,
	billboard_bounds: AABB,
	colliders_flat: PackedFloat32Array,
	collision_layer: int,
) -> void:
	var inst_count: int = buffer.size() / 12
	if inst_count <= 0:
		return
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.mesh = entry["mesh"]
	multimesh.instance_count = inst_count
	multimesh.buffer = buffer
	if entry.get("billboard", face_camera):
		multimesh.custom_aabb = (_ichu_billboard_bounds(multimesh.mesh, buffer)
			if vegetation_player != null and not collidable_bushes else billboard_bounds)
	var batch := MultiMeshInstance3D.new()
	batch.name = ("BushSector%02dVariant%d" if collidable_bushes else "GrassSector%02dVariant%d") % [key.x, key.y]
	batch.multimesh = multimesh
	batch.material_override = entry["material"]
	batch.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if visual_range_m > 0.0:
		batch.visibility_range_end = visual_range_m
		batch.visibility_range_end_margin = 24.0
	parent.add_child(batch)
	if collidable_bushes and not colliders_flat.is_empty():
		var body := StaticBody3D.new()
		body.name = "BushCollision"
		body.collision_layer = collision_layer
		body.collision_mask = 0
		body.set_meta("collision_role", "obstacle")
		batch.add_child(body)
		var c_count: int = colliders_flat.size() / 5
		for i in c_count:
			var b_i: int = i * 5
			var shape := CapsuleShape3D.new()
			shape.radius = colliders_flat[b_i + 3]
			shape.height = colliders_flat[b_i + 4]
			var collider := CollisionShape3D.new()
			collider.shape = shape
			collider.position = Vector3(colliders_flat[b_i], colliders_flat[b_i + 1], colliders_flat[b_i + 2])
			body.add_child(collider)


func _emit_tuft(rng: RandomNumberGenerator, entries: Array[Dictionary], buckets: Dictionary,
		stats: Dictionary, position: Vector3, normal: Vector3, base: Vector3, sector: int,
		density: float, lushness: float, radial_frac: float, forced_group: int) -> int:
	stats["placed"] = int(stats["placed"]) + 1
	if parking_covers.is_valid() and bool(parking_covers.call(position)):
		return -1
	var snow := 0.0
	if snow_coverage.is_valid():
		snow = float(snow_coverage.call(position))
		if rng.randf() < smoothstep(0.18, 0.75, snow):
			stats["snow_skipped"] = int(stats["snow_skipped"]) + 1
			return -1
	var slot := (_pick_habitat_slot(rng, entries, position, lushness, forced_group)
		if cluster_scatter else _pick_variant(rng, entries))
	var scale_range: Vector2 = entries[slot]["scale"]
	var snowy := (snow > 0.0 and entries[slot].has("snow_material")
		and rng.randf() < smoothstep(0.13, 0.62, snow))
	if snowy:
		stats["snow_placed"] = int(stats["snow_placed"]) + 1
	var key := Vector2i(sector, slot + entries.size() if snowy else slot)
	if not buckets.has(key):
		buckets[key] = [] as Array[Transform3D]
	var bell := (rng.randf() + rng.randf()) * 0.5
	var vigor := clampf(density * 0.45 + lushness * 0.35 + (1.0 - radial_frac) * 0.20, 0.0, 1.0)
	var t := clampf(lerpf(bell, vigor if cluster_scatter else density, 0.25), 0.0, 1.0)
	var scale_y := lerpf(scale_range.x, scale_range.y, t) * instance_scale
	var mesh_h: float = entries[slot]["mesh_height"]
	var actual_h := mesh_h * scale_y
	var delta_h := actual_h - mesh_h * instance_scale
	stats["min_height_m"] = minf(float(stats["min_height_m"]), actual_h)
	stats["max_height_m"] = maxf(float(stats["max_height_m"]), actual_h)
	stats["min_delta_m"] = minf(float(stats["min_delta_m"]), delta_h)
	stats["max_delta_m"] = maxf(float(stats["max_delta_m"]), delta_h)
	(buckets[key] as Array[Transform3D]).append(
		_scatter_transform(position, scale_y, base, rng, normal))
	return slot


func _cumulative_lengths(route: Array[Vector3]) -> PackedFloat64Array:
	var cumulative := PackedFloat64Array()
	cumulative.resize(route.size())
	cumulative[0] = 0.0
	for i in range(1, route.size()):
		cumulative[i] = cumulative[i - 1] + (route[i] - route[i - 1]).length()
	return cumulative


## Turns the OFFSETS list into equiprobable lateral bins. Each gap between
## neighbours becomes one bin, so the sampling density still falls off with
## distance exactly like the original hand-placed rings did.
func _offset_bins() -> Array[Vector2]:
	var src := OFFSETS if custom_offsets.is_empty() else custom_offsets
	var bins: Array[Vector2] = []
	var count := src.size()
	for k in count:
		var low: float = src[0] if k == 0 else (src[k - 1] + src[k]) * 0.5
		var high: float = src[count - 1] if k == count - 1 else (src[k] + src[k + 1]) * 0.5
		bins.append(Vector2(low, high))
	return bins


## Maps one entry per metre of arc length to its route segment, so sampling a
## point costs a division and an array read instead of a binary search.
func _arc_table(cumulative: PackedFloat64Array, total_length: float) -> PackedInt32Array:
	var size := int(total_length / ARC_TABLE_STEP) + 1
	var table := PackedInt32Array()
	table.resize(size)
	var cursor := 0
	var last := cumulative.size() - 2
	for k in size:
		var travelled := float(k) * ARC_TABLE_STEP
		while cursor < last and cumulative[cursor + 1] <= travelled:
			cursor += 1
		table[k] = cursor
	return table


## Uniform-in-arc-length point on one side of the road. Arc length is weighted
## by segment length, so long straights receive proportionally more candidates.
## Results land in the _sample_* fields rather than a Dictionary: at ~135k
## candidates the allocation was a measurable share of the build.
func _sample_point(rng: RandomNumberGenerator, route: Array[Vector3],
		cumulative: PackedFloat64Array, arc_table: PackedInt32Array,
		total_length: float, bins: Array[Vector2]) -> bool:
	var travelled := rng.randf() * total_length
	var index := arc_table[mini(int(travelled / ARC_TABLE_STEP), arc_table.size() - 1)]
	var start := route[index]
	var delta := route[index + 1] - start
	var segment := cumulative[index + 1] - cumulative[index]
	if segment <= 0.0001:
		return false
	var lateral := Vector3.UP.cross(delta)
	if lateral.is_zero_approx():
		return false
	lateral = lateral.normalized()
	var bin: Vector2 = bins[rng.randi_range(0, bins.size() - 1)]
	var left_chance := 0.5
	if side_bias_strength > 0.0:
		var bias := (_value_noise(travelled / 73.0, 19.6) * 0.62
			+ _value_noise(travelled / 191.0 + 13.4, 41.2) * 0.38)
		left_chance += lerpf(-side_bias_strength, side_bias_strength, bias)
	var side := -1.0 if rng.randf() < left_chance else 1.0
	_sample_base = start + delta * ((travelled - cumulative[index]) / segment)
	_sample_sector = int(travelled / SECTOR_LENGTH)
	var offset := rng.randf_range(bin.x, bin.y)
	var effective_outer := outer_offset_scale
	if cluster_scatter:
		var side_seed := 17.0 if side < 0.0 else 61.0
		var reach_wave := _value_noise(travelled / 89.0 + side_seed, 27.1)
		effective_outer *= lerpf(0.68, 1.22, reach_wave)
		var setback_wave := smoothstep(0.42, 0.88, _value_noise(travelled / 53.0 + side_seed * 1.7, 9.4))
		offset += setback_wave * 3.4
	if effective_outer != 1.0:
		offset += (offset - bins[0].x) * (effective_outer - 1.0)
	_sample_position = _sample_base + lateral * (offset * side)
	return true


## Domain-warped 3-octave value noise (macro + broad + fine) shaped into organic
## patches with real bare gaps instead of a periodic roadside rhythm.
func _density_chance(x: float, z: float) -> float:
	var warp_x := (_value_noise(x / 37.0 + 11.3, z / 37.0 + 47.9) - 0.5) * 18.0
	var warp_z := (_value_noise(x / 37.0 + 83.1, z / 37.0 + 19.7) - 0.5) * 18.0
	var wx := x + warp_x
	var wz := z + warp_z
	var macro := _value_noise(wx / 118.0 + 5.2, wz / 118.0 + 23.4)
	var broad := _value_noise(wx / 29.0, wz / 29.0)
	var fine := _value_noise(wx / 11.5 + 31.7, wz / 11.5 + 17.3)
	var combined := clampf(macro * 0.38 + broad * 0.40 + fine * 0.22, 0.0, 1.0)
	var shaped := smoothstep(0.26, 0.74, combined)
	return lerpf(density_floor, 1.0, shaped)


func _evaluate_habitat(position: Vector3, normal: Vector3, base: Vector3) -> Dictionary:
	var sparse := 0.45
	var olive := 0.06
	var mineral := 0.15
	var gis_density := 1.0
	if grass_gis.is_valid():
		var sample: Color = grass_gis.call(position)
		sparse = lerpf(0.45, sample.r, sample.a)
		olive = lerpf(0.06, sample.g, sample.a)
		mineral = lerpf(0.15, sample.b, sample.a)
		var mineral_penalty := smoothstep(0.22, 0.68, mineral)
		gis_density = clampf(lerpf(1.0, 0.30, sparse) * (1.0 - mineral_penalty * 0.90) + olive * 0.20, 0.04, 1.15)
	var slope_factor := lerpf(0.25, 1.0, smoothstep(MIN_SURFACE_UP, 0.94, normal.y))
	var elevation_above_road := position.y - base.y
	var bank_factor := lerpf(1.0, 0.38, smoothstep(1.8, 5.5, elevation_above_road))
	var accept := clampf(gis_density * slope_factor * bank_factor, 0.0, 1.0)
	var lushness := clampf(
		(1.0 - sparse) * 0.45 + olive * 0.30 - mineral * 0.35 + slope_factor * 0.35
		+ clampf(0.20 - elevation_above_road * 0.06, -0.15, 0.20),
		0.0, 1.0)
	return {"accept": accept, "lushness": lushness}


func _value_noise(x: float, z: float) -> float:
	var cell_x := floorf(x)
	var cell_z := floorf(z)
	var frac_x := x - cell_x
	var frac_z := z - cell_z
	var smooth_x := frac_x * frac_x * (3.0 - 2.0 * frac_x)
	var smooth_z := frac_z * frac_z * (3.0 - 2.0 * frac_z)
	var ix := int(cell_x)
	var iz := int(cell_z)
	# The hash is inlined: as four calls per octave it dominated sampling cost.
	var h := ix * 374761393 + iz * 668265263
	h = (h ^ (h >> 13)) * 1274126177
	var v00 := float((h ^ (h >> 16)) & 0x00FFFFFF) / 16777215.0
	h = (ix + 1) * 374761393 + iz * 668265263
	h = (h ^ (h >> 13)) * 1274126177
	var v10 := float((h ^ (h >> 16)) & 0x00FFFFFF) / 16777215.0
	h = ix * 374761393 + (iz + 1) * 668265263
	h = (h ^ (h >> 13)) * 1274126177
	var v01 := float((h ^ (h >> 16)) & 0x00FFFFFF) / 16777215.0
	h = (ix + 1) * 374761393 + (iz + 1) * 668265263
	h = (h ^ (h >> 13)) * 1274126177
	var v11 := float((h ^ (h >> 16)) & 0x00FFFFFF) / 16777215.0
	var top := lerpf(v00, v10, smooth_x)
	var bottom := lerpf(v01, v11, smooth_x)
	return lerpf(top, bottom, smooth_z)



## Shared placement filter, kept in one place so the acceptance rules cannot
## drift between callers. Returns {} when the candidate is not on stage grass.
func _raycast_ground(space: PhysicsDirectSpaceState3D, collision_mask: int, point: Vector3) -> Dictionary:
	var query := PhysicsRayQueryParameters3D.create(
		point + Vector3.UP * RAY_ORIGIN_LIFT, point - Vector3.UP * RAY_REACH_BELOW, collision_mask)
	var hit := space.intersect_ray(query)
	if hit.is_empty():
		return {}
	var collider := hit.collider as Node
	var required_group := ground_group
	if required_group.is_empty():
		required_group = &"RauraGrassGround" if aged_only else &"Grass"
	if collider == null or not collider.is_in_group(required_group):
		return {}
	if collider.get_meta("is_stage_road", false):
		return {}
	if (hit.normal as Vector3).y < MIN_SURFACE_UP:
		return {}
	return hit


func _reserve_position(cells: Dictionary, position: Vector3, spacing_m: float) -> bool:
	var point := Vector2(position.x, position.z)
	var cell := Vector2i(floori(point.x / spacing_m), floori(point.y / spacing_m))
	var min_sq := spacing_m * spacing_m
	for x in range(cell.x - 1, cell.x + 2):
		for y in range(cell.y - 1, cell.y + 2):
			var neighbour := Vector2i(x, y)
			if cells.has(neighbour) and point.distance_squared_to(cells[neighbour]) < min_sq:
				return false
	if cells.has(cell):
		return false
	cells[cell] = point
	return true


func _reservation_grid(radius: float) -> Dictionary:
	var grid := {}
	for point in reserved_points:
		var cell := Vector2i(floori(point.x / radius), floori(point.z / radius))
		if not grid.has(cell):
			grid[cell] = []
		grid[cell].append(Vector2(point.x, point.z))
	return grid


func _near_reserved_point(grid: Dictionary, position: Vector3, radius: float) -> bool:
	var point := Vector2(position.x, position.z)
	var cell := Vector2i(floori(point.x / radius), floori(point.y / radius))
	for x in range(cell.x - 1, cell.x + 2):
		for y in range(cell.y - 1, cell.y + 2):
			for other: Vector2 in grid.get(Vector2i(x, y), []):
				if point.distance_squared_to(other) < radius * radius:
					return true
	return false


func _scatter_transform(position: Vector3, scale_y: float, base: Vector3,
		rng: RandomNumberGenerator, normal: Vector3 = Vector3.UP) -> Transform3D:
	var scale_xz := scale_y * rng.randf_range(0.82, 1.22)
	var basis := Basis(Vector3.UP, rng.randf_range(0.0, TAU)).scaled(Vector3(scale_xz, scale_y, scale_xz))
	# Sources are anchored at y = 0, so tilting pivots on the ground and the
	# tuft never floats or sinks.
	if cluster_scatter:
		var wind_angle := (_value_noise(position.x / 95.0 + 7.1, position.z / 95.0 + 53.3) - 0.5) * 1.4 + 0.65
		var wind_dir := Vector3(cos(wind_angle), 0.0, sin(wind_angle))
		var wind_lean := deg_to_rad(rng.randf_range(1.5, 6.5))
		var jitter_angle := rng.randf_range(0.0, TAU)
		var jitter := Vector3(cos(jitter_angle), 0.0, sin(jitter_angle)) * deg_to_rad(rng.randf_range(0.0, 3.0))
		var target_up := (Vector3.UP.lerp(normal, 0.28) + wind_dir * sin(wind_lean) + jitter).normalized()
		if target_up.y > 0.70:
			basis = Basis(Quaternion(Vector3.UP, target_up)) * basis
	else:
		var tilt_axis := Vector3(position.x - base.x, 0.0, position.z - base.z)
		if tilt_axis.length() < 0.05:
			tilt_axis = Vector3.RIGHT
		var tilt := deg_to_rad(rng.randf_range(-MAX_TILT_DEGREES, MAX_TILT_DEGREES))
		basis = Basis(tilt_axis.normalized(), tilt) * basis
	return Transform3D(basis, to_local(position - Vector3.UP * TERRAIN_CLEARANCE))


## Resolves mesh + material + scale band per variant, dropping any variant that
## fails to load instead of crashing on a null mesh or material.
func _load_variant_entries() -> Array[Dictionary]:
	var entries: Array[Dictionary] = []
	var variants := VARIANTS if custom_variants.is_empty() else custom_variants
	for index in (1 if aged_only and custom_variants.is_empty() else variants.size()):
		if variants[index] == null:
			push_warning("Stage grass variant could not be loaded: %d" % index)
			continue
		var instance := variants[index].instantiate()
		if instance == null:
			push_warning("Stage grass variant failed to instantiate: " + variants[index].resource_path)
			continue
		var visual := instance as MeshInstance3D
		if visual == null:
			var found := instance.find_children("*", "MeshInstance3D", true, false)
			if not found.is_empty():
				visual = found.front() as MeshInstance3D
		if visual == null or visual.mesh == null:
			push_warning("Stage grass variant has no mesh: " + variants[index].resource_path)
			instance.free()
			continue
		var standard_profile := custom_variants.is_empty() or use_standard_variant_profile
		var scale_range: Vector2 = VARIANT_SCALE[index] if standard_profile else Vector2(0.75, 1.35)
		var weight: float = VARIANT_WEIGHT[index] if standard_profile else 1.0
		if index < custom_variant_weights.size():
			weight = custom_variant_weights[index]
		if index < custom_variant_scales.size():
			scale_range = custom_variant_scales[index]
		if aged_only and custom_variants.is_empty():
			scale_range = Vector2(1.5, 2.6)
		var mesh_aabb := visual.mesh.get_aabb()
		var mesh_height := mesh_aabb.size.y
		var mesh_half_width := maxf(mesh_aabb.size.x, mesh_aabb.size.z) * 0.5
		if extra_height_variation_m > 0.0:
			var height := mesh_height * instance_scale
			if height > 0.0:
				var extra_scale := extra_height_variation_m / height
				scale_range = Vector2(maxf(0.01, scale_range.x - extra_scale), scale_range.y + extra_scale)
		var entry := {
			"variant": index,
			"mesh": visual.mesh,
			"mesh_height": mesh_height,
			"mesh_half_width": mesh_half_width,
			"material": _make_material(visual),
			"scale": scale_range,
			"weight": weight,
		}
		if index < snowy_variants.size() and snowy_variants[index] != null:
			var snow_instance := snowy_variants[index].instantiate()
			var meshes := snow_instance.find_children("*", "MeshInstance3D", true, false)
			if not meshes.is_empty():
				entry["snow_material"] = _make_material(meshes[0] as MeshInstance3D, true)
			snow_instance.free()
		entries.append(entry)
		instance.free()
	var min_h := INF
	var max_h := 0.0
	for entry in entries:
		var mh: float = entry["mesh_height"]
		min_h = minf(min_h, mh)
		max_h = maxf(max_h, mh)
	var span := maxf(0.001, max_h - min_h)
	for entry in entries:
		entry["height_norm"] = clampf((float(entry["mesh_height"]) - min_h) / span, 0.0, 1.0)
	return entries


## Cutout treatment mirrored from RallyStageVisualMaterialAdjuster. Going
## through that node is not an option because it only walks the baked stage
## visual, and this material is built before the instances exist.
const ObjectMaterial := preload("res://scripts/rally/rally_object_psx_material.gd")


func _make_material(visual: MeshInstance3D, snowy := false) -> Material:
	var source: Material = null
	if visual.mesh.get_surface_count() > 0:
		source = visual.mesh.surface_get_material(0)
	var material: StandardMaterial3D
	if source is StandardMaterial3D:
		material = (source as StandardMaterial3D).duplicate() as StandardMaterial3D
	else:
		material = StandardMaterial3D.new()
		if source is BaseMaterial3D:
			material.albedo_texture = (source as BaseMaterial3D).albedo_texture
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	material.alpha_scissor_threshold = ALPHA_SCISSOR_THRESHOLD
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	if face_camera:
		material.billboard_mode = BaseMaterial3D.BILLBOARD_FIXED_Y
		material.billboard_keep_scale = true
	material.shading_mode = BaseMaterial3D.SHADING_MODE_PER_VERTEX
	material.diffuse_mode = BaseMaterial3D.DIFFUSE_LAMBERT
	material.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	material.roughness = 1.0
	material.metallic = 0.0
	material.backlight_enabled = true
	material.backlight = BACKLIGHT_COLOR
	material.disable_receive_shadows = true
	material.disable_fog = not fog_enabled
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	if sector_stream != null and not snowy:
		material.albedo_color *= sector_stream.environment_tint("bush_tint" if outline_bush_cards else "grass_tint")
	if outline_bush_cards and material.albedo_texture != null:
		var outlined := ShaderMaterial.new()
		outlined.shader = preload("res://shaders/props/foliage_card_outline.gdshader")
		outlined.set_shader_parameter("bush_texture", material.albedo_texture)
		outlined.set_shader_parameter("bush_color", material.albedo_color)
		outlined.set_shader_parameter("card_center", visual.mesh.get_aabb().get_center())
		outlined.set_shader_parameter("alpha_cutoff", ALPHA_SCISSOR_THRESHOLD)
		outlined.set_shader_parameter("face_camera", face_camera)
		outlined.set_shader_parameter("player_range_enabled", vegetation_player != null)
		ObjectMaterial.apply_verge_projection(outlined)
		material.next_pass = outlined
	var psx_mat := ObjectMaterial.from_standard(material, ICHU_SHADER if vegetation_player != null else null)
	if psx_mat is ShaderMaterial:
		var sm := psx_mat as ShaderMaterial
		ObjectMaterial.apply_verge_projection(sm)
		if world_tint_strength > 0.0:
			sm.set_shader_parameter("world_tint_strength", world_tint_strength)
			sm.set_shader_parameter("world_tint_seed", world_tint_seed)
	return psx_mat


func _pick_variant(rng: RandomNumberGenerator, entries: Array[Dictionary]) -> int:
	if entries.size() == 1:
		return 0
	var total := 0.0
	for entry in entries:
		total += float(entry["weight"])
	if total <= 0.0:
		return rng.randi_range(0, entries.size() - 1)
	var roll := rng.randf() * total
	for slot in entries.size():
		roll -= float(entries[slot]["weight"])
		if roll <= 0.0:
			return slot
	return entries.size() - 1


## Picks a variant group coherently across 30-60 m stands modulated by terrain
## lushness, while keeping cluster daughters mostly inside their parent's group.
func _pick_habitat_slot(rng: RandomNumberGenerator, entries: Array[Dictionary],
		position: Vector3, lushness: float, forced_group: int) -> int:
	var group_size := maxi(1, variant_group_size)
	var group_count := entries.size() / group_size
	if group_count <= 1 or entries.size() % group_size != 0:
		return _pick_variant(rng, entries)
	if forced_group >= 0 and forced_group < group_count and rng.randf() < 0.75:
		return forced_group * group_size + rng.randi_range(0, group_size - 1)
	var warp_x := (_value_noise(position.x / 58.0 + 21.1, position.z / 58.0 + 67.3) - 0.5) * 22.0
	var warp_z := (_value_noise(position.x / 58.0 + 91.7, position.z / 58.0 + 14.9) - 0.5) * 22.0
	var stand_field := _value_noise((position.x + warp_x) / 48.0 + 3.7, (position.z + warp_z) / 48.0 + 29.5)
	var dominant := stand_field * float(group_count)
	var group_weights: Array[float] = []
	var total := 0.0
	for g in group_count:
		var rep: Dictionary = entries[g * group_size]
		var base_w := maxf(0.01, float(rep["weight"]))
		var dist := absf(float(g) + 0.5 - dominant)
		var stand_affinity := lerpf(0.18, 1.0, exp(-dist * dist * 1.9))
		var h_norm: float = rep["height_norm"]
		var habitat_affinity := lerpf(0.55, 1.45, 1.0 - absf(h_norm - lushness))
		var w := base_w * stand_affinity * habitat_affinity
		group_weights.append(w)
		total += w
	var chosen_group := group_count - 1
	var roll := rng.randf() * total
	for g in group_count:
		roll -= group_weights[g]
		if roll <= 0.0:
			chosen_group = g
			break
	return chosen_group * group_size + rng.randi_range(0, group_size - 1)


func _commit_batches(buckets: Dictionary, entries: Array[Dictionary], collision_layer: int) -> int:
	var count := 0
	if vegetation_player != null and not collidable_bushes:
		for key: Vector2i in buckets:
			var transforms: Array[Transform3D] = buckets[key]
			var buffer := PackedFloat32Array()
			for t in transforms:
				buffer.append_array(PackedFloat32Array([
					t.basis.x.x, t.basis.y.x, t.basis.z.x, t.origin.x,
					t.basis.x.y, t.basis.y.y, t.basis.z.y, t.origin.y,
					t.basis.x.z, t.basis.y.z, t.basis.z.z, t.origin.z,
				]))
			_cache_ichu_buffer(key.y % entries.size(), buffer)
			count += transforms.size()
		return count
	if sector_stream == null:
		for key: Vector2i in buckets:
			var transforms: Array[Transform3D] = buckets[key]
			if transforms.is_empty():
				continue
			var entry: Dictionary = entries[key.y % entries.size()]
			if key.y >= entries.size():
				entry = entry.duplicate()
				entry["material"] = entry["snow_material"]
			_create_batch(self, key, entry, transforms, collision_layer)
			count += transforms.size()
		return count

	var by_sector_variant := {}
	for key: Vector2i in buckets:
		var transforms: Array[Transform3D] = buckets[key]
		for transform in transforms:
			var path := sector_stream.sector_for_point(to_global(transform.origin))
			if not by_sector_variant.has(path):
				by_sector_variant[path] = {}
			var sector_variants: Dictionary = by_sector_variant[path]
			if not sector_variants.has(key.y):
				sector_variants[key.y] = [] as Array[Transform3D]
			(sector_variants[key.y] as Array[Transform3D]).append(transform)
			count += 1
	var sector_index := 0
	for path: String in by_sector_variant:
		var sector_variants: Dictionary = by_sector_variant[path]
		for variant_slot: int in sector_variants:
			var entry: Dictionary = entries[variant_slot % entries.size()]
			if variant_slot >= entries.size():
				entry = entry.duplicate()
				entry["material"] = entry["snow_material"]
			var batch_key := Vector2i(sector_index, variant_slot)
			var list: Array[Transform3D] = sector_variants[variant_slot]
			sector_stream.register_content(path, _create_batch.bind(batch_key, entry, list, collision_layer))
		sector_index += 1
	return count


func _create_batch(parent: Node3D, key: Vector2i, entry: Dictionary,
		transforms: Array[Transform3D], collision_layer: int) -> void:
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.mesh = entry["mesh"]
	multimesh.instance_count = transforms.size()
	var mesh_bounds := multimesh.mesh.get_aabb()
	var billboard_bounds := AABB()
	for index in transforms.size():
		var instance := transforms[index]
		multimesh.set_instance_transform(index, instance)
		if face_camera:
			var scale := instance.basis.get_scale()
			var expansion := 1.6 if outline_bush_cards else 1.0
			var radius := mesh_bounds.size.x * scale.x * 0.5 * expansion
			var half_height := mesh_bounds.size.y * scale.y * 0.5 * expansion
			var center := instance.origin + Vector3.UP * mesh_bounds.get_center().y * scale.y
			var extent := Vector3(radius, half_height, radius)
			var bounds := AABB(center - extent, extent * 2.0)
			billboard_bounds = bounds if index == 0 else billboard_bounds.merge(bounds)
	if face_camera:
		multimesh.custom_aabb = billboard_bounds
	var batch := MultiMeshInstance3D.new()
	batch.name = ("BushSector%02dVariant%d" if collidable_bushes else "GrassSector%02dVariant%d") % [key.x, key.y]
	batch.multimesh = multimesh
	batch.material_override = entry["material"]
	batch.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if visual_range_m > 0.0:
		batch.visibility_range_end = visual_range_m
		batch.visibility_range_end_margin = 24.0
	parent.add_child(batch)
	if collidable_bushes:
		_add_bush_colliders(batch, transforms, mesh_bounds, collision_layer)


func _add_bush_colliders(batch: MultiMeshInstance3D, transforms: Array[Transform3D],
		bounds: AABB, collision_layer: int) -> void:
	var body := StaticBody3D.new()
	body.name = "BushCollision"
	body.collision_layer = collision_layer
	body.collision_mask = 0
	body.set_meta("collision_role", "obstacle")
	batch.add_child(body)
	for instance in transforms:
		var scale := instance.basis.get_scale()
		var shape := CapsuleShape3D.new()
		# The old crossed cards spanned the same width on both horizontal axes.
		var depth := bounds.size.x if face_camera else bounds.size.z
		shape.radius = maxf(0.12, minf(bounds.size.x * scale.x, depth * scale.z) * 0.29)
		shape.height = maxf(shape.radius * 2.0, bounds.size.y * scale.y * 0.80)
		var collider := CollisionShape3D.new()
		collider.shape = shape
		collider.position = instance * Vector3(bounds.get_center().x, bounds.position.y, bounds.get_center().z)
		collider.position.y += shape.height * 0.5
		body.add_child(collider)


func _clear() -> void:
	set_process(false)
	_ichu_stage_generation += 1
	_ichu_cells.clear()
	_ichu_prepared.clear()
	_ichu_active.clear()
	_ichu_entries.clear()
	_ichu_pool.clear()
	_ichu_pool_root = null
	_ichu_cell_counts.clear()
	_ichu_active_instances = 0
	_ichu_pending_activations.clear()
	_ichu_pending_unloads.clear()
	_ichu_corridor_keep.clear()
	_ichu_last_stream_xz = Vector2.INF
	_ichu_last_player_xz = Vector2.INF
	_ichu_route_cursor = 0
	_perf_frame = {}
	for child in get_children():
		remove_child(child)
		child.queue_free()
