class_name WaterCarve
extends RefCounted

## The shape of a carved river channel along its course, pure: the rules RiverProfile, the fall
## and river readers (WaterFallMesh, TerraWaterField, WaterMeshBuilder) and the terrain core's
## carve agree on, plus the rule for which rocks a carve keeps. The terrain core carves every river
## and pond a player draws; its fall face is a port of fall_profile() and fall_shape()
## (native/src/terra_stages.h), so the water the readers draw meets the ground the core cut.
## Summary: docs/systems/water.md (Carving).
##
## Along the river. A stroke is one course (its reaches' courses joined, joined_course(): exactly
## the lines WaterGeometry derives their areas from), read through its profile (RiverProfile):
## each flat reach at its own level, the bed at level - depth. Toward the next reach the bed rises
## over a pool tail (pool_tail()) to a crest just under the upper level (CREST_M), exactly at the
## shared point; below it a riffle falls at RIFFLE_SLOPE (smoothstep, so about 1.5 times that at
## its steepest) to the lower reach's bed (step_shape()). A river end inside the map tapers its
## depth from zero over a pool tail (a spring or a sink) and its width to a rounded head
## (head_width()); an end within EDGE_MARGIN_M of the map edge runs off it untapered, and one that
## runs into existing water (a confluence) is left open: full depth and width into that water.
##
## Falls. A step WaterFalls.fall_flags() marks (the upper reach stands FALL_MIN_DROP_M or more over
## the lower) is a waterfall, not a riffle: the pool tail rises to a full crest
## (fall_crest_depth() under the upper level, the channel's own depth up to FALL_CREST_DEPTH_M, so
## the wetted width at the lip is the channel's). Below the lip the bed follows fall_profile()
## (fall_shape()): the tier profile upside down (HeightBrush.soft_tier_offset, the tier face angle
## and its TIER_SOFTEN_M tent, so the face reads as rock and does not saw on a diagonal) with a
## harder lip (FALL_LIP_M over FALL_LIP_WIDTH_M), from the crest down to the plunge bed,
## WaterFalls.plunge_depth() under the lower reach's bed, then back up to that bed over
## WaterFalls.plunge_length(): a plunge pool. The face ends at fall_foot(); fall_gorge() is the
## share of a fall's side walls along the course (RiverProfile.at()'s gorge share).
##
## Channels are at least min_half_width() wide: at MAX_SHORE_SLOPE (42 degrees, under the cliff
## rule's 44, so a narrow channel is never a rock trench) the bed is still flat over BED_SHARE of
## the width.

## The middle share of a channel's width that is flat bed at the least, and the steepest a
## narrow channel's shore gets to keep it.
const BED_SHARE := 0.25
const MAX_SHORE_SLOPE := 0.9
## How far past the waterline a river's banks may be cut (the area a river edit can change).
const BANK_REACH_M := 6.0
## Reach steps: the crest's height over the upper level (just under it: the upper pool runs
## to the shared point, where its area stops flush and the cascade sheet takes over), and
## the riffle's mean slope.
const CREST_M := -0.05
const RIFFLE_SLOPE := 0.3
## A fall's crest sits this far under the upper level at the most (fall_crest_depth(): the
## channel's own depth when that is less). A crest only CREST_M deep leaves the sill at the
## ground's height: the wetted width at the lip measures 50 to 80 percent of the channel's.
const FALL_CREST_DEPTH_M := 0.12
## A fall's lip (fall_profile()): how far below the crest the face begins and over what
## width the brink rounds, harder than a tier's (HeightBrush.TIER_LIP_M 0.25 over 0.5).
const FALL_LIP_M := 0.1
const FALL_LIP_WIDTH_M := 0.25
## How high a small step's crest rises over the bed per meter of drop (step_shape()), the
## pool tail's mean slope up to the crest, and the taper at a river's ends per meter of depth;
## lengths clamped.
const CREST_RISE_PER_DROP := 3.0
const POOL_TAIL_SLOPE := 0.25
const POOL_TAIL_PER_DEPTH := 3.0
const POOL_TAIL_MIN_M := 1.5
const POOL_TAIL_MAX_M := 5.0
## A river end within this of the map edge runs off the map untapered.
const EDGE_MARGIN_M := 1.0
## A tapered river end's rounded head is at least this many half-widths long (head_width()),
## and holds at least this much water toward its tip (RiverProfile._end_depth()).
const HEAD_PER_WIDTH := 2.2
const HEAD_DEPTH_M := 0.14
## Rocks: a rock whose top stands less than this above the water is submerged; one wider
## than this share of the channel's width blocks it.
const SUBMERGED_MARGIN_M := 0.05
const BLOCKING_SHARE := 0.5


