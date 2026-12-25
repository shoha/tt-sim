class_name ScatterChunker
extends RefCounted

## Splits a scatter species' instance transforms into a uniform world-space grid so each
## cell can become its own MultiMeshInstance3D. Pure statics only -- no node access and no
## side effects -- so the whole of the cell arithmetic is unit-testable without a renderer.
##
## Why this exists: a MultiMeshInstance3D is frustum-culled as a SINGLE AABB, and scattered
## foliage built as one MultiMesh per species would span the entire map, so every instance
## would be vertex-processed whenever any part of that species is on screen. Measured on the
## Sandy Clearing map, the scatter footprint is 50 x 50 world units, every one of its 57
## species covers 45-65% of it, and at ordinary play zoom the camera sees single-digit
## percentages of the map while the renderer processes all 52,154 instances. Chunking is what
## lets frustum culling discard the rest. See docs/PERFORMANCE.md.

## Edge length in world units of one chunk cell, on both X and Z.
##
## Chosen by sweeping unchunked / 25 / 15 / 10 / 8 / 5 against the real 50 x 50 reference
## map, replaying the actual pipeline (FoliageBudget.plan, shuffled_order, bucket_by_cell)
## and counting, per camera zoom, which chunk AABBs intersect the view. Unchunked is 57
## nodes and 7,957,006 primitives at EVERY zoom, since one AABB per species is always drawn.
##
## Abridged below to the two zooms the decision turns on, to stay under this file's line
## length limit -- docs/history/performance_log.md's "Spatial foliage chunking" section has the
## complete sweep, all six chunk sizes across all four zooms swept (2, 5, 10 and 20).
##
##   chunk | nodes | zoom 10 (typical play) | zoom 20 (fully zoomed out)
##      25 |   199 |  174 draws / 7,610,722 |  176 draws / 7,843,338
##      15 |   656 |   14 draws / 1,151,794 |  284 draws / 6,222,732
##      10 |  1335 |   17 draws /   431,868 |  731 draws / 5,932,752
##       8 |  1885 |    3 draws /   586,032 |  831 draws / 6,143,696
##       5 |  2747 |    4 draws /   147,376 | 1193 draws / 5,310,072
##
## 25 is dominated: barely better than unchunked while tripling node count. Between 15 and
## 10, 10 saves 62% more primitives at typical play zoom for three more draw calls, and that
## is where players spend their time; 15 is better only at full zoom-out, where both are
## large and the primitive budget rather than chunking is the binding constraint.
##
## 5 adds 1,136 draw calls over baseline at full zoom-out, which looks like the trade most
## likely to cost more than it buys. Chunk size 5 is rendered too (see below): its draw
## calls do not cost what that suggests, but 10 is still the right value --
## size 5's primitive saving simply does not convert into frame time.
##
## VALIDATED AGAINST FRAME TIME on a real render (Sandy Clearing, 1920x1080, vsync off,
## RTX 3080, via the validator bridge). Chunked at 10 beats unchunked (chunk size 0, one
## bucket per species) at both poses tried: Home 9.62 -> 8.41 ms (+12.6% FPS), full
## zoom-out 13.42 -> 11.12 ms (+17.1% FPS) -- the larger win at the pose with more draw
## calls. The feared draw-call cost did not materialize: full zoom-out goes 89 -> 1,145
## visible draw calls and is still faster, not slower. Shadow-pass primitives fall 33% at
## Home (6,591,594 -> 4,421,617) from chunking's frustum culling of chunk AABBs out of the
## shadow cascades -- a separate mechanism from `directional_shadow_max_distance`, which
## was re-tested against this chunked build and remains inert (byte-identical shadow
## primitives at 30 and 100 units; see docs/PERFORMANCE.md's "Known dead ends" section).
##
## Chunk 5 was also rendered against chunk 10, same Home pose, each with its own
## foliage-hidden reference: chunk 10's foliage cost is 2.80 ms against chunk 5's 2.77 ms,
## a ~1% difference within noise, even though chunk 5 cuts visible primitives 11% (its
## 77% more draw calls cancel the saving, exactly as chunk 10's own extra draw calls cost
## nothing above). Combined with chunk 5 costing more nodes (2,747 vs. 1,335) and more
## time at load (see below), 10 is confirmed as the right value on measured grounds. See
## docs/history/performance_log.md's "Spatial foliage chunking" section for the full rendered
## tables
## and the geometric sweep that chose this value. Chunk sizes 10 and 5 are
## rendered; 25/15/8 are geometric-only.
##
## One more risk of chunking, which nothing in the tree caps: node count is bounded by
## surviving instance count, not species count. Unchunked, every map builds exactly 57 nodes;
## the reference map builds about 1,335 chunked, and a sparse enough large map is unbounded
## in principle. Maps are untrusted network input.
##
## Map load cost IS measured: timing `ScatterGlbUtils.process_scatter_instances` headless
## against the reference map, chunk 10 costs +13.6 ms of scatter processing over unchunked
## (101.7 ms vs. 88.1 ms, minimum of three reps each) -- about 0.5% of this map's ~2,474 ms
## GLB parse time. Negligible. See docs/history/performance_log.md's "Map load cost" section.
const CHUNK_SIZE_WORLD_UNITS: float = 10.0
## Adaptive render MultiMesh chunk sizing for large maps (keeping 10 m brush regen cells intact).
## Using exact integer multiples of CHUNK_SIZE_WORLD_UNITS (2x = 20 m on 160-319 m maps, 3x = 30 m
## on >= 320 m maps) cuts foliage scene nodes 4x-9x with zero regen-cell straddling.
const LARGE_MAP_EXTENT_M: float = 160.0
const VERY_LARGE_MAP_EXTENT_M: float = 320.0
const RENDER_FACTOR_MEDIUM: int = 2
const RENDER_FACTOR_LARGE: int = 3
## Macro render chunk factors for sparse non-wind solids (rocks, boulders, stumps, logs) on large
## maps: 4x (40 m) on 160-319 m maps and 6x (60 m) on >= 320 m maps, cutting sparse solid nodes 4x
## (1,851 -> ~500 on 512 m) while keeping 10 m regen cells intact and frustum culling tight.
const SOLID_RENDER_FACTOR_MEDIUM: int = 4
const SOLID_RENDER_FACTOR_LARGE: int = 6
## Maximum height (m) of a non-tiny non-wind scatter solid treated as low/small overview clutter
## (medium rocks, stone clusters, stumps, logs). Taller landmarks (boulders > 0.80 m) stay visible
## at every zoom.
const SMALL_SOLID_MAX_HEIGHT_M: float = 0.80
## Base PainterDabs cell width (m) on maps smaller than VERY_LARGE_MAP_EXTENT_M.
const DAB_BASE_CELL_M: float = 16.0
## Bounding-size ceilings for tiny ground-cover scatter classification:
## - Non-wind solids (pebbles, tiny stones): height <= 0.25 m and footprint <= 0.45 m.
## - Wind-category "grass" low flora: flowers, flat litter (<= 0.22 m), compact sprigs/stubble
##   (<= 0.36 m tall and <= 0.68 m wide), and named tiny flora (ferns, mushrooms, wildflowers)
##   up to 0.60 m tall and 1.80 m wide. Wide meadow grass (Grass_Grass_*) stays out of tiny cover
##   so it follows the smooth 50-130 m overview grass ramp.
const TINY_SOLID_MAX_HEIGHT_M: float = 0.25
const TINY_SOLID_MAX_FOOTPRINT_M: float = 0.45
const TINY_FLAT_GRASS_MAX_HEIGHT_M: float = 0.22
const TINY_COMPACT_GRASS_MAX_HEIGHT_M: float = 0.36
const TINY_COMPACT_GRASS_MAX_FOOTPRINT_M: float = 0.68
const TINY_NAMED_GRASS_MAX_HEIGHT_M: float = 0.60
const TINY_NAMED_GRASS_MAX_FOOTPRINT_M: float = 1.80
const _TINY_FLORA_TOKENS: PackedStringArray = [
	"flower",
	"wildflower",
	"litter",
	"stubble",
	"sprig",
	"fern",
	"mushroom",
	"pebble",
	"daisy",
	"poppy",
	"bluebell",
	"bellcluster",
	"lavender",
	"bloommound",
]


