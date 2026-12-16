extends GutTest
## The other tools' presses and the saves never wait for the ground (docs/systems/terraform.md
## "The editor"): over the corpus map (TerraRig) with the switch on, a structure, a crossing, a
## settlement, a fire laid and a fire put out, each pressed while a river's derive and landing are
## still in flight, return without finishing any work (the editor still has height work,
## TerraEditor.waits unchanged), and once everything lands the map equals the one where the work
## was finished first and the press made after (GroundPresses queues the presses that read the
## ground, structures too; the rest need nothing landed). A save's settle
## (GroundPresses.settle_async) lets the work land over frames: a save taken mid-derive writes the
## same document as one taken after finish_height_work().

const EAST_FLANK := [Vector2(46, 11), Vector2(40, 10.5), Vector2(34, 11), Vector2(29, 12)]
const OVER_RISE := [Vector2(9, 41), Vector2(15, 40), Vector2(21, 40), Vector2(27, 40.5)]
const SAVE_A := "user://_terraform-p2-noblock2_save_a.ttmap"
const SAVE_B := "user://_terraform-p2-noblock2_save_b.ttmap"

var _rigs: Array[TerraRig] = []


func after_each() -> void:
	for rig in _rigs:
		if is_instance_valid(rig.root):
			rig.root.free()
	_rigs.clear()
	for path in [SAVE_A, SAVE_B]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)


func _rig() -> TerraRig:
	var rig := await TerraRig.build(self)
	_rigs.append(rig)
	assert_true(await TerraRig.settle(get_tree(), [rig]), "the corpus map loads")
	return rig


func _river(rig: TerraRig, pts: Array) -> int:
	var line := PackedVector2Array()
	for p: Vector2 in pts:
		line.append(rig.corpus.at(p.x, p.y))
	return rig.editor.terra.carve_river(line, PackedFloat32Array([1.4]), 1)


func _world(rig: TerraRig, x: float, z: float) -> Vector3:
	var p := rig.corpus.at(x, z)
	return rig.editor.to_world(Vector3(p.x, 0.0, p.y))


## Lays the river the crossing spans, the street the settlement dresses and, with `fire`, a fire.
func _ground(rig: TerraRig, fire: bool) -> void:
	assert_gt(_river(rig, EAST_FLANK), 0, "the standing river")
	rig.editor.walls.place(
		Wall.Kind.ROW,
		_world(rig, 8, 24),
		_world(rig, 26, 24),
		-1.0,
		{"seed": 5, "side": 2, "preset": 3}
	)
	if fire:
		_fire(rig, false)


func _fire(rig: TerraRig, put_out: bool) -> bool:
	var e := rig.editor
	var p := _world(rig, 30, 30)
	if not e.begin_fire_stroke(0.0 if put_out else 0.8, put_out):
		return false
	e.stroke_dab(p, p, 3.0, 0.5)
	e.flush()
	return e.end_stroke()


## The press of `kind` (see the header).
func _press(rig: TerraRig, kind: String) -> void:
	var e := rig.editor
	match kind:
		"structure":
			var c := rig.corpus.at(24, 33)
			var plan := PackedVector2Array(
				[c + Vector2(-2, -2), c + Vector2(2, -2), c + Vector2(2, 2), c + Vector2(-2, 2)]
			)
			var lot := e.structures.lot("core:cottage", plan, 100)
			assert_not_null(lot, "a cottage lot")
			if lot != null:
				assert_true(e.structures.add(lot) >= 0, "the cottage is placed (or queued)")
		"two_structures":
			# Two lots laid before either lands: each takes its id when it lands, so both stand.
			for x: float in [24.0, 16.0]:
				var c := rig.corpus.at(x, 33)
				var plan := PackedVector2Array(
					[c + Vector2(-2, -2), c + Vector2(2, -2), c + Vector2(2, 2), c + Vector2(-2, 2)]
				)
				var lot := e.structures.lot("core:cottage", plan, 100)
				assert_not_null(lot, "a cottage lot")
				if lot != null:
					assert_true(e.structures.add(lot) >= 0, "the cottage is placed (or queued)")
		"crossing":
			# Upstream of the flank's fall: the ground drops about 1.9 m between corpus x 37.5
			# and 33, so the river model may record a fall there, and a crossing keeps clear of
			# it (CrossingPlacement.fall_near refuses x 35 to 41).
			assert_true(
				e.crossings.place(Crossing.Kind.PLANK, _world(rig, 43, 8), _world(rig, 43, 13)) >= 0,
				"the plank bridge is placed (or queued)"
			)
		"settlement":
			var street := -1
			for wall in e.document.walls:
				if wall.is_row():
					street = wall.id
			assert_true(e.settlements.dress(street, "farming_hamlet") >= 0, "the street is dressed")
		"fire":
			assert_true(_fire(rig, false), "fire laid")
		"putout":
			assert_true(_fire(rig, true), "fire put out")


