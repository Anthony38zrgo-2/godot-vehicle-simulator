class_name RallyVehicleAudio
extends Node3D


# Estructura tipada en memoria para evitar llamadas costosas a get_meta/set_meta en _physics_process
class SampleVoice:
	var phase_start_s := 0.0
	var pitch_per_rpm := 0.0
	var player: AudioStreamPlayer3D
	var reference_rpm: float
	var lower_rpm: float
	var upper_rpm: float
	var mode: String = "drive"
	var is_exhaust: bool
	var level_gain: float
	var base_gain: float
	var acceleration_gain: float
	var blend_weight: float = 0.0
	var layer_level: float = 0.0
	var bus_name: String = ""
	var rpm_zone: String = ""
	var load_state: String = ""
	var cycles_in_loop: int = 0
	var loop_length_samples: int = 0
	var duration_s: float = 0.0
	var sample_rate: int = 48000


# CMR4 native samples; RPM centres are local estimates (see bank manifest).
const ENGINE_SAMPLE_DEFINITIONS := [
	{"path": "res://sounds/banks/EscortRS1600/e_stat.wav", "reference": 1050.0, "lower": 0.0, "upper": 1800.0, "mode": "idle"},
	{"path": "res://sounds/banks/EscortRS1600/e_thr01.wav", "reference": 1800.0, "lower": 1050.0, "upper": 3000.0, "mode": "drive"},
	{"path": "res://sounds/banks/EscortRS1600/e_thr02.wav", "reference": 3000.0, "lower": 1800.0, "upper": 4200.0, "mode": "drive"},
	{"path": "res://sounds/banks/EscortRS1600/e_thr03.wav", "reference": 4200.0, "lower": 3000.0, "upper": 5500.0, "mode": "drive"},
	{"path": "res://sounds/banks/EscortRS1600/e_thr04.wav", "reference": 5500.0, "lower": 4200.0, "upper": 6800.0, "mode": "drive"},
	{"path": "res://sounds/banks/EscortRS1600/e_thr05.wav", "reference": 6800.0, "lower": 5500.0, "upper": 9500.0, "mode": "drive"},
]
const EXHAUST_SAMPLE_DEFINITIONS := [
	{"path": "res://sounds/banks/EscortRS1600/x_stat.wav", "reference": 1050.0, "lower": 0.0, "upper": 1800.0, "mode": "idle"},
	{"path": "res://sounds/banks/EscortRS1600/x_thr01.wav", "reference": 1800.0, "lower": 1050.0, "upper": 3000.0, "mode": "drive"},
	{"path": "res://sounds/banks/EscortRS1600/x_thr02.wav", "reference": 3000.0, "lower": 1800.0, "upper": 4200.0, "mode": "drive"},
	{"path": "res://sounds/banks/EscortRS1600/x_thr03.wav", "reference": 4200.0, "lower": 3000.0, "upper": 5500.0, "mode": "drive"},
	{"path": "res://sounds/banks/EscortRS1600/x_thr04.wav", "reference": 5500.0, "lower": 4200.0, "upper": 6800.0, "mode": "drive"},
	{"path": "res://sounds/banks/EscortRS1600/x_thr05.wav", "reference": 6800.0, "lower": 5500.0, "upper": 9500.0, "mode": "drive"},
]
const COAST_ENGINE_DEFINITIONS := [
	{"path": "res://sounds/banks/EscortRS1600/e_idle01.wav", "reference": 1800.0, "lower": 0.0, "upper": 3000.0, "mode": "coast"},
	{"path": "res://sounds/banks/EscortRS1600/e_idle02.wav", "reference": 3000.0, "lower": 1800.0, "upper": 4200.0, "mode": "coast"},
	{"path": "res://sounds/banks/EscortRS1600/e_idle03.wav", "reference": 4200.0, "lower": 3000.0, "upper": 5500.0, "mode": "coast"},
	{"path": "res://sounds/banks/EscortRS1600/e_idle04.wav", "reference": 5500.0, "lower": 4200.0, "upper": 6800.0, "mode": "coast"},
	{"path": "res://sounds/banks/EscortRS1600/e_idle05.wav", "reference": 6800.0, "lower": 5500.0, "upper": 9500.0, "mode": "coast"},
]
const COAST_EXHAUST_DEFINITIONS := [
	{"path": "res://sounds/banks/EscortRS1600/x_idle01.wav", "reference": 1800.0, "lower": 0.0, "upper": 3000.0, "mode": "coast"},
	{"path": "res://sounds/banks/EscortRS1600/x_idle02.wav", "reference": 3000.0, "lower": 1800.0, "upper": 4200.0, "mode": "coast"},
	{"path": "res://sounds/banks/EscortRS1600/x_idle03.wav", "reference": 4200.0, "lower": 3000.0, "upper": 5500.0, "mode": "coast"},
	{"path": "res://sounds/banks/EscortRS1600/x_idle04.wav", "reference": 5500.0, "lower": 4200.0, "upper": 6800.0, "mode": "coast"},
	{"path": "res://sounds/banks/EscortRS1600/x_idle05.wav", "reference": 6800.0, "lower": 5500.0, "upper": 9500.0, "mode": "coast"},
]

const NEUTRAL_SAMPLE_PATH := "res://sounds/banks/commons/neutral_first_gear_transition.wav"
const NEUTRAL_FADE_WIDTH := 0.15

const GEAR_WHINE_PATH := "res://sounds/banks/commons/whinelo.wav"
const GEAR_WHINE_HIGH_PATH := "res://sounds/banks/commons/whinehi.wav"
# CMR4 lift-off events; not claimed to be isolated combustion detonations.
const BACKFIRE_SAMPLE_PATHS := [
	"res://sounds/banks/commons/backfire_ext_1.wav",
	"res://sounds/banks/commons/backfire_ext_2.wav",
	"res://sounds/banks/commons/backfire_ext_3.wav",
	"res://sounds/banks/commons/backfire_ext_4.wav",
]
# Cabin/bonnet backfires reuse the exterior exhaust recordings on a dedicated
# bus; audio_mixer.json ("backfire_cabin") gives that bus its low-pass filter.
const BACKFIRE_CABIN_BUS := "backfire_cabin"
const BACKFIRE_CABIN_VOLUME_DB := -6.0
const BACKFIRE_BONNET_VOLUME_DB := -11.5 # -1.5 dB vs chase (-10.0 dB), matching bonnet exhaust trim.
# Probabilidad de pop al soltar, por marcha (CMR2: mas probable en cortas).
const BACKFIRE_GEAR_PROB := [0.5, 0.9, 0.65, 0.4, 0.2]
const BACKFIRE_VOLUME_DB := -10.0

const BACKFIRE_POSITION := Vector3(0.0, 0.20, 1.50)
const SHIFT_EVENT_POSITION := Vector3(0.0, 0.6, 0.4)
const UPSHIFT_RETRIGGER_SECONDS := 0.03
const DOWNSHIFT_RETRIGGER_SECONDS := 0.10
const BACKFIRE_RETRIGGER_SECONDS := 1.0
const LIMITER_SAMPLE_PATH := "res://sounds/banks/commons/limiter_cut_loop.wav"
const LIMITER_NATIVE_RPM := 18000.0
const LIMITER_GAIN := 0.0448917 # -14 dB relative to the original 0.225.
const MISSGEAR_SAMPLE_PATH := "res://sounds/banks/commons/missgear.wav"
const MISSGEAR_GAIN := 0.28
const SURFACE_GAIN := 1.0645150085 # 0.94875 * 10^(+1/20) (+1.0 dB)
const SURFACE_ROLL_GAIN_SCALE := 0.31622776601683794 # -10.0 dB
const TYRE_CONTACT_GAIN_SCALE := 0.31622776601683794 # -10.0 dB (-5.0 dB over previous -5.0 dB)
const WATERSPLASH_PATHS := [
	"res://sounds/banks/commons/watersplash_1.wav",
	"res://sounds/banks/commons/watersplash_2.wav",
]
const WATERSPLASH_MIN_DEPTH_MM := 8.0
const WATERSPLASH_MIN_SPEED_MS := 4.0
const WATERSPLASH_GAIN_SCALE := 0.5
const WATERSPLASH_COOLDOWN_SECONDS := 0.40
const RAIN_AMBIENCE_PATH := "res://sounds/banks/commons/rain_ambience_loop.wav"
const RAIN_AMBIENCE_GAIN_SCALE := 0.85
const RAIN_AMBIENCE_HPF_DRY_HZ := 320.0
const RAIN_AMBIENCE_HPF_HEAVY_HZ := 140.0
const SNOW_AMBIENCE_PATH := "res://sounds/banks/commons/snow_ambience_loop.wav"
const SNOW_AMBIENCE_GAIN_SCALE := 0.72
const SNOW_AMBIENCE_HPF_LIGHT_HZ := 280.0
const SNOW_AMBIENCE_HPF_HEAVY_HZ := 140.0
const SCRAPE_GAIN_SCALE := 0.31622776601683794 # -10.0 dB
const ENGINE_GAIN_BOOST := 0.95 # 3.0041637771599605 * 0.31622776601683794 (-10 dB)
const ENGINE_LAYER_TRIM := 1.41253754 # +3 dB for engine and exhaust loops.
const WHINE_MIX_GAIN := 0.05525919 # 0.62 reduced by 21 dB.
const CHASE_ENGINE_BOOST := 4.46683592 # +13 dB for engine loops (calibrated on chase baseline).
# Balance por camara: Chase (0) es la referencia; Capo (1) aplica un matiz de morro
# (+1.0 dB motor, -1.5 dB escape, +0.5 dB whine) manteniendo sonoridad global equilibrada.
const CHASE_LEVEL_RATIO := 0.89125094 # -1 dB relative to cockpit.
const BONNET_ENGINE_RATIO := 1.04712855 # +0.4 dB nominal -> ~+1.0 dB measured in bonnet (accounts for near-field downmix).
const BONNET_EXHAUST_RATIO := 0.84139514 # -1.5 dB vs chase.
const BONNET_WHINE_RATIO := 1.05925373 # +0.5 dB vs chase.
const BONNET_SURFACE_GAIN := 1.0 # 0.0 dB nominal -> ~-0.5 dB measured in bonnet.
const BONNET_WHEEL_CONTACT_GAIN := 1.05925373 # +0.5 dB vs chase after 3D proximity compensation.
const BONNET_WHEEL_DAMAGE_GAIN := 1.0 # 0.0 dB vs chase after 3D proximity compensation.
const VIEW_ENGINE_GAIN := [
	0.6 * CHASE_LEVEL_RATIO * CHASE_ENGINE_BOOST,
	0.6 * CHASE_LEVEL_RATIO * CHASE_ENGINE_BOOST * BONNET_ENGINE_RATIO,
	0.6,
	0.6 * CHASE_LEVEL_RATIO * CHASE_ENGINE_BOOST,
]
const VIEW_EXHAUST_GAIN := [
	0.8 * CHASE_LEVEL_RATIO,
	0.8 * CHASE_LEVEL_RATIO * BONNET_EXHAUST_RATIO,
	0.8,
	0.8 * CHASE_LEVEL_RATIO,
]
const VIEW_WHINE_GAIN := [
	0.6 * CHASE_LEVEL_RATIO,
	0.6 * CHASE_LEVEL_RATIO * BONNET_WHINE_RATIO,
	0.6,
	0.6 * CHASE_LEVEL_RATIO,
]

