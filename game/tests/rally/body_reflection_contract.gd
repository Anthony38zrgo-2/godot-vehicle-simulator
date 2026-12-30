extends SceneTree

func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	var cars: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/vehicles/registry.json")).vehicles
	var failures := 0
	var camera := Camera3D.new()
	root.add_child(camera)
	camera.position = Vector3(3, 2, 4)
	camera.look_at(Vector3.UP * 0.6)
	for key in cars:
		var car := (load("res://scenes/rally/%s.tscn" % cars[key].Scene) as PackedScene).instantiate()
		car.process_mode = Node.PROCESS_MODE_DISABLED
		root.add_child(car)
		await process_frame
		var painted := false
		for mesh: MeshInstance3D in car.find_children("*", "MeshInstance3D", true, false):
			if mesh.mesh == null:
				continue
			for i in mesh.mesh.get_surface_count():
				var mat := mesh.get_active_material(i)
				if mat == null:
					continue
				var coat := mat as ShaderMaterial
				if mat.next_pass is ShaderMaterial:
					coat = mat.next_pass
				if coat == null or coat.get_shader_parameter("paint_env_map") == null:
					continue
				painted = true
				if "Wheel" in str(mesh.get_path()) or mat.resource_name.contains("Cristales") or mat.resource_name.contains("Glazing"):
					failures += 1
				if coat == mat:
					if not coat.get_shader_parameter("enable_body_reflection"):
						failures += 1
					if coat.get_shader_parameter("body_paint_mask") == null and coat.get_shader_parameter("paint_env_mask") == null:
						failures += 1
				elif key != "rt-opel-kadett" or mesh.name not in ["body", "hood", "trunk", "body_crash_mesh", "hood_crash_mesh", "trunk_crash_mesh"]:
					failures += 1
		print("PAINT ", key, " ", painted)
		if not painted:
			failures += 1
		car.free()
	print("FAILURES ", failures)
	quit(int(failures > 0))
