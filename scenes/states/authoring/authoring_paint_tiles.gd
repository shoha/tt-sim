class_name AuthoringPaintTiles
extends RefCounted

## The Paint pane's tiles, split out of authoring_panel.gd (UI build plan M0).
##
## One TileField per surface role (Ground, Built, Rock: AuthoringPanel.PAINT_GROUPS) of palette
## surface swatches, one selection across the groups, built once by ensure_tiles() (the controller
## calls it under the loading screen, through AuthoringPanel.ensure_paint_tiles). The swatches can
## warm up on workers as an open begins (start_swatches, SwatchTextures). The Built tiles are
## ordered for the map (order_tiles): the path surfaces of the biomes on it first, then the rest in
## palette order. The Ground tiles lead with the map biomes' own ground by coverage (biome_grounds);
## until the author picks a surface, the first of those is the one selected (ui-mix-build r5).
##
## The panel keeps the fields (AuthoringPanel.paint_fields, filled by AuthoringPanes.paint) and the
## public Paint functions its callers use, which call these; this keeps the tile buttons and the
## surface picked, and emits the panel's paint_selected.

## Paint tile buttons by surface, and the tooltip each has when it can be picked.
var _tiles: Dictionary = {}
var _tooltips: Dictionary = {}
## The Paint swatches' warm-up an open started (SwatchTextures.warm_start), {} when none.
var _swatch_job: Dictionary = {}
var _surface: String = LibraryBindings.paint_default()
## True once the author picked a Paint tile; until then ordering may change the default.
var _picked: bool = false
## The biomes the Built tiles were last ordered for (order_tiles).
var _order_biomes: PackedStringArray = PackedStringArray()
var _panel: AuthoringPanel


func _init(panel: AuthoringPanel) -> void:
	_panel = panel


## Collects start_swatches()'s warm-up ahead of ensure_tiles(), starting one if none.
func warm_swatches_async(tree: SceneTree, is_superseded: Callable) -> void:
	if _tiles.is_empty():
		if _swatch_job.is_empty():
			start_swatches()
		var job := _swatch_job
		_swatch_job = {}
		await SwatchTextures.warm_finish_async(job, tree, is_superseded)


## Starts the Paint swatches on workers as an open begins (SwatchTextures.warm_start, no bakes).
func start_swatches() -> void:
	if _tiles.is_empty():
		SwatchTextures.drop(_swatch_job)
		var root := _panel.palette_root
		var albedos := SwatchTextures.paint_albedos(AuthoringPanel.PAINT_GROUPS, root)
		_swatch_job = SwatchTextures.warm_start(albedos, AuthoringPanel.PAINT_THUMB_PX, root)


## Builds the Paint tiles once (palette surfaces by role, swatches from each surface's albedo; see
## the header). Safe to call again.
func ensure_tiles() -> void:
	if not _tiles.is_empty():
		return
	var root := _panel.palette_root
	var surfaces := PaletteLibrary.surfaces(root)
	for group in AuthoringPanel.PAINT_GROUPS:
		var field: TileField = _panel.paint_fields[group.role]
		for surface in PaletteLibrary.surfaces_with_role(String(group.role), root):
			var tooltip := paint_tooltip(surface, String(group.role))
			var tile := field.tiles.add_tile(
				tile_id(surface),
				surface_label(surface),
				"",
				tooltip,
				SwatchTextures.palette_thumbnail(
					surfaces.get(surface, {}).get("albedo", ""), AuthoringPanel.PAINT_THUMB_PX, root
				)
			)
			# The mix's round swatch frame round today's albedo crop, the ink ring when picked.
			SwatchFrame.attach(tile)
			_tiles[surface] = tile
			_tooltips[surface] = tooltip
	select_surface(_surface)
	_apply_order()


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
	# The Ground group leads the pane, and the map biomes' own ground leads it (ui-mix-build r4).
	var ground: TileField = _panel.paint_fields.get("ground")
	var lead := 0
	for surface in biome_grounds(_order_biomes, root):
		var tile: Button = _tiles.get(surface)
		if ground != null and tile != null and tile.get_parent() == ground.tiles:
			ground.tiles.move_child(tile, lead)
			lead += 1
	# Until the author picks, the map's lead ground is the pick (ui-mix-build r5: Grass on a meadow,
	# first and ringed, where a picked Dirt track stood out of view), else its first path.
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
## their coverage, the widest first (ui-mix-build r5: the dominant ground leads the pane).
static func biome_grounds(biome_ids: PackedStringArray, root: String) -> Array[String]:
	var grounds: Array[String] = []
	for biome_id in biome_ids:
		var biome := PaletteLibrary.biome(biome_id, root)
		var accents: Array = (biome.get("ground_accents", []) as Array).duplicate()
		accents.sort_custom(
			func(a: Variant, b: Variant) -> bool:
				return float((a as Dictionary).get("coverage", 0.0)) > float(
					(b as Dictionary).get("coverage", 0.0)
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
		_panel.paint_selected.emit(surface)


## Selects a Paint tile without emitting paint_selected.
func select_surface(surface: String) -> void:
	_surface = surface
	for field: TileField in _panel.paint_fields.values():
		var id := tile_id(surface)
		field.tiles.select(id if field.tiles.has_tile(id) else &"")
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
