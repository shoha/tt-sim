extends GutTest
## The held stroke's tail (card terraform-p3-held-path; native terra 19): while a held frame's only
## edit is an append to the sculpt stroke that is the last compose primitive, the compose stage
## applies only that frame's dabs over the composed heights it holds, so a held frame's compose
## costs its own dabs whatever the stroke's length, a held Smooth's as a held Raise's (the stack
## re-stamped every dab of every primitive under the frame's: 3.0 ms a held Smooth frame in game at
## 320 ft against 1.3 for a held Raise). The bits are the whole stack's: a stroke's dabs add one by
## one in document order. Any other edit (a set, a remove, an append to another primitive, a stroke
## that is not last) re-stamps the stack as before.

const StrokeKind := preload("res://utils/terraform/kinds/stroke/stroke_kind.gd")

## A 30 fps frame, and the parity sheet's brush (test_terra_smooth_mound).
const SECONDS := 1.0 / 30.0
const RADIUS := 4.0
## A 200 ft map (40 cells) on a plane falling east.
const CELLS := Vector2i(40, 40)
const PLANE_ID := 1
const RAISE_ID := 10
const HELD_ID := 11
const AFTER_ID := 12


## The brush's points, one a frame, along `a` to `b` and back to `a`.
func _path(a: Vector2, b: Vector2, speed: float) -> PackedVector2Array:
	var out := PackedVector2Array([a])
	var frames := ceili(a.distance_to(b) / (speed * SECONDS))
	for k in range(1, frames + 1):
		out.append(a.lerp(b, float(k) / frames))
	for k in range(1, frames + 1):
		out.append(b.lerp(a, float(k) / frames))
	return out


## A derive over the plane and a raised mound (prims 1 and 10), derived; null without the library.
func _derive() -> Object:
	var doc := MapDocument.new()
	doc.size_cells = CELLS
	doc.heights.resize(doc.sample_count())
	var n := TerraCore.make_derive(doc)
	if n == null:
		return null
	n.call("set_prim", PLANE_ID, TerraCore.PLANE, PackedFloat32Array([1.0, -0.3, 0.0]))
	var dabs := PackedFloat32Array()
	var raise := _path(Vector2(-5, 0), Vector2(5, 0), 1.0)
	for k in raise.size():
		dabs.append_array(
			StrokeKind.capsule_dabs(
				raise[maxi(k - 1, 0)], raise[k], RADIUS, SECONDS, StrokeKind.RAISE
			)
		)
	n.call("set_prim", RAISE_ID, TerraCore.STROKE, dabs)
	n.call("derive_full")
	return n


## Holds a stroke of `mode` on prim HELD_ID frame by frame as TerraSession.apply_held derives it
## (set_held), then the release's catch-up. `after`: a lowering stroke added after the held one's
## first frame, so the held stroke is not the last compose primitive. Returns {"tails": each held
## frame's compose_tail, "dabs": each frame's dab count, "derive", "prims": {id: data} the held
## frames added}.
func _hold(mode: int, after := false) -> Dictionary:
	var n := _derive()
	var tails: Array[int] = []
	var counts: Array[int] = []
	var prims := {}
	var held := PackedFloat32Array()
	var pts := _path(Vector2(1, -4), Vector2(7, 4), 2.0)
	for k in pts.size():
		var d := StrokeKind.capsule_dabs(pts[maxi(k - 1, 0)], pts[k], RADIUS, SECONDS, mode)
		held.append_array(d)
		if k == 0:
			n.call("set_prim", HELD_ID, TerraCore.STROKE, d)
		else:
			n.call("append_dabs", HELD_ID, d)
		n.call("set_held", true)
		var res: Dictionary = n.call("derive")
		n.call("set_held", false)
		tails.append(int(res["work"]["compose_tail"]))
		counts.append(d.size() / 5)
		if k == 0 and after:
			var low := StrokeKind.capsule_dabs(
				Vector2(-6, 5), Vector2(-2, 5), RADIUS, 0.5, StrokeKind.LOWER
			)
			n.call("set_prim", AFTER_ID, TerraCore.STROKE, low)
			prims[AFTER_ID] = low
	n.call("derive")
	prims[HELD_ID] = held
	return {"tails": tails, "dabs": counts, "derive": n, "prims": prims}


## The digests of the same primitives derived whole on a fresh derive (the held one first).
func _twin(prims: Dictionary) -> Dictionary:
	var n := _derive()
	for id: int in [HELD_ID, AFTER_ID]:
		if prims.has(id):
			n.call("set_prim", id, TerraCore.STROKE, prims[id])
	n.call("derive_full")
	return n.call("digests")


func _check_tail(mode: int, label: String) -> void:
	if _derive() == null:
		pending("no native library")
		return
	var out := _hold(mode)
	var tails: Array[int] = out["tails"]
	var dabs: Array[int] = out["dabs"]
	assert_eq(tails[0], -1, "%s: the stroke's first frame (a set) re-stamps the stack" % label)
	var wrong := 0
	for k in range(1, tails.size()):
		wrong += int(tails[k] != dabs[k])
	assert_eq(wrong, 0, "%s: every later held frame applies only its own dabs" % label)
	assert_eq(
		(out["derive"] as Object).call("digests"),
		_twin(out["prims"]),
		"%s: the same bits as the whole stack" % label
	)


func test_held_smooth_applies_only_its_frame() -> void:
	_check_tail(StrokeKind.SMOOTH, "smooth")


func test_held_raise_applies_only_its_frame() -> void:
	_check_tail(StrokeKind.RAISE, "raise")


func test_a_stroke_not_last_restamps() -> void:
	if _derive() == null:
		pending("no native library")
		return
	var out := _hold(StrokeKind.SMOOTH, true)
	var tails: Array[int] = out["tails"]
	assert_false(tails.slice(1).any(func(t: int) -> bool: return t >= 0), "a later primitive: none")
	assert_eq(
		(out["derive"] as Object).call("digests"),
		_twin(out["prims"]),
		"the same bits as the whole stack"
	)
