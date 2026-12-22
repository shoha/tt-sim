extends GutTest
## Card perf-stroke-waits: with TerraSculpt.defer_end (the game) a sculpt release that finds the
## ground machinery still busy (the stroke before refreshing the wet dressing on its worker, so the
## press never began the external stroke) defers its end instead of waiting in the release frame;
## TerraEditor.step runs it once the ground has caught up, and a press, an undo, finish_work or the
## map closing run it first. Each case is played on two rigs, one deferring and one ending in the
## release frame (waiting there), and leaves the same document, derived digests, heights, wet
## dressing, fingerprint and history.

const RIVER := [Vector2(46, 11), Vector2(40, 10.5), Vector2(34, 11), Vector2(29, 12)]
# Along the corpus's valley river so Raise A touches water reach and refreshes the dressing.
const PATH_A := [Vector2(-1.0, 4.0), Vector2(4.0, 6.0)]
const PATH_B := [Vector2(16.0, 30.0), Vector2(24.0, 33.0)]
const PATH_C := [Vector2(30.0, 26.0), Vector2(36.0, 30.0)]

var _rigs: Array[TerraRig] = []


func after_each() -> void:
	for rig in _rigs:
		if is_instance_valid(rig.root):
			rig.root.free()
	_rigs.clear()


## A rig with the core on, its wet dressing refreshed on a worker (the game's WaterEditor), and its
## sculpt releases deferred or not; every history entry's label and gesture land in `entries`.
func _rig(defer: bool, entries: Array) -> TerraRig:
	var rig := await TerraRig.build(self)
	_rigs.append(rig)
	rig.editor.water.use_worker = true
	rig.editor.terra.sculpt.defer_end = defer
	rig.history.recorded.connect(
		func(entry: Dictionary) -> void:
			var args := (entry.redo as Callable).get_bound_arguments()
			var g: Dictionary = args[0] if not args.is_empty() and args[0] is Dictionary else {}
			entries.append([entry.label, g.get("edits", [])])
	)
	return rig


## A Raise along `path` (map XZ) over `frames` frames; with `stepped` each frame steps the height
## work and waits a process frame, as a hand's press does, else the frames come at once (nothing
## lands between them). Returns end_stroke()'s result, or false when the press was refused.
func _raise(rig: TerraRig, path: Array, frames: int, stepped: bool) -> bool:
	var e := rig.editor
	if not e.begin_height_stroke(HeightBrush.RAISE, 0.0):
		return false
	for k in frames:
		var a: Vector2 = (path[0] as Vector2).lerp(path[1], float(k) / frames)
		var b: Vector2 = (path[0] as Vector2).lerp(path[1], float(k + 1) / frames)
		var wa := e.to_world(Vector3(a.x, 0, a.y))
		var wb := e.to_world(Vector3(b.x, 0, b.y))
		e.stroke_dab(wa, wb, 3.0, 1.0 / 30.0)
		e.flush()
		if stepped:
			e.step_height_work()
			await get_tree().process_frame
	return e.end_stroke()


## Both rigs to the case's start: a river, settled; Raise A held and released (its release starts
## the wet dressing's refresh on the worker); then Raise B, a short stroke pressed and released
## while that refresh computes, so its press never began the external stroke. The deferring rig's
## release defers; the other's waits.
func _start(defer: TerraRig, once: TerraRig) -> void:
	assert_true(await TerraRig.settle(get_tree(), [defer, once]), "the loads settle")
	for rig: TerraRig in [defer, once]:
		var line := PackedVector2Array()
		for p: Vector2 in RIVER:
			line.append(rig.corpus.at(p.x, p.y))
		assert_gt(rig.editor.terra.carve_river(line, PackedFloat32Array([1.4]), 1), 0, "a river")
	assert_true(await TerraRig.settle(get_tree(), [defer, once]), "the river lands")
	for rig: TerraRig in [defer, once]:
		assert_false(rig.doc.water_bodies.is_empty(), "the map has water")
		assert_true(await _raise(rig, PATH_A, 12, true), "Raise A")
		# The refresh starts once A's release snap has drained (HeightEditor.end_external).
		for i in 120:
			if rig.editor.water.is_working():
				break
			rig.editor.step_height_work()
			await get_tree().process_frame
		assert_true(
			rig.editor.water.is_working(), "A's release refreshes the dressing on its worker"
		)
		assert_true(await _raise(rig, PATH_B, 4, false), "Raise B, released at once")
	var sculpt := defer.editor.terra.sculpt
	assert_true(sculpt.is_ending(), "B's end is deferred")
	assert_false(defer.editor.is_stroking(), "the stroke is over for the brush")
	assert_true(defer.editor.terra.has_work(), "the deferred end is work in flight")
	assert_true(defer.editor.has_height_work(), "presses wait behind it")
	assert_eq(sculpt.waits, 0, "the deferring release did not wait")
	assert_eq(once.editor.terra.sculpt.waits, 1, "the other release waited")


