extends SceneTree
## Use --fixed-fps 60 for paired runs. See PLAN_BARRIDOS_240_RESULTADOS_8.md.
const Audit := preload("res://tests/rally/contact_prediction_audit.gd")

func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	var args := OS.get_cmdline_user_args()
	var control := args.has("--control")
	var path := "user://contact_control.json" if control else "user://contact_prediction.json"
	for arg in args:
		if arg.begins_with("--out="):
			path = arg.trim_prefix("--out=")
	var session = load("res://scenes/rally/cdi_stage1.tscn").instantiate()
	session.track_id = "cdi_stage1"
	session.session_mode = "single_stage"
	session.practice_mode = false
	session.event_seed = 4242
	root.add_child(session)
	for i in 2400:
		if session.session_ready:
			break
		await process_frame
	if not session.session_ready:
		quit(1)
		return
	if session.garage_panel != null and session.garage_panel.visible:
		session.garage_panel.close_garage(true)
	paused = false
	session.input_controller.set_physics_process(false)
	var v = session.vehicle
	var sim = v.simulation
	var audit := Audit.new()
	if args.has("--map"):
		audit.complexity_map = preload("res://scripts/physics/contact_complexity_map.gd").new()
		if not audit.complexity_map.load_stage(1):
			push_error("Missing or invalid SS01 contact map")
			quit(1)
			return
	if not control:
		sim.contact_audit = audit
	var schedule := []
	var mode := "original"
	for arg in args:
		if arg.begins_with("--wheel-contacts="):
			mode = arg.trim_prefix("--wheel-contacts=")
	if sim.fixed_60_contacts and not args.has("--test-fixed60") and mode == "original":
		sim.configure_contact_schedule(session.map_id, "original")
	if args.has("--test-fixed60"):
		if not sim.fixed_60_contacts or not control or sim.contact_scheduler != null:
			quit(1)
			return
		mode = "fixed60"
	if mode not in ["original", "fixed60"] and (sim.contact_scheduler == null or not control):
		push_error("Scheduled runs require --control and a valid map")
		quit(1)
		return
	var limits := args.has("--measure-results")
	if limits:
		if not control or sim.contact_scheduler != null:
			quit(1)
			return
		sim.wheel_result_stats.resize(19)
		sim.wheel_result_stats.fill(0)
	sim.profile_tire_transients = control
	var pose: Transform3D = v.global_transform
	var trace := []
	for i in 2760:
		await physics_frame
		if control and not sim.tire_transient_sample.is_empty():
			var a = sim.tire_transient_sample
			var sc = sim.contact_scheduler
			var chosen: int = sc.selected if sc != null else 0
			var guards: int = sc.guards if sc != null else 0
			var errors := []
			if mode == "shadow":
				for j in 4:
					if (chosen & (1 << j)) == 0:
						continue
					var c: Dictionary = sim.last_contacts[j]
					var f: Dictionary = sc.forecasts[j]
					if not c.hit or c.collider != f.collider or not c.barrier_hits.is_empty() or c.collision_count != 1:
						errors.append([-1, -1])
					else:
						errors.append([absf(c.distance - f.distance) * 1000.0, rad_to_deg(c.normal.angle_to(f.normal))])
			schedule.append([i, a[1], a[2], sim.contact_query_count, chosen, sim.predicted_wheels, guards, errors, a[0]])
			if mode == "fixed60":
				schedule[-1].append(sim.held_wheels)
			if limits:
				schedule[-1].append(sim.wheel_result_stats.duplicate())
				sim.wheel_result_stats.fill(0)
		var barriers := []
		for hits in sim.last_barrier_hits:
			barriers.append(hits.size())
		trace.append([var_to_str(v.global_transform), var_to_str(v.linear_velocity), var_to_str(v.angular_velocity),
			sim.wheel_loads.duplicate(), sim.wheel_spins.duplicate(), sim.wheel_surfaces.duplicate(),
			sim.contact_query_count, sim.contact_overlap_query_count, barriers, v.body_contact_audio.duplicate(true)])
		if limits:
			var supports := []
			for c in sim.last_contacts:
				supports.append([c.get("hit", false), c.get("position"), c.get("normal"),
					c.get("safe_fraction"), c.get("collision_count"), c.get("support_index"),
					str(c.collider.name) if c.get("collider") != null else ""])
			trace[-1].append(supports)
		if i == 360:
			v.current_gear = 1
			audit.phase = "drive"
		if i == 2400:
			audit.phase = "drop"
			var drop := pose
			drop.origin.y += 1.8
			v._reset_to_transform(drop)
		v.throttle_input = 0.85 if i >= 360 and i < 2400 else 0.0
		v.handbrake_input = 1.0 if i < 360 else 0.0
	sim.contact_audit = null
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null or sim.tandem_cam_enabled or Engine.physics_ticks_per_second != 120 or (not control and audit.rows.is_empty()):
		push_error("Invalid output or physics configuration")
		quit(1)
		return
	file.store_string(JSON.stringify({"limit": sim.wheel_result_limit, "retry": sim.wheel_result_retry, "mode": mode, "schedule": schedule, "car": v.scene_file_path, "trace": trace, "rows": audit.rows}, "", true, true))
	file.close()
	print("CONTACT_AUDIT ", ProjectSettings.globalize_path(path), " ticks=", audit.rows.size())
	quit()
