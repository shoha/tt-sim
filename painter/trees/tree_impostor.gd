class_name PainterTreeImpostor
extends RefCounted
## Zoom-keyed hemispherical octahedral G-buffer impostor host for PainterTrees.
## Engages at orthographic camera.size >= SWAP_ENTER_SIZE (24.0 m) and disengages below
## SWAP_EXIT_SIZE (22.5 m) with Schmitt-trigger hysteresis, yielding cleanly to live trees while an
## authoring canopy fade or ghost is active. Swaps covered cells' camera block-in, limb color pass,
## and stroke MultiMeshes for one shared billboard MultiMeshInstance3D shaded live through
## PainterTreeTones while keeping PainterTreeFast's SHADOWS_ONLY block-in shadow twin and limb
## SHADOWS_ONLY casters active for bit-identical directional shadows.

const SHADER := "res://painter/shaders/painter_tree_impostor.gdshader"
const SWAP_ENTER_SIZE := 24.0
const SWAP_EXIT_SIZE := 22.5
## Bush overview impostor swap span (meters) with 6% Schmitt-trigger hysteresis: preserves 100%
## live crisp PainterBush geometry across tabletop 18-60 m and swaps to 64 m impostor cells above
## 70 m (exiting cleanly below 65.8 m).
const BUSH_SWAP_ENTER_M := 70.0
const BUSH_HYSTERESIS := 0.06
const BUSH_SWAP_EXIT_M := BUSH_SWAP_ENTER_M * (1.0 - BUSH_HYSTERESIS)
## Fallback sub-pixel live-bush overview cull (meters, 6% hysteresis) when a bush species has no
## baked impostor atlas (e.g. headless runs or before GPU bake completes).
const BUSH_FALLBACK_CULL_M := 140.0
const BUSH_FALLBACK_CULL_EXIT_M := BUSH_FALLBACK_CULL_M * (1.0 - BUSH_HYSTERESIS)
const NODE_NAME := "PainterTreeImpostors"
const BUSH_NODE_NAME := "PainterBushImpostors"
const SHADOW_PROXY_NODE_NAME := "PainterTreeShadowProxy"
const TRUNK_SHADOW_NODE_NAME := "PainterTreeTrunkShadow"
## Minimum trunk shadow radius (meters) so thin saplings still cast a clean contact shadow.
const TRUNK_SHADOW_MIN_RADIUS_M := 0.14
## Frustum-cullable world cell size (meters) for impostor billboard MultiMeshes (512 m -> 8x8).
const IMPOSTOR_CELL_M := 64.0
## At wide overview zoom >= this orthographic size (m), individual limb ribbons are sub-pixel in
## the shadow map so limb SHADOWS_ONLY casters are dropped while crown shadow twins stay active.
const WIDE_LIMB_SHADOW_CUTOFF_M := 64.0
## Scale ratio clamp when fitting a tree's AABB to its species archetype AABB.
const SCALE_MIN := 0.25
const SCALE_MAX := 2.0

static var _quad_mesh: ArrayMesh = null
## Process-wide cache of baked/loaded archetype records keyed by "<species>:<0|1>".
static var _session_cache: Dictionary = {}

## Whether zoom-keyed impostor swapping is enabled on this host.
var enabled := true
## Optional override for pinned same-pose A/B benchmarks (0 = follow zoom hysteresis and fades,
## 1 = force active, -1 = force inactive).
var force_mode := 0
## Whether impostors are currently displayed.
var active := false
## Whether bush overview impostors are currently displayed (>= 70 m, 6% hysteresis).
var bush_active := false
## Whether un-impostored sub-pixel live bushes are overview-culled (>= 140 m, 6% hysteresis).
var bush_fallback_culled := false
## Whether overview shadow-caster gating (>= 140 m) is active (6% hysteresis).
var overview_shadows_gated := false
## Whether extreme-overview sparse-cell shadow thinning (>= 220 m) is active (6% hysteresis).
var sparse_shadows_thinned := false
## Whether full-board overview octahedron crown shadow proxies (>= 260 m) are active.
var shadow_proxy_active := false
## Whether large-map (>= 250 m) orthographic tactical shadow diet (low-poly crown/bush shadow
## meshes + discard-free fast shadow material) is currently active.
var tactical_shadows_active := false
## Whether lightweight 8-triangle tapered trunk shadow proxies are currently replacing heavy
## multi-segment limb ribbon shadow casters for in-leaf trees on large maps.
var trunk_shadow_active := false
## Whether bare-winter limb ribbon shadows are dropped past TACTICAL_BARE_LIMB_CUTOFF_M.
var bare_limbs_dropped := false
## Whether wood limb ribbons (`nodes[1]`) currently use the discard-free TREE_FAST material.
var fast_limbs_active := false
## Tactical small-solid shadow-caster gate (>= 48 m, 6% hysteresis) on large maps.
var solids_shadow := PainterSolidsShadow.new()
## The shared impostor ShaderMaterial (synced with PainterTrees._all_materials()).
var material: ShaderMaterial = null
## Baked archetype metadata by atlas key ("<species>:0" or "<species>:1").
var archetypes: Dictionary = {}
## Number of full rebuild() executions (tests: verifies settled single rebuild, not O(N^2)).
var rebuild_count := 0

var _atlas_a: Texture2DArray = null
var _atlas_b: Texture2DArray = null
var _layer_by_key: Dictionary = {}
var _images_a: Array[Image] = []
var _images_b: Array[Image] = []
## 64 m frustum-cullable impostor MultiMeshInstance3D nodes keyed by Vector2i cell.
var _cell_nodes: Dictionary = {}
var _impostored_cells: Dictionary = {}
## 64 m frustum-cullable bush impostor MultiMeshInstance3D nodes keyed by Vector2i cell.
var _bush_cell_nodes: Dictionary = {}
var _impostored_bush_cells: Dictionary = {}
## 64 m frustum-cullable low-poly octahedron crown shadow proxies keyed by Vector2i cell.
var _shadow_proxy_nodes: Dictionary = {}
## 64 m frustum-cullable 8-triangle tapered trunk shadow proxies keyed by Vector2i cell.
var _trunk_shadow_nodes: Dictionary = {}
var _bare := false
var _applied_bare := false
var _map_extent_m := 0.0
var _trunk_shadow_dirty := true
var _cells_shadow_dirty := true
var _needs_prepare := true
var _needs_prepare_bushes := true
var _fast_limb_mat: ShaderMaterial = null


