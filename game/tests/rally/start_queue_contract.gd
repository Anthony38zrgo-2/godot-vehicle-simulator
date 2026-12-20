extends SceneTree

const StartQueue := preload("res://scripts/rally/rally_start_queue.gd")


func _initialize() -> void:
	call_deferred("_verify")


func _require(ok: bool, message: String) -> bool:
	if not ok:
		push_error("START_QUEUE_CONTRACT_FAIL: " + message)
		quit(1)
	return ok


func _make_field(player_pos: int, total: int = 16, retired_ids: Array = [], dns_ids: Array = []) -> Dictionary:
	var entries: Array = []
	var rows: Array = []
	var rival_idx := 1
	for pos in range(1, total + 1):
		if pos == player_pos:
			entries.append({"position": pos, "id": "player", "name": "Jugador"})
		else:
			var rid := "rival_%02d" % rival_idx
			rival_idx += 1
			entries.append({"position": pos, "id": rid, "name": "Piloto " + rid})
			rows.append({
				"id": rid,
				"name": "Piloto " + rid,
				"vehicle_id": "rt-lancia-stratos",
				"retired": retired_ids.has(rid),
				"start_status": "dns" if dns_ids.has(rid) else "started",
			})
	return {
		"start_order": {"player_position": player_pos, "entries": entries},
		"rows": rows,
	}


