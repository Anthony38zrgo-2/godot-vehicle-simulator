extends Node3D
class_name RallyVisualSectorStream
## Streams pre-cut terrain meshes while the stage's simulation stays resident.

const CDI_CORRIDOR_STAGES := {
	"cdi_stage1": "ss01", "cdi_stage2": "ss02",
	"cdi_stage3": "ss03", "cdi_stage4": "ss04",
}
const LOAD_RADIUS_M := 450.0
const RELEASE_RADIUS_M := 690.0
const RIDGE_LOAD_M := 1300.0
const RIDGE_RELEASE_M := 1500.0
const RIDGE_HEIGHT_M := 30.0
const RIDGE_LIMIT := 8
const RIDGE_REFRESH_S := 0.20
const START_RADIUS_M := 150.0
const LOOK_AHEAD_S := 3.0
const MAX_REQUESTS := 2
const SECTOR_FRAME_BUDGET_US := 800
const CDI_TERRAIN := preload("res://shaders/terrain/terrain_near_blend.gdshader")
const CDI_BACKDROP := preload("res://shaders/terrain/terrain_mid_backdrop.gdshader")
const CDI_REGIONAL := preload("res://shaders/terrain/terrain_far_regional.gdshader")
const CDI_REGIONAL_LIT := preload("res://shaders/terrain/terrain_far_regional_lit.gdshader")
const CDI_ASPHALT := preload("res://shaders/terrain/road_asphalt.gdshader")
const TERRAIN_CONTINUITY_VARIANTS := ["ref", "a", "ab"]
const SURFACE_PSX_SNAP_RESOLUTION := Vector2(320.0, 240.0)
const SURFACE_PSX_SNAP_STRENGTH := 0.25
const SURFACE_PSX_AFFINE_STRENGTH := 0.45
const REGIONAL_PSX_SNAP_STRENGTH := 0.40
const REGIONAL_PSX_AFFINE_STRENGTH := 0.45
const ShaderEnvironmentBus := preload("res://scripts/shaders/shader_environment_bus.gd")
const ShaderPresetResolver := preload("res://scripts/shaders/shader_preset_resolver.gd")
const ShaderMaterialFactory := preload("res://scripts/shaders/shader_material_factory.gd")
const CDI_ASPHALT_TEXTURES := "res://assets/rally/CDI/asfalto_estepa/"
const ASPHALT_LAYERS := [
	"j_tm1", "j_tm6", "j_tml1", "j_tml2", "j_tml3", "j_tml4", "j_tml5", "j_tml6",
	"j_tm1_nieve_parches", "j_tm1_nieve_roderas",
]
const CDI_TEXTURES := "res://assets/rally/cdi_stage1/puna_seca/"
const CDI_LAYERS := [
	"carretera", "carretera_compacta", "carretera_fina", "carretera_gruesa",
	"pasto_denso", "pasto_denso_02", "pasto_denso_03",
	"pasto_ralo", "pasto_ralo_02", "pasto_ralo_03", "pasto_oliva_local",
	"cuneta", "cuneta_02", "corte_tierra_rojiza",
	"talud", "talud_02", "talud_03", "pedregal", "pedregal_02",
]

var _vehicle: RigidBody3D
var _sectors: Array[Dictionary] = []
var _corridor_id := ""
var _slope_normals: Dictionary = {}
var _ridge_timer := 0.0
var _ridge_paths := {}
var _corridor_tiles: Dictionary[String, Node3D] = {}
var _pending := {}
var _preparing := {}
var _active := {}
var _retiring: Array[Node3D] = []
var _failed := {}
var _content := {}
var _prepared_objects := {}
var _sector_generation: int = 0
var _material_adjuster: RallyStageVisualMaterialAdjuster = null
var sector_frame_budget_us: int = SECTOR_FRAME_BUDGET_US
var _in_initial_configure: bool = false
var _sector_dir := ""
var _cell_m := 256.0
var terrain_palette: Texture2DArray
var use_cdi_gravel_road := true
var road_wetness: RallyTerrainWetness
var _asphalt_material: ShaderMaterial
var _context_asphalt_material: ShaderMaterial
var _ticlio_snow_textures: Texture2DArray
var _ticlio_snow_coverage: Texture2D
var _ticlio_snow_pixels: Image
var _guardrail_materials := {}
const ObjectMaterial := preload("res://scripts/rally/rally_object_psx_material.gd")
var _object_materials := {}
var sky_node: Node = null
var _grass_gis: Texture2D
var _grass_gis_pixels: Image
var _grass_gis_bounds: Vector4
var _road_distance_mask: ImageTexture
var _road_distance_wide_mask: ImageTexture
var _road_distance_wide_bounds: Vector4 = Vector4.ZERO
var _road_distance_wide_max_m: float = 1500.0
var _stage_name: String = ""
## SS04-only continuity pilot switch: "auto" (default "ab" on SS04), "ref", "a", or "ab".
@export_enum("auto", "ref", "a", "ab") var terrain_continuity_variant: String = "auto"
var _rock_proximity_mask: ImageTexture
var _rock_proximity_bounds: Vector4 = Vector4.ZERO
var _painted_tuft_atlas: Texture2D
var _terrain_materials := {}
var _ticlio_drainage_material: ShaderMaterial
var _drainage_normals: Dictionary = {}
var _procedural_surface_enabled: bool = false
var _surface_field_image: Image
var _surface_field_texture: ImageTexture
var _surface_field_revision: int = -1
var _last_procedural_packet: Dictionary = {}
var use_rust_backend: bool = true
var _rust_gis: RefCounted = null
var ichu_color_seed := Vector2.ZERO
const EnvironmentPalette := preload("res://scripts/rally/environment_palette.gd")
var environment_palette: Dictionary = {}

var ichu_biome_preset := "terrain.biome.andean_puna"
var prediction_velocity_override_enabled: bool = false
var prediction_velocity_override: Vector3 = Vector3.ZERO
var perf_telemetry_enabled: bool = false
var _perf_frame: Dictionary = {}


func environment_tint(key: String) -> Color:
	return EnvironmentPalette.tint(environment_palette, key)


func load_cdi_palette(stage_dir: String, rally_id := "") -> bool:
	var stage_name := stage_dir.get_file()
	_stage_name = stage_name
	if ichu_color_seed == Vector2.ZERO and not stage_name.is_empty():
		var h := hash(stage_name + "_ichu")
		ichu_color_seed = Vector2(float(h & 0x3FF) * 0.73, float((h >> 10) & 0x3FF) * 0.73)
	if stage_name == "cdi_stage4":
		ichu_biome_preset = "terrain.biome.ticlio_winter"
	if rally_id.is_empty():
		rally_id = stage_name.get_slice("_stage", 0) + "_rally"
	environment_palette = EnvironmentPalette.resolve(stage_name, ichu_biome_preset, rally_id)
	var mask_dir := stage_dir.path_join("puna_seca")
	_load_road_distance_wide_mask(mask_dir)
	_grass_gis = load(mask_dir.path_join("pastizal_gis.png")) as Texture2D
	var bounds: Variant = JSON.parse_string(FileAccess.get_file_as_string(mask_dir.path_join("pastizal_gis.json")))
	if _grass_gis == null or not bounds is Array or bounds.size() != 4 or bounds[2] <= 0 or bounds[3] <= 0:
		return false
	_grass_gis_pixels = _grass_gis.get_image()
	if _grass_gis_pixels == null or (_grass_gis_pixels.is_compressed() and _grass_gis_pixels.decompress() != OK):
		return false
	_grass_gis_bounds = Vector4(bounds[0], bounds[1], bounds[2], bounds[3])
	var sampler := _ensure_rust_gis()
	if sampler != null:
		var rgba_grass := _to_rgba8_image(_grass_gis_pixels)
		sampler.call("set_grass_gis", rgba_grass.get_width(), rgba_grass.get_height(), rgba_grass.get_data(), _grass_gis_bounds)
		if _ticlio_snow_pixels != null:
			var rgba_snow := _to_rgba8_image(_ticlio_snow_pixels)
			sampler.call("set_snow_coverage", rgba_snow.get_width(), rgba_snow.get_height(), rgba_snow.get_data(), _grass_gis_bounds)
	var layers: Array[Image] = []
	for layer in CDI_LAYERS:
		var texture := load(CDI_TEXTURES + layer + ".png") as Texture2D
		if texture == null:
			return false
		var pixels := texture.get_image()
		if pixels.is_compressed() and pixels.decompress() != OK:
			return false
		pixels.clear_mipmaps()
		pixels.convert(Image.FORMAT_RGBA8)
		if pixels.get_size() != Vector2i(128, 128):
			pixels.resize(128, 128, Image.INTERPOLATE_NEAREST)
		pixels.generate_mipmaps()
		layers.append(pixels)
	var palette := Texture2DArray.new()
	if palette.create_from_images(layers) != OK:
		return false
	terrain_palette = palette
	return true


