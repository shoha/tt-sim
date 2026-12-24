class_name FoliageScatterRegen
extends RefCounted

## Whole-map scatter regeneration for FoliageLibrary (recipe-first hydration and palette
## adaptation). Kept apart from FoliageLibrary so start-up code that only serves libraries never
## compiles ScatterRegen, RockKeep, ScatterMass and the scatter generator web.

## Cells one regeneration job covers; the whole map is a few hundred cells.
const JOB_CELLS := 16


## Regenerates `doc.scatter` and `doc.mass_anchors` synchronously from `doc`'s biome painting.
static func regenerate_sync(
	doc: MapDocument, root: String = PaletteLibrary.DEFAULT_ROOT
) -> Dictionary:
	var report := {"regenerated": false, "rows": 0, "usec": 0}
	if doc == null or doc.biome_ids.is_empty() or doc.biome_slots.is_empty():
		return report
	var started := Time.get_ticks_usec()
	var regen := _planned(doc, root)
	var snapshot := ScatterRegen.snapshot(doc)
	var out := {}
	_run_all(regen, snapshot, out)
	doc.scatter = out["scatter"]
	doc.mass_anchors = out["mass_anchors"]
	doc.palette_version = PaletteLibrary.palette_version(root)
	doc.scatter_reproducible = not MapDocumentIO.has_fire(doc.fire_mask)
	report["regenerated"] = true
	report["rows"] = out["rows"]
	report["usec"] = Time.get_ticks_usec() - started
	return report


## Regenerates `doc.scatter` and `doc.mass_anchors` asynchronously on a WorkerThreadPool task.
static func regenerate_async(
	doc: MapDocument, tree: SceneTree, root: String = PaletteLibrary.DEFAULT_ROOT
) -> Dictionary:
	var report := {"regenerated": false, "rows": 0, "usec": 0}
	if doc == null or doc.biome_ids.is_empty() or doc.biome_slots.is_empty():
		return report
	var started := Time.get_ticks_usec()
	var regen := _planned(doc, root)
	var snapshot := ScatterRegen.snapshot(doc)
	var out := {}
	var task := WorkerThreadPool.add_task(
		func() -> void: _run_all(regen, snapshot, out),
		false,
		"FoliageLibrary regenerate recipe scatter"
	)
	while not WorkerThreadPool.is_task_completed(task):
		await tree.process_frame
	WorkerThreadPool.wait_for_task_completion(task)
	doc.scatter = out["scatter"]
	doc.mass_anchors = out["mass_anchors"]
	doc.palette_version = PaletteLibrary.palette_version(root)
	doc.scatter_reproducible = not MapDocumentIO.has_fire(doc.fire_mask)
	report["regenerated"] = true
	report["rows"] = out["rows"]
	report["usec"] = Time.get_ticks_usec() - started
	return report


## Regenerates `doc.scatter` and `doc.mass_anchors` asynchronously when any scatter row names an
## asset the served palette lacks.
static func adapt_async(
	doc: MapDocument, tree: SceneTree, root: String = PaletteLibrary.DEFAULT_ROOT
) -> Dictionary:
	var report := FoliageLibrary.analyze(doc, root)
	report["regenerated"] = false
	report["rows"] = 0
	report["usec"] = 0
	if (report["missing_ids"] as PackedStringArray).is_empty() or doc.biome_ids.is_empty():
		return report
	var started := Time.get_ticks_usec()
	var regen := _planned(doc, root)
	var snapshot := ScatterRegen.snapshot(doc)
	var out := {}
	var task := WorkerThreadPool.add_task(
		func() -> void: _run_all(regen, snapshot, out), false, "FoliageLibrary regenerate scatter"
	)
	while not WorkerThreadPool.is_task_completed(task):
		await tree.process_frame
	WorkerThreadPool.wait_for_task_completion(task)
	doc.scatter = out["scatter"]
	doc.mass_anchors = out["mass_anchors"]
	report["regenerated"] = true
	report["rows"] = out["rows"]
	report["usec"] = Time.get_ticks_usec() - started
	return report


## The scheduler with every painted biome registered and the whole map requested.
static func _planned(doc: MapDocument, root: String) -> ScatterRegen:
	var regen := ScatterRegen.for_document(doc)
	regen.built_surfaces = PackedStringArray(PaletteLibrary.surfaces_with_role("built", root))
	regen.cliff_surfaces = PackedStringArray(PaletteLibrary.surfaces_with_role("cliff", root))
	if not doc.props.is_empty():
		var blockers := RockKeep.blockers(doc.props, root)
		if not blockers.is_empty():
			regen.blocker_reader = func() -> PackedFloat32Array: return blockers
	for biome_id in doc.biome_ids:
		regen.set_biome(biome_id, PaletteLibrary.species(biome_id, root))
	regen.request_region(regen.bounds)
	return regen


## Worker half of adapt_async() and regenerate_*: runs every job, then writes "scatter",
## "mass_anchors" and "rows" into `out`. Touches only its arguments.
static func _run_all(regen: ScatterRegen, snapshot: MapDocument, out: Dictionary) -> void:
	var by_cell := {}
	var table := ScatterMass.new_compact()
	while regen.has_pending():
		var job := regen.take_job(JOB_CELLS)
		if job.is_empty():
			break
		var work: Dictionary = RockKeep.with_blockers(
			job["work"], job.get("blockers", PackedFloat32Array())
		)
		var result := ScatterRegen.run(snapshot, work)
		var rows_by_cell: Dictionary = result["rows_by_cell"]
		for cell: Vector2i in rows_by_cell:
			var held: Dictionary = by_cell.get(cell, {})
			held.merge(rows_by_cell[cell])
			by_cell[cell] = held
		ScatterMass.merge_for_cells(table, result["anchors"], rows_by_cell)
	var cells: Array = by_cell.keys()
	cells.sort()
	var flat: Dictionary[String, PackedFloat32Array] = {}
	var total := 0
	for cell: Vector2i in cells:
		for asset_id: String in by_cell[cell]:
			var rows: PackedFloat32Array = by_cell[cell][asset_id]
			var joined: PackedFloat32Array = flat.get(asset_id, PackedFloat32Array())
			joined.append_array(rows)
			flat[asset_id] = joined
			total += rows.size() / MapDocument.ROW_STRIDE
	out["scatter"] = flat
	out["mass_anchors"] = ScatterMass.anchors_entry(table, flat)
	out["rows"] = total
