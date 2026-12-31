extends SceneTree

var car := RallyEscortVehicle.new()
var controls := RallyVehicleInputController.new()
var pm := car.simulation.powertrain_model
var failures := 0


func _initialize() -> void:
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		push_error(label)


func _request(action: String = "") -> void:
	if action:
		Input.action_press(action)
	var gear := controls.resolve_manual_gear_request()
	if gear != car.current_gear:
		car.shift(gear - car.current_gear)
	if action:
		Input.action_release(action)


func _run() -> void:
	controls.vehicle = car
	var down := controls.action_shift_down
	var up := controls.action_shift_up
	for action in [down, up]:
		if not InputMap.has_action(action):
			InputMap.add_action(action)
	var profile := VehicleProfileLoader.load_profile("res://data/vehicles/ford-escort-rs2000/vehicle.json")
	_check(pm.configure(profile.domains).ok, "Escort configuration")
	for phase in ["opening", "synchronizing", "closing"]:
		pm.current_gear = 1
		pm.reset_shift()
		_request(down)
		_check(pm.pending_gear == 0, "First press selects neutral")
		await process_frame
		_finish_shift(phase)
		_request(down)
		await process_frame
		_finish_shift("idle")
		_request()
		_finish_shift("idle")
		_check(pm.current_gear == -1, "Lost reverse during " + phase)

	pm.current_gear = 0
	pm.reset_shift()
	car.linear_velocity = Vector3(0.0, 1.0, 0.1)
	_request(down)
	_check(pm.pending_gear == -1, "Vertical settling blocked reverse")
	await process_frame
	for velocity in [Vector3.FORWARD, Vector3.RIGHT, Vector3.BACK]:
		pm.reset_shift()
		car.linear_velocity = velocity
		_request(down)
		_check(pm.pending_gear == 0, "Moving car accepted reverse")
		await process_frame
	for cancel in ["roll-away", "upshift", "automatic", "disabled", "single press"]:
		car.linear_velocity = Vector3.ZERO
		pm.current_gear = 1
		pm.reset_shift()
		car.shift(-1)
		_finish_shift("closing")
		if cancel != "single press":
			_request(down)
		await process_frame
		match cancel:
			"roll-away":
				car.linear_velocity = Vector3.FORWARD
			"automatic":
				car.automatic_transmission = true
			"disabled":
				controls.controls_enabled = false
				controls.controls_enabled = true
		_request(up if cancel == "upshift" else "")
		await process_frame
		_finish_shift("idle")
		car.automatic_transmission = false
		car.linear_velocity = Vector3.ZERO
		_request()
		_check(pm.pending_gear == 0, "Unexpected reverse after " + cancel)
	controls.free()
	car.free()
	print("Manual reverse failures = ", failures)
	quit(failures)


func _finish_shift(phase: String) -> void:
	var spins: Array[float] = [0.0, 0.0, 0.0, 0.0]
	var inertia: Array[float] = [1.0, 1.0, 1.0, 1.0]
	var zero: Array[float] = [0.0, 0.0, 0.0, 0.0]
	for i in 1000:
		if pm.shift_phase == phase:
			return
		pm.advance(0.002, 0.0, 1.0, 1.0, 0.0, true)
		pm.solve_rotation(0.002, spins, inertia, zero, zero)
	_check(false, "Shift never reached " + phase)
