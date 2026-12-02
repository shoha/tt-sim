extends GutTest
## The held frame off the main thread (card terraform-p3-held-path round 2). Three changes, each
## pinned here as landing the same bits as what it replaced:
## - Pipelined held frames (TerraSession "Pipelined held frames"): a held frame's derive starts on
##   the derive's thread and is taken a frame later, so after each take the session answers exactly
##   as a synchronous held derive did a frame before, and the last take equals it and a fresh
##   derive. A pipelined frame no held frame takes lands from the session's own poll.
## - The held snap's filter (TerraDerive.doc_moved; HeightEditor.snap_eps_m): a held frame queues
##   the snap only where a sample moved more than the eps since it was last queued, and the release
##   queues every sample whose bits still differ, landing as the unfiltered, synchronous stroke
##   does.
## - The release's snap spread over the frames after it (HeightEditor.spread_release; card
##   terraform-p3-release): drained within DRAIN_FRAMES, the plants where a one-frame drain leaves
##   them, the record filled once drained; and compact()'s appends folded in place.
## - The smooth stage's passes once over the region's bounding rect: a region of two far-apart blobs
##   (the rect holds tiles outside it) derives the bits of a whole derive. The golden digests
##   (test_terra_golden, a smooth stroke in the corpus) pin the whole derive to the per-tile passes.

const StrokeKind := preload("res://utils/terraform/kinds/stroke/stroke_kind.gd")
const STATE := {"sheet": "core", "mood": "summer", "elevation": 45.0}
const SECONDS := 1.0 / 30.0
const CELLS := Vector2i(12, 12)
const MAX_FRAMES := 600
const FRAMES := 14
## A release's spread snap drains within this many frames (HeightEditor.spread_release; about three
## at 320 ft, card terraform-p3-release).
const DRAIN_FRAMES := 30
const MEADOW := "grassland_meadow_summer_s1"

var _rigs: Array[TerraRig] = []


func after_each() -> void:
	TerraCore.switch_override = null
	TerraSession.pipeline_held = true
	HeightEditor.snap_eps_m = 0.001
	HeightEditor.spread_release = true
	for rig in _rigs:
		if is_instance_valid(rig.root):
			rig.root.free()
	_rigs.clear()


func _settle(s: TerraSession) -> bool:
	for i in MAX_FRAMES:
		if s.is_ready():
			return true
		await get_tree().process_frame
	return s.is_ready()


## A session over the corpus's terrain on a small flat map, attached, in the tree, settled.
func _session() -> TerraSession:
	var doc := MapDocument.create_flat(CELLS, "grass", "v", 3)
	doc.terra = TerraCorpus.build(CELLS).terra
	var s := TerraSession.new()
	add_child_autofree(s)
	assert_true(s.attach(doc), "the session attaches")
	assert_true(await _settle(s), "the attach derive lands")
	return s


## Held frame k of a smooth stroke along (-3, -2) -> (3, 2): its edit (the first adds prim `id`).
func _frame(k: int, id: int) -> Dictionary:
	var a := Vector2(-3, -2).lerp(Vector2(3, 2), float(k) / FRAMES)
	var b := Vector2(-3, -2).lerp(Vector2(3, 2), float(k + 1) / FRAMES)
	var dabs := StrokeKind.capsule_dabs(a, b, 2.0, SECONDS, StrokeKind.SMOOTH)
	if k == 0:
		return {"op": "add", "kind": TerraCore.STROKE, "data": dabs}
	return {"op": "append", "id": id, "data": dabs}


