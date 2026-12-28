extends RefCounted
## Per-wheel contact scheduling. Only a measured support can seed a prediction.
const Map := preload("res://scripts/physics/contact_complexity_map.gd")
const FULL := 3
var grid := Map.new()
var shadow := false
var selected := 0
var skipped := 0
var guards := 0
var priorities := [FULL, FULL, FULL, FULL]
var forecasts := [{}, {}, {}, {}]
var _previous_pose := Transform3D.IDENTITY
var _pose := Transform3D.IDENTITY
var _last_frame := -1
var _tick := 0
var _enabled := false
var _prior_selected := 0
var _axis := [Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]
var _distance := [INF, INF, INF, INF]
var _load := [0.0, 0.0, 0.0, 0.0]
var _cooldown := [0, 0, 0, 0]
var _expected := [{}, {}, {}, {}]
var _stable := [0, 0, 0, 0]
var _guard := PhysicsShapeQueryParameters3D.new()
var _box := BoxShape3D.new()
var _bound := Vector3.ZERO

func _init() -> void:
	_guard.shape = _box
	_guard.collide_with_areas = false
	_guard.collide_with_bodies = true

func reset() -> void:
	_last_frame = -1
	_tick = 0
	_enabled = false
	_cooldown.fill(0)
	_expected.fill({})
	_stable.fill(0)
	selected = 0
	skipped = 0
	guards = 0
	priorities.fill(FULL)
	forecasts.fill({})

func begin(state: PhysicsDirectBodyState3D, tandem: bool, local_tick: int = -1) -> void:
	var frame := local_tick if local_tick >= 0 else Engine.get_physics_frames()
	if frame != _last_frame + 1:
		reset()
	_prior_selected = selected
	selected = 0
	skipped = 0
	guards = 0
	forecasts.fill({})
	priorities.fill(FULL)
	_previous_pose = _pose
	_pose = state.transform
	_enabled = not tandem and _tick > 1 and absf(state.step - 1.0 / 120.0) < 0.00001 \
		and state.get_contact_count() == 0 and _pose.basis.y.y > 0.85 \
		and state.linear_velocity.length_squared() > 1.0 and state.linear_velocity.length_squared() < 225.0 and state.angular_velocity.length_squared() < 0.64 \
		and absf(state.linear_velocity.dot(_pose.basis.y)) < 0.7 \
		and _pose.origin.distance_squared_to(_previous_pose.origin) < 0.0225
	if not _enabled:
		_stable.fill(0)
		_expected.fill({})
	_last_frame = frame
	_tick += 1

static func _extent(axis: Vector3, n: Vector3, radius: float, width: float) -> float:
	var a := absf(axis.dot(n))
	return radius * sqrt(maxf(0.0, 1.0 - a * a)) + 0.5 * width * a

