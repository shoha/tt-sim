class_name RenderStyle
extends RefCounted

## Which look a level is drawn in: Classic (the game as it was) or Painted (the painter's sheet
## owns the light, docs/systems/painter.md). Visual only and per player: a peer on Classic sees
## the same map, so mixing styles across peers is safe and nothing here is networked except the
## map's own `look` field, which travels in the level data like the environment preset.
##
## The model. The effective style comes from two layers:
##   1. the local Settings choice (Settings > Graphics > Look, graphics/look): Classic or Painted
##      overrides every map; "Map's choice" follows the level;
##   2. the level's `look` field (LevelData.look: {"style", "sheet", "mood"}), Classic when unset.
## Then the environment preset decides whether the painter can draw it at all: MOOD_FOR_PRESET
## maps each preset to a mood, or to "" for the indoor presets no mood paints yet, and
## those fall back to Classic. A look's own mood wins over the preset's. A look in an enclosed
## mood (ENCLOSED_MOODS, written by New map for a dungeon, crypt or cave) is Painted for every
## player whatever layer 1 says: an enclosed map has no light outside its mood.
##
## The Settings default is Painted, for everyone; Classic stays selectable and is what a level on a
## preset no mood paints still draws.
## The quality presets (QualityPreset) do not set this row, so a weak-GPU pick (QualityAuto)
## leaves the look at its default: measured Painted is at or below Classic in 10 of 12 views
## (docs/history/performance_log.md "Painted vs Classic"), so no tier forces Classic. This
## script is named by
## start-up code (the Settings graphics helper), so it names no other painter script:
## PainterScene and PainterSheet load by path on first use.
##
## A stored choice. Every Settings save writes the Look row with the rest, so a settings file saved
## when Classic was the default holds look=0 (Classic) for anyone who ever pressed Apply, whether
## or not they chose it, and that cannot be told from a chosen Classic. KEY_VERSION is the marker
## that tells them apart: a save writes KEY_VERSION = VERSION beside the choice, and stored() reads
## an unversioned Classic as that old default (read as Painted), while a versioned Classic, and an
## unversioned Painted or Map's choice (never a default), are honored. Nothing is rewritten at
## start-up; the next save adds the marker.

const CLASSIC := "classic"
const PAINTED := "painted"
const STYLES: Array[String] = [CLASSIC, PAINTED]
## The sheet a look names when it names none (painter/sheets/core.sheet).
const DEFAULT_SHEET := "core"

## Settings choices (the item ids of the Look row in settings_menu.tscn).
const CHOICE_CLASSIC := 0
const CHOICE_PAINTED := 1
const CHOICE_MAP := 2
const CHOICES: Array[int] = [CHOICE_CLASSIC, CHOICE_PAINTED, CHOICE_MAP]
const DEFAULT_CHOICE := CHOICE_PAINTED
## The settings file key, in the [graphics] section.
const KEY := "look"
## The key that marks a stored choice as made after the default flip, and its current value.
const KEY_VERSION := "look_v"
const VERSION := 2

## Every environment preset (EnvironmentPresets.PRESETS) to the mood that paints it, or "" for
## Classic only. "" and "none" (the map's own lighting, which the painter cannot keep) are painted
## as summer; "bright_editor" as the editing light, a held shadowless daylight; "hell" and
## "ethereal" as the Otherworld family's two realms, a mood id `<family>.<tint>` that every reader
## takes as it takes any mood's (PainterSheet's class header, "Families and tints").
const MOOD_FOR_PRESET: Dictionary = {
	"": "summer",
	"outdoor_day": "summer",
	"outdoor_overcast": "grimdark",
	"outdoor_sunset": "dusk",
	"outdoor_night": "summer",
	"forest": "summer",
	"swamp": "grimdark",
	"arctic": "winter",
	"desert": "autumn",
	"indoor_neutral": "",
	"dungeon_dark": "",
	"dungeon_crypt": "",
	"cave": "",
	"tavern": "",
	"hell": "otherworld.ember",
	"ethereal": "otherworld.fey",
	"none": "summer",
	"bright_editor": "editing",
}

## The mood a map of an enclosed biome (PaletteLibrary.is_enclosed) is drawn in: New map writes it
## into the level's look at creation (enclosed_look()), so the map is enclosed in authoring, in
## play and on every peer the level reaches, whatever its environment preset. The one place that
## names it: the real Interior and Underground moods replace it here.
const ENCLOSED_MOOD := "enclosed_provisional"
## Every mood that marks a look as enclosed (is_enclosed_look()). A sheet's `enclosed: 1` says
## what such a mood draws (PainterSheet.is_enclosed); this list says which looks force Painted
## without loading the sheet, since resolve() runs on start-up code.
const ENCLOSED_MOODS: Array[String] = [ENCLOSED_MOOD]

## The applied Settings choice. Root sets it from the settings file at startup, Settings sets it
## on Apply, and LevelEnvironmentManager reads it whenever it applies a level's light.
static var choice: int = DEFAULT_CHOICE
## Cached tree species table script (loaded by path on first Painted scatter check).
static var _tree_species: GDScript = null


