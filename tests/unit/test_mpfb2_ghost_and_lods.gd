extends GutTest

## Unit & integration tests for Wave 8.3 (TokenGhost Architecture E A2+B+C+D, low-poly smooth-normal
## shadow/ghost proxy, per-shader-family surface merging, and deterministic tabletop mesh LODs):
## (a) MPFB2 source_of() resolves authentic non-periwinkle primary outfit tints for ghosts & pins.
## (b) TokenGhost.body_bounds() reports posed collision bounds (r < 0.6 m, h < 2.1 m) across all 6
##     archetypes instead of unskinned T-pose AABBs.
## (c) Occlusion-gated TokenGhost: 0 active in open field, active behind Layer-1 wall, behind
##     tree/bush visual occluders, and while highlighted/dragged, plus Low-tier & overflow fallback.
## (d) Shared smooth-normal low-poly shadow/ghost proxy (<= 3K tris, 1 surface, 0 duplicate
##     Skeleton3D) with high-poly MPFB2 meshes set to cast_shadow = OFF.
## (e) Merged baked board tokens have <= 4 visible surfaces (3: BaseBody, MergedGarments,
##     MergedHairCards) while Character Creator keeps unmerged editable garment meshes untouched.
## (f) Tabletop LOD1 reduces visible tris cleanly (<= 26K tris/avatar) at Home Ortho (size >= 10)
##     while Close Ortho (size <= 5), Eye View (2.5 m perspective), and Creator keep full LOD0.

const CREATOR_PATH := "res://scenes/ui/mpfb2_character_creator.gd"
const ARCHETYPES: Array[String] = [
	"paladin",
	"archmage",
	"stout_dwarf",
	"tavern_bard",
	"woodland_ranger",
	"scifi_scout",
]

var _old_scene: Node = null
var _scene: Node3D = null
var _was_enabled := true
var _was_low_tier := false


func before_each() -> void:
	_was_enabled = TokenGhost.enabled
	_was_low_tier = TokenGhost.low_tier
	TokenGhost.enabled = true
	TokenGhost.low_tier = false
	TokenGhost.reset_budget_state()
	AvatarShadeCache.clear()
	_old_scene = get_tree().current_scene
	_scene = Node3D.new()
	_scene.name = "Mpfb2GhostAndLodsTestScene"
	get_tree().root.add_child(_scene)
	get_tree().current_scene = _scene


func after_each() -> void:
	for node in _scene.find_children("ColorRect", "ColorRect", true, false):
		UIManager.unregister_overlay(node as Control)
	TokenGhost.enabled = _was_enabled
	TokenGhost.low_tier = _was_low_tier
	TokenGhost.reset_budget_state()
	AvatarShadeCache.clear()
	get_tree().current_scene = _old_scene
	_scene.free()


func _spawn_mpfb2(arch_id: String, label: String = "") -> BoardToken:
	var recipe := CharacterCreatorRecipe.from_archetype(arch_id)
	var tok := AvatarTokenFactory.create(recipe, label if not label.is_empty() else arch_id)
	_scene.add_child(tok)
	return tok


