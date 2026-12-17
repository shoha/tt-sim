extends GutTest

## What a map offers (MapOffer): an open map offers every tool and control as before; an enclosed
## map (the enclosed look) hides Water, Fire, Buildings and Villages, shows Biome and Sculpt greyed
## with a one-line reason, keeps Place, Paint, Build (Walls, Rooms) and Light, and in play hides
## Sky and Weather and draws no weather. The rail, the keys, Build's tabs, the keys line and the F1
## list all follow the one rule.

const TEMP_SETTINGS := "user://test_map_offer_settings.cfg"
const OFFERED_ENCLOSED: Array[StringName] = [
	&"place", &"thin_clear", &"paint", &"path", &"build", &"wall", &"rooms", &"light"
]


func before_each() -> void:
	UiPreferences.settings_path = TEMP_SETTINGS


func after_each() -> void:
	UiPreferences.settings_path = Paths.SETTINGS_PATH
	if FileAccess.file_exists(TEMP_SETTINGS):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(TEMP_SETTINGS))
	Wind.set_from_weather(WeatherSettings.default())


func _enclosed() -> MapOffer:
	return MapOffer.of_look(RenderStyle.enclosed_look())


func _open() -> MapOffer:
	return MapOffer.of_look({"style": RenderStyle.PAINTED, "sheet": "", "mood": ""})


## A controller with a panel and a brush over a flat map with a terrain section, its rail
## refreshed and offered as `offer` says, as after an open.
func _controller(offer: MapOffer) -> AuthoringController:
	var doc := MapDocument.create_flat(Vector2i(20, 20), "grass", "v", 9)
	doc.terra = TerraDoc.new()
	var map := Node3D.new()
	map.name = "LevelMap"
	add_child_autofree(map)
	map.add_child(AuthoredTerrain.create(doc))
	var editor := AuthoringEditor.create(doc, map, AuthoringHistory.new())
	var controller := AuthoringController.new()
	add_child_autofree(controller)
	var panel := AuthoringPanel.new()
	add_child_autofree(panel)
	var brush := BrushTool.new()
	add_child_autofree(brush)
	brush.editor = editor
	controller.panel = panel
	controller.brush = brush
	controller.editor = editor
	controller.document = doc
	controller.offer = offer
	controller.call("_refresh_tools")
	return controller


func _rail(panel: AuthoringPanel) -> IconRail:
	return panel.get("_rail")


func _button(panel: AuthoringPanel, id: StringName) -> Button:
	return (_rail(panel).get("_buttons") as Dictionary)[id]


func test_an_open_map_offers_every_tool_and_control() -> void:
	var offer := _open()
	for tool in ToolRegistry.all():
		assert_true(offer.offers(tool.id), "%s offered" % tool.id)
		assert_eq(offer.reason(tool.id), "")
	for item: Dictionary in LevelEditPanel.RAIL_ITEMS:
		assert_true(offer.shows_section(item.id), "%s shown in play" % item.id)
	var rain := {"rain_intensity": 0.7, "wind_intensity": 0.5}
	assert_eq(offer.weather(rain), rain, "the saved weather is drawn")


func test_an_enclosed_map_hides_greys_and_offers_as_the_owner_answered() -> void:
	var offer := _enclosed()
	assert_true(offer.enclosed)
	for id: StringName in [&"water", &"bridge", &"fire", &"structure", &"village"]:
		assert_eq(offer.tool_offer(id), MapOffer.Offer.HIDDEN, "%s hidden" % id)
	for id: StringName in [&"biome", &"sculpt"]:
		assert_eq(offer.tool_offer(id), MapOffer.Offer.GREYED, "%s greyed" % id)
		assert_true(offer.shows(id))
		assert_false(offer.offers(id))
		var why := offer.reason(id)
		assert_ne(why, "", "%s says why" % id)
		assert_false(why.contains("\n"), "one line")
		assert_lt(why.length(), 70, "short: %s" % why)
	for id in OFFERED_ENCLOSED:
		assert_true(offer.offers(id), "%s offered" % id)
	assert_true(offer.reason(&"sculpt").contains("Build"), "Sculpt's reason names what to use")


func test_the_rules_ids_are_the_registrys() -> void:
	var ids: Array[StringName] = []
	ids.append_array(MapOffer.ENCLOSED_HIDDEN)
	ids.append_array(MapOffer.ENCLOSED_GREYED.keys())
	for id in ids:
		assert_not_null(ToolRegistry.find(id), "%s is a tool" % id)
	var sections := LevelEditPanel.RAIL_ITEMS.map(func(item: Dictionary) -> StringName: return item.id)
	for id in MapOffer.ENCLOSED_PLAY_HIDDEN:
		assert_true(sections.has(id), "%s is a play section" % id)


