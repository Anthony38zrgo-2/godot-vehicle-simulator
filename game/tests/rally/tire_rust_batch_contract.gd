extends SceneTree

const INPUT_STRIDE := 24
const OUTPUT_STRIDE := 43
const PROFILE := "res://data/vehicles/lancia-fulvia/vehicle.json"

var inputs := PackedFloat64Array()
var frames := PackedVector3Array()
var flags := PackedInt32Array([1, 2, 11, 66])
var rows: Array[PackedFloat64Array] = []


func _initialize() -> void:
	var profile := VehicleProfileLoader.load_profile(PROFILE)
	if not profile.get("ok", false):
		fail("Fulvia profile unavailable")
		return
	var scalar := make_tire(profile.domains)
	var batch := make_tire(profile.domains)
	if not scalar.begin_rust_batch() or not batch.begin_rust_batch():
		fail("Rebuild rally_native with evaluate_all")
		return
	scalar.finish_rust_batch()
	batch.finish_rust_batch()
	inputs.resize(4 * INPUT_STRIDE)
	for i in 4:
		var row := PackedFloat64Array([
			2200.0 + i * 170.0, 11.0 + i, -0.4 + i * 0.25, 43.0 + i,
			0.28, 0.02, 1.0, 180.0, 1.0 / 120.0, 60.0,
			0.0, 0.0, 30.0, 0.0, -1.0, -1.0, 0.0, 0.0,
			1.0 + i * 0.1, 1.0, 1.0, 1.0, 0.0, 0.017,
		])
		rows.append(row)
		frames.append(Vector3.FORWARD.rotated(Vector3.UP, 0.05 * i))
		frames.append(Vector3.RIGHT.rotated(Vector3.UP, 0.05 * i))
	for tick in 120:
		var active_mask := 15 if tick % 3 != 0 else 5
		var air_mask := 0 if tick < 20 or tick >= 70 else 10
		fill_inputs(air_mask)
		var frame_mask := active_mask & ~air_mask
		if tick == 40:
			var rejected: PackedFloat64Array = batch._rust_solver.call(
				"evaluate_all", inputs, frames, flags, 16, 0,
			)
			if not rejected.is_empty():
				fail("Invalid mask was accepted")
				return
		var got: PackedFloat64Array = batch._rust_solver.call(
			"evaluate_all", inputs, frames, flags, active_mask, frame_mask,
		)
		if got.size() != 4 * OUTPUT_STRIDE:
			fail("Incorrect output length")
			return
		for i in 4:
			var bit := 1 << i
			var first := i * OUTPUT_STRIDE
			if (active_mask & bit) == 0:
				continue
			var expected: PackedFloat64Array
			if (frame_mask & bit) != 0:
				expected = scalar._rust_solver.call("evaluate_wheel_with_frame", i, rows[i], frames[2 * i], frames[2 * i + 1], flags[i])
			else:
				expected = scalar._rust_solver.call("evaluate_wheel", i, rows[i], flags[i])
			if expected != got.slice(first, first + OUTPUT_STRIDE):
				fail("Output mismatch at tick %d wheel %d" % [tick, i])
				return
	if not check_publication(profile.domains):
		fail("Batch publication or retained rows differ from individual evaluation")
		return
	print("TIRE_BATCH_PARITY PASS")
	if "--benchmark" in OS.get_cmdline_user_args():
		benchmark(scalar._rust_solver, batch._rust_solver)
	quit(0)


func check_publication(domains: Dictionary) -> bool:
	var scalar := make_tire(domains)
	var batch := make_tire(domains)
	for tick in 10:
		if tick == 5:
			scalar.reset_patch(3)
			batch.reset_patch(3)
		if not batch.begin_rust_batch():
			return false
		for i in 4:
			if tick % 2 == 1 and i == 2:
				continue
			var load_n := 2000.0 + i * 200.0 if tick < 5 or i == 3 else 0.0
			var surface := "Road" if i == 1 else "Gravel"
			for tire in [scalar, batch]:
				tire.publish_radial_deflection(i, 0.003 + 0.004 * i)
				tire.evaluate_fast_with_frame(
					i, frames[2 * i], frames[2 * i + 1], load_n > 0.0,
					load_n, surface, 12.0, -0.3, 46.0, 0.28, 0.02, 1.0, 180.0, 1.0 / 120.0, 60.0,
				)
		batch.finish_rust_batch()
		for i in 4:
			if scalar.dynamic_contact_patch_m(i) != batch.dynamic_contact_patch_m(i):
				return false
			if scalar.state_for(i) != batch.state_for(i):
				return false
	return scalar.fast_deflection_fallback_count == 0 and batch.fast_deflection_fallback_count == 0


func make_tire(domains: Dictionary) -> TireModel:
	var tire := TireModel.new()
	tire.configure(domains, {}, [2500.0, 2500.0, 2500.0, 2500.0])
	return tire


func fill_inputs(air_mask: int) -> void:
	for i in 4:
		rows[i][0] = 0.0 if (air_mask & (1 << i)) != 0 else 2200.0 + i * 170.0
		for column in INPUT_STRIDE:
			inputs[i * INPUT_STRIDE + column] = rows[i][column]


func benchmark(scalar: RefCounted, batch: RefCounted) -> void:
	fill_inputs(0)
	var samples := [PackedFloat64Array(), PackedFloat64Array()]
	var block_size := 500
	for block in 88:
		var index := 1 if block % 4 in [1, 2] else 0
		var start := Time.get_ticks_usec()
		if index == 1:
			for step in block_size:
				batch.call("evaluate_all", inputs, frames, flags, 15, 15)
		else:
			for step in block_size:
				for i in 4:
					scalar.call("evaluate_wheel_with_frame", i, rows[i], frames[2 * i], frames[2 * i + 1], flags[i])
		if block >= 8:
			samples[index].append(float(Time.get_ticks_usec() - start) / block_size)
	for index in 2:
		var sample: PackedFloat64Array = samples[index]
		sample.sort()
		print("TIRE_BATCH_BENCH ", "batch" if index else "individual",
			" median_us=", sample[sample.size() / 2],
			" p95_us=", sample[ceili(0.95 * sample.size()) - 1],
			" blocks=", sample.size())


func fail(message: String) -> void:
	push_error(message)
	quit(1)
