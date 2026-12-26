class_name WaterEditor
extends RefCounted

## AuthoringEditor's water landing (`AuthoringEditor.water`): it dresses water another writer has
## already put into the document. The terrain core is the only writer: a River, Pond or water erase
## is a TerraEditor gesture, its derive writes the bodies, the pond mask and the heights through
## TerraBridge, and the bridge hands the landing here (land_external()). A sculpt stroke on a map
## with water asks for the dressing again (refresh()). Frames: world in, document inside, as the
## editor. Summary and the rules: docs/systems/water.md.
##
## A landing computes its pure half on a snapshot of the document (compute(): the wet dressing,
## WaterDressing, and which body owns each sample, WaterMeshBuilder.sample_owners, for the rock
## rule). With `use_worker` (the game) it runs on a WorkerThreadPool task and the document is
## untouched until the result lands; without (tests, probes) it runs at once on this thread. Either
## way the same function computes it, so the result is identical. Landing is split over frames so
## none holds the main thread long: the dressing and the water surface's rebuild (started on its
## worker), then the terrain's settle, then the rest (the dressing texture, wet rocks, the
## followers, the scatter regeneration). Nothing is recorded in the history: the landing's record
## goes into the caller's gesture entry. While a landing is computing or landing (is_working()),
## AuthoringEditor.has_height_work() is true, so a save or an autosave waits, and finish_work()
## (from AuthoringEditor.finish_height_work(), which every other edit and undo call first) lands it
## at once.

## Map-root metadata callback registered by PainterWater for instant elevated water sync without
## statically referencing painter/ from scenes/ (test_boot_graph).
const ELEVATED_SYNC_META := &"_elevated_water_sync"

## True: compute() runs on a worker (the game). False: on this thread (tests, probes).
var use_worker: bool = false
## True while the derive writes the wet dressing (TerraBridge.land_wet): jobs keep the document's.
var derived_dressing := false
## Microseconds of the last landing's parts (main thread, and the worker's "compute").
var timings: Dictionary = {}
## The landing computing or waiting to land: {"task" (-1: computed on this thread), "spec",
## "result", "before": the water model before, "dressing_before"}, or {}.
var _job: Dictionary = {}
## The next part of a landing (Callable), run by step() on a later frame, or none.
var _follow: Callable = Callable()
var _follow_frame: int = -1
## Whether finish_work() is landing (every part at once) rather than step() frame by frame.
var _at_once := false
## The editor (weak: it owns this object).
var _owner: WeakRef = null


static func create(editor: AuthoringEditor) -> WaterEditor:
	var water := WaterEditor.new()
	water._owner = weakref(editor)
	return water


func _editor() -> AuthoringEditor:
	return _owner.get_ref() as AuthoringEditor


## True while a landing is computing on a worker or still landing (see the header).
func is_working() -> bool:
	return not _job.is_empty() or _follow.is_valid()


## True while a landing's or a refresh's worker is still computing (finish_work() would wait for
## it): TerraEditor lands its next landing only once it is not.
func is_computing() -> bool:
	return (
		not _job.is_empty()
		and int(_job.task) >= 0
		and not WorkerThreadPool.is_task_completed(int(_job.task))
	)


## True when a height change over document sample rect `changed` can affect any water body's
## surface or wet dressing (within river bank + shore reach, or within shore reach of any pond
## mask sample). Empty `changed` conservatively returns true when the document has any water. Pure.
static func touches_water(doc: MapDocument, changed: Rect2i) -> bool:
	if doc.water_bodies.is_empty():
		return false
	if not changed.has_area():
		return true
	var step := doc.sample_step()
	var shore_m := WaterDressing.SHORE_FAR_M + WaterDressing.SHORE_NOISE_M + 0.5
	var margin := maxf(step.x, step.y)
	var world := MaskBrush.sample_rect_to_world(doc, changed).grow(shore_m + margin)
	var has_pond := false
	for body in doc.water_bodies:
		if not body.is_river():
			has_pond = true
			continue
		if body.points.is_empty():
			continue
		var widest := WaterBody.MIN_HALF_WIDTH_M
		for w in body.half_widths:
			widest = maxf(widest, w)
		var box := WaterGeometry.bounds(body.points, widest + WaterGeometry.RIVER_BANK_M)
		if world.intersects(box, true):
			return true
	if has_pond and doc.pond_mask.size() == doc.sample_count():
		var pad := WaterDressing._pad(step) + 1
		var grid := Rect2i(0, 0, doc.samples_x(), doc.samples_z())
		var scan := changed.grow(pad).intersection(grid)
		var columns := doc.samples_x()
		var mask := doc.pond_mask
		for z in range(scan.position.y, scan.end.y):
			var row := z * columns
			for x in range(scan.position.x, scan.end.x):
				if mask[row + x] != 0:
					return true
	return false


