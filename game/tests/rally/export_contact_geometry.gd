extends SceneTree
## Export the exact world-space triangles used by the CDI collision builder.
func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1 or args[0] not in ["cdi_stage1", "cdi_stage2", "cdi_stage3", "cdi_stage4"]:
		quit(1)
		return
	var stage := args[0]
	var folder := "res://assets/rally/%s/" % stage
	var track := RallyTrackCollisionBuilder.new()
	root.add_child(track)
	track.collision_scene_path = folder + stage + "_collision.glb"
	var context: Node3D
	if stage != "cdi_stage1":
		if not ResourceLoader.exists(folder + "road_context.glb"):
			quit(1)
			return
		context = load(folder + "road_context.glb").instantiate()
		root.add_child(context)
	if not track.build_collision(null, context):
		quit(1)
		return
	var file := FileAccess.open("res://../scratch/%s.faces" % stage, FileAccess.WRITE)
	if file == null:
		quit(1)
		return
	for node in track.find_children("*", "CollisionShape3D", true, false):
		var body = node.get_parent()
		if node.disabled or not body is StaticBody3D:
			continue
		if not node.shape is ConcavePolygonShape3D:
			push_error("Unexpected track shape")
			quit(1)
			return
		var faces: PackedVector3Array = node.global_transform * node.shape.get_faces()
		var info := [body.name, body.get_meta("collision_role", ""), body.get_meta("is_stage_road", false),
			body.get_meta("base_surface_id", ""), body.get_meta("winter_layer_id", ""), faces.size() / 3]
		print("MAP_SOURCE ", info)
		file.store_pascal_string(JSON.stringify(info))
		file.store_buffer(faces.to_byte_array())
	file.close()
	quit()
