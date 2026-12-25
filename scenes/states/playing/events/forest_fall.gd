class_name ForestFall
extends TerrainEffect

## A stand of trees falling (TerrainEvent.Kind.FOREST_FALL), played on one board. The trees
## are the map's own scatter instances: the drawn tree instances (wind category "tree", within
## the density budget's visible count) standing within the event's radius, the nearest
## MAX_TREES of them, are hidden in their chunk's MultiMesh (scaled to nothing in place) and
## drawn instead by one stand-in MultiMesh per species with the same mesh and materials, whose
## transforms this animates. They topple away from the center in a ripple: the nearest go
## first, each eased in like a falling trunk, with a small rebound where it lands and a soft
## dust puff over its crown, then they settle into the ground under the dust.
##
## A falling tree goes still: the stand-in's instance color multiplies the mesh's authored
## wind weights (vertex COLOR: R sway, G flutter), and calm_weight() takes both to 0 over the
## first part of its fall. That stops its sway and flutter, and the canopy fade, which always
## keeps a trunk (flutter under CANOPY_LIMB_FLUTTER), keeps the whole tree: a crown lying in
## front of the view center stays whole instead of dissolving card by card, which would leave
## bare logs. A tree waiting for the ripple keeps color 1, so it matches the tree it replaced.
##
## The map change follows as a Clear over the area (TerrainEvents), and its rebuild drops the
## hidden instances; ScatterShrink holds their origins meanwhile, so that rebuild lets them go
## at once instead of shrinking them away from upright. When the rebuild never comes (the op
## was refused), release() lets go of the holds and has the scatter rebuild the area, which
## stands the trees up again.
##
## Lives under the map root (the map frame, as AuthoredScatter is), made by TerrainEvents.
## Cost: the search is one pass over the rows of the cells the circle touches; each frame sets
## at most MAX_TREES stand-in transforms and steps the puff pool.
##
## FireSweep extends it: the same trees found, hidden, held and let go, burning instead of
## falling (it overrides _find, _make_puffs, _tree_entry, step and is_played).

const MAX_TREES := 48
## The ripple: the farthest tree starts this long after the nearest, plus up to RIPPLE_JITTER.
const RIPPLE_S := 0.6
const RIPPLE_JITTER := 0.15
## The share of its fall a tree leans at once, before it tips past its balance.
const LEAN := 0.14
## A fall's length, and the range of angles a tree comes to rest at (from upright; rest_angle).
const FALL_S := Vector2(0.8, 1.0)
const REST_DEG := Vector2(62.0, 88.0)
## How much of its radius a resting crown keeps above the ground (the rest gives a little).
const CROWN_PROP := 0.7
## The rebound where it lands: degrees, over seconds.
const BOUNCE_DEG := 5.0
const BOUNCE_S := 0.25
## How long a fallen tree lies, then how long it takes to settle away.
const LIE_S := 0.15
const SETTLE_S := 0.45
## Spread of each tree's direction around "away from the center".
const SWAY_DEG := 16.0
## The share of its fall over which a tree's wind weights go to 0 (calm_weight).
const CALM := 0.4
## Warm sunlit dust: golden ochre, see-through enough that overlapping puffs stay dust rather
## than a cream mass that reads as cotton, firm enough to read over a crown (at 0.4, three
## small puffs under each crown all but vanish).
const DUST := Color(0.98, 0.82, 0.55, 0.5)
## A tree's dust, against its height: the billow where its crown lands (across) and the roll
## along its trunk (across, and its length over that).
const BILLOW := 0.36
const ROLL := 0.15
const ROLL_LENGTH := 2.6
const TREE_CATEGORY := "tree"

var duration: float = 2.8
## Per tree: {"stand_in": MultiMeshInstance3D, "slot", "base": Transform3D, "axis", "height",
## "dir": Vector3, "start", "fall", "rest", "landed"}
var _trees: Array[Dictionary] = []
var _scatter: AuthoredScatter = null
var _origins: Array[Vector3] = []
var _cells: Dictionary = {}
var _area := Rect2()
var _applied_after_end := {}
var _ended := false
var _puffs: EventPuffs = null
var _rng := RandomNumberGenerator.new()


