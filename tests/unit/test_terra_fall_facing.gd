extends GutTest
## Card fall-face (board 182, "flickering/rapid changes while the falls it getting rotated"): a
## fall faces down the ledge it drops over (the ground's downhill across its lip), not along the
## drawn line, so a held fall that appears as the pen nears a lip keeps its facing while the pen's
## real points replace the look-ahead and the line near the lip re-shapes. Before, the facing was
## the line's chord there and swung about 45 deg over 0.8 s on the c film.
## The stroke is the c film's (held_fall_walk.bin's last send) cut to each pen prefix, as the pen
## draws it, with the held stroke's memory armed as the live sender arms it (card fall-combine,
## set_held_hold).
## Card fall-curtain: the facing measured is the DRAWN curtain's, not the fall record's: the record
## held 90.0 deg on every send while the curtain the painter draws (along the river's line from the
## lip to WaterCarve.fall_foot past it, _curtain) turned 81 -> 134 -> 120 deg with the pen, because
## the line ran down the face the way the pen went. The derive now redraws each face as a straight
## run down the ledge (terra_water.cpp straighten_faces).

const WALK_FIXTURE := "res://tests/fixtures/held_fall_walk.bin"
## Measured 2026-12-08 (card fall-curtain): the drawn curtain lands at prefix 22 at 89.5 deg and
## swings 2.2 deg in all, at most 0.4 deg per send (before: 53.5 deg, 9.0 deg per send).
const MAX_FACING_SWING_DEG := 4.0
const MAX_FACING_STEP_DEG := 1.0
## The front measured along the final stroke on a 0.1 m walk (card fall-combine's memory): 0.20 m,
## 0.30 m since card fall-pool carries the held flow down the ledge instead of along the pen's
## heading (the pool no longer overshoots the turning stroke by 0.8 m nor carves a pit 3 m past it,
## at the price of one 0.1 m sample more step-back measured along the turn).
const MAX_FRONT_BACK_M := 0.35
## The drawn lip (card fall-slide): still once the pen is this far past it, a step under this while
## the pen crosses it.
const MAX_LIP_PEN_M := 1.0
const MAX_LIP_STEP_PAST_M := 0.03
const MAX_LIP_STEP_M := 0.16

var _frames: Array[Dictionary] = []


func after_all() -> void:
	TerraCore.set_held_hold(false)


func test_the_held_fall_keeps_its_facing_as_the_pen_crosses_the_lip() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var frames := _walk()
	var first := -1
	var worst := 0.0
	var prev := INF
	var lo := INF
	var hi := -INF
	var base := INF
	for k in frames.size():
		var fr: Dictionary = frames[k]
		if not fr["fall"]:
			assert_eq(first, -1, "prefix %d: once landed, the fall stays" % fr["n"])
			continue
		first = k if first < 0 else first
		var ang: float = fr["facing"]
		base = ang if base == INF else base
		var rel := wrapf(ang - base, -180.0, 180.0)
		lo = minf(lo, rel)
		hi = maxf(hi, rel)
		if prev != INF:
			worst = maxf(worst, absf(wrapf(ang - prev, -180.0, 180.0)))
		prev = ang
	var from: int = frames[maxi(first, 0)]["n"]
	gut.p(
		(
			"fall facing: from prefix %d at %.1f deg, swing %.2f deg, max step %.2f deg"
			% [from, base, hi - lo, worst]
		)
	)
	assert_gt(first, -1, "the fall lands while the pen draws")
	assert_lt(hi - lo, MAX_FACING_SWING_DEG, "the fall's facing stays put while the pen draws")
	assert_lt(worst, MAX_FACING_STEP_DEG, "the fall's facing never jumps between sends")


## Card fall-slide (board 189): the drawn lip holds still once the pen has reached it and is
## MAX_LIP_PEN_M past it. Before the conditioner was split at the lip, the pen turning west on the
## face slid the lip 1.06 m in x (up to 0.17 m per send); measured after: 0.000 m with the pen past,
## 0.14 m at most per send while the pen nears and crosses it (the look-ahead's lip).
func test_the_held_lip_stays_put_once_the_pen_is_past() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var past := 0.0
	var any := 0.0
	var prev := Vector2.INF
	var reached := false
	for fr in _walk():
		if not fr["fall"]:
			continue
		var lip: Vector2 = fr["lip"]
		reached = reached or lip.distance_to(fr["tip"]) < 0.5 * MAX_LIP_PEN_M
		if prev != Vector2.INF:
			var step := prev.distance_to(lip)
			any = maxf(any, step)
			if reached and lip.distance_to(fr["tip"]) > MAX_LIP_PEN_M:
				past = maxf(past, step)
		prev = lip
	gut.p("fall lip: max step %.3f m, %.3f m with the pen past it" % [any, past])
	assert_lt(past, MAX_LIP_STEP_PAST_M, "the lip holds still once the pen is past it")
	assert_lt(any, MAX_LIP_STEP_M, "the lip never jumps while the pen crosses it")


func test_the_held_front_never_pulls_back_along_the_stroke() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var frames := _walk()
	var back := 0.0
	for k in range(1, frames.size()):
		back = maxf(back, float(frames[k - 1]["front"]) - float(frames[k]["front"]))
	gut.p("fall facing: front steps back at most %.2f m" % back)
	assert_lt(back, MAX_FRONT_BACK_M, "the water front along the final stroke does not pull back")


