extends SceneTree
## Phase 0 reproducible render & streaming benchmark for CDI stages (SS01-SS04).
##
## Usage examples (from repo root):
##   godot --path game --rendering-method mobile --script res://tests/rally/cdi_render_stream_benchmark.gd -- --stage=cdi_stage1 --scenario=fast_180 --duration=90 --warm-runs=3 --out=../phase0_ss01_fast180.json
##   godot --headless --path game --script res://tests/rally/cdi_render_stream_benchmark.gd -- --stage=cdi_stage1 --scenario=start_dense --duration=5 --warm-runs=1

const STAGE_SCENES := {
	"cdi_stage1": "res://scenes/rally/cdi_stage1.tscn",
	"cdi_stage2": "res://scenes/rally/cdi_stage2.tscn",
	"cdi_stage3": "res://scenes/rally/cdi_stage3.tscn",
	"cdi_stage4": "res://scenes/rally/cdi_stage4.tscn",
}

var _stage_id: String = "cdi_stage1"
var _scenario: String = "start_dense"
var _duration_s: float = 15.0
var _warm_runs: int = 1
var _seed: int = 4242
var _vsync_off: bool = true
var _out_path: String = ""
var _hide_family: String = "none"
var _measure_overhead: bool = false
var _include_samples: bool = false


func _initialize() -> void:
	_parse_args()
	call_deferred("_run")


func _parse_args() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--stage="):
			_stage_id = arg.trim_prefix("--stage=")
		elif arg.begins_with("--scenario="):
			_scenario = arg.trim_prefix("--scenario=")
		elif arg.begins_with("--duration="):
			_duration_s = maxf(1.0, float(arg.trim_prefix("--duration=")))
		elif arg.begins_with("--warm-runs="):
			_warm_runs = maxi(0, int(arg.trim_prefix("--warm-runs=")))
		elif arg.begins_with("--seed="):
			_seed = int(arg.trim_prefix("--seed="))
		elif arg.begins_with("--vsync="):
			_vsync_off = arg.trim_prefix("--vsync=").to_lower() != "on"
		elif arg.begins_with("--out="):
			_out_path = arg.trim_prefix("--out=")
		elif arg.begins_with("--hide="):
			_hide_family = arg.trim_prefix("--hide=").to_lower()
		elif arg == "--control-overhead":
			_measure_overhead = true
		elif arg == "--include-samples":
			_include_samples = true


func _collect_git_metadata() -> Dictionary:
	var rev_out: Array = []
	var rev_code := OS.execute("git", ["rev-parse", "--short", "HEAD"], rev_out, true)
	var status_out: Array = []
	var status_code := OS.execute("git", ["status", "--short"], status_out, true)
	var dirty_lines: Array[String] = []
	if status_code == 0 and not status_out.is_empty():
		for line in str(status_out[0]).split("\n", false):
			var trimmed := line.strip_edges()
			if not trimmed.is_empty():
				dirty_lines.append(trimmed)
	return {
		"revision": str(rev_out[0]).strip_edges() if rev_code == 0 and not rev_out.is_empty() else "unknown",
		"dirty": not dirty_lines.is_empty(),
		"dirty_files_count": dirty_lines.size(),
		"dirty_files": dirty_lines,
	}


func _collect_environment_metadata() -> Dictionary:
	var vp_size := root.size if root != null else Vector2i.ZERO
	var vsync_mode := -1
	if DisplayServer.get_name() != "headless":
		vsync_mode = DisplayServer.window_get_vsync_mode()
	return {
		"timestamp_utc": Time.get_datetime_string_from_system(true),
		"git": _collect_git_metadata(),
		"godot_version": Engine.get_version_info(),
		"display_server": DisplayServer.get_name(),
		"rendering_method": str(ProjectSettings.get_setting("rendering/renderer/rendering_method", "")),
		"gpu_name": RenderingServer.get_video_adapter_name(),
		"gpu_vendor": RenderingServer.get_video_adapter_vendor(),
		"gpu_api_version": RenderingServer.get_video_adapter_api_version(),
		"viewport_resolution": [vp_size.x, vp_size.y],
		"vsync_mode": vsync_mode,
		"max_fps": Engine.max_fps,
		"physics_ticks_per_second": Engine.physics_ticks_per_second,
		"physics_engine": str(ProjectSettings.get_setting("physics/3d/physics_engine", "")),
		"rust_grass_planner_available": ClassDB.class_exists(&"RustStageGrassPlanner"),
		"rust_gis_sampler_available": ClassDB.class_exists(&"RustGisSampler"),
		"stage_id": _stage_id,
		"scenario": _scenario,
		"duration_s": _duration_s,
		"warm_runs": _warm_runs,
		"seed": _seed,
		"hide_family": _hide_family,
	}


