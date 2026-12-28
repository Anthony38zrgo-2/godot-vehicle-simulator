extends SceneTree

const DT := 1.0 / 120.0
const PROFILE := "res://data/vehicles/rt/rt-saab-96-v4/vehicle.json"
var failures := 0
var domains: Dictionary
var spins: Array[float] = [0.0, 0.0, 0.0, 0.0]
# Equivalent wheel inertia on a straight-line bench, with no tire slip.
var inertia: Array[float] = [24.0, 24.0, 24.0, 24.0]
var zeros: Array[float] = [0.0, 0.0, 0.0, 0.0]


func check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error(message)


func _initialize() -> void:
	domains = VehicleProfileLoader.load_profile(PROFILE).domains
	for native in [false, true]:
		_test_launch_and_shifts(native)
		_test_coast_shift_and_stop(native)
		for speed in [40, 60, 80, 100, 120]:
			_test_coast(native, speed)
	print("SAAB_FREEWHEEL_CLUTCH failures=", failures)
	quit(1 if failures else 0)


func _model(native: bool) -> VehiclePowertrainModel:
	var m := VehiclePowertrainModel.new()
	check(m.configure(domains).ok, "Saab configuration")
	m.use_rust_backend = native
	if native:
		check(m._ensure_rust_solver() != null, "Rust solver available")
	m.set_engine_environment(0.0, 90.0)
	return m


func _tick(m: VehiclePowertrainModel, throttle: float, clutch := 1.0) -> float:
	m.advance(DT, throttle, clutch, 1.0, (spins[0] + spins[1]) * 0.5, true)
	return m.solve_rotation(DT, spins, inertia, zeros, zeros).shaft_torque_nm


func _test_launch_and_shifts(native: bool) -> void:
	var m := _model(native)
	spins.fill(0.0)
	m.engine_rpm = m.idle_rpm
	m.current_gear = 1
	for i in 120:
		_tick(m, 0.0)
	check(m.clutch_engagement < 0.01 and absf(spins[0]) < 0.1, "No creep at rest")
	var partial := false
	for i in 360:
		_tick(m, 0.65)
		if m.clutch_engagement > 0.25 and m.clutch_engagement < 0.75:
			partial = true
		if m.engine_rpm > 4800.0 and m.clutch_engagement > 0.99:
			break
	print("Launch native=", native, " rpm=", roundi(m.engine_rpm), " km/h=", spins[0] * m.front_wheel_radius_m * 3.6)
	check(partial and spins[0] > 10.0 and m.clutch_engagement > 0.99, "Progressive launch")
	for target in [2, 3, 4, 3, 2]:
		m.set_gear(target)
		var opened := false
		var closing := false
		for i in 240:
			_tick(m, 0.35)
			if m.shift_phase == "synchronizing" and m.clutch_engagement < 0.01:
				opened = true
			if m.shift_phase == "closing" and m.clutch_engagement > 0.0:
				closing = true
			if m.shift_phase == "idle" and m.clutch_engagement > 0.99:
				break
		check(opened and closing and m.current_gear == target and m.shift_phase == "idle" and m.clutch_engagement > 0.99, "Shift into %d" % target)


func _test_coast(native: bool, speed: int) -> void:
	var m := _model(native)
	m.current_gear = 3 if speed < 80 else 4
	var w := speed / 3.6 / m.front_wheel_radius_m
	m.input_shaft_omega_rad_s = w * m.gear_ratio() * m.final_drive_ratio
	m.output_shaft_omega_rad_s = w
	var target := m.input_shaft_omega_rad_s * 60.0 / TAU
	m.engine_rpm = target
	m.clutch_engagement = 1.0
	for i in 480:
		spins.fill(w)
		_tick(m, 0.0)
	check(m.freewheel_active and m.engine_rpm < 1150.0 and m.clutch_engagement > 0.99, "Coast at %d" % speed)
	var peak := 0.0
	var driven := false
	for i in 120:
		spins.fill(w)
		if _tick(m, 1.0) > 10.0:
			driven = true
		peak = maxf(peak, m.engine_rpm - target)
	print("Coast native=", native, " km/h=", speed, " peak excess=", roundi(peak))
	check(driven and peak < 250.0 and absf(m.engine_rpm - target) < 50.0, "Re-engagement at %d" % speed)
	for i in 480:
		spins.fill(w)
		_tick(m, 0.0)
	for i in 12:
		spins.fill(w)
		_tick(m, 0.0, 0.0)
	check(m.clutch_engagement < 0.01, "Manual pedal overrides freewheel")


func _test_coast_shift_and_stop(native: bool) -> void:
	var m := _model(native)
	m.current_gear = 3
	m.engine_rpm = m.idle_rpm
	m.input_shaft_omega_rad_s = m.engine_rpm * TAU / 60.0
	m.clutch_engagement = 1.0
	var w := 70.0 / 3.6 / m.front_wheel_radius_m
	m.output_shaft_omega_rad_s = w
	spins.fill(w)
	_tick(m, 0.0)
	check(m.freewheel_active, "Rolling before shift")
	m.set_gear(4)
	var opened := false
	for i in 180:
		spins.fill(w)
		_tick(m, 0.0)
		if m.current_gear == 0 and m.clutch_engagement < 0.01:
			opened = true
	check(opened and m.current_gear == 4 and m.shift_phase == "idle" and m.freewheel_active and m.clutch_engagement > 0.99, "Coasting shift")
	for i in 600:
		spins.fill(w * (1.0 - (i + 1) / 600.0))
		_tick(m, 0.0)
	check(not m.freewheel_active and m.clutch_engagement < 0.01 and m.engine_rpm > 800.0, "Anti-stall at stop")
	m.toggle_freewheel_lock(true)
	check(m.freewheel_locked, "Manual freewheel lock")
	for i in 60:
		spins.fill(w)
		_tick(m, 0.0)
	check(not m.freewheel_active and m.clutch_engagement < 0.01, "Locked freewheel uses ordinary idle protection")
