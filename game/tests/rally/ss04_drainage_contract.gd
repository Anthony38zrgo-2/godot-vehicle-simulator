extends SceneTree

const Stream = preload("res://scripts/rally/rally_visual_sector_stream.gd")
const DIR := "res://assets/rally/cdi_stage4"
var stream := Stream.new()
var checked := 0
var changed := 0
var failed := false

func check(ok: bool, label: String) -> void:
	if not ok:
		push_error(label)
		failed = true

func inspect(scene: Node) -> void:
	for part: MeshInstance3D in scene.find_children("*", "MeshInstance3D", true, false):
		var source := part.mesh as ArrayMesh
		for i in source.get_surface_count():
			var mat := source.surface_get_material(i)
			if source.surface_get_name(i) != "ticlio_v_drainage" and (mat == null or mat.resource_name != "ticlio_v_drainage"):
				continue
			var before: Dictionary = source.get("_surfaces")[i]
			stream._apply_drainage_normals(part, i)
			var after: Dictionary = part.mesh.get("_surfaces")[i]
			var a: PackedByteArray = before.vertex_data
			var b: PackedByteArray = after.vertex_data
			var offset: int = before.vertex_count * 12
			check(a.slice(0, offset) == b.slice(0, offset), "Positions changed")
			check(before.index_data == after.index_data, "Indices changed")
			check(before.attribute_data == after.attribute_data, "UVs changed")
			check(source.shadow_mesh == part.mesh.shadow_mesh, "Shadow mesh changed")
			check(source != part.mesh and source.get("_surfaces")[i].vertex_data == a, "Source mesh modified or stale bank")
			for j in range(offset, a.size(), 8):
				if a.decode_u32(j) != b.decode_u32(j):
					changed += 1
				check(a.decode_u32(j + 4) == b.decode_u32(j + 4), "Tangent changed")
			checked += 1
	scene.free()

func _initialize() -> void:
	var road := stream._new_asphalt_material()
	var drain := stream._drainage_material()
	for param in ["psx_snap_strength", "psx_snap_resolution"]:
		check(road.get_shader_parameter(param) == drain.get_shader_parameter(param), "Projection mismatch")
	var folder := DIR + "/sectores/"
	for file in DirAccess.get_files_at(folder):
		if file.ends_with(".glb"):
			inspect((load(folder + file) as PackedScene).instantiate())
	var detail := checked
	inspect((load("res://data/rally/ss04_corridor.scn") as PackedScene).instantiate())
	check(detail > 0 and checked > detail and checked == stream._drainage_normals.size() and changed > 0, "Incomplete coverage")
	print("SS04_DRAINAGE detail=", detail, " proxy=", checked - detail, " changed=", changed, " passed=", not failed)
	stream.free()
	quit(1 if failed else 0)
