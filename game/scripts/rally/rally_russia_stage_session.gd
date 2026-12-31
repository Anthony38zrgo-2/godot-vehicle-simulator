class_name RallyRussiaStageSession
extends Node3D

const _I18n := preload("res://scripts/ui/services/ui_localization_service.gd")

const STAGE_MANIFEST_PATH := "res://assets/rally/russia_stage1/manifest.json"
const FALLBACK_START_POSITION := Vector3(-2.18, -1.7963, -38.388)
const FALLBACK_START_HEADING := -0.0008558533301677789
const SPAWN_CLEARANCE_METRES := 0.02
const FALL_DISTANCE_BELOW_STAGE_METRES := 50.0
const RESCUE_PENALTY_MS := 30000
const RESCUE_FADE_OUT_S := 0.35
const RESCUE_BLACK_HOLD_S := 0.12
const RESCUE_FADE_IN_S := 0.35
const RESCUE_POST_COOLDOWN_S := 0.45
const RescueFadeOverlayScript := preload("res://scripts/rally/rally_rescue_fade_overlay.gd")
# Sesión genérica del evento de Rusia (Entrega 1): el track activo se
# resuelve por ID con RallyStageLoader. STAGE_MANIFEST_PATH queda como
# respaldo legado para la escena Stage 1 existente.
@export var track_id: String = "russia_stage1"
@export var stage_place: String = ""
@export var stage_country: String = ""
@export var practice_mode: bool = false
@export var event_seed: int = 0

@export var vehicle_path: NodePath
@export var input_controller_path: NodePath
@export var camera_rig_path: NodePath
@export var head_up_display_path: NodePath
@export var telemetry_recorder_path: NodePath
@export var track_collision_path: NodePath
@export var track_visual_path: NodePath
@export var garage_panel_path: NodePath = NodePath("RallyGaragePanel")
@export var weather_enabled: bool = true
@export var weather_season_path: String = "res://data/weather/russia_winter_overcast.tres"
@export var weather_start_weather: int = 0
@export var weather_speed_multiplier: float = 1.0
@export var selected_weather: String = "random"
@export var selected_livery_id: String = ""
@export var single_stage_weather: String = ""
@export var procedural_climate_override: int = -1
@export var procedural_regime_override: String = ""
@export var procedural_mode_override: String = ""
@export_group("Tropospheric Sky")
@export_range(0.0, 23.99) var sky_start_hour: float = 11.0
@export var weather_minutes_per_day: float = 24.0
@export var sky_exposure: float = 1.0
@export_group("Dreamcast Aesthetics")
@export var dreamcast_visual_mode: bool = true
@export_group("TCA")

var vehicle: RallyEscortVehicle
var input_controller: RallyVehicleInputController
var camera_rig: RallyChaseCameraRig
var head_up_display: RallyF1HeadUpDisplay
var telemetry_recorder: RallyTelemetryRecorder
var track_collision: RallyTrackCollisionBuilder
var track_visual: Node3D
var start_position: Vector3 = FALLBACK_START_POSITION
var start_heading: float = FALLBACK_START_HEADING
var elapsed_seconds: float = 0.0
var session_ready: bool = false
var pause_inventory: CanvasLayer
var tire_tuner: CanvasLayer
var stage_transition_running: bool = false
var telemetry_file_path: String = ""
var run_identifier: String = ""
var start_sequence = preload("res://scripts/rally/rally_start_sequence.gd").new()
var start_click: AudioStreamPlayer
var start_horn: AudioStreamPlayer
var repair_sound: AudioStreamPlayer
var course := RallyStageProgress.new()
var map_course := course
var map_id: String
var start_line: Vector3
const StageMarkers := preload("res://scripts/rally/rally_stage_markers.gd")
const StartQueueScript := preload("res://scripts/rally/rally_start_queue.gd")
const RivalFieldScript := preload("res://scripts/rally/rally_stage_rival_field.gd")
const START_STRIPE_OFFSET_M := 3.0
var stage_markers: StageMarkers
var start_queue: StartQueueScript = null
var rival_field: RivalFieldScript = null
var competition = preload("res://scripts/rally/rally_competition.gd").new()
var pacenotes = preload("res://scripts/rally/rally_pacenote_controller.gd").new()
const StageLoaderScript := preload("res://scripts/rally/rally_stage_loader.gd")
const EventManagerScript := preload("res://scripts/rally/rally_event_manager.gd")
const EventClockScript := preload("res://scripts/rally/rally_event_clock.gd")
var stage_loader = StageLoaderScript.new()
var event_manager = null
var event_clock = EventClockScript.new()
var resolved_stage: Dictionary = {}
var session_track_id: String = "russia_stage1"
var pacenote_hud: Control = null
const TroposphericSky := preload("res://scripts/rally/rally_tropospheric_sky.gd")
var weather_sky_node: TroposphericSky
var weather_controller_node: Node = null
var terrain_wetness: Node = null
var river_channels = null
var weather_is_raining: bool = false
var garage_panel: Control = null
var _initial_tire_choice: Dictionary = {}
var event_weather = preload("res://scripts/rally/rally_weather_controller.gd").new()
var awaiting_setup: bool = false
var setup_open_count: int = 0
var session_mode: String = "rally"
var selected_vehicle_key: String = ""
var rescue_in_progress: bool = false
var rescue_count: int = 0
var rescue_fade_enabled: bool = true
var _rescue_cooldown_s: float = 0.0
var _rescue_sequence_token: int = 0
var _rescue_fade_overlay: CanvasLayer = null
var _last_vehicle_position_for_oob: Vector3 = Vector3.ZERO
var _has_last_vehicle_position_for_oob: bool = false


func _ready() -> void:
	var shared_telemetry_manager := get_node_or_null("/root/TelemetryManager")
	if shared_telemetry_manager != null:
		shared_telemetry_manager.enabled = false
	vehicle = get_node_or_null(vehicle_path) as RallyEscortVehicle
	input_controller = get_node_or_null(input_controller_path) as RallyVehicleInputController
	camera_rig = get_node_or_null(camera_rig_path) as RallyChaseCameraRig
	head_up_display = get_node_or_null(head_up_display_path) as RallyF1HeadUpDisplay
	telemetry_recorder = get_node_or_null(telemetry_recorder_path) as RallyTelemetryRecorder
	track_collision = get_node_or_null(track_collision_path) as RallyTrackCollisionBuilder
	track_visual = get_node_or_null(track_visual_path) as Node3D
	if vehicle == null or input_controller == null or camera_rig == null or head_up_display == null:
		push_error("Rally session is missing a mandatory runtime binding")
		return
	vehicle.freeze = true
	if telemetry_recorder != null:
		telemetry_recorder.set_physics_process(false)
	session_track_id = track_id
	resolved_stage = stage_loader.resolve(session_track_id)
	if resolved_stage.is_empty():
		push_error("Rally stage: " + stage_loader.error + " (sin sustitución por Stage 1)")
		return
	var stage_config_path: String = (resolved_stage["paths"] as Dictionary)["stage_config"]
	if practice_mode or session_mode == "single_stage":
		competition.save_path = ""
		if not selected_vehicle_key.is_empty():
			competition.player_car_name = _resolve_vehicle_display_name(selected_vehicle_key)
		if not competition.configure(stage_config_path, event_seed):
			push_error("Rally competition: " + competition.error)
			return
	else:
		if event_manager == null:
			event_manager = EventManagerScript.new()
			if not event_manager.begin_event({"seed": event_seed, "vehicle_key": selected_vehicle_key}):
				push_error("Rally event: " + event_manager.error)
				return
		# La simulación de la especial la lleva competition; los acumulados
		# oficiales los lleva el manager. Aquí se configura la especial actual.
		var comp_profile: Dictionary = (event_manager.event_doc.get("competition_profile", {}) as Dictionary).duplicate(true)
		if not selected_vehicle_key.is_empty() and event_manager.selected_vehicle_key.is_empty():
			event_manager.selected_vehicle_key = selected_vehicle_key
			event_manager.player_car_name = _resolve_vehicle_display_name(selected_vehicle_key)
		competition.player_car_name = event_manager.player_car_name
		if not competition.configure(stage_config_path, event_manager.seed_value, [], comp_profile):
			push_error("Rally competition: " + competition.error)
			return
		competition.save_path = ""
		event_manager.sim = competition
		competition.set_weather_context(event_manager.weather_entry_for(session_track_id), event_manager.rival_compounds.get(session_track_id, {}))
	_apply_cdi_differential_default()
	if not _configure_course():
		return
	if practice_mode:
		if competition.restore() and not competition.complete and competition.started:
			competition.retire_player(_I18n.t("hud.session.retire_interrupted"))
	build_environment()
	event_clock.attach_adapters(weather_sky_node, weather_controller_node)
	var use_procedural_env := _is_procedural_climate_active(resolved_stage)
	if (not practice_mode and event_manager != null) or use_procedural_env:
		if not practice_mode and event_manager != null:
			start_clock_for_stage(event_manager.schedule_for(session_track_id))
		else:
			vehicle.set_stage_headlights(sky_start_hour)
			event_clock.configure(event_clock.event_date, sky_start_hour * 3600.0, 1.0)
			event_clock.set_paused(false)
		_setup_event_weather()
	else:
		vehicle.set_stage_headlights(sky_start_hour)
		event_clock.configure(event_clock.event_date, sky_start_hour * 3600.0, 1.0)
		event_clock.set_paused(false)
		if not single_stage_weather.is_empty() and single_stage_weather != "random":
			_apply_single_stage_weather(single_stage_weather)
	# Single Stage/práctica: sin calendario no hay proveedor climático; se fija
	# el entorno térmico desde el perfil regional para que Kenia soleado sea
	# caliente y Suecia fría también fuera del modo evento.
	if not event_weather.calendar_active and (practice_mode or session_mode == "single_stage") and event_manager == null:
		var practice_choice := single_stage_weather if not single_stage_weather.is_empty() else selected_weather
		var practice_thermal := RallyWeatherScheduler.practice_thermal_for_stage(
			session_track_id, practice_choice, sky_start_hour
		)
		if not practice_thermal.is_empty():
			vehicle.simulation.set_practice_thermal_environment(practice_thermal)
	# Política de temperatura de salida (tire_rules): environment_weighted
	# arranca la goma entre el ambiente de la zona y el óptimo del compuesto
	# (fría en Suecia, caliente en Kenia). El resto conserva el óptimo.
	var start_rules: Dictionary = (
		event_manager.event_doc.get("tire_rules", {}) as Dictionary
	) if (not practice_mode and event_manager != null) else RallyTireCompound.event_rules_for_stage(session_track_id)
	vehicle.start_temperature_policy = str(start_rules.get("start_temperature_policy", "selected_compound_optimum"))
	vehicle.simulation.sync_ambient_conditions()
	# Compuesto confirmado antes de precalentar (objetivos térmicos por compuesto).
	if not practice_mode and event_manager != null and vehicle.has_method("set_tire_compound"):
		vehicle.set_tire_compound(event_manager.confirmed_compound_id)
		for i in mini(4, event_manager.mounted_tire_condition.size()):
			var condition: Dictionary = event_manager.mounted_tire_condition[i]
			vehicle.simulation.thermal_model.tire_states[i].wear_fraction = clampf(float(condition.get("wear_fraction", 0.0)), 0.0, 1.0)
			vehicle.simulation.thermal_model.tire_states[i].thermal_damage_fraction = clampf(float(condition.get("thermal_damage_fraction", 0.0)), 0.0, 1.0)
	# Single-stage/práctica sin manager: instalar el compuesto
	# predeterminado del evento del país antes de crear el inventario.
	# No toca inventarios existentes (ensure_tire_inventory no recrea)
	# ni selecciones guardadas.
	if (practice_mode or session_mode == "single_stage") and event_manager == null:
		var initial_rules := RallyTireCompound.event_rules_for_stage(session_track_id)
		var initial_compound := str(initial_rules.get("default_compound_id", "gravel_normal"))
		if not initial_compound.is_empty() and vehicle.has_method("set_tire_compound"):
			vehicle.set_tire_compound(initial_compound)
	vehicle.ensure_tire_inventory()
	if not practice_mode and event_manager != null and not event_manager.tire_inventory_state.is_empty():
		if not vehicle.tire_inventory.restore(event_manager.tire_inventory_state):
			push_error("Inventario de neumáticos guardado inválido")
			return
		var saved_brakes: Variant = event_manager.tire_inventory_state.get("brake_collision_loss", [])
		if saved_brakes is Array:
			for i in mini(saved_brakes.size(), 4):
				vehicle.simulation.brake_collision_loss[i] = clampf(float(saved_brakes[i]), 0.0, 1.0)
		var saved_alignment: Variant = event_manager.tire_inventory_state.get("alignment_collision_damage", [])
		if saved_alignment is Array:
			for i in mini(saved_alignment.size(), 4):
				vehicle.simulation.alignment_collision_damage[i] = clampf(float(saved_alignment[i]), 0.0, 1.0)
	vehicle.apply_tire_inventory()
	var active_livery_id := selected_livery_id.strip_edges().to_lower()
	if active_livery_id.is_empty() and not practice_mode and event_manager != null:
		active_livery_id = str(event_manager.get("selected_livery_id")).strip_edges().to_lower()
	if not active_livery_id.is_empty() and vehicle.has_method("set_livery"):
		vehicle.set_livery(selected_vehicle_key, active_livery_id)
	if not practice_mode and event_manager != null:
		vehicle.restore_damage(event_manager.vehicle_damage_state)
	if track_collision == null:
		_hide_loading_overlay()
		push_error("Rally session cannot resolve the stage collision builder")
		return
	_show_loading_overlay()
	var collision_ready: bool = await _swap_stage_geometry(resolved_stage)
	if not collision_ready:
		_hide_loading_overlay()
		push_error("Rally session cannot build the stage collision")
		return
	await get_tree().physics_frame
	await get_tree().physics_frame
	_build_puddles()
	_build_rivers()
	_build_stage_grass()
	place_vehicle_on_stage()
	await _sync_and_warmup_stage_vegetation()
	_build_stage_markers()
	_build_start_queue()
	_build_rival_field()
	_refresh_stage_weather()
	connect_runtime_signals()
	configure_runtime_paths()
	_connect_garage_panel()
	pause_inventory = preload("res://scripts/rally/rally_pause_inventory.gd").new()
	pause_inventory.session = self
	add_child(pause_inventory)
	tire_tuner = preload("res://scripts/rally/rally_tire_tuner_panel.gd").new()
	tire_tuner.session = self
	add_child(tire_tuner)
	_rescue_fade_overlay = RescueFadeOverlayScript.new()
	_rescue_fade_overlay.name = "RallyRescueFadeOverlay"
	add_child(_rescue_fade_overlay)
	if telemetry_recorder != null:
		telemetry_recorder.set_physics_process(true)
	session_ready = true
	var panel: Control = head_up_display.competition_panel
	panel.retire_requested.connect(retire_competition_player)
	panel.retry_requested.connect(retry_competition_attempt)
	panel.next_requested.connect(continue_competition)
	panel.workshop_requested.connect(_open_between_stage_workshop)
	pause_inventory.results_workshop_closed.connect(func():
		_update_panel_for_stage()
		if panel.workshop_button.is_visible_in_tree():
			panel.workshop_button.grab_focus())
	panel.new_rally_requested.connect(start_new_competition)
	setup_start_audio()
	setup_pacenotes()
	reset_start_sequence()
	apply_competition_controls()
	_update_panel_for_stage()
	_hide_loading_overlay()
	# Ventana inicial de reglaje (Neumáticos primero, Aceptar inicia la salida).
	# Se abre automáticamente en las tres modalidades (Rally, Championship, Single Stage).
	# Sin ventana vamos directo a pilotar: corte inmediato, nada de menú en tramo.
	if not practice_mode and event_manager != null and not event_manager.get_pending_window().is_empty():
		_open_setup_window()
	elif session_mode == "single_stage":
		_open_setup_window()
	else:
		var _rm_init := get_node_or_null("/root/RallyMusic")
		if _rm_init != null and _rm_init.has_method("on_start_rally"):
			_rm_init.call("on_start_rally")
	print("RALLY_SESSION_READY scene=%s vehicle=%s spawn=" % [session_track_id, vehicle.rally_profile.get("profile_id", "unknown")], start_position, " heading_radians=", start_heading, " physics_engine=", ProjectSettings.get_setting("physics/3d/physics_engine"))


func build_environment() -> void:
	weather_sky_node = TroposphericSky.new()
	weather_sky_node.name = "RallyTroposphericSky"
	var sky_date := str(event_clock.event_date)
	var rally_id := session_track_id.get_slice("_stage", 0)
	if event_manager != null and not practice_mode:
		var schedule: Dictionary = event_manager.schedule_for(session_track_id)
		sky_date = str(schedule.get("date", sky_date))
		rally_id = str(event_manager.event_doc.get("id", rally_id))
	weather_sky_node.configure_event(rally_id, session_track_id, sky_date)
	weather_sky_node.current_time = sky_start_hour
	weather_sky_node.dreamcast_visual_mode = dreamcast_visual_mode
	weather_sky_node.exposure = sky_exposure
	add_child(weather_sky_node)
	if not weather_enabled:
		return
	const TCA_WEATHER_SCRIPT := "res://addons/TCA_Weather_System/scripts/WeatherController.gd"
	if not ResourceLoader.exists(TCA_WEATHER_SCRIPT) or not ResourceLoader.exists(weather_season_path):
		push_warning("TCA weather resources missing; tropospheric sky remains active")
		return
	var season_res: Resource = load(weather_season_path)
	if season_res == null:
		return
	_build_terrain_wetness()
	if _build_tca_precipitation(TCA_WEATHER_SCRIPT, season_res):
		print("RALLY_WEATHER_READY sky=tropospheric precipitation=TCA season=", weather_season_path)


