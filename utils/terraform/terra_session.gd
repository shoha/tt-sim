class_name TerraSession
extends Node
## The terraforming core attached to a loaded map (docs/systems/terraform.md "The session"): one
## TerraDerive holding the map's terrain document (MapDocument.terra) and every array derived from
## it, kept current as the document is edited, answering height and water queries, and handing the
## save its derived record. It exists on every map with a terrain section while the native library
## is built (MapSourceLoader.add_terra_session). Its TerraBridge (`bridge`)
## writes the derived ground into MapDocument.heights on every landing (take_changed() says
## where), so today's consumers build from it; apply_held() is a gesture's held frame, derived
## synchronously.
##
## Attach. attach() starts the load-time check (TerraCache.derive_and_check: a full derive of a
## copy of the document and the comparison with its derived record) on a WorkerThreadPool task and
## keeps the derive it returns. A full derive at 320 ft is about 33 ms plus 5 ms of digests, so it
## never runs on the main thread; the map's chunks build meanwhile.
##
## Edits. apply() changes the document at once and tells the derive the same change (set_prim,
## append_dabs, remove_prim; a muted primitive is left out, since the derive has no flags), then
## starts derive_async(), the incremental derive on the derive's own thread. An edit that arrives
## while a derive runs (the attach task or an async derive) is queued, in order, and told to the
## derive when it lands, followed by the next derive_async(). A splice (undo's op: ids, order and
## next_id put back exactly) re-sets the primitives from its insertion on, as unmute and move do;
## the primitives it re-sets are read from the document when the edit is applied, so a queued
## change tells the derive what that edit left, never what later edits did. The derive is never
## touched while it runs: queries, digests and the record wait for is_ready() (not ready():
## a Node already has a member of that name, its signal).
##
## Stages. cut() ends a stage while a derive is in flight: the edits
## after it are held back until the session has settled on the ones before, so `settled` is
## emitted once per stage, with is_ready() true and the derive answering exactly for the edits up
## to that cut (the document itself is already ahead). TerraEditor cuts before each gesture, undo
## and redo, so a gesture pressed while the one before still derives never waits for it: each
## lands on its own settled derive, in order. stage() is the stage the newest edit was told in,
## settled_stage() the one the derive answers for.
##
## Polling. _process runs only while a derive is in flight (set_process), and it never waits: a
## task or derive is landed only once it has completed (is_task_completed, is_busy).
##
## Pipelined held frames. apply_held(edit, true) tells the edit and
## starts the held derive on the derive's own thread instead of running it on the caller's: the
## result is taken one frame later by take_held() (the bridge's next held frame, or _poll), whose
## caller lands it as a held frame (TerraBridge.land(true), never `settled`). Edits that arrive
## while it runs queue as usual; take_held() tells them, and the next held frame's derive (or
## derive_told()) runs them. The ground drawn in a frame then carries the dabs up to the frame
## before. apply_held(edit) without `lag` stays synchronous.
##
## Closing. A session freed with a derive in flight never waits for it (TerraDerive's destructor
## joins its thread, and a WorkerThreadPool task must be waited for once): the task or the busy
## derive is parked in a process-wide list and let go once it has completed, polled once a frame
## while any is left (_reap(), GroundZoneMaps' pattern).
##
## Saving. attach() sets the document's before_save callable to capture_for_save(), which
## MapDocumentSnapshot.capture() calls on the main thread: when the session is ready and its record
## is not current, it refreshes TerraDoc.derived from the settled derive (TerraCache.make_record),
## so the save writes the record of what this machine derived. While a derive runs the record is
## left as it is, and the writer drops it if its key no longer matches.

## Emitted when a derive lands and no edit waits (is_ready() turned true).
signal settled

const NODE_NAME := "TerraSession"
## One-shot meta key on TerraDoc holding a freshly derived TerraDeriveFace from LandformPrims so
## MapSourceLoader / TerraSession.attach adopts it directly without running a redundant full derive.
const PREPARED_DERIVE_META := &"_terra_prepared_derive"

## Attach tasks and busy derives of sessions freed before they completed (see the header):
## [{"task": task id}, or {"derive": TerraDerive}], process wide, since the session is gone.
static var _parked: Array[Dictionary] = []

## The map document attached (null before attach()), and its terrain document.
var doc: MapDocument = null
var terra: TerraDoc = null
## The load-time check (TerraCache.check's keys: status, reason, arrays), {} until it lands.
var check: Dictionary = {}
## Derives landed since attach, the attach's full derive included (tests and probes).
var derives_landed := 0
## The last held frame's derive by stage: its "usec" and "work" (TerraDerive.derive's), for the
## held-stroke benches; {} before any.
var last_held_stages: Dictionary = {}
## The TerraBridge writing this session's ground into the document (MapSourceLoader sets it), or
## null.
var bridge: TerraBridge = null

