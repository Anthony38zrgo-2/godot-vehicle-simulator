extends Node3D

const HEIGHT_M := 2.0
const TILE_M := 6.0
const FOREGROUND_OFFSET_M := 0.60
const CLIFF_PROBE_STEP_M := 3.0
const MIN_CLIFF_RUN_M := 5.0
const MAX_SEGMENT_M := 2.0
const TEXTURE_DIR := "res://assets/rally/cdi_stage1/puna_seca/"
enum Style { START, MIDDLE, END, LOW, MIXED, HIGH }
const TEXTURE_NAMES := [
	"puna_border_start.png", "puna_border_middle.png", "puna_border_end.png",
	"puna_border_low.png", "puna_border_mixed.png", "puna_border_high.png",
]

static var _materials: Array[StandardMaterial3D] = []


func build(collision: RallyTrackCollisionBuilder, grass: Node3D, stream: RallyVisualSectorStream,
		route: Array[Vector3]) -> void:
	var wall := collision.get_node_or_null("TrackCollision_Collision_Barrier_Rajuntay/TrackCollisionShape") as CollisionShape3D
	if wall == null or not wall.shape is ConcavePolygonShape3D:
		return
	if _materials.is_empty():
		for texture_name in TEXTURE_NAMES:
			var texture := load(TEXTURE_DIR + texture_name) as Texture2D
			if texture == null:
				_materials.clear()
				return
			var image := texture.get_image()
			if not image.has_mipmaps():
				image.generate_mipmaps()
				texture = ImageTexture.create_from_image(image)
			var material := StandardMaterial3D.new()
			material.albedo_texture = texture
			material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
			material.alpha_scissor_threshold = 0.4
			material.cull_mode = BaseMaterial3D.CULL_DISABLED
			material.vertex_color_use_as_albedo = true
			material.roughness = 1.0
			material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
			material.texture_repeat = false
			_materials.append(material)

	var points := {}
	var neighbors := {}
	var faces := (wall.shape as ConcavePolygonShape3D).get_faces()
	for i in range(0, faces.size(), 3):
		var keys: Array[Vector2i] = []
		for j in 3:
			var p := wall.global_transform * faces[i + j]
			var key := Vector2i((Vector2(p.x, p.z) * 1000.0).round())
			var base := p + Vector3.UP * 2.0
			if not points.has(key) or base.y < points[key].y:
				# The authored collision extends 2 m below the terrain.
				points[key] = base
			if not keys.has(key):
				keys.append(key)
		if keys.size() == 2:
			_connect(neighbors, keys[0], keys[1])
			_connect(neighbors, keys[1], keys[0])

	var sectors := {}
	var cliff_length := 0.0
	var keys := neighbors.keys()
	# Start at open ends, then consume any closed loops.
	for endpoints_only in [true, false]:
		for key in keys:
			var links: Array = neighbors[key]
			if links.is_empty() or (endpoints_only and links.size() == 2):
				continue
			while not links.is_empty():
				var run: Array[Vector3] = [points[key]]
				var current: Vector2i = key
				while not neighbors[current].is_empty():
					var next: Vector2i = neighbors[current].pop_back()
					neighbors[next].erase(current)
					run.append(points[next])
					current = next
					if current == key:
						break
				var closed: bool = current == key
				var inside := _route_side(run, route)
				for cliff in _cliff_runs(run, closed, inside, collision.collision_layer):
					var rim: Array[Vector3] = cliff.points
					var loop: bool = cliff.closed
					cliff_length += cliff.length
					_add_run(rim, loop, HEIGHT_M, sectors, grass, stream, collision.collision_layer)
					var front := _foreground_run(rim, loop, inside)
					_add_run(front, loop, HEIGHT_M * 0.5, sectors, grass, stream, collision.collision_layer)

	var panels := 0
	for path in sectors:
		var bucket: Array = sectors[path]
		for surface in bucket:
			panels += surface.size()
		if stream != null and not path.is_empty():
			stream.register_content(path, _spawn.bind(bucket))
		else:
			_spawn(self, bucket)
	print("CDI_PUNA_BORDERS_READY panels=", panels, " sectors=", sectors.size(), " cliff_m=", roundi(cliff_length))


func _connect(neighbors: Dictionary, a: Vector2i, b: Vector2i) -> void:
	if not neighbors.has(a):
		neighbors[a] = []
	if not neighbors[a].has(b):
		neighbors[a].append(b)


