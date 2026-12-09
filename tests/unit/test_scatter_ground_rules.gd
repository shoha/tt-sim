extends GutTest

## ScatterGenerator.document_fields and the ground's automatic dressing (TerrainRules):
## plants thin on automatic rock and under painted built surfaces, a hand-painted ground
## surface yields to the rock on a face (P3-6), rock species gather on the scree at a
## cliff's foot, and trees keep back from tier faces (P3-7).

const FOREST := "temperate_forest_summer_s1"
const DENSITY := 128
## The step runs along world x = STEP_X.
const STEP_X := 3.0


func _doc() -> MapDocument:
	var doc := MapDocument.create_flat(Vector2i(20, 20), "grass", "test", 21)
	doc.biome_ids = PackedStringArray([FOREST])
	var slots := PackedByteArray()
	var density := PackedByteArray()
	slots.resize(doc.sample_count())
	density.resize(doc.sample_count())
	slots.fill(1)
	density.fill(DENSITY)
	doc.biome_slots = slots
	doc.biome_density = density
	for z in doc.samples_z():
		for x in doc.samples_x():
			if doc.sample_to_world(Vector2(x, z)).x > STEP_X:
				doc.heights[doc.sample_index(x, z)] = 1.524
	return doc


func _paint(doc: MapDocument, surface: String, low: Vector2, high: Vector2) -> void:
	var slot := doc.ensure_surface(surface)
	for z in doc.samples_z():
		for x in doc.samples_x():
			var p := doc.sample_to_world(Vector2(x, z))
			if p.x >= low.x and p.x <= high.x and p.y >= low.y and p.y <= high.y:
				doc.set_surface_weight(doc.sample_index(x, z), slot, 255)


## The middle of the face: halfway between the last low and first high sample columns.
func _face_x(doc: MapDocument) -> float:
	var s := doc.world_to_sample(Vector2(STEP_X, 0.0)).x
	return doc.sample_to_world(Vector2(floorf(s) + 0.5, 0.0)).x


func test_plants_thin_on_rock_and_under_built_paint() -> void:
	var doc := _doc()
	_paint(doc, "cobblestone", Vector2(-12, -3), Vector2(-8, 3))
	var fields := ScatterGenerator.document_fields(
		doc, FOREST, Rect2(), PackedStringArray(["cobblestone"])
	)
	var base := DENSITY / 255.0
	var open: float = fields.density_at.call(Vector2(-3.0, 0.0))
	assert_almost_eq(open, base, 1e-6, "flat, unpainted ground keeps its density")
	var face_x := _face_x(doc)
	var worst_face := 0.0
	for z in range(-8, 9):
		worst_face = maxf(worst_face, fields.density_at.call(Vector2(face_x, z)))
	assert_lt(worst_face, 0.01, "nothing grows on the rock face")
	assert_eq(fields.density_at.call(Vector2(-10.0, 0.0)), 0.0, "a road clears its plants")
	assert_eq(fields.rock_density_at.call(Vector2(-10.0, 0.0)), 0.0, "rocks too")


func test_painted_ground_yields_to_the_rock_on_faces() -> void:
	# The user's cliff-face decision (2026-09-27): ground paint covers walkable ground only.
	var doc := _doc()
	_paint(doc, "grass", Vector2(STEP_X - 2.0, -4), Vector2(STEP_X + 2.0, 4))
	var fields := ScatterGenerator.document_fields(
		doc, FOREST, Rect2(), PackedStringArray(["cobblestone"])
	)
	var face: float = fields.density_at.call(Vector2(_face_x(doc), 0.0))
	assert_lt(face, 0.01, "grass painted over the face: still rock, nothing grows")


func test_rocks_gather_on_the_scree() -> void:
	var doc := _doc()
	var fields := ScatterGenerator.document_fields(doc, FOREST, Rect2(), PackedStringArray())
	var base := DENSITY / 255.0
	var gathered := 0
	var wrong := 0
	var foot_x := _face_x(doc) - 0.6
	for k in 80:
		var p := Vector2(foot_x, -10.0 + k * 0.25)
		var plants: float = fields.density_at.call(p)
		var rocks: float = fields.rock_density_at.call(p)
		if rocks > base + 0.01:
			gathered += 1
			if plants >= base:
				wrong += 1
		elif not is_equal_approx(rocks, plants) and rocks < plants:
			wrong += 1
	assert_gt(gathered, 10, "along the foot, rock species are denser than painted")
	assert_eq(wrong, 0, "where rocks gather the other plants thin, never the reverse")
	var far: float = fields.rock_density_at.call(Vector2(-10.0, 0.0))
	assert_almost_eq(far, base, 1e-6, "no boost away from cliffs")