var _derive: TerraDeriveFace = null
## The attach task's id while it runs, else -1, and its job (the task writes "result").
var _task := -1
var _job: Dictionary = {}
## True from derive_async() until its result is taken.
var _running := false
## Changes to tell the derive when it is free, in edit order.
var _queued: Array[Callable] = []
## True while terra.derived is the record of the settled derive.
var _record_current := false
## The union of the H2 rects the landed derives changed since take_changed() (derive samples).
var _changed := Rect2i()
## The union of the displaced grid's heights layer rects (take_grid_changed()).
var _grid_changed := Rect2i()
## The union of the hole mask rects (take_holes_changed()).
var _hole_changed := Rect2i()
## The same union for the paint planes (take_paint_changed()).
var _paint_changed := Rect2i()
## The same union for the Painted stages' rule fields, in DOCUMENT samples (take_fields_changed()).
var _fields_changed := Rect2i()
## The same union for the shade texels (SHD), in document samples (take_shade_changed()).
var _shade_changed := Rect2i()
## The same union for the native zone/char texels (ZN/ZC), in document samples.
var _zone_changed := Rect2i()
var _char_changed := Rect2i()
## The same union for the wet dressing (WD), in document samples (take_wet_changed()).
var _wet_changed := Rect2i()
## True once set_painted() turned the derive's Painted stages on, plus the plan last applied.
var _painted := false
var _painted_plan: Dictionary = {}
## Prepared painted plan already computed on an adopted derive before set_painted() was requested.
var _prepared_painted_plan: Dictionary = {}
## True while set_painted_async() runs on the derive's own thread (suppresses settled emission).
var _painted_async := false
## True while apply_held() runs: a free derive is told and derived synchronously, or with `_lag`
## started on its thread (_held_async while it runs). `_told`: edits told since the last derive
## started (take_held(); derive_told()).
var _held := false
var _lag := false
var _held_async := false
## take_live_water()'s rects.
var _live_wl := Rect2i()
var _live_wd := Rect2i()
## take_water_view_changed()'s rects (derive samples): H2 and WL changed since the water view last
## took them, so TerraWaterField.take() scans only what moved instead of the full grid.
var _water_view_h2 := Rect2i()
var _water_view_wl := Rect2i()
## take_bodies_changed()'s rects (derive samples): H2 and WL changes since the last settled
## TerraWaterBodies.follow() call, across held and settled derives.
var _bodies_h2 := Rect2i()
var _bodies_wl := Rect2i()
var _told := false
## Stages cut() held back, oldest first: [{"id", "changes": Array[Callable]}].
var _stages: Array[Dictionary] = []
## The stage the derive is in (settled_stage()), the newest stage id made, and the stage the
## newest edit was told in (stage()).
var _stage := 0
var _stage_made := 0
var _last_stage := 0
## True while `settled` is being emitted, and while pause() holds the next stage.
var _settling := false
var _paused := false


func _ready() -> void:
	set_process(_in_flight())


func _process(_delta: float) -> void:
	_poll()


func _notification(what: int) -> void:
	if what != NOTIFICATION_PREDELETE:
		return
	if terra != null and terra.before_save.get_object() == self:
		terra.before_save = Callable()
	if _task >= 0:
		_park({"task": _task})
	elif _running:
		_park({"derive": _derive})
	_task = -1
	_running = false


## Stashes a freshly derived TerraDeriveFace on `terra_doc` for one-shot adoption by the first
## TerraSession.attach() whose derive_key matches (eliminating redundant full derives on New Map
## open). Stored on the RefCounted TerraDoc so abandoned documents free it automatically.
static func stash_prepared_derive(
	terra_doc: TerraDoc,
	map_doc: MapDocument,
	derive: TerraDeriveFace,
	painted_plan: Dictionary = {}
) -> void:
	if terra_doc == null or map_doc == null or derive == null:
		return
	(
		terra_doc
		. set_meta(
			PREPARED_DERIVE_META,
			{
				"key": terra_doc.derive_key_for(map_doc),
				"derive": derive,
				"painted_plan": painted_plan.duplicate(true) if not painted_plan.is_empty() else {},
			}
		)
	)


## Attaches the session to `map_doc`, whose terrain document is not null, and adopts a matching
## prepared derive when present (one-shot handoff from LandformPrims), else starts the load-time
## derive and check on a worker (when `painted_plan` is supplied, enables the Painted stages inside
## the same worker derive so set_painted_async() adopts immediately without a second pass). False,
## and nothing started, without a terrain document or the native library.
func attach(map_doc: MapDocument, painted_plan: Dictionary = {}) -> bool:
	if map_doc == null or map_doc.terra == null or not TerraCore.native_available():
		return false
	doc = map_doc
	terra = map_doc.terra as TerraDoc
	if terra.has_meta(PREPARED_DERIVE_META):
		var prepared: Variant = terra.get_meta(PREPARED_DERIVE_META)
		terra.remove_meta(PREPARED_DERIVE_META)
		if _adopt_prepared(prepared):
			terra.before_save = capture_for_save
			set_process(false)
			return true
	# A copy: an edit made on the main thread meanwhile never reaches the worker (it is queued).
	_job = {
		"terra": terra.duplicate(),
		"doc": doc,
		"painted_plan": painted_plan.duplicate(true) if not painted_plan.is_empty() else {},
		"result": {},
	}
	var run := TerraSession._run_attach.bind(_job)
	_task = WorkerThreadPool.add_task(run, false, "TerraSession.attach")
	terra.before_save = capture_for_save
	set_process(true)
	return true


