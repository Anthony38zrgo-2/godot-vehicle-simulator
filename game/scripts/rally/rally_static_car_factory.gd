class_name RallyStaticCarFactory
extends RefCounted
## Lightweight StaticBody3D rival car builder shared by RallyStartQueue and
## RallyStageRivalField. Spawns Chassis + 4 Wheels + BoxShape3D + BlobShadow +
## deterministic PSX livery without instantiating RigidBody3D / Audio / VFX.
## Supports incident states: "parked", "smoke_dnf", "rollover", "puncture_repair".

const REGISTRY_PATH := "res://data/vehicles/registry.json"
const SPAWN_CLEARANCE_M := 0.02
const WHEEL_MAP := {
	"WheelFrontLeft": "front_left",
	"WheelFrontRight": "front_right",
	"WheelRearLeft": "rear_left",
	"WheelRearRight": "rear_right",
}
const WHEEL_ORDER := ["WheelFrontLeft", "WheelFrontRight", "WheelRearLeft", "WheelRearRight"]

const VehicleLiveryScript := preload("res://scripts/rally/rally_vehicle_livery.gd")
const ObjectMaterial := preload("res://scripts/rally/rally_object_psx_material.gd")
const TIRE_SMOKE := preload("res://assets/vfx/cmr4/smoke_01.png")
const PARTICLE_SHADER := preload("res://shaders/vfx/particle_alpha.gdshader")
const MARSHAL_TEX := preload("res://assets/rally/stage_markers/marshal.png")

static var _registry_cache: Dictionary = {}
static var _blob_shadow_tex: ImageTexture = null


static func load_registry(force_reload: bool = false) -> Dictionary:
	if not force_reload and not _registry_cache.is_empty():
		return _registry_cache
	if not FileAccess.file_exists(REGISTRY_PATH):
		push_warning("RallyStaticCarFactory: registry not found at " + REGISTRY_PATH)
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(REGISTRY_PATH))
	if parsed is Dictionary:
		_registry_cache = parsed
		return _registry_cache
	return {}


static func resolve_registry_entry(vehicle_id: String, registry: Dictionary = {}) -> Dictionary:
	var reg := registry if not registry.is_empty() else load_registry()
	var vehicles: Variant = reg.get("vehicles", {})
	if not (vehicles is Dictionary):
		return {}
	var vdict := vehicles as Dictionary
	if vdict.has(vehicle_id):
		var entry: Variant = vdict[vehicle_id]
		if entry is Dictionary:
			return entry as Dictionary
	var lowered := vehicle_id.strip_edges().to_lower()
	for k in vdict:
		var candidate: Variant = vdict[k]
		if candidate is Dictionary:
			if str(k).to_lower() == lowered or str((candidate as Dictionary).get("Id", "")).to_lower() == lowered:
				return candidate as Dictionary
	return {}


static func choose_livery_id(driver_id: String, used_liveries: Array[String] = []) -> String:
	var all := VehicleLiveryScript.get_liveries()
	if all.is_empty():
		return VehicleLiveryScript.DEFAULT_LIVERY_ID
	var start_idx := absi(hash("cdi_start_queue_livery::" + driver_id)) % all.size()
	for offset in all.size():
		var lid := str((all[(start_idx + offset) % all.size()] as Dictionary).get("id", ""))
		if not lid.is_empty() and not used_liveries.has(lid):
			return lid
	return str((all[start_idx] as Dictionary).get("id", VehicleLiveryScript.DEFAULT_LIVERY_ID))


