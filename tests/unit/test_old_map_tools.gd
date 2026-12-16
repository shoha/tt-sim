extends GutTest

## An older map, saved without a terrain section, never offers a tool that cannot work on it
## (TerraEditor.fixed_reason): Sculpt, Paint and Water are disabled on the rail with the map's
## reason as their tooltip, their keys pick nothing, Paint's Path tab is off with them, the Water
## hub stays open for Crossing while the map has water, and the map's note shows on every open
## (AuthoringWelcome.show_for) without stacking on the first-strokes card. A map with a section
## keeps every tool. These tests clear TerraEditor.sectionless_edits_for_tests, so they see what a
## player gets.

const TEMP_SETTINGS := "user://test_old_map_tools_settings.cfg"
const GROUND_TOOLS: Array[StringName] = [&"sculpt", &"paint", &"water"]

var _sectionless_edits := false


func before_each() -> void:
	_sectionless_edits = TerraEditor.sectionless_edits_for_tests
	TerraEditor.sectionless_edits_for_tests = false
	UiPreferences.settings_path = TEMP_SETTINGS


func after_each() -> void:
	TerraEditor.sectionless_edits_for_tests = _sectionless_edits
	UiPreferences.settings_path = Paths.SETTINGS_PATH
	if FileAccess.file_exists(TEMP_SETTINGS):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(TEMP_SETTINGS))


## An editor over a flat map, with a terrain section (`with_section`, a bare TerraDoc: the rail asks
## only whether there is one) or without.
func _editor(with_section: bool) -> AuthoringEditor:
	var doc := MapDocument.create_flat(Vector2i(20, 20), "grass", "v", 9)
	var map := Node3D.new()
	map.name = "LevelMap"
	add_child_autofree(map)
	map.add_child(AuthoredTerrain.create(doc))
	var editor := AuthoringEditor.create(doc, map, AuthoringHistory.new())
	if with_section:
		doc.terra = TerraDoc.new()
	return editor


## A controller with a panel and a brush over `editor`, its rail refreshed as after an open.
func _controller(editor: AuthoringEditor) -> AuthoringController:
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
	controller.document = editor.document
	for tool in ToolRegistry.tools(ToolDescriptor.AUTHORING):
		tool.refresh(controller)
	return controller


func _item(panel: AuthoringPanel, id: StringName) -> Button:
	var rail: IconRail = panel.get("_rail")
	return (rail.get("_buttons") as Dictionary)[id]


func _river(doc: MapDocument) -> void:
	var painted: Array[WaterBody] = [
		WaterBody.river(
			1,
			PackedVector2Array([Vector2(-5, 0), Vector2(5, 0)]),
			PackedFloat32Array([1.0, 1.0]),
			WaterBody.Depth.ANKLE,
			-0.2
		)
	]
	doc.water_bodies = painted


func test_on_an_older_map_the_ground_tools_are_disabled_and_say_why() -> void:
	var editor := _editor(false)
	assert_eq(editor.terra.fixed_reason(), TerraEditor.NO_SECTION)
	var panel := _controller(editor).panel
	for id in GROUND_TOOLS:
		assert_false(ToolRegistry.find(id).works_on(editor), "%s cannot work here" % id)
		var item := _item(panel, id)
		assert_true(item.disabled, "%s is disabled on the rail" % id)
		assert_eq(item.tooltip_text, TerraEditor.NO_SECTION, "%s says why" % id)
		assert_false(panel.is_tool_available(id))
		var rail: IconRail = panel.get("_rail")
		assert_false(rail.item_key_chip(id).visible, "%s shows no key: it does nothing" % id)
		var soft := ThemeColors.of(rail, ThemeColors.TEXT_SOFT)
		var word := item.get_parent().get_node(^"Word") as Label
		assert_eq(word.get_theme_color(&"font_color"), soft, "%s's word is soft" % id)
		assert_eq(item.get_theme_color(&"icon_disabled_color"), soft, "%s's glyph is soft" % id)
	var paint_tabs := panel.hub_tabs(PaintTool.ID)
	assert_true(paint_tabs.tab(PathTool.ID).disabled, "Paint's Path tab is off too")
	for id: StringName in [&"biome", &"place", &"build", &"fire"]:
		assert_false(_item(panel, id).disabled, "%s still works" % id)


func test_the_reason_names_no_engine_part() -> void:
	for word in ["terrain core", "section", "native", "library"]:
		assert_false(TerraEditor.NO_SECTION.to_lower().contains(word), word)
		assert_false(AuthoringWelcome.FIXED_BODY.to_lower().contains(word), word)


