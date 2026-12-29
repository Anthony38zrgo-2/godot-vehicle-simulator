class_name RallyChaseCameraRig
extends Node3D

@export var vehicle_path: NodePath
@export var camera_path: NodePath = NodePath("Camera3D")
@export var chase_distance_metres: float = 6.2
@export var chase_height_metres: float = 2.45
@export var chase_look_ahead_metres: float = 5.0
@export var chase_look_height_metres: float = 0.8
@export var bonnet_offset_metres: Vector3 = Vector3(0.0, 1.02, -0.55)
@export var bonnet_look_ahead_metres: float = 12.0
@export var base_field_of_view_degrees: float = 68.0
@export var cockpit_field_of_view_degrees: float = 75.0
@export var cockpit_eye_offset_metres := Vector3(-0.325, 1.015, 0.015)
@export var cockpit_pitch_degrees: float = -8.0

enum Mode { CHASE, BONNET, COCKPIT, CHASE_CLOSE }

const LOOK_LIMIT := deg_to_rad(110.0)
const LOOK_SPEED := deg_to_rad(540.0)
const CHASE_PROFILE := "res://data/rally/camera/chase_default.json"
const CHASE_CLOSE_PROFILE := "res://data/rally/camera/chase_close.json"
const BONNET_MOUNTS := preload("res://data/rally/camera/bonnet_mounts.json")
const BONNET_PITCH_DEGREES := -2.0
const BONNET_NEAR_METRES := 0.08

var vehicle: RallyEscortVehicle
var camera: Camera3D
var camera_mode: int = 0
var _look_yaw := 0.0
var _chase_base: Dictionary
var _chase_close_base: Dictionary
var _chase: Dictionary
var _chase_close: Dictionary
var _follow_angles := Vector3.ZERO
var course: RallyStageProgress
var _vertical := preload("res://scripts/rally/chase_vertical_follow.gd").new()
var _ground_lift := 0.0
var _required_ground_lift := 0.0
var _bonnet_mount: Vector3
var _bonnet_min_height_m: float
var _bonnet_max_retreat_m: float
var _has_calibrated_bonnet := false
var _bonnet_height_offset_m := 0.0
var _bonnet_forward_offset_m := 0.0
var _bonnet_pitch_offset_deg := 0.0
var _bonnet_fov_deg := 68.0


func _ready() -> void:
	top_level = true
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	camera = get_node_or_null(camera_path) as Camera3D
	vehicle = get_node_or_null(vehicle_path) as RallyEscortVehicle
	if camera == null:
		push_error("Rally camera rig cannot resolve its Camera3D")
		set_process(false)
		return
	if vehicle == null:
		push_error("Rally camera rig cannot resolve its vehicle")
		set_process(false)
		return
	_resolve_vehicle_eye()
	_resolve_bonnet_mount()
	_load_chase_profile()
	var cam_settings := get_node_or_null("/root/CameraSettings")
	if cam_settings != null and cam_settings.has_signal("changed") and not cam_settings.changed.is_connected(_on_camera_settings_changed):
		cam_settings.changed.connect(_on_camera_settings_changed)
	snap_to_target()


func _exit_tree() -> void:
	var cam_settings := get_node_or_null("/root/CameraSettings")
	if cam_settings != null and cam_settings.has_signal("changed") and cam_settings.changed.is_connected(_on_camera_settings_changed):
		cam_settings.changed.disconnect(_on_camera_settings_changed)


func _on_camera_settings_changed() -> void:
	_apply_camera_settings()
	if vehicle != null and camera != null:
		if is_chase_mode():
			_update_vertical(0.0, true)
		_update_camera_transform(vehicle.global_position)


func set_vehicle(target_vehicle: RallyEscortVehicle) -> void:
	vehicle = target_vehicle
	vehicle_path = vehicle.get_path()
	_resolve_vehicle_eye()
	_resolve_bonnet_mount()
	_load_chase_profile()
	snap_to_target()


func _resolve_vehicle_eye() -> void:
	var eye := vehicle.get_node_or_null("Chassis/CockpitEye") as Node3D
	if eye != null:
		cockpit_eye_offset_metres = vehicle.to_local(eye.global_position)