static func spawn_car(
	parent: Node3D,
	rival: Dictionary,
	node_name: String,
	surface_pos: Vector3,
	car_forward: Vector3,
	surface_up: Vector3,
	collision_layer_mask: int,
	livery_id: String,
	options: Dictionary = {}
) -> StaticBody3D:
	var vehicle_id := str(rival.get("vehicle_id", ""))
	var reg_entry := resolve_registry_entry(vehicle_id)
	if reg_entry.is_empty():
		push_warning("RallyStaticCarFactory: unknown vehicle_id=" + vehicle_id)
		return null

	var scene_name := str(reg_entry.get("Scene", ""))
	var scene_path := "res://scenes/rally/%s.tscn" % scene_name
	if scene_name.is_empty() or not ResourceLoader.exists(scene_path):
		push_warning("RallyStaticCarFactory: missing vehicle scene " + scene_path)
		return null

	var packed := load(scene_path) as PackedScene
	if packed == null:
		return null

	var assets_rel := str(reg_entry.get("Assets", ""))
	var manifest := _read_json("res://assets/rally/%s/manifest.json" % assets_rel)
	var mode := str(options.get("mode", "parked"))
	var collision_role := str(options.get("collision_role", "rival_static_car"))

	var body := StaticBody3D.new()
	body.name = node_name
	body.collision_layer = collision_layer_mask
	body.collision_mask = 0
	body.set_meta("collision_role", collision_role)
	body.set_meta("driver_id", str(rival.get("id", "")))
	body.set_meta("vehicle_id", vehicle_id)
	body.set_meta("start_position_order", int(rival.get("position", 0)))
	body.set_meta("incident_kind", mode)

	# Instantiate source vehicle outside the tree so RigidBody3D / Audio / VFX never run.
	var temp_vehicle := packed.instantiate()
	var chassis := temp_vehicle.get_node_or_null("Chassis")
	if chassis != null:
		temp_vehicle.remove_child(chassis)
		chassis.owner = null
		body.add_child(chassis)

	var wheel_pivots: Dictionary = manifest.get("wheel_pivots", {}) as Dictionary
	var lowest := INF
	var wheel_nodes: Dictionary = {}
	var wheel_radii: Dictionary = {}
	for wname in WHEEL_MAP:
		var pivot := temp_vehicle.get_node_or_null(NodePath(wname)) as Node3D
		if pivot == null:
			continue
		temp_vehicle.remove_child(pivot)
		pivot.owner = null
		body.add_child(pivot)
		var wheel_key := str(WHEEL_MAP[wname])
		var wp: Variant = wheel_pivots.get(wheel_key, {})
		var radius := 0.30
		if wp is Dictionary:
			var c: Variant = (wp as Dictionary).get("center_metres", {})
			if c is Dictionary:
				pivot.position = Vector3(float(c.get("x", 0.0)), float(c.get("y", 0.0)), float(c.get("z", 0.0)))
			radius = float((wp as Dictionary).get("radius_metres", 0.30))
			lowest = minf(lowest, pivot.position.y - radius)
		wheel_nodes[wname] = pivot
		wheel_radii[wname] = radius
		_make_wheel_matte(pivot)
	temp_vehicle.free()

	if not is_finite(lowest):
		lowest = 0.0

	var box_info := _compute_collision_box(assets_rel, manifest)
	var box_size: Vector3 = box_info["size"]
	var box_center: Vector3 = box_info["center"]
	var box := BoxShape3D.new()
	box.size = box_size
	var col_shape := CollisionShape3D.new()
	col_shape.name = "BodyCollision"
	col_shape.shape = box
	col_shape.position = box_center
	body.add_child(col_shape)

	var right_axis := car_forward.cross(surface_up).normalized()
	if right_axis.length_squared() < 0.001:
		right_axis = Vector3.RIGHT
	var forward_axis := surface_up.cross(right_axis).normalized()
	var car_basis := Basis(right_axis, surface_up, -forward_axis)
	var car_origin := surface_pos + surface_up * (SPAWN_CLEARANCE_M - lowest)

	if mode == "rollover":
		var rng := RandomNumberGenerator.new()
		rng.seed = hash("rollover::" + str(rival.get("id", "")) + "::" + node_name)
		var side_sign := -1.0 if rng.randf() < 0.5 else 1.0
		var full_flip := rng.randf() < 0.65
		var roll_deg := (rng.randf_range(164.0, 180.0) if full_flip else rng.randf_range(96.0, 118.0)) * side_sign
		car_basis = car_basis * Basis(Vector3.FORWARD, deg_to_rad(roll_deg))
		# Rest roof or side panel cleanly on terrain instead of wheel bottoms.
		var rest_offset := (box_center.y + box_size.y * 0.45) if full_flip else (box_size.x * 0.46)
		car_origin = surface_pos + surface_up * maxf(0.25, rest_offset)
		body.set_meta("roll_angle_deg", roll_deg)
	elif mode == "puncture_repair":
		var wheel_idx := absi(hash("puncture_wheel::" + str(rival.get("id", "")))) % WHEEL_ORDER.size()
		var target_wname: String = WHEEL_ORDER[wheel_idx]
		var target_pivot: Node3D = wheel_nodes.get(target_wname, null) as Node3D
		var target_radius: float = float(wheel_radii.get(target_wname, 0.30))
		if target_pivot != null:
			var orig_pos := target_pivot.position
			var out_sign := -1.0 if orig_pos.x < 0.0 else 1.0
			var front_sign := -1.0 if orig_pos.z < 0.0 else 1.0
			# Slight jack tilt lifting the punctured corner.
			car_basis = car_basis * Basis(Vector3.FORWARD, deg_to_rad(-3.8 * out_sign)) * Basis(Vector3.RIGHT, deg_to_rad(-1.6 * front_sign))
			car_origin += surface_up * 0.06
			# Detach wheel onto the ground next to the hub, tilted at rest.
			target_pivot.position = Vector3(orig_pos.x + out_sign * 0.85, lowest + target_radius * 0.42, orig_pos.z + 0.15)
			target_pivot.rotation_degrees = Vector3(0.0, 18.0 * out_sign, 72.0 * out_sign)
			body.set_meta("detached_wheel", target_wname)
			_add_jack_and_crew(body, orig_pos, out_sign, lowest)
	else:
		# Standard blob shadow for upright parked / smoking cars.
		body.add_child(_create_blob_shadow(box_size))

	if mode == "smoke_dnf" or bool(options.get("smoke_100pct", false)):
		var smoke := _create_damage_smoke(manifest, box_size)
		body.add_child(smoke)

	# Queue the rival's paint before Chassis._ready() can request a default bake.
	var vehicles: Dictionary = load_registry()["vehicles"]
	var car_key := str(vehicles.find_key(reg_entry))
	VehicleLiveryScript.apply_to_vehicle(body, car_key, livery_id)
	parent.add_child(body)
	body.global_transform = Transform3D(car_basis, car_origin)
	return body


