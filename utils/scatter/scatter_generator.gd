class_name ScatterGenerator
extends RefCounted

## Turns a palette biome and a painted density field into scatter rows: palette asset id ->
## flat [lx, ly, lz, qx, qy, qz, qw, sx, sy, sz] rows (Y-up, MapDocument.ROW_STRIDE floats
## each), for the instances whose origin lies in a given set of 10 m chunk cells
## (ScatterChunker.CHUNK_SIZE_WORLD_UNITS) and inside the map bounds. Pure statics; the
## only state is a per-call memo that dies with the call. Species rules are the palette
## contract (docs/ASSET_PIPELINE.md section 9); the look being matched is treecube's
## Geoscatter presets (treecube/geoscatter.py). ScatterPlan decides how each species is
## sampled and how dense its candidates must be; this class evaluates candidates.
##
## Region independence. A brush regenerates only the chunks it touched, so a chunk's rows
## must not depend on which other chunks are generated with it. Nothing here iterates in
## an order that matters: every species (or spacing group) owns a global candidate field,
## a grid of buckets each holding ScatterPlan.CANDIDATES_PER_BUCKET candidates whose
## position, priority and every later random choice come from hash(map seed, biome,
## field, bucket, index). A candidate's fate is a pure function of that field and the
## inputs, evaluated lazily and memoized, so a chunk alone, with its neighbors, or inside
## the whole map yields byte-identical rows. Exactly four candidates per bucket (not a
## Poisson count) keeps the delivered count stable at map scale while staying random
## inside a bucket.
##
## Spacing is Matern III: a candidate survives unless a surviving candidate of higher
## priority lies within the spacing. That is random sequential packing driven by a finite
## candidate intensity, so it reaches densities Matern II (drop both of a close pair)
## cannot: boreal large trees want 0.032 per m2 at 4.5 m, 93 percent of the jamming limit,
## while Matern II saturates at 0.016. The survival recursion only ever climbs to higher
## priorities, so it terminates; it runs on an explicit stack and is memoized, and it is
## evaluated the same way whichever chunk asks, which makes chunk borders seamless.
##
## Everything else thins after spacing: painted density (through the size class's response,
## ScatterPlan.DENSITY_RESPONSE: trees lead, ground cover lags), the pattern noise, slope,
## clump membership, near/avoid relations and the clearance around larger classes each give
## a keep probability, and one hashed uniform per candidate is tested against their
## product. Thinning after spacing is what makes a half-density brush deliver the share its
## response asks for (thinning the candidates instead would barely dent a saturated packing), it
## never breaks the spacing, and it matches Geoscatter, whose masks and patterns cull
## after its distribution.
##
## Species are resolved large -> ground (palette order). Relations and clearance only look
## at earlier species, and ask for their final instances near a point lazily, so a chunk
## near a border sees exactly the boulders or trees the neighboring chunk would hold.
## That laziness has a reach: repainting one chunk can change relation-driven instances
## (stones near a boulder) up to a relation's distance plus transition into the next one.

const ROW_STRIDE := 10
## Geoscatter's slope falloff (treecube SLOPE_FALLOFF_DEGREES): full density up to
## slope_max_deg, linear to none at slope_max_deg + this.
const SLOPE_FALLOFF_DEG := 10.0
## Random tilt of normal-aligned species around the ground normal, radians
## (treecube: s_rot_random_tilt_value 0.12 on every kind that is not upright).
const NORMAL_TILT_MAX_RAD := 0.12
## Clumped ground cover shrinks toward the clump edge by up to this share (treecube keeps
## Geoscatter's clump scale at 0.2 for ground cover only).
const CLUMP_SCALE_SHRINK := 0.2
## Pattern noise defaults when geoscatter_pattern lacks a value (treecube's _pattern).
const DEFAULT_NOISE_SCALE := 2.0
const DEFAULT_MAPPING_SCALE := 0.1
const DEFAULT_NOISE_DETAIL := 1.0
const DEFAULT_NOISE_CONTRAST := 2.0

const _MASK32 := 0xFFFFFFFF
## Bucket keys pack two signed bucket indices into one int.
const _BUCKET_OFFSET := 1 << 20
const _BUCKET_SPAN := 1 << 21
## Candidate record in a bucket: x, z, priority (32-bit hash), owner species, id, hash.
const _STRIDE := 6
## Salts for the independent hashed values of one candidate.
const _SALT_X := 0x68E31DA4
const _SALT_Z := 0x3C6EF372
const _SALT_PRIORITY := 0x1B56C4E9
const _SALT_OWNER := 0x5BD1E995
const _SALT_ACCEPT := 0x27D4EB2F
const _SALT_ASSET := 0x165667B1
const _SALT_YAW := 0x61C88647
const _SALT_SCALE := 0x2545F491
const _SALT_TILT := 0x4F1BBCDC
const _SALT_TILT_DIRECTION := 0x7A4D3B1F
const _SALT_RADIUS := 0x0B4E0EF3
const _SALT_CANDIDATE := 0x632BE5AB
const _SALT_NOISE := 0x2F6B1C3D
const _SALT_ANGLE := 0x3A8F05C5
## Slack over the rounding of ScatterPlan.respond (pow) between a density's ceiling and the
## density: far above an ulp, a few steps of a candidate's 32-bit uniform.
const _CEILING_SLACK := 1e-9


## Rows for `cells` of one biome. `species` is PaletteLibrary.species(biome_id) (or any
## list of the same shape, in large -> ground order); `density_at(Vector2 world xz) ->
## float` is the painted density 0..1, `height_at(Vector2) -> float` the ground height and
## `normal_at(Vector2) -> Vector3` the unit ground normal. `bounds` is the map rectangle in
## world XZ; nothing outside it is placed. Returns asset id -> flat rows; rows of one
## asset are in cell order as given, then in a fixed order inside each cell.
static func generate(
	biome_id: String,
	species: Array[Dictionary],
	density_at: Callable,
	height_at: Callable,
	normal_at: Callable,
	map_seed: int,
	cells: Array[Vector2i],
	bounds: Rect2
) -> Dictionary[String, PackedFloat32Array]:
	var cells_by_species: Array = []
	cells_by_species.resize(species.size())
	cells_by_species.fill(cells)
	return generate_species_cells(
		biome_id, species, density_at, height_at, normal_at, map_seed, cells_by_species, bounds
	)


