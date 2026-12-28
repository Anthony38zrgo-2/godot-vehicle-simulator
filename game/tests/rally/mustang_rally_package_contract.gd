extends SceneTree

const PROFILE := "res://data/vehicles/ford-mustang-1967-289-2v/vehicle.json"
const DT := 1.0 / 120.0
var failures := 0


func check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error(message)


func _initialize() -> void:
	var loaded := VehicleProfileLoader.load_profile(PROFILE)
	var m := VehiclePowertrainModel.new()
	if not loaded.ok or not m.configure(loaded.domains).ok:
		push_error("Mustang profile failed to load")
		quit(1)
		return
	check(m.maximum_forward_gear == 5 and is_equal_approx(m.final_drive_ratio, 3.54), "Five-speed transmission")
	check(m.rear_differential_type == "clutch_lsd" and m.rear_differential_preload_nm == 45.0, "Rear LSD")
	check(m.idle_rpm == 850.0 and m.maximum_rpm == 6000.0, "Idle and limiter")
	m.set_engine_environment(0.0, 90.0)
	var peak_cv := 0.0
	var peak_nm := 0.0
	var power_rpm := 0
	var torque_rpm := 0
	for rpm in range(850, 6001, 10):
		var nm := m.engine_torque_at_rpm(rpm, 1.0)
		var cv := nm * rpm * TAU / (60.0 * 735.49875)
		if cv > peak_cv:
			peak_cv = cv
			power_rpm = rpm
		if nm > peak_nm:
			peak_nm = nm
			torque_rpm = rpm
	check(absf(peak_cv - 250.0) < 0.1 and power_rpm == 5400, "250 CV at 5400 rpm")
	check(absf(peak_nm - 400.0) < 0.1 and torque_rpm == 3400, "400 Nm at 3400 rpm")
	var spins: Array[float] = [0.0, 0.0, 0.0, 0.0]
	var inertia: Array[float] = [36.0, 36.0, 36.0, 36.0]
	var zeros: Array[float] = [0.0, 0.0, 0.0, 0.0]
	m.current_gear = 1
	m.engine_rpm = m.idle_rpm
	for target in [1, 2, 3, 4, 5, 4]:
		if target != 1:
			m.set_gear(target)
		var ready := false
		for i in 1200:
			var carrier := (spins[2] + spins[3]) * 0.5
			m.advance(DT, 0.85, 1.0, 1.0, carrier, true)
			m.solve_rotation(DT, spins, inertia, zeros, zeros)
			if m.current_gear == target and m.shift_phase == "idle" and m.clutch_engagement > 0.99 and (target == 5 or m.engine_rpm >= 5100.0):
				ready = true
				break
		print("Mustang gear ", m.current_gear, " rpm ", roundi(m.engine_rpm))
		check(ready and not m.missgear_active, "Shift to %d" % target)
	print("MUSTANG_RALLY_PACKAGE failures=", failures)
	quit(1 if failures else 0)
