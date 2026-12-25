extends GutTest

## PERF-1 (Spike 1): Overview zoom culling for Grass Marks, PainterDabs & tiny ground-cover flora.
## Covers:
## - Preserving the 21/32 tactical floor through <= 50 m (perf_budget 26/26 green) and smoothly
##   ramping grass keep down to 0 (`visible = false`) across 50-130 m with 6% hysteresis.
## - Adaptive PainterDabs cell size (16 m < 320 m, 30 m >= 320 m: 1,024 -> 324 max cells on 512 m)
##   plus 65 m overview hiding with 6% hysteresis (~61.1 m restore) via both direct API and group.
## - Tiny ground-cover classification (pebbles, wildflowers, litter, sprigs, small ferns), verified
##   cast_shadow = OFF, 95 m overview hiding with 6% hysteresis (~89.3 m restore), conflict-free
##   interaction with grass thinning, and never hiding trees/bushes/boulders/logs/structures.
## - Orthographic, elevated perspective tabletop (PerspectiveOrbitView) and street EyeView parity.

const BIOME := "temperate_forest_summer_s1"
## Unmapped GLB tree (tree_species_kind == 0) so AuthoredScatter builds its MultiMesh directly.
const OAK := "savanna_summer_s1/Tree_Acacia_v0"
const BOULDER := BIOME + "/Rock_Boulder_summer_08_temperate_forest"
const GRASS := BIOME + "/Grass_Grass_v0_temperate_forest"
const DAISY := BIOME + "/Flower_Daisy_v0_temperate_forest"
const LITTER := BIOME + "/Litter_Oak_summer_23"
const PEBBLE := BIOME + "/Stone_Small_summer_11_temperate_forest"


func before_each() -> void:
	FoliageDensityController.reset()


func after_each() -> void:
	FoliageDensityController.reset()


func _rows(points: Array) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	for p: Vector2 in points:
		out.append_array([p.x, 0.0, p.y, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0])
	return out


func _chunk(
	parent: Node3D, node_name: String, instances: int, category: String, box_size: Vector3
) -> MultiMeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = box_size
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = instances
	var node := MultiMeshInstance3D.new()
	node.name = node_name
	node.multimesh = mm
	node.set_meta("wind_foliage_category", category)
	parent.add_child(node)
	return node


func test_tabletop_floor_is_preserved_and_overview_grass_ramps_to_zero() -> void:
	# Normal tabletop band (0..50 m) matches keep_fraction() exactly, keeping 21/32 tactical floor.
	assert_eq(FoliageDensityController.keep_fraction(13.85), 1.0)
	assert_eq(FoliageDensityController.keep_fraction(20.0), 21.0 / 32.0)
	assert_eq(FoliageDensityController.overview_keep_fraction(13.85), 1.0)
	assert_eq(FoliageDensityController.overview_keep_fraction(20.0), 21.0 / 32.0)
	assert_eq(FoliageDensityController.overview_keep_fraction(48.0), 21.0 / 32.0)
	assert_eq(FoliageDensityController.overview_keep_fraction(50.0), 21.0 / 32.0)

	# Smooth monotone ramp across 50..130 m in 1/32 steps, hitting 0.0 at >= 130 m.
	var prev := 21.0 / 32.0
	var distinct := {}
	var span := 50.0
	while span <= 130.0:
		var keep := FoliageDensityController.overview_keep_fraction(span)
		assert_lte(keep, prev, "monotone at span %.1f m" % span)
		assert_almost_eq(
			keep * FoliageDensityController.STEPS,
			roundf(keep * FoliageDensityController.STEPS),
			1e-4,
			"quantized to 1/32 at span %.1f m" % span
		)
		distinct[keep] = true
		prev = keep
		span += 1.0
	assert_gt(distinct.size(), 12, "smooth multi-step overview ramp across 50..130 m")
	assert_lt(FoliageDensityController.overview_keep_fraction(96.0), 12.0 / 32.0)
	assert_gt(FoliageDensityController.overview_keep_fraction(129.0), 0.0)
	assert_eq(FoliageDensityController.overview_keep_fraction(130.0), 0.0)
	assert_eq(FoliageDensityController.overview_keep_fraction(320.0), 0.0)
	assert_eq(FoliageDensityController.thinned_count(100, 0.0), 0)


