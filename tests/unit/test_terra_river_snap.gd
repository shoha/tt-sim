extends GutTest
## The snapped fall (cards river-snap, river-snap2; native terra_river_profile.cpp snap_line): a
## drawn river whose pen comes within the look-ahead of a ledge it heads for is a fall decided from
## the stroke's settled prefix, its brink B on the ledge's edge, its run straight down the cliff's
## own downhill F. These read TerraDerive.snap_preview (the snapped line and its falls for pen
## points over a derive's ground) with the switch set from the test (TerraRiverProfile.set_snap),
## over the c film's Sculpt Tier (test_terra_river_direction's: a 1.5 m tier whose south face
## falls to +z).

const CELLS := Vector2i(64, 64)
const TIER_Y := 1.5
## The river's half width (TerraCorpus.add_river's).
const HW := 1.4
## The look-ahead's longest reach (native SNAP_AHEAD_MAX_M) and the brink's drop under the top.
const AHEAD_MAX := 2.5
const BRINK_DROP := 0.1
## Card river-gap: the c film's walk (river-snap3's, snap 15) cut to four held sends at its start.
const START_FIXTURE := "res://tests/fixtures/held_start_walk.bin"
## Card river-wedge2: the same walk's held sends 23..27, the pen nearing the ledge before its fall.
const WEDGE_FIXTURE := "res://tests/fixtures/held_wedge_walk.bin"
## Past the tip, the round end's rim: the half width (HW) plus native GAP_SHOULDER_M (1.5 m).
const AHEAD_CLEAR_M := 2.9

var _derive: Object = null
## The process's switches before this script (SNAP_DEFAULT since card river-ship), restored after
## each test so later scripts in the shard run the game's model.
var _snap_was := 0


func before_all() -> void:
	if not TerraCore.native_available():
		return
	_snap_was = TerraRiverProfile.snap_flags()
	var doc := MapDocument.create_flat(CELLS, "grass", "v", 3)
	var terra := TerraDoc.new()
	terra.add(TerraCore.PLANE, PackedFloat32Array([0.0, 0.0, 0.0]))
	terra.add(TerraCorpus.LEVEL, _sculpt_tier())
	_derive = TerraCache.derive_for(terra, doc)


func after_each() -> void:
	TerraRiverProfile.set_snap(_snap_was)


## The switch is the test's: off gives no snapped fall; on, the c stroke snaps one fall, and a
## rule turns the snapped fall on with it.
func test_the_switch_is_set_from_a_test() -> void:
	if _derive == null:
		pending(TerraCorpus.NO_LIBRARY)
		return
	var pen := _pen([Vector2(0, -34), Vector2(0, -15)])
	TerraRiverProfile.set_snap(0)
	assert_eq(TerraRiverProfile.snap_flags(), 0, "off")
	assert_eq(_falls(pen).size(), 0, "off: no snapped fall")
	TerraRiverProfile.set_snap(TerraRiverProfile.SNAP_ON)
	assert_eq(_falls(pen).size(), 1, "on: the c stroke snaps one fall")
	TerraRiverProfile.set_snap(TerraRiverProfile.SNAP_EXIT)
	assert_eq(
		TerraRiverProfile.snap_flags(),
		TerraRiverProfile.SNAP_ON | TerraRiverProfile.SNAP_EXIT,
		"a rule turns the snapped fall on with it"
	)


## The same pen points over the same ground give the same line and fall, bit for bit.
func test_the_snapped_line_is_deterministic() -> void:
	if _derive == null:
		pending(TerraCorpus.NO_LIBRARY)
		return
	TerraRiverProfile.set_snap(TerraRiverProfile.SNAP_ON)
	var pen := _pen([Vector2(-3, -34), Vector2(1, -22), Vector2(0, -12)])
	var a: Dictionary = _derive.call("snap_preview", pen, HW)
	var b: Dictionary = _derive.call("snap_preview", pen.duplicate(), HW)
	assert_eq(a["line"], b["line"], "the same line")
	assert_eq(a["falls"], b["falls"], "the same falls")
	assert_eq((a["falls"] as Array).size(), 1, "one fall")


