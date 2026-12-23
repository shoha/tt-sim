class_name SkyPane
extends LevelEditPane

## Shared Atmosphere pane (Season, Tone/Realm preset, and Fog) used by both Gameplay's Visuals
## drawer (`LevelEditPanel`) and Level Creator (`AuthoringAtmosphereCard`).
##
## Season (`Summer` / `Autumn` / `Winter`) writes `LevelData.look["mood"]` directly via
## [signal look_changed], decoupled from Time of Day and Weather. Tone/Realm presets live on the
## shared EnvironmentEditModel alongside Fog (`fog_enabled`, `fog_density`, and Advanced
## `fog_light_energy`, `fog_height`, `fog_height_density`). Dead Classic controls (HDRI sky
## tiles, background/ambient/fog colors overwritten by PainterScene) are removed.

signal look_changed(look: Dictionary)
## Emitted when a single interaction changes both Tone preset and Season look (e.g. picking a
## season after a non-season realm, or selecting a realm over an explicit season) so hosts repaint
## once atomically instead of flashing an intermediate state.
signal atmosphere_changed(preset: String, overrides: Dictionary, look: Dictionary)

const FOG_KEYS := ["fog_enabled", "fog_density"]
const ENCLOSED_SEASON_NOTE := "Underground maps do not have outdoor seasons."

var _model: EnvironmentEditModel
var _look: Dictionary = {}
var _has_map_defaults: bool = false
var _season_picker: SeasonPicker
var _season_caption: Label
var _preset_row: PropertyRow
var _preset_dropdown: OptionButton
var _clear_button: Button
var _preset_caption: Label
var _sky_style_row: PropertyRow
var _sky_style_dropdown: OptionButton
var _fog_row: PropertyRow
var _fog_energy_row: PropertyRow
var _fog_height_row: PropertyRow
var _fog_height_density_row: PropertyRow


func set_model(model: EnvironmentEditModel) -> void:
	_model = model
	_model.changed.connect(_on_model_changed)
	_model.reloaded.connect(_sync_from_model)


func _build() -> void:
	_clear_button = _add_look_heading("Atmosphere")
	_clear_button.pressed.connect(_on_clear_pressed)

	_season_picker = SeasonPicker.new()
	_season_picker.season_selected.connect(_on_season_selected)
	add_child(_season_picker)
	_season_caption = _add_note("")

	_preset_row = _add_row("Tone", 0.0, 1.0, 1.0, 0.0, {"show_slider": false})
	_preset_dropdown = OptionButton.new()
	# Sized to the pane, not to its longest preset: fitted, "Outdoor Day" and its swatch
	# widened the whole pane 14 px past the drawer's margin at 720p.
	_preset_dropdown.fit_to_longest_item = false
	_preset_dropdown.clip_text = true
	_preset_dropdown.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_preset_dropdown.item_selected.connect(_on_preset_selected)
	_preset_row.set_control(_preset_dropdown)
	_preset_caption = _add_note("")
	_populate_presets(false)

	_sky_style_row = _add_row("Sky style", 0.0, 1.0, 1.0, 0.0, {"show_slider": false})
	_sky_style_dropdown = OptionButton.new()
	_sky_style_dropdown.name = "SkyStyleOption"
	_sky_style_dropdown.fit_to_longest_item = false
	_sky_style_dropdown.clip_text = true
	_sky_style_dropdown.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_sky_style_dropdown.item_selected.connect(_on_sky_style_selected)
	_sky_style_row.set_control(_sky_style_dropdown)
	_populate_sky_styles()

	_fog_row = _add_row(
		"Fog",
		0.0001,
		0.1,
		0.0001,
		0.01,
		{
			"show_check": true,
			"check_text": "On",
			"exp_edit": true,
			"allow_greater": true,
			"hint_low": "Thin",
			"hint_high": "Thick",
		}
	)
	_fog_row.toggled.connect(_on_override_toggle.bind("fog_enabled"))
	_fog_row.value_changed.connect(_on_override_value.bind("fog_density"))
	_fog_row.reset_requested.connect(_on_reset_requested.bind(FOG_KEYS))

	var foldout := _add_foldout()
	var body := foldout.body
	_fog_energy_row = _add_row(
		"Fog energy",
		0.0,
		2.0,
		0.01,
		1.0,
		{"allow_greater": true, "parent": body, "hint_low": "Dim", "hint_high": "Bright"}
	)
	_fog_energy_row.value_changed.connect(_on_override_value.bind("fog_light_energy"))
	_fog_energy_row.reset_requested.connect(_on_reset_requested.bind(["fog_light_energy"]))
	_fog_height_row = _add_row(
		"Fog height",
		-10.0,
		10.0,
		0.1,
		0.0,
		{
			"allow_greater": true,
			"allow_lesser": true,
			"parent": body,
			"hint_low": "Low",
			"hint_high": "High",
		}
	)
	_fog_height_row.value_changed.connect(_on_override_value.bind("fog_height"))
	_fog_height_row.reset_requested.connect(_on_reset_requested.bind(["fog_height"]))
	_fog_height_density_row = _add_row(
		"Fog falloff",
		0.0,
		10.0,
		0.01,
		0.0,
		{
			"allow_greater": true,
			"parent": body,
			"hint_low": "Low",
			"hint_high": "High",
			"tooltip": "How quickly the fog thins with height",
		}
	)
	_fog_height_density_row.value_changed.connect(_on_override_value.bind("fog_height_density"))
	_fog_height_density_row.reset_requested.connect(
		_on_reset_requested.bind(["fog_height_density"])
	)