const IMPACT_SMALL_PATHS := [
	"res://sounds/banks/commons/impact_small_1.wav",
	"res://sounds/banks/commons/impact_small_2.wav",
	"res://sounds/banks/commons/impact_small_3.wav",
]
const IMPACT_MEDIUM_PATHS := [
	"res://sounds/banks/commons/impact_medium_1.wav",
	"res://sounds/banks/commons/impact_medium_2.wav",
]
const IMPACT_LARGE_PATHS := ["res://sounds/banks/commons/impact_large.wav"]
const IMPACT_SMALL_KPH := 40.0
const IMPACT_LARGE_KPH := 70.0
const IMPACT_MIN_KPH := 5.0
const IMPACT_POSITION_CLAMP := Vector3(1.2, 1.2, 2.4)
# Tomas de tierra CMR2 (land1-3): voz dedicada por velocidad vertical de
# caida, con prioridad sobre el impacto generico (comparten cooldown).
const IMPACT_LAND_PATHS := [
	"res://sounds/banks/commons/impact_land_1.wav",
	"res://sounds/banks/commons/impact_land_2.wav",
	"res://sounds/banks/commons/impact_land_3.wav",
]
const LAND_VOLUME_DB := [-16.0, -13.0, -10.0] # +8.0 dB over previous [-24.0, -21.0, -18.0]
const LAND_MIN_MS := 2.5
const LAND_MID_MS := 4.0
const LAND_HIGH_MS := 7.0
const LAND_POSITION := Vector3(0.0, -0.2, 0.0)
const SURFACE_BANK := "res://sounds/banks/surfaces/"
const WHEEL_DAMAGE_SAMPLES: Array[String] = ["flat_tyre_mono", "bad_brakes"]
const WHEEL_DAMAGE_GAIN_BUDGET := 0.46
const SurfaceMixer = preload("res://scripts/audio/surface_mix.gd")
const PhaseLockedEngineBank = preload("res://scripts/audio/phase_locked_engine_bank.gd")
const SweepGranularEngineBank = preload("res://scripts/audio/sweep_granular_engine_bank.gd")
const EngineLowMidSynth = preload("res://scripts/audio/engine_lowmid_synth.gd")

const ENGINE_VOLUME_BASE := 0.269
const ENGINE_VOLUME_ACCELERATION := 0.112
const EXHAUST_VOLUME_BASE := 0.70
const EXHAUST_VOLUME_ACCELERATION := 0.30
# Desplazamiento del banco de samples bajo carga (cambia el timbre hacia samples más altos sin falsear el pitch)
const LOAD_TIMBRE_RPM_OFFSET := 380.0

@export var vehicle_path: NodePath
@export_file("*.json") var engine_bank_manifest_path: String = ""
@export var lowmid_synth_enabled: bool = false
@export var use_emitter_position_override := false
@export var engine_position_override := Vector3.ZERO
@export var exhaust_position_override := Vector3.ZERO
@export var impact_cooldown_seconds: float = 0.25

var engine_definitions: Array = ENGINE_SAMPLE_DEFINITIONS
var exhaust_definitions: Array = EXHAUST_SAMPLE_DEFINITIONS
var coast_engine_definitions: Array = COAST_ENGINE_DEFINITIONS
var coast_exhaust_definitions: Array = COAST_EXHAUST_DEFINITIONS
var whine_paths: Array = [GEAR_WHINE_PATH, GEAR_WHINE_HIGH_PATH]
var backfire_paths: Array = BACKFIRE_SAMPLE_PATHS
var engine_position := Vector3(0.0, 0.55, -0.8)
var exhaust_position := BACKFIRE_POSITION

var vehicle: RallyEscortVehicle
var engine_voices: Array[SampleVoice] = []
var exhaust_voices: Array[SampleVoice] = []
var tyre_contact_players: Array[AudioStreamPlayer3D] = []
var tyre_contact_filters: Array[AudioEffectLowPassFilter] = []
var tyre_previous_velocity: Array[float] = []
var tyre_contact_cooldowns: Array[float] = []
var last_audio_generation := -1
var watersplash_streams: Array[AudioStream] = []
var watersplash_players: Array[AudioStreamPlayer3D] = []
var watersplash_filter: AudioEffectLowPassFilter = null
var watersplash_was_in_puddle: Array[bool] = []
var watersplash_cooldowns: Array[float] = []
var neutral_player: AudioStreamPlayer3D
var clunk_scale: float = 1.0
var packet_rpm_idle: float = 1050.0
var surface_map: Dictionary = {}
var sand_impact_player: AudioStreamPlayer3D
var sand_impact_streams: Array[AudioStreamWAV] = []
var sand_last_variant := -1
var rain_impact_player: AudioStreamPlayer3D
var rain_impact_players: Array[AudioStreamPlayer3D] = []
var rain_impact_streams: Array[AudioStreamWAV] = []
var rain_last_variant := -1
var rain_burst_remaining := 0
var rain_impact_cooldown := 0.0
var _cached_rain_precip := 0.0
var _cached_snow_precip := 0.0
var rain_ambience_player: AudioStreamPlayer3D
var rain_ambience_hpf: AudioEffectHighPassFilter = null
var rain_ambience_intensity := 0.0
var snow_ambience_player: AudioStreamPlayer3D
var snow_ambience_hpf: AudioEffectHighPassFilter = null
var snow_ambience_intensity := 0.0
var sand_impact_cooldown := 0.0
var impact_small_players: Array[AudioStreamPlayer3D] = []
var impact_medium_players: Array[AudioStreamPlayer3D] = []
var impact_large_players: Array[AudioStreamPlayer3D] = []
var land_players: Array[AudioStreamPlayer3D] = []
var smoothed_revolutions: float = 1800.0
var phase_timings: Dictionary = {}
var current_slip_ratio: float = 0.0
var impact_cooldown: float = 0.0

var upshift_players: Array[AudioStreamPlayer3D] = []
var downshift_players: Array[AudioStreamPlayer3D] = []
var onboard_upshift_players: Array[AudioStreamPlayer3D] = []
var onboard_downshift_players: Array[AudioStreamPlayer3D] = []
var extra_upshift_players: Array[AudioStreamPlayer3D] = []
var extra_downshift_players: Array[AudioStreamPlayer3D] = []
var backfire_players: Array[AudioStreamPlayer3D] = []
var backfire_cabin_players: Array[AudioStreamPlayer3D] = []
var upshift_cooldown: float = 0.0
var downshift_cooldown: float = 0.0
var backfire_event_cooldown: float = 0.0
var upshift_rr_index: int = 0
var downshift_rr_index: int = 0
var backfire_rng_state: int = 1

var policy := VehicleAudioMixPolicy.new()
var routing := VehicleSoundRouting.new()
const CONTINUOUS_AUDIO_PERIOD := 1.0 / 60.0
var _continuous_audio_phase := 0.0
var _continuous_audio_elapsed := 0.0

var acoustic: Dictionary = { }
var accepted_sequence: int = -1
var accepted_generation: int = -1
var wheel_damage_players: Array[Array] = []
var surface_players: Dictionary = { }
var scrape_player: AudioStreamPlayer3D
var limiter_player: AudioStreamPlayer3D
var missgear_player: AudioStreamPlayer3D
var missgear_hold_s: float = 0.0
var whine_players: Array[AudioStreamPlayer3D] = []
var whine_level_gains: Array[float] = []
var coast_engine_voices: Array[SampleVoice] = []
var coast_exhaust_voices: Array[SampleVoice] = []
var impact_index: int = 0
var exhaust_crackle_s: float = 0.0
var sample_levels: Dictionary = { }
var camera_rig: Node = null
var cockpit_audio_blend := 0.0
var cockpit_filter_buses: Dictionary = {}
var cockpit_surface_reverbs: Dictionary = {}
var view_engine_gain := 1.0
var view_whine_gain := 1.0
var view_exhaust_gain := 1.0
var phase_bank: PhaseLockedEngineBank = null
var sweep_bank: SweepGranularEngineBank = null
var lowmid_synth: EngineLowMidSynth = null


func _ready() -> void:
	vehicle = get_node_or_null(vehicle_path) as RallyEscortVehicle
	if vehicle == null:
		push_error("Rally audio cannot resolve its vehicle: " + str(vehicle_path))
		set_physics_process(false)
		return
	var parsed_bank: Dictionary = {}
	if not engine_bank_manifest_path.is_empty():
		var bank_file := FileAccess.open(engine_bank_manifest_path, FileAccess.READ)
		var bank: Variant = JSON.parse_string(bank_file.get_as_text()) if bank_file != null else null
		if not bank is Dictionary:
			push_error("Invalid vehicle audio bank: " + engine_bank_manifest_path)
			set_physics_process(false)
			return
		parsed_bank = bank
		engine_definitions = bank.get("engine", [])
		exhaust_definitions = bank.get("exhaust", [])
		coast_engine_definitions = bank.get("coast_engine", [])
		coast_exhaust_definitions = bank.get("coast_exhaust", [])
		whine_paths = bank.get("whine", [])
		backfire_paths = bank.get("backfire", BACKFIRE_SAMPLE_PATHS)
		if backfire_paths.is_empty():
			backfire_paths = BACKFIRE_SAMPLE_PATHS
		# "backfire_interior" is intentionally ignored: the interior/bonnet backfire
		# reuses the exhaust recordings through the LP-filtered cabin bus.
		var ep: Array = bank.get("engine_position", [0.0, 0.55, -0.8])
		var xp: Array = bank.get("exhaust_position", [0.0, 0.20, 1.50])
		engine_position = Vector3(float(ep[0]), float(ep[1]), float(ep[2]))
		exhaust_position = Vector3(float(xp[0]), float(xp[1]), float(xp[2]))
		if use_emitter_position_override:
			engine_position = engine_position_override
			exhaust_position = exhaust_position_override
		routing.configure_bank(engine_bank_manifest_path, "Rally:" + str(bank.get("vehicle_id", bank.get("profile_id", "custom"))) + ":")
	var level_file := FileAccess.open("res://data/rally/audio_sample_levels.json", FileAccess.READ)
	if level_file != null:
		var parsed: Variant = JSON.parse_string(level_file.get_as_text())
		if parsed is Dictionary:
			sample_levels = parsed.get("samples", { })

	if not parsed_bank.is_empty() and SweepGranularEngineBank.is_sweep_bank(parsed_bank):
		sweep_bank = SweepGranularEngineBank.new()
		sweep_bank.configure(
			parsed_bank,
			engine_bank_manifest_path,
			self,
			routing,
			engine_position,
			exhaust_position,
		)
	elif not parsed_bank.is_empty() and PhaseLockedEngineBank.is_schema3_bank(parsed_bank):
		phase_bank = PhaseLockedEngineBank.new()
		phase_bank.configure(
			parsed_bank,
			engine_bank_manifest_path,
			self,
			SampleVoice,
			routing,
			engine_position,
			exhaust_position,
			engine_voices,
			exhaust_voices,
		)
	else:
		var timing_file := FileAccess.open("res://data/rally/engine_phase.json", FileAccess.READ)
		if timing_file != null:
			phase_timings = JSON.parse_string(timing_file.get_as_text())
		build_sample_layer(
			engine_definitions,
			engine_voices,
			engine_position,
			4.5,
			400.0,
			ENGINE_VOLUME_BASE,
			ENGINE_VOLUME_ACCELERATION,
			false,
		)
		build_sample_layer(
			exhaust_definitions,
			exhaust_voices,
			exhaust_position,
			6.0,
			1030.0,
			EXHAUST_VOLUME_BASE,
			EXHAUST_VOLUME_ACCELERATION,
			true,
		)
	_configure_lowmid_synth(parsed_bank)
	build_tyre_contact_players()
	build_watersplash_players()
	build_rain_ambience_player()
	build_snow_ambience_player()
	build_wheel_damage_players()
	build_neutral_player()
	build_surface_players()
	build_impact_players()
	build_auxiliary_audio()
	if phase_bank == null and sweep_bank == null:
		play_layer(engine_voices)
		play_layer(exhaust_voices)


