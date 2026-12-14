extends GutTest
## A low fall of the terraforming core is a chute (card terraform-p2-chutes; terra_stages.h
## CHUTE_*, WaterFalls.chute_run): a step of FALL_MIN up to CHUTE_MAX_M, which the reaches rule
## gathers on an even slope (the corpus tributary's 1.4 m step on a 0.2 slope, four back to back
## on a 0.15 slope), is carved as a ramp of fast water with no fall record, its banks a grassy slope
## (the face carve cut 74 to 83 degrees beside it). Tall falls keep their records; the bridge draws
## a chute as a riffle over the same run the carve used, with broken white along it. Since card
## river-ship the drawn river (kind 18) is the continuous profile, which has no chute: the chute
## checks run on the generators' rivers, and test_drawn_slope_banks_and_water holds the drawn river
## to the same banks and water on the corpus tributary, the slope and the bend.

const CELLS := Vector2i(40, 40)
## The banks beside a chute stay under this (the probe measured 34 to 43 degrees).
const BANK_MAX_DEG := 45.0
## The bank is measured this far past the water's edge (meters).
const BANK_FROM_M := 0.3
const BANK_TO_M := 4.0
## The last meters of a joined river's line are left out: its banks there are the receiver's.
const JOIN_SKIP_M := 2.0
## Card chute-bank: bank spill this deep or less is the waterline's own wobble (the field's
## course and the carve's disagree by a few centimeters on a bend), not a sheet.
const SPILL_EDGE_M := 0.02
## How far above a chute's ramp its bank holds a shoulder (terra_stages.h CHUTE_SHOULDER_M).
const SHOULDER_ABOVE_M := 1.25
## Card water-chute-dry: a wet sample on a chute's ramp stands within this of the chute's line
## interpolated at its nearest point on the river (the derive's projection and the test's differ
## by a fraction of a grid step along a ramp of up to about 0.5 m per meter).
const LINE_TOL_M := 0.05
## The chutes card's synthetic rivers on a 0.15 slope: straight (four chutes) and bent.
const SLOPE_LINE := [Vector2(26.0, 0.0), Vector2(-26.0, 0.0)]
const BEND_LINE := [
	Vector2(26.0, -8.0), Vector2(5.0, -8.0), Vector2(-5.0, 8.0), Vector2(-26.0, 8.0)
]

var _doc: MapDocument
var _derive: Object
## The corpus with its tributary drawn as the Water tool draws it (kind 18, card water-data-model
## W1b): the corpus checks run on it too, as {"doc", "derive"}.
var _drawn: Dictionary = {}


func before_all() -> void:
	if not TerraCore.native_available():
		return
	var built := _corpus(false)
	_doc = built.doc
	_derive = built.derive
	_drawn = _corpus(true)


## The corpus map derived, with its water bodies: {"doc", "derive"}; `drawn` its tributary kind 18.
func _corpus(drawn: bool) -> Dictionary:
	var c := TerraCorpus.build(CELLS, true, drawn)
	var doc := c.map_doc
	var d := TerraCache.derive_for(c.terra, doc)
	doc.heights = d.call("doc_heights")
	var water := TerraBridge.water_of(d, doc)
	doc.water_bodies = water["bodies"]
	doc.pond_mask = water["pond_mask"]
	return {"doc": doc, "derive": d}


## The corpus cases a check runs on: [tag, doc, derive] for the generators' tributary and the drawn.
func _cases() -> Array:
	return [["kind 4", _doc, _derive], ["kind 18", _drawn.doc, _drawn.derive]]


## The chute cases: the generators' tributary only. Card river-ship: the drawn river (kind 18) is
## the continuous profile, which carves no chute (its level eases down a low step instead; its banks
## and water are test_drawn_slope_banks_and_water's).
func _chute_cases() -> Array:
	return [["kind 4", _doc, _derive]]


