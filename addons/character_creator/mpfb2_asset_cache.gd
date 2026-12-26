class_name Mpfb2AssetCache
extends RefCounted

## Session-scoped shared runtime cache and static-morph mesh baker for MPFB2 avatars.
##
## Caches immutable parsed GLB templates (base_body + garments), shared AnimationCatalog
## and aliased AnimationLibrary views, MorphRigController JSON metadata, normalized and
## composited UV0 cutout masks, morph-invariant BaseBody hidden-triangle strip plans,
## 0-blendshape baked ArrayMeshes, and extracted rest contact tables.
##
## Stores strictly RefCounted/Resource and plain value data (zero Node instances) so
## spawns and cleanups leak zero orphan nodes. Call clear_caches() in teardown or tests.

const MASK_THRESHOLD_BYTE := 128
## Bounded strong hot LRU caps for per-recipe caches. Live tokens beyond the hot window still
## share exact ArrayMesh RIDs through WeakRef registries, while freed distinct recipes evict
## automatically without leaking VRAM/RAM; clear_recipe_caches() empties both on map unload.
const RECIPE_CACHE_MAX_ENTRIES := 16
const LOD1_CACHE_MAX_ENTRIES := 48
const SPARSE_DECODED_LRU_MAX := 512
const TINT_PARAM_NAMES: Array[StringName] = [&"tint_0", &"tint_1", &"tint_2"]
const TUCK_MORPH_NAMES: PackedStringArray = [
	"tuck_under_armor",
	"tuck_under_skirt",
	"fit_over_armor",
	"fit_over_pauldrons",
]

static var _base_templates: Dictionary = {}  # base_glb_path -> Dictionary (board pack or live)
static var _base_live_templates: Dictionary = {}  # base_glb_path -> Dictionary (live 50-BS GLB)
static var _garment_templates: Dictionary = {}  # glb_path -> Dictionary (board pack or live)
static var _garment_live_templates: Dictionary = {}  # glb_path -> Dictionary (live 50-BS GLB)
static var _cpu_surface_cache: Dictionary = {}  # key -> CPU base arrays + compact sparse index
static var _sparse_decoded_lru: Dictionary = {}  # "key|bname" -> decoded sparse delta (bounded LRU)
static var _force_glb_fallback := false
static var _proxy_topo_cache: Dictionary = {}  # key -> morph-invariant decimated proxy topology
static var _neutral_skin_cache: Dictionary = {}  # key -> Skin
static var _morph_meta_cache: Dictionary = {}  # manifest|deltas -> Dictionary
static var _anim_catalog_cache: Dictionary = {}  # manifest|glb -> AnimationCatalog
static var _anim_lib_cache: Dictionary = {}  # key -> AnimationLibrary
static var _looped_clip_cache: Dictionary = {}  # key -> Animation
static var _single_mask_cache: Dictionary = {}  # path|res -> Image
static var _composite_mask_cache: Dictionary = {}  # res|combo -> Dictionary
static var _body_strip_plan_cache: Dictionary = {}  # glb|combo -> Dictionary
static var _baked_mesh_cache: Dictionary = {}  # bake_key -> ArrayMesh (bounded hot LRU)
static var _live_baked_refs: Dictionary = {}  # bake_key -> WeakRef(ArrayMesh)
static var _foot_contacts_cache: Dictionary = {}  # contact_key -> Dictionary (bounded LRU)
static var _collapse_contacts_cache: Dictionary = {}  # contact_key -> Array[Dictionary] (bounded LRU)
static var _shared_body_materials: Dictionary = {}  # key -> ShaderMaterial
static var _shared_garment_materials: Dictionary = {}  # key -> ShaderMaterial
static var _shared_hair_materials: Dictionary = {}  # key -> ShaderMaterial
static var _shared_merged_garment_mat: ShaderMaterial = null
static var _shared_merged_hair_mat: ShaderMaterial = null
static var _shared_shadow_proxy_mat: StandardMaterial3D = null
static var _merged_garments_cache: Dictionary = {}  # merge_key -> Dictionary (bounded hot LRU)
static var _live_merged_refs: Dictionary = {}  # merge_key -> Dictionary with WeakRef(ArrayMesh)
static var _lod1_mesh_cache: Dictionary = {}  # lod_key -> ArrayMesh (bounded hot LRU)
static var _live_lod1_refs: Dictionary = {}  # lod_key -> WeakRef(ArrayMesh)
static var _proxy_mesh_cache: Dictionary = {}  # proxy_key -> ArrayMesh (bounded hot LRU)
static var _live_proxy_refs: Dictionary = {}  # proxy_key -> WeakRef(ArrayMesh)
static var _live_hood_hair_cache: Dictionary = {}  # "hair_glb|hood_glb" -> Array[Mesh]
static var _live_culled_garment_cache: Dictionary = {}  # "glb|rb_sig" -> Array[Mesh]
static var _live_sole_matched_cache: Dictionary = {}  # "glb|drop_tenths_mm" -> Array[Mesh]
static var _live_seated_garment_cache: Dictionary = {}  # bounded LRU -> Array[Mesh]

static var _stats_baked_hits: int = 0
static var _stats_baked_misses: int = 0
static var _stats_contacts_hits: int = 0
static var _stats_contacts_misses: int = 0


## Releases per-recipe baked, merged, LOD1, proxy, and contact caches on map unload while keeping
## GLB templates, AnimationCatalog/AnimationLibrary, masks, strip plans, and shared immutable
## ShaderMaterials warm for instant map reloads.
static func clear_recipe_caches() -> void:
	Mpfb2AsyncLod.cancel_and_drain()
	_baked_mesh_cache.clear()
	_live_baked_refs.clear()
	_merged_garments_cache.clear()
	_live_merged_refs.clear()
	_lod1_mesh_cache.clear()
	_live_lod1_refs.clear()
	_proxy_mesh_cache.clear()
	_live_proxy_refs.clear()
	_foot_contacts_cache.clear()
	_collapse_contacts_cache.clear()


## Releases live 50-blendshape GLB templates loaded for Character Creator editing so ~90 MB
## of live GLBs are not pinned during board play. Board-pack templates stay warm.
static func release_live_creator_templates() -> void:
	_base_live_templates.clear()
	_garment_live_templates.clear()
	_live_hood_hair_cache.clear()
	_live_culled_garment_cache.clear()
	_live_sole_matched_cache.clear()
	_live_seated_garment_cache.clear()


## Releases all cached templates, baked meshes, masks, libraries, materials, and contact tables.
static func clear_caches() -> void:
	clear_recipe_caches()
	_base_templates.clear()
	_base_live_templates.clear()
	_garment_templates.clear()
	_garment_live_templates.clear()
	_live_hood_hair_cache.clear()
	_live_culled_garment_cache.clear()
	_live_sole_matched_cache.clear()
	_live_seated_garment_cache.clear()
	_cpu_surface_cache.clear()
	_sparse_decoded_lru.clear()
	_proxy_topo_cache.clear()
	_neutral_skin_cache.clear()
	_morph_meta_cache.clear()
	_anim_catalog_cache.clear()
	_anim_lib_cache.clear()
	_looped_clip_cache.clear()
	_single_mask_cache.clear()
	_composite_mask_cache.clear()
	_body_strip_plan_cache.clear()
	_shared_body_materials.clear()
	_shared_garment_materials.clear()
	_shared_hair_materials.clear()
	_shared_merged_garment_mat = null
	_shared_merged_hair_mat = null
	_shared_shadow_proxy_mat = null
	Mpfb2BoardPack.clear_caches()
	MaterialLibrary.clear_caches()
	Mpfb2PropAttacher.clear_caches()
	if ResourceLoader.has_cached("res://scenes/board_token/mpfb2_token_view.gd"):
		load("res://scenes/board_token/mpfb2_token_view.gd").call("clear_static_caches")
	_stats_baked_hits = 0
	_stats_baked_misses = 0
	_stats_contacts_hits = 0
	_stats_contacts_misses = 0
	Mpfb2AsyncLod.reset_stats()


## Returns diagnostic entry counts and hit/miss counters for tests and profiling.
static func get_cache_stats() -> Dictionary:
	return {
		"base_templates": _base_templates.size(),
		"base_live_templates": _base_live_templates.size(),
		"garment_templates": _garment_templates.size(),
		"garment_live_templates": _garment_live_templates.size(),
		"cpu_surfaces": _cpu_surface_cache.size(),
		"sparse_decoded_lru": _sparse_decoded_lru.size(),
		"morph_meta": _morph_meta_cache.size(),
		"anim_catalogs": _anim_catalog_cache.size(),
		"anim_libraries": _anim_lib_cache.size(),
		"single_masks": _single_mask_cache.size(),
		"composite_masks": _composite_mask_cache.size(),
		"body_strip_plans": _body_strip_plan_cache.size(),
		"baked_meshes": _baked_mesh_cache.size(),
		"foot_contacts": _foot_contacts_cache.size(),
		"collapse_contacts": _collapse_contacts_cache.size(),
		"shared_body_materials": _shared_body_materials.size(),
		"shared_garment_materials": _shared_garment_materials.size(),
		"shared_hair_materials": _shared_hair_materials.size(),
		"merged_garments": _merged_garments_cache.size(),
		"lod1_meshes": _lod1_mesh_cache.size(),
		"proxy_meshes": _proxy_mesh_cache.size(),
		"baked_hits": _stats_baked_hits,
		"baked_misses": _stats_baked_misses,
		"contacts_hits": _stats_contacts_hits,
		"contacts_misses": _stats_contacts_misses,
	}


## Returns the per-instance tint shader parameter name (`tint_0`..`tint_2`) for `slot_idx`.
static func tint_param_name(slot_idx: int) -> StringName:
	return TINT_PARAM_NAMES[clampi(slot_idx, 0, TINT_PARAM_NAMES.size() - 1)]


## Returns a shared immutable `body_cutout.gdshader` ShaderMaterial keyed by shading mode,
## cutout state, composite mask texture, and base albedo texture; per-token colors and
## expression state are supplied via MeshInstance3D instance shader parameters.
static func get_shared_body_material(
	shading_mode: String,
	cutout_enabled: bool,
	mask_combo: String,
	cutout_texture: Texture2D,
	base_albedo_tex: Texture2D = null
) -> ShaderMaterial:
	var norm_mode := CharacterRecipe.normalize_shading_mode(shading_mode)
	var cutout_rid := cutout_texture.get_rid().get_id() if cutout_texture != null else 0
	var albedo_rid := base_albedo_tex.get_rid().get_id() if base_albedo_tex != null else 0
	var key := (
		"body|%s|%d|%s|%d|%d"
		% [norm_mode, 1 if cutout_enabled else 0, mask_combo, cutout_rid, albedo_rid]
	)
	if _shared_body_materials.has(key):
		return _shared_body_materials[key] as ShaderMaterial

	var mat := BodyMaskCompositor.build_body_shader_material(
		norm_mode, cutout_enabled, cutout_texture, base_albedo_tex
	)
	mat.set_meta("shared_immutable", true)
	_shared_body_materials[key] = mat
	return mat


