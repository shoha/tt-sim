class_name FoliageLibrary
extends RefCounted

## Serves the content libraries into the palette and keeps the open map in step with them. There
## is one foliage set: the libraries LibraryRegistry serves (`core`, which ships as the folder
## res://libraries/core, then the user's libraries and the developer override). The developer A/B
## is "core against a dev folder" (LibraryRegistry.set_dev_override or settings `[library]
## dev_path`, whose biomes replace core's of the same runtime id).
##
## apply() clears the palette caches and the wind guard's representative caches, then serves the
## libraries again (LibraryRegistry.apply). refresh_libraries() is apply() plus
## EventBus.foliage_library_changed, which Root turns into a rebuild of the open map; callers use
## it after the manager enabled, disabled, installed or removed a library. Laying has no undo of
## its own: clearing the cache is the removal.
##
## Saved maps hold scatter rows keyed by asset id. Rows are derived data (the document keeps the
## biome painting and the seed they came from), so adapt_async() regenerates them from the painting
## under the served libraries whenever a row's asset is missing: the documented behavior for a map
## saved under another asset set (an older palette: core keeps its biome ids, so such a map's
## painting still resolves and its plants are drawn from core's assets). A painting
## that names a biome no library serves regenerates nothing and the map draws no plants there.
## Hand-placed props are not derived: the ones no library supplies are counted and skipped by the
## build, as for any asset a build lacks. No compatibility work is done for old ids.
##
## A settings.cfg section "foliage" (keys "library", "package_path") is read by nothing; the
## file is left alone.

## Cells one regeneration job covers; the whole map is a few hundred cells.
const JOB_CELLS := 16
## Loaded on demand when a map actually regenerates scatter (FoliageScatterRegen), keeping
## ScatterRegen, RockKeep and ScatterMass off the start-up graph.
const SCATTER_REGEN_PATH := "res://utils/foliage/foliage_scatter_regen.gd"


## Clears the caches and serves the libraries again: {"ok", "error", "content_library"
## (LibraryRegistry.apply's report)}. Meshes already handed out are unaffected, so a map built
## before the call keeps drawing its old plants until it is rebuilt. Not ok only when the developer
## override cannot be served; a library that fails is an entry with status error in the manager and
## a warning, and the others are served.
static func apply(root: String = PaletteLibrary.DEFAULT_ROOT) -> Dictionary:
	reset_caches()
	PaletteLibrary.base_for_serving(root)
	BootTrace.mark("FoliageLibrary.apply: caches reset, base palette ready")
	var content := LibraryRegistry.apply(root)
	if not content["ok"]:
		push_warning("FoliageLibrary: %s" % content["error"])
	for line: String in content["errors"]:
		push_warning("FoliageLibrary: %s" % line)
	return {"ok": content["ok"], "error": content["error"], "content_library": content}


## apply() at startup, before any map or the graphics warm-up reads the palette: a persisted
## developer path (settings.cfg `[library] dev_path`) becomes the override, then the housekeeping
## of the downloaded-collections cache runs (a crashed install's leftovers go, a `.received`
## folder of the earlier session-only cache is adopted once; LibraryFromHost.startup) and the
## libraries are served again when it adopted any.
static func apply_saved() -> void:
	LibraryRegistry.use_saved_override()
	var result := apply()
	BootTrace.mark("FoliageLibrary.apply_saved: libraries served")
	if not result["ok"]:
		push_warning("FoliageLibrary: %s" % result["error"])
	var started := LibraryFromHost.startup()
	if not (started["adopted"] as Array).is_empty():
		apply()


## Serves the libraries again (one was enabled, disabled, installed or removed, or the override
## changed) and announces it so the open map rebuilds.
static func refresh_libraries() -> Dictionary:
	var result := apply()
	if result["ok"]:
		EventBus.foliage_library_changed.emit("")
	return result


## Drops every palette-derived cache that keys on the served libraries.
static func reset_caches() -> void:
	PaletteLibrary.clear_cache()
	WindFoliage.reset_caches()


## What `doc` holds that the served libraries cannot resolve: {"missing_ids" (scatter asset ids
## the palette lacks), "missing_rows" (their rows), "props_missing" (hand-placed asset ids the
## palette lacks)}. Pure reads.
static func analyze(doc: MapDocument, root: String = PaletteLibrary.DEFAULT_ROOT) -> Dictionary:
	var assets: Dictionary = PaletteLibrary.get_palette(root)["assets"]
	var missing := PackedStringArray()
	var missing_rows := 0
	for asset_id: String in doc.scatter:
		if not assets.has(asset_id):
			missing.append(asset_id)
			missing_rows += doc.scatter[asset_id].size() / MapDocument.ROW_STRIDE
	var props_missing := 0
	for asset_id: String in doc.props:
		if not assets.has(asset_id):
			props_missing += 1
	return {"missing_ids": missing, "missing_rows": missing_rows, "props_missing": props_missing}


## Regenerates `doc.scatter` and `doc.mass_anchors` synchronously from `doc`'s biome painting
## (used by MapRecipeRegen when hydrating a recipe-first map.ttmap v7 document). Returns
## {"regenerated": bool, "rows": int, "usec": int}.
static func regenerate_sync(
	doc: MapDocument, root: String = PaletteLibrary.DEFAULT_ROOT
) -> Dictionary:
	# By name: FoliageScatterRegen loads on demand so scatter regen stays off the start-up graph.
	var regen: Variant = load(SCATTER_REGEN_PATH)
	return regen.regenerate_sync(doc, root)


## Regenerates `doc.scatter` and `doc.mass_anchors` asynchronously on a WorkerThreadPool task from
## `doc`'s biome painting (used by MapSourceLoader when loading a recipe-first v7 archive).
static func regenerate_async(
	doc: MapDocument, tree: SceneTree, root: String = PaletteLibrary.DEFAULT_ROOT
) -> Dictionary:
	# By name: FoliageScatterRegen loads on demand so scatter regen stays off the start-up graph.
	var regen: Variant = load(SCATTER_REGEN_PATH)
	return await regen.regenerate_async(doc, tree, root)


## Regenerates `doc.scatter` (and its mass anchors) from the biome painting under the served
## libraries when any scatter row names an asset the palette lacks; otherwise leaves the document
## alone. A coroutine: the palette reads happen here on the main thread, the generation on a
## worker over a snapshot, and `tree` supplies the frames to wait on. Returns analyze()'s report
## plus "regenerated" (bool), "rows" (rows written) and "usec". A caller that split the rows
## into cells beforehand splits them again when "regenerated".
static func adapt_async(
	doc: MapDocument, tree: SceneTree, root: String = PaletteLibrary.DEFAULT_ROOT
) -> Dictionary:
	# By name: FoliageScatterRegen loads on demand so scatter regen stays off the start-up graph.
	var regen: Variant = load(SCATTER_REGEN_PATH)
	return await regen.adapt_async(doc, tree, root)


## One line for the player/log about what adapt_async did, "" when it did nothing.
static func describe(report: Dictionary) -> String:
	if not report.get("regenerated", false):
		return ""
	var text := (
		(
			"Foliage: scatter rebuilt from the biome painting (%d plants; the saved rows named %d"
			+ " assets the installed libraries lack)."
		)
		% [report["rows"], (report["missing_ids"] as PackedStringArray).size()]
	)
	if report["props_missing"] > 0:
		text += " %d hand-placed assets are missing and skipped." % report["props_missing"]
	return text
