class_name PainterWaterTiles
extends RefCounted

## The field surface as one mesh per tile of TILE cells: what PainterWaterField draws when its
## field comes from the derive (a section map with a session), so a landing or a held frame
## rebuilds only the tiles its rect touches instead of the whole surface. Each tile's mesh is
## WaterFieldNative.mesh_tiles of its cells (the tile's own vertex numbering; together the tiles
## draw exactly the whole mesh's cells and vertex values, test_terra_water_follow), on a
## MeshInstance3D child of one holder node (PainterWaterField.node, named
## WaterFieldMesh.MESH_NAME, which hides and shows them together).
## A tile whose cells hold no water has no node.
##
## Distance LOD merging (coarse 2x2 and far 4x4 groups): on water-heavy 320-512 m maps, wet fine
## tiles can reach 400-1,600 MeshInstance3D draw calls. Distant wet tile groups merge their exact
## vertex/index streams lazily into coarse 2x2 ArrayMeshes (>= 4x draw-call cut) and far 4x4
## ArrayMeshes (up to 16x draw-call cut, <= 120 draw calls on 1,600-tile maps) with camera-distance
## hysteresis, zero seams, immediate dirty rebuilds on live edits, and full cleanup on detach.

## Cells per tile side: the model's water tile (TerraWaterBodies.TILE), so the surface's tiles are
## the cells of the water to play on's.
const TILE := TerraWaterBodies.TILE
## Coarse (2x2 fine tiles -> 4x draw-call reduction) and far (4x4 -> up to 16x) merge spans.
const COARSE_GROUP := 2
const FAR_GROUP := 4
## Distance thresholds (m) with hysteresis bands so camera motion near a boundary never flickers.
const COARSE_ENTER_M := 48.0
const COARSE_EXIT_M := 40.0
const FAR_ENTER_M := 115.0
const FAR_EXIT_M := 98.0
## Maps orthographic camera size onto the same distance thresholds for top-down overview zooms.
const ORTHO_DISTANCE_SCALE := 0.85

## The holder node (a MeshInstance3D without a mesh, so PainterWaterField.node keeps its type).
var holder: MeshInstance3D = null
## Vector2i fine tile -> its MeshInstance3D.
var nodes: Dictionary = {}
## Vector2i coarse 2x2 group -> merged MeshInstance3D (built lazily when distant).
var coarse_nodes: Dictionary = {}
## Vector2i far 4x4 group -> merged MeshInstance3D (built lazily at overview distance).
var far_nodes: Dictionary = {}
## Enable/disable distance LOD merging (default true; tests can toggle for before/after benches).
var lod_enabled := true
## The vertex and triangle counts over every wet fine tile.
var vertices := 0
var triangles := 0

var _flow := false
var _material: Material = null
var _margin := 0.5
var _coarse_active: Dictionary = {}
var _far_active: Dictionary = {}
var _coarse_dirty: Dictionary = {}
var _far_dirty: Dictionary = {}
var _last_cam_pos := Vector3(INF, INF, INF)
var _last_ortho := -1.0
var _lod_dirty := false


## The cell rects of the tiles of `f`'s grid whose mesh sample rect `rect` reaches, clipped to the
## cell grid: a sample is a corner of the cells round it, a vertex's normal reads its neighbors and
## a cell's ring its neighbor cells, so the rect grows by two cells first.
static func tiles_of(f: WaterField, rect: Rect2i) -> Array[Rect2i]:
	var cells := Rect2i(0, 0, maxi(f.size.x - 1, 0), maxi(f.size.y - 1, 0))
	var hit := rect.grow(2).intersection(cells)
	var out: Array[Rect2i] = []
	if not hit.has_area():
		return out
	var t0 := hit.position / TILE
	var t1 := (hit.end - Vector2i.ONE) / TILE
	for tz in range(t0.y, t1.y + 1):
		for tx in range(t0.x, t1.x + 1):
			out.append(Rect2i(tx * TILE, tz * TILE, TILE, TILE).intersection(cells))
	return out


