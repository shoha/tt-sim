extends GutTest

## Unit & integration tests for Wave 8.1 MPFB2 avatar performance optimizations:
## (a) Board tokens & thumbnails bake static morphs to strictly 0 blendshapes while preserving
##     skinning weights, UV0, UV2, normals, tangents, surface materials, and grounding.
## (b) UV-masked hidden BaseBody triangles are stripped at bake time (>= 20% reduction on
##     clothed Paladin & Archmage) while keeping all boundary triangles intact (zero gaps).
## (c) Identical recipes share baked ArrayMesh RIDs, shared read-only AnimationLibrary clips,
##     cached MorphRigController metadata, and cached cutout masks across tokens.
## (d) Mpfb2CharacterCreator preview keeps live 50-blendshape morphs for instant 7-slider edits.
## (e) Spawning & freeing tokens produces zero orphan nodes and clear_caches() resets cleanly.
## (f) Warm identical spawn stays well under 50 ms (TimingBudget-scaled for CI headroom).
## (g) All 48 MPFB2 textures under res://assets/materials/ ship VRAM-compressed with mipmaps.

const CREATOR_PATH := "res://scenes/ui/mpfb2_character_creator.gd"
const MATERIALS_DIR := "res://assets/materials"
const UNSTRIPPED_BASE_TRIS := 25018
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


func before_each() -> void:
	_old_scene = get_tree().current_scene
	_scene = Node3D.new()
	_scene.name = "Mpfb2PerfBakingTestScene"
	get_tree().root.add_child(_scene)
	get_tree().current_scene = _scene


func after_each() -> void:
	for node in _scene.find_children("ColorRect", "ColorRect", true, false):
		UIManager.unregister_overlay(node as Control)
	get_tree().current_scene = _old_scene
	_scene.free()


func _spawn_token(arch_id: String, label: String = "") -> BoardToken:
	var recipe := CharacterCreatorRecipe.from_archetype(arch_id)
	var tok := AvatarTokenFactory.create(recipe, label if not label.is_empty() else arch_id)
	_scene.add_child(tok)
	return tok


static func _tri_count(mesh: Mesh, surf: int = 0) -> int:
	if mesh == null or surf >= mesh.get_surface_count():
		return 0
	var arrays := mesh.surface_get_arrays(surf)
	if arrays.is_empty():
		return 0
	var idx: Variant = arrays[Mesh.ARRAY_INDEX]
	if idx is PackedInt32Array and not (idx as PackedInt32Array).is_empty():
		return (idx as PackedInt32Array).size() / 3
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	return verts.size() / 3


# --- (a) & (b): 0-blendshape baking + UV-masked hidden BaseBody triangle stripping -----------