func _resolve_bonnet_mount() -> void:
	var profile := vehicle.rally_profile_path.trim_prefix("res://data/vehicles/").trim_suffix("/vehicle.json")
	var mount: Dictionary = BONNET_MOUNTS.data.get(profile, {})
	_has_calibrated_bonnet = not mount.is_empty()
	if not _has_calibrated_bonnet:
		_bonnet_mount = bonnet_offset_metres
		return
	_bonnet_mount = Vector3(0.0, mount.height_m, -mount.forward_m)
	_bonnet_min_height_m = mount.min_height_m
	_bonnet_max_retreat_m = mount.max_retreat_m


func is_chase_mode() -> bool:
	return camera_mode == Mode.CHASE or camera_mode == Mode.CHASE_CLOSE


func _active_chase() -> Dictionary:
	return _chase_close if camera_mode == Mode.CHASE_CLOSE else _chase


func toggle_camera_mode() -> void:
	var cycle: Array[int] = [Mode.CHASE, Mode.CHASE_CLOSE, Mode.BONNET]
	if vehicle != null and vehicle.cockpit_camera_enabled:
		cycle.append(Mode.COCKPIT)
	var idx := cycle.find(camera_mode)
	camera_mode = cycle[(idx + 1) % cycle.size()] if idx >= 0 else Mode.CHASE
	snap_to_target()


func get_camera_mode_label() -> String:
	return ["CHASE", "BONNET", "COCKPIT", "CHASE CLOSE"][camera_mode]


func snap_to_target() -> void:
	var mixer := get_node_or_null("/root/SoundSettings")
	if mixer != null:
		mixer.set_camera(not is_chase_mode())
	if vehicle == null or camera == null:
		return
	if is_chase_mode():
		_follow_angles = _vehicle_chase_angles(vehicle.global_basis)
		_update_vertical(0.0, true)
		_ground_lift = 0.0
		_required_ground_lift = 0.0
	_update_camera_transform(vehicle.global_position)
	vehicle.set_glass_cockpit_view(camera_mode == Mode.COCKPIT)
	var cockpit_animation := vehicle.get_node_or_null("CockpitAnimation") as RallyCockpitAnimation
	if cockpit_animation != null:
		cockpit_animation.set_cockpit_view(camera_mode == Mode.COCKPIT)


func _process(delta: float) -> void:
	if vehicle == null or camera == null:
		return
	var look := Input.get_axis(InputBindings.LOOK_RIGHT, InputBindings.LOOK_LEFT)
	var look_limit := LOOK_LIMIT
	var look_speed := LOOK_SPEED
	if is_chase_mode():
		var active := _active_chase()
		look_limit = deg_to_rad(active.manual_look.limit_deg)
		look_speed = deg_to_rad(active.manual_look.speed_deg_per_s)
	_look_yaw = move_toward(_look_yaw, look * look_limit, delta * look_speed)
	var anchor := vehicle.global_transform
	if is_chase_mode():
		if get_tree().physics_interpolation:
			anchor = vehicle.get_global_transform_interpolated()
		_update_chase_follow(anchor.basis, delta)
		var ground: Dictionary = _active_chase().ground
		var response: float = ground.rise_response_s if _required_ground_lift > _ground_lift else ground.fall_response_s
		_ground_lift = lerpf(_ground_lift, _required_ground_lift, _response_weight(response, delta))
	_update_camera_transform(anchor.origin)


func _physics_process(delta: float) -> void:
	if vehicle != null and camera != null and is_chase_mode():
		_update_vertical(delta, false)
		_probe_ground(calculate_desired_position())


func _update_vertical(delta: float, snap: bool) -> void:
	var profile := _active_chase()
	_vertical.update(vehicle, course, -_chase_basis().z, profile,
		camera_mode == Mode.CHASE_CLOSE, delta, snap)


func _update_chase_follow(basis: Basis, delta: float) -> void:
	var target := _vehicle_chase_angles(basis)
	var follow: Dictionary = _active_chase().follow
	var deadzone := deg_to_rad(follow.angular_deadzone_deg)
	_follow_angles.x = _follow_angle(_follow_angles.x, target.x, follow.pitch_response_s, deadzone, delta)
	_follow_angles.y = _follow_angle(_follow_angles.y, target.y, follow.yaw_response_s, deadzone, delta)
	_follow_angles.z = _follow_angle(_follow_angles.z, target.z, follow.roll_response_s, deadzone, delta)
	var max_lag := deg_to_rad(follow.max_yaw_lag_deg)
	_follow_angles.y = target.y - clampf(angle_difference(_follow_angles.y, target.y), -max_lag, max_lag)


