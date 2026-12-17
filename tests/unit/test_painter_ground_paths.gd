extends GutTest

## The painted ground's path surfaces and cliff stone (PainterGroundPaths): every core path
## surface has a pattern, a map's path surfaces take slots with their own tones, the slot map
## marks where each lies, and the cliff stone is warmer than the stone and follows the map's own
## cliff surface; the rock's painted planes meet in a luminous value step.

const BIOMES_DIR := "res://libraries/core/biomes"
const GROUND_BODY := "res://painter/shaders/painter_ground_body.gdshaderinc"


func _doc_with_paths(ids: PackedStringArray) -> MapDocument:
	var doc := MapDocument.create_flat(Vector2i(10, 10), "grass_meadow", "test", 7)
	var n := doc.samples_x() * doc.samples_z()
	doc.surface_ids = ids
	var weights := PackedByteArray()
	weights.resize(n * MapDocument.SURFACE_BYTES)
	# Left half the first surface, right half the second, at full weight.
	for i in n:
		var x := i % doc.samples_x()
		weights[i * 4] = 0 if x < doc.samples_x() / 2 else mini(1, ids.size() - 1)
		weights[n * 4 + i * 4] = 255
	doc.surface_weights = weights
	return doc


func test_every_core_biome_path_surface_is_a_path_with_its_own_pattern() -> void:
	var kinds := {}
	for file in DirAccess.get_files_at(BIOMES_DIR):
		if not file.ends_with(".json"):
			continue
		var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(BIOMES_DIR + "/" + file))
		for id: String in (data.get("ground", {}) as Dictionary).get("paths", []):
			assert_eq(GroundRoles.surface_role(id), "path", "%s paints as a path" % id)
			kinds[id] = GroundRoles.PATH_KINDS[GroundRoles.path_kind(id)]
	assert_eq(kinds.get("cobblestone"), "cobble")
	assert_eq(kinds.get("flagstone"), "plates")
	assert_eq(kinds.get("flagstone_sandstone"), "plates")
	assert_eq(kinds.get("stone_tiles"), "tiles")
	assert_eq(kinds.get("planks"), "planks")
	assert_eq(kinds.get("dirt_road_packed"), "dirt")
	assert_eq(GroundRoles.PATH_KINDS[GroundRoles.path_kind("gravel")], "gravel")
	assert_eq(GroundRoles.path_kind("someone_elses_lane"), 0, "unknown: the plain band")


func test_the_indoor_floors_take_their_kinds_from_their_stated_paint() -> void:
	var kind := func(id: String) -> String: return GroundRoles.PATH_KINDS[GroundRoles.path_kind(id)]
	for pair: Array in [
		["dungeon_ashlar", "ashlar"],
		["crypt_slab", "slabs"],
		["cave_floor", "earth"],
		["hall_tiles", "chequer"],
		["tavern_boards", "planks"],
	]:
		var paint := PaletteLibrary.surface_paint(str(pair[0]))
		assert_eq(str(paint.get("role", "")), "floor", "%s states a floor" % pair[0])
		assert_eq(kind.call(pair[0]), pair[1], "%s draws its stated kind" % pair[0])
		assert_eq(GroundRoles.surface_role(str(pair[0])), "path", "%s paints in a path slot" % pair[0])
	assert_eq(kind.call("marble_slabs"), "dirt", "no word makes a slab: the data does")
	assert_eq(kind.call("flagstone"), "plates", "a flagstone stays crazy paving")
	assert_eq(kind.call("stone_tiles"), "tiles", "plain tiles stay a grid")
	assert_eq(GroundRoles.surface_role("forest_floor"), "floor")