func _collect_population_reference(session: RallyRussiaStageSession) -> Dictionary:
	var grass := session.get_node_or_null("StageGrass")
	var bushes := session.get_node_or_null("StageBushes")
	var props := session.get_node_or_null("StageProps")
	var stream := session.get_node_or_null("TrackVisual/VisualSectorStream") as RallyVisualSectorStream
	var grass_summary: Dictionary = grass.call("get_population_summary") if grass != null and grass.has_method("get_population_summary") else {}
	var grass_height: Dictionary = grass.get_meta("height_stats", {}) if grass != null else {}
	var bush_height: Dictionary = bushes.get_meta("height_stats", {}) if bushes != null else {}
	var prop_counts: Dictionary = props.get_meta("counts", {}) if props != null else {}
	return {
		"grass": grass_summary,
		"grass_height_stats": grass_height,
		"grass_snow_skipped": int(grass.get_meta("snow_skipped", 0)) if grass != null else 0,
		"grass_snow_placed": int(grass.get_meta("snow_placed", 0)) if grass != null else 0,
		"bushes_height_stats": bush_height,
		"props_counts": prop_counts,
		"total_sectors": stream._sectors.size() if stream != null else 0,
		"initial_active_sectors": stream._active.size() if stream != null else 0,
		"procedural_weather_active": session.event_weather.procedural_active if session.event_weather != null else false,
	}


func _apply_diagnostic_hide(session: RallyRussiaStageSession, mode: String) -> Dictionary:
	var grass := session.get_node_or_null("StageGrass") as Node3D
	var bushes := session.get_node_or_null("StageBushes") as Node3D
	var stream := session.get_node_or_null("TrackVisual/VisualSectorStream") as RallyVisualSectorStream
	var saved_outlines: Array = []
	if grass != null:
		grass.visible = (mode != "ichu")
	if mode == "addon" or mode == "billboard":
		if grass != null:
			var entries: Array = grass.get("_ichu_entries")
			var hide_billboard := (mode == "billboard")
			for page in grass.get_children():
				for batch in page.get_children():
					if batch is MultiMeshInstance3D and (batch as MultiMeshInstance3D).multimesh != null:
						var mat: Material = (batch as MultiMeshInstance3D).material_override
						var is_bb := false
						for e in entries:
							if e.get("material") == mat:
								is_bb = bool(e.get("billboard", false))
								break
						(batch as MultiMeshInstance3D).visible = (is_bb != hide_billboard)
	if stream != null:
		for child in stream.find_children("BushSector*", "MultiMeshInstance3D", true, false):
			var mi := child as MultiMeshInstance3D
			if mode == "bushes":
				mi.visible = false
			elif mode == "outlines":
				var mat := mi.material_override as ShaderMaterial
				if mat != null and mat.next_pass != null:
					saved_outlines.append([mat, mat.next_pass])
					mat.next_pass = null
			else:
				mi.visible = true
		for group_name in ["Stones", "TalusStones"]:
			for node in stream.find_children(group_name, "Node3D", true, false):
				(node as Node3D).visible = (mode != "rocks")
	return {"saved_outlines": saved_outlines}


func _restore_diagnostic_hide(session: RallyRussiaStageSession, state: Dictionary) -> void:
	for pair in state.get("saved_outlines", []):
		var mat := pair[0] as ShaderMaterial
		if mat != null:
			mat.next_pass = pair[1]
	var grass := session.get_node_or_null("StageGrass") as Node3D
	if grass != null:
		grass.visible = true
		for page in grass.get_children():
			for batch in page.get_children():
				if batch is MultiMeshInstance3D:
					(batch as MultiMeshInstance3D).visible = ((batch as MultiMeshInstance3D).multimesh != null)
	var stream := session.get_node_or_null("TrackVisual/VisualSectorStream") as RallyVisualSectorStream
	if stream != null:
		for child in stream.find_children("BushSector*", "MultiMeshInstance3D", true, false):
			(child as MultiMeshInstance3D).visible = true
		for group_name in ["Stones", "TalusStones"]:
			for node in stream.find_children(group_name, "Node3D", true, false):
				(node as Node3D).visible = true


