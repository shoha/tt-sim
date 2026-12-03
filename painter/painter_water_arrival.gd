class_name PainterWaterArrival
extends RefCounted

## New water arriving (card terraform-p3-arrival; the owner's choice, phase 3 Q2, 2026-11-29: "Fill
## from upstream"). When a settled landing of the derive brings water where there was none, or
## raises a level, the painted field does not pop to it: each such sample's level rises to its new
## one over RISE_S, starting at a time of its own, from the level it showed before (its old water's)
## or, where the bed was dry, from SINK_M under the bed, so a new sample shows no water at all until
## its rising level passes its bed: the water's edge itself travels across the carved bed with the
## front (round 4; a film over the whole extent at once read as "appears, then deepens"). Along a
## river the start follows the flow coordinate (WaterField.flow_u, per owner): the upstream end of
## the new water first, the rest down from it. Water without a flow coordinate (a pond, a bank's
## spill) fills outward from where it is fed (a river sample of the landing, or water already
## there) or, with neither, as its level rises: its deepest bed first, the front following the bed's
## contours, its deepest half within a frame or two (FILL_FIRST_SHARE). The front crosses a
## landing's new water in
## at most SPREAD_S (a small patch at MIN_SPEED_MPS, so it still reads as flowing in), and no rise
## starts later than MAX_DELAY_S.
##
## Look only: the field, and the water to play on, is final at once. This holds per sample the rise
## still to come when its rise starts (m) and the clock it starts at (PainterWater's one water
## clock, p_clock), sent to the shader as an RGF texture (fld_arr: r the rise, g the start). The
## shader reads it per fragment (the four samples round it, each's rise left on p_clock as left_of()
## gives it, blended bilinearly) and lowers the depth it draws by what is still to come, so the
## shore of the arriving water is drawn per pixel from that depth (EDGE_M under the bed it fades
## in), not where the mesh's triangles meet the ground (round 3's zigzag along every bank). Only
## water that stood there before rises as a surface (the vertex stage lowers a sample whose rise is
## under its depth); new water's surface stands at its level and draws nothing until it comes. A
## held frame eases what it changes (ease_held(), PainterWaterField.held_coherent): a level moves to
## its new one over RISE_S from where it shows, and new water rises with a head start, so a held
## stroke's water never jumps between frames; with the switch off it shows its new level at once
## (hold()), and a rise in flight elsewhere goes on. The buried ring round
## new water carries its wet neighbour's rise, so the blend toward the shore stays under the bed
## until the front reaches it. first_t is when a landing's first new water shows: the stroke's
## preview and the hide of the plants in it wait for it (PainterWaterField.waiting).

## The start of a sample with nothing to rise (its new level at once).
const NONE_T := -1.0e9
## Seconds between taking a landing and its first rise: the worker's update lands within it, so the
## first sample is drawn at its old level before it moves.
const LEAD_S := 0.05
## The longest the front takes across one body of a landing's new water.
const SPREAD_S := 0.6
## How long one sample takes to rise (smoothstep in time).
const RISE_S := 0.3
## No rise starts later than this after the lead (a pond fed late by a long river).
const MAX_DELAY_S := 0.7
## The slowest the front moves: a short reach or a small pond fills at this speed, not in SPREAD_S.
const MIN_SPEED_MPS := 6.0
## How far under its bed a dry sample's new water starts (m): past EDGE_M, so nothing of it is
## drawn before its front.
const SINK_M := 0.05
## The shader's arrival edge (painter_water.gdshader ARR_EDGE_M): water fades in as its rising
## level comes from this far under the bed up to it.
const EDGE_M := 0.03
## A wet sample whose level rises by less than this shows its new level at once.
const RISE_MIN_M := 0.02
## How many even shares of an unfed body's area its fill is timed through (_fill_by_depth).
const FILL_KNOTS := 8
## The share of an unfed body's area, its deepest, whose rise starts at once (card water-data-model
## W1e): from its first frame a new pond shows a pool over half its basin, as main's first landed
## frame did, not a bare carved basin with a sliver of water in its deepest corner (W1d's film: the
## carve now lands with the water, and grown from its deepest sample the pool showed a sliver while
## the preview's 0.2 s dissolve had already bared the sand round it). It fills at FILL_FIRST_PACE of
## the rest's time per share, still deepest first, so the front stays on the bed's contours (all of
## it at once, the edge bent where the rise handed over to the front: 0.0625 m off round).
const FILL_FIRST_SHARE := 0.5
const FILL_FIRST_PACE := 0.2
## How much of a held frame's new water's rise is done in the frame it lands (s of RISE_S's
## smoothstep: a quarter of its depth), so a fresh carve's floor is never shown dry (ease_held).
const HELD_HEAD_S := 0.1