## The drawn tree instances of `scatter` standing within `radius` of map point `center`, the
## nearest `limit` of them, nearest first: [{"node": the chunk's MultiMeshInstance3D, "index":
## its instance, "base": the instance's transform, "distance"}].
## Assets whose id starts with `skip` ("": none) are passed over (a fire's own snags).
static func trees_near(
	scatter: AuthoredScatter,
	center: Vector2,
	radius: float,
	limit: int = MAX_TREES,
	skip: String = ""
) -> Array[Dictionary]:
	var cells := {}
	add_cells(cells, Rect2(center, Vector2.ZERO).grow(radius))
	var measure := func(at: Vector2) -> float:
		var distance := at.distance_to(center)
		return distance if distance <= radius else -1.0
	var found := trees_in(scatter, cells, measure, skip)
	found.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.distance < b.distance)
	if found.size() > limit:
		found.resize(limit)
	return found


## Adds to `cells` (Vector2i -> true) every scatter cell map rectangle `area` touches.
static func add_cells(cells: Dictionary, area: Rect2) -> void:
	var size := ScatterChunker.CHUNK_SIZE_WORLD_UNITS
	var low := ScatterChunker.cell_for(Vector3(area.position.x, 0, area.position.y), size)
	var high := ScatterChunker.cell_for(Vector3(area.end.x, 0, area.end.y), size)
	for cx in range(low.x, high.x + 1):
		for cz in range(low.y, high.y + 1):
			cells[Vector2i(cx, cz)] = true


## The drawn tree instances of `scatter` in `cells` (Vector2i keys) that `measure` keeps: it
## takes a tree's map XZ and returns its "distance" (0 or more) or below 0 to pass it over.
## Each cell's rows are read once, unsorted. Assets whose id starts with `skip` are passed over.
static func trees_in(
	scatter: AuthoredScatter, cells: Dictionary, measure: Callable, skip: String = ""
) -> Array[Dictionary]:
	var found: Array[Dictionary] = []
	if scatter == null:
		return found
	var seen_nodes := {}
	for cell: Vector2i in cells:
		var rows_by_asset := scatter.cell_rows(cell)
		for asset_id: String in rows_by_asset:
			if skip != "" and asset_id.begins_with(skip):
				continue
			_collect(scatter, cell, asset_id, rows_by_asset[asset_id], measure, found, seen_nodes)
	return found


static func _collect(
	scatter: AuthoredScatter,
	cell: Vector2i,
	asset_id: String,
	rows: PackedFloat32Array,
	measure: Callable,
	found: Array[Dictionary],
	seen_nodes: Dictionary = {}
) -> void:
	var node := scatter.get_cell_node(cell, asset_id)
	if node != null:
		var nid := node.get_instance_id()
		if seen_nodes.has(nid):
			return
		seen_nodes[nid] = true
		var rcell := scatter.render_cell_for(cell, asset_id)
		var rrows := (
			scatter.render_cell_rows(rcell, asset_id)
			if scatter.render_cell_factor_for_asset(asset_id) > 1
			else rows
		)
		_collect_node(scatter, cell, rcell, asset_id, node, rrows, measure, found)
		return
	if RenderStyle.tree_species_kind(asset_id) == 0:
		return
	var entry := PaletteLibrary.asset(asset_id, scatter.palette_root)
	if String(entry.get("wind_category", "")) != TREE_CATEGORY:
		return
	_collect_procedural(scatter, cell, asset_id, rows, measure, found)


static func _collect_node(
	scatter: AuthoredScatter,
	cell: Vector2i,
	rcell: Vector2i,
	asset_id: String,
	node: MultiMeshInstance3D,
	rows: PackedFloat32Array,
	measure: Callable,
	found: Array[Dictionary]
) -> void:
	if node.multimesh == null:
		return
	if String(node.get_meta("wind_foliage_category", "")) != TREE_CATEGORY:
		return
	if not scatter.get_growing_nodes(cell, asset_id).is_empty():
		return
	var stride := MapDocument.ROW_STRIDE
	var keys := AuthoredScatter.row_keys(rows.to_byte_array().to_int32_array())
	var all := PackedInt32Array()
	all.resize(keys.size())
	for i in keys.size():
		all[i] = i
	var order := ScatterRows.instance_order(
		keys, all, AuthoredScatter.node_name_for(asset_id, rcell)
	)
	var visible_count := node.multimesh.visible_instance_count
	var drawn := order.size() if visible_count < 0 else mini(visible_count, order.size())
	for i in drawn:
		var row := order[i]
		var at := Vector2(rows[row * stride], rows[row * stride + 2])
		var distance: float = measure.call(at)
		if distance >= 0.0:
			var item := {
				"node": node,
				"index": i,
				"asset_id": asset_id,
				"base": ScatterRows.row_transform(rows, row),
				"distance": distance,
			}
			found.append(item)


