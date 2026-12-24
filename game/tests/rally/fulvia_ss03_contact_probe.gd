extends SceneTree
## godot --headless --fixed-fps 120 --path game --script res://tests/rally/fulvia_ss03_contact_probe.gd
## Append -- --stress for 9412 one-tick replays. Compare against --coarse
## --original and --subdivide separately. Both controls change only the test scene.
## Angles, mass properties and motion are from two simulated passes into
## the km 5.72 landing at 39 and 38 m/s, immediately before the velocity jump.
const CAR := preload("res://scenes/rally/lancia_fulvia.tscn")
const ROAD := "res://assets/rally/cdi_stage3/cdi_stage3_collision.glb"
const CASES := [
	{
		"pose": Transform3D(
			Vector3(0.6629731, -0.022078091, 0.74831766),
			Vector3(-0.02232928, 0.9985372, 0.04924314),
			Vector3(-0.74831015, -0.04935627, 0.66151035),
			Vector3(2647.0889, 133.52472, 1032.112)),
		"velocity": Vector3(27.23773, 1.3118188, -24.114258),
		"omega": Vector3(-0.104949676, -0.0016211484, 0.3798053),
		"mass": 857.99, "inertia": Vector3(943.7301, 1000.2591, 136.24974),
		"com": Vector3(0.0036175488, 0.47304896, -0.28144708),
	},
	{
		"pose": Transform3D(
			Vector3(0.6628578, -0.022379018, 0.74841076),
			Vector3(-0.020163424, 0.9986572, 0.047720384),
			Vector3(-0.7484737, -0.04672235, 0.6615165),
			Vector3(2646.9453, 133.4757, 1033.06)),
		"velocity": Vector3(26.377275, 1.875395, -23.33339),
		"omega": Vector3(0.06355879, -0.0050255395, 0.12930684),
		"mass": 857.98, "inertia": Vector3(944.53143, 1001.0959, 136.21378),
		"com": Vector3(0.0036192585, 0.4733224, -0.28113562),
	},
]


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var track := RallyTrackCollisionBuilder.new()
	track.collision_scene_path = ROAD
	track.terrain_surface_group = "Road"
	root.add_child(track)
	if not track.build_collision() or Engine.physics_ticks_per_second != 120:
		push_error("Requires SS03 collision and 120 Hz")
		quit(1)
		return
	await physics_frame
	var road := track.get_node_or_null("TrackCollision_Collision_Road") as StaticBody3D
	if road == null:
		push_error("Missing SS03 road")
		quit(1)
		return
	var mode := "original"
	if "--coarse" in args or "--subdivide" in args:
		mode = "subdivide" if "--subdivide" in args else "coarse"
		var faces := preload("res://tests/rally/build_ss03_underbody.gd").road_patch(10320, 10448, mode == "subdivide")
		if faces.is_empty():
			push_error("SS03 grid layout changed")
			quit(1)
			return
		var collision := road.get_child(0) as CollisionShape3D
		(collision.shape as ConcavePolygonShape3D).set_faces(faces)

	# Copy only the hulls. No wheel casts, suspension solver or vehicle callback.
	var source := CAR.instantiate() as RallyEscortVehicle
	root.add_child(source)
	var body := RigidBody3D.new()
	body.physics_material_override = source.physics_material_override
	body.collision_layer = source.collision_layer
	body.collision_mask = source.collision_mask
	body.linear_damp_mode = source.linear_damp_mode
	body.angular_damp_mode = source.angular_damp_mode
	body.continuous_cd = source.continuous_cd
	body.contact_monitor = true
	body.max_contacts_reported = source.max_contacts_reported
	body.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	for child in source.get_children():
		if child is CollisionShape3D:
			body.add_child(child.duplicate())
	source.free()
	root.add_child(body)
	body.freeze = true
	if mode == "original" and "--original" not in args:
		mode = "dual"
		if not track.install_ss03_underbody(body):
			quit(1)
			return
		var proxy := track.get_node("SS03UnderbodyRoad") as StaticBody3D
		var shape := (proxy.get_child(0) as CollisionShape3D).shape
		if shape.get_meta("source_sha256") != FileAccess.get_sha256(ROAD):
			push_error("Regenerate SS03 underbody after road changes")
			quit(1)
			return
	await physics_frame
	var stress := "--stress" in args
	var heights := range(-25, 26, 2) if stress else [0]
	var offsets := range(-90, 91) if stress else range(-60, 61)
	var runs := 0
	var contacts := 0
	var spikes := 0
	var peak := Vector3.ZERO
	for sample in CASES:
		body.mass = sample.mass
		body.inertia = sample.inertia
		body.center_of_mass = sample.com
		for height in heights:
			for offset in offsets:
				body.global_transform = sample.pose
				body.global_position += (body.global_basis.x * offset + Vector3.UP * height) * 0.001
				body.freeze = false
				body.linear_velocity = sample.velocity
				body.angular_velocity = sample.omega
				await physics_frame
				runs += 1
				var dv: Vector3 = body.linear_velocity - sample.velocity
				if body.get_contact_count() > 0:
					contacts += 1
					if mode == "dual" and not body.get_colliding_bodies().has(track.get_node("SS03UnderbodyRoad")):
						push_error("Unexpected collider under chassis")
						quit(1)
						return
				if dv.y > peak.y:
					peak = dv
				# Near-tangential motion. Count only an upward kick coinciding
				# with a large loss of speed along the road in the same tick.
				if dv.y > 2.0 and -dv.dot(sample.velocity.normalized()) > 4.0:
					if spikes == 0:
						print("SS03_FIRST_SPIKE offset_mm=", offset, " height_mm=", height, " dv=", dv)
					spikes += 1
				body.freeze = true
				await physics_frame
	print("SS03_HULL mode=", mode, " runs=", runs, " with_contact=", contacts,
		" spikes=", spikes, " peak_dv=", peak)
	if contacts == 0:
		push_error("No road contacts during replay")
	quit(1 if contacts == 0 or spikes > 0 else 0)
