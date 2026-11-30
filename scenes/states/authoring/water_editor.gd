class_name WaterEditor
extends RefCounted

## AuthoringEditor's water edits (phase 4, P4-3; the Water tool, P4-4, calls them through
## `AuthoringEditor.water`): carving a river, painting a pond, erasing water. It owns the
## pond and erase strokes in progress and shares the ground machinery of sculpt strokes
## (HeightEditor: the height queue, the per-frame snap of plants and props, rock keeping, the
## scatter regeneration) and the editor's history, reaching into the editor for them: it is
## part of the editor, split out only to keep one class a readable size. Frames: world in,
## document inside, as the editor. Summary and the rules: docs/systems/water.md (Carving).
##
## Each operation is one history entry: the heights diff (HeightStroke.lower_to, a one-shot
## carve recorded like a dab), the water model before and after (WaterEdit.model_of), the wet
## dressing before and after, the props cells it changed, the rocks it kept and the crossings
## that followed it (CrossingEditor.follow, P4b-2); undo and redo put either side back
## exactly (apply_edit(), which a live edit calls too).
##
## The heavy, pure half of an edit (P4-4) runs in compute() on a snapshot of the document:
## the carve's goal heights (WaterCarve), the wet dressing of the result (WaterDressing) and
## which body owns each sample (for the rock rule). With `use_worker` (the Water tool) it runs
## on a WorkerThreadPool task and the document is untouched until the result lands; without
## (tests, probes) it runs at once on this thread. Either way the same function computes it
## and _land() applies it the same way, so the result is identical. Landing is split over
## three frames so none holds the main thread long: the document and the ground (heights, the
## terrain's chunks, collision and plant snapping; the water surface's own rebuild is started
## on its worker), then the terrain's settle (its rule fields), then the rest (the dressing
## texture, rocks, the scatter regeneration and the history entry). While an edit is
## computing or landing (is_working()), AuthoringEditor.has_height_work() is true, so a save
## or an autosave waits, and finish_work() (from AuthoringEditor.finish_height_work(), which
## every other edit and undo call first) lands it at once. A river carved or a re-fit pressed
## while the previous edit still computes is a press (GroundPresses, card noblock4): it waits and
## starts on the first frame after that edit has landed, instead of finishing it on the main
## thread. A pond or erase stroke still finishes it at its press (a held stroke cannot wait).

## A conditioned pond edit, or a river stroke, landed: what its plan said (WaterHints records,
## possibly none). The compute runs on a worker, so the tool listens and says it once it is true.
signal pond_hints_landed(hints: Array)
signal river_hints_landed(hints: Array)

## What carve_river() returns for a river that waits for the edit before it: not an id yet, not a
## refusal (as StructureEditor.QUEUED).
const QUEUED := 0

## Why the last carve_river() or paint_pond_begin() made nothing (last_refusal), for the tool.
const REFUSED_NO_CARVE := &"no_carve"
const REFUSED_SHORT := &"short"
const REFUSED_FULL := &"full"
const REFUSED_IN_WATER := &"in_water"
## The plan refused the stroke whole (it could not hold water); last_hints says why.
const REFUSED_PLAN := &"plan"

## Why the last carve_river() or paint_pond_begin() made nothing (REFUSED_*), or &"".
var last_refusal: StringName = &""
## What the last carve_river() or refit_water() said about its conditioning: WaterHints records
## ({"kind", "pos" (map XZ), "fixes", "detail"}; they are said, never blocking), and the plan's
## report (WaterEdit.plan_river: "max_disp", "max_cut", "level_moved", "blocked").
var last_hints: Array = []
var last_report: Dictionary = {}
## True: compute() runs on a worker (the Water tool). False: on this thread (tests, probes).
var use_worker: bool = false
## True while the derive writes the wet dressing (TerraBridge.land_wet): jobs keep the document's.
var derived_dressing := false
## Microseconds of the last water edit's parts (main thread, and the worker's "compute").
var timings: Dictionary = {}
## A pond stroke in progress: {"id", "depth", "before": WaterEdit.model_of(), "rect": Rect2i
## of samples painted}, or {}.
var _pond: Dictionary = {}
## A water erase in progress: {"before", "touched": river id -> true (whole reaches), "shrunk":
## pond id -> true, "area": Rect2 map XZ swept}, or {}.
var _erase: Dictionary = {}
## The edit computing or waiting to land: {"task" (-1: computed on this thread), "spec",
## "result", "before": the water model before, "dressing_before"}, or {}.
var _job: Dictionary = {}
## The second half of a landed edit (Callable), run by step() on a later frame, or none.
var _follow: Callable = Callable()
var _follow_frame: int = -1
## Whether finish_work() is landing the edit (every part at once) rather than step() frame by frame.
var _at_once := false
## The editor (weak: it owns this object).
var _owner: WeakRef = null


static func create(editor: AuthoringEditor) -> WaterEditor:
	var water := WaterEditor.new()
	water._owner = weakref(editor)
	return water


func _editor() -> AuthoringEditor:
	return _owner.get_ref() as AuthoringEditor


