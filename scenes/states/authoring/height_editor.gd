class_name HeightEditor
extends RefCounted

## AuthoringEditor's height edits (`AuthoringEditor.heights`): sculpt strokes (HeightStroke,
## rules in HeightBrush) on a map with an AuthoredTerrain, their undo and redo, and the ground
## machinery sculpt strokes, water edits (WaterEditor) and live edits (LiveEditCodec) share:
## the height queue, the per-frame snap of plants and props onto changed ground, rock keeping
## and the scatter regeneration. It is part of the editor, split out only to keep one class a
## readable size, and reaches into the editor for the document, the nodes and the history.
## Frames: world in, document inside, as the editor.
##
## Per frame of a stroke, flush() updates the terrain's chunks in place within
## TERRAIN_BUDGET_USEC and snaps the plants and props on the changed ground (GroundSnap,
## AuthoredScatter.move_rows) within SNAP_BUDGET_USEC, carrying leftovers through step(); the
## collision waits for the stroke's end (AuthoringEditor.raycast_ground() marches the
## document's triangles meanwhile). end_stroke() finishes the work, updates the collision,
## settles the chunks and regenerates the scatter over the stroke grown by what the slope,
## cliff and face rules read (regenerated_area); one history entry holds the heights diff and
## the props rows moved, and the rocks the regeneration would remove become props in it
## (RockKeeper).
##
## Undo and redo (apply_diff) put one side back. From history they do all of the work at once.
## A live edit passes `spread`: the heights go into the document and the queue, and the call
## returns; step() then drains the chunks and the snap within the same budgets, gives the
## collision a frame of its own and, on the frame after, lands the rest (after_work: props,
## kept rocks, the terrain's settle, the wet dressing, the regeneration). Anything that must see
## an edit whole calls finish_work() first; every edit and undo does.
##
## With the terraforming core on (docs/systems/terraform.md "The bridge"), another writer puts
## the heights into the document: an external stroke (begin_external, external_rect,
## end_external) runs a stroke's ground machinery and returns its record for the caller's
## gesture entry, and apply_ground() is apply_diff() without the heights diff.

## Per-frame main-thread budgets of height work: terrain chunk updates, and snapping plants
## and props to the new ground (docs/PERFORMANCE.md "Sculpting").
const TERRAIN_BUDGET_USEC := 4000
const SNAP_BUDGET_USEC := 2500
## History labels of the sculpt operations.
const LABELS := {
	HeightBrush.RAISE: "Raise",
	HeightBrush.LOWER: "Lower",
	HeightBrush.SMOOTH: "Smooth",
	HeightBrush.FLATTEN: "Flatten",
	HeightBrush.TIER: "Tier",
	HeightBrush.TIER_CUT: "Cut tier",
}

## A fed external stroke's held frames queue the snap only where the live height moved more than
## this (metres) since it was last queued (external_derived; about one saved row step, so no plant
## stands visibly off its ground), and its end queues every sample whose bits still differ
## (end_external). A held Smooth's far tail moves thousands of samples by less each frame (card
## terraform-p3-held-path: 96 x 108 bit-changed against 64 x 65 over 0.1 mm). Negative: every
## sample whose bits changed, as before (tests compare the two).
static var snap_eps_m := 0.001
## A fed external stroke's release leaves its snap (the release's residual and what the held frames
## had not drained: 4.8 to 6.9 ms of one frame at 320 ft, card terraform-p3-release) to the frames
## after it, within SNAP_BUDGET_USEC, and fills the stroke's ground record (the props rows, the
## followers, the water refresh, kept rocks and the regeneration) on the frame it has drained, so
## each reads the plants exactly as a one-frame drain left them. False: drained in the release's
## frame, as before (tests compare the two).
static var spread_release := true

## Microseconds of the last frame of height work, by part, and rows moved, for measurement.
## last_held_written / last_held_queued: a fed held frame's changed rect and the part of it queued
## for the snap (external_derived; benches and tests), and the rect the release queued after them
## (end_external: the samples whose bits differ from the heights they were last queued at).
var last_held_written := Rect2i()
var last_held_queued := Rect2i()
var last_release_queued := Rect2i()
var last_terrain_usec: int = 0
var last_collision_usec: int = 0
## Collision tiles the last collision update rebuilt (kept until the next one).
var last_collision_tiles: int = 0
var last_snap_usec: int = 0
var last_snap_rows: int = 0
## Microseconds of the last end_external() by part (land, queue, collision, moved, work, settle,
## record; benches).
var last_end_usec: Dictionary = {}

