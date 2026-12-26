class_name PainterOcclusionCollector
extends RefCounted

## Dirty-cell solid-node spatial index, per-tree cache, and mesh body/foot caches for
## PainterOcclusion. Avoids walking thousands of non-solid foliage children on every scatter edit
## while preserving 100% accuracy on in-place MultiMesh.set_instance_transform() mutations
## (ScatterHide) and cold full rebuilds.

## Scatter MultiMesh node id -> [to_world, mm_id, mesh_id, marks, inst_count, sites, buffer].
var held: Dictionary = {}
## True when every registered solid MultiMesh must compare mm.buffer on the next collect.
var check_buffers := true
## True when the current pass modified tree or solid site lists (lets PainterDabs skip sync).
var sites_changed := true

var _bodies: Dictionary = {}
var _soups: Dictionary = {}
var _feet: Dictionary = {}
var _trunks: Dictionary = {}
var _held_trees: Dictionary = {}
var _tree_marks: Array = []
var _tree_marks_flat := PackedFloat32Array()
var _tree_sites: Array = []
var _tree_count := 0
var _tree_rev_built := -1
var _tree_sites_mode := false
var _solid_nodes: Dictionary = {}
var _solid_cells: Dictionary = {}
var _solid_unkeyed: Dictionary = {}
var _dirty_solid_nids: Dictionary = {}
var _solids_meshes_sig: Dictionary = {}
var _solids_index_dirty := true
var _solid_marks: Array = []
var _solid_marks_flat := PackedFloat32Array()
var _solid_sites: Array = []
var _solid_count := 0
var _solids_cache_valid := false


## Drops all cached mesh data, tree caches, solid indices, and held node snapshots.
func clear() -> void:
	_bodies.clear()
	_soups.clear()
	_feet.clear()
	_trunks.clear()
	held.clear()
	_held_trees.clear()
	_tree_marks = []
	_tree_marks_flat = PackedFloat32Array()
	_tree_sites = []
	_tree_count = 0
	_tree_rev_built = -1
	_solid_nodes.clear()
	_solid_cells.clear()
	_solid_unkeyed.clear()
	_dirty_solid_nids.clear()
	_solids_meshes_sig.clear()
	_solids_index_dirty = true
	_solid_marks = []
	_solid_marks_flat = PackedFloat32Array()
	_solid_sites = []
	_solid_count = 0
	_solids_cache_valid = false
	check_buffers = true
	sites_changed = true


## Clears mode-dependent caches when switching between authored terrain (all_sites) and GLB maps.
func reset_for_mode_change() -> void:
	held.clear()
	_held_trees.clear()
	_tree_marks_flat = PackedFloat32Array()
	_solid_marks_flat = PackedFloat32Array()
	_tree_rev_built = -1
	_solids_cache_valid = false
	sites_changed = true


## Marks the solid-node spatial index dirty so the next collect rescans scatter children once.
func mark_index_dirty() -> void:
	_solids_index_dirty = true


## Resets per-pass change tracking before collecting trees and solids.
func begin_pass() -> void:
	sites_changed = false


## Clears per-rebuild dirty flags after a collect pass finishes.
func finish_pass() -> void:
	check_buffers = false
	_dirty_solid_nids.clear()


## Concatenates cached flat tree & solid marks with newly collected structure marks in O(memcpy).
func packed_marks(struct_marks: Array) -> PackedFloat32Array:
	var sf := (
		WaterBodiesNative.pack_occlusion_marks(struct_marks)
		if not struct_marks.is_empty()
		else PackedFloat32Array()
	)
	if _solid_marks_flat.is_empty() and sf.is_empty():
		return _tree_marks_flat
	if _tree_marks_flat.is_empty() and _solid_marks_flat.is_empty():
		return sf
	var out := _tree_marks_flat.duplicate()
	if not _solid_marks_flat.is_empty():
		out.append_array(_solid_marks_flat)
	if not sf.is_empty():
		out.append_array(sf)
	return out


