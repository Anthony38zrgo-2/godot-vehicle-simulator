class_name VehicleSubstepOrchestrator
extends RefCounted
## Orquestador determinista de subpasos de física por vehículo (Fase 1 + Fase 2A).
##
## Centraliza:
##   - Grafo de dependencias de 7 fases validado al configurar.
##   - Reloj racional entero sin deriva sobre CLOCK_BASE = 1440 (divisible exacto
##     por 60, 90, 120, 180, 240, 360 y 480 Hz) con conservación exacta de
##     tiempo_integrado + tiempo_pendiente == tiempo_simulado.
##   - Separación explícita de intervalos (dt_mechanical, dt_tire, dt_powertrain, dt_thermal).
##   - Validación estricta de configuraciones compatibles y reinicio/reconfiguración atómica.
##   - Cero asignaciones en el bucle caliente de subpasos.

enum Phase {
	TICK_BEGIN = 0,
	SUBSTEP_PREDICT = 1,
	NORMAL_SOLVE = 2,
	STEERING_AND_TIRES = 3,
	MECHANICAL_CLOSE = 4,
	POWERTRAIN = 5,
	TICK_END = 6,
}

enum ClockId {
	TIRE = 0,
	POWERTRAIN = 1,
	TIRE_THERMAL = 2,
	ENGINE_THERMAL = 3,
	FUEL = 4,
}

const CLOCK_COUNT := 5
const CLOCK_BASE := 1440 # divisible exacto por 60, 90, 120, 180, 240, 360 y 480 Hz
const MAX_PLANNED_SUBSTEPS := 16
const NATIVE_STEP_SECONDS := 1.0 / 120.0
const NATIVE_STEP_EPS := 1.0e-8
const PERIOD_EPS := 1.0e-6

enum InvalidationReason {
	NONE = 0,
	COLD_CACHE = 1,
	CONTACT_RECOVERED = 2,
	SURFACE_CHANGED = 3,
	PUNCTURE = 4,
	PUDDLE_TRANSITION = 5,
	SNOW_TRANSITION = 6,
	MUD_TRANSITION = 7,
	PROFILE_CHANGED = 8,
	RECONFIGURE = 9,
	LOW_CACHED_LOAD = 10,
	LOAD_JUMP = 11,
	NORMAL_CHANGED = 12,
	PRESSURE_CHANGED = 13,
	LOCKUP_ONSET = 14,
	COUNT = 15,
}

const INVALIDATION_NAMES := [
	"none",
	"cold_cache",
	"contact_recovered",
	"surface_changed",
	"puncture",
	"puddle_transition",
	"snow_transition",
	"mud_transition",
	"profile_changed",
	"reconfigure",
	"low_cached_load",
	"load_jump",
	"normal_changed",
	"pressure_changed",
	"lockup_onset",
]

enum AdaptiveState {
	NORMAL = 0,
	VUELO = 1,
	PREATERRIZAJE = 2,
	IMPACTO = 3,
	ESTABILIZACION = 4,
}

const ADAPTIVE_STATE_NAMES := [
	"NORMAL",
	"VUELO",
	"PREATERRIZAJE",
	"IMPACTO",
	"ESTABILIZACION",
]

const PHASE_DEPENDENCY_EDGES := [
	[Phase.TICK_BEGIN, Phase.SUBSTEP_PREDICT],
	[Phase.SUBSTEP_PREDICT, Phase.NORMAL_SOLVE],
	[Phase.NORMAL_SOLVE, Phase.STEERING_AND_TIRES],
	[Phase.STEERING_AND_TIRES, Phase.MECHANICAL_CLOSE],
	[Phase.MECHANICAL_CLOSE, Phase.POWERTRAIN],
	[Phase.POWERTRAIN, Phase.TICK_END],
]

# Orden topológico resuelto al configurar (preasignado).
var phase_order := PackedInt32Array()
var graph_valid: bool = false
var config_valid: bool = false
var config_error: String = ""

# Configuración sincronizada desde el vehículo.
var configured_substeps_per_tick: int = 0
var configured_substep_hz: int = 120
var configured_powertrain_hz: int = 120
var configured_tangential_tire_hz: int = 120
var maximum_substep_seconds: float = 0.002
var tire_thermal_hz: int = 60
var engine_thermal_hz: int = 60
var fuel_hz: int = 120
var tire_thermal_period_s: float = 1.0 / 60.0
var engine_thermal_period_s: float = 1.0 / 60.0
var fuel_period_s: float = 1.0 / 120.0
var _config_ready: bool = false

# Plan resuelto del tick actual (campos escalares y buffers preasignados, cero asignaciones).
var dt_tick: float = 0.0
var base_tick_hz: int = 120
var mechanical_hz: int = 120
var mechanical_step_units: int = 12
var tick_step_units: int = 12
var substep_count: int = 1
var dt_mechanical: float = NATIVE_STEP_SECONDS
var effective_substep_hz: float = 120.0
var powertrain_substeps: int = 1
var powertrain_stride: int = 1
var dt_powertrain: float = NATIVE_STEP_SECONDS
var tire_stride: int = 1
var dt_tire: float = NATIVE_STEP_SECONDS
var native_schedule_eligible: bool = true
var rational_clocks_active: bool = true
var tire_cache_enabled: bool = false