## Puts each built tile (`built[k]` for cell rect `tiles[k]`, WaterFieldNative.mesh_tiles' form) on
## its node under the holder, made under `parent` when missing; a tile without water loses its node.
## `flow` is the instance's water_flow_present. False when no tile holds water any more (the holder
## is freed then). Any coarse/far LOD groups covering updated tiles are dirtied and immediately
## refreshed if currently displayed.
func install(
	parent: Node3D,
	tiles: Array[Rect2i],
	built: Array[Dictionary],
	material: Material,
	flow: bool,
	margin: float
) -> bool:
	if holder == null:
		holder = MeshInstance3D.new()
		holder.name = WaterFieldMesh.MESH_NAME
		holder.set_meta(Constants.BOUNDS_EXEMPT_META, true)
		parent.add_child(holder)
	_material = material
	_margin = margin
	var flow_changed := flow != _flow
	_flow = flow
	var touched_c2: Dictionary = {}
	var touched_c4: Dictionary = {}
	for k in tiles.size():
		var key := tiles[k].position / TILE
		var c2 := _group_of(key, COARSE_GROUP)
		var c4 := _group_of(key, FAR_GROUP)
		touched_c2[c2] = true
		touched_c4[c4] = true
		var mesh := WaterFieldMesh.to_mesh(built[k], material)
		var node: MeshInstance3D = nodes.get(key)
		if node != null:
			vertices -= int(node.get_meta(&"vertices", 0))
			triangles -= int(node.get_meta(&"triangles", 0))
		if mesh == null:
			if node != null:
				holder.remove_child(node)
				node.free()
				nodes.erase(key)
			continue
		mesh.custom_aabb = (built[k].aabb as AABB).grow(margin)
		if node == null:
			node = MeshInstance3D.new()
			node.name = "Tile_%d_%d" % [key.x, key.y]
			node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			node.set_meta(Constants.BOUNDS_EXEMPT_META, true)
			holder.add_child(node)
			node.set_instance_shader_parameter(WaterGlbUtils.FLOW_PRESENT_PARAM, flow)
			nodes[key] = node
		node.mesh = mesh
		node.set_meta(&"vertices", built[k].vertices)
		node.set_meta(&"triangles", built[k].triangles)
		vertices += int(built[k].vertices)
		triangles += int(built[k].triangles)
	if nodes.is_empty():
		free_all()
		return false
	for c2: Vector2i in touched_c2:
		_coarse_dirty[c2] = true
	for c4: Vector2i in touched_c4:
		_far_dirty[c4] = true
	_lod_dirty = true
	_refresh_touched_groups(touched_c2, touched_c4)
	if flow_changed:
		set_flow_present(flow)
	return true


## Evaluates camera-distance LOD across all wet tile groups with hysteresis, building merged 2x2
## (and 4x4 at overview distance) ArrayMeshes lazily and guaranteeing that every wet fine tile is
## drawn by exactly one MeshInstance3D. Returns {"fine", "coarse", "far", "draw_calls"}.
func update_lod(camera_pos: Vector3, ortho_size: float = 0.0, force: bool = false) -> Dictionary:
	if holder == null or not is_instance_valid(holder) or nodes.is_empty():
		return {"fine": 0, "coarse": 0, "far": 0, "draw_calls": 0}
	if not lod_enabled:
		_show_all_fine()
		return {"fine": nodes.size(), "coarse": 0, "far": 0, "draw_calls": nodes.size()}
	if (
		not force
		and not _lod_dirty
		and _last_cam_pos.is_finite()
		and camera_pos.distance_squared_to(_last_cam_pos) < 1.0
		and absf(ortho_size - _last_ortho) < 1.0
	):
		return _current_stats()
	_last_cam_pos = camera_pos
	_last_ortho = ortho_size
	_lod_dirty = false

	var c4_groups: Dictionary = {}
	for key: Vector2i in nodes:
		c4_groups[_group_of(key, FAR_GROUP)] = true

	# Remove any orphaned coarse/far nodes whose fine members all dried up.
	_prune_empty_groups(c4_groups)

	var ortho_dist := ortho_size * ORTHO_DISTANCE_SCALE
	var vis_fine := 0
	var vis_coarse := 0
	var vis_far := 0

	for c4: Vector2i in c4_groups:
		var m4 := _fine_members(c4, FAR_GROUP)
		var was_far := bool(_far_active.get(c4, false))
		var want_far := false
		if m4.size() >= 2:
			var dist4 := maxf(_group_aabb(m4).get_center().distance_to(camera_pos), ortho_dist)
			want_far = dist4 >= (FAR_EXIT_M if was_far else FAR_ENTER_M)

		if want_far:
			var far_node := _ensure_merged_node(far_nodes, _far_dirty, c4, m4, "Far")
			if far_node != null:
				far_node.visible = true
				_far_active[c4] = true
				vis_far += 1
				_hide_children_of_c4(c4, m4)
				continue

		_far_active.erase(c4)
		if far_nodes.has(c4):
			(far_nodes[c4] as MeshInstance3D).visible = false

		for dz in 2:
			for dx in 2:
				var c2 := Vector2i(c4.x * 2 + dx, c4.y * 2 + dz)
				var m2 := _fine_members(c2, COARSE_GROUP)
				if m2.is_empty():
					_free_group_node(coarse_nodes, _coarse_active, _coarse_dirty, c2)
					continue
				var was_coarse := bool(_coarse_active.get(c2, false))
				var want_coarse := false
				if m2.size() >= 2:
					var dist2 := maxf(
						_group_aabb(m2).get_center().distance_to(camera_pos), ortho_dist
					)
					want_coarse = dist2 >= (COARSE_EXIT_M if was_coarse else COARSE_ENTER_M)
				if want_coarse:
					var cnode := _ensure_merged_node(coarse_nodes, _coarse_dirty, c2, m2, "Coarse")
					if cnode != null:
						cnode.visible = true
						_coarse_active[c2] = true
						vis_coarse += 1
						for fn in m2:
							fn.visible = false
						continue
				_coarse_active.erase(c2)
				if coarse_nodes.has(c2):
					(coarse_nodes[c2] as MeshInstance3D).visible = false
				for fn in m2:
					fn.visible = true
					vis_fine += 1

	return {
		"fine": vis_fine,
		"coarse": vis_coarse,
		"far": vis_far,
		"draw_calls": vis_fine + vis_coarse + vis_far,
	}


