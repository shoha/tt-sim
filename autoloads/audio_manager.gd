extends Node

## The one place the game plays a sound: `AudioManager.play(&"name")`.
##
## Every sound, its bus, gain, pitch jitter, cooldown and priority is declared once in
## tools/sfx_spec.py. tools/generate_sfx.py --install renders the files and writes
## assets/audio/sfx_manifest.json, which this autoload loads at startup; there is no
## per-sound method or table here. play() hands the request to a SoundRequestQueue, and
## _process() plays at most one sound per bus per frame, the highest-priority one, so a
## gesture that clicks, confirms and closes a dialog is heard once as the confirm.
##
## Buttons get their click automatically (_on_node_added) and panels play open and close
## from their base classes; a button that plays a sound of its own sets the `ui_silent`
## meta. AudioManager runs with PROCESS_MODE_ALWAYS and the last process priority: the
## pause menu's sounds play while the tree is paused, a sound already playing when the
## game pauses finishes instead of freezing, and every request of a frame is in before
## the flush. Bus volumes (the Settings sliders) are set here too, through set_bus_volume.
##
## A recorded shot (the authoring tools' sounds, StrokeSound) has several takes: the queue
## picks one per play, never the last one again, and this plays its stream.
##
## A loop (a manifest entry with "loop": true, the fire's roar) is not played here: it
## lasts as long as its source, so the node that owns the source plays it on positional
## players of its own on the entry's bus (FireSound), taking the stream from loop_stream().
## play() refuses one with a warning.

## Emitted when a requested sound actually starts, after coalescing and cooldowns.
signal sound_played(sound: StringName)
## Emitted for every play() call, before cooldowns and coalescing decide whether it is heard:
## what the game asked for, which is what call-site tests check.
signal sound_requested(sound: StringName)
## Emitted when the active generative ambient music mood changes (empty when stopped).
signal music_mood_changed(mood: StringName)
## Emitted when a procedural one-shot SFX (footstep, thunder, token reaction) starts playing.
signal procedural_sfx_played(sound: StringName)

# Audio bus names
const BUS_MASTER := "Master"
const BUS_MUSIC := "Music"
const BUS_SFX := "SFX"
const BUS_UI := "UI"

## Voices per bus. When all are busy the first is stolen.
const PLAYER_POOL_SIZE := 4
## Crossfading voices on BUS_MUSIC for smooth mood transitions.
const MUSIC_SLOTS := 2
## Base level (dB) of ambient music pads under SFX and voice chat.
const MUSIC_BASE_DB := -14.0
## Base level (dB) of sparse modal plucked accents layered on BUS_MUSIC.
const MUSIC_ACCENT_DB := -18.5
## Linear gain below which a music voice stops playback.
const MUSIC_SILENT_GAIN := 0.001
const MUSIC_DEFAULT_FADE_S := 2.0
const MUSIC_STOP_FADE_S := 1.5
const MUSIC_ACCENT_MIN_S := 4.0
const MUSIC_ACCENT_MAX_S := 8.0
## Linear gain rate per second when ducking on window focus loss / return.
const FOCUS_FADE_RATE := 4.0
## Procedural audio bank, loaded on demand so start-up boot graph stays untouched.
const PROCEDURAL_BANK_PATH := "res://utils/audio/procedural_sound_bank.gd"

## Runs the flush after every other node's _process, so one frame's requests coalesce.
const FLUSH_PROCESS_PRIORITY := 1000

## settings.cfg's [audio] key naming the taper its volume percentages were saved for. A file
## without it predates the squared taper: its percentages were linear gains.
const VOLUME_TAPER_KEY := "taper"
## The squared taper of slider_to_db (taper 1, the linear one, is the absent marker).
const VOLUME_TAPER := 2
## The [audio] keys holding the volume sliders' percentages, 0 to 100.
const VOLUME_KEYS: PackedStringArray = ["master", "music", "sfx", "ui"]

