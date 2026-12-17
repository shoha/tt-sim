extends GutTest
## An enclosed map from New map to play (docs/systems/painter.md "Light pools and enclosed moods",
## docs/systems/rooms.md "The tool"): a map of a biome tagged enclosed records the enclosed mood in
## its look, resolves Painted in that mood whatever the preset and the Settings choice, reads the
## pools, and keeps it across the level codec and a host's snapshot; an open map resolves as
## before. New map offers the dungeon (the cave and the crypt held back) as a Start-from
## picture tile and makes a flat, dry, bare map that takes the rock fill, one seed room and one
## lamp as its start (Undo has nothing to take back). The play HUD hides its time pebble on such
## a map (so the Sun pane cannot be opened there), and the painted sky and skirt draw the void.
## A new map's loading screen stays up while the painter compiles, so the first map of a process
## never shows in the open-air look, and its Home frames the seed room in the board's free span.
## The dialog's header asks for no shape once an enclosed place is chosen, the card's size preset
## or not, and every Start-from picture is drawn in one box that keeps its label clear of the ring.

const DIALOG_SCENE := preload("res://scenes/states/authoring/new_map_dialog.tscn")

var _rigs: Array[TerraRig] = []


func after_each() -> void:
	TerraRig.free_all(_rigs)


func _enclosed_ids() -> Array[String]:
	var out: Array[String] = []
	for biome in NewMapDialog.enclosed_biomes(PaletteLibrary.DEFAULT_ROOT):
		out.append(String(biome["id"]))
	return out


func test_new_map_offers_the_dungeon_and_holds_the_cave_and_crypt_back() -> void:
	var ids := _enclosed_ids()
	assert_eq(ids.size(), 1, "the dungeon alone: %s" % str(ids))
	assert_eq(NewMapDialog.place_of(PaletteLibrary.biome(ids[0])), "dungeon")
	var held := {}
	for biome in PaletteLibrary.biomes(PaletteLibrary.DEFAULT_ROOT):
		var place := NewMapDialog.place_of(biome)
		if place in ["cave", "crypt"]:
			held[place] = true
			assert_true(PaletteLibrary.is_enclosed(biome), "the %s stays enclosed in data" % place)
			assert_false(ids.has(String(biome["id"])), "but is not offered")
	assert_eq(held.size(), 2, "core still serves the cave and the crypt")
	assert_false(
		ResourceLoader.exists(NewMapDialog.ENCLOSED_TILE_DIR + "crypt.png"), "no crypt picture"
	)
	for biome in NewMapDialog.offered_biomes(PaletteLibrary.DEFAULT_ROOT):
		assert_false(ids.has(String(biome["id"])), "an enclosed place is not among the open ones")
	for id in ids:
		assert_true(NewMap.is_enclosed_spec({"biome_id": id}), id)
	assert_false(NewMap.is_enclosed_spec({"biome_id": NewMap.BARE_BIOME}))
	assert_false(NewMap.is_enclosed_spec({"biome_id": "temperate_forest_summer_s1"}))


func test_an_enclosed_look_is_painted_in_its_mood_whatever_the_preset_and_choice() -> void:
	var look := RenderStyle.enclosed_look()
	assert_true(RenderStyle.is_enclosed_look(look))
	for preset in ["", "outdoor_day", "dungeon_dark", "none"]:
		for choice in RenderStyle.CHOICES:
			var drawn := RenderStyle.resolve(look, preset, choice)
			assert_eq(drawn["style"], RenderStyle.PAINTED, "%s %d" % [preset, choice])
			assert_eq(drawn["mood"], RenderStyle.ENCLOSED_MOOD)
			assert_true(PaintedLook.pools_read(true, drawn["sheet"], drawn["mood"]), "pools read")
	var sheet := PainterSheet.load_sheet(RenderStyle.DEFAULT_SHEET)
	assert_true(PainterSheet.is_enclosed(sheet, RenderStyle.ENCLOSED_MOOD), "the sheet agrees")


func test_an_open_map_resolves_as_before() -> void:
	var open := {"style": RenderStyle.PAINTED, "sheet": "", "mood": ""}
	assert_false(RenderStyle.is_enclosed_look(open))
	assert_false(RenderStyle.is_enclosed_look({}))
	var day := RenderStyle.resolve(open, "outdoor_day", RenderStyle.CHOICE_MAP)
	assert_eq(day["mood"], "summer")
	assert_false(PaintedLook.pools_read(true, day["sheet"], day["mood"]))
	assert_eq(RenderStyle.resolve(open, "outdoor_day", RenderStyle.CHOICE_CLASSIC)["style"], "classic")
	assert_eq(RenderStyle.resolve(open, "tavern", RenderStyle.CHOICE_PAINTED)["style"], "classic")


