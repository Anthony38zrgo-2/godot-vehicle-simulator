class_name RallyEscortVehicle
extends RigidBody3D

signal backfire_triggered
signal tyre_contact_impact(wheel_index: int, strength: float)

const PROFILE_PATH := "res://data/vehicles/ford-escort-rs2000/vehicle.json"
const ASSET_MANIFEST_PATH := "res://assets/rally/ford_escort_rs2000_1971/manifest.json"
const COLLISION_PATH := "res://assets/rally/ford_escort_rs2000_1971/ford_escort_rs2000_1971_collision.json"
const DEFAULT_STEERING_SPEED := 5.0
const WHEEL_PIVOT_NAMES := ["WheelFrontLeft", "WheelFrontRight", "WheelRearLeft", "WheelRearRight"]

@export var rally_profile_path: String = PROFILE_PATH
@export var asset_manifest_path: String = ASSET_MANIFEST_PATH
@export var rally_collision_path: String = COLLISION_PATH
@export var cockpit_camera_enabled: bool = true
@export_group("Dreamcast Vehicle Aesthetics")
@export var dreamcast_car_visuals: bool = true
@export var dc_shader_materials: bool = false
@export_range(0.0, 1.0) var dc_reflectivity: float = 0.10
@export_range(0.0, 1.0) var dc_vertex_snap: float = 0.0
@export var dc_enable_blob_shadow: bool = true
@export var dc_blob_shadow_size: Vector2 = Vector2(2.25, 4.85)
@export var dc_blob_shadow_opacity: float = 0.92

const DC_SHADER := preload("res://shaders/vehicle/vehicle_dreamcast.gdshader")
const _ShaderMaterialFactory := preload("res://scripts/shaders/shader_material_factory.gd")
const VehicleLiveryScript := preload("res://scripts/rally/rally_vehicle_livery.gd")

var _blob_shadow_decal: Decal = null
var selected_livery_id: String = ""

var simulation := FordRallyVehicleSimulation.new()
var tire_inventory = preload("res://scripts/rally/rally_tire_inventory.gd").new()
# PolÃ­tica de temperatura de salida del compuesto (tire_rules del evento).
var start_temperature_policy: String = "selected_compound_optimum"
const TIRE_STATE_KEYS := ["surface_c", "tread_c", "tread_zones_c", "carcass_c", "gas_c", "pressure_bar_gauge", "pressure_reference_bar_gauge", "pressure_reference_temp_c", "wear_fraction", "thermal_damage_fraction", "pressure_loss_fraction", "leak_per_second", "rim_deformation", "carcass_failure"]
var rally_profile: Dictionary = {}
var rally_asset_manifest: Dictionary = {}
var driving_assistance_state: Dictionary = {
	"traction_control": false,
	"stability": false,
	"anti_lock_brakes": false,
	"countersteer": false,
	"automatic_transmission": false,
}
var maximum_forward_gear: int = 0
var maximum_steering_angle: float = 0.0
var steering_speed: float = DEFAULT_STEERING_SPEED
var countersteer_speed: float = DEFAULT_STEERING_SPEED
var steering_speed_decay: float = 0.05
var steering_filter_start_kph: float = 20.0
var steering_filter_reference_kph: float = 65.0
var steering_filter_minimum_gain: float = 0.20
var steering_exponent: float = 1.0
var front_steering_ratio: float = 1.0
var rear_steering_ratio: float = 0.0
var throttle_input: float = 0.0
var brake_input: float = 0.0
var steering_input: float = 0.0:
	set(value):
		steering_input = value
		_gamepad_steering_active = false
var _gamepad_steering_active := false
var _gamepad_steering_stage := 0.0
var _gamepad_reversal_direction := 0.0
var _gamepad_steering_rise_s := 0.0
var _gamepad_steering_return_s := 0.0
var handbrake_input: float = 0.0
var clutch_input: float = 0.0
var throttle_amount: float = 0.0
var brake_amount: float = 0.0
var steering_amount: float = 0.0
var true_steering_amount: float = 0.0
var handbrake_amount: float = 0.0
var clutch_amount: float = 1.0
var automatic_transmission: bool = false
var is_shifting: bool = false
var traction_control_max_slip: float = 0.0
var enable_stability: bool = false
var stability_yaw_strength: float = 0.0
var countersteer_assist: float = 0.0
var steering_slip_assist: float = 0.0
var front_abs_spin_difference_threshold: float = INF
var rear_abs_spin_difference_threshold: float = INF
var last_impact_speed_metres_per_second: float = 0.0
var _physics_ready: bool = false
var _previous_impact_pose := Transform3D.IDENTITY
var _previous_impact_linear := Vector3.ZERO
var _previous_impact_angular := Vector3.ZERO
var _previous_impact_valid := false
var _reset_pending: bool = false
var _rescue_pose: Variant = null
@onready var _visual_damage := get_node_or_null("VisualDamage")
var _headlights_requested := false
var _headlights_broken := false
@onready var _headlights := get_node_or_null("Headlights") as Node3D
var _input_smoothing: Dictionary = {}
var _applied_fuel_mass_kg: float = -1.0

var current_gear: int:
	get:
		return simulation.powertrain_model.current_gear
	set(value):
		simulation.powertrain_model.set_gear(value)

var motor_rpm: float:
	get:
		return simulation.powertrain_model.engine_rpm

var idle_rpm: float:
	get:
		return simulation.powertrain_model.idle_rpm

var max_rpm: float:
	get:
		return simulation.powertrain_model.maximum_rpm

var speed: float:
	get:
		return linear_velocity.length()

var max_steering_angle: float:
	get:
		return maximum_steering_angle


func _ready() -> void:
	var manifest := _load_json_document(asset_manifest_path)
	if manifest.is_empty():
		push_error("Ford Rally asset manifest is unavailable: " + asset_manifest_path)
		set_physics_process(false)
		return
	rally_asset_manifest = manifest
	var result := simulation.configure(manifest, rally_profile_path)
	if not bool(result.get("ok", false)):
		push_error("Ford Rally profile configuration failed: " + str(result.get("error", "unknown error")))
		set_physics_process(false)
		return
	var collision_document := _load_json_document(rally_collision_path)
	if collision_document.is_empty():
		push_error("Rally collision document is unavailable: " + rally_collision_path)
		set_physics_process(false)
		return
	rally_profile = {
		"profile_id": result.get("profile_id", "ford_escort_rs2000_1971"),
		"domain_hashes": result.get("domain_hashes", {}),
	}
	simulation.dirt_radiator_enabled = (
		not bool(simulation.thermal_model.engine_config.get("air_cooled", false))
		and str(rally_profile.profile_id) not in ["porsche_911_24s", "rt-porsche-356b-2000gs"]
	)
	apply_vehicle_properties()
	# Lighter unsprung assemblies can require a faster world step than the Ford.
	# Banco de estabilidad (Â§5): comparar primero a la frecuencia de producciÃ³n
	# de cada perfil y repetir a 60/120/240 Hz como diagnÃ³stico, controlando la
	# frecuencia efectiva y con parÃ¡metros fijos. Medir altura de reposo,
	# frecuencia y decaimiento de la oscilaciÃ³n, pico de carga y activaciÃ³n de
	# lÃ­mites. Exigir mejora medible y repetir casos de producciÃ³n antes de
	# cambiar frecuencia o mÃ©todo de integraciÃ³n; abrir un cambio separado por
	# cada correcciÃ³n fÃ­sica que justifiquen las mediciones.
	build_collision_shapes(collision_document)
	bind_wheel_visuals()
	if dreamcast_car_visuals:
		_apply_dreamcast_vehicle_visuals()
	if not selected_livery_id.is_empty():
		VehicleLiveryScript.apply_to_vehicle(self, "", selected_livery_id)
	_bind_dirt_meshes()
	simulation.create_wheel_contact_casts(self)
	add_to_group("rally_vehicle")
	contact_monitor = true
	max_contacts_reported = 8
	if not body_entered.is_connected(record_impact):
		body_entered.connect(record_impact)
	_physics_ready = true
	if rally_profile_path == "res://data/vehicles/lancia-fulvia/vehicle.json":
		_landing_trace = preload("res://scripts/rally/landing_trace.gd").new()
	print("RALLY_VEHICLE_PROFILE_READY id=", rally_profile.profile_id, " sprung_mass_kg=", mass, " vehicle_mass_kg=", simulation.mass_model.resolve(simulation.mass_model.fuel_initial_kg).vehicle_total_mass_kg, " contact_type=ShapeCast3D shape_count=4")


func apply_vehicle_properties() -> void:
	var steering: Dictionary = simulation.domains.get("steering", {}).get("steering", {})
	maximum_steering_angle = simulation.maximum_steering_angle_rad
	steering_exponent = simulation.steering_exponent
	steering_speed = float(steering.get("steering_speed", DEFAULT_STEERING_SPEED))
	countersteer_speed = steering_speed
	steering_speed_decay = float(steering.get("steering_speed_decay", 0.0))
	steering_filter_start_kph = maxf(float(steering.get("speed_filter_start_kph", 20.0)), 0.0)
	steering_filter_reference_kph = maxf(float(steering.get("speed_filter_reference_kph", 65.0)), 1.0)
	steering_filter_minimum_gain = clampf(float(steering.get("speed_filter_minimum_gain", 0.20)), 0.05, 1.0)
	front_steering_ratio = simulation.front_steering_ratio
	rear_steering_ratio = simulation.rear_steering_ratio
	var aids: Dictionary = simulation.domains.get("driving_assistance", {}).get("aids", {})
	_input_smoothing = {
		"enabled": bool(aids.get("input_smoothing_enabled", false)),
		"throttle": float(aids.get("input_smoothing_throttle_rate", 0.0)),
		"brake": float(aids.get("input_smoothing_brake_rate", 0.0)),
		"steering": float(aids.get("input_smoothing_steering_rate", 0.0)),
	}
	var bindings := get_node_or_null("/root/InputBindings")
	var input_profile: InputProfile = bindings.input_profile if bindings != null else null
	if input_profile != null and input_profile.is_valid() and input_profile.pedal_smoothing_speed_per_second >= 0.0:
		var pedal_rate := input_profile.pedal_smoothing_speed_per_second
		_input_smoothing["enabled"] = pedal_rate > 0.0
		_input_smoothing["throttle"] = pedal_rate
		_input_smoothing["brake"] = pedal_rate
	var fuel := simulation.mass_model.fuel_initial_kg
	var mass_state: Dictionary = simulation.mass_model.resolve(fuel)
	_apply_resolved_mass(mass_state)
	_applied_fuel_mass_kg = fuel
	can_sleep = false
	sleeping = false
	continuous_cd = true
	linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	linear_damp = 0.0
	angular_damp = 0.0
	collision_layer = 2
	collision_mask = 1
	physics_material_override = PhysicsMaterial.new()
	physics_material_override.friction = 0.35
	physics_material_override.bounce = 0.0
	automatic_transmission = simulation.powertrain_model.automatic_transmission
	maximum_forward_gear = simulation.powertrain_model.maximum_forward_gear
	driving_assistance_state["automatic_transmission"] = automatic_transmission


func apply_setup_values(values: Dictionary) -> Dictionary:
	var effective := values.duplicate(true)
	var session := get_parent()
	var retained_fuel := simulation.thermal_model.fuel_remaining_litres
	var preserve_fuel := session != null and session.has_method("may_refuel") and not bool(session.call("may_refuel"))
	if preserve_fuel:
		effective["fuel.initial_kg"] = simulation.thermal_model.fuel_remaining_litres * simulation.mass_model.fuel_density_kg_per_litre
	var result := simulation.apply_setup_values(effective)
	if not bool(result.get("ok", false)):
		return result
	set_automatic_transmission(automatic_transmission)
	if preserve_fuel:
		simulation.thermal_model.fuel_remaining_litres = retained_fuel
		result.values["fuel.initial_kg"] = retained_fuel * simulation.mass_model.fuel_density_kg_per_litre
	maximum_steering_angle = simulation.maximum_steering_angle_rad
	var steering: Dictionary = simulation.domains.get("steering", {}).get("steering", {})
	steering_speed = float(steering.get("steering_speed", steering_speed))
	countersteer_speed = steering_speed
	var fuel_kg := simulation.thermal_model.fuel_remaining_litres * simulation.mass_model.fuel_density_kg_per_litre
	_apply_resolved_mass(simulation.mass_model.resolve(fuel_kg))
	_applied_fuel_mass_kg = fuel_kg
	if tire_inventory != null and not tire_inventory.mounted.is_empty():
		sync_tire_inventory()
	return result


