extends GutTest

## RenderStyle (painter/render_style.gd, docs/systems/painter.md): the preset-to-mood table covers
## every environment preset, the Settings choice overrides the map's look, a Classic-only preset
## always draws Classic, the utility presets paint (none as summer, bright_editor in the held,
## shadowless editing light, whose crowns' shade keeps their green and which hides the time
## control while it is on), a level naming a preset this build lacks opens on the default, and
## the level's `look` field survives the level codec and a late-join snapshot.

const CLASSIC_ONLY: Array[String] = [
	"indoor_neutral",
	"dungeon_dark",
	"dungeon_crypt",
	"cave",
	"tavern",
]

var _saved_choice: int = RenderStyle.DEFAULT_CHOICE


func before_each() -> void:
	_saved_choice = RenderStyle.choice


func after_each() -> void:
	RenderStyle.choice = _saved_choice
	NetworkManager._connection_state = NetworkManager.ConnectionState.OFFLINE
	NetworkManager._current_level_dict.clear()


func test_every_preset_is_in_the_mood_table() -> void:
	var presets: Array = EnvironmentPresets.PRESETS.keys()
	assert_eq(presets.size(), 17, "the 17 presets the table was written for")
	for preset: String in presets:
		assert_true(RenderStyle.MOOD_FOR_PRESET.has(preset), "%s is in the table" % preset)
	for preset: String in RenderStyle.MOOD_FOR_PRESET:
		assert_true(preset == "" or presets.has(preset), "%s is a real preset" % preset)


func test_the_table_names_only_sheet_moods_and_the_indoor_presets_are_classic_only() -> void:
	for preset: String in RenderStyle.MOOD_FOR_PRESET:
		var mood := RenderStyle.mood_for_preset(preset)
		if CLASSIC_ONLY.has(preset):
			assert_eq(mood, "", "%s is Classic only" % preset)
		else:
			assert_true(PainterSheet.MOODS.has(mood), "%s paints as a sheet mood (%s)" % [preset, mood])


func test_the_utility_presets_are_painted() -> void:
	assert_eq(RenderStyle.mood_for_preset("none"), "summer", "the map's own light paints as summer")
	assert_eq(RenderStyle.mood_for_preset("bright_editor"), "editing")
	var drawn := RenderStyle.resolve({}, "bright_editor", RenderStyle.CHOICE_PAINTED)
	assert_eq(drawn["style"], RenderStyle.PAINTED)
	assert_eq(drawn["mood"], "editing")


func test_hell_and_ethereal_paint_as_the_two_held_otherworld_realms() -> void:
	var core := PainterSheet.load_sheet(RenderStyle.DEFAULT_SHEET)
	var want := {"hell": "otherworld.ember", "ethereal": "otherworld.fey"}
	for preset: String in want:
		var drawn := RenderStyle.resolve({}, preset, RenderStyle.CHOICE_MAP)
		assert_eq(drawn["style"], RenderStyle.CLASSIC, "%s follows a Classic map" % preset)
		drawn = RenderStyle.resolve({}, preset, RenderStyle.CHOICE_PAINTED)
		assert_eq(drawn["mood"], want[preset], preset)
		assert_true(PainterSheet.is_still(core, want[preset]), "%s holds its light" % preset)
		assert_false(PainterSheet.is_enclosed(core, want[preset]), "%s has an open sky" % preset)
	var ember := PainterSheet.clock_elevation(core, "otherworld.ember", -20.0)
	var fey := PainterSheet.clock_elevation(core, "otherworld.fey", -20.0)
	assert_lt(ember, 20.0, "Ember's key is low and raking")
	assert_gt(fey, 45.0, "Fey's key is high")
	var ember_ground := PainterSheet.tone_lch(core, "otherworld.ember", "ground", ember)
	var fey_ground := PainterSheet.tone_lch(core, "otherworld.fey", "ground", fey)
	assert_lt(ember_ground.x, fey_ground.x - 0.25, "Ember is dark, Fey high-key")
	assert_lt(PainterSheet.tone_lch(core, "otherworld.ember", "sky", ember).x, 0.4, "no day sky")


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
	var open := {"style": RenderStyle.PAINTED, "sheet": "", "mood": ""}
	var manager := LevelEnvironmentManager.new()
	assert_true(manager.has_clock(open), "Classic keeps the clock")
	assert_false(manager.has_clock(RenderStyle.enclosed_look()), "an enclosed map")
	# The Sky pane changing presets in one session: the manager republishes its painted state.
	var seen: Array[bool] = []
	manager.painted_look_changed.connect(
		func(_state: Dictionary) -> void: seen.append(manager.has_clock(open))
	)
	RenderStyle.choice = RenderStyle.CHOICE_PAINTED
	manager.set("_preset", "bright_editor")
	manager.set_look(open)
	manager.set("_preset", "outdoor_day")
	manager.apply_render_style()
	manager.set("_preset", "bright_editor")
	manager.apply_render_style()
	RenderStyle.choice = RenderStyle.CHOICE_CLASSIC
	manager.apply_render_style()
	assert_eq(seen, [false, true, false, true], "editing hides, summer shows, Classic shows")
	manager.clear()


