extends GutTest

## Unit & integration tests for Ticket 46 / Wave 8.5 MPFB2 performance polish wins:
## 1. Batched ContactShadow MultiMesh: 1 shared draw call across N board tokens, world
##    transforms/elevations/slopes/GM-Hidden/drag/visibility/plinth hiding, 0 stationary CPU
##    work, isolated Character Creator preview disc intact, and 0 orphan leaks.
## 2. Async WorkerThreadPool LOD1: non-blocking main-thread trigger, concurrent recipe
##    deduplication, seamless LOD0 fallback while in-flight, safe mid-flight token free &
##    LOD0 cancel, and clean task drain on clear_recipe_caches().
## 3. Compact Sparse Morph Cache & Board Pack: zero dense `bs_arrays` retained (resident
##    `_cpu_surface_cache` <= 35 MB across all 6 archetypes), < 1e-4 m mathematical vertex
##    parity vs native dense Godot blendshape baking, automatic GLB fallback without dense
##    retention, and live 50-morph Character Creator with all 7 macro sliders intact.

const BATCH_SCRIPT_PATH := "res://scenes/board_token/mpfb2_contact_shadow_batch.gd"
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


func before_each() -> void:
	_old_scene = get_tree().current_scene
	_scene = Node3D.new()
	_scene.name = "Mpfb2PerfPolishTestScene"
	get_tree().root.add_child(_scene)
	get_tree().current_scene = _scene


func after_each() -> void:
	for node in _scene.find_children("ColorRect", "ColorRect", true, false):
		UIManager.unregister_overlay(node as Control)
	Mpfb2AssetCache.set_force_glb_fallback(false)
	Mpfb2AssetCache.flush_pending_lods()
	get_tree().current_scene = _old_scene
	_scene.free()
	var batch_script: Variant = load(BATCH_SCRIPT_PATH)
	if batch_script != null:
		batch_script.call("clear_for_viewport", get_viewport())


func _spawn_token(recipe: Dictionary, label: String) -> BoardToken:
	var tok := AvatarTokenFactory.create(recipe, label)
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


# --- 1. Batched ContactShadow MultiMesh ------------------------------------------------------


