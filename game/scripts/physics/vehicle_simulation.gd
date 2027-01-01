class_name FordRallyVehicleSimulation
extends RefCounted

# Reserved for chassis-only road geometry. Wheel sweeps and recovery rays
# always sample the detailed surface.
const UNDERBODY_LAYER := 1 << 24
const PROFILE_PATH := "res://data/vehicles/ford-escort-rs2000/vehicle.json"
# preload directo: no depende de la caché global de clases del editor.
const TIRE_FREQUENCY_HZ := 120
const TIRE_THERMAL_PERIOD := 1.0 / 60.0
const ENGINE_THERMAL_PERIOD := 1.0 / 60.0
const FUEL_PERIOD := 1.0 / 120.0
const SubstepOrchestrator = preload("res://scripts/physics/vehicle_substep_orchestrator.gd")
const SUBSTEP_PLANNER_LEGACY := 0
const SUBSTEP_PLANNER_SHADOW := 1
const SUBSTEP_PLANNER_ORCHESTRATOR := 2

const WHEEL_KEYS := ["front_left", "front_right", "rear_left", "rear_right"]

var profile: Dictionary = { }
var domains: Dictionary = { }
var asset_manifest: Dictionary = { }
var mass_model := VehicleMassModel.new()
var suspension_model := VehicleSuspensionModel.new()
var unsprung_rig := UnsprungSuspensionRig.new()
var tire_model := TireModel.new()
var powertrain_model := VehiclePowertrainModel.new()
var brake_model := VehicleBrakeModel.new()
var aero_model := VehicleAerodynamicModel.new()
var dirt := preload("res://scripts/physics/dirt_model.gd").new()
var dirt_radiator_enabled := true
var dirt_accumulating := false
var thermal_model := VehicleThermalModel.new()
var alignment_collision_damage: Array[float] = [0.0, 0.0, 0.0, 0.0]
var brake_collision_loss: Array[float] = [0.0, 0.0, 0.0, 0.0]
var wheel_positions_local: Array[Vector3] = []
var wheel_radii: Array[float] = []
var wheel_widths: Array[float] = []
var wheel_spins: Array[float] = [0.0, 0.0, 0.0, 0.0]
var wheel_slips: Array[Vector2] = [Vector2.ZERO, Vector2.ZERO, Vector2.ZERO, Vector2.ZERO]
# Signed velocities at the last tire solve, shared with the thermal model.
var wheel_longitudinal_m_s: Array[float] = [0.0, 0.0, 0.0, 0.0]
var wheel_slip_m_s: Array[float] = [0.0, 0.0, 0.0, 0.0]
var wheel_contact_points: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]
var wheel_contact_normals: Array[Vector3] = [Vector3.UP, Vector3.UP, Vector3.UP, Vector3.UP]
var wheel_surfaces: Array[String] = ["Unknown", "Unknown", "Unknown", "Unknown"]
var wheel_loads: Array[float] = [0.0, 0.0, 0.0, 0.0]
var wheel_visual_pivots: Array[Node3D] = []
var wheel_visuals: Array[Node3D] = []
var wheel_rotation_angles: Array[float] = [0.0, 0.0, 0.0, 0.0]
var contact_query_count: int = 0
var contact_overlap_query_count: int = 0
class TireStepKinematics:
	var point: Vector3
	var point_velocity: Vector3
	var forward: Vector3
	var right: Vector3
	var camber: float
	var wheel_camber: float
	var longitudinal_speed: float
	var lateral_speed: float


var use_rust_tire_batch := false
var native_wheels := not OS.get_cmdline_user_args().has("--wheel-dynamics=legacy")
var log_contact_frequency := OS.get_cmdline_user_args().has("--log-contact-frequency")
var substep_orchestrator: SubstepOrchestrator = _create_substep_orchestrator()
var substep_planner_mode: int = _default_substep_planner_mode()
var native_wheel_steps := 0
var _adaptive_pred_ray: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.new()
var _adaptive_pred_exclude: Array[RID] = []


static func _create_substep_orchestrator() -> SubstepOrchestrator:
	var orch := SubstepOrchestrator.new()
	if _default_substep_planner_mode() == SUBSTEP_PLANNER_ORCHESTRATOR and not OS.get_cmdline_user_args().has("--substep-fixed"):
		orch.adaptive_substeps_enabled = true
	return orch


static func _default_substep_planner_mode() -> int:
	var args := OS.get_cmdline_user_args()
	if args.has("--substep-planner=legacy"):
		return SUBSTEP_PLANNER_LEGACY
	if args.has("--substep-planner=shadow"):
		return SUBSTEP_PLANNER_SHADOW
	return SUBSTEP_PLANNER_ORCHESTRATOR


var _wheel_geometry := PackedVector3Array()
var _wheel_params := PackedFloat64Array()
var _wheel_chassis := PackedFloat64Array()
var _wheel_cached_arms_axes := PackedVector3Array()
var _wheel_cached_scalars := PackedFloat64Array()
var _wheel_config_version := -1
var _wheel_chassis_elasto_dt := -1.0
var _rust_tire_cache_populated := false
var _tire_step_kinematics: Array[TireStepKinematics] = [
	TireStepKinematics.new(), TireStepKinematics.new(),
	TireStepKinematics.new(), TireStepKinematics.new(),
]
var _tire_step_loads := PackedFloat64Array([0.0, 0.0, 0.0, 0.0])
# Optional observer for the contact prediction probe. Never supplies physics inputs.
var contact_audit: RefCounted = null
var contact_scheduler: RefCounted = null
var predicted_wheels := 0
var fixed_60_contacts := false
var held_wheels := 0
var _landing_full_ticks := 0
var _last_contact_frame := -1
var wheel_result_limit := 16
var wheel_result_retry := false
# Optional probe counters, indexed by returned hits (0..16), then retries and elapsed µs.
var wheel_result_stats: Array[int] = []

var profile_tire_transients := false
# Timestamp, total step, contact preparation, tire solver, airborne solver,
# internal substeps, wheels unloaded at tick end, sweeps, overlaps, radial inversions.
var tire_transient_sample := PackedInt64Array()
var audit_step_timing_only := false
var audit_substep_metrics := false
var audit_last_step_us: int = 0
var substep_audit: Dictionary = {}
# Experimento de Fase 6 (aislado del planificador, desactivado por defecto):
# acoplamiento predictor-corrector acotado rueda-neumático con commit único.
var wheel_tire_iterative_coupling_enabled := false
var wheel_tire_coupling_iterations := 2
var _coupled_eval_spins := PackedFloat64Array([0.0, 0.0, 0.0, 0.0])
var _coupled_prov_passes := 0
var presentation_build_count: int = 0
var wheel_contact_casts: Array[ShapeCast3D] = []
var _overlap_query := PhysicsShapeQueryParameters3D.new()
var _overlap_exclude_rids: Array[RID] = []
var _wheel_permanent_rids: Array[RID] = []
var _collider_surface_cache: Dictionary = {}
# Paso 2.1 Jolt fix: márgenes explícitos fijos para eliminar el sesgo por
# defecto de 0.04 m que inflaba la deflexión radial δ.
const SHAPECAST_CYLINDER_MARGIN := 0.005
const SHAPECAST_MARGIN := 0.002
# Paso 2.3: impactos laterales de barrera excluidos temporalmente para buscar
# el asfalto debajo. Se guardan en este array local durante el paso y se
# entregan a _collect_wheel_cast_impacts() en vez de releer el ShapeCast ya
# modificado al final del frame.
var last_barrier_hits: Array = [[], [], [], []]
# Paso 3.1: discriminación Flanco (sidewall) vs Banda (tread) con el eje de
# giro de la rueda. axial = |n · spin_axis|.
const SIDEWALL_AXIAL_MIN := 0.70
const TREAD_AXIAL_MAX := 0.45
const TREAD_UP_MIN := 0.25
const SUPPORT_WORLD_UP_MIN := 0.15
const ELEVATED_RECOVERY_UP_MIN := 0.0
# Paso 3.3: sensibilidad de carga en lugar de tope duro de agarre.
# La ley mu_eff = mu0*(fz/fz_nom)^(-k) vive en TireModel.load_adjusted_mu()
# (k 0.10-0.20). Aquí solo queda el tope de recuperación de baja confianza.
const RECOVERY_FZ_CAP_MULT := 2.4
# Paso 0.1 Jolt fix: firma de solapamiento. Se arma al crear los casts para
# que se imprima UNA vez en el primer tick (igual que la estabilidad) y se
# puede volver a pedir con request_overlap_signature_diagnostic().
const OVERLAP_DIAGNOSTIC_BURY_M := 0.05
var debug_overlap_signature_requested := false
## Última firma capturada ({} hasta que se ejecuta el diagnóstico).
var last_overlap_signature: Dictionary = {}
# Auditoría §3: último contacto por rueda (hit, punto, normal, collider,
# distancia usada por la ley radial, fracción segura y apoyo seleccionado).
var last_contacts: Array[Dictionary] = [{}, {}, {}, {}]
var contact_frequency_samples: int = 0
var contact_frequency_elapsed_s: float = 0.0
var mass_state: Dictionary = { }
var maximum_substep_seconds: float = 0.002
var configured_substeps_per_tick: int = 0
var configured_substep_hz: int = 120
var configured_powertrain_hz: int = 120
var configured_tangential_tire_hz: int = TIRE_FREQUENCY_HZ
var _powertrain_step_samples: int = 0
var _powertrain_acc_time_s: float = 0.0
var _powertrain_tire_acc: Array[float] = [0.0, 0.0, 0.0, 0.0]
var _powertrain_brake_acc: Array[float] = [0.0, 0.0, 0.0, 0.0]
var _powertrain_spin_damp_acc: Array[float] = [0.0, 0.0, 0.0, 0.0]
var _powertrain_spin_stiff_acc: Array[float] = [0.0, 0.0, 0.0, 0.0]
var _pt_step_spin_damping: Array[float] = [0.0, 0.0, 0.0, 0.0]
var _pt_avg_tire_reactions: Array[float] = [0.0, 0.0, 0.0, 0.0]
var _pt_avg_brake_torques: Array[float] = [0.0, 0.0, 0.0, 0.0]
# Caché de subpaso para desacoplar evaluación tangencial de neumáticos / charcos / jacking
# cuando la suspensión corre a mayor frecuencia que configured_tangential_tire_hz.
var _substep_cached_valid: Array[bool] = [false, false, false, false]
var _substep_cached_fz_n: Array[float] = [0.0, 0.0, 0.0, 0.0]
var _substep_cached_tire_force: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]
var _substep_cached_sat_torque: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]
var _substep_cached_mz_nm: Array[float] = [0.0, 0.0, 0.0, 0.0]
var _substep_cached_raw_tire_torque: Array[float] = [0.0, 0.0, 0.0, 0.0]
var _substep_cached_spin_damp: Array[float] = [0.0, 0.0, 0.0, 0.0]
var _substep_cached_spin_stiff: Array[float] = [0.0, 0.0, 0.0, 0.0]
var _substep_cached_tire_power: Array[float] = [0.0, 0.0, 0.0, 0.0]
var _substep_cached_ejection_power: Array[float] = [0.0, 0.0, 0.0, 0.0]
var _substep_cached_lat_n: Array[float] = [0.0, 0.0, 0.0, 0.0]
var _substep_cached_lon_n: Array[float] = [0.0, 0.0, 0.0, 0.0]
var _substep_cached_load_scale: Array[float] = [1.0, 1.0, 1.0, 1.0]
var _substep_cached_thermal_speed: Array[float] = [0.0, 0.0, 0.0, 0.0]
var _substep_cached_thermal_camber: Array[float] = [0.0, 0.0, 0.0, 0.0]
var _substep_cached_thermal_slip_speed: Array[float] = [0.0, 0.0, 0.0, 0.0]
var _substep_cached_thermal_surface: Array[String] = ["Gravel", "Gravel", "Gravel", "Gravel"]
var _substep_cached_thermal_vx: Array[float] = [0.0, 0.0, 0.0, 0.0]
var _substep_cached_thermal_fy: Array[float] = [0.0, 0.0, 0.0, 0.0]
# Buffers preasignados para el bucle de subpasos (cero asignaciones por subpaso).
var _substep_tire_reactions: Array[float] = [0.0, 0.0, 0.0, 0.0]
var _substep_spin_damping: Array[float] = [0.0, 0.0, 0.0, 0.0]
var _substep_spin_stiffness: Array[float] = [0.0, 0.0, 0.0, 0.0]
var _substep_j_tang_hub: Array[float] = [0.0, 0.0, 0.0, 0.0]
var _substep_lat_n: Array[float] = [0.0, 0.0, 0.0, 0.0]
var _substep_lon_n: Array[float] = [0.0, 0.0, 0.0, 0.0]
var _substep_cg_h: Array[float] = [0.5, 0.5, 0.5, 0.5]
var _prev_pt_chassis_omega_local: Vector3 = Vector3.ZERO
var _prev_pt_chassis_omega_valid: bool = false
var _tire_thermal_elapsed := 0.0
# Friction, brake and radial damping work, in joules per wheel.
var _wheel_contact_time := Vector4.ZERO
var _wheel_thermal_work: Array[Vector4] = [Vector4.ZERO, Vector4.ZERO, Vector4.ZERO, Vector4.ZERO]
var _engine_positive_work_j := 0.0
var _engine_thermal_elapsed := 0.0
var _engine_thermal_inputs := Vector4.ZERO
var _engine_thermal_peak_rpm := 0.0
var _fuel_elapsed := 0.0
var _fuel_work_j := 0.0
var last_step_seconds: float = 0.0
var _published_state: Dictionary = { }
var _published_dirty_seq: int = -1
var _pub_dt: float = 0.0
var _pub_speed_kph: float = 0.0
var _pub_throttle: float = 0.0
var _pub_brake: float = 0.0
var _pub_steering: float = 0.0
var _pub_auto_trans: bool = false
var _pub_brake_demand: Array[float] = [0.0, 0.0, 0.0, 0.0]
var _pub_missgear_event: bool = false
var published_state: Dictionary:
	get = get_published_state,
	set = _set_published_state
var publication_sequence: int = 0
var simulation_time_s: float = 0.0
var session_generation: int = 0
var setup_design_values: Dictionary = {}
var setup_values: Dictionary = {}
var setup_design_suspension: Dictionary = {}
var setup_design_powertrain: Dictionary = {}
var wheelbase_m: float = 2.41
var ackermann: float = 0.18
var maximum_steering_angle_rad: float = 0.5585053606381855
var steering_exponent: float = 1.1
var front_steering_ratio: float = 1.0
var rear_steering_ratio: float = 0.0
# 1DOF cremallera/columna de dirección (inercia + muelle asistencia + amortiguación vs Mz + steering_pull).
var steering_rack_enabled: bool = true
var steering_rack_angle_rad: float = 0.0
var steering_rack_vel_rad_s: float = 0.0
var steering_ffb_torque_nm: float = 0.0
var steering_rack_inertia_kg_m2: float = 0.18
var steering_rack_stiffness_nm_per_rad: float = 900.0
var steering_rack_damping_nms_per_rad: float = 36.0
var steering_rack_torque_scale: float = 0.25
var _last_front_road_torque_nm: float = 0.0
# 1DOF torsión de carcasa del neumático (wind-up entre llanta y banda de rodadura).
var carcass_windup_enabled: bool = true
var tire_windup_rad: Array[float] = [0.0, 0.0, 0.0, 0.0]
var tire_belt_spins: Array[float] = [0.0, 0.0, 0.0, 0.0]
var carcass_torsional_stiffness_nm_per_rad: float = 35000.0
var carcass_torsional_damping_ratio: float = 0.55
var carcass_belt_inertia_fraction: float = 0.25
var _carcass_belt_i: PackedFloat64Array = PackedFloat64Array([0.2, 0.2, 0.2, 0.2])
var _carcass_c_t: PackedFloat64Array = PackedFloat64Array([92.0, 92.0, 92.0, 92.0])
var _carcass_rotation_inertia: Array[float] = [0.0, 0.0, 0.0, 0.0]
var _carcass_rotation_torque: Array[float] = [0.0, 0.0, 0.0, 0.0]
var _carcass_belt_bias := PackedFloat64Array([0.0, 0.0, 0.0, 0.0])
var _carcass_belt_gain := PackedFloat64Array([0.0, 0.0, 0.0, 0.0])
var _carcass_cache_valid: bool = false
# Acoplamiento dinámico de masa de combustible (slosh) al chasis.
var fuel_slosh_enabled: bool = true
var _prev_chassis_vel_world: Vector3 = Vector3.ZERO
var _has_prev_chassis_vel: bool = false
# Cinemática de centros instantáneos: Roll Centers, Anti-Dive, Anti-Squat/Anti-Lift y Jacking Forces.
var instant_center_kinematics_enabled: bool = true
var last_kinematic_jacking_forces_n: Array[float] = [0.0, 0.0, 0.0, 0.0]
var last_geometric_load_transfer_n: Array[float] = [0.0, 0.0, 0.0, 0.0]
var last_roll_center_heights_m: Array[float] = [0.0, 0.0, 0.0, 0.0]
# Elastocinemática filtrada de silentblocks y brazos (compliance steer y compliance camber bajo Fy/Fx).
var elastokinematics_enabled: bool = true
var traction_control_enabled: bool = false
var stability_enabled: bool = false
var abs_enabled: bool = false
var assistance_available: Dictionary = { }
var underfloor_document: Dictionary = { }
var weather_controller = null
var puddle_system = null
var river_system = null
const PuddleModel = preload("res://scripts/rally/rally_puddles.gd")
var active_compound_id: String = "gravel_normal"
var compound_catalog: Dictionary = {}
var tire_sources: Dictionary = {}
var last_local_conditions: Array = [{}, {}, {}, {}]
var _ambient_irradiance_w_m2: float = 0.0
var last_puddle_depths_mm: Array[float] = [0.0, 0.0, 0.0, 0.0]
var last_snow_patch_depths_mm: Array[float] = [0.0, 0.0, 0.0, 0.0]
var _water_wheel_positions: PackedVector3Array = PackedVector3Array()
# §closure-6: prototipo de envolvente espacial tandem-cam (comparación).
# Dos apoyos geométricos longitudinales separados por la longitud de huella.
# Mantener separados: distancia de detección, radio geométrico y radio
# efectivo de rodadura. Flag off por defecto hasta completar comparaciones
# de contacto, manejo y coste. Con geometría activa se revisa cuánto
# filtrado temporal sigue haciendo falta para evitar retraso duplicado.
var tandem_cam_enabled := false
var tandem_cam_patch_scale := 1.0
var powertrain_source_path := ""
var active_profile_id: String = ""


func configure(asset_document: Dictionary, manifest_path: String = PROFILE_PATH) -> Dictionary:
	_wheel_config_version = -1
	asset_manifest = asset_document
	var loaded := VehicleProfileLoader.load_profile(manifest_path)
	if not bool(loaded.get("ok", false)):
		return loaded
	profile = loaded["manifest"]
	powertrain_source_path = manifest_path.get_base_dir().path_join(str(profile.domains.powertrain).replace("\\", "/"))
	domains = loaded["domains"]
	tire_sources = loaded["tire_sources"]
	var mass_result := mass_model.configure(domains, asset_manifest)
	if not bool(mass_result.get("ok", false)):
		return mass_result
	mass_state = mass_model.resolve(mass_model.fuel_initial_kg)
	if mass_state.has("inertia_tensor") and mass_state["inertia_tensor"] is Basis:
		unsprung_rig.set_local_inertia_tensor(mass_state["inertia_tensor"])
	unsprung_rig.configure_chassis_torsion(
		domains.get("chassis", { }).get("chassis", { }),
		float((mass_state.get("inertia", Vector3(500.0, 800.0, 1200.0)) as Vector3).z),
	)
	var suspension_result := suspension_model.configure(
		domains,
		asset_manifest.get("geometry", { }),
		mass_state,
	)
	if not bool(suspension_result.get("ok", false)):
		return suspension_result
	tire_model.configure(
		domains,
		loaded["resolved_tire_filters"],
		suspension_model.static_corner_loads_n,
	)
	var powertrain_result := powertrain_model.configure(domains)
	if not bool(powertrain_result.get("ok", false)):
		return powertrain_result
	brake_model.configure(domains)
	aero_model.configure(domains)
	var thermal_result := thermal_model.configure(domains)
	if not bool(thermal_result.get("ok", false)):
		return thermal_result
	underfloor_document = domains \
			.get("underfloor_contact", { }) \
			.get("underfloor_contact", { }) \
			.duplicate(true)
	var steering: Dictionary = domains.get("steering", { }).get("steering", { })
	maximum_steering_angle_rad = float(
		steering.get("max_steering_angle", maximum_steering_angle_rad)
	)
	steering_exponent = float(steering.get("steering_exponent", 1.0))
	front_steering_ratio = float(steering.get("front_steering_ratio", 1.0))
	rear_steering_ratio = float(steering.get("rear_steering_ratio", 0.0))
	ackermann = float(steering.get("ackermann", 0.0))
	steering_rack_inertia_kg_m2 = maxf(float(steering.get("rack_inertia_kg_m2", 0.18)), 0.005)
	steering_rack_stiffness_nm_per_rad = maxf(float(steering.get("rack_stiffness_nm_per_rad", 900.0)), 1.0)
	steering_rack_damping_nms_per_rad = maxf(float(steering.get("rack_damping_nms_per_rad", 36.0)), 0.1)
	steering_rack_torque_scale = clampf(float(steering.get("rack_torque_scale", 0.25)), 0.0, 4.0)
	var coupled: Dictionary = domains.get("coupled_world", { }).get("coupled_world", { })
	var coupled_suspension: Dictionary = coupled.get("suspension", { })

	# 1. Prioridad a enteros directos (subpasos por tick o frecuencia en Hz)
	configured_substeps_per_tick = int(coupled_suspension.get(
		"substeps_per_tick",
		coupled.get("substeps_per_tick", 0)
	))
	configured_substep_hz = int(coupled_suspension.get(
		"substep_frequency_hz",
		coupled.get("physical_frequency_hertz", 0)
	))
	configured_powertrain_hz = maxi(
		1,
		int(coupled.get("powertrain_frequency_hz", 120)),
	)
	configured_tangential_tire_hz = maxi(
		1,
		int(coupled_suspension.get(
			"tangential_tire_frequency_hz",
			coupled.get("tangential_tire_frequency_hz", TIRE_FREQUENCY_HZ),
		)),
	)

	# 2. Respaldo legado solo si el JSON viejo no define enteros
	if configured_substeps_per_tick <= 0 and configured_substep_hz <= 0:
		maximum_substep_seconds = maxf(float(coupled.get("maximum_substep_seconds", 0.002)), 0.0005)
		maximum_substep_seconds = maxf(
			float(coupled_suspension.get("maximum_substep_seconds", maximum_substep_seconds)),
			0.0005,
		)
	substep_orchestrator.configure(
		configured_substeps_per_tick,
		configured_substep_hz,
		configured_powertrain_hz,
		configured_tangential_tire_hz,
		maximum_substep_seconds,
		TIRE_THERMAL_PERIOD,
		ENGINE_THERMAL_PERIOD,
		FUEL_PERIOD,
	)
	var pivot_doc: Dictionary = asset_manifest.get("wheel_pivots", { })
	wheel_positions_local.clear()
	wheel_radii.clear()
	wheel_widths.clear()
	for key in WHEEL_KEYS:
		var wheel_doc: Dictionary = pivot_doc.get(key, { })
		wheel_positions_local.append(
			_vector_from_document(wheel_doc.get("center_metres", { }), Vector3.ZERO)
		)
		wheel_radii.append(float(wheel_doc.get("radius_metres", 0.28)))
		wheel_widths.append(float(wheel_doc.get("width_metres", 0.2)))
	if wheel_positions_local.size() != 4 or wheel_radii.size() != 4:
		return {
			"ok": false,
			"error": "Ford asset manifest must define four wheel pivots and radii.",
		}
	wheelbase_m = absf(wheel_positions_local[2].z - wheel_positions_local[0].z)
	var aids: Dictionary = domains.get("driving_assistance", { }).get("aids", { })
	assistance_available = {
		"traction_control": bool(aids.get("traction_control_available", false)),
		"stability": bool(aids.get("stability_available", false)),
		"anti_lock_brakes": bool(aids.get("abs_available", false)),
		"automatic_transmission": bool(powertrain_model.automatic_transmission),
	}
	active_profile_id = str(loaded.get("profile_id", ""))
	setup_design_suspension = domains.get("suspension", {}).get("suspension", {}).duplicate(true)
	setup_design_powertrain = domains.get("powertrain", {}).get("powertrain", {}).duplicate(true)
	for axle_index in 2:
		var axle := "front" if axle_index == 0 else "rear"
		setup_design_suspension[axle]["ride_frequency_hz"] = suspension_model.axle_parameters[axle_index * 2].ride_frequency_hz
	setup_design_values = RallySetupCatalog.defaults(domains)
	setup_design_values["powertrain.max_rpm"] = powertrain_model.maximum_rpm
	setup_design_values["garage.brake_force_step"] = 20.0
	setup_design_values["garage.brake_balance_position"] = float(brake_model.stock_balance_position)
	setup_design_values["fuel.initial_kg"] = mass_model.fuel_initial_kg
	setup_values = setup_design_values.duplicate()
	set_compound(active_compound_id)
	_apply_setup_pressures(setup_values)
	unsprung_rig.invalidate_radial_templates()
	_rebuild_carcass_windup_cache()
	return {
		"ok": true,
		"profile_id": str(loaded.get("profile_id", "")),
	}


func set_compound(compound_id: String, catalog: Dictionary = {}) -> bool:
	var cat: Dictionary = catalog if not catalog.is_empty() else compound_catalog
	if cat.is_empty():
		cat = RallyTireCompound.load_catalog()
	var definitions: Dictionary = cat.get("compounds", {})
	if not definitions.has(compound_id):
		push_warning("Unknown tire compound: " + compound_id)
		return false
	# Both physics models receive exactly the same resolved catalog.
	if not thermal_model.set_compound(compound_id, cat):
		return false
	if not tire_model.set_compound(compound_id, cat):
		return false
	compound_catalog = cat
	active_compound_id = compound_id
	unsprung_rig.invalidate_radial_templates()
	_invalidate_substep_caches_on_reconfigure()
	return true


func get_compound_catalog() -> Dictionary:
	return RallyTireCompound.load_catalog()


## Reloads tire catalog values (default_tire_profile + compounds) from disk in real time
## while keeping vehicle geometry, session cold pressures, wheel compounds and thermal/wear state intact.
func reload_tire_catalog_runtime() -> bool:
	RallyTireCompound.invalidate_cache()
	var cat := RallyTireCompound.load_catalog()
	if not supports_tire_calibration_catalog(cat):
		return false
	var tire_domains := resolve_tire_calibration_domains(cat)
	domains["tires"] = tire_domains["tires"]
	domains["tire_filters"] = tire_domains["tire_filters"]
	TireRadialModel._model_cache.clear()
	var prev_states := tire_model.states.duplicate(true)
	_configure_tire_calibration_model(tire_model, tire_domains, cat)
	if prev_states.size() == tire_model.states.size():
		tire_model.states.assign(prev_states)
	thermal_model.reload_tire_metadata(domains, cat)
	unsprung_rig.invalidate_radial_templates()
	compound_catalog = cat
	_invalidate_substep_caches_on_reconfigure()
	return true


func resolve_tire_calibration_domains(catalog: Dictionary) -> Dictionary:
	var tires := RallyTireCompound.merged_tire_domain(tire_sources.get("tires", {}), catalog)
	var current_pressure: Dictionary = domains.get("tires", {}).get("tires", {}).get("pressure", {})
	if current_pressure.has("cold_kpa_gauge"):
		var pressure: Dictionary = tires["tires"].get("pressure", {})
		pressure["cold_kpa_gauge"] = current_pressure["cold_kpa_gauge"].duplicate(true)
		tires["tires"]["pressure"] = pressure
	return {
		"tires": tires,
		"tire_filters": RallyTireCompound.merged_tire_filter_domain(tire_sources.get("tire_filters", {}), catalog),
	}


func make_tire_calibration_model(catalog: Dictionary) -> TireModel:
	var model := TireModel.new()
	_configure_tire_calibration_model(model, resolve_tire_calibration_domains(catalog), catalog)
	return model


func supports_tire_calibration_catalog(catalog: Dictionary) -> bool:
	var definitions: Variant = catalog.get("compounds", {})
	if not definitions is Dictionary or not definitions.get(active_compound_id) is Dictionary:
		return false
	for wheel in tire_model.wheel_compounds:
		if not definitions.get(wheel.get("id", active_compound_id)) is Dictionary:
			return false
	return true


