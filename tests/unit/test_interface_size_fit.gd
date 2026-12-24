extends GutTest

## Every screen and sheet the UI tour visits (tools/render_jobs/jobs/ui_tour.json), and the
## avatar roster and help overlay, lays out on the 1280x720 virtual canvas: Interface size 150%
## gives that canvas on any 16:9 window, and no size gives a smaller one (InterfaceSize). Each
## opens in a 1280x720 SubViewport, as the root window's virtual canvas would hold it, its
## entrance tweens run to their end, and no visible control may lie outside the canvas. A
## ScrollContainer must fit, while what it holds may run past it: the player scrolls to that.
## The room (RoomScreen) and the room drawer over a table are walked from a sample summary.
##
## On the canvas is not enough where panels overlap: the input hint bar must never lie under
## an open drawer (_assert_uncovered), and the library's selected map must be in the grid's view
## as it opens, with its panel pinned at the grid's right, Play in view, at least three columns
## of cards beside it, on 1366x768 at Auto (1.35, an 800 px canvas) too.

const CANVAS := Vector2(1280.0, 720.0)
## The canvas of 720p at Auto (1.40) and of 1366x768 at Auto (1.35).
const CANVAS_720P_AUTO := Vector2i(1371, 771)
const CANVAS_768P_AUTO := Vector2i(1423, 800)
## Layout rounding.
const SLACK_PX := 0.5
## Longer than any entrance: the panel fade and the last staggered row.
const SETTLE_S := 3.0
## The most times the map panel may resize as the title opens and settles (it takes a handful).
const SETTLE_PASSES := 30
const TITLE_SCENE := preload("res://scenes/states/title_screen/title_screen.tscn")
const SETTINGS_SCENE := preload("res://scenes/ui/settings_menu.tscn")
const NEW_MAP_SCENE := preload("res://scenes/states/authoring/new_map_dialog.tscn")
const PLAY_SCENE := preload("res://scenes/states/playing/gameplay_menu.tscn")
const PAUSE_SCENE := preload("res://scenes/states/paused/pause_overlay.tscn")
const CONFIRM_SCENE := preload("res://scenes/ui/confirmation_dialog.tscn")
const TOASTS_SCENE := preload("res://scenes/ui/toast_container.tscn")
const HELP_SCENE := preload("res://scenes/ui/help_overlay.tscn")
const HINTS_SCENE := preload("res://scenes/ui/input_hints.tscn")
## A saved level, so the title shows every caption it can (Play Solo's, Set up tokens').
const LEVEL := {
	"path": "user://x/_fit_mossy/",
	"folder": "_fit_mossy",
	"is_folder_based": true,
	"name": "Mossy Hollow",
	"token_count": 3,
	"modified_at": 1,
	"environment_preset": "",
	"thumbnail": "",
}
## Two saved sessions, as SessionFile.list() gives them, the newest with a long name.
const SESSIONS: Array[Dictionary] = [
	{"id": "s2", "name": "The Drowned Lanterns of Upper Fenwick", "last_played": 2000, "maps": 3},
	{"id": "s1", "name": "Old Mill", "last_played": 1000, "maps": 1},
]
const RECIPE := {
	"format": 1,
	"parts": {"body": "body_a", "head": "head_round", "hair": "hair_bun"},
	"colors": {"skin": 1, "hair": 0, "eyes": 0, "primary": 0, "secondary": 1, "accent": 2},
	"face": {"eyes": 1, "brows": 1, "mouths": 0, "marks": 0},
	"proportions": {"height": 0.5, "build": 0.45, "head": 0.55},
	"stance": "stance_ready",
}

var _host: SubViewport
var _scene: Node
var _old_scene: Node


## DragAndDrop3D and the builder's preview wait on a current scene, and a GUT run has none: a
## bare node under the root stands in for it and holds the canvas.
func before_each() -> void:
	_old_scene = get_tree().current_scene
	_scene = Node.new()
	_scene.name = "InterfaceSizeFitScene"
	get_tree().root.add_child(_scene)
	get_tree().current_scene = _scene
	_host = SubViewport.new()
	_host.size = Vector2i(CANVAS)
	_host.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_scene.add_child(_host)


func after_each() -> void:
	for node in _host.find_children("ColorRect", "ColorRect", true, false):
		UIManager.unregister_overlay(node as Control)
	get_tree().current_scene = _old_scene
	_scene.queue_free()


func test_title_screen_fits() -> void:
	var title := _title()
	await _assert_fits("title screen", title.quit_button)
	_assert_library_shows("title screen", title)


## On Godot 4.7.0 (CI's engine, and the shipped game's) this title could fail to settle: the map
## panel's picture, read from its column's width, shortens when the scroll bar takes its lane,
## which ends the overflow that showed the bar, and the panel resizes without end until the
## message queue runs out and the run crashes (MapPanel.picture_width). Opened on the canvas that
## loops, it settles in a few passes; past SETTLE_PASSES the bar's lane is fixed, so a loop
## fails here rather than taking the run down.
func test_the_title_settles_in_a_few_layout_passes() -> void:
	var title := _title()
	var panel := title.map_panel
	var passes := [0]
	panel.resized.connect(
		func() -> void:
			passes[0] += 1
			if passes[0] == SETTLE_PASSES:
				panel._scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_RESERVE
	)
	await _assert_fits("title screen", title.quit_button)
	assert_lt(passes[0], SETTLE_PASSES, "the map panel resized %d times" % passes[0])


## A resize while the rows lift in (a saved fullscreen applying just after the title appears
## changes the Interface size) still settles every row where the new layout puts it.
func test_title_screen_fits_after_a_resize_mid_entrance() -> void:
	_host.size = Vector2i(1920, 1080)
	var title := _title()
	await wait_process_frames(4)
	_host.size = Vector2i(CANVAS)
	await _assert_fits("title screen resized mid-entrance", title.quit_button)
	_assert_library_shows("title screen resized mid-entrance", title)