## Returns a shared immutable `garment_painted.gdshader` ShaderMaterial keyed by preset,
## material name, tint slot (0..2), hem inertia weight, texture, and shader overrides.
## Per-token surface colors are supplied via `tint_0`..`tint_2` instance shader parameters.
static func get_shared_garment_painted_material(
	preset_id: String,
	material_name: String,
	tint_slot: int,
	inertia_hem_weight: float = 0.0,
	base_albedo_tex: Texture2D = null,
	overrides: Dictionary = {}
) -> ShaderMaterial:
	var slot := clampi(tint_slot, 0, 2)
	var tex_rid := base_albedo_tex.get_rid().get_id() if base_albedo_tex != null else 0
	var ov_sig := ""
	if not overrides.is_empty():
		var keys: Array = overrides.keys()
		keys.sort()
		var parts := PackedStringArray()
		for k in keys:
			parts.append("%s=%s" % [String(k), str(overrides[k])])
		ov_sig = ";".join(parts)
	var key := (
		"gp|%s|%s|%d|%.3f|%d|%s"
		% [preset_id, material_name, slot, inertia_hem_weight, tex_rid, ov_sig]
	)
	if _shared_garment_materials.has(key):
		return _shared_garment_materials[key] as ShaderMaterial

	var smat := MaterialLibrary.create_garment_painted_material(
		preset_id, Color.WHITE, base_albedo_tex, overrides
	)
	if not material_name.is_empty():
		smat.resource_name = material_name
	smat.set_shader_parameter("albedo_color", Color.WHITE)
	smat.set_shader_parameter("tint_slot", slot)
	smat.set_shader_parameter("inertia_hem_weight", inertia_hem_weight)
	smat.set_meta("uses_instance_tint", true)
	smat.set_meta("tint_slot", slot)
	smat.set_meta("shared_immutable", true)
	_shared_garment_materials[key] = smat
	return smat


## Returns a shared immutable `hair_cards.gdshader` ShaderMaterial keyed by material name,
## card kind, and shading flags; per-token hair color is supplied via `tint_0`.
static func get_shared_hair_cards_material(
	material_name: String,
	stylized: bool = true,
	card_kind: String = "hair",
	ttsim_painted: bool = true
) -> ShaderMaterial:
	var key := (
		"hc|%s|%d|%s|%d"
		% [material_name, 1 if stylized else 0, card_kind, 1 if ttsim_painted else 0]
	)
	if _shared_hair_materials.has(key):
		return _shared_hair_materials[key] as ShaderMaterial

	var smat := MaterialLibrary.create_hair_cards_material(
		Color.WHITE, stylized, card_kind, ttsim_painted
	)
	if not material_name.is_empty():
		smat.resource_name = material_name
	smat.set_shader_parameter("hair_color", Color.WHITE)
	smat.set_meta("uses_instance_tint", true)
	smat.set_meta("tint_slot", 0)
	smat.set_meta("shared_immutable", true)
	_shared_hair_materials[key] = smat
	return smat


## Returns the single shared ShaderMaterial for merged opaque board-token garments.
static func get_shared_merged_garment_material() -> ShaderMaterial:
	if _shared_merged_garment_mat == null:
		_shared_merged_garment_mat = MaterialLibrary.create_merged_garment_painted_material()
	return _shared_merged_garment_mat


## Returns the single shared ShaderMaterial for merged board-token hair & beard alpha cards.
static func get_shared_merged_hair_material() -> ShaderMaterial:
	if _shared_merged_hair_mat == null:
		var smat := MaterialLibrary.create_hair_cards_material(Color.WHITE, true, "hair", true)
		smat.resource_name = "MergedHairCards"
		smat.set_shader_parameter("hair_color", Color.WHITE)
		smat.set_shader_parameter("use_vertex_color", true)
		smat.set_meta("uses_instance_tint", true)
		smat.set_meta("tint_slot", 0)
		smat.set_meta("shared_immutable", true)
		_shared_merged_hair_mat = smat
	return _shared_merged_hair_mat


## Returns the single shared opaque StandardMaterial3D for SHADOWS_ONLY proxy casters.
static func get_shared_shadow_proxy_material() -> StandardMaterial3D:
	if _shared_shadow_proxy_mat == null:
		var mat := StandardMaterial3D.new()
		mat.resource_name = "ShadowProxyMat"
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_shared_shadow_proxy_mat = mat
	return _shared_shadow_proxy_mat


## Returns cached merged garment & hair ArrayMeshes for `merge_key`, or `{}` on miss.
static func get_cached_merged_garments(merge_key: String) -> Dictionary:
	if _merged_garments_cache.has(merge_key):
		return _lru_get_value(_merged_garments_cache, merge_key) as Dictionary
	if _live_merged_refs.has(merge_key):
		var rec := _live_merged_refs[merge_key] as Dictionary
		var g_mesh: ArrayMesh = null
		if bool(rec["has_garments"]):
			var g_ref := rec["garments_ref"] as WeakRef
			var g_obj: Variant = g_ref.get_ref() if g_ref != null else null
			if not (g_obj is ArrayMesh):
				_live_merged_refs.erase(merge_key)
				return {}
			g_mesh = g_obj as ArrayMesh
		var h_mesh: ArrayMesh = null
		if bool(rec["has_hair"]):
			var h_ref := rec["hair_ref"] as WeakRef
			var h_obj: Variant = h_ref.get_ref() if h_ref != null else null
			if not (h_obj is ArrayMesh):
				_live_merged_refs.erase(merge_key)
				return {}
			h_mesh = h_obj as ArrayMesh
		var res := {
			"garments_mesh": g_mesh,
			"hair_mesh": h_mesh,
			"garment_slots": rec["garment_slots"],
			"hair_slots": rec["hair_slots"],
			"has_flowing_garments": rec["has_flowing_garments"],
			"tint_colors": rec["tint_colors"],
		}
		_lru_put(_merged_garments_cache, merge_key, res, RECIPE_CACHE_MAX_ENTRIES)
		return res
	return {}


## Returns or builds cached merged garment & hair ArrayMeshes keyed by recipe merge signature.
static func get_or_build_merged_garments(
	merge_key: String,
	garment_items: Array[Dictionary],
	bone_map: Dictionary,
	prop_items: Array[Dictionary] = [],
	skeleton: Skeleton3D = null,
	sliders: Dictionary = {}
) -> Dictionary:
	var cached := get_cached_merged_garments(merge_key)
	if not cached.is_empty():
		return cached
	var res := Mpfb2MeshOptimizer.merge_baked_garments(
		garment_items, bone_map, prop_items, skeleton, sliders
	)
	_store_merged_garments(merge_key, res)
	return res


static func _store_merged_garments(merge_key: String, res: Dictionary) -> void:
	_lru_put(_merged_garments_cache, merge_key, res, RECIPE_CACHE_MAX_ENTRIES)
	var g_mesh := res.get("garments_mesh") as ArrayMesh
	var h_mesh := res.get("hair_mesh") as ArrayMesh
	_live_merged_refs[merge_key] = {
		"has_garments": g_mesh != null,
		"garments_ref": weakref(g_mesh) if g_mesh != null else null,
		"has_hair": h_mesh != null,
		"hair_ref": weakref(h_mesh) if h_mesh != null else null,
		"garment_slots": res.get("garment_slots", []),
		"hair_slots": res.get("hair_slots", []),
		"has_flowing_garments": bool(res.get("has_flowing_garments", false)),
		"tint_colors": res.get("tint_colors", PackedColorArray()),
	}
	if _live_merged_refs.size() > RECIPE_CACHE_MAX_ENTRIES * 4:
		_prune_dead_merged_refs()


## Returns cached tabletop `LOD1` ArrayMesh for `lod_key`, or null on miss.
static func get_cached_lod1_mesh(lod_key: String) -> ArrayMesh:
	return _lru_get_mesh(_lod1_mesh_cache, _live_lod1_refs, lod_key, LOD1_CACHE_MAX_ENTRIES)


## Stores a built tabletop `LOD1` ArrayMesh in the bounded hot LRU + live WeakRef registry.
static func store_cached_lod1_mesh(lod_key: String, lod1: ArrayMesh) -> void:
	_lru_put_mesh(_lod1_mesh_cache, _live_lod1_refs, lod_key, lod1, LOD1_CACHE_MAX_ENTRIES)


## Requests a tabletop `LOD1` mesh asynchronously on `WorkerThreadPool`. Returns immediately
## on cache hit or trivial mesh; returns `null` while building off-thread and invokes `waiter`
## on the main thread when ready.
static func request_lod1_mesh_async(
	lod_key: String,
	src_mesh: ArrayMesh,
	target_tris: int,
	preserve_uv2_face: bool,
	waiter: Callable,
	cpu_arrays: Array = []
) -> ArrayMesh:
	return Mpfb2AsyncLod.request_lod1(
		lod_key, src_mesh, target_tris, preserve_uv2_face, waiter, cpu_arrays
	)


## Waits deterministically for all in-flight async `LOD1` tasks and swaps ready meshes on the
## main thread (used by unit tests & benchmark scripts). Returns flushed task count.
static func flush_pending_lods() -> int:
	return Mpfb2AsyncLod.flush_pending()


## Returns diagnostic counters for async `LOD1` tasks (`in_flight`, `started`, `deduped`,
## `completed`).
static func get_async_lod_stats() -> Dictionary:
	return Mpfb2AsyncLod.get_stats()


## Returns or builds a cached vertex-compacted tabletop `LOD1` ArrayMesh synchronously.
static func get_or_build_lod1_mesh(
	lod_key: String, src_mesh: ArrayMesh, target_tris: int, preserve_uv2_face: bool = false
) -> ArrayMesh:
	if src_mesh == null:
		return null
	var cached := get_cached_lod1_mesh(lod_key)
	if cached != null:
		return cached
	var lod1 := Mpfb2MeshOptimizer.build_lod1_mesh(src_mesh, target_tris, preserve_uv2_face)
	store_cached_lod1_mesh(lod_key, lod1)
	return lod1


## Returns a cached ~1.5K-2.4K-tri shadow/ghost proxy mesh for `proxy_key`, or null on miss.
static func get_cached_shadow_ghost_proxy(proxy_key: String) -> ArrayMesh:
	return _lru_get_mesh(_proxy_mesh_cache, _live_proxy_refs, proxy_key, RECIPE_CACHE_MAX_ENTRIES)


## Returns a cached morph-invariant decimated proxy topology for `topo_key`, or `{}` on miss.
static func get_cached_proxy_topology(topo_key: String) -> Dictionary:
	if _proxy_topo_cache.has(topo_key):
		return _proxy_topo_cache[topo_key] as Dictionary
	return {}


## Returns or builds a morph-invariant decimated proxy topology (`old_verts`, `indices`,
## `bones`, `weights`) cached once per template surface so distinct recipes build proxies in ~2 ms
## without re-running `ImporterMesh.generate_lods()` on 25K+ triangles.
static func get_or_build_proxy_topology(
	topo_key: String,
	surface_key: String,
	src_mesh: Mesh,
	surf_idx: int,
	target_tris: int,
	neutral_bones: Array = []
) -> Dictionary:
	if _proxy_topo_cache.has(topo_key):
		return _proxy_topo_cache[topo_key] as Dictionary
	var skey := surface_key if not surface_key.is_empty() else topo_key
	var cpu := _get_cpu_surface_entry(skey, src_mesh, surf_idx)
	if cpu.is_empty():
		return {}
	var base_arr: Array = cpu["arrays"]
	var topo := Mpfb2MeshOptimizer.build_proxy_topology_from_arrays(
		base_arr, target_tris, neutral_bones
	)
	_proxy_topo_cache[topo_key] = topo
	return topo