func test_a_stated_paint_is_drawn_as_stated_not_pulled_toward_the_path() -> void:
	var sheet := PainterSheet.load_sheet("core")
	var ids := PackedStringArray(["hall_tiles", "cave_floor"])
	var tones := PainterGroundPaths.tones(sheet, "summer", 48.0, ids)
	var paint := PaletteLibrary.surface_paint("hall_tiles")
	var ramp := PainterGroundPaths.stated_ramp(sheet, "summer", 48.0, paint["tones"])
	for v in 2:
		var t: Array = paint["tones"][v]
		var stated := PainterSheet.lch_of_color(Color(t[0], t[1], t[2]).linear_to_srgb())
		var mid := PainterSheet.lch_of_color(ramp[v * 3 + 1])
		assert_almost_eq(mid.x, stated.x, 0.002, "the chequer's tone %d is its stated lightness" % v)
		assert_almost_eq(mid.y, stated.y, 0.002, "and its stated chroma")
	assert_eq(tones["lit"][0], PainterTones.linear(ramp[2]), "the dark tile's lit step")
	assert_eq(tones["lit"][1], PainterTones.linear(ramp[5]), "the light tile's lit step")
	var hall_size := GroundRoles.PATH_KIND_SIZE[GroundRoles.PATH_KINDS.find("chequer")]
	assert_almost_eq(tones["zoom"][0], hall_size / float(paint["scale_m"]), 0.0001, "its scale")
	assert_eq(tones["zoom"][2], 1.0, "an empty slot draws at its kind's size")
	var cave: Array = PaletteLibrary.surface_paint("cave_floor")["tones"][0]
	var cave_mid := PainterSheet.lch_of_color(Color(cave[0], cave[1], cave[2]).linear_to_srgb())
	var both := PainterGroundPaths.stated_ramp(
		sheet, "summer", 48.0, PaletteLibrary.surface_paint("cave_floor")["tones"]
	)
	var l0 := PainterSheet.lch_of_color(both[1]).x
	var l1 := PainterSheet.lch_of_color(both[4]).x
	assert_almost_eq((l0 + l1) * 0.5, cave_mid.x, 0.002, "one tone: its variants either side")
	assert_lt(cave_mid.x, PainterSheet.tone_lch(sheet, "summer", "path", 48.0).x - 0.3, "dark")


func test_a_stated_floor_keys_the_loose_stones_to_itself() -> void:
	assert_eq(PainterSheet.floor_id("core", "grass_meadow"), "core", "an outdoor ground: the sheet")
	assert_eq(PainterSheet.floor_id("core", ""), "core", "a GLB map: the sheet")
	var core := PainterSheet.load_sheet("core")
	var stone := PainterSheet.tone_lch(core, "summer", "stone", 48.0)
	for floor_id: String in ["cave_floor", "dungeon_ashlar", "crypt_slab"]:
		var id := PainterSheet.floor_id("core", floor_id)
		assert_eq(id, "core@" + floor_id)
		var sheet := PainterSheet.load_sheet(id)
		var t: Array = PaletteLibrary.surface_paint(floor_id)["tones"][0]
		var floor_lch := PainterSheet.lch_of_color(Color(t[0], t[1], t[2]).linear_to_srgb())
		var own := PainterSheet.tone_lch(sheet, "summer", "stone", 48.0)
		assert_lt(absf(own.x - floor_lch.x), absf(stone.x - floor_lch.x), "%s: near the floor" % id)
		assert_lt(own.x, floor_lch.x + 0.02, "%s: no lighter than its floor" % id)
		assert_lt(own.y, floor_lch.y, "%s: grayer than its floor" % id)
		assert_eq(
			PainterSheet.tone_lch(sheet, "summer", "path", 48.0),
			PainterSheet.tone_lch(core, "summer", "path", 48.0),
			"%s: every other role is the sheet's" % id
		)
	assert_eq(PainterSheet.tone_lch(core, "summer", "stone", 48.0), stone, "the sheet is untouched")


