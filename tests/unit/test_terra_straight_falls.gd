extends GutTest
## A steep step falls straight down (card straight-falls, the owner's note of 2026-12-06: "when the
## stroke crosses a ledge that we know doesn't have another raised ledge within our threshold, it
## should be a straight down falls"). A step of FALL_MIN up to CHUTE_MAX_M whose ground drops
## within a short arc (terra_stages.h STEEP_STEP_SLOPE) is a fall record: the level steps at the
## lip and the carve raises no ramp under it. A drop of the same height spread over the ground's
## own gentle slope stays a chute (card terraform-p2-chutes). A ledge with other raised ground
## within GAP_M is the gap rule's (test_terra_river_direction), unchanged. Settled derives of a
## drawn river (kind 18) over Sculpt Tier strokes (kind 17) on a flat plane, map metres.

const CELLS := Vector2i(64, 64)
## The derive's least fall and the chute's ceiling (terra_stages.h FALL_MIN, CHUTE_MAX_M).
const FALL_MIN := 0.75
const CHUTE_MAX := 2.5
## Below the lip the carve raises the ground (H2 over H0) by less than this (the card's bound).
const RAISE_MAX_M := 0.15
## How far below the lip the raise is read.
const BELOW_M := 6.0
## The lone platform's face (its tier strokes end here; the meadow lies at larger z).
const FACE_Z := -26.0
## The river's half width (TerraCorpus.add_river) and where beside it the bank is read.
const HW := 1.4
const BANK_M := HW + 0.5
## The printed profile's length of arc (the lip lies about 8 m down the line).
const PROFILE_M := 16.0


## Scene c (the film's): a river off the Sculpt Tier outline (1.5 m) down to the meadow. The tier's
## face drops 1.52 m within about 1 m of arc: a fall, no ramp of raised ground below the lip.
func test_c_a_river_off_the_tier_outline_falls_straight_down() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var line := _corners([Vector2(0, -34), Vector2(0.5, -27), Vector2(1, -19), Vector2(0, -11)])
	var built := _built(_outline(1.5), line)
	_assert_straight_fall(built, "c", 1.0)


## A lone 1.5 m platform: the river drawn off its face falls straight down.
func test_a_lone_1_5_m_ledge_falls_straight_down() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	_assert_straight_fall(_ledge(1.5), "ledge 1.5", 1.0)


## The low boundary: a lone 1 m platform (its level step is FALL_MIN or more) falls too, and a lone
## 0.6 m one (its step under FALL_MIN) is a riffle, no fall record.
func test_the_low_boundary() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	_assert_straight_fall(_ledge(1.0), "ledge 1.0", FALL_MIN)
	var low := _ledge(0.6)
	var r := _record(low.derive)
	gut.p("ledge 0.6: %s" % _profile(low, r))
	assert_eq(int(r["falls"]), 0, "ledge 0.6: under FALL_MIN, no fall record")
	assert_lt(_biggest_step(r), FALL_MIN, "ledge 0.6: no fall-sized step")


## The high boundary: a lone 2.4 m platform (under CHUTE_MAX_M, a chute until this card) and a 3 m
## one (a fall before and after) both fall straight down.
func test_the_high_boundary() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	_assert_straight_fall(_ledge(2.4), "ledge 2.4", 1.0)
	_assert_straight_fall(_ledge(3.0), "ledge 3.0", CHUTE_MAX)


## The same 1.5 m drop spread over 6 m of arc (the ground's own slope, 0.25) stays chutes: no fall
## record, each step under CHUTE_MAX_M eased down its ramp (the existing behaviour).
func test_a_gradual_drop_stays_a_chute() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var doc := MapDocument.create_flat(CELLS, "grass", "v", 3)
	var terra := TerraDoc.new()
	terra.add(TerraCore.PLANE, PackedFloat32Array([5.0, 0.25, 0.0]))
	TerraCorpus.add_river(terra, TerraCore.RIVER_DRAWN, _corners([Vector2(20, 0), Vector2(-20, 0)]))
	var built := {"doc": doc, "derive": TerraCache.derive_for(terra, doc)}
	var r := _record(built.derive)
	gut.p("slope 0.25: %s" % _profile(built, r))
	assert_eq(int(r["falls"]), 0, "slope 0.25: no fall record")
	var lv: PackedFloat32Array = r["level"]
	var ramp: PackedFloat32Array = r["chute"]
	var chutes := 0
	for k in range(1, lv.size()):
		var drop := lv[k - 1] - lv[k]
		if drop >= FALL_MIN - 1e-4:
			chutes += 1
			# A chute's line eases down past the step: the point after it still stands over the level.
			assert_gt(ramp[k], lv[k] + 0.05, "slope 0.25: the step at %d is a ramp" % k)
	assert_gt(chutes, 0, "slope 0.25: its steps are chutes")


