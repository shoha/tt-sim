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
const NODE_NAME := "PainterTreeImpostors"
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
## Whether overview shadow-caster gating (>= 140 m) is active (6% hysteresis).
var overview_shadows_gated := false
## Whether extreme-overview sparse-cell shadow thinning (>= 220 m) is active (6% hysteresis).
var sparse_shadows_thinned := false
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
var _bare := false
var _needs_prepare := true


## Clears the process-wide baked atlas cache (called by PainterStateReset between test scripts).
static func clear_cache() -> void:
	_session_cache.clear()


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
		if include_bare and not PainterTreeSpecies.is_conifer(sp):
			var rec_b := _obtain_atlas(host, sp, true, use_cache)
			if not rec_b.is_empty():
				add_baked(rec_b)
				stats[sp + "_bare"] = float(rec_b.get("bake_ms", 0.0))
	upload_atlases()
	_needs_prepare = false
	return stats


## Marks the species atlas check dirty after tree installs/removals or bare-season transitions.
func mark_dirty() -> void:
	_needs_prepare = true


## Lazily loads cached atlases (all cache hits at once) or bakes at most one missing species per
## frame on real GPU windows once wide zoom wants impostors. Strictly inert headless.
func prepare_for_camera(
	trees_host: PainterTrees, host: Node, camera: Camera3D, bare: bool, fade_active: bool
) -> bool:
	if not enabled or not _needs_prepare or host == null or not is_instance_valid(host):
		return false
	if trees_host.cells.is_empty():
		_needs_prepare = false
		return false
	var want_now := force_mode > 0
	if not want_now:
		if force_mode < 0 or fade_active:
			return false
		if camera == null or camera.projection != Camera3D.PROJECTION_ORTHOGONAL:
			return false
		want_now = camera.size > SWAP_EXIT_SIZE if active else camera.size >= SWAP_ENTER_SIZE
	if not want_now:
		return false

	var missing: Array[Array] = []
	var seen := {}
	for cell: Vector2i in trees_host.cells:
		for key: Vector3i in trees_host.cells[cell]["keys"]:
			var t: Dictionary = trees_host.trees[key]
			var sp := str(t["species"])
			var want_bare := bare and not PainterTreeSpecies.is_conifer(sp)
			var akey := _atlas_key(sp, want_bare)
			if seen.has(akey) or archetypes.has(akey):
				continue
			seen[akey] = true
			missing.append([sp, want_bare, akey])

	if missing.is_empty():
		_needs_prepare = false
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
			_needs_prepare = false
	elif still_missing.is_empty() or not can_gpu:
		_needs_prepare = false

	if added:
		upload_atlases()
	return added


## Whether `species` has a baked atlas for season `bare` (conifers reuse their in-leaf atlas;
## deciduous species in bare winter strictly require their bare atlas).
func has_atlas(species: String, bare: bool) -> bool:
	return not _archetype_for(species, bare).is_empty()


## Whether at least one atlas layer has been uploaded.
func has_any_atlas() -> bool:
	return _atlas_a != null


## Rebuilds the 64 m frustum-cullable impostor MultiMesh cells from `trees_host`'s current trees.
func rebuild(trees_host: PainterTrees, root: Node3D, bare: bool) -> void:
	_bare = bare
	_impostored_cells.clear()
	if not enabled or _atlas_a == null or root == null or not is_instance_valid(root):
		_free_nodes()
		return
	rebuild_count += 1
	if material == null and not trees_host.materials().is_empty():
		ensure_material(trees_host.materials()[0])
	var held: Dictionary = trees_host.get("_held")
	# Partition impostored trees into 64 m frustum-cullable world cells.
	var cell_bufs: Dictionary = {}
	var cell_boxes: Dictionary = {}
	for cell: Vector2i in trees_host.cells:
		var c: Dictionary = trees_host.cells[cell]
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
		_impostored_cells[cell] = true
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

	if cell_bufs.is_empty():
		_free_nodes()
		return
	for old_cell: Vector2i in _cell_nodes.keys():
		if not cell_bufs.has(old_cell):
			_free_cell_node(old_cell)
	for icell: Vector2i in cell_bufs:
		var buf: PackedFloat32Array = cell_bufs[icell]
		var node: MultiMeshInstance3D = _cell_nodes.get(icell)
		if node == null or not is_instance_valid(node):
			node = MultiMeshInstance3D.new()
			node.name = "%s_%d_%d" % [NODE_NAME, icell.x, icell.y]
			node.set_meta(PainterTrees.META, true)
			node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			root.add_child(node)
			_cell_nodes[icell] = node
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_custom_data = true
		mm.mesh = quad_mesh()
		mm.instance_count = buf.size() / 16
		MultiMeshCpu.set_buffer(mm, buf)
		node.multimesh = mm
		node.material_override = material
		node.custom_aabb = (cell_boxes[icell] as AABB).grow(PainterTrees.BOUND_GROW)
		node.visible = active