func test_contact_shadow_multimesh_batches_board_tokens_tracks_state_and_frees_cleanly() -> void:
	var batch_script: Variant = load(BATCH_SCRIPT_PATH)
	assert_not_null(batch_script)

	# Spawn 8 board tokens with base_style = "none" on varied elevations & states.
	var tokens: Array[BoardToken] = []
	for i in 8:
		var rec := CharacterCreatorRecipe.from_archetype(ARCHETYPES[i % ARCHETYPES.size()])
		rec["base_style"] = "none"
		var tok := _spawn_token(rec, "BatchShadow_%d" % i)
		tok.rigid_body.position = Vector3(float(i) * 1.5, 0.0, 0.0)
		tokens.append(tok)

	# Token 1 sits on an elevated platform at y = +2.5 m.
	tokens[1].rigid_body.position = Vector3(1.5, 2.5, 0.0)
	# Token 2 is GM-Hidden (fade = 0.5 -> shadow opacity = 0.4).
	AvatarTokenFactory.mpfb2_view_of(tokens[2]).set_hidden(true)
	# Token 3 is airborne in drag (hides contact shadow).
	AvatarTokenFactory.mpfb2_view_of(tokens[3]).on_drag_started()
	# Token 4 is completely hidden from a player (rigid_body.visible = false).
	tokens[4].rigid_body.visible = false
	# Token 5 uses a stone plinth (unregisters contact shadow completely).
	var stone_rec := CharacterCreatorRecipe.from_archetype("stout_dwarf")
	stone_rec["base_style"] = "stone"
	assert_true(AvatarTokenFactory.set_recipe(tokens[5], stone_rec))

	# Zero board tokens should allocate per-token ContactShadowBlob MeshInstance3D nodes!
	for i in tokens.size():
		var v := AvatarTokenFactory.mpfb2_view_of(tokens[i])
		assert_null(
			v.get("contact_shadow_blob"),
			"board token %d must not instantiate a per-token ContactShadowBlob MeshInstance3D" % i
		)

	# Exactly ONE viewport-scoped MultiMeshInstance3D batch serves all base_style="none" tokens.
	var batch: MultiMeshInstance3D = batch_script.call("find_for_viewport", get_viewport())
	assert_not_null(batch, "viewport has shared Mpfb2ContactShadowBatch MultiMeshInstance3D")
	assert_true(batch.multimesh.use_colors, "MultiMesh enables per-instance colors for opacity")
	batch.call("flush")
	# Registered: 7 (tokens 0..4, 6, 7; token 5 has stone plinth).
	# Active visible: 5 (tokens 0, 1, 2, 6, 7; token 3 dragging, token 4 invisible).
	assert_eq(int(batch.call("registered_count")), 7, "7 base_style='none' tokens registered")
	assert_eq(
		int(batch.call("active_shadow_count")),
		5,
		"5 visible grounded contact shadows packed into 1 MultiMesh draw call"
	)
	assert_false(AvatarTokenFactory.mpfb2_view_of(tokens[3]).has_contact_shadow())
	assert_false(AvatarTokenFactory.mpfb2_view_of(tokens[5]).has_contact_shadow())

	# Verify elevated platform transform (y = +2.508 m) and GM-Hidden opacity (alpha = 0.4).
	# Read pure CPU flushed arrays so headless dummy renderer (which returns identity on
	# MultiMesh.get_instance_transform) tests the exact transforms & colors written to GPU.
	var xfs: Array = batch.call("last_transforms")
	var cols: PackedColorArray = batch.call("last_colors")
	assert_eq(xfs.size(), 5, "5 flushed shadow transforms")
	assert_eq(cols.size(), 5, "5 flushed shadow colors")
	var saw_elevated := false
	var saw_gm_hidden := false
	var saw_full_opaque := false
	for idx in xfs.size():
		var xf := xfs[idx] as Transform3D
		var col := cols[idx]
		if absf(xf.origin.y - 2.508) < 0.01:
			saw_elevated = true
		if absf(col.a - 0.4) < 0.02:
			saw_gm_hidden = true
		if absf(col.a - 1.0) < 0.02:
			saw_full_opaque = true
	assert_true(saw_elevated, "elevated platform token shadow tracks y = +2.508 m")
	assert_true(saw_gm_hidden, "GM-Hidden token encodes alpha = 0.4 via instance color")
	assert_true(saw_full_opaque, "visible grounded tokens encode alpha = 1.0")

	# Stationary frames execute strictly 0 MultiMesh rebuilds (_process disabled when clean).
	for _s in 3:
		await get_tree().process_frame
	var flushes_settled := int(batch.call("flush_count"))
	assert_false(batch.is_processing(), "stationary batch disables _process()")
	for _f in 10:
		await get_tree().process_frame
	assert_eq(
		int(batch.call("flush_count")),
		flushes_settled,
		"stationary tokens perform 0 MultiMesh updates over 10 frames"
	)

	# Verify sloped terrain normal tilt: tilting ground_modifier's cached_ground_normal marks
	# the batch dirty and aligns the shadow quad's Y axis onto the slope plane.
	var slope_n := Vector3(0.309, 0.951, 0.0).normalized()
	var view0 := AvatarTokenFactory.mpfb2_view_of(tokens[0])
	var gmod0: SkeletonModifier3D = view0.get("ground_modifier")
	gmod0.set("cached_ground_normal", slope_n)
	gmod0.emit_signal(&"ground_normal_changed", slope_n)
	assert_true(bool(batch.call("is_dirty")), "slope normal change marks shadow batch dirty")
	batch.call("flush")
	var saw_tilted := false
	for xf_v in batch.call("last_transforms"):
		var xf := xf_v as Transform3D
		if xf.basis.y.normalized().dot(slope_n) > 0.995:
			saw_tilted = true
	assert_true(saw_tilted, "sloped terrain aligns contact shadow quad normal to slope plane")

	# Ending drag on token 3 restores its shadow cleanly on the next flush!
	AvatarTokenFactory.mpfb2_view_of(tokens[3]).on_drag_ended()
	batch.call("flush")
	assert_eq(int(batch.call("active_shadow_count")), 6, "drag release restores 6th shadow")

	# Character Creator SubViewport keeps its isolated local ContactShadowBlob intact.
	var creator_script: Variant = load(CREATOR_PATH)
	var creator: Node = creator_script.open_for_new(_scene)
	var preview_view: Node3D = creator.preview.view
	assert_not_null(
		preview_view.get("contact_shadow_blob"),
		"Character Creator preview keeps isolated local ContactShadowBlob disc"
	)
	assert_eq(
		int(batch.call("registered_count")),
		7,
		"Character Creator SubViewport never registers into board batch"
	)
	creator.cancel()

	# Freeing all board tokens empties the batch cleanly with 0 orphans!
	for tok in tokens:
		tok.get_parent().remove_child(tok)
		tok.free()
	tokens.clear()
	assert_eq(int(batch.call("registered_count")), 0, "all tokens unregistered on exit")
	assert_eq(int(batch.call("active_shadow_count")), 0, "visible_instance_count reset to 0")
	assert_false(batch.visible, "empty MultiMesh batch hides cleanly")


# --- 2. Async WorkerThreadPool LOD1 ----------------------------------------------------------