## The library on 1280x720 (150% on 1080p), 1366x768 at Auto (exactly 800 px tall), 720p at
## Auto and 1080p: the top bar on the canvas with the Play together card at its full size on
## its plaque and Resume 4 px under it, the selected map's card in view in the grid and its
## panel in place; with Advanced open on New map and a custom size, and over an empty library,
## everything still lies on the canvas.
func test_the_library_fits_by_measurement() -> void:
	for canvas in [Vector2i(CANVAS), CANVAS_768P_AUTO, CANVAS_720P_AUTO, Vector2i(1920, 1080)]:
		_host.size = canvas
		var title := _title()
		var what := "the library on a %s canvas" % str(canvas)
		await _assert_fits(what, title.quit_button, Vector2(canvas))
		_assert_card_whole(what, title)
		var resume := title.resume_entry
		assert_almost_eq(_gap(title.play_together.pill, resume), 4.0, SLACK_PX, "%s: Resume" % what)
		_assert_library_shows(what, title)
		title.new_map_card.set_advanced(true)
		title.new_map_card.size_field.tiles.selection_changed.emit(NewMapCard.SIZE_CUSTOM)
		title.new_map_card.width_box.value = 600
		await _assert_fits(
			"%s, Advanced open" % what, title.new_map_card.size_line, Vector2(canvas)
		)
		title.grid.provider = func() -> Array: return []
		title.grid.refresh()
		await _assert_fits("%s, empty" % what, title.new_map_card, Vector2(canvas))
		title.free()


## At 720p (Auto) and 1280x720 a click on a map in the second row scrolls the grid so its card
## is in view, and its details show in the panel, which stays where it stood. Opening Advanced
## and typing in it moves no card.
func test_a_second_row_selection_shows_in_the_panel() -> void:
	for canvas in [CANVAS_720P_AUTO, Vector2i(CANVAS)]:
		_host.size = canvas
		var title := _title_with_maps(8)
		var what := "a second-row map on a %s canvas" % str(canvas)
		await _assert_fits(what, title.quit_button, Vector2(canvas))
		var panel := _drawn_rect(title.map_panel)
		var card := title.grid._cards[4]
		card._on_pressed()
		await wait_process_frames(6)
		_assert_library_shows(what, title)
		assert_eq(title.map_panel.name_label.text, "Map 4")
		assert_eq(_drawn_rect(title.map_panel).position, panel.position, "%s: in place" % what)
		var rests := title.grid._cards.map(func(c: LevelCard) -> Rect2: return c.get_global_rect())
		title.new_map_card.set_advanced(true)
		title.new_map_card.size_field.tiles.selection_changed.emit(NewMapCard.SIZE_CUSTOM)
		title.new_map_card.width_box.value = NewMap.MAX_FT + 80
		await wait_process_frames(3)
		var now := title.grid._cards.map(func(c: LevelCard) -> Rect2: return c.get_global_rect())
		assert_eq(now, rests, "%s: Advanced and a refusal move no card" % what)
		title.free()


## Measured where the cards lie, not computed: on every canvas the game gives, New map needs no
## more than a column, so the first line holds it and per_line() - 1 maps on its y, and the next
## map starts the second line. (The hazard: at 1280x720 its buttons need 272 px of a 269 px
## column, and the third item wraps while per_line() still says 3.)
func test_new_map_keeps_to_one_column_of_the_first_line() -> void:
	for canvas in [Vector2i(CANVAS), CANVAS_720P_AUTO, CANVAS_768P_AUTO, Vector2i(1920, 1080)]:
		_host.size = canvas
		var title := _title_with_maps(8)
		var what := "the first line on a %s canvas" % str(canvas)
		await _assert_fits(what, title.quit_button, Vector2(canvas))
		var lead := _drawn_rect(title.new_map_card)
		var cards := title.grid._cards
		var column := cards[0].size.x
		# Its own need, under the column width the grid gives it.
		var needs := title.new_map_card.get_minimum_size().x
		assert_lte(
			needs, column + SLACK_PX, "%s: New map needs %.0f of %.0f" % [what, needs, column]
		)
		assert_almost_eq(lead.size.x, column, SLACK_PX, "%s: New map one column" % what)
		var per_line := title.grid.per_line()
		for i in per_line - 1:
			var top := _drawn_rect(cards[i]).position.y
			assert_almost_eq(top, lead.position.y, SLACK_PX, "%s: map %d on it" % [what, i])
		var next := _drawn_rect(cards[per_line - 1]).position.y
		assert_gt(next, lead.end.y, "%s: map %d starts the next line" % [what, per_line - 1])
		title.free()


## The title with `count` saved maps, the newest first.
func _title_with_maps(count: int) -> TitleScreen:
	var title := TITLE_SCENE.instantiate() as TitleScreen
	var levels: Array[Dictionary] = []
	for i in count:
		var level := LEVEL.duplicate()
		level.folder = "_fit_%d" % i
		level.path = "user://x/_fit_%d/" % i
		level.name = "Map %d" % i
		level.modified_at = 1000 - i
		levels.append(level)
	title.level_provider = func() -> Array[Dictionary]: return levels
	title.session_provider = func() -> Array[Dictionary]: return SESSIONS.duplicate(true)
	_host.add_child(title)
	return title


func test_every_settings_section_fits() -> void:
	var menu := SETTINGS_SCENE.instantiate() as SettingsMenu
	_host.add_child(menu)
	for spec in SettingsMenu.SECTIONS:
		menu.section_rail.select(StringName(spec[0]))
		await _assert_fits("settings %s" % spec[0], menu.tab_container.get_current_tab_control())
	await _assert_fits("settings footer", menu.done_button)


## The fields scroll between the header and the footer, and the scroll reaches all of them.
func test_new_map_dialog_fits() -> void:
	var dialog := NEW_MAP_SCENE.instantiate() as NewMapDialog
	_host.add_child(dialog)
	await _assert_fits("new map dialog", dialog.create_button)
	var scroll := dialog._scroll
	assert_not_null(scroll, "the fields sit in a scroll region")
	var fields := scroll.get_child(0) as Control
	assert_true(fields.size.y >= fields.get_combined_minimum_size().y - SLACK_PX, "all of them")