func test_the_corpus_tributary_has_a_chute_and_no_low_fall_record() -> void:
	if _derive == null:
		pending(TerraCorpus.NO_LIBRARY)
		return
	for case: Array in _cases():
		var d: Object = case[2]
		var r: Dictionary = (d.call("water_records") as Dictionary)["rivers"][1]
		var chutes := _chutes(r)
		# Card river-ship: the drawn river (kind 18) is the continuous profile, whose level eases down
		# the 1.4 m step with no level step at all: no chute and no step of a fall's height there.
		if d == _drawn.derive:
			assert_eq(chutes.size(), 0, "%s: the profile eases the 1.4 m step, no chute" % case[0])
		else:
			assert_gt(chutes.size(), 0, "%s: the tributary's 1.4 m step is a chute" % case[0])
		assert_eq(int(r["falls"]), _tall_steps(r), "%s: only tall steps are fall records" % case[0])
		assert_gt(int(r["falls"]), 0, "%s: the fall off the hill is still a fall" % case[0])
		var falls: PackedFloat32Array = d.call("falls")
		for k in range(0, falls.size(), 7):
			assert_gte(falls[k + 4] - falls[k + 5], WaterFalls.CHUTE_MAX_M - 1e-4, "a record is tall")


func test_a_chute_s_banks_stay_under_45_degrees() -> void:
	if _derive == null:
		pending(TerraCorpus.NO_LIBRARY)
		return
	for case: Array in _chute_cases():
		var d: Object = case[2]
		var r: Dictionary = (d.call("water_records") as Dictionary)["rivers"][1]
		var worst := _steepest_bank(d, case[1], r)
		gut.p("%s corpus chute bank: %.1f deg" % [case[0], worst])
		assert_gt(worst, 0.0, "%s: the chute's banks were measured" % case[0])
		assert_lt(worst, BANK_MAX_DEG, "%s: the banks beside the chute are a slope" % case[0])


## The carve's level line ("chute") holds the level except down a chute, where it eases from the
## upper level to the lower over WaterFalls.chute_run of arc from the step's shared point.
func test_the_chute_line_ramps_over_the_shared_run() -> void:
	if _derive == null:
		pending(TerraCorpus.NO_LIBRARY)
		return
	for case: Array in _cases():
		var r: Dictionary = ((case[2] as Object).call("water_records") as Dictionary)["rivers"][1]
		_assert_ramps(r)


func _assert_ramps(r: Dictionary) -> void:
	var lv: PackedFloat32Array = r["level"]
	var line: PackedFloat32Array = r["chute"]
	var s := _arcs(r)
	assert_eq(line.size(), lv.size(), "one chute value per point")
	for c: Dictionary in _chutes(r):
		var k: int = c.k
		var s0 := (s[k - 1] + s[k]) * 0.5
		var run := WaterFalls.chute_run(float(c.drop), float(c.room))
		for j in range(k, lv.size()):
			var x := s[j] - s0
			if x >= run:
				assert_almost_eq(line[j], lv[j], 1e-5, "past the run the line is the level")
				break
			var want := lv[k] + float(c.drop) * (1.0 - smoothstep(0.0, run, x))
			assert_almost_eq(line[j], want, 1e-4, "on the ramp at %.2f m" % x)


## A 0.15 slope steps in four chutes back to back (spike terraform-low-falls-probe): no fall
## records, each chute's line continuous into the next (no jump past a riffle's), banks under 45
## degrees, and every wet sample at one body's level or on a chute's line.
func test_back_to_back_chutes_on_a_slope() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	for kind: int in [TerraCore.RIVER]:
		var built := _built(SLOPE_LINE, kind)
		var d: Object = built.derive
		var r: Dictionary = (d.call("water_records") as Dictionary)["rivers"][0]
		var chutes := _chutes(r)
		gut.p("kind %d slope 0.15: %d chutes %s" % [kind, chutes.size(), str(chutes)])
		assert_gte(chutes.size(), 3, "kind %d: the slope's steps are chutes" % kind)
		assert_eq(int(r["falls"]), 0, "kind %d: no fall records" % kind)
		var lv: PackedFloat32Array = r["level"]
		var ramp: PackedFloat32Array = r["chute"]
		for k in range(1, ramp.size()):
			assert_lte(ramp[k - 1] - ramp[k], 0.7 + 1e-4, "the line never steps more than a riffle")
			assert_gte(ramp[k], lv[k] - 1e-6, "the line never stands under the level")
		var worst := _steepest_bank(d, built.doc, r)
		gut.p("kind %d slope 0.15 chute bank: %.1f deg" % [kind, worst])
		assert_lt(worst, BANK_MAX_DEG, "kind %d: the banks beside the chutes are a slope" % kind)
		_assert_wet_at_levels(d, built.doc)


