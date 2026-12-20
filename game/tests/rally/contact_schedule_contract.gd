extends SceneTree
## Exercise the obstacle guard with an actual Jolt space and a stable synthetic contact.
func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	var sim := FordRallyVehicleSimulation.new()
	if not sim.configure_contact_schedule("cdi_stage1", "adaptive"):
		quit(1)
		return
	var scheduler = sim.contact_scheduler
	var body := RigidBody3D.new()
	body.freeze = true
	root.add_child(body)
	var road := StaticBody3D.new()
	road.set_meta("is_stage_road", true)
	road.set_meta("collision_role", "terrain")
	root.add_child(road)
	var p := Vector3(-26.5, 0.3, 43.5)
	sim.wheel_positions_local.append(Vector3.ZERO)
	sim.wheel_radii.append(0.3)
	sim.wheel_widths.append(0.18)
	sim.wheel_loads[0] = 3000.0
	sim.last_contacts[0] = {"hit": true, "collider": road, "distance": 0.3, "safe_fraction": 0.5,
		"position": p - Vector3.UP * 0.3, "normal": Vector3.UP, "is_tread": true,
		"collision_count": 1, "isolated": false, "coherent": true, "low_confidence": false,
		"deep_recovery": false, "recovered_overlap": false, "elevated_m": 0.0, "barrier_hits": []}
	var obstacle := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	obstacle.add_child(shape)
	obstacle.position = p
	for blocked in [false, true]:
		if blocked:
			root.add_child(obstacle)
		await physics_frame
		await physics_frame
		scheduler.reset()
		scheduler._enabled = true
		scheduler._pose = Transform3D(Basis.IDENTITY, p)
		scheduler._previous_pose = scheduler._pose
		scheduler._axis[0] = Vector3.RIGHT
		scheduler._stable[0] = 4
		scheduler._distance[0] = 0.3
		scheduler._load[0] = 3000.0
		var hit: Dictionary = scheduler.select(sim, body, body.get_world_3d().direct_space_state, 0, Vector3.RIGHT, 0.2, 0.4)
		if scheduler.guards != 1 or hit.is_empty() != blocked:
			push_error("Unexpected guard decision")
			quit(1)
			return
	if sim.configure_contact_schedule("unknown", "adaptive") or sim.contact_scheduler != null:
		quit(1)
		return
	print("CONTACT_SCHEDULE_GUARD OK")
	quit()