## At 1080p and 100% the dialog keeps its 600 sheet and three biome columns.
func test_new_map_dialog_keeps_its_sheet_at_1080p() -> void:
	_host.size = Vector2i(1920, 1080)
	var dialog := NEW_MAP_SCENE.instantiate() as NewMapDialog
	_host.add_child(dialog)
	await _assert_fits("new map dialog at 1080p", dialog.create_button, Vector2(1920, 1080))
	assert_almost_eq(_sheet(dialog).size.x, NewMapDialog.SHEET_WIDTH, 0.5)
	assert_eq(dialog.biome_field.tiles.columns, NewMapDialog.BIOME_COLUMNS)


## Every open biome and every enclosed place New map offers (NewMapDialog.enclosed_biomes) is a
## Start-from tile; a held-back enclosed biome (the core cave) is served by the library but is not.
func test_new_map_dialog_offers_open_and_enclosed_places() -> void:
	var held: Array[String] = []
	var offered: Array[String] = []
	var enclosed := NewMapDialog.enclosed_biomes(PaletteLibrary.DEFAULT_ROOT)
	for biome in PaletteLibrary.biomes():
		if not PaletteLibrary.is_enclosed(biome) or enclosed.has(biome):
			offered.append(String(biome["id"]))
		else:
			held.append(String(biome["id"]))
	assert_has(held, "cave_summer_s1", "the core cave is in the library, enclosed and held back")
	var dialog := NEW_MAP_SCENE.instantiate() as NewMapDialog
	_host.add_child(dialog)
	await get_tree().process_frame
	for biome_id in held:
		assert_false(dialog.biome_field.tiles.has_node(biome_id), "%s is not offered" % biome_id)
	for biome_id in offered:
		assert_true(dialog.biome_field.tiles.has_node(biome_id), "%s is offered" % biome_id)


## At 720p Auto (a 1371x771 canvas) and at 150% on 1080p (the smallest canvas, 1280x720) the
## wide sheet shows every field without scrolling, the Landform row included.
func test_new_map_dialog_needs_no_scroll_on_short_canvases() -> void:
	for canvas in [CANVAS_720P_AUTO, Vector2i(CANVAS)]:
		_host.size = canvas
		var dialog := NEW_MAP_SCENE.instantiate() as NewMapDialog
		_host.add_child(dialog)
		var what := "new map dialog on %s" % str(canvas)
		await _assert_fits(what, dialog.create_button, Vector2(canvas))
		var scroll := dialog._scroll
		var fields := scroll.get_child(0) as Control
		assert_almost_eq(_sheet(dialog).size.x, NewMapDialog.WIDE_SHEET_WIDTH, 0.5)
		var wanted := fields.get_combined_minimum_size().y
		var shown := "%s: %.0f of %.0f" % [what, scroll.size.y, wanted]
		assert_true(scroll.size.y >= wanted - SLACK_PX, shown)
		dialog.free()


## On either sheet the three fields share one track: a size tile is a biome tile's width and
## starts at the same left edge, and on the 960 sheet the landforms fill one line of it.
func test_new_map_fields_share_one_track() -> void:
	for canvas in [CANVAS_720P_AUTO, Vector2i(1920, 1080)]:
		_host.size = canvas
		var dialog := NEW_MAP_SCENE.instantiate() as NewMapDialog
		_host.add_child(dialog)
		var what := "new map dialog on %s" % str(canvas)
		await _assert_fits(what, dialog.create_button, Vector2(canvas))
		var sizes := _tiles(dialog.size_field)
		var biomes := _tiles(dialog.biome_field)
		var landforms := _tiles(dialog.landform_field)
		for i in sizes.size():
			assert_almost_eq(sizes[i].size.x, biomes[i].size.x, SLACK_PX, "%s: size tile" % what)
			assert_almost_eq(
				sizes[i].global_position.x, biomes[i].global_position.x, SLACK_PX, what
			)
		if canvas == CANVAS_720P_AUTO:
			assert_almost_eq(landforms[0].size.x, biomes[0].size.x, SLACK_PX, "%s: landform" % what)
			var first_line := 0
			for tile in biomes:
				if is_equal_approx(tile.position.y, biomes[0].position.y):
					first_line += 1
			assert_eq(first_line, NewMapDialog.BIOME_COLUMNS_WIDE, "%s: biome line" % what)
		dialog.free()


## Join in place with a code typed and a failure under the card (the longest message, the
## version gate's), at 1280x720 and on 720p at Auto: the card keeps its size, the message
## wraps under it, and the column still ends on its sheet.
func test_join_in_place_fits() -> void:
	for canvas in [Vector2i(CANVAS), CANVAS_720P_AUTO]:
		_host.size = canvas
		var title := _title()
		var what := "Join in place on a %s canvas" % str(canvas)
		await _assert_fits(what, title.quit_button, Vector2(canvas))
		title.play_together.open_join()
		title.play_together.code_edit.text = "2kq9xw1vb7ma3"
		title.show_join_status(
			SessionFlow.JOIN_FAILED, VersionGate.mismatch_message("0.2.9", "0.2.10")
		)
		await _assert_fits(what, title.play_together.status_label, Vector2(canvas))
		_assert_card_whole(what, title)
		var field := _drawn_rect(title.play_together.code_edit)
		assert_true(_drawn_rect(title.play_together.pill).encloses(field), "%s: field" % what)
		title.free()


## Entering Join, a failure and the longest failure never move the card or anything below it:
## Resume and the join's line trade places in one slot under the card, as tall as the taller.
func test_join_in_place_moves_nothing() -> void:
	for canvas in [Vector2i(CANVAS), CANVAS_720P_AUTO, Vector2i(1920, 1080)]:
		_host.size = canvas
		var title := _title()
		var what := "the top bar on a %s canvas" % str(canvas)
		await _assert_fits(what, title.quit_button, Vector2(canvas))
		var card := title.play_together
		var rest := [card.pill.get_global_rect(), title.grid.get_global_rect()]
		var version := VersionGate.mismatch_message("0.2.9", "0.2.10")
		var steps := [
			func() -> void: card.open_join(),
			func() -> void: title.show_join_status(SessionFlow.JOIN_CONNECTING),
			func() -> void: title.show_join_status(SessionFlow.JOIN_FAILED, SessionFlow.NO_ROOM),
			func() -> void: title.show_join_status(SessionFlow.JOIN_FAILED, version),
			func() -> void: card.close_join(),
		]
		for i in steps.size():
			(steps[i] as Callable).call()
			await wait_process_frames(3)
			var now := [card.pill.get_global_rect(), title.grid.get_global_rect()]
			assert_eq(now[0], rest[0], "%s, step %d: the card stays" % [what, i])
			assert_eq(now[1], rest[1], "%s, step %d: the library stays" % [what, i])
		var slot := card.slot.get_global_rect()
		assert_true(slot.encloses(title.resume_entry.get_global_rect()), "%s: Resume" % what)
		title.free()