func active_terrain_continuity_variant() -> String:
	if _stage_name != "cdi_stage4":
		return "ref"
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--ss04-terrain-variant="):
			var cli_variant := arg.trim_prefix("--ss04-terrain-variant=").strip_edges().to_lower()
			if TERRAIN_CONTINUITY_VARIANTS.has(cli_variant):
				return cli_variant
	var configured := terrain_continuity_variant.strip_edges().to_lower()
	if TERRAIN_CONTINUITY_VARIANTS.has(configured):
		return configured
	return "ab"


func _load_road_distance_wide_mask(mask_dir: String) -> void:
	_road_distance_wide_mask = null
	_road_distance_wide_bounds = Vector4.ZERO
	_road_distance_wide_max_m = 1500.0
	var meta_path := mask_dir.path_join("road_distance_wide.json")
	var raw_path := mask_dir.path_join("road_distance_wide.f16")
	if not FileAccess.file_exists(meta_path) or not FileAccess.file_exists(raw_path):
		return
	var meta: Variant = JSON.parse_string(FileAccess.get_file_as_string(meta_path))
	if not meta is Dictionary:
		return
	var bounds: Variant = meta.get("bounds")
	var width := int(meta.get("width", 0))
	var height := int(meta.get("height", 0))
	var max_dist := float(meta.get("max_dist_m", 1500.0))
	if not bounds is Array or bounds.size() != 4 or width <= 0 or height <= 0 or max_dist <= 0.0:
		return
	var raw := FileAccess.get_file_as_bytes(raw_path)
	if raw.size() != width * height * 2:
		return
	var img := Image.create_from_data(width, height, false, Image.FORMAT_RH, raw)
	if img == null or img.is_empty():
		return
	_road_distance_wide_mask = ImageTexture.create_from_image(img)
	_road_distance_wide_bounds = Vector4(float(bounds[0]), float(bounds[1]), float(bounds[2]), float(bounds[3]))
	_road_distance_wide_max_m = max_dist


## Builds an R8 distance-to-road texture aligned with _grass_gis_bounds (1 byte = 1 m, max 255 m)
## so near terrain, mid backdrop, and far regional DEM share an identical world-space transition.
func build_road_distance_mask(route: Array[Vector3]) -> void:
	if route.size() < 2 or _grass_gis_bounds.z <= 0.0 or _grass_gis_bounds.w <= 0.0:
		return
	const GRID_W := 192
	const GRID_H := 192
	const MAX_DIST_M := 255.0
	var min_x := _grass_gis_bounds.x
	var min_z := _grass_gis_bounds.y
	var size_x := _grass_gis_bounds.z
	var size_z := _grass_gis_bounds.w
	var dx_m := size_x / float(GRID_W)
	var dz_m := size_z / float(GRID_H)
	var diag_m := sqrt(dx_m * dx_m + dz_m * dz_m)
	var total := GRID_W * GRID_H
	var dist := PackedFloat32Array()
	dist.resize(total)
	dist.fill(MAX_DIST_M)

	var sample_step := maxf(minf(dx_m, dz_m) * 0.45, 2.0)
	for i in range(route.size() - 1):
		var a := route[i]
		var b := route[i + 1]
		var seg_dx := b.x - a.x
		var seg_dz := b.z - a.z
		var seg_len := sqrt(seg_dx * seg_dx + seg_dz * seg_dz)
		var steps := maxi(1, int(ceil(seg_len / sample_step)))
		for s in range(steps + 1):
			var t := float(s) / float(steps)
			var wx := a.x + seg_dx * t
			var wz := a.z + seg_dz * t
			var fx := ((wx - min_x) / size_x) * float(GRID_W) - 0.5
			var fz := ((wz - min_z) / size_z) * float(GRID_H) - 0.5
			var cx := clampi(roundi(fx), 0, GRID_W - 1)
			var cz := clampi(roundi(fz), 0, GRID_H - 1)
			var y0 := maxi(0, cz - 1)
			var y1 := mini(GRID_H - 1, cz + 1)
			var x0 := maxi(0, cx - 1)
			var x1 := mini(GRID_W - 1, cx + 1)
			for gy in range(y0, y1 + 1):
				var world_gy := min_z + (float(gy) + 0.5) * dz_m
				var dz := world_gy - wz
				var row := gy * GRID_W
				for gx in range(x0, x1 + 1):
					var world_gx := min_x + (float(gx) + 0.5) * dx_m
					var dx := world_gx - wx
					var d := sqrt(dx * dx + dz * dz)
					var idx := row + gx
					if d < dist[idx]:
						dist[idx] = d

	# Two-pass metric chamfer distance transform (O(W * H)).
	for y in range(GRID_H):
		var row := y * GRID_W
		var prev_row := row - GRID_W
		for x in range(GRID_W):
			var idx := row + x
			var best := dist[idx]
			if x > 0:
				best = minf(best, dist[idx - 1] + dx_m)
			if y > 0:
				best = minf(best, dist[prev_row + x] + dz_m)
				if x > 0:
					best = minf(best, dist[prev_row + x - 1] + diag_m)
				if x + 1 < GRID_W:
					best = minf(best, dist[prev_row + x + 1] + diag_m)
			dist[idx] = best

	for y in range(GRID_H - 1, -1, -1):
		var row := y * GRID_W
		var next_row := row + GRID_W
		for x in range(GRID_W - 1, -1, -1):
			var idx := row + x
			var best := dist[idx]
			if x + 1 < GRID_W:
				best = minf(best, dist[idx + 1] + dx_m)
			if y + 1 < GRID_H:
				best = minf(best, dist[next_row + x] + dz_m)
				if x + 1 < GRID_W:
					best = minf(best, dist[next_row + x + 1] + diag_m)
				if x > 0:
					best = minf(best, dist[next_row + x - 1] + diag_m)
			dist[idx] = best

	var bytes := PackedByteArray()
	bytes.resize(total)
	for i in range(total):
		bytes[i] = clampi(roundi(dist[i]), 0, 255)
	var img := Image.create_from_data(GRID_W, GRID_H, false, Image.FORMAT_R8, bytes)
	_road_distance_mask = ImageTexture.create_from_image(img)
	for mode_key in _terrain_materials:
		if int(mode_key) != 2:
			var mat := _terrain_materials[mode_key] as ShaderMaterial
			if mat != null:
				mat.set_shader_parameter("road_distance_mask", _road_distance_mask)
				mat.set_shader_parameter("road_distance_mask_enabled", true)


## Builds an R8 asymmetric rock-proximity mask aligned with the stage's placed rocks
## so near-grass painted ichu tufts appear only in organic patterns hugging rocks.
func build_rock_proximity_mask(
	rock_points: Array[Vector3],
	rock_sizes: PackedFloat32Array,
	stage_seed: int = 0
) -> void:
	if rock_points.is_empty():
		return
	const GRID_W := 1024
	const GRID_H := 1024
	const PAD_M := 18.0
	var min_x := INF
	var max_x := -INF
	var min_z := INF
	var max_z := -INF
	for pt in rock_points:
		min_x = minf(min_x, pt.x)
		max_x = maxf(max_x, pt.x)
		min_z = minf(min_z, pt.z)
		max_z = maxf(max_z, pt.z)
	min_x -= PAD_M
	min_z -= PAD_M
	var size_x := maxf((max_x + PAD_M) - min_x, 32.0)
	var size_z := maxf((max_z + PAD_M) - min_z, 32.0)
	var dx_m := size_x / float(GRID_W)
	var dz_m := size_z / float(GRID_H)
	var bytes := PackedByteArray()
	bytes.resize(GRID_W * GRID_H)
	bytes.fill(0)

	var rng := RandomNumberGenerator.new()
	rng.seed = stage_seed + 9187
	for i in range(rock_points.size()):
		var pt := rock_points[i]
		var r_size := rock_sizes[i] if i < rock_sizes.size() else 1.2
		var base_r := clampf(r_size * 1.45 + 2.4, 2.8, 7.2)
		var ang := rng.randf() * TAU
		var ca := cos(ang)
		var sa := sin(ang)
		var elong := rng.randf_range(1.25, 1.85)
		var shift := base_r * rng.randf_range(0.28, 0.52)
		# Primary asymmetric lobe hugging one side of the rock.
		_splat_rock_lobe(
			bytes, GRID_W, GRID_H, min_x, min_z, dx_m, dz_m,
			pt.x + ca * shift, pt.z + sa * shift, base_r, elong, ca, sa
		)
		# Secondary smaller off-axis lobe on ~60% of rocks for irregular silhouettes.
		if rng.randf() < 0.60:
			var ang2 := ang + rng.randf_range(0.75, 1.95) * (-1.0 if rng.randf() < 0.5 else 1.0)
			var ca2 := cos(ang2)
			var sa2 := sin(ang2)
			var r2 := base_r * rng.randf_range(0.48, 0.72)
			var shift2 := base_r * rng.randf_range(0.22, 0.45)
			_splat_rock_lobe(
				bytes, GRID_W, GRID_H, min_x, min_z, dx_m, dz_m,
				pt.x + ca2 * shift2, pt.z + sa2 * shift2, r2, rng.randf_range(1.1, 1.6), ca2, sa2
			)

	var img := Image.create_from_data(GRID_W, GRID_H, false, Image.FORMAT_R8, bytes)
	_rock_proximity_mask = ImageTexture.create_from_image(img)
	_rock_proximity_bounds = Vector4(min_x, min_z, size_x, size_z)
	for mode_key in _terrain_materials:
		var mk := int(mode_key)
		if mk == 0 or mk == 1 or mk == 11:
			var mat := _terrain_materials[mode_key] as ShaderMaterial
			if mat != null:
				mat.set_shader_parameter("rock_proximity_mask", _rock_proximity_mask)
				mat.set_shader_parameter("rock_proximity_bounds", _rock_proximity_bounds)
				mat.set_shader_parameter("rock_proximity_mask_enabled", true)