func test_pipelined_held_frames_land_the_synchronous_heights_a_frame_later() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var piped := await _session()
	var sync := await _session()
	var id := -1
	var late := 0
	for k in FRAMES:
		if k > 1:
			assert_true(piped.take_held(true), "frame %d: the frame before is taken" % k)
			late += 0 if piped.digests() == sync.digests() else 1
		# As TerraSculpt: the add at once, the appends lagged; each session its own copy (a held
		# append grows the document's floats in place).
		var edit := _frame(k, id)
		var got := piped.apply_held(edit.duplicate(true), k > 0)
		assert_eq(sync.apply_held(edit.duplicate(true)), got, "frame %d: the same id" % k)
		id = got if k == 0 else id
		assert_eq(piped.held_pending(), k > 0, "frame %d: pipelined after the add" % k)
	assert_eq(late, 0, "after every take: the synchronous derive of the frame before")
	assert_true(piped.take_held(true), "the last frame is taken")
	assert_false(piped.held_pending(), "nothing in flight")
	assert_eq(piped.digests(), sync.digests(), "the last take: the synchronous heights")
	assert_eq(
		piped.digests(), TerraCache.digests_of(TerraCache.derive_for(piped.terra, piped.doc))
	)


func test_a_pipelined_frame_no_held_frame_takes_lands_from_the_poll() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var piped := await _session()
	var sync := await _session()
	var id := piped.apply_held(_frame(0, -1))
	sync.apply_held(_frame(0, -1))
	piped.apply_held(_frame(1, id), true)
	sync.apply_held(_frame(1, id))
	assert_true(piped.held_pending(), "pipelined")
	assert_false(piped.is_ready(), "the held derive runs on its thread")
	assert_true(await _settle(piped), "the session's poll takes it")
	assert_eq(piped.digests(), sync.digests(), "and it answers as the synchronous frame")


func test_doc_moved_queues_past_the_eps_and_the_bits_after() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var n := TerraCorpus.build(CELLS).make_derive()
	var w := 10
	var heights := PackedFloat32Array()
	heights.resize(w * 8)
	var snapped := heights.duplicate()
	heights[2 * w + 3] += 0.0005
	heights[5 * w + 7] += 0.002
	heights[6 * w + 1] -= 0.003
	var alias := snapped
	var moved: Rect2i = n.call("doc_moved", Rect2i(), w, heights, snapped, 0.001)
	assert_eq(moved, Rect2i(1, 5, 7, 2), "the tight rect of the samples past the eps")
	assert_eq(alias[5 * w + 7], heights[5 * w + 7], "snapped takes them in place")
	assert_eq(alias[2 * w + 3], 0.0, "and leaves the rest")
	assert_eq(n.call("doc_moved", Rect2i(), w, heights, snapped, 0.001), Rect2i(), "none now")
	assert_eq(n.call("doc_moved", Rect2i(0, 0, 2, 2), w, heights, snapped, -1.0), Rect2i(), "clip")
	assert_eq(
		n.call("doc_moved", Rect2i(), w, heights, snapped, -1.0),
		Rect2i(3, 2, 1, 1),
		"a negative eps: the samples whose bits differ"
	)
	assert_eq(snapped, heights, "every sample snapped")
	var short := PackedFloat32Array([1.0])
	assert_eq(n.call("doc_moved", Rect2i(), w, heights, short, 0.0), Rect2i(), "another grid")


func test_smooth_over_a_split_region_derives_the_whole_bits() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var c := TerraCorpus.build()
	var n := c.make_derive()
	n.call("derive_full")
	# One held frame smoothing two far corners of the 61 m drawing: two blobs, so the bounding rect
	# of the stage's region holds tiles outside it.
	var dabs := c.dabs(
		[[20.0, 20.0, 3.0, 0.5, 2], [12.0, 12.0, 3.0, 0.5, 2], [50.0, 48.0, 3.0, 0.5, 2]]
	)
	n.call("set_prim", 9100, TerraCore.STROKE, dabs.slice(0, 5))
	n.call("derive")
	n.call("append_dabs", 9100, dabs.slice(5))
	n.call("set_held", true)
	var res: Dictionary = n.call("derive")
	n.call("set_held", false)
	assert_gt(int(res["work"]["smooth"]), 0, "the smooth stage ran over the region")
	n.call("derive")
	var twin := c.make_derive()
	twin.call("set_prim", 9100, TerraCore.STROKE, dabs)
	twin.call("derive_full")
	assert_eq(n.call("digests"), twin.call("digests"), "the bits of a whole derive")