## Integer multiple of CHUNK_SIZE_WORLD_UNITS used for render MultiMesh chunks on a map of
## maximum horizontal extent `extent_m`: 1 (10 m) below 160 m, 2 (20 m) for 160..319 m,
## 3 (30 m) for >= 320 m.
static func render_cell_factor_for_extent(extent_m: float) -> int:
	if extent_m >= VERY_LARGE_MAP_EXTENT_M:
		return RENDER_FACTOR_LARGE
	if extent_m >= LARGE_MAP_EXTENT_M:
		return RENDER_FACTOR_MEDIUM
	return 1


## Integer multiple of CHUNK_SIZE_WORLD_UNITS used for sparse non-wind solid MultiMesh chunks
## (rocks, boulders, stumps, logs) on a map of maximum extent `extent_m`: 1 (10 m) below 160 m,
## 4 (40 m) for 160..319 m, 6 (60 m) for >= 320 m.
static func solid_render_cell_factor_for_extent(extent_m: float) -> int:
	if extent_m >= VERY_LARGE_MAP_EXTENT_M:
		return SOLID_RENDER_FACTOR_LARGE
	if extent_m >= LARGE_MAP_EXTENT_M:
		return SOLID_RENDER_FACTOR_MEDIUM
	return 1


## Render MultiMesh chunk width in world meters for a map of maximum extent `extent_m`.
static func render_chunk_size_for_extent(extent_m: float) -> float:
	return CHUNK_SIZE_WORLD_UNITS * float(render_cell_factor_for_extent(extent_m))


