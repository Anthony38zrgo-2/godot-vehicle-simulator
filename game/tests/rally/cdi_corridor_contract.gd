extends SceneTree

const Stream = preload("res://scripts/rally/rally_visual_sector_stream.gd")

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var ok := true
	for number in range(1, 5):
		var passed := await check_stage(number)
		ok = passed and ok
		await process_frame
	print("CDI_CORRIDOR ", "PASS" if ok else "FAIL")
	quit(0 if ok else 1)

func check_stage(number: int) -> bool:
	var stage := "cdi_stage%d" % number
	var dir := "res://assets/rally/" + stage
	var route: Array = JSON.parse_string(FileAccess.get_file_as_string("res://data/rally/%s_route.json" % stage)).points
	var scene := (load(dir.path_join(stage + "_visual.glb")) as PackedScene).instantiate()
	root.add_child(scene)
	var camera := Camera3D.new()
	camera.far = 18000.0
	scene.add_child(camera)
	camera.make_current()
	var car := RigidBody3D.new()
	car.freeze = true
	scene.add_child(car)
	var stream := Stream.new()
	scene.add_child(stream)
	stream.use_cdi_gravel_road = number <= 2
	if not stream.load_cdi_palette(dir) or (number >= 3 and not stream.load_cdi_asphalt(-1, number == 4)):
		scene.queue_free()
		return false
	stream.tune_materials(scene)
	var regional := scene.find_child("Rajuntay Regional DEM", true, false) as MeshInstance3D
	var backdrop := scene.find_child("Rajuntay DEM fondo", true, false) as MeshInstance3D
	var ok := not backdrop.visible and regional.mesh.resource_path == "res://data/rally/ss%02d_dem.res" % number
	var mat := regional.get_active_material(0) as ShaderMaterial
	ok = ok and mat.get_shader_parameter("cdi_relief") and mat.get_shader_parameter("ticlio_snow_enabled") == (number == 4)
	var spawn := Vector3(route[0][0], route[0][1], route[0][2])
	car.position = spawn
	camera.position = spawn + Vector3.UP * 2.0
	if not await stream.configure(dir.path_join("sectores/index.json"), car, spawn, 192.0):
		scene.queue_free()
		return false
	stream.set_process(false)
	var initial := stream._active.size()
	var road_count := 0
	var road := stream._terrain_blend_for("Road")
	ok = ok and road != null and stream._corridor_tiles.size() == stream._sectors.size()
	for sector in stream._sectors:
		if stream._distance_sq(Vector2(spawn.x, spawn.z), sector.rect) <= 450.0 * 450.0:
			ok = ok and stream._active.has(sector.path)
		var tile := stream._corridor_tiles[sector.path]
		for part: MeshInstance3D in tile.get_children():
			for i in part.mesh.get_surface_count():
				ok = ok and part.get_surface_override_material(i) != null
				if (part.mesh as ArrayMesh).surface_get_name(i) == "Road":
					ok = ok and part.get_surface_override_material(i) == road
					if part.name == "Far":
						road_count += 1
	for idx: int in [0, route.size() >> 1, route.size() - 1, 0]:
		var point: Array = route[idx]
		var next: Array = route[idx + 3 if idx == 0 else idx - 3]
		car.position = Vector3(point[0], point[1], point[2])
		camera.position = car.position + Vector3.UP * 2.0
		camera.look_at(Vector3(next[0], next[1], next[2]))
		for step in 120:
			stream._process(0.05)
			await process_frame
			for path: String in stream._corridor_tiles:
				var tile := stream._corridor_tiles[path]
				ok = ok and tile.is_visible_in_tree() != stream._active.has(path)
				if tile.has_node("Far"):
					ok = ok and tile.get_node("Far").visible != tile.get_node("Ridge").visible
			if step > 4 and stream._pending.is_empty() and stream._preparing.is_empty():
				break
		for sector in stream._sectors:
			if stream._distance_sq(Vector2(car.position.x, car.position.z), sector.rect) <= 450.0 * 450.0:
				ok = ok and stream._active.has(sector.path)
	ok = ok and road_count > 0 and stream._failed.is_empty()
	print(stage, " initial=", initial, " tiles=", stream._corridor_tiles.size(), " road_tiles=", road_count, " ok=", ok)
	scene.queue_free()
	return ok