@warning_ignore("integer_division")
static func _collect_procedural(
	scatter: AuthoredScatter,
	cell: Vector2i,
	asset_id: String,
	rows: PackedFloat32Array,
	measure: Callable,
	found: Array[Dictionary]
) -> void:
	var stride := MapDocument.ROW_STRIDE
	var hidden: Variant = scatter.hidden
	var keys := (
		AuthoredScatter.row_keys(rows.to_byte_array().to_int32_array())
		if hidden != null
		else PackedInt64Array()
	)
	var count := rows.size() / stride
	for row in count:
		if hidden != null and bool(hidden.has_key(cell, asset_id, keys[row])):
			continue
		var at := Vector2(rows[row * stride], rows[row * stride + 2])
		var distance: float = measure.call(at)
		if distance >= 0.0:
			var item := {
				"node": null,
				"index": -1,
				"asset_id": asset_id,
				"base": ScatterRows.row_transform(rows, row),
				"distance": distance,
			}
			found.append(item)


## Bounding box of a tree entry returned by trees_near() / trees_in(): the chunk mesh's AABB for
## GLB-backed trees, or synthesized from the palette asset's dimensions_m for procedural trees.
static func tree_bounds(scatter: AuthoredScatter, tree: Dictionary) -> AABB:
	var node := tree.get("node") as MultiMeshInstance3D
	if is_instance_valid(node) and node.multimesh != null and node.multimesh.mesh != null:
		return node.multimesh.mesh.get_aabb()
	var root := scatter.palette_root if is_instance_valid(scatter) else PaletteLibrary.DEFAULT_ROOT
	var asset_id := String(tree.get("asset_id", ""))
	if asset_id != "":
		var dims: Variant = PaletteLibrary.asset(asset_id, root).get("dimensions_m")
		var d := Vector3.ZERO
		if dims is Vector3:
			d = dims
		elif dims is Array and (dims as Array).size() == 3:
			var arr: Array = dims
			d = Vector3(float(arr[0]), float(arr[1]), float(arr[2]))
		if d.length_squared() > 0.0:
			return AABB(Vector3(-d.x * 0.5, 0.0, -d.z * 0.5), d)
	return AABB(Vector3(-1.5, 0.0, -1.5), Vector3(3.0, 6.0, 3.0))


## Prepares the fall `event` describes on `editor`'s map; false when no tree stands there.
func setup(editor: AuthoringEditor, event: TerrainEvent) -> bool:
	name = "ForestFall"
	duration = event.duration_s
	_rng.seed = event.seed_value
	_scatter = editor.scatter
	var found := _find(editor, event)
	if found.is_empty():
		return false
	_make_puffs()
	_area = event.bounds()
	var by_mesh := {}
	var procedural: Array = []
	for tree in found:
		var node := tree.get("node") as MultiMeshInstance3D
		if node != null and node.multimesh != null and node.multimesh.mesh != null:
			var mesh: Mesh = node.multimesh.mesh
			if not by_mesh.has(mesh):
				by_mesh[mesh] = []
			(by_mesh[mesh] as Array).append(tree)
		else:
			procedural.append(tree)
	for mesh: Mesh in by_mesh:
		_stand_in(mesh, by_mesh[mesh], event)
	if not procedural.is_empty():
		_procedural_stand_ins(procedural, event)
	ScatterShrink.hold(_scatter, _origins)
	_scatter.cells_applied.connect(_on_cells_applied)
	return true