const _PENDING := -2.0
const _UNTIMED := -1.0
## The neighbours' offsets: the first four the sides, all eight with the corners.
const _DX: Array[int] = [1, -1, 0, 0, 1, -1, 1, -1]
const _DZ: Array[int] = [0, 0, 1, -1, 1, 1, -1, -1]

## The sample grid's size (the field's).
var size := Vector2i.ZERO
## Per sample, interleaved: data[2 i] the rise it starts with (m), data[2 i + 1] the clock its rise
## starts at (NONE_T: none). The texture's bytes as they are.
var data := PackedFloat32Array()
## The clock by which every rise has finished (NONE_T: none was started).
var end_t := NONE_T
## The clock the last arrive()'s first new water shows at (half its edge in; NONE_T: it brought no
## new water).
var first_t := NONE_T
## The samples the last arrive() timed (tests, benches).
var count := 0


## A copy that shares nothing writable (the worker's job runs on it).
func clone() -> PainterWaterArrival:
	var c := PainterWaterArrival.new()
	c.size = size
	c.data = data.duplicate()
	c.end_t = end_t
	c.first_t = first_t
	return c


## Whether a rise is still under way at `clock`.
func playing(clock: float) -> bool:
	return end_t > clock


## The rise still to come at `clock` of a sample whose rise of `rise` starts at `start` (smoothstep
## in time; painter_water.gdshader `arr_left`, the same formula).
static func left_of(rise: float, start: float, clock: float) -> float:
	var k := clampf((clock - start) / RISE_S, 0.0, 1.0)
	return rise * (1.0 - k * k * (3.0 - 2.0 * k))


## The rise sample `i` still has to come at `clock` (0: none).
func left(i: int, clock: float) -> float:
	if data.size() < 2 * i + 2:
		return 0.0
	return left_of(data[2 * i], data[2 * i + 1], clock)


## The level sample `i`, whose level is `y`, shows at `clock`.
func shown(i: int, y: float, clock: float) -> float:
	return y - left(i, clock)


## What the shader draws of the arrival at grid point `g` (sample coordinates, between samples
## too) at `clock`: the rise still to come there, the four samples round it blended bilinearly
## (painter_water.gdshader `arr_remaining`).
func left_at(g: Vector2, clock: float) -> float:
	if size.x < 1 or size.y < 1:
		return 0.0
	var b := g.floor()
	var fx := g.x - b.x
	var fz := g.y - b.y
	var x0 := clampi(int(b.x), 0, size.x - 1)
	var z0 := clampi(int(b.y), 0, size.y - 1)
	var x1 := clampi(int(b.x) + 1, 0, size.x - 1)
	var z1 := clampi(int(b.y) + 1, 0, size.y - 1)
	var top := lerpf(left(z0 * size.x + x0, clock), left(z0 * size.x + x1, clock), fx)
	var bottom := lerpf(left(z1 * size.x + x0, clock), left(z1 * size.x + x1, clock), fx)
	return lerpf(top, bottom, fz)


## Whether a sample whose depth over its bed is `depth` (m, the field's) with `left` still to rise
## draws water: its shown depth is past half the shader's edge (painter_water.gdshader `arr_a`).
static func drawn(depth: float, still: float) -> bool:
	return depth - still > -EDGE_M * 0.5


## The clock a new sample of `depth` (m) whose rise of `rise` starts at `start` first draws at
## (drawn(): its shown depth half way through the edge), by inverting the smoothstep in time.
static func onset(depth: float, rise: float, start: float) -> float:
	if rise <= 0.0:
		return start
	var s := clampf(1.0 - (depth + EDGE_M * 0.5) / rise, 0.0, 1.0)
	return start + RISE_S * (0.5 - sin(asin(1.0 - 2.0 * s) / 3.0))


