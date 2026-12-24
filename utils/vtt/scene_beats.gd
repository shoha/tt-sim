class_name SceneBeats
extends RefCounted

## Encounter Scene Beats ("Table Presets") model, built-in starter presets, sanitizer,
## visual-state adapter, and hardened P2P beat-cue wire codec.
##
## A Scene Beat bundles:
##   - Atmosphere: `mood_preset` (EnvironmentPresets), `look` (Season/Sky style), `sun_state`
##     (SunSettings), `sky_state` (environment_overrides), `weather_state` (WeatherSettings)
##   - Audio: `music_track` (V3 AudioManager / AmbienceDirector mood or "none" / "" auto),
##     optional `sfx_cue` (e.g. "sfx_thunder")
##   - Staging: optional `bookmark_id` (CameraBookmarks shot to jump/Show Table) and optional
##     `reveal_token_ids` (Array[String] of GM-hidden ambush tokens to reveal atomically!)
##
## Includes 4 instant built-in starter presets (Golden Noon, Blood Moon Ambush, Stormy Midnight,
## Misty Dawn) and caps total stored beats at MAX_BEATS (24). Pure RefCounted for fast unit tests.

signal changed

const FORMAT := 1
const PACKET_KIND_BEAT_CUE := 2
const HEADER_BYTES := 6
const COMPRESSION := FileAccess.COMPRESSION_ZSTD
const MAX_COMPRESSED_BYTES := 4 * 1024
const MAX_RAW_BYTES := 16 * 1024

const MAX_BEATS := 24
const MAX_ID_LEN := 48
const MAX_LABEL_LEN := 64
const MAX_REVEAL_TOKENS := 64
const MAX_TOKEN_ID_LEN := 128

const MUSIC_AUTO := ""
const MUSIC_DAY := "day"
const MUSIC_DUSK := "dusk"
const MUSIC_NIGHT := "night"
const MUSIC_STORM := "storm"
const MUSIC_NONE := "none"
const ALLOWED_MUSIC_TRACKS: PackedStringArray = [
	MUSIC_AUTO,
	MUSIC_DAY,
	MUSIC_DUSK,
	MUSIC_NIGHT,
	MUSIC_STORM,
	MUSIC_NONE,
]
const MUSIC_TRACK_LABELS := {
	MUSIC_AUTO: "Auto (Map)",
	MUSIC_DAY: "Day",
	MUSIC_DUSK: "Dusk",
	MUSIC_NIGHT: "Night",
	MUSIC_STORM: "Storm",
	MUSIC_NONE: "Silence",
}

const SFX_NONE := ""
const SFX_THUNDER := "sfx_thunder"
const ALLOWED_SFX_CUES: PackedStringArray = [SFX_NONE, SFX_THUNDER]

const BUILTIN_GOLDEN_NOON := "builtin_golden_noon"
const BUILTIN_BLOOD_MOON := "builtin_blood_moon_ambush"
const BUILTIN_STORMY_MIDNIGHT := "builtin_stormy_midnight"
const BUILTIN_MISTY_DAWN := "builtin_misty_dawn"

var _custom_beats: Array[Dictionary] = []
var _seq: int = 0