func _adopt_prepared(prepared: Variant) -> bool:
	if not prepared is Dictionary:
		return false
	var entry: Dictionary = prepared
	var candidate: Variant = entry.get("derive")
	if not candidate is TerraDeriveFace:
		return false
	var derive := candidate as TerraDeriveFace
	if derive.is_busy() or String(entry.get("key", "")) != terra.derive_key_for(doc):
		return false
	_derive = derive
	var matched := (
		not terra.derived.is_empty() and TerraCache.key_matches(terra.derived, terra, doc)
	)
	check = {
		"status": TerraCache.MATCH if matched else TerraCache.NONE,
		"reason": "",
		"arrays": PackedStringArray(),
	}
	derives_landed += 1
	_record_current = matched
	var grid: Dictionary = _derive.grid()
	_changed = Rect2i(0, 0, int(grid["w"]), int(grid["h"]))
	_grid_changed = _changed
	_paint_changed = _changed
	_water_view_h2 = _changed
	_water_view_wl = _changed
	_bodies_h2 = _changed
	_bodies_wl = _changed
	var pplan: Variant = entry.get("painted_plan")
	if pplan is Dictionary and not (pplan as Dictionary).is_empty():
		# Keep _painted false until set_painted() / set_painted_async() is explicitly requested,
		# then promote without re-deriving when the requested plan matches.
		_prepared_painted_plan = pplan as Dictionary
	return true


## True when two TerraCore.painted_plan() dictionaries drive identical native Painted outputs:
## when both disable the derive's zone stage (`zone == false`, maps with biomes where GroundZoneMaps
## owns zones), ZN/ZC are zeroed and base/channel/target/char are unread by TerraDerive.
static func _painted_plans_equivalent(a: Dictionary, b: Dictionary) -> bool:
	if a.is_empty() or b.is_empty():
		return false
	if a == b:
		return true
	if bool(a.get("zone", true)) or bool(b.get("zone", true)):
		return false
	for key in [
		"step", "extent", "rule_r", "start_cos", "end_cos", "zone", "skirt_fall", "skirt_rings"
	]:
		if a.get(key) != b.get(key):
			return false
	return true


func _try_adopt_prepared_painted(plan: Dictionary) -> bool:
	if _painted or _prepared_painted_plan.is_empty() or not _derive.has_intermediates():
		return false
	if not _painted_plans_equivalent(_prepared_painted_plan, plan):
		_prepared_painted_plan = {}
		return false
	_painted = true
	_painted_plan = plan
	_prepared_painted_plan = {}
	var doc_grid := Rect2i(0, 0, doc.samples_x(), doc.samples_z())
	_fields_changed = doc_grid
	_shade_changed = doc_grid
	_zone_changed = doc_grid
	_char_changed = doc_grid
	_wet_changed = doc_grid
	_live_wd = doc_grid
	return true


## True when a derive has landed, none runs and no edit waits: queries, digests() and the record
## answer for the document as it is now.
func is_ready() -> bool:
	return _derive != null and _task < 0 and not _running and _queued.is_empty()


## The derived ground height at world (x, z) (bilinear on H2), or NAN while not is_ready().
func height_at(x: float, z: float) -> float:
	return _derive.height_at(x, z) if is_ready() else NAN


## The derived water level at world (x, z) (bilinear on WL), or NAN while not is_ready().
func water_at(x: float, z: float) -> float:
	return _derive.water_at(x, z) if is_ready() else NAN


## Every digest of the settled derive (TerraCache.digests_of: name -> int), or {} while not
## is_ready() (TerraDerive.digests() must not run during derive_async). Restores intermediates
## first if release_intermediates() was called in Play mode.
func digests() -> Dictionary:
	if not is_ready():
		return {}
	if not _derive.has_intermediates():
		_derive.restore_intermediates()
	return TerraCache.digests_of(_derive)


## The settled derive's checked digests (TerraEditor.CHECKED, TerraDerive.checked_digests:
## incremental per-tile FNV-1a for H2/WL/CT plus falls, walls and water, hashed on the derive's
## own thread as it settled so this read hashes nothing), or {} while not is_ready().
func checked_digests() -> Dictionary:
	return _derive.checked_digests() if is_ready() else {}


