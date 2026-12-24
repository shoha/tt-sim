class_name AuthoringSeedRemix
extends RefCounted

## In-editor "Remix Seed" for authored maps with a MapDocument recipe (`doc.terra != null` and
## `not doc.has_base_map`). Re-rolls `doc.map_seed` and deterministically rebuilds derived caches
## (scatter, mass anchors, water flow, ground breakup seed) via `MapRecipeRegen.regenerate()` while
## preserving all sculpted terrain layers (`doc.terra`), biome masks, painted surfaces, props,
## crossings, walls, structures, settlements, rooms, lights, caves, and fire cleanly.
##
## Records one full undoable `"Remix seed"` snapshot on `AuthoringHistory` so Ctrl+Z / Ctrl+Y
## restores both the previous seed and every live scene node atomically.


## True when `doc` carries an editable terrain recipe that can be remixed in place.
static func can_remix(doc: MapDocument) -> bool:
	return doc != null and not doc.has_base_map and doc.terra != null


## Re-rolls `doc.map_seed` (or applies explicit `new_seed >= 0`), runs `MapRecipeRegen.regenerate`,
## refreshes live scene nodes (`scatter`, `terrain`, `fire_field`), and pushes one undoable
## snapshot onto `history`. Returns `{"ok": bool, "error": String, "old_seed": int, "seed": int,
## "rows": int}`.
static func remix(
	doc: MapDocument,
	history: AuthoringHistory,
	scatter: AuthoredScatter = null,
	terrain: AuthoredTerrain = null,
	fire_field: FireField = null,
	new_seed: int = -1,
	palette_root: String = PaletteLibrary.DEFAULT_ROOT,
	on_changed: Callable = Callable()
) -> Dictionary:
	if not can_remix(doc):
		return {"ok": false, "error": "This map has no terrain recipe to remix."}

	# Capture live scene scatter into `doc` first so Undo restores unsaved biome strokes cleanly.
	if is_instance_valid(scatter):
		var live_rows := scatter.rows_by_asset()
		if not live_rows.is_empty():
			doc.scatter = live_rows
			doc.mass_anchors = ScatterMass.anchors_entry(scatter.mass_anchors, doc.scatter)

	var before := capture_snapshot(doc)
	var target_seed := new_seed & 0x7fffffff if new_seed >= 0 else _next_seed(doc.map_seed)

	doc.map_seed = target_seed
	doc.scatter = {}
	doc.mass_anchors = {}
	doc.water_flow = PackedByteArray()
	doc.water_flow_size = Vector2i.ZERO
	doc.water_flow_stamp = ""

	var report := MapRecipeRegen.regenerate(doc, palette_root)
	if not bool(report.get("ok", false)):
		if not TerraCore.native_available():
			# Local GDScript-only checkouts without native TerraDerive still deterministically
			# regenerate scatter and water flow against the preserved heights and terrain layers.
			report = _regenerate_without_native(doc, palette_root)
		else:
			apply_snapshot(doc, before, scatter, terrain, fire_field)
			return {
				"ok": false,
				"error": String(report.get("error", "Could not remix map seed.")),
				"old_seed": int(before["map_seed"]),
				"seed": int(before["map_seed"]),
				"rows": 0,
			}

	var after := capture_snapshot(doc)
	apply_snapshot(doc, after, scatter, terrain, fire_field)

	if history != null:
		(
			history
			. record(
				{
					"label": "Remix seed",
					"undo":
					_apply_and_notify.bind(doc, before, scatter, terrain, fire_field, on_changed),
					"redo":
					_apply_and_notify.bind(doc, after, scatter, terrain, fire_field, on_changed),
					"bytes": _snapshot_bytes(before) + _snapshot_bytes(after),
				}
			)
		)

	if on_changed.is_valid():
		on_changed.call()

	return {
		"ok": true,
		"error": "",
		"old_seed": int(before["map_seed"]),
		"seed": target_seed,
		"rows": int(report.get("rows", 0)),
		"report": report,
	}


## Captures a deep snapshot of all seed-derived document caches for lossless undo/redo.
static func capture_snapshot(doc: MapDocument) -> Dictionary:
	return {
		"map_seed": doc.map_seed,
		"heights": doc.heights.duplicate(),
		"hole_mask": doc.hole_mask.duplicate(),
		"scatter": _copy_rows(doc.scatter),
		"mass_anchors": doc.mass_anchors.duplicate(true),
		"water_dressing": doc.water_dressing.duplicate(),
		"water_flow": doc.water_flow.duplicate(),
		"water_flow_size": doc.water_flow_size,
		"water_flow_stamp": doc.water_flow_stamp,
	}


