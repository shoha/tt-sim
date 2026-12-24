class_name UiPreferences
extends RefCounted

## Per-user UI preferences persisted in the settings file's [ui] section,
## following the project's convention that each system reads and writes its
## own section (see docs/CONVENTIONS.md, Settings Persistence). Tests point
## settings_path at a temporary file.

const SECTION := "ui"
const KEY_SHOW_VALUES := "show_values"
## The Interface size choice: InterfaceSize.AUTO (0) or a percent from InterfaceSize.CHOICES.
const KEY_INTERFACE_SIZE := "interface_size"
## Reduce motion: fades only, no scale, lift, slide or stagger (UiMotion.reduced()).
const KEY_REDUCE_MOTION := "reduce_motion"
## The Building tool's hint-bar keys already done once, and the palette's small-tiles choice.
const KEY_STRUCTURE_HINTS_DONE := "structure_hints_done"
const KEY_STRUCTURE_TILES_SMALL := "structure_tiles_small"

## The card that explains a first stroke (AuthoringWelcome) was put away.
const KEY_AUTHORING_WELCOME_DONE := "authoring_welcome_done"
## Per-pane palette favorites and recently used items ("biome", "place", "paint").
const KEY_PALETTE_FAVORITES_PREFIX := "authoring_favorites_"
const KEY_PALETTE_RECENTS_PREFIX := "authoring_recents_"
## Whether rolling from Play's Dice Roller launches 3D painted dice onto the map terrain.
const KEY_DICE_3D_ENABLED := "dice_3d_board_enabled"

## Test seam: tests put a temporary file here; the game keeps Paths.SETTINGS_PATH.
static var settings_path: String = Paths.SETTINGS_PATH


static func load_show_values() -> bool:
	return bool(_load().get_value(SECTION, KEY_SHOW_VALUES, false))


static func save_show_values(on: bool) -> void:
	_save(KEY_SHOW_VALUES, on)


## The saved Interface size choice; Auto when none is saved or the value is not a choice.
static func load_interface_size() -> int:
	return InterfaceSize.sanitize(
		int(_load().get_value(SECTION, KEY_INTERFACE_SIZE, InterfaceSize.AUTO))
	)


static func save_interface_size(choice: int) -> void:
	_save(KEY_INTERFACE_SIZE, InterfaceSize.sanitize(choice))


## Whether the user turned Reduce motion on (off when none is saved).
static func load_reduce_motion() -> bool:
	return bool(_load().get_value(SECTION, KEY_REDUCE_MOTION, false))


## Saves Reduce motion and applies it at once (UiMotion.user_reduce).
static func save_reduce_motion(on: bool) -> void:
	UiMotion.user_reduce = on
	_save(KEY_REDUCE_MOTION, on)


## The Building tool's gestures this user has done once (StructureHints); empty when none are
## saved. Anything in the file that is not a string is dropped.
static func load_structure_hints_done() -> Array[String]:
	var out: Array[String] = []
	var saved: Variant = _load().get_value(SECTION, KEY_STRUCTURE_HINTS_DONE, [])
	if saved is Array:
		for item: Variant in saved:
			if item is String or item is StringName:
				out.append(String(item))
	return out


static func save_structure_hints_done(done: Array) -> void:
	_save(KEY_STRUCTURE_HINTS_DONE, done.map(func(id: Variant) -> String: return String(id)))


## Whether the Building palette's tiles are the small size (StructurePalette.tile_metrics).
static func load_structure_tiles_small() -> bool:
	return bool(_load().get_value(SECTION, KEY_STRUCTURE_TILES_SMALL, false))


static func save_structure_tiles_small(small: bool) -> void:
	_save(KEY_STRUCTURE_TILES_SMALL, small)


## Whether this user has put the first-strokes card away (AuthoringWelcome); false when unsaved.
static func load_authoring_welcome_done() -> bool:
	return bool(_load().get_value(SECTION, KEY_AUTHORING_WELCOME_DONE, false))


static func save_authoring_welcome_done(done: bool) -> void:
	_save(KEY_AUTHORING_WELCOME_DONE, done)


## Saved favorite item ids for an authoring palette scope ("biome", "place", "paint").
static func load_palette_favorites(scope: String) -> Array[String]:
	return _load_string_array(KEY_PALETTE_FAVORITES_PREFIX + scope)


static func save_palette_favorites(scope: String, items: Array) -> void:
	_save(
		KEY_PALETTE_FAVORITES_PREFIX + scope,
		items.map(func(item: Variant) -> String: return String(item))
	)


## Saved recently used item ids for an authoring palette scope ("biome", "place", "paint").
static func load_palette_recents(scope: String) -> Array[String]:
	return _load_string_array(KEY_PALETTE_RECENTS_PREFIX + scope)


static func save_palette_recents(scope: String, items: Array) -> void:
	_save(
		KEY_PALETTE_RECENTS_PREFIX + scope,
		items.map(func(item: Variant) -> String: return String(item))
	)


## Whether 3D painted board dice launch on Play dice rolls (true by default).
static func load_dice_3d_enabled() -> bool:
	return bool(_load().get_value(SECTION, KEY_DICE_3D_ENABLED, true))


static func save_dice_3d_enabled(enabled: bool) -> void:
	_save(KEY_DICE_3D_ENABLED, enabled)


static func _load_string_array(key: String) -> Array[String]:
	var out: Array[String] = []
	var saved: Variant = _load().get_value(SECTION, key, [])
	if saved is Array:
		for item: Variant in saved:
			if item is String or item is StringName:
				var text := String(item).strip_edges()
				if text != "" and not out.has(text):
					out.append(text)
	return out


static func _load() -> ConfigFile:
	var config := ConfigFile.new()
	var err := config.load(settings_path)
	if err != OK and err != ERR_FILE_NOT_FOUND:
		push_warning("UiPreferences: failed to load settings: %d" % err)
	return config


## Write one key of the [ui] section, keeping everything else in the file.
static func _save(key: String, value: Variant) -> void:
	var config := ConfigFile.new()
	var err := config.load(settings_path)
	if err != OK and err != ERR_FILE_NOT_FOUND:
		push_warning("UiPreferences: failed to load settings for save: %d" % err)
	config.set_value(SECTION, key, value)
	var save_err := config.save(settings_path)
	if save_err != OK:
		push_warning("UiPreferences: failed to save settings: %d" % save_err)
