class_name SeasonPicker
extends TileField

## Shared first-class Season selector (`Summer` / `Autumn` / `Winter`) used across New Map,
## Level Creator (`Authoring`), and Gameplay (`Playing`). Emits [signal season_selected] with
## one of RenderStyle.SEASONS (`"summer"`, `"autumn"`, `"winter"`); programmatic updates via
## [method select_season] and [method set_seasons_enabled] stay silent.

signal season_selected(season: String)

const DEFAULT_TILE_SIZE := Vector2(64, 48)
const ENCLOSED_TOOLTIP := "Underground maps do not have outdoor seasons"
## [season id, label, icon]
const TILES: Array[Array] = [
	[RenderStyle.SEASON_SUMMER, "Summer", "sun-filled"],
	[RenderStyle.SEASON_AUTUMN, "Autumn", "leaf"],
	[RenderStyle.SEASON_WINTER, "Winter", "snowflake"],
]

var _enabled: bool = true


func _init() -> void:
	super._init()
	name = "SeasonField"
	caption = "Season"
	tiles.columns = TILES.size()
	tiles.tile_min_size = DEFAULT_TILE_SIZE
	for spec: Array in TILES:
		var season_id: String = spec[0]
		tiles.add_tile(
			StringName(season_id),
			String(spec[1]),
			String(spec[2]),
			String(RenderStyle.SEASON_DESCRIPTIONS.get(season_id, ""))
		)
	tiles.selection_changed.connect(_on_tile_selected)


## Selects `season` (`"summer"` / `"autumn"` / `"winter"`) or clears selection (`""`) without
## emitting [signal season_selected].
func select_season(season: String) -> void:
	if RenderStyle.is_season_mood(season):
		tiles.select(StringName(season))
	else:
		tiles.clear_selection()


## The currently selected season id, or `""` when none is selected.
func selected_season() -> String:
	var id := String(tiles.selected)
	return id if RenderStyle.is_season_mood(id) else ""


## Enables or disables all three season tiles cleanly (used for enclosed/underground maps where
## outdoor season moods do not apply).
func set_seasons_enabled(enabled: bool, disabled_tip: String = ENCLOSED_TOOLTIP) -> void:
	_enabled = enabled
	for spec: Array in TILES:
		var season_id: String = spec[0]
		var id := StringName(season_id)
		tiles.set_tile_disabled(id, not enabled)
		tiles.set_tile_tooltip(
			id,
			String(RenderStyle.SEASON_DESCRIPTIONS.get(season_id, "")) if enabled else disabled_tip
		)


## Switches the season tiles to a single-line icon-beside-word form so they match compact 40 px
## text rows (such as NewMapDialog's Size tiles) without adding extra height on short canvases.
func set_compact_horizontal(tile_size: Vector2) -> void:
	tiles.tile_min_size = tile_size
	for child in tiles.get_children():
		if child is Button:
			var button := child as Button
			button.custom_minimum_size = tile_size
			button.vertical_icon_alignment = VERTICAL_ALIGNMENT_CENTER
			button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER


func _on_tile_selected(id: StringName) -> void:
	if not _enabled:
		return
	var season := String(id)
	if RenderStyle.is_season_mood(season):
		season_selected.emit(season)