## The wet dressing and the water surface from the document as it is now (a sculpt stroke on a
## map with water; its undo and redo), then `then` (optional): the stroke's rock keeping and
## regeneration, which read the new dressing. When `changed` (document samples) is non-empty and
## misses every water body's reach and shore band (touches_water()), skips the rebuild and runs
## `then` at once. With use_worker the dressing is computed on a worker from a snapshot and lands
## on a later frame (step(), or at once from finish_work()); it cost the main thread 110-175 ms on
## a 150 ft map. No water: `then` at once.
func refresh(then: Callable = Callable(), changed := Rect2i()) -> void:
	finish_work()
	var doc := _editor().document
	if not touches_water(doc, changed):
		if then.is_valid():
			then.call()
		return
	timings = {}
	var snapshot := snapshot_of(doc)
	var result := {}
	var spec := {"kind": "dressing", "then": then, "derived": derived_dressing}
	var job := {"task": -1, "spec": spec, "result": result, "before": {}, "dressing_before": {}}
	if use_worker:
		job.task = WorkerThreadPool.add_task(
			func() -> void: compute(snapshot, spec, result), false, "Wet dressing"
		)
		_job = job
		return
	compute(snapshot, spec, result)
	_job = job
	finish_work()


## Lands a dressing refresh (refresh()): the field, its texture, the surface, then the follow-up.
func _land_dressing(spec: Dictionary, result: Dictionary) -> void:
	var e := _editor()
	var t0 := Time.get_ticks_usec()
	e.document.water_dressing = result.get("dressing", e.document.water_dressing)
	if is_instance_valid(e.terrain) and result.has("dressing"):
		e.terrain.refresh_water_dressing()
	if is_instance_valid(e.map_root):
		refresh_authored_water(e.map_root, e.document)
	timings["dressing_upload"] = Time.get_ticks_usec() - t0
	var then: Callable = spec.then
	if then.is_valid():
		then.call()


## Refreshes `AuthoredWater` under `map_root`, skipping the full GDScript refresh worker when
## `AuthoredWater.drawn` is false on a `TerraSession`-derived Painted map (updating `levels`,
## `wet` and `version` directly from native `TerraSession.water_levels_wet()` and refreshing
## skirt river exits only when exits exist).
static func refresh_authored_water(map_root: Node3D, doc: MapDocument) -> void:
	if not is_instance_valid(map_root):
		return
	var water := map_root.get_node_or_null(AuthoredWater.NODE_NAME) as AuthoredWater
	if water != null and not water.drawn and water.derived:
		var session := map_root.get_node_or_null(^"TerraSession") as TerraSession
		if session != null and session.is_ready():
			var lw := session.water_levels_wet()
			if not lw.is_empty():
				water.levels = lw["levels"]
				water.wet = lw["wet"]
				water.version += 1
				var terrain := map_root.get_node_or_null(^"AuthoredTerrain") as AuthoredTerrain
				if (
					terrain != null
					and (not terrain.river_exits().is_empty() or RiverExitMesh.has_exits(doc))
				):
					terrain.apply_river_exits(
						RiverExitMesh.skirt_parts(
							doc,
							AuthoredTerrain.skirt_width_m(),
							AuthoredTerrain.SKIRT_FADE_M,
							AuthoredTerrain.SKIRT_WOBBLE,
							terrain.river_exits()
						)
					)
				return
	AuthoredWater.refresh_map(map_root, doc)


## Re-bakes the flow map on the map's existing AuthoredWater when rivers exist (after an edit
## changed crossings, structures, or obstacle props that WaterFlowBaker.collect_obstacles reads).
## Skips when AuthoredWater is missing, not drawn (Painted TerraSession), or outside the tree.
func refresh_flow() -> void:
	var e := _editor()
	if e == null or e.document == null or not is_instance_valid(e.map_root):
		return
	if not WaterFlowBaker.has_river(e.document):
		return
	var node := e.map_root.get_node_or_null(AuthoredWater.NODE_NAME) as AuthoredWater
	if node != null and node.drawn and node.is_inside_tree():
		node.request_refresh(e.document)


## True when any obstacle prop asset differs between cell row maps `before` and `after`.
static func has_obstacle_prop_diff(before: Dictionary, after: Dictionary) -> bool:
	for asset_id: String in before:
		if WaterFlowBaker.is_obstacle_asset(asset_id):
			if not after.has(asset_id) or before[asset_id] != after[asset_id]:
				return true
	for asset_id: String in after:
		if WaterFlowBaker.is_obstacle_asset(asset_id) and not before.has(asset_id):
			return true
	return false


## Once per frame (AuthoringEditor.step_height_work): lands a finished worker job, or runs the
## next part of a landing begun on an earlier frame.
func step() -> void:
	if _follow.is_valid():
		if Engine.get_process_frames() != _follow_frame:
			var follow := _follow
			_follow = Callable()
			follow.call()
		return
	if _job.is_empty():
		return
	if int(_job.task) < 0 or WorkerThreadPool.is_task_completed(int(_job.task)):
		_land()


## Lands the landing in progress at once, every part (waiting for its worker).
func finish_work() -> void:
	_at_once = true
	if not _job.is_empty():
		_land()
	while _follow.is_valid():
		var follow := _follow
		_follow = Callable()
		follow.call()
	_at_once = false