## The Play together card at its own size, on the top bar's plaque.
func _assert_card_whole(what: String, title: TitleScreen) -> void:
	var pill := _drawn_rect(title.play_together.pill)
	assert_almost_eq(pill.size.x, PlayTogetherCard.CARD_SIZE.x, SLACK_PX, "%s: card width" % what)
	assert_almost_eq(pill.size.y, PlayTogetherCard.CARD_SIZE.y, SLACK_PX, "%s: card height" % what)
	var plaque := _drawn_rect(title.play_plaque)
	assert_true(plaque.encloses(pill), "%s: the card on its plaque" % what)


## The selected map's card lies inside the grid's view as it opens (the grid scrolls to it); the
## right column is one width and one left edge: the panel MapPanel.WIDTH wide under the Play
## together plaque, a step under it, right of the grid, its Play in view; the grid starts right
## under the wordmark row and its sticky heading, and runs to the canvas's foot; three columns of
## cards or more.
func _assert_library_shows(what: String, title: TitleScreen) -> void:
	var view := _drawn_rect(title.grid).grow(SLACK_PX)
	var card := title.grid.card_for(String(title.selected_level().get("path", "")))
	assert_not_null(card, "%s: a map selected" % what)
	var shown := _drawn_rect(card)
	assert_true(view.encloses(shown), "%s: the card in view %s of %s" % [what, shown, view])
	assert_gte(title.grid.per_line(), 3, "%s: three columns or more" % what)
	var panel_rect := _drawn_rect(title.map_panel)
	assert_true(title.map_panel.is_visible_in_tree(), "%s: its panel" % what)
	assert_almost_eq(panel_rect.size.x, MapPanel.WIDTH, SLACK_PX, "%s: the panel's width" % what)
	assert_gte(panel_rect.position.x, view.end.x - 2.0 * SLACK_PX, "%s: right of the grid" % what)
	var plaque := _drawn_rect(title.play_plaque)
	assert_almost_eq(panel_rect.position.x, plaque.position.x, SLACK_PX, "%s: one edge" % what)
	assert_almost_eq(panel_rect.size.x, plaque.size.x, SLACK_PX, "%s: one width" % what)
	assert_almost_eq(panel_rect.position.y, plaque.end.y + 12.0, 1.0, "%s: under it" % what)
	var play := _drawn_rect(title.map_panel.play_button)
	assert_true(panel_rect.grow(SLACK_PX).encloses(play), "%s: Play in the panel" % what)
	var heading := _drawn_rect(title.sticky_heading)
	assert_lt(heading.position.y, _drawn_rect(title.masthead).end.y + 24.0, "%s: no gap" % what)
	assert_almost_eq(view.position.y, heading.end.y + 4.0, 1.0, "%s: the clip under it" % what)
	var canvas_foot := title.get_viewport().get_visible_rect().size.y
	assert_almost_eq(view.end.y, canvas_foot + SLACK_PX, 1.0, "%s: to the foot" % what)


## Over an empty library New map stands alone with its first-map line on one line, and the
## Bundled map under it shows its name with no scroll at 1280x720 and on 720p at Auto.
func test_an_empty_library_shows_the_bundled_name_unscrolled() -> void:
	for canvas in [Vector2i(CANVAS), CANVAS_720P_AUTO]:
		_host.size = canvas
		var bundled := LEVEL.duplicate()
		bundled.name = "Old Mill"
		bundled.map_path = "res://maps/old_mill.glb"
		var title := TITLE_SCENE.instantiate() as TitleScreen
		title.level_provider = func() -> Array[Dictionary]: return [bundled]
		title.session_provider = func() -> Array[Dictionary]: return SESSIONS.duplicate(true)
		_host.add_child(title)
		var what := "an empty library on a %s canvas" % str(canvas)
		await _assert_fits(what, title.new_map_card, Vector2(canvas))
		assert_true(title.new_map_card.is_empty_library(), what)
		assert_eq(title.new_map_card.caption.get_line_count(), 1, "%s: one line" % what)
		var name_rect := _drawn_rect(title.grid._cards[0]._name)
		var view := _drawn_rect(title.grid).grow(SLACK_PX)
		assert_eq(title.grid.scroll_vertical, 0, what)
		assert_true(
			view.encloses(name_rect), "%s: Old Mill's name %s in %s" % [what, name_rect, view]
		)
		assert_lte(name_rect.end.y, canvas.y - 24.0, "%s: above the foot's room" % what)
		title.free()