func _route_side(run: Array[Vector3], route: Array[Vector3]) -> float:
	# The collision mesh can be traversed in either direction. Vote for the
	# route-facing side at several knots, then keep a consistent offset.
	var votes := 0
	for sample in mini(run.size() - 1, 11):
		var i := floori(float(sample) * (run.size() - 1) / mini(run.size() - 1, 11))
		var center := (run[i] + run[i + 1]) * 0.5
		var closest := center
		var nearest := INF
		for point in route:
			var distance := Vector2(point.x - center.x, point.z - center.z).length_squared()
			if distance < nearest:
				closest = point
				nearest = distance
		var left := Vector3.UP.cross(run[i + 1] - run[i])
		votes += 1 if left.dot(closest - center) >= 0.0 else -1
	return 1.0 if votes >= 0 else -1.0


func _cliff_runs(run: Array[Vector3], closed: bool, inside: float, mask: int) -> Array[Dictionary]:
	var sections: Array[Dictionary] = []
	var points: Array[Vector3] = []
	var length := 0.0
	for i in range(1, run.size()):
		var a := run[i - 1]
		var b := run[i]
		var horizontal := Vector2(b.x - a.x, b.z - a.z).length()
		var count := maxi(1, ceili(horizontal / CLIFF_PROBE_STEP_M))
		var inward := Vector3.UP.cross(b - a).normalized() * inside
		for j in count:
			var p := a.lerp(b, float(j) / count)
			var q := a.lerp(b, float(j + 1) / count)
			if _faces_cliff((p + q) * 0.5, inward, mask):
				if points.is_empty():
					points.append(p)
				points.append(q)
				length += horizontal / count
			elif not points.is_empty():
				sections.append({"points": points, "length": length, "closed": false})
				points = []
				length = 0.0
	if not points.is_empty():
		if closed and sections.is_empty() and points[0].is_equal_approx(points[-1]):
			sections.append({"points": points, "length": length, "closed": true})
		elif closed and not sections.is_empty() and points[-1].is_equal_approx(sections[0].points[0]):
			points.pop_back()
			points.append_array(sections[0].points)
			sections[0].points = points
			sections[0].length += length
		else:
			sections.append({"points": points, "length": length, "closed": false})
	return sections.filter(func(section: Dictionary) -> bool: return section.length >= MIN_CLIFF_RUN_M)


func _faces_cliff(p: Vector3, inward: Vector3, mask: int) -> bool:
	# Confirm a descending profile away from the road and reject rims reached
	# by climbing the nearby slope. A missing terrain hit cannot confirm a drop.
	var inside_near := _terrain_height(p + inward * 3.0, mask)
	if inside_near < p.y - 1.1:
		return false
	var inside_far := _terrain_height(p + inward * 8.0, mask)
	if inside_far < p.y - 2.0:
		return false
	var near := _terrain_height(p - inward * 2.0, mask)
	if near > p.y - 0.25 or not is_finite(near):
		return false
	var mid := _terrain_height(p - inward * 6.0, mask)
	if mid > p.y - 1.4 or not is_finite(mid):
		return false
	var far := _terrain_height(p - inward * 14.0, mask)
	return is_finite(far) and p.y - far >= 4.5 and mid - far >= 1.8


func _terrain_height(p: Vector3, mask: int) -> float:
	var query := PhysicsRayQueryParameters3D.create(p + Vector3.UP * 25.0, p - Vector3.UP * 65.0, mask)
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty() or hit.collider.get_meta("collision_role", "") != "terrain":
		return -INF
	return hit.position.y


func _foreground_run(run: Array[Vector3], closed: bool, inside: float) -> Array[Vector3]:
	var offset := FOREGROUND_OFFSET_M * inside

	var front: Array[Vector3] = []
	var count := run.size() - 1 if closed else run.size()
	for i in count:
		var prev := posmod(i - 1, count) if closed else maxi(i - 1, 0)
		var next := (i + 1) % count if closed else mini(i + 1, count - 1)
		var before := Vector3.UP.cross(run[i] - run[prev]).normalized()
		var after := Vector3.UP.cross(run[next] - run[i]).normalized()
		var miter := (before + after).normalized()
		var projection := maxf(0.6, maxf(miter.dot(before), miter.dot(after)))
		front.append(run[i] + miter * (offset / projection))
	if closed:
		front.append(front[0])
	return front


