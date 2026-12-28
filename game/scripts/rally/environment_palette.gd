extends RefCounted

const PATH := "res://data/rally/environment_palettes.json"
const OVERRIDE := "RALLY_ENV_PALETTE"

const Presets := preload("res://scripts/shaders/shader_preset_resolver.gd")
const TINTS := ["grass_tint", "bush_tint", "rock_tint", "distance_tint"]

# OKLab linear sRGB -> LMS matrix, stored by columns.
const RGB_TO_LMS := Basis(
	Vector3(0.4122214708, 0.2119034982, 0.0883024619),
	Vector3(0.5363325363, 0.6806995451, 0.2817188376),
	Vector3(0.0514459929, 0.1073969566, 0.6299787005)
)


static func _lms_root(color: Color) -> Vector3:
	var linear := color.srgb_to_linear()
	var v := RGB_TO_LMS * Vector3(linear.r, linear.g, linear.b)
	return Vector3(pow(v.x, 1.0 / 3.0), pow(v.y, 1.0 / 3.0), pow(v.z, 1.0 / 3.0))


static func mix_oklab(a: Color, b: Color, weight: float) -> Color:
	if weight <= 0.0:
		return a
	if weight >= 1.0:
		return b
	# The final LMS-root -> Lab matrix is linear, so it cancels with its
	# inverse across a lerp. Keep full precision until the shader receives RGB.
	var v := _lms_root(a).lerp(_lms_root(b), weight)
	var rgb := RGB_TO_LMS.inverse() * (v * v * v)
	return Color(rgb.x, rgb.y, rgb.z).linear_to_srgb().clamp()


static func blend_profiles(base: Dictionary, target: Dictionary, weight: float, environment: String) -> Dictionary:
	if weight <= 0.0:
		return base
	if weight >= 1.0:
		return target
	var defaults: Dictionary = Presets.resolve_preset(environment, false).get("params", {})
	var first: Dictionary = base.get("terrain", {})
	var second: Dictionary = target.get("terrain", {})
	var keys := first.duplicate()
	keys.merge(second)
	var tones := {}
	for key in keys:
		var fallback: Variant = defaults.get(key)
		var a: Variant = first.get(key, fallback)
		var b: Variant = second.get(key, fallback)
		if a == null or b == null:
			push_warning("Missing biome color: " + str(key))
			continue
		tones[key] = mix_oklab(Color.html(a), Color.html(b), weight)
	var result := {"terrain": tones}
	for key in TINTS:
		if base.has(key) or target.has(key):
			result[key] = mix_oklab(tint(base, key), tint(target, key), weight)
	return result


static func resolve(stage: String, environment: String, rally: String) -> Dictionary:
	var config: Variant = JSON.parse_string(FileAccess.get_file_as_string(PATH))
	if not config is Dictionary:
		push_warning("Invalid environment palettes, keeping original")
		return {}
	var selected := OS.get_environment(OVERRIDE).strip_edges()
	if selected.is_empty():
		selected = config.stages.get(stage, config.environments.get(environment, config.rallies.get(rally, "original")))
	var profile: Variant = config.profiles.get(selected)
	if not profile is Dictionary:
		push_warning("Unknown environment palette %s, keeping original" % selected)
		return {}
	print("ENV_PALETTE stage=", stage, " profile=", selected)
	if not profile.has("blend"):
		return profile
	var base: Variant = config.profiles.get(profile.get("base", "original"))
	var target: Variant = config.profiles.get(profile.get("target", ""))
	var weight: Variant = profile.blend
	if not base is Dictionary or not target is Dictionary or base.has("blend") or target.has("blend") or not (weight is float or weight is int):
		push_warning("Invalid blend profile %s, keeping original" % selected)
		return {}
	return blend_profiles(base, target, weight, environment)


static func tint(profile: Dictionary, key: String) -> Color:
	var value: Variant = profile.get(key, Color.WHITE)
	return value if value is Color else Color.from_string(value, Color.WHITE)


static func apply_terrain(material: ShaderMaterial, profile: Dictionary, regional: bool) -> void:
	var tones: Dictionary = profile.get("terrain", {})
	for key in tones:
		material.set_shader_parameter(key, tint(tones, key))
	if profile.has("rock_tint"):
		material.set_shader_parameter("environment_rock_tint", tint(profile, "rock_tint"))
	if regional and profile.has("distance_tint"):
		material.set_shader_parameter("environment_distance_tint", tint(profile, "distance_tint"))
