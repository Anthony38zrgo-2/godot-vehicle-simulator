extends SceneTree
## godot --headless --fixed-fps 120 --path game --script res://tests/rally/cdi_underbody_stress.gd
## Isolate road contacts from banks and barriers. Replay a small rounded
## chassis contact at grazing incidence in opposite directions on each patch.
const LAYER := FordRallyVehicleSimulation.UNDERBODY_LAYER
var failures := 0

func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	for stage in range(1, 5):
		await _stage(stage)
	print("CDI_STRESS failures=", failures)
	quit(int(failures != 0))


func _stage(stage: int) -> void:
	var path := "res://assets/rally/cdi_stage%d/" % stage
	var track := RallyTrackCollisionBuilder.new()
	root.add_child(track)
	track.collision_scene_path = path + "cdi_stage%d_collision.glb" % stage
	var context: Node3D
	if stage > 1:
		context = load(path + "road_context.glb").instantiate()
		root.add_child(context)
	var body := RigidBody3D.new()
	body.collision_layer = 2
	body.contact_monitor = true
	body.max_contacts_reported = 8
	body.continuous_cd = true
	body.freeze = true
	var hit := CollisionShape3D.new()
	var sphere := SphereShape3D.new()
	sphere.radius = 0.12
	hit.shape = sphere
	body.add_child(hit)
	root.add_child(body)
	if not await track.build_collision(null, context) or not track.install_cdi_underbody(body):
		failures += 1
		return
	await physics_frame
	var count := 0
	for road in track.get_children():
		if not road is StaticBody3D:
			continue
		if not road.get_meta("is_stage_road", false):
			body.add_collision_exception_with(road)
		elif road.collision_layer == LAYER:
			count += 1
			var shape: ConcavePolygonShape3D = road.get_child(0).shape
			if not shape.backface_collision:
				failures += 1
			var source := path + "road_context.glb" if "Context" in str(road.name) else track.collision_scene_path
			if shape.get_meta("source_sha256", "") != FileAccess.get_sha256(source):
				failures += 1
			await _probe(body, road, shape.get_faces())
		elif not body.get_collision_exceptions().has(road) or road.collision_layer != 1:
			failures += 1
	if count != [1, 2, 3, 4][stage - 1] or body.collision_mask != (1 | LAYER):
		failures += 1
	track.clear_collision()
	if body.collision_mask != 1:
		failures += 1
	body.free()
	track.free()
	if context:
		context.free()


func _probe(body: RigidBody3D, road: StaticBody3D, faces: PackedVector3Array) -> void:
	var xf: Transform3D = road.get_child(0).global_transform
	var contacts := [0, 0]
	var spikes := 0
	var peak := 0.0
	var edge_test := "--edges" in OS.get_cmdline_user_args()
	var context := "Context" in str(road.name)
	var samples := mini(256, faces.size() / 3) if edge_test else 256
	var axis := Vector3.ZERO
	var center := Vector3.ZERO
	if context:
		var bounds := AABB(faces[0], Vector3.ZERO)
		for v in faces:
			bounds = bounds.expand(v)
		center = xf * bounds.get_center()
		# Principal horizontal direction of the short continuation.
		var xx := 0.0
		var zz := 0.0
		var xz := 0.0
		for v in faces:
			var delta := xf * v - center
			xx += delta.x * delta.x
			zz += delta.z * delta.z
			xz += delta.x * delta.z
		var angle := 0.5 * atan2(2.0 * xz, xx - zz)
		axis = Vector3(cos(angle), 0, sin(angle))
	var space := body.get_world_3d().direct_space_state
	for sample in samples:
		var i := (sample * (faces.size() / 3) / samples) * 3
		if not context and not edge_test:
			# 20 quads per baked station. Sweep three longitudinal lanes.
			i = (sample * (faces.size() / 120) / samples) * 120 + (6 + 4 * (sample % 3)) * 6 + 3
		var a := xf * faces[i]
		var b := xf * faces[i + 1]
		var c := xf * faces[i + 2]
		var normal := (b - a).cross(c - a).normalized()
		if normal.y < 0:
			normal = -normal
		var point := (a + b + c) / 3.0
		var tangent := (c - b).normalized() if edge_test else (b - a).normalized()
		if context and not edge_test:
			point = center + axis * (16.0 * sample / samples - 8.0) + axis.cross(Vector3.UP) * ((sample % 3) - 1)
			var ray := PhysicsRayQueryParameters3D.create(point + Vector3.UP * 6, point - Vector3.UP * 6, LAYER)
			var result := space.intersect_ray(ray)
			if result.get("collider") != road:
				continue
			point = result.position
			normal = result.normal
			tangent = axis.slide(normal).normalized()
		if normal.y < 0.7:
			continue
		for side in 2:
			var velocity := tangent * (1 - 2 * side) * (35.0 + sample % 21)
			body.global_position = point + normal * 0.115
			body.freeze = false
			body.linear_velocity = velocity
			body.angular_velocity = Vector3.ZERO
			await physics_frame
			if body.get_colliding_bodies().has(road):
				contacts[side] += 1
			var dv := body.linear_velocity - velocity
			peak = maxf(peak, dv.y)
			if dv.y > 2 and -dv.dot(velocity.normalized()) > 4:
				spikes += 1
				if "--trace" in OS.get_cmdline_user_args():
					print("SPIKE ",point," ",normal," ",velocity," ",dv)
			body.freeze = true
			await physics_frame
	print(road.name, " samples/side=", samples, " contacts=", contacts, " spikes=", spikes, " peak_dy=", peak)
	if contacts.min() < samples * 0.95 or spikes > 0:
		failures += 1