# gdlint: disable=function-arguments-number
## generate() with its own cell list per species: `cells_by_species[s]` (an
## Array[Vector2i], possibly empty) lists the cells species s is generated for. A brush
## regenerates every species in the cells its dab touches but only the relation-driven
## ones in the halo around them (see species_reach), which is most of the saving: the
## halo species are the sparse ones. Rows of one asset come out in the order generate()
## gives; species with a shorter or missing list simply place nothing elsewhere.
## `species_density_at`, when valid, replaces `density_at`: Callable(p, ScatterGround role)
## -> float, per species' ground_role (boulders gather at cliff feet, trees keep back from
## tier faces). No rock, tree or shrub row lands in `blockers` (RockKeep.blockers_for).
## A grass mass's rows add their anchors to the caller's `anchors_out` (ScatterMass.collect).
## `density_ceiling_at`, when valid, is Callable(p, role) -> float, at least what
## species_density_at gives there (document_fields' density_ceiling_at): a candidate whose
## uniform clears the response to it is rejected without asking species_density_at.
## Once `cancel` is posted (canceled()) generation stops between rows of buckets and hands back
## what it has; the caller drops it.
## `wet_at`, when valid, is Callable(p) -> shore weight 0..1 for the `wet` response axis (else 0);
## `water_dist_at` Callable(p) -> meters to the nearest water for `water_dist` (else the maximum).
static func generate_species_cells(
	biome_id: String,
	species: Array[Dictionary],
	density_at: Callable,
	height_at: Callable,
	normal_at: Callable,
	map_seed: int,
	cells_by_species: Array,
	bounds: Rect2,
	species_density_at: Callable = Callable(),
	blockers: PackedFloat32Array = PackedFloat32Array(),
	anchors_out: Dictionary = {},
	density_ceiling_at: Callable = Callable(),
	cancel: Semaphore = null,
	wet_at: Callable = Callable(),
	water_dist_at: Callable = Callable()
) -> Dictionary[String, PackedFloat32Array]:
	var the_plan := ScatterPlan.build(biome_id, species, map_seed)
	var ctx := _context(the_plan, density_at, height_at, normal_at, bounds)
	if species_density_at.is_valid():
		ctx["species_density_at"] = species_density_at
	if wet_at.is_valid():
		ctx["wet_at"] = wet_at
	if water_dist_at.is_valid():
		ctx["water_dist_at"] = water_dist_at
	ctx["density_ceiling_at"] = density_ceiling_at
	ctx["blockers"] = blockers
	ctx["anchors_out"] = anchors_out
	ctx["cancel"] = cancel
	var result: Dictionary[String, PackedFloat32Array] = {}
	for s in the_plan.species.size():
		if canceled(cancel):
			break
		var cells: Array[Vector2i] = []
		if s < cells_by_species.size() and cells_by_species[s] is Array:
			cells.assign(cells_by_species[s])
		if not cells.is_empty():
			_generate_species(ctx, s, cells, result)
	return result


# gdlint: enable=function-arguments-number
## True once `cancel` (a job's, or null) has been posted. Thread-safe; the post is put back, so
## every later check, here or in the caller, sees it too.
static func canceled(cancel: Semaphore) -> bool:
	if cancel == null or not cancel.try_wait():
		return false
	cancel.post()
	return true


## How far, in meters, the painted density can reach into each species' instances: an
## instance of species s at p depends on the density within species_reach(plan)[s] of p
## (plus one sample step for the bilinear lookup), and on nothing painted further away.
## Spacing, candidate positions and species choice never depend on paint, so a species
## with no relations or clearance has reach 0: only its own point matters. Otherwise the
## reach adds up along every dependency, because the instance a relation looks at has
## its own reach: avoid and near relations (distance plus transition), a clumped
## species' near relations through its parents (clump radius with jitter plus transition,
## then the relation), and clearance around larger classes. Dependencies only point to
## larger size classes, which the palette lists first; the passes repeat until nothing
## grows so a palette listed in another order still resolves (the chains are acyclic, so
## at most one pass per species). This is the "relation halo" a brush regenerates beyond
## the cells it painted.
static func species_reach(the_plan: Dictionary) -> PackedFloat32Array:
	var entries: Array = the_plan.species
	var reach := PackedFloat32Array()
	reach.resize(entries.size())
	for _pass in entries.size() + 1:
		var grew := false
		for s in entries.size():
			var r := _reach_of(the_plan, s, reach)
			if r > reach[s]:
				reach[s] = r
				grew = true
		if not grew:
			break
	return reach


## One species' reach given the current estimates for the others (see species_reach).
static func _reach_of(the_plan: Dictionary, s: int, reach: PackedFloat32Array) -> float:
	var entry: Dictionary = the_plan.species[s]
	var fields: Array = the_plan.fields
	var r := 0.0
	for relation in entry.avoid:
		r = maxf(r, relation.distance + relation.transition + reach[relation.target])
	# Clump children take near relations through their parents (ScatterClumps), whose
	# influence spreads over the clump; unclumped species take them directly.
	var through := 0.0
	if entry.clumped:
		var clump: Dictionary = entry.rule.clump
		through = clump.radius_m * (1.0 + entry.clump_jitter) + clump.transition_m
	for relation in entry.near:
		r = maxf(r, through + relation.distance + relation.transition + reach[relation.target])
	for field_index in entry.clearance:
		for owner in fields[field_index].owners:
			if owner != s:
				r = maxf(r, entry.clearance_m + reach[owner])
	return r


## generate() for one biome of a MapDocument: its density mask, heights and extent, over
## `cells`, with the palette under `palette_root`.
static func generate_for_document(
	doc: MapDocument,
	biome_id: String,
	cells: Array[Vector2i],
	palette_root: String = PaletteLibrary.DEFAULT_ROOT
) -> Dictionary[String, PackedFloat32Array]:
	var fields := document_fields(
		doc,
		biome_id,
		Rect2(),
		PackedStringArray(PaletteLibrary.surfaces_with_role("built", palette_root)),
		PackedStringArray(PaletteLibrary.surfaces_with_role("cliff", palette_root))
	)
	var cells_by_species: Array = []
	var species := PaletteLibrary.species(biome_id, palette_root)
	cells_by_species.resize(species.size())
	cells_by_species.fill(cells)
	return generate_species_cells(
		biome_id,
		species,
		fields.density_at,
		fields.height_at,
		fields.normal_at,
		doc.map_seed,
		cells_by_species,
		fields.bounds,
		fields.species_density_at,
		PackedFloat32Array(),
		{},
		fields.density_ceiling_at,
		null,
		fields.wet_at,
		fields.water_dist_at
	)


