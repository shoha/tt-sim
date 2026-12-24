class_name AmbienceDirector
extends Node3D

## Map-driven environmental soundscape director: reads live Wind, WeatherSettings, WaterField /
## BallisticWaterfall positions, painted mood / time-of-day / enclosed state, and active camera
## (`OrbitView`, `PerspectiveOrbitView`, `EyeView`) strictly read-only to drive:
## - Smoothly crossfaded global environmental beds (wind, rain, storm, forest, night, cave, hearth)
## - Distant storm thunder one-shots
## - Up to MAX_WATER_ANCHORS (4) nearest spatial AudioStreamPlayer3D river & waterfall voices
## - EyeView surface-aware walking footsteps (grass, stone, wood, shallow water)
## - Token combat & emote SFX (`damage01`, `down01`, `emote01` on BoardTokenAnimationTree)
## - Automatic ambient music mood routing through `AudioManager.play_music_mood()` on BUS_MUSIC
##
## Pure mix/spatial/surface logic lives in `AmbienceMix` (`utils/audio/ambience_mix.gd`). All
## streams come from `ProceduralSoundBank` (zero checked-in binary audio assets), and every child
## player and signal connection is torn down deterministically on `clear()` / `_exit_tree()`.

const NODE_NAME := "AmbienceDirector"
const MAX_WATER_ANCHORS := AmbienceMix.MAX_WATER_ANCHORS
const SILENT_GAIN := AmbienceMix.SILENT_GAIN
const AUTHORING_GAIN_SCALE := AmbienceMix.AUTHORING_GAIN_SCALE

const BED_IDS: Array[StringName] = [
	ProceduralSoundBank.ENV_WIND,
	ProceduralSoundBank.ENV_RAIN,
	ProceduralSoundBank.ENV_STORM,
	ProceduralSoundBank.ENV_FOREST_DAY,
	ProceduralSoundBank.ENV_NIGHT,
	ProceduralSoundBank.ENV_CAVE,
	ProceduralSoundBank.ENV_HEARTH,
]

## Base gain (dB) per environmental bed so the mix sits warmly behind SFX and table voice chat.
const BED_BASE_DB: Dictionary = {
	ProceduralSoundBank.ENV_WIND: -16.0,
	ProceduralSoundBank.ENV_RAIN: -14.5,
	ProceduralSoundBank.ENV_STORM: -13.5,
	ProceduralSoundBank.ENV_FOREST_DAY: -19.0,
	ProceduralSoundBank.ENV_NIGHT: -20.0,
	ProceduralSoundBank.ENV_CAVE: -17.5,
	ProceduralSoundBank.ENV_HEARTH: -17.0,
}

const WATER_RIVER_BASE_DB := -14.0
const WATER_FALL_BASE_DB := -11.0
const THUNDER_BASE_DB := -8.0
const FOOTSTEP_BASE_DB := -15.0
const TOKEN_SFX_BASE_DB := -8.5

const BED_FADE_RATE := 0.85
const WATER_FADE_RATE := 1.15
const WATER_REPICK_SHARE := 0.12
const WATER_PANNING := 0.65

const WALK_STRIDE_M := 1.45
const RUN_STRIDE_M := 1.15
const STEP_TELEPORT_M := 2.5
const FOOTSTEP_COOLDOWN_S := 0.18
const TOKEN_SFX_COOLDOWN_S := 0.08
const THUNDER_MIN_S := 9.0
const THUNDER_MAX_S := 20.0
const BIRD_ACCENT_MIN_S := 4.5
const BIRD_ACCENT_MAX_S := 11.0
const DRIP_ACCENT_MIN_S := 3.5
const DRIP_ACCENT_MAX_S := 9.5
const BIRD_BASE_DB := -17.5
const DRIP_BASE_DB := -16.5

## True when this director drives `AudioManager.play_music_mood()` automatically (Play mode).
var drive_music: bool = true

var _game_map: GameMap = null
var _environment: LevelEnvironmentManager = null
var _map_root: Node3D = null
var _level_data: LevelData = null
var _document: MapDocument = null
var _water_field: WaterField = null

var _weather: Dictionary = WeatherSettings.default().to_dict()
var _look: Dictionary = {}
var _preset: String = ""
var _mood: String = RenderStyle.DEFAULT_MOOD
var _elevation_deg: float = 45.0
var _time_of_day: float = DefaultSun.DEFAULT_TIME_OF_DAY
var _authoring: bool = false

## Environmental bed players (StringName -> AudioStreamPlayer), created lazily and freed on clear.
var _bed_players: Dictionary = {}
var _bed_gains: Dictionary = {}
var _bed_targets: Dictionary = {}
var _bed_started: Dictionary = {}
var _last_mix: Dictionary = {}