## Returns or builds a multi-surface, bone-stratified proxy topology for prosthetic limbs
## (preserving all surfaces: sockets, hooks, hands, blades, ferrules, grips).
static func get_or_build_prosthetic_proxy_topology(
	topo_key: String,
	glb_path: String,
	src_mesh: Mesh,
	surf_count: int,
	skin_binds: Array,
	target_tris: int
) -> Dictionary:
	if _proxy_topo_cache.has(topo_key):
		return _proxy_topo_cache[topo_key] as Dictionary
	var surf_arrs: Array = []
	for s in surf_count:
		var skey := "g|%s|0|%d" % [glb_path, s]
		var cpu := _get_cpu_surface_entry(skey, src_mesh, s)
		if cpu.is_empty():
			return {}
		surf_arrs.append(cpu["arrays"] as Array)
	if surf_arrs.is_empty():
		return {}
	var topo := Mpfb2MeshOptimizer.build_prosthetic_proxy_topology(
		surf_arrs, skin_binds, target_tris
	)
	_proxy_topo_cache[topo_key] = topo
	return topo


## Bakes one surface's blendshape mix purely on CPU using lazily-cached sparse morph deltas
## (0 GPU ArrayMesh allocations, 0 RenderingServer readbacks, exact vertex parity with Godot).
static func bake_surface_arrays_cpu(
	cache_key: String,
	src_mesh: Mesh,
	surf_idx: int,
	morph_weights: Dictionary,
	extra_weights: Dictionary = {}
) -> Array:
	var entry := _get_cpu_surface_entry(cache_key, src_mesh, surf_idx)
	if entry.is_empty():
		return []
	var base_arr: Array = entry["arrays"]
	var bs_names: Dictionary = entry["bs_names"]
	if bs_names.is_empty():
		return base_arr

	# Collect active blendshape weights for this surface (extra_weights overrides morph_weights).
	var active_names: Array[String] = []
	var active_weights := PackedFloat32Array()
	for bname_v in bs_names.keys():
		var bname := String(bname_v)
		var w := 0.0
		if extra_weights.has(bname):
			w = float(extra_weights[bname])
		elif morph_weights.has(bname):
			w = float(morph_weights[bname])
		if absf(w) > 0.0005:
			active_names.append(bname)
			active_weights.append(w)
	if active_names.is_empty():
		return base_arr

	var base_v: PackedVector3Array = base_arr[Mesh.ARRAY_VERTEX]
	var out_v := base_v.duplicate()
	var base_n_v: Variant = base_arr[Mesh.ARRAY_NORMAL]
	var has_n := (
		base_n_v is PackedVector3Array and (base_n_v as PackedVector3Array).size() == base_v.size()
	)
	var out_n: PackedVector3Array = (
		(base_n_v as PackedVector3Array).duplicate() if has_n else PackedVector3Array()
	)
	# Resolve and pin already-cached active morphs BEFORE loading misses so LRU eviction
	# can never self-evict active morphs belonging to this bake batch; apply from active_deltas.
	var active_deltas: Dictionary = {}
	var pinned_keys: Dictionary = {}
	var missing_morphs: Array[String] = []
	for bname in active_names:
		var lkey := "%s|%s" % [cache_key, bname]
		pinned_keys[lkey] = true
		if _sparse_decoded_lru.has(lkey):
			active_deltas[bname] = _lru_get_value(_sparse_decoded_lru, lkey) as Dictionary
		else:
			missing_morphs.append(bname)
	if not missing_morphs.is_empty():
		var loaded := _load_missing_surface_morphs(cache_key, entry, missing_morphs, pinned_keys)
		for bname_v in loaded.keys():
			var bname := String(bname_v)
			active_deltas[bname] = loaded[bname]

	var moved_any := false
	for ai in active_names.size():
		var bname := active_names[ai]
		var w := active_weights[ai]
		if not active_deltas.has(bname):
			continue
		var sp := active_deltas[bname] as Dictionary
		var idxs: PackedInt32Array = sp["idx"]
		if not idxs.is_empty():
			moved_any = true
			var dvs: PackedVector3Array = sp["dv"]
			for k in idxs.size():
				out_v[idxs[k]] += dvs[k] * w
		if has_n:
			var nidxs: PackedInt32Array = sp["nidx"]
			if not nidxs.is_empty():
				moved_any = true
				var dns: PackedVector3Array = sp["dn"]
				for k in nidxs.size():
					out_n[nidxs[k]] += dns[k] * w

	if not moved_any:
		return base_arr
	if has_n:
		for vi in out_n.size():
			var n := out_n[vi]
			var l2 := n.length_squared()
			if l2 > 1e-12 and absf(l2 - 1.0) > 1e-4:
				out_n[vi] = n / sqrt(l2)

	var out_arr := base_arr.duplicate()
	out_arr[Mesh.ARRAY_VERTEX] = out_v
	if has_n:
		out_arr[Mesh.ARRAY_NORMAL] = out_n
	return out_arr


static func _get_cpu_surface_entry(cache_key: String, src_mesh: Mesh, surf_idx: int) -> Dictionary:
	if _cpu_surface_cache.has(cache_key):
		return _cpu_surface_cache[cache_key] as Dictionary
	if src_mesh == null or surf_idx >= src_mesh.get_surface_count():
		return {}
	var base_arr := src_mesh.surface_get_arrays(surf_idx)
	if base_arr.is_empty():
		return {}
	var am := src_mesh as ArrayMesh
	var bs_count: int = am.get_blend_shape_count() if am != null else 0
	var bs_names: Dictionary = {}
	for bi in bs_count:
		bs_names[String(am.get_blend_shape_name(bi))] = bi
	# Extract one compact ZSTD-compressed sparse chunk immediately so dense 50-BS arrays
	# are freed on return and never retained in `_cpu_surface_cache` (0 dense BS RAM!).
	var mem_chunk := (
		Mpfb2BoardPack.extract_surface_morphs_zstd(src_mesh, surf_idx, base_arr)
		if bs_count > 0
		else []
	)
	var entry := {
		"arrays": base_arr,
		"bs_names": bs_names,
		"mem_morph_chunk": mem_chunk,
	}
	_cpu_surface_cache[cache_key] = entry
	return entry


static func _load_missing_surface_morphs(
	cache_key: String, entry: Dictionary, missing: Array[String], pinned_keys: Dictionary = {}
) -> Dictionary:
	var surf_dict: Dictionary = {}
	if entry.has("pack_morph_chunk"):
		var spec: Array = entry["pack_morph_chunk"]
		if spec.size() == 3:
			surf_dict = Mpfb2BoardPack.read_surface_morphs(int(spec[0]), int(spec[1]), int(spec[2]))
	elif entry.has("mem_morph_chunk"):
		var pair: Array = entry["mem_morph_chunk"]
		if pair.size() == 2:
			surf_dict = Mpfb2BoardPack.decode_surface_morphs_mem(
				pair[0] as PackedByteArray, int(pair[1])
			)
	var empty_sp := {
		"idx": PackedInt32Array(),
		"dv": PackedVector3Array(),
		"nidx": PackedInt32Array(),
		"dn": PackedVector3Array(),
	}
	var loaded: Dictionary = {}
	for bname in missing:
		var lkey := "%s|%s" % [cache_key, bname]
		var sp: Dictionary = surf_dict.get(bname, empty_sp) as Dictionary
		loaded[bname] = sp
		_lru_put_pinned(_sparse_decoded_lru, lkey, sp, SPARSE_DECODED_LRU_MAX, pinned_keys)
	return loaded


## Returns exact resident byte count of `_cpu_surface_cache` + `_sparse_decoded_lru`
## (for tests & memory audits; verifies zero dense `bs_arrays` remain resident).
static func get_cpu_surface_cache_bytes() -> int:
	var total := 0
	for entry_v in _cpu_surface_cache.values():
		var entry := entry_v as Dictionary
		total += _surface_arrays_byte_size(entry.get("arrays", []) as Array)
		if entry.has("mem_morph_chunk"):
			var pair: Array = entry["mem_morph_chunk"]
			if pair.size() == 2:
				total += (pair[0] as PackedByteArray).size()
	for sp_v in _sparse_decoded_lru.values():
		var sp := sp_v as Dictionary
		total += (sp["idx"] as PackedInt32Array).size() * 4
		total += (sp["dv"] as PackedVector3Array).size() * 12
		total += (sp["nidx"] as PackedInt32Array).size() * 4
		total += (sp["dn"] as PackedVector3Array).size() * 12
	return total


static func _surface_arrays_byte_size(arr: Array) -> int:
	var total := 0
	for elem in arr:
		if elem is PackedVector3Array:
			total += (elem as PackedVector3Array).size() * 12
		elif elem is PackedVector2Array:
			total += (elem as PackedVector2Array).size() * 8
		elif elem is PackedFloat32Array:
			total += (elem as PackedFloat32Array).size() * 4
		elif elem is PackedInt32Array:
			total += (elem as PackedInt32Array).size() * 4
		elif elem is PackedColorArray:
			total += (elem as PackedColorArray).size() * 16
		elif elem is PackedByteArray:
			total += (elem as PackedByteArray).size()
	return total


## Toggles forcing GLB fallback (ignoring `mpfb2_board_pack.mpfb2cache`) for parity tests.
static func set_force_glb_fallback(enabled: bool) -> void:
	_force_glb_fallback = enabled


## Returns or builds a cached ~1.5K-2.4K-tri smooth-normal skinned proxy mesh for shadow + ghost.
## Uses morph-invariant cached proxy topologies and CPU baked vertex arrays (never caches the
## temporary unstripped watertight BaseBody in `_baked_mesh_cache`).
static func get_or_build_shadow_ghost_proxy(
	proxy_key: String,
	base_glb_path: String,
	src_body_mesh: Mesh,
	morph_weights: Dictionary,
	_morph_sig: String,
	garment_items: Array[Dictionary],
	bone_map: Dictionary,
	skeleton: Skeleton3D = null,
	unstripped_body_arrays: Array = [],
	prop_items: Array[Dictionary] = []
) -> ArrayMesh:
	var cached := get_cached_shadow_ghost_proxy(proxy_key)
	if cached != null:
		return cached
	var body_arr := (
		unstripped_body_arrays
		if not unstripped_body_arrays.is_empty()
		else bake_surface_arrays_cpu("b|%s|0|0" % base_glb_path, src_body_mesh, 0, morph_weights)
	)
	var base_tpl := get_base_template(base_glb_path)
	var neutral_bones: Array = base_tpl.get("bones", [])
	var body_key := "b|%s|0|0" % base_glb_path
	var body_topo := get_or_build_proxy_topology(
		body_key,
		body_key,
		src_body_mesh,
		0,
		Mpfb2MeshOptimizer.PROXY_BODY_TARGET_TRIS,
		neutral_bones
	)
	var proxy := Mpfb2MeshOptimizer.build_shadow_ghost_proxy_fast(
		body_arr, body_topo, garment_items, bone_map, prop_items
	)
	_lru_put_mesh(_proxy_mesh_cache, _live_proxy_refs, proxy_key, proxy, RECIPE_CACHE_MAX_ENTRIES)
	return proxy


## Loads and caches the parsed base character structure as pure Resource/value data.
## Board gameplay (`require_live_morphs = false`) reads lazily from `Mpfb2BoardPack`
## (0 GLB parse, 0 GPU 50-morph upload, pre-computed proxy topologies); Character Creator
## (`require_live_morphs = true`) lazily loads the full 50-blendshape GLB on demand.
static func get_base_template(
	base_glb_path: String, require_live_morphs: bool = false
) -> Dictionary:
	if require_live_morphs:
		if _base_live_templates.has(base_glb_path):
			return _base_live_templates[base_glb_path] as Dictionary
		var live_tpl := _load_base_template_from_glb(base_glb_path)
		if not live_tpl.is_empty():
			_base_live_templates[base_glb_path] = live_tpl
		return live_tpl

	if _base_templates.has(base_glb_path):
		return _base_templates[base_glb_path] as Dictionary

	if not _force_glb_fallback and Mpfb2BoardPack.has_entry(base_glb_path):
		var pack_tpl := _load_base_template_from_pack(base_glb_path)
		if not pack_tpl.is_empty():
			_base_templates[base_glb_path] = pack_tpl
			return pack_tpl

	if _base_live_templates.has(base_glb_path):
		_base_templates[base_glb_path] = _base_live_templates[base_glb_path]
		return _base_templates[base_glb_path] as Dictionary

	var fallback_tpl := _load_base_template_from_glb(base_glb_path)
	if not fallback_tpl.is_empty():
		_base_templates[base_glb_path] = fallback_tpl
		_base_live_templates[base_glb_path] = fallback_tpl
	return fallback_tpl