## The sampling fields generate() takes, built from a MapDocument for one biome:
## {density_at, rock_density_at, species_density_at, density_ceiling_at, height_at, normal_at,
## wet_at (the shore weight, for the `wet` response axis), water_dist_at (meters to the nearest
## water, for `water_dist`; ScatterTerrain.water_dist_sampler), bounds}. Density
## is the biome's painted density (0 where another biome or none is painted), bilinear on
## the document's sample grid, times what the ground lets grow there for a ScatterGround
## role (species_density_at(p, role), ScatterGround.species_density; density_at and
## rock_density_at are its ROLE_COVER and ROLE_ROCK), `built_surfaces` and `cliff_surfaces`
## naming the palette surfaces with role "built" and "cliff". density_ceiling_at(p, role) is at
## least species_density_at(p, role) for a bilinear sample's cost (ScatterGround.density_ceiling
## over the painted density alone), which generation asks first.
## Heights and normals follow the terrain's own triangles (triangle_height,
## triangle_normal): the rendered chunks and the collision heightfield split every quad
## on the same diagonal, and a bilinear height differs from that surface by up to
## |h00 + h11 - h10 - h01| / 4 (0.38 m on a tier step), which floated or buried plants on
## sculpted ground. Outside the map the density is 0 and heights clamp to the edge.
##
## `window` (world XZ), when it has an area, limits the density decode to the samples
## inside it plus one sample of margin; density reads 0 elsewhere. Decoding the whole
## mask is a GDScript loop over every sample (about 6 ms on a 200 ft map), which a brush
## regenerating a few cells does not need. The caller must make the window cover every
## point generation can look at: the cells plus the deepest species_reach. The rule fields
## (curvature, steepness nearby) are computed over the same samples, reading heights up to
## TerrainRules.CURVATURE_RADIUS_M beyond them.
static func document_fields(
	doc: MapDocument,
	biome_id: String,
	window: Rect2 = Rect2(),
	built_surfaces: PackedStringArray = PackedStringArray(),
	cliff_surfaces: PackedStringArray = PackedStringArray()
) -> Dictionary:
	var crop: Dictionary = doc.get_meta(&"scatter_crop", {})
	var cropped := not crop.is_empty()
	var full_cols := doc.samples_x()
	var full_rows := doc.samples_z()
	var ox := 0
	var oz := 0
	var columns := full_cols
	var rows := full_rows
	var src_slots: PackedByteArray = doc.biome_slots
	var src_density: PackedByteArray = doc.biome_density
	var src_heights: PackedFloat32Array = doc.heights
	if cropped:
		var cr: Rect2i = crop["rect"]
		ox = cr.position.x
		oz = cr.position.y
		columns = cr.size.x
		rows = cr.size.y
		src_slots = crop["biome_slots"]
		src_density = crop["biome_density"]
		src_heights = crop["heights"]
	var count := columns * rows
	var slot := doc.biome_ids.find(biome_id) + 1
	var density := PackedFloat32Array()
	density.resize(count)
	var low_g := Vector2i.ZERO
	var high_g := Vector2i(full_cols - 1, full_rows - 1)
	if window.has_area():
		var first := doc.world_to_sample(window.position).floor()
		var last := doc.world_to_sample(window.end).ceil()
		low_g = Vector2i(first).clamp(low_g, high_g)
		high_g = Vector2i(last).clamp(low_g, high_g)
	var low := (
		Vector2i(low_g.x - ox, low_g.y - oz).clamp(Vector2i.ZERO, Vector2i(columns - 1, rows - 1))
		if cropped
		else low_g
	)
	var high := (
		Vector2i(high_g.x - ox, high_g.y - oz).clamp(Vector2i.ZERO, Vector2i(columns - 1, rows - 1))
		if cropped
		else high_g
	)
	var painted := slot > 0 and src_slots.size() == count and src_density.size() == count
	if painted:
		for z in range(low.y, high.y + 1):
			for i in range(z * columns + low.x, z * columns + high.x + 1):
				if src_slots[i] == slot:
					density[i] = src_density[i] / 255.0
	var heights := src_heights
	if heights.size() != count:
		heights = PackedFloat32Array()
		heights.resize(count)
	var step := doc.sample_step()
	var half := doc.extent_m() * 0.5
	# Only a biome with paint places anything, so only then are the rule fields worth their
	# decode (DressingGround reads heights alone through biome "").
	var ground_at := Callable()
	var facts := {}
	if painted:
		var samples := Rect2i(low, high - low + Vector2i.ONE)
		ground_at = ScatterGround.sampler(
			doc, heights, samples, built_surfaces, cliff_surfaces, facts
		)
	var fringed: bool = facts.get("fringed", false)
	var wet: bool = facts.get("wet", false)
	var plain_at := func(p: Vector2) -> float:
		var at := (p + half) / step
		if at.x < 0.0 or at.y < 0.0 or at.x > full_cols - 1 or at.y > full_rows - 1:
			return 0.0
		if cropped:
			return bilinear_crop(density, columns, rows, full_cols, full_rows, ox, oz, at)
		return bilinear(density, columns, rows, at)
	var species_density_at := func(p: Vector2, role: int) -> float:
		var d: float = plain_at.call(p)
		return ScatterGround.species_density(d, ground_at.call(p, role), role) if d > 0.0 else d
	var density_ceiling_at := func(p: Vector2, role: int) -> float:
		var d: float = plain_at.call(p)
		return ScatterGround.density_ceiling(d, role, fringed, wet) if d > 0.0 else d
	var height_at := func(p: Vector2) -> float:
		if cropped:
			return triangle_height_crop(
				heights, columns, rows, full_cols, full_rows, ox, oz, (p + half) / step
			)
		return triangle_height(heights, columns, rows, (p + half) / step)
	var normal_at := func(p: Vector2) -> Vector3:
		if cropped:
			return triangle_normal_crop(
				heights, columns, rows, full_cols, full_rows, ox, oz, (p + half) / step, step
			)
		return triangle_normal(heights, columns, rows, (p + half) / step, step)
	var water_dist_at := ScatterTerrain.water_dist_sampler(doc)
	return {
		"density_at": species_density_at.bind(ScatterGround.ROLE_COVER),
		"rock_density_at": species_density_at.bind(ScatterGround.ROLE_ROCK),
		"species_density_at": species_density_at,
		"density_ceiling_at": density_ceiling_at,
		"height_at": height_at,
		"normal_at": normal_at,
		"wet_at": ScatterTerrain.wet_sampler(doc),
		"water_dist_at": water_dist_at,
		"bounds": Rect2(-half, doc.extent_m()),
	}


## Every chunk cell a rectangle touches, row-major (Z rows, X columns).
static func cells_in_bounds(
	bounds: Rect2, chunk_size: float = ScatterChunker.CHUNK_SIZE_WORLD_UNITS
) -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	var low := ScatterChunker.cell_for(
		Vector3(bounds.position.x, 0.0, bounds.position.y), chunk_size
	)
	var high := ScatterChunker.cell_for(Vector3(bounds.end.x, 0.0, bounds.end.y), chunk_size)
	for z in range(low.y, high.y + 1):
		for x in range(low.x, high.x + 1):
			cells.append(Vector2i(x, z))
	return cells


