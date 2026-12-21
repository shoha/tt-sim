extends GutTest

## RenderStyle (painter/render_style.gd, docs/systems/painter.md): the preset-to-mood table covers
## every environment preset (with the five indoor presets routed to enclosed_provisional), the
## utility presets paint (none as summer, bright_editor in the held, shadowless editing light,
## whose crowns' shade keeps their green and which hides the time control while it is on), a level
## naming a preset this build lacks opens on the default, legacy saved maps carrying
## `"style": "classic"` or legacy `graphics/look` settings keys load cleanly without error, and the
## level's `look` field survives the level codec and a late-join snapshot.

const INDOOR_PRESETS: Array[String] = [
	"indoor_neutral",
	"dungeon_dark",
	"dungeon_crypt",
	"cave",
	"tavern",
]


func after_each() -> void:
	NetworkManager._connection_state = NetworkManager.ConnectionState.OFFLINE
	NetworkManager._current_level_dict.clear()


func test_every_preset_is_in_the_mood_table() -> void:
	var presets: Array = EnvironmentPresets.PRESETS.keys()
	assert_eq(presets.size(), 17, "the 17 presets the table was written for")
	for preset: String in presets:
		assert_true(RenderStyle.MOOD_FOR_PRESET.has(preset), "%s is in the table" % preset)
	for preset: String in RenderStyle.MOOD_FOR_PRESET:
		assert_true(preset == "" or presets.has(preset), "%s is a real preset" % preset)


func test_every_preset_maps_to_a_valid_sheet_mood_and_indoor_presets_use_enclosed_provisional(
) -> void:
	var core := PainterSheet.load_sheet(RenderStyle.DEFAULT_SHEET)
	for preset: String in RenderStyle.MOOD_FOR_PRESET:
		var mood := RenderStyle.mood_for_preset(preset)
		assert_true(PainterSheet.MOODS.has(mood), "%s paints as a sheet mood (%s)" % [preset, mood])
		if INDOOR_PRESETS.has(preset):
			assert_eq(mood, RenderStyle.ENCLOSED_MOOD, "%s routes to enclosed_provisional" % preset)
			assert_true(
				PainterSheet.is_enclosed(core, mood), "%s is enclosed on the sheet" % preset
			)
	assert_eq(
		RenderStyle.mood_for_preset("unknown_preset"),
		RenderStyle.DEFAULT_MOOD,
		"unknown presets fall back to summer, never empty"
	)


func test_the_utility_presets_are_painted() -> void:
	assert_eq(RenderStyle.mood_for_preset("none"), "summer", "the map's own light paints as summer")
	assert_eq(RenderStyle.mood_for_preset("bright_editor"), "editing")
	var drawn := RenderStyle.resolve({}, "bright_editor")
	assert_eq(drawn["sheet"], RenderStyle.DEFAULT_SHEET)
	assert_eq(drawn["mood"], "editing")


func test_hell_and_ethereal_paint_as_the_two_otherworld_realms() -> void:
	var core := PainterSheet.load_sheet(RenderStyle.DEFAULT_SHEET)
	var want := {"hell": "otherworld.ember", "ethereal": "otherworld.fey"}
	for preset: String in want:
		var drawn := RenderStyle.resolve({}, preset)
		assert_eq(drawn["mood"], want[preset], preset)
		assert_false(PainterSheet.is_still(core, want[preset]), "%s follows the clock" % preset)
		assert_false(PainterSheet.is_enclosed(core, want[preset]), "%s has an open sky" % preset)
	# Each realm's signature hour: Ember's low sun (16 degrees), Fey's high sun (58).
	var ember_ground := PainterSheet.tone_lch(core, "otherworld.ember", "ground", 16.0)
	var fey_ground := PainterSheet.tone_lch(core, "otherworld.fey", "ground", 58.0)
	assert_lt(ember_ground.x, fey_ground.x - 0.25, "Ember is dark, Fey high-key")
	assert_lt(PainterSheet.tone_lch(core, "otherworld.ember", "sky", 16.0).x, 0.4, "no day sky")


