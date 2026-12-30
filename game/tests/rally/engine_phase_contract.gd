extends SceneTree

# Exercise the actual PCM loader, including the fade and manifest loop points.
func _initialize() -> void:
	var timings: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/rally/engine_phase.json"))
	var manifests := {}
	var cars := 0
	var checked := 0
	var failures := 0
	for folder in ["res://scenes/rally/", "res://scenes/rally/rt/"]:
		for file in DirAccess.get_files_at(folder):
			if not file.ends_with(".tscn"):
				continue
			for line in FileAccess.get_file_as_string(folder + file).split("\n"):
				if line.begins_with("engine_bank_manifest_path = "):
					manifests[line.get_slice('"', 1)] = true
					cars += 1
	for path in manifests:
		var bank: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
		var audio := RallyVehicleAudio.new()
		audio.routing.configure_bank(path, "Test:" + path.get_base_dir().get_file() + ":")
		audio.phase_timings = timings
		for group in ["engine", "exhaust"]:
			var voices := audio.engine_voices if group == "engine" else audio.exhaust_voices
			audio.build_sample_layer(bank[group], voices, Vector3.ZERO, 4.5, 400.0, 1.0, 1.0, group == "exhaust")
			if voices.size() != bank[group].size():
				failures += 1
			for i in voices.size():
				var v := voices[i]
				var key: String = bank[group][i].path
				if v.pitch_per_rpm <= 0.0:
					push_error("Missing phase timing " + key)
					failures += 1
					continue
				var pcm := v.player.stream as AudioStreamWAV
				var t: Dictionary = timings[key]
				var start := int(v.phase_start_s * pcm.mix_rate)
				var pulses: float = v.pitch_per_rpm * pcm.mix_rate * t.cycles / float(pcm.loop_end - pcm.loop_begin)
				if start < pcm.loop_begin or start >= pcm.loop_end or not is_equal_approx(pulses * 60.0, t.order) or absf(v.pitch_per_rpm * v.reference_rpm - 1.0) > 0.022:
					push_error("Invalid phase timing " + key)
					failures += 1
				checked += 1
		audio.free()
	print("ENGINE_PHASE cars=", cars, " banks=", manifests.size(), " loops=", checked, " failures=", failures)
	quit(0 if failures == 0 and checked == timings.size() and checked > 0 else 1)
