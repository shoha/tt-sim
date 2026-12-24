class_name VillageLightPools
extends RefCounted

## Bounded LightPoolField emitter for village street lanterns and glowing building windows
## (docs/systems/painter.md). Extracts world positions from AuthoredSettlements prop:glow surfaces
## and AuthoredStructures prop_glow / opening_glass meshes, deduplicates nearby fixtures, caps
## total village pools deterministically at MAX_POOLS, and publishes them under POOL_PREFIX so
## LightPoolField tears them down cleanly on map switch without touching doc: or fire: sources.

const POOL_PREFIX := "village:"
const MAX_POOLS := 24
const MIN_SPACING_M := 4.5
const LANTERN_RADIUS_M := 5.5
const LANTERN_COLOR := Color(1.0, 0.68, 0.28)
const LANTERN_STRENGTH := 0.85
const WINDOW_RADIUS_M := 4.8
const WINDOW_COLOR := Color(1.0, 0.64, 0.24)
const WINDOW_STRENGTH := 0.62
const GLOW_PART_KEY := "prop:glow"
const OPENING_GLASS_NAME := "opening_glass"
const PROP_GLOW_NAME := "prop_glow"


## Collects lantern and glowing-window positions from `settlements` and `structures` in `map_root`'s
## local XZ frame and pushes bounded LightPoolField records under POOL_PREFIX. Returns pool count.
static func sync(
	settlements: Node, structures: Node, map_root: Node3D, field: LightPoolField = null
) -> int:
	var target := field if field != null else LightPoolField.shared()
	var records := collect(settlements, structures, map_root)
	target.set_lights(POOL_PREFIX, records)
	return records.size()


## Removes every village-owned light pool from `field` (defaults to LightPoolField.shared()).
static func clear(field: LightPoolField = null) -> void:
	var target := field if field != null else LightPoolField.shared()
	target.set_lights(POOL_PREFIX, {})


## Extracts deduplicated, bounded LightPoolField records for all street lanterns and major
## building window clusters under `settlements` and `structures`.
static func collect(settlements: Node, structures: Node, map_root: Node3D) -> Dictionary:
	var inv_map := Transform3D.IDENTITY
	if map_root != null and is_instance_valid(map_root) and map_root.is_inside_tree():
		inv_map = map_root.global_transform.affine_inverse()
	var lanterns: Array[Vector2] = []
	var windows: Array[Vector2] = []
	if settlements != null and is_instance_valid(settlements):
		for child in settlements.get_children():
			if child.is_queued_for_deletion():
				continue
			var mi := child as MeshInstance3D
			if mi == null or mi.mesh == null:
				continue
			var to_map := _node_to_map(mi, map_root, inv_map)
			_extract_settlement_lanterns(mi.mesh, to_map, lanterns)
	if structures != null and is_instance_valid(structures):
		for child in structures.get_children():
			if child.is_queued_for_deletion() or not (child is Node3D):
				continue
			_extract_structure_emitters(child as Node3D, map_root, inv_map, lanterns, windows)
	return pack_records(lanterns, windows, MAX_POOLS)


## Pure deterministic deduplication & budget packing: street lanterns take priority over building
## windows; fixtures closer than `min_spacing_m` merge into the earlier kept fixture; total entries
## never exceed `limit`.
static func pack_records(
	lanterns: Array[Vector2],
	windows: Array[Vector2],
	limit: int = MAX_POOLS,
	min_spacing_m: float = MIN_SPACING_M
) -> Dictionary:
	var out := {}
	if limit <= 0:
		return out
	var kept: Array[Vector2] = []
	var min_sq := min_spacing_m * min_spacing_m
	var sorted_lanterns := _sorted_points(lanterns)
	var l_idx := 0
	for p: Vector2 in sorted_lanterns:
		if kept.size() >= limit:
			break
		if _too_close(p, kept, min_sq):
			continue
		kept.append(p)
		out[POOL_PREFIX + "l%d" % l_idx] = {
			"position": p,
			"radius": LANTERN_RADIUS_M,
			"color": LANTERN_COLOR,
			"strength": LANTERN_STRENGTH,
			"kind": "lamp",
		}
		l_idx += 1
	var sorted_windows := _sorted_points(windows)
	var w_idx := 0
	for p: Vector2 in sorted_windows:
		if kept.size() >= limit:
			break
		if _too_close(p, kept, min_sq):
			continue
		kept.append(p)
		out[POOL_PREFIX + "w%d" % w_idx] = {
			"position": p,
			"radius": WINDOW_RADIUS_M,
			"color": WINDOW_COLOR,
			"strength": WINDOW_STRENGTH,
			"kind": "lamp",
		}
		w_idx += 1
	return out