func test_the_enclosed_look_survives_the_codec_and_a_hosts_snapshot() -> void:
	var level := AuthoringController.new_level()
	level.look = RenderStyle.enclosed_look()
	level.level_folder = "_moods-enclosed_snapshot"
	var back := LevelData.from_dict(level.to_dict())
	assert_true(RenderStyle.is_enclosed_look(back.look), "saved and loaded")
	var was_state: Variant = NetworkManager._connection_state
	var was_dict: Variant = NetworkManager._current_level_dict
	NetworkManager._connection_state = NetworkManager.ConnectionState.HOSTING
	NetworkManager._current_level_dict = level.to_dict()
	NetworkManager.update_level_snapshot(
		func(level_dict: Dictionary) -> Dictionary:
			return LevelVisualState.patch_level_dict(level_dict, {"sun_settings": {"mode": "on"}})
	)
	var joined := LevelData.from_dict(NetworkManager._current_level_dict)
	NetworkManager._connection_state = was_state
	NetworkManager._current_level_dict = was_dict
	var drawn := RenderStyle.resolve(
		joined.look, joined.environment_preset, RenderStyle.CHOICE_CLASSIC
	)
	assert_eq(drawn["mood"], RenderStyle.ENCLOSED_MOOD, "a second rig draws it enclosed")
	assert_true(PaintedLook.pools_read(true, drawn["sheet"], drawn["mood"]))


func test_new_map_of_an_enclosed_place_is_flat_dry_and_bare() -> void:
	var id := _enclosed_ids()[0]
	var doc := NewMap.create(150, id, 1234, PaletteLibrary.DEFAULT_ROOT, StartingLandform.VALLEY)
	assert_not_null(doc)
	var lo := INF
	var hi := -INF
	for h in doc.heights:
		lo = minf(lo, h)
		hi = maxf(hi, h)
	assert_almost_eq(hi - lo, 0.0, 0.001, "flat, the landform ignored")
	assert_eq(doc.water_bodies.size(), 0, "no water")
	assert_eq(doc.crossings.size(), 0, "no crossings")
	assert_true(doc.biome_ids.is_empty(), "no cover painted, so no scatter grows")
	assert_true(doc.scatter.is_empty(), "no scatter rows")
	var surface := String(PaletteLibrary.biome(id).get("ground_surface", ""))
	assert_eq(doc.base_surface, surface, "on the place's floor")
	if TerraCore.native_available():
		assert_not_null(doc.terra, "a terrain section the rock can stand on")


func test_a_fresh_enclosed_map_takes_the_rock_as_its_start() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var doc := NewMap.create(100, _enclosed_ids()[0], 77)
	var rig := await TerraRig.over(self, doc)
	_rigs.append(rig)
	assert_true(await TerraRig.settle(get_tree(), [rig]), "the map loads")
	# What AuthoringController._fill_enclosed does once the map is open.
	assert_true(AuthoringController.start_enclosed(rig.editor), "filled")
	rig.history.clear()
	assert_true(await TerraRig.settle(get_tree(), [rig]), "the rock lands")
	var plan := rig.doc.rooms as RoomPlan
	assert_false(plan.rock_ids.is_empty(), "rock")
	assert_eq(plan.rooms.size(), 1, "one seed room")
	assert_eq(String(plan.rooms[0]["surface"]), doc.base_surface, "on the place's own floor")
	assert_eq(rig.doc.lights.size(), 1, "one light")
	assert_eq(String(rig.doc.lights[0]["kind"]), "lamp")
	assert_eq(rig.history.undo_count(), 0, "Undo has nothing to take back")


func test_the_dialog_holds_enclosed_places_as_start_from_pictures() -> void:
	var dialog: NewMapDialog = DIALOG_SCENE.instantiate()
	add_child_autofree(dialog)
	var ids := _enclosed_ids()
	var tiles := dialog.biome_field.tiles
	for id in ids:
		var tile := tiles.find_child(id, false, false) as Button
		assert_not_null(tile, "%s is a Start-from tile" % id)
		if tile != null:
			assert_not_null(tile.icon, "%s: a picture tile" % id)
	assert_true(dialog.landform_field.visible)
	var open_height := dialog._fields.get_combined_minimum_size().y
	var id := ids[ids.size() - 1]
	tiles.select(StringName(id))
	dialog._on_biome_selected(StringName(id))
	assert_eq(tiles.selected, StringName(id), "one tile marked")
	assert_false(dialog.landform_field.visible, "no landform for a room in the rock")
	assert_false(dialog.landform_caption.visible)
	var biome := PaletteLibrary.biome(id)
	assert_eq(dialog.ground_caption.text, NewMapDialog.enclosed_note(biome), "one line")
	assert_eq(dialog.header.caption_label.text, NewMapDialog.SUBTITLE_ENCLOSED, "no shape promised")
	assert_eq(
		dialog._fields.get_combined_minimum_size().y, open_height, "the sheet keeps its height"
	)
	assert_eq(dialog.current_spec()["landform"], StartingLandform.FLAT)
	assert_eq(dialog.current_spec()["biome_id"], id)
	dialog._on_biome_selected(&"temperate_forest_summer_s1")
	assert_true(dialog.landform_field.visible, "an open place has its landform again")
	assert_eq(dialog.header.caption_label.text, NewMapDialog.SUBTITLE)