## A held Smooth through the editor's routes along map XZ `a` -> `b`, a frame apart, its release's
## snap drained unless not `drain`; returns the frames whose queued snap rect was smaller than their
## written one.
func _held_smooth(rig: TerraRig, a: Vector2, b: Vector2, drain := true) -> int:
	var e := rig.editor
	var smaller := 0
	assert_true(e.begin_height_stroke(HeightBrush.SMOOTH, 0.0), "the stroke begins")
	for k in FRAMES:
		var p := a.lerp(b, float(k) / FRAMES)
		var q := a.lerp(b, float(k + 1) / FRAMES)
		e.stroke_dab(e.to_world(Vector3(p.x, 0, p.y)), e.to_world(Vector3(q.x, 0, q.y)), 3.0, SECONDS)
		e.flush()
		smaller += int(e.heights.last_held_queued.get_area() < e.heights.last_held_written.get_area())
		await get_tree().process_frame
	assert_true(e.end_stroke(), "the stroke is recorded")
	if drain:
		var frames := await _drain(e)
		assert_false(e.heights.snapping(), "the release's snap drained (%d frames)" % frames)
	return smaller


## Frames stepping `e`'s height work until a release's snap has drained and its record is filled
## (HeightEditor.releasing); returns how many. It returns right after the step that drained it.
func _drain(e: AuthoringEditor) -> int:
	var frames := 0
	while (e.heights.releasing() or e.heights.snapping()) and frames < DRAIN_FRAMES:
		await get_tree().process_frame
		e.step_height_work()
		frames += 1
	return frames


## A rig with the painted look on (the held frames are fed from the derive), settled.
func _painted_rig() -> TerraRig:
	var rig := await TerraRig.build(self)
	_rigs.append(rig)
	var surfaces := PainterSurfaces.new()
	assert_true(surfaces.paint(rig.root, STATE), "the painted look binds")
	assert_true(await TerraRig.settle(get_tree(), [rig]), "the load settles")
	rig.set_meta("surfaces", surfaces)
	return rig


## The corpus map carries no scatter, so the rows themselves are not compared here: the filter is
## pinned by its rects (doc_moved above), the release's residual queue and the drain.
func test_a_filtered_pipelined_held_smooth_lands_as_the_whole_one() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	TerraCore.switch_override = true
	var fast := await _painted_rig()
	var whole := await _painted_rig()
	var a := Vector2(-6, -5)
	var b := Vector2(6, 5)
	var smaller := await _held_smooth(fast, a, b)
	assert_gt(smaller, 0, "a held Smooth frame queued less than it changed")
	var residual := fast.editor.heights.last_release_queued
	assert_true(residual.has_area(), "the release queued the samples left under the eps")
	TerraSession.pipeline_held = false
	HeightEditor.snap_eps_m = -1.0
	assert_eq(await _held_smooth(whole, a, b), 0, "unfiltered: every changed sample queued")
	assert_eq(fast.doc.heights, whole.doc.heights, "the release writes the same heights")
	assert_true(await TerraRig.settle(get_tree(), [fast, whole]), "both settle")
	assert_eq(fast.digests(), whole.digests(), "and the same derive")
	for rig: TerraRig in [fast, whole]:
		(rig.get_meta("surfaces") as PainterSurfaces).release()


## A painted rig (as _painted_rig) with a meadow's plants over the middle of the map, settled.
func _planted_rig() -> TerraRig:
	TerraCore.switch_override = true
	var rig := await TerraRig.build(self, true, true)
	_rigs.append(rig)
	var editor := rig.editor
	assert_true(editor.begin_stroke(MaskBrush.PAINT, MEADOW), "the meadow paints")
	for z in range(-14, 15, 2):
		editor.stroke_dab(Vector3(-14, 0, z), Vector3(14, 0, z), 2.0, 3.0)
	editor.end_stroke()
	var surfaces := PainterSurfaces.new()
	assert_true(surfaces.paint(rig.root, STATE), "the painted look binds")
	assert_true(await TerraRig.settle(get_tree(), [rig]), "the meadow grows")
	rig.set_meta("surfaces", surfaces)
	return rig