func test_overview_grass_hysteresis_prevents_boundary_flicker() -> void:
	# Zooming out past 130 m drops to 0.0.
	var keep := FoliageDensityController.overview_keep_fraction(130.0, 14.0, 1.0 / 32.0)
	assert_eq(keep, 0.0, "hides at 130 m")
	# Zooming back in inside the 6% band (122.2..130 m) stays at 0.0 (no flicker).
	assert_eq(
		FoliageDensityController.overview_keep_fraction(129.5, 14.0, 0.0),
		0.0,
		"129.5 m inside 6% band stays 0"
	)
	assert_eq(
		FoliageDensityController.overview_keep_fraction(122.5, 14.0, 0.0),
		0.0,
		"122.5 m inside 6% band stays 0"
	)
	# Pulling below 130 * 0.94 = 122.2 m restores smoothly.
	var restored := FoliageDensityController.overview_keep_fraction(121.0, 14.0, 0.0)
	assert_gt(restored, 0.0, "below 122.2 m restores grass")
	# Interior step hysteresis: jittering +/- 1 m around 90 m does not oscillate.
	var at_90 := FoliageDensityController.overview_keep_fraction(90.0, 14.0, 21.0 / 32.0)
	var after_92 := FoliageDensityController.overview_keep_fraction(92.0, 14.0, at_90)
	assert_lte(after_92, at_90)
	assert_eq(
		FoliageDensityController.overview_keep_fraction(90.0, 14.0, after_92),
		after_92,
		"2 m pullback (~2.2% < 6%) holds current step"
	)
	# Jumping straight to home (13.85 m) from 0.0 immediately restores 1.0.
	assert_eq(FoliageDensityController.overview_keep_fraction(13.85, 14.0, 0.0), 1.0)


func test_painter_dabs_adaptive_cell_size_and_overview_hide_hysteresis() -> void:
	# Adaptive cell size: 16 m below 320 m, 30 m on >= 320 m maps (512 m: 32x32=1024 -> 18x18=324).
	assert_eq(ScatterChunker.dab_cell_size_for_extent(97.5), 16.0)
	assert_eq(ScatterChunker.dab_cell_size_for_extent(200.0), 16.0)
	assert_eq(ScatterChunker.dab_cell_size_for_extent(319.9), 16.0)
	assert_eq(ScatterChunker.dab_cell_size_for_extent(320.0), 30.0)
	assert_eq(ScatterChunker.dab_cell_size_for_extent(512.0), 30.0)
	assert_eq(PainterDabs.cell_size_for_extent(97.5), 16.0)
	assert_eq(PainterDabs.cell_size_for_extent(512.0), 30.0)
	var cells_per_axis_512 := ceili(512.0 / PainterDabs.cell_size_for_extent(512.0))
	assert_eq(cells_per_axis_512 * cells_per_axis_512, 324, "512 m max dab cells cut 1,024 -> 324")

	# Live PainterDabs sync on a >= 320 m map merges two sites 20 m apart into one 30 m cell.
	var doc := MapDocument.create_flat(Vector2i(220, 220), "grass", "test", 7)
	assert_gte(doc.extent_m().x, PainterDabs.LARGE_MAP_EXTENT_M)
	var map := Node3D.new()
	add_child_autofree(map)
	var terrain := AuthoredTerrain.new()
	terrain.name = "AuthoredTerrain"
	terrain.document = doc
	map.add_child(terrain)
	var dabs := PainterDabs.new()
	var material := ShaderMaterial.new()
	var sites: Array = [
		PainterSites.site(2.0, 2.0, 0.2, 0.0, 0.1),
		PainterSites.site(22.0, 2.0, 0.2, 0.0, 0.1),
	]
	assert_eq(dabs.sync(map, terrain, material, sites), 2)
	assert_eq(dabs.cell_size_m(), 30.0, "sync picks 30 m dab cells on >= 320 m map")
	assert_eq(dabs.holder().get_child_count(), 1, "sites at x=2 and x=22 share one 30 m cell")
	assert_true(dabs.holder().is_in_group(PainterDabs.OVERVIEW_GROUP))

	# Direct set_camera_span with 6% hysteresis (hide >= 65 m, restore < 61.1 m).
	assert_false(dabs.set_camera_span(64.9))
	assert_true(dabs.holder().visible)
	assert_true(dabs.set_camera_span(65.0))
	assert_false(dabs.holder().visible)
	assert_true(dabs.set_camera_span(62.0), "62 m inside 6% band stays hidden")
	assert_false(dabs.holder().visible)
	assert_false(dabs.set_camera_span(60.5), "below 61.1 m restores instantaneously")
	assert_true(dabs.holder().visible)

	# SceneTree group wiring via FoliageDensityController.update_camera_span().
	FoliageDensityController.update_camera_span(get_tree(), 70.0)
	assert_false(dabs.holder().visible, "group wiring hides PainterDabs at 70 m")
	FoliageDensityController.update_camera_span(get_tree(), 62.0)
	assert_false(dabs.holder().visible, "group wiring respects 6% hysteresis at 62 m")
	FoliageDensityController.update_camera_span(get_tree(), 60.0)
	assert_true(dabs.holder().visible, "group wiring restores PainterDabs at 60 m")
	dabs.clear()