## Marks solid MultiMesh nodes in `scatter` whose render cells overlap `cells` for buffer recheck.
func mark_dirty_cells(scatter: Node, cells: Array) -> void:
	var sid := scatter.get_instance_id()
	var by_cell: Dictionary = _solid_cells.get(sid, {})
	if not by_cell.is_empty():
		var rf := maxi(1, int(scatter.get("render_cell_factor")))
		var sf := maxi(rf, int(scatter.get("solid_render_cell_factor")))
		for c_var: Variant in cells:
			var c: Vector2i = c_var
			var rc := ScatterChunker.render_cell_for(c, rf)
			for nid: int in by_cell.get(rc, {}):
				_dirty_solid_nids[nid] = true
			if sf != rf:
				var sc := ScatterChunker.render_cell_for(c, sf)
				for nid: int in by_cell.get(sc, {}):
					_dirty_solid_nids[nid] = true
	for nid: int in _solid_unkeyed.get(sid, {}):
		_dirty_solid_nids[nid] = true


## Marks solid cells overlapping terrain sample `rect` dirty (or all buffers when `rect` is empty).
func mark_ground_edited(map: Node3D, scatters: Array, rect: Rect2i) -> void:
	if not rect.has_area() or _solids_index_dirty or map == null:
		check_buffers = true
		return
	var terrain := map.get_node_or_null(^"AuthoredTerrain") as AuthoredTerrain
	var doc := terrain.document if terrain != null else null
	if doc == null:
		check_buffers = true
		return
	var lo := doc.sample_to_world(Vector2(rect.position))
	var hi := doc.sample_to_world(Vector2(rect.end))
	var cs := ScatterChunker.CHUNK_SIZE_WORLD_UNITS
	var cx0 := floori(lo.x / cs) - 1
	var cz0 := floori(lo.y / cs) - 1
	var cx1 := floori(hi.x / cs) + 1
	var cz1 := floori(hi.y / cs) + 1
	var cells: Array[Vector2i] = []
	for cz in range(cz0, cz1 + 1):
		for cx in range(cx0, cx1 + 1):
			cells.append(Vector2i(cx, cz))
	for scatter: Node in scatters:
		if is_instance_valid(scatter):
			mark_dirty_cells(scatter, cells)


## Handles `cells_applied` on `scatter`: dirty-cell narrow check for non-empty cell lists, else
## full registered-solid buffer check (e.g. empty-array ScatterHide / AuthoredFieldPlants).
func on_cells_applied(cells: Variant, scatter: Node) -> void:
	if (
		cells is Array
		and not (cells as Array).is_empty()
		and is_instance_valid(scatter)
		and scatter is AuthoredScatter
		and not _solids_index_dirty
	):
		mark_dirty_cells(scatter, cells as Array)
	else:
		check_buffers = true


## Incrementally indexes a newly entered scatter child subtree.
func on_child_entered(scatter: Node, node: Node, meshes: Dictionary) -> void:
	if _solids_index_dirty or meshes.is_empty() or not is_instance_valid(scatter):
		return
	_index_solid_subtree(scatter.get_instance_id(), node, meshes, true)


## Incrementally unindexes an exiting scatter child subtree.
func on_child_exiting(scatter: Node, node: Node) -> void:
	if not is_instance_valid(scatter):
		return
	_unindex_solid_subtree(scatter.get_instance_id(), node)


## Parses `_c<x>_<z>` (with optional `_grow<n>`) from a scatter MultiMeshInstance3D node name.
static func cell_from_name(node_name: String) -> Variant:
	var c_at := node_name.rfind("_c")
	if c_at < 0:
		return null
	var tail := node_name.substr(c_at + 2)
	var grow_at := tail.find("_grow")
	if grow_at >= 0:
		tail = tail.substr(0, grow_at)
	var sep := tail.find("_")
	if sep <= 0 or sep >= tail.length() - 1:
		return null
	var xs := tail.substr(0, sep)
	var zs := tail.substr(sep + 1)
	if not xs.is_valid_int() or not zs.is_valid_int():
		return null
	return Vector2i(xs.to_int(), zs.to_int())


