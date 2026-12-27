extends SceneTree

const Stream = preload("res://scripts/rally/rally_visual_sector_stream.gd")
const INDEX := "res://assets/rally/cdi_stage4/sectores/index.json"

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var camera := Camera3D.new()
	camera.far = 18000.0
	root.add_child(camera)
	var car := RigidBody3D.new()
	car.freeze = true
	root.add_child(car)
	var stream := Stream.new()
	root.add_child(stream)
	var spawn := Vector3(19.26, 0.43, -46.14)
	car.position = spawn
	camera.position = spawn + Vector3.UP * 2.0
	if not stream.load_cdi_palette(INDEX.get_base_dir().get_base_dir()) or not stream.load_cdi_asphalt(-1, true):
		quit(1)
		return
	var visual := (load("res://assets/rally/cdi_stage4/cdi_stage4_visual.glb") as PackedScene).instantiate()
	root.add_child(visual)
	stream.tune_materials(visual)
	var strip := visual.find_child("Rajuntay DEM fondo", true, false) as MeshInstance3D
	var regional := visual.find_child("Rajuntay Regional DEM", true, false) as MeshInstance3D
	var strip_mesh := strip.mesh
	var regional_mesh := regional.mesh
	if not await stream.configure(INDEX, car, spawn, 192.0):
		quit(1)
		return
	stream.set_process(false)
	var ok := stream._corridor_id == "ss04" and stream._corridor_tiles.size() == stream._sectors.size()
	ok = ok and strip_mesh.resource_path == "res://data/rally/ss04_seam_strip.res"
	ok = ok and regional_mesh.resource_path == "res://data/rally/ss04_seam_regional.res"
	for sector in stream._sectors:
		if stream._distance_sq(Vector2(spawn.x, spawn.z), sector.rect) <= 450.0 * 450.0:
			ok = ok and stream._active.has(sector.path)
		var tile: Node3D = stream._corridor_tiles[sector.path]
		ok = ok and tile.find_children("*", "CollisionObject3D", true, false).is_empty()
		for part: MeshInstance3D in tile.get_children():
			for i in part.mesh.get_surface_count():
				ok = ok and part.get_surface_override_material(i) != null
	var upper := INDEX.get_base_dir().path_join("sector_4_-3.glb")
	var proxy: Node3D = stream._corridor_tiles[upper]
	ok = ok and proxy.is_visible_in_tree() and not stream._active.has(upper)
	ok = ok and (proxy.get_node("Far").mesh as ArrayMesh).surface_find_by_name("Road") >= 0
	var box := AABB(Vector3(-10, 40, -600), Vector3(20, 30, 20))
	ok = ok and stream._ridge_in_view(box, camera.get_frustum())
	box.position.z = 600
	ok = ok and not stream._ridge_in_view(box, camera.get_frustum())
	var peak := 0
	for angle in [45, 90, 135, 180, 270, 0]:
		camera.rotation_degrees.y = -angle
		for frame in 30:
			stream._process(0.05)
			await process_frame
			ok = ok and stream._ridge_paths.size() <= Stream.RIDGE_LIMIT
			ok = ok and stream._pending.size() <= Stream.MAX_REQUESTS
		for path in stream._ridge_paths:
			if stream._corridor_tiles[path].get_node("Ridge").is_visible_in_tree():
				peak = maxi(peak, stream._ridge_paths.size())
		print(angle, " ridge count=", stream._ridge_paths.size())
	# Cross the second split and return. Check every frame including queued loads.
	for pos: Vector3 in [Vector3(850, 135, -540), spawn]:
		car.position = pos
		camera.position = pos + Vector3.UP * 2.0
		for frame in 100:
			stream._process(0.05)
			await process_frame
			ok = ok and strip.is_visible_in_tree() and strip.mesh == strip_mesh
			ok = ok and regional.is_visible_in_tree() and regional.mesh == regional_mesh
			for path: String in stream._corridor_tiles:
				var tile: Node3D = stream._corridor_tiles[path]
				ok = ok and tile.is_visible_in_tree() != stream._active.has(path)
				if tile.has_node("Far"):
					ok = ok and tile.get_node("Far").visible != tile.get_node("Ridge").visible
				if stream._active.has(path):
					ok = ok and stream._active[path].is_visible_in_tree()
			if stream._pending.is_empty() and stream._preparing.is_empty() and frame > 30:
				break
		ok = ok and proxy.is_visible_in_tree() == (pos == spawn)
	stream._refresh_ridges(Vector3.ZERO, null)
	ok = ok and stream._ridge_paths.is_empty() and peak == Stream.RIDGE_LIMIT
	print("SS04_RIDGE_STREAM ", "PASS" if ok else "FAIL", " peak=", peak)
	visual.queue_free()
	stream.queue_free()
	car.queue_free()
	camera.queue_free()
	for frame in 4:
		await process_frame
	quit(0 if ok else 1)