func _configure_tire_calibration_model(model: TireModel, tire_domains: Dictionary, catalog: Dictionary) -> void:
	var wheel_ids: Array[String] = []
	for wheel in tire_model.wheel_compounds:
		wheel_ids.append(str(wheel.get("id", active_compound_id)))
	var filters := VehicleProfileLoader.resolve_tire_filters(tire_domains["tires"], tire_domains["tire_filters"], catalog)
	model.configure(tire_domains, filters, suspension_model.static_corner_loads_n, catalog)
	var definitions: Dictionary = catalog.get("compounds", {})
	if not definitions.has(active_compound_id):
		return
	model.set_compound(active_compound_id, catalog)
	for i in wheel_ids.size():
		if wheel_ids[i] != active_compound_id and definitions.has(wheel_ids[i]):
			model.set_wheel_compound(i, wheel_ids[i])


func set_weather_controller(controller) -> void:
	weather_controller = controller


# Entorno térmico de Single Stage/práctica: sin calendario no hay proveedor
# climático, así que la sesión fija aire/suelo/irradiancia/agua/nieve desde
# el perfil regional (misma fuente que el scheduler de eventos).
var practice_thermal_override := false
var practice_air_c := 25.0
var practice_ground_c := 30.0
var practice_water_mm := 0.0
var practice_snow_mm := 0.0
var practice_irradiance_w_m2 := 0.0


func set_practice_thermal_environment(thermal: Dictionary) -> void:
	if thermal.is_empty():
		practice_thermal_override = false
		return
	practice_air_c = float(thermal.get("air_c", 25.0))
	practice_ground_c = float(thermal.get("ground_c", 30.0))
	practice_water_mm = maxf(float(thermal.get("water_mm", 0.0)), 0.0)
	practice_snow_mm = maxf(float(thermal.get("snow_mm", 0.0)), 0.0)
	practice_irradiance_w_m2 = maxf(float(thermal.get("irradiance_w_m2", 0.0)), 0.0)
	practice_thermal_override = true


func sync_ambient_conditions() -> void:
	# Sincroniza aire/irradiancia del clima sin esperar al primer paso de
	# física (necesario antes de precalentar neumáticos al salir a tramo).
	_sync_ambient_air_temperature()


func _sync_ambient_air_temperature() -> void:
	# El reloj climático publica el aire físico en current_blend; el visual es independiente.
	var fallback := float(thermal_model.tire_config.get("ambient_fallback_c", 25.0))
	var air_c := fallback
	var irradiance := 0.0
	if weather_controller != null and bool(weather_controller.get("calendar_active")):
		var weather: Dictionary = weather_controller.current_blend
		var candidate: Variant = weather.get("air_c", null)
		if (candidate is float or candidate is int) and is_finite(float(candidate)):
			air_c = clampf(float(candidate), -40.0, 60.0)
		irradiance = maxf(float((weather.get("climate", {}) as Dictionary).get("irradiance_w_m2", 0.0)), 0.0)
	elif practice_thermal_override:
		air_c = clampf(practice_air_c, -40.0, 60.0)
		irradiance = practice_irradiance_w_m2
	thermal_model.ambient_temperature_c = air_c
	_ambient_irradiance_w_m2 = irradiance


func local_conditions_for_wheel(index: int, surface_name: String) -> Dictionary:
	if index < 0 or index >= wheel_contact_points.size():
		return {}
	# Read-only query: step() owns the last completed wheel publication.
	return _local_conditions_at_contact(surface_name, wheel_contact_points[index], wheel_loads[index] > 0.0)


func _local_conditions_base(surface_name: String, position: Vector3, loaded: bool) -> Dictionary:
	var local := {"air_c": thermal_model.ambient_temperature_c, "ground_c": 30.0,
		"water_mm": 0.0, "background_water_mm": 0.0, "snow_mm": 0.0, "ice_mm": 0.0, "snow_coverage": -1.0, "ice_coverage": -1.0,
		"loose_gravel_coverage": 0.0,
		"surface_name": surface_name, "puddle_depth_mm": 0.0, "puddle_drag": 0.0, "irradiance_w_m2": 0.0}
	if weather_controller != null and weather_controller.get("calendar_active"):
		var weather: Dictionary = weather_controller.call("local_conditions_for_contact", surface_name, position) if loaded else weather_controller.current_blend
		local.merge(weather, true)
		local["irradiance_w_m2"] = maxf(float((local.get("climate", {}) as Dictionary).get("irradiance_w_m2", 0.0)), 0.0)
	elif practice_thermal_override:
		local["air_c"] = practice_air_c
		local["ground_c"] = practice_ground_c
		local["water_mm"] = practice_water_mm
		local["snow_mm"] = practice_snow_mm
		local["irradiance_w_m2"] = practice_irradiance_w_m2
	local["background_water_mm"] = maxf(float(local.get("water_mm", 0.0)), 0.0)
	return local


func _apply_water_overlays_to_local(
	local: Dictionary,
	surface_name: String,
	has_puddle: bool,
	puddle_depth: float,
	puddle_drag: float,
	has_river: bool,
	river_depth: float,
	river_drag: float,
	river_channel_id: String,
) -> Dictionary:
	if not local.has("background_water_mm"):
		local["background_water_mm"] = maxf(float(local.get("water_mm", 0.0)), 0.0)
	if has_puddle:
		local["puddle_depth_mm"] = puddle_depth
		local["puddle_drag"] = puddle_drag
		local["water_mm"] = maxf(float(local.get("water_mm", 0.0)), puddle_depth)
	if has_river:
		if river_depth > float(local.get("puddle_depth_mm", 0.0)):
			local["puddle_depth_mm"] = river_depth
			local["puddle_drag"] = river_drag
		local["water_mm"] = maxf(float(local.get("water_mm", 0.0)), river_depth)
		local["river_depth_mm"] = river_depth
		local["river_channel_id"] = river_channel_id
	local["surface_name"] = surface_name
	return local


func _local_conditions_at_contact(surface_name: String, position: Vector3, loaded: bool) -> Dictionary:
	var local := _local_conditions_base(surface_name, position, loaded)
	var has_puddle := false
	var p_depth := 0.0
	var p_drag := 0.0
	if loaded and is_instance_valid(puddle_system):
		var puddle: Dictionary = puddle_system.sample_contact(position)
		has_puddle = true
		p_depth = float(puddle.depth_mm)
		p_drag = float(puddle.drag)
	var has_river := false
	var r_depth := 0.0
	var r_drag := 1.25
	var r_channel := ""
	if loaded and is_instance_valid(river_system):
		# Agua de cauce y parche se combinan tomando el máximo; se propagan
		# los parámetros del origen elegido. Se conserva el máximo con el
		# agua climática para los consumidores actuales (neumáticos,
		# telemetría, VFX leen puddle_depth_mm/puddle_drag).
		var river: Dictionary = river_system.sample_contact(position)
		has_river = true
		r_depth = float(river.get("depth_mm", 0.0))
		r_drag = float(river.get("drag_scale", 1.25))
		r_channel = str(river.get("channel_id", ""))
	return _apply_water_overlays_to_local(local, surface_name, has_puddle, p_depth, p_drag, has_river, r_depth, r_drag, r_channel)


func surface_temperature_for_hud() -> Dictionary:
	if weather_controller != null and weather_controller.has_method("surface_temperature_at_vehicle"):
		return weather_controller.call("surface_temperature_at_vehicle")
	return {"ok": false, "text": "—"}


func adjust_live_tire_pressure(delta_kpa: float) -> void:
	var pressure: Dictionary = domains.get("tires", { }).get("tires", { }).get("pressure", { })
	var cold: Dictionary = pressure.get("cold_kpa_gauge", { })
	var reference_temp := float(pressure.get("reference_temperature_c", 25.0))
	for i in 4:
		var key: String = ["FL", "FR", "RL", "RR"][i]
		var next_kpa := clampf(
			float(cold.get(key, 180.0)) + delta_kpa,
			RallySetupCatalog.PRESSURE_MIN,
			RallySetupCatalog.PRESSURE_MAX,
		)
		cold[key] = next_kpa
		# Función común §1: conserva gas, pérdida y fuga; solo cambia la
		# referencia en frío.
		thermal_model.set_pressure_reference(i, next_kpa / 100.0, reference_temp)
	pressure["cold_kpa_gauge"] = cold


func set_axle_tire_pressure(is_front: bool, target_kpa: float) -> float:
	var tires_root: Dictionary = domains.get("tires", {}).get("tires", {})
	var pressure: Dictionary = tires_root.get("pressure", {})
	var cold: Dictionary = pressure.get("cold_kpa_gauge", {})
	var reference_temp := float(pressure.get("reference_temperature_c", 25.0))
	var clamped_kpa := clampf(roundf(target_kpa), RallySetupCatalog.PRESSURE_MIN, RallySetupCatalog.PRESSURE_MAX)
	var indices: Array = [0, 1] if is_front else [2, 3]
	var keys := ["FL", "FR", "RL", "RR"]
	for idx in indices:
		var i := int(idx)
		cold[keys[i]] = clamped_kpa
		thermal_model.set_pressure_reference(i, clamped_kpa / 100.0, reference_temp)
	pressure["cold_kpa_gauge"] = cold
	tires_root["pressure"] = pressure
	setup_values["garage.front_pressure" if is_front else "garage.rear_pressure"] = clamped_kpa
	return clamped_kpa


func active_differential_profile() -> String:
	if not active_profile_id.is_empty():
		return active_profile_id
	return str(profile.get("vehicle_identifier", ""))


func current_setup_values() -> Dictionary:
	var values := setup_values.duplicate()
	var cold: Dictionary = domains.get("tires", {}).get("tires", {}).get("pressure", {}).get("cold_kpa_gauge", {})
	values["garage.front_pressure"] = RallySetupCatalog.axle_pressure(cold, "F")
	values["garage.rear_pressure"] = RallySetupCatalog.axle_pressure(cold, "R")
	return values


func _ride_setting(values: Dictionary, axle: String, part: String, field: String) -> float:
	var level := int(RallySetupCatalog.suspension_level(values, "garage." + axle + "_" + part)) - 1
	var presets: Dictionary = setup_design_suspension.get("ride_presets", {})
	var preset: Dictionary = presets.get(VehicleSuspensionModel.RIDE_PRESETS[level], {})
	var overrides: Dictionary = preset.get(axle, {})
	if overrides.has(field) or preset.has(field):
		return float(overrides.get(field, preset.get(field)))
	# Legacy profiles without authored presets.
	var spring := float(RallySetupCatalog.SPRING_FACTORS[level])
	match field:
		"spring_factor": return spring
		"height_delta_mm": return (level - 2) * 6.0
		"bump_damping_factor": return sqrt(spring) * lerpf(1.05, 0.95, level / 4.0)
		"rebound_damping_factor": return sqrt(spring)
	return 1.0


func apply_setup_values(values: Dictionary) -> Dictionary:
	var validation := RallySetupCatalog.validate(values, setup_design_values, setup_design_suspension, brake_model)
	if not bool(validation.get("ok", false)):
		return validation
	var effective_values: Dictionary = validation.values
	effective_values["fuel.initial_kg"] = clampf(
		float(effective_values["fuel.initial_kg"]), 0.0, mass_model.fuel_capacity_kg
	)
	RallySetupCatalog.apply(domains, effective_values)
	setup_values = effective_values.duplicate()
	var fuel: Dictionary = domains.get("fuel", { }).get("fuel", { })
	var fuel_kg := clampf(
		float(fuel.get("initial_kg", mass_model.fuel_initial_kg)),
		0.0,
		mass_model.fuel_capacity_kg,
	)
	mass_model.fuel_initial_kg = fuel_kg
	mass_state = mass_model.resolve(fuel_kg)
	if mass_state.has("inertia_tensor") and mass_state["inertia_tensor"] is Basis:
		unsprung_rig.set_local_inertia_tensor(mass_state["inertia_tensor"])
	thermal_model.fuel_remaining_litres = fuel_kg / maxf(
		mass_model.fuel_density_kg_per_litre,
		0.000001,
	)
	var suspension: Dictionary = domains.get("suspension", { }).get("suspension", { })
	var stock_geometry: Dictionary = setup_design_suspension.get("geometry_physical", {})
	for axle_index in 2:
		var axle := "front" if axle_index == 0 else "rear"
		var spring_factor := _ride_setting(effective_values, axle, "spring", "spring_factor")
		var frequency_factor := sqrt(spring_factor)
		var bump_factor := _ride_setting(effective_values, axle, "bump", "bump_damping_factor")
		var rebound_factor := _ride_setting(effective_values, axle, "rebound", "rebound_damping_factor")
		var stop_factor := _ride_setting(effective_values, axle, "spring", "bump_stop_factor")
		var height_delta := _ride_setting(effective_values, axle, "height", "height_delta_mm") * 0.001
		var trim: Dictionary = suspension.get(axle, { })
		var stock: Dictionary = setup_design_suspension[axle]
		var stock_elements: Dictionary = stock_geometry.get(axle, {})
		var bump_stop_mult := float(stock_elements.get("bump_stop_mult", 1.0))
		var stock_wheel_rate := 0.0
		for wheel_index in ([0, 1] if axle_index == 0 else [2, 3]):
			var parameters: Dictionary = suspension_model.axle_parameters[wheel_index]
			parameters.camber = float(trim.get("camber", 0.0))
			parameters.toe = float(trim.get("toe", 0.0))
			# Positive travel compresses the spring and lowers the chassis.
			parameters.rest_compression_offset = clampf(
				-height_delta, -float(parameters.droop_m) * 0.25, float(parameters.bump_m) * 0.25
			)
			var reference_mass := float(parameters.frequency_reference_mass_kg)
			var frequency := float(stock.ride_frequency_hz)
			var rates := VehicleSuspensionModel.corner_rates(
				reference_mass,
				frequency,
				float(stock.get("damping_ratio", 0.65)),
				float(stock.get("bump_damp_multiplier", 1.0)),
				float(stock.get("rebound_damp_multiplier", 1.0)),
				bump_stop_mult
			)
			if wheel_index == axle_index * 2:
				stock_wheel_rate = float(rates["spring_rate"])
			parameters.ride_frequency_hz = frequency * frequency_factor
			parameters.spring_rate = float(rates["spring_rate"]) * spring_factor
			parameters.bump_damping = float(rates["bump_damping"]) * bump_factor
			parameters.rebound_damping = float(rates["rebound_damping"]) * rebound_factor
			parameters.bump_stop_stiffness = float(rates["bump_stop_stiffness"]) * stop_factor
			suspension_model.axle_parameters[wheel_index] = parameters
		var stock_bar: Dictionary = stock_geometry.get(axle + "_arb", {})
		var stock_ratio := float(stock_bar.get("ratio", 0.0))
		var arb_index := int(effective_values["garage." + axle + "_arb"]) - 1
		var target_ratio := stock_ratio * float(RallySetupCatalog.ARB_FACTORS[arb_index])
		if stock_ratio <= 0.0:
			target_ratio = maxf(2.0 - arb_index, 0.0) * 0.05
		var stiffness := VehicleSuspensionModel.arb_stiffness_n_per_m(stock_wheel_rate, target_ratio)
		if axle_index == 0:
			suspension_model.front_arb_stiffness_n_per_m = stiffness
		else:
			suspension_model.rear_arb_stiffness_n_per_m = stiffness
	suspension_model.sync_flat_parameters()
	var brakes: Dictionary = domains.get("brakes", { }).get("brakes", { })
	var thermal_brakes: Dictionary = brakes.get("thermal", {})
	for key in ["front_duct", "rear_duct"]:
		if thermal_brakes.has(key):
			var bduct: Dictionary = (thermal_brakes[key] as Dictionary).duplicate()
			var duct_path := "garage.front_brake_duct" if key == "front_duct" else "garage.rear_brake_duct"
			if effective_values.has(duct_path):
				var duct_mode := int(round(float(effective_values[duct_path])))
				var stock_open := float(bduct.get("opening", 0.20))
				bduct["opening"] = RallySetupCatalog.brake_duct_opening_for_mode(duct_mode, stock_open)
			thermal_model.brake_thermal_config[key] = bduct
	brake_model.force_scale = float(effective_values["garage.brake_force_step"]) * 0.05
	brake_model.balance_position = int(effective_values["garage.brake_balance_position"])
	var powertrain: Dictionary = domains.get("powertrain", { }).get("powertrain", { })
	powertrain_model.maximum_rpm = float(effective_values["powertrain.max_rpm"])
	thermal_model.set_radiator_mode(int(effective_values["garage.cooling"]))
	powertrain_model.final_drive_gravel = float(powertrain.get("final_drive_gravel", powertrain_model.final_drive_gravel))
	powertrain_model.final_drive_tarmac = float(powertrain.get("final_drive_tarmac", powertrain_model.final_drive_tarmac))
	var _preset := str(setup_design_powertrain.get("final_drive_preset", ""))
	if not is_equal_approx(float(effective_values["powertrain.final_drive"]), float(setup_design_values["powertrain.final_drive"])):
		_preset = ""
	powertrain_model.final_drive_preset = _preset
	if _preset == "gravel" and powertrain_model.final_drive_gravel > 0.0:
		powertrain_model.final_drive_ratio = powertrain_model.final_drive_gravel
	elif _preset == "tarmac" and powertrain_model.final_drive_tarmac > 0.0:
		powertrain_model.final_drive_ratio = powertrain_model.final_drive_tarmac
	else:
		powertrain_model.final_drive_ratio = float(
			powertrain.get("final_drive", powertrain_model.final_drive_ratio)
		)
	var _fw: Dictionary = powertrain.get("freewheel", {})
	if not _fw.is_empty():
		powertrain_model.freewheel_enabled = bool(_fw.get("enabled", powertrain_model.freewheel_enabled))
		powertrain_model.freewheel_idle_rpm = maxf(float(_fw.get("idle_rpm", powertrain_model.freewheel_idle_rpm)), 400.0)
	if powertrain.has("gear_ratios") and powertrain["gear_ratios"] is Array:
		var gr: Array = powertrain["gear_ratios"]
		powertrain_model.gear_ratios.clear()
		for r in gr:
			powertrain_model.gear_ratios.append(float(r))
		powertrain_model.maximum_forward_gear = powertrain_model.gear_ratios.size()
	if powertrain.has("reverse_ratio"):
		powertrain_model.reverse_ratio = -absf(float(powertrain.get("reverse_ratio", powertrain_model.reverse_ratio)))
	_sync_setup_differentials(effective_values)
	powertrain_model.invalidate_rust_config()
	powertrain_model.engine_rpm = minf(
		powertrain_model.engine_rpm,
		powertrain_model.maximum_rpm + 200.0,
	)
	var steering: Dictionary = domains.get("steering", { }).get("steering", { })
	maximum_steering_angle_rad = float(
		steering.get("max_steering_angle", maximum_steering_angle_rad)
	)
	var aero: Dictionary = domains.get("aerodynamics", { }).get("aero", { })
	aero_model.aero_model = aero.get("model", { }).duplicate(true)
	_apply_setup_pressures(effective_values)
	_invalidate_substep_caches_on_reconfigure()
	return {"ok": true, "values": effective_values}


func _invalidate_substep_caches_on_reconfigure() -> void:
	_substep_cached_valid.fill(false)
	substep_orchestrator.on_reconfigure()


func _apply_setup_pressures(values: Dictionary) -> void:
	RallySetupCatalog.apply_pressures(domains, values)
	var pressure: Dictionary = domains.get("tires", { }).get("tires", { }).get("pressure", { })
	var cold_pressures: Dictionary = pressure.get("cold_kpa_gauge", { })
	var temperature_reference := float(pressure.get("reference_temperature_c", 25.0))
	for wheel_index in 4:
		var wheel_key: String = ["FL", "FR", "RL", "RR"][wheel_index]
		var cold_bar := float(cold_pressures.get(wheel_key, 180.0)) / 100.0
		# Función común §1: actualiza la referencia en frío y refleja la
		# pérdida existente en la misma llamada; conserva gas y fuga.
		thermal_model.set_pressure_reference(wheel_index, cold_bar, temperature_reference)


func use_open_differential_default() -> void:
	if setup_design_values.is_empty():
		return
	setup_design_values["garage.lsd"] = 0.0
	RallySetupCatalog.select_lsd_preset(setup_design_values, 1)
	setup_values["garage.lsd"] = 0.0
	RallySetupCatalog.select_lsd_preset(setup_values, 1)
	_sync_setup_differentials(setup_values)
	powertrain_model.invalidate_rust_config()


func _sync_setup_differentials(values: Dictionary) -> void:
	powertrain_model.sync_setup_differentials(
		_setup_differential("differential", values),
		_setup_differential("differential_front", values),
		_setup_differential("differential_rear", values)
	)


func _setup_differential(block: String, values: Dictionary) -> Variant:
	if block != "differential" and not setup_design_powertrain.has(block):
		return null
	var stock: Dictionary = setup_design_powertrain.get(block, {})
	var differential := stock.duplicate()
	var prefix := RallySetupCatalog.DIFFERENTIAL_PREFIX
	var adjustable := bool(values["garage.lsd"])
	var stock_type := str(stock.get("type", "clutch_lsd"))
	var stock_open := stock_type == "open"
	differential["type"] = stock_type
	if not adjustable:
		differential["type"] = "open"
		if not stock_open:
			differential["preset_id"] = ""
		return differential
	if stock_open:
		differential["type"] = "clutch_lsd"
		differential["clutch_friction_coefficient"] = 0.10
		differential["coast_friction_coefficient"] = 0.10
		differential["ramp_gain"] = 0.36
		if not differential.has("lock_stiffness_nm_per_rad"):
			differential["lock_stiffness_nm_per_rad"] = 2600.0
		if not differential.has("lock_damping_ratio"):
			differential["lock_damping_ratio"] = 0.80
	for key in ["preload_nm", "clutches", "power_ramp_angle_deg", "coast_ramp_angle_deg"]:
		var path: String = prefix + key
		if stock_open or not bool(setup_design_values["garage.lsd"]) or not is_equal_approx(float(values[path]), float(setup_design_values[path])):
			differential[key] = values[path]
			differential["preset_id"] = ""
	return differential


func bind_wheel_visuals(pivots: Array[Node3D], visuals: Array[Node3D]) -> void:
	wheel_visual_pivots = pivots
	wheel_visuals = visuals


func configure_wheel_results(mode: String) -> void:
	wheel_result_retry = mode == "8-safe"
	wheel_result_limit = 8 if wheel_result_retry or mode == "8" else 16
	for cast in wheel_contact_casts:
		cast.max_results = wheel_result_limit


func configure_contact_schedule(map_id: String, mode: String) -> bool:
	contact_scheduler = null
	invalidate_contact_schedule()
	fixed_60_contacts = mode == "fixed60"
	if fixed_60_contacts:
		return true
	if mode == "original":
		return true
	if mode not in ["shadow", "adaptive"] or map_id not in ["cdi_stage1", "cdi_stage2", "cdi_stage3", "cdi_stage4"]:
		return false
	var scheduler := preload("res://scripts/physics/adaptive_wheel_contacts.gd").new()
	if not scheduler.grid.load_stage(int(map_id.right(1))):
		return false
	scheduler.shadow = mode == "shadow"
	contact_scheduler = scheduler
	return true

func invalidate_contact_schedule() -> void:
	held_wheels = 0
	_landing_full_ticks = 0
	_last_contact_frame = -1
	predicted_wheels = 0
	if substep_orchestrator != null:
		substep_orchestrator.invalidate_contact_schedule()
	if contact_scheduler != null:
		contact_scheduler.reset()


func create_wheel_contact_casts(body: RigidBody3D) -> void:
	invalidate_contact_schedule()
	if contact_audit != null:
		contact_audit.invalidate()
	unsprung_rig.create(body, wheel_positions_local, mass_model.unsprung_mass_kg, suspension_model, wheel_radii)
	for old_cast in wheel_contact_casts:
		old_cast.queue_free()
	wheel_contact_casts.clear()
	for i in 4:
		var cast := ShapeCast3D.new()
		cast.name = "WheelContact_" + WHEEL_KEYS[i]
		var cylinder := CylinderShape3D.new()
		cylinder.radius = wheel_radii[i]
		cylinder.height = wheel_widths[i]
		cylinder.margin = SHAPECAST_CYLINDER_MARGIN
		cast.shape = cylinder
		cast.enabled = false
		cast.margin = SHAPECAST_MARGIN
		cast.max_results = wheel_result_limit
		cast.collide_with_areas = false
		cast.collide_with_bodies = true
		body.add_child(cast)
		cast.add_exception_rid(body.get_rid())
		wheel_contact_casts.append(cast)
	_overlap_query.collide_with_areas = false
	_overlap_query.collide_with_bodies = true
	_wheel_permanent_rids = [body.get_rid()]
	_collider_surface_cache.clear()
	# Paso 0.1/0.2 Jolt fix: diagnóstico rápido en consola. Firma de
	# solapamiento (qué devuelven cast_motion/intersect/get_rest_info con la
	# rueda enterrada 0.05 m) + chequeo ω*dt y c*dt/m_eff por esquina a
	# dt = 1/120 s. Si cualquiera supera 2.0 el integrador explícito diverge.
	_print_stability_diagnostic(body)
	# Paso 0.1: arma la firma de solapamiento; se ejecuta en el primer tick,
	# cuando ya existe un PhysicsDirectSpaceState3D (no disponible en setup).
	debug_overlap_signature_requested = true


## Paso 0.2: imprime ω*dt y c*dt/m_eff por esquina a dt=1/120.
## Si cualquiera supera 2.0, el integrador explícito explota por sí solo.
func _print_stability_diagnostic(body: RigidBody3D) -> void:
	var dt := 1.0 / float(maxi(configured_substep_hz, Engine.physics_ticks_per_second))
	var hub_masses: Array = mass_model.unsprung_mass_kg
	var total_sprung := maxf(float(mass_state.get("mass_kg", 1000.0)), 1.0)
	var corner_m := maxf(total_sprung * 0.25, 1.0)
	for i in 4:
		if i >= suspension_model.axle_parameters.size():
			continue
		var p: Dictionary = suspension_model.axle_parameters[i]
		var hm := float(hub_masses[i]) if i < hub_masses.size() else 15.0
		var m := VehicleSuspensionModel.stability_metrics(p, hm, corner_m, dt)
		print("RALLY_STABILITY_DIAG ", JSON.stringify({"wheel": i, "omega_dt": float(m["omega_dt"]), "c_dt_over_m": float(m["damper_dt_over_m"]), "m_eff_kg": float(m["m_eff_kg"]), "stable": bool(m["stable"]), "dt": dt}))


## Paso 2.2 Jolt fix: comprueba solapamiento inicial en el origen con
## intersect_shape. Si hay solapamiento, recupera punto y normal limpios con
## get_rest_info (normal del triángulo, sin fracción global contaminada).
## Devuelve {overlap, rest_position, rest_normal, rest_rid}.
static func check_initial_overlap(
	space_state: PhysicsDirectSpaceState3D,
	shape: Shape3D,
	origin: Transform3D,
	collision_margin: float,
	collision_mask: int,
	exclude: Array[RID],
) -> Dictionary:
	var qp := PhysicsShapeQueryParameters3D.new()
	qp.shape = shape
	qp.transform = origin
	qp.margin = collision_margin
	qp.collision_mask = collision_mask
	qp.exclude = exclude
	qp.collide_with_areas = false
	qp.collide_with_bodies = true
	var hits := space_state.intersect_shape(qp, 1)
	if hits.is_empty():
		return {"overlap": false}
	var rest := space_state.get_rest_info(qp)
	if rest.is_empty():
		return {"overlap": true}
	return {
		"overlap": true,
		"rest_position": rest.get("point", Vector3.ZERO),
		"rest_normal": (rest.get("normal", Vector3.UP) as Vector3).normalized(),
		"rest_rid": rest.get("rid", RID()),
		"rest_collider_id": rest.get("collider_id", 0),
	}


## Comprobación rápida de solapamiento inicial sin get_rest_info() ni alocaciones.
func _has_initial_overlap_fast(
	space_state: PhysicsDirectSpaceState3D,
	shape: Shape3D,
	origin: Transform3D,
	collision_margin: float,
	collision_mask: int,
	exclude: Array[RID],
) -> bool:
	_overlap_query.shape = shape
	_overlap_query.transform = origin
	_overlap_query.margin = collision_margin
	_overlap_query.collision_mask = collision_mask
	_overlap_query.exclude = exclude
	contact_overlap_query_count += 1
	return not space_state.intersect_shape(_overlap_query, 1).is_empty()


## Paso 3.1 Jolt fix: discriminación Flanco vs Banda con el eje de giro.
## axial = |n · spin_axis|. sidewall (axial>0.70) = golpe de flanco → daño,
## NO genera Fz. tread (axial<0.45 y n·up>0.25) = suelo válido para Fz.
## No subir el umbral global a 0.55: mataría el apoyo en peraltes/cunetas.
static func classify_tire_contact(contact_normal: Vector3, wheel_spin_axis: Vector3, chassis_up: Vector3) -> Dictionary:
	var n := (contact_normal as Vector3).normalized()
	var s := (wheel_spin_axis as Vector3).normalized()
	var u := (chassis_up as Vector3).normalized()
	var axial := absf(n.dot(s))
	var is_sidewall := axial > SIDEWALL_AXIAL_MIN
	var is_tread := (
		axial < TREAD_AXIAL_MAX
		and n.dot(u) > TREAD_UP_MIN
		and n.dot(Vector3.UP) > SUPPORT_WORLD_UP_MIN
	)
	return {"axial": axial, "is_sidewall": is_sidewall, "is_tread": is_tread}


