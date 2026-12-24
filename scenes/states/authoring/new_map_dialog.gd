class_name NewMapDialog
extends AnimatedCanvasLayerPanel

## The one question before a new map opens in authoring mode: how big, what place to start
## from, and what shape. Three tile fields (size, starting biome from the palette thumbnails
## plus Bare ground, each a wide painted strip by BiomeThumbnail, landform from
## StartingLandform.KINDS) and nothing to type; the ground surface follows from the biome and
## is named under its tiles, as the landform's caption is under its own, so each choice
## explains itself where it is made. The enclosed places (a dungeon, a crypt) are Start-from
## choices like the open ones: picture tiles at the end of the same grid (an engine crop of a lit
## room of that place, ENCLOSED_TILE_DIR), so one tile is ever marked chosen and ten open places
## plus two enclosed ones fill the wide sheet's two lines. Picking one hides the Landform row and
## its caption, since such a map starts flat and filled with rock, and the ground caption says so
## in one line (enclosed_note); the row's box keeps its height, so the dialog does not jump, and
## the header stops asking for a shape. Create is the one primary action. On the
## smallest canvas (1280x720, 150% on 1080p) all three fields show without scrolling.
##
## Emits map_chosen({"size_ft", "biome_id", "landform", "seed"}) and closes; Cancel, the
## header's close button and Escape close without choosing. Root builds the map from the
## spec (NewMap).
##
## Short canvases (_fit_to_canvas): the 600 sheet is about 830 px tall, so on a canvas under
## WIDE_BELOW_PX (720p at Interface size Auto, 1080p at 130% and up) it takes the 960 width
## token and the biomes go six to a line, two lines instead of three, which keeps all three
## fields in view at 720p Auto. The fields also sit in a scroll region between the header and
## the footer, as tall as they are until the sheet would come closer than space_5 to the
## canvas edges (150% on a 16:9 window); then it stops there and the fields scroll, so Cancel
## and Create stay in view.
##
## One track: the size tiles take the biome columns (three of three on the 600 sheet, three
## of six on the 960), so a size tile is exactly as wide as a biome tile and
## never outweighs it, and the six landforms fill a line of the same columns on the 960
## sheet (two to a biome column on the 600). Six to a line, not five: five left the nine
## starting places one short of two full lines, and five columns put the landforms on a
## track of their own.

signal map_chosen(spec: Dictionary)
signal closed

const BARE_TILE := &"bare_ground"
## Preselected starting biome: a temperate forest reads as a place at once and suits most
## tabletop scenes. Falls back to the first palette biome, then to bare ground. The legacy value
## of the library `default_biome` (LibraryBindings.default_biome), which wins when a served
## library names one.
const DEFAULT_BIOME := "temperate_forest_summer_s1"
## Size tiles are words alone at control height: one shared grid icon on all three said
## nothing, and the 16 px it took kept the Landform row under the scroll fade at 150%.
const SIZE_TILE_SIZE := Vector2(96, 36)
## A starting place is a wide painted strip across its tile (BiomeThumbnail.strip), shrunk to
## fit the narrower tiles of the 960 sheet: a 64 px square in a 180 px tile read small. The
## height gives the strip and its label 72 px between the PictureTileFill's pads (4 px at the
## top, 7 at the bottom, which clears the pick ring), so a strip fills a 177 px tile edge to edge.
const BIOME_TILE_SIZE := Vector2(96, 83)
const BIOME_STRIP_PX := Vector2i(168, 56)
const BIOME_COLUMNS := 3
const BIOME_COLUMNS_WIDE := 6
## The sheet's width tokens (docs/UI_TASTE.md S5), and the canvas height under which the
## wide one is used (the 600 sheet needs about 946 px with Size + Season stacked).
const SHEET_WIDTH := 600.0
const WIDE_SHEET_WIDTH := 960.0
const WIDE_BELOW_PX := 960.0
const LANDFORM_TILE_SIZE := Vector2(80, 56)
const LANDFORM_PREFIX := "landform_"
## The enclosed places' tile pictures, `<place>.png` (the biome id's first word: dungeon, crypt):
## engine crops of a new map of that place in play (its seed room's walls on its own floor, the
## lamp's warm pool), cropped from a windowed render job's frame at BIOME_STRIP_PX with a painted
## strip's rounded corners. A place without one shows its rock ink (drawn_enclosed).
const ENCLOSED_TILE_DIR := "res://assets/enclosed_tiles/"
## Enclosed places New map does not offer yet, by the biome id's first word. A cave is carved with
## a cave brush (a rough rock wall, an uneven outline) that does not exist, and a crypt needs a look
## of its own (its floor and walls read as the dungeon's under the lamp's pool); carved with the
## Rooms tool and lit as they are, both are a dungeon under another name. Their biomes stay enclosed
## in the library; remove a place here (and give it a tile picture in assets/enclosed_tiles/) to
## offer it again (docs/systems/rooms.md "New map").
const HELD_BACK_PLACES: Array[String] = ["cave", "crypt"]
## The header's line, with and without the shape row (an enclosed place has no landform).
const SUBTITLE := "Pick a size, a place and a shape to start from."
const SUBTITLE_ENCLOSED := "Pick a size and a place to start from."
## The ground caption's one line for an enclosed place (enclosed_note), "%s" its name.
const ENCLOSED_NOTE := "A %s starts as solid rock. Drag across it to carve your first room."
const SIZE_HINTS := {
	100: "20 x 20 squares: a skirmish",
	150: "30 x 30 squares: room to maneuver",
	200: "40 x 40 squares: a whole battlefield",
	300: "60 x 60 squares: a sprawling region",
	400: "80 x 80 squares: an epic campaign map",
	NewMapSpec.SIZE_512M_FT: "336 x 336 squares (512 m): a massive open world",
}
const SEED_ERROR := "A seed must be a whole number (0 or greater). Leave blank for random."