func test_the_offer_follows_the_saved_look() -> void:
	var level := AuthoringController.new_level()
	level.look = RenderStyle.enclosed_look()
	var back := LevelData.from_dict(level.to_dict())
	assert_true(MapOffer.of_look(back.look).enclosed, "a reopened dungeon asks the same")
	assert_false(MapOffer.of_look(AuthoringController.new_level().look).enclosed)


func test_the_enclosed_rail_shows_biome_place_sculpt_paint_build_light() -> void:
	var panel := _controller(_enclosed()).panel
	var shown: Array[StringName] = []
	for tool in ToolRegistry.rail_tools(ToolDescriptor.AUTHORING):
		if _rail(panel).is_item_visible(tool.id):
			shown.append(tool.id)
	var expected: Array[StringName] = [&"biome", &"place", &"sculpt", &"paint", &"build", &"light"]
	assert_eq(shown, expected)
	for id: StringName in [&"biome", &"sculpt"]:
		assert_true(_button(panel, id).disabled, "%s greyed" % id)
		assert_eq(_button(panel, id).tooltip_text, _enclosed().reason(id), "%s's hover says why" % id)
		assert_false(_rail(panel).item_key_chip(id).visible, "%s shows no key" % id)
	for id: StringName in [&"place", &"paint", &"build", &"light"]:
		assert_false(_button(panel, id).disabled, "%s works" % id)


func test_an_open_maps_rail_is_unchanged() -> void:
	var panel := _controller(_open()).panel
	for tool in ToolRegistry.rail_tools(ToolDescriptor.AUTHORING):
		assert_true(_rail(panel).is_item_visible(tool.id), "%s shown" % tool.id)
		assert_false(_button(panel, tool.id).disabled, "%s enabled" % tool.id)
		assert_eq(_button(panel, tool.id).tooltip_text, tool.rail_tip())
	for tab_id in panel.hub_tabs(BuildTool.ID).tab_ids():
		assert_true(panel.hub_tabs(BuildTool.ID).tab(tab_id).visible, "%s tab shown" % tab_id)


func test_build_offers_walls_and_rooms_on_an_enclosed_map() -> void:
	var panel := _controller(_enclosed()).panel
	var strip := panel.hub_tabs(BuildTool.ID)
	var shown: Array[StringName] = []
	for tab_id in strip.tab_ids():
		if strip.tab(tab_id).visible:
			shown.append(tab_id)
	assert_eq(shown, [WallTool.ID, RoomsTool.ID] as Array[StringName])
	assert_eq(strip.next_enabled(WallTool.ID), RoomsTool.ID, "the key steps Walls to Rooms")
	assert_eq(strip.next_enabled(RoomsTool.ID), WallTool.ID, "and back")


func test_a_greyed_tools_key_and_click_say_why_and_pick_nothing() -> void:
	var panel := _controller(_enclosed()).panel
	watch_signals(panel)
	panel.pick_rail_tool(SculptTool.ID)
	assert_signal_emitted_with_parameters(
		panel, "tool_refused", [SculptTool.ID, _enclosed().reason(SculptTool.ID)]
	)
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	_button(panel, BiomeTool.ID).gui_input.emit(click)
	assert_signal_emitted_with_parameters(
		panel, "tool_refused", [BiomeTool.ID, _enclosed().reason(BiomeTool.ID)]
	)
	assert_signal_not_emitted(panel, "tool_selected", "no tool picked")


func test_a_hidden_tools_key_does_nothing() -> void:
	var controller := _controller(_enclosed())
	var panel := controller.panel
	watch_signals(panel)
	for id: StringName in [WaterTool.ID, FireTool.ID]:
		panel.pick_rail_tool(id)
	assert_signal_not_emitted(panel, "tool_refused", "nothing said")
	assert_signal_not_emitted(panel, "tool_selected", "nothing picked")
	assert_signal_not_emitted(panel, "water_shape_selected")


func test_a_clicked_enabled_item_is_not_refused() -> void:
	var panel := _controller(_enclosed()).panel
	watch_signals(panel)
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	_button(panel, PaintTool.ID).gui_input.emit(click)
	assert_signal_not_emitted(panel, "tool_refused")


func test_the_keys_line_names_only_the_offered_tools() -> void:
	assert_eq(
		AuthoringWelcome.keys_line(false, _enclosed()), "Keys P K U L pick a tool; F1 lists all."
	)
	assert_eq(AuthoringWelcome.keys_line(false, _open()), AuthoringWelcome.keys_line())
	assert_eq(AuthoringWelcome.keys_line(), "Keys B P T K H U F L pick a tool; F1 lists all.")