func service_new_tires(compound_id: String = "") -> void:
	var cid := str(compound_id) if str(compound_id) != "" else simulation.active_compound_id
	if cid == "":
		cid = "gravel_normal"
	set_tire_compound(cid)
	# Objetivos iniciales especÃ­ficos del compuesto (no 50/60 fijos para ambos).
	var tread_target := 50.0
	var carcass_target := 60.0
	if not simulation.thermal_model.active_compound.is_empty():
		tread_target = float(simulation.thermal_model.active_compound.get("tread_optimum_c", tread_target))
		carcass_target = float(simulation.thermal_model.active_compound.get("carcass_optimum_c", carcass_target))
	else:
		# Respaldo por eje (ya refleja el compuesto tras set_compound).
		tread_target = float(simulation.thermal_model.tire_config.get("optimal_tread_temperature_c", tread_target))
		carcass_target = float(simulation.thermal_model.tire_config.get("optimal_carcass_temperature_c", carcass_target))
	for index in 4:
		var state: Dictionary = simulation.thermal_model.tire_states[index]
		state.surface_c = tread_target
		state.tread_c = tread_target
		state.tread_zones_c = [tread_target, tread_target, tread_target]
		state.carcass_c = carcass_target
		state.gas_c = carcass_target
		state.wear_fraction = 0.0
		state.thermal_damage_fraction = 0.0
		# PresiÃ³n coherente con gas: conserva el reglaje frÃ­o y recalcula.
		var cold: Dictionary = (simulation.domains.get("tires", {}).get("tires", {}).get("pressure", {}) as Dictionary).get("cold_kpa_gauge", {})
		var key: String = ["FL", "FR", "RL", "RR"][index]
		var cold_bar := float(cold.get(key, 180.0)) / 100.0
		var ref_temp := float((simulation.domains.get("tires", {}).get("tires", {}).get("pressure", {}) as Dictionary).get("reference_temperature_c", 25.0))
		var atm := float((simulation.domains.get("tires", {}).get("tires", {}).get("pressure", {}) as Dictionary).get("atmospheric_pressure_kpa", 101.325)) / 100.0
		state.pressure_reference_bar_gauge = cold_bar
		state.pressure_reference_temp_c = ref_temp
		state.pressure_bar_gauge = maxf((cold_bar + atm) * (carcass_target + 273.15) / maxf(ref_temp + 273.15, 1.0) - atm, 0.0)
		simulation.thermal_model.tire_states[index] = state
		simulation.tire_model.states[index] = {
			"effective_slip_angle": 0.0, "effective_slip_ratio": 0.0,
			"post_peak_decay_lat": 0.0, "post_peak_decay_lon": 0.0,
			"contact_blend": 0.0, "surface_initialized": false,
			"surface_friction": 0.0, "surface_stiffness": 0.0,
			"surface_rolling": 0.0, "slip_angle": 0.0, "slip_ratio": 0.0,
			"combined_utilization": 0.0, "longitudinal_force": 0.0,
			"lateral_force": 0.0, "aligning_torque": 0.0,
			"friction_power": 0.0, "surface": "Unknown",
		}


func set_tire_compound(compound_id: String) -> void:
	simulation.set_compound(compound_id)


func get_tire_compound() -> String:
	return simulation.active_compound_id


var wheel_rest_scales: Array[Vector3] = []
const SHOW_UNSEATED_WHEEL_DEFORMATION := false


func sync_wheel_visuals() -> void:
	simulation.update_wheel_visuals(steering_amount)
	if SHOW_UNSEATED_WHEEL_DEFORMATION:
		_update_unseated_wheel_visuals()


func _update_unseated_wheel_visuals() -> void:
	for i in wheel_rest_scales.size():
		var pivot := simulation.wheel_visual_pivots[i]
		var rest_scale := wheel_rest_scales[i]
		if tire_is_unseated(simulation.thermal_model.tire_states[i]):
			# Compress on the vertical axis after wheel spin, keeping the bottom near the road.
			pivot.scale = rest_scale * Vector3(1.08, 0.78, 1.0)
			pivot.position.y -= simulation.wheel_radii[i] * 0.22
		else:
			pivot.scale = rest_scale


func bind_wheel_visuals() -> void:
	wheel_rest_scales.clear()
	var pivots: Array[Node3D] = []
	var visuals: Array[Node3D] = []
	for node_name in WHEEL_PIVOT_NAMES:
		var pivot := get_node_or_null(NodePath(node_name)) as Node3D
		if pivot == null:
			push_error("Missing wheel visual pivot: " + node_name)
			return
		pivots.append(pivot)
		wheel_rest_scales.append(pivot.scale)
		visuals.append(pivot.get_node("WheelVisual") as Node3D)
		_make_wheel_matte(visuals.back())
		pivot.position = simulation.wheel_positions_local[pivots.size() - 1]
	simulation.bind_wheel_visuals(pivots, visuals)


func _make_wheel_matte(node: Node) -> void:
	if node is MeshInstance3D and node.mesh != null:
		var wheel_mesh := node as MeshInstance3D
		for surface in wheel_mesh.mesh.get_surface_count():
			var source := wheel_mesh.get_active_material(surface) as BaseMaterial3D
			if source == null and wheel_mesh.get_active_material(surface) != null:
				continue
			var matte := source.duplicate() as BaseMaterial3D if source != null else StandardMaterial3D.new()
			matte.roughness = 1.0
			matte.metallic = 0.0
			matte.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
			matte.clearcoat_enabled = false
			if wheel_mesh.material_override != null:
				wheel_mesh.material_override = matte
				break
			wheel_mesh.set_surface_override_material(surface, matte)
	for child in node.get_children():
		_make_wheel_matte(child)


func build_collision_shapes(collision_document: Dictionary) -> void:
	# Keep the simplified chassis collision above the nominal wheel contact
	# plane; tire deflection otherwise makes the exported lower hull drag.
	var minimum_collision_y := simulation.wheel_positions_local[0].y - simulation.wheel_radii[0] + 0.14
	for hull_document in collision_document.get("hulls", []):
		var points := PackedVector3Array()
		for point_document in hull_document.get("points", []):
			points.append(Vector3(float(point_document.get("x", 0.0)), maxf(float(point_document.get("y", 0.0)), minimum_collision_y), float(point_document.get("z", 0.0))))
		if points.size() < 4:
			continue
		var shape := ConvexPolygonShape3D.new()
		shape.points = points
		var collision_shape := CollisionShape3D.new()
		collision_shape.name = "CollisionHull" + str(hull_document.get("identifier", "body")).capitalize()
		collision_shape.shape = shape
		add_child(collision_shape)
	for box_document in collision_document.get("boxes", []):
		var half_extents: Dictionary = box_document.get("half_extents", {})
		var box_shape := BoxShape3D.new()
		box_shape.size = Vector3(float(half_extents.get("x", 0.5)) * 2.0, float(half_extents.get("y", 0.5)) * 2.0, float(half_extents.get("z", 0.5)) * 2.0)
		var box_collision := CollisionShape3D.new()
		box_collision.name = "CollisionBox" + str(box_document.get("identifier", "body")).capitalize()
		box_collision.shape = box_shape
		var center: Dictionary = box_document.get("center", {})
		box_collision.position = Vector3(float(center.get("x", 0.0)), maxf(float(center.get("y", 0.0)), minimum_collision_y + float(half_extents.get("y", 0.5))), float(center.get("z", 0.0)))
		add_child(box_collision)


var _dirt_mesh_groups: Array[Array] = []
var _dirt_visual_states: Array[Vector2] = []
var _dirt_cockpit := false


func _bind_dirt_meshes() -> void:
	var chassis := get_node_or_null("Chassis") as Node3D
	if chassis == null:
		return
	var body_meshes := _dirt_meshes(chassis)
	var bounds := AABB()
	var has_bounds := false
	for mesh: MeshInstance3D in body_meshes:
		var mesh_bounds := (global_transform.affine_inverse() * mesh.global_transform) * mesh.get_aabb()
		bounds = bounds.merge(mesh_bounds) if has_bounds else mesh_bounds
		has_bounds = true
	_dirt_mesh_groups.append(body_meshes)
	var centers := simulation.wheel_positions_local
	var wheel_z := Vector4.ZERO
	for i in 4:
		wheel_z[i] = (centers[i].z - bounds.position.z) / maxf(bounds.size.z, 0.001)
	var axles := Vector4((wheel_z.x + wheel_z.z) * 0.5, signf(wheel_z.x - wheel_z.z), signf(centers[0].x - centers[1].x), 0.0)
	for mesh: MeshInstance3D in body_meshes:
		_set_dirt_coordinates(mesh, global_transform.affine_inverse() * mesh.global_transform, bounds)
		mesh.set_instance_shader_parameter("dirt_axles", axles)
		mesh.set_instance_shader_parameter("dirt_wheel_z", wheel_z)
	for pivot in simulation.wheel_visual_pivots:
		var meshes := _dirt_meshes(pivot) if is_instance_valid(pivot) else []
		_dirt_mesh_groups.append(meshes)
		for mesh: MeshInstance3D in meshes:
			_set_dirt_coordinates(mesh, Transform3D.IDENTITY, mesh.get_aabb())


func _dirt_meshes(root: Node3D) -> Array:
	var meshes := root.find_children("*", "MeshInstance3D", true, false)
	if root is MeshInstance3D:
		meshes.push_front(root)
	return meshes


func _set_dirt_coordinates(mesh: MeshInstance3D, local: Transform3D, bounds: AABB) -> void:
	for axis in 3:
		var row := Vector4(local.basis.x[axis], local.basis.y[axis], local.basis.z[axis], local.origin[axis] - bounds.position[axis])
		mesh.set_instance_shader_parameter(["dirt_x", "dirt_y", "dirt_z"][axis], row / maxf(bounds.size[axis], 0.001))


func _sync_dirt_visuals() -> void:
	if _dirt_mesh_groups.size() != 5:
		return
	var states: Array[Vector2] = []
	for zone in simulation.dirt.ZONES:
		states.append(simulation.dirt.visual_state(zone))
	if _dirt_cockpit:
		for zone in [0, 5, 6]:
			states[zone] = Vector2.ZERO
	if states == _dirt_visual_states:
		return
	_dirt_visual_states = states
	var stages := Vector4(states[1].x, states[2].x, states[3].x, states[4].x)
	var mud := Vector4(states[1].y, states[2].y, states[3].y, states[4].y)
	for mesh: MeshInstance3D in _dirt_mesh_groups[0]:
		mesh.set_instance_shader_parameter("dirt_stage", Vector4(states[5].x, states[0].x, states[6].x, 0.0))
		mesh.set_instance_shader_parameter("dirt_mud", Vector4(states[5].y, states[0].y, states[6].y, 0.0))
		mesh.set_instance_shader_parameter("dirt_wheel_stage", Vector4.ZERO if _dirt_cockpit else stages)
		mesh.set_instance_shader_parameter("dirt_wheel_mud", mud)
	for i in 4:
		for mesh: MeshInstance3D in _dirt_mesh_groups[i + 1]:
			mesh.set_instance_shader_parameter("dirt_stage", Vector4(stages[i], 0.0, 0.0, 1.0))
			mesh.set_instance_shader_parameter("dirt_mud", Vector4(mud[i], 0.0, 0.0, 0.0))


func service_clean_dirt() -> void:
	simulation.dirt.service_clean()
	simulation.sync_dirt_factors()
	_sync_dirt_visuals()


func _physics_process(delta: float) -> void:
	_sync_dirt_visuals()
	if _reset_pending:
		freeze = false
		_reset_pending = false
	if not _physics_ready:
		return
	if _blob_shadow_decal != null:
		var target_mix := 0.35 if is_airborne() else 1.0
		_blob_shadow_decal.albedo_mix = lerpf(_blob_shadow_decal.albedo_mix, target_mix, clampf(delta * 12.0, 0.0, 1.0))
	sync_wheel_visuals()
	_sync_mass_from_fuel()
	var smoothing_enabled := bool(_input_smoothing.get("enabled", false))
	throttle_amount = _shape_input(throttle_amount, throttle_input, float(_input_smoothing.get("throttle", 0.0)), delta, smoothing_enabled)
	brake_amount = _shape_input(brake_amount, brake_input, float(_input_smoothing.get("brake", 0.0)), delta, smoothing_enabled)
	handbrake_amount = clampf(handbrake_input, 0.0, 1.0)
	# Attenuate the command before the existing steering exponent and Ackermann.
	# Tangential speed avoids reducing authority merely because the car is falling.
	var local_velocity := global_basis.inverse() * linear_velocity
	var planar_speed_kph := Vector2(local_velocity.x, local_velocity.z).length() * 3.6
	var excess_speed := maxf(planar_speed_kph - steering_filter_start_kph, 0.0)
	var steering_gain := maxf(steering_filter_minimum_gain, 1.0 / (1.0 + pow(excess_speed / steering_filter_reference_kph, 2.0)))
	var steering_target := clampf(steering_input, -1.0, 1.0) * steering_gain
	if _gamepad_steering_active:
		_advance_gamepad_steering(steering_target, delta)
	else:
		var returning := absf(steering_target) < absf(steering_amount)
		var steering_rate := countersteer_speed if returning else steering_speed / (1.0 + steering_speed_decay * planar_speed_kph / 3.6)
		steering_amount = move_toward(steering_amount, steering_target, maxf(steering_rate, 0.0) * steering_gain * delta)
	true_steering_amount = steering_amount * maximum_steering_angle
	_update_clutch_input()
	is_shifting = simulation.powertrain_model.shift_remaining_seconds > 0.0


func _update_clutch_input() -> void:
	clutch_amount = 1.0 - clampf(clutch_input, 0.0, 1.0)
	# During an upshift the gearbox opens the clutch itself. Reporting neutral
	# as a pedal press here would override the automatic throttle cut.
	if simulation.powertrain_model.shift_is_upshift:
		return
	var auto_clutch: bool = bool(simulation.domains.get("driving_assistance", {}).get("aids", {}).get("auto_clutch_default_enabled", false))
	if auto_clutch and clutch_input <= 0.0:
		clutch_amount = 0.0 if current_gear == 0 else 1.0
	if automatic_transmission and speed < 1.0 and brake_amount > 0.0 and throttle_amount > 0.1 and current_gear == 0:
		clutch_amount = 0.0


func set_gamepad_steering_input(value: float, rise_s: float, return_s: float) -> void:
	if not _gamepad_steering_active:
		_gamepad_steering_stage = steering_amount
		_gamepad_reversal_direction = 0.0
	steering_input = value
	_gamepad_steering_active = true
	_gamepad_steering_rise_s = rise_s
	_gamepad_steering_return_s = return_s