## Applies one edit to the document and the derive (see the header). `edit` is {"op": one of
## "add", "replace", "append", "remove", "mute", "unmute", "move", "splice", "id", "kind", "data",
## "flags", "to", "remove", "insert", "at", "next_id"} as the op needs: add takes kind, data and
## flags; replace and append id and data; remove, mute and unmute id; move id and to (a document
## position); splice remove (ids), insert ([{id, kind, flags, data}]), at (a position after the
## removal) and optionally next_id (TerraDoc.splice: ids, order and next_id restored exactly, for
## undo, folding and the wall sync); surfaces names (a PackedStringArray: the whole surface table,
## TerraDoc.surfaces, nothing derived). Returns the primitive's id (add: the new one; splice and
## surfaces: 0), or
## -1 when refused (no such primitive, a cap, or data its kind refuses), with nothing changed.
func apply(edit: Dictionary) -> int:
	if terra == null:
		return -1
	var id := int(edit.get("id", -1))
	var data: PackedFloat32Array = edit.get("data", PackedFloat32Array())
	var p := terra.find(id)
	match String(edit.get("op", "")):
		"add":
			var kind := int(edit.get("kind", -1))
			if TerraKinds.problem(kind, data) != "":
				return -1
			id = terra.add(kind, data, int(edit.get("flags", 0)) & TerraDoc.KNOWN_FLAGS)
			if id < 0:
				return -1
			if not TerraDoc.is_muted(terra.find(id)):
				# A copy: the document holds `data` itself, and a later append grows it in place
				# (a tell held by a stage or a derive in flight would send those floats twice).
				_tell(_set_prim.bind(id, kind, data.duplicate()))
		"replace":
			if p.is_empty() or TerraKinds.problem(int(p["kind"]), data) != "":
				return -1
			if not terra.replace(id, data):
				return -1
			if not TerraDoc.is_muted(p):
				_tell(_set_prim.bind(id, int(p["kind"]), data.duplicate()))
		"append":
			var whole: PackedFloat32Array = p.get("data", PackedFloat32Array()) + data
			if p.is_empty() or TerraKinds.problem(int(p["kind"]), whole) != "":
				return -1
			if not terra.append(id, data):
				return -1
			if not TerraDoc.is_muted(p):
				_tell(func() -> void: _derive.append_dabs(id, data))
		"remove", "mute":
			if p.is_empty():
				return -1
			if edit["op"] == "remove":
				terra.remove(id)
			else:
				terra.set_muted(id, true)
			_tell(func() -> void: _derive.remove_prim(id))
		"unmute":
			if p.is_empty():
				return -1
			terra.set_muted(id, false)
			_tell(_reset.bind(_rows_from(terra.index_of(id))))
		"move":
			if p.is_empty():
				return -1
			terra.move(id, int(edit.get("to", 0)))
			_tell(_reset.bind(_rows_from(0)))
		"splice":
			var removed: Array = edit.get("remove", [])
			var inserted: Array = edit.get("insert", [])
			for q: Variant in inserted:
				if not q is Dictionary or not q.get("data") is PackedFloat32Array:
					return -1
				if TerraKinds.problem(int(q.get("kind", -1)), q["data"]) != "":
					return -1
			var at := int(edit.get("at", terra.prims.size()))
			if not terra.splice(removed, inserted, at, int(edit.get("next_id", -1))):
				return -1
			# The derive has no insert: every primitive from the first inserted one's position on
			# is re-set in document order (set_prim appends a new id at the end).
			var from := terra.prims.size()
			for q: Dictionary in inserted:
				var index := terra.index_of(int(q["id"]))
				if index >= 0:
					from = mini(from, index)
			_tell(_splice_derive.bind(removed.duplicate(), _rows_from(from)))
			id = 0
		"surfaces":
			# The surface table: names only, so nothing is derived.
			var names: Variant = edit.get("names")
			if not names is PackedStringArray or TerraDoc.surfaces_problem(names) != "":
				return -1
			terra.surfaces = (names as PackedStringArray).duplicate()
			id = 0
		_:
			return -1
	_record_current = false
	return id


## apply() of a splice edit (see apply()): `remove` ids go, `insert` ([{id, kind, flags, data}])
## goes in at position `at`, and next_id becomes `next_id` when 1 or more. True when applied.
func splice(remove: Array, insert: Array, at: int, next_id := -1) -> bool:
	var edit := {"op": "splice", "remove": remove, "insert": insert, "at": at, "next_id": next_id}
	return apply(edit) >= 0


## apply() for a held frame of a gesture (the bridge's held path): when no derive is in flight the
## derive is told and runs derive() synchronously on the calling thread (0.4 to 2 ms for a held
## brush at 320 ft, design.md 6), so is_ready() holds on return and the bridge can write at once;
## else the edit queues exactly as apply() does and lands with the next async derive. With `lag`
## the free derive starts on its thread instead, taken by take_held() (see the header). Returns as
## apply().
func apply_held(edit: Dictionary, lag := false) -> int:
	_held = true
	_lag = lag
	var id := apply(edit)
	_held = false
	_lag = false
	return id


## True while a pipelined held frame's derive runs (apply_held(edit, true)) or waits to be taken.
func held_pending() -> bool:
	return _held_async


## True while the derive runs a derive on its own thread (TerraDerive.is_busy); false without one.
## It answers for the derive without handing it out, so a caller stays typed without the native
## library (docs/systems/lazy_loading.md).
func derive_busy() -> bool:
	return _derive != null and _derive.is_busy()


## Takes the pipelined held frame's derive once it is done (`wait`: waits for it; it started a frame
## ago, so at most its remainder) and tells the derive the edits queued behind it; the caller lands
## it as a held frame (TerraBridge.land(true)) and then lets the next held frame, or derive_told(),
## derive those. False when none was taken (none runs, or it is still busy and not `wait`).
func take_held(wait := false) -> bool:
	if not _held_async:
		return false
	if not wait and _derive.is_busy():
		return false
	while _derive.is_busy():
		OS.delay_usec(50)
	var result: Dictionary = _derive.take_result()
	_derive.set_held(false)
	_running = false
	_held_async = false
	_note(result)
	last_held_stages = {"usec": result.get("usec", {}), "work": result.get("work", {})}
	derives_landed += 1
	_told = not _queued.is_empty()
	for change in _queued:
		change.call()
	_queued.clear()
	return true