## Card river-ship: the drawn river (kind 18, the continuous profile) down the 0.15 slope: no fall
## record, a level that never climbs and never steps a fall's height, and its banks under 45 degrees
## along its whole line (the chute tests' intents, where the profile has no chute). Its bank spill
## on the slope, the bend and the corpus is printed, not asserted (see below).
func test_drawn_slope_banks_and_water() -> void:
	if _derive == null:
		pending(TerraCorpus.NO_LIBRARY)
		return
	var slope := _built(SLOPE_LINE, TerraCore.RIVER_DRAWN)
	var r: Dictionary = (slope.derive.call("water_records") as Dictionary)["rivers"][0]
	assert_eq(int(r["falls"]), 0, "drawn slope 0.15: no fall record")
	var lv: PackedFloat32Array = r["level"]
	for k in range(1, lv.size()):
		assert_gte(lv[k - 1] - lv[k], -1e-5, "drawn slope: the level never climbs")
		assert_lt(lv[k - 1] - lv[k], WaterFalls.FALL_MIN_DROP_M, "drawn slope: no fall-sized step")
	# The slope's banks only: along the corpus tributary's whole line the corpus ground itself stands
	# up to 79 degrees beside it (the 190 check read only beside its chute).
	var worst := _steepest_bank_along(slope.derive, slope.doc, r)
	gut.p("drawn slope bank along the line: %.1f deg" % worst)
	assert_gt(worst, 0.0, "drawn slope: the banks were measured")
	assert_lt(worst, BANK_MAX_DEG, "drawn slope: the banks beside the river are a slope")
	# Measured, not asserted: the bank spill along the drawn rivers' whole courses (river-ship: corpus
	# 0.200 m, slope 0.042 m, bend 0.162 m deepest; the chute check read only beside a chute's run,
	# which the profile has none of). A look card decides whether it shows.
	var docs := {
		"drawn corpus": _drawn.doc,
		"drawn slope": slope.doc,
		"drawn bend": _built(BEND_LINE, TerraCore.RIVER_DRAWN).doc,
	}
	for tag: String in docs:
		var got := _chute_bank_spill(docs[tag], true)
		gut.p("%s: bank spill %d samples, deepest %.3f m" % [tag, got.count, got.deepest])


## An edit beside a chute, derived incrementally, gives the bits of a full derive of the result
## (the update path compares the chute line, card terraform-p2-chutes).
func test_update_equals_build_beside_a_chute() -> void:
	if _derive == null:
		pending(TerraCorpus.NO_LIBRARY)
		return
	var r: Dictionary = (_derive.call("water_records") as Dictionary)["rivers"][1]
	var chutes := _chutes(r)
	if chutes.is_empty():
		return
	var pts: PackedFloat32Array = r["pts"]
	var k: int = chutes[0].k
	var at := Vector2(pts[2 * k], pts[2 * k + 1])
	var c := TerraCorpus.build(CELLS)
	var live := c.make_derive()
	live.call("derive_full")
	# A low mound beside the chute's foot moves the ground the river reads there.
	var bump := PackedFloat32Array([at.x + 4.0, at.y + 3.0, 0.8, 4.0, 1.0])
	live.call("set_prim", 9001, TerraCore.HILL, bump)
	live.call("derive")
	var fresh := c.make_derive()
	fresh.call("set_prim", 9001, TerraCore.HILL, bump)
	fresh.call("derive_full")
	assert_eq(live.call("digests"), fresh.call("digests"), "update equals build")


## The bridge draws a chute as a riffle: the profile's chute run is the carve's, no fall entry,
## and the chute's white is broken lumps (energy varying along it), not one even value.
func test_the_profile_draws_the_chute_with_broken_white() -> void:
	if _derive == null:
		pending(TerraCorpus.NO_LIBRARY)
		return
	var found := 0
	for chain in RiverProfile.strokes(_doc.water_bodies):
		var typed: Array[WaterBody] = []
		typed.assign(chain)
		var profile := RiverProfile.for_doc(_doc, typed)
		for k in profile.chute_runs.size():
			var run := profile.chute_runs[k]
			if run <= 0.0:
				continue
			found += 1
			for fall in profile.falls:
				assert_ne(int(fall.step), k, "a chute is no fall")
			var drop := profile.levels[k] - profile.levels[k + 1]
			assert_lte(run, drop / WaterFalls.CHUTE_SLOPE + 1e-4, "the run is chute_run's")
			var table := WaterFieldStroke.table(profile, typed)
			var en: PackedFloat32Array = table.energy
			var lo := INF
			var hi := 0.0
			var a := ceili((profile.bounds[k] + WaterFieldStroke.CHUTE_IN_M) / 0.05)
			var b := floori((profile.bounds[k] + run) / 0.05)
			for t in range(a, mini(b, en.size() - 1) + 1):
				lo = minf(lo, en[t])
				hi = maxf(hi, en[t])
			gut.p("chute %d: run %.2f m, energy %.2f..%.2f" % [k, run, lo, hi])
			assert_gt(hi, 0.55, "the chute has bold white")
			assert_lte(hi, WaterFieldStroke.CHUTE_WHITE_HI + 1e-4, "never an opaque sheet")
			assert_gt(hi - lo, 0.2, "the white is broken along the chute")
	assert_gt(found, 0, "the corpus tributary has a chute")


