class_name MapDocument
extends RefCounted

## Everything authored in tt-sim for one level: the in-memory form of `map.ttmap`, the
## ZIP document that sits beside `level.json` (and the optional Blender-made `map.glb`)
## in the level folder. MapDocumentIO reads and writes it and owns the file format and
## its caps; this class owns the map geometry and the domain limits the reader enforces.
## Summary: docs/ARCHITECTURE.md.
##
## Geometry. The map is size_cells.x * cell_size_m by size_cells.y * cell_size_m meters,
## centered on the world origin (X from -W/2 to W/2, Z from -H/2 to H/2), floor at Y = 0.
## Heights, the erase mask and the biome masks all share one sample grid: samples_x() by
## samples_z() samples, row-major with Z rows and X columns, the first sample at the
## (-W/2, -H/2) corner and the last at (W/2, H/2).
##
## sample_spacing_m is the nominal spacing: the sample count per axis is
## round(extent / spacing) + 1, and the grid then spans the extent exactly, so the real
## step is extent / (samples - 1) (sample_step()). The two differ by under half a spacing
## over the whole map (200 ft at 0.25 m: 0.24984 m), and the payoff is that the outermost
## samples sit exactly on the map edges for every cell size, instead of overshooting them.
##
## Instance rows. scatter and props map a palette asset id to that asset's rows, flattened
## into one PackedFloat32Array with ROW_STRIDE floats per row in the
## [lx, ly, lz, qx, qy, qz, qw, sx, sy, sz] Y-up format ScatterGlbUtils already reads.
## Flat packed arrays rather than an Array of row Arrays because this is the form that is
## held for the whole authoring session and edited by brushes: 40 bytes per row against
## several hundred for ten boxed Variants in their own Array, which matters at the
## 1,000,000-row cap, and a brush appends or filters a slice without allocating an object
## per instance.
##
## Masks are PackedByteArrays on the sample grid (one byte per sample) rather than
## Images, for the same reason: a brush dab writes bytes by index. MapDocumentIO turns
## them into PNG entries on write. An empty mask means the document has none.
##
## Painted surfaces (format 2). surface_ids names up to MAX_SURFACES palette surfaces; slot
## k is surface_ids[k]. Each sample keeps at most SURFACE_ENTRIES painted surfaces as
## (index, weight) entries: the index is a slot, the weight its coverage 0..255. The
## surface_weights bytes are two planes, each exactly the RGBA8 pixel data of one texture:
## bytes [0, 4n) the index plane (entry e of sample i at 4i + e, surfaces_index.png) and
## [4n, 8n) the weight plane (surfaces_weight.png), for n = sample_count(). Planar so a plane
## goes to Image.create_from_data (and the index ground shader) as a native slice
## (surface_plane()); surface_offset() is the byte of one entry in one plane. Canonical
## entries, which every writer here keeps and the reader restores: weights high to low
## (ties in any order), each index with a weight below surface_ids.size(), no index twice
## in one sample, an unused entry (0, 0), and the weights of one sample summing to at most
## 255. The remainder is automatic ground (rules and biomes), so a painted surface overrides
## it in proportion to its weight. set_surface_weight() keeps all of that; painting a fifth
## surface over a sample drops its weakest entry, whose weight returns to the ground.
## Format 1 stored one channel per slot (8 slots); the reader migrates it
## (entries_from_slots()). The index ground shader uploads the two planes
## as they are, so the authoring tools claim up to PAINT_SURFACE_LIMIT (= MAX_SURFACES) slots.
##
## Water. water_bodies holds the rivers and ponds (WaterBody, flat water per body, stable
## ids); pond_mask is one byte per sample naming the pond whose area holds it (0 = none);
## water_flow is the baked map-wide flow map (WaterFlowBaker), RG8 pixel data of
## water_flow_size texels, empty when there is none, derived from the rest and stamped with
## the inputs it came from (water_flow_stamp; a stale or missing one is rebaked at load). One
## flow map per map because the
## water shader has one flow sampler per level. WaterGeometry derives the wet samples and
## per-sample levels. Summary: docs/systems/water.md (Water model and flow bake).
##
## Crossings. crossings holds the plank bridges and stepping stones (Crossing, stable ids),
## built from their fields alone (CrossingGeometry). Summary: docs/systems/crossings.md.
##
## Fire. fire_mask is the persistent ground fire, one intensity byte per sample (fire.png);
## where flames may stand (not wet, not steep) is derived by FireField, never saved.
##
## The fields are plain vars because authoring mutates one document for a whole session;
## every helper here is pure except the surface_* mutators, which edit the fields.