func build_sample_layer(
	definitions: Array,
	voices: Array[SampleVoice],
	local_position: Vector3,
	unit_size: float,
	maximum_distance: float,
	base_gain: float,
	acceleration_gain: float,
	is_exhaust: bool,
) -> void:
	for definition in definitions:
		var path_str := str(definition["path"])
		var timing: Dictionary = phase_timings.get(path_str, {})
		var stream: AudioStream = null
		if not timing.is_empty():
			var loop := routing.loop_for(path_str.get_file().get_basename()).duplicate()
			# The PCM loader truncates seconds to frames before applying its wrap fade.
			var fade := int(512.0 * timing.rate / 44100.0)
			loop["start_s"] = (timing.begin - fade + 0.5) / timing.rate
			loop["end_s"] = (timing.begin + timing.frames + 0.5) / timing.rate
			var pcm := SeamlessVehicleLoop.load_pcm(path_str, true, {}, loop)
			if pcm != null and pcm.mix_rate == timing.rate and pcm.loop_begin == timing.begin and pcm.loop_end - pcm.loop_begin == timing.frames:
				stream = pcm
		if stream == null:
			timing = {}
			stream = load_looping_stream(path_str)
		if stream == null:
			continue
		var player := AudioStreamPlayer3D.new()
		player.stream = stream
		player.position = local_position
		routing.route(player, path_str.get_file().get_basename(), not is_exhaust, "exhaust" if is_exhaust else "engine")
		player.volume_db = -80.0
		player.unit_size = unit_size
		player.max_distance = maximum_distance
		player.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		player.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
		add_child(player)

		var voice := SampleVoice.new()
		if not timing.is_empty():
			voice.phase_start_s = (timing.begin + timing.offset + 0.5) / timing.rate
			voice.pitch_per_rpm = timing.order * timing.frames / (60.0 * timing.cycles * timing.rate)
		voice.player = player
		voice.mode = str(definition.get("mode", "drive"))
		voice.reference_rpm = float(definition["reference"])
		voice.lower_rpm = float(definition["lower"])
		voice.upper_rpm = float(definition["upper"])
		voice.is_exhaust = is_exhaust
		voice.level_gain = float(definition.get("gain", sample_levels.get(path_str.get_file(), { }).get("gain", 1.0)))
		voice.base_gain = base_gain
		voice.acceleration_gain = acceleration_gain
		voices.append(voice)


func load_looping_stream(path: String) -> AudioStream:
	var seamless := SeamlessVehicleLoop.load_pcm(path, true, {}, routing.loop_for(path.get_file().get_basename()))
	if seamless != null:
		return seamless
	if not ResourceLoader.exists(path):
		return null
	push_warning("Unsupported PCM loop format: " + path)
	return load(path)


# Contacto neutral/primera como one-shot (no loop): suena una sola vez por
# cada cambio confirmado, con presencia constante a cualquier RPM.
func build_neutral_player() -> void:
	var stream := load_event_stream(NEUTRAL_SAMPLE_PATH, NEUTRAL_SAMPLE_PATH.get_file().get_basename())
	if stream == null:
		return
	neutral_player = AudioStreamPlayer3D.new()
	neutral_player.stream = stream
	neutral_player.position = SHIFT_EVENT_POSITION
	routing.route(neutral_player, NEUTRAL_SAMPLE_PATH.get_file().get_basename(), false, "transmission")
	neutral_player.volume_db = -11.0
	neutral_player.unit_size = 12.0
	neutral_player.max_distance = 80.0
	neutral_player.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
	add_child(neutral_player)


func shift_random_pitch(ascending: bool) -> float:
	var semitones := randf_range(0.0, 2.0) * (1.0 if ascending else -1.0)
	return pow(2.0, semitones / 12.0)


func play_neutral_event(ascending: bool) -> void:
	if neutral_player == null:
		return
	var bus_index := AudioServer.get_bus_index(neutral_player.bus)
	var bus_db := AudioServer.get_bus_volume_db(bus_index) if bus_index >= 0 else 0.0
	neutral_player.volume_db = 2.0 - bus_db if is_onboard_camera() else -11.0 + linear_to_db(0.75 * 0.85 * 2.0)
	neutral_player.pitch_scale = shift_random_pitch(ascending)
	neutral_player.play()


func update_neutral_audio() -> void:
	var idle := maxf(float(packet_rpm_idle), 1.0)
	var rpm := float(acoustic.get("rpm", idle))
	clunk_scale = smoothstep(idle, idle * (1.0 + NEUTRAL_FADE_WIDTH), rpm)


func build_surface_players() -> void:
	_build_sand_and_rain_impact_players()
	var manifest: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(SURFACE_BANK + "manifest.json"))
	surface_map = manifest["runtime_map"]
	var bridge: Dictionary = manifest["wood_bridge"]
	var skid_variant := randi_range(0, bridge["exterior"]["skid"].size() - 1)
	surface_map["wood_bridge"] = {
		"roll": bridge["exterior"]["roll"],
		"skid": bridge["exterior"]["skid"][skid_variant],
		"roll_interior": bridge["interior"]["roll"],
		"skid_interior": bridge["interior"]["skid"][skid_variant],
	}
	for surface in surface_map:
		for role in surface_map[surface]:
			var path: String = SURFACE_BANK + str(surface_map[surface][role])
			# The preparation tool already baked the loop seam. Do not crossfade twice.
			var stream := SeamlessVehicleLoop.load_pcm(path, false)
			if stream == null:
				push_error("Missing surface sample: " + path)
				continue
			stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
			stream.loop_begin = 0
			stream.loop_end = stream.data.size() / 2
			var player := AudioStreamPlayer3D.new()
			player.stream = stream
			player.position = Vector3(0.0, 0.1, 0.0)
			player.unit_size = 10.0
			player.max_distance = 90.0
			player.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
			routing.route(player, "surface_" + str(surface) + "_" + str(role), false, "rolling" if str(role).begins_with("roll") else "tyres")
			player.volume_linear = 0.0
			add_child(player)
			player.play()
			surface_players[str(surface) + ":" + str(role)] = player


func build_impact_players() -> void:
	build_impact_tier(impact_small_players, IMPACT_SMALL_PATHS, -4.0, 12.0, 120.0)
	build_impact_tier(impact_medium_players, IMPACT_MEDIUM_PATHS, -1.0, 16.0, 160.0)
	build_impact_tier(impact_large_players, IMPACT_LARGE_PATHS, 2.0, 24.0, 240.0)
	for i in IMPACT_LAND_PATHS.size():
		var stream := load_event_stream(IMPACT_LAND_PATHS[i], IMPACT_LAND_PATHS[i].get_file().get_basename())
		if stream == null:
			continue
		var land_player := AudioStreamPlayer3D.new()
		land_player.stream = stream
		land_player.position = LAND_POSITION
		routing.route(land_player, IMPACT_LAND_PATHS[i].get_file().get_basename(), false, "impacts")
		land_player.volume_db = (LAND_VOLUME_DB[i] if i < LAND_VOLUME_DB.size() else -11.0) + linear_to_db(0.75 * 0.75)
		land_player.set_meta("base_volume_db", land_player.volume_db)
		land_player.unit_size = 10.0
		land_player.max_distance = 160.0
		land_player.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		land_player.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
		add_child(land_player)
		land_players.append(land_player)


func build_impact_tier(
	players: Array[AudioStreamPlayer3D],
	paths: Array,
	volume_db: float,
	unit_size: float,
	maximum_distance: float,
) -> void:
	for path in paths:
		if not ResourceLoader.exists(path):
			push_warning("Missing commons impact sample: " + str(path))
			continue
		var player := AudioStreamPlayer3D.new()
		player.stream = load_event_stream(path, path.get_file().get_basename())
		if player.stream == null:
			continue
		routing.route(player, path.get_file().get_basename(), false, "impacts")
		player.volume_db = volume_db
		player.set_meta("base_volume_db", volume_db)
		player.unit_size = unit_size
		player.max_distance = maximum_distance
		player.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		player.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
		add_child(player)
		players.append(player)


func play_layer(voices: Array[SampleVoice]) -> void:
	for voice in voices:
		if voice.pitch_per_rpm > 0.0:
			voice.player.pitch_scale = smoothed_revolutions * voice.pitch_per_rpm
		voice.player.play(voice.phase_start_s)


func _configure_lowmid_synth(parsed_bank: Dictionary) -> void:
	if not lowmid_synth_enabled:
		return
	var candidates: Array[String] = []
	if vehicle != null:
		var profile_path := str(vehicle.get("rally_profile_path"))
		if not profile_path.is_empty():
			var profile_dir := profile_path.get_base_dir().get_file()
			if not profile_dir.is_empty():
				candidates.append(profile_dir)
		var rp = vehicle.get("rally_profile")
		if rp is Dictionary:
			var pid := str(rp.get("profile_id", ""))
			if not pid.is_empty():
				candidates.append(pid)
	if not parsed_bank.is_empty():
		var b_vid := str(parsed_bank.get("vehicle_id", ""))
		if not b_vid.is_empty():
			candidates.append(b_vid)
		var b_pid := str(parsed_bank.get("profile_id", ""))
		if not b_pid.is_empty():
			candidates.append(b_pid)
	var synth := EngineLowMidSynth.new()
	if synth.configure(candidates, self, engine_position, exhaust_position):
		lowmid_synth = synth


func _process(_delta: float) -> void:
	if sweep_bank != null:
		sweep_bank.pump_frame(smoothed_revolutions)
	if lowmid_synth != null:
		lowmid_synth.pump_frame()