func select(sim, body: RigidBody3D, space: PhysicsDirectSpaceState3D, i: int,
		axis: Vector3, bump: float, travel: float) -> Dictionary:
	if not _enabled:
		return {}
	var prior_axis: Vector3 = _axis[i]
	_axis[i] = axis
	var load_n: float = sim.wheel_loads[i]
	var change := absf(load_n - float(_load[i]))
	_load[i] = load_n
	var c: Dictionary = sim.last_contacts[i]
	var last_distance: float = _distance[i]
	_distance[i] = c.get("distance", INF)
	var bit := 1 << i
	if (_prior_selected & bit) != 0:
		return {}
	# Check the first real support after a skipped step before trusting this wheel again.
	var expected: Dictionary = _expected[i]
	if not expected.is_empty():
		_expected[i] = {}
		if not c.get("hit", false) or not is_instance_valid(expected.collider) or c.collider != expected.collider \
				or absf(float(c.distance) - float(expected.distance)) > 0.001 \
				or Vector3(c.normal).dot(expected.normal) < 0.999962:
			_cooldown[i] = 60
	if _cooldown[i] > 0:
		_cooldown[i] -= 1
		_stable[i] = 0
		return {}
	if load_n < 300.0 or change > load_n * 0.20 or absf(sim.unsprung_rig.u[i]) > 0.35 \
			or prior_axis.dot(axis) < 0.99995 or not c.get("hit", false) or not c.is_tread \
			or c.collision_count != 1 or c.isolated or not c.coherent or c.low_confidence \
			or c.deep_recovery or c.recovered_overlap or c.elevated_m > 0.0 or not c.barrier_hits.is_empty():
		_stable[i] = 0
		return {}
	var terrain = c.collider
	if not is_instance_valid(terrain) or not terrain is StaticBody3D or not terrain.is_inside_tree() \
			or terrain.is_queued_for_deletion() or not terrain.get_meta("is_stage_road", false) \
			or terrain.get_meta("collision_role", "") != "terrain" or (terrain.collision_layer & body.collision_mask & ~FordRallyVehicleSimulation.UNDERBODY_LAYER) == 0:
		_stable[i] = 0
		return {}
	_stable[i] += 1
	# Stagger the two diagonals. Higher risk reduces eligibility independently.
	var phase := 0 if i == 0 or i == 3 else 1
	if _stable[i] < 3 or (_tick & 1) != phase or last_distance != c.distance:
		return {}
	var hub: Vector3 = sim.wheel_positions_local[i]
	var center := _pose * hub
	var delta := center - _previous_pose * hub
	var radius: float = sim.wheel_radii[i]
	var width: float = sim.wheel_widths[i]
	var xz := Vector2(center.x, center.z)
	var bound := Vector2(radius, width * 0.5).length()
	var risk := grid.corridor_risk(xz, xz + Vector2(delta.x, delta.z), bound)
	if change > load_n * 0.1 or absf(sim.unsprung_rig.u[i]) > 0.18:
		risk = maxi(2, risk)
	priorities[i] = risk
	if risk == FULL or (risk == 2 and ((_tick & 3) != phase or delta.length_squared() > 0.0049)):
		return {}
	var n: Vector3 = c.normal
	var up := _pose.basis.y
	if n.dot(up) < 0.9:
		return {}
	var offset := (float(c.distance) - radius) * n.dot(_previous_pose.basis.y) + _extent(prior_axis, n, radius, width)
	var distance := radius + (offset + delta.dot(n) - _extent(axis, n, radius, width)) / up.dot(n)
	var fraction := (distance - radius + bump) / travel
	if not is_finite(fraction) or fraction < 0.05 or fraction > 0.95 or absf(distance - float(c.distance)) > 0.00020:
		return {}
	# Keep the last measured distance on a stable quantized plateau.
	distance = c.distance
	fraction = c.safe_fraction
	# The map omits props, moving bodies and streamed obstacles. Test the entire
	# cylinder path against everything except the last road body and the car.
	var size := Vector3.ONE * (2.0 * (bound + 0.02)) + Vector3.UP * travel
	if size != _bound:
		_box.size = size
		_bound = size
	_guard.transform = Transform3D(_pose.basis, center + up * (bump - travel * 0.5))
	_guard.exclude = [body.get_rid(), terrain.get_rid()]
	_guard.collision_mask = body.collision_mask & ~FordRallyVehicleSimulation.UNDERBODY_LAYER
	guards += 1
	if not space.intersect_shape(_guard, 1).is_empty():
		priorities[i] = FULL
		_stable[i] = 0
		return {}
	var move := delta - up * (distance - radius) + _previous_pose.basis.y * (float(c.distance) - radius)
	var hit := {"position": c.position + move.slide(n), "normal": n, "distance": distance,
		"collider": terrain, "safe_fraction": fraction, "global_safe_fraction": fraction,
		"collision_count": 0, "alignment": up.dot(n), "predicted": true}
	_expected[i] = hit
	forecasts[i] = hit
	selected |= bit
	if shadow:
		return {}
	skipped |= bit
	return hit