## How many samples hold a start (under way, or done but not yet cleared).
func timed() -> int:
	var n := 0
	for k in range(1, data.size(), 2):
		n += 0 if data[k] == NONE_T else 1
	return n


## The clock sample `i`'s rise starts at (NONE_T: none).
func start_of(i: int) -> float:
	return data[2 * i + 1] if data.size() >= 2 * i + 2 else NONE_T


## The per-sample texture (FORMAT_RGF, the field's grid).
func image() -> Image:
	return Image.create_from_data(size.x, size.y, false, Image.FORMAT_RGF, data.to_byte_array())


## A settled landing (any thread): `f` is the field after its update over `rect` (the samples it
## changed), `old_depth` and `old_ew` its depth and drawn surface before. Times every sample of
## `rect` whose water is new or rose (see the header) from `now`, the water clock when the landing
## was taken; every other sample of `rect` shows its level at once. The field's first fill (no
## water before it: a load) arrives at once. Returns how many samples were timed.
func arrive(
	old_depth: PackedFloat32Array,
	old_ew: PackedFloat32Array,
	f: WaterField,
	rect: Rect2i,
	now: float
) -> int:
	var n := f.size.x * f.size.y
	var first := old_depth.size() != n or old_ew.size() != n
	_fit(f.size)
	count = 0
	var r := rect.intersection(Rect2i(Vector2i.ZERO, f.size))
	if first or not r.has_area():
		return 0
	var nx := f.size.x
	# The field's arrays read in the loops (a property read per sample costs more than the work).
	var ew := f.ew
	var depth := f.depth
	var ground := f.ground
	var flow_u := f.flow_u
	var owner := f.owner
	var no_u := WaterField.NO_FLOW_U * 0.5
	var delay := PackedFloat32Array()
	delay.resize(n)
	delay.fill(_UNTIMED)
	var arriving := PackedInt32Array()
	var flowing := PackedInt32Array()
	for z in range(r.position.y, r.end.y):
		var row := z * nx
		for x in range(r.position.x, r.end.x):
			var i := row + x
			var y: float = ew[i]
			# A sample whose surface did not move keeps a rise under way; one that moved and does not
			# rise shows its level at once.
			if y != old_ew[i]:
				data[2 * i + 1] = NONE_T
			if depth[i] <= 0.0:
				continue
			# Old water rises from its level; a dry bed's new water from under the bed.
			var rise: float
			if old_depth[i] > 0.0:
				rise = y - old_ew[i]
				if rise < RISE_MIN_M:
					continue
			else:
				rise = y - ground[i] + SINK_M
			data[2 * i] = rise
			arriving.append(i)
			if flow_u[i] > no_u:
				flowing.append(i)
				delay[i] = 0.0
			else:
				delay[i] = _PENDING
	if arriving.is_empty():
		return 0
	# Along a river: its new water's upstream end first. Owners run in rows, so the range is kept
	# for the current one and put by only when it changes.
	var umin := {}
	var umax := {}
	var cur := -1
	var lo := INF
	var hi := -INF
	for i in flowing:
		if owner[i] != cur:
			if cur >= 0:
				umin[cur] = lo
				umax[cur] = hi
			cur = owner[i]
			lo = float(umin.get(cur, INF))
			hi = float(umax.get(cur, -INF))
		lo = minf(lo, flow_u[i])
		hi = maxf(hi, flow_u[i])
	if cur >= 0:
		umin[cur] = lo
		umax[cur] = hi
	cur = -1
	var u0 := 0.0
	var per := 0.0
	for i in flowing:
		if owner[i] != cur:
			cur = owner[i]
			u0 = umin[cur]
			per = SPREAD_S / maxf(float(umax[cur]) - u0, SPREAD_S * MIN_SPEED_MPS)
		delay[i] = (flow_u[i] - u0) * per
	if flowing.size() < arriving.size():
		_spread_still(f, old_depth, arriving, delay)
	var last := NONE_T
	var shows := INF
	for i in arriving:
		var t := now + LEAD_S + minf(delay[i], MAX_DELAY_S)
		data[2 * i + 1] = t
		last = maxf(last, t)
		if old_depth[i] <= 0.0:
			shows = minf(shows, onset(depth[i], data[2 * i], t))
	_sink_ring(f, arriving)
	end_t = maxf(end_t, last + RISE_S)
	if shows < INF:
		first_t = shows if first_t <= now else minf(first_t, shows)
	count = arriving.size()
	return count