## The panel needs no scroll on any canvas the game gives for the longest map of the player's
## own (a two-line description, an author, facts on two lines, Edit map and Reload from
## Blender), and a Bundled map's panel keeps its shape in the same place: the same picture and
## no taller.
func test_the_panel_fits_with_no_scroll() -> void:
	for canvas in [Vector2i(CANVAS), CANVAS_720P_AUTO, CANVAS_768P_AUTO, Vector2i(1920, 1080)]:
		_host.size = canvas
		var own := LEVEL.duplicate()
		own.description = "A ford under old willows, where the road meets the river"
		own.author = "Hannah"
		own.map_path = "map.glb"
		own.map_document = "map.ttmap"
		own.modified_at = 500
		var bundled := LEVEL.duplicate()
		bundled.folder = "_fit_mill"
		bundled.path = "user://x/_fit_mill/"
		bundled.name = "Old Mill"
		bundled.map_path = "res://maps/old_mill.glb"
		var title := TITLE_SCENE.instantiate() as TitleScreen
		title.level_provider = func() -> Array[Dictionary]: return [own, bundled]
		title.updated_provider = func(_folder: String) -> bool: return true
		title.session_provider = func() -> Array[Dictionary]: return SESSIONS.duplicate(true)
		_host.add_child(title)
		title.map_panel.is_updated = func(_folder: String) -> bool: return true
		title.map_panel.footprint = func(_info: Dictionary) -> Vector2: return Vector2(150, 100)
		title.map_panel.show_map(title.selected_level())
		var what := "the panel on a %s canvas" % str(canvas)
		await _assert_fits(what, title.map_panel.reload_button, Vector2(canvas))
		_assert_library_shows(what, title)
		var panel := title.map_panel
		assert_eq(panel.description_label.get_line_count(), 2, "%s: two lines" % what)
		assert_true(panel.author_label.is_visible_in_tree(), "%s: the author" % what)
		assert_false(panel._scroll.get_v_scroll_bar().visible, "%s: no scroll" % what)
		var scroll := _drawn_rect(panel._scroll).grow(SLACK_PX)
		assert_true(scroll.encloses(_drawn_rect(panel.played_label)), "%s: the facts" % what)
		var rect := _drawn_rect(panel)
		assert_lte(rect.end.y, canvas.y - 24.0 + SLACK_PX, "%s: clear of the foot" % what)
		var picture := panel.picture_height()
		var width := panel.picture_well.size.x
		assert_lte(width / picture, MapPanel.WIDE_ASPECT + 0.02, "%s: picture %d" % [what, picture])
		title.grid.card_for(String(bundled.path))._on_pressed()
		await wait_process_frames(4)
		var shipped := _drawn_rect(panel)
		assert_eq(shipped.position, rect.position, "%s: in the same place" % what)
		assert_eq(panel.picture_height(), picture, "%s: the same picture" % what)
		assert_lte(shipped.size.y, rect.size.y, "%s: no taller" % what)
		assert_false(panel._scroll.get_v_scroll_bar().visible, "%s: Bundled, no scroll" % what)
		title.free()


## The room as the GM sees it: four players, three maps (one long name), one selected.
func test_room_fits() -> void:
	var room := RoomScreen.new()
	room.connect_network = false
	_host.add_child(room)
	room.panel.set_code(LobbyCode.encode(109775244321098765))
	room.panel.show_session(_room_summary(""), "enet-1", true)
	room.panel.select("hollow")
	await _assert_fits("room", room.panel.action_button)


## The room drawer over a table, open on another map than the one out.
func test_room_drawer_fits() -> void:
	var layer := CanvasLayer.new()
	_host.add_child(layer)
	var drawer := RoomDrawer.new()
	drawer.connect_network = false
	drawer.theme = ThemeColors.glass_theme()
	drawer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	layer.add_child(drawer)
	drawer.panel.set_code(LobbyCode.encode(109775244321098765))
	drawer.panel.show_session(_room_summary("mill"), "enet-1", true)
	drawer.panel.select("hollow")
	var hints := _play_hints()
	drawer.open()
	await _assert_fits("room drawer", drawer.panel.action_button)
	_assert_uncovered("hint bar beside the room drawer", hints)


## A full shelf with a changed map selected: its Save into map and Discard line adds a row's
## height under it, and End session still lies on the canvas (the room's shelf scrolls, the
## drawer's column scrolls and pins its action and foot).
func test_room_fits_with_a_changed_map_selected() -> void:
	var room := RoomScreen.new()
	room.connect_network = false
	_host.add_child(room)
	room.panel.show_session(_room_summary("", true), "enet-1", true)
	room.panel.show_changes({"mill": true, "fen": false})
	room.panel.select("mill")
	await _assert_fits("room with a changed map selected", room.panel.leave_button)
	assert_not_null(room.panel.shelf_rows.get_node_or_null("Changes_mill"), "its actions show")
	room.free()
	var layer := CanvasLayer.new()
	_host.add_child(layer)
	var drawer := RoomDrawer.new()
	drawer.connect_network = false
	drawer.theme = ThemeColors.glass_theme()
	drawer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	layer.add_child(drawer)
	drawer.panel.show_session(_room_summary("hollow", true), "enet-1", true)
	drawer.panel.show_changes({"hollow": true, "mill": true})
	drawer.panel.select("mill")
	drawer.open()
	await _assert_fits("room drawer with a changed map selected", drawer.panel.leave_button)
	assert_true(drawer.panel.action_button.is_visible_in_tree(), "the move shows too")


## On a tall canvas the drawer's column holds the whole shelf with a changed map's line, the
## action right under it: no row clipped under the action. Opened a second time on another
## changed map, the layout can keep the column a row short (488 of 540 px, Fen Crossing
## under the action) until RoomPanel._fit_drawer() sorts it again.
func test_room_drawer_column_holds_its_changes_line() -> void:
	_host.size = Vector2i(1920, 1080)
	var layer := CanvasLayer.new()
	_host.add_child(layer)
	var drawer := RoomDrawer.new()
	drawer.connect_network = false
	drawer.theme = ThemeColors.glass_theme()
	drawer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	layer.add_child(drawer)
	# As the GM uses it: opened with the table's row selected, closed, opened again on Old Mill.
	for key in ["hollow", "mill"]:
		drawer.panel.show_session(_room_summary("hollow"), "enet-1", true)
		drawer.panel.select("mill")
		drawer.open()
		drawer.panel.show_changes({"hollow": true, "mill": true})
		(drawer.panel.shelf_rows.get_node("Map_%s" % key) as Button).pressed.emit()
		await wait_seconds(0.6)
		if key == "hollow":
			drawer.close()
			await wait_seconds(0.6)
	await _assert_fits("room drawer, tall", drawer.panel.leave_button, Vector2(1920, 1080))
	var shown := drawer.panel.column_scroll.get_global_rect()
	var fen := drawer.panel.shelf_rows.get_node("Map_fen") as Control
	assert_lte(fen.get_global_rect().end.y, shown.end.y + SLACK_PX, "the last row in view")
	var action := drawer.panel.action_button.get_global_rect()
	assert_gte(action.position.y, fen.get_global_rect().end.y, "the action under the shelf")


