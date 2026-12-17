class_name NewMap
extends RefCounted

## The documents authoring mode starts from: a new map of a chosen size and starting
## biome, and the empty dressing layer over a Blender-made map.glb. Pure (no nodes, no
## files); the palette is read, never written.
##
## Starting cover. A starting biome does two things. It sets the base ground surface (the
## biome's ground_surface, so a forest starts on forest floor, not gray), and it paints the
## biome's masks with a gentle, uneven cover so the map opens already looking like a place:
## denser groves toward the edges, an open glade in the middle where a battle happens, and
## noise-shaped copses and clearings between, never a uniform carpet. The painted density is
## what the generator scales every species by, so the cover is sparse where it is low and a
## brush stroke over it adds to a living map instead of an empty one. Everything is derived
## from the map seed, so the same seed gives the same map.

## Map size choices in feet; one grid cell is 5 ft, so these are 20, 30 and 40 cells, even
## counts that keep grid lines on the origin.
const SIZES_FT: Array[int] = [100, 150, 200]
const DEFAULT_SIZE_FT := 100
const FEET_PER_CELL := 5.0
## A custom map is width x depth in whole 5 ft squares. Up to RECOMMENDED_MAX_FT a side the
## builder's whole-map view stays near the 200 ft one's cost; past it the New map screen
## says the map is big (it plays the same at the table, but opens, saves and shows whole
## more slowly while built); MAX_FT is the document format's limit (MapDocument
## MAX_SIZE_CELLS squares), where the field stops.
const RECOMMENDED_MAX_FT := 250
const MAX_FT := MapDocument.MAX_SIZE_CELLS * 5
const MIN_FT := MapDocument.MIN_SIZE_CELLS * 5
## Base surface of a map started from bare ground (no starting biome).
const BARE_SURFACE := "grass"
## The id NewMapDialog uses for its "Bare ground" tile.
const BARE_BIOME := ""
## Name of a map created in authoring until the author names it.
const DEFAULT_NAME := "Untitled map"

## Starting cover: painted density at the center and at the edge (0..1), how far noise may
## move it either way, the noise feature size in meters (about the size of a copse at the
## game camera), and the density below which a sample is left unpainted (a real clearing).
const COVER_CENTER_DENSITY := 0.14
const COVER_EDGE_DENSITY := 0.6
const COVER_NOISE_AMPLITUDE := 0.32
const COVER_FEATURE_M := 12.0
const COVER_MIN_DENSITY := 0.05
## Where the edge groves begin and reach full density, as a fraction of the way from the
## center to the edge (a rounded-square distance, so corners are not favored).
const COVER_GLADE_RADIUS := 0.35
const COVER_EDGE_RADIUS := 0.95
## A line glade's near bank (glade_density) counts whole once its direction from the line has
## this dot with the camera's direction (cos 45 degrees, less a margin).
const GLADE_NEAR_FULL_DOT := 0.65
## A big or long map's cover (LandformGrowth): the noise's feature size grows by this share
## at full room; a clearing (clearing_density) is open within CLEARING_INNER of its radius, at
## most CLEARING_OPEN_SHARE of the glade's density there, its outline warped by CLEARING_WARP.
const COVER_FEATURE_GROWTH := 0.5
const CLEARING_INNER := 0.55
const CLEARING_OPEN_SHARE := 0.5
const CLEARING_WARP := 0.25
## The cover's feather at the map edge (play shows the whole map, and a grassland's tall
## grass would stop dead along it in a straight line): the cover thins to none
## over EDGE_FEATHER_SHARE of the shorter half extent inside the edge (within
## EDGE_FEATHER_MIN_M..EDGE_FEATHER_MAX_M), the band's depth pushed in and out by
## EDGE_FEATHER_WOBBLE by the cover noise read at twice its feature size (EDGE_WOBBLE_OFFSET
## away), so the scatter ends in a ragged fringe that runs out onto the skirt's bare ground.
## Trees answer the density late (ScatterPlan.DENSITY_RESPONSE), so the groves keep their
## edge and the ground cover thins first. A quarter of the half extent (8-12 m from 200 ft):
## at a tenth (2-6 m) the forest runs almost to the edge and stops on a thin brown rim; the
## band is greened (LandformPlacement.paint_sparse) and the ground accents shrink away in it
## (the ground shader's accent_edge_m).
const EDGE_FEATHER_SHARE := 0.25
const EDGE_FEATHER_MIN_M := 3.0
const EDGE_FEATHER_MAX_M := 12.0
const EDGE_FEATHER_WOBBLE := 0.6
const EDGE_WOBBLE_OFFSET := Vector2(911.0, -517.0)
## A landform's wood (wood_density; the Hilltop's and the Lakeshore's per-seed cover): the
## groves' density over the glade's is kept by `density`, and on the side away from `side`
## by a further 1 - `lean`, eased across WOOD_LEAN_SPAN of the half extent either side of
## the middle.
const WOOD_LEAN_SPAN := 0.6