var _queue: SoundRequestQueue
## name -> AudioStream, for every manifest entry whose file exists.
var _streams: Dictionary = {}
## name -> Array of AudioStream (null where a file is missing), for a recorded shot with
## several takes; the queue says which take a request plays.
var _takes: Dictionary = {}
## Godot bus name -> Array of AudioStreamPlayer.
var _players: Dictionary = {}
## Lazy-loaded ProceduralSoundBank script (loaded on first music or procedural SFX call).
var _procedural_bank: GDScript = null
## Two crossfading BUS_MUSIC voices + one subtle modal accent voice on BUS_MUSIC.
var _music_players: Array[AudioStreamPlayer] = []
var _music_gains: PackedFloat32Array = PackedFloat32Array()
var _music_targets: PackedFloat32Array = PackedFloat32Array()
var _music_fade_rates: PackedFloat32Array = PackedFloat32Array()
var _music_started: Array[bool] = []
var _music_active_slot: int = 0
var _music_mood: StringName = &""
var _music_accent_player: AudioStreamPlayer = null
var _music_accent_timer: float = 0.0
var _music_accent_rng := RandomNumberGenerator.new()
## Slow organic breathing LFO phase (radians, ~12.5 s period) applied to active music pad gain.
var _music_breath_phase: float = 0.0
## Per-sound last play timestamp (s) for procedural SFX cooldowns.
var _procedural_cooldowns: Dictionary = {}
## Window focus state and smoothed duck multiplier (non-destructive; never mutates bus mute).
var _app_focused: bool = true
var _focus_gain: float = 1.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	process_priority = FLUSH_PROCESS_PRIORITY

	_queue = SoundRequestQueue.new(SoundRequestQueue.load_manifest())
	_load_streams()
	for bus in [BUS_UI, BUS_SFX]:
		var pool: Array[AudioStreamPlayer] = []
		for i in range(PLAYER_POOL_SIZE):
			var player := AudioStreamPlayer.new()
			player.bus = bus
			add_child(player)
			pool.append(player)
		_players[bus] = pool
	_setup_music_players()

	# Apply saved audio settings (bus volumes) on startup
	_load_audio_settings()

	# Auto-connect button sounds so every button gets its click or tick sound
	# automatically. To opt a button out, call button.set_meta("ui_silent", true).
	get_tree().node_added.connect(_on_node_added)


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		_app_focused = false
	elif what == NOTIFICATION_APPLICATION_FOCUS_IN or what == NOTIFICATION_WM_WINDOW_FOCUS_IN:
		_app_focused = true


func _process(delta: float) -> void:
	if _queue.has_pending():
		_play_requests(_queue.flush(_now_s()))
	advance_music(delta)


## Plays the named sound as the manifest declares it. `volume_offset_db` adds to the
## sound's own gain and `pitch_scale` multiplies its pitch, for sounds that follow a
## quantity (a drop's height, a drag's speed). Requests made in one frame coalesce: on
## each bus only the highest-priority one plays. A sound inside its cooldown is skipped,
## and an unknown name warns once and plays nothing.
func play(sound: StringName, volume_offset_db: float = 0.0, pitch_scale: float = 1.0) -> void:
	sound_requested.emit(sound)
	_queue.request(sound, _now_s(), volume_offset_db, pitch_scale)


## Every sound name the manifest declares, sorted; only those on `bus` when given. Read by tests:
## what the manifest registered.
func sound_names(bus: String = "") -> Array[StringName]:
	return _queue.names(bus)


## True when the manifest declares the sound.
func has_sound(sound: StringName) -> bool:
	return _queue.has_sound(sound)


## The manifest entry for a sound (bus, path, volume_db, pitch_jitter, cooldown_s,
## priority), or an empty Dictionary when unknown.
func sound_entry(sound: StringName) -> Dictionary:
	return _queue.entry(sound)


## Unknown names (and loops) play() has warned about since startup.
func warned_names() -> Array:
	return _queue.warned_names()


## The looping stream of a loop sound (see the header), or null for a one-shot, an unknown
## name or a missing file. Its manifest entry (sound_entry) gives the bus and the gain.
func loop_stream(sound: StringName) -> AudioStream:
	return _streams.get(sound) if _queue.is_loop(sound) else null


# ---------------------------------------------------------------------------
# Auto-connect button sounds
# ---------------------------------------------------------------------------


## Called when any node is added to the scene tree.
## Automatically connects press sounds to BaseButton descendants.
func _on_node_added(node: Node) -> void:
	if node is BaseButton:
		# Defer so the node is fully ready and any meta set during _ready() is applied
		var callable := _auto_connect_button.bind(node)
		if not node.ready.is_connected(callable):
			node.ready.connect(callable, CONNECT_ONE_SHOT)