static func _load_base_template_from_pack(base_glb_path: String) -> Dictionary:
	var raw := Mpfb2BoardPack.load_entry(base_glb_path)
	if raw.is_empty() or String(raw.get("kind", "")) != "base":
		return {}

	var proxy_topos: Dictionary = raw.get("proxy_topos", {})
	for tk_v in proxy_topos.keys():
		_proxy_topo_cache[String(tk_v)] = proxy_topos[tk_v] as Dictionary

	var meshes: Array[Dictionary] = []
	var packed_meshes: Array = raw.get("meshes", [])
	for mi_idx in packed_meshes.size():
		var pm := packed_meshes[mi_idx] as Dictionary
		var mats := Mpfb2BoardPack.build_material_stubs(pm.get("materials", []) as Array)
		var surfaces: Array = pm.get("surfaces", [])
		for s in surfaces.size():
			var srec := surfaces[s] as Dictionary
			var skey := "b|%s|%d|%d" % [base_glb_path, mi_idx, s]
			var bs_map: Dictionary = {}
			var bs_list: PackedStringArray = srec.get("bs_names", PackedStringArray())
			for bi in bs_list.size():
				bs_map[bs_list[bi]] = bi
			_cpu_surface_cache[skey] = {
				"arrays": srec["arrays"] as Array,
				"bs_names": bs_map,
				"pack_morph_chunk": srec.get("morph_chunk", []) as Array,
			}
		var rest_mesh := Mpfb2BoardPack.build_rest_mesh(surfaces, mats)
		var skin := Mpfb2BoardPack.build_skin_from_binds(pm.get("skin_binds", []) as Array)
		(
			meshes
			. append(
				{
					"name": String(pm["name"]),
					"is_body": bool(pm["is_body"]),
					"transform": pm["transform"] as Transform3D,
					"mesh": rest_mesh,
					"skin": skin,
					"materials": mats,
				}
			)
		)

	return {
		"armature_name": String(raw["armature_name"]),
		"armature_transform": raw["armature_transform"] as Transform3D,
		"skeleton_name": String(raw["skeleton_name"]),
		"skeleton_transform": raw["skeleton_transform"] as Transform3D,
		"bones": raw["bones"] as Array,
		"meshes": meshes,
		"has_anim_player": false,
		"anim_player_name": "AnimationPlayer",
		"anim_library": null,
		"is_board_pack": true,
	}


static func _load_base_template_from_glb(base_glb_path: String) -> Dictionary:
	var loaded := CharacterAssembler.load_glb_scene(base_glb_path)
	if loaded == null:
		return {}

	var src_armature := loaded.find_child("Armature", true, false) as Node3D
	if src_armature == null:
		loaded.free()
		return {}

	var src_skel := _find_first_by_class(src_armature, "Skeleton3D") as Skeleton3D
	if src_skel == null:
		loaded.free()
		return {}

	var src_body := src_skel.get_node_or_null("BaseBody") as MeshInstance3D
	if src_body == null:
		src_body = _find_first_by_class(src_skel, "MeshInstance3D") as MeshInstance3D
	if src_body == null or src_body.mesh == null:
		loaded.free()
		return {}

	var bones: Array[Dictionary] = []
	var bone_count := src_skel.get_bone_count()
	bones.resize(bone_count)
	for bi in bone_count:
		bones[bi] = {
			"name": src_skel.get_bone_name(bi),
			"parent": src_skel.get_bone_parent(bi),
			"rest": src_skel.get_bone_rest(bi),
		}

	var meshes: Array[Dictionary] = []
	for child in src_skel.get_children():
		if not (child is MeshInstance3D):
			continue
		var mi := child as MeshInstance3D
		if mi.mesh == null:
			continue
		var mats: Array[Material] = []
		for surf_idx in mi.mesh.get_surface_count():
			mats.append(mi.get_active_material(surf_idx))
		(
			meshes
			. append(
				{
					"name": String(mi.name),
					"is_body": mi == src_body,
					"transform": mi.transform,
					"mesh": mi.mesh,
					"skin": mi.skin.duplicate() as Skin if mi.skin != null else null,
					"materials": mats,
				}
			)
		)

	var src_anim := _find_first_by_class(loaded, "AnimationPlayer") as AnimationPlayer
	var anim_lib: AnimationLibrary = null
	var anim_name := "AnimationPlayer"
	if src_anim != null:
		anim_name = String(src_anim.name)
		if src_anim.has_animation_library(&""):
			anim_lib = src_anim.get_animation_library(&"").duplicate(true) as AnimationLibrary

	var tpl := {
		"armature_name": String(src_armature.name),
		"armature_transform": src_armature.transform,
		"skeleton_name": String(src_skel.name),
		"skeleton_transform": src_skel.transform,
		"bones": bones,
		"meshes": meshes,
		"has_anim_player": src_anim != null,
		"anim_player_name": anim_name,
		"anim_library": anim_lib,
	}
	loaded.free()
	return tpl


## Returns or builds cached live 50-blendshape hood-front clipped hair meshes for Character
## Creator preview (`keep_live_morphs = true`). Preserves all blendshapes on kept front bangs
## and cheek locks so live slider drags stay 100% locked inside the hood with 0 poke-through.
static func get_or_build_live_hood_clipped_hair_meshes(
	hair_glb_path: String, hood_glb_path: String = ""
) -> Array[Mesh]:
	var key := "%s|%s" % [hair_glb_path, hood_glb_path]
	if _live_hood_hair_cache.has(key):
		return (_live_hood_hair_cache[key] as Array[Mesh]).duplicate()

	var hair_tpl := get_garment_template(hair_glb_path, true)
	if hair_tpl.is_empty():
		return []
	var hood_frame: Dictionary = Mpfb2HoodHairClipper.DEFAULT_FRAME.duplicate()
	if not hood_glb_path.is_empty():
		var hood_tpl := get_garment_template(hood_glb_path, true)
		if not hood_tpl.is_empty():
			hood_frame = Mpfb2HoodHairClipper.compute_hood_frame_from_template(hood_tpl)
	# Extra 7 mm brow-dome clearance on neutral Basis-space live preview so live head_large/stout
	# slider morphs never kiss the front hood brow leather trim.
	hood_frame["extra_ceil_margin"] = 0.007

	var clipped: Array[Mesh] = []
	for entry_v in hair_tpl["meshes"]:
		var entry := entry_v as Dictionary
		var src_mesh := entry.get("mesh") as Mesh
		if src_mesh != null:
			clipped.append(Mpfb2HoodHairClipper.clip_live_mesh(src_mesh, hood_frame))
	_live_hood_hair_cache[key] = clipped
	return clipped.duplicate()


## Returns or builds cached live 50-blendshape garment meshes with replaced-limb triangles
## culled for Character Creator preview (`keep_live_morphs = true`), preserving every morph
## target on kept vertices while leaving the opposite organic limb's clothing 100% intact.
static func get_or_build_live_limb_culled_garment_meshes(
	garment_glb_path: String, replaced_info: Dictionary, skeleton: Skeleton3D
) -> Array[Mesh]:
	var sig := String(replaced_info.get("signature", ""))
	if garment_glb_path.is_empty() or sig.is_empty() or skeleton == null:
		return []
	var key := "%s|%s" % [garment_glb_path, sig]
	if _live_culled_garment_cache.has(key):
		return (_live_culled_garment_cache[key] as Array[Mesh]).duplicate()

	var tpl := get_garment_template(garment_glb_path, true)
	if tpl.is_empty():
		return []
	var bone_map := Mpfb2MeshOptimizer.skeleton_bone_map(skeleton)
	var culled: Array[Mesh] = []
	for entry_v in tpl["meshes"]:
		var entry := entry_v as Dictionary
		var src_mesh := entry.get("mesh") as Mesh
		if src_mesh == null:
			continue
		var skin_binds: Array = entry.get("skin_binds", []) as Array
		culled.append(
			Mpfb2LimbCuller.cull_garment_mesh_for_replaced_bones(
				src_mesh, skin_binds, bone_map, replaced_info
			)
		)
	_live_culled_garment_cache[key] = culled
	return culled.duplicate()


## Returns or builds cached live 50-blendshape unilateral leg prosthetic meshes smoothly extended
## below the knee to match an equipped footwear sole depth in Character Creator preview.
static func get_or_build_live_sole_matched_prosthetic_meshes(
	pros_glb_path: String, drop_y: float
) -> Array[Mesh]:
	if pros_glb_path.is_empty() or drop_y >= -Mpfb2LimbCuller.FOOTWEAR_SOLE_MATCH_MIN_DROP_M:
		return []
	var drop_q := roundi(drop_y * 10000.0)
	var key := "%s|%d" % [pros_glb_path, drop_q]
	if _live_sole_matched_cache.has(key):
		return (_live_sole_matched_cache[key] as Array[Mesh]).duplicate()

	var tpl := get_garment_template(pros_glb_path, true)
	if tpl.is_empty():
		return []
	var extended: Array[Mesh] = []
	for entry_v in tpl["meshes"]:
		var entry := entry_v as Dictionary
		var src_mesh := entry.get("mesh") as Mesh
		if src_mesh == null:
			continue
		extended.append(
			Mpfb2LimbCuller.extend_live_prosthetic_leg_mesh_for_sole_drop(src_mesh, drop_y)
		)
	_live_sole_matched_cache[key] = extended
	return extended.duplicate()


## Returns or builds cached live 50-blendshape garment meshes contained cleanly inside a
## wheelchair's seated envelope (`|seated`), preserving 100% Live == Baked parity with
## `Mpfb2MeshOptimizer.merge_baked_garments()`.
static func get_or_build_live_seated_garment_meshes(
	garment_spec: Dictionary,
	base_meshes: Array[Mesh],
	skeleton: Skeleton3D,
	chair_metrics: Dictionary,
	sliders: Dictionary,
	morph_weights: Dictionary,
	tuck_weights: Dictionary
) -> Array[Mesh]:
	var garment_glb_path := String(garment_spec.get("glb_path", ""))
	var garment_id := String(garment_spec.get("id", ""))
	var slot := String(garment_spec.get("slot", ""))
	var manifest: Dictionary = garment_spec.get("manifest", {}) as Dictionary
	var extra_sig := String(garment_spec.get("extra_sig", ""))
	var mode := Mpfb2SeatedGarmentFitter.classify_garment(garment_id, slot, manifest)
	if mode == Mpfb2SeatedGarmentFitter.MODE_NONE or skeleton == null or chair_metrics.is_empty():
		return base_meshes
	var tpl := get_garment_template(garment_glb_path, true)
	if tpl.is_empty():
		return base_meshes
	var cid := String(chair_metrics.get("chair_id", ""))
	var sw_mm := roundi(float(chair_metrics.get("seat_half_width", 0.221)) * 1000.0)
	var br_mm := roundi(float(chair_metrics.get("backrest_rear_z", -0.201)) * 1000.0)
	var msig := morph_signature(morph_weights)
	var key := "%s|seated|%s|%d|%d|%s|%s" % [garment_glb_path, cid, sw_mm, br_mm, msig, extra_sig]
	if _live_seated_garment_cache.has(key):
		return (_lru_get_value(_live_seated_garment_cache, key) as Array[Mesh]).duplicate()

	var bone_map := Mpfb2MeshOptimizer.skeleton_bone_map(skeleton)
	var ctx := Mpfb2SeatedGarmentFitter.build_seated_context(skeleton, chair_metrics, sliders)
	var flowing_skirt := Mpfb2SeatedGarmentFitter.is_flowing_skirt_garment(garment_id, manifest)
	var entries: Array = tpl["meshes"] as Array
	var out: Array[Mesh] = []
	for i in entries.size():
		var entry := entries[i] as Dictionary
		var src_mesh: Mesh = (
			base_meshes[i]
			if (i < base_meshes.size() and base_meshes[i] != null)
			else (entry.get("mesh") as Mesh)
		)
		if src_mesh == null:
			continue
		var skin_binds: Array = entry.get("skin_binds", []) as Array
		out.append(
			Mpfb2SeatedGarmentFitter.build_live_seated_mesh(
				src_mesh,
				skin_binds,
				bone_map,
				ctx,
				mode,
				flowing_skirt,
				morph_weights,
				tuck_weights
			)
		)
	_lru_put(_live_seated_garment_cache, key, out, RECIPE_CACHE_MAX_ENTRIES * 2)
	return out.duplicate()


