extends SceneTree

var failures := 0

func check(ok: bool, context: String) -> void:
	if not ok:
		failures += 1
		push_error(context)


func _initialize() -> void:
	var registry: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/vehicles/registry.json"))
	var car := RallyEscortVehicle.new()
	var ctl := RallyVehicleInputController.new()
	ctl.vehicle = car
	var sim := car.simulation
	var pm := sim.powertrain_model
	sim.wheel_radii.assign([0.31, 0.31, 0.31, 0.31])
	for key in registry.vehicles:
		var profile := VehicleProfileLoader.load_profile("res://data/vehicles/%s/vehicle.json" % registry.vehicles[key].Profile)
		check(profile.ok and pm.configure(profile.domains).ok, key)
		for hz in [120, 240]:
			var dt: float = 1.0 / hz
			for gear in range(1, pm.maximum_forward_gear + 1):
				car.set_automatic_transmission(true)
				pm.current_gear = gear
				pm.reset_shift()
				# Full throttle must hold 93%, and a partial lift must not
				# trigger the former abrupt shift at the 65% pedal boundary.
				sim.wheel_loads.fill(2000.0)
				for gas in [1.0, 0.64, 0.66]:
					pm.engine_rpm = pm.maximum_rpm * (0.93 if gas == 1.0 else 0.88)
					var rolling_speed := pm.engine_rpm / sim.road_rpm(1.0, gear)
					for tick in int(hz * 0.2):
						sim._update_automatic_shift(dt, gas, 0.0, rolling_speed, false)
					check(pm.shift_phase == "idle", key + " early upshift")
				pm.engine_rpm = pm.maximum_rpm * 0.97
				var speed := pm.engine_rpm / sim.road_rpm(1.0, gear)
				sim.wheel_loads.fill(0.0)
				for tick in hz:
					sim._update_automatic_shift(dt, 1.0, 0.0, speed, false)
				check(pm.shift_phase == "idle", key + " jump")
				sim.wheel_loads.fill(2000.0)
				for tick in int(hz * 0.1) - 1:
					sim._update_automatic_shift(dt, 1.0, 0.0, speed, false)
				check(pm.shift_phase == "idle", key + " spike")
				sim._update_automatic_shift(dt, 1.0, 0.0, speed, false)
				check(pm.pending_gear == mini(gear + 1, pm.maximum_forward_gear), key + " up")
				pm.reset_shift()
				if gear == 2 and pm.maximum_forward_gear >= 3:
					pm.engine_rpm = pm.maximum_rpm * 0.98
					var third_speed := pm.maximum_rpm / sim.road_rpm(1.0, 3)
					for tick in int(hz * 0.1):
						sim._update_automatic_shift(dt, 1.0, 0.0, third_speed * 0.30, false)
					check(pm.shift_phase == "idle", key + " insufficient road speed")
					for tick in int(hz * 0.1):
						sim._update_automatic_shift(dt, 1.0, 0.0, third_speed * 0.40, false)
					check(pm.shift_phase == "idle", key + " premature gravel upshift")
					for tick in int(hz * 0.3) - 1:
						sim._update_automatic_shift(dt, 1.0, 0.0, third_speed * 0.50, false)
					check(pm.shift_phase == "idle", key + " brief wheelspin")
					sim._update_automatic_shift(dt, 1.0, 0.0, third_speed * 0.50, false)
					check(pm.pending_gear == 3, key + " sustained wheelspin")
					pm.reset_shift()
				pm.engine_rpm = pm.idle_rpm
				for tick in int(hz * 0.1):
					sim._update_automatic_shift(dt, 0.0, 1.0, 0.1, false)
				check(pm.pending_gear == maxi(gear - 1, 1), key + " down")
	pm.current_gear = 1
	pm.reset_shift()
	car.linear_velocity = Vector3.FORWARD
	ctl.request_automatic_direction(0.0, true, false)
	check(pm.pending_gear == 1, "No reverse in motion")
	car.linear_velocity = Vector3.ZERO
	ctl.request_automatic_direction(0.0, false, false)
	check(pm.pending_gear == 1, "No delayed reversal")
	ctl.request_automatic_direction(0.0, true, false)
	check(pm.pending_gear == -1, "Select reverse")
	pm.current_gear = -1
	pm.reset_shift()
	pm.engine_rpm = pm.maximum_rpm
	for tick in 120:
		sim._update_automatic_shift(1.0 / 120, 1.0, 0.0, 10.0, false)
	check(pm.pending_gear == -1, "Stay in reverse")
	ctl.request_automatic_direction(0.0, false, true)
	check(pm.pending_gear == 1, "Return to first")
	car.toggle_driving_assistance("automatic_transmission")
	check(not pm.automatic_transmission and pm.pending_gear == 1, "Toggle preserves shift")
	ctl.free()
	car.free()
	print("AUTO roster=", registry.vehicles.size(), " failures=", failures)
	quit(1 if failures else 0)
