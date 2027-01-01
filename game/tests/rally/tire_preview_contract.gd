extends SceneTree

const View := preload("res://scripts/rally/rally_tire_3d_view.gd")


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	var car := Node3D.new()
	root.add_child(car)
	var pivot := Node3D.new()
	root.add_child(pivot)
	for i in 4:
		var wheel := Node3D.new()
		wheel.name = View.WHEELS[i]
		car.add_child(wheel)
		var marker := MeshInstance3D.new()
		marker.mesh = BoxMesh.new()
		marker.position = Vector3.RIGHT if i in [1, 3] else Vector3.LEFT
		wheel.add_child(marker)

	# Reuse the pivot like a slot after a swap. Spares use the front left mesh.
	for i in [0, 1, 2, 3, 4, -1, 3]:
		if i == 4:  # Also test a missing right wheel on the final refresh.
			car.get_node("WheelRearRight").free()
		View.populate_wheel_pivot(pivot, car, i, {})
		if pivot.get_child_count() != 1 or not pivot.get_child(0).position.is_equal_approx(Vector3.UP):
			push_error("Exterior face hidden for wheel %d" % i)
			quit(1)
			return
	print("PASS: tire_preview_contract")
	quit()