func _physics_process(delta: float) -> void:
	if vehicle == null:
		return
	impact_cooldown = maxf(0.0, impact_cooldown - delta)
	upshift_cooldown = maxf(0.0, upshift_cooldown - delta)
	downshift_cooldown = maxf(0.0, downshift_cooldown - delta)
	backfire_event_cooldown = maxf(0.0, backfire_event_cooldown - delta)
	exhaust_crackle_s = maxf(0.0, exhaust_crackle_s - delta)
	missgear_hold_s = maxf(0.0, missgear_hold_s - delta)

	var packet := vehicle.simulation.get_audio_tick_state()
	if packet.is_empty():
		_continuous_audio_phase = 0.0
		_continuous_audio_elapsed = 0.0
		return
	acoustic = policy.accept(packet)
	packet_rpm_idle = float(packet.get("rpm_idle", 1050.0))

	update_neutral_audio()

	if accepted_generation != int(packet.generation) or accepted_sequence != int(packet.sequence):
		var target_gear := int(packet.get("gear", 1))
		for event in acoustic.get("events", []):
			if event == "upshift":
				play_neutral_event(true)
				play_upshift_event(target_gear)
			elif event == "downshift":
				play_neutral_event(false)
				play_downshift_event(target_gear)
			elif event == "backfire":
				play_backfire_event(target_gear)
			elif event == "missgear":
				missgear_hold_s = maxf(missgear_hold_s, 0.55)
		if bool(acoustic.get("missgear", false)):
			missgear_hold_s = maxf(missgear_hold_s, 0.18)
		accepted_generation = int(packet.generation)
		accepted_sequence = int(packet.sequence)

	var has_belly_hit := float(vehicle.body_contact_audio.get("belly_impulse_ns", 0.0)) > vehicle.mass * 0.45 and float(vehicle.body_contact_audio.get("belly_speed_ms", 0.0)) >= 1.2
	if float(vehicle.body_contact_audio.get("landing_speed_ms", 0.0)) >= LAND_MIN_MS or has_belly_hit:
		play_landing(vehicle)
	elif float(vehicle.body_contact_audio.get("lateral_impulse_ns", 0.0)) > vehicle.mass * 0.8:
		play_impact(vehicle)

	var wheel_samples: Array[Dictionary] = []
	var rig := vehicle.simulation.unsprung_rig
	var pose: Transform3D = vehicle.global_transform
	var velocity: Vector3 = vehicle.linear_velocity
	var angular_velocity: Vector3 = vehicle.angular_velocity
	for i in 4:
		wheel_samples.append(rig.muestra_de_rueda(i, pose, velocity, angular_velocity))
	if last_audio_generation != vehicle.simulation.session_generation:
		last_audio_generation = vehicle.simulation.session_generation
		for i in tyre_previous_velocity.size():
			var hub_velocity: Vector3 = wheel_samples[i]["vH"]
			tyre_previous_velocity[i] = hub_velocity.y
		tyre_contact_cooldowns.fill(0.0)
		watersplash_was_in_puddle.fill(false)
		watersplash_cooldowns.fill(0.0)
	update_tyre_contacts(delta, wheel_samples)
	update_watersplash(delta, wheel_samples)
	# Process one-shots above on every physics tick. Apply continuous controls
	# at 60 Hz with the elapsed time since the previous mix update.
	_continuous_audio_elapsed += delta
	_continuous_audio_phase += delta
	if _continuous_audio_phase + 1.0e-6 < CONTINUOUS_AUDIO_PERIOD:
		return
	_continuous_audio_phase = fmod(_continuous_audio_phase + 1.0e-6, CONTINUOUS_AUDIO_PERIOD) - 1.0e-6
	var mix_delta := _continuous_audio_elapsed
	_continuous_audio_elapsed = 0.0
	_update_continuous_audio(vehicle.get_presentation_snapshot(), mix_delta, wheel_samples)


func _update_continuous_audio(packet: Dictionary, delta: float, wheel_samples: Array[Dictionary]) -> void:
	# El pitch sigue las RPM mecánicas reales sin sumar offsets artificiales por pedal
	var real_rpm := float(acoustic.get("rpm", 900.0))
	smoothed_revolutions = lerpf(smoothed_revolutions, real_rpm, 1.0 - exp(-18.0 * delta))
	var smoothing := 1.0 - exp(-24.0 * delta)

	update_view_balance()
	update_cockpit_audio(delta)
	if sweep_bank != null:
		sweep_bank.update(
			acoustic,
			smoothed_revolutions,
			delta,
			view_engine_gain,
			view_exhaust_gain,
			exhaust_crackle_s,
			routing.config.get("exhaust", {}),
			self,
		)
	elif phase_bank != null:
		phase_bank.update(
			acoustic,
			smoothed_revolutions,
			delta,
			view_engine_gain,
			view_exhaust_gain,
			exhaust_crackle_s,
			routing.config.get("exhaust", {}),
			self,
		)
	else:
		update_layer(engine_voices, smoothed_revolutions, smoothing)
		update_layer(exhaust_voices, smoothed_revolutions, smoothing)
	if lowmid_synth != null:
		lowmid_synth.update(
			acoustic,
			smoothed_revolutions,
			delta,
			view_engine_gain,
			view_exhaust_gain,
			cockpit_audio_blend,
			exhaust_crackle_s,
			self,
		)
	update_limiter_audio(smoothing)
	update_missgear_audio(smoothing)

	update_surface_audio(packet, delta)
	update_wheel_damage_audio(packet.get("wheels", []), delta, wheel_samples)

	if scrape_player != null:
		var gain := 0.62 * SCRAPE_GAIN_SCALE * clampf(
			float(vehicle.body_contact_audio.get("scrape_power_w", 0.0)) / 15000.0,
			0.0,
			1.0,
		) * bonnet_proximity_compensation(scrape_player)
		scrape_player.volume_linear = lerpf(scrape_player.volume_linear, gain, smoothing)
		scrape_player.stream_paused = scrape_player.volume_linear < 0.00001

	update_whine_audio(smoothing)
	if phase_bank == null and sweep_bank == null:
		update_retention_audio(smoothing)


#352 vista (chase 0 / capo 1) conmuta el peso motor/escape como en CMR2.
func update_cockpit_audio(delta: float) -> void:
	var is_cockpit := is_onboard_camera()
	if not is_cockpit:
		for player in onboard_upshift_players + onboard_downshift_players:
			player.stop()
	cockpit_audio_blend = lerpf(cockpit_audio_blend, 1.0 if is_cockpit else 0.0, 1.0 - exp(-delta / 0.15))
	var players: Array = surface_players.values() + upshift_players + downshift_players + extra_upshift_players + extra_downshift_players + onboard_upshift_players + onboard_downshift_players
	for voice in engine_voices:
		if voice.mode == "idle":
			players.append(voice.player)
	if sand_impact_player != null:
		players.append(sand_impact_player)
	for rp in rain_impact_players:
		if rp != null:
			players.append(rp)
	if rain_ambience_player != null:
		players.append(rain_ambience_player)
	if snow_ambience_player != null:
		players.append(snow_ambience_player)
	if neutral_player != null:
		players.append(neutral_player)
	if missgear_player != null:
		players.append(missgear_player)
	for player: AudioStreamPlayer3D in players:
		var bus := AudioServer.get_bus_index(player.bus)
		if bus < 0:
			continue
		if not cockpit_filter_buses.has(player.bus):
			var filter := AudioEffectLowPassFilter.new()
			filter.cutoff_hz = 20500.0
			AudioServer.add_bus_effect(bus, filter)
			cockpit_filter_buses[player.bus] = filter
		var cutoff := 20500.0 if player == neutral_player else (2500.0 if player.bus == "Rally:e_stat" else (4800.0 if str(player.bus).begins_with("Rally:surface_") else 3500.0))
		var effect: AudioEffectLowPassFilter = cockpit_filter_buses[player.bus]
		effect.cutoff_hz = lerpf(20500.0, cutoff, cockpit_audio_blend)


func _camera_mode() -> int:
	if camera_rig == null and vehicle != null and vehicle.get_parent() != null:
		camera_rig = vehicle.get_parent().get_node_or_null("RallyCameraRig")
	return clampi(int(camera_rig.get("camera_mode")), 0, VIEW_ENGINE_GAIN.size() - 1) if camera_rig != null else 0


func update_view_balance() -> void:
	var mode := _camera_mode()
	view_whine_gain = VIEW_WHINE_GAIN[mode]
	view_engine_gain = VIEW_ENGINE_GAIN[mode]
	view_exhaust_gain = VIEW_EXHAUST_GAIN[mode]


func _chase_reference_position() -> Vector3:
	var dist := 6.2
	var height := 2.45
	if camera_rig != null:
		var chase_cfg: Variant = camera_rig.get("_chase")
		if chase_cfg is Dictionary and chase_cfg.has("framing"):
			dist = float(chase_cfg["framing"].get("distance_m", dist))
			height = float(chase_cfg["framing"].get("height_m", height))
		else:
			dist = float(camera_rig.get("chase_distance_metres"))
			height = float(camera_rig.get("chase_height_metres"))
	return vehicle.global_transform * Vector3(0.0, height, dist)


func camera_distance_compensation(player: AudioStreamPlayer3D) -> float:
	var listener := get_viewport().get_camera_3d()
	if listener == null or camera_rig == null:
		return 1.0
	var distance_ratio := listener.global_position.distance_to(player.global_position) / player.unit_size
	var mode := _camera_mode()
	if mode == 1 or mode == 3:
		return maxf(distance_ratio, 0.01)
	return maxf(db_to_linear(-player.max_db), distance_ratio)


func bonnet_proximity_compensation(player: AudioStreamPlayer3D) -> float:
	var mode := _camera_mode()
	if (mode != 1 and mode != 3) or vehicle == null or camera_rig == null:
		return 1.0
	var listener := get_viewport().get_camera_3d()
	if listener == null:
		return 1.0
	var d_now := listener.global_position.distance_to(player.global_position)
	var d_chase := _chase_reference_position().distance_to(player.global_position)
	return clampf(d_now / maxf(d_chase, 0.1), 0.05, 1.0)


func update_layer(voices: Array[SampleVoice], revolutions: float, volume_smoothing: float) -> void:
	if voices.is_empty() or sweep_bank != null or phase_bank != null:
		return
	var throttle := clampf(float(acoustic.get("throttle", 0.0)), 0.0, 1.0)
	var load_val := clampf(float(acoustic.get("load", 0.0)), -1.0, 1.0)
	var positive_load := maxf(load_val, 0.0)
	var signed_torque := clampf(float(acoustic.get("normalized_torque", load_val)), -1.0, 1.0)
	# Solo desplazamos el timbre hacia arriba bajo par positivo de aceleración; en ralentí o retención no expulsamos la capa idle.
	var timbre_load := maxf(signed_torque, 0.0) if throttle > 0.01 else 0.0
	var rpm_norm := clampf(revolutions / 7500.0, 0.0, 1.0)

	# Desplazamos la lectura de pesos bajo carga para abrir el timbre sin alterar el pitch_scale
	var lookup_rpm := revolutions + LOAD_TIMBRE_RPM_OFFSET * timbre_load
	var weights := layer_weights(voices, lookup_rpm)

	var energy := 0.0
	for index in voices.size():
		var voice := voices[index]
		voice.blend_weight = lerpf(voice.blend_weight, sqrt(weights[index]), volume_smoothing)
		energy += voice.blend_weight * voice.blend_weight

	var normalization := sqrt(maxf(energy, 0.0000001))

	for index in voices.size():
		var voice := voices[index]
		var gain := 0.0

		if not voice.is_exhaust:
			# Admisión (delantera): responde directamente a la apertura de mariposas (throttle)
			gain = 0.62 * (voice.base_gain + voice.acceleration_gain * throttle)
		else:
			# Escape (trasero): mantiene presencia en retención a altas RPM (overrun) + flujo bajo carga
			var overrun_retention := rpm_norm * 0.45 * (1.0 - throttle)
			var effective_drive := maxf(throttle, overrun_retention)
			gain = 0.62 * (voice.base_gain + voice.acceleration_gain * effective_drive)

			var exhaust_cfg: Dictionary = routing.config.get("exhaust", { })
			var gas_flow := maxf(positive_load, rpm_norm * 0.35)
			gain *= float(exhaust_cfg.get("base_gain", 0.2)) + float(
				exhaust_cfg.get("gas_flow_gain", 0.1)
			) * gas_flow
			if not bool(exhaust_cfg.get("enabled", true)):
				gain = 0.0
			if exhaust_crackle_s > 0.0:
				gain *= 1.0 + float(exhaust_cfg.get("crackle_gain", 0.1)) * (exhaust_crackle_s / 0.12)

		# Equal-power transition between loaded and coast recordings.
		var has_coast_layer := not (coast_exhaust_voices.is_empty() if voice.is_exhaust else coast_engine_voices.is_empty())
		if voice.mode == "coast":
			gain *= sqrt(1.0 - throttle) * smoothstep(packet_rpm_idle, packet_rpm_idle * 1.7, revolutions)
		elif voice.mode == "drive" and has_coast_layer:
			gain *= sqrt(throttle)
		elif voice.mode == "idle" and voice.is_exhaust and voices.size() == 1:
			gain *= 1.0 - smoothstep(voice.reference_rpm, voice.upper_rpm, lookup_rpm)
		voice.layer_level = lerpf(voice.layer_level, gain, volume_smoothing)
		var view_gain := view_exhaust_gain if voice.is_exhaust else view_engine_gain
		voice.player.volume_linear = (voice.blend_weight / normalization) * voice.layer_level * voice.level_gain * view_gain * ENGINE_GAIN_BOOST * ENGINE_LAYER_TRIM * camera_distance_compensation(voice.player)
		# Silent layers must advance through the same number of pulses as audible ones.
		if voice.pitch_per_rpm > 0.0:
			voice.player.pitch_scale = maxf(revolutions, 1.0) * voice.pitch_per_rpm
		else:
			voice.player.pitch_scale = clampf(revolutions / voice.reference_rpm, 0.5, 3.5)
		if not voice.player.playing and not voice.player.stream_paused:
			voice.player.play(voice.phase_start_s)


