extends GutTest

## PERF-7 regression & parity test suite:
## 1. PainterBush overview impostors (70 m / 6% hysteresis), fallback cull (140 m / 6%), canopy
##    fade restoration, bush cache keys, and extreme-overview crown shadow proxies (260 m / 6%).
## 2. Macro solid chunking (40 m / 60 m on large maps) + hysteresis-gated overview solid shadow
##    (85 m small, 140 m all) and small-solid visibility culling (140 m; boulders & props stay).
## 3. Macro-batched ScatterRegen, ScatterApply bulk coalescing, and parallel FoliageScatterRegen
##    bit-exact row parity.
## 4. Pure C++17 TTMapCodecNative grid helpers (canonicalize_surfaces, first_bad_height,
##    deinterleave_biomes, interleave_biomes, first_bad_row) parity against GDScript fallbacks.
## 5. MapSourceLoader clearing TerraSession._grid_changed after GroundGrid.attach (0 first-sculpt
##    full-map upload hitch).

const BIOME := "temperate_forest_summer_s1"
const OAK := BIOME + "/Tree_Oak_v0"
const BUSH := BIOME + "/Bush_Bush_v0_temperate_forest"
const BERRY := BIOME + "/Bush_BerryBush_v0_temperate_forest"
const GRASS := BIOME + "/Grass_Grass_v0_temperate_forest"
const BOULDER := BIOME + "/Rock_Boulder_summer_08_temperate_forest"
const MED_ROCK := BIOME + "/Rock_Medium_summer_09_temperate_forest"
const STUMP := BIOME + "/Wood_SawnStump_v0_temperate_forest"
const LOG := BIOME + "/Wood_SawnLog_v0_temperate_forest"
const PEBBLE := BIOME + "/Stone_Small_summer_11_temperate_forest"
const STATE := {"sheet": "core", "mood": "summer", "elevation": 45.0}

var _saved_force_gdscript := false


func before_each() -> void:
	_saved_force_gdscript = MapRowsCodec.force_gdscript
	FoliageDensityController.reset()
	PainterSheet.clear_cache()
	PainterTreeImpostor.clear_cache()


func after_each() -> void:
	MapRowsCodec.force_gdscript = _saved_force_gdscript
	FoliageDensityController.reset()


func _make_rows(points: Array) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	for p: Vector2 in points:
		out.append_array([p.x, 0.0, p.y, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0])
	return out


func _synthetic_record(species: String, bare: bool = false) -> Dictionary:
	var is_bush := PainterTreeSpecies.is_bush(species)
	var blank_a := Image.create(
		PainterTreeImpostorBake.ATLAS_PX,
		PainterTreeImpostorBake.ATLAS_PX,
		false,
		Image.FORMAT_RGBA8
	)
	var blank_b := Image.create(
		PainterTreeImpostorBake.ATLAS_PX,
		PainterTreeImpostorBake.ATLAS_PX,
		false,
		Image.FORMAT_RGBA8
	)
	return {
		"species": species,
		"bare": bare,
		"atlas_a": blank_a,
		"atlas_b": blank_b,
		"aabb":
		(
			AABB(Vector3(-0.8, 0.0, -0.8), Vector3(1.6, 1.1, 1.6))
			if is_bush
			else AABB(Vector3(-3.0, 0.0, -3.0), Vector3(6.0, 10.0, 6.0))
		),
		"center": Vector3(0.0, 0.55, 0.0) if is_bush else Vector3(0.0, 5.0, 0.0),
		"radius": 1.1 if is_bush else 6.5,
		"bake_ms": 1.0,
	}


func test_bush_cache_keys_and_species_conifer_safety() -> void:
	for sp: String in PainterTreeSpecies.BUSHES:
		var k0 := PainterTreeImpostorBake.cache_key(sp, false)
		var k1 := PainterTreeImpostorBake.cache_key(sp, true)
		assert_false(k0.is_empty(), "%s in-leaf cache key non-empty" % sp)
		assert_ne(k0, k1, "%s bare cache key differs from in-leaf" % sp)
	var imp := PainterTreeImpostor.new()
	imp.add_baked(_synthetic_record("bush", false))
	assert_true(imp.has_atlas("bush", false), "bush in-leaf atlas recognized")
	assert_false(imp.has_atlas("bush", true), "bush bare winter requires bare atlas without crash")
	imp.add_baked(_synthetic_record("bush", true))
	assert_true(imp.has_atlas("bush", true), "bush bare atlas recognized once added")