## Spatial 3D water & waterfall anchor pool (up to MAX_WATER_ANCHORS AudioStreamPlayer3D).
var _water_candidates: Array[Dictionary] = []
var _water_players: Array[AudioStreamPlayer3D] = []
var _water_ids: Array[String] = []
var _water_kinds: Array[StringName] = []
var _water_gains := PackedFloat32Array()
var _water_targets := PackedFloat32Array()
var _water_next: Array[Dictionary] = []
var _water_started: Array[bool] = []
var _water_dirty: bool = false
var _water_check_timer: float = 0.0
var _last_water_body_count: int = -1
var _last_elevated_rev: int = -1
var _view_eye := Vector3.INF
var _view_size := 0.0

## Thunder & biome accent schedulers, EyeView footsteps, and token animation tree subscriptions.
var _thunder_timer: float = 6.0
var _bird_timer: float = 3.5
var _drip_timer: float = 3.0
var _rng := RandomNumberGenerator.new()
var _step_accum_m: float = 0.0
var _step_has_prev: bool = false
var _step_prev_foot := Vector2.ZERO
var _step_left: bool = false
var _hooked_trees: Dictionary = {}
var _tree_signal_connected: bool = false
var _owns_music: bool = false
var _active_music_mood: StringName = &""
## Optional explicit music mood override from Director's Cut Scene Beats (`&""` = auto from map,
## `&"none"` = silence, or `&"day"`/`&"dusk"`/`&"night"`/`&"storm"`).
var _music_mood_override: StringName = &""


func _init() -> void:
	name = NODE_NAME
	_rng.seed = 314159
	set_process(false)


func _exit_tree() -> void:
	clear()


## Creates or reuses an AmbienceDirector under `game_map.world_viewport` (sharing its 3D audio
## listener) and binds it to the loaded map.
static func attach(
	game_map: GameMap,
	environment: LevelEnvironmentManager,
	map_root: Node3D = null,
	level_data: LevelData = null,
	document: MapDocument = null
) -> AmbienceDirector:
	if game_map == null or not is_instance_valid(game_map) or game_map.world_viewport == null:
		return null
	var director := of(game_map)
	if director == null:
		director = AmbienceDirector.new()
		director.name = NODE_NAME
		game_map.world_viewport.add_child(director)
	director.setup(game_map, environment, map_root, level_data, document)
	return director


## Returns the active AmbienceDirector attached to `game_map`, or null.
static func of(game_map: GameMap) -> AmbienceDirector:
	if game_map == null or not is_instance_valid(game_map):
		return null
	if not is_instance_valid(game_map.world_viewport):
		return null
	var existing := game_map.world_viewport.get_node_or_null(NodePath(NODE_NAME))
	return existing as AmbienceDirector if is_instance_valid(existing) else null


## Stops and frees the AmbienceDirector attached to `game_map` cleanly (zero leaked players).
static func detach(game_map: GameMap) -> void:
	var director := of(game_map)
	if director != null:
		director.clear()
		var parent := director.get_parent()
		if parent != null:
			parent.remove_child(director)
		director.queue_free()


## Pure model forwarding helpers (implemented in AmbienceMix).
static func compute_mix_targets(state: Dictionary) -> Dictionary:
	return AmbienceMix.compute_mix_targets(state)


static func collect_water_anchors(
	doc: MapDocument, map_root: Node3D, water_field: WaterField = null
) -> Array[Dictionary]:
	return AmbienceMix.collect_water_anchors(doc, map_root, water_field)


static func pick_water_anchors(
	candidates: Array[Dictionary],
	camera_mode: StringName,
	eye_pos: Vector3,
	forward_axis: Vector3,
	view_m: float,
	pivot_pos: Vector3
) -> Array[Dictionary]:
	return AmbienceMix.pick_water_anchors(
		candidates, camera_mode, eye_pos, forward_axis, view_m, pivot_pos
	)


static func classify_surface_sound(
	surface_id: String, in_water: bool = false, on_wood: bool = false, on_stone: bool = false
) -> StringName:
	return AmbienceMix.classify_surface_sound(surface_id, in_water, on_wood, on_stone)


static func sample_footstep_surface(
	foot_xz: Vector2,
	foot_y: float,
	doc: MapDocument,
	water_field: WaterField = null,
	space: PhysicsDirectSpaceState3D = null
) -> StringName:
	return AmbienceMix.sample_footstep_surface(foot_xz, foot_y, doc, water_field, space)


static func sfx_for_token_state(state_name: StringName) -> StringName:
	return AmbienceMix.sfx_for_token_state(state_name)