## Over a table at 720 (Auto) the room is a card as wide as the plates, and with four
## players and the shelf it holds the code, Copy, the shelf and Save map without scrolling.
func test_room_card_is_plate_wide_and_does_not_scroll_at_720() -> void:
	_host.size = CANVAS_720P_AUTO
	var layer := CanvasLayer.new()
	_host.add_child(layer)
	var drawer := RoomDrawer.new()
	drawer.connect_network = false
	drawer.theme = ThemeColors.glass_theme()
	drawer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	layer.add_child(drawer)
	drawer.panel.set_code(LobbyCode.encode(109775244321098765))
	drawer.panel.show_session(_room_summary("hollow"), "enet-1", true)
	drawer.show_save(true, true)
	drawer.open()
	await wait_seconds(0.6)
	await _assert_fits("room card at 720", drawer.save_pebble, Vector2(CANVAS_720P_AUTO))
	assert_eq(RoomDrawer.WIDTH, Plate.WIDTH, "the card is the plates' width")
	assert_almost_eq(drawer._panel.size.x, Plate.WIDTH, SLACK_PX, "and grows no wider")
	var scroll := drawer.panel.column_scroll
	assert_eq(scroll.vertical_scroll_mode, ScrollContainer.SCROLL_MODE_DISABLED, "it never scrolls")
	var column := drawer.panel.content_column()
	assert_lte(column.get_combined_minimum_size().y, scroll.size.y + SLACK_PX, "the shelf whole")
	var shown: Array[Control] = [
		drawer.panel.code_label, drawer.panel.copy_button, drawer.save_pebble, column
	]
	for control in shown:
		assert_true(control.is_visible_in_tree(), "%s shows" % control.name)
		var rect := control.get_global_rect()
		assert_lte(
			rect.end.y, float(CANVAS_720P_AUTO.y) + SLACK_PX, "%s on the canvas" % control.name
		)


## The sample session: four players and three maps (one long name), or with `full` five.
func _room_summary(table: String, full := false) -> Dictionary:
	var shelf := []
	var specs := [
		["hollow", "Mossy Hollow, the long way round past the mill"],
		["mill", "Old Mill"],
		["fen", "Fen Crossing"],
	]
	if full:
		specs.append_array([["tarn", "Heron Tarn"], ["keep", "The Broken Keep"]])
	for spec in specs:
		shelf.append({"folder": spec[0], "map_path": "", "hashes": {}, "name": spec[1]})
	var players := {}
	var names := ["Marigold", "Ranger", "Starling", "Wren"]
	for i in names.size():
		players["enet-%d" % (i + 1)] = {"name": names[i], "peer_id": i + 1}
	return {
		"open": table == "",
		"table": table,
		"shelf": shelf,
		"players": players,
		"holdings": {"enet-1": ["hollow", "mill", "fen"], "enet-2": ["hollow"]},
	}


func test_authoring_drawer_fits() -> void:
	var layer := CanvasLayer.new()
	_host.add_child(layer)
	var panel := AuthoringPanel.new()
	panel.theme = AuthoringChrome.surface_theme()
	panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	layer.add_child(panel)
	var hints := _play_hints()
	for pane in [
		AuthoringPanel.TOOL_BIOME,
		AuthoringPanel.TOOL_THIN,
		AuthoringPanel.TOOL_PLACE,
		AuthoringPanel.TOOL_SCULPT,
		AuthoringPanel.TOOL_PAINT,
		AuthoringPanel.TOOL_WATER,
		AuthoringPanel.TOOL_BRIDGE,
		WallTool.ID,
		StructureTool.ID,
		VillageTool.ID,
		FireTool.ID,
	]:
		var hub := ToolRegistry.hub_of(pane)
		if hub != panel._rail.selected or not panel.is_open:
			panel._on_rail_item_pressed(hub)
		panel.show_tool_pane(pane)
		await _assert_fits("authoring drawer on %s" % pane, panel.tool_pane(pane))
		_assert_uncovered("hint bar beside the authoring drawer on %s" % pane, hints)


func test_play_hud_visuals_drawer_and_asset_browser_fit() -> void:
	var play := PLAY_SCENE.instantiate()
	_host.add_child(play)
	var menu: Node = play.get_node("GameplayMenu")
	var drawer := menu.get("level_edit_panel") as LevelEditPanel
	drawer.initialize(LevelData.new())
	# A change standing, so every pane is measured with the foot (Revert look, Save look).
	drawer._mark_dirty()
	var hints := _play_hints()
	# The time pebble opens the Visuals on a pane; the Tokens pebble the browser.
	for pane in LevelEditPanel.PANE_IDS:
		drawer.open_pane(pane)
		await _assert_fits("play HUD, visuals drawer on %s" % pane, drawer)
		assert_eq(drawer._rail.selected, pane)
		_assert_uncovered("hint bar beside the visuals drawer on %s" % pane, hints)
	drawer.mark_clean()
	drawer.close()
	menu.call(&"_on_tokens_pressed")
	var browser := menu.get_node("AssetBrowserContainer") as Control
	await _assert_fits("play HUD with the asset browser", browser)


## At 720p Auto the hint bar slides into the board the Visuals drawer leaves free, centered
## there and whole, and comes back to the window's center when the drawer closes.
func test_hint_bar_centers_beside_the_visuals_drawer_at_720p_auto() -> void:
	_host.size = CANVAS_720P_AUTO
	var play := PLAY_SCENE.instantiate()
	_host.add_child(play)
	var drawer := play.get_node("GameplayMenu").get("level_edit_panel") as LevelEditPanel
	drawer.initialize(LevelData.new())
	var hints := _play_hints()
	drawer._on_rail_item_pressed(&"sun")
	await _assert_fits("hint bar beside the drawer", drawer, Vector2(CANVAS_720P_AUTO))
	_assert_uncovered("hint bar beside the drawer at 720p Auto", hints)
	var bar := _drawn_rect(_backdrop(hints))
	assert_almost_eq(_drawn_alpha(_backdrop(hints)), 1.0, 0.01, "the bar shows whole")
	var free_center := drawer.covered_span().x / 2.0
	assert_almost_eq(bar.get_center().x, free_center, 1.0, "centered in the free board")
	drawer.mark_clean()
	drawer.close()
	await _assert_fits("hint bar, drawer closed", _backdrop(hints), Vector2(CANVAS_720P_AUTO))
	bar = _drawn_rect(_backdrop(hints))
	assert_almost_eq(bar.get_center().x, CANVAS_720P_AUTO.x / 2.0, 1.0, "back in the center")


