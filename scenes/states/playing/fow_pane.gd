class_name FowPane
extends VBoxContainer

## GM Fog of War control pane for Play mode (`PlayHud.fow_card`).
##
## Built solely from theme-compliant primitives (`MenuHeader`, `CheckBox`, `PropertyRow`,
## `TileField`, `Button`, `Label`) with zero color literals or theme overrides, fitting cleanly
## inside `PlayHud.FOW_W` (340 px, well under the 480 px drawer-width cap) and keeping all button
## shadows clear inside `DrawerMarginRoomy`.

signal fow_enabled_toggled(enabled: bool)
signal preview_as_player_toggled(previewing: bool)
signal default_radius_changed(radius_m: float)
signal brush_mode_selected(mode: int)
signal brush_radius_changed(radius_m: float)
signal reveal_all_requested
signal reset_explored_requested

const TITLE := "Fog of War"
const SUMMARY := "Dynamic token vision and explored shroud."
const BRUSH_HINT := "Drag on the map to paint fog. Right-click or Esc ends the brush."
const TILE_REVEAL := &"fow_reveal"
const TILE_HIDE := &"fow_hide"
const BRUSH_TILE_SIZE := Vector2(64, 52)

var enable_check: CheckBox
var preview_check: CheckBox
var radius_row: PropertyRow
var brush_field: TileField
var brush_size_row: PropertyRow
var reveal_all_button: Button
var reset_button: Button

var _grid_cell_size: float = LevelData.DEFAULT_GRID_CELL_SIZE
var _display_unit: String = LevelData.DEFAULT_DISPLAY_UNIT
var _display_unit_per_cell: float = LevelData.DEFAULT_DISPLAY_UNIT_PER_CELL
var _updating := false


func _init() -> void:
	name = "FowPane"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	theme_type_variation = &"BoxContainerSpaced"


func _ready() -> void:
	var header := MenuHeader.new()
	header.name = "FowHeader"
	header.setup(TITLE, SUMMARY)
	add_child(header)

	enable_check = CheckBox.new()
	enable_check.name = "EnableFowCheck"
	enable_check.text = "Enable Fog of War"
	enable_check.tooltip_text = "Turn dynamic token vision and map shroud on or off"
	enable_check.toggled.connect(_on_enable_toggled)
	add_child(enable_check)

	preview_check = CheckBox.new()
	preview_check.name = "PreviewPlayerCheck"
	preview_check.text = "Preview as Player"
	preview_check.tooltip_text = "See strict unexplored shroud and hide unseen enemies as Players do"
	preview_check.toggled.connect(_on_preview_toggled)
	add_child(preview_check)

	radius_row = PropertyRow.new()
	radius_row.name = "DefaultVisionRadius"
	radius_row.label = "Default vision"
	radius_row.stacked = true
	radius_row.show_readout = true
	radius_row.min_value = VisibilityController.MIN_VISION_RADIUS_M
	radius_row.max_value = VisibilityController.MAX_VISION_RADIUS_M
	radius_row.step = 0.5
	radius_row.value = FowField.DEFAULT_VISION_RADIUS
	radius_row.hint_low = "Short"
	radius_row.hint_high = "Far"
	radius_row.formatter = _format_distance
	radius_row.value_changed.connect(_on_radius_changed)
	add_child(radius_row)

	brush_field = TileField.new()
	brush_field.name = "FowBrushField"
	brush_field.caption = "Manual fog brush"
	brush_field.tiles.multi_select = true
	brush_field.tiles.columns = 2
	brush_field.tiles.tile_min_size = BRUSH_TILE_SIZE
	brush_field.tiles.add_tile(TILE_REVEAL, "Reveal", "sun", "Paint to manually reveal fog")
	brush_field.tiles.add_tile(
		TILE_HIDE, "Hide", "cloud-fog", "Paint to shroud explored areas back to unexplored"
	)
	brush_field.tiles.tile_toggled.connect(_on_brush_tile_toggled)
	add_child(brush_field)

	brush_size_row = PropertyRow.new()
	brush_size_row.name = "FowBrushRadius"
	brush_size_row.label = "Brush radius"
	brush_size_row.stacked = true
	brush_size_row.show_readout = true
	brush_size_row.min_value = VisibilityController.MIN_BRUSH_RADIUS_M
	brush_size_row.max_value = VisibilityController.MAX_BRUSH_RADIUS_M
	brush_size_row.step = 0.25
	brush_size_row.value = VisibilityController.DEFAULT_BRUSH_RADIUS_M
	brush_size_row.hint_low = "Small"
	brush_size_row.hint_high = "Wide"
	brush_size_row.formatter = _format_distance
	brush_size_row.value_changed.connect(_on_brush_radius_changed)
	add_child(brush_size_row)

	var hint := Label.new()
	hint.name = "FowBrushHint"
	hint.text = BRUSH_HINT
	hint.theme_type_variation = &"Caption"
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.custom_minimum_size = Vector2(1, 0)
	hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(hint)

	var actions := HBoxContainer.new()
	actions.name = "FowQuickActions"
	actions.mouse_filter = Control.MOUSE_FILTER_IGNORE
	actions.theme_type_variation = &"BoxContainerSnug"
	add_child(actions)

	reveal_all_button = Button.new()
	reveal_all_button.name = "RevealAllButton"
	reveal_all_button.text = "Reveal All"
	reveal_all_button.icon = IconButton.load_icon("sun")
	reveal_all_button.theme_type_variation = &"Secondary"
	reveal_all_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	reveal_all_button.tooltip_text = "Mark the entire map as explored"
	reveal_all_button.pressed.connect(reveal_all_requested.emit)
	actions.add_child(reveal_all_button)

	reset_button = Button.new()
	reset_button.name = "ResetExploredButton"
	reset_button.text = "Reset Fog"
	reset_button.icon = IconButton.load_icon("restore")
	reset_button.theme_type_variation = &"Secondary"
	reset_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	reset_button.tooltip_text = "Clear all explored fog back to unexplored"
	reset_button.pressed.connect(reset_explored_requested.emit)
	actions.add_child(reset_button)

	_sync_disabled_states()