## The format written while the map uses only the core library. The reader accepts MIN_FORMAT
## up to MAX_FORMAT; 2 stores painted surfaces as entries (see the header), so a format 1 build
## refuses a format 2 document instead of reading it as unpainted. 3 (FORMAT_LIBRARIES) is
## written when the map uses a library other than core: its ids are prefixed
## `<library>__...`, which a build that does not know libraries would take for unknown plants
## and drop on its next save, so an older build refuses the document instead. 4 and 5 are 2 and 3
## with the rows in binary (MapRowsCodec): the reader accepts only MIN_FORMAT = 4
## up (MapDocumentIO.read refuses an older document with a warning), the old builds refuse 4.
## 6 (FORMAT_TERRAIN) is written when the document has a terrain section (terra) within legacy
## limits; 7 (FORMAT_RECIPE / FORMAT_VERSION) is written for large 512 m maps (> 64 cells, > 641
## samples/axis, or > 1M rows) or recipe-first P2P archives (`recipe_only: true` in manifest.json)
## that omit regenerable derived caches (`height.bin`, `scatter.bin`, `mass_anchors.bin`,
## `water_flow.png`) and deterministically rebuild them from `terrain/prims.bin` + biome masks.
const FORMAT := 4
const FORMAT_LIBRARIES := 5
const FORMAT_TERRAIN := 6
const FORMAT_RECIPE := 7
const FORMAT_VERSION := 7
const MAX_FORMAT := 7
const MIN_FORMAT := 4
## Legacy v6 thresholds above which full saves automatically upgrade to format 7.
const LEGACY_MAX_SIZE_CELLS := 64
const LEGACY_MAX_SAMPLES_PER_AXIS := 641
const LEGACY_MAX_TOTAL_ROWS := 1000000
## Libraries a manifest may name (the registry serves at most this many).
const MAX_LIBRARIES := 16
const ROW_STRIDE := 10
const DEFAULT_SAMPLE_SPACING_M := 0.25

## Domain limits, enforced by MapDocumentIO.parse() on untrusted documents. 384 cells at the
## default 5 ft cell is 1,920 ft (585.2 m) per axis, covering 512 m maps (336 cells, 2,049 samples
## per axis at 0.25 m nominal spacing) cleanly.
const MIN_SIZE_CELLS := 1
const MAX_SIZE_CELLS := 384
const MIN_CELL_SIZE_M := 0.1
const MAX_CELL_SIZE_M := 10.0
const MIN_SAMPLE_SPACING_M := 0.1
const MAX_SAMPLE_SPACING_M := 1.0
const MIN_TIER_HEIGHT_M := 0.05
const MAX_TIER_HEIGHT_M := 100.0
const MAX_SAMPLES_PER_AXIS := 2049
## Heights outside +-this are rejected as corrupt; far beyond any tabletop terrain.
const MAX_ABS_HEIGHT_M := 1000.0
## An erase-mask byte above this marks the sample erased.
const ERASE_THRESHOLD := 127
## Biome slots are one byte with 0 meaning none, so at most 255 biomes per document.
const MAX_BIOMES := 255
## Painted surfaces a document may list, and entries per sample (see the header).
const MAX_SURFACES := 64
const SURFACE_ENTRIES := 4
## Bytes per sample in each RGBA8 plane, the two planes, and the bytes per sample in all.
const SURFACE_CHANNELS := 4
const SURFACE_INDEX_PLANE := 0
const SURFACE_WEIGHT_PLANE := 1
const SURFACE_BYTES := SURFACE_CHANNELS * 2
## Slots the authoring tools claim (ensure_surface): every surface a document can list, since
## the index ground shader draws them all.
const PAINT_SURFACE_LIMIT := MAX_SURFACES
## Water bodies per document, rivers among them, and control points per river. The flow
## bake's cost grows with the rivers and their length.
const MAX_WATER_BODIES := 64
const MAX_RIVERS := 32
const MAX_RIVER_POINTS := 512
## Largest flow map the reader accepts, per axis (the baker writes about 4 per meter).
const MAX_FLOW_TEXELS := 1024
## Crossings (bridges, stepping stones) per document.
const MAX_CROSSINGS := 64
## Walls and fences per document.
const MAX_WALLS := 64
## Structures (buildings built from a library recipe) per document.
const MAX_STRUCTURES := 128
## Enterable multi-story buildings (BuildingPlan) per document, and max stories per building.
const MAX_BUILDINGS := 16
const MAX_BUILDING_STORIES := 4
## Dressed streets (Settlement) per document.
const MAX_SETTLEMENTS := 8
## The terrain document (TerraDoc): primitives, floats in one primitive and floats in all
## (16 MB). MapTerrainIO checks each before it reads or allocates. Its entry's cap is the
## longest header and kind table, every primitive's 12-byte fixed part and the floats (about
## 16.1 MB), so a section at every cap fits.
const MAX_TERRA_PRIMS := 4096
const MAX_TERRA_FLOATS_PER_PRIM := 262144
const MAX_TERRA_FLOATS := 4194304
const MAX_TERRA_SECTION_BYTES := 64 * 1024 + MAX_TERRA_PRIMS * 12 + MAX_TERRA_FLOATS * 4
## The derived record (TerraCache, terrain/derived.bin): digests it may hold, and its entry's cap
## (the header and MAX_TERRA_DIGESTS of the longest name fit in under 3 KB).
const MAX_TERRA_DIGESTS := 64
const MAX_TERRA_DERIVED_BYTES := 4096