## Derives, as a held frame, the edits take_held() told when no held frame came to (`lag`: started
## on the derive's thread, else at once). True when it derived at once (the caller lands it).
func derive_told(lag := false) -> bool:
	if not _told or not is_ready():
		return false
	if lag:
		_start_held()
		return false
	_derive_held()
	return true


## The union of the H2 sample rects (derive samples) every derive landed since the last call
## changed, then forgets it: the whole grid after the attach, empty when nothing changed. The
## bridge halves it to document samples and diffs only there.
func take_changed() -> Rect2i:
	var out := _changed
	_changed = Rect2i()
	return out


## As take_changed(), for the displaced grid's heights layer (GroundGrid.upload): the H2 rects and
## the carve's (LN, H0, H1: the layer's gorge channels; the derive's grid_rect).
func take_grid_changed() -> Rect2i:
	var out := _grid_changed
	_grid_changed = Rect2i()
	return out


## As take_changed(), for the terrain hole mask (HM, derive samples).
func take_holes_changed() -> Rect2i:
	var out := _hole_changed
	_hole_changed = Rect2i()
	return out


## As take_changed(), for the paint planes (PI, PW).
func take_paint_changed() -> Rect2i:
	var out := _paint_changed
	_paint_changed = Rect2i()
	return out


## As take_changed(), for the Painted stages' rule fields (RF), in document samples: what the
## displaced grid's field layers re-upload (GroundGrid.upload). Empty before set_painted().
func take_fields_changed() -> Rect2i:
	var out := _fields_changed
	_fields_changed = Rect2i()
	return out


## As take_fields_changed(), for the shade texels (SHD): what GroundGrid uploads to grid_shd and
## PainterGroundField copies into its bytes.
func take_shade_changed() -> Rect2i:
	var out := _shade_changed
	_shade_changed = Rect2i()
	return out


## As take_fields_changed(), for the native zone/char texels (ZN/ZC, kinds 9/10) in document
## samples: drained by GroundGrid.upload_zones_from_derive() callers and TerraBridge landings so
## pending rects never accumulate unboundedly.
func take_zone_changed() -> Dictionary:
	var out := {"zone": _zone_changed, "char": _char_changed}
	_zone_changed = Rect2i()
	_char_changed = Rect2i()
	return out


## Playing-mode RAM diet: frees sculpting-only intermediates on the settled derive (returns bytes
## reclaimed, or 0 while not is_ready()). Subsequent edits lazily re-allocate and re-derive.
func release_intermediates() -> int:
	if not is_ready():
		return 0
	return _derive.release_intermediates()


## True while the derive holds full sculpting intermediates.
func has_intermediates() -> bool:
	return _derive != null and _derive.has_intermediates()


## Turns the derive's Painted stages on with the document's plan as it is now
## (TerraCore.set_painted: the rule fields, skirt, shade and zone stages) and derives them at
## once, so they answer before the next edit. Called when the ground is built on the displaced
## grid and again when the plan's inputs move (TerraBridge: a new surface table). False, and
## nothing changed, while the session is not ready or when the plan is refused.
func set_painted() -> bool:
	if not is_ready():
		return false
	var plan := TerraCore.painted_plan(doc)
	var had_prepared := not _painted and not _prepared_painted_plan.is_empty()
	if _try_adopt_prepared_painted(plan):
		return true
	if _painted and _painted_plans_equivalent(_painted_plan, plan) and _derive.has_intermediates():
		return true
	if not _derive.set_painted_plan(plan):
		return false
	_painted = true
	_painted_plan = plan
	_prepared_painted_plan = {}
	_note(_derive.derive())
	if had_prepared:
		_mark_all_painted_changed()
	return true


## Asynchronous form of set_painted() for MapSourceLoader: starts the Painted stages on the
## derive's own worker thread so 512 m opens never stall the main thread (poll() until is_ready()).
## Returns true immediately (leaving is_ready() true) when the identical plan is already derived.
func set_painted_async() -> bool:
	if not is_ready():
		return false
	var plan := TerraCore.painted_plan(doc)
	var had_prepared := not _painted and not _prepared_painted_plan.is_empty()
	if _try_adopt_prepared_painted(plan):
		return true
	if _painted and _painted_plans_equivalent(_painted_plan, plan) and _derive.has_intermediates():
		return true
	if not _derive.set_painted_plan(plan):
		return false
	_painted = true
	_painted_plan = plan
	_prepared_painted_plan = {}
	if had_prepared:
		_mark_all_painted_changed()
	_painted_async = true
	_start()
	return true


func _mark_all_painted_changed() -> void:
	var doc_grid := Rect2i(0, 0, doc.samples_x(), doc.samples_z())
	_fields_changed = doc_grid
	_shade_changed = doc_grid
	_zone_changed = doc_grid
	_char_changed = doc_grid
	_wet_changed = doc_grid
	_live_wd = doc_grid


