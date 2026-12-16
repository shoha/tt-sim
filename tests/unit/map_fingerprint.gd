class_name MapFingerprint
extends RefCounted

## A test oracle, not game code: a comparable summary of a built map, the equality two builds are
## held to. Peers compare it to prove they built the same map from the same map.ttmap (the net
## scenarios tests/net/enet_live_edits.gd and steam_authored_parity.gd), and unit tests compare a
## map before and after a save and load, a live edit or a rebuild (test_live_map_edits,
## test_authoring_save_reload, test_map_fingerprint and others). It lives under tests/, which no
## export includes, so nothing shipped can reach it. Pure: it reads the map root and its
## document and changes nothing, and works on a root outside the tree (transforms are
## accumulated from the root down, never read globally).
##
## Every float is rounded to ROUND_M (1 mm) before it is printed or hashed, so float noise
## between two builds cannot fail a comparison while any real difference (a moved vertex, a
## missing row) still does. Values are strings, ints and arrays of them, so the dictionary
## survives a JSON round trip; diff() compares through one so ints parsed back as floats
## still match.
##
## Keys:
##   heights        the document's height samples: "<count> <sha prefix>".
##   fire           the document's fire mask: "<burning samples> <sha prefix>", "" for none.
##   terra          the document's terrain: "<primitives> <TerraDoc.digest_for prefix>", "" for
##                  none (the digest covers the primitives, the derive grid and the core version).
##   water          per body, by id: "<id> <kind> <depth> <level>".
##   falls          per fall (the falls mesh's curtain vertices grouped by the fall's height
##                  and lower level, which its UV2 carries): "<verts> <aabb>", sorted.
##   falls_count    how many falls that grouping found.
##   crossings      per AuthoredCrossings child: "<name> <kind> <verts> <aabb>".
##   walls          per AuthoredWalls child: "<name> <verts> <aabb>".
##   structures     per document structure "record <id> <recipe> <sha prefix of its JSON>", then
##                  per AuthoredStructures child "node <name> <verts> <aabb>", sorted.
##   settlements    per document settlement "record <id> <sha prefix of its JSON>", then per
##                  AuthoredSettlements cell "node <name> <verts> <aabb>", sorted.
##   edge           the skirt's river-exit parts: "<name> <verts>" for Channel and Ribbon,
##                  or [] when no water leaves the map.
##   scatter        per asset in every AuthoredScatter: "<asset> <rows>", sorted.
##   scatter_hash   every scatter row value, rounded, hashed (each asset's rows sorted, so
##                  the node or cell holding a row does not count).
##   mesh_vertices  the vertex count of every MeshInstance3D under the root (outside a
##                  SubViewport with its own world).

## Floats are rounded to this before printing or hashing.
const ROUND_M := 0.001
## Hex digits kept from a SHA-256.
const HASH_CHARS := 16
const CROSSINGS_NODE := "AuthoredCrossings"
const WALLS_NODE := "AuthoredWalls"
const STRUCTURES_NODE := "AuthoredStructures"
const SETTLEMENTS_NODE := "AuthoredSettlements"
const WATER_NODE := "AuthoredWater"
const FALLS_MESH := "AuthoredWater-falls"
const EDGE_NAMES: Array[String] = ["Channel", "Ribbon"]
## A crossing node's mesh child names and the kind each means; a node with only "Wood" is a
## plank bridge.
const CROSSING_KINDS := {"Arch": "arch", "Ford": "ford", "Stones": "stones", "Wood": "plank"}
## The falls mesh's COLOR.g below this is a curtain vertex (WaterFallMesh.KIND_CURTAIN 0).
const CURTAIN_G_MAX := 0.25


