class_name SettingsValues
extends RefCounted

## The Settings menu's value tables: what each control reads from the settings file, what it
## writes there, and its default. The menu keeps the
## entry points its callers and tests use (_load_settings, _show_saved_values, _save_settings,
## _write_values, _show_defaults), which call these. Loaded by path like SettingsApply, so it stays
## off the start-up graph (tests/unit/test_boot_graph.gd).
##
## A new row is read in show_saved (or load_saved for an option whose selection must be set even
## with no file), written in write, and given its default in show_defaults: the per-group Reset and
## the unsaved-changes mark (SettingsSession) read those.


## Shows the values in the settings file at `path` on the controls (every value is read with its
## default, so a missing file shows the defaults and a menu that reloads after a discard lands on
## them too).
static func load_saved(menu: SettingsMenu, path: String) -> void:
	var config = ConfigFile.new()
	config.load(path)
	show_saved(menu, config)

	# Antialiasing selection must be set unconditionally (not just when a config
	# file exists) so a fresh install without user://settings.cfg still lands on
	# a valid item instead of leaving the OptionButton at selected == -1. Index
	# and item id are not guaranteed to match, so resolve via id lookup.
	var antialiasing_value: int = config.get_value(
		"graphics", "antialiasing", Viewport.MSAA_DISABLED
	)
	menu.antialiasing_option.select(menu.antialiasing_option.get_item_index(antialiasing_value))

	# Same unconditional-select reasoning as antialiasing above. Defaults to
	# DEFAULT_SHADOW_QUALITY -- project.godot's own configured value -- so a fresh install
	# shows the tier the engine booted with. The menu offers Low, Medium and High (the mock's
	# pills); a saved tier outside them (Hard, Very Low, Ultra) shows as the nearest.
	var shadows := clampi(
		SettingsMenu.saved_shadow_quality(config),
		RenderingServer.SHADOW_QUALITY_SOFT_LOW,
		RenderingServer.SHADOW_QUALITY_SOFT_HIGH
	)
	menu.shadow_quality_option.select(menu.shadow_quality_option.get_item_index(shadows))
	SettingsRenderScale.show_saved(menu, config)
	SettingsGpuOptions.show_saved(menu, config)

	var water_quality_value: int = config.get_value(
		"graphics", "water_quality", SettingsMenu.WaterQuality.MEDIUM
	)
	menu.water_quality_option.select(menu.water_quality_option.get_item_index(water_quality_value))

	# Renderer selection must also be set unconditionally (see the comment
	# above) -- ids here are arbitrary strings, not a coincidentally-matching
	# int enum, so lookup is always via the explicit _RENDERING_METHOD_VALUES
	# table. Silently migrate any retired/unknown value (such as legacy
	# "gl_compatibility") back to "" (Default) on disk and select index 0
	# rather than leaving the OptionButton deselected.
	if SettingsMenu.migrate_rendering_method(config):
		var save_err := config.save(path)
		if save_err != OK:
			push_warning("SettingsValues: could not save rendering_method migration: %d" % save_err)
	var renderer_method_value := SettingsMenu.sanitize_rendering_method(
		str(config.get_value("graphics", "rendering_method", ""))
	)
	var renderer_method_idx := SettingsMenu._RENDERING_METHOD_VALUES.find(renderer_method_value)
	menu.renderer_method_option.select(renderer_method_idx if renderer_method_idx >= 0 else 0)
	if menu._quality:
		menu._quality.show_saved(config)

	# Input device profile (reads from InputProfile autoload, not config)
	menu.input_device_option.selected = InputProfile.get_selected_profile() as int

	menu._update_value_labels()