static func cells_for_feet(feet: int) -> int:
	return roundi(float(feet) / FEET_PER_CELL)


## The size in cells of a map `width_ft` by `depth_ft` (whole squares, rounded); a depth of 0
## or less means a square map.
static func size_cells(width_ft: int, depth_ft: int = 0) -> Vector2i:
	var depth := depth_ft if depth_ft > 0 else width_ft
	return Vector2i(cells_for_feet(width_ft), cells_for_feet(depth))


## Why a map `width_ft` by `depth_ft` (0: square) cannot be made, in one sentence, or "" when
## it can: each side, in whole 5 ft squares, must be MIN_FT to MAX_FT.
static func size_error(width_ft: int, depth_ft: int = 0) -> String:
	if MapDocument.size_in_range(size_cells(width_ft, depth_ft)):
		return ""
	return "A map side must be %d to %d ft." % [MIN_FT, MAX_FT]


## A new map `size_ft` feet wide (X) and `depth_ft` deep (Z; 0 or less: square). With a
## starting biome (a palette biome id), the base surface is that biome's ground surface and
## the starting cover is painted into its masks; with BARE_BIOME (or a biome the palette
## lacks) it is BARE_SURFACE and unpainted. With `prims` (LandformPrims' script, any
## landform, Flat included), or with a `landform` other than StartingLandform.FLAT while the
## core's library is built (NewMapBuild.landform_prims), the recipe's shape becomes a terrain
## section and the heights, water and crossings are its derive's (LandformPrims.apply), and
## the glade is centered on its stage. Without the library a landform is not drawn (New map is
## refused then). The thin cover and the edge band are then greened
## (LandformPlacement.paint_sparse). The scatter rows are left empty:
## they are generated from the masks once the map is shown. An enclosed biome
## (PaletteLibrary.is_enclosed) ignores the landform: its map is the biome's floor surface on a
## plain terrain section (LandformPrims.shape with no form and no water), with no cover painted.
## A size size_error() refuses gives null, with the error pushed.
static func create(
	size_ft: int,
	biome_id: String,
	seed_value: int,
	root: String = PaletteLibrary.DEFAULT_ROOT,
	landform: String = StartingLandform.FLAT,
	depth_ft: int = 0,
	prims: GDScript = null
) -> MapDocument:
	var refusal := size_error(size_ft, depth_ft)
	if refusal != "":
		push_error("NewMap: " + refusal)
		return null
	var biome := PaletteLibrary.biome(biome_id, root) if biome_id != BARE_BIOME else {}
	var surface: String = biome.get("ground_surface", "")
	if surface == "":
		surface = BARE_SURFACE
	var doc := MapDocument.create_flat(
		size_cells(size_ft, depth_ft), surface, PaletteLibrary.palette_version(root), seed_value
	)
	if PaletteLibrary.is_enclosed(biome):
		# An enclosed place starts flat, dry and bare on its floor surface: the rock block and its
		# rooms are drawn over it once the map is open (AuthoringController, RoomEditor.start_floor),
		# and the rock needs a terrain section to stand on.
		if prims == null:
			prims = NewMapBuild.landform_prims()
		if prims != null:
			prims.call("shape", doc, [], [])
		return doc
	var stage := Vector2.ZERO
	var glade := {}
	var clearings: Array = []
	var wood := {}
	if prims == null and landform != StartingLandform.FLAT:
		prims = NewMapBuild.landform_prims()
	if prims != null:
		# `prims` is LandformPrims (loaded by path, called by name: naming it would load the
		# terraform scripts at start-up): the recipe's shape as terrain primitives, derived before
		# the cover is painted.
		var shaped: Dictionary = prims.call("apply", landform, doc, seed_value, biome_id, root)
		stage = shaped.get("stage", Vector2.ZERO)
		glade = shaped.get("glade", {})
		clearings = shaped.get("clearings", [])
		wood = shaped.get("wood", {})
	if not biome.is_empty():
		paint_starting_cover(doc, biome_id, stage, glade, clearings, wood)
		LandformPlacement.paint_sparse(doc, biome_id, root)
	return doc


