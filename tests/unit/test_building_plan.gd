extends GutTest

## Two-story BuildingPlan tavern fixture, decoupled per-floor cutaway, multi-deck GridOverlay,
## open-sky per-floor FloorLightPools (`interior_mask`, automatic exterior window shafts,
## zero cross-floor bleed), and Metal shader varying / texelFetch guards.

const BUILDING_SHADERS: Array[String] = [
	"res://shaders/building_surface.gdshader",
	"res://shaders/building_wall.gdshader",
	"res://shaders/building_wall_ghost.gdshader",
	"res://shaders/building_wall_ghost_depth.gdshader",
	"res://shaders/grid_overlay.gdshader",
]


func _make_view(with_grid := false) -> Dictionary:
	var root := Node3D.new()
	add_child_autofree(root)
	var grid: GridOverlay = null
	if with_grid:
		var cam := Camera3D.new()
		root.add_child(cam)
		grid = GridOverlay.create(cam)
	var plan := TavernFixture.build()
	var view := BuildingView.new()
	root.add_child(view)
	view.setup(plan, Rect2(-16.0, -16.0, 32.0, 32.0), grid, true)
	return {"root": root, "plan": plan, "view": view, "grid": grid}


func _count_varyings(path: String) -> int:
	var count := 0
	for raw_line: String in FileAccess.get_file_as_string(path).split("\n"):
		if raw_line.strip_edges().begins_with("varying "):
			count += 1
	return count


func test_tavern_fixture_has_two_stories_portals_stairs_and_slab_openings() -> void:
	var plan := TavernFixture.build()
	assert_eq(plan.floor_count(), 2, "two-story tavern")
	var f0 := plan.get_floor(0)
	var f1 := plan.get_floor(1)
	assert_almost_eq(float(f0["floor_y"]), 0.0, 1e-4)
	assert_almost_eq(float(f1["floor_y"]), 3.2, 1e-4)
	assert_eq((f1["slab_openings"] as Array).size(), 2, "atrium + stairwell slab_openings[]")
	assert_true(
		plan.is_interior_at(0, Vector2(0.0, 0.0)), "main hall center is interior on Floor 0"
	)
	assert_false(plan.is_interior_at(1, Vector2(0.0, 0.0)), "atrium opening is open air on Floor 1")
	assert_true(
		plan.is_interior_at(1, Vector2(-0.5, 3.2)), "south balcony is solid interior on Floor 1"
	)
	assert_false(plan.is_door_open("door_storeroom"), "storeroom door starts closed")
	assert_false(plan.is_door_open("door_front"), "front door starts closed")
	assert_eq(plan.window_daylight_shafts(0).size(), 4, "4 Floor 0 exterior window shafts")
	assert_eq(plan.window_daylight_shafts(1).size(), 4, "4 Floor 1 exterior window shafts")

	# Verify Floor 1's punched slab mesh has ZERO triangles covering the atrium or stair openings.
	var slab_mesh := BuildingMeshBuilder.build_punched_slab(
		f1["slab_outline"], f1["slab_openings"], float(f1["floor_y"])
	)
	var faces := slab_mesh.get_faces()
	assert_gt(faces.size(), 0, "Floor 1 punched slab mesh has geometry")
	var open_tris := 0
	for k in range(0, faces.size() - 2, 3):
		var a := faces[k]
		var b := faces[k + 1]
		var c := faces[k + 2]
		var n := (b - a).cross(c - a)
		if absf(n.y) < absf(n.x) + absf(n.z):
			continue  # vertical rim edge
		var mid := Vector2((a.x + b.x + c.x) / 3.0, (a.z + b.z + c.z) / 3.0)
		for op: PackedVector2Array in f1["slab_openings"]:
			if Geometry2D.is_point_in_polygon(mid, op):
				open_tris += 1
	assert_eq(
		open_tris, 0, "Floor 1 slab mesh leaves atrium and stairwell openings completely open"
	)