## Whether `level` (a LevelData, untyped so start-up keeps no LevelData edge) resolves to Painted
## under the active Settings choice. Null resolves from `choice` alone.
static func is_painted_level(level: Variant) -> bool:
	if level == null:
		return sanitize(choice) == CHOICE_PAINTED
	return resolve(level.look, str(level.environment_preset))["style"] == PAINTED


## Whether `asset_id` is drawn by Painted trees instead of its Classic GLB: 0 when Classic stays,
## 1 for a grown tree (neither GLB nor MultiMesh needed while Painted), 2 for a bush (species
## mesh AABB kept for PainterTreeBush, Classic MultiMesh skipped while Painted).
static func tree_species_kind(asset_id: String) -> int:
	if _tree_species == null:
		_tree_species = load("res://painter/trees/tree_species.gd") as GDScript
	if _tree_species == null:
		return 0
	var species: String = _tree_species.call(&"species_for", asset_id)
	if species.is_empty():
		return 0
	return 2 if bool(_tree_species.call(&"is_bush", species)) else 1


## Starts PainterWarmup (the painter's shaders compiling on a worker) when the Settings choice can
## paint a level: Painted, or the map's choice. A Classic session never loads it. Root calls it
## behind the title and Settings when the choice changes.
static func start_warmup() -> void:
	if choice == CHOICE_CLASSIC:
		return
	(load("res://painter/painter_warmup.gd") as GDScript).call("start")


## Stops PainterWarmup at exit when it was loaded (Root's _exit_tree).
static func release_warmup() -> void:
	var path := "res://painter/painter_warmup.gd"
	if ResourceLoader.has_cached(path):
		(load(path) as GDScript).call("release")


## [param value] if it is one of CHOICES, else DEFAULT_CHOICE.
static func sanitize(value: int) -> int:
	return value if CHOICES.has(value) else DEFAULT_CHOICE


## The saved choice in a loaded settings file (DEFAULT_CHOICE when absent or unknown). An
## unversioned Classic (look=0 with no KEY_VERSION) is the pre-flip default saved along with the
## other rows, so it reads as DEFAULT_CHOICE; see the class doc.
static func stored(config: ConfigFile) -> int:
	var value: Variant = config.get_value("graphics", KEY, DEFAULT_CHOICE)
	if not (value is int or value is float):
		return DEFAULT_CHOICE
	var saved := sanitize(int(value))
	if saved == CHOICE_CLASSIC and int(config.get_value("graphics", KEY_VERSION, 0)) < VERSION:
		return DEFAULT_CHOICE
	return saved


## Writes [param value] (sanitized) and the version marker into [param config] (Settings save).
static func store(config: ConfigFile, value: int) -> void:
	config.set_value("graphics", KEY, sanitize(value))
	config.set_value("graphics", KEY_VERSION, VERSION)


## A level's `look` field cleaned for storage: {} (Classic, the preset's mood) or a dictionary
## with a known "style", a "sheet" and a "mood" (either may be "", meaning the default).
static func sanitize_look(raw: Variant) -> Dictionary:
	if not raw is Dictionary or (raw as Dictionary).is_empty():
		return {}
	var look: Dictionary = raw
	var style := str(look.get("style", CLASSIC))
	return {
		"style": style if STYLES.has(style) else CLASSIC,
		"sheet": str(look.get("sheet", "")),
		"mood": str(look.get("mood", "")),
	}


## The mood that paints [param preset], or "" when only Classic can draw it.
static func mood_for_preset(preset: String) -> String:
	return str(MOOD_FOR_PRESET.get(preset, ""))


## The look New map writes for a map of an enclosed biome: Painted, the default sheet and
## ENCLOSED_MOOD.
static func enclosed_look() -> Dictionary:
	return {"style": PAINTED, "sheet": "", "mood": ENCLOSED_MOOD}


## Whether [param look] (a level's look field) names an enclosed mood. Pure.
static func is_enclosed_look(look: Variant) -> bool:
	return ENCLOSED_MOODS.has(str(sanitize_look(look).get("mood", "")))


## {"style", "sheet", "mood"}: what a level with [param look] and environment [param preset] is
## drawn in under the Settings [param settings_choice]. An enclosed look (is_enclosed_look) is
## drawn Painted in its own mood whatever the preset and the Settings choice: Classic has no light
## for a room with no sky, and the preset of an enclosed map is never what lights it. Pure.
static func resolve(look: Dictionary, preset: String, settings_choice: int = choice) -> Dictionary:
	var clean := sanitize_look(look)
	if is_enclosed_look(clean):
		var own_sheet := str(clean.get("sheet", ""))
		return {
			"style": PAINTED,
			"sheet": own_sheet if not own_sheet.is_empty() else DEFAULT_SHEET,
			"mood": str(clean["mood"]),
		}
	var style := str(clean.get("style", CLASSIC))
	match sanitize(settings_choice):
		CHOICE_CLASSIC:
			style = CLASSIC
		CHOICE_PAINTED:
			style = PAINTED
	var preset_mood := mood_for_preset(preset)
	var mood := str(clean.get("mood", ""))
	if mood.is_empty():
		mood = preset_mood
	if preset_mood.is_empty():
		style = CLASSIC
	var sheet := str(clean.get("sheet", ""))
	return {
		"style": style,
		"sheet": sheet if not sheet.is_empty() else DEFAULT_SHEET,
		"mood": mood if style == PAINTED else "",
	}
