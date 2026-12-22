class_name ScatterGround
extends RefCounted

## What the ground of an authored map lets grow, for ScatterGenerator.document_fields: plants
## respect the automatic dressing and the painted surfaces the ground shader draws, through the
## same formulas (TerrainRules, the shader's CPU twin).
##   - On automatic rock nothing grows: density times (1 - the rock's share).
##   - Under a painted built surface (role "built": a road, a courtyard) nothing grows, nor
##     on painted rock (role "cliff"): the paved share (the painted weights shaped as the
##     shader shapes them) clears plants through a steep response (PAVED_CLEAR_*).
##   - Under painted ash (SCORCHED_SURFACES, the Fire tool's scorch) the same response clears
##     ground cover, tall cover and shrubs, but rocks, trees and charred species stay.
##   - On scree, rock species gather (density times 1 + SCREE_ROCK_BOOST * scree share,
##     capped at full) and everything else thins (times 1 - SCREE_THIN * scree share), so
##     boulders collect at a cliff's foot.
## The shares are those the shader draws (TerrainRules.compose_paint): painted ground and
## built surfaces cover walkable ground only and yield to the automatic rock on faces, so
## plants stay off a face even where a path was painted across it, and a road painted over
## flat ground clears it. Painted cliff-role rock
## keeps its weight anywhere. What grows is 1 minus the rock's share minus the paved
## response, at least 0.
##
## Water. The wet dressing (WaterDressing, the same field the ground shader draws the
## bed and shore from) thins plants by role, on top of the rules above (wet_factor()):
## nothing roots in the water (the bed weight clears it, rocks included; kept and placed
## rocks are the carve's business), except emergent edge species (reeds), which stand in
## water up to EMERGENT_DEPTH_* and gather at the waterline; in the bank band (the shore
## weight) bank species (willow, poplar, ferns) gather, trees keep off the waterline, shrubs
## and tall cover thin to short cover, flowers thin, cacti keep out of it altogether, and
## short grass, ground cover and rocks stay.
## Which species are edge species is the rule's `habit` (habit_of(); plan_role() puts it in the
## plan's ground_role as bits); a rule without one has no habit (neutral: not an edge species, not
## arid, not charred). Every shipped rule carries one, set by its library through its role.
##
## Crossings: nothing grows under a bridge deck or its stones, nor on the bank
## landings past its anchors (CrossingGeometry.clearance, rocks included), so no plant stands
## through the planks; trees keep further back (CLEAR_TREE_M), shrubs and rocks a little
## (CLEAR_SHRUB_M).
##
## Legibility. Terraces under forest: trees (ROLE_TREE) keep back from tier faces and
## lips, and shrubs (ROLE_SHRUB) a little, so a GM sees the rock step and the edge of each
## top instead of an unbroken canopy (the rock rule already keeps plants off the face itself,
## but a trunk a meter from the lip spreads its crown over the whole step). The measure is
## face proximity: the steepness nearby (TerrainRules' 1.5 m box mean of the slope tail)
## box-averaged again over FACE_NEAR_RADIUS_M, so it fades out smoothly about 3.5 m from a
## face and grows where faces gather (a corner, a stack of tiers). Paths under tall cover:
## tall ground cover (ROLE_TALL_COVER: at least TALL_COVER_M high, or a grass clump at least
## GRASS_TALL_COVER_M, the meadow's grass) and shrubs thin out in a fringe beside built paint
## (the built weight box-averaged over FRINGE_RADIUS_M), so grass rooted on a path's shoulder
## does not lie over a narrow path from the game camera; sprigs, low grass and every flower
## stay, so the edge stays soft (flowers are never tall cover: a few slender stems do not hide
## a path), and flowers gather in the same fringe (FLOWER_VERGE_GATHER), so a road gets a
## broken band of the biome's flowers where its grass thinned. Callers pass the species' role
## (role_of) with each point. Pure statics.