var _stroke: HeightStroke = null
var _label: String = ""
## Heights the snap start rows stood on (the stroke's start heights; kept after the stroke
## until its snap work is done).
var _snap_before: PackedFloat32Array = PackedFloat32Array()
## cell -> Rect2 (map XZ) of ground changed since that cell's plants were last snapped.
var _snap_windows: Dictionary = {}
## cell -> {asset id -> rows} of scatter and of props as they were when the stroke began.
var _snap_start: Dictionary = {}
var _prop_start: Dictionary = {}
## Scatter asset ids placed normal-aligned (DressingGround.aligned_assets), per stroke.
var _aligned: Dictionary = {}
## Scatter asset id -> species rule of the rock species (RockKeep.rock_assets), per stroke.
var _rocks: Dictionary = {}
## Props asset id -> _prop_bedding() (cached).
var _prop_rules: Dictionary = {}
## True when heights changed since the collision was last updated (it is updated once no
## sculpt stroke is in progress; see AuthoringEditor.raycast_ground). The terrain keeps which
## tiles changed (AuthoredTerrain.mark_collision).
var _collision_dirty: bool = false
## False while an undo, a redo or a live edit sets props from its record instead of snapping.
var _snap_props: bool = true
var _worked_frame: int = -1
## What an apply does once its queued work has drained (after_work()), or none.
var _landing: Callable = Callable()
## The editor (weak: it owns this object).
var _owner: WeakRef = null
## An external stroke (begin_external): in progress, the heights it started from, and the
## document samples it changed so far.
var _external := false
var _external_before := PackedFloat32Array()
var _external_rect := Rect2i()
## A fed external stroke (external_derived): the derive's heights so far at the document's samples
## (empty until the first fed frame), the samples they changed, and what writes them into the
## document at the end (TerraBridge.land_held).
var _external_live := PackedFloat32Array()
var _external_fed := Rect2i()
var _external_land := Callable()
## The heights each sample of a fed stroke was last queued for snapping at (snap_eps_m), and the
## derive whose doc_moved compares them (it reads nothing of the derive's own state).
var _external_snapped := PackedFloat32Array()
var _external_derive: RefCounted = null
## True from ending_external() to end_external(): the release's own landings queue their snap only.
var _ending := false
## A release whose snap still drains (spread_release): {"record", "start", "rect", "wet"}, the
## record end_external() returned, filled by _end_release(); else {}.
var _release: Dictionary = {}
## A filled release's water refresh waiting for the water edit in flight to land on its own frames
## (_end_release; card perf-held-river): _refresh_water()'s argument, run by work() once the water
## editor is idle; else {}.
var _release_water: Dictionary = {}


static func create(editor: AuthoringEditor) -> HeightEditor:
	var heights := HeightEditor.new()
	heights._owner = weakref(editor)
	return heights


func _editor() -> AuthoringEditor:
	return _owner.get_ref() as AuthoringEditor


# ============================================================================
# Strokes
# ============================================================================


## Starts a sculpt stroke of HeightBrush operation `op` toward map height `target_y` (FLATTEN
## and TIER; world height, as AuthoringEditor.begin_height_stroke, which ends any other stroke
## first). False when the map cannot be sculpted.
func begin(op: int, target_y: float = 0.0) -> bool:
	var e := _editor()
	if not e.can_sculpt():
		return false
	finish_work()
	_stroke = HeightStroke.begin(e.document, op, e.to_map(Vector3(0.0, target_y, 0.0)).y)
	if _stroke == null:
		return false
	_label = LABELS.get(op, "Sculpt")
	begin_snap(_stroke.start_heights, true)
	_set_held(true)
	return true


## Tells the terrain whether a stroke is held (AuthoredTerrain.stroke_held): cleared before the
## stroke's last edits, so its followers take those, and the settle, exactly.
func _set_held(held: bool) -> void:
	var e := _editor()
	if e != null and is_instance_valid(e.terrain):
		e.terrain.stroke_held = held


## True while a sculpt stroke is in progress.
func is_sculpting() -> bool:
	return _stroke != null


## The stroke's written height range (Vector2(min, max), map frame): chunks the terrain has
## not caught up with yet are not in its own range. Call only while is_sculpting().
func written_span() -> Vector2:
	return _stroke.written_span


## One frame's exposure of the stroke (world points and radius).
func dab(from: Vector3, to: Vector3, radius: float, seconds: float) -> void:
	if _stroke == null:
		return
	var e := _editor()
	var started := Time.get_ticks_usec()
	_stroke.dab(e.to_map_xz(from), e.to_map_xz(to), radius / e.map_scale(), seconds)
	e.last_dab_usec = Time.get_ticks_usec() - started


## Pushes this frame's height changes to the terrain, plants and props within the budgets.
func flush() -> void:
	var e := _editor()
	var started := Time.get_ticks_usec()
	queue_heights(_stroke.take_pending())
	work()
	e.last_flush_usec = Time.get_ticks_usec() - started