func _tree_rule() -> Dictionary:
	return {
		"key": "tree",
		"kind": "tree",
		"size_class": "large",
		"density_per_m2": 0.6,
		"min_spacing_m": 0.6,
		"assets": ["test/Tree"],
		"width_m": 5.0,
	}


func test_footing_sag_is_large_on_a_rim_and_zero_back_from_it_and_on_slopes() -> void:
	var doc := _doc()
	var fields := ScatterGenerator.document_fields(doc, FOREST)
	var r := GroundSnap.footing_radius(_tree_rule())
	var top_edge := _face_x(doc) + 0.25
	var sag_rim := GroundSnap.footing_sag(fields.height_at, Vector2(top_edge, 0.0), r)
	assert_gt(sag_rim, GroundSnap.FOOTING_SAG_M, "a trunk on the rim hangs over the drop")
	var back := GroundSnap.footing_sag(fields.height_at, Vector2(top_edge + 1.0, 0.0), r)
	assert_almost_eq(back, 0.0, 1e-5, "a metre back it stands on flat ground")
	var slope := func(p: Vector2) -> float: return p.x * 0.7
	assert_almost_eq(GroundSnap.footing_sag(slope, Vector2(1, 2), r), 0.0, 1e-5, "even slope")
	assert_eq(GroundSnap.footing_radius({"size_class": "ground", "width_m": 1.5}), 0.0)
	assert_eq(
		GroundSnap.footing_radius({"kind": "rock", "size_class": "small", "width_m": 0.2}), 0.0
	)
	assert_gt(
		GroundSnap.footing_radius({"kind": "rock", "size_class": "medium", "width_m": 1.7}), 0.4
	)


func test_no_generated_tree_stands_on_a_rim_and_trees_a_metre_back_remain() -> void:
	var doc := _doc()
	var fields := ScatterGenerator.document_fields(doc, FOREST)
	var species: Array[Dictionary] = [_tree_rule()]
	var bounds := Rect2(-10, -10, 20, 20)
	var one := func(_p: Vector2) -> float: return 1.0
	var rows := ScatterGenerator.generate(
		"test",
		species,
		one,
		fields.height_at,
		fields.normal_at,
		5,
		ScatterGenerator.cells_in_bounds(bounds),
		bounds
	)
	var flat: PackedFloat32Array = rows.get("test/Tree", PackedFloat32Array())
	var r := GroundSnap.footing_radius(_tree_rule())
	var face_x := _face_x(doc)
	var near_rim := 0
	var back := 0
	for i in range(0, flat.size(), MapDocument.ROW_STRIDE):
		var p := Vector2(flat[i], flat[i + 2])
		assert_lt(GroundSnap.footing_sag(fields.height_at, p, r), GroundSnap.FOOTING_SAG_M)
		if p.x > face_x and p.x < face_x + r * 0.8:
			near_rim += 1
		if p.x > face_x + 1.0 and p.x < face_x + 2.0:
			back += 1
	assert_eq(near_rim, 0, "no tree with its trunk over the rim")
	assert_gt(back, 3, "trees a metre back from the rim remain")


func test_a_prop_at_a_rim_beds_on_the_lowest_ground_under_its_base() -> void:
	var doc := _doc()
	var grid := GroundSnap.grid_of(doc)
	var r := GroundSnap.footing_radius(_tree_rule())
	var rim := Vector2(_face_x(doc) + 0.25, 0.0)
	assert_almost_eq(GroundSnap.lowest_under(doc.heights, grid, rim, r), 0.0, 1e-5, "base low")
	assert_almost_eq(GroundSnap.lowest_under(doc.heights, grid, rim, 0.0), 1.524, 1e-5)
	# Re-bedding after a sculpt stroke: a prop on flat ground that is now a rim sinks.
	var flat := PackedFloat32Array()
	flat.resize(doc.sample_count())
	var row := PropRows.make_row(Vector3(rim.x, 0.0, rim.y), Vector3.UP, false, 0.3, 1.0)
	var window := Rect2(-20, -20, 40, 40)
	var sunk := GroundSnap.rebed_props(row, row, flat, doc.heights, grid, false, window, r)
	assert_almost_eq(sunk.rows[1], 0.0, 1e-5, "its base touches the low ground")
	var origin := GroundSnap.rebed_props(row, row, flat, doc.heights, grid, false, window)
	# Rows are on the saved grid (MapDocumentIO.ROW_STEP).
	assert_almost_eq(
		origin.rows[1], 1.524, MapDocumentIO.ROW_STEP, "without a footprint: the origin's height"
	)


