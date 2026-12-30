extends SceneTree

# godot --headless --path game --script ../tools/rally/bake_ss04_drainage.gd
# Accumulate across tile boundaries, separately for the detail and proxy meshes.
var bank := Resource.new()
var entries := {}
var parts := {}
var corners := {}

func collect(part: MeshInstance3D) -> void:
	var mesh := part.mesh as ArrayMesh
	for i in mesh.get_surface_count():
		var mat := mesh.surface_get_material(i)
		if mesh.surface_get_name(i) != "ticlio_v_drainage" and (mat == null or mat.resource_name != "ticlio_v_drainage"):
			continue
		var data: Dictionary = mesh.get("_surfaces")[i]
		var raw: PackedByteArray = data.vertex_data
		var key := hash(raw)
		assert(not parts.has(key))
		var arrays := mesh.surface_get_arrays(i)
		var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var packed := raw.slice(points.size() * 12)
		assert(packed.size() == 8 * points.size())
		parts[key] = [points, normals, packed]
		for j in range(0, indices.size(), 3):
			for k in 3:
				var idx := indices[j + k]
				var p := points[idx]
				var a := points[indices[j + (k + 1) % 3]] - p
				var b := points[indices[j + (k + 2) % 3]] - p
				var normal := b.cross(a).normalized()
				if normal.is_zero_approx():
					continue
				if not corners.has(p):
					corners[p] = []
				corners[p].append(normal * a.angle_to(b))

func bake() -> void:
	var changed := 0
	for key in parts:
		var points: PackedVector3Array = parts[key][0]
		var normals: PackedVector3Array = parts[key][1]
		var packed: PackedByteArray = parts[key][2]
		for i in points.size():
			var total := Vector3.ZERO
			# Retain the V crease (~64 degrees). Angle weighting avoids bias
			# from the fan of short triangles along the asphalt edge.
			for contribution: Vector3 in corners.get(points[i], []):
				if normals[i].dot(contribution.normalized()) > 0.75:
					total += contribution
			if total.is_zero_approx():
				continue
			var n := total.normalized()
			if n.distance_to(normals[i]) > 0.001:
				changed += 1
			var oct := n.octahedron_encode()
			packed.encode_u16(i * 8, roundi(oct.x * 65535.0))
			packed.encode_u16(i * 8 + 2, roundi(oct.y * 65535.0))
		entries[key] = packed
	print("Drainage surfaces=", parts.size(), " changed normals=", changed)
	parts.clear()
	corners.clear()

func _initialize() -> void:
	var folder := "res://assets/rally/cdi_stage4/sectores/"
	for file in DirAccess.get_files_at(folder):
		if file.ends_with(".glb"):
			var sector := (load(folder + file) as PackedScene).instantiate()
			for part in sector.find_children("*", "MeshInstance3D", true, false):
				collect(part)
			sector.free()
	bake()
	var corridor := (load("res://data/rally/ss04_corridor.scn") as PackedScene).instantiate()
	for part in corridor.find_children("*", "MeshInstance3D", true, false):
		collect(part)
	corridor.free()
	bake()
	bank.set_meta("drainage", entries)
	quit(ResourceSaver.save(bank, "res://data/rally/ss04_drainage_normals.res", ResourceSaver.FLAG_COMPRESS))
