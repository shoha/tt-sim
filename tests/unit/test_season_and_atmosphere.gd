extends GutTest

## U2 end-to-end tests:
## - First-class Season (`Summer` / `Autumn` / `Winter`) writing LevelData.look["mood"] directly,
##   live switching through LevelEnvironmentManager / PainterScene, and codec persistence.
## - Silent load migration for legacy saved maps (arctic -> winter, desert -> autumn, legacy
##   look["style"] and water_style).
## - Shared Atmosphere UI across NewMapDialog, Level Creator (AuthoringAtmosphereCard), and
##   Gameplay (LevelEditPanel).
## - Zero layout overlap sweep across 1280x720 and 1920x1080 at Auto, 100%, and 150% UI scale.

const NEW_MAP_SCENE := preload("res://scenes/states/authoring/new_map_dialog.tscn")
const PLAY_SCENE := preload("res://scenes/states/playing/gameplay_menu.tscn")
const HINTS_SCENE := preload("res://scenes/ui/input_hints.tscn")
const TEMP_SETTINGS := "user://test_season_and_atmosphere.cfg"
const SLACK_PX := 0.5


func before_each() -> void:
	UiPreferences.settings_path = TEMP_SETTINGS
	UiMotion.user_reduce = true


func after_each() -> void:
	UiMotion.user_reduce = false
	UiPreferences.settings_path = Paths.SETTINGS_PATH
	if FileAccess.file_exists(TEMP_SETTINGS):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(TEMP_SETTINGS))
	PainterStateReset.reset()


func test_live_season_switching_updates_painter_and_preserves_time_and_weather() -> void:
	var manager := LevelEnvironmentManager.new()
	var world: Node3D = autofree(Node3D.new())
	var level := LevelData.new()
	level.environment_preset = "outdoor_day"
	level.visual_settings.sun = DefaultSun.settings_for_time(16.5)
	level.weather.rain_intensity = 0.65
	var seen_moods: Array[String] = []
	manager.painted_look_changed.connect(
		func(state: Dictionary) -> void:
			if not state.is_empty():
				seen_moods.append(str(state["mood"]))
	)
	manager.apply_level_environment(level, world)
	assert_eq(seen_moods, ["summer"])
	var summer_ambient := manager.get_world_environment().environment.ambient_light_color

	var seasons: Array[String] = [
		RenderStyle.SEASON_AUTUMN, RenderStyle.SEASON_WINTER, RenderStyle.SEASON_SUMMER
	]
	for season in seasons:
		level.look = RenderStyle.with_mood(level.look, season)
		manager.set_look(level.look)
		assert_eq(seen_moods.back(), season, "live Painted mood switches to %s" % season)
		assert_almost_eq(level.visual_settings.sun.time_of_day, 16.5, 0.001, "time untouched")
		assert_almost_eq(level.weather.rain_intensity, 0.65, 0.001, "weather untouched")

	level.look = RenderStyle.season_look(RenderStyle.SEASON_WINTER)
	manager.set_look(level.look)
	var winter_ambient := manager.get_world_environment().environment.ambient_light_color
	assert_ne(winter_ambient, summer_ambient, "winter palette differs from summer live")

	var persisted := LevelData.from_dict(level.to_dict())
	assert_eq(persisted.look, {"sheet": "", "mood": "winter"}, "season persists in level.json")
	manager.clear()