# Estado de reloj racional por subsistema (tamaño CLOCK_COUNT, cero asignaciones).
var _clock_target_hz := PackedInt32Array()
var _clock_phase := PackedInt32Array()
var _clock_pending_s := PackedFloat64Array()
var _clock_integrated_s := PackedFloat64Array()
var _clock_eval_count := PackedInt32Array()
var _clock_early_count := PackedInt32Array()
var _clock_last_hits := PackedInt32Array()
var _clock_last_dt := PackedFloat64Array()

# Umbrales continuos opcionales de invalidación de caché (Fase 4, 0.0 = desactivados por defecto).
var cache_fz_rel_threshold: float = 0.0
var cache_normal_cos_threshold: float = 0.0
var cache_pressure_rel_threshold: float = 0.0
var cache_lockup_spin_threshold: float = 0.0

# Estado centralizado de validez de caché tangencial por rueda (Fase 2B + Fase 4, cero asignaciones).
var _cache_wheel_valid := PackedByteArray()
var _cache_wheel_loaded := PackedByteArray()
var _cache_wheel_puddle := PackedByteArray()
var _cache_wheel_snow := PackedByteArray()
var _cache_wheel_mud := PackedByteArray()
var _cache_wheel_puncture_loss := PackedFloat64Array()
var _cache_wheel_normal := PackedVector3Array()
var _cache_wheel_pressure_kpa := PackedFloat64Array()
var _cache_wheel_locked := PackedByteArray()
var _cache_wheel_surface: Array[String] = ["", "", "", ""]
var _invalidation_counts := PackedInt32Array()
var last_invalidation_reason: int = InvalidationReason.NONE
var contact_lost_invalidations: int = 0
var _last_planned_mech_hz: int = 0
var _last_planned_tire_hz: int = 0
var _pending_profile_invalidation: bool = false

# Contadores de reconfiguración y pausas/reinicios.
var reconfigure_count: int = 0
var reset_count: int = 0
var pending_cache_invalidation: bool = false

# Reloj local del vehículo y planificación unificada de contactos (Fase 5).
var vehicle_tick_index: int = -1
var contact_landing_full_ticks: int = 0
var last_contact_tick_index: int = -1

# Máquina de estados de resolución adaptativa (Fase 5, activada por el vehículo al iniciar).
var adaptive_substeps_enabled: bool = false
var adaptive_elevated_mech_hz: int = 240
var adaptive_elevated_tire_hz: int = 240
var adaptive_elevated_pt_hz: int = 240
var adaptive_pre_arm_lead_s: float = 0.06
var adaptive_impact_hold_ticks: int = 6
var adaptive_min_hold_ticks: int = 18
var adaptive_min_stable_ticks: int = 8
var adaptive_max_v_rel_exit: float = 0.25
var adaptive_max_dfz_rate_exit: float = 12000.0
var adaptive_predictive_ray_length_m: float = 2.5
var adaptive_record_transitions: bool = false

var adaptive_state: int = AdaptiveState.NORMAL
var adaptive_state_ticks: int = 0
var adaptive_elevated_ticks: int = 0
var adaptive_stable_ticks: int = 0
var _adaptive_prev_grounded_mask: int = 0
var _adaptive_has_prev_sample: bool = false
var _adaptive_prev_fz := PackedFloat64Array()

# Diagnóstico de resolución adaptativa (cero asignaciones si adaptive_record_transitions == false).
var adaptive_ticks_at_120hz: int = 0
var adaptive_ticks_at_240hz: int = 0
var adaptive_pre_armed_landings: int = 0
var adaptive_late_impact_detections: int = 0
var adaptive_predictive_ray_calls: int = 0
var adaptive_transitions_count: int = 0
var adaptive_last_tti_s: float = INF
var adaptive_last_late_impact_v_down: float = 0.0
var adaptive_transition_log: Array[Dictionary] = []

# Decisiones legadas por subpaso (para comparación sombra de Fase 1).
var substep_run_tangential := PackedByteArray()

# Contadores de comparación en modo sombra (Fase 1).
var shadow_tick_comparisons: int = 0
var shadow_substep_comparisons: int = 0
var shadow_mismatches: int = 0
var first_shadow_mismatch: String = ""


func _init() -> void:
	substep_run_tangential.resize(MAX_PLANNED_SUBSTEPS)
	substep_run_tangential.fill(1)
	_clock_target_hz.resize(CLOCK_COUNT)
	_clock_phase.resize(CLOCK_COUNT)
	_clock_pending_s.resize(CLOCK_COUNT)
	_clock_integrated_s.resize(CLOCK_COUNT)
	_clock_eval_count.resize(CLOCK_COUNT)
	_clock_early_count.resize(CLOCK_COUNT)
	_clock_last_hits.resize(CLOCK_COUNT)
	_clock_last_dt.resize(CLOCK_COUNT)
	_clock_target_hz[ClockId.TIRE] = 120
	_clock_target_hz[ClockId.POWERTRAIN] = 120
	_clock_target_hz[ClockId.TIRE_THERMAL] = 60
	_clock_target_hz[ClockId.ENGINE_THERMAL] = 60
	_clock_target_hz[ClockId.FUEL] = 120
	_cache_wheel_valid.resize(4)
	_cache_wheel_loaded.resize(4)
	_cache_wheel_puddle.resize(4)
	_cache_wheel_snow.resize(4)
	_cache_wheel_mud.resize(4)
	_cache_wheel_puncture_loss.resize(4)
	_cache_wheel_normal.resize(4)
	_cache_wheel_pressure_kpa.resize(4)
	_cache_wheel_locked.resize(4)
	_invalidation_counts.resize(InvalidationReason.COUNT)
	_adaptive_prev_fz.resize(4)
	_adaptive_prev_fz.fill(0.0)
	_clear_cache_state()
	_clear_clocks()
	_clear_adaptive_state()
	_build_phase_order()