var palette_version: String = ""
## The content libraries this map used when it was saved: [{id, version, hash}], one per
## library whose biome or asset it holds (MapLibraries.record_for). Read from the manifest;
## the writer recomputes it from the document's ids, so this is what the file CLAIMED. Empty
## for a map saved before libraries, which counts as core only.
var libraries: Array[Dictionary] = []
var map_seed: int = 0
var size_cells: Vector2i = Vector2i(20, 20)
var cell_size_m: float = LevelData.DEFAULT_GRID_CELL_SIZE
var sample_spacing_m: float = DEFAULT_SAMPLE_SPACING_M
## One height tier; defaults to one grid cell (5 ft), per the design.
var tier_height_m: float = LevelData.DEFAULT_GRID_CELL_SIZE
## Palette surface preset name (e.g. "grass_alpine") the whole map starts as.
var base_surface: String = ""
## True when this document dresses a Blender-made map.glb in the same level folder.
var has_base_map: bool = false
## samples_x() * samples_z() heights in meters, row-major (Z rows, X columns).
var heights: PackedFloat32Array = PackedFloat32Array()
## Baked generator output: palette asset id -> flat rows (see the header).
var scatter: Dictionary[String, PackedFloat32Array] = {}
## Hand-placed assets: palette asset id -> flat rows, same format as scatter.
var props: Dictionary[String, PackedFloat32Array] = {}
## One byte per sample, > ERASE_THRESHOLD = erased; empty when there is no mask.
var erase_mask: PackedByteArray = PackedByteArray()
## Palette biome ids; a biome slot value s > 0 means biome_ids[s - 1].
var biome_ids: PackedStringArray = PackedStringArray()
## One byte per sample: 0 = no biome, else an index + 1 into biome_ids. Empty = none.
var biome_slots: PackedByteArray = PackedByteArray()
## One byte per sample: painted density 0..255. Empty exactly when biome_slots is.
var biome_density: PackedByteArray = PackedByteArray()
## Palette surface names painted on this map, at most MAX_SURFACES; an entry's index is a
## position in this list (see the header).
var surface_ids: PackedStringArray = PackedStringArray()
## sample_count() * SURFACE_BYTES bytes: the index plane, then the weight plane (see the
## header). Empty exactly when surface_ids is.
var surface_weights: PackedByteArray = PackedByteArray()
## Rivers and ponds, at most MAX_WATER_BODIES (see the header).
var water_bodies: Array[WaterBody] = []
## One byte per sample: 0 = no pond, else the id of the pond whose area holds the sample.
## Empty = no pond areas.
var pond_mask: PackedByteArray = PackedByteArray()
## Baked flow map: water_flow_size.x * water_flow_size.y texels of RG8, row-major, row j
## at v = (j + 0.5) / water_flow_size.y (WaterFlowBaker documents the frame). Empty = none.
var water_flow: PackedByteArray = PackedByteArray()
var water_flow_size: Vector2i = Vector2i.ZERO
## WaterFlowBaker.stamp() of the inputs water_flow was baked from; "" when unknown. Derived
## data: a load whose stamp no longer matches the document bakes the flow again
## (WaterFlowBaker.refreshed), so a flow map is never missing or stale where rivers run.
var water_flow_stamp: String = ""
## Plank bridges and stepping stones over the water (Crossing), at most MAX_CROSSINGS.
var crossings: Array[Crossing] = []
## Stone walls and fences along a line (Wall), at most MAX_WALLS.
var walls: Array[Wall] = []
## Buildings built from a library recipe, a footprint and a seed (Structure), at most
## MAX_STRUCTURES. Summary: docs/systems/structures.md.
var structures: Array[Structure] = []
## Dressed streets (Settlement): the furnishings are derived from these, never stored. At most
## MAX_SETTLEMENTS. Summary: docs/systems/settlements.md.
var settlements: Array[Settlement] = []
## The map's enclosed floor (a RoomPlan: its base and ceiling, the rooms and corridors drawn on it
## and the ids of the terrain rasters holding its rock and room cut), saved as rooms.json; null for
## a map without one. Typed by its base class so the start-up script graph does not name the rooms
## code (docs/systems/lazy_loading.md). Summary: docs/systems/rooms.md.
var rooms: RefCounted = null
## The light sources the author placed (MapLightIO's records: id, kind, map point, height over the
## ground, radius, colour, strength), in the order they were placed, saved as lights.json. Each
## edit replaces the list whole, so a follower tells a change by identity (LightView). Summary:
## docs/systems/lights.md.
var lights: Array[Dictionary] = []
## Placed cave mouths & overhang collars (MapCaveIO's records: id, hole_id, center, yaw, width,
## depth, floor_y, arch_height, roof_y), saved as caves.json and drawn by CaveView.
var caves: Array[Dictionary] = []
## Placed enterable multi-story buildings (BuildingCatalog's records: id, blueprint, name, center,
## yaw, base_y, door_states, optional custom plan), saved as buildings.json and drawn by
## BuildingManager. Typed as Array[Dictionary] so the start-up script graph stays unchanged.
var buildings: Array[Dictionary] = []
## One byte per sample: the persistent ground fire's intensity 0..255 (0 = no fire), painted by
## the Fire tool and drawn by FireField. Empty = no fire. The ash it leaves is a painted
## surface, a separate layer, so putting fire out never touches it.
var fire_mask: PackedByteArray = PackedByteArray()
## The grass-mass anchors of the scatter rows (contract section 9, "Saved levels: mass
## anchors"): per scatter asset id, (dx, dz) meters per row of scatter[asset id], in row order,
## from the row to its mass anchor (ScatterMass.anchors_entry). Saved rather than recomputed so a
## level does not depend on today's placement rules. Empty = none (an older level: each tuft takes
## its zone's hue where it stands).
var mass_anchors: Dictionary[String, PackedFloat32Array] = {}
## The terrain document (a TerraDoc, the primitive list the terraforming core derives the ground
## from; docs/systems/terraform.md), saved as terrain/prims.bin in format 6; null when the map
## has none. A starting landform makes one (LandformPrims). Typed with its start-up face,
## TerraDocBase (the fields, digest_for and duplicate), so the start-up script graph does not
## compile the terraform scripts (docs/systems/lazy_loading.md); code outside that graph casts it
## (`doc.terra as TerraDoc`) for the rest of TerraDoc.
var terra: TerraDocBase = null
## A terrain section this build refused on read (made by a newer version, or damaged), kept as
## read: {entry name: its bytes}, terrain/prims.bin and terrain/derived.bin when present; empty
## otherwise. While `terra` is null a save writes these bytes back untouched in format 6, so
## opening and saving a map never drops its terrain silently (MapTerrainIO.serialize).
var terra_kept: Dictionary = {}
## Derived, never saved: the wet dressing field (WaterDressing.compute(), RGBA8 per sample:
## bed, shore, depth) of the current heights and water, kept here so scatter jobs and the
## ground read one copy. Empty when there is no wet sample. Whoever changes the water or the
## ground under it calls WaterDressing.refresh() (AuthoringEditor, AuthoredTerrain.build).
var water_dressing: PackedByteArray = PackedByteArray()
## Compact 1-bit-per-sample terrain hole bitset ((sample_count() + 7) / 8 bytes; bit 1 = hole,
## empty when the map has no holes). Synced from TerraDerive.doc_hole_bits() and read by
## TerrainCollision (Jolt NaN holes), GroundClipmap (hole-chunk routing), and TerrainMeshBuilder.
var hole_mask: PackedByteArray = PackedByteArray()
## Runtime-only recipe-first v7 metadata (never serialized directly from these vars; written only
## by explicit recipe export): true when parsed from a format 7 archive with `recipe_only: true`.
var recipe_only: bool = false
## True when derived caches (heights, scatter, mass_anchors, water_flow) were omitted in a
## recipe-first v7 archive and await deterministic peer regeneration.
var needs_derived_regen: bool = false
## Optional SHA-256 of the host's full disk map.ttmap carried in a recipe-first v7 network
## transfer so AssetCacheManager matches the host's announced map_hashes["ttmap"].
var source_hash: String = ""
## True only when `scatter` and `mass_anchors` were produced cleanly by deterministic whole-map
## biome regeneration with no non-biome scatter mutations (FireSweep, ForestFall, HeightEditor
## row moves, or manual scatter edits). Recipe-first v7 omits `scatter.bin` only when true.
var scatter_reproducible: bool = false