func test_a_level_naming_a_removed_preset_opens_on_the_default() -> void:
	var level := LevelData.from_dict({"environment_preset": "underwater"})
	assert_eq(level.environment_preset, "", "an unknown preset falls to the default")
	assert_eq(LevelData.from_dict({"environment_preset": "forest"}).environment_preset, "forest")
	assert_eq(RenderStyle.resolve({}, level.environment_preset, 1)["mood"], "summer")
	var state := LevelVisualState.new()
	state.patch_from_broadcast_dict({"environment_preset": "underwater"})
	assert_eq(state.environment_preset, "", "a host's unknown preset too")


func test_the_settings_choice_overrides_the_maps_look() -> void:
	var painted := {"style": RenderStyle.PAINTED, "sheet": "", "mood": ""}
	var classic := {"style": RenderStyle.CLASSIC, "sheet": "", "mood": ""}
	var c := RenderStyle.resolve(painted, "outdoor_day", RenderStyle.CHOICE_CLASSIC)
	assert_eq(c["style"], RenderStyle.CLASSIC, "Classic in Settings wins over a painted map")
	var p := RenderStyle.resolve(classic, "outdoor_day", RenderStyle.CHOICE_PAINTED)
	assert_eq(p["style"], RenderStyle.PAINTED, "Painted in Settings wins over a classic map")
	assert_eq(p["mood"], "summer")
	assert_eq(p["sheet"], RenderStyle.DEFAULT_SHEET)
	var m := RenderStyle.resolve(painted, "outdoor_sunset", RenderStyle.CHOICE_MAP)
	assert_eq(m["style"], RenderStyle.PAINTED, "Map's choice follows the map")
	assert_eq(m["mood"], "dusk", "an unset mood comes from the preset")
	var unset := RenderStyle.resolve({}, "outdoor_day", RenderStyle.CHOICE_MAP)
	assert_eq(unset["style"], RenderStyle.CLASSIC, "a map with no look is Classic")


func test_the_default_choice_is_painted_and_draws_every_outdoor_map_painted() -> void:
	assert_eq(RenderStyle.DEFAULT_CHOICE, RenderStyle.CHOICE_PAINTED)
	assert_eq(RenderStyle.stored(ConfigFile.new()), RenderStyle.CHOICE_PAINTED, "no file")
	var classic_look := {"style": RenderStyle.CLASSIC}
	var drawn := RenderStyle.resolve(classic_look, "arctic", RenderStyle.DEFAULT_CHOICE)
	assert_eq(drawn["style"], RenderStyle.PAINTED)
	assert_eq(drawn["mood"], "winter")
	var indoor := RenderStyle.resolve({}, "tavern", RenderStyle.DEFAULT_CHOICE)
	assert_eq(indoor["style"], RenderStyle.CLASSIC, "a preset no mood paints is still Classic")


