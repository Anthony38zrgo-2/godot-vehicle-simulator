extends SceneTree

const Stream = preload("res://scripts/rally/rally_visual_sector_stream.gd")
const DIR := "res://assets/rally/cdi_stage4"

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var ok := true
	for variant in ["ref", "a", "ab"]:
		var passed := await _check_variant(variant)
		print("SS04_DEM variant=", variant, " ok=", passed)
		ok = ok and passed
	print("SS04_DEM ", "PASS" if ok else "FAIL")
	quit(0 if ok else 1)

func _check_variant(variant: String) -> bool:
	var stream := Stream.new()
	stream.terrain_continuity_variant = variant
	root.add_child(stream)
	if not stream.load_cdi_palette(DIR) or not stream.load_cdi_asphalt(-1.0, true):
		stream.queue_free()
		return false
	var camera := Camera3D.new()
	camera.position = Vector3(1200, 265, -1700)
	camera.far = 16000
	root.add_child(camera)
	camera.look_at(Vector3(1597, 490, -2688))
	var ok := stream.active_terrain_continuity_variant() == variant
	var expect_shared := variant == "a" or variant == "ab"
	var expect_lit := variant == "ab"
	var scenes: Array[Node] = []
	for path in ["cdi_stage4_visual.glb", "sectores/sector_1_1.glb"]:
		var scene := (load(DIR.path_join(path)) as PackedScene).instantiate()
		root.add_child(scene)
		scenes.append(scene)
		var target := scene.find_child("Rajuntay DEM fondo" if path.begins_with("cdi") else "Ladera DSM", true, false) as MeshInstance3D
		var before := target.mesh
		var start := Time.get_ticks_usec()
		stream.tune_materials(scene)
		print(variant, " ", path, " tune_us=", Time.get_ticks_usec() - start)
		if path.begins_with("cdi"):
			var regional := scene.find_child("Rajuntay Regional DEM", true, false) as MeshInstance3D
			ok = ok and target.visible and regional.visible and target.mesh != regional.mesh
			ok = ok and target.get_active_material(0).shader == Stream.CDI_BACKDROP
			ok = ok and regional.get_active_material(0).shader == (Stream.CDI_REGIONAL_LIT if expect_lit else Stream.CDI_REGIONAL)
			if expect_lit:
				ok = ok and regional.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				ok = ok and target.mesh == load("res://data/rally/ss04_seam_strip.res")
				ok = ok and regional.mesh == load("res://data/rally/ss04_seam_regional.res")
				ok = ok and target.get_active_material(0).get_shader_parameter("permanent_seam") == true
				ok = ok and target.get_active_material(0).get_shader_parameter("regional_snap_strength") == Stream.REGIONAL_PSX_SNAP_STRENGTH
		if not expect_lit or not path.begins_with("cdi"):
			ok = ok and target.mesh == before
	for mode in [0, 3, 4]:
		var mat: ShaderMaterial = stream._terrain_materials[mode]
		ok = ok and mat.get_shader_parameter("ticlio_snow_enabled") == true
		ok = ok and mat.get_shader_parameter("ticlio_snow_coverage") != null
		ok = ok and mat.get_shader_parameter("terrain_palette") == stream.terrain_palette
		ok = ok and is_equal_approx(mat.get_shader_parameter("psx_affine_strength"), 0.45)
		ok = ok and mat.get_shader_parameter("terrain_shared_palette_enabled") == expect_shared
		if expect_shared:
			ok = ok and mat.get_shader_parameter("road_distance_wide_enabled") == true
			ok = ok and mat.get_shader_parameter("road_distance_wide_mask") != null
	for frame in 3:
		await process_frame
	for s in scenes:
		s.queue_free()
	camera.queue_free()
	stream.queue_free()
	await process_frame
	return ok