func _sample_route_pose(course: RallyStageProgress, station_m: float) -> Dictionary:
	var dists := course.route_distances
	var pts := course.points
	var total := float(dists[-1])
	var s := clampf(station_m, 0.0, total)
	var idx := clampi(dists.bsearch(s) - 1, 0, pts.size() - 2)
	var seg_len := maxf(0.0001, float(dists[idx + 1] - dists[idx]))
	var t := clampf((s - float(dists[idx])) / seg_len, 0.0, 1.0)
	var pos := pts[idx].lerp(pts[idx + 1], t)
	var fwd := pts[idx + 1] - pts[idx]
	fwd.y = 0.0
	if fwd.length_squared() < 1e-6:
		fwd = Vector3.FORWARD
	else:
		fwd = fwd.normalized()
	return {"position": pos, "forward": fwd, "station_m": s, "total_m": total}


func _place_frozen_vehicle(
	session: RallyRussiaStageSession,
	stream: RallyVisualSectorStream,
	pose: Dictionary,
	velocity_vec: Vector3,
	snap_camera: bool = false,
) -> void:
	var pos: Vector3 = pose["position"] + Vector3.UP * 0.45
	var fwd: Vector3 = pose["forward"]
	session.vehicle.freeze = true
	session.vehicle.global_position = pos
	session.vehicle.look_at(pos + fwd * 10.0, Vector3.UP)
	if stream != null:
		stream.set_prediction_velocity_override(true, velocity_vec)
	var grass_node := session.get_node_or_null("StageGrass")
	if grass_node != null and grass_node.has_method("set_prediction_velocity_override"):
		grass_node.call("set_prediction_velocity_override", true, velocity_vec)
	if snap_camera and session.camera_rig != null:
		session.camera_rig.snap_to_target()


func _record_frame_sample(
	samples: Array[Dictionary],
	frame_idx: int,
	t_ms: float,
	frame_ms: float,
	station_m: float,
	speed_m_s: float,
	vp_rid: RID,
	stream: RallyVisualSectorStream,
	grass: Node,
	bushes: Node,
) -> void:
	var s_perf: Dictionary = stream.consume_perf_frame() if stream != null else {}
	var g_perf: Dictionary = grass.call("consume_perf_frame") if grass != null and grass.has_method("consume_perf_frame") else {}
	var b_perf: Dictionary = bushes.call("consume_perf_frame") if bushes != null and bushes.has_method("consume_perf_frame") else {}
	var sector_tick_us := int(s_perf.get("tick_total_us", 0))
	var grass_total_us := int(g_perf.get("process_total_us", 0))
	var bushes_total_us := int(b_perf.get("process_total_us", 0))
	var gpu_ms := RenderingServer.viewport_get_measured_render_time_gpu(vp_rid) if vp_rid.is_valid() else 0.0
	var cpu_render_ms := RenderingServer.viewport_get_measured_render_time_cpu(vp_rid) if vp_rid.is_valid() else 0.0
	var draw_calls := RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)
	var primitives := RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)
	samples.append({
		"f": frame_idx,
		"t_ms": snappedf(t_ms, 0.01),
		"station_m": snappedf(station_m, 0.1),
		"speed_m_s": snappedf(speed_m_s, 0.1),
		"frame_ms": snappedf(frame_ms, 0.001),
		"gpu_ms": snappedf(gpu_ms, 0.001),
		"cpu_render_ms": snappedf(cpu_render_ms, 0.001),
		"stream_main_us": sector_tick_us + grass_total_us + bushes_total_us,
		"sector_tick_us": sector_tick_us,
		"sector_attach_us": int(s_perf.get("attach_total_us", 0)),
		"sector_instantiate_us": int(s_perf.get("attach_instantiate_us", 0)),
		"sector_adjust_us": int(s_perf.get("attach_adjust_us", 0)),
		"sector_factories_us": int(s_perf.get("attach_factories_us", 0)),
		"sector_release_us": int(s_perf.get("release_us", 0)),
		"sectors_attached": int(s_perf.get("sectors_attached", 0)),
		"sectors_released": int(s_perf.get("sectors_released", 0)),
		"sector_objects_created": int(s_perf.get("objects_created", 0)),
		"active_sectors": int(s_perf.get("active_sectors", stream._active.size() if stream != null else 0)),
		"pending_requests": int(s_perf.get("pending_requests", 0)),
		"oldest_pending_age_ms": snappedf(float(s_perf.get("oldest_pending_age_ms", 0.0)), 0.01),
		"sector_events": s_perf.get("sector_events", []),
		"grass_total_us": grass_total_us,
		"grass_uniform_us": int(g_perf.get("uniform_update_us", 0)),
		"grass_unload_us": int(g_perf.get("unload_us", 0)),
		"grass_load_us": int(g_perf.get("load_us", 0)),
		"grass_cells_loaded": int(g_perf.get("cells_loaded", 0)),
		"grass_cells_unloaded": int(g_perf.get("cells_unloaded", 0)),
		"grass_batches_created": int(g_perf.get("batches_created", 0)),
		"grass_bytes_uploaded": int(g_perf.get("bytes_uploaded", 0)),
		"grass_pool_expansions": int(g_perf.get("pool_expansions", 0)),
		"grass_pool_reuses": int(g_perf.get("pool_reuses", 0)),
		"grass_visible_unprepared": int(g_perf.get("visible_unprepared", 0)),
		"grass_active_cells": int(g_perf.get("active_cells", 0)),
		"grass_active_instances": int(g_perf.get("active_instances", 0)),
		"bushes_total_us": bushes_total_us,
		"draw_calls": draw_calls,
		"primitives": primitives,
		"mem_static_mb": snappedf(Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0, 0.01),
		"vram_mb": snappedf(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0, 0.01),
		"objects_count": int(Performance.get_monitor(Performance.OBJECT_COUNT)),
		"nodes_count": int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)),
	})