## A held frame (any thread; `f` after its update over `rect`, `old_ew` its drawn surface before):
## nothing starts, and every sample whose surface it moved shows its level at once; a rise under
## way elsewhere goes on. False when nothing under way was stopped.
func hold(old_ew: PackedFloat32Array, f: WaterField, rect: Rect2i, clock: float) -> bool:
	if not playing(clock) or size != f.size or old_ew.size() != f.size.x * f.size.y:
		return false
	var r := rect.intersection(Rect2i(Vector2i.ZERO, size))
	var any := false
	var ew := f.ew
	for z in range(r.position.y, r.end.y):
		var row := z * size.x
		for x in range(r.position.x, r.end.x):
			var i := row + x
			if data[2 * i + 1] != NONE_T and ew[i] != old_ew[i]:
				data[2 * i + 1] = NONE_T
				any = true
	return any


## A held frame, coherent (card fall-handover-ground round 6; any thread, `f` after its update over
## `rect`, `old_depth` and `old_ew` its depth and drawn surface before): no water pops in. Water
## that stood there rises from the level it shows now (a rise under way taken where it stands) to
## its new one over RISE_S; new water rises from SINK_M under its bed with HELD_HEAD_S of its rise
## already done, so the floor of a carve that lands with it is wet in that frame and the rest fills
## over the next 10 or so. A level that falls, or water that went, shows at once (held_rise). False
## when nothing was timed.
func ease_held(
	old_depth: PackedFloat32Array,
	old_ew: PackedFloat32Array,
	f: WaterField,
	rect: Rect2i,
	clock: float
) -> bool:
	var n := f.size.x * f.size.y
	if old_depth.size() != n or old_ew.size() != n:
		return false
	_fit(f.size)
	var r := rect.intersection(Rect2i(Vector2i.ZERO, size))
	var ew := f.ew
	var depth := f.depth
	var ground := f.ground
	var last := NONE_T
	for z in range(r.position.y, r.end.y):
		var row := z * size.x
		for x in range(r.position.x, r.end.x):
			var i := row + x
			var y: float = ew[i]
			if y == old_ew[i]:
				continue
			var from := ground[i] - SINK_M
			var start := clock - HELD_HEAD_S
			if old_depth[i] > 0.0:
				from = old_ew[i] - left(i, clock)
				start = clock
			var rise := held_rise(depth[i], y, from)
			data[2 * i] = rise
			data[2 * i + 1] = start if rise != 0.0 else NONE_T
			if rise != 0.0:
				last = maxf(last, start)
	if last == NONE_T:
		return false
	end_t = maxf(end_t, last + RISE_S)
	return true


## The rise a held frame times for a sample of `depth` (m) whose new level `y` it shows from `from`
## (pure; ease_held): none where it holds no water now, the rise is under RISE_MIN_M, or the level
## falls (a fall shows at once: eased down, the surface stood over the carve as a curtain of water
## where its neighbours had gone, round 6's film).
static func held_rise(depth: float, y: float, from: float) -> float:
	if depth <= 0.0 or y - from < RISE_MIN_M:
		return 0.0
	return y - from


func _fit(grid: Vector2i) -> void:
	if size == grid and data.size() == grid.x * grid.y * 2:
		return
	size = grid
	data.resize(grid.x * grid.y * 2)
	data.fill(NONE_T)
	for k in range(0, data.size(), 2):
		data[k] = 0.0
	end_t = NONE_T
	first_t = NONE_T