func sample_weight(revolutions: float, reference: float, lower: float, upper: float) -> float:
	if revolutions <= reference:
		return clampf((revolutions - lower) / maxf(reference - lower, 1.0), 0.0, 1.0)
	return clampf((upper - revolutions) / maxf(upper - reference, 1.0), 0.0, 1.0)


func play_upshift_event(_target_gear: int) -> void:
	if extra_upshift_players.is_empty() or clunk_scale < 0.05 or upshift_cooldown > 0.0:
		return
	upshift_rr_index += 1
	play_extra_shift(extra_upshift_players, upshift_rr_index, true)
	upshift_cooldown = UPSHIFT_RETRIGGER_SECONDS


func play_downshift_event(_target_gear: int) -> void:
	if extra_downshift_players.is_empty() or clunk_scale < 0.05 or downshift_cooldown > 0.0:
		return
	downshift_rr_index += 1
	play_extra_shift(extra_downshift_players, downshift_rr_index, false)
	downshift_cooldown = DOWNSHIFT_RETRIGGER_SECONDS


func is_onboard_camera() -> bool:
	return camera_rig != null and int(camera_rig.get("camera_mode")) == 2


func is_onboard_or_bonnet_camera() -> bool:
	if camera_rig == null and vehicle != null and vehicle.get_parent() != null:
		camera_rig = vehicle.get_parent().get_node_or_null("RallyCameraRig")
	if camera_rig == null:
		return false
	var mode := int(camera_rig.get("camera_mode"))
	return mode == 1 or mode == 2


const SHIFT_CABIN_OFFSET_DB := -8.0
const SHIFT_BONNET_OFFSET_DB := 5.0 # Paridad medida (~0.0 dB) con chase en vista de capo.
const SHIFT_CHASE_OFFSET_DB := 6.0


func play_extra_shift(players: Array[AudioStreamPlayer3D], sequence: int, ascending: bool) -> void:
	if players.is_empty():
		return
	var player := players[(sequence - 1) % players.size()]
	player.pitch_scale = shift_random_pitch(ascending)
	var mode := _camera_mode()
	var camera_offset_db := SHIFT_CABIN_OFFSET_DB if mode == 2 else (SHIFT_BONNET_OFFSET_DB if mode == 1 else SHIFT_CHASE_OFFSET_DB)
	player.volume_db = -20.0 + camera_offset_db + linear_to_db(0.75 * 0.85 * 0.85 * maxf(clunk_scale, 0.001) * bonnet_proximity_compensation(player))
	player.play()


# Detonaciones Cosworth con ciclo de semilla + probabilidad por marcha destino
# (CMR2: mas probable en marchas cortas), manteniendo voice_limit 1.
func play_backfire_event(target_gear: int) -> void:
	if (backfire_players.is_empty() and backfire_cabin_players.is_empty()) or backfire_event_cooldown > 0.0:
		return
	var prob: float = BACKFIRE_GEAR_PROB[clampi(target_gear, 0, BACKFIRE_GEAR_PROB.size() - 1)]
	if randf() > prob:
		return
	backfire_rng_state = _next_rng_state(backfire_rng_state)

	var mode := _camera_mode()
	var is_cabin := mode == 1 or mode == 2
	var player: AudioStreamPlayer3D = null
	if is_cabin and not backfire_cabin_players.is_empty():
		player = backfire_cabin_players[int((backfire_rng_state >> 33) % backfire_cabin_players.size())]
		var bf_db := BACKFIRE_BONNET_VOLUME_DB + linear_to_db(bonnet_proximity_compensation(player)) if mode == 1 else BACKFIRE_CABIN_VOLUME_DB
		player.volume_db = bf_db
	elif not backfire_players.is_empty():
		player = backfire_players[int((backfire_rng_state >> 33) % backfire_players.size())]
		player.volume_db = BACKFIRE_VOLUME_DB + linear_to_db(bonnet_proximity_compensation(player))
	else:
		return

	player.pitch_scale = 0.96 + float(backfire_rng_state & 0x03) * 0.025
	player.play()
	backfire_event_cooldown = BACKFIRE_RETRIGGER_SECONDS
	vehicle.backfire_triggered.emit()
	exhaust_crackle_s = 0.12


func _next_rng_state(state: int) -> int:
	var value := maxi(state, 1)
	value ^= (value << 13) & 0x7FFFFFFFFFFFFFFF
	value ^= value >> 7
	value ^= (value << 17) & 0x7FFFFFFFFFFFFFFF
	return maxi(value & 0x7FFFFFFFFFFFFFFF, 1)


func update_surface_audio(packet: Dictionary, delta: float) -> void:
	var state: Dictionary = SurfaceMixer.evaluate(packet.get("wheels", []), absf(float(packet.get("speed_kph", 0.0))), float(packet.get("throttle", 0.0)), maxf(float(packet.get("brake", 0.0)), float(packet.get("handbrake", 0.0))), vehicle.mass * 9.81)
	update_sand_impacts(state, absf(float(packet.get("speed_kph", 0.0))), delta)
	update_rain_impacts(delta)
	update_rain_ambience(delta)
	update_snow_ambience(delta)
	current_slip_ratio = float(state.slip_total)
	for key in surface_players:
		var parts: PackedStringArray = str(key).split(":")
		var surface := parts[0]
		var role := parts[1].trim_suffix("_interior")
		var target := 0.0
		if role == "roll":
			target = float(state.roll.get(surface, 0.0)) * 0.15 * SURFACE_ROLL_GAIN_SCALE
		else:
			# One slip role per surface; lateral and longitudinal slip never stack voices.
			var roles: Dictionary = state.slip.get(surface, {})
			var strongest := "skid"
			for candidate in ["peel", "lock"]:
				if float(roles.get(candidate, 0.0)) > float(roles.get(strongest, 0.0)):
					strongest = candidate
			var selected := strongest if surface_map[surface].has(strongest) else "skid"
			if role == selected:
				target = float(roles.get(strongest, 0.0)) * 0.135
		var player: AudioStreamPlayer3D = surface_players[key]
		var cam_mode := _camera_mode()
		var surface_cam_gain := BONNET_SURFACE_GAIN * bonnet_proximity_compensation(player) if cam_mode == 1 else (bonnet_proximity_compensation(player) if cam_mode == 3 else lerpf(1.0, db_to_linear(-2.0), cockpit_audio_blend))
		target *= SURFACE_GAIN * surface_cam_gain
		if surface == "wood_bridge":
			target *= cockpit_audio_blend if parts[1].ends_with("_interior") else 1.0 - cockpit_audio_blend
		player.volume_linear = SurfaceMixer.smooth(player.volume_linear, target, delta, 0.08)
		player.pitch_scale = SurfaceMixer.smooth(player.pitch_scale, float(state.roll_pitch if role == "roll" else state.slip_pitch), delta, 0.12)
		player.stream_paused = player.volume_linear < 0.00001


func build_wheel_damage_players() -> void:
	for sample in WHEEL_DAMAGE_SAMPLES:
		var path := "res://sounds/banks/commons/" + sample + ".wav"
		# These loops already have a baked crossfade, like the rolling surface bank.
		var stream := SeamlessVehicleLoop.load_pcm(path, false)
		var players: Array[AudioStreamPlayer3D] = []
		wheel_damage_players.append(players)
		if stream == null:
			push_warning("Missing wheel damage sample: " + path)
			continue
		stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
		stream.loop_begin = 0
		stream.loop_end = stream.data.size() / 2
		for i in 4:
			var player := AudioStreamPlayer3D.new()
			player.stream = stream
			player.unit_size = 8.0
			player.max_distance = 45.0
			player.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
			player.volume_linear = 0.0
			routing.route(player, sample, false, "damage")
			player.panning_strength = 2.0
			add_child(player)
			players.append(player)


func update_wheel_damage_audio(wheels: Array, delta: float, wheel_samples: Array[Dictionary]) -> void:
	var targets: Array[Vector2] = []
	var pitches: Array[float] = []
	var total_gain := 0.0
	for i in wheel_samples.size():
		var wheel: Dictionary = wheels[i] if i < wheels.size() else {}
		var spin := absf(float(wheel.get("spin_rad_s", 0.0)))
		var hub_velocity: Vector3 = wheel_samples[i]["vH"]
		var travel_speed := Vector2(hub_velocity.x, hub_velocity.z).length()
		var rolling := smoothstep(0.4, 5.0, maxf(travel_speed, spin * vehicle.simulation.wheel_radii[i]))
		var braking_rotation := smoothstep(1.0, 18.0, spin)
		var loaded := smoothstep(5.0, 160.0, float(wheel.get("load_n", 0.0)))
		var pressure_loss := clampf(float(wheel.get("pressure_loss_fraction", 0.0)), 0.0, 1.0)
		var brake := clampf(float(wheel.get("brake_collision_loss", 0.0)), 0.0, 1.0)
		var pedal := vehicle.brake_amount
		if i >= 2 or not vehicle.simulation.brake_model.handbrake_rear_only:
			pedal = maxf(pedal, vehicle.handbrake_amount)
		var demand := minf(float(wheel.get("brake_demand", 0.0)), pedal)
		var gain := Vector2(
			0.34 * pow(pressure_loss, 0.8) * loaded * rolling,
			0.105 * brake * brake * demand * braking_rotation
		) * rolling
		targets.append(gain)
		pitches.append(lerpf(0.85, 1.12, smoothstep(2.0, 95.0, spin)))
		total_gain += gain.x + gain.y

	var mix_gain := WHEEL_DAMAGE_GAIN_BUDGET / maxf(total_gain, WHEEL_DAMAGE_GAIN_BUDGET)
	var is_bonnet := _camera_mode() == 1
	mix_gain *= BONNET_WHEEL_DAMAGE_GAIN if is_bonnet else lerpf(1.0, db_to_linear(-2.0), cockpit_audio_blend)
	var target_pan := 1.2 if is_bonnet else 2.0
	for effect in wheel_damage_players.size():
		for i in mini(targets.size(), wheel_damage_players[effect].size()):
			var player: AudioStreamPlayer3D = wheel_damage_players[effect][i]
			player.global_position = wheel_samples[i]["H"]
			player.panning_strength = target_pan
			var target := targets[i][effect] * mix_gain * bonnet_proximity_compensation(player)
			player.volume_linear = SurfaceMixer.smooth(player.volume_linear, target, delta, 0.08)
			player.pitch_scale = SurfaceMixer.smooth(player.pitch_scale, pitches[i], delta, 0.12)
			if player.volume_linear >= 0.0001:
				if not player.playing:
					player.play()
			elif player.playing:
				player.stop()


