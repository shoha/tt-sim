class_name AuthoringPaintTiles
extends RefCounted

## The Paint pane's tiles, kept apart from authoring_panel.gd.
##
## One TileField per surface role (Ground, Built, Rock: AuthoringPanel.PAINT_GROUPS) of palette
## surface swatches, one selection across the groups, built once by ensure_tiles() (the controller
## calls it under the loading screen, through AuthoringPanel.ensure_paint_tiles). The swatches can
## warm up on workers as an open begins (start_swatches, SwatchTextures). The Built tiles are
## ordered for the map (order_tiles): the path surfaces of the biomes on it first, then the rest in
## palette order. The Ground tiles lead with the map biomes' own ground by coverage (biome_grounds);
## until the author picks a surface, the first of those is the one selected.
##
## The panel keeps the fields (AuthoringPanel.paint_fields, filled by AuthoringPanes.paint) and the
## public Paint functions its callers use, which call these; this keeps the tile buttons and the
## surface picked, and emits the panel's paint_selected.

## Paint tile buttons by surface, and the tooltip each has when it can be picked.
var _tiles: Dictionary = {}
var _tooltips: Dictionary = {}
var _surface: String = LibraryBindings.paint_default()
## True once the author picked a Paint tile; until then ordering may change the default.
var _picked: bool = false
## The biomes the Built tiles were last ordered for (order_tiles).
var _order_biomes: PackedStringArray = PackedStringArray()
var _panel: AuthoringPanel


func _init(panel: AuthoringPanel) -> void:
	_panel = panel


## Pre-populates procedural Paint swatches ahead of ensure_tiles().
func warm_swatches_async(_tree: SceneTree, is_superseded: Callable) -> void:
	if _tiles.is_empty() and not is_superseded.call():
		start_swatches()


## Paints the procedural Paint swatches into SwatchTextures' cache (no file I/O).
func start_swatches() -> void:
	if _tiles.is_empty():
		var root := _panel.palette_root
		var names := SwatchTextures.paint_surfaces(AuthoringPanel.PAINT_GROUPS, root)
		SwatchTextures.warm_surfaces(names, AuthoringPanel.PAINT_THUMB_PX, root)


## Builds the Paint tiles once (palette surfaces by role, procedural swatches from surface.json).
## Safe to call again.
func ensure_tiles() -> void:
	if not _tiles.is_empty():
		return
	var root := _panel.palette_root
	for group in AuthoringPanel.PAINT_GROUPS:
		var field: TileField = _panel.paint_fields[group.role]
		var role_caption := String(group.caption)
		for surface in PaletteLibrary.surfaces_with_role(String(group.role), root):
			var label := surface_label(surface)
			var tooltip := paint_tooltip(surface, String(group.role))
			var tile := field.tiles.add_tile(
				tile_id(surface),
				label,
				"",
				tooltip,
				SwatchTextures.surface_swatch(surface, AuthoringPanel.PAINT_THUMB_PX, root)
			)
			# A round swatch frame round the albedo crop, with the ink ring when picked.
			SwatchFrame.attach(tile)
			_tiles[surface] = tile
			_tooltips[surface] = tooltip
			if _panel.paint_filter != null:
				_panel.paint_filter.register_item(surface, label)
				_panel.register_paint_search(surface, "%s %s %s" % [label, surface, role_caption])
	select_surface(_surface)
	_apply_order()
	if _panel.paint_filter != null:
		_panel.paint_filter.refresh_strip()
		_panel.apply_paint_filter()


## Orders the Built tiles for a map with the palette biomes `biome_ids` on it (see the header); a
## no-op when they are unchanged. Returns true when the selected surface changed because the author
## has not picked one yet (the caller hands it to the brush).
func order_tiles(biome_ids: PackedStringArray) -> bool:
	if biome_ids == _order_biomes:
		return false
	_order_biomes = biome_ids.duplicate()
	var before := _surface
	_apply_order()
	return _surface != before


func _apply_order() -> void:
	if _tiles.is_empty():
		return
	var root := _panel.palette_root
	var field: TileField = _panel.paint_fields.get("built")
	var built := PaletteLibrary.surfaces_with_role("built", root)
	var order := paint_order(built, _order_biomes, root)
	for index in order.size():
		var tile: Button = _tiles.get(order[index])
		if tile != null:
			field.tiles.move_child(tile, index)
	# The Ground group leads the pane, and the map biomes' own ground leads it.
	var ground: TileField = _panel.paint_fields.get("ground")
	var lead := 0
	for surface in biome_grounds(_order_biomes, root):
		var tile: Button = _tiles.get(surface)
		if ground != null and tile != null and tile.get_parent() == ground.tiles:
			ground.tiles.move_child(tile, lead)
			lead += 1
	# Until the author picks, the map's lead ground is the pick (Grass on a meadow, first and
	# ringed, where a default Dirt track would stand out of view), else its first path.
	if not _picked:
		var grounds := biome_grounds(_order_biomes, root)
		var listed := listed_paths(built, _order_biomes, root)
		var pick := LibraryBindings.paint_default()
		for surface in grounds:
			if _tiles.has(surface):
				pick = surface
				break
		if pick == LibraryBindings.paint_default() and not listed.is_empty():
			pick = listed[0]
		select_surface(pick)