static func _percentile(sorted_vals: Array[float], p: float) -> float:
	if sorted_vals.is_empty():
		return 0.0
	var idx := clampi(int(ceil(p * float(sorted_vals.size()))) - 1, 0, sorted_vals.size() - 1)
	return sorted_vals[idx]


static func _metric_summary(values: Array[float]) -> Dictionary:
	if values.is_empty():
		return {"p50": 0.0, "p95": 0.0, "p99": 0.0, "max": 0.0, "mean": 0.0}
	var sorted := values.duplicate()
	sorted.sort()
	var sum := 0.0
	for v in sorted:
		sum += v
	return {
		"p50": snappedf(_percentile(sorted, 0.50), 0.001),
		"p95": snappedf(_percentile(sorted, 0.95), 0.001),
		"p99": snappedf(_percentile(sorted, 0.99), 0.001),
		"max": snappedf(sorted[-1], 0.001),
		"mean": snappedf(sum / float(sorted.size()), 0.001),
	}


func _summarize_samples(samples: Array[Dictionary], extra: Dictionary = {}) -> Dictionary:
	var frame_ms_arr: Array[float] = []
	var gpu_ms_arr: Array[float] = []
	var stream_ms_arr: Array[float] = []
	var sector_attach_ms_arr: Array[float] = []
	var grass_load_ms_arr: Array[float] = []
	var draw_calls_arr: Array[float] = []
	var primitives_arr: Array[float] = []
	var crossing_frame_ms: Array[float] = []
	var steady_frame_ms: Array[float] = []

	var over_16 := 0
	var over_25 := 0
	var over_33 := 0
	var over_33_stream := 0
	var total_sectors_attached := 0
	var total_sectors_released := 0
	var total_grass_cells_loaded := 0
	var total_grass_cells_unloaded := 0
	var total_grass_batches := 0
	var total_grass_bytes := 0
	var total_grass_pool_expansions := 0
	var total_grass_pool_reuses := 0
	var total_grass_visible_unprepared := 0
	var max_pending := 0
	var max_pending_age_ms := 0.0
	var max_ram_mb := 0.0
	var max_vram_mb := 0.0
	var max_objects := 0
	var crossing_countdown := 0

	for s in samples:
		var fms := float(s["frame_ms"])
		var gms := float(s["gpu_ms"])
		var sms := float(s["stream_main_us"]) / 1000.0
		frame_ms_arr.append(fms)
		gpu_ms_arr.append(gms)
		stream_ms_arr.append(sms)
		draw_calls_arr.append(float(s["draw_calls"]))
		primitives_arr.append(float(s["primitives"]))
		if int(s["sectors_attached"]) > 0:
			sector_attach_ms_arr.append(float(s["sector_attach_us"]) / 1000.0)
		if int(s["grass_cells_loaded"]) > 0:
			grass_load_ms_arr.append(float(s["grass_load_us"]) / 1000.0)
		if fms > 16.67:
			over_16 += 1
		if fms > 25.0:
			over_25 += 1
		if fms > 33.33:
			over_33 += 1
			if int(s["sectors_attached"]) > 0 or int(s["sectors_released"]) > 0 \
					or int(s["grass_cells_loaded"]) > 0 or int(s["grass_cells_unloaded"]) > 0:
				over_33_stream += 1
		var is_crossing := int(s["sectors_attached"]) > 0 or int(s["sectors_released"]) > 0
		if is_crossing:
			crossing_countdown = 6 # crossing frame + 5 following frames
		if crossing_countdown > 0:
			crossing_frame_ms.append(fms)
			crossing_countdown -= 1
		else:
			steady_frame_ms.append(fms)
		total_sectors_attached += int(s["sectors_attached"])
		total_sectors_released += int(s["sectors_released"])
		total_grass_cells_loaded += int(s["grass_cells_loaded"])
		total_grass_cells_unloaded += int(s["grass_cells_unloaded"])
		total_grass_batches += int(s["grass_batches_created"])
		total_grass_bytes += int(s["grass_bytes_uploaded"])
		total_grass_pool_expansions += int(s.get("grass_pool_expansions", 0))
		total_grass_pool_reuses += int(s.get("grass_pool_reuses", 0))
		total_grass_visible_unprepared += int(s.get("grass_visible_unprepared", 0))
		max_pending = maxi(max_pending, int(s["pending_requests"]))
		max_pending_age_ms = maxf(max_pending_age_ms, float(s["oldest_pending_age_ms"]))
		max_ram_mb = maxf(max_ram_mb, float(s["mem_static_mb"]))
		max_vram_mb = maxf(max_vram_mb, float(s["vram_mb"]))
		max_objects = maxi(max_objects, int(s["objects_count"]))

	var worst := samples.duplicate()
	worst.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["frame_ms"]) > float(b["frame_ms"]))
	var top10: Array[Dictionary] = []
	for i in mini(10, worst.size()):
		var w: Dictionary = worst[i]
		top10.append({
			"f": w["f"],
			"station_m": w["station_m"],
			"frame_ms": w["frame_ms"],
			"gpu_ms": w["gpu_ms"],
			"stream_main_ms": snappedf(float(w["stream_main_us"]) / 1000.0, 0.001),
			"sectors_attached": w["sectors_attached"],
			"sectors_released": w["sectors_released"],
			"grass_cells_loaded": w["grass_cells_loaded"],
			"sector_events": w["sector_events"],
		})

	var summary := {
		"frames": samples.size(),
		"frame_ms": _metric_summary(frame_ms_arr),
		"gpu_ms": _metric_summary(gpu_ms_arr),
		"stream_main_ms": _metric_summary(stream_ms_arr),
		"sector_attach_ms": _metric_summary(sector_attach_ms_arr),
		"grass_load_ms": _metric_summary(grass_load_ms_arr),
		"draw_calls": _metric_summary(draw_calls_arr),
		"primitives": _metric_summary(primitives_arr),
		"crossing_plus_5_frame_ms": _metric_summary(crossing_frame_ms),
		"steady_frame_ms": _metric_summary(steady_frame_ms),
		"frames_over_16_67ms": over_16,
		"frames_over_25ms": over_25,
		"frames_over_33_33ms": over_33,
		"frames_over_33_33ms_stream": over_33_stream,
		"sectors_attached": total_sectors_attached,
		"sectors_released": total_sectors_released,
		"grass_cells_loaded": total_grass_cells_loaded,
		"grass_cells_unloaded": total_grass_cells_unloaded,
		"grass_batches_created": total_grass_batches,
		"grass_bytes_uploaded": total_grass_bytes,
		"grass_pool_expansions": total_grass_pool_expansions,
		"grass_pool_reuses": total_grass_pool_reuses,
		"grass_visible_unprepared": total_grass_visible_unprepared,
		"max_pending_requests": max_pending,
		"max_pending_age_ms": snappedf(max_pending_age_ms, 0.01),
		"max_ram_mb": snappedf(max_ram_mb, 0.01),
		"max_vram_mb": snappedf(max_vram_mb, 0.01),
		"max_objects": max_objects,
		"worst_10_frames": top10,
	}
	for k in extra:
		summary[k] = extra[k]
	if _include_samples:
		summary["samples"] = samples
	return summary