func test_tall_cover_and_shrubs_thin_beside_paths_and_short_cover_stays() -> void:
	# P3-7: tall grass on a path's shoulder hid a narrow path from the game camera.
	var doc := _doc()
	_paint(doc, "cobblestone", Vector2(-12, -0.5), Vector2(-4, 0.5))
	var fields := ScatterGenerator.document_fields(
		doc, FOREST, Rect2(), PackedStringArray(["cobblestone"])
	)
	var at: Callable = fields.species_density_at
	var base := DENSITY / 255.0
	var shoulder := Vector2(-8.0, 1.0)
	var clear := Vector2(-8.0, 3.0)
	assert_lt(at.call(shoulder, ScatterGround.ROLE_TALL_COVER), 0.01, "no tall grass on it")
	assert_lt(at.call(shoulder, ScatterGround.ROLE_SHRUB), 0.01, "nor shrubs")
	assert_almost_eq(at.call(shoulder, ScatterGround.ROLE_COVER), base, 1e-6, "short cover")
	assert_almost_eq(at.call(shoulder, ScatterGround.ROLE_TREE), base, 1e-6, "trees stay")
	assert_almost_eq(at.call(clear, ScatterGround.ROLE_TALL_COVER), base, 1e-6, "3 m out")
	# The real meadow. Since treecube 20d9451 (the grass rework) its grass stands 0.35 to 0.58 m,
	# under TALL_COVER_M, so grass clumps have their own line (GRASS_TALL_COVER_M, user
	# 2026-10-14): the clumps, the tall grass and the gold drift thin beside paths again, the
	# sprig (0.25 m) stays.
	var tall := ScatterGround.ROLE_TALL_COVER
	var cover := ScatterGround.ROLE_COVER
	var flower := ScatterGround.FLOWER_BIT
	var meadow := _roles("grassland_meadow_summer_s1")
	assert_eq(meadow.get("grass"), tall, "meadow clumps")
	assert_eq(meadow.get("tall_grass"), tall, "meadow tall grass")
	assert_eq(meadow.get("dry_drift"), tall, "meadow gold drift")
	assert_eq(meadow.get("sprig"), cover, "meadow sprig")
	# Flowers carry the water rules' flower bit (P4-3) on top of their ground role, and are
	# never tall cover (flowered verges, user 2026-10-14): the daisy, poppy and lavender (0.75 to
	# 0.82 m) stay beside a path with the buttercups and carpets, while the grass thins (and
	# gather there: test_flowers_gather_on_a_paths_verge).
	for key in ["buttercup", "carpet", "daisy", "poppy", "lavender"]:
		assert_eq(meadow.get(key), cover | flower, "meadow %s" % key)
	assert_gt(at.call(shoulder, meadow.lavender), base, "lavender on the verge")
	assert_lt(at.call(shoulder, meadow.grass), 0.01, "the meadow's grass is not")
	assert_eq(meadow.get("bush"), ScatterGround.ROLE_SHRUB)
	# Every flower of every biome: ground cover with the flower bit.
	var flowers := 0
	for entry in PaletteLibrary.biomes():
		for rule in PaletteLibrary.species(entry.id):
			if rule.kind == ScatterGround.FLOWER_KIND:
				flowers += 1
				var role: int = ScatterPlan.build("g", [rule], 1).species[0].ground_role
				assert_eq(role, cover | flower, "%s %s" % [entry.id, rule.key])
	assert_gt(flowers, 10, "the palette's flowers (18 in seven biomes)")
	# Temperate forest: the tall grass thins again and, with the core library's tufts (step S10:
	# plantgen's grass stands taller than treecube's clumps did), so do the clumps; the sprig
	# stays and the fern stays a bank species.
	var forest := _roles(FOREST)
	assert_eq(forest.get("tall_grass"), tall, "forest tall grass")
	assert_eq(forest.get("grass"), tall, "forest clumps")
	assert_eq(forest.get("sprig"), cover, "forest sprig")
	assert_eq(forest.get("fern"), cover | ScatterGround.EDGE_BANK, "fern")
	# Wetland: the sedge thins again, and the grass too (the core library's tufts); the sprig stays.
	var wetland := _roles("wetland_riparian_summer_s1")
	assert_eq(wetland.get("sedge"), tall | ScatterGround.EDGE_EMERGENT, "sedge")
	assert_eq(wetland.get("reeds"), tall | ScatterGround.EDGE_EMERGENT, "reeds")
	assert_eq(wetland.get("grass"), tall, "wetland grass")
	assert_eq(wetland.get("sprig"), cover, "wetland sprig")
	# Savanna and badlands: their tall grass as before, and now their short grass too.
	var savanna := _roles("savanna_summer_s1")
	for key in ["dry_grass", "seed_grass", "short_grass", "rust_grass"]:
		assert_eq(savanna.get(key), tall, "savanna %s" % key)
	var badlands := _roles("rocky_badlands_summer_s1")
	assert_eq(badlands.get("dry_grass"), tall, "badlands dry grass")
	assert_eq(badlands.get("dry_tall"), tall, "badlands tall grass")
	# The low grass of the woodland, alpine and burnt biomes stays, as before.
	var low := {
		"alpine_meadow_summer_s1": ["turf", "tundra_sprig"],
		"burnt_forest_summer_s1": ["burnt_stubble"],
	}
	for biome_id in low:
		var roles := _roles(biome_id)
		for key in low[biome_id]:
			assert_eq(roles.get(key), cover, "%s %s" % [biome_id, key])
	# The lines themselves: grass clumps against GRASS_TALL_COVER_M, the rest against
	# TALL_COVER_M, and a flower never, however tall.
	var line := ScatterGround.GRASS_TALL_COVER_M
	var grass := {"kind": "grass", "size_class": "ground", "height_m": line}
	assert_eq(ScatterGround.role_of(grass), tall)
	grass.height_m = line - 0.01
	assert_eq(ScatterGround.role_of(grass), cover)
	var high := ScatterGround.TALL_COVER_M + 0.5
	assert_eq(
		ScatterGround.role_of({"kind": "flower", "size_class": "ground", "height_m": high}), cover
	)
	assert_eq(
		ScatterGround.role_of({"kind": "cactus", "size_class": "small", "height_m": high}), tall
	)
	assert_eq(
		ScatterGround.role_of({"kind": "grass", "size_class": "small", "height_m": 0.5}), cover
	)


