extends SceneTree

const Loader = preload("res://scripts/rally/rally_stage_loader.gd")
const Controller = preload("res://scripts/rally/rally_pacenote_controller.gd")
const Hud = preload("res://scripts/rally/cmr2_pacenote_hud.gd")


func _initialize() -> void:
	call_deferred("run")


func run() -> void:
	var loader := Loader.new()
	var total_calls := 0
	var total_samples := 0

	for idx in range(1, 9):
		var stage_id := "cdi_stage%d" % idx
		var resolved := loader.resolve(stage_id)
		assert(not resolved.is_empty(), stage_id + " resolve failed: " + loader.error)
		var is_reverse := bool(resolved.get("reverse_route", false))
		assert(is_reverse == (idx >= 5), stage_id + " reverse_route mismatch")

		var pacenotes_path := str(resolved.paths.pacenotes)
		assert(pacenotes_path.ends_with("/%s.json" % stage_id),
			stage_id + " expected own pacenotes file, got " + pacenotes_path)

		var route_doc: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(str(resolved.paths.route)))
		var points: Array[Vector3] = []
		for p in route_doc.get("points", []):
			points.append(Vector3(float(p[0]), float(p[1]), float(p[2])))
		if is_reverse:
			points.reverse()
		assert(points.size() >= 100, stage_id + " route too short")

		var ctrl := Controller.new()
		root.add_child(ctrl)
		var hud := Hud.new()
		root.add_child(hud)
		ctrl.set_hud(hud)

		var ok := ctrl.configure(pacenotes_path, points if is_reverse else [])
		assert(ok, stage_id + " controller.configure failed")
		assert(ctrl.call_table.size() >= 20, stage_id + " too few calls")
		assert(ctrl.tracker.gates.size() == ctrl.call_table.size(), stage_id + " gates/calls count mismatch")

		var seen: Array[int] = []
		ctrl.call_triggered.connect(func(call_idx: int, _word: int) -> void:
			seen.append(call_idx)
		)

		var hud_frames := 0
		var start_dir := (points[1] - points[0]).normalized()
		var prev := points[0] - start_dir * 2.0
		ctrl.advance(prev, 0.05)

		for target in points:
			var origin := prev
			var steps := maxi(1, ceili(origin.distance_to(target) / 2.0))
			for step in range(1, steps + 1):
				var pos := origin.lerp(target, float(step) / float(steps))
				ctrl.advance(pos, 0.04)
				if hud.primary_rect != null and hud.primary_rect.visible:
					hud_frames += 1
				prev = pos

		assert(seen.size() == ctrl.call_table.size(),
			"%s missing calls: seen=%d expected=%d" % [stage_id, seen.size(), ctrl.call_table.size()])
		for i in range(seen.size()):
			assert(seen[i] == i, "%s unordered call at %d: got %d" % [stage_id, i, seen[i]])
		assert(ctrl.speech_queue.total_samples_played > 0, stage_id + " no audio samples played")
		assert(hud_frames > 0, stage_id + " HUD never became visible")

		total_calls += seen.size()
		total_samples += ctrl.speech_queue.total_samples_played
		print(stage_id, " PASS calls=", seen.size(), " samples=", ctrl.speech_queue.total_samples_played, " hud_frames=", hud_frames)

		ctrl.queue_free()
		hud.queue_free()

	print("CDI_PACENOTE_TRAVERSAL_CONTRACT PASS total_calls=", total_calls, " total_samples=", total_samples)
	quit()