## True when water can be carved (a river or a pond): the map's ground is an AuthoredTerrain.
## Erasing water needs no carving and works on any map with water.
func can_carve() -> bool:
	return _editor().can_sculpt()


## True while a pond or erase stroke is in progress.
func is_stroking() -> bool:
	return not _pond.is_empty() or not _erase.is_empty()


## True while an edit is computing on a worker or still landing (see the header).
func is_working() -> bool:
	return not _job.is_empty() or _follow.is_valid()


## True while an edit's or a refresh's worker is still computing (finish_work() would wait for it):
## TerraEditor lands its next landing only once it is not (card terraform-p2-noblock).
func is_computing() -> bool:
	return (
		not _job.is_empty()
		and int(_job.task) >= 0
		and not WorkerThreadPool.is_task_completed(int(_job.task))
	)


## Carves a river along `points` (world XZ as Vector2(x, z), upstream first: the water flows
## toward the last point) with a half-width per point (`half_widths`, world metres; one
## value for all points works too), of depth class `depth_class` and flow `speed`: the line
## is split into flat reaches (WaterEdit.plan_river; an end in existing water joins it), their
## channel is carved (WaterCarve), the water, its dressing and flow are refreshed and the
## plants regrow around it; one history entry. Points past the map edge are not carved: the
## river's ends there keep them as their course into the ground skirt (RiverExits.split_line,
## attach; WaterBody.beyond). Returns the id of the first (upstream) reach,
## or -1 when nothing was made (the map cannot be carved, the line is too short or lies in
## water, or the document is full). With use_worker the carve lands on a later frame. QUEUED
## while it waits for the edit before it (see the header).
func carve_river(
	points: PackedVector2Array,
	half_widths: PackedFloat32Array,
	depth_class: WaterBody.Depth,
	speed: float = WaterBody.DEFAULT_SPEED
) -> int:
	var e := _editor()
	if not e.presses.is_running():
		var press := carve_river.bind(points.duplicate(), half_widths.duplicate(), depth_class, speed)
		return e.presses.run(press, QUEUED)
	_prepare()
	last_refusal = &""
	last_hints = []
	last_report = {}
	if not can_carve():
		last_refusal = REFUSED_NO_CARVE
		return -1
	if points.size() < 2:
		last_refusal = REFUSED_SHORT
		return -1
	var doc := e.document
	var line := PackedVector2Array()
	for p in points:
		line.append(e.to_map_xz(Vector3(p.x, 0.0, p.y)))
	var widths := PackedFloat32Array()
	for w in half_widths:
		widths.append(w / e.map_scale())
	if widths.size() == 1:
		var only := widths[0]
		widths.resize(line.size())
		widths.fill(only)
	# A line drawn on past the map edge (P6-1): the water and the carve are the part on the map;
	# the points past it become the river's course into the skirt (RiverExits).
	var split := RiverExits.split_line(
		line, widths, doc.extent_m() * 0.5, AuthoredTerrain.skirt_width_m()
	)
	line = split.inside
	widths = split.widths
	if line.size() < 2:
		last_refusal = REFUSED_SHORT
		return -1
	var report := {}
	var bodies := WaterEdit.plan_river(doc, line, widths, depth_class, speed, true, report)
	last_report = report
	last_hints = report.get("hints", [])
	if bodies.is_empty():
		if report.has("refused"):
			# The conditioner refused it whole (too short to hold water): nothing is carved.
			last_refusal = REFUSED_PLAN
			return -1
		var joined: PackedVector2Array = WaterEdit.join_line(doc, line, widths)[0]
		last_refusal = REFUSED_IN_WATER if joined.size() < 2 else REFUSED_FULL
		return -1
	RiverExits.attach(bodies, split)
	var spec := {"kind": "river", "label": "Carve river", "bodies": bodies}
	if not (report.get("rest", []) as Array).is_empty():
		# The line crossed a rise: its other parts land after this one, in the same entry.
		spec.merge({"rest": report.rest, "depth": depth_class, "speed": speed})
	_start(spec, WaterEdit.model_of(doc))
	return bodies[0].id


## Re-fits the map's stored water (WaterRefit: the tree solved, water only lowered, the strokes
## carved again, so a climbing stroke is cut through, never turned round), one history entry; its
## last_hints name the strokes cut through. The plan-time conditioning of carve_river() reaches a
## stored map only through this. False when the map cannot be carved or has no rivers.
func refit_water() -> bool:
	var e := _editor()
	if not e.presses.is_running():
		return e.presses.run(refit_water, true)
	_prepare()
	last_refusal = &""
	last_hints = []
	last_report = {}
	if not can_carve():
		last_refusal = REFUSED_NO_CARVE
		return false
	var has_river := false
	for body in e.document.water_bodies:
		has_river = has_river or body.is_river()
	if not has_river:
		return false
	_start({"kind": "refit", "label": "Re-fit water"}, WaterEdit.model_of(e.document))
	return true