func _auto_connect_button(button: BaseButton) -> void:
	if not is_instance_valid(button):
		return
	if button.has_meta("ui_silent"):
		return

	# CheckButtons / CheckBoxes tick instead of clicking. The tick listens to `pressed`,
	# which only the user's click emits, not `toggled`, which also fires when code sets
	# button_pressed (Settings loading saved values, Reset): those changes stay silent.
	if button is CheckButton or button is CheckBox:
		var tick := _on_toggle_sound.bind(button)
		if not button.pressed.is_connected(tick):
			button.pressed.connect(tick)
	else:
		if not button.pressed.is_connected(_on_button_pressed):
			button.pressed.connect(_on_button_pressed)

	# Set pointing-hand cursor on all buttons for clickability feedback
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND


func _on_button_pressed() -> void:
	play(&"click")


## Plays the tick for a toggle the user clicked, 2 dB louder when it turned on than when
## it turned off (`pressed` is emitted after the state flips).
func _on_toggle_sound(button: BaseButton) -> void:
	play(&"tick", 2.0 if button.button_pressed else 0.0)


# ---------------------------------------------------------------------------
# Playback
# ---------------------------------------------------------------------------


func _load_streams() -> void:
	for sound in _queue.names():
		var entry := _queue.entry(sound)
		var path := str(entry.get("path", ""))
		if ResourceLoader.exists(path):
			_streams[sound] = load(path)
		var takes: Array = entry.get("takes", [])
		if takes.size() > 1:
			var loaded: Array[AudioStream] = []
			for take_path in takes:
				loaded.append(load(take_path) if ResourceLoader.exists(take_path) else null)
			_takes[sound] = loaded


func _play_requests(requests: Array[Dictionary]) -> void:
	for req in requests:
		var sound: StringName = req["name"]
		var stream: AudioStream = _streams.get(sound)
		var takes: Array = _takes.get(sound, [])
		var take := int(req.get("take", 0))
		if take < takes.size() and takes[take] != null:
			stream = takes[take]
		var player := _get_available_player(str(req["bus"]))
		if stream == null or player == null:
			continue
		player.stream = stream
		player.volume_db = req["volume_db"]
		player.pitch_scale = req["pitch_scale"]
		player.play()
		sound_played.emit(sound)


func _get_available_player(bus: String) -> AudioStreamPlayer:
	var pool: Array = _players.get(bus, [])
	for player in pool:
		if not player.playing:
			return player
	# If all are busy, return the first one (it will interrupt)
	return pool[0] if pool.size() > 0 else null


func _now_s() -> float:
	return Time.get_ticks_msec() / 1000.0


# ---------------------------------------------------------------------------
# Bus volumes
# ---------------------------------------------------------------------------


## Load saved audio bus volumes from settings.cfg and apply them.
## Called once at startup so the game respects the user's previous volume choices. Every
## launch passes here before anything else reads the volumes, so this is where a file saved
## before the squared taper is migrated (load_migrated_settings).
func _load_audio_settings() -> void:
	var config := load_migrated_settings(Paths.SETTINGS_PATH)
	if config == null:
		return  # No saved settings — buses stay at default (100%)

	var buses := {
		BUS_MASTER: config.get_value("audio", "master", 100.0),
		BUS_MUSIC: config.get_value("audio", "music", 100.0),
		BUS_SFX: config.get_value("audio", "sfx", 100.0),
		BUS_UI: config.get_value("audio", "ui", 100.0),
	}

	for bus_name in buses:
		set_bus_volume(bus_name, buses[bus_name] / 100.0)


## The bus gain in dB for a volume slider position (0.0 to 1.0). The taper is squared:
## gain = position^2, so half way is -12 dB, a quarter is -24 dB, a tenth -40 dB and zero
## is silent. Loudness grows with roughly the 0.6 power of sound pressure (Stevens), so
## pressure ~ position^1.7 makes the slider track how loud it sounds; squared is the
## nearest simple curve. A linear taper put half way at only -6 dB, so the top half of
## the slider barely changed anything and the bottom tenth did everything.
static func slider_to_db(position: float) -> float:
	var p := clampf(position, 0.0, 1.0)
	return linear_to_db(p * p)