func _run_station_drive(
	session: RallyRussiaStageSession,
	stream: RallyVisualSectorStream,
	grass: Node,
	bushes: Node,
	vp_rid: RID,
	scenario_name: String,
	duration_s: float,
	log_samples: bool = true,
) -> Dictionary:
	var course := session.course
	var total_m := float(course.route_distances[-1])
	var samples: Array[Dictionary] = []
	var station_m := 0.0
	var dir := 1.0
	var target_speed_m_s := 25.0 # 90 km/h default
	match scenario_name:
		"start_dense":
			station_m = 0.0
			target_speed_m_s = 25.0
		"fast_180":
			station_m = 0.0
			target_speed_m_s = 50.0 # 180 km/h
		"hairpin_reverse":
			station_m = minf(600.0, total_m * 0.15)
			target_speed_m_s = 22.0
		"ss04_snow":
			station_m = 0.0
			target_speed_m_s = maxf(30.0, total_m / maxf(duration_s, 1.0))
		"fixed_camera":
			station_m = 20.0
			target_speed_m_s = 12.0
		"loop_memory":
			station_m = 0.0
			target_speed_m_s = 50.0

	var init_pose := _sample_route_pose(course, station_m)
	_place_frozen_vehicle(session, stream, init_pose, init_pose["forward"] * target_speed_m_s, true)
	# Settle 5 frames before timed measurement so initial teleport is separated.
	for _i in 5:
		await process_frame
	if stream != null:
		stream.consume_perf_frame()
	if grass != null and grass.has_method("consume_perf_frame"):
		grass.call("consume_perf_frame")
	if bushes != null and bushes.has_method("consume_perf_frame"):
		bushes.call("consume_perf_frame")

	var fixed_cam: Camera3D = null
	var prev_cam: Camera3D = null
	if scenario_name == "fixed_camera":
		prev_cam = root.get_camera_3d()
		fixed_cam = Camera3D.new()
		fixed_cam.name = "BenchmarkFixedCamera"
		session.add_child(fixed_cam)
		var cam_pose := _sample_route_pose(course, station_m)
		fixed_cam.global_position = cam_pose["position"] - cam_pose["forward"] * 8.0 + Vector3.UP * 3.0
		fixed_cam.look_at(cam_pose["position"] + cam_pose["forward"] * 25.0 + Vector3.UP * 1.2, Vector3.UP)
		fixed_cam.current = true

	var start_us := Time.get_ticks_usec()
	var prev_us := start_us
	var prev_pos := session.vehicle.global_position
	var frame_idx := 0
	var vel_err_sum := 0.0
	var vel_err_max := 0.0
	var vel_checks := 0
	var phase_timer := 0.0
	var control_frame_ms: Array[float] = []

	while true:
		await process_frame
		var now_us := Time.get_ticks_usec()
		var dt_s := float(now_us - prev_us) / 1_000_000.0
		var frame_ms := dt_s * 1000.0
		var elapsed_s := float(now_us - start_us) / 1_000_000.0
		prev_us = now_us
		if elapsed_s >= duration_s:
			break

		var step_dt := clampf(dt_s, 0.001, 0.05)
		var speed_m_s := target_speed_m_s
		if scenario_name == "hairpin_reverse":
			phase_timer += step_dt
			var cycle := fmod(phase_timer, 12.0)
			if cycle < 4.5:
				dir = 1.0
				speed_m_s = 24.0
			elif cycle < 6.0:
				dir = 1.0
				speed_m_s = 2.0
			elif cycle < 9.5:
				dir = -1.0
				speed_m_s = 14.0
			else:
				dir = 1.0
				speed_m_s = 20.0
		elif scenario_name == "loop_memory":
			# Jump between start and finish zones every 1/3 of duration to test memory stability.
			var third := duration_s / 3.0
			if frame_idx > 0 and int(elapsed_s / third) != int((elapsed_s - step_dt) / third):
				station_m = total_m - 250.0 if station_m < total_m * 0.5 else 0.0
				dir = -1.0 if station_m > total_m * 0.5 else 1.0

		station_m += dir * speed_m_s * step_dt
		if station_m >= total_m - 15.0:
			station_m = total_m - 15.0
			dir = -1.0
		elif station_m <= 5.0:
			station_m = 5.0
			dir = 1.0

		var pose := _sample_route_pose(course, station_m)
		var pred_vel: Vector3 = pose["forward"] * (dir * speed_m_s)
		_place_frozen_vehicle(session, stream, pose, pred_vel, false)

		if frame_idx > 1 and scenario_name != "loop_memory":
			var actual_speed := (session.vehicle.global_position - prev_pos).length() / maxf(step_dt, 0.0001)
			var err := absf(actual_speed - speed_m_s)
			vel_err_sum += err
			vel_err_max = maxf(vel_err_max, err)
			vel_checks += 1
		prev_pos = session.vehicle.global_position

		if log_samples:
			_record_frame_sample(samples, frame_idx, elapsed_s * 1000.0, frame_ms, station_m, dir * speed_m_s, vp_rid, stream, grass, bushes)
		else:
			control_frame_ms.append(frame_ms)
		frame_idx += 1

	if fixed_cam != null:
		fixed_cam.queue_free()
		if prev_cam != null and is_instance_valid(prev_cam):
			prev_cam.current = true
	if stream != null:
		stream.set_prediction_velocity_override(false, Vector3.ZERO)
	if grass != null and grass.has_method("set_prediction_velocity_override"):
		grass.call("set_prediction_velocity_override", false, Vector3.ZERO)

	if not log_samples:
		return {"frames": control_frame_ms.size(), "frame_ms": _metric_summary(control_frame_ms)}
	return _summarize_samples(samples, {
		"velocity_prediction_mean_err_m_s": snappedf(vel_err_sum / float(maxi(vel_checks, 1)), 0.01),
		"velocity_prediction_max_err_m_s": snappedf(vel_err_max, 0.01),
	})