func _splat_rock_lobe(
	bytes: PackedByteArray,
	grid_w: int,
	grid_h: int,
	min_x: float,
	min_z: float,
	dx_m: float,
	dz_m: float,
	cx: float,
	cz: float,
	radius_m: float,
	elong: float,
	ca: float,
	sa: float
) -> void:
	var max_r := radius_m * elong
	var gx0 := clampi(int(floor((cx - max_r - min_x) / dx_m)), 0, grid_w - 1)
	var gx1 := clampi(int(ceil((cx + max_r - min_x) / dx_m)), 0, grid_w - 1)
	var gz0 := clampi(int(floor((cz - max_r - min_z) / dz_m)), 0, grid_h - 1)
	var gz1 := clampi(int(ceil((cz + max_r - min_z) / dz_m)), 0, grid_h - 1)
	var inv_rx := 1.0 / maxf(radius_m * elong, 0.1)
	var inv_rz := 1.0 / maxf(radius_m / sqrt(elong), 0.1)
	for gz in range(gz0, gz1 + 1):
		var wz := min_z + (float(gz) + 0.5) * dz_m
		var dz := wz - cz
		var row := gz * grid_w
		for gx in range(gx0, gx1 + 1):
			var wx := min_x + (float(gx) + 0.5) * dx_m
			var dx := wx - cx
			var lx := (dx * ca + dz * sa) * inv_rx
			var lz := (-dx * sa + dz * ca) * inv_rz
			var d2 := lx * lx + lz * lz
			if d2 >= 1.0:
				continue
			var falloff := (1.0 - d2)
			var val := clampi(roundi(falloff * falloff * 255.0), 0, 255)
			var idx := row + gx
			if val > bytes[idx]:
				bytes[idx] = val


func _load_surface_layers(paths: Array[String], size: int = 0) -> Texture2DArray:
	var layers: Array[Image] = []
	for path in paths:
		var texture := load(path) as Texture2D
		if texture == null:
			return null
		var pixels := texture.get_image()
		if pixels.is_compressed() and pixels.decompress() != OK:
			return null
		pixels.clear_mipmaps()
		pixels.convert(Image.FORMAT_RGBA8)
		if size > 0 and pixels.get_size() != Vector2i(size, size):
			pixels.resize(size, size, Image.INTERPOLATE_NEAREST)
		pixels.generate_mipmaps()
		layers.append(pixels)
	var textures := Texture2DArray.new()
	return textures if textures.create_from_images(layers) == OK else null


func _new_asphalt_material() -> ShaderMaterial:
	var asphalt_paths: Array[String] = []
	for layer in ASPHALT_LAYERS:
		asphalt_paths.append(CDI_ASPHALT_TEXTURES + layer + ".png")
	var textures := _load_surface_layers(asphalt_paths)
	if textures == null:
		return null
	var material := ShaderMaterial.new()
	material.shader = CDI_ASPHALT
	_apply_surface_psx_params(material)
	material.set_shader_parameter("surface_textures", textures)
	return material


func load_cdi_asphalt(snow_station: float, keep_ticlio_roadside_snow: bool = false) -> bool:
	_asphalt_material = _new_asphalt_material()
	if _asphalt_material == null:
		return false
	if snow_station >= 0.0 or keep_ticlio_roadside_snow:
		var ice_paths: Array[String] = []
		for index in range(1, 10):
			ice_paths.append("res://assets/rally/CDI/nieve_ticlio/terreno_%02d.png" % index)
		_ticlio_snow_textures = _load_surface_layers(ice_paths, 128)
		_ticlio_snow_coverage = load("res://assets/rally/cdi_stage4/puna_seca/nieve_gis.png") as Texture2D
		if _ticlio_snow_textures == null or _ticlio_snow_coverage == null:
			return false
		_ticlio_snow_pixels = _ticlio_snow_coverage.get_image()
		if _ticlio_snow_pixels.is_compressed() and _ticlio_snow_pixels.decompress() != OK:
			return false
		var sampler := _ensure_rust_gis()
		if sampler != null and _grass_gis_bounds.z > 0.0 and _grass_gis_bounds.w > 0.0:
			var rgba_snow := _to_rgba8_image(_ticlio_snow_pixels)
			sampler.call("set_snow_coverage", rgba_snow.get_width(), rgba_snow.get_height(), rgba_snow.get_data(), _grass_gis_bounds)
	_asphalt_material.set_shader_parameter("snow_station_m", -1.0 if keep_ticlio_roadside_snow else snow_station)
	_asphalt_material.set_shader_parameter("procedural_surface_enabled", _procedural_surface_enabled)
	if _surface_field_texture != null:
		_asphalt_material.set_shader_parameter("surface_field_tex", _surface_field_texture)
	for layer in ["arm_1a", "arm_1b", "arm_1a_reverse"]:
		var texture := load(CDI_ASPHALT_TEXTURES + layer + ".png") as Texture2D
		if texture == null:
			return false
		var rail := StandardMaterial3D.new()
		rail.albedo_texture = texture
		rail.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
		rail.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
		rail.alpha_scissor_threshold = 0.5
		rail.cull_mode = BaseMaterial3D.CULL_DISABLED
		rail.disable_fog = true
		rail.roughness = 0.64
		rail.resource_name = layer
		_guardrail_materials[layer] = ObjectMaterial.cached(rail, _object_materials)
	return true


func tune_road_context(root: Node3D) -> bool:
	var asphalt := _asphalt_material
	if asphalt == null:
		_context_asphalt_material = _new_asphalt_material()
		asphalt = _context_asphalt_material
	if asphalt == null:
		return false
	for mesh: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
		mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mesh.material_override = asphalt if mesh.name.begins_with("RoadContextAsphalt") else _terrain_blend_for("RoadContextGravel")
		mesh.set_instance_shader_parameter("road_context_overlay", true)
	return true


func _apply_procedural_uniforms(mat: ShaderMaterial, packet: Dictionary) -> void:
	if mat == null or packet.is_empty():
		return
	var width := int(packet.get("width", 0))
	mat.set_shader_parameter("procedural_surface_enabled", true)
	if mat == _asphalt_material:
		mat.set_shader_parameter("snow_station_m", -1.0)
	else:
		mat.set_shader_parameter("loose_gravel_scale", float(packet.get("loose_gravel_scale", 1.0)))
	if _surface_field_texture != null:
		mat.set_shader_parameter("surface_field_tex", _surface_field_texture)
	mat.set_shader_parameter(
		"surface_station_range_m",
		Vector2(float(packet.get("station_min_m", 0.0)), float(packet.get("station_max_m", 1.0))),
	)
	mat.set_shader_parameter("surface_field_width", float(width))
	mat.set_shader_parameter("surface_max_encode_mm", float(packet.get("max_encode_mm", 3.5)))
	mat.set_shader_parameter(
		"surface_full_mm",
		Vector3(
			float(packet.get("water_full_mm", 3.0)),
			float(packet.get("snow_full_mm", 3.5)),
			float(packet.get("ice_full_mm", 1.8)),
		),
	)
	var snow_off: Vector2 = packet.get("snow_seed_offset", Vector2.ZERO) as Vector2
	var ice_off: Vector2 = packet.get("ice_seed_offset", Vector2(17.3, 9.7)) as Vector2
	mat.set_shader_parameter(
		"surface_seed_offsets",
		Vector4(snow_off.x, snow_off.y, ice_off.x, ice_off.y),
	)


func surface_field_revision() -> int:
	return _surface_field_revision if _surface_field_texture != null else -1


func sync_procedural_surface(packet: Dictionary, force: bool = false) -> void:
	if packet.is_empty() or not bool(packet.get("ok", false)):
		return
	var rev := int(packet.get("revision", -1))
	if not force and rev == surface_field_revision():
		return
	var width := int(packet.get("width", 0))
	var rgba := packet.get("rgba8", PackedByteArray()) as PackedByteArray
	if width < 2 or rgba.size() != width * 4:
		return
	_procedural_surface_enabled = true
	_last_procedural_packet = packet
	_surface_field_revision = rev
	if _surface_field_image == null or _surface_field_image.get_width() != width:
		_surface_field_image = Image.create_from_data(width, 1, false, Image.FORMAT_RGBA8, rgba)
		_surface_field_texture = ImageTexture.create_from_image(_surface_field_image)
	else:
		_surface_field_image.set_data(width, 1, false, Image.FORMAT_RGBA8, rgba)
		_surface_field_texture.update(_surface_field_image)
	if _asphalt_material != null:
		_apply_procedural_uniforms(_asphalt_material, packet)
	for mode_key in [1, 2, 11]:
		var terrain_mat: ShaderMaterial = _terrain_materials.get(mode_key)
		if terrain_mat != null:
			_apply_procedural_uniforms(terrain_mat, packet)