## The landing of water the core's derive already put into the document (TerraBridge: the derived
## bodies, the pond mask and the heights, which the height editor lands). The dressing and owners
## are computed (compute()), then the surface, the ground's layers, the wet rocks over `rect`
## (document samples), the followers and the regrowth. Nothing is recorded: `record` (the caller's
## gesture entry; "water_before" set by the caller) gets _finish()'s keys, "bytes" and "landed"
## true as the landing finishes, perhaps frames later. What plays is TerraWaterBodies'. `prior`:
## the dressing before the edit, when the caller has drawn the new bed into it already. `rects`:
## optional tight sub-rects (from TerraBridge.changed_water_region) so scatter regenerates only
## along the changed corridor instead of empty diagonal AABB corners.
func land_external(
	rect: Rect2i, record: Dictionary, prior: Variant = null, rects: Array[Rect2i] = []
) -> void:
	finish_work()
	var spec := {"kind": "external", "region": rect, "rects": rects, "record": record}
	_start(spec, record.get("water_before", {}), prior)


## Waits for a computing landing and drops it, landed or not (the map is closing).
func release() -> void:
	if not _job.is_empty() and int(_job.task) >= 0:
		WorkerThreadPool.wait_for_task_completion(int(_job.task))
	_job = {}
	_follow = Callable()


# ============================================================================
# Computing a landing
# ============================================================================


## A copy of what compute() reads of `doc` (the grid, heights, seed, water bodies and pond
## mask), safe to hand to a worker while `doc` is edited.
static func snapshot_of(doc: MapDocument) -> MapDocument:
	var copy := WaterMeshBuilder.snapshot(doc)
	copy.map_seed = doc.map_seed
	return copy


## The pure half of a landing (see the header) on `snapshot` (snapshot_of()): `spec.kind` is
## "external" (a landing) or "dressing" (a refresh). Fills `out` with "dressing" (the WaterDressing
## field, unless the derive writes it: spec.derived), "owners" (WaterMeshBuilder.sample_owners,
## scoped to the scatter cells covering spec.region when provided), "parts" (microseconds by part)
## and "usec". Touches no Node; safe on any thread.
static func compute(snapshot: MapDocument, spec: Dictionary, out: Dictionary) -> void:
	var started := Time.get_ticks_usec()
	var parts := {}
	var at := Time.get_ticks_usec()
	if not bool(spec.get("derived", false)):
		out["dressing"] = WaterDressing.refresh(snapshot)
	parts["dressing"] = Time.get_ticks_usec() - at
	at = Time.get_ticks_usec()
	if String(spec.kind) != "dressing":
		if spec.has("region"):
			var req: Rect2i = spec.region
			if req.has_area():
				out["owners"] = WaterMeshBuilder.sample_owners(
					snapshot, _owners_scan_region(snapshot, req)
				)
			else:
				out["owners"] = PackedInt32Array()
		else:
			out["owners"] = WaterMeshBuilder.sample_owners(snapshot)
	parts["owners"] = Time.get_ticks_usec() - at
	out["parts"] = parts
	out["usec"] = Time.get_ticks_usec() - started


## Sample rect covering every 10 m scatter cell WaterWetRocks.drop() visits for `region` (grown
## by the shore band), so region-scoped sample_owners() is bit-identical at every queried prop.
static func _owners_scan_region(doc: MapDocument, region: Rect2i) -> Rect2i:
	if not region.has_area():
		return Rect2i()
	var grown := _grow_shore(doc, region)
	if not grown.has_area():
		return Rect2i()
	var world := MaskBrush.sample_rect_to_world(doc, grown)
	var cells := ScatterGenerator.cells_in_bounds(world)
	if cells.is_empty():
		return grown
	var cell_m := ScatterChunker.CHUNK_SIZE_WORLD_UNITS
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for c: Vector2i in cells:
		var p := Vector2(c) * cell_m
		lo = lo.min(p)
		hi = hi.max(p + Vector2(cell_m, cell_m))
	var first := Vector2i(doc.world_to_sample(lo).floor()) - Vector2i.ONE
	var last := Vector2i(doc.world_to_sample(hi).ceil()) + Vector2i.ONE
	return Rect2i(first, last - first + Vector2i.ONE).intersection(
		Rect2i(0, 0, doc.samples_x(), doc.samples_z())
	)


static func _grow_shore(doc: MapDocument, rect: Rect2i) -> Rect2i:
	if not rect.has_area():
		return Rect2i()
	var cell_step := doc.sample_step()
	var shore := WaterDressing.SHORE_FAR_M + WaterDressing.SHORE_NOISE_M + 0.5
	var pad := ceili(shore / minf(cell_step.x, cell_step.y))
	return rect.grow(pad).intersection(Rect2i(0, 0, doc.samples_x(), doc.samples_z()))


## Starts a landing (compute() on a snapshot; see the header). `before` is the water model the
## gesture's undo returns to; `prior` the dressing it returns to (null: the document's now).
func _start(spec: Dictionary, before: Dictionary, prior: Variant = null) -> void:
	var doc := _editor().document
	timings = {}
	spec["derived"] = derived_dressing
	var snapshot := snapshot_of(doc)
	var result := {}
	var job := {
		"task": -1,
		"spec": spec,
		"result": result,
		"before": before,
		"dressing_before": prior if prior is PackedByteArray else doc.water_dressing,
		"started": Time.get_ticks_usec(),
	}
	if use_worker:
		job.task = WorkerThreadPool.add_task(
			func() -> void: compute(snapshot, spec, result), false, "Water landing"
		)
		_job = job
		return
	compute(snapshot, spec, result)
	_job = job
	finish_work()