func _clear_cache_state() -> void:
	_cache_wheel_valid.fill(0)
	_cache_wheel_loaded.fill(0)
	_cache_wheel_puddle.fill(0)
	_cache_wheel_snow.fill(0)
	_cache_wheel_mud.fill(0)
	_cache_wheel_puncture_loss.fill(0.0)
	_cache_wheel_normal.fill(Vector3.UP)
	_cache_wheel_pressure_kpa.fill(0.0)
	_cache_wheel_locked.fill(0)
	for i in 4:
		_cache_wheel_surface[i] = ""
	_invalidation_counts.fill(0)
	last_invalidation_reason = InvalidationReason.NONE
	contact_lost_invalidations = 0
	_last_planned_mech_hz = 0
	_last_planned_tire_hz = 0
	_pending_profile_invalidation = false


static func is_compatible_mechanical_hz(hz: int) -> bool:
	return hz > 0 and (CLOCK_BASE % hz) == 0


func _clear_clocks() -> void:
	_clock_phase.fill(0)
	_clock_pending_s.fill(0.0)
	_clock_integrated_s.fill(0.0)
	_clock_eval_count.fill(0)
	_clock_early_count.fill(0)
	_clock_last_hits.fill(0)
	_clock_last_dt.fill(0.0)


func _clear_adaptive_state() -> void:
	adaptive_state = AdaptiveState.NORMAL
	adaptive_state_ticks = 0
	adaptive_elevated_ticks = 0
	adaptive_stable_ticks = 0
	_adaptive_prev_grounded_mask = 0
	_adaptive_has_prev_sample = false
	_adaptive_prev_fz.fill(0.0)
	adaptive_ticks_at_120hz = 0
	adaptive_ticks_at_240hz = 0
	adaptive_pre_armed_landings = 0
	adaptive_late_impact_detections = 0
	adaptive_predictive_ray_calls = 0
	adaptive_transitions_count = 0
	adaptive_last_tti_s = INF
	adaptive_last_late_impact_v_down = 0.0
	adaptive_transition_log.clear()


func invalidate_contact_schedule() -> void:
	contact_landing_full_ticks = 0
	last_contact_tick_index = -1


func advance_vehicle_tick() -> int:
	vehicle_tick_index += 1
	return vehicle_tick_index


func resolve_fixed_60_held_mask(
	fixed_60_enabled: bool,
	tandem_enabled: bool,
	base_physics_hz: int,
	descending_fast: bool,
) -> int:
	if not fixed_60_enabled or tandem_enabled or base_physics_hz != 120:
		last_contact_tick_index = -1
		return 0
	if descending_fast:
		contact_landing_full_ticks = 8
	var held := 0
	if contact_landing_full_ticks > 0:
		contact_landing_full_ticks -= 1
	elif last_contact_tick_index >= 0 and vehicle_tick_index == last_contact_tick_index + 1:
		held = 0b1001 if (vehicle_tick_index & 1) == 0 else 0b0110
	last_contact_tick_index = vehicle_tick_index
	return held


func _set_adaptive_state(next_state: int, reason: String) -> void:
	if next_state == adaptive_state:
		return
	var prev_state := adaptive_state
	adaptive_state = next_state
	adaptive_state_ticks = 0
	if next_state == AdaptiveState.NORMAL or next_state == AdaptiveState.VUELO:
		adaptive_elevated_ticks = 0
		adaptive_stable_ticks = 0
	elif prev_state == AdaptiveState.NORMAL or prev_state == AdaptiveState.VUELO:
		adaptive_elevated_ticks = 0
		adaptive_stable_ticks = 0
	adaptive_transitions_count += 1
	if adaptive_record_transitions:
		adaptive_transition_log.append({
			"tick": vehicle_tick_index,
			"from": ADAPTIVE_STATE_NAMES[prev_state],
			"to": ADAPTIVE_STATE_NAMES[next_state],
			"reason": reason,
		})


func is_adaptive_elevated() -> bool:
	return (
		adaptive_substeps_enabled
		and (
			adaptive_state == AdaptiveState.PREATERRIZAJE
			or adaptive_state == AdaptiveState.IMPACTO
			or adaptive_state == AdaptiveState.ESTABILIZACION
		)
	)