## Collects painted trees and bushes into `marks` / `sites`, returning the tree count. Uses the
## per-Vector3i cache so unchanged rebuilds take O(1) and tree edits compute only changed keys.
func collect_trees(
	host: PainterTrees, rev_trees: int, all_sites: bool, marks: Array, sites: Array
) -> int:
	if host == null:
		return 0
	var trees: Dictionary = host.trees
	if (
		_tree_rev_built == rev_trees
		and _tree_sites_mode == all_sites
		and trees.size() == _held_trees.size()
	):
		if not _tree_marks.is_empty():
			marks.append_array(_tree_marks)
		if not _tree_sites.is_empty():
			sites.append_array(_tree_sites)
		return _tree_count
	var next_held := {}
	var t_marks: Array = []
	var t_sites: Array = []
	for key: Vector3i in trees:
		var t: Dictionary = trees[key]
		var p: Vector3 = t["pos"]
		var basis: Basis = t.get("basis", Basis.IDENTITY)
		var d: Dictionary = t["d"]
		var is_bush := bool(t["bush"])
		var prev: Variant = _held_trees.get(key)
		if (
			prev is Array
			and (prev as Array)[0] == p
			and (prev as Array)[1] == basis
			and (prev as Array)[2] == d
			and bool((prev as Array)[3]) == is_bush
		):
			next_held[key] = prev
			var pm: Array = (prev as Array)[4]
			var ps: Array = (prev as Array)[5]
			if not pm.is_empty():
				t_marks.append_array(pm)
			if not ps.is_empty():
				t_sites.append_array(ps)
			continue
		var om: Array = []
		var os: Array = []
		var inst_scale := basis.x.length()
		var box: AABB = d["aabb"]
		var half := maxf(box.size.x, box.size.z) * 0.5 * inst_scale
		var mid := basis * box.get_center()
		if is_bush:
			append_bush(om, all_sites, p.x + mid.x, p.z + mid.z, half)
		else:
			var foot: Vector3 = d.get("foot", Vector3.ZERO)
			var foot_off := basis * Vector3(foot.x, 0.0, foot.y)
			append_tree(
				om,
				os,
				all_sites,
				Vector3(p.x + foot_off.x, p.y, p.z + foot_off.z),
				Vector3(p.x + mid.x, p.y, p.z + mid.z),
				half,
				box.size.y * inst_scale,
				foot.z * inst_scale
			)
		next_held[key] = [p, basis, d, is_bush, om, os]
		if not om.is_empty():
			t_marks.append_array(om)
		if not os.is_empty():
			t_sites.append_array(os)
	_held_trees = next_held
	_tree_marks = t_marks
	_tree_marks_flat = (
		WaterBodiesNative.pack_occlusion_marks(t_marks)
		if not t_marks.is_empty()
		else PackedFloat32Array()
	)
	_tree_sites = t_sites
	_tree_count = trees.size()
	_tree_rev_built = rev_trees
	_tree_sites_mode = all_sites
	sites_changed = true
	if not t_marks.is_empty():
		marks.append_array(t_marks)
	if not t_sites.is_empty():
		sites.append_array(t_sites)
	return _tree_count


