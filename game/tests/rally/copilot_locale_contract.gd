extends SceneTree

const Controller = preload("res://scripts/rally/rally_pacenote_controller.gd")
const I18n = preload("res://scripts/ui/services/ui_localization_service.gd")

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	assert(I18n.DEFAULT_LOCALE == "en")
	var previous := I18n.get_locale()
	I18n.set_locale("eng", false)
	var ctrl := Controller.new()
	root.add_child(ctrl)
	assert(ctrl.configure("res://data/rally/pacenotes/russia_stage1.json"))
	var tracker := ctrl.tracker
	assert(ctrl.voice_locale == "en")
	assert(ctrl.sound_bank.size() == 59)
	# The BFL index contains an empty cut.wav before ditch.wav. A positional
	# extraction shifts every later name, including both directions.
	var pcm_bytes := {8: 7644, 9: 7322, 10: 6122, 28: 8384}
	for slot in pcm_bytes:
		assert(ctrl.sound_bank[slot].data.size() == pcm_bytes[slot])
	assert(ctrl.sound_bank[28].data != ctrl.sound_bank[10].data)
	var left: PackedByteArray = ctrl.sound_bank[8].data
	ctrl.on_start_countdown(3)
	ctrl.speech_queue.update(ctrl.audio_player, ctrl.sound_bank)
	assert(ctrl.audio_player.stream != null)
	await create_timer(0.05).timeout
	ctrl.on_pause(true)
	I18n.set_locale("esp", false)
	assert(ctrl.voice_locale == "es" and ctrl.sound_bank.size() == 59)
	assert(ctrl.speech_queue.is_empty() and ctrl.audio_player.stream == null)
	assert(left != ctrl.sound_bank[8].data)
	I18n.set_locale("eng", false)
	ctrl.on_pause(false)
	assert(ctrl.voice_locale == "en" and ctrl.sound_bank[8].data == left and ctrl.tracker == tracker)
	ctrl.on_start_countdown(0)
	assert(ctrl.speech_queue.slots[0].owner == 13)
	print("Copilot locale switch OK, ENG voice bank = ", ctrl.voice_locale)
	ctrl.free()
	I18n.set_locale(previous, false)
	await create_timer(0.1).timeout
	quit()
