extends SceneTree

const SECTORS := "res://assets/rally/cdi_stage1/sectores/"


func _initialize() -> void:
	call_deferred("_verify")


func _require(ok: bool, message: String) -> bool:
	if not ok:
		push_error(message)
		quit(1)
	return ok


func _has_road(track: RallyTrackCollisionBuilder, p: Vector3) -> bool:
	var query := PhysicsRayQueryParameters3D.create(
		p + Vector3.UP * 2.0, p - Vector3.UP * 2.0, track.collision_layer)
	var hit := track.get_world_3d().direct_space_state.intersect_ray(query)
	return not hit.is_empty() and hit.collider.is_in_group("Gravel")


func _wait_for_sector(stream: Node3D, path: String) -> bool:
	for frame in range(650):
		if stream.get_children().any(func(node: Node) -> bool: return node.scene_file_path == path and (not (node is Node3D) or (node as Node3D).visible)):
			return true
		await process_frame
	return false


func _verify() -> void:
	var session := (load("res://scenes/rally/cdi_stage1.tscn") as PackedScene).instantiate()
	root.add_child(session)
	for frame in range(1800):
		if session.has_node("StageBushes"):
			break
		await process_frame
	if not _require(session.has_node("StageBushes"), "CDI session did not load"):
		return
	var stream := session.get_node("TrackVisual/VisualSectorStream") as Node3D
	var track := session.get_node("TrackCollision") as RallyTrackCollisionBuilder
	var vehicle := session.vehicle as RallyEscortVehicle
	var body_mesh := vehicle.find_child("Shelby_GT350", true, false) as MeshInstance3D
	if body_mesh != null:
		var toon := body_mesh.get_active_material(0) as ShaderMaterial
		if not _require(toon != null and toon.next_pass == null,
				"The GT350 body must keep toon lighting without an outline pass"):
			return
	if not _require(str(vehicle.rally_profile.get("profile_id", "")) == "ford_mustang_1967_289_2v",
			"Rajuntay did not start with the Mustang"):
		return
	var course: RallyStageProgress = session.course
	var first := course.points[0]
	var last := course.points[-1]
	var start_sector: String = stream.sector_for_point(first)
	var finish_sector: String = stream.sector_for_point(last)
	var index: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(SECTORS + "index.json"))
	var regional := session.find_child("Rajuntay Regional DEM", true, false) as MeshInstance3D
	if not _require(regional != null,
			"The continuous regional mesh must be resident"):
		return
	var regional_material := regional.get_active_material(0) as ShaderMaterial
	if not _require(regional_material != null and regional_material.get_shader_parameter("grass_gis") != null,
			"The regional mesh is missing its GIS coverage mask"):
		return
	if not _require(await _wait_for_sector(stream, start_sector), "Missing starting detail"):
		return
	# Allow the vehicle-centered grass stream to update after the start teleport.
	for frame in range(2):
		await process_frame
	var first_tile: Node = stream.get_children().filter(
		func(node: Node) -> bool: return node.scene_file_path == start_sector).front()
	var first_tile_id := first_tile.get_instance_id()
	var first_objects := first_tile.get_node("SectorObjects")
	if not _require(stream._content.is_empty() and stream._prepared_objects.get(start_sector) == first_objects,
			"CDI object factories must finish before driving"):
		return
	var props := session.get_node("StageProps")
	var grass := session.get_node("StageGrass")
	var start_grass_cells: Array[Vector2i] = grass.get_active_ichu_cells()
	var prop_counts: Dictionary = props.get_meta("counts")
	if not _require(first_objects.get_child_count() > 0 and props.get_child_count() == 0
			and prop_counts.base_rocks == 200 and prop_counts.base_large_rocks > 0
			and prop_counts.extra_large_rocks == roundi(prop_counts.base_large_rocks * 0.5)
			and prop_counts.rocks == prop_counts.base_rocks + prop_counts.extra_large_rocks,
			"Procedural scenery was not assigned to the terrain sectors"):
		return
	if not _require(not start_grass_cells.is_empty(), "No ichu cells near the vehicle"):
		return
	var start_cell: Vector2i = start_grass_cells.front()
	var start_batches: Array[MultiMeshInstance3D] = grass.get_ichu_cell_batches(start_cell)
	var first_batch: MultiMeshInstance3D = start_batches.front() if not start_batches.is_empty() else null
	var first_slot: int = int(first_batch.get_meta("ichu_slot", -1)) if first_batch != null else -1
	var billboard_shader := preload("res://shaders/props/psx_ichu_cutout.gdshader")
	var addon_shader := preload("res://shaders/props/stylized_ichu.gdshader")
	var cached_cells: Dictionary = grass.get("_ichu_cells")
	var entries: Array[Dictionary] = grass.get("_ichu_entries")
	var billboard_count := 0
	var addon_count := 0
	for variants: Dictionary in cached_cells.values():
		for slot: int in variants:
			var buffer: PackedFloat32Array = variants[slot]
			var material := entries[slot]["material"] as ShaderMaterial
			if material.shader == billboard_shader and material.get_shader_parameter("billboard_y"):
				billboard_count += buffer.size() / 12
			elif material.shader == addon_shader and not material.get_shader_parameter("billboard_y"):
				addon_count += buffer.size() / 12
	if not _require(first_batch != null and billboard_count > 0 and addon_count == 0,
			"Ichu should use 100% original billboards (no addon meshes)"):
		return
	var prepared_cells: Dictionary = grass.get("_ichu_prepared")
	var prepared_instances := 0
	for p_slots: Dictionary in prepared_cells.values():
		for rec: Dictionary in p_slots.values():
			prepared_instances += int((rec["multimesh"] as MultiMesh).instance_count)
	if not _require(prepared_cells.size() == cached_cells.size()
			and prepared_instances == billboard_count + addon_count,
			"Prepared ichu MultiMeshes must match the exact source population (%d vs %d)" % [prepared_instances, billboard_count + addon_count]):
		return
	var bush_batches := stream.find_children("BushSector*", "MultiMeshInstance3D", true, false)
	var bush_range_ok := not bush_batches.is_empty()
	for batch in bush_batches:
		var material := (batch as MultiMeshInstance3D).material_override as ShaderMaterial
		var outline := material.next_pass as ShaderMaterial if material != null else null
		bush_range_ok = bush_range_ok and (material != null and material.shader == billboard_shader
			and outline != null and outline.get_shader_parameter("player_range_enabled")
			and batch.has_node("BushCollision"))
	if not _require(bush_range_ok, "Bushes and their outlines must share the grass range while keeping their colliders"):
		return
	var first_grass_mesh := first_batch.multimesh.buffer
	var expected_stride := 16 if first_batch.multimesh.use_custom_data else 12
	if not _require(first_grass_mesh.size() == first_batch.multimesh.instance_count * expected_stride,
			"Ichu render buffer stride mismatch (expected %d floats per instance)" % expected_stride):
		return
	var pool_stats_start: Dictionary = grass.get_ichu_pool_stats()
	# Verify Phase 5 combined rocks keep 1:1 collision bodies inside active sectors.
	var combined_stone_visuals := 0
	var rock_collision_bodies := 0
	for combined_mi in stream.find_children("CombinedRocks*", "MeshInstance3D", true, false):
		combined_stone_visuals += int(combined_mi.get_meta("stone_count", 0))
	for rock_body in stream.find_children("RockCollision*", "StaticBody3D", true, false):
		if rock_body.get_meta("collision_role", "") == "obstacle":
			rock_collision_bodies += 1
	if not _require(rock_collision_bodies >= combined_stone_visuals and rock_collision_bodies > 0,
			"Combined rocks lost one or more physical RockCollision bodies"):
		return
	var grass_stats: Dictionary = grass.get_meta("height_stats", {})
	var bush_stats: Dictionary = session.get_node("StageBushes").get_meta("height_stats", {})
	print("CDI_GRASS_HEIGHT_CHECK ", grass_stats)
	print("CDI_BUSH_HEIGHT_CHECK ", bush_stats)
	if not _require(not grass_stats.is_empty()
			and grass.custom_variants.size() == 4
			and is_equal_approx(float(grass_stats.get("instance_scale", 0.0)), 0.575)
			and float(grass_stats.get("max_height_m", 0.0)) > float(grass_stats.get("min_height_m", 0.0)) + 0.35
			and int(grass_stats.get("clusters", 0)) > 200
			and int(grass_stats.get("gis_skipped", 0)) > 50
			and float(grass_stats.get("min_spacing_m", 0.0)) >= 0.30,
			"CDI ichu must preserve the scatter profile, GIS filtering, spacing and clusters"):
		return
	if not _require(not bush_stats.is_empty()
			and is_equal_approx(float(bush_stats.get("instance_scale", 0.0)), 1.32),
			"CDI bushes must be scaled 1.32x"):
		return
	var has_rock_texture := false
	for slope in stream.find_children("Terrain_Dirt_*", "MeshInstance3D", true, false):
		for i in slope.mesh.get_surface_count():
			var material := slope.get_active_material(i) as ShaderMaterial
			if material != null:
				var texture := material.get_shader_parameter("terrain_palette") as Texture2DArray
				var uv_mask: PackedVector2Array = slope.mesh.surface_get_arrays(i)[Mesh.ARRAY_TEX_UV2]
				has_rock_texture = has_rock_texture or (texture != null
					and texture.get_layers() == 19 and not uv_mask.is_empty()
					and material.get_shader_parameter("grass_gis") == regional_material.get_shader_parameter("grass_gis"))
	if not _require(has_rock_texture, "Streamed taluds did not receive the rock cut texture"):
		return
	var road := stream.find_child("Road", true, false) as MeshInstance3D
	var gravel := road.get_active_material(0) as ShaderMaterial if road != null else null
	if not _require(gravel != null and gravel.get_shader_parameter("terrain_palette") == stream.terrain_palette
			and gravel.get_shader_parameter("terrain_mode") == 2, "Streamed road lost its gravel palette"):
		return
	var road_uv: PackedVector2Array = road.mesh.surface_get_arrays(0)[Mesh.ARRAY_TEX_UV2]
	var has_station := false
	for uv in road_uv:
		if uv.y > 10.0:
			has_station = true
			break
	if not _require(has_station, "Streamed road lost its material station coordinates"):
		return
	var start_active := stream.get_child_count()
	if not _require(start_active < index.sectors.size() and not ResourceLoader.has_cached(finish_sector),
			"A distant sector should not be preloaded with the entire visual stage"):
		return
	await physics_frame
	if not _require(_has_road(track, last), "Collision must exist before finish detail loads"):
		return
	vehicle.freeze = true
	vehicle.global_position = last + Vector3.UP
	if not _require(await _wait_for_sector(stream, finish_sector), "Finish detail failed to load"):
		return
	for frame in range(10):
		await process_frame
	if not _require(not grass.is_ichu_cell_active(start_cell)
			and not first_batch.visible and first_batch.multimesh == null,
			"Distant ichu cell was not deactivated and returned to the pool"):
		return
	if not _require(is_instance_valid(first_objects) and not first_objects.is_inside_tree(),
			"Inactive scenery and its colliders must be detached and retained"):
		return
	if not _require(not ResourceLoader.has_cached(start_sector) and stream.get_child_count() < index.sectors.size(),
			"The starting mesh was not released"):
		return
	await physics_frame
	if not _require(_has_road(track, first), "Starting road collision disappeared on unload"):
		return
	vehicle.global_position = first + Vector3.UP
	if not _require(await _wait_for_sector(stream, start_sector), "Returning did not reload starting detail"):
		return
	for frame in range(5):
		await process_frame
	var reloaded_batches: Array[MultiMeshInstance3D] = grass.get_ichu_cell_batches(start_cell)
	var reloaded_slot_batch: MultiMeshInstance3D = null
	for b in reloaded_batches:
		if int(b.get_meta("ichu_slot", -1)) == first_slot:
			reloaded_slot_batch = b
			break
	var pool_stats_end: Dictionary = grass.get_ichu_pool_stats()
	if not _require(grass.is_ichu_cell_active(start_cell)
			and reloaded_slot_batch != null and reloaded_slot_batch.visible
			and reloaded_slot_batch.multimesh.buffer == first_grass_mesh
			and int(pool_stats_end.get("pool_total", 0)) == int(pool_stats_start.get("pool_total", 0)),
			"Returning must reactivate the same ichu data from the pool without expanding it"):
		return
	var reloaded: Node = stream.get_children().filter(
		func(node: Node) -> bool: return node.scene_file_path == start_sector).front()
	if not _require(reloaded.get_instance_id() != first_tile_id and reloaded.get_node("SectorObjects").get_child_count() > 0,
			"Returning did not restore streamed scenery"):
		return
	if not _require(reloaded.get_node("SectorObjects") == first_objects,
			"Returning must reuse the prepared scenery"):
		return
	print("CDI_STREAM_OK start_active=", start_active, " total=", index.sectors.size())
	session.queue_free()
	await process_frame
	quit()