## A flat, empty document `cells` in size with the default cell size (5 ft), sample spacing
## and tier height. A size outside MIN_SIZE_CELLS..MAX_SIZE_CELLS on either axis is refused:
## null, with an error, never a silently smaller map (callers check size_in_range() first).
## An even count keeps grid lines on the origin; an odd one leaves half a square at each edge.
static func create_flat(
	cells: Vector2i, surface: String, version: String, seed_value: int
) -> MapDocument:
	if not size_in_range(cells):
		push_error(
			(
				"MapDocument: a %d x %d cell map is outside %d..%d cells per axis"
				% [cells.x, cells.y, MIN_SIZE_CELLS, MAX_SIZE_CELLS]
			)
		)
		return null
	var doc := MapDocument.new()
	doc.size_cells = cells
	doc.base_surface = surface
	doc.palette_version = version
	doc.map_seed = seed_value
	var max_extent := maxf(doc.extent_m().x, doc.extent_m().y)
	if samples_for(max_extent, doc.sample_spacing_m) > MAX_SAMPLES_PER_AXIS:
		doc.sample_spacing_m = max_extent / float(MAX_SAMPLES_PER_AXIS - 1)
	var flat := PackedFloat32Array()
	flat.resize(doc.samples_x() * doc.samples_z())
	doc.heights = flat
	return doc