var palette_root: String = PaletteLibrary.DEFAULT_ROOT
## What the library's New map card decided before Generate ({"size_ft", "depth_ft", "seed"},
## each optional; set before the dialog enters the tree). A size given here hides the Size
## field (the card's Advanced is where it is chosen) and the header names it; a seed is used
## instead of a fresh one.
var preset: Dictionary = {}
var header: MenuHeader
var size_field: TileField
var season_field: SeasonPicker
var biome_field: TileField
## One more field under `biome_field` for every library other than core that supplies a biome
## (LibraryGroups: alphabetical by name, its default biome first), each headed by the library's
## name. Empty while core is the only library, which leaves the dialog as it has always been.
var library_fields: Array[TileField] = []
## "Manage collections...", the quiet link at the footer's left (LibraryManager).
var manage_button: Button
var ground_caption: Label
var landform_field: TileField
var landform_caption: Label
var seed_box: VBoxContainer
var seed_row: HBoxContainer
var seed_edit: LineEdit
var seed_randomize_button: Button
var seed_error_label: Label
var template_box: HBoxContainer
var template_picker: OptionButton
var create_button: Button
var cancel_button: Button

var _size_ft: int = NewMap.DEFAULT_SIZE_FT
var _season: String = RenderStyle.SEASON_SUMMER
var _season_picked_by_user: bool = false
var _biome_id: String = NewMap.BARE_BIOME
var _landform: String = StartingLandform.DEFAULT
var _template: String = ""
var _applying_template: bool = false
## The landform a biome map goes back to after Bare ground switched the row to Flat, and
## whether the row still shows that automatic Flat (an author's own pick clears it).
var _biome_landform: String = StartingLandform.DEFAULT
var _auto_flat: bool = false
var _closing: bool = false
## The scroll region and the fields it holds.
var _scroll: ScrollContainer
var _fields: VBoxContainer
## Holds Size above Season+Seed: on the 960 wide sheet Size spans 6 columns matching biomes and
## Season + Seed share one compact row (3 + 3); on the 600 narrow sheet Size is 3 columns and
## Season/Seed stack vertically.
var _top_box: VBoxContainer
var _top_row: HBoxContainer
var _top_gap: Control
var _season_inline_label: Label
var _seed_caption_label: Label
var _seed_inline_label: Label
## Holds the starting-place fields, built again when the collections change.
var _biome_holder: VBoxContainer
## Holds the Landform row and its caption; while an enclosed place hides them it keeps their
## height (_shape_height), so the sheet does not jump.
var _shape_box: VBoxContainer
var _shape_height := 0.0

@onready var _body: VBoxContainer = %Body
@onready var _panel: PanelContainer = %PanelContainer