## Starts painting a pond of depth class `depth_class`, pressed at world point `at`: a press
## inside a pond extends it (and gives it this depth), elsewhere a new pond begins. Dabs
## (paint_pond_dab, or the editor's stroke_dab) mark its area on the sample grid;
## paint_pond_end (or end_stroke) sets its level from the lowest ground on its rim, carves the
## basin and fills it. False when the map cannot be carved or holds MAX_WATER_BODIES bodies.
func paint_pond_begin(depth_class: WaterBody.Depth, at: Vector3) -> bool:
	var e := _editor()
	_prepare()
	last_refusal = &""
	if not can_carve():
		last_refusal = REFUSED_NO_CARVE
		return false
	var doc := e.document
	last_hints = []
	var id := WaterEdit.pond_id_at(doc, e.to_map_xz(at))
	var full := doc.water_bodies.size() >= MapDocument.MAX_WATER_BODIES
	if id <= 0 or (full and doc.water_body(id) == null):
		last_refusal = REFUSED_FULL
		return false
	var before := WaterEdit.model_of(doc)
	if doc.pond_mask.size() != doc.sample_count():
		var mask := PackedByteArray()
		mask.resize(doc.sample_count())
		doc.pond_mask = mask
	_pond = {"id": id, "depth": depth_class, "before": before, "rect": Rect2i()}
	# Extending a pond: its basin is carved again as one shape at no lower a level than
	# before (compute()), so the stroke needs the area and level it had.
	var existing := doc.water_body(id)
	if existing != null:
		_pond["old_area"] = doc.pond_mask.duplicate()
		_pond["old_level"] = existing.level_m
	return true


## Marks the capsule from `from` to `to` (world) of world radius `radius` as the pond's area
## (samples of no other pond).
func paint_pond_dab(from: Vector3, to: Vector3, radius: float) -> void:
	if _pond.is_empty():
		return
	var e := _editor()
	var rect := WaterEdit.stamp(
		e.document,
		e.document.pond_mask,
		e.to_map_xz(from),
		e.to_map_xz(to),
		radius / e.map_scale(),
		int(_pond.id),
		PackedByteArray([0])
	)
	_pond.rect = MaskBrush.merge_rect(_pond.rect, rect)


## The pond stroke in progress: its id, or -1.
func pond_in_progress() -> int:
	return int(_pond.get("id", -1))


## Ends the pond stroke: level, basin carve, water, dressing, plants; one history entry.
## False when the stroke painted nothing.
func paint_pond_end() -> bool:
	var pond := _pond
	_pond = {}
	if pond.is_empty():
		return false
	var doc := _editor().document
	var painted: Rect2i = pond.rect
	if not painted.has_area():
		WaterEdit.apply_model(doc, pond.before)
		return false
	var spec := {
		"kind": "pond",
		"label": "Paint pond",
		"id": int(pond.id),
		"depth": pond.depth,
		"rect": painted,
			"condition": WaterEdit.conditioning_enabled,
	}
	if pond.has("old_area"):
		spec["old_area"] = pond.old_area
		spec["old_level"] = pond.old_level
	_start(spec, pond.before)
	return true


## Starts erasing water: dabs (erase_water_dab, or stroke_dab) remove pond area under the
## brush and mark the river reaches it touches; erase_water_end (or end_stroke) drops those
## reaches whole, drops emptied ponds and settles shrunk ones to their new rim. The ground
## stays as carved. False when the map has no water.
func erase_water_begin() -> bool:
	var doc := _editor().document
	_prepare()
	if doc.water_bodies.is_empty():
		return false
	_erase = {"before": WaterEdit.model_of(doc), "touched": {}, "shrunk": {}, "area": Rect2()}
	return true


## Erases the water under the capsule from `from` to `to` (world) of world radius `radius`.
func erase_water_dab(from: Vector3, to: Vector3, radius: float) -> void:
	if _erase.is_empty():
		return
	var e := _editor()
	var a := e.to_map_xz(from)
	var b := e.to_map_xz(to)
	var r := radius / e.map_scale()
	var any_pond := PackedByteArray()
	for id in range(1, WaterBody.MAX_ID + 1):
		any_pond.append(id)
	WaterEdit.stamp(e.document, e.document.pond_mask, a, b, r, 0, any_pond, _erase.shrunk)
	WaterEdit.touch_rivers(e.document, _erase.touched, a, b, r)
	var swept := Rect2(a, Vector2.ZERO).expand(b).grow(r)
	var area: Rect2 = _erase.area
	_erase.area = swept if not area.has_area() else area.merge(swept)


## The river reaches the erase in progress will remove (their bodies), for the tool's preview.
func erase_touched() -> Array[WaterBody]:
	var out: Array[WaterBody] = []
	if _erase.is_empty():
		return out
	for body in _editor().document.water_bodies:
		if (_erase.touched as Dictionary).has(body.id):
			out.append(body)
	return out