## The street (eye) hint row, the real set (CameraRig.play_hints), beside the Visuals drawer at
## 720p Auto: whole, on the canvas and clear of the drawer, as the orbit row is.
func test_street_hint_row_fits_beside_the_visuals_drawer_at_720p_auto() -> void:
	_host.size = CANVAS_720P_AUTO
	var play := PLAY_SCENE.instantiate()
	_host.add_child(play)
	var drawer := play.get_node("GameplayMenu").get("level_edit_panel") as LevelEditPanel
	drawer.initialize(LevelData.new())
	var hints := _play_hints(true)
	drawer._on_rail_item_pressed(&"sun")
	await _assert_fits("street hint row beside the drawer", drawer, Vector2(CANVAS_720P_AUTO))
	_assert_uncovered("the street hint row beside the drawer at 720p Auto", hints)
	var bar := _drawn_rect(_backdrop(hints))
	assert_true(
		Rect2(Vector2.ZERO, Vector2(CANVAS_720P_AUTO)).encloses(bar), "on the canvas: %s" % bar
	)
	assert_almost_eq(_drawn_alpha(_backdrop(hints)), 1.0, 0.01, "the bar shows whole")
	assert_lte(_chip_lines(hints), 2, "at most two lines")
	drawer.mark_clean()
	drawer.close()


func test_pause_menu_fits() -> void:
	var pause := PAUSE_SCENE.instantiate()
	_host.add_child(pause)
	await _assert_fits("pause menu", _sheet(pause))


func test_danger_confirmation_fits() -> void:
	var dialog := CONFIRM_SCENE.instantiate()
	_host.add_child(dialog)
	dialog.setup(
		"Return to title?",
		PauseOverlay.leave_consequence(true, true, true),
		"Return to title",
		"Cancel",
		Callable(),
		Callable(),
		"Danger"
	)
	# With unsaved token moves the footer holds three buttons; the sheet stays 420.
	dialog.add_alternate_action(PauseOverlay.SAVE_FIRST, Callable())
	await _assert_fits("danger confirmation", dialog.confirm_button)
	var sheet := dialog.get_node("CenterContainer/PanelContainer") as Control
	assert_almost_eq(sheet.size.x, 420.0, 1.0, "a confirm is the 420 sheet (S5)")


func test_toasts_fit() -> void:
	var toasts := TOASTS_SCENE.instantiate()
	_host.add_child(toasts)
	toasts.show_toast("Map saved", ToastContainer.ToastType.SUCCESS, 30.0)
	toasts.show_toast(
		"Removed “Marigold”", ToastContainer.ToastType.INFO, 30.0, "Undo", func(): pass
	)
	var refusal: String = preload("res://scenes/root.gd").authoring_refusal(null, true)
	toasts.show_toast(refusal, ToastContainer.ToastType.WARNING, 30.0)
	toasts.show_toast(MapLoadError.text("", "Mossy Hollow"), ToastContainer.ToastType.ERROR, 30.0)
	await _assert_fits("four toasts", toasts.toast_vbox)
	assert_eq(toasts.toast_vbox.get_child_count(), 4)


## The builder's panel asks for PANEL_SHARE of the canvas (1101x619); its panes may need more
## height, never past WINDOW_MARGIN from the canvas edges.
func test_every_avatar_builder_pane_fits() -> void:
	var builder := AvatarBuilder.open_for_new(_host, RECIPE, "Plum")
	for spec in AvatarBuilder.PANES:
		builder._rail.select(spec[0])
		await _assert_fits("avatar builder on %s" % spec[2], builder.panel)
		assert_almost_eq(builder.panel.size.x, 1101.0, 1.0)
		assert_lte(builder.panel.size.y, CANVAS.y - 2.0 * AvatarBuilder.WINDOW_MARGIN, spec[2])


func test_avatar_roster_fits() -> void:
	var roster := AvatarRoster.open(_host)
	await _assert_fits("avatar roster", roster.panel)


func test_help_overlay_fits() -> void:
	var help := HELP_SCENE.instantiate()
	_host.add_child(help)
	await _assert_fits("help overlay", _sheet(help))


## The measure tool's own keys lead and the camera keys step out (MeasureTool.hints_for), so
## its row is one line at 150%, whole and clear of the drawers and obstacles. The play row beside
## an open drawer is held to the free board: where it is longer it wraps onto a second line
## inside it rather than running past either edge.
func test_a_long_hint_row_wraps_inside_the_canvas() -> void:
	var play := PLAY_SCENE.instantiate()
	_host.add_child(play)
	var drawer := play.get_node("GameplayMenu").get("level_edit_panel") as LevelEditPanel
	drawer.initialize(LevelData.new())
	var hints := _play_hints()
	hints.set_tool_hints(
		MeasureTool.hints_for(MeasureTool.Mode.LINE, MeasureTool.State.PLACING_START)
	)
	await _assert_fits("the measure hint row", _backdrop(hints))
	var bar := _drawn_rect(_backdrop(hints))
	assert_true(Rect2(Vector2.ZERO, CANVAS).encloses(bar), "the row on the canvas: %s" % bar)
	assert_almost_eq(_drawn_alpha(_backdrop(hints)), 1.0, 0.01, "and shown")
	assert_eq(_chip_lines(hints), 1, "the measure row on one line")
	_assert_uncovered("the measure hint row", hints)
	hints.clear_tool_hints()
	drawer._on_rail_item_pressed(&"sun")
	await _assert_fits("the play hint row beside the drawer", drawer)
	_assert_uncovered("the play hint row beside the drawer", hints)
	var room := drawer.covered_span().x - 2.0 * InputHints.DRAWER_CLEARANCE
	assert_lte(_backdrop(hints).size.x, room + SLACK_PX, "held to the free board")