func _on_panel_ready() -> void:
	header = MenuHeader.new()
	header.name = "Header"
	header.setup("New map", SUBTITLE, true)
	header.close_requested.connect(_on_cancel_pressed)
	_body.add_child(header)
	_build_scroll()

	_top_box = VBoxContainer.new()
	_top_box.name = "TopFields"
	_top_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_top_box.theme_type_variation = &"BoxContainerSpaced"
	_fields.add_child(_top_box)

	size_field = TileField.new()
	size_field.name = "SizeField"
	size_field.caption = "Size"
	size_field.tiles.tile_min_size = SIZE_TILE_SIZE
	size_field.tiles.columns = BIOME_COLUMNS
	for feet in NewMapSpec.PRESET_SIZES_FT:
		size_field.tiles.add_tile(
			StringName("size_%d" % feet), NewMapSpec.size_label(feet), "", SIZE_HINTS.get(feet, "")
		)
	size_field.tiles.select(StringName("size_%d" % _size_ft))
	size_field.tiles.selection_changed.connect(_on_size_selected)
	_top_box.add_child(size_field)

	_top_row = HBoxContainer.new()
	_top_row.name = "TopRow"
	_top_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_top_row.theme_type_variation = &"BoxContainerSnug"
	_top_box.add_child(_top_row)

	_season_inline_label = Label.new()
	_season_inline_label.name = "SeasonInlineLabel"
	_season_inline_label.text = "Season"
	_season_inline_label.theme_type_variation = &"Caption"
	_season_inline_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_season_inline_label.visible = false
	_top_row.add_child(_season_inline_label)

	season_field = SeasonPicker.new()
	season_field.set_compact_horizontal(SIZE_TILE_SIZE)
	season_field.tiles.columns = BIOME_COLUMNS
	season_field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	season_field.season_selected.connect(_on_season_selected)
	_top_row.add_child(season_field)

	_top_gap = Control.new()
	_top_gap.name = "TopRowGap"
	_top_gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_top_gap.custom_minimum_size = Vector2(6.0, 0.0)
	_top_gap.visible = false
	_top_row.add_child(_top_gap)

	_build_template_box()
	_top_box.add_child(template_box)

	_build_seed_box()
	_top_box.add_child(seed_box)

	if preset.has("size_ft"):
		_size_ft = int(preset.size_ft)
		size_field.visible = false
		header.setup("New map", preset_caption(preset), true)

	# The starting places live in one holder so they can be built again when a collection is
	# added, switched or removed while the dialog is open (EventBus.foliage_library_changed).
	_biome_holder = VBoxContainer.new()
	_biome_holder.name = "BiomeFields"
	_biome_holder.theme_type_variation = &"BoxContainerSpaced"
	_fields.add_child(_biome_holder)
	_build_biome_fields("")
	_sync_season_for_biome()
	EventBus.foliage_library_changed.connect(_on_libraries_changed)
	# The ground the biome starts on, under its tiles as the landform's caption is under its.
	ground_caption = Label.new()
	ground_caption.name = "GroundCaption"
	ground_caption.theme_type_variation = &"Caption"
	_fields.add_child(ground_caption)
	_refresh_ground_caption()

	landform_field = TileField.new()
	landform_field.name = "LandformField"
	landform_field.caption = "Landform"
	landform_field.tiles.tile_min_size = LANDFORM_TILE_SIZE
	landform_field.tiles.columns = StartingLandform.KINDS.size()
	for kind in StartingLandform.KINDS:
		landform_field.tiles.add_tile(
			landform_tile(kind),
			String(StartingLandform.NAMES[kind]),
			"landform-" + kind,
			String(StartingLandform.CAPTIONS[kind])
		)
	_auto_flat = _biome_id == NewMap.BARE_BIOME
	_landform = StartingLandform.FLAT if _auto_flat else _biome_landform
	landform_field.tiles.select(landform_tile(_landform))
	landform_field.tiles.selection_changed.connect(_on_landform_selected)
	_shape_box = VBoxContainer.new()
	_shape_box.name = "ShapeBox"
	_shape_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_shape_box.theme_type_variation = &"BoxContainerSpaced"
	_shape_box.add_child(landform_field)
	_fields.add_child(_shape_box)

	landform_caption = Label.new()
	landform_caption.name = "LandformCaption"
	landform_caption.theme_type_variation = &"Caption"
	_shape_box.add_child(landform_caption)
	_refresh_landform_caption()

	var footer := HBoxContainer.new()
	footer.name = "Footer"
	footer.alignment = BoxContainer.ALIGNMENT_END
	footer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	footer.add_theme_constant_override("separation", 12)
	# Always in view, whatever the fields above scroll: the way to more places to start from.
	manage_button = Button.new()
	manage_button.name = "ManageLibraries"
	manage_button.text = "Manage %s..." % LibraryNames.lower(2)
	manage_button.icon = IconButton.load_icon("trees")
	manage_button.theme_type_variation = &"InlineAction"
	manage_button.tooltip_text = "Add, switch off or remove the places and plants you can start from"
	manage_button.pressed.connect(_on_manage_pressed)
	footer.add_child(manage_button)
	var gap := Control.new()
	gap.name = "FooterGap"
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.add_child(gap)
	cancel_button = _footer_button("CancelButton", "Cancel", &"Secondary", footer)
	cancel_button.pressed.connect(_on_cancel_pressed)
	create_button = _footer_button("CreateButton", "Create map", &"Primary", footer)
	create_button.pressed.connect(_on_create_pressed)
	_body.add_child(HSeparator.new())
	_body.add_child(footer)
	UIManager.register_overlay($ColorRect as Control)
	get_viewport().size_changed.connect(_fit_to_canvas)
	_fields.minimum_size_changed.connect(_fit_to_canvas, CONNECT_DEFERRED)
	_fit_to_canvas()