## Ends the water erase; one history entry. False when nothing was erased.
func erase_water_end() -> bool:
	var erase := _erase
	_erase = {}
	if erase.is_empty():
		return false
	var doc := _editor().document
	var touched: Dictionary = erase.touched
	var shrunk: Dictionary = erase.shrunk
	if touched.is_empty() and shrunk.is_empty():
		return false
	var removed: Array[WaterBody] = []
	for body in doc.water_bodies:
		if touched.has(body.id):
			removed.append(body)
	var area: Rect2 = erase.area
	var rivers := WaterEdit.rivers_bounds(removed, WaterGeometry.RIVER_BANK_M)
	if rivers.has_area():
		area = area.merge(rivers) if area.has_area() else rivers
	_start(
		{
			"kind": "erase",
			"label": "Erase water",
			"touched": touched,
			"shrunk": shrunk,
			"area": area,
		},
		erase.before
	)
	return true


## Forwards the editor's generic stroke calls to the pond or erase stroke in progress.
func dab(from: Vector3, to: Vector3, radius: float) -> void:
	if not _pond.is_empty():
		paint_pond_dab(from, to, radius)
	elif not _erase.is_empty():
		erase_water_dab(from, to, radius)


func end_stroke() -> bool:
	return paint_pond_end() if not _pond.is_empty() else erase_water_end()


## Abandons a pond or water erase stroke, putting the water model back.
func cancel_stroke() -> void:
	var stroke := _pond if not _pond.is_empty() else _erase
	_pond = {}
	_erase = {}
	if not stroke.is_empty():
		WaterEdit.apply_model(_editor().document, stroke.before)


## The wet dressing and the water surface from the document as it is now (a sculpt stroke on a
## map with water; its undo and redo), then `then` (optional): the stroke's rock keeping and
## regeneration, which read the new dressing. With use_worker (P4-5) the dressing is computed on a
## worker from a snapshot, like an edit's, and lands on a later frame (step(), or at once from
## finish_work()); it cost the main thread 110-175 ms on a 150 ft map. No water: `then` at once.
func refresh(then: Callable = Callable()) -> void:
	finish_work()
	var doc := _editor().document
	if doc.water_bodies.is_empty():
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
		AuthoredWater.refresh_map(e.map_root, e.document)
	timings["dressing_upload"] = Time.get_ticks_usec() - t0
	var then: Callable = spec.then
	if then.is_valid():
		then.call()


## Once per frame (AuthoringEditor.step_height_work): lands a finished worker edit, or runs
## the second half of one landed on an earlier frame.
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


## Lands the edit in progress at once, every part (waiting for its worker).
func finish_work() -> void:
	_at_once = true
	if not _job.is_empty():
		_land()
	while _follow.is_valid():
		var follow := _follow
		_follow = Callable()
		follow.call()
	_at_once = false


## The landing of water another writer already put into the document (TerraBridge, the core's
## derived bodies and pond mask; card terraform-p2-bridge-water): _land(), _settle() and _finish()
## without the plan and the carve (the height editor lands the bridge's heights). The dressing and
## owners are computed as an edit's, then the surface, the ground's layers, the wet rocks over
## `rect` (document samples), the followers and the regrowth. Nothing is recorded: `record` (the
## caller's gesture entry; "water_before" set by the caller) gets _finish()'s keys, "bytes" and
## "landed" true as the landing finishes, perhaps frames later. What plays is TerraWaterBodies'.
## `prior`: the dressing before the edit, when the caller has drawn the new bed into it already.
func land_external(rect: Rect2i, record: Dictionary, prior: Variant = null) -> void:
	finish_work()
	var spec := {"kind": "external", "label": "", "region": rect, "record": record}
	_start(spec, record.get("water_before", {}), prior)


## Waits for a computing edit and drops it, landed or not (the map is closing).
func release() -> void:
	if not _job.is_empty() and int(_job.task) >= 0:
		WorkerThreadPool.wait_for_task_completion(int(_job.task))
	_job = {}
	_follow = Callable()


## Ends whatever is in progress before a water edit, so it starts from settled ground.
func _prepare() -> void:
	var e := _editor()
	e.commit_prop_edit()
	if e.is_stroking():
		e.end_stroke()
	e.finish_height_work()


# ============================================================================
# Computing an edit
# ============================================================================


## A copy of what compute() reads of `doc` (the grid, heights, seed, water bodies and pond
## mask), safe to hand to a worker while `doc` is edited.
static func snapshot_of(doc: MapDocument) -> MapDocument:
	var copy := WaterMeshBuilder.snapshot(doc)
	copy.map_seed = doc.map_seed
	return copy