## Paso 3.3 Jolt fix: la ley de sensibilidad de carga (mu_eff = mu0 *
## (max(fz,1)/fz_nominal)^(-k_load)) tiene una única implementación en
## TireModel.load_adjusted_mu(), usada por el modelo de neumático. El tope
## duro 2.4× queda restringido a recuperación de baja confianza (ver step()).


## Paso 0.1 Jolt fix: firma de solapamiento en Jolt. Con la rueda enterrada
## 0.05 m, imprime qué devuelven space.cast_motion(q), space.intersect_shape(q)
## y space.get_rest_info(q). Si cast_motion reporta [0,0] o [1,1] naciendo
## solapado y get_rest_info entrega la normal limpia del triángulo, el
## diagnóstico confirma el solapamiento inicial antes de aplicar fuerzas.
static func debug_overlap_signature(
	space_state: PhysicsDirectSpaceState3D,
	shape: Shape3D,
	origin: Transform3D,
	target: Vector3,
	collision_margin: float,
	collision_mask: int,
	exclude: Array[RID],
) -> Dictionary:
	var qmotion := PhysicsShapeQueryParameters3D.new()
	qmotion.shape = shape
	qmotion.transform = origin
	qmotion.margin = collision_margin
	qmotion.collision_mask = collision_mask
	qmotion.exclude = exclude
	qmotion.collide_with_areas = false
	qmotion.collide_with_bodies = true
	qmotion.motion = target
	var cast_res := space_state.cast_motion(qmotion)
	var qshape := PhysicsShapeQueryParameters3D.new()
	qshape.shape = shape
	qshape.transform = origin
	qshape.margin = collision_margin
	qshape.collision_mask = collision_mask
	qshape.exclude = exclude
	qshape.collide_with_areas = false
	qshape.collide_with_bodies = true
	var hits := space_state.intersect_shape(qshape, 4)
	var rest := space_state.get_rest_info(qshape)
	var sig := {"cast_motion": cast_res, "intersect_count": hits.size(), "rest": rest}
	print("RALLY_OVERLAP_SIGNATURE ", JSON.stringify({"cast_motion": cast_res, "hits": hits.size(), "has_rest": not rest.is_empty(), "rest_normal": [float((rest.get("normal", Vector3.UP) as Vector3).x), float((rest.get("normal", Vector3.UP) as Vector3).y), float((rest.get("normal", Vector3.UP) as Vector3).z)] if not rest.is_empty() else []}))
	return sig


## Paso 0.1 Jolt fix: pide la firma de solapamiento en el próximo tick.
## Se arma automáticamente al crear los casts (primer tick) y está disponible
## para repetirla en cualquier momento desde consola/telemetría.
func request_overlap_signature_diagnostic() -> void:
	debug_overlap_signature_requested = true


## Paso 0.1 Jolt fix: ejecuta la consulta con la rueda 0 hundida 0.05 m.
## Usa el cilindro real, su margen y su máscara, y excluye chasis y bujes.
## Se llama desde step() porque necesita el space state del tick.
func _run_overlap_signature_diagnostic(
	body: RigidBody3D,
	state: PhysicsDirectBodyState3D,
	chassis_up: Vector3,
) -> void:
	var cast := wheel_contact_casts[0]
	var orientation := Basis(Vector3.UP, 0.0) * Basis(
		Vector3.BACK,
		suspension_model.dynamic_wheel_camber(0),
	) * Basis(Vector3.BACK, PI * 0.5)
	var buried_origin := state.transform * Transform3D(
		orientation,
		wheel_positions_local[0] - chassis_up * OVERLAP_DIAGNOSTIC_BURY_M,
	)
	var excluded: Array[RID] = [body.get_rid()]
	last_overlap_signature = debug_overlap_signature(
		state.get_space_state(),
		cast.shape,
		buried_origin,
		chassis_up * OVERLAP_DIAGNOSTIC_BURY_M,
		SHAPECAST_CYLINDER_MARGIN,
		body.collision_mask & ~UNDERBODY_LAYER,
		excluded,
	)


## Selección del apoyo ShapeCast (§3): el apoyo con máxima alineación con +Y
## por encima de 0.25. Devuelve punto, normal, collider, índice y alineación,
## SIN fracción segura: Godot 4.7.1 no expone fracción por colisión (solo
## `get_closest_collision_safe_fraction()` global), así que la distancia
## coherente se obtiene aislando este apoyo en una consulta adicional
## (`_query_shapecast_contact()`). En pendiente no se proyecta el punto como
## si viniera de un rayo: la altura sale del barrido del cilindro.
## Devuelve {} sin apoyo válido.
static func _is_road_sign(collider: Variant) -> bool:
	if not (collider is CollisionObject3D):
		return false
	var role: Variant = (collider as CollisionObject3D).get_meta("collision_role", "")
	return role == "road_sign" or role == "fallen_sign"


static func select_shapecast_support(cast: ShapeCast3D, chassis_up: Vector3) -> Dictionary:
	var best := {}
	var best_alignment := 0.25
	for collision_index in cast.get_collision_count():
		if _is_road_sign(cast.get_collider(collision_index)):
			continue
		var normal := (cast.get_collision_normal(collision_index) as Vector3).normalized()
		if normal.dot(Vector3.UP) <= SUPPORT_WORLD_UP_MIN:
			continue
		var alignment := normal.dot(chassis_up)
		if alignment > best_alignment:
			best_alignment = alignment
			best = {
				"position": cast.get_collision_point(collision_index),
				"normal": normal,
				"collider": cast.get_collider(collision_index),
				"collision_index": collision_index,
				"alignment": alignment,
				"collision_count": cast.get_collision_count(),
			}
	return best


static func _restore_shapecast_exceptions(cast: ShapeCast3D, permanent_exceptions: Array[RID]) -> void:
	cast.clear_exceptions()
	for prid in permanent_exceptions:
		cast.add_exception_rid(prid)


## Calcula la fracción segura proyectada geométricamente sobre el plano `(point, normal)`
## para el apoyo seleccionado. Evita heredar a ciegas `get_closest_collision_safe_fraction()`
## cuando un mismo `StaticBody3D` agrupa varias formas (p. ej. calzada + bordillo/talud)
## y `exclude` por RID no puede separarlas.
static func _shapecast_projected_safe_fraction(
	cast: ShapeCast3D,
	point: Vector3,
	normal: Vector3,
	travel_m: float,
) -> Dictionary:
	if travel_m <= 1.0e-6 or cast.target_position.length_squared() <= 1.0e-12:
		return {"ok": false}
	if not (cast.shape is CylinderShape3D):
		return {"ok": false}
	var origin := cast.global_transform.origin
	var sweep_dir := (cast.global_transform.basis * cast.target_position).normalized()
	var up_dir := -sweep_dir
	var unit_normal := normal.normalized()
	var denom := unit_normal.dot(up_dir)
	if denom <= 0.25:
		return {"ok": false}
	var cyl := cast.shape as CylinderShape3D
	var axis := cast.global_transform.basis.y.normalized()
	var n_dot_a := clampf(absf(unit_normal.dot(axis)), 0.0, 1.0)
	var n_perp := sqrt(maxf(1.0 - n_dot_a * n_dot_a, 0.0))
	var support := cyl.height * 0.5 * n_dot_a + cyl.radius * n_perp
	var sweep_m := ((origin - point).dot(unit_normal) - support) / denom
	return {
		"ok": true,
		"sweep_m": sweep_m,
		"safe_fraction": sweep_m / travel_m,
	}


static func _resolved_safe_for_same_rid(
	cast: ShapeCast3D,
	point: Vector3,
	normal: Vector3,
	global_safe: float,
	travel_m: float,
) -> Dictionary:
	var proj := _shapecast_projected_safe_fraction(cast, point, normal, travel_m)
	if not bool(proj.get("ok", false)):
		return {
			"safe": global_safe,
			"coherent": true,
			"same_rid_projected": false,
			"proj_safe": global_safe,
		}
	var proj_sweep_m := float(proj["sweep_m"])
	var proj_safe := float(proj["safe_fraction"])
	if absf(proj_sweep_m - global_safe * travel_m) > 0.015:
		var in_range := proj_safe >= -0.05 and proj_safe <= 1.05
		return {
			"safe": proj_safe if in_range else global_safe,
			"coherent": in_range,
			"same_rid_projected": in_range,
			"proj_safe": proj_safe,
		}
	return {
		"safe": global_safe,
		"coherent": true,
		"same_rid_projected": false,
		"proj_safe": proj_safe,
	}


## Repeat before selecting support or changing exceptions. Restoring max_results
## leaves the expanded collision list readable by the impact consumer.
static func update_wheel_cast(cast: ShapeCast3D, retry_full: bool, stats: Array[int]) -> int:
	var started := Time.get_ticks_usec() if not stats.is_empty() else 0
	cast.force_shapecast_update()
	if started:
		stats[mini(16, cast.get_collision_count())] += 1
	var retry := retry_full and cast.max_results == 8 and cast.get_collision_count() >= 8
	if retry:
		cast.max_results = 16
		cast.force_shapecast_update()
		cast.max_results = 8
		if started:
			stats[17] += 1
			stats[mini(16, cast.get_collision_count())] += 1
	if started:
		stats[18] += Time.get_ticks_usec() - started
	return 2 if retry else 1


## Barrido cilíndrico coherente (H2), núcleo estático: punto, normal, collider
## y distancia del MISMO apoyo. Tras seleccionar por alineación, si hay más
## de una colisión se aísla el apoyo seleccionado excluyendo los demás
## colliders y se repite el barrido; cuando todas las colisiones pertenecen al
## mismo `StaticBody3D` (`exclude_rids` vacío), valida o proyecta la distancia
## usando el punto y normal del apoyo elegido para evitar contaminar con otros
## sub-shapes. Si el barrido queda detenido únicamente contra un muro/barrera
## vertical (`alignment <= 0.25`), excluye temporalmente esos cuerpos una vez
## para alcanzar el suelo debajo. `permanent_exceptions` se restauran siempre.
static func shapecast_coherent_result(
	cast: ShapeCast3D,
	chassis_up: Vector3,
	wheel_radius_m: float,
	travel_m: float,
	bump_m: float,
	permanent_exceptions: Array[RID],
	retry_full := false,
	stats: Array[int] = [],
) -> Dictionary:
	var sweeps := update_wheel_cast(cast, retry_full, stats)
	var exceptions_dirty := false
	var first_count := cast.get_collision_count()
	if first_count == 0:
		return {"sweeps": sweeps}
	var global_safe := cast.get_closest_collision_safe_fraction()
	var selected := select_shapecast_support(cast, chassis_up)
	if selected.is_empty():
		# Paso 2.3 Jolt fix: conservar los impactos de barrera para daño.
		# Se guardan en un array local de este paso (position/normal/collider
		# del MISMO candidato) en vez de releer el ShapeCast ya modificado.
		var barrier_hits: Array = []
		var barrier_rids: Array[RID] = []
		for ci in first_count:
			var bcol: Variant = cast.get_collider(ci)
			barrier_hits.append({
				"position": cast.get_collision_point(ci),
				"normal": (cast.get_collision_normal(ci) as Vector3).normalized(),
				"collider": bcol,
			})
			if bcol is CollisionObject3D:
				var brid := (bcol as CollisionObject3D).get_rid()
				if not barrier_rids.has(brid):
					barrier_rids.append(brid)
		if barrier_rids.is_empty():
			return {"sweeps": sweeps}
		for brid in barrier_rids:
			cast.add_exception_rid(brid)
		exceptions_dirty = true
		sweeps += update_wheel_cast(cast, retry_full, stats)
		first_count = cast.get_collision_count()
		if first_count == 0:
			_restore_shapecast_exceptions(cast, permanent_exceptions)
			# Sin suelo debajo: devolver solo barreras para daño, sin apoyo.
			return {"sweeps": sweeps, "barrier_hits": barrier_hits}
		global_safe = cast.get_closest_collision_safe_fraction()
		selected = select_shapecast_support(cast, chassis_up)
		if selected.is_empty():
			_restore_shapecast_exceptions(cast, permanent_exceptions)
			return {"sweeps": sweeps, "barrier_hits": barrier_hits}
		# Suelo encontrado bajo la barrera: el apoyo es el suelo; las
		# barreras viajan aparte para daño (Paso 2.3).
		# Se adjunta abajo tras resolver el apoyo coherente.
		selected["__barrier_hits"] = barrier_hits
	if first_count == 1:
		if exceptions_dirty:
			_restore_shapecast_exceptions(cast, permanent_exceptions)
		var safe := global_safe
		return {
			"position": selected["position"],
			"normal": selected["normal"],
			"collider": selected["collider"],
			"distance": float(wheel_radius_m) + float(travel_m) * float(safe) - float(bump_m),
			"safe_fraction": float(safe),
			"global_safe_fraction": float(safe),
			"collision_index": int(selected["collision_index"]),
			"collision_count": first_count,
			"alignment": float(selected["alignment"]),
			"isolated": false,
			"coherent": true,
			"sweeps": sweeps,
			"barrier_hits": selected.get("__barrier_hits", []),
		}
	# Múltiples apoyos: aislar el seleccionado excluyendo los demás RIDs distintos.
	var selected_collider: Variant = selected.get("collider")
	var selected_rid := RID()
	if selected_collider is CollisionObject3D:
		selected_rid = (selected_collider as CollisionObject3D).get_rid()
	var exclude_rids: Array[RID] = []
	for ci in first_count:
		if ci == int(selected["collision_index"]):
			continue
		var other: Variant = cast.get_collider(ci)
		if other is CollisionObject3D:
			var orid := (other as CollisionObject3D).get_rid()
			if orid != selected_rid and not exclude_rids.has(orid):
				exclude_rids.append(orid)
	if exclude_rids.is_empty():
		if exceptions_dirty:
			_restore_shapecast_exceptions(cast, permanent_exceptions)
		var same_rid_res := _resolved_safe_for_same_rid(
			cast,
			selected["position"] as Vector3,
			selected["normal"] as Vector3,
			global_safe,
			travel_m,
		)
		var safe := float(same_rid_res["safe"])
		return {
			"position": selected["position"],
			"normal": selected["normal"],
			"collider": selected["collider"],
			"distance": float(wheel_radius_m) + float(travel_m) * float(safe) - float(bump_m),
			"safe_fraction": float(safe),
			"global_safe_fraction": float(global_safe),
			"collision_index": int(selected["collision_index"]),
			"collision_count": first_count,
			"alignment": float(selected["alignment"]),
			"isolated": false,
			"coherent": bool(same_rid_res["coherent"]),
			"sweeps": sweeps,
			"barrier_hits": selected.get("__barrier_hits", []),
			"verify": {
				"same_rid_multi_shape": true,
				"same_rid_projected": bool(same_rid_res["same_rid_projected"]),
				"proj_safe": float(same_rid_res["proj_safe"]),
			},
		}
	for rid in exclude_rids:
		cast.add_exception_rid(rid)
	sweeps += update_wheel_cast(cast, retry_full, stats)
	var isolated_safe := cast.get_closest_collision_safe_fraction()
	var isolated_count := cast.get_collision_count()
	var isolated_ok := isolated_count > 0
	var isolated_sel := select_shapecast_support(cast, chassis_up) if isolated_count > 1 else {}
	var isolated_idx := int(isolated_sel.get("collision_index", 0)) if not isolated_sel.is_empty() else 0
	var isolated_collider: Variant = cast.get_collider(isolated_idx) if isolated_ok else null
	var isolated_point: Vector3 = cast.get_collision_point(isolated_idx) if isolated_ok else selected["position"]
	var isolated_normal: Vector3 = (cast.get_collision_normal(isolated_idx) as Vector3).normalized() if isolated_ok else selected["normal"]
	_restore_shapecast_exceptions(cast, permanent_exceptions)
	if not isolated_ok:
		return {"sweeps": sweeps}
	var resolved_isolated_safe := isolated_safe
	var same_rid_projected := false
	if isolated_count > 1:
		var iso_same_rid := _resolved_safe_for_same_rid(
			cast,
			isolated_point,
			isolated_normal,
			isolated_safe,
			travel_m,
		)
		resolved_isolated_safe = float(iso_same_rid["safe"])
		same_rid_projected = bool(iso_same_rid["same_rid_projected"])
	var same_collider: bool = isolated_collider == selected_collider
	var point_gap := (isolated_point - (selected["position"] as Vector3)).length()
	var normal_gap := (isolated_normal - (selected["normal"] as Vector3)).length()
	var coherent: bool = same_collider and point_gap < 0.05 and normal_gap < 0.05
	return {
		"position": isolated_point,
		"normal": isolated_normal,
		"collider": isolated_collider,
		"distance": float(wheel_radius_m) + float(travel_m) * float(resolved_isolated_safe) - float(bump_m),
		"safe_fraction": float(resolved_isolated_safe),
		"global_safe_fraction": float(global_safe),
		"collision_index": int(selected["collision_index"]),
		"collision_count": first_count,
		"isolated_collision_count": isolated_count,
		"alignment": float(selected["alignment"]),
		"isolated": true,
		"coherent": coherent,
		"sweeps": sweeps,
		"barrier_hits": selected.get("__barrier_hits", []),
		"verify": {
			"same_collider": same_collider,
			"point_gap_m": point_gap,
			"normal_gap": normal_gap,
			"same_rid_projected": same_rid_projected,
		},
	}


static func _shapecast_is_initial_overlap(
	cast: ShapeCast3D,
	hit: Dictionary,
	travel_m: float,
) -> bool:
	if hit.is_empty():
		return true
	var safe := float(hit.get("safe_fraction", 0.0))
	if safe <= 0.001:
		return true
	# En Jolt Physics, ShapeCast3D/cast_motion devuelve safe_fraction == 1.0
	# cuando el cilindro arranca solapado con el suelo; contrastamos contra
	# la proyección geométrica del contacto reportado.
	if safe >= 0.999 and hit.has("position") and hit.has("normal"):
		var proj := _shapecast_projected_safe_fraction(
			cast,
			hit["position"] as Vector3,
			hit["normal"] as Vector3,
			travel_m,
		)
		if bool(proj.get("ok", false)) and float(proj["safe_fraction"]) <= 0.05:
			return true
		if bool(proj.get("ok", false)) and float(proj["safe_fraction"]) > 0.5 and float(proj["safe_fraction"]) <= 1.05:
			return false
		if not bool(hit.get("coherent", true)):
			return true
	return false


func _sweep_shapecast_with_elevation(
	cast: ShapeCast3D,
	body_transform: Transform3D,
	orientation: Basis,
	wheel_local_pos: Vector3,
	chassis_up: Vector3,
	wheel_radius_m: float,
	base_bump_m: float,
	base_travel_m: float,
	elevation_m: float,
	permanents: Array[RID],
) -> Dictionary:
	var eff_bump := base_bump_m + elevation_m
	var eff_travel := base_travel_m + elevation_m
	cast.global_transform = body_transform * Transform3D(
		orientation,
		wheel_local_pos + Vector3.UP * eff_bump,
	)
	cast.target_position = orientation.inverse() * (Vector3.DOWN * eff_travel)
	var hit := shapecast_coherent_result(cast, chassis_up, wheel_radius_m, eff_travel, eff_bump, permanents, wheel_result_retry, wheel_result_stats)
	if hit.has("position"):
		hit["query_bump_m"] = eff_bump
		hit["query_travel_m"] = eff_travel
		hit["elevated_m"] = elevation_m
	hit["_initial_overlap"] = _shapecast_is_initial_overlap(cast, hit, eff_travel)
	return hit


func _query_shapecast_contact(
	body: RigidBody3D,
	index: int,
	body_transform: Transform3D,
	chassis_up: Vector3,
	bump: float,
	travel: float,
	steer: float,
	space_state: PhysicsDirectSpaceState3D = null,
) -> Dictionary:
	var cast := wheel_contact_casts[index]
	# Wheel camber rotates around +Z (Vector3.BACK) in axle space to match WheelVisual tilt.
	var orientation := Basis(Vector3.UP, steer) * Basis(
		Vector3.BACK,
		suspension_model.dynamic_wheel_camber(index) + PI * 0.5,
	)
	if contact_audit != null:
		contact_audit.predict(index, body_transform * wheel_positions_local[index], chassis_up,
			body_transform.basis * orientation.y, wheel_radii[index], wheel_widths[index], bump, travel)
	if contact_scheduler != null and contact_scheduler._enabled and space_state != null:
		var forecast: Dictionary = contact_scheduler.select(self, body, space_state, index,
			(body_transform.basis * orientation.y).normalized(), bump, travel)
		if not forecast.is_empty():
			predicted_wheels |= 1 << index
			return forecast
	cast.collision_mask = body.collision_mask & ~UNDERBODY_LAYER
	var body_rid := body.get_rid()
	if _wheel_permanent_rids.size() != 1 or _wheel_permanent_rids[0] != body_rid:
		_wheel_permanent_rids = [body_rid]
	var permanents := _wheel_permanent_rids
	# Paso 2.2 Jolt fix: separar solapamiento inicial del barrido normal.
	# 1) Barrido normal desde origen. 2) Si queda sin apoyo, verificar con
	# intersect_shape rápido si realmente nace solapado (excluyendo barreras/taludes
	# ya filtrados) o si la rueda está en el aire. 3) Nunca ejecutar barridos
	# elevados con inclinación extrema/volcadura (chassis_up.y <= ELEVATED_RECOVERY_UP_MIN).
	var best := _sweep_shapecast_with_elevation(
		cast, body_transform, orientation, wheel_positions_local[index],
		chassis_up, wheel_radii[index], bump, travel, 0.0, permanents,
	)
	var total_sweeps := int(best.get("sweeps", 1))
	var best_has_support := best.has("position")
	var best_overlap := bool(best.get("_initial_overlap", not best_has_support))
	best.erase("sweeps")
	best.erase("_initial_overlap")
	if best_has_support and not best_overlap:
		contact_query_count += total_sweeps
		return best
	# Guardia de orientación en vuelco/inclinación extrema: elevar en +UP local
	# empuja el cast hacia taludes/muros o bajo el terreno.
	if chassis_up.dot(Vector3.UP) <= ELEVATED_RECOVERY_UP_MIN:
		contact_query_count += total_sweeps
		return best
	# Distinguir rueda en el aire o roce de barrera de solapamiento inicial con suelo.
	var needs_origin_check := not best_has_support
	if best_has_support and best_overlap and float(best.get("safe_fraction", 0.0)) >= 0.999:
		var projected := _shapecast_projected_safe_fraction(cast, best["position"], best["normal"], travel)
		needs_origin_check = not bool(projected.get("ok", false)) or float(projected["safe_fraction"]) > 0.05
	if needs_origin_check and space_state != null:
		_overlap_exclude_rids.clear()
		_overlap_exclude_rids.append(body_rid)
		var initial_barriers: Array = best.get("barrier_hits", [])
		for bh in initial_barriers:
			var bcol: Variant = (bh as Dictionary).get("collider")
			if bcol is CollisionObject3D:
				var brid := (bcol as CollisionObject3D).get_rid()
				if not _overlap_exclude_rids.has(brid):
					_overlap_exclude_rids.append(brid)
		if not _has_initial_overlap_fast(
			space_state,
			cast.shape,
			cast.global_transform,
			SHAPECAST_CYLINDER_MARGIN,
			cast.collision_mask,
			_overlap_exclude_rids,
		):
			contact_query_count += total_sweeps
			return best
	# Recuperación por barrido elevado (P0): si el cilindro comienza en o bajo
	# el terreno (safe_fraction <= 0.001, solapamiento Jolt con safe ≈ 1.0 o
	# vacío en malla ConcavePolygonShape3D), elevamos el origen manteniendo
	# invariante el extremo inferior del barrido.
	var phys_comp := (
		unsprung_rig.q[index]
		if index < unsprung_rig.q.size()
		else 0.0
	)
	var elev_1 := clampf(maxf(0.18, phys_comp - bump + 0.16), 0.18, 0.38)
	var elev_2 := clampf(maxf(elev_1 + 0.22, wheel_radii[index] + 0.14), elev_1 + 0.15, 0.55)
	var elevs: Array[float] = [elev_1, elev_2]
	var preserved_barriers: Array = Array(best.get("barrier_hits", []))
	var step_idx := 0
	while step_idx < elevs.size():
		var cand := _sweep_shapecast_with_elevation(
			cast, body_transform, orientation, wheel_positions_local[index],
			chassis_up, wheel_radii[index], bump, travel, elevs[step_idx], permanents,
		)
		total_sweeps += int(cand.get("sweeps", 1))
		var cand_has_support := cand.has("position")
		var cand_overlap := bool(cand.get("_initial_overlap", not cand_has_support))
		cand.erase("sweeps")
		cand.erase("_initial_overlap")
		# Paso 2.3: acumular barreras de todos los barridos para daño.
		var cand_barriers: Variant = cand.get("barrier_hits", null)
		if cand_barriers is Array and not (cand_barriers as Array).is_empty():
			for bh in (cand_barriers as Array):
				preserved_barriers.append(bh)
		if cand_has_support:
			if not cand_overlap:
				best_overlap = false
				best = cand
				break
			if not best.has("position") or best_overlap or float(cand.get("distance", INF)) < float(best.get("distance", INF)):
				best = cand
				best_overlap = true
		step_idx += 1
		if step_idx == 2:
			elevs.append(maxf(elev_2 + 0.35, 0.90))
	if not preserved_barriers.is_empty():
		best["barrier_hits"] = preserved_barriers
	# Paso 2.2: marcar recuperación de solapamiento de baja confianza para que
	# el neumático aplique el tope duro Fz solo en ese caso (Paso 3.3).
	if best_overlap and best.has("position"):
		best["recovered_overlap"] = true
		best["low_confidence"] = true
	contact_query_count += total_sweeps
	return best


func _query_tandem_contact(
	body: RigidBody3D, state: PhysicsDirectBodyState3D, index: int, steer: float,
	bump: float, travel: float,
) -> Dictionary:
	var up := state.transform.basis.y.normalized()
	var forward := (state.transform.basis * Vector3.FORWARD.rotated(Vector3.UP, steer)).normalized()
	var center := state.transform * wheel_positions_local[index]
	var patch := tire_model.dynamic_contact_patch_m(index)
	var supports := tandem_cam_supports(patch, tandem_cam_patch_scale)
	var excluded: Array[RID] = [body.get_rid()]
	var hits: Array[Dictionary] = []
	for offset in supports:
		var origin := center + forward * offset + up * bump
		var query := PhysicsRayQueryParameters3D.create(
			origin, origin - up * (travel + wheel_radii[index]), body.collision_mask & ~UNDERBODY_LAYER, excluded
		)
		var sample := state.get_space_state().intersect_ray(query)
		contact_query_count += 1
		if _is_road_sign(sample.get("collider")):
			query.exclude = [body.get_rid(), sample.rid]
			sample = state.get_space_state().intersect_ray(query)
			contact_query_count += 1
		if not sample.is_empty() and (
			_is_road_sign(sample.collider)
			or (sample.normal as Vector3).dot(up) <= 0.25
			or (sample.normal as Vector3).dot(Vector3.UP) <= SUPPORT_WORLD_UP_MIN
		):
			sample = {}
		hits.append(sample)
	var rear := hits[0]
	var front := hits[1]
	var front_height := ((front.position as Vector3) - center).dot(up) if not front.is_empty() else 0.0
	var rear_height := ((rear.position as Vector3) - center).dot(up) if not rear.is_empty() else 0.0
	var envelope := tandem_cam_effective_height(front_height, not front.is_empty(), rear_height, not rear.is_empty())
	if not bool(envelope.contact):
		return {}
	var dominant := front if rear.is_empty() or (not front.is_empty() and front_height >= rear_height) else rear
	var normal: Vector3 = dominant.normal
	var position: Vector3 = dominant.position
	if bool(envelope.both_contact):
		normal = ((front.normal as Vector3) + (rear.normal as Vector3)).normalized()
		position = ((front.position as Vector3) + (rear.position as Vector3)) * 0.5
	return {"position": position, "normal": normal, "collider": dominant.collider, "distance": -float(envelope.height)}


