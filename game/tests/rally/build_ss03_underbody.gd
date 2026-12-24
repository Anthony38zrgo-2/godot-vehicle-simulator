extends SceneTree
## Regenerate with godot --headless --path game --script res://tests/rally/build_ss03_underbody.gd
const ROAD := "res://assets/rally/cdi_stage3/cdi_stage3_collision.glb"
const OUTPUT := "res://data/rally/cdi_stage3_underbody.res"


func _initialize() -> void:
	var faces := road_patch(0, 11341)
	if faces.is_empty():
		push_error("Unexpected SS03 road grid")
		quit(1)
		return
	var shape := ConcavePolygonShape3D.new()
	shape.backface_collision = true
	shape.set_faces(faces)
	shape.set_meta("source_sha256", FileAccess.get_sha256(ROAD))
	var result := ResourceSaver.save(shape, OUTPUT, ResourceSaver.FLAG_COMPRESS)
	print("SS03_UNDERBODY triangles=", faces.size() / 3, " result=", result)
	quit(result)


# Use the source grid because importing the GLB reorders the triangles.
static func road_patch(first: int, last: int, subdivide: bool = false) -> PackedVector3Array:
	const WIDTH := 41
	var file := FileAccess.open(ROAD, FileAccess.READ)
	if file == null or file.get_32() != 0x46546c67:
		return []
	file.seek(12)
	var size := file.get_32()
	file.get_32()
	var glb: Dictionary = JSON.parse_string(file.get_buffer(size).get_string_from_utf8())
	var faces := PackedVector3Array()
	for mesh in glb.meshes:
		if mesh.name != "Collision_Road":
			continue
		var accessor: Dictionary = glb.accessors[mesh.primitives[0].attributes.POSITION]
		var view: Dictionary = glb.bufferViews[accessor.bufferView]
		if accessor.count != 11342 * WIDTH or accessor.componentType != 5126 or view.get("byteStride", 12) != 12:
			return []
		file.seek(28 + size + int(view.get("byteOffset", 0)) + int(accessor.get("byteOffset", 0)) + first * WIDTH * 12)
		var points := PackedVector3Array()
		for i in (last - first + 1) * WIDTH:
			points.append(Vector3(file.get_float(), file.get_float(), file.get_float()))
		var row := 0
		while row < last - first:
			var step := mini(2, last - first - row)
			# Preserve coarse stations and both ends of the road.
			if points[row * WIDTH + 20].distance_to(points[(row + step) * WIDTH + 20]) > 0.8:
				step = 1
			for col in range(0, WIDTH - 1, 2):
				var i: int = row * WIDTH + col
				var j := i + step * WIDTH
				_triangle(faces, points[i], points[j + 2], points[i + 2], subdivide)
				_triangle(faces, points[i], points[j], points[j + 2], subdivide)
			row += step
		break
	return faces


static func _triangle(faces: PackedVector3Array, a: Vector3, b: Vector3, c: Vector3, subdivide: bool) -> void:
	if subdivide:
		var x := (a + b) * 0.5
		var y := (b + c) * 0.5
		var z := (a + c) * 0.5
		faces.append_array([a, x, z, x, b, y, z, y, c, x, y, z])
	else:
		faces.append_array([a, b, c])