## As take_fields_changed(), for the wet dressing (WD, the derive's wet stage): what TerraBridge
## copies into MapDocument.water_dressing at a settled landing or a stroke's end (held frames
## gather it here meanwhile).
func take_wet_changed() -> Rect2i:
	var out := _wet_changed
	_wet_changed = Rect2i()
	return out


## True once set_painted() turned the Painted stages on.
func painted_on() -> bool:
	return _painted


## Ends a stage (see the header): while a derive is in flight or a stage is held back, the edits
## from now on are told to the derive only after the session has settled on the ones before.
## Nothing while is_ready(): the next edit derives at once anyway.
func cut() -> void:
	if _derive == null or (not _in_flight() and _stages.is_empty()):
		return
	if not _stages.is_empty() and (_stages.back().changes as Array).is_empty():
		return
	_stage_made += 1
	_stages.append({"id": _stage_made, "changes": [] as Array[Callable]})


## The stage the newest edit was told in (see the header): its landing is due once
## settled_stage() has reached it.
func stage() -> int:
	return _last_stage


## The stage the derive answers for while is_ready() (inside `settled`, an earlier one than
## stage() when a cut holds edits back).
func settled_stage() -> int:
	return _stage


## The TerraDerive when is_ready(), else null: read only, on the main thread (the bridge's
## strided reads), never kept past the frame.
func settled_derive() -> TerraDeriveFace:
	return _derive if is_ready() else null


## Fast native document-grid water levels (-inf where dry) and wet mask (0/1) directly from H2/WL:
## {"levels": PackedFloat32Array, "wet": PackedByteArray}, or {} while not is_ready().
func water_levels_wet() -> Dictionary:
	if not is_ready() or _derive._d == null:
		return {}
	if _derive._d.has_method(&"doc_water_levels_wet"):
		return _derive._d.call(&"doc_water_levels_wet")
	return {}


## True while the attach's load-time derive runs (the loader waits for it).
func attaching() -> bool:
	return _task >= 0


## Lands whatever has completed (see _poll()), for a session that is not in the tree yet (the
## loader waits for the attach before the terrain builds; _process runs only in the tree).
func poll() -> void:
	_poll()


## Refreshes the document's derived record from the settled derive when it is not current (see
## the header); MapDocumentSnapshot.capture() calls it through TerraDoc.before_save. True when
## terra.derived is the record of the derive this session holds.
func capture_for_save() -> bool:
	# Inside a stage's `settled` the derive is behind the document: not its record.
	if not is_ready() or not _stages.is_empty():
		return false
	if not _record_current:
		if not _derive.has_intermediates():
			_derive.restore_intermediates()
		terra.derived = TerraCache.make_record(terra, doc, _derive)
		_record_current = true
	return true


## How many attach tasks and derives of freed sessions wait to be let go (tests).
static func parked_count() -> int:
	return _parked.size()


## The attach task's body: the load-time check on the job's copy (TerraCache.derive_and_check),
## optionally enabling Painted stages in the same derive_full() pass when `painted_plan` is given.
## Static, so the task never calls into a session that was freed meanwhile.
static func _run_attach(job: Dictionary) -> void:
	var plan: Dictionary = job.get("painted_plan", {})
	if plan.is_empty():
		job["result"] = TerraCache.derive_and_check(job["terra"], job["doc"])
		return
	var td: TerraDoc = job["terra"]
	var md: MapDocument = job["doc"]
	var derive := TerraCache.prepare(td, md)
	var out := {"status": TerraCache.NONE, "reason": "", "arrays": PackedStringArray()}
	var p_ok := false
	if derive != null:
		p_ok = derive.set_painted_plan(plan)
		derive.derive_full()
		out = TerraCache.check(td.derived, td, md, derive)
	out["derive"] = derive
	out["painted_plan"] = plan if p_ok else {}
	job["result"] = out


func _in_flight() -> bool:
	return _task >= 0 or _running