## A fresh evaluation context over a plan: per-field bucket and spacing memos, per-species
## final-decision memos, clump-parent memos (ScatterClumps) and pattern noises. "edge" carries
## the clump edge distance of the candidate evaluated last to the row it becomes.
static func _context(
	the_plan: Dictionary,
	density_at: Callable,
	height_at: Callable,
	normal_at: Callable,
	bounds: Rect2
) -> Dictionary:
	var fields: Array[Dictionary] = []
	for field in the_plan.fields:
		var live: Dictionary = field.duplicate()
		live["buckets"] = {}
		live["spaced"] = {}
		fields.append(live)
	var finals: Array[Dictionary] = []
	var parents: Array[Dictionary] = []
	var parent_buckets: Array[Dictionary] = []
	var parent_lists: Array[Dictionary] = []
	var parent_tiles: Array[Dictionary] = []
	var noises: Array = []
	var contrasts := PackedFloat64Array()
	for entry in the_plan.species:
		finals.append({})
		parents.append({})
		parent_buckets.append({})
		parent_lists.append({})
		parent_tiles.append({})
		var noise := _noise(entry, fields)
		noises.append(noise)
		contrasts.append(noise.get_meta("contrast") if noise != null else 0.0)
	return {
		"plan": the_plan,
		"fields": fields,
		"final": finals,
		"parents": parents,
		"parent_buckets": parent_buckets,
		"parent_lists": parent_lists,
		"parent_tiles": parent_tiles,
		"noise": noises,
		"contrast": contrasts,
		"density_at": density_at,
		"species_density_at": func(p: Vector2, _role: int) -> float: return density_at.call(p),
		"height_at": height_at,
		"normal_at": normal_at,
		"wet_at": func(_p: Vector2) -> float: return 0.0,
		"water_dist_at": func(_p: Vector2) -> float: return ScatterTerrain.WATER_DIST_MAX_M,
		"bounds": bounds,
		"edge": 1.0,
		"anchor": Vector2.ZERO,
	}


## The pattern noise of one species, or null. Derivation from Geoscatter's settings
## (treecube _pattern): the noise texture is sampled at global coordinates times
## mapping_scale (0.1), then Blender's Noise Texture multiplies by its own scale (2 for
## medium and small, 3 for ground) before evaluating Perlin noise on a unit lattice. So
## one lattice period is 1 / (0.1 * scale) meters: 5 m for scale 2, 3.3 m for scale 3,
## i.e. dense and sparse patches about 2.5 m and 1.7 m across. FastNoiseLite's Perlin at
## frequency f has the same unit lattice scaled by f, so f = mapping_scale * scale. Detail
## 1 is two octaves at gain 0.5 in Blender, as here. Geoscatter's contrast 2 stretches
## the value about 0.5; applied the same way (_pattern_value). Uncertain: whether
## Geoscatter's texture mapping multiplies (assumed) or divides by mapping_scale, and how
## its "id_greyscale" sampling of the Color output narrows the value spread; the result
## was judged at the game camera, not measured against a Blender render.
static func _noise(entry: Dictionary, fields: Array[Dictionary]) -> FastNoiseLite:
	if entry.pattern == null or entry.field < 0:
		return null
	var settings: Variant = entry.pattern.get("geoscatter_pattern", {})
	var texture: Variant = settings.get("texture_dict", {}) if settings is Dictionary else {}
	if not texture is Dictionary:
		texture = {}
	var mapping: Variant = texture.get("mapping_scale", [])
	var mapping_scale := DEFAULT_MAPPING_SCALE
	if mapping is Array and not mapping.is_empty():
		mapping_scale = _number(mapping[0], DEFAULT_MAPPING_SCALE)
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_PERLIN
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = clampi(
		int(_number(texture.get("detail"), DEFAULT_NOISE_DETAIL)) + 1, 1, 4
	)
	noise.fractal_gain = 0.5
	noise.fractal_lacunarity = 2.0
	noise.frequency = absf(mapping_scale * _number(texture.get("scale"), DEFAULT_NOISE_SCALE))
	noise.seed = _mix(fields[entry.field].seed ^ _SALT_NOISE) & 0x7FFFFFFF
	noise.set_meta("contrast", _number(texture.get("contrast"), DEFAULT_NOISE_CONTRAST))
	return noise


static func _number(value: Variant, fallback: float) -> float:
	return float(value) if (value is float or value is int) else fallback


## Pattern value 0..1 at a point: 0.5 + contrast * noise / 2, clamped.
static func _pattern_value(noise: FastNoiseLite, contrast: float, x: float, z: float) -> float:
	return clampf(0.5 + 0.5 * contrast * noise.get_noise_2d(x, z), 0.0, 1.0)


static func _generate_species(
	ctx: Dictionary, s: int, cells: Array[Vector2i], result: Dictionary
) -> void:
	var entry: Dictionary = ctx.plan.species[s]
	if entry.field < 0:
		return
	var field: Dictionary = ctx.fields[entry.field]
	if field.empty:
		return
	var referenced: bool = entry.referenced
	var edge_needed: bool = entry.clump_scale
	var single_owner: bool = field.owners.size() == 1
	var bounds: Rect2 = ctx.bounds
	var blockers := RockKeep.blockers_for(ctx.get("blockers", PackedFloat32Array()), entry)
	var chunk := ScatterChunker.CHUNK_SIZE_WORLD_UNITS
	var size: float = field.bucket
	var rows := PackedFloat32Array()
	var assets := PackedInt32Array()
	var mass: bool = entry.mass
	var anchors := PackedFloat32Array()
	var cancel: Semaphore = ctx.get("cancel")
	for cell in cells:
		var area := Rect2(Vector2(cell) * chunk, Vector2(chunk, chunk)).intersection(bounds)
		if area.size.x <= 0.0 or area.size.y <= 0.0:
			continue
		for bj in range(floori(area.position.y / size), floori(area.end.y / size) + 1):
			if cancel != null and canceled(cancel):
				break
			for bi in range(floori(area.position.x / size), floori(area.end.x / size) + 1):
				var cands := _bucket(field, bi, bj)
				for c in range(0, cands.size(), _STRIDE):
					if not single_owner and int(cands[c + 3]) != s:
						continue
					var x: float = cands[c]
					var z: float = cands[c + 1]
					if floori(x / chunk) != cell.x or floori(z / chunk) != cell.y:
						continue
					# A species nothing else asks about needs no memo; one that is asked
					# about may already have been decided while resolving a neighbor.
					var placed := (
						_final(ctx, s, cands, c) if referenced else _evaluate(ctx, entry, cands, c)
					)
					if not placed or RockKeep.blocked(blockers, Vector2(x, z)):
						continue
					var edge: float = ctx.edge
					if (edge_needed or mass) and referenced:
						edge = _membership(ctx, s, x, z, false).y
					assets.append(_append_row(ctx, entry, cands, c, edge, rows))
					if mass:
						var anchor: Vector2 = ctx.anchor
						anchors.append(anchor.x)
						anchors.append(anchor.y)
	ScatterRows.split_by_asset(entry.rule.assets, rows, assets, result)
	if mass:
		ScatterMass.collect(rows, anchors, ctx.anchors_out)