func _ensure_bus_hpf(bus_name: String, cutoff_hz: float) -> void:
	var bus_idx := AudioServer.get_bus_index(bus_name)
	if bus_idx < 0:
		return
	for i in AudioServer.get_bus_effect_count(bus_idx):
		var eff := AudioServer.get_bus_effect(bus_idx, i)
		if eff is AudioEffectHighPassFilter:
			(eff as AudioEffectHighPassFilter).cutoff_hz = maxf((eff as AudioEffectHighPassFilter).cutoff_hz, cutoff_hz)
			return
	var hpf := AudioEffectHighPassFilter.new()
	hpf.cutoff_hz = cutoff_hz
	AudioServer.add_bus_effect(bus_idx, hpf)


func _build_sand_and_rain_impact_players() -> void:
	var base_sand := SeamlessVehicleLoop.load_pcm(SURFACE_BANK + "synthetic/sand_body_impact.wav", false)
	sand_impact_streams.clear()
	if base_sand != null and base_sand.data.size() >= 4000:
		var src: PackedByteArray = base_sand.data
		var total_samples := src.size() / 2
		var offsets := [0.02, 0.16, 0.31, 0.45, 0.59, 0.73]
		var lengths := [0.11, 0.15, 0.09, 0.17, 0.12, 0.14]
		for idx in offsets.size():
			var start_s := clampi(int(offsets[idx] * total_samples), 0, maxi(total_samples - 1200, 0))
			var count_s := clampi(int(lengths[idx] * base_sand.mix_rate), 900, total_samples - start_s)
			var dst := PackedByteArray()
			dst.resize(count_s * 2)
			var prev_x := 0.0
			var prev_y := 0.0
			for s in count_s:
				var raw := src.decode_s16((start_s + s) * 2) / 32768.0
				# Gentle, subtle high-pass filter (~320 Hz) for natural acoustic presence without sub-bass boom
				var hp := raw - prev_x + 0.35 * prev_y
				prev_x = raw
				prev_y = hp
				var env := sin(PI * float(s) / float(count_s))
				var out_i := clampi(int(roundf(hp * env * 32767.0)), -32768, 32767)
				dst.encode_s16(s * 2, out_i)
			var variant := AudioStreamWAV.new()
			variant.format = AudioStreamWAV.FORMAT_16_BITS
			variant.mix_rate = base_sand.mix_rate
			variant.stereo = false
			variant.loop_mode = AudioStreamWAV.LOOP_DISABLED
			variant.data = dst
			sand_impact_streams.append(variant)

	sand_impact_player = AudioStreamPlayer3D.new()
	sand_impact_player.stream = sand_impact_streams[0] if not sand_impact_streams.is_empty() else load_event_stream(SURFACE_BANK + "synthetic/sand_body_impact.wav", "surface_sand_body_impact")
	sand_impact_player.position = Vector3(0.0, -0.1, 0.3)
	sand_impact_player.unit_size = 8.0
	sand_impact_player.max_distance = 45.0
	sand_impact_player.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
	routing.route(sand_impact_player, "surface_sand_body_impact", false, "rolling")
	_ensure_bus_hpf(sand_impact_player.bus, 320.0)
	add_child(sand_impact_player)

	# Synthesize 8 distinct short, subtle high-passed rain droplet transient variants (warm, natural click)
	rain_impact_streams.clear()
	var mix_rate := 22050
	var rng := RandomNumberGenerator.new()
	rng.seed = 0x5241494E
	for v_idx in 8:
		var dur_s := rng.randf_range(0.045, 0.095)
		var count_s := int(dur_s * mix_rate)
		var sub_drops := 1 if v_idx < 5 else 2
		var buf := PackedFloat32Array()
		buf.resize(count_s)
		for d in sub_drops:
			var onset := 0 if d == 0 else rng.randi_range(int(count_s * 0.15), int(count_s * 0.55))
			var freq_a := rng.randf_range(1400.0, 2800.0)
			var freq_b := rng.randf_range(3200.0, 4800.0)
			var decay_rate := rng.randf_range(110.0, 190.0)
			var amp := rng.randf_range(0.60, 1.0) / float(sub_drops)
			for s in range(onset, count_s):
				var t := float(s - onset) / float(mix_rate)
				var env := (1.0 - exp(-t * 1600.0)) * exp(-t * decay_rate)
				var glass_ping := sin(TAU * freq_a * t) * 0.40 + sin(TAU * freq_b * t) * 0.20
				var water_snap := rng.randf_range(-0.8, 0.8) * exp(-t * decay_rate * 1.5) * 0.60
				buf[s] += (glass_ping + water_snap) * env * amp
		# Gentle, subtle single-stage HPF (~420 Hz cutoff) for smooth roll-off without harshness
		var dst := PackedByteArray()
		dst.resize(count_s * 2)
		var x1 := 0.0
		var y1 := 0.0
		for s in count_s:
			var s0 := buf[s]
			y1 = s0 - x1 + 0.38 * y1
			x1 = s0
			var pcm := clampi(int(roundf(y1 * 26000.0)), -32768, 32767)
			dst.encode_s16(s * 2, pcm)
		var stream := AudioStreamWAV.new()
		stream.format = AudioStreamWAV.FORMAT_16_BITS
		stream.mix_rate = mix_rate
		stream.stereo = false
		stream.loop_mode = AudioStreamWAV.LOOP_DISABLED
		stream.data = dst
		rain_impact_streams.append(stream)

	var positions := [
		Vector3(-0.34, 0.90, -0.42),
		Vector3(0.30, 0.90, -0.42),
		Vector3(-0.06, 1.08, -0.08),
	]
	rain_impact_players.clear()
	for p_idx in positions.size():
		var rp := AudioStreamPlayer3D.new()
		rp.stream = rain_impact_streams[p_idx % rain_impact_streams.size()]
		rp.position = positions[p_idx]
		rp.unit_size = 5.0
		rp.max_distance = 32.0
		rp.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
		routing.route(rp, "rain_impact", false, "rain")
		_ensure_bus_hpf(rp.bus, 420.0)
		add_child(rp)
		rain_impact_players.append(rp)
	rain_impact_player = rain_impact_players[0]


func update_sand_impacts(state: Dictionary, speed_kph: float, delta: float) -> void:
	sand_impact_cooldown = maxf(0.0, sand_impact_cooldown - delta)
	var sand_share := clampf(float(state.shares.get("sand", 0.0)) + float(state.shares.get("gravel", 0.0)), 0.0, 1.0)
	if sand_impact_player == null or sand_share <= 0.0 or speed_kph < 12.0:
		return
	if sand_impact_cooldown > 0.0 or sand_impact_player.playing:
		return
	if not sand_impact_streams.is_empty():
		var v_idx := randi() % sand_impact_streams.size()
		if v_idx == sand_last_variant and sand_impact_streams.size() > 1:
			v_idx = (v_idx + 1 + (randi() % (sand_impact_streams.size() - 1))) % sand_impact_streams.size()
		sand_last_variant = v_idx
		sand_impact_player.stream = sand_impact_streams[v_idx]
	var presence := smoothstep(12.0, 70.0, speed_kph) * sand_share * float(state.load_factor)
	var amp_jitter := randf_range(0.48, 1.18)
	var sand_mode := _camera_mode()
	sand_impact_player.volume_linear = 0.094875 * presence * amp_jitter * (bonnet_proximity_compensation(sand_impact_player) if (sand_mode == 1 or sand_mode == 3) else lerpf(1.0, db_to_linear(-2.0), cockpit_audio_blend))
	sand_impact_player.pitch_scale = randf_range(0.84, 1.28)
	sand_impact_player.play()
	# Exponential-like irregular spacing so gravel/sand body hits never sound periodic
	var exp_sample := -log(clampf(randf(), 0.06, 1.0))
	sand_impact_cooldown = clampf(lerpf(1.35, 0.42, presence) * exp_sample * randf_range(0.65, 1.45), 0.22, 2.60)


func update_rain_impacts(_delta: float) -> void:
	# Disabled: synthesized windshield/roof droplet clicks are muted in favor of rain_ambience_loop.
	return


func _refresh_rain_precip() -> void:
	if vehicle == null or vehicle.simulation == null:
		return
	var conditions: Array = vehicle.simulation.last_local_conditions
	var found_climate := false
	for cond in conditions:
		if cond is Dictionary and cond.has("climate") and cond["climate"] is Dictionary:
			var clim: Dictionary = cond["climate"]
			_cached_snow_precip = float(clim.get("snow_mm_h", 0.0))
			_cached_rain_precip = maxf(float(clim.get("precipitation_mm_h", 0.0)) - _cached_snow_precip, 0.0)
			found_climate = true
			break
	if not found_climate and vehicle.simulation.weather_controller != null:
		var wc: Object = vehicle.simulation.weather_controller
		var blend = wc.get("current_blend")
		if blend is Dictionary and blend.has("climate") and blend["climate"] is Dictionary:
			var clim: Dictionary = blend["climate"]
			_cached_snow_precip = float(clim.get("snow_mm_h", 0.0))
			_cached_rain_precip = maxf(float(clim.get("precipitation_mm_h", 0.0)) - _cached_snow_precip, 0.0)


func play_landing(_other_body: Node) -> void:
	if land_players.is_empty() or impact_cooldown > 0.0:
		return
	var land_speed := float(vehicle.body_contact_audio.get("landing_speed_ms", 0.0))
	var belly_speed := float(vehicle.body_contact_audio.get("belly_speed_ms", 0.0))
	var belly_imp := float(vehicle.body_contact_audio.get("belly_impulse_ns", 0.0))
	var is_belly_hit := belly_imp > vehicle.mass * 0.45 and belly_speed >= 1.2
	var fall := maxf(land_speed, belly_speed * 1.4 if is_belly_hit else 0.0)
	if fall < LAND_MIN_MS and not is_belly_hit:
		return
	var index := 0
	if fall >= LAND_HIGH_MS:
		index = 2
	elif fall >= LAND_MID_MS:
		index = 1
	var player := land_players[clampi(index, 0, land_players.size() - 1)]
	player.volume_db = float(player.get_meta("base_volume_db", player.volume_db)) + linear_to_db(bonnet_proximity_compensation(player))
	player.pitch_scale = 0.97 + float(impact_index % 3) * 0.015
	player.play()
	impact_index += 1
	impact_cooldown = impact_cooldown_seconds


