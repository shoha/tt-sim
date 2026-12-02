class_name PainterMannerBattens
extends RefCounted

## Battens over a board wall's joints, the hand-drawn manner's relief in the mesh (card
## look-wood-walls, direction C, PainterMannerHost.wood_manner 3): the board cottage read thin
## beside the stone house, whose stones are drawn; here the boards stand in the mesh, so the sun's
## light steps paint each batten's lit and shaded sides.
##
## The model. On every wall face with a `board_width` (procgen's boarded wall) a strip W_M wide
## stands PROUD_M off the face up each board joint (the shader's: a multiple of the face's course
## from its origin, PainterMannerMesh.code_and_accent), as far as the wall's own front triangles
## reach, so a batten stops at an opening's head and sill and never crosses a window. Each batten is
## its front and its two sides (6 triangles; the top and foot are left open: seen from above, the
## wall shows through a 7 by 3 cm gap). They are appended to the draw before the wander, so they
## lean with their wall; PROUD_M is the trim's stand-off (PainterMannerMesh.MIN_PROUD_M), since the
## uncut wall strays a few centimetres from the field between its vertices. They cast no shadow
## (the draw does not; the shadow child keeps the recipe's triangles).
## Pure: the same Grow gives the same triangles.

## A batten's width and how far it stands off its wall, metres.
const W_M := 0.07
const PROUD_M := 0.03
## A batten shorter than this (a sliver beside an opening) is left out, metres.
const MIN_M := 0.15
## No batten within this of a wall's end (the shader's corner board is 14 cm), metres.
const END_M := 0.16
## A wall's front: its triangles within this of the face plane (metres), this close to its normal.
const FRONT_M := 0.03
const FRONT_DOT := 0.9
## The course a board wall falls back to when its record gives none (the shader's pattern 3).
const BOARD_M := 0.24


## Appends the battens of every board wall in `m` (its front triangles found in `out`) to `out`.
## Returns the triangles added.
static func add(m: PainterMannerMesh.Grow, out: PackedInt32Array) -> int:
	var fronts: Dictionary = {}
	var first: Dictionary = {}
	var winding := 0.0
	for t in range(0, out.size() - 2, 3):
		var k := out[t]
		var rv: Variant = m.rec[k]
		if rv == null:
			continue
		var r: Dictionary = rv
		if str(r["kind"]) != "wall_face" or float(r.get("board_width", 0.0)) <= 0.0:
			continue
		var n: Vector3 = r["n"]
		if m.nor[k].dot(n) < FRONT_DOT:
			continue
		if absf((m.pos[k] - (r["origin"] as Vector3)).dot(n)) > FRONT_M:
			continue
		var id := str(r["id"])
		if not fronts.has(id):
			fronts[id] = []
			first[id] = k
		var a := out[t]
		var b := out[t + 1]
		var c := out[t + 2]
		(fronts[id] as Array).append([m.uv2[a], m.uv2[b], m.uv2[c]])
		if winding == 0.0:
			winding = signf((m.pos[b] - m.pos[a]).cross(m.pos[c] - m.pos[a]).dot(n))
	var before := out.size()
	for id: String in fronts:
		var k0: int = first[id]
		var r: Dictionary = m.rec[k0]
		var cr := course_of(r)
		var u_len := float(r["u_len"])
		var j := 1
		while j * cr < u_len - END_M:
			var x := j * cr
			j += 1
			if x < END_M:
				continue
			for span: Vector2 in spans(fronts[id], x):
				if span.y - span.x >= MIN_M:
					_batten(m, out, r, m.col[k0], x, span, winding)
	return (out.size() - before) / 3


## The course of a wall face record in metres, as the shader reads it (CUSTOM0.z's fraction; its
## pattern's own when none). Pure.
static func course_of(r: Dictionary) -> float:
	var z := PainterMannerMesh.code_and_accent(r).x
	var cr := fposmod(z + 0.01, 1.0) - 0.01
	return cr if cr > 0.05 else BOARD_M


## The merged spans of the face's height (Vector2(from, to), metres up the face) that the 2D
## triangles `tris` (frame coordinates) cover along the line at `x` metres along it. Pure.
static func spans(tris: Array, x: float) -> Array[Vector2]:
	var cuts: Array[Vector2] = []
	for tri: Array in tris:
		var ys: Array[float] = []
		for e in 3:
			var p: Vector2 = tri[e]
			var q: Vector2 = tri[(e + 1) % 3]
			if (p.x - x) * (q.x - x) <= 0.0 and absf(q.x - p.x) > 0.0001:
				ys.append(p.y + (x - p.x) / (q.x - p.x) * (q.y - p.y))
		if ys.size() >= 2:
			cuts.append(Vector2(ys.min(), ys.max()))
	cuts.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.x < b.x)
	var merged: Array[Vector2] = []
	for c in cuts:
		if not merged.is_empty() and c.x <= merged[-1].y + 0.01:
			merged[-1].y = maxf(merged[-1].y, c.y)
		else:
			merged.append(c)
	return merged


## One batten at `x` along record `r`'s face over `span`: its front and its two sides, wound as the
## wall's front (`winding` the sign of its triangles' normal along the face's).
static func _batten(
	m: PainterMannerMesh.Grow,
	out: PackedInt32Array,
	r: Dictionary,
	colour: Color,
	x: float,
	span: Vector2,
	winding: float
) -> void:
	var o: Vector3 = r["origin"]
	var u: Vector3 = r["u"]
	var v: Vector3 = r["v"]
	var n: Vector3 = r["n"]
	var x0 := x - W_M * 0.5
	var x1 := x + W_M * 0.5
	var rise := Vector3(0.0, span.y - span.x, 0.0)
	var quads := [
		[n, Vector3(x0, span.x, PROUD_M), Vector3(x1, span.x, PROUD_M)],
		[-u, Vector3(x0, span.x, 0.0), Vector3(x0, span.x, PROUD_M)],
		[u, Vector3(x1, span.x, PROUD_M), Vector3(x1, span.x, 0.0)],
	]
	for qd: Array in quads:
		var nq: Vector3 = qd[0]
		var a: Vector3 = qd[1]
		var b: Vector3 = qd[2]
		var ids: Array[int] = []
		for p: Vector3 in [a, b, b + rise, a + rise]:
			ids.append(m.add(o + u * p.x + v * p.y + n * p.z, nq, colour, r))
		var s := signf((m.pos[ids[1]] - m.pos[ids[0]]).cross(m.pos[ids[2]] - m.pos[ids[0]]).dot(nq))
		if s == winding or winding == 0.0:
			out.append_array(PackedInt32Array([ids[0], ids[1], ids[2], ids[0], ids[2], ids[3]]))
		else:
			out.append_array(PackedInt32Array([ids[0], ids[2], ids[1], ids[0], ids[3], ids[2]]))