## Returns the 4 built-in instant starter presets in display order.
static func builtin_presets() -> Array[Dictionary]:
	var noon_sun := DefaultSun.settings_for_time(12.5)
	noon_sun.mode = "on"
	noon_sun.softness = 0.8

	var blood_sun := SunSettings.new()
	blood_sun.mode = "on"
	blood_sun.time_of_day = 19.2
	blood_sun.elevation_degrees = 11.0
	blood_sun.azimuth_degrees = 215.0
	blood_sun.color = Color.from_string("#d94a38", Color.WHITE)
	blood_sun.energy = 0.65
	blood_sun.shadows_enabled = true
	blood_sun.softness = 1.5
	blood_sun.shadow_darkness = 0.9

	var midnight_sun := DefaultSun.settings_for_time(0.0)
	midnight_sun.mode = "on"
	midnight_sun.energy = 0.18

	var dawn_sun := DefaultSun.settings_for_time(6.3)
	dawn_sun.mode = "on"
	dawn_sun.softness = 1.0

	var noon_weather := WeatherSettings.default()
	noon_weather.wind_intensity = 0.15

	var blood_weather := WeatherSettings.default()
	blood_weather.fog_intensity = 0.45
	blood_weather.wind_intensity = 0.55

	var storm_weather := WeatherSettings.default()
	storm_weather.rain_intensity = 0.85
	storm_weather.fog_intensity = 0.35
	storm_weather.wind_intensity = 0.85

	var dawn_weather := WeatherSettings.default()
	dawn_weather.fog_intensity = 0.65
	dawn_weather.wind_intensity = 0.2

	return [
		{
			"id": BUILTIN_GOLDEN_NOON,
			"label": "Golden Noon",
			"built_in": true,
			"mood_preset": "outdoor_day",
			"look": {"mood": RenderStyle.SEASON_SUMMER, "sky_style": RenderStyle.SKY_STYLE_PAINTED},
			"sun_state": noon_sun.to_dict(),
			"sky_state": {},
			"weather_state": noon_weather.to_dict(),
			"music_track": MUSIC_DAY,
			"sfx_cue": SFX_NONE,
			"bookmark_id": "",
			"reveal_token_ids": [] as Array[String],
			"show_table_camera": true,
		},
		{
			"id": BUILTIN_BLOOD_MOON,
			"label": "Blood Moon Ambush",
			"built_in": true,
			"mood_preset": "outdoor_sunset",
			"look": {"mood": "dusk", "sky_style": RenderStyle.SKY_STYLE_DARK_FANTASY},
			"sun_state": blood_sun.to_dict(),
			"sky_state":
			{
				"fog_enabled": true,
				"fog_light_color": "#59222a",
				"fog_density": 0.008,
				"ambient_light_color": "#6b2e38",
				"ambient_light_energy": 0.35,
			},
			"weather_state": blood_weather.to_dict(),
			"music_track": MUSIC_DUSK,
			"sfx_cue": SFX_THUNDER,
			"bookmark_id": "",
			"reveal_token_ids": [] as Array[String],
			"show_table_camera": true,
		},
		{
			"id": BUILTIN_STORMY_MIDNIGHT,
			"label": "Stormy Midnight",
			"built_in": true,
			"mood_preset": "outdoor_night",
			"look": {"mood": "grimdark", "sky_style": RenderStyle.SKY_STYLE_DARK_FANTASY},
			"sun_state": midnight_sun.to_dict(),
			"sky_state":
			{
				"fog_enabled": true,
				"fog_light_color": "#1a2133",
				"fog_density": 0.01,
			},
			"weather_state": storm_weather.to_dict(),
			"music_track": MUSIC_STORM,
			"sfx_cue": SFX_THUNDER,
			"bookmark_id": "",
			"reveal_token_ids": [] as Array[String],
			"show_table_camera": true,
		},
		{
			"id": BUILTIN_MISTY_DAWN,
			"label": "Misty Dawn",
			"built_in": true,
			"mood_preset": "outdoor_overcast",
			"look": {"mood": RenderStyle.SEASON_AUTUMN, "sky_style": RenderStyle.SKY_STYLE_PAINTED},
			"sun_state": dawn_sun.to_dict(),
			"sky_state":
			{
				"fog_enabled": true,
				"fog_light_color": "#c9bfb8",
				"fog_density": 0.006,
			},
			"weather_state": dawn_weather.to_dict(),
			"music_track": MUSIC_DAY,
			"sfx_cue": SFX_NONE,
			"bookmark_id": "",
			"reveal_token_ids": [] as Array[String],
			"show_table_camera": true,
		},
	]


## Returns all beats (4 built-ins followed by custom map beats; total strictly <= MAX_BEATS).
func list_all() -> Array[Dictionary]:
	var out := builtin_presets()
	for beat in _custom_beats:
		out.append(beat.duplicate(true))
	return out