func is_procedural_surface_enabled() -> bool:
	return _procedural_surface_enabled


static func _to_rgba8_image(img: Image) -> Image:
	var out: Image = img
	if out.is_compressed() or out.get_format() != Image.FORMAT_RGBA8:
		out = img.duplicate() as Image
		if out.is_compressed():
			out.decompress()
		if out.get_format() != Image.FORMAT_RGBA8:
			out.convert(Image.FORMAT_RGBA8)
	return out


func _ensure_rust_gis() -> RefCounted:
	if not use_rust_backend or not ClassDB.class_exists(&"RustGisSampler"):
		return null
	if _rust_gis == null:
		_rust_gis = ClassDB.instantiate(&"RustGisSampler") as RefCounted
	return _rust_gis


func get_rust_gis() -> RefCounted:
	return _rust_gis if use_rust_backend else null


func get_sectors_for_rust() -> Dictionary:
	var paths: Array[String] = []
	var grid_coords := PackedInt32Array()
	var rects_flat := PackedFloat32Array()
	var count: int = _sectors.size()
	paths.resize(count)
	grid_coords.resize(count * 2)
	rects_flat.resize(count * 4)
	for i in count:
		var s: Dictionary = _sectors[i] as Dictionary
		var path: String = str(s["path"])
		paths[i] = path
		var fname: String = path.get_file()
		var gx: int = -2147483648
		var gz: int = -2147483648
		if fname.begins_with("sector_") and fname.ends_with(".glb"):
			var stem: String = fname.substr(7, fname.length() - 11)
			var parts: PackedStringArray = stem.split("_")
			if parts.size() == 2 and parts[0].is_valid_int() and parts[1].is_valid_int():
				gx = int(parts[0])
				gz = int(parts[1])
		grid_coords[i * 2] = gx
		grid_coords[i * 2 + 1] = gz
		var r: Rect2 = s["rect"] as Rect2
		rects_flat[i * 4] = r.position.x
		rects_flat[i * 4 + 1] = r.position.y
		rects_flat[i * 4 + 2] = r.size.x
		rects_flat[i * 4 + 3] = r.size.y
	return {
		"cell_m": _cell_m,
		"paths": paths,
		"grid_coords": grid_coords,
		"rects_flat": rects_flat,
	}


func snow_coverage_at(point: Vector3) -> float:
	if _ticlio_snow_pixels == null:
		return 0.0
	if use_rust_backend and _rust_gis != null:
		return float(_rust_gis.call("snow_coverage_at", point))
	var uv := (Vector2(point.x, point.z) - Vector2(_grass_gis_bounds.x, _grass_gis_bounds.y)) 		/ Vector2(_grass_gis_bounds.z, _grass_gis_bounds.w)
	var edge := minf(minf(uv.x, uv.y), minf(1.0 - uv.x, 1.0 - uv.y))
	if edge <= 0.0:
		return 0.0
	# Match the shader's bilinear sampling at texel centers.
	var size := _ticlio_snow_pixels.get_size()
	var texel := uv * Vector2(size) - Vector2(0.5, 0.5)
	var base := Vector2i(texel.floor())
	var a := base.clamp(Vector2i.ZERO, size - Vector2i.ONE)
	var b := (base + Vector2i.ONE).clamp(Vector2i.ZERO, size - Vector2i.ONE)
	var fraction := texel - texel.floor()
	var top := lerpf(_ticlio_snow_pixels.get_pixel(a.x, a.y).r, _ticlio_snow_pixels.get_pixel(b.x, a.y).r, fraction.x)
	var bottom := lerpf(_ticlio_snow_pixels.get_pixel(a.x, b.y).r, _ticlio_snow_pixels.get_pixel(b.x, b.y).r, fraction.x)
	return lerpf(top, bottom, fraction.y) * smoothstep(0.0, 0.025, edge)


## Bilinear sample of pastizal_gis.png matching cdi_terrain_layers.gdshaderinc.
## R = dense(0)->sparse(1), G = olive/moist, B = mineral/scree, A = in-bounds weight.
func grass_gis_at(point: Vector3) -> Color:
	if _grass_gis_pixels == null:
		return Color(0.45, 0.06, 0.15, 0.0)
	if use_rust_backend and _rust_gis != null:
		return _rust_gis.call("grass_gis_at", point) as Color
	var uv := (Vector2(point.x, point.z) - Vector2(_grass_gis_bounds.x, _grass_gis_bounds.y)) \
		/ Vector2(_grass_gis_bounds.z, _grass_gis_bounds.w)
	var edge_m := minf(minf(uv.x, 1.0 - uv.x) * _grass_gis_bounds.z,
		minf(uv.y, 1.0 - uv.y) * _grass_gis_bounds.w)
	if edge_m <= 0.0:
		return Color(0.45, 0.06, 0.15, 0.0)
	var size := _grass_gis_pixels.get_size()
	var texel := uv * Vector2(size) - Vector2(0.5, 0.5)
	var base := Vector2i(texel.floor())
	var a := base.clamp(Vector2i.ZERO, size - Vector2i.ONE)
	var b := (base + Vector2i.ONE).clamp(Vector2i.ZERO, size - Vector2i.ONE)
	var fraction := texel - texel.floor()
	var top := _grass_gis_pixels.get_pixel(a.x, a.y).lerp(_grass_gis_pixels.get_pixel(b.x, a.y), fraction.x)
	var bottom := _grass_gis_pixels.get_pixel(a.x, b.y).lerp(_grass_gis_pixels.get_pixel(b.x, b.y), fraction.x)
	var sample := top.lerp(bottom, fraction.y)
	sample.a = smoothstep(0.0, 180.0, edge_m)
	return sample


func configure(index_path: String, vehicle: RigidBody3D, spawn: Vector3, cell_m: float) -> bool:
	_vehicle = vehicle
	_sector_dir = index_path.get_base_dir()
	_corridor_id = CDI_CORRIDOR_STAGES.get(_sector_dir.get_base_dir().get_file(), "")
	_cell_m = cell_m
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(index_path))
	if not data is Dictionary or data.get("sectors", []).is_empty():
		push_error("Invalid terrain sector index: " + index_path)
		return false
	for sector: Dictionary in data.sectors:
		var lower: Array = sector.minimum
		var upper: Array = sector.maximum
		var low := Vector3(lower[0], lower[1], lower[2])
		_sectors.append({
			"bounds": AABB(low, Vector3(upper[0], upper[1], upper[2]) - low),
			"path": index_path.get_base_dir().path_join(str(sector.file)),
			"rect": Rect2(lower[0], lower[2], upper[0] - lower[0], upper[2] - lower[2]),
		})
	if not _corridor_id.is_empty() and not _install_cdi_corridor():
		return false
	var start_radius := LOAD_RADIUS_M if not _corridor_id.is_empty() else START_RADIUS_M
	var start := Vector2(spawn.x, spawn.z)
	var required: Array[String] = []
	for sector in _sectors:
		if _distance_sq(start, sector.rect) <= start_radius * start_radius:
			required.append(sector.path)
	if required.is_empty():
		push_error("No terrain sector covers the stage start")
		return false
	_in_initial_configure = true
	while not required.is_empty():
		_tick(start, start)
		for i in range(required.size() - 1, -1, -1):
			if _failed.has(required[i]):
				_in_initial_configure = false
				return false
			if _active.has(required[i]):
				required.remove_at(i)
		await get_tree().process_frame
	_in_initial_configure = false
	if not _corridor_id.is_empty():
		_refresh_ridges(spawn, get_viewport().get_camera_3d())
	_update_regional_lighting(0.0)
	set_process(true)
	print("RALLY_VISUAL_STREAM_READY active=", _active.size(), " total=", _sectors.size())
	return true


func sector_for_point(point: Vector3) -> String:
	var short_name := "sector_%d_%d.glb" % [floori(point.x / _cell_m), floori(point.z / _cell_m)]
	var preferred := _sector_dir.path_join(short_name)
	var nearest := INF
	var selected := ""
	for sector in _sectors:
		if sector.path == preferred:
			return preferred
		var distance := _distance_sq(Vector2(point.x, point.z), sector.rect)
		if distance < nearest:
			nearest = distance
			selected = sector.path
	return selected


func register_content(path: String, factory: Callable) -> void:
	if not _content.has(path):
		_content[path] = []
	_content[path].append(factory)
	if _active.has(path):
		_build_sector_objects(_active[path].get_node("SectorObjects"), factory)


