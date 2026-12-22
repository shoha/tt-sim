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

## Cells per tile side: the model's water tile (TerraWaterBodies.TILE), so the surface's tiles are
## the cells of the water to play on's.
const TILE := TerraWaterBodies.TILE

## The holder node (a MeshInstance3D without a mesh, so PainterWaterField.node keeps its type).
var holder: MeshInstance3D = null
## Vector2i tile -> its MeshInstance3D.
var nodes: Dictionary = {}
## The vertex and triangle counts over every tile.
var vertices := 0
var triangles := 0

var _flow := false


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
## is freed then).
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
	var flow_changed := flow != _flow
	_flow = flow
	for k in tiles.size():
		var key := tiles[k].position / TILE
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
	if flow_changed:
		set_flow_present(flow)
	return true


## Updates water_flow_present across every active tile so rivers appearing or disappearing toggle
## flow on already-created tiles as well as new ones.
func set_flow_present(flow: bool) -> void:
	_flow = flow
	for tile_node: MeshInstance3D in nodes.values():
		tile_node.set_instance_shader_parameter(WaterGlbUtils.FLOW_PRESENT_PARAM, flow)


## Frees the holder and every tile.
func free_all() -> void:
	if holder != null and is_instance_valid(holder):
		if holder.get_parent() != null:
			holder.get_parent().remove_child(holder)
		holder.free()
	holder = null
	nodes.clear()
	vertices = 0
	triangles = 0
	_flow = false