## The chute's white stays on the water (card chute-foam): the calm sheet a bank sheds beside the
## corpus chute (spill past the channel, its wash hidden under a few centimeters) holds no white,
## while the channel keeps its white.
func test_the_chute_white_stays_inside_the_water() -> void:
	if _derive == null:
		pending(TerraCorpus.NO_LIBRARY)
		return
	for case: Array in _cases():
		var f := WaterField.build(case[1])
		var calm := 0
		var white_on_calm := 0
		var channel_hi := 0.0
		for i in f.energy.size():
			if not f.depth[i] > 0.0:
				continue
			if f.calm[i] == 1:
				calm += 1
				if f.energy[i] > 0.0:
					white_on_calm += 1
			else:
				channel_hi = maxf(channel_hi, f.energy[i])
		var tag: String = case[0]
		gut.p("%s: calm %d, with white %d; channel white %.2f" % [tag, calm, white_on_calm, channel_hi])
		assert_gt(calm, 0, "%s: the corpus has bank spill beside its rivers" % tag)
		assert_eq(white_on_calm, 0, "%s: no white on the bank's calm sheet" % tag)
		assert_gt(channel_hi, 0.5, "%s: the channel keeps its white" % tag)


## A chute's banks hold its water (card chute-bank): the bank beside the ramp stands at or over
## the chute's line from a quarter meter past the water out to the field's bank reach (the smooth
## minimum, gated on the lower reach's level, cut it up to 0.11 m under the line), on the corpus
## chute and the 0.15 slope's four.
func test_a_chute_s_bank_shoulder_stands_over_its_water() -> void:
	if _derive == null:
		pending(TerraCorpus.NO_LIBRARY)
		return
	for case: Array in _chute_cases():
		var d: Object = case[2]
		var trib: Dictionary = (d.call("water_records") as Dictionary)["rivers"][1]
		var corpus := _lowest_shoulder(d, case[1], trib)
		var kind := TerraCore.RIVER if case[2] == _derive else TerraCore.RIVER_DRAWN
		var slope := _built(SLOPE_LINE, kind)
		var r: Dictionary = (slope.derive.call("water_records") as Dictionary)["rivers"][0]
		var four := _lowest_shoulder(slope.derive, slope.doc, r)
		var tag: String = case[0]
		gut.p("%s bank over the chute line, lowest: corpus %.3f m, slope %.3f m" % [tag, corpus, four])
		assert_gte(corpus, 0.0, "%s: the corpus chute's bank stands over its line" % tag)
		assert_gte(four, 0.0, "%s: the slope's chute banks stand over their lines" % tag)


## No water lies on the bank beside a chute (card chute-bank, owner on chute-foam's look: "the
## glassy patch on the bank should go too"): the field's bank spill (calm water past the channel)
## beside a chute's run and its approach is at most a wet edge, never a sheet (it was up to 0.12 m
## deep over 144 samples beside the corpus chute), on the corpus, the 0.15 slope and the bent river.
func test_no_water_lies_on_a_chute_s_banks() -> void:
	if _derive == null:
		pending(TerraCorpus.NO_LIBRARY)
		return
	# The drawn river's (no chutes since card river-ship) are test_drawn_slope_banks_and_water's.
	var docs := {
		"corpus": _doc,
		"slope": _built(SLOPE_LINE).doc,
		"bend": _built(BEND_LINE).doc,
	}
	for tag: String in docs:
		var got := _chute_bank_spill(docs[tag])
		gut.p(
			(
				"%s: %d chutes, bank spill beside them %d samples, deepest %.3f m"
				% [tag, got.chutes, got.count, got.deepest]
			)
		)
		assert_gt(got.chutes, 0, "%s has chutes" % tag)
		assert_lte(got.deepest, SPILL_EDGE_M, "%s: no sheet of water on a chute's bank" % tag)


