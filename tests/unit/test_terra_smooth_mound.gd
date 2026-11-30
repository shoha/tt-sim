extends GutTest
## Smooth evens a held mound with the switch on as it does off (card terraform-p3-smooth, GAP-S1 in
## docs/research/2026-11-22-terraform-audit/phase2_parity.md). The parity sheet's raise row, moved
## to the map's centre on a flank falling east: a Raise of radius 4 m dragged 10 m at 1 m/s and held
## 3 s at its east end, then one Smooth pass of radius 4 m across the mound's east half at 2 m/s,
## held 0.5 s. Both ways from the same ground: HeightStroke on the map document, and stroke (kind 3)
## primitives on the derive. The raised mound is past the rock rule's start
## (TerrainRules.CLIFF_START_DEG) by the smooth path; off evens it below, and on must too.
##
## 2026-11-29 (terra 17 smooth): steepest by the path raw 48.6, off 41.9, on 40.4 degrees; on within
## 227 mm of HeightStroke at worst, 29 mm on average over the samples off moved. The one-pass model
## before stood 3.1 degrees steeper than off by the path (40.2 against 37.1 on a 17 degree flank,
## 36.8 against 33.4 on the flat), 310 mm worst and 43 mm mean. What is left is the brush's order:
## HeightStroke smooths the path's start against a crest its later dabs have not lowered yet, so it
## leaves the start up to 19 cm higher and the end up to 8 cm lower than the order-free passes do.

const StrokeKind := preload("res://utils/terraform/kinds/stroke/stroke_kind.gd")

## A 30 fps frame.
const SECONDS := 1.0 / 30.0
const RADIUS := 4.0
## A 200 ft map (40 cells).
const CELLS := Vector2i(40, 40)
## The ground falls east at this gradient (24 degrees), so the mound's east flank is a rock face.
const TILT := -0.45
const RAISE_FROM := Vector2(-5.0, 0.0)
const RAISE_TO := Vector2(5.0, 0.0)
const RAISE_SPEED := 1.0
const RAISE_HOLD := 3.0
const SMOOTH_FROM := Vector2(1.0, -4.0)
const SMOOTH_TO := Vector2(7.0, 4.0)
const SMOOTH_SPEED := 2.0
const SMOOTH_HOLD := 0.5
## The bounds on |on - off| (metres): at worst, and on average over the samples off moved.
const WORST_M := 0.25
const MEAN_M := 0.035
## On may stand this much steeper by the path than off (degrees).
const SLOPE_SLACK_DEG := 1.0


## The brush's points, one a frame, along `a` to `b` at `speed` then held `hold` seconds at `b`.
func _path(a: Vector2, b: Vector2, speed: float, hold: float) -> PackedVector2Array:
	var out := PackedVector2Array([a])
	var frames := ceili(a.distance_to(b) / (speed * SECONDS))
	for k in range(1, frames + 1):
		out.append(a.lerp(b, minf(1.0, float(k) / frames)))
	for k in ceili(hold / SECONDS):
		out.append(b)
	return out