## The pure half of an edit (see the header) on `snapshot` (snapshot_of(), consumed: it ends
## as the document after the edit): `spec` says which ({"kind": "river", "bodies"}, {"kind":
## "pond", "id", "depth"} or {"kind": "erase", "touched", "shrunk"}). Fills `out` with
## "goals" (WaterCarve goals, river and pond), "level" (pond), "bodies" (erase), "dressing"
## (WaterDressing field after the edit), "owners" (WaterMeshBuilder.sample_owners after it)
## and "usec". Touches no Node; safe on any thread.
static func compute(snapshot: MapDocument, spec: Dictionary, out: Dictionary) -> void:
	var started := Time.get_ticks_usec()
	# Microseconds by part ("parts": a river's goals, lower and rest, and every edit's dressing and
	# owners), for measurement (the press bench, card noblock5).
	var parts := {}
	match String(spec.kind):
		"river":
			var bodies: Array[WaterBody] = spec.bodies
			# The reaches' fall flags (WaterFalls.fall_flags, P4c-2) come from the bodies inside
			# river_goals, so the worker and the synchronous carve read the same ones.
			var rest: Array = spec.get("rest", [])
			var before := PackedFloat32Array() if rest.is_empty() else snapshot.heights.duplicate()
			var goals := WaterCarve.river_goals(snapshot, bodies, snapshot.heights)
			out["goals"] = goals
			parts["goals"] = Time.get_ticks_usec() - started
			var t := Time.get_ticks_usec()
			lower(snapshot, goals)
			snapshot.water_bodies = WaterEdit.with_bodies(snapshot, bodies)
			parts["lower"] = Time.get_ticks_usec() - t
			if not rest.is_empty():
				t = Time.get_ticks_usec()
				_compute_rest(snapshot, spec, before, out)
				parts["rest"] = Time.get_ticks_usec() - t
		"pond":
			var id: int = spec.id
			var conditioned := bool(spec.get("condition", false))
			# A conditioned pond dug over a stream takes the stream's level, not its bed's (a
			# junction: WaterGeometry.pond_rim_level's `water`).
			var water := WaterGeometry.levels(snapshot) if conditioned else PackedFloat32Array()
			var level := WaterGeometry.pond_rim_level(snapshot, id, PackedByteArray(), -INF, water)
			if spec.has("old_area"):
				level = extended_pond_level(snapshot, id, spec.old_area, float(spec.old_level))
			var body := WaterBody.pond(id, spec.depth, level)
			snapshot.water_bodies = _with_pond(snapshot, body)
			var fit: GDScript = null
			if bool(spec.get("condition", false)):
				# The pond conditioner (WaterPondFit): the level may meet a stream end below
				# it (never rise), and stream ends beside the pond are joined to it.
				fit = load(WaterEdit.POND_FIT_PATH)
				var fitted: float = fit.fit_level(snapshot, body, out)
				if fitted != level:
					level = fitted
					body = WaterBody.pond(id, spec.depth, level)
					snapshot.water_bodies = _with_pond(snapshot, body)
			var goals := WaterCarve.pond_goals(snapshot, body, snapshot.heights)
			out["level"] = level
			lower(snapshot, goals)
			var joined: Dictionary = {}
			var hints: Array = []
			if fit != null:
				joined = fit.join_ends(snapshot, body)
				out["moved"] = joined.moved
				out["undone"] = joined.get("undone", false)
				out["guard"] = joined.get("guard", {})
				hints = joined.hints
				goals = fit.merge_goals(goals, joined.goals)
				out["joined"] = joined.joined
			out["goals"] = goals
			out["bodies"] = snapshot.water_bodies
			out["hints"] = hints
		"erase":
			var bodies := WaterEdit.erased_bodies(snapshot, spec.touched, spec.shrunk)
			out["bodies"] = bodies
			snapshot.water_bodies = bodies
		"refit":
			var before := snapshot.heights
			var fit := WaterEdit.refit_document(snapshot)
			var bodies: Array[WaterBody] = []
			bodies.assign(fit.bodies)
			out["bodies"] = bodies
			out["hints"] = fit.hints
			out["goals"] = (
				load(WaterEdit.REFIT_PATH).goals_between(before, fit.heights, snapshot.samples_x())
			)
			snapshot.water_bodies = bodies
			snapshot.heights = fit.heights
	var at := Time.get_ticks_usec()
	if not bool(spec.get("derived", false)):
		out["dressing"] = WaterDressing.refresh(snapshot)
	parts["dressing"] = Time.get_ticks_usec() - at
	at = Time.get_ticks_usec()
	if String(spec.kind) != "dressing":
		out["owners"] = WaterMeshBuilder.sample_owners(snapshot)
	parts["owners"] = Time.get_ticks_usec() - at
	out["parts"] = parts
	out["usec"] = Time.get_ticks_usec() - started