# ============================================================================
# Landing
# ============================================================================


## Landing the job in _job, first frame (waiting for its worker): the document takes the new wet
## dressing and the water surface's rebuild starts; _settle() and _finish() follow on the next
## frames. A dressing refresh lands whole here (_land_dressing()).
func _land() -> void:
	var job := _job
	_job = {}
	if int(job.task) >= 0:
		WorkerThreadPool.wait_for_task_completion(int(job.task))
	var e := _editor()
	var doc := e.document
	var spec: Dictionary = job.spec
	var result: Dictionary = job.result
	timings["compute"] = int(result.get("usec", 0))
	timings["compute_parts"] = result.get("parts", {})
	timings["landed_after"] = Time.get_ticks_usec() - int(job.get("started", 0))
	if String(spec.kind) == "dressing":
		_land_dressing(spec, result)
		return
	# The shore band reaches past the water's area.
	var region := _grow_shore(doc, spec.region as Rect2i)
	doc.water_dressing = result.get("dressing", doc.water_dressing)
	if is_instance_valid(e.map_root):
		refresh_authored_water(e.map_root, doc)
	_then(_settle.bind(job, region))


## Runs `follow` on the next frame (step()), or at once from finish_work().
func _then(follow: Callable) -> void:
	_follow = follow
	_follow_frame = Engine.get_process_frames()


## Landing, second frame: a frame of its own between the surface and the rest, so the two never
## share one.
func _settle(job: Dictionary, region: Rect2i) -> void:
	timings["settle"] = 0
	_then(_finish.bind(job, region))


## Landing, third frame or the first after the plants' snap has drained: the dressing texture (the
## first water on a map re-plans the ground's layers too), wet rocks, the followers, the scatter
## regeneration, and the caller's record.
func _finish(job: Dictionary, region: Rect2i) -> void:
	var e := _editor()
	var doc := e.document
	if e.heights.snapping():
		if not _at_once:
			_then(_finish.bind(job, region))
			return
		e.heights.work(true)
	var t0 := Time.get_ticks_usec()
	if is_instance_valid(e.terrain):
		e.terrain.refresh_water_dressing()
	timings["dressing_upload"] = Time.get_ticks_usec() - t0
	t0 = Time.get_ticks_usec()
	var before: Dictionary = job.before
	var after := WaterEdit.model_of(doc)
	var derived := bool(job.spec.get("derived", false))
	var dressing_before: PackedByteArray = job.dressing_before
	var columns := doc.samples_x()
	var sample_count := doc.sample_count()
	var packed_before := (
		{"data": PackedByteArray(), "size": 0}
		if derived
		else _pack_dressing_region(dressing_before, columns, sample_count, region)
	)
	var packed_after := (
		{"data": PackedByteArray(), "size": 0}
		if derived
		else _pack_dressing_region(doc.water_dressing, columns, sample_count, region)
	)
	var record := {
		"props_before": {},
		"props_after": {},
		"kept": {},
		"water_before": before,
		"water_after": after,
		"dressing_before": packed_before,
		"dressing_after": packed_after,
		"region": region,
		# Crossings, walls and structures follow their water and banks, in the gesture's entry.
		"crossings": e.crossings.follow(MaskBrush.sample_rect_to_world(doc, region)),
		"walls": e.walls.follow(MaskBrush.sample_rect_to_world(doc, region)),
		"structures": e.structures.follow(MaskBrush.sample_rect_to_world(doc, region)),
	}
	var keep := WaterWetRocks.rule(e, job.result.owners)
	WaterWetRocks.drop(e, region, keep, record)
	var props_bytes := 0
	for cell in record.props_before:
		record.props_after[cell] = e.props.cell_rows(cell).duplicate(true)
		props_bytes += PropRows.rows_bytes(record.props_before[cell]) * 2
	timings["rocks"] = Time.get_ticks_usec() - t0
	t0 = Time.get_ticks_usec()
	var sub_rects: Array = job.spec.get("rects", [])
	if not sub_rects.is_empty():
		for sub: Rect2i in sub_rects:
			var grown := _grow_shore(doc, sub)
			if grown.has_area():
				e.heights.regenerate(grown)
	else:
		e.heights.regenerate(region)
	timings["regenerate"] = Time.get_ticks_usec() - t0
	var bytes := props_bytes
	bytes += WaterEdit.model_bytes(before) + WaterEdit.model_bytes(after)
	bytes += (record.dressing_before.data as PackedByteArray).size()
	bytes += (record.dressing_after.data as PackedByteArray).size()
	var target: Dictionary = job.spec.record
	target.merge(record, true)
	target["bytes"] = bytes
	target["landed"] = true
	e.edited.emit()