## The two strokes both ways. Returns {"off": document heights, "on": the derive's document
## heights, "raised": the document after the Raise, "base": before it, "doc"}, or {} without the
## native library.
func _both_ways() -> Dictionary:
	var doc := MapDocument.new()
	doc.size_cells = CELLS
	doc.heights.resize(doc.sample_count())
	var n := TerraCore.make_derive(doc)
	if n == null:
		return {}
	n.call("set_prim", 1, TerraCore.PLANE, PackedFloat32Array([1.0, TILT, 0.0]))
	n.call("derive_full")
	doc.heights = n.call("doc_heights")
	var base := doc.heights.duplicate()
	var raised := PackedFloat32Array()
	var id := 10
	for s: Array in [
		[HeightBrush.RAISE, StrokeKind.RAISE, _path(RAISE_FROM, RAISE_TO, RAISE_SPEED, RAISE_HOLD)],
		[
			HeightBrush.SMOOTH,
			StrokeKind.SMOOTH,
			_path(SMOOTH_FROM, SMOOTH_TO, SMOOTH_SPEED, SMOOTH_HOLD)
		],
	]:
		if s[0] == HeightBrush.SMOOTH:
			raised = doc.heights.duplicate()
		var stroke := HeightStroke.begin(doc, s[0])
		var points: PackedVector2Array = s[2]
		var dabs := PackedFloat32Array()
		for k in points.size():
			var from := points[maxi(k - 1, 0)]
			stroke.dab(from, points[k], RADIUS, SECONDS)
			dabs.append_array(StrokeKind.capsule_dabs(from, points[k], RADIUS, SECONDS, s[1]))
		stroke.complete()
		assert_true(n.call("set_prim", id, TerraCore.STROKE, dabs), "the dabs are a valid primitive")
		id += 1
	n.call("derive")
	return {
		"off": doc.heights,
		"on": n.call("doc_heights"),
		"raised": raised,
		"base": base,
		"doc": doc,
	}


## The steepest slope (degrees) within the smooth pass's reach (0.5 m inside its edge) over the
## document's samples, central differences over two steps as the shading normals take them.
func _steepest_by_the_path(doc: MapDocument, h: PackedFloat32Array) -> float:
	var w := doc.samples_x()
	var step := doc.sample_step()
	var origin := -doc.extent_m() * 0.5
	var seg := SMOOTH_TO - SMOOTH_FROM
	var worst := 0.0
	for z in range(1, doc.samples_z() - 1):
		for x in range(1, w - 1):
			var p := origin + Vector2(x, z) * step
			var t := clampf((p - SMOOTH_FROM).dot(seg) / seg.length_squared(), 0.0, 1.0)
			if p.distance_to(SMOOTH_FROM + seg * t) > RADIUS - 0.5:
				continue
			var i := z * w + x
			var gx := (h[i + 1] - h[i - 1]) / (2.0 * step.x)
			var gz := (h[i + w] - h[i - w]) / (2.0 * step.y)
			worst = maxf(worst, rad_to_deg(atan(sqrt(gx * gx + gz * gz))))
	return worst


func test_a_smoothed_mound_loses_its_rock_as_off_does() -> void:
	var r := _both_ways()
	if r.is_empty():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var doc: MapDocument = r["doc"]
	var off: PackedFloat32Array = r["off"]
	var on: PackedFloat32Array = r["on"]
	var base: PackedFloat32Array = r["base"]
	var worst := 0.0
	var sum := 0.0
	var count := 0
	for i in off.size():
		var gap := absf(on[i] - off[i])
		worst = maxf(worst, gap)
		if off[i] != base[i]:
			sum += gap
			count += 1
	var mean := sum / maxi(count, 1)
	var raw_deg := _steepest_by_the_path(doc, r["raised"])
	var off_deg := _steepest_by_the_path(doc, off)
	var on_deg := _steepest_by_the_path(doc, on)
	gut.p(
		(
			"smooth mound: steepest by the path raw %.1f off %.1f on %.1f deg; on within %.4f m"
			+ " of HeightStroke (mean %.4f over %d samples)"
		)
		% [raw_deg, off_deg, on_deg, worst, mean, count]
	)
	var cliff := TerrainRules.CLIFF_START_DEG
	assert_gt(raw_deg, cliff, "the raised mound is rock by the path before the smooth")
	assert_lt(off_deg, cliff, "off evens the mound below the rock rule")
	assert_lt(on_deg, cliff, "on evens the mound below the rock rule")
	assert_lt(on_deg, off_deg + SLOPE_SLACK_DEG, "on is no steeper by the path than off")
	assert_lt(worst, WORST_M, "on within %.2f m of HeightStroke" % WORST_M)
	assert_lt(mean, MEAN_M, "on within %.3f m of HeightStroke on average" % MEAN_M)
