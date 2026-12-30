extends SceneTree

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var sim := FordRallyVehicleSimulation.new()
	var catalog: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/tires/rally_compounds.json"))
	sim.tire_model.surfaces = catalog.default_tire_profile.tires.surfaces
	var failed := false
	for stage in range(1, 5):
		var builder := RallyTrackCollisionBuilder.new()
		builder.collision_scene_path = "res://assets/rally/cdi_stage%d/cdi_stage%d_collision.glb" % [stage, stage]
		builder.terrain_surface_group = "Gravel" if stage <= 2 else "Road"
		root.add_child(builder)
		if not builder.build_collision():
			quit(1)
			return
		var expected := {"Road": builder.terrain_surface_group, "Terrain_Dirt": "Dirt", "Terrain_Dirt_Raura_Exterior": "Grass"}
		for key in expected:
			var body := builder.get_node_or_null("TrackCollision_Collision_" + key)
			if body == null or sim._surface_for_collider(body) != expected[key] or body.get_meta("base_surface_id") != expected[key]:
				push_error("SS0%d wrong contact for %s" % [stage, key])
				failed = true
			elif expected[key] == "Grass" and (body.is_in_group("Dirt") or not body.is_in_group("RauraGrassGround")):
				push_error("SS0%d exterior groups incorrect" % stage)
				failed = true
		print("SS0", stage, " checked ", expected)
		builder.free()
	print("CDI_SURFACES passed=", not failed)
	quit(1 if failed else 0)