## Ends the stroke and records it (see the header). True when it changed anything.
func end_stroke() -> bool:
	var e := _editor()
	var stroke := _stroke
	_stroke = null
	_set_held(false)
	# A tier finishes rising onto its goal (a quick stroke leaves a whole tier).
	stroke.complete()
	# The last frame's changes, then everything left, the collision included (no stroke now).
	queue_heights(stroke.take_pending())
	work(true)
	var diff := stroke.finish()
	if is_instance_valid(e.terrain):
		e.terrain.settle_heights()
	if diff.is_empty():
		return false
	var record := _ground_record(stroke.start_heights, stroke.changed)
	(
		e
		. history
		. record(
			{
				"label": _label,
				"undo": apply_diff.bind(diff, false, record),
				"redo": apply_diff.bind(diff, true, record),
				"bytes": int(diff.bytes) + int(record["props_bytes"]),
			}
		)
	)
	e.edited.emit()
	return true


## The ground side of a finished height edit over sample rect `changed` from heights `start`
## (end_stroke, end_external): the props rows before and after, the crossings, walls and
## structures that followed the ground, and "props_bytes"; kept rocks (RockKeeper) join it when
## their worker lands, before anything can read it (finish_work), and the regeneration waits for
## them, after the water has followed the ground (P4-3).
func _ground_record(start: PackedFloat32Array, changed: Rect2i) -> Dictionary:
	var record := {}
	_fill_record(record, start, changed, _editor().document.water_dressing)
	return record


## _ground_record() into `record`, in place (a released external stroke's, once its snap has
## drained), with `wet` the wet dressing as the stroke left it. With `defer` (_end_release) the
## water's refresh waits while a water edit is in flight (the release's own landing, whose worker
## has just started): WaterEditor.refresh() would wait for that worker and land it whole in this
## frame (57-70 ms of a 60-86 ms frame after a river's release, card perf-held-river). work() starts
## the refresh once the edit has landed on its own frames, so the landings keep their order.
func _fill_record(
	record: Dictionary, start: PackedFloat32Array, changed: Rect2i, wet: Variant, defer := false
) -> void:
	var e := _editor()
	record.merge({"props_before": {}, "props_after": {}, "kept": {}})
	for cell in _prop_start:
		record.props_before[cell] = (_prop_start[cell] as Dictionary).duplicate(true)
		record.props_after[cell] = e.props.cell_rows(cell).duplicate(true)
	record["props_bytes"] = _props_bytes()
	var area := regenerated_area(changed)
	var changed_world := MaskBrush.sample_rect_to_world(e.document, changed)
	record["crossings"] = e.crossings.follow(changed_world)
	record["walls"] = e.walls.follow(changed_world)
	record["structures"] = e.structures.follow(changed_world)
	var water := {"record": record, "start": start, "changed": changed, "area": area, "wet": wet}
	if defer and e.water.is_working():
		_release_water = water
		return
	_refresh_water(water)


## The wet dressing and the water surface after a height edit (WaterEditor.refresh), then its rock
## keeping or its regeneration; `r` is _fill_record()'s {"record", "start", "changed", "area",
## "wet"}.
func _refresh_water(r: Dictionary) -> void:
	var e := _editor()
	var changed: Rect2i = r.changed
	e.water.refresh(
		func() -> void:
			if not e.rock_keeper.start(r.start, changed, r.area, r.record, _rocks, r.wet):
				regenerate(changed)
	)


## The history bytes of the props rows the current snap changed (before and after).
func _props_bytes() -> int:
	var n := 0
	for cell in _prop_start:
		n += PropRows.rows_bytes(_prop_start[cell]) * 2
	return n


# ============================================================================
# External strokes (the terraforming bridge writes the heights)
# ============================================================================


## Starts a stroke whose heights another writer puts into the document (TerraBridge, from the
## core's derive; card terraform-p2-bridge): the snap starts from the heights as they are now,
## and the terrain treats the stroke as held. external_rect() takes each frame's changed rect,
## end_external() finishes and returns the ground record instead of recording it (the caller's
## gesture entry holds it). False when the map cannot be sculpted or a stroke is in progress.
## Without `wait` (the core's Sculpt press, card terraform-p2-sculpt) it never waits for a worker:
## the main-thread leftovers of the edit before are done at once, and while the water's worker or
## the rock keeper's still runs (their landing reads this snap's start) it returns false and starts
## nothing, for the caller to try again on a later frame.
func begin_external(wait := true) -> bool:
	var e := _editor()
	if not e.can_sculpt() or _stroke != null or _external:
		return false
	if wait:
		finish_work()
	else:
		if e.water.is_working() or e.rock_keeper.is_running():
			return false
		work(true)
		finish_keep(false)
		# The landing just run may have started the water's worker again.
		if e.water.is_working() or e.rock_keeper.is_running():
			return false
	_external = true
	_external_before = e.document.heights.duplicate()
	_external_rect = Rect2i()
	begin_snap(_external_before, true)
	_set_held(true)
	return true


## True between begin_external() and end_external().
func is_external() -> bool:
	return _external


## One frame of an external stroke: the document samples of `rect` were written; the chunks and
## the snap follow within the budgets (a sculpt flush's path).
func external_rect(rect: Rect2i) -> void:
	if not _external or not rect.has_area():
		return
	_external_rect = rect if not _external_rect.has_area() else _external_rect.merge(rect)
	queue_heights(rect)
	work()