static func _node_to_map(node: Node3D, map_root: Node3D, inv_map: Transform3D) -> Transform3D:
	if node.is_inside_tree() and map_root != null and map_root.is_inside_tree():
		return inv_map * node.global_transform
	var xf := node.transform
	var p := node.get_parent()
	while p != null and p != map_root and p is Node3D:
		xf = (p as Node3D).transform * xf
		p = p.get_parent()
	return xf


static func _extract_settlement_lanterns(
	mesh: Mesh, to_map: Transform3D, out: Array[Vector2]
) -> void:
	for surf in mesh.get_surface_count():
		var mat := mesh.surface_get_material(surf)
		if not _is_glow_material(mat):
			continue
		_extract_glow_quad_centers(mesh, surf, to_map, out)


static func _extract_structure_emitters(
	structure_node: Node3D,
	map_root: Node3D,
	inv_map: Transform3D,
	lanterns: Array[Vector2],
	windows: Array[Vector2]
) -> void:
	for child in structure_node.get_children():
		var mi := child as MeshInstance3D
		if mi == null or mi.mesh == null or mi.is_queued_for_deletion():
			continue
		var cname := String(mi.name)
		if cname == PROP_GLOW_NAME or cname.ends_with("_" + StructureGlow.KIND):
			var to_map := _node_to_map(mi, map_root, inv_map)
			for surf in mi.mesh.get_surface_count():
				_extract_glow_quad_centers(mi.mesh, surf, to_map, lanterns)
		elif cname == OPENING_GLASS_NAME or cname.ends_with("_glass"):
			var box := mi.mesh.get_aabb()
			if box.size.length_squared() > 1e-4:
				var to_map := _node_to_map(mi, map_root, inv_map)
				var center := to_map * box.get_center()
				windows.append(Vector2(center.x, center.z))


static func _extract_glow_quad_centers(
	mesh: Mesh, surface: int, to_map: Transform3D, out: Array[Vector2]
) -> void:
	var arrays := mesh.surface_get_arrays(surface)
	if arrays.size() <= Mesh.ARRAY_VERTEX:
		return
	var verts := arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array
	if verts == null or verts.is_empty():
		return
	# StructureGlow.of emits 4 vertices per lantern, all placed at the lantern's exact center.
	for i in range(0, verts.size(), 4):
		var pos := to_map * verts[i]
		out.append(Vector2(pos.x, pos.z))


static func _is_glow_material(mat: Material) -> bool:
	if mat == null:
		return false
	if String(mat.get_meta(AuthoredSettlements.PART_META, "")) == GLOW_PART_KEY:
		return true
	if mat is ShaderMaterial:
		var sh := (mat as ShaderMaterial).shader
		if sh != null:
			var p := sh.resource_path
			return p.ends_with("painter_glow.gdshader") or p.ends_with("structure_glow.gdshader")
	return false


static func _sorted_points(points: Array[Vector2]) -> Array[Vector2]:
	var copy := points.duplicate()
	copy.sort_custom(
		func(a: Vector2, b: Vector2) -> bool:
			if not is_equal_approx(a.x, b.x):
				return a.x < b.x
			return a.y < b.y
	)
	return copy


static func _too_close(p: Vector2, kept: Array[Vector2], min_sq: float) -> bool:
	for q: Vector2 in kept:
		if p.distance_squared_to(q) < min_sq:
			return true
	return false