## Species rule kind that gathers at cliff feet.
const ROCK_KIND := "rock"
## What a species is to the ground rules (role_of): ground cover, a rock, a tree, a shrub or
## tall ground cover.
const ROLE_COVER := 0
const ROLE_ROCK := 1
const ROLE_TREE := 2
const ROLE_SHRUB := 3
const ROLE_TALL_COVER := 4
## Ground cover whose tallest asset stands at least this high (meters, the rule's height_m,
## PaletteLibrary.species) is tall cover: the savanna's dry and seed grass, reeds, and the
## badlands' barrel cactus. Flowers never are, however tall (the meadow's lavender, 0.82 m):
## they gather in the verge instead (FLOWER_VERGE_GATHER).
const TALL_COVER_M := 0.75
## A grass clump (GRASS_KIND, size class ground) is tall cover from this height. Every biome's
## grass is on one scale, lower than the flowers', so grass has its own line (the meadow's
## grass thins beside paths). It sits between the low layer (sprigs 0.23 to
## 0.25 m, alpine turf 0.28, the woodland grasses 0.30 to 0.33) and the meadow's clumps and
## drift (0.35 to 0.58), which separates the two in seven of the nine biomes;
## the savanna's short and rust grass (0.48, 0.50) and the badlands' dry grass (0.44) join
## their tall grass. Ferns (size class small) stay short cover.
const GRASS_TALL_COVER_M := 0.34
const GRASS_KIND := "grass"
## Path fringe: half-width (meters) of the box mean of the built weight, and the smoothstep
## over which it clears tall cover and shrubs: beside a road about a meter is clear and the
## rest thins out by 1.5 m (tall grass leans a meter over the ground it stands on as the
## camera sees it). Judged at the game camera on a grassland meadow.
const FRINGE_RADIUS_M := 1.5
const FRINGE_START := 0.02
const FRINGE_FULL := 0.2
## Flowered verges: over the same smoothstep flowers gather instead, their
## density times 1 + FLOWER_VERGE_GATHER, as bank species gather on a shore, and the excess
## over 1 is kept up to FLOWER_VERGE_FILL (species_density). Every palette flower is clumped,
## so the excess lets it grow between its beds (ScatterGenerator._evaluate: the clump keep
## becomes at least the excess) at that share of its bed density, still through its own
## pattern: a loose, broken band of the biome's own flowers along a road where the grass has
## thinned, not a planted border. The gather is strong because a new map's cover is light
## (NewMap: 0.14 at the center to 0.6 at the edge) and ground cover answers it late
## (ScatterPlan.DENSITY_RESPONSE): times 1.3 left a road through the center with one more
## poppy; times 9 with a fill of 0.3 packed the meadow's verge into a planted border, and
## times 4 with 0.1 left it two beds. Times 6 brings the verge to the excess from a painted
## 0.17 up (a Thin pass below that still thins it) and a fill of 0.15 keeps it loose. Judged
## at the game camera on grassland and alpine meadow roads (path_shoulder_look).
const FLOWER_VERGE_GATHER := 5.0
const FLOWER_VERGE_FILL := 0.15
## Face proximity: half-width (meters) of the second box mean over the steepness nearby, and
## the smoothstep over which it clears trees and shrubs. Along a straight tier face the
## proximity is about 0.14 at the face, 0.08 two meters out and 0 by 3.7 m: trees are gone
## within about two meters of a face and thin out to three; shrubs only within about one.
## Judged at the game camera on forest terraces.
const FACE_NEAR_RADIUS_M := 2.0
const TREE_FACE_START := 0.02
const TREE_FACE_FULL := 0.08
const SHRUB_FACE_START := 0.08
const SHRUB_FACE_FULL := 0.13
## Judged by eye at the game camera: a stronger boost lines every tier foot
## with a row of boulders.
const SCREE_ROCK_BOOST := 0.8
const SCREE_THIN := 0.5
## How plants answer paving (built paint and painted rock): cleared by
## smoothstep(PAVED_CLEAR_START, PAVED_CLEAR_FULL, paved share), not in proportion. The
## ground shader height-blends a 0.75 road so it reads as road with a few grass blades, and
## a linear response left a quarter of the tall grass standing in its middle, and tall grass
## rooted on the shoulder (0.1..0.5 kept most of it) hid a meter-wide path from the game
## camera; the faintest fringe of a stroke still keeps its plants, so a path's edge stays soft.
const PAVED_CLEAR_START := 0.05
const PAVED_CLEAR_FULL := 0.4
## Water (see the header). Role bits a species' ScatterPlan ground_role carries on top
## of its ROLE_* (plan_role): EDGE_BANK favors the wet bank (willow, poplar, ferns),
## EDGE_EMERGENT may also stand in shallow water (reeds, rushes). ROLE_BITS masks them off.
const ROLE_BITS := 7
const EDGE_BANK := 8
const EDGE_EMERGENT := 16
## Which species are edge species is the rule's `habit` (habit.water "emergent" or "bank",
## habit_of()). Nothing roots in the water: plants clear over this ramp of the bed weight
## (WaterDressing R, about 1 cm under the waterline to 5 cm deep); emergent species over this
## depth instead.
const WET_CLEAR_START := 0.15
const WET_CLEAR_FULL := 0.5
const EMERGENT_DEPTH_START_M := 0.2
const EMERGENT_DEPTH_FULL_M := 0.4
## The bank band (the shore weight, WaterDressing G): edge species gather (density times
## 1 + EDGE_BOOST * shore, capped at full); trees keep off the waterline, shrubs and tall
## cover thin to short cover, flowers thin by FLOWER_SHORE_THIN; ground cover and rocks stay.
## Since flowers are never tall cover (role_of), the tallest flowers (meadow poppy, lavender,
## daisy) thin by half on the bank like the rest instead of clearing: a few stems do not hide
## the waterline as tall grass does, and a flowered bank is the look wanted.
const EDGE_BOOST := 1.5
const TREE_SHORE_START := 0.3
const TREE_SHORE_FULL := 0.8
const SHRUB_SHORE_START := 0.4
const SHRUB_SHORE_FULL := 0.9
const SHRUB_SHORE_KEEP := 0.3
const TALL_SHORE_START := 0.2
const TALL_SHORE_FULL := 0.7
const FLOWER_SHORE_THIN := 0.5
## A species the finished rule keeps at least this share of on a full shore is kept on the sand ring
## by a held stroke's give-way too (held_shore_clear): flowers (1 - FLOWER_SHORE_THIN) stay, shrubs
## (SHRUB_SHORE_KEEP) go.
const HELD_SHORE_KEEP := 0.4
## The held give-way's depth (meters) over which a plant's vertex, or a solid whole, gives way to
## the arriving water (live_water_hide.gdshaderinc LIVE_WATER_GIVE_DEPTH; held_solid_keep()).
const LIVE_GIVE_DEPTH_M := 0.08
## Species kind the flower thinning applies to, and the role bit it sets.
const FLOWER_KIND := "flower"
const FLOWER_BIT := 32
## Dry-country species (cacti) keep out of the whole bank band: a saguaro at the waterline
## reads wrong. Kinds, their role bit, and the shore weight over which they clear.
## habit.water "arid" says it for a rule.
const ARID_BIT := 64
## Fire burns away the small plants under it. Painted ash (the
## surfaces named here) clears ground cover, tall cover and shrubs through the paved response,
## as built paint does, but never rocks or trees: trees under a fire become the burnt forest's
## snags instead (FireEditor), and a rock stays. The burnt forest's own charred species live on
## ash and carry CHARRED_BIT (habit.charred), so the ash leaves them.
const SCORCHED_SURFACES := ["ash"]
## The habit of a rule that names none (habit_of()).
const NO_HABIT := {"water": "", "charred": false}
const CHARRED_BIT := 128
const ARID_SHORE_START := 0.05
const ARID_SHORE_FULL := 0.35