## A 0.15 slope with one river of `kind` along `line` (the chutes card's synthetic maps), derived,
## with its water bodies: {"doc", "derive"}.
func _built(line: Array, kind := TerraCore.RIVER) -> Dictionary:
	var doc := MapDocument.create_flat(CELLS, "grass", "v", 3)
	var terra := TerraDoc.new()
	terra.add(TerraCore.PLANE, PackedFloat32Array([5.0, 0.15, 0.0]))
	TerraCorpus.add_river(terra, kind, PackedVector2Array(line))
	var d := TerraCache.derive_for(terra, doc)
	doc.heights = d.call("doc_heights")
	var water := TerraBridge.water_of(d, doc)
	doc.water_bodies = water["bodies"]
	doc.pond_mask = water["pond_mask"]
	return {"doc": doc, "derive": d}


## The bank spill of `doc`'s water field beside each chute: samples of a stroke's own bank spill
## whose nearest point of the stroke's course lies on a chute's run or SHOULDER_ABOVE_M above it.
## {"chutes", "count" (deeper than SPILL_EDGE_M), "deepest"}. `whole`: every stroke's whole course
## instead (the drawn river's, card river-ship).
func _chute_bank_spill(doc: MapDocument, whole := false) -> Dictionary:
	var f := WaterField.build(doc)
	var out := {"chutes": 0, "count": 0, "deepest": 0.0}
	for chain in RiverProfile.strokes(doc.water_bodies):
		var typed: Array[WaterBody] = []
		typed.assign(chain)
		var profile := RiverProfile.for_doc(doc, typed)
		var runs: Array[Vector2] = []
		if whole:
			runs.append(Vector2(-INF, INF))
		for k in profile.chute_runs.size():
			if profile.chute_runs[k] > 0.0 and not whole:
				var b := profile.bounds[k]
				runs.append(Vector2(b - SHOULDER_ABOVE_M, b + profile.chute_runs[k]))
		out.chutes += runs.size()
		if runs.is_empty():
			continue
		for i in f.depth.size():
			if f.spill[i] != WaterField.SPILL_BANK or not f.depth[i] > 0.0 or f.owner[i] != typed[0].id:
				continue
			var p := f.origin + Vector2(i % f.size.x, i / f.size.x) * f.step
			var s := _arc_of(profile, p)
			for run in runs:
				if s >= run.x and s <= run.y:
					out.deepest = maxf(out.deepest, f.depth[i])
					out.count += 1 if f.depth[i] > SPILL_EDGE_M else 0
					break
	return out


## The arc length of the point of `profile`'s course nearest `p`.
func _arc_of(profile: RiverProfile, p: Vector2) -> float:
	var best := INF
	var at := 0.0
	for k in profile.points.size() - 1:
		var a := profile.points[k]
		var ab := profile.points[k + 1] - a
		var t := clampf((p - a).dot(ab) / maxf(ab.length_squared(), 1e-12), 0.0, 1.0)
		var d2 := p.distance_squared_to(a + ab * t)
		if d2 < best:
			best = d2
			at = lerpf(profile.arc[k], profile.arc[k + 1], t)
	return at


## The lowest H2 less the chute line beside every point on a chute of record `r` (the derive `d` of
## `doc`), from a quarter meter past the water out to the field's bank reach on either side.
func _lowest_shoulder(d: Object, doc: MapDocument, r: Dictionary) -> float:
	var h2: PackedFloat32Array = (d.call("array_bytes", "H2") as PackedByteArray).to_float32_array()
	var w := 2 * (doc.samples_x() - 1) + 1
	var h := 2 * (doc.samples_z() - 1) + 1
	var ext := doc.extent_m()
	var step := Vector2(ext.x / (w - 1), ext.y / (h - 1))
	var pts: PackedFloat32Array = r["pts"]
	var line: PackedFloat32Array = r["chute"]
	var s := _arcs(r)
	var hw := float(r["hw"])
	var joined := int(r["recv_river"]) >= 0 or int(r["recv_pond"]) >= 0
	var lowest := INF
	for c: Dictionary in _chutes(r):
		var k: int = c.k
		var s0 := (s[k - 1] + s[k]) * 0.5
		var run := WaterFalls.chute_run(float(c.drop), float(c.room))
		for j in range(k, s.size() - 1):
			if s[j] - s0 > run or (joined and s[-1] - s[j] < JOIN_SKIP_M):
				break
			var p := Vector2(pts[2 * j], pts[2 * j + 1])
			var t := Vector2(pts[2 * j + 2], pts[2 * j + 3]) - p
			var nrm := Vector2(-t.y, t.x).normalized()
			var off := hw + 0.25
			while off <= hw + WaterGeometry.RIVER_BANK_M + 1e-4:
				for side in [-1.0, 1.0]:
					var q: Vector2 = p + nrm * off * side
					lowest = minf(lowest, _bilinear(h2, w, h, ext, step, q) - line[j])
				off += 0.25
	return lowest