## Every scatter row of `rig`, cell by cell and asset by asset in sorted order, with each cell's
## coordinates first.
func _rows(rig: TerraRig) -> PackedFloat32Array:
	var scatter := rig.editor.scatter
	var out := PackedFloat32Array()
	var cells := scatter.cell_keys()
	cells.sort()
	for cell: Vector2i in cells:
		out.append_array(PackedFloat32Array([cell.x, cell.y]))
		var by_asset: Dictionary = scatter.cell_rows(cell)
		var assets := by_asset.keys()
		assets.sort()
		for asset_id: String in assets:
			out.append_array(by_asset[asset_id])
	return out


## The release's snap spread over the frames after it (HeightEditor.spread_release, card
## terraform-p3-release) leaves every plant where a drain in the release's own frame does, fills the
## record only then, and settles to the same map.
func test_a_spread_release_snaps_the_plants_as_a_one_frame_drain() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var spread := await _planted_rig()
	var whole := await _planted_rig()
	assert_gt(_rows(spread).size(), 1000, "the meadow's plants")
	assert_eq(_rows(spread), _rows(whole), "the twins start alike")
	var a := Vector2(-6, -5)
	var b := Vector2(6, 5)
	await _held_smooth(spread, a, b, false)
	var e := spread.editor
	assert_true(e.heights.releasing(), "the release left its snap to the frames after")
	assert_true(e.heights.has_work(), "and holds the height work meanwhile")
	var frames := await _drain(e)
	gut.p("the release's snap drained in %d frames" % frames)
	assert_false(e.heights.releasing(), "drained, the record filled")
	assert_lt(frames, DRAIN_FRAMES, "within the frames allowed")
	var spread_rows := _rows(spread)
	HeightEditor.spread_release = false
	await _held_smooth(whole, a, b, false)
	assert_false(whole.editor.heights.releasing(), "off: nothing left to the frames after")
	assert_false(whole.editor.heights.snapping(), "off: drained in the release's frame")
	assert_eq(spread_rows, _rows(whole), "the rows a one-frame drain leaves")
	assert_true(await TerraRig.settle(get_tree(), [spread, whole]), "both settle")
	assert_eq(_rows(spread), _rows(whole), "and the same plants once regrown")
	assert_eq(spread.doc.heights, whole.doc.heights, "the same heights")
	assert_eq(spread.digests(), whole.digests(), "the same derive")
	for rig: TerraRig in [spread, whole]:
		(rig.get_meta("surfaces") as PainterSurfaces).release()


## A released stroke's record is filled at once while a water edit still lands, and its water
## refresh (the dressing, then the rock keeping or the regeneration) waits until that landing is
## done instead of landing it whole in the frame (HeightEditor._fill_record; card perf-held-river).
func test_a_release_record_fills_while_the_water_lands() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	TerraCore.switch_override = true
	var rig := await TerraRig.build(self)
	_rigs.append(rig)
	assert_true(await TerraRig.settle(get_tree(), [rig]), "the load settles")
	var e := rig.editor
	var h := e.heights
	var order: Array[String] = []
	# A water landing's last part, still to run on a later frame (WaterEditor._follow).
	e.water._follow = func() -> void:
		order.append("late" if h._release_water.is_empty() else "landing")
	e.water._follow_frame = Engine.get_process_frames()
	var record := {}
	var start := e.document.heights.duplicate()
	h._fill_record(record, start, Rect2i(10, 10, 8, 8), e.document.water_dressing, true)
	for key in ["props_before", "props_after", "kept", "props_bytes", "crossings", "walls"]:
		assert_true(record.has(key), "the record holds %s at once" % key)
	assert_true(record.has("structures"), "the record holds structures at once")
	assert_false(h._release_water.is_empty(), "the refresh waits for the landing")
	assert_true(h.has_work(), "and holds the height work meanwhile")
	h.work()
	assert_false(h._release_water.is_empty(), "not while the landing is under way")
	await get_tree().process_frame
	h.step()
	assert_eq(order, ["landing"] as Array[String], "the landing ran first, the refresh waiting")
	assert_true(h._release_water.is_empty(), "then the refresh started")
	h.finish_work()
	assert_false(e.water.is_working(), "and its dressing landed")