## The rest of a gesture that crossed a rise (`spec.rest`, WaterEdit.plan_river's report): each
## part is planned on `snapshot` as it stands with the parts before it carved (so its ends join
## their pools), then carved and added in its turn; a part the plan refuses (too short to hold
## water, in water already) is dropped. `out` gets "bodies" (the document's after all of them),
## "landed" (the rivers made, the first part's included), "goals" (one carve from `before`, the
## heights before the first part, to the ground after the last), "pieces" and "dropped_m".
static func _compute_rest(
	snapshot: MapDocument, spec: Dictionary, before: PackedFloat32Array, out: Dictionary
) -> void:
	var landed: Array[WaterBody] = []
	landed.assign(spec.bodies)
	var queue: Array = (spec.rest as Array).duplicate()
	var step := snapshot.sample_step()
	var pieces := 1
	var dropped := 0.0
	var tries := 0
	while not queue.is_empty():
		var piece: Array = queue.pop_front()
		var report := {}
		var bodies: Array[WaterBody] = []
		tries += 1
		var levels := WaterGeometry.levels(snapshot)
		if tries <= WaterEdit.MAX_PIECES:
			bodies = WaterEdit.plan_river(
				snapshot, piece[0], piece[1], spec.depth, float(spec.speed), true, report
			)
			queue.append_array(report.get("rest", []))
		# A part whose own plan would cut the sculpted ground (a crest levelled to its pool, each
		# cut under the limit that blocked the whole line) is not made: the walls stay whole.
		if bodies.is_empty() or float(report.get("max_cut", 0.0)) > WaterEdit.REST_CUT_M:
			dropped += WaterEdit.polyline_length(piece[0])
			continue
		# One pool at the foot: a part that ends in the water of a part before it (in its tapered
		# tail, where the carved ground is the pool's own surface) takes that water's level.
		var last: WaterBody = bodies[bodies.size() - 1]
		var cell := ((last.points[last.points.size() - 1] + snapshot.extent_m() * 0.5) / step).round()
		var there := levels[snapshot.sample_index(int(cell.x), int(cell.y))]
		var above := INF if bodies.size() < 2 else bodies[bodies.size() - 2].level_m
		var gap := there - last.level_m
		if there != WaterGeometry.DRY and gap > 0.0 and gap < WaterField.LEVEL_GAP_M and there <= above:
			last.level_m = there
		lower(snapshot, WaterCarve.river_goals(snapshot, bodies, snapshot.heights))
		snapshot.water_bodies = WaterEdit.with_bodies(snapshot, bodies)
		landed.append_array(bodies)
		pieces += 1
	var refit: GDScript = load(WaterEdit.REFIT_PATH)
	out["goals"] = refit.goals_between(before, snapshot.heights, snapshot.samples_x())
	out["bodies"] = snapshot.water_bodies
	out["landed"] = landed
	out["pieces"] = pieces
	out["dropped_m"] = dropped


## `doc`'s heights lowered to `goals` (WaterCarve goals) exactly as HeightStroke.lower_to
## lowers them.
static func lower(doc: MapDocument, goals: Dictionary) -> void:
	var rect: Rect2i = goals.get("rect", Rect2i())
	var values: PackedFloat32Array = goals.get("goals", PackedFloat32Array())
	if not rect.has_area() or values.size() != rect.size.x * rect.size.y:
		return
	var heights := doc.heights
	var width := doc.samples_x()
	var limit := MapDocument.MAX_ABS_HEIGHT_M
	for j in rect.size.y:
		var z := rect.position.y + j
		if z < 0 or z >= doc.samples_z():
			continue
		for i in rect.size.x:
			var x := rect.position.x + i
			if x < 0 or x >= width:
				continue
			var goal := values[j * rect.size.x + i]
			var at := z * width + x
			if is_inf(goal) or goal >= heights[at]:
				continue
			heights[at] = minf(heights[at], maxf(goal, -limit))
	doc.heights = heights


## The level of pond `id` of `doc` after a stroke extended it from `old_area` (the pond mask
## before the stroke) at `old_level` (P4-5): the lowest rim ground less the freeboard, as a
## new pond's, except that ground its own basin carved (within WaterCarve.BANK_REACH_M of the
## old area) counts as at least the old level plus the freeboard, and never above the old
## level. Read from that carved ground, every extension sank the pond by the freeboard, and
## the old basin, carved again only as far as its eased top allowed, stood as a ledge under
## the new water.
static func extended_pond_level(
	doc: MapDocument, id: int, old_area: PackedByteArray, old_level: float
) -> float:
	var count := doc.sample_count()
	var feature := PackedByteArray()
	feature.resize(count)
	for i in mini(old_area.size(), count):
		if old_area[i] == id:
			feature[i] = 1
	var field := DistanceField.transform(
		feature, doc.samples_x(), doc.samples_z(), doc.sample_step()
	)
	var distance_sq: PackedFloat32Array = field.distance_sq
	var near := PackedByteArray()
	near.resize(count)
	var reach_sq := WaterCarve.BANK_REACH_M * WaterCarve.BANK_REACH_M
	for i in count:
		if distance_sq[i] <= reach_sq:
			near[i] = 1
	var level := WaterGeometry.pond_rim_level(doc, id, near, old_level + WaterGeometry.FREEBOARD_M)
	return minf(level, old_level)


## `doc`'s bodies with pond `body` in place of any body with its id.
static func _with_pond(doc: MapDocument, body: WaterBody) -> Array[WaterBody]:
	var bodies: Array[WaterBody] = []
	for other in doc.water_bodies:
		if other.id != body.id:
			bodies.append(other)
	bodies.append(body)
	return bodies


## Starts an edit (compute() on a snapshot; see the header). `before` is the water model the
## edit's undo returns to; `prior` the dressing it returns to (null: the document's now).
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
			func() -> void: compute(snapshot, spec, result), false, "Water edit"
		)
		_job = job
		return
	compute(snapshot, spec, result)
	_job = job
	finish_work()


# ============================================================================
# Landing an edit
# ============================================================================