func test_decoupled_per_floor_cutaway_and_multi_deck_grid() -> void:
	var ctx := _make_view(true)
	var view: BuildingView = ctx["view"]
	var grid: GridOverlay = ctx["grid"]
	var plan: BuildingPlan = ctx["plan"]

	# Floor 0 cutaway: Roof + Floor 1 hidden, Floor 0 visible, 1 GridOverlay deck layer.
	view.set_view_floor(0)
	assert_true(view.is_floor_node_visible(0), "Floor 0 visible")
	assert_false(view.is_floor_node_visible(1), "Floor 1 hidden on Floor 0 view")
	assert_false(view.is_roof_node_visible(), "Roof hidden on Floor 0 view")
	assert_eq(grid.deck_stack_count(), 1, "Floor 0 view binds 1 multi-deck layer")

	# Floor 1 cutaway: Roof hidden, Floor 1 balcony visible + Floor 0 visible down through atrium,
	# GridOverlay binds 2 deck layers (Floor 0 + Floor 1 with NO_DECK in slab_openings[]).
	view.set_view_floor(1)
	assert_true(view.is_floor_node_visible(0), "Floor 0 stays visible through atrium opening")
	assert_true(view.is_floor_node_visible(1), "Floor 1 balcony visible")
	assert_false(view.is_roof_node_visible(), "Roof stays hidden on Floor 1 view")
	assert_eq(grid.deck_stack_count(), 2, "Floor 1 view binds 2 multi-deck layers")

	# Verify exact deck heights on Floor 1: solid balcony at 3.2m, atrium opening = NO_DECK.
	var decks1 := plan.deck_heights_for_floor(
		1, 129, 129, Vector2(-16.0, -16.0), Vector2(0.25, 0.25)
	)
	var idx_atrium := 64 * 129 + 64  # (0, 0) inside atrium opening
	var idx_balcony := 77 * 129 + 62  # (-0.5, 3.25) on south balcony
	var idx_yard := 104 * 129 + 64  # (0, 10) outdoor yard
	assert_lt(
		decks1[idx_atrium], -1e5, "atrium opening has NO_DECK on Floor 1 so Floor 0 grid shows"
	)
	assert_almost_eq(decks1[idx_balcony], 3.2, 1e-4, "solid balcony carries Floor 1 deck height")
	assert_lt(decks1[idx_yard], -1e5, "outdoor yard has NO_DECK")

	# Roof / exterior view.
	view.set_view_floor(2)
	assert_true(view.is_roof_node_visible(), "Roof visible on exterior view")


func test_room_cutaway_stubs_cut_near_walls_and_preserve_far_walls() -> void:
	var plan := TavernFixture.build()
	var cut0 := RoomCutaway.new(plan.floor_room_outlines(0))
	var runs0 := plan.cutaway_runs(0)
	# Camera at (+18, +18, +18) looks along (-1, -1, -1) -> ground dir (-0.707, -0.707).
	var view_vec := RoomCutaway.view_of(Vector3(-1.0, -0.7, -1.0).normalized())
	var by_id := {}
	for r in runs0:
		by_id[String(r["id"])] = cut0.whole_sides(r, view_vec, float(r["height"]))[0] == 1
	assert_false(by_id["f0_south"], "south near exterior wall cut to stub")
	assert_false(by_id["f0_east"], "east near exterior wall cut to stub")
	assert_false(by_id["f0_part_store"], "interior partition between rooms cut to stub")
	assert_true(by_id["f0_north"], "north far hearth wall stands whole")
	assert_true(by_id["f0_west"], "west far window wall stands whole")


