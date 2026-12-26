extends SceneTree
# Packed visual tiles contain no scripts, collisions or interactive content.
func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2 or args[1] not in ["ss01", "ss02", "ss03", "ss04"]:
		quit(1)
		return
	var file := FileAccess.open(args[0], FileAccess.READ)
	var corridor := Node3D.new()
	corridor.name = args[1] + "_corridor"
	for i in file.get_32():
		var tile := Node3D.new()
		tile.name = file.get_pascal_string()
		corridor.add_child(tile)
		tile.owner = corridor
		for j in file.get_32():
			var level := file.get_pascal_string()
			var key := file.get_pascal_string()
			var count := file.get_32()
			var indices := file.get_32()
			var arrays := []
			arrays.resize(Mesh.ARRAY_MAX)
			arrays[Mesh.ARRAY_VERTEX] = file.get_buffer(count * 12).to_vector3_array()
			arrays[Mesh.ARRAY_NORMAL] = file.get_buffer(count * 12).to_vector3_array()
			arrays[Mesh.ARRAY_TEX_UV] = file.get_buffer(count * 8).to_vector2_array()
			arrays[Mesh.ARRAY_TEX_UV2] = file.get_buffer(count * 8).to_vector2_array()
			arrays[Mesh.ARRAY_INDEX] = file.get_buffer(indices * 4).to_int32_array()
			var part := tile.get_node_or_null(level) as MeshInstance3D
			if part == null:
				part = MeshInstance3D.new()
				part.name = level
				part.mesh = ArrayMesh.new()
				part.visible = level != "Ridge"
				part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				tile.add_child(part)
				part.owner = corridor
			var mesh := part.mesh as ArrayMesh
			var index := mesh.get_surface_count()
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
			mesh.surface_set_name(index, key)
	var scene := PackedScene.new()
	if file.get_position() != file.get_length() or scene.pack(corridor) != OK:
		quit(1)
		return
	corridor.free()
	quit(ResourceSaver.save(scene, "res://data/rally/%s_corridor.scn" % args[1], ResourceSaver.FLAG_COMPRESS))