## Collects scatter solid footprints and sites, returning the solid instance count.
func collect_solids(
	scatters: Array, meshes: Dictionary, all_sites: bool, moving: bool, marks: Array, sites: Array
) -> int:
	if meshes.is_empty():
		if not _solid_sites.is_empty() or not _solid_marks.is_empty():
			sites_changed = true
		held.clear()
		_solid_marks = []
		_solid_marks_flat = PackedFloat32Array()
		_solid_sites = []
		_solid_count = 0
		_solids_cache_valid = false
		return 0
	if _solids_index_dirty or meshes != _solids_meshes_sig:
		_rebuild_solid_index(scatters, meshes)
		_solids_cache_valid = false
	if held.is_empty():
		_solids_cache_valid = false
	var total_reg := 0
	for nmap: Dictionary in _solid_nodes.values():
		total_reg += nmap.size()
	var full_check := held.is_empty() or check_buffers or moving or held.size() != total_reg
	var changed := not _solids_cache_valid
	if full_check:
		var next_held := {}
		for sid: int in _solid_nodes:
			var nmap: Dictionary = _solid_nodes[sid]
			for nid: int in nmap:
				var mmi: MultiMeshInstance3D = nmap[nid]
				if not is_instance_valid(mmi):
					continue
				if _sync_solid_mmi(mmi, nid, meshes, all_sites, true, next_held):
					changed = true
		if next_held.size() != held.size():
			changed = true
		held = next_held
	elif not _dirty_solid_nids.is_empty():
		for nid: int in _dirty_solid_nids:
			var mmi: MultiMeshInstance3D = null
			for nmap: Dictionary in _solid_nodes.values():
				if nmap.has(nid):
					mmi = nmap[nid]
					break
			if mmi == null or not is_instance_valid(mmi):
				if held.erase(nid):
					changed = true
				continue
			if _sync_solid_mmi(mmi, nid, meshes, all_sites, true, held):
				changed = true
	if changed:
		var sm: Array = []
		var ss: Array = []
		var sc := 0
		for was: Array in held.values():
			if not (was[3] as Array).is_empty():
				sm.append_array(was[3])
			if not (was[5] as Array).is_empty():
				ss.append_array(was[5])
			sc += int(was[4])
		_solid_marks = sm
		_solid_marks_flat = (
			WaterBodiesNative.pack_occlusion_marks(sm)
			if not sm.is_empty()
			else PackedFloat32Array()
		)
		_solid_sites = ss
		_solid_count = sc
		_solids_cache_valid = true
		sites_changed = true
	if not _solid_marks.is_empty():
		marks.append_array(_solid_marks)
	if not _solid_sites.is_empty():
		sites.append_array(_solid_sites)
	return _solid_count


## Number of registered solid MultiMeshInstance3D nodes across all tracked scatters (tests).
func registered_solid_count() -> int:
	var n := 0
	for nmap: Dictionary in _solid_nodes.values():
		n += nmap.size()
	return n


## Number of currently queued dirty solid node IDs awaiting the next rebuild (tests).
func dirty_solid_count() -> int:
	return _dirty_solid_nids.size()


func _index_solid_subtree(sid: int, node: Node, meshes: Dictionary, mark_dirty: bool) -> void:
	if node is MultiMeshInstance3D:
		var mmi := node as MultiMeshInstance3D
		var mm := mmi.multimesh
		if mm != null and mm.mesh != null and meshes.has(mm.mesh.get_instance_id()):
			var nid := mmi.get_instance_id()
			(_solid_nodes.get_or_add(sid, {}) as Dictionary)[nid] = mmi
			var cell: Variant = cell_from_name(String(mmi.name))
			if cell is Vector2i:
				var cmap: Dictionary = _solid_cells.get_or_add(sid, {})
				(cmap.get_or_add(cell, {}) as Dictionary)[nid] = true
			else:
				(_solid_unkeyed.get_or_add(sid, {}) as Dictionary)[nid] = true
			if mark_dirty:
				_dirty_solid_nids[nid] = true
	for child: Node in node.get_children():
		_index_solid_subtree(sid, child, meshes, mark_dirty)