func _run_static_isolation(
	session: RallyRussiaStageSession,
	stream: RallyVisualSectorStream,
	grass: Node,
	bushes: Node,
	vp_rid: RID,
) -> Dictionary:
	var pose := _sample_route_pose(session.course, 120.0)
	_place_frozen_vehicle(session, stream, pose, Vector3.ZERO, true)
	for _i in 15:
		await process_frame
	var modes := ["none", "ichu", "addon", "billboard", "bushes", "outlines", "rocks"]
	var results := {}
	for mode in modes:
		var state := _apply_diagnostic_hide(session, mode)
		for _i in 10:
			await process_frame
		if stream != null:
			stream.consume_perf_frame()
		if grass != null and grass.has_method("consume_perf_frame"):
			grass.call("consume_perf_frame")
		var samples: Array[Dictionary] = []
		var start_us := Time.get_ticks_usec()
		var prev_us := start_us
		for f in 120:
			await process_frame
			var now_us := Time.get_ticks_usec()
			var frame_ms := float(now_us - prev_us) / 1000.0
			prev_us = now_us
			_record_frame_sample(samples, f, float(now_us - start_us) / 1000.0, frame_ms, 120.0, 0.0, vp_rid, stream, grass, bushes)
		results[mode] = _summarize_samples(samples)
		_restore_diagnostic_hide(session, state)
	return results