func test_the_subtitle_asks_for_no_shape_for_an_enclosed_place_with_and_without_a_preset() -> void:
	assert_eq(NewMapDialog.subtitle({}, false), NewMapDialog.SUBTITLE)
	assert_eq(NewMapDialog.subtitle({}, true), NewMapDialog.SUBTITLE_ENCLOSED)
	var preset := {"size_ft": 150}
	assert_eq(
		NewMapDialog.subtitle(preset, false), "A 150 ft map. Pick a place and a shape to start from."
	)
	assert_eq(NewMapDialog.subtitle(preset, true), "A 150 ft map. Pick a place to start from.")
	assert_eq(
		NewMapDialog.subtitle({"size_ft": 150, "depth_ft": 100}, true),
		"A 150 x 100 ft map. Pick a place to start from."
	)
	# The title's New map card opens the dialog with its size: the header follows the pick.
	var dialog: NewMapDialog = DIALOG_SCENE.instantiate()
	dialog.preset = preset
	add_child_autofree(dialog)
	assert_false(dialog.size_field.visible, "the card chose the size")
	var id := _enclosed_ids()[0]
	dialog.biome_field.tiles.select(StringName(id))
	dialog._on_biome_selected(StringName(id))
	assert_eq(dialog.header.caption_label.text, "A 150 ft map. Pick a place to start from.")
	assert_false(dialog.header.caption_label.text.contains("shape"), "no shape promised")
	dialog._on_biome_selected(&"temperate_forest_summer_s1")
	assert_eq(dialog.header.caption_label.text, NewMapDialog.preset_caption(preset))


func test_a_filling_picture_leaves_its_label_clear_of_the_pick_ring() -> void:
	# The 600 sheet's 177 x 80 tile: 169 x 72 of content, a 3:1 strip, a 20 px line.
	var box := TileRow.picture_box(Vector2(169, 72), 3.0, 20.0, 4.0, 3.0)
	assert_lte(box.y + 4.0 + 20.0 + 6.0, 72.0, "the label's room clears the ring twice over")
	assert_almost_eq(box.x / box.y, 3.0, 0.1, "the strip keeps its aspect")
	var narrow := TileRow.picture_box(Vector2(60, 72), 3.0, 20.0, 4.0, 3.0)
	assert_eq(narrow, Vector2(60, 20), "a narrow tile's picture is as wide as its content")


func test_every_start_from_tile_draws_its_picture_in_one_box() -> void:
	var dialog: NewMapDialog = DIALOG_SCENE.instantiate()
	dialog.preset = {"size_ft": 150}
	add_child_autofree(dialog)
	await wait_frames(3)
	var tiles := dialog.biome_field.tiles
	var caps := {}
	var count := 0
	for child in tiles.get_children():
		var tile := child as Button
		if tile == null:
			continue
		count += 1
		caps[tile.get_theme_constant(&"icon_max_width")] = true
		assert_eq(tile.size.y, NewMapDialog.BIOME_TILE_SIZE.y, "%s keeps its height" % tile.name)
	assert_gt(count, 10, "the open places, Bare ground and the dungeon")
	assert_eq(caps.size(), 1, "one picture box for every tile: %s" % [caps.keys()])
	var tile: Button = tiles.find_child(_enclosed_ids()[0], false, false)
	var content := tile.size - tile.get_theme_stylebox(&"normal").get_minimum_size()
	var width := float(caps.keys()[0])
	var height := width * tile.icon.get_height() / tile.icon.get_width()
	var line := tile.get_theme_font(&"font").get_height(tile.get_theme_font_size(&"font_size"))
	var room := content.y - height - tile.get_theme_constant(&"h_separation")
	var ring := tile.get_theme_stylebox(&"pressed") as PickRingStyle
	var overlap := ring.ring_inset + ring.ring_width - tile.get_theme_stylebox(&"normal").get_margin(
		SIDE_BOTTOM
	)
	gut.p("picture %.0f x %.0f, label room %.1f for a %.1f line" % [width, height, room, line])
	assert_gte((room - line) / 2.0, overlap, "the label's line ends above the ring")