func test_on_a_section_map_the_ground_tools_are_enabled() -> void:
	var editor := _editor(true)
	assert_eq(editor.terra.fixed_reason(), "")
	var panel := _controller(editor).panel
	for id in GROUND_TOOLS:
		assert_false(_item(panel, id).disabled, "%s is enabled" % id)
		assert_eq(_item(panel, id).tooltip_text, ToolRegistry.find(id).rail_tip())
		var rail: IconRail = panel.get("_rail")
		assert_true(rail.item_key_chip(id).visible, "%s shows its key" % id)


func test_the_soft_ink_clears_4_5_to_1_on_the_rail_paper() -> void:
	var soft: Color = ThemeColors.GLASS_ROLES[ThemeColors.TEXT_SOFT]
	var ratio := BackdropPaint.contrast(soft, ThemeColors.PARCHMENT)
	gut.p("TEXT_SOFT on the parchment: %.2f:1" % ratio)
	assert_gt(ratio, 4.5)


func test_the_keys_of_a_disabled_tool_pick_nothing() -> void:
	var panel := _controller(_editor(false)).panel
	watch_signals(panel)
	for id in GROUND_TOOLS:
		panel.pick_rail_tool(id)
	assert_signal_not_emitted(panel, "tool_selected", "no tool picked")
	assert_signal_not_emitted(panel, "water_shape_selected", "no River or Pond picked")
	assert_eq(panel.get_active_tool(), &"")


func test_the_keys_of_an_enabled_tool_pick_it() -> void:
	var panel := _controller(_editor(true)).panel
	watch_signals(panel)
	panel.pick_rail_tool(SculptTool.ID)
	assert_signal_emitted_with_parameters(panel, "tool_selected", [SculptTool.ID])


func test_an_older_map_with_water_keeps_its_crossings() -> void:
	var editor := _editor(false)
	_river(editor.document)
	var panel := _controller(editor).panel
	assert_true(BridgeTool.new().works_on(editor), "a crossing over that water works")
	assert_false(_item(panel, WaterTool.ID).disabled, "the Water hub opens for Crossing")
	var strip := panel.hub_tabs(WaterTool.ID)
	assert_true(strip.tab(&"river").disabled, "River is off")
	assert_true(strip.tab(&"pond").disabled, "Pond is off")
	assert_eq(strip.tab(&"pond").tooltip_text, TerraEditor.NO_SECTION, "and says why")
	assert_false(strip.tab(BridgeTool.ID).disabled, "Crossing is on")
	assert_eq(strip.next_enabled(&"river"), BridgeTool.ID, "the hub opens on Crossing")


func test_an_older_map_without_water_has_no_crossing_to_make() -> void:
	var editor := _editor(false)
	assert_false(BridgeTool.new().works_on(editor), "no water, and none can be made")


func test_the_note_shows_on_every_open_of_an_older_map() -> void:
	UiPreferences.save_authoring_welcome_done(true)
	for i in 2:
		var card := AuthoringWelcome.new()
		add_child_autofree(card)
		assert_true(card.show_for(true), "open %d: the note shows" % i)
		var title := card.find_child("WelcomeTitle", true, false) as Label
		assert_eq(title.text, AuthoringWelcome.FIXED_TITLE)
		assert_true((card.find_child("WelcomeFixed", true, false) as Control).visible)
		assert_false((card.find_child("WelcomeKeys", true, false) as Control).visible)
		card.dismiss()
	var plain := AuthoringWelcome.new()
	add_child_autofree(plain)
	assert_false(plain.show_for(false), "a section map shows nothing to this user")


func test_a_newcomer_on_an_older_map_gets_one_card_without_the_ground_keys() -> void:
	var card := AuthoringWelcome.new()
	add_child_autofree(card)
	assert_true(card.show_for(true))
	var keys := card.find_child("WelcomeKeys", true, false) as Label
	assert_true(keys.visible, "the first-stroke lines ride on the note")
	assert_eq(keys.text, "Keys B P U F pick a tool; F1 lists all.")
	assert_true((card.find_child("WelcomeBody", true, false) as Control).visible)
	card.dismiss()
	assert_true(UiPreferences.load_authoring_welcome_done(), "the first-strokes choice is saved")


func test_the_note_is_put_away_without_saving_the_first_strokes_choice() -> void:
	UiPreferences.save_authoring_welcome_done(false)
	var card := AuthoringWelcome.new()
	add_child_autofree(card)
	card.show_for(false)
	card.dismiss()
	assert_true(UiPreferences.load_authoring_welcome_done(), "the plain card saves as before")
	UiPreferences.save_authoring_welcome_done(true)
	var note := AuthoringWelcome.new()
	add_child_autofree(note)
	note.show_for(true)
	UiPreferences.save_authoring_welcome_done(false)
	note.dismiss()
	assert_false(UiPreferences.load_authoring_welcome_done(), "the note alone saves nothing")
