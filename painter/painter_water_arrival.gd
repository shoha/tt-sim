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
## held frame never starts an arrival: what it changes shows its new level at once (hold()), so the
## water follows the hand as before, and a rise in flight elsewhere goes on. The buried ring round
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

## A held rise eases over this last part of RISE_S (a drop over all of it): growth answers sooner.
const HELD_GROW_S := 0.2
## A held move smaller than this (m) shows at once.
const HELD_MIN_M := 0.005

const _PENDING := -2.0
const _UNTIMED := -1.0
## The neighbours' offsets: the first four the sides, all eight with the corners.
const _DX: Array[int] = [1, -1, 0, 0, 1, -1, 1, -1]
const _DZ: Array[int] = [0, 0, 1, -1, 1, 1, -1, -1]

## A ghost's depth in the drawn field (patch()): over 0, so the mesh keeps its cells; its drawn
## surface stands under the bed (SINK_M), so the depth the shader reads is under 0.
const GHOST_DEPTH := 1.0e-4

## True: a held frame eases the levels it moves (hold(), the game); false: it shows them at once
## (the film's A/B switch, set before a stroke).
static var held_ease := true
## True: hold() prints what each held landing dried and how far the water still wet moved (films).
static var trace := false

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
## Water going out (card fall-recede): per sample that went dry while easing was on, the level its
## drawn surface sinks to (SINK_M under its bed). Its drop is an arrival entry like a held one, from
## the level it showed to that one, and patch() keeps it in the drawn field until the drop is done,
## so receding water sinks into the bed over RISE_S instead of leaving the mesh at once.
var ghosts := {}
## The samples prune() let go, as a grid rect (their tiles are rebuilt without them).
var pruned := Rect2i()


## A copy that shares nothing writable (the worker's job runs on it).
func clone() -> PainterWaterArrival:
	var c := PainterWaterArrival.new()
	c.size = size
	c.data = data.duplicate()
	c.end_t = end_t
	c.first_t = first_t
	c.ghosts = ghosts.duplicate()
	return c


## Lets go of every ghost whose drop has finished by `clock` (or was cleared); `pruned` is their
## rect, grown by one for the ring patch() drew round them.
@warning_ignore("integer_division")
func prune(clock: float) -> void:
	pruned = Rect2i()
	for i: int in ghosts.keys():
		var start := start_of(i)
		if start != NONE_T and start + RISE_S > clock:
			continue
		ghosts.erase(i)
		var cell := Rect2i(i % size.x - 1, i / size.x - 1, 3, 3)
		pruned = cell if not pruned.has_area() else pruned.merge(cell)


## The rect whose tiles a landing that changed `changed` rebuilds: one sample wider while ghosts
## are drawn (patch()'s ring reaches past them), with the tiles of the ghosts prune() let go (so
## they are rebuilt without them), inside the grid.
func reach(changed: Rect2i) -> Rect2i:
	var r := changed.grow(1) if not ghosts.is_empty() else changed
	if pruned.has_area():
		r = r.merge(pruned)
	return r.intersection(Rect2i(Vector2i.ZERO, size)) if size != Vector2i.ZERO else changed


## Puts the ghosts into `f` (the worker's clone of the field, just before its meshes and textures
## are built): each ghost is wet by GHOST_DEPTH with its surface at its sink level, and each dry
## neighbour without a surface gets one SINK_M under its own bed, so the mesh draws the ghost's
## cells. Returns what it overwrote, for restore().
@warning_ignore("integer_division")
func patch(f: WaterField) -> Dictionary:
	var saved := {}
	if ghosts.is_empty() or f.size != size:
		return saved
	var nx := size.x
	var nz := size.y
	for i: int in ghosts:
		saved[i] = Vector3(f.depth[i], f.ew[i], f.w[i])
		var y: float = ghosts[i]
		f.depth[i] = maxf(f.depth[i], GHOST_DEPTH)
		f.ew[i] = y
		f.w[i] = y
	for i: int in ghosts:
		var x := i % nx
		var z := i / nx
		for k in 8:
			var xx: int = x + _DX[k]
			var zz: int = z + _DZ[k]
			if xx < 0 or zz < 0 or xx >= nx or zz >= nz:
				continue
			var j := zz * nx + xx
			if saved.has(j) or f.w[j] != WaterGeometry.DRY:
				continue
			saved[j] = Vector3(f.depth[j], f.ew[j], f.w[j])
			var y: float = f.ground[j] - SINK_M
			f.ew[j] = y
			f.w[j] = y
	return saved