func test_open_sky_interior_light_pools_window_shafts_and_zero_cross_floor_bleed() -> void:
	var ctx := _make_view(false)
	var view: BuildingView = ctx["view"]
	var lp: FloorLightPools = view.light_pools

	# Outdoor summer yard has interior_mask == 0 and 0 light-pool strength (pure open-sky sunlight).
	assert_eq(lp.sample_interior_mask(0, Vector2(0.0, 9.0)), 0.0, "outdoor yard mask is 0")
	assert_eq(lp.sample(0, Vector2(0.0, 9.0)).a, 0.0, "outdoor yard untouched by interior pools")

	# Indoor Floor 0 Main Hall has interior_mask == 1 and warm hearth/lantern pool.
	assert_eq(lp.sample_interior_mask(0, Vector2(-1.5, -2.5)), 1.0, "main hall mask is 1")
	assert_gt(lp.sample(0, Vector2(-1.5, -2.5)).a, 0.5, "main hall lit by hearth pool")

	# Automatic exterior window daylight shaft illuminates inside Floor 0 south-west window
	# with cool daylight while keeping zero bleed outside.
	var shaft_pt := Vector2(-4.3, 3.8)
	assert_gt(lp.sample(0, shaft_pt).a, 0.4, "exterior window shaft illuminates inside window")
	var shaft_east := lp.sample(0, Vector2(5.9, -1.9))
	assert_gt(shaft_east.a, 0.4, "storeroom east window spawns automatic daylight shaft")
	assert_gt(shaft_east.b, shaft_east.r * 0.9, "east window daylight shaft is cool sky-tinted")

	# Zero cross-floor bleed: Floor 1 has a bright lamp directly above the Floor 0 storeroom
	# at (5.1, 2.6). Adding a massive extra light on Floor 1 at (5.1, 2.6) and rebuilding Floor 1
	# must change ZERO bytes on Floor 0.
	var f0_bytes_before := lp._floor_rgba[0].duplicate()
	var f1_at_lamp := lp.sample(1, Vector2(5.1, 2.6))
	assert_gt(f1_at_lamp.a, 0.85, "Floor 1 guest room lamp is bright on Floor 1")
	var f1_floor := view.plan.get_floor(1)
	(
		(f1_floor["lights"] as Array)
		. append(
			{
				"id": "f1_stress_beacon",
				"xz": Vector2(5.1, 2.6),
				"radius": 10.0,
				"color": Color(1.0, 0.2, 0.2),
				"strength": 1.0,
				"kind": "lamp",
			}
		)
	)
	lp.setup(view.plan, Rect2(-16.0, -16.0, 32.0, 32.0), FloorLightPools.TEXEL_M, true)
	assert_eq(
		lp._floor_rgba[0],
		f0_bytes_before,
		"Floor 1 beacon produces strictly 0 bytes cross-floor bleed onto Floor 0"
	)

	# Atrium opening on Floor 1 has interior_mask == 0 and 0 Floor 1 light pool (never bleeds
	# onto the Floor 0 atrium hall seen through the opening).
	assert_eq(lp.sample_interior_mask(1, Vector2(0.0, 0.0)), 0.0, "Floor 1 atrium mask is 0")
	assert_eq(lp.sample(1, Vector2(0.0, 0.0)).a, 0.0, "zero Floor 1 light pool in atrium opening")

	# Toggling Floor 0 storeroom door admits Main Hall light through the doorway and updates
	# ONLY Floor 0 (Floor 1's light-pool bytes stay bit-identical).
	var f1_bytes_before := lp._floor_rgba[1].duplicate()
	var probe_doorway := Vector2(3.6, 0.0)  # 0.6 m inside storeroom behind closed door
	var closed_a := lp.sample(0, probe_doorway).a
	view.set_door_open("door_storeroom", true)
	var open_a := lp.sample(0, probe_doorway).a
	assert_gt(open_a, closed_a + 0.08, "opening storeroom door spills Main Hall light inside")
	assert_eq(
		lp._floor_rgba[1],
		f1_bytes_before,
		"Floor 0 door toggle causes 0 bytes cross-floor bleed on Floor 1"
	)

	# Verify strictly 0.0 behind closed storeroom door when window shafts are disabled.
	view.set_door_open("door_storeroom", false)
	var dark_lp := FloorLightPools.new()
	dark_lp.setup(view.plan, Rect2(-16.0, -16.0, 32.0, 32.0), FloorLightPools.TEXEL_M, false)
	assert_eq(dark_lp.sample(0, probe_doorway).a, 0.0, "closed door stops 100% of Main Hall light")
	view.plan.set_door_open("door_storeroom", true)
	dark_lp.update_for_portal("door_storeroom")
	assert_gt(
		dark_lp.sample(0, probe_doorway).a,
		0.18,
		"opening door spills Main Hall hearth/lamp light cleanly into dark storeroom"
	)