func test_flowers_gather_on_a_paths_verge() -> void:
	# Flowered verges (user 2026-10-14): where the grass thins beside built paint, flowers read
	# their density times 1 + FLOWER_VERGE_GATHER, the excess over 1 kept up to
	# FLOWER_VERGE_FILL, so a clumped flower also grows between its beds there.
	var doc := _doc()
	_paint(doc, "cobblestone", Vector2(-12, -0.5), Vector2(-4, 0.5))
	var fields := ScatterGenerator.document_fields(
		doc, FOREST, Rect2(), PackedStringArray(["cobblestone"])
	)
	var at: Callable = fields.species_density_at
	var base := DENSITY / 255.0
	var flower := ScatterGround.ROLE_COVER | ScatterGround.FLOWER_BIT
	var shoulder := Vector2(-8.0, 1.0)
	var fill := 1.0 + ScatterGround.FLOWER_VERGE_FILL
	assert_almost_eq(at.call(shoulder, flower), fill, 1e-6, "gathered to its cap")
	assert_almost_eq(at.call(Vector2(-8.0, 3.0), flower), base, 1e-6, "3 m out as before")
	assert_lt(at.call(Vector2(-8.0, 0.0), flower), 0.01, "none on the road")
	assert_almost_eq(at.call(shoulder, ScatterGround.ROLE_COVER), base, 1e-6, "cover unchanged")
	assert_lt(at.call(shoulder, ScatterGround.ROLE_TALL_COVER), 0.01, "the grass still thins")
	# The gather multiplies a light paint and caps a heavy one; nothing else passes 1.
	var gathered := Vector3(1.0 + ScatterGround.FLOWER_VERGE_GATHER, 0.0, 0.0)
	var light := 0.1 * gathered.x
	assert_almost_eq(ScatterGround.species_density(0.1, gathered, flower), light, 1e-6)
	assert_almost_eq(ScatterGround.species_density(0.9, gathered, flower), fill, 1e-6)
	assert_almost_eq(
		ScatterGround.species_density(0.9, gathered, ScatterGround.ROLE_COVER), 1.0, 1e-6
	)


