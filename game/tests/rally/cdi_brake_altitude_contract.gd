extends SceneTree

# 20 stops, 80 or 100 to 40 km/h in 4 s, repeated every 15 s. All kinetic
# energy goes to the service brakes, split by stock torque at 75% pedal.
func bench(data: Dictionary, pressure: float, top: float = 100.0) -> Vector2:
	var t := VehicleThermalModel.new()
	t.configure(data)
	t.ambient_pressure_kpa = pressure
	var b := VehicleBrakeModel.new()
	b.configure(data)
	var shares := b.preview_service(0.75, 20, b.stock_balance_position)
	shares /= shares.x + shares.y
	var mass := float(data.chassis.chassis.vehicle_mass)
	var peaks := Vector2.ZERO
	for i in 3000:
		var sec := (i % 150 + 0.5) * 0.1
		var braking := sec < 4.0
		var speed := (top - sec * (top - 40.0) / 4.0 if braking else 40.0 + (sec - 4.0) * (top - 40.0) / 11.0) / 3.6
		var watts := 0.5 * mass * speed * (top - 40.0) / 4.0 / 3.6 if braking else 0.0
		for axle in 2:
			t.advance_brake_heat(2 * axle, watts * shares[axle], speed, 0.1, 5.0)
			peaks[axle] = maxf(peaks[axle], t.tire_states[2 * axle].brake_disc_c)
	return peaks

func _init() -> void:
	var reg: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/vehicles/registry.json"))
	var menu: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/ui/menus/countries_stages.json"))
	var failures := 0
	for id in menu.cdi_cars:
		var data: Dictionary = VehicleProfileLoader.load_profile("res://data/vehicles/%s/vehicle.json" % reg.vehicles[id].Profile).domains
		var p := VehiclePowertrainModel.new()
		p.set_engine_environment(4800.0, 90.0)
		var sim := FordRallyVehicleSimulation.new()
		p.configure(data)
		sim.powertrain_model = p
		sim.thermal_model.configure(data)
		var weather := RallyWeatherController.new()
		weather.current_blend = {"altitude_m": 4800.0}
		sim.weather_controller = weather
		sim._prepare_powertrain(1.0 / 120.0, {})
		var pressure := sim.thermal_model.ambient_pressure_kpa
		var cfg: Dictionary = data.brakes.brakes.thermal
		var limit := float(cfg.fade_start_temperature_c)
		var sea := bench(data, 101.325)
		var high := bench(data, pressure)
		var normal := bench(data, pressure, 80.0)
		print("BRAKES ", id, " normal ", normal, " severe ", high, " fade ", limit)
		var ok := absf(pressure - 55.5) < 0.3
		for axle in 2:
			var duct := "front_duct" if axle == 0 else "rear_duct"
			var stock := float(cfg[duct].opening)
			ok = ok and RallySetupCatalog.brake_duct_opening_for_mode(2, stock) >= stock
			ok = ok and high[axle] > sea[axle] and normal[axle] < limit
			# The F100 front drums can fade even at maximum opening under severe duty.
			if id == "f10070" and axle == 0:
				ok = ok and stock == 1.0 and high[axle] < float(cfg.critical_temperature_c)
			else:
				ok = ok and high[axle] < limit
		if not ok:
			push_error("Brake cooling: " + str(id))
			failures += 1
	print("Brake cooling failures: ", failures)
	quit(1 if failures else 0)