static func _mesh_tris(mesh: Mesh) -> int:
	if mesh == null:
		return 0
	var total := 0
	for s in mesh.get_surface_count():
		var arr := mesh.surface_get_arrays(s)
		if arr.size() > Mesh.ARRAY_INDEX and arr[Mesh.ARRAY_INDEX] is PackedInt32Array:
			total += (arr[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
	return total


# --- (a) & (b): Authentic non-periwinkle tint & posed collision body_bounds ------------------


func test_mpfb2_resolves_authentic_non_periwinkle_tints_and_posed_bounds() -> void:
	var expected_non_gold_blue_paladin := Color.html("#3864b4")
	for arch_id in ARCHETYPES:
		var tok := _spawn_mpfb2(arch_id)
		var meshes := TokenGhost.meshes_of(tok.rigid_body)
		assert_gt(meshes.size(), 0, "%s has visual meshes" % arch_id)

		# (a) Authentic non-periwinkle tint for both ghost outline & TokenMarkers pin.
		var ghost_vivid := TokenColors.vivid_of_meshes(meshes, true)
		var pin_vivid := TokenColors.vivid_of_meshes(meshes, false)
		assert_false(
			ghost_vivid.is_equal_approx(TokenColors.NO_COLOR),
			(
				"%s ghost vivid color is authentic (not #9ea8c7 periwinkle: got #%s)"
				% [arch_id, ghost_vivid.to_html(false)]
			)
		)
		assert_false(
			pin_vivid.is_equal_approx(TokenColors.NO_COLOR),
			(
				"%s pin vivid color is authentic (not #9ea8c7 periwinkle: got #%s)"
				% [arch_id, pin_vivid.to_html(false)]
			)
		)
		if arch_id == "paladin":
			assert_almost_eq(
				ghost_vivid.h,
				expected_non_gold_blue_paladin.h,
				0.06,
				(
					"Paladin resolves authentic royal blue (#%s), not gold or periwinkle"
					% ghost_vivid.to_html(false)
				)
			)

		# (b) Posed collision bounds strictly tighter than T-pose AABB (r < 0.6 m, h < 2.1 m).
		var bounds := TokenGhost.body_bounds(tok.rigid_body, meshes)
		assert_false(bounds.is_empty(), "%s body_bounds non-empty" % arch_id)
		var r := float(bounds["radius"])
		var h := float(bounds["half_height"]) * 2.0
		assert_lt(r, 0.60, "%s posed radius %.3f m < 0.60 m (was 0.81-0.93 m)" % [arch_id, r])
		assert_gt(r, 0.30, "%s posed radius %.3f m > 0.30 m" % [arch_id, r])
		assert_lt(h, 2.10, "%s posed height %.3f m < 2.10 m (was 2.38-2.70 m)" % [arch_id, h])
		assert_gt(h, 1.10, "%s posed height %.3f m > 1.10 m" % [arch_id, h])
		gut.p(
			(
				"%-16s ghost=#%s pin=#%s r=%.2fm h=%.2fm"
				% [arch_id, ghost_vivid.to_html(false), pin_vivid.to_html(false), r, h]
			)
		)
	await get_tree().process_frame


# --- (c): Occlusion-gated TokenGhost (open field=0, wall/tree/highlight=active, Low=D) -------


func test_occlusion_gated_ghost_and_proxy_routing_across_open_wall_tree_and_highlight() -> void:
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 13.85
	_scene.add_child(cam)
	cam.look_at_from_position(Vector3(0.0, 12.4, 12.4), Vector3.ZERO)
	cam.make_current()

	var map_root := Node3D.new()
	map_root.name = "MapContainer"
	_scene.add_child(map_root)

	var tok_open := _spawn_mpfb2("paladin", "OpenPaladin")
	tok_open.rigid_body.position = Vector3(-3.0, 0.0, 0.0)

	var tok_wall := _spawn_mpfb2("archmage", "WallMage")
	tok_wall.rigid_body.position = Vector3(0.0, 0.0, 0.0)

	var tok_tree := _spawn_mpfb2("tavern_bard", "TreeBard")
	tok_tree.rigid_body.position = Vector3(3.0, 0.0, 0.0)

	# Layer-1 wall strictly in front of WallMage along camera ray (+Y/+Z toward camera).
	var wall := StaticBody3D.new()
	wall.collision_layer = 1
	var wall_col := CollisionShape3D.new()
	var wall_box := BoxShape3D.new()
	wall_box.size = Vector3(1.6, 3.0, 0.4)
	wall_col.shape = wall_box
	wall.add_child(wall_col)
	wall.position = Vector3(0.0, 1.5, 1.4)
	map_root.add_child(wall)

	# Non-collided visual tree crown MeshInstance3D strictly in front of TreeBard (no collider!).
	var tree_mi := MeshInstance3D.new()
	tree_mi.name = "TestCanopyMesh"
	var crown_mesh := BoxMesh.new()
	crown_mesh.size = Vector3(2.2, 3.5, 2.2)
	tree_mi.mesh = crown_mesh
	tree_mi.position = Vector3(3.0, 2.4, 1.5)
	map_root.add_child(tree_mi)

	await get_tree().physics_frame
	AvatarShadeCache.clear()
	TokenGhost.reset_budget_state()
	TokenGhost.apply_budget(get_tree(), cam, map_root)

	assert_false(
		TokenGhost.is_active_on(tok_open), "open-field MPFB2 token has 0 active ghost passes"
	)
	assert_true(
		TokenGhost.is_active_on(tok_wall), "MPFB2 token behind Layer-1 wall activates ghost"
	)
	assert_true(
		TokenGhost.is_active_on(tok_tree),
		"MPFB2 token behind uncollided visual tree canopy activates ghost via AvatarShadeCache"
	)

	# Verify ONLY GhostProxy carries the ghost shader (never the high-poly character meshes!).
	var wall_view := AvatarTokenFactory.mpfb2_view_of(tok_wall)
	var wall_proxy: MeshInstance3D = wall_view.ghost_proxy()
	assert_true(wall_proxy.visible, "GhostProxy is visible when occluded")
	assert_same(
		TokenGhost.overlay_of(wall_proxy),
		TokenGhost.shared_material(),
		"GhostProxy uses 1 shared A2 ShaderMaterial"
	)
	for mi in TokenGhost.meshes_of(tok_wall.rigid_body):
		assert_null(
			TokenGhost.overlay_of(mi),
			"high-poly MPFB2 mesh %s receives zero material_overlay passes" % mi.name
		)

	# Hovering / highlighting open-field token activates gold ghost immediately (0-frame latency).
	tok_open.add_highlight()
	assert_true(TokenGhost.is_active_on(tok_open), "highlighted open token activates gold ghost")
	var open_proxy: MeshInstance3D = AvatarTokenFactory.mpfb2_view_of(tok_open).ghost_proxy()
	var open_inner: Color = open_proxy.get_instance_shader_parameter(TokenGhost.PARAM_LINE_INNER)
	assert_almost_eq(open_inner.h, TokenGhost.SELECTED_RIM.h, 0.02, "highlighted proxy uses gold")
	tok_open.remove_highlight()
	assert_false(TokenGhost.is_active_on(tok_open), "unhighlighted open token returns to 0 passes")

	# Low graphics tier routes occluded tokens to Option D fallback (0 3D ghost passes).
	TokenGhost.set_low_tier(true, get_tree())
	TokenGhost.apply_budget(get_tree(), cam, map_root)
	assert_false(TokenGhost.is_active_on(tok_wall), "Low tier suppresses 3D ghost behind wall")
	assert_true(
		TokenGhost.is_fallback(tok_wall.get_instance_id()),
		"Low tier registers occluded wall token for Option D pin+ring fallback"
	)
	assert_true(
		TokenGhost.is_fallback(tok_tree.get_instance_id()),
		"Low tier registers occluded tree token for Option D pin+ring fallback"
	)
	assert_false(
		TokenGhost.is_fallback(tok_open.get_instance_id()),
		"Low tier never adds unoccluded open token to fallback list"
	)


# --- (d) & (e): Low-poly shadow/ghost proxy (<= 3K tris) + merged surfaces (<= 4) ------------


func test_low_poly_proxy_shadows_and_merged_surfaces_preserve_creator_live_meshes() -> void:
	for arch_id in ARCHETYPES:
		var tok := _spawn_mpfb2(arch_id)
		var view := AvatarTokenFactory.mpfb2_view_of(tok)
		var asm: CharacterAssembler = view.assembler

		# (e) <= 4 visible surfaces on baked board token (BaseBody + MergedGarments + MergedHair).
		var vis_meshes := asm.get_all_character_meshes()
		var vis_surfs := 0
		for mi in vis_meshes:
			vis_surfs += mi.mesh.get_surface_count()
			assert_eq(
				mi.cast_shadow,
				GeometryInstance3D.SHADOW_CASTING_SETTING_OFF,
				(
					"%s high-poly %s disables shadow casting (handled by ShadowProxy)"
					% [arch_id, mi.name]
				)
			)
		assert_lte(
			vis_surfs,
			4,
			"%s baked board token has <= 4 visible surfaces (got %d)" % [arch_id, vis_surfs]
		)
		assert_between(
			vis_surfs, 2, 3, "%s merges to 2-3 visible surfaces (got %d)" % [arch_id, vis_surfs]
		)

		# (d) Single low-poly smooth-normal proxy mesh (<= 3K tris, 0 BS, 1 shared Skeleton3D).
		var sp: MeshInstance3D = view.shadow_proxy()
		var gp: MeshInstance3D = view.ghost_proxy()
		assert_not_null(sp, "%s attaches ShadowProxy" % arch_id)
		assert_not_null(gp, "%s attaches GhostProxy" % arch_id)
		assert_same(
			sp.mesh, gp.mesh, "%s ShadowProxy and GhostProxy share 1 ArrayMesh RID" % arch_id
		)
		assert_same(sp.skin, asm.body_mesh.skin, "%s proxy shares canonical body Skin" % arch_id)
		assert_eq(
			sp.cast_shadow,
			GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY,
			"%s ShadowProxy uses SHADOWS_ONLY" % arch_id
		)
		assert_eq(
			gp.cast_shadow,
			GeometryInstance3D.SHADOW_CASTING_SETTING_OFF,
			"%s GhostProxy casts 0 shadows" % arch_id
		)
		assert_eq(sp.mesh.get_surface_count(), 1, "%s proxy is 1 single surface" % arch_id)
		assert_eq(sp.get_blend_shape_count(), 0, "%s proxy has 0 blendshapes" % arch_id)
		var p_tris := _mesh_tris(sp.mesh)
		assert_gte(p_tris, 900, "%s proxy has coherent silhouette (%d tris)" % [arch_id, p_tris])
		assert_lte(
			p_tris, 3000, "%s proxy stays strictly <= 3000 tris (got %d)" % [arch_id, p_tris]
		)

		# Verify strictly 1 Skeleton3D under the entire token (zero duplicate skeletons).
		var skels := tok.find_children("*", "Skeleton3D", true, false)
		assert_eq(skels.size(), 1, "%s keeps strictly 1 Skeleton3D" % arch_id)

	# Verify duplicate tokens share the exact same cached proxy ArrayMesh RID.
	var pal_a := _spawn_mpfb2("paladin", "PalProxyA")
	var pal_b := _spawn_mpfb2("paladin", "PalProxyB")
	assert_same(
		AvatarTokenFactory.mpfb2_view_of(pal_a).shadow_proxy().mesh,
		AvatarTokenFactory.mpfb2_view_of(pal_b).shadow_proxy().mesh,
		"identical recipes share cached proxy ArrayMesh RID"
	)

	# Verify Character Creator keeps unmerged editable per-garment meshes & live morphs untouched.
	var creator_script: Variant = load(CREATOR_PATH)
	var creator: Node = creator_script.open_for_new(_scene)
	var preview_asm: CharacterAssembler = creator.preview.view.assembler
	assert_false(preview_asm.is_surfaces_merged(), "Character Creator stays unmerged")
	assert_gt(
		preview_asm.get_all_character_meshes().size(),
		4,
		"Character Creator retains individual editable garment MeshInstance3D nodes"
	)
	assert_null(preview_asm.shadow_proxy_mesh, "Character Creator casts direct high-poly shadows")
	creator.cancel()


# --- (f): Deterministic tabletop LOD1 (Home Ortho <= 26K tris) vs Close / Eye View LOD0 ------


func test_tabletop_lod1_cuts_home_ortho_tris_while_close_and_eye_view_keep_full_lod0() -> void:
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 13.85
	_scene.add_child(cam)
	cam.look_at_from_position(Vector3(0.0, 12.4, 12.4), Vector3.ZERO)
	cam.make_current()

	var lod_mgr := TokenAnimationLod.for_viewport(get_viewport())
	var tokens: Array[BoardToken] = []
	var lod0_counts: Dictionary = {}
	for arch_id in ARCHETYPES:
		var tok := _spawn_mpfb2(arch_id)
		tokens.append(tok)
		var view := AvatarTokenFactory.mpfb2_view_of(tok)
		var tris0 := 0
		for mi in view.assembler.get_all_character_meshes():
			tris0 += _mesh_tris(mi.mesh)
		lod0_counts[arch_id] = tris0

	await get_tree().process_frame
	# Step TokenAnimationLod at Home Ortho (size = 13.85 >= 10.0) -> queues async LOD1 builds;
	# flush deterministically before verifying reduced LOD1 triangle budgets!
	lod_mgr.step(1.0 / 60.0, cam)
	Mpfb2AssetCache.flush_pending_lods()
	for i in ARCHETYPES.size():
		var arch_id := ARCHETYPES[i]
		var view := AvatarTokenFactory.mpfb2_view_of(tokens[i])
		assert_eq(view.get_tabletop_lod(), 1, "%s switches to LOD1 at Home Ortho 13.85" % arch_id)
		var tris1 := 0
		for mi in view.assembler.get_all_character_meshes():
			tris1 += _mesh_tris(mi.mesh)
		assert_lte(
			tris1,
			26000,
			"%s LOD1 stays <= 26K tris (got %d vs LOD0 %d)" % [arch_id, tris1, lod0_counts[arch_id]]
		)
		assert_lt(
			tris1,
			int(float(lod0_counts[arch_id]) * 0.55),
			"%s LOD1 cuts >= 45%% of triangles" % arch_id
		)
		# Verify BaseBody LOD1 preserves UV2 2D face channel intact.
		var body_mesh: Mesh = view.assembler.body_mesh.mesh
		var body_arr: Array = body_mesh.surface_get_arrays(0)
		var uv2: PackedVector2Array = body_arr[Mesh.ARRAY_TEX_UV2]
		assert_eq(
			uv2.size(),
			(body_arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size(),
			"%s BaseBody LOD1 preserves UV2 2D face atlas coordinates" % arch_id
		)
		(
			gut
			. p(
				(
					"LOD %-16s LOD0=%5d -> LOD1=%5d (-%.1f%%)"
					% [
						arch_id,
						lod0_counts[arch_id],
						tris1,
						100.0 * (1.0 - float(tris1) / float(lod0_counts[arch_id])),
					]
				)
			)
		)

	# Close Ortho (size = 4.5 <= 5.0) restores full LOD0!
	cam.size = 4.5
	lod_mgr.step(1.0 / 60.0, cam)
	for i in ARCHETYPES.size():
		var view := AvatarTokenFactory.mpfb2_view_of(tokens[i])
		assert_eq(view.get_tabletop_lod(), 0, "%s restores LOD0 at Close Ortho 4.5" % ARCHETYPES[i])

	# Return to Home Ortho (LOD1), then switch to Perspective Eye View at 2.5 m -> restores LOD0!
	cam.size = 13.85
	lod_mgr.step(1.0 / 60.0, cam)
	assert_eq(AvatarTokenFactory.mpfb2_view_of(tokens[0]).get_tabletop_lod(), 1)
	cam.projection = Camera3D.PROJECTION_PERSPECTIVE
	cam.fov = 50.0
	cam.look_at_from_position(Vector3(0.0, 1.5, 2.5), Vector3(0.0, 1.1, 0.0))
	lod_mgr.step(1.0 / 60.0, cam)
	assert_eq(
		AvatarTokenFactory.mpfb2_view_of(tokens[0]).get_tabletop_lod(),
		0,
		"Eye View at 2.5 m uses full LOD0"
	)


# --- (g): Tight PainterTree occlusion bounds, Low-tier hover & deep-occlusion gating ----------


func test_painter_tree_tight_occlusion_bounds_ignore_distant_open_clearing_tokens() -> void:
	# Realistic 9.9 m tall painted tree standing 12 m toward the camera from an open clearing:
	# raw AABB is 6.0 x 9.9 x 7.6 m, trunk radius is 0.35 m, crown sits at y = 3.2..9.8 m.
	var tree_pos := Vector3(0.0, 0.0, 12.0)
	var tree_d := {
		"aabb": AABB(Vector3(-3.0, 0.0, -3.8), Vector3(6.0, 9.9, 7.6)),
		"has_crown": true,
		"crown_c": Vector3(0.0, 6.5, 0.0),
		"crown_r": Vector3(3.0, 3.3, 3.8),
		"foot": Vector3(0.0, 0.0, 0.35),
	}
	# Ray from open-clearing avatar (x = 1.6, z = 0) at 21.6 deg pitch passes 1.6 m off trunk axis
	# at y = 5.6 m (under/outside the tight crown edge) or at y = 1.8 m (open air under canopy):
	# old AABB flagged BOTH as occluded; tight trunk cylinder + crown ellipsoid rejects them!
	var under_canopy_from := Vector3(1.6, 2.2, 22.0)
	var under_canopy_to := Vector3(1.6, 1.0, 0.0)
	assert_false(
		PainterTreeRows.occluder_hit_tree(
			tree_d, tree_pos, false, under_canopy_from, under_canopy_to
		),
		"ray through open air below canopy 1.6 m off trunk is never a false tree hit"
	)
	var corner_from := Vector3(2.7, 9.5, 22.0)
	var corner_to := Vector3(2.7, 9.5, 0.0)
	assert_false(
		PainterTreeRows.occluder_hit_tree(tree_d, tree_pos, false, corner_from, corner_to),
		"ray clipping empty upper AABB corner outside tight crown ellipsoid is rejected"
	)
	# Genuine hits: directly through the trunk cylinder AND directly through the crown center!
	assert_true(
		PainterTreeRows.occluder_hit_tree(
			tree_d, tree_pos, false, Vector3(0.1, 1.8, 22.0), Vector3(0.1, 1.2, 0.0)
		),
		"ray through trunk cylinder hits cleanly"
	)
	assert_true(
		PainterTreeRows.occluder_hit_tree(
			tree_d, tree_pos, false, Vector3(0.0, 8.0, 22.0), Vector3(0.0, 5.0, 0.0)
		),
		"ray through tight crown ellipsoid core hits cleanly"
	)
	# S1 adaptive cell size (20 m) + yaw/scale archetype basis in occluder_hit_store:
	var key := Vector3i(1, 0, 1)
	var scaled_basis := Basis(Vector3.UP, PI * 0.5).scaled(Vector3(1.15, 1.15, 1.15))
	var cell_pos := Vector3(28.0, 0.0, 28.0)
	var cell_coord := Vector2i(floori(cell_pos.x / 20.0), floori(cell_pos.z / 20.0))
	var trees := {key: {"row": 0, "d": tree_d, "pos": cell_pos, "basis": scaled_basis}}
	var store := {cell_coord: {"keys": {key: true}, "nodes": []}}
	assert_true(
		PainterTreeRows.occluder_hit_store(
			trees, store, 20.0, 2.5, false, Vector3(28.0, 7.5, 40.0), Vector3(28.0, 6.0, 16.0)
		),
		"occluder_hit_store finds trees indexed at adaptive 20 m cell size with archetype basis"
	)


func test_low_tier_hover_and_partial_occlusion_do_not_emit_option_d_rings() -> void:
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 13.85
	_scene.add_child(cam)
	cam.look_at_from_position(Vector3(0.0, 12.4, 12.4), Vector3.ZERO)
	cam.make_current()

	var map_root := Node3D.new()
	map_root.name = "MapContainer"
	_scene.add_child(map_root)

	var tok_open := _spawn_mpfb2("paladin", "OpenHoverLow")
	tok_open.rigid_body.position = Vector3(-3.0, 0.0, 0.0)

	# Low wall at z = 1.0, y = 0..2.1 m: at 45 deg cam ray, chest (0.85 + 1.0 = 1.85 m) hits,
	# while head (1.40 + 1.0 = 2.40 m) clears the wall -> partial occlusion only (1/2 hits).
	var tok_partial := _spawn_mpfb2("tavern_bard", "PartialWall")
	tok_partial.rigid_body.position = Vector3(0.0, 0.0, 0.0)
	var low_wall := StaticBody3D.new()
	low_wall.collision_layer = 1
	var lw_col := CollisionShape3D.new()
	var lw_box := BoxShape3D.new()
	lw_box.size = Vector3(1.6, 2.1, 0.3)
	lw_col.shape = lw_box
	low_wall.add_child(lw_col)
	low_wall.position = Vector3(0.0, 1.05, 1.0)
	map_root.add_child(low_wall)

	# Tall wall blocking BOTH chest (1.85 m) and head (2.40 m) -> deep occlusion (2/2 hits).
	var tok_deep := _spawn_mpfb2("archmage", "DeepWall")
	tok_deep.rigid_body.position = Vector3(3.0, 0.0, 0.0)
	var tall_wall := StaticBody3D.new()
	tall_wall.collision_layer = 1
	var tw_col := CollisionShape3D.new()
	var tw_box := BoxShape3D.new()
	tw_box.size = Vector3(1.6, 3.6, 0.3)
	tw_col.shape = tw_box
	tall_wall.add_child(tw_col)
	tall_wall.position = Vector3(3.0, 1.8, 1.0)
	map_root.add_child(tall_wall)

	await get_tree().physics_frame

	# On High tier, partial occlusion activates crisp A2 3D ghost cleanly.
	TokenGhost.set_low_tier(false, get_tree())
	TokenGhost.reset_budget_state()
	TokenGhost.apply_budget(get_tree(), cam, map_root)
	assert_true(
		TokenGhost.is_active_on(tok_partial),
		"High tier activates per-pixel A2 3D ghost on partially occluded token"
	)

	# On Low tier, hovering an unoccluded token NEVER emits an Option D ring or 3D ghost,
	# partial occlusion does NOT emit an Option D ring, and deep occlusion DOES emit Option D.
	TokenGhost.set_low_tier(true, get_tree())
	tok_open.add_highlight()
	TokenGhost.reset_budget_state()
	TokenGhost.apply_budget(get_tree(), cam, map_root)
	assert_false(
		TokenGhost.is_active_on(tok_open), "Low tier suppresses 3D ghost even when highlighted"
	)
	assert_false(
		TokenGhost.is_fallback(tok_open.get_instance_id()),
		"hovering unoccluded token on Low tier NEVER emits an Option D ground ring"
	)
	assert_false(
		TokenGhost.is_fallback(tok_partial.get_instance_id()),
		"partial (chest-only) occlusion does NOT emit an Option D fallback ring"
	)
	assert_true(
		TokenGhost.is_fallback(tok_deep.get_instance_id()),
		"deep (chest+head) occlusion emits an Option D fallback ring on Low tier"
	)
	tok_open.remove_highlight()