## The habit of a species rule, {water: "" | "bank" | "emergent" | "arid", charred: bool}: the
## rule's own `habit` (a content-library rule gets it from its role), else NO habit (neutral).
static func habit_of(rule: Dictionary) -> Dictionary:
	var habit: Variant = rule.get("habit")
	if habit is Dictionary:
		return habit
	return NO_HABIT


## The role a ScatterPlan entry carries (ground_role): role_of() plus the water bits
## (EDGE_EMERGENT, EDGE_BANK or ARID_BIT from habit_of(), CHARRED_BIT, FLOWER_BIT for
## flowers). Rocks carry none, so a rock's ground_role is exactly ROLE_ROCK.
static func plan_role(rule: Dictionary) -> int:
	var role := role_of(rule)
	if role == ROLE_ROCK:
		return role
	var habit := habit_of(rule)
	match String(habit.get("water", "")):
		"emergent":
			role |= EDGE_EMERGENT
		"bank":
			role |= EDGE_BANK
		"arid":
			role |= ARID_BIT
	if rule.get("kind", "") == FLOWER_KIND:
		role |= FLOWER_BIT
	if habit.get("charred", false) == true:
		role |= CHARRED_BIT
	return role


## True when painted ash clears a species of plan role `role` (see SCORCHED_SURFACES): ground
## cover, tall cover and shrubs, not rocks, trees or the charred species.
static func scorches(role: int) -> bool:
	if (role & CHARRED_BIT) != 0:
		return false
	var base := role & ROLE_BITS
	return base == ROLE_COVER or base == ROLE_TALL_COVER or base == ROLE_SHRUB


## The role (ROLE_*) of a species rule for the ground rules: rock kind, then by size class
## (large: tree, medium: shrub), then a flower is ground cover, else tall cover or ground
## cover by its height_m (against GRASS_TALL_COVER_M for a grass clump, TALL_COVER_M for
## anything else).
static func role_of(rule: Dictionary) -> int:
	if rule.get("kind", "") == ROCK_KIND:
		return ROLE_ROCK
	var size_class: String = rule.get("size_class", "")
	match size_class:
		"large":
			return ROLE_TREE
		"medium":
			return ROLE_SHRUB
	if rule.get("kind", "") == FLOWER_KIND:
		return ROLE_COVER
	var tall := TALL_COVER_M
	if rule.get("kind", "") == GRASS_KIND and size_class == "ground":
		tall = GRASS_TALL_COVER_M
	if float(rule.get("height_m", 0.0)) >= tall:
		return ROLE_TALL_COVER
	return ROLE_COVER