func update_adaptive_fsm(
	dt: float,
	grounded_mask: int,
	wheel_loads: Array[float],
	wheel_v_rel: PackedFloat64Array,
	max_corner_down_speed: float,
	body_impact_active: bool,
	predicted_tti_s: float,
) -> void:
	if not adaptive_substeps_enabled:
		return
	adaptive_last_tti_s = predicted_tti_s
	var all_airborne := (grounded_mask == 0)
	var any_grounded := not all_airborne
	var descending := max_corner_down_speed > 0.5
	var any_contact_transition := _adaptive_has_prev_sample and (grounded_mask != _adaptive_prev_grounded_mask)
	var max_abs_v_rel := 0.0
	var max_dfz_rate := 0.0
	var inv_dt := 1.0 / maxf(dt, 1.0e-5)
	for i in 4:
		var v_abs := absf(wheel_v_rel[i]) if i < wheel_v_rel.size() else 0.0
		if v_abs > max_abs_v_rel:
			max_abs_v_rel = v_abs
		var fz_i := float(wheel_loads[i]) if i < wheel_loads.size() else 0.0
		if _adaptive_has_prev_sample and ((grounded_mask & (1 << i)) != 0):
			var dfz_r := absf(fz_i - _adaptive_prev_fz[i]) * inv_dt
			if dfz_r > max_dfz_rate:
				max_dfz_rate = dfz_r
		_adaptive_prev_fz[i] = fz_i
	_adaptive_prev_grounded_mask = grounded_mask
	_adaptive_has_prev_sample = true

	adaptive_state_ticks += 1
	if is_adaptive_elevated():
		adaptive_elevated_ticks += 1

	match adaptive_state:
		AdaptiveState.NORMAL:
			if all_airborne:
				_set_adaptive_state(AdaptiveState.VUELO, "all_airborne")
				if descending and predicted_tti_s <= adaptive_pre_arm_lead_s:
					adaptive_pre_armed_landings += 1
					_set_adaptive_state(AdaptiveState.PREATERRIZAJE, "predictive_ray_immediate")
			elif body_impact_active or (any_contact_transition and max_corner_down_speed > 2.5):
				adaptive_late_impact_detections += 1
				adaptive_last_late_impact_v_down = max_corner_down_speed
				_set_adaptive_state(AdaptiveState.IMPACTO, "sudden_impact")
		AdaptiveState.VUELO:
			if any_grounded or body_impact_active:
				adaptive_late_impact_detections += 1
				adaptive_last_late_impact_v_down = max_corner_down_speed
				_set_adaptive_state(AdaptiveState.IMPACTO, "late_touchdown")
			elif descending and predicted_tti_s <= adaptive_pre_arm_lead_s:
				adaptive_pre_armed_landings += 1
				_set_adaptive_state(AdaptiveState.PREATERRIZAJE, "predictive_ray")
		AdaptiveState.PREATERRIZAJE:
			if any_grounded or body_impact_active:
				_set_adaptive_state(AdaptiveState.IMPACTO, "pre_armed_touchdown")
			elif not descending and predicted_tti_s > adaptive_pre_arm_lead_s * 2.5 and adaptive_state_ticks >= 6:
				_set_adaptive_state(AdaptiveState.VUELO, "false_alarm")
		AdaptiveState.IMPACTO:
			if all_airborne and adaptive_state_ticks >= 4:
				_set_adaptive_state(AdaptiveState.VUELO, "rebound_airborne")
			elif adaptive_state_ticks >= adaptive_impact_hold_ticks and not body_impact_active and not any_contact_transition:
				_set_adaptive_state(AdaptiveState.ESTABILIZACION, "impact_damped")
		AdaptiveState.ESTABILIZACION:
			if all_airborne:
				_set_adaptive_state(AdaptiveState.VUELO, "rebound_airborne")
			elif body_impact_active or (any_contact_transition and max_corner_down_speed > 2.0):
				_set_adaptive_state(AdaptiveState.IMPACTO, "secondary_impact")
			else:
				var exit_ready := (
					adaptive_elevated_ticks >= adaptive_min_hold_ticks
					and max_abs_v_rel <= adaptive_max_v_rel_exit
					and max_dfz_rate <= adaptive_max_dfz_rate_exit
					and not any_contact_transition
					and not body_impact_active
				)
				if exit_ready:
					adaptive_stable_ticks += 1
					if adaptive_stable_ticks >= adaptive_min_stable_ticks:
						_set_adaptive_state(AdaptiveState.NORMAL, "stabilized")
				else:
					adaptive_stable_ticks = 0

	if is_adaptive_elevated():
		adaptive_ticks_at_240hz += 1
	else:
		adaptive_ticks_at_120hz += 1


func _build_phase_order() -> void:
	var n := 7
	var in_degree := PackedInt32Array()
	in_degree.resize(n)
	in_degree.fill(0)
	for edge in PHASE_DEPENDENCY_EDGES:
		in_degree[int(edge[1])] += 1
	var order := PackedInt32Array()
	var queue := PackedInt32Array()
	for node in n:
		if in_degree[node] == 0:
			queue.append(node)
	var head := 0
	while head < queue.size():
		var cur := queue[head]
		head += 1
		order.append(cur)
		for edge in PHASE_DEPENDENCY_EDGES:
			if int(edge[0]) == cur:
				var nxt := int(edge[1])
				in_degree[nxt] -= 1
				if in_degree[nxt] == 0:
					queue.append(nxt)
	graph_valid = order.size() == n
	phase_order = order


