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
## First-class outdoor seasons written directly to LevelData.look["mood"].
const SEASON_SUMMER := "summer"
const SEASON_AUTUMN := "autumn"
const SEASON_WINTER := "winter"
const SEASONS: Array[String] = [SEASON_SUMMER, SEASON_AUTUMN, SEASON_WINTER]
const SEASON_LABELS: Dictionary = {
	SEASON_SUMMER: "Summer",
	SEASON_AUTUMN: "Autumn",
	SEASON_WINTER: "Winter",
}
const SEASON_DESCRIPTIONS: Dictionary = {
	SEASON_SUMMER: "Warm green foliage and bright daylight",
	SEASON_AUTUMN: "Amber leaves and warm golden haze",
	SEASON_WINTER: "Snow-covered ground, bare trees, and frozen ponds",
}
## Multi-style procedural skybox profiles (painter/shaders/painter_sky.gdshader).
const SKY_STYLE_PAINTED := "painted"
const SKY_STYLE_ILLUSTRATED := "illustrated"
const SKY_STYLE_REALISTIC := "realistic"
const SKY_STYLE_DARK_FANTASY := "dark_fantasy"
const DEFAULT_SKY_STYLE := SKY_STYLE_PAINTED
const SKY_STYLES: Array[String] = [
	SKY_STYLE_PAINTED,
	SKY_STYLE_ILLUSTRATED,
	SKY_STYLE_REALISTIC,
	SKY_STYLE_DARK_FANTASY,
]
const SKY_STYLE_LABELS: Dictionary = {
	SKY_STYLE_PAINTED: "Painted",
	SKY_STYLE_ILLUSTRATED: "Illustrated",
	SKY_STYLE_REALISTIC: "Realistic",
	SKY_STYLE_DARK_FANTASY: "Dark Fantasy",
}
const SKY_STYLE_DESCRIPTIONS: Dictionary = {
	SKY_STYLE_PAINTED: "Soft gouache cloud brushwork matched to the mood palette",
	SKY_STYLE_ILLUSTRATED: "Crisp storybook cel-shaded cloud bands and bright stars",
	SKY_STYLE_REALISTIC: "Physical Rayleigh/Ozone twilight with soft volumetric clouds",
	SKY_STYLE_DARK_FANTASY: "Heavy brooding storm decks with dramatic silver rims",
}
## 7-uniform Style Profile presets for painter_sky.gdshader.
const SKY_STYLE_PROFILES: Dictionary = {
	SKY_STYLE_PAINTED:
	{
		&"sky_style_step": 0.55,
		&"sky_cloud_softness": 0.35,
		&"sky_cloud_coverage": 0.50,
		&"sky_cirrus_amount": 0.45,
		&"sky_horizon_glow": 0.85,
		&"sky_palette_tint": 0.72,
		&"sky_star_strength": 0.55,
	},
	SKY_STYLE_ILLUSTRATED:
	{
		&"sky_style_step": 0.82,
		&"sky_cloud_softness": 0.15,
		&"sky_cloud_coverage": 0.46,
		&"sky_cirrus_amount": 0.30,
		&"sky_horizon_glow": 1.05,
		&"sky_palette_tint": 0.85,
		&"sky_star_strength": 0.85,
	},
	SKY_STYLE_REALISTIC:
	{
		&"sky_style_step": 0.0,
		&"sky_cloud_softness": 0.78,
		&"sky_cloud_coverage": 0.52,
		&"sky_cirrus_amount": 0.68,
		&"sky_horizon_glow": 1.30,
		&"sky_palette_tint": 0.20,
		&"sky_star_strength": 0.95,
	},
	SKY_STYLE_DARK_FANTASY:
	{
		&"sky_style_step": 0.22,
		&"sky_cloud_softness": 0.55,
		&"sky_cloud_coverage": 0.74,
		&"sky_cirrus_amount": 0.20,
		&"sky_horizon_glow": 1.15,
		&"sky_palette_tint": 0.52,
		&"sky_star_strength": 0.35,
	},
}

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


## A level's `look` field cleaned for storage: {} (default sheet, the preset's mood, default
## painted sky style) or {"sheet", "mood"} plus optional non-default "sky_style". Legacy saved
## maps carrying `"style": "classic"` or `"style": "painted"` read cleanly with `"style"` dropped.
static func sanitize_look(raw: Variant) -> Dictionary:
	if not raw is Dictionary or (raw as Dictionary).is_empty():
		return {}
	var look: Dictionary = raw
	var sheet := str(look.get("sheet", ""))
	var mood := str(look.get("mood", ""))
	var raw_sky := str(look.get("sky_style", ""))
	var sky_style := raw_sky if is_sky_style(raw_sky) and raw_sky != DEFAULT_SKY_STYLE else ""
	if sheet.is_empty() and mood.is_empty() and sky_style.is_empty():
		return {}
	var out := {
		"sheet": sheet,
		"mood": mood,
	}
	if not sky_style.is_empty():
		out["sky_style"] = sky_style
	return out


## Whether [param style_id] is one of the built-in sky style presets (SKY_STYLES). Pure.
static func is_sky_style(style_id: String) -> bool:
	return SKY_STYLES.has(style_id)