func test_async_worker_lod1_is_non_blocking_deduplicates_and_survives_early_free() -> void:
	# Warm templates once, then clear recipe & LOD1 caches so our custom recipe is 100% unseen.
	var warm := AvatarTokenFactory.create(CharacterCreatorRecipe.from_archetype("paladin"), "W")
	warm.free()
	Mpfb2AssetCache.clear_recipe_caches()
	Mpfb2AsyncLod.reset_stats()

	var shared_unseen := CharacterCreatorRecipe.from_archetype("paladin")
	shared_unseen["sliders"]["build"] = 0.41
	shared_unseen["sliders"]["stature"] = -0.27
	shared_unseen["sliders"]["power"] = 0.63

	# Spawn 5 identical unseen custom tokens and trigger LOD1 on all 5 on the same frame.
	var group: Array[BoardToken] = []
	for i in 5:
		group.append(_spawn_token(shared_unseen, "AsyncDup_%d" % i))

	var t0 := Time.get_ticks_usec()
	for tok in group:
		AvatarTokenFactory.mpfb2_view_of(tok).set_tabletop_lod(1)
	var trigger_ms := float(Time.get_ticks_usec() - t0) / 1000.0
	var limit_ms := TimingBudget.limit(20.0)
	gut.p(
		(
			"Async LOD1 main-thread trigger (5 identical unseen Paladins) = %.2f ms (limit %.1f ms)"
			% [trigger_ms, limit_ms]
		)
	)
	assert_lt(
		trigger_ms,
		limit_ms,
		"async LOD1 trigger stays non-blocking (%.2f ms vs 54-62 ms sync)" % trigger_ms
	)

	# Verify concurrent deduplication: only <= 3 unique surface tasks started (NOT 5*3 = 15!).
	var stats := Mpfb2AssetCache.get_async_lod_stats()
	assert_gt(int(stats["started"]), 0, "queued background WorkerThreadPool LOD1 task(s)")
	assert_lte(int(stats["started"]), 3, "5 identical tokens launch at most 3 surface tasks total")
	assert_gte(int(stats["deduped"]), 4, "duplicate waiters deduplicated cleanly onto 1 task")
	assert_eq(
		int(stats["readbacks"]),
		0,
		"async LOD1 uses pre-built CPU arrays with strictly 0 GPU->CPU surface_get_arrays readbacks"
	)

	# While tasks are in flight, tokens seamlessly keep valid LOD0 meshes rendered.
	for tok in group:
		var asm: CharacterAssembler = AvatarTokenFactory.mpfb2_view_of(tok).assembler
		for mi in asm.get_all_character_meshes():
			assert_not_null(mi.mesh, "LOD0 mesh remains valid while LOD1 builds off-thread")

	# Mid-flight edge cases: spawn 3 more unseen distinct recipes, trigger LOD1, immediately
	# free 2 of them mid-flight, and switch the 3rd back to LOD0 before completion!
	var doomed_a_rec := CharacterCreatorRecipe.from_archetype("archmage")
	doomed_a_rec["sliders"]["build"] = -0.33
	var doomed_a := _spawn_token(doomed_a_rec, "DoomedA")
	var doomed_b_rec := CharacterCreatorRecipe.from_archetype("stout_dwarf")
	doomed_b_rec["sliders"]["stature"] = -0.41
	var doomed_b := _spawn_token(doomed_b_rec, "DoomedB")
	var cancel_rec := CharacterCreatorRecipe.from_archetype("tavern_bard")
	cancel_rec["sliders"]["frame"] = 0.22
	var cancel_tok := _spawn_token(cancel_rec, "CancelToLod0")
	var cancel_view := AvatarTokenFactory.mpfb2_view_of(cancel_tok)
	var cancel_lod0_body: Mesh = cancel_view.assembler.body_mesh.mesh

	AvatarTokenFactory.mpfb2_view_of(doomed_a).set_tabletop_lod(1)
	AvatarTokenFactory.mpfb2_view_of(doomed_b).set_tabletop_lod(1)
	cancel_view.set_tabletop_lod(1)

	# Free 2 mid-flight and cancel the 3rd back to LOD0 immediately!
	doomed_a.get_parent().remove_child(doomed_a)
	doomed_a.free()
	doomed_b.get_parent().remove_child(doomed_b)
	doomed_b.free()
	cancel_view.set_tabletop_lod(0)

	# Flush deterministically: zero errors, zero leaks, all 5 surviving tokens swap to LOD1!
	var flushed := Mpfb2AssetCache.flush_pending_lods()
	assert_gt(flushed, 0, "flushed in-flight async LOD1 tasks cleanly")
	assert_eq(int(Mpfb2AssetCache.get_async_lod_stats()["in_flight"]), 0, "0 tasks left in flight")

	var first_lod1_body: Mesh = AvatarTokenFactory.mpfb2_view_of(group[0]).assembler.body_mesh.mesh
	for tok in group:
		var asm: CharacterAssembler = AvatarTokenFactory.mpfb2_view_of(tok).assembler
		assert_same(
			asm.body_mesh.mesh,
			first_lod1_body,
			"all 5 deduplicated waiters share the exact built LOD1 ArrayMesh RID"
		)
		var total_tris := 0
		for mi in asm.get_all_character_meshes():
			total_tris += _mesh_tris(mi.mesh)
		assert_lte(total_tris, 26000, "hot-swapped async LOD1 stays <= 26K tris (%d)" % total_tris)

	assert_same(
		cancel_view.assembler.body_mesh.mesh,
		cancel_lod0_body,
		"token switched back to LOD0 mid-flight keeps LOD0 mesh untouched"
	)

	# clear_recipe_caches() drains in-flight tasks cleanly without warnings.
	var drain_rec := CharacterCreatorRecipe.from_archetype("scifi_scout")
	drain_rec["sliders"]["build"] = 0.37
	var drain_tok := _spawn_token(drain_rec, "DrainTok")
	AvatarTokenFactory.mpfb2_view_of(drain_tok).set_tabletop_lod(1)
	assert_eq(
		int(Mpfb2AssetCache.get_async_lod_stats()["readbacks"]),
		0,
		"subsequent unseen distinct tokens also perform 0 GPU->CPU readbacks"
	)
	Mpfb2AssetCache.clear_recipe_caches()
	assert_eq(
		int(Mpfb2AssetCache.get_async_lod_stats()["in_flight"]),
		0,
		"clear_recipe_caches() drains all in-flight WorkerThreadPool tasks cleanly"
	)

	# Verify fallback to surface_get_arrays(0) still succeeds cleanly when an unregistered
	# ArrayMesh is passed directly without CPU arrays.
	var fallback_box := ArrayMesh.new()
	var sphere := SphereMesh.new()
	sphere.radial_segments = 24
	sphere.rings = 16
	fallback_box.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, sphere.get_mesh_arrays())
	Mpfb2AsyncLod.reset_stats()
	var fb_waiter_out := [null]
	var fb_ready := Mpfb2AsyncLod.request_lod1(
		"lod1|test_fallback_unregistered",
		fallback_box,
		150,
		false,
		func(m: ArrayMesh) -> void: fb_waiter_out[0] = m
	)
	if fb_ready == null:
		Mpfb2AssetCache.flush_pending_lods()
		fb_ready = fb_waiter_out[0] as ArrayMesh
	assert_not_null(fb_ready, "unregistered ArrayMesh falls back cleanly to surface_get_arrays(0)")
	assert_eq(
		int(Mpfb2AssetCache.get_async_lod_stats()["readbacks"]),
		1,
		"fallback path records exactly 1 surface_get_arrays(0) readback"
	)


