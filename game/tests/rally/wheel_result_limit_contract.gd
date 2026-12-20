extends SceneTree
## Saturate a real cylinder sweep with independent static bodies in both orders.
const Sim := preload("res://scripts/physics/vehicle_simulation.gd")

func _initialize() -> void:
	call_deferred("run")

func snapshot(cast: ShapeCast3D) -> Array:
	var hits := []
	for i in cast.get_collision_count():
		hits.append([cast.get_collider_rid(i), cast.get_collision_point(i), cast.get_collision_normal(i)])
	return hits

func run() -> void:
	var cast := ShapeCast3D.new()
	var cylinder := CylinderShape3D.new()
	cylinder.radius = 0.3
	cylinder.height = 0.18
	cylinder.margin = 0.005
	cast.shape = cylinder
	cast.margin = 0.002
	cast.enabled = false
	cast.rotation.z = PI / 2
	cast.target_position = Vector3.LEFT * 0.5
	cast.position.y = 0.6
	root.add_child(cast)
	var stats: Array[int] = []
	stats.resize(19)
	for count in [7, 8, 9, 18]:
		for reverse in [false, true]:
			var group := Node3D.new()
			root.add_child(group)
			for k in count:
				var body := StaticBody3D.new()
				var index: int = count - 1 - k if reverse else k
				body.set_meta("collision_role", "terrain" if index == 0 else "road_sign")
				var shape := CollisionShape3D.new()
				var box := BoxShape3D.new()
				box.size = Vector3(2, 0.2, 2)
				shape.shape = box
				body.add_child(shape)
				group.add_child(body)
				body.position.y = -0.1
			await physics_frame
			await physics_frame
			cast.max_results = 32
			cast.force_shapecast_update()
			var available := cast.get_collision_count()
			cast.max_results = 16
			cast.force_shapecast_update()
			var reference := snapshot(cast)
			var support := Sim.select_shapecast_support(cast, Vector3.UP)
			cast.max_results = 8
			stats.fill(0)
			Sim.update_wheel_cast(cast, false, stats)
			var limited := snapshot(cast)
			var missed := not support.is_empty() and Sim.select_shapecast_support(cast, Vector3.UP).is_empty()
			stats.fill(0)
			var sweeps := Sim.update_wheel_cast(cast, true, stats)
			var same := snapshot(cast) == reference and Sim.select_shapecast_support(cast, Vector3.UP) == support
			print("RESULT_LIMIT ", [count, reverse, available, reference.size(), limited.size(), missed, sweeps, same])
			if available != count or reference.size() != mini(count, 16) or limited.size() != mini(count, 8) \
					or sweeps != (2 if count >= 8 else 1) or not same or cast.max_results != 8 or stats[17] != sweeps - 1:
				push_error("Unexpected result cap or failed recovery")
				quit(1)
				return
			# Test the entire support resolution, including barrier exclusion and isolation.
			cast.max_results = 16
			var baseline := Sim.shapecast_coherent_result(cast, Vector3.UP, 0.3, 0.5, 0.2, [])
			cast.max_results = 8
			var raw := Sim.shapecast_coherent_result(cast, Vector3.UP, 0.3, 0.5, 0.2, [])
			stats.fill(0)
			var guarded := Sim.shapecast_coherent_result(cast, Vector3.UP, 0.3, 0.5, 0.2, [], true, stats)
			print("FINAL_SUPPORT ", [count, reverse, baseline.has("position"), raw.has("position"),
				guarded.has("position"), baseline.get("barrier_hits", []).size(), raw.get("barrier_hits", []).size()])
			if guarded.sweeps != baseline.sweeps + stats[17]:
				push_error("Incorrect count of saturation retries")
				quit(1)
				return
			guarded.erase("sweeps")
			baseline.erase("sweeps")
			if guarded != baseline:
				push_error("Guarded support diverged from 16")
				quit(1)
				return
			group.free()
	print("RESULT_LIMIT_OK")
	quit()