## True when a map `cells` in size fits the format on both axes (MIN_SIZE_CELLS to
## MAX_SIZE_CELLS). Pure.
static func size_in_range(cells: Vector2i) -> bool:
	return (
		cells.x >= MIN_SIZE_CELLS
		and cells.y >= MIN_SIZE_CELLS
		and cells.x <= MAX_SIZE_CELLS
		and cells.y <= MAX_SIZE_CELLS
	)


## Samples along one axis of `extent_m` meters at a nominal `spacing_m`: never fewer than
## two, so both edges always have a sample. Pure and static because the reader checks the
## sample cap from manifest values before any document exists.
static func samples_for(extent_axis_m: float, spacing_m: float) -> int:
	if spacing_m <= 0.0:
		return 2
	return maxi(2, roundi(extent_axis_m / spacing_m) + 1)


## Map size in meters: (width along X, depth along Z).
func extent_m() -> Vector2:
	return Vector2(size_cells) * cell_size_m


func samples_x() -> int:
	return samples_for(extent_m().x, sample_spacing_m)


func samples_z() -> int:
	return samples_for(extent_m().y, sample_spacing_m)


func sample_count() -> int:
	return samples_x() * samples_z()


## The real distance between neighboring samples along X and Z (see the header).
func sample_step() -> Vector2:
	return extent_m() / Vector2(samples_x() - 1, samples_z() - 1)


## World XZ (Vector2(x, z)) to continuous sample coordinates: (0, 0) at the (-W/2, -H/2)
## corner, (samples_x() - 1, samples_z() - 1) at the opposite one. Not clamped, so a
## caller can tell a point off the map; round or floor it to pick a sample.
func world_to_sample(world_xz: Vector2) -> Vector2:
	return (world_xz + extent_m() * 0.5) / sample_step()


## Continuous sample coordinates back to world XZ; the inverse of world_to_sample().
func sample_to_world(sample: Vector2) -> Vector2:
	return sample * sample_step() - extent_m() * 0.5


## Index of sample (x, z) in heights and the masks.
func sample_index(x: int, z: int) -> int:
	return z * samples_x() + x


## True when the erase-mask sample nearest to world XZ `world_xz` is erased. A point off
## the map, or any point when there is no mask, is not erased.
func is_erased(world_xz: Vector2) -> bool:
	if erase_mask.size() != sample_count():
		return false
	var sample := world_to_sample(world_xz).round()
	if sample.x < 0 or sample.y < 0 or sample.x >= samples_x() or sample.y >= samples_z():
		return false
	return erase_mask[sample_index(int(sample.x), int(sample.y))] > ERASE_THRESHOLD


