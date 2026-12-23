extends GutTest

## Unit tests for SettingsMenu's pure renderer-method helpers
## (scenes/ui/settings_menu.gd). The RenderingServer/relaunch-process-spawning
## path is not covered here -- not meaningfully testable headlessly, and
## dangerous to even try (a test that accidentally invoked the real relaunch
## path would spawn processes during CI). See the design spec's manual smoke
## test for that coverage.

const SETTINGS_MENU_SCENE := preload("res://scenes/ui/settings_menu.tscn")


func test_rendering_method_values_round_trip_for_every_item() -> void:
	for i in range(SettingsMenu._RENDERING_METHOD_VALUES.size()):
		var value := SettingsMenu._RENDERING_METHOD_VALUES[i]
		assert_eq(SettingsMenu._RENDERING_METHOD_VALUES.find(value), i)


func test_rendering_method_values_has_the_exact_required_order() -> void:
	assert_eq(SettingsMenu._RENDERING_METHOD_VALUES[0], "")
	assert_eq(SettingsMenu._RENDERING_METHOD_VALUES[1], "forward_plus")
	assert_eq(SettingsMenu._RENDERING_METHOD_VALUES[2], "mobile")
	assert_eq(SettingsMenu._RENDERING_METHOD_VALUES.size(), 3)
	assert_false(
		SettingsMenu._RENDERING_METHOD_VALUES.has("gl_compatibility"),
		"broken gl_compatibility option is removed"
	)


func test_needs_relaunch_is_false_for_default() -> void:
	assert_false(SettingsMenu._rendering_method_needs_relaunch("", "forward_plus"))
	assert_false(SettingsMenu._rendering_method_needs_relaunch("", "mobile"))


func test_needs_relaunch_is_false_for_legacy_gl_compatibility_and_unknown_values() -> void:
	assert_false(SettingsMenu._rendering_method_needs_relaunch("gl_compatibility", "mobile"))
	assert_false(SettingsMenu._rendering_method_needs_relaunch("gl_compatibility", "forward_plus"))
	assert_false(SettingsMenu._rendering_method_needs_relaunch("unknown_backend", "mobile"))
	assert_eq(SettingsMenu.sanitize_rendering_method("gl_compatibility"), "")
	assert_eq(SettingsMenu.sanitize_rendering_method("unknown_backend"), "")
	assert_eq(SettingsMenu.sanitize_rendering_method("forward_plus"), "forward_plus")
	assert_eq(SettingsMenu.sanitize_rendering_method("mobile"), "mobile")


func test_needs_relaunch_is_false_when_already_matching() -> void:
	assert_false(SettingsMenu._rendering_method_needs_relaunch("mobile", "mobile"))


func test_needs_relaunch_is_true_when_mismatched() -> void:
	assert_true(SettingsMenu._rendering_method_needs_relaunch("forward_plus", "mobile"))


func test_build_relaunch_args_appends_when_no_existing_flag() -> void:
	var args := PackedStringArray(["--fullscreen"])
	var result := SettingsMenu._build_relaunch_args(args, "mobile")
	assert_eq(
		result,
		PackedStringArray(
			[
				"--fullscreen",
				"--rendering-method",
				"mobile",
				"--",
				SettingsMenu._RELAUNCH_SENTINEL_ARG,
			]
		),
	)


func test_build_relaunch_args_replaces_existing_flag() -> void:
	var args := PackedStringArray(["--rendering-method", "forward_plus", "--fullscreen"])
	var result := SettingsMenu._build_relaunch_args(args, "mobile")
	assert_eq(
		result,
		PackedStringArray(
			[
				"--fullscreen",
				"--rendering-method",
				"mobile",
				"--",
				SettingsMenu._RELAUNCH_SENTINEL_ARG,
			]
		),
	)


func test_build_relaunch_args_preserves_other_flags_and_order() -> void:
	var args := PackedStringArray(
		["--quit-after", "1", "--rendering-method", "mobile", "--verbose"]
	)
	var result := SettingsMenu._build_relaunch_args(args, "forward_plus")
	assert_eq(
		result,
		PackedStringArray(
			[
				"--quit-after",
				"1",
				"--verbose",
				"--rendering-method",
				"forward_plus",
				"--",
				SettingsMenu._RELAUNCH_SENTINEL_ARG,
			]
		),
	)


func test_build_relaunch_args_handles_existing_flag_at_the_very_end() -> void:
	var args := PackedStringArray(["--fullscreen", "--rendering-method", "forward_plus"])
	var result := SettingsMenu._build_relaunch_args(args, "mobile")
	assert_eq(
		result,
		PackedStringArray(
			[
				"--fullscreen",
				"--rendering-method",
				"mobile",
				"--",
				SettingsMenu._RELAUNCH_SENTINEL_ARG,
			]
		),
	)


func test_build_relaunch_args_appends_sentinel_exactly_once() -> void:
	var args := PackedStringArray(["--rendering-method", "forward_plus"])
	var result := SettingsMenu._build_relaunch_args(args, "mobile")
	var sentinel_count := 0
	for arg in result:
		if arg == SettingsMenu._RELAUNCH_SENTINEL_ARG:
			sentinel_count += 1
	assert_eq(sentinel_count, 1)


func test_active_rendering_method_is_a_known_nonempty_value() -> void:
	var active := SettingsMenu._get_active_rendering_method()
	assert_true(active != "")
	assert_true(SettingsMenu._RENDERING_METHOD_VALUES.has(active))