## Binds this director to a loaded map, environment manager, and optional MapDocument.
func setup(
	game_map: GameMap,
	environment: LevelEnvironmentManager,
	map_root: Node3D = null,
	level_data: LevelData = null,
	document: MapDocument = null
) -> void:
	clear()
	_game_map = game_map
	_environment = environment
	_map_root = map_root
	_level_data = level_data
	_document = document
	_authoring = game_map != null and game_map.authoring_mode
	drive_music = not _authoring

	if level_data != null:
		_preset = level_data.environment_preset
		_look = level_data.look.duplicate(true)
		_weather = MapOffer.of_look(_look).weather(level_data.weather.to_dict())
		if level_data.visual_settings != null and level_data.visual_settings.sun != null:
			_elevation_deg = level_data.visual_settings.sun.elevation_degrees
			_time_of_day = level_data.visual_settings.sun.time_of_day

	if _environment != null:
		if not _environment.painted_look_changed.is_connected(_on_painted_look_changed):
			_environment.painted_look_changed.connect(_on_painted_look_changed)
		var pstate := _environment.painted_state()
		if not pstate.is_empty():
			_mood = str(pstate.get("mood", _mood))
			_elevation_deg = float(pstate.get("elevation", _elevation_deg))
		else:
			var resolved := _environment.get_render_style()
			_mood = str(resolved.get("mood", _mood))
			_elevation_deg = _environment.current_sun_elevation()
	else:
		var resolved := RenderStyle.resolve(_look, _preset)
		_mood = str(resolved.get("mood", RenderStyle.DEFAULT_MOOD))

	if _game_map != null:
		var cam_ctrl := _game_map.get_camera_controller()
		if cam_ctrl != null and not cam_ctrl.view_mode_changed.is_connected(_on_view_mode_changed):
			cam_ctrl.view_mode_changed.connect(_on_view_mode_changed)
		if not _authoring:
			_hook_existing_token_trees()

	for bed_id in BED_IDS:
		_bed_gains[bed_id] = 0.0
		_bed_targets[bed_id] = 0.0
		_bed_started[bed_id] = false

	refresh_water_anchors()
	_refresh_targets()
	set_process(true)


## Updates live weather and look parameters (called by GameMap.apply_weather_overrides).
func apply_weather(weather_dict: Dictionary, look: Variant = null) -> void:
	if look is Dictionary:
		_look = (look as Dictionary).duplicate(true)
	_weather = MapOffer.of_look(_look).weather(weather_dict)
	if _environment != null:
		var resolved := _environment.get_render_style()
		_mood = str(resolved.get("mood", _mood))
		_elevation_deg = _environment.current_sun_elevation()
	else:
		var resolved := RenderStyle.resolve(_look, _preset)
		_mood = str(resolved.get("mood", RenderStyle.DEFAULT_MOOD))
	_refresh_targets()


## Attaches or replaces the MapDocument reference and rebuilds spatial water/waterfall anchors.
func set_map_document(doc: MapDocument) -> void:
	_document = doc
	refresh_water_anchors()
	_refresh_targets()


## Attaches a live `WaterField` so steep falls and flowing channels feed spatial anchors & wading.
## Re-passing the same field marks anchors dirty for the throttled refresh rather than rescanning
## synchronously during rapid authoring strokes.
func set_water_field(field: WaterField) -> void:
	if _water_field == field:
		mark_water_dirty()
		return
	_water_field = field
	refresh_water_anchors()


## Returns the currently attached live `WaterField`, or null.
func get_water_field() -> WaterField:
	return _water_field


## Marks water anchors stale so the next tick refreshes them (used on live authoring edits).
func mark_water_dirty() -> void:
	_water_dirty = true


## Rebuilds spatial water & waterfall anchor candidates from live WaterField, BallisticWaterfall,
## MapDocument.water_bodies, and WaterZone nodes.
func refresh_water_anchors() -> void:
	_water_dirty = false
	_water_candidates = AmbienceMix.collect_water_anchors(_document, _map_root, _water_field)
	_last_water_body_count = _document.water_bodies.size() if _document != null else 0
	_last_elevated_rev = MapWaterIO.elevated_revision(_document) if _document != null else 0
	_repick_water_anchors(_camera_view())


## Stops and frees every child player, disconnects every signal, and stops owned music cleanly.
func clear() -> void:
	set_process(false)
	if _environment != null and is_instance_valid(_environment):
		if _environment.painted_look_changed.is_connected(_on_painted_look_changed):
			_environment.painted_look_changed.disconnect(_on_painted_look_changed)
	if _game_map != null and is_instance_valid(_game_map):
		var cam_ctrl := _game_map.get_camera_controller()
		if cam_ctrl != null and is_instance_valid(cam_ctrl):
			if cam_ctrl.view_mode_changed.is_connected(_on_view_mode_changed):
				cam_ctrl.view_mode_changed.disconnect(_on_view_mode_changed)
	_unhook_all_token_trees()
	_free_bed_players()
	_free_water_players()
	_water_candidates.clear()
	_last_mix.clear()
	_step_accum_m = 0.0
	_step_has_prev = false
	var was_owned := _owns_music
	_owns_music = false
	_active_music_mood = &""
	_music_mood_override = &""
	if AudioManager != null and was_owned:
		AudioManager.stop_music(AudioManager.MUSIC_STOP_FADE_S)
	_game_map = null
	_environment = null
	_map_root = null
	_level_data = null
	_document = null
	_water_field = null