func test_building_shaders_load_stay_within_metal_varying_budget_and_guard_texelfetch() -> void:
	for path: String in BUILDING_SHADERS:
		var sh := load(path) as Shader
		assert_not_null(sh, "%s loads" % path)
		assert_true(sh.get_rid().is_valid(), "%s compiles" % path)
		assert_lte(
			_count_varyings(path), 4, "%s stays <= 4 user varyings (<= 19/31 Metal slots)" % path
		)
	var glaze := FileAccess.get_file_as_string("res://shaders/fow_glaze.gdshaderinc")
	assert_eq(
		_count_varyings("res://shaders/fow_glaze.gdshaderinc"), 0, "fow_glaze adds 0 varyings"
	)
	assert_true(
		glaze.contains("textureSize(floor_light_pools, 0)"),
		"fow_glaze guards floor_light_pools texelFetch with textureSize"
	)
	assert_true(
		glaze.contains("textureSize(floor_interior_masks, 0)"),
		"fow_glaze guards floor_interior_masks layer clamp with textureSize"
	)
	var grid_code := FileAccess.get_file_as_string("res://shaders/grid_overlay.gdshader")
	assert_true(
		grid_code.contains("textureSize(ground_deck_stack, 0)"),
		"grid_overlay guards ground_deck_stack texelFetch with textureSize"
	)
	for wall_path: String in [
		"res://shaders/building_wall.gdshader",
		"res://shaders/building_wall_ghost.gdshader",
		"res://shaders/building_wall_ghost_depth.gdshader",
	]:
		var wall_code := FileAccess.get_file_as_string(wall_path)
		assert_true(
			wall_code.contains("textureSize(room_sides, 0)"),
			"%s guards room_sides texelFetch with textureSize" % wall_path
		)


func test_grid_overlay_clears_deck_stack_across_ground_switches_and_rejects_bad_layers() -> void:
	var ctx := _make_view(true)
	var view: BuildingView = ctx["view"]
	var grid: GridOverlay = ctx["grid"]
	var mat := grid.material_override as ShaderMaterial
	assert_not_null(mat)

	view.set_view_floor(1)
	assert_eq(grid.deck_stack_count(), 2, "2 deck layers bound on Floor 1")
	assert_not_null(mat.get_shader_parameter("ground_deck_stack"), "deck stack texture bound")
	assert_eq(int(mat.get_shader_parameter("ground_deck_stack_count")), 2)

	# Empty deck stack clears BOTH count and texture uniform.
	grid.set_deck_stack([] as Array[Image])
	assert_eq(grid.deck_stack_count(), 0, "empty stack clears count")
	assert_null(mat.get_shader_parameter("ground_deck_stack"), "empty stack unbinds texture")
	assert_eq(int(mat.get_shader_parameter("ground_deck_stack_count")), 0)

	# Mismatched layer dimensions cause create_from_images() to fail -> clears cleanly.
	view.set_view_floor(1)
	assert_eq(grid.deck_stack_count(), 2)
	var img_a := Image.create(4, 4, false, Image.FORMAT_RF)
	var img_b := Image.create(8, 8, false, Image.FORMAT_RF)
	grid.set_deck_stack([img_a, img_b])
	assert_engine_error(1, "Godot reports mismatched Texture2DArray layer dimensions")
	assert_eq(grid.deck_stack_count(), 0, "failed create_from_images clears count")
	assert_null(mat.get_shader_parameter("ground_deck_stack"), "failed create unbinds texture")
	assert_eq(int(mat.get_shader_parameter("ground_deck_stack_count")), 0)

	# Switching to a different map ground via set_ground() clears any stale deck stack.
	view.set_view_floor(1)
	assert_eq(grid.deck_stack_count(), 2)
	var other_src := Node3D.new()
	ctx["root"].add_child(other_src)
	var flat := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	var other_field := GroundHeightField.from_samples(
		other_src, flat, 2, 2, Vector2.ZERO, Vector2.ONE
	)
	grid.set_ground(other_field)
	assert_eq(grid.deck_stack_count(), 0, "set_ground clears stale deck stack")
	assert_null(mat.get_shader_parameter("ground_deck_stack"), "set_ground unbinds stale stack")
	assert_eq(int(mat.get_shader_parameter("ground_deck_stack_count")), 0)

	# Freeing the ground field's source clears deck stack in _sync_ground().
	grid.set_deck_stack([img_a])
	assert_eq(grid.deck_stack_count(), 1)
	other_src.free()
	grid._sync_ground()
	assert_eq(grid.deck_stack_count(), 0, "freed ground clears stale deck stack")
	assert_null(mat.get_shader_parameter("ground_deck_stack"), "freed ground unbinds deck stack")


