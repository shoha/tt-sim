extends GutTest
## An enclosed map from New map to play (docs/systems/painter.md "Light pools and enclosed moods",
## docs/systems/rooms.md "The tool"): a map of a biome tagged enclosed records the enclosed mood in
## its look, resolves Painted in that mood whatever the preset and the Settings choice, reads the
## pools, and keeps it across the level codec and a host's snapshot; an open map resolves as
## before. New map offers the crypt and the dungeon (the cave held back) as Start-from picture
## tiles and makes a flat, dry, bare map that takes the rock fill, one seed room and one lamp as
## its start (Undo has nothing to take back). The Sun pane hides its
## time and sun controls on such a map, the play HUD its time pebble, and the painted sky and skirt
## draw the void.

var _rigs: Array[TerraRig] = []


func after_each() -> void:
	TerraRig.free_all(_rigs)


func _enclosed_ids() -> Array[String]:
	var out: Array[String] = []
	for biome in NewMapDialog.enclosed_biomes(PaletteLibrary.DEFAULT_ROOT):
		out.append(String(biome["id"]))
	return out


func test_new_map_offers_crypt_and_dungeon_and_holds_the_cave_back() -> void:
	var ids := _enclosed_ids()
	assert_eq(ids.size(), 2, "crypt and dungeon: %s" % str(ids))
	var cave := false
	for biome in PaletteLibrary.biomes(PaletteLibrary.DEFAULT_ROOT):
		if NewMapDialog.place_of(biome) == "cave":
			cave = true
			assert_true(PaletteLibrary.is_enclosed(biome), "the cave stays enclosed in data")
			assert_false(ids.has(String(biome["id"])), "but is not offered")
	assert_true(cave, "core still serves the cave")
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
	var dialog: NewMapDialog = (
		load("res://scenes/states/authoring/new_map_dialog.tscn").instantiate()
	)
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


func test_the_sun_pane_hides_time_and_sun_on_an_enclosed_map() -> void:
	var pane := SunPane.new()
	add_child_autofree(pane)
	pane.load_state(LevelVisualState.new())
	pane.set_enclosed(true)
	assert_true(pane.is_enclosed())
	var note := pane.find_child("NoSunNote", true, false) as Label
	assert_not_null(note)
	assert_true(note.visible)
	assert_eq(note.text, SunPane.NO_SUN_NOTE)
	assert_false(pane._time_row.visible, "no clock")
	assert_false(pane._mode_field.visible, "no sunlight mode")
	assert_false(pane._shadow_field.visible, "no shadows")
	pane.load_state(LevelVisualState.new())
	assert_false(pane._shadow_note.visible, "a reload keeps the sun's notes hidden")
	pane.set_enclosed(false)
	assert_true(pane._time_row.visible)
	assert_false(note.visible)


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