## Returns only user-authored custom beats (those persisted to LevelData.scene_beats).
func list_custom() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for beat in _custom_beats:
		out.append(beat.duplicate(true))
	return out


func total_count() -> int:
	return builtin_presets().size() + _custom_beats.size()


func custom_count() -> int:
	return _custom_beats.size()


func is_full() -> bool:
	return total_count() >= MAX_BEATS


## Finds a beat by ID (searching built-ins first, then custom beats).
func get_beat(beat_id: String) -> Dictionary:
	for preset in builtin_presets():
		if String(preset["id"]) == beat_id:
			return preset
	for beat in _custom_beats:
		if String(beat["id"]) == beat_id:
			return beat.duplicate(true)
	return {}


## Captures a custom beat Dictionary from the active `LevelData` plus optional audio/camera/reveal.
static func capture_from_level(
	level_data: LevelData,
	label: String,
	music_track: String = MUSIC_AUTO,
	bookmark_id: String = "",
	reveal_token_ids: Array = [],
	sfx_cue: String = SFX_NONE,
	show_table_camera: bool = true
) -> Dictionary:
	var preset := level_data.environment_preset if level_data != null else ""
	var look := RenderStyle.sanitize_look(level_data.look) if level_data != null else {}
	var sun_dict := (
		level_data.visual_settings.sun.to_dict()
		if level_data != null and level_data.visual_settings != null
		else SunSettings.default().to_dict()
	)
	var sky_dict := (
		EnvironmentPresets.overrides_to_json(level_data.environment_overrides)
		if level_data != null
		else {}
	)
	var weather_dict := (
		level_data.weather.to_dict()
		if level_data != null and level_data.weather != null
		else WeatherSettings.default().to_dict()
	)
	return {
		"label": label,
		"mood_preset": preset,
		"look": look,
		"sun_state": sun_dict,
		"sky_state": sky_dict,
		"weather_state": weather_dict,
		"music_track": music_track,
		"sfx_cue": sfx_cue,
		"bookmark_id": bookmark_id,
		"reveal_token_ids": reveal_token_ids,
		"show_table_camera": show_table_camera,
	}


## Builds a patched LevelVisualState from `base_level` with `beat`'s atmosphere/sun/sky/weather.
## Preserves an enclosed map's `look` (dungeon/cave/crypt) so firing a built-in outdoor beat inside
## an enclosed map never breaks its enclosed look while still applying audio/reveals/camera pulls.
static func build_visual_state(base_level: LevelData, beat: Dictionary) -> LevelVisualState:
	var state := (
		LevelVisualState.from_level_data(base_level)
		if base_level != null
		else LevelVisualState.new()
	)
	var preserve_enclosed := base_level != null and RenderStyle.is_enclosed_look(base_level.look)
	if beat.has("mood_preset"):
		state.environment_preset = EnvironmentPresets.sanitize_preset_name(
			String(beat.get("mood_preset", ""))
		)
	if beat.has("look") and beat["look"] is Dictionary and not preserve_enclosed:
		state.look = RenderStyle.sanitize_look(beat["look"])
	if beat.has("sky_state") and beat["sky_state"] is Dictionary:
		state.environment_overrides = EnvironmentPresets.overrides_from_json(beat["sky_state"])
	if beat.has("sun_state") and beat["sun_state"] is Dictionary:
		state.sun = SunSettings.from_dict(beat["sun_state"])
	if beat.has("weather_state") and beat["weather_state"] is Dictionary:
		state.weather = WeatherSettings.from_dict(beat["weather_state"])
	return state


## Adds a new custom Scene Beat up to MAX_BEATS total. Returns the stored copy or empty Dictionary.
func add_beat(raw: Dictionary) -> Dictionary:
	if is_full():
		return {}
	var candidate := raw.duplicate(true)
	candidate["built_in"] = false
	var id_raw := String(candidate.get("id", "")).strip_edges()
	if id_raw.is_empty() or not get_beat(id_raw).is_empty():
		candidate["id"] = _next_id()
	var checked := sanitize_beat(candidate, false)
	if not bool(checked["ok"]):
		return {}
	var beat: Dictionary = checked["beat"]
	beat["built_in"] = false
	_custom_beats.append(beat)
	changed.emit()
	return beat.duplicate(true)