func _process(delta: float) -> void:
	advance(delta)


## Advances mix targets, bed/water fades, thunder rolls, and EyeView footsteps by `delta` seconds.
func advance(delta: float) -> void:
	if _authoring and _document != null:
		_water_check_timer += delta
		if _water_check_timer >= 1.0:
			_water_check_timer = 0.0
			var body_count := _document.water_bodies.size()
			var elev_rev := MapWaterIO.elevated_revision(_document)
			if (
				_water_dirty
				or body_count != _last_water_body_count
				or elev_rev != _last_elevated_rev
			):
				refresh_water_anchors()
	elif _water_dirty:
		refresh_water_anchors()

	var view := _camera_view()
	_refresh_targets(view)
	_step_beds(delta)

	if not _water_candidates.is_empty() or not _water_players.is_empty():
		if _view_moved_for_water(view):
			_repick_water_anchors(view)
		_step_water_players(delta)

	_step_thunder(delta)
	_step_ambient_accents(delta)
	_step_eye_footsteps()


## Handles a token animation state event and routes its SFX through `AudioManager`.
func on_token_state_requested(state_name: StringName) -> StringName:
	var sfx_id := AmbienceMix.sfx_for_token_state(state_name)
	if sfx_id == &"" or AudioManager == null:
		return &""
	var pitch := _rng.randf_range(0.94, 1.06)
	var played := AudioManager.play_procedural_sfx(
		sfx_id, TOKEN_SFX_BASE_DB, pitch, TOKEN_SFX_COOLDOWN_S
	)
	return sfx_id if played else &""


## Feeds an EyeView foot position into the stride accumulator; triggers and returns the played
## surface-aware footstep SFX ID whenever a stride completes, else `&""`.
func step_footsteps(foot_xz: Vector2, foot_y: float, running: bool = false) -> StringName:
	if not _step_has_prev:
		_step_prev_foot = foot_xz
		_step_has_prev = true
		return &""
	var dist := _step_prev_foot.distance_to(foot_xz)
	_step_prev_foot = foot_xz
	if dist > STEP_TELEPORT_M:
		_step_accum_m = 0.0
		return &""
	if dist < 0.001:
		return &""
	_step_accum_m += dist
	var stride := RUN_STRIDE_M if running else WALK_STRIDE_M
	if _step_accum_m < stride:
		return &""
	_step_accum_m = fmod(_step_accum_m, stride)
	var space: PhysicsDirectSpaceState3D = null
	if (
		_game_map != null
		and is_instance_valid(_game_map)
		and is_instance_valid(_game_map.world_viewport)
		and _game_map.world_viewport.find_world_3d() != null
	):
		space = _game_map.world_viewport.find_world_3d().direct_space_state
	var sound_id := AmbienceMix.sample_footstep_surface(
		foot_xz, foot_y, _document, _water_field, space
	)
	_step_left = not _step_left
	var pitch := (0.98 if _step_left else 1.02) * _rng.randf_range(0.94, 1.06)
	var gain_db := FOOTSTEP_BASE_DB + (1.5 if running else 0.0)
	if AudioManager != null:
		AudioManager.play_procedural_sfx(sound_id, gain_db, pitch, FOOTSTEP_COOLDOWN_S)
	return sound_id


func bed_gains() -> Dictionary:
	return _bed_gains.duplicate()


func bed_targets() -> Dictionary:
	return _bed_targets.duplicate()


func active_bed_count() -> int:
	return _bed_players.size()


func water_players() -> Array[AudioStreamPlayer3D]:
	return _water_players


func water_anchor_count() -> int:
	return _water_candidates.size()


func last_mix_targets() -> Dictionary:
	return _last_mix.duplicate(true)


func current_music_mood() -> StringName:
	return _active_music_mood


## Locks ambient music to an explicit mood override (`&""` returns to automatic map-driven mood,
## `&"none"` silences music, or `&"day"`/`&"dusk"`/`&"night"`/`&"storm"`). Used by Scene Beats.
func set_music_mood_override(mood: StringName) -> void:
	_music_mood_override = mood
	_refresh_targets()


func get_music_mood_override() -> StringName:
	return _music_mood_override


# ============================================================================
# Internals: Targets, Beds, Spatial Water Pool, Thunder, Token Hooks
# ============================================================================


