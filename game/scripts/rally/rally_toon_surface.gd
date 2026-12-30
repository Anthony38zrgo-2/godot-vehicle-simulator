extends Node3D

## Vehicle-only stylized toon / GT2 surface converter with authentic PSX
## geometry imprecision (vertex snapping) and affine texture wobble.

@export var pixel_albedo := false
@export var pixel_albedo_wheels := true
@export var gt2_vehicle_shading := false
@export var banded_paint_materials: PackedStringArray
@export var banded_paint_mask: Texture2D
@export_range(0.0, 1.0) var banded_paint_downward_normal := 0.0
@export var banded_paint_height_range := Vector2(0.26, 0.90)
@export var banded_paint_end_drop := Vector2(0.18, 0.10)
@export var glass_reflection_material := ""
@export var glass_reflection_materials: PackedStringArray
@export var glass_reflection_mask: Texture2D
@export var glass_full_surface := false
@export var louver_material := ""
@export var wheel_livery_material := ""
@export var wheel_livery_mask: Texture2D
@export_group("PSX Vehicle Distortion")
@export var psx_snap_resolution := Vector2(320.0, 240.0)
const DEFAULT_PSX_SNAP_STRENGTH := 0.40
const DEFAULT_PSX_AFFINE_STRENGTH := 0.80

@export_range(0.0, 1.0) var psx_snap_strength := DEFAULT_PSX_SNAP_STRENGTH
@export_range(0.0, 1.0) var psx_affine_strength := DEFAULT_PSX_AFFINE_STRENGTH
@export var include_vehicle_wheels := true

const TOON := preload("res://shaders/vehicle/vehicle_toon.gdshader")
const TOON_CUTOUT := preload("res://shaders/vehicle/vehicle_toon_cutout.gdshader")
const LOUVER := preload("res://shaders/vehicle/vehicle_louver.gdshader")
const GT2_VEHICLE := preload("res://shaders/vehicle/vehicle_gt2.gdshader")
const VehicleLiveryScript := preload("res://scripts/rally/rally_vehicle_livery.gd")
const ShaderPresetResolver := preload("res://scripts/shaders/shader_preset_resolver.gd")
const ShaderMaterialFactory := preload("res://scripts/shaders/shader_material_factory.gd")
static var _vehicle_paint_ramp: ImageTexture = null
static var _gt2_env_texture: ImageTexture = null
var _converted_by_source_name: Dictionary = {}
var _wheel_livery_surfaces: Array[ShaderMaterial] = []
var _ready_completed: bool = false
var _pending_livery_params: Dictionary = {}


static func _gt2_env_map() -> ImageTexture:
	if _gt2_env_texture != null:
		return _gt2_env_texture
	# 128x128 high-contrast GT2 reflection streak map (sky + cloud ribbons + dark horizon + ground).
	var w := 128
	var h := 128
	var img := Image.create_empty(w, h, false, Image.FORMAT_RGB8)
	for y in h:
		var v := float(y) / float(h - 1)
		for x in w:
			var u := float(x) / float(w)
			var wave1 := 0.5 + 0.5 * sin(u * TAU * 2.0 + 0.6)
			var wave2 := 0.5 + 0.5 * sin(u * TAU * 3.0 - 1.1)
			var wave3 := 0.5 + 0.5 * sin(u * TAU * 5.0 + 2.3)
			var col: Color
			if v < 0.46:
				# Upper hemisphere: bright blue-white sky with broken white GT2 specular streaks
				var sky_t := clampf(v / 0.46, 0.0, 1.0)
				col = Color(0.55, 0.72, 0.94).lerp(Color(0.88, 0.93, 0.99), sky_t)
				var band_a := exp(-pow((v - (0.14 + 0.04 * wave1)) / 0.055, 2.0)) * (0.45 + 0.55 * wave2)
				var band_b := exp(-pow((v - (0.31 + 0.035 * wave2)) / 0.045, 2.0)) * (0.35 + 0.65 * wave3)
				var horizon_glow := exp(-pow((v - 0.44) / 0.04, 2.0)) * 0.75
				var streak := clampf(band_a * 0.95 + band_b * 0.80 + horizon_glow, 0.0, 1.0)
				col = col.lerp(Color(1.0, 1.0, 1.0), streak)
			elif v < 0.57:
				# Sharp dark treeline / horizon contrast band
				var tree_h := 0.50 + 0.035 * wave2 + 0.02 * wave3
				var t := clampf((v - 0.46) / maxf(tree_h - 0.46, 0.01), 0.0, 1.0)
				col = Color(0.75, 0.80, 0.86).lerp(Color(0.07, 0.09, 0.12), t)
			else:
				# Lower hemisphere: dark asphalt bounce so lower panels stay rich
				var g_t := clampf((v - 0.57) / 0.43, 0.0, 1.0)
				col = Color(0.11, 0.11, 0.12).lerp(Color(0.04, 0.04, 0.05), g_t)
			# Quantize to RGB555 levels
			var r5 := int(clampf(col.r, 0.0, 1.0) * 31.0 + 0.5)
			var g5 := int(clampf(col.g, 0.0, 1.0) * 31.0 + 0.5)
			var b5 := int(clampf(col.b, 0.0, 1.0) * 31.0 + 0.5)
			img.set_pixel(x, y, Color8((r5 << 3) | (r5 >> 2), (g5 << 3) | (g5 >> 2), (b5 << 3) | (b5 >> 2)))
	_gt2_env_texture = ImageTexture.create_from_image(img)
	return _gt2_env_texture