## Clears the process-wide baked atlas cache (called by PainterStateReset between test scripts).
static func clear_cache() -> void:
	_session_cache.clear()
	PainterTreeFast.clear_proxy_cache()


## Shared unit quad mesh (LAYOUT_TREE: vertex, uv, uv2, index) centered on the billboard.
static func quad_mesh() -> ArrayMesh:
	if _quad_mesh != null:
		return _quad_mesh
	var a: Array = []
	a.resize(Mesh.ARRAY_MAX)
	a[Mesh.ARRAY_VERTEX] = PackedVector3Array(
		[Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]
	)
	a[Mesh.ARRAY_TEX_UV] = PackedVector2Array(
		[Vector2(0.0, 0.0), Vector2(1.0, 0.0), Vector2(1.0, 1.0), Vector2(0.0, 1.0)]
	)
	a[Mesh.ARRAY_TEX_UV2] = PackedVector2Array(
		[Vector2.ZERO, Vector2.ZERO, Vector2.ZERO, Vector2.ZERO]
	)
	a[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 3, 2, 0, 2, 1])
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a)
	mesh.custom_aabb = PainterTreeMeshes.BOUNDS
	_quad_mesh = mesh
	return _quad_mesh


## Shared 8-triangle unit octahedron used for full-board overview crown shadow proxies (245x fewer
## triangles than multi-ellipsoid crown shadow twins while preserving directional canopy shadows).
static func shadow_proxy_mesh() -> ArrayMesh:
	return PainterTreeFast.shadow_proxy_mesh()


static func _shadow_proxy_material() -> StandardMaterial3D:
	return PainterTreeFast.shadow_proxy_material()


## Creates the impostor ShaderMaterial copying base tree uniforms from `source` (block-in slot 0).
func ensure_material(source: ShaderMaterial) -> ShaderMaterial:
	if material != null:
		return material
	var m := source.duplicate() as ShaderMaterial
	m.next_pass = null
	m.shader = load(SHADER) as Shader
	m.set_shader_parameter(&"ghost_glass", 0.0)
	m.set_shader_parameter(&"grid_n", float(PainterTreeImpostorBake.GRID))
	m.set_shader_parameter(&"cell_px", float(PainterTreeImpostorBake.CELL_PX))
	m.set_shader_parameter(&"parallax_scale", 1.0)
	m.set_shader_parameter(&"blend_views", 1.0)
	if _atlas_a != null:
		m.set_shader_parameter(&"impostor_atlas_a", _atlas_a)
	if _atlas_b != null:
		m.set_shader_parameter(&"impostor_atlas_b", _atlas_b)
	for meta: StringName in source.get_meta_list():
		m.set_meta(meta, source.get_meta(meta))
	material = m
	return material


## Registers a baked atlas record from PainterTreeImpostorBake.bake_species() or cache.
func add_baked(record: Dictionary) -> void:
	var key := _atlas_key(str(record["species"]), bool(record["bare"]))
	var idx: int = _layer_by_key.get(key, -1)
	if idx < 0:
		idx = _images_a.size()
		_layer_by_key[key] = idx
		_images_a.append(record["atlas_a"])
		_images_b.append(record["atlas_b"])
	else:
		_images_a[idx] = record["atlas_a"]
		_images_b[idx] = record["atlas_b"]
	archetypes[key] = {
		"layer": idx,
		"aabb": record["aabb"],
		"center": record["center"],
		"radius": float(record["radius"]),
		"bake_ms": float(record.get("bake_ms", 0.0)),
	}


## Uploads all registered atlas images into the two Texture2DArray uniforms.
func upload_atlases() -> void:
	if _images_a.is_empty():
		return
	_atlas_a = Texture2DArray.new()
	_atlas_a.create_from_images(_images_a)
	_atlas_b = Texture2DArray.new()
	_atlas_b.create_from_images(_images_b)
	if material != null:
		material.set_shader_parameter(&"impostor_atlas_a", _atlas_a)
		material.set_shader_parameter(&"impostor_atlas_b", _atlas_b)


## Loads from session/disk cache or bakes 8x8 G-buffer atlases for every species in `species_list`
## (in-leaf, plus bare winter atlases for deciduous species when `include_bare` is true).
func bake_species_list(
	host: Node, species_list: Array[String], include_bare: bool = true, use_cache: bool = true
) -> Dictionary:
	var stats := {}
	for sp in species_list:
		var rec := _obtain_atlas(host, sp, false, use_cache)
		if not rec.is_empty():
			add_baked(rec)
			stats[sp] = float(rec.get("bake_ms", 0.0))
		if include_bare and not _species_is_conifer(sp):
			var rec_b := _obtain_atlas(host, sp, true, use_cache)
			if not rec_b.is_empty():
				add_baked(rec_b)
				stats[sp + "_bare"] = float(rec_b.get("bake_ms", 0.0))
	upload_atlases()
	_needs_prepare = false
	_needs_prepare_bushes = false
	return stats


## Horizontal world extent (meters) of `trees_host`'s MapDocument, or 0.0 without one.
static func map_extent_of(trees_host: PainterTrees) -> float:
	if trees_host == null:
		return 0.0
	var doc: MapDocument = trees_host.get("_doc") as MapDocument
	if doc == null:
		return 0.0
	var ext := doc.extent_m()
	return maxf(ext.x, ext.y)


## Whether `trees_host` belongs to a large map (>= 250 m) eligible for the tactical shadow diet.
static func is_large_shadow_map(trees_host: PainterTrees) -> bool:
	return map_extent_of(trees_host) >= ShadowCascades.OVERVIEW_LARGE_MAP_MIN_M