## Plays the fall `elapsed` seconds in (after `delta` more seconds of puffs).
func step(elapsed: float, delta: float) -> void:
	for tree in _trees:
		if tree.has("actor"):
			move_actor(tree, _tree_transform(tree, elapsed))
			continue
		if tree.stand_in == null:
			_tree_transform(tree, elapsed)
			continue
		var multimesh := (tree.stand_in as MultiMeshInstance3D).multimesh
		multimesh.set_instance_transform(tree.slot, _tree_transform(tree, elapsed))
		var calm := calm_weight(elapsed - float(tree.start), float(tree.fall))
		multimesh.set_instance_color(tree.slot, Color(calm, calm, 1.0, 1.0))
	_puffs.step(delta)
	if elapsed >= duration and not _ended:
		_ended = true
		for tree in _trees:
			if tree.stand_in != null:
				(tree.stand_in as Node3D).visible = false
			if tree.has("actor"):
				(tree.actor.pivot as Node3D).visible = false


## True once the fall has played and its dust has settled.
func is_played(elapsed: float) -> bool:
	return elapsed >= duration and _puffs.is_idle()


## Whether the scatter has rebuilt every cell a fallen tree stood in since the fall ended (the
## Clear landed: the hidden instances are gone).
func is_removed() -> bool:
	return _ended and _applied_after_end.size() >= _cells.size()


## Lets go of the held instances; when their cells were never rebuilt, has the scatter rebuild
## the area, which stands any tree whose row is still there up again.
func release() -> void:
	if not is_instance_valid(_scatter):
		return
	if _scatter.cells_applied.is_connected(_on_cells_applied):
		_scatter.cells_applied.disconnect(_on_cells_applied)
	ScatterShrink.release(_scatter, _origins)
	_drop_actors()
	if not is_removed() and _area.has_area():
		_scatter.request_region(_area)


func _exit_tree() -> void:
	_drop_actors()


## Moves a tree's painted actor to where the effect puts the tree (`moved`, a transform of the
## GLB tree's frame): the rotation and scale on top of the tree's own, about its foot. The painted
## tree has its size in its pack, so the pivot takes only what the event adds to `tree.base`.
func move_actor(tree: Dictionary, moved: Transform3D) -> void:
	var base: Transform3D = tree.base
	(tree.actor.pivot as Node3D).transform = Transform3D(
		moved.basis * base.basis.inverse(), moved.origin
	)


## Whether the effect's trees burn (their painted actors take the burn shaders); FireSweep's.
func _burns() -> bool:
	return false


## The view drawing the scatter's trees as painted trees, null under Classic or once the scatter is
## freed (PaintedTreesView.of).
func _painted_host() -> PaintedTreesView:
	return PaintedTreesView.of(_scatter)


## Lets the painted trees go that this effect held (once: the actors are forgotten).
func _drop_actors() -> void:
	var actors: Array = []
	for tree in _trees:
		if tree.has("actor"):
			actors.append(tree.actor)
			tree.erase("actor")
	if actors.is_empty():
		return
	var host := _painted_host()
	if host != null:
		host.drop_all(actors)
	else:
		for actor: Dictionary in actors:
			if is_instance_valid(actor["pivot"]):
				(actor["pivot"] as Node).queue_free()


## The trees `event` takes on `editor`'s map (trees_near).
func _find(_editor: AuthoringEditor, event: TerrainEvent) -> Array[Dictionary]:
	return trees_near(_scatter, event.center, event.radius_m)


## The mesh a stand-in draws for `mesh`: the tree's own.
func _stand_in_mesh(mesh: Mesh) -> Mesh:
	return mesh


## The puff pool the effect throws its dust into.
func _make_puffs() -> void:
	_puffs = EventPuffs.new()
	add_child(_puffs)


func _on_cells_applied(cells: Array[Vector2i]) -> void:
	if not _ended:
		return
	for cell in cells:
		if _cells.has(cell):
			_applied_after_end[cell] = true