func test_the_welcome_card_says_carve_on_an_enclosed_map() -> void:
	var was := UiPreferences.load_authoring_welcome_done()
	UiPreferences.save_authoring_welcome_done(false)
	var card := AuthoringWelcome.new()
	add_child_autofree(card)
	assert_true(card.show_for(false, true))
	var body := card.find_child("WelcomeBody", true, false) as Label
	assert_eq(body.text, AuthoringWelcome.ENCLOSED_BODY)
	card.show_for(false)
	assert_eq(body.text, AuthoringWelcome.BODY, "an open map's line")
	UiPreferences.save_authoring_welcome_done(was)


func test_the_play_hud_hides_its_time_pebble() -> void:
	var hud := PlayHud.new()
	add_child_autofree(hud)
	hud.set_time_shown(false)
	assert_false(hud.time_pebble.visible)
	hud.set_time_shown(true)
	assert_true(hud.time_pebble.visible)


func test_the_painted_sky_and_skirt_draw_the_void_only_when_enclosed() -> void:
	var scene := PainterScene.new()
	var env := Environment.new()
	assert_true(scene.take(env, null, RenderStyle.DEFAULT_SHEET, RenderStyle.ENCLOSED_MOOD, 45.0))
	var sky := scene.sky_material()
	assert_eq(sky.get_shader_parameter(&"void_on"), 1.0, "the void")
	var want := PainterScene.VOID_COLOR
	assert_eq(sky.get_shader_parameter(&"void_color"), want, "the void's indigo")
	assert_gt(want.get_luminance(), Color8(21, 20, 27).get_luminance(), "lighter than the ink")
	assert_true(scene.take(env, null, RenderStyle.DEFAULT_SHEET, "summer", 45.0))
	assert_eq(sky.get_shader_parameter(&"void_on"), 0.0, "an open sky again")
	scene.release()


## Stands in for LevelEnvironmentManager while PainterWarmup compiles: painter_pending() is true
## for `frames` calls.
class PendingPainter:
	extends RefCounted
	var frames := 0
	var asked := 0

	func painter_pending() -> bool:
		asked += 1
		return asked <= frames


func test_a_new_map_keeps_its_loading_screen_until_the_painter_is_ready() -> void:
	# The first map of a process: the painter's shaders compile for several frames, and the map must
	# not show before its own (enclosed) mood can be drawn.
	var level := AuthoringController.new_level()
	level.look = RenderStyle.enclosed_look()
	var drawn := RenderStyle.resolve(level.look, level.environment_preset, RenderStyle.CHOICE_MAP)
	assert_eq(drawn["mood"], RenderStyle.ENCLOSED_MOOD, "the first open resolves the enclosed mood")
	var painter := PendingPainter.new()
	painter.frames = 5
	var start := Engine.get_process_frames()
	var held: bool = await AuthoringController.hold_for_painter(
		get_tree(), painter, func() -> bool: return false
	)
	assert_true(held)
	assert_gte(Engine.get_process_frames() - start, 5, "held while the painter was pending")
	assert_false(painter.painter_pending(), "let go once it was ready")


func test_holding_for_the_painter_stops_when_the_open_is_superseded() -> void:
	var painter := PendingPainter.new()
	painter.frames = 1000
	var held: bool = await AuthoringController.hold_for_painter(
		get_tree(), painter, func() -> bool: return true
	)
	assert_false(held)
	assert_lt(painter.asked, 3, "stopped at once")


func test_the_opening_shift_brings_the_middle_to_the_free_span_centre() -> void:
	var view := SubViewport.new()
	view.size = Vector2i(1280, 720)
	add_child_autofree(view)
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 13.9
	view.add_child(camera)
	camera.position = Vector3(14.6, 9.9, 14.6)
	camera.look_at(Vector3.ZERO)
	assert_almost_eq(
		AuthoringController.opening_shift(camera, 0.5).length(), 0.0, 1e-3, "the middle: no move"
	)
	var shift := AuthoringController.opening_shift(camera, 0.55)
	assert_almost_eq(shift.y, 0.0, 1e-6, "the holder slides over the ground")
	camera.position += shift
	var seen := camera.unproject_position(Vector3.ZERO)
	assert_almost_eq(seen.x, 0.55 * 1280.0, 1.0, "the map's middle at 55% of the width")
	assert_almost_eq(seen.y, 360.0, 1.0, "at the same height on screen")
