extends SceneTree

const DUAL := ["fiat_131_abarth", "ford_mustang_1967_289_2v", "lancia_fulvia", "rt-alpine-a110", "rt-lancia-stratos", "rt-porsche-356b-2000gs"]

func _initialize() -> void:
	call_deferred("verify")


func verify() -> void:
	var count := 0
	var outlets := 0
	for directory in ["res://scenes/rally/", "res://scenes/rally/rt/"]:
		for file in DirAccess.get_files_at(directory):
			if not file.ends_with(".tscn") or not "rally_vehicle_vfx.gd" in FileAccess.get_file_as_string(directory + file):
				continue
			var car = load(directory + file).instantiate()
			root.add_child(car)
			car.freeze = false
			var vfx = car.get_node("VehicleVFX")
			var expected := 2 if file.get_basename() in DUAL else 1
			assert(vfx.exhaust_tips.size() == expected, file)
			if expected == 2:
				assert(vfx.exhaust_tips[0].distance_to(vfx.exhaust_tips[1]) > 0.05, file)
			vfx.clear_wheel_bursts()
			car.backfire_triggered.emit()
			assert(vfx.wheel_particles.active_slots.size() == expected, file)
			car.position = Vector3(12, 1, -30)
			car.rotation.y = 1.2
			var found := false
			for child in vfx.get_children():
				if child is MultiMeshInstance3D and child.multimesh == vfx.wheel_particles.batches[vfx.BACKFIRE]:
					assert(child.global_transform.is_equal_approx(car.global_transform), file)
					found = true
			assert(found, file)
			outlets += expected
			count += 1
			car.free()
	assert(count == 19 and outlets == 25)
	print("BACKFIRE_OUTLETS_OK cars=", count, " outlets=", outlets)
	quit()