## Puts the saved slider and toggle values in `config` on the controls. Showing a saved
## value changes nothing, so it sets them without signals: no slider or toggle ticks and
## no handler runs. The caller refreshes the labels, and AudioManager applied the bus
## volumes at startup from the same file.
static func show_saved(menu: SettingsMenu, config: ConfigFile) -> void:
	menu.master_slider.set_value_no_signal(config.get_value("audio", "master", 100.0))
	menu.music_slider.set_value_no_signal(config.get_value("audio", "music", 100.0))
	menu.sfx_slider.set_value_no_signal(config.get_value("audio", "sfx", 100.0))
	menu.ui_slider.set_value_no_signal(config.get_value("audio", "ui", 100.0))
	menu.fullscreen_check.set_pressed_no_signal(config.get_value("graphics", "fullscreen", false))
	menu.vsync_check.set_pressed_no_signal(config.get_value("graphics", "vsync", true))
	menu.lofi_check.set_pressed_no_signal(config.get_value("graphics", "lofi_enabled", true))
	SettingsTokenShading.show_saved(menu, config)
	SettingsTokenPins.show_saved(menu, config)
	SettingsSeeThrough.show_saved(menu, config)
	SettingsWindMotion.show_saved(menu, config)
	var toggles := Constants.RENDERING_TOGGLES_DEFAULTS
	menu.ssao_check.set_pressed_no_signal(
		config.get_value("graphics", "ssao_enabled", toggles["ssao_enabled"])
	)
	menu.ssr_check.set_pressed_no_signal(
		config.get_value("graphics", "ssr_enabled", toggles["ssr_enabled"])
	)
	menu.sdfgi_check.set_pressed_no_signal(
		config.get_value("graphics", "sdfgi_enabled", toggles["sdfgi_enabled"])
	)
	menu.p2p_enabled_check.set_pressed_no_signal(config.get_value("network", "p2p_enabled", true))
	menu.prereleases_check.set_pressed_no_signal(
		config.get_value("updates", "check_prereleases", false)
	)
	menu.cell_tint_opacity_slider.set_value_no_signal(
		config.get_value("grid_visuals", "cell_tint_opacity", 0.65) * 100.0
	)
	menu.line_thickness_slider.set_value_no_signal(
		config.get_value("grid_visuals", "line_thickness", 2.0)
	)
	menu.fade_distance_slider.set_value_no_signal(
		config.get_value("grid_visuals", "fade_radius", 30.0)
	)


## Writes every control's value to the settings file at `path` (tests pass their own),
## keeping the sections other code saves there. The volumes go with the taper marker, so a
## fresh install's first save is never mistaken for a linear-taper file and converted.
static func save(menu: SettingsMenu, path: String) -> void:
	var config = ConfigFile.new()
	var err = config.load(path)
	if err != OK and err != ERR_FILE_NOT_FOUND:
		push_warning("SettingsMenu: failed to load settings for save: %d" % err)
	write(menu, config)
	config.save(path)


## Puts every control's value in `config` (the file's own sections and keys). SettingsSession
## compares two of these to tell whether anything is unsaved, so it never touches the disk.
static func write(menu: SettingsMenu, config: ConfigFile) -> void:
	config.set_value("audio", "master", menu.master_slider.value)
	config.set_value("audio", "music", menu.music_slider.value)
	config.set_value("audio", "sfx", menu.sfx_slider.value)
	config.set_value("audio", "ui", menu.ui_slider.value)
	config.set_value("audio", AudioManager.VOLUME_TAPER_KEY, AudioManager.VOLUME_TAPER)
	config.set_value("graphics", "fullscreen", menu.fullscreen_check.button_pressed)
	config.set_value("graphics", "vsync", menu.vsync_check.button_pressed)
	config.set_value("graphics", "lofi_enabled", menu.lofi_check.button_pressed)
	SettingsTokenShading.save(menu, config)
	SettingsTokenPins.save(menu, config)
	SettingsSeeThrough.save(menu, config)
	SettingsWindMotion.save(menu, config)
	config.set_value("graphics", "ssao_enabled", menu.ssao_check.button_pressed)
	config.set_value("graphics", "ssr_enabled", menu.ssr_check.button_pressed)
	config.set_value("graphics", "sdfgi_enabled", menu.sdfgi_check.button_pressed)
	config.set_value("graphics", "antialiasing", menu.antialiasing_option.get_selected_id())
	config.set_value("graphics", "shadow_quality", menu.shadow_quality_option.get_selected_id())
	SettingsRenderScale.save(menu, config)
	SettingsGpuOptions.save(menu, config)
	config.set_value("graphics", "water_quality", menu.water_quality_option.get_selected_id())
	var method_id := menu.renderer_method_option.get_selected_id()
	if method_id < 0 or method_id >= SettingsMenu._RENDERING_METHOD_VALUES.size():
		method_id = 0
	config.set_value(
		"graphics", "rendering_method", SettingsMenu._RENDERING_METHOD_VALUES[method_id]
	)
	# Retired graphics keys written by older builds are erased on save.
	for retired_key: String in ["foliage_budget", "look", "look_v"]:
		if config.has_section_key("graphics", retired_key):
			config.erase_section_key("graphics", retired_key)
	config.set_value("network", "p2p_enabled", menu.p2p_enabled_check.button_pressed)
	config.set_value("updates", "check_prereleases", menu.prereleases_check.button_pressed)
	config.set_value(
		"grid_visuals", "cell_tint_opacity", menu.cell_tint_opacity_slider.value / 100.0
	)
	config.set_value("grid_visuals", "line_thickness", menu.line_thickness_slider.value)
	config.set_value("grid_visuals", "fade_radius", menu.fade_distance_slider.value)


