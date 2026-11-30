class_name PainterWaterArrival
extends RefCounted

## New water arriving (card terraform-p3-arrival; the owner's choice, phase 3 Q2, 2026-11-29: "Fill
## from upstream"). When a settled landing of the derive brings water where there was none, or
## raises a level, the painted field's surface does not pop to its new height: each such sample
## rises from the level it showed before (its old water's, or a thin film on the bed where it was
## dry, so the carved bed reads wet from the first frame it is drawn) to its new level over RISE_S,
## starting at a time of its own. Along a river the start follows the flow coordinate
## (WaterField.flow_u, per owner): the upstream end of the new water first, the rest down from it.
## Water without a flow coordinate (a pond, a bank's spill) fills outward from where it is fed (a
## river sample of the landing, or water already there) or, with neither, from its lowest bed
## sample. The front crosses a landing's new water in at most SPREAD_S (a small patch at
## MIN_SPEED_MPS, so it still reads as flowing in), and no rise starts later than MAX_DELAY_S.
##
## Look only: the field, and the water to play on, is final at once. This holds per sample the
## level to rise from and the clock its rise starts at (PainterWater's one water clock, p_clock),
## sent to the shader as an RGF texture (fld_arr: r the level, g the start) that its vertex stage
## fetches and blends on p_clock (height() is the same formula), lowering the depth the fragment
## reads by what is still to come. A held frame never starts an arrival: what it changes shows its
## new level at once (hold()), so the water follows the hand as before, and a rise in flight
## elsewhere goes on. The buried ring round new water sinks with its wet neighbour, so the mesh's
## edge stays under the ground while the surface rises.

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
## The film a dry bed shows before its water arrives (the shader reads it as a shallow wash).
const FILM_M := 0.02
## A wet sample whose level rises by less than this shows its new level at once.
const RISE_MIN_M := 0.02

const _PENDING := -2.0
const _UNTIMED := -1.0
## The neighbours' offsets: the first four the sides, all eight with the corners.
const _DX: Array[int] = [1, -1, 0, 0, 1, -1, 1, -1]
const _DZ: Array[int] = [0, 0, 1, -1, 1, 1, -1, -1]

## The sample grid's size (the field's).
var size := Vector2i.ZERO
## Per sample, interleaved: data[2 i] the level it rises from, data[2 i + 1] the clock its rise
## starts at (NONE_T: none). The texture's bytes as they are.
var data := PackedFloat32Array()
## The clock by which every rise has finished (NONE_T: none was started).
var end_t := NONE_T
## The samples the last arrive() timed (tests, benches).
var count := 0


## A copy that shares nothing writable (the worker's job runs on it).
func clone() -> PainterWaterArrival:
	var c := PainterWaterArrival.new()
	c.size = size
	c.data = data.duplicate()
	c.end_t = end_t
	return c


## Whether a rise is still under way at `clock`.
func playing(clock: float) -> bool:
	return end_t > clock


## The height a sample shows at `clock`: from `from` (never above `y`) to its level `y`, its rise
## starting at `start` (the shader's vertex stage, painter_water.gdshader `arrival`).
static func height(from: float, start: float, y: float, clock: float) -> float:
	var k := clampf((clock - start) / RISE_S, 0.0, 1.0)
	if k >= 1.0:
		return y
	k = k * k * (3.0 - 2.0 * k)
	return lerpf(minf(from, y), y, k)


## The height sample `i`, whose level is `y`, shows at `clock`.
func shown(i: int, y: float, clock: float) -> float:
	if data.size() < 2 * i + 2:
		return y
	return height(data[2 * i], data[2 * i + 1], y, clock)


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
			var was: float
			if old_depth[i] > 0.0:
				was = old_ew[i]
				if y - was < RISE_MIN_M:
					continue
			else:
				was = minf(ground[i] + FILM_M, y)
			data[2 * i] = was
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
	for i in arriving:
		var t := now + LEAD_S + minf(delay[i], MAX_DELAY_S)
		data[2 * i + 1] = t
		last = maxf(last, t)
	_sink_ring(f, arriving)
	end_t = maxf(end_t, last + RISE_S)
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


func _fit(grid: Vector2i) -> void:
	if size == grid and data.size() == grid.x * grid.y * 2:
		return
	size = grid
	data.resize(grid.x * grid.y * 2)
	data.fill(NONE_T)
	end_t = NONE_T


## The delays of the arriving samples without a flow coordinate (`delay` _PENDING): outward from
## where each is fed, by the distance in metres to the nearest sample it is fed at, the farthest
## taking SPREAD_S (at least MIN_SPEED_MPS). A body fed by nothing fills from its lowest bed sample.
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
	var ground := f.ground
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
	for i in arriving:
		if delay[i] != _PENDING or src[i] >= 0:
			continue
		# A body fed by nothing: its lowest bed sample first.
		src[i] = i
		var body := _body(f.size, i, delay, src)
		var low := i
		for j in body:
			if ground[j] < ground[low]:
				low = j
		for j in body:
			src[j] = -1
		base[low] = 0.0
		src[low] = low
		dist[low] = 0.0
		reached.append_array(_reach(f, PackedInt32Array([low]), delay, base, src, dist))
	var most := 0.0
	for i in reached:
		most = maxf(most, dist[i])
	var per := SPREAD_S / maxf(most, SPREAD_S * MIN_SPEED_MPS)
	for i in reached:
		delay[i] = base[i] + dist[i] * per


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


## The buried samples round the arriving ones (the mesh's ring: no depth, a surface height) sink
## with their wet neighbour, by its rise and from its start, so the ring stays under the risen
## surface's edge.
@warning_ignore("integer_division")
func _sink_ring(f: WaterField, arriving: PackedInt32Array) -> void:
	var nx := f.size.x
	var nz := f.size.y
	var ew := f.ew
	var depth := f.depth
	var w := f.w
	var seen := PackedByteArray()
	seen.resize(nx * nz)
	seen.fill(0)
	for i in arriving:
		var rise: float = ew[i] - minf(data[2 * i], ew[i])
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
			var from: float = ew[j] - rise
			if seen[j] != 0:
				data[2 * j] = minf(data[2 * j], from)
				data[2 * j + 1] = minf(data[2 * j + 1], t)
			else:
				seen[j] = 1
				data[2 * j] = from
				data[2 * j + 1] = t