## ZSTD-packs only `region` of wet dressing `field` (instead of the whole map).
static func _pack_dressing_region(
	field: PackedByteArray, columns: int, count: int, region: Rect2i
) -> Dictionary:
	if field.is_empty():
		return {"data": PackedByteArray(), "size": 0}
	if not region.has_area() or field.size() != count * WaterDressing.CHANNELS:
		return WaterDressing.pack(field)
	var row_bytes := columns * WaterDressing.CHANNELS
	var width_bytes := region.size.x * WaterDressing.CHANNELS
	var block := PackedByteArray()
	for z in range(region.position.y, region.end.y):
		var src := z * row_bytes + region.position.x * WaterDressing.CHANNELS
		block.append_array(field.slice(src, src + width_bytes))
	return WaterDressing.pack(block)


# ============================================================================
# Elevated WaterLayer, BallisticWaterfall & Priority-Flood Spring/Fill Basin
# ============================================================================


## Triggers a synchronous rebuild of managed elevated WaterLayer & BallisticWaterfall nodes when
## PainterWater is attached to the open map.
func sync_elevated_view() -> void:
	var e := _editor()
	if e == null or not is_instance_valid(e.map_root):
		return
	if e.map_root.has_meta(ELEVATED_SYNC_META):
		var cb: Variant = e.map_root.get_meta(ELEVATED_SYNC_META)
		if cb is Callable and (cb as Callable).is_valid():
			(cb as Callable).call()


## Adds a validated elevated WaterLayer (ribbon or basin) to the document with full undo/redo.
## Returns the assigned positive layer id, or -1 when refused (cap reached or invalid spec).
func add_water_layer(spec: Dictionary) -> int:
	var e := _editor()
	if e == null or e.document == null:
		return -1
	var doc := e.document
	var before := MapWaterIO.water_layers_of(doc)
	if before.size() >= MapWaterIO.MAX_WATER_LAYERS:
		return -1
	var record := spec.duplicate(true)
	if not record.has("id") or int(record.get("id", 0)) <= 0:
		record["id"] = MapWaterIO.next_layer_id(doc)
	if not record.has("layer_index"):
		record["layer_index"] = 1
	if not record.has("depth_m"):
		record["depth_m"] = 0.55
	if not record.has("flow_speed"):
		record["flow_speed"] = 1.0
	if not record.has("energy"):
		record["energy"] = 0.35
	if MapWaterIO.layer_problem(record, doc.extent_m()) != "":
		return -1
	var canonical := MapWaterIO.layer_json(record)
	var after := before.duplicate(true)
	after.append(canonical)
	_apply_water_layers(after)
	if e.history != null:
		(
			e
			. history
			. record(
				{
					"label": "Add elevated water",
					"undo": _apply_water_layers.bind(before),
					"redo": _apply_water_layers.bind(after),
					"bytes": _records_bytes(before) + _records_bytes(after),
				}
			)
		)
	return int(canonical["id"])


## Removes elevated WaterLayer `layer_id` with full undo/redo. False when not found.
func remove_water_layer(layer_id: int) -> bool:
	var e := _editor()
	if e == null or e.document == null:
		return false
	var doc := e.document
	var before := MapWaterIO.water_layers_of(doc)
	var after: Array[Dictionary] = []
	var found := false
	for item: Dictionary in before:
		if int(item.get("id", -1)) == layer_id:
			found = true
		else:
			after.append(item.duplicate(true))
	if not found:
		return false
	_apply_water_layers(after)
	if e.history != null:
		(
			e
			. history
			. record(
				{
					"label": "Remove elevated water",
					"undo": _apply_water_layers.bind(before),
					"redo": _apply_water_layers.bind(after),
					"bytes": _records_bytes(before) + _records_bytes(after),
				}
			)
		)
	return true


## Removes the closest elevated WaterLayer within `max_dist_m` of `world_pos` with undo/redo.
func remove_water_layer_near(world_pos: Vector3, max_dist_m: float = 3.0) -> bool:
	var e := _editor()
	if e == null or e.document == null:
		return false
	var map_xz := e.to_map_xz(world_pos)
	var best_id := -1
	var best_dist := maxf(max_dist_m, 0.25)
	for item: Dictionary in MapWaterIO.water_layers_of(e.document):
		var d := _layer_distance_xz(item, map_xz)
		if d <= best_dist:
			best_dist = d
			best_id = int(item.get("id", -1))
	return remove_water_layer(best_id) if best_id > 0 else false


## Adds a validated BallisticWaterfall to the document with full undo/redo.
## Returns the assigned positive waterfall id, or -1 when refused.
func add_ballistic_waterfall(spec: Dictionary) -> int:
	var e := _editor()
	if e == null or e.document == null:
		return -1
	var doc := e.document
	var before := MapWaterIO.ballistic_waterfalls_of(doc)
	if before.size() >= MapWaterIO.MAX_BALLISTIC_WATERFALLS:
		return -1
	var record := spec.duplicate(true)
	if not record.has("id") or int(record.get("id", 0)) <= 0:
		record["id"] = MapWaterIO.next_waterfall_id(doc)
	if not record.has("launch_speed"):
		record["launch_speed"] = 2.2
	if not record.has("brink_width"):
		record["brink_width"] = 2.4
	if not record.has("energy"):
		record["energy"] = 0.85
	if MapWaterIO.waterfall_problem(record, doc.extent_m()) != "":
		return -1
	var canonical := MapWaterIO.waterfall_json(record)
	var after := before.duplicate(true)
	after.append(canonical)
	_apply_ballistic_waterfalls(after)
	if e.history != null:
		(
			e
			. history
			. record(
				{
					"label": "Add ballistic waterfall",
					"undo": _apply_ballistic_waterfalls.bind(before),
					"redo": _apply_ballistic_waterfalls.bind(after),
					"bytes": _records_bytes(before) + _records_bytes(after),
				}
			)
		)
	return int(canonical["id"])