## Active visible MeshInstance3D draw calls across fine, coarse 2x2, and far 4x4 water meshes.
func visible_draw_calls() -> int:
	return int(_current_stats()["draw_calls"])


## Total triangle count across all currently visible MeshInstance3D water meshes (invariant: always
## equals `triangles` across every LOD state and dirty update).
func visible_triangles() -> int:
	var total := 0
	for n: MeshInstance3D in nodes.values():
		if n.visible:
			total += int(n.get_meta(&"triangles", 0))
	for n: MeshInstance3D in coarse_nodes.values():
		if n.visible:
			total += int(n.get_meta(&"triangles", 0))
	for n: MeshInstance3D in far_nodes.values():
		if n.visible:
			total += int(n.get_meta(&"triangles", 0))
	return total


## Updates water_flow_present across every active fine, coarse 2x2, and far 4x4 tile mesh so rivers
## appearing or disappearing toggle flow on already-created tiles as well as merged LOD meshes.
func set_flow_present(flow: bool) -> void:
	_flow = flow
	for tile_node: MeshInstance3D in nodes.values():
		tile_node.set_instance_shader_parameter(WaterGlbUtils.FLOW_PRESENT_PARAM, flow)
	for tile_node: MeshInstance3D in coarse_nodes.values():
		tile_node.set_instance_shader_parameter(WaterGlbUtils.FLOW_PRESENT_PARAM, flow)
	for tile_node: MeshInstance3D in far_nodes.values():
		tile_node.set_instance_shader_parameter(WaterGlbUtils.FLOW_PRESENT_PARAM, flow)


## Frees the holder and every fine, coarse 2x2, and far 4x4 tile mesh cleanly.
func free_all() -> void:
	if holder != null and is_instance_valid(holder):
		if holder.get_parent() != null:
			holder.get_parent().remove_child(holder)
		holder.free()
	holder = null
	nodes.clear()
	coarse_nodes.clear()
	far_nodes.clear()
	_coarse_active.clear()
	_far_active.clear()
	_coarse_dirty.clear()
	_far_dirty.clear()
	vertices = 0
	triangles = 0
	_flow = false
	_material = null
	_last_cam_pos = Vector3(INF, INF, INF)
	_last_ortho = -1.0
	_lod_dirty = false


static func _group_of(tile_key: Vector2i, span: int) -> Vector2i:
	return Vector2i(
		floori(float(tile_key.x) / float(span)), floori(float(tile_key.y) / float(span))
	)


