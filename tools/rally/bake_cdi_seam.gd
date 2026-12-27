extends SceneTree
## Godot bridge for bake_cdi_seam.py. Only exported visual meshes are read.

var folder: String
var stage: String
var stage_dir: String

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	folder = args[1]
	stage = args[2]
	stage_dir = "res://assets/rally/cdi_stage" + stage.right(1)
	if args[0] == "extract_normals":
		var existing := load("res://data/rally/%s_seam_strip.res" % stage) as ArrayMesh
		write_mesh("seam", existing.surface_get_arrays(0))
		extract_slopes()
		quit()
		return
	var scene := (load(stage_dir.path_join(stage_dir.get_file() + "_visual.glb")) as PackedScene).instantiate()
	var mid := scene.find_child("Rajuntay DEM fondo", true, false) as MeshInstance3D
	var far := scene.find_child("Rajuntay Regional DEM", true, false) as MeshInstance3D
	if args[0] == "extract":
		write_mesh("mid", mid.mesh.surface_get_arrays(0))
		write_mesh("far", far.mesh.surface_get_arrays(0))
		var colors: PackedColorArray = far.mesh.surface_get_arrays(0)[Mesh.ARRAY_COLOR]
		FileAccess.open(folder.path_join("colors"), FileAccess.WRITE).store_buffer(colors.to_byte_array())
		extract_slopes()
	else:
		var bank := Resource.new()
		bank.set_meta("slopes", {})
		extract_slopes(bank)
		if ResourceSaver.save(bank, "res://data/rally/%s_slope_normals.res" % stage, ResourceSaver.FLAG_COMPRESS) != OK:
			quit(1)
			return
		if args[0] == "pack_normals":
			# Only replace the shared boundary normals. Retain every original
			# position, index, tangent, attribute and non-boundary normal byte.
			var path := "res://data/rally/%s_seam_strip.res" % stage
			var existing := load(path) as ArrayMesh
			var surfaces: Array = existing.get("_surfaces")
			var raw: PackedByteArray = surfaces[0].vertex_data
			var count: int = surfaces[0].vertex_count
			var stride := raw.size() / count - 12
			assert(stride == 4 or stride == 8)
			var ids := read("rim_ids").to_int32_array()
			var normals := read("rim_normals").to_vector3_array()
			for j in ids.size():
				var oct := normals[j].octahedron_encode()
				var offset := count * 12 + ids[j] * stride
				raw.encode_u16(offset, roundi(oct.x * 65535.0))
				raw.encode_u16(offset + 2, roundi(oct.y * 65535.0))
			surfaces[0].vertex_data = raw
			var updated := ArrayMesh.new()
			updated.set("_surfaces", surfaces)
			scene.free()
			quit(ResourceSaver.save(updated, path, ResourceSaver.FLAG_COMPRESS))
			return
		var strip := read_patch("strip")
		strip[Mesh.ARRAY_TEX_UV] = read("weights").to_vector2_array()
		if stage != "ss04":
			strip[Mesh.ARRAY_COLOR] = read("stripcolors").to_color_array()
		var regional := far.mesh.surface_get_arrays(0)
		regional[Mesh.ARRAY_INDEX] = read("remaining").to_int32_array()
		if not save_mesh(strip, "strip") or not save_mesh(regional, "regional"):
			quit(1)
			return
	scene.free()
	quit()

func write_mesh(prefix: String, arrays: Array) -> void:
	for i in [Mesh.ARRAY_VERTEX, Mesh.ARRAY_NORMAL, Mesh.ARRAY_INDEX]:
		FileAccess.open(folder.path_join(prefix + str(i)), FileAccess.WRITE).store_buffer(arrays[i].to_byte_array())

func extract_slopes(bank: Resource = null) -> void:
	var corridor := (load("res://data/rally/%s_corridor.scn" % stage) as PackedScene).instantiate()
	for lod in ["Far", "Ridge", "Detail"]:
		var vertices: FileAccess
		var normals: FileAccess
		var faces: FileAccess
		var offset := 0
		if bank == null:
			vertices = FileAccess.open(folder.path_join(lod), FileAccess.WRITE)
			normals = FileAccess.open(folder.path_join(lod + "Normals"), FileAccess.WRITE)
			if lod == "Detail":
				faces = FileAccess.open(folder.path_join("detail_faces"), FileAccess.WRITE)
		else:
			normals = FileAccess.open(folder.path_join(lod + "Smooth"), FileAccess.READ)
		for tile in corridor.get_children():
			var sector: Node
			var part := tile.get_node_or_null(lod) as MeshInstance3D
			if lod == "Detail":
				sector = (load(stage_dir.path_join("sectores/%s.glb" % tile.name)) as PackedScene).instantiate()
				part = sector.find_child("Ladera DSM", true, false) as MeshInstance3D
			if part:
				for i in part.mesh.get_surface_count():
					if sector or part.mesh.surface_get_name(i) == "Ladera DSM":
						var arrays := part.mesh.surface_get_arrays(i)
						var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
						if bank:
							var key := "%s/%s/%d" % [tile.name, lod, i]
							var smooth := normals.get_buffer(points.size() * 12).to_vector3_array()
							assert(smooth.size() == points.size())
							# Godot 4.7 uncompressed 3D layout: XYZ stream, then
							# octahedral normal and tangent pairs. Keep tangent bytes.
							var data: Dictionary = part.mesh.get("_surfaces")[i]
							var raw: PackedByteArray = data.vertex_data
							var packed := raw.slice(points.size() * 12)
							assert(packed.size() == 8 * points.size())
							for j in smooth.size():
								var oct := smooth[j].octahedron_encode()
								packed.encode_u16(j * 8, roundi(oct.x * 65535.0))
								packed.encode_u16(j * 8 + 2, roundi(oct.y * 65535.0))
							bank.get_meta("slopes")[key] = [data.format, hash(raw), packed]
						else:
							vertices.store_buffer(points.to_byte_array())
							normals.store_buffer(arrays[Mesh.ARRAY_NORMAL].to_byte_array())
							if faces:
								var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
								for j in indices.size():
									indices[j] += offset
								faces.store_buffer(indices.to_byte_array())
								offset += points.size()
			if sector:
				sector.free()
	corridor.free()

func read(key: String) -> PackedByteArray:
	return FileAccess.get_file_as_bytes(folder.path_join(key))

func read_patch(prefix: String) -> Array:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = read(prefix + "positions").to_vector3_array()
	arrays[Mesh.ARRAY_NORMAL] = read(prefix + "normals").to_vector3_array()
	arrays[Mesh.ARRAY_INDEX] = read(prefix + "faces").to_int32_array()
	return arrays

func save_mesh(arrays: Array, key: String) -> bool:
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return ResourceSaver.save(mesh, "res://data/rally/%s_seam_%s.res" % [stage, key], ResourceSaver.FLAG_COMPRESS) == OK
