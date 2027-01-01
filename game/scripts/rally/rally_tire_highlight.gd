extends Control
## Flat painted borders. The frame never modulates the wheel or captures input.
const COLORS := {
	"idle": Color("#444c53"), "hover": Color("#90999e"), "focus": Color("#ddd8c8"),
	"held": Color("#d3a551"), "valid": Color("#627865"), "target": Color("#a6b993"),
	"blocked": Color("#674e4a"), "damage": Color("#ba6755")
}
const LIGHTS := [Vector3(1.68, 0.54, 0.18), Vector3(1.79, 0.60, 0.32), Vector3(1.88, 0.64, 0.45)]
var state := ""


static func style(panel: Control, view: SubViewportContainer, mode: String) -> void:
	var layer = panel.get_node_or_null("TireHighlight")
	if layer == null:
		layer = new()
		layer.name = "TireHighlight"
		layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
		panel.add_child(layer)
		panel.move_child(layer, 0)
		layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		if panel is Panel:
			panel.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	if layer.state != mode:
		layer.state = mode
		layer.queue_redraw()
	if view != null:
		light(view, mode)


static func light(view: SubViewportContainer, mode: String) -> void:
	var level := 2 if mode == "held" else (1 if mode in ["hover", "focus", "target"] else 0)
	if view.get_meta("light_level", -1) == level:
		return
	view.set_meta("light_level", level)
	var vp := view.get_child(0) as SubViewport
	var world := vp.get_node("World")
	var energy: Vector3 = LIGHTS[level]
	world.get_node("Key").light_energy = energy.x
	world.get_node("Fill").light_energy = energy.y
	world.get_node("Rim").light_energy = energy.z
	if vp.render_target_update_mode != SubViewport.UPDATE_ALWAYS:
		vp.render_target_update_mode = SubViewport.UPDATE_ONCE


func _draw() -> void:
	if state.is_empty() or size.x < 8 or size.y < 8:
		return
	var color: Color = COLORS[state]
	var active := state in ["held", "target", "focus"]
	var rect := Rect2(Vector2.ZERO, size)
	var base := Color("#161c22") if state != "blocked" else Color("#101419")
	draw_rect(rect, base.lerp(color, 0.07 if active else 0.0))
	draw_rect(rect.grow(-0.5), color, false, 1.0)
	if active:
		for x in [-1, 1]:
			for y in [-1, 1]:
				var corner := rect.get_center() + (size * 0.5 - Vector2.ONE * 2) * Vector2(x, y)
				draw_polyline(PackedVector2Array([
					corner - Vector2(10 * x, 0), corner, corner - Vector2(0, 7 * y)
				]), color, 2.0)