## Marks the species atlas check dirty after tree installs/removals or bare-season transitions.
func mark_dirty() -> void:
	_needs_prepare = true
	_needs_prepare_bushes = true
	_trunk_shadow_dirty = true
	_cells_shadow_dirty = true


## Lazily loads cached atlases (all cache hits at once) or bakes at most one missing species per
## frame on real GPU windows once wide zoom wants tree or bush impostors. Strictly inert headless.
## Also refreshes large-map 64 m trunk shadow proxies once tree batches settle (no GPU bake).
func prepare_for_camera(
	trees_host: PainterTrees, host: Node, camera: Camera3D, bare: bool, fade_active: bool
) -> bool:
	_bare = bare
	_map_extent_m = map_extent_of(trees_host)
	if fast_limbs_active and _fast_limb_mat != null and trees_host.materials().size() > 1:
		PainterTreeFast.sync_limb_material(_fast_limb_mat, trees_host.materials()[1])
	if (
		enabled
		and _map_extent_m >= ShadowCascades.OVERVIEW_LARGE_MAP_MIN_M
		and _trunk_shadow_dirty
		and (trees_host.get("_batches") as Array).is_empty()
	):
		var tree_root: Node3D = trees_host.get("_root") as Node3D
		if tree_root != null and is_instance_valid(tree_root):
			_rebuild_trunk_shadows(trees_host, tree_root)
			_trunk_shadow_dirty = false
	if (
		not enabled
		or (not _needs_prepare and not _needs_prepare_bushes)
		or host == null
		or not is_instance_valid(host)
	):
		return false
	if trees_host.cells.is_empty() and trees_host.bush_cells.is_empty():
		_needs_prepare = false
		_needs_prepare_bushes = false
		return false
	var is_ortho := camera != null and camera.projection == Camera3D.PROJECTION_ORTHOGONAL
	var want_trees := force_mode > 0
	var want_bushes := force_mode > 0
	if not want_trees:
		if force_mode < 0 or fade_active or not is_ortho:
			return false
		want_trees = camera.size > SWAP_EXIT_SIZE if active else camera.size >= SWAP_ENTER_SIZE
		want_bushes = (
			camera.size > BUSH_SWAP_EXIT_M if bush_active else camera.size >= BUSH_SWAP_ENTER_M
		)
	var check_trees := _needs_prepare and want_trees and not trees_host.cells.is_empty()
	var check_bushes := (
		_needs_prepare_bushes and want_bushes and not trees_host.bush_cells.is_empty()
	)
	if not check_trees and not check_bushes:
		return false

	var missing: Array[Array] = []
	var seen := {}
	if check_trees:
		_collect_missing_species(trees_host, trees_host.cells, bare, seen, missing)
	if check_bushes:
		_collect_missing_species(trees_host, trees_host.bush_cells, bare, seen, missing)

	if missing.is_empty():
		if check_trees:
			_needs_prepare = false
		if check_bushes:
			_needs_prepare_bushes = false
		return false

	var added := false
	var still_missing: Array[Array] = []
	for item: Array in missing:
		var sp: String = item[0]
		var want_bare: bool = item[1]
		var akey: String = item[2]
		var rec := _load_any_cache(sp, want_bare, akey)
		if not rec.is_empty():
			add_baked(rec)
			added = true
		else:
			still_missing.append(item)

	var can_gpu := DisplayServer.get_name() != "headless"
	if can_gpu and not still_missing.is_empty():
		var item: Array = still_missing[0]
		var sp: String = item[0]
		var want_bare: bool = item[1]
		var akey: String = item[2]
		var rec := PainterTreeImpostorBake.bake_species(host, sp, want_bare)
		if not rec.is_empty():
			_session_cache[akey] = rec
			PainterTreeImpostorBake.save_cached(rec)
			add_baked(rec)
			added = true
		if still_missing.size() == 1 or rec.is_empty():
			if check_trees:
				_needs_prepare = false
			if check_bushes:
				_needs_prepare_bushes = false
	elif still_missing.is_empty() or not can_gpu:
		if check_trees:
			_needs_prepare = false
		if check_bushes:
			_needs_prepare_bushes = false

	if added:
		upload_atlases()
	return added


func _collect_missing_species(
	trees_host: PainterTrees, store: Dictionary, bare: bool, seen: Dictionary, missing: Array[Array]
) -> void:
	for cell: Vector2i in store:
		for key: Vector3i in store[cell]["keys"]:
			var t: Dictionary = trees_host.trees[key]
			var sp := str(t["species"])
			var want_bare := bare and not _species_is_conifer(sp)
			var akey := _atlas_key(sp, want_bare)
			if seen.has(akey) or archetypes.has(akey):
				continue
			seen[akey] = true
			missing.append([sp, want_bare, akey])


## Whether `species` has a baked atlas for season `bare` (conifers reuse their in-leaf atlas;
## deciduous species in bare winter strictly require their bare atlas).
func has_atlas(species: String, bare: bool) -> bool:
	return not _archetype_for(species, bare).is_empty()


## Whether at least one atlas layer has been uploaded.
func has_any_atlas() -> bool:
	return _atlas_a != null


