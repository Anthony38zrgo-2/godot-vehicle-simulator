extends Node

## Gestor persistente de música del menú, garaje, pausa y resultados.
## - Menú / Garaje-reglajes / Servicio / Resultados-competición:
##   alternan Doom-Bals, B18, Funeral-Death, Hard Funk y Post Punk 3 en reproducción continua, sin cortes al navegar.
##   NUNCA suena en tramo: entrada a rally y llegada directa a pilotar cortan
##   en inmediato (stop). Transición entre etapas solo continúa si ya sonaba.
## - Pausa en carrera (Ambient 1): solo para el menú de
##   pausa; cada apertura corta y reinicia desde el inicio, sin fade in.
## - Entrada a rally: corte inmediato (stop). Transición entre etapas: el tema
##   del menú sigue sonando para no cortar resultados -> garaje/servicio.

const MENU_MUSIC_PATHS := [
	"res://sounds/music/menu/doom-bals.ogg",
	"res://sounds/music/menu/b18.ogg",
	"res://sounds/music/menu/funeral-death.ogg",
	"res://sounds/music/menu/hard-funk.ogg",
	"res://sounds/music/menu/post-punk-3.ogg",
]
const GARAGE_MUSIC_PATH := "res://sounds/music/ambient1.ogg"
const DEFAULT_VOLUME_DB := -3.0
const GARAGE_VOLUME_DB := -4.0
const RESULTS_VOLUME_DB := -4.0
# Duraciones heredadas: ya no se usan (sin fades). Se conservan por compat.
const MENU_FADE_IN_DURATION := 0.8
const CROSSFADE_DURATION := 2.0
const RESULTS_FADE_IN_DURATION := 2.0
const RESULTS_FADE_OUT_DURATION := 1.0
const RACE_FADE_OUT_DURATION := 1.0
const PAUSE_FADE_IN_DURATION := 1.2
const PAUSE_FADE_OUT_DURATION := 0.8
const DIP_OUT_DURATION := 0.6
const SILENCE_DB := -40.0

# Alias heredado: antes había un único `player` (menú). Se mantiene apuntando
# al reproductor del menú para no romper accesos externos.
var player: AudioStreamPlayer
var menu_player: AudioStreamPlayer
var garage_player: AudioStreamPlayer
var results_player: AudioStreamPlayer
var menu_stream: AudioStream
var garage_stream: AudioStream
var results_stream: AudioStream
var current_context: String = "none"

var _menu_tween: Tween
var _garage_tween: Tween
var _results_tween: Tween


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_ensure_music_bus()
	menu_player = _make_player("MenuMusicPlayer")
	garage_player = _make_player("GarageMusicPlayer")
	results_player = _make_player("ResultsMusicPlayer")
	player = menu_player
	_load_streams()


func _exit_tree() -> void:
	_kill_all_tweens()
	for p in [menu_player, garage_player, results_player]:
		if p != null and is_instance_valid(p):
			p.stop()
			p.stream = null
	menu_stream = null
	garage_stream = null
	results_stream = null


func _make_player(node_name: String) -> AudioStreamPlayer:
	var p := AudioStreamPlayer.new()
	p.name = node_name
	p.bus = "Music"
	p.volume_db = SILENCE_DB
	p.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(p)
	return p


func _ensure_music_bus() -> void:
	var idx := -1
	for i in AudioServer.bus_count:
		if AudioServer.get_bus_name(i) == "Music":
			idx = i
			break
	if idx == -1:
		idx = AudioServer.bus_count
		AudioServer.add_bus(idx)
		AudioServer.set_bus_name(idx, "Music")
		AudioServer.set_bus_send(idx, "Master")


func _load_single_stream(path: String, loop: bool = true) -> AudioStream:
	var stream: AudioStream = null
	if ResourceLoader.exists(path):
		stream = load(path) as AudioStream
	if stream == null and FileAccess.file_exists(path):
		var bytes := FileAccess.get_file_as_bytes(path)
		if not bytes.is_empty():
			if path.to_lower().ends_with(".wav"):
				stream = AudioStreamWAV.load_from_buffer(bytes)
			elif path.to_lower().ends_with(".ogg"):
				stream = AudioStreamOggVorbis.load_from_buffer(bytes)
			else:
				var mp3 := AudioStreamMP3.new()
				mp3.data = bytes
				stream = mp3
	if loop:
		_apply_loop(stream)
	return stream