## Removes a custom beat by ID. Built-in presets cannot be deleted (returns false).
func remove_beat(beat_id: String) -> bool:
	for i in _custom_beats.size():
		if String(_custom_beats[i]["id"]) == beat_id:
			_custom_beats.remove_at(i)
			changed.emit()
			return true
	return false


## Clears all custom beats (built-in presets remain available).
func clear_custom() -> void:
	if _custom_beats.is_empty():
		return
	_custom_beats.clear()
	changed.emit()


## Serializes custom beats to JSON-safe Dictionaries for LevelData.scene_beats.
func to_serialized_array() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for beat in _custom_beats:
		var item := beat.duplicate(true)
		item.erase("built_in")
		out.append(item)
	return out


## Replaces custom beats from an untrusted Array (e.g. LevelData.scene_beats).
func load_from_array(raw: Variant) -> void:
	_custom_beats.clear()
	_seq = 0
	if not raw is Array:
		changed.emit()
		return
	var builtin_ids := {}
	for b in builtin_presets():
		builtin_ids[String(b["id"])] = true
	var seen_ids := {}
	var max_custom := MAX_BEATS - builtin_ids.size()
	for entry in raw as Array:
		if _custom_beats.size() >= max_custom:
			break
		if not entry is Dictionary:
			continue
		var checked := sanitize_beat(entry as Dictionary, false)
		if not bool(checked["ok"]):
			continue
		var beat: Dictionary = checked["beat"]
		var bid := String(beat["id"])
		if builtin_ids.has(bid) or seen_ids.has(bid):
			continue
		seen_ids[bid] = true
		beat["built_in"] = false
		_custom_beats.append(beat)
		_advance_seq_past(bid)
	changed.emit()