func test_bush_overview_impostors_hysteresis_and_crown_shadow_proxy() -> void:
	var map := Node3D.new()
	map.name = "LevelMap"
	add_child_autofree(map)
	var doc := MapDocument.create_flat(Vector2i(100, 100), "forest_floor", "perf7", 19)
	var scatter := AuthoredScatter.create()
	scatter.budget = 1_000_000_000
	scatter.grow_seconds = 0.0
	map.add_child(scatter)
	(
		scatter
		. build_all(
			{
				OAK: _make_rows([Vector2(2.0, 2.0), Vector2(5.0, 3.0), Vector2(7.0, 4.0)]),
				BUSH: _make_rows([Vector2(3.0, 6.0), Vector2(8.0, 7.0)]),
				BERRY: _make_rows([Vector2(14.0, 6.0)]),
			}
		)
	)

	var trees := PainterTrees.new()
	trees.paint(map, [scatter], doc, STATE)
	trees.complete()
	trees.impostor.add_baked(_synthetic_record("oak"))
	trees.impostor.add_baked(_synthetic_record("bush"))
	trees.impostor.add_baked(_synthetic_record("bush_berry"))
	trees.impostor.upload_atlases()
	trees.sync_impostor()

	assert_eq(trees.impostor.instance_count(), 3, "3 trees packed into tree impostors")
	assert_eq(trees.impostor.bush_instance_count(), 3, "3 bushes packed into bush impostors")
	assert_eq(trees.impostor.shadow_proxy_instance_count(), 3, "3 crown shadow proxies packed")

	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	add_child_autofree(cam)

	# 1. Tabletop 18 m & 60 m: bushes 100% live & casting shadows; crown shadow proxy OFF.
	for sz: float in [18.0, 60.0]:
		cam.size = sz
		trees.impostor.update_zoom(trees, cam, PainterTrees.lod_for(sz), false)
		assert_false(trees.impostor.bush_active, "bushes stay live at %.0f m" % sz)
		assert_false(trees.impostor.bush_fallback_culled, "no bush cull at %.0f m" % sz)
		assert_false(trees.impostor.shadow_proxy_active, "shadow proxy off at %.0f m" % sz)
		for bcell: Vector2i in trees.bush_cells:
			var bnodes: Array = trees.bush_cells[bcell]["nodes"]
			assert_true((bnodes[0] as Node3D).visible, "live bush masses visible at %.0f m" % sz)
			var btwin := bnodes[PainterTreeFast.SHADOW_NODE] as GeometryInstance3D
			assert_eq(btwin.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY)
		for bn: Variant in trees.impostor.bush_cell_nodes().values():
			assert_false((bn as Node3D).visible, "bush impostor hidden at %.0f m" % sz)

	# 2. Cross BUSH_SWAP_ENTER_M (70 m): bush impostors engage, live bushes hide; 6% hysteresis
	#    holds at 67 m and restores below 65.8 m (65 m).
	cam.size = 70.0
	trees.impostor.update_zoom(trees, cam, PainterTrees.lod_for(cam.size), false)
	assert_true(trees.impostor.bush_active, "bush impostors engage at 70 m")
	for bcell: Vector2i in trees.bush_cells:
		var bnodes: Array = trees.bush_cells[bcell]["nodes"]
		assert_false((bnodes[0] as Node3D).visible, "live bush masses hidden at 70 m")
		for k in range(2, 5):
			if bnodes[k] != null:
				assert_false((bnodes[k] as Node3D).visible, "live bush strokes hidden at 70 m")
	for bn: Variant in trees.impostor.bush_cell_nodes().values():
		assert_true((bn as Node3D).visible, "bush impostor cell shown at 70 m")

	cam.size = 67.0
	trees.impostor.update_zoom(trees, cam, PainterTrees.lod_for(cam.size), false)
	assert_true(trees.impostor.bush_active, "67 m inside 6% band holds bush impostors")

	cam.size = 65.0
	trees.impostor.update_zoom(trees, cam, PainterTrees.lod_for(cam.size), false)
	assert_false(trees.impostor.bush_active, "65 m (< 65.8 m) restores live bushes cleanly")

	# 3. 150 m and 240 m: crown shadow proxy stays OFF (preserving PERF-5 twins).
	for sz: float in [150.0, 240.0]:
		cam.size = sz
		trees.impostor.update_zoom(trees, cam, PainterTrees.lod_for(sz), false)
		assert_false(trees.impostor.shadow_proxy_active, "proxy stays off at %.0f m" % sz)
		for c: Dictionary in trees.cells.values():
			var twin := c["nodes"][PainterTreeFast.SHADOW_NODE] as GeometryInstance3D
			assert_eq(twin.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY)
			assert_true(twin.visible)

	# 4. 260 m & 320 m: octahedron crown shadow proxy replaces multi-ellipsoid shadow twins;
	#    6% hysteresis holds at 250 m and exits below 244.4 m.
	cam.size = 320.0
	trees.impostor.update_zoom(trees, cam, PainterTrees.lod_for(cam.size), false)
	assert_true(trees.impostor.shadow_proxy_active, "shadow proxy active at 320 m")
	assert_true(trees.impostor.bush_active, "bush impostors active at 320 m")
	for c: Dictionary in trees.cells.values():
		var twin := c["nodes"][PainterTreeFast.SHADOW_NODE] as GeometryInstance3D
		assert_eq(twin.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
		assert_false(twin.visible, "heavy multi-ellipsoid twin disabled under shadow proxy")
	for pn: Variant in trees.impostor.shadow_proxy_nodes().values():
		var pgi := pn as GeometryInstance3D
		assert_eq(pgi.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY)
		assert_true(pgi.visible, "octahedron shadow proxy casts shadows at 320 m")

	cam.size = 250.0
	trees.impostor.update_zoom(trees, cam, PainterTrees.lod_for(cam.size), false)
	assert_true(trees.impostor.shadow_proxy_active, "250 m holds shadow proxy (6% hysteresis)")

	# 5. Authoring canopy fade suspends bush impostors & crown shadow proxy immediately.
	trees.impostor.update_zoom(trees, cam, PainterTrees.lod_for(cam.size), true)
	assert_false(trees.impostor.bush_active, "fade suspends bush impostors")
	assert_false(trees.impostor.bush_fallback_culled, "fade suspends bush fallback cull")
	assert_false(trees.impostor.shadow_proxy_active, "fade suspends shadow proxy")
	for bcell: Vector2i in trees.bush_cells:
		assert_true((trees.bush_cells[bcell]["nodes"][0] as Node3D).visible)

	# 6. Clean release leaves zero impostor/proxy nodes behind.
	trees.release()
	assert_eq(trees.impostor.cell_count(), 0)
	assert_eq(trees.impostor.bush_cell_count(), 0)
	assert_eq(trees.impostor.shadow_proxy_cell_count(), 0)
	await get_tree().process_frame


func test_bush_fallback_cull_without_baked_atlas_respects_hysteresis() -> void:
	var map := Node3D.new()
	map.name = "LevelMap"
	add_child_autofree(map)
	var doc := MapDocument.create_flat(Vector2i(100, 100), "forest_floor", "perf7_fb", 23)
	var scatter := AuthoredScatter.create()
	scatter.budget = 1_000_000_000
	scatter.grow_seconds = 0.0
	map.add_child(scatter)
	scatter.build_all({BUSH: _make_rows([Vector2(3.0, 6.0)])})

	var trees := PainterTrees.new()
	trees.paint(map, [scatter], doc, STATE)
	trees.complete()
	assert_false(trees.impostor.has_any_atlas(), "no atlases baked")

	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	add_child_autofree(cam)

	cam.size = 135.0
	trees.impostor.update_zoom(trees, cam, PainterTrees.lod_for(cam.size), false)
	assert_false(trees.impostor.bush_fallback_culled)
	assert_true((trees.bush_cells.values()[0]["nodes"][0] as Node3D).visible)

	cam.size = 140.0
	trees.impostor.update_zoom(trees, cam, PainterTrees.lod_for(cam.size), false)
	assert_true(trees.impostor.bush_fallback_culled, "un-impostored live bushes cull at >= 140 m")
	assert_false((trees.bush_cells.values()[0]["nodes"][0] as Node3D).visible)

	cam.size = 135.0
	trees.impostor.update_zoom(trees, cam, PainterTrees.lod_for(cam.size), false)
	assert_true(trees.impostor.bush_fallback_culled, "135 m holds fallback cull (6% hysteresis)")

	cam.size = 130.0
	trees.impostor.update_zoom(trees, cam, PainterTrees.lod_for(cam.size), false)
	assert_false(trees.impostor.bush_fallback_culled, "130 m (< 131.6 m) restores live bushes")
	assert_true((trees.bush_cells.values()[0]["nodes"][0] as Node3D).visible)

	# Disabling impostor host suspends bush fallback culling even at wide overview.
	cam.size = 320.0
	trees.impostor.enabled = false
	trees.impostor.update_zoom(trees, cam, PainterTrees.lod_for(cam.size), false)
	assert_false(
		trees.impostor.bush_fallback_culled, "enabled=false disables bush fallback culling"
	)
	assert_true(
		(trees.bush_cells.values()[0]["nodes"][0] as Node3D).visible,
		"live bushes stay visible when impostor.enabled is false"
	)
	trees.impostor.enabled = true

	trees.release()
	await get_tree().process_frame


func test_shadow_proxy_mesh_has_outward_cw_winding_and_unit_normals() -> void:
	var mesh := PainterTreeImpostor.shadow_proxy_mesh()
	assert_eq(mesh.get_surface_count(), 1)
	var arrays := mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	assert_eq(verts.size(), 6, "octahedron has 6 vertices")
	assert_eq(normals.size(), 6, "octahedron carries unit vertex normals for shadow_normal_bias")
	assert_eq(indices.size(), 24, "octahedron has 8 triangles (24 indices)")
	for i in verts.size():
		assert_almost_eq(normals[i].length(), 1.0, 1e-5, "vertex normal %d is unit length" % i)
		assert_gt(normals[i].dot(verts[i]), 0.999, "vertex normal %d points outward" % i)
	# Godot front faces use clockwise winding: (v2 - v0) x (v1 - v0) points outward.
	for t in range(0, indices.size(), 3):
		var v0 := verts[indices[t]]
		var v1 := verts[indices[t + 1]]
		var v2 := verts[indices[t + 2]]
		var front_n := (v2 - v0).cross(v1 - v0)
		var centroid := (v0 + v1 + v2) / 3.0
		assert_gt(
			front_n.dot(centroid),
			0.0,
			"triangle %d has outward Godot CW front-face winding" % (t / 3)
		)


func test_macro_solid_chunking_and_overview_shadow_visibility_budget() -> void:
	# Adaptive solid render factors: 1 (<160m), 4 (160-319m -> 40m), 6 (>=320m -> 60m).
	assert_eq(ScatterChunker.solid_render_cell_factor_for_extent(100.0), 1)
	assert_eq(ScatterChunker.solid_render_cell_factor_for_extent(200.0), 4)
	assert_eq(ScatterChunker.solid_render_cell_factor_for_extent(512.0), 6)

	# Classifier sanity: boulder = large solid; medium rock/stump/log = small solid; pebble = tiny.
	assert_true(ScatterChunker.is_scatter_solid("", 1.73, 2.44, "Rock_Boulder"))
	assert_false(ScatterChunker.is_small_overview_solid("", 1.73, 2.44, "Rock_Boulder"))
	assert_true(ScatterChunker.is_small_overview_solid("", 0.47, 0.71, "Rock_Medium"))
	assert_true(ScatterChunker.is_small_overview_solid("", 0.68, 1.12, "Wood_SawnStump"))
	assert_true(ScatterChunker.is_small_overview_solid("", 0.60, 2.77, "Wood_SawnLog"))
	assert_false(ScatterChunker.is_scatter_solid("", 0.15, 0.25, "Stone_Small"))
	assert_false(ScatterChunker.is_scatter_solid("grass", 0.35, 0.85, "Grass_Grass"))

	var scatter := AuthoredScatter.create()
	scatter.grow_seconds = 0.0
	scatter.configure_for_extent(512.0)
	add_child_autofree(scatter)
	assert_eq(scatter.render_cell_factor, 3)
	assert_eq(scatter.solid_render_cell_factor, 6)

	# Place boulders & grass 45 m apart (cells (0, 0) and (4, 0)): boulders share ONE 60 m solid
	# chunk while grass splits into TWO 30 m chunks!
	(
		scatter
		. build_all(
			{
				BOULDER: _make_rows([Vector2(2.0, 2.0), Vector2(47.0, 2.0)]),
				MED_ROCK: _make_rows([Vector2(3.0, 3.0), Vector2(46.0, 3.0)]),
				STUMP: _make_rows([Vector2(4.0, 4.0)]),
				LOG: _make_rows([Vector2(5.0, 5.0)]),
				PEBBLE: _make_rows([Vector2(6.0, 6.0)]),
				GRASS: _make_rows([Vector2(2.0, 2.0), Vector2(47.0, 2.0)]),
			}
		)
	)

	var boulder_0 := scatter.get_cell_node(Vector2i(0, 0), BOULDER)
	var boulder_4 := scatter.get_cell_node(Vector2i(4, 0), BOULDER)
	assert_not_null(boulder_0)
	assert_same(boulder_0, boulder_4, "boulders 45 m apart share one 60 m macro solid chunk")
	assert_eq(boulder_0.multimesh.instance_count, 2)

	var grass_0 := scatter.get_cell_node(Vector2i(0, 0), GRASS)
	var grass_4 := scatter.get_cell_node(Vector2i(4, 0), GRASS)
	assert_ne(grass_0, grass_4, "grass 45 m apart stays in separate 30 m render chunks")

	var med_n := scatter.get_cell_node(Vector2i(0, 0), MED_ROCK)
	var stump_n := scatter.get_cell_node(Vector2i(0, 0), STUMP)
	var log_n := scatter.get_cell_node(Vector2i(0, 0), LOG)

	# Hand-placed props (AuthoredProps) must keep small solids visible even at 320 m!
	var props := AuthoredScatter.create()
	props.name = "AuthoredProps"
	props.grow_seconds = 0.0
	props.configure_for_extent(512.0)
	add_child_autofree(props)
	props.build_all({STUMP: _make_rows([Vector2(8.0, 8.0)])})
	var prop_stump := props.get_cell_node(Vector2i(0, 0), STUMP)

	# 1. Tabletop 18 m & 60 m: 100% visible and casting shadows.
	for span: float in [18.0, 60.0]:
		FoliageDensityController.update_camera_span(get_tree(), span)
		assert_true(boulder_0.visible and med_n.visible and stump_n.visible and log_n.visible)
		assert_ne(boulder_0.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
		assert_ne(med_n.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
		assert_ne(stump_n.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
		assert_ne(log_n.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)

	# 2. 85 m: small solid shadows OFF, boulders keep shadows, all solids still visible.
	FoliageDensityController.update_camera_span(get_tree(), 85.0)
	assert_true(FoliageDensityController.small_solid_shadows_off)
	assert_false(FoliageDensityController.all_solid_shadows_off)
	assert_eq(med_n.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
	assert_eq(stump_n.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
	assert_eq(log_n.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
	assert_ne(boulder_0.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
	assert_true(med_n.visible and stump_n.visible and log_n.visible)

	# 3. 140 m / 320 m: ALL scatter solid shadows OFF; non-prop small solids hide; boulders &
	#    hand-placed props stay visible!
	FoliageDensityController.update_camera_span(get_tree(), 140.0)
	assert_true(FoliageDensityController.all_solid_shadows_off)
	assert_true(FoliageDensityController.small_solids_hidden)
	assert_eq(boulder_0.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
	assert_true(boulder_0.visible, "landmark boulders stay visible at overview")
	assert_false(med_n.visible, "medium rocks hide at >= 140 m")
	assert_false(stump_n.visible, "scatter stumps hide at >= 140 m")
	assert_false(log_n.visible, "scatter logs hide at >= 140 m")
	assert_true(prop_stump.visible, "hand-placed AuthoredProps stay visible at overview")

	# 4. 6% hysteresis holds at 135 m and restores below 131.6 m (130 m) and below 79.9 m (75 m).
	FoliageDensityController.update_camera_span(get_tree(), 135.0)
	assert_true(FoliageDensityController.all_solid_shadows_off)
	assert_true(FoliageDensityController.small_solids_hidden)
	FoliageDensityController.update_camera_span(get_tree(), 130.0)
	assert_false(FoliageDensityController.all_solid_shadows_off)
	assert_false(FoliageDensityController.small_solids_hidden)
	assert_ne(boulder_0.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
	assert_true(med_n.visible and stump_n.visible and log_n.visible)
	assert_eq(med_n.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "still >= 79.9 m")

	# 5. EyeView (span = 0.0) immediately restores 100% visibility and shadows.
	FoliageDensityController.update_camera_span(get_tree(), 0.0)
	assert_false(FoliageDensityController.small_solid_shadows_off)
	assert_ne(med_n.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)

	# 6. move_rows works cleanly across sub-cells of a 60 m solid chunk.
	var moved_rows := _make_rows([Vector2(47.0, 2.0)])
	moved_rows[1] = 1.25
	assert_true(
		scatter.move_rows(Vector2i(4, 0), BOULDER, moved_rows, PackedInt32Array([0])),
		"move_rows updates sub-cell (4, 0) inside 60 m macro solid chunk"
	)


func test_macro_batched_scatter_regen_and_parallel_foliage_regen_parity() -> void:
	var doc := MapDocument.create_flat(Vector2i(40, 40), "forest_floor", "perf7_parity", 77)
	doc.biome_ids = PackedStringArray([BIOME])
	var n := doc.sample_count()
	doc.biome_slots = PackedByteArray()
	doc.biome_slots.resize(n)
	doc.biome_slots.fill(1)
	doc.biome_density = PackedByteArray()
	doc.biome_density.resize(n)
	doc.biome_density.fill(180)

	var rules := PaletteLibrary.species(BIOME)
	var built := PackedStringArray(PaletteLibrary.surfaces_with_role("built"))
	var cliff := PackedStringArray(PaletteLibrary.surfaces_with_role("cliff"))

	# Compare 1-cell jobs vs 3x3 macro-grouped jobs on the exact same document.
	var r1 := ScatterRegen.for_document(doc)
	r1.built_surfaces = built
	r1.cliff_surfaces = cliff
	r1.set_biome(BIOME, rules)
	r1.request_region(r1.bounds)

	var r9 := ScatterRegen.for_document(doc)
	r9.built_surfaces = built
	r9.cliff_surfaces = cliff
	r9.set_biome(BIOME, rules)
	r9.request_region(r9.bounds)

	var snap := ScatterRegen.snapshot(doc)
	var cells_1 := {}
	var anchors_1 := {}
	var jobs_1 := 0
	while r1.has_pending():
		var job := r1.take_job(1)
		jobs_1 += 1
		var res := ScatterRegen.run(snap, job["work"])
		anchors_1.merge(res["anchors"], true)
		for c in job["cells"]:
			cells_1[c] = ScatterRegen.merge_cell(
				cells_1.get(c, {}), job["regenerated"][c], res["rows_by_cell"].get(c, {})
			)

	var cells_9 := {}
	var anchors_9 := {}
	var jobs_9 := 0
	while r9.has_pending():
		var job := r9.take_job(9, -1, 3)
		jobs_9 += 1
		var res := ScatterRegen.run(snap, job["work"])
		anchors_9.merge(res["anchors"], true)
		for c in job["cells"]:
			cells_9[c] = ScatterRegen.merge_cell(
				cells_9.get(c, {}), job["regenerated"][c], res["rows_by_cell"].get(c, {})
			)

	assert_lt(jobs_9, jobs_1, "macro grouping dispatches substantially fewer jobs than 1-cell")
	assert_eq(cells_9.size(), cells_1.size(), "exact same cell set")
	for c in cells_1:
		assert_has(cells_9, c)
		var a: Dictionary = cells_1[c]
		var b: Dictionary = cells_9[c]
		assert_eq(b.size(), a.size(), "exact same asset count in cell %s" % str(c))
		for aid: String in a:
			assert_eq(
				b.get(aid, PackedFloat32Array()),
				a[aid],
				"cell-by-cell bit-exact parity for %s in %s" % [aid, str(c)]
			)
	assert_eq(anchors_9, anchors_1, "anchors match bit-exact across 1-cell vs 3x3 macro jobs")

	# Boundary-snap regression (grassland_meadow seed 11 has rows within 0.5*ROW_STEP of x=+-10 m):
	# 1-cell, 4-cell and 16-cell jobs must yield identical per-cell rows (zero boundary bleed).
	var mdoc := MapDocument.create_flat(Vector2i(20, 20), "grass", "v", 11)
	var meadow := "grassland_meadow_summer_s1"
	mdoc.biome_ids = PackedStringArray([meadow])
	var mn := mdoc.sample_count()
	mdoc.biome_slots = PackedByteArray()
	mdoc.biome_slots.resize(mn)
	mdoc.biome_slots.fill(1)
	mdoc.biome_density = PackedByteArray()
	mdoc.biome_density.resize(mn)
	mdoc.biome_density.fill(255)
	var mrules := PaletteLibrary.species(meadow)
	var msnap := ScatterRegen.snapshot(mdoc)
	var mc1 := {}
	var mr1 := ScatterRegen.for_document(mdoc)
	mr1.set_biome(meadow, mrules)
	mr1.request_region(mr1.bounds)
	while mr1.has_pending():
		var j := mr1.take_job(1)
		var r := ScatterRegen.run(msnap, j["work"])
		for c in j["cells"]:
			mc1[c] = r["rows_by_cell"].get(c, {})
	for batch_n: int in [4, 16]:
		var mrb := ScatterRegen.for_document(mdoc)
		mrb.set_biome(meadow, mrules)
		mrb.request_region(mrb.bounds)
		var mcb := {}
		while mrb.has_pending():
			var j := mrb.take_job(batch_n)
			var r := ScatterRegen.run(msnap, j["work"])
			for c in j["cells"]:
				mcb[c] = r["rows_by_cell"].get(c, {})
		for c in mc1:
			assert_eq(
				mcb.get(c, {}),
				mc1[c],
				"meadow boundary cell %s identical for batch=%d vs batch=1" % [str(c), batch_n]
			)

	# Blocker isolation: cells requested with distinct blocker snapshots never merge into one job.
	var bstate := {"v": PackedFloat32Array()}
	var breg := ScatterRegen.for_document(doc)
	breg.set_biome(BIOME, rules)
	breg.blocker_reader = func() -> PackedFloat32Array: return bstate["v"]
	breg.request_region(Rect2(-19.0, -19.0, 8.0, 8.0))
	bstate["v"] = PackedFloat32Array([0.0, 0.0, 2.5])
	breg.request_region(Rect2(1.0, 1.0, 8.0, 8.0))
	var bjobs := 0
	while breg.has_pending():
		var bj := breg.take_job(9, -1, 3)
		if bj.is_empty():
			break
		bjobs += 1
		var expected_b: PackedFloat32Array = bj["blockers"]
		for c in bj["cells"]:
			assert_eq(
				breg.get("_blockers").get(c, PackedFloat32Array()),
				expected_b,
				"cell %s never inherits a sibling's different blocker snapshot" % str(c)
			)
	assert_gte(bjobs, 2, "distinct blocker snapshots split into separate jobs")

	# Parallel FoliageScatterRegen.regenerate_sync matches serial _run_all bit-for-bit.
	var doc_serial := ScatterRegen.snapshot(doc)
	var doc_par := ScatterRegen.snapshot(doc)
	var serial_regen := FoliageScatterRegen._planned(doc_serial, PaletteLibrary.DEFAULT_ROOT)
	var serial_out := {}
	FoliageScatterRegen._run_all(serial_regen, ScatterRegen.snapshot(doc_serial), serial_out)
	var par_rep := FoliageScatterRegen.regenerate_sync(doc_par)
	assert_true(bool(par_rep["regenerated"]))
	assert_eq(int(par_rep["rows"]), int(serial_out["rows"]), "parallel row count matches serial")
	assert_eq(doc_par.scatter, serial_out["scatter"], "parallel scatter matches serial bit-exact")


func test_map_codec_native_grid_helpers_parity_against_gdscript() -> void:
	if not MapRowsCodec.native_active():
		pending("native TTMapCodecNative not built")
		return

	# 1. SurfaceEntries.canonical parity (canonical fast path + dirty unsorted/dup/over/oob).
	var count := 64
	var planes := PackedByteArray()
	planes.resize(count * 8)
	var wb := count * 4
	# Build mixed canonical + dirty samples
	for s in count:
		var at := s * 4
		if s % 4 == 0:
			planes[at] = 1
			planes[at + 1] = 0
			planes[wb + at] = 180
			planes[wb + at + 1] = 75
		elif s % 4 == 1:
			# Unsorted + duplicate + out-of-range + sum > 255
			planes[at] = 2
			planes[at + 1] = 2
			planes[at + 2] = 0
			planes[at + 3] = 7
			planes[wb + at] = 140
			planes[wb + at + 1] = 130
			planes[wb + at + 2] = 90
			planes[wb + at + 3] = 50
		elif s % 4 == 2:
			# Loose non-zero index with zero weight
			planes[at] = 3
			planes[wb + at] = 0

	MapRowsCodec.force_gdscript = false
	var nat_surf := SurfaceEntries.canonical(planes, count, 4)
	MapRowsCodec.force_gdscript = true
	var gd_surf := SurfaceEntries.canonical(planes, count, 4)
	MapRowsCodec.force_gdscript = false
	assert_eq(nat_surf["weights"], gd_surf["weights"], "canonical surfaces byte-exact")
	assert_eq(nat_surf["dropped"], gd_surf["dropped"])
	assert_eq(nat_surf["merged"], gd_surf["merged"])
	assert_eq(nat_surf["over"], gd_surf["over"])
	assert_eq(nat_surf["fixed"], gd_surf["fixed"])

	# Re-canonicalizing canonical output takes 0-fix fast path identically.
	var nat_clean := SurfaceEntries.canonical(nat_surf["weights"], count, 4)
	assert_eq(int(nat_clean["fixed"]), 0)

	# 2. first_bad_height parity
	var heights := PackedFloat32Array([0.0, -5.25, 12.5, NAN, 1.0])
	assert_eq(
		MapRowsCodec.first_bad_height(heights, MapDocument.MAX_ABS_HEIGHT_M),
		3,
		"native detects NaN height at index 3"
	)
	heights[3] = 50.0
	assert_eq(MapRowsCodec.first_bad_height(heights, MapDocument.MAX_ABS_HEIGHT_M), -1)

	# 3. deinterleave_biomes + interleave_biomes parity
	var rg := PackedByteArray([0, 10, 2, 200, 9, 128, 1, 255])
	var dec := MapRowsCodec.deinterleave_biomes(rg, 4, 2)
	assert_eq(int(dec["unknown"]), 1)
	assert_eq(dec["slots"], PackedByteArray([0, 2, 0, 1]))
	assert_eq(dec["density"], PackedByteArray([10, 200, 128, 255]))
	var enc := MapRowsCodec.interleave_biomes(dec["slots"], dec["density"])
	assert_eq(enc, PackedByteArray([0, 10, 2, 200, 0, 128, 1, 255]))

	# Hostile int64 overflow count arguments must fail cleanly without overflow or crash.
	var huge := 9223372036854775807
	assert_true(
		MapRowsCodec.canonicalize_surfaces(planes, huge, 4).is_empty(),
		"INT64_MAX count rejected cleanly by canonicalize_surfaces"
	)
	assert_true(
		MapRowsCodec.deinterleave_biomes(rg, huge, 2).is_empty(),
		"INT64_MAX count rejected cleanly by deinterleave_biomes"
	)

	# 4. first_bad_row parity
	var rows := _make_rows([Vector2(1.0, 2.0), Vector2(3.0, 4.0)])
	assert_eq(MapRowsCodec.first_bad_row(rows, MapDocumentIO.MAX_ROW_COMPONENT), -1)
	rows[13] = 0.0
	rows[14] = 0.0
	rows[15] = 0.0
	rows[16] = 0.0
	assert_eq(MapRowsCodec.first_bad_row(rows, MapDocumentIO.MAX_ROW_COMPONENT), 10)


func test_map_source_loader_clears_grid_changed_after_ground_grid_attach() -> void:
	if not TerraCore.native_available():
		pending("native TerraDerive not built")
		return
	var doc := NewMap.create(
		100, BIOME, 42, PaletteLibrary.DEFAULT_ROOT, "valley", 100, LandformPrims
	)
	var loader := MapSourceLoader.new(get_tree())
	var root_node := await loader.build_async("", doc)
	assert_not_null(root_node)
	add_child_autofree(root_node)
	var sess := root_node.get_node_or_null(TerraSession.NODE_NAME) as TerraSession
	assert_not_null(sess)
	assert_false(
		sess.take_grid_changed().has_area(),
		"GroundGrid.attach already uploaded H2; grid_changed must be drained before first sculpt"
	)