func _vehicle_chase_angles(source_basis: Basis) -> Vector3:
	var basis := source_basis.orthonormalized()
	var forward := -basis.z
	var horizontal := Vector2(forward.x, forward.z)
	var yaw := _follow_angles.y
	if horizontal.length_squared() > 0.000001:
		yaw = atan2(-forward.x, -forward.z)
	var pitch := asin(clampf(forward.y, -1.0, 1.0))
	var heading_basis := Basis.from_euler(Vector3(pitch, yaw, 0.0))
	var roll := heading_basis.x.signed_angle_to(basis.x, heading_basis.z)
	var follow: Dictionary = _active_chase().follow
	return Vector3(pitch * float(follow.pitch_influence), yaw, roll * float(follow.roll_influence))


func _response_weight(seconds: float, delta: float) -> float:
	return 1.0 if seconds <= 0.0 else 1.0 - exp(-delta / seconds)


func _follow_angle(current: float, target: float, seconds: float, deadzone: float, delta: float) -> float:
	var difference := angle_difference(current, target)
	if seconds > 0.0 and absf(difference) < deadzone:
		return current
	return current + difference * _response_weight(seconds, delta)


func _chase_basis() -> Basis:
	return Basis.from_euler(_follow_angles) * Basis(Vector3.UP, _look_yaw)


func _probe_ground(position: Vector3) -> void:
	var ground: Dictionary = _active_chase().ground
	if not ground.enabled:
		_required_ground_lift = 0.0
		return
	var clearance: float = ground.clearance_m
	var probe: float = ground.probe_height_m
	var query := PhysicsRayQueryParameters3D.create(
		position + Vector3.UP * probe,
		position - Vector3.UP * probe,
		int(ground.collision_mask),
		[vehicle.get_rid()]
	)
	query.hit_back_faces = false
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	_required_ground_lift = 0.0
	if not hit.is_empty():
		_required_ground_lift = maxf(0.0, hit.position.y + clearance - position.y)


func _build_chase_pose(anchor: Vector3) -> Transform3D:
	var position := anchor + _chase_position_offset() + Vector3.UP * _ground_lift
	var target := anchor + _chase_target_offset() + Vector3.UP * _ground_lift * (1.0 - float(_active_chase().ground.pitch_compensation))
	var direction := (target - position).normalized()
	var up := _chase_basis().y
	if absf(direction.dot(up)) > 0.999:
		up = _chase_basis().x
	return Transform3D(Basis.looking_at(direction, up), position)


func _update_camera_transform(anchor: Vector3) -> void:
	if not vehicle.cockpit_camera_enabled and camera_mode == Mode.COCKPIT:
		camera_mode = Mode.CHASE
	if camera_mode == Mode.COCKPIT:
		var view_basis := Basis(Vector3.UP, _look_yaw) * Basis(Vector3.RIGHT, deg_to_rad(cockpit_pitch_degrees))
		global_transform = vehicle.global_transform * Transform3D(view_basis, cockpit_eye_offset_metres)
		camera.fov = cockpit_field_of_view_degrees
		camera.near = 0.035
		return
	if is_chase_mode():
		var active := _active_chase()
		global_transform = _build_chase_pose(anchor)
		camera.fov = active.framing.fov_deg
		camera.near = active.framing.near_clip_m
		return
	global_position = calculate_desired_position()
	look_at(calculate_look_target(), vehicle.global_basis.y if _has_calibrated_bonnet else Vector3.UP)
	camera.fov = _bonnet_fov_deg
	camera.near = BONNET_NEAR_METRES if _has_calibrated_bonnet else 0.25


func _effective_bonnet_mount() -> Vector3:
	var mount := _bonnet_mount + Vector3(0.0, _bonnet_height_offset_m, -_bonnet_forward_offset_m)
	if _has_calibrated_bonnet:
		# Keep the lens above the hood and in front of the windshield.
		mount.y = maxf(mount.y, _bonnet_min_height_m)
		mount.z = minf(mount.z, _bonnet_mount.z + _bonnet_max_retreat_m)
	return mount


func calculate_desired_position() -> Vector3:
	if camera_mode == Mode.COCKPIT:
		return vehicle.global_transform * cockpit_eye_offset_metres
	if camera_mode == Mode.BONNET:
		return vehicle.global_transform * _effective_bonnet_mount()
	return vehicle.global_position + _chase_position_offset()