func _advance_gamepad_steering(target: float, delta: float) -> void:
	var direction := signf(target)
	if target * steering_amount < 0.0:
		_gamepad_reversal_direction = direction
	elif direction != _gamepad_reversal_direction or absf(steering_amount) >= absf(target) * 0.5:
		_gamepad_reversal_direction = 0.0
	# Carry the fast response through center until useful opposite steering builds.
	var reversing := _gamepad_reversal_direction != 0.0
	var returning := reversing or absf(target) < absf(steering_amount)
	var response_s := _gamepad_steering_return_s if returning else _gamepad_steering_rise_s
	# Keep the internal state between the output and the new target after a stick change.
	var stage := clampf(_gamepad_steering_stage, minf(steering_amount, target), maxf(steering_amount, target))
	# Exact step for two identical first-order filters. (1 + x) exp(-x) = 0.1 at x = 3.88972.
	# Vehicle tuning can slow the common gamepad response.
	var vehicle_rate_scale := clampf(steering_speed / DEFAULT_STEERING_SPEED, 0.0, 1.0)
	var step := 3.88972 * delta * vehicle_rate_scale / response_s
	var decay := exp(-step)
	_gamepad_steering_stage = target + (stage - target) * decay
	var next := target + (steering_amount - target + (stage - target) * step) * decay
	if absf(target - next) < 0.0001:
		_gamepad_steering_stage = target
		next = target
	steering_amount = next


func _shape_input(previous: float, target: float, rate: float, delta: float, enabled: bool) -> float:
	var clamped_target := clampf(target, 0.0, 1.0)
	if not enabled or rate <= 0.0:
		return clamped_target
	return move_toward(previous, clamped_target, rate * delta)


func _sync_mass_from_fuel() -> void:
	var fuel_mass := simulation.thermal_model.fuel_remaining_litres * simulation.mass_model.fuel_density_kg_per_litre
	if absf(fuel_mass - _applied_fuel_mass_kg) < 0.01:
		return
	_apply_resolved_mass(simulation.mass_model.resolve(fuel_mass))
	_applied_fuel_mass_kg = fuel_mass


func _apply_resolved_mass(mass_state: Dictionary) -> void:
	mass = float(mass_state.get("mass_kg", 1.0))
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = mass_state.get("center_of_mass", Vector3.ZERO)
	inertia = mass_state.get("inertia", Vector3.ONE)
	if simulation != null and simulation.unsprung_rig != null and mass_state.has("inertia_tensor") and mass_state["inertia_tensor"] is Basis:
		simulation.unsprung_rig.set_local_inertia_tensor(mass_state["inertia_tensor"])


var body_contact_audio: Dictionary = {}
var body_contact_vfx: Array[Dictionary] = []
var _prev_body_contact_count: int = 0
const ALIGNMENT_VERTICAL_START_MS := 4.5
const ALIGNMENT_VERTICAL_FULL_MS := 9.0
const ALIGNMENT_VERTICAL_MIN_DV := 0.8
const ALIGNMENT_VERTICAL_MAX_DAMAGE := 0.15
var _belly_alignment_peak := 0.0
var _belly_alignment_wheel := -1
var _belly_peak := 0.0
var _belly_quiet := 0.0
var _landing_guard := 0.0
var _is_airborne: bool = false
var _airborne_fall_speed: float = 0.0
# Daño de chasis simcade: cada obstáculo abre una ventana de contacto donde
# la velocidad de aproximación se captura antes de que Jolt la resuelva y el
# impulso se acumula; cada zona aplica solo el incremento sobre su pico
# reciente (que se rearma con el tiempo), así un roce largo con un guardarraíl
# o rebotes sucesivos no multiplican el daño.
const OBSTACLE_CAPTURE_SECONDS := 0.12
const OBSTACLE_FORGET_SECONDS := 0.15
var _obstacle_tracks: Dictionary = {}
var _zone_impact_peak: Dictionary = {}
var _wheel_impact_peak: Array[float] = [0.0, 0.0, 0.0, 0.0]
var _wheel_quiet_frames: Array[int] = [0, 0, 0, 0]
## DiagnÃ³stico Q4 (solo sonda, OFF por defecto): impulso vertical de los
## contactos de carrocerÃ­a (bajos) en el tick. Permite cerrar el balance axial
## sin atribuir a la suspensiÃ³n lo que aporta el contacto del chasis con el
## suelo. No altera daÃ±o, audio ni VFX.
var diagnostic_body_contacts_enabled := false
var _landing_trace: RefCounted
var last_body_contact_vertical_impulse_ns := 0.0

## Traza de teletransporte (Â§2): Ãºltimo tick previo al reset, callback de
## rescate y primeros ticks posteriores (poses/velocidades de chasis y hubs,
## compresiÃ³n, velocidad relativa del amortiguador, fuerza y carga radial).
## Comparar la primera muestra vÃ¡lida con un vehÃ­culo reciÃ©n colocado en el
## mismo destino y estado inicial para separar asentamiento por gravedad o
## contacto del arrastre de estado previo.
var _teleport_trace_ticks: int = 0


func _log_teleport(stage: String, pose: Transform3D) -> void:
	# Todo en flotantes/arrays para un JSON robusto (sin Vector3 directos).
	# 1DOF: recorridos/velocidades escalares + muestras H/vH, sin nodos.
	var travels: Array = []
	var vels: Array = []
	for i in 4:
		travels.append(float(simulation.unsprung_rig.q[i]) if i < simulation.unsprung_rig.q.size() else 0.0)
		vels.append(float(simulation.unsprung_rig.u[i]) if i < simulation.unsprung_rig.u.size() else 0.0)
	var cv: Vector3 = state_linear_velocity_safe()
	print(
		"RALLY_TELEPORT ",
		JSON.stringify(
			{
				"stage": stage,
				"generation": simulation.session_generation,
				"pose_origin": [pose.origin.x, pose.origin.y, pose.origin.z],
				"pose_yaw": [pose.basis.z.x, pose.basis.z.z],
				"chassis_vel": [cv.x, cv.y, cv.z],
				"q": travels,
				"u": vels,
				"suspension": simulation.sample_suspension_trace(),
				"tick": simulation.sample_tick_trace(),
			}
		),
	)


func state_linear_velocity_safe() -> Vector3:
	# Lectura tolerante fuera de _integrate_forces (nodo) para la traza.
	return linear_velocity