func test_the_editing_light_is_held_shadowless_and_open() -> void:
	var core := PainterSheet.load_sheet(RenderStyle.DEFAULT_SHEET)
	assert_true(PainterSheet.is_still(core, "editing"), "no clock")
	assert_false(PainterSheet.is_enclosed(core, "editing"), "an open sky")
	assert_eq(PainterSheet.number(core, "editing", "cast-shadow", 45.0), 0.0, "no cast shadows")
	assert_eq(PainterSheet.clock_elevation(core, "editing", -20.0), 60.0, "midnight is day")
	assert_eq(PainterSheet.number(core, "summer", "cast-shadow", 45.0), 1.0)
	var scene := PainterScene.new()
	var env := Environment.new()
	var sun := DirectionalLight3D.new()
	sun.shadow_opacity = 0.8
	assert_true(scene.take(env, sun, RenderStyle.DEFAULT_SHEET, "editing", -20.0))
	assert_eq(sun.shadow_opacity, 0.0, "the key casts no shadow")
	assert_almost_eq(sun.rotation.x, -deg_to_rad(60.0), 0.001, "the key stands fixed")
	assert_gt(sun.light_energy, 0.5, "a day's light at midnight")
	scene.release()
	assert_almost_eq(sun.shadow_opacity, 0.8, 0.0001, "leaving restores the level's shadow")
	sun.free()


func test_a_token_is_seated_under_the_editing_light_and_only_there() -> void:
	var core := PainterSheet.load_sheet(RenderStyle.DEFAULT_SHEET)
	assert_gt(PainterSheet.number(core, "editing", "token-seat", 45.0), 0.5, "a contact mark")
	assert_eq(PainterSheet.number(core, "editing", "cast-shadow", 45.0), 0.0, "and no cast")
	var clocked := 0
	for mood: String in core:
		if PainterSheet.is_still(core, mood):
			continue
		clocked += 1
		for elevation: float in [-10.0, 5.0, 30.0, 60.0]:
			assert_eq(
				PainterSheet.number(core, mood, "token-seat", elevation),
				0.0,
				"%s keeps its cast shadows alone" % mood
			)
	assert_gt(clocked, 3, "the clocked moods were read")


func test_under_the_pools_a_token_has_a_contact_and_a_cast_shadow() -> void:
	var core := PainterSheet.load_sheet(RenderStyle.DEFAULT_SHEET)
	var enclosed := 0
	for mood: String in core:
		if not PainterSheet.is_enclosed(core, mood):
			continue
		enclosed += 1
		assert_gt(PainterSheet.number(core, mood, "pool-token-contact", 50.0), 0.5, mood)
		assert_gt(PainterSheet.number(core, mood, "pool-token-cast", 50.0), 0.5, mood)
	assert_gt(enclosed, 0, "an enclosed mood was read")


func test_a_crowns_shade_keeps_its_green_under_the_editing_light() -> void:
	var core := PainterSheet.load_sheet(RenderStyle.DEFAULT_SHEET)
	var ramp := PainterTreeTones.bush_ramp(core, "editing", 60.0)
	for side in 2:
		var shade := PainterSheet.lch_of_color(ramp[side * 3])
		var lit := PainterSheet.lch_of_color(ramp[side * 3 + 2])
		assert_lt(absf(shade.z - lit.z), 8.0, "one hue, shade %s lit %s" % [shade, lit])
		assert_lt(shade.x, lit.x - 0.1, "the shade a step darker")


func test_the_time_control_follows_whether_the_light_keeps_the_clock() -> void:
	var open := {}
	var manager := LevelEnvironmentManager.new()
	assert_true(manager.has_clock(open), "default keeps the clock")
	assert_false(manager.has_clock(RenderStyle.enclosed_look()), "an enclosed map")
	# The Sky pane changing presets in one session: the manager republishes its painted state.
	var seen: Array[bool] = []
	manager.painted_look_changed.connect(
		func(_state: Dictionary) -> void: seen.append(manager.has_clock(open))
	)
	manager.set("_preset", "bright_editor")
	manager.set_look(open)
	manager.set("_preset", "outdoor_day")
	manager.apply_render_style()
	manager.set("_preset", "dungeon_dark")
	manager.apply_render_style()
	manager.set("_preset", "outdoor_sunset")
	manager.apply_render_style()
	assert_eq(
		seen, [false, true, false, true], "editing hides, summer shows, indoor hides, dusk shows"
	)
	manager.clear()