## One stand-in MultiMesh of `mesh` for `trees`, which it hides in their chunks.
func _stand_in(mesh: Mesh, trees: Array, event: TerrainEvent) -> void:
	var transforms: Array[Transform3D] = []
	for tree: Dictionary in trees:
		transforms.append(tree.base)
	var node := MultiMeshInstance3D.new()
	node.name = "Fallen%d" % get_child_count()
	# Instance colors (white: the authored wind weights as they are) let a falling tree go
	# still (calm_weight); use_colors is set before the count, as MultiMesh requires.
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = true
	multimesh.use_custom_data = true
	multimesh.mesh = _stand_in_mesh(mesh)
	multimesh.instance_count = transforms.size()
	for i in transforms.size():
		multimesh.set_instance_transform(i, transforms[i])
		multimesh.set_instance_color(i, Color.WHITE)
	node.multimesh = multimesh
	node.set_meta("wind_foliage_category", TREE_CATEGORY)
	# A falling crown sweeps well past the standing tree's box.
	node.extra_cull_margin = maxf(mesh.get_aabb().size.y, 4.0)
	add_child(node)
	var box := mesh.get_aabb()
	var height := maxf(box.end.y, 1.0)
	var size := ScatterChunker.CHUNK_SIZE_WORLD_UNITS
	for slot in trees.size():
		var tree: Dictionary = trees[slot]
		var base: Transform3D = tree.base
		var chunk: MultiMeshInstance3D = tree.node
		chunk.multimesh.set_instance_transform(
			tree.index, Transform3D(Basis.from_scale(Vector3.ZERO), base.origin)
		)
		_origins.append(base.origin)
		_cells[ScatterChunker.cell_for(base.origin, size)] = true
		var entry := _tree_entry(tree, event, box, height * base.basis.get_scale().y)
		entry.stand_in = node
		entry.slot = slot
		entry.base = base
		# Under the Painted look the tree drawn here is the painter's, not the GLB's: its own nodes
		# under a pivot take the fall, and the GLB stand-in stays at nothing.
		var host := _painted_host()
		if host != null:
			var actor: Dictionary = host.take(base.origin, self, _burns())
			if not actor.is_empty():
				entry["actor"] = actor
				multimesh.set_instance_transform(
					slot, Transform3D(Basis.from_scale(Vector3.ZERO), base.origin)
				)
		_trees.append(entry)


## Registers procedural Painted trees (drawn by PainterTrees with no GLB chunk node) for the
## event: takes Painted actors when a host is attached and records cells/origins for settling.
func _procedural_stand_ins(trees: Array, event: TerrainEvent) -> void:
	var size := ScatterChunker.CHUNK_SIZE_WORLD_UNITS
	var host := _painted_host()
	for tree: Dictionary in trees:
		var base: Transform3D = tree.base
		var box := tree_bounds(_scatter, tree)
		var height := maxf(box.end.y, 1.0)
		_origins.append(base.origin)
		_cells[ScatterChunker.cell_for(base.origin, size)] = true
		var entry := _tree_entry(tree, event, box, height * base.basis.get_scale().y)
		entry.stand_in = null
		entry.slot = -1
		entry.base = base
		if host != null:
			var actor: Dictionary = host.take(base.origin, self, _burns())
			if not actor.is_empty():
				entry["actor"] = actor
		_trees.append(entry)


## The fall of `tree` (a trees_near entry) of mesh bounds `box`, `height` meters tall, in
## `event`: its direction away from the center, when it starts, how long it falls and where it
## comes to rest (_stand_in adds its stand-in, slot and base).
func _tree_entry(tree: Dictionary, event: TerrainEvent, box: AABB, height: float) -> Dictionary:
	var base: Transform3D = tree.base
	var away := Vector2(base.origin.x, base.origin.z) - event.center
	var heading := away.angle() if away.length() > 0.3 else _rng.randf_range(0.0, TAU)
	heading += deg_to_rad(_rng.randf_range(-SWAY_DEG, SWAY_DEG))
	var dir := Vector3(cos(heading), 0.0, sin(heading))
	var reach := float(tree.distance) / maxf(event.radius_m, 0.1)
	return {
		"axis": Vector3.UP.cross(dir).normalized(),
		"dir": dir,
		"height": height,
		"start": RIPPLE_S * reach + _rng.randf_range(0.0, RIPPLE_JITTER),
		"fall": _rng.randf_range(FALL_S.x, FALL_S.y),
		"rest": rest_angle(box, base.basis.get_scale()) + deg_to_rad(_rng.randf_range(-3, 3)),
		"landed": false,
	}