func test_a_floor_stone_keeps_its_hue_in_every_step() -> void:
	var core := PainterSheet.load_sheet("core")
	assert_false(PainterSheet.keeps_own_hue(core, "summer", "stone"), "an outdoor sheet: the pulls")
	for floor_id: String in ["cave_floor", "dungeon_ashlar", "crypt_slab"]:
		var sheet := PainterSheet.load_sheet(PainterSheet.floor_id("core", floor_id))
		for mood: String in sheet:
			assert_true(PainterSheet.keeps_own_hue(sheet, mood, "stone"))
			assert_false(PainterSheet.keeps_own_hue(sheet, mood, "path"), "only the stone")
			var mid := PainterSheet.tone_lch(sheet, mood, "stone", 48.0)
			var ramp := PainterTones.ramp(sheet, mood, "stone", 48.0)
			var shade := PainterSheet.lch_of_color(ramp[0])
			var lit := PainterSheet.lch_of_color(ramp[2])
			assert_gt(lit.x, mid.x, "%s %s: the lit step is lighter" % [floor_id, mood])
			assert_lt(shade.x, mid.x, "%s %s: the shade is darker" % [floor_id, mood])
			if mid.y < PainterSheet.GRAY_CHROMA:
				continue
			for c: Color in ramp:
				var at := PainterSheet.lch_of_color(c)
				var turn := absf(fposmod(at.z - mid.z + 180.0, 360.0) - 180.0)
				assert_lt(turn, 20.0, "%s %s: %s within 20 degrees of the stone's hue" % [floor_id, mood, c])


func test_an_indoor_biome_draws_its_base_ground_as_its_own_surface() -> void:
	var sheet := PainterSheet.load_sheet("core")
	for pair: Array in [
		["dungeon", "dungeon_ashlar", "ashlar"],
		["crypt", "crypt_slab", "slabs"],
		["cave", "cave_floor", "earth"],
	]:
		var biome := PaletteLibrary.biome(str(pair[0]) + "_summer_s1")
		assert_eq(str(biome.get("ground_surface", "")), pair[1], "%s's ground" % pair[0])
		assert_eq(GroundRoles.biome_role(str(pair[0])), "path", "%s paints as a path" % pair[0])
		var doc := MapDocument.create_flat(Vector2i(8, 8), str(pair[1]), "test", 3)
		var ids := PainterGroundPaths.slots(doc)
		assert_eq(ids, PackedStringArray([pair[1]]), "the base ground takes the first slot")
		assert_eq(PainterGroundPaths.only_slot(doc, ids), 0, "and lies everywhere")
		var tones := PainterGroundPaths.tones(sheet, "summer", 60.0, ids)
		assert_eq(tones["kind"][0], GroundRoles.PATH_KINDS.find(str(pair[2])))
		var plain := PainterGroundPaths.tones(sheet, "summer", 60.0, PackedStringArray([""]))
		assert_ne(
			(tones["lit"][0] as Vector3).snappedf(0.01),
			(plain["lit"][0] as Vector3).snappedf(0.01),
			"%s paints in its own tone, not the plain path's" % pair[0]
		)


func test_a_far_hue_surface_moves_in_oklab_and_a_near_one_as_before() -> void:
	var base := Vector3(0.7, 0.06, 80.0)
	var blue := Vector3(0.5, 0.065, 262.0)
	assert_true(PainterGroundPaths.far_hue(blue))
	var moved := PainterGroundPaths.toward(base, blue, 1.0)
	var dh := absf(fposmod(moved.z - 262.0 + 180.0, 360.0) - 180.0)
	assert_lt(dh, 20.0, "a blue stone stays blue, not olive (hue %.0f)" % moved.z)
	var ochre := Vector3(0.6, 0.09, 66.0)
	assert_false(PainterGroundPaths.far_hue(ochre))
	assert_eq(
		PainterGroundPaths.toward(base, ochre, 1.0),
		PainterGroundPaths.moved(base, ochre, PainterGroundPaths.PATH_REF, 1.0),
		"every outdoor path surface keeps its tone"
	)


