class_name UICheckeredBackdrop
extends Control
## Diagonal menu background with independent checkered corners.

const _Tokens := preload("res://scripts/ui/core/ui_token_registry.gd")
const _Factory := preload("res://scripts/shaders/shader_material_factory.gd")


static func mount(host: Control, opacity := 1.0, menu_root: Control = null) -> void:
	var background := ColorRect.new()
	background.name = "MenuGradient"
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var shader := _Factory.create_from_shader("ui.menu_gradient")
	if shader != null:
		shader.set_shader_parameter("ramp", _Tokens.menu_ramp("background_stops"))
		background.material = shader
		background.modulate.a = opacity
		host.add_child(background)
		preload("res://scripts/ui/core/ui_theme_builder.gd").decorate_menu(menu_root if menu_root != null else host, background)
	else:
		background.free()
	var spec := _Tokens.get_checkered_backdrop()
	if spec.is_empty() or float(spec.opacity) <= 0.0:
		return
	var layer := new()
	layer.name = "CheckeredBackdrop"
	layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	host.add_child(layer)
	for right in [false, true]:
		var factor := float(spec.get("right_scale", 1.0)) if right else 1.0
		var width := clampf(float(spec.width_fraction) * factor, 0.0, 0.5)
		var height := clampf(float(spec.height_fraction) * factor, 0.0, 1.0)
		var mat := _Factory.create_from_shader("ui.checkered_backdrop")
		if mat == null:
			return
		mat.set_shader_parameter("right_corner", right)
		mat.set_shader_parameter("angle", deg_to_rad(float(spec.angle_degrees)))
		mat.set_shader_parameter("cell_size", maxf(float(spec.cell_px_1080) * factor, 1.0))
		mat.set_shader_parameter("softness", maxf(float(spec.blur_px_1080) * factor, 0.01))
		var corner := ColorRect.new()
		corner.mouse_filter = Control.MOUSE_FILTER_IGNORE
		corner.color = Color(_Tokens.get_color(spec.right_color if right else spec.color), spec.right_opacity if right else spec.opacity)
		corner.material = mat
		corner.anchor_left = 1.0 - width if right else 0.0
		corner.anchor_right = 1.0 if right else width
		corner.anchor_top = 1.0 - height if right else 0.0
		corner.anchor_bottom = 1.0 if right else height
		layer.add_child(corner)
	layer.resized.connect(layer._sync_size)
	layer._sync_size()


func _sync_size() -> void:
	for corner: ColorRect in get_children():
		var fraction := Vector2(corner.anchor_right - corner.anchor_left, corner.anchor_bottom - corner.anchor_top)
		var mat := corner.material as ShaderMaterial
		mat.set_shader_parameter("extent", size * fraction * (1080.0 / maxf(size.y, 1.0)))