## The ground-layer surfaces a map made from `spec` (from_spec's keys) binds, known before its
## recipe runs: AuthoredTerrain.layer_surfaces of a stand-in with create()'s base surface and
## biome and no water (what the recipe paints or carves is asked for once it has run). An open
## starts baking them while the recipe runs on its worker. Empty for the biome
## designer's proving ground.
static func planned_surfaces(
	spec: Dictionary, root: String = PaletteLibrary.DEFAULT_ROOT
) -> PackedStringArray:
	if String(spec.get("proving_ground", "")) != "":
		return PackedStringArray()
	var biome_id := String(spec.get("biome_id", BARE_BIOME))
	var biome := PaletteLibrary.biome(biome_id, root) if biome_id != BARE_BIOME else {}
	var stand_in := MapDocument.new()
	stand_in.base_surface = String(biome.get("ground_surface", ""))
	if stand_in.base_surface == "":
		stand_in.base_surface = BARE_SURFACE
	if not biome.is_empty():
		stand_in.biome_ids = PackedStringArray([biome_id])
	# By path: naming AuthoredTerrain would put the terrain and authoring code on the start-up graph.
	var terrain: Variant = load("res://scenes/terrain/authored_terrain.gd")
	return terrain.layer_surfaces(stand_in, root)


## Whether new-map `spec` (from_spec's keys) starts an enclosed place: its biome is tagged
## enclosed (PaletteLibrary.is_enclosed). Such a map is flat with no water and no cover, opens
## filled with rock on the Rooms tab, and is drawn in RenderStyle.ENCLOSED_MOOD.
static func is_enclosed_spec(spec: Dictionary, root: String = PaletteLibrary.DEFAULT_ROOT) -> bool:
	var biome_id := String(spec.get("biome_id", BARE_BIOME))
	if biome_id == BARE_BIOME or String(spec.get("proving_ground", "")) != "":
		return false
	return PaletteLibrary.is_enclosed(PaletteLibrary.biome(biome_id, root))


## create() from the new-map spec NewMapDialog emits and AuthoringController opens:
## {"size_ft" (the width), "depth_ft", "biome_id", "seed", "landform"}, each optional
## (DEFAULT_SIZE_FT, the width, BARE_BIOME, a fresh random_seed(), StartingLandform.FLAT), and
## "prims" (create()'s `prims`; NewMapBuild sets it while the core's library is built).
static func from_spec(spec: Dictionary, root: String = PaletteLibrary.DEFAULT_ROOT) -> MapDocument:
	# The biome designer's map (ProvingGround): "proving_ground" is the palette biome id.
	if String(spec.get("proving_ground", "")) != "":
		return ProvingGround.build(
			String(spec["proving_ground"]),
			{"root": root, "seed": int(spec.get("seed", ProvingGround.SEED))}
		)
	return create(
		int(spec.get("size_ft", DEFAULT_SIZE_FT)),
		String(spec.get("biome_id", BARE_BIOME)),
		int(spec.get("seed", random_seed())),
		root,
		String(spec.get("landform", StartingLandform.FLAT)),
		int(spec.get("depth_ft", 0)),
		spec.get("prims") as GDScript
	)


## The loading line while a map opens from `spec` (empty for a map that is not new): a
## landform other than Flat is named ("Shaping the valley..."); anything else is "Building
## the map...".
static func opening_status(spec: Dictionary) -> String:
	if String(spec.get("proving_ground", "")) != "":
		return "Setting up the proving ground..."
	var kind := String(spec.get("landform", StartingLandform.FLAT))
	if kind == StartingLandform.FLAT or not StartingLandform.NAMES.has(kind):
		return "Building the map..."
	return "Shaping the %s..." % String(StartingLandform.NAMES[kind]).to_lower()