func _apply_loop(stream: AudioStream) -> void:
	if stream is AudioStreamMP3:
		(stream as AudioStreamMP3).loop = true
	elif stream is AudioStreamOggVorbis:
		(stream as AudioStreamOggVorbis).loop = true
	elif stream is AudioStreamWAV:
		var wav := stream as AudioStreamWAV
		if wav.loop_end <= wav.loop_begin:
			wav.loop_begin = 0
			wav.loop_end = roundi(wav.get_length() * wav.mix_rate)
		wav.loop_mode = AudioStreamWAV.LOOP_FORWARD


func _load_streams() -> void:
	if menu_stream == null:
		var playlist := AudioStreamPlaylist.new()
		playlist.loop = true
		playlist.shuffle = false
		playlist.fade_time = 0.0
		for path in MENU_MUSIC_PATHS:
			var track := _load_single_stream(path, false) as AudioStreamOggVorbis
			if track == null:
				push_warning("No se pudo cargar la pista de menú " + path)
				continue
			track.loop = false
			var index := playlist.stream_count
			playlist.stream_count += 1
			playlist.set_list_stream(index, track)
		if playlist.stream_count > 0:
			menu_stream = playlist
	if garage_stream == null:
		garage_stream = _load_single_stream(GARAGE_MUSIC_PATH)
	if results_stream == null:
		results_stream = menu_stream


func _kill_all_tweens() -> void:
	if _menu_tween != null and _menu_tween.is_valid():
		_menu_tween.kill()
	if _garage_tween != null and _garage_tween.is_valid():
		_garage_tween.kill()
	if _results_tween != null and _results_tween.is_valid():
		_results_tween.kill()


func _stop_immediate(p: AudioStreamPlayer) -> void:
	if p != null and is_instance_valid(p) and p.playing:
		p.stop()


func _play_immediate(p: AudioStreamPlayer, stream: AudioStream, volume_db: float) -> void:
	if p == null or not is_instance_valid(p) or stream == null:
		return
	# Corte + reinicio desde el inicio, sin fade in: volumen final directo.
	if p.playing:
		p.stop()
	p.stream = stream
	p.volume_db = volume_db
	p.play()


# Menú, garaje, servicio y resultados comparten la misma reproducción.
# Si la lista ya está sonando, solo cambia el contexto y se fija el volumen.
func _enter_menu_context(context: String) -> void:
	if menu_stream == null:
		_load_streams()
	if menu_stream == null or menu_player == null:
		return
	_kill_all_tweens()
	_stop_immediate(garage_player)
	_stop_immediate(results_player)
	current_context = context
	if menu_player.playing and menu_player.stream == menu_stream:
		menu_player.volume_db = DEFAULT_VOLUME_DB
	else:
		_play_immediate(menu_player, menu_stream, DEFAULT_VOLUME_DB)


func _fade_player(p: AudioStreamPlayer, target_db: float, duration: float, stop_after: bool, slot: String) -> void:
	# Sin uso: se conserva por compatibilidad. La norma actual es corte
	# inmediato + arranque a volumen final (sin fade in / sin crossfade).
	if p == null or not is_instance_valid(p):
		return
	if slot == "menu":
		if _menu_tween != null and _menu_tween.is_valid():
			_menu_tween.kill()
	elif slot == "garage":
		if _garage_tween != null and _garage_tween.is_valid():
			_garage_tween.kill()
	else:
		if _results_tween != null and _results_tween.is_valid():
			_results_tween.kill()
	var tw := create_tween()
	tw.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	tw.tween_property(p, "volume_db", target_db, maxf(duration, 0.05)).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	if stop_after:
		tw.tween_callback(func() -> void:
			if is_instance_valid(p):
				p.stop()
		)
	if slot == "menu":
		_menu_tween = tw
	elif slot == "garage":
		_garage_tween = tw
	else:
		_results_tween = tw


