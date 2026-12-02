extends Node3D

signal windshield_broken(local_normal: Vector3)

const EXTERIOR_GLASS := preload("res://shaders/vehicle/vehicle_exterior_glass.gdshader")
const WINDSHIELD_RAIN := preload("res://shaders/vehicle/vehicle_windshield_rain.gdshader")
@export var damage_meshes: PackedScene = preload("res://assets/rally/ford_escort_rs2000_1971/damage/escort_damage.glb")
@export var broken_light: Texture2D = preload("res://assets/rally/ford_escort_rs2000_1971/damage/lights_damaged.png")
@export var broken_glass: Texture2D = preload("res://assets/rally/ford_escort_rs2000_1971/damage/windows_damaged.png")
@export var broken_glass_inside: Texture2D = preload("res://assets/rally/ford_escort_rs2000_1971/damage/interior_windows_damaged.png")

const MESH_DAMAGE := {"body": "body", "hood": "hood", "trunk": "trunk", "interior": "windshield"}

@export var damage_parts: PackedStringArray = ["body", "hood", "trunk", "interior"]

var headlights_requested := false

@onready var _headlights := {"headlight_left": $HeadlightLeft, "headlight_right": $HeadlightRight}

var _healthy: Dictionary = {}
var _damaged: Dictionary = {}
var _surfaces: Dictionary = {}
var _broken: Dictionary = {}
var _dirty := false
var _cockpit_view := false
var _exterior_windows: Array[Dictionary] = []
var _rain_intensity := 0.0
var _car_speed_mps := 0.0
var _rain_scroll := 0.0
var _windshield_rain_material: ShaderMaterial = null


func _ready() -> void:
	if _windshield_rain_material == null:
		_windshield_rain_material = ShaderMaterial.new()
		_windshield_rain_material.shader = WINDSHIELD_RAIN
		_windshield_rain_material.set_shader_parameter("is_cockpit_view", _cockpit_view)
		_windshield_rain_material.set_shader_parameter("rain_intensity", _rain_intensity)
		_windshield_rain_material.set_shader_parameter("car_speed_mps", _car_speed_mps)
		_windshield_rain_material.set_shader_parameter("rain_scroll", _rain_scroll)
	var chassis := get_node("../Chassis")
	var variants := damage_meshes.instantiate() as Node3D
	add_child(variants)
	for part in damage_parts:
		var source_name: String = "interior_hi" if part == "interior" else part
		var clean := chassis.find_child(source_name, true, false) as MeshInstance3D
		var crash := variants.find_child(part + "_crash_mesh", true, false) as MeshInstance3D
		if clean == null or crash == null:
			push_error("Missing damage mesh: " + part)
			continue
		crash.hide()
		_healthy[part] = clean
		_damaged[part] = crash
		_bind_part(part, clean, crash)
	_apply_exterior_glass_chassis_bounds(get_parent() as Node3D)
	_update_exterior_glass()


func _bind_part(part: String, clean: MeshInstance3D, crash: MeshInstance3D) -> void:
	var materials: Dictionary = {}
	for i in clean.mesh.get_surface_count():
		var material := clean.get_active_material(i)
		materials[material.resource_name] = material
		if part == "body":
			_bind_exterior_surface(clean, i, material)
	for i in crash.mesh.get_surface_count():
		var material_name := crash.mesh.surface_get_material(i).resource_name
		var name := material_name.trim_suffix(".001")
		var source_name := "windows" if name == "windshield_interior" else name
		var exact_name := "windows" if name == "windshield_interior" else material_name
		var material: Material = materials.get(exact_name, materials.get(source_name))
		assert(material != null, "Missing original Escort material: " + source_name)
		if part == "hood" and name == "#E1 body":
			# The grey underside can protrude through the paint after deformation.
			var underside := material.duplicate() as StandardMaterial3D
			underside.cull_mode = BaseMaterial3D.CULL_BACK
			material = underside
		crash.set_surface_override_material(i, material)
		if name == "windshield_interior":
			_bind_surface("windshield", crash, i, material, broken_glass_inside)
		elif part == "body":
			_bind_exterior_surface(crash, i, material)