## One held frame of an external stroke whose heights stay in the derive (card terraform-p3-held:
## the document's heights are written once, at the end): `derive`'s heights over document rect
## `rect` go into the stroke's live heights in place (TerraDerive.write_doc; live_heights()), and
## the plants and props follow them within the snap budget, queued only where a sample moved more
## than snap_eps_m since it was last queued (TerraDerive.doc_moved; end_external() snaps the rest
## exactly). Nothing else follows mid-stroke: the displaced grid and the shade field read the
## derive themselves, the brush reads the live heights. `land` (a Callable(rect: Rect2i) -> bool)
## writes the document's heights over the stroke's rect at end_external(). Returns the document
## rect whose heights changed.
func external_derived(rect: Rect2i, derive: RefCounted, land: Callable) -> Rect2i:
	if not _external or not rect.has_area():
		return Rect2i()
	var e := _editor()
	if _external_live.size() != e.document.sample_count():
		_external_live = e.document.heights.duplicate()
		_external_snapped = e.document.heights.duplicate()
		if is_instance_valid(e.terrain) and e.terrain.ground_grid != null:
			e.terrain.ground_grid.live_heights = _external_live
	var written: Rect2i = derive.call("write_doc", "H2", rect, _external_live)
	_external_land = land
	_external_derive = derive
	if not written.has_area():
		return written
	_external_fed = written if not _external_fed.has_area() else _external_fed.merge(written)
	_external_rect = written if not _external_rect.has_area() else _external_rect.merge(written)
	var columns := e.document.samples_x()
	var moved: Rect2i = derive.call(
		"doc_moved", written, columns, _external_live, _external_snapped, snap_eps_m
	)
	last_held_written = written
	last_held_queued = moved
	_queue_snap(moved)
	_worked_frame = Engine.get_process_frames()
	if not _ending:
		_snap(SNAP_BUDGET_USEC)
	return written


## The heights the ground has now at the document's samples: a fed external stroke's live heights
## (external_derived), else the document's own.
func live_heights() -> PackedFloat32Array:
	if _external and _external_live.size() == _editor().document.sample_count():
		return _external_live
	return _editor().document.heights


## Ends an external stroke: everything left, the collision included, the terrain settled, the
## water and the followers updated, and the ground record returned ({} when nothing changed):
## _ground_record()'s keys plus "rect" (document samples) and "before" (the heights the stroke
## started from). A fed stroke's heights are written into the document first (its `land`, else
## from the live heights) and queued as one edit, its collision tiles built on a worker
## (TerrainCollision.flush_async: they land on the next frames; finish_work() lands them at once).
## With spread_release its snap drains on the frames after and the record returned is filled then,
## in place (releasing() meanwhile; has_work() holds, finish_work() fills it at once).
func end_external() -> Dictionary:
	if not _external:
		return {}
	var e := _editor()
	var t := Time.get_ticks_usec()
	last_end_usec = {}
	if _external_fed.has_area():
		var fed := _external_fed
		if not (_external_land.is_valid() and bool(_external_land.call(fed))):
			_copy_rect(_external_live, e.document.heights, fed)
		t = _lap("land", t)
		# The plants and props already stand on these heights (the snap followed the live ones).
		_queue_terrain(fed)
		t = _lap("queue", t)
		# The stroke's collision tiles build on a worker and land on the next frames, the old tiles
		# answering rays meanwhile (TerrainCollision.flush_async; card terraform-p3-followers).
		var collision := _collision_of(e)
		if collision != null:
			last_collision_tiles = collision.flush_async(e.document)
			_collision_dirty = false
		t = _lap("collision", t)
		# The samples the held frames left under snap_eps_m of their last snap: every one whose bits
		# differ from the heights it was queued at snaps with the rest of the queue (below).
		if _external_derive != null:
			var columns := e.document.samples_x()
			var heights := e.document.heights
			last_release_queued = _external_derive.call(
				"doc_moved", fed, columns, heights, _external_snapped, -1.0
			)
			_queue_snap(last_release_queued)
		t = _lap("moved", t)
	_external_live = PackedFloat32Array()
	if is_instance_valid(e.terrain) and e.terrain.ground_grid != null:
		e.terrain.ground_grid.live_heights = PackedFloat32Array()
	_external_snapped = PackedFloat32Array()
	_external_derive = null
	_external_fed = Rect2i()
	_external_land = Callable()
	_external = false
	_ending = false
	_set_held(false)
	# The snap left drains on the frames after, within the snap budget (see the header), unless a
	# landing already waits (it keeps its order: everything at once, as before).
	var spread := spread_release and not _landing.is_valid()
	work(true, not spread)
	last_end_usec["terrain"] = last_terrain_usec
	last_end_usec["snap"] = last_snap_usec if not spread else 0
	t = _lap("work", t)
	if is_instance_valid(e.terrain):
		e.terrain.settle_heights()
	t = _lap("settle", t)
	var rect := _external_rect
	var before := _external_before
	_external_rect = Rect2i()
	_external_before = PackedFloat32Array()
	if not rect.has_area():
		return {}
	var record := {"rect": rect, "before": before}
	var wet := e.document.water_dressing
	if spread and not _snap_windows.is_empty():
		# The history entry's size meanwhile: the props the held frames snapped (the drain adds few).
		record["props_bytes"] = _props_bytes()
		_release = {"record": record, "start": before, "rect": rect, "wet": wet}
	else:
		_fill_record(record, before, rect, wet)
	_lap("record", t)
	return record