## The candidates of one bucket (memoized): CANDIDATES_PER_BUCKET records of _STRIDE
## floats, all derived from the field seed and the bucket indices alone.
static func _bucket(field: Dictionary, bi: int, bj: int) -> PackedFloat64Array:
	var key := (bi + _BUCKET_OFFSET) * _BUCKET_SPAN + (bj + _BUCKET_OFFSET)
	var buckets: Dictionary = field.buckets
	var cached: Variant = buckets.get(key)
	if cached != null:
		return cached
	var per_bucket := ScatterPlan.CANDIDATES_PER_BUCKET
	var size: float = field.bucket
	var owners: PackedInt32Array = field.owners
	var cdf: PackedFloat64Array = field.cdf
	var base := _mix(_mix(field.seed ^ (bi & _MASK32)) ^ (bj & _MASK32))
	var out := PackedFloat64Array()
	out.resize(per_bucket * _STRIDE)
	for k in per_bucket:
		var h := _mix(base + (k + 1) * _SALT_CANDIDATE)
		var o := k * _STRIDE
		out[o] = (bi + _unit(h, _SALT_X)) * size
		out[o + 1] = (bj + _unit(h, _SALT_Z)) * size
		out[o + 2] = _mix(h ^ _SALT_PRIORITY)
		var owner := owners[0]
		if owners.size() > 1:
			var pick := _unit(h, _SALT_OWNER)
			owner = owners[owners.size() - 1]
			for m in cdf.size():
				if pick < cdf[m]:
					owner = owners[m]
					break
		out[o + 3] = owner
		out[o + 4] = key * per_bucket + k
		out[o + 5] = h
	buckets[key] = out
	return out


## Whether a candidate of species s becomes an instance (memoized per species).
static func _final(ctx: Dictionary, s: int, cands: PackedFloat64Array, c: int) -> bool:
	var memo: Dictionary = ctx.final[s]
	var id := int(cands[c + 4])
	var known: Variant = memo.get(id)
	if known != null:
		return known
	var result := _evaluate(ctx, ctx.plan.species[s], cands, c)
	memo[id] = result
	return result


## Cheap thinning first, each test against the running keep product with one hashed
## uniform, then spacing, then the relation and clearance queries that may evaluate other
## species. Leaves the clump edge distance in ctx.edge for the row. A costly keep (the bare
## openings, a mass's zone and shoulder keeps) is skipped where the keeps known so far already
## reject the candidate: every keep is 0..1, so it could only lower the product, and the
## product it would have made is left exactly as it was everywhere else.
static func _evaluate(
	ctx: Dictionary, entry: Dictionary, cands: PackedFloat64Array, c: int
) -> bool:
	var x: float = cands[c]
	var z: float = cands[c + 1]
	var p := Vector2(x, z)
	var bounds: Rect2 = ctx.bounds
	if not bounds.has_point(p):
		return false
	var u := _unit(int(cands[c + 5]), _SALT_ACCEPT)
	# The response is monotone and clamped, so a uniform past the response to the density's
	# ceiling is past it for the density too: rejected for a bilinear sample instead of the
	# ground sampler, most of a document candidate's cost.
	var ceiling_at: Callable = ctx.density_ceiling_at
	if ceiling_at.is_valid():
		var most: float = ceiling_at.call(p, entry.ground_role)
		if u >= ScatterPlan.respond(most, entry.response_lead, entry.response_lag) + _CEILING_SLACK:
			return false
	# Painted density through the size class's response (ScatterPlan.DENSITY_RESPONSE).
	var painted: float = ctx.species_density_at.call(p, entry.ground_role)
	var keep := ScatterPlan.respond(painted, entry.response_lead, entry.response_lag)
	if u >= keep:
		return false
	var s: int = entry.index
	var influence: float = entry.influence
	var shade := 1.0
	if influence > 0.0:  # pure, so first asked here, past the response
		shade = 1.0 - influence * (1.0 - _pattern_value(ctx.noise[s], ctx.contrast[s], x, z))
	var bare: Array = entry.mass_bare
	if not bare.is_empty():
		keep = ScatterMass.off_bare(bare, keep, x, z, u, shade)  # ScatterMass.respond_bare
		if u >= keep:
			return false
	if influence > 0.0:
		keep *= shade
		if u >= keep:
			return false
	var slope_cos: float = entry.slope_cos
	var normal := Vector3.ZERO  # fetched once for the slope maximum and the terrain response
	if slope_cos > -1.5:
		normal = ctx.normal_at.call(p)
		if normal.y < slope_cos:
			var angle := rad_to_deg(acos(clampf(normal.y, -1.0, 1.0)))
			keep *= clampf(1.0 - (angle - entry.slope_max) / SLOPE_FALLOFF_DEG, 0.0, 1.0)
			if u >= keep:
				return false
	if entry.has_response:  # slope minimum and curves; legacy rules skip it entirely
		keep *= ScatterTerrain.keep(ctx, entry, p, normal)
		if u >= keep:
			return false
	if GroundSnap.unfooted(ctx.height_at, p, entry.footing_m):  # a trunk over a rim
		return false
	# Spacing is a pure memo, so it may be decided before the costly mass keeps it would follow:
	# a candidate it removes is false either way, and one it keeps meets the same keeps.
	var spaced: bool = entry.spacing <= 0.0
	if entry.clumped:
		var membership := _membership(ctx, s, x, z, false)
		ctx.edge = membership.y
		var bank := clampf(painted - 1.0, 0.0, 1.0)  # bank species
		if entry.mass:
			if u >= keep * maxf(membership.x, bank):
				return false
			if not spaced and not _spaced_survives(ctx.fields[entry.field], cands, c):
				return false
			spaced = true
			membership = ScatterMass.refined(ctx, entry, membership, x, z)
		keep *= maxf(membership.x, bank)
		if u >= keep:
			return false
	if not spaced and not _spaced_survives(ctx.fields[entry.field], cands, c):
		return false
	for relation in entry.avoid:
		keep *= 1.0 - relation.influence * _proximity(ctx, relation, x, z)
		if u >= keep:
			return false
	if not entry.clumped:
		for relation in entry.near:
			keep *= 1.0 - relation.influence * (1.0 - _proximity(ctx, relation, x, z))
			if u >= keep:
				return false
	for field_index in entry.clearance:
		if _occupied(ctx, field_index, x, z, entry.clearance_m):
			return false
	return true