## Rebuilds the 64 m frustum-cullable tree impostor, bush impostor, crown shadow proxy, and
## large-map tapered trunk shadow proxy MultiMesh cells from `trees_host`'s current trees & bushes.
func rebuild(trees_host: PainterTrees, root: Node3D, bare: bool) -> void:
	_bare = bare
	_map_extent_m = map_extent_of(trees_host)
	_impostored_cells.clear()
	_impostored_bush_cells.clear()
	if not enabled or root == null or not is_instance_valid(root):
		_free_nodes()
		return
	if _map_extent_m >= ShadowCascades.OVERVIEW_LARGE_MAP_MIN_M:
		_rebuild_trunk_shadows(trees_host, root)
		_trunk_shadow_dirty = false
	else:
		_free_map(_trunk_shadow_nodes)
	if _atlas_a == null:
		for node_map: Dictionary in [_cell_nodes, _bush_cell_nodes, _shadow_proxy_nodes]:
			_free_map(node_map)
		return
	rebuild_count += 1
	if material == null and not trees_host.materials().is_empty():
		ensure_material(trees_host.materials()[0])
	var held: Dictionary = trees_host.get("_held")

	# 1. Partition impostored trees and their low-poly crown shadow proxies into 64 m cells.
	var cell_bufs: Dictionary = {}
	var cell_boxes: Dictionary = {}
	var shadow_bufs: Dictionary = {}
	var shadow_boxes: Dictionary = {}
	_pack_impostor_store(
		trees_host,
		trees_host.cells,
		held,
		bare,
		_impostored_cells,
		cell_bufs,
		cell_boxes,
		shadow_bufs,
		shadow_boxes
	)
	_sync_impostor_nodes(_cell_nodes, cell_bufs, cell_boxes, NODE_NAME, root, active)
	_sync_shadow_proxy_nodes(shadow_bufs, shadow_boxes, root)

	# 2. Partition impostored bushes into 64 m frustum-cullable overview cells.
	var bush_bufs: Dictionary = {}
	var bush_boxes: Dictionary = {}
	_pack_impostor_store(
		trees_host, trees_host.bush_cells, held, bare, _impostored_bush_cells, bush_bufs, bush_boxes
	)
	_sync_impostor_nodes(_bush_cell_nodes, bush_bufs, bush_boxes, BUSH_NODE_NAME, root, bush_active)


func _pack_impostor_store(
	trees_host: PainterTrees,
	store: Dictionary,
	held: Dictionary,
	bare: bool,
	covered_out: Dictionary,
	cell_bufs: Dictionary,
	cell_boxes: Dictionary,
	shadow_bufs: Dictionary = {},
	shadow_boxes: Dictionary = {}
) -> void:
	var pack_shadows := shadow_bufs != null and store == trees_host.cells
	for cell: Vector2i in store:
		var c: Dictionary = store[cell]
		var keys: Dictionary = c["keys"]
		if keys.is_empty():
			continue
		var live_keys: Array = []
		var all_covered := true
		for key: Vector3i in keys:
			if held.has(key):
				continue
			live_keys.append(key)
			var t: Dictionary = trees_host.trees[key]
			if not has_atlas(str(t["species"]), bare):
				all_covered = false
				break
		if live_keys.is_empty() or not all_covered:
			continue
		covered_out[cell] = true
		for key: Vector3i in live_keys:
			var t: Dictionary = trees_host.trees[key]
			var arch := _archetype_for(str(t["species"]), bare)
			var d: Dictionary = t["d"]
			var tree_aabb: AABB = d["aabb"]
			var arch_aabb: AABB = arch["aabb"]
			var arch_r: float = arch["radius"]
			var sx := _axis_scale(
				sqrt(maxf(tree_aabb.size.x * tree_aabb.size.z, 0.01)),
				sqrt(maxf(arch_aabb.size.x * arch_aabb.size.z, 0.01))
			)
			var sy := _axis_scale(tree_aabb.size.y, arch_aabb.size.y)
			var rx := arch_r * sx
			var ry := arch_r * sy
			var basis: Basis = t.get("basis", Basis.IDENTITY)
			var inst_scale := basis.x.length()
			var world_center: Vector3 = (t["pos"] as Vector3) + basis * tree_aabb.get_center()
			var icell := Vector2i(
				floori(world_center.x / IMPOSTOR_CELL_M), floori(world_center.z / IMPOSTOR_CELL_M)
			)
			var buf: PackedFloat32Array = cell_bufs.get(icell, PackedFloat32Array())
			(
				buf
				. append_array(
					PackedFloat32Array(
						[
							basis.x.x,
							basis.y.x,
							basis.z.x,
							world_center.x,
							basis.x.y,
							basis.y.y,
							basis.z.y,
							world_center.y,
							basis.x.z,
							basis.y.z,
							basis.z.z,
							world_center.z,
							float(int(t["row"])),
							float(int(arch["layer"])),
							rx,
							ry,
						]
					)
				)
			)
			cell_bufs[icell] = buf
			var rx_w := rx * inst_scale
			var ry_w := ry * inst_scale
			var b := AABB(
				world_center - Vector3(rx_w, ry_w, rx_w),
				Vector3(rx_w * 2.0, ry_w * 2.0, rx_w * 2.0)
			)
			if cell_boxes.has(icell):
				cell_boxes[icell] = (cell_boxes[icell] as AABB).merge(b)
			else:
				cell_boxes[icell] = b
			if pack_shadows:
				var crown_local := (
					tree_aabb.position
					+ Vector3(
						tree_aabb.size.x * 0.5, tree_aabb.size.y * 0.58, tree_aabb.size.z * 0.5
					)
				)
				var crown_w: Vector3 = (t["pos"] as Vector3) + basis * crown_local
				var prx := maxf(tree_aabb.size.x * 0.42 * inst_scale, 0.35)
				var pry := maxf(tree_aabb.size.y * 0.38 * inst_scale, 0.35)
				var prz := maxf(tree_aabb.size.z * 0.42 * inst_scale, 0.35)
				var sbuf: PackedFloat32Array = shadow_bufs.get(icell, PackedFloat32Array())
				(
					sbuf
					. append_array(
						PackedFloat32Array(
							[
								prx,
								0.0,
								0.0,
								crown_w.x,
								0.0,
								pry,
								0.0,
								crown_w.y,
								0.0,
								0.0,
								prz,
								crown_w.z,
							]
						)
					)
				)
				shadow_bufs[icell] = sbuf
				var sb := AABB(
					crown_w - Vector3(prx, pry, prz), Vector3(prx * 2.0, pry * 2.0, prz * 2.0)
				)
				if shadow_boxes.has(icell):
					shadow_boxes[icell] = (shadow_boxes[icell] as AABB).merge(sb)
				else:
					shadow_boxes[icell] = sb