# --- 3. Compact Sparse Morph Cache, Pack Parity & Live Character Creator ---------------------


func test_sparse_morph_pack_slashes_ram_matches_dense_parity_and_keeps_creator_live() -> void:
	Mpfb2AssetCache.clear_caches()
	assert_true(Mpfb2BoardPack.is_available(), "pre-packed sparse mpfb2_board_pack is available")
	assert_eq(
		(Mpfb2BoardPack._pack_toc.get("entries", {}) as Dictionary).size(),
		140,
		"sparse board pack holds all 140 entries (base_body + 81 garments + 58 props)"
	)

	# Measure cold first Paladin spawn from the pre-packed sparse board pack.
	var t0 := Time.get_ticks_usec()
	var cold_pal := AvatarTokenFactory.create(
		CharacterCreatorRecipe.from_archetype("paladin"), "ColdPackPaladin"
	)
	var cold_ms := float(Time.get_ticks_usec() - t0) / 1000.0
	assert_not_null(cold_pal)
	cold_pal.free()
	var cold_limit := TimingBudget.limit(450.0)
	gut.p(
		(
			"Cold first Paladin spawn (sparse board pack) = %.2f ms (limit %.1f ms)"
			% [cold_ms, cold_limit]
		)
	)
	assert_lt(cold_ms, cold_limit, "cold first Paladin spawn stays fast via board pack")

	# Spawn all 6 archetypes in board mode and verify zero dense `bs_arrays` + zero live GLBs.
	for arch_id in ARCHETYPES:
		var tok := AvatarTokenFactory.create(
			CharacterCreatorRecipe.from_archetype(arch_id), arch_id
		)
		assert_not_null(tok)
		tok.free()

	var stats := Mpfb2AssetCache.get_cache_stats()
	assert_eq(
		int(stats["base_live_templates"]),
		0,
		"board gameplay never loads 50-morph live base_body.glb onto GPU"
	)
	assert_eq(
		int(stats["garment_live_templates"]),
		0,
		"board gameplay never loads 50-morph live garment GLBs onto GPU"
	)
	for entry_v in Mpfb2AssetCache._cpu_surface_cache.values():
		assert_false(
			(entry_v as Dictionary).has("bs_arrays"),
			"_cpu_surface_cache never retains dense 50-BS bs_arrays"
		)

	var cache_mb := float(Mpfb2AssetCache.get_cpu_surface_cache_bytes()) / 1048576.0
	gut.p("Resident _cpu_surface_cache + sparse LRU across all 6 archetypes = %.2f MB" % cache_mb)
	assert_lte(
		cache_mb,
		35.0,
		"resident sparse morph cache (%.2f MB) stays strictly <= 35 MB (was 177.2 MB)" % cache_mb
	)

	# Mathematical parity: verify sparse-baked BaseBody matches native dense Godot blendshape
	# baking within < 1e-4 m across ALL 6 archetypes!
	var live_base_tpl := Mpfb2AssetCache.get_base_template(
		CharacterAssembler.DEFAULT_BASE_BODY_PATH, true
	)
	var live_base_mesh := (live_base_tpl["meshes"][0] as Dictionary)["mesh"] as Mesh
	var max_err := 0.0
	for arch_id in ARCHETYPES:
		var norm := CharacterCreatorRecipe.normalized(
			CharacterCreatorRecipe.from_archetype(arch_id)
		)
		var morphs := CharacterCreatorRecipe.resolve_morphs(norm)
		var dense_am := Mpfb2AssetCache.bake_mesh_ephemeral(live_base_mesh, morphs)
		var dense_v: PackedVector3Array = dense_am.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
		var sparse_arr := Mpfb2AssetCache.bake_surface_arrays_cpu(
			"b|%s|0|0" % CharacterAssembler.DEFAULT_BASE_BODY_PATH, null, 0, morphs
		)
		var sparse_v: PackedVector3Array = sparse_arr[Mesh.ARRAY_VERTEX]
		assert_eq(sparse_v.size(), dense_v.size(), "%s vertex count matches dense bake" % arch_id)
		for k in dense_v.size():
			max_err = maxf(max_err, dense_v[k].distance_to(sparse_v[k]))
	gut.p("Max sparse-vs-dense BaseBody vertex error across all 6 archetypes = %.7f m" % max_err)
	assert_lt(max_err, 1.0e-4, "sparse-baked vertices match dense bake within < 1e-4 m")

	# Verify automatic GLB fallback (when pack unavailable) ALSO retains 0 dense bs_arrays!
	Mpfb2AssetCache.clear_caches()
	Mpfb2AssetCache.set_force_glb_fallback(true)
	var fb_tok := AvatarTokenFactory.create(
		CharacterCreatorRecipe.from_archetype("stout_dwarf"), "FallbackDwarf"
	)
	assert_not_null(fb_tok, "GLB fallback spawns cleanly when pack is bypassed")
	fb_tok.free()
	for entry_v in Mpfb2AssetCache._cpu_surface_cache.values():
		assert_false(
			(entry_v as Dictionary).has("bs_arrays"),
			"GLB fallback never retains dense bs_arrays either"
		)
	var fb_mb := float(Mpfb2AssetCache.get_cpu_surface_cache_bytes()) / 1048576.0
	assert_lte(fb_mb, 35.0, "GLB fallback sparse cache (%.2f MB) stays <= 35 MB" % fb_mb)
	Mpfb2AssetCache.set_force_glb_fallback(false)

	# Opening Character Creator lazily loads live 50-morph meshes & keeps all 7 sliders live!
	Mpfb2AssetCache.clear_caches()
	var creator_script: Variant = load(CREATOR_PATH)
	var creator: Node = creator_script.open_for_new(_scene)
	var preview_asm: CharacterAssembler = creator.preview.view.assembler
	assert_eq(
		preview_asm.body_mesh.get_blend_shape_count(),
		50,
		"Character Creator retains all 50 live blendshapes"
	)
	for slider_def in CharacterCreatorRecipe.SLIDER_DEFS:
		var sid := String(slider_def["id"])
		var hi := float(slider_def["max"])
		creator.set_slider(sid, hi)
	creator.flush_pending_sliders()
	var bs_heavy := preview_asm.body_mesh.find_blend_shape_by_name("weight_heavy")
	assert_gt(
		preview_asm.body_mesh.get_blend_shape_value(bs_heavy),
		0.5,
		"live Character Creator sliders drive blendshape weights directly"
	)
	creator.cancel()


