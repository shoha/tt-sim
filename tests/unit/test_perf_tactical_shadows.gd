extends GutTest

## PERF-8 regression & contract test suite (Tactical 60 m & Tabletop 18 m Shadow Diet):
## 1. Large-map (>= 250 m) orthographic single-cascade full-atlas shadows (SHADOW_ORTHOGONAL) with
##    6% hysteresis at 12.0 m / 11.28 m, preserving 4-split BLENDED for small/medium maps, macro
##    miniature close-ups, perspective EyeView/PerspectiveOrbitView, and perf_budget defaults.
## 2. Low-poly shadow-only sphere blocks (PainterTreeMeshes.block_shadow: 3x fewer crown shadow
##    tris, 10.7x fewer bush shadow tris) and 8-triangle outward-CW tapered trunk shadow frustum.
## 3. Large-map tactical tree/bush/trunk shadow diet: 64 m trunk shadow proxies replacing in-leaf
##    limb ribbon shadows at 18 m (before impostor atlases bake) and 60 m, bare-winter limb
##    preservation + 48 m cutoff, authoring fade & EyeView full restoration, and zero leaks.
## 4. Tactical small-solid shadow gating (PainterSolidsShadow) at >= 48 m (6% hysteresis -> 45.12 m)
##    preserving 18 m tabletop shadows, landmark boulders (> 0.80 m), and hand-placed AuthoredProps.

const BIOME := "temperate_forest_summer_s1"
const OAK := BIOME + "/Tree_Oak_v0"
const BUSH := BIOME + "/Bush_Bush_v0_temperate_forest"
const BOULDER := BIOME + "/Rock_Boulder_summer_08_temperate_forest"
const MED_ROCK := BIOME + "/Rock_Medium_summer_09_temperate_forest"
const STUMP := BIOME + "/Wood_SawnStump_v0_temperate_forest"
const STATE := {"sheet": "core", "mood": "summer", "elevation": 45.0}
const MAP_512 := AABB(Vector3(-256.0, -3.0, -256.0), Vector3(512.0, 22.0, 512.0))
const MAP_150 := AABB(Vector3(-75.0, 0.0, -75.0), Vector3(150.0, 12.0, 150.0))

var _saved_cascades: int = ShadowCascades.DEFAULT


func before_each() -> void:
	_saved_cascades = ShadowCascades.current
	ShadowCascades.current = ShadowCascades.BLENDED
	FoliageDensityController.reset()
	PainterSheet.clear_cache()
	PainterTreeImpostor.clear_cache()


func after_each() -> void:
	ShadowCascades.current = _saved_cascades
	FoliageDensityController.reset()
	PainterAir.clear_globals()
	FoliageLight.last_sun = PainterStateReset.LAST_SUN_FRESH


func _make_rows(points: Array) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	for p: Vector2 in points:
		out.append_array([p.x, 0.0, p.y, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0])
	return out