func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	body_contact_vfx.clear()
	if not _physics_ready or freeze:
		_previous_impact_valid = false
		return
	if _rescue_pose is Transform3D:
		if _landing_trace != null:
			_landing_trace.reset()
		_previous_impact_valid = false
		var rescue_pose: Transform3D = _rescue_pose
		_log_teleport("rescue_callback_pre", rescue_pose)
		state.transform = rescue_pose
		state.linear_velocity = Vector3.ZERO
		state.angular_velocity = Vector3.ZERO
		_rescue_pose = null
		simulation.invalidate_contact_schedule()
		simulation.unsprung_rig.reset_at(state.transform, simulation.suspension_model)
		simulation.wheel_loads.fill(0.0)
		simulation.wheel_slips.fill(Vector2.ZERO)
		simulation.wheel_contact_points.fill(state.transform.origin)
		simulation.wheel_contact_normals.fill(Vector3.UP)
		simulation.wheel_surfaces.fill("Unknown")
		_log_teleport("rescue_callback_post", state.transform)
		_teleport_trace_ticks = 3
		return
	var contact_count := state.get_contact_count()
	var body_vertical_impulse := 0.0
	var landing_speed_ms := 0.0
	_prev_body_contact_count = contact_count
	var impulse_peak := 0.0
	var scrape_power := 0.0
	var ground_drag_power := 0.0
	var belly_impulse := 0.0
	var belly_moment := Vector3.ZERO
	var belly_speed := 0.0
	var vertical_speed := 0.0
	var vertical_impulse := 0.0
	var vertical_moment := Vector3.ZERO
	var belly_work := 0.0
	# Strongest closing contact this frame: speed selects the impact tier
	# (<40 small, 40-70 medium, >70 large km/h) and the local position stages
	# the one-shot in 3D where the hit landed.
	var impact_speed_ms := 0.0
	var impact_position := Vector3.ZERO
	var lateral_impulse_peak := 0.0
	var lateral_speed_ms := 0.0
	var lateral_position := Vector3.ZERO

	var damage_doc: Dictionary = simulation.domains.get("damage", {})
	var wheel_cfg: Dictionary = damage_doc.get("wheel_collision", {})
	var visual_cfg: Dictionary = damage_doc.get("visual", {})
	var wheel_contacts: Array[bool] = [false, false, false, false]
	var wheel_speeds: Array[float] = [0.0, 0.0, 0.0, 0.0]
	var bumper_speeds: Array[float] = [0.0, 0.0, 0.0, 0.0]
	var wheel_lateral: Array[float] = [0.0, 0.0, 0.0, 0.0]
	var collision_cfg: Dictionary = damage_doc.get("collision", {})
	var min_col_speed := float(collision_cfg.get("minimum_speed_m_s", 4.0))
	var full_col_speed := float(collision_cfg.get("full_severity_speed_m_s", 23.0))
	var col_exponent := float(collision_cfg.get("severity_exponent", 1.2))
	var min_impulse_speed := float(collision_cfg.get("min_impulse_speed_m_s", 1.5))
	var min_impulse := mass * min_impulse_speed

	var body_contact_locals: Array[Vector3] = []
	var obstacle_impacts := {}
	var peak_vertical_ns := 0.0
	var peak_local := Vector3.ZERO
	var peak_collider := ""

	for index in contact_count:
		var contact_impulse := state.get_contact_impulse(index)
		var impulse := contact_impulse.length()
		impulse_peak = maxf(impulse_peak, impulse)
		if diagnostic_body_contacts_enabled or _landing_trace != null:
			body_vertical_impulse += contact_impulse.y
		# Godot PhysicsDirectBodyState3D devuelve normal, posiciones y velocidades
		# de contacto en espacio de MUNDO ("local" significa "en este cuerpo").
		var normal := state.get_contact_local_normal(index).normalized()
		var local_normal := state.transform.basis.transposed() * normal
		var velocity := state.get_contact_local_velocity_at_position(index) - state.get_contact_collider_velocity_at_position(index)
		var closing_speed := maxf(0.0, -velocity.dot(normal))
		var contact_local_pos := state.transform.affine_inverse() * state.get_contact_collider_position(index)
		var self_local_pos := state.transform.affine_inverse() * state.get_contact_local_position(index)
		if _landing_trace != null and contact_impulse.y > peak_vertical_ns:
			peak_vertical_ns = contact_impulse.y
			peak_local = self_local_pos
			var hit_node := state.get_contact_collider_object(index) as Node
			peak_collider = str(hit_node.get_path()) if is_instance_valid(hit_node) and hit_node.is_inside_tree() else ""
		body_contact_locals.append(contact_local_pos)

		var collider := state.get_contact_collider_object(index)
		var role := str(collider.get_meta("collision_role", "")) if (collider != null and collider.has_meta("collision_role")) else ""
		if collider != null and collider.has_meta("sign_impact"):
			var world_point := state.get_contact_collider_position(index)
			var against_anchor := maxf(0.0, -state.get_contact_local_velocity_at_position(index).dot(normal))
			var approach_speed := maxf(closing_speed, against_anchor + impulse / mass)
			var sign_mass := (collider as RigidBody3D).mass
			var reduced_mass := mass * sign_mass / (mass + sign_mass)
			_apply_sign_impact(collider, approach_speed, maxf(impulse, reduced_mass * approach_speed), normal, world_point, state.transform)
			continue
		if role == "fallen_sign":
			continue
		# Además de obstacle/barrier, las rocas, cunetas y taludes escarpados
		# fusionados en Terrain/Road (> ~44° respecto a la horizontal) cuentan como obstáculo.
		var is_obstacle: bool = (role in ["barrier", "obstacle"]) or (absf(normal.y) < 0.72)

		if is_obstacle and not wheel_cfg.is_empty():
			var wheel := _impact_wheel(contact_local_pos, wheel_cfg)
			if wheel < 0 and local_normal.z > 0.65 and contact_local_pos.z < simulation.wheel_positions_local[0].z:
				# The bumper sits ahead of the wheel contact zones. Transfer
				# the frontal load to the nearer front corner, or both at center.
				var pre_speed := closing_speed
				if _previous_impact_valid:
					var world_pt := state.get_contact_collider_position(index)
					var prev_com := _previous_impact_pose * center_of_mass
					var prev_vel := _previous_impact_linear + _previous_impact_angular.cross(world_pt - prev_com)
					pre_speed = maxf(pre_speed, -(prev_vel - state.get_contact_collider_velocity_at_position(index)).dot(normal))
				for front in 2:
					var x := contact_local_pos.x
					if absf(x) > 0.15 and signf(x) != signf(simulation.wheel_positions_local[front].x):
						continue
					wheel_contacts[front] = true
					if impulse >= float(wheel_cfg.minimum_impulse_ns) and pre_speed > bumper_speeds[front]:
						bumper_speeds[front] = pre_speed
			if wheel >= 0:
				wheel_contacts[wheel] = true
				var wheel_hit_speed := closing_speed
				if _previous_impact_valid:
					var world_pt := state.get_contact_collider_position(index)
					var prev_com := _previous_impact_pose * center_of_mass
					var prev_vel := _previous_impact_linear + _previous_impact_angular.cross(world_pt - prev_com)
					wheel_hit_speed = maxf(wheel_hit_speed, -(prev_vel - state.get_contact_collider_velocity_at_position(index)).dot(normal))
				if impulse >= float(wheel_cfg.minimum_impulse_ns) and wheel_hit_speed > wheel_speeds[wheel]:
					wheel_speeds[wheel] = wheel_hit_speed
					wheel_lateral[wheel] = absf(local_normal.x)

		# Only side-facing contacts contribute to generic collision sounds.
		# The horizontal normal component discounts vertical impulse on slopes.
		if absf(normal.y) < 0.5:
			var horizontal_fraction := Vector2(normal.x, normal.z).length()
			var lateral_impulse := impulse * horizontal_fraction
			if lateral_impulse > lateral_impulse_peak:
				lateral_impulse_peak = lateral_impulse
				lateral_speed_ms = closing_speed * horizontal_fraction
				lateral_position = self_local_pos
		if closing_speed > impact_speed_ms:
			impact_speed_ms = closing_speed
			impact_position = self_local_pos

		if _visual_damage != null and impulse >= min_impulse and closing_speed >= min_col_speed:
			if not is_obstacle and contact_local_pos.y > 0.92 and local_normal.y < -0.35:
				var visual_severity := pow(clampf((closing_speed - min_col_speed) / maxf(full_col_speed - min_col_speed, 0.001), 0.0, 1.0), col_exponent)
				_visual_damage.register_impact(contact_local_pos, local_normal, visual_severity, visual_cfg)

		if not is_obstacle and impulse >= min_impulse and closing_speed >= min_col_speed:
			_check_headlight_impact(contact_local_pos, local_normal, _collision_severity(closing_speed, collision_cfg), visual_cfg)

		if collider != null and not collision_cfg.is_empty() and is_obstacle:
			var approach := maxf(closing_speed, contact_impulse.dot(normal) / maxf(mass, 1.0))
			var world_point := state.get_contact_collider_position(index)
			if _previous_impact_valid:
				var previous_com := _previous_impact_pose * center_of_mass
				var previous_velocity := _previous_impact_linear + _previous_impact_angular.cross(world_point - previous_com)
				approach = maxf(approach, -(previous_velocity - state.get_contact_collider_velocity_at_position(index)).dot(normal))
			var hit_zone_raw := _resolve_impact_zone(contact_local_pos, local_normal)
			var key := "%d:%s" % [collider.get_instance_id(), hit_zone_raw]
			var event: Dictionary = obstacle_impacts.get(key, {"impulse": 0.0, "speed": 0.0, "position": contact_local_pos, "normal": local_normal, "zone": hit_zone_raw})
			event.impulse += impulse
			if approach > float(event.speed):
				event.speed = approach
				event.position = contact_local_pos
				event.normal = local_normal
				event.zone = hit_zone_raw
			obstacle_impacts[key] = event

		var tangent_speed := (velocity - normal * velocity.dot(normal)).length()
		var vfx_collider := state.get_contact_collider_object(index) as Node
		var vfx_surface := ""
		if vfx_collider != null:
			for group in ["Gravel", "Grass", "Dirt", "Sand", "Road", "Asphalt"]:
				if vfx_collider.is_in_group(group):
					vfx_surface = group
					break
		var underbody := not is_obstacle and local_normal.y > 0.55 and self_local_pos.y < 0.32
		if underbody and normal.y > 0.0 and (collider is StaticBody3D or role in ["terrain", "road"] or not vfx_surface.is_empty()):
			# Sum the manifold before thresholding so split contacts count once.
			var jn := maxf(contact_impulse.dot(normal), 0.0)
			if jn > 0.0:
				var approach := closing_speed
				var downward := -velocity.y
				if _previous_impact_valid:
					var arm := state.get_contact_local_position(index) - _previous_impact_pose * center_of_mass
					var prior := _previous_impact_linear + _previous_impact_angular.cross(arm)
					var relative := prior - state.get_contact_collider_velocity_at_position(index)
					approach = maxf(approach, -relative.dot(normal))
					downward = maxf(downward, -relative.y)
				# Horizontal motion against a slope must not count as a vertical landing.
				if downward > ALIGNMENT_VERTICAL_START_MS:
					var vertical_j := jn * normal.y
					vertical_impulse += vertical_j
					vertical_moment += self_local_pos * vertical_j
					vertical_speed = maxf(vertical_speed, downward)
				belly_impulse += jn
				belly_moment += self_local_pos * jn
				belly_speed = maxf(belly_speed, approach)
				var abrasion := 0.5 if vfx_surface in ["Grass", "Sand"] else 1.0
				belly_work += jn * maxf(tangent_speed - 0.5, 0.0) * abrasion
		body_contact_vfx.append({
			"position": state.get_contact_collider_position(index), "normal": normal,
			"impulse_ns": impulse, "speed_ms": closing_speed, "tangent_ms": tangent_speed,
			"surface": vfx_surface,
			"collision_role": role,
			"chassis_contact": true,
			"underbody_ground": underbody,
			"wood_impact": vfx_collider != null and bool(vfx_collider.get_meta("wood_impact", false)),
			"collider_name": str(vfx_collider.name).to_lower() if vfx_collider != null else "",
		})
		var force := impulse / maxf(state.step, 0.0001)
		if force > mass * 9.81 * 0.10 and tangent_speed > 0.5:
			var is_ground: bool = collider is Node and (role == "terrain" or (collider as Node).is_in_group("Gravel"))
			if is_ground:
				ground_drag_power += force * tangent_speed
			else:
				scrape_power += force * tangent_speed

	# Ventanas de contacto por obstáculo (ver _obstacle_tracks).
	var frame_dt := maxf(state.step, 0.0001)
	var zone_hits := {}
	for key in obstacle_impacts:
		var event: Dictionary = obstacle_impacts[key]
		var track: Dictionary = _obstacle_tracks.get(key, {"speed": 0.0, "impulse": 0.0, "age": 0.0, "quiet": 0.0, "position": event.position, "normal": event.normal})
		track.age = float(track.age) + frame_dt
		track.quiet = 0.0
		track.impulse = float(track.impulse) + float(event.impulse)
		if float(event.speed) > float(track.speed) + 1.5 and float(track.age) > OBSTACLE_CAPTURE_SECONDS:
			track.age = frame_dt
		if float(track.age) <= OBSTACLE_CAPTURE_SECONDS:
			if float(event.speed) >= float(track.speed):
				track.speed = float(event.speed)
				track.position = event.position
				track.normal = event.normal
		else:
			# Contacto sostenido (apoyado en piedra, rozando guardarraíl):
			# solo cuenta la aproximación viva, no la captura inicial.
			track.speed = float(event.speed)
			track.position = event.position
			track.normal = event.normal
		_obstacle_tracks[key] = track
		if float(track.impulse) < min_impulse or float(track.speed) < min_col_speed:
			continue
		var zone := _resolve_impact_zone(track.position, track.normal)
		var severity := clampf(_collision_severity(float(track.speed), collision_cfg) * _directional_collision_scale(zone, collision_cfg), 0.0, 1.0)
		if _visual_damage != null:
			_visual_damage.register_impact(track.position, track.normal, severity, visual_cfg)
		_check_headlight_impact(track.position, track.normal, severity, visual_cfg)
		if severity > float((zone_hits.get(zone, {}) as Dictionary).get("severity", 0.0)):
			zone_hits[zone] = {"severity": severity, "position": track.position}
	for key in _obstacle_tracks.keys():
		if not obstacle_impacts.has(key):
			var stale: Dictionary = _obstacle_tracks[key]
			stale.quiet = float(stale.quiet) + frame_dt
			if float(stale.quiet) > OBSTACLE_FORGET_SECONDS:
				_obstacle_tracks.erase(key)

	last_body_contact_vertical_impulse_ns = body_vertical_impulse if diagnostic_body_contacts_enabled else 0.0
	var rearm_s := maxf(float(collision_cfg.get("rearm_seconds", 0.6)), 0.05)
	for zone in _zone_impact_peak.keys():
		_zone_impact_peak[zone] = maxf(float(_zone_impact_peak[zone]) - frame_dt / rearm_s, 0.0)
	for zone in zone_hits:
		var hit: Dictionary = zone_hits[zone]
		var peak := float(_zone_impact_peak.get(zone, 0.0))
		var delta := float(hit.severity) - peak
		if delta <= 0.0:
			continue
		_zone_impact_peak[zone] = float(hit.severity)
		_apply_chassis_damage(zone, delta, (hit.position as Vector3).x, collision_cfg)

	_previous_impact_pose = state.transform
	_previous_impact_linear = state.linear_velocity
	_previous_impact_angular = state.angular_velocity
	_previous_impact_valid = true

	simulation.step(self, state, {
		"throttle": throttle_amount,
		"brake": brake_amount,
		"steering": steering_amount,
		"handbrake": handbrake_amount,
		"clutch": clutch_amount,
		"auto_clutch": bool(simulation.domains.get("driving_assistance", {}).get("aids", {}).get("auto_clutch_default_enabled", false)),
		"automatic_transmission": automatic_transmission,
	})

	if not wheel_cfg.is_empty():
		_collect_wheel_cast_impacts(state, wheel_contacts, wheel_speeds, wheel_cfg, wheel_lateral)
		_apply_wheel_impacts(wheel_contacts, wheel_speeds, wheel_cfg, wheel_lateral, bumper_speeds)

	# Airborne and landing detection combining wheels and chassis body contacts
	var wheels_in_contact: bool = false
	for i in 4:
		if simulation.suspension_model.contact_active[i]:
			wheels_in_contact = true
			break
	var is_touching_ground := wheels_in_contact or (contact_count > 0)
	if _landing_trace != null:
		_landing_trace.sample(state, simulation, is_touching_ground, _airborne_fall_speed,
			body_vertical_impulse, peak_vertical_ns, peak_local, peak_collider)
	if not is_touching_ground:
		_is_airborne = true
		_airborne_fall_speed = maxf(_airborne_fall_speed, maxf(0.0, -state.linear_velocity.y))
	elif _is_airborne:
		var landing_fall_speed := _airborne_fall_speed
		_is_airborne = false
		_airborne_fall_speed = 0.0
		if landing_fall_speed >= 2.5:
			landing_speed_ms = landing_fall_speed
			var landing_cfg: Dictionary = damage_doc.get("landing", {})
			if not landing_cfg.is_empty():
				var min_land_speed := float(landing_cfg.get("minimum_speed_m_s", 2.5))
				var full_land_speed := float(landing_cfg.get("full_severity_speed_m_s", 9.0))
				if landing_fall_speed >= min_land_speed and full_land_speed > min_land_speed:
					var land_zone := _resolve_landing_zone(body_contact_locals, state)
					var land_exponent := float(landing_cfg.get("severity_exponent", 1.0))
					var severity := pow(clampf((landing_fall_speed - min_land_speed) / (full_land_speed - min_land_speed), 0.0, 1.0), land_exponent)
					var max_rad := float(landing_cfg.get("maximum_radiator_damage", 0.10))
					var max_eng := float(landing_cfg.get("maximum_engine_damage", 0.08))
					var zone_weights: Dictionary = landing_cfg.get("zone_weights", {}).get(land_zone, {})
					var rad_dmg := severity * max_rad * float(zone_weights.get("radiator", 0.2))
					var eng_dmg := severity * max_eng * float(zone_weights.get("engine", 0.2))
					if severity > 0.0:
						_landing_guard = 0.15
					simulation.thermal_model.apply_damage(rad_dmg, eng_dmg, _air_cooling_impact_damage(landing_cfg, zone_weights, severity))

	if not collision_cfg.is_empty():
		if vertical_impulse > 0.0:
			_apply_vertical_alignment(vertical_speed, vertical_impulse / mass, vertical_moment / vertical_impulse)
		_update_underbody_damage(frame_dt, belly_impulse / mass, belly_speed, belly_work / mass, belly_moment / maxf(belly_impulse, 0.00001), collision_cfg)
	body_contact_audio = {"count": contact_count, "impulse_ns": impulse_peak, "lateral_impulse_ns": lateral_impulse_peak, "lateral_speed_kph": lateral_speed_ms * 3.6, "lateral_position": lateral_position, "impact_speed_kph": impact_speed_ms * 3.6, "impact_position": impact_position, "landing_speed_ms": landing_speed_ms, "belly_impulse_ns": belly_impulse, "belly_speed_ms": belly_speed, "scrape_power_w": scrape_power, "ground_drag_power_w": ground_drag_power, "height_m": state.transform.origin.y}
	# Primeros ticks tras teletransporte (Â§2): capturan el asentamiento por
	# gravedad/contacto sin arrastre previo. Aceptar cuando los hubs estÃ©n en
	# la pose esperada y la primera fuerza de amortiguador corresponda a la
	# velocidad relativa medida (ver traza del rig en el mismo tick).
	if _teleport_trace_ticks > 0:
		_teleport_trace_ticks -= 1
		_log_teleport("post_tick_%d" % (3 - _teleport_trace_ticks), state.transform)


func set_glass_cockpit_view(enabled: bool) -> void:
	_dirt_cockpit = enabled
	_dirt_visual_states.clear()
	_sync_dirt_visuals()
	if _visual_damage != null:
		_visual_damage.set_cockpit_view(enabled)


func set_stage_headlights(hour: float) -> void:
	_set_headlights_requested(hour >= 18.0 or hour < 6.0)


func toggle_headlights() -> void:
	_set_headlights_requested(not _headlights_requested)


func has_headlights() -> bool:
	return _headlights != null or _visual_damage != null


func headlights_damaged() -> bool:
	return _headlights_broken


func repair_headlights() -> bool:
	if not _headlights_broken:
		return false
	_headlights_broken = false
	if _visual_damage != null:
		var lamps: Array[String] = ["headlight_left", "headlight_right"]
		_visual_damage.repair_parts(lamps)
	_set_headlights_requested(_headlights_requested)
	return true


func _check_headlight_impact(point: Vector3, normal: Vector3, severity: float, config: Dictionary) -> void:
	if not has_headlights() or _headlights_broken:
		return
	if point.z < -1.25 and normal.z > 0.55 and normal.z > absf(normal.x) and severity >= float(config.get("headlight", 0.25)):
		_headlights_broken = true
		_set_headlights_requested(_headlights_requested)