# --- 4. Saturated Sparse LRU Self-Eviction Parity (6 Archetypes + 6 Random Recipes) ----------


func test_sparse_lru_saturation_causes_zero_vertex_corruption_across_12_recipes() -> void:
	Mpfb2AssetCache.clear_caches()
	var rng := RandomNumberGenerator.new()
	rng.seed = 48001

	# Build all 6 built-in archetypes followed by 6 distinct random custom recipes driving
	# all 7 macro sliders (explicitly including stout_dwarf & woodland_ranger!) so
	# _sparse_decoded_lru saturates past its cap and actively evicts earlier entries.
	var recipes: Array[Dictionary] = []
	var labels: Array[String] = []
	for arch_id in ARCHETYPES:
		recipes.append(CharacterCreatorRecipe.from_archetype(arch_id))
		labels.append("arch_%s" % arch_id)
	for arch_id in ARCHETYPES:
		var custom := CharacterCreatorRecipe.from_archetype(arch_id)
		var sliders: Dictionary = (custom["sliders"] as Dictionary).duplicate(true)
		for sdef in CharacterCreatorRecipe.SLIDER_DEFS:
			var sid := String(sdef["id"])
			var lo := float(sdef["min"])
			var hi := float(sdef["max"])
			var v := rng.randf_range(lo, hi)
			if absf(v) < 0.15:
				v = hi * 0.75
			sliders[sid] = v
		custom["sliders"] = sliders
		recipes.append(custom)
		labels.append("rand_%s" % arch_id)

	var snapshots: Array[Dictionary] = []
	for i in recipes.size():
		var tok := AvatarTokenFactory.create(recipes[i], labels[i])
		assert_not_null(tok, "spawned %s cleanly" % labels[i])
		var asm: CharacterAssembler = AvatarTokenFactory.mpfb2_view_of(tok).assembler
		var body_v: PackedVector3Array = asm.body_mesh.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
		var g_mesh := asm._merged_garments_mesh
		var g_v := (
			(g_mesh.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX] as PackedVector3Array)
			if g_mesh != null
			else PackedVector3Array()
		)
		var h_mesh := asm._merged_hair_mesh
		var h_v := (
			(h_mesh.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX] as PackedVector3Array)
			if h_mesh != null
			else PackedVector3Array()
		)
		var norm_rec := CharacterCreatorRecipe.normalized(recipes[i])
		var dense_prop_items := Mpfb2PropAttacher.build_baked_prop_items(
			asm.skeleton,
			norm_rec["props"] as Dictionary,
			CharacterCreatorRecipe.resolve_prop_material_tints(norm_rec),
			norm_rec["sliders"] as Dictionary,
			norm_rec["garments"] as Dictionary
		)
		(
			snapshots
			. append(
				{
					"label": labels[i],
					"body_v": body_v,
					"garments_v": g_v,
					"hair_v": h_v,
					"mask_combo": asm.mask_compositor.get_mask_combo_key(),
					"mask_img": asm.mask_compositor.composite_image,
					"resolved_morphs": asm._baked_resolved_morphs.duplicate(true),
					"tuck_weights": asm._baked_tuck_weights.duplicate(true),
					"garment_specs": asm._baked_garment_specs.duplicate(true),
					"prop_items": dense_prop_items,
					"bone_map": Mpfb2MeshOptimizer.skeleton_bone_map(asm.skeleton),
				}
			)
		)
		tok.free()

	# Confirm LRU genuinely saturated at cap while keeping total sparse cache RAM <= 25 MB.
	var lru_count := int(Mpfb2AssetCache.get_cache_stats()["sparse_decoded_lru"])
	assert_eq(
		lru_count,
		Mpfb2AssetCache.SPARSE_DECODED_LRU_MAX,
		(
			"12-recipe stress sequence saturated _sparse_decoded_lru (%d/%d)"
			% [lru_count, Mpfb2AssetCache.SPARSE_DECODED_LRU_MAX]
		)
	)
	var ram_mb := float(Mpfb2AssetCache.get_cpu_surface_cache_bytes()) / 1048576.0
	gut.p("Saturated 12-recipe _cpu_surface_cache + sparse LRU = %.2f MB (cap 25.0 MB)" % ram_mb)
	assert_lte(ram_mb, 25.0, "saturated sparse cache RAM (%.2f MB) stays <= 25 MB" % ram_mb)

	# Compare EVERY spawned token's BaseBody, MergedGarments & MergedHairCards against
	# independent native dense Godot GLB blendshape ground truth (< 1e-4 m vertex error!).
	var base_path := CharacterAssembler.DEFAULT_BASE_BODY_PATH
	var live_base_tpl := Mpfb2AssetCache.get_base_template(base_path, true)
	var live_base_mesh := (live_base_tpl["meshes"][0] as Dictionary)["mesh"] as Mesh

	var worst_body := 0.0
	var worst_garment := 0.0
	var worst_hair := 0.0
	for snap in snapshots:
		var lbl := String(snap["label"])
		var morphs: Dictionary = snap["resolved_morphs"]
		var tucks: Dictionary = snap["tuck_weights"]

		var dense_body_unstripped := Mpfb2AssetCache.bake_mesh_ephemeral(live_base_mesh, morphs)
		var combo := String(snap["mask_combo"])
		var dense_body := dense_body_unstripped
		if not combo.is_empty():
			var plan := Mpfb2AssetCache.get_body_strip_plan(
				base_path, live_base_mesh, combo, snap["mask_img"] as Image
			)
			if int(plan.get("stripped_tri_count", 0)) > 0:
				dense_body = Mpfb2AssetCache._apply_strip_plan(dense_body_unstripped, plan)
		var ref_body_v: PackedVector3Array = dense_body.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
		var got_body_v: PackedVector3Array = snap["body_v"]
		assert_eq(got_body_v.size(), ref_body_v.size(), "%s BaseBody vert count matches" % lbl)
		var b_err := _max_vert_diff(got_body_v, ref_body_v)
		worst_body = maxf(worst_body, b_err)
		assert_lt(b_err, 1.0e-4, "%s BaseBody max vertex error %.7f m < 1e-4 m" % [lbl, b_err])

		var dense_items: Array[Dictionary] = []
		for spec_v in snap["garment_specs"] as Array:
			var spec := spec_v as Dictionary
			var gp := String(spec["glb_path"])
			var live_gtpl := Mpfb2AssetCache.get_garment_template(gp, true)
			var tpl_entries: Array = live_gtpl["meshes"]
			var baked_meshes: Array[Mesh] = []
			for ei in tpl_entries.size():
				var sm := (tpl_entries[ei] as Dictionary)["mesh"] as Mesh
				baked_meshes.append(Mpfb2AssetCache.bake_mesh_ephemeral(sm, morphs, tucks))
			(
				dense_items
				. append(
					{
						"id": spec["id"],
						"slot": spec["slot"],
						"glb_path": gp,
						"manifest": spec["manifest"],
						"baked_meshes": baked_meshes,
						"tpl_entries": tpl_entries,
						"mat_tints": spec["mat_tints"],
						"garment_tint": spec["garment_tint"],
					}
				)
			)
		var dense_merged := Mpfb2MeshOptimizer.merge_baked_garments(
			dense_items, snap["bone_map"] as Dictionary, snap["prop_items"] as Array[Dictionary]
		)
		var ref_g := dense_merged.get("garments_mesh") as ArrayMesh
		if ref_g != null:
			var ref_gv: PackedVector3Array = ref_g.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
			var got_gv: PackedVector3Array = snap["garments_v"]
			assert_eq(got_gv.size(), ref_gv.size(), "%s MergedGarments vert count matches" % lbl)
			var g_err := _max_vert_diff(got_gv, ref_gv)
			worst_garment = maxf(worst_garment, g_err)
			assert_lt(
				g_err, 1.0e-4, "%s MergedGarments max vertex error %.7f m < 1e-4 m" % [lbl, g_err]
			)
		var ref_h := dense_merged.get("hair_mesh") as ArrayMesh
		if ref_h != null:
			var ref_hv: PackedVector3Array = ref_h.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
			var got_hv: PackedVector3Array = snap["hair_v"]
			assert_eq(got_hv.size(), ref_hv.size(), "%s MergedHairCards vert count matches" % lbl)
			var h_err := _max_vert_diff(got_hv, ref_hv)
			worst_hair = maxf(worst_hair, h_err)
			assert_lt(
				h_err, 1.0e-4, "%s MergedHairCards max vertex error %.7f m < 1e-4 m" % [lbl, h_err]
			)

	gut.p(
		(
			(
				"12-recipe saturated LRU max vertex error: BaseBody=%.7f m, MergedGarments=%.7f m, "
				+ "MergedHair=%.7f m"
			)
			% [worst_body, worst_garment, worst_hair]
		)
	)
	Mpfb2AssetCache.release_live_creator_templates()