## Lands whatever has completed, tells the derive the queued edits and starts the next derive;
## stops polling when nothing is in flight. Never waits on unfinished work.
func _poll() -> void:
	if _task >= 0:
		if not WorkerThreadPool.is_task_completed(_task):
			return
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
		var result: Dictionary = _job["result"]
		_job = {}
		_derive = result.get("derive")
		result.erase("derive")
		var attached_plan: Variant = result.get("painted_plan", {})
		result.erase("painted_plan")
		check = result
		derives_landed += 1
		# A record that matched is the record of this derive, unless an edit came meanwhile.
		_record_current = check.get("status") == TerraCache.MATCH and _queued.is_empty()
		if _derive == null:
			_queued.clear()
			_stages.clear()
		else:
			if attached_plan is Dictionary and not (attached_plan as Dictionary).is_empty():
				_prepared_painted_plan = attached_plan as Dictionary
			var grid: Dictionary = _derive.grid()
			_changed = Rect2i(0, 0, int(grid["w"]), int(grid["h"]))
			_grid_changed = _changed
			_paint_changed = _changed
			_water_view_h2 = _changed
			_water_view_wl = _changed
			_bodies_h2 = _changed
			_bodies_wl = _changed
	elif _held_async:
		# A pipelined held frame no held frame came to take: it lands as a held frame, never as a
		# settle, and what queued behind it starts the next.
		if take_held():
			if bridge != null:
				bridge.land(true)
			derive_told(true)
		set_process(_in_flight())
		return
	elif _running:
		if _derive.is_busy():
			return
		_note(_derive.take_result())
		_running = false
		var silent_painted := _painted_async
		_painted_async = false
		if not silent_painted:
			derives_landed += 1
		if _derive != null and not _queued.is_empty():
			for change in _queued:
				change.call()
			_queued.clear()
			_start()
			return
		set_process(false)
		if silent_painted:
			_next_stage()
			return
	if _derive != null and not _queued.is_empty():
		for change in _queued:
			change.call()
		_queued.clear()
		_start()
		return
	set_process(false)
	if _derive == null:
		return
	_settling = true
	settled.emit()
	_settling = false
	_next_stage()


## Holds the next stage back after this settle (TerraEditor, while a landing of this stage waits
## for a worker of its own): the derive keeps answering for this stage until resume().
func pause() -> void:
	_paused = true


## Lets the stages held by pause() go on (at once, unless inside `settled`).
func resume() -> void:
	if not _paused:
		return
	_paused = false
	if not _settling:
		_next_stage()


## Tells the next stage held back by a cut, now that the one before has settled (a listener may
## have started a derive meanwhile; its own landing comes back to _poll()).
func _next_stage() -> void:
	while not _paused and not _stages.is_empty() and not _in_flight():
		var next: Dictionary = _stages.pop_front()
		_stage = int(next.id)
		var changes: Array[Callable] = next.changes
		if changes.is_empty():
			continue
		for change in changes:
			change.call()
		_start()


## Tells the derive one change now when it is free, else queues it for the landing (or, after a
## cut(), holds it in the newest stage).
func _tell(change: Callable) -> void:
	if _paused and _stages.is_empty():
		# The settled stage is held (pause()): this edit starts the next one.
		_stage_made += 1
		_stages.append({"id": _stage_made, "changes": [] as Array[Callable]})
	if not _stages.is_empty():
		var held: Dictionary = _stages.back()
		(held.changes as Array[Callable]).append(change)
		_last_stage = int(held.id)
		return
	_last_stage = _stage
	if _derive == null or _in_flight():
		_queued.append(change)
		return
	change.call()
	if _held and _lag:
		_start_held()
		return
	if _held:
		_derive_held()
		return
	_start()


## A held frame's derive at once: it defers the rule fields (TerraDerive.set_held; catch_up()).
func _derive_held() -> void:
	_told = false
	_derive.set_held(true)
	var result: Dictionary = _derive.derive()
	_derive.set_held(false)
	_note(result)
	last_held_stages = {"usec": result.get("usec", {}), "work": result.get("work", {})}
	derives_landed += 1


## A held frame's derive on the derive's thread (see the header), polled until taken.
func _start_held() -> void:
	_told = false
	_derive.set_held(true)
	_derive.derive_async()
	_running = true
	_held_async = true
	set_process(true)


## Runs what held frames deferred (the rule fields; TerraDerive.set_held) at once when the session
## is free and something waits: a gesture's release whose own derive may never come (TerraBridge).
## True when it derived.
func catch_up() -> bool:
	if not is_ready() or not _derive.set_held(false):
		return false
	_note(_derive.derive())
	return true


## Adds a landed derive's changed H2 rect to take_changed()'s union.
func _note(result: Dictionary) -> void:
	var r: Rect2i = result.get("h2_rect", Rect2i())
	if r.has_area():
		_changed = r if not _changed.has_area() else _changed.merge(r)
		_water_view_h2 = r if not _water_view_h2.has_area() else _water_view_h2.merge(r)
		_bodies_h2 = r if not _bodies_h2.has_area() else _bodies_h2.merge(r)
	var gr: Rect2i = result.get("grid_rect", r)
	if gr.has_area():
		_grid_changed = gr if not _grid_changed.has_area() else _grid_changed.merge(gr)
	var hr: Rect2i = result.get("hole_rect", Rect2i())
	if hr.has_area():
		_hole_changed = hr if not _hole_changed.has_area() else _hole_changed.merge(hr)
	var p: Rect2i = result.get("paint_rect", Rect2i())
	if p.has_area():
		_paint_changed = p if not _paint_changed.has_area() else _paint_changed.merge(p)
	var painted: Dictionary = result.get("painted", {})
	var f: Rect2i = painted.get("RF", Rect2i())
	if f.has_area():
		_fields_changed = f if not _fields_changed.has_area() else _fields_changed.merge(f)
	var shd: Rect2i = painted.get("SHD", Rect2i())
	if shd.has_area():
		_shade_changed = shd if not _shade_changed.has_area() else _shade_changed.merge(shd)
	var zn: Rect2i = painted.get("ZN", Rect2i())
	if zn.has_area():
		_zone_changed = zn if not _zone_changed.has_area() else _zone_changed.merge(zn)
	var zc: Rect2i = painted.get("ZC", Rect2i())
	if zc.has_area():
		_char_changed = zc if not _char_changed.has_area() else _char_changed.merge(zc)
	var wd: Rect2i = painted.get("WD", Rect2i())
	if wd.has_area():
		_wet_changed = wd if not _wet_changed.has_area() else _wet_changed.merge(wd)
		_live_wd = wd if not _live_wd.has_area() else _live_wd.merge(wd)
	var wl: Rect2i = result.get("wl_rect", Rect2i())
	if wl.has_area():
		_live_wl = wl if not _live_wl.has_area() else _live_wl.merge(wl)
		_water_view_wl = wl if not _water_view_wl.has_area() else _water_view_wl.merge(wl)
		_bodies_wl = wl if not _bodies_wl.has_area() else _bodies_wl.merge(wl)