func _sync_impostor_nodes(
	node_map: Dictionary,
	cell_bufs: Dictionary,
	cell_boxes: Dictionary,
	prefix: String,
	root: Node3D,
	show_now: bool
) -> void:
	for old_cell: Vector2i in node_map.keys():
		if not cell_bufs.has(old_cell):
			_free_node_from(node_map, old_cell)
	for icell: Vector2i in cell_bufs:
		var buf: PackedFloat32Array = cell_bufs[icell]
		var node: MultiMeshInstance3D = node_map.get(icell)
		if node == null or not is_instance_valid(node):
			node = MultiMeshInstance3D.new()
			node.name = "%s_%d_%d" % [prefix, icell.x, icell.y]
			node.set_meta(PainterTrees.META, true)
			node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			root.add_child(node)
			node_map[icell] = node
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_custom_data = true
		mm.mesh = quad_mesh()
		mm.instance_count = buf.size() / 16
		MultiMeshCpu.set_buffer(mm, buf)
		node.multimesh = mm
		node.material_override = material
		node.custom_aabb = (cell_boxes[icell] as AABB).grow(PainterTrees.BOUND_GROW)
		node.visible = show_now


func _sync_shadow_proxy_nodes(
	shadow_bufs: Dictionary, shadow_boxes: Dictionary, root: Node3D
) -> void:
	for old_cell: Vector2i in _shadow_proxy_nodes.keys():
		if not shadow_bufs.has(old_cell):
			_free_node_from(_shadow_proxy_nodes, old_cell)
	for icell: Vector2i in shadow_bufs:
		var sbuf: PackedFloat32Array = shadow_bufs[icell]
		var node: MultiMeshInstance3D = _shadow_proxy_nodes.get(icell)
		if node == null or not is_instance_valid(node):
			node = MultiMeshInstance3D.new()
			node.name = "%s_%d_%d" % [SHADOW_PROXY_NODE_NAME, icell.x, icell.y]
			node.set_meta(PainterTrees.META, true)
			root.add_child(node)
			_shadow_proxy_nodes[icell] = node
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_custom_data = false
		mm.mesh = shadow_proxy_mesh()
		mm.instance_count = sbuf.size() / 12
		MultiMeshCpu.set_buffer(mm, sbuf)
		node.multimesh = mm
		node.material_override = _shadow_proxy_material()
		node.custom_aabb = (shadow_boxes[icell] as AABB).grow(PainterTrees.BOUND_GROW)
		node.cast_shadow = (
			GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
			if shadow_proxy_active
			else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		)
		node.visible = shadow_proxy_active


func _rebuild_trunk_shadows(trees_host: PainterTrees, root: Node3D) -> void:
	var held: Dictionary = trees_host.get("_held")
	var trunk_bufs: Dictionary = {}
	var trunk_boxes: Dictionary = {}
	for cell: Vector2i in trees_host.cells:
		var keys: Dictionary = trees_host.cells[cell]["keys"]
		for key: Vector3i in keys:
			if held.has(key):
				continue
			var t: Dictionary = trees_host.trees[key]
			var d: Dictionary = t["d"]
			var foot: Vector3 = d.get("foot", Vector3.ZERO)
			if foot.z <= 0.0 and int(d.get("n_seg", 0)) <= 0:
				continue
			var tree_aabb: AABB = d["aabb"]
			var crown_c: Vector3 = d.get("crown_c", tree_aabb.get_center())
			var h := clampf(crown_c.y, tree_aabb.size.y * 0.35, tree_aabb.size.y * 0.72)
			if h < 0.3:
				continue
			var r := maxf(foot.z, TRUNK_SHADOW_MIN_RADIUS_M)
			var basis: Basis = t.get("basis", Basis.IDENTITY)
			var origin: Vector3 = (t["pos"] as Vector3) + basis * Vector3(foot.x, 0.0, foot.y)
			var sb := basis * Basis.from_scale(Vector3(r, h, r))
			var icell := Vector2i(
				floori(origin.x / IMPOSTOR_CELL_M), floori(origin.z / IMPOSTOR_CELL_M)
			)
			var buf: PackedFloat32Array = trunk_bufs.get(icell, PackedFloat32Array())
			(
				buf
				. append_array(
					PackedFloat32Array(
						[
							sb.x.x,
							sb.y.x,
							sb.z.x,
							origin.x,
							sb.x.y,
							sb.y.y,
							sb.z.y,
							origin.y,
							sb.x.z,
							sb.y.z,
							sb.z.z,
							origin.z,
						]
					)
				)
			)
			trunk_bufs[icell] = buf
			var inst_scale := basis.x.length()
			var rw := r * inst_scale
			var hw := h * inst_scale
			var b := AABB(origin - Vector3(rw, 0.0, rw), Vector3(rw * 2.0, hw, rw * 2.0))
			if trunk_boxes.has(icell):
				trunk_boxes[icell] = (trunk_boxes[icell] as AABB).merge(b)
			else:
				trunk_boxes[icell] = b
	for old_cell: Vector2i in _trunk_shadow_nodes.keys():
		if not trunk_bufs.has(old_cell):
			_free_node_from(_trunk_shadow_nodes, old_cell)
	for icell: Vector2i in trunk_bufs:
		var tbuf: PackedFloat32Array = trunk_bufs[icell]
		var node: MultiMeshInstance3D = _trunk_shadow_nodes.get(icell)
		if node == null or not is_instance_valid(node):
			node = MultiMeshInstance3D.new()
			node.name = "%s_%d_%d" % [TRUNK_SHADOW_NODE_NAME, icell.x, icell.y]
			node.set_meta(PainterTrees.META, true)
			root.add_child(node)
			_trunk_shadow_nodes[icell] = node
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_custom_data = false
		mm.mesh = PainterTreeMeshes.trunk_shadow_mesh()
		mm.instance_count = tbuf.size() / 12
		MultiMeshCpu.set_buffer(mm, tbuf)
		node.multimesh = mm
		node.material_override = _shadow_proxy_material()
		node.custom_aabb = (trunk_boxes[icell] as AABB).grow(PainterTrees.BOUND_GROW)
		node.cast_shadow = (
			GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
			if trunk_shadow_active
			else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		)
		node.visible = trunk_shadow_active