# CDI tiles use world-space coordinates. Build under the stream so factories
# can use global transforms, then detach to keep inactive colliders out of Jolt.
func prepare_registered_objects() -> void:
	var started := Time.get_ticks_usec()
	for path: String in _content:
		if _active.has(path):
			_prepared_objects[path] = _active[path].get_node("SectorObjects")
			continue
		var objects := Node3D.new()
		objects.name = "SectorObjects"
		objects.visible = false
		add_child(objects)
		for factory: Callable in _content[path]:
			_build_sector_objects(objects, factory)
		remove_child(objects)
		objects.visible = true
		_prepared_objects[path] = objects
	_content.clear()
	print("CDI_OBJECTS_READY sectors=", _prepared_objects.size(), " ms=", (Time.get_ticks_usec() - started) / 1000.0)


func _detach_objects(path: String, tile: Node) -> void:
	var objects := _prepared_objects.get(path) as Node3D
	if objects != null and objects.get_parent() == tile:
		tile.remove_child(objects)


func _build_sector_objects(objects: Node3D, factory: Callable) -> void:
	var previous_count := objects.get_child_count()
	factory.call(objects)
	for i in range(previous_count, objects.get_child_count()):
		var child := objects.get_child(i)
		ObjectMaterial.apply_tree(child, _object_materials)
		_disable_shadows_recursive(child)


static func _disable_shadows_recursive(node: Node) -> void:
	if node is GeometryInstance3D:
		(node as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for child in node.get_children():
		_disable_shadows_recursive(child)


func _ready() -> void:
	set_process(false)


func _exit_tree() -> void:
	_sector_generation += 1
	for objects: Node3D in _prepared_objects.values():
		if objects.get_parent() == null:
			objects.free()
	_prepared_objects.clear()
	_pending.clear()
	for state_var in _preparing.values():
		var state: Dictionary = state_var as Dictionary
		var inst := state.get("instance") as Node
		if is_instance_valid(inst) and inst.get_parent() == null:
			inst.free()
	_preparing.clear()
	for node in _retiring:
		if is_instance_valid(node):
			node.queue_free()
	_retiring.clear()
	if is_instance_valid(_material_adjuster):
		_material_adjuster.free()
		_material_adjuster = null


func _ensure_material_adjuster() -> RallyStageVisualMaterialAdjuster:
	if not is_instance_valid(_material_adjuster):
		_material_adjuster = RallyStageVisualMaterialAdjuster.new()
	return _material_adjuster


func ensure_point_ready_for_recovery(world_pos: Vector3) -> void:
	var path := sector_for_point(world_pos)
	if path.is_empty() or _active.has(path) or _failed.has(path):
		return
	if _preparing.has(path):
		while _preparing.has(path):
			_step_preparing_sector(path, 0, true)
		return
	var packed: PackedScene = null
	if _pending.has(path):
		var status := ResourceLoader.load_threaded_get_status(path)
		if status == ResourceLoader.THREAD_LOAD_LOADED:
			_pending.erase(path)
			packed = ResourceLoader.load_threaded_get(path) as PackedScene
	if packed == null:
		packed = load(path) as PackedScene
		_pending.erase(path)
	if packed != null:
		_attach_sector_sync(path, packed)


func _process(_delta: float) -> void:
	if _asphalt_material != null and not _procedural_surface_enabled and is_instance_valid(road_wetness):
		_asphalt_material.set_shader_parameter("wetness", road_wetness.get_wetness())
	if _context_asphalt_material != null and is_instance_valid(road_wetness):
		_context_asphalt_material.set_shader_parameter("wetness", road_wetness.get_wetness())
	var point := _vehicle.global_position
	var effective_velocity := prediction_velocity_override if prediction_velocity_override_enabled else _vehicle.linear_velocity
	var velocity := effective_velocity * LOOK_AHEAD_S
	if not _corridor_id.is_empty():
		_ridge_timer -= _delta
		if _ridge_timer <= 0.0:
			_ridge_timer = RIDGE_REFRESH_S
			_refresh_ridges(point, get_viewport().get_camera_3d())
	_tick(Vector2(point.x, point.z), Vector2(point.x + velocity.x, point.z + velocity.z))
	_update_regional_lighting(_delta)


func set_prediction_velocity_override(enabled: bool, velocity: Vector3 = Vector3.ZERO) -> void:
	prediction_velocity_override_enabled = enabled
	prediction_velocity_override = velocity


func consume_perf_frame() -> Dictionary:
	var out := _perf_frame
	_perf_frame = {}
	return out


func _ensure_perf_frame() -> void:
	if _perf_frame.is_empty():
		_perf_frame = {
			"tick_total_us": 0,
			"release_us": 0,
			"attach_total_us": 0,
			"attach_instantiate_us": 0,
			"attach_adjust_us": 0,
			"attach_factories_us": 0,
			"sectors_attached": 0,
			"sectors_released": 0,
			"objects_created": 0,
			"active_sectors": _active.size(),
			"pending_requests": _pending.size(),
			"oldest_pending_age_ms": 0.0,
			"sector_events": [] as Array[String],
		}


var _light_refresh := 0.0
var _sky_refl_refresh := 0.0
var _lights: Array[Node] = []

const ROAD_SKY_PARAMS := [
	["sky_a", "proc_sky_a"],
	["sky_b", "proc_sky_b"],
	["sky_c", "proc_sky_c"],
	["weather_mix", "proc_weather_mix"],
	["daylight_mix", "proc_daylight_mix"],
	["twilight_yaw", "proc_twilight_yaw"],
	["yaw_b", "proc_yaw_b"],
	["tint_a", "proc_tint_a"],
	["tint_b", "proc_tint_b"],
	["tint_c", "proc_tint_c"],
	["horizon_color", "proc_horizon_color"],
]


func _sync_road_sky_material(mat: ShaderMaterial, sky: Node, sun: DirectionalLight3D) -> void:
	if mat == null:
		return
	var sky_mat := sky.get("material") as ShaderMaterial if is_instance_valid(sky) else null
	if sky_mat != null:
		mat.set_shader_parameter("proc_has_sky", true)
		for pair in ROAD_SKY_PARAMS:
			mat.set_shader_parameter(pair[1], sky_mat.get_shader_parameter(pair[0]))
	else:
		mat.set_shader_parameter("proc_has_sky", false)
	if sun != null and is_instance_valid(sun):
		var dir := sun.global_basis.z
		if not dir.is_zero_approx():
			mat.set_shader_parameter("proc_sun_dir", dir.normalized())
		var col := sun.light_color * sun.light_energy
		mat.set_shader_parameter("proc_sun_color", Vector3(col.r, col.g, col.b))


## Feeds the dynamic sun, sky ambient and horizon haze to the regional DEM shader,
## and live tropospheric sky cubemaps to the wet road shaders (asphalt & gravel),
## reading directly from the stage's tropospheric sky so isolated SubViewport preview
## lights (pause workshop, garage, tire strategy) can never hijack the mountain lighting.
func _update_regional_lighting(delta: float) -> void:
	var material: ShaderMaterial = _terrain_materials.get(4)
	var strip: ShaderMaterial = _terrain_materials.get(3)
	var gravel_road: ShaderMaterial = _terrain_materials.get(2)
	if material == null and _asphalt_material == null and _terrain_materials.is_empty():
		return
	var sky: Node = sky_node if is_instance_valid(sky_node) else null
	if sky == null:
		var root := get_tree().current_scene if get_tree() != null else null
		if root != null:
			sky = root.find_child("RallyTroposphericSky", true, false)
			sky_node = sky
	var sun: DirectionalLight3D = null
	var env: Environment = null
	if sky != null:
		var sky_sun := sky.get("sun") as DirectionalLight3D
		var sky_moon := sky.get("moon") as DirectionalLight3D
		if sky_sun != null and is_instance_valid(sky_sun):
			sun = sky_sun
		if sky_moon != null and is_instance_valid(sky_moon) and (sun == null or sky_moon.light_energy > sun.light_energy):
			sun = sky_moon
		env = sky.get("environment") as Environment
	else:
		_light_refresh -= delta
		if _light_refresh <= 0.0 or _lights.any(func(l: Node) -> bool: return not is_instance_valid(l)):
			var scope := get_tree().current_scene if get_tree() != null else null
			_lights.clear()
			if scope != null:
				_lights = scope.find_children("*", "DirectionalLight3D", true, false)
			_light_refresh = 2.0
		var my_world := get_world_3d()
		for node in _lights:
			var light := node as DirectionalLight3D
			if light == null or light.is_queued_for_deletion() or not light.is_visible_in_tree():
				continue
			if my_world != null and light.get_world_3d() != my_world:
				continue
			if sun == null or light.light_energy > sun.light_energy:
				sun = light
	_sky_refl_refresh -= delta
	if _sky_refl_refresh <= 0.0 or delta <= 0.0:
		_sky_refl_refresh = 0.2
		if _asphalt_material != null:
			_sync_road_sky_material(_asphalt_material, sky, sun)
		if gravel_road != null:
			_sync_road_sky_material(gravel_road, sky, sun)
	if env == null and get_world_3d() != null:
		env = get_world_3d().environment
	if env != null:
		var haze := env.fog_light_color
		if material != null and active_terrain_continuity_variant() != "ab":
			var ambient := env.ambient_light_color * env.ambient_light_energy
			material.set_shader_parameter("ambient_color", Vector3(ambient.r, ambient.g, ambient.b))
			if strip != null:
				strip.set_shader_parameter("ambient_color", Vector3(ambient.r, ambient.g, ambient.b))
			material.set_shader_parameter("haze_color", Vector3(haze.r, haze.g, haze.b))
	if material == null or active_terrain_continuity_variant() == "ab":
		return
	if sun != null and is_instance_valid(sun):
		var dir := sun.global_basis.z
		if not dir.is_zero_approx():
			material.set_shader_parameter("sun_dir", dir.normalized())
			if strip != null:
				strip.set_shader_parameter("sun_dir", dir.normalized())
		var color := sun.light_color * sun.light_energy
		material.set_shader_parameter("sun_color", Vector3(color.r, color.g, color.b))
		if strip != null:
			strip.set_shader_parameter("sun_color", Vector3(color.r, color.g, color.b))


func _distance_sq(point: Vector2, rect: Rect2) -> float:
	var nearest := point.clamp(rect.position, rect.end)
	return point.distance_squared_to(nearest)


func _ridge_in_view(bounds: AABB, planes: Array[Plane]) -> bool:
	for plane in planes:
		if plane.is_point_over(bounds.get_support(-plane.normal)):
			return false
	return true


# The visual-only corridor stays resident. It never registers factories or
# colliders, and cannot consume a loading slot needed by a full-detail tile.
# Each stage normal bank follows the original per-surface vertex order. Keep
# imported meshes shared and immutable, including their collision/shadow sources.
func _apply_slope_normals(part: MeshInstance3D, tile: String, lod: String) -> void:
	if part == null or _slope_normals.is_empty():
		return
	var source := part.mesh as ArrayMesh
	# Copy the serialized surfaces to avoid re-encoding the road normals and
	# tangents. The bake checks the layout, and the hash guards vertex order.
	var surfaces: Array = source.get("_surfaces")
	var changed := false
	for i in surfaces.size():
		if lod != "Detail" and source.surface_get_name(i) != "Ladera DSM":
			continue
		var key := "%s/%s/%d" % [tile, lod, i]
		var entry: Array = _slope_normals.get(key, [])
		var raw: PackedByteArray = surfaces[i].vertex_data
		if entry.size() != 3 or entry[0] != surfaces[i].format or entry[1] != hash(raw):
			push_error("Stale %s slope normals: %s" % [_corridor_id, key])
			return
		var vertices := raw.slice(0, surfaces[i].vertex_count * 12)
		vertices.append_array(entry[2])
		surfaces[i].vertex_data = vertices
		changed = true
	if changed:
		var result := ArrayMesh.new()
		result.set("_surfaces", surfaces)
		result.shadow_mesh = source.shadow_mesh
		part.mesh = result


func _install_cdi_corridor() -> bool:
	var bank := load("res://data/rally/%s_slope_normals.res" % _corridor_id)
	if bank == null:
		return false
	_slope_normals = bank.get_meta("slopes")
	var packed := load("res://data/rally/%s_corridor.scn" % _corridor_id) as PackedScene
	if packed == null:
		return false
	var corridor := packed.instantiate() as Node3D
	for sector in _sectors:
		var path: String = sector.path
		var tile := corridor.get_node_or_null(path.get_file().get_basename()) as Node3D
		if tile == null:
			push_error("Missing CDI corridor tile: " + path)
			corridor.free()
			_corridor_tiles.clear()
			return false
		_corridor_tiles[path] = tile
		for part: MeshInstance3D in tile.get_children():
			_apply_slope_normals(part, tile.name, part.name)
			var mesh := part.mesh as ArrayMesh
			for surface in mesh.get_surface_count():
				var key := mesh.surface_get_name(surface)
				var mat: Material = _guardrail_materials.get(key)
				if key == "ticlio_v_drainage":
					_apply_drainage_normals(part, surface)
					mat = _drainage_material()
				elif mat == null and terrain_palette != null:
					mat = _terrain_blend_for(key)
				part.set_surface_override_material(surface, mat)
	add_child(corridor)
	return true


func _set_ridge_detail(path: String, enabled: bool) -> void:
	var tile := _corridor_tiles[path]
	if tile.has_node("Ridge"):
		tile.get_node("Ridge").visible = enabled
		tile.get_node("Far").visible = not enabled


func _refresh_ridges(position_3d: Vector3, camera: Camera3D) -> void:
	var planes: Array[Plane] = []
	if camera != null:
		planes = camera.get_frustum()
	var point := Vector2(position_3d.x, position_3d.z)
	var ranked: Array[Dictionary] = []
	for sector in _sectors:
		var path: String = sector.path
		if camera == null or _active.has(path) or not _corridor_tiles[path].has_node("Ridge"):
			continue
		var dist_sq := _distance_sq(point, sector.rect)
		var bounds: AABB = sector.bounds
		var retained := _ridge_paths.has(path)
		var radius := RIDGE_RELEASE_M if retained else RIDGE_LOAD_M
		if dist_sq > radius * radius or bounds.end.y < position_3d.y + RIDGE_HEIGHT_M:
			continue
		var in_view := _ridge_in_view(bounds, planes)
		if in_view or retained:
			var score := sqrt(dist_sq) - (40.0 if retained else 0.0)
			ranked.append({"path": path, "score": score if in_view else score + RIDGE_RELEASE_M})
	ranked.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.score < b.score)
	var selected := {}
	for i in mini(RIDGE_LIMIT, ranked.size()):
		selected[ranked[i].path] = true
	for path: String in _ridge_paths:
		if not selected.has(path):
			_set_ridge_detail(path, false)
	for path: String in selected:
		if not _ridge_paths.has(path):
			_set_ridge_detail(path, true)
	_ridge_paths = selected


