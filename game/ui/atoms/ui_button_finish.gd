extends RefCounted

const Tokens := preload("res://scripts/ui/core/ui_token_registry.gd")
const Factory := preload("res://scripts/shaders/shader_material_factory.gd")


static func apply(btn: Button, tone: String, strength: float) -> void:
	if not btn.has_meta(&"retro_finish"):
		if btn.material != null:
			return
		var mat := Factory.create_from_shader("ui.button_finish")
		if mat == null:
			return
		mat.set_shader_parameter("hover_amount", 0.0)
		btn.material = mat
		btn.set_meta(&"retro_finish", true)
		btn.draw.connect(_sync.bind(btn))
		btn.mouse_entered.connect(_hover.bind(btn, 1.0))
		btn.mouse_exited.connect(_hover.bind(btn, 0.0))
	btn.set_meta(&"finish_tone", tone)
	btn.set_meta(&"finish_strength", strength)
	btn.queue_redraw()


static func _hover(btn: Button, target: float) -> void:
	var previous: Tween = btn.get_meta(&"finish_tween") if btn.has_meta(&"finish_tween") else null
	if previous != null and previous.is_valid():
		previous.kill()
	var tween := btn.create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	btn.set_meta(&"finish_tween", tween)
	tween.tween_property(btn.material, "shader_parameter/hover_amount", target, Tokens.get_button_finish().hover_seconds)


static func _sync(btn: Button) -> void:
	var mat := btn.material as ShaderMaterial
	if mat == null:
		return
	var tone: String = btn.get_meta(&"finish_tone")
	var palette := Tokens.get_button_finish()
	var key := "disabled" if btn.disabled else ("gold" if tone == "primary" else tone)
	var base := btn.get_theme_stylebox("normal") as StyleBoxFlat
	if base == null:
		return
	var colors: Array = palette[key] if palette.has(key) else [base.bg_color.lightened(0.10), base.bg_color, base.bg_color.darkened(0.20)]
	mat.set_shader_parameter("upper", Tokens.get_color(colors[0]))
	mat.set_shader_parameter("middle", Tokens.get_color(colors[1]))
	mat.set_shader_parameter("lower", Tokens.get_color(colors[2]))
	mat.set_shader_parameter("extent", btn.size)
	mat.set_shader_parameter("hover_edge", Tokens.get_color("accent_rally"))
	mat.set_shader_parameter("strength", 0.35 if btn.disabled else btn.get_meta(&"finish_strength"))
	mat.set_shader_parameter("inactive", btn.disabled)
	mat.set_shader_parameter("focused", btn.has_focus())
	mat.set_shader_parameter("depressed", btn.get_draw_mode() in [BaseButton.DRAW_PRESSED, BaseButton.DRAW_HOVER_PRESSED])