func _bind_exterior_surface(mesh: MeshInstance3D, surface: int, material: Material) -> void:
	match material.resource_name:
		"#E1 headlight_left":
			_bind_surface("headlight_left", mesh, surface, material, broken_light)
		"#E1 headlight_right":
			_bind_surface("headlight_right", mesh, surface, material, broken_light)
		"#E1 window front", "#E1 window leftside", "#E1 window rightside", "#E1 window back":
			var glass := material as StandardMaterial3D
			var binding := {
				"mesh": mesh,
				"surface": surface,
				"original": mesh.get_surface_override_material(surface),
				"tinted": _make_tinted_glass(glass.albedo_texture, false),
			}
			if material.resource_name == "#E1 window front":
				var cracked := glass.duplicate() as StandardMaterial3D
				cracked.albedo_texture = broken_glass
				binding["base_front_glass"] = glass
				binding["cracked"] = cracked
				binding["tinted_cracked"] = _make_tinted_glass(broken_glass, true)
				_sync_windshield_next_pass(glass, cracked)
			_exterior_windows.append(binding)


func _sync_windshield_next_pass(glass: StandardMaterial3D, cracked: StandardMaterial3D) -> void:
	var active_pass: Material = _windshield_rain_material if (_cockpit_view and _rain_intensity > 0.005) else null
	if glass != null and glass.next_pass != active_pass:
		glass.next_pass = active_pass
	if cracked != null and cracked.next_pass != active_pass:
		cracked.next_pass = active_pass


func _sync_all_windshield_passes() -> void:
	for binding in _exterior_windows:
		if binding.has("base_front_glass") or binding.has("cracked"):
			_sync_windshield_next_pass(
				binding.get("base_front_glass") as StandardMaterial3D,
				binding.get("cracked") as StandardMaterial3D,
			)


func _transform_to_ancestor(node: Node3D, ancestor: Node3D) -> Transform3D:
	var xform := Transform3D.IDENTITY
	var cur: Node = node
	while cur != null and cur != ancestor:
		if cur is Node3D:
			xform = (cur as Node3D).transform * xform
		cur = cur.get_parent()
	return xform


func _apply_exterior_glass_chassis_bounds(chassis: Node3D) -> void:
	if chassis == null or _exterior_windows.is_empty():
		return
	var g_min_y := INF
	var g_max_y := -INF
	var g_max_abs_x := 0.0
	var has_verts := false
	for binding in _exterior_windows:
		var mesh_node := binding.get("mesh") as MeshInstance3D
		var surface_idx := int(binding.get("surface", -1))
		if mesh_node == null or mesh_node.mesh == null or surface_idx < 0:
			continue
		var to_chassis := _transform_to_ancestor(mesh_node, chassis)
		binding["to_chassis"] = to_chassis
		var arrays := mesh_node.mesh.surface_get_arrays(surface_idx)
		if arrays.size() > Mesh.ARRAY_VERTEX and arrays[Mesh.ARRAY_VERTEX] is PackedVector3Array:
			var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			for v in verts:
				var cv := to_chassis * v
				g_min_y = minf(g_min_y, cv.y)
				g_max_y = maxf(g_max_y, cv.y)
				g_max_abs_x = maxf(g_max_abs_x, absf(cv.x))
				has_verts = true
	var y_range := Vector2(g_min_y + 0.02, g_max_y - 0.01) if (has_verts and (g_max_y - g_min_y) > 0.12) else Vector2(0.86, 1.26)
	var cabin_half_w := clampf(g_max_abs_x * 0.92, 0.44, 0.80) if has_verts else 0.60
	for binding in _exterior_windows:
		var to_chassis: Transform3D = binding.get("to_chassis", Transform3D.IDENTITY)
		for key in ["tinted", "tinted_cracked"]:
			var mat := binding.get(key) as ShaderMaterial
			if mat != null:
				mat.set_shader_parameter("glass_to_chassis", to_chassis)
				mat.set_shader_parameter("glass_window_y_range", y_range)
				mat.set_shader_parameter("glass_cabin_half_width", cabin_half_w)