func _build_tca_precipitation(script_path: String, season_res: Resource) -> bool:
	var weather_script := load(script_path) as Script
	if weather_script == null:
		push_warning("TCA WeatherController failed to load")
		return false
	var controller: Node = weather_script.new()
	if controller == null:
		push_warning("TCA WeatherController failed to instantiate")
		return false
	controller.name = "TCAWeatherController"
	# TCA solo lleva clima y precipitación.
	controller.set("drive_environment", false)
	var seasons: Array = controller.get("seasons")
	if seasons == null:
		seasons = []
		controller.set("seasons", seasons)
	seasons.clear()
	seasons.append(season_res)
	var minutes_per_day: float = maxf(weather_minutes_per_day, 0.1)
	var tca_speed: float = (86400.0 / (minutes_per_day * 60.0)) * maxf(weather_speed_multiplier, 0.01)
	controller.set("time_speed_multiplier", tca_speed)
	controller.set("start_time", clampf(sky_start_hour, 0.0, 23.99) / 24.0 * 86400.0)
	controller.set("start_season", 0)
	controller.set("start_weather", weather_start_weather)
	# Las senales se conectan antes de entrar al arbol: el clima inicial se emite en _ready().
	controller.connect(&"weather_changed", _on_tca_weather_changed)
	controller.connect(&"weather_ended", _on_tca_weather_ended)
	controller.connect(&"season_changed", _on_tca_season_changed)
	add_child(controller)
	weather_controller_node = controller
	return true


func _build_terrain_wetness() -> void:
	# Wet albedo must remain visible in the retro pipeline too; the material
	# adjuster already disables specular, so wetness does not add PBR reflections.
	if track_visual == null:
		return
	var wetness_node := preload("res://scripts/rally/rally_terrain_wetness.gd").new()
	wetness_node.name = "RallyTerrainWetness"
	wetness_node.set("visual_root", track_visual)
	add_child(wetness_node)
	terrain_wetness = wetness_node


func _build_stage_grass() -> void:
	for node_name in ["StageGrass", "StageBushes", "StageProps", "TiclioParking", "TiclioRoadSigns", "CdiStageHouses", "CdiStageGuardrails"]:
		var previous := get_node_or_null(node_name)
		if previous != null:
			remove_child(previous)
			previous.queue_free()
	# La nieve de Suecia usa Collision_Terrain_Grass para el manto nevado:
	# no generar matas de hierba de verano sobre la nieve. En Finlandia el
	# suelo es Dirt/Sand (grass=0) y RallyStageGrass retorna limpio sin error.
	if map_id.begins_with("sweden_"):
		return
	var grass := preload("res://scripts/rally/rally_stage_grass.gd").new()
	grass.name = "StageGrass"
	var occupied: Array[Vector3] = []
	var sector_stream := track_visual.get_node_or_null("VisualSectorStream") as RallyVisualSectorStream
	grass.aged_only = map_id in ["raura_stage2", "raurasr_stage2", "raurastart_stage2", "rauraearth_stage2"]
	if map_id.begins_with("cdi_stage"):
		var props := preload("res://scripts/rally/cdi_stage_props.gd").new()
		props.name = "StageProps"
		props.sector_stream = sector_stream
		if map_id == "cdi_stage2":
			props.finish_spectator_approach_m = 150.0
		add_child(props)
		props.build(map_course, hash(map_id + "_props"), track_collision.collision_layer)
		occupied = props.occupied_points()
		var signs := preload("res://scripts/rally/ticlio_road_signs.gd").new()
		signs.name = "TiclioRoadSigns"
		add_child(signs)
		var parking_ref: Node = null
		if map_id in ["cdi_stage3", "cdi_stage4"] and sector_stream != null:
			var parking := preload("res://scripts/rally/ticlio_parked_vehicles.gd").new()
			parking.name = "TiclioParking"
			add_child(parking)
			var route_doc: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(resolved_stage.paths.route))
			var ticlio := map_id == "cdi_stage4"
			parking.build(map_course, route_doc, track_collision.collision_layer, sector_stream, occupied, ticlio, signs.add_ticlio_panel)
			parking_ref = parking
			grass.parking_covers = parking.covers
			if ticlio:
				parking.add_viewing_group(4227.0, -1.0, 12.0, props)
				parking.add_viewing_group(5647.0, 1.0, 12.0, props)
			else:
				parking.add_viewing_group(1187.0, 1.0, 15.0, props)
			occupied = props.occupied_points()
		if sector_stream != null:
			if map_id in ["cdi_stage1", "cdi_stage2", "cdi_stage4"]:
				var guardrails := preload("res://scripts/rally/cdi_stage_guardrails.gd").new()
				guardrails.name = "CdiStageGuardrails"
				add_child(guardrails)
				guardrails.build(map_id, map_course, track_collision.collision_layer, sector_stream)
			if map_id in ["cdi_stage2", "cdi_stage3"]:
				var houses := preload("res://scripts/rally/cdi_stage_houses.gd").new()
				houses.name = "CdiStageHouses"
				add_child(houses)
				houses.build(map_id, map_course, track_collision.collision_layer, sector_stream, occupied)
				occupied = occupied.duplicate()
				occupied.append_array(houses.occupied_points())
				if parking_ref != null:
					grass.parking_covers = func(pt: Vector3) -> bool:
						return bool(parking_ref.call("covers", pt)) or houses.covers(pt)
				else:
					grass.parking_covers = houses.covers
			signs.build(map_course, track_collision.collision_layer, sector_stream, map_id, bool(resolved_stage.reverse_route))
		grass.ground_group = &"RauraGrassGround"
		grass.use_standard_variant_profile = false
		grass.density_scale = 0.45 * 0.35 * 0.5
		grass.infill_density_scale = grass.density_scale * 0.25
		grass.addon_grass_share = 0.0
		grass.density_floor = 0.0
		grass.instance_scale = 0.575
		grass.custom_offsets = [3.4, 3.85, 4.35, 4.95, 5.65, 6.45, 7.4, 8.6, 10.2]
		grass.custom_variant_weights = [16.0, 16.0, 14.0, 11.0, 15.0, 12.0, 9.0, 7.0]
		grass.custom_variant_scales = [
			Vector2(1.10, 3.60),
			Vector2(1.10, 3.60),
			Vector2(0.80, 2.60),
			Vector2(0.50, 1.65),
			Vector2(1.10, 3.25),
			Vector2(0.80, 2.30),
			Vector2(0.60, 1.05), # Tola baja, 20–36 cm
			Vector2(0.50, 0.85), # Tola abierta, 26–45 cm
		]
		grass.outer_offset_scale = 1.0
		grass.side_bias_strength = 0.42
		grass.cluster_scatter = true
		grass.min_spacing_m = 0.34
		grass.variant_no_repeat_radius_m = 3.8
		grass.face_camera = true
		grass.vegetation_player = vehicle
		grass.initial_stream_position = start_position
		if course != null and course.points.size() >= 2:
			grass.set_active_route(course.points)
		grass.world_tint_strength = 0.80
		grass.sector_stream = sector_stream
		if sector_stream != null:
			grass.grass_gis = sector_stream.grass_gis_at
			grass.world_tint_seed = sector_stream.ichu_color_seed
		if map_id == "cdi_stage4" and sector_stream != null:
			grass.snow_coverage = sector_stream.snow_coverage_at
		grass.reserved_points = occupied
		grass.fog_enabled = false
		for number in range(1, 5):
			grass.custom_variants.append(load("res://assets/rally/cdi_stage1/vegetacion/pasto_%02d.glb" % number) as PackedScene)
		for sprite in ["ichu_viento", "ichu_espigas", "tola_baja", "tola_abierta"]:
			grass.custom_variants.append(load("res://assets/rally/cdi_stage1/vegetacion/%s.tscn" % sprite) as PackedScene)
	if map_id == "raurasr_stage2":
		grass.density_scale = 0.5
		for variant in ["hierba-seca-florida", "matorral-bajo-oliva", "pasto-alto-dorado", "planta-hojas-verdes"]:
			var asset := load("res://assets/rally/raurasr_stage2/vegetacion/%s.glb" % variant) as PackedScene
			if asset != null:
				grass.custom_variants.append(asset)
	add_child(grass)
	grass.build(map_course.points, hash(map_id), track_collision.collision_layer)
	if map_id.begins_with("cdi_stage"):
		var bushes := preload("res://scripts/rally/rally_stage_grass.gd").new()
		bushes.name = "StageBushes"
		bushes.sector_stream = sector_stream
		bushes.grass_gis = grass.grass_gis
		bushes.snow_coverage = grass.snow_coverage
		bushes.parking_covers = grass.parking_covers
		bushes.ground_group = &"RauraGrassGround"
		bushes.collidable_bushes = true
		bushes.face_camera = true
		bushes.instance_scale = 1.32
		bushes.extra_height_variation_m = 0.05
		bushes.density_scale = 0.018 * 0.60 * 0.5
		bushes.reserved_points = occupied
		bushes.fog_enabled = false
		bushes.outline_bush_cards = true
		bushes.vegetation_player = vehicle
		bushes.custom_variants.assign([
			load("res://assets/rally/cdi_stage1/vegetacion/arbusto_beige_01.glb"),
			load("res://assets/rally/cdi_stage1/vegetacion/arbusto_beige_02.glb"),
			load("res://assets/rally/cdi_stage1/vegetacion/cactus_01.glb"),
			load("res://assets/rally/cdi_stage1/vegetacion/arbusto_verde_01.glb"),
			load("res://assets/rally/cdi_stage1/vegetacion/arbusto_verde_02.glb"),
			load("res://assets/rally/cdi_stage1/vegetacion/arbusto_verde_03.glb"),
		])
		bushes.custom_variant_weights.assign([20.0, 20.0, 18.0, 14.0, 14.0, 14.0])
		add_child(bushes)
		bushes.build(map_course.points, hash(map_id + "_bushes"), track_collision.collision_layer)
	if map_id.begins_with("cdi_stage") and sector_stream != null:
		sector_stream.prepare_registered_objects()


func _build_puddles() -> void:
	var previous := get_node_or_null("RallyPuddles")
	if previous != null:
		remove_child(previous)
		previous.queue_free()
	var puddles := preload("res://scripts/rally/rally_puddles.gd").new()
	puddles.name = "RallyPuddles"
	puddles.sky_node = weather_sky_node
	var threshold_scale := float(resolved_stage.stage_config.get("puddle_threshold_scale", 1.0))
	puddles.configure(map_course.points, hash(map_id), event_weather, terrain_wetness, threshold_scale)
	add_child(puddles)
	vehicle.simulation.puddle_system = puddles
	if event_weather != null and event_weather.five_sector_snapshot_active:
		puddles.build()
		puddles.apply_fixed_snapshot_fills()


func _practice_weather_choice() -> String:
	return single_stage_weather if not single_stage_weather.is_empty() else selected_weather


func _combined_surface_snapshot() -> Dictionary:
	var snap := event_weather.snapshot()
	if river_channels != null and is_instance_valid(river_channels):
		var rsnap: Dictionary = river_channels.snapshot()
		snap["rivers"] = rsnap.get("channels", {})
		snap["rivers_version"] = rsnap.get("version", 1)
	return snap


func _build_rivers() -> void:
	# Al cambiar de etapa, desconectar el proveedor del vehículo antes de
	# liberar mallas y datos. Sin cauces registrados no se instancia
	# controlador (tramos ajenos a Kenia).
	if river_channels != null and is_instance_valid(river_channels):
		if vehicle != null and vehicle.simulation != null and vehicle.simulation.river_system == river_channels:
			vehicle.simulation.river_system = null
		river_channels.unbind()
		remove_child(river_channels)
		river_channels.queue_free()
		river_channels = null
	var rivers := RallyRiverChannels.new()
	rivers.name = "RallyRiverChannels"
	if not rivers.configure(map_id, track_visual, event_weather, _practice_weather_choice(), weather_controller_node):
		push_warning("Rally rivers: " + rivers.error)
		rivers.queue_free()
		return
	if rivers.channels.is_empty():
		rivers.queue_free()
		return
	add_child(rivers)
	river_channels = rivers
	vehicle.simulation.river_system = rivers
	_init_rivers_from_snapshot()


func _init_rivers_from_snapshot() -> void:
	## Inicializa la crecida después de que el clima de la etapa esté
	## configurado o restaurado, antes de habilitar la conducción. Al
	## rescatar o recolocar el coche se conserva el estado; en un nuevo
	## intento se restaura la condición inicial guardada; al reanudar, el
	## estado guardado para esa especial.
	if river_channels == null or not is_instance_valid(river_channels):
		return
	river_channels.rebind_provider(event_weather, weather_controller_node)
	var saved: Dictionary = {}
	if not practice_mode and event_manager != null and event_weather.calendar_active:
		saved = event_manager.stage_surface_snapshot(session_track_id)
	if not saved.is_empty() and saved.has("rivers"):
		river_channels.restore_snapshot({
			"version": int(saved.get("rivers_version", 0)),
			"stage_id": session_track_id,
			"channels": saved.get("rivers", {}),
		})
	else:
		river_channels.practice_choice = _practice_weather_choice()
		river_channels.initialize_levels()
	river_channels.store_initial()


func _advance_rivers(dt_sim: float) -> void:
	if river_channels == null or not is_instance_valid(river_channels):
		return
	if dt_sim > 0.0:
		river_channels.advance(dt_sim)


func _on_tca_weather_changed(weather) -> void:
	# Con calendario activo la selección aleatoria autónoma de TCA está
	# desactivada: la fuente única es el cronograma (no una segunda secuencia).
	if event_weather.calendar_active:
		return
	var description := describe_tca_weather(weather)
	var precipitation: Variant = weather.get("precipitation")
	var is_precipitating := precipitation != null
	weather_is_raining = is_precipitating and description.contains("RAIN")
	if terrain_wetness != null:
		terrain_wetness.set_rain_intensity(1.0 if weather_is_raining else 0.0)
	if weather_sky_node != null and weather != null:
		var cover := float(weather.get("large_cloud_cover"))
		weather_sky_node.set_practice_weather(maxf(cover, 0.92) if is_precipitating else cover,
			float(weather.get("fog_density")))
	print("RALLY_WEATHER_CHANGED ", description, " precipitation=", is_precipitating, " raining=", weather_is_raining)
	_sync_garage_stage_metadata()
	if head_up_display != null and session_ready:
		head_up_display.show_status("WEATHER " + description.to_upper(), Color(0.62, 0.78, 0.95), 2.4)


func _on_tca_weather_ended(_weather) -> void:
	print("RALLY_WEATHER_ENDED")


func _on_tca_season_changed(season) -> void:
	print("RALLY_SEASON_CHANGED season=", season.get("season_id"))


func describe_tca_weather(weather) -> String:
	if weather == null:
		return "UNKNOWN"
	var precipitation: Variant = weather.get("precipitation")
	if precipitation != null:
		var particles: Variant = precipitation.get("particles")
		var particles_path := ""
		if particles is PackedScene:
			particles_path = (particles as PackedScene).resource_path.to_lower()
		var is_snow := particles_path.contains("snow")
		if float(weather.get("large_cloud_cover")) >= 0.9:
			return "HEAVY SNOW" if is_snow else "HEAVY RAIN"
		return "SNOW" if is_snow else "RAIN"
	if float(weather.get("fog_density")) > 0.01:
		return "FOG"
	if float(weather.get("fog_density")) > 0.003:
		return "LIGHT FOG"
	if float(weather.get("large_cloud_cover")) >= 0.6:
		return "OVERCAST"
	if float(weather.get("large_cloud_cover")) >= 0.35:
		return "CLOUDY"
	return "CLEAR"