## Evaluates camera zoom and toggles impostor vs live cell camera nodes, overview gating, and
## large-map (>= 250 m) orthographic tactical shadow diet (low-poly crown/bush shadow meshes with
## discard-free fast_material, 8-triangle tapered trunk shadow proxies replacing in-leaf limb
## ribbon shadows, and >= 48 m tactical small-solid shadow gating).
func update_zoom(
	trees_host: PainterTrees, camera: Camera3D, lod: float, fade_active: bool = false
) -> void:
	_bare = bool(trees_host.get("_bare"))
	_map_extent_m = map_extent_of(trees_host)
	var large_map := _map_extent_m >= ShadowCascades.OVERVIEW_LARGE_MAP_MIN_M
	if (
		enabled
		and large_map
		and _trunk_shadow_dirty
		and (trees_host.get("_batches") as Array).is_empty()
	):
		var tree_root: Node3D = trees_host.get("_root") as Node3D
		if tree_root != null and is_instance_valid(tree_root):
			_rebuild_trunk_shadows(trees_host, tree_root)
			_trunk_shadow_dirty = false
	var want := should_activate(camera, fade_active)
	var want_bushes := should_activate_bushes(camera, fade_active)
	var cull_bushes := should_fallback_cull_bushes(camera, fade_active)
	active = want
	bush_active = want_bushes
	bush_fallback_culled = cull_bushes
	for node: Variant in _cell_nodes.values():
		if is_instance_valid(node):
			(node as Node3D).visible = want
	for node: Variant in _bush_cell_nodes.values():
		if is_instance_valid(node):
			(node as Node3D).visible = want_bushes
	var is_ortho := camera != null and camera.projection == Camera3D.PROJECTION_ORTHOGONAL
	var drop_limb_shadows := want and is_ortho and camera.size >= WIDE_LIMB_SHADOW_CUTOFF_M
	var gate_overview := (
		not fade_active
		and PainterTreeFast.should_gate_overview_shadows(camera, overview_shadows_gated)
	)
	var thin_sparse := (
		gate_overview and PainterTreeFast.should_thin_sparse_shadows(camera, sparse_shadows_thinned)
	)
	var use_proxy := (
		want
		and gate_overview
		and not _shadow_proxy_nodes.is_empty()
		and PainterTreeFast.should_use_shadow_proxy(camera, shadow_proxy_active)
	)
	var use_tactical := enabled and large_map and is_ortho and not fade_active
	var use_trunk_proxy := (
		use_tactical and not _bare and not gate_overview and not _trunk_shadow_nodes.is_empty()
	)
	var drop_bare_limbs := (
		use_tactical
		and _bare
		and PainterTreeFast.should_drop_bare_limb_shadows(camera, bare_limbs_dropped)
	)
	var use_fast_limbs := PainterTreeFast.should_use_fast_limbs(
		enabled, is_ortho, _bare, fade_active
	)
	overview_shadows_gated = gate_overview
	sparse_shadows_thinned = thin_sparse
	shadow_proxy_active = use_proxy
	tactical_shadows_active = use_tactical
	trunk_shadow_active = use_trunk_proxy
	bare_limbs_dropped = drop_bare_limbs
	fast_limbs_active = use_fast_limbs
	_applied_bare = _bare
	var cells_dirty := _cells_shadow_dirty
	_cells_shadow_dirty = false
	for node: Variant in _shadow_proxy_nodes.values():
		if is_instance_valid(node):
			var gi := node as GeometryInstance3D
			gi.cast_shadow = (
				GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
				if use_proxy
				else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			)
			gi.visible = use_proxy
	for node: Variant in _trunk_shadow_nodes.values():
		if is_instance_valid(node):
			var tgi := node as GeometryInstance3D
			tgi.cast_shadow = (
				GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
				if use_trunk_proxy
				else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			)
			tgi.visible = use_trunk_proxy
	var mats := trees_host.materials()
	var full_mat: ShaderMaterial = mats[0] if not mats.is_empty() else null
	var limb_full: ShaderMaterial = mats[1] if mats.size() > 1 else null
	if use_fast_limbs and limb_full != null:
		if _fast_limb_mat == null:
			_fast_limb_mat = PainterTreeFast.make_limb_material(limb_full)
		PainterTreeFast.sync_limb_material(_fast_limb_mat, limb_full)
	var fast_mat: ShaderMaterial = trees_host.fast_material
	var use_fast_twin := gate_overview or use_tactical
	for cell: Vector2i in trees_host.cells:
		var c: Dictionary = trees_host.cells[cell]
		var nodes: Array = c["nodes"]
		if nodes.size() < 5:
			continue
		var swapped := want and _impostored_cells.has(cell)
		if is_instance_valid(nodes[0]):
			(nodes[0] as Node3D).visible = not swapped
		if nodes[1] != null and is_instance_valid(nodes[1]):
			var limb := nodes[1] as GeometryInstance3D
			var drop_limb := use_trunk_proxy or drop_bare_limbs
			if swapped:
				if drop_limb_shadows or drop_limb:
					limb.visible = false
					limb.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				else:
					limb.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
					limb.visible = true
			else:
				limb.cast_shadow = (
					GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
					if drop_limb
					else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
				)
				limb.visible = true
			PainterTreeFast.set_limb_material(nodes, use_fast_limbs, _fast_limb_mat, limb_full)
		for k in range(2, 5):
			if nodes[k] != null and is_instance_valid(nodes[k]):
				(nodes[k] as Node3D).visible = (
					false if swapped else PainterTrees.level_shown(lod, k - 2)
				)
		var tree_count: int = (c["keys"] as Dictionary).size()
		var cast_crown := (
			not (use_proxy and _impostored_cells.has(cell))
			and (not thin_sparse or tree_count >= PainterTreeFast.EXTREME_MIN_TREES_PER_CELL)
		)
		PainterTreeFast.set_shadow_twin_mesh_lod(nodes, false, use_tactical)
		PainterTreeFast.set_shadow_twin_state(nodes, cast_crown, use_fast_twin, fast_mat, full_mat)
	for bcell: Vector2i in trees_host.bush_cells:
		var bnodes: Array = trees_host.bush_cells[bcell]["nodes"]
		var bswapped := want_bushes and _impostored_bush_cells.has(bcell)
		var bhidden := bswapped or cull_bushes
		if not bnodes.is_empty() and is_instance_valid(bnodes[0]):
			(bnodes[0] as Node3D).visible = not bhidden
		for k in range(2, mini(bnodes.size(), 5)):
			if bnodes[k] != null and is_instance_valid(bnodes[k]):
				(bnodes[k] as Node3D).visible = (
					false if bhidden else PainterTrees.level_shown(lod, k - 2)
				)
		PainterTreeFast.set_shadow_twin_mesh_lod(bnodes, true, use_tactical)
		PainterTreeFast.set_shadow_twin_state(
			bnodes, not gate_overview, use_fast_twin, fast_mat, full_mat
		)
	var tree := Engine.get_main_loop() as SceneTree
	solids_shadow.update(tree, _map_extent_m, camera, fade_active or not enabled, cells_dirty)


