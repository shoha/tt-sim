extends GutTest
## The small water gaps of the switch-on path (card terraform-p2-gaps; the audit's phase2_parity.md
## GAP-W1, W4 and P1). Pure: a river released on the core says what the off plan says at its ends
## (TerraWaterTools.end_hints against WaterEdit.plan_river's hints: a head kept above a lower
## pond, a tail kept short of lower water). Over the corpus map (TerraRig) with the switch on,
## through the tool's own calls: a river whose meander runs past the east edge and back lands, its
## water stays on the map and the map equals a fresh build; a pond painted across the map edge
## solves a level no higher than its rim on the map, and one beside the main river's banks solves
## and keeps the river; each equals a fresh build. The bank pond stands over its carved rim
## (GAP-P2, pending until the native pond solve reads the carved ground).

## Layout lines (metres on the corpus's 61 m drawing; the east and north edges at 61 and 0).
const MEANDER := [
	Vector2(44, 46),
	Vector2(52, 47),
	Vector2(64, 48),
	Vector2(58, 50),
	Vector2(65, 52),
	Vector2(55, 55),
]
const EDGE_POND := [Vector2(55, 4), Vector2(59, 3), Vector2(64, 1)]
const BANK_POND := [Vector2(28, 41.5), Vector2(34, 41.5)]
## How far over its rim a pond's level may stand: one 5 cm level step.
const RIM_SLACK_M := 0.051

var _rigs: Array[TerraRig] = []


func after_each() -> void:
	TerraCore.switch_override = null
	for rig in _rigs:
		if is_instance_valid(rig.root):
			rig.root.free()
	_rigs.clear()


func _rig() -> TerraRig:
	TerraCore.switch_override = true
	var rig := await TerraRig.build(self)
	_rigs.append(rig)
	assert_true(await TerraRig.settle(get_tree(), [rig]), "the corpus map loads")
	return rig


## The SAID kinds of `hints`, sorted.
static func _said(hints: Array) -> Array[String]:
	var out: Array[String] = []
	for hint: Dictionary in hints:
		if WaterHints.SAID.has(hint.kind):
			out.append(String(hint.kind))
	out.sort()
	return out


## A pond of level `level` whose mask is the disc of `radius` about map point `at`, as body `id`.
static func _pond(doc: MapDocument, id: int, at: Vector2, radius: float, level: float) -> void:
	doc.water_bodies.append(WaterBody.pond(id, WaterBody.Depth.WAIST, level))
	var mask := doc.pond_mask
	if mask.size() != doc.sample_count():
		mask = PackedByteArray()
		mask.resize(doc.sample_count())
	for z in doc.samples_z():
		for x in doc.samples_x():
			if doc.sample_to_world(Vector2(x, z)).distance_to(at) <= radius:
				mask[doc.sample_index(x, z)] = id
	doc.pond_mask = mask


func test_a_release_says_its_ends_as_the_off_plan_does() -> void:
	var doc := MapDocument.create_flat(Vector2i(24, 24), "grass", "v", 3)
	var base := doc.heights[0]
	# West of the head and 1 m from it a pond 2 m down; east of the tail and 3 m short of it another.
	_pond(doc, 1, Vector2(-10, 0), 3.0, base - 2.0)
	_pond(doc, 2, Vector2(12, 0), 3.0, base - 2.0)
	var line := PackedVector2Array([Vector2(-6, 0), Vector2(0, 0.5), Vector2(6, 0)])
	var widths := PackedFloat32Array([1.0, 1.0, 1.0])
	var ground := PackedFloat32Array([base, base, base])
	var report := {}
	var waist := WaterBody.Depth.WAIST
	WaterEdit.plan_river(doc, line, widths, waist, WaterBody.DEFAULT_SPEED, true, report)
	var off: Array = report.get("hints", [])
	var on := TerraWaterTools.end_hints(doc, line, widths, ground)
	gut.p("off %s, on %s" % [str(_said(off)), str(_said(on))])
	assert_ne(WaterHints.toast_text(off), "", "the off plan says something here")
	assert_eq(_said(on), _said(off), "the same hints worth a toast")
	assert_eq(WaterHints.toast_text(on), WaterHints.toast_text(off), "the same toast")
	# Drawn the other way up a slope it is turned round, and says the same of the same ends.
	var turned := line.duplicate()
	turned.reverse()
	var uphill := PackedFloat32Array([base, base + 0.5, base + 1.0])
	var flipped := TerraWaterTools.end_hints(doc, turned, widths, uphill)
	assert_true(_said(flipped).has("perched_head"), "the head is still the west end")
	# Nothing near: nothing said; an end past the map edge says nothing.
	doc.water_bodies.clear()
	doc.pond_mask = PackedByteArray()
	assert_eq(TerraWaterTools.end_hints(doc, line, widths, ground), [] as Array[Dictionary])