func test_tiny_ground_cover_classifier_never_hides_structural_species() -> void:
	# Tiny non-structural ground cover: pebbles, wildflowers, litter, stubble, sprigs, small ferns.
	assert_true(ScatterChunker.is_tiny_ground_cover("", 0.148, 0.251, false, "Stone_Small"))
	assert_true(ScatterChunker.is_tiny_ground_cover("grass", 0.41, 0.52, true, "Flower_Daisy"))
	assert_true(ScatterChunker.is_tiny_ground_cover("grass", 0.05, 0.44, false, "Litter_Oak"))
	assert_true(ScatterChunker.is_tiny_ground_cover("grass", 0.28, 0.65, false, "Stubble_Burnt"))
	assert_true(ScatterChunker.is_tiny_ground_cover("grass", 0.30, 0.55, false, "Grass_SprigClump"))
	assert_true(ScatterChunker.is_tiny_ground_cover("grass", 0.48, 1.75, false, "Fern_Fern_v1"))

	# Meadow grass stays out of tiny cover so it follows the smooth 50-130 m ramp.
	assert_false(
		ScatterChunker.is_tiny_ground_cover("grass", 0.35, 0.85, false, "Grass_Grass_v0"),
		"meadow grass ramps smoothly across 50-130 m instead of snapping off at 95 m"
	)

	# Structural species: trees, bushes, boulders, medium rocks, logs, stumps, cacti -> NEVER tiny.
	assert_false(ScatterChunker.is_tiny_ground_cover("tree", 9.3, 6.9, false, "Tree_Oak_v0"))
	assert_false(ScatterChunker.is_tiny_ground_cover("tree", 2.1, 2.5, false, "Bush_Bush_v0"))
	assert_false(ScatterChunker.is_tiny_ground_cover("climber", 1.2, 1.4, false, "Bush_IvyBand"))
	assert_false(ScatterChunker.is_tiny_ground_cover("", 1.73, 2.44, false, "Rock_Boulder"))
	assert_false(ScatterChunker.is_tiny_ground_cover("", 0.47, 0.71, false, "Rock_Medium"))
	assert_false(ScatterChunker.is_tiny_ground_cover("", 0.36, 1.07, false, "Stone_Cluster"))
	assert_false(ScatterChunker.is_tiny_ground_cover("", 0.60, 2.77, false, "Wood_SawnLog"))
	assert_false(ScatterChunker.is_tiny_ground_cover("", 0.69, 1.12, false, "Wood_SawnStump"))
	assert_false(ScatterChunker.is_tiny_ground_cover("", 0.86, 0.72, false, "Bush_BarrelCactus"))
	assert_false(ScatterChunker.is_tiny_ground_cover("", 0.0, 0.0, false, "Empty"))