func _set_headlights_requested(enabled: bool) -> void:
	_headlights_requested = enabled
	var lit := enabled and not _headlights_broken
	if _visual_damage != null:
		_visual_damage.set_headlights_requested(lit)
	elif _headlights != null:
		_headlights.visible = lit
	if simulation.published_state.get("damage") is Dictionary and has_headlights():
		simulation.published_state.damage["headlights"] = float(_headlights_broken)


func shift(delta_gears: int) -> void:
	if automatic_transmission:
		return
	simulation.powertrain_model.request_shift(delta_gears)


func set_automatic_transmission(enabled: bool) -> void:
	automatic_transmission = enabled
	simulation.powertrain_model.automatic_transmission = enabled
	driving_assistance_state["automatic_transmission"] = enabled
	simulation.reset_auto_shift()


func toggle_driving_assistance(assistance_name: String) -> Dictionary:
	if assistance_name == "automatic_transmission":
		set_automatic_transmission(not automatic_transmission)
	elif bool(simulation.assistance_available.get(assistance_name, false)):
		driving_assistance_state[assistance_name] = not bool(driving_assistance_state.get(assistance_name, false))
	match assistance_name:
		"traction_control":
			simulation.traction_control_enabled = bool(driving_assistance_state[assistance_name])
		"stability":
			enable_stability = bool(driving_assistance_state[assistance_name])
		"anti_lock_brakes":
			simulation.abs_enabled = bool(driving_assistance_state[assistance_name])
	return driving_assistance_state.duplicate(true)


# Normal impulse per kg (m/s) and abrasion proxy per kg (J/kg).
# The landing guard covers engine/cooling damage only. Keep one corner and
# charge only increases in peak damage during the same floor contact.
func _apply_vertical_alignment(speed: float, dv: float, pos: Vector3) -> void:
	if speed <= ALIGNMENT_VERTICAL_START_MS or dv < ALIGNMENT_VERTICAL_MIN_DV:
		return
	var suspension := simulation.suspension_model
	if simulation.wheel_positions_local.size() != 4 or suspension.axle_parameters.size() != 4:
		return
	var wheel := _belly_alignment_wheel
	if wheel < 0:
		var closest := INF
		for i in 4:
			var offset := simulation.wheel_positions_local[i] - pos
			var distance := offset.x * offset.x + offset.z * offset.z
			if distance < closest:
				closest = distance
				wheel = i
	if suspension.compression[wheel] < float(suspension.axle_parameters[wheel].bump_m):
		return
	var fraction := clampf(inverse_lerp(ALIGNMENT_VERTICAL_START_MS, ALIGNMENT_VERTICAL_FULL_MS, speed), 0.0, 1.0)
	var damage := ALIGNMENT_VERTICAL_MAX_DAMAGE * fraction * fraction
	if damage > _belly_alignment_peak:
		var alignment := simulation.alignment_collision_damage
		alignment[wheel] = minf(1.0, alignment[wheel] + (damage - _belly_alignment_peak))
		_belly_alignment_peak = damage
		_belly_alignment_wheel = wheel


func _reset_belly_peaks() -> void:
	_belly_peak = 0.0
	_belly_alignment_peak = 0.0
	_belly_alignment_wheel = -1


func _update_underbody_damage(dt: float, dv: float, speed: float, work: float, pos: Vector3, cfg: Dictionary) -> void:
	var guarded := _landing_guard > 0.0
	_landing_guard = maxf(0.0, _landing_guard - dt)
	if dv <= 0.10 * 9.81 * dt:
		_belly_quiet += dt
		if _belly_quiet >= 0.08:
			_reset_belly_peaks()
		return
	var zone := "front_underbody" if pos.z < -0.35 else "rear"
	if absf(pos.x) > 0.65:
		zone = "side"
	var severity := pow(clampf((maxf(speed, dv) - 0.8) / 5.2, 0.0, 1.0), 1.4) * smoothstep(0.10, 0.60, dv)
	var increment := maxf(severity - _belly_peak, 0.0)
	_belly_peak = maxf(_belly_peak, severity)
	if severity <= 0.0:
		_belly_quiet += dt
		if _belly_quiet >= 0.08:
			_reset_belly_peaks()
	else:
		_belly_quiet = 0.0
	# A landing owns the initial compression. Only sustained sliding wears the floor.
	if guarded:
		return
	var amount := 0.16 * increment if severity > 0.0 else 0.00015 * work
	if amount <= 0.0:
		return
	if zone == "rear" and pos.z <= 0.65:
		var drive := simulation.powertrain_model
		drive.transmission_damage = minf(1.0, drive.transmission_damage + amount * float(cfg.get("maximum_transmission_damage", 0.35)))
	else:
		_apply_chassis_damage(zone, amount, pos.x, cfg, false)


func _directional_collision_scale(zone: String, collision_cfg: Dictionary) -> float:
	if zone == "nose" or zone == "front_underbody":
		return maxf(float(collision_cfg.get("frontal_damage_scale", 1.0)), 0.0)
	if zone == "side":
		return maxf(float(collision_cfg.get("lateral_damage_scale", 1.0)), 0.0)
	return 1.0


## Curva única de severidad (0..1) a partir de la velocidad normal de cierre.
## Con exponente > 1 los golpes leves penalizan poco y los fuertes escalan
## de forma progresiva (aprox. a la energía del impacto).
func _collision_severity(speed: float, collision_cfg: Dictionary) -> float:
	var start := float(collision_cfg.get("minimum_speed_m_s", 4.0))
	var full := maxf(float(collision_cfg.get("full_severity_speed_m_s", 23.0)), start + 0.001)
	var exponent := maxf(float(collision_cfg.get("severity_exponent", 1.2)), 0.1)
	return pow(clampf((speed - start) / (full - start), 0.0, 1.0), exponent)


## Reparte un incremento de severidad de chasis entre radiador, motor,
## transmisión y (en laterales) alineación del costado golpeado.
func _apply_chassis_damage(zone: String, severity: float, side_x: float, collision_cfg: Dictionary, transfer_alignment: bool = true) -> void:
	if severity <= 0.0 or collision_cfg.is_empty():
		return
	var weights: Dictionary = collision_cfg.get("zone_weights", {}).get(zone, {})
	var rad := severity * float(collision_cfg.get("maximum_radiator_damage", 0.55)) * float(weights.get("radiator", 0.5))
	var eng := severity * float(collision_cfg.get("maximum_engine_damage", 0.26)) * float(weights.get("engine", 0.5))
	simulation.thermal_model.apply_damage(rad, eng, _air_cooling_impact_damage(collision_cfg, weights, severity))
	var powertrain := simulation.powertrain_model
	var transmission := severity * float(collision_cfg.get("maximum_transmission_damage", 0.0)) * float(weights.get("transmission", 1.0))
	powertrain.transmission_damage = clampf(powertrain.transmission_damage + transmission, 0.0, 1.0)
	if transfer_alignment and zone == "side":
		var transfer := float(collision_cfg.get("side_chassis_alignment_transfer", 0.0))
		if transfer > 0.0:
			for w in ([0, 2] if side_x < 0.0 else [1, 3]):
				simulation.alignment_collision_damage[w] = clampf(simulation.alignment_collision_damage[w] + severity * transfer, 0.0, 1.0)


static func _air_cooling_impact_damage(config: Dictionary, weights: Dictionary, severity: float) -> float:
	return severity * float(config.get("maximum_air_cooling_damage", 0.0)) * float(weights.get("air_cooling", 0.0))


func _resolve_impact_zone(local_pos: Vector3, normal: Vector3) -> String:
	if absf(normal.x) > 0.7:
		return "side"
	if local_pos.z <= -1.25 and local_pos.y >= 0.22:
		return "nose"
	if local_pos.z < -0.35 and local_pos.y < 0.28:
		return "front_underbody"
	if local_pos.z > 1.35:
		return "rear"
	if absf(local_pos.x) > 0.55:
		return "side"
	if local_pos.z <= -0.35:
		return "nose" if local_pos.y >= 0.25 else "front_underbody"
	return "side"


func _resolve_landing_zone(body_contacts: Array[Vector3], state: PhysicsDirectBodyState3D) -> String:
	for pos in body_contacts:
		if pos.z <= -1.25 and pos.y >= 0.22:
			return "nose"
		if pos.z < -0.35 and pos.y < 0.28:
			return "front_underbody"
		if pos.z > 1.35:
			return "rear"
	var front_has_contact := simulation.suspension_model.contact_active[0] or simulation.suspension_model.contact_active[1]
	var rear_has_contact := simulation.suspension_model.contact_active[2] or simulation.suspension_model.contact_active[3]
	if front_has_contact and not rear_has_contact:
		return "front_wheels"
	if rear_has_contact and not front_has_contact:
		return "rear_wheels"
	var front_load := simulation.wheel_loads[0] + simulation.wheel_loads[1]
	var rear_load := simulation.wheel_loads[2] + simulation.wheel_loads[3]
	var nose_down: bool = (-state.transform.basis.z.y < -0.05)
	if front_load > rear_load or nose_down:
		return "front_wheels"
	return "rear_wheels"


func rescue_to_pose(pose: Transform3D) -> void:
	_reset_to_transform(pose)
	_rescue_pose = pose


func reset_to_pose(target_position: Vector3, target_yaw: float) -> void:
	_previous_impact_valid = false
	_reset_to_transform(Transform3D(Basis(Vector3.UP, target_yaw), target_position))


func _reset_to_transform(pose: Transform3D) -> void:
	if _landing_trace != null:
		_landing_trace.reset()
	_log_teleport("pre_reset", global_transform)
	_rescue_pose = null
	freeze = true
	global_transform = pose
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	# Sincronía nodo vs cuerpo Jolt: además del nodo, se escribe el estado
	# servidor del chasis cuando está disponible para que pose/velocidad no
	# diverjan en el primer solve.
	var chassis_state := PhysicsServer3D.body_get_direct_state(get_rid())
	if chassis_state != null:
		chassis_state.transform = pose
		chassis_state.linear_velocity = Vector3.ZERO
		chassis_state.angular_velocity = Vector3.ZERO
	simulation.reset_dynamics()
	# 1DOF: reset_dynamics() ya pre-asentó q en q_eq e invalidó la predicción.
	# Sin nodos de buje: solo chasis.
	can_sleep = false
	sleeping = false
	_log_teleport("post_reset", pose)
	_teleport_trace_ticks = 3
	throttle_input = 0.0
	brake_input = 0.0
	steering_input = 0.0
	handbrake_input = 0.0
	clutch_input = 0.0
	throttle_amount = 0.0
	brake_amount = 0.0
	handbrake_amount = 0.0
	steering_amount = 0.0
	true_steering_amount = 0.0
	clutch_amount = 1.0
	sync_wheel_visuals()
	reset_physics_interpolation()
	sleeping = false
	_reset_pending = true
	body_contact_audio.clear()
	body_contact_vfx.clear()
	_prev_body_contact_count = 0
	_is_airborne = false
	_airborne_fall_speed = 0.0
	_obstacle_tracks.clear()
	_reset_belly_peaks()
	_belly_quiet = 0.0
	_landing_guard = 0.0
	_zone_impact_peak.clear()
	_wheel_impact_peak.fill(0.0)
	_wheel_quiet_frames.fill(0)

func prepare_for_stage() -> void:
	simulation.thermal_model.start_temperature_policy = start_temperature_policy
	simulation.thermal_model.reset_for_stage(simulation.domains)
	_sync_mass_from_fuel()
	if not tire_inventory.mounted.is_empty():
		sync_tire_inventory()
	_is_airborne = false
	_airborne_fall_speed = 0.0
	_obstacle_tracks.clear()
	_reset_belly_peaks()
	_belly_quiet = 0.0
	_landing_guard = 0.0
	_zone_impact_peak.clear()
	_wheel_impact_peak.fill(0.0)
	_wheel_quiet_frames.fill(0)

func _apply_sign_impact(collider: Object, speed: float, impulse: float, normal: Vector3,
		point: Vector3, pose: Transform3D, wheel_only: bool = false) -> void:
	if not is_instance_valid(collider) or not collider.has_meta("sign_impact"):
		return
	var request: Callable = collider.get_meta("sign_impact")
	var retained: float = request.call(speed, impulse, normal, point, wheel_only)
	if retained <= 0.0:
		return
	body_contact_vfx.append({
		"position": point, "normal": normal, "impulse_ns": impulse,
		"speed_ms": speed, "tangent_ms": 0.0, "surface": "",
		"collision_role": "obstacle", "collider_name": "", "wood_impact": true,
	})
	var severity := minf(retained / 84.0, 1.0) * 0.20
	var damage_cfg: Dictionary = simulation.domains.get("damage", {})
	var collision_cfg: Dictionary = damage_cfg.get("collision", {})
	var local_point := pose.affine_inverse() * point
	var local_normal := pose.basis.transposed() * normal
	if _visual_damage != null:
		_visual_damage.register_impact(local_point, local_normal, severity, damage_cfg.get("visual", {}))
	var zone := _resolve_impact_zone(local_point, local_normal)
	var weights: Dictionary = collision_cfg.get("zone_weights", {}).get(zone, {})
	var radiator := float(collision_cfg.get("maximum_radiator_damage", 0.55)) * float(weights.get("radiator", 0.5))
	var engine := float(collision_cfg.get("maximum_engine_damage", 0.26)) * float(weights.get("engine", 0.5))
	simulation.thermal_model.apply_damage(severity * radiator, severity * engine, _air_cooling_impact_damage(collision_cfg, weights, severity))


