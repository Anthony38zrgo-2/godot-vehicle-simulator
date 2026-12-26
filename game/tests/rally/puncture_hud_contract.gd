extends SceneTree

const Banner = preload("res://scripts/rally/cmr2_partial_delta_banner.gd")
const LocaleService = preload("res://scripts/ui/services/ui_localization_service.gd")

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var split := Banner.new()
	var alert := Banner.new()
	root.add_child(split)
	alert.monitor_punctures(split)
	root.add_child(alert)
	var leak := {"leak_per_second": 0.01}
	alert.update_wheels([{}, {}])
	assert(not alert.visible)
	split.show_penalty(30000)
	alert.update_wheels([leak, {}])
	assert(alert.visible and split.visible and alert.box_color().r > 0.8)
	LocaleService.set_locale("es", false)
	assert(alert.formatted_text == "PINCHAZO")
	LocaleService.set_locale("en", false)
	assert(alert.formatted_text == "PUNCTURE")
	alert._process(3.1)
	alert.update_wheels([leak, {}])
	assert(not alert.visible)
	alert.update_wheels([leak, {"carcass_failure": 1.0}])
	assert(alert.visible)
	alert._process(3.1)
	alert.update_wheels([{}, {}])
	alert.update_wheels([{"pressure_loss_fraction": 0.9}, {}])
	assert(alert.visible)
	print("PASS puncture HUD")
	quit()