## The fingerprint of map root `root` built from `doc` (either may be null).
static func of(root: Node, doc: MapDocument) -> Dictionary:
	var out := {
		"heights": "",
		"fire": "",
		"terra": "",
		"water": [],
		"falls": [],
		"falls_count": 0,
		"crossings": [],
		"walls": [],
		"structures": [],
		"settlements": [],
		"edge": [],
		"scatter": [],
		"scatter_hash": "",
		"mesh_vertices": 0,
	}
	if doc != null:
		out.heights = _heights(doc)
		out.fire = _fire(doc)
		out.terra = _terra(doc)
		out.water = _water(doc)
		out.structures = _structures(null, doc)
		out.settlements = _settlements(null, doc)
	if root == null:
		return out
	var meshes: Array = []
	_collect_meshes(root, Transform3D.IDENTITY, meshes)
	var total := 0
	for entry: Array in meshes:
		total += _vertex_count((entry[0] as MeshInstance3D).mesh)
	out.mesh_vertices = total
	out.falls = _falls(root)
	out.falls_count = (out.falls as Array).size()
	out.crossings = _crossings(root)
	out.walls = _walls(root)
	out.structures = _structures(root, doc)
	out.settlements = _settlements(root, doc)
	out.edge = _edge(meshes)
	var scatter := _scatter(root)
	out.scatter = scatter[0]
	out.scatter_hash = scatter[1]
	return out


## The keys whose values differ between fingerprints `a` and `b` (compared after a JSON round
## trip), sorted; [] when they match.
static func diff(a: Dictionary, b: Dictionary) -> Array[String]:
	var keys := {}
	for k in a:
		keys[k] = true
	for k in b:
		keys[k] = true
	var out: Array[String] = []
	for k in keys:
		if _normal(a.get(k)) != _normal(b.get(k)):
			out.append(String(k))
	out.sort()
	return out


## `value` as JSON text after a JSON round trip (ints and floats print alike).
static func _normal(value: Variant) -> String:
	return JSON.stringify(JSON.parse_string(JSON.stringify(value)))


## `v` rounded to ROUND_M and printed (a rounded -0 prints as 0).
static func mm(v: float) -> String:
	var rounded := snappedf(v, ROUND_M)
	return "%.3f" % (0.0 if rounded == 0.0 else rounded)


## `box` printed at mm precision: "(x y z)+(w h d)".
static func aabb_text(box: AABB) -> String:
	return (
		"(%s %s %s)+(%s %s %s)"
		% [
			mm(box.position.x),
			mm(box.position.y),
			mm(box.position.z),
			mm(box.size.x),
			mm(box.size.y),
			mm(box.size.z),
		]
	)


## The first HASH_CHARS hex digits of the SHA-256 of `values` rounded to ROUND_M.
static func hash_floats(values: PackedFloat32Array) -> String:
	var ints := PackedInt32Array()
	ints.resize(values.size())
	for i in values.size():
		ints[i] = roundi(values[i] / ROUND_M)
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	if not ints.is_empty():
		ctx.update(ints.to_byte_array())
	return ctx.finish().hex_encode().substr(0, HASH_CHARS)


static func _heights(doc: MapDocument) -> String:
	return "%d %s" % [doc.heights.size(), hash_floats(doc.heights)]


static func _fire(doc: MapDocument) -> String:
	if not MapDocumentIO.has_fire(doc.fire_mask):
		return ""
	var burning := doc.fire_mask.size() - doc.fire_mask.count(0)
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(doc.fire_mask)
	return "%d %s" % [burning, ctx.finish().hex_encode().substr(0, HASH_CHARS)]


static func _terra(doc: MapDocument) -> String:
	if doc.terra == null:
		return ""
	var digest := doc.terra.digest_for(doc)
	return "%d %s" % [doc.terra.prims.size(), digest.substr(0, HASH_CHARS)]


static func _water(doc: MapDocument) -> Array:
	var out: Array = []
	for body in doc.water_bodies:
		out.append(
			(
				"%d %s %d %s"
				% [body.id, WaterBody.KIND_NAMES[body.kind], int(body.depth), mm(body.level_m)]
			)
		)
	out.sort()
	return out


## [MeshInstance3D, its transform relative to the root] for every mesh instance under `node`,
## leaving out a SubViewport with its own world: its meshes are render copies in another world
## (the ground clipmap's strips, which only a peer with a renderer has), not the map's.
static func _collect_meshes(node: Node, xform: Transform3D, out: Array) -> void:
	for child in node.get_children():
		if child is SubViewport:
			var vp := child as SubViewport
			if vp.own_world_3d or vp.world_3d != null:
				continue
		var child_xform := xform
		if child is Node3D:
			child_xform = xform * (child as Node3D).transform
		if child is MeshInstance3D and (child as MeshInstance3D).mesh != null:
			out.append([child, child_xform])
		_collect_meshes(child, child_xform, out)


