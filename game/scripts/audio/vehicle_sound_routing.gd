class_name VehicleSoundRouting
extends RefCounted

const FORD_MANIFEST_PATH := "res://sounds/banks/EscortRS1600/manifest.json"

var config: Dictionary = {}
# Per-voice space (EQ, filters, reverb, lateral offset) and loop points, read
# from the bank manifest, which is the sample source of truth for the bank.
var space: Dictionary = {}
var loops: Dictionary = {}
var bus_prefix: String = "Rally:"

func _init() -> void:
	var file := FileAccess.open("res://data/rally/audio_mixer.json", FileAccess.READ)
	if file != null:
		var loaded: Variant = JSON.parse_string(file.get_as_text())
		if loaded is Dictionary:
			config = loaded
	_load_bank_manifest(FORD_MANIFEST_PATH)


func configure_bank(path: String, prefix: String) -> void:
	space.clear()
	loops.clear()
	bus_prefix = prefix
	_load_bank_manifest(path)

func _load_bank_manifest(path: String) -> void:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	if not (parsed is Dictionary):
		return
	for sample in parsed.get("samples", []):
		if not (sample is Dictionary) or not sample.has("file"):
			continue
		var key := str(sample["file"]).get_basename()
		var alt_key := str(sample.get("key", ""))
		if sample.has("space"):
			space[key] = sample["space"]
			if not alt_key.is_empty():
				space[alt_key] = sample["space"]
		if sample.has("loop"):
			loops[key] = sample["loop"]
			if not alt_key.is_empty():
				loops[alt_key] = sample["loop"]

func _deep_merge(target: Dictionary, patch: Dictionary) -> void:
	for key in patch:
		if target.has(key) and target[key] is Dictionary and patch[key] is Dictionary:
			_deep_merge(target[key], patch[key])
		else:
			target[key] = patch[key].duplicate(true) if patch[key] is Dictionary or patch[key] is Array else patch[key]

func settings(key: String) -> Dictionary:
	var value: Dictionary = config.get("defaults", {}).duplicate(true)
	_deep_merge(value, space.get(key, {}))
	_deep_merge(value, config.get("sounds", {}).get(key, {}))
	return value

func loop_for(key: String) -> Dictionary:
	return loops.get(key, {})

func _ensure_exhaust_reverb_bus() -> int:
	var exh_cfg: Dictionary = config.get("exhaust", {})
	var send: Dictionary = exh_cfg.get("reverb", {})
	var reverb_key := str(send.get("bus", ""))
	var reverb: Dictionary = config.get("reverb_buses", {}).get(reverb_key, {})
	if not bool(send.get("enabled", false)) or not bool(reverb.get("enabled", false)):
		return AudioServer.get_bus_index("Mix_exhaust")

	var bus_idx := AudioServer.get_bus_index("Mix_exhaust")
	if bus_idx < 0:
		bus_idx = AudioServer.bus_count
		AudioServer.add_bus(bus_idx)
		AudioServer.set_bus_name(bus_idx, "Mix_exhaust")
		var fallback := "Vehicle" if AudioServer.get_bus_index("Vehicle") >= 0 else "Master"
		AudioServer.set_bus_send(bus_idx, fallback)

	var effect: AudioEffectReverb = null
	for fx_idx in AudioServer.get_bus_effect_count(bus_idx):
		var fx := AudioServer.get_bus_effect(bus_idx, fx_idx)
		if fx is AudioEffectReverb:
			effect = fx as AudioEffectReverb
			break
	if effect == null:
		effect = AudioEffectReverb.new()
		AudioServer.add_bus_effect(bus_idx, effect)

	effect.predelay_msec = float(reverb.get("pre_delay_ms", 11.0))
	effect.predelay_feedback = 0.0
	effect.room_size = clampf(float(reverb.get("decay_s", 0.52)) / 2.0, 0.0, 1.0)
	effect.damping = clampf(float(reverb.get("damping", 0.82)), 0.0, 1.0)
	effect.spread = clampf(float(reverb.get("stereo_width", 0.12)), 0.0, 1.0)
	effect.hipass = clampf(float(reverb.get("low_cut_hz", 420.0)) / 1000.0, 0.0, 1.0)
	effect.dry = 1.0
	effect.wet = db_to_linear(float(send.get("send_db", 0.0)) + float(reverb.get("wet_db", -13.0)))
	return bus_idx