func test_a_level_naming_a_removed_preset_opens_on_the_default() -> void:
	var level := LevelData.from_dict({"environment_preset": "underwater"})
	assert_eq(level.environment_preset, "", "an unknown preset falls to the default")
	assert_eq(LevelData.from_dict({"environment_preset": "forest"}).environment_preset, "forest")
	assert_eq(RenderStyle.resolve({}, level.environment_preset)["mood"], "summer")
	var state := LevelVisualState.new()
	state.patch_from_broadcast_dict({"environment_preset": "underwater"})
	assert_eq(state.environment_preset, "", "a host's unknown preset too")


func test_resolve_uses_looks_mood_over_preset_and_routes_indoor_presets_to_enclosed() -> void:
	var preset_only := RenderStyle.resolve({}, "outdoor_sunset")
	assert_eq(preset_only["sheet"], RenderStyle.DEFAULT_SHEET)
	assert_eq(preset_only["mood"], "dusk")
	for preset: String in INDOOR_PRESETS:
		var indoor := RenderStyle.resolve({}, preset)
		assert_eq(indoor["sheet"], RenderStyle.DEFAULT_SHEET)
		assert_eq(indoor["mood"], RenderStyle.ENCLOSED_MOOD, "%s paints enclosed" % preset)
	var explicit := {"sheet": "core", "mood": "winter"}
	assert_eq(
		RenderStyle.resolve(explicit, "forest")["mood"],
		"winter",
		"the look's own mood beats the preset's"
	)
	assert_eq(
		RenderStyle.resolve(explicit, "dungeon_dark")["mood"],
		"winter",
		"an explicit look mood also beats an indoor preset"
	)
	var enclosed := RenderStyle.resolve(RenderStyle.enclosed_look(), "outdoor_day")
	assert_eq(enclosed["mood"], RenderStyle.ENCLOSED_MOOD, "an enclosed look keeps its mood")


func test_legacy_classic_look_and_settings_config_upgrade_cleanly() -> void:
	# Legacy saved maps carrying `"style": "classic"` or `"style": "painted"` read cleanly and
	# serialize without `"style"`.
	var legacy_classic := (
		LevelData
		. from_dict(
			{
				"environment_preset": "tavern",
				"look": {"style": "classic"},
				"water_style": "realistic",
			}
		)
	)
	assert_eq(legacy_classic.look, {}, "legacy classic-only look normalizes to {}")
	assert_eq(legacy_classic.environment_preset, "tavern", "indoor preset kept")
	assert_eq(
		RenderStyle.resolve(legacy_classic.look, legacy_classic.environment_preset)["mood"],
		RenderStyle.ENCLOSED_MOOD,
		"legacy tavern map paints in enclosed_provisional"
	)
	assert_false(legacy_classic.to_dict()["look"].has("style"), "serialized without legacy style")

	var legacy_mood := LevelData.from_dict(
		{"look": {"style": "classic", "sheet": "core", "mood": "dusk"}}
	)
	assert_eq(legacy_mood.look, {"sheet": "core", "mood": "dusk"}, "mood and sheet preserved")
	assert_eq(RenderStyle.sanitize_look({"style": "neon"}), {}, "unknown style stripped")
	assert_eq(RenderStyle.sanitize_look("painted"), {}, "non-dict sanitized to {}")

	# Legacy settings.cfg files with graphics/look (int or string) and graphics/look_v load without
	# error, Settings > Display > Look is removed, and saving erases the retired keys.
	var menu: SettingsMenu = (
		(load("res://scenes/ui/settings_menu.tscn") as PackedScene).instantiate()
	)
	add_child_autofree(menu)
	assert_null(menu.get_node_or_null("%LookOption"), "Settings > Display > Look row is removed")
	for legacy_value: Variant in [0, "classic", "map"]:
		var config := ConfigFile.new()
		config.set_value("graphics", "look", legacy_value)
		config.set_value("graphics", "look_v", 2)
		SettingsGpuOptions.apply_startup(config)
		SettingsGpuOptions.show_saved(menu, config)
		SettingsValues.write(menu, config)
		assert_false(
			config.has_section_key("graphics", "look"),
			"saving erases legacy graphics/look (%s)" % str(legacy_value)
		)
		assert_false(
			config.has_section_key("graphics", "look_v"),
			"saving erases legacy graphics/look_v (%s)" % str(legacy_value)
		)
	SettingsGpuOptions.show_defaults(menu)
	SettingsGpuOptions.apply(menu, null)
	assert_engine_error(0, "legacy graphics/look keys ignored silently and erased on save")