## The open biomes New map offers as a start: every served biome but the enclosed ones, which
## have a group of their own (enclosed_biomes).
static func offered_biomes(root: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for biome in PaletteLibrary.biomes(root):
		if not PaletteLibrary.is_enclosed(biome):
			out.append(biome)
	return out


## The enclosed places New map offers after the open ones (PaletteLibrary.is_enclosed: a dungeon,
## a crypt), from every served library, less HELD_BACK_PLACES. A map of one starts flat and
## filled with rock.
static func enclosed_biomes(root: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for biome in PaletteLibrary.biomes(root):
		if PaletteLibrary.is_enclosed(biome) and not HELD_BACK_PLACES.has(place_of(biome)):
			out.append(biome)
	return out


## The place an enclosed biome is, its id's first word ("dungeon" for "dungeon_summer_s1"): the
## name of its tile picture and of HELD_BACK_PLACES' entries.
static func place_of(biome: Dictionary) -> String:
	return String(biome.get("id", "")).get_slice("_", 0)


## An enclosed place's tile picture: its engine crop (ENCLOSED_TILE_DIR), else drawn_enclosed().
static func enclosed_picture(biome: Dictionary) -> Texture2D:
	var path := ENCLOSED_TILE_DIR + place_of(biome) + ".png"
	if ResourceLoader.exists(path):
		return load(path) as Texture2D
	return drawn_enclosed()


## The fallback picture of an enclosed place: the rock's ink across the strip, the corners
## rounded as a painted strip's (no sky: an enclosed place has none).
static func drawn_enclosed() -> Texture2D:
	var image := Image.create(BIOME_STRIP_PX.x, BIOME_STRIP_PX.y, false, Image.FORMAT_RGBA8)
	image.fill(Color8(21, 20, 27))
	return ImageTexture.create_from_image(
		RoomToolPane.rounded(image, roundi(BiomeThumbnail.STRIP_CORNER * BIOME_STRIP_PX.y))
	)


## The ground caption's line for enclosed place `biome`: "A dungeon starts as solid rock. Drag
## across it to carve your first room."
static func enclosed_note(biome: Dictionary) -> String:
	return ENCLOSED_NOTE % String(biome.get("name", "place")).to_lower()


## Builds the "Start from" fields in the holder: core's tiles and Bare ground, then one field per
## other collection. `keep` is the biome to stay on when it still exists (a rebuild); "" picks
## the default.
func _build_biome_fields(keep: String) -> void:
	biome_field = TileField.new()
	biome_field.name = "BiomeField"
	biome_field.caption = "Start from"
	biome_field.tiles.photo_icons = true
	biome_field.tiles.photo_fill = true
	biome_field.tiles.tile_min_size = BIOME_TILE_SIZE
	biome_field.tiles.columns = BIOME_COLUMNS
	var biomes := offered_biomes(palette_root)
	var groups := LibraryGroups.group(biomes, LibraryRegistry.list(palette_root))
	var core_group: Dictionary = {}
	var other_groups: Array[Dictionary] = []
	for group in groups:
		if group["id"] == LibraryContracts.CORE_ID:
			core_group = group
		else:
			other_groups.append(group)
	_add_biome_tiles(biome_field, core_group)
	var bare: Dictionary = PaletteLibrary.surfaces(palette_root).get(NewMap.BARE_SURFACE, {})
	biome_field.tiles.add_tile(
		BARE_TILE,
		"Bare ground",
		"",
		"Plain ground to paint on",
		BiomeThumbnail.bare_strip(bare, BIOME_STRIP_PX, palette_root, true)
	)
	var enclosed := enclosed_biomes(palette_root)
	for biome in enclosed:
		var label := AuthoringPanel.short_name(String(biome["name"]))
		biome_field.tiles.add_tile(
			StringName(biome["id"]),
			label,
			"",
			"%s: starts as solid rock to carve rooms in" % label,
			enclosed_picture(biome)
		)
	var still_there := keep == NewMap.BARE_BIOME
	for biome in biomes + enclosed:
		still_there = still_there or biome["id"] == keep
	_biome_id = keep if keep != "" and still_there else _initial_biome(biomes)
	biome_field.tiles.select(_tile_for_biome(_biome_id))
	biome_field.tiles.selection_changed.connect(_on_biome_selected)
	_biome_holder.add_child(biome_field)
	if not other_groups.is_empty():
		biome_field.show_note(String(core_group.get("name", "tt-sim Core")))
	for group in other_groups:
		var field := _library_field(group)
		field.tiles.select(_tile_for_biome(_biome_id))
		library_fields.append(field)
		_biome_holder.add_child(field)


## A collection was added, switched or removed (EventBus.foliage_library_changed): the starting
## places are built again, the pick kept when it still exists, so the dialog needs no reopening.
func _on_libraries_changed(_library: String) -> void:
	if _closing or not is_instance_valid(_biome_holder):
		return
	var keep := _biome_id
	for child in _biome_holder.get_children():
		_biome_holder.remove_child(child)
		child.queue_free()
	library_fields.clear()
	_build_biome_fields(keep)
	if ground_caption != null:
		_refresh_ground_caption()
	_fit_to_canvas.call_deferred()


## Manage collections...: the manager over this dialog.
func _on_manage_pressed() -> void:
	OnDemand.open_library_manager(get_tree().root)


func _exit_tree() -> void:
	super._exit_tree()
	if has_node("ColorRect"):
		UIManager.unregister_overlay($ColorRect as Control)
	if EventBus.foliage_library_changed.is_connected(_on_libraries_changed):
		EventBus.foliage_library_changed.disconnect(_on_libraries_changed)


func _build_template_box() -> void:
	template_box = HBoxContainer.new()
	template_box.name = "TemplateRow"
	template_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	template_box.theme_type_variation = &"BoxContainerTight"
	template_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var lbl := Label.new()
	lbl.name = "TemplateLabel"
	lbl.text = "Encounter"
	lbl.theme_type_variation = &"Caption"
	lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	template_box.add_child(lbl)

	template_picker = OptionButton.new()
	template_picker.name = "TemplatePicker"
	template_picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	template_picker.custom_minimum_size = Vector2(140.0, SIZE_TILE_SIZE.y)
	template_picker.tooltip_text = "Optional one-click encounter diorama or 5-room dungeon preset"
	template_picker.add_item("Custom (manual)", 0)
	template_picker.set_item_metadata(0, "")
	for i in EncounterDioramaGenerator.PRESETS.size():
		var pid := EncounterDioramaGenerator.PRESETS[i]
		template_picker.add_item(EncounterDioramaGenerator.display_name(pid), i + 1)
		template_picker.set_item_metadata(i + 1, pid)
	template_picker.item_selected.connect(_on_template_selected)
	template_box.add_child(template_picker)


func _build_seed_box() -> void:
	seed_box = VBoxContainer.new()
	seed_box.name = "SeedField"
	seed_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	seed_box.theme_type_variation = &"BoxContainerTight"
	seed_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	_seed_caption_label = Label.new()
	_seed_caption_label.name = "SeedLabel"
	_seed_caption_label.text = "Seed"
	_seed_caption_label.theme_type_variation = &"Caption"
	seed_box.add_child(_seed_caption_label)

	seed_row = HBoxContainer.new()
	seed_row.name = "SeedRow"
	seed_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	seed_row.theme_type_variation = &"BoxContainerTight"
	seed_box.add_child(seed_row)

	_seed_inline_label = Label.new()
	_seed_inline_label.name = "SeedInlineLabel"
	_seed_inline_label.text = "Seed"
	_seed_inline_label.theme_type_variation = &"Caption"
	_seed_inline_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_seed_inline_label.visible = false
	seed_row.add_child(_seed_inline_label)

	seed_edit = LineEdit.new()
	seed_edit.name = "SeedEdit"
	seed_edit.placeholder_text = "Random (leave blank)"
	seed_edit.max_length = 10
	seed_edit.clear_button_enabled = true
	seed_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	seed_edit.custom_minimum_size = Vector2(1.0, SIZE_TILE_SIZE.y)
	seed_edit.tooltip_text = "Optional map seed: enter a whole number to reproduce a map"
	if preset.has("seed"):
		seed_edit.text = str(int(preset["seed"]))
	seed_edit.text_changed.connect(_on_seed_changed)
	seed_row.add_child(seed_edit)

	seed_randomize_button = Button.new()
	seed_randomize_button.name = "SeedRandomize"
	seed_randomize_button.text = "Random"
	seed_randomize_button.icon = IconButton.load_icon("rotate-clockwise")
	seed_randomize_button.tooltip_text = "Roll a fresh visible random seed"
	seed_randomize_button.theme_type_variation = &"Framed"
	seed_randomize_button.focus_mode = Control.FOCUS_NONE
	seed_randomize_button.custom_minimum_size = Vector2(0.0, SIZE_TILE_SIZE.y)
	seed_randomize_button.pressed.connect(_on_seed_randomize_pressed)
	seed_row.add_child(seed_randomize_button)

	seed_error_label = Label.new()
	seed_error_label.name = "SeedError"
	seed_error_label.text = SEED_ERROR
	seed_error_label.theme_type_variation = &"CaptionDanger"
	seed_error_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	seed_error_label.custom_minimum_size = Vector2(1.0, 0.0)
	seed_error_label.visible = false
	seed_box.add_child(seed_error_label)


func _build_scroll() -> void:
	_fields = VBoxContainer.new()
	_fields.name = "Fields"
	_fields.theme_type_variation = &"BoxContainerSpaced"
	_fields.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll = ScrollContainer.new()
	_scroll.name = "FieldsScroll"
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	# The tiles at the fields' edges keep their focus ring whole.
	ShadowGutter.wrap(_scroll, ShadowGutter.Kind.RING)
	_scroll.add_child(_fields)
	_scroll.add_child(ScrollFade.new())
	_body.add_child(_scroll)


## The sheet's width for the canvas, and the scroll region as tall as the fields, or as tall
## as the canvas leaves room for.
func _fit_to_canvas() -> void:
	if not is_instance_valid(_scroll):
		return
	var canvas := get_viewport().get_visible_rect().size
	var margin := _panel.get_theme_constant(&"space_5", &"Space")
	var wide := canvas.y < WIDE_BELOW_PX and canvas.x >= WIDE_SHEET_WIDTH + 2.0 * margin
	_panel.custom_minimum_size.x = WIDE_SHEET_WIDTH if wide else SHEET_WIDTH
	_fields.theme_type_variation = &"BoxContainerTight" if wide else &"BoxContainerSpaced"
	_top_box.theme_type_variation = &"BoxContainerTight" if wide else &"BoxContainerSpaced"
	_shape_box.theme_type_variation = &"BoxContainerTight" if wide else &"BoxContainerSpaced"
	var columns := BIOME_COLUMNS_WIDE if wide else BIOME_COLUMNS
	if size_field.tiles.columns != columns:
		size_field.tiles.columns = columns
	_top_gap.visible = wide
	_season_inline_label.visible = wide
	season_field.caption = "" if wide else "Season"
	_seed_caption_label.visible = not wide
	_seed_inline_label.visible = wide
	var seed_parent: Node = _top_row if wide else _top_box
	if template_box != null and template_box.get_parent() != seed_parent:
		template_box.reparent(seed_parent, false)
	if seed_box != null and seed_box.get_parent() != seed_parent:
		seed_box.reparent(seed_parent, false)
	if season_field.tiles.columns != BIOME_COLUMNS:
		season_field.tiles.columns = BIOME_COLUMNS
	for field in _biome_fields():
		if field.tiles.columns != columns:
			field.tiles.columns = columns
	var chrome := _panel.get_combined_minimum_size().y - _scroll.custom_minimum_size.y
	var room := canvas.y - 2.0 * margin - chrome
	# The ring gutter (ShadowGutter) holds the fields in from the scroll's top and bottom too.
	var wanted := (
		_fields.get_combined_minimum_size().y + ShadowGutter.extra_height(ShadowGutter.Kind.RING)
	)
	_scroll.custom_minimum_size.y = clampf(wanted, 0.0, maxf(room, 0.0))


## The rows lift in one after another, the fields' rows among them.
func _stagger_targets() -> Array[Control]:
	var targets: Array[Control] = []
	for control in UiMotion.visible_children(_body):
		if control == _scroll:
			targets.append_array(UiMotion.visible_children(_fields))
		else:
			targets.append(control)
	return targets


func _on_after_animate_in() -> void:
	create_button.grab_focus()


func _on_after_animate_out() -> void:
	UIManager.unregister_overlay($ColorRect as Control)
	closed.emit()
	queue_free()


static func _footer_button(
	node_name: String, label: String, variation: StringName, parent: Control
) -> Button:
	var button := AnimatedButton.new()
	button.name = node_name
	button.text = label
	button.theme_type_variation = variation
	button.custom_minimum_size = Vector2(120, 0)
	button.set_meta("ui_silent", true)
	parent.add_child(button)
	return button


## Adds a tile per biome of `group` (LibraryGroups.group's entry, {} for none) to `field`: the
## painted strip of the biome, its name (with the season when two share a name) and, for a
## library other than core, the library's name in the tooltip.
func _add_biome_tiles(field: TileField, group: Dictionary) -> void:
	for biome: Dictionary in group.get("biomes", []):
		var label := String((group["labels"] as Dictionary).get(biome["id"], biome["name"]))
		var tip := label
		if group["id"] != LibraryContracts.CORE_ID:
			tip = "%s (%s %s)" % [label, group["name"], group["version"]]
		field.tiles.add_tile(
			StringName(biome["id"]),
			AuthoringPanel.short_name(label),
			"",
			tip,
			BiomeThumbnail.strip(biome, BIOME_STRIP_PX, palette_root, true)
		)


## The field of one library other than core: headed by its name, its version and author at the
## end of the line, one tile per biome, a pick clearing the other fields' picks.
func _library_field(group: Dictionary) -> TileField:
	var field := TileField.new()
	field.name = "Library_%s" % group["id"]
	field.caption = String(group["name"])
	field.tiles.photo_icons = true
	field.tiles.photo_fill = true
	field.tiles.tile_min_size = BIOME_TILE_SIZE
	field.tiles.columns = BIOME_COLUMNS
	_add_biome_tiles(field, group)
	var note := "v%s" % group["version"] if group["version"] != "" else ""
	if group["author"] != "":
		note += (" by %s" if note != "" else "by %s") % group["author"]
	if note != "":
		field.show_note(note)
	field.tiles.selection_changed.connect(_on_biome_selected)
	return field


## Every biome field, core's (which also holds the enclosed places) first.
func _biome_fields() -> Array[TileField]:
	var out: Array[TileField] = [biome_field]
	out.append_array(library_fields)
	return out


func _initial_biome(biomes: Array[Dictionary]) -> String:
	var wanted := LibraryBindings.default_biome()
	for biome in biomes:
		if biome["id"] == wanted:
			return wanted
	return String(biomes[0]["id"]) if not biomes.is_empty() else NewMap.BARE_BIOME


static func _tile_for_biome(biome_id: String) -> StringName:
	return BARE_TILE if biome_id == NewMap.BARE_BIOME else StringName(biome_id)


static func landform_tile(kind: String) -> StringName:
	return StringName(LANDFORM_PREFIX + kind)


## What the author has chosen so far: {"size_ft", "biome_id", "landform", "season", "seed"}, and
## "depth_ft" for a preset's custom size (a typed/randomized seed or preset seed, else a fresh one).
func current_spec() -> Dictionary:
	var enclosed := is_enclosed_pick()
	var typed := NewMapSpec.parse_seed(seed_edit.text) if seed_edit != null else -1
	var seed_value := typed if typed >= 0 else int(preset.get("seed", NewMap.random_seed()))
	var spec := {
		"size_ft": _size_ft,
		"biome_id": _biome_id,
		"landform": StartingLandform.FLAT if enclosed else _landform,
		"season": "" if enclosed else _season,
		"seed": seed_value,
	}
	if _template != "":
		spec["template"] = _template
	if preset.has("depth_ft"):
		spec.depth_ft = int(preset.depth_ft)
	return spec


## Selects an encounter template by id ("" for Custom manual mode).
func select_template(template_id: String) -> void:
	if template_picker == null:
		_template = template_id if EncounterDioramaGenerator.is_valid_template(template_id) else ""
		return
	var target := template_id if EncounterDioramaGenerator.is_valid_template(template_id) else ""
	for idx in template_picker.item_count:
		if String(template_picker.get_item_metadata(idx)) == target:
			template_picker.select(idx)
			_on_template_selected(idx)
			return


func _on_template_selected(idx: int) -> void:
	if template_picker == null or idx < 0 or idx >= template_picker.item_count:
		return
	_template = String(template_picker.get_item_metadata(idx))
	if _template == "":
		_refresh_landform_caption()
		return
	_applying_template = true
	var meta: Dictionary = EncounterDioramaGenerator.METADATA.get(_template, {})
	var target_biome := String(meta.get("biome_id", ""))
	if target_biome != "" and not PaletteLibrary.biome(target_biome, palette_root).is_empty():
		_on_biome_selected(StringName(target_biome))
	var target_landform := String(meta.get("landform", StartingLandform.FLAT))
	if not EncounterDioramaGenerator.is_enclosed_template(_template):
		_auto_flat = false
		_set_landform(target_landform)
	var target_season := String(meta.get("season", ""))
	if RenderStyle.is_season_mood(target_season):
		_season = target_season
		if season_field != null:
			season_field.select_season(_season)
	_applying_template = false
	if landform_caption != null and not is_enclosed_pick():
		landform_caption.text = EncounterDioramaGenerator.caption(_template)


func _clear_template_on_manual_pick() -> void:
	if _applying_template or _template == "":
		return
	_template = ""
	if template_picker != null:
		template_picker.select(0)


## The header's line when the library chose the size: "A 150 x 100 ft map. Pick a place and a
## shape to start from.", or for an `enclosed` place, which has no shape, "A 150 ft map. Pick a
## place to start from." Pure.
static func preset_caption(given: Dictionary, enclosed := false) -> String:
	var width := int(given.get("size_ft", NewMap.DEFAULT_SIZE_FT))
	var depth := int(given.get("depth_ft", width))
	var size := "%d ft" % width if depth == width else "%d x %d ft" % [width, depth]
	var ask := (
		"Pick a place to start from." if enclosed else "Pick a place and a shape to start from."
	)
	return "A %s map. %s" % [size, ask]


## The header's line for the dialog's `given` preset and whether the chosen place is `enclosed`:
## the preset's size named when it has one (preset_caption), else SUBTITLE or SUBTITLE_ENCLOSED.
## Pure.
static func subtitle(given: Dictionary, enclosed: bool) -> String:
	if given.has("size_ft"):
		return preset_caption(given, enclosed)
	return SUBTITLE_ENCLOSED if enclosed else SUBTITLE


func _on_size_selected(id: StringName) -> void:
	_size_ft = int(String(id).trim_prefix("size_"))


func _on_season_selected(season: String) -> void:
	_season_picked_by_user = true
	_season = season


func _sync_season_for_biome() -> void:
	if season_field == null:
		return
	var enclosed := is_enclosed_pick()
	season_field.set_seasons_enabled(not enclosed)
	if enclosed:
		season_field.select_season("")
		return
	if not _season_picked_by_user:
		_season = RenderStyle.default_season_for_biome(_biome_id)
	season_field.select_season(_season)


## Bare ground starts Flat (plain ground to shape by hand); picking a biome again brings
## back the landform the row showed before, unless the author has picked one since.
func _on_biome_selected(id: StringName) -> void:
	_clear_template_on_manual_pick()
	var was_bare := _biome_id == NewMap.BARE_BIOME
	_biome_id = NewMap.BARE_BIOME if id == BARE_TILE else String(id)
	# One pick across the library fields: the others show nothing chosen.
	for field in _biome_fields():
		if field.tiles.selected != id:
			field.tiles.select(id)
	_sync_season_for_biome()
	_refresh_ground_caption()
	_refresh_landform_caption()
	if _biome_id == NewMap.BARE_BIOME and not was_bare:
		_biome_landform = _landform
		_auto_flat = true
		_set_landform(StartingLandform.FLAT)
	elif _biome_id != NewMap.BARE_BIOME and was_bare and _auto_flat:
		_auto_flat = false
		_set_landform(_biome_landform)


func _on_landform_selected(id: StringName) -> void:
	_clear_template_on_manual_pick()
	_auto_flat = false
	_landform = String(id).trim_prefix(LANDFORM_PREFIX)
	_refresh_landform_caption()


func _set_landform(kind: String) -> void:
	_landform = kind
	landform_field.tiles.select(landform_tile(kind))
	_refresh_landform_caption()


## The landform's caption; for an enclosed place (which has no landform: its map starts flat and
## filled with rock) the row and its caption hidden in a box that keeps their height, the header
## without its shape, and the ground caption's one line (_refresh_ground_caption) in their stead.
func _refresh_landform_caption() -> void:
	if landform_caption == null:
		return
	var enclosed := is_enclosed_pick()
	if enclosed and landform_field.visible:
		_shape_height = _shape_box.get_combined_minimum_size().y
	_shape_box.custom_minimum_size.y = _shape_height if enclosed else 0.0
	landform_field.visible = not enclosed
	landform_caption.visible = not enclosed
	landform_caption.text = String(StartingLandform.CAPTIONS.get(_landform, ""))
	header.caption_label.text = subtitle(preset, enclosed)


## Whether the chosen place is an enclosed one (enclosed_biomes).
func is_enclosed_pick() -> bool:
	return NewMap.is_enclosed_spec({"biome_id": _biome_id}, palette_root)


## "Ground: forest floor" -- the surface the map will start on, derived from the biome; for an
## enclosed place its one line (enclosed_note).
func _refresh_ground_caption() -> void:
	if is_enclosed_pick():
		ground_caption.text = enclosed_note(PaletteLibrary.biome(_biome_id, palette_root))
		return
	var surface := NewMap.BARE_SURFACE
	if _biome_id != NewMap.BARE_BIOME:
		var biome_surface: String = PaletteLibrary.biome(_biome_id, palette_root).get(
			"ground_surface", ""
		)
		if biome_surface != "":
			surface = biome_surface
	var label := SurfaceStore.label_of(surface)
	ground_caption.text = "Ground: %s" % (label if label != "" else surface.replace("_", " "))


func _on_seed_changed(_text: String) -> void:
	_refresh_seed_validation()


func _on_seed_randomize_pressed() -> void:
	if seed_edit != null:
		seed_edit.text = str(NewMap.random_seed())
		_refresh_seed_validation()


func _refresh_seed_validation() -> void:
	if seed_edit == null:
		return
	var invalid := NewMapSpec.parse_seed(seed_edit.text) < -1
	seed_edit.theme_type_variation = &"FieldError" if invalid else &""
	if seed_error_label != null:
		seed_error_label.visible = invalid
	if create_button != null:
		create_button.disabled = invalid


func _on_create_pressed() -> void:
	if _closing or (seed_edit != null and NewMapSpec.parse_seed(seed_edit.text) < -1):
		return
	_closing = true
	AudioManager.play(&"confirm")
	map_chosen.emit(current_spec())
	animate_out()


func _on_cancel_pressed() -> void:
	if _closing:
		return
	_closing = true
	AudioManager.play(&"cancel")
	animate_out()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		_on_cancel_pressed()
		get_viewport().set_input_as_handled()