func test_density_ceiling_bounds_the_sampler_on_painted_wet_and_tiered_ground() -> void:
	# ground-opt-cpu2: generation rejects a candidate against density_ceiling_at before it asks
	# species_density_at, which is only the same as asking it while the ceiling bounds it
	# everywhere: on the tier face and its scree, a path's verge, and wet dressing of every kind
	# (random bytes in every channel), for every role and water bit.
	var doc := _doc()
	_paint(doc, "cobblestone", Vector2(-12, -0.5), Vector2(-4, 0.5))
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var wet := PackedByteArray()
	wet.resize(doc.sample_count() * WaterDressing.CHANNELS)
	for i in wet.size():
		wet[i] = rng.randi_range(0, 255)
	doc.water_dressing = wet
	var fields := ScatterGenerator.document_fields(
		doc, FOREST, Rect2(), PackedStringArray(["cobblestone"])
	)
	var at: Callable = fields.species_density_at
	var ceiling: Callable = fields.density_ceiling_at
	var roles := PackedInt32Array()
	for base in [
		ScatterGround.ROLE_COVER,
		ScatterGround.ROLE_ROCK,
		ScatterGround.ROLE_TREE,
		ScatterGround.ROLE_SHRUB,
		ScatterGround.ROLE_TALL_COVER
	]:
		for bits in [
			0,
			ScatterGround.FLOWER_BIT,
			ScatterGround.EDGE_BANK,
			ScatterGround.EDGE_EMERGENT,
			ScatterGround.ARID_BIT
		]:
			roles.append(base | bits)
	var half := doc.extent_m() * 0.5
	var worst := -INF
	var checked := 0
	for i in 4000:
		var p := Vector2(rng.randf_range(-half.x, half.x), rng.randf_range(-half.y, half.y))
		for role in roles:
			var density: float = at.call(p, role)
			var most: float = ceiling.call(p, role)
			worst = maxf(worst, density - most)
			checked += 1
	assert_eq(checked, 4000 * roles.size())
	assert_true(worst <= 0.0, "the ceiling is never below the density (worst excess %s)" % worst)


## Each species key of `biome_id` to its plan ground_role.
func _roles(biome_id: String) -> Dictionary:
	var roles := {}
	for rule in PaletteLibrary.species(biome_id):
		roles[rule.key] = ScatterPlan.build("g", [rule], 1).species[0].ground_role
	return roles


func test_trees_keep_back_from_tier_faces_and_ground_cover_does_not() -> void:
	# P3-7: terraces must read under a forest, so trees (and shrubs, less) keep back from a
	# face and its lip; ground cover still grows up to the rock.
	var doc := _doc()
	var fields := ScatterGenerator.document_fields(doc, FOREST, Rect2(), PackedStringArray())
	var at: Callable = fields.species_density_at
	var base := DENSITY / 255.0
	var face_x := _face_x(doc)
	for side in [-1.0, 1.0]:
		var lip := Vector2(face_x + side * 1.0, 0.0)
		var clear := Vector2(face_x + side * 5.0, 0.0)
		assert_lt(at.call(lip, ScatterGround.ROLE_TREE), 0.01, "no tree a metre from the face")
		# (Below the face the scree thins it a little, as before P3-7.)
		assert_gt(at.call(lip, ScatterGround.ROLE_COVER), base * 0.9, "cover stays")
		assert_almost_eq(at.call(clear, ScatterGround.ROLE_TREE), base, 1e-6, "trees 5 m out")
		assert_almost_eq(at.call(clear, ScatterGround.ROLE_SHRUB), base, 1e-6, "shrubs 5 m out")
	var three := Vector2(face_x - 3.0, 0.0)
	var two := Vector2(face_x - 2.0, 0.0)
	assert_gt(at.call(three, ScatterGround.ROLE_TREE), at.call(two, ScatterGround.ROLE_TREE))
	assert_gt(
		at.call(two, ScatterGround.ROLE_SHRUB),
		at.call(two, ScatterGround.ROLE_TREE),
		"shrubs come closer than trees"
	)
	assert_eq(fields.density_at.call(two), at.call(two, ScatterGround.ROLE_COVER))
	assert_eq(
		ScatterGround.role_of({"kind": "tree", "size_class": "large"}), ScatterGround.ROLE_TREE
	)
	assert_eq(
		ScatterGround.role_of({"kind": "rock", "size_class": "medium"}), ScatterGround.ROLE_ROCK
	)
	assert_eq(
		ScatterGround.role_of({"kind": "bush", "size_class": "medium"}), ScatterGround.ROLE_SHRUB
	)
	assert_eq(
		ScatterGround.role_of({"kind": "grass", "size_class": "ground"}), ScatterGround.ROLE_COVER
	)