## Restores a captured snapshot onto `doc` and updates live scene consumers in place.
static func apply_snapshot(
	doc: MapDocument,
	snap: Dictionary,
	scatter: AuthoredScatter = null,
	terrain: AuthoredTerrain = null,
	fire_field: FireField = null
) -> void:
	if doc == null or snap.is_empty():
		return
	doc.map_seed = int(snap.get("map_seed", doc.map_seed))
	doc.heights = (snap.get("heights", PackedFloat32Array()) as PackedFloat32Array).duplicate()
	doc.hole_mask = (snap.get("hole_mask", PackedByteArray()) as PackedByteArray).duplicate()
	doc.scatter = _copy_rows(snap.get("scatter", {}) as Dictionary)
	doc.mass_anchors = (snap.get("mass_anchors", {}) as Dictionary).duplicate(true)
	doc.water_dressing = (
		(snap.get("water_dressing", PackedByteArray()) as PackedByteArray).duplicate()
	)
	doc.water_flow = (snap.get("water_flow", PackedByteArray()) as PackedByteArray).duplicate()
	doc.water_flow_size = snap.get("water_flow_size", Vector2i.ZERO) as Vector2i
	doc.water_flow_stamp = String(snap.get("water_flow_stamp", ""))

	if is_instance_valid(scatter):
		var anchors := MapSourceLoader.mass_anchor_table(doc)
		scatter.clear()
		scatter.mass_anchors = anchors if not anchors.is_empty() else ScatterMass.new_compact()
		scatter.set_cells(AuthoredScatter.rows_by_cell_of(doc.scatter), false)
		scatter.attach_document(doc)

	if is_instance_valid(terrain):
		var mat := terrain.get_material()
		if mat != null:
			mat.set_shader_parameter("breakup_seed", doc.map_seed & 0x7fffffff)
		if terrain.document != null:
			terrain.refresh_water_dressing()

	if is_instance_valid(fire_field):
		FireLook.set_wind(doc.map_seed)
		FireSmokeField.set_wind(doc.map_seed)
		FireEmbers.set_wind(doc.map_seed)


static func _regenerate_without_native(doc: MapDocument, root: String) -> Dictionary:
	var rows := 0
	if not doc.water_bodies.is_empty():
		WaterDressing.refresh(doc)
	if not doc.biome_ids.is_empty() and not doc.biome_slots.is_empty():
		var gen := FoliageLibrary.regenerate_sync(doc, root)
		rows = int(gen.get("rows", 0))
	if not doc.water_bodies.is_empty():
		WaterFlowBaker.ensure(doc)
	doc.needs_derived_regen = false
	return {"ok": true, "error": "", "rows": rows}


static func _apply_and_notify(
	doc: MapDocument,
	snap: Dictionary,
	scatter: AuthoredScatter,
	terrain: AuthoredTerrain,
	fire_field: FireField,
	on_changed: Callable
) -> void:
	apply_snapshot(doc, snap, scatter, terrain, fire_field)
	if on_changed.is_valid():
		on_changed.call()


static func _next_seed(current_seed: int) -> int:
	var candidate := NewMapSpec.random_seed()
	if candidate == current_seed:
		candidate = (current_seed + 1) & 0x7fffffff
	return candidate


static func _copy_rows(source: Dictionary) -> Dictionary[String, PackedFloat32Array]:
	var out: Dictionary[String, PackedFloat32Array] = {}
	for asset_id in source:
		out[String(asset_id)] = (source[asset_id] as PackedFloat32Array).duplicate()
	return out


static func _snapshot_bytes(snap: Dictionary) -> int:
	var total := 64
	total += (snap.get("heights", PackedFloat32Array()) as PackedFloat32Array).size() * 4
	total += (snap.get("hole_mask", PackedByteArray()) as PackedByteArray).size()
	total += (snap.get("water_dressing", PackedByteArray()) as PackedByteArray).size()
	total += (snap.get("water_flow", PackedByteArray()) as PackedByteArray).size()
	var rows: Dictionary = snap.get("scatter", {})
	for asset_id in rows:
		total += (rows[asset_id] as PackedFloat32Array).size() * 4
	return total