func play_impact(_other_body: Node) -> void:
	if impact_cooldown > 0.0:
		return
	if float(vehicle.body_contact_audio.get("lateral_impulse_ns", 0.0)) <= vehicle.mass * 0.8:
		return
	var speed_kph := float(vehicle.body_contact_audio.get("lateral_speed_kph", 0.0))
	if speed_kph < IMPACT_MIN_KPH:
		return
	var players := impact_small_players
	if speed_kph >= IMPACT_LARGE_KPH:
		players = impact_large_players
	elif speed_kph >= IMPACT_SMALL_KPH:
		players = impact_medium_players
	if players.is_empty():
		return
	var player := players[impact_index % players.size()]
	impact_index += 1
	var local := vehicle.body_contact_audio.get("lateral_position", Vector3.ZERO) as Vector3
	player.position = Vector3(
		clampf(local.x, -IMPACT_POSITION_CLAMP.x, IMPACT_POSITION_CLAMP.x),
		clampf(local.y, -IMPACT_POSITION_CLAMP.y, IMPACT_POSITION_CLAMP.y),
		clampf(local.z, -IMPACT_POSITION_CLAMP.z, IMPACT_POSITION_CLAMP.z),
	)
	player.volume_db = float(player.get_meta("base_volume_db", player.volume_db)) + linear_to_db(bonnet_proximity_compensation(player))
	player.pitch_scale = 0.98 + float(impact_index % 3) * 0.02
	player.play()
	impact_cooldown = impact_cooldown_seconds


func build_auxiliary_audio() -> void:
	scrape_player = continuous_player("res://sounds/banks/commons/impact_scrape.wav")
	limiter_player = build_limiter_player()
	missgear_player = build_missgear_player()
	build_event_voice_pool(
		backfire_players,
		backfire_paths,
		exhaust_position,
		BACKFIRE_VOLUME_DB,
		8.0,
		160.0,
		1,
	)
	build_event_voice_pool(
		backfire_cabin_players,
		backfire_paths,
		exhaust_position,
		BACKFIRE_CABIN_VOLUME_DB,
		8.0,
		160.0,
		1,
		BACKFIRE_CABIN_BUS,
	)
	build_event_voice_pool(extra_upshift_players, ["res://sounds/banks/commons/f2002_gearup.wav"], SHIFT_EVENT_POSITION, -20.0, 12.0, 80.0, 2)
	build_event_voice_pool(extra_downshift_players, ["res://sounds/banks/commons/f2002_geardn.wav"], SHIFT_EVENT_POSITION, -20.0, 12.0, 80.0, 2)
	build_whine_voices()
	if phase_bank == null and sweep_bank == null:
		build_retention_voices()


# Una sola voz de transmisión, modulada por velocidad de eje y par.
func build_whine_voices() -> void:
	var defs: Array = []
	for path in whine_paths:
		defs.append([path, SHIFT_EVENT_POSITION])
	for entry in defs:
		var stream := load_looping_stream(str(entry[0])) as AudioStreamWAV
		if stream == null:
			continue
		var player := AudioStreamPlayer3D.new()
		player.stream = stream
		player.position = entry[1]
		routing.route(player, str(entry[0]).get_file().get_basename(), false, "transmission")
		player.volume_linear = 0.0
		player.unit_size = 12.0
		player.max_distance = 80.0
		player.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		player.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
		add_child(player)
		player.play()
		whine_players.append(player)
		var pcm := stream.data
		var sample_count := pcm.size() / 2
		var energy := 0.0
		for sample in sample_count:
			var value := float(pcm.decode_s16(sample * 2)) / 32768.0
			energy += value * value
		whine_level_gains.append(0.12 / maxf(sqrt(energy / maxf(sample_count, 1)), 0.001))


func update_whine_audio(smoothing: float) -> void:
	if whine_players.is_empty():
		return
	var split := vehicle.simulation.powertrain_model.front_torque_split
	var spins := vehicle.simulation.wheel_spins
	var shaft := absf(0.5 * (split * (spins[0] + spins[1]) + (1.0 - split) * (spins[2] + spins[3])))
	# La caja de dientes rectos silba cuando está acoplada bajo par (aceleración o retención)
	# y cae a un leve arrastre inercial cuando se pisa el embrague (clutch_open == true)
	var clutch_coupling := 0.12 if bool(acoustic.get("clutch_open", false)) else 1.0
	var torque_stress := absf(float(acoustic.get("load", 0.0)))
	var load_gain := (0.004 + 0.014 * torque_stress) / 0.018
	var whine_gain := WHINE_MIX_GAIN * (ENGINE_VOLUME_BASE + ENGINE_VOLUME_ACCELERATION) * ENGINE_GAIN_BOOST
	var target := whine_gain * view_whine_gain * load_gain * clampf(shaft / 10.0, 0.0, 1.0) * clutch_coupling
	for index in whine_players.size():
		var player := whine_players[index]
		player.pitch_scale = clampf(shaft / 30.0, 0.5, 3.5)
		var high_weight := smoothstep(20.0, 70.0, shaft)
		var band_weight := sqrt(1.0 - high_weight) if index == 0 else sqrt(high_weight)
		player.volume_linear = lerpf(player.volume_linear, target * band_weight * whine_level_gains[index] * camera_distance_compensation(player), smoothing)
		player.stream_paused = player.volume_linear < 0.00001


# Five RPM layers for closed-throttle engine and exhaust, replacing CMR2 retention.
func build_retention_voices() -> void:
	build_sample_layer(coast_engine_definitions, coast_engine_voices, engine_position, 4.5, 400.0, ENGINE_VOLUME_BASE, ENGINE_VOLUME_ACCELERATION, false)
	build_sample_layer(coast_exhaust_definitions, coast_exhaust_voices, exhaust_position, 6.0, 1030.0, EXHAUST_VOLUME_BASE, EXHAUST_VOLUME_ACCELERATION, true)
	play_layer(coast_engine_voices)
	play_layer(coast_exhaust_voices)


func update_retention_audio(smoothing: float) -> void:
	update_layer(coast_engine_voices, smoothed_revolutions, smoothing)
	update_layer(coast_exhaust_voices, smoothed_revolutions, smoothing)


func build_event_voice_pool(
	players: Array[AudioStreamPlayer3D],
	paths: Array,
	local_position: Vector3,
	volume_db: float,
	unit_size: float,
	maximum_distance: float,
	voices_per_variant: int,
	bus_key: String = "",
) -> void:
	for voice in voices_per_variant:
		for path in paths:
			if not ResourceLoader.exists(path):
				push_warning("Missing commons event sample: " + str(path))
				continue
			var player := AudioStreamPlayer3D.new()
			var voice_key := str(path).get_file().get_basename()
			player.stream = load_event_stream(path, voice_key)
			if player.stream == null:
				continue
			player.position = local_position
			# bus_key keeps a second pool on its own filtered bus while sharing the sample.
			routing.route(player, bus_key if not bus_key.is_empty() else voice_key, false, "transmission" if voice_key.begins_with("f2002_gear") else "exhaust")
			player.volume_db = volume_db
			player.unit_size = unit_size
			player.max_distance = maximum_distance
			player.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
			add_child(player)
			players.append(player)


func build_limiter_player() -> AudioStreamPlayer3D:
	var stream := load_looping_stream(LIMITER_SAMPLE_PATH)
	if stream == null:
		return null
	var player := AudioStreamPlayer3D.new()
	player.stream = stream
	player.position = BACKFIRE_POSITION
	routing.route(player, LIMITER_SAMPLE_PATH.get_file().get_basename())
	player.volume_linear = 0.0
	player.unit_size = 8.0
	player.max_distance = 160.0
	player.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
	add_child(player)
	player.play()
	return player


func update_limiter_audio(smoothing: float) -> void:
	if limiter_player == null:
		return
	var cut := clampf(float(acoustic.get("limiter_cut", 0.0)), 0.0, 1.0)
	var rpm := float(acoustic.get("rpm", 0.0))
	limiter_player.volume_linear = lerpf(
		limiter_player.volume_linear,
		cut * LIMITER_GAIN * view_exhaust_gain * ENGINE_GAIN_BOOST * bonnet_proximity_compensation(limiter_player),
		smoothing,
	)
	limiter_player.pitch_scale = clampf(rpm / LIMITER_NATIVE_RPM, 0.30, 1.0)
	limiter_player.stream_paused = limiter_player.volume_linear < 0.00001


func build_missgear_player() -> AudioStreamPlayer3D:
	var stream := load_looping_stream(MISSGEAR_SAMPLE_PATH)
	if stream == null:
		return null
	var player := AudioStreamPlayer3D.new()
	player.stream = stream
	player.position = SHIFT_EVENT_POSITION
	routing.route(player, "missgear", false, "transmission")
	player.volume_linear = 0.0
	player.unit_size = 12.0
	player.max_distance = 80.0
	player.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	player.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
	add_child(player)
	player.play()
	player.stream_paused = true
	return player


func update_missgear_audio(smoothing: float) -> void:
	if missgear_player == null:
		return
	var active := bool(acoustic.get("missgear", false)) or missgear_hold_s > 0.0
	var intensity := clampf(float(acoustic.get("missgear_intensity", 0.0)), 0.0, 1.0)
	if active and intensity < 0.55:
		intensity = 0.55
	var view_gain := lerpf(1.0, 0.85, cockpit_audio_blend)
	var target := (intensity * MISSGEAR_GAIN * view_gain * camera_distance_compensation(missgear_player)) if active else 0.0
	var was_silent := missgear_player.stream_paused or missgear_player.volume_linear < 0.0001
	missgear_player.volume_linear = lerpf(missgear_player.volume_linear, target, smoothing)
	var rpm_max := maxf(float(acoustic.get("rpm_max", 7200.0)), 1000.0)
	var rpm_ratio := clampf(float(acoustic.get("rpm", 1000.0)) / rpm_max, 0.5, 1.3)
	missgear_player.pitch_scale = clampf(lerpf(0.86, 1.24, (rpm_ratio - 0.5) / 0.8), 0.78, 1.32)
	var silent := missgear_player.volume_linear < 0.0001 and not active
	if silent:
		missgear_player.stream_paused = true
	else:
		if was_silent:
			missgear_player.stream_paused = false
			missgear_player.play(0.0)
		else:
			missgear_player.stream_paused = false


func continuous_player(path: String) -> AudioStreamPlayer3D:
	var stream := load_looping_stream(path)
	if stream == null:
		return null
	var player := AudioStreamPlayer3D.new()
	player.stream = stream
	routing.route(player, path.get_file().get_basename(), false, "impacts")
	player.volume_linear = 0.0
	player.unit_size = 10.0
	player.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
	add_child(player)
	player.play()
	return player


func load_event_stream(path: String, key: String) -> AudioStream:
	var stream := SeamlessVehicleLoop.load_pcm(path, false, routing.settings(key).get("adsr", { }))
	return stream if stream != null else load(path)


func layer_weights(voices: Array[SampleVoice], revolutions: float) -> Array[float]:
	var weights: Array[float] = []
	var total := 0.0
	var nearest := 0
	var nearest_distance := INF
	for index in voices.size():
		var voice := voices[index]
		var weight := sample_weight(
			revolutions,
			voice.reference_rpm,
			voice.lower_rpm,
			voice.upper_rpm,
		)
		weights.append(weight)
		total += weight
		var distance := absf(revolutions - voice.reference_rpm)
		if distance < nearest_distance:
			nearest_distance = distance
			nearest = index
	if total > 0.0:
		for index in weights.size():
			weights[index] /= total
	elif not weights.is_empty():
		weights[nearest] = 1.0
	return weights