## Landing the edit in _job, first frame (waiting for its worker): the document takes the
## edit's water and heights, the terrain, collision and plants follow the ground, and the
## water surface's rebuild starts; _settle() and _finish() follow on the next frames.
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
	var t0 := Time.get_ticks_usec()
	var stroke: HeightStroke = null
	var region := Rect2i()
	match String(spec.kind):
		"river":
			var made: Array[WaterBody] = spec.bodies
			if result.has("landed"):
				# A gesture over a rise: every part that landed, one entry (_compute_rest).
				made = result.landed
				doc.water_bodies = result.bodies
				last_report["pieces"] = result.pieces
				last_report["dropped_m"] = result.dropped_m
			else:
				doc.water_bodies = WaterEdit.with_bodies(doc, made)
			river_hints_landed.emit(last_hints)
			stroke = HeightStroke.begin(doc, HeightBrush.LOWER)
			var goals: Dictionary = result.goals
			stroke.lower_to(goals.rect, goals.goals)
			var bounds := WaterEdit.rivers_bounds(made, WaterCarve.BANK_REACH_M)
			region = _sample_rect_of(bounds)
		"pond":
			var body := WaterBody.pond(int(spec.id), spec.depth, float(result.level))
			doc.water_bodies = _with_pond(doc, body)
			if result.has("bodies"):
				# The conditioned pond edit also extended stream ends into the pond (WaterPondFit).
				doc.water_bodies = result.bodies
			last_hints = result.get("hints", [])
			pond_hints_landed.emit(last_hints)
			stroke = HeightStroke.begin(doc, HeightBrush.LOWER)
			var goals: Dictionary = result.goals
			stroke.lower_to(goals.rect, goals.goals)
			var carved: Rect2i = goals.rect
			region = carved.merge(spec.rect) if carved.has_area() else spec.rect
		"erase":
			doc.water_bodies = result.bodies
			region = _sample_rect_of(spec.area)
		"external":
			# The bridge wrote the water and the heights (land_external).
			region = spec.region
		"refit":
			doc.water_bodies = result.bodies
			last_hints = result.hints
			stroke = HeightStroke.begin(doc, HeightBrush.LOWER)
			var goals: Dictionary = result.goals
			stroke.lower_to(goals.rect, goals.goals)
			region = _sample_rect_of(WaterEdit.rivers_bounds(result.bodies, WaterCarve.BANK_REACH_M))
	timings["lower"] = Time.get_ticks_usec() - t0
	t0 = Time.get_ticks_usec()
	var diff := {}
	if stroke != null:
		e.heights.begin_snap(stroke.start_heights, true)
		e.heights.queue_heights(stroke.take_pending())
		# Within the frame budgets (card painter-land-frame: 54-73 ms at once); step() drains the rest,
		# _settle() rebuilds the chunks still queued and _finish() waits for the snap.
		e.heights.work(_at_once)
		diff = stroke.finish()
		region = region.merge(stroke.changed) if stroke.changed.has_area() else region
	timings["ground"] = Time.get_ticks_usec() - t0
	# The shore band reaches past the water's area.
	var cell_step := doc.sample_step()
	var shore := WaterDressing.SHORE_FAR_M + WaterDressing.SHORE_NOISE_M + 0.5
	region = region.grow(ceili(shore / minf(cell_step.x, cell_step.y))).intersection(
		Rect2i(0, 0, doc.samples_x(), doc.samples_z())
	)
	doc.water_dressing = result.get("dressing", doc.water_dressing)
	if is_instance_valid(e.map_root):
		AuthoredWater.refresh_map(e.map_root, doc)
	_then(_settle.bind(String(spec.label), stroke, diff, job, region))


## Runs `follow` on the next frame (step()), or at once from finish_work().
func _then(follow: Callable) -> void:
	_follow = follow
	_follow_frame = Engine.get_process_frames()


## Landing, second frame: the terrain settles (its rule fields over the carve).
func _settle(
	label: String, stroke: HeightStroke, diff: Dictionary, job: Dictionary, region: Rect2i
) -> void:
	var e := _editor()
	var t0 := Time.get_ticks_usec()
	if stroke != null and is_instance_valid(e.terrain):
		e.terrain.settle_heights()
	timings["settle"] = Time.get_ticks_usec() - t0
	_then(_finish.bind(label, stroke, diff, job, region))