## The end taper length for `depth` meters of water.
static func pool_tail(depth: float) -> float:
	return clampf(depth * POOL_TAIL_PER_DEPTH, POOL_TAIL_MIN_M, POOL_TAIL_MAX_M)


## The share of its half-width `half_width` a channel keeps `s` meters from a tapered end
## (a rounded head): a quarter ellipse, sqrt(t (2 - t)) for t = s / length, so the
## waterline closes round the end instead of stopping in a straight line across the channel
## where the bed taper (pool_tail()) brings the bed up to the level. The head is as long as
## the depth taper or HEAD_PER_WIDTH half-widths, whichever is longer; past the end (s <= 0)
## the channel has no width left, so the water's edge there is the end point itself.
static func head_width(s: float, half_width: float, depth: float) -> float:
	return head_shape(s, maxf(pool_tail(depth), half_width * HEAD_PER_WIDTH))


## The quarter ellipse sqrt(t (2 - t)), t = s / length clamped to 0..1: 0 at a river's end,
## 1 from `length` on.
static func head_shape(s: float, length: float) -> float:
	var t := clampf(s / maxf(length, 1e-4), 0.0, 1.0)
	return sqrt(t * (2.0 - t))


## The shape of a reach step from level `upper` to `lower` at `depth` (see the header):
## Vector3(crest height, pool tail length above it, riffle length below it). The crest
## rises as far as the step needs: to just under the upper level (CREST_M) for a full step,
## but only CREST_RISE_PER_DROP times the drop over the bed for a small one, so a 10 cm step
## in a deep river is a low bar, not a weir across it. `full` (a fall) skips that rule: the
## crest is always the full one.
static func step_shape(upper: float, lower: float, depth: float, full: bool = false) -> Vector3:
	var below := -CREST_M
	if full:
		below = fall_crest_depth(depth)
	else:
		below = maxf(-CREST_M, depth - CREST_RISE_PER_DROP * maxf(upper - lower, 0.0))
	var crest := upper - below
	var tail := clampf(
		(crest - (upper - depth)) / POOL_TAIL_SLOPE, POOL_TAIL_MIN_M, POOL_TAIL_MAX_M
	)
	var riffle := maxf((crest - (lower - depth)) / RIFFLE_SLOPE, 1.0)
	return Vector3(crest, tail, riffle)


## The riffle length below a reach step from level `upper` to `lower` at `depth`.
static func riffle_length(upper: float, lower: float, depth: float) -> float:
	return step_shape(upper, lower, depth).z


## How far under the upper level a fall's crest sits over a channel `depth` meters deep: that
## depth, at least CREST_M's 5 cm and at most FALL_CREST_DEPTH_M. Pure.
static func fall_crest_depth(depth: float) -> float:
	return clampf(depth, -CREST_M, maxf(FALL_CREST_DEPTH_M, -CREST_M))


## The horizontal run of a fall's face profile (fall_profile()) losing `drop` meters: the
## soft profile's tent on both sides, the lip's width and the face at the tier angle.
static func fall_run(drop: float) -> float:
	var lip := minf(FALL_LIP_M, drop * HeightBrush.TIER_LIP_SHARE)
	return (
		HeightBrush.tier_face_width(drop - lip) + FALL_LIP_WIDTH_M + 2.0 * HeightBrush.TIER_SOFTEN_M
	)


## How far a fall's face has dropped `x` meters past its lip, of `drop` in all (see the
## header): HeightBrush.soft_tier_offset upside down, with the harder lip FALL_LIP_M over
## FALL_LIP_WIDTH_M, the tier face angle (HeightBrush.TIER_FACE_DEG) and the same
## TIER_SOFTEN_M tent. Exactly 0 at and before the lip (x <= 0: the crest), exactly `drop`
## from fall_run(drop) on, monotonic and C1 between; the brink rounds over the first
## TIER_SOFTEN_M + FALL_LIP_WIDTH_M, the face stands below it.
static func fall_profile(x: float, drop: float) -> float:
	if drop <= 0.0 or x <= 0.0:
		return 0.0
	var lip := minf(FALL_LIP_M, drop * HeightBrush.TIER_LIP_SHARE)
	var face := HeightBrush.tier_face_width(drop - lip)
	var top := face + FALL_LIP_WIDTH_M + HeightBrush.TIER_SOFTEN_M
	return drop - HeightBrush.soft_tier_offset(top - x, drop, lip, face, FALL_LIP_WIDTH_M)