static func _add_jack_and_crew(body: StaticBody3D, hub_pos: Vector3, out_sign: float, lowest: float) -> void:
	# Compact dark-metal jack under the sill near the lifted wheel.
	var jack := MeshInstance3D.new()
	jack.name = "RoadsideJack"
	var jack_box := BoxMesh.new()
	jack_box.size = Vector3(0.18, 0.24, 0.26)
	var jack_mat := StandardMaterial3D.new()
	jack_mat.albedo_color = Color(0.16, 0.17, 0.19)
	jack_mat.roughness = 0.85
	jack_box.material = jack_mat
	jack.mesh = jack_box
	jack.position = Vector3(hub_pos.x * 0.82, lowest + 0.12, hub_pos.z * 0.72)
	body.add_child(jack)

	# Roadside crew/driver sprite working next to the wheel.
	var crew := Sprite3D.new()
	crew.name = "TireRepairCrew"
	crew.texture = MARSHAL_TEX
	crew.pixel_size = 1.45 / 48.0
	crew.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	crew.billboard = BaseMaterial3D.BILLBOARD_FIXED_Y
	crew.alpha_cut = SpriteBase3D.ALPHA_CUT_DISCARD
	crew.shaded = true
	var surf := StandardMaterial3D.new()
	surf.albedo_texture = MARSHAL_TEX
	surf.billboard_mode = BaseMaterial3D.BILLBOARD_FIXED_Y
	surf.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	surf.alpha_scissor_threshold = 0.5
	surf.cull_mode = BaseMaterial3D.CULL_DISABLED
	surf.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	crew.material_override = ObjectMaterial.from_standard(surf)
	crew.position = Vector3(hub_pos.x + out_sign * 1.15, lowest + (MARSHAL_TEX.get_height() * crew.pixel_size * 0.5), hub_pos.z - 0.35)
	body.add_child(crew)


static func _create_damage_smoke(manifest: Dictionary, box_size: Vector3) -> GPUParticles3D:
	var emitter := GPUParticles3D.new()
	emitter.name = "DamageSmoke100"
	emitter.emitting = true
	emitter.amount = 28
	emitter.lifetime = 1.25
	emitter.one_shot = false
	emitter.explosiveness = 0.0
	emitter.local_coords = false
	emitter.visibility_aabb = AABB(Vector3(-4.0, -2.0, -4.0), Vector3(8.0, 8.0, 8.0))
	emitter.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	var process := ParticleProcessMaterial.new()
	process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	process.emission_box_extents = Vector3(0.28, 0.08, 0.18)
	process.direction = Vector3.UP
	process.spread = 22.0
	process.initial_velocity_min = 0.85
	process.initial_velocity_max = 1.65
	process.damping_min = 0.25
	process.damping_max = 0.55
	process.gravity = Vector3(0.18, 0.85, 0.0)
	process.scale_min = 0.35
	process.scale_max = 1.10
	process.angle_min = -180.0
	process.angle_max = 180.0

	var curve := Curve.new()
	curve.max_value = 2.2
	curve.add_point(Vector2(0.0, 0.35))
	curve.add_point(Vector2(0.35, 1.0))
	curve.add_point(Vector2(1.0, 2.0))
	var curve_tex := CurveTexture.new()
	curve_tex.curve = curve
	process.scale_curve = curve_tex

	var grad := Gradient.new()
	grad.set_color(0, Color(0.76, 0.78, 0.80, 0.0))
	grad.add_point(0.12, Color(0.66, 0.68, 0.72, 0.72))
	grad.add_point(0.60, Color(0.52, 0.54, 0.58, 0.38))
	grad.set_color(1, Color(0.45, 0.47, 0.50, 0.0))
	var ramp := GradientTexture1D.new()
	ramp.gradient = grad
	process.color_ramp = ramp
	emitter.process_material = process

	var mat := ShaderMaterial.new()
	mat.shader = PARTICLE_SHADER
	mat.set_shader_parameter("soft_intersection_metres", 0.22)
	mat.set_shader_parameter("particle_texture", TIRE_SMOKE)
	mat.set_shader_parameter("body_exclusion_strength", 0.0)

	var quad := QuadMesh.new()
	quad.size = Vector2(0.95, 0.95)
	quad.material = mat
	emitter.draw_pass_1 = quad

	var layout := "front"
	var src_var: Variant = manifest.get("source", {})
	if src_var is Dictionary:
		var recipe_var: Variant = (src_var as Dictionary).get("recipe", {})
		if recipe_var is Dictionary:
			layout = str((recipe_var as Dictionary).get("engine_layout", "front")).to_lower()
	var z_off := (box_size.z * 0.32) if layout in ["rear", "mid"] else (-box_size.z * 0.34)
	emitter.position = Vector3(0.0, 0.58, z_off)
	return emitter