func configure(
	substeps_per_tick: int,
	substep_hz: int,
	powertrain_hz: int,
	tangential_tire_hz: int,
	max_substep_s: float,
	tire_thermal_period: float = 1.0 / 60.0,
	engine_thermal_period: float = 1.0 / 60.0,
	fuel_period: float = 1.0 / 120.0,
) -> bool:
	config_error = ""
	if not graph_valid:
		config_valid = false
		config_error = "Invalid or cyclic phase dependency graph"
		_config_ready = false
		return false
	if substeps_per_tick < 0:
		config_valid = false
		config_error = "Negative substeps_per_tick=%d" % substeps_per_tick
		_config_ready = false
		return false
	if substeps_per_tick == 0 and substep_hz > 0 and not is_compatible_mechanical_hz(substep_hz):
		config_valid = false
		config_error = "Incompatible substep_hz=%d (must divide CLOCK_BASE=%d)" % [substep_hz, CLOCK_BASE]
		_config_ready = false
		return false
	if powertrain_hz <= 0 or tangential_tire_hz <= 0:
		config_valid = false
		config_error = "Non-positive target frequency powertrain=%d tire=%d" % [powertrain_hz, tangential_tire_hz]
		_config_ready = false
		return false

	configured_substeps_per_tick = substeps_per_tick
	configured_substep_hz = substep_hz
	configured_powertrain_hz = powertrain_hz
	configured_tangential_tire_hz = tangential_tire_hz
	maximum_substep_seconds = maxf(max_substep_s, 0.0005)
	tire_thermal_period_s = maxf(tire_thermal_period, 1.0e-5)
	engine_thermal_period_s = maxf(engine_thermal_period, 1.0e-5)
	fuel_period_s = maxf(fuel_period, 1.0e-5)
	tire_thermal_hz = maxi(1, roundi(1.0 / tire_thermal_period_s))
	engine_thermal_hz = maxi(1, roundi(1.0 / engine_thermal_period_s))
	fuel_hz = maxi(1, roundi(1.0 / fuel_period_s))

	_clock_target_hz[ClockId.TIRE] = configured_tangential_tire_hz
	_clock_target_hz[ClockId.POWERTRAIN] = configured_powertrain_hz
	_clock_target_hz[ClockId.TIRE_THERMAL] = tire_thermal_hz
	_clock_target_hz[ClockId.ENGINE_THERMAL] = engine_thermal_hz
	_clock_target_hz[ClockId.FUEL] = fuel_hz

	config_valid = true
	_config_ready = true
	return true


func sync_config(
	substeps_per_tick: int,
	substep_hz: int,
	powertrain_hz: int,
	tangential_tire_hz: int,
	max_substep_s: float,
) -> bool:
	if (
		_config_ready
		and configured_substeps_per_tick == substeps_per_tick
		and configured_substep_hz == substep_hz
		and configured_powertrain_hz == powertrain_hz
		and configured_tangential_tire_hz == tangential_tire_hz
		and absf(maximum_substep_seconds - maxf(max_substep_s, 0.0005)) <= 1.0e-9
	):
		return config_valid
	return configure(
		substeps_per_tick,
		substep_hz,
		powertrain_hz,
		tangential_tire_hz,
		max_substep_s,
		tire_thermal_period_s,
		engine_thermal_period_s,
		fuel_period_s,
	)


func on_reconfigure() -> void:
	reconfigure_count += 1
	pending_cache_invalidation = true
	_cache_wheel_valid.fill(0)


func consume_pending_cache_invalidation() -> bool:
	var was_pending := pending_cache_invalidation
	pending_cache_invalidation = false
	return was_pending


func reset() -> void:
	reset_count += 1
	dt_tick = 0.0
	base_tick_hz = 120
	mechanical_hz = 120
	mechanical_step_units = CLOCK_BASE / 120
	tick_step_units = CLOCK_BASE / 120
	substep_count = 1
	dt_mechanical = NATIVE_STEP_SECONDS
	effective_substep_hz = 120.0
	powertrain_substeps = 1
	powertrain_stride = 1
	dt_powertrain = NATIVE_STEP_SECONDS
	tire_stride = 1
	dt_tire = NATIVE_STEP_SECONDS
	native_schedule_eligible = true
	tire_cache_enabled = false
	pending_cache_invalidation = false
	substep_run_tangential.fill(1)
	vehicle_tick_index = -1
	invalidate_contact_schedule()
	_clear_cache_state()
	_clear_clocks()
	_clear_adaptive_state()


func reset_shadow_stats() -> void:
	shadow_tick_comparisons = 0
	shadow_substep_comparisons = 0
	shadow_mismatches = 0
	first_shadow_mismatch = ""