## Asserts `built`'s river falls at one lip: a fall record, one level step of at least `least`
## over one segment, and no ground below the lip (on the line or beside it) raised by RAISE_MAX_M
## or more over the ground before the carve, within BELOW_M of the lip.
func _assert_straight_fall(built: Dictionary, tag: String, least: float) -> void:
	var r := _record(built.derive)
	gut.p("%s: %s" % [tag, _profile(built, r)])
	assert_gt(int(r["falls"]), 0, "%s: a fall record" % tag)
	var lv: PackedFloat32Array = r["level"]
	var k := _step_index(r)
	assert_gte(lv[k - 1] - lv[k], least - 1e-4, "%s: the level steps at the lip" % tag)
	var ramp: PackedFloat32Array = r["chute"]
	assert_almost_eq(ramp[k], lv[k], 1e-4, "%s: no chute ramp below the lip" % tag)
	var raise := _raise_below(built, r, k)
	gut.p("%s: most raise below the lip %.2f m" % [tag, raise])
	assert_lt(raise, RAISE_MAX_M, "%s: the ground below the lip is not raised" % tag)
	# The bridge draws it as a fall (WaterFalls.is_drop), not a chute's riffle.
	var doc: MapDocument = built.doc
	doc.heights = (built.derive as Object).call("doc_heights")
	doc.water_bodies = TerraBridge.water_of(built.derive, doc)["bodies"]
	var drops := PackedFloat32Array()
	for chain in RiverProfile.strokes(doc.water_bodies):
		var typed: Array[WaterBody] = []
		typed.assign(chain)
		for fall in RiverProfile.for_doc(doc, typed).falls:
			drops.append(float(fall.drop))
	assert_eq(drops.size(), 1, "%s: the profile draws one fall (%s)" % [tag, str(drops)])


## The largest raise of the carve (H2 - H0) on the line and BANK_M either side of it, from the
## lip (the point after step k) to BELOW_M on.
func _raise_below(built: Dictionary, r: Dictionary, k: int) -> float:
	var pts := _points(r)
	var s := _arcs(r)
	var worst := -INF
	var rows := PackedStringArray()
	for j in range(k, pts.size()):
		if s[j] - s[k] > BELOW_M:
			break
		var t := (pts[mini(j + 1, pts.size() - 1)] - pts[maxi(j - 1, 0)]).normalized()
		var n := Vector2(-t.y, t.x)
		for off: float in [0.0, BANK_M, -BANK_M]:
			var p := pts[j] + n * off
			var raise := _h(built, p) - _h(built, p, "H0")
			worst = maxf(worst, raise)
			if raise >= RAISE_MAX_M:
				rows.append("%.2f@%+.1f:%.2f" % [s[j] - s[k], off, raise])
	if not rows.is_empty():
		gut.p("raised (arc past the lip @ offset: raise) %s" % " ".join(rows))
	return worst


## The index of record `r`'s biggest level step (its lower point).
static func _step_index(r: Dictionary) -> int:
	var lv: PackedFloat32Array = r["level"]
	var at := 1
	for k in range(1, lv.size()):
		if lv[k - 1] - lv[k] > lv[at - 1] - lv[at]:
			at = k
	return at


static func _biggest_step(r: Dictionary) -> float:
	var k := _step_index(r)
	var lv: PackedFloat32Array = r["level"]
	return lv[k - 1] - lv[k]


## A lone platform `y` high (tier strokes 1.5 m apart, z -38 .. FACE_Z, x -10 .. 10, no other
## raised ground) and a river pressed on it at z -34 and drawn down onto the meadow at z -10.
func _ledge(y: float) -> Dictionary:
	var tiers := PackedFloat32Array()
	for k in 7:
		var z := FACE_Z - 2.0 - 1.5 * k
		tiers.append_array(PackedFloat32Array([-8.0, z, 8.0, z, 2.0, y, 0.0, 1]))
	return _built(tiers, _corners([Vector2(0, -34), Vector2(0, -10)]))