# Per corner: roll centre, axes, anti-dive/squat, compliance, travel and cardan impulse.
func _prepare_wheel_chassis(h: float, dt_elasto: float = -1.0) -> void:
	var sm := suspension_model
	if not sm._flat_ready:
		sm.sync_flat_parameters()
	var eff_elasto_dt := h if dt_elasto <= 0.0 else dt_elasto
	if _wheel_config_version != sm._param_version:
		_wheel_chassis.resize(81)
		for i in 4:
			var k := 20 * i
			_wheel_chassis[k] = sm._rc_height[i]
			_wheel_chassis[k + 1] = sm._rc_gain[i]
			_wheel_chassis[k + 2] = sm._rest_offset[i]
			_wheel_chassis[k + 3] = maxf(absf(wheel_positions_local[i].x), 0.25)
			_wheel_chassis[k + 4] = sm._has_axis_roll[i]
			_wheel_chassis[k + 5] = sm._has_axis_pitch[i]
			_wheel_chassis[k + 6] = sm._solid_axle[i]
			_wheel_chassis[k + 7] = sm._anti_dive_tan[i] if i < 2 else sm._anti_squat_tan[i]
			_wheel_chassis[k + 8] = sm._anti_lift_tan[i]
			_wheel_chassis[k + 9] = sm._comp_steer_lat[i]
			_wheel_chassis[k + 10] = sm._comp_toe_lon[i]
			_wheel_chassis[k + 11] = sm._comp_camber_lat[i]
			_wheel_chassis[k + 12] = sm._comp_camber_lon[i]
			_wheel_chassis[k + 13] = 1.0 - exp(-eff_elasto_dt / sm._comp_tau[i])
		_wheel_config_version = sm._param_version
		_wheel_chassis_elasto_dt = eff_elasto_dt
	elif absf(eff_elasto_dt - _wheel_chassis_elasto_dt) > 1.0e-9:
		for i in 4:
			_wheel_chassis[20 * i + 13] = 1.0 - exp(-eff_elasto_dt / sm._comp_tau[i])
		_wheel_chassis_elasto_dt = eff_elasto_dt
	_wheel_chassis[80] = h
	for i in 4:
		var k := 20 * i
		_wheel_chassis[k + 16] = unsprung_rig.q[i]
		_wheel_chassis[k + 17] = sm.compliance_toe_rad[i]
		_wheel_chassis[k + 18] = sm.compliance_camber_rad[i]
		_wheel_chassis[k + 19] = 0.0
	if powertrain_model.chassis_reaction_enabled and absf(powertrain_model.driveshaft_roll_torque_nm) > 1.0e-6:
		var left := 2 if powertrain_model.front_torque_split < 0.5 else 0
		var track := absf(wheel_positions_local[left + 1].x - wheel_positions_local[left].x)
		if track > 0.2:
			var impulse := (powertrain_model.driveshaft_roll_torque_nm / track) * h
			_wheel_chassis[20 * left + 19] = impulse
			_wheel_chassis[20 * (left + 1) + 19] = -impulse


func _publish_wheel_geometry(data: PackedFloat64Array) -> void:
	var sm := suspension_model
	for i in 4:
		var k := 228 + i * 7
		sm.ic_lat_jack_n[i] = data[k]
		sm.ic_lon_jack_n[i] = data[k + 1]
		sm.ic_hub_forces_n[i] = data[k] + data[k + 1]
		sm.ic_geo_transfer_n[i] = -sm.ic_hub_forces_n[i]
		sm.ic_rc_heights_m[i] = data[k + 2]
		sm.compliance_toe_target_rad[i] = data[k + 3]
		sm.compliance_camber_target_rad[i] = data[k + 4]
		sm.compliance_toe_rad[i] = data[k + 5]
		sm.compliance_camber_rad[i] = data[k + 6]
	unsprung_rig._unpack_rust_end(data.slice(256))


# Reject unsupported forces before advancing any Brush state.
func _can_step_native(contacts: Array[Dictionary], mud: Array[float]) -> bool:
	for i in 4:
		if not contacts[i].get("hit", false):
			continue
		var local: Dictionary = last_local_conditions[i]
		if (
			contacts[i].get("collider") is RigidBody3D or mud[i] > 0.0
			or float(local.get("puddle_depth_mm", 0.0)) > 0.001
			or float(local.get("snow_patch_depth_mm", 0.0)) > 0.001
			or float(thermal_model.tire_states[i].get("rim_deformation", 0.0)) > 0.0001
		):
			return false
	return true


func reset_substep_audit() -> void:
	audit_last_step_us = 0
	substep_audit = {
		"ticks": 0,
		"tick_time_s": 0.0,
		"mechanical_substeps": 0,
		"mechanical_time_s": 0.0,
		"tire_wheel_eval_calls": [0, 0, 0, 0],
		"tire_wheel_unloaded_eval_calls": [0, 0, 0, 0],
		"tire_wheel_cached_calls": [0, 0, 0, 0],
		"tire_wheel_integrated_s": [0.0, 0.0, 0.0, 0.0],
		"powertrain_calls": 0,
		"powertrain_integrated_s": 0.0,
		"tire_thermal_calls": 0,
		"tire_thermal_integrated_s": 0.0,
		"engine_thermal_calls": 0,
		"engine_thermal_integrated_s": 0.0,
		"fuel_calls": 0,
		"fuel_integrated_s": 0.0,
		"native_substeps": 0,
		"non_native_substeps": 0,
		"native_fallback_reasons": {},
		"contact_queries": 0,
		"contact_overlap_queries": 0,
		"held_wheel_slots": 0,
		"total_tire_friction_work_j": 0.0,
		"total_brake_work_j": 0.0,
		"total_radial_work_j": 0.0,
		"total_ejection_work_j": 0.0,
		"total_engine_work_j": 0.0,
		"total_fuel_work_j": 0.0,
	}


func _record_native_fallback_reason(reason: String) -> void:
	if substep_audit.is_empty():
		reset_substep_audit()
	var reasons: Dictionary = substep_audit["native_fallback_reasons"]
	reasons[reason] = int(reasons.get(reason, 0)) + 1


func _classify_native_fallback_reason(
	h: float, count: int, tire_stride: int, contacts: Array[Dictionary], mud: Array[float],
	batch_tires: bool, had_method: bool, returned_empty: bool, allow_multifreq: bool = false,
) -> String:
	if not native_wheels:
		return "disabled_flag"
	if unsprung_rig._rust_rig == null:
		return "no_rust_rig"
	if not instant_center_kinematics_enabled or not elastokinematics_enabled:
		return "kinematics_disabled"
	if not allow_multifreq:
		if count != 1:
			return "multi_substep"
		if tire_stride != 1:
			return "tire_stride_gt_1"
		if absf(h - 1.0 / 120.0) >= 1e-8:
			return "non_120hz_h"
	for i in 4:
		if not contacts[i].get("hit", false):
			continue
		var local: Dictionary = last_local_conditions[i]
		if contacts[i].get("collider") is RigidBody3D:
			return "rigid_body_collider"
		if mud[i] > 0.0:
			return "mud"
		if float(local.get("puddle_depth_mm", 0.0)) > 0.001:
			return "puddle"
		if float(local.get("snow_patch_depth_mm", 0.0)) > 0.001:
			return "snow_patch"
		if float(thermal_model.tire_states[i].get("rim_deformation", 0.0)) > 0.0001:
			return "rim_deformation"
	if not batch_tires:
		return "batch_unavailable"
	if not had_method:
		return "missing_step_wheels_4"
	if returned_empty:
		return "native_empty_return"
	return "unknown"


func _tire_step_load(index: int, low_confidence: bool) -> float:
	var load_n := maxf(float(unsprung_rig.s_Fz[index]), 0.0)
	if low_confidence:
		var reference := 3000.0
		if index < tire_model.static_wheel_load_n.size():
			reference = maxf(float(tire_model.static_wheel_load_n[index]), 100.0)
		load_n = minf(load_n, reference * RECOVERY_FZ_CAP_MULT)
	return load_n


func _prepare_tire_kinematics(
	i: int, contact: Dictionary, point: Vector3, r_patch: Vector3, normal: Vector3,
	pred_R: Basis, pred_up: Vector3, steering_input: float,
) -> TireStepKinematics:
	var road_velocity := Vector3.ZERO
	var collider: Object = contact.get("collider")
	if collider is RigidBody3D:
		var road_body := collider as RigidBody3D
		road_velocity = road_body.linear_velocity + road_body.angular_velocity.cross(
			point - road_body.to_global(road_body.center_of_mass)
		)
	var point_velocity := unsprung_rig.V_pred + unsprung_rig.omega_pred.cross(r_patch) - road_velocity
	var steer_angle := _wheel_steer_angle(i, steering_input)
	var toe := _effective_toe(i)
	var camber := suspension_model.dynamic_camber(i)
	var wheel_camber := suspension_model.dynamic_wheel_camber(i)
	var heading := (-pred_R.z).rotated(pred_up, steer_angle + toe)
	var forward := (heading - normal * heading.dot(normal)).normalized()
	if forward.length_squared() < 0.5:
		forward = (-pred_R.z).normalized()
	var right := forward.cross(normal).normalized()
	var longitudinal_speed := point_velocity.dot(forward)
	var lateral_speed := point_velocity.dot(right)
	var result := _tire_step_kinematics[i]
	result.point = point
	result.point_velocity = point_velocity
	result.forward = forward
	result.right = right
	result.camber = camber
	result.wheel_camber = wheel_camber
	result.longitudinal_speed = longitudinal_speed
	result.lateral_speed = lateral_speed
	return result