## Prepara el plan del tick sin asignar memoria.
## Devuelve false si la frecuencia mecánica resultante es incompatible con CLOCK_BASE.
func prepare_tick(dt: float, base_physics_hz: int) -> bool:
	if dt <= 0.0 or base_physics_hz <= 0:
		config_error = "Non-positive dt=%.6f or base_physics_hz=%d" % [dt, base_physics_hz]
		return false

	dt_tick = dt
	base_tick_hz = base_physics_hz
	var eff_substeps_per_tick := configured_substeps_per_tick
	var eff_substep_hz := configured_substep_hz
	var eff_tire_hz := configured_tangential_tire_hz
	var eff_pt_hz := configured_powertrain_hz
	if is_adaptive_elevated():
		eff_substeps_per_tick = 0
		eff_substep_hz = adaptive_elevated_mech_hz
		eff_tire_hz = adaptive_elevated_tire_hz
		eff_pt_hz = adaptive_elevated_pt_hz
	_clock_target_hz[ClockId.TIRE] = eff_tire_hz
	_clock_target_hz[ClockId.POWERTRAIN] = eff_pt_hz

	var target_count := 1
	if eff_substeps_per_tick > 0:
		target_count = eff_substeps_per_tick
	elif eff_substep_hz > 0:
		if eff_substep_hz < base_physics_hz or (eff_substep_hz % base_physics_hz) != 0:
			config_error = "substep_hz=%d is not an integer multiple of base_physics_hz=%d" % [eff_substep_hz, base_physics_hz]
			return false
		target_count = eff_substep_hz / base_physics_hz
	else:
		target_count = maxi(1, ceili((dt - 1.0e-5) / maximum_substep_seconds))

	var resolved_mech_hz := base_physics_hz * target_count
	if not is_compatible_mechanical_hz(base_physics_hz) or not is_compatible_mechanical_hz(resolved_mech_hz):
		config_error = "Incompatible tick/mechanical Hz (%d / %d) for CLOCK_BASE=%d" % [base_physics_hz, resolved_mech_hz, CLOCK_BASE]
		return false

	# Un cierre mecánico solo puede consumir una evaluación Brush. Subdividir
	# cada paso completo antes de avanzar los relojes, sin cambiar el tick de
	# Godot ni el objetivo del tren motriz. Conservar la malla original.
	if eff_tire_hz > resolved_mech_hz:
		if eff_tire_hz > CLOCK_BASE:
			config_error = "Tire frequency %d exceeds clock base %d" % [eff_tire_hz, CLOCK_BASE]
			return false
		var factor := ceili(float(eff_tire_hz) / resolved_mech_hz)
		while not is_compatible_mechanical_hz(resolved_mech_hz * factor):
			factor += 1
		target_count *= factor
		resolved_mech_hz *= factor
	substep_count = target_count
	mechanical_hz = resolved_mech_hz
	if _last_planned_mech_hz > 0 and (_last_planned_mech_hz != mechanical_hz or _last_planned_tire_hz != eff_tire_hz):
		_pending_profile_invalidation = true
		_cache_wheel_valid.fill(0)
	_last_planned_mech_hz = mechanical_hz
	_last_planned_tire_hz = eff_tire_hz
	tire_cache_enabled = eff_tire_hz < mechanical_hz
	tick_step_units = CLOCK_BASE / base_physics_hz
	mechanical_step_units = CLOCK_BASE / resolved_mech_hz
	dt_mechanical = dt / float(substep_count)
	effective_substep_hz = 1.0 / maxf(dt_mechanical, 0.0001)
	powertrain_substeps = maxi(1, roundi(float(eff_pt_hz) / effective_substep_hz))
	powertrain_stride = (
		maxi(1, roundi(effective_substep_hz / maxf(float(eff_pt_hz), 1.0)))
		if float(eff_pt_hz) < effective_substep_hz
		else 1
	)
	dt_powertrain = (
		dt_mechanical / float(powertrain_substeps)
		if powertrain_substeps > 1
		else dt_mechanical * float(powertrain_stride)
	)
	tire_stride = maxi(1, roundi(effective_substep_hz / maxf(float(eff_tire_hz), 1.0)))
	dt_tire = dt_mechanical * float(tire_stride)
	native_schedule_eligible = (
		dt_mechanical > 0.0
		and substep_count >= 1
	)

	if substep_count > substep_run_tangential.size():
		substep_run_tangential.resize(substep_count)
	for idx in substep_count:
		substep_run_tangential[idx] = 1 if (idx % tire_stride) == 0 else 0
	return true


## Avanza un reloj racional individual y devuelve el número de evaluaciones debidas (0, 1 o >1).
func advance_clock(clock_id: int, step_dt: float, step_units: int) -> int:
	if step_dt <= 0.0 or step_units <= 0:
		_clock_last_hits[clock_id] = 0
		_clock_last_dt[clock_id] = 0.0
		return 0
	_clock_pending_s[clock_id] += step_dt
	var phase := _clock_phase[clock_id] + _clock_target_hz[clock_id] * step_units
	if phase < CLOCK_BASE:
		_clock_phase[clock_id] = phase
		_clock_last_hits[clock_id] = 0
		_clock_last_dt[clock_id] = 0.0
		return 0
	var hits := phase / CLOCK_BASE
	_clock_phase[clock_id] = phase - hits * CLOCK_BASE
	var elapsed := _clock_pending_s[clock_id]
	var dt_per_hit := elapsed / float(hits)
	_clock_integrated_s[clock_id] += elapsed
	_clock_pending_s[clock_id] = 0.0
	_clock_eval_count[clock_id] += hits
	_clock_last_hits[clock_id] = hits
	_clock_last_dt[clock_id] = dt_per_hit
	return hits


## Adelanta una evaluación por evento físico (aterrizaje, cambio de superficie, caché fría)
## descontando el tiempo real acumulado desde la última ejecución y conservando el balance total.
func trigger_early_eval(clock_id: int) -> float:
	var elapsed := _clock_pending_s[clock_id]
	if elapsed <= 0.0:
		return 0.0
	_clock_integrated_s[clock_id] += elapsed
	_clock_pending_s[clock_id] = 0.0
	_clock_phase[clock_id] = 0
	_clock_eval_count[clock_id] += 1
	_clock_early_count[clock_id] += 1
	_clock_last_hits[clock_id] = 1
	_clock_last_dt[clock_id] = elapsed
	return elapsed


## Avanza los relojes de nivel de subpaso mecánico (neumáticos, tren motriz, térmico de rueda).
func advance_substep_clocks() -> void:
	advance_clock(ClockId.TIRE, dt_mechanical, mechanical_step_units)
	advance_clock(ClockId.POWERTRAIN, dt_mechanical, mechanical_step_units)
	advance_clock(ClockId.TIRE_THERMAL, dt_mechanical, mechanical_step_units)


## Avanza los relojes de final de tick (térmico de motor, combustible).
func advance_tick_end_clocks() -> void:
	advance_clock(ClockId.ENGINE_THERMAL, dt_tick, tick_step_units)
	advance_clock(ClockId.FUEL, dt_tick, tick_step_units)


func clock_hits(clock_id: int) -> int:
	return _clock_last_hits[clock_id]