func _populate_presets(has_map_defaults: bool) -> void:
	_has_map_defaults = has_map_defaults
	_preset_dropdown.clear()
	var idx := 0
	var no_preset_text := EnvironmentPresets.display_name("") if has_map_defaults else "No preset"
	var no_preset_tooltip := (
		"Use the map's embedded lighting"
		if has_map_defaults
		else "Engine defaults, no preset applied"
	)
	_preset_dropdown.add_item(no_preset_text, idx)
	_preset_dropdown.set_item_tooltip(idx, no_preset_tooltip)
	_preset_dropdown.set_item_metadata(idx, "")
	idx += 1
	for group in EnvironmentPresets.PRESET_GROUPS:
		_preset_dropdown.add_separator(group)
		idx += 1
		for preset_name in EnvironmentPresets.PRESET_GROUPS[group]:
			_preset_dropdown.add_item(EnvironmentPresets.display_name(preset_name), idx)
			_preset_dropdown.set_item_icon(idx, SwatchTextures.preset_swatch(preset_name))
			_preset_dropdown.set_item_tooltip(
				idx, EnvironmentPresets.get_preset_description(preset_name)
			)
			_preset_dropdown.set_item_metadata(idx, preset_name)
			idx += 1


func _populate_sky_styles() -> void:
	_sky_style_dropdown.clear()
	for i in range(RenderStyle.SKY_STYLES.size()):
		var style_id: String = RenderStyle.SKY_STYLES[i]
		_sky_style_dropdown.add_item(String(RenderStyle.SKY_STYLE_LABELS[style_id]), i)
		_sky_style_dropdown.set_item_tooltip(
			i, String(RenderStyle.SKY_STYLE_DESCRIPTIONS[style_id])
		)
		_sky_style_dropdown.set_item_metadata(i, style_id)


## Called by the panel from initialize(): the map may carry its own
## environment ("Map Defaults" preset).
func set_map_options(has_map_defaults: bool, _has_map_sky: bool = false) -> void:
	_populate_presets(has_map_defaults)
	_sync_from_model()


func load_state(state: LevelVisualState) -> void:
	_look = RenderStyle.sanitize_look(state.look)
	_sync_from_model()


func write_state(state: LevelVisualState) -> void:
	state.environment_preset = _model.preset
	state.environment_overrides = _model.overrides.duplicate()
	state.look = RenderStyle.sanitize_look(_look)


func _sync_from_model() -> void:
	if not _model or not is_node_ready():
		return
	_sync_season()
	_sync_sky_style()
	OptionButtonUtils.select_by_metadata(_preset_dropdown, _model.preset)
	# The dropdown ellipsizes a long name in the pane; its tooltip says it whole.
	var picked := _preset_dropdown.selected
	_preset_dropdown.tooltip_text = _preset_dropdown.get_item_text(picked) if picked >= 0 else ""
	if _model.preset.is_empty():
		_preset_caption.text = (
			"The map's own lighting" if _has_map_defaults else "No preset: engine defaults"
		)
	else:
		_preset_caption.text = EnvironmentPresets.get_preset_description(_model.preset)
	var config := _model.resolve()
	_fog_row.set_checked_no_signal(config.get("fog_enabled", false))
	_fog_row.set_value_no_signal(config.get("fog_density", 0.01))
	_fog_row.overridden = _model.is_overridden(FOG_KEYS)
	_fog_energy_row.set_value_no_signal(config.get("fog_light_energy", 1.0))
	_fog_energy_row.overridden = _model.is_overridden(["fog_light_energy"])
	_fog_height_row.set_value_no_signal(config.get("fog_height", 0.0))
	_fog_height_row.overridden = _model.is_overridden(["fog_height"])
	_fog_height_density_row.set_value_no_signal(config.get("fog_height_density", 0.0))
	_fog_height_density_row.overridden = _model.is_overridden(["fog_height_density"])
	show_look_clear(_clear_button, not _model.overrides.is_empty())