## True when PainterTrees.take() must sync impostor/shadow-diet state immediately (impostored
## trees, or active large-map tactical/trunk shadow overrides for trees or bushes).
func needs_take_sync(bush: bool) -> bool:
	return (
		enabled
		and (
			(not bush and (has_any_atlas() or fast_limbs_active))
			or tactical_shadows_active
			or trunk_shadow_active
		)
	)


## True while any impostor, overview, tactical shadow, or small-solid shadow override is active so
## setting `enabled = false` still runs one cleanup update_zoom() pass instead of getting stuck.
func has_active_state() -> bool:
	return (
		active
		or bush_active
		or bush_fallback_culled
		or overview_shadows_gated
		or sparse_shadows_thinned
		or shadow_proxy_active
		or tactical_shadows_active
		or trunk_shadow_active
		or bare_limbs_dropped
		or fast_limbs_active
		or solids_shadow.active
	)


## Whether impostors should be active for `camera` (hysteresis, `fade_active`, `force_mode`).
func should_activate(camera: Camera3D, fade_active: bool = false) -> bool:
	if not enabled or _atlas_a == null or _impostored_cells.is_empty():
		return false
	if force_mode > 0:
		return true
	if force_mode < 0:
		return false
	if fade_active:
		return false
	if camera == null or camera.projection != Camera3D.PROJECTION_ORTHOGONAL:
		return false
	if active:
		return camera.size > SWAP_EXIT_SIZE
	return camera.size >= SWAP_ENTER_SIZE


## Whether bush overview impostors should be active for `camera` (6% hysteresis, suspended during
## authoring canopy fades; always false below 65.8 m to keep tabletop 18-60 m bushes live).
func should_activate_bushes(camera: Camera3D, fade_active: bool = false) -> bool:
	if not enabled or _atlas_a == null or _impostored_bush_cells.is_empty():
		return false
	if force_mode > 0:
		return true
	if force_mode < 0 or fade_active:
		return false
	if camera == null or camera.projection != Camera3D.PROJECTION_ORTHOGONAL:
		return false
	if bush_active:
		return camera.size > BUSH_SWAP_EXIT_M
	return camera.size >= BUSH_SWAP_ENTER_M


## Whether un-impostored live bushes should hide at wide overview (>= 140 m, 6% hysteresis).
func should_fallback_cull_bushes(camera: Camera3D, fade_active: bool = false) -> bool:
	if not enabled or force_mode < 0 or fade_active:
		return false
	if camera == null or camera.projection != Camera3D.PROJECTION_ORTHOGONAL:
		return false
	if bush_fallback_culled:
		return camera.size > BUSH_FALLBACK_CULL_EXIT_M
	return camera.size >= BUSH_FALLBACK_CULL_M


## True when camera zoom or `fade_active` changes impostor activation, bush overview state, or
## overview shadow-caster gating state so PainterTrees._on_frame() never skips an update.
func needs_zoom_update(camera: Camera3D, fade_active: bool = false) -> bool:
	var want := should_activate(camera, fade_active)
	if want != active:
		return true
	if should_activate_bushes(camera, fade_active) != bush_active:
		return true
	if should_fallback_cull_bushes(camera, fade_active) != bush_fallback_culled:
		return true
	var want_gate := (
		not fade_active
		and PainterTreeFast.should_gate_overview_shadows(camera, overview_shadows_gated)
	)
	if want_gate != overview_shadows_gated:
		return true
	var want_thin := (
		want_gate and PainterTreeFast.should_thin_sparse_shadows(camera, sparse_shadows_thinned)
	)
	if want_thin != sparse_shadows_thinned:
		return true
	var want_proxy := (
		want
		and want_gate
		and not _shadow_proxy_nodes.is_empty()
		and PainterTreeFast.should_use_shadow_proxy(camera, shadow_proxy_active)
	)
	if want_proxy != shadow_proxy_active:
		return true
	var large_map := _map_extent_m >= ShadowCascades.OVERVIEW_LARGE_MAP_MIN_M
	var is_ortho := camera != null and camera.projection == Camera3D.PROJECTION_ORTHOGONAL
	var want_tactical := enabled and large_map and is_ortho and not fade_active
	if want_tactical != tactical_shadows_active:
		return true
	if want_tactical and _cells_shadow_dirty:
		return true
	var want_trunk := (
		want_tactical and not _bare and not want_gate and not _trunk_shadow_nodes.is_empty()
	)
	if want_trunk != trunk_shadow_active or _bare != _applied_bare:
		return true
	var want_bare_drop := (
		want_tactical
		and _bare
		and PainterTreeFast.should_drop_bare_limb_shadows(camera, bare_limbs_dropped)
	)
	if want_bare_drop != bare_limbs_dropped:
		return true
	var want_fast_limbs := PainterTreeFast.should_use_fast_limbs(
		enabled, is_ortho, _bare, fade_active
	)
	if want_fast_limbs != fast_limbs_active or (want_fast_limbs and _cells_shadow_dirty):
		return true
	return solids_shadow.needs_update(_map_extent_m, camera, fade_active or not enabled)


