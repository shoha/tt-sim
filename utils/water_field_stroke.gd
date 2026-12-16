class_name WaterFieldStroke
extends RefCounted

## One river stroke's share of the water field (WaterField): the 1D tables along its arc, the
## runs of undermined stations the water bridges or films, and the events a map validation can
## read. Pure and static: nothing here touches a grid.

## A reach standing more than this over the lowest level upstream of it is a climb (climbs()): the
## terrain core's level dead band (half the 0.5 m a flat reach may span), so a level kink under it
## is not reported.
const CLIMB_BAND_M := 0.25
## The 1D tables per stroke are sampled this finely along the arc.
const TABLE_STEP := 0.05
## The stations of RiverProfile.stations() are this far apart.
const STATION_STEP := 0.25
## Riffle white: the level's slope (m per m) where it begins and is full, how far it carries,
## and its strength.
const RIFFLE_SLOPE := Vector2(0.05, 0.3)
const RIFFLE_CARRY_M := 1.4
const RIFFLE_WHITE := 0.6
## Fall white (card painter-water-lip): how far above the lip the brink line starts and how white it
## is (a thin soft line at the edge: the water above it is still glass), the white the face's top
## holds (a few bright columns) and the share of the face over which it builds to the full white of
## the face's lower part, and the foot foam's decay length (base plus per meter of drop).
const BRINK_M := 0.5
const BRINK_PEAK := 0.4
const FACE_TOP := 0.3
const FACE_RAMP := 0.65
const FOOT_DECAY_M := 0.4
const FOOT_DECAY_PER_DROP := 0.2
## Chute white (card terraform-p2-chutes): a chute (RiverProfile.chute_runs, the terraforming
## core's ramp of fast water) is livelier than a riffle. Along its run the energy is a few bold soft
## lumps (smooth value noise of the arc, CHUTE_LUMP_M a lump, sharpened) between CHUTE_WHITE_LO and
## CHUTE_WHITE_HI, easing in over CHUTE_IN_M from the shared point and carried past the ramp's end
## over CHUTE_CARRY_M: broken white standing in the rapid, not an even sheet or stripes. The
## level's own slope gave it about RIFFLE_WHITE everywhere, which read calm (spike
## terraform-low-falls-probe). Each chute draws its own lump length (CHUTE_LUMP_M times
## CHUTE_LUMP_VARY) and peak (CHUTE_WHITE_HI times CHUTE_PEAK_VARY) from a hash of the stroke and
## its index, so chutes back to back do not repeat. Round 2 lowered the peak from 1.0 and the carry
## from 2 m: at full white the lumps merged into one opaque oval running into the join.
const CHUTE_LUMP_M := 1.1
const CHUTE_LUMP_VARY := Vector2(0.75, 1.3)
## The lumps' soft edge: the noise is eased from x to y (round 1's 0.3..0.7 put most of each lump
## at its peak, so the lumps read as solid sheets).
const CHUTE_LUMP_EDGE := Vector2(0.25, 0.9)
const CHUTE_WHITE_LO := 0.3
const CHUTE_WHITE_HI := 0.8
const CHUTE_PEAK_VARY := Vector2(0.8, 1.0)
const CHUTE_IN_M := 0.5
const CHUTE_CARRY_M := 1.0
## The lip speed of a fall's water (WaterFallMesh.V0_BASE plus V0_PER_SPEED times the upper
## reach's speed) sets where the white of the face ends and the foot foam begins (the distance
## it would travel in the fall's time): the field keeps that split, though no arc is drawn.
const G := 9.81
## Undermined water: a run of undermined stations no longer than BRIDGE_M between held ones is a
## dip the water bridges at its level; any other run is a film (a map error to validate).
const BRIDGE_M := 2.1
## The foot coordinate (see table()): how far either side of a fall's foot it is written, and the
## value outside it.
const FOOT_RANGE_M := 4.0
const NO_FOOT := 99.0
## The drop (m) whose fall the shader's foot rules are written for, and the least a low fall's
## coordinate is divided by (the rules' lengths shrink to this share of themselves).
const FOOT_DROP_REF := 3.0
const FOOT_SCALE_MIN := 0.45
## Two neighboring samples whose foot coordinates have opposite signs and stand further apart
## than this are on a seam (foot_seams()). Across a foot itself the coordinate passes through 0
## in steps of at most a sample's diagonal over FOOT_SCALE_MIN (0.8) plus a table entry (0.55).
const FOOT_SEAM_JUMP := 2.0