func _make_tinted_glass(texture: Texture2D, cracked: bool) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = EXTERIOR_GLASS
	material.set_shader_parameter("glass_texture", texture)
	material.set_shader_parameter("cracked", cracked)
	material.set_shader_parameter("use_glass_reflection", true)
	material.set_shader_parameter("glass_full_surface", true)
	material.set_shader_parameter("rain_intensity", _rain_intensity)
	material.set_shader_parameter("car_speed_mps", _car_speed_mps)
	material.set_shader_parameter("rain_scroll", _rain_scroll)
	return material


func set_cockpit_view(enabled: bool) -> void:
	if _cockpit_view != enabled:
		_cockpit_view = enabled
		if _windshield_rain_material != null:
			_windshield_rain_material.set_shader_parameter("is_cockpit_view", _cockpit_view)
		_sync_all_windshield_passes()
		_update_exterior_glass()


func update_weather_glass(precipitation_mm_h: float, speed_mps: float) -> void:
	var intensity := clampf(precipitation_mm_h / 12.0, 0.0, 1.0)
	var smoothed_speed := lerpf(_car_speed_mps, speed_mps, 0.25) if _car_speed_mps > 0.01 else speed_mps
	if absf(_rain_intensity - intensity) < 0.003 and absf(_car_speed_mps - smoothed_speed) < 0.25:
		return
	var was_wet := _rain_intensity > 0.005
	_rain_intensity = intensity
	_car_speed_mps = smoothed_speed
	if was_wet != (_rain_intensity > 0.005):
		_sync_all_windshield_passes()
	if _windshield_rain_material != null:
		_windshield_rain_material.set_shader_parameter("rain_intensity", _rain_intensity)
		_windshield_rain_material.set_shader_parameter("car_speed_mps", _car_speed_mps)
		_windshield_rain_material.set_shader_parameter("is_cockpit_view", _cockpit_view)
	for binding in _exterior_windows:
		for key in ["tinted", "tinted_cracked"]:
			if binding.has(key) and binding[key] is ShaderMaterial:
				var mat: ShaderMaterial = binding[key]
				mat.set_shader_parameter("rain_intensity", _rain_intensity)
				mat.set_shader_parameter("car_speed_mps", _car_speed_mps)


func _update_exterior_glass() -> void:
	for binding in _exterior_windows:
		var cracked: bool = _broken.has("windshield") and binding.has("cracked")
		var key := "cracked" if cracked else "original"
		if not _cockpit_view:
			key = "tinted_cracked" if cracked else "tinted"
		binding.mesh.set_surface_override_material(binding.surface, binding[key])


func _bind_surface(part: String, mesh: MeshInstance3D, surface: int, original: StandardMaterial3D, texture: Texture2D) -> void:
	var broken := original.duplicate() as StandardMaterial3D
	broken.albedo_texture = texture
	var binding := {"mesh": mesh, "surface": surface, "material": broken, "healthy_override": mesh.get_surface_override_material(surface)}
	if _headlights.has(part):
		broken.emission_enabled = false
		var lit := original.duplicate() as StandardMaterial3D
		lit.emission_enabled = true
		lit.emission = Color(1.0, 0.90, 0.73)
		lit.emission_energy_multiplier = 1.6
		binding["lit"] = lit
		binding["off"] = mesh.get_surface_override_material(surface)
	if not _surfaces.has(part):
		_surfaces[part] = []
	_surfaces[part].append(binding)


func set_headlights_requested(enabled: bool) -> void:
	if headlights_requested != enabled:
		headlights_requested = enabled
		_dirty = true


