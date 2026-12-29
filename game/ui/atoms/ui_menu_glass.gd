extends RefCounted

const Factory := preload("res://scripts/shaders/shader_material_factory.gd")
const Tokens := preload("res://scripts/ui/core/ui_token_registry.gd")


# Insert once, after the scenery and before any glass or foreground controls.
static func capture(host: Control, gate: Control) -> void:
	var copy := BackBufferCopy.new()
	copy.name = "GlassBackdropCopy"
	copy.copy_mode = BackBufferCopy.COPY_MODE_VIEWPORT
	host.add_child(copy)
	var sync := func(): copy.visible = gate.is_visible_in_tree()
	gate.visibility_changed.connect(sync)
	sync.call()


static func surface(rect: ColorRect, opacity: float, pause: bool) -> void:
	var mat := Factory.create_from_shader("ui.menu_glass")
	if mat == null:
		return
	if pause:
		mat.set_shader_parameter("blur_lod", 3.8)
		mat.set_shader_parameter("saturation", 0.7)
		mat.set_shader_parameter("sheen", 0.06)
		mat.set_shader_parameter("grain", 0.01)
	rect.color = Color(Tokens.get_color("bg_surface"), opacity)
	rect.material = mat


static func panel(host: Control, opacity: float, pause := false) -> void:
	# Keep container margins, input and the original frame independent of the glass.
	var layer := Node2D.new()
	layer.name = "Glass"
	var rect := ColorRect.new()
	rect.color = Color.TRANSPARENT
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	surface(rect, opacity, pause)
	layer.add_child(rect)
	host.add_child(layer)
	host.move_child(layer, 0)
	var sync := func():
		rect.position = Vector2(2, 2)
		rect.size = (host.size - Vector2(4, 4)).max(Vector2.ZERO)
	host.resized.connect(sync)
	sync.call()
