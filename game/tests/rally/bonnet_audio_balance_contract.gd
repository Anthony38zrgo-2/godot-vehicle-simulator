extends SceneTree

var failures: Array[String] = []


func _initialize() -> void:
	call_deferred("run")


func check(condition: bool, label: String) -> void:
	if not condition:
		failures.append(label)
		push_error("FAILURE: " + label)


func rms_db(samples: PackedVector2Array) -> float:
	if samples.is_empty():
		return -120.0
	var energy := 0.0
	for s in samples:
		energy += s.length_squared() * 0.5
	var r := sqrt(energy / float(samples.size()))
	return linear_to_db(maxf(r, 1.0e-7))


func attach_capture(bus_name: String) -> AudioEffectCapture:
	var idx := AudioServer.get_bus_index(bus_name)
	if idx < 0:
		return null
	var cap := AudioEffectCapture.new()
	cap.buffer_length = 1.0
	AudioServer.add_bus_effect(idx, cap)
	return cap


func set_camera_mode(rig: Node, audio: Node, mode: int) -> void:
	rig.set("camera_mode", mode)
	rig.call("snap_to_target")
	audio.call("update_view_balance")
	audio.call("update_cockpit_audio", 1.0)


func silence_all_continuous(audio: Node) -> void:
	for v in audio.engine_voices + audio.exhaust_voices + audio.coast_engine_voices + audio.coast_exhaust_voices:
		v.player.volume_linear = 0.0
	for p in audio.whine_players:
		p.volume_linear = 0.0
	for p in audio.surface_players.values():
		p.volume_linear = 0.0
		p.stream_paused = true
	if audio.limiter_player != null:
		audio.limiter_player.volume_linear = 0.0
	if audio.scrape_player != null:
		audio.scrape_player.volume_linear = 0.0
	if audio.rain_ambience_player != null:
		audio.rain_ambience_player.volume_linear = 0.0