func test_a_far_hue_slots_variants_share_one_hue_and_stay_blue_when_lit() -> void:
	var sheet := PainterSheet.load_sheet("core")
	var mid := Vector3(0.72, 0.07, 261.0)
	var ramp := PainterGroundPaths.slot_ramp(sheet, "summer", 48.0, mid, true)
	var mid0 := PainterSheet.lch_of_color(ramp[1])
	var mid1 := PainterSheet.lch_of_color(ramp[4])
	assert_almost_eq(mid0.z, mid1.z, 1.0, "the two variants differ in value only")
	assert_lt(mid0.x, mid1.x, "the first variant is the darker")
	for k in [2, 5]:
		var lit := PainterSheet.lch_of_color(ramp[k])
		var dh := absf(fposmod(lit.z - 261.0 + 180.0, 360.0) - 180.0)
		assert_lt(dh, 5.0, "a lit blue-gray stays blue-gray (hue %.0f)" % lit.z)
		assert_gt(lit.y, 0.05, "and keeps its chroma")


func test_a_maps_path_surfaces_take_slots_in_order_and_a_meadow_none() -> void:
	var doc := _doc_with_paths(PackedStringArray(["grass_meadow", "cobblestone", "flagstone"]))
	assert_eq(PainterGroundPaths.slots(doc), PackedStringArray(["cobblestone", "flagstone"]))
	doc.base_surface = "dirt_road_packed"
	assert_eq(PainterGroundPaths.slots(doc)[0], "dirt_road_packed", "a path base comes first")


func test_the_slot_map_marks_each_path_where_it_lies_and_one_path_needs_none() -> void:
	var ids := PackedStringArray(["cobblestone", "flagstone"])
	var doc := _doc_with_paths(ids)
	var slots := PainterGroundPaths.slots(doc)
	var image := PainterGroundPaths.slot_image(doc, slots)
	assert_not_null(image, "two paths painted: a slot map")
	var row := doc.samples_z() / 2
	assert_eq(image.get_pixel(1, row).r8, slots.find("cobblestone"), "left: cobble")
	assert_eq(image.get_pixel(doc.samples_x() - 2, row).r8, slots.find("flagstone"), "right: flag")
	var one := _doc_with_paths(PackedStringArray(["cobblestone"]))
	var one_slots := PainterGroundPaths.slots(one)
	assert_null(PainterGroundPaths.slot_image(one, one_slots), "one path: no map")
	assert_eq(PainterGroundPaths.only_slot(one, one_slots), 0)
	var none := _doc_with_paths(PackedStringArray(["grass_meadow"]))
	assert_eq(PainterGroundPaths.only_slot(none, PainterGroundPaths.slots(none)), -1)


func test_each_path_surface_paints_its_own_tone_and_the_mood_moves_them() -> void:
	var sheet := PainterSheet.load_sheet("core")
	var ids := PackedStringArray(["dirt_road_packed", "cobblestone", "flagstone_sandstone"])
	var summer := PainterGroundPaths.tones(sheet, "summer", 60.0, ids)
	assert_eq((summer["lit"] as PackedVector3Array).size(), PainterGroundPaths.MAX_SLOTS * 2)
	assert_eq(summer["kind"][1], GroundRoles.PATH_KINDS.find("cobble"))
	var lch := func(c: Vector3) -> Vector3:
		return PainterSheet.lch_of_color(Color(c.x, c.y, c.z).linear_to_srgb())
	var dirt: Vector3 = lch.call(summer["lit"][0])
	var cobble: Vector3 = lch.call(summer["lit"][2])
	var sand: Vector3 = lch.call(summer["lit"][4])
	assert_lt(cobble.y, dirt.y * 0.5, "a gray cobble is far less chromatic than a dirt road")
	assert_lt(cobble.x, dirt.x, "and darker")
	assert_gt(sand.x, cobble.x + 0.05, "a sandstone flag is a pale warm stone")
	var winter := PainterGroundPaths.tones(sheet, "winter", 24.0, ids)
	assert_ne(
		(winter["lit"][2] as Vector3).snappedf(0.01),
		(summer["lit"][2] as Vector3).snappedf(0.01),
		"the mood moves a path's tone"
	)