## The delays of the arriving samples without a flow coordinate (`delay` _PENDING): outward from
## where each is fed, by the distance in metres to the nearest sample it is fed at, the farthest
## taking SPREAD_S (at least MIN_SPEED_MPS). A body fed by nothing fills by depth (_fill_by_depth).
## The distance is straight-line to that source, carried through the body: a count of grid steps
## (the rings of a breadth-first walk) draws its front as a diamond, whose straight sides the
## 45-degree camera shows as a rectangle growing in the pond (card terraform-p3-arrival part 3).
@warning_ignore("integer_division")
func _spread_still(
	f: WaterField, old_depth: PackedFloat32Array, arriving: PackedInt32Array, delay: PackedFloat32Array
) -> void:
	var nx := f.size.x
	var nz := f.size.y
	var depth := f.depth
	# Per sample: the time its source starts from, its source (-1: not reached) and the distance to
	# it in metres.
	var base := PackedFloat32Array()
	base.resize(nx * nz)
	base.fill(0.0)
	var src := PackedInt32Array()
	src.resize(nx * nz)
	src.fill(-1)
	var dist := PackedFloat32Array()
	dist.resize(nx * nz)
	dist.fill(INF)
	var front := PackedInt32Array()
	for i in arriving:
		if delay[i] != _PENDING:
			continue
		var x := i % nx
		var z := i / nx
		var fed := INF
		for k in 4:
			var xx: int = x + _DX[k]
			var zz: int = z + _DZ[k]
			if xx < 0 or zz < 0 or xx >= nx or zz >= nz:
				continue
			var j := zz * nx + xx
			if delay[j] >= 0.0:
				fed = minf(fed, delay[j])
			elif delay[j] == _UNTIMED and old_depth[j] > 0.0 and depth[j] > 0.0:
				fed = 0.0
		if fed < INF:
			base[i] = fed
			src[i] = i
			dist[i] = 0.0
			front.append(i)
	var reached := _reach(f, front, delay, base, src, dist)
	var most := 0.0
	for i in reached:
		most = maxf(most, dist[i])
	var per := SPREAD_S / maxf(most, SPREAD_S * MIN_SPEED_MPS)
	for i in reached:
		delay[i] = base[i] + dist[i] * per
	for i in arriving:
		if delay[i] != _PENDING or src[i] >= 0:
			continue
		src[i] = i
		_fill_by_depth(f, _body(f.size, i, delay, src), delay)


## The delays of a body of new water fed by nothing (`body`, its samples): it fills as its level
## rises, the deepest sample first and each when about the share of the body deeper than it has
## filled, so the front follows the bed's contours and the pool's area grows evenly (card
## arrival-preview: timed by the distance from its lowest sample, a pond's first pool was a regular
## ellipse cutting across the basin; timed by its depth's share of the deepest, a flat-bottomed
## basin showed half its pool in two frames and then stalled). The share is the body's depths at
## FILL_KNOTS even shares, joined by straight lines in depth: a smooth function of the depth, so
## the drawn edge stays on a contour (each sample's own rank is a staircase whose uneven steps,
## the grid's samples per ring, bent a round pond's edge by 0.09 m; knots at single ranks, by
## 0.06 m). The deepest FILL_FIRST_SHARE of it starts within FILL_FIRST_PACE of its share of
## SPREAD_S and the rest at the full pace by area, the shallowest 0.6 of SPREAD_S after the
## deepest, sooner in a body narrower than MIN_SPEED_MPS covers in SPREAD_S.
func _fill_by_depth(f: WaterField, body: PackedInt32Array, delay: PackedFloat32Array) -> void:
	var depth := f.depth
	var n := body.size()
	var across := 0.5 * sqrt(float(n)) * f.step.x
	var span := SPREAD_S * minf(1.0, across / (SPREAD_S * MIN_SPEED_MPS))
	var bands := mini(FILL_KNOTS, n - 1)
	if bands < 1:
		for j in body:
			delay[j] = 0.0
		return
	var sorted := PackedFloat32Array()
	sorted.resize(n)
	for k in n:
		sorted[k] = depth[body[k]]
	sorted.sort()
	# knots[k]: the depth with k / bands of the body deeper than it (knots[0] the deepest, the
	# last the shallowest), each inner one the mean over the band of ranks round it, so the rings of
	# equal depth a grid holds (uneven in count) do not jitter it.
	var knots := PackedFloat32Array()
	knots.resize(bands + 1)
	knots[0] = sorted[n - 1]
	knots[bands] = sorted[0]
	var half := 0.5 * (n - 1) / bands
	for k in range(1, bands):
		var centre := float(k) * (n - 1) / bands
		var lo := maxi(0, roundi(centre - half))
		var hi := mini(n - 1, roundi(centre + half))
		var sum := 0.0
		for r in range(lo, hi + 1):
			sum += sorted[n - 1 - r]
		knots[k] = sum / (hi - lo + 1)
	for j in body:
		var d := depth[j]
		var k := 0
		while k < bands - 1 and knots[k + 1] > d:
			k += 1
		var width := knots[k] - knots[k + 1]
		var within := clampf((knots[k] - d) / width, 0.0, 1.0) if width > 0.0 else 0.0
		var share := (k + within) / bands
		delay[j] = span * (
			minf(share, FILL_FIRST_SHARE) * FILL_FIRST_PACE + maxf(share - FILL_FIRST_SHARE, 0.0)
		)