## Landing, third frame or the first after the plants' snap has drained (its start rows go into
## the history entry): the dressing texture (the first water on a map re-plans the ground's layers
## too), rocks, the scatter regeneration, and the history entry.
func _finish(
	label: String, stroke: HeightStroke, diff: Dictionary, job: Dictionary, region: Rect2i
) -> void:
	var e := _editor()
	var doc := e.document
	if e.heights.snapping():
		if not _at_once:
			_then(_finish.bind(label, stroke, diff, job, region))
			return
		e.heights.work(true)
	var t0 := Time.get_ticks_usec()
	if is_instance_valid(e.terrain):
		e.terrain.refresh_water_dressing()
	timings["dressing_upload"] = Time.get_ticks_usec() - t0
	t0 = Time.get_ticks_usec()
	var before: Dictionary = job.before
	var after := WaterEdit.model_of(doc)
	var dressing_before: PackedByteArray = job.dressing_before
	var record := {
		"props_before": {},
		"props_after": {},
		"kept": {},
		"water_before": before,
		"water_after": after,
		"dressing_before": WaterDressing.pack(dressing_before),
		"dressing_after": WaterDressing.pack(doc.water_dressing),
		"region": region,
		# Crossings follow their water and banks, in this edit's entry (P4b-2).
		"crossings": e.crossings.follow(MaskBrush.sample_rect_to_world(doc, region)),
		"walls": e.walls.follow(MaskBrush.sample_rect_to_world(doc, region)),
		"structures": e.structures.follow(MaskBrush.sample_rect_to_world(doc, region)),
	}
	# Only a carve snapped (an erase or an external landing began no snap: the rows are another's).
	var started_props := e.heights.props_started() if stroke != null else {}
	for cell in started_props:
		record.props_before[cell] = (started_props[cell] as Dictionary).duplicate(true)
	var keep := WaterWetRocks.rule(e, job.result.owners)
	WaterWetRocks.drop(e, region, keep, record)
	var props_bytes := 0
	for cell in record.props_before:
		record.props_after[cell] = e.props.cell_rows(cell).duplicate(true)
		props_bytes += PropRows.rows_bytes(record.props_before[cell]) * 2
	timings["rocks"] = Time.get_ticks_usec() - t0
	t0 = Time.get_ticks_usec()
	var started := false
	if stroke != null and not diff.is_empty():
		var area: Rect2 = e.heights.regenerated_area(region)
		var rocks := e.heights.rocks()
		started = e.rock_keeper.start(
			stroke.start_heights, region, area, record, rocks, dressing_before, keep
		)
	if not started:
		e.heights.regenerate(region)
	timings["regenerate"] = Time.get_ticks_usec() - t0
	var bytes := int(diff.get("bytes", 0)) + props_bytes
	bytes += WaterEdit.model_bytes(before) + WaterEdit.model_bytes(after)
	bytes += (record.dressing_before.data as PackedByteArray).size()
	bytes += (record.dressing_after.data as PackedByteArray).size()
	if job.spec.has("record"):
		# An external landing (land_external): the caller's gesture entry holds the record.
		var target: Dictionary = job.spec.record
		target.merge(record, true)
		target["bytes"] = bytes
		target["landed"] = true
		e.edited.emit()
		return
	(
		e
		. history
		. record(
			{
				"label": label,
				"undo": apply_edit.bind(diff, false, record),
				"redo": apply_edit.bind(diff, true, record),
				"bytes": bytes,
			}
		)
	)
	e.edited.emit()


## Undo (`redo` false) or redo of a water edit (_finish()'s record): the heights, the water
## model and its dressing, props as recorded, kept rocks swapped, then the surface and plants.
## All at once, or with `spread` (a live edit) the heights' work is queued for
## HeightEditor.step() and the rest lands once it has drained (HeightEditor.after_work).
func apply_edit(diff: Dictionary, redo: bool, record: Dictionary, spread: bool = false) -> void:
	var e := _editor()
	var doc := e.document
	e.finish_height_work()
	WaterEdit.apply_model(doc, record.water_after if redo else record.water_before)
	var land := _land_edit.bind(record, redo)
	if diff.is_empty():
		land.call()
		return
	var before := doc.heights.duplicate()
	var rect := HeightStroke.apply_diff(doc, diff, redo)
	if not rect.has_area():
		land.call()
		return
	# Props take their recorded rows, not a snap.
	e.heights.begin_snap(before, false)
	e.heights.queue_heights(rect)
	e.heights.after_work(land)
	if not spread:
		e.heights.work(true)


## apply_edit()'s rest once the ground has caught up.
func _land_edit(record: Dictionary, redo: bool) -> void:
	var e := _editor()
	var doc := e.document
	e.crossings.restore(record.get("crossings", {}), redo)
	e.walls.restore(record.get("walls", {}), redo)
	e.structures.restore(record.get("structures", {}), redo)
	var prop_rows: Dictionary = record.props_after if redo else record.props_before
	for cell in prop_rows:
		e.set_prop_cell(cell, prop_rows[cell], false)
	e.rock_keeper.swap(record.kept, redo)
	if is_instance_valid(e.terrain):
		e.terrain.settle_heights()
	var dressing: Dictionary = record.dressing_after if redo else record.dressing_before
	doc.water_dressing = WaterDressing.unpack(dressing)
	if is_instance_valid(e.terrain):
		e.terrain.refresh_water_dressing()
	if is_instance_valid(e.map_root):
		AuthoredWater.refresh_map(e.map_root, doc)
	e.heights.regenerate(record.region)


## The sample rectangle covering map rectangle `area` (clipped to the grid).
func _sample_rect_of(area: Rect2) -> Rect2i:
	var doc := _editor().document
	if not area.has_area():
		return Rect2i()
	var first := Vector2i(doc.world_to_sample(area.position).floor())
	var last := Vector2i(doc.world_to_sample(area.end).ceil())
	var rect := Rect2i(first, last - first + Vector2i.ONE)
	return rect.intersection(Rect2i(0, 0, doc.samples_x(), doc.samples_z()))