func _unindex_solid_subtree(sid: int, node: Node) -> void:
	if node is MultiMeshInstance3D:
		var nid := node.get_instance_id()
		var was_indexed := false
		if _solid_nodes.has(sid):
			was_indexed = (_solid_nodes[sid] as Dictionary).erase(nid)
		if _solid_unkeyed.has(sid):
			(_solid_unkeyed[sid] as Dictionary).erase(nid)
		var name_str := String(node.name)
		var is_growing := name_str.contains(AuthoredScatter.GROWING_INFIX)
		var cell: Variant = cell_from_name(name_str)
		if cell is Vector2i and _solid_cells.has(sid):
			var cmap: Dictionary = _solid_cells[sid]
			if cmap.has(cell):
				var bucket: Dictionary = cmap[cell]
				var had_in_cell := bucket.erase(nid)
				if had_in_cell or is_growing:
					for sib_id: int in bucket:
						_dirty_solid_nids[sib_id] = true
		elif (was_indexed or is_growing) and _solid_unkeyed.has(sid):
			for sib_id: int in _solid_unkeyed[sid]:
				_dirty_solid_nids[sib_id] = true
		_dirty_solid_nids.erase(nid)
		if held.erase(nid):
			_solids_cache_valid = false
	for child: Node in node.get_children():
		_unindex_solid_subtree(sid, child)


func _rebuild_solid_index(scatters: Array, meshes: Dictionary) -> void:
	_solid_nodes.clear()
	_solid_cells.clear()
	_solid_unkeyed.clear()
	for scatter: Node in scatters:
		if not is_instance_valid(scatter):
			continue
		var sid := scatter.get_instance_id()
		for child: Node in scatter.get_children():
			_index_solid_subtree(sid, child, meshes, false)
	_solids_meshes_sig = meshes.duplicate()
	_solids_index_dirty = false


func _sync_solid_mmi(
	mmi: MultiMeshInstance3D,
	nid: int,
	meshes: Dictionary,
	all_sites: bool,
	check_buf: bool,
	target: Dictionary
) -> bool:
	var mm := mmi.multimesh
	if mm == null or mm.mesh == null or not meshes.has(mm.mesh.get_instance_id()):
		return target.erase(nid)
	var id := mm.mesh.get_instance_id()
	var mm_id := mm.get_instance_id()
	var inst_n := mm.instance_count
	var to_world := mmi.global_transform
	var was: Array = held.get(nid, [])
	var same: bool = (
		not was.is_empty()
		and was[0] == to_world
		and was[1] == mm_id
		and was[2] == id
		and int(was[4]) == inst_n
	)
	var buffer := PackedFloat32Array()
	if same and check_buf:
		buffer = mm.buffer
		same = not (was[6] as PackedFloat32Array).is_empty() and was[6] == buffer
	if not same:
		if buffer.is_empty():
			buffer = mm.buffer
		var own_sites: Array = []
		var own := solids_of(mm, to_world, bool(meshes[id]), all_sites, own_sites, buffer)
		was = [to_world, mm_id, id, own, inst_n, own_sites, buffer]
		target[nid] = was
		return true
	target[nid] = was
	return false


## Decodes instance `index` from a `MultiMesh.TRANSFORM_3D` CPU buffer (`stride` floats/instance).
static func transform_from_buffer(
	buffer: PackedFloat32Array, index: int, stride: int
) -> Transform3D:
	var o := index * stride
	return Transform3D(
		Basis(
			Vector3(buffer[o], buffer[o + 4], buffer[o + 8]),
			Vector3(buffer[o + 1], buffer[o + 5], buffer[o + 9]),
			Vector3(buffer[o + 2], buffer[o + 6], buffer[o + 10]),
		),
		Vector3(buffer[o + 3], buffer[o + 7], buffer[o + 11]),
	)