## Validates and normalizes a Scene Beat dictionary.
## Returns {"ok": bool, "beat": Dictionary, "problem": String}.
static func sanitize_beat(raw: Variant, strict_wire: bool = true) -> Dictionary:
	if not raw is Dictionary:
		return {"ok": false, "beat": {}, "problem": "beat must be a Dictionary"}
	var d := raw as Dictionary

	var id_v: Variant = d.get("id", "")
	if not id_v is String:
		return {"ok": false, "beat": {}, "problem": "id must be String"}
	var raw_id := id_v as String
	if strict_wire:
		if raw_id.length() > MAX_ID_LEN:
			return {"ok": false, "beat": {}, "problem": "id exceeds max length"}
		if raw_id != raw_id.strip_edges():
			return {"ok": false, "beat": {}, "problem": "id has padding whitespace"}
	var clean_id := raw_id.strip_edges().left(MAX_ID_LEN)
	if clean_id.is_empty():
		return {"ok": false, "beat": {}, "problem": "empty beat id"}

	var label_v: Variant = d.get("label", "Scene Beat")
	if not label_v is String:
		return {"ok": false, "beat": {}, "problem": "label must be String"}
	var raw_label := label_v as String
	if strict_wire:
		if raw_label.length() > MAX_LABEL_LEN:
			return {"ok": false, "beat": {}, "problem": "label exceeds max length"}
		if raw_label != raw_label.strip_edges():
			return {"ok": false, "beat": {}, "problem": "label has padding whitespace"}
	var clean_label := raw_label.strip_edges().left(MAX_LABEL_LEN)
	if clean_label.is_empty():
		clean_label = "Scene Beat"

	var preset_v: Variant = d.get("mood_preset", "")
	if not preset_v is String:
		return {"ok": false, "beat": {}, "problem": "mood_preset must be String"}
	var mood_preset := EnvironmentPresets.sanitize_preset_name(preset_v as String)

	var look_v: Variant = d.get("look", {})
	if not look_v is Dictionary:
		return {"ok": false, "beat": {}, "problem": "look must be Dictionary"}
	var look := RenderStyle.sanitize_look(look_v as Dictionary)

	var sun_v: Variant = d.get("sun_state", {})
	if not sun_v is Dictionary:
		return {"ok": false, "beat": {}, "problem": "sun_state must be Dictionary"}
	var sun_dict := _sanitize_sun_dict(sun_v as Dictionary)

	var sky_v: Variant = d.get("sky_state", {})
	if not sky_v is Dictionary:
		return {"ok": false, "beat": {}, "problem": "sky_state must be Dictionary"}
	var sky_dict := EnvironmentPresets.overrides_to_json(
		EnvironmentPresets.overrides_from_json(sky_v as Dictionary)
	)

	var weather_v: Variant = d.get("weather_state", {})
	if not weather_v is Dictionary:
		return {"ok": false, "beat": {}, "problem": "weather_state must be Dictionary"}
	var weather_dict := _sanitize_weather_dict(weather_v as Dictionary)

	var music_v: Variant = d.get("music_track", MUSIC_AUTO)
	if not music_v is String:
		return {"ok": false, "beat": {}, "problem": "music_track must be String"}
	var raw_music := music_v as String
	var music_track := MUSIC_AUTO
	if strict_wire:
		if raw_music.length() > 16 or not ALLOWED_MUSIC_TRACKS.has(raw_music):
			return {"ok": false, "beat": {}, "problem": "invalid music_track"}
		music_track = raw_music
	else:
		music_track = raw_music.strip_edges().to_lower()
		if not ALLOWED_MUSIC_TRACKS.has(music_track):
			music_track = MUSIC_AUTO

	var sfx_v: Variant = d.get("sfx_cue", SFX_NONE)
	if not sfx_v is String:
		return {"ok": false, "beat": {}, "problem": "sfx_cue must be String"}
	var raw_sfx := sfx_v as String
	var sfx_cue := SFX_NONE
	if strict_wire:
		if raw_sfx.length() > 32 or not ALLOWED_SFX_CUES.has(raw_sfx):
			return {"ok": false, "beat": {}, "problem": "invalid sfx_cue"}
		sfx_cue = raw_sfx
	else:
		sfx_cue = raw_sfx.strip_edges().to_lower()
		if not ALLOWED_SFX_CUES.has(sfx_cue):
			sfx_cue = SFX_NONE

	var bm_v: Variant = d.get("bookmark_id", "")
	if not bm_v is String:
		return {"ok": false, "beat": {}, "problem": "bookmark_id must be String"}
	var raw_bm := bm_v as String
	if strict_wire:
		if raw_bm.length() > MAX_ID_LEN:
			return {"ok": false, "beat": {}, "problem": "bookmark_id exceeds max length"}
		if raw_bm != raw_bm.strip_edges():
			return {"ok": false, "beat": {}, "problem": "bookmark_id has padding whitespace"}
	var bookmark_id := raw_bm.strip_edges().left(MAX_ID_LEN)

	var reveal_v: Variant = d.get("reveal_token_ids", [])
	if not reveal_v is Array:
		return {"ok": false, "beat": {}, "problem": "reveal_token_ids must be Array"}
	var reveals: Array[String] = []
	var seen_tok := {}
	for item in reveal_v as Array:
		if reveals.size() >= MAX_REVEAL_TOKENS:
			break
		if not item is String:
			continue
		var raw_tid := item as String
		if strict_wire:
			if raw_tid.length() > MAX_TOKEN_ID_LEN:
				return {"ok": false, "beat": {}, "problem": "reveal token id exceeds max length"}
			if raw_tid != raw_tid.strip_edges():
				return {
					"ok": false, "beat": {}, "problem": "reveal token id has padding whitespace"
				}
		var tid := raw_tid.strip_edges().left(MAX_TOKEN_ID_LEN)
		if tid.is_empty() or seen_tok.has(tid):
			continue
		seen_tok[tid] = true
		reveals.append(tid)

	var show_cam_v: Variant = d.get("show_table_camera", true)
	var show_cam := bool(show_cam_v) if show_cam_v is bool else true

	return {
		"ok": true,
		"problem": "",
		"beat":
		{
			"id": clean_id,
			"label": clean_label,
			"built_in": bool(d.get("built_in", false)),
			"mood_preset": mood_preset,
			"look": look,
			"sun_state": sun_dict,
			"sky_state": sky_dict,
			"weather_state": weather_dict,
			"music_track": music_track,
			"sfx_cue": sfx_cue,
			"bookmark_id": bookmark_id,
			"reveal_token_ids": reveals,
			"show_table_camera": show_cam,
		},
	}


