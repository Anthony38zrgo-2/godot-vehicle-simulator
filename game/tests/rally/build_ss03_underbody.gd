extends SceneTree
## Regenerate with godot --headless --path game --script res://tests/rally/build_ss03_underbody.gd
const ROAD := "res://assets/rally/cdi_stage3/cdi_stage3_collision.glb"



func _initialize() -> void:
	for stage in range(1, 5):
		var road := ROAD.replace("stage3", "stage%d" % stage)
		for suffix in ["", "_Snow"] if stage == 4 else [""]:
			var faces := road_patch(0, -1, false, road, "Collision_Road" + suffix)
			if faces.is_empty():
				push_error("Unexpected grid " + road)
				quit(1)
				return
			var shape := ConcavePolygonShape3D.new()
			shape.backface_collision = true
			shape.set_faces(faces)
			shape.set_meta("source_sha256", FileAccess.get_sha256(road))
			var path := "res://data/rally/cdi_stage%d_underbody%s.res" % [stage, suffix.to_lower()]
			var result := ResourceSaver.save(shape, path, ResourceSaver.FLAG_COMPRESS)
			print(path, " triangles=", faces.size() / 3, " result=", result)
			if result != OK:
				quit(1)
				return
		if stage > 1 and not _bake_context(stage, road.get_base_dir() + "/road_context.glb"):
			quit(1)
			return
	quit()


func _bake_context(stage: int, path: String) -> bool:
	var scene := (load(path) as PackedScene).instantiate()
	var ok := true
	var count := 0
	for part: MeshInstance3D in scene.find_children("RoadContext*Drive*", "MeshInstance3D", true, false):
		var shape := _context_shape(part.mesh.create_trimesh_shape())
		if shape == null:
			ok = false
			break
		shape.set_meta("source_sha256", FileAccess.get_sha256(path))
		var output := "res://data/rally/cdi_stage%d_underbody_%s.res" % [stage, part.name]
		print(output, " triangles=", shape.get_faces().size() / 3)
		if ResourceSaver.save(shape, output, ResourceSaver.FLAG_COMPRESS) != OK:
			ok = false
		count += 1
	scene.free()
	return ok and count == (1 if stage == 2 else 2)


# Remove slivers from the clipped terrain ribbon. Keep the sampled heights
# and reject triangles bridging the outside of a curved continuation.
func _context_shape(source: ConcavePolygonShape3D) -> ConcavePolygonShape3D:
	var original := source.get_faces()
	var points := PackedVector2Array()
	var vertices := PackedVector3Array()
	var origin := original[0]
	var candidates := original.duplicate()
	# Sample long triangle edges before retriangulation to retain the
	# terrain profile across the full width of the ribbon.
	for i in range(0, original.size(), 3):
		for k in 3:
			var start := original[i + k]
			var end := original[i + (k + 1) % 3]
			var steps := ceili(start.distance_to(end) / 0.8)
			for step in range(1, steps):
				candidates.append(start.lerp(end, float(step) / steps))
	for v in candidates:
		var point := Vector2(v.x - origin.x, v.z - origin.z)
		var spacing_sq := 0.0025 if original.has(v) else 0.16
		var duplicate := false
		for other in points:
			if point.distance_squared_to(other) < spacing_sq:
				duplicate = true
				break
		if not duplicate:
			points.append(point)
			vertices.append(v)
	# Local plane fit suppresses sharp changes of grade without flattening
	# constant slopes. Cap the correction at 5 cm and pin the end caps.
	var indices := Geometry2D.triangulate_delaunay(points)
	var raw := vertices.duplicate()
	var center := Vector2.ZERO
	for point in points:
		center += point
	center /= points.size()
	var axis := Vector2.RIGHT
	for iteration in 10:
		var next := Vector2.ZERO
		for point in points:
			next += (point - center) * (point - center).dot(axis)
		axis = next.normalized()
	var low := INF
	var high := -INF
	for point in points:
		low = minf(low, point.dot(axis))
		high = maxf(high, point.dot(axis))
	for i in points.size():
		var xx := 0.0
		var zz := 0.0
		var xz := 0.0
		var sx := 0.0
		var sz := 0.0
		var sy := 0.0
		var xy := 0.0
		var zy := 0.0
		var total := 0.0
		for j in points.size():
			var d := points[j] - points[i]
			var w := maxf(0, 1.0 - d.length_squared() / 4.0)
			if w == 0:
				continue
			var dy := raw[j].y - raw[i].y
			sx += w * d.x
			sz += w * d.y
			sy += w * dy
			xx += w * d.x * d.x
			zz += w * d.y * d.y
			xz += w * d.x * d.y
			xy += w * d.x * dy
			zy += w * d.y * dy
			total += w
		var matrix := Basis(Vector3(xx, xz, sx), Vector3(xz, zz, sz), Vector3(sx, sz, total))
		if absf(matrix.determinant()) > 0.001:
			var fit := matrix.inverse() * Vector3(xy, zy, sy)
			var along := points[i].dot(axis)
			var taper := smoothstep(0.8, 2.0, minf(along - low, high - along))
			vertices[i].y += taper * clampf(fit.z, -0.05, 0.05)
	var faces := PackedVector3Array()
	for i in range(0, indices.size(), 3):
		var a := vertices[indices[i]]
		var b := vertices[indices[i + 1]]
		var c := vertices[indices[i + 2]]
		var mid := (a + b + c) / 3.0
		var inside := false
		for j in range(0, original.size(), 3):
			if Geometry3D.segment_intersects_triangle(mid + Vector3.UP * 5, mid - Vector3.UP * 5, original[j], original[j+1], original[j+2]) != null:
				inside = true
				break
		if not inside:
			continue
		faces.append_array([a, c, b] if (b - a).cross(c - a).y > 0 else [a, b, c])
	if faces.is_empty():
		return null
	var shape := ConcavePolygonShape3D.new()
	shape.backface_collision = true
	shape.set_faces(faces)
	return shape


# Use the source grid because importing the GLB reorders the triangles.
static func road_patch(first: int, last: int, subdivide: bool = false, road: String = ROAD, mesh_name: String = "Collision_Road") -> PackedVector3Array:
	const WIDTH := 41
	var file := FileAccess.open(road, FileAccess.READ)
	if file == null or file.get_32() != 0x46546c67:
		return []
	file.seek(12)
	var size := file.get_32()
	file.get_32()
	var glb: Dictionary = JSON.parse_string(file.get_buffer(size).get_string_from_utf8())
	var faces := PackedVector3Array()
	for mesh in glb.meshes:
		if mesh.name != mesh_name:
			continue
		var accessor: Dictionary = glb.accessors[mesh.primitives[0].attributes.POSITION]
		var view: Dictionary = glb.bufferViews[accessor.bufferView]
		var rows := int(accessor.count) / WIDTH
		if last == -1:
			last = rows - 1
		if last >= rows or int(accessor.count) != rows * WIDTH or glb.accessors[mesh.primitives[0].indices].count != (rows - 1) * 240 or accessor.componentType != 5126 or view.get("byteStride", 12) != 12:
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