## The two rigs agree once settled: the document, every derived digest, the heights, the wet
## dressing, the fingerprint and the history entries (labels and gesture edits).
func _same(defer: TerraRig, once: TerraRig, entries_defer: Array, entries_once: Array) -> void:
	assert_true(await TerraRig.settle(get_tree(), [defer, once]), "both settle")
	assert_false(defer.editor.terra.sculpt.is_ending(), "the deferred end ran")
	assert_eq(defer.digests(), once.digests(), "the document and every derived digest")
	assert_true(defer.doc.heights == once.doc.heights, "the heights")
	assert_eq(defer.doc.water_dressing, once.doc.water_dressing, "the wet dressing")
	var drift := MapFingerprint.diff(
		MapFingerprint.of(once.root, once.doc), MapFingerprint.of(defer.root, defer.doc)
	)
	assert_eq(drift, [] as Array[String], "the fingerprints")
	assert_eq(defer.history.undo_count(), once.history.undo_count(), "the undo stack")
	assert_eq(defer.history.next_redo_label(), once.history.next_redo_label(), "the redo stack")
	assert_eq(entries_defer.size(), entries_once.size(), "the same entries")
	for i in mini(entries_defer.size(), entries_once.size()):
		assert_eq(entries_defer[i][0], entries_once[i][0], "entry %d's label" % i)
		assert_true(entries_defer[i][1] == entries_once[i][1], "entry %d's edits" % i)


func _skip() -> bool:
	if TerraCore.native_available():
		return false
	pending(TerraCorpus.NO_LIBRARY)
	return true


func test_a_deferred_end_runs_on_a_later_frame_as_one_in_its_release() -> void:
	if _skip():
		return
	var ed: Array = []
	var eo: Array = []
	var defer := await _rig(true, ed)
	var once := await _rig(false, eo)
	await _start(defer, once)
	var frames := 0
	while defer.editor.terra.sculpt.is_ending() and frames < TerraRig.MAX_FRAMES:
		defer.editor.step_height_work()
		await get_tree().process_frame
		frames += 1
	assert_false(defer.editor.terra.sculpt.is_ending(), "the end ran (%d frames)" % frames)
	assert_eq(defer.editor.terra.sculpt.waits, 0, "on a frame, without a wait")
	gut.p("the deferred end ran %d frames after the release" % frames)
	await _same(defer, once, ed, eo)
	for rig: TerraRig in [defer, once]:
		rig.history.undo()
	await _same(defer, once, ed, eo)


func test_a_press_during_the_deferral_ends_it_first() -> void:
	if _skip():
		return
	var ed: Array = []
	var eo: Array = []
	var defer := await _rig(true, ed)
	var once := await _rig(false, eo)
	await _start(defer, once)
	for rig: TerraRig in [defer, once]:
		var count := rig.history.undo_count()
		assert_true(await _raise(rig, PATH_C, 8, true), "Raise C")
		if rig == defer:
			assert_gt(rig.history.undo_count(), count, "C's press recorded B first")
	await _same(defer, once, ed, eo)


func test_an_undo_during_the_deferral_takes_the_deferred_stroke_back() -> void:
	if _skip():
		return
	var ed: Array = []
	var eo: Array = []
	var defer := await _rig(true, ed)
	var once := await _rig(false, eo)
	await _start(defer, once)
	for rig: TerraRig in [defer, once]:
		# AuthoringController._finish_brush_gesture before the undo.
		rig.editor.terra.finish_water()
		assert_eq(rig.history.undo(), "Raise", "the undo takes B back")
	assert_eq(defer.history.next_redo_label(), "Raise", "B waits to be redone")
	await _same(defer, once, ed, eo)
	for rig: TerraRig in [defer, once]:
		rig.history.redo()
	await _same(defer, once, ed, eo)


func test_finish_work_during_the_deferral_ends_it() -> void:
	if _skip():
		return
	var ed: Array = []
	var eo: Array = []
	var defer := await _rig(true, ed)
	var once := await _rig(false, eo)
	await _start(defer, once)
	for rig: TerraRig in [defer, once]:
		rig.editor.finish_height_work()
	assert_false(defer.editor.terra.sculpt.is_ending(), "finish_work ran the end")
	assert_eq(ed.size(), eo.size(), "and recorded it")
	await _same(defer, once, ed, eo)


func test_the_map_closing_during_the_deferral_ends_it_first() -> void:
	if _skip():
		return
	var ed: Array = []
	var eo: Array = []
	var defer := await _rig(true, ed)
	var once := await _rig(false, eo)
	await _start(defer, once)
	for rig: TerraRig in [defer, once]:
		rig.editor.terra.release_water()
	assert_false(defer.editor.terra.sculpt.is_ending(), "the close ran the end")
	assert_eq(
		(defer.doc.terra as TerraDoc).digest_for(defer.doc),
		(once.doc.terra as TerraDoc).digest_for(once.doc),
		"the terrain section"
	)
	assert_true(defer.doc.heights == once.doc.heights, "the heights")
	assert_eq(ed.size(), eo.size(), "the same entries")
	for i in mini(ed.size(), eo.size()):
		assert_eq(ed[i][0], eo[i][0], "entry %d's label" % i)
		assert_true(ed[i][1] == eo[i][1], "entry %d's edits" % i)