## Adaptive PainterDabs cell width in world meters for a map of maximum extent `extent_m`:
## keeps `base_cell_m` (16 m) below 320 m and steps up to 30 m on >= 320 m maps (cutting 512 m
## max dab cells from 32x32 = 1,024 down to 18x18 = 324).
static func dab_cell_size_for_extent(
	extent_m: float, base_cell_m: float = DAB_BASE_CELL_M
) -> float:
	if extent_m >= VERY_LARGE_MAP_EXTENT_M:
		return render_chunk_size_for_extent(extent_m)
	return base_cell_m


## True for tiny non-structural ground-cover scatter species (pebbles, wildflowers, litter,
## stubble, sprigs, mushrooms, small ferns) that become sub-pixel at wide overview and should
## never cast directional shadows. Trees, bushes, shrubs, climbers, boulders, medium rocks, logs,
## stumps, structures, cliffs and tokens always return false.
static func is_tiny_ground_cover(
	wind_category: String,
	height_m: float,
	footprint_m: float,
	is_flower: bool = false,
	name_hint: String = ""
) -> bool:
	if wind_category == "tree" or wind_category == "climber":
		return false
	if height_m <= 0.0 and footprint_m <= 0.0:
		return false
	if wind_category == "grass":
		if is_flower:
			return true
		if height_m <= TINY_FLAT_GRASS_MAX_HEIGHT_M:
			return true
		if (
			height_m <= TINY_COMPACT_GRASS_MAX_HEIGHT_M
			and footprint_m <= TINY_COMPACT_GRASS_MAX_FOOTPRINT_M
		):
			return true
		if (
			height_m <= TINY_NAMED_GRASS_MAX_HEIGHT_M
			and footprint_m <= TINY_NAMED_GRASS_MAX_FOOTPRINT_M
		):
			var lower := name_hint.to_lower()
			for token in _TINY_FLORA_TOKENS:
				if lower.contains(token):
					return true
		return false
	return height_m <= TINY_SOLID_MAX_HEIGHT_M and footprint_m <= TINY_SOLID_MAX_FOOTPRINT_M