## Matern III: true unless a surviving candidate of higher priority lies within the
## field's spacing. Depth-first on an explicit stack, deciding higher-priority neighbors
## first (highest first, so a survivor is usually found in one step), memoized per field.
## Most candidates of a sparse field have no higher neighbor at all, or have one already
## decided, and return before the stack is built.
static func _spaced_survives(field: Dictionary, cands: PackedFloat64Array, c: int) -> bool:
	var memo: Dictionary = field.spaced
	var id := int(cands[c + 4])
	var known: Variant = memo.get(id)
	if known != null:
		return known
	var first := _higher_neighbors(field, cands[c], cands[c + 1], cands[c + 2], id)
	if first.is_empty():
		memo[id] = true
		return true
	if memo.get(int(first[3])) == true:
		memo[id] = false
		return false
	var ids: Array[int] = [id]
	var lists: Array[PackedFloat64Array] = [first]
	var positions := PackedInt32Array([0])
	while not ids.is_empty():
		var top := ids.size() - 1
		var list := lists[top]
		var pos := positions[top]
		var survives := true
		var pushed := false
		while pos < list.size():
			var neighbor := int(list[pos + 3])
			var decided: Variant = memo.get(neighbor)
			if decided == null:
				positions[top] = pos
				ids.append(neighbor)
				lists.append(
					_higher_neighbors(field, list[pos], list[pos + 1], list[pos + 2], neighbor)
				)
				positions.append(0)
				pushed = true
				break
			if decided:
				survives = false
				break
			pos += 4
		if pushed:
			continue
		memo[ids[top]] = survives
		ids.pop_back()
		lists.pop_back()
		positions.resize(top)
	return memo[id]


## Candidates of `field` within its spacing of (x, z) with a higher priority than
## (priority, id), as flat [x, z, priority, id] records, highest priority first.
static func _higher_neighbors(
	field: Dictionary, x: float, z: float, priority: float, id: int
) -> PackedFloat64Array:
	var spacing: float = field.spacing
	var reach := spacing * spacing
	var size: float = field.bucket
	var found := PackedFloat64Array()
	var keys := PackedInt64Array()
	for bj in range(floori((z - spacing) / size), floori((z + spacing) / size) + 1):
		for bi in range(floori((x - spacing) / size), floori((x + spacing) / size) + 1):
			var cands := _bucket(field, bi, bj)
			for c in range(0, cands.size(), _STRIDE):
				var other: float = cands[c + 2]
				if other < priority or (other == priority and int(cands[c + 4]) <= id):
					continue
				var dx: float = cands[c] - x
				var dz: float = cands[c + 1] - z
				if dx * dx + dz * dz >= reach:
					continue
				keys.append(int(other) * 1048576 + keys.size())
				found.append(cands[c])
				found.append(cands[c + 1])
				found.append(other)
				found.append(cands[c + 4])
	if keys.size() < 2:
		return found
	keys.sort()
	var ordered := PackedFloat64Array()
	ordered.resize(found.size())
	for i in keys.size():
		var from := (keys[keys.size() - 1 - i] & 0xFFFFF) * 4
		for j in 4:
			ordered[i * 4 + j] = found[from + j]
	return ordered


## Clump membership at a point (ScatterMass.membership; the parent goes to ctx.anchor): x = 0..1
## (1 inside a kept parent's radius, smoothly to 0 across the transition), y = the distance to
## that parent over its reach (0 at the center, 1 at the outer edge), for the clump scale
## falloff. For a species that is not a mass, x is the summed membership of
## every clump over the point over ScatterPlan.CLUMP_SATURATION, capped at 1, y the nearest's.
## `refine` false leaves out a mass's zone and shoulder keeps (ScatterMass.refined). The kept
## parents near the child's bucket come from ScatterClumps, memoized per bucket.
static func _membership(ctx: Dictionary, s: int, x: float, z: float, refine := true) -> Vector2:
	var entry: Dictionary = ctx.plan.species[s]
	var size: float = ctx.fields[entry.field].bucket
	var bi := floori(x / size)
	var bj := floori(z / size)
	var parents: Variant = ctx.parent_lists[s].get(
		(bi + _BUCKET_OFFSET) * _BUCKET_SPAN + (bj + _BUCKET_OFFSET)
	)
	if parents == null:
		parents = ScatterClumps.parents_near_bucket(ctx, s, bi, bj)
	return ScatterMass.membership(ctx, entry, parents, x, z, refine, ScatterClumps.PARENT_STRIDE)


## How near (x, z) is to an instance of the relation's target: 1 within distance, falling
## linearly to 0 across the transition (Geoscatter's proximity with falloff).
static func _proximity(ctx: Dictionary, relation: Dictionary, x: float, z: float) -> float:
	var target: int = relation.target
	var field_index: int = ctx.plan.species[target].field
	if field_index < 0:
		return 0.0
	var field: Dictionary = ctx.fields[field_index]
	var distance: float = relation.distance
	var transition: float = relation.transition
	var reach := distance + transition
	var size: float = field.bucket
	var best := 0.0
	for bj in range(floori((z - reach) / size), floori((z + reach) / size) + 1):
		for bi in range(floori((x - reach) / size), floori((x + reach) / size) + 1):
			var cands := _bucket(field, bi, bj)
			for c in range(0, cands.size(), _STRIDE):
				if int(cands[c + 3]) != target:
					continue
				var dx: float = cands[c] - x
				var dz: float = cands[c + 1] - z
				var d2 := dx * dx + dz * dz
				if d2 >= reach * reach:
					continue
				var d := sqrt(d2)
				var near := 1.0 if d <= distance else 1.0 - (d - distance) / transition
				if near <= best or not _final(ctx, target, cands, c):
					continue
				best = near
				if best >= 1.0:
					return best
	return best


## Whether any instance of a field (any of its species) lies within `clearance` of (x, z).
static func _occupied(
	ctx: Dictionary, field_index: int, x: float, z: float, clearance: float
) -> bool:
	var field: Dictionary = ctx.fields[field_index]
	var size: float = field.bucket
	for bj in range(floori((z - clearance) / size), floori((z + clearance) / size) + 1):
		for bi in range(floori((x - clearance) / size), floori((x + clearance) / size) + 1):
			var cands := _bucket(field, bi, bj)
			for c in range(0, cands.size(), _STRIDE):
				var dx: float = cands[c] - x
				var dz: float = cands[c + 1] - z
				if dx * dx + dz * dz >= clearance * clearance:
					continue
				if _final(ctx, int(cands[c + 3]), cands, c):
					return true
	return false