func _chase_position_offset() -> Vector3:
	var framing: Dictionary = _active_chase().framing
	return _chase_basis() * Vector3(0.0, framing.height_m, framing.distance_m) + Vector3.UP * _vertical.height


func calculate_look_target() -> Vector3:
	if camera_mode == Mode.COCKPIT:
		return calculate_desired_position() - global_basis.z * 12.0
	if camera_mode == Mode.BONNET:
		var mount := _effective_bonnet_mount()
		var direction := Vector3(0.0, 0.95 + _bonnet_height_offset_m, -bonnet_look_ahead_metres) - mount
		if _has_calibrated_bonnet:
			direction = Vector3.FORWARD.rotated(Vector3.RIGHT, deg_to_rad(BONNET_PITCH_DEGREES + _bonnet_pitch_offset_deg))
		elif not is_zero_approx(_bonnet_pitch_offset_deg):
			direction = direction.rotated(Vector3.RIGHT, deg_to_rad(_bonnet_pitch_offset_deg))
		return vehicle.global_transform * (mount + direction.rotated(Vector3.UP, _look_yaw))
	return vehicle.global_position + _chase_target_offset()


func _chase_target_offset() -> Vector3:
	var framing: Dictionary = _active_chase().framing
	var offset := _chase_basis() * Vector3(0.0, framing.look_height_m, -float(framing.look_ahead_m))
	if _vertical.pitch == 0.0 and _vertical.height == 0.0:
		return offset
	# Rotate the sight line independently of the boom. Keep its horizontal heading.
	var boom := _chase_position_offset()
	var ray := offset - boom + Vector3.UP * _vertical.height
	var span := maxf(0.01, Vector2(ray.x, ray.z).length())
	# Leave a margin below the car even at minimum distance and narrow FOV.
	var aim := atan2(ray.y, span) + _vertical.pitch
	var car_angle := atan2(-boom.y, maxf(0.01, Vector2(boom.x, boom.z).length()))
	var upper := car_angle + deg_to_rad(float(framing.fov_deg) * 0.5 - 6.0)
	offset.y = boom.y + span * tan(minf(aim, maxf(upper, atan2(ray.y, span))))
	return offset


func _load_chase_profile() -> void:
	_chase_base = _default_chase_dict()
	_merge_chase_profile(_chase_base, CHASE_PROFILE)
	_chase_close_base = _chase_base.duplicate(true)
	if FileAccess.file_exists(CHASE_CLOSE_PROFILE):
		_merge_chase_profile(_chase_close_base, CHASE_CLOSE_PROFILE)
	if not vehicle.rally_profile_path.is_empty():
		var override_dir := vehicle.rally_profile_path.get_base_dir()
		var override_path := override_dir.path_join("chase_camera.json")
		if FileAccess.file_exists(override_path):
			_merge_chase_profile(_chase_base, override_path)
		var close_override_path := override_dir.path_join("chase_close_camera.json")
		if FileAccess.file_exists(close_override_path):
			_merge_chase_profile(_chase_close_base, close_override_path)
	_apply_camera_settings()


func _apply_camera_settings() -> void:
	_chase = _chase_base.duplicate(true)
	_chase_close = _chase_close_base.duplicate(true)
	_bonnet_height_offset_m = 0.0
	_bonnet_forward_offset_m = 0.0
	_bonnet_pitch_offset_deg = 0.0
	_bonnet_fov_deg = base_field_of_view_degrees
	var cfg := get_node_or_null("/root/CameraSettings")
	if cfg == null:
		return
	for pair in [["chase", _chase], ["chase_close", _chase_close]]:
		var cid: String = pair[0]
		var target_profile: Dictionary = pair[1]
		target_profile.framing.distance_m = maxf(0.1, float(target_profile.framing.distance_m) + float(cfg.call("get_value", cid, "distance_offset_m")))
		target_profile.framing.height_m = float(target_profile.framing.height_m) + float(cfg.call("get_value", cid, "height_offset_m"))
		target_profile.framing.fov_deg = float(cfg.call("get_value", cid, "fov_deg"))
		target_profile.slope_gain = float(cfg.call("get_value", cid, "slope_follow_pct")) / 100.0
		target_profile.preview_scale = float(cfg.call("get_value", cid, "vertical_preview_pct")) / 100.0
		var stiff := maxf(0.5, 1.0 + float(cfg.call("get_value", cid, "follow_stiffness_pct")) / 100.0)
		target_profile.follow.yaw_response_s = float(target_profile.follow.yaw_response_s) / stiff
		target_profile.follow.pitch_response_s = float(target_profile.follow.pitch_response_s) / stiff
		target_profile.follow.roll_response_s = float(target_profile.follow.roll_response_s) / stiff
	if float(_chase.framing.distance_m) < float(_chase_close.framing.distance_m) + 0.5:
		_chase_close.framing.distance_m = maxf(0.1, float(_chase.framing.distance_m) - 0.5)
	_bonnet_height_offset_m = float(cfg.call("get_value", "bonnet", "height_offset_m"))
	_bonnet_forward_offset_m = float(cfg.call("get_value", "bonnet", "forward_offset_m"))
	_bonnet_pitch_offset_deg = float(cfg.call("get_value", "bonnet", "pitch_offset_deg"))
	_bonnet_fov_deg = float(cfg.call("get_value", "bonnet", "fov_deg"))