## Presses `kind` on one rig while a river's derive is in flight and on another after
## finish_height_work(), and compares what both leave once everything has landed.
func _check_press(kind: String) -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var queued := await _rig()
	var at_once := await _rig()
	for rig in [queued, at_once]:
		_ground(rig, kind == "putout")
	assert_true(await TerraRig.settle(get_tree(), [queued, at_once]), "the ground stands")
	for rig in [queued, at_once]:
		assert_gt(_river(rig, OVER_RISE), 0, "a river released")
	at_once.editor.finish_height_work()
	var waits := queued.editor.terra.waits
	assert_true(queued.editor.has_height_work(), "the release is in flight")
	_press(queued, kind)
	assert_true(queued.editor.has_height_work(), "the press finished nothing")
	assert_eq(queued.editor.terra.waits, waits, "the press waited for no derive")
	_press(at_once, kind)
	assert_true(await TerraRig.settle(get_tree(), [queued, at_once]), "both idle")
	assert_eq(queued.editor.terra.waits, waits, "nothing waited while landing")
	assert_eq(queued.digests(), at_once.digests(), "the digests")
	assert_eq(queued.doc.heights, at_once.doc.heights, "the heights")
	assert_eq(queued.doc.structures.size(), at_once.doc.structures.size(), "the structures")
	assert_eq(queued.history.undo_count(), at_once.history.undo_count(), "the history's size")
	assert_eq(queued.history.next_undo_label(), at_once.history.next_undo_label(), "its newest")
	var drift := MapFingerprint.diff(
		MapFingerprint.of(queued.root, queued.doc), MapFingerprint.of(at_once.root, at_once.doc)
	)
	assert_eq(drift, [] as Array[String], "the fingerprints")


## A structure press waits too: it runs once the ground lands, and its build reads
## a snapshot of the ground no landing writes (StructureGeometry.ground_snapshot).
func test_structure_press_waits_for_nothing() -> void:
	await _check_press("structure")


## Two structure presses made before either lands both stand, each under its own id: a new
## structure takes its id when its press lands, not when it is pressed.
func test_two_quick_structure_presses_keep_both() -> void:
	await _check_press("two_structures")


func test_crossing_press_waits_for_nothing() -> void:
	await _check_press("crossing")


func test_settlement_press_waits_for_nothing() -> void:
	await _check_press("settlement")


func test_fire_lay_waits_for_nothing() -> void:
	await _check_press("fire")


func test_fire_put_out_waits_for_nothing() -> void:
	await _check_press("putout")


## An undo pressed while a press waits runs after it: the press is taken back, as at once.
func test_undo_behind_a_queued_press_takes_it_back() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var rig := await _rig()
	_ground(rig, false)
	assert_true(await TerraRig.settle(get_tree(), [rig]), "the ground stands")
	var crossings := rig.doc.crossings.size()
	assert_gt(_river(rig, OVER_RISE), 0, "a river released")
	_press(rig, "crossing")
	assert_true(rig.editor.presses.is_waiting(), "the crossing waits for the ground")
	assert_true(rig.editor.presses.defer(rig.history.undo), "the undo queues behind it")
	assert_true(await TerraRig.settle(get_tree(), [rig]), "idle")
	assert_eq(rig.doc.crossings.size(), crossings, "the crossing was placed and taken back")
	assert_true(rig.history.can_redo(), "its redo is there")


## An undo or a redo stepped as AuthoringController steps it: behind the presses and the ground work
## in flight (GroundPresses.defer), else at once.
func _step(rig: TerraRig, redo: bool) -> void:
	var step := rig.history.redo if redo else rig.history.undo
	if not rig.editor.presses.defer(step):
		step.call()


## Every crossing of `doc` as [id, kind, start, end, levels], in document order.
static func _crossing_rows(doc: MapDocument) -> Array:
	var out := []
	for c in doc.crossings:
		out.append([c.id, c.kind, c.start, c.end, c.levels])
	return out