func _tick(point: Vector2, look_ahead: Vector2) -> void:
	var tick_t0 := Time.get_ticks_usec()
	var budget_us := 0 if (_in_initial_configure or DisplayServer.get_name() == "headless") else sector_frame_budget_us
	if perf_telemetry_enabled:
		_ensure_perf_frame()
	var candidates: Array[Dictionary] = []
	var keep := {}
	for sector in _sectors:
		var here := _distance_sq(point, sector.rect)
		var future := _distance_sq(look_ahead, sector.rect)
		var path: String = sector.path
		var nearby := minf(here, future) <= LOAD_RADIUS_M * LOAD_RADIUS_M
		if nearby or here <= RELEASE_RADIUS_M * RELEASE_RADIUS_M:
			keep[path] = true
		var already_requested := _active.has(path) or _preparing.has(path) or _pending.has(path) or _failed.has(path)
		if nearby and not already_requested:
			candidates.append({"path": path, "priority": minf(here, future + 10000.0)})

	# 1. Retire sectors outside keep (decoupled from _active so quick reentry never collides).
	var release_t0 := Time.get_ticks_usec() if perf_telemetry_enabled else 0
	for path: String in _active.keys():
		if not keep.has(path):
			var node: Node3D = _active[path]
			_active.erase(path)
			if not _corridor_id.is_empty():
				_corridor_tiles[path].show()
			if is_instance_valid(node):
				node.visible = false
				_detach_objects(path, node)
				if budget_us <= 0:
					node.queue_free()
				else:
					_retiring.append(node)
			if perf_telemetry_enabled:
				_perf_frame["sectors_released"] = int(_perf_frame["sectors_released"]) + 1
				(_perf_frame["sector_events"] as Array[String]).append("-" + path.get_file().get_basename())
	for path: String in _preparing.keys():
		if not keep.has(path):
			var state: Dictionary = _preparing[path]
			_preparing.erase(path)
			var inst := state.get("instance") as Node3D
			if is_instance_valid(inst):
				inst.visible = false
				_detach_objects(path, inst)
				if inst.get_parent() == null:
					inst.free()
				elif budget_us <= 0:
					inst.queue_free()
				else:
					_retiring.append(inst)
	if perf_telemetry_enabled:
		_perf_frame["release_us"] = int(_perf_frame["release_us"]) + (Time.get_ticks_usec() - release_t0)

	# 2. Advance any sector already in preparing state within the frame budget.
	if not _preparing.is_empty():
		var prep_paths := _preparing.keys()
		for prep_path: String in prep_paths:
			if budget_us > 0 and (Time.get_ticks_usec() - tick_t0) >= budget_us:
				break
			var rem_us := maxi(1, budget_us - (Time.get_ticks_usec() - tick_t0)) if budget_us > 0 else 0
			_step_preparing_sector(prep_path, rem_us, budget_us <= 0)

	# 3. Promote at most one newly loaded threaded scene into _preparing (only if budget remains).
	if _preparing.is_empty() and (budget_us <= 0 or (Time.get_ticks_usec() - tick_t0) < budget_us):
		for path: String in _pending.keys():
			var status := ResourceLoader.load_threaded_get_status(path)
			if status == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
				continue
			_pending.erase(path)
			if status != ResourceLoader.THREAD_LOAD_LOADED:
				_failed[path] = true
				push_error("Could not load terrain sector: " + path)
				continue
			var packed := ResourceLoader.load_threaded_get(path) as PackedScene
			if packed == null:
				_failed[path] = true
				push_error("Invalid terrain sector scene: " + path)
				continue
			if keep.has(path):
				if budget_us <= 0:
					_attach_sector_sync(path, packed)
				else:
					_begin_preparing_sector(path, packed)
					var rem_us := maxi(1, budget_us - (Time.get_ticks_usec() - tick_t0))
					_step_preparing_sector(path, rem_us, false)
				break # Limit instantiation and rendering uploads to one sector per frame.

	# 4. Drain at most one retiring sector per frame if budget allows.
	if not _retiring.is_empty() and (budget_us <= 0 or (Time.get_ticks_usec() - tick_t0) < budget_us):
		var retire_t0 := Time.get_ticks_usec() if perf_telemetry_enabled else 0
		var retiring_node: Node3D = _retiring.pop_front()
		if is_instance_valid(retiring_node):
			retiring_node.queue_free()
		if perf_telemetry_enabled:
			_perf_frame["release_us"] = int(_perf_frame["release_us"]) + (Time.get_ticks_usec() - retire_t0)

	# 5. Queue new background loads prioritized by distance/lookahead.
	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.priority < b.priority)
	for candidate in candidates:
		if _pending.size() >= MAX_REQUESTS:
			break
		var path: String = candidate.path
		if DisplayServer.get_name() == "headless":
			# The dummy renderer can race while threaded imports create RIDs.
			# Keep headless validation on the main thread, one sector per frame.
			var packed := load(path) as PackedScene
			if packed != null:
				_attach_sector_sync(path, packed)
			else:
				_failed[path] = true
				push_error("Invalid terrain sector scene: " + path)
			break
		if ResourceLoader.load_threaded_request(path, "PackedScene") == OK:
			_pending[path] = Time.get_ticks_usec()
		else:
			_failed[path] = true
			push_error("Could not queue terrain sector: " + path)

	if perf_telemetry_enabled:
		var now_us := Time.get_ticks_usec()
		var oldest_age_ms := 0.0
		for started_us in _pending.values():
			if started_us is int:
				oldest_age_ms = maxf(oldest_age_ms, float(now_us - int(started_us)) / 1000.0)
		_perf_frame["tick_total_us"] = int(_perf_frame["tick_total_us"]) + (now_us - tick_t0)
		_perf_frame["active_sectors"] = _active.size()
		_perf_frame["pending_requests"] = _pending.size() + _preparing.size()
		_perf_frame["oldest_pending_age_ms"] = oldest_age_ms