func _configure_course() -> bool:
	map_id = str(resolved_stage.map_id)
	var schedule := "original"
	var results := "16"
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--wheel-contacts="):
			schedule = arg.trim_prefix("--wheel-contacts=")
		if arg.begins_with("--wheel-results="):
			results = arg.trim_prefix("--wheel-results=")
			if results not in ["16", "8", "8-safe"]:
				push_warning("Unknown wheel result limit. Using 16.")
				results = "16"
	if results != "16" or OS.get_cmdline_user_args().has("--measure-results"):
		schedule = "original"
	vehicle.simulation.configure_wheel_results(results)
	if not vehicle.simulation.configure_contact_schedule(map_id, schedule):
		push_warning("Wheel contact schedule unavailable for %s, using original" % map_id)
	map_course = RallyStageProgress.new()
	if not map_course.configure(resolved_stage.paths.route) or not map_course.configure_timing_gates(competition.stage.timing_gates):
		push_error("Ruta o puertas de cronometraje inválidas: " + session_track_id)
		return false
	map_course.sector_indices = competition.stage.sector_checkpoint_indices
	apply_start_pose_from_manifest()
	var forward := Basis(Vector3.UP, start_heading) * Vector3.FORWARD
	start_line = start_position + forward * START_STRIPE_OFFSET_M
	course = map_course
	if bool(resolved_stage.reverse_route):
		var finish: Dictionary = map_course.timing_gates[-1]
		var reverse_forward: Vector3 = -finish.forward
		course = RallyStageProgress.new()
		course.configure_reverse(map_course, start_line, -forward)
		start_line = finish.origin
		start_position = start_line - reverse_forward * START_STRIPE_OFFSET_M
		start_heading = atan2(-reverse_forward.x, -reverse_forward.z)
	camera_rig.course = course
	return true


func apply_start_pose_from_manifest() -> void:
	if not resolved_stage.is_empty():
		var start_pose: Variant = (resolved_stage.get("manifest", {}) as Dictionary).get("start_pose", {})
		if start_pose is Dictionary:
			var ground: Variant = start_pose.get("ground_godot", [])
			if ground is Array and ground.size() == 3:
				start_position = Vector3(float(ground[0]), float(ground[1]), float(ground[2]))
			start_heading = float(start_pose.get("heading_radians", FALLBACK_START_HEADING))
			return
	if not FileAccess.file_exists(STAGE_MANIFEST_PATH):
		return
		return
	var file := FileAccess.open(STAGE_MANIFEST_PATH, FileAccess.READ)
	if file == null:
		return
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	if not parsed is Dictionary:
		return
	var document: Dictionary = parsed
	var start_pose: Variant = document.get("start_pose", {})
	if not start_pose is Dictionary:
		return
	var ground: Variant = start_pose.get("ground_godot", [])
	if ground is Array and ground.size() == 3:
		start_position = Vector3(float(ground[0]), float(ground[1]), float(ground[2]))
	start_heading = float(start_pose.get("heading_radians", FALLBACK_START_HEADING))


func _wheel_lowest_offset() -> float:
	# Menor cota local del plano de contacto (centro de rueda - radio).
	var lowest := INF
	if vehicle != null:
		var positions: Array[Vector3] = vehicle.simulation.wheel_positions_local
		var radii: Array[float] = vehicle.simulation.wheel_radii
		for index in mini(positions.size(), radii.size()):
			lowest = minf(lowest, positions[index].y - radii[index])
	return 0.0 if not is_finite(lowest) else lowest


func _build_stage_markers() -> void:
	if is_instance_valid(stage_markers):
		remove_child(stage_markers)
		stage_markers.queue_free()
	stage_markers = StageMarkers.new()
	stage_markers.name = "StageMarkers"
	add_child(stage_markers)
	var forward := Basis(Vector3.UP, start_heading) * Vector3.FORWARD
	var finish: Dictionary = course.timing_gates.back() if not course.timing_gates.is_empty() else {}
	var marker_start := start_line if map_id.begins_with("cdi_stage") else start_position + forward * START_STRIPE_OFFSET_M
	stage_markers.build(marker_start, forward, finish, track_collision.collision_layer)


func _build_start_queue() -> void:
	if is_instance_valid(start_queue):
		remove_child(start_queue)
		start_queue.queue_free()
		start_queue = null
	if not session_track_id.begins_with("cdi_stage"):
		return
	start_queue = StartQueueScript.new()
	start_queue.name = "StartQueueCars"
	add_child(start_queue)
	start_queue.build(
		start_position,
		start_heading,
		track_collision.collision_layer,
		resolved_stage,
		event_manager,
		competition
	)


func _build_rival_field() -> void:
	if is_instance_valid(rival_field):
		remove_child(rival_field)
		rival_field.queue_free()
		rival_field = null
	if not session_track_id.begins_with("cdi_stage"):
		return
	if competition != null and competition.has_method("precompute_endurance_stage") and not bool(competition.get("has_precomputed_endurance")):
		competition.precompute_endurance_stage()
	var occupied: Array[Vector3] = []
	var props := get_node_or_null("StageProps")
	if props != null and props.has_method("occupied_points"):
		occupied.assign(props.call("occupied_points"))
	var parking := get_node_or_null("TiclioParking")
	if parking != null and parking.get("_spaces") is Array:
		for site_var in parking.get("_spaces") as Array:
			if site_var is Dictionary and (site_var as Dictionary).has("point"):
				occupied.append((site_var as Dictionary)["point"] as Vector3)
	rival_field = RivalFieldScript.new()
	rival_field.name = "StageRivalField"
	add_child(rival_field)
	rival_field.build(
		course,
		track_collision.collision_layer,
		resolved_stage,
		occupied,
		event_manager,
		competition
	)
	if vehicle != null:
		rival_field.update_proximity(vehicle.global_position)


func place_vehicle_on_stage() -> void:
	var ground_query := PhysicsRayQueryParameters3D.create(
		Vector3(start_position.x, start_position.y + 30.0, start_position.z),
		Vector3(start_position.x, start_position.y - 30.0, start_position.z),
		1
	)
	var hit := get_world_3d().direct_space_state.intersect_ray(ground_query)
	var surface_position := start_position
	var surface_normal := Vector3.UP
	if not hit.is_empty():
		surface_normal = hit["normal"]
		surface_position = hit["position"]
		print("RALLY_START_SURFACE hit=", surface_position, " normal=", surface_normal, " collider=", hit["collider"].name)
	var heading_forward := Basis(Vector3.UP, start_heading) * Vector3.FORWARD
	var right_axis := heading_forward.cross(surface_normal).normalized()
	if right_axis.length_squared() < 0.001:
		right_axis = Vector3.RIGHT
	var forward_axis := surface_normal.cross(right_axis).normalized()
	var start_basis := Basis(right_axis, surface_normal, -forward_axis)
	# El origen del cuerpo no coincide con el plano de contacto de las ruedas.
	# Desplazarlo ese tanto evita que coches con poco recorrido de rueda
	# aterricen sobre los topes de suspension al aparecer en el tramo.
	var lowest := _wheel_lowest_offset()
	start_position = surface_position + surface_normal * (SPAWN_CLEARANCE_METRES - lowest)
	vehicle.reset_to_pose(start_position, start_heading)
	vehicle.global_transform = Transform3D(start_basis, start_position)
	vehicle.prepare_for_stage()
	vehicle.simulation.unsprung_rig.reset()
	vehicle.sync_wheel_visuals()
	vehicle.reset_physics_interpolation()
	vehicle.linear_velocity = Vector3.ZERO
	vehicle.angular_velocity = Vector3.ZERO
	vehicle.sleeping = false
	vehicle.freeze = false
	input_controller.set_spawn_pose(start_position, start_heading)
	input_controller.arm_start_handbrake()
	_last_vehicle_position_for_oob = vehicle.global_position
	_has_last_vehicle_position_for_oob = true
	camera_rig.snap_to_target()
	head_up_display.show_status("READY  ARROWS DRIVE  A/Z SHIFT  DELETE AUTO  T TCS  R RESET  C CAMERA", Color(0.34, 0.82, 0.45), 4.0)


func connect_runtime_signals() -> void:
	input_controller.camera_mode_toggle_requested.connect(on_camera_mode_toggle_requested)
	input_controller.driving_assistance_changed.connect(on_driving_assistance_changed)
	input_controller.vehicle_reset_requested.connect(on_vehicle_reset_requested)
	if track_collision != null and not track_collision.oob_trigger_entered.is_connected(_on_oob_trigger_entered):
		track_collision.oob_trigger_entered.connect(_on_oob_trigger_entered)


func configure_runtime_paths() -> void:
	head_up_display.set_vehicle(vehicle)
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--rally-telemetry="):
			telemetry_file_path = argument.trim_prefix("--rally-telemetry=")
		elif argument.begins_with("--rally-run-id="):
			run_identifier = argument.trim_prefix("--rally-run-id=")
	head_up_display.set_telemetry_path(telemetry_file_path)
	var metadata := {
		"run_identifier": run_identifier,
		"scene": scene_file_path.get_file().get_basename(),
		"track_id": session_track_id,
		"vehicle_id": vehicle.rally_profile.get("vehicle_identifier", "") if vehicle != null and vehicle.rally_profile != null else "",
		"physics_engine": str(ProjectSettings.get_setting("physics/3d/physics_engine")),
		"physics_ticks_per_second": Engine.physics_ticks_per_second,
		"start_position": [start_position.x, start_position.y, start_position.z],
		"start_heading_radians": start_heading,
	}
	print("RALLY_SESSION_METADATA ", JSON.stringify(metadata))


func on_camera_mode_toggle_requested() -> void:
	camera_rig.toggle_camera_mode()
	head_up_display.show_status("CAMERA MODE " + camera_rig.get_camera_mode_label(), Color(0.94, 0.55, 0.16), 1.6)


func on_driving_assistance_changed(state: Dictionary) -> void:
	var active_assistance: Array[String] = []
	if bool(state.get("traction_control", false)):
		active_assistance.append("TCS")
	if bool(state.get("stability", false)):
		active_assistance.append("STABILITY")
	if bool(state.get("anti_lock_brakes", false)):
		active_assistance.append("ABS")
	if bool(state.get("countersteer", false)):
		active_assistance.append("COUNTERSTEER")
	var summary := "ASSISTS: " + (", ".join(active_assistance) if not active_assistance.is_empty() else "NONE")
	summary += "  AUTO: " + ("ON" if bool(state.get("automatic_transmission", false)) else "OFF")
	head_up_display.show_status(summary, Color(0.94, 0.55, 0.16), 2.4)
	print("RALLY_ASSISTANCE ", JSON.stringify(state))


func _fallback_surface_pose(
	space: PhysicsDirectSpaceState3D, excluded: Array[RID], target_point: Vector3, direction: Vector3,
) -> Transform3D:
	var ground_query := PhysicsRayQueryParameters3D.create(
		Vector3(target_point.x, target_point.y + 30.0, target_point.z),
		Vector3(target_point.x, target_point.y - 30.0, target_point.z),
		1,
		excluded
	)
	var hit := space.intersect_ray(ground_query)
	var surface_position := target_point
	var surface_normal := Vector3.UP
	if not hit.is_empty():
		surface_normal = hit["normal"]
		surface_position = hit["position"]
	var forward_dir := direction.normalized()
	if forward_dir.is_zero_approx():
		forward_dir = Basis(Vector3.UP, start_heading) * Vector3.FORWARD
	var right_axis := forward_dir.cross(surface_normal).normalized()
	if right_axis.length_squared() < 0.001:
		right_axis = Vector3.RIGHT
	var forward_axis := surface_normal.cross(right_axis).normalized()
	var basis := Basis(right_axis, surface_normal, -forward_axis)
	var lowest := _wheel_lowest_offset()
	return Transform3D(basis, surface_position + surface_normal * (SPAWN_CLEARANCE_METRES - lowest))


func _compute_bounded_nearest_rescue_pose(reference_position: Variant = null) -> Dictionary:
	if vehicle == null or course.points.size() < 2:
		return {}
	var space := get_world_3d().direct_space_state
	var excluded: Array[RID] = [vehicle.get_rid()]
	var bounds := course.sector_rescue_bounds()
	var sector_idx := int(bounds.get("sector_index", 0))
	var min_idx := clampi(int(bounds.get("min_index", 0)), 0, maxi(0, course.points.size() - 2))
	var max_idx := clampi(int(bounds.get("max_index", min_idx)), min_idx, maxi(min_idx, course.points.size() - 2))
	var min_dist_m := float(bounds.get("min_distance_m", 0.0))
	var max_dist_m := float(bounds.get("max_distance_m", min_dist_m))
	var origin_pos: Vector3 = reference_position if reference_position is Vector3 else vehicle.global_position
	var best_dist_sq := INF
	var best_pose: Variant = null
	var best_seg := min_idx
	var best_route_dist := min_dist_m
	var raw_dist_sq := INF
	var raw_seg := min_idx
	var raw_point := course.points[min_idx]
	var raw_dir := Basis(Vector3.UP, start_heading) * Vector3.FORWARD
	var raw_route_dist := min_dist_m

	for i in range(min_idx, max_idx + 1):
		var a: Vector3 = course.points[i]
		var b: Vector3 = course.points[i + 1]
		var segment := b - a
		if segment.length_squared() < 0.0001:
			continue
		var seg_start_d := float(course.route_distances[i]) if i < course.route_distances.size() else min_dist_m
		var seg_end_d := float(course.route_distances[i + 1]) if i + 1 < course.route_distances.size() else seg_start_d + segment.length()
		var seg_span := maxf(seg_end_d - seg_start_d, 0.0001)
		var max_t := clampf((max_dist_m - seg_start_d) / seg_span, 0.0, 1.0)
		var min_t := clampf((min_dist_m - seg_start_d) / seg_span, 0.0, max_t)
		var t := clampf((origin_pos - a).dot(segment) / segment.length_squared(), min_t, max_t)
		var candidate := a + segment * t
		var cand_dist_m := clampf(lerpf(seg_start_d, seg_end_d, t), min_dist_m, max_dist_m)
		var d_sq := origin_pos.distance_squared_to(candidate)
		if d_sq < raw_dist_sq:
			raw_dist_sq = d_sq
			raw_seg = i
			raw_point = candidate
			raw_dir = segment.normalized()
			raw_route_dist = cand_dist_m
		if d_sq >= best_dist_sq:
			continue
		var candidate_pose: Variant = _rescue_pose_on_road(space, excluded, candidate, segment)
		if candidate_pose is Transform3D:
			best_dist_sq = d_sq
			best_pose = candidate_pose
			best_seg = i
			best_route_dist = cand_dist_m

	if best_pose == null:
		# Walk backward inside the same pending sector (never forward past max_dist_m).
		for back in range(raw_seg, min_idx - 1, -1):
			var seg := course.points[back + 1] - course.points[back]
			if seg.length_squared() < 0.0001:
				continue
			var back_pose: Variant = _rescue_pose_on_road(space, excluded, course.points[back], seg)
			if back_pose is Transform3D:
				best_pose = back_pose
				best_seg = back
				best_route_dist = float(course.route_distances[back]) if back < course.route_distances.size() else min_dist_m
				break

	if best_pose == null:
		best_pose = _fallback_surface_pose(space, excluded, raw_point, raw_dir)
		best_seg = raw_seg
		best_route_dist = raw_route_dist

	return {
		"pose": best_pose,
		"sector_index": sector_idx,
		"route_segment": best_seg,
		"route_distance_m": clampf(best_route_dist, min_dist_m, max_dist_m),
	}


func _apply_sector_rescue_reposition(pose: Transform3D, sector_idx: int, route_segment: int = -1, route_distance_m: float = NAN) -> void:
	var target: Vector3 = pose.origin
	var stream_node := track_visual.get_node_or_null("VisualSectorStream") if track_visual != null else null
	if stream_node != null and stream_node.has_method("ensure_point_ready_for_recovery"):
		stream_node.call("ensure_point_ready_for_recovery", target)
	var grass_node := get_node_or_null("StageGrass")
	if grass_node != null and grass_node.has_method("sync_to_position"):
		grass_node.call("sync_to_position", target)
	var bushes_node := get_node_or_null("StageBushes")
	if bushes_node != null and bushes_node.has_method("sync_to_position"):
		bushes_node.call("sync_to_position", target)
	vehicle.rescue_to_pose(pose)
	if route_segment >= 0:
		course.reset_progress_to_route_point(route_segment, route_distance_m, target)
	else:
		course.reset_progress_to_sector_start(sector_idx, target)
	course.generation = vehicle.simulation.session_generation
	competition.generation = course.generation
	camera_rig.snap_to_target()
	pacenotes.on_rescue(target)
	if not practice_mode and event_weather.calendar_active:
		event_weather.on_rescue(target)
		if event_weather.procedural_active:
			_sync_procedural_shader_field(true)
	_last_vehicle_position_for_oob = target
	_has_last_vehicle_position_for_oob = true


func _reposition_vehicle_on_course() -> bool:
	var pose_data := _compute_bounded_nearest_rescue_pose()
	if not (pose_data.get("pose") is Transform3D):
		return false
	_apply_sector_rescue_reposition(
		pose_data.pose as Transform3D,
		int(pose_data.get("sector_index", 0)),
		int(pose_data.get("route_segment", -1)),
		float(pose_data.get("route_distance_m", NAN))
	)
	return true


func _cancel_active_rescue() -> void:
	_rescue_sequence_token += 1
	rescue_in_progress = false
	_rescue_cooldown_s = 0.0
	_has_last_vehicle_position_for_oob = false
	if _rescue_fade_overlay != null:
		_rescue_fade_overlay.reset_immediate()


func _on_oob_trigger_entered(body: Node3D, _trigger_area: Area3D) -> void:
	if body != vehicle:
		return
	if not session_ready or rescue_in_progress or _rescue_cooldown_s > 0.0:
		return
	if competition.complete or awaiting_setup or stage_transition_running or get_tree().paused:
		return
	_start_rescue_sequence(_I18n.t("hud.session.rescue_off_road"))


