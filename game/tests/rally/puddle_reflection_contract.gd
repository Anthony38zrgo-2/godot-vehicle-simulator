extends SceneTree

func _initialize() -> void:
	call_deferred("run")


func capture() -> Image:
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	return root.get_texture().get_image()


func run() -> void:
	var failures := 0
	for profile in RallyPuddles.TYPES:
		var source := profile.mask as Texture2D
		var filtered := RallyPuddles.filtered_mask(source)
		if not filtered.get_image().has_mipmaps() or filtered != RallyPuddles.filtered_mask(source):
			failures += 1
	for shader in [RallyVisualSectorStream.CDI_ASPHALT, RallyVisualSectorStream.CDI_TERRAIN]:
		for param in shader.get_shader_uniform_list():
			if param.name == "paint_env_map":
				failures += 1
	if DisplayServer.get_name() != "headless":
		var camera := Camera3D.new()
		root.add_child(camera)
		camera.position = Vector3(0, 2, 4)
		camera.look_at(Vector3.ZERO)
		var mesh := MeshInstance3D.new()
		var plane := PlaneMesh.new()
		plane.size = Vector2(4, 4)
		mesh.mesh = plane
		root.add_child(mesh)
		for key in ["rally_ambient_color", "rally_sky_horizon", "rally_haze_color"]:
			RenderingServer.global_shader_parameter_set(key, Vector3.ONE)
		var mat := ShaderMaterial.new()
		mat.shader = RallyPuddles.WATER_SHADER
		mesh.material_override = mat
		mat.set_shader_parameter("patch_size", plane.size)
		mat.set_shader_parameter("wind_vec", Vector2.ZERO)
		mat.set_shader_parameter("fill", 1.0)
		var black := Image.create_empty(2, 2, false, Image.FORMAT_RGB8)
		mat.set_shader_parameter("paint_env_map", ImageTexture.create_from_image(black))
		var off := await capture()
		mat.set_shader_parameter("paint_env_map", RallyPuddles.VehicleSurface._gt2_env_map())
		var on := await capture()
		var center := on.get_size() / 2
		var outside := center + Vector2i(center.x * 0.8, 0)
		var delta := on.get_pixelv(center).v - off.get_pixelv(center).v
		print("Puddle center delta=", delta, " outside=", on.get_pixelv(outside).v - off.get_pixelv(outside).v)
		if delta <= 0.0 or on.get_pixelv(outside) != off.get_pixelv(outside):
			failures += 1
	print("PUDDLE_REFLECTION failures=", failures)
	quit(int(failures > 0))