## The Built tiles' order for a map with `biome_ids` on it: every listed biome's path_surfaces, in
## biome order and deduplicated, then the other `built` surfaces in their own (palette) order. Only
## surfaces in `built` appear; with no paths listed it is `built`.
static func paint_order(
	built: Array[String], biome_ids: PackedStringArray, root: String
) -> Array[String]:
	var order := listed_paths(built, biome_ids, root)
	for surface in built:
		if not surface in order:
			order.append(surface)
	return order


## The ground surfaces of the palette biomes `biome_ids` by coverage, in biome order and
## deduplicated: each biome's ground_surface (the rest of its floor), then its ground_accents by
## their coverage, the widest first (the dominant ground leads the pane).
static func biome_grounds(biome_ids: PackedStringArray, root: String) -> Array[String]:
	var grounds: Array[String] = []
	for biome_id in biome_ids:
		var biome := PaletteLibrary.biome(biome_id, root)
		var accents: Array = (biome.get("ground_accents", []) as Array).duplicate()
		accents.sort_custom(
			func(a: Variant, b: Variant) -> bool:
				return (
					float((a as Dictionary).get("coverage", 0.0))
					> float((b as Dictionary).get("coverage", 0.0))
				)
		)
		var names: Array[String] = [String(biome.get("ground_surface", ""))]
		for accent: Variant in accents:
			if accent is Dictionary:
				names.append(String((accent as Dictionary).get("surface", "")))
		for surface in names:
			var ground := SurfaceStore.runtime_name(surface)
			if ground != "" and not ground in grounds:
				grounds.append(ground)
	return grounds


## The path surfaces `biome_ids` list (in biome order, deduplicated) that are in `built`.
static func listed_paths(
	built: Array[String], biome_ids: PackedStringArray, root: String
) -> Array[String]:
	var listed: Array[String] = []
	for biome_id in biome_ids:
		for surface in PaletteLibrary.path_surfaces(biome_id, root):
			if surface in built and not surface in listed:
				listed.append(surface)
	return listed


## A palette surface's readable name ("dirt_road_packed" -> "Dirt track"): the Paint tiles' labels
## and the history labels of Paint strokes. The name is the `label` in the surface's surface.json
## (SurfaceStore.label_of); a surface without one is its id spelled out.
static func surface_label(surface: String) -> String:
	var library_label := SurfaceStore.label_of(surface)
	if library_label != "":
		return library_label
	return AuthoringPanel.species_label(surface)


## A Paint tile's tooltip: the surface's name and what painting it does.
static func paint_tooltip(surface: String, role: String) -> String:
	var label := surface_label(surface)
	match role:
		"built":
			return "%s: a walkable built surface; clears the plants under it" % label
		"cliff":
			return "%s: rock; restyles a cliff face, or bares rock anywhere" % label
	return "%s: ground; covers walkable ground, rock faces stay rock" % label


## The tile id (and node name) of a Paint tile.
static func tile_id(surface: String) -> StringName:
	return StringName(AuthoringPanel.PAINT_TILE_PREFIX + surface)


## The surface of a Paint tile id, or "".
static func tile_surface(id: StringName) -> String:
	var text := String(id)
	var prefix := AuthoringPanel.PAINT_TILE_PREFIX
	return text.trim_prefix(prefix) if text.begins_with(prefix) else ""


## A Paint tile was picked in group row `source` (AuthoringPanes.paint connects it).
func on_tile(id: StringName, source: TileRow) -> void:
	# One selection across the groups: picking in one clears the others.
	for field: TileField in _panel.paint_fields.values():
		if field.tiles != source:
			field.tiles.select(&"")
	var surface := tile_surface(id)
	if surface != "":
		_surface = surface
		_picked = true
		if _panel.paint_filter != null:
			_panel.paint_filter.record_recent(surface)
		_panel.paint_selected.emit(surface)


## Selects a Paint tile without emitting paint_selected.
func select_surface(surface: String) -> void:
	_surface = surface
	for field: TileField in _panel.paint_fields.values():
		var id := tile_id(surface)
		field.tiles.select(id if field.tiles.has_tile(id) else &"")
	if _panel.paint_filter != null:
		_panel.paint_filter.set_current_item(surface)
	# A pick made in code (the map's lead ground, a stroke's undo) scrolls into view.
	if _panel.paint_window != null:
		_panel.paint_window.reveal_soon()


## The surface picked in the Paint pane.
func get_surface() -> String:
	return _surface


## Shows which Paint tiles can be picked: with every paint slot taken (`full_reason` not ""), the
## surfaces not in `in_use` are disabled and their tooltip says why; else all are enabled with their
## own tooltips.
func set_limits(full_reason: String, in_use: PackedStringArray) -> void:
	for surface in _tiles:
		var tile: Button = _tiles[surface]
		var blocked: bool = full_reason != "" and not surface in in_use
		tile.disabled = blocked
		tile.tooltip_text = full_reason if blocked else String(_tooltips[surface])