func step(body: RigidBody3D, state: PhysicsDirectBodyState3D, inputs: Dictionary) -> void:
	var dt := state.step
	if dt <= 0.0 or wheel_positions_local.size() != 4 or wheel_contact_casts.size() != 4:
		return
	var profile_start := Time.get_ticks_usec() if profile_tire_transients else 0
	var audit_t0 := Time.get_ticks_usec() if (audit_step_timing_only or audit_substep_metrics) else 0
	if audit_substep_metrics:
		if substep_audit.is_empty():
			reset_substep_audit()
		substep_audit["ticks"] = int(substep_audit["ticks"]) + 1
		substep_audit["tick_time_s"] = float(substep_audit["tick_time_s"]) + dt
	var profile_solver_us := 0
	var profile_batch_us := 0
	var profile_batch_calls := 0
	var profile_air_solver_us := 0
	var profile_radial_start := tire_model.fast_deflection_fallback_count if profile_start else 0
	last_step_seconds = dt
	_sync_ambient_air_temperature()
	if contact_frequency_samples < 120:
		contact_frequency_samples += 1
		contact_frequency_elapsed_s += dt
		if contact_frequency_samples == 120 and log_contact_frequency:
			print(
				"RALLY_CONTACT_FREQUENCY ",
				JSON.stringify(
					{
						"query_type": "tandem_cam" if tandem_cam_enabled else "ShapeCast3D",
						"wheel_count": wheel_contact_casts.size(),
						"fixed_60_contacts": fixed_60_contacts,
						"configured_hz": Engine.physics_ticks_per_second,
						"integration_hz": contact_frequency_samples / contact_frequency_elapsed_s,
						"dt_s": dt,
					}
				),
			)

	var chassis_up := state.transform.basis.y.normalized()
	# Paso 0.1 Jolt fix: firma de solapamiento armada (una sola vez por petición).
	if debug_overlap_signature_requested:
		debug_overlap_signature_requested = false
		_run_overlap_signature_diagnostic(body, state, chassis_up)
	var planner_mode := substep_planner_mode
	var use_orchestrator := planner_mode == SUBSTEP_PLANNER_ORCHESTRATOR
	var use_shadow := planner_mode == SUBSTEP_PLANNER_SHADOW
	var local_vehicle_tick := -1
	if use_orchestrator:
		local_vehicle_tick = substep_orchestrator.advance_vehicle_tick()
	var profile_contact_start := Time.get_ticks_usec() if profile_start else 0
	predicted_wheels = 0
	if contact_scheduler != null:
		contact_scheduler.begin(state, tandem_cam_enabled, local_vehicle_tick)
	held_wheels = 0
	var max_corner_down_speed := 0.0
	var lowest_hub_pos := state.transform.origin
	var lowest_hub_reach := 0.5
	var lowest_extended_y := INF
	var descending_fast := false
	var need_corner_scan := (
		(fixed_60_contacts and not tandem_cam_enabled and Engine.physics_ticks_per_second == 120)
		or (use_orchestrator and substep_orchestrator.adaptive_substeps_enabled)
	)
	if need_corner_scan:
		for corner in 4:
			var arm := state.transform.basis * (wheel_positions_local[corner] - body.center_of_mass)
			var velocity := state.linear_velocity + state.angular_velocity.cross(arm)
			var down_speed := maxf(-velocity.dot(chassis_up), -velocity.y)
			if down_speed > max_corner_down_speed:
				max_corner_down_speed = down_speed
			if down_speed > 2.5:
				descending_fast = true
			var hub_world := state.transform * wheel_positions_local[corner]
			var reach_c := wheel_radii[corner] + float(suspension_model.axle_parameters[corner].get("droop_m", 0.18))
			var extended_bottom_y := hub_world.y - reach_c
			if extended_bottom_y < lowest_extended_y:
				lowest_extended_y = extended_bottom_y
				lowest_hub_pos = hub_world
				lowest_hub_reach = reach_c
	if use_orchestrator:
		held_wheels = substep_orchestrator.resolve_fixed_60_held_mask(
			fixed_60_contacts, tandem_cam_enabled, Engine.physics_ticks_per_second, descending_fast,
		)
	elif fixed_60_contacts and not tandem_cam_enabled and Engine.physics_ticks_per_second == 120:
		var frame := Engine.get_physics_frames()
		if descending_fast:
			_landing_full_ticks = 8
		if _landing_full_ticks > 0:
			_landing_full_ticks -= 1
		elif frame == _last_contact_frame + 1:
			held_wheels = 0b1001 if (frame & 1) == 0 else 0b0110
		_last_contact_frame = frame
	else:
		_last_contact_frame = -1
	var contacts: Array[Dictionary] = []
	contact_query_count = 0
	contact_overlap_query_count = 0
	for i in 4:
		if (held_wheels & (1 << i)) != 0:
			var prev := last_contacts[i]
			if not prev.get("hit", false) or (is_instance_valid(prev.collider) and prev.collider.is_inside_tree()):
				# Hold only support geometry. Never replay the last impact.
				last_barrier_hits[i] = []
				var held := prev.duplicate()
				held["barrier_hits"] = last_barrier_hits[i]
				contacts.append(held)
				continue
			held_wheels &= ~(1 << i)
		var cast := wheel_contact_casts[i]
		# Alcance §2: deriva del mismo límite efectivo que usa la junta
		# (droop + JOINT_LIMIT_MARGIN_M). Distancia referida al centro neutro.
		var query := UnsprungSuspensionRig.contact_query_travel_m(
			float(suspension_model.axle_parameters[i].get("bump_m", 0.22)),
			float(suspension_model.axle_parameters[i].get("droop_m", 0.18))
		)
		var bump: float = query["bump"]
		var travel: float = query["travel"]
		var steer := _wheel_steer_angle(i, float(inputs.get("steering", 0.0))) + _effective_toe(i)
		var hit: Dictionary = {}
		var ray_distance := 0.0
		if tandem_cam_enabled:
			hit = _query_tandem_contact(body, state, i, steer, bump, travel)
			ray_distance = float(hit.get("distance", 0.0))
		else:
			# Coherencia H2: barrido cilíndrico del MISMO apoyo (aislado si
			# hay varios). Sin llamada a get_collision_safe_fraction(i):
			# no existe en Godot 4.7.1.
			hit = _query_shapecast_contact(
				body, i, state.transform, chassis_up, bump, travel, steer, state.get_space_state(),
			)
			ray_distance = float(hit.get("distance", 0.0))
		if hit.is_empty() or not hit.has("position"):
			# Rama sin impacto (§1 + Paso 2.3): sin apoyo de suelo (vacío o
			# solo barreras). Se conservan las barreras para daño.
			wheel_loads[i] = 0.0
			wheel_surfaces[i] = "Unknown"
			last_barrier_hits[i] = Array(hit.get("barrier_hits", []))
			contacts.append({"hit": false, "barrier_hits": last_barrier_hits[i]})
			continue
		wheel_contact_points[i] = hit["position"]
		wheel_contact_normals[i] = (hit["normal"] as Vector3).normalized()
		wheel_surfaces[i] = _surface_for_collider(hit.get("collider"))
		# Paso 3.1 Jolt fix: eje de giro de la rueda (spin axis) para distinguir
		# flanco vs banda. heading con steer+toe, forward proyectado, right =
		# eje de giro. No usar umbral global 0.55: mata peraltes/cunetas.
		var _steer_full: float = steer
		var _heading: Vector3 = (-state.transform.basis.z).rotated(chassis_up, _steer_full).normalized()
		var _fwd: Vector3 = (_heading - wheel_contact_normals[i] * _heading.dot(wheel_contact_normals[i])).normalized()
		if _fwd.length_squared() < 0.5:
			_fwd = (-state.transform.basis.z).normalized()
		var _spin_axis: Vector3 = _fwd.cross(wheel_contact_normals[i]).normalized()
		if _spin_axis.length_squared() < 0.5:
			_spin_axis = state.transform.basis.x.normalized()
		var _cls := classify_tire_contact(wheel_contact_normals[i], _spin_axis, chassis_up)
		var _is_sidewall := bool(_cls["is_sidewall"])
		var _is_tread := bool(_cls["is_tread"])
		# Paso 3.2: guardia de penetración profunda con recuperación. Si el
		# punto aparece por encima del centro del buje pero es banda (tread),
		# NO devolver NO_SUPPORT: es penetración profunda (tope llanta /
		# recuperación). Solo descartar si es flanco (sidewall).
		var _hub_center: Vector3 = state.transform * wheel_positions_local[i]
		var _is_deep := (wheel_contact_points[i] - _hub_center).dot(chassis_up) > 0.0
		var _deep_recovery := _is_deep and _is_tread
		if _is_sidewall and not _deep_recovery:
			# Golpe de flanco contra muro/talud: va a daño, NO genera Fz.
			# Se conserva el contacto geométrico para daño pero sin apoyo.
			last_barrier_hits[i] = Array(hit.get("barrier_hits", []))
			last_barrier_hits[i].append({"position": wheel_contact_points[i], "normal": wheel_contact_normals[i], "collider": hit.get("collider")})
			wheel_loads[i] = 0.0
			contacts.append({"hit": false, "sidewall": true, "axial": float(_cls["axial"]), "barrier_hits": last_barrier_hits[i]})
			continue
		# Conservar barreras para daño (Paso 2.3) en el array local del paso.
		last_barrier_hits[i] = Array(hit.get("barrier_hits", []))
		var winter_layer_id := ""
		var audio_surface := wheel_surfaces[i]
		var contact_collider: Variant = hit.get("collider")
		if contact_collider is CollisionObject3D:
			winter_layer_id = str(contact_collider.get_meta("winter_layer_id", ""))
			audio_surface = str(contact_collider.get_meta("audio_surface", audio_surface))
		contacts.append(
			{
				"hit": true,
				"position": wheel_contact_points[i],
				"normal": wheel_contact_normals[i],
				"tread_axis": _spin_axis,
				"distance": ray_distance,
				"predicted": (predicted_wheels & (1 << i)) != 0,
				"surface": wheel_surfaces[i],
				"collider": hit.get("collider"),
				"winter_layer_id": winter_layer_id,
				"audio_surface": audio_surface,
				"safe_fraction": float(hit.get("safe_fraction", 0.0)),
				"global_safe_fraction": float(hit.get("global_safe_fraction", hit.get("safe_fraction", 0.0))),
				"support_index": int(hit.get("collision_index", -1)),
				"support_alignment": float(hit.get("alignment", 0.0)),
				"collision_count": int(hit.get("collision_count", 1)),
				"isolated": bool(hit.get("isolated", false)),
				"coherent": bool(hit.get("coherent", true)),
				"verify": hit.get("verify", {}),
				"query_bump_m": float(hit.get("query_bump_m", bump)),
				"query_travel_m": float(hit.get("query_travel_m", travel)),
				"elevated_m": float(hit.get("elevated_m", 0.0)),
				"axial": float(_cls["axial"]),
				"is_sidewall": _is_sidewall,
				"is_tread": _is_tread,
				"deep_recovery": _deep_recovery,
				"recovered_overlap": bool(hit.get("recovered_overlap", false)),
				"low_confidence": bool(hit.get("low_confidence", hit.get("recovered_overlap", false))),
				"barrier_hits": last_barrier_hits[i],
			}
		)

	if contact_audit != null:
		if tandem_cam_enabled:
			contact_audit.invalidate()
		else:
			contact_audit.observe(contacts, state.linear_velocity.length(), contact_query_count, contact_overlap_query_count)
	var profile_contact_us := Time.get_ticks_usec() - profile_contact_start if profile_start else 0
	if audit_substep_metrics:
		substep_audit["contact_queries"] = int(substep_audit["contact_queries"]) + contact_query_count
		substep_audit["contact_overlap_queries"] = int(substep_audit["contact_overlap_queries"]) + contact_overlap_query_count
		if held_wheels != 0:
			var held_n := 0
			for hi in 4:
				if (held_wheels & (1 << hi)) != 0:
					held_n += 1
			substep_audit["held_wheel_slots"] = int(substep_audit["held_wheel_slots"]) + held_n
	last_contacts = contacts
	var fade_factors: Array[float] = []
	for i in 4:
		fade_factors.append(thermal_model.brake_fade_factor(i))
	var brake_torques := brake_model.evaluate(
		float(inputs.get("brake", 0.0)),
		float(inputs.get("handbrake", 0.0)),
		fade_factors,
		dt,
	)
	var brake_demand := brake_torques.duplicate()
	for i in 4:
		brake_torques[i] *= (1.0 - brake_collision_loss[i]) * thermal_model.brake_wear_factor(i)
	var tire_powers: Array[float] = [0.0, 0.0, 0.0, 0.0]
	var ejection_powers: Array[float] = [0.0, 0.0, 0.0, 0.0]
	var count := 1
	var h := dt
	if use_orchestrator:
		if substep_orchestrator.adaptive_substeps_enabled:
			var grounded_mask := 0
			for ci in 4:
				if bool(contacts[ci].get("hit", false)):
					grounded_mask |= (1 << ci)
			var predicted_tti_s := INF
			if grounded_mask == 0 and max_corner_down_speed > 0.5:
				var ray_len := lowest_hub_reach + substep_orchestrator.adaptive_predictive_ray_length_m
				if _adaptive_pred_exclude.size() != 1 or _adaptive_pred_exclude[0] != body.get_rid():
					_adaptive_pred_exclude.resize(1)
					_adaptive_pred_exclude[0] = body.get_rid()
				_adaptive_pred_ray.from = lowest_hub_pos
				_adaptive_pred_ray.to = lowest_hub_pos + Vector3.DOWN * ray_len
				_adaptive_pred_ray.exclude = _adaptive_pred_exclude
				_adaptive_pred_ray.collision_mask = body.collision_mask & ~UNDERBODY_LAYER
				_adaptive_pred_ray.collide_with_areas = false
				_adaptive_pred_ray.collide_with_bodies = true
				substep_orchestrator.adaptive_predictive_ray_calls += 1
				var ray_hit := state.get_space_state().intersect_ray(_adaptive_pred_ray)
				if not ray_hit.is_empty():
					var hit_pos: Vector3 = ray_hit["position"]
					var clearance := maxf((lowest_hub_pos.y - hit_pos.y) - lowest_hub_reach, 0.0)
					predicted_tti_s = clearance / maxf(max_corner_down_speed, 0.1)
			substep_orchestrator.update_adaptive_fsm(
				dt,
				grounded_mask,
				wheel_loads,
				unsprung_rig.u,
				max_corner_down_speed,
				state.get_contact_count() > 0,
				predicted_tti_s,
			)
		var cfg_ok := substep_orchestrator.sync_config(
			configured_substeps_per_tick,
			configured_substep_hz,
			configured_powertrain_hz,
			configured_tangential_tire_hz,
			maximum_substep_seconds,
		)
		if not cfg_ok or not substep_orchestrator.prepare_tick(dt, Engine.physics_ticks_per_second):
			push_error("Substep orchestrator rejected incompatible schedule: " + substep_orchestrator.config_error)
			return
		count = substep_orchestrator.substep_count
		h = substep_orchestrator.dt_mechanical
	else:
		var target_count := 1
		if configured_substeps_per_tick > 0:
			target_count = configured_substeps_per_tick
		elif configured_substep_hz > 0:
			var base_hz := maxi(1, Engine.physics_ticks_per_second)
			target_count = maxi(1, roundi(float(configured_substep_hz) / float(base_hz)))
		else:
			target_count = maxi(1, ceili((dt - 1.0e-5) / maximum_substep_seconds))

		# Keep the configured rate through landings (one step per tick at 120 Hz).
		count = target_count
		h = dt / float(count)
		if use_shadow:
			substep_orchestrator.sync_config(
				configured_substeps_per_tick,
				configured_substep_hz,
				configured_powertrain_hz,
				configured_tangential_tire_hz,
				maximum_substep_seconds,
			)
			substep_orchestrator.prepare_tick(dt, Engine.physics_ticks_per_second)
	# Rig 1DOF: reconcilia u, ancla contactos y prepara coeficientes del tick.
	unsprung_rig.begin_tick(state, suspension_model, contacts, wheel_radii, domains, thermal_model)

	var thermal_speeds: Array[float] = [0.0, 0.0, 0.0, 0.0]
	var thermal_cambers: Array[float] = [0.0, 0.0, 0.0, 0.0]
	var thermal_slip_speeds: Array[float] = [0.0, 0.0, 0.0, 0.0]
	var thermal_surfaces: Array[String] = ["Gravel", "Gravel", "Gravel", "Gravel"]
	var thermal_vx: Array[float] = [0.0, 0.0, 0.0, 0.0]
	var thermal_fy: Array[float] = [0.0, 0.0, 0.0, 0.0]
	var thermal_water: Array[float] = [0.0, 0.0, 0.0, 0.0]
	var background_water: Array[float] = [0.0, 0.0, 0.0, 0.0]
	var thermal_snow: Array[float] = [0.0, 0.0, 0.0, 0.0]
	var thermal_ice: Array[float] = [0.0, 0.0, 0.0, 0.0]
	var thermal_snow_cov: Array[float] = [-1.0, -1.0, -1.0, -1.0]
	var thermal_ice_cov: Array[float] = [-1.0, -1.0, -1.0, -1.0]
	var thermal_loose_gravel_cov: Array[float] = [0.0, 0.0, 0.0, 0.0]
	var thermal_mud_factor: Array[float] = [0.0, 0.0, 0.0, 0.0]
	var thermal_ground: Array[float] = [30.0, 30.0, 30.0, 30.0]
	var thermal_air: Array[float] = [25.0, 25.0, 25.0, 25.0]
	var thermal_irradiance: Array[float] = [0.0, 0.0, 0.0, 0.0]

	var has_puddles: bool = is_instance_valid(puddle_system)
	var has_rivers: bool = is_instance_valid(river_system)
	var has_winter_patches: bool = has_puddles and bool(puddle_system.get("has_winter_patches"))
	var use_puddle_batch: bool = has_puddles and puddle_system.has_method(&"sample_4wheels")
	var use_river_batch: bool = has_rivers and river_system.has_method(&"sample_4wheels")
	var use_weather_batch: bool = (
		weather_controller != null
		and bool(weather_controller.get("calendar_active"))
		and weather_controller.has_method(&"sample_4wheels_conditions_packed")
	)
	var puddle_batch := PackedFloat32Array()
	var river_batch := PackedFloat32Array()
	var weather_batch := PackedFloat32Array()
	if use_puddle_batch or use_river_batch or use_weather_batch:
		if _water_wheel_positions.size() != 4:
			_water_wheel_positions.resize(4)
		var loaded_mask: int = 0
		for wi in 4:
			var cw: Dictionary = contacts[wi]
			if bool(cw.get("hit", false)):
				loaded_mask |= (1 << wi)
				_water_wheel_positions[wi] = cw.get("position", wheel_contact_points[wi]) as Vector3
			else:
				_water_wheel_positions[wi] = wheel_contact_points[wi]
		if loaded_mask != 0:
			if use_puddle_batch:
				puddle_batch = puddle_system.sample_4wheels(_water_wheel_positions, loaded_mask)
			if use_river_batch:
				river_batch = river_system.sample_4wheels(_water_wheel_positions, loaded_mask)
			if use_weather_batch:
				weather_batch = weather_controller.sample_4wheels_conditions_packed(_water_wheel_positions, loaded_mask)
	var has_weather_batch := weather_batch.size() >= 40

	for i in 4:
		var contact: Dictionary = contacts[i]
		var loaded_contact := bool(contact.get("hit", false))
		var contact_pos: Vector3 = contact.get("position", wheel_contact_points[i])
		var surface_str := str(contact.get("surface", "Unknown"))
		var local: Dictionary
		if (not has_puddles or use_puddle_batch) and (not has_rivers or use_river_batch):
			if loaded_contact and has_weather_batch:
				var wb := i * 10
				var w_water := maxf(weather_batch[wb + 2], 0.0)
				local = {
					"air_c": weather_batch[wb],
					"ground_c": weather_batch[wb + 1],
					"water_mm": w_water,
					"background_water_mm": w_water,
					"snow_mm": weather_batch[wb + 3],
					"ice_mm": weather_batch[wb + 4],
					"snow_coverage": weather_batch[wb + 5],
					"ice_coverage": weather_batch[wb + 6],
					"loose_gravel_coverage": weather_batch[wb + 7],
					"mud_factor": weather_batch[wb + 8],
					"irradiance_w_m2": maxf(weather_batch[wb + 9], 0.0),
					"surface_name": surface_str,
					"puddle_depth_mm": 0.0,
					"puddle_drag": 0.0,
				}
			else:
				local = _local_conditions_base(surface_str, contact_pos, loaded_contact)
			var batch_has_p := loaded_contact and puddle_batch.size() >= (i + 1) * 2
			var batch_p_depth := puddle_batch[i * 2] if batch_has_p else 0.0
			var batch_p_drag := puddle_batch[i * 2 + 1] if batch_has_p else 0.0
			var batch_has_r := loaded_contact and river_batch.size() >= (i + 1) * 4
			var batch_r_depth := river_batch[i * 4] if batch_has_r else 0.0
			var batch_r_drag := river_batch[i * 4 + 2] if batch_has_r else 1.25
			var batch_r_ch_idx := int(river_batch[i * 4 + 3]) if batch_has_r else -1
			var batch_r_ch: String = str(river_system.channel_id_at(batch_r_ch_idx)) if (batch_has_r and batch_r_ch_idx >= 0 and river_system.has_method(&"channel_id_at")) else ""
			local = _apply_water_overlays_to_local(local, surface_str, batch_has_p, batch_p_depth, batch_p_drag, batch_has_r, batch_r_depth, batch_r_drag, batch_r_ch)
		else:
			local = _local_conditions_at_contact(surface_str, contact_pos, loaded_contact)
		if has_winter_patches and loaded_contact:
			var snow_patch: Vector2 = puddle_system.sample_snow_patch(contact_pos) if puddle_system.has_method(&"sample_snow_patch") else Vector2(puddle_system.sample_winter_patch(contact_pos).x, 1.0)
			if snow_patch.x > 0.001:
				local["snow_patch_depth_mm"] = snow_patch.x
				local["snow_patch_drag"] = snow_patch.y
				local["snow_mm"] = maxf(float(local.get("snow_mm", 0.0)), snow_patch.x)
				# Cap tire-compound snow_coverage modestly so snow patches retain grip while snow_contact_response delivers plowing drag & impact.
				local["snow_coverage"] = maxf(float(local.get("snow_coverage", 0.0)), minf(smoothstep(0.0, 3.5, snow_patch.x) * 0.25, 0.25))
				# Snow patches replace underlying loose gravel and mud so snow_contact_response never double-stacks with mud plowing.
				var patch_snow_keep := 1.0 - smoothstep(0.05, 0.80, snow_patch.x)
				local["loose_gravel_coverage"] = float(local.get("loose_gravel_coverage", 0.0)) * patch_snow_keep
				local["mud_factor"] = float(local.get("mud_factor", 0.0)) * patch_snow_keep
		var current_puddle_depth := float(local.get("puddle_depth_mm", 0.0))
		var depth_rate := maxf(current_puddle_depth - last_puddle_depths_mm[i], 0.0) / maxf(dt, 0.001)
		last_puddle_depths_mm[i] = current_puddle_depth
		local["puddle_depth_rate"] = depth_rate
		var current_snow_patch_depth := float(local.get("snow_patch_depth_mm", 0.0))
		var snow_patch_rate := maxf(current_snow_patch_depth - last_snow_patch_depths_mm[i], 0.0) / maxf(dt, 0.001)
		last_snow_patch_depths_mm[i] = current_snow_patch_depth
		local["snow_patch_depth_rate"] = snow_patch_rate
		thermal_water[i] = float(local.get("water_mm", 0.0))
		background_water[i] = float(local.get("background_water_mm", thermal_water[i]))
		thermal_snow[i] = float(local.get("snow_mm", 0.0))
		thermal_ice[i] = float(local.get("ice_mm", 0.0))
		thermal_snow_cov[i] = float(local.get("snow_coverage", -1.0))
		thermal_ice_cov[i] = float(local.get("ice_coverage", -1.0))
		thermal_loose_gravel_cov[i] = float(local.get("loose_gravel_coverage", 0.0))
		thermal_mud_factor[i] = float(local.get("mud_factor", 0.0))
		thermal_ground[i] = float(local.get("ground_c", 30.0))
		thermal_air[i] = float(local.get("air_c", thermal_model.ambient_temperature_c))
		thermal_irradiance[i] = float(local.get("irradiance_w_m2", 0.0))
		if loaded_contact:
			last_local_conditions[i] = local
		else:
			last_local_conditions[i] = {}
		thermal_model.advance_tire_pressure(i, dt)

	var current_fuel_kg := thermal_model.fuel_remaining_litres * mass_model.fuel_density_kg_per_litre
	var slosh_accel_local := Vector3.ZERO
	if fuel_slosh_enabled:
		var world_accel := (state.linear_velocity - _prev_chassis_vel_world) / maxf(dt, 0.0001) if _has_prev_chassis_vel else Vector3.ZERO
		_prev_chassis_vel_world = state.linear_velocity
		_has_prev_chassis_vel = true
		var inv_basis := state.transform.basis.transposed()
		var local_accel := inv_basis * world_accel
		var specific_local := inv_basis * (world_accel - state.total_gravity)
		slosh_accel_local = Vector3(specific_local.x, local_accel.y, specific_local.z)

	var effective_load_impulses := Vector4.ZERO
	var acc_kin_jacking_imp := Vector4.ZERO
	var acc_geo_transfer_imp := Vector4.ZERO
	var acc_rc_heights := Vector4.ZERO
	var pt_substeps := 1
	var pt_stride := 1
	var h_pt := h
	var tire_stride := 1
	var dt_tire := h
	if use_orchestrator:
		pt_substeps = substep_orchestrator.powertrain_substeps
		pt_stride = substep_orchestrator.powertrain_stride
		h_pt = substep_orchestrator.dt_powertrain
		tire_stride = substep_orchestrator.tire_stride
		dt_tire = substep_orchestrator.dt_tire
	else:
		var effective_substep_hz := 1.0 / maxf(h, 0.0001)
		pt_substeps = maxi(1, roundi(float(configured_powertrain_hz) / effective_substep_hz))
		pt_stride = maxi(1, roundi(effective_substep_hz / maxf(float(configured_powertrain_hz), 1.0))) if float(configured_powertrain_hz) < effective_substep_hz else 1
		h_pt = (h / float(pt_substeps)) if pt_substeps > 1 else (h * float(pt_stride))
		tire_stride = maxi(1, roundi(effective_substep_hz / maxf(float(configured_tangential_tire_hz), 1.0)))
		dt_tire = h * float(tire_stride)
		if use_shadow:
			substep_orchestrator.compare_shadow_tick(
				count, h, pt_substeps, pt_stride, h_pt, tire_stride, dt_tire,
			)
	for _substep_index in count:
		if audit_substep_metrics:
			substep_audit["mechanical_substeps"] = int(substep_audit["mechanical_substeps"]) + 1
			substep_audit["mechanical_time_s"] = float(substep_audit["mechanical_time_s"]) + h
		if use_orchestrator or use_shadow:
			substep_orchestrator.advance_substep_clocks()
		var run_tangential_step := (
			substep_orchestrator.should_run_tangential(_substep_index)
			if use_orchestrator
			else ((_substep_index % tire_stride) == 0)
		)
		var substep_dt_tire := (
			substep_orchestrator.clock_dt(SubstepOrchestrator.ClockId.TIRE)
			if (use_orchestrator and run_tangential_step)
			else (dt_tire if run_tangential_step else h)
		)
		var pred_V: Vector3 = unsprung_rig.V_pred
		var pred_speed := pred_V.length()
		var pred_R: Basis = unsprung_rig.R_pred
		var pred_C: Vector3 = unsprung_rig.C_pred
		var pred_up: Vector3 = (pred_R * Vector3.UP).normalized()
		var pred_right_chassis: Vector3 = pred_R.x.normalized()
		var pred_fwd_chassis: Vector3 = (-pred_R.z).normalized()
		var F_body := Vector3.ZERO
		var T_body := Vector3.ZERO
		if fuel_slosh_enabled:
			mass_model.step_fuel_slosh(h, slosh_accel_local, current_fuel_kg)
			var slosh_reaction := mass_model.fuel_slosh_forces_world(
				pred_R,
				body.center_of_mass,
				state.total_gravity,
				current_fuel_kg,
			)
			F_body += slosh_reaction["force"] as Vector3
			T_body += slosh_reaction["torque"] as Vector3
		if powertrain_model.chassis_reaction_enabled and powertrain_model.chassis_reaction_torque_local_nm.length_squared() > 0.0:
			T_body += pred_R * powertrain_model.chassis_reaction_torque_local_nm
		if pred_speed > 0.1:
			var drag_mag := aero_model.drag_force(pred_speed) + thermal_model.cooling_drag_force_n
			F_body += -pred_V.normalized() * drag_mag
			for wing_effect in aero_model.wing_forces(pred_V, pred_R):
				var Fw: Vector3 = wing_effect.force
				var local_pos: Vector3 = wing_effect.position
				var world_off: Vector3 = pred_R * local_pos
				var com_off: Vector3 = pred_R * body.center_of_mass
				F_body += Fw
				T_body += (world_off - com_off).cross(Fw)
		unsprung_rig.step_substep_normal(h, suspension_model, F_body, T_body)
		if use_orchestrator:
			if substep_orchestrator.tire_cache_enabled:
				if not run_tangential_step:
					var first_invalidation := SubstepOrchestrator.InvalidationReason.NONE
					for wi in 4:
						var w_contact: Dictionary = contacts[wi]
						var w_low_conf := bool(w_contact.get("low_confidence", w_contact.get("recovered_overlap", false)))
						var w_load := _tire_step_load(wi, w_low_conf)
						var w_loaded := bool(w_contact.get("hit", false)) and w_load > 0.0
						if not w_loaded:
							_substep_cached_valid[wi] = false
							_substep_cached_fz_n[wi] = 0.0
						var w_surf := str(w_contact.get("surface", "Unknown")) if w_loaded else ""
						var w_local: Dictionary = last_local_conditions[wi] if w_loaded else {}
						var w_has_puddle := w_loaded and float(w_local.get("puddle_depth_mm", 0.0)) > 0.001
						var w_has_snow := w_loaded and float(w_local.get("snow_patch_depth_mm", 0.0)) > 0.001
						var w_has_mud := w_loaded and (w_surf == "Gravel" or w_surf == "Dirt") and thermal_mud_factor[wi] > 0.0
						var w_puncture := float((thermal_model.tire_states[wi] as Dictionary).get("pressure_loss_fraction", 0.0)) if w_loaded else 0.0
						var w_normal: Vector3 = w_contact.get("normal", Vector3.UP) if w_loaded else Vector3.UP
						var w_press := (
							thermal_model.cached_pressure_kpa[wi]
							if thermal_model._resolved_configs_valid
							else float((thermal_model.tire_states[wi] as Dictionary).get("pressure_bar_gauge", 1.8)) * 100.0
						) if w_loaded else 0.0
						var w_spin_abs := absf(tire_belt_spins[wi] if carcass_windup_enabled else wheel_spins[wi])
						var reason := substep_orchestrator.inspect_wheel_cache_invalidation(
							wi, w_loaded, _substep_cached_valid[wi], _substep_cached_fz_n[wi],
							w_surf, w_has_puddle, w_has_snow, w_has_mud, w_puncture,
							w_load, w_normal, w_press, w_spin_abs, pred_speed,
						)
						if reason != SubstepOrchestrator.InvalidationReason.NONE and first_invalidation == SubstepOrchestrator.InvalidationReason.NONE:
							first_invalidation = reason
					if first_invalidation != SubstepOrchestrator.InvalidationReason.NONE:
						substep_orchestrator.record_invalidation(first_invalidation)
						run_tangential_step = true
						var early_dt := substep_orchestrator.trigger_early_eval(SubstepOrchestrator.ClockId.TIRE)
						if early_dt > 0.0:
							substep_dt_tire = early_dt
						substep_orchestrator.clear_pending_global_invalidations()
				else:
					substep_orchestrator.clear_pending_global_invalidations()
			else:
				substep_orchestrator.clear_pending_global_invalidations()
		if steering_rack_enabled:
			_step_steering_rack_1dof(h, float(inputs.get("steering", 0.0)), _last_front_road_torque_nm)
		var tire_reactions := _substep_tire_reactions
		var spin_damping := _substep_spin_damping
		var spin_stiffness := _substep_spin_stiffness
		var J_tang_hub := _substep_j_tang_hub
		var substep_lat_n := _substep_lat_n
		var substep_lon_n := _substep_lon_n
		var substep_cg_h := _substep_cg_h
		tire_reactions.fill(0.0)
		spin_damping.fill(0.0)
		spin_stiffness.fill(0.0)
		J_tang_hub.fill(0.0)
		substep_lat_n.fill(0.0)
		substep_lon_n.fill(0.0)
		substep_cg_h.fill(0.5)
		var front_road_torque_nm := 0.0
		var F_patch := Vector3.ZERO
		var T_patch := Vector3.ZERO
		var steering_input := float(inputs.get("steering", 0.0))
		var use_coupled_spins := wheel_tire_iterative_coupling_enabled and run_tangential_step
		if use_coupled_spins:
			_predict_coupled_tire_spins(
				substep_dt_tire, contacts, pred_V, pred_R, pred_up, pred_C, steering_input,
				brake_torques, background_water, thermal_snow, thermal_ground,
				thermal_ice, thermal_snow_cov, thermal_ice_cov, thermal_loose_gravel_cov, thermal_mud_factor,
			)
		var native_schedule_ok := (
			substep_orchestrator.native_schedule_eligible
			if use_orchestrator
			else (absf(h - 1.0 / 120.0) < 1e-8 and count == 1 and tire_stride == 1)
		)
		var native_base_ok := (
			native_wheels and not wheel_tire_iterative_coupling_enabled and unsprung_rig._rust_rig != null
			and instant_center_kinematics_enabled and elastokinematics_enabled
			and native_schedule_ok
			and _can_step_native(contacts, thermal_mud_factor)
		)
		var native := native_base_ok and (run_tangential_step or not use_orchestrator)
		var native_cached := false
		var dynamics := PackedFloat64Array()
		var batch_tires := not wheel_tire_iterative_coupling_enabled and (native or use_rust_tire_batch) and tire_model.begin_rust_batch()
		var has_native_method := batch_tires and tire_model._rust_solver.has_method(&"step_wheels_4")
		native = native and has_native_method
		var native_returned_empty := false
		if native:
			_prepare_wheel_chassis(h, substep_dt_tire)
			_wheel_geometry.resize(21)
			_wheel_params.resize(20)
			_wheel_geometry[0] = pred_V
			_wheel_geometry[1] = unsprung_rig.omega_pred
			_wheel_geometry[2] = pred_up
			_wheel_geometry[3] = pred_right_chassis
			_wheel_geometry[4] = pred_fwd_chassis
		elif use_orchestrator and native_base_ok and not run_tangential_step and tire_model._rust_solver != null and tire_model._rust_solver.has_method(&"step_wheels_4_cached"):
			if _wheel_cached_arms_axes.size() != 8:
				_wheel_cached_arms_axes.resize(8)
			if _wheel_cached_scalars.size() != 12:
				_wheel_cached_scalars.resize(12)
			var cardan_left := -1
			var cardan_imp := 0.0
			if powertrain_model.chassis_reaction_enabled and absf(powertrain_model.driveshaft_roll_torque_nm) > 1.0e-6:
				var dl := 2 if powertrain_model.front_torque_split < 0.5 else 0
				var trk := absf(wheel_positions_local[dl + 1].x - wheel_positions_local[dl].x)
				if trk > 0.2:
					cardan_left = dl
					cardan_imp = (powertrain_model.driveshaft_roll_torque_nm / trk) * h
			var cached_loaded_mask := 0
			var ic_hub_cached := suspension_model.ic_hub_forces_n
			for i in 4:
				var c_w: Dictionary = contacts[i]
				var c_low := bool(c_w.get("low_confidence", c_w.get("recovered_overlap", false)))
				var c_load := _tire_step_load(i, c_low)
				_tire_step_loads[i] = c_load
				var c_cardan := cardan_imp if i == cardan_left else (-cardan_imp if i == cardan_left + 1 else 0.0)
				if bool(c_w.get("hit", false)) and c_load > 0.0 and _substep_cached_valid[i] and _substep_cached_fz_n[i] > 1.0:
					cached_loaded_mask |= (1 << i)
					var l_scale := clampf(c_load / _substep_cached_fz_n[i], 0.0, 2.0)
					_substep_cached_load_scale[i] = l_scale
					var pt := unsprung_rig.contact_patch_position(i, c_w["position"])
					_wheel_cached_arms_axes[2 * i] = pt - pred_C
					_wheel_cached_arms_axes[2 * i + 1] = unsprung_rig.tick_e_wheel[i]
					_wheel_cached_scalars[3 * i] = l_scale
					_wheel_cached_scalars[3 * i + 1] = ic_hub_cached[i]
					_wheel_cached_scalars[3 * i + 2] = c_cardan
				else:
					_substep_cached_load_scale[i] = 0.0
					_wheel_cached_arms_axes[2 * i] = Vector3.ZERO
					_wheel_cached_arms_axes[2 * i + 1] = Vector3.ZERO
					_wheel_cached_scalars[3 * i] = 0.0
					_wheel_cached_scalars[3 * i + 1] = ic_hub_cached[i]
					_wheel_cached_scalars[3 * i + 2] = c_cardan
			if _rust_tire_cache_populated or cached_loaded_mask == 0:
				var cached_end := tire_model.finish_wheel_dynamics_cached(
					cached_loaded_mask, h, _wheel_cached_arms_axes, _wheel_cached_scalars, unsprung_rig._rust_rig,
				)
				if not cached_end.is_empty():
					native_cached = true
					native_wheel_steps += 1
					unsprung_rig._unpack_rust_end(cached_end)
		if batch_tires:
			# Gather solver inputs before any wheel changes its carcass reaction.
			var batch_started := Time.get_ticks_usec() if profile_start else 0
			for i in 4:
				var contact: Dictionary = contacts[i]
				var low_conf := bool(contact.get("low_confidence", contact.get("recovered_overlap", false)))
				tire_model._fast_recovery_low_conf[i] = low_conf
				var normal_load := _tire_step_load(i, low_conf)
				_tire_step_loads[i] = normal_load
				var loaded_contact := bool(contact.get("hit", false)) and normal_load > 0.0
				if loaded_contact:
					if not run_tangential_step and _substep_cached_valid[i] and _substep_cached_fz_n[i] > 1.0:
						continue
				elif not run_tangential_step or tire_model.is_wheel_unloaded_settled(i):
					continue
				var press := thermal_model.cached_pressure_kpa[i] if thermal_model._resolved_configs_valid else float(thermal_model.tire_states[i].get("pressure_bar_gauge", 1.8)) * 100.0
				var carc := thermal_model.cached_carcass_c[i] if thermal_model._resolved_configs_valid else float(thermal_model.tire_states[i].get("carcass_c", 25.0))
				var grip := thermal_model.cached_grip_factor[i] if thermal_model._resolved_configs_valid else thermal_model.tire_grip_factor(i)
				if not loaded_contact:
					tire_model.evaluate_fast_with_frame(
						i, Vector3.ZERO, Vector3.ZERO, false,
						0.0, "Gravel", 0.0, 0.0, wheel_spins[i], wheel_radii[i], 0.0,
						grip, press, substep_dt_tire, carc,
						0.0, 0.0, 30.0, "", 0.0, -1.0, -1.0, 0.0, 0.0, unsprung_rig.s_defl[i],
					)
					continue
				var point := unsprung_rig.contact_patch_position(i, contact["position"])
				var normal: Vector3 = contact["normal"]
				var kin := _tire_step_kinematics[i]
				if native:
					_wheel_geometry[5 + i * 3] = point - pred_C
					_wheel_geometry[6 + i * 3] = normal
					_wheel_geometry[7 + i * 3] = unsprung_rig.tick_e_wheel[i]
					var eject_cfg: Dictionary = thermal_model._axle_tire_config(i).get("ejection", {}).get(contact.surface, {})
					_wheel_geometry[17 + i] = (-pred_R.z).rotated(pred_up, _wheel_steer_angle(i, steering_input) + _effective_toe(i))
					_wheel_params[i * 5 + 1] = thermal_model.tire_states[i].get("pressure_loss_fraction", 0.0)
					_wheel_params[i * 5 + 2] = eject_cfg.get("max_loss", 0.0)
					_wheel_params[i * 5 + 3] = eject_cfg.get("half_speed_ms", 1.0)
					_wheel_params[i * 5 + 4] = tire_model.base_contact_patch_m[i]
					kin.camber = suspension_model.dynamic_camber(i)
					kin.wheel_camber = suspension_model.dynamic_wheel_camber(i)
				else:
					kin = _prepare_tire_kinematics(i, contact, point, point - pred_C, normal, pred_R, pred_up, steering_input)
				var spin := _coupled_eval_spins[i] if use_coupled_spins else (tire_belt_spins[i] if carcass_windup_enabled else wheel_spins[i])
				tire_model.evaluate_fast_with_frame(
					i, kin.forward, kin.right, true, normal_load, str(contact["surface"]),
					kin.longitudinal_speed, kin.lateral_speed, spin, wheel_radii[i],
					kin.camber, grip, press, substep_dt_tire, carc,
					background_water[i], thermal_snow[i], thermal_ground[i], str(contact.get("winter_layer_id", "")),
					thermal_ice[i], thermal_snow_cov[i], thermal_ice_cov[i], thermal_loose_gravel_cov[i], thermal_mud_factor[i], unsprung_rig.s_defl[i],
				)
			if native:
				dynamics = tire_model.finish_wheel_dynamics(_wheel_geometry, _wheel_params, unsprung_rig._rust_rig, _wheel_chassis)
				native_returned_empty = dynamics.is_empty()
				native = not native_returned_empty
				batch_tires = native
				if native:
					native_wheel_steps += 1
					_rust_tire_cache_populated = true
					_publish_wheel_geometry(dynamics)
			else:
				tire_model.finish_rust_batch()
			if profile_start:
				profile_batch_us += Time.get_ticks_usec() - batch_started
				if tire_model._batch_active_mask != 0:
					profile_batch_calls += 1
		if audit_substep_metrics:
			if native or native_cached:
				substep_audit["native_substeps"] = int(substep_audit["native_substeps"]) + 1
			else:
				substep_audit["non_native_substeps"] = int(substep_audit["non_native_substeps"]) + 1
				_record_native_fallback_reason(_classify_native_fallback_reason(
					h, count, tire_stride, contacts, thermal_mud_factor,
					batch_tires, has_native_method, native_returned_empty, use_orchestrator,
				))
		for i in 4:
			var contact: Dictionary = contacts[i]
			var low_conf := bool(contact.get("low_confidence", contact.get("recovered_overlap", false)))
			if not batch_tires:
				tire_model._fast_recovery_low_conf[i] = low_conf
			var normal_load := _tire_step_loads[i] if (batch_tires or native_cached) else _tire_step_load(i, low_conf)
			effective_load_impulses[i] += normal_load * h
			if not bool(contact.get("hit", false)) or normal_load <= 0.0:
				_substep_cached_valid[i] = false
				_substep_cached_fz_n[i] = 0.0
				_substep_cached_load_scale[i] = 0.0
				if use_orchestrator and substep_orchestrator.tire_cache_enabled:
					substep_orchestrator.commit_wheel_cache_state(i, false, "", false, false, false, 0.0)
				if run_tangential_step:
					if audit_substep_metrics and not tire_model.is_wheel_unloaded_settled(i):
						substep_audit["tire_wheel_unloaded_eval_calls"][i] = int(substep_audit["tire_wheel_unloaded_eval_calls"][i]) + 1
					if batch_tires or tire_model.is_wheel_unloaded_settled(i):
						wheel_slips[i] = Vector2.ZERO
					else:
						var free_grip := thermal_model.cached_grip_factor[i] if thermal_model._resolved_configs_valid else thermal_model.tire_grip_factor(i)
						var free_press := thermal_model.cached_pressure_kpa[i] if thermal_model._resolved_configs_valid else float(thermal_model.tire_states[i].get("pressure_bar_gauge", 1.8)) * 100.0
						var free_carc := thermal_model.cached_carcass_c[i] if thermal_model._resolved_configs_valid else float(thermal_model.tire_states[i].get("carcass_c", 25.0))
						var profile_air_start := Time.get_ticks_usec() if profile_start else 0
						var free_out := tire_model.evaluate_fast_with_frame(
							i, Vector3.ZERO, Vector3.ZERO, false,
							0.0, "Gravel", 0.0, 0.0, wheel_spins[i], wheel_radii[i], 0.0,
							free_grip, free_press, substep_dt_tire, free_carc,
							0.0, 0.0, 30.0, "", 0.0, -1.0, -1.0, 0.0, 0.0, unsprung_rig.s_defl[i],
						)
						if free_out.size() >= 43:
							wheel_slips[i] = Vector2(free_out[8], free_out[9])
						else:
							tire_model.states[i]["recovery_low_confidence"] = low_conf
							var free_result := tire_model.evaluate(
								i, 0.0, "Gravel", 0.0, 0.0, wheel_spins[i], wheel_radii[i], 0.0,
								free_grip, free_press, substep_dt_tire, free_carc,
							0.0, 0.0, 30.0, "", 0.0, -1.0, -1.0, 0.0, 0.0, unsprung_rig.s_defl[i],
							)
							wheel_slips[i] = Vector2(
								float(free_result.get("slip_ratio", 0.0)),
								float(free_result.get("slip_angle_rad", 0.0)),
							)
						if profile_start:
							var elapsed_us := Time.get_ticks_usec() - profile_air_start
							profile_solver_us += elapsed_us
							profile_air_solver_us += elapsed_us
				tire_powers[i] = 0.0
				ejection_powers[i] = 0.0
				thermal_speeds[i] = pred_speed
				thermal_slip_speeds[i] = 0.0
				thermal_surfaces[i] = "Gravel"
				thermal_vx[i] = 0.0
				thermal_fy[i] = 0.0
				continue
			var normal: Vector3 = contact["normal"]
			if native:
				if audit_substep_metrics:
					substep_audit["tire_wheel_eval_calls"][i] = int(substep_audit["tire_wheel_eval_calls"][i]) + 1
					substep_audit["tire_wheel_integrated_s"][i] = float(substep_audit["tire_wheel_integrated_s"][i]) + substep_dt_tire
				var k := 172 + i * 14
				J_tang_hub[i] = dynamics[k]
				substep_lat_n[i] = dynamics[k + 1]
				substep_lon_n[i] = dynamics[k + 2]
				substep_cg_h[i] = dynamics[k + 3]
				tire_reactions[i] = dynamics[k + 4]
				spin_damping[i] = dynamics[k + 5]
				var k_tors_native := dynamics[k + 5] / maxf(h, 1.0e-9)
				spin_stiffness[i] = k_tors_native
				thermal_speeds[i] = dynamics[k + 6]
				thermal_slip_speeds[i] = dynamics[k + 7]
				thermal_vx[i] = dynamics[k + 8]
				thermal_fy[i] = dynamics[k + 9]
				_wheel_contact_time[i] += dynamics[k + 12]
				if i < 2:
					front_road_torque_nm += dynamics[k + 13]
				wheel_slips[i] = Vector2(dynamics[i * 43 + 8], dynamics[i * 43 + 9])
				thermal_surfaces[i] = contact.surface
				thermal_cambers[i] = _tire_step_kinematics[i].wheel_camber
				last_local_conditions[i]["puddle_support"] = 1.0
				last_local_conditions[i]["puddle_drag_n"] = 0.0
				last_local_conditions[i]["mud_drag_n"] = 0.0
				if use_orchestrator and substep_orchestrator.tire_cache_enabled:
					var inv_h_nat := 1.0 / maxf(h, 1.0e-9)
					# Replicar cached_force y cached_sat de wheel_dynamics.rs con
					# la geometría previa al cierre, por si el siguiente paso
					# reutiliza en GDScript. La carga se escala solo al consumir.
					var heading := _wheel_geometry[17 + i]
					var fwd := (heading - normal * heading.dot(normal)).normalized()
					if fwd == Vector3.ZERO:
						fwd = _wheel_geometry[4]
					var lateral := fwd.cross(normal).normalized()
					var flat := -clampf(dynamics[k + 8], -1.0, 1.0) * normal_load * 0.045 * _wheel_params[5 * i + 1]
					_substep_cached_tire_force[i] = fwd * (dynamics[43 * i] + flat) + lateral * dynamics[43 * i + 2]
					_substep_cached_sat_torque[i] = normal * dynamics[k + 13]
					_substep_cached_valid[i] = true
					_substep_cached_fz_n[i] = normal_load
					_substep_cached_mz_nm[i] = dynamics[k + 13]
					_substep_cached_raw_tire_torque[i] = dynamics[k + 4]
					_substep_cached_spin_damp[i] = dynamics[k + 5]
					_substep_cached_spin_stiff[i] = k_tors_native
					_substep_cached_tire_power[i] = dynamics[k + 10] * inv_h_nat
					_substep_cached_ejection_power[i] = dynamics[k + 11] * inv_h_nat
					_substep_cached_lat_n[i] = dynamics[k + 1]
					_substep_cached_lon_n[i] = dynamics[k + 2]
					_substep_cached_load_scale[i] = 1.0
					_substep_cached_thermal_speed[i] = dynamics[k + 6]
					_substep_cached_thermal_camber[i] = _tire_step_kinematics[i].wheel_camber
					_substep_cached_thermal_slip_speed[i] = dynamics[k + 7]
					_substep_cached_thermal_surface[i] = str(contact.surface)
					_substep_cached_thermal_vx[i] = dynamics[k + 8]
					_substep_cached_thermal_fy[i] = dynamics[k + 9]
					var press_commit := (
						thermal_model.cached_pressure_kpa[i]
						if thermal_model._resolved_configs_valid
						else float((thermal_model.tire_states[i] as Dictionary).get("pressure_bar_gauge", 1.8)) * 100.0
					)
					substep_orchestrator.commit_wheel_cache_state(
						i, true, str(contact.surface), false, false, false,
						float((thermal_model.tire_states[i] as Dictionary).get("pressure_loss_fraction", 0.0)),
						normal, press_commit, absf(tire_belt_spins[i] if carcass_windup_enabled else wheel_spins[i]),
					)
				continue
			if native_cached:
				if audit_substep_metrics:
					substep_audit["tire_wheel_cached_calls"][i] = int(substep_audit["tire_wheel_cached_calls"][i]) + 1
				var load_scale := _substep_cached_load_scale[i]
				_accumulate_thermal_contact(i, normal_load, h)
				if i < 2:
					front_road_torque_nm += _substep_cached_mz_nm[i] * load_scale
				substep_lat_n[i] = _substep_cached_lat_n[i] * load_scale
				substep_lon_n[i] = _substep_cached_lon_n[i] * load_scale
				tire_powers[i] = _substep_cached_tire_power[i] * load_scale
				ejection_powers[i] = _substep_cached_ejection_power[i] * load_scale
				spin_damping[i] = _substep_cached_spin_damp[i] * load_scale
				spin_stiffness[i] = _substep_cached_spin_stiff[i] * load_scale
				tire_reactions[i] = _substep_cached_raw_tire_torque[i] * load_scale
				thermal_speeds[i] = _substep_cached_thermal_speed[i]
				thermal_cambers[i] = _substep_cached_thermal_camber[i]
				thermal_slip_speeds[i] = _substep_cached_thermal_slip_speed[i]
				thermal_surfaces[i] = _substep_cached_thermal_surface[i]
				thermal_vx[i] = _substep_cached_thermal_vx[i]
				thermal_fy[i] = _substep_cached_thermal_fy[i] * load_scale
				continue
			var eval_wheel_full := run_tangential_step or (not _substep_cached_valid[i]) or _substep_cached_fz_n[i] <= 1.0
			var point := _tire_step_kinematics[i].point if batch_tires and eval_wheel_full else unsprung_rig.contact_patch_position(i, contact["position"])
			var r_patch := point - pred_C
			var raw_tire_state: Dictionary = thermal_model.tire_states[i]
			if not eval_wheel_full:
				if audit_substep_metrics:
					substep_audit["tire_wheel_cached_calls"][i] = int(substep_audit["tire_wheel_cached_calls"][i]) + 1
				var load_scale := clampf(normal_load / _substep_cached_fz_n[i], 0.0, 2.0)
				_accumulate_thermal_contact(i, normal_load, h)
				_substep_cached_load_scale[i] = load_scale
				var tire_force := _substep_cached_tire_force[i] * load_scale
				var sat_torque := _substep_cached_sat_torque[i] * load_scale
				var rim_def := float(raw_tire_state.get("rim_deformation", 0.0))
				var vib := Vector3.ZERO
				if i < 2:
					front_road_torque_nm += _substep_cached_mz_nm[i] * load_scale
				if rim_def > 0.0001:
					var spin := wheel_spins[i]
					var phase := wheel_rotation_angles[i] + spin * h * 0.5
					if i < 2:
						front_road_torque_nm += _rim_shimmy_torque(i, rim_def, spin, phase, normal_load)
					var lat_axis := pred_right_chassis.slide(normal)
					lat_axis = lat_axis.normalized() if lat_axis.length_squared() > 1e-6 else pred_right_chassis
					vib = _rim_vibration_force(rim_def, spin, phase, normal_load, normal, lat_axis)
				F_patch += tire_force + vib
				T_patch += r_patch.cross(tire_force + vib) + sat_torque
				J_tang_hub[i] = (tire_force + vib).dot(unsprung_rig.tick_e_wheel[i]) * h
				substep_lat_n[i] = _substep_cached_lat_n[i] * load_scale
				substep_lon_n[i] = _substep_cached_lon_n[i] * load_scale
				substep_cg_h[i] = clampf(-r_patch.dot(pred_up), 0.15, 1.5)
				tire_powers[i] = _substep_cached_tire_power[i] * load_scale
				ejection_powers[i] = _substep_cached_ejection_power[i] * load_scale
				spin_damping[i] = _substep_cached_spin_damp[i] * load_scale
				spin_stiffness[i] = _substep_cached_spin_stiff[i] * load_scale
				tire_reactions[i] = _substep_cached_raw_tire_torque[i] * load_scale
				thermal_speeds[i] = _substep_cached_thermal_speed[i]
				thermal_cambers[i] = _substep_cached_thermal_camber[i]
				thermal_slip_speeds[i] = _substep_cached_thermal_slip_speed[i]
				thermal_surfaces[i] = _substep_cached_thermal_surface[i]
				thermal_vx[i] = _substep_cached_thermal_vx[i]
				thermal_fy[i] = _substep_cached_thermal_fy[i] * load_scale
				continue
			var kinematics := _tire_step_kinematics[i] if batch_tires else _prepare_tire_kinematics(
				i, contact, point, r_patch, normal, pred_R, pred_up, steering_input,
			)
			if audit_substep_metrics:
				substep_audit["tire_wheel_eval_calls"][i] = int(substep_audit["tire_wheel_eval_calls"][i]) + 1
				substep_audit["tire_wheel_integrated_s"][i] = float(substep_audit["tire_wheel_integrated_s"][i]) + substep_dt_tire
			var point_velocity := kinematics.point_velocity
			var forward := kinematics.forward
			var right := kinematics.right
			var camber := kinematics.camber
			var wheel_camber := kinematics.wheel_camber
			var longitudinal_speed := kinematics.longitudinal_speed
			var lateral_speed := kinematics.lateral_speed
			var contact_spin := _coupled_eval_spins[i] if use_coupled_spins else (tire_belt_spins[i] if carcass_windup_enabled else wheel_spins[i])
			var surf_i := str(contact["surface"])
			var profile_loaded_start := Time.get_ticks_usec() if profile_start else 0
			var fast_out: PackedFloat64Array
			var output_base := 0
			if use_coupled_spins:
				var prev_rust_commit := tire_model.use_rust_backend
				tire_model.use_rust_backend = false
				var press_c := thermal_model.cached_pressure_kpa[i] if thermal_model._resolved_configs_valid else float(raw_tire_state.get("pressure_bar_gauge", 1.8)) * 100.0
				var carc_c := thermal_model.cached_carcass_c[i] if thermal_model._resolved_configs_valid else float(raw_tire_state.get("carcass_c", 25.0))
				var grip_c := thermal_model.cached_grip_factor[i] if thermal_model._resolved_configs_valid else thermal_model.tire_grip_factor(i)
				fast_out = tire_model.evaluate_fast_with_frame(
					i, forward, right, true, normal_load, surf_i,
					longitudinal_speed, lateral_speed, contact_spin, wheel_radii[i],
					camber, grip_c, press_c, substep_dt_tire, carc_c,
					background_water[i], thermal_snow[i], thermal_ground[i], str(contact.get("winter_layer_id", "")),
					thermal_ice[i], thermal_snow_cov[i], thermal_ice_cov[i], thermal_loose_gravel_cov[i], thermal_mud_factor[i], unsprung_rig.s_defl[i],
				)
				tire_model.use_rust_backend = prev_rust_commit
			elif batch_tires:
				fast_out = tire_model._last_rust_out[i]
				output_base = tire_model._rust_out_base[i]
			else:
				var press_i := thermal_model.cached_pressure_kpa[i] if thermal_model._resolved_configs_valid else float(raw_tire_state.get("pressure_bar_gauge", 1.8)) * 100.0
				var carc_i := thermal_model.cached_carcass_c[i] if thermal_model._resolved_configs_valid else float(raw_tire_state.get("carcass_c", 25.0))
				var grip_i := thermal_model.cached_grip_factor[i] if thermal_model._resolved_configs_valid else thermal_model.tire_grip_factor(i)
				fast_out = tire_model.evaluate_fast_with_frame(
					i,
					forward,
					right,
					true,
					normal_load,
					surf_i,
					longitudinal_speed,
					lateral_speed,
					contact_spin,
					wheel_radii[i],
					camber,
					grip_i,
					press_i,
					substep_dt_tire,
					carc_i,
					background_water[i],
					thermal_snow[i],
					thermal_ground[i],
					str(contact.get("winter_layer_id", "")),
					thermal_ice[i],
					thermal_snow_cov[i],
					thermal_ice_cov[i],
					thermal_loose_gravel_cov[i],
					thermal_mud_factor[i],
					unsprung_rig.s_defl[i],
				)
			var fx := 0.0
			var fy := 0.0
			var mz := 0.0
			var rolling_f := 0.0
			var fric_power := 0.0
			var eff_radius := wheel_radii[i]
			var slip_r := 0.0
			var slip_a := 0.0
			var wf_bg_val := 1.0
			var util_val := 0.0
			var relax_val := 0.25
			if fast_out.size() >= output_base + TireModel.RUST_OUTPUT_STRIDE:
				fx = fast_out[output_base + 0]
				rolling_f = fast_out[output_base + 1]
				fy = fast_out[output_base + 2]
				mz = fast_out[output_base + 3]
				fric_power = fast_out[output_base + 4]
				eff_radius = fast_out[output_base + 6]
				slip_r = fast_out[output_base + 8]
				slip_a = fast_out[output_base + 9]
				util_val = fast_out[output_base + 12]
				relax_val = fast_out[output_base + 27]
				wf_bg_val = fast_out[output_base + 29]
			else:
				tire_model.states[i]["recovery_low_confidence"] = low_conf
				tire_model.rotate_patch_frame(i, forward, right)
				var tire_result := _solve_contact_wheel(
					i,
					substep_dt_tire,
					normal_load,
					surf_i,
					longitudinal_speed,
					lateral_speed,
					contact_spin,
					camber,
					thermal_model.cached_pressure_kpa[i] if thermal_model._resolved_configs_valid else float(raw_tire_state.get("pressure_bar_gauge", 1.8)) * 100.0,
					thermal_model.cached_carcass_c[i] if thermal_model._resolved_configs_valid else float(raw_tire_state.get("carcass_c", 25.0)),
					background_water[i],
					thermal_snow[i],
					thermal_ground[i],
					str(contact.get("winter_layer_id", "")),
					thermal_ice[i],
					thermal_snow_cov[i],
					thermal_ice_cov[i],
					thermal_loose_gravel_cov[i],
					thermal_mud_factor[i],
				)
				fx = float(tire_result.get("longitudinal_force_n", 0.0))
				rolling_f = float(tire_result.get("rolling_force_n", 0.0))
				fy = float(tire_result.get("lateral_force_n", 0.0))
				mz = float(tire_result.get("aligning_torque_nm", 0.0))
				fric_power = float(tire_result.get("friction_power_w", 0.0))
				eff_radius = float(tire_result.get("effective_radius_m", wheel_radii[i]))
				slip_r = float(tire_result.get("slip_ratio", 0.0))
				slip_a = float(tire_result.get("slip_angle_rad", 0.0))
				util_val = float(tire_model.states[i].get("combined_utilization", 0.0))
				relax_val = float(tire_model.states[i].get("relaxation_length_m", 0.25))
				wf_bg_val = float(tire_model.states[i].get("compound_water_factor", 1.0))
			if profile_start:
				profile_solver_us += Time.get_ticks_usec() - profile_loaded_start
			var flat_drag := -clampf(longitudinal_speed, -1.0, 1.0) * normal_load * 0.045 * float(raw_tire_state.get("pressure_loss_fraction", 0.0))
			var puddle_depth_here: float = float(last_local_conditions[i].get("puddle_depth_mm", 0.0))
			var snow_patch_depth_here: float = float(last_local_conditions[i].get("snow_patch_depth_mm", 0.0))
			var mud_factor_here: float = thermal_mud_factor[i] if (surf_i == "Gravel" or surf_i == "Dirt") else 0.0
			var mud_drag_n := 0.0
			var eff_sup_x: float = 1.0
			var eff_sup_y: float = 1.0
			var drag_n: float = 0.0
			var steering_pull_mag: float = 0.0
			var hydro_wheel_torque_mag: float = 0.0
			if puddle_depth_here > 0.001 or snow_patch_depth_here > 0.001 or mud_factor_here > 0.0:
				var point_surf_speed: float = point_velocity.slide(normal).length()
				if point_surf_speed > 0.001:
					if puddle_depth_here > 0.001:
						var pres: PackedFloat32Array = PuddleModel.contact_response_packed(
							puddle_depth_here,
							point_surf_speed,
							float(tire_model.wheel_compounds[i].get("water_evacuation_reference_speed_m_s", 16.0)),
							normal_load,
							wheel_widths[i],
							float(last_local_conditions[i].get("puddle_drag", 0.0)),
							float(last_local_conditions[i].get("puddle_depth_rate", 0.0)),
							wheel_radii[i]
						)
						var wf_bg := maxf(wf_bg_val, 0.05)
						eff_sup_x = minf(wf_bg, pres[1]) / wf_bg
						eff_sup_y = minf(wf_bg, pres[2]) / wf_bg
						drag_n = pres[3]
						hydro_wheel_torque_mag = pres[6]
						steering_pull_mag = pres[7]
					if snow_patch_depth_here > 0.001:
						var sres: PackedFloat32Array = PuddleModel.snow_contact_response_packed(
							snow_patch_depth_here,
							point_surf_speed,
							normal_load,
							wheel_widths[i],
							float(last_local_conditions[i].get("snow_patch_drag", 1.0)),
							float(last_local_conditions[i].get("snow_patch_depth_rate", 0.0)),
							wheel_radii[i]
						)
						eff_sup_x *= sres[1]
						eff_sup_y *= sres[2]
						drag_n += sres[3]
						hydro_wheel_torque_mag += sres[6]
						steering_pull_mag += sres[7]
					if mud_factor_here > 0.0:
						mud_drag_n = mud_plowing_force_n(mud_factor_here, normal_load, point_surf_speed)
						drag_n += mud_drag_n
						hydro_wheel_torque_mag += mud_drag_n * 0.82 * wheel_radii[i]
						steering_pull_mag += mud_drag_n * 0.055
			last_local_conditions[i]["puddle_support"] = minf(eff_sup_x, eff_sup_y)
			last_local_conditions[i]["puddle_drag_n"] = drag_n
			last_local_conditions[i]["mud_drag_n"] = mud_drag_n
			var thermal_slip := contact_spin * eff_radius - longitudinal_speed
			var eject := VehicleThermalModel.ejection_fraction(thermal_model._axle_tire_config(i), str(contact["surface"]), thermal_slip)
			ejection_powers[i] = eject * eff_sup_x * VehicleThermalModel.longitudinal_dissipation(
				fric_power, rolling_f * longitudinal_speed, (fx + rolling_f) * thermal_slip, -fy * lateral_speed)
			fx *= eff_sup_x
			fy *= eff_sup_y
			mz *= eff_sup_y
			if i < 2:
				var puddle_pull := 0.0
				if drag_n > 0.0:
					var steer_sign := -1.0 if i == 0 else 1.0
					puddle_pull = steering_pull_mag * steer_sign
					mz += puddle_pull
				front_road_torque_nm += mz
			var tire_force := forward * (fx + flat_drag) + right * fy
			tire_force -= point_velocity.slide(normal).normalized() * drag_n
			var sat_torque := normal * mz
			var vib := Vector3.ZERO
			if normal_load > 0.0:
				var rim_def := float(raw_tire_state.get("rim_deformation", 0.0))
				if rim_def > 0.0001:
					var spin := wheel_spins[i]
					var phase := wheel_rotation_angles[i] + spin * h * 0.5
					if i < 2:
						front_road_torque_nm += _rim_shimmy_torque(i, rim_def, spin, phase, normal_load)
					vib = _rim_vibration_force(rim_def, spin, phase, normal_load, normal, right)
				F_patch += tire_force + vib
				T_patch += r_patch.cross(tire_force + vib) + sat_torque
				J_tang_hub[i] = (tire_force + vib).dot(unsprung_rig.tick_e_wheel[i]) * h
				substep_lat_n[i] = tire_force.dot(pred_right_chassis)
				substep_lon_n[i] = tire_force.dot(pred_fwd_chassis)
				substep_cg_h[i] = clampf(-r_patch.dot(pred_up), 0.15, 1.5)
			wheel_slips[i] = Vector2(slip_r, slip_a)
			_accumulate_thermal_contact(i, normal_load, h)
			tire_powers[i] = fric_power * eff_sup_x
			var hydro_wheel_torque: float = hydro_wheel_torque_mag * signf(longitudinal_speed)
			var raw_tire_torque := (fx + rolling_f) * eff_radius + hydro_wheel_torque
			# Amortiguamiento implícito de spin compatible con el estado brush (patch_pos.x):
			# dT/domega en un subpaso h es h * k_x * R_eff^2 * (1 - util)^2, sin falsear la inercia
			# del tren motriz ni ahogar el slip_ratio al acelerar.
			var util := clampf(util_val, 0.0, 1.0)
			var relax_m := maxf(relax_val, 0.05)
			var k_patch_x := (normal_load / relax_m) * (1.0 - util) * (1.0 - util)
			var k_tors_i := k_patch_x * eff_radius * eff_radius
			var c_spin_i := h * k_tors_i
			spin_stiffness[i] = k_tors_i
			spin_damping[i] = c_spin_i
			var should_cache_tire := (
				substep_orchestrator.tire_cache_enabled
				if use_orchestrator
				else (count > 1 and tire_stride > 1)
			)
			var pt_speed_i := point_velocity.length()
			if should_cache_tire:
				_rust_tire_cache_populated = false
				_substep_cached_valid[i] = true
				_substep_cached_fz_n[i] = normal_load
				_substep_cached_tire_force[i] = tire_force
				_substep_cached_sat_torque[i] = sat_torque
				_substep_cached_mz_nm[i] = mz
				_substep_cached_raw_tire_torque[i] = raw_tire_torque
				_substep_cached_spin_damp[i] = c_spin_i
				_substep_cached_spin_stiff[i] = k_tors_i
				_substep_cached_tire_power[i] = tire_powers[i]
				_substep_cached_ejection_power[i] = ejection_powers[i]
				_substep_cached_lat_n[i] = substep_lat_n[i]
				_substep_cached_lon_n[i] = substep_lon_n[i]
				_substep_cached_load_scale[i] = 1.0
				_substep_cached_thermal_speed[i] = pt_speed_i
				_substep_cached_thermal_camber[i] = wheel_camber
				_substep_cached_thermal_slip_speed[i] = thermal_slip
				_substep_cached_thermal_surface[i] = surf_i
				_substep_cached_thermal_vx[i] = longitudinal_speed
				_substep_cached_thermal_fy[i] = fy
				if use_orchestrator:
					var press_commit_gd := (
						thermal_model.cached_pressure_kpa[i]
						if thermal_model._resolved_configs_valid
						else float(raw_tire_state.get("pressure_bar_gauge", 1.8)) * 100.0
					)
					substep_orchestrator.commit_wheel_cache_state(
						i,
						true,
						surf_i,
						puddle_depth_here > 0.001,
						snow_patch_depth_here > 0.001,
						mud_factor_here > 0.0,
						float(raw_tire_state.get("pressure_loss_fraction", 0.0)),
						normal,
						press_commit_gd,
						absf(tire_belt_spins[i] if carcass_windup_enabled else wheel_spins[i]),
					)
			tire_reactions[i] = raw_tire_torque
			thermal_speeds[i] = pt_speed_i
			thermal_cambers[i] = wheel_camber
			thermal_slip_speeds[i] = thermal_slip
			thermal_surfaces[i] = surf_i
			thermal_vx[i] = longitudinal_speed
			thermal_fy[i] = fy
		_last_front_road_torque_nm = front_road_torque_nm
		if instant_center_kinematics_enabled:
			if run_tangential_step and not native:
				suspension_model.evaluate_instant_center_jacking(
					substep_lat_n,
					substep_lon_n,
					unsprung_rig.q,
					wheel_positions_local,
					substep_cg_h,
				)
			var ic_hub := suspension_model.ic_hub_forces_n
			var ic_geo := suspension_model.ic_geo_transfer_n
			var ic_rc := suspension_model.ic_rc_heights_m
			for i in 4:
				var ic_scale := 1.0 if run_tangential_step else _substep_cached_load_scale[i]
				var q_kin := ic_hub[i] * ic_scale
				J_tang_hub[i] += q_kin * h
				acc_kin_jacking_imp[i] += q_kin * h
				acc_geo_transfer_imp[i] += ic_geo[i] * ic_scale * h
				acc_rc_heights[i] += ic_rc[i] * h
		if not native and not native_cached:
			if elastokinematics_enabled:
				if run_tangential_step:
					suspension_model.step_elastokinematics(substep_dt_tire, substep_lat_n, substep_lon_n)
			else:
				suspension_model.clear_compliance_state()
			if powertrain_model.chassis_reaction_enabled and absf(powertrain_model.driveshaft_roll_torque_nm) > 1.0e-6:
				# Cierre de 3.ª ley de Newton para el par de cardán: par interno
				# entre chasis y eje motriz vía impulsos generalizados en J_tang_hub
				# (par externo neto sobre el vehículo = 0).
				var ds_left := 2 if powertrain_model.front_torque_split < 0.5 else 0
				var ds_right := ds_left + 1
				var ds_track := absf(wheel_positions_local[ds_right].x - wheel_positions_local[ds_left].x)
				if ds_track > 0.2:
					var ds_couple_imp := (powertrain_model.driveshaft_roll_torque_nm / ds_track) * h
					J_tang_hub[ds_left] += ds_couple_imp
					J_tang_hub[ds_right] -= ds_couple_imp
			unsprung_rig.step_substep_tangential_and_end(
				h,
				F_patch * h,
				T_patch * h,
				J_tang_hub[0],
				J_tang_hub[1],
				J_tang_hub[2],
				J_tang_hub[3],
			)
		var brake_work: Array = [0.0, 0.0, 0.0, 0.0]
		var pt_orch_hits := substep_orchestrator.clock_hits(SubstepOrchestrator.ClockId.POWERTRAIN) if use_orchestrator else 0
		var pt_step_dt := substep_orchestrator.clock_dt(SubstepOrchestrator.ClockId.POWERTRAIN) if (use_orchestrator and pt_orch_hits > 0) else h_pt
		var pt_step_count := pt_orch_hits if (use_orchestrator and pt_orch_hits > 0) else pt_substeps
		var run_pt_direct := (
			(pt_orch_hits > 0 and _powertrain_step_samples == 0)
			if use_orchestrator
			else (pt_substeps > 1 or pt_stride <= 1)
		)
		if run_pt_direct:
			var curr_chassis_omega_local := unsprung_rig.R_pred.transposed() * unsprung_rig.omega_pred
			var start_chassis_omega_local := (
				_prev_pt_chassis_omega_local
				if _prev_pt_chassis_omega_valid
				else curr_chassis_omega_local
			)
			# Fase 2C: en el orquestador, el estabilizador de rigidez implícita
			# c_spin = h_pt * K_tors se escala con el intervalo real del tren motriz
			# (idéntico bit a bit a spin_damping cuando h_pt == h en 120/120/120 Hz).
			var pt_damping_arg := spin_damping
			if use_orchestrator and absf(pt_step_dt - h) > 1.0e-12:
				for i in 4:
					_pt_step_spin_damping[i] = pt_step_dt * spin_stiffness[i]
				pt_damping_arg = _pt_step_spin_damping
			for _pt_i in pt_step_count:
				var frac := float(_pt_i + 1) / float(pt_step_count)
				var interp_chassis_omega := start_chassis_omega_local.lerp(curr_chassis_omega_local, frac)
				_prepare_powertrain(pt_step_dt, inputs)
				var rotation := _solve_wheel_rotation(
					pt_step_dt,
					tire_reactions,
					brake_torques,
					pt_damping_arg,
					interp_chassis_omega,
				)
				if audit_substep_metrics:
					substep_audit["powertrain_calls"] = int(substep_audit["powertrain_calls"]) + 1
					substep_audit["powertrain_integrated_s"] = float(substep_audit["powertrain_integrated_s"]) + pt_step_dt
				var engine_overrev_dmg := float(rotation.get("engine_overrev_damage", 0.0))
				if engine_overrev_dmg > 0.0:
					thermal_model.apply_damage(0.0, engine_overrev_dmg)
				_engine_thermal_peak_rpm = maxf(_engine_thermal_peak_rpm, powertrain_model.engine_rpm)
				var step_bw: Array = rotation.brake_work_j
				for i in 4:
					brake_work[i] = float(brake_work[i]) + float(step_bw[i])
			_prev_pt_chassis_omega_local = curr_chassis_omega_local
			_prev_pt_chassis_omega_valid = true
		else:
			if use_orchestrator:
				for i in 4:
					_powertrain_tire_acc[i] += tire_reactions[i] * h
					_powertrain_brake_acc[i] += brake_torques[i] * h
					_powertrain_spin_stiff_acc[i] += spin_stiffness[i] * h
				_powertrain_acc_time_s += h
				_powertrain_step_samples += 1
				if pt_orch_hits > 0:
					var inv_pt_time := 1.0 / maxf(_powertrain_acc_time_s, 1.0e-9)
					for i in 4:
						_pt_avg_tire_reactions[i] = _powertrain_tire_acc[i] * inv_pt_time
						_pt_avg_brake_torques[i] = _powertrain_brake_acc[i] * inv_pt_time
						_pt_step_spin_damping[i] = pt_step_dt * (_powertrain_spin_stiff_acc[i] * inv_pt_time)
					_powertrain_tire_acc.fill(0.0)
					_powertrain_brake_acc.fill(0.0)
					_powertrain_spin_stiff_acc.fill(0.0)
					_powertrain_acc_time_s = 0.0
					_powertrain_step_samples = 0
					_prepare_powertrain(pt_step_dt, inputs)
					var chassis_omega_local := unsprung_rig.R_pred.transposed() * unsprung_rig.omega_pred
					var rotation := _solve_wheel_rotation(
						pt_step_dt,
						_pt_avg_tire_reactions,
						_pt_avg_brake_torques,
						_pt_step_spin_damping,
						chassis_omega_local,
					)
					if audit_substep_metrics:
						substep_audit["powertrain_calls"] = int(substep_audit["powertrain_calls"]) + 1
						substep_audit["powertrain_integrated_s"] = float(substep_audit["powertrain_integrated_s"]) + pt_step_dt
					_prev_pt_chassis_omega_local = chassis_omega_local
					_prev_pt_chassis_omega_valid = true
					var engine_overrev_dmg := float(rotation.get("engine_overrev_damage", 0.0))
					if engine_overrev_dmg > 0.0:
						thermal_model.apply_damage(0.0, engine_overrev_dmg)
					_engine_thermal_peak_rpm = maxf(_engine_thermal_peak_rpm, powertrain_model.engine_rpm)
					brake_work = rotation.brake_work_j
			else:
				for i in 4:
					_powertrain_tire_acc[i] += tire_reactions[i]
					_powertrain_brake_acc[i] += brake_torques[i]
					_powertrain_spin_damp_acc[i] += spin_damping[i]
				_powertrain_step_samples += 1
				if _powertrain_step_samples >= pt_stride:
					var inv_pt_samples := 1.0 / float(_powertrain_step_samples)
					var pt_tire_reactions: Array[float] = [
						_powertrain_tire_acc[0] * inv_pt_samples,
						_powertrain_tire_acc[1] * inv_pt_samples,
						_powertrain_tire_acc[2] * inv_pt_samples,
						_powertrain_tire_acc[3] * inv_pt_samples,
					]
					var pt_brake_torques: Array[float] = [
						_powertrain_brake_acc[0] * inv_pt_samples,
						_powertrain_brake_acc[1] * inv_pt_samples,
						_powertrain_brake_acc[2] * inv_pt_samples,
						_powertrain_brake_acc[3] * inv_pt_samples,
					]
					var pt_spin_damping: Array[float] = [
						_powertrain_spin_damp_acc[0] * inv_pt_samples,
						_powertrain_spin_damp_acc[1] * inv_pt_samples,
						_powertrain_spin_damp_acc[2] * inv_pt_samples,
						_powertrain_spin_damp_acc[3] * inv_pt_samples,
					]
					_powertrain_tire_acc.fill(0.0)
					_powertrain_brake_acc.fill(0.0)
					_powertrain_spin_damp_acc.fill(0.0)
					_powertrain_step_samples = 0
					_prepare_powertrain(pt_step_dt, inputs)
					var chassis_omega_local := unsprung_rig.R_pred.transposed() * unsprung_rig.omega_pred
					var rotation := _solve_wheel_rotation(
						pt_step_dt,
						pt_tire_reactions,
						pt_brake_torques,
						pt_spin_damping,
						chassis_omega_local,
					)
					if audit_substep_metrics:
						substep_audit["powertrain_calls"] = int(substep_audit["powertrain_calls"]) + 1
						substep_audit["powertrain_integrated_s"] = float(substep_audit["powertrain_integrated_s"]) + pt_step_dt
					_prev_pt_chassis_omega_local = chassis_omega_local
					_prev_pt_chassis_omega_valid = true
					var engine_overrev_dmg := float(rotation.get("engine_overrev_damage", 0.0))
					if engine_overrev_dmg > 0.0:
						thermal_model.apply_damage(0.0, engine_overrev_dmg)
					_engine_thermal_peak_rpm = maxf(_engine_thermal_peak_rpm, powertrain_model.engine_rpm)
					brake_work = rotation.brake_work_j
		for i in 4:
			wheel_rotation_angles[i] = fposmod(wheel_rotation_angles[i] + wheel_spins[i] * h, TAU)
			var radial_power := unsprung_rig.s_diss[i] if float(unsprung_rig.s_Fz[i]) > 0.0 else 0.0
			if native:
				var k := 172 + i * 14
				var w_fric := dynamics[k + 10]
				var w_brk := float(brake_work[i])
				var w_rad := radial_power * h
				var w_ej := dynamics[k + 11]
				_wheel_thermal_work[i] += Vector4(w_fric, w_brk, w_rad, w_ej)
				if audit_substep_metrics:
					substep_audit["total_tire_friction_work_j"] = float(substep_audit["total_tire_friction_work_j"]) + w_fric
					substep_audit["total_brake_work_j"] = float(substep_audit["total_brake_work_j"]) + w_brk
					substep_audit["total_radial_work_j"] = float(substep_audit["total_radial_work_j"]) + w_rad
					substep_audit["total_ejection_work_j"] = float(substep_audit["total_ejection_work_j"]) + w_ej
			else:
				var w_fric := tire_powers[i] * h
				var w_brk := float(brake_work[i])
				var w_rad := radial_power * h
				var w_ej := ejection_powers[i] * h
				_wheel_thermal_work[i] += Vector4(w_fric, w_brk, w_rad, w_ej)
				if audit_substep_metrics:
					substep_audit["total_tire_friction_work_j"] = float(substep_audit["total_tire_friction_work_j"]) + w_fric
					substep_audit["total_brake_work_j"] = float(substep_audit["total_brake_work_j"]) + w_brk
					substep_audit["total_radial_work_j"] = float(substep_audit["total_radial_work_j"]) + w_rad
					substep_audit["total_ejection_work_j"] = float(substep_audit["total_ejection_work_j"]) + w_ej
		_tire_thermal_elapsed += h
		var run_tire_thermal := (
			substep_orchestrator.should_run_tire_thermal(_tire_thermal_elapsed)
			if use_orchestrator
			else (_tire_thermal_elapsed + 1.0e-6 >= TIRE_THERMAL_PERIOD)
		)
		if use_shadow:
			substep_orchestrator.compare_shadow_substep(
				_substep_index,
				run_tangential_step,
				native_schedule_ok,
				run_pt_direct,
				run_tire_thermal,
				_tire_thermal_elapsed,
			)
		if run_tire_thermal:
			if audit_substep_metrics:
				substep_audit["tire_thermal_calls"] = int(substep_audit["tire_thermal_calls"]) + 1
				substep_audit["tire_thermal_integrated_s"] = float(substep_audit["tire_thermal_integrated_s"]) + _tire_thermal_elapsed
			for i in 4:
				var average_power := _wheel_thermal_work[i] / _tire_thermal_elapsed
				var normal_load := maxf(float(unsprung_rig.s_Fz[i]), 0.0)
				thermal_model.advance_tire(
					i, average_power.x, average_power.y, thermal_speeds[i], _tire_thermal_elapsed,
					thermal_cambers[i], average_power.z, thermal_slip_speeds[i], thermal_surfaces[i],
					normal_load, thermal_fy[i], wheel_spins[i], thermal_vx[i],
					tire_model._fast_last_eff_radius[i] if (normal_load > 0.0 and tire_model._rust_state_dirty[i]) else (float(tire_model.states[i].get("effective_radius_m", wheel_radii[i])) if normal_load > 0.0 else wheel_radii[i]),
					thermal_water[i], thermal_snow[i], thermal_ground[i], thermal_air[i], false,
					thermal_irradiance[i], average_power.w, _wheel_contact_time[i] / _tire_thermal_elapsed,
				)
			_wheel_contact_time = Vector4.ZERO
			_wheel_thermal_work.fill(Vector4.ZERO)
			_tire_thermal_elapsed = 0.0
	var normal_loads := unsprung_rig.end_tick(state, dt, suspension_model)
	wheel_longitudinal_m_s = thermal_vx
	wheel_slip_m_s = thermal_slip_speeds
	for i in 4:
		wheel_loads[i] = effective_load_impulses[i] / dt
		last_kinematic_jacking_forces_n[i] = acc_kin_jacking_imp[i] / dt
		last_geometric_load_transfer_n[i] = acc_geo_transfer_imp[i] / dt
		last_roll_center_heights_m[i] = acc_rc_heights[i] / dt
	if dirt_accumulating:
		var horizontal_speed := Vector2(state.linear_velocity.x, state.linear_velocity.z).length()
		dirt.step(dt, horizontal_speed, wheel_surfaces, last_local_conditions, wheel_loads, tire_model.static_wheel_load_n, wheel_slips)
		sync_dirt_factors()
	var velocity := state.linear_velocity
	var rpm := powertrain_model.engine_rpm
	var torque := powertrain_model.engine_torque_nm
	var eng_work_step_j := maxf(torque * rpm * TAU / 60.0, 0.0) * dt
	_engine_positive_work_j += eng_work_step_j
	if audit_substep_metrics:
		substep_audit["total_engine_work_j"] = float(substep_audit["total_engine_work_j"]) + eng_work_step_j
	_engine_thermal_elapsed += dt
	var cooling_density := aero_model.air_density_kg_m3
	if powertrain_model.displacement_l > 0.0:
		cooling_density = thermal_model.cooling_air_density(powertrain_model.atmospheric_pressure_kpa)
	_engine_thermal_inputs += Vector4(rpm, torque, velocity.length(), cooling_density) * dt
	if use_orchestrator or use_shadow:
		substep_orchestrator.advance_tick_end_clocks()
	var engine_thermal_elapsed_pre := _engine_thermal_elapsed
	var run_engine_thermal := (
		substep_orchestrator.should_run_engine_thermal(engine_thermal_elapsed_pre)
		if use_orchestrator
		else (engine_thermal_elapsed_pre + 1.0e-6 >= ENGINE_THERMAL_PERIOD)
	)
	if run_engine_thermal:
		if audit_substep_metrics:
			substep_audit["engine_thermal_calls"] = int(substep_audit["engine_thermal_calls"]) + 1
			substep_audit["engine_thermal_integrated_s"] = float(substep_audit["engine_thermal_integrated_s"]) + _engine_thermal_elapsed
		var average := _engine_thermal_inputs / _engine_thermal_elapsed
		thermal_model.advance_engine(
			_engine_thermal_elapsed,
			average.x,
			average.y,
			average.z,
			average.w,
			_ambient_irradiance_w_m2,
			powertrain_model.torque_curve_reference_rpm,
			_engine_thermal_peak_rpm,
			_engine_positive_work_j / _engine_thermal_elapsed,
		)
		_engine_positive_work_j = 0.0
		_engine_thermal_elapsed = 0.0
		_engine_thermal_inputs = Vector4.ZERO
		_engine_thermal_peak_rpm = 0.0

	_fuel_elapsed += dt
	var fuel_work_step_j := maxf(torque * rpm * TAU / 60.0, 0.0) * dt
	_fuel_work_j += fuel_work_step_j
	if audit_substep_metrics:
		substep_audit["total_fuel_work_j"] = float(substep_audit["total_fuel_work_j"]) + fuel_work_step_j
	var run_fuel := (
		substep_orchestrator.should_flush_fuel(_fuel_elapsed)
		if use_orchestrator
		else (_fuel_elapsed + 1.0e-6 >= FUEL_PERIOD)
	)
	if use_shadow:
		substep_orchestrator.compare_shadow_tick_end(
			run_engine_thermal,
			engine_thermal_elapsed_pre,
			run_fuel,
			_fuel_elapsed,
		)
	if run_fuel:
		if audit_substep_metrics:
			substep_audit["fuel_calls"] = int(substep_audit["fuel_calls"]) + 1
			substep_audit["fuel_integrated_s"] = float(substep_audit["fuel_integrated_s"]) + _fuel_elapsed
		_flush_fuel_work()
	if bool(inputs.get("automatic_transmission", false)):
		_update_automatic_shift(dt, float(inputs.get("throttle", 0.0)), float(inputs.get("brake", 0.0)),
			Vector2(velocity.x, velocity.z).length(), float(inputs.get("handbrake", 0.0)) > 0.05 or float(inputs.get("clutch", 1.0)) < 0.95)
	publication_sequence += 1
	if publication_sequence == 240:
		print(
			"RALLY_UNSPRUNG_STATE ",
			JSON.stringify(
				{
					"radial_deflection_m": unsprung_rig.radial_deflection_m,
					"suspension_compression_m": suspension_model.compression,
					"normal_load_n": normal_loads,
					"spring_force_n": unsprung_rig.spring_forces_n,
					"sprung_mass_kg": body.mass,
					"vehicle_mass_kg": mass_model
					.resolve(thermal_model.fuel_remaining_litres
					* mass_model.fuel_density_kg_per_litre)
					.vehicle_total_mass_kg,
				}
			),
		)
	simulation_time_s += dt
	_pub_dt = dt
	_pub_speed_kph = state.linear_velocity.length() * 3.6
	_pub_throttle = float(inputs.get("throttle", 0.0))
	_pub_brake = float(inputs.get("brake", 0.0))
	_pub_steering = float(inputs.get("steering", 0.0))
	_pub_auto_trans = bool(inputs.get("automatic_transmission", false))
	for i in 4:
		_pub_brake_demand[i] = float(brake_demand[i])
	_pub_missgear_event = powertrain_model.consume_missgear_event()
	if audit_t0 != 0:
		audit_last_step_us = Time.get_ticks_usec() - audit_t0
	if profile_start:
		var unloaded := 0
		for load_n in normal_loads:
			if load_n <= 1.0e-4:
				unloaded += 1
		var profile_end := Time.get_ticks_usec()
		tire_transient_sample = PackedInt64Array([
			profile_end, profile_end - profile_start, profile_contact_us, profile_solver_us,
			profile_air_solver_us, count, unloaded, contact_query_count,
			contact_overlap_query_count, tire_model.fast_deflection_fallback_count - profile_radial_start,
			profile_batch_calls, profile_batch_us,
		])