## The stroke's level, white-water `energy` and brink-and-face `core` white every TABLE_STEP
## along its arc: {"level", "energy", "core"} (PackedFloat32Array each). The level is the
## profile's bank level (flat over a reach, eased over a riffle, stepping down a fall's face with
## the carve); the energy is the fall's foot foam, the riffle white carried downstream and the
## chutes' lumps (_chute_white()), the core the brink and the face.
static func table(profile: RiverProfile, chain: Array[WaterBody]) -> Dictionary:
	var count := int(ceil(profile.total / TABLE_STEP)) + 1
	var lev := PackedFloat32Array()
	var en := PackedFloat32Array()
	var core := PackedFloat32Array()
	lev.resize(count)
	en.resize(count)
	core.resize(count)
	for t in count:
		lev[t] = profile.level_at(t * TABLE_STEP)
	for fall in profile.falls:
		var lip := float(fall.lip)
		var drop := float(fall.drop)
		var upper_body := chain[clampi(int(fall.step), 0, chain.size() - 1)]
		var v0 := WaterFallMesh.V0_BASE + WaterFallMesh.V0_PER_SPEED * upper_body.speed
		var land := v0 * sqrt(2.0 * drop / G)
		var decay := FOOT_DECAY_M + FOOT_DECAY_PER_DROP * drop
		var strength := clampf(drop / 1.0, 0.6, 1.0)
		var face_m := maxf(float(fall.foot) - lip, 0.5)
		for t in count:
			var x := t * TABLE_STEP - lip
			if x <= 0.0:
				core[t] = maxf(core[t], smoothstep(-BRINK_M, 0.0, x) * BRINK_PEAK * strength)
			elif x <= land:
				# The face's white builds from a few columns at the lip to the full sheet low down.
				var build := smoothstep(0.0, FACE_RAMP * face_m, x)
				core[t] = maxf(core[t], strength * lerpf(FACE_TOP, 1.0, build))
			else:
				en[t] = maxf(en[t], exp(-(x - land) / decay) * strength)
	# The foot coordinate: the signed arc distance to the nearest fall's foot (the face's end, where
	# the surface reaches the lower level), negative on the face, positive in the plunge pool;
	# NO_FOOT beyond FOOT_RANGE_M. One smooth function of the arc, so the shader's face and pool
	# rules can meet on it (card painter-water-foot-spike).
	var foot := PackedFloat32Array()
	foot.resize(count)
	foot.fill(NO_FOOT)
	for fall in profile.falls:
		var foot_s := float(fall.foot)
		# The coordinate is stretched by the fall's own height (card painter-water-foot3): the shader's
		# rules (the white floor above the foot, the tongues and the veil below it) are fixed lengths in
		# the coordinate, so a low fall's get shorter in meters and a pool of calm blue shows at its foot
		# at every size, where a tall fall keeps the full rules.
		var k := clampf(float(fall.drop) / FOOT_DROP_REF, FOOT_SCALE_MIN, 1.0)
		for t in count:
			var real := t * TABLE_STEP - foot_s
			var d := real / k
			if absf(real) < FOOT_RANGE_M and (foot[t] > NO_FOOT * 0.5 or absf(d) < absf(foot[t])):
				foot[t] = d
	# Riffles: the level's own slope, carried downstream.
	var carry := int(RIFFLE_CARRY_M / TABLE_STEP)
	var slope_e := PackedFloat32Array()
	slope_e.resize(count)
	for t in range(1, count - 1):
		var sl := absf(lev[t + 1] - lev[t - 1]) / (2.0 * TABLE_STEP)
		slope_e[t] = smoothstep(RIFFLE_SLOPE.x, RIFFLE_SLOPE.y, sl) * RIFFLE_WHITE
	# Each sloped entry carries its white `carry` entries on, fading linearly; the max of what
	# reaches an entry (only sloped entries reach any: most are none), written from the source.
	for from in count:
		var e := slope_e[from]
		if e <= 0.0:
			continue
		for c in mini(carry, count - 1 - from) + 1:
			en[from + c] = maxf(en[from + c], e * (1.0 - float(c) / float(carry + 1)))
	_chute_white(profile, chain[0].id, en)
	return {"level": lev, "energy": en, "core": core, "foot": foot}