## Evaluates camera zoom and toggles impostor vs live cell camera nodes (shadows stay intact;
## at wide overview zoom >= WIDE_LIMB_SHADOW_CUTOFF_M sub-pixel limb shadows drop while crown
## shadow twins remain active; at >= PainterTreeFast.OVERVIEW_SHADOW_ENTER_M sub-pixel bush
## shadows drop, retained crown twins use discard-free fast_material, and solitary 1-tree cells
## thin out past EXTREME_SHADOW_THIN_M).
func update_zoom(
	trees_host: PainterTrees, camera: Camera3D, lod: float, fade_active: bool = false
) -> void:
	var want := should_activate(camera, fade_active)
	active = want
	for node: Variant in _cell_nodes.values():
		if is_instance_valid(node):
			(node as Node3D).visible = want
	var drop_limb_shadows := (
		want
		and camera != null
		and camera.projection == Camera3D.PROJECTION_ORTHOGONAL
		and camera.size >= WIDE_LIMB_SHADOW_CUTOFF_M
	)
	var gate_overview := (
		not fade_active
		and PainterTreeFast.should_gate_overview_shadows(camera, overview_shadows_gated)
	)
	var thin_sparse := (
		gate_overview and PainterTreeFast.should_thin_sparse_shadows(camera, sparse_shadows_thinned)
	)
	overview_shadows_gated = gate_overview
	sparse_shadows_thinned = thin_sparse
	var full_mat: ShaderMaterial = (
		trees_host.materials()[0] if not trees_host.materials().is_empty() else null
	)
	var fast_mat: ShaderMaterial = trees_host.fast_material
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
			if swapped:
				if drop_limb_shadows:
					limb.visible = false
					limb.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				else:
					limb.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
					limb.visible = true
			else:
				limb.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
				limb.visible = true
		for k in range(2, 5):
			if nodes[k] != null and is_instance_valid(nodes[k]):
				(nodes[k] as Node3D).visible = (
					false if swapped else PainterTrees.level_shown(lod, k - 2)
				)
		var tree_count: int = (c["keys"] as Dictionary).size()
		var cast_crown := (
			not thin_sparse or tree_count >= PainterTreeFast.EXTREME_MIN_TREES_PER_CELL
		)
		PainterTreeFast.set_shadow_twin_state(nodes, cast_crown, gate_overview, fast_mat, full_mat)
	for bcell: Vector2i in trees_host.bush_cells:
		var bnodes: Array = trees_host.bush_cells[bcell]["nodes"]
		PainterTreeFast.set_shadow_twin_state(
			bnodes, not gate_overview, gate_overview, fast_mat, full_mat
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


## True when camera zoom or `fade_active` changes impostor activation or overview shadow-caster
## gating state so PainterTrees._on_frame() never skips fade suspension on a steady zoom.
func needs_zoom_update(camera: Camera3D, fade_active: bool = false) -> bool:
	if should_activate(camera, fade_active) != active:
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
	return want_thin != sparse_shadows_thinned


## Number of impostored trees currently packed across all 64 m impostor cells.
func instance_count() -> int:
	var total := 0
	for node: Variant in _cell_nodes.values():
		if is_instance_valid(node) and (node as MultiMeshInstance3D).multimesh != null:
			total += (node as MultiMeshInstance3D).multimesh.instance_count
	return total


## Number of active 64 m frustum-cullable impostor MultiMesh cells.
func cell_count() -> int:
	return _cell_nodes.size()


## The 64 m impostor cell nodes keyed by Vector2i (tests).
func cell_nodes() -> Dictionary:
	return _cell_nodes


## VRAM used by the loaded G-buffer Texture2DArrays in megabytes.
func atlas_vram_mb() -> float:
	var layers := _images_a.size()
	var bytes_per_layer := PainterTreeImpostorBake.ATLAS_PX * PainterTreeImpostorBake.ATLAS_PX * 4
	return float(layers * 2 * bytes_per_layer) / 1048576.0


## Frees the scene nodes while keeping loaded atlases cached for reuse on reload.
func release_nodes() -> void:
	active = false
	overview_shadows_gated = false
	sparse_shadows_thinned = false
	_impostored_cells.clear()
	_needs_prepare = true
	_free_nodes()


func _free_cell_node(icell: Vector2i) -> void:
	var node: Variant = _cell_nodes.get(icell)
	_cell_nodes.erase(icell)
	if is_instance_valid(node):
		var n := node as Node
		if n.get_parent() != null:
			n.get_parent().remove_child(n)
		n.free()


func _free_nodes() -> void:
	for icell: Vector2i in _cell_nodes.keys():
		_free_cell_node(icell)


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
	var want_bare := bare and not PainterTreeSpecies.is_conifer(species)
	return archetypes.get(_atlas_key(species, want_bare), {})


static func _atlas_key(species: String, bare: bool) -> String:
	return "%s:%d" % [species, 1 if bare else 0]


static func _axis_scale(tree_len: float, arch_len: float) -> float:
	if arch_len <= 0.01 or tree_len <= 0.01:
		return 1.0
	return clampf(tree_len / arch_len, SCALE_MIN, SCALE_MAX)