static func _apply_psx_params(
	material: ShaderMaterial,
	snap_resolution: Vector2,
	snap_strength: float,
	affine_strength: float,
) -> void:
	material.set_shader_parameter("psx_snap_resolution", snap_resolution)
	material.set_shader_parameter("psx_snap_strength", clampf(snap_strength, 0.0, 1.0))
	material.set_shader_parameter("psx_affine_strength", clampf(affine_strength, 0.0, 1.0))


static func make_gt2_vehicle_material(
	source: StandardMaterial3D,
	cutout: bool = false,
	snap_resolution: Vector2 = Vector2(320.0, 240.0),
	snap_strength: float = DEFAULT_PSX_SNAP_STRENGTH,
	affine_strength: float = DEFAULT_PSX_AFFINE_STRENGTH,
) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = GT2_VEHICLE
	ShaderMaterialFactory.apply_vehicle_base_contract(material, source)
	material.set_shader_parameter("use_alpha_cutout", cutout)
	if cutout:
		material.set_shader_parameter("alpha_cutoff", source.alpha_scissor_threshold)
	_apply_psx_params(material, snap_resolution, snap_strength, affine_strength)
	return material


static func _paint_ramp() -> ImageTexture:
	if _vehicle_paint_ramp == null:
		var shade := Color("#3f425a")
		var middle := Color("#9d99ac")
		var highlight := Color("#f2e8d6")
		var pixels := Image.create_empty(16, 1, false, Image.FORMAT_RGB8)
		pixels.fill(shade)
		pixels.set_pixel(6, 0, shade.lerp(middle, 0.5))
		pixels.fill_rect(Rect2i(7, 0, 4, 1), middle)
		pixels.set_pixel(11, 0, middle.lerp(highlight, 0.5))
		pixels.fill_rect(Rect2i(12, 0, 4, 1), highlight)
		_vehicle_paint_ramp = ImageTexture.create_from_image(pixels)
	return _vehicle_paint_ramp