func _sync_season() -> void:
	if _season_picker == null:
		return
	var enclosed := RenderStyle.is_enclosed_look(_look)
	_season_picker.set_seasons_enabled(not enclosed)
	if enclosed:
		_season_picker.select_season("")
		_season_caption.text = ENCLOSED_SEASON_NOTE
		return
	var active := RenderStyle.active_season(_look, _model.preset)
	_season_picker.select_season(active)
	if not active.is_empty():
		_season_caption.text = String(RenderStyle.SEASON_DESCRIPTIONS.get(active, ""))
	else:
		var tone := EnvironmentPresets.display_name(_model.preset)
		_season_caption.text = "Overridden by %s. Pick a season to switch back." % tone


func _sync_sky_style() -> void:
	if _sky_style_dropdown == null:
		return
	var enclosed := RenderStyle.is_enclosed_look(_look)
	_sky_style_dropdown.disabled = enclosed
	var style_id := RenderStyle.sky_style_of(_look)
	OptionButtonUtils.select_by_metadata(_sky_style_dropdown, style_id)
	_sky_style_dropdown.tooltip_text = (
		ENCLOSED_SEASON_NOTE if enclosed else String(RenderStyle.SKY_STYLE_DESCRIPTIONS[style_id])
	)


func _on_sky_style_selected(index: int) -> void:
	if RenderStyle.is_enclosed_look(_look):
		return
	var style_id := String(_sky_style_dropdown.get_item_metadata(index))
	_look = RenderStyle.with_sky_style(_look, style_id)
	_sync_sky_style()
	look_changed.emit(_look.duplicate())
	changed.emit()


func _on_season_selected(season: String) -> void:
	if RenderStyle.is_enclosed_look(_look):
		return
	_look = RenderStyle.with_mood(_look, season)
	var preset_mood := RenderStyle.mood_for_preset(_model.preset)
	var needs_preset_reset := (
		not RenderStyle.is_season_mood(preset_mood)
		or (preset_mood != RenderStyle.SEASON_SUMMER and preset_mood != season)
	)
	if needs_preset_reset:
		_model.preset = _season_reset_preset()
		_sync_from_model()
		atmosphere_changed.emit(_model.preset, _model.overrides.duplicate(), _look.duplicate())
	else:
		_sync_season()
		look_changed.emit(_look.duplicate())
	changed.emit()


## Clean outdoor preset to fall back to when switching from a non-season or mismatched Tone preset
## back to an outdoor Season, avoiding leftover Classic fog walls from presets like hell/swamp/crypt
## or from foggy embedded map defaults.
func _season_reset_preset() -> String:
	if _has_map_defaults:
		var default_fog := bool(_model.map_defaults.get("fog_enabled", false))
		var default_height_fog := float(_model.map_defaults.get("fog_height_density", 0.0))
		if not default_fog and is_zero_approx(default_height_fog):
			return ""
	return "outdoor_day"


func _on_model_changed(_preset: String, _overrides: Dictionary) -> void:
	_sync_from_model()


func _on_preset_selected(index: int) -> void:
	var new_preset: String = _preset_dropdown.get_item_metadata(index)
	var updated := _look
	if not RenderStyle.is_enclosed_look(_look):
		var preset_mood := RenderStyle.mood_for_preset(new_preset)
		if preset_mood == RenderStyle.SEASON_WINTER or preset_mood == RenderStyle.SEASON_AUTUMN:
			updated = RenderStyle.with_mood(_look, preset_mood)
		elif not RenderStyle.is_season_mood(preset_mood):
			# A non-season tone/realm preset (grimdark, dusk, Otherworld, editing, indoor)
			# clears an explicit outdoor season override so the chosen tone takes effect at once.
			updated = RenderStyle.with_mood(_look, "")
	if updated != _look:
		_look = updated
		_model.preset = new_preset
		_sync_from_model()
		atmosphere_changed.emit(_model.preset, _model.overrides.duplicate(), _look.duplicate())
	else:
		_model.set_preset(new_preset)
	changed.emit()
	if not _model.overrides.is_empty():
		UIManager.show_info("Preset changed. %d override(s) kept." % _model.overrides.size())


func _on_override_value(value: float, key: String) -> void:
	_model.set_override(key, value)
	changed.emit()


func _on_override_toggle(on: bool, key: String) -> void:
	_model.set_override(key, on)
	changed.emit()


func _on_reset_requested(keys: Array) -> void:
	if _model.erase_keys(keys):
		changed.emit()


func _on_clear_pressed() -> void:
	if _model.clear_all():
		UIManager.show_info(LOOK_CLEARED)
		changed.emit()