## Removes BallisticWaterfall `fall_id` with full undo/redo. False when not found.
func remove_ballistic_waterfall(fall_id: int) -> bool:
	var e := _editor()
	if e == null or e.document == null:
		return false
	var doc := e.document
	var before := MapWaterIO.ballistic_waterfalls_of(doc)
	var after: Array[Dictionary] = []
	var found := false
	for item: Dictionary in before:
		if int(item.get("id", -1)) == fall_id:
			found = true
		else:
			after.append(item.duplicate(true))
	if not found:
		return false
	_apply_ballistic_waterfalls(after)
	if e.history != null:
		(
			e
			. history
			. record(
				{
					"label": "Remove ballistic waterfall",
					"undo": _apply_ballistic_waterfalls.bind(before),
					"redo": _apply_ballistic_waterfalls.bind(after),
					"bytes": _records_bytes(before) + _records_bytes(after),
				}
			)
		)
	return true


## Removes the closest BallisticWaterfall brink within `max_dist_m` of `world_pos` with undo/redo.
func remove_ballistic_waterfall_near(world_pos: Vector3, max_dist_m: float = 3.0) -> bool:
	var e := _editor()
	if e == null or e.document == null:
		return false
	var map_xz := e.to_map_xz(world_pos)
	var best_id := -1
	var best_dist := maxf(max_dist_m, 0.25)
	for item: Dictionary in MapWaterIO.ballistic_waterfalls_of(e.document):
		var b: Array = item.get("brink", [])
		if b.size() != 3:
			continue
		var d := map_xz.distance_to(Vector2(float(b[0]), float(b[2])))
		if d <= best_dist:
			best_dist = d
			best_id = int(item.get("id", -1))
	return remove_ballistic_waterfall(best_id) if best_id > 0 else false


## Runs deterministic Priority-Flood spring/basin filling from `world_pos` on the document's
## heightfield. On active TerraSession maps, commits the flooded basin contour as a TerraCore.POND
## (or POND_DABS for sub-1 m^2 pits) gesture through TerraEditor so PainterWaterField renders live
## water tiles, TerraBridge.swap_water() persists it across subsequent edits & reloads, and
## AuthoringHistory records a 0 B ground.before undo/redo step. On legacy non-TerraSession maps,
## writes directly to `doc.water_bodies` & `doc.pond_mask` with WaterEdit undo/redo.
## Returns the full WaterHydrology result dict augmented with `body_id` (> 0 when flooded, else -1)
## and `prim_id` (> 0 on TerraSession).
func fill_spring_basin(
	world_pos: Vector3,
	max_depth_m: float = 0.0,
	depth_class: int = WaterBody.Depth.WAIST,
	max_area_cells: int = 0
) -> Dictionary:
	var e := _editor()
	if e == null or e.document == null:
		return {"valid": false, "has_basin": false, "body_id": -1}
	finish_work()
	var doc := e.document
	var te := e.terra
	var use_terra := te != null and te.active()
	if use_terra:
		te.prepare_gesture()
	var seed_xz := e.to_map_xz(world_pos)
	var solved := WaterHydrology.solve_on_document(doc, seed_xz, max_depth_m, max_area_cells)
	solved["body_id"] = -1
	solved["prim_id"] = -1
	if not bool(solved.get("valid", false)) or not bool(solved.get("has_basin", false)):
		return solved

	if use_terra:
		if not TerraWaterTools.fits(doc, 0, 1):
			return solved
		var depth_m: float = WaterBody.DEPTH_M[clampi(depth_class, 0, WaterBody.DEPTH_M.size() - 1)]
		var outline := _trace_flooded_outline(doc, solved)
		var kind := TerraCore.POND
		var data := PackedFloat32Array()
		if outline.size() >= 3 and absf(PondOutline.area(outline)) >= PondOutline.MIN_AREA_M2:
			data = PackedFloat32Array([depth_m]) + PondOutline.floats(outline)
		else:
			var bounds: Rect2i = solved.get("bounds", Rect2i())
			var world_rect := MaskBrush.sample_rect_to_world(doc, bounds)
			var center := world_rect.get_center()
			var rad := maxf(maxf(world_rect.size.x, world_rect.size.y) * 0.5, 0.5)
			kind = TerraCore.POND_DABS
			data = PackedFloat32Array([depth_m, center.x, center.y, center.x, center.y, rad])
		te.begin_gesture()
		var prim_id := te.edit({"op": "add", "kind": kind, "data": data})
		if prim_id < 0:
			te.end_gesture("Fill spring basin")
			return solved
		te.end_gesture("Fill spring basin")
		solved["prim_id"] = prim_id
		solved["body_id"] = prim_id
		return solved

	if doc.water_bodies.size() >= MapDocument.MAX_WATER_BODIES:
		return solved
	var body_id := doc.next_water_id()
	if body_id < 1 or body_id > WaterBody.MAX_ID:
		return solved
	var before_model := WaterEdit.model_of(doc)
	var before_dressing := doc.water_dressing.duplicate()

	var surface_y := float(solved["surface_y"])
	var pond := WaterBody.pond(body_id, depth_class as WaterBody.Depth, surface_y)
	doc.water_bodies.append(pond)
	var count := doc.sample_count()
	var mask := doc.pond_mask.duplicate()
	if mask.size() != count:
		mask = PackedByteArray()
		mask.resize(count)
	var flooded: PackedByteArray = solved["flooded_mask"]
	for i in mini(count, flooded.size()):
		if flooded[i] != 0:
			mask[i] = body_id
	doc.pond_mask = mask
	doc.water_dressing = WaterDressing.refresh(doc)
	if is_instance_valid(e.terrain):
		e.terrain.refresh_water_dressing()
	if is_instance_valid(e.map_root):
		AuthoredWater.refresh_map(e.map_root, doc)

	var after_model := WaterEdit.model_of(doc)
	var after_dressing := doc.water_dressing.duplicate()
	if e.history != null:
		var packed_before := WaterDressing.pack(before_dressing)
		var packed_after := WaterDressing.pack(after_dressing)
		(
			e
			. history
			. record(
				{
					"label": "Fill spring basin",
					"undo": _apply_water_model.bind(before_model, packed_before),
					"redo": _apply_water_model.bind(after_model, packed_after),
					"bytes":
					(
						WaterEdit.model_bytes(before_model)
						+ WaterEdit.model_bytes(after_model)
						+ (packed_before.data as PackedByteArray).size()
						+ (packed_after.data as PackedByteArray).size()
					),
				}
			)
		)
	e.edited.emit()
	solved["body_id"] = body_id
	return solved