static func make_toon_material(
	source: StandardMaterial3D,
	cutout: bool = false,
	snap_resolution: Vector2 = Vector2(320.0, 240.0),
	snap_strength: float = DEFAULT_PSX_SNAP_STRENGTH,
	affine_strength: float = DEFAULT_PSX_AFFINE_STRENGTH,
) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = TOON_CUTOUT if cutout else TOON
	ShaderMaterialFactory.apply_vehicle_base_contract(material, source)
	material.set_shader_parameter("rim_strength", 0.12)
	material.set_shader_parameter("edge_wobble", 0.28)
	material.set_shader_parameter("wobble_scale", 1.8)
	material.set_shader_parameter("wobble_anisotropy", Vector3(1.4, 3.0, 0.55))
	material.set_shader_parameter("wobble_in_world", false)
	material.set_shader_parameter("use_ramp", true)
	material.set_shader_parameter("ramp", _paint_ramp())
	material.set_shader_parameter("toon_blend", 1.0)
	material.set_shader_parameter("crisp_shadows", false)
	var mat_name := source.resource_name.to_lower()
	var spec_str := 0.26
	var spec_thresh := 0.88
	if mat_name.contains("glass") or mat_name.contains("window") or mat_name.contains("windshield") or mat_name.contains("chrome") or mat_name.contains("metal") or source.metallic > 0.45:
		spec_str = 0.44
		spec_thresh = 0.85
	elif mat_name.contains("matte") or mat_name.contains("plastic") or mat_name.contains("tire") or mat_name.contains("rubber") or source.roughness > 0.80:
		spec_str = 0.05
		spec_thresh = 0.92
	material.set_shader_parameter("paint_spec_strength", spec_str)
	material.set_shader_parameter("paint_spec_threshold", spec_thresh)
	if cutout:
		material.set_shader_parameter("alpha_cutoff", source.alpha_scissor_threshold)
	_apply_psx_params(material, snap_resolution, snap_strength, affine_strength)
	return material


func _collect_chassis_meshes() -> Array[Node]:
	var meshes: Array[Node] = find_children("*", "MeshInstance3D", true, false)
	var root_mesh := get_node(".") as MeshInstance3D
	if root_mesh != null:
		meshes.push_front(root_mesh)
	return meshes


func _collect_wheel_meshes() -> Array[Node]:
	var meshes: Array[Node] = []
	if include_vehicle_wheels:
		var parent := get_parent()
		if parent != null:
			for wheel_name in RallyEscortVehicle.WHEEL_PIVOT_NAMES:
				var wheel_node := parent.get_node_or_null(wheel_name)
				if wheel_node != null:
					meshes.append_array(wheel_node.find_children("*", "MeshInstance3D", true, false))
	return meshes


func _sample_mask_rg(img: Image, uv: Vector2) -> float:
	var w := img.get_width()
	var h := img.get_height()
	if w <= 0 or h <= 0:
		return 0.0
	var x := clampi(int(clampf(uv.x, 0.0, 1.0) * float(w - 1)), 0, w - 1)
	var y := clampi(int(clampf(uv.y, 0.0, 1.0) * float(h - 1)), 0, h - 1)
	var c := img.get_pixel(x, y)
	return maxf(c.r, c.g)