## Number of impostored trees currently packed across all 64 m impostor cells.
func instance_count() -> int:
	return _sum_instances(_cell_nodes)


## Number of impostored bushes currently packed across all 64 m bush impostor cells.
func bush_instance_count() -> int:
	return _sum_instances(_bush_cell_nodes)


## Number of active 64 m frustum-cullable impostor MultiMesh cells.
func cell_count() -> int:
	return _cell_nodes.size()


## Number of active 64 m frustum-cullable bush impostor MultiMesh cells.
func bush_cell_count() -> int:
	return _bush_cell_nodes.size()


## Number of active 64 m crown shadow proxy MultiMesh cells and instances.
func shadow_proxy_cell_count() -> int:
	return _shadow_proxy_nodes.size()


func shadow_proxy_instance_count() -> int:
	return _sum_instances(_shadow_proxy_nodes)


## Number of active 64 m tapered trunk shadow proxy MultiMesh cells and instances.
func trunk_shadow_cell_count() -> int:
	return _trunk_shadow_nodes.size()


func trunk_shadow_instance_count() -> int:
	return _sum_instances(_trunk_shadow_nodes)


## The 64 m impostor cell nodes keyed by Vector2i (tests).
func cell_nodes() -> Dictionary:
	return _cell_nodes


## The 64 m bush impostor cell nodes keyed by Vector2i (tests).
func bush_cell_nodes() -> Dictionary:
	return _bush_cell_nodes


## The 64 m crown shadow proxy cell nodes keyed by Vector2i (tests).
func shadow_proxy_nodes() -> Dictionary:
	return _shadow_proxy_nodes


## The 64 m tapered trunk shadow proxy cell nodes keyed by Vector2i (tests).
func trunk_shadow_nodes() -> Dictionary:
	return _trunk_shadow_nodes


static func _sum_instances(node_map: Dictionary) -> int:
	var total := 0
	for node: Variant in node_map.values():
		if is_instance_valid(node) and (node as MultiMeshInstance3D).multimesh != null:
			total += (node as MultiMeshInstance3D).multimesh.instance_count
	return total


## VRAM used by the loaded G-buffer Texture2DArrays in megabytes.
func atlas_vram_mb() -> float:
	var layers := _images_a.size()
	var bytes_per_layer := PainterTreeImpostorBake.ATLAS_PX * PainterTreeImpostorBake.ATLAS_PX * 4
	return float(layers * 2 * bytes_per_layer) / 1048576.0


## Frees the scene nodes while keeping loaded atlases cached for reuse on reload.
func release_nodes() -> void:
	active = false
	bush_active = false
	bush_fallback_culled = false
	overview_shadows_gated = false
	sparse_shadows_thinned = false
	shadow_proxy_active = false
	tactical_shadows_active = false
	trunk_shadow_active = false
	bare_limbs_dropped = false
	fast_limbs_active = false
	_fast_limb_mat = null
	_applied_bare = false
	_map_extent_m = 0.0
	_trunk_shadow_dirty = true
	_cells_shadow_dirty = true
	_impostored_cells.clear()
	_impostored_bush_cells.clear()
	_needs_prepare = true
	_needs_prepare_bushes = true
	solids_shadow.release(Engine.get_main_loop() as SceneTree)
	_free_nodes()


func _free_node_from(node_map: Dictionary, icell: Vector2i) -> void:
	var node: Variant = node_map.get(icell)
	node_map.erase(icell)
	if is_instance_valid(node):
		var n := node as Node
		if n.get_parent() != null:
			n.get_parent().remove_child(n)
		n.free()


func _free_map(node_map: Dictionary) -> void:
	for icell: Vector2i in node_map.keys():
		_free_node_from(node_map, icell)


func _free_nodes() -> void:
	for node_map: Dictionary in [
		_cell_nodes, _bush_cell_nodes, _shadow_proxy_nodes, _trunk_shadow_nodes
	]:
		_free_map(node_map)


func _obtain_atlas(host: Node, species: String, bare: bool, use_cache: bool) -> Dictionary:
	var akey := _atlas_key(species, bare)
	if use_cache:
		var cached := _load_any_cache(species, bare, akey)
		if not cached.is_empty():
			return cached
	var rec := PainterTreeImpostorBake.bake_species(host, species, bare)
	if rec.is_empty():
		return {}
	_session_cache[akey] = rec
	if use_cache:
		PainterTreeImpostorBake.save_cached(rec)
	return rec


static func _load_any_cache(species: String, bare: bool, akey: String) -> Dictionary:
	if _session_cache.has(akey):
		return _session_cache[akey]
	var disk := PainterTreeImpostorBake.load_cached(species, bare)
	if not disk.is_empty():
		_session_cache[akey] = disk
	return disk


func _archetype_for(species: String, bare: bool) -> Dictionary:
	var want_bare := bare and not _species_is_conifer(species)
	return archetypes.get(_atlas_key(species, want_bare), {})


static func _species_is_conifer(species: String) -> bool:
	return not PainterTreeSpecies.is_bush(species) and PainterTreeSpecies.is_conifer(species)


static func _atlas_key(species: String, bare: bool) -> String:
	return "%s:%d" % [species, 1 if bare else 0]


static func _axis_scale(tree_len: float, arch_len: float) -> float:
	if arch_len <= 0.01 or tree_len <= 0.01:
		return 1.0
	return clampf(tree_len / arch_len, SCALE_MIN, SCALE_MAX)
