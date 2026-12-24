class_name AuthoringMetaHistory
extends RefCounted

## Coalesced AuthoringHistory undo/redo for map-level atmosphere (Look, Environment preset &
## overrides, Season/Tone/Fog, Sun, Weather) and map name edits.
##
## Rapid slider drags (sun angle, fog density, weather intensity) and typing a map name coalesce
## onto one history entry within their merge windows; discrete preset/season picks record clean
## individual steps. Undoing or redoing restores both LevelData and every live consumer:
## LevelEnvironmentManager, CaveView, WeatherRenderer, AmbienceDirector, AuthoringAtmosphereCard,
## AuthoringNamePebble, and GameMap.active_map_name.

const SLIDER_MERGE_MS := 800
const NAME_MERGE_MS := 1500
const KEY_ENV := "atmosphere_env"
const KEY_SUN := "atmosphere_sun"
const KEY_WEATHER := "atmosphere_weather"
const KEY_NAME := "map_name"

var _controller: WeakRef = null
var _applying: bool = false


func _init(controller: AuthoringController = null) -> void:
	if controller != null:
		_controller = weakref(controller)


func _ctrl() -> AuthoringController:
	return _controller.get_ref() as AuthoringController if _controller != null else null


## Captures a plain-dictionary snapshot of `level`'s full atmosphere state.
static func capture_atmosphere(level: LevelData) -> Dictionary:
	if level == null:
		return {}
	var sun_dict := (
		level.visual_settings.sun.to_dict()
		if level.visual_settings != null and level.visual_settings.sun != null
		else SunSettings.default().to_dict()
	)
	var weather_dict := (
		level.weather.to_dict() if level.weather != null else WeatherSettings.default().to_dict()
	)
	return {
		"look": level.look.duplicate(true),
		"environment_preset": level.environment_preset,
		"environment_overrides": level.environment_overrides.duplicate(true),
		"sun": sun_dict,
		"weather": weather_dict,
	}


## True when two atmosphere snapshots represent the same values.
static func same_atmosphere(a: Dictionary, b: Dictionary) -> bool:
	return JSON.stringify(a, "", true) == JSON.stringify(b, "", true)


## Applies `look` live to the controller and records an undoable history entry.
func apply_look(look: Dictionary, now_ms: int = -1) -> void:
	var ctrl := _ctrl()
	if _applying or ctrl == null or ctrl.level == null or ctrl.offer.enclosed:
		return
	var before := capture_atmosphere(ctrl.level)
	var clean := RenderStyle.sanitize_look(look)
	ctrl.level.look = clean
	var env := ctrl.get_environment_manager()
	env.set_look(clean)
	_sync_cave_view(ctrl)
	var gm := ctrl.game_map()
	if is_instance_valid(gm):
		gm.apply_weather_overrides(ctrl.level.weather.to_dict(), clean)
	var after := capture_atmosphere(ctrl.level)
	_record_atmosphere(ctrl, before, after, "Change season", "", now_ms)
	ctrl.mark_edited()


## Applies environment `preset` and `overrides` live and records an undoable (coalesced for slider
## override drags when `preset` stays the same) history entry.
func apply_environment(preset: String, overrides: Dictionary, now_ms: int = -1) -> void:
	var ctrl := _ctrl()
	if _applying or ctrl == null or ctrl.level == null:
		return
	var before := capture_atmosphere(ctrl.level)
	var preset_changed := ctrl.level.environment_preset != preset
	ctrl.level.environment_preset = preset
	ctrl.level.environment_overrides = overrides.duplicate(true)
	ctrl.get_environment_manager().apply_environment_settings(preset, overrides)
	_sync_cave_view(ctrl)
	var gm := ctrl.game_map()
	if is_instance_valid(gm):
		gm.apply_weather_overrides(ctrl.level.weather.to_dict(), ctrl.level.look)
	var after := capture_atmosphere(ctrl.level)
	var label := "Change tone" if preset_changed else "Adjust atmosphere"
	var merge_key := "" if preset_changed else KEY_ENV
	_record_atmosphere(ctrl, before, after, label, merge_key, now_ms)
	ctrl.mark_edited()