## How far past its lip the carved face of a fall of `drop` meters into water `depth` deep
## runs before the plunge bed (fall_shape()): fall_run() of the rise from the crest
## (fall_crest_depth() under the upper level) to the plunge bed (WaterFalls.plunge_depth()
## under the lower bed). The side-wall share (fall_gorge()) starts fading here.
static func fall_foot(drop: float, depth: float) -> float:
	return fall_run(drop - fall_crest_depth(depth) + depth + WaterFalls.plunge_depth(drop))


## The share of a fall's side walls `x` meters past the lip of a fall of `drop` meters into
## water `depth` deep: 1 down the face to its foot (fall_foot()), then fading to 0 over
## WaterFalls.plunge_length() with the plunge pool's basin, so the rock bowl at the foot opens
## into the pool's ordinary banks. The fade in over the pool tail above the lip is
## RiverProfile.at()'s.
static func fall_gorge(x: float, drop: float, depth: float) -> float:
	var foot := fall_foot(drop, depth)
	return 1.0 - smoothstep(foot, foot + WaterFalls.plunge_length(drop), x)


## Vector2(bank level, bed height) `x` meters past the lip of a fall from level `upper` into
## level `lower` at `depth` (see the header). The bed follows fall_profile() from the crest
## (upper less fall_crest_depth()) down to the plunge bed (the lower bed less
## WaterFalls.plunge_depth()) at the profile's foot (fall_foot()), then rises back to the
## lower bed over WaterFalls.plunge_length(): the plunge pool is deepest at the foot of the
## face. The bank level follows the same profile a crest's height above the bed, from the
## upper level down to the lower, where it stays, so the face runs straight across the whole
## cut.
static func fall_shape(x: float, upper: float, lower: float, depth: float) -> Vector2:
	var drop := upper - lower
	var sill := fall_crest_depth(depth)
	var crest := upper - sill
	var plunge := WaterFalls.plunge_depth(drop)
	var rise := drop - sill + depth + plunge
	var foot := fall_run(rise)
	var face := crest - fall_profile(x, rise)
	var basin := plunge * (1.0 - smoothstep(foot, foot + WaterFalls.plunge_length(drop), x))
	var bed := maxf(face, lower - depth - basin)
	var bank := maxf(lower, face + sill)
	return Vector2(bank, bed)


## The narrowest half-width a channel of `depth` class keeps: at MAX_SHORE_SLOPE, its bed is
## still flat over BED_SHARE of the width (a deep river is at least about 6 m wide).
static func min_half_width(depth: int) -> float:
	return WaterBody.depth_for(depth) / (MAX_SHORE_SLOPE * (1.0 - BED_SHARE))


## The joined course of one stroke's reaches `bodies` (rivers, in order, each starting where
## the previous ends): {"points", "widths" (per point), "arc" (arc length per point),
## "bounds" (arc length of each shared point), "levels" (per reach)}, the lines
## WaterGeometry.river_course() derives each reach's area from.
static func joined_course(bodies: Array[WaterBody]) -> Dictionary:
	var points := PackedVector2Array()
	var widths := PackedFloat32Array()
	var arc := PackedFloat32Array()
	var bounds := PackedFloat32Array()
	var levels := PackedFloat32Array()
	for b in bodies.size():
		var course := WaterGeometry.river_course(bodies[b])
		var line: PackedVector2Array = course[0]
		var sizes: PackedFloat32Array = course[1]
		levels.append(bodies[b].level_m)
		for i in line.size():
			if b > 0 and i == 0:
				continue
			var at := 0.0 if points.is_empty() else arc[-1] + points[-1].distance_to(line[i])
			points.append(line[i])
			widths.append(sizes[i])
			arc.append(at)
		if b < bodies.size() - 1:
			bounds.append(arc[-1])
	return {"points": points, "widths": widths, "arc": arc, "bounds": bounds, "levels": levels}


## The rock policy of a carve (see docs/systems/water.md (Carving)): true when a rock
## row (ScatterRows layout) of an asset `height_m` tall and `footprint_m` in footprint radius
## (both at scale 1) stays after the carve. `level` is the water level at the rock (DRY
## where it is out of the water) and `channel_m` the width of the channel there (0 in a
## pond). A rock out of the water stays (rocks survive terrain changes); one whose top is
## under the surface is gone; one wider than BLOCKING_SHARE of the channel is gone; a rock
## breaking the surface stays (the water's edge foam wraps it).
static func keeps_rock(
	row: PackedFloat32Array, height_m: float, footprint_m: float, level: float, channel_m: float
) -> bool:
	if is_inf(level) or level == WaterGeometry.DRY:
		return true
	var scale := absf(row[7])
	var base := row[1]
	if base >= level:
		return true
	if base + height_m * scale <= level + SUBMERGED_MARGIN_M:
		return false
	if channel_m > 0.0 and 2.0 * footprint_m * scale > BLOCKING_SHARE * channel_m:
		return false
	return true