func test_legacy_saved_maps_migrate_silently_on_load() -> void:
	var legacy_arctic := LevelData.from_dict(
		{
			"environment_preset": "arctic",
			"look": {"style": "classic"},
			"water_style": "realistic",
		}
	)
	assert_eq(legacy_arctic.look, {"sheet": "", "mood": "winter"})
	assert_eq(legacy_arctic.water_style, "realistic")
	assert_false(legacy_arctic.to_dict()["look"].has("style"))

	var legacy_desert := LevelData.from_dict(
		{"environment_preset": "desert", "look": {"style": "painted"}}
	)
	assert_eq(legacy_desert.look, {"sheet": "", "mood": "autumn"})

	var enclosed := LevelData.from_dict(
		{"environment_preset": "outdoor_day", "look": RenderStyle.enclosed_look()}
	)
	assert_true(RenderStyle.is_enclosed_look(enclosed.look))
	var manager := LevelEnvironmentManager.new()
	var world: Node3D = autofree(Node3D.new())
	manager.apply_level_environment(enclosed, world)
	assert_false(
		manager.get_world_environment().environment.fog_enabled,
		"enclosed_provisional keeps fog-free indoor rendering"
	)
	manager.clear()


func test_new_map_dialog_season_selector_and_enclosed_behavior() -> void:
	var dialog := NEW_MAP_SCENE.instantiate() as NewMapDialog
	add_child_autofree(dialog)
	await get_tree().process_frame
	assert_not_null(dialog.season_field, "NewMapDialog exposes SeasonPicker")
	assert_eq(dialog.season_field.selected_season(), RenderStyle.SEASON_SUMMER)
	assert_eq(dialog.current_spec()["season"], RenderStyle.SEASON_SUMMER)

	dialog._on_season_selected(RenderStyle.SEASON_AUTUMN)
	assert_eq(dialog.current_spec()["season"], RenderStyle.SEASON_AUTUMN)

	var enclosed_biomes := NewMapDialog.enclosed_biomes(PaletteLibrary.DEFAULT_ROOT)
	assert_gt(enclosed_biomes.size(), 0)
	var dungeon_id := String(enclosed_biomes[0]["id"])
	dialog._on_biome_selected(StringName(dungeon_id))
	assert_eq(dialog.season_field.selected_season(), "", "enclosed map clears outdoor season")
	assert_eq(dialog.current_spec()["season"], "", "enclosed spec carries no outdoor season")

	dialog._on_biome_selected(&"temperate_forest_summer_s1")
	assert_eq(
		dialog.season_field.selected_season(),
		RenderStyle.SEASON_AUTUMN,
		"user's season choice returns when switching back to an open biome"
	)


func test_authoring_atmosphere_card_shares_panes_and_handles_enclosed_and_escape() -> void:
	var panel := AuthoringPanel.new()
	panel.theme = AuthoringChrome.surface_theme()
	panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	panel.size = Vector2(1280.0, 720.0)
	add_child_autofree(panel)
	panel.reveal()
	await get_tree().process_frame

	var card := panel.atmosphere_card()
	assert_not_null(card, "AuthoringPanel owns AuthoringAtmosphereCard")
	assert_not_null(panel.atmosphere_pebble(), "AuthoringUtilities has Atmosphere pebble")
	var level := LevelData.new()
	level.look = RenderStyle.season_look(RenderStyle.SEASON_WINTER)
	card.initialize(level)
	card.open()
	await get_tree().process_frame

	assert_true(card.visible)
	assert_eq(panel.atmosphere_pebble().kind, Pebble.Kind.PICKED)
	assert_true(card.sky_pane is SkyPane, "reuses shared SkyPane")
	assert_true(card.sun_pane is SunPane, "reuses shared SunPane")
	assert_true(card.weather_pane is WeatherPane, "reuses shared WeatherPane")
	assert_false(card.sun_pane._aim_row.visible, "Authoring hides Gameplay-only Aim gizmo row")
	assert_eq(card.sky_pane._season_picker.selected_season(), RenderStyle.SEASON_WINTER)

	watch_signals(card)
	card.sky_pane._on_season_selected(RenderStyle.SEASON_AUTUMN)
	assert_signal_emitted_with_parameters(card, "look_changed", [{"sheet": "", "mood": "autumn"}])
	card.sun_pane._on_time_changed(18.0)
	assert_signal_emitted(card, "sun_changed")
	card.weather_pane._on_tile_toggled(&"snow", true)
	assert_signal_emitted(card, "weather_changed")

	# Escape closes the Atmosphere card before closing the tool drawer or asking to leave.
	panel.open()
	await _settle()
	panel.request_close()
	assert_false(card.visible, "Escape closes Atmosphere card first")
	assert_true(panel.is_open, "tool drawer stays open on that Escape")

	# Enclosed map hides the Atmosphere pebble and closes an open card.
	card.open()
	panel.apply_offer(MapOffer.of_look(RenderStyle.enclosed_look()))
	assert_false(panel.atmosphere_pebble().visible, "enclosed map hides Atmosphere pebble")
	assert_false(card.visible, "enclosed map closes Atmosphere card")
	panel.end_session()