## A keep-predicate for GLB scatter rows, `func(origin: Vector3) -> bool`, that drops the
## instances whose origin falls on an erased sample (is_erased of its X and Z), or an
## empty Callable when the mask erases nothing, so a caller can skip filtering entirely.
## Origins are in the GLB-root frame, which is the document's frame: a document that
## dresses a map.glb sits under the same LevelMap, centered on the same origin.
func erase_filter() -> Callable:
	if erase_mask.size() != sample_count():
		return Callable()
	var any_erased := false
	for value in erase_mask:
		if value > ERASE_THRESHOLD:
			any_erased = true
			break
	if not any_erased:
		return Callable()
	# The same arithmetic as is_erased(), hoisted: this runs once per scatter row.
	var mask := erase_mask
	var half := extent_m() * 0.5
	var step := sample_step()
	var width := samples_x()
	var depth := samples_z()
	return func(origin: Vector3) -> bool:
		var x := roundi((origin.x + half.x) / step.x)
		var z := roundi((origin.z + half.y) / step.y)
		if x < 0 or z < 0 or x >= width or z >= depth:
			return true
		return mask[z * width + x] <= ERASE_THRESHOLD


## Byte index of entry `entry` of sample `sample` in plane `plane` (SURFACE_INDEX_PLANE or
## SURFACE_WEIGHT_PLANE) of surface_weights, for a grid of `count` samples (see the
## header). Static so brush loops can hoist sample_count().
static func surface_offset(sample: int, entry: int, plane: int, count: int) -> int:
	return plane * count * SURFACE_CHANNELS + sample * SURFACE_CHANNELS + entry


## True when the painted surfaces are allocated and sized for the sample grid.
func has_surface_entries() -> bool:
	return not surface_ids.is_empty() and surface_weights.size() == sample_count() * SURFACE_BYTES


## `slot`'s weight 0..255 at sample `sample`: its entry's weight, 0 when the sample has no
## entry for it, there are no painted surfaces, or the slot is not in use.
func surface_weight(sample: int, slot: int) -> int:
	if not surface_slot_ok(slot):
		return 0
	return surface_weight_in(sample, slot, sample_count())


## True when `slot` is in use and the painted surfaces are sized for the grid: what
## surface_weight and set_surface_weight check at every call, for a whole-map loop to check
## once before it calls their `_in` forms.
func surface_slot_ok(slot: int) -> bool:
	return slot >= 0 and slot < surface_ids.size() and has_surface_entries()


## surface_weight inside a whole-map loop that checked surface_slot_ok(`slot`) and holds
## `count` = sample_count(): the same read without the per-sample checks and size reads (the
## new-map recipe made about 0.4 M of them at 320 ft, perfaudit sysopen).
func surface_weight_in(sample: int, slot: int, count: int) -> int:
	var at := sample * SURFACE_CHANNELS
	var weights_at := count * SURFACE_CHANNELS + at
	for e in SURFACE_ENTRIES:
		var weight := surface_weights[weights_at + e]
		if weight != 0 and surface_weights[at + e] == slot:
			return weight
	return 0


## Paints `slot` to `value` (clamped to 0..255) at sample `sample`. When the entries would
## then sum past 255 the others are scaled down to fit, so the newest paint wins, as it
## does over automatic ground; when the sample already holds SURFACE_ENTRIES other
## surfaces, the weakest is dropped (its weight returns to the automatic ground). A value
## of 0 removes the slot's entry. Does nothing for a slot not in use.
func set_surface_weight(sample: int, slot: int, value: int) -> void:
	if not surface_slot_ok(slot):
		return
	set_surface_weight_in(sample, slot, value, sample_count())


## set_surface_weight inside a whole-map loop that checked surface_slot_ok(`slot`) and holds
## `count` = sample_count() (see surface_weight_in).
@warning_ignore("integer_division")
func set_surface_weight_in(sample: int, slot: int, value: int, count: int) -> void:
	var target := clampi(value, 0, 255)
	var entries := SurfaceEntries.read_sample(surface_weights, sample, count)
	var indices: PackedInt32Array = entries[0]
	var weights: PackedInt32Array = entries[1]
	var mine := indices.find(slot)
	if mine >= 0:
		indices.remove_at(mine)
		weights.remove_at(mine)
	elif target > 0 and indices.size() >= SURFACE_ENTRIES:
		# read_sample() returns the entries high to low: the last is the weakest.
		indices.resize(SURFACE_ENTRIES - 1)
		weights.resize(SURFACE_ENTRIES - 1)
	var others := 0
	for w in weights:
		others += w
	if others + target > 255:
		var room := 255 - target
		for e in weights.size():
			weights[e] = weights[e] * room / others
	if target > 0:
		indices.append(slot)
		weights.append(target)
	SurfaceEntries.write_sample(surface_weights, sample, count, indices, weights)