## A Raise beside bridge B (corpus x 43): its terrain entry records the crossings it reached.
func _raise_by_bridge(rig: TerraRig) -> bool:
	var e := rig.editor
	if not e.begin_height_stroke(HeightBrush.RAISE, 0.0):
		return false
	e.stroke_dab(_world(rig, 41, 15), _world(rig, 45, 15), 3.0, 1.0 / 30.0)
	e.flush()
	return e.end_stroke()


## A sculpt beside bridge B, then bridge C placed; both undone; then both redone quickly: the
## sculpt's redo is still landing when C's redo is stepped. C's redo waits behind the landing
## (GroundPresses.defer), so the landing, which puts back the crossings its record holds, cannot
## take C away; the map ends as it was before the undos, and a peer fed the same steps equals it.
func test_a_crossing_redone_behind_a_landing_sculpt_redo_stands() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var rig := await _rig()
	var peer := await _rig()
	var entries: Array[Dictionary] = []
	rig.history.recorded.connect(func(entry: Dictionary) -> void: entries.append(entry))
	var queue := LiveEditCodec.Queue.new(peer.editor)
	_ground(rig, false)
	_press(rig, "crossing")
	assert_true(await TerraRig.settle(get_tree(), [rig]), "bridge B stands")
	assert_true(_raise_by_bridge(rig), "the sculpt beside it")
	assert_true(await TerraRig.settle(get_tree(), [rig]), "the sculpt lands")
	var ground: Dictionary = (entries.back().redo as Callable).get_bound_arguments()[0].ground
	assert_true(ground.has("crossings"), "its record holds the bridges it reached")
	var placed := rig.editor.crossings.place(
		Crossing.Kind.PLANK, _world(rig, 46, 9), _world(rig, 46, 14)
	)
	assert_gt(placed, 0, "bridge C, upstream of B")
	assert_true(await TerraRig.settle(get_tree(), [rig]), "C stands")
	var standing := _crossing_rows(rig.doc)
	assert_eq(standing.size(), 2, "two bridges")
	var sculpt := entries.size() - 2
	var bridge := entries.size() - 1
	_step(rig, false)
	_step(rig, false)
	assert_true(await TerraRig.settle(get_tree(), [rig]), "both undos land")
	assert_eq(rig.doc.crossings.size(), 1, "C is undone")
	_step(rig, true)
	assert_true(rig.editor.has_height_work(), "the sculpt's redo is landing")
	_step(rig, true)
	assert_true(await TerraRig.settle(get_tree(), [rig]), "both redos land")
	assert_eq(_crossing_rows(rig.doc), standing, "both bridges stand, as before the undos")
	assert_false(rig.history.can_redo(), "and the history has both redone")
	# The peer gets every entry, then the steps in the order they ran (op_of reads a landed side,
	# so the ops are built once everything has landed).
	var sent: Array[Dictionary] = []
	for entry in entries:
		sent.append_array(LiveEditCodec.ops_of(entry, rig.editor, false))
	for step: Array in [[bridge, true], [sculpt, true], [sculpt, false], [bridge, false]]:
		sent.append_array(LiveEditCodec.ops_of(entries[step[0]], rig.editor, step[1]))
	for op in sent:
		assert_eq(queue.push(LiveEditCodec.encode(op)), "", "the peer reads each step")
	assert_true(await TerraRig.settle(get_tree(), [rig, peer], queue), "the peer lands")
	assert_eq(_crossing_rows(peer.doc), standing, "the peer's bridges are the host's")
	assert_eq(peer.doc.heights, rig.doc.heights, "and its ground")