## The slider position (0.0 to 1.0) that slider_to_db maps to `db`.
static func db_to_slider(db: float) -> float:
	return clampf(sqrt(db_to_linear(db)), 0.0, 1.0)


## Loads the settings file at `path`, first migrating volumes saved for the linear taper
## (migrate_volume_taper) and writing the migration back, so it happens once. Returns null
## when there is no readable file: a fresh install has nothing to convert and gets no file
## here; SettingsMenu stamps the taper marker whenever it saves the volumes.
static func load_migrated_settings(path: String) -> ConfigFile:
	var config := ConfigFile.new()
	if config.load(path) != OK:
		return null
	if migrate_volume_taper(config):
		var err := config.save(path)
		if err != OK:
			push_warning("AudioManager: could not save the volume taper migration: %d" % err)
	return config


## Converts the volume percentages in `config` from the linear taper they were saved for to
## the squared one at the same loudness, and stamps audio/taper so it never runs twice. A
## linear percentage p played at gain p/100 and the squared taper plays q at (q/100)^2, so
## q = 100 sqrt(p/100): a saved 50% (-6 dB) becomes 70.7%. The value stays unrounded, so the
## gain is exact; the slider shows it to its 1% step. Only the volume keys present change.
## Returns true when it changed `config`, false for a config already stamped.
static func migrate_volume_taper(config: ConfigFile) -> bool:
	if int(config.get_value("audio", VOLUME_TAPER_KEY, 1)) >= VOLUME_TAPER:
		return false
	for key in VOLUME_KEYS:
		if not config.has_section_key("audio", key):
			continue
		var saved: Variant = config.get_value("audio", key)
		if saved is float or saved is int:
			var gain := clampf(float(saved) / 100.0, 0.0, 1.0)
			config.set_value("audio", key, sqrt(gain) * 100.0)
	config.set_value("audio", VOLUME_TAPER_KEY, VOLUME_TAPER)
	return true


## Sets a bus's volume from a slider position (0.0 to 1.0), through slider_to_db.
func set_bus_volume(bus_name: String, volume: float) -> void:
	var bus_idx = AudioServer.get_bus_index(bus_name)
	if bus_idx >= 0:
		AudioServer.set_bus_volume_db(bus_idx, slider_to_db(volume))


## A bus's volume as a slider position (0.0 to 1.0), the inverse of set_bus_volume.
func get_bus_volume(bus_name: String) -> float:
	var bus_idx = AudioServer.get_bus_index(bus_name)
	if bus_idx >= 0:
		return db_to_slider(AudioServer.get_bus_volume_db(bus_idx))
	return 1.0


## Mute/unmute a bus
func set_bus_mute(bus_name: String, muted: bool) -> void:
	var bus_idx = AudioServer.get_bus_index(bus_name)
	if bus_idx >= 0:
		AudioServer.set_bus_mute(bus_idx, muted)


## Check if a bus is muted
func is_bus_muted(bus_name: String) -> bool:
	var bus_idx = AudioServer.get_bus_index(bus_name)
	if bus_idx >= 0:
		return AudioServer.is_bus_mute(bus_idx)
	return false


# ---------------------------------------------------------------------------
# Generative Ambient Music (BUS_MUSIC) & Procedural SFX
# ---------------------------------------------------------------------------