func _start_rescue_sequence(reason: String, extra_penalty_ms: int = 0) -> void:
	if not session_ready or vehicle == null or rescue_in_progress or competition.complete or awaiting_setup or stage_transition_running:
		return
	rescue_in_progress = true
	rescue_count += 1
	_rescue_sequence_token += 1
	var token := _rescue_sequence_token
	var rescue_origin := vehicle.global_position
	input_controller.set_controls_enabled(false)
	vehicle.freeze = true
	vehicle.linear_velocity = Vector3.ZERO
	vehicle.angular_velocity = Vector3.ZERO
	event_clock.set_paused(true)
	var should_penalize := course.running
	var penalty_ms := maxi(RESCUE_PENALTY_MS, int(competition.balance.get("reset_penalty_ms", RESCUE_PENALTY_MS))) + maxi(0, extra_penalty_ms)
	if should_penalize:
		competition.add_penalty("player", penalty_ms, reason)
	var use_fade := rescue_fade_enabled and _rescue_fade_overlay != null
	if use_fade:
		await _rescue_fade_overlay.fade_out(RESCUE_FADE_OUT_S)
		if token != _rescue_sequence_token or not is_inside_tree():
			return
	var pose_data := _compute_bounded_nearest_rescue_pose(rescue_origin)
	if pose_data.get("pose") is Transform3D:
		_apply_sector_rescue_reposition(
			pose_data.pose as Transform3D,
			int(pose_data.get("sector_index", 0)),
			int(pose_data.get("route_segment", -1)),
			float(pose_data.get("route_distance_m", NAN))
		)
	if use_fade:
		await get_tree().physics_frame
		if token != _rescue_sequence_token or not is_inside_tree():
			return
		await get_tree().physics_frame
		if token != _rescue_sequence_token or not is_inside_tree():
			return
		vehicle.freeze = true
		vehicle.linear_velocity = Vector3.ZERO
		vehicle.angular_velocity = Vector3.ZERO
		if RESCUE_BLACK_HOLD_S > 0.0:
			await get_tree().create_timer(RESCUE_BLACK_HOLD_S, false).timeout
			if token != _rescue_sequence_token or not is_inside_tree():
				return
	if should_penalize:
		head_up_display.show_penalty(penalty_ms)
	else:
		head_up_display.show_status(_I18n.t("hud.session.status_car_reset"), Color(0.95, 0.72, 0.24), 2.2)
	if use_fade:
		await _rescue_fade_overlay.fade_in(RESCUE_FADE_IN_S)
		if token != _rescue_sequence_token or not is_inside_tree():
			return
	_rescue_cooldown_s = RESCUE_POST_COOLDOWN_S
	rescue_in_progress = false
	if not competition.complete and not awaiting_setup and not stage_transition_running:
		vehicle.freeze = false
		input_controller.set_controls_enabled(true)
		event_clock.set_paused(false)
	head_up_display.set_session_state(get_session_state())


func _sync_and_warmup_stage_vegetation() -> void:
	if not is_instance_valid(vehicle):
		return
	var pos := vehicle.global_position
	var grass_node := get_node_or_null("StageGrass")
	var bushes_node := get_node_or_null("StageBushes")
	if grass_node != null and grass_node.has_method("sync_to_position"):
		grass_node.call("sync_to_position", pos)
	if bushes_node != null and bushes_node.has_method("sync_to_position"):
		bushes_node.call("sync_to_position", pos)
	if DisplayServer.get_name() == "headless":
		return
	var cam := get_viewport().get_camera_3d() if get_viewport() != null else null
	if cam == null:
		return
	var warmup := Node3D.new()
	warmup.name = "VegetationPipelineWarmup"
	cam.add_child(warmup)
	warmup.position = Vector3(0.0, 0.0, -3.0)
	var seen_mats := {}
	for veg_node in [grass_node, bushes_node]:
		if veg_node == null:
			continue
		var entries_var: Variant = veg_node.get("_ichu_entries")
		if not (entries_var is Array):
			continue
		for entry_var in (entries_var as Array):
			if not (entry_var is Dictionary):
				continue
			var entry: Dictionary = entry_var as Dictionary
			var mat := entry.get("material") as Material
			var mesh := entry.get("mesh") as Mesh
			if mat == null or mesh == null or seen_mats.has(mat):
				continue
			seen_mats[mat] = true
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.mesh = mesh
			mm.instance_count = 1
			mm.set_instance_transform(0, Transform3D(Basis.from_scale(Vector3.ONE * 0.002), Vector3.ZERO))
			var mi := MultiMeshInstance3D.new()
			mi.multimesh = mm
			mi.material_override = mat
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			warmup.add_child(mi)
	if warmup.get_child_count() > 0:
		await get_tree().process_frame
		await get_tree().process_frame
	warmup.queue_free()


func _rescue_pose_on_road(
	space: PhysicsDirectSpaceState3D, excluded: Array[RID], candidate: Vector3, direction: Vector3,
) -> Variant:
	var ray := PhysicsRayQueryParameters3D.create(candidate + Vector3.UP * 3.0, candidate - Vector3.UP * 6.0, 1, excluded)
	var center := space.intersect_ray(ray)
	if center.is_empty() or not center.collider.get_meta("is_stage_road", false):
		return null
	var up: Vector3 = center.normal
	if up.y < 0.65:
		return null
	var right := direction.cross(up).normalized()
	if right.is_zero_approx():
		return null
	var basis := Basis(right, up, right.cross(up))
	var surface: Vector3 = center.position
	var highest := -INF
	var lowest := INF
	for i in 4:
		var offset: Vector3 = basis * vehicle.simulation.wheel_positions_local[i]
		var wheel: Vector3 = surface + offset
		ray.from = wheel + up * 0.7
		ray.to = wheel - up * 0.9
		var hit := space.intersect_ray(ray)
		if hit.is_empty() or hit.collider.get_meta("collision_role", "") != "terrain":
			return null
		if (hit.normal as Vector3).dot(up) < 0.8:
			return null
		var height := ((hit.position as Vector3) - wheel).dot(up) + vehicle.simulation.wheel_radii[i]
		highest = maxf(highest, height)
		lowest = minf(lowest, height)
	if highest - lowest > 0.14:
		return null
	var pose := Transform3D(basis, surface + up * (highest + 0.04))
	var query := PhysicsShapeQueryParameters3D.new()
	query.collision_mask = vehicle.collision_mask
	query.exclude = excluded
	query.margin = 0.02
	for child in vehicle.get_children():
		if child is CollisionShape3D and not child.disabled:
			query.shape = child.shape
			query.transform = pose * child.transform
			if not space.intersect_shape(query, 1).is_empty():
				return null
	return pose


func on_vehicle_reset_requested(extra_penalty_ms: int = 0) -> void:
	if competition.complete or rescue_in_progress:
		return
	_start_rescue_sequence(_I18n.t("hud.session.repair_on_stage") if extra_penalty_ms > 0 else _I18n.t("hud.session.rescue"), extra_penalty_ms)


func on_quick_repair_radiator_requested(heavy: bool = false) -> bool:
	return on_quick_repair_requested("cooling", heavy)


func on_quick_repair_requested(target: String, heavy: bool = false) -> bool:
	if (competition.complete and not can_open_between_stage_workshop()) or vehicle == null or vehicle.simulation == null:
		return false
	vehicle.ensure_tire_inventory()
	var kit_index := 1 if heavy else 0
	if not vehicle.tire_inventory.repair_kits[kit_index]:
		return false
	var recovery := 0.50 if heavy else 0.20
	var repaired := false
	match target:
		"headlights":
			if competition.complete or not vehicle.headlights_damaged():
				return false
			return _repair_headlights_with_kit(kit_index)
		"cooling", "radiator":
			var tm: VehicleThermalModel = vehicle.simulation.thermal_model
			if tm != null:
				repaired = tm.quick_repair_cooling(recovery)
		"brakes":
			var brakes: Array[float] = vehicle.simulation.brake_collision_loss
			for i in brakes.size():
				if brakes[i] > 0.001:
					brakes[i] = maxf(0.0, brakes[i] - recovery)
					repaired = true
		"alignment":
			var align: Array[float] = vehicle.simulation.alignment_collision_damage
			for i in align.size():
				if align[i] > 0.001:
					align[i] = maxf(0.0, align[i] - recovery)
					repaired = true
		_:
			return false
	if not repaired:
		return false
	vehicle.tire_inventory.repair_kits[kit_index] = false
	_sync_repaired_published_state()
	var penalty := 60000 if heavy else 30000
	if competition.complete:
		var charges: Dictionary = event_manager.service_penalties_ms
		charges[session_track_id] = int(charges.get(session_track_id, 0)) + penalty
		_save_mounted_tire_condition()
		event_manager.save()
	if repair_sound != null:
		repair_sound.play()
	return true


func _repair_headlights_with_kit(kit_index: int) -> bool:
	var previous_damage := vehicle.damage_snapshot()
	if not vehicle.repair_headlights():
		return false
	vehicle.tire_inventory.repair_kits[kit_index] = false
	if practice_mode or event_manager == null:
		competition.add_penalty("player", 30000, _I18n.t("hud.session.penalty_headlights"))
	else:
		var charges: Dictionary = event_manager.service_penalties_ms
		var previous_charge: Variant = charges.get(session_track_id)
		var previous_event_damage: Dictionary = event_manager.vehicle_damage_state
		var previous_event_tires: Dictionary = event_manager.tire_inventory_state
		var previous_mounted_condition: Array = event_manager.mounted_tire_condition.duplicate(true)
		var previous_setup: Dictionary = event_manager.setup_values.duplicate(true)
		charges[session_track_id] = int(charges.get(session_track_id, 0)) + 30000
		_save_mounted_tire_condition()
		if not event_manager.save():
			if previous_charge == null:
				charges.erase(session_track_id)
			else:
				charges[session_track_id] = previous_charge
			event_manager.vehicle_damage_state = previous_event_damage
			event_manager.tire_inventory_state = previous_event_tires
			event_manager.mounted_tire_condition = previous_mounted_condition
			event_manager.setup_values = previous_setup
			vehicle.tire_inventory.repair_kits[kit_index] = true
			vehicle.restore_damage(previous_damage)
			return false
	if repair_sound != null:
		repair_sound.play()
	return true


func on_between_stage_pressure_commit(penalty_ms: int) -> void:
	if penalty_ms <= 0 or not competition.complete or not can_open_between_stage_workshop():
		return
	var charges: Dictionary = event_manager.service_penalties_ms
	charges[session_track_id] = int(charges.get(session_track_id, 0)) + penalty_ms
	_sync_event_manager_axle_pressures()
	_save_mounted_tire_condition()
	event_manager.save()


func _sync_event_manager_axle_pressures() -> void:
	if practice_mode or event_manager == null or vehicle == null or vehicle.simulation == null:
		return
	var current: Dictionary = vehicle.simulation.current_setup_values()
	if event_manager.get("setup_values") is Dictionary:
		event_manager.setup_values["garage.front_pressure"] = float(current.get("garage.front_pressure", 180.0))
		event_manager.setup_values["garage.rear_pressure"] = float(current.get("garage.rear_pressure", 180.0))


func _sync_repaired_published_state() -> void:
	if vehicle == null or vehicle.simulation == null:
		return
	var pub: Variant = vehicle.get("published_state")
	if not (pub is Dictionary):
		return
	var wheels: Variant = (pub as Dictionary).get("wheels", [])
	if wheels is Array:
		var brakes: Array[float] = vehicle.simulation.brake_collision_loss
		var align: Array[float] = vehicle.simulation.alignment_collision_damage
		for i in (wheels as Array).size():
			var w: Variant = (wheels as Array)[i]
			if w is Dictionary:
				if i < brakes.size():
					(w as Dictionary)["brake_collision_loss"] = brakes[i]
				if i < align.size():
					(w as Dictionary)["alignment_collision_damage"] = align[i]


var _weather_visual_elapsed := 0.1


var _saab_status: Label

func _unhandled_key_input(event: InputEvent) -> void:
	if not session_ready or vehicle == null or awaiting_setup or rescue_in_progress:
		return
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_L:
		var drive := vehicle.simulation.powertrain_model
		if drive.freewheel_enabled:
			drive.toggle_freewheel_lock(vehicle.linear_velocity.length() < 0.3)
			get_viewport().set_input_as_handled()


func _update_freewheel_display() -> void:
	if is_instance_valid(_saab_status):
		_saab_status.hide()


func _physics_process(delta: float) -> void:
	if not session_ready or vehicle == null:
		return
	if _rescue_cooldown_s > 0.0:
		_rescue_cooldown_s = maxf(0.0, _rescue_cooldown_s - delta)
	_update_freewheel_display()
	stage_markers.update_finish(vehicle.global_position)
	elapsed_seconds += delta
	# Mientras se elige reglaje: cuenta atrás, reloj y coche detenidos.
	if awaiting_setup:
		event_weather.tick_visual(delta)
		head_up_display.set_session_state(get_session_state())
		return
	# Durante el rescate con fade: reloj, cronómetro y detección de caída en pausa.
	if rescue_in_progress:
		head_up_display.set_session_state(get_session_state())
		return
	# Reloj ambiental único: avanza en cuenta atrás y conducción, se detiene
	# en pausa, carga y pantallas de resultados. Nunca toca Engine.time_scale.
	var driving_window = not competition.complete or start_sequence.readout().get("phase", "") in ["ready", "go"]
	var clock_advancing: bool = driving_window and not get_tree().paused
	event_clock.tick(delta, clock_advancing)
	# Controlador climático: proyección + evolución + adaptadores (fuente única).
	if event_weather.calendar_active and (not practice_mode or event_weather.procedural_active):
		event_weather.update_vehicle_position(vehicle.global_position)
		if clock_advancing and not event_weather.five_sector_snapshot_active:
			event_weather.advance_ambient(delta * maxf(event_clock.rate, 0.0), event_weather.solar_factor_for_hour(event_clock.hour_of_day()))
		event_weather.tick_visual(delta)
		_weather_visual_elapsed += delta
		if _weather_visual_elapsed >= 0.1:
			_weather_visual_elapsed = fmod(_weather_visual_elapsed, 0.1)
			event_weather.apply_to_adapters(weather_sky_node, weather_controller_node, terrain_wetness, event_clock.hour_of_day(), vehicle.linear_velocity)
			if not event_weather.five_sector_snapshot_active:
				_sync_procedural_shader_field()
		# Cauces: mismo tiempo simulado y ventana de avance que el ambiente.
		# La posición del coche no modifica el clima asignado a ningún río.
		if clock_advancing:
			_advance_rivers(delta * maxf(event_clock.rate, 0.0))
	elif river_channels != null and (practice_mode or session_mode == "single_stage"):
		# Práctica: convierte la selección de clima (incluida la ruta TCA
		# que corresponda) a mm/h en un único adaptador.
		if clock_advancing:
			river_channels.practice_choice = _practice_weather_choice()
			_advance_rivers(delta)
	if not competition.complete:
		var signal_state: Dictionary = start_sequence.advance(delta, vehicle.global_position, vehicle.linear_velocity.length())
		stage_markers.set_phase(start_sequence.readout().phase)
		for event: String in signal_state.events:
			if event == "click":
				start_click.play()
				var remaining: int = 3 - int(floor(start_sequence.elapsed - 0.5))
				pacenotes.on_start_countdown(clampi(remaining, 1, 3))
			elif event == "go":
				course.clock_started = true
				start_horn.play()
				pacenotes.on_start_countdown(0)
			elif event == "false_start":
				competition.add_penalty("player", 10000, _I18n.t("hud.session.penalty_false_start"))
				head_up_display.show_status(_I18n.t("hud.session.status_false_start"), Color(1.0, 0.25, 0.1), 3.0)
		var previous_sector: int = competition.sector
		course.advance(vehicle.global_position, float(signal_state.racing_dt), vehicle.simulation.session_generation, vehicle.linear_velocity.length())
		pacenotes.advance(vehicle.global_position, float(signal_state.racing_dt) if course.clock_started else delta)
		if course.clock_started:
			competition.update(course.readout())
			if competition.sector > previous_sector and not competition.complete:
				head_up_display.show_partial(competition.sector, competition.partial_delta_ms())
		if competition.complete:
			pacenotes.on_retire()
			apply_competition_controls()
	if not competition.complete and not rescue_in_progress:
		if _has_last_vehicle_position_for_oob and _rescue_cooldown_s <= 0.0 and track_collision != null:
			if track_collision.intersects_oob_segment(_last_vehicle_position_for_oob, vehicle.global_position):
				_start_rescue_sequence(_I18n.t("hud.session.rescue_off_road"))
				head_up_display.set_session_state(get_session_state())
				return
	_last_vehicle_position_for_oob = vehicle.global_position
	_has_last_vehicle_position_for_oob = true
	# Deep descents can legitimately pass below the world's origin.
	var collision_floor := minf(0.0, track_collision.minimum_collision_height_m) if track_collision != null else 0.0
	if vehicle.global_position.y < collision_floor - FALL_DISTANCE_BELOW_STAGE_METRES and not competition.complete and not rescue_in_progress:
		_start_rescue_sequence(_I18n.t("hud.session.rescue_off_road"))
	vehicle.simulation.dirt_accumulating = course.clock_started and not competition.complete and not competition.player_retired
	if vehicle.sleeping:
		vehicle.sleeping = false
	if is_instance_valid(start_queue):
		start_queue.update_visibility(vehicle.global_position)
	if is_instance_valid(rival_field):
		rival_field.update_proximity(vehicle.global_position)
	head_up_display.set_session_state(get_session_state())