func get_audio_tick_state() -> Dictionary:
	if simulation_time_s <= 0.0:
		return {}
	var slip := 0.0
	for wheel_slip in wheel_slips:
		slip = maxf(slip, maxf(absf(wheel_slip.x), absf(wheel_slip.y)))
	var normalized_torque := clampf(
		powertrain_model.engine_torque_nm / maxf(powertrain_model.peak_torque_nm, 1.0),
		-1.0,
		1.0,
	)
	return {
		"generation": session_generation,
		"sequence": publication_sequence,
		"dt_s": _pub_dt,
		"rpm": powertrain_model.engine_rpm,
		"rpm_max": powertrain_model.maximum_rpm,
		"rpm_idle": powertrain_model.idle_rpm,
		"gear": powertrain_model.current_gear,
		"shift_phase": powertrain_model.shift_phase,
		"clutch_engagement": powertrain_model.clutch_engagement,
		"torque_nm": powertrain_model.engine_torque_nm,
		"normalized_torque": normalized_torque,
		"load": absf(normalized_torque),
		"throttle": _pub_throttle,
		"missgear": powertrain_model.missgear_active,
		"missgear_intensity": powertrain_model.missgear_intensity,
		"missgear_event": _pub_missgear_event,
		"wheel_slip": slip,
	}