## Encodes the Player-safe audio/toast cue packet sent over P2P when GM fires a Scene Beat.
## Deliberately omits reveal_token_ids & bookmark_id (reveals replicate via TokenState, camera via
## Show Table pull) so no GM staging metadata ever leaks over the wire.
static func encode_cue_packet(
	label: String, music_track: String, sfx_cue: String = SFX_NONE, play_sfx: bool = true
) -> PackedByteArray:
	var clean_label := label.strip_edges().left(MAX_LABEL_LEN)
	if clean_label.is_empty():
		clean_label = "Scene Beat"
	var clean_music := music_track.strip_edges().to_lower()
	if not ALLOWED_MUSIC_TRACKS.has(clean_music):
		clean_music = MUSIC_AUTO
	var clean_sfx := sfx_cue.strip_edges().to_lower()
	if not ALLOWED_SFX_CUES.has(clean_sfx):
		clean_sfx = SFX_NONE
	var payload := {
		"label": clean_label,
		"music_track": clean_music,
		"sfx_cue": clean_sfx,
		"play_sfx": play_sfx,
	}
	var raw := var_to_bytes(payload)
	if raw.is_empty() or raw.size() > MAX_RAW_BYTES:
		return PackedByteArray()
	var compressed := raw.compress(COMPRESSION)
	if compressed.is_empty() or compressed.size() > MAX_COMPRESSED_BYTES:
		return PackedByteArray()
	var out := PackedByteArray()
	out.resize(HEADER_BYTES)
	out[0] = FORMAT
	out[1] = PACKET_KIND_BEAT_CUE
	out.encode_u32(2, raw.size())
	out.append_array(compressed)
	return out


## Strictly validates an untrusted P2P Scene Beat audio/toast cue packet.
## Returns {"ok": bool, "cue": Dictionary, "problem": String}.
static func decode_cue_packet(bytes: PackedByteArray) -> Dictionary:
	if bytes.size() <= HEADER_BYTES:
		return {"ok": false, "cue": {}, "problem": "packet truncated"}
	if bytes.size() > HEADER_BYTES + MAX_COMPRESSED_BYTES:
		return {"ok": false, "cue": {}, "problem": "packet exceeds compressed cap"}
	if bytes[0] != FORMAT:
		return {"ok": false, "cue": {}, "problem": "unsupported packet format"}
	if bytes[1] != PACKET_KIND_BEAT_CUE:
		return {"ok": false, "cue": {}, "problem": "unexpected packet kind"}
	var raw_len := bytes.decode_u32(2)
	if raw_len == 0 or raw_len > MAX_RAW_BYTES:
		return {"ok": false, "cue": {}, "problem": "uncompressed size out of bounds"}
	var body := bytes.slice(HEADER_BYTES)
	var raw := body.decompress(raw_len, COMPRESSION)
	if raw.size() != raw_len:
		return {"ok": false, "cue": {}, "problem": "decompression failed"}
	var parsed: Variant = bytes_to_var(raw)
	if not parsed is Dictionary:
		return {"ok": false, "cue": {}, "problem": "payload must be Dictionary"}
	var d := parsed as Dictionary

	var label_v: Variant = d.get("label", "")
	if not label_v is String:
		return {"ok": false, "cue": {}, "problem": "label must be String"}
	var raw_label := label_v as String
	if raw_label.length() > MAX_LABEL_LEN:
		return {"ok": false, "cue": {}, "problem": "label exceeds max length"}
	if raw_label != raw_label.strip_edges():
		return {"ok": false, "cue": {}, "problem": "label has padding whitespace"}
	if raw_label.is_empty():
		return {"ok": false, "cue": {}, "problem": "empty label"}

	var music_v: Variant = d.get("music_track", MUSIC_AUTO)
	if not music_v is String:
		return {"ok": false, "cue": {}, "problem": "music_track must be String"}
	var raw_music := music_v as String
	if raw_music.length() > 16 or not ALLOWED_MUSIC_TRACKS.has(raw_music):
		return {"ok": false, "cue": {}, "problem": "invalid music_track"}

	var sfx_v: Variant = d.get("sfx_cue", SFX_NONE)
	if not sfx_v is String:
		return {"ok": false, "cue": {}, "problem": "sfx_cue must be String"}
	var raw_sfx := sfx_v as String
	if raw_sfx.length() > 32 or not ALLOWED_SFX_CUES.has(raw_sfx):
		return {"ok": false, "cue": {}, "problem": "invalid sfx_cue"}

	var play_sfx_v: Variant = d.get("play_sfx", true)
	if not play_sfx_v is bool:
		return {"ok": false, "cue": {}, "problem": "play_sfx must be bool"}

	return {
		"ok": true,
		"problem": "",
		"cue":
		{
			"label": raw_label,
			"music_track": raw_music,
			"sfx_cue": raw_sfx,
			"play_sfx": bool(play_sfx_v),
		},
	}