func get_session_state() -> Dictionary:
	var course_state: Dictionary = course.readout()
	course_state["label"] = stage_label()
	return {
		"elapsed_seconds": elapsed_seconds,
		"course": course_state,
		"competition": get_competition_panel_state(),
		"pacenotes": {"next_gate": pacenotes.tracker.next_gate, "active_call": pacenotes.call_queue.get_active_record()},
		"start_sequence": start_sequence.readout() if not competition.complete else {},
		"run_identifier": run_identifier,
		"physics_engine": str(ProjectSettings.get_setting("physics/3d/physics_engine")),
		"physics_ticks_per_second": Engine.physics_ticks_per_second,
		"start_position": start_position,
		"start_heading": start_heading,
		"start_queue_count": start_queue.placed_bodies.size() if is_instance_valid(start_queue) else 0,
		"start_queue_rivals": start_queue.placed_rivals.duplicate(true) if is_instance_valid(start_queue) else [],
		"rival_incidents_count": rival_field.incident_bodies.size() if is_instance_valid(rival_field) else 0,
		"finish_parked_count": rival_field.finish_bodies.size() if is_instance_valid(rival_field) else 0,
		"telemetry_file_path": telemetry_file_path,
	}


func stage_label() -> String:
	var stage := _I18n.t("stage_select.stage_card_kicker", {"num": _get_stage_number(session_track_id)})
	if not stage_place.is_empty():
		return stage + " · " + stage_place.to_upper()
	var place := str(session_track_id)
	var cut := place.rfind("_stage")
	if cut > 0:
		place = place.substr(0, cut)
	place = place.replace("_", " ").strip_edges().to_upper()
	if place.is_empty():
		return stage
	return stage + " · " + place


func _get_stage_number(id_str: String) -> int:
	var regex := RegEx.new()
	regex.compile("stage(\\d+)")
	var m := regex.search(id_str.to_lower())
	if m != null:
		return m.get_string(1).to_int()
	return 1


func reset_vehicle_to_start() -> void:
	vehicle.reset_to_pose(start_position, start_heading)
	camera_rig.snap_to_target()
	head_up_display.show_status("VEHICLE RESET TO START", Color(0.95, 0.72, 0.24), 2.2)


func apply_competition_controls() -> void:
	# Congelar el coche deja los bucles de audio en las últimas RPM.
	# Pausar la rama completa también suspende los generadores hasta el siguiente intento.
	var audio := vehicle.get_node_or_null("VehicleAudio")
	if audio != null:
		audio.process_mode = Node.PROCESS_MODE_DISABLED if competition.complete else Node.PROCESS_MODE_INHERIT
	# Bloqueo durante la ventana de reglaje: no hay cuenta atrás ni controles.
	if awaiting_setup:
		input_controller.set_controls_enabled(false)
		vehicle.freeze = true
		event_clock.set_paused(true)
		head_up_display.set_session_state(get_session_state())
		return
	input_controller.set_controls_enabled(not competition.complete)
	vehicle.freeze = competition.complete
	if competition.complete:
		vehicle.linear_velocity = Vector3.ZERO
		vehicle.angular_velocity = Vector3.ZERO
		event_clock.set_paused(true)
		if not practice_mode and event_manager != null and event_manager.is_last_stage() and event_manager.status == "running":
			_close_event_stage(false, "")
			event_manager.advance()
	else:
		event_clock.set_paused(false)
	head_up_display.set_session_state(get_session_state())
	_update_panel_for_stage()

func retire_competition_player() -> void:
	_cancel_active_rescue()
	competition.retire_player()
	pacenotes.on_retire()
	apply_competition_controls()

func reset_competition_car() -> void:
	_cancel_active_rescue()
	course.reset_attempt()
	pacenotes.on_retry()
	vehicle.reset_to_pose(start_position, start_heading)
	vehicle.prepare_for_stage()
	input_controller.arm_start_handbrake()
	course.generation = vehicle.simulation.session_generation
	reset_start_sequence()
	camera_rig.snap_to_target()
	var _rm_reset := get_node_or_null("/root/RallyMusic")
	if _rm_reset != null and _rm_reset.has_method("on_start_rally"):
		_rm_reset.call("on_start_rally")
	apply_competition_controls()

func retry_competition_attempt() -> void:
	if not practice_mode:
		if head_up_display != null:
			head_up_display.show_status("MODO OFICIAL: reintentar no reemplaza tiempos", Color(1.0, 0.45, 0.2), 2.5)
		return
	competition.reset_attempt()
	competition.save()
	reset_competition_car()
	if river_channels != null and is_instance_valid(river_channels):
		river_channels.restore_initial()

func can_open_between_stage_workshop() -> bool:
	if not session_ready or practice_mode or session_mode == "single_stage" or awaiting_setup or stage_transition_running:
		return false
	if not competition.complete or competition.player_retired or event_manager == null:
		return false
	if event_manager.status != "running" or event_manager.is_last_stage() or event_manager.current_stage_id() != session_track_id:
		return false
	if event_manager.closed_keys.has("closed:" + session_track_id):
		return false
	if session_track_id in event_manager.event_doc.get("service", {}).get("after_stage_ids", []):
		return false
	var next_id := str(event_manager.stage_order[event_manager.cursor + 1])
	for window in event_manager.setup_windows():
		if window.get("after_stage_id") == session_track_id and window.get("before_stage_id") == next_id:
			return false
	return true


func _open_between_stage_workshop() -> void:
	if can_open_between_stage_workshop() and pause_inventory != null:
		pause_inventory.open_from_results()


func continue_competition() -> void:
	if pause_inventory != null and pause_inventory.opened_from_results:
		return
	if stage_transition_running or not competition.complete:
		return
	if session_mode == "single_stage":
		return
	if event_manager != null and event_manager.status == "finished":
		return
	if practice_mode:
		if competition.next_stage():
			reset_competition_car()
		return
	var _rm_trans := get_node_or_null("/root/RallyMusic")
	if _rm_trans != null and _rm_trans.has_method("on_begin_stage_transition"):
		_rm_trans.call("on_begin_stage_transition")
	_close_event_stage(false, "")
	await _advance_event_stage()

func _leave_setup() -> void:
	get_tree().paused = false
	start_new_competition()


func start_new_competition() -> void:
	if not practice_mode:
		if ResourceLoader.exists("res://scenes/rally/rally_maniac_menu.tscn"):
			get_tree().change_scene_to_file("res://scenes/rally/rally_maniac_menu.tscn")
			return
		if head_up_display != null:
			head_up_display.show_status(_I18n.t("hud.session.status_event_mode"), Color(1.0, 0.45, 0.2), 2.5)
		return
	competition.leg = 1
	competition.history.clear()
	competition.previous_totals.clear()
	competition.player_previous_ms = 0
	competition.confidence = 0.0
	competition.level = 1.0
	competition.seed_value += 1
	competition.begin_stage()
	competition.save()
	reset_competition_car()

func withdraw_event_definitive(reason: String = "") -> void:
	if reason.is_empty():
		reason = _I18n.t("hud.session.withdraw_definitive")
	if practice_mode or event_manager == null:
		retire_competition_player()
		return
	var _rm_wd := get_node_or_null("/root/RallyMusic")
	if _rm_wd != null and _rm_wd.has_method("on_begin_stage_transition"):
		_rm_wd.call("on_begin_stage_transition")
	_close_event_stage(true, reason)
	_advance_event_stage()


func _exit_tree() -> void:
	_save_mounted_tire_condition()
	if session_ready and not practice_mode and event_manager != null and event_weather.calendar_active:
		event_manager.save_stage_surface(session_track_id, _combined_surface_snapshot())
		event_manager.save()
	if session_ready and competition.started:
		competition.save()


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		if pacenotes != null and is_instance_valid(pacenotes) and pacenotes.get_parent() == null:
			pacenotes.free()
			pacenotes = null


func setup_pacenotes() -> void:
	pacenotes.name = "RallyPacenotes"
	add_child(pacenotes)
	if head_up_display != null:
		pacenote_hud = preload("res://scenes/rally/cmr2_pacenote_hud.tscn").instantiate()
		head_up_display.add_child(pacenote_hud)
		pacenotes.set_hud(pacenote_hud)
	pacenotes.configure(resolved_stage.paths.pacenotes, course.points if bool(resolved_stage.reverse_route) else [])


func setup_start_audio() -> void:
	start_click = AudioStreamPlayer.new()
	start_click.stream = preload("res://scripts/audio/seamless_vehicle_loop.gd").load_pcm("res://sounds/rally_start/ready_click.wav", false)
	start_click.volume_db = -5.0
	add_child(start_click)
	start_horn = AudioStreamPlayer.new()
	start_horn.stream = preload("res://scripts/audio/seamless_vehicle_loop.gd").load_pcm("res://sounds/rally_start/go_horn.wav", false)
	start_horn.volume_db = -5.0
	add_child(start_horn)
	repair_sound = AudioStreamPlayer.new()
	repair_sound.volume_db = -5.0
	repair_sound.stream = preload("res://sounds/rally_service/smallmedkit1.wav")
	repair_sound.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(repair_sound)

func reset_start_sequence() -> void:
	vehicle.simulation.dirt_accumulating = false
	course.external_start = true
	course.clock_started = false
	course.generation = vehicle.simulation.session_generation
	course.previous_position = vehicle.global_position
	start_sequence.reset(vehicle.global_position)
	if is_instance_valid(stage_markers):
		stage_markers.set_phase("off")
	if start_click != null:
		start_click.stop()
		start_horn.stop()

# --- Evento de Rusia: carga genérica, reloj y continuación ---

func begin_event_session(manager: RefCounted, stage_id: String) -> void:
	event_manager = manager
	practice_mode = false
	track_id = stage_id

func _close_event_stage(definitive: bool, reason: String) -> void:
	if event_manager == null or event_manager.sim == null:
		return
	_save_mounted_tire_condition()
	var measured_ms := int(competition.player_ms + competition.player_penalty_ms)
	var player := {
		"measured_ms": competition.player_ms,
		"penalty_ms": competition.player_penalty_ms,
		"elapsed_ms": measured_ms,
		"retired": competition.player_retired or not competition.complete,
		"definitive": definitive,
		"reason": reason if not reason.is_empty() else competition.player_status,
	}
	# Sincronizar la simulación del manager con la de la sesión.
	event_manager.sim = competition
	# Persistir estados físicos de zonas para continuidad (no se re-sortean).
	if event_weather.calendar_active:
		event_manager.save_stage_surface(session_track_id, _combined_surface_snapshot())
	event_manager.close_current_stage(player)

func _advance_event_stage() -> void:
	if event_manager == null:
		return
	stage_transition_running = true
	if not event_manager.advance():
		stage_transition_running = false
		push_warning("Rally event advance: " + event_manager.error)
		_update_panel_for_stage()
		return
	if event_manager.status == "finished":
		stage_transition_running = false
		_update_panel_for_stage()
		return
	var next_id = event_manager.current_stage_id()
	await load_event_stage(next_id)
	stage_transition_running = false

func load_event_stage(next_id: String) -> void:
	_cancel_active_rescue()
	# Bloquear el bucle de físicas ANTES de cualquier awaits. Si no, en el
	# primer frame el `course` todavía terminado del tramo anterior llama a
	# competition.update() con la simulación ya reconfigurada del nuevo tramo
	# y lo marca `complete` en el verde, dejando el botón "Continuar" activo
	# y permitiendo saltarse una especial con un segundo clic.
	session_ready = false
	_show_loading_overlay()
	await get_tree().process_frame
	vehicle.freeze = true
	input_controller.set_controls_enabled(false)
	event_clock.set_paused(true)
	awaiting_setup = false
	if telemetry_recorder != null:
		telemetry_recorder.set_physics_process(false)
	var resolved = stage_loader.resolve(next_id)
	if resolved.is_empty():
		_hide_loading_overlay()
		push_error("Rally stage: " + stage_loader.error)
		return
	session_track_id = next_id
	track_id = next_id
	resolved_stage = resolved
	if next_id.begins_with("cdi_stage"):
		stage_place = str(resolved.stage_config.get("name", "")).split(" ", true, 5)[-1]
	var stage_config_path: String = (resolved["paths"] as Dictionary)["stage_config"]
	if event_manager != null:
		competition = event_manager.sim
	elif not competition.configure(stage_config_path, event_seed):
		_hide_loading_overlay()
		push_error(competition.error)
		return
	if not _configure_course():
		_hide_loading_overlay()
		return
	# Reinicio entre especiales con objetivos térmicos del compuesto elegido.
	if not practice_mode and event_manager != null and vehicle.has_method("set_tire_compound"):
		vehicle.set_tire_compound(event_manager.confirmed_compound_id)
		vehicle.apply_tire_inventory()
	pacenotes.configure(resolved_stage.paths.pacenotes, course.points if bool(resolved_stage.reverse_route) else [])
	if not await _swap_stage_geometry(resolved):
		_hide_loading_overlay()
		return
	await get_tree().physics_frame
	await get_tree().physics_frame
	_build_puddles()
	_build_rivers()
	_build_stage_grass()
	place_vehicle_on_stage()
	await _sync_and_warmup_stage_vegetation()
	_build_stage_markers()
	_build_start_queue()
	_build_rival_field()
	course.generation = vehicle.simulation.session_generation
	camera_rig.snap_to_target()
	reset_start_sequence()
	if event_manager != null:
		start_clock_for_stage(event_manager.schedule_for(next_id))
		_setup_event_weather()
		# Los saltos de horario entre stages usan antecedentes ya resueltos
		# (integración acotada en generación); no se simulan dos horas con un dt.
		_refresh_stage_weather()
	_sync_garage_stage_metadata()
	session_ready = true
	if telemetry_recorder != null:
		telemetry_recorder.set_physics_process(true)
	apply_competition_controls()
	_update_panel_for_stage()
	_hide_loading_overlay()
	# Servicio Stage 5→6: Resultados → Continuar al servicio → Neumáticos → Aceptar → Stage 6.
	# Sin ventana pendiente vamos directo a pilotar: corte inmediato para que
	# el tema del menú (resultados/transición) no siga en el tramo.
	if not practice_mode and event_manager != null and not event_manager.get_pending_window().is_empty():
		_open_setup_window()
	else:
		var _rm_ready := get_node_or_null("/root/RallyMusic")
		if _rm_ready != null and _rm_ready.has_method("on_start_rally"):
			_rm_ready.call("on_start_rally")
	print("RALLY_STAGE_TRANSITION_READY stage=", next_id)