func test_a_file_that_never_stored_the_look_is_painted() -> void:
	var config := ConfigFile.new()
	config.set_value("graphics", "shadow_quality", 2)
	assert_eq(RenderStyle.stored(config), RenderStyle.CHOICE_PAINTED, "other rows, no look")


func test_an_unversioned_classic_is_the_old_default_and_reads_as_painted() -> void:
	var config := ConfigFile.new()
	config.set_value("graphics", RenderStyle.KEY, RenderStyle.CHOICE_CLASSIC)
	assert_eq(RenderStyle.stored(config), RenderStyle.CHOICE_PAINTED, "pre-flip look=0")
	config.set_value("graphics", RenderStyle.KEY, RenderStyle.CHOICE_MAP)
	assert_eq(RenderStyle.stored(config), RenderStyle.CHOICE_MAP, "an old Map's choice was chosen")


func test_a_classic_saved_by_the_settings_menu_stays_classic() -> void:
	var config := ConfigFile.new()
	RenderStyle.store(config, RenderStyle.CHOICE_CLASSIC)
	assert_eq(config.get_value("graphics", RenderStyle.KEY_VERSION), RenderStyle.VERSION)
	assert_eq(RenderStyle.stored(config), RenderStyle.CHOICE_CLASSIC)
	var path := "user://test_render_style_classic.cfg"
	assert_eq(config.save(path), OK)
	var back := ConfigFile.new()
	assert_eq(back.load(path), OK)
	assert_eq(RenderStyle.stored(back), RenderStyle.CHOICE_CLASSIC, "survives a file round trip")
	SettingsGpuOptions.apply_startup(back)
	assert_eq(RenderStyle.choice, RenderStyle.CHOICE_CLASSIC)
	assert_eq(RenderStyle.resolve({}, "outdoor_day")["style"], RenderStyle.CLASSIC)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func test_a_new_map_carries_the_painted_look_and_follows_it_under_maps_choice() -> void:
	var level := AuthoringController.new_level()
	assert_eq(level.look.get("style"), RenderStyle.PAINTED)
	var drawn := RenderStyle.resolve(level.look, "outdoor_day", RenderStyle.CHOICE_MAP)
	assert_eq(drawn["style"], RenderStyle.PAINTED)
	var back := LevelData.from_dict(level.to_dict())
	assert_eq(back.look, level.look, "it survives the level codec")


func test_a_quality_pick_leaves_the_look_at_its_default() -> void:
	for preset in QualityPreset.CHOICES:
		assert_false(QualityPreset.rows_for(preset).has(RenderStyle.KEY), "no preset sets the look")
	var config := ConfigFile.new()
	var bench := {"gpu_ms": 9.0, "adapter_type": RenderingDevice.DEVICE_TYPE_INTEGRATED_GPU}
	QualityAuto.record(config, QualityPreset.LOWEST, bench)
	assert_true(config.has_section("graphics"), "the weak-GPU pick wrote its rows")
	assert_false(config.has_section_key("graphics", RenderStyle.KEY), "and not the look")
	assert_eq(RenderStyle.stored(config), RenderStyle.CHOICE_PAINTED, "Classic stays a choice")


func test_a_classic_only_preset_falls_back_and_a_looks_mood_wins() -> void:
	var look := {"style": RenderStyle.PAINTED, "sheet": "core", "mood": "winter"}
	var dungeon := RenderStyle.resolve(look, "dungeon_dark", RenderStyle.CHOICE_PAINTED)
	assert_eq(dungeon["style"], RenderStyle.CLASSIC, "no mood paints a dungeon yet")
	assert_eq(dungeon["mood"], "")
	var forest := RenderStyle.resolve(look, "forest", RenderStyle.CHOICE_PAINTED)
	assert_eq(forest["mood"], "winter", "the look's own mood beats the preset's")