func _on_painted_look_changed(state: Dictionary) -> void:
	if not state.is_empty():
		_mood = str(state.get("mood", _mood))
		_elevation_deg = float(state.get("elevation", _elevation_deg))
	elif _environment != null:
		var resolved := _environment.get_render_style()
		_mood = str(resolved.get("mood", RenderStyle.DEFAULT_MOOD))
		_elevation_deg = _environment.current_sun_elevation()
	_refresh_targets()


func _on_view_mode_changed(_mode: ViewMode) -> void:
	_step_accum_m = 0.0
	_step_has_prev = false
	_repick_water_anchors(_camera_view())
	_refresh_targets()


func _refresh_targets(view: Dictionary = {}) -> void:
	var v := view if not view.is_empty() else _camera_view()
	var listener_pos: Vector3 = v.get("eye", Vector3.ZERO)
	var wind_speed := 1.5
	if Wind != null:
		wind_speed = maxf(Wind.state.speed, Wind.wind_at(listener_pos).length())
	# Re-read live preset, look, mood, elevation, and time of day so live environment edits
	# (including preset swaps that keep the same painted mood) take effect immediately.
	if _environment != null and is_instance_valid(_environment):
		var env_live := is_instance_valid(_environment.get_world_environment())
		if env_live:
			_preset = _environment.current_preset()
			_look = _environment.current_look()
			_elevation_deg = _environment.current_sun_elevation()
			_time_of_day = _environment.current_time_of_day()
		elif _level_data != null:
			_preset = _level_data.environment_preset
			_look = _level_data.look.duplicate(true)
			if _level_data.visual_settings != null and _level_data.visual_settings.sun != null:
				_elevation_deg = _level_data.visual_settings.sun.elevation_degrees
				_time_of_day = _level_data.visual_settings.sun.time_of_day
		else:
			var env_preset := _environment.current_preset()
			if not env_preset.is_empty():
				_preset = env_preset
			var env_look := _environment.current_look()
			if not env_look.is_empty():
				_look = env_look
			_elevation_deg = _environment.current_sun_elevation()
			_time_of_day = _environment.current_time_of_day()
		var resolved := RenderStyle.resolve(_look, _preset)
		_mood = str(resolved.get("mood", _mood))
	elif _level_data != null:
		_preset = _level_data.environment_preset
		_look = _level_data.look.duplicate(true)
		var resolved := RenderStyle.resolve(_look, _preset)
		_mood = str(resolved.get("mood", _mood))
		if _level_data.visual_settings != null and _level_data.visual_settings.sun != null:
			_elevation_deg = _level_data.visual_settings.sun.elevation_degrees
			_time_of_day = _level_data.visual_settings.sun.time_of_day
	var time_of_day := _time_of_day
	var near_cave := 0.0
	if _document != null and not _document.caves.is_empty():
		var probe_pos: Vector3 = (
			listener_pos if v.get("mode", &"orbit") == &"eye" else v.get("pivot", listener_pos)
		)
		near_cave = AmbienceMix.near_cave_factor(_document, Vector2(probe_pos.x, probe_pos.z))
	var snapshot := {
		"mood": _mood,
		"preset": _preset,
		"is_enclosed":
		RenderStyle.is_enclosed_look(_look) or (_document != null and _document.rooms != null),
		"elevation_deg": _elevation_deg,
		"time_of_day": time_of_day,
		"rain_intensity": float(_weather.get("rain_intensity", 0.0)),
		"snow_intensity": float(_weather.get("snow_intensity", 0.0)),
		"fog_intensity": float(_weather.get("fog_intensity", 0.0)),
		"wind_intensity": float(_weather.get("wind_intensity", 0.0)),
		"wind_speed_mps": wind_speed,
		"has_caves": _document != null and not _document.caves.is_empty(),
		"near_cave_factor": near_cave,
		"has_hearth": AmbienceMix.doc_has_hearth(_document),
		"camera_mode": v.get("mode", &"orbit"),
		"camera_distance": float(v.get("view_m", 14.0)),
		"authoring": _authoring,
	}
	_last_mix = AmbienceMix.compute_mix_targets(snapshot)
	var beds: Dictionary = _last_mix["beds"]
	for bed_id in BED_IDS:
		_bed_targets[bed_id] = float(beds.get(bed_id, 0.0))
	if drive_music and AudioManager != null:
		var wanted_mood: StringName = _last_mix["music_mood"]
		if _music_mood_override == &"none":
			wanted_mood = &""
		elif _music_mood_override != &"":
			wanted_mood = _music_mood_override
		if wanted_mood != _active_music_mood:
			_active_music_mood = wanted_mood
			if wanted_mood == &"":
				AudioManager.stop_music(AudioManager.MUSIC_STOP_FADE_S)
				_owns_music = false
			else:
				_owns_music = AudioManager.play_music_mood(
					wanted_mood, AudioManager.MUSIC_DEFAULT_FADE_S
				)