func _compute_chassis_glass_bounds(meshes: Array[Node]) -> Dictionary:
	# Compute exact 3D bounds of glass pixels (dedicated full surfaces OR masked shared-atlas surfaces).
	var g_min_y := INF
	var g_max_y := -INF
	var g_max_abs_x := 0.0
	var glass_ys := PackedFloat32Array()
	var has_exact_glass := false
	var mask_img: Image = null
	if not glass_full_surface and glass_reflection_mask != null:
		var src_img := glass_reflection_mask.get_image()
		if src_img != null:
			mask_img = src_img.duplicate() as Image
			if mask_img != null and mask_img.is_compressed():
				mask_img.decompress()
	if glass_full_surface or mask_img != null:
		for visual_node in meshes:
			var visual := visual_node as MeshInstance3D
			if visual == null or visual.mesh == null:
				continue
			for s in visual.mesh.get_surface_count():
				var mat := visual.get_active_material(s)
				if mat == null:
					continue
				if mat.resource_name != glass_reflection_material and not glass_reflection_materials.has(mat.resource_name):
					continue
				var arrays := visual.mesh.surface_get_arrays(s)
				if arrays.size() <= Mesh.ARRAY_VERTEX or not (arrays[Mesh.ARRAY_VERTEX] is PackedVector3Array):
					continue
				var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
				if glass_full_surface:
					for v in verts:
						g_min_y = minf(g_min_y, v.y)
						g_max_y = maxf(g_max_y, v.y)
						g_max_abs_x = maxf(g_max_abs_x, absf(v.x))
						glass_ys.append(v.y)
						has_exact_glass = true
				elif arrays.size() > Mesh.ARRAY_TEX_UV and arrays[Mesh.ARRAY_TEX_UV] is PackedVector2Array:
					var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
					if uvs.size() != verts.size():
						continue
					var has_idx: bool = arrays.size() > Mesh.ARRAY_INDEX and arrays[Mesh.ARRAY_INDEX] is PackedInt32Array and (arrays[Mesh.ARRAY_INDEX] as PackedInt32Array).size() >= 3
					var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if has_idx else PackedInt32Array()
					var tri_count: int = (indices.size() / 3) if has_idx else (verts.size() / 3)
					for t in tri_count:
						var i0: int = indices[t * 3] if has_idx else t * 3
						var i1: int = indices[t * 3 + 1] if has_idx else t * 3 + 1
						var i2: int = indices[t * 3 + 2] if has_idx else t * 3 + 2
						var p0 := verts[i0]
						var p1 := verts[i1]
						var p2 := verts[i2]
						var uv0 := uvs[i0]
						var uv1 := uvs[i1]
						var uv2 := uvs[i2]
						# Sample 4 interior barycentric points so shared body+glass quads only contribute actual glass coords.
						var sample_uvs := [
							(uv0 + uv1 + uv2) / 3.0,
							uv0 * 0.6 + uv1 * 0.2 + uv2 * 0.2,
							uv0 * 0.2 + uv1 * 0.6 + uv2 * 0.2,
							uv0 * 0.2 + uv1 * 0.2 + uv2 * 0.6,
						]
						var sample_pts := [
							(p0 + p1 + p2) / 3.0,
							p0 * 0.6 + p1 * 0.2 + p2 * 0.2,
							p0 * 0.2 + p1 * 0.6 + p2 * 0.2,
							p0 * 0.2 + p1 * 0.2 + p2 * 0.6,
						]
						for k in 4:
							if _sample_mask_rg(mask_img, sample_uvs[k]) > 0.25:
								var pt: Vector3 = sample_pts[k]
								g_min_y = minf(g_min_y, pt.y)
								g_max_y = maxf(g_max_y, pt.y)
								g_max_abs_x = maxf(g_max_abs_x, absf(pt.x))
								glass_ys.append(pt.y)
								has_exact_glass = true
	if has_exact_glass and (g_max_y - g_min_y) > 0.52:
		# Ignore stray low-Y outliers (e.g. taillight lenses accidentally assigned to the glass material).
		var filtered_min_y := g_max_y
		var cutoff_y := g_max_y - 0.50
		for y in glass_ys:
			if y >= cutoff_y:
				filtered_min_y = minf(filtered_min_y, y)
		if (g_max_y - filtered_min_y) > 0.12:
			g_min_y = filtered_min_y
	if has_exact_glass and (g_max_y - g_min_y) > 0.12:
		return {
			"y_range": Vector2(g_min_y + 0.02, g_max_y - 0.01),
			"cabin_half_width": clampf(g_max_abs_x * 0.92, 0.44, 0.80),
		}
	var has_bounds := false
	var min_x := INF
	var max_x := -INF
	var max_y := -INF
	for visual_node in meshes:
		var visual := visual_node as MeshInstance3D
		if visual == null or visual.mesh == null:
			continue
		var aabb := visual.mesh.get_aabb()
		if aabb.size.length_squared() < 1e-6:
			continue
		has_bounds = true
		min_x = minf(min_x, aabb.position.x)
		max_x = maxf(max_x, aabb.end.x)
		max_y = maxf(max_y, aabb.end.y)
	if not has_bounds:
		return {"y_range": Vector2(0.86, 1.26), "cabin_half_width": 0.60}
	var roof_y := max_y
	var win_top := roof_y - 0.03
	var win_bot := maxf(roof_y - 0.46, 0.45)
	var body_half_w := 0.5 * (max_x - min_x)
	var cabin_half_w := clampf(body_half_w * 0.72, 0.44, 0.78)
	return {"y_range": Vector2(win_bot, win_top), "cabin_half_width": cabin_half_w}