func test_authoring_controller_applies_atmosphere_edits_live_and_marks_dirty() -> void:
	var ctrl := AuthoringController.new()
	add_child_autofree(ctrl)
	ctrl.level = LevelData.new()
	ctrl.offer = MapOffer.of_look({})
	ctrl.session = AuthoringSession.new()
	var world: Node3D = autofree(Node3D.new())
	ctrl._environment.apply_level_environment(ctrl.level, world)
	assert_false(ctrl.session.is_dirty())

	ctrl._on_atmosphere_look_changed(RenderStyle.season_look(RenderStyle.SEASON_WINTER))
	assert_eq(ctrl.level.look, {"sheet": "", "mood": "winter"})
	assert_eq(ctrl._environment.get_render_style()["mood"], "winter")
	assert_true(ctrl.session.is_dirty(), "Season change marks authoring dirty for save")

	ctrl._on_atmosphere_sun_changed(DefaultSun.settings_for_time(7.0))
	assert_almost_eq(ctrl.level.visual_settings.sun.time_of_day, 7.0, 0.001)

	ctrl._on_atmosphere_environment_changed("outdoor_overcast", {"fog_enabled": true})
	assert_eq(ctrl.level.environment_preset, "outdoor_overcast")
	assert_true(ctrl.level.environment_overrides["fog_enabled"])

	ctrl._on_atmosphere_weather_changed({"snow_intensity": 0.8})
	assert_almost_eq(ctrl.level.weather.snow_intensity, 0.8, 0.001)
	ctrl._environment.clear()