func test_a_new_map_uses_the_clean_painted_look() -> void:
	var level := AuthoringController.new_level()
	assert_eq(level.look, {}, "default Painted look needs no explicit style key")
	var drawn := RenderStyle.resolve(level.look, "outdoor_day")
	assert_eq(drawn["sheet"], RenderStyle.DEFAULT_SHEET)
	assert_eq(drawn["mood"], "summer")
	var back := LevelData.from_dict(level.to_dict())
	assert_eq(back.look, level.look, "it survives the level codec")


func test_the_look_field_survives_the_level_codec() -> void:
	var level := LevelData.new()
	assert_eq(level.look, {})
	level.look = {"sheet": "core", "mood": "dusk"}
	var back := LevelData.from_dict(level.to_dict())
	assert_eq(back.look, level.look)
	assert_eq(level.duplicate_level().look, level.look, "a copied level keeps its look")
	assert_eq(LevelData.from_dict({}).look, {})


func test_a_late_joiner_snapshot_carries_the_look() -> void:
	var level := LevelData.new()
	level.level_folder = "_painter-a1_snapshot"
	level.environment_preset = "outdoor_sunset"
	level.look = {"sheet": "core", "mood": "dusk"}
	NetworkManager._connection_state = NetworkManager.ConnectionState.HOSTING
	NetworkManager._current_level_dict = level.to_dict()
	NetworkManager.update_level_snapshot(
		func(level_dict: Dictionary) -> Dictionary:
			return LevelVisualState.patch_level_dict(level_dict, {"sun_settings": {"mode": "on"}})
	)
	var joined := LevelData.from_dict(NetworkManager._current_level_dict)
	assert_eq(joined.look, level.look, "the late joiner draws the map's look")
	assert_eq(RenderStyle.resolve(joined.look, joined.environment_preset)["mood"], "dusk")


func test_first_class_seasons_and_silent_legacy_preset_migration() -> void:
	assert_eq(RenderStyle.SEASONS, ["summer", "autumn", "winter"])
	assert_eq(RenderStyle.season_look("winter"), {"sheet": "", "mood": "winter"})
	assert_eq(RenderStyle.season_look("unknown"), {"sheet": "", "mood": "summer"})
	assert_eq(RenderStyle.with_mood({"sheet": "core"}, "autumn"), {"sheet": "core", "mood": "autumn"})
	assert_eq(RenderStyle.with_mood({"sheet": "", "mood": "winter"}, ""), {})
	assert_eq(RenderStyle.default_season_for_biome("temperate_forest_summer_s1"), "summer")
	assert_eq(RenderStyle.default_season_for_biome("forest_autumn_s1"), "autumn")
	assert_eq(RenderStyle.default_season_for_biome("alpine_winter_s1"), "winter")
	assert_eq(RenderStyle.default_season_for_biome("arctic_tundra_s1"), "winter")
	# Silent load migration for legacy maps saved with arctic/desert presets and no explicit mood.
	var arctic := LevelData.from_dict({"environment_preset": "arctic", "look": {"style": "classic"}})
	assert_eq(arctic.look, {"sheet": "", "mood": "winter"}, "legacy arctic migrates to winter")
	assert_eq(RenderStyle.active_season(arctic.look, arctic.environment_preset), "winter")
	var desert := LevelData.from_dict({"environment_preset": "desert"})
	assert_eq(desert.look, {"sheet": "", "mood": "autumn"}, "legacy desert migrates to autumn")
	assert_eq(RenderStyle.active_season(desert.look, desert.environment_preset), "autumn")
	# Explicit mood always wins and is never overwritten by migration.
	var explicit := LevelData.from_dict(
		{"environment_preset": "arctic", "look": {"mood": "summer"}}
	)
	assert_eq(explicit.look, {"sheet": "", "mood": "summer"})
	assert_eq(RenderStyle.active_season(RenderStyle.enclosed_look(), "outdoor_day"), "")
	assert_eq(RenderStyle.active_season({}, "hell"), "")