## A bridge drawn with the tool (BridgeBrush.finish) while a sculpt of its bank is still landing is
## the bridge drawn once it has landed: planned on the banks as they stand when the press lands.
func test_a_bridge_drawn_while_its_bank_lands_is_planned_on_the_landed_bank() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var queued := await _rig()
	var at_once := await _rig()
	for rig in [queued, at_once]:
		_ground(rig, false)
	assert_true(await TerraRig.settle(get_tree(), [queued, at_once]), "the ground stands")
	for rig: TerraRig in [queued, at_once]:
		var e := rig.editor
		assert_true(e.begin_height_stroke(HeightBrush.RAISE, 0.0), "the bank raised")
		for k in 60:
			e.stroke_dab(_world(rig, 41, 14), _world(rig, 45, 14), 3.0, 1.0 / 30.0)
			e.flush()
		assert_true(e.end_stroke())
	at_once.editor.finish_height_work()
	assert_true(queued.editor.has_height_work(), "the raise is landing")
	for rig: TerraRig in [queued, at_once]:
		var brush := BridgeBrush.new()
		brush.kind = Crossing.Kind.PLANK
		brush.begin(_world(rig, 43, 8))
		brush.track(rig.editor, _world(rig, 43, 15), false)
		assert_true(brush.finish(rig.editor, 1.0, 1.0, "m") >= 0, "the bridge is placed (or queued)")
	assert_true(await TerraRig.settle(get_tree(), [queued, at_once]), "both idle")
	assert_eq(queued.doc.crossings.size(), 1, "the bridge stands")
	assert_eq(_crossing_rows(queued.doc), _crossing_rows(at_once.doc), "as if drawn after")


## A bridge drawn over a river whose undo is still landing waits, and the river is gone when it
## lands: no crossing, no history entry, and the brush says why in the words an at-once refusal
## uses (BridgeBrush.finish).
func test_a_queued_bridge_refused_as_it_lands_says_why() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var rig := await _rig()
	assert_gt(_river(rig, EAST_FLANK), 0, "the river")
	assert_true(await TerraRig.settle(get_tree(), [rig]), "the river stands")
	var crossings := rig.doc.crossings.size()
	_step(rig, false)
	assert_true(rig.editor.has_height_work(), "the river's undo is landing")
	var undos := rig.history.undo_count()
	var brush := BridgeBrush.new()
	brush.kind = Crossing.Kind.PLANK
	brush.begin(_world(rig, 43, 8))
	brush.track(rig.editor, _world(rig, 43, 13), false)
	assert_not_null(brush.preview, "planned over the river as it still stands")
	var toasts: Array[String] = []
	var toast := func(text: String) -> void: toasts.append(text)
	assert_eq(
		brush.finish(rig.editor, 1.0, 1.0, "m", toast), CrossingEditor.QUEUED, "the bridge waits"
	)
	assert_eq(brush.message(), "", "nothing to say yet")
	assert_true(await TerraRig.settle(get_tree(), [rig]), "idle")
	assert_eq(rig.doc.crossings.size(), crossings, "no crossing")
	assert_eq(rig.history.undo_count(), undos, "no history entry")
	var words := BridgeBrush.refusal_text(rig.editor.crossings.last_refusal, 1.0, 1.0, "m")
	assert_ne(words, "", "a refusal with words")
	assert_eq(brush.message(), words, "the brush says why")
	assert_eq(toasts, [words] as Array[String], "the tool's toast says it once")


## A save mid-derive (settle_async, frames only) writes the document a save after
## finish_height_work() writes, byte for byte.
func test_save_mid_derive_equals_a_settled_save() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var spread := await _rig()
	var at_once := await _rig()
	for rig in [spread, at_once]:
		assert_gt(_river(rig, OVER_RISE), 0, "a river released")
	var waits := spread.editor.terra.waits
	assert_true(spread.editor.has_height_work(), "in flight")
	var started := Time.get_ticks_usec()
	var frames := Engine.get_process_frames()
	# The rig has no controller stepping it: settle_async's frames step it as the controller would.
	await spread.editor.presses.settle_async(get_tree())
	var ms := (Time.get_ticks_usec() - started) / 1000.0
	gut.p("settle_async: %d frames, %.1f ms" % [Engine.get_process_frames() - frames, ms])
	assert_gt(Engine.get_process_frames(), frames, "the work landed over frames")
	assert_eq(spread.editor.terra.waits, waits, "the save's settle waited for no derive")
	assert_false(spread.editor.has_height_work(), "settled")
	at_once.editor.finish_height_work()
	assert_true(await TerraRig.settle(get_tree(), [spread, at_once]), "both idle")
	assert_eq(MapDocumentIO.write(spread.doc, SAVE_A), OK)
	assert_eq(MapDocumentIO.write(at_once.doc, SAVE_B), OK)
	assert_eq(
		FileAccess.get_file_as_bytes(SAVE_A), FileAccess.get_file_as_bytes(SAVE_B), "the saved bytes"
	)
	assert_false(MapDocumentIO.read(SAVE_A).is_empty(), "the save reads back")