## Loads and caches a garment's meshes, pre-resolved bone-name skin binds, and materials.
## Board gameplay (`require_live_morphs = false`) reads lazily from `Mpfb2BoardPack` with
## zero GLB parsing and zero GPU 50-morph uploads; Character Creator (`require_live_morphs = true`)
## lazily loads the full 50-blendshape GLB on demand.
static func get_garment_template(glb_path: String, require_live_morphs: bool = false) -> Dictionary:
	if require_live_morphs:
		if _garment_live_templates.has(glb_path):
			return _garment_live_templates[glb_path] as Dictionary
		var live_tpl := _load_garment_template_from_glb(glb_path)
		if not live_tpl.is_empty():
			_garment_live_templates[glb_path] = live_tpl
		return live_tpl

	if _garment_templates.has(glb_path):
		return _garment_templates[glb_path] as Dictionary

	if not _force_glb_fallback and Mpfb2BoardPack.has_entry(glb_path):
		var pack_tpl := _load_garment_template_from_pack(glb_path)
		if not pack_tpl.is_empty():
			_garment_templates[glb_path] = pack_tpl
			return pack_tpl

	if _garment_live_templates.has(glb_path):
		_garment_templates[glb_path] = _garment_live_templates[glb_path]
		return _garment_templates[glb_path] as Dictionary

	var fallback_tpl := _load_garment_template_from_glb(glb_path)
	if not fallback_tpl.is_empty():
		_garment_templates[glb_path] = fallback_tpl
		_garment_live_templates[glb_path] = fallback_tpl
	return fallback_tpl


static func _load_garment_template_from_pack(glb_path: String) -> Dictionary:
	var raw := Mpfb2BoardPack.load_entry(glb_path)
	if raw.is_empty() or String(raw.get("kind", "")) != "garment":
		return {}

	var proxy_topos: Dictionary = raw.get("proxy_topos", {})
	for tk_v in proxy_topos.keys():
		_proxy_topo_cache[String(tk_v)] = proxy_topos[tk_v] as Dictionary

	var mesh_entries: Array[Dictionary] = []
	var packed_meshes: Array = raw.get("meshes", [])
	for mi_idx in packed_meshes.size():
		var pm := packed_meshes[mi_idx] as Dictionary
		var mats := Mpfb2BoardPack.build_material_stubs(pm.get("materials", []) as Array)
		var surfaces: Array = pm.get("surfaces", [])
		for s in surfaces.size():
			var srec := surfaces[s] as Dictionary
			var skey := "g|%s|%d|%d" % [glb_path, mi_idx, s]
			var bs_map: Dictionary = {}
			var bs_list: PackedStringArray = srec.get("bs_names", PackedStringArray())
			for bi in bs_list.size():
				bs_map[bs_list[bi]] = bi
			_cpu_surface_cache[skey] = {
				"arrays": srec["arrays"] as Array,
				"bs_names": bs_map,
				"pack_morph_chunk": srec.get("morph_chunk", []) as Array,
			}
		(
			mesh_entries
			. append(
				{
					"name": String(pm["name"]),
					"mesh": null,
					"surface_count": surfaces.size(),
					"has_skin": bool(pm["has_skin"]),
					"skin_binds": pm.get("skin_binds", []) as Array,
					"materials": mats,
				}
			)
		)
	if mesh_entries.is_empty():
		return {}
	return {"meshes": mesh_entries, "is_board_pack": true}


static func _load_garment_template_from_glb(glb_path: String) -> Dictionary:
	var garment_scene := CharacterAssembler.load_glb_scene(glb_path)
	if garment_scene == null:
		return {}

	var src_skeleton := _find_first_by_class(garment_scene, "Skeleton3D") as Skeleton3D
	var found_meshes: Array[MeshInstance3D] = []
	_collect_meshes(garment_scene, found_meshes)
	if found_meshes.is_empty():
		garment_scene.free()
		return {}

	var mesh_entries: Array[Dictionary] = []
	for mi in found_meshes:
		if mi.mesh == null:
			continue
		var skin_binds: Array[Dictionary] = []
		if mi.skin != null:
			var bind_count := mi.skin.get_bind_count()
			skin_binds.resize(bind_count)
			for i in bind_count:
				var bname := String(mi.skin.get_bind_name(i))
				var src_bi := mi.skin.get_bind_bone(i)
				if bname.is_empty() and src_skeleton != null:
					if src_bi >= 0 and src_bi < src_skeleton.get_bone_count():
						bname = src_skeleton.get_bone_name(src_bi)
				skin_binds[i] = {
					"name": StringName(bname),
					"bone": src_bi,
					"pose": mi.skin.get_bind_pose(i),
				}
		var mats: Array[Material] = []
		for surf_idx in mi.mesh.get_surface_count():
			mats.append(mi.get_active_material(surf_idx))
		(
			mesh_entries
			. append(
				{
					"name": String(mi.name),
					"mesh": mi.mesh,
					"surface_count": mi.mesh.get_surface_count(),
					"has_skin": mi.skin != null,
					"skin_binds": skin_binds,
					"materials": mats,
				}
			)
		)

	garment_scene.free()
	if mesh_entries.is_empty():
		return {}

	return {"meshes": mesh_entries}


## Builds a fresh mutable Skin instance remapped by bone name onto `target_skeleton`.
static func build_remapped_skin(
	skin_binds: Array, target_skeleton: Skeleton3D, cache_key: String = ""
) -> Skin:
	if not cache_key.is_empty() and _neutral_skin_cache.has(cache_key):
		return (_neutral_skin_cache[cache_key] as Skin).duplicate() as Skin

	var remapped := Skin.new()
	for bind_v in skin_binds:
		var bind := bind_v as Dictionary
		var bname := String(bind["name"])
		var src_bi := int(bind["bone"])
		if bname.is_empty() and src_bi >= 0 and src_bi < target_skeleton.get_bone_count():
			bname = target_skeleton.get_bone_name(src_bi)
		var target_bi := target_skeleton.find_bone(bname) if not bname.is_empty() else -1
		if target_bi >= 0:
			var pose := target_skeleton.get_bone_global_rest(target_bi).affine_inverse()
			remapped.add_named_bind(bname, pose)
		else:
			remapped.add_bind(src_bi, bind["pose"] as Transform3D)
			if not bname.is_empty():
				remapped.set_bind_name(remapped.get_bind_count() - 1, StringName(bname))

	if not cache_key.is_empty():
		_neutral_skin_cache[cache_key] = remapped
		return remapped.duplicate() as Skin
	return remapped


## Parses and caches immutable MorphRigController manifest + rig delta lookup tables.
static func get_morph_metadata(morph_manifest_path: String, rig_deltas_path: String) -> Dictionary:
	var key := "%s|%s" % [morph_manifest_path, rig_deltas_path]
	if _morph_meta_cache.has(key):
		return _morph_meta_cache[key] as Dictionary

	var manifest_v: Variant = _read_json(morph_manifest_path)
	if not (manifest_v is Dictionary):
		return {}
	var manifest := manifest_v as Dictionary

	var morph_defs: Dictionary = {}
	for entry_v in manifest.get("morphs", []):
		if entry_v is Dictionary:
			var entry := entry_v as Dictionary
			var mid := str(entry.get("id", ""))
			if not mid.is_empty():
				morph_defs[mid] = entry

	var deltas_v: Variant = _read_json(rig_deltas_path)
	if not (deltas_v is Dictionary):
		return {}
	var rig_deltas := deltas_v as Dictionary

	var rig_morph_deltas: Dictionary = {}
	var raw_morphs: Variant = rig_deltas.get("morphs", {})
	if raw_morphs is Dictionary:
		for mid in (raw_morphs as Dictionary).keys():
			var bone_map_v: Variant = raw_morphs[mid]
			if not (bone_map_v is Dictionary):
				continue
			var parsed_bones: Dictionary = {}
			for bname in (bone_map_v as Dictionary).keys():
				var binfo: Variant = bone_map_v[bname]
				if not (binfo is Dictionary):
					continue
				var bdict := binfo as Dictionary
				var entry_d: Dictionary = {}
				if bdict.has("rest_origin_delta"):
					var arr: Array = bdict["rest_origin_delta"]
					if arr.size() >= 3:
						entry_d["origin"] = Vector3(float(arr[0]), float(arr[1]), float(arr[2]))
				if bdict.has("head_delta"):
					var harr: Array = bdict["head_delta"]
					if harr.size() >= 3:
						entry_d["head"] = Vector3(float(harr[0]), float(harr[1]), float(harr[2]))
				if bdict.has("rest_quat_delta"):
					var qarr: Array = bdict["rest_quat_delta"]
					if qarr.size() >= 4:
						entry_d["quat"] = (
							Quaternion(
								float(qarr[0]), float(qarr[1]), float(qarr[2]), float(qarr[3])
							)
							. normalized()
						)
				if not entry_d.is_empty():
					parsed_bones[str(bname)] = entry_d
			if not parsed_bones.is_empty():
				rig_morph_deltas[str(mid)] = parsed_bones

	var data := {
		"morph_manifest": manifest,
		"rig_deltas": rig_deltas,
		"morph_defs": morph_defs,
		"rig_morph_deltas": rig_morph_deltas,
	}
	_morph_meta_cache[key] = data
	return data


## Loads and caches one shared read-only AnimationCatalog per (manifest, glb) pair.
static func get_animation_catalog(manifest_path: String, glb_path: String) -> AnimationCatalog:
	var key := "%s|%s" % [manifest_path, glb_path]
	if _anim_catalog_cache.has(key):
		return _anim_catalog_cache[key] as AnimationCatalog

	var catalog := AnimationCatalog.new()
	var err := catalog.load_catalog(manifest_path, glb_path)
	if err != OK:
		return null
	_anim_catalog_cache[key] = catalog
	return catalog