func test_renderer_method_option_offers_only_default_forward_plus_and_mobile() -> void:
	var menu: SettingsMenu = SETTINGS_MENU_SCENE.instantiate()
	add_child_autofree(menu)
	var option := menu.renderer_method_option
	assert_eq(option.item_count, 3)
	var expected_labels := ["Default", "Forward+", "Mobile"]
	for i in expected_labels.size():
		assert_eq(option.get_item_text(i), expected_labels[i], "item %d text" % i)
		assert_eq(option.get_item_id(i), i, "item %d id" % i)
	assert_not_null(
		menu.find_child("RendererMethodOptionPills", true, false),
		"3-item renderer choice mirrors as segmented pills"
	)


func test_legacy_gl_compatibility_migrates_silently_on_startup_load() -> void:
	var path := "user://_r1_compat_startup_migration_test.cfg"
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	assert_eq(SettingsMenu.load_migrated_rendering_method(path), "")
	assert_false(FileAccess.file_exists(path), "missing settings file stays absent")

	var config := ConfigFile.new()
	config.set_value("graphics", "rendering_method", "gl_compatibility")
	config.set_value("graphics", "vsync", false)
	config.save(path)

	assert_eq(SettingsMenu.load_migrated_rendering_method(path), "")
	var migrated := ConfigFile.new()
	assert_eq(migrated.load(path), OK)
	assert_eq(migrated.get_value("graphics", "rendering_method"), "")
	assert_eq(migrated.get_value("graphics", "vsync"), false, "unrelated keys preserved")
	assert_false(
		SettingsMenu.migrate_rendering_method(migrated), "already-migrated config is a no-op"
	)
	DirAccess.remove_absolute(path)


func test_legacy_gl_compatibility_migrates_silently_when_settings_loads() -> void:
	var path := "user://_r1_compat_menu_migration_test.cfg"
	var config := ConfigFile.new()
	config.set_value("graphics", "rendering_method", "gl_compatibility")
	config.set_value("graphics", "vsync", false)
	config.save(path)

	var menu: SettingsMenu = SETTINGS_MENU_SCENE.instantiate()
	add_child_autofree(menu)
	SettingsValues.load_saved(menu, path)
	assert_eq(menu.renderer_method_option.get_selected_id(), 0, "falls back to Default")
	assert_false(menu.vsync_check.button_pressed, "unrelated keys preserved")

	var migrated := ConfigFile.new()
	assert_eq(migrated.load(path), OK)
	assert_eq(migrated.get_value("graphics", "rendering_method"), "")
	assert_eq(migrated.get_value("graphics", "vsync"), false)
	DirAccess.remove_absolute(path)


func test_default_shadow_quality_is_high_and_matches_the_boot_setting() -> void:
	# High is the cheapest tier without Low's tap hatch. A fresh install never reaches the
	# settings code, so project.godot's boot value must say the same.
	assert_eq(SettingsMenu.DEFAULT_SHADOW_QUALITY, RenderingServer.SHADOW_QUALITY_SOFT_HIGH)
	assert_eq(
		ProjectSettings.get_setting(
			"rendering/lights_and_shadows/directional_shadow/soft_shadow_filter_quality"
		),
		SettingsMenu.DEFAULT_SHADOW_QUALITY
	)


func test_saved_shadow_quality_is_the_default_when_nothing_is_saved() -> void:
	assert_eq(
		SettingsMenu.saved_shadow_quality(ConfigFile.new()), SettingsMenu.DEFAULT_SHADOW_QUALITY
	)


func test_saved_shadow_quality_honors_every_saved_tier() -> void:
	# The player's own choice is never raised: a saved Low stays Low, down to Very Low and Hard.
	var config := ConfigFile.new()
	config.set_value("graphics", "shadow_quality", RenderingServer.SHADOW_QUALITY_SOFT_LOW)
	assert_eq(SettingsMenu.saved_shadow_quality(config), RenderingServer.SHADOW_QUALITY_SOFT_LOW)
	for saved in range(RenderingServer.SHADOW_QUALITY_HARD, RenderingServer.SHADOW_QUALITY_MAX):
		config.set_value("graphics", "shadow_quality", saved)
		assert_eq(SettingsMenu.saved_shadow_quality(config), saved, str(saved))


func test_shadow_quality_menu_offers_low_medium_high_as_pills() -> void:
	# Three pills, the soft tiers the presets sit among. A saved tier outside them (Hard, Very
	# Low, Ultra) is still what the board draws at start-up (above); the menu shows the nearest
	# pill.
	var menu: SettingsMenu = SETTINGS_MENU_SCENE.instantiate()
	add_child_autofree(menu)
	var option := menu.shadow_quality_option
	assert_eq(option.item_count, 3)
	for tier in [
		RenderingServer.SHADOW_QUALITY_SOFT_LOW,
		RenderingServer.SHADOW_QUALITY_SOFT_MEDIUM,
		RenderingServer.SHADOW_QUALITY_SOFT_HIGH,
	]:
		assert_true(option.get_item_index(tier) >= 0, "tier %d offered" % tier)
	assert_not_null(menu.find_child("ShadowQualityOptionPills", true, false), "shown as pills")
	var config := ConfigFile.new()
	config.set_value("graphics", "shadow_quality", RenderingServer.SHADOW_QUALITY_HARD)
	var path := "user://_ui_mix_settings_shadow_test.cfg"
	config.save(path)
	SettingsValues.load_saved(menu, path)
	DirAccess.remove_absolute(path)
	assert_eq(
		option.get_selected_id(), RenderingServer.SHADOW_QUALITY_SOFT_LOW, "Hard shows as Low"
	)