## A sampler for `doc`: Callable(Vector2 map XZ, int role) -> Vector3(open, cliff share,
## scree share), open = 1 - automatic rock - the paved response (clamped at 0), times what
## the role's legibility rule leaves (see the header; ROLE_COVER and ROLE_ROCK have none).
## The rule fields (curvature, steepness nearby, face proximity) and the painted weights are
## decoded for the samples of `samples` (grid rect, plus one sample around it) only;
## `built_surfaces` and `cliff_surfaces` name the palette surfaces with role "built" and
## "cliff". `heights` is the document's heights (or a flat field of the grid's size).
## `facts`, when given, is filled with what density_ceiling needs to bound this sampler:
## {"fringed": a path fringe is drawn, "wet": wet dressing is read}.
static func sampler(
	doc: MapDocument,
	heights: PackedFloat32Array,
	samples: Rect2i,
	built_surfaces: PackedStringArray,
	cliff_surfaces: PackedStringArray = PackedStringArray(),
	facts: Dictionary = {}
) -> Callable:
	var crop: Dictionary = doc.get_meta(&"scatter_crop", {})
	var full_cols := doc.samples_x()
	var full_rows := doc.samples_z()
	var ox := 0
	var oz := 0
	var columns := full_cols
	var rows := full_rows
	var sw: PackedByteArray = doc.surface_weights
	var wet: PackedByteArray = doc.water_dressing
	if not crop.is_empty():
		var cr: Rect2i = crop["rect"]
		ox = cr.position.x
		oz = cr.position.y
		columns = cr.size.x
		rows = cr.size.y
		sw = crop["surface_weights"]
		wet = crop["water_dressing"]
	var count := columns * rows
	var step := doc.sample_step()
	var half := doc.extent_m() * 0.5
	var seed_value := doc.map_seed & 0x7FFFFFFF
	var curvature := PackedFloat32Array()
	var steep := PackedFloat32Array()
	curvature.resize(count)
	steep.resize(count)
	# One more sample around the rect: a point near its edge interpolates across it.
	var rect := samples.grow(1).intersection(Rect2i(0, 0, columns, rows))
	TerrainRules.store_fields(
		TerrainRules.sample_fields(heights, columns, rows, step, rect), columns, curvature, steep
	)
	var near_face := face_proximity(heights, columns, rows, step, rect)
	var painted := _painted_fields_from(
		sw, doc.surface_ids, columns, rows, rect, built_surfaces, cliff_surfaces
	)
	var painted_total: PackedFloat32Array = painted.total
	var built: PackedFloat32Array = painted.built
	var rock: PackedFloat32Array = painted.rock
	var ash: PackedFloat32Array = painted.ash
	var paints := not painted_total.is_empty()
	var fringe := (
		_built_fringe_from(sw, doc.surface_ids, columns, rows, step, rect, built_surfaces)
		if paints
		else PackedFloat32Array()
	)
	var wet_on := wet.size() == count * WaterDressing.CHANNELS
	# Walls and fences clear plants along their sides as a footbridge's deck does.
	var crossings: Array[Crossing] = doc.crossings.duplicate()
	crossings.append_array(WallGeometry.clearance_crossings(doc))
	# Structures clear everything under their footprint and a margin around it.
	crossings.append_array(StructureGeometry.clearance_crossings(doc))
	# A village's fields clear the wild cover over their painted ground (VillageFieldGround).
	crossings.append_array(VillageFieldGround.clearance_crossings(doc))
	facts["fringed"] = not fringe.is_empty()
	facts["wet"] = wet_on
	var cropped := not crop.is_empty()
	return func(p: Vector2, role: int) -> Vector3:
		var base := role & ROLE_BITS
		var s := (p + half) / step
		var n: Vector3
		var fields: Vector2
		var y: float
		if cropped:
			n = ScatterGenerator.triangle_normal_crop(
				heights, columns, rows, full_cols, full_rows, ox, oz, s, step
			)
			fields = ScatterGenerator.field_at_crop(
				curvature, steep, columns, rows, full_cols, full_rows, ox, oz, s
			)
			y = ScatterGenerator.triangle_height_crop(
				heights, columns, rows, full_cols, full_rows, ox, oz, s
			)
		else:
			n = ScatterGenerator.triangle_normal(heights, columns, rows, s, step)
			fields = TerrainRules.field_at(curvature, steep, columns, rows, s)
			y = ScatterGenerator.triangle_height(heights, columns, rows, s)
		var rule := TerrainRules.weights(n.y, fields, p, y, seed_value)
		var built_weight := 0.0
		var ash_weight := 0.0
		var held := 0.0
		var yielding := 0.0
		if paints:
			var lookup := (TerrainRules.painted_lookup(p, seed_value) + half) / step
			var total: float = (
				ScatterGenerator.bilinear_crop(
					painted_total, columns, rows, full_cols, full_rows, ox, oz, lookup
				)
				if cropped
				else ScatterGenerator.bilinear(painted_total, columns, rows, lookup)
			)
			if total > 0.0:
				var shaped := TerrainRules.shape_painted(total, p, seed_value)
				var scale := shaped / total
				if cropped:
					built_weight = (
						ScatterGenerator.bilinear_crop(
							built, columns, rows, full_cols, full_rows, ox, oz, lookup
						)
						* scale
					)
					if scorches(role):
						ash_weight = (
							ScatterGenerator.bilinear_crop(
								ash, columns, rows, full_cols, full_rows, ox, oz, lookup
							)
							* scale
						)
					held = (
						ScatterGenerator.bilinear_crop(
							rock, columns, rows, full_cols, full_rows, ox, oz, lookup
						)
						* scale
					)
				else:
					built_weight = ScatterGenerator.bilinear(built, columns, rows, lookup) * scale
					if scorches(role):
						ash_weight = ScatterGenerator.bilinear(ash, columns, rows, lookup) * scale
					held = ScatterGenerator.bilinear(rock, columns, rows, lookup) * scale
				yielding = maxf(shaped - held, 0.0)
		var water := Vector3.ZERO
		if wet_on:
			water = (
				ScatterTerrain.water_sample_crop(
					wet, columns, rows, full_cols, full_rows, ox, oz, s
				)
				if cropped
				else WaterDressing.sample(wet, columns, rows, s)
			)
		var shares := TerrainRules.compose_water(
			yielding, held, rule, Vector2(water.x, water.y), water.z
		)
		# Ash is ground paint: like built paint it covers walkable ground only (shares[3]).
		var paved := (built_weight + ash_weight) * shares[3] + held
		var open := 1.0 - shares[1] - smoothstep(PAVED_CLEAR_START, PAVED_CLEAR_FULL, paved)
		if base == ROLE_TREE or base == ROLE_SHRUB:
			var face: float = (
				ScatterGenerator.bilinear_crop(
					near_face, columns, rows, full_cols, full_rows, ox, oz, s
				)
				if cropped
				else ScatterGenerator.bilinear(near_face, columns, rows, s)
			)
			if base == ROLE_TREE:
				open *= 1.0 - smoothstep(TREE_FACE_START, TREE_FACE_FULL, face)
			else:
				open *= 1.0 - smoothstep(SHRUB_FACE_START, SHRUB_FACE_FULL, face)
		var flower := (role & FLOWER_BIT) != 0
		if (base == ROLE_TALL_COVER or base == ROLE_SHRUB or flower) and not fringe.is_empty():
			var beside: float = (
				ScatterGenerator.bilinear_crop(
					fringe, columns, rows, full_cols, full_rows, ox, oz, s
				)
				if cropped
				else ScatterGenerator.bilinear(fringe, columns, rows, s)
			)
			var verge := smoothstep(FRINGE_START, FRINGE_FULL, beside)
			open *= 1.0 + FLOWER_VERGE_GATHER * verge if flower else 1.0 - verge
		if water != Vector3.ZERO:
			open *= wet_factor(role, water)
		if not crossings.is_empty():
			var extra := 0.0
			if base == ROLE_TREE:
				extra = CrossingGeometry.CLEAR_TREE_M
			elif base == ROLE_SHRUB or base == ROLE_ROCK:
				extra = CrossingGeometry.CLEAR_SHRUB_M
			open *= CrossingGeometry.clearance(crossings, p, extra)
		return Vector3(maxf(open, 0.0), shares[1], shares[2])