# water-giveway-2 round 6 (critic P1): a held Water stroke's give-way hides on the sand ring only
# what the finished scatter takes off it, so nothing pops back at the release.
func test_held_give_way_keeps_on_the_ring_what_the_finished_rule_keeps() -> void:
	var kept_roles := [
		ScatterGround.ROLE_COVER,
		ScatterGround.ROLE_COVER | ScatterGround.FLOWER_BIT,
		ScatterGround.ROLE_SHRUB | ScatterGround.EDGE_BANK,
	]
	for role: int in kept_roles:
		for shore in [0.3, 0.6, 1.0]:
			var ring := Vector3(0.0, shore, 0.0)
			assert_gt(ScatterGround.wet_factor(role, ring), 0.4, "finished keeps role %d" % role)
			assert_eq(
				ScatterGround.held_wet_keep(role, 0.0, shore), 1.0, "held keeps role %d" % role
			)
		assert_eq(ScatterGround.held_wet_keep(role, 1.0, 1.0), 0.0, "the bed still clears it")
	# Card river-sketch6: rocks clear off the ring as tall cover does.
	for role: int in [
		ScatterGround.ROLE_TALL_COVER, ScatterGround.ROLE_SHRUB, ScatterGround.ROLE_ROCK
	]:
		assert_eq(ScatterGround.held_shore_clear(role), 1.0)
		assert_lt(ScatterGround.held_wet_keep(role, 0.0, 1.0), 0.01, "tall cover still parts")
	var src := FileAccess.get_file_as_string("res://shaders/live_water_hide.gdshaderinc")
	assert_string_contains(src, "instance uniform float live_shore_clear = 1.0;")
	assert_string_contains(src, "1.0 - live_shore_clear * smoothstep(LIVE_SHORE_CLEAR.x")
	var scatter := FileAccess.get_file_as_string("res://utils/authored_scatter.gd")
	assert_eq(scatter.count("ScatterGround.set_live_rules(node, "), 2, "settled and growing nodes")
	var rules := FileAccess.get_file_as_string("res://utils/scatter_ground.gd")
	assert_eq(rules.count("set_instance_shader_parameter(AuthoredScatter.SHORE_CLEAR_UNIFORM"), 1)
	var shrink := FileAccess.get_file_as_string("res://utils/scatter_shrink.gd")
	assert_string_contains(shrink, "ScatterGround.set_live_rules(node, species)")