func _default_chase_dict() -> Dictionary:
	return {
		"framing": {
			"distance_m": chase_distance_metres, "height_m": chase_height_metres,
			"look_ahead_m": chase_look_ahead_metres, "look_height_m": chase_look_height_metres,
			"fov_deg": base_field_of_view_degrees, "near_clip_m": 0.25,
		},
		"follow": {
			"yaw_response_s": 0.0, "pitch_response_s": 0.0, "roll_response_s": 0.0,
			"pitch_influence": 0.0, "roll_influence": 0.0,
			"angular_deadzone_deg": 0.0, "max_yaw_lag_deg": 180.0,
		},
		"ground": {
			"enabled": false, "clearance_m": 1.0, "probe_height_m": 8.0,
			"collision_mask": 1, "rise_response_s": 0.0, "fall_response_s": 0.78,
			"pitch_compensation": 1.0,
		},
		"manual_look": {"limit_deg": rad_to_deg(LOOK_LIMIT), "speed_deg_per_s": rad_to_deg(LOOK_SPEED)},
	}


func _merge_chase_profile(target_profile: Dictionary, path: String) -> void:
	var document: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not document is Dictionary or document.get("version") != 1:
		push_warning("Invalid chase camera profile: " + path)
		return
	var ranges := {
		"distance_m": Vector2(0.1, 100.0), "height_m": Vector2(-20.0, 50.0),
		"look_ahead_m": Vector2(0.0, 100.0), "look_height_m": Vector2(-20.0, 50.0),
		"fov_deg": Vector2(1.0, 179.0), "near_clip_m": Vector2(0.01, 5.0),
		"yaw_response_s": Vector2(0.0, 10.0), "pitch_response_s": Vector2(0.0, 10.0),
		"roll_response_s": Vector2(0.0, 10.0), "pitch_influence": Vector2(0.0, 1.0),
		"roll_influence": Vector2(0.0, 1.0), "angular_deadzone_deg": Vector2(0.0, 15.0),
		"max_yaw_lag_deg": Vector2(0.0, 180.0), "clearance_m": Vector2(0.0, 10.0),
		"probe_height_m": Vector2(0.1, 50.0), "collision_mask": Vector2(1.0, 4294967295.0),
		"rise_response_s": Vector2(0.0, 10.0), "fall_response_s": Vector2(0.0, 10.0),
		"pitch_compensation": Vector2(0.0, 1.0), "limit_deg": Vector2(0.0, 180.0),
		"speed_deg_per_s": Vector2(0.0, 3600.0),
	}
	for section: String in target_profile:
		var overrides: Variant = document.get(section, {})
		if not overrides is Dictionary:
			push_warning("Invalid chase camera section %s in %s" % [section, path])
			continue
		for key: String in target_profile[section]:
			if not overrides.has(key):
				continue
			var value: Variant = overrides[key]
			if key == "enabled" and value is bool:
				target_profile[section][key] = value
				continue
			if ranges.has(key) and (value is float or value is int):
				var bounds: Vector2 = ranges[key]
				if is_finite(value) and value >= bounds.x and value <= bounds.y and (key != "collision_mask" or floor(value) == value):
					target_profile[section][key] = value
					continue
			push_warning("Invalid chase camera setting %s.%s in %s" % [section, key, path])