## Marks and sites of one scatter MultiMesh with per-mesh invariants hoisted outside the loop.
## Reads transforms directly from `buffer` (already CPU-cached via MultiMeshCpu / mm.buffer) when
## its layout matches `mm`, avoiding per-instance `get_instance_transform()` calls on cold collect.
func solids_of(
	mm: MultiMesh,
	to_world: Transform3D,
	leafy: bool,
	all_sites: bool,
	sites: Array,
	buffer: PackedFloat32Array = PackedFloat32Array()
) -> Array:
	var out: Array = []
	var mesh := mm.mesh
	var id := mesh.get_instance_id()
	var box := mesh.get_aabb()
	if not _bodies.has(id):
		_bodies[id] = PainterBodies.islands(mesh)
	var bodies: Array[AABB] = _bodies[id]
	var nb := bodies.size()
	var b_centers := PackedVector3Array()
	var b_halfs := PackedVector3Array()
	b_centers.resize(nb)
	b_halfs.resize(nb)
	var b_feet: Array = []
	b_feet.resize(nb)
	for b in nb:
		var body := bodies[b]
		b_centers[b] = body.get_center()
		b_halfs[b] = body.size * 0.5
		if all_sites:
			b_feet[b] = _feet_of(mesh, b, body)
	var is_ident := to_world == Transform3D.IDENTITY
	var aspect := PainterSites.ASPECT
	var min_m := PainterSites.MIN_M
	var up_k := PainterSites.UP
	var bx_sz := box.size
	var inst_n := mm.instance_count
	var stride := 12 + (4 if mm.use_colors else 0) + (4 if mm.use_custom_data else 0)
	var use_buf := (
		mm.transform_format == MultiMesh.TRANSFORM_3D
		and inst_n > 0
		and buffer.size() == inst_n * stride
	)
	for i in inst_n:
		var raw_xf := (
			transform_from_buffer(buffer, i, stride) if use_buf else mm.get_instance_transform(i)
		)
		var xf := raw_xf if is_ident else to_world * raw_xf
		var bx := xf.basis.x
		var by := xf.basis.y
		var bz := xf.basis.z
		var sx := bx.length()
		var sy := by.length()
		var sz := bz.length()
		var whole_x := bx_sz.x * sx * 0.5
		var whole_z := bx_sz.z * sz * 0.5
		var height := bx_sz.y * sy
		if (
			leafy
			or (
				height > PainterOcclusion.TREE_M
				and height > PainterOcclusion.TREE_SLENDER * maxf(whole_x, whole_z)
			)
		):
			if not _trunks.has(id):
				_trunks[id] = PainterBodies.trunk_of(mesh)
			var ring: Vector3 = _trunks[id]
			var at := xf * Vector3(ring.x, box.position.y, ring.y)
			append_tree(
				out,
				sites,
				all_sites,
				at,
				xf * box.get_center(),
				maxf(whole_x, whole_z),
				height,
				ring.z * sqrt(sx * sz)
			)
			continue
		var yaw := atan2(bx.z, bx.x)
		var upright := by.y > 0.98 * sy
		var plan_s := sqrt(sx * sz)
		for b in nb:
			var bh := b_halfs[b]
			var hx := bh.x * sx
			var hy := bh.y * sy
			var hz := bh.z * sz
			var c := xf * b_centers[b]
			if all_sites:
				var narrow := minf(hx, hz)
				var r := narrow if maxf(hx, hz) > aspect * narrow else sqrt(hx * hz)
				if r >= min_m:
					var at_y := c.y - 0.5 * hy
					var up_m := 0.5 * hy + up_k * r
					var foot: PackedFloat32Array = b_feet[b]
					if foot.is_empty():
						sites.append([c.x, c.z, r, at_y, up_m])
					else:
						(
							sites
							. append(
								[
									c.x,
									c.z,
									r,
									at_y,
									up_m,
									yaw,
									plan_s,
									at_y - 0.5 * hy,
									2.0 * hy,
									upright,
									foot,
								]
							)
						)
				continue
			var foot_glb := PackedFloat32Array()
			if PainterSites.site_radius(Vector2(hx, hz), false) > 0.0:
				foot_glb = _feet_of(mesh, b, bodies[b])
			append_solid(
				out,
				sites,
				false,
				c,
				yaw,
				Vector3(hx, hy, hz),
				foot_glb,
				Vector2(plan_s, 1.0 if upright else 0.0)
			)
	return out