## Starts or crossfades ambient tabletop music for `mood_key` (`day`, `dusk`, `night`, `storm`,
## or a full `music_*` id) strictly on `BUS_MUSIC`. Passing `&""` stops music cleanly.
## Returns true when playback is active or crossfading into the requested mood.
func play_music_mood(mood_key: StringName, fade_seconds: float = MUSIC_DEFAULT_FADE_S) -> bool:
	if mood_key == &"":
		stop_music(fade_seconds)
		return false
	var bank := _get_procedural_bank()
	if bank == null:
		return false
	var stream_id: StringName = bank.call(&"resolve_music_stream_id", mood_key)
	var canonical: StringName = bank.call(&"canonical_music_mood", mood_key)
	if stream_id == &"" or canonical == &"":
		push_warning("AudioManager: unknown music mood '%s'" % String(mood_key))
		return false
	if _music_mood == canonical and _music_targets[_music_active_slot] > 0.0:
		return true
	var stream: AudioStream = bank.call(&"get_stream", stream_id)
	if stream == null:
		return false
	var next_slot := 1 - _music_active_slot
	var old_slot := _music_active_slot
	_music_active_slot = next_slot
	_music_mood = canonical
	var rate := 1.0 / maxf(fade_seconds, 0.001)
	var incoming := _music_players[next_slot]
	# Assigning a new stream stops AudioStreamPlayer internally; reset _music_started so
	# _sync_music_voice() always restarts playback even when cutting over an active fading slot.
	if _music_started[next_slot]:
		incoming.stop()
		_music_started[next_slot] = false
	incoming.stream = stream
	_music_fade_rates[old_slot] = rate
	_music_targets[old_slot] = 0.0
	_music_fade_rates[next_slot] = rate
	_music_targets[next_slot] = 1.0
	if fade_seconds <= 0.0:
		_music_gains[old_slot] = 0.0
		_music_gains[next_slot] = 1.0
	else:
		_music_gains[next_slot] = 0.0
	_sync_music_voice(old_slot)
	_sync_music_voice(next_slot)
	_music_accent_timer = _music_accent_rng.randf_range(2.5, MUSIC_ACCENT_MIN_S)
	music_mood_changed.emit(_music_mood)
	return true


## Smoothly fades out active ambient music on `BUS_MUSIC` (`fade_seconds <= 0` stops at once).
func stop_music(fade_seconds: float = MUSIC_STOP_FADE_S) -> void:
	var rate := 1.0 / maxf(fade_seconds, 0.001)
	for slot in _music_players.size():
		_music_targets[slot] = 0.0
		_music_fade_rates[slot] = rate
		if fade_seconds <= 0.0:
			_music_gains[slot] = 0.0
		_sync_music_voice(slot)
	if _music_accent_player != null and _music_accent_player.playing:
		_music_accent_player.stop()
	if _music_mood != &"":
		_music_mood = &""
		music_mood_changed.emit(&"")


## Currently requested ambient music mood (`&"day"`, `&"dusk"`, `&"night"`, `&"storm"`, or `&""`).
func get_music_mood() -> StringName:
	return _music_mood


## True while ambient music is active or still fading out on `BUS_MUSIC`.
func is_music_playing() -> bool:
	if _music_mood != &"":
		return true
	for g in _music_gains:
		if g >= MUSIC_SILENT_GAIN:
			return true
	return false


## Crossfading `BUS_MUSIC` voice players (for tests verifying bus routing and zero leaks).
func music_players() -> Array[AudioStreamPlayer]:
	return _music_players


## Current linear crossfade gains (0..1) of the `BUS_MUSIC` voices.
func music_gains() -> PackedFloat32Array:
	return _music_gains


## Advances focus ducking, `BUS_MUSIC` crossfade envelopes, and sparse modal accents by `delta` s.
## Called from `_process(delta)` and directly by deterministic unit tests.
func advance_music(delta: float) -> void:
	var target_focus := 1.0 if _app_focused else 0.0
	if _focus_gain != target_focus:
		_focus_gain = move_toward(_focus_gain, target_focus, FOCUS_FADE_RATE * delta)
	_music_breath_phase = fposmod(_music_breath_phase + delta * 0.5, TAU)
	var active_gain := 0.0
	for slot in _music_players.size():
		var cur := _music_gains[slot]
		var dst := _music_targets[slot]
		if cur != dst:
			cur = move_toward(cur, dst, _music_fade_rates[slot] * delta)
			_music_gains[slot] = cur
		_sync_music_voice(slot)
		active_gain = maxf(active_gain, cur)
	_step_music_accent(delta, active_gain)