## The release of a fed external stroke begins (TerraSculpt.end_stroke and cancel_stroke, before
## their last landings): external_derived() from now on queues its snap without taking a share of
## it, since end_external() leaves the whole queue to the frames after.
func ending_external() -> void:
	_ending = _external


## True while a released external stroke's snap still drains (end_external): its ground record is
## filled once it has (has_work() holds meanwhile; finish_work() drains it at once).
func releasing() -> bool:
	return not _release.is_empty()


## The release's ground record, once its snap has drained (work()).
func _end_release() -> void:
	var r := _release
	_release = {}
	_fill_record(r.record, r.start, r.rect, r.wet, true)


## Notes the microseconds since `since` as part `part` of last_end_usec; returns now.
func _lap(part: String, since: int) -> int:
	var now := Time.get_ticks_usec()
	last_end_usec[part] = now - since
	return now


## Abandons the stroke, putting every sample, plant and prop back exactly.
func cancel_stroke() -> void:
	var e := _editor()
	var stroke := _stroke
	_stroke = null
	_set_held(false)
	_snap_windows.clear()
	var rect := stroke.revert()
	for cell in _snap_start:
		var start: Dictionary = _snap_start[cell]
		var current: Dictionary = e.scatter.cell_rows(cell) if is_instance_valid(e.scatter) else {}
		for asset_id in start:
			var rows: PackedFloat32Array = current.get(asset_id, PackedFloat32Array())
			if rows.size() == (start[asset_id] as PackedFloat32Array).size():
				e.scatter.move_rows(cell, asset_id, start[asset_id], PropRows.all_rows(rows))
	for cell in _prop_start:
		e.set_prop_cell(cell, _prop_start[cell])
	_snap_start.clear()
	_prop_start.clear()
	# The collision was never updated during the stroke; the tiles it marked are refilled with
	# the reverted heights (cheap, and right even when tiles were waiting from before the stroke).
	if rect.has_area() and is_instance_valid(e.terrain):
		e.terrain.queue_heights(rect)
	work(true)
	if is_instance_valid(e.terrain):
		e.terrain.settle_heights()


# ============================================================================
# Undo, redo and live edits
# ============================================================================


## Undo (`redo` false) or redo of a sculpt stroke: the heights side, the terrain and collision,
## generated plants snapped to the restored ground and their area regenerated, props set to the
## rows recorded for that side (`record`: {"props_before", "props_after": {cell: props rows},
## "kept": {cell: {asset id: scatter rows at the stroke's start}}, "crossings": a
## CrossingEditor.follow() record}). The rocks the stroke kept go back into the scatter on undo
## and leave it again on redo, without animation, as the props swap. All at once, or with
## `spread` queued for step() (see the header).
func apply_diff(diff: Dictionary, redo: bool, record: Dictionary, spread: bool = false) -> void:
	finish_work()
	var e := _editor()
	var before := e.document.heights.duplicate()
	var rect := HeightStroke.apply_diff(e.document, diff, redo)
	e.crossings.restore(record.get("crossings", {}), redo)
	e.walls.restore(record.get("walls", {}), redo)
	e.structures.restore(record.get("structures", {}), redo)
	if not rect.has_area():
		return
	# Props take their recorded rows, not a snap.
	begin_snap(before, false)
	queue_heights(rect)
	var prop_rows: Dictionary = record.props_after if redo else record.props_before
	after_work(_land_diff.bind(rect, prop_rows, record.kept, redo))
	if not spread:
		work(true)


## The landing of an undo, redo or live op whose heights the core's bridge already wrote
## (TerraBridge; card terraform-p2-bridge): apply_diff() without HeightStroke.apply_diff. `rect`
## is the document samples written, `before` the heights before the write (the snap's start),
## `record` the ground side end_external() returned; props take its rows for that side, kept
## rocks swap, the terrain settles and the scatter regenerates once the water has followed.
func apply_ground(
	rect: Rect2i, before: PackedFloat32Array, record: Dictionary, redo: bool, spread := false
) -> void:
	finish_work()
	var e := _editor()
	e.crossings.restore(record.get("crossings", {}), redo)
	e.walls.restore(record.get("walls", {}), redo)
	e.structures.restore(record.get("structures", {}), redo)
	if not rect.has_area():
		return
	begin_snap(before, false)
	queue_heights(rect)
	var prop_rows: Dictionary = record.get("props_after" if redo else "props_before", {})
	var kept: Dictionary = record.get("kept", {})
	if record.get("water_landed", false):
		# The core's water landing (WaterEditor.land_external) dressed this ground already.
		after_work(_land_dry.bind(rect, prop_rows, kept, redo))
	else:
		after_work(_land_diff.bind(rect, prop_rows, kept, redo))
	if not spread:
		work(true)