# Sin uso: se conserva por compatibilidad (antes dip entre resultados<->garaje).
func _dip_player(p: AudioStreamPlayer, target_db: float, slot: String) -> void:
	if p == null or not is_instance_valid(p):
		return
	if slot == "menu":
		if _menu_tween != null and _menu_tween.is_valid():
			_menu_tween.kill()
	elif slot == "garage":
		if _garage_tween != null and _garage_tween.is_valid():
			_garage_tween.kill()
	else:
		if _results_tween != null and _results_tween.is_valid():
			_results_tween.kill()
	var tw := create_tween()
	tw.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	tw.tween_property(p, "volume_db", SILENCE_DB, maxf(DIP_OUT_DURATION, 0.05)).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	tw.tween_property(p, "volume_db", target_db, maxf(CROSSFADE_DURATION, 0.05)).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	if slot == "menu":
		_menu_tween = tw
	elif slot == "garage":
		_garage_tween = tw
	else:
		_results_tween = tw


func play_menu_music() -> void:
	_enter_menu_context("menu")


func on_enter_menu_video() -> void:
	_kill_all_tweens()
	_stop_immediate(menu_player)
	_stop_immediate(garage_player)
	_stop_immediate(results_player)
	current_context = "menu_video"


func stop_menu_music() -> void:
	_kill_all_tweens()
	_stop_immediate(menu_player)
	if current_context == "menu":
		current_context = "none"


func on_enter_garage() -> void:
	_enter_menu_context("garage")


func on_enter_service() -> void:
	_enter_menu_context("service")


func on_enter_results() -> void:
	_enter_menu_context("results")


# Transición entre etapas (misma escena, cambio de geometría): el tema del
# menú SIGUE solo si ya sonaba (resultados -> garaje/servicio). Nunca arranca
# desde silencio aquí: si estaba en silencio seguimos en silencio para no
# meter la canción del menú en el tramo. Solo menú/garaje/servicio/resultados.
func on_begin_stage_transition() -> void:
	_kill_all_tweens()
	_stop_immediate(garage_player)
	_stop_immediate(results_player)
	if menu_player != null and is_instance_valid(menu_player):
		if menu_player.playing and menu_player.stream == menu_stream:
			menu_player.volume_db = DEFAULT_VOLUME_DB
			current_context = "transition"
			return
		_stop_immediate(menu_player)
	current_context = "transition"


func on_start_rally() -> void:
	# Al empezar el rally: corte inmediato, sin fade out arrastrado.
	_kill_all_tweens()
	_stop_immediate(menu_player)
	_stop_immediate(garage_player)
	_stop_immediate(results_player)
	current_context = "race"


func on_pause_opened() -> void:
	if garage_stream == null:
		_load_streams()
	if garage_stream == null or garage_player == null:
		return
	# Pausa: Ambient 1 siempre se reinicia desde 0, sin fade in,
	# aunque ya estuviera en pausa (re-pulsar pausa = reinicio).
	_kill_all_tweens()
	_stop_immediate(menu_player)
	_stop_immediate(results_player)
	current_context = "pause"
	_play_immediate(garage_player, garage_stream, GARAGE_VOLUME_DB)


func on_pause_closed() -> void:
	if current_context != "pause":
		return
	# Al reanudar: corte inmediato para que la próxima pausa reinicie.
	_kill_all_tweens()
	_stop_immediate(garage_player)
	current_context = "race"


func is_playing_menu_music() -> bool:
	return menu_player != null and menu_player.playing and menu_player.stream == menu_stream and (current_context == "menu" or current_context == "garage" or current_context == "service" or current_context == "results" or current_context == "transition")


func is_playing_garage_music() -> bool:
	# Garaje-reglajes y servicio usan el tema del menú; pausa usa Ambient 1.
	if current_context == "garage" or current_context == "service":
		return menu_player != null and menu_player.playing and menu_player.stream == menu_stream
	if current_context == "pause":
		return garage_player != null and garage_player.playing and garage_player.stream == garage_stream
	return false


func is_playing_results_music() -> bool:
	# Resultados-competición usa el tema del menú. Se acepta el stream
	# heredado por compatibilidad con partidas/tests antiguos.
	if current_context != "results":
		return false
	if menu_player != null and menu_player.playing and menu_player.stream == menu_stream:
		return true
	return results_player != null and results_player.playing and results_player.stream == results_stream