## Atomically applies environment `preset`, `overrides`, and `look` and records an undoable step.
func apply_atmosphere(
	preset: String, overrides: Dictionary, look: Dictionary, now_ms: int = -1
) -> void:
	var ctrl := _ctrl()
	if _applying or ctrl == null or ctrl.level == null or ctrl.offer.enclosed:
		return
	var before := capture_atmosphere(ctrl.level)
	var clean := RenderStyle.sanitize_look(look)
	ctrl.level.environment_preset = preset
	ctrl.level.environment_overrides = overrides.duplicate(true)
	ctrl.level.look = clean
	ctrl.get_environment_manager().apply_environment_and_look(preset, overrides, clean)
	_sync_cave_view(ctrl)
	var gm := ctrl.game_map()
	if is_instance_valid(gm):
		gm.apply_weather_overrides(ctrl.level.weather.to_dict(), clean)
	var after := capture_atmosphere(ctrl.level)
	_record_atmosphere(ctrl, before, after, "Change atmosphere", "", now_ms)
	ctrl.mark_edited()


## Applies sun `settings` live and records a coalesced undoable entry (dragging a sun-angle or
## time-of-day slider creates one undo step).
func apply_sun(settings: SunSettings, now_ms: int = -1) -> void:
	var ctrl := _ctrl()
	if _applying or ctrl == null or ctrl.level == null or settings == null:
		return
	var before := capture_atmosphere(ctrl.level)
	ctrl.level.visual_settings.sun = settings.copy_settings()
	ctrl.get_environment_manager().apply_sun_settings(settings)
	_sync_cave_view(ctrl)
	var gm := ctrl.game_map()
	if is_instance_valid(gm):
		gm.apply_weather_overrides(ctrl.level.weather.to_dict(), ctrl.level.look)
	var after := capture_atmosphere(ctrl.level)
	_record_atmosphere(ctrl, before, after, "Adjust sun", KEY_SUN, now_ms)
	ctrl.mark_edited()


## Applies weather `overrides` live and records a coalesced undoable entry.
func apply_weather(overrides: Dictionary, now_ms: int = -1) -> void:
	var ctrl := _ctrl()
	if _applying or ctrl == null or ctrl.level == null:
		return
	var before := capture_atmosphere(ctrl.level)
	ctrl.level.weather = WeatherSettings.from_dict(overrides)
	ctrl.get_environment_manager().apply_weather_settings(overrides, ctrl.level.look)
	var gm := ctrl.game_map()
	if is_instance_valid(gm):
		gm.apply_weather_overrides(overrides, ctrl.level.look)
	var after := capture_atmosphere(ctrl.level)
	_record_atmosphere(ctrl, before, after, "Adjust weather", KEY_WEATHER, now_ms)
	ctrl.mark_edited()


## Updates map name live on `level` and `GameMap`, recording a coalesced undoable entry so typing
## a title creates one undo step and Ctrl+Z/Ctrl+Y restores both `level.level_name` and title UI.
func apply_name(raw_name: String, now_ms: int = -1) -> void:
	var ctrl := _ctrl()
	if _applying or ctrl == null:
		return
	var after := ctrl.panel.get_map_name() if ctrl.panel != null else _normalized_name(raw_name)
	var gm := ctrl.game_map()
	if is_instance_valid(gm):
		gm.active_map_name = after
	if ctrl.level == null:
		return
	var before := ctrl.level.level_name
	if after == before:
		return
	ctrl.level.level_name = after
	(
		ctrl
		. history
		. record_coalesced(
			{
				"label": "Rename map",
				"undo": _restore_name.bind(before),
				"redo": _restore_name.bind(after),
				"bytes": before.length() + after.length(),
				"merge_before": before,
				"merge_after": after,
			},
			KEY_NAME,
			NAME_MERGE_MS,
			now_ms
		)
	)
	if ctrl.is_session_open():
		ctrl.mark_edited()