## apply_diff()'s rest once the ground has caught up.
func _land_diff(rect: Rect2i, prop_rows: Dictionary, kept: Dictionary, redo: bool) -> void:
	var e := _editor()
	# Unanimated: a kept rock changes hands between the scatter and the props in place.
	for cell in prop_rows:
		e.set_prop_cell(cell, prop_rows[cell], false)
	e.rock_keeper.swap(kept, redo)
	if is_instance_valid(e.terrain):
		e.terrain.settle_heights()
	e.water.refresh(regenerate.bind(rect))


## _land_diff() without the wet dressing refresh: apply_ground() after the core's water landing.
func _land_dry(rect: Rect2i, prop_rows: Dictionary, kept: Dictionary, redo: bool) -> void:
	var e := _editor()
	for cell in prop_rows:
		e.set_prop_cell(cell, prop_rows[cell], false)
	e.rock_keeper.swap(kept, redo)
	if is_instance_valid(e.terrain):
		e.terrain.settle_heights()
	regenerate(rect)


## Starts snapping rows onto ground that stood at heights `before` (a stroke's start, or the
## document before an undo): each cell's rows are taken as they are when it is first snapped.
## `snap_props` false leaves the props to the rows an undo, redo or live edit records.
func begin_snap(before: PackedFloat32Array, snap_props: bool) -> void:
	var e := _editor()
	_snap_before = before
	_snap_windows.clear()
	_snap_start.clear()
	_prop_start.clear()
	_snap_props = snap_props
	_aligned = DressingGround.aligned_assets(e.document.biome_ids, e.palette_root)
	_rocks = RockKeep.rock_assets(e.document.biome_ids, e.palette_root)


## Runs `then` once the queued work has drained: at the end of work(true), or on a frame of
## its own after the collision's (step()). The snap ends there (props snap again, start rows
## are dropped).
func after_work(then: Callable) -> void:
	_landing = then


## The props cells the current snap changed, as they were before it (cell -> rows).
func props_started() -> Dictionary:
	return _prop_start


## True while queued plant and prop snapping is left (props_started() is complete once it is not).
func snapping() -> bool:
	return not _snap_windows.is_empty()


## The rock assets of the current snap (RockKeep.rock_assets).
func rocks() -> Dictionary:
	return _rocks


# ============================================================================
# The queue
# ============================================================================


## True while terrain, collision, snapping or a landing from a sculpt stroke, an undo or a live
## edit is still being spread over frames, a stroke's rock keeping is still running, or a water
## edit is computing or landing.
func has_work() -> bool:
	var e := _editor()
	return (
		not _snap_windows.is_empty()
		or not _release.is_empty()
		or not _release_water.is_empty()
		or (_collision_dirty and _stroke == null and not _external)
		or (is_instance_valid(e.terrain) and e.terrain.has_height_work())
		or e.rock_keeper.is_running()
		or e.water.is_working()
		or _landing.is_valid()
	)


## One frame's share of the height work (a landing water edit's first, WaterEditor.step()), at
## most once per frame whoever calls (AuthoringEditor.tick(), AuthoringController every frame, a
## live edit's driver).
func step() -> void:
	_editor().water.step()
	if Engine.get_process_frames() != _worked_frame and has_work():
		work()
		finish_keep(false)


## Does every piece of height work still waiting (a water edit still computing or landing,
## terrain, collision, snapping, settling rebuilds, an apply's landing, a stroke's rock
## keeping), at once.
func finish_work() -> void:
	var e := _editor()
	e.water.finish_work()
	if has_work():
		work(true)
	if has_work():
		# An apply's landing settled the terrain (rebuilds queued) and refreshed the wet dressing.
		e.water.finish_work()
		work(true)
	finish_keep(true)
	var collision := _collision_of(e)
	if collision != null:
		collision.finish()  # A release's worker build (end_external).


## The terrain's collision tiles once built (AuthoredTerrain.COLLISION_NAME), else null.
static func _collision_of(e: AuthoringEditor) -> TerrainCollision:
	if not is_instance_valid(e.terrain):
		return null
	return e.terrain.get_node_or_null(NodePath(AuthoredTerrain.COLLISION_NAME)) as TerrainCollision


## Queues the chunks, collision and plant snap over the samples of `sample_rect`.
func queue_heights(sample_rect: Rect2i) -> void:
	if not sample_rect.has_area():
		return
	_queue_terrain(sample_rect)
	_queue_snap(sample_rect)