## Traces the outer CCW contour polygon (map-frame XZ) of `solved["flooded_mask"]` at
## `surface_y - h == 0` via Marching Squares + Douglas-Peucker simplification for TerraCore.POND.
static func _trace_flooded_outline(doc: MapDocument, solved: Dictionary) -> PackedVector2Array:
	var bounds: Rect2i = solved.get("bounds", Rect2i())
	var flooded: PackedByteArray = solved.get("flooded_mask", PackedByteArray())
	var nx := doc.samples_x()
	var nz := doc.samples_z()
	if not bounds.has_area() or flooded.size() < nx * nz or doc.heights.size() < nx * nz:
		return PackedVector2Array()
	var x0 := maxi(bounds.position.x - 1, 0)
	var z0 := maxi(bounds.position.y - 1, 0)
	var x1 := mini(bounds.end.x + 1, nx)
	var z1 := mini(bounds.end.y + 1, nz)
	var w := x1 - x0
	var h := z1 - z0
	if w < 2 or h < 2:
		return PackedVector2Array()
	var surface_y := float(solved.get("surface_y", 0.0))
	var field := PackedFloat32Array()
	field.resize(w * h)
	var heights := doc.heights
	for lz in h:
		var gz := z0 + lz
		var g_row := gz * nx
		var l_row := lz * w
		for lx in w:
			var idx := g_row + x0 + lx
			var d := surface_y - heights[idx]
			field[l_row + lx] = maxf(d, 1e-4) if flooded[idx] != 0 else minf(d, -1e-4)

	var links := {}
	var points := {}
	for j in h - 1:
		for i in w - 1:
			var c := j * w + i
			var v := [field[c], field[c + 1], field[c + w + 1], field[c + w]]
			var case_id := 0
			for k in 4:
				if float(v[k]) > 0.0:
					case_id |= 1 << k
			if case_id == 0 or case_id == 15:
				continue
			var keys := [2 * c, 2 * (c + 1) + 1, 2 * (c + w), 2 * c + 1]
			var pairs := _ms_case_pairs(
				case_id, (float(v[0]) + float(v[1]) + float(v[2]) + float(v[3])) * 0.25 > 0.0
			)
			for pair: Vector2i in pairs:
				for edge: int in [pair.x, pair.y]:
					if not points.has(keys[edge]):
						points[keys[edge]] = _ms_edge_world(doc, x0, z0, edge, i, j, v)
				if not links.has(keys[pair.x]):
					links[keys[pair.x]] = []
				if not links.has(keys[pair.y]):
					links[keys[pair.y]] = []
				(links[keys[pair.x]] as Array).append(keys[pair.y])
				(links[keys[pair.y]] as Array).append(keys[pair.x])

	var loops: Array = []
	var seen := {}
	for start: int in links:
		if seen.has(start):
			continue
		var loop := PackedVector2Array()
		var prev := -1
		var at := start
		while not seen.has(at):
			seen[at] = true
			loop.append(points[at])
			var next := -1
			for nb: int in links[at]:
				if nb != prev and not seen.has(nb):
					next = nb
					break
			if next < 0:
				break
			prev = at
			at = next
		if loop.size() >= 3:
			loops.append(loop)

	var best := PondOutline.largest(loops)
	if best.is_empty():
		return best
	if PondOutline.area(best) < 0.0:
		best.reverse()
	return PondOutline.simplify(best, PondOutline.SIMPLIFY_M)