## A crossing of any kind over a chute's run is refused as a fall (owner, 2026-11-23, GAP-C1), and a
## plank just past the run is placed. The 0.15 slope's last chute.
func test_a_crossing_over_a_chute_is_refused() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var doc := MapDocument.create_flat(CELLS, "grass", "v", 3)
	var terra := TerraDoc.new()
	terra.add(TerraCore.PLANE, PackedFloat32Array([5.0, 0.15, 0.0]))
	var line := PackedVector2Array([Vector2(26.0, 0.0), Vector2(-26.0, 0.0)])
	terra.add(TerraCore.RIVER, TerraWaterTools.river_data(line, PackedFloat32Array([1.4]), 0.6))
	var d := TerraCache.derive_for(terra, doc)
	doc.heights = d.call("doc_heights")
	var water := TerraBridge.water_of(d, doc)
	doc.water_bodies = water["bodies"]
	doc.pond_mask = water["pond_mask"]
	var chains := RiverProfile.strokes(doc.water_bodies)
	assert_eq(chains.size(), 1, "one stroke")
	var typed: Array[WaterBody] = []
	typed.assign(chains[0])
	var profile := RiverProfile.for_doc(doc, typed)
	var last := -1
	for k in profile.chute_runs.size():
		if profile.chute_runs[k] > 0.0:
			last = k
	assert_gt(last, -1, "the slope has a chute")
	if last < 0:
		return
	var s0 := profile.bounds[last]
	var run := profile.chute_runs[last]
	for kind in [Crossing.Kind.PLANK, Crossing.Kind.STONES, Crossing.Kind.ARCH, Crossing.Kind.FORD]:
		for share in [0.1, 0.5, 0.9]:
			var placed := _across(doc, profile, s0 + run * share, kind)
			assert_null(placed.crossing, "kind %d at %.1f of the chute is refused" % [kind, share])
	var mid := _across(doc, profile, s0 + run * 0.5, Crossing.Kind.PLANK)
	assert_eq(mid.refusal, CrossingPlacement.REFUSED_FALL, "refused as a fall")
	var past := _across(doc, profile, s0 + run + 1.5, Crossing.Kind.PLANK)
	gut.p("chute run %.2f m; past the run: %s" % [run, str(past.refusal)])
	assert_not_null(past.crossing, "a plank 1.5 m past the chute's run is placed")


## CrossingPlacement.place of `kind` on a line 3 m either side of `profile`'s course at arc `s`.
func _across(doc: MapDocument, profile: RiverProfile, s: float, kind: Crossing.Kind) -> Dictionary:
	var p := profile.point_at(s)
	var dir := (profile.point_at(s + 0.2) - profile.point_at(s - 0.2)).normalized()
	var side := Vector2(-dir.y, dir.x) * 3.0
	return CrossingPlacement.place(doc, p - side, p + side, kind)


## Chutes back to back do not repeat: each of a stroke's chutes draws its own lump length and white
## peak, inside the CHUTE_*_VARY ranges, the same on every call.
func test_back_to_back_chutes_vary_their_white() -> void:
	var lumps := {}
	for seed in [1, 7, 40]:
		for k in 4:
			var s := WaterFieldStroke.chute_shape(seed, k)
			assert_eq(s, WaterFieldStroke.chute_shape(seed, k), "a chute's shape is seeded")
			var lump_lo := WaterFieldStroke.CHUTE_LUMP_M * WaterFieldStroke.CHUTE_LUMP_VARY.x
			var lump_hi := WaterFieldStroke.CHUTE_LUMP_M * WaterFieldStroke.CHUTE_LUMP_VARY.y
			assert_between(s.x, lump_lo - 1e-4, lump_hi + 1e-4, "the lump length is in range")
			var peak_lo := WaterFieldStroke.CHUTE_WHITE_HI * WaterFieldStroke.CHUTE_PEAK_VARY.x
			assert_between(s.y, peak_lo - 1e-4, WaterFieldStroke.CHUTE_WHITE_HI + 1e-4, "peak in range")
			lumps[snappedf(s.x, 0.01)] = true
	assert_gt(lumps.size(), 8, "twelve chutes draw mostly different lump lengths")


