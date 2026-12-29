extends Control

const Banner := preload("res://scripts/rally/cmr2_partial_delta_banner.gd")
const Style := preload("res://scripts/rally/cmr2_hud_style.gd")
const I18n := preload("res://scripts/ui/services/ui_localization_service.gd")
const BUTTONS := ["A", "B", "X", "Y", "View", "Guide", "Start", "LS", "RS", "LB", "RB", "↑", "↓", "←", "→"]

var progress := 0.0
var remaining := 0.0
var button := ""


func _ready() -> void:
	mouse_filter = MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	I18n.subscribe(_on_locale_changed)


func _exit_tree() -> void:
	I18n.unsubscribe(_on_locale_changed)


func _on_locale_changed(_locale: String) -> void:
	queue_redraw()


func _localized_button_label(raw: String) -> String:
	match raw:
		"View": return I18n.t("hud.gamepad.view")
		"Guide": return I18n.t("hud.gamepad.guide")
		"Start": return I18n.t("hud.gamepad.start")
	return raw


func update_hold(elapsed: float, duration: float, event: InputEvent = null) -> void:
	if event is InputEventJoypadButton:
		button = BUTTONS[event.button_index] if event.button_index < BUTTONS.size() else str(event.button_index)
	elif event is InputEventJoypadMotion:
		button = ["LT", "RT"][event.axis - 4] if event.axis in [4, 5] else ""
	progress = clampf(elapsed / duration, 0, 1)
	remaining = ceilf((duration - elapsed) * 10.0) / 10.0
	show()
	queue_redraw()


func _draw() -> void:
	var k := minf(size.x / 1920.0, size.y / 1080.0)
	var box := Rect2(Vector2(size.x * 0.5, size.y * Banner.CENTER_Y_RATIO) - Vector2(244, 42) * k, Vector2(488, 84) * k)
	var amber := Color("#ffb31a")
	Style.draw_panel(self, box, Color("#09111afa"), Color("#ffffff66"))
	var title := "%s   %s    %.1f %s" % [_localized_button_label(button), I18n.t("controls.hold_reset"), remaining, I18n.t("hud.units.seconds")]
	Style.draw_box_text(self, Rect2(box.position, Vector2(box.size.x, 60 * k)), title, maxi(14, roundi(22 * k)), Color.WHITE, true, HORIZONTAL_ALIGNMENT_CENTER)
	var bar := Rect2(box.position + Vector2(16, 59) * k, Vector2(456, 10) * k)
	draw_rect(bar, Color("#424956"))
	bar.size.x *= progress
	draw_rect(bar, amber)