func _step_beds(delta: float) -> void:
	var focus := AudioManager.focus_gain() if AudioManager != null else 1.0
	var wind_pitch := float(_last_mix.get("wind_pitch", 1.0))
	for bed_id in BED_IDS:
		var cur := float(_bed_gains.get(bed_id, 0.0))
		var dst := float(_bed_targets.get(bed_id, 0.0))
		if cur != dst:
			cur = move_toward(cur, dst, BED_FADE_RATE * delta)
			_bed_gains[bed_id] = cur
		var eff := cur * focus
		if eff >= SILENT_GAIN:
			var player := _ensure_bed_player(bed_id)
			if player == null:
				continue
			var base_db := float(BED_BASE_DB.get(bed_id, -16.0))
			player.volume_db = base_db + linear_to_db(maxf(eff, SILENT_GAIN))
			if bed_id == ProceduralSoundBank.ENV_WIND:
				player.pitch_scale = wind_pitch
			if not bool(_bed_started.get(bed_id, false)) and player.is_inside_tree():
				var length := player.stream.get_length() if player.stream != null else 0.0
				player.play(_rng.randf() * length if length > 0.0 else 0.0)
				_bed_started[bed_id] = true
		elif _bed_players.has(bed_id):
			var player := _bed_players[bed_id] as AudioStreamPlayer
			if bool(_bed_started.get(bed_id, false)):
				player.stop()
				_bed_started[bed_id] = false
			if dst <= 0.0 and cur <= 0.0:
				player.free()
				_bed_players.erase(bed_id)


func _ensure_bed_player(bed_id: StringName) -> AudioStreamPlayer:
	if _bed_players.has(bed_id):
		return _bed_players[bed_id] as AudioStreamPlayer
	var stream := ProceduralSoundBank.get_stream(bed_id)
	if stream == null:
		return null
	var player := AudioStreamPlayer.new()
	player.name = "Bed_%s" % String(bed_id)
	player.stream = stream
	player.bus = AudioManager.BUS_SFX
	add_child(player)
	_bed_players[bed_id] = player
	_bed_started[bed_id] = false
	return player


func _free_bed_players() -> void:
	for bed_id in _bed_players.keys():
		var player: AudioStreamPlayer = _bed_players[bed_id]
		if is_instance_valid(player):
			player.free()
	_bed_players.clear()
	_bed_gains.clear()
	_bed_targets.clear()
	_bed_started.clear()


func _step_thunder(delta: float) -> void:
	if not bool(_last_mix.get("thunder_active", false)) or AudioManager == null:
		return
	var intensity := clampf(float(_last_mix.get("thunder_intensity", 0.0)), 0.0, 1.0)
	_thunder_timer -= delta
	if _thunder_timer > 0.0:
		return
	var span := lerpf(THUNDER_MAX_S, THUNDER_MIN_S, intensity)
	_thunder_timer = _rng.randf_range(span * 0.7, span * 1.3)
	var vol_db := THUNDER_BASE_DB + lerpf(-5.0, 1.5, intensity) - (4.0 if _authoring else 0.0)
	AudioManager.play_procedural_sfx(
		ProceduralSoundBank.SFX_THUNDER, vol_db, _rng.randf_range(0.84, 1.06), 3.0
	)


func _step_ambient_accents(delta: float) -> void:
	if AudioManager == null or AudioManager.focus_gain() < 0.5:
		return
	var forest_gain := float(_bed_gains.get(ProceduralSoundBank.ENV_FOREST_DAY, 0.0))
	if forest_gain >= 0.20:
		_bird_timer -= delta
		if _bird_timer <= 0.0:
			_bird_timer = _rng.randf_range(BIRD_ACCENT_MIN_S, BIRD_ACCENT_MAX_S)
			var vol_db := BIRD_BASE_DB + linear_to_db(forest_gain) - (4.0 if _authoring else 0.0)
			AudioManager.play_procedural_sfx(
				ProceduralSoundBank.SFX_BIRD_CHIRP, vol_db, _rng.randf_range(0.86, 1.18), 2.0
			)
	var cave_gain := float(_bed_gains.get(ProceduralSoundBank.ENV_CAVE, 0.0))
	if cave_gain >= 0.20:
		_drip_timer -= delta
		if _drip_timer <= 0.0:
			_drip_timer = _rng.randf_range(DRIP_ACCENT_MIN_S, DRIP_ACCENT_MAX_S)
			var vol_db := DRIP_BASE_DB + linear_to_db(cave_gain) - (4.0 if _authoring else 0.0)
			AudioManager.play_procedural_sfx(
				ProceduralSoundBank.SFX_CAVE_DRIP, vol_db, _rng.randf_range(0.82, 1.24), 1.5
			)