func _set_published_state(val: Dictionary) -> void:
	_published_state = val
	_published_dirty_seq = publication_sequence if not val.is_empty() else -1


func get_published_state() -> Dictionary:
	if _published_dirty_seq == publication_sequence and not _published_state.is_empty():
		return _published_state
	if publication_sequence <= 0 and _published_state.is_empty():
		return _published_state
	presentation_build_count += 1
	tire_model.sync_all_rust_states_to_dicts()
	unsprung_rig.sync_radial_states()
	var wheels: Array[Dictionary] = []
	var max_quarter_brake := maxf(brake_model.maximum_brake_torque_nm * 0.25, 1.0)
	for index in 4:
		var wheel := thermal_model.get_tire_thermal_state_snapshot(index)
		var lc: Dictionary = last_contacts[index] if index < last_contacts.size() else {}
		var cond: Dictionary = last_local_conditions[index] if index < last_local_conditions.size() else {}
		var ts: Dictionary = tire_model.states[index]
		wheel.merge(
			{
				"brake_collision_loss": brake_collision_loss[index],
				"brake_demand": clampf(_pub_brake_demand[index] / max_quarter_brake, 0.0, 1.0),
				"alignment_collision_damage": alignment_collision_damage[index],
				"surface": wheel_surfaces[index],
				"audio_surface": lc.get("audio_surface", wheel_surfaces[index]),
				"load_n": wheel_loads[index],
				"spin_rad_s": wheel_spins[index],
				"slip_ratio": wheel_slips[index].x,
				"slip_angle_rad": wheel_slips[index].y,
				"effective_slip_ratio": float(ts.get("effective_slip_ratio", 0.0)),
				"effective_slip_angle_rad": float(ts.get("effective_slip_angle", 0.0)),
				"puddle_depth_mm": float(cond.get("puddle_depth_mm", 0.0)),
				"water_mm": float(cond.get("water_mm", 0.0)),
				"background_water_mm": float(cond.get("background_water_mm", 0.0)),
				"puddle_support": float(cond.get("puddle_support", 1.0)),
				"puddle_drag_n": float(cond.get("puddle_drag_n", 0.0)),
				"loose_gravel_coverage": float(cond.get("loose_gravel_coverage", 0.0)),
				"mud_factor": float(cond.get("mud_factor", 0.0)),
				"mud_drag_n": float(cond.get("mud_drag_n", 0.0)),
				"patch_pos": ts.patch_pos,
				"patch_energy_j": ts.patch_energy_j,
				"energy_residue_w": float(ts.get("energy_residue_w", 0.0)),
				"instant_combined_utilization": float(ts.get("instant_combined_utilization", 0.0)),
				"contact_power_w": float(ts.get("contact_power_w", 0.0)),
				"slide_heat_w": float(ts.get("slide_heat_w", 0.0)),
				"liftoff_discard_j": float(ts.get("liftoff_discard_j", 0.0)),
				"effective_radius_m": float(ts.get("effective_radius_m", wheel_radii[index])),
				"enveloped_load_n": float(ts.get("enveloped_load_n", wheel_loads[index])),
				"unsprung_mass_kg": mass_model.unsprung_mass_kg[index],
				"radial_deflection_m": unsprung_rig.radial_deflection_m[index],
				"radial": unsprung_rig.radial_states[index].duplicate(),
				"suspension_force_n": unsprung_rig.spring_forces_n[index],
				"kinematic_jacking_n": last_kinematic_jacking_forces_n[index],
				"geometric_load_transfer_n": last_geometric_load_transfer_n[index],
				"roll_center_height_m": last_roll_center_heights_m[index],
				"compliance_toe_rad": suspension_model.compliance_toe_rad[index],
				"compliance_camber_rad": suspension_model.compliance_camber_rad[index],
			}
		)
		wheels.append(wheel)
	_published_state = {
		"sequence": publication_sequence,
		"generation": session_generation,
		"time_s": simulation_time_s,
		"dt_s": _pub_dt,
		"rpm": powertrain_model.engine_rpm,
		"rpm_max": powertrain_model.maximum_rpm,
		"rpm_design_max": powertrain_model.torque_curve_reference_rpm,
		"rpm_idle": powertrain_model.idle_rpm,
		"gear": powertrain_model.current_gear,
		"missgear": powertrain_model.missgear_active,
		"missgear_intensity": powertrain_model.missgear_intensity,
		"missgear_event": _pub_missgear_event,
		"torque_nm": powertrain_model.engine_torque_nm,
		"manifold_fill": powertrain_model.manifold_fill,
		"autoblip_active": powertrain_model.autoblip_active,
		"autoblip_target_rpm": powertrain_model.autoblip_target_rpm,
		"autoblip_throttle": powertrain_model.autoblip_throttle,
		"map_kpa": powertrain_model.manifold_pressure_kpa,
		"ambient_kpa": powertrain_model.atmospheric_pressure_kpa,
		"freewheel_locked": powertrain_model.freewheel_locked,
		"freewheel_lock_requested": powertrain_model.freewheel_lock_requested,
		"freewheel_active": powertrain_model.freewheel_active,
		"freewheel_enabled": powertrain_model.freewheel_enabled,
		"freewheel_throttle": powertrain_model.freewheel_throttle,
		"freewheel_delta_rad_s": powertrain_model.freewheel_delta_rad_s,
		"final_drive": powertrain_model.final_drive_ratio,
		"shift_phase": powertrain_model.shift_phase,
		"pending_gear": powertrain_model.pending_gear,
		"clutch_engagement": powertrain_model.clutch_engagement,
		"clutch_bite": powertrain_model.clutch_bite,
		"clutch_slip_rad_s": powertrain_model.clutch_slip_rad_s,
		"clutch_torque_nm": powertrain_model.clutch_torque_nm,
		"clutch_slip_power_w": powertrain_model.clutch_slip_power_w,
		"clutch_damper_twist_deg": powertrain_model.clutch_damper_twist_deg,
		"clutch_damper_torque_nm": powertrain_model.clutch_damper_torque_nm,
		"clutch_damper_at_stop": powertrain_model.clutch_damper_at_stop,
		"input_shaft_rad_s": powertrain_model.input_shaft_omega_rad_s,
		"driveline": {
			"enabled": powertrain_model.driveline_compliance_enabled,
			"twist_rad": powertrain_model.driveline_twist_rad,
			"torque_nm": powertrain_model.driveline_torque_nm,
			"energy_j": powertrain_model.driveline_energy_j,
			"dissipation_w": powertrain_model.driveline_dissipation_w,
			"output_rad_s": powertrain_model.output_shaft_omega_rad_s,
			"backlash_rad": powertrain_model.driveline_backlash_rad,
			"in_backlash": powertrain_model.driveline_in_backlash,
			"backlash_flank": powertrain_model.driveline_backlash_flank,
			"backlash_impact_rad_s": powertrain_model.driveline_backlash_impact_rad_s,
			"chassis_reaction_enabled": powertrain_model.chassis_reaction_enabled,
			"chassis_reaction_torque_local_nm": powertrain_model.chassis_reaction_torque_local_nm,
			"engine_roll_deg": powertrain_model.engine_roll_deg,
			"engine_pitch_deg": powertrain_model.engine_pitch_deg,
		},
		"load": clampf(
			absf(powertrain_model.engine_torque_nm) / maxf(powertrain_model.peak_torque_nm, 1.0),
			0.0,
			1.0,
		),
		"peak_torque_nm": powertrain_model.peak_torque_nm,
		"normalized_torque": clampf(
			powertrain_model.engine_torque_nm / maxf(powertrain_model.peak_torque_nm, 1.0),
			-1.0,
			1.0,
		),
		"speed_kph": _pub_speed_kph,
		"throttle": _pub_throttle,
		"brake": _pub_brake,
		"steering": _pub_steering,
		"engine": thermal_model.get_engine_thermal_state_snapshot(),
		"damage": {
			"radiator": thermal_model.radiator_damage,
			"air_cooling": thermal_model.air_cooling_damage,
			"dirt_cooler": thermal_model.dirt_cooler,
			"dirt_brakes": thermal_model.dirt_brakes.duplicate(),
			"engine": thermal_model.engine_damage,
			"transmission": powertrain_model.transmission_damage,
			"overheat_exposure_s": thermal_model.overheat_exposure_s,
			"high_rpm_exposure_s": thermal_model.high_rpm_exposure_s,
		},
		"fuel": thermal_model.get_fuel_state_snapshot(),
		"wheels": wheels,
		"contact_queries": contact_query_count,
		"predicted_wheels": predicted_wheels,
		"held_wheels": held_wheels,
		"contact_guard_queries": contact_scheduler.guards if contact_scheduler != null else 0,
		"contact_overlap_queries": contact_overlap_query_count,
		"aids": {
			"automatic_transmission": _pub_auto_trans,
			"traction_control": traction_control_enabled,
			"stability": stability_enabled,
			"anti_lock_brakes": abs_enabled,
		},
		"aids_available": assistance_available.duplicate(),
		"differential": {
			"preset_id": powertrain_model.differential_preset_id,
			"profile_id": active_differential_profile(),
			"type": powertrain_model.differential_type,
			"diff_speed_rad_s": powertrain_model.last_diff_speed_rad_s,
			"lsd_capacity_nm": powertrain_model.last_lsd_capacity_nm,
			"lsd_torque_nm": powertrain_model.last_lsd_torque_nm,
			"lsd_saturation": powertrain_model.last_lsd_saturation,
			"lsd_filtered_torque_nm": powertrain_model.last_lsd_filtered_torque_nm,
			"lsd_blend": powertrain_model.last_lsd_blend,
			"lsd_lock_twist_rad": powertrain_model.last_lsd_lock_twist_rad,
			"front_type": powertrain_model.front_differential_type,
			"front_diff_speed_rad_s": powertrain_model.last_front_diff_speed_rad_s,
			"front_lsd_capacity_nm": powertrain_model.last_front_lsd_capacity_nm,
			"front_lsd_torque_nm": powertrain_model.last_front_lsd_torque_nm,
			"front_lsd_saturation": powertrain_model.last_front_lsd_saturation,
			"front_lsd_filtered_torque_nm": powertrain_model.last_front_lsd_filtered_torque_nm,
			"front_lsd_blend": powertrain_model.last_front_lsd_blend,
			"front_lsd_lock_twist_rad": powertrain_model.last_front_lsd_lock_twist_rad,
			"rear_type": powertrain_model.rear_differential_type,
			"rear_diff_speed_rad_s": powertrain_model.last_rear_diff_speed_rad_s,
			"rear_lsd_capacity_nm": powertrain_model.last_rear_lsd_capacity_nm,
			"rear_lsd_torque_nm": powertrain_model.last_rear_lsd_torque_nm,
			"rear_lsd_saturation": powertrain_model.last_rear_lsd_saturation,
			"rear_lsd_filtered_torque_nm": powertrain_model.last_rear_lsd_filtered_torque_nm,
			"rear_lsd_blend": powertrain_model.last_rear_lsd_blend,
			"rear_lsd_lock_twist_rad": powertrain_model.last_rear_lsd_lock_twist_rad,
		},
	}
	_published_dirty_seq = publication_sequence
	return _published_state


static func mud_plowing_force_n(mud: float, load_n: float, speed_m_s: float) -> float:
	# Lateral mud berms exert plastic sinkage/suction resistance from low speeds
	# plus speed-dependent clay displacement without overly penalizing brief excursions.
	var abs_speed := absf(speed_m_s)
	if mud <= 0.0 or load_n <= 0.0 or abs_speed <= 0.001:
		return 0.0
	var low_speed := smoothstep(0.0, 2.2, abs_speed)
	var speed_ratio := clampf(abs_speed / 16.0, 0.0, 1.35)
	var coeff := minf(0.13 * low_speed + 0.08 * speed_ratio + 0.12 * speed_ratio * speed_ratio, 0.37)
	return clampf(mud, 0.0, 1.0) * load_n * coeff


func sync_dirt_factors() -> void:
	thermal_model.dirt_cooler = dirt.level(0, 0.75) if dirt_radiator_enabled else 0.0
	for i in 4:
		thermal_model.dirt_brakes[i] = dirt.level(i + 1, 0.65)


func set_final_drive_preset(preset: String) -> bool:
	return powertrain_model.set_final_drive_preset(preset)


# Only supported substeps contribute, including when tire forces are reused.
func _accumulate_thermal_contact(index: int, load_n: float, dt: float) -> void:
	var ratio := tire_model.dynamic_contact_patch_m(index) / maxf(tire_model.base_contact_patch_m[index], 0.001)
	_wheel_contact_time[index] += dt * VehicleThermalModel.ground_contact_scale(load_n, ratio)


func _prepare_powertrain(delta: float, inputs: Dictionary) -> void:
	var clutch := clampf(float(inputs.get("clutch", 1.0)), 0.0, 1.0)
	var split := powertrain_model.front_torque_split
	var carrier := 0.5 * (
		split * (wheel_spins[0] + wheel_spins[1])
		+ (1.0 - split) * (wheel_spins[2] + wheel_spins[3])
	)
	if powertrain_model.displacement_l > 0.0:
		var altitude := 0.0
		if weather_controller != null and weather_controller.get("current_blend") is Dictionary:
			altitude = float(weather_controller.current_blend.get("altitude_m", 0.0))
		powertrain_model.set_engine_environment(altitude, thermal_model.oil_temperature_c)
	thermal_model.ambient_pressure_kpa = powertrain_model.atmospheric_pressure_kpa
	powertrain_model.advance(
		delta,
		float(inputs.get("throttle", 0.0)),
		clutch,
		thermal_model.engine_torque_factor() if thermal_model.fuel_remaining_litres > 0.0 else 0.0,
		carrier,
		bool(inputs.get("auto_clutch", false)),
	)


func update_wheel_visuals(steering_input: float) -> void:
	for i in mini(4, wheel_visual_pivots.size()):
		var steer_angle := _wheel_steer_angle(i, steering_input)
		var toe := _effective_toe(i)
		var wheel_camber := suspension_model.dynamic_wheel_camber(i)
		var pivot := wheel_visual_pivots[i]
		# Muestra escalar 1DOF: recorrido físico q (sin nodos).
		var hub_travel := suspension_model.compression[i]
		if i < unsprung_rig.q.size():
			hub_travel = unsprung_rig.q[i]
		pivot.position = wheel_positions_local[i] + Vector3.UP * hub_travel
		pivot.rotation.y = steer_angle + toe
		if i < wheel_visuals.size():
			# Spin first around local +X before tilting camber around +Z; YXZ Euler would precess the spindle.
			wheel_visuals[i].quaternion = Quaternion(Vector3.BACK, wheel_camber) * Quaternion(
				Vector3.RIGHT,
				wheel_rotation_angles[i],
			)


func _effective_toe(index: int) -> float:
	var config: Dictionary = domains.get("damage", {}).get("wheel_collision", {})
	var inward := -1.0 if index in [0, 2] else 1.0
	var damage_offset := deg_to_rad(float(config.get("maximum_toe_offset_deg", 0.0))) * alignment_collision_damage[index]
	return suspension_model.dynamic_toe(index) + inward * damage_offset


func _step_steering_rack_1dof(h: float, input_value: float, road_torque_nm: float) -> void:
	var dt_s := maxf(h, 0.00001)
	var shaped := signf(input_value) * pow(absf(input_value), maxf(steering_exponent, 0.1))
	var max_angle := maximum_steering_angle_rad * maxf(absf(front_steering_ratio), 0.01)
	var target_angle := shaped * maximum_steering_angle_rad * front_steering_ratio
	var k := maxf(steering_rack_stiffness_nm_per_rad, 1.0)
	var c := maxf(steering_rack_damping_nms_per_rad, 0.1)
	var inertia := maxf(steering_rack_inertia_kg_m2, 0.005)
	# Convención de signo: en Godot +steer_angle rota -Z hacia -X (izquierda, +Y),
	# donde fy < 0 y TireModel devuelve aligning_torque = -fy * trail > 0.
	# El par físico autoalineante alrededor de +Y es -road_torque_nm (empuja hacia 0
	# en giro y hacia el derrape en sobreviraje; charco en FL tira a +Y izquierda).
	var kingpin_torque_nm := -road_torque_nm
	var ext_torque := clampf(kingpin_torque_nm * steering_rack_torque_scale, -k * max_angle * 0.65, k * max_angle * 0.65)
	# Integración semi-implícita 1DOF: (I + h*c + h^2*k) * dv = h * (k*(target - q) - c*v + ext_torque)
	var denom := inertia + dt_s * c + dt_s * dt_s * k
	var accel := (k * (target_angle - steering_rack_angle_rad) - c * steering_rack_vel_rad_s + ext_torque) / denom
	steering_rack_vel_rad_s += accel * dt_s
	steering_rack_angle_rad += steering_rack_vel_rad_s * dt_s
	if steering_rack_angle_rad > max_angle:
		steering_rack_angle_rad = max_angle
		steering_rack_vel_rad_s = minf(steering_rack_vel_rad_s, 0.0)
	elif steering_rack_angle_rad < -max_angle:
		steering_rack_angle_rad = -max_angle
		steering_rack_vel_rad_s = maxf(steering_rack_vel_rad_s, 0.0)
	steering_ffb_torque_nm = kingpin_torque_nm