func _add_run(run: Array[Vector3], closed: bool, height: float, sectors: Dictionary, grass: Node3D,
		stream: RallyVisualSectorStream, mask: int) -> void:
	var length := 0.0
	for i in range(1, run.size()):
		length += Vector2(run[i].x - run[i - 1].x, run[i].z - run[i - 1].z).length()
	if length < 0.001:
		return
	var tiles := maxi(1 if closed else 2, roundi(length / (TILE_M * height / HEIGHT_M)))
	var tile_m := length / tiles
	var distance := 0.0
	var tile := 0
	var front := height < HEIGHT_M
	var patch := FastNoiseLite.new()
	patch.seed = hash([run[0], front])
	patch.frequency = 0.065
	var sample_a := _sample_ground(run[0], grass, mask, front)
	for i in range(1, run.size()):
		var a := run[i - 1]
		var b := run[i]
		var span := Vector2(b.x - a.x, b.z - a.z).length()
		var end := distance + span
		var span_start := distance
		while distance < end - 0.00001:
			var tile_end := (tile + 1) * tile_m
			var limit := minf(end, minf(tile_end, distance + MAX_SEGMENT_M))
			var p := a.lerp(b, (distance - span_start) / span)
			var q := a.lerp(b, (limit - span_start) / span)
			var sample_b := _sample_ground(q, grass, mask, front)
			var path := stream.sector_for_point((p + q) * 0.5) if stream != null else ""
			if not sectors.has(path):
				var bucket: Array[Array] = []
				for style in TEXTURE_NAMES.size():
					bucket.append([])
				sectors[path] = bucket
			var variation := patch.get_noise_1d((tile + 0.5) * tile_m)
			var style := Style.MIXED
			if not closed and tile == 0:
				style = Style.START
			elif not closed and tile == tiles - 1:
				style = Style.END
			elif variation < -0.16:
				style = Style.LOW
			elif variation > 0.23:
				style = Style.HIGH
			elif variation > 0.05:
				style = Style.MIDDLE
			sectors[path][style].append([
				sample_a[0], sample_b[0], sample_a[1], sample_b[1],
				clampf(distance / tile_m - tile, 0.0, 1.0),
				clampf(limit / tile_m - tile, 0.0, 1.0),
				height,
			])
			sample_a = sample_b
			distance = limit
			if distance >= tile_end - 0.00001:
				tile = mini(tile + 1, tiles - 1)
		distance = end


func _sample_ground(p: Vector3, grass: Node3D, mask: int, ground_height: bool) -> Array:
	var ray := PhysicsRayQueryParameters3D.create(p + Vector3.UP * 2.0, p - Vector3.UP * 2.0, mask)
	var hit := get_world_3d().direct_space_state.intersect_ray(ray)
	var normal := Vector3.UP
	if not hit.is_empty() and hit.collider.get_meta("collision_role", "") == "terrain":
		normal = hit.normal
		if ground_height:
			p.y = hit.position.y
	var tint: Vector3 = grass._compute_world_tint(p, normal)
	return [p, Color(tint.x, tint.y, tint.z)]


func _spawn(parent: Node3D, bucket: Array) -> void:
	var mesh := ArrayMesh.new()
	for style in _materials.size():
		if bucket[style].is_empty():
			continue
		var surface := SurfaceTool.new()
		surface.begin(Mesh.PRIMITIVE_TRIANGLES)
		surface.set_material(_materials[style])
		for panel in bucket[style]:
			var a := parent.to_local(panel[0])
			var b := parent.to_local(panel[1])
			var top_a := parent.to_local(panel[0] + Vector3.UP * float(panel[6]))
			var top_b := parent.to_local(panel[1] + Vector3.UP * float(panel[6]))
			surface.set_normal(Vector3.UP.cross(b - a).normalized())
			for vertex in [
				[a, panel[2], Vector2(panel[4], 1.0)],
				[b, panel[3], Vector2(panel[5], 1.0)],
				[top_b, panel[3], Vector2(panel[5], 0.0)],
				[a, panel[2], Vector2(panel[4], 1.0)],
				[top_b, panel[3], Vector2(panel[5], 0.0)],
				[top_a, panel[2], Vector2(panel[4], 0.0)],
			]:
				surface.set_color(vertex[1])
				surface.set_uv(vertex[2])
				surface.add_vertex(vertex[0])
		surface.commit(mesh)
	var instance := MeshInstance3D.new()
	instance.name = "PunaBorderPanels"
	instance.mesh = mesh
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(instance)