func _collect_wheel_cast_impacts(state: PhysicsDirectBodyState3D, contacts: Array[bool], speeds: Array[float], cfg: Dictionary, lateral: Array[float]) -> void:
	# The hubs use suspension casts for contact instead of solid collision shapes.
	# Paso 2.3 Jolt fix: NO releer el ShapeCast ya modificado al final del
	# frame. Los impactos laterales de barrera excluidos temporalmente para
	# buscar el asfalto viajan en simulation.last_barrier_hits (array local
	# del paso) + contactos sidewall; el ShapeCast solo aporta el barrido final.
	var inverse := state.transform.affine_inverse()
	var com_world := state.transform * center_of_mass
	# 1) Barreras preservadas del paso (suelo buscado bajo barrera + flancos).
	for i in mini(4, simulation.last_barrier_hits.size()):
		for bh in Array(simulation.last_barrier_hits[i]):
			var bdict: Dictionary = bh
			var bcollider: Variant = bdict.get("collider")
			var bpoint: Vector3 = bdict.get("position", Vector3.ZERO)
			var bnormal: Vector3 = (bdict.get("normal", Vector3.UP) as Vector3).normalized()
			if bcollider is CollisionObject3D and bcollider.has_meta("sign_impact"):
				var wheel_velocity := state.linear_velocity + state.angular_velocity.cross(bpoint - com_world)
				var sign_speed := maxf(0.0, -wheel_velocity.dot(bnormal))
				_apply_sign_impact(bcollider, sign_speed, sign_speed * mass * 0.25, bnormal, bpoint, state.transform, true)
				continue
			if bcollider is RigidBody3D and bcollider.get_meta("collision_role", "") == "fallen_sign":
				continue
			if bcollider is StaticBody3D:
				var sbody := bcollider as StaticBody3D
				if _impact_wheel(inverse * bpoint, cfg) != i:
					continue
				contacts[i] = true
				var vel := state.linear_velocity + state.angular_velocity.cross(bpoint - com_world)
				var close := maxf(0.0, -(vel - sbody.constant_linear_velocity).dot(bnormal))
				if close * mass * 0.25 >= float(cfg.minimum_impulse_ns) and close > speeds[i]:
					speeds[i] = close
					lateral[i] = absf(bnormal.dot(state.transform.basis.x))
			elif bcollider is CollisionObject3D:
				if _impact_wheel(inverse * bpoint, cfg) != i:
					continue
				contacts[i] = true
	# 1b) Flancos (sidewall) descartados para Fz pero válidos para daño.
	for i in mini(4, simulation.last_contacts.size()):
		var lc: Dictionary = simulation.last_contacts[i] if i < simulation.last_contacts.size() else {}
		if bool(lc.get("sidewall", false)):
			contacts[i] = true
			var sp: Vector3 = lc.get("position", Vector3.ZERO)
			var sn: Vector3 = (lc.get("normal", Vector3.UP) as Vector3).normalized()
			var scoll: Variant = lc.get("collider")
			var svel := state.linear_velocity + state.angular_velocity.cross(sp - com_world)
			var scol_vel := Vector3.ZERO
			if scoll is RigidBody3D:
				scol_vel = (scoll as RigidBody3D).linear_velocity
			elif scoll is StaticBody3D:
				scol_vel = (scoll as StaticBody3D).constant_linear_velocity
			var sclose := maxf(0.0, -(svel - scol_vel).dot(sn))
			if sclose * mass * 0.25 >= float(cfg.minimum_impulse_ns) and sclose > speeds[i]:
				speeds[i] = sclose
				lateral[i] = absf(sn.dot(state.transform.basis.x))
	# 2) Barrido final del ShapeCast (suelo + barreras aún presentes).
	for i in simulation.wheel_contact_casts.size():
		if ((simulation.predicted_wheels | simulation.held_wheels) & (1 << i)) != 0:
			continue
		var cast: ShapeCast3D = simulation.wheel_contact_casts[i]
		for hit in cast.get_collision_count():
			var collider := cast.get_collider(hit) as PhysicsBody3D
			if not (collider is StaticBody3D or (collider != null and collider.has_meta("sign_impact"))):
				continue
			var role := str(collider.get_meta("collision_role", ""))
			var normal := cast.get_collision_normal(hit)
			if role != "barrier" and role != "obstacle" and role != "road_sign" and absf(normal.y) >= 0.5:
				continue
			var point := cast.get_collision_point(hit)
			var is_sign := collider.has_meta("sign_impact")
			if not is_sign and _impact_wheel(inverse * point, cfg) != i:
				continue
			var velocity := state.linear_velocity + state.angular_velocity.cross(point - com_world)
			var obstacle_velocity := Vector3.ZERO if is_sign else (collider as StaticBody3D).constant_linear_velocity
			var closing_speed := maxf(0.0, -(velocity - obstacle_velocity).dot(normal))
			if is_sign:
				_apply_sign_impact(collider, closing_speed, closing_speed * mass * 0.25, normal, point, state.transform, true)
				continue
			contacts[i] = true
			# Casts have no solved impulse. Use the effective corner mass as a proxy.
			if closing_speed * mass * 0.25 >= float(cfg.minimum_impulse_ns) and closing_speed > speeds[i]:
				speeds[i] = closing_speed
				lateral[i] = absf(normal.dot(state.transform.basis.x))


func _impact_wheel(position_local: Vector3, cfg: Dictionary) -> int:
	var closest := -1
	var closest_distance := INF
	for i in 4:
		var center: Vector3 = simulation.wheel_positions_local[i] + Vector3.UP * simulation.suspension_model.compression[i]
		var offset := position_local - center
		if absf(offset.x) > float(cfg.lateral_reach_m):
			continue
		if Vector2(offset.y, offset.z).length() > simulation.wheel_radii[i] + float(cfg.radial_reach_margin_m):
			continue
		if offset.length_squared() < closest_distance:
			closest = i
			closest_distance = offset.length_squared()
	return closest


func _apply_wheel_impacts(contacts: Array[bool], speeds: Array[float], cfg: Dictionary, lateral: Array[float] = [], bumper: Array[float] = []) -> void:
	for i in 4:
		if not contacts[i]:
			_wheel_quiet_frames[i] += 1
			if _wheel_quiet_frames[i] >= 6:
				_wheel_impact_peak[i] = 0.0
			continue
		_wheel_quiet_frames[i] = 0
		var direct_speed := speeds[i]
		var speed := maxf(direct_speed, bumper[i] if i < bumper.size() else 0.0)
		var previous := _wheel_impact_peak[i]
		if speed <= previous:
			continue
		_wheel_impact_peak[i] = speed
		if speed <= direct_speed:
			# Golpe directo de rueda (piedra, bordillo): una fracción llega a
			# la suspensión/subchasis, para que ningún choque fuerte quede sin
			# penalizar la mecánica aunque no toque la carrocería.
			var collision_cfg: Dictionary = simulation.domains.get("damage", {}).get("collision", {})
			var transfer := float(collision_cfg.get("wheel_chassis_transfer", 0.0))
			if transfer > 0.0:
				var target_zone := "front_underbody" if i < 2 else "rear"
				var candidate := _collision_severity(speed, collision_cfg) * transfer
				var existing := float(_zone_impact_peak.get(target_zone, 0.0))
				if i < 2:
					existing = maxf(existing, float(_zone_impact_peak.get("nose", 0.0)))
				if candidate > existing:
					_zone_impact_peak[target_zone] = maxf(float(_zone_impact_peak.get(target_zone, 0.0)), candidate)
					_apply_chassis_damage(target_zone, candidate - existing, simulation.wheel_positions_local[i].x if i < simulation.wheel_positions_local.size() else 0.0, collision_cfg)
		var tire: Dictionary = simulation.thermal_model.tire_states[i]
		var lateral_fraction := lateral[i] if i < lateral.size() else 1.0
		if speed > direct_speed:
			lateral_fraction = 0.0
		var alignment_increase := _impact_severity_increase(speed, previous, float(cfg.alignment_start_speed_m_s), float(cfg.alignment_full_speed_m_s))
		simulation.alignment_collision_damage[i] = clampf(simulation.alignment_collision_damage[i] + alignment_increase * lerpf(0.35, 1.35, lateral_fraction), 0.0, 1.0)
		var rim_weight := lerpf(0.25, 1.35, lateral_fraction)
		var rim_increase := _impact_severity_increase(speed, previous, float(cfg.rim_start_speed_m_s), float(cfg.rim_full_speed_m_s))
		tire.rim_deformation = clampf(float(tire.get("rim_deformation", 0.0)) + rim_increase * rim_weight, 0.0, 1.0)
		var puncture_speed := speed * lerpf(0.90, 1.10, lateral_fraction)
		if speed <= direct_speed:
			var thresholds := effective_puncture_thresholds(
				float(cfg.puncture_speed_m_s),
				float(cfg.cut_speed_m_s),
				float(tire.get("wear_fraction", 0.0)),
				lateral_fraction,
				simulation.thermal_model.compound_for_wheel(i)
			)
			if puncture_speed >= float(thresholds.puncture_speed_m_s):
				var leak := float(cfg.fast_leak_per_second) if puncture_speed >= float(thresholds.cut_speed_m_s) else float(cfg.slow_leak_per_second)
				tire.leak_per_second = maxf(float(tire.get("leak_per_second", 0.0)), leak)
		var brake_weight := lerpf(0.20, 1.25, lateral_fraction)
		var start := float(cfg.brake_damage_speed_m_s)
		var increase := _impact_severity_increase(speed, previous, start, float(cfg.full_brake_damage_speed_m_s))
		simulation.brake_collision_loss[i] = minf(
			simulation.brake_collision_loss[i] + increase * brake_weight * float(cfg.maximum_brake_loss_per_impact),
			1.0 - float(cfg.minimum_brake_factor)
		)


func _impact_severity_increase(speed: float, previous: float, start: float, full: float) -> float:
	var span := full - start
	return clampf((speed - start) / span, 0.0, 1.0) - clampf((previous - start) / span, 0.0, 1.0)


static func effective_puncture_thresholds(
	base_puncture_speed: float,
	base_cut_speed: float,
	wear_fraction: float,
	lateral_fraction: float,
	compound: Dictionary
) -> Dictionary:
	var wear := clampf(wear_fraction, 0.0, 1.0)
	var puncture_loss := clampf(float(compound.get("wear_puncture_threshold_loss", 0.0)), 0.0, 0.5)
	var cut_loss := clampf(float(compound.get("wear_cut_threshold_loss", 0.0)), 0.0, 0.5)
	var sidewall_scale := clampf(float(compound.get("wear_sidewall_vulnerability_scale", 0.25)), 0.0, 1.0)
	var tread_exposure := lerpf(1.0, sidewall_scale, clampf(lateral_fraction, 0.0, 1.0))
	var effective_wear := wear * tread_exposure
	var puncture_threshold := base_puncture_speed * (1.0 - puncture_loss * effective_wear)
	var cut_threshold := maxf(base_cut_speed * (1.0 - cut_loss * effective_wear), puncture_threshold)
	return {
		"puncture_speed_m_s": puncture_threshold,
		"cut_speed_m_s": cut_threshold,
	}


static func tire_is_unseated(state: Dictionary) -> bool:
	return float(state.get("carcass_failure", 0.0)) >= 1.0


func tire_state(index: int) -> Dictionary:
	var state := {}
	for key in TIRE_STATE_KEYS:
		state[key] = simulation.thermal_model.tire_states[index].get(key, 0.0)
	return state.duplicate(true)

func is_controls_enabled() -> bool:
	var controller := get_parent().get_node_or_null("RallyInputController")
	return bool(controller.controls_enabled) if controller != null else true

func set_controls_enabled(enabled: bool) -> void:
	var controller := get_parent().get_node_or_null("RallyInputController")
	if controller != null:
		controller.set_controls_enabled(enabled)

func get_setup_snapshot() -> Dictionary:
	ensure_tire_inventory()
	var values := simulation.current_setup_values()
	values["fuel.initial_kg"] = simulation.thermal_model.fuel_remaining_litres * simulation.mass_model.fuel_density_kg_per_litre
	values["strategy.spare_wheels"] = tire_inventory.spares.size()
	for i in 4:
		values["strategy.wheel_compound." + ["FL", "FR", "RL", "RR"][i]] = tire_inventory.mounted[i].compound_id
	return values

func apply_setup_snapshot(values: Dictionary) -> Dictionary:
	ensure_tire_inventory()
	var physical := {}
	var compounds := {}
	var changed := false
	for key in values:
		if not str(key).begins_with("strategy."):
			physical[key] = values[key]
	for i in 4:
		var wheel: String = ["FL", "FR", "RL", "RR"][i]
		var compound := str(values.get("strategy.wheel_compound." + wheel, tire_inventory.mounted[i].compound_id))
		if not RallyTireCompound.is_valid(compound):
			return {"ok": false, "error": "Compuesto no disponible: " + compound}
		compounds[wheel] = compound
		changed = changed or compound != str(tire_inventory.mounted[i].compound_id)
	var count := int(values.get("strategy.spare_wheels", tire_inventory.spares.size()))
	changed = changed or count != tire_inventory.spares.size()
	if changed and get_parent().has_method("may_service_tires") and not bool(get_parent().call("may_service_tires")):
		return {"ok": false, "error": "En tramo solo se intercambian las ruedas del inventario de pausa."}
	var result := apply_setup_values(physical)
	if bool(result.get("ok", false)):
		var service_result: Dictionary = service_tire_inventory(compounds, count)
		if not bool(service_result.get("ok", true)):
			return service_result
	return result