func route(player: AudioStreamPlayer3D, key: String, engine_eq: bool = false, group := "engine") -> void:
	var sound := settings(key)
	var bus := bus_prefix + key
	var index := AudioServer.get_bus_index(bus)
	if index < 0:
		index = AudioServer.bus_count
		AudioServer.add_bus(index)
		AudioServer.set_bus_name(index, bus)
		if group == "exhaust":
			_ensure_exhaust_reverb_bus()
		var parent := "Mix_" + group
		var target_parent := parent if AudioServer.get_bus_index(parent) >= 0 else ("Vehicle" if AudioServer.get_bus_index("Vehicle") >= 0 else "Master")
		AudioServer.set_bus_send(index, target_parent)
		AudioServer.set_bus_volume_db(index, linear_to_db(maxf(float(sound.get("volume", 1.0)), 0.0001)))
		if engine_eq:
			var v_shape := AudioEffectEQ10.new()
			v_shape.set_band_gain_db(1, 1.8)  # 62 Hz
			v_shape.set_band_gain_db(2, 1.5)  # 125 Hz
			v_shape.set_band_gain_db(4, -1.2) # 500 Hz
			v_shape.set_band_gain_db(5, -1.0) # 1 kHz
			v_shape.set_band_gain_db(7, 1.5)  # 4 kHz
			v_shape.set_band_gain_db(8, 2.0)  # 8 kHz
			AudioServer.add_bus_effect(index, v_shape)
		var eq: Dictionary = sound.get("eq", {})
		if bool(eq.get("enabled", false)):
			var effect := AudioEffectEQ10.new()
			var bands: Dictionary = eq.get("bands_db", {})
			for band in effect.get_band_count():
				var frequency: float = [31.0, 62.0, 125.0, 250.0, 500.0, 1000.0, 2000.0, 4000.0, 8000.0, 16000.0][band]
				var closest := ""
				var difference := INF
				for configured in bands:
					var distance := absf(log(maxf(frequency, 1.0) / maxf(float(configured), 1.0)))
					if distance < difference:
						difference = distance
						closest = str(configured)
				if difference < 0.4:
					effect.set_band_gain_db(band, float(bands[closest]))
			AudioServer.add_bus_effect(index, effect)
			AudioServer.set_bus_volume_db(index, AudioServer.get_bus_volume_db(index) + float(eq.get("output_db", 0.0)))
		# Band allocation: high-pass / low-pass per voice (the EQ10 has no filters).
		var filter: Dictionary = sound.get("filter", {})
		if filter.has("hpf_hz"):
			var hpf := AudioEffectHighPassFilter.new()
			hpf.cutoff_hz = float(filter["hpf_hz"])
			AudioServer.add_bus_effect(index, hpf)
		if filter.has("lpf_hz"):
			var lpf := AudioEffectLowPassFilter.new()
			lpf.cutoff_hz = float(filter["lpf_hz"])
			AudioServer.add_bus_effect(index, lpf)
		var send: Dictionary = sound.get("reverb", {})
		var reverb: Dictionary = config.get("reverb_buses", {}).get(str(send.get("bus", "")), {})
		if bool(send.get("enabled", false)) and bool(reverb.get("enabled", false)):
			var effect := AudioEffectReverb.new()
			effect.predelay_msec = float(reverb.get("pre_delay_ms", 0.0))
			effect.damping = float(reverb.get("damping", 0.5))
			effect.room_size = clampf(float(reverb.get("decay_s", 0.5)) / 2.0, 0.0, 1.0)
			effect.spread = float(reverb.get("stereo_width", 0.5))
			effect.hipass = clampf(float(reverb.get("low_cut_hz", 0.0)) / 1000.0, 0.0, 1.0)
			effect.dry = 1.0
			effect.wet = db_to_linear(float(send.get("send_db", -120.0)) + float(reverb.get("wet_db", 0.0)))
			AudioServer.add_bus_effect(index, effect)
	player.bus = bus
	# Track the applied offset per player so rerouting is idempotent.
	var lateral := float(sound.get("lateral_x", 0.0))
	var previous_offset := float(player.get_meta("rally_audio_lateral_offset", 0.0))
	player.position.x += lateral - previous_offset
	player.set_meta("rally_audio_lateral_offset", lateral)