static func _vertex_count(mesh: Mesh) -> int:
	if mesh == null:
		return 0
	var total := 0
	for s in mesh.get_surface_count():
		if mesh is ArrayMesh:
			total += (mesh as ArrayMesh).surface_get_array_len(s)
		else:
			var arrays := mesh.surface_get_arrays(s)
			total += (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
	return total


## The transform of `node` relative to `root` (identity when it is not under it).
static func _relative(root: Node, node: Node) -> Transform3D:
	var xform := Transform3D.IDENTITY
	var at := node
	while at != null and at != root:
		if at is Node3D:
			xform = (at as Node3D).transform * xform
		at = at.get_parent()
	return xform


## Per fall: "<curtain verts> <curtain aabb>", grouping the curtain vertices by UV2 (the
## fall's height and lower level, one pair per fall).
static func _falls(root: Node) -> Array:
	var water := root.get_node_or_null(NodePath(WATER_NODE))
	var node := water.get_node_or_null(NodePath(FALLS_MESH)) if water else null
	if not node is MeshInstance3D or (node as MeshInstance3D).mesh == null:
		return []
	var mesh := (node as MeshInstance3D).mesh
	var xform := _relative(root, node)
	var groups := {}
	for s in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(s)
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var colors: PackedColorArray = (
			arrays[Mesh.ARRAY_COLOR] if arrays[Mesh.ARRAY_COLOR] != null else PackedColorArray()
		)
		var uv2s: PackedVector2Array = (
			arrays[Mesh.ARRAY_TEX_UV2]
			if arrays[Mesh.ARRAY_TEX_UV2] != null
			else PackedVector2Array()
		)
		if colors.size() != vertices.size() or uv2s.size() != vertices.size():
			continue
		for i in vertices.size():
			if colors[i].g >= CURTAIN_G_MAX:
				continue
			var key := "%s %s" % [mm(uv2s[i].x), mm(uv2s[i].y)]
			var at := xform * vertices[i]
			if groups.has(key):
				groups[key][0] += 1
				groups[key][1] = (groups[key][1] as AABB).expand(at)
			else:
				groups[key] = [1, AABB(at, Vector3.ZERO)]
	var out: Array = []
	for key in groups:
		out.append("%d %s" % [groups[key][0], aabb_text(groups[key][1])])
	out.sort()
	return out


## Per crossing node: "<name> <kind> <verts> <aabb of its meshes>".
static func _crossings(root: Node) -> Array:
	var holder := root.get_node_or_null(NodePath(CROSSINGS_NODE))
	if holder == null:
		return []
	var out: Array = []
	for crossing in holder.get_children():
		var meshes: Array = []
		_collect_meshes(crossing, _relative(root, crossing), meshes)
		var kind := ""
		var verts := 0
		var box := AABB()
		var first := true
		for entry: Array in meshes:
			var instance := entry[0] as MeshInstance3D
			var name := String(instance.name)
			if CROSSING_KINDS.has(name) and (kind == "" or kind == "plank"):
				kind = CROSSING_KINDS[name]
			verts += _vertex_count(instance.mesh)
			var part := (entry[1] as Transform3D) * instance.mesh.get_aabb()
			box = part if first else box.merge(part)
			first = false
		out.append("%s %s %d %s" % [crossing.name, kind, verts, aabb_text(box)])
	out.sort()
	return out


## Per wall node: "<name> <verts> <aabb of its meshes>".
static func _walls(root: Node) -> Array:
	return _child_summaries(root, WALLS_NODE)


## The structures key: one "record <id> <recipe> <sha prefix>" per document record (the
## record's JSON form, so a footprint, seed, param or style change moves it before any geometry
## exists), then one "node <name> <verts> <aabb>" per child of AuthoredStructures, sorted.
static func _structures(root: Node, doc: MapDocument) -> Array:
	var out: Array = []
	if doc != null:
		for structure in doc.structures:
			var text := JSON.stringify(MapStructureIO.structure_json(structure), "", true)
			out.append(
				(
					"record %d %s %s"
					% [structure.id, structure.recipe, text.sha256_text().substr(0, HASH_CHARS)]
				)
			)
	if root != null:
		for line: String in _child_summaries(root, STRUCTURES_NODE):
			out.append("node " + line)
	out.sort()
	return out


## The settlements key: one "record <id> <sha prefix of its JSON>" per document settlement, then one
## "node <name> <verts> <aabb>" per baked cell of AuthoredSettlements, sorted.
static func _settlements(root: Node, doc: MapDocument) -> Array:
	var out: Array = []
	if doc != null:
		for settlement in doc.settlements:
			var text := JSON.stringify(MapSettlementIO.settlement_json(settlement), "", true)
			out.append("record %d %s" % [settlement.id, text.sha256_text().substr(0, HASH_CHARS)])
	if root != null:
		for line: String in _child_summaries(root, SETTLEMENTS_NODE):
			out.append("node " + line)
	out.sort()
	return out


## Per child of the node `holder_name` under `root`: "<name> <verts> <aabb of its meshes>".
static func _child_summaries(root: Node, holder_name: String) -> Array:
	var holder := root.get_node_or_null(NodePath(holder_name))
	if holder == null:
		return []
	var out: Array = []
	for wall in holder.get_children():
		var meshes: Array = []
		_collect_meshes(wall, _relative(root, wall), meshes)
		var verts := 0
		var box := AABB()
		var first := true
		for entry: Array in meshes:
			var instance := entry[0] as MeshInstance3D
			verts += _vertex_count(instance.mesh)
			var part := (entry[1] as Transform3D) * instance.mesh.get_aabb()
			box = part if first else box.merge(part)
			first = false
		out.append("%s %d %s" % [wall.name, verts, aabb_text(box)])
	out.sort()
	return out


## "<name> <verts>" for each river-exit part (EDGE_NAMES) among `meshes`.
static func _edge(meshes: Array) -> Array:
	var out: Array = []
	for entry: Array in meshes:
		var instance := entry[0] as MeshInstance3D
		if String(instance.name) in EDGE_NAMES:
			out.append("%s %d" % [instance.name, _vertex_count(instance.mesh)])
	out.sort()
	return out


## [["<asset> <rows>", ...] sorted, the hash of every row value] over every node under
## `root` that answers rows_by_asset() (AuthoredScatter).
static func _scatter(root: Node) -> Array:
	var rows := {}
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		# By method: AuthoredScatter and AuthoredFieldPlants both answer it, and neither is named here.
		if node != root and node.has_method("rows_by_asset"):
			var by_asset: Dictionary = node.call("rows_by_asset")
			for asset_id in by_asset:
				# Packed arrays are values: append to a copy and store it back.
				var joined: PackedFloat32Array = rows.get(asset_id, PackedFloat32Array())
				joined.append_array(by_asset[asset_id])
				rows[asset_id] = joined
			continue
		stack.append_array(node.get_children())
	var ids := rows.keys()
	ids.sort()
	var counts: Array = []
	var lines := PackedStringArray()
	for asset_id in ids:
		var flat: PackedFloat32Array = rows[asset_id]
		var count: int = flat.size() / MapDocument.ROW_STRIDE
		counts.append("%s %d" % [asset_id, count])
		# Each asset's rows in a canonical order: which node or cell holds a row (play merges
		# the props into the scatter node, authoring keeps them apart) is not part of the map.
		var asset_rows := PackedStringArray()
		for r in count:
			var values := PackedStringArray()
			for k in MapDocument.ROW_STRIDE:
				values.append(str(roundi(flat[r * MapDocument.ROW_STRIDE + k] / ROUND_M)))
			asset_rows.append(",".join(values))
		asset_rows.sort()
		lines.append_array(asset_rows)
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	if not lines.is_empty():
		ctx.update("\n".join(lines).to_utf8_buffer())
	return [counts, ctx.finish().hex_encode().substr(0, HASH_CHARS)]