## What the water leaves of a species of plan role `role` (plan_role(): ROLE_* plus the
## water bits) at a point with wet dressing `water` (WaterDressing.sample(): bed weight,
## shore weight, depth meters); see the header. Above 1 where an edge species gathers.
static func wet_factor(role: int, water: Vector3) -> float:
	var bed := water.x
	var shore := water.y
	if (role & EDGE_EMERGENT) != 0:
		var f := 1.0 - smoothstep(EMERGENT_DEPTH_START_M, EMERGENT_DEPTH_FULL_M, water.z)
		# Not on a dry channel bed (a riffle between reaches, under its white water).
		f *= 1.0 - smoothstep(0.5, 0.9, bed) * (1.0 - smoothstep(0.0, 0.05, water.z))
		return f * (1.0 + EDGE_BOOST * maxf(shore, bed))
	var dry := 1.0 - smoothstep(WET_CLEAR_START, WET_CLEAR_FULL, bed)
	if (role & EDGE_BANK) != 0:
		return dry * (1.0 + EDGE_BOOST * shore)
	if (role & ARID_BIT) != 0:
		return dry * (1.0 - smoothstep(ARID_SHORE_START, ARID_SHORE_FULL, shore))
	match role & ROLE_BITS:
		ROLE_TREE:
			return dry * (1.0 - smoothstep(TREE_SHORE_START, TREE_SHORE_FULL, shore))
		ROLE_SHRUB:
			var thin := smoothstep(SHRUB_SHORE_START, SHRUB_SHORE_FULL, shore)
			return dry * (1.0 - (1.0 - SHRUB_SHORE_KEEP) * thin)
		ROLE_TALL_COVER:
			return dry * (1.0 - smoothstep(TALL_SHORE_START, TALL_SHORE_FULL, shore))
		# Rocks clear off the sand ring as tall cover does. A rock is judged by its origin, and
		# a boulder rooted on the ring would stand half in the water; a held stroke sinks them
		# by the same ring (live_solid_keep).
		ROLE_ROCK:
			return dry * (1.0 - smoothstep(TALL_SHORE_START, TALL_SHORE_FULL, shore))
	if (role & FLOWER_BIT) != 0:
		return dry * (1.0 - FLOWER_SHORE_THIN * shore)
	return dry