func _swap_stage_geometry(resolved: Dictionary) -> bool:
	var paths: Dictionary = resolved.get("paths", {})
	var visual_path: String = str(paths.get("visual", ""))
	var collision_path: String = str(paths.get("collision", ""))
	if track_visual == null or track_collision == null or not ResourceLoader.exists(visual_path):
		push_error("No se puede cargar la geometría de " + str(resolved.track_id))
		return false
	track_collision.clear_collision()
	for child in track_visual.get_children():
		child.queue_free()
	await get_tree().process_frame
	var packed := await _load_packed_scene_async(visual_path)
	if packed == null:
		return false
	track_visual.add_child(packed.instantiate())
	var adjuster := RallyStageVisualMaterialAdjuster.new()
	adjuster.adjust_node(track_visual)
	adjuster.free()
	var streaming: Dictionary = resolved.manifest.get("streaming", {})
	var road_context: Node3D
	if not streaming.is_empty():
		var stream := preload("res://scripts/rally/rally_visual_sector_stream.gd").new()
		stream.name = "VisualSectorStream"
		stream.sky_node = weather_sky_node
		stream.use_cdi_gravel_road = str(resolved.stage_config.get("surface", "")) != "asphalt"
		if str(resolved.track_id).begins_with("cdi_stage"):
			var palette_rally_id := str(event_manager.event_doc.get("event_id", "")) if event_manager != null else ""
			if not stream.load_cdi_palette(visual_path.get_base_dir(), palette_rally_id):
				push_error("Could not load the terrain palette for " + str(resolved.track_id))
				stream.free()
				return false
			if map_course != null and map_course.points.size() >= 2:
				stream.build_road_distance_mask(map_course.points)
		var proc_active := _is_procedural_climate_active(resolved)
		var source: Dictionary = resolved.manifest.get("source", {})
		if source.get("surface_texture_pack") == "asfalto_estepa":
			var snow_station := -1.0 if proc_active else float(source.get("snow_road_station_m", -1.0))
			var keep_ticlio := proc_active and float(source.get("snow_road_station_m", -1.0)) >= 0.0
			if not stream.load_cdi_asphalt(snow_station, keep_ticlio):
				push_error("Could not load asfalto_estepa textures for " + str(resolved.track_id))
				stream.free()
				return false
			stream.road_wetness = terrain_wetness
		stream.tune_materials(track_visual)
		if proc_active and event_weather.procedural_active and event_weather.stage_id == str(resolved.map_id):
			stream.sync_procedural_surface(event_weather.surface_field_packet())
		var context_spec: Dictionary = resolved.manifest.get("road_context", {})
		if not context_spec.is_empty():
			var context_path := visual_path.get_base_dir().path_join(str(context_spec.path))
			var context_scene := load(context_path) as PackedScene
			if context_scene == null:
				stream.free()
				return false
			road_context = context_scene.instantiate() as Node3D
			if not stream.tune_road_context(road_context):
				road_context.free()
				stream.free()
				return false
			track_visual.add_child(road_context)
			stream.road_wetness = terrain_wetness
		track_visual.add_child(stream)
		var index_path := visual_path.get_base_dir().path_join(str(streaming.index))
		if not await stream.configure(index_path, vehicle, start_position, float(streaming.cell_m)):
			return false
	if terrain_wetness != null:
		terrain_wetness.bind_visual_root(track_visual)
		if not _is_procedural_climate_active(resolved) and not practice_mode and event_weather.calendar_active and event_manager != null:
			_assign_wetness_zones(event_manager.weather_entry_for(session_track_id))
	# Stage metadata is a fallback for road meshes with no material labels.
	# Individual collision road materials can still override it.
	var stage_data: Dictionary = resolved.get("stage_config", {})
	track_collision.procedural_ss04_asphalt_mode = _is_procedural_climate_active(resolved) and str(resolved.map_id) == "cdi_stage4"
	track_collision.terrain_surface_group = "Road" if str(stage_data.get("surface", "")).to_lower() == "asphalt" else "Gravel"
	track_collision.collision_scene_path = collision_path
	if not await track_collision.build_collision(track_visual, road_context):
		return false
	if str(resolved.map_id) in ["cdi_stage1", "cdi_stage2", "cdi_stage3", "cdi_stage4"]:
		if not track_collision.install_cdi_underbody(vehicle):
			push_error("CDI underbody road initialization failed")
			return false
	return true


func _show_loading_overlay(text: String = "") -> void:
	var overlay := get_node_or_null("/root/RallyLoadingOverlay")
	if overlay != null and overlay.has_method("show_loading"):
		overlay.call("show_loading", text)


func _hide_loading_overlay() -> void:
	var overlay := get_node_or_null("/root/RallyLoadingOverlay")
	if overlay != null and overlay.has_method("hide_loading"):
		overlay.call("hide_loading")


func _load_packed_scene_async(path: String) -> PackedScene:
	var overlay := get_node_or_null("/root/RallyLoadingOverlay")
	if overlay != null and overlay.has_method("load_packed_scene_async"):
		return await overlay.load_packed_scene_async(path)
	if ResourceLoader.has_cached(path):
		return ResourceLoader.load(path) as PackedScene
	var err := ResourceLoader.load_threaded_request(path, "PackedScene")
	if err != OK:
		return ResourceLoader.load(path) as PackedScene
	while true:
		var status := ResourceLoader.load_threaded_get_status(path)
		if status == ResourceLoader.THREAD_LOAD_LOADED:
			return ResourceLoader.load_threaded_get(path) as PackedScene
		if status == ResourceLoader.THREAD_LOAD_FAILED or status == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
			return null
		await get_tree().process_frame
	return null

func start_clock_for_stage(schedule: Dictionary) -> void:
	# Salta a la hora efectiva de salida del competidor (empieza la cuenta atrás unos segundos antes).
	var date := str(schedule.get("effective_date", schedule.get("date", event_clock.event_date)))
	var seconds := float(schedule.get("effective_seconds_of_day", -1.0))
	if seconds < 0.0:
		var start_str := str(schedule.get("effective_hms", schedule.get("start", "08:00")))
		var parts := start_str.split(":")
		var h := int(parts[0]) if parts.size() >= 1 else 8
		var m := int(parts[1]) if parts.size() >= 2 else 0
		var s := int(parts[2]) if parts.size() >= 3 else 0
		seconds = float(h * 3600 + m * 60 + s)
	vehicle.set_stage_headlights(seconds / 3600.0)
	var countdown_lead := 5.0
	if event_manager != null and not event_manager.event_doc.is_empty():
		countdown_lead = float(((event_manager.event_doc.get("ambient", {}) as Dictionary).get("countdown_starts_seconds_before_scheduled", 5.0)))
	event_clock.set_rate(ambient_rate_for_stage())
	event_clock.set_paused(false)
	if bool(schedule.get("start_order_frozen", false)):
		countdown_lead = start_sequence.GO_AT * event_clock.rate
	event_clock.jump_to(date, seconds - countdown_lead, "stage_start")

func ambient_rate_for_stage() -> float:
	if event_manager != null:
		return float(event_manager.ambient_rate) if float(event_manager.ambient_rate) in EventClockScript.ALLOWED_RATES else 1.0
	return 1.0

func _update_panel_for_stage() -> void:
	if head_up_display == null or head_up_display.competition_panel == null:
		return
	var panel: Control = head_up_display.competition_panel
	panel.present(get_competition_panel_state(), get_viewport().get_visible_rect().size)


func _is_procedural_climate_active(resolved: Dictionary = {}) -> bool:
	if procedural_climate_override == 0:
		return false
	var target: Dictionary = resolved if not resolved.is_empty() else resolved_stage
	var target_id := str(target.get("track_id", session_track_id))
	var cfg := RallyWeatherScheduler.resolve_procedural_climate_config(target_id)
	if cfg.is_empty():
		return false
	if procedural_climate_override == 1:
		return true
	var stage_cfg: Dictionary = target.get("stage_config", {})
	var inline_proc: Variant = stage_cfg.get("procedural_climate", {})
	if inline_proc is Dictionary and bool((inline_proc as Dictionary).get("enabled", false)):
		return true
	return bool(cfg.get("enabled", false))


func _resolve_procedural_climate_mode(resolved: Dictionary = {}) -> String:
	var ovr := procedural_mode_override.strip_edges().to_lower()
	if not ovr.is_empty():
		return ovr
	if event_manager != null and not practice_mode:
		var mgr_mode := str(event_manager.climate_mode).strip_edges().to_lower()
		if not mgr_mode.is_empty():
			return mgr_mode
		if int(event_manager.save_mode_version) < 2:
			return "procedural_v1"
	var target: Dictionary = resolved if not resolved.is_empty() else resolved_stage
	var stage_cfg: Dictionary = target.get("stage_config", {})
	var inline_proc: Variant = stage_cfg.get("procedural_climate", {})
	if inline_proc is Dictionary and (inline_proc as Dictionary).has("mode"):
		return str((inline_proc as Dictionary).get("mode", "five_sector_snapshot")).strip_edges().to_lower()
	return "five_sector_snapshot"


func _sync_procedural_shader_field(force: bool = false) -> void:
	if not event_weather.procedural_active or track_visual == null:
		return
	var stream := track_visual.get_node_or_null("VisualSectorStream") as RallyVisualSectorStream
	if stream != null:
		var known_revision := -1 if force else stream.surface_field_revision()
		stream.sync_procedural_surface(event_weather.surface_field_packet(known_revision), force)


func _setup_event_weather() -> void:
	var proc_active := _is_procedural_climate_active(resolved_stage)
	var route_path: String = (resolved_stage.get("paths", {}) as Dictionary).get("route", "res://data/rally/%s_route.json" % session_track_id)
	if proc_active:
		var seed_val: int = int(event_manager.seed_value) if event_manager != null else event_seed
		var schedule: Dictionary = event_manager.schedule_for(session_track_id) if event_manager != null else {}
		var date_str := str(schedule.get("effective_date", schedule.get("date", event_clock.event_date)))
		var hour_val := sky_start_hour
		if schedule.has("effective_hour"):
			hour_val = float(schedule.get("effective_hour", sky_start_hour))
		elif schedule.has("start"):
			var parts := str(schedule.get("start", "09:40")).split(":")
			if parts.size() >= 2:
				hour_val = float(int(parts[0])) + float(int(parts[1])) / 60.0
		var raw_surface := str((resolved_stage.get("stage_config", {}) as Dictionary).get("surface", "asphalt")).to_lower()
		var surface_type := "gravel" if "gravel" in raw_surface else ("dirt" if ("dirt" in raw_surface or "mud" in raw_surface) else "asphalt")
		var regime := procedural_regime_override.strip_edges()
		if regime.is_empty():
			var choice := ""
			if event_manager == null:
				choice = _practice_weather_choice()
			elif event_manager.cursor == 0:
				choice = event_manager.initial_weather
			regime = RallyWeatherScheduler.procedural_regime_from_choice(choice)
		var proc_mode := _resolve_procedural_climate_mode(resolved_stage)
		var configured_ok := false
		if proc_mode == "procedural_v1":
			configured_ok = event_weather.configure_procedural(map_id, route_path, seed_val, date_str, hour_val, surface_type, regime)
		else:
			var base_abs := float(schedule.get("base_abs_seconds", -1.0))
			var eff_abs := float(schedule.get("effective_abs_seconds", -1.0))
			if base_abs < 0.0:
				base_abs = float(EventManagerScript.datetime_to_abs_seconds(event_clock.event_date, "00:00")) + sky_start_hour * 3600.0
				eff_abs = base_abs
			if eff_abs < 0.0:
				eff_abs = base_abs
			var season_arg := str(schedule.get("base_date", date_str))
			configured_ok = event_weather.configure_five_sector_snapshot(
				map_id, route_path, seed_val, season_arg, base_abs, eff_abs, surface_type, regime
			)
		if not configured_ok:
			push_warning("Clima procedural del evento: " + event_weather.error)
			return
		if event_manager != null and not practice_mode and event_manager.climate_mode.is_empty():
			event_manager.climate_mode = proc_mode
		vehicle.simulation.set_weather_controller(event_weather)
		if terrain_wetness != null and terrain_wetness.has_method("bind_shared_provider"):
			terrain_wetness.bind_shared_provider(event_weather)
		var snap_p: Dictionary = event_manager.stage_surface_snapshot(session_track_id) if event_manager != null else {}
		if not snap_p.is_empty() and snap_p.has("surface"):
			event_weather.restore_snapshot(snap_p)
		else:
			event_weather.reset_projection()
		_sync_procedural_shader_field(true)
		if vehicle != null and vehicle.simulation != null and vehicle.simulation.puddle_system != null:
			var pud: Node = vehicle.simulation.puddle_system
			if event_weather.five_sector_snapshot_active and pud.has_method("apply_fixed_snapshot_fills"):
				pud.call("apply_fixed_snapshot_fills")
		if river_channels != null and is_instance_valid(river_channels):
			_init_rivers_from_snapshot()
		return
	if practice_mode or event_manager == null:
		return
	var entry: Dictionary = event_manager.weather_entry_for(session_track_id)
	if entry.is_empty():
		push_warning("Sin cronograma climático para " + session_track_id)
		return
	if not event_weather.configure(session_track_id, entry, route_path):
		push_warning("Clima del evento: " + event_weather.error)
		return
	# Fuente única: el proveedor alimenta física, materiales y HUD.
	vehicle.simulation.set_weather_controller(event_weather)
	if terrain_wetness != null and terrain_wetness.has_method("bind_shared_provider"):
		terrain_wetness.bind_shared_provider(event_weather)
	# Restaurar estado físico persistido (reanudar no re-sortea).
	var snap: Dictionary = event_manager.stage_surface_snapshot(session_track_id)
	if not snap.is_empty() and snap.has("surface"):
		event_weather.restore_snapshot(snap)
	else:
		event_weather.reset_projection()
	# Máscara espacial por chunk para no oscurecer todo el mapa de golpe.
	_assign_wetness_zones(entry)
	if river_channels != null and is_instance_valid(river_channels):
		_init_rivers_from_snapshot()


func _player_setup_forecast() -> Dictionary:
	var sectors := event_weather.sector_summary()
	if sectors.is_empty():
		return event_manager.forecast_for_half(event_manager.cursor, 4)
	var wet := 0
	var winter := 0
	for row: Dictionary in sectors:
		if float(row.get("snow_mm", 0.0)) >= 0.3 or float(row.get("ice_mm", 0.0)) >= 0.1 or float(row.get("snow_mm_h", 0.0)) >= 0.4:
			winter += 1
		elif float(row.get("water_mm", 0.0)) >= 0.3 or float(row.get("rain_mm_h", 0.0)) >= 0.4:
			wet += 1
	var surface_name := str((resolved_stage.get("stage_config", {}) as Dictionary).get("surface", "asphalt"))
	var asphalt := surface_name == "asphalt"
	var compound := "asphalt_dry" if asphalt else "gravel_normal"
	if winter >= 2:
		compound = "snow_studded"
	elif winter >= 1 and asphalt:
		compound = "asphalt_mixed"
	elif wet > 0:
		compound = "asphalt_wet" if asphalt else "gravel_wet"
	var allowed: Array = event_manager.get_allowed_compound_ids()
	if not allowed.is_empty() and compound not in allowed:
		compound = event_manager.confirmed_compound_id
	return {
		"summary": _I18n.t("hud.session.forecast_summary", {
			"dry": sectors.size() - wet - winter,
			"wet": wet,
			"snow": winter,
			"total": sectors.size(),
		}),
		"suggested_compound": compound,
	}


func _refresh_stage_weather() -> void:
	if not event_weather.calendar_active:
		return
	event_weather.update_vehicle_position(vehicle.global_position)
	event_weather.tick_visual(2.0)
	event_weather.apply_to_adapters(weather_sky_node, weather_controller_node, terrain_wetness, event_clock.hour_of_day(), vehicle.linear_velocity)
	event_weather.prewarm_precipitation(weather_controller_node)
	_sync_procedural_shader_field()
	if river_channels != null and is_instance_valid(river_channels):
		river_channels.refresh_render()
	weather_sky_node.update_visuals(0.0)


func _resolve_tca_rain_weather_index() -> int:
	if weather_controller_node != null:
		var seasons_var: Variant = weather_controller_node.get("seasons")
		if seasons_var is Array and not (seasons_var as Array).is_empty():
			var season: Variant = (seasons_var as Array)[0]
			if season != null:
				var weathers_var: Variant = season.get("weathers")
				if weathers_var is Array:
					var weathers := weathers_var as Array
					for i in weathers.size():
						var occ: Variant = weathers[i]
						var w: Variant = occ.get("weather") if occ != null else null
						if w == null:
							continue
						var precip: Variant = w.get("precipitation")
						if precip == null:
							continue
						var particles: Variant = precip.get("particles")
						var particles_path := (particles as PackedScene).resource_path.to_lower() if particles is PackedScene else ""
						if not particles_path.contains("snow"):
							return i
	return 3


func _activate_single_stage_dry(cover: float) -> void:
	weather_is_raining = false
	if terrain_wetness != null:
		terrain_wetness.set_rain_intensity(0.0)
	if weather_controller_node == null:
		return
	var seasons: Array = weather_controller_node.get("seasons")
	if seasons.is_empty():
		return
	var weathers: Array = seasons[0].get("weathers")
	var closest := -1
	var distance := INF
	for i in weathers.size():
		var weather: Resource = weathers[i].get("weather")
		if weather == null or weather.get("precipitation") != null:
			continue
		var delta := absf(float(weather.get("large_cloud_cover")) - cover)
		if delta < distance:
			distance = delta
			closest = i
	if closest >= 0:
		weather_start_weather = closest
		weather_controller_node.call("set_weather", closest)
	else:
		var particles := weather_controller_node.get("particle_system") as GPUParticles3D
		if particles != null:
			particles.emitting = false


func _activate_single_stage_rain(precip_mm_h: float) -> void:
	var rain_idx := _resolve_tca_rain_weather_index()
	weather_start_weather = rain_idx
	if weather_controller_node != null and weather_controller_node.has_method("set_weather"):
		weather_controller_node.call("set_weather", rain_idx)
	weather_is_raining = true
	if terrain_wetness != null:
		terrain_wetness.wetness = clampf(precip_mm_h / 8.0, 0.30, 1.0)
		terrain_wetness.set_rain_intensity(clampf(precip_mm_h / 10.0, 0.25, 1.0))
		if terrain_wetness.has_method("apply_wetness"):
			terrain_wetness.call("apply_wetness")