## Fuerza oscilante (vertical + alabeo lateral) inducida por una llanta deformada.
func _rim_vibration_force(rim_def: float, spin: float, phase: float, normal_load: float, normal: Vector3, lateral_axis: Vector3) -> Vector3:
	if rim_def <= 0.0001 or normal_load <= 0.0:
		return Vector3.ZERO
	var spin_sq := spin * spin
	var vertical := rim_def * minf(spin_sq * 0.11, normal_load * 0.42) * sin(phase)
	var lateral := rim_def * minf(spin_sq * 0.05, normal_load * 0.22) * cos(phase)
	return normal * vertical + lateral_axis * lateral


## Par oscilante (shimmy) en el eje de dirección cuando un rin delantero está doblado.
func _rim_shimmy_torque(index: int, rim_def: float, spin: float, phase: float, normal_load: float) -> float:
	if index >= 2 or rim_def <= 0.0001 or normal_load <= 0.0:
		return 0.0
	var steer_sign := -1.0 if index == 0 else 1.0
	var load_factor := clampf(normal_load / 2500.0, 0.25, 1.5)
	var amp := rim_def * minf(spin * spin * 0.045, 320.0) * load_factor
	return amp * steer_sign * cos(phase)


func _rebuild_carcass_windup_cache() -> void:
	var k_t := maxf(carcass_torsional_stiffness_nm_per_rad, 100.0)
	var damp_ratio := clampf(carcass_torsional_damping_ratio, 0.05, 1.5)
	var belt_frac := clampf(carcass_belt_inertia_fraction, 0.1, 0.6)
	for i in 4:
		var wheel_i := maxf(float(mass_model.wheel_spin_inertia[i]) if i < mass_model.wheel_spin_inertia.size() else 0.8, 0.05)
		var belt_i := maxf(wheel_i * belt_frac, 0.02)
		_carcass_belt_i[i] = belt_i
		_carcass_c_t[i] = 2.0 * sqrt(k_t * belt_i) * damp_ratio
	_carcass_cache_valid = true


func _predict_coupled_tire_spins(
	dt_step: float,
	contacts: Array[Dictionary],
	pred_V: Vector3,
	pred_R: Basis,
	pred_up: Vector3,
	pred_C: Vector3,
	steering_input: float,
	brake_torques: Array[float],
	bg_water: Array[float],
	t_snow: Array[float],
	t_ground: Array[float],
	t_ice: Array[float],
	t_snow_cov: Array[float],
	t_ice_cov: Array[float],
	t_gravel_cov: Array[float],
	t_mud: Array[float],
) -> void:
	# Predictor-corrector provisional acotado (Fase 6):
	# evalúa el estado provisional del neumático sobre una instantánea de tire_model.states
	# sin mutar el solver Rust, el tren motriz, calor, desgaste, daño ni combustible.
	var iters := clampi(wheel_tire_coupling_iterations, 1, 2)
	var prev_rust := tire_model.use_rust_backend
	tire_model.use_rust_backend = false
	var wheel_inertias := mass_model.wheel_spin_inertia
	var front_split := clampf(powertrain_model.front_torque_split, 0.0, 1.0)
	var rear_split := 1.0 - front_split
	var total_ratio: float = powertrain_model.gear_ratio() * powertrain_model.final_drive_ratio
	var clutch_t := powertrain_model.clutch_torque_nm if powertrain_model.current_gear != 0 else 0.0
	for i in 4:
		var w0 := tire_belt_spins[i] if carcass_windup_enabled else wheel_spins[i]
		_coupled_eval_spins[i] = w0
		var contact: Dictionary = contacts[i]
		var low_conf := bool(contact.get("low_confidence", contact.get("recovered_overlap", false)))
		var normal_load := _tire_step_load(i, low_conf)
		if not bool(contact.get("hit", false)) or normal_load <= 0.0:
			continue
		var point := unsprung_rig.contact_patch_position(i, contact["position"])
		var normal: Vector3 = contact["normal"]
		var kin := _prepare_tire_kinematics(i, contact, point, point - pred_C, normal, pred_R, pred_up, steering_input)
		var press := thermal_model.cached_pressure_kpa[i] if thermal_model._resolved_configs_valid else float(thermal_model.tire_states[i].get("pressure_bar_gauge", 1.8)) * 100.0
		var carc := thermal_model.cached_carcass_c[i] if thermal_model._resolved_configs_valid else float(thermal_model.tire_states[i].get("carcass_c", 25.0))
		var grip := thermal_model.cached_grip_factor[i] if thermal_model._resolved_configs_valid else thermal_model.tire_grip_factor(i)
		var surf_i := str(contact["surface"])
		var winter_id := str(contact.get("winter_layer_id", ""))
		var saved_state: Dictionary = (tire_model.states[i] as Dictionary).duplicate(true)
		var w_drive := (0.5 * front_split) if i < 2 else (0.5 * rear_split)
		var drive_t := clutch_t * total_ratio * w_drive
		var inertia_i := maxf(wheel_inertias[i], 0.1)
		var w_eval := w0
		for _it in iters:
			tire_model.states[i] = saved_state.duplicate(true)
			var prov := tire_model.evaluate(
				i, normal_load, surf_i, kin.longitudinal_speed, kin.lateral_speed,
				w_eval, wheel_radii[i], kin.camber, grip, press, dt_step, carc,
				bg_water[i], t_snow[i], t_ground[i], winter_id,
				t_ice[i], t_snow_cov[i], t_ice_cov[i], t_gravel_cov[i], t_mud[i], unsprung_rig.s_defl[i],
			)
			var fx_p := float(prov.get("longitudinal_force_n", 0.0))
			var roll_p := float(prov.get("rolling_resistance_n", 0.0))
			var eff_r_p := float(prov.get("effective_radius_m", wheel_radii[i]))
			var util_p := clampf(float(prov.get("brush_utilization", 0.0)), 0.0, 1.0)
			var relax_p := maxf(float(prov.get("relaxation_length_m", 0.2)), 0.05)
			var k_x_p := (normal_load / relax_p) * (1.0 - util_p) * (1.0 - util_p)
			var c_spin_p := dt_step * k_x_p * eff_r_p * eff_r_p
			var road_t_p := (fx_p + roll_p) * eff_r_p
			var denom := inertia_i + dt_step * c_spin_p
			var w_free := w0 + dt_step * (drive_t - road_t_p) / denom
			var brake_dv := maxf(brake_torques[i], 0.0) * dt_step / denom
			var w_next := move_toward(w_free, 0.0, brake_dv)
			w_eval = 0.5 * (w0 + w_next)
			_coupled_prov_passes += 1
		tire_model.states[i] = saved_state
		_coupled_eval_spins[i] = w_eval
	tire_model.use_rust_backend = prev_rust


func _solve_wheel_rotation(
	h: float,
	road_torques: Array[float],
	brake_torques: Array[float],
	spin_damping: Array[float],
	chassis_omega: Vector3,
) -> Dictionary:
	var wheel_inertias := mass_model.wheel_spin_inertia
	if not carcass_windup_enabled:
		var direct := powertrain_model.solve_rotation(
			h, wheel_spins, wheel_inertias, road_torques, brake_torques, spin_damping, chassis_omega,
		)
		for i in 4:
			tire_belt_spins[i] = wheel_spins[i]
		return direct
	if not _carcass_cache_valid:
		_rebuild_carcass_windup_cache()
	var stiffness := maxf(carcass_torsional_stiffness_nm_per_rad, 100.0)
	for i in 4:
		var belt_inertia := _carcass_belt_i[i]
		var rim_inertia := wheel_inertias[i] - belt_inertia
		var spring_torque := stiffness * tire_windup_rad[i]
		var impedance := _carcass_c_t[i] + h * stiffness
		var denominator := belt_inertia + h * impedance
		var road_torque := road_torques[i] / (1.0 + h * spin_damping[i] / wheel_inertias[i])
		# Implicit belt speed is bias + gain * final rim speed. Eliminate it
		# from the rim equation so braking and carcass reaction share a solve.
		_carcass_belt_bias[i] = (
			belt_inertia * tire_belt_spins[i] + h * (spring_torque - road_torque)
		) / denominator
		_carcass_belt_gain[i] = h * impedance / denominator
		var reflected_impedance := impedance * belt_inertia / denominator
		_carcass_rotation_inertia[i] = rim_inertia + h * reflected_impedance
		_carcass_rotation_torque[i] = (
			spring_torque - impedance * _carcass_belt_bias[i]
			+ reflected_impedance * wheel_spins[i]
		)
	var result := powertrain_model.solve_rotation(
		h, wheel_spins, _carcass_rotation_inertia, _carcass_rotation_torque,
		brake_torques, [], chassis_omega,
	)
	for i in 4:
		tire_belt_spins[i] = _carcass_belt_bias[i] + _carcass_belt_gain[i] * wheel_spins[i]
		tire_windup_rad[i] = clampf(
			tire_windup_rad[i] + h * (wheel_spins[i] - tire_belt_spins[i]), -0.08, 0.08,
		)
	return result


func _wheel_steer_angle(index: int, input_value: float) -> float:
	var shaped := signf(input_value) * pow(absf(input_value), maxf(steering_exponent, 0.1))
	var center_angle := steering_rack_angle_rad if (steering_rack_enabled and index < 2) else (shaped * maximum_steering_angle_rad * front_steering_ratio)
	if index >= 2:
		return shaped * maximum_steering_angle_rad * rear_steering_ratio
	if ackermann <= 0.0 or wheelbase_m <= 0.0:
		return center_angle
	var x := wheel_positions_local[index].x
	var correction := atan2(wheelbase_m * tan(center_angle), wheelbase_m + x * tan(center_angle))
	return lerp_angle(center_angle, correction, clampf(ackermann, 0.0, 1.0))


var _auto_wait := 0.0
var _auto_demand := 0.0


func reset_auto_shift() -> void:
	_auto_wait = 0.0
	_auto_demand = 0.0


func road_rpm(speed: float, gear: int) -> float:
	return speed * 60.0 / (TAU * wheel_radii[0]) * powertrain_model.final_drive_ratio * powertrain_model.gear_ratios[gear - 1]


func _update_automatic_shift(dt: float, throttle: float, brake: float, speed: float, held: bool) -> void:
	var pm := powertrain_model
	var gear := pm.current_gear
	if pm.shift_phase != "idle":
		_auto_wait = 0.4
		_auto_demand = 0.0
		return
	_auto_wait = maxf(0.0, _auto_wait - dt)
	var grounded := 0
	for load in wheel_loads:
		if load > 50.0:
			grounded += 1
	if not pm.automatic_transmission or gear < 1 or held or grounded < 2:
		_auto_demand = 0.0
		return
	var rpm := pm.engine_rpm / pm.maximum_rpm
	var road := road_rpm(speed, gear) / pm.maximum_rpm
	var demand_time := 0.10
	var direction := 0
	if gear > 1 and (rpm < 0.48 or brake > 0.1 or speed < 2.0) and road < 0.34 and road_rpm(speed, gear - 1) < pm.maximum_rpm * 0.90:
		if _auto_wait <= 0.0 or brake > 0.55 or speed < 2.0:
			direction = -1
	elif gear < pm.maximum_forward_gear and _auto_wait <= 0.0 and brake < 0.1 and throttle > 0.05:
		# Rally shift map: hold the gear through partial lifts and leave a
		# small margin before torque starts tapering at the rev limiter.
		var high := minf(pm.auto_upshift_full + 0.03, 0.96)
		var threshold := lerpf(pm.auto_upshift_low + 0.10, high, smoothstep(0.05, 0.85, throttle))
		var next_rpm := road_rpm(speed, gear + 1) / pm.maximum_rpm
		if rpm >= threshold and road >= threshold * 0.85 and next_rpm > 0.36:
			direction = 1
		elif rpm > 0.96:
			# During wheelspin require sustained demand and enough road
			# speed to pull the next ratio once grip returns.
			var can_pull := road >= 0.46 if gear == 1 else road >= 0.56 and next_rpm >= 0.42
			if can_pull:
				direction = 1
				demand_time = 0.30
	if direction == 0 or direction * _auto_demand < 0.0:
		_auto_demand = 0.0
	_auto_demand += dt * direction
	if absf(_auto_demand) + 0.000001 >= demand_time:
		pm.request_shift(direction)
		_auto_demand = 0.0


func _surface_for_collider(collider: Variant) -> String:
	if collider is Node:
		var cid := (collider as Object).get_instance_id()
		if _collider_surface_cache.has(cid):
			return _collider_surface_cache[cid] as String
		var resolved := "Unknown"
		if collider.is_in_group("SnowDeep"):
			resolved = "SnowDeep"
		else:
			var found := false
			for surface_name in tire_model.surfaces:
				var sname := str(surface_name)
				if collider.is_in_group(sname):
					resolved = sname
					found = true
					break
			if not found:
				var surface_meta: Variant = collider.get_meta("surface", "")
				var smeta := str(surface_meta)
				if tire_model.surfaces.has(smeta):
					resolved = smeta
		if _collider_surface_cache.size() >= 256:
			_collider_surface_cache.clear()
		_collider_surface_cache[cid] = resolved
		return resolved
	# Surface errors remain drivable via TireModel's logged safety fallback.
	return "Unknown"


func _flush_fuel_work() -> void:
	if _fuel_elapsed > 0.0:
		thermal_model.advance_fuel(_fuel_work_j / _fuel_elapsed, _fuel_elapsed)
	_fuel_elapsed = 0.0
	_fuel_work_j = 0.0


## §closure-6: envolvente tandem-cam de dos apoyos.
## h_front/h_rear: alturas de suelo bajo cada apoyo (marco de rodadura).
## front_contact/rear_contact: si cada apoyo toca suelo.
## Devuelve {height, contact, both_contact, surface}: altura efectiva continua
## (media cuando ambos tocan = puenteo de bache + subida anticipada a bordillo;
## apoyo único cuando solo uno toca; sin contacto cuando ninguno), flag de
## contacto y superficie (la del apoyo más alto al cruzar bordes entre
## superficies; "" si no hay contacto).
static func tandem_cam_effective_height(
	h_front: float, front_contact: bool,
	h_rear: float, rear_contact: bool,
	front_surface: String = "",
	rear_surface: String = "",
) -> Dictionary:
	if front_contact and rear_contact:
		var h := (h_front + h_rear) * 0.5
		var surf := front_surface
		if front_surface != rear_surface:
			surf = front_surface if h_front >= h_rear else rear_surface
		return {"height": h, "contact": true, "both_contact": true, "surface": surf}
	if front_contact:
		return {"height": h_front, "contact": true, "both_contact": false, "surface": front_surface}
	if rear_contact:
		return {"height": h_rear, "contact": true, "both_contact": false, "surface": rear_surface}
	return {"height": 0.0, "contact": false, "both_contact": false, "surface": ""}


## Separación de apoyos del prototipo: longitud de huella efectiva.
static func tandem_cam_supports(patch_length_m: float, scale: float = 1.0) -> Array[float]:
	var half := maxf(patch_length_m, 0.03) * 0.5 * maxf(scale, 0.1)
	return [-half, half]


## Limpia el estado residual publicado sin tocar tren motriz ni combustible
## Muestra de consumo del vehículo (§1/F3): recorrido, velocidad, carga y fuerza
## de barra tal como los lee el vehículo tras el tick, más traza comparable por
## tick Jolt (id, dt, damper solicitado/aplicado, impulso en N·s). Sirve para
## comparar trazas antes/después en reposo, descarga, vuelo y recontacto, con
## tándem y con ShapeCast, y el último tick previo al rescate con los primeros
## posteriores frente a un vehículo recién colocado en la misma pose.
func sample_suspension_trace() -> Array[Dictionary]:
	unsprung_rig.sync_tick_trace()
	var out: Array[Dictionary] = []
	for i in 4:
		out.append(
			{
				"compression_m": suspension_model.compression[i],
				"hub_travel_m": unsprung_rig.q[i] if i < unsprung_rig.q.size() else suspension_model.compression[i],
				"compression_velocity_m_s": suspension_model.compression_velocity[i],
				"geometric_contact": suspension_model.geometric_contact[i],
				"loaded_contact": suspension_model.contact_active[i],
				"load_n": wheel_loads[i],
				"spring_force_n": unsprung_rig.spring_forces_n[i],
				"elastic_n": suspension_model.last_elastic_forces_n[i],
				"damper_n": unsprung_rig.last_damper_applied_n[i],
				"damper_requested_n": unsprung_rig.last_damper_requested_n[i],
				"damper_applied_n": unsprung_rig.last_damper_applied_n[i],
				"damper_impulse_ns": unsprung_rig.last_damper_impulse_ns[i],
				"damper_clamped": false,
				"damper_clip_events": 0,
				"tick_id": unsprung_rig.last_tick_trace[i].get("tick_id", 0),
				"tick_dt_s": unsprung_rig.last_tick_trace[i].get("dt_s", 0.0),
				"bar_travel_m": suspension_model.filtered_arb_travel[i],
			}
		)
	return out


## Traza cruda por tick Jolt del rig (F3): identificador, dt, poses y
## velocidades leídas por el solver, velocidad relativa en el anclaje, damper
## solicitado/aplicado e impulso en N·s, potencia en W y trabajo estimado en J.
func sample_tick_trace() -> Array[Dictionary]:
	unsprung_rig.sync_tick_trace()
	return unsprung_rig.last_tick_trace.duplicate(true)


## Traza de contacto por rueda §3 (JSON-segura): impacto geométrico, punto,
## normal, collider (nombre), superficie, distancia usada por la ley radial,
## fracción segura y apoyo seleccionado, más alcance de consulta. Sirve para
## capturar plano, pendiente, bordillo y doble superficie y comparar
## deformación y saltos de carga al cruzar el borde en ambos sentidos.
func sample_contact_trace() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for i in 4:
		var c: Dictionary = last_contacts[i] if i < last_contacts.size() else {}
		var pos: Vector3 = c.get("position", wheel_contact_points[i])
		var nrm: Vector3 = c.get("normal", wheel_contact_normals[i])
		var collider_name := ""
		var collider: Variant = c.get("collider", null)
		if collider is Node:
			collider_name = str((collider as Node).name)
		elif collider != null:
			collider_name = str(collider)
		out.append(
			{
				"hit": bool(c.get("hit", false)),
				"position": [pos.x, pos.y, pos.z],
				"normal": [nrm.x, nrm.y, nrm.z],
				"collider": collider_name,
				"surface": str(c.get("surface", wheel_surfaces[i])),
				"distance_m": float(c.get("distance", 0.0)),
				"safe_fraction": float(c.get("safe_fraction", 0.0)),
				"global_safe_fraction": float(c.get("global_safe_fraction", c.get("safe_fraction", 0.0))),
				"support_index": int(c.get("support_index", -1)),
				"support_alignment": float(c.get("support_alignment", 0.0)),
				"collision_count": int(c.get("collision_count", 1)),
				"isolated": bool(c.get("isolated", false)),
				"coherent": bool(c.get("coherent", true)),
				"verify": c.get("verify", {}),
				"query_bump_m": float(c.get("query_bump_m", 0.0)),
				"query_travel_m": float(c.get("query_travel_m", 0.0)),
				"elevated_m": float(c.get("elevated_m", 0.0)),
				"radial_deflection_m": unsprung_rig.radial_deflection_m[i] if i < unsprung_rig.radial_deflection_m.size() else 0.0,
				"load_n": wheel_loads[i] if i < wheel_loads.size() else 0.0,
			}
		)
	return out


## Reporte de calibración por eje (§3): masa de referencia, frecuencia
## efectiva, wheel rate y amortiguamientos vigentes, más precarga estática y
## vías delantera/trasera para contrastar suma de cargas y momentos con peso
## y COM. La rigidez explícita del perfil figura como respaldo cuando no hay
## `ride_frequency_hz` declarada.
func suspension_calibration_report() -> Dictionary:
	var axles: Array[Dictionary] = []
	for axle in [0, 2]:
		var p: Dictionary = suspension_model.axle_parameters[axle]
		axles.append(
			{
				"axle": "front" if axle == 0 else "rear",
				"static_note": "nominal_profile_computed",
				"reference_mass_kg": float(p.get("frequency_reference_mass_kg", 0.0)),
				"frequency_hz": float(p.get("ride_frequency_hz", 0.0)),
				"wheel_rate_n_m": float(p.get("spring_rate", 0.0)),
				"bump_damping_ns_m": float(p.get("bump_damping", 0.0)),
				"rebound_damping_ns_m": float(p.get("rebound_damping", 0.0)),
				"static_load_n": float(p.get("static_load", 0.0)),
				"static_corner_load_n": suspension_model.static_corner_loads_n[axle],
				"roll_center_height_m": float(p.get("roll_center_height_m", 0.0)),
				"roll_center_height_gain": float(p.get("roll_center_height_gain", 0.0)),
				"anti_dive_ratio": float(p.get("anti_dive_ratio", 0.0)),
				"anti_squat_ratio": float(p.get("anti_squat_ratio", 0.0)),
				"anti_lift_ratio": float(p.get("anti_lift_ratio", 0.0)),
				"solid_axle": bool(p.get("solid_axle", false)),
				"compliance_steer_lat_rad_per_n": float(p.get("compliance_steer_lat_rad_per_n", 0.0)),
				"compliance_toe_lon_rad_per_n": float(p.get("compliance_toe_lon_rad_per_n", 0.0)),
				"compliance_camber_lat_rad_per_n": float(p.get("compliance_camber_lat_rad_per_n", 0.0)),
				"compliance_tau_s": float(p.get("compliance_tau_s", 0.022)),
			}
		)
	var front_track := 0.0
	var rear_track := 0.0
	if wheel_positions_local.size() == 4:
		front_track = absf(wheel_positions_local[0].x - wheel_positions_local[1].x)
		rear_track = absf(wheel_positions_local[2].x - wheel_positions_local[3].x)
	return {
		"axles": axles,
		"front_track_m": front_track,
		"rear_track_m": rear_track,
		"wheelbase_m": wheelbase_m,
	}


func reset_dynamics() -> void:
	substep_orchestrator.reset()
	invalidate_contact_schedule()
	if contact_audit != null:
		contact_audit.invalidate()
	_flush_fuel_work()
	_tire_thermal_elapsed = 0.0
	_wheel_contact_time = Vector4.ZERO
	_wheel_thermal_work.fill(Vector4.ZERO)
	_engine_positive_work_j = 0.0
	_engine_thermal_elapsed = 0.0
	_engine_thermal_inputs = Vector4.ZERO
	_engine_thermal_peak_rpm = 0.0
	_powertrain_step_samples = 0
	_powertrain_acc_time_s = 0.0
	_powertrain_tire_acc.fill(0.0)
	_powertrain_brake_acc.fill(0.0)
	_powertrain_spin_damp_acc.fill(0.0)
	_powertrain_spin_stiff_acc.fill(0.0)
	_pt_step_spin_damping.fill(0.0)
	_pt_avg_tire_reactions.fill(0.0)
	_pt_avg_brake_torques.fill(0.0)
	_substep_cached_valid.fill(false)
	_substep_cached_fz_n.fill(0.0)
	_substep_cached_tire_force.fill(Vector3.ZERO)
	_substep_cached_sat_torque.fill(Vector3.ZERO)
	_substep_cached_mz_nm.fill(0.0)
	_substep_cached_raw_tire_torque.fill(0.0)
	_substep_cached_spin_damp.fill(0.0)
	_substep_cached_spin_stiff.fill(0.0)
	_substep_cached_tire_power.fill(0.0)
	_substep_cached_ejection_power.fill(0.0)
	_substep_cached_lat_n.fill(0.0)
	_substep_cached_lon_n.fill(0.0)
	_substep_cached_load_scale.fill(1.0)
	_substep_cached_thermal_speed.fill(0.0)
	_substep_cached_thermal_camber.fill(0.0)
	_substep_cached_thermal_slip_speed.fill(0.0)
	_substep_cached_thermal_surface.fill("Gravel")
	_substep_cached_thermal_vx.fill(0.0)
	_substep_cached_thermal_fy.fill(0.0)
	_rust_tire_cache_populated = false
	if is_instance_valid(unsprung_rig.chassis):
		unsprung_rig.reset_at(unsprung_rig.chassis.global_transform, suspension_model)
	else:
		unsprung_rig.reset_at(Transform3D.IDENTITY, suspension_model)
	presentation_build_count = 0
	session_generation += 1
	simulation_time_s = 0.0
	published_state = { }
	wheel_spins.fill(0.0)
	tire_windup_rad.fill(0.0)
	tire_belt_spins.fill(0.0)
	steering_rack_angle_rad = 0.0
	steering_rack_vel_rad_s = 0.0
	steering_ffb_torque_nm = 0.0
	_last_front_road_torque_nm = 0.0
	_prev_chassis_vel_world = Vector3.ZERO
	_has_prev_chassis_vel = false
	mass_model.reset_fuel_slosh()
	wheel_slips.fill(Vector2.ZERO)
	wheel_longitudinal_m_s.fill(0.0)
	wheel_slip_m_s.fill(0.0)
	wheel_loads.fill(0.0)
	last_kinematic_jacking_forces_n.fill(0.0)
	last_geometric_load_transfer_n.fill(0.0)
	last_roll_center_heights_m.fill(0.0)
	wheel_rotation_angles.fill(0.0)
	wheel_contact_points.fill(Vector3.ZERO)
	wheel_contact_normals.fill(Vector3.UP)
	wheel_surfaces.fill("Unknown")
	last_local_conditions = [{}, {}, {}, {}]
	last_puddle_depths_mm.fill(0.0)
	last_snow_patch_depths_mm.fill(0.0)
	last_contacts = [{}, {}, {}, {}]
	contact_query_count = 0
	contact_overlap_query_count = 0
	_collider_surface_cache.clear()
	brake_model.reset()
	for i in 4:
		tire_model.reset_patch(i)
		if i < wheel_visuals.size():
			wheel_visuals[i].rotation = Vector3.ZERO
	powertrain_model.current_gear = 0
	powertrain_model.engine_rpm = powertrain_model.idle_rpm
	powertrain_model.reset_shift()
	powertrain_model.engine_torque_nm = 0.0
	powertrain_model.engine_requested_torque_nm = 0.0
	powertrain_model.engine_attack_limited_torque_nm = 0.0
	powertrain_model.clutch_engagement = 0.0
	powertrain_model.clutch_torque_nm = 0.0
	powertrain_model.input_shaft_omega_rad_s = 0.0
	powertrain_model.reset_compliance()
	powertrain_model.clutch_slip_power_w = 0.0
	_prev_pt_chassis_omega_local = Vector3.ZERO
	_prev_pt_chassis_omega_valid = false


func _vector_from_document(value: Variant, fallback: Vector3) -> Vector3:
	if value is Array and value.size() >= 3:
		return Vector3(float(value[0]), float(value[1]), float(value[2]))
	if value is Dictionary:
		return Vector3(
			float(value.get("x", fallback.x)),
			float(value.get("y", fallback.y)),
			float(value.get("z", fallback.z)),
		)
	return fallback


func _solve_contact_wheel(
	index: int,
	dt: float,
	load_n: float,
	surface: String,
	vx: float,
	vy: float,
	spin: float,
	camber: float,
	pressure: float,
	carcass_temperature_c: float,
	water_mm: float = 0.0,
	snow_mm: float = 0.0,
	ground_c: float = 30.0,
	winter_layer_id: String = "",
	ice_mm: float = 0.0,
	snow_coverage: float = -1.0,
	ice_coverage: float = -1.0,
	loose_gravel_coverage: float = 0.0,
	mud_factor: float = 0.0,
) -> Dictionary:
	return tire_model.evaluate(
		index,
		load_n,
		surface,
		vx,
		vy,
		spin,
		wheel_radii[index],
		camber,
		thermal_model.cached_grip_factor[index] if thermal_model._resolved_configs_valid else thermal_model.tire_grip_factor(index),
		pressure,
		dt,
		carcass_temperature_c,
		water_mm,
		snow_mm,
		ground_c,
		winter_layer_id,
		ice_mm,
		snow_coverage,
		ice_coverage,
		loose_gravel_coverage,
		mud_factor,
		unsprung_rig.s_defl[index],
	)

# Apply only validated differential data. Full configure() resets the drivetrain.
func apply_differential_calibration(blocks: Dictionary, values: Dictionary) -> void:
	for key in blocks:
		setup_design_powertrain[key] = blocks[key].duplicate(true)
		domains.powertrain.powertrain[key] = blocks[key].duplicate(true)
	var defaults := RallySetupCatalog.defaults(domains)
	for key: String in defaults:
		if key.begins_with(RallySetupCatalog.DIFFERENTIAL_PREFIX) or key in ["garage.lsd", RallySetupCatalog.LSD_PRESET_PATH]:
			setup_design_values[key] = defaults[key]
			setup_values[key] = defaults[key]
	powertrain_model.apply_validated_differentials(values)