## What a held Water stroke's give-way clears of a species of plan role `role` on the sand ring
## (shaders/live_water_hide.gdshaderinc, instance uniform live_shore_clear): 1.0 when the finished
## rule (wet_factor) takes most of it off a full shore (tall cover, shrubs, trees, arid species),
## 0.0 when it keeps it there (ground cover, flowers, rocks, bank and emergent species), so the
## held stroke hides nothing the finished scatter brings back at the settle.
static func held_shore_clear(role: int) -> float:
	return 1.0 if wet_factor(role, Vector3(0.0, 1.0, 0.0)) < HELD_SHORE_KEEP else 0.0


## The held give-way's keep for plan role `role` at wet dressing `bed`, `shore` (the CPU twin
## of live_wet_keep at full strength; tests).
static func held_wet_keep(role: int, bed: float, shore: float) -> float:
	var dry := 1.0 - smoothstep(WET_CLEAR_START, WET_CLEAR_FULL, bed)
	var ring := smoothstep(TALL_SHORE_START, TALL_SHORE_FULL, shore)
	return dry * (1.0 - held_shore_clear(role) * ring)


## The scale a still solid (rock, log, litter) of plan role `role` keeps under a held stroke at wet
## dressing `bed`, `shore` with the water `depth` meters deep at its origin (the CPU twin of
## live_solid_keep at full strength; tests): the finished rule's bed keep, but only once the water
## stands there (the plants' give-way's depth ease), so a solid ahead of the water or on a film
## stands; times its sand ring keep (a rock the ring clears sinks as the held
## ring arrives, as the finished scatter drops it).
static func held_solid_keep(role: int, bed: float, shore: float, depth: float) -> float:
	var give := 1.0 - smoothstep(0.0, LIVE_GIVE_DEPTH_M, depth)
	var in_bed := 1.0 - smoothstep(WET_CLEAR_START, WET_CLEAR_FULL, bed)
	var ring := 1.0 - held_shore_clear(role) * smoothstep(TALL_SHORE_START, TALL_SHORE_FULL, shore)
	return maxf(in_bed, give) * ring


## held_shore_clear() of the species rule `rule` (AuthoredScatter's species record).
static func shore_clear_of(rule: Dictionary) -> float:
	return held_shore_clear(plan_role(rule))


## The mass shoulder (map meters) of the species rule `rule`: its clump's shoulder_m when it grows
## in masses (ScatterMass.shoulder_keep stands each tuft back that far from where its ground thins),
## else 0. A held Water stroke's give-way stands the species back as far (live_wet_keep).
static func shoulder_of(rule: Dictionary) -> float:
	var clump: Variant = rule.get("clump", {})
	if not clump is Dictionary or float((clump as Dictionary).get("mass", 0.0)) < 0.5:
		return 0.0
	return maxf(float((clump as Dictionary).get("shoulder_m", 0.0)), 0.0)


## Sets the held give-way's per-node rules of a species (AuthoredScatter's record `species`) on
## its chunk node `node` (shaders/live_water_hide.gdshaderinc): the sand ring's clear and the mass
## shoulder, the latter in world meters (the node's scale), so the hold folds what the finished
## scatter drops.
static func set_live_rules(node: GeometryInstance3D, species: Dictionary) -> void:
	var clear: float = species.get("shore_clear", 1.0)
	node.set_instance_shader_parameter(AuthoredScatter.SHORE_CLEAR_UNIFORM, clear)
	var shoulder := float(species.get("shoulder", 0.0))
	if shoulder > 0.0 and node.is_inside_tree():
		shoulder *= absf(node.global_basis.get_scale().x)
	node.set_instance_shader_parameter(&"live_shoulder_m", shoulder)  # the shader's instance uniform
	node.set_instance_shader_parameter(&"live_rock", species.get("rock", Vector2.ZERO))