func _step_eye_footsteps() -> void:
	if _game_map == null or not is_instance_valid(_game_map) or _authoring:
		return
	var cam_ctrl := _game_map.get_camera_controller()
	if cam_ctrl == null or cam_ctrl.view_mode() != cam_ctrl.eye:
		_step_has_prev = false
		_step_accum_m = 0.0
		return
	var eye := cam_ctrl.eye
	if eye.is_view_gliding() or eye.is_leaving() or eye.is_panning() or eye.get(&"_glide") != null:
		_step_has_prev = false
		_step_accum_m = 0.0
		return
	step_footsteps(eye.foot(), float(eye.get(&"_foot_y")), bool(eye.get(&"_running")))


func _camera_view() -> Dictionary:
	var fallback := {
		"mode": &"orbit",
		"eye": Vector3.ZERO,
		"axis": Vector3.DOWN,
		"view_m": 14.0,
		"pivot": Vector3.ZERO,
	}
	if _game_map == null or not is_instance_valid(_game_map):
		return fallback
	var cam := _game_map.camera_node
	if cam == null or not is_instance_valid(cam):
		return fallback
	var cam_ctrl := _game_map.get_camera_controller()
	var mode: StringName = &"orbit"
	var view_m := cam.size
	if cam_ctrl != null and cam_ctrl.view_mode() != null:
		mode = cam_ctrl.view_mode().mode_name()
		if mode == &"eye":
			view_m = 0.0
		elif mode == &"perspective_orbit":
			var pov := cam_ctrl.perspective_orbit_view()
			view_m = pov.current_zoom() if pov != null else 14.0
	var eye_pos := cam.global_position if cam.is_inside_tree() else cam.position
	var axis := (-cam.global_basis.z if cam.is_inside_tree() else -cam.basis.z).normalized()
	var pivot := eye_pos
	if _game_map.cameraholder_node != null and is_instance_valid(_game_map.cameraholder_node):
		pivot = (
			_game_map.cameraholder_node.global_position
			if _game_map.cameraholder_node.is_inside_tree()
			else _game_map.cameraholder_node.position
		)
	return {"mode": mode, "eye": eye_pos, "axis": axis, "view_m": view_m, "pivot": pivot}


func _view_moved_for_water(view: Dictionary) -> bool:
	if _water_candidates.is_empty():
		return false
	var eye: Vector3 = view["eye"]
	var size := float(view["view_m"])
	if not _view_eye.is_finite():
		return true
	var step := maxf(WATER_REPICK_SHARE * maxf(size, 6.0), 0.75)
	return eye.distance_to(_view_eye) > step or absf(size - _view_size) > step


func _repick_water_anchors(view: Dictionary) -> void:
	_view_eye = view["eye"]
	_view_size = float(view["view_m"])
	var picked := AmbienceMix.pick_water_anchors(
		_water_candidates,
		view["mode"],
		view["eye"],
		view["axis"],
		float(view["view_m"]),
		view["pivot"]
	)
	if not picked.is_empty():
		_make_water_players()
	if _water_players.is_empty():
		return
	var slot_map := AmbienceMix.assign_water_slots(_water_ids, picked)
	var gain_scale := AUTHORING_GAIN_SCALE if _authoring else 1.0
	for slot in _water_players.size():
		var k := slot_map[slot]
		var moving := not _water_next[slot].is_empty()
		_water_next[slot] = {}
		if k < 0:
			_water_ids[slot] = ""
			_water_targets[slot] = 0.0
			continue
		var anchor := picked[k]
		var aid := str(anchor["id"])
		var target_gain := float(anchor["gain"]) * gain_scale
		if (_water_ids[slot] == aid and not moving) or _water_gains[slot] <= 0.0:
			_apply_water_slot(slot, anchor, target_gain)
		else:
			_water_targets[slot] = 0.0
			var queued := anchor.duplicate()
			queued["gain"] = target_gain
			_water_next[slot] = queued
		_water_ids[slot] = aid


func _apply_water_slot(slot: int, anchor: Dictionary, target_gain: float) -> void:
	var player := _water_players[slot]
	var kind: StringName = anchor["kind"]
	if _water_kinds[slot] != kind or player.stream == null:
		_water_kinds[slot] = kind
		var sound_id := (
			ProceduralSoundBank.ENV_WATERFALL
			if kind == &"waterfall"
			else ProceduralSoundBank.ENV_RIVER
		)
		player.stream = ProceduralSoundBank.get_stream(sound_id)
		if _water_started[slot]:
			player.stop()
			_water_started[slot] = false
	var at: Vector3 = anchor["at"]
	if player.is_inside_tree():
		player.global_position = at
	else:
		player.position = at
	_water_targets[slot] = target_gain


