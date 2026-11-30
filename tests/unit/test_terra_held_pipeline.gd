extends GutTest
## The held frame off the main thread (card terraform-p3-held-path round 2). Three changes, each
## pinned here as landing the same bits as what it replaced:
## - Pipelined held frames (TerraSession "Pipelined held frames"): a held frame's derive starts on
##   the derive's thread and is taken a frame later, so after each take the session answers exactly
##   as a synchronous held derive did a frame before, and the last take equals it and a fresh
##   derive. A pipelined frame no held frame takes lands from the session's own poll.
## - The held snap's filter (TerraDerive.doc_moved; HeightEditor.snap_eps_m): a held frame queues
##   the snap only where a sample moved more than the eps since it was last queued, and the release
##   queues every sample whose bits still differ and drains it in its frame, landing as the
##   unfiltered, synchronous stroke does.
## - The smooth stage's passes once over the region's bounding rect: a region of two far-apart blobs
##   (the rect holds tiles outside it) derives the bits of a whole derive. The golden digests
##   (test_terra_golden, a smooth stroke in the corpus) pin the whole derive to the per-tile passes.

const StrokeKind := preload("res://utils/terraform/kinds/stroke/stroke_kind.gd")
const STATE := {"sheet": "core", "mood": "summer", "elevation": 45.0}
const SECONDS := 1.0 / 30.0
const CELLS := Vector2i(12, 12)
const MAX_FRAMES := 600
const FRAMES := 14

var _rigs: Array[TerraRig] = []


func after_each() -> void:
	TerraCore.switch_override = null
	TerraSession.pipeline_held = true
	HeightEditor.snap_eps_m = 0.001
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


## A held Smooth through the editor's routes along map XZ `a` -> `b`, a frame apart; returns the
## frames whose queued snap rect was smaller than their written one.
func _held_smooth(rig: TerraRig, a: Vector2, b: Vector2) -> int:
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
	assert_false(e.heights.snapping(), "the release drained every queued snap in its frame")
	return smaller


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