func clock_dt(clock_id: int) -> float:
	return _clock_last_dt[clock_id]


func clock_pending_s(clock_id: int) -> float:
	return _clock_pending_s[clock_id]


func clock_integrated_s(clock_id: int) -> float:
	return _clock_integrated_s[clock_id]


func clock_eval_count(clock_id: int) -> int:
	return _clock_eval_count[clock_id]


func clock_early_count(clock_id: int) -> int:
	return _clock_early_count[clock_id]


func clock_phase(clock_id: int) -> int:
	return _clock_phase[clock_id]


## Evalúa validez estructural de caché por rueda (Fase 2B) y decide la evaluación conjunta
## de las 4 ruedas para el subpaso actual. Devuelve el motivo de invalidación (0 = NONE).
func inspect_wheel_cache_invalidation(
	wheel_index: int,
	loaded: bool,
	cached_valid: bool,
	cached_fz_n: float,
	surface: String,
	has_puddle: bool,
	has_snow: bool,
	has_mud: bool,
	puncture_loss: float,
	normal_load: float = 0.0,
	contact_normal: Vector3 = Vector3.UP,
	pressure_kpa: float = 0.0,
	wheel_spin_abs: float = 0.0,
	ground_speed: float = 0.0,
) -> int:
	if not loaded:
		if _cache_wheel_loaded[wheel_index] != 0:
			contact_lost_invalidations += 1
		_cache_wheel_loaded[wheel_index] = 0
		_cache_wheel_valid[wheel_index] = 0
		_cache_wheel_locked[wheel_index] = 0
		return InvalidationReason.NONE
	if pending_cache_invalidation:
		return InvalidationReason.RECONFIGURE
	if _pending_profile_invalidation:
		return InvalidationReason.PROFILE_CHANGED
	if _cache_wheel_loaded[wheel_index] == 0:
		return InvalidationReason.CONTACT_RECOVERED
	if _cache_wheel_valid[wheel_index] == 0 or not cached_valid:
		return InvalidationReason.COLD_CACHE
	if cached_fz_n <= 1.0:
		return InvalidationReason.LOW_CACHED_LOAD
	if surface != _cache_wheel_surface[wheel_index]:
		return InvalidationReason.SURFACE_CHANGED
	if absf(puncture_loss - _cache_wheel_puncture_loss[wheel_index]) > 1.0e-4:
		return InvalidationReason.PUNCTURE
	if (1 if has_puddle else 0) != _cache_wheel_puddle[wheel_index]:
		return InvalidationReason.PUDDLE_TRANSITION
	if (1 if has_snow else 0) != _cache_wheel_snow[wheel_index]:
		return InvalidationReason.SNOW_TRANSITION
	if (1 if has_mud else 0) != _cache_wheel_mud[wheel_index]:
		return InvalidationReason.MUD_TRANSITION
	if cache_fz_rel_threshold > 0.0 and absf(normal_load - cached_fz_n) > cached_fz_n * cache_fz_rel_threshold:
		return InvalidationReason.LOAD_JUMP
	if cache_normal_cos_threshold > 0.0 and contact_normal.dot(_cache_wheel_normal[wheel_index]) < cache_normal_cos_threshold:
		return InvalidationReason.NORMAL_CHANGED
	if (
		cache_pressure_rel_threshold > 0.0
		and _cache_wheel_pressure_kpa[wheel_index] > 1.0
		and absf(pressure_kpa - _cache_wheel_pressure_kpa[wheel_index]) > _cache_wheel_pressure_kpa[wheel_index] * cache_pressure_rel_threshold
	):
		return InvalidationReason.PRESSURE_CHANGED
	if (
		cache_lockup_spin_threshold > 0.0
		and ground_speed > 3.0
		and _cache_wheel_locked[wheel_index] == 0
		and wheel_spin_abs < cache_lockup_spin_threshold
	):
		return InvalidationReason.LOCKUP_ONSET
	return InvalidationReason.NONE


func record_invalidation(reason: int) -> void:
	if reason > InvalidationReason.NONE and reason < InvalidationReason.COUNT:
		_invalidation_counts[reason] += 1
		last_invalidation_reason = reason


func clear_pending_global_invalidations() -> void:
	pending_cache_invalidation = false
	_pending_profile_invalidation = false


func commit_wheel_cache_state(
	wheel_index: int,
	loaded: bool,
	surface: String,
	has_puddle: bool,
	has_snow: bool,
	has_mud: bool,
	puncture_loss: float,
	contact_normal: Vector3 = Vector3.UP,
	pressure_kpa: float = 0.0,
	wheel_spin_abs: float = 0.0,
) -> void:
	if not loaded:
		_cache_wheel_loaded[wheel_index] = 0
		_cache_wheel_valid[wheel_index] = 0
		_cache_wheel_locked[wheel_index] = 0
		return
	_cache_wheel_loaded[wheel_index] = 1
	_cache_wheel_valid[wheel_index] = 1
	_cache_wheel_surface[wheel_index] = surface
	_cache_wheel_puddle[wheel_index] = 1 if has_puddle else 0
	_cache_wheel_snow[wheel_index] = 1 if has_snow else 0
	_cache_wheel_mud[wheel_index] = 1 if has_mud else 0
	_cache_wheel_puncture_loss[wheel_index] = puncture_loss
	_cache_wheel_normal[wheel_index] = contact_normal
	_cache_wheel_pressure_kpa[wheel_index] = pressure_kpa
	_cache_wheel_locked[wheel_index] = (
		1
		if (cache_lockup_spin_threshold > 0.0 and wheel_spin_abs < cache_lockup_spin_threshold)
		else 0
	)


