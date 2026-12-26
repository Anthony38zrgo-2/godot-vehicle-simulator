extends SceneTree

const PROFILE := "res://data/vehicles/ford-escort-rs2000/vehicle.json"
const ASSET := "res://assets/rally/ford_escort_rs2000_1971/manifest.json"

class TestVehicle extends Node:
	var simulation := FordRallyVehicleSimulation.new()

class TestSession extends Node:
	var vehicle := TestVehicle.new()
	var session_ready := true
	var awaiting_setup := false
	var stage_transition_running := false
	var competition: Node
	var garage_panel: Control
	var pause_inventory: Node
	var pacenotes: Node

class TestPanel extends RallyTireTunerPanel:
	func _play_window_sound(_opening: bool) -> void:
		pass

	func _sync_pause_audio_and_pacenotes(_paused_state: bool) -> void:
		pass

var failures := 0


func _initialize() -> void:
	call_deferred("_run")


func _check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error(message)


func _run() -> void:
	var session := TestSession.new()
	root.add_child(session)
	session.add_child(session.vehicle)
	var sim := session.vehicle.simulation
	var asset: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(ASSET))
	var loaded := sim.configure(asset, PROFILE)
	if not loaded.get("ok", false):
		push_error(str(loaded))
		quit(1)
		return
	var io := preload("res://scripts/ui/services/tire_tuner_catalog_service.gd")
	var original := io.read_json_dict(sim.powertrain_source_path)
	var path := "user://lsd_contract_%d/powertrain.json" % Time.get_ticks_usec()
	sim.powertrain_source_path = path
	_check(io.write_json_dict(path, original), "Fixture")
	var panel := TestPanel.new()
	panel.session = session
	root.add_child(panel)
	panel.open_panel()
	panel._set_active_tab("lsd")
	var view := panel._lsd
	var model := sim.powertrain_model
	_check(view.editors.size() == 13 and view.axle == "rear", "RWD fields")
	if "--capture-lsd" in OS.get_cmdline_user_args():
		await process_frame
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png(OS.get_environment("TEMP").path_join("f8lsd.png"))
	view.editors.preload_nm.value = 27
	view.editors.pressure_tau_s.value = 0.033
	_check(not panel._apply_button.disabled, "Pending changes")
	model.transmission_damage = 0.25
	panel._on_apply_pressed()
	_check(model.rear_differential_preload_nm == 27 and model.differential_pressure_tau_s == 0.033, "Live reload")
	_check(model.transmission_damage == 0.25, "Preserved damage")
	_check(sim.setup_values[RallySetupCatalog.PRELOAD_PATH] == 27, "Garage updated")
	_check(view.store.history.size() == 2, "Baseline and backup")
	_check(io.read_json_dict(path).powertrain.differential.preload_nm == 27, "Persistence")
	model.use_rust_backend = true
	if model._ensure_rust_solver() != null:
		model._sync_rust_config()
		_check(model._rust_axle32[17] == 27 and is_equal_approx(model._rust_axle32[26], 0.033), "Rust parameters")
	else:
		_check(false, "Native solver unavailable")
	view.editors.ramp_gain.value = 0.7
	var external := io.read_json_dict(path)
	external.powertrain.contract_marker = 123.0
	io.write_json_dict(path, external)
	panel._on_apply_pressed()
	_check(io.read_json_dict(path) == external, "External conflict")
	panel._on_discard_pressed()
	_check(view.store.load_snapshot(0), "Load backup")
	panel._on_apply_pressed()
	original.powertrain.contract_marker = 123.0
	_check(io.read_json_dict(path) == original, "Restore only differential")
	view.mode.item_selected.emit(0)
	_check(not view.editors.preload_nm.editable, "Open locks editors")
	panel._on_apply_pressed()
	_check(model.differential_type == "open", "Open applied")
	view.mode.item_selected.emit(1)
	panel._on_apply_pressed()
	_check(model.differential_type == "clutch_lsd", "Enable LSD")
	RallyDifferentialCatalog.set_mode_override("historic")
	view.reload(sim)
	_check(not view.editors.clutches.editable and view.mode.item_count >= 3, "Historic preset selector")
	view.mode.item_selected.emit(2)
	panel._on_apply_pressed()
	_check(model.differential_preset_id == "escort_tierra" and model.differential_preload_nm == 75, "Historic preset applied")
	RallyDifferentialCatalog.set_mode_override("modern")
	for split in [1.0, 0.5]:
		var doc := original.duplicate(true)
		doc.powertrain.front_torque_split = split
		if split == 0.5:
			for side in ["front", "rear"]:
				doc.powertrain["differential_" + side] = doc.powertrain.differential.duplicate()
		io.write_json_dict(path, doc)
		model.front_torque_split = split
		view.reload(sim)
		_check(view.store.routes.has("front"), "Front route")
		view.axle = "front"
		view.render()
		view.editors.preload_nm.value = 37
		panel._on_apply_pressed()
		_check(model.front_differential_preload_nm == 37, "FWD/AWD reload")
		if split == 0.5:
			_check(model.rear_differential_preload_nm == 15, "Independent rear axle")
	panel.close_panel()
	panel.free()
	session.free()
	if not failures:
		print("DIFFERENTIAL TUNER CONTRACT PASSED")
	quit(int(failures > 0))