func _begin_preparing_sector(path: String, packed: PackedScene) -> void:
	_preparing[path] = {
		"path": path,
		"stage": 0,
		"packed": packed,
		"instance": null,
		"objects": null,
		"factory_cursor": 0,
		"generation": _sector_generation,
	}


func _step_preparing_sector(path: String, budget_us: int, drain_all: bool) -> void:
	if not _preparing.has(path):
		return
	var state: Dictionary = _preparing[path]
	if int(state["generation"]) != _sector_generation:
		_preparing.erase(path)
		return
	var step_start := Time.get_ticks_usec()
	if perf_telemetry_enabled:
		_ensure_perf_frame()

	# Stage 0: Instantiate PackedScene (indivisible).
	if int(state["stage"]) == 0:
		var t0 := Time.get_ticks_usec()
		var packed: PackedScene = state["packed"]
		var instance := packed.instantiate()
		state["packed"] = null
		state["instance"] = instance
		state["stage"] = 1
		var dt := Time.get_ticks_usec() - t0
		if perf_telemetry_enabled:
			_perf_frame["attach_instantiate_us"] = int(_perf_frame["attach_instantiate_us"]) + dt
			_perf_frame["attach_total_us"] = int(_perf_frame["attach_total_us"]) + dt
		if not drain_all and budget_us > 0 and (Time.get_ticks_usec() - step_start) >= budget_us:
			return

	# Stage 1: Adjust materials with persistent adjuster & add hidden terrain node to tree.
	if int(state["stage"]) == 1:
		var t1 := Time.get_ticks_usec()
		var instance: Node3D = state["instance"] as Node3D
		if instance != null:
			instance.visible = false
		if not _slope_normals.is_empty():
			var slope := instance.find_child("Ladera DSM", true, false) as MeshInstance3D
			_apply_slope_normals(slope, path.get_file().get_basename(), "Detail")
		_ensure_material_adjuster().adjust_node(state["instance"])
		tune_materials(state["instance"])
		add_child(state["instance"])
		var objects := _prepared_objects.get(path) as Node3D
		if objects == null:
			objects = Node3D.new()
			objects.name = "SectorObjects"
		instance.add_child(objects)
		state["objects"] = objects
		state["stage"] = 2
		var dt := Time.get_ticks_usec() - t1
		if perf_telemetry_enabled:
			_perf_frame["attach_adjust_us"] = int(_perf_frame["attach_adjust_us"]) + dt
			_perf_frame["attach_total_us"] = int(_perf_frame["attach_total_us"]) + dt
		if not drain_all and budget_us > 0 and (Time.get_ticks_usec() - step_start) >= budget_us:
			return

	# Stage 2: Execute SectorObjects factories incrementally under budget.
	if int(state["stage"]) == 2:
		var t2 := Time.get_ticks_usec()
		var objects: Node3D = state["objects"]
		var factories: Array = _content.get(path, [])
		var cursor: int = int(state["factory_cursor"])
		var measure_creation := perf_telemetry_enabled and not factories.is_empty()
		var created_before := _count_subtree_nodes(objects) if measure_creation else 0
		while cursor < factories.size():
			var factory: Callable = factories[cursor]
			_build_sector_objects(objects, factory)
			cursor += 1
			if not drain_all and budget_us > 0 and (Time.get_ticks_usec() - step_start) >= budget_us:
				break
		state["factory_cursor"] = cursor
		var dt := Time.get_ticks_usec() - t2
		if measure_creation:
			_perf_frame["attach_factories_us"] = int(_perf_frame["attach_factories_us"]) + dt
			_perf_frame["attach_total_us"] = int(_perf_frame["attach_total_us"]) + dt
			_perf_frame["objects_created"] = int(_perf_frame["objects_created"]) + maxi(0, _count_subtree_nodes(objects) - created_before)
		if cursor >= factories.size():
			var ready_node := state["instance"] as Node3D
			if ready_node != null:
				# The incoming tile stays hidden throughout preparation.
				if not _corridor_id.is_empty():
					_corridor_tiles[path].hide()
				ready_node.visible = true
			_active[path] = state["instance"]
			_preparing.erase(path)
			if perf_telemetry_enabled:
				_perf_frame["sectors_attached"] = int(_perf_frame["sectors_attached"]) + 1
				(_perf_frame["sector_events"] as Array[String]).append("+" + path.get_file().get_basename())


func _attach_sector_sync(path: String, packed: PackedScene) -> void:
	_begin_preparing_sector(path, packed)
	_step_preparing_sector(path, 0, true)


static func _count_subtree_nodes(root: Node) -> int:
	var total := 0
	for child in root.get_children():
		total += 1 + _count_subtree_nodes(child)
	return total


func _drainage_material() -> ShaderMaterial:
	if _ticlio_drainage_material == null:
		_ticlio_drainage_material = ShaderMaterial.new()
		_ticlio_drainage_material.shader = preload("res://shaders/terrain/ticlio_drainage.gdshader")
		_apply_surface_psx_params(_ticlio_drainage_material)
		_ticlio_drainage_material.set_shader_parameter("drainage_texture", load("res://assets/rally/cdi_stage4/cuneta_v.png"))
	return _ticlio_drainage_material


func _apply_drainage_normals(part: MeshInstance3D, surface: int) -> void:
	if part.mesh.get_meta("drainage_surface", -1) == surface:
		return
	if _drainage_normals.is_empty():
		var bank := load("res://data/rally/ss04_drainage_normals.res")
		_drainage_normals = bank.get_meta("drainage")
	var source := part.mesh as ArrayMesh
	var surfaces: Array = source.get("_surfaces")
	var raw: PackedByteArray = surfaces[surface].vertex_data
	var count: int = surfaces[surface].vertex_count
	var packed: PackedByteArray = _drainage_normals.get(hash(raw), PackedByteArray())
	if packed.size() != count * 8 or raw.size() != count * 20:
		push_error("Stale SS04 drainage normals: " + str(part.name))
		return
	# Keep the imported positions, indices, attributes and shadow mesh untouched.
	var vertices := raw.slice(0, count * 12)
	vertices.append_array(packed)
	surfaces[surface].vertex_data = vertices
	var result := ArrayMesh.new()
	result.set("_surfaces", surfaces)
	result.set_meta("drainage_surface", surface)
	result.shadow_mesh = source.shadow_mesh
	part.mesh = result