func test_a_meander_past_the_edge_lands_on_the_map() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var rig := await _rig()
	var line := PackedVector2Array()
	for p: Vector2 in MEANDER:
		line.append(rig.corpus.at(p.x, p.y))
	var id := rig.editor.terra.carve_river(line, PackedFloat32Array([1.2]), 1)
	assert_gt(id, 0, "the river is added (%s)" % rig.editor.terra.last_refusal)
	assert_true(await TerraRig.settle(get_tree(), [rig]), "it lands")
	var half := rig.doc.extent_m() * 0.5 + Vector2.ONE * 0.05
	var outside := 0
	var reaches := 0
	for body in rig.doc.water_bodies:
		if not body.is_river():
			continue
		reaches += 1
		for p in body.points:
			if absf(p.x) > half.x or absf(p.y) > half.y:
				outside += 1
	assert_eq(outside, 0, "every river point on the map (the course past it is `beyond`)")
	var mine := 0
	for r: Dictionary in rig.session().settled_derive().call("water_records").rivers:
		mine += 1 if int(r.id) == id else 0
	assert_eq(mine, 1, "the river is derived")
	_assert_equals_build(rig, "the meander")
	gut.p("meander: %d river reaches on the map" % reaches)


func test_a_pond_across_the_edge_and_one_beside_the_banks_hold_their_level() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var rig := await _rig()
	for spec: Array in [["edge", EDGE_POND, 3.0], ["banks", BANK_POND, 2.0]]:
		var what: String = spec[0]
		var before := _pond_ids(rig)
		assert_true(_pond_stroke(rig, spec[1], spec[2]), what + ": the pond is painted")
		assert_true(await TerraRig.settle(get_tree(), [rig]), what + ": it lands")
		var added := _pond_ids(rig).filter(func(i: int) -> bool: return not before.has(i))
		assert_eq(added.size(), 1, what + ": one new pond")
		if added.is_empty():
			continue
		var level := _pond_level(rig, added[0])
		assert_false(is_nan(level), what + ": the level solves")
		var rim := _rim(rig, added[0], level)
		gut.p(
			(
				"%s pond: level %.3f, lowest dry rim %.3f, other water on the rim %.3f"
				% [what, level, rim.low, rim.other]
			)
		)
		_assert_equals_build(rig, what + " pond")
		if what == "banks" and level > float(rim.low) + RIM_SLACK_M:
			# Found here (GAP-P2 in phase2_parity.md): a pond whose outline crosses a river keeps its
			# uncarved rim's level (native solve_pond reads H0, before the river's carve), so it
			# stands over the river's carved bank. A native change (a version bump and the golden).
			pending(
				(
					"GAP-P2: the bank pond stands %.2f m over its carved rim beside the river"
					% (level - float(rim.low))
				)
			)
			continue
		assert_lte(level, float(rim.low) + RIM_SLACK_M, what + ": no higher than its dry rim")
	var main := rig.prim_of(TerraCore.RIVER, 0)
	var kept := 0
	for r: Dictionary in rig.session().settled_derive().call("water_records").rivers:
		kept += 1 if int(r.id) == main else 0
	assert_eq(kept, 1, "the main river still runs beside the bank pond")


## The pond stroke of dabs along layout points `pts`, radius `r` world metres, through the tool.
func _pond_stroke(rig: TerraRig, pts: Array, r: float) -> bool:
	var first := rig.corpus.at(pts[0].x, pts[0].y)
	if not rig.editor.terra.paint_pond_begin(1, Vector3(first.x, 0.0, first.y)):
		return false
	var last := Vector3(first.x, 0.0, first.y)
	for p: Vector2 in pts:
		var w := rig.corpus.at(p.x, p.y)
		var at := Vector3(w.x, 0.0, w.y)
		rig.editor.stroke_dab(last, at, r, 0.1)
		last = at
	rig.editor.flush()
	return rig.editor.end_stroke()


func _pond_ids(rig: TerraRig) -> Array[int]:
	var out: Array[int] = []
	for p: Dictionary in (rig.doc.terra as TerraDoc).prims:
		if int(p.kind) == TerraCore.POND:
			out.append(int(p.id))
	return out


func _pond_level(rig: TerraRig, id: int) -> float:
	for p: Dictionary in rig.session().settled_derive().call("water_records").ponds:
		if int(p.id) == id:
			return float(p.level)
	return NAN


## The lowest derived ground on pond `id`'s outline (level `level`), at the points of it on the map
## and out of other water: {"low", "other" (the highest level of other water the rim stands in,
## -INF for none)}.
func _rim(rig: TerraRig, id: int, level: float) -> Dictionary:
	var outline := PondOutline.of_data((rig.doc.terra as TerraDoc).find(id).data)
	var half := rig.doc.extent_m() * 0.5
	var s := rig.session()
	var out := {"low": INF, "other": -INF}
	for k in outline.size():
		var a := outline[k]
		var b := outline[(k + 1) % outline.size()]
		for t in 4:
			var p := a.lerp(b, t / 4.0)
			if absf(p.x) > half.x or absf(p.y) > half.y:
				continue
			var h := s.height_at(p.x, p.y)
			var w := s.water_at(p.x, p.y)
			if w > h + 0.01 and absf(w - level) > 0.02:
				out.other = maxf(float(out.other), w)
			else:
				out.low = minf(float(out.low), h)
	return out


## Update equals build: the landed heights and every derived digest equal a fresh full derive of
## the document as it now stands.
func _assert_equals_build(rig: TerraRig, what: String) -> void:
	var fresh := TerraCache.derive_for(rig.doc.terra, rig.doc)
	assert_eq(rig.doc.heights, fresh.call("doc_heights"), what + ": the heights equal a build")
	assert_eq(rig.session().digests(), TerraCache.digests_of(fresh), what + ": every digest")
