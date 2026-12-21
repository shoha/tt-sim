class_name WaterPane
extends LevelEditPane

## Live water tuning for Painted mode (`painter_water.gdshader`): Motion presets (`Still`,
## `Gentle`, `Lively`, `Rough`, with `Custom` derived by value matching) plus the five live
## Painted water uniforms (`wave_speed`, `foam_strength`, `flow_strength`,
## `foam_edge_sensitivity`, `disturbance_ripple_radius`). Dead Classic water controls (Look
## style, Color palettes, Clarity, refraction/caustics/specular) are removed because PainterWater
## owns water tones from the sheet.

signal water_changed(overrides: Dictionary)

const MOTION_TILES := [
	["still", "Still", "leaf"],
	# One low swell: the plain cloud names Weather on the play row (UI_TASTE).
	["gentle", "Gentle", "water-gentle"],
	["lively", "Lively", "wind"],
	["rough", "Rough", "tornado"],
	["custom", "Custom", "adjustments"],
]
## Defaults' tooltip: Water's takes the card back to the default water, not the map's look.
const DEFAULTS_TIP := "Back to the default water"
## The live motion uniforms declared by painter_water.gdshader.
## [label, WaterSettings key, min, max, step, hint_low, hint_high]
const MOTION_ROWS := [
	["Speed", "wave_speed", 0.0, 3.0, 0.05, "Still", "Rushing"],
	["Foam", "foam_strength", 0.0, 2.0, 0.05, "None", "Frothy"],
	["Current", "flow_strength", 0.0, 2.0, 0.05, "None", "Strong"],
]
## Live shoreline and token-disturbance uniforms declared by painter_water.gdshader.
const DETAIL_ROWS := [
	["Edge foam cutoff", "foam_edge_sensitivity", 0.5, 5.0, 0.1, "Every bank", "Rocks only"],
	["Ripple reach", "disturbance_ripple_radius", 0.3, 3.0, 0.05, "Tight", "Wide"],
]
const LIVE_KEYS: Array[String] = [
	"wave_speed",
	"foam_strength",
	"flow_strength",
	"foam_edge_sensitivity",
	"disturbance_ripple_radius",
]
const LIVE_MOTION_KEYS: Array[String] = ["wave_speed", "foam_strength", "flow_strength"]

var _water: WaterSettings = WaterSettings.default()
var _motion_tiles: TileRow
var _rows: Dictionary = {}
var _clear_button: Button


func _build() -> void:
	_clear_button = _add_look_heading("Water")
	_clear_button.tooltip_text = DEFAULTS_TIP
	_clear_button.pressed.connect(_on_defaults_pressed)

	var motion_field := _add_tile_field("Motion", MOTION_TILES)
	_motion_tiles = motion_field.tiles
	_motion_tiles.selection_changed.connect(_on_motion_selected)

	_add_float_rows(MOTION_ROWS, self)

	var body := _add_foldout().body
	_add_float_rows(DETAIL_ROWS, body)
	_sync_tiles()


func load_state(state: LevelVisualState) -> void:
	_water = state.water.copy_settings()
	_sync_rows()
	_sync_tiles()
	_sync_defaults()


func write_state(state: LevelVisualState) -> void:
	state.water = _water.copy_settings()


func _add_float_rows(specs: Array, parent: Node) -> void:
	for spec in specs:
		var key: String = spec[1]
		var row := _add_row(
			spec[0],
			spec[2],
			spec[3],
			spec[4],
			_water.get(key),
			{"parent": parent, "hint_low": spec[5], "hint_high": spec[6]}
		)
		row.value_changed.connect(_on_row_changed.bind(key))
		_rows[key] = row


## Push every working value into its row without emitting.
func _sync_rows() -> void:
	for key in _rows:
		_rows[key].set_value_no_signal(_water.get(key))


func _sync_tiles() -> void:
	var id := _matching_live_motion()
	var is_custom := id == WaterPresets.CUSTOM_KEY
	_motion_tiles.set_tile_visible(StringName(WaterPresets.CUSTOM_KEY), is_custom)
	_motion_tiles.select(StringName(id))


## Match against WaterPresets.MOTIONS on the live Painted water motion keys so legacy Classic
## ripple fields never force a Custom badge when Speed, Foam and Current match a preset.
func _matching_live_motion() -> String:
	for id: String in WaterPresets.MOTIONS:
		var values: Dictionary = WaterPresets.MOTIONS[id]
		var matches := true
		for key in LIVE_MOTION_KEYS:
			if not is_equal_approx(float(_water.get(key)), float(values[key])):
				matches = false
				break
		if matches:
			return id
	return WaterPresets.CUSTOM_KEY


func _emit() -> void:
	_sync_defaults()
	water_changed.emit(_water.to_dict())
	changed.emit()


## Defaults is able while any live water parameter differs from WaterSettings.default().
func _sync_defaults() -> void:
	var defaults := WaterSettings.default()
	var differs := false
	for key in LIVE_KEYS:
		if not is_equal_approx(float(_water.get(key)), float(defaults.get(key))):
			differs = true
			break
	show_look_clear(_clear_button, differs)


## Defaults: reset live water parameters to default values.
func _on_defaults_pressed() -> void:
	_water = WaterSettings.default()
	_sync_rows()
	_sync_tiles()
	_emit()


func _on_motion_selected(id: StringName) -> void:
	var key := String(id)
	if key == WaterPresets.CUSTOM_KEY or not WaterPresets.MOTIONS.has(key):
		return
	_water.apply_group(WaterPresets.MOTIONS[key])
	_sync_rows()
	_sync_tiles()
	_emit()


func _on_row_changed(value: float, key: String) -> void:
	_water.set(key, value)
	_sync_tiles()
	_emit()