# --- 5. Clamped Silhouette Proxy & Zero Duplicate Fallback Surface Keys ----------------------


func test_clamped_silhouette_proxy_preserves_robe_tris_and_has_zero_duplicate_surface_keys(
) -> void:
	# Equip 4 silhouette garments so alphabetical slot order (head, outer, shoulders, torso)
	# clamps robe_archmage's target_tris (440 -> 368).
	var rec4 := CharacterCreatorRecipe.from_archetype("archmage")
	rec4["props"] = {}
	rec4["garments"]["head"] = "hat_wizard"
	rec4["garments"]["outer"] = "cloak_traveler"
	rec4["garments"]["shoulders"] = "pauldrons_heroic"
	rec4["garments"]["torso"] = "robe_archmage"

	# Board-pack path: robe_archmage keeps all 342 silhouette tris (2,918 total) & 0 5-part keys.
	Mpfb2AssetCache.clear_caches()
	var pack_tok := AvatarTokenFactory.create(rec4, "FourSilPack")
	var pack_px: Mesh = AvatarTokenFactory.mpfb2_view_of(pack_tok).shadow_proxy().mesh
	var pack_tris := _mesh_tris(pack_px)
	pack_tok.free()
	assert_eq(
		pack_tris,
		2918,
		"board pack preserves all 342 robe_archmage silhouette tris when clamped (2,918 total)"
	)
	for k in Mpfb2AssetCache._cpu_surface_cache.keys():
		assert_eq(
			String(k).split("|").size(),
			4,
			"board pack _cpu_surface_cache key '%s' has canonical 4 parts" % String(k)
		)

	# Tighter synthetic clamp (< 342 tris) also decimates cleanly from 4-part pack surface entry.
	var robe_glb := "res://assets/garments/robe_archmage/robe_archmage.glb"
	var robe_surf_key := "g|%s|0|0" % robe_glb
	var tight_topo := Mpfb2AssetCache.get_or_build_proxy_topology(
		"%s|180" % robe_surf_key, robe_surf_key, null, 0, 180, []
	)
	assert_false(
		tight_topo.is_empty(),
		"tighter synthetic clamp on board pack builds cleanly without live src_mesh"
	)
	assert_false(
		Mpfb2AssetCache._cpu_surface_cache.has("%s|180" % robe_surf_key),
		"tighter clamp never inserts a duplicate 5-part key into _cpu_surface_cache"
	)

	# GLB fallback path: exact same 2,924 tris AND strictly 0 duplicate 5-part surface keys.
	Mpfb2AssetCache.clear_caches()
	Mpfb2AssetCache.set_force_glb_fallback(true)
	var fb_tok := AvatarTokenFactory.create(rec4, "FourSilFallback")
	var fb_px: Mesh = AvatarTokenFactory.mpfb2_view_of(fb_tok).shadow_proxy().mesh
	var fb_tris := _mesh_tris(fb_px)
	fb_tok.free()
	Mpfb2AssetCache.set_force_glb_fallback(false)
	assert_eq(fb_tris, pack_tris, "board pack and GLB fallback produce identical proxy tri count")
	for k in Mpfb2AssetCache._cpu_surface_cache.keys():
		assert_eq(
			String(k).split("|").size(),
			4,
			"GLB fallback _cpu_surface_cache key '%s' has zero 5-part duplicates" % String(k)
		)