## queue_heights()'s terrain half: the chunks (and the terrain's followers) and the collision.
func _queue_terrain(sample_rect: Rect2i) -> void:
	var e := _editor()
	# Without a terrain there is no collision to update (nor would it ever be marked clean).
	if is_instance_valid(e.terrain):
		e.terrain.queue_heights(sample_rect)
		e.terrain.mark_collision(sample_rect)
		_collision_dirty = true


## queue_heights()'s snap half: the cells whose plants and props stand on the samples.
func _queue_snap(sample_rect: Rect2i) -> void:
	if not sample_rect.has_area():
		return
	var doc := _editor().document
	var grid := Rect2i(0, 0, doc.samples_x(), doc.samples_z())
	# A row's height reads its triangle's corners and its normal their neighbours: two samples.
	var reach := sample_rect.grow(2).intersection(grid)
	var window := MaskBrush.sample_rect_to_world(doc, reach)
	for cell in ScatterGenerator.cells_in_bounds(window):
		var queued: Rect2 = _snap_windows.get(cell, Rect2())
		_snap_windows[cell] = window if queued.size == Vector2.ZERO else queued.merge(window)


## One frame of height work within the budgets (at most once per frame; step() calls it on
## frames without a dab so the work drains). `everything` ignores the budgets. Spread over
## frames, the collision (the tiles the edit marked, TerrainCollision: about 0.1 ms each) waits
## for a frame the chunks and the snap left free, and a landing for the frame after. `snap` false
## leaves the snap to the next frames (a release, end_external); a released stroke's record is
## filled on the frame its snap has drained (_end_release).
func work(everything: bool = false, snap: bool = true) -> void:
	var e := _editor()
	_worked_frame = Engine.get_process_frames()
	var busy := (
		not _snap_windows.is_empty()
		or (is_instance_valid(e.terrain) and e.terrain.has_height_work())
	)
	var started := Time.get_ticks_usec()
	if is_instance_valid(e.terrain):
		e.terrain.process_heights(-1 if everything else TERRAIN_BUDGET_USEC)
	last_terrain_usec = Time.get_ticks_usec() - started
	started = Time.get_ticks_usec()
	# Not mid-stroke: the brush reads the document meanwhile (raycast_ground).
	var collide := (
		_collision_dirty
		and _stroke == null
		and not _external
		and is_instance_valid(e.terrain)
		and (everything or not busy)
	)
	if collide:
		last_collision_tiles = e.terrain.flush_collision()
		_collision_dirty = false
	last_collision_usec = Time.get_ticks_usec() - started
	if snap:
		_snap(-1 if everything else SNAP_BUDGET_USEC)
	if _landing.is_valid() and ((everything and snap) or not (busy or collide)):
		var landing := _landing
		_landing = Callable()
		_snap_props = true
		_snap_start.clear()
		landing.call()
	if not _release.is_empty() and _snap_windows.is_empty():
		_end_release()
	if not _release_water.is_empty() and not e.water.is_working():
		var water := _release_water
		_release_water = {}
		_refresh_water(water)


## Applies the last stroke's kept rocks once their worker is done (`wait`: waits), then
## requests the stroke's regeneration.
func finish_keep(wait: bool) -> void:
	regenerate(_editor().rock_keeper.finish(wait, _rocks, _aligned, _snap_start))


## Regenerates the scatter over the sample rectangle `rect` of a height edit.
func regenerate(rect: Rect2i) -> void:
	var e := _editor()
	if not is_instance_valid(e.scatter) or not rect.has_area():
		return
	e.scatter.request_region(regenerated_area(rect))


## The map XZ rectangle whose density-side inputs a height edit of sample rectangle `rect`
## changes; request_region() then grows it by each species' reach plus one step.
func regenerated_area(rect: Rect2i) -> Rect2:
	var doc := _editor().document
	var cell_step := doc.sample_step()
	# Normals need one step more than request_region() adds, the rules read curvature
	# CURVATURE_RADIUS_M out and face proximity FACE_NEAR_RADIUS_M more.
	var reach := TerrainRules.CURVATURE_RADIUS_M + ScatterGround.FACE_NEAR_RADIUS_M
	return MaskBrush.sample_rect_to_world(doc, rect).grow(
		maxf(cell_step.x, cell_step.y) * 2.0 + reach
	)


# ============================================================================
# Snapping plants and props
# ============================================================================


## Snaps plants and props in the queued cells until `budget_usec` is spent (at least one
## cell; negative: all).
func _snap(budget_usec: int) -> void:
	var started := Time.get_ticks_usec()
	var rows := 0
	var cells := 0
	for cell in _snap_windows.keys():
		if cells > 0 and budget_usec >= 0 and Time.get_ticks_usec() - started >= budget_usec:
			break
		var window: Rect2 = _snap_windows[cell]
		_snap_windows.erase(cell)
		rows += _snap_cell(cell, window)
		cells += 1
	last_snap_usec = Time.get_ticks_usec() - started
	last_snap_rows = rows