func _step_water_players(delta: float) -> void:
	var focus := AudioManager.focus_gain() if AudioManager != null else 1.0
	var loud := false
	for slot in _water_players.size():
		_water_gains[slot] = move_toward(
			_water_gains[slot], _water_targets[slot], WATER_FADE_RATE * delta
		)
		if _water_gains[slot] <= 0.0 and not _water_next[slot].is_empty():
			var next_anchor := _water_next[slot]
			_water_next[slot] = {}
			_apply_water_slot(slot, next_anchor, float(next_anchor["gain"]))
		var player := _water_players[slot]
		var base_db := (
			WATER_FALL_BASE_DB if _water_kinds[slot] == &"waterfall" else WATER_RIVER_BASE_DB
		)
		var eff := _water_gains[slot] * focus
		player.volume_db = base_db + linear_to_db(maxf(eff, SILENT_GAIN))
		var audible := eff >= SILENT_GAIN and player.stream != null
		if audible and not _water_started[slot] and player.is_inside_tree():
			var length := player.stream.get_length()
			player.play(_rng.randf() * length if length > 0.0 else 0.0)
			_water_started[slot] = true
		elif not audible and _water_started[slot]:
			player.stop()
			_water_started[slot] = false
		loud = loud or _water_gains[slot] > 0.0 or _water_targets[slot] > 0.0
	if not loud and _water_candidates.is_empty():
		_free_water_players()


func _make_water_players() -> void:
	if not _water_players.is_empty():
		return
	var detunes := [0.97, 1.03, 0.94, 1.06]
	for slot in MAX_WATER_ANCHORS:
		var player := AudioStreamPlayer3D.new()
		player.name = "WaterAnchor%d" % slot
		player.bus = AudioManager.BUS_SFX
		player.attenuation_model = AudioStreamPlayer3D.ATTENUATION_DISABLED
		player.max_distance = 0.0
		player.panning_strength = WATER_PANNING
		player.pitch_scale = float(detunes[slot % detunes.size()])
		add_child(player)
		_water_players.append(player)
		_water_ids.append("")
		_water_kinds.append(&"")
		_water_gains.append(0.0)
		_water_targets.append(0.0)
		_water_next.append({})
		_water_started.append(false)


func _free_water_players() -> void:
	for player in _water_players:
		if is_instance_valid(player):
			player.free()
	_water_players.clear()
	_water_ids.clear()
	_water_kinds.clear()
	_water_gains.clear()
	_water_targets.clear()
	_water_next.clear()
	_water_started.clear()


func _hook_existing_token_trees() -> void:
	if _game_map == null or not is_instance_valid(_game_map):
		return
	var root := _game_map.drag_and_drop_node
	if root == null or not is_instance_valid(root):
		return
	var trees: Array[Node] = []
	AmbienceMix.collect_nodes_of_class(root, BoardTokenAnimationTree, trees)
	for node in trees:
		_hook_token_tree(node as BoardTokenAnimationTree)
	var tree := get_tree()
	if tree != null and not _tree_signal_connected:
		if not tree.node_added.is_connected(_on_tree_node_added):
			tree.node_added.connect(_on_tree_node_added)
		_tree_signal_connected = true


func _on_tree_node_added(node: Node) -> void:
	if node is not BoardTokenAnimationTree:
		return
	if _game_map == null or not is_instance_valid(_game_map):
		return
	var root := _game_map.drag_and_drop_node
	if root != null and is_instance_valid(root) and root.is_ancestor_of(node):
		_hook_token_tree(node as BoardTokenAnimationTree)


func _hook_token_tree(anim_tree: BoardTokenAnimationTree) -> void:
	if anim_tree == null or not is_instance_valid(anim_tree):
		return
	var iid := anim_tree.get_instance_id()
	if _hooked_trees.has(iid):
		return
	if not anim_tree.state_requested.is_connected(on_token_state_requested):
		anim_tree.state_requested.connect(on_token_state_requested)
	_hooked_trees[iid] = anim_tree


func _unhook_all_token_trees() -> void:
	if _tree_signal_connected:
		var tree := get_tree()
		if tree != null and tree.node_added.is_connected(_on_tree_node_added):
			tree.node_added.disconnect(_on_tree_node_added)
		_tree_signal_connected = false
	for iid in _hooked_trees.keys():
		var anim_tree: Variant = _hooked_trees[iid]
		if is_instance_valid(anim_tree):
			var typed := anim_tree as BoardTokenAnimationTree
			if typed.state_requested.is_connected(on_token_state_requested):
				typed.state_requested.disconnect(on_token_state_requested)
	_hooked_trees.clear()