## A flat map with the tier prim `tiers` and a drawn river along `line`, derived whole.
func _built(tiers: PackedFloat32Array, line: PackedVector2Array) -> Dictionary:
	var doc := MapDocument.create_flat(CELLS, "grass", "v", 3)
	var terra := TerraDoc.new()
	terra.add(TerraCore.PLANE, PackedFloat32Array([0.0, 0.0, 0.0]))
	terra.add(TerraCorpus.LEVEL, tiers)
	TerraCorpus.add_river(terra, TerraCore.RIVER_DRAWN, line)
	return {"doc": doc, "derive": TerraCache.derive_for(terra, doc)}


## The film's Sculpt Tier outline `y` high: radius 3 round [-8,-36] -> [8,-36] -> [8,-29] ->
## [-8,-29].
static func _outline(y: float) -> PackedFloat32Array:
	var corners := [Vector2(-8, -36), Vector2(8, -36), Vector2(8, -29), Vector2(-8, -29)]
	var tier := PackedFloat32Array()
	for k in range(1, corners.size()):
		var a: Vector2 = corners[k - 1]
		var b: Vector2 = corners[k]
		tier.append_array(PackedFloat32Array([a.x, a.y, b.x, b.y, 3.0, y, 0.0, 1]))
	return tier


## The polyline through `corners`, 1 m apart (add_river resamples it as a pointer does).
static func _corners(corners: Array) -> PackedVector2Array:
	var out := PackedVector2Array([corners[0]])
	for k in range(1, corners.size()):
		var a: Vector2 = corners[k - 1]
		var b: Vector2 = corners[k]
		var steps := maxi(1, ceili(a.distance_to(b)))
		for i in range(1, steps + 1):
			out.append(a.lerp(b, float(i) / steps))
	return out


static func _record(d: Object) -> Dictionary:
	return (d.call("water_records") as Dictionary)["rivers"][0]


static func _points(r: Dictionary) -> PackedVector2Array:
	var flat: PackedFloat32Array = r["pts"]
	var out := PackedVector2Array()
	for k in flat.size() / 2:
		out.append(Vector2(flat[2 * k], flat[2 * k + 1]))
	return out


static func _arcs(r: Dictionary) -> PackedFloat64Array:
	var pts := _points(r)
	var s := PackedFloat64Array([0.0])
	for k in range(1, pts.size()):
		s.append(s[-1] + pts[k].distance_to(pts[k - 1]))
	return s


## The profile along record `r`, every 0.5 m of arc: "s:H0/H2/level/chute", and the falls count.
static func _profile(built: Dictionary, r: Dictionary) -> String:
	var pts := _points(r)
	var s := _arcs(r)
	var lv: PackedFloat32Array = r["level"]
	var ramp: PackedFloat32Array = r["chute"]
	var rows := PackedStringArray()
	var next := 0.0
	for k in pts.size():
		if s[k] + 1e-6 < next:
			continue
		if s[k] > PROFILE_M:
			break
		next += 0.5
		rows.append(
			(
				"%.1f:%.2f/%.2f/%.2f/%.2f"
				% [s[k], _h(built, pts[k], "H0"), _h(built, pts[k]), lv[k], ramp[k]]
			)
		)
	return "falls %d, s:H0/H2/level/chute %s" % [int(r["falls"]), " ".join(rows)]


## The ground `array` (H2 carved, H0 before the carve) of `built` at map XZ `p`, bilinear.
static func _h(built: Dictionary, p: Vector2, array := "H2") -> float:
	var doc: MapDocument = built.doc
	var d: Object = built.derive
	var f: PackedFloat32Array = (d.call("array_bytes", array) as PackedByteArray).to_float32_array()
	var w := 2 * (doc.samples_x() - 1) + 1
	var h := 2 * (doc.samples_z() - 1) + 1
	var ext := doc.extent_m()
	var step := Vector2(ext.x / (w - 1), ext.y / (h - 1))
	var g := ((p + ext * 0.5) / step).clamp(Vector2.ZERO, Vector2(w - 1.001, h - 1.001))
	var i := floori(g.x)
	var j := floori(g.y)
	var a := lerpf(f[j * w + i], f[j * w + i + 1], g.x - i)
	var b := lerpf(f[(j + 1) * w + i], f[(j + 1) * w + i + 1], g.x - i)
	return lerpf(a, b, g.y - j)