## The tall falls stay falls for the bridge (the hilltop crown fall and the tributary's off the
## hill): every profile fall is CHUTE_MAX_M or more.
func test_tall_falls_stay_falls() -> void:
	if _derive == null:
		pending(TerraCorpus.NO_LIBRARY)
		return
	var tall := 0
	for chain in RiverProfile.strokes(_doc.water_bodies):
		var typed: Array[WaterBody] = []
		typed.assign(chain)
		for fall in RiverProfile.for_doc(_doc, typed).falls:
			tall += 1
			assert_gte(float(fall.drop), WaterFalls.CHUTE_MAX_M - 1e-4, "a fall is tall")
	assert_gt(tall, 0, "the corpus keeps its tall fall")


## The chutes of record `r`: {"k" (the step's lower point), "drop", "room" (arc from the step's
## shared point to the next step's, or to the line's end)} each.
func _chutes(r: Dictionary) -> Array[Dictionary]:
	var lv: PackedFloat32Array = r["level"]
	var s := _arcs(r)
	var steps: Array[int] = []
	for k in range(1, lv.size()):
		if lv[k - 1] - lv[k] > 1e-6:
			steps.append(k)
	var out: Array[Dictionary] = []
	for q in steps.size():
		var k := steps[q]
		var drop := lv[k - 1] - lv[k]
		if drop < WaterFalls.FALL_MIN_DROP_M - 1e-4 or drop >= WaterFalls.CHUTE_MAX_M - 1e-4:
			continue
		var s0 := (s[k - 1] + s[k]) * 0.5
		var end := s[-1]
		if q + 1 < steps.size():
			end = (s[steps[q + 1] - 1] + s[steps[q + 1]]) * 0.5
		out.append({"k": k, "drop": drop, "room": end - s0})
	return out


func _tall_steps(r: Dictionary) -> int:
	var lv: PackedFloat32Array = r["level"]
	var n := 0
	for k in range(1, lv.size()):
		n += 1 if lv[k - 1] - lv[k] >= WaterFalls.CHUTE_MAX_M - 1e-4 else 0
	return n


## The arc length of each point of record `r`'s line.
func _arcs(r: Dictionary) -> PackedFloat64Array:
	var pts: PackedFloat32Array = r["pts"]
	var s := PackedFloat64Array([0.0])
	for k in range(1, pts.size() / 2):
		var d := Vector2(pts[2 * k] - pts[2 * k - 2], pts[2 * k + 1] - pts[2 * k - 1]).length()
		s.append(s[-1] + d)
	return s


## The steepest ground (degrees, H2) BANK_FROM_M to BANK_TO_M past the water's edge on either side
## of every point on a chute of record `r` (the derive `d` of document `doc`).
func _steepest_bank(d: Object, doc: MapDocument, r: Dictionary) -> float:
	var h2: PackedFloat32Array = (d.call("array_bytes", "H2") as PackedByteArray).to_float32_array()
	var w := 2 * (doc.samples_x() - 1) + 1
	var h := 2 * (doc.samples_z() - 1) + 1
	var ext := doc.extent_m()
	var step := Vector2(ext.x / (w - 1), ext.y / (h - 1))
	var pts: PackedFloat32Array = r["pts"]
	var s := _arcs(r)
	var hw := float(r["hw"])
	var joined := int(r["recv_river"]) >= 0 or int(r["recv_pond"]) >= 0
	var worst := 0.0
	for c: Dictionary in _chutes(r):
		var k: int = c.k
		var s0 := (s[k - 1] + s[k]) * 0.5
		var run := WaterFalls.chute_run(float(c.drop), float(c.room))
		for j in range(k, s.size() - 1):
			# Near a joined end the banks are the receiver's (the corpus tributary's chute ends 1.5 m
			# from the main river, whose bank 3.8 m off its line stands at 53 degrees).
			if s[j] - s0 > run or (joined and s[-1] - s[j] < JOIN_SKIP_M):
				break
			var p := Vector2(pts[2 * j], pts[2 * j + 1])
			var t := Vector2(pts[2 * j + 2], pts[2 * j + 3]) - p
			var nrm := Vector2(-t.y, t.x).normalized()
			var off := hw + BANK_FROM_M
			while off <= hw + BANK_TO_M:
				for side in [-1.0, 1.0]:
					var q: Vector2 = p + nrm * off * side
					var g := _gradient(h2, w, h, ext, step, q)
					worst = maxf(worst, rad_to_deg(atan(g)))
				off += 0.25
	return worst


