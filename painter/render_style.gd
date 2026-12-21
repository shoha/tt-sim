class_name RenderStyle
extends RefCounted

## Which painted sheet and mood a level is drawn in (docs/systems/painter.md). Every level draws
## in the Painted look; only the map's own `look` field ({"sheet", "mood"}) travels in level data
## beside the environment preset.
##
## The model. MOOD_FOR_PRESET maps every environment preset to a sheet mood (including the five
## indoor presets onto ENCLOSED_MOOD). A look's own mood wins over the preset's; an enclosed look
## (ENCLOSED_MOODS, written by New map for a dungeon, crypt or cave) always resolves to its own
## mood regardless of preset. This script is named by start-up code (LevelData and Root), so it
## names no other painter script: tree_species.gd and painter_warmup.gd load by path on first use.

## The sheet a look names when it names none (painter/sheets/core.sheet).
const DEFAULT_SHEET := "core"
## Fallback mood when a preset is unknown.
const DEFAULT_MOOD := "summer"
## The mood a map of an enclosed biome (PaletteLibrary.is_enclosed) or an indoor preset is drawn
## in: New map writes it into the level's look at creation (enclosed_look()), so the map is
## enclosed in authoring, in play and on every peer the level reaches, whatever its environment
## preset.
const ENCLOSED_MOOD := "enclosed_provisional"
## Every mood that marks a look as enclosed (is_enclosed_look()). A sheet's `enclosed: 1` says
## what such a mood draws (PainterSheet.is_enclosed); this list identifies enclosed looks without
## loading the sheet, since resolve() runs on start-up code.
const ENCLOSED_MOODS: Array[String] = [ENCLOSED_MOOD]

## Every environment preset (EnvironmentPresets.PRESETS) to the mood that paints it. "" and "none"
## paint as summer; "bright_editor" as the held, shadowless editing light; "hell" and "ethereal"
## as the Otherworld family's two realms; the five indoor presets as ENCLOSED_MOOD.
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
	"indoor_neutral": ENCLOSED_MOOD,
	"dungeon_dark": ENCLOSED_MOOD,
	"dungeon_crypt": ENCLOSED_MOOD,
	"cave": ENCLOSED_MOOD,
	"tavern": ENCLOSED_MOOD,
	"hell": "otherworld.ember",
	"ethereal": "otherworld.fey",
	"none": "summer",
	"bright_editor": "editing",
}

## Cached tree species table script (loaded by path on first scatter check).
static var _tree_species: GDScript = null


## Whether `asset_id` is drawn by Painted trees instead of a GLB MultiMesh: 0 when its GLB mesh
## draws, 1 for a grown tree (neither GLB nor MultiMesh needed), 2 for a bush (species mesh AABB
## kept for PainterTreeBush, MultiMesh skipped).
static func tree_species_kind(asset_id: String) -> int:
	if _tree_species == null:
		_tree_species = load("res://painter/trees/tree_species.gd") as GDScript
	if _tree_species == null:
		return 0
	var species: String = _tree_species.call(&"species_for", asset_id)
	if species.is_empty():
		return 0
	return 2 if bool(_tree_species.call(&"is_bush", species)) else 1


## Starts PainterWarmup (the painter's shaders compiling on a worker). Root calls it behind the
## idle title screen.
static func start_warmup() -> void:
	(load("res://painter/painter_warmup.gd") as GDScript).call("start")


## Stops PainterWarmup at exit when it was loaded (Root's _exit_tree).
static func release_warmup() -> void:
	var path := "res://painter/painter_warmup.gd"
	if ResourceLoader.has_cached(path):
		(load(path) as GDScript).call("release")


## A level's `look` field cleaned for storage: {} (default sheet, the preset's mood) or
## {"sheet", "mood"} when either is set. Legacy saved maps carrying `"style": "classic"` or
## `"style": "painted"` read cleanly with `"style"` dropped.
static func sanitize_look(raw: Variant) -> Dictionary:
	if not raw is Dictionary or (raw as Dictionary).is_empty():
		return {}
	var look: Dictionary = raw
	var sheet := str(look.get("sheet", ""))
	var mood := str(look.get("mood", ""))
	if sheet.is_empty() and mood.is_empty():
		return {}
	return {
		"sheet": sheet,
		"mood": mood,
	}


## The mood that paints [param preset] (DEFAULT_MOOD when unknown).
static func mood_for_preset(preset: String) -> String:
	return str(MOOD_FOR_PRESET.get(preset, DEFAULT_MOOD))


## The look New map writes for a map of an enclosed biome: the default sheet and ENCLOSED_MOOD.
static func enclosed_look() -> Dictionary:
	return {"sheet": "", "mood": ENCLOSED_MOOD}


## Whether [param look] (a level's look field) names an enclosed mood. Pure.
static func is_enclosed_look(look: Variant) -> bool:
	return ENCLOSED_MOODS.has(str(sanitize_look(look).get("mood", "")))


## {"sheet", "mood"}: what a level with [param look] and environment [param preset] is drawn in.
## An enclosed look (is_enclosed_look) always keeps its own mood; otherwise the look's mood wins
## over the preset's. Pure.
static func resolve(look: Dictionary, preset: String) -> Dictionary:
	var clean := sanitize_look(look)
	var sheet := str(clean.get("sheet", ""))
	if is_enclosed_look(clean):
		return {
			"sheet": sheet if not sheet.is_empty() else DEFAULT_SHEET,
			"mood": str(clean["mood"]),
		}
	var mood := str(clean.get("mood", ""))
	if mood.is_empty():
		mood = mood_for_preset(preset)
	return {
		"sheet": sheet if not sheet.is_empty() else DEFAULT_SHEET,
		"mood": mood,
	}