func test_board_tokens_bake_to_zero_blendshapes_and_strip_hidden_body_triangles() -> void:
	for arch_id in ARCHETYPES:
		var tok := _spawn_token(arch_id)
		var view := AvatarTokenFactory.mpfb2_view_of(tok)
		assert_not_null(view, "%s has Mpfb2View" % arch_id)
		assert_false(bool(view.get("keep_live_morphs")), "%s board token bakes morphs" % arch_id)
		var asm: CharacterAssembler = view.assembler
		assert_true(asm.is_baked(), "%s assembler reports baked state" % arch_id)

		# Every character MeshInstance3D must carry strictly 0 blendshapes & intact skinning.
		var all_meshes: Array = asm.get_all_character_meshes()
		assert_gt(all_meshes.size(), 1, "%s has body + garment meshes" % arch_id)
		for mi_v in all_meshes:
			var mi := mi_v as MeshInstance3D
			assert_eq(
				mi.get_blend_shape_count(),
				0,
				"%s %s has strictly 0 live blendshapes" % [arch_id, mi.name]
			)
			assert_eq(
				mi.mesh.get_blend_shape_count(),
				0,
				"%s %s ArrayMesh resource has 0 blendshapes" % [arch_id, mi.name]
			)
			assert_not_null(mi.skin, "%s %s preserves Skin resource" % [arch_id, mi.name])
			for s in mi.mesh.get_surface_count():
				var arr := mi.mesh.surface_get_arrays(s)
				assert_gt(
					(arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size(),
					0,
					"%s %s s%d has vertices" % [arch_id, mi.name, s]
				)
				assert_gt(
					(arr[Mesh.ARRAY_BONES] as PackedInt32Array).size(),
					0,
					"%s %s s%d preserves ARRAY_BONES" % [arch_id, mi.name, s]
				)
				assert_gt(
					(arr[Mesh.ARRAY_WEIGHTS] as PackedFloat32Array).size(),
					0,
					"%s %s s%d preserves ARRAY_WEIGHTS" % [arch_id, mi.name, s]
				)
				assert_not_null(
					mi.mesh.surface_get_material(s),
					"%s %s s%d preserves source surface material" % [arch_id, mi.name, s]
				)

		# BaseBody keeps UV0, UV2, normals, tangents AND strips >= 20% hidden triangles.
		var body_mesh: Mesh = asm.body_mesh.mesh
		var body_arr := body_mesh.surface_get_arrays(0)
		var bverts: PackedVector3Array = body_arr[Mesh.ARRAY_VERTEX]
		assert_eq(
			(body_arr[Mesh.ARRAY_NORMAL] as PackedVector3Array).size(),
			bverts.size(),
			"%s BaseBody preserves normals" % arch_id
		)
		assert_eq(
			(body_arr[Mesh.ARRAY_TANGENT] as PackedFloat32Array).size(),
			bverts.size() * 4,
			"%s BaseBody preserves tangents" % arch_id
		)
		assert_eq(
			(body_arr[Mesh.ARRAY_TEX_UV] as PackedVector2Array).size(),
			bverts.size(),
			"%s BaseBody preserves UV0" % arch_id
		)
		assert_eq(
			(body_arr[Mesh.ARRAY_TEX_UV2] as PackedVector2Array).size(),
			bverts.size(),
			"%s BaseBody preserves UV2 front-face channel" % arch_id
		)

		var kept_tris := _tri_count(body_mesh, 0)
		var stripped_pct := 100.0 * (1.0 - float(kept_tris) / float(UNSTRIPPED_BASE_TRIS))
		assert_gte(
			stripped_pct,
			20.0,
			(
				"%s strips >= 20%% hidden BaseBody tris (got %d -> %d, -%.1f%%)"
				% [arch_id, UNSTRIPPED_BASE_TRIS, kept_tris, stripped_pct]
			)
		)
		assert_lt(
			kept_tris,
			UNSTRIPPED_BASE_TRIS - 5000,
			"%s removes > 5000 hidden BaseBody tris" % arch_id
		)

		# Boundary triangles are preserved: verify strip plan retained boundary tris (> 0).
		var combo := asm.mask_compositor.get_mask_combo_key()
		assert_false(combo.is_empty(), "%s has non-empty mask combo key" % arch_id)
		var plan := Mpfb2AssetCache.get_body_strip_plan(
			CharacterAssembler.DEFAULT_BASE_BODY_PATH,
			(
				Mpfb2AssetCache
				. get_base_template(CharacterAssembler.DEFAULT_BASE_BODY_PATH)["meshes"][0]["mesh"]
			),
			combo,
			asm.mask_compositor.composite_image
		)
		assert_gt(
			int(plan.get("boundary_tri_count", 0)),
			100,
			"%s preserves boundary seam triangles without creating gaps" % arch_id
		)
		(
			gut
			. p(
				(
					"Baked %-16s BaseBody tris=%d/%d (-%.1f%%) boundary=%d bs=0"
					% [
						arch_id,
						kept_tris,
						UNSTRIPPED_BASE_TRIS,
						stripped_pct,
						int(plan.get("boundary_tri_count", 0)),
					]
				)
			)
		)


# --- (c): Shared baked ArrayMesh RIDs, AnimationLibraries, masks, and set_recipe() ------------


func test_identical_recipes_share_baked_mesh_rids_anim_libs_and_masks() -> void:
	var tok_a := _spawn_token("paladin", "PaladinA")
	var tok_b := _spawn_token("paladin", "PaladinB")
	var tok_mage := _spawn_token("archmage", "MageA")

	var view_a := AvatarTokenFactory.mpfb2_view_of(tok_a)
	var view_b := AvatarTokenFactory.mpfb2_view_of(tok_b)
	var view_m := AvatarTokenFactory.mpfb2_view_of(tok_mage)
	var asm_a: CharacterAssembler = view_a.assembler
	var asm_b: CharacterAssembler = view_b.assembler
	var asm_m: CharacterAssembler = view_m.assembler

	# Every baked mesh on PaladinA & PaladinB shares the EXACT same ArrayMesh & GPU RID!
	var meshes_a := asm_a.get_all_character_meshes()
	var meshes_b := asm_b.get_all_character_meshes()
	assert_eq(meshes_a.size(), meshes_b.size(), "identical recipes have same mesh count")
	for i in meshes_a.size():
		assert_same(
			meshes_a[i].mesh,
			meshes_b[i].mesh,
			"%s shares exact ArrayMesh Resource across identical tokens" % meshes_a[i].name
		)
		assert_eq(
			meshes_a[i].mesh.get_rid(),
			meshes_b[i].mesh.get_rid(),
			"%s shares exact GPU Mesh RID across identical tokens" % meshes_a[i].name
		)

	# Shared composite cutout mask ImageTexture across identical garment combos.
	assert_same(
		asm_a.mask_compositor.composite_texture,
		asm_b.mask_compositor.composite_texture,
		"identical garment combos share one cached cutout ImageTexture"
	)

	# Shared immutable AnimationLibrary across identical stances, isolated across distinct stances.
	var lib_a := asm_a.animation_player.get_animation_library(&"")
	var lib_b := asm_b.animation_player.get_animation_library(&"")
	var lib_m := asm_m.animation_player.get_animation_library(&"")
	assert_same(lib_a, lib_b, "identical stances share one read-only AnimationLibrary")
	assert_ne(lib_a, lib_m, "Paladin and Archmage stances keep distinct aliased AnimationLibraries")
	assert_same(
		lib_a.get_animation(&"walk"),
		lib_m.get_animation(&"walk"),
		"all stances share the exact same underlying immutable Animation clip resources"
	)
	assert_true(lib_m.has_animation(&"emote01"), "Archmage library aliases cast_spell to emote01")
	assert_false(lib_a.has_animation(&"emote01"), "Paladin library omits emote01")

	# Color-only set_recipe keeps exact same baked ArrayMesh RIDs; archetype change swaps cleanly.
	var orig_body_rid := asm_a.body_mesh.mesh.get_rid()
	var recolored := CharacterCreatorRecipe.from_archetype("paladin")
	recolored["colors"]["primary"] = "#9c4338"
	assert_true(AvatarTokenFactory.set_recipe(tok_a, recolored))
	assert_eq(
		asm_a.body_mesh.mesh.get_rid(),
		orig_body_rid,
		"color-only set_recipe preserves cached baked BaseBody RID without rebaking"
	)

	var dwarf := CharacterCreatorRecipe.from_archetype("stout_dwarf")
	assert_true(AvatarTokenFactory.set_recipe(tok_a, dwarf))
	assert_ne(
		asm_a.body_mesh.mesh.get_rid(),
		orig_body_rid,
		"archetype change swaps to Dwarf baked BaseBody mesh"
	)
	assert_eq(asm_a.body_mesh.get_blend_shape_count(), 0, "swapped mesh remains 0 blendshapes")

	# Undo back to Paladin hits cache and restores exact original RID!
	assert_true(
		AvatarTokenFactory.set_recipe(tok_a, CharacterCreatorRecipe.from_archetype("paladin"))
	)
	assert_eq(
		asm_a.body_mesh.mesh.get_rid(),
		orig_body_rid,
		"undo back to Paladin restores exact cached baked BaseBody RID"
	)


# --- (d): Character Creator preserves live morphs & responsive 7 sliders ----------------------


func test_character_creator_keeps_live_morphs_for_all_seven_sliders() -> void:
	var creator_script: Variant = load(CREATOR_PATH)
	var creator: Node = creator_script.open_for_new(_scene)
	var preview_view: Node3D = creator.preview.view
	assert_not_null(preview_view)
	assert_true(
		bool(preview_view.get("keep_live_morphs")),
		"Character Creator preview keeps keep_live_morphs = true"
	)
	var asm: CharacterAssembler = preview_view.assembler
	assert_false(asm.is_baked(), "Creator assembler stays unbaked for live morphing")
	assert_eq(
		asm.body_mesh.get_blend_shape_count(),
		50,
		"Creator BaseBody retains all 50 live blendshapes"
	)
	assert_eq(
		_tri_count(asm.body_mesh.mesh, 0),
		UNSTRIPPED_BASE_TRIS,
		"Creator BaseBody stays unstripped for instant Wardrobe toggling"
	)

	# Dragging body sliders updates live blendshape values immediately without rebaking.
	var bs_idx := asm.body_mesh.find_blend_shape_by_name("weight_heavy")
	assert_gte(bs_idx, 0, "weight_heavy blendshape exists on live BaseBody")
	creator.set_slider("build", 1.0)
	creator.flush_pending_sliders()
	assert_gt(
		asm.body_mesh.get_blend_shape_value(bs_idx),
		0.5,
		"dragging Build slider updates live blendshape weight directly"
	)
	creator.set_slider("build", -1.0)
	creator.flush_pending_sliders()
	assert_almost_eq(
		asm.body_mesh.get_blend_shape_value(bs_idx),
		0.0,
		0.001,
		"dragging Build slider back clears weight_heavy blendshape smoothly"
	)
	creator.cancel()


# --- (e) & (f): Zero orphan nodes, clear_caches(), and warm spawn latency < 50 ms -------------


func test_spawn_and_free_leaks_zero_orphans_and_warm_spawn_is_under_50ms() -> void:
	# Warm caches with one Paladin spawn + free first.
	var warm_recipe := CharacterCreatorRecipe.from_archetype("paladin")
	var first := AvatarTokenFactory.create(warm_recipe, "WarmupPaladin")
	assert_not_null(first)
	first.free()

	var orphans_before := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	var times_ms := PackedFloat64Array()
	for i in 5:
		var t0 := Time.get_ticks_usec()
		var tok := AvatarTokenFactory.create(warm_recipe, "Paladin_%d" % i)
		var dt_ms := float(Time.get_ticks_usec() - t0) / 1000.0
		assert_not_null(tok)
		times_ms.append(dt_ms)
		tok.free()
	var orphans_after := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	assert_eq(
		orphans_after, orphans_before, "spawning and freeing 5 MPFB2 tokens leaks 0 orphan nodes"
	)

	times_ms.sort()
	var median_ms := times_ms[2]
	var limit_ms := TimingBudget.limit(50.0)
	gut.p(
		(
			"Warm identical Paladin spawn median = %.2f ms (limit %.1f ms, %s)"
			% [median_ms, limit_ms, TimingBudget.describe(50.0)]
		)
	)
	assert_lt(
		median_ms,
		limit_ms,
		"warm Paladin spawn (%.2f ms) stays strictly under %.1f ms" % [median_ms, limit_ms]
	)

	# clear_caches() empties all buckets cleanly and subsequent spawns still succeed.
	Mpfb2AssetCache.clear_caches()
	var cleared_stats := Mpfb2AssetCache.get_cache_stats()
	assert_eq(int(cleared_stats["base_templates"]), 0, "base_templates cleared")
	assert_eq(int(cleared_stats["garment_templates"]), 0, "garment_templates cleared")
	assert_eq(int(cleared_stats["baked_meshes"]), 0, "baked_meshes cleared")
	assert_eq(int(cleared_stats["anim_catalogs"]), 0, "anim_catalogs cleared")

	var after_clear := AvatarTokenFactory.create(
		CharacterCreatorRecipe.from_archetype("archmage"), "PostClearMage"
	)
	assert_not_null(after_clear, "spawning succeeds cleanly after clear_caches()")
	assert_eq(
		AvatarTokenFactory.mpfb2_view_of(after_clear).assembler.body_mesh.get_blend_shape_count(),
		0,
		"post-clear spawn still bakes to 0 blendshapes"
	)
	after_clear.free()


# --- (g): All 52 MPFB2 textures under assets/materials/ are VRAM-compressed with mipmaps ------


func test_all_mpfb2_material_textures_are_vram_compressed_with_mipmaps() -> void:
	var dir := DirAccess.open(MATERIALS_DIR)
	assert_not_null(dir, "assets/materials directory exists")
	var files := dir.get_files()
	files.sort()

	var png_count := 0
	var total_bytes := 0
	for fname in files:
		if not fname.ends_with(".png"):
			continue
		png_count += 1
		var path := MATERIALS_DIR.path_join(fname)
		var tex := ResourceLoader.load(path) as Texture2D
		assert_not_null(tex, "%s loads as Texture2D" % fname)
		if tex == null:
			continue
		var img := tex.get_image()
		assert_not_null(img, "%s has Image data" % fname)
		assert_true(img.is_compressed(), "%s is VRAM compressed (compress/mode=2)" % fname)
		assert_true(img.has_mipmaps(), "%s has mipmaps generated" % fname)
		total_bytes += img.get_data().size()

	var total_mb := float(total_bytes) / 1048576.0
	gut.p(
		"All %d MPFB2 material textures compressed+mipmapped: %.2f MB total" % [png_count, total_mb]
	)
	assert_eq(png_count, 52, "verified all 52 MPFB2 material PNGs (incl. 3 H4 face style pairs)")
	assert_lt(
		total_mb, 44.0, "all 52 compressed textures total < 44 MB (measured 39.75 MB compressed)"
	)


# --- (h): Bounded LRU cap, zero ephemeral garment caching, WeakRef sharing & clear_recipe ----


func test_distinct_100_recipes_enforce_bounded_lru_live_weakref_sharing_and_clear_recipe() -> void:
	# Warm shared templates once, then clear per-recipe caches cleanly.
	for arch_id in ARCHETYPES:
		var w := AvatarTokenFactory.create(CharacterCreatorRecipe.from_archetype(arch_id), "W")
		w.free()
	Mpfb2AssetCache.clear_recipe_caches()

	var spawned: Array[BoardToken] = []
	var first_recipe: Dictionary = {}
	for i in 100:
		var r := CharacterCreatorRecipe.from_archetype(ARCHETYPES[i % ARCHETYPES.size()])
		r["sliders"]["height"] = -0.46 + float(i) * 0.0092
		r["sliders"]["build"] = -0.44 + float((i * 11) % 100) * 0.0088
		if i == 0:
			first_recipe = r.duplicate(true)
		var tok := AvatarTokenFactory.create(r, "Distinct_%d" % i)
		_scene.add_child(tok)
		spawned.append(tok)

	var stats := Mpfb2AssetCache.get_cache_stats()
	var cap := Mpfb2AssetCache.RECIPE_CACHE_MAX_ENTRIES
	assert_lte(
		int(stats["baked_meshes"]),
		cap,
		"baked_meshes stays bounded <= %d after 100 distinct recipes" % cap
	)
	assert_lte(
		int(stats["merged_garments"]),
		cap,
		"merged_garments stays bounded <= %d after 100 distinct recipes" % cap
	)
	assert_lte(
		int(stats["proxy_meshes"]),
		cap,
		"proxy_meshes stays bounded <= %d after 100 distinct recipes" % cap
	)
	assert_lte(
		int(stats["foot_contacts"]),
		cap,
		"foot_contacts stays bounded <= %d after 100 distinct recipes" % cap
	)
	# Verify zero throwaway unmerged garment meshes ("g|...") entered _baked_mesh_cache.
	for k in Mpfb2AssetCache._baked_mesh_cache.keys():
		assert_false(
			String(k).begins_with("g|"),
			"merged board tokens never cache ephemeral unmerged garment mesh: %s" % String(k)
		)

	# Recipe #0 was evicted from the 16-entry strong hot LRU, yet spawned[0] is still alive ->
	# spawning a duplicate of recipe #0 must still share exact ArrayMesh RIDs via WeakRef!
	var dup0 := AvatarTokenFactory.create(first_recipe, "DupDistinct0")
	_scene.add_child(dup0)
	var v0 := AvatarTokenFactory.mpfb2_view_of(spawned[0])
	var vd := AvatarTokenFactory.mpfb2_view_of(dup0)
	assert_same(
		v0.assembler.body_mesh.mesh,
		vd.assembler.body_mesh.mesh,
		"live WeakRef registry preserves BaseBody sharing past LRU cap"
	)
	assert_same(
		v0.assembler._merged_garments_mesh.mesh,
		vd.assembler._merged_garments_mesh.mesh,
		"live WeakRef registry preserves MergedGarments sharing past LRU cap"
	)
	assert_same(
		v0.shadow_proxy().mesh,
		vd.shadow_proxy().mesh,
		"live WeakRef registry preserves ShadowProxy sharing past LRU cap"
	)

	dup0.free()
	for tok in spawned:
		tok.free()
	spawned.clear()

	# clear_recipe_caches() empties all per-recipe buckets while keeping templates & materials warm!
	Mpfb2AssetCache.clear_recipe_caches()
	var after := Mpfb2AssetCache.get_cache_stats()
	assert_eq(int(after["baked_meshes"]), 0, "baked_meshes emptied by clear_recipe_caches")
	assert_eq(int(after["merged_garments"]), 0, "merged_garments emptied by clear_recipe_caches")
	assert_eq(int(after["lod1_meshes"]), 0, "lod1_meshes emptied by clear_recipe_caches")
	assert_eq(int(after["proxy_meshes"]), 0, "proxy_meshes emptied by clear_recipe_caches")
	assert_eq(int(after["foot_contacts"]), 0, "foot_contacts emptied by clear_recipe_caches")
	assert_eq(int(after["base_templates"]), 1, "base_templates stay warm across map unload")
	assert_gt(int(after["garment_templates"]), 0, "garment_templates stay warm across map unload")
	assert_eq(int(after["anim_catalogs"]), 1, "anim_catalogs stay warm across map unload")
	assert_gt(
		int(after["shared_body_materials"]), 0, "shared_body_materials stay warm across map unload"
	)


# --- (i): Distinct unseen recipe warm spawn stays fast (< 180 ms TimingBudget-scaled) ---------


func test_distinct_unseen_recipe_warm_spawn_latency_stays_fast() -> void:
	for arch_id in ARCHETYPES:
		var w := AvatarTokenFactory.create(CharacterCreatorRecipe.from_archetype(arch_id), "W")
		w.free()

	var times_ms := PackedFloat64Array()
	for i in ARCHETYPES.size():
		var r := CharacterCreatorRecipe.from_archetype(ARCHETYPES[i])
		r["sliders"]["height"] = -0.31 + float(i) * 0.13
		r["sliders"]["build"] = 0.28 - float(i) * 0.11
		var t0 := Time.get_ticks_usec()
		var tok := AvatarTokenFactory.create(r, "Unseen_%d" % i)
		times_ms.append(float(Time.get_ticks_usec() - t0) / 1000.0)
		assert_not_null(tok)
		tok.free()

	times_ms.sort()
	var median_ms := times_ms[times_ms.size() / 2]
	var limit_ms := TimingBudget.limit(180.0)
	gut.p(
		(
			"Warm distinct unseen recipe spawn median = %.2f ms (limit %.1f ms, %s)"
			% [median_ms, limit_ms, TimingBudget.describe(180.0)]
		)
	)
	assert_lt(
		median_ms,
		limit_ms,
		"warm distinct unseen spawn (%.2f ms) stays strictly under %.1f ms" % [median_ms, limit_ms]
	)