## Returns a shared read-only AnimationLibrary referencing immutable shared Animation clips
## with `battlewait01` aliased to `battlewait_clip_id` (LOOP_LINEAR) and optional `emote01`
## aliased to `emote_clip_id` (LOOP_NONE). Zero per-token Animation.duplicate(true) copies.
static func get_aliased_animation_library(
	catalog: AnimationCatalog, battlewait_clip_id: String = "", emote_clip_id: String = ""
) -> AnimationLibrary:
	if catalog == null:
		return null
	var src_lib := catalog.get_animation_library()
	if src_lib == null:
		return null
	if battlewait_clip_id.is_empty() and emote_clip_id.is_empty():
		return src_lib

	var key := (
		"%s|%s|%s|%s" % [catalog.manifest_path, catalog.glb_path, battlewait_clip_id, emote_clip_id]
	)
	if _anim_lib_cache.has(key):
		return _anim_lib_cache[key] as AnimationLibrary

	var aliased := AnimationLibrary.new()
	for anim_name in src_lib.get_animation_list():
		aliased.add_animation(anim_name, src_lib.get_animation(anim_name))

	if not battlewait_clip_id.is_empty():
		var idle_src: Animation = null
		var idle_sn := StringName(battlewait_clip_id)
		if src_lib.has_animation(idle_sn):
			idle_src = src_lib.get_animation(idle_sn)
		elif src_lib.has_animation(&"battlewait01"):
			idle_src = src_lib.get_animation(&"battlewait01")
		if idle_src != null:
			var idle_clip := _ensure_loop_mode(
				idle_src,
				Animation.LOOP_LINEAR,
				"%s|loop|%s" % [catalog.glb_path, battlewait_clip_id]
			)
			if aliased.has_animation(&"battlewait01"):
				aliased.remove_animation(&"battlewait01")
			aliased.add_animation(&"battlewait01", idle_clip)

	if not emote_clip_id.is_empty():
		var emote_sn := StringName(emote_clip_id)
		if src_lib.has_animation(emote_sn):
			var emote_clip := _ensure_loop_mode(
				src_lib.get_animation(emote_sn),
				Animation.LOOP_NONE,
				"%s|once|%s" % [catalog.glb_path, emote_clip_id]
			)
			if aliased.has_animation(&"emote01"):
				aliased.remove_animation(&"emote01")
			aliased.add_animation(&"emote01", emote_clip)

	_anim_lib_cache[key] = aliased
	return aliased


## Loads and normalizes a single garment cutout mask PNG once into FORMAT_L8 at `resolution`.
static func get_mask_image(mask_path: String, resolution: int) -> Image:
	var key := "%s|%d" % [mask_path, resolution]
	if _single_mask_cache.has(key):
		return _single_mask_cache[key] as Image

	var raw := _load_raw_mask(mask_path)
	if raw == null or raw.is_empty():
		return null

	var img := raw.duplicate() as Image
	if img.is_compressed():
		img.decompress()
	if img.get_width() != resolution or img.get_height() != resolution:
		img.resize(resolution, resolution, Image.INTERPOLATE_BILINEAR)
	if img.get_format() != Image.FORMAT_L8:
		img.convert(Image.FORMAT_L8)

	_single_mask_cache[key] = img
	return img


## Returns canonical sorted unique combo key for an array of active mask paths.
static func mask_combo_key(mask_paths: PackedStringArray) -> String:
	if mask_paths.is_empty():
		return ""
	var unique: Dictionary = {}
	for p in mask_paths:
		var s := p.strip_edges()
		if not s.is_empty():
			unique[s] = true
	if unique.is_empty():
		return ""
	var sorted: Array = unique.keys()
	sorted.sort()
	var parts := PackedStringArray()
	for k in sorted:
		parts.append(String(k))
	return "+".join(parts)


## Composites and caches the max/OR cutout mask Image + ImageTexture for `active_mask_paths`.
static func get_composite_mask(active_mask_paths: PackedStringArray, resolution: int) -> Dictionary:
	var combo := mask_combo_key(active_mask_paths)
	var key := "%d|%s" % [resolution, combo]
	if _composite_mask_cache.has(key):
		return _composite_mask_cache[key] as Dictionary

	var pixel_count := resolution * resolution
	var out_bytes := PackedByteArray()
	var seeded := false

	if not combo.is_empty():
		for path in combo.split("+"):
			var mask_img := get_mask_image(path, resolution)
			if mask_img == null:
				continue
			var src_bytes := mask_img.get_data()
			if src_bytes.size() != pixel_count:
				continue
			if not seeded:
				out_bytes = src_bytes.duplicate()
				seeded = true
				continue
			# Skip 8-byte zero runs (85-95% of each mask) in one native decode_s64 check
			# for exact bit-for-bit max compositing ~10x faster than byte-by-byte GDScript.
			var aligned := pixel_count & ~7
			var off := 0
			while off < aligned:
				if src_bytes.decode_s64(off) != 0:
					for j in 8:
						var sv := src_bytes[off + j]
						if sv > out_bytes[off + j]:
							out_bytes[off + j] = sv
				off += 8
			while off < pixel_count:
				var sv := src_bytes[off]
				if sv > out_bytes[off]:
					out_bytes[off] = sv
				off += 1

	if not seeded:
		out_bytes.resize(pixel_count)
		out_bytes.fill(0)

	var img := Image.create_from_data(resolution, resolution, false, Image.FORMAT_L8, out_bytes)
	var tex := ImageTexture.create_from_image(img)
	var entry := {"key": combo, "image": img, "texture": tex}
	_composite_mask_cache[key] = entry
	return entry


## Canonical hashable signature for a resolved morph weight dictionary (ignoring zero weights).
static func morph_signature(morph_weights: Dictionary) -> String:
	var keys: Array = []
	for k in morph_weights.keys():
		if absf(float(morph_weights[k])) > 0.0005:
			keys.append(String(k))
	keys.sort()
	var parts := PackedStringArray()
	for k in keys:
		parts.append("%s=%.4f" % [k, float(morph_weights[k])])
	return ";".join(parts)


## Returns a compact signature of only the tuck blendshapes actually present on `src_mesh`.
static func tuck_signature(src_mesh: Mesh, tuck_weights: Dictionary) -> String:
	if src_mesh == null or src_mesh.get_blend_shape_count() == 0 or tuck_weights.is_empty():
		return ""
	var parts := PackedStringArray()
	for bs_i in src_mesh.get_blend_shape_count():
		var bs_name := String(src_mesh.get_blend_shape_name(bs_i))
		if tuck_weights.has(bs_name):
			var w := float(tuck_weights[bs_name])
			if absf(w) > 0.0005:
				parts.append("%s=%.3f" % [bs_name, w])
	return ";".join(parts)


## Bakes a 0-blendshape ArrayMesh ephemerally without inserting it into `_baked_mesh_cache`.
## Used for intermediate unmerged garment & watertight proxy inputs under `use_merged == true`.
static func bake_mesh_ephemeral(
	src_mesh: Mesh, morph_weights: Dictionary, extra_weights: Dictionary = {}
) -> ArrayMesh:
	return _bake_mesh_zero_bs(src_mesh, morph_weights, extra_weights)


## Returns a cached 0-blendshape baked ArrayMesh for an unmerged garment surface (bounded LRU).
static func get_or_bake_garment_mesh(
	glb_path: String,
	mesh_idx: int,
	src_mesh: Mesh,
	morph_weights: Dictionary,
	morph_sig: String,
	tuck_weights: Dictionary
) -> ArrayMesh:
	var t_sig := tuck_signature(src_mesh, tuck_weights)
	var key := "g|%s|%d|%s|%s" % [glb_path, mesh_idx, morph_sig, t_sig]
	var cached := _lru_get_mesh(_baked_mesh_cache, _live_baked_refs, key, RECIPE_CACHE_MAX_ENTRIES)
	if cached != null:
		_stats_baked_hits += 1
		return cached

	_stats_baked_misses += 1
	var baked := _bake_mesh_zero_bs(src_mesh, morph_weights, tuck_weights)
	_lru_put_mesh(_baked_mesh_cache, _live_baked_refs, key, baked, RECIPE_CACHE_MAX_ENTRIES)
	return baked


## Returns a cached baked BaseBody ArrayMesh, or null on miss.
static func get_cached_body_mesh(
	base_glb_path: String, morph_sig: String, mask_combo: String, strip_hidden: bool = true
) -> ArrayMesh:
	var effective_combo := mask_combo if strip_hidden else ""
	var key := "b|%s|%s|%s" % [base_glb_path, morph_sig, effective_combo]
	var cached := _lru_get_mesh(_baked_mesh_cache, _live_baked_refs, key, RECIPE_CACHE_MAX_ENTRIES)
	if cached != null:
		_stats_baked_hits += 1
	return cached


## Strips hidden triangles directly from CPU-baked BaseBody surface arrays and uploads/caches
## only the final attached stripped ArrayMesh under bounded LRU (0 unstripped GPU uploads).
static func strip_and_cache_body_from_arrays(
	base_glb_path: String,
	src_mesh: Mesh,
	baked_body_arrays: Array,
	morph_sig: String,
	mask_combo: String,
	mask_image: Image,
	strip_hidden: bool = true
) -> ArrayMesh:
	var effective_combo := mask_combo if (strip_hidden and mask_image != null) else ""
	var key := "b|%s|%s|%s" % [base_glb_path, morph_sig, effective_combo]
	_stats_baked_misses += 1
	var final_body: ArrayMesh = null
	if not effective_combo.is_empty():
		var plan := get_body_strip_plan(base_glb_path, src_mesh, effective_combo, mask_image)
		if int(plan.get("stripped_tri_count", 0)) > 0:
			final_body = _apply_strip_plan_arrays(baked_body_arrays, src_mesh, plan)
	if final_body == null:
		final_body = _mesh_from_single_surface_arrays(baked_body_arrays, src_mesh, 0)
	_lru_put_mesh(_baked_mesh_cache, _live_baked_refs, key, final_body, RECIPE_CACHE_MAX_ENTRIES)
	return final_body


## Strips hidden triangles from an already-baked unstripped BaseBody and caches only the final
## attached mesh under bounded LRU (avoids baking BaseBody twice when proxy also needs it).
static func strip_and_cache_body_mesh(
	base_glb_path: String,
	src_mesh: Mesh,
	unstripped_baked: ArrayMesh,
	morph_sig: String,
	mask_combo: String,
	mask_image: Image,
	strip_hidden: bool = true
) -> ArrayMesh:
	var effective_combo := mask_combo if (strip_hidden and mask_image != null) else ""
	var key := "b|%s|%s|%s" % [base_glb_path, morph_sig, effective_combo]
	_stats_baked_misses += 1
	var final_body := unstripped_baked
	if not effective_combo.is_empty():
		var plan := get_body_strip_plan(base_glb_path, src_mesh, effective_combo, mask_image)
		if int(plan.get("stripped_tri_count", 0)) > 0:
			final_body = _apply_strip_plan(unstripped_baked, plan)
	_lru_put_mesh(_baked_mesh_cache, _live_baked_refs, key, final_body, RECIPE_CACHE_MAX_ENTRIES)
	return final_body


## Returns a cached 0-blendshape baked BaseBody ArrayMesh with optional UV-masked hidden
## triangles stripped (discarding only triangles whose 3 vertices + centroid sit inside mask).
static func get_or_bake_body_mesh(
	base_glb_path: String,
	src_mesh: Mesh,
	morph_weights: Dictionary,
	morph_sig: String,
	mask_combo: String,
	mask_image: Image,
	strip_hidden: bool = true
) -> ArrayMesh:
	var effective_combo := mask_combo if (strip_hidden and mask_image != null) else ""
	var key := "b|%s|%s|%s" % [base_glb_path, morph_sig, effective_combo]
	var cached := _lru_get_mesh(_baked_mesh_cache, _live_baked_refs, key, RECIPE_CACHE_MAX_ENTRIES)
	if cached != null:
		_stats_baked_hits += 1
		return cached

	var baked := _bake_mesh_zero_bs(src_mesh, morph_weights, {})
	return strip_and_cache_body_mesh(
		base_glb_path, src_mesh, baked, morph_sig, mask_combo, mask_image, strip_hidden
	)