# Card water-solid-hide: a rock, log or litter piece the finished scatter drops from the water sinks
# while the stroke is held, as the water reaches it; one it keeps (the bank, a film) stands; and its
# dab (the ground patch round its foot) goes with it.
func test_a_dropped_solid_gives_way_while_held_and_a_kept_one_stands() -> void:
	var rock := ScatterGround.ROLE_ROCK
	var deep := 0.3
	assert_lt(ScatterGround.wet_factor(rock, Vector3(1.0, 0.0, deep)), 0.01, "finished drops it")
	assert_eq(ScatterGround.held_solid_keep(rock, 1.0, 0.0, deep), 0.0, "held: sunk in the bed")
	assert_eq(ScatterGround.held_solid_keep(rock, 1.0, 0.0, 0.0), 1.0, "stands until water comes")
	var half := ScatterGround.held_solid_keep(rock, 1.0, 0.0, 0.03)
	assert_true(half > 0.0 and half < 1.0, "eases as the water deepens: %f" % half)
	# Card river-sketch6: a rock on the sand ring goes (a boulder rooted there stood half in the
	# water), held as finished, as the ring arrives whether or not the water stands at its origin.
	assert_lt(ScatterGround.wet_factor(rock, Vector3(0.0, 1.0, 0.0)), 0.01, "finished drops it")
	assert_eq(ScatterGround.held_solid_keep(rock, 0.0, 1.0, 0.0), 0.0, "held sinks the ring's rock")
	assert_gt(ScatterGround.wet_factor(rock, Vector3(0.0, 0.1, 0.0)), 0.99, "finished keeps the bank")
	assert_eq(ScatterGround.held_solid_keep(rock, 0.0, 0.1, deep), 1.0, "held keeps the bank's rock")
	assert_eq(ScatterGround.held_solid_keep(rock, 0.05, 0.1, 0.01), 1.0, "a film keeps it")
	var hide := FileAccess.get_file_as_string("res://shaders/live_water_hide.gdshaderinc")
	assert_string_contains(
		hide, "return max(mix(1.0, bed, s), live_water_give(origin)) * mix(1.0, ring, s);"
	)
	var give := "const float LIVE_WATER_GIVE_DEPTH = %s;" % ScatterGround.LIVE_GIVE_DEPTH_M
	assert_string_contains(hide, give)
	var solid := FileAccess.get_file_as_string("res://painter/shaders/painter_solid.gdshader")
	assert_string_contains(solid, '#include "res://shaders/live_water_hide.gdshaderinc"')
	assert_string_contains(solid, "kept *= live_solid_keep(MODEL_MATRIX[3].xyz);")
	var body := FileAccess.get_file_as_string("res://painter/shaders/painter_ground_body.gdshaderinc")
	assert_string_contains(body, "VERTEX.xz = mix(foot, VERTEX.xz, live_dab_keep(")


func test_a_held_rock_prop_sinks_by_the_finished_rock_rule() -> void:
	# Card river-sketch8: a rock prop (a sculpt's kept rock) skipped the held sink and stood cut flat
	# by the pool's surface until the release dropped it (WaterWetRocks). The shader's rule carries
	# WaterCarve.keeps_rock's numbers, and the size it reads is the one WaterWetRocks passes.
	var hide := FileAccess.get_file_as_string("res://shaders/live_water_hide.gdshaderinc")
	assert_string_contains(hide, "LIVE_ROCK_SUBMERGED = %s;" % WaterCarve.SUBMERGED_MARGIN_M)
	assert_string_contains(hide, "LIVE_ROCK_BLOCKING = %s;" % WaterCarve.BLOCKING_SHARE)
	var solid := FileAccess.get_file_as_string("res://painter/shaders/painter_solid.gdshader")
	assert_string_contains(solid, "live_rock_sink(MODEL_MATRIX[3].xyz, live_rock,")
	var rules := FileAccess.get_file_as_string("res://utils/scatter_ground.gd")
	assert_string_contains(rules, 'set_instance_shader_parameter(&"live_rock"')
	var root := PaletteLibrary.DEFAULT_ROOT
	var rocks := RockKeep.rock_assets(PackedStringArray(["alpine_meadow_summer_s1"]), root)
	assert_false(rocks.is_empty(), "the palette has rocks")
	var asset_id: String = rocks.keys()[0]
	var size := ScatterGround.rock_size_of(asset_id, RockKeep.rule_for_asset(asset_id, root), root)
	assert_almost_eq(size.y, RockKeep.footprint_radius(asset_id, root), 1e-5)
	assert_gt(size.x, 0.0, "a height")
	assert_eq(ScatterGround.rock_size_of("x", {}, root), Vector2.ZERO, "not a rock")