## Connects `panel`'s Atmosphere card and map name pebble signals to this history owner.
func connect_panel(panel: AuthoringPanel) -> void:
	if panel == null:
		return
	var card := panel.atmosphere_card()
	if card != null:
		card.look_changed.connect(apply_look)
		card.environment_changed.connect(apply_environment)
		card.atmosphere_changed.connect(apply_atmosphere)
		card.sun_changed.connect(apply_sun)
		card.weather_changed.connect(apply_weather)
	panel.name_changed.connect(apply_name)
	panel.name_pebble().rename_finished.connect(seal_name)


## Seals an active name coalescing entry (called when inline rename commits via Enter/blur).
func seal_name() -> void:
	var ctrl := _ctrl()
	if ctrl != null and ctrl.history != null:
		ctrl.history.seal_coalescing()


func _record_atmosphere(
	ctrl: AuthoringController,
	before: Dictionary,
	after: Dictionary,
	label: String,
	merge_key: String,
	now_ms: int
) -> void:
	if same_atmosphere(before, after):
		return
	var entry := {
		"label": label,
		"undo": _restore_atmosphere.bind(before),
		"redo": _restore_atmosphere.bind(after),
		"bytes": JSON.stringify(before).length() + JSON.stringify(after).length(),
		"merge_before": before,
		"merge_after": after,
	}
	if merge_key != "":
		ctrl.history.record_coalesced(entry, merge_key, SLIDER_MERGE_MS, now_ms)
	else:
		ctrl.history.record(entry)


func _restore_atmosphere(snap: Dictionary) -> void:
	var ctrl := _ctrl()
	if ctrl == null or ctrl.level == null or snap.is_empty():
		return
	_applying = true
	var look := RenderStyle.sanitize_look(snap.get("look", {}))
	var preset := String(snap.get("environment_preset", ""))
	var overrides: Dictionary = (snap.get("environment_overrides", {}) as Dictionary).duplicate(
		true
	)
	var sun := SunSettings.from_dict(snap.get("sun", {}) as Dictionary)
	var weather_dict: Dictionary = (snap.get("weather", {}) as Dictionary).duplicate(true)
	var weather := WeatherSettings.from_dict(weather_dict)

	ctrl.level.look = look
	ctrl.level.environment_preset = preset
	ctrl.level.environment_overrides = overrides
	ctrl.level.visual_settings.sun = sun
	ctrl.level.weather = weather

	var env := ctrl.get_environment_manager()
	env.apply_environment_and_look(preset, overrides, look)
	env.apply_sun_settings(sun)
	env.apply_weather_settings(weather_dict, look)
	_sync_cave_view(ctrl)
	var gm := ctrl.game_map()
	if is_instance_valid(gm):
		gm.apply_weather_overrides(weather_dict, look)
	if ctrl.panel != null and ctrl.panel.atmosphere_card() != null:
		ctrl.panel.atmosphere_card().initialize(ctrl.level, env.get_map_environment_config())
	_applying = false


func _restore_name(target_name: String) -> void:
	var ctrl := _ctrl()
	if ctrl == null or ctrl.level == null:
		return
	_applying = true
	ctrl.level.level_name = target_name
	var gm := ctrl.game_map()
	if is_instance_valid(gm):
		gm.active_map_name = target_name
	if ctrl.panel != null:
		ctrl.panel.set_map_name(target_name)
	_applying = false


static func _sync_cave_view(ctrl: AuthoringController) -> void:
	var view := CaveView.of_map(ctrl.map_root)
	if view != null:
		view.connect_environment(ctrl.get_environment_manager())


static func _normalized_name(raw_name: String) -> String:
	var trimmed := raw_name.strip_edges()
	return trimmed if trimmed != "" else NewMap.DEFAULT_NAME