## Live water (TerraBridge.follow): the WL rect (derive samples) and WD rect (document samples)
## every derive changed since the last call, {"wl", "wd"}, then forgets them; what the
## water grid and the ground's wet tiles re-upload on each landing (held ones too).
func take_live_water() -> Dictionary:
	var out := {"wl": _live_wl, "wd": _live_wd}
	_live_wl = Rect2i()
	_live_wd = Rect2i()
	return out


## The H2 and WL rects (derive samples) every derive changed since the last call, {"h2", "wl"},
## then forgets them (TerraBridge._follow_water -> TerraWaterField.take).
func take_water_view_changed() -> Dictionary:
	var out := {"h2": _water_view_h2, "wl": _water_view_wl}
	_water_view_h2 = Rect2i()
	_water_view_wl = Rect2i()
	return out


## The H2 and WL rects (derive samples) changed since the last call, {"h2", "wl"}, then forgets
## them: what TerraWaterBodies.follow() updates on settled landings.
func take_bodies_changed() -> Dictionary:
	var out := {"h2": _bodies_h2, "wl": _bodies_wl}
	_bodies_h2 = Rect2i()
	_bodies_wl = Rect2i()
	return out


func _start() -> void:
	_told = false
	_derive.derive_async()
	_running = true
	set_process(true)


## set_prim, checked: a kind the native registry refuses is reported (test_terra_kinds keeps the
## two registries equal, so this means a stale library).
func _set_prim(id: int, kind: int, data: PackedFloat32Array) -> void:
	if not _derive.set_prim(id, kind, data):
		push_warning("TerraSession: the core refused primitive %d of kind %d" % [id, kind])


## Tells the derive a splice: the removed ids go, then `rows` (_rows_from() of the first inserted
## one's position, read when the splice was applied) are re-set.
func _splice_derive(removed: Array, rows: Array) -> void:
	for id: Variant in removed:
		_derive.remove_prim(int(id))
	_reset(rows)


## The document's primitives from position `from` on as they stand now (a negative `from`: none):
## [ids, rows of [id, kind, data] for the unmuted ones], for _reset(). Read when an edit is
## applied, so a queued tell re-sets what that edit left (the floats copied: a later append grows
## the document's array in place).
func _rows_from(from: int) -> Array:
	var ids: Array[int] = []
	var rows: Array[Array] = []
	if from >= 0:
		for i in range(from, terra.prims.size()):
			var p := terra.prims[i]
			ids.append(int(p["id"]))
			if not TerraDoc.is_muted(p):
				var data: PackedFloat32Array = p["data"]
				rows.append([int(p["id"]), int(p["kind"]), data.duplicate()])
	return [ids, rows]


## Re-tells the derive the document's order from a position on (`rows`, _rows_from()): the derive
## has no move, and set_prim appends a new id at the end, so every primitive from there is removed
## and set again in document order (muted ones left out).
func _reset(rows: Array) -> void:
	for id: int in rows[0]:
		_derive.remove_prim(id)
	for row: Array in rows[1]:
		_set_prim(int(row[0]), int(row[1]), row[2])


## Hands a worker task whose owner is going away to the reaper (TerraBridge's water conversion):
## it is waited on once it completes, never before.
static func park_task(task: int) -> void:
	_park({"task": task})


static func _park(entry: Dictionary) -> void:
	_parked.append(entry)
	_reap()
	if _parked.is_empty():
		return
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null and not tree.process_frame.is_connected(_reap):
		tree.process_frame.connect(_reap)


## Lets go of each parked task or derive that has completed (waiting on a completed task returns
## at once; a derive whose thread finished is joined by take_result at once), keeps the rest, and
## stops polling when none is left.
static func _reap() -> void:
	var left: Array[Dictionary] = []
	for entry in _parked:
		if entry.has("task"):
			if WorkerThreadPool.is_task_completed(entry["task"]):
				WorkerThreadPool.wait_for_task_completion(entry["task"])
				continue
		elif not (entry["derive"] as TerraDeriveFace).is_busy():
			(entry["derive"] as TerraDeriveFace).take_result()
			continue
		left.append(entry)
	_parked = left
	if not left.is_empty():
		return
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null and tree.process_frame.is_connected(_reap):
		tree.process_frame.disconnect(_reap)