func test_the_f1_list_follows_the_offer() -> void:
	var context := ToolDescriptor.AUTHORING
	assert_eq(ToolRegistry.help_rows(context, _open()), ToolRegistry.help_rows(context))
	var rows := ToolRegistry.help_rows(context, _enclosed())
	var names: Array = rows.map(func(row: Array) -> String: return String(row[0]))
	for hidden: StringName in MapOffer.ENCLOSED_HIDDEN:
		assert_false(names.has(ToolRegistry.find(hidden).help_name()), "%s not listed" % hidden)
	var sculpt := names.find(ToolRegistry.find(SculptTool.ID).help_name())
	assert_gt(sculpt, -1, "Sculpt is listed")
	assert_eq(String(rows[sculpt][1]), _enclosed().reason(SculptTool.ID).trim_suffix("."))
	assert_true(names.has(ToolRegistry.find(RoomsTool.ID).help_name()), "Rooms is listed")
	assert_eq(rows[sculpt].size(), 3, "a greyed row carries the off mark")
	assert_eq(rows[sculpt][2], ToolRegistry.OFF_ROW)
	var place := names.find(ToolRegistry.find(PlaceTool.ID).help_name())
	assert_eq(rows[place].size(), 2, "an offered row is not marked off")


func test_build_names_walls_and_rooms_on_an_enclosed_map() -> void:
	var build := ToolRegistry.find(BuildTool.ID)
	assert_eq(build.summary_on(_enclosed()), "Walls and rooms.")
	assert_eq(build.summary_on(_open()), build.summary, "an open map keeps its own summary")
	assert_eq(build.summary_on(null), build.summary)
	var rows := ToolRegistry.help_rows(ToolDescriptor.AUTHORING, _enclosed())
	var names: Array = rows.map(func(row: Array) -> String: return String(row[0]))
	var at := names.find(build.help_name())
	assert_eq(String(rows[at][1]), "Walls and rooms", "the F1 row")
	var panel := _controller(_enclosed()).panel
	assert_eq(_button(panel, BuildTool.ID).tooltip_text, "Build (U)\nWalls and rooms.", "the rail")
	var open_panel := _controller(_open()).panel
	assert_eq(_button(open_panel, BuildTool.ID).tooltip_text, build.rail_tip())


func test_play_hides_sky_and_weather_on_an_enclosed_map() -> void:
	var offer := _enclosed()
	assert_false(offer.shows_section(&"sky"))
	assert_false(offer.shows_section(&"weather"))
	for id: StringName in [&"sun", &"color", &"water", &"film", &"world"]:
		assert_true(offer.shows_section(id), "%s stays" % id)
	var hud := PlayHud.new()
	add_child_autofree(hud)
	hud.add_sections(LevelEditPanel.RAIL_ITEMS, func(_id: StringName) -> void: pass)
	for item: Dictionary in LevelEditPanel.RAIL_ITEMS:
		hud.set_section_shown(item.id, offer.shows_section(item.id))
	assert_false(hud.section_pebble(&"sky").visible, "no Sky pebble")
	assert_false(hud.section_pebble(&"weather").visible, "no Weather pebble")
	assert_true(hud.section_pebble(&"color").visible)
	for item: Dictionary in LevelEditPanel.RAIL_ITEMS:
		hud.set_section_shown(item.id, _open().shows_section(item.id))
	assert_true(hud.section_pebble(&"sky").visible, "an open map shows Sky again")
	assert_true(hud.section_pebble(&"weather").visible)


func test_an_enclosed_map_has_no_clock() -> void:
	var manager := LevelEnvironmentManager.new()
	assert_false(manager.has_clock(RenderStyle.enclosed_look()), "no time control in a dungeon")


func test_an_enclosed_map_draws_no_saved_weather() -> void:
	var stormy := {"rain_intensity": 0.9, "fog_intensity": 0.4, "wind_intensity": 0.8}
	var calm := _enclosed().weather(stormy)
	for key: String in ["rain_intensity", "snow_intensity", "fog_intensity", "wind_intensity"]:
		assert_eq(float(calm[key]), 0.0, "%s is calm" % key)
	var game_map := GameMap.new()
	game_map.apply_weather_overrides(stormy, RenderStyle.enclosed_look())
	var weather: Dictionary = Wind.get("_weather")
	assert_eq(float(weather["wind_intensity"]), 0.0, "no wind blows in the dungeon")
	game_map.apply_weather_overrides(stormy, {})
	weather = Wind.get("_weather")
	assert_almost_eq(float(weather["wind_intensity"]), 0.8, 0.001, "an open map's wind blows")
	game_map.free()