## True for non-tiny, non-wind scatter solid species (boulders, medium rocks, stone clusters,
## stumps, logs) whose MultiMesh nodes use painter_solid and participate in overview shadow/chunk
## budgeting.
static func is_scatter_solid(
	wind_category: String, height_m: float, footprint_m: float, name_hint: String = ""
) -> bool:
	if wind_category != "":
		return false
	if height_m <= 0.0 and footprint_m <= 0.0:
		return false
	return not is_tiny_ground_cover(wind_category, height_m, footprint_m, false, name_hint)


## True for low/small scatter solid species (height <= SMALL_SOLID_MAX_HEIGHT_M: medium rocks,
## stone clusters, stumps, fallen logs) that become sub-pixel ground clutter at >= 140 m overview.
## Larger landmark rocks/boulders (> 0.80 m tall) return false and stay visible at every zoom.
static func is_small_overview_solid(
	wind_category: String, height_m: float, footprint_m: float, name_hint: String = ""
) -> bool:
	if not is_scatter_solid(wind_category, height_m, footprint_m, name_hint):
		return false
	return height_m > 0.0 and height_m <= SMALL_SOLID_MAX_HEIGHT_M


## Maps a 10 m brush regen cell to its enclosing render MultiMesh cell for `factor` (>= 1).
static func render_cell_for(cell: Vector2i, factor: int) -> Vector2i:
	if factor <= 1:
		return cell
	return Vector2i(floori(float(cell.x) / float(factor)), floori(float(cell.y) / float(factor)))


## The grid cell a world position falls in, on X and Z only.
##
## Y is ignored deliberately: the scatter footprint measures 2.05 units tall against 50 on
## each horizontal axis, so a third axis would multiply node count without adding culling.
##
## Uses floori(), NOT int(). int() truncates toward zero -- int(-0.5) is 0 while
## floori(-0.5) is -1 -- and half the reference map has negative coordinates, so truncation
## would collapse everything between -chunk_size and +chunk_size into cell 0 on each axis,
## making the origin cell four times the size of every other and leaving a quarter of the map
## uncullable.
##
## A position exactly on a cell boundary belongs to the HIGHER cell, the one whose lower edge
## it sits on: at chunk_size 10, x = 10.0 gives cell 1, x = 0.0 gives cell 0, and x = -10.0
## gives cell -1.
static func cell_for(origin: Vector3, chunk_size: float) -> Vector2i:
	if chunk_size <= 0.0:
		return Vector2i.ZERO
	return Vector2i(floori(origin.x / chunk_size), floori(origin.z / chunk_size))


## Node-name suffix for a cell, e.g. "_c-1_2". Negative values appear because half the
## reference map has negative coordinates; a minus sign is legal in a Godot node name.
##
## Callers omit this suffix entirely when a species occupies exactly one cell, so an
## unchunked species keeps its original `<Species>_MultiMesh` name and the suffix reads as a
## signal that the species was split -- see ScatterGlbUtils.process_scatter_instances.
static func cell_suffix(cell: Vector2i) -> String:
	return "_c%d_%d" % [cell.x, cell.y]


## Groups transforms by grid cell. Returns Vector2i cell -> Array[Transform3D], holding only
## occupied cells, with every input transform appearing in exactly one bucket.
##
## A non-positive chunk_size would divide by zero, so it falls back to a single bucket at the
## origin cell -- which reproduces the pre-chunking one-MultiMesh-per-species behavior and is
## safe rather than corrupt.
static func bucket_by_cell(
	transforms: Array[Transform3D], chunk_size: float = CHUNK_SIZE_WORLD_UNITS
) -> Dictionary:
	var buckets := {}
	for xform in transforms:
		var cell := cell_for(xform.origin, chunk_size)
		if not buckets.has(cell):
			var fresh: Array[Transform3D] = []
			buckets[cell] = fresh
		buckets[cell].append(xform)
	return buckets