## The pen walking down the c stroke: the fall is decided while the pen is still on the tier, at
## most the look-ahead (plus a resample step and the settled segment) short of the brink, and from
## then on every later send keeps the same brink and facing.
func test_the_fall_is_decided_ahead_of_the_pen_and_stays() -> void:
	if _derive == null:
		pending(TerraCorpus.NO_LIBRARY)
		return
	TerraRiverProfile.set_snap(TerraRiverProfile.SNAP_ON)
	var full := _pen([Vector2(0, -34), Vector2(0, -12)])
	var decided := -1
	var first := {}
	for n in range(4, full.size() / 2 + 1):
		var falls := _falls(full.slice(0, 2 * n))
		if falls.is_empty():
			assert_eq(decided, -1, "no fall goes away once decided (send %d)" % n)
			continue
		var f: Dictionary = falls[0]
		if decided < 0:
			decided = n
			first = f
			var tip := Vector2(full[2 * n - 2], full[2 * n - 1])
			var b := Vector2(f["bx"], f["bz"])
			gut.p("decided at send %d: tip z %.2f, brink z %.2f" % [n, tip.y, b.y])
			assert_lt(tip.y, b.y, "the pen is still above the brink")
			assert_lt(b.y - tip.y, AHEAD_MAX + 1.5, "within the look-ahead of the brink")
			continue
		assert_eq(f["bx"], first["bx"], "the brink's x stays (send %d)" % n)
		assert_eq(f["bz"], first["bz"], "the brink's z stays (send %d)" % n)
		assert_eq(f["fx"], first["fx"], "the facing stays (send %d)" % n)
	assert_gt(decided, 0, "the fall is decided")


## An oblique stroke (about 30 degrees off the face's downhill) still arrives square: F is the
## cliff's own downhill (+z), and the line leaves B straight along it down the face.
func test_an_oblique_stroke_arrives_square_to_the_ledge() -> void:
	if _derive == null:
		pending(TerraCorpus.NO_LIBRARY)
		return
	TerraRiverProfile.set_snap(TerraRiverProfile.SNAP_ON)
	var pen := _pen([Vector2(-6, -34), Vector2(5, -15)])
	var out: Dictionary = _derive.call("snap_preview", pen, HW)
	var falls: Array = out["falls"]
	assert_eq(falls.size(), 1, "one fall")
	if falls.is_empty():
		return
	var f: Dictionary = falls[0]
	var fdir := Vector2(f["fx"], f["fz"])
	assert_gt(fdir.dot(Vector2(0, 1)), 0.98, "F is the face's downhill (%s)" % fdir)
	var line: PackedFloat32Array = out["line"]
	var b := Vector2(f["bx"], f["bz"])
	var at := _nearest(line, b)
	assert_lt(Vector2(line[2 * at], line[2 * at + 1]).distance_to(b), 0.15, "the line passes B")
	var ahead := mini(at + 4, line.size() / 2 - 1)
	var run := Vector2(line[2 * ahead] - line[2 * at], line[2 * ahead + 1] - line[2 * at + 1])
	assert_gt(run.normalized().dot(fdir), 0.99, "the line runs down F from B")


## Rule SNAP_EDGE (pinned, card river-snap3): an oblique stroke's brink is the edge point nearest
## the deciding pen point, on the edge line (its ground at the face's top less the brink drop),
## straight across the edge from it rather than where the heading met the edge.
func test_the_edge_rule_puts_the_brink_across_from_the_deciding_point() -> void:
	if _derive == null:
		pending(TerraCorpus.NO_LIBRARY)
		return
	var pen := _pen([Vector2(-6, -34), Vector2(5, -15)])
	TerraRiverProfile.set_snap(TerraRiverProfile.SNAP_ON)
	var base: Array = _falls(pen)
	TerraRiverProfile.set_snap(TerraRiverProfile.SNAP_EDGE)
	var edge: Array = _falls(pen)
	assert_eq(edge.size(), 1, "one fall")
	if edge.is_empty() or base.is_empty():
		return
	var f: Dictionary = edge[0]
	var b := Vector2(f["bx"], f["bz"])
	var b0 := Vector2(base[0]["bx"], base[0]["bz"])
	gut.p("edge brink %s, heading brink %s" % [b, b0])
	assert_almost_eq(_ground(b), float(f["top"]) - BRINK_DROP, 0.03, "B stands on the edge line")
	assert_almost_eq(b.y, b0.y, 0.2, "both on the straight edge line")
	assert_lt(b.x, b0.x - 0.3, "the brink sits back toward the pen, across from where it decided")


## Rule SNAP_EDGE is pinned (card river-snap3): the pen decides heading for the face, then walks
## west along the tier's top and comes down 3 m west. Every send from the decision on keeps the
## same brink and facing, bit for bit (river-snap2's edge followed the walk, 0.33 m on perp).
func test_the_edge_brink_never_moves_while_held() -> void:
	if _derive == null:
		pending(TerraCorpus.NO_LIBRARY)
		return
	TerraRiverProfile.set_snap(TerraRiverProfile.SNAP_ON | TerraRiverProfile.SNAP_EDGE)
	var full := _pen([Vector2(0, -34), Vector2(0, -28.5), Vector2(-3, -28.5), Vector2(-3, -15)])
	var first := {}
	for n in range(4, full.size() / 2 + 1):
		var falls := _falls(full.slice(0, 2 * n))
		if falls.is_empty():
			assert_true(first.is_empty(), "no fall goes away once decided (send %d)" % n)
			continue
		var f: Dictionary = falls[0]
		if first.is_empty():
			first = f
			continue
		for key in ["bx", "bz", "fx", "fz", "top", "foot"]:
			assert_eq(f[key], first[key], "%s stays (send %d)" % [key, n])
	assert_false(first.is_empty(), "the fall is decided")
	var b := Vector2(first["bx"], first["bz"])
	assert_almost_eq(_ground(b), float(first["top"]) - BRINK_DROP, 0.03, "B stands on the edge line")


