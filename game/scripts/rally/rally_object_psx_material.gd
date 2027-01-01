extends RefCounted

const _ShaderRegistry := preload("res://scripts/shaders/shader_registry.gd")

const SURFACE := preload("res://shaders/props/psx_object_opaque.gdshader")
const SURFACE_2SIDED := preload("res://shaders/props/psx_object_opaque_2sided.gdshader")
const SURFACE_NO_FOG := preload("res://shaders/props/psx_object_opaque_nofog.gdshader")
const SURFACE_CUTOUT := preload("res://shaders/props/psx_object_cutout.gdshader")
const SURFACE_ALPHA := preload("res://shaders/props/psx_object_alpha.gdshader")
const SURFACE_ALPHA_NO_FOG := preload("res://shaders/props/psx_object_alpha_nofog.gdshader")
const DEFAULT_PSX_SNAP_RESOLUTION := Vector2(320.0, 240.0)
const DEFAULT_PSX_SNAP_STRENGTH := 0.40
const DEFAULT_PSX_AFFINE_STRENGTH := 0.45


static func apply_verge_projection(material: ShaderMaterial) -> void:
	material.set_shader_parameter("psx_snap_resolution", DEFAULT_PSX_SNAP_RESOLUTION)
	material.set_shader_parameter("psx_snap_strength", 0.55)
	material.set_shader_parameter("psx_affine_strength", 0.55)


static func from_standard(source: Material, shader_override: Shader = null) -> Material:
	if not source is StandardMaterial3D:
		return source
	var base := source as StandardMaterial3D
	var material := ShaderMaterial.new()
	match base.transparency:
		BaseMaterial3D.TRANSPARENCY_DISABLED:
			if base.cull_mode == BaseMaterial3D.CULL_DISABLED:
				material.shader = SURFACE_2SIDED
			else:
				material.shader = SURFACE_NO_FOG if base.disable_fog else SURFACE
		BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR:
			material.shader = SURFACE_CUTOUT
		BaseMaterial3D.TRANSPARENCY_ALPHA:
			if base.blend_mode != BaseMaterial3D.BLEND_MODE_MIX:
				return source
			material.shader = SURFACE_ALPHA_NO_FOG if base.disable_fog else SURFACE_ALPHA
		_:
			return source
	if shader_override != null:
		material.shader = shader_override
	material.resource_name = source.resource_name
	material.next_pass = source.next_pass
	material.set_shader_parameter("psx_snap_resolution", DEFAULT_PSX_SNAP_RESOLUTION)
	material.set_shader_parameter("psx_snap_strength", DEFAULT_PSX_SNAP_STRENGTH)
	material.set_shader_parameter("psx_affine_strength", DEFAULT_PSX_AFFINE_STRENGTH)
	material.set_shader_parameter("tint", base.albedo_color)
	material.set_shader_parameter("billboard_y", base.billboard_mode == BaseMaterial3D.BILLBOARD_FIXED_Y)
	material.set_shader_parameter("use_vertex_color", base.vertex_color_use_as_albedo)
	material.set_shader_parameter("vertex_color_srgb", base.vertex_color_is_srgb)
	material.set_shader_parameter("roughness_value", base.roughness)
	material.set_shader_parameter("metallic_value", base.metallic)
	material.set_shader_parameter("specular_value", 0.0 if base.specular_mode == BaseMaterial3D.SPECULAR_DISABLED else base.metallic_specular)
	material.set_shader_parameter("unshaded_surface", base.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED)
	material.set_shader_parameter("emission_tint", base.emission)
	material.set_shader_parameter("emission_strength", base.emission_energy_multiplier if base.emission_enabled else 0.0)
	if base.backlight_enabled:
		material.set_shader_parameter("backlight_tint", base.backlight)
	if base.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR:
		material.set_shader_parameter("alpha_cutoff", base.alpha_scissor_threshold)
	if base.albedo_texture != null:
		var repeat := base.get_flag(BaseMaterial3D.FLAG_USE_TEXTURE_REPEAT)
		var sampler := "texture_nearest" if repeat else "texture_nearest_clamped"
		material.set_shader_parameter(sampler, base.albedo_texture)
		material.set_shader_parameter("use_texture", true)
		material.set_shader_parameter("repeat_texture", repeat)
		material.set_shader_parameter("uv_scale", Vector2(base.uv1_scale.x, base.uv1_scale.y))
		material.set_shader_parameter("uv_offset", Vector2(base.uv1_offset.x, base.uv1_offset.y))
	return material


static func is_guardrail(name: String) -> bool:
	var key := name.to_lower().get_slice(".", 0)
	return key in ["arm_1a", "arm_1b", "arm_1a_reverse"] or "guardrail" in key or "guardarrail" in key or "guard_rail" in key


static func apply_tree(node: Node, materials: Dictionary, stable_projection: bool = false) -> void:
	if node is MeshInstance3D and node.mesh != null:
		var rail := is_guardrail(node.name)
		if node.material_override != null:
			node.material_override = cached(node.material_override, materials, stable_projection, rail)
		else:
			for i in node.mesh.get_surface_count():
				var source: Material = node.get_active_material(i)
				if source != null:
					var material := cached(source, materials, stable_projection, rail)
					if material != source:
						node.set_surface_override_material(i, material)
	for child in node.get_children():
		apply_tree(child, materials, stable_projection)


static func cached(source: Material, materials: Dictionary, stable_projection: bool = false, rail: bool = false) -> Material:
	if not source is StandardMaterial3D:
		return source
	rail = rail or is_guardrail(source.resource_name)
	var key: Array = [source, stable_projection, rail]
	if not materials.has(key):
		var material := from_standard(source)
		if (stable_projection or rail) and material is ShaderMaterial:
			material.set_shader_parameter("psx_snap_strength", 0.0)
			if stable_projection:
				material.set_shader_parameter("psx_affine_strength", 0.0)
		materials[key] = material
	return materials[key]