static func _compute_collision_box(assets_rel: String, manifest: Dictionary) -> Dictionary:
	var col_meta: Variant = manifest.get("collision", {})
	var col_rel := str((col_meta as Dictionary).get("path", "collision.json")) if col_meta is Dictionary else "collision.json"
	var col_doc := _read_json("res://assets/rally/%s/%s" % [assets_rel, col_rel])
	var hulls: Variant = col_doc.get("hulls", [])
	if hulls is Array and not (hulls as Array).is_empty():
		var min_v := Vector3(INF, INF, INF)
		var max_v := Vector3(-INF, -INF, -INF)
		var found := false
		for hull_var in hulls as Array:
			if not (hull_var is Dictionary):
				continue
			var pts: Variant = (hull_var as Dictionary).get("points", [])
			if not (pts is Array):
				continue
			for p_var in pts as Array:
				if p_var is Dictionary:
					var px := float((p_var as Dictionary).get("x", 0.0))
					var py := float((p_var as Dictionary).get("y", 0.0))
					var pz := float((p_var as Dictionary).get("z", 0.0))
					min_v.x = minf(min_v.x, px)
					min_v.y = minf(min_v.y, py)
					min_v.z = minf(min_v.z, pz)
					max_v.x = maxf(max_v.x, px)
					max_v.y = maxf(max_v.y, py)
					max_v.z = maxf(max_v.z, pz)
					found = true
		if found:
			var size := Vector3(
				maxf(max_v.x - min_v.x, 1.3),
				maxf(max_v.y - min_v.y, 1.0),
				maxf(max_v.z - min_v.z, 3.0)
			)
			var center := (min_v + max_v) * 0.5
			return {"size": size, "center": center}
	return {"size": Vector3(1.70, 1.25, 4.10), "center": Vector3(0.0, 0.72, 0.0)}


static func _make_wheel_matte(node: Node) -> void:
	if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
		var wheel_mesh := node as MeshInstance3D
		for surface in wheel_mesh.mesh.get_surface_count():
			var source := wheel_mesh.get_active_material(surface) as BaseMaterial3D
			if source == null and wheel_mesh.get_active_material(surface) != null:
				continue
			var matte := source.duplicate() as BaseMaterial3D if source != null else StandardMaterial3D.new()
			matte.roughness = 1.0
			matte.metallic = 0.0
			wheel_mesh.set_surface_override_material(surface, matte)
	for child in node.get_children():
		_make_wheel_matte(child)


static func _create_blob_shadow(box_size: Vector3) -> Decal:
	if _blob_shadow_tex == null:
		var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
		for y in 64:
			for x in 64:
				var u := (float(x) + 0.5) / 32.0 - 1.0
				var v := (float(y) + 0.5) / 32.0 - 1.0
				var d := sqrt(u * u + v * v)
				var alpha := clampf(1.0 - smoothstep(0.38, 1.0, d), 0.0, 1.0) * 0.88
				img.set_pixel(x, y, Color(0.0, 0.0, 0.0, alpha))
		_blob_shadow_tex = ImageTexture.create_from_image(img)
	var decal := Decal.new()
	decal.name = "BlobShadow"
	decal.size = Vector3(box_size.x * 1.25, 1.6, box_size.z * 1.15)
	decal.position = Vector3(0.0, -0.35, 0.0)
	decal.texture_albedo = _blob_shadow_tex
	decal.upper_fade = 0.05
	decal.lower_fade = 0.35
	decal.cull_mask = 1
	return decal


static func _read_json(path: String) -> Dictionary:
	if path.is_empty() or not FileAccess.file_exists(path):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed as Dictionary if parsed is Dictionary else {}