## The rock prop size the held sink reads (live_water_hide.gdshaderinc live_rock_sink):
## (height, footprint radius) at scale 1, as WaterWetRocks.rule passes them to
## WaterCarve.keeps_rock; Vector2.ZERO when asset `asset_id` (species rule `rule`) is not a rock.
static func rock_size_of(asset_id: String, rule: Dictionary, palette_root: String) -> Vector2:
	if not RockKeep.is_rock(rule):
		return Vector2.ZERO
	var size: Variant = PaletteLibrary.asset(asset_id, palette_root).get("dimensions_m")
	var tall: float = (size as Vector3).y if size is Vector3 else 0.5
	return Vector2(tall, RockKeep.footprint_radius(asset_id, palette_root))


## The held give-way's keep of a mass tuft whose own held keep (held_wet_keep) is `own` and whose
## four shoulder probes (shoulder_of() away along +x, -x, +z, -z) keep `probes`: ScatterMass
## .shoulder_keep's ease over the least probe's share of `own`, times `own` (the CPU twin of
## live_wet_keep with live_shoulder_m set; tests).
static func held_shoulder_keep(own: float, probes: PackedFloat32Array) -> float:
	if own <= 0.0:
		return own
	var least := 1.0
	for probe in probes:
		least = minf(least, probe / own)
	return own * smoothstep(ScatterMass.SHOULDER_LO, ScatterMass.SHOULDER_HI, least)


## The path fringe for the samples of `rect` as a whole-grid array (see the header): the
## built weight box-averaged over FRINGE_RADIUS_M, or an empty array when nothing built is
## painted.
static func _built_fringe(
	doc: MapDocument, rect: Rect2i, built_surfaces: PackedStringArray
) -> PackedFloat32Array:
	return _built_fringe_from(
		doc.surface_weights,
		doc.surface_ids,
		doc.samples_x(),
		doc.samples_z(),
		doc.sample_step(),
		rect,
		built_surfaces
	)


static func _built_fringe_from(
	weights: PackedByteArray,
	surface_ids: PackedStringArray,
	columns: int,
	rows: int,
	step: Vector2,
	rect: Rect2i,
	built_surfaces: PackedStringArray
) -> PackedFloat32Array:
	var k := maxi(1, roundi(FRINGE_RADIUS_M / maxf(minf(step.x, step.y), 1e-4)))
	var grown := rect.grow(k).intersection(Rect2i(0, 0, columns, rows))
	var built: PackedFloat32Array = (
		_painted_fields_from(
			weights, surface_ids, columns, rows, grown, built_surfaces, PackedStringArray()
		)
		. built
	)
	if built.is_empty():
		return built
	var out := PackedFloat32Array()
	out.resize(columns * rows)
	var means := HeightBrush.box_mean(built, columns, rows, rect, k)
	for z in rect.size.y:
		var row := (rect.position.y + z) * columns + rect.position.x
		for x in rect.size.x:
			out[row + x] = means[z * rect.size.x + x]
	return out


## Face proximity for the samples of `rect` (grid coordinates) as a whole-grid array (zero
## outside `rect`): the steepness nearby (TerrainRules.sample_fields) box-averaged again over
## FACE_NEAR_RADIUS_M, edges replicated. See the header.
static func face_proximity(
	heights: PackedFloat32Array, columns: int, rows: int, step: Vector2, rect: Rect2i
) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(columns * rows)
	var grid := Rect2i(0, 0, columns, rows)
	var inner := rect.intersection(grid)
	if not inner.has_area() or heights.size() < columns * rows:
		return out
	var k := maxi(1, roundi(FACE_NEAR_RADIUS_M / maxf(minf(step.x, step.y), 1e-4)))
	# The steepness nearby over the rect grown by the second window (box_mean reads it there).
	var steep := PackedFloat32Array()
	steep.resize(columns * rows)
	var scratch := PackedFloat32Array()
	scratch.resize(columns * rows)
	TerrainRules.store_fields(
		TerrainRules.sample_fields(heights, columns, rows, step, inner.grow(k).intersection(grid)),
		columns,
		scratch,
		steep
	)
	var means := HeightBrush.box_mean(steep, columns, rows, inner, k)
	for z in inner.size.y:
		var row := (inner.position.y + z) * columns + inner.position.x
		for x in inner.size.x:
			out[row + x] = means[z * inner.size.x + x]
	return out


## The painted total, the built weight and the painted rock weight (0..1) per sample of
## `rect` (whole-grid arrays, empty when the document has no painted surfaces).
static func _painted_fields(
	doc: MapDocument,
	rect: Rect2i,
	built_surfaces: PackedStringArray,
	cliff_surfaces: PackedStringArray
) -> Dictionary:
	return _painted_fields_from(
		doc.surface_weights,
		doc.surface_ids,
		doc.samples_x(),
		doc.samples_z(),
		rect,
		built_surfaces,
		cliff_surfaces
	)