## The active sky style id resolved from [param look] (DEFAULT_SKY_STYLE when unset/unknown). Pure.
static func sky_style_of(look: Variant) -> String:
	var clean := sanitize_look(look)
	var style_id := str(clean.get("sky_style", DEFAULT_SKY_STYLE))
	return style_id if is_sky_style(style_id) else DEFAULT_SKY_STYLE


## The 7-uniform shader dictionary for [param style_id] (defaults to SKY_STYLE_PAINTED). Pure.
static func sky_style_uniforms(style_id: String) -> Dictionary:
	var key := style_id if is_sky_style(style_id) else DEFAULT_SKY_STYLE
	return (SKY_STYLE_PROFILES[key] as Dictionary).duplicate()


## A copy of [param raw] look with its `"sky_style"` replaced by [param style_id] (preserving
## `"sheet"` and `"mood"`). Setting DEFAULT_SKY_STYLE clears the optional key. Pure.
static func with_sky_style(raw: Variant, style_id: String) -> Dictionary:
	var clean := sanitize_look(raw)
	return sanitize_look(
		{
			"sheet": str(clean.get("sheet", "")),
			"mood": str(clean.get("mood", "")),
			"sky_style": style_id,
		}
	)


## The mood that paints [param preset] (DEFAULT_MOOD when unknown).
static func mood_for_preset(preset: String) -> String:
	return str(MOOD_FOR_PRESET.get(preset, DEFAULT_MOOD))


## Whether [param mood] is one of the first-class outdoor seasons (SEASONS). Pure.
static func is_season_mood(mood: String) -> bool:
	return SEASONS.has(mood)


## The look dictionary for an outdoor [param season] (falling back to Summer when unknown). Pure.
static func season_look(season: String, sheet: String = "") -> Dictionary:
	var picked := season if is_season_mood(season) else SEASON_SUMMER
	return {"sheet": sheet, "mood": picked}


## A copy of [param raw] look with its `"mood"` replaced by [param mood] (preserving `"sheet"` and
## any non-default `"sky_style"`), sanitized so an all-default look collapses to `{}`. Pure.
static func with_mood(raw: Variant, mood: String) -> Dictionary:
	var clean := sanitize_look(raw)
	var next := {"sheet": str(clean.get("sheet", "")), "mood": mood}
	if clean.has("sky_style"):
		next["sky_style"] = clean["sky_style"]
	return sanitize_look(next)


## Silent load migration for legacy saved maps: sanitizes [param raw] (dropping legacy `"style"`),
## and migrates legacy season-bearing presets (`arctic` -> `winter`, `desert` -> `autumn`) into an
## explicit `look["mood"]` when none was recorded yet. Pure.
static func migrate_legacy_look(raw: Variant, preset: String) -> Dictionary:
	var clean := sanitize_look(raw)
	if str(clean.get("mood", "")).is_empty():
		if preset == "arctic":
			return with_mood(clean, SEASON_WINTER)
		if preset == "desert":
			return with_mood(clean, SEASON_AUTUMN)
	return clean


## The smart default season for a starting [param biome_id] in New map: follows an explicit season
## segment or snow/arctic keyword when present, else Summer. Pure.
static func default_season_for_biome(biome_id: String) -> String:
	var lowered := biome_id.to_lower()
	if (
		lowered.contains("_winter_")
		or lowered.contains("tundra")
		or lowered.contains("arctic")
		or lowered.contains("glacier")
		or lowered.contains("snow")
	):
		return SEASON_WINTER
	if lowered.contains("_autumn_") or lowered.contains("_fall_"):
		return SEASON_AUTUMN
	return SEASON_SUMMER


## The active outdoor season id (`summer` / `autumn` / `winter`) resolved from [param look] and
## [param preset], or `""` when enclosed or overridden by a non-season tone/realm mood. Pure.
static func active_season(look: Variant, preset: String = "") -> String:
	var mood := str(resolve(sanitize_look(look), preset)["mood"])
	return mood if is_season_mood(mood) else ""


## The look New map writes for a map of an enclosed biome: the default sheet and ENCLOSED_MOOD.
static func enclosed_look() -> Dictionary:
	return {"sheet": "", "mood": ENCLOSED_MOOD}


## Whether [param look] (a level's look field) names an enclosed mood. Pure.
static func is_enclosed_look(look: Variant) -> bool:
	return ENCLOSED_MOODS.has(str(sanitize_look(look).get("mood", "")))


## {"sheet", "mood", "sky_style"}: what a level with [param look] and environment [param preset]
## is drawn in. An enclosed look (is_enclosed_look) always keeps its own mood; otherwise the look's
## mood wins over the preset's. Pure.
static func resolve(look: Dictionary, preset: String) -> Dictionary:
	var clean := sanitize_look(look)
	var sheet := str(clean.get("sheet", ""))
	var sky_style := sky_style_of(clean)
	if is_enclosed_look(clean):
		return {
			"sheet": sheet if not sheet.is_empty() else DEFAULT_SHEET,
			"mood": str(clean["mood"]),
			"sky_style": sky_style,
		}
	var mood := str(clean.get("mood", ""))
	if mood.is_empty():
		mood = mood_for_preset(preset)
	return {
		"sheet": sheet if not sheet.is_empty() else DEFAULT_SHEET,
		"mood": mood,
		"sky_style": sky_style,
	}