func test_the_cliff_stone_is_warmer_than_the_stone_and_follows_its_own_surface() -> void:
	var sheet := PainterSheet.load_sheet("core")
	var stone := PainterSheet.tone_lch(sheet, "summer", "stone", 60.0)
	var cliff := PainterGroundPaths.cliff_tone(sheet, "summer", 60.0, "cliff")
	assert_gt(cliff.y, stone.y, "richer than the gray stone")
	assert_lt(cliff.z, stone.z, "turned warmer (toward orange)")
	var sandstone := PainterGroundPaths.cliff_tone(sheet, "summer", 60.0, "cliff_sandstone")
	assert_gt(sandstone.y, cliff.y, "a sandstone cliff is richer still")
	var basalt := PainterGroundPaths.cliff_tone(sheet, "summer", 60.0, "cliff_basalt")
	assert_lt(basalt.x, cliff.x, "a basalt cliff is darker")
	var night := PainterGroundPaths.cliff_tone(sheet, "summer", -8.0, "cliff")
	assert_lt(night.x, cliff.x, "and the night darkens it")


func test_a_winter_cliff_is_bare_warm_rock_not_the_blue_stone() -> void:
	var sheet := PainterSheet.load_sheet("core")
	var stone := PainterSheet.tone_lch(sheet, "winter", "stone", 24.0)
	assert_gt(stone.z, 200.0, "winter's stone is blue (the reason for cliff-own)")
	var warm := func(h: float) -> bool: return h > 20.0 and h < 110.0
	for surface: String in ["cliff", "cliff_sandstone"]:
		var tone := PainterGroundPaths.cliff_tone(sheet, "winter", 24.0, surface)
		assert_true(warm.call(tone.z), "%s under winter is a warm rock (hue %.0f)" % [surface, tone.z])
	var summer := PainterGroundPaths.cliff_tone(sheet, "summer", 60.0, "cliff_sandstone")
	assert_eq(PainterSheet.number(sheet, "summer", "cliff-own", 60.0), 0.0, "summer keeps its tone")
	assert_true(warm.call(summer.z))
	var gray := PainterGroundPaths.ab_mix(Vector3(0.6, 0.04, 250.0), Vector3(0.7, 0.04, 70.0), 0.5)
	assert_almost_eq(gray.x, 0.6, 0.0001, "ab_mix keeps the first tone's lightness")
	assert_lt(gray.y, 0.01, "opposite hues meet at a gray, not through a third hue")


func test_under_snow_a_path_shows_its_own_earth_in_the_track() -> void:
	var sheet := PainterSheet.load_sheet("core")
	var ids := PackedStringArray(["cobblestone"])
	var winter := PainterGroundPaths.tones(sheet, "winter", 24.0, ids)
	var uniforms: Dictionary = winter["uniforms"]
	assert_gt(float(uniforms[&"path_dust"]), 0.0, "winter treads its paths")
	assert_true(uniforms.has(&"cliff_snow") and uniforms.has(&"sw_k"), "the shader numbers ride")
	var blue := Vector3(0.8, 0.03, 248.0)
	var dirt := Vector3(0.55, 0.06, 70.0)
	var earth := PainterGroundPaths.earth(blue, dirt, 0.6)
	assert_lt(earth.x, blue.x - 0.05, "the earth reads darker than the snow-blue path tone")
	assert_between(earth.z, 40.0, 110.0, "a dirt road's glimpse is warm earth, not the snow's blue")
	var plain := PainterGroundPaths.earth(blue, Vector3(-1.0, 0.0, 0.0), 0.6)
	assert_between(plain.z, 40.0, 110.0, "an unmeasured surface takes the packed dirt's hue")
	assert_eq(PainterGroundPaths.earth(blue, dirt, 0.0), blue, "no snow, no change")
	var summer: Dictionary = PainterGroundPaths.tones(sheet, "summer", 60.0, ids)["uniforms"]
	assert_eq(float(summer[&"path_dust"]), 0.0, "summer paths are not under snow")