func test_authored_scatter_shadows_and_overview_culling_across_species() -> void:
	var scatter := AuthoredScatter.create()
	scatter.grow_seconds = 0.0
	add_child_autofree(scatter)
	var pts := [Vector2(1.0, 1.0), Vector2(2.0, 2.0), Vector2(3.0, 1.5), Vector2(4.0, 3.0)]
	(
		scatter
		. build_all(
			{
				OAK: _rows(pts),
				BOULDER: _rows(pts),
				GRASS: _rows(pts),
				DAISY: _rows(pts),
				LITTER: _rows(pts),
				PEBBLE: _rows(pts),
			}
		)
	)
	var cell := Vector2i(0, 0)
	var oak_n := scatter.get_cell_node(cell, OAK)
	var boulder_n := scatter.get_cell_node(cell, BOULDER)
	var grass_n := scatter.get_cell_node(cell, GRASS)
	var daisy_n := scatter.get_cell_node(cell, DAISY)
	var litter_n := scatter.get_cell_node(cell, LITTER)
	var pebble_n := scatter.get_cell_node(cell, PEBBLE)

	# Verify cast_shadow = OFF on all tiny ground cover (including non-wind Stone_Small pebble!).
	assert_eq(daisy_n.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
	assert_eq(litter_n.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
	assert_eq(pebble_n.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
	assert_eq(grass_n.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
	assert_ne(oak_n.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
	assert_ne(boulder_n.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)

	# Table/tactical zoom (48 m): everything visible, grass & flowers at 21/32, pebble full.
	FoliageDensityController.update_camera_span(get_tree(), 48.0)
	assert_true(oak_n.visible and boulder_n.visible)
	assert_true(grass_n.visible and daisy_n.visible and litter_n.visible and pebble_n.visible)
	assert_eq(FoliageDensityController.fraction, 21.0 / 32.0)

	# 105 m overview: tiny ground cover (daisy, litter, pebble) hidden; meadow grass still ramping.
	FoliageDensityController.update_camera_span(get_tree(), 105.0)
	assert_true(oak_n.visible and boulder_n.visible, "trees and boulders stay visible")
	assert_true(grass_n.visible, "meadow grass still softly visible at 105 m")
	assert_false(daisy_n.visible, "daisy hidden past 95 m")
	assert_false(litter_n.visible, "litter hidden past 95 m")
	assert_false(pebble_n.visible, "pebble hidden past 95 m")

	# Stepping grass fraction down at 115 m must NEVER re-show already-hidden tiny flora.
	FoliageDensityController.update_camera_span(get_tree(), 115.0)
	assert_false(daisy_n.visible, "daisy stays hidden when grass fraction changes")
	assert_false(litter_n.visible, "litter stays hidden when grass fraction changes")
	assert_false(pebble_n.visible)

	# 135 m wide overview: grass marks also completely hidden (0 draw calls, 0 visible instances).
	FoliageDensityController.update_camera_span(get_tree(), 135.0)
	assert_false(grass_n.visible, "grass hidden at >= 130 m")
	assert_eq(grass_n.multimesh.visible_instance_count, 0)
	assert_true(oak_n.visible and boulder_n.visible, "trees and boulders untouched at 135 m")

	# Zoom back in with 6% hysteresis:
	# 125 m stays hidden for grass & tiny cover; 118 m restores grass only; 91 m keeps tiny hidden;
	# 88 m restores tiny cover; 48 m restores full tabletop state.
	FoliageDensityController.update_camera_span(get_tree(), 125.0)
	assert_false(grass_n.visible, "grass stays hidden at 125 m (6% hysteresis)")
	FoliageDensityController.update_camera_span(get_tree(), 118.0)
	assert_true(grass_n.visible, "grass restores below 122.2 m")
	assert_false(daisy_n.visible, "tiny cover still hidden at 118 m")
	FoliageDensityController.update_camera_span(get_tree(), 91.0)
	assert_false(daisy_n.visible, "tiny cover stays hidden at 91 m (6% hysteresis)")
	assert_false(pebble_n.visible)
	FoliageDensityController.update_camera_span(get_tree(), 88.0)
	assert_true(daisy_n.visible and litter_n.visible and pebble_n.visible, "tiny restores < 89.3 m")


func test_ortho_perspective_tabletop_and_eye_view_drive_same_overview_span() -> void:
	var root := Node3D.new()
	add_child_autofree(root)
	var grass := _chunk(root, "Grass_Grass_v0_MultiMesh_c0_0", 64, "grass", Vector3(0.8, 0.35, 0.8))
	var pebble := _chunk(root, "Stone_Small_MultiMesh_c0_0", 32, "", Vector3(0.2, 0.12, 0.2))
	FoliageDensityController.apply(root)
	assert_eq(
		pebble.cast_shadow,
		GeometryInstance3D.SHADOW_CASTING_SETTING_OFF,
		"GLB-path apply() also forces cast_shadow = OFF on tiny pebbles"
	)

	var map := GameMap.new()
	autofree(map)
	var thinner := GroundThinner.new()
	add_child_autofree(thinner)
	var cam := Camera3D.new()
	add_child_autofree(cam)
	map.camera_node = cam
	thinner.setup(map)

	# 1. Orthographic overview (140 m): hides grass and pebble.
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 140.0
	assert_eq(FoliageDensityController.effective_camera_span(cam), 140.0)
	assert_eq(thinner.target_fraction(), 0.0)
	thinner._process(0.016)
	assert_false(grass.visible)
	assert_false(pebble.visible)

	# 2. Elevated perspective tabletop (PerspectiveOrbitView): same equivalent span math.
	var expected_span := FoliageDensityController.perspective_span_for_distance(120.0, 38.0)
	assert_almost_eq(
		PerspectiveOrbitView.distance_for_size(expected_span, 38.0),
		120.0,
		0.01,
		"perspective_span_for_distance inverts PerspectiveOrbitView.distance_for_size"
	)
	cam.projection = Camera3D.PROJECTION_PERSPECTIVE
	cam.set_meta(CameraRig.PERSPECTIVE_ORBIT_META, true)
	cam.size = 140.0
	assert_eq(FoliageDensityController.effective_camera_span(cam), 140.0)
	assert_eq(thinner.target_fraction(), 0.0)
	cam.size = 45.0
	thinner._process(0.016)
	assert_true(grass.visible and pebble.visible, "perspective tabletop restores at 45 m")
	assert_eq(FoliageDensityController.fraction, 21.0 / 32.0)

	# 3. Street-level EyeView (perspective without PERSPECTIVE_ORBIT_META): always 100% visible.
	cam.size = 200.0
	thinner._process(0.016)
	assert_false(grass.visible)
	cam.remove_meta(CameraRig.PERSPECTIVE_ORBIT_META)
	assert_eq(FoliageDensityController.effective_camera_span(cam), 0.0)
	assert_eq(thinner.target_fraction(), 1.0)
	thinner._process(0.016)
	assert_true(grass.visible and pebble.visible, "street EyeView draws everything")
	assert_eq(FoliageDensityController.fraction, 1.0)


func test_ground_thinner_resets_overview_state_on_map_clear_and_exit_tree() -> void:
	var map := GameMap.new()
	autofree(map)
	var cam := Camera3D.new()
	add_child_autofree(cam)
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 160.0
	map.camera_node = cam
	var thinner := GroundThinner.new()
	add_child(thinner)
	thinner.setup(map)

	# Zoom out to wide overview: all three culling states engage.
	thinner._process(0.016)
	assert_eq(FoliageDensityController.fraction, 0.0)
	assert_true(FoliageDensityController.tiny_cover_hidden)
	assert_true(FoliageDensityController.dabs_hidden)

	# Clearing the map pauses per-frame tracking and resets state for thumbnails / next map.
	thinner.on_map_clearing()
	assert_false(thinner.is_processing(), "map clear pauses GroundThinner")
	assert_eq(FoliageDensityController.fraction, 1.0, "fraction reset on map clear")
	assert_false(FoliageDensityController.tiny_cover_hidden, "tiny cover reset on map clear")
	assert_false(FoliageDensityController.dabs_hidden, "dabs hidden reset on map clear")

	# New map load resumes tracking.
	thinner.on_map_loaded()
	assert_true(thinner.is_processing(), "map load resumes GroundThinner")

	# Re-enter overview, then exit the tree (returning to TitleScreen / RoomPanel).
	thinner._process(0.016)
	assert_eq(FoliageDensityController.fraction, 0.0)
	assert_true(FoliageDensityController.tiny_cover_hidden)
	assert_true(FoliageDensityController.dabs_hidden)
	remove_child(thinner)
	thinner.free()
	assert_eq(FoliageDensityController.fraction, 1.0, "fraction reset on _exit_tree")
	assert_false(FoliageDensityController.tiny_cover_hidden, "tiny cover reset on _exit_tree")
	assert_false(FoliageDensityController.dabs_hidden, "dabs hidden reset on _exit_tree")


func test_painter_dabs_single_source_of_truth_and_sync_preserves_hidden() -> void:
	var doc := MapDocument.create_flat(Vector2i(40, 40), "grass", "test", 7)
	var map := Node3D.new()
	add_child_autofree(map)
	var terrain := AuthoredTerrain.new()
	terrain.name = "AuthoredTerrain"
	terrain.document = doc
	map.add_child(terrain)
	var dabs := PainterDabs.new()
	var material := ShaderMaterial.new()
	var sites: Array = [PainterSites.site(1.0, 1.0, 0.2, 0.0, 0.1)]
	assert_eq(dabs.sync(map, terrain, material, sites), 1)

	# Group-driven hide updates _holder.visible; PainterDabs reads it as single source of truth.
	FoliageDensityController.update_camera_span(get_tree(), 70.0)
	assert_true(dabs.is_overview_hidden(), "reads group-driven hide from _holder.visible")
	assert_true(dabs.set_camera_span(62.0), "6% hysteresis stays hidden after group-driven hide")
	assert_false(dabs.holder().visible)

	# Direct hide while FoliageDensityController.dabs_hidden == false is still restored by group.
	FoliageDensityController.reset()
	assert_true(dabs.set_camera_span(70.0))
	assert_false(dabs.holder().visible)
	assert_eq(
		FoliageDensityController.set_dabs_hidden(get_tree(), false),
		1,
		"set_dabs_hidden(false) restores a directly hidden holder without stale short-circuit"
	)
	assert_true(dabs.holder().visible)
	assert_false(dabs.is_overview_hidden())

	# Re-sync after a terrain transform change preserves hidden state across internal clear().
	assert_true(dabs.set_camera_span(70.0))
	assert_false(dabs.holder().visible)
	terrain.position = Vector3(1.0, 0.0, 0.0)
	assert_eq(dabs.sync(map, terrain, material, sites), 1)
	assert_false(dabs.holder().visible, "ground-change re-sync preserves overview hidden state")
	assert_true(dabs.is_overview_hidden())
	dabs.clear()


func test_biome_prefix_does_not_misclassify_meadow_grass_and_dirty_tracks_flags() -> void:
	# Biome folder prefix containing a tiny-flora token must not misclassify meadow grass.
	assert_false(
		ScatterChunker.is_tiny_ground_cover(
			"grass", 0.40, 0.85, false, "wildflower_meadow/Grass_Grass_v0".get_file()
		),
		"meadow grass in a biome named wildflower_meadow stays on the grass ramp"
	)
	assert_true(
		ScatterChunker.is_tiny_ground_cover(
			"grass", 0.40, 0.90, false, "wildflower_meadow/Fern_Fern_v0".get_file()
		),
		"fern asset stem still classifies as tiny ground cover"
	)

	# PainterStateReset.dirty() reports tiny_cover_hidden and dabs_hidden leaks.
	FoliageDensityController.tiny_cover_hidden = true
	FoliageDensityController.dabs_hidden = true
	var leaked := PainterStateReset.dirty()
	assert_has(leaked, "FoliageDensityController.tiny_cover_hidden")
	assert_has(leaked, "FoliageDensityController.dabs_hidden")
	PainterStateReset.reset()
	assert_eq(PainterStateReset.dirty(), PackedStringArray())