static func _ms_case_pairs(case_id: int, center_in: bool) -> Array[Vector2i]:
	match case_id:
		1, 14:
			return [Vector2i(3, 0)]
		2, 13:
			return [Vector2i(0, 1)]
		3, 12:
			return [Vector2i(3, 1)]
		4, 11:
			return [Vector2i(1, 2)]
		6, 9:
			return [Vector2i(0, 2)]
		7, 8:
			return [Vector2i(3, 2)]
		5:
			return (
				[Vector2i(3, 2), Vector2i(0, 1)] if center_in else [Vector2i(3, 0), Vector2i(1, 2)]
			)
		10:
			return (
				[Vector2i(3, 0), Vector2i(1, 2)] if center_in else [Vector2i(3, 2), Vector2i(0, 1)]
			)
	return []


static func _ms_edge_world(
	doc: MapDocument, x0: int, z0: int, edge: int, i: int, j: int, v: Array
) -> Vector2:
	var corners := [Vector2(i, j), Vector2(i + 1, j), Vector2(i + 1, j + 1), Vector2(i, j + 1)]
	var ends := [[0, 1], [1, 2], [3, 2], [0, 3]]
	var a: int = ends[edge][0]
	var b: int = ends[edge][1]
	var fa: float = v[a]
	var fb: float = v[b]
	var t := clampf(fa / (fa - fb), 0.0, 1.0) if absf(fa - fb) > 1e-9 else 0.5
	var p := (corners[a] as Vector2).lerp(corners[b] as Vector2, t)
	return doc.sample_to_world(Vector2(float(x0) + p.x, float(z0) + p.y))


func _apply_water_layers(layers: Array[Dictionary]) -> void:
	var e := _editor()
	if e == null or e.document == null:
		return
	MapWaterIO.set_water_layers(e.document, layers)
	sync_elevated_view()
	e.edited.emit()


func _apply_ballistic_waterfalls(falls: Array[Dictionary]) -> void:
	var e := _editor()
	if e == null or e.document == null:
		return
	MapWaterIO.set_ballistic_waterfalls(e.document, falls)
	sync_elevated_view()
	e.edited.emit()


func _apply_water_model(model: Dictionary, packed_dressing: Dictionary) -> void:
	var e := _editor()
	if e == null or e.document == null:
		return
	var doc := e.document
	var bodies: Array[WaterBody] = []
	for body: WaterBody in model.get("bodies", []):
		bodies.append(body.copy())
	doc.water_bodies = bodies
	var pond_size := int(model.get("pond_size", 0))
	var packed_mask: PackedByteArray = model.get("pond_mask", PackedByteArray())
	if pond_size > 0 and not packed_mask.is_empty():
		doc.pond_mask = packed_mask.decompress(pond_size, WaterEdit.COMPRESSION)
	else:
		doc.pond_mask = PackedByteArray()
	var d_size := int(packed_dressing.get("size", 0))
	var d_data: PackedByteArray = packed_dressing.get("data", PackedByteArray())
	if d_size > 0 and not d_data.is_empty():
		doc.water_dressing = d_data.decompress(d_size, WaterEdit.COMPRESSION)
	else:
		doc.water_dressing = PackedByteArray()
	if is_instance_valid(e.terrain):
		e.terrain.refresh_water_dressing()
	if is_instance_valid(e.map_root):
		AuthoredWater.refresh_map(e.map_root, doc)
	e.edited.emit()


static func _layer_distance_xz(item: Dictionary, p: Vector2) -> float:
	if String(item.get("kind", "")) == "basin":
		var c: Array = item.get("center", [])
		if c.size() != 2:
			return INF
		var r := maxf(float(item.get("radius_x", 0.5)), float(item.get("radius_z", 0.5)))
		return maxf(p.distance_to(Vector2(float(c[0]), float(c[1]))) - r, 0.0)
	var pts: Array = item.get("points", [])
	if pts.size() < 2:
		return INF
	var best := INF
	var hw := float(item.get("half_width_m", 1.0))
	for k in pts.size() - 1:
		var pa: Array = pts[k]
		var pb: Array = pts[k + 1]
		if pa.size() != 2 or pb.size() != 2:
			continue
		var a := Vector2(float(pa[0]), float(pa[1]))
		var b := Vector2(float(pb[0]), float(pb[1]))
		var ab := b - a
		var len2 := ab.length_squared()
		var t := clampf((p - a).dot(ab) / len2, 0.0, 1.0) if len2 > 1e-6 else 0.0
		best = minf(best, maxf(p.distance_to(a + ab * t) - hw, 0.0))
	return best


static func _records_bytes(records: Array[Dictionary]) -> int:
	return JSON.stringify(records).to_utf8_buffer().size()