# --- 6. Creator-First -> Board-Second Uses Board Pack & Releases Live GLBs -------------------


func test_creator_first_then_board_second_uses_board_pack_and_releases_live_glbs() -> void:
	Mpfb2AssetCache.clear_caches()
	var creator_script: Variant = load(CREATOR_PATH)
	var creator: Node = creator_script.open_for_new(_scene)
	creator.pick_archetype("archmage")
	creator.set_slider("build", 0.45)
	creator.flush_pending_sliders()

	var open_stats := Mpfb2AssetCache.get_cache_stats()
	assert_eq(
		int(open_stats["base_live_templates"]),
		1,
		"Creator loads live 50-BS base_body.glb into _base_live_templates"
	)
	assert_gt(
		int(open_stats["garment_live_templates"]),
		0,
		"Creator loads live 50-BS garments into _garment_live_templates"
	)
	assert_eq(
		int(open_stats["base_templates"]),
		0,
		"Creator never poisons board-pack _base_templates with live GLBs"
	)
	assert_eq(
		int(open_stats["garment_templates"]),
		0,
		"Creator never poisons board-pack _garment_templates with live GLBs"
	)

	# Even while Creator is still open (e.g. create_confirmed / live token edit), board tokens
	# must resolve from Mpfb2BoardPack with 0 GDScript mem_morph_chunk fallback.
	var while_open := AvatarTokenFactory.create(
		CharacterCreatorRecipe.from_archetype("paladin"), "BoardWhileCreatorOpen"
	)
	assert_not_null(while_open)
	while_open.free()

	# Closing Creator immediately releases live GLB template pins (~90 MB not pinned on board).
	creator.cancel()
	var closed_stats := Mpfb2AssetCache.get_cache_stats()
	assert_eq(
		int(closed_stats["base_live_templates"]), 0, "closing Creator releases _base_live_templates"
	)
	assert_eq(
		int(closed_stats["garment_live_templates"]),
		0,
		"closing Creator releases _garment_live_templates"
	)

	# Spawning board tokens AFTER Creator closes must hit Mpfb2BoardPack directly with 0 fallback!
	for arch_id in ["archmage", "woodland_ranger", "stout_dwarf"]:
		var tok := AvatarTokenFactory.create(
			CharacterCreatorRecipe.from_archetype(arch_id), "PostCreator_%s" % arch_id
		)
		assert_not_null(tok)
		tok.free()

	var board_stats := Mpfb2AssetCache.get_cache_stats()
	assert_eq(
		int(board_stats["base_live_templates"]),
		0,
		"board spawns after Creator never reload live base GLBs"
	)
	assert_eq(
		int(board_stats["garment_live_templates"]),
		0,
		"board spawns after Creator never reload live garment GLBs"
	)
	var pack_chunks := 0
	var mem_chunks := 0
	for entry_v in Mpfb2AssetCache._cpu_surface_cache.values():
		var entry := entry_v as Dictionary
		if entry.has("pack_morph_chunk"):
			pack_chunks += 1
		if entry.has("mem_morph_chunk"):
			mem_chunks += 1
	assert_gt(pack_chunks, 0, "board spawns after Creator populate pack_morph_chunk from pack")
	assert_eq(
		mem_chunks,
		0,
		"board spawns after Creator trigger strictly 0 GDScript mem_morph_chunk extractions"
	)


static func _max_vert_diff(a: PackedVector3Array, b: PackedVector3Array) -> float:
	var n := mini(a.size(), b.size())
	var m := 0.0
	for i in n:
		m = maxf(m, a[i].distance_to(b[i]))
	return m
