extends SceneTree

class DummyVehicle extends RallyEscortVehicle:
	func _ready() -> void:
		freeze = true
		set_physics_process(false)
		set_process(false)

	func set_glass_cockpit_view(_enabled: bool) -> void:
		pass


var failed := false


func _initialize() -> void:
	run.call_deferred()


func check(ok: bool, label: String) -> void:
	if not ok:
		push_error("CAMERA_SETTINGS_CONTRACT: " + label)
		failed = true


func press(button: int) -> void:
	for state in [true, false]:
		var event := InputEventJoypadButton.new()
		event.button_index = button
		event.pressed = state
		root.push_input(event, true)


func run() -> void:
	var cfg = root.get_node("CameraSettings")
	cfg.path = "user://camera-test-%d.json" % OS.get_process_id()
	check(cfg.reset_all(), "Reset all to defaults")
	check(cfg.cameras.size() == 3, "3 cameras defined")

	# 1. Validation & clamping
	cfg.set_value("chase", "distance_offset_m", -99.0)
	check(is_equal_approx(cfg.get_value("chase", "distance_offset_m"), -0.8), "Chase distance clamped to min -0.8")
	cfg.set_value("chase", "distance_offset_m", 99.0)
	check(is_equal_approx(cfg.get_value("chase", "distance_offset_m"), 1.0), "Chase distance clamped to max +1.0")
	cfg.set_value("chase", "fov_deg", NAN)
	check(is_equal_approx(cfg.get_value("chase", "fov_deg"), 68.0), "NaN falls back to default")
	cfg.set_value("bonnet", "height_offset_m", -1.0)
	check(is_equal_approx(cfg.get_value("bonnet", "height_offset_m"), -0.08), "Bonnet height clamped to anti-clip min -0.08")
	cfg.set_value("bonnet", "pitch_offset_deg", 12.0)
	check(is_equal_approx(cfg.get_value("bonnet", "pitch_offset_deg"), 3.0), "Bonnet pitch clamped to max +3.0")

	# 2. Cross-camera separation invariant
	cfg.set_value("chase", "distance_offset_m", -0.8)
	cfg.set_value("chase_close", "distance_offset_m", 0.7)
	var d_chase: float = 6.2 + cfg.get_value("chase", "distance_offset_m")
	var d_close: float = 4.0 + cfg.get_value("chase_close", "distance_offset_m")
	check(d_chase >= d_close + 0.5, "Chase remains strictly further than chase_close")

	# 3. Persistence & reload + corrupt JSON fallback
	cfg.set_value("chase_close", "height_offset_m", 0.2)
	cfg.set_value("bonnet", "forward_offset_m", 0.12)
	cfg.set_value("chase", "slope_follow_pct", 0.0)
	cfg.set_value("chase_close", "vertical_preview_pct", 130.0)
	cfg.reload_settings()
	check(cfg.get_value("chase", "slope_follow_pct") == 0.0, "Tracking disabled survives reload")
	check(cfg.get_value("chase_close", "vertical_preview_pct") == 130.0, "Preview survives reload")
	check(is_equal_approx(cfg.get_value("chase_close", "height_offset_m"), 0.2), "Persisted chase_close height")
	check(is_equal_approx(cfg.get_value("bonnet", "forward_offset_m"), 0.12), "Persisted bonnet forward offset")

	# 4. Per-camera reset isolates only the target camera
	check(cfg.reset_camera("chase_close"), "Reset chase_close only")
	check(is_equal_approx(cfg.get_value("chase_close", "height_offset_m"), 0.0), "chase_close reset to default")
	check(is_equal_approx(cfg.get_value("chase", "distance_offset_m"), -0.8), "chase untouched by chase_close reset")
	check(is_equal_approx(cfg.get_value("bonnet", "forward_offset_m"), 0.12), "bonnet untouched by chase_close reset")

	# 5. Live application on RallyChaseCameraRig
	cfg.reset_all()
	var vehicle := DummyVehicle.new()
	vehicle.rally_profile_path = ""
	vehicle.name = "Vehicle"
	root.add_child(vehicle)
	var rig := RallyChaseCameraRig.new()
	rig.vehicle_path = NodePath("../Vehicle")
	var cam := Camera3D.new()
	cam.name = "Camera3D"
	rig.add_child(cam)
	root.add_child(rig)

	cfg.set_value("chase", "distance_offset_m", 0.5)
	cfg.set_value("chase", "height_offset_m", 0.25)
	cfg.set_value("chase", "fov_deg", 74.0)
	check(is_equal_approx(rig.global_position.z, 6.7), "Live chase distance updated")
	check(is_equal_approx(rig.global_position.y, 2.7), "Live chase height updated")
	check(is_equal_approx(cam.fov, 74.0), "Live chase FOV updated")

	rig.camera_mode = RallyChaseCameraRig.Mode.CHASE_CLOSE
	rig.snap_to_target()
	cfg.set_value("chase_close", "distance_offset_m", -0.4)
	cfg.set_value("chase_close", "height_offset_m", -0.2)
	check(is_equal_approx(rig.global_position.z, 3.6), "Live chase_close distance updated")
	check(is_equal_approx(rig.global_position.y, 1.6), "Live chase_close height updated")

	rig.camera_mode = RallyChaseCameraRig.Mode.BONNET
	rig.snap_to_target()
	cfg.set_value("bonnet", "height_offset_m", 0.10)
	cfg.set_value("bonnet", "forward_offset_m", 0.14)
	cfg.set_value("bonnet", "fov_deg", 72.0)
	var expected_bonnet := rig.bonnet_offset_metres + Vector3(0.0, 0.10, -0.14)
	check(rig.global_position.is_equal_approx(expected_bonnet), "Live bonnet mount updated")
	check(is_equal_approx(cam.fov, 72.0), "Live bonnet FOV updated")

	rig.queue_free()
	vehicle.queue_free()
	await process_frame

	# 6. OptionsView UI integration & per-camera restore via gamepad Y
	var options = load("res://ui/screens/main_menu/options_view.tscn").instantiate()
	root.add_child(options)
	options.show()
	await process_frame
	options.show_camera()
	await process_frame
	var view = options.camera
	check(view.is_visible_in_tree(), "Camera tab visible in OptionsView")
	check(view.sliders.size() == 16, "Six sliders per chase camera and four bonnet sliders")
	for id in ["chase", "chase_close"]:
		check(view.sliders.has(id + ":slope_follow_pct") and view.sliders.has(id + ":vertical_preview_pct"), "Vertical controls for " + id)
	view.sliders["chase:slope_follow_pct"][0].value = 65
	check(cfg.get_value("chase", "slope_follow_pct") == 65 and cfg.get_value("chase_close", "slope_follow_pct") == 90, "Independent tracking controls")
	check(view.restore_buttons.size() == 3, "3 per-camera restore buttons populated")

	view.sliders["bonnet:height_offset_m"][0].grab_focus()
	await process_frame
	press(JOY_BUTTON_Y)
	check(view.confirming_camera == "bonnet", "First Y enters confirm state for bonnet")
	press(JOY_BUTTON_Y)
	check(is_equal_approx(cfg.get_value("bonnet", "height_offset_m"), 0.0), "Second Y resets bonnet only")
	check(is_equal_approx(cfg.get_value("chase", "distance_offset_m"), 0.5), "Chase kept after bonnet Y reset")

	# Corrupt JSON fallback check
	var f := FileAccess.open(cfg.path, FileAccess.WRITE)
	f.store_string("{not valid json")
	f.close()
	cfg.reload_settings()
	check(cfg.is_camera_default("chase") and cfg.is_camera_default("chase_close") and cfg.is_camera_default("bonnet"), "Corrupt JSON falls back cleanly to defaults")

	options.queue_free()
	DirAccess.remove_absolute(cfg.path)
	await process_frame
	if not failed:
		print("CAMERA_SETTINGS_CONTRACT PASSED")
	quit(1 if failed else 0)