## Puts back what patch() overwrote, so the field is the derive's again.
static func restore(f: WaterField, saved: Dictionary) -> void:
	for i: int in saved:
		var v: Vector3 = saved[i]
		f.depth[i] = v.x
		f.ew[i] = v.y
		f.w[i] = v.z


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
	prune(now)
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
			# A ghost (water sinking out, card fall-recede) sinks on while dry, and where water comes
			# back eases on from the level it shows; water going out sinks as a held frame's does.
			if ghosts.has(i):
				if depth[i] <= 0.0:
					continue
				var from := float(ghosts[i]) - left(i, now)
				ghosts.erase(i)
				_ease_to(i, y - from, now + LEAD_S)
				continue
			if held_ease and depth[i] <= 0.0 and old_depth[i] > 0.0:
				_sink(i, old_ew[i] - left(i, now), ground[i], now + LEAD_S)
				continue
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


## A history step's landing (any thread; card river-gesture: an undo or a redo): every sample of
## `rect` (grown by one for the buried ring) shows its level at once, a rise or a sink under way
## there included, and the ghosts there go. The fill from upstream belongs to drawing a river; a
## redo that replayed it showed the bare carved channel for half a second before the water. True
## when the texture changed.
@warning_ignore("integer_division")
func at_once(grid: Vector2i, rect: Rect2i) -> bool:
	_fit(grid)
	var r := rect.grow(1).intersection(Rect2i(Vector2i.ZERO, size))
	var any := false
	for i: int in ghosts.keys():
		if r.has_point(Vector2i(i % size.x, i / size.x)):
			ghosts.erase(i)
			var cell := Rect2i(i % size.x - 1, i / size.x - 1, 3, 3)
			pruned = cell if not pruned.has_area() else pruned.merge(cell)
	for z in range(r.position.y, r.end.y):
		var row := z * size.x
		for x in range(r.position.x, r.end.x):
			var k := 2 * (row + x) + 1
			if data[k] != NONE_T:
				data[k] = NONE_T
				any = true
	if any:
		first_t = NONE_T
	return any


## A held frame (any thread; `f` after its update over `rect`, `old_depth` and `old_ew` its depth
## and drawn surface before). With `held_ease` (card fall-ease2: the owner's board 190 note, the
## foot of a held fall grew and shrank in cycles) each moved sample that was wet and still is
## eases from the level it shows now to its new one (_ease_held); without it, or for new water,
## every moved sample shows its level at once. A rise under way elsewhere goes on. False when the
## texture did not change.
func hold(
	old_depth: PackedFloat32Array,
	old_ew: PackedFloat32Array,
	f: WaterField,
	rect: Rect2i,
	clock: float
) -> bool:
	var n := f.size.x * f.size.y
	if old_ew.size() != n or old_depth.size() != n:
		return false
	if held_ease:
		_fit(f.size)
		return _ease_held(old_depth, old_ew, f, rect, clock)
	if not playing(clock) or size != f.size:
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