## Card river-gap (board 220): the c film's start, the pen pressed on the upper tier strip's rim and
## walking down the slope into the 2 m trough between the two strips (sends 4, 10, 16, 24 of the
## film's walk; the line a stub shorter than its half width). The closing bridges the trough at the
## source's level, so the round end past the tip is an ordinary river end: no water stands over dry
## ground more than 0.3 m under it (before the fix 4 to 20 such edges per send, up to 1.37 m: the
## source's water over the bare slope, drawn as a white curtain into the trough).
func test_the_start_beside_a_narrow_trough_leaves_no_open_water_edge() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var f := FileAccess.open(START_FIXTURE, FileAccess.READ)
	var walk: Dictionary = f.get_var()
	f.close()
	var was := TerraRiverProfile.enabled()
	TerraRiverProfile.set_enabled(true)
	TerraCore.set_held_hold(true)
	for snap in [0, TerraRiverProfile.SNAP_DEFAULT]:
		TerraRiverProfile.set_snap(snap)
		for i in (walk["sends"] as Array).size():
			var d: RefCounted = TerraCore.make_derive_grid(walk["grid"]["size"], walk["grid"]["extent"])
			for p: Dictionary in walk["prims"]:
				d.call("set_prim", p["id"], p["kind"], p["data"])
			d.call("set_prim", 9999, TerraCore.RIVER_DRAWN, walk["sends"][i])
			d.call("derive_full")
			var open := _open_edges(d)
			assert_eq(open.x, 0.0, "snap %d send %d: open edges (worst %.2f m)" % [snap, i, open.y])
	TerraCore.set_held_hold(false)
	TerraRiverProfile.set_enabled(was)


## Card river-wedge2: the c film's held sends 23..27, the pen 3.5 m short of the ledge's face and no
## fall record yet. The carve builds no ground ahead of the river's tip: past the round end's rim
## (a half width plus GAP_SHOULDER_M, 2.9 m) no sample stands over its uncarved ground. Before the
## fix the end's bank fill fanned out down the face, +0.1 m a send (0.47 m by send 27), and
## the painted ground shaded it as a dark wedge until the fall's carve arrived.
func test_the_carve_raises_no_ground_ahead_of_the_tip() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var f := FileAccess.open(WEDGE_FIXTURE, FileAccess.READ)
	var walk: Dictionary = f.get_var()
	f.close()
	var was := TerraRiverProfile.enabled()
	TerraRiverProfile.set_enabled(true)
	TerraCore.set_held_hold(true)
	for snap in [0, TerraRiverProfile.SNAP_DEFAULT]:
		TerraRiverProfile.set_snap(snap)
		for i in (walk["sends"] as Array).size():
			var d: RefCounted = TerraCore.make_derive_grid(walk["grid"]["size"], walk["grid"]["extent"])
			for p: Dictionary in walk["prims"]:
				d.call("set_prim", p["id"], p["kind"], p["data"])
			var pen: PackedFloat32Array = walk["sends"][i]
			d.call("set_prim", 9999, TerraCore.RIVER_DRAWN, pen)
			d.call("derive_full")
			var line: PackedFloat32Array = d.call("river_course", TerraCore.RIVER_DRAWN, pen)
			var raise := _raise_ahead(d, line, walk["grid"]["extent"])
			var msg := "snap %d send %d: ground raised ahead of the tip (%.2f m)" % [snap, i, raise]
			assert_lt(raise, 0.01, msg)
	TerraCore.set_held_hold(false)
	TerraRiverProfile.set_enabled(was)