func test_the_held_fall_bottom_never_reverses() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var frames := _walk()
	var levels := PackedFloat32Array()
	for fr in frames:
		if fr["fall"] and (levels.is_empty() or not is_equal_approx(levels[-1], fr["bottom"])):
			levels.append(fr["bottom"])
	var reversals := 0
	for k in range(2, levels.size()):
		if (levels[k] - levels[k - 1]) * (levels[k - 1] - levels[k - 2]) < 0.0:
			reversals += 1
	gut.p("fall facing: bottom levels %s, %d reversals" % [levels, reversals])
	assert_eq(reversals, 0, "the held fall's bottom level never goes back while held")


## Per pen prefix from 4 m before the lip on: whether a fall is there, its facing (deg), its bottom
## level and the water front's arc along the final stroke. Derived once per run.
func _walk() -> Array[Dictionary]:
	if not _frames.is_empty():
		return _frames
	var f := FileAccess.open(WALK_FIXTURE, FileAccess.READ)
	var walk: Dictionary = f.get_var()
	f.close()
	var sends: Array = walk["sends"]
	var full: PackedFloat32Array = sends[sends.size() - 1]
	var pts := PackedVector2Array()
	for k in range(3, full.size() - 1, 2):
		pts.append(Vector2(full[k], full[k + 1]))
	var arc := PackedFloat32Array([0.0])
	for k in range(1, pts.size()):
		arc.append(arc[k - 1] + pts[k].distance_to(pts[k - 1]))
	TerraCore.set_held_hold(true)
	for n in range(18, pts.size() + 1):
		var d: RefCounted = TerraCore.make_derive_grid(walk["grid"]["size"], walk["grid"]["extent"])
		for p in walk["prims"]:
			d.call("set_prim", p["id"], p["kind"], p["data"])
		d.call("set_prim", 9999, TerraCore.RIVER_DRAWN, full.slice(0, 3 + 2 * n))
		d.call("derive_full")
		var front := 0.0
		var t := 0.0
		while t < arc[arc.size() - 1]:
			var p := _at(pts, arc, t)
			if float(d.call("water_at", p.x, p.y)) - float(d.call("height_at", p.x, p.y)) > 0.03:
				front = t
			t += 0.1
		var fl: PackedFloat32Array = d.call("falls")
		var has := fl.size() >= 7
		var run := _curtain(d, fl) if has else PackedVector2Array()
		var v := run[1] - run[0] if run.size() == 2 else Vector2.ZERO
		_frames.append(
			{
				"n": n,
				"fall": has,
				"facing": rad_to_deg(atan2(v.y, v.x)) if has else 0.0,
				"bottom": fl[5] if has else 0.0,
				"front": front,
				"lip": run[0] if run.size() == 2 else Vector2.ZERO,
				"tip": pts[n - 1],
			}
		)
	TerraCore.set_held_hold(false)
	return _frames


## The drawn curtain's run [lip, foot] in world XZ, as the painter places it (TerraWaterField._steps
## and table): along the river's downstream line from the lip, the middle of the line's segment
## nearest the fall record, to WaterCarve.fall_foot of the drop past it. Empty when none matches.
static func _curtain(d: RefCounted, fl: PackedFloat32Array) -> PackedVector2Array:
	var rec: Dictionary = d.call("water_records")
	var at := Vector2(fl[0], fl[1])
	for r in rec["rivers"]:
		var p: PackedFloat32Array = r["pts"]
		var pts := PackedVector2Array()
		var arc := PackedFloat32Array()
		for k in range(0, p.size() - 1, 2):
			pts.append(Vector2(p[k], p[k + 1]))
			arc.append(0.0 if arc.is_empty() else arc[-1] + pts[-1].distance_to(pts[-2]))
		var best := INF
		var kb := -1
		for k in range(1, pts.size()):
			var dd := ((pts[k] + pts[k - 1]) * 0.5).distance_to(at)
			if bool(r.get("profile", false)):
				dd = Geometry2D.get_closest_point_to_segment(at, pts[k - 1], pts[k]).distance_to(at)
			if dd < best:
				best = dd
				kb = k
		if kb < 1 or best > 1.0:
			continue
		var lip := (arc[kb - 1] + arc[kb]) * 0.5
		# Card river-front: a profile river's record slides along its segment and the painter reads
		# its own arc there (TerraWaterField._steps with slide).
		if bool(r.get("profile", false)):
			var on := Geometry2D.get_closest_point_to_segment(at, pts[kb - 1], pts[kb])
			lip = arc[kb - 1] + on.distance_to(pts[kb - 1])
		var foot := lip + WaterCarve.fall_foot(fl[4] - fl[5], float(r["depth"]))
		return PackedVector2Array([_at(pts, arc, lip), _at(pts, arc, foot)])
	return PackedVector2Array()


static func _at(pts: PackedVector2Array, arc: PackedFloat32Array, s: float) -> Vector2:
	for k in range(1, pts.size()):
		if arc[k] >= s:
			var u := (s - arc[k - 1]) / maxf(arc[k] - arc[k - 1], 1e-6)
			return pts[k - 1].lerp(pts[k], u)
	return pts[pts.size() - 1]