## Paints `biome_id` over the whole document with the starting cover (see the header),
## replacing any biome masks it had. The glade is centered on `center` (map XZ meters; a
## landform's stage): the groves still grow toward the map's edges, so a stage near one
## side simply shifts the glade there. A landform may shape the glade instead (`glade`, the
## recipe's {"line": PackedVector2Array, "half_width", "rise", and optionally "near",
## "near_open", "near_edge"}; the Valley's floor): the glade is then the ground within
## `half_width` of the line, the groves come back over the next `rise` meters, and the bank
## facing the camera stays thinner (glade_density). `clearings` ([{"at", "radius"}], a big
## or long map's meadows and tarn shores, LandformGrowth) open more ground
## (clearing_density). On a map with room (LandformGrowth.room) the copses and clearings of
## the cover noise grow by up to COVER_FEATURE_GROWTH, so a big map's forest keeps a few bold
## shapes instead of finer noise. A landform's `wood` (wood_density) thins its groves by the
## seed. Every map's cover feathers out at its edge (edge_feather).
static func paint_starting_cover(
	doc: MapDocument,
	biome_id: String,
	center: Vector2 = Vector2.ZERO,
	glade: Dictionary = {},
	clearings: Array = [],
	wood: Dictionary = {}
) -> void:
	var count := doc.sample_count()
	var slots := PackedByteArray()
	var density := PackedByteArray()
	slots.resize(count)
	density.resize(count)
	var noise := cover_noise(doc)
	var half := doc.extent_m() * 0.5
	var feather := edge_feather_m(half)
	var feather_reach := feather * (1.0 + EDGE_FEATHER_WOBBLE)
	var line: PackedVector2Array = glade.get("line", PackedVector2Array())
	# The grid read once, not per sample (sample_to_world and sample_index, same arithmetic).
	var sx := doc.samples_x()
	var step := doc.sample_step()
	for z in doc.samples_z():
		for x in sx:
			var world := Vector2(x, z) * step - half
			var noise_value := noise.get_noise_2d(world.x, world.y)
			var value := (
				glade_density(world, glade, noise_value)
				if line.size() >= 2
				else starting_density(world - center, half, noise_value)
			)
			if not clearings.is_empty():
				value = clearing_density(world, clearings, value, noise_value)
			if not wood.is_empty():
				value = wood_density(value, world, half, wood)
			if minf(half.x - absf(world.x), half.y - absf(world.y)) < feather_reach:
				value *= edge_keep(world, half, feather, noise)
				value = value if value >= COVER_MIN_DENSITY else 0.0
			var byte := roundi(value * 255.0)
			var index := z * sx + x
			density[index] = byte
			slots[index] = 1 if byte > 0 else 0
	doc.biome_ids = PackedStringArray([biome_id])
	doc.biome_slots = slots
	doc.biome_density = density


## The starting cover density (0..1) at world XZ `world` on a map of half extent `half`,
## given the cover noise there (-1..1). Pure.
static func starting_density(world: Vector2, half: Vector2, noise_value: float) -> float:
	var u := absf(world.x) / maxf(half.x, 0.001)
	var v := absf(world.y) / maxf(half.y, 0.001)
	# Rounded-square distance from the center: 0 at the center, 1 at an edge midpoint.
	var reach := pow(pow(u, 4.0) + pow(v, 4.0), 0.25)
	return _cover_value(smoothstep(COVER_GLADE_RADIUS, COVER_EDGE_RADIUS, reach), noise_value)


## The starting cover density (0..1) of a line glade at `distance` meters from its
## line: the glade's density within `half_width`, rising over the next `rise` meters to
## `edge_max` of the way to the groves' density (1: the groves'), plus the cover noise
## (-1..1). Pure.
static func line_density(
	distance: float, half_width: float, rise: float, noise_value: float, edge_max: float = 1.0
) -> float:
	var edge := smoothstep(half_width, half_width + maxf(rise, 0.001), distance)
	return _cover_value(edge * edge_max, noise_value)