## Writes the chutes' white into `en` (see CHUTE_*): over each chute's run from its shared point
## the lumps, eased in over CHUTE_IN_M, then fading linearly over CHUTE_CARRY_M; the max with what
## `en` holds. `seed` (the stroke's first body id) and the chute's index place the lumps and draw
## the chute's lump length and peak.
static func _chute_white(profile: RiverProfile, seed: int, en: PackedFloat32Array) -> void:
	var count := en.size()
	for k in profile.chute_runs.size():
		var run := profile.chute_runs[k]
		if run <= 0.0:
			continue
		var cell := seed * 31 + k
		var shape := chute_shape(seed, k)
		var lump_m := shape.x
		var peak := shape.y
		var start := profile.bounds[k]
		var first := maxi(0, floori(start / TABLE_STEP))
		var stop := mini(count - 1, ceili((start + run + CHUTE_CARRY_M) / TABLE_STEP))
		for t in range(first, stop + 1):
			var x := t * TABLE_STEP - start
			if x < 0.0:
				continue
			var lump := smoothstep(CHUTE_LUMP_EDGE.x, CHUTE_LUMP_EDGE.y, _lump(x / lump_m, cell))
			var e := lerpf(CHUTE_WHITE_LO, peak, lump) * smoothstep(0.0, CHUTE_IN_M, x)
			if x > run:
				e *= 1.0 - (x - run) / CHUTE_CARRY_M
			en[t] = maxf(en[t], e)


## Chute `k` of the stroke `seed`: its lump length in meters (x) and its white peak (y), drawn
## from a hash in CHUTE_LUMP_VARY and CHUTE_PEAK_VARY of CHUTE_LUMP_M and CHUTE_WHITE_HI.
static func chute_shape(seed: int, k: int) -> Vector2:
	var cell := seed * 31 + k
	return Vector2(
		CHUTE_LUMP_M * lerpf(CHUTE_LUMP_VARY.x, CHUTE_LUMP_VARY.y, _hash01(-1, cell)),
		CHUTE_WHITE_HI * lerpf(CHUTE_PEAK_VARY.x, CHUTE_PEAK_VARY.y, _hash01(-2, cell))
	)


## Smooth value noise in [0, 1) at `u` (lump cells of 1), integer hashed per `seed`, so every
## platform writes the same white.
static func _lump(u: float, seed: int) -> float:
	var i := floori(u)
	var f := u - i
	return lerpf(_hash01(i, seed), _hash01(i + 1, seed), f * f * (3.0 - 2.0 * f))


## An integer hash of (`i`, `seed`) in [0, 1), 32-bit arithmetic.
static func _hash01(i: int, seed: int) -> float:
	var h := (i * 374761393 + seed * 668265263) & 0xFFFFFFFF
	h = ((h ^ (h >> 13)) * 1274126177) & 0xFFFFFFFF
	h ^= h >> 16
	return float(h & 0xFFFF) / 65536.0