func invalidation_count(reason: int) -> int:
	if reason >= 0 and reason < InvalidationReason.COUNT:
		return _invalidation_counts[reason]
	return 0


func get_invalidation_counts() -> Dictionary:
	var out := {}
	for r in range(1, InvalidationReason.COUNT):
		var c := _invalidation_counts[r]
		if c > 0:
			out[INVALIDATION_NAMES[r]] = c
	if contact_lost_invalidations > 0:
		out["contact_lost"] = contact_lost_invalidations
	return out


func should_run_tangential(substep_index: int) -> bool:
	if rational_clocks_active:
		return _clock_last_hits[ClockId.TIRE] > 0
	return substep_run_tangential[substep_index] != 0


func should_run_powertrain_direct() -> bool:
	return powertrain_substeps > 1 or powertrain_stride <= 1


func should_flush_powertrain_strided(accumulated_samples: int) -> bool:
	return accumulated_samples >= powertrain_stride


func should_run_tire_thermal(elapsed_s: float) -> bool:
	if rational_clocks_active:
		return _clock_last_hits[ClockId.TIRE_THERMAL] > 0
	return elapsed_s + PERIOD_EPS >= tire_thermal_period_s


func should_run_engine_thermal(elapsed_s: float) -> bool:
	if rational_clocks_active:
		return _clock_last_hits[ClockId.ENGINE_THERMAL] > 0
	return elapsed_s + PERIOD_EPS >= engine_thermal_period_s


func should_flush_fuel(elapsed_s: float) -> bool:
	if rational_clocks_active:
		return _clock_last_hits[ClockId.FUEL] > 0
	return elapsed_s + PERIOD_EPS >= fuel_period_s


func compare_shadow_tick(
	legacy_count: int,
	legacy_h: float,
	legacy_pt_substeps: int,
	legacy_pt_stride: int,
	legacy_h_pt: float,
	legacy_tire_stride: int,
	legacy_dt_tire: float,
) -> bool:
	shadow_tick_comparisons += 1
	var matched := (
		substep_count == legacy_count
		and absf(dt_mechanical - legacy_h) <= 1.0e-12
		and powertrain_substeps == legacy_pt_substeps
		and powertrain_stride == legacy_pt_stride
		and absf(dt_powertrain - legacy_h_pt) <= 1.0e-12
		and tire_stride == legacy_tire_stride
		and absf(dt_tire - legacy_dt_tire) <= 1.0e-12
	)
	if not matched:
		shadow_mismatches += 1
		if first_shadow_mismatch.is_empty():
			first_shadow_mismatch = (
				"tick_plan mismatch: count=%d/%d h=%.9f/%.9f pt=%d/%d stride=%d/%d h_pt=%.9f/%.9f tire_stride=%d/%d dt_tire=%.9f/%.9f"
				% [
					substep_count, legacy_count, dt_mechanical, legacy_h,
					powertrain_substeps, legacy_pt_substeps, powertrain_stride, legacy_pt_stride,
					dt_powertrain, legacy_h_pt, tire_stride, legacy_tire_stride, dt_tire, legacy_dt_tire,
				]
			)
	return matched


func compare_shadow_substep(
	substep_index: int,
	legacy_run_tangential: bool,
	legacy_native_schedule: bool,
	legacy_pt_direct: bool,
	legacy_tire_thermal_due: bool,
	tire_thermal_elapsed_s: float,
) -> bool:
	shadow_substep_comparisons += 1
	var plan_tangential := should_run_tangential(substep_index)
	var plan_pt_direct := should_run_powertrain_direct()
	var plan_tire_thermal := should_run_tire_thermal(tire_thermal_elapsed_s)
	var matched := (
		plan_tangential == legacy_run_tangential
		and native_schedule_eligible == legacy_native_schedule
		and plan_pt_direct == legacy_pt_direct
		and plan_tire_thermal == legacy_tire_thermal_due
	)
	if not matched:
		shadow_mismatches += 1
		if first_shadow_mismatch.is_empty():
			first_shadow_mismatch = (
				"substep[%d] mismatch: tang=%s/%s native_sched=%s/%s pt_direct=%s/%s tire_therm=%s/%s"
				% [
					substep_index,
					str(plan_tangential), str(legacy_run_tangential),
					str(native_schedule_eligible), str(legacy_native_schedule),
					str(plan_pt_direct), str(legacy_pt_direct),
					str(plan_tire_thermal), str(legacy_tire_thermal_due),
				]
			)
	return matched


func compare_shadow_tick_end(
	legacy_engine_thermal_due: bool,
	engine_thermal_elapsed_s: float,
	legacy_fuel_due: bool,
	fuel_elapsed_s: float,
) -> bool:
	var plan_eng := should_run_engine_thermal(engine_thermal_elapsed_s)
	var plan_fuel := should_flush_fuel(fuel_elapsed_s)
	var matched := (plan_eng == legacy_engine_thermal_due and plan_fuel == legacy_fuel_due)
	if not matched:
		shadow_mismatches += 1
		if first_shadow_mismatch.is_empty():
			first_shadow_mismatch = (
				"tick_end mismatch: engine_therm=%s/%s fuel=%s/%s"
				% [str(plan_eng), str(legacy_engine_thermal_due), str(plan_fuel), str(legacy_fuel_due)]
			)
	return matched