## Appends one instance row and returns its asset index. Y is the ground height; upright
## species stand on +Y, normal-aligned ones on the ground normal tilted by up to
## NORMAL_TILT_MAX_RAD; yaw spans yaw_random_deg centered on zero; scale is uniform in
## 1 +- scale_spread, shrunk where the pattern is low (scale_influence) and toward clump
## edges for ground cover (`edge`, 0 at a clump center, 1 at its rim), never below
## scale_floor.
static func _append_row(
	ctx: Dictionary,
	entry: Dictionary,
	cands: PackedFloat64Array,
	c: int,
	edge: float,
	rows: PackedFloat32Array
) -> int:
	var x: float = cands[c]
	var z: float = cands[c + 1]
	var h := int(cands[c + 5])
	var p := Vector2(x, z)
	var up := Vector3.UP
	if entry.align_normal:
		var normal: Vector3 = ctx.normal_at.call(p)
		var tilt := _unit(h, _SALT_TILT) * NORMAL_TILT_MAX_RAD
		up = _tilted(normal, tilt, _unit(h, _SALT_TILT_DIRECTION) * TAU)
	var yaw: float = (_unit(h, _SALT_YAW) - 0.5) * entry.yaw_range
	var rotation := Quaternion(Vector3.UP, up) * Quaternion(Vector3.UP, yaw)
	var scale: float = 1.0 + entry.scale_spread * (2.0 * _unit(h, _SALT_SCALE) - 1.0)
	var scale_influence: float = entry.scale_influence
	if scale_influence > 0.0:
		var s: int = entry.index
		var pattern := _pattern_value(ctx.noise[s], ctx.contrast[s], x, z)
		scale *= 1.0 - scale_influence * (1.0 - pattern)
	if entry.clump_scale:
		scale *= 1.0 - float(entry.clump_shrink) * edge
	scale = maxf(scale, entry.scale_floor)
	var asset_count: int = entry.asset_count
	var asset := mini(floori(_unit(h, _SALT_ASSET) * asset_count), asset_count - 1)
	rows.append(x)
	rows.append(ctx.height_at.call(p))
	rows.append(z)
	rows.append(rotation.x)
	rows.append(rotation.y)
	rows.append(rotation.z)
	rows.append(rotation.w)
	if entry.mass:
		ScatterMass.append_scale(rows, scale, entry, edge)  # a mass's core tufts grow
	else:  # append_scale's rows for any other rule
		rows.append(scale)
		rows.append(scale)
		rows.append(scale)
	return asset


## `normal` tilted by `angle` toward the tangent direction at `azimuth`.
static func _tilted(normal: Vector3, angle: float, azimuth: float) -> Vector3:
	if angle <= 0.0:
		return normal
	var helper := Vector3.RIGHT if absf(normal.x) < 0.9 else Vector3.FORWARD
	var tangent := normal.cross(helper).normalized()
	var bitangent := normal.cross(tangent)
	var axis := tangent * cos(azimuth) + bitangent * sin(azimuth)
	return normal.rotated(axis, angle).normalized()


## The terrain surface's height at continuous sample coordinates `at` (clamped to the
## grid) of the row-major `grid`, `columns` x `rows`: linear over the triangle of the quad
## the point is in, with each quad split on its (1, 0)-(0, 1) diagonal, the triangles
## (a, a+1, a+cols) and (a+1, a+cols+1, a+cols) TerrainMeshBuilder draws and Jolt's
## HeightMapShape3D collides with. So a row stands exactly on the ground the player sees
## and a token lands on.
static func triangle_height(
	grid: PackedFloat32Array, columns: int, rows: int, at: Vector2
) -> float:
	var fx := clampf(at.x, 0.0, columns - 1)
	var fz := clampf(at.y, 0.0, rows - 1)
	var x0 := mini(floori(fx), columns - 2)
	var z0 := mini(floori(fz), rows - 2)
	var tx := fx - x0
	var tz := fz - z0
	var i := z0 * columns + x0
	if tx + tz <= 1.0:
		return grid[i] + (grid[i + 1] - grid[i]) * tx + (grid[i + columns] - grid[i]) * tz
	var h11 := grid[i + columns + 1]
	return h11 + (grid[i + columns] - h11) * (1.0 - tx) + (grid[i + 1] - h11) * (1.0 - tz)


## The terrain's shading normal at continuous sample coordinates `at`: the vertex normals
## of the triangle triangle_height() uses (central differences on the whole grid, as
## TerrainMeshBuilder computes them), interpolated barycentrically, which is the normal
## the rendered ground is lit with. `step` is the real sample step (MapDocument
## .sample_step()). Smooth across triangles, unlike the facet normal, so slope rules and
## normal-aligned species do not flicker triangle by triangle.
static func triangle_normal(
	grid: PackedFloat32Array, columns: int, rows: int, at: Vector2, step: Vector2
) -> Vector3:
	var fx := clampf(at.x, 0.0, columns - 1)
	var fz := clampf(at.y, 0.0, rows - 1)
	var x0 := mini(floori(fx), columns - 2)
	var z0 := mini(floori(fz), rows - 2)
	var tx := fx - x0
	var tz := fz - z0
	var n10 := vertex_normal(grid, columns, rows, x0 + 1, z0, step)
	var n01 := vertex_normal(grid, columns, rows, x0, z0 + 1, step)
	var n := Vector3.ZERO
	if tx + tz <= 1.0:
		var n00 := vertex_normal(grid, columns, rows, x0, z0, step)
		n = n00 * (1.0 - tx - tz) + n10 * tx + n01 * tz
	else:
		var n11 := vertex_normal(grid, columns, rows, x0 + 1, z0 + 1, step)
		n = n11 * (tx + tz - 1.0) + n01 * (1.0 - tx) + n10 * (1.0 - tz)
	return n.normalized()


## The normal of sample (x, z): central differences on the whole grid, one-sided at the
## edge; the same arithmetic as TerrainMeshBuilder.sample_normal.
static func vertex_normal(
	grid: PackedFloat32Array, columns: int, rows: int, x: int, z: int, step: Vector2
) -> Vector3:
	var x0 := maxi(x - 1, 0)
	var x1 := mini(x + 1, columns - 1)
	var z0 := maxi(z - 1, 0)
	var z1 := mini(z + 1, rows - 1)
	var row := z * columns
	var slope_x := (grid[row + x1] - grid[row + x0]) / ((x1 - x0) * step.x)
	var slope_z := (grid[z1 * columns + x] - grid[z0 * columns + x]) / ((z1 - z0) * step.y)
	return Vector3(-slope_x, 1.0, -slope_z).normalized()