## The starting cover density (0..1) at map point `world` under a line glade `glade` (the
## recipe's {"line", "half_width", "rise"}, optionally "near", "near_open", "near_cap" and
## "near_edge"), given the cover noise there. On the bank facing `near` (the direction toward
## the camera, StartingLandform.NEAR) the glade reaches `near_open` meters further, that band
## held at most at `near_cap` whatever the noise, and the groves beyond come back only to
## `near_edge` of their density, each in proportion to how squarely the bank
## faces `near` (fully from GLADE_NEAR_FULL_DOT on, so a bank 45 degrees off the camera
## counts whole), so trees on the camera-side slope do not stand between the camera and the
## glade (the Valley's near bank). Pure.
static func glade_density(world: Vector2, glade: Dictionary, noise_value: float) -> float:
	var line: PackedVector2Array = glade.line
	var near_at := StartingLandform.nearest_on(line, world)
	var facing := 0.0
	var near: Vector2 = glade.get("near", Vector2.ZERO)
	if near != Vector2.ZERO and near_at.x > 1e-3:
		var k := int(near_at.z)
		var q := Geometry2D.get_closest_point_to_segment(world, line[k], line[k + 1])
		facing = smoothstep(0.0, GLADE_NEAR_FULL_DOT, (world - q).normalized().dot(near))
	var half_width := float(glade.half_width)
	var open := half_width + float(glade.get("near_open", 0.0)) * facing
	var value := line_density(
		near_at.x,
		open,
		float(glade.rise),
		noise_value,
		lerpf(1.0, float(glade.get("near_edge", 1.0)), facing)
	)
	if near_at.x > half_width and near_at.x <= open:
		# The near band: the cover noise would otherwise raise copses of tall trees in it.
		value = minf(value, lerpf(1.0, float(glade.get("near_cap", 1.0)), facing))
		value = value if value >= COVER_MIN_DENSITY else 0.0
	return value


## The cover density `value` at map point `world` opened by `clearings` ([{"at", "radius"}],
## LandformGrowth's meadows and tarn shores): within CLEARING_INNER of a clearing's radius it
## is at most CLEARING_OPEN_SHARE of the glade's density, easing back to `value` at the
## radius, the outline pushed in and out by the cover noise (`noise_value`, CLEARING_WARP of
## the radius) so it is not a circle. Pure.
static func clearing_density(
	world: Vector2, clearings: Array, value: float, noise_value: float
) -> float:
	for clearing: Dictionary in clearings:
		var radius := maxf(float(clearing.radius), 1e-3)
		var reach := world.distance_to(clearing.at) / radius + noise_value * CLEARING_WARP
		var open := lerpf(
			COVER_CENTER_DENSITY * CLEARING_OPEN_SHARE, 1.0, smoothstep(CLEARING_INNER, 1.0, reach)
		)
		value = minf(value, open)
	return value if value >= COVER_MIN_DENSITY else 0.0


## The share of the cover kept at map point `world` on a map of half extent `half` (see
## EDGE_FEATHER_SHARE): all of it from `width` inside the edge, that depth stretched by
## EDGE_FEATHER_WOBBLE times `wobble` (-1..1), easing to none at the edge. Pure.
static func edge_feather(world: Vector2, half: Vector2, width: float, wobble: float) -> float:
	var inside := minf(half.x - absf(world.x), half.y - absf(world.y))
	return smoothstep(0.0, width * (1.0 + EDGE_FEATHER_WOBBLE * wobble), inside)


## The depth (meters) of the cover's edge feather on a map of half extent `half`.
static func edge_feather_m(half: Vector2) -> float:
	return clampf(
		minf(half.x, half.y) * EDGE_FEATHER_SHARE, EDGE_FEATHER_MIN_M, EDGE_FEATHER_MAX_M
	)


## edge_feather at map point `world` with its wobble read from `noise` (cover_noise) as the
## starting cover reads it, so LandformPlacement.paint_sparse greens the same ragged band.
static func edge_keep(world: Vector2, half: Vector2, width: float, noise: FastNoiseLite) -> float:
	var at := world * 0.5 + EDGE_WOBBLE_OFFSET
	return edge_feather(world, half, width, noise.get_noise_2d(at.x, at.y))


