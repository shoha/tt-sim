class_name StartupSettings
extends RefCounted

## Start-up graphics and renderer preference application, kept apart from SettingsMenu so the
## Settings sheet and its 19 helpers compile only when the player opens Settings.

## Water Quality tiers (Settings > Graphics). A project-defined enum, not a
## RenderingServer builtin (unlike Shadow Quality) since this is a
## project-specific feature, not an engine one.
enum WaterQuality { LOW, MEDIUM, HIGH }

## Maps the "Renderer" OptionButton's item ids to the string values Godot's
## rendering/renderer/rendering_method project setting and --rendering-method
## command-line argument both accept. Index 0 ("" / Default) means "don't
## force anything -- respect project.godot's own per-platform choice."
const RENDERING_METHOD_VALUES: PackedStringArray = [
	"",
	"forward_plus",
	"mobile",
]

## Appended (after a "--" separator) to every relaunch triggered here, and
## checked on every boot before considering a relaunch at all. Guarantees at
## most one relaunch hop per real launch even if the requested renderer turns
## out unsupported and the engine falls back.
const RELAUNCH_SENTINEL_ARG := "--renderer-relaunched"

## The Shadow quality for a player with no saved choice; project.godot's
## directional soft_shadow_filter_quality matches it.
const DEFAULT_SHADOW_QUALITY := RenderingServer.SHADOW_QUALITY_SOFT_HIGH


## The player's saved Shadow quality from a loaded settings file, or DEFAULT_SHADOW_QUALITY
## when none is saved.
static func saved_shadow_quality(config: ConfigFile) -> int:
	return config.get_value("graphics", "shadow_quality", DEFAULT_SHADOW_QUALITY)


## Reads the saved GPU options from the settings file at startup (before any map loads).
static func apply_startup_gpu_options(config: ConfigFile) -> void:
	FoliageEdges.current = FoliageEdges.stored(config)
	FoliageEdges.eye_smoothing = FoliageEdges.stored_eye_smoothing(config)
	ShadowCascades.current = ShadowCascades.stored(config)
	GroundClipmapSetting.current = GroundClipmapSetting.stored(config)
	IdleThrottle.enabled = IdleThrottle.stored(config)


## Apply saved graphics settings (fullscreen, vsync, shadow quality, render scale, water quality)
## at startup before any UI is shown. Fullscreen is deferred so the window is presented first
## (required on macOS where native fullscreen is async).
static func apply_startup_graphics_settings() -> void:
	var config := ConfigFile.new()
	if config.load(Paths.SETTINGS_PATH) != OK:
		return

	var fullscreen: bool = config.get_value("graphics", "fullscreen", false)
	var vsync: bool = config.get_value("graphics", "vsync", true)

	DisplayServer.window_set_vsync_mode(
		DisplayServer.VSYNC_ENABLED if vsync else DisplayServer.VSYNC_DISABLED
	)

	SunShadowQuality.set_quality(saved_shadow_quality(config))
	RenderScale.current = RenderScale.stored(config)
	apply_startup_gpu_options(config)

	var water_quality_value: int = config.get_value(
		"graphics", "water_quality", WaterQuality.MEDIUM
	)
	var water_skip_low_detail := water_quality_value == WaterQuality.LOW
	RenderingServer.global_shader_parameter_set(
		"water_quality_skip_fine_detail", water_skip_low_detail
	)
	Engine.set_meta(&"water_quality_skip_fine_detail", water_skip_low_detail)

	set_window_fullscreen.call_deferred(fullscreen)


## Check whether the saved rendering-method preference differs from the active renderer
## and relaunch once with --rendering-method if needed. No-ops in headless runs and when
## RELAUNCH_SENTINEL_ARG is already present.
static func apply_startup_rendering_method() -> void:
	if DisplayServer.get_name() == "headless":
		return
	if OS.get_cmdline_user_args().has(RELAUNCH_SENTINEL_ARG):
		return

	var saved: String = load_migrated_rendering_method(Paths.SETTINGS_PATH)
	var active: String = get_active_rendering_method()
	if not rendering_method_needs_relaunch(saved, active):
		return

	var args := build_relaunch_args(OS.get_cmdline_args(), saved)
	var pid := OS.create_process(OS.get_executable_path(), args)
	if pid <= 0:
		push_warning(
			"StartupSettings: failed to relaunch with --rendering-method %s (pid %d)" % [saved, pid]
		)
		return
	Engine.get_main_loop().quit()


## Normalizes a saved rendering_method value to a supported entry in RENDERING_METHOD_VALUES.
static func sanitize_rendering_method(saved: String) -> String:
	return saved if RENDERING_METHOD_VALUES.has(saved) else ""


## Migrates a retired or unrecognized graphics/rendering_method value in `config` back to "".
## Returns true when `config` was modified.
static func migrate_rendering_method(config: ConfigFile) -> bool:
	if not config.has_section_key("graphics", "rendering_method"):
		return false
	var raw: Variant = config.get_value("graphics", "rendering_method", "")
	var saved := str(raw)
	var normalized := sanitize_rendering_method(saved)
	if raw is String and normalized == saved:
		return false
	config.set_value("graphics", "rendering_method", normalized)
	return true


## Loads graphics/rendering_method from `path`, writing back a migration if needed.
static func load_migrated_rendering_method(path: String = Paths.SETTINGS_PATH) -> String:
	var config := ConfigFile.new()
	if config.load(path) != OK:
		return ""
	if migrate_rendering_method(config):
		var err := config.save(path)
		if err != OK:
			push_warning("StartupSettings: could not save rendering_method migration: %d" % err)
	return sanitize_rendering_method(str(config.get_value("graphics", "rendering_method", "")))


## Set the window fullscreen mode, guarding against redundant toggles.
static func set_window_fullscreen(enable: bool) -> void:
	var current_mode := DisplayServer.window_get_mode()
	var is_currently_fullscreen := (
		current_mode == DisplayServer.WINDOW_MODE_FULLSCREEN
		or current_mode == DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN
	)

	if enable and not is_currently_fullscreen:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
	elif not enable and is_currently_fullscreen:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)


## Active rendering method from RenderingServer (reflects CLI, platform and fallback overrides).
static func get_active_rendering_method() -> String:
	return RenderingServer.get_current_rendering_method()


## True only when `saved` names a supported renderer that differs from `active`.
static func rendering_method_needs_relaunch(saved: String, active: String) -> bool:
	var normalized := sanitize_rendering_method(saved)
	return normalized != "" and normalized != active


## Build a new command-line argument list with any existing "--rendering-method <value>"
## removed and a fresh one for `method` plus RELAUNCH_SENTINEL_ARG appended.
static func build_relaunch_args(
	current_args: PackedStringArray, method: String
) -> PackedStringArray:
	var result: Array[String] = []
	var i := 0
	while i < current_args.size():
		if current_args[i] == "--rendering-method":
			i += 2
			continue
		result.append(current_args[i])
		i += 1
	result.append("--rendering-method")
	result.append(method)
	result.append("--")
	result.append(RELAUNCH_SENTINEL_ARG)
	return PackedStringArray(result)
