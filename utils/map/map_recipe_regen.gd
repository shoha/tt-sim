class_name MapRecipeRegen
extends RefCounted

## Deterministically regenerates derived caches (`heights`, `hole_mask`, `water_bodies`,
## `pond_mask`, `water_dressing`, `scatter`, `mass_anchors`, `water_flow`) for a recipe-first
## `map.ttmap` v7 document (`doc.needs_derived_regen == true`, authoritative `doc.terra` +
## `biome_slots`/`biome_density`). Loaded lazily by path from MapDocumentIO so it never enters
## the start-up script graph.


## Regenerates all omitted derived caches on `doc` deterministically via TerraDerive +
## ScatterRegen (TTScatterNative) + WaterFlowBaker. Returns {"ok": bool, "error": String,
## "heights_ms": float, "scatter_ms": float, "flow_ms": float, "rows": int}.
static func regenerate(
	doc: MapDocument, root: String = PaletteLibrary.DEFAULT_ROOT, regenerate_flow: bool = true
) -> Dictionary:
	var report := {
		"ok": false,
		"error": "",
		"heights_ms": 0.0,
		"scatter_ms": 0.0,
		"flow_ms": 0.0,
		"rows": 0,
	}
	if doc == null or doc.terra == null:
		report["error"] = "recipe regeneration requires a MapDocument with a TerraDoc"
		return report
	var terra := doc.terra as TerraDoc
	if terra == null:
		report["error"] = "doc.terra is not a TerraDoc"
		return report

	# 1. Deterministic terrain heights, hole mask, painted surfaces, and derived water.
	var t0 := Time.get_ticks_usec()
	TerraWallSync.mirror(doc)
	if doc.rooms != null:
		RoomGround.mirror(doc)
	var derive := TerraCache.derive_for(terra, doc)
	if derive == null:
		report["error"] = "TerraDerive native library is unavailable"
		return report
	doc.heights = derive.doc_heights()
	doc.hole_mask = derive.doc_hole_bits()
	# Only replace doc surfaces from TerraDerive when TerraDoc owns surface primitives; otherwise
	# preserve authoritative surfaces.json / surfaces_*.png painted outside TerraDoc.
	if not terra.surfaces.is_empty():
		TerraBridge.swap_surfaces(doc, derive)
	var water_res := TerraWaterBridge.bodies(derive.water_records(), derive.falls(), doc)
	if not water_res.has("error"):
		doc.water_bodies = water_res["bodies"]
		doc.pond_mask = water_res["pond_mask"]
	WaterDressing.refresh(doc)
	report["heights_ms"] = (Time.get_ticks_usec() - t0) / 1000.0

	# 2. Deterministic scatter rows & mass anchors from biome painting + derived terrain/water.
	var t1 := Time.get_ticks_usec()
	if doc.scatter.is_empty() and not doc.biome_ids.is_empty() and not doc.biome_slots.is_empty():
		var gen := FoliageLibrary.regenerate_sync(doc, root)
		report["rows"] = int(gen.get("rows", 0))
	else:
		report["rows"] = MapDocument.row_count(doc.scatter)
	report["scatter_ms"] = (Time.get_ticks_usec() - t1) / 1000.0

	# 3. Deterministic water flow map when water bodies exist and flow was omitted.
	var t2 := Time.get_ticks_usec()
	if regenerate_flow and not doc.water_bodies.is_empty() and doc.water_flow.is_empty():
		WaterFlowBaker.ensure(doc)
	report["flow_ms"] = (Time.get_ticks_usec() - t2) / 1000.0

	doc.needs_derived_regen = false
	report["ok"] = true
	return report