## Computes and caches the morph-invariant BaseBody hidden-triangle strip & vertex compaction plan.
static func get_body_strip_plan(
	base_glb_path: String, src_mesh: Mesh, mask_combo: String, mask_image: Image
) -> Dictionary:
	var key := "%s|%s" % [base_glb_path, mask_combo]
	if _body_strip_plan_cache.has(key):
		return _body_strip_plan_cache[key] as Dictionary

	var arrays: Array = []
	var cpu_key := "b|%s|0|0" % base_glb_path
	if _cpu_surface_cache.has(cpu_key):
		arrays = (_cpu_surface_cache[cpu_key] as Dictionary).get("arrays", []) as Array
	if arrays.is_empty():
		if src_mesh == null or src_mesh.get_surface_count() == 0 or mask_image == null:
			return {}
		arrays = src_mesh.surface_get_arrays(0)
	if arrays.is_empty() or mask_image == null:
		return {}

	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var uv0: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	if verts.is_empty() or uv0.size() != verts.size() or indices.is_empty():
		return {}

	var w := mask_image.get_width()
	var h := mask_image.get_height()
	var mask_data := mask_image.get_data()
	if mask_data.size() != w * h:
		return {}

	var vert_count := verts.size()
	var vert_masked := PackedByteArray()
	vert_masked.resize(vert_count)
	for vi in vert_count:
		var uv := uv0[vi]
		var px := clampi(int(uv.x * float(w)), 0, w - 1)
		var py := clampi(int(uv.y * float(h)), 0, h - 1)
		vert_masked[vi] = 1 if mask_data[py * w + px] >= MASK_THRESHOLD_BYTE else 0

	var orig_tri_count := indices.size() / 3
	var remap := PackedInt32Array()
	remap.resize(vert_count)
	remap.fill(-1)

	var old_vert_indices := PackedInt32Array()
	var kept_indices := PackedInt32Array()
	var stripped_tris := 0
	var boundary_tris := 0

	for ti in range(0, indices.size(), 3):
		var i0 := indices[ti]
		var i1 := indices[ti + 1]
		var i2 := indices[ti + 2]
		var m0 := vert_masked[i0]
		var m1 := vert_masked[i1]
		var m2 := vert_masked[i2]
		if m0 == 1 and m1 == 1 and m2 == 1:
			var uc := (uv0[i0] + uv0[i1] + uv0[i2]) * (1.0 / 3.0)
			var cx := clampi(int(uc.x * float(w)), 0, w - 1)
			var cy := clampi(int(uc.y * float(h)), 0, h - 1)
			if mask_data[cy * w + cx] >= MASK_THRESHOLD_BYTE:
				stripped_tris += 1
				continue
		if m0 == 1 or m1 == 1 or m2 == 1:
			boundary_tris += 1
		for old_i in [i0, i1, i2]:
			var new_i := remap[old_i]
			if new_i < 0:
				new_i = old_vert_indices.size()
				remap[old_i] = new_i
				old_vert_indices.append(old_i)
			kept_indices.append(new_i)

	var kept_v_count := old_vert_indices.size()
	var kept_uv0 := PackedVector2Array()
	kept_uv0.resize(kept_v_count)
	for ni in kept_v_count:
		kept_uv0[ni] = uv0[old_vert_indices[ni]]

	var has_uv2 := (
		arrays[Mesh.ARRAY_TEX_UV2] != null
		and (arrays[Mesh.ARRAY_TEX_UV2] as PackedVector2Array).size() == vert_count
	)
	var kept_uv2 := PackedVector2Array()
	if has_uv2:
		var src_uv2: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV2]
		kept_uv2.resize(kept_v_count)
		for ni in kept_v_count:
			kept_uv2[ni] = src_uv2[old_vert_indices[ni]]

	var has_color := (
		arrays[Mesh.ARRAY_COLOR] != null
		and (arrays[Mesh.ARRAY_COLOR] as PackedColorArray).size() == vert_count
	)
	var kept_color := PackedColorArray()
	if has_color:
		var src_col: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
		kept_color.resize(kept_v_count)
		for ni in kept_v_count:
			kept_color[ni] = src_col[old_vert_indices[ni]]

	var src_bones: Variant = arrays[Mesh.ARRAY_BONES]
	var src_weights: Variant = arrays[Mesh.ARRAY_WEIGHTS]
	var stride := 0
	var kept_bones := PackedInt32Array()
	var kept_weights := PackedFloat32Array()
	if src_bones is PackedInt32Array and src_weights is PackedFloat32Array:
		var sb := src_bones as PackedInt32Array
		var sw := src_weights as PackedFloat32Array
		if not sb.is_empty() and sb.size() == sw.size():
			stride = sb.size() / vert_count
			kept_bones.resize(kept_v_count * stride)
			kept_weights.resize(kept_v_count * stride)
			for ni in kept_v_count:
				var oi := old_vert_indices[ni] * stride
				var dst := ni * stride
				for s in stride:
					kept_bones[dst + s] = sb[oi + s]
					kept_weights[dst + s] = sw[oi + s]

	var format_flags := 0
	if stride == 8:
		format_flags = Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS

	var plan := {
		"old_vert_indices": old_vert_indices,
		"kept_indices": kept_indices,
		"uv0": kept_uv0,
		"has_uv2": has_uv2,
		"uv2": kept_uv2,
		"has_color": has_color,
		"color": kept_color,
		"stride": stride,
		"bones": kept_bones,
		"weights": kept_weights,
		"format_flags": format_flags,
		"orig_tri_count": orig_tri_count,
		"kept_tri_count": kept_indices.size() / 3,
		"stripped_tri_count": stripped_tris,
		"boundary_tri_count": boundary_tris,
	}
	_body_strip_plan_cache[key] = plan
	return plan


## Returns cached rest foot-sole contact data, or empty Dictionary on miss.
static func get_cached_foot_contacts(contact_key: String) -> Dictionary:
	if _foot_contacts_cache.has(contact_key):
		_stats_contacts_hits += 1
		return _lru_get_value(_foot_contacts_cache, contact_key) as Dictionary
	_stats_contacts_misses += 1
	return {}


## Stores extracted rest foot-sole contact data under `contact_key` (bounded LRU).
static func store_cached_foot_contacts(contact_key: String, foot_data: Dictionary) -> void:
	_lru_put(_foot_contacts_cache, contact_key, foot_data, RECIPE_CACHE_MAX_ENTRIES)


## Returns cached collapse clearance contact points, or null on miss.
static func get_cached_collapse_contacts(contact_key: String) -> Variant:
	if _collapse_contacts_cache.has(contact_key):
		return _lru_get_value(_collapse_contacts_cache, contact_key)
	return null


## Stores extracted collapse clearance contact points under `contact_key` (bounded LRU).
static func store_cached_collapse_contacts(
	contact_key: String, collapse_pts: Array[Dictionary]
) -> void:
	_lru_put(_collapse_contacts_cache, contact_key, collapse_pts, RECIPE_CACHE_MAX_ENTRIES)


static func _lru_get_value(cache: Dictionary, key: String) -> Variant:
	var val: Variant = cache[key]
	cache.erase(key)
	cache[key] = val
	return val


static func _lru_put(cache: Dictionary, key: String, value: Variant, max_entries: int) -> void:
	if cache.has(key):
		cache.erase(key)
	cache[key] = value
	while cache.size() > max_entries:
		var oldest: Variant = cache.keys()[0]
		cache.erase(oldest)


static func _lru_put_pinned(
	cache: Dictionary, key: String, value: Variant, max_entries: int, pinned_keys: Dictionary
) -> void:
	if cache.has(key):
		cache.erase(key)
	cache[key] = value
	if cache.size() <= max_entries:
		return
	for k in cache.keys():
		if cache.size() <= max_entries:
			break
		if pinned_keys.has(k):
			continue
		cache.erase(k)


static func _lru_get_mesh(
	strong_cache: Dictionary, weak_cache: Dictionary, key: String, max_entries: int
) -> ArrayMesh:
	if strong_cache.has(key):
		return _lru_get_value(strong_cache, key) as ArrayMesh
	if weak_cache.has(key):
		var ref := weak_cache[key] as WeakRef
		var obj: Variant = ref.get_ref() if ref != null else null
		if obj is ArrayMesh:
			var mesh := obj as ArrayMesh
			_lru_put(strong_cache, key, mesh, max_entries)
			return mesh
		weak_cache.erase(key)
	return null


static func _lru_put_mesh(
	strong_cache: Dictionary, weak_cache: Dictionary, key: String, mesh: ArrayMesh, max_entries: int
) -> void:
	_lru_put(strong_cache, key, mesh, max_entries)
	if mesh != null:
		weak_cache[key] = weakref(mesh)
		if weak_cache.size() > max_entries * 4:
			_prune_dead_mesh_refs(weak_cache)


static func _prune_dead_mesh_refs(weak_cache: Dictionary) -> void:
	var dead: Array = []
	for k in weak_cache.keys():
		var ref := weak_cache[k] as WeakRef
		if ref == null or ref.get_ref() == null:
			dead.append(k)
	for k in dead:
		weak_cache.erase(k)


static func _prune_dead_merged_refs() -> void:
	var dead: Array = []
	for k in _live_merged_refs.keys():
		var rec := _live_merged_refs[k] as Dictionary
		var alive := true
		if bool(rec["has_garments"]):
			var g_ref := rec["garments_ref"] as WeakRef
			if g_ref == null or g_ref.get_ref() == null:
				alive = false
		if alive and bool(rec["has_hair"]):
			var h_ref := rec["hair_ref"] as WeakRef
			if h_ref == null or h_ref.get_ref() == null:
				alive = false
		if not alive:
			dead.append(k)
	for k in dead:
		_live_merged_refs.erase(k)


static func _bake_mesh_zero_bs(
	src_mesh: Mesh, morph_weights: Dictionary, extra_weights: Dictionary
) -> ArrayMesh:
	var out_mesh := ArrayMesh.new()
	if src_mesh == null:
		return out_mesh

	var scratch := MeshInstance3D.new()
	scratch.mesh = src_mesh
	var bs_count := scratch.get_blend_shape_count()
	for i in bs_count:
		var bs_name := String(src_mesh.get_blend_shape_name(i))
		var w := 0.0
		if extra_weights.has(bs_name):
			w = float(extra_weights[bs_name])
		elif morph_weights.has(bs_name):
			w = float(morph_weights[bs_name])
		scratch.set_blend_shape_value(i, w)

	scratch.bake_mesh_from_current_blend_shape_mix(out_mesh)
	scratch.free()

	# bake_mesh_from_current_blend_shape_mix() strips surface materials and names; restore them.
	var surf_count := mini(src_mesh.get_surface_count(), out_mesh.get_surface_count())
	for s in surf_count:
		var mat := src_mesh.surface_get_material(s)
		if mat != null:
			out_mesh.surface_set_material(s, mat)
		if src_mesh is ArrayMesh:
			var sname := (src_mesh as ArrayMesh).surface_get_name(s)
			if not sname.is_empty():
				out_mesh.surface_set_name(s, sname)

	return out_mesh