static func _sanitize_sun_dict(raw: Dictionary) -> Dictionary:
	var clean := {}
	var mode_v: Variant = raw.get("mode", "auto")
	if mode_v is String and (mode_v as String) in ["auto", "on", "off"]:
		clean["mode"] = mode_v as String
	for key: String in [
		"azimuth_degrees",
		"elevation_degrees",
		"energy",
		"softness",
		"shadow_darkness",
		"time_of_day",
	]:
		var v: Variant = raw.get(key, null)
		if (v is float or v is int) and is_finite(float(v)):
			clean[key] = float(v)
	var sh_v: Variant = raw.get("shadows_enabled", null)
	if sh_v is bool:
		clean["shadows_enabled"] = sh_v
	var col_v: Variant = raw.get("color", null)
	if col_v is Color or (col_v is String and (col_v as String).begins_with("#")):
		clean["color"] = col_v
	var s := SunSettings.from_dict(clean)
	s.azimuth_degrees = fposmod(s.azimuth_degrees, 360.0)
	s.elevation_degrees = clampf(s.elevation_degrees, -90.0, 90.0)
	s.energy = clampf(s.energy, 0.0, 8.0)
	s.softness = clampf(s.softness, 0.0, 15.0)
	s.shadow_darkness = clampf(s.shadow_darkness, 0.0, 1.0)
	s.time_of_day = clampf(s.time_of_day, 0.0, 24.0)
	return s.to_dict()


static func _sanitize_weather_dict(raw: Dictionary) -> Dictionary:
	var clean := {}
	for key: String in WeatherSettings.KEYS:
		var v: Variant = raw.get(key, null)
		if (v is float or v is int) and is_finite(float(v)):
			clean[key] = float(v)
	var w := WeatherSettings.from_dict(clean)
	w.rain_intensity = clampf(w.rain_intensity, 0.0, 1.0)
	w.snow_intensity = clampf(w.snow_intensity, 0.0, 1.0)
	w.fog_intensity = clampf(w.fog_intensity, 0.0, 1.0)
	w.wind_intensity = clampf(w.wind_intensity, 0.0, 1.0)
	w.wind_seed = clampf(w.wind_seed, 0.0, 16777215.0)
	if w.wind_direction_deg < 0.0:
		w.wind_direction_deg = WeatherSettings.WIND_DIRECTION_AUTO
	else:
		w.wind_direction_deg = fposmod(w.wind_direction_deg, 360.0)
	return w.to_dict()


func _next_id() -> String:
	_seq += 1
	return "beat_%d" % _seq


func _advance_seq_past(bid: String) -> void:
	if bid.begins_with("beat_"):
		var tail := bid.substr(5)
		if tail.is_valid_int():
			_seq = maxi(_seq, tail.to_int())