## The most the carve (H1 over H0) raises any sample within 8 m of the course's tip that lies more
## than AHEAD_CLEAR_M past it along its last segment.
static func _raise_ahead(d: RefCounted, line: PackedFloat32Array, extent: Variant) -> float:
	var m := line.size()
	var tip := Vector2(line[m - 2], line[m - 1])
	var dir := (tip - Vector2(line[m - 4], line[m - 3])).normalized()
	var h0: PackedFloat32Array = (d.call("array_bytes", "H0") as PackedByteArray).to_float32_array()
	var h1: PackedFloat32Array = (d.call("array_bytes", "H1") as PackedByteArray).to_float32_array()
	var n := int(sqrt(float(h0.size())))
	var ex := float(extent.x) if extent is Vector2 else float(extent)
	var step := ex / float(n - 1)
	var worst := 0.0
	var lo := ((tip + Vector2(-8, -8) + Vector2(ex, ex) * 0.5) / step).floor()
	var hi := ((tip + Vector2(8, 8) + Vector2(ex, ex) * 0.5) / step).ceil()
	for z in range(maxi(0, int(lo.y)), mini(n, int(hi.y) + 1)):
		for x in range(maxi(0, int(lo.x)), mini(n, int(hi.x) + 1)):
			var p := Vector2(-ex * 0.5 + x * step, -ex * 0.5 + z * step)
			if (p - tip).dot(dir) <= AHEAD_CLEAR_M or p.distance_to(tip) > 8.0:
				continue
			worst = maxf(worst, h1[z * n + x] - h0[z * n + x])
	return worst


## The open water edges round the c film's source: wet samples (0.125 m lattice) beside a dry one
## whose ground lies more than 0.3 m under the water. Vector2(count, worst drop).
static func _open_edges(d: RefCounted) -> Vector2:
	const STEP := 0.125
	const NX := 40
	const NZ := 36
	var hs := PackedFloat32Array()
	var ws := PackedFloat32Array()
	for j in NZ:
		for i in NX:
			hs.append(d.call("height_at", -3.5 + i * STEP, -10.5 + j * STEP))
			ws.append(d.call("water_at", -3.5 + i * STEP, -10.5 + j * STEP))
	var count := 0
	var worst := 0.0
	for j in range(1, NZ - 1):
		for i in range(1, NX - 1):
			var o := j * NX + i
			if ws[o] <= hs[o] + 0.01:
				continue
			for nb: int in [o - 1, o + 1, o - NX, o + NX]:
				if ws[nb] <= hs[nb] + 0.01 and ws[o] - hs[nb] > 0.3:
					count += 1
					worst = maxf(worst, ws[o] - hs[nb])
	return Vector2(count, worst)


## The snapped falls of pen points `pen`.
func _falls(pen: PackedFloat32Array) -> Array:
	return (_derive.call("snap_preview", pen, HW) as Dictionary)["falls"]


## The ground before the carve (H0) at map XZ `p`, bilinear on the derive grid.
func _ground(p: Vector2) -> float:
	var bytes: PackedByteArray = _derive.call("array_bytes", "H0")
	var f := bytes.to_float32_array()
	var doc := MapDocument.create_flat(CELLS, "grass", "v", 3)
	var w := 2 * (doc.samples_x() - 1) + 1
	var h := 2 * (doc.samples_z() - 1) + 1
	var ext := doc.extent_m()
	var step := Vector2(ext.x / (w - 1), ext.y / (h - 1))
	var g := ((p + ext * 0.5) / step).clamp(Vector2.ZERO, Vector2(w - 1.001, h - 1.001))
	var i := floori(g.x)
	var j := floori(g.y)
	var a := lerpf(f[j * w + i], f[j * w + i + 1], g.x - i)
	var c := lerpf(f[(j + 1) * w + i], f[(j + 1) * w + i + 1], g.x - i)
	return lerpf(a, c, g.y - j)


## The index of the point of xz pairs `line` nearest `p`.
static func _nearest(line: PackedFloat32Array, p: Vector2) -> int:
	var best := INF
	var at := 0
	for k in line.size() / 2:
		var d := Vector2(line[2 * k], line[2 * k + 1]).distance_squared_to(p)
		if d < best:
			best = d
			at = k
	return at


## Pen points along the polyline through `corners`, 0.5 m apart (xz pairs).
static func _pen(corners: Array) -> PackedFloat32Array:
	var out := PackedFloat32Array([corners[0].x, corners[0].y])
	for k in range(1, corners.size()):
		var a: Vector2 = corners[k - 1]
		var b: Vector2 = corners[k]
		var steps := maxi(1, ceili(a.distance_to(b) / 0.5))
		for i in range(1, steps + 1):
			var p := a.lerp(b, float(i) / steps)
			out.append_array(PackedFloat32Array([p.x, p.y]))
	return out


## The film's Sculpt Tier stroke: radius 3 round [-8,-36] -> [8,-36] -> [8,-29] -> [-8,-29].
static func _sculpt_tier() -> PackedFloat32Array:
	var corners := [Vector2(-8, -36), Vector2(8, -36), Vector2(8, -29), Vector2(-8, -29)]
	var tier := PackedFloat32Array()
	for k in range(1, corners.size()):
		var a: Vector2 = corners[k - 1]
		var b: Vector2 = corners[k]
		tier.append_array(PackedFloat32Array([a.x, a.y, b.x, b.y, 3.0, TIER_Y, 0.0, 1]))
	return tier