func test_winter_buries_the_litter_and_keeps_it_in_summer() -> void:
	var sheet := PainterSheet.load_sheet("core")
	assert_eq(PainterSheet.number(sheet, "winter", "keep-litter", 24.0), 0.0, "scatter buried")
	assert_eq(PainterSheet.number(sheet, "winter", "litter-marks", 24.0), 0.0, "no leaf marks")
	for mood: String in ["summer", "dusk", "autumn", "grimdark"]:
		assert_eq(PainterSheet.number(sheet, mood, "keep-litter", 60.0), 1.0, mood + " keeps it")
	var snow := PainterSheet.tone_lch(sheet, "winter", "ground", 60.0)
	var floor_snow := PainterSheet.tone_lch(sheet, "winter", "floor", 60.0)
	for tone: Vector3 in [snow, floor_snow]:
		assert_gt(tone.x, 0.89, "the daylight snow is a luminous white")
		assert_between(tone.z, 225.0, 250.0, "a cool blue white, not lavender")


func test_the_meadow_takes_gold_and_moss_swathes_but_not_under_snow() -> void:
	var sheet := PainterSheet.load_sheet("core")
	var summer := PainterMeadowSwathes.tones(sheet, "summer", 60.0)
	assert_eq((summer[&"sw_lit"] as PackedVector3Array).size(), 4, "two variants each, gold then moss")
	var k: Vector4 = summer[&"sw_k"]
	assert_eq(k.z, 1.0, "summer draws them")
	assert_gt(k.x, 0.5, "gold is the field's highs")
	assert_lt(k.y, 0.5, "moss its lows")
	assert_between(k.w, 0.2, 0.8, "a swathe takes part of its tone, not a patch on the meadow")
	var ground := PainterSheet.tone_lch(sheet, "summer", "ground", 60.0)
	var gold := PainterMeadowSwathes.tone_lch(sheet, "summer", 60.0, "gold")
	var moss := PainterMeadowSwathes.tone_lch(sheet, "summer", 60.0, "moss")
	assert_lt(gold.z, ground.z - 20.0, "gold is turned well toward yellow")
	assert_lt(moss.x, ground.x, "moss is deeper than the meadow")
	var winter: Vector4 = PainterMeadowSwathes.tones(sheet, "winter", 24.0)[&"sw_k"]
	assert_eq(winter.z, 0.0, "no swathes on the snow")
	var edge := func(share: float) -> float: return PainterMeadowSwathes.threshold(share)
	assert_lt(edge.call(0.3), edge.call(0.1), "more share, lower edge")
	assert_almost_eq(edge.call(0.5), 0.5, 0.001)
	var seed := func(n: int) -> Vector4: return PainterMeadowSwathes.seed_of(n)
	assert_eq(seed.call(7), seed.call(7), "a map's seed is stable")
	assert_ne(seed.call(7), seed.call(8), "and differs per map")


func test_the_gold_swathe_stays_gold_at_dusk_and_in_autumn() -> void:
	var sheet := PainterSheet.load_sheet("core")
	var floor_hue := PainterSheet.number(sheet, "summer", "gold-hue-min", 60.0)
	assert_gt(floor_hue, 80.0, "a warm gold, not an orange")
	for key: Array in [["dusk", 24.0], ["dusk", 10.0], ["dusk", 4.0], ["autumn", 5.0]]:
		var gold := PainterMeadowSwathes.tone_lch(sheet, key[0], key[1], "gold")
		assert_gte(gold.z, floor_hue - 0.01, "%s at %s: no salmon gold" % key)
	var summer := PainterMeadowSwathes.tone_lch(sheet, "summer", 60.0, "gold")
	var ground := PainterSheet.tone_lch(sheet, "summer", "ground", 60.0)
	assert_lt(summer.y, ground.y, "a softer gold than the meadow's own chroma")