func register_impact(point: Vector3, normal: Vector3, severity: float, config: Dictionary) -> void:
	if config.is_empty():
		return
	var front := point.z < -1.25 and normal.z > 0.35
	var roof := point.y > 0.92 and normal.y < -0.35
	if front:
		if absf(point.x) >= 0.25 and point.y > 0.25 and point.y < 0.8:
			var lamp := "headlight_left" if point.x < 0.0 else "headlight_right"
			_mark_broken(lamp, severity, config)
		_mark_broken("hood", severity, config)
	var hard_front := front and severity >= float(config.get("windshield_frontal", 0.55))
	if hard_front or roof or (point.y > 0.78 and point.z < -0.20 and normal.z > 0.35):
		var already_broken := _broken.has("windshield")
		_mark_broken("windshield", severity, config)
		if not already_broken and _broken.has("windshield"):
			windshield_broken.emit(normal)
	if point.z > 1.25 and normal.z < -0.35:
		_mark_broken("trunk", severity, config)
	_mark_broken("body", severity, config)


func _mark_broken(part: String, severity: float, config: Dictionary) -> void:
	var threshold_key := "headlight" if part.begins_with("headlight") else part
	if severity >= float(config.get(threshold_key, INF)) and not _broken.has(part):
		_broken[part] = true
		_dirty = true


func _process(delta: float) -> void:
	if _rain_intensity > 0.001:
		var speed_norm := clampf(_car_speed_mps / 28.0, 0.0, 1.5)
		_rain_scroll = fposmod(_rain_scroll + delta * (0.04 + speed_norm * 0.22), 1000.0)
		if _windshield_rain_material != null:
			_windshield_rain_material.set_shader_parameter("rain_scroll", _rain_scroll)
		for binding in _exterior_windows:
			for key in ["tinted", "tinted_cracked"]:
				if binding.has(key) and binding[key] is ShaderMaterial:
					(binding[key] as ShaderMaterial).set_shader_parameter("rain_scroll", _rain_scroll)
	if not _dirty:
		return
	_dirty = false
	_update_exterior_glass()
	for part in damage_parts:
		var damaged := _broken.has(MESH_DAMAGE[part])
		_healthy[part].visible = not damaged
		_damaged[part].visible = damaged
	for part in _broken:
		if not _headlights.has(part):
			for binding in _surfaces.get(part, []):
				binding.mesh.set_surface_override_material(binding.surface, binding.material)
	for part in _headlights:
		var broken := _broken.has(part)
		var lit := headlights_requested and not broken
		_headlights[part].visible = lit
		for binding in _surfaces.get(part, []):
			var material: Material = binding.material if broken else (binding.lit if lit else binding.off)
			binding.mesh.set_surface_override_material(binding.surface, material)


func damage_snapshot() -> Dictionary:
	return _broken.duplicate(true)


func restore_damage(snapshot: Dictionary) -> void:
	# Restore permanent breakage without replaying impact sounds or glass bursts.
	for part in ["body", "hood", "trunk", "windshield", "headlight_left", "headlight_right"]:
		if bool(snapshot.get(part, false)):
			_broken[part] = true
	_dirty = true


func repair_parts(parts: Array[String]) -> void:
	for part in parts:
		_broken.erase(part)
		for binding in _surfaces.get(part, []):
			binding.mesh.set_surface_override_material(binding.surface, binding.get("healthy_override"))
	_dirty = true


func apply_dreamcast_shader(dc_shader: Shader, reflectivity: float, snap_strength: float) -> void:
	var convert := func(src: Material) -> Material:
		if src == null or src is ShaderMaterial or not (src is BaseMaterial3D):
			return src
		var base := src as BaseMaterial3D
		if "window" in base.resource_name.to_lower() or "glass" in base.resource_name.to_lower():
			return src
		if base.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED or base.cull_mode == BaseMaterial3D.CULL_DISABLED:
			return src
		return RallyEscortVehicle.make_dc_shader_material(base, dc_shader, reflectivity, snap_strength)

	for part in _surfaces:
		for binding in _surfaces[part]:
			for key in ["material", "healthy_override", "lit", "off"]:
				if not binding.has(key):
					continue
				var current: Material = binding[key]
				if current == null and (key == "healthy_override" or key == "off"):
					current = binding.mesh.get_active_material(binding.surface)
				binding[key] = convert.call(current)
	_dirty = true