## Puts every Settings control except the three that save at once (the prerelease channel, the
## input profile and the Interface size) on its default without a sound: the sliders tween home and
## hold their ticks (SettingsMenu._slider_tick) until they land, and the toggles and options snap
## without signals (Apply applies them). `instant`: silently, for SettingsSession reading the
## defaults (no tween, no handler, no sound).
static func show_defaults(menu: SettingsMenu, instant: bool) -> void:
	if menu._reset_tween and menu._reset_tween.is_valid():
		menu._reset_tween.kill()
	var sliders := [
		[menu.master_slider, 100.0],
		[menu.music_slider, 100.0],
		[menu.sfx_slider, 100.0],
		[menu.ui_slider, 100.0],
		[menu.cell_tint_opacity_slider, 65.0],
		[menu.line_thickness_slider, 2.0],
		[menu.fade_distance_slider, 30.0],
		[menu.wind_motion_slider, 100.0],
	]
	if instant:
		for pair in sliders:
			pair[0].set_value_no_signal(pair[1])
	else:
		menu._resetting = true
		var tw := menu.create_tween()
		menu._reset_tween = tw
		tw.finished.connect(menu._on_reset_tween_finished.bind(tw))
		tw.set_parallel(true)
		tw.set_ease(Tween.EASE_OUT)
		tw.set_trans(UiMotion.ARRIVE_TRANS)
		var seconds := 0.0 if UiMotion.reduced() else UiMotion.STATE_S
		for pair in sliders:
			tw.tween_property(pair[0], "value", pair[1], seconds)

	# Snap toggles immediately (no meaningful tween for booleans)
	menu.fullscreen_check.set_pressed_no_signal(false)
	menu.vsync_check.set_pressed_no_signal(true)
	menu.lofi_check.set_pressed_no_signal(true)
	SettingsTokenShading.show_defaults(menu)
	SettingsTokenPins.show_defaults(menu)
	SettingsSeeThrough.show_defaults(menu)
	var aa := menu.antialiasing_option
	aa.select(aa.get_item_index(Viewport.MSAA_DISABLED))
	var shadows := menu.shadow_quality_option
	shadows.select(shadows.get_item_index(SettingsMenu.DEFAULT_SHADOW_QUALITY))
	SettingsRenderScale.show_defaults(menu)
	SettingsGpuOptions.show_defaults(menu)
	var water := menu.water_quality_option
	water.select(water.get_item_index(SettingsMenu.WaterQuality.MEDIUM))
	var toggles := Constants.RENDERING_TOGGLES_DEFAULTS
	menu.ssao_check.set_pressed_no_signal(toggles["ssao_enabled"])
	menu.ssr_check.set_pressed_no_signal(toggles["ssr_enabled"])
	menu.sdfgi_check.set_pressed_no_signal(toggles["sdfgi_enabled"])
	menu.renderer_method_option.select(0)
	menu.p2p_enabled_check.set_pressed_no_signal(true)
	if menu._quality:
		menu._quality.refresh()