## The steepest bank (degrees, H2) as _steepest_bank's, beside every point of record `r`'s line
## (card river-ship: the drawn river has no chute), bar a joined end's JOIN_SKIP_M and the points
## within FALL_SKIP_M of a fall record (a fall's face is a cliff by design).
func _steepest_bank_along(d: Object, doc: MapDocument, r: Dictionary) -> float:
	const FALL_SKIP_M := 4.0
	var h2: PackedFloat32Array = (d.call("array_bytes", "H2") as PackedByteArray).to_float32_array()
	var falls: PackedFloat32Array = d.call("falls")
	var w := 2 * (doc.samples_x() - 1) + 1
	var h := 2 * (doc.samples_z() - 1) + 1
	var ext := doc.extent_m()
	var step := Vector2(ext.x / (w - 1), ext.y / (h - 1))
	var pts: PackedFloat32Array = r["pts"]
	var s := _arcs(r)
	var hw := float(r["hw"])
	var joined := int(r["recv_river"]) >= 0 or int(r["recv_pond"]) >= 0
	var worst := 0.0
	for j in range(0, s.size() - 1):
		if joined and s[-1] - s[j] < JOIN_SKIP_M:
			break
		var p := Vector2(pts[2 * j], pts[2 * j + 1])
		var near := false
		for k in range(0, falls.size() - 6, 7):
			near = near or p.distance_to(Vector2(falls[k], falls[k + 1])) < FALL_SKIP_M
		if near:
			continue
		var t := Vector2(pts[2 * j + 2], pts[2 * j + 3]) - p
		var nrm := Vector2(-t.y, t.x).normalized()
		var off := hw + BANK_FROM_M
		while off <= hw + BANK_TO_M:
			for side in [-1.0, 1.0]:
				var g := _gradient(h2, w, h, ext, step, p + nrm * off * side)
				worst = maxf(worst, rad_to_deg(atan(g)))
			off += 0.25
	return worst


## The gradient's magnitude of grid `f` (w x h over `ext`, centered) at world `p`: central
## differences one grid step either side.
func _gradient(
	f: PackedFloat32Array, w: int, h: int, ext: Vector2, step: Vector2, p: Vector2
) -> float:
	var gx := (
		(_bilinear(f, w, h, ext, step, p + Vector2(step.x, 0.0))
		- _bilinear(f, w, h, ext, step, p - Vector2(step.x, 0.0))) / (2.0 * step.x)
	)
	var gz := (
		(_bilinear(f, w, h, ext, step, p + Vector2(0.0, step.y))
		- _bilinear(f, w, h, ext, step, p - Vector2(0.0, step.y))) / (2.0 * step.y)
	)
	return Vector2(gx, gz).length()


func _bilinear(
	f: PackedFloat32Array, w: int, h: int, ext: Vector2, step: Vector2, p: Vector2
) -> float:
	var g := ((p + ext * 0.5) / step).clamp(Vector2.ZERO, Vector2(w - 1.001, h - 1.001))
	var i := floori(g.x)
	var j := floori(g.y)
	var fx := g.x - i
	var fz := g.y - j
	var a := lerpf(f[j * w + i], f[j * w + i + 1], fx)
	var b := lerpf(f[(j + 1) * w + i], f[(j + 1) * w + i + 1], fx)
	return lerpf(a, b, fz)


## Every wet sample of derive `d` over document `doc` (WL over H2) stands at one body's level, or
## on a chute's ramp on the chute's line within LINE_TOL_M (TerraCorpus.water_law); the slope's
## chutes put samples on their lines.
func _assert_wet_at_levels(d: Object, doc: MapDocument) -> void:
	var law := TerraCorpus.water_law(d, doc, LINE_TOL_M)
	var said := "water law: %d wet, %d on chute lines (worst %.3f m), %d stray"
	gut.p(said % [law.wet, law.ramp, law.worst, law.stray])
	assert_gt(int(law.wet), 100, "the river has water")
	assert_gt(int(law.ramp), 0, "the chutes' ramps hold water on their lines")
	assert_eq(int(law.climbs), 0, "the chute lines never climb downstream")
	assert_eq(int(law.stray), 0, "every wet sample stands at a level or on a chute's line")
