extends SceneTree

var domains: Dictionary
var failures := 0

func check(ok: bool, description: String) -> void:
	if not ok:
		push_error(description)
		failures += 1

func sample(index: int, load_n: float, ground: float, pressure: float, water := 0.0, snow := 0.0, scale := -1.0) -> Vector2:
	var tm := VehicleThermalModel.new()
	tm.configure(domains)
	tm.set_compound("gravel_normal")
	tm.ambient_pressure_kpa = pressure
	var state: Dictionary = tm.tire_states[index]
	state.tread_zones_c = [40.0, 40.0, 40.0]
	state.carcass_c = 35.0
	state.gas_c = 35.0
	for step in 600:
		tm.advance_tire(index, 0, 0, 20, 1.0 / 60, 0, 0, 0, "Gravel", load_n, 0, 74, 0, 0.27, water, snow, ground, 5, false, 0, 0, scale)
	return Vector2(state.tread_c, state.carcass_c)

func _init() -> void:
	domains = VehicleProfileLoader.load_profile("res://data/vehicles/ford-escort-rs2000/vehicle.json").domains
	for i in [0, 2]:
		var free := sample(i, 0, 10, 101.325)
		var light := sample(i, 1300, 10, 101.325)
		var normal := sample(i, 2500, 10, 101.325)
		var high := sample(i, 2500, 10, 55.5)
		var partial := sample(i, 0, 10, 101.325, 0, 0, 0.5)
		check(free.is_equal_approx(sample(i, 0, -10, 101.325, 3, 2)), "Airborne ground independence")
		check(free.x < 40 and free.x > light.x and light.x > normal.x, "Load response")
		check(partial.x > normal.x and partial.x < free.x, "Partial contact")
		check(high.x > normal.x and high.y > normal.y, "Altitude response")
		print("Wheel ", i, " airborne/light/normal/high ", free, light, normal, high)
	check(VehicleThermalModel.ground_contact_scale(2500, 0.8) < VehicleThermalModel.ground_contact_scale(2500, 1.2), "Footprint")
	print("Tire contact cooling failures: ", failures)
	quit(1 if failures else 0)