## How many lines the hint row's chips lie on.
func _chip_lines(hints: InputHints) -> int:
	var tops := {}
	for chip in hints.hints_container.get_children():
		tops[roundi((chip as Control).position.y)] = true
	return tops.size()


## An AnimatedCanvasLayerPanel's sheet.
func _sheet(layer: Node) -> Control:
	return layer.get_node("CenterContainer/PanelContainer") as Control


## The title with one saved level selected, so its map panel shows, and two saved
## sessions, so the Resume entry shows with its older-sessions menu.
func _title() -> TitleScreen:
	var title := TITLE_SCENE.instantiate() as TitleScreen
	title.level_provider = func() -> Array[Dictionary]: return [LEVEL.duplicate()]
	title.session_provider = func() -> Array[Dictionary]: return SESSIONS.duplicate(true)
	_host.add_child(title)
	return title


## The next shown sibling after `control` that is not a spacer (a bare Control).
func _next_shown(control: Control) -> Control:
	var parent := control.get_parent()
	for i in range(control.get_index() + 1, parent.get_child_count()):
		var next := parent.get_child(i) as Control
		if next.visible and next.get_class() != "Control":
			return next
	return null


## The vertical space between `upper`'s bottom and `lower`'s top.
func _gap(upper: Control, lower: Control) -> float:
	return lower.get_global_rect().position.y - upper.get_global_rect().end.y


func _tiles(field: TileField) -> Array[Control]:
	var out: Array[Control] = []
	for child in field.tiles.get_children():
		if child is Button:
			out.append(child as Control)
	return out


## A hint bar in the host with play's base row (CameraRig.play_hints, GameplayMenuController's
## default), of the orbit view or, with `street`, the street.
func _play_hints(street: bool = false) -> InputHints:
	var hints := HINTS_SCENE.instantiate() as InputHints
	_host.add_child(hints)
	hints.set_hints(CameraRig.play_hints(street))
	return hints


func _backdrop(hints: InputHints) -> Control:
	return hints.get_node("%BackdropPanel") as Control


## No open drawer's panel or handle, no obstacle and no floor (InputHints.OBSTACLES, FLOORS) lies
## over the hint bar where it draws (offset transforms included); a bar that is not showing
## is out of the way.
func _assert_uncovered(what: String, hints: InputHints) -> void:
	var backdrop := _backdrop(hints)
	assert_true(backdrop.is_visible_in_tree(), "%s is in the tree" % what)
	if _drawn_alpha(backdrop) < 0.01:
		return
	var rect := _drawn_rect(backdrop)
	var covers: Array[Control] = []
	for node in get_tree().get_nodes_in_group(DrawerContainer.GROUP):
		var drawer := node as DrawerContainer
		if _host.is_ancestor_of(drawer) and drawer.is_open:
			covers.append_array([drawer._panel, drawer._tab_control])
	for group in [InputHints.OBSTACLES, InputHints.FLOORS]:
		for node in get_tree().get_nodes_in_group(group):
			if _host.is_ancestor_of(node):
				covers.append(node as Control)
	var under := PackedStringArray()
	for part in covers:
		if part.is_visible_in_tree() and _drawn_rect(part).intersects(rect):
			under.append("%s under %s" % [str(rect), _host.get_path_to(part)])
	assert_eq(under.size(), 0, "%s is clear of drawers and buttons: %s" % [what, "; ".join(under)])


## Where `control` draws: its rect moved by every offset transform on it and its ancestors.
func _drawn_rect(control: Control) -> Rect2:
	var rect := control.get_global_transform_with_canvas() * Rect2(Vector2.ZERO, control.size)
	var node: Node = control
	while node is Control:
		var each := node as Control
		if each.offset_transform_enabled:
			rect.position += each.offset_transform_position
		node = node.get_parent()
	return rect


## The alpha `control` draws with: its modulate times its ancestors' up to the canvas layer.
func _drawn_alpha(control: Control) -> float:
	var alpha := control.self_modulate.a
	var node: Node = control
	while node is CanvasItem:
		alpha *= (node as CanvasItem).modulate.a
		node = node.get_parent()
	return alpha


## Run the entrance tweens to their end, let the containers sort, and assert that every visible
## control under the host lies on the canvas, `subject` among them (so the walk saw the screen).
func _assert_fits(what: String, subject: Control, canvas: Vector2 = CANVAS) -> void:
	await wait_process_frames(2)
	for tween in get_tree().get_processed_tweens():
		tween.custom_step(SETTLE_S)
	await wait_process_frames(3)
	assert_true(is_instance_valid(subject) and subject.is_visible_in_tree(), "%s shows" % what)
	if is_instance_valid(subject):
		assert_gt(subject.size.x * subject.size.y, 0.0, "%s has a size" % what)
	var outside := PackedStringArray()
	_walk(_host, Rect2(Vector2.ZERO, canvas).grow(SLACK_PX), outside)
	assert_eq(
		outside.size(), 0, "%s lies on the %s canvas: %s" % [what, canvas, "; ".join(outside)]
	)


func _walk(node: Node, canvas: Rect2, outside: PackedStringArray) -> void:
	if node is CanvasLayer and not (node as CanvasLayer).visible:
		return
	if node is Window:
		return
	# A closed drawer parks its panel past the edge on purpose; its rail is checked open.
	if node is DrawerContainer and not (node as DrawerContainer).is_open:
		return
	if node is Control:
		var control := node as Control
		if not control.is_visible_in_tree():
			return
		var rect := control.get_global_transform_with_canvas() * Rect2(Vector2.ZERO, control.size)
		if rect.size.x > 0.0 and rect.size.y > 0.0 and not canvas.encloses(rect):
			outside.append("%s at %s" % [_host.get_path_to(control), str(rect)])
		if control is ScrollContainer:
			return
	for child in node.get_children():
		_walk(child, canvas, outside)