func run() -> void:
	var mixer := root.get_node_or_null("SoundSettings")
	if mixer != null:
		mixer.call("select_preset", "original")

	var scene: Node = load("res://scenes/rally/rally_proving_ground.tscn").instantiate()
	root.add_child(scene)
	current_scene = scene

	for _f in 60:
		await physics_frame
		if scene.get("session_ready") == true:
			break

	var vehicle := scene.get_node("FordEscortRS2000")
	var audio := vehicle.get_node("VehicleAudio")
	var rig := scene.get_node("RallyCameraRig")
	vehicle.freeze = true
	audio.set_physics_process(false)
	audio.set_process(false)

	var cap_vehicle := attach_capture("Vehicle")
	var cap_engine := attach_capture("Mix_engine")
	var cap_exhaust := attach_capture("Mix_exhaust")
	var cap_trans := attach_capture("Mix_transmission")
	var cap_rolling := attach_capture("Mix_rolling")
	var cap_tyres := attach_capture("Mix_tyres")

	var results := {}

	# 1. Powertrain sweep (CHASE vs BONNET)
	var points := [
		{"name": "idle_1100", "rpm": 1100.0, "throttle": 0.0, "load": 0.05},
		{"name": "mid_3500", "rpm": 3500.0, "throttle": 0.65, "load": 0.65},
		{"name": "high_5800", "rpm": 5800.0, "throttle": 1.0, "load": 1.0},
	]
	for pt in points:
		var row := {}
		for mode in [0, 1]:
			var label := "chase" if mode == 0 else "bonnet"
			silence_all_continuous(audio)
			set_camera_mode(rig, audio, mode)
			audio.acoustic = {
				"rpm": pt.rpm,
				"throttle": pt.throttle,
				"load": pt.load,
				"normalized_torque": pt.load,
				"limiter": false,
				"limiter_cut": 0.0,
				"clutch_open": false,
			}
			audio.smoothed_revolutions = pt.rpm
			audio.update_layer(audio.engine_voices, pt.rpm, 1.0)
			audio.update_layer(audio.exhaust_voices, pt.rpm, 1.0)
			await create_timer(0.10).timeout
			cap_vehicle.clear_buffer()
			cap_engine.clear_buffer()
			cap_exhaust.clear_buffer()
			await create_timer(0.28).timeout
			row[label] = {
				"vehicle_db": rms_db(cap_vehicle.get_buffer(cap_vehicle.get_frames_available())),
				"engine_db": rms_db(cap_engine.get_buffer(cap_engine.get_frames_available())),
				"exhaust_db": rms_db(cap_exhaust.get_buffer(cap_exhaust.get_frames_available())),
			}
		var d_veh: float = row.bonnet.vehicle_db - row.chase.vehicle_db
		var d_eng: float = row.bonnet.engine_db - row.chase.engine_db
		var d_exh: float = row.bonnet.exhaust_db - row.chase.exhaust_db
		row["delta_db"] = {"vehicle": d_veh, "engine": d_eng, "exhaust": d_exh}
		results[pt.name] = row
		print("AB_POWERTRAIN %-10s | Vehicle: %+5.2f dB (%6.2f -> %6.2f) | Engine: %+5.2f dB | Exhaust: %+5.2f dB" % [
			pt.name, d_veh, row.chase.vehicle_db, row.bonnet.vehicle_db, d_eng, d_exh
		])
		check(absf(d_veh) <= 1.5, "%s: global Vehicle loudness within +-1.5 dB (got %.2f dB)" % [pt.name, d_veh])
		check(d_eng >= 0.2 and d_eng <= 1.8, "%s: Mix_engine bonnet delta in [+0.2, +1.8] dB (got %.2f dB)" % [pt.name, d_eng])
		check(d_exh >= -2.3 and d_exh <= -0.7, "%s: Mix_exhaust bonnet delta in [-2.3, -0.7] dB (got %.2f dB)" % [pt.name, d_exh])

	# 2. Gravel rolling + skid (CHASE vs BONNET)
	var surf_row := {}
	var gravel_packet := {
		"speed_kph": 70.0,
		"throttle": 0.7,
		"brake": 0.0,
		"handbrake": 0.0,
		"wheels": [
			{"surface": "Gravel", "load_n": 2600.0, "slip_ratio": 0.35, "slip_angle_rad": 0.12},
			{"surface": "Gravel", "load_n": 2600.0, "slip_ratio": 0.35, "slip_angle_rad": 0.12},
			{"surface": "Gravel", "load_n": 2400.0, "slip_ratio": 0.35, "slip_angle_rad": 0.12},
			{"surface": "Gravel", "load_n": 2400.0, "slip_ratio": 0.35, "slip_angle_rad": 0.12},
		],
	}
	for mode in [0, 1]:
		var label := "chase" if mode == 0 else "bonnet"
		silence_all_continuous(audio)
		set_camera_mode(rig, audio, mode)
		for _i in 60:
			audio.update_surface_audio(gravel_packet, 1.0 / 60.0)
		await create_timer(0.08).timeout
		cap_rolling.clear_buffer()
		cap_tyres.clear_buffer()
		await create_timer(0.28).timeout
		surf_row[label] = {
			"rolling_db": rms_db(cap_rolling.get_buffer(cap_rolling.get_frames_available())),
			"tyres_db": rms_db(cap_tyres.get_buffer(cap_tyres.get_frames_available())),
		}
	var d_roll: float = surf_row.bonnet.rolling_db - surf_row.chase.rolling_db
	var d_tyre: float = surf_row.bonnet.tyres_db - surf_row.chase.tyres_db
	surf_row["delta_db"] = {"rolling": d_roll, "tyres": d_tyre}
	results["gravel_surface"] = surf_row
	print("AB_SURFACE    gravel     | Rolling: %+5.2f dB (%6.2f -> %6.2f) | Tyres: %+5.2f dB (%6.2f -> %6.2f)" % [
		d_roll, surf_row.chase.rolling_db, surf_row.bonnet.rolling_db, d_tyre, surf_row.chase.tyres_db, surf_row.bonnet.tyres_db
	])
	check(d_roll >= -1.5 and d_roll <= 0.5, "gravel rolling delta in [-1.5, +0.5] dB (got %.2f dB)" % d_roll)
	check(d_tyre >= -1.5 and d_tyre <= 0.5, "gravel tyres delta in [-1.5, +0.5] dB (got %.2f dB)" % d_tyre)

	# 3. Shift event (CHASE vs BONNET)
	var shift_row := {}
	for mode in [0, 1]:
		var label := "chase" if mode == 0 else "bonnet"
		silence_all_continuous(audio)
		set_camera_mode(rig, audio, mode)
		audio.clunk_scale = 1.0
		audio.upshift_cooldown = 0.0
		audio.upshift_rr_index = 0
		cap_trans.clear_buffer()
		audio.play_upshift_event(2)
		await create_timer(0.22).timeout
		shift_row[label] = {"transmission_db": rms_db(cap_trans.get_buffer(cap_trans.get_frames_available()))}
	var d_shift: float = shift_row.bonnet.transmission_db - shift_row.chase.transmission_db
	shift_row["delta_db"] = {"transmission": d_shift}
	results["upshift_event"] = shift_row
	print("AB_EVENT      upshift    | Trans:   %+5.2f dB (%6.2f -> %6.2f)" % [
		d_shift, shift_row.chase.transmission_db, shift_row.bonnet.transmission_db
	])
	check(absf(d_shift) <= 1.5, "upshift delta within +-1.5 dB (got %.2f dB)" % d_shift)

	# 4. Backfire event (CHASE vs BONNET)
	var bf_row := {}
	for mode in [0, 1]:
		var label := "chase" if mode == 0 else "bonnet"
		silence_all_continuous(audio)
		set_camera_mode(rig, audio, mode)
		cap_exhaust.clear_buffer()
		var played := false
		for _attempt in 30:
			audio.backfire_event_cooldown = 0.0
			audio.backfire_rng_state = 1
			audio.play_backfire_event(1)
			for p in audio.backfire_players + audio.backfire_cabin_players:
				if p.playing:
					played = true
					break
			if played:
				break
		await create_timer(0.28).timeout
		bf_row[label] = {"exhaust_db": rms_db(cap_exhaust.get_buffer(cap_exhaust.get_frames_available()))}
	var d_bf: float = bf_row.bonnet.exhaust_db - bf_row.chase.exhaust_db
	bf_row["delta_db"] = {"exhaust": d_bf}
	results["backfire_event"] = bf_row
	print("AB_EVENT      backfire   | Exhaust: %+5.2f dB (%6.2f -> %6.2f)" % [
		d_bf, bf_row.chase.exhaust_db, bf_row.bonnet.exhaust_db
	])
	check(d_bf >= -3.5 and d_bf <= 0.5, "backfire delta in [-3.5, +0.5] dB (got %.2f dB)" % d_bf)

	# 5. CHASE_CLOSE (mode 3) vs CHASE (mode 0) parity check
	var close_row := {}
	for mode in [0, 3]:
		var label := "chase" if mode == 0 else "chase_close"
		silence_all_continuous(audio)
		set_camera_mode(rig, audio, mode)
		audio.acoustic = {
			"rpm": 4200.0,
			"throttle": 0.85,
			"load": 0.85,
			"normalized_torque": 0.85,
			"limiter": false,
			"limiter_cut": 0.0,
			"clutch_open": false,
		}
		audio.smoothed_revolutions = 4200.0
		audio.update_layer(audio.engine_voices, 4200.0, 1.0)
		audio.update_layer(audio.exhaust_voices, 4200.0, 1.0)
		for _i in 60:
			audio.update_surface_audio(gravel_packet, 1.0 / 60.0)
		await create_timer(0.10).timeout
		cap_vehicle.clear_buffer()
		cap_engine.clear_buffer()
		cap_exhaust.clear_buffer()
		cap_rolling.clear_buffer()
		await create_timer(0.28).timeout
		close_row[label] = {
			"vehicle_db": rms_db(cap_vehicle.get_buffer(cap_vehicle.get_frames_available())),
			"engine_db": rms_db(cap_engine.get_buffer(cap_engine.get_frames_available())),
			"exhaust_db": rms_db(cap_exhaust.get_buffer(cap_exhaust.get_frames_available())),
			"rolling_db": rms_db(cap_rolling.get_buffer(cap_rolling.get_frames_available())),
		}
	var dc_veh: float = close_row.chase_close.vehicle_db - close_row.chase.vehicle_db
	var dc_eng: float = close_row.chase_close.engine_db - close_row.chase.engine_db
	var dc_exh: float = close_row.chase_close.exhaust_db - close_row.chase.exhaust_db
	var dc_roll: float = close_row.chase_close.rolling_db - close_row.chase.rolling_db
	print("AB_CHASECLOSE mixed      | Vehicle: %+5.2f dB | Engine: %+5.2f dB | Exhaust: %+5.2f dB | Rolling: %+5.2f dB" % [
		dc_veh, dc_eng, dc_exh, dc_roll
	])
	check(absf(dc_veh) <= 1.5, "chase_close global Vehicle loudness within +-1.5 dB (got %.2f dB)" % dc_veh)
	check(absf(dc_eng) <= 1.5, "chase_close Mix_engine within +-1.5 dB (got %.2f dB)" % dc_eng)
	check(absf(dc_exh) <= 1.5, "chase_close Mix_exhaust within +-1.5 dB (got %.2f dB)" % dc_exh)
	check(absf(dc_roll) <= 1.5, "chase_close Mix_rolling within +-1.5 dB (got %.2f dB)" % dc_roll)

	print("BONNET_AUDIO_BALANCE_CONTRACT passed=", failures.is_empty(), " failures=", failures)
	scene.queue_free()
	await process_frame
	quit(0 if failures.is_empty() else 1)