## Every pending sample joined to `start` (its `src` already set) through its sides; each gets a
## `src` of its own so far (a mark only).
@warning_ignore("integer_division")
func _body(
	grid: Vector2i, start: int, delay: PackedFloat32Array, src: PackedInt32Array
) -> PackedInt32Array:
	var nx := grid.x
	var nz := grid.y
	var out := PackedInt32Array([start])
	var head := 0
	while head < out.size():
		var i := out[head]
		head += 1
		var x := i % nx
		var z := i / nx
		for k in 4:
			var xx: int = x + _DX[k]
			var zz: int = z + _DZ[k]
			if xx < 0 or zz < 0 or xx >= nx or zz >= nz:
				continue
			var j := zz * nx + xx
			if delay[j] != _PENDING or src[j] >= 0:
				continue
			src[j] = j
			out.append(j)
	return out


## From `front` (each its own source, `dist` 0) through the pending samples, by all eight
## neighbours in breadth-first order: a sample takes the source of the neighbour that puts it
## nearest (straight-line metres to that source) and that source's base, and passes it on, so a
## lone source fills in circles and several in the shape of the nearest one. Returns every sample
## reached, `front` first.
@warning_ignore("integer_division")
func _reach(
	f: WaterField,
	front: PackedInt32Array,
	delay: PackedFloat32Array,
	base: PackedFloat32Array,
	src: PackedInt32Array,
	dist: PackedFloat32Array
) -> PackedInt32Array:
	var nx := f.size.x
	var nz := f.size.y
	var sx_m := f.step.x
	var sz_m := f.step.y
	var out := front.duplicate()
	var head := 0
	while head < out.size():
		var i := out[head]
		head += 1
		var s := src[i]
		var s_x := s % nx
		var s_z := s / nx
		var x := i % nx
		var z := i / nx
		for k in 8:
			var xx: int = x + _DX[k]
			var zz: int = z + _DZ[k]
			if xx < 0 or zz < 0 or xx >= nx or zz >= nz:
				continue
			var j := zz * nx + xx
			if delay[j] != _PENDING:
				continue
			var dx := (xx - s_x) * sx_m
			var dz := (zz - s_z) * sz_m
			var d := sqrt(dx * dx + dz * dz)
			if d >= dist[j]:
				continue
			var fresh := src[j] < 0
			src[j] = s
			dist[j] = d
			base[j] = base[i]
			if fresh:
				out.append(j)
	return out


## The buried samples round the arriving ones (the mesh's ring: no depth, a surface height) carry
## the largest rise and the latest start of their wet neighbours, so the shader's blend toward the
## shore holds the water under the bed until the front has reached every neighbour (a ring left at
## no rise would draw a sliver of the shore before its water).
@warning_ignore("integer_division")
func _sink_ring(f: WaterField, arriving: PackedInt32Array) -> void:
	var nx := f.size.x
	var nz := f.size.y
	var depth := f.depth
	var w := f.w
	var seen := PackedByteArray()
	seen.resize(nx * nz)
	seen.fill(0)
	for i in arriving:
		var rise: float = data[2 * i]
		if rise <= 0.0:
			continue
		var t := data[2 * i + 1]
		var x := i % nx
		var z := i / nx
		for k in 8:
			var xx: int = x + _DX[k]
			var zz: int = z + _DZ[k]
			if xx < 0 or zz < 0 or xx >= nx or zz >= nz:
				continue
			var j := zz * nx + xx
			if depth[j] > 0.0 or w[j] == WaterGeometry.DRY:
				continue
			if seen[j] != 0:
				data[2 * j] = maxf(data[2 * j], rise)
				data[2 * j + 1] = maxf(data[2 * j + 1], t)
			else:
				seen[j] = 1
				data[2 * j] = rise
				data[2 * j + 1] = t