## A copy of plane `plane` of surface_weights (SURFACE_INDEX_PLANE: the indices,
## SURFACE_WEIGHT_PLANE: the weights; RGBA8 pixel data ready for Image.create_from_data);
## empty when there are no painted surfaces.
func surface_plane(plane: int) -> PackedByteArray:
	if surface_weights.is_empty():
		return PackedByteArray()
	var size := sample_count() * SURFACE_CHANNELS
	return surface_weights.slice(plane * size, (plane + 1) * size)


## The slot painting `surface` uses: its existing slot, else a new one (allocating the
## entries for the first) while fewer than `limit` are listed, else the first slot with no
## weight anywhere, renamed. -1 when `surface` is empty or all `limit` slots hold paint.
## `limit` defaults to PAINT_SURFACE_LIMIT, every slot the renderer draws.
func ensure_surface(surface: String, limit: int = PAINT_SURFACE_LIMIT) -> int:
	if surface == "":
		return -1
	var existing := surface_ids.find(surface)
	if existing >= 0:
		return existing
	if surface_ids.size() < mini(limit, MAX_SURFACES):
		if surface_weights.is_empty():
			surface_weights.resize(sample_count() * SURFACE_BYTES)
		surface_ids.append(surface)
		return surface_ids.size() - 1
	var used := used_surface_slots()
	for slot in surface_ids.size():
		if used[slot] == 0:
			surface_ids[slot] = surface
			return slot
	return -1


## True when `slot` has no weight at any sample (or is not in use). Read by tests.
func surface_slot_unused(slot: int) -> bool:
	if slot < 0 or slot >= surface_ids.size() or not has_surface_entries():
		return true
	return used_surface_slots()[slot] == 0


## One byte per slot of surface_ids: 1 when an entry of that slot has weight somewhere.
## One pass over the entries (SurfaceEntries.used_slots).
func used_surface_slots() -> PackedByteArray:
	if not has_surface_entries():
		var none := PackedByteArray()
		none.resize(surface_ids.size())
		return none
	return SurfaceEntries.used_slots(surface_weights, sample_count(), surface_ids.size())


## Drops trailing slots with no paint (no index moves), and the entries with the last
## slot.
func trim_unused_surfaces() -> void:
	var used := used_surface_slots()
	var keep := surface_ids.size()
	while keep > 0 and used[keep - 1] == 0:
		keep -= 1
	if keep < surface_ids.size():
		surface_ids.resize(keep)
	if surface_ids.is_empty():
		surface_weights = PackedByteArray()


## The water body with id `body_id`, or null.
func water_body(body_id: int) -> WaterBody:
	for body in water_bodies:
		if body.id == body_id:
			return body
	return null


## The id a new water body gets: one past the highest in use, else the lowest free id
## (so ids stay stable: an existing body's id never changes); -1 when the document already
## holds MAX_WATER_BODIES bodies.
func next_water_id() -> int:
	if water_bodies.size() >= MAX_WATER_BODIES:
		return -1
	var used := {}
	var highest := 0
	for body in water_bodies:
		used[body.id] = true
		highest = maxi(highest, body.id)
	if highest < WaterBody.MAX_ID:
		return highest + 1
	for candidate in range(1, WaterBody.MAX_ID + 1):
		if not used.has(candidate):
			return candidate
	return -1


## The crossing with id `crossing_id`, or null.
func crossing(crossing_id: int) -> Crossing:
	for entry in crossings:
		if entry.id == crossing_id:
			return entry
	return null


## The id a new crossing gets: one past the highest in use, else the lowest free id; -1 when
## the document already holds MAX_CROSSINGS crossings.
func next_crossing_id() -> int:
	if crossings.size() >= MAX_CROSSINGS:
		return -1
	var used := {}
	var highest := 0
	for entry in crossings:
		used[entry.id] = true
		highest = maxi(highest, entry.id)
	if highest < Crossing.MAX_ID:
		return highest + 1
	for candidate in range(1, Crossing.MAX_ID + 1):
		if not used.has(candidate):
			return candidate
	return -1


## The wall with id `wall_id`, or null.
func wall(wall_id: int) -> Wall:
	for entry in walls:
		if entry.id == wall_id:
			return entry
	return null