func _convert_mesh_group(meshes: Array[Node], is_wheel: bool, converted: Dictionary) -> void:
	var glass_bounds := _compute_chassis_glass_bounds(meshes) if not is_wheel else {}
	var snap_strength := 0.0 if is_wheel else psx_snap_strength
	var affine_strength := 0.0 if is_wheel else psx_affine_strength
	for visual_node in meshes:
		var visual := visual_node as MeshInstance3D
		if visual == null or visual.mesh == null:
			continue
		for surface in visual.mesh.get_surface_count():
			var source := visual.get_active_material(surface) as StandardMaterial3D
			if source == null or source.emission_enabled \
					or source.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED:
				continue
			var cutout := source.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
			if not cutout and source.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
				continue
			var cache_key := "%d:%s" % [source.get_instance_id(), "w" if is_wheel else "c"]
			if not converted.has(cache_key):
				var surface_material := (
					make_gt2_vehicle_material(source, cutout, psx_snap_resolution, snap_strength, affine_strength)
					if gt2_vehicle_shading
					else make_toon_material(source, cutout, psx_snap_resolution, snap_strength, affine_strength)
				)
				if not is_wheel and not gt2_vehicle_shading and banded_paint_mask != null \
						and banded_paint_materials.has(source.resource_name):
					surface_material.set_shader_parameter("use_banded_body_paint", true)
					surface_material.set_shader_parameter("body_paint_mask", banded_paint_mask)
					surface_material.set_shader_parameter("body_paint_downward_normal", banded_paint_downward_normal)
					surface_material.set_shader_parameter("body_paint_height_range", banded_paint_height_range)
					surface_material.set_shader_parameter("body_paint_end_drop", banded_paint_end_drop)
					# Several atlases also carry trim and separate glazing materials.
					if source.resource_name not in ["Escort_Cristales_y_Juntas", "Fiat131_Cristales_y_Juntas",
							"Stratos_Glazing_And_Seals", "Stratos_FBX_Details_PSX"]:
						surface_material.set_shader_parameter("paint_env_map", _gt2_env_map())
						surface_material.set_shader_parameter("enable_body_reflection", true)
				var is_glass_target := (
					source.resource_name == glass_reflection_material
					or glass_reflection_materials.has(source.resource_name)
				)
				if not is_wheel and not gt2_vehicle_shading and is_glass_target \
						and (glass_full_surface or glass_reflection_mask != null):
					surface_material.set_shader_parameter("use_glass_reflection", true)
					surface_material.set_shader_parameter("glass_full_surface", glass_full_surface)
					surface_material.set_shader_parameter("glass_window_y_range", glass_bounds.get("y_range", Vector2(0.86, 1.26)))
					surface_material.set_shader_parameter("glass_cabin_half_width", float(glass_bounds.get("cabin_half_width", 0.60)))
					if glass_reflection_mask != null:
						surface_material.set_shader_parameter("glass_reflection_mask", glass_reflection_mask)
				if not is_wheel and not gt2_vehicle_shading and not louver_material.is_empty() \
						and source.resource_name == louver_material:
					surface_material.shader = LOUVER
					var vehicle_id := ""
					if owner != null and not owner.scene_file_path.is_empty():
						vehicle_id = owner.scene_file_path.get_file().get_basename()
					var vis_cfg := ShaderPresetResolver.load_vehicle_visuals(vehicle_id) if not vehicle_id.is_empty() else {}
					if vis_cfg.has("louver") and vis_cfg["louver"] is Dictionary:
						ShaderMaterialFactory.apply_params(surface_material, vis_cfg["louver"], "vehicle.louver")
				surface_material.resource_name = source.resource_name
				surface_material.set_meta("source_material_name", source.resource_name)
				surface_material.set_meta("original_albedo_texture", source.albedo_texture)
				if is_wheel and not gt2_vehicle_shading:
					# Ruta ligera para las 4 ruedas: sin ruido 3D, sin rim ni especular de carrocería.
					surface_material.set_shader_parameter("edge_wobble", 0.0)
					surface_material.set_shader_parameter("rim_strength", 0.0)
					surface_material.set_shader_parameter("paint_spec_strength", 0.0)
					if wheel_livery_mask != null and source.resource_name == wheel_livery_material:
						surface_material.set_shader_parameter("wheel_livery_mask", wheel_livery_mask)
						_wheel_livery_surfaces.append(surface_material)
				if pixel_albedo and (not is_wheel or pixel_albedo_wheels) and source.albedo_texture != null:
					surface_material.set_shader_parameter("use_pixel_albedo", true)
					surface_material.set_shader_parameter("pixel_albedo", source.albedo_texture)
				converted[cache_key] = surface_material
				if not is_wheel:
					var key_name := source.resource_name
					if not _converted_by_source_name.has(key_name):
						_converted_by_source_name[key_name] = []
					(_converted_by_source_name[key_name] as Array).append(surface_material)
			visual.set_surface_override_material(surface, converted[cache_key])