func test_the_held_mass_shoulder_matches_the_finished_one() -> void:
	# Card water-ring round 2: a grass mass's tufts stand back clump shoulder_m from where their
	# ground thins (ScatterMass.shoulder_keep), so the finished scatter drops a band beyond the ring
	# that the held give-way's own rule kept standing until the settle's shrinks folded it, about
	# 1.2 s after the release. The held twin over the held keep gives the finished keep.
	var role := ScatterGround.ROLE_COVER
	var shoulder := 1.2
	# A pond of radius 3 m (bed weight) with a sand ring out to 5 m (shore weight).
	var keep_at := func(at: Vector2, r: int) -> float:
		var d := at.length()
		var bed := 1.0 - smoothstep(2.5, 3.0, d)
		return ScatterGround.held_wet_keep(r, bed, 1.0 - smoothstep(3.0, 5.0, d))
	var ctx := {"species_density_at": keep_at}
	var entry := {"ground_role": role, "mass_zone": {"shoulder": shoulder}}
	assert_eq(ScatterGround.shoulder_of({"clump": {"mass": 1, "shoulder_m": shoulder}}), shoulder)
	assert_eq(ScatterGround.shoulder_of({"clump": {"shoulder_m": shoulder}}), 0.0, "no mass")
	assert_eq(ScatterGround.shoulder_of({}), 0.0, "no clump")
	var folded := 0
	for i in 40:
		var at := Vector2(2.0 + 0.1 * i, 0.3)
		var own: float = keep_at.call(at, role)
		var probes := PackedFloat32Array()
		for dir: Vector2 in ScatterMass.SHOULDER_DIRS:
			probes.append(keep_at.call(at + dir * shoulder, role))
		var finished := own * ScatterMass.shoulder_keep(ctx, entry, at.x, at.y)
		var held := ScatterGround.held_shoulder_keep(own, probes)
		assert_almost_eq(held, finished, 1e-5, "at %s" % at)
		if own > 0.9 and held < 0.1:
			folded += 1
	assert_gt(folded, 3, "the shoulder folds tufts the held rule alone kept standing")
	var src := FileAccess.get_file_as_string("res://shaders/live_water_hide.gdshaderinc")
	assert_string_contains(src, "instance uniform float live_shoulder_m = 0.0;")
	assert_string_contains(src, "own * smoothstep(LIVE_SHOULDER.x, LIVE_SHOULDER.y")
	# The release's fade: both per-vertex rules mix toward 1 by the strength (no 0.5 gate).
	assert_string_contains(src, "return mix(1.0, live_wet_held(p), s);")
	assert_string_contains(src, "LIVE_WATER_GIVE_DEPTH, depth), strength);")
	# Round 4: the grass mark decides its fold at full strength and scales the fold by the strength,
	# so the fade unfolds each tuft in proportion instead of crossing the fold's ease at once.
	var mark := FileAccess.get_file_as_string("res://painter/shaders/painter_grass_mark.gdshader")
	assert_string_contains(mark, "float fold = (1.0 - smoothstep(0.35, 0.65, foot)) * give;")
	assert_false(mark.contains("live_wet_keep(root"), "no strength-mixed keep under the fold's ease")


## Card water-ring round 4: the held keep and the finished keep agree along a fixture river's bank
## (a straight channel 2 m wide with a sand ring to 4 m, the finished density thinning only by the
## water as in a fresh map), for a mass tuft every 0.1 m: the held twin over the held dressing
## equals the finished shoulder keep within 1e-5, so nothing the finished scatter keeps is held
## folded.
func test_the_held_keep_agrees_with_the_finished_one_along_a_river() -> void:
	var shoulder := 1.2
	for role: int in [ScatterGround.ROLE_COVER, ScatterGround.ROLE_TALL_COVER]:
		var keep_at := func(at: Vector2, r: int) -> float:
			var d := absf(at.y)
			var bed := 1.0 - smoothstep(0.8, 1.0, d)
			return ScatterGround.held_wet_keep(r, bed, 1.0 - smoothstep(2.5, 4.0, d))
		var ctx := {"species_density_at": keep_at}
		var entry := {"ground_role": role, "mass_zone": {"shoulder": shoulder}}
		for i in 80:
			var at := Vector2(0.37 * i, 0.5 + 0.1 * i)
			var own: float = keep_at.call(at, role)
			var probes := PackedFloat32Array()
			for dir: Vector2 in ScatterMass.SHOULDER_DIRS:
				probes.append(keep_at.call(at + dir * shoulder, role))
			var finished := own * ScatterMass.shoulder_keep(ctx, entry, at.x, at.y)
			var held := ScatterGround.held_shoulder_keep(own, probes)
			assert_almost_eq(held, finished, 1e-5, "role %d at %s" % [role, at])