## Writes `out`, the foot coordinate the field hands the shader, from `raw`, the coordinate as
## the strokes wrote it, over `region` (samples) of a grid of `size`: `raw`, except NO_FOOT on
## every sample at a seam. A seam is where the coordinate jumps across zero between two of a
## sample's eight neighbors (FOOT_SEAM_JUMP): the far end of one fall's plunge pool (positive)
## beside the approach of the next fall (negative), which two falls of one stroke less than twice
## FOOT_RANGE_M apart have midway between their feet, and two strokes can have where they meet.
## The texture's filter draws every value between the two sides there, the foot's own among them
## (0: the white floor, the tongues and the veil), as a ruled white hairline across the pool,
## straight along the seam whatever the water does. With both sides cleared no 2 x 2 block of
## samples holds the two signs, and the filter (weighted by the foot's own weight) never mixes
## them: each side ends as the coordinate ends at its range. A function of `raw` within one
## sample, so an incremental update equals a full build. `areas` are the sample rects that can
## hold a foot (the areas of the strokes with a fall): over the whole grid seams are looked for
## only there. Returns the array to keep: a copy of `raw` when `region` is the whole grid, else
## `out` with `region` rewritten.
##
## The test is symmetric (a pair of neighbors on a seam clears both), so each pair is tested once,
## from its first sample in row order against the four neighbors ahead of it, and only samples
## that hold a foot are tested at all. Over the whole grid the areas are scanned as the union of
## their rows' spans (overlapping areas once); over a dirty rect the rect grown by one sample is
## scanned (a pair across its edge is tested from its first sample) and only samples inside the
## rect are cleared: every sample of the rect is judged again, since a stroke that only borders
## the rect wrote no area this time and its seam must stay cleared. The reference of the native
## twin that WaterField runs when the library is loaded (WaterFieldNative.foot_seams), bit for bit.
static func foot_seams(
	raw: PackedFloat32Array,
	out: PackedFloat32Array,
	size: Vector2i,
	region: Rect2i,
	areas: Array[Rect2i]
) -> PackedFloat32Array:
	var whole := region == Rect2i(Vector2i.ZERO, size)
	var made := out
	if whole:
		made = raw.duplicate()
	else:
		for z in range(region.position.y, region.end.y):
			var row := z * size.x
			for i in range(row + region.position.x, row + region.end.x):
				made[i] = raw[i]
	var look: Array[Rect2i] = []
	if whole:
		for area in areas:
			look.append(area.intersection(region))
	else:
		look.append(region.grow(1).intersection(Rect2i(Vector2i.ZERO, size)))
	var none := NO_FOOT * 0.5
	var sx := size.x
	var x0 := region.position.x
	var x1 := region.end.x
	var z0 := region.position.y
	var z1 := region.end.y
	var top := size.y
	var bottom := 0
	for part in look:
		if part.has_area():
			top = mini(top, part.position.y)
			bottom = maxi(bottom, part.end.y)
	for z in range(top, bottom):
		var spans := _row_spans(look, z)
		var row := z * sx
		var below := z + 1 < size.y
		var here := z >= z0 and z < z1
		var next := z + 1 >= z0 and z + 1 < z1
		for k in range(0, spans.size(), 2):
			for x in range(spans[k], spans[k + 1]):
				var v := raw[row + x]
				if v >= none:
					continue
				# The four neighbors ahead: (x + 1, z), (x - 1, z + 1), (x, z + 1), (x + 1, z + 1).
				var mine := here and x >= x0 and x < x1
				if x + 1 < sx:
					var o := raw[row + x + 1]
					if o < none and o * v < 0.0 and absf(o - v) > FOOT_SEAM_JUMP:
						if mine:
							made[row + x] = NO_FOOT
						if here and x + 1 >= x0 and x + 1 < x1:
							made[row + x + 1] = NO_FOOT
				if not below:
					continue
				var under := row + sx + x
				for dx in range(-1, 2):
					if x + dx < 0 or x + dx >= sx:
						continue
					var o := raw[under + dx]
					if o < none and o * v < 0.0 and absf(o - v) > FOOT_SEAM_JUMP:
						if mine:
							made[row + x] = NO_FOOT
						if next and x + dx >= x0 and x + dx < x1:
							made[under + dx] = NO_FOOT
	return made