func _ready() -> void:
	var converted := {}
	_converted_by_source_name.clear()
	_wheel_livery_surfaces.clear()
	_convert_mesh_group(_collect_chassis_meshes(), false, converted)
	_convert_mesh_group(_collect_wheel_meshes(), true, converted)
	_ready_completed = true
	if not _pending_livery_params.is_empty():
		apply_livery_parameters(_pending_livery_params)
	elif not _wheel_livery_surfaces.is_empty() or banded_paint_mask == null:
		var car_key := VehicleLiveryScript.resolve_car_key_from_vehicle(get_parent())
		var params := VehicleLiveryScript.build_shader_params(
			car_key, VehicleLiveryScript.default_livery_for(car_key))
		if _wheel_livery_surfaces.is_empty():
			# Bind the paint mask without recoloring the original atlas.
			params["enabled"] = false
		apply_livery_parameters(params)


func apply_livery_parameters(params: Dictionary) -> int:
	_pending_livery_params = params.duplicate(true)
	if not _ready_completed:
		return 0
	var target_names: Array = params.get("materials", [])
	var enabled: bool = bool(params.get("enabled", false))
	var wheel_color := Color.from_string(str(params.get("hex", "")), Color.WHITE)
	for wheel in _wheel_livery_surfaces:
		wheel.set_shader_parameter("use_wheel_livery", enabled)
		wheel.set_shader_parameter("wheel_livery_color", wheel_color)
	var target_mats: Array = []
	for mat_name_var in _converted_by_source_name:
		var mat_name := str(mat_name_var)
		var is_target := false
		if target_names.is_empty():
			is_target = true
		else:
			for wanted in target_names:
				if str(wanted) == mat_name:
					is_target = true
					break
		var mats: Array = _converted_by_source_name[mat_name_var]
		for m in mats:
			var sm := m as ShaderMaterial
			if sm == null:
				continue
			if not gt2_vehicle_shading and banded_paint_mask == null and not target_names.is_empty() and is_target:
				var paint_data := params.get("data_map") as Texture2D
				if paint_data != null:
					sm.set_shader_parameter("paint_env_map", _gt2_env_map())
					sm.set_shader_parameter("paint_env_mask", paint_data)
					sm.set_shader_parameter("paint_env_mask_threshold", 0.30)
					sm.set_shader_parameter("enable_body_reflection", true)
			if not is_target or not enabled:
				# A deferred bake must not overwrite the restored source texture.
				sm.set_meta("livery_request_id", -1)
				sm.set_meta("livery_enabled", false)
				if sm.has_meta("original_albedo_texture"):
					var orig := sm.get_meta("original_albedo_texture") as Texture2D
					if orig != null:
						if bool(sm.get_shader_parameter("use_pixel_albedo")):
							sm.set_shader_parameter("pixel_albedo", orig)
						else:
							sm.set_shader_parameter("albedo_tex", orig)
				continue
			target_mats.append(sm)
	if enabled and not target_mats.is_empty():
		VehicleLiveryScript.bake_and_apply(get_tree(), target_mats, params)
	return target_mats.size()