## Moves the scatter rows and props of `cell` whose XZ lies in `window` onto the current
## ground. Returns how many rows moved.
func _snap_cell(cell: Vector2i, window: Rect2) -> int:
	var e := _editor()
	var grid := GroundSnap.grid_of(e.document)
	var after := live_heights()
	var moved := 0
	if is_instance_valid(e.scatter):
		var current: Dictionary = e.scatter.cell_rows(cell)
		if not _snap_start.has(cell):
			_snap_start[cell] = current.duplicate(true)
		var start: Dictionary = _snap_start[cell]
		for asset_id in current.keys():
			var rows: PackedFloat32Array = current[asset_id]
			var from: PackedFloat32Array = start.get(asset_id, PackedFloat32Array())
			if from.size() != rows.size():
				# The cell's rows changed since the stroke began (a regeneration, or a live water's
				# drowned rows taken out, ScatterHide.drop_all): each row still there keeps its start.
				from = restarted_rows(from, rows)
				start[asset_id] = from
			var tilt := _aligned.has(asset_id)
			var cap := RockKeep.MAX_TILT_RAD if _rocks.has(asset_id) else PI
			var snapped_rows := GroundSnap.snap_rows(
				from, rows, _snap_before, after, grid, tilt, window, cap
			)
			moved += _apply_moved(e.scatter, cell, asset_id, snapped_rows)
	if _snap_props and is_instance_valid(e.props):
		var placed: Dictionary = e.props.cell_rows(cell)
		if not placed.is_empty() and not _prop_start.has(cell):
			_prop_start[cell] = placed.duplicate(true)
		var start_props: Dictionary = _prop_start.get(cell, {})
		for asset_id in placed.keys():
			var rows: PackedFloat32Array = placed[asset_id]
			var from: PackedFloat32Array = start_props.get(asset_id, PackedFloat32Array())
			if from.size() != rows.size():
				continue
			var bed := _prop_bedding(asset_id)
			var cap := RockKeep.MAX_TILT_RAD if bed.z > 0.0 else PI
			var snapped_rows := GroundSnap.rebed_props(
				from, rows, _snap_before, after, grid, bed.x > 0.0, window, bed.y, cap
			)
			moved += _apply_moved(e.props, cell, asset_id, snapped_rows)
	return moved


## The snap's start rows for `rows` (the cell's rows drawn now, in their order) when the cell's rows
## changed since `start` was taken: a row of `start` (same identity, ScatterRows.row_keys: X, Z and
## scale) keeps its start row, a row new since then starts as drawn (it was generated on the ground
## the stroke started from: the document's heights stay the start's until the stroke ends). Taking
## the drawn rows whole re-snapped rows the stroke had already moved: a held river's release drops
## its drowned rows, and the snap after it tilted and bedded every rock again (card
## scatter-after-stroke). Pure.
static func restarted_rows(
	start: PackedFloat32Array, rows: PackedFloat32Array
) -> PackedFloat32Array:
	var stride := MapDocument.ROW_STRIDE
	var at := {}
	var start_keys := ScatterRows.row_keys(start.to_byte_array().to_int32_array())
	for r in start_keys.size():
		at[start_keys[r]] = r
	var out := rows.duplicate()
	var keys := ScatterRows.row_keys(rows.to_byte_array().to_int32_array())
	for r in keys.size():
		if not at.has(keys[r]):
			continue
		var s: int = at[keys[r]] * stride
		for k in stride:
			out[r * stride + k] = start[s + k]
	return out


static func _apply_moved(
	node: AuthoredScatter, cell: Vector2i, asset_id: String, snapped_rows: Dictionary
) -> int:
	var moved: PackedInt32Array = snapped_rows.moved
	if moved.is_empty():
		return 0
	if not node.move_rows(cell, asset_id, snapped_rows.rows, moved):
		var rows: Dictionary = node.cell_rows(cell).duplicate()
		rows[asset_id] = snapped_rows.rows
		node.set_cells({cell: rows}, false)
	return moved.size()


## Copies the samples of `rect` from `src` into `dst` (both the document's grid) in place: a fed
## stroke's heights when the derive is busy at its end (end_external).
func _copy_rect(src: PackedFloat32Array, dst: PackedFloat32Array, rect: Rect2i) -> void:
	var nx := _editor().document.samples_x()
	for z in range(rect.position.y, rect.end.y):
		var row := z * nx
		for x in range(rect.position.x, rect.end.x):
			dst[row + x] = src[row + x]


## Prop `asset_id`'s bedding: x 1 when normal-aligned, y its footing, z 1 for a (tilt-capped) rock.
func _prop_bedding(asset_id: String) -> Vector3:
	if not _prop_rules.has(asset_id):
		var rule := _editor().rule_for_asset(asset_id)
		var align := 1.0 if rule.get("align", "") == "normal" else 0.0
		var rock := 1.0 if RockKeep.is_rock(rule) else 0.0
		_prop_rules[asset_id] = Vector3(align, GroundSnap.footing_radius(rule), rock)
	return _prop_rules[asset_id]