## Appends one scatter solid body as a site (authored terrain / small stone) or rounded box mark.
static func append_solid(
	marks: Array,
	sites: Array,
	sites_only: bool,
	c: Vector3,
	yaw: float,
	half3: Vector3,
	sections := PackedFloat32Array(),
	stand := Vector2.ONE
) -> void:
	var half := Vector2(half3.x, half3.z)
	var corner := minf(half.x, half.y)
	if sites_only or PainterSites.holds(half):
		var r := PainterSites.site_radius(half, sites_only)
		if r > 0.0:
			var at_y := c.y - 0.5 * half3.y
			var up_m := 0.5 * half3.y + PainterSites.UP * r
			if sections.is_empty():
				sites.append([c.x, c.z, r, at_y, up_m])
			else:
				var measured := [
					c.x,
					c.z,
					r,
					at_y,
					up_m,
					yaw,
					stand.x,
					at_y - 0.5 * half3.y,
					2.0 * half3.y,
					stand.y > 0.5,
					sections,
				]
				sites.append(measured)
		return
	var reach := PainterOcclusion.solid_reach(half)
	if corner + reach.x < 0.5 * PainterOcclusion.TEXEL_M:
		return
	var up := 0.5 * half3.y + reach.x
	var foot := Vector2((c.y - 0.5 * half3.y) / up, 1.0 / up)
	marks.append(PainterOcclusion.box(c.x, c.z, yaw, half, Vector2(reach.y, reach.x), corner, foot))


## Appends one tree's trunk site and canopy macro-AO pool (authored) or GLB crown/seam discs.
static func append_tree(
	marks: Array,
	sites: Array,
	sites_only: bool,
	foot: Vector3,
	crown: Vector3,
	half: float,
	height: float,
	trunk_r: float
) -> void:
	if sites_only:
		var r := trunk_r if trunk_r > 0.0 else PainterOcclusion.TRUNK_SHARE * height
		sites.append(PainterSites.trunk(foot.x, foot.z, r, foot.y))
		if (
			half >= PainterOcclusion.CANOPY_POOL_MIN_HALF_M
			and height >= PainterOcclusion.CANOPY_POOL_MIN_HEIGHT_M
		):
			var dome_r := minf(
				half * PainterOcclusion.CANOPY_POOL_RADIUS_SCALE + 0.35,
				PainterOcclusion.CANOPY_POOL_MAX_RADIUS_M
			)
			marks.append(
				PainterOcclusion.disc(
					PainterOcclusion.POOL_CH,
					(foot.x + crown.x) * 0.5,
					(foot.z + crown.z) * 0.5,
					dome_r,
					PainterOcclusion.CANOPY_POOL_WEIGHT
				)
			)
		return
	marks.append(
		PainterOcclusion.disc(
			PainterOcclusion.POOL_CH,
			(foot.x + crown.x) * 0.5,
			(foot.z + crown.z) * 0.5,
			half * 0.5 + 0.5
		)
	)
	marks.append(
		PainterOcclusion.disc(
			PainterOcclusion.CORE_CH, foot.x, foot.z, PainterOcclusion.trunk_seam(height)
		)
	)


## Appends a painted bush's GLB pool and seam discs (no-op on authored terrain).
static func append_bush(marks: Array, sites_only: bool, x: float, z: float, half: float) -> void:
	if sites_only:
		return
	marks.append(PainterOcclusion.disc(PainterOcclusion.POOL_CH, x, z, half * 1.35))
	marks.append(PainterOcclusion.disc(PainterOcclusion.CORE_CH, x, z, half * 0.95))


func _feet_of(mesh: Mesh, b: int, body: AABB) -> PackedFloat32Array:
	var id := mesh.get_instance_id()
	if not _feet.has(id):
		_feet[id] = {}
	var known: Dictionary = _feet[id]
	if known.has(b):
		return known[b]
	if not _soups.has(id):
		_soups[id] = PainterBodies.soup(mesh)
	var soup: PackedVector3Array = _soups[id]
	var inside := body.grow(0.01)
	var own := PackedVector3Array()
	for t in range(0, soup.size() - 2, 3):
		if inside.has_point((soup[t] + soup[t + 1] + soup[t + 2]) / 3.0):
			own.append(soup[t])
			own.append(soup[t + 1])
			own.append(soup[t + 2])
	known[b] = PainterSites.feet(own, body)
	return known[b]