## Regression for MUST-FIX #1: picking Summer/Autumn/Winter after a foggy Tone/Realm preset
## (hell, dungeon_crypt, swamp) resets Tone cleanly in one atomic repaint so env.fog_enabled,
## env.fog_density and env.fog_height_density never spike to Classic preset fog.
func test_picking_season_after_realm_tone_clears_classic_fog_wall_in_one_repaint() -> void:
	var ctrl := AuthoringController.new()
	add_child_autofree(ctrl)
	var world: Node3D = autofree(Node3D.new())
	ctrl.level = LevelData.new()
	ctrl.level.environment_preset = "outdoor_day"
	ctrl.offer = MapOffer.of_look({})
	ctrl.session = AuthoringSession.new()
	ctrl._environment.apply_level_environment(ctrl.level, world)

	var card := AuthoringAtmosphereCard.new()
	add_child_autofree(card)
	card.look_changed.connect(ctrl._on_atmosphere_look_changed)
	card.environment_changed.connect(ctrl._on_atmosphere_environment_changed)
	card.atmosphere_changed.connect(ctrl._on_atmosphere_changed)
	card.initialize(ctrl.level)

	var repaints: Array[int] = [0]
	ctrl._environment.painted_look_changed.connect(
		func(_s: Dictionary) -> void: repaints[0] += 1
	)

	# Switch outdoor_day + winter -> hell in one single atomic repaint.
	card.sky_pane._on_season_selected(RenderStyle.SEASON_WINTER)
	repaints[0] = 0
	var hell_idx := -1
	for i in range(card.sky_pane._preset_dropdown.item_count):
		if card.sky_pane._preset_dropdown.get_item_metadata(i) == "hell":
			hell_idx = i
			break
	assert_ne(hell_idx, -1)
	card.sky_pane._on_preset_selected(hell_idx)
	assert_eq(repaints[0], 1, "outdoor_day+winter -> hell triggers exactly one repaint")
	assert_eq(ctrl._environment.get_render_style()["mood"], "otherworld.ember")

	# Now test hell -> Summer, dungeon_crypt -> Autumn, and swamp -> Winter live on Environment.
	for case: Array in [
		["hell", RenderStyle.SEASON_SUMMER],
		["dungeon_crypt", RenderStyle.SEASON_AUTUMN],
		["swamp", RenderStyle.SEASON_WINTER],
	]:
		var preset_name: String = case[0]
		var season_name: String = case[1]
		ctrl.level.environment_preset = preset_name
		ctrl.level.environment_overrides = {}
		ctrl.level.look = {}
		ctrl._environment.apply_environment_and_look(preset_name, {}, {})
		card.initialize(ctrl.level)

		repaints[0] = 0
		card.sky_pane._on_season_selected(season_name)
		var env := ctrl._environment.get_world_environment().environment
		assert_eq(repaints[0], 1, "%s -> %s repaints once atomically" % [preset_name, season_name])
		assert_eq(ctrl.level.environment_preset, "outdoor_day", "%s preset reset" % preset_name)
		assert_eq(ctrl.level.look, {"sheet": "", "mood": season_name})
		assert_eq(ctrl._environment.get_render_style()["mood"], season_name)
		assert_false(
			env.fog_enabled, "%s -> %s: Classic preset fog disabled" % [preset_name, season_name]
		)
		assert_almost_eq(
			env.fog_height_density,
			0.0,
			0.0001,
			"%s -> %s: height fog reset to 0" % [preset_name, season_name]
		)
		assert_lte(
			env.fog_density,
			0.01 + 0.0001,
			"%s -> %s: fog_density did not spike (%.4f)" % [preset_name, season_name, env.fog_density]
		)
	ctrl._environment.clear()


func test_zero_overlap_layout_sweep_new_map_authoring_and_play_at_all_scales() -> void:
	for window: Vector2 in [Vector2(1280, 720), Vector2(1920, 1080)]:
		for choice: int in [InterfaceSize.AUTO, 100, 150]:
			var factor := InterfaceSize.factor_for(choice, window)
			var canvas := InterfaceSize.canvas_units(window, factor)
			var tag := "%dx%d @ %s (canvas %s)" % [
				int(window.x),
				int(window.y),
				"Auto" if choice == InterfaceSize.AUTO else "%d%%" % choice,
				str(canvas),
			]
			await _verify_new_map_layout(canvas, tag)
			await _verify_authoring_layout(canvas, tag)
			await _verify_play_layout(canvas, tag)


func _verify_new_map_layout(canvas: Vector2, tag: String) -> void:
	var vp := _viewport(canvas)
	var dialog := NEW_MAP_SCENE.instantiate() as NewMapDialog
	vp.add_child(dialog)
	await _settle()
	var sheet := dialog.get_node("CenterContainer/PanelContainer") as Control
	var sheet_rect := sheet.get_global_rect()
	assert_true(
		Rect2(Vector2.ZERO, canvas).grow(SLACK_PX).encloses(sheet_rect),
		"NewMapDialog inside canvas (%s): %s" % [tag, str(sheet_rect)]
	)
	var size_rect := dialog.size_field.get_global_rect()
	var season_rect := dialog.season_field.get_global_rect()
	var biome_rect := dialog.biome_field.get_global_rect()
	assert_false(size_rect.intersects(season_rect), "Size clear of Season (%s)" % tag)
	assert_false(season_rect.intersects(biome_rect), "Season clear of Biome (%s)" % tag)
	vp.free()


