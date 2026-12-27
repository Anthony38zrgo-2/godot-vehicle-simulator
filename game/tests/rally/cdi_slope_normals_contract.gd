extends SceneTree
## Verify CDI normal overrides for every sector, including inactive LODs.
const Stream = preload("res://scripts/rally/rally_visual_sector_stream.gd")
const RIM_COUNTS := [3272, 2098, 3784, 2799]
var counts := {"Detail": 0, "Far": 0, "Ridge": 0}
var changes := {"Detail": 0, "Far": 0, "Ridge": 0}
var rim := {}
var matches := {"Detail": {}, "Far": {}, "Ridge": {}}

func _initialize() -> void:
	var ok := true
	for number in range(1, 5):
		var passed := check(number)
		print("SS%02d_SLOPES " % number, "PASS" if passed else "FAIL", " vertices=", counts)
		ok = passed and ok
	quit(0 if ok else 1)

func check(number: int) -> bool:
	rim.clear()
	for lod in counts:
		counts[lod] = 0
		changes[lod] = 0
		matches[lod].clear()
	var dir := "res://assets/rally/cdi_stage%d/sectores/" % number
	var stage := "ss%02d" % number
	var strip := load("res://data/rally/%s_seam_strip.res" % stage) as ArrayMesh
	var arrays := strip.surface_get_arrays(0)
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var uv: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	for i in vertices.size():
		# The band with zero blend includes the inner boundary.
		if uv[i].x == 0.0:
			rim[vertices[i]] = arrays[Mesh.ARRAY_NORMAL][i]
	var stream := Stream.new()
	var original := (load("res://data/rally/%s_corridor.scn" % stage) as PackedScene).instantiate()
	stream._corridor_id = stage
	for tile in original.get_children():
		stream._sectors.append({"path": dir + str(tile.name) + ".glb"})
	var ok := stream._install_cdi_corridor()
	for path: String in stream._corridor_tiles:
		var tile: Node = stream._corridor_tiles[path]
		for lod in ["Far", "Ridge"]:
			if tile.has_node(lod):
				var source := original.get_node("%s/%s" % [tile.name, lod]) as MeshInstance3D
				ok = compare(source.mesh, tile.get_node(lod).mesh, lod) and ok
		var detail := (load(path) as PackedScene).instantiate()
		var slope := detail.find_child("Ladera DSM", true, false) as MeshInstance3D
		if slope:
			var before := slope.mesh
			stream._apply_slope_normals(slope, tile.name, "Detail")
			ok = compare(before, slope.mesh, "Detail") and ok
		detail.free()
	original.free()
	stream.free()
	for lod in counts:
		ok = ok and changes[lod] > 0 and matches[lod].size() == RIM_COUNTS[number - 1]
		print(lod, " shared rim=", matches[lod].size())
	return ok

func compare(source: ArrayMesh, target: ArrayMesh, lod: String) -> bool:
	if source.get_surface_count() != target.get_surface_count() or source.shadow_mesh != target.shadow_mesh:
		return false
	for i in source.get_surface_count():
		var a := source.surface_get_arrays(i)
		var b := target.surface_get_arrays(i)
		var key := source.surface_get_name(i)
		if target.surface_get_name(i) != key or source.surface_get_primitive_type(i) != target.surface_get_primitive_type(i):
			return false
		for channel in [Mesh.ARRAY_VERTEX, Mesh.ARRAY_INDEX, Mesh.ARRAY_TANGENT, Mesh.ARRAY_TEX_UV, Mesh.ARRAY_TEX_UV2, Mesh.ARRAY_COLOR]:
			if a[channel] != b[channel]:
				push_error("Changed %s %s channel %d" % [lod, key, channel])
				return false
		var normals: PackedVector3Array = b[Mesh.ARRAY_NORMAL]
		if lod != "Detail" and key != "Ladera DSM":
			if normals != a[Mesh.ARRAY_NORMAL]:
				push_error("Changed non-slope normals: " + key)
				return false
			continue
		var positions: PackedVector3Array = b[Mesh.ARRAY_VERTEX]
		counts[lod] += positions.size()
		if normals.size() != positions.size():
			return false
		var old_normals: PackedVector3Array = a[Mesh.ARRAY_NORMAL]
		for j in positions.size():
			if old_normals[j].dot(normals[j]) < 0.999:
				changes[lod] += 1
			if not normals[j].is_finite() or absf(normals[j].length() - 1.0) > 0.001:
				return false
			if rim.has(positions[j]):
				if normals[j].dot(rim[positions[j]]) < 0.99999:
					return false
				matches[lod][positions[j]] = true
	return true