## Updates distance unit display formatting from the active level's scale settings.
func configure_scale(
	grid_cell_size: float, display_unit: String, display_unit_per_cell: float
) -> void:
	_grid_cell_size = grid_cell_size
	_display_unit = display_unit
	_display_unit_per_cell = display_unit_per_cell
	if radius_row != null:
		radius_row.set_value_no_signal(radius_row.value)
	if brush_size_row != null:
		brush_size_row.set_value_no_signal(brush_size_row.value)


## Updates all pane controls silently to match controller state.
func sync_state(
	enabled: bool, previewing: bool, default_radius_m: float, brush_mode: int, brush_radius_m: float
) -> void:
	_updating = true
	if enable_check != null:
		enable_check.set_pressed_no_signal(enabled)
	if preview_check != null:
		preview_check.set_pressed_no_signal(previewing)
	if radius_row != null:
		radius_row.set_value_no_signal(default_radius_m)
	if brush_field != null:
		brush_field.tiles.set_tile_on(
			TILE_REVEAL, brush_mode == VisibilityController.BrushMode.REVEAL
		)
		brush_field.tiles.set_tile_on(TILE_HIDE, brush_mode == VisibilityController.BrushMode.HIDE)
	if brush_size_row != null:
		brush_size_row.set_value_no_signal(brush_radius_m)
	_updating = false
	_sync_disabled_states()


func _sync_disabled_states() -> void:
	var on := enable_check != null and enable_check.button_pressed
	if preview_check != null:
		preview_check.disabled = not on
	if reveal_all_button != null:
		reveal_all_button.disabled = not on
	if reset_button != null:
		reset_button.disabled = not on


func _on_enable_toggled(on: bool) -> void:
	_sync_disabled_states()
	if not _updating:
		fow_enabled_toggled.emit(on)


func _on_preview_toggled(on: bool) -> void:
	if not _updating:
		preview_as_player_toggled.emit(on)


func _on_radius_changed(value: float) -> void:
	if not _updating:
		default_radius_changed.emit(value)


func _on_brush_radius_changed(value: float) -> void:
	if not _updating:
		brush_radius_changed.emit(value)


func _on_brush_tile_toggled(id: StringName, on: bool) -> void:
	if _updating:
		return
	var next_mode := VisibilityController.BrushMode.NONE
	if on:
		if id == TILE_REVEAL:
			next_mode = VisibilityController.BrushMode.REVEAL
			brush_field.tiles.set_tile_on(TILE_HIDE, false)
		elif id == TILE_HIDE:
			next_mode = VisibilityController.BrushMode.HIDE
			brush_field.tiles.set_tile_on(TILE_REVEAL, false)
	brush_mode_selected.emit(next_mode)


func _format_distance(meters: float) -> String:
	return ScaleUtils.format_distance(
		meters, _grid_cell_size, _display_unit_per_cell, _display_unit
	)