## The held easing (see hold()): per moved sample of `rect` wet before and after, the gap between
## the level it shows at `clock` (its old level less what of an easing is still to come) and its
## new level. A rise eases over the last HELD_GROW_S of the smoothstep (it starts part way in, so
## it answers at once), a drop over the whole RISE_S; a gap under HELD_MIN_M shows at once. The
## next landing eases on from wherever this one has got to, and a settled one (arrive()) ends it,
## so nothing is left offset. A sample that goes dry leaves the mesh and still shows at once.
func _ease_held(
	old_depth: PackedFloat32Array,
	old_ew: PackedFloat32Array,
	f: WaterField,
	rect: Rect2i,
	clock: float
) -> bool:
	var r := rect.intersection(Rect2i(Vector2i.ZERO, size))
	var had := ghosts.size()
	prune(clock)
	var any := ghosts.size() != had
	var ew := f.ew
	var depth := f.depth
	var steep := f.steep
	# Card river-drape2: each ease starts at `clock`, where its gap was measured, so the level shown
	# is continuous from one held landing to the next. From clock + LEAD_S a rise (started part way
	# in) showed 1.25 times its gap under the level at `clock`, and with a landing every frame that
	# offset compounded: a forming curtain sank under its bed for half a second (river-drape's lost
	# curtain); a drop held its old level until LEAD_S, so a drop moved again every frame never began.
	var t := clock
	var dried := 0
	var dried_m := 0.0
	var wet_n := 0
	var wet_m := 0.0
	for z in range(r.position.y, r.end.y):
		var row := z * size.x
		# Card river-speed: a row whose surface and depth did not move holds no sample to ease (the
		# loop below skips each of them), found by two native compares instead of a GDScript pass.
		var a := row + r.position.x
		var b := row + r.end.x
		if ew.slice(a, b) == old_ew.slice(a, b) and depth.slice(a, b) == old_depth.slice(a, b):
			continue
		for x in range(r.position.x, r.end.x):
			var i := row + x
			var y: float = ew[i]
			var wet := depth[i] > 0.0
			var was := old_depth[i] > 0.0
			if y == old_ew[i] and wet == was:
				continue
			# Card river-drape2: a fall's curtain (any curtain share of its surface) follows the hand
			# at once. Eased, the curtain moved every send while it formed, each send restarted its
			# ease, and the pool-level sheet it replaced hung over the face for 0.3 to 0.4 s.
			if wet and steep.size() == ew.size() and steep[i] > 0.0:
				ghosts.erase(i)
				if data[2 * i + 1] != NONE_T:
					data[2 * i + 1] = NONE_T
					any = true
				continue
			if ghosts.has(i):
				if not wet:
					continue
				# Water back where a ghost was sinking: on from the level the ghost shows.
				var from := float(ghosts[i]) - left(i, clock)
				ghosts.erase(i)
				any = _ease_to(i, y - from, t) or any
				continue
			# Water going out sinks into its bed from the level it shows (card fall-recede).
			if was and not wet:
				var shown := old_ew[i] - left(i, clock)
				dried += 1
				dried_m += shown - f.ground[i]
				any = _sink(i, shown, f.ground[i], t) or any
				continue
			# New water (a dry bed's) shows at once: eased up from under the bed, a forming fall's
			# curtain restarted with every send and stayed hidden for 0.4 s (round 1 of fall-ease2).
			if not wet or not was:
				if data[2 * i + 1] != NONE_T:
					data[2 * i + 1] = NONE_T
					any = true
				continue
			wet_n += 1
			wet_m += y - old_ew[i]
			any = _ease_to(i, y - (old_ew[i] - left(i, clock)), t) or any
	if trace:
		print(
			(
				"recede t %.2f dried %d (mean depth %.3f) wet moved %d (mean %+.4f) ghosts %d"
				% [clock, dried, dried_m / maxi(dried, 1), wet_n, wet_m / maxi(wet_n, 1), ghosts.size()]
			)
		)
	return any


## Eases sample `i` by `gap` (its new level less the level it shows) from `t`: a rise over the last
## HELD_GROW_S of the smoothstep, a drop over all of RISE_S, a gap under HELD_MIN_M at once.
## Whether its entry changed.
func _ease_to(i: int, gap: float, t: float) -> bool:
	if absf(gap) < HELD_MIN_M:
		if data[2 * i + 1] == NONE_T:
			return false
		data[2 * i + 1] = NONE_T
		return true
	if gap > 0.0:
		var skip := RISE_S - HELD_GROW_S
		var k := skip / RISE_S
		data[2 * i] = gap / (1.0 - k * k * (3.0 - 2.0 * k))
		data[2 * i + 1] = t - skip
		end_t = maxf(end_t, t + HELD_GROW_S)
	else:
		data[2 * i] = gap
		data[2 * i + 1] = t
		end_t = maxf(end_t, t + RISE_S)
	return true


## Sample `i`, gone dry while showing water at `shown` over its bed at `ground`, becomes a ghost:
## its drawn surface drops from there to SINK_M under the bed over RISE_S from `t`. One that showed
## no water over its bed goes at once. Whether its entry changed.
func _sink(i: int, shown: float, ground: float, t: float) -> bool:
	var to := ground - SINK_M
	if shown - ground <= 0.0:
		if data[2 * i + 1] == NONE_T:
			return false
		data[2 * i + 1] = NONE_T
		return true
	ghosts[i] = to
	data[2 * i] = to - shown
	data[2 * i + 1] = t
	end_t = maxf(end_t, t + RISE_S)
	return true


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
	ghosts.clear()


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