func _synthetic_record(species: String, bare: bool = false) -> Dictionary:
	var px := PainterTreeImpostorBake.ATLAS_PX
	var is_bush := PainterTreeSpecies.is_bush(species)
	return {
		"species": species,
		"bare": bare,
		"atlas_a": Image.create(px, px, false, Image.FORMAT_RGBA8),
		"atlas_b": Image.create(px, px, false, Image.FORMAT_RGBA8),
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


func _mesh_tri_count(mesh: ArrayMesh) -> int:
	var arr := mesh.surface_get_arrays(0)
	var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	return idx.size() / 3


# =============================================================================
# 1. Single-Cascade Orthographic Shadow Rig & Hysteresis
# =============================================================================


func test_shadow_cascades_tactical_single_ortho_hysteresis_perspective_and_small_maps() -> void:
	assert_eq(ShadowCascades.DEFAULT, ShadowCascades.BLENDED, "perf_budget default preserved")

	var vp := SubViewport.new()
	vp.size = Vector2i(640, 360)
	add_child_autofree(vp)
	var sun := DirectionalLight3D.new()
	vp.add_child(sun)
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	vp.add_child(cam)
	cam.make_current()

	# Small/medium maps (< 250 m) never engage single-ortho cascade at tabletop/tactical zoom.
	ShadowCascades.mark_tactical_map(sun, 200.0)
	assert_false(sun.has_meta(ShadowCascades.META_TACTICAL_EXTENT), "< 250 m does not mark sun")
	cam.size = 60.0
	ShadowCascades.apply_overview_to(sun, ShadowCascades.BLENDED, ShadowCascades.TIER_TABLE)
	assert_eq(sun.directional_shadow_mode, DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS)
	assert_true(sun.directional_shadow_blend_splits)

	# Large map (512 m) marked via PainterScene.sync_shadow_bounds():
	var scene := PainterScene.new()
	var env := Environment.new()
	assert_true(scene.take(env, sun, "core", "summer", 45.0))
	scene.sync_shadow_bounds(MAP_512)
	assert_almost_eq(float(sun.get_meta(ShadowCascades.META_TACTICAL_EXTENT)), 512.0, 0.01)

	# Tabletop 18 m & tactical 60 m engage full-atlas single orthogonal cascade (no blend overhead).
	for sz: float in [12.0, 18.0, 60.0]:
		cam.size = sz
		ShadowCascades.apply_overview_to(sun, ShadowCascades.BLENDED, ShadowCascades.TIER_TABLE)
		assert_eq(
			sun.directional_shadow_mode,
			DirectionalLight3D.SHADOW_ORTHOGONAL,
			"%.0f m on 512 m uses full-atlas single orthogonal cascade" % sz
		)
		assert_false(sun.directional_shadow_blend_splits)

	# 6% hysteresis holds at 11.5 m (> 11.28 m) and restores 4-split BLENDED at 11.0 m (miniature
	# close-up).
	cam.size = 11.5
	ShadowCascades.apply_overview_to(sun, ShadowCascades.BLENDED, ShadowCascades.TIER_TABLE)
	assert_eq(sun.directional_shadow_mode, DirectionalLight3D.SHADOW_ORTHOGONAL, "11.5 m holds")
	cam.size = 11.0
	ShadowCascades.apply_overview_to(sun, ShadowCascades.BLENDED, ShadowCascades.TIER_TABLE)
	assert_eq(
		sun.directional_shadow_mode,
		DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS,
		"11.0 m macro close-up restores 4-split cascades"
	)
	assert_true(sun.directional_shadow_blend_splits)

	# Perspective camera (EyeView / PerspectiveOrbitView) always restores 4-split BLENDED.
	cam.size = 60.0
	ShadowCascades.apply_overview_to(sun, ShadowCascades.BLENDED, ShadowCascades.TIER_TABLE)
	assert_eq(sun.directional_shadow_mode, DirectionalLight3D.SHADOW_ORTHOGONAL)
	cam.projection = Camera3D.PROJECTION_PERSPECTIVE
	ShadowCascades.apply_overview_to(sun, ShadowCascades.BLENDED, ShadowCascades.TIER_TABLE)
	assert_eq(
		sun.directional_shadow_mode,
		DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS,
		"perspective camera always keeps 4-split PSSM"
	)
	assert_true(sun.directional_shadow_blend_splits)

	# PainterScene.release_sun() cleans up tactical metadata completely.
	scene.release_sun()
	assert_false(sun.has_meta(ShadowCascades.META_TACTICAL_EXTENT))
	assert_false(sun.has_meta(ShadowCascades.META_TACTICAL_ORTHO_ACTIVE))
	scene.release_env()

	# Small map sync_shadow_bounds clears metadata.
	assert_true(scene.take(env, sun, "core", "summer", 45.0))
	scene.sync_shadow_bounds(MAP_512)
	assert_true(sun.has_meta(ShadowCascades.META_TACTICAL_EXTENT))
	scene.sync_shadow_bounds(MAP_150)
	assert_false(sun.has_meta(ShadowCascades.META_TACTICAL_EXTENT))
	scene.release()


# =============================================================================
# 2. Low-Poly Shadow Meshes & Tapered Trunk Frustum Winding/Normals
# =============================================================================


func test_low_poly_shadow_meshes_and_trunk_shadow_winding_and_normals() -> void:
	var tree_full := _mesh_tri_count(PainterTreeMeshes.block(PainterTreePack.ELL_PER_INST, false))
	var tree_sh := _mesh_tri_count(
		PainterTreeMeshes.block_shadow(PainterTreePack.ELL_PER_INST, false)
	)
	assert_eq(tree_sh * 3, tree_full, "crown shadow sphere block cuts triangles exactly 3x")

	var bush_full := _mesh_tri_count(PainterTreeMeshes.block(PainterTrees.BUSH_ELL_PER_INST, true))
	var bush_sh := _mesh_tri_count(
		PainterTreeMeshes.block_shadow(PainterTrees.BUSH_ELL_PER_INST, true)
	)
	assert_lte(bush_sh * 10, bush_full, "bush shadow sphere block cuts triangles >= 10x")

	var trunk := PainterTreeMeshes.trunk_shadow_mesh()
	assert_eq(trunk.get_surface_count(), 1)
	var arrays := trunk.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	assert_eq(verts.size(), 8, "4-sided frustum has 8 vertices")
	assert_eq(normals.size(), 8, "8 unit vertex normals for shadow_normal_bias")
	assert_eq(indices.size(), 24, "8 side triangles (24 indices)")
	for i in verts.size():
		assert_almost_eq(normals[i].length(), 1.0, 1e-5, "trunk normal %d is unit length" % i)
		var radial := Vector3(verts[i].x, 0.0, verts[i].z).normalized()
		assert_gt(normals[i].dot(radial), 0.999, "trunk normal %d points outward" % i)
	# Godot front faces use clockwise winding: (v2 - v0) x (v1 - v0) points outward.
	for t in range(0, indices.size(), 3):
		var v0 := verts[indices[t]]
		var v1 := verts[indices[t + 1]]
		var v2 := verts[indices[t + 2]]
		var front_n := (v2 - v0).cross(v1 - v0)
		var centroid := (v0 + v1 + v2) / 3.0
		var radial_c := Vector3(centroid.x, 0.0, centroid.z)
		assert_gt(
			front_n.dot(radial_c), 0.0, "trunk triangle %d has outward Godot CW winding" % (t / 3)
		)


# =============================================================================
# 3. Large-Map Tactical Tree/Bush/Trunk Shadow Diet & Restorations
# =============================================================================


func test_large_map_tactical_tree_bush_trunk_shadow_diet_and_restores() -> void:
	var map := Node3D.new()
	map.name = "LevelMap"
	add_child_autofree(map)
	# 336x336 cells = 512.06 m large map (same as 512 m benchmark).
	var doc := MapDocument.create_flat(Vector2i(336, 336), "forest_floor", "perf8", 31)
	var scatter := AuthoredScatter.create()
	scatter.budget = 1_000_000_000
	scatter.grow_seconds = 0.0
	map.add_child(scatter)
	(
		scatter
		. build_all(
			{
				OAK: _make_rows([Vector2(2.0, 2.0), Vector2(8.0, 5.0), Vector2(70.0, 4.0)]),
				BUSH: _make_rows([Vector2(4.0, 6.0), Vector2(9.0, 7.0)]),
			}
		)
	)

	var trees := PainterTrees.new()
	trees.paint(map, [scatter], doc, STATE)
	trees.complete()

	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	add_child_autofree(cam)

	# 1. Tabletop 18 m BEFORE any impostor atlases are baked:
	#    trunk shadow proxies build automatically, limbs stay camera-visible with cast_shadow=OFF,
	#    and crown/bush shadow twins swap to low-poly block_shadow() + discard-free fast_material!
	assert_false(trees.impostor.has_any_atlas(), "no impostor atlases yet at 18 m")
	cam.size = 18.0
	trees.impostor.update_zoom(trees, cam, PainterTrees.lod_for(cam.size), false)
	assert_true(trees.impostor.tactical_shadows_active, "tactical shadow diet active at 18 m")
	assert_true(trees.impostor.trunk_shadow_active, "trunk shadow proxy active at 18 m")
	assert_eq(trees.impostor.trunk_shadow_instance_count(), 3, "all 3 trees packed in trunk proxy")
	for tn: Variant in trees.impostor.trunk_shadow_nodes().values():
		var tgi := tn as GeometryInstance3D
		assert_eq(tgi.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY)
		assert_true(tgi.visible)
	for c: Dictionary in trees.cells.values():
		var ns: Array = c["nodes"]
		var limb := ns[1] as GeometryInstance3D
		assert_true(limb.visible, "live camera limbs stay visible at 18 m")
		assert_eq(
			limb.cast_shadow,
			GeometryInstance3D.SHADOW_CASTING_SETTING_OFF,
			"heavy limb ribbons drop shadow casting when trunk proxy is active"
		)
		var twin := ns[PainterTreeFast.SHADOW_NODE] as MultiMeshInstance3D
		assert_eq(twin.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY)
		assert_eq(twin.material_override, trees.fast_material, "discard-free shadow twin")
		assert_eq(
			twin.multimesh.mesh,
			PainterTreeMeshes.block_shadow(PainterTreePack.ELL_PER_INST, false),
			"tree twin uses 3x lower-poly shadow sphere block"
		)
	for bc: Dictionary in trees.bush_cells.values():
		var bns: Array = bc["nodes"]
		var btwin := bns[PainterTreeFast.SHADOW_NODE] as MultiMeshInstance3D
		assert_eq(btwin.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY)
		assert_eq(btwin.material_override, trees.fast_material)
		assert_eq(
			btwin.multimesh.mesh,
			PainterTreeMeshes.block_shadow(PainterTrees.BUSH_ELL_PER_INST, true),
			"bush twin uses 10.7x lower-poly shadow sphere block"
		)

	# 2. Tactical 60 m with impostor atlases baked:
	#    impostors active, trunk proxy active, limbs hidden & shadow-off, crown & bush twins low-poly
	#    (and single-octahedron crown shadow proxy stays OFF to preserve organic 60 m shadows).
	trees.impostor.add_baked(_synthetic_record("oak"))
	trees.impostor.add_baked(_synthetic_record("bush"))
	trees.impostor.upload_atlases()
	trees.sync_impostor()
	cam.size = 60.0
	trees.impostor.update_zoom(trees, cam, PainterTrees.lod_for(cam.size), false)
	assert_true(trees.impostor.active, "tree impostors active at 60 m")
	assert_true(trees.impostor.trunk_shadow_active, "trunk shadow proxy active at 60 m")
	assert_false(trees.impostor.shadow_proxy_active, "single-octahedron proxy stays off at 60 m")
	for c: Dictionary in trees.cells.values():
		var limb := c["nodes"][1] as GeometryInstance3D
		assert_false(limb.visible, "impostored limb hidden at 60 m")
		assert_eq(limb.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)

	# 3. Wide overview 150 m: trunk shadow proxy drops (sub-pixel trunks); bush twins drop.
	cam.size = 150.0
	trees.impostor.update_zoom(trees, cam, PainterTrees.lod_for(cam.size), false)
	assert_false(trees.impostor.trunk_shadow_active, "trunk proxy off past 140 m")
	for tn: Variant in trees.impostor.trunk_shadow_nodes().values():
		var tgi := tn as GeometryInstance3D
		assert_false(tgi.visible)
		assert_eq(tgi.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)

	# 4. Bare winter (_bare = true): trunk proxy off, full limb branch shadows active at 18 m,
	#    dropped at >= 48 m with 6% hysteresis (46 m holds, 45 m restores).
	trees.set("_bare", true)
	cam.size = 18.0
	trees.impostor.update_zoom(trees, cam, PainterTrees.lod_for(cam.size), false)
	assert_false(trees.impostor.trunk_shadow_active, "bare winter disables trunk proxy")
	assert_false(trees.impostor.bare_limbs_dropped, "bare limbs cast at 18 m")
	for c: Dictionary in trees.cells.values():
		var limb := c["nodes"][1] as GeometryInstance3D
		assert_eq(limb.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_ON)
	cam.size = 48.0
	trees.impostor.update_zoom(trees, cam, PainterTrees.lod_for(cam.size), false)
	assert_true(trees.impostor.bare_limbs_dropped, "bare limbs drop at 48 m")
	cam.size = 46.0
	trees.impostor.update_zoom(trees, cam, PainterTrees.lod_for(cam.size), false)
	assert_true(trees.impostor.bare_limbs_dropped, "46 m holds bare limb drop (6% hysteresis)")
	cam.size = 45.0
	trees.impostor.update_zoom(trees, cam, PainterTrees.lod_for(cam.size), false)
	assert_false(trees.impostor.bare_limbs_dropped, "45 m (< 45.12 m) restores bare limbs")
	trees.set("_bare", false)

	# 5. Authoring canopy fade immediately suspends tactical diet & restores full meshes/shaders.
	cam.size = 18.0
	trees.impostor.update_zoom(trees, cam, PainterTrees.lod_for(cam.size), true)
	assert_false(trees.impostor.tactical_shadows_active, "fade suspends tactical diet")
	assert_false(trees.impostor.trunk_shadow_active, "fade suspends trunk proxy")
	for c: Dictionary in trees.cells.values():
		var ns: Array = c["nodes"]
		assert_eq(
			(ns[1] as GeometryInstance3D).cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		)
		var twin := ns[PainterTreeFast.SHADOW_NODE] as MultiMeshInstance3D
		assert_eq(
			twin.multimesh, (ns[0] as MultiMeshInstance3D).multimesh, "full MultiMesh restored"
		)
		assert_eq(twin.material_override, trees.materials()[0], "full eroded shader restored")

	# 6. Perspective EyeView suspends tactical diet & restores full tabletop shadows.
	trees.impostor.update_zoom(trees, cam, PainterTrees.lod_for(cam.size), false)
	assert_true(trees.impostor.tactical_shadows_active)
	cam.projection = Camera3D.PROJECTION_PERSPECTIVE
	trees.impostor.update_zoom(trees, cam, PainterTrees.lod_for(cam.size), false)
	assert_false(trees.impostor.tactical_shadows_active, "EyeView restores full shadows")
	assert_false(trees.impostor.trunk_shadow_active)

	# 7. Clean release frees all trunk shadow proxy nodes.
	trees.release()
	assert_eq(trees.impostor.trunk_shadow_cell_count(), 0)
	await get_tree().process_frame


func test_small_map_never_activates_tactical_tree_shadow_diet() -> void:
	var map := Node3D.new()
	map.name = "LevelMap"
	add_child_autofree(map)
	var doc := MapDocument.create_flat(Vector2i(100, 100), "forest_floor", "perf8_small", 37)
	var scatter := AuthoredScatter.create()
	scatter.budget = 1_000_000_000
	scatter.grow_seconds = 0.0
	map.add_child(scatter)
	scatter.build_all({OAK: _make_rows([Vector2(2.0, 2.0)])})

	var trees := PainterTrees.new()
	trees.paint(map, [scatter], doc, STATE)
	trees.complete()

	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 18.0
	add_child_autofree(cam)
	trees.impostor.update_zoom(trees, cam, PainterTrees.lod_for(cam.size), false)
	assert_false(trees.impostor.tactical_shadows_active, "< 250 m keeps full tabletop shadows")
	assert_eq(trees.impostor.trunk_shadow_cell_count(), 0)
	var ns: Array = trees.cells.values()[0]["nodes"]
	assert_eq(
		(ns[1] as GeometryInstance3D).cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	)
	assert_eq(
		(ns[PainterTreeFast.SHADOW_NODE] as MultiMeshInstance3D).multimesh,
		(ns[0] as MultiMeshInstance3D).multimesh
	)
	trees.release()
	await get_tree().process_frame


# =============================================================================
# 4. Tactical Small-Solid Shadow Gate (PainterSolidsShadow)
# =============================================================================


func test_tactical_small_solid_shadow_gate_hysteresis_and_prop_preservation() -> void:
	var scatter := AuthoredScatter.create()
	scatter.grow_seconds = 0.0
	scatter.configure_for_extent(512.0)
	add_child_autofree(scatter)
	(
		scatter
		. build_all(
			{
				BOULDER: _make_rows([Vector2(2.0, 2.0)]),
				MED_ROCK: _make_rows([Vector2(4.0, 4.0)]),
				STUMP: _make_rows([Vector2(6.0, 6.0)]),
			}
		)
	)
	var props := AuthoredScatter.create()
	props.name = "AuthoredProps"
	props.grow_seconds = 0.0
	props.configure_for_extent(512.0)
	add_child_autofree(props)
	props.build_all({STUMP: _make_rows([Vector2(8.0, 8.0)])})

	var boulder := scatter.get_cell_node(Vector2i(0, 0), BOULDER)
	var med_rock := scatter.get_cell_node(Vector2i(0, 0), MED_ROCK)
	var stump := scatter.get_cell_node(Vector2i(0, 0), STUMP)
	var prop_stump := props.get_cell_node(Vector2i(0, 0), STUMP)

	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	add_child_autofree(cam)

	var gate := PainterSolidsShadow.new()

	# 1. Tabletop 18 m & 45 m: all solids cast shadows.
	for sz: float in [18.0, 45.0]:
		cam.size = sz
		gate.update(get_tree(), 512.0, cam, false)
		assert_false(gate.active, "inactive at %.0f m" % sz)
		assert_ne(med_rock.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
		assert_ne(stump.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
		assert_ne(boulder.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
		assert_ne(prop_stump.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)

	# 2. Tactical 48 m & 60 m: non-prop small solids drop shadows; boulders & AuthoredProps stay ON.
	cam.size = 48.0
	gate.update(get_tree(), 512.0, cam, false)
	assert_true(gate.active, "engages at 48 m")
	assert_eq(med_rock.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
	assert_eq(stump.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
	assert_ne(
		boulder.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "boulders stay ON"
	)
	assert_ne(
		prop_stump.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "props stay ON"
	)

	# 3. 6% hysteresis holds at 46 m (> 45.12 m) and restores at 45 m (< 45.12 m).
	cam.size = 46.0
	gate.update(get_tree(), 512.0, cam, false)
	assert_true(gate.active, "46 m holds tactical small-solid gate")
	assert_eq(med_rock.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
	cam.size = 45.0
	gate.update(get_tree(), 512.0, cam, false)
	assert_false(gate.active, "45 m restores small-solid shadows")
	assert_ne(med_rock.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
	assert_ne(stump.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)

	# 4. Reconciles cleanly when zooming down from 90 m -> 60 m (FoliageDensityController re-enables
	#    small solids at 79.9 m; PainterSolidsShadow keeps them gated at 60 m!).
	cam.size = 90.0
	FoliageDensityController.update_camera_span(get_tree(), 90.0)
	gate.update(get_tree(), 512.0, cam, false)
	assert_true(FoliageDensityController.small_solid_shadows_off)
	cam.size = 60.0
	FoliageDensityController.update_camera_span(get_tree(), 60.0)
	assert_false(FoliageDensityController.small_solid_shadows_off)
	assert_true(gate.needs_update(512.0, cam, false), "detects FDC transition at 60 m")
	gate.update(get_tree(), 512.0, cam, false)
	assert_eq(med_rock.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)

	# 5. Perspective EyeView & small maps (< 250 m) restore small-solid shadows cleanly.
	cam.projection = Camera3D.PROJECTION_PERSPECTIVE
	gate.update(get_tree(), 512.0, cam, false)
	assert_false(gate.active, "EyeView restores small-solid shadows")
	assert_ne(med_rock.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 60.0
	gate.update(get_tree(), 200.0, cam, false)
	assert_false(gate.active, "< 250 m maps never gate small solids at 60 m")
	assert_ne(med_rock.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)

	# 6. Non-fading scatter rebuilds (undo/redo) at 48-84 m re-gate newly created small-solid
	#    chunks cleanly when update() is called with force = true.
	gate.update(get_tree(), 512.0, cam, false)
	assert_true(gate.active)
	var rebuilt := AuthoredScatter.create()
	rebuilt.grow_seconds = 0.0
	rebuilt.configure_for_extent(512.0)
	add_child_autofree(rebuilt)
	rebuilt.build_all({MED_ROCK: _make_rows([Vector2(10.0, 10.0)])})
	var new_med := rebuilt.get_cell_node(Vector2i(0, 0), MED_ROCK)
	assert_ne(
		new_med.cast_shadow,
		GeometryInstance3D.SHADOW_CASTING_SETTING_OFF,
		"fresh undo/redo chunk starts with shadows ON at 60 m"
	)
	var written := gate.update(get_tree(), 512.0, cam, false, true)
	assert_gt(written, 0, "force = true re-gates newly rebuilt small-solid chunk")
	assert_eq(new_med.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)


func test_take_at_18m_without_atlases_updates_trunk_proxy_and_keeps_cell_tactical_shadows() -> void:
	var map := Node3D.new()
	map.name = "LevelMap"
	add_child_autofree(map)
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 18.0
	map.add_child(cam)
	cam.make_current()

	var doc := MapDocument.create_flat(Vector2i(336, 336), "forest_floor", "perf8_take", 41)
	var scatter := AuthoredScatter.create()
	scatter.budget = 1_000_000_000
	scatter.grow_seconds = 0.0
	map.add_child(scatter)
	scatter.build_all({OAK: _make_rows([Vector2(2.0, 2.0), Vector2(8.0, 5.0), Vector2(70.0, 4.0)])})

	var trees := PainterTrees.new()
	trees.paint(map, [scatter], doc, STATE)
	trees.complete()
	assert_false(trees.impostor.has_any_atlas(), "no impostor atlases baked at 18 m")

	trees.call("_on_frame")
	assert_true(trees.impostor.tactical_shadows_active)
	assert_true(trees.impostor.trunk_shadow_active)
	assert_eq(trees.impostor.trunk_shadow_instance_count(), 3)
	assert_null(trees.impostor.material, "impostor material stays uncreated without atlases")

	# Lifting one tree out of cell (0, 0) via take() immediately removes its trunk shadow proxy
	# instance and preserves low-poly/shadow-off tactical overrides on the rebuilt cell.
	var actor := trees.take(Vector3(2.0, 0.0, 2.0), map, false)
	assert_false(actor.is_empty(), "event actor created")
	assert_null(trees.impostor.material, "take() without atlases never materializes impostor mat")
	assert_eq(
		trees.impostor.trunk_shadow_instance_count(),
		2,
		"held tree removed from trunk shadow proxy immediately (zero phantom trunk shadow)"
	)
	var cell_nodes: Array = trees.cells[Vector2i(0, 0)]["nodes"]
	assert_eq(
		(cell_nodes[1] as GeometryInstance3D).cast_shadow,
		GeometryInstance3D.SHADOW_CASTING_SETTING_OFF,
		"rebuilt cell retains cast_shadow = OFF on heavy limb ribbons"
	)
	var twin := cell_nodes[PainterTreeFast.SHADOW_NODE] as MultiMeshInstance3D
	assert_eq(
		twin.multimesh.mesh,
		PainterTreeMeshes.block_shadow(PainterTreePack.ELL_PER_INST, false),
		"rebuilt cell retains low-poly crown shadow mesh"
	)
	assert_eq(twin.material_override, trees.fast_material, "rebuilt cell retains fast_material")

	trees.drop(actor)
	trees.call("_on_frame")
	assert_eq(trees.impostor.trunk_shadow_instance_count(), 3, "drop restores trunk proxy count")
	trees.release()
	await get_tree().process_frame


func test_disabling_impostor_cleans_up_tactical_and_solid_overrides_without_loop() -> void:
	var map := Node3D.new()
	map.name = "LevelMap"
	add_child_autofree(map)
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 60.0
	map.add_child(cam)
	cam.make_current()

	var doc := MapDocument.create_flat(Vector2i(336, 336), "forest_floor", "perf8_disable", 43)
	var scatter := AuthoredScatter.create()
	scatter.budget = 1_000_000_000
	scatter.grow_seconds = 0.0
	scatter.configure_for_extent(512.0)
	map.add_child(scatter)
	scatter.build_all(
		{OAK: _make_rows([Vector2(2.0, 2.0)]), MED_ROCK: _make_rows([Vector2(4.0, 4.0)])}
	)
	var med_rock := scatter.get_cell_node(Vector2i(0, 0), MED_ROCK)

	var trees := PainterTrees.new()
	trees.paint(map, [scatter], doc, STATE)
	trees.complete()
	trees.call("_on_frame")

	assert_true(trees.impostor.tactical_shadows_active)
	assert_true(trees.impostor.trunk_shadow_active)
	assert_true(trees.impostor.solids_shadow.active)
	assert_true(trees.impostor.has_active_state())
	assert_eq(med_rock.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)

	# Disabling impostor runs one cleanup pass via has_active_state(), restoring every override
	# cleanly and settling needs_zoom_update() back to false (no per-frame busy loop).
	trees.impostor.enabled = false
	trees.call("_on_frame")
	assert_false(trees.impostor.tactical_shadows_active, "tactical shadow diet cleared")
	assert_false(trees.impostor.trunk_shadow_active, "trunk shadow proxy cleared")
	assert_false(trees.impostor.solids_shadow.active, "small-solid shadow gate cleared")
	assert_false(trees.impostor.has_active_state(), "no stuck active flags remain")
	assert_false(
		trees.impostor.needs_zoom_update(cam, false),
		"needs_zoom_update settles false after disable cleanup (zero busy loop)"
	)
	var ns: Array = trees.cells.values()[0]["nodes"]
	assert_eq(
		(ns[1] as GeometryInstance3D).cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	)
	var twin := ns[PainterTreeFast.SHADOW_NODE] as MultiMeshInstance3D
	assert_eq(twin.multimesh, (ns[0] as MultiMeshInstance3D).multimesh)
	assert_eq(twin.material_override, trees.materials()[0])
	assert_ne(med_rock.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)

	trees.release()
	await get_tree().process_frame