## The union of `rects`' spans on row `z` as [start, end) pairs in order, overlaps merged.
static func _row_spans(rects: Array[Rect2i], z: int) -> PackedInt32Array:
	var starts := PackedInt32Array()
	var ends := PackedInt32Array()
	for r in rects:
		if r.has_area() and z >= r.position.y and z < r.end.y:
			var at := starts.bsearch(r.position.x)
			starts.insert(at, r.position.x)
			ends.insert(at, r.end.x)
	var spans := PackedInt32Array()
	for k in starts.size():
		if not spans.is_empty() and starts[k] <= spans[-1]:
			spans[-1] = maxi(spans[-1], ends[k])
		else:
			spans.append(starts[k])
			spans.append(ends[k])
	return spans


## The runs of set stations in `lost` as Vector3i(first, end, bridged): `end` is exclusive and
## `bridged` is 1 for a run of at most BRIDGE_M with a held station each side (a dip the water
## bridges), 0 for one that touches the stroke's end or is longer (a film).
static func runs(lost: PackedByteArray) -> Array[Vector3i]:
	var out: Array[Vector3i] = []
	var longest := int(BRIDGE_M / STATION_STEP)
	var n := lost.size()
	var t := 0
	while t < n:
		if lost[t] == 0:
			t += 1
			continue
		var end := t
		while end < n and lost[end] != 0:
			end += 1
		out.append(Vector3i(t, end, 1 if t > 0 and end < n and end - t <= longest else 0))
		t = end
	return out


## `lost` with every bridged run (see runs()) cleared.
static func without_bridged(lost: PackedByteArray, found: Array[Vector3i]) -> PackedByteArray:
	var out := lost.duplicate()
	for run in found:
		if run.z != 0:
			for c in range(run.x, run.y):
				out[c] = 0
	return out


## The events of one stroke's runs: {"kind" (&"film_run" for an unbridged run, &"bridged_run"
## for a bridged one), "body" (the stroke's first body id), "pos" (XZ of the run's middle
## station), "length" (m)} each, in station order.
static func run_events(
	body: int, found: Array[Vector3i], centers: PackedVector2Array
) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for run in found:
		var mid := mini((run.x + run.y) / 2, centers.size() - 1)
		out.append(
			{
				"kind": &"bridged_run" if run.z != 0 else &"film_run",
				"body": body,
				"pos": centers[mid],
				"length": (run.y - run.x) * STATION_STEP,
			}
		)
	return out


## The &"climb" events of the stroke whose reaches are `chain` (flow order): one per stretch of
## reaches whose stored level stands over the lowest level upstream of it by more than
## CLIMB_BAND_M (climbs()): {"kind", "body" (the stroke's first body id), "pos" (where the first
## climbing reach begins), "reach" (its id), "rise_m"}. Water does not climb: the terrain core's
## river plan never stores one, so an event marks a document whose water was written by hand or by
## another tool. The field draws the stroke as stored (a wall of water at the foot of the rise) and
## says so here.
static func climb_events(chain: Array[WaterBody]) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if chain.size() < 2:
		return out
	var levels := PackedFloat64Array()
	for body in chain:
		levels.append(body.level_m)
	for found: Dictionary in climbs(levels):
		var first: WaterBody = chain[int(found.from)]
		out.append(
			{
				"kind": &"climb",
				"body": chain[0].id,
				"pos": first.points[0],
				"reach": first.id,
				"rise_m": float(found.rise),
			}
		)
	return out


## The climbs of a stroke's reach `levels` (flow order): every stretch whose levels stand over the
## lowest level upstream of it by more than `band`, as {"from" (the first reach over it), "to"
## (the last), "low" (the reach it rose from), "rise" (meters, the highest of the stretch over
## that low)}. Empty for water that only descends: the rule every stored stroke must keep
## (docs/systems/water_field.md "Water does not climb").
static func climbs(levels: PackedFloat64Array, band: float = CLIMB_BAND_M) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var low := INF
	var low_at := -1
	var open := {}
	for k in levels.size():
		if levels[k] - low > band:
			if open.is_empty():
				open = {"from": k, "to": k, "low": low_at, "rise": 0.0}
				out.append(open)
			open.to = k
			open.rise = maxf(float(open.rise), levels[k] - low)
			continue
		open = {}
		if levels[k] < low:
			low = levels[k]
			low_at = k
	return out