func test_a_cliff_shade_keeps_its_hue_instead_of_swinging_violet() -> void:
	var sheet := PainterSheet.load_sheet("core")
	var base := PainterGroundPaths.cliff_tone(sheet, "summer", 60.0, "cliff")
	var plain := PainterTones.ramp(sheet, "summer", "stone", 60.0, "ground-", base)
	var cliff := PainterTones.ramp(
		sheet,
		"summer",
		"stone",
		60.0,
		"ground-",
		base,
		PainterSheet.number(sheet, "summer", "cliff-pull", 60.0),
		PainterSheet.number(sheet, "summer", "cliff-shade-lift", 60.0)
	)
	var plain_shade := PainterSheet.lch_of_color(plain[0])
	var cliff_shade := PainterSheet.lch_of_color(cliff[0])
	assert_gt(cliff_shade.x, plain_shade.x, "a lighter shade")
	var off := func(h: float) -> float: return absf(fposmod(h - base.z + 180.0, 360.0) - 180.0)
	assert_lt(off.call(cliff_shade.z), off.call(plain_shade.z), "nearer its own hue")


func test_the_rock_planes_meet_in_a_warm_value_step() -> void:
	# The rock's planes are the rock look, not a probe switch, and a plane turned from the sun's
	# side is a warm sienna of its own color, its value varied per plane. Mixed toward the violet
	# and ringed by dark seams it reads as dark facets with outlines; one value for every turned
	# plane merges a third of a gorge wall into one flat cell.
	var src := FileAccess.get_file_as_string(GROUND_BODY)
	assert_false(src.contains("cliff_arm"), "no probe switch on the ground")
	assert_false(src.contains("FACET_SEAM"), "no seam drawn round a plane")
	var vec := _vec3_constants(src)
	var half: Vector3 = vec.get("PLANE_HALF", Vector3.ZERO)
	assert_true(half.x > half.y and half.y > half.z, "the half tone is a warm sienna")
	assert_between(half.x, 0.7, 0.95, "a value step under the lit plane, not a dark facet")
	assert_false(src.contains("SHADE_LILAC"), "no lilac tilt (owner chose round 2's colors)")
	assert_between(_float_constant(src, "HALF_VARY"), 0.08, 0.25, "turned neighbors differ")
	var cell: Vector3 = vec.get("FACET_CELL", Vector3.ZERO)
	assert_between(minf(cell.x, cell.y), 2.0, 4.0, "a few planes on a face, none a third of it")
	var warp := _float_constant(src, "FACET_WARP")
	var warp2 := _float_constant(src, "FACET_WARP2")
	assert_between(warp2, 0.05, warp, "the quick warp breaks a border; the slow one bends it")
	assert_false(src.contains("CHIP_CELL"), "no square chips: they read as stair-steps")


## The `const vec3 NAME = vec3(x, y, z);` lines of a shader's source.
func _vec3_constants(src: String) -> Dictionary:
	var out := {}
	var rx := RegEx.create_from_string("(?m)^const vec3 (\\w+) = vec3\\(([^)]*)\\);")
	for m in rx.search_all(src):
		var parts := m.get_string(2).split(",")
		if parts.size() == 3:
			out[m.get_string(1)] = Vector3(float(parts[0]), float(parts[1]), float(parts[2]))
	return out


## A `const float NAME = value;` line's value, or -1.
func _float_constant(src: String, name: String) -> float:
	var rx := RegEx.create_from_string("(?m)^const float %s = ([0-9.]+);" % name)
	var m := rx.search(src)
	return float(m.get_string(1)) if m != null else -1.0