## Plays a procedurally synthesized one-shot SFX from `ProceduralSoundBank` on the pooled `BUS_SFX`
## voices without altering `sfx_manifest.json`. Respects `cooldown_s` and SFX/Master volume.
func play_procedural_sfx(
	sound_id: StringName, volume_db: float = 0.0, pitch_scale: float = 1.0, cooldown_s: float = 0.0
) -> bool:
	var now := _now_s()
	if cooldown_s > 0.0 and _procedural_cooldowns.has(sound_id):
		if now - float(_procedural_cooldowns[sound_id]) < cooldown_s:
			return false
	var bank := _get_procedural_bank()
	if bank == null:
		return false
	var stream: AudioStream = bank.call(&"get_stream", sound_id)
	if stream == null:
		return false
	var player := _get_available_player(BUS_SFX)
	if player == null:
		return false
	_procedural_cooldowns[sound_id] = now
	player.stream = stream
	player.volume_db = volume_db + linear_to_db(maxf(_focus_gain, MUSIC_SILENT_GAIN))
	player.pitch_scale = maxf(0.01, pitch_scale)
	if _focus_gain >= MUSIC_SILENT_GAIN:
		player.play()
	procedural_sfx_played.emit(sound_id)
	return true


## Clears procedural SFX cooldown timestamps (for clean test isolation between runs).
func clear_procedural_cooldowns() -> void:
	_procedural_cooldowns.clear()


## True while the application window holds focus.
func is_app_focused() -> bool:
	return _app_focused


## Current smoothed focus duck multiplier (1.0 focused, 0.0 unfocused).
func focus_gain() -> float:
	return _focus_gain


func _setup_music_players() -> void:
	_music_accent_rng.seed = 424242
	_music_players.clear()
	_music_gains.resize(MUSIC_SLOTS)
	_music_targets.resize(MUSIC_SLOTS)
	_music_fade_rates.resize(MUSIC_SLOTS)
	_music_started.clear()
	for slot in MUSIC_SLOTS:
		var player := AudioStreamPlayer.new()
		player.name = "MusicVoice%d" % slot
		player.bus = BUS_MUSIC
		add_child(player)
		_music_players.append(player)
		_music_gains[slot] = 0.0
		_music_targets[slot] = 0.0
		_music_fade_rates[slot] = 1.0
		_music_started.append(false)
	_music_accent_player = AudioStreamPlayer.new()
	_music_accent_player.name = "MusicAccent"
	_music_accent_player.bus = BUS_MUSIC
	add_child(_music_accent_player)


func _sync_music_voice(slot: int) -> void:
	if slot < 0 or slot >= _music_players.size():
		return
	var player := _music_players[slot]
	var effective := _music_gains[slot] * _focus_gain
	var breath_db := 1.2 * sin(_music_breath_phase)
	player.volume_db = MUSIC_BASE_DB + breath_db + linear_to_db(maxf(effective, MUSIC_SILENT_GAIN))
	var audible := effective >= MUSIC_SILENT_GAIN and player.stream != null
	if audible and not _music_started[slot] and is_inside_tree():
		player.play()
		_music_started[slot] = true
	elif not audible and _music_started[slot]:
		player.stop()
		_music_started[slot] = false


func _step_music_accent(delta: float, active_gain: float) -> void:
	if _music_mood == &"" or active_gain < 0.35 or _focus_gain < 0.5:
		return
	if is_bus_muted(BUS_MUSIC) or get_bus_volume(BUS_MUSIC) <= 0.001:
		return
	_music_accent_timer -= delta
	if _music_accent_timer > 0.0:
		return
	_music_accent_timer = _music_accent_rng.randf_range(MUSIC_ACCENT_MIN_S, MUSIC_ACCENT_MAX_S)
	var bank := _get_procedural_bank()
	if bank == null or _music_accent_player == null:
		return
	var stream: AudioStream = bank.call(&"get_stream", &"music_pluck")
	if stream == null:
		return
	var scale: PackedFloat32Array = bank.call(&"music_scale_ratios", _music_mood)
	if scale.is_empty():
		return
	var pick := _music_accent_rng.randi_range(0, scale.size() - 1)
	var ratio := scale[pick]
	_music_accent_player.stream = stream
	_music_accent_player.pitch_scale = maxf(0.25, ratio)
	_music_accent_player.volume_db = (
		MUSIC_ACCENT_DB
		+ linear_to_db(maxf(active_gain * _focus_gain, MUSIC_SILENT_GAIN))
		+ _music_accent_rng.randf_range(-3.0, 1.0)
	)
	if is_inside_tree():
		_music_accent_player.play()


func _get_procedural_bank() -> GDScript:
	if _procedural_bank == null:
		_procedural_bank = load(PROCEDURAL_BANK_PATH) as GDScript
	return _procedural_bank
