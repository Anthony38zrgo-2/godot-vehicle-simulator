extends RefCounted
## Fulvia landing diagnostics. Keep the last eight events across sessions.
const DIR := "user://fulvia_landings"
const PRE := 36
const POST := 90
const HEADER := "tick,x,y,z,vx,vy,vz,nose_up,pitch_rad_s,body_y_ns,peak_y_ns,hit_local_x,hit_local_y,hit_local_z,grounded"
var rows: Array[PackedFloat64Array] = []
var colliders: Array[String] = []
var remaining := 0
var header := HEADER


func _init() -> void:
	for wheel in ["fl", "fr", "rl", "rr"]:
		for field in ["load_n", "travel_m", "speed_m_s", "deflection_m", "bump_n",
				"rim_overlap_m", "radial_ns", "contact_y_ns"]:
			header += "," + wheel + "_" + field


func reset() -> void:
	if remaining > 0:
		flush()
	rows.clear()
	colliders.clear()
	remaining = 0


func sample(state: PhysicsDirectBodyState3D, sim: FordRallyVehicleSimulation, grounded: bool,
		fall_speed: float, impulse: float, peak: float, hit: Vector3, collider: String) -> void:
	var rig := sim.unsprung_rig
	if remaining == 0 and grounded and fall_speed < 2.5 and peak < 1000.0 and rig.t_rim_overlap_m.max() < 0.003:
		if not rows.is_empty():
			rows.clear()
			colliders.clear()
		return
	var pose := state.transform
	var p := pose.origin
	var v := state.linear_velocity
	var row := PackedFloat64Array([Engine.get_physics_frames(), p.x, p.y, p.z, v.x, v.y, v.z,
		-pose.basis.z.y, state.angular_velocity.dot(pose.basis.x), impulse, peak, hit.x, hit.y, hit.z, float(grounded)])
	for i in 4:
		row.append(sim.wheel_loads[i])
		row.append(rig.q[i])
		row.append(rig.u[i])
		row.append(rig.s_defl[i])
		row.append(sim.suspension_model.last_bump_forces_n[i])
		row.append(rig.t_rim_overlap_m[i])
		row.append(rig._radial_impulse_ns[i])
		row.append(rig._contact_vertical_impulse_ns[i])
	rows.append(row)
	colliders.append(collider)
	if remaining > 0:
		remaining -= 1
		if remaining == 0:
			flush()
			rows.clear()
			colliders.clear()
	elif grounded:
		remaining = POST
	elif rows.size() > PRE:
		rows.pop_front()
		colliders.pop_front()


func flush() -> void:
	_save.call_deferred(rows.duplicate(), colliders.duplicate())


func _save(samples: Array[PackedFloat64Array], hits: Array[String]) -> void:
	var folder := DIR.path_join("tests") if DisplayServer.get_name() == "headless" else DIR
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(folder))
	var path := ""
	var oldest := INF
	for i in 8:
		var candidate := folder.path_join("landing_%02d.csv" % i)
		if not FileAccess.file_exists(candidate):
			path = candidate
			break
		var modified := FileAccess.get_modified_time(candidate)
		if modified < oldest:
			oldest = modified
			path = candidate
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		push_warning("Cannot save landing trace: " + path)
		return
	file.store_line(header + ",collider")
	for i in samples.size():
		var fields := PackedStringArray(Array(samples[i]))
		fields.append(hits[i])
		file.store_csv_line(fields)
	file.close()
	print("FULVIA_LANDING_TRACE ", ProjectSettings.globalize_path(path))