# Both meshes belong to the permanent visual root, outside the sector LOD switches.
func _install_cdi_seam(root: Node) -> void:
	var stage: String = CDI_CORRIDOR_STAGES.get(_stage_name, "")
	if stage.is_empty() or (stage == "ss04" and active_terrain_continuity_variant() != "ab"):
		return
	var mid := root.find_child("Rajuntay DEM fondo", true, false) as MeshInstance3D
	if mid == null:
		return
	var far := root.find_child("Rajuntay Regional DEM", true, false) as MeshInstance3D
	var strip := load("res://data/rally/%s_seam_strip.res" % stage) as ArrayMesh
	var regional := load("res://data/rally/%s_seam_regional.res" % stage) as ArrayMesh
	if far == null or strip == null or regional == null:
		push_error("Incomplete %s terrain seam, retaining original terrain" % stage)
		return
	mid.mesh = strip
	far.mesh = regional
	var material := _terrain_blend_for("Rajuntay DEM fondo")
	material.set_shader_parameter("permanent_seam", true)
	material.set_shader_parameter("regional_snap_strength", REGIONAL_PSX_SNAP_STRENGTH)


func tune_materials(root: Node) -> void:
	if terrain_palette != null:
		_install_cdi_seam(root)
	for terrain in root.find_children("*", "MeshInstance3D", true, false):
		if terrain.name == "Guardarrail":
			for surface in terrain.mesh.get_surface_count():
				var original: Material = terrain.mesh.surface_get_material(surface)
				var rail: Material = _guardrail_materials.get(original.resource_name) if original != null else null
				if rail != null:
					terrain.set_surface_override_material(surface, rail)
			continue
		var blend := _terrain_blend_for(str(terrain.name)) if terrain_palette != null else null
		if blend != null:
			if terrain.name == "Rajuntay Regional DEM" and active_terrain_continuity_variant() == "ab":
				terrain.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			for surface in terrain.mesh.get_surface_count():
				var original: Material = terrain.mesh.surface_get_material(surface)
				if original != null and original.resource_name == "ticlio_v_drainage":
					_apply_drainage_normals(terrain, surface)
					terrain.set_surface_override_material(surface, _drainage_material())
				else:
					terrain.set_surface_override_material(surface, blend)
			continue
		for surface in terrain.mesh.get_surface_count():
			var original := terrain.get_active_material(surface) as StandardMaterial3D
			if original == null:
				continue
			var material := original.duplicate() as StandardMaterial3D
			material.disable_fog = true
			if terrain.name == "Rajuntay Regional DEM":
				material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
				material.vertex_color_use_as_albedo = true
			elif terrain.name == "Rajuntay DEM fondo":
				material.distance_fade_mode = BaseMaterial3D.DISTANCE_FADE_PIXEL_ALPHA
				material.distance_fade_min_distance = 340.0
				material.distance_fade_max_distance = 125.0
			terrain.set_surface_override_material(surface, material)


static func _apply_surface_psx_params(
	material: ShaderMaterial,
	snap_strength: float = SURFACE_PSX_SNAP_STRENGTH,
	affine_strength: float = SURFACE_PSX_AFFINE_STRENGTH,
) -> void:
	material.set_shader_parameter("psx_snap_resolution", SURFACE_PSX_SNAP_RESOLUTION)
	material.set_shader_parameter("psx_snap_strength", snap_strength)
	material.set_shader_parameter("psx_affine_strength", affine_strength)


func _terrain_blend_for(mesh_name: String) -> ShaderMaterial:
	if mesh_name == "Road" and _asphalt_material != null:
		return _asphalt_material
	var mode := -1
	var is_left_shoulder := false
	if mesh_name == "Ladera DSM":
		mode = 0
	elif mesh_name.begins_with("Terrain_Dirt_"):
		is_left_shoulder = mesh_name.to_lower().contains("left")
		mode = 11 if is_left_shoulder else 1
	elif mesh_name == "RoadContextGravel" or (mesh_name == "Road" and use_cdi_gravel_road):
		mode = 2
	elif mesh_name == "Rajuntay DEM fondo":
		mode = 3
	elif mesh_name == "Rajuntay Regional DEM":
		mode = 4
	if mode < 0:
		return null
	if _terrain_materials.has(mode):
		return _terrain_materials[mode]
	var shader_mode := 1 if mode == 11 else mode
	var variant := active_terrain_continuity_variant()
	var use_shared_palette := variant == "a" or variant == "ab"
	var use_lit_regional := variant == "ab"
	var material := ShaderMaterial.new()
	if shader_mode == 4:
		material.shader = CDI_REGIONAL_LIT if use_lit_regional else CDI_REGIONAL
	else:
		material.shader = CDI_BACKDROP if shader_mode == 3 else CDI_TERRAIN
	if shader_mode == 4:
		_apply_surface_psx_params(material, REGIONAL_PSX_SNAP_STRENGTH, REGIONAL_PSX_AFFINE_STRENGTH)
	else:
		_apply_surface_psx_params(material)
	material.set_shader_parameter("terrain_palette", terrain_palette)
	material.set_shader_parameter("grass_gis", _grass_gis)
	material.set_shader_parameter("grass_gis_bounds", _grass_gis_bounds)
	material.set_shader_parameter("ticlio_snow_enabled", _ticlio_snow_textures != null)
	if _ticlio_snow_textures != null:
		material.set_shader_parameter("ticlio_snow_textures", _ticlio_snow_textures)
		material.set_shader_parameter("ticlio_snow_coverage", _ticlio_snow_coverage)
	if shader_mode != 2:
		var shader_id := "terrain.far_regional" if shader_mode == 4 else ("terrain.mid_backdrop" if shader_mode == 3 else "terrain.near_blend")
		_apply_ichu_biome_params(material, shader_id)
		EnvironmentPalette.apply_terrain(material, environment_palette, shader_mode == 4)
		material.set_shader_parameter("terrain_shared_palette_enabled", use_shared_palette)
		if use_shared_palette and _road_distance_wide_mask != null:
			material.set_shader_parameter("road_distance_wide_mask", _road_distance_wide_mask)
			material.set_shader_parameter("road_distance_wide_bounds", _road_distance_wide_bounds)
			material.set_shader_parameter("road_distance_wide_max_m", _road_distance_wide_max_m)
			material.set_shader_parameter("road_distance_wide_enabled", true)
		if _road_distance_mask != null:
			material.set_shader_parameter("road_distance_mask", _road_distance_mask)
			material.set_shader_parameter("road_distance_mask_enabled", true)
		elif shader_mode == 4:
			material.set_shader_parameter("ichu_variation_strength", 0.0)
			material.set_shader_parameter("ichu_base_chroma_preserve", 0.0)
			material.set_shader_parameter("ichu_rain_darken", 0.0)
			material.set_shader_parameter("ichu_rain_saturate", 0.0)
	if shader_mode < 3:
		material.set_shader_parameter("terrain_mode", shader_mode)
	if shader_mode == 0 or shader_mode == 1:
		var tuft_atlas := _ensure_painted_tuft_atlas()
		if tuft_atlas != null:
			material.set_shader_parameter("painted_tuft_atlas", tuft_atlas)
			material.set_shader_parameter("painted_tufts_enabled", true)
		if _rock_proximity_mask != null:
			material.set_shader_parameter("rock_proximity_mask", _rock_proximity_mask)
			material.set_shader_parameter("rock_proximity_bounds", _rock_proximity_bounds)
			material.set_shader_parameter("rock_proximity_mask_enabled", true)
	if shader_mode == 1:
		material.set_shader_parameter("shoulder_edge_uv_x", 0.0 if is_left_shoulder else 1.0)
		material.set_shader_parameter("shoulder_is_asphalt_road", _asphalt_material != null)
	if (shader_mode == 1 or shader_mode == 2) and _procedural_surface_enabled and not _last_procedural_packet.is_empty():
		_apply_procedural_uniforms(material, _last_procedural_packet)
	if shader_mode == 2:
		_sky_refl_refresh = 0.0
	_terrain_materials[mode] = material
	return material


func _ensure_painted_tuft_atlas() -> Texture2D:
	if _painted_tuft_atlas != null:
		return _painted_tuft_atlas
	var res_path := CDI_TEXTURES + "ichu_tuft_stamps.png"
	if ResourceLoader.exists(res_path):
		_painted_tuft_atlas = load(res_path) as Texture2D
	if _painted_tuft_atlas == null:
		var abs_path := ProjectSettings.globalize_path(res_path)
		if FileAccess.file_exists(abs_path):
			var img := Image.load_from_file(abs_path)
			if img != null and not img.is_empty():
				img.generate_mipmaps()
				_painted_tuft_atlas = ImageTexture.create_from_image(img)
	return _painted_tuft_atlas


func _apply_ichu_biome_params(material: ShaderMaterial, shader_id: String) -> void:
	var resolved := ShaderPresetResolver.resolve_preset(ichu_biome_preset, false)
	var params: Dictionary = resolved.get("params", {})
	var filtered := {}
	for key in params:
		var name := str(key)
		if name.begins_with("ichu_") or name.begins_with("grass_") or name.begins_with("psx_quantize") or name.begins_with("psx_color_") or name.begins_with("psx_dither_"):
			filtered[name] = params[key]
	if not filtered.is_empty():
		ShaderMaterialFactory.apply_params(material, filtered, shader_id)
	material.set_shader_parameter("ichu_color_seed", ichu_color_seed)
