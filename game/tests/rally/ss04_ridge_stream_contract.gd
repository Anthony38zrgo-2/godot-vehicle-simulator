extends SceneTree

const Stream = preload("res://scripts/rally/rally_visual_sector_stream.gd")
const INDEX := "res://assets/rally/cdi_stage4/sectores/index.json"

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var camera := Camera3D.new()
	camera.far = 18000.0
	root.add_child(camera)
	var car := RigidBody3D.new()
	car.freeze = true
	root.add_child(car)
	var stream := Stream.new()
	root.add_child(stream)
	if not await stream.configure(INDEX, car, Vector3.ZERO, 192.0):
		quit(1)
		return
	stream.set_process(false)
	var ok := stream._ticlio_stream
	var box := AABB(Vector3(-10, 40, -600), Vector3(20, 30, 20))
	ok = ok and stream._ridge_in_view(box, camera.get_frustum())
	box.position.z = 600
	ok = ok and not stream._ridge_in_view(box, camera.get_frustum())
	var peak := 0
	for angle in [45, 90, 135, 180, 270, 0]:
		camera.rotation_degrees.y = -angle
		for frame in 30:
			stream._process(0.05)
			await process_frame
			ok = ok and stream._ridge_only.size() <= Stream.RIDGE_LIMIT
			ok = ok and stream._pending.size() <= Stream.MAX_REQUESTS
		for path in stream._ridge_only:
			if stream._active.has(path):
				peak = maxi(peak, stream._ridge_only.size())
		print(angle, " ", stream._ridge_only.keys())
	stream._refresh_ridges(Vector3.ZERO, null)
	stream._tick(Vector2.ZERO, Vector2.ZERO)
	ok = ok and stream._ridge_only.is_empty() and peak > 0
	print("SS04_RIDGE_STREAM ", "PASS" if ok else "FAIL", " peak=", peak)
	stream.queue_free()
	await process_frame
	quit(0 if ok else 1)
