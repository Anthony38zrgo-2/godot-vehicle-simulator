class_name RallyRescueFadeOverlay
extends CanvasLayer

## Full-screen black fade overlay for vehicle rescues (OOB trigger and manual).
## Layer 90 covers the 3D scene and driving HUD while staying below pause (100)
## and loading overlay (200).

var _rect: ColorRect
var _tween: Tween = null
var _alpha: float = 0.0

var alpha: float:
	get:
		return _alpha


func _ready() -> void:
	layer = 90
	process_mode = Node.PROCESS_MODE_PAUSABLE
	visible = false

	_rect = ColorRect.new()
	_rect.name = "RescueFadeRect"
	_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rect.color = Color(0.0, 0.0, 0.0, 0.0)
	add_child(_rect)


func _set_alpha(value: float) -> void:
	_alpha = clampf(value, 0.0, 1.0)
	if _rect != null:
		_rect.color = Color(0.0, 0.0, 0.0, _alpha)
	visible = _alpha > 0.001


func fade_out(duration_s: float = 0.35) -> void:
	_kill_tween()
	if duration_s <= 0.0 or not is_inside_tree():
		_set_alpha(1.0)
		return
	visible = true
	_tween = create_tween()
	_tween.set_trans(Tween.TRANS_SINE)
	_tween.set_ease(Tween.EASE_IN_OUT)
	_tween.tween_method(_set_alpha, _alpha, 1.0, duration_s)
	await _tween.finished
	_tween = null
	_set_alpha(1.0)


func fade_in(duration_s: float = 0.35) -> void:
	_kill_tween()
	if duration_s <= 0.0 or not is_inside_tree():
		_set_alpha(0.0)
		return
	visible = true
	_tween = create_tween()
	_tween.set_trans(Tween.TRANS_SINE)
	_tween.set_ease(Tween.EASE_IN_OUT)
	_tween.tween_method(_set_alpha, _alpha, 0.0, duration_s)
	await _tween.finished
	_tween = null
	_set_alpha(0.0)


func reset_immediate() -> void:
	_kill_tween()
	_set_alpha(0.0)


func _kill_tween() -> void:
	if _tween != null and _tween.is_valid():
		_tween.kill()
	_tween = null