func test_a_stored_choice_is_sanitized() -> void:
	var config := ConfigFile.new()
	config.set_value("graphics", RenderStyle.KEY, 7)
	assert_eq(RenderStyle.stored(config), RenderStyle.DEFAULT_CHOICE)
	config.set_value("graphics", RenderStyle.KEY, RenderStyle.CHOICE_MAP)
	assert_eq(RenderStyle.stored(config), RenderStyle.CHOICE_MAP)
	assert_eq(RenderStyle.sanitize_look({"style": "neon"})["style"], RenderStyle.CLASSIC)
	assert_eq(RenderStyle.sanitize_look("painted"), {})


func test_the_settings_look_row_offers_saves_and_applies_the_choice() -> void:
	var menu: SettingsMenu = (load("res://scenes/ui/settings_menu.tscn") as PackedScene).instantiate()
	add_child_autofree(menu)
	var row := menu.get_node("%LookOption") as OptionButton
	assert_eq(row.item_count, RenderStyle.CHOICES.size())
	assert_false(row.tooltip_text.is_empty(), "the row explains itself")
	SettingsGpuOptions.show_defaults(menu)
	assert_eq(row.get_selected_id(), RenderStyle.CHOICE_PAINTED, "Painted by default")
	var painted_text := row.get_item_text(row.get_item_index(RenderStyle.CHOICE_PAINTED))
	assert_string_contains(painted_text, "default")
	assert_string_contains(row.tooltip_text, "default")
	row.select(row.get_item_index(RenderStyle.CHOICE_CLASSIC))
	var path := "user://test_render_style_settings.cfg"
	menu._save_settings(path)
	var config := ConfigFile.new()
	assert_eq(config.load(path), OK)
	assert_eq(config.get_value("graphics", RenderStyle.KEY), RenderStyle.CHOICE_CLASSIC)
	SettingsGpuOptions.show_defaults(menu)
	SettingsGpuOptions.show_saved(menu, config)
	assert_eq(row.get_selected_id(), RenderStyle.CHOICE_CLASSIC, "a saved Classic is kept")
	SettingsGpuOptions.apply(menu, null)
	assert_eq(RenderStyle.choice, RenderStyle.CHOICE_CLASSIC)
	SettingsGpuOptions.apply_startup(ConfigFile.new())
	assert_eq(RenderStyle.choice, RenderStyle.CHOICE_PAINTED, "a fresh install starts Painted")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func test_the_look_field_survives_the_level_codec() -> void:
	var level := LevelData.new()
	assert_eq(level.look, {}, "a new level is Classic")
	level.look = {"style": RenderStyle.PAINTED, "sheet": "core", "mood": "dusk"}
	var back := LevelData.from_dict(level.to_dict())
	assert_eq(back.look, level.look)
	assert_eq(level.duplicate_level().look, level.look, "a copied level keeps its look")
	assert_eq(LevelData.from_dict({}).look, {}, "an old level dict reads as Classic")


func test_a_late_joiner_snapshot_carries_the_look() -> void:
	var level := LevelData.new()
	level.level_folder = "_painter-a1_snapshot"
	level.environment_preset = "outdoor_sunset"
	level.look = {"style": RenderStyle.PAINTED, "sheet": "", "mood": ""}
	NetworkManager._connection_state = NetworkManager.ConnectionState.HOSTING
	NetworkManager._current_level_dict = level.to_dict()
	NetworkManager.update_level_snapshot(
		func(level_dict: Dictionary) -> Dictionary:
			return LevelVisualState.patch_level_dict(level_dict, {"sun_settings": {"mode": "on"}})
	)
	var joined := LevelData.from_dict(NetworkManager._current_level_dict)
	assert_eq(joined.look, level.look, "the late joiner draws the map's look")
	assert_eq(RenderStyle.resolve(joined.look, joined.environment_preset, 2)["mood"], "dusk")