func fresh_tire_state(compound: String, index: int = 0) -> Dictionary:
	var state := tire_state(index)
	var catalog := RallyTireCompound.load_catalog()
	var data: Dictionary = catalog.compounds[compound]
	var temps := RallyTireCompound.start_temperatures(
		data,
		simulation.thermal_model.ambient_temperature_c,
		start_temperature_policy
	)
	var tread := float(temps.tread_c)
	var carcass := float(temps.carcass_c)
	state.merge({"carcass_failure": 0.0, "rim_deformation": 0.0, "pressure_loss_fraction": 0.0, "leak_per_second": 0.0, "wear_fraction": 0.0, "thermal_damage_fraction": 0.0, "tread_c": tread, "surface_c": tread, "tread_zones_c": [tread, tread, tread], "carcass_c": carcass, "gas_c": carcass}, true)
	var atmosphere := 1.01325
	state.pressure_bar_gauge = (float(state.pressure_reference_bar_gauge) + atmosphere) * (carcass + 273.15) / (float(state.pressure_reference_temp_c) + 273.15) - atmosphere
	return state

func ensure_tire_inventory() -> void:
	if not tire_inventory.mounted.is_empty():
		return
	var catalog := RallyTireCompound.load_catalog()
	var policy: Dictionary = catalog.get("inventory", {})
	tire_inventory.capacity = int(policy.get("capacity", 2))
	for i in 4:
		var cid: String = simulation.active_compound_id
		tire_inventory.mounted.append(
			tire_inventory.item(cid, fresh_tire_state(cid, i))
		)
	for i in int(policy.get("default_spare_count", 2)):
		tire_inventory.spares.append(tire_inventory.item(simulation.active_compound_id, fresh_tire_state(simulation.active_compound_id)))
	apply_tire_inventory()

func sync_tire_inventory() -> void:
	for i in tire_inventory.mounted.size():
		tire_inventory.mounted[i].state = tire_state(i)

func apply_tire_inventory() -> void:
	for i in tire_inventory.mounted.size():
		var tire: Dictionary = tire_inventory.mounted[i]
		simulation.thermal_model.set_wheel_compound(i, tire.compound_id)
		simulation.tire_model.set_wheel_compound(i, tire.compound_id)
		for key in TIRE_STATE_KEYS:
			if tire.state.has(key):
				simulation.thermal_model.tire_states[i][key] = tire.state[key]
		for key in ["pressure_loss_fraction", "leak_per_second", "rim_deformation", "carcass_failure"]:
			simulation.thermal_model.tire_states[i][key] = tire.state.get(key, 0.0)
		simulation.thermal_model.refresh_wheel_scalar_cache(i)
	simulation.unsprung_rig.invalidate_radial_templates()
	var policy: Dictionary = RallyTireCompound.load_catalog().get("inventory", {})
	policy = policy.duplicate(true)
	policy.merge(simulation.domains.get("chassis", {}).get("physical_mass_inventory", {}).get("spare_policy", {}), true)
	simulation.mass_model.set_carried_spares(tire_inventory.spares.size(), policy)
	_applied_fuel_mass_kg = -1.0
	_sync_mass_from_fuel()

func _apply_setup_pressures_to_mounted() -> void:
	if simulation == null or simulation.thermal_model == null:
		return
	var pressure: Dictionary = simulation.domains.get("tires", {}).get("tires", {}).get("pressure", {})
	var cold_pressures: Dictionary = pressure.get("cold_kpa_gauge", {})
	var reference_temp := float(pressure.get("reference_temperature_c", 25.0))
	for i in mini(4, simulation.thermal_model.tire_states.size()):
		var wheel_key: String = ["FL", "FR", "RL", "RR"][i]
		var cold_bar := float(cold_pressures.get(wheel_key, 180.0)) / 100.0
		simulation.thermal_model.set_pressure_reference(i, cold_bar, reference_temp)
	if tire_inventory != null and not tire_inventory.mounted.is_empty():
		sync_tire_inventory()

func exchange_tire(wheel: int, spare_id: int, keep_removed: bool) -> bool:
	ensure_tire_inventory()
	sync_tire_inventory()
	if not tire_inventory.swap(wheel, spare_id, keep_removed):
		return false
	apply_tire_inventory()
	simulation.tire_model.reset_patch(wheel)
	return true

func discard_spare(spare_id: int) -> bool:
	ensure_tire_inventory()
	sync_tire_inventory()
	if not tire_inventory.discard(spare_id):
		return false
	apply_tire_inventory()
	return true

func apply_pool_plan(mounted_ids: Array, spare_ids: Array) -> Dictionary:
	ensure_tire_inventory()
	sync_tire_inventory()
	if not tire_inventory.is_pool_mode():
		return {"ok": false, "error": "El inventario no esta en modo pool."}
	if mounted_ids.size() != 4:
		return {"ok": false, "error": "El plan de montaje debe incluir exactamente 4 ruedas."}
	if spare_ids.size() > tire_inventory.capacity:
		return {"ok": false, "error": "El maletero admite un maximo de %d repuestos." % tire_inventory.capacity}
	var all_by_id: Dictionary = {}
	var ordered_ids: Array[int] = []
	for col in [tire_inventory.mounted, tire_inventory.spares, tire_inventory.service_stock]:
		for t in col:
			if t is Dictionary:
				var tid := int((t as Dictionary).get("id", -1))
				if tid > 0 and not all_by_id.has(tid):
					all_by_id[tid] = t
					ordered_ids.append(tid)
	var seen: Dictionary = {}
	var next_mounted: Array[Dictionary] = []
	for raw_id in mounted_ids:
		var tid := int(raw_id)
		if seen.has(tid) or not all_by_id.has(tid):
			return {"ok": false, "error": "Rueda #%d invalida o duplicada en el montaje." % tid}
		var td: Dictionary = all_by_id[tid]
		if tire_inventory.is_carcass_destroyed(td):
			return {"ok": false, "error": "La rueda #%d esta destalonada y no puede montarse." % tid}
		seen[tid] = true
		next_mounted.append(td)
	var next_spares: Array[Dictionary] = []
	for raw_id in spare_ids:
		var tid := int(raw_id)
		if seen.has(tid) or not all_by_id.has(tid):
			return {"ok": false, "error": "Repuesto #%d invalido o duplicado." % tid}
		seen[tid] = true
		next_spares.append(all_by_id[tid])
	var next_stock: Array[Dictionary] = []
	for tid in ordered_ids:
		if not seen.has(tid):
			next_stock.append(all_by_id[tid])
	var old_mounted_ids: Array[int] = []
	for t in tire_inventory.mounted:
		old_mounted_ids.append(int((t as Dictionary).get("id", -1)) if t is Dictionary else -1)
	tire_inventory.mounted.clear()
	for td in next_mounted:
		tire_inventory.mounted.append(td)
	tire_inventory.spares.clear()
	for td in next_spares:
		tire_inventory.spares.append(td)
	tire_inventory.service_stock.clear()
	for td in next_stock:
		tire_inventory.service_stock.append(td)
	apply_tire_inventory()
	_apply_setup_pressures_to_mounted()
	for i in mini(4, tire_inventory.mounted.size()):
		if i >= old_mounted_ids.size() or int(tire_inventory.mounted[i].get("id", -1)) != old_mounted_ids[i]:
			simulation.tire_model.reset_patch(i)
	return {"ok": true}


func service_tire_inventory(wheel_compounds: Dictionary, spare_count: int, replace_all: bool = false) -> Dictionary:
	ensure_tire_inventory()
	sync_tire_inventory()
	# Modo pool: reutilizar sin crear. Modo legacy: comportamiento previo.
	if not tire_inventory.is_pool_mode():
		for i in 4:
			var compound := str(wheel_compounds.get(["FL", "FR", "RL", "RR"][i], tire_inventory.mounted[i].compound_id))
			if replace_all or compound != str(tire_inventory.mounted[i].compound_id):
				tire_inventory.mounted[i] = tire_inventory.item(compound, fresh_tire_state(compound, i))
		var count := clampi(spare_count, 0, tire_inventory.capacity)
		while tire_inventory.spares.size() > count:
			tire_inventory.spares.pop_back()
		while tire_inventory.spares.size() < count:
			tire_inventory.spares.append(tire_inventory.item(simulation.active_compound_id, fresh_tire_state(simulation.active_compound_id)))
		apply_tire_inventory()
		_apply_setup_pressures_to_mounted()
		return {"ok": true}
	var reserved_ids: Array[int] = []
	var need_replace: Array[int] = []
	var planned_ids: Array[int] = [0, 0, 0, 0]
	for i in 4:
		var current_td: Dictionary = tire_inventory.mounted[i]
		var wanted := str(wheel_compounds.get(["FL", "FR", "RL", "RR"][i], current_td.compound_id))
		if wanted == str(current_td.compound_id):
			var cid_id := int(current_td.get("id", 0))
			planned_ids[i] = cid_id
			reserved_ids.append(cid_id)
		else:
			need_replace.append(i)
	for i in need_replace:
		var wanted := str(wheel_compounds.get(["FL", "FR", "RL", "RR"][i], tire_inventory.mounted[i].compound_id))
		var candidate := _find_best_pool_tire(wanted, reserved_ids)
		if candidate.is_empty():
			# Permitir intercambio directo con otra esquina desplazada en el mismo servicio.
			for j in need_replace:
				if j == i:
					continue
				var displaced: Dictionary = tire_inventory.mounted[j]
				var did := int(displaced.get("id", 0))
				if did in reserved_ids or str(displaced.get("compound_id", "")) != wanted:
					continue
				if _is_pool_tire_healthy(displaced):
					candidate = displaced
					break
		if candidate.is_empty():
			return {"ok": false, "error": "Sin neumaticos sanos de %s disponibles en el pool." % wanted}
		var cand_id := int(candidate.get("id", 0))
		reserved_ids.append(cand_id)
		planned_ids[i] = cand_id
	# Construir el inventario completo manteniendo sanos en maletero y danados/gastados en parque.
	var old_mounted_ids: Array[int] = []
	for t in tire_inventory.mounted:
		old_mounted_ids.append(int((t as Dictionary).get("id", -1)) if t is Dictionary else -1)
	var pool_by_id: Dictionary = {}
	for col in [tire_inventory.mounted, tire_inventory.spares, tire_inventory.service_stock]:
		for t in col:
			if t is Dictionary:
				pool_by_id[int((t as Dictionary).get("id", -1))] = t
	var next_mounted: Array[Dictionary] = []
	var used_ids: Dictionary = {}
	for tid in planned_ids:
		used_ids[tid] = true
		next_mounted.append(pool_by_id[tid])
	var target_spares := clampi(spare_count, 0, tire_inventory.capacity)
	var next_spares: Array[Dictionary] = []
	var healthy_existing_spares: Array[Dictionary] = []
	for t in tire_inventory.spares:
		if not (t is Dictionary):
			continue
		var td: Dictionary = t
		var tid := int(td.get("id", -1))
		if used_ids.has(tid):
			continue
		if _is_pool_tire_healthy(td):
			healthy_existing_spares.append(td)
	for td in healthy_existing_spares:
		if next_spares.size() >= target_spares:
			break
		next_spares.append(td)
		used_ids[int(td.get("id", -1))] = true
	if next_spares.size() < target_spares:
		var remaining_candidates: Array[Dictionary] = []
		for col in [tire_inventory.service_stock, tire_inventory.mounted, tire_inventory.spares]:
			for t in col:
				if not (t is Dictionary):
					continue
				var td: Dictionary = t
				var tid := int(td.get("id", -1))
				if used_ids.has(tid):
					continue
				remaining_candidates.append(td)
		remaining_candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			return _pool_tire_health_rank(a) < _pool_tire_health_rank(b)
		)
		for td in remaining_candidates:
			if next_spares.size() >= target_spares:
				break
			next_spares.append(td)
			used_ids[int(td.get("id", -1))] = true
	var next_stock: Array[Dictionary] = []
	for col in [tire_inventory.service_stock, tire_inventory.spares, tire_inventory.mounted]:
		for t in col:
			if not (t is Dictionary):
				continue
			var td: Dictionary = t
			var tid := int(td.get("id", -1))
			if used_ids.has(tid):
				continue
			used_ids[tid] = true
			next_stock.append(td)
	tire_inventory.mounted.clear()
	for td in next_mounted:
		tire_inventory.mounted.append(td)
	tire_inventory.spares.clear()
	for td in next_spares:
		tire_inventory.spares.append(td)
	tire_inventory.service_stock.clear()
	for td in next_stock:
		tire_inventory.service_stock.append(td)
	apply_tire_inventory()
	_apply_setup_pressures_to_mounted()
	for i in mini(4, tire_inventory.mounted.size()):
		if i >= old_mounted_ids.size() or int(tire_inventory.mounted[i].get("id", -1)) != old_mounted_ids[i]:
			simulation.tire_model.reset_patch(i)
	return {"ok": true}


func _is_pool_tire_healthy(td: Dictionary) -> bool:
	if tire_inventory.is_carcass_destroyed(td):
		return false
	if tire_inventory.is_punctured(td):
		return false
	if tire_inventory.is_rim_damaged(td):
		return false
	return true


func _pool_tire_health_rank(td: Dictionary) -> float:
	var penalty := 0.0
	if tire_inventory.is_carcass_destroyed(td):
		penalty += 100.0
	if tire_inventory.is_punctured(td):
		penalty += 20.0
	if tire_inventory.is_rim_damaged(td):
		penalty += 10.0
	var wear := float((td.get("state", {}) as Dictionary).get("wear_fraction", 0.0))
	return penalty + wear


func _pool_index_of(tire_id: int) -> Dictionary:
	for arr in [tire_inventory.service_stock, tire_inventory.spares]:
		for i in arr.size():
			var t = arr[i]
			if t is Dictionary and int((t as Dictionary).get("id", 0)) == tire_id:
				return {"array": arr, "index": i}
	return {}


func _find_best_pool_tire(compound_id: String, exclude_ids: Array[int] = []) -> Dictionary:
	var best: Dictionary = {}
	var best_score := 999.0
	for pool in [tire_inventory.service_stock, tire_inventory.spares]:
		for t in pool:
			if not t is Dictionary:
				continue
			var td: Dictionary = t
			if int(td.get("id", 0)) in exclude_ids:
				continue
			if str(td.get("compound_id", "")) != compound_id:
				continue
			if not _is_pool_tire_healthy(td):
				continue
			var wear := float((td.get("state", {}) as Dictionary).get("wear_fraction", 0.0))
			if wear < best_score:
				best_score = wear
				best = td
	return best