static func _painted_fields_from(
	weights: PackedByteArray,
	surface_ids: PackedStringArray,
	columns: int,
	rows: int,
	rect: Rect2i,
	built_surfaces: PackedStringArray,
	cliff_surfaces: PackedStringArray
) -> Dictionary:
	var count := columns * rows
	var total_field := PackedFloat32Array()
	var built := PackedFloat32Array()
	var rock := PackedFloat32Array()
	var ash := PackedFloat32Array()
	if surface_ids.is_empty() or weights.size() != count * MapDocument.SURFACE_BYTES:
		return {"total": total_field, "built": built, "rock": rock, "ash": ash}
	total_field.resize(count)
	built.resize(count)
	rock.resize(count)
	ash.resize(count)
	# Per slot what its weight counts toward: 0 only the total, 1 built, 2 rock, 3 ash.
	var kind := PackedByteArray()
	kind.resize(MapDocument.MAX_SURFACES)
	for s in surface_ids.size():
		if built_surfaces.has(surface_ids[s]):
			kind[s] = 1
		elif cliff_surfaces.has(surface_ids[s]):
			kind[s] = 2
		elif surface_ids[s] in SCORCHED_SURFACES:
			kind[s] = 3
	var plane := count * MapDocument.SURFACE_CHANNELS
	var used := surface_ids.size()
	for z in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x):
			var i := z * columns + x
			var at := i * MapDocument.SURFACE_CHANNELS
			if weights[plane + at] == 0:
				continue
			var total := 0
			var b := 0
			var r := 0
			var a := 0
			for e in MapDocument.SURFACE_ENTRIES:
				var weight := weights[plane + at + e]
				if weight == 0:
					break
				var slot := weights[at + e]
				if slot >= used:
					continue
				total += weight
				match kind[slot]:
					1:
						b += weight
					2:
						r += weight
					3:
						a += weight
			if total == 0:
				continue
			total_field[i] = total / 255.0
			built[i] = b / 255.0
			rock[i] = r / 255.0
			ash[i] = a / 255.0
	return {"total": total_field, "built": built, "rock": rock, "ash": ash}


## Painted density `value` as a species of ground role `role` reads it, given the sampler's
## value `g` for that role: rock_density for ROLE_ROCK, density otherwise. A bank species
## (EDGE_BANK) keeps its gathering on the wet shore above 1: the generator reads the
## excess to let a clumped one (ferns) fill the bank beyond its clumps
## (ScatterGenerator._evaluate), and the size-class response clamps the rest to 1.
## A flower (FLOWER_BIT) keeps its gathering on a path's verge the same way, up to
## 1 + FLOWER_VERGE_FILL; nowhere else does its sampler value pass 1.
static func species_density(value: float, g: Vector3, role: int) -> float:
	if role == ROLE_ROCK:
		return rock_density(value, g)
	if (role & EDGE_BANK) != 0:
		return maxf(value * g.x * (1.0 - SCREE_THIN * g.z), 0.0)
	if (role & FLOWER_BIT) != 0:
		return clampf(value * g.x * (1.0 - SCREE_THIN * g.z), 0.0, 1.0 + FLOWER_VERGE_FILL)
	return density(value, g)


## The most species_density(value, g, role) can be for any sampler value `g` a sampler() whose
## facts are `fringed` and `wet` gives, at a point whose painted density is `value` (0 or more).
## ScatterGenerator asks it before the sampler itself, which is most of a candidate's cost on a
## document: a candidate whose uniform clears the response to this ceiling is rejected whatever
## the sampler would say.
##
## The bound reads sampler()'s shape, so keep the two in step (test_scatter_ground_rules checks it
## on painted, wet and crossed ground): the open share g.x is 1 less the cliff share and the paved
## clearing (each 0 or more), times factors of at most 1 (tier faces, a tall cover's verge, the
## water for most roles, crossings), except a flower's verge (at most 1 + FLOWER_VERGE_GATHER,
## drawn only with a fringe) and an edge species' shore (wet_factor: at most 1 + EDGE_BOOST, read
## only with wet dressing); the scree share g.z is 0..1.
static func density_ceiling(value: float, role: int, fringed: bool, wet: bool) -> float:
	var most := 1.0
	if fringed and (role & FLOWER_BIT) != 0:
		most *= 1.0 + FLOWER_VERGE_GATHER
	if wet and (role & (EDGE_EMERGENT | EDGE_BANK)) != 0:
		most *= 1.0 + EDGE_BOOST
	if role == ROLE_ROCK:
		return minf(value * (1.0 + SCREE_ROCK_BOOST), 1.0) * most
	return value * most


## Painted density `density` as every species but rock reads it, given a sampler value `g`
## (at most 1: an edge species gathering on a bank reaches full density, no more).
static func density(value: float, g: Vector3) -> float:
	return minf(value * g.x * (1.0 - SCREE_THIN * g.z), 1.0)


## Painted density as rock species read it, given a sampler value `g`.
static func rock_density(value: float, g: Vector3) -> float:
	return minf(value * (1.0 + SCREE_ROCK_BOOST * g.z), 1.0) * g.x