func _fine_members(group_key: Vector2i, span: int) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	var bx := group_key.x * span
	var bz := group_key.y * span
	for dz in span:
		for dx in span:
			var n: MeshInstance3D = nodes.get(Vector2i(bx + dx, bz + dz))
			if n != null and is_instance_valid(n) and n.mesh != null:
				out.append(n)
	return out


static func _group_aabb(members: Array[MeshInstance3D]) -> AABB:
	var box := AABB()
	var first := true
	for n in members:
		var m := n.mesh
		if m == null:
			continue
		var aabb: AABB = (
			m.custom_aabb
			if m is ArrayMesh and (m as ArrayMesh).custom_aabb.has_volume()
			else m.get_aabb()
		)
		if first:
			box = aabb
			first = false
		else:
			box = box.merge(aabb)
	return box


func _ensure_merged_node(
	table: Dictionary,
	dirty_map: Dictionary,
	group_key: Vector2i,
	members: Array[MeshInstance3D],
	prefix: String
) -> MeshInstance3D:
	var existing: MeshInstance3D = table.get(group_key)
	if existing != null and is_instance_valid(existing) and not dirty_map.has(group_key):
		return existing
	dirty_map.erase(group_key)
	var merged := _merge_members(members)
	if merged.is_empty():
		if existing != null and is_instance_valid(existing):
			holder.remove_child(existing)
			existing.free()
		table.erase(group_key)
		return null
	if existing == null or not is_instance_valid(existing):
		existing = MeshInstance3D.new()
		existing.name = "%s_%d_%d" % [prefix, group_key.x, group_key.y]
		existing.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		existing.set_meta(Constants.BOUNDS_EXEMPT_META, true)
		holder.add_child(existing)
		existing.set_instance_shader_parameter(WaterGlbUtils.FLOW_PRESENT_PARAM, _flow)
		table[group_key] = existing
	existing.mesh = merged["mesh"]
	existing.set_meta(&"vertices", merged["vertices"])
	existing.set_meta(&"triangles", merged["triangles"])
	return existing


func _merge_members(members: Array[MeshInstance3D]) -> Dictionary:
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	var c0 := PackedFloat32Array()
	var c1 := PackedFloat32Array()
	var c2 := PackedFloat32Array()
	var indices := PackedInt32Array()
	var box := AABB()
	var has_box := false
	var mat: Material = _material

	for node in members:
		var m := node.mesh
		if m == null or m.get_surface_count() == 0:
			continue
		if mat == null:
			mat = m.surface_get_material(0)
		var arrays := m.surface_get_arrays(0)
		if arrays.size() <= Mesh.ARRAY_INDEX:
			continue
		var sv: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var si: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		if sv.is_empty() or si.is_empty():
			continue
		var base := verts.size()
		verts.append_array(sv)
		norms.append_array(arrays[Mesh.ARRAY_NORMAL] as PackedVector3Array)
		uvs.append_array(arrays[Mesh.ARRAY_TEX_UV] as PackedVector2Array)
		c0.append_array(arrays[Mesh.ARRAY_CUSTOM0] as PackedFloat32Array)
		c1.append_array(arrays[Mesh.ARRAY_CUSTOM1] as PackedFloat32Array)
		c2.append_array(arrays[Mesh.ARRAY_CUSTOM2] as PackedFloat32Array)
		var idx_start := indices.size()
		indices.resize(idx_start + si.size())
		for j in si.size():
			indices[idx_start + j] = si[j] + base
		var nb := m.get_aabb()
		box = nb if not has_box else box.merge(nb)
		has_box = true

	if verts.is_empty() or indices.is_empty():
		return {}

	var out_arrays := []
	out_arrays.resize(Mesh.ARRAY_MAX)
	out_arrays[Mesh.ARRAY_VERTEX] = verts
	out_arrays[Mesh.ARRAY_NORMAL] = norms
	out_arrays[Mesh.ARRAY_TEX_UV] = uvs
	out_arrays[Mesh.ARRAY_CUSTOM0] = c0
	out_arrays[Mesh.ARRAY_CUSTOM1] = c1
	out_arrays[Mesh.ARRAY_CUSTOM2] = c2
	out_arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(
		Mesh.PRIMITIVE_TRIANGLES, out_arrays, [], {}, WaterFieldMesh.FORMAT
	)
	if mat != null:
		mesh.surface_set_material(0, mat)
	mesh.custom_aabb = box.grow(_margin)
	@warning_ignore("integer_division")
	var tri_count := indices.size() / 3
	return {"mesh": mesh, "vertices": verts.size(), "triangles": tri_count}