## The id a new wall gets: one past the highest in use, else the lowest free id; -1 when the
## document already holds MAX_WALLS walls.
func next_wall_id() -> int:
	if walls.size() >= MAX_WALLS:
		return -1
	var used := {}
	var highest := 0
	for entry in walls:
		used[entry.id] = true
		highest = maxi(highest, entry.id)
	if highest < Wall.MAX_ID:
		return highest + 1
	for candidate in range(1, Wall.MAX_ID + 1):
		if not used.has(candidate):
			return candidate
	return -1


## The settlement with id `settlement_id`, or null.
func settlement(settlement_id: int) -> Settlement:
	for entry in settlements:
		if entry.id == settlement_id:
			return entry
	return null


## The settlement that dresses street `wall_id`, or null.
func settlement_of_street(wall_id: int) -> Settlement:
	for entry in settlements:
		if entry.source == wall_id and wall_id > 0:
			return entry
	return null


## The id a new settlement gets (the lowest free), or -1 when the document holds MAX_SETTLEMENTS.
func next_settlement_id() -> int:
	if settlements.size() >= MAX_SETTLEMENTS:
		return -1
	var used := {}
	for entry in settlements:
		used[entry.id] = true
	for candidate in range(1, Settlement.MAX_ID + 1):
		if not used.has(candidate):
			return candidate
	return -1


## The structure with id `structure_id`, or null.
func structure(structure_id: int) -> Structure:
	for entry in structures:
		if entry.id == structure_id:
			return entry
	return null


## The id a new structure gets: one past the highest in use, else the lowest free id; -1 when
## the document already holds MAX_STRUCTURES structures.
func next_structure_id() -> int:
	if structures.size() >= MAX_STRUCTURES:
		return -1
	var used := {}
	var highest := 0
	for entry in structures:
		used[entry.id] = true
		highest = maxi(highest, entry.id)
	if highest < Structure.MAX_ID:
		return highest + 1
	for candidate in range(1, Structure.MAX_ID + 1):
		if not used.has(candidate):
			return candidate
	return -1


## The enterable building record with id `building_id`, or an empty Dictionary.
func building(building_id: int) -> Dictionary:
	for entry in buildings:
		if int(entry.get("id", -1)) == building_id:
			return entry
	return {}


## The id a new enterable building gets, or -1 when the document holds MAX_BUILDINGS.
func next_building_id() -> int:
	if buildings.size() >= MAX_BUILDINGS:
		return -1
	var used := {}
	var highest := 0
	for entry in buildings:
		var eid := int(entry.get("id", 0))
		used[eid] = true
		highest = maxi(highest, eid)
	if highest < 65535:
		return highest + 1
	for candidate in range(1, 65536):
		if not used.has(candidate):
			return candidate
	return -1


## Whole rows across every asset of `rows_by_asset` (scatter or props).
@warning_ignore("integer_division")
static func row_count(rows_by_asset: Dictionary[String, PackedFloat32Array]) -> int:
	var total := 0
	for asset_id in rows_by_asset:
		total += rows_by_asset[asset_id].size() / ROW_STRIDE
	return total


## True when the document holds a non-empty 1-bit terrain hole mask matching its grid.
func has_holes() -> bool:
	return not hole_mask.is_empty() and hole_mask.size() == (sample_count() + 7) >> 3


## True when sample index `idx` is masked as a terrain hole.
func is_hole_index(idx: int) -> bool:
	if not has_holes() or idx < 0 or idx >= sample_count():
		return false
	return ((hole_mask[idx >> 3] >> (idx & 7)) & 1) != 0


## True when sample (x, z) is masked as a terrain hole.
func is_hole(x: int, z: int) -> bool:
	if not has_holes() or x < 0 or z < 0 or x >= samples_x() or z >= samples_z():
		return false
	return is_hole_index(sample_index(x, z))


## Sets sample (x, z) in the 1-bit hole mask (allocating the packed array on first cut).
func set_hole(x: int, z: int, on: bool) -> void:
	if x < 0 or z < 0 or x >= samples_x() or z >= samples_z():
		return
	var need := (sample_count() + 7) >> 3
	if hole_mask.size() != need:
		if not on:
			return
		hole_mask.resize(need)
		hole_mask.fill(0)
	var idx := sample_index(x, z)
	var byte_idx := idx >> 3
	var mask := 1 << (idx & 7)
	if on:
		hole_mask[byte_idx] |= mask
	else:
		hole_mask[byte_idx] &= ~mask