## The starting cover's noise on `doc`: its seed, its feature size grown with the room.
static func cover_noise(doc: MapDocument) -> FastNoiseLite:
	return _cover_noise(
		doc.map_seed, COVER_FEATURE_M * (1.0 + COVER_FEATURE_GROWTH * LandformGrowth.room(doc))
	)


## The cover density `value` at map point `world` (half extent `half`) under a landform's
## `wood` ({"density", optionally "side" and "lean"}; see WOOD_LEAN_SPAN): only the groves'
## density over the glade's (COVER_CENTER_DENSITY) is thinned, so an open wood still carries
## the glade's ground cover. Pure.
static func wood_density(value: float, world: Vector2, half: Vector2, wood: Dictionary) -> float:
	var keep := float(wood.get("density", 1.0))
	var side: Vector2 = wood.get("side", Vector2.ZERO)
	if side != Vector2.ZERO:
		var toward := world.dot(side) / maxf(minf(half.x, half.y), 1e-3)
		var gather := smoothstep(-WOOD_LEAN_SPAN, WOOD_LEAN_SPAN, toward)
		keep *= lerpf(1.0 - float(wood.get("lean", 0.0)), 1.0, gather)
	var floor_value := minf(value, COVER_CENTER_DENSITY)
	var out := lerpf(floor_value, value, clampf(keep, 0.0, 1.0))
	return out if out >= COVER_MIN_DENSITY else 0.0


## The cover density for `edge` (0 the glade, 1 the groves) and the noise there.
static func _cover_value(edge: float, noise_value: float) -> float:
	var value := lerpf(COVER_CENTER_DENSITY, COVER_EDGE_DENSITY, edge)
	value += noise_value * COVER_NOISE_AMPLITUDE
	value = clampf(value, 0.0, 1.0)
	return value if value >= COVER_MIN_DENSITY else 0.0


static func _cover_noise(seed_value: int, feature_m: float = COVER_FEATURE_M) -> FastNoiseLite:
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.seed = seed_value & 0x7fffffff
	noise.frequency = 1.0 / feature_m
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = 3
	return noise


## The empty dressing document for a Blender-made map whose geometry spans `local_bounds`
## (in the map root's own frame, which is the document's frame). The document is centered
## on the origin like every map document, so it is made large enough to reach the farthest
## geometry on each axis, in whole even cells, within MapDocument's size limits. No base
## surface (the GLB brings its ground) and has_base_map set.
static func create_dressing(
	local_bounds: AABB,
	seed_value: int,
	cell_size_m: float = LevelData.DEFAULT_GRID_CELL_SIZE,
	root: String = PaletteLibrary.DEFAULT_ROOT
) -> MapDocument:
	var cells := dressing_cells(local_bounds, cell_size_m)
	var doc := MapDocument.create_flat(cells, "", PaletteLibrary.palette_version(root), seed_value)
	doc.has_base_map = true
	return doc


## The size in cells of the dressing document over geometry spanning `local_bounds`: centered
## on the origin, reaching the farthest geometry on each axis, in whole even cells, within
## MapDocument's size limits. Pure.
static func dressing_cells(
	local_bounds: AABB, cell_size_m: float = LevelData.DEFAULT_GRID_CELL_SIZE
) -> Vector2i:
	var reach := Vector2(
		maxf(absf(local_bounds.position.x), absf(local_bounds.end.x)),
		maxf(absf(local_bounds.position.z), absf(local_bounds.end.z))
	)
	return Vector2i(_even_cells(reach.x, cell_size_m), _even_cells(reach.y, cell_size_m))


static func _even_cells(half_extent_m: float, cell_size_m: float) -> int:
	var cells := ceili(2.0 * half_extent_m / cell_size_m)
	cells += cells % 2
	return clampi(cells, 2, MapDocument.MAX_SIZE_CELLS)


## A fresh map seed. Kept within 31 bits: the ground shader's breakup seed and FastNoiseLite
## both take a 32-bit int, and MapDocumentIO writes the seed as a JSON number.
static func random_seed() -> int:
	return randi() & 0x7fffffff