func _refresh_touched_groups(touched_c2: Dictionary, touched_c4: Dictionary) -> void:
	for c4: Vector2i in touched_c4:
		if bool(_far_active.get(c4, false)):
			var m4 := _fine_members(c4, FAR_GROUP)
			if m4.size() >= 2:
				var fnode := _ensure_merged_node(far_nodes, _far_dirty, c4, m4, "Far")
				if fnode != null:
					fnode.visible = true
					_hide_children_of_c4(c4, m4)
					continue
			_free_group_node(far_nodes, _far_active, _far_dirty, c4)
			for fn in m4:
				fn.visible = true
		elif far_nodes.has(c4):
			_free_group_node(far_nodes, _far_active, _far_dirty, c4)

	for c2: Vector2i in touched_c2:
		var parent_c4 := _group_of(c2, 2)
		if bool(_far_active.get(parent_c4, false)):
			if coarse_nodes.has(c2):
				_free_group_node(coarse_nodes, _coarse_active, _coarse_dirty, c2)
			continue
		if bool(_coarse_active.get(c2, false)):
			var m2 := _fine_members(c2, COARSE_GROUP)
			if m2.size() >= 2:
				var cnode := _ensure_merged_node(coarse_nodes, _coarse_dirty, c2, m2, "Coarse")
				if cnode != null:
					cnode.visible = true
					for fn in m2:
						fn.visible = false
					continue
			_free_group_node(coarse_nodes, _coarse_active, _coarse_dirty, c2)
			for fn in m2:
				fn.visible = true
		elif coarse_nodes.has(c2):
			_free_group_node(coarse_nodes, _coarse_active, _coarse_dirty, c2)


func _hide_children_of_c4(c4: Vector2i, members: Array[MeshInstance3D]) -> void:
	for fn in members:
		fn.visible = false
	for dz in 2:
		for dx in 2:
			var c2 := Vector2i(c4.x * 2 + dx, c4.y * 2 + dz)
			_coarse_active.erase(c2)
			if coarse_nodes.has(c2):
				(coarse_nodes[c2] as MeshInstance3D).visible = false


func _prune_empty_groups(valid_c4: Dictionary) -> void:
	var dead_far: Array[Vector2i] = []
	for c4: Vector2i in far_nodes:
		if not valid_c4.has(c4):
			dead_far.append(c4)
	for c4 in dead_far:
		_free_group_node(far_nodes, _far_active, _far_dirty, c4)
	var dead_coarse: Array[Vector2i] = []
	for c2: Vector2i in coarse_nodes:
		if _fine_members(c2, COARSE_GROUP).size() < 2:
			dead_coarse.append(c2)
	for c2 in dead_coarse:
		_free_group_node(coarse_nodes, _coarse_active, _coarse_dirty, c2)


func _free_group_node(
	table: Dictionary, active_map: Dictionary, dirty_map: Dictionary, key: Vector2i
) -> void:
	active_map.erase(key)
	dirty_map.erase(key)
	var node: MeshInstance3D = table.get(key)
	if node != null and is_instance_valid(node):
		if node.get_parent() != null:
			node.get_parent().remove_child(node)
		node.free()
	table.erase(key)


func _show_all_fine() -> void:
	for n: MeshInstance3D in far_nodes.values():
		n.visible = false
	for n: MeshInstance3D in coarse_nodes.values():
		n.visible = false
	_far_active.clear()
	_coarse_active.clear()
	for n: MeshInstance3D in nodes.values():
		n.visible = true


func _current_stats() -> Dictionary:
	var f := 0
	var c := 0
	var r := 0
	for n: MeshInstance3D in nodes.values():
		if n.visible:
			f += 1
	for n: MeshInstance3D in coarse_nodes.values():
		if n.visible:
			c += 1
	for n: MeshInstance3D in far_nodes.values():
		if n.visible:
			r += 1
	return {"fine": f, "coarse": c, "far": r, "draw_calls": f + c + r}