func _verify_authoring_layout(canvas: Vector2, tag: String) -> void:
	var vp := _viewport(canvas)
	var panel := AuthoringPanel.new()
	panel.theme = AuthoringChrome.surface_theme()
	panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	panel.size = canvas
	vp.add_child(panel)
	panel.reveal()
	panel.open()
	panel.show_tool_pane(AuthoringPanel.TOOL_PAINT)
	var compass := CameraCompass.new()
	vp.add_child(compass)
	var welcome := AuthoringWelcome.new()
	welcome.theme = AuthoringChrome.surface_theme()
	vp.add_child(welcome)
	var hints := HINTS_SCENE.instantiate() as InputHints
	vp.add_child(hints)
	hints.set_hints(CameraRig.play_hints(false))
	await _settle()
	compass.on_drawers_moved()
	welcome.show_for(false)
	compass.toggle_card()
	var card := panel.atmosphere_card()
	card.initialize(LevelData.new())
	card.open()
	for tab_id: StringName in AuthoringAtmosphereCard.TAB_IDS:
		card.show_tab(tab_id)
		await _settle()
		panel.refresh_atmosphere_layout()
		await _settle()
		var card_rect := card.get_global_rect()
		var at := "%s tab=%s" % [tag, String(tab_id)]
		assert_true(
			Rect2(Vector2.ZERO, canvas).grow(SLACK_PX).encloses(card_rect),
			"Atmosphere inside canvas (%s): %s" % [at, str(card_rect)]
		)
		var obstacles := [
			["paint_card", panel._panel.get_global_rect()],
			["rail", panel._rail_panel.get_global_rect()],
			["actions", panel.actions().get_global_rect()],
			["compass", Rect2(compass.target, compass.size)],
			["welcome", welcome.get_global_rect()],
			["utilities", panel.utilities().get_global_rect()],
		]
		for item: Array in obstacles:
			assert_false(
				card_rect.intersects(item[1]),
				"Atmosphere clear of %s (%s): card=%s other=%s"
				% [item[0], at, str(card_rect), str(item[1])]
			)
		assert_eq(ShadowGutter.violations(card), [], "ShadowGutter clean on Atmosphere (%s)" % at)
	vp.free()


func _verify_play_layout(canvas: Vector2, tag: String) -> void:
	var vp := _viewport(canvas)
	var play := PLAY_SCENE.instantiate()
	vp.add_child(play)
	var menu: Node = play.get_node("GameplayMenu")
	var drawer := menu.get("level_edit_panel") as LevelEditPanel
	var hud := menu.get("hud") as PlayHud
	hud.show()
	hud.set_time("Afternoon", true, "")
	var compass := CameraCompass.new()
	vp.add_child(compass)
	drawer.initialize(LevelData.new())
	await _settle()
	compass.on_drawers_moved()
	for pane_id: StringName in LevelEditPanel.PANE_IDS:
		menu.call(&"_on_section_pressed", pane_id)
		await _settle()
		var panel_rect := drawer._panel.get_global_rect()
		var compass_rect := Rect2(compass.target, compass.size)
		var at := "%s pane=%s" % [tag, String(pane_id)]
		assert_true(
			Rect2(Vector2.ZERO, canvas).grow(SLACK_PX).encloses(panel_rect),
			"Play Visuals inside canvas (%s): %s" % [at, str(panel_rect)]
		)
		assert_false(
			panel_rect.intersects(compass_rect),
			"Play Visuals clear of compass (%s): panel=%s compass=%s"
			% [at, str(panel_rect), str(compass_rect)]
		)
	drawer.mark_clean()
	drawer.close()
	UIManager.unregister_overlay(drawer)
	vp.free()


func _viewport(canvas: Vector2) -> SubViewport:
	var vp := SubViewport.new()
	vp.size = Vector2i(canvas)
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(vp)
	return vp


func _settle() -> void:
	for _i in 3:
		await get_tree().process_frame
	for tween in get_tree().get_processed_tweens():
		tween.custom_step(3.0)
	for _i in 3:
		await get_tree().process_frame