## The angle from upright a tree of mesh bounds `box` at `inst_scale` comes to rest at:
## propped on its crown, whose underside meets the ground (a crown of radius r centered d up
## the trunk rests the trunk at acos(r / d) from upright, eased by CROWN_PROP since a crown
## gives a little), within REST_DEG. Lying flat at 90 degrees, a broad crown would sink half into
## the ground and leave a bare log. Pure.
static func rest_angle(box: AABB, inst_scale: Vector3) -> float:
	var radius := maxf(box.size.x, box.size.z) * 0.5 * maxf(inst_scale.x, inst_scale.z)
	var reach := (box.position.y + box.size.y * 0.6) * inst_scale.y
	if reach <= 0.01:
		return deg_to_rad(REST_DEG.y)
	var angle := acos(clampf(CROWN_PROP * radius / reach, 0.0, 1.0))
	return clampf(angle, deg_to_rad(REST_DEG.x), deg_to_rad(REST_DEG.y))


## The multiplier on a tree's wind weights `t` seconds after it starts a fall of `fall`
## seconds: 1 until it starts (it matches the standing tree it replaced), easing to 0 by CALM
## of the fall, so it goes still and the canopy fade keeps its whole crown (see the header).
## Pure.
static func calm_weight(t: float, fall: float) -> float:
	if t <= 0.0:
		return 1.0
	return 1.0 - smoothstep(0.0, maxf(fall * CALM, 0.01), t)


## A tree `elapsed` seconds into the fall: standing, falling (accelerating like a trunk that
## tips past its balance), rebounding where it lands, lying, then settling into the ground.
func _tree_transform(tree: Dictionary, elapsed: float) -> Transform3D:
	var base: Transform3D = tree.base
	var t := elapsed - float(tree.start)
	if t <= 0.0:
		return base
	var fall := float(tree.fall)
	var rest := float(tree.rest)
	var angle := rest
	var settle := 0.0
	if t < fall:
		# A quick creaking lean first, so the start reads, then the trunk's accelerating fall.
		var x := t / fall
		var lean := LEAN * sin(minf(x / 0.3, 1.0) * PI * 0.5) * (1.0 - x)
		angle = rest * (lean + x * x)
	else:
		if not tree.landed:
			tree.landed = true
			_dust(tree)
		var after := t - fall
		if after < BOUNCE_S:
			angle = rest - deg_to_rad(BOUNCE_DEG) * sin(PI * after / BOUNCE_S)
		var lying := after - BOUNCE_S - LIE_S
		if lying > 0.0:
			settle = smoothstep(0.0, 1.0, lying / SETTLE_S)
	var turned := Basis(tree.axis, angle) * base.basis
	var lying_at := Transform3D(turned, base.origin)
	if settle <= 0.0:
		return lying_at
	# Settles away about the middle of the fallen trunk, sinking a little.
	var middle := base.origin + (tree.dir as Vector3) * float(tree.height) * 0.45
	var keep := 1.0 - settle
	var sink := Vector3(0.0, -float(tree.height) * 0.12 * settle, 0.0)
	return Transform3D(turned * keep, middle + (base.origin - middle) * keep + sink)


## Dust kicked up where a fallen tree lands, two puffs (EventPuffs.CAPACITY holds MAX_TREES
## trees landing at once): a squat billow where the crown hits, rolling on the way the tree
## fell, and a long roll along the trunk sliding out to one side. Both are drawn in front of
## the crown (the puff shader), so it is veiled rather than hiding them.
func _dust(tree: Dictionary) -> void:
	var base: Transform3D = tree.base
	var dir: Vector3 = tree.dir
	var height := float(tree.height)
	var side := Vector3.UP.cross(dir) * (1.0 if _rng.randf() < 0.5 else -1.0)
	_puffs.emit(
		base.origin + dir * height * 0.62 + Vector3(0.0, height * 0.06, 0.0),
		dir * _rng.randf_range(0.6, 1.0) + Vector3(0.0, _rng.randf_range(0.2, 0.4), 0.0),
		height * BILLOW * _rng.randf_range(0.9, 1.1),
		_rng.randf_range(1.2, 1.4),
		DUST,
		0.0,
		EventPuffs.SQUAT
	)
	_puffs.emit(
		base.origin + dir * height * 0.36 + Vector3(0.0, height * 0.04, 0.0),
		side * _rng.randf_range(0.7, 1.1) + Vector3(0.0, _rng.randf_range(0.1, 0.25), 0.0),
		height * ROLL * _rng.randf_range(0.9, 1.1),
		_rng.randf_range(1.1, 1.3),
		DUST,
		0.0,
		ROLL_LENGTH,
		dir
	)