static func _mesh_from_single_surface_arrays(
	src_arrays: Array, src_mesh: Mesh, surf_idx: int
) -> ArrayMesh:
	var out := ArrayMesh.new()
	if src_arrays.is_empty():
		return out
	var flags := 0
	var b_v: Variant = src_arrays[Mesh.ARRAY_BONES]
	var v_v: Variant = src_arrays[Mesh.ARRAY_VERTEX]
	if (
		b_v is PackedInt32Array
		and v_v is PackedVector3Array
		and not (v_v as PackedVector3Array).is_empty()
	):
		if (b_v as PackedInt32Array).size() / (v_v as PackedVector3Array).size() == 8:
			flags = Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS
	out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, src_arrays, [], {}, flags)
	Mpfb2AsyncLod.register_cpu_arrays(out, src_arrays)
	if src_mesh != null and surf_idx < src_mesh.get_surface_count():
		var mat := src_mesh.surface_get_material(surf_idx)
		if mat != null:
			out.surface_set_material(0, mat)
		if src_mesh is ArrayMesh:
			var sname := (src_mesh as ArrayMesh).surface_get_name(surf_idx)
			if not sname.is_empty():
				out.surface_set_name(0, sname)
	return out


static func _apply_strip_plan_arrays(
	src_arrays: Array, src_mesh: Mesh, plan: Dictionary
) -> ArrayMesh:
	if src_arrays.is_empty():
		return ArrayMesh.new()
	var src_verts: PackedVector3Array = src_arrays[Mesh.ARRAY_VERTEX]
	var vert_len := src_verts.size()
	var old_indices: PackedInt32Array = plan["old_vert_indices"]
	var kept_v_count := old_indices.size()

	var dst_verts := PackedVector3Array()
	dst_verts.resize(kept_v_count)

	var src_norms_v: Variant = src_arrays[Mesh.ARRAY_NORMAL]
	var has_norms := (
		src_norms_v is PackedVector3Array and (src_norms_v as PackedVector3Array).size() == vert_len
	)
	var src_norms: PackedVector3Array = (
		src_norms_v as PackedVector3Array if has_norms else PackedVector3Array()
	)
	var dst_norms := PackedVector3Array()
	if has_norms:
		dst_norms.resize(kept_v_count)

	var src_tangs_v: Variant = src_arrays[Mesh.ARRAY_TANGENT]
	var has_tangs := (
		src_tangs_v is PackedFloat32Array
		and (src_tangs_v as PackedFloat32Array).size() == vert_len * 4
	)
	var src_tangs: PackedFloat32Array = (
		src_tangs_v as PackedFloat32Array if has_tangs else PackedFloat32Array()
	)
	var dst_tangs := PackedFloat32Array()
	if has_tangs:
		dst_tangs.resize(kept_v_count * 4)

	if has_norms and has_tangs:
		for ni in kept_v_count:
			var oi := old_indices[ni]
			dst_verts[ni] = src_verts[oi]
			dst_norms[ni] = src_norms[oi]
			var o4 := oi * 4
			var d4 := ni * 4
			dst_tangs[d4] = src_tangs[o4]
			dst_tangs[d4 + 1] = src_tangs[o4 + 1]
			dst_tangs[d4 + 2] = src_tangs[o4 + 2]
			dst_tangs[d4 + 3] = src_tangs[o4 + 3]
	else:
		for ni in kept_v_count:
			var oi := old_indices[ni]
			dst_verts[ni] = src_verts[oi]
			if has_norms:
				dst_norms[ni] = src_norms[oi]
			if has_tangs:
				var o4 := oi * 4
				var d4 := ni * 4
				dst_tangs[d4] = src_tangs[o4]
				dst_tangs[d4 + 1] = src_tangs[o4 + 1]
				dst_tangs[d4 + 2] = src_tangs[o4 + 2]
				dst_tangs[d4 + 3] = src_tangs[o4 + 3]

	var dst_arrays: Array = []
	dst_arrays.resize(Mesh.ARRAY_MAX)
	dst_arrays[Mesh.ARRAY_VERTEX] = dst_verts
	if has_norms:
		dst_arrays[Mesh.ARRAY_NORMAL] = dst_norms
	if has_tangs:
		dst_arrays[Mesh.ARRAY_TANGENT] = dst_tangs

	dst_arrays[Mesh.ARRAY_TEX_UV] = plan["uv0"]
	if bool(plan["has_uv2"]):
		dst_arrays[Mesh.ARRAY_TEX_UV2] = plan["uv2"]
	if bool(plan["has_color"]):
		dst_arrays[Mesh.ARRAY_COLOR] = plan["color"]
	if int(plan["stride"]) > 0:
		dst_arrays[Mesh.ARRAY_BONES] = plan["bones"]
		dst_arrays[Mesh.ARRAY_WEIGHTS] = plan["weights"]
	dst_arrays[Mesh.ARRAY_INDEX] = plan["kept_indices"]

	var stripped := ArrayMesh.new()
	var flags := int(plan.get("format_flags", 0))
	stripped.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, dst_arrays, [], {}, flags)
	Mpfb2AsyncLod.register_cpu_arrays(stripped, dst_arrays)
	if src_mesh != null and src_mesh.get_surface_count() > 0:
		var mat := src_mesh.surface_get_material(0)
		if mat != null:
			stripped.surface_set_material(0, mat)
		if src_mesh is ArrayMesh:
			var sname := (src_mesh as ArrayMesh).surface_get_name(0)
			if not sname.is_empty():
				stripped.surface_set_name(0, sname)
	return stripped


static func _apply_strip_plan(baked_body: ArrayMesh, plan: Dictionary) -> ArrayMesh:
	if baked_body == null or baked_body.get_surface_count() == 0:
		return baked_body

	var src_arrays := baked_body.surface_get_arrays(0)
	if src_arrays.is_empty():
		return baked_body

	var src_verts: PackedVector3Array = src_arrays[Mesh.ARRAY_VERTEX]
	var vert_len := src_verts.size()
	var old_indices: PackedInt32Array = plan["old_vert_indices"]
	var kept_v_count := old_indices.size()

	var dst_verts := PackedVector3Array()
	dst_verts.resize(kept_v_count)

	var src_norms_v: Variant = src_arrays[Mesh.ARRAY_NORMAL]
	var has_norms := (
		src_norms_v is PackedVector3Array and (src_norms_v as PackedVector3Array).size() == vert_len
	)
	var src_norms: PackedVector3Array = (
		src_norms_v as PackedVector3Array if has_norms else PackedVector3Array()
	)
	var dst_norms := PackedVector3Array()
	if has_norms:
		dst_norms.resize(kept_v_count)

	var src_tangs_v: Variant = src_arrays[Mesh.ARRAY_TANGENT]
	var has_tangs := (
		src_tangs_v is PackedFloat32Array
		and (src_tangs_v as PackedFloat32Array).size() == vert_len * 4
	)
	var src_tangs: PackedFloat32Array = (
		src_tangs_v as PackedFloat32Array if has_tangs else PackedFloat32Array()
	)
	var dst_tangs := PackedFloat32Array()
	if has_tangs:
		dst_tangs.resize(kept_v_count * 4)

	if has_norms and has_tangs:
		for ni in kept_v_count:
			var oi := old_indices[ni]
			dst_verts[ni] = src_verts[oi]
			dst_norms[ni] = src_norms[oi]
			var o4 := oi * 4
			var d4 := ni * 4
			dst_tangs[d4] = src_tangs[o4]
			dst_tangs[d4 + 1] = src_tangs[o4 + 1]
			dst_tangs[d4 + 2] = src_tangs[o4 + 2]
			dst_tangs[d4 + 3] = src_tangs[o4 + 3]
	else:
		for ni in kept_v_count:
			var oi := old_indices[ni]
			dst_verts[ni] = src_verts[oi]
			if has_norms:
				dst_norms[ni] = src_norms[oi]
			if has_tangs:
				var o4 := oi * 4
				var d4 := ni * 4
				dst_tangs[d4] = src_tangs[o4]
				dst_tangs[d4 + 1] = src_tangs[o4 + 1]
				dst_tangs[d4 + 2] = src_tangs[o4 + 2]
				dst_tangs[d4 + 3] = src_tangs[o4 + 3]

	var dst_arrays: Array = []
	dst_arrays.resize(Mesh.ARRAY_MAX)
	dst_arrays[Mesh.ARRAY_VERTEX] = dst_verts
	if has_norms:
		dst_arrays[Mesh.ARRAY_NORMAL] = dst_norms
	if has_tangs:
		dst_arrays[Mesh.ARRAY_TANGENT] = dst_tangs

	dst_arrays[Mesh.ARRAY_TEX_UV] = plan["uv0"]
	if bool(plan["has_uv2"]):
		dst_arrays[Mesh.ARRAY_TEX_UV2] = plan["uv2"]
	if bool(plan["has_color"]):
		dst_arrays[Mesh.ARRAY_COLOR] = plan["color"]
	if int(plan["stride"]) > 0:
		dst_arrays[Mesh.ARRAY_BONES] = plan["bones"]
		dst_arrays[Mesh.ARRAY_WEIGHTS] = plan["weights"]
	dst_arrays[Mesh.ARRAY_INDEX] = plan["kept_indices"]

	var stripped := ArrayMesh.new()
	var flags := int(plan.get("format_flags", 0))
	stripped.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, dst_arrays, [], {}, flags)
	Mpfb2AsyncLod.register_cpu_arrays(stripped, dst_arrays)
	var mat := baked_body.surface_get_material(0)
	if mat != null:
		stripped.surface_set_material(0, mat)
	var sname := baked_body.surface_get_name(0)
	if not sname.is_empty():
		stripped.surface_set_name(0, sname)

	# Preserve any extra surfaces unaltered (base_body.glb has 1 surface).
	for s in range(1, baked_body.get_surface_count()):
		var extra_arr := baked_body.surface_get_arrays(s)
		stripped.add_surface_from_arrays(baked_body.surface_get_primitive_type(s), extra_arr)
		var emat := baked_body.surface_get_material(s)
		if emat != null:
			stripped.surface_set_material(s, emat)
		var ename := baked_body.surface_get_name(s)
		if not ename.is_empty():
			stripped.surface_set_name(s, ename)

	return stripped


static func _ensure_loop_mode(
	src_anim: Animation, mode: Animation.LoopMode, cache_key: String
) -> Animation:
	if src_anim.loop_mode == mode:
		return src_anim
	if _looped_clip_cache.has(cache_key):
		return _looped_clip_cache[cache_key] as Animation
	var dup := src_anim.duplicate(true) as Animation
	dup.loop_mode = mode
	_looped_clip_cache[cache_key] = dup
	return dup


static func _load_raw_mask(mask_path: String) -> Image:
	var abs_path := ProjectSettings.globalize_path(mask_path)
	if FileAccess.file_exists(abs_path):
		var img := Image.load_from_file(abs_path)
		if img != null and not img.is_empty():
			return img
	if ResourceLoader.exists(mask_path):
		var res := ResourceLoader.load(mask_path)
		if res is Texture2D:
			return (res as Texture2D).get_image()
		if res is Image:
			return res as Image
	return null


static func _read_json(path: String) -> Variant:
	if not FileAccess.file_exists(path):
		return null
	var text := FileAccess.get_file_as_string(path)
	return JSON.parse_string(text)


static func _find_first_by_class(root: Node, cls_name: String) -> Node:
	if root.is_class(cls_name):
		return root
	for child in root.get_children():
		var found := _find_first_by_class(child, cls_name)
		if found != null:
			return found
	return null


static func _collect_meshes(root: Node, out: Array[MeshInstance3D]) -> void:
	if root is MeshInstance3D:
		out.append(root as MeshInstance3D)
	for child in root.get_children():
		_collect_meshes(child, out)