func test_floor_light_pools_rebuild_all_and_set_sun_refresh_in_place_without_rebinding() -> void:
	var ctx := _make_view(false)
	var view: BuildingView = ctx["view"]
	var lp: FloorLightPools = view.light_pools
	var pool_tex_before := lp.get_pool_texture_array()
	var mask_tex_before := lp.get_mask_texture_array()
	assert_not_null(pool_tex_before)
	assert_not_null(mask_tex_before)

	# Probe inside northwest corner of Floor 0 storeroom (far from east/south windows).
	var north_store_pt := Vector2(3.6, -4.1)
	var before_a := lp.sample(0, north_store_pt).a
	var before_lights := lp.lights_on_floor(0).size()

	# Add a new exterior window portal on Floor 0 north storeroom wall and call rebuild_all()
	# WITHOUT calling view.sync_shader_bindings().
	(
		view
		. plan
		. portals
		. append(
			{
				"id": "win_f0_north_store",
				"kind": BuildingPlan.PORTAL_WINDOW,
				"floor": 0,
				"to_floor": 0,
				"a": Vector2(3.2, -5.0),
				"b": Vector2(4.6, -5.0),
				"sill_y": 1.0,
				"head_y": 2.35,
				"open": true,
				"exterior": true,
				"inward": Vector2(0.0, 1.0),
				"label": "win_f0_north_store",
			}
		)
	)
	view.plan.invalidate_caches()
	lp.rebuild_all()

	assert_eq(
		lp.get_pool_texture_array(),
		pool_tex_before,
		"rebuild_all updates pool Texture2DArray in place so bound materials stay live"
	)
	assert_eq(
		lp.get_mask_texture_array(),
		mask_tex_before,
		"rebuild_all updates mask Texture2DArray in place so bound materials stay live"
	)
	assert_eq(
		lp.lights_on_floor(0).size(),
		before_lights + 1,
		"rebuild_all refreshes floor light list with newly added exterior window shaft"
	)
	assert_gt(
		lp.sample(0, north_store_pt).a,
		before_a + 0.20,
		"rebuild_all refreshes new window daylight shaft without re-calling setup()"
	)

	# Changing sun direction via set_sun() updates shafts in place on the SAME Texture2DArray.
	var east_shaft_before := lp.sample(0, Vector2(5.9, -1.9))
	lp.set_sun(Vector3(-0.75, 0.50, -0.45).normalized(), Color(0.75, 0.85, 1.0))
	assert_eq(
		lp.get_pool_texture_array(),
		pool_tex_before,
		"set_sun updates bound pool Texture2DArray in place"
	)
	var east_shaft_after := lp.sample(0, Vector2(5.9, -1.9))
	assert_ne(
		east_shaft_after,
		east_shaft_before,
		"set_sun changes window daylight shaft intensity/color on live pool array"
	)