func _apply_single_stage_weather(w: String) -> void:
	var key := w.strip_edges().to_lower()
	var aliases := {
		"soleado": "sunny",
		"nublado": "cloudy",
		"rain": "medium_precipitation",
		"lluvia": "medium_precipitation",
	}
	var state_id: String = str(aliases.get(key, key))
	var preset := {}
	var visual_response := {}
	if FileAccess.file_exists("res://data/weather/rally_weather_presets.json"):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/weather/rally_weather_presets.json"))
		if parsed is Dictionary:
			var doc := parsed as Dictionary
			visual_response = (doc.get("visual_response", {}) as Dictionary)
			var presets := (doc.get("presets", {}) as Dictionary)
			if presets.has(state_id):
				preset = (presets[state_id] as Dictionary)
	if not preset.is_empty():
		var climate := {}
		for k in ["cumulus_coverage", "cirrus_coverage", "irradiance_w_m2", "air_temperature_c", "precipitation_mm_h", "fog_density", "wind_m_s"]:
			var bounds: Variant = preset.get(k, [])
			if bounds is Array and (bounds as Array).size() >= 2:
				climate[k] = (float(bounds[0]) + float(bounds[1])) * 0.5
		var precip := float(climate.get("precipitation_mm_h", 0.0))
		if weather_controller_node != null:
			weather_controller_node.set("time_speed_multiplier", 0.0)
		if precip >= 0.4:
			_activate_single_stage_rain(precip)
		else:
			_activate_single_stage_dry(float(climate.get("cumulus_coverage", 0.0)))
		if weather_sky_node != null and weather_sky_node.has_method("apply_climate"):
			weather_sky_node.apply_climate(climate, visual_response)
			weather_sky_node.update_visuals(0.0)
		return
	match state_id:
		"sunny":
			if weather_sky_node != null:
				weather_sky_node.set_practice_weather(0.1, 0.0)
			weather_start_weather = 0
		"cloudy":
			if weather_sky_node != null:
				weather_sky_node.set_practice_weather(0.6, 0.0)
			weather_start_weather = 1
		"medium_precipitation", "light_precipitation":
			if weather_sky_node != null:
				weather_sky_node.set_practice_weather(0.9, 0.003)
			_activate_single_stage_rain(6.0 if state_id == "medium_precipitation" else 2.5)


func _assign_wetness_zones(entry: Dictionary) -> void:
	if terrain_wetness == null or not terrain_wetness.has_method("assign_material_zones"):
		return
	if event_weather.route_points.is_empty():
		return
	var zones: Array = entry.get("zones", [])
	if zones.size() != 3:
		return
	var bounds := [int((zones[0] as Dictionary).get("start_node", 0)), int((zones[1] as Dictionary).get("start_node", 0)), int((zones[2] as Dictionary).get("start_node", 0)), int((zones[2] as Dictionary).get("end_node_exclusive", 0))]
	terrain_wetness.assign_material_zones(event_weather.route_points, bounds)


func _resolve_stage_country() -> String:
	if not stage_country.is_empty():
		return stage_country
	var place := str(session_track_id)
	var cut := place.rfind("_stage")
	if cut > 0:
		place = place.substr(0, cut)
	place = place.replace("_", " ").strip_edges()
	var country_key := place.to_lower()
	return _I18n.t("countries." + country_key, {}, place.capitalize() if not place.is_empty() else _I18n.t("countries.russia"))


func _resolve_stage_route_path_for_garage() -> String:
	var paths: Variant = resolved_stage.get("paths", {})
	if paths is Dictionary and (paths as Dictionary).has("route"):
		var rp := str((paths as Dictionary).get("route", "")).strip_edges()
		if not rp.is_empty():
			return rp
	return stage_loader.route_path(map_id)


func _resolve_stage_length_m() -> float:
	if course != null and course.route_distances.size() > 0:
		var dist := float(course.route_distances[course.route_distances.size() - 1])
		if dist > 0.0:
			return dist
	var rpath := _resolve_stage_route_path_for_garage()
	if not rpath.is_empty() and FileAccess.file_exists(rpath):
		var file := FileAccess.open(rpath, FileAccess.READ)
		if file != null:
			var parsed: Variant = JSON.parse_string(file.get_as_text())
			if parsed is Dictionary:
				var route_len := float((parsed as Dictionary).get("total_route_length_m", 0.0))
				if route_len > 0.0:
					return route_len
	return 5500.0


func _resolve_stage_weather_label() -> String:
	if event_weather != null and event_weather.procedural_active:
		var live_label := RallyWeatherScheduler.summarize_procedural_sectors_label(event_weather.sector_summary())
		if not live_label.is_empty():
			return live_label
	if event_manager != null and not practice_mode:
		var entry: Dictionary = event_manager.weather_entry_for(session_track_id)
		if not entry.is_empty():
			var dom: Dictionary = RallyWeatherScheduler.get_stage_dominant_weather(entry)
			var dom_name := str(dom.get("name", "")).strip_edges()
			if not dom_name.is_empty():
				return dom_name
	var choice := _practice_weather_choice().strip_edges().to_lower()
	match choice:
		"sunny", "soleado":
			return _I18n.t("weather.names.soleado")
		"clear":
			return _I18n.t("weather.names.despejado")
		"partly_cloudy":
			return _I18n.t("weather.names.intervalos nubosos")
		"cloudy", "nublado":
			return _I18n.t("weather.names.nublado")
		"overcast":
			return _I18n.t("weather.names.cubierto")
		"mist_fog":
			return _I18n.t("weather.names.niebla")
		"drizzle":
			return _I18n.t("weather.names.llovizna")
		"rain", "lluvia", "light_precipitation", "medium_precipitation":
			return _I18n.t("weather.names.lluvia")
		"heavy_precipitation":
			return _I18n.t("weather.names.lluvia intensa")
	if weather_is_raining or weather_start_weather == _resolve_tca_rain_weather_index():
		return _I18n.t("weather.names.lluvia")
	if weather_start_weather == 1:
		return _I18n.t("weather.names.nublado")
	return _I18n.t("weather.names.soleado")


func _collect_garage_stage_metadata() -> Dictionary:
	var sectors: Array = []
	var terrain := _build_garage_terrain_summary(sectors)
	return {
		"stage_id": session_track_id,
		"stage_country": _resolve_stage_country(),
		"stage_length_m": _resolve_stage_length_m(),
		"stage_route_path": _resolve_stage_route_path_for_garage(),
		"stage_weather_label": _resolve_stage_weather_label(),
		"stage_sectors": sectors,
		"stage_terrain": terrain,
	}


func _build_garage_terrain_summary(sectors_out: Array) -> Dictionary:
	var stage_cfg: Dictionary = resolved_stage.get("stage_config", {})
	var manifest: Dictionary = resolved_stage.get("manifest", {})
	var src: Dictionary = manifest.get("source", {})
	var raw_surface := str(stage_cfg.get("surface", "gravel_mud")).to_lower()
	var is_asphalt := raw_surface == "asphalt"
	var total_m := maxf(_resolve_stage_length_m(), 100.0)

	var loose_sum := 0.0
	var mud_sum := 0.0
	var water_sum := 0.0
	var snow_sum := 0.0
	var ice_sum := 0.0
	var rust_samples := 0

	var raw_sectors: Array = event_weather.sector_summary() if event_weather != null else []
	var reverse_route := bool(resolved_stage.get("reverse_route", false))
	if not raw_sectors.is_empty():
		var sec_n := maxi(raw_sectors.size(), 1)
		for si in raw_sectors.size():
			var row: Dictionary = (raw_sectors[si] as Dictionary).duplicate(true)
			var s_start := float(row.get("start_m", float(si) * total_m / float(sec_n)))
			var s_end := float(row.get("end_m", float(si + 1) * total_m / float(sec_n)))
			var s_loose := 0.0
			var s_mud := 0.0
			var s_water := 0.0
			var s_snow := 0.0
			var s_ice := 0.0
			var sub_n := 5
			var lat_pts := [-0.92, -0.46, 0.0, 0.46, 0.92]
			var sec_samples := 0
			for k in sub_n:
				var d := lerpf(s_start, s_end, (float(k) + 0.5) / float(sub_n))
				for lt in lat_pts:
					var st: Dictionary = event_weather.local_surface_state_at_distance(d, lt)
					if not st.is_empty():
						s_loose += float(st.get("loose_gravel_coverage", 0.0))
						s_mud += float(st.get("mud_factor", 0.0))
						s_water += float(st.get("water_coverage", 0.0))
						s_snow += float(st.get("snow_coverage", 0.0))
						s_ice += float(st.get("ice_coverage", 0.0))
						rust_samples += 1
						sec_samples += 1
			var sec_denom := float(maxi(sec_samples, 1))
			row["loose_gravel_coverage"] = s_loose / sec_denom
			row["mud_factor"] = s_mud / sec_denom
			row["water_coverage"] = s_water / sec_denom
			row["snow_coverage"] = s_snow / sec_denom
			row["ice_coverage"] = s_ice / sec_denom
			if reverse_route:
				row["sector_index"] = raw_sectors.size() - 1 - si
				row["start_m"] = maxf(0.0, total_m - s_end)
				row["end_m"] = maxf(0.0, total_m - s_start)
				sectors_out.push_front(row)
			else:
				sectors_out.append(row)
			loose_sum += s_loose
			mud_sum += s_mud
			water_sum += s_water
			snow_sum += s_snow
			ice_sum += s_ice
	elif event_weather != null and event_weather.calendar_active:
		for si in 4:
			var s_start := float(si) * total_m / 4.0
			var s_end := float(si + 1) * total_m / 4.0
			var midpoint := (s_start + s_end) * 0.5
			var mid_st: Dictionary = event_weather.local_surface_state_at_distance(total_m - midpoint if reverse_route else midpoint, 0.0)
			var clim: Dictionary = mid_st.get("climate", {})
			var s_loose := 0.0
			var s_mud := 0.0
			var s_water := 0.0
			var s_snow := 0.0
			var s_ice := 0.0
			var sub_n := 5
			var lat_pts := [-0.92, -0.46, 0.0, 0.46, 0.92]
			var sec_samples := 0
			for k in sub_n:
				var d := lerpf(s_start, s_end, (float(k) + 0.5) / float(sub_n))
				for lt in lat_pts:
					var st: Dictionary = event_weather.local_surface_state_at_distance(total_m - d if reverse_route else d, lt)
					if not st.is_empty():
						s_loose += float(st.get("loose_gravel_coverage", 0.0))
						s_mud += float(st.get("mud_factor", 0.0))
						s_water += float(st.get("water_coverage", 0.0))
						s_snow += float(st.get("snow_coverage", 0.0))
						s_ice += float(st.get("ice_coverage", 0.0))
						rust_samples += 1
						sec_samples += 1
			var sec_denom := float(maxi(sec_samples, 1))
			sectors_out.append({
				"sector_index": si,
				"start_m": s_start,
				"end_m": s_end,
				"air_c": float(mid_st.get("air_c", 16.0)),
				"ground_c": float(mid_st.get("ground_c", 16.0)),
				"cloud_cover": float(clim.get("cumulus_coverage", 0.25)),
				"rain_mm_h": float(mid_st.get("rain_mm_h", clim.get("rain_mm_h", 0.0))),
				"snow_mm_h": float(mid_st.get("snow_mm_h", clim.get("snow_mm_h", 0.0))),
				"water_mm": float(mid_st.get("water_mm", 0.0)),
				"snow_mm": float(mid_st.get("snow_mm", 0.0)),
				"ice_mm": float(mid_st.get("ice_mm", 0.0)),
				"loose_gravel_coverage": s_loose / sec_denom,
				"mud_factor": s_mud / sec_denom,
				"water_coverage": s_water / sec_denom,
				"snow_coverage": s_snow / sec_denom,
				"ice_coverage": s_ice / sec_denom,
			})
			loose_sum += s_loose
			mud_sum += s_mud
			water_sum += s_water
			snow_sum += s_snow
			ice_sum += s_ice

	var rocks_count := 0
	var props_node := get_node_or_null("StageProps")
	if props_node != null and props_node.has_meta("counts"):
		var counts: Variant = props_node.get_meta("counts")
		if counts is Dictionary:
			rocks_count = int((counts as Dictionary).get("rocks", 0))
	if rocks_count == 0 and track_collision != null:
		for child in track_collision.get_children():
			var cname := str(child.name).to_lower()
			if "rock" in cname or "stone" in cname:
				rocks_count += 1
	var slope_tex: Variant = src.get("slope_texture", {})
	var has_rock_slope := slope_tex is Dictionary and "pedregal" in str((slope_tex as Dictionary).get("file", "")).to_lower()

	var puddles_active := 0
	if vehicle != null and vehicle.simulation != null and vehicle.simulation.puddle_system != null:
		var patches_var: Variant = vehicle.simulation.puddle_system.get("patches")
		if patches_var is Array:
			for p in (patches_var as Array):
				if p is Dictionary and float((p as Dictionary).get("fill", 0.0)) > 0.05:
					puddles_active += 1

	return {
		"source": "rust" if (rust_samples > 0 and event_weather != null and event_weather.procedural_active) else "stage_data",
		"is_asphalt": is_asphalt,
		"surface_raw": raw_surface,
		"loose_gravel_avg": loose_sum / float(maxi(rust_samples, 1)),
		"mud_avg": mud_sum / float(maxi(rust_samples, 1)),
		"water_avg": water_sum / float(maxi(rust_samples, 1)),
		"snow_avg": snow_sum / float(maxi(rust_samples, 1)),
		"ice_avg": ice_sum / float(maxi(rust_samples, 1)),
		"roughness": float(stage_cfg.get("roughness", 0.3)),
		"water_cfg": float(stage_cfg.get("water", 0.0)),
		"wetness_cfg": float(stage_cfg.get("wetness", 0.0)),
		"jumps": float(stage_cfg.get("jumps", 0.0)),
		"pothole_count": int(src.get("pothole_count", 0)),
		"rocks_count": rocks_count,
		"has_rock_slope": has_rock_slope,
		"puddles_active": puddles_active,
	}


func _sync_garage_stage_metadata() -> void:
	if garage_panel == null:
		return
	var meta := _collect_garage_stage_metadata()
	if garage_panel.has_method("set_stage_metadata"):
		garage_panel.call("set_stage_metadata", meta)
	else:
		garage_panel.set("circuit_id", meta.get("stage_id", session_track_id))
		garage_panel.set("circuit_country", meta.get("stage_country", _I18n.t("countries.russia")))
		garage_panel.set("circuit_length_m", meta.get("stage_length_m", 5500.0))


func _connect_garage_panel() -> void:
	garage_panel = get_node_or_null(garage_panel_path) as Control
	if garage_panel == null:
		return
	if garage_panel.get("vehicle") == null and vehicle != null:
		garage_panel.set("vehicle", vehicle)
	if not garage_panel.get("garage_closed").is_connected(_on_garage_closed):
		garage_panel.connect("garage_closed", _on_garage_closed)
	_sync_garage_stage_metadata()