## The same-frame join never waits (card perf-held-river): TerraBridgeLive.join takes the held
## derive only when it is done, else leaves it pending for the next frame's held send (-2); with
## `wait` it takes a busy one (W2b's join, the measuring job's A/B).
func test_the_join_takes_only_a_done_derive() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	TerraCore.switch_override = true
	var rig := await TerraRig.build(self)
	_rigs.append(rig)
	assert_true(await TerraRig.settle(get_tree(), [rig]), "the load settles")
	var e := rig.editor
	var te := e.terra
	var bridge := te.session().bridge as TerraBridge
	var a := Vector2(-6.0, -8.0)
	var b := Vector2(6.0, -8.0)
	te.water_live.on = true
	assert_true(te.water_live.begin("river", 1, _ground(e, a)), "the press is live")
	var line := PackedVector2Array()
	var skipped := 0
	var taken := 0
	for k in 25:
		var w := _ground(e, a.lerp(b, k / 24.0))
		line.append(Vector2(w.x, w.z))
		te.water_live.river_frame(line, 1.5 * e.map_scale())
		var got := TerraBridgeLive.join(bridge)
		if got == -2:
			skipped += 1
			assert_true(te.session().held_pending(), "a busy derive stays for the next frame")
		elif got >= 0:
			taken += 1
			assert_eq(got, 0, "a derive taken without waiting was done")
		await get_tree().process_frame
	gut.p("the join took %d done derives and left %d busy ones" % [taken, skipped])
	assert_gt(taken + skipped, 0, "the held frames sent derives")
	var w := _ground(e, b + Vector2(2.0, 0.0))
	line.append(Vector2(w.x, w.z))
	te.water_live.river_frame(line, 1.5 * e.map_scale())
	if te.session().held_pending():
		assert_gt(TerraBridgeLive.join(bridge, true), -1, "waiting, the join takes a busy derive")
		assert_false(te.session().held_pending(), "and nothing stays pending")
	te.water_live.cancel()


## The ground point under map point `p` (world XZ).
func _ground(e: AuthoringEditor, p: Vector2) -> Vector3:
	var w := Vector3(p.x, 0.0, p.y)
	w.y = e.ground_height_at(w)
	return w


## compact() folds a long stroke's appends into its add exactly as concatenating them did.
func test_compact_folds_many_appends_in_order() -> void:
	var edits: Array = [{"op": "add", "kind": TerraCore.STROKE, "data": PackedFloat32Array([0.0])}]
	var want := PackedFloat32Array([0.0])
	for k in range(1, 400):
		var dabs := PackedFloat32Array([k, k + 0.5])
		edits.append({"op": "append", "id": 7, "data": dabs})
		want.append_array(dabs)
	edits[0]["id"] = 7
	edits.append({"op": "remove", "id": 3})
	edits.append({"op": "append", "id": 7, "data": PackedFloat32Array([9.0])})
	var out := TerraEditor.compact(edits)
	assert_eq(out.size(), 3, "the add with its appends, the remove, the append after it")
	assert_eq(out[0]["data"], want, "every append in order")
	assert_eq(out[2]["data"], PackedFloat32Array([9.0]), "an append after another edit stays")
	assert_eq((edits[0]["data"] as PackedFloat32Array).size(), 1, "the edits are not changed")
	# TerraEditor.edit() folds as it records: the same gesture, one edit per run.
	var kept: Array = []
	for change: Dictionary in edits:
		if not TerraEditor._fold_append(kept, change):
			kept.append(change.duplicate(true))
	assert_eq(kept.size(), 3, "folded while recorded")
	assert_eq(kept[0]["data"], want, "in place, in order")
	assert_eq(TerraEditor.compact(kept), out, "and compacts to the same edits")