func _verify() -> void:
	# 1. Player starts 1st of 16 -> 3 cars behind (positions 2, 3, 4)
	var f1 := _make_field(1, 16)
	var q1 := StartQueue.resolve_waiting_rivals(f1["start_order"], f1["rows"])
	if not _require(q1.size() == 3, "P1/16 must yield 3 waiting cars, got %d" % q1.size()):
		return
	if not _require(int(q1[0]["position"]) == 2 and int(q1[1]["position"]) == 3 and int(q1[2]["position"]) == 4,
			"P1/16 must pick positions 2, 3, 4"):
		return

	# 2. Player starts 10th of 16 -> 3 cars behind (positions 11, 12, 13)
	var f10 := _make_field(10, 16)
	var q10 := StartQueue.resolve_waiting_rivals(f10["start_order"], f10["rows"])
	if not _require(q10.size() == 3 and int(q10[0]["position"]) == 11 and int(q10[2]["position"]) == 13,
			"P10/16 must pick positions 11, 12, 13"):
		return

	# 3. Player starts 14th of 16 -> 2 cars behind (positions 15, 16)
	var f14 := _make_field(14, 16)
	var q14 := StartQueue.resolve_waiting_rivals(f14["start_order"], f14["rows"])
	if not _require(q14.size() == 2 and int(q14[0]["position"]) == 15 and int(q14[1]["position"]) == 16,
			"P14/16 must yield 2 waiting cars (15, 16), got %d" % q14.size()):
		return

	# 4. Player starts 15th of 16 (penultimate) -> 1 car behind (position 16)
	var f15 := _make_field(15, 16)
	var q15 := StartQueue.resolve_waiting_rivals(f15["start_order"], f15["rows"])
	if not _require(q15.size() == 1 and int(q15[0]["position"]) == 16,
			"P15/16 must yield 1 waiting car (16), got %d" % q15.size()):
		return

	# 5. Player starts 16th of 16 (LAST) -> 0 cars behind
	var f16 := _make_field(16, 16)
	var q16 := StartQueue.resolve_waiting_rivals(f16["start_order"], f16["rows"])
	if not _require(q16.is_empty(), "P16/16 (last) must yield 0 waiting cars, got %d" % q16.size()):
		return

	# 6. Retired and DNS rivals behind player are skipped, pulling the next active rival
	var f_skip := _make_field(1, 16, ["rival_01"], ["rival_02"])
	var q_skip := StartQueue.resolve_waiting_rivals(f_skip["start_order"], f_skip["rows"])
	if not _require(q_skip.size() == 3, "Skipping retired/DNS must still find 3 active rivals"):
		return
	if not _require(str(q_skip[0]["id"]) == "rival_03" and str(q_skip[1]["id"]) == "rival_04" and str(q_skip[2]["id"]) == "rival_05",
			"Must skip retired rival_01 and DNS rival_02"):
		return

	# 7. Zero car is excluded even if injected in start_order
	var f_zero := _make_field(1, 5)
	(f_zero["start_order"]["entries"] as Array).insert(1, {"position": 2, "id": "zero_car", "name": "Auto 0"})
	var q_zero := StartQueue.resolve_waiting_rivals(f_zero["start_order"], f_zero["rows"])
	for item in q_zero:
		if not _require(str(item["id"]) != "zero_car", "Zero car must never appear in waiting queue"):
			return

	# 8. Every CDI Blacklist vehicle_id resolves to an existing .tscn and manifest.json
	var cdi_doc: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/competition/cdi_blacklist_entries.json"))
	if not _require(cdi_doc is Dictionary, "Could not parse cdi_blacklist_entries.json"):
		return
	var cdi_entries: Array = (cdi_doc as Dictionary).get("entries", [])
	if not _require(cdi_entries.size() == 15, "Expected 15 CDI Blacklist entries"):
		return
	for e_var in cdi_entries:
		var e := e_var as Dictionary
		var vid := str(e.get("vehicle_id", ""))
		var reg := StartQueue.resolve_registry_entry(vid)
		if not _require(not reg.is_empty(), "Missing registry entry for CDI vehicle_id=" + vid):
			return
		var scene_path := "res://scenes/rally/%s.tscn" % str(reg.get("Scene", ""))
		var manifest_path := "res://assets/rally/%s/manifest.json" % str(reg.get("Assets", ""))
		if not _require(ResourceLoader.exists(scene_path), "Missing scene for %s: %s" % [vid, scene_path]):
			return
		if not _require(FileAccess.file_exists(manifest_path), "Missing manifest for %s: %s" % [vid, manifest_path]):
			return

	# 9. Distinct deterministic liveries for 3 adjacent rivals
	var used: Array[String] = []
	for did in ["razor", "bull", "ronnie"]:
		var lid := StartQueue.choose_livery_id(did, used)
		if not _require(not lid.is_empty() and not used.has(lid), "Expected distinct livery for " + did):
			return
		used.append(lid)

	# 10. A static Fulvia must never bake a default red texture over its trim.
	if not _require(not RallyVehicleLivery.build_shader_params("", "blanco").enabled, "Unknown car must skip paint"):
		return
	var holder := Node3D.new()
	root.add_child(holder)
	var car := StartQueue.CarFactory.spawn_car(holder, {"id": "ming", "vehicle_id": "lancia_fulvia_1600_hf"},
		"WaitingFulvia", Vector3.ZERO, Vector3.FORWARD, Vector3.UP, 1, "blanco")
	if not _require(car != null, "Missing static Fulvia"):
		return
	for frame in 5:
		await process_frame
	var surfaces: Dictionary = car.get_node("Chassis")._converted_by_source_name
	if not _require(surfaces.has("Fulvia_BodyPaint_PSX") and surfaces.has("Sanremo_trim_PSX"), "Missing Fulvia surfaces"):
		return
	for key in surfaces:
		for mat in surfaces[key]:
			if key == "Fulvia_BodyPaint_PSX":
				if not _require(mat.get_meta("livery_id", "") == "blanco", "Expected white Fulvia"):
					return
			else:
				var param := "pixel_albedo" if mat.get_shader_parameter("use_pixel_albedo") == true else "albedo_tex"
				if not _require(mat.get_shader_parameter(param) == mat.get_meta("original_albedo_texture"), "Unexpected paint on " + str(key)):
					return
	holder.free()
	print("START_QUEUE_CONTRACT_PASS")
	quit(0)