func _open_setup_window() -> void:
	if garage_panel == null:
		return
	_sync_garage_stage_metadata()
	# La música la dispara cada panel (garaje -> on_enter_garage,
	# servicio -> on_enter_service) para evitar doble reinicio en el mismo frame.
	if not practice_mode and event_manager != null:
		var window: Dictionary = event_manager.get_pending_window()
		if window.is_empty():
			get_tree().paused = false
			return
		if str(window.get("window_key", "initial")) == "initial" and not event_manager.windows_attended.has("strategy:initial"):
			# Pausa el SceneTree durante la estrategia inicial para que el vehículo no
			# avance ni ejecute _physics_process; antes de abrir el garaje se restaura
			# a false para que _restore_tree_paused en RallyGaragePanel sea false.
			awaiting_setup = true
			vehicle.freeze = true
			input_controller.set_controls_enabled(false)
			event_clock.set_paused(true)
			get_tree().paused = true
			var strat_layer := CanvasLayer.new()
			strat_layer.layer = 115
			strat_layer.process_mode = Node.PROCESS_MODE_ALWAYS
			var strat_screen := preload("res://scripts/rally/rally_tire_strategy_screen.gd").new()
			strat_screen.name = "RallyTireStrategyScreen"
			strat_screen.manager = event_manager
			strat_screen.initial_choice = _initial_tire_choice
			strat_screen.vehicle = vehicle
			if vehicle != null and vehicle.rally_profile.has("display_name"):
				strat_screen.vehicle_name = str(vehicle.rally_profile.get("display_name", vehicle.name))
			strat_layer.add_child(strat_screen)
			add_child(strat_layer)
			strat_screen.back_requested.connect(_leave_setup, CONNECT_DEFERRED)
			strat_screen.strategy_confirmed.connect(func(initial_data: Dictionary) -> void:
				_initial_tire_choice = initial_data.duplicate(true)
				_apply_initial_tire_strategy(initial_data)
				event_manager.windows_attended["strategy:initial"] = true
				event_manager.tire_inventory_state = vehicle.tire_inventory.snapshot()
				event_manager.save()
				strat_layer.queue_free()
				call_deferred("_open_setup_window")
			)
			return
		if str(window.get("window_key", "initial")) != "initial" and not event_manager.windows_attended.has("repairs:" + str(window.get("window_key", ""))):
			awaiting_setup = true
			vehicle.freeze = true
			input_controller.set_controls_enabled(false)
			event_clock.set_paused(true)
			get_tree().paused = true
			var service := preload("res://scripts/rally/rally_service_panel.gd").new()
			add_child(service)
			service.back_requested.connect(_leave_setup, CONNECT_DEFERRED)
			service.confirmed.connect(_open_setup_window, CONNECT_DEFERRED)
			service.open(vehicle, event_manager, window)
			return
		awaiting_setup = true
		setup_open_count += 1
		vehicle.freeze = true
		input_controller.set_controls_enabled(false)
		event_clock.set_paused(true)
		reset_start_sequence()
		var forecast := _player_setup_forecast()
		var start_summary: String = event_manager.player_start_summary_text(session_track_id) if event_manager.has_method("player_start_summary_text") else ""
		var forecast_text := str(forecast.get("summary", ""))
		if not start_summary.is_empty():
			forecast_text = start_summary + ("  ·  " + forecast_text if not forecast_text.is_empty() else "")
		var label := _I18n.t("hud.session.window_service")
		if str(window.get("window_key", "initial")) == "initial":
			var num := _get_stage_number(session_track_id)
			label = _I18n.t("hud.session.window_start_stage", {"num": num})
		elif window.has("before_stage_id"):
			label = _I18n.t("hud.session.window_service_stage", {"stage": str(window.get("before_stage_id", "")).to_upper()})
		if not start_summary.is_empty():
			label += " · " + start_summary.split(" · ")[0]
		garage_panel.circuit_name = label
		var open_tab := str(window.get("initial_tab", "tires"))
		# Si venimos de estrategia inicial o servicio, restaurar paused = false
		# justo antes de abrir el garaje para que guarde _restore_tree_paused = false.
		get_tree().paused = false
		var label_overrides := get_session_compound_label_overrides()
		var forecast_advice := "snow_studded" if str(session_track_id).begins_with("sweden_") else str(forecast.get("suggested_compound", ""))
		if RallyTireCompound.is_valid(forecast_advice):
			forecast_advice = RallyTireCompound.compound_label(forecast_advice, false, label_overrides)
		garage_panel.call("open_garage_for_event", {
			"spare_wheels": vehicle.tire_inventory.spares.size(),
			"wheel_compounds": mounted_wheel_compounds(),
			"initial_tab": open_tab,
			"can_return_to_strategy": str(window.get("window_key", "initial")) == "initial",
			"compound_id": event_manager.draft_compound_id,
			"compound_change_allowed": true,
			"confirmation_required": bool(window.get("confirmation_required", true)),
			"forecast_summary": forecast_text,
			"forecast_advice": forecast_advice,
			"start_order_summary": start_summary,
			"window_label": label,
			"allowed_compound_ids": event_manager.get_allowed_compound_ids(),
			"compound_label_overrides": label_overrides,
			"default_compound_id": str(
				event_manager.event_doc.get(
					"tire_rules", {}
				).get("default_compound_id", "gravel_normal")
			),
		})
		if head_up_display != null:
			var hud_msg := _I18n.t("hud.session.status_setup_quick") if open_tab == "quick" else _I18n.t("hud.session.status_setup_tires")
			head_up_display.show_status(hud_msg, Color(0.95, 0.72, 0.24), 4.0)
	else:
		# Modo Single Stage / Championship / práctica
		awaiting_setup = true
		setup_open_count += 1
		vehicle.freeze = true
		input_controller.set_controls_enabled(false)
		event_clock.set_paused(true)
		reset_start_sequence()
		var num := _get_stage_number(session_track_id)
		var label := _I18n.t("hud.session.window_start_stage", {"num": num})
		garage_panel.circuit_name = label
		var current_compound: String = "gravel_normal"
		if vehicle != null and vehicle.tire_inventory != null and not vehicle.tire_inventory.mounted.is_empty():
			current_compound = vehicle.tire_inventory.mounted[0].compound_id
		var tire_rules := RallyTireCompound.event_rules_for_stage(
			session_track_id
		)
		garage_panel.call("open_garage_for_event", {
			"spare_wheels": vehicle.tire_inventory.spares.size(),
			"wheel_compounds": mounted_wheel_compounds(),
			"initial_tab": "tires",
			"compound_id": current_compound,
			"compound_change_allowed": true,
			"confirmation_required": true,
			"forecast_summary": "",
			"forecast_advice": "",
			"window_label": label,
			"allowed_compound_ids": tire_rules.get(
				"allowed_compound_ids", []
			),
			"compound_label_overrides": tire_rules.get(
				"compound_label_overrides", {}
			),
			"default_compound_id": tire_rules.get(
				"default_compound_id", "gravel_normal"
			),
		})
		if head_up_display != null:
			head_up_display.show_status(_I18n.t("hud.session.status_setup_tires"), Color(0.95, 0.72, 0.24), 4.0)


func _apply_initial_tire_strategy(data: Dictionary) -> void:
	# Construye el pool del evento: 4 montados + N maletera + resto parque.
	if vehicle == null or vehicle.tire_inventory == null:
		return
	var inv = vehicle.tire_inventory
	inv.mounted.clear()
	inv.spares.clear()
	inv.service_stock.clear()
	inv.discarded.clear()
	inv.next_id = 1
	var mounted_cids: Array = data.get("mounted_compounds", ["gravel_normal", "gravel_normal", "gravel_normal", "gravel_normal"])
	for i in 4:
		var cid := str(mounted_cids[i]) if i < mounted_cids.size() else "gravel_normal"
		if not RallyTireCompound.is_valid(cid):
			cid = "gravel_normal"
		inv.mounted.append(inv.item(cid, vehicle.fresh_tire_state(cid, i)))
	var spares_cids: Array = data.get("spares_compounds", [])
	for raw in spares_cids:
		var cid := str(raw)
		if not RallyTireCompound.is_valid(cid):
			continue
		inv.spares.append(inv.item(cid, vehicle.fresh_tire_state(cid)))
		if inv.spares.size() >= inv.capacity:
			break
	var pool_limit := RallyTireInventory.CDI_POOL_SIZE if event_manager != null and event_manager.event_doc.get("event_id") == "cdi_rally" else RallyTireInventory.TOTAL_POOL_SIZE
	var stock_cids: Array = data.get("service_compounds", [])
	for raw in stock_cids:
		var cid := str(raw)
		if not RallyTireCompound.is_valid(cid):
			continue
		inv.service_stock.append(inv.item(cid, vehicle.fresh_tire_state(cid)))
		if inv.total_count() >= pool_limit:
			break
	vehicle.apply_tire_inventory()
	if event_manager != null and not mounted_cids.is_empty():
		event_manager.draft_compound_id = str(mounted_cids[0])


func _on_garage_closed(applied: bool) -> void:
	if not awaiting_setup:
		# Garaje abierto a mitad de tramo: al cerrar volvemos a pilotar,
		# corte inmediato para que el tema del menú no siga en el tramo.
		var _rm_mid := get_node_or_null("/root/RallyMusic")
		if _rm_mid != null and _rm_mid.has_method("on_start_rally"):
			_rm_mid.call("on_start_rally")
		return
	if not applied:
		if not practice_mode and event_manager != null:
			var pending_win: Dictionary = event_manager.get_pending_window()
			if str(pending_win.get("window_key", "initial")) == "initial":
				event_manager.windows_attended.erase("strategy:initial")
		call_deferred("_open_setup_window")
		return
	var setup: Dictionary = garage_panel.call("get_confirmed_setup") if garage_panel != null and garage_panel.has_method("get_confirmed_setup") else {}
	if setup.is_empty() and garage_panel != null:
		var values: Dictionary = garage_panel.draft_values.duplicate(true)
		for wheel in garage_panel.draft_wheel_compounds:
			values["strategy.wheel_compound." + str(wheel)] = garage_panel.draft_wheel_compounds[wheel]
		values["strategy.spare_wheels"] = garage_panel.draft_spare_wheels
		var committed: Dictionary = vehicle.apply_setup_snapshot(values)
		if not bool(committed.get("ok", false)):
			call_deferred("_open_setup_window")
			return
		# The four mounted wheel IDs are authoritative; this scalar is legacy.
		var primary_compound := str(vehicle.tire_inventory.mounted[0].compound_id)
		setup = {"compound_id": primary_compound, "values": garage_panel.draft_values}
	else:
		# close_garage(true) ya aplico reglajes fisicos e inventario (apply_pool_plan o service_tire_inventory);
		# aplicar solo las claves fisicas sin re-ejecutar service_tire_inventory() ni pisar montajes mixtos.
		if setup.has("values") and not (setup.values as Dictionary).is_empty():
			var physical_only := (setup.values as Dictionary).duplicate(true)
			for k in physical_only.keys():
				if str(k).begins_with("strategy."):
					physical_only.erase(k)
			if not physical_only.is_empty():
				var committed: Dictionary = vehicle.apply_setup_values(physical_only)
				if not bool(committed.get("ok", false)):
					call_deferred("_open_setup_window")
					return

	var cid := str(setup.get("compound_id", "gravel_normal"))
	if not practice_mode and event_manager != null:
		cid = str(setup.get("compound_id", event_manager.draft_compound_id))
		var result: Dictionary = event_manager.confirm_setup(
			cid,
			setup.get("values", {}),
			setup.get("wheel_compounds", {})
		)
		if not bool(result.get("ok", false)):
			push_warning("Reglaje: " + str(result.get("error", "")))
			call_deferred("_open_setup_window")
			return
		vehicle.apply_tire_inventory()
		_save_mounted_tire_condition()
		if event_manager.has_method("mark_stage_started"):
			event_manager.mark_stage_started(session_track_id)
		event_manager.save()
		start_clock_for_stage(event_manager.schedule_for(session_track_id))
		_setup_event_weather()
		_refresh_stage_weather()
	else:
		vehicle.apply_tire_inventory()
		event_clock.set_paused(false)

	awaiting_setup = false
	var _garage_music := get_node_or_null("/root/RallyMusic")
	if _garage_music != null and _garage_music.has_method("on_start_rally"):
		_garage_music.call("on_start_rally")
	input_controller.arm_start_handbrake()
	reset_start_sequence()
	apply_competition_controls()
	_update_panel_for_stage()
	var comp_summary := ""
	var label_overrides := get_session_compound_label_overrides()
	if vehicle.tire_inventory != null and vehicle.tire_inventory.mounted.size() >= 4:
		var cat := RallyTireCompound.load_catalog()
		var unique_cids: Array[String] = []
		var short_parts: Array[String] = []
		for t in vehicle.tire_inventory.mounted:
			var tcid := str((t as Dictionary).get("compound_id", cid))
			if not unique_cids.has(tcid):
				unique_cids.append(tcid)
			var s_lbl := RallyTireCompound.compound_label(tcid, true, label_overrides, cat)
			short_parts.append(s_lbl.to_upper())
		if unique_cids.size() == 1:
			var single_lbl := RallyTireCompound.compound_label(unique_cids[0], false, label_overrides, cat)
			comp_summary = "COMPUESTO " + single_lbl.to_upper()
		else:
			comp_summary = "MIXTO (" + "/".join(short_parts) + ")"
	else:
		var comp_id: String = event_manager.confirmed_compound_id if (not practice_mode and event_manager != null) else cid
		var comp_label := RallyTireCompound.compound_label(comp_id, false, label_overrides)
		comp_summary = "COMPUESTO " + comp_label.to_upper()
	if head_up_display != null:
		head_up_display.show_status(comp_summary + " — SALIDA HABILITADA", Color(0.34, 0.82, 0.45), 3.0)

func _save_mounted_tire_condition() -> void:
	if practice_mode or event_manager == null or vehicle == null:
		return
	vehicle.sync_tire_inventory()
	_sync_event_manager_axle_pressures()
	event_manager.vehicle_damage_state = vehicle.damage_snapshot()
	event_manager.tire_inventory_state = vehicle.tire_inventory.snapshot()
	event_manager.tire_inventory_state["brake_collision_loss"] = vehicle.simulation.brake_collision_loss.duplicate()
	event_manager.tire_inventory_state["alignment_collision_damage"] = vehicle.simulation.alignment_collision_damage.duplicate()
	event_manager.mounted_tire_condition.clear()
	for tire: Dictionary in vehicle.simulation.thermal_model.tire_states:
		event_manager.mounted_tire_condition.append({"wear_fraction": tire.get("wear_fraction", 0.0), "thermal_damage_fraction": tire.get("thermal_damage_fraction", 0.0)})

func mounted_wheel_compounds() -> Dictionary:
	var result := {}
	for i in vehicle.tire_inventory.mounted.size():
		result[["FL", "FR", "RL", "RR"][i]] = vehicle.tire_inventory.mounted[i].compound_id
	return result


func get_session_allowed_compound_ids() -> Array:
	if event_manager != null:
		if event_manager.has_method("get_allowed_compound_ids"):
			return event_manager.get_allowed_compound_ids()
		return (event_manager.event_doc.get("tire_rules", {}) as Dictionary).get("allowed_compound_ids", [])
	var rules := RallyTireCompound.event_rules_for_stage(session_track_id)
	return rules.get("allowed_compound_ids", [])


func get_session_compound_label_overrides() -> Dictionary:
	if event_manager != null:
		if event_manager.has_method("get_compound_label_overrides"):
			return event_manager.get_compound_label_overrides()
		var rules_em: Dictionary = event_manager.event_doc.get("tire_rules", {}) as Dictionary
		var ov_em: Variant = rules_em.get("compound_label_overrides", {})
		return (ov_em as Dictionary).duplicate(true) if ov_em is Dictionary else {}
	var rules := RallyTireCompound.event_rules_for_stage(session_track_id)
	var ov: Variant = rules.get("compound_label_overrides", {})
	return (ov as Dictionary).duplicate(true) if ov is Dictionary else {}


func may_service_tires() -> bool:
	if not session_ready or competition.complete or course.clock_started:
		return false
	if practice_mode or event_manager == null:
		return not course.running
	for window in event_manager.setup_windows():
		if str(window.get("before_stage_id", "")) == session_track_id:
			return true
	return false

func get_competition_panel_state() -> Dictionary:
	if event_manager == null or practice_mode or session_mode == "single_stage":
		var state: Dictionary = competition.readout()
		state["event_stage_id"] = session_track_id
		state["event_cursor"] = _get_stage_number(session_track_id) - 1
		state["event_total"] = 10
		state["session_mode"] = session_mode
		if session_mode == "single_stage":
			state["allow_next"] = false
			state["single_stage_mode"] = true
		return state
	var state: Dictionary = competition.readout(int(event_manager.service_penalties_ms.get(session_track_id, 0)))
	state["allow_workshop"] = can_open_between_stage_workshop()
	if session_track_id.begins_with("cdi_stage"):
		state["event_next_is_service"] = session_track_id in event_manager.event_doc.get("service", {}).get("after_stage_ids", [])
	state["event_stage_id"] = session_track_id
	state["event_name"] = _I18n.resolve_text(event_manager.event_doc.get("event_name", "@events.russia_rally"), _I18n.t("hud.russia_rally"))
	state["rejoin_penalty_s"] = int(int((event_manager.event_doc.get("retirement_policy", {}) as Dictionary).get("rejoin_penalty_ms", 300000)) / 1000)
	state["event_cursor"] = event_manager.cursor
	state["event_total"] = event_manager.stage_order.size()
	state["event_schedule"] = event_manager.schedule_for(session_track_id)
	state["event_player_retired"] = competition.player_retired
	state["event_is_last"] = event_manager.is_last_stage()
	state["event_status"] = event_manager.status
	state["session_mode"] = session_mode
	if event_manager.status == "finished":
		state["event_points"] = event_manager.points_ledger
		state["event_final_rows"] = event_manager.standings()
	return state


func _apply_cdi_differential_default() -> void:
	if not session_track_id.begins_with("cdi_"):
		return
	var catalog := MenuCatalogService.get_countries_stages()
	var car_key := selected_vehicle_key
	if car_key.is_empty() and event_manager != null:
		car_key = event_manager.selected_vehicle_key
	var registry: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/vehicles/registry.json"))
	if not registry is Dictionary:
		return
	var vehicles: Dictionary = registry.get("vehicles", {})
	var cdi_cars: Array = catalog.get("cdi_cars", [])
	if car_key.is_empty():
		for key: String in cdi_cars:
			if str(vehicles.get(key, {}).get("Id", "")) == vehicle.simulation.active_profile_id:
				car_key = key
				break
	if car_key not in cdi_cars:
		return
	var overrides: Dictionary = catalog.get("cdi_car_difficulty_overrides", {})
	var tier: String = overrides.get(car_key, {}).get("DifficultyTier", vehicles.get(car_key, {}).get("DifficultyTier", ""))
	if tier in ["easy", "medium"] and not overrides.get(car_key, {}).get("KeepProfileDifferential", false):
		vehicle.simulation.use_open_differential_default()


func _resolve_vehicle_display_name(vkey: String) -> String:
	if vkey.is_empty() or not FileAccess.file_exists("res://data/vehicles/registry.json"):
		return "Ford Escort RS2000"
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/vehicles/registry.json"))
	if parsed is Dictionary:
		var vehicles: Dictionary = (parsed as Dictionary).get("vehicles", {}) as Dictionary
		if vehicles.has(vkey):
			var disp := str((vehicles[vkey] as Dictionary).get("DisplayName", "")).strip_edges()
			if not disp.is_empty():
				return disp
	return "Ford Escort RS2000"


func may_refuel() -> bool:
	if not session_ready or course.clock_started or competition.complete:
		return false
	if practice_mode or event_manager == null:
		return not course.running
	return awaiting_setup and not event_manager.get_pending_window().is_empty()
