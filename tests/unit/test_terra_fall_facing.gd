extends GutTest
## Card fall-face (board 182, "flickering/rapid changes while the falls it getting rotated"): a
## fall faces down the ledge it drops over (the ground's downhill across its lip), not along the
## drawn line, so a held fall that appears as the pen nears a lip keeps its facing while the pen's
## real points replace the look-ahead and the line near the lip re-shapes. Before, the facing was
## the line's chord there and swung about 45 deg over 0.8 s on the c film.
## The stroke is the c film's (held_fall_walk.bin's last send) cut to each pen prefix, as the pen
## draws it, with the held stroke's memory armed as the live sender arms it (card fall-combine,
## set_held_hold).

const WALK_FIXTURE := "res://tests/fixtures/held_fall_walk.bin"
## Measured 2026-12-08 (card fall-face): the fall lands at prefix 22 facing 90.0 deg and holds it,
## swing 0.00 deg, max step 0.00 deg (the line's chord there turned 81.6 -> 127.1 -> 117 deg).
const MAX_FACING_SWING_DEG := 2.0
const MAX_FACING_STEP_DEG := 1.0
## The front measured along the final stroke on a 0.1 m walk (card fall-combine's memory): 0.20 m,
## 0.30 m since card fall-pool carries the held flow down the ledge instead of along the pen's
## heading (the pool no longer overshoots the turning stroke by 0.8 m nor carves a pit 3 m past it,
## at the price of one 0.1 m sample more step-back measured along the turn).
const MAX_FRONT_BACK_M := 0.35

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
		_frames.append(
			{
				"n": n,
				"fall": has,
				"facing": rad_to_deg(atan2(fl[3], fl[2])) if has else 0.0,
				"bottom": fl[5] if has else 0.0,
				"front": front,
			}
		)
	TerraCore.set_held_hold(false)
	return _frames


static func _at(pts: PackedVector2Array, arc: PackedFloat32Array, s: float) -> Vector2:
	for k in range(1, pts.size()):
		if arc[k] >= s:
			var u := (s - arc[k - 1]) / maxf(arc[k] - arc[k - 1], 1e-6)
			return pts[k - 1].lerp(pts[k], u)
	return pts[pts.size() - 1]