func record_impact(_other_body: Node) -> void:
	last_impact_speed_metres_per_second = linear_velocity.length()


func get_number_of_contacting_wheels() -> int:
	var count := 0
	for contact in simulation.suspension_model.contact_active:
		if contact:
			count += 1
	return count


func get_wheel_compressions_millimetres() -> Array[float]:
	var values: Array[float] = []
	for value in simulation.suspension_model.compression:
		values.append(value * 1000.0)
	return values


func get_wheel_surface_types() -> Array[String]:
	return simulation.wheel_surfaces.duplicate()


func get_wheel_spin_radians_per_second() -> Array[float]:
	return simulation.wheel_spins.duplicate()


func get_wheel_slip_vectors() -> Array[Vector2]:
	return simulation.wheel_slips.duplicate()


func get_engine_thermal_state() -> Dictionary:
	return simulation.thermal_model.get_engine_thermal_state_snapshot()


func get_tire_thermal_state(index: int) -> Dictionary:
	return simulation.thermal_model.get_tire_thermal_state_snapshot(index)


func get_fuel_state() -> Dictionary:
	return simulation.thermal_model.get_fuel_state_snapshot()


func get_wheel_contact_count() -> int:
	return get_number_of_contacting_wheels()


func is_airborne() -> bool:
	return get_number_of_contacting_wheels() == 0


func is_overturned() -> bool:
	return global_transform.basis.y.dot(Vector3.UP) < 0.25


func get_rally_state() -> Dictionary:
	return {
		"position": global_position,
		"linear_velocity": linear_velocity,
		"angular_velocity": angular_velocity,
		"speed_metres_per_second": speed,
		"speed_kilometres_per_hour": speed * 3.6,
		"engine_revolutions_per_minute": motor_rpm,
		"current_gear": current_gear,
		"maximum_forward_gear": maximum_forward_gear,
		"throttle": throttle_amount,
		"brake": brake_amount,
		"clutch": clutch_amount,
		"steering_amount": steering_amount,
		"true_steering_amount": true_steering_amount,
		"number_of_contacting_wheels": get_number_of_contacting_wheels(),
		"contact_query_count": simulation.contact_query_count,
		"wheel_compressions_millimetres": get_wheel_compressions_millimetres(),
		"wheel_surface_types": get_wheel_surface_types(),
		"wheel_spin_radians_per_second": get_wheel_spin_radians_per_second(),
		"wheel_slip_vectors": get_wheel_slip_vectors(),
		"wheel_loads_newtons": simulation.wheel_loads.duplicate(),
		"airborne": is_airborne(),
		"overturned": is_overturned(),
		"sleeping": sleeping,
		"driving_assistance": driving_assistance_state.duplicate(true),
		"traction_control_max_slip": traction_control_max_slip,
		"stability_enabled": enable_stability,
		"countersteer_assist": countersteer_assist,
		"steering_slip_assist": steering_slip_assist,
		"anti_lock_brake_spin_difference_threshold": -1.0 if not bool(simulation.assistance_available.get("anti_lock_brakes", false)) else front_abs_spin_difference_threshold,
		"engine_thermal": get_engine_thermal_state(),
		"tire_thermal": [get_tire_thermal_state(0), get_tire_thermal_state(1), get_tire_thermal_state(2), get_tire_thermal_state(3)],
		"fuel": get_fuel_state(),
		"automatic_transmission": automatic_transmission,
	}


func _load_json_document(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {}
	var value: Variant = JSON.parse_string(file.get_as_text())
	return value if value is Dictionary else {}


var _cached_presentation_time_s: float = -1.0
var _cached_presentation_gen: int = -1
var _cached_presentation_snapshot: Dictionary = {}


func get_presentation_snapshot() -> Dictionary:
	var now := simulation.simulation_time_s
	var gen := simulation.session_generation
	if _cached_presentation_gen == gen and now - _cached_presentation_time_s < 1.0 / 60.0 - 1.0e-6:
		return _cached_presentation_snapshot
	_cached_presentation_snapshot = simulation.published_state
	if has_headlights() and _cached_presentation_snapshot.get("damage") is Dictionary:
		_cached_presentation_snapshot.damage["headlights"] = float(_headlights_broken)
	_cached_presentation_time_s = now
	_cached_presentation_gen = gen
	return _cached_presentation_snapshot


func set_livery(car_key: String, livery_id: String) -> int:
	var lid := livery_id.strip_edges().to_lower()
	if lid.is_empty():
		return 0
	selected_livery_id = lid
	return VehicleLiveryScript.apply_to_vehicle(self, car_key, lid)


func _apply_dreamcast_vehicle_visuals() -> void:
	# El coche va en la capa 2 para que el Decal (capa 1) no se proyecte sobre el propio coche.
	# Desactivar tambien cast_shadow y sombras de luces del coche para dejar solo el Decal blob.
	_set_vehicle_layers(self)
	if dc_enable_blob_shadow:
		_create_blob_shadow()
	if dc_shader_materials:
		_apply_dc_materials_recursive(self, dc_vertex_snap)
		if _visual_damage != null and _visual_damage.has_method("apply_dreamcast_shader"):
			_visual_damage.apply_dreamcast_shader(DC_SHADER, dc_reflectivity, dc_vertex_snap)
	print("RALLY_VEHICLE_BLOB_SHADOW_READY")


static func make_dc_shader_material(src: BaseMaterial3D, dc_shader: Shader, reflectivity: float, snap_strength: float) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = dc_shader if dc_shader != null else DC_SHADER
	mat.resource_name = src.resource_name if src != null else ""
	_ShaderMaterialFactory.apply_params(mat, {
		"psx_snap_strength": snap_strength,
		"specular_value": 0.0 if (src == null or src.specular_mode == BaseMaterial3D.SPECULAR_DISABLED) else clampf(reflectivity, 0.0, 1.0),
	}, "vehicle.dreamcast")
	if src != null:
		_ShaderMaterialFactory.apply_vehicle_base_contract(mat, src)
		mat.set_shader_parameter("roughness_value", src.roughness)
		var lower_name := src.resource_name.to_lower()
		if src.roughness > 0.85 or "interior" in lower_name or "tire" in lower_name:
			mat.set_shader_parameter("specular_value", 0.0)
	return mat


static func _should_convert_dc_material(mat: Material) -> bool:
	if mat == null or mat is ShaderMaterial or not (mat is BaseMaterial3D):
		return false
	var base := mat as BaseMaterial3D
	var lower_name := base.resource_name.to_lower()
	if "window" in lower_name or "glass" in lower_name:
		return false
	if base.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
		return false
	if base.cull_mode == BaseMaterial3D.CULL_DISABLED:
		return false
	return true


func _apply_dc_materials_recursive(node: Node, snap_strength: float) -> void:
	if node.get_parent() == self and node.name in WHEEL_PIVOT_NAMES:
		snap_strength = 0.0
	if node is MeshInstance3D and node.mesh != null:
		var mi := node as MeshInstance3D
		if _should_convert_dc_material(mi.material_override):
			mi.material_override = make_dc_shader_material(mi.material_override as BaseMaterial3D, DC_SHADER, dc_reflectivity, snap_strength)
		else:
			for surface in mi.mesh.get_surface_count():
				var current := mi.get_active_material(surface)
				if _should_convert_dc_material(current):
					mi.set_surface_override_material(surface, make_dc_shader_material(current as BaseMaterial3D, DC_SHADER, dc_reflectivity, snap_strength))
	for child in node.get_children():
		_apply_dc_materials_recursive(child, snap_strength)


func _set_vehicle_layers(node: Node) -> void:
	if node is VisualInstance3D:
		(node as VisualInstance3D).layers = 2
	if node is GeometryInstance3D:
		(node as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if node is Light3D:
		(node as Light3D).shadow_enabled = false
	for child in node.get_children():
		_set_vehicle_layers(child)


func _create_blob_shadow() -> void:
	# Sombra suave bajo el chasis con ligero dithering PS1. Solo proyecta sobre la capa 1 (terreno); el coche esta en la capa 2.
	const PS1_DITHER := [
		-4.0,  0.0, -3.0,  1.0,
		 2.0, -2.0,  3.0, -1.0,
		-3.0,  1.0, -4.0,  0.0,
		 3.0, -1.0,  2.0, -2.0,
	]
	var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	for y in 64:
		var ny := (float(y) / 63.0) * 2.0 - 1.0
		for x in 64:
			var nx := (float(x) / 63.0) * 2.0 - 1.0
			# Silueta de chasis con esquinas redondeadas
			var dist := pow(absf(nx), 2.4) + pow(absf(ny), 3.2)
			var alpha := clampf(1.0 - dist, 0.0, 1.0)
			alpha = smoothstep(0.0, 1.0, alpha) * dc_blob_shadow_opacity
			# Cuantización ARGB4444 (16 niveles) con ligero dithering 4x4 PS1
			if alpha > 0.005:
				var d: float = (PS1_DITHER[(y & 3) * 4 + (x & 3)] / 8.0) * 0.25 / 15.0
				alpha = clampf(floor(clampf(alpha + d, 0.0, 1.0) * 15.0 + 0.5) / 15.0, 0.0, 1.0)
			img.set_pixel(x, y, Color(0.0, 0.0, 0.0, alpha))

	var shadow_tex := ImageTexture.create_from_image(img)
	_blob_shadow_decal = Decal.new()
	_blob_shadow_decal.name = "DreamcastBlobShadow"
	_blob_shadow_decal.size = Vector3(dc_blob_shadow_size.x, 1.8, dc_blob_shadow_size.y)
	_blob_shadow_decal.position = Vector3(0.0, -0.35, 0.0)
	_blob_shadow_decal.texture_albedo = shadow_tex
	_blob_shadow_decal.upper_fade = 0.05
	_blob_shadow_decal.lower_fade = 0.35
	_blob_shadow_decal.cull_mask = 1
	add_child(_blob_shadow_decal)


func damage_snapshot() -> Dictionary:
	return {
		"dirt": simulation.dirt.snapshot(),
		"brake_wear_fraction": simulation.thermal_model.brake_wear_fraction.duplicate(),
		"radiator": simulation.thermal_model.radiator_damage,
		"air_cooling": simulation.thermal_model.air_cooling_damage,
		"engine": simulation.thermal_model.engine_damage,
		"transmission": simulation.powertrain_model.transmission_damage,
		"brake_collision_loss": simulation.brake_collision_loss.duplicate(),
		"alignment_collision_damage": simulation.alignment_collision_damage.duplicate(),
		"headlights": _headlights_broken,
		"visual": _visual_damage.damage_snapshot() if _visual_damage != null else {},
	}


func restore_damage(snapshot: Dictionary) -> void:
	simulation.dirt.restore(snapshot.get("dirt"))
	simulation.sync_dirt_factors()
	_sync_dirt_visuals()
	if snapshot.is_empty():
		return
	var thermal = simulation.thermal_model
	var saved_wear: Array = snapshot.get("brake_wear_fraction", [])
	for i in mini(4, saved_wear.size()):
		thermal.brake_wear_fraction[i] = clampf(float(saved_wear[i]), 0.0, 1.0)
	if thermal.air_cooling_damage_enabled():
		# Older air-cooled profiles persisted ventilation damage in the radiator field.
		thermal.air_cooling_damage = clampf(float(snapshot.get("air_cooling", snapshot.get("radiator", thermal.air_cooling_damage))), 0.0, 1.0)
		thermal.radiator_damage = 0.0
	else:
		thermal.radiator_damage = clampf(float(snapshot.get("radiator", thermal.radiator_damage)), 0.0, 1.0)
	thermal.engine_damage = clampf(float(snapshot.get("engine", thermal.engine_damage)), 0.0, 1.0)
	thermal.apply_damage(0.0, 0.0)
	simulation.powertrain_model.transmission_damage = clampf(float(snapshot.get("transmission", simulation.powertrain_model.transmission_damage)), 0.0, 1.0)
	for key in ["brake_collision_loss", "alignment_collision_damage"]:
		var saved: Array = snapshot.get(key, [])
		var target: Array = simulation.get(key)
		for i in mini(4, saved.size()):
			target[i] = clampf(float(saved[i]), 0.0, 1.0)
	var visual: Dictionary = snapshot.get("visual", {})
	_headlights_broken = has_headlights() and bool(snapshot.get("headlights", bool(visual.get("headlight_left", false)) or bool(visual.get("headlight_right", false))))
	if _visual_damage != null:
		_visual_damage.restore_damage(visual)
	_set_headlights_requested(_headlights_requested)


func repair_service_components(parts: Array[String]) -> void:
	var visual: Array[String] = []
	for part in parts:
		match part:
			"headlights": repair_headlights()
			"engine": simulation.thermal_model.engine_damage = 0.0
			"radiator": simulation.thermal_model.radiator_damage = 0.0
			"air_cooling": simulation.thermal_model.air_cooling_damage = 0.0
			"transmission": simulation.powertrain_model.transmission_damage = 0.0
			_:
				if part.begins_with("brake_"):
					var i := int(part.trim_prefix("brake_"))
					simulation.brake_collision_loss[i] = 0.0
					simulation.thermal_model.brake_wear_fraction[i] = 0.0
				elif part.begins_with("alignment_"):
					simulation.alignment_collision_damage[int(part.trim_prefix("alignment_"))] = 0.0
				else:
					visual.append(part)
	simulation.thermal_model.apply_damage(0.0, 0.0)
	if _visual_damage != null:
		_visual_damage.repair_parts(visual)
