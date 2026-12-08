extends GutTest
## Card fall-steady2 (board 182, "flickering while the fall is rotated"): with the authoring view
## set (TerraCore.set_held_view), a held river's look-ahead lands where a pen moving straight on
## screen will, so the fall that appears at a lip faces about where it settles and turns smoothly
## while the pen's real points arrive, and the water front along the final stroke does not pull
## back.
## The stroke is the c film's (held_fall_walk.bin's last send) cut to each pen prefix, as the pen
## draws it, under the view the lead fit measured (cot 2.10, the home yaw's direction).

const WALK_FIXTURE := "res://tests/fixtures/held_fall_walk.bin"
const VIEW_DIR := Vector2(-0.70710678, 0.70710678)
const VIEW_COT := 2.10
## Measured 2026-12-08: 2.76 deg (6.74 with the straight look-ahead and the one-segment facing).
const MAX_FACING_STEP_DEG := 3.5
## Measured 2026-12-08: 0.20 m, while the pen is on the face (0.30 m straight, and the fall landed
## 4.7 m later).
const MAX_FRONT_BACK_M := 0.25

var _frames: Array[Dictionary] = []


func after_all() -> void:
	TerraCore.set_held_view(Vector2.ZERO, 0.0)


func test_the_held_fall_turns_smoothly_as_the_pen_crosses_the_lip() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var frames := _walk()
	var first := -1
	var worst := 0.0
	var prev := INF
	for k in frames.size():
		var fr: Dictionary = frames[k]
		if not fr["fall"]:
			assert_eq(first, -1, "prefix %d: once landed, the fall stays" % fr["n"])
			continue
		first = k if first < 0 else first
		var ang: float = fr["facing"]
		if prev != INF:
			worst = maxf(worst, absf(wrapf(ang - prev, -180.0, 180.0)))
		prev = ang
	var from: int = frames[maxi(first, 0)]["n"]
	gut.p("held view: fall from prefix %d, facing max step %.2f deg" % [from, worst])
	assert_gt(first, -1, "the fall lands while the pen draws")
	assert_lt(worst, MAX_FACING_STEP_DEG, "the fall's facing never jumps between sends")


func test_the_held_front_never_pulls_back_along_the_stroke() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var frames := _walk()
	var back := 0.0
	for k in range(1, frames.size()):
		back = maxf(back, float(frames[k - 1]["front"]) - float(frames[k]["front"]))
	gut.p("held view: front steps back at most %.2f m" % back)
	assert_lt(back, MAX_FRONT_BACK_M, "the water front along the final stroke does not pull back")


## Per pen prefix from 4 m before the lip on: whether a fall is there, its facing (deg) and the
## water front's arc along the final stroke. Derived once per run.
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
	TerraCore.set_held_view(VIEW_DIR, VIEW_COT)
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
				"front": front,
			}
		)
	TerraCore.set_held_view(Vector2.ZERO, 0.0)
	return _frames


static func _at(pts: PackedVector2Array, arc: PackedFloat32Array, s: float) -> Vector2:
	for k in range(1, pts.size()):
		if arc[k] >= s:
			var u := (s - arc[k - 1]) / maxf(arc[k] - arc[k - 1], 1e-6)
			return pts[k - 1].lerp(pts[k], u)
	return pts[pts.size() - 1]
