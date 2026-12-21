extends SceneTree

# Five-minute steady-speed thermal bench. RPM and road speed are prescribed independently.
var failures := 0

func check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		push_error(label)

func _init() -> void:
	var registry: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/vehicles/registry.json"))
	var menu: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/ui/menus/countries_stages.json"))
	for id in menu.cdi_cars:
		var data: Dictionary = VehicleProfileLoader.load_profile("res://data/vehicles/%s/vehicle.json" % registry.vehicles[id].Profile).domains
		var p := VehiclePowertrainModel.new()
		check(p.configure(data).ok, id)
		p.set_engine_environment(4800.0, 90.0)
		var t := VehicleThermalModel.new()
		check(t.configure(data).ok, id)
		t.ambient_temperature_c = 5.0
		var rho := t.cooling_air_density(p.atmospheric_pressure_kpa)
		check(absf(rho - 0.695) < 0.01, id + " density")
		var air := bool(t.engine_config.get("air_cooled", false))
		check(not t.cooling_system.is_empty(), id + " cooling calibration")
		t.fuel_remaining_litres = 0.0
		t.advance_engine(0.01, 1500.0, -10.0, 0.0, rho, 0.0, p.maximum_rpm)
		var low_flow := t.pump_flow
		var low_friction := t.friction_w
		t.advance_engine(0.01, 4500.0, -20.0, 0.0, rho, 0.0, p.maximum_rpm)
		check(t.combustion_w == 0.0 and t.friction_w > low_friction and low_friction > 0.0, id + " overrun")
		check(air or t.pump_flow > low_flow, id + " water pump")
		t.oil_temperature_c = 115.0
		t.advance_engine(0.05, 3000.0, -15.0, 0.0, rho, 0.0, p.maximum_rpm)
		check((t.oil_valve > 0.0) == (t.cooling_system.oil_cooler_w_k > 0.0), id + " oil valve")
		t.configure(data)
		t.ambient_temperature_c = 5.0
		t.reset_for_stage(data)
		if air:
			t.set_radiator_mode(4)
			check(t.radiator_mode == 0, id + " air cooling")
		else:
			var previous := 0.0
			for mode in range(-1, 5):
				t.set_radiator_mode(mode)
				var opening := float(t.engine_config.water_cooling_duct.opening)
				t.reset_for_stage(data)
				check(opening > previous and is_equal_approx(opening, t.engine_config.water_cooling_duct.opening), id + " garage")
				previous = opening
			t.set_radiator_mode(0)
		var rpm := p.maximum_rpm * 0.68
		for i in 18000:
			p.oil_c = t.oil_temperature_c
			var throttle := 1.0 if i % 600 < 240 else 0.0
			var torque := p.engine_torque_at_rpm(rpm, throttle, t.engine_torque_factor())
			t.advance_engine(1.0 / 60.0, rpm, torque, 80.0 / 3.6, rho, 0.0, p.maximum_rpm)
		var channel: Dictionary = t.get_engine_thermal_state_snapshot()["block" if air else "water"]
		print("CDI cooling %s %.1f C oil %.1f C" % [id, channel.temperature_c, t.oil_temperature_c])
		check(channel.temperature_c >= channel.optimal_min_c and channel.temperature_c <= channel.optimal_max_c, id + " temperature")
		check(t.oil_temperature_c >= 80.0 and t.oil_temperature_c <= 110.0, id + " oil")
		check(not air or (t.air_flap > 0.0 and t.air_flap < 1.0), id + " airflow regulation")
		if id == "escort":
			for i in 10800:
				p.oil_c = t.oil_temperature_c
				t.advance_engine(1.0 / 60.0, rpm, p.engine_torque_at_rpm(rpm, 1.0, t.engine_torque_factor()), 80.0 / 3.6, rho, 0.0, p.maximum_rpm)
			check(t.thermostat_opening > 0.99 and t.water_temperature_c > 105.0, "Escort sustained load")
	print("CDI cooling failures: ", failures)
	quit(1 if failures else 0)