## Bilinear sample of a row-major grid at continuous sample coordinates, clamped.
static func bilinear(grid: PackedFloat32Array, columns: int, rows: int, at: Vector2) -> float:
	var fx := clampf(at.x, 0.0, columns - 1)
	var fz := clampf(at.y, 0.0, rows - 1)
	var x0 := mini(floori(fx), columns - 2)
	var z0 := mini(floori(fz), rows - 2)
	var tx := fx - x0
	var tz := fz - z0
	var i := z0 * columns + x0
	var top := lerpf(grid[i], grid[i + 1], tx)
	var bottom := lerpf(grid[i + columns], grid[i + columns + 1], tx)
	return lerpf(top, bottom, tz)


# gdlint: disable=function-arguments-number
## Cropped-grid bilinear sample preserving exact global-coordinate cell fractions (tx, tz).
static func bilinear_crop(
	grid: PackedFloat32Array,
	cw: int,
	ch: int,
	full_cols: int,
	full_rows: int,
	ox: int,
	oz: int,
	at: Vector2
) -> float:
	var fx := clampf(at.x, 0.0, full_cols - 1)
	var fz := clampf(at.y, 0.0, full_rows - 1)
	var gx0 := mini(floori(fx), full_cols - 2)
	var gz0 := mini(floori(fz), full_rows - 2)
	var tx := fx - gx0
	var tz := fz - gz0
	var lx0 := clampi(gx0 - ox, 0, cw - 2)
	var lz0 := clampi(gz0 - oz, 0, ch - 2)
	var i := lz0 * cw + lx0
	var top := lerpf(grid[i], grid[i + 1], tx)
	var bottom := lerpf(grid[i + cw], grid[i + cw + 1], tx)
	return lerpf(top, bottom, tz)


## Cropped-grid triangle_height matching triangle_height() bit-for-bit.
static func triangle_height_crop(
	grid: PackedFloat32Array,
	cw: int,
	ch: int,
	full_cols: int,
	full_rows: int,
	ox: int,
	oz: int,
	at: Vector2
) -> float:
	var fx := clampf(at.x, 0.0, full_cols - 1)
	var fz := clampf(at.y, 0.0, full_rows - 1)
	var gx0 := mini(floori(fx), full_cols - 2)
	var gz0 := mini(floori(fz), full_rows - 2)
	var tx := fx - gx0
	var tz := fz - gz0
	var lx0 := clampi(gx0 - ox, 0, cw - 2)
	var lz0 := clampi(gz0 - oz, 0, ch - 2)
	var i := lz0 * cw + lx0
	if tx + tz <= 1.0:
		return grid[i] + (grid[i + 1] - grid[i]) * tx + (grid[i + cw] - grid[i]) * tz
	var h11 := grid[i + cw + 1]
	return h11 + (grid[i + cw] - h11) * (1.0 - tx) + (grid[i + 1] - h11) * (1.0 - tz)


## Cropped-grid triangle_normal matching triangle_normal() bit-for-bit.
static func triangle_normal_crop(
	grid: PackedFloat32Array,
	cw: int,
	ch: int,
	full_cols: int,
	full_rows: int,
	ox: int,
	oz: int,
	at: Vector2,
	step: Vector2
) -> Vector3:
	var fx := clampf(at.x, 0.0, full_cols - 1)
	var fz := clampf(at.y, 0.0, full_rows - 1)
	var gx0 := mini(floori(fx), full_cols - 2)
	var gz0 := mini(floori(fz), full_rows - 2)
	var tx := fx - gx0
	var tz := fz - gz0
	var lx0 := clampi(gx0 - ox, 0, cw - 2)
	var lz0 := clampi(gz0 - oz, 0, ch - 2)
	var n10 := vertex_normal(grid, cw, ch, lx0 + 1, lz0, step)
	var n01 := vertex_normal(grid, cw, ch, lx0, lz0 + 1, step)
	var n := Vector3.ZERO
	if tx + tz <= 1.0:
		var n00 := vertex_normal(grid, cw, ch, lx0, lz0, step)
		n = n00 * (1.0 - tx - tz) + n10 * tx + n01 * tz
	else:
		var n11 := vertex_normal(grid, cw, ch, lx0 + 1, lz0 + 1, step)
		n = n11 * (tx + tz - 1.0) + n01 * (1.0 - tx) + n10 * (1.0 - tz)
	return n.normalized()


## Cropped-grid TerrainRules.field_at matching TerrainRules.field_at() bit-for-bit.
static func field_at_crop(
	curvature: PackedFloat32Array,
	steep: PackedFloat32Array,
	cw: int,
	ch: int,
	full_cols: int,
	full_rows: int,
	ox: int,
	oz: int,
	at: Vector2
) -> Vector2:
	var fx := clampf(at.x, 0.0, full_cols - 1)
	var fz := clampf(at.y, 0.0, full_rows - 1)
	var gx0 := mini(floori(fx), full_cols - 2)
	var gz0 := mini(floori(fz), full_rows - 2)
	var tx := fx - gx0
	var tz := fz - gz0
	var lx0 := clampi(gx0 - ox, 0, cw - 2)
	var lz0 := clampi(gz0 - oz, 0, ch - 2)
	var i := lz0 * cw + lx0
	if tx + tz <= 1.0:
		var w0 := 1.0 - tx - tz
		return Vector2(
			curvature[i] * w0 + curvature[i + 1] * tx + curvature[i + cw] * tz,
			steep[i] * w0 + steep[i + 1] * tx + steep[i + cw] * tz
		)
	var w11 := tx + tz - 1.0
	var j := i + cw + 1
	return Vector2(
		curvature[j] * w11 + curvature[i + cw] * (1.0 - tx) + curvature[i + 1] * (1.0 - tz),
		steep[j] * w11 + steep[i + cw] * (1.0 - tx) + steep[i + 1] * (1.0 - tz)
	)
# gdlint: enable=function-arguments-number


## 32-bit integer hash (xorshift-multiply, both multipliers under 2^31 so the product
## stays inside a signed 64-bit int and nothing relies on overflow).
static func _mix(value: int) -> int:
	var h := value & _MASK32
	h ^= h >> 16
	h = (h * 0x7FEB352D) & _MASK32
	h ^= h >> 15
	h = (h * 0x1B873593) & _MASK32
	h ^= h >> 16
	return h


## A uniform in [0, 1) from a candidate hash and a salt.
static func _unit(h: int, salt: int) -> float:
	return _mix(h ^ salt) / 4294967296.0