# Per-wheel upward velocity change is an effective vertical impact proxy.
# 0.6 m/s rejects road chatter; 4 m/s opens the LPF fully. Local calibration.
func build_tyre_contact_players() -> void:
	for i in 4:
		var player := AudioStreamPlayer3D.new()
		player.stream = load_event_stream("res://sounds/banks/commons/tyre_contact.wav", "tyre_contact")
		player.unit_size = 8.0
		player.max_distance = 90.0
		player.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
		routing.route(player, "tyre_contact_wheel_" + str(i), false, "tyres")
		var filter := AudioEffectLowPassFilter.new()
		filter.cutoff_hz = 900.0
		AudioServer.add_bus_effect(AudioServer.get_bus_index(player.bus), filter)
		add_child(player)
		tyre_contact_players.append(player)
		tyre_contact_filters.append(filter)
		tyre_previous_velocity.append(0.0)
		tyre_contact_cooldowns.append(0.3)


func update_tyre_contacts(delta: float, wheel_samples: Array[Dictionary]) -> void:
	var strongest_wheel := -1
	var strongest_impact := -1.0
	for i in tyre_contact_players.size():
		var sample := wheel_samples[i]
		var vH: Vector3 = sample.get("vH", Vector3.ZERO)
		var speed := vH.y
		var impact := maxf(speed - tyre_previous_velocity[i] - 9.81 * delta, 0.0)
		tyre_previous_velocity[i] = speed
		tyre_contact_cooldowns[i] = maxf(tyre_contact_cooldowns[i] - delta, 0.0)
		var player := tyre_contact_players[i]
		player.global_position = sample.get("H", vehicle.global_position)
		if not vehicle.simulation.suspension_model.contact_active[i] or impact < 0.6 or tyre_contact_cooldowns[i] > 0.0:
			continue
		var strength := clampf((impact - 0.6) / 3.4, 0.0, 1.0)
		var contact_mode := _camera_mode()
		var contact_cam_gain := (BONNET_WHEEL_CONTACT_GAIN if contact_mode == 1 else 1.0) * bonnet_proximity_compensation(player)
		player.volume_linear = lerpf(0.09375, 1.3125, strength) * TYRE_CONTACT_GAIN_SCALE * contact_cam_gain
		tyre_contact_filters[i].cutoff_hz = lerpf(900.0, 4800.0, strength)
		player.play()
		tyre_contact_cooldowns[i] = 0.12
		if strength > strongest_impact:
			strongest_impact = strength
			strongest_wheel = i
	if strongest_wheel >= 0:
		vehicle.tyre_contact_impact.emit(strongest_wheel, strongest_impact)


func build_watersplash_players() -> void:
	watersplash_streams.clear()
	for path in WATERSPLASH_PATHS:
		if not FileAccess.file_exists(path) and not ResourceLoader.exists(path):
			continue
		var stream := load_event_stream(path, "watersplash")
		if stream != null:
			watersplash_streams.append(stream)
	for i in 4:
		var player := AudioStreamPlayer3D.new()
		if not watersplash_streams.is_empty():
			player.stream = watersplash_streams[0]
		player.unit_size = 8.0
		player.max_distance = 90.0
		player.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
		routing.route(player, "watersplash", false, "rolling")
		if watersplash_filter == null:
			var bus_idx := AudioServer.get_bus_index(player.bus)
			if bus_idx >= 0:
				watersplash_filter = AudioEffectLowPassFilter.new()
				watersplash_filter.cutoff_hz = 1100.0
				AudioServer.add_bus_effect(bus_idx, watersplash_filter)
		add_child(player)
		watersplash_players.append(player)
		watersplash_was_in_puddle.append(false)
		watersplash_cooldowns.append(0.0)


func update_watersplash(delta: float, wheel_samples: Array[Dictionary]) -> void:
	if watersplash_streams.is_empty() or vehicle.simulation == null:
		return
	var conditions_list: Array = vehicle.simulation.last_local_conditions
	for i in watersplash_players.size():
		watersplash_cooldowns[i] = maxf(watersplash_cooldowns[i] - delta, 0.0)
		var sample := wheel_samples[i]
		var vH: Vector3 = sample.get("vH", Vector3.ZERO)
		var player := watersplash_players[i]
		player.global_position = sample.get("H", vehicle.global_position)
		var depth_mm := 0.0
		if i < conditions_list.size() and conditions_list[i] is Dictionary:
			depth_mm = float((conditions_list[i] as Dictionary).get("puddle_depth_mm", 0.0))
		var in_puddle := vehicle.simulation.suspension_model.contact_active[i] and depth_mm >= WATERSPLASH_MIN_DEPTH_MM
		var entered_puddle := in_puddle and not watersplash_was_in_puddle[i]
		watersplash_was_in_puddle[i] = in_puddle
		var speed_ms := vH.length()
		if not entered_puddle or speed_ms < WATERSPLASH_MIN_SPEED_MS or watersplash_cooldowns[i] > 0.0:
			continue
		var strength := clampf(
			((speed_ms - WATERSPLASH_MIN_SPEED_MS) / 18.0) * 0.65 + (depth_mm / 25.0) * 0.35,
			0.0,
			1.0,
		)
		var stream_index := 0 if (strength < 0.5 or watersplash_streams.size() == 1) else 1
		player.stream = watersplash_streams[stream_index]
		player.pitch_scale = randf_range(0.94, 1.06)
		var splash_mode := _camera_mode()
		var splash_cam_gain := BONNET_WHEEL_CONTACT_GAIN * bonnet_proximity_compensation(player) if splash_mode == 1 else (bonnet_proximity_compensation(player) if splash_mode == 3 else lerpf(1.0, db_to_linear(-4.0), cockpit_audio_blend))
		player.volume_linear = lerpf(0.25, 1.25, strength) * WATERSPLASH_GAIN_SCALE * splash_cam_gain
		if watersplash_filter != null:
			watersplash_filter.cutoff_hz = lerpf(1100.0, 6500.0, strength)
		player.play()
		watersplash_cooldowns[i] = WATERSPLASH_COOLDOWN_SECONDS


func build_rain_ambience_player() -> void:
	if not FileAccess.file_exists(RAIN_AMBIENCE_PATH) and not ResourceLoader.exists(RAIN_AMBIENCE_PATH):
		return
	var stream := load_looping_stream(RAIN_AMBIENCE_PATH)
	if stream == null:
		return
	rain_ambience_player = AudioStreamPlayer3D.new()
	rain_ambience_player.stream = stream
	rain_ambience_player.position = Vector3(0.0, 1.0, 0.0)
	rain_ambience_player.unit_size = 10.0
	rain_ambience_player.max_distance = 120.0
	rain_ambience_player.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
	rain_ambience_player.volume_linear = 0.0
	routing.route(rain_ambience_player, "rain_ambience", false, "rain")
	var bus_idx := AudioServer.get_bus_index(rain_ambience_player.bus)
	if bus_idx >= 0:
		rain_ambience_hpf = AudioEffectHighPassFilter.new()
		rain_ambience_hpf.cutoff_hz = RAIN_AMBIENCE_HPF_DRY_HZ
		AudioServer.add_bus_effect(bus_idx, rain_ambience_hpf)
	add_child(rain_ambience_player)
	rain_ambience_player.play()
	rain_ambience_player.stream_paused = true


func update_rain_ambience(delta: float) -> void:
	if rain_ambience_player == null:
		return
	_refresh_rain_precip()
	var target_intensity := clampf(_cached_rain_precip / 12.0, 0.0, 1.0) if _cached_rain_precip >= 0.1 else 0.0
	rain_ambience_intensity = lerpf(rain_ambience_intensity, target_intensity, 1.0 - exp(-delta * 2.5))
	var target_gain := 0.0
	if rain_ambience_intensity > 0.005:
		# Soft low-end curve + higher floor: light rain must not lose body to the
		# high-pass (the source has ~half its energy below 1 kHz).
		var loudness := pow(rain_ambience_intensity, 0.55)
		var rain_mode := _camera_mode()
		var rain_cam_gain := bonnet_proximity_compensation(rain_ambience_player) if (rain_mode == 1 or rain_mode == 3) else lerpf(1.0, db_to_linear(-4.0), cockpit_audio_blend)
		target_gain = lerpf(0.18, 0.85, loudness) * RAIN_AMBIENCE_GAIN_SCALE * rain_cam_gain
	rain_ambience_player.volume_linear = target_gain
	rain_ambience_player.stream_paused = target_gain < 0.0001
	if rain_ambience_hpf != null:
		rain_ambience_hpf.cutoff_hz = exp(lerpf(log(RAIN_AMBIENCE_HPF_DRY_HZ), log(RAIN_AMBIENCE_HPF_HEAVY_HZ), rain_ambience_intensity))


func build_snow_ambience_player() -> void:
	if not FileAccess.file_exists(SNOW_AMBIENCE_PATH) and not ResourceLoader.exists(SNOW_AMBIENCE_PATH):
		return
	var stream := load_looping_stream(SNOW_AMBIENCE_PATH)
	if stream == null:
		return
	snow_ambience_player = AudioStreamPlayer3D.new()
	snow_ambience_player.stream = stream
	snow_ambience_player.position = Vector3(0.0, 1.0, 0.0)
	snow_ambience_player.unit_size = 10.0
	snow_ambience_player.max_distance = 120.0
	snow_ambience_player.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
	snow_ambience_player.volume_linear = 0.0
	routing.route(snow_ambience_player, "snow_ambience", false, "rain")
	var bus_idx := AudioServer.get_bus_index(snow_ambience_player.bus)
	if bus_idx >= 0:
		snow_ambience_hpf = AudioEffectHighPassFilter.new()
		snow_ambience_hpf.cutoff_hz = SNOW_AMBIENCE_HPF_LIGHT_HZ
		AudioServer.add_bus_effect(bus_idx, snow_ambience_hpf)
	add_child(snow_ambience_player)
	snow_ambience_player.play()
	snow_ambience_player.stream_paused = true


func update_snow_ambience(delta: float) -> void:
	if snow_ambience_player == null:
		return
	_refresh_rain_precip()
	var target_intensity := clampf(_cached_snow_precip / 8.0, 0.0, 1.0) if _cached_snow_precip >= 0.05 else 0.0
	snow_ambience_intensity = lerpf(snow_ambience_intensity, target_intensity, 1.0 - exp(-delta * 2.0))
	var target_gain := 0.0
	if snow_ambience_intensity > 0.005:
		var loudness := pow(snow_ambience_intensity, 0.55)
		var snow_mode := _camera_mode()
		var snow_cam_gain := bonnet_proximity_compensation(snow_ambience_player) if (snow_mode == 1 or snow_mode == 3) else lerpf(1.0, db_to_linear(-5.0), cockpit_audio_blend)
		target_gain = lerpf(0.20, 0.85, loudness) * SNOW_AMBIENCE_GAIN_SCALE * snow_cam_gain
	snow_ambience_player.volume_linear = target_gain
	snow_ambience_player.stream_paused = target_gain < 0.0001
	if snow_ambience_hpf != null:
		snow_ambience_hpf.cutoff_hz = exp(lerpf(log(SNOW_AMBIENCE_HPF_LIGHT_HZ), log(SNOW_AMBIENCE_HPF_HEAVY_HZ), snow_ambience_intensity))


func _exit_tree() -> void:
	for child in get_children():
		if child is AudioStreamPlayer3D:
			var ap := child as AudioStreamPlayer3D
			ap.stop()
			ap.stream = null
		elif child is AudioStreamPlayer:
			var ap2 := child as AudioStreamPlayer
			ap2.stop()
			ap2.stream = null