func _run() -> void:
	if DisplayServer.get_name() != "headless" and _vsync_off:
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0

	var vp_rid := root.get_viewport_rid()
	if vp_rid.is_valid():
		RenderingServer.viewport_set_measure_render_time(vp_rid, true)

	var scene_path: String = str(STAGE_SCENES.get(_stage_id, ""))
	if scene_path.is_empty():
		push_error("Unknown CDI stage: " + _stage_id)
		quit(1)
		return

	var load_t0 := Time.get_ticks_usec()
	var packed := load(scene_path) as PackedScene
	var session := packed.instantiate() as RallyRussiaStageSession
	session.track_id = _stage_id
	session.session_mode = "single_stage"
	session.practice_mode = false
	session.event_seed = _seed
	root.add_child(session)
	for _f in range(2400):
		if session.session_ready and session.has_node("StageBushes"):
			break
		await process_frame
	if not session.session_ready:
		push_error("Session failed to become ready for " + _stage_id)
		quit(1)
		return
	var load_ms := float(Time.get_ticks_usec() - load_t0) / 1000.0

	if session.garage_panel != null and session.garage_panel.visible:
		session.garage_panel.close_garage(true)
	paused = false

	var stream := session.get_node_or_null("TrackVisual/VisualSectorStream") as RallyVisualSectorStream
	var grass := session.get_node_or_null("StageGrass")
	var bushes := session.get_node_or_null("StageBushes")
	if stream != null:
		stream.perf_telemetry_enabled = true
	if grass != null:
		grass.set("perf_telemetry_enabled", true)
	if bushes != null:
		bushes.set("perf_telemetry_enabled", true)

	# Capture startup / first-frame settle spikes separately.
	var startup_samples: Array[Dictionary] = []
	var st_start := Time.get_ticks_usec()
	var st_prev := st_start
	for f in 30:
		await process_frame
		var now_us := Time.get_ticks_usec()
		_record_frame_sample(startup_samples, f, float(now_us - st_start) / 1000.0,
			float(now_us - st_prev) / 1000.0, 0.0, 0.0, vp_rid, stream, grass, bushes)
		st_prev = now_us

	var hide_state := {}
	if _hide_family != "none":
		hide_state = _apply_diagnostic_hide(session, _hide_family)

	var report := {
		"environment": _collect_environment_metadata(),
		"population_reference": _collect_population_reference(session),
		"startup": {
			"session_load_ms": snappedf(load_ms, 0.01),
			"first_30_frames": _summarize_samples(startup_samples),
		},
		"runs": {},
	}

	if _scenario == "static_isolation":
		report["runs"]["static_isolation"] = await _run_static_isolation(session, stream, grass, bushes, vp_rid)
	else:
		var scenario_list: Array[String] = []
		if _scenario == "all":
			scenario_list = ["start_dense", "fast_180", "hairpin_reverse", "fixed_camera", "loop_memory"]
		else:
			scenario_list = [_scenario]
		for sc in scenario_list:
			var sc_runs: Dictionary = {}
			sc_runs["cold"] = await _run_station_drive(session, stream, grass, bushes, vp_rid, sc, _duration_s, true)
			var warm_list: Array[Dictionary] = []
			for w in _warm_runs:
				warm_list.append(await _run_station_drive(session, stream, grass, bushes, vp_rid, sc, _duration_s, true))
			sc_runs["warm"] = warm_list
			if _measure_overhead:
				if stream != null:
					stream.perf_telemetry_enabled = false
				if grass != null:
					grass.set("perf_telemetry_enabled", false)
				if bushes != null:
					bushes.set("perf_telemetry_enabled", false)
				sc_runs["control_no_logging"] = await _run_station_drive(session, stream, grass, bushes, vp_rid, sc, minf(_duration_s, 10.0), false)
				if stream != null:
					stream.perf_telemetry_enabled = true
				if grass != null:
					grass.set("perf_telemetry_enabled", true)
				if bushes != null:
					bushes.set("perf_telemetry_enabled", true)
			report["runs"][sc] = sc_runs

	if _hide_family != "none":
		_restore_diagnostic_hide(session, hide_state)

	if not _out_path.is_empty():
		var file := FileAccess.open(_out_path, FileAccess.WRITE)
		if file != null:
			file.store_string(JSON.stringify(report, "\t"))
			file.close()
			print("CDI_BENCHMARK_SAVED path=", _out_path)
		else:
			push_error("Could not write benchmark report to " + _out_path)

	print("CDI_BENCHMARK_SUMMARY ", JSON.stringify({
		"stage": _stage_id,
		"scenario": _scenario,
		"display": report["environment"]["display_server"],
		"gpu": report["environment"]["gpu_name"],
		"load_ms": report["startup"]["session_load_ms"],
		"population": report["population_reference"]["grass"],
		"props": report["population_reference"]["props_counts"],
		"runs": report["runs"],
	}))

	session.queue_free()
	await process_frame
	await process_frame
	quit(0)
