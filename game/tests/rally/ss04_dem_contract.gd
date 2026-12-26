extends SceneTree

const Stream = preload("res://scripts/rally/rally_visual_sector_stream.gd")
const DIR := "res://assets/rally/cdi_stage4"

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var stream := Stream.new()
	root.add_child(stream)
	if not stream.load_cdi_palette(DIR) or not stream.load_cdi_asphalt(-1.0, true):
		quit(1)
		return
	var camera := Camera3D.new()
	camera.position = Vector3(1200, 265, -1700)
	camera.far = 16000
	root.add_child(camera)
	camera.look_at(Vector3(1597, 490, -2688))
	var ok := true
	for path in ["cdi_stage4_visual.glb", "sectores/sector_1_1.glb"]:
		var scene := (load(DIR.path_join(path)) as PackedScene).instantiate()
		root.add_child(scene)
		var target := scene.find_child("Rajuntay DEM fondo" if path.begins_with("cdi") else "Ladera DSM", true, false) as MeshInstance3D
		var before := target.mesh
		var start := Time.get_ticks_usec()
		stream.tune_materials(scene)
		print(path, " tune_us=", Time.get_ticks_usec() - start)
		if path.begins_with("cdi"):
			var regional := scene.find_child("Rajuntay Regional DEM", true, false) as MeshInstance3D
			ok = ok and not target.visible and regional.visible and not stream._terrain_materials.has(3)
			ok = ok and regional.mesh == stream._cdi_relief
			var relief := regional.mesh.surface_get_arrays(0)
			var offsets: PackedVector2Array = relief[Mesh.ARRAY_TEX_UV]
			var active := 0
			for offset in offsets:
				if absf(offset.x) > 0.01:
					active += 1
			print("SS04 morph vertices=", active)
			ok = ok and active > 0 and active < offsets.size()
			ok = ok and stream._terrain_materials[4].get_shader_parameter("cdi_relief") == true
			continue
		var changed := 0
		for i in before.get_surface_count():
			var a := before.surface_get_arrays(i)
			var b := target.mesh.surface_get_arrays(i)
			ok = ok and a[Mesh.ARRAY_VERTEX] == b[Mesh.ARRAY_VERTEX] and a[Mesh.ARRAY_INDEX] == b[Mesh.ARRAY_INDEX]
			for j in a[Mesh.ARRAY_NORMAL].size():
				if a[Mesh.ARRAY_NORMAL][j].dot(b[Mesh.ARRAY_NORMAL][j]) < 0.9999:
					changed += 1
		print("changed normals=", changed)
		ok = ok and changed > 0
	for mode in [0, 4]:
		var mat: ShaderMaterial = stream._terrain_materials[mode]
		ok = ok and mat.get_shader_parameter("ticlio_snow_enabled") == true
		ok = ok and mat.get_shader_parameter("ticlio_snow_coverage") != null
		ok = ok and mat.get_shader_parameter("dem_palette") == stream.terrain_palette
		ok = ok and is_equal_approx(mat.get_shader_parameter("psx_affine_strength"), 0.1 if mode == 0 else 0.0)
	for frame in 5:
		await process_frame
	print("SS04_DEM ", "PASS" if ok else "FAIL")
	quit(0 if ok else 1)
