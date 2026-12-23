class_name PainterTrees
extends PaintedTreesView
## The painted trees (docs/history/painter_log.md "Trees"): while a level is drawn Painted, every
## scatter tree row of a mapped species (PainterTreeSpecies) is drawn as a tree the painted look
## grows itself, and that species' GLB chunk nodes are hidden; release() frees every painted
## node and shows exactly the GLB nodes it hid. PainterSurfaces owns one (made on the first
## painted map; the start-up graph never reaches it) and drives it from
## the events it already follows: paint() with the map, sync() on the scatter's cells_applied and
## species_added, retone() on a new mood or sun, release() when the look leaves Painted. It never
## polls the rows. The terrain model and the terrain events reach it through its seam,
## PaintedTreesView (take, set_burn, drop_all, water_reached), found by the mark paint() sets on
## each plant source.
##
## The draw. A tree is its packed masses (PainterTreePack) in the mass texture (layers of 256 x
## 256 RGBA float texels, a tree in one layer), one row of the tree table (tree_tex), one line of
## the row map (its nine roles' style rows and its eight nearest crowns within NEAR_M) and one
## column of the occluder table (its first crown form). Trees are grouped in cells of CELL_M; a
## cell has five MultiMeshInstance3D sharing the meshes of PainterTreeMeshes: the block-in's
## ellipsoids and limb ribbons (cast the sun's shadow) and stroke levels 0, 1 and 2 (cast none).
## A level shows while |clamp(lod, 0, 2) - level| < 0.999, lod = 1 - log2(camera size /
## HOME_SIZE); the camera's size is the one value read each frame (no zoom signal exists), and the
## level nodes and the uniform change only when it does.
##
## Growing. New rows grow on the WorkerThreadPool in chunks of GROW_CHUNK (nearest the camera
## first) and are installed on the main thread a few at a time, INSTALL_MS a frame, by one-shot
## process_frame callbacks while work is pending; an erased row frees its tree row at once. A row
## a landing moved (the same XZ, a new height: a new key and seed) is swapped, not erased: the old
## tree stays drawn until its replacement's whole batch has grown, and both change in one frame
## (a live drop's re-applied cells would show bare ground for a frame otherwise).
## A row that only moved in height (the same species, asset and age: PainterTreeRows.same_tree)
## keeps its tree: its row, grown shape and seed stay and only its place moves (else a drop would
## redraw a bank bush from its new key's seed). A reload grows it from the new key's seed.
##
## Every value of a tree is its row's (PainterTreeSpecies: species, age, openness from the
## document's biome density at the row, seed), so a peer grows the same tree. Colors are
## PainterTreeTones' (the sheet's, following the mood and the sun); the sun's direction is the
## foliage_sun global the shaders read, the wind tt-sim's globals.
##
## Bushes. A row of a card-built bush (PainterTreeSpecies.BUSH) is drawn here too, as a crown
## with no skeleton: PainterTreeBush lays a few leaf pads in the asset mesh's box at the row's
## scale (no box until the asset has resolved, so no bush until then), and its GLB chunks hide as
## a tree's do. A bush's strokes and pads are a crown's, in a row of its own (the tree table's
## texel 3 w is 2). Bushes sit in cells of their own, BUSH_CELL_M wide, whose nodes instance
## smaller blocks (BUSH_ELL_PER_INST spheres, BUSH_SLOT_PER_INST stroke slots), so a bush does not
## pay for a tree's 64 slots; and no tree lists a bush among its neighboring forms.
##
## Event actors (docs/history/painter_log.md "Fire and events"). A painted tree is a few instances
## in its cell's five MultiMeshInstance3D nodes, so an event cannot move or burn it in place without
## rebuilding the pack. take() lifts the one tree out: the cell is rebuilt without it (one cell,
## five small buffers) and the tree is drawn by its own five nodes under a pivot Node3D the event
## moves, which is how ForestFall topples a tree and FireSweep burns one. A burning actor draws
## with the burn variants of the tree shaders (an `instance uniform float burn`), so the cell's own
## materials never carry the burn code. Held keys are remembered (_held): sync() leaves them alone
## while an event plays and drop_all() settles them (a tree whose row left the scatter meanwhile is
## erased then, else it stands in its cell again).

## Emitted when trees were installed or erased (the ground's contact occlusion follows it).
signal changed

const STROKE_SHADER := "res://painter/shaders/painter_tree_stroke.gdshader"
const BLOCKIN_SHADER := "res://painter/shaders/painter_tree_blockin.gdshader"
## The same bodies with TREE_BARE: a bare season's leaf drop (retone swaps them in), so a tree in
## leaf runs none of its code.
const STROKE_BARE_SHADER := "res://painter/shaders/painter_tree_stroke_bare.gdshader"
const BLOCKIN_BARE_SHADER := "res://painter/shaders/painter_tree_blockin_bare.gdshader"
## The same four with TREE_BURN: a tree an event burns (take) draws with these, the burn an
## instance uniform (docs/history/painter_log.md "Fire and events").
const STROKE_BURN_SHADER := "res://painter/shaders/painter_tree_stroke_burn.gdshader"
const BLOCKIN_BURN_SHADER := "res://painter/shaders/painter_tree_blockin_burn.gdshader"
const STROKE_BARE_BURN_SHADER := "res://painter/shaders/painter_tree_stroke_bare_burn.gdshader"
const BLOCKIN_BARE_BURN_SHADER := "res://painter/shaders/painter_tree_blockin_bare_burn.gdshader"
## Block-in ellipsoids, limbs and the three stroke levels: the materials of one set.
const MATERIAL_SLOTS := 5
const UNIFORMS := "res://painter/trees/tree_uniforms.json"
const ROOT_NAME := "PainterTrees"
## Metadata on every material and node this draws with.
const META := &"painter_tree"
const CELL_M := 10.0
const GROW_CHUNK := 12
const INSTALL_MS := 2.0
const HOME_SIZE := 13.85
const MAP_W := 17
const NEAR_M := 18.0
const BOUND_GROW := 2.5
const LEVELS := 3
## The cast shadow's tint on the block-in's limbs (the crowns keep the shader's cool default): a
## near-neutral step, so a stem in its crown's shadow stays its own brown (a red-heavy
## 0.6/0.55/0.55 reads dark chocolate under every crown).
const BARK_CAST_TINT := Vector3(0.66, 0.66, 0.68)
## A bush cell's width (meters) and its nodes' instance blocks (a bush is at most four pads and,
## but for a very large one, ten slots of two roots: PainterTreeBush).
const BUSH_CELL_M := 15.0
const BUSH_ELL_PER_INST := 4
const BUSH_SLOT_PER_INST := 10
## The held water's give-way (the shaders' live_tree_keep): a tree the held
## water reaches (its origin's sample at least ScatterHide.DEPTH_M deep, live_water_keep's rule) is
## stamped with the second its give-way starts, in the tree table's texel 7 w on the trees' own
## clock (the materials' water_clock), and shrinks into its foot over WATER_EASE_S, crown, limbs
## and stems together. Trees one landing reaches together start by depth: the deepest at once, one
## the water only just covers WATER_STAGGER_S later, so a pond's flood goes from its middle out.
const WATER_EASE_S := 0.45
const WATER_STAGGER_S := 0.3
const WATER_STAGGER_DEPTH := 0.6
const WATER_CLOCK := &"water_clock"
## The float of a tree's row that holds its stamp: texel 7 w (PainterTreePack.tree_row leaves it 0).
const WATER_TEXEL := 31
## The float that holds a tree's brush-window ghost stamp (PainterTreeSettle.ghosts): texel 6 w,
## which PainterTreePack.tree_row leaves 0.
const GHOST_TEXEL := 27

## key (PainterTreeSpecies.key_of) -> {"row", "d", "pos", "cell", "species", "bush", "seed"} for
## every tree and bush drawn ("seed" the one it grew from: a moved tree keeps its first).
var trees: Dictionary = {}
## cell -> {"keys": {key: true}, "nodes": [5 MultiMeshInstance3D, then the masses' shadow caster]};
## "nodes" is empty while an event holds all its trees (_show_levels).
var cells: Dictionary = {}
## The bushes' cells (BUSH_CELL_M), as `cells`.
var bush_cells: Dictionary = {}
## The crown masses' camera material (PainterTreeFast; null before the first paint), kept in step.
var fast_material: ShaderMaterial = null
## How many rows the last sync (or sync_cells) listed: the map's trees, or the landed cells'.
var last_listed := 0
## Zoom-keyed hemispherical octahedral G-buffer impostor host.
var impostor := PainterTreeImpostor.new()

var _map: Node3D = null
## The plant sources drawn: AuthoredScatter and AuthoredFieldPlants (same duck-typed API).
var _scatters: Array = []
var _doc: MapDocument = null
var _root: Node3D = null
## 0 block ellipsoids, 1 block limbs, 2..4 stroke levels 0..2.
var _materials: Array[ShaderMaterial] = []
## tree_uniforms.json: "block" and "stroke" (in leaf), "bare" (what a bare season sets instead).
var _uniforms: Dictionary = {}
var _hidden: Dictionary = {}
## The stamps of the eased changes (PainterTreeSettle: water, leave, arrive).
var _settle := PainterTreeSettle.new(self)
## Whether the landing sync_cells follows now was animated (the scatter's last_animated).
var _landing_animated := false
var _free_rows: Array[int] = []
var _rows: Array[Dictionary] = []
var _tree_cap := 256
var _tree_data := PackedFloat32Array()
var _tree_tex: ImageTexture = null
var _tree_dirty := false
## The row map and the occluder table (_tables), built on a worker (PainterTreeTables).
var _tables_host := PainterTreeTables.new(trees, MAP_W, NEAR_M, _bind_tables)
## Bounded archetype pool (PainterTreeArchetypes): arch_key -> {"d", "layer", "base", "texels"}.
var _archetypes: Dictionary = {}
## Archetype keys currently growing on WorkerThreadPool.
var _arch_pending: Dictionary = {}
var _layers: Array[Dictionary] = []
var _dirty_layers: Dictionary = {}
var _mass_tex: Texture2DArray = null
var _tex_layers := 0
## Adaptive render cell sizes (10 m / 15 m below 160 m; 20 m on 160-319 m; 30 m on >= 320 m).
var _cell_m := CELL_M
var _bush_cell_m := BUSH_CELL_M
## Deferred impostor rebuild flag: coalesces streaming installs into one rebuild per settled batch.
var _impostor_dirty := false
## The growth in flight, oldest first.
var _batches: Array[Dictionary] = []
## Keys queued in a batch and not installed yet.
var _pending: Dictionary = {}
## The rows of the last sync (wanted()).
var _want: Dictionary = {}
## scatter instance id -> {cell -> the keys of its mapped rows} (_cell_index; sync_cells).
var _cell_keys: Dictionary = {}
var _step_queued := false
var _watching := false
var _lod := -99.0
## Whether the last retone chose a bare season's shader variants (every slot of a tree is drawn
## then; in leaf only its live prefix, d "n_live": PainterTreeBurial).
var _bare := false
## key -> {"key", "pivot", "nodes", "burning", "burn"}: the trees an event holds (take): out of
## their cell's nodes, drawn by their own under a pivot the event moves.
var _held: Dictionary = {}
## The burning copies of the material set, made with the first burning tree.
var _burn_materials: Array[ShaderMaterial] = []


## Draws the mapped tree rows of `scatters` under `map` in `state` ({"sheet", "mood",
## "elevation"}); `doc` (may be null) gives the biome density for each tree's openness.
func paint(map: Node3D, scatters: Array, doc: MapDocument, state: Dictionary) -> void:
	if map != _map:
		release()
	if map == null:
		return
	_map = map
	_scatters = scatters
	_doc = doc
	var extent_m := 0.0
	if _doc != null:
		var ext := _doc.extent_m()
		extent_m = maxf(ext.x, ext.y)
	_cell_m = ScatterChunker.render_chunk_size_for_extent(extent_m)
	_bush_cell_m = maxf(BUSH_CELL_M, _cell_m)
	if _materials.is_empty():
		_make_materials()
	if _root == null or not is_instance_valid(_root):
		_root = Node3D.new()
		_root.name = ROOT_NAME
		_root.set_meta(META, true)
		_map.add_child(_root)
	for scatter in _scatters:
		if not scatter.child_entered_tree.is_connected(_on_scatter_child):
			scatter.child_entered_tree.connect(_on_scatter_child)
		scatter.set_meta(HOST_META, weakref(self))
	retone(
		PainterSheet.load_sheet(str(state["sheet"])), str(state["mood"]), float(state["elevation"])
	)
	sync()
	_watch()


## Puts the tones of `mood` at sun `elevation` on every tree material.
func retone(sheet: Dictionary, mood: String, elevation: float) -> void:
	if _materials.is_empty() or sheet.is_empty():
		return
	var baked := PainterTreeTones.bake(sheet, mood, elevation)
	var palette := ImageTexture.create_from_image(baked["palette"])
	var params := ImageTexture.create_from_image(baked["params"])
	# A bare season's broadleaf crowns shade nothing as whole forms (form_occ skips them): the
	# clumps they keep and the limbs under them are lit.
	var crown_occ := (
		1.0 if PainterSheet.number(sheet, mood, "leaf-keep", elevation) >= 0.999 else 0.0
	)
	# Its leaf drop in the bare shader variants, its limbs drawn finer and snowy (tree_uniforms.json
	# "bare"); in leaf the plain variants and the leaf values, so a summer or autumn tree pays
	# nothing for the bare season. A variant is swapped only when the season changes (a shader
	# swap compiles).
	var bare: Dictionary = _uniforms.get("bare", {})
	var is_bare := crown_occ < 0.5
	var all := _all_materials()
	for i in all.size():
		var m := all[i]
		if m == impostor.material:
			continue
		var slot := i % MATERIAL_SLOTS
		var want := shader_path(slot < 2, is_bare, i >= MATERIAL_SLOTS)
		if m == fast_material:
			want = PainterTreeFast.shader_path(is_bare, CanopyFade.live())
		if m.shader == null or m.shader.resource_path != want:
			m.shader = load(want) as Shader
		var own: Dictionary = _uniforms.get("block" if slot < 2 else "stroke", {})
		for uniform_name: String in bare:
			var v: String = bare[uniform_name] if is_bare else own.get(uniform_name, "0.0")
			PainterTreeSettle.set_param(m, uniform_name, str_to_var(v))
	var bare_changed := is_bare != _bare
	if bare_changed:
		# The slots a tree draws change with the variant: its stroke instances are made again.
		_bare = is_bare
		_restroke()
	var tone_lo: float = PainterSheet.number(sheet, mood, "tone-lo", elevation)
	var tone_hi: float = PainterSheet.number(sheet, mood, "tone-hi", elevation)
	var cut: float = PainterSheet.number(sheet, mood, "cut", elevation)
	var cast: float = PainterSheet.number(sheet, mood, "tree-cast", elevation)
	var deposit: float = PainterSheet.number(sheet, mood, "crown-deposit", elevation)
	var haze_col := PainterSheet.tone(sheet, mood, "haze", elevation)
	for m in all:
		PainterTreeSettle.set_param(m, &"crown_occ", crown_occ)
		PainterTreeSettle.set_param(m, &"leaf_fall", 1.0 - crown_occ)
		PainterTreeSettle.set_param(m, &"palette", palette)
		PainterTreeSettle.set_param(m, &"role_params", params)
		PainterTreeSettle.set_param(m, &"tone_lo", tone_lo)
		PainterTreeSettle.set_param(m, &"tone_hi", tone_hi)
		PainterTreeSettle.set_param(m, &"cut_amp", cut)
		PainterTreeSettle.set_param(m, &"cast_amount", cast)
		PainterTreeSettle.set_param(m, &"deposit", deposit)
		PainterTreeSettle.set_param(m, &"haze_amt17", 0.0)
		PainterTreeSettle.set_param(m, &"haze_col17", haze_col)
	if bare_changed:
		impostor.mark_dirty()
		if impostor.enabled and impostor.has_any_atlas():
			if _batches.is_empty():
				_impostor_dirty = false
				sync_impostor()
			else:
				_impostor_dirty = true


## The tree shader a material draws with: the block-in's (`block`) or the strokes', in leaf or in
## a bare season (`is_bare`); `burning` the variant an event's burning tree draws with.
static func shader_path(block: bool, is_bare: bool, burning: bool = false) -> String:
	if burning:
		if block:
			return BLOCKIN_BARE_BURN_SHADER if is_bare else BLOCKIN_BURN_SHADER
		return STROKE_BARE_BURN_SHADER if is_bare else STROKE_BURN_SHADER
	if block:
		return BLOCKIN_BARE_SHADER if is_bare else BLOCKIN_SHADER
	return STROKE_BARE_SHADER if is_bare else STROKE_SHADER


## Brings the painted trees in line with the scatters' rows: grows the new, frees the gone.
func sync() -> void:
	if _map == null:
		return
	_hide_glb()
	_want = wanted(_scatters, _doc, PainterGlbMap.rows_on(_map))
	last_listed = _want.size()
	var dirty := {}
	for key: Vector3i in trees.keys():
		# (An event's tree stays until the event lets go of it: drop() erases it then.)
		if not _want.has(key) and not _held.has(key):
			_erase_tree(key, dirty)
	var todo: Array = []
	for key: Vector3i in _want:
		if trees.has(key):
			_settle.stay(key)
		elif not _pending.has(key):
			todo.append(key)
	_rebuild(dirty)
	_settle.flush()
	if not todo.is_empty():
		_grow(todo, _want)
	# The index of the rows as they are now: a later landing's sync_cells reads what its cells held
	# before it (an index listed after the landing would hold the new rows and erase nothing).
	_cell_keys.clear()
	# The sources are scatters, field plants and test doubles: only some list their cells.
	for scatter in _scatters:
		if is_instance_valid(scatter) and scatter.has_method("cell_keys"):
			_cell_index(scatter)


## sync() for the rows of `cells` of `scatter` alone (its cells_applied: a landing replaced those
## cells' rows and left every other cell's), so the cost follows the landed area, not the map's
## trees: the same trees grow and go as a whole sync would. A source
## without cells (the field plants, an empty list) or not drawn here syncs whole.
func sync_cells(scatter: Node, cells: Array[Vector2i]) -> void:
	if _map == null:
		return
	if cells.is_empty() or not scatter.has_method("cell_keys") or not _scatters.has(scatter):
		sync()
		return
	_landing_animated = WaterGrid.plants_on or WaterGrid.handed()
	var index := _cell_index(scatter)
	var fresh := {}
	var old: Array = []
	for cell: Vector2i in cells:
		var by_asset := PainterTreeRows.drawn_rows(scatter, cell)
		_hide_cell(scatter, cell, by_asset)
		old.append_array(index.get(cell, []))
		var one := {}
		if scatter.visible:
			PainterTreeRows.want_rows(one, by_asset, scatter, _doc)
		fresh.merge(one, true)
		index[cell] = PainterTreeRows.keys_of(by_asset)
	var moved := {}
	for key: Vector3i in fresh:
		moved[Vector2i(key.x, key.z)] = key
	var dirty := {}
	var retire: Array = []
	for key: Vector3i in old:
		if fresh.has(key) or not _want.has(key):
			continue
		var was: Dictionary = _want[key]
		_want.erase(key)
		# (An event's tree stays until the event lets go of it: drop() erases it then.)
		if not trees.has(key) or _held.has(key):
			continue
		# A row that only moved in height keeps its tree, re-placed; another moved row's tree goes
		# when its replacement is installed (the header's swap).
		var to: Variant = moved.get(Vector2i(key.x, key.z))
		if to != null and not trees.has(to) and PainterTreeRows.same_tree(was, fresh[to]):
			_move_tree(key, to, fresh[to]["pos"], dirty)
		elif to != null and not trees.has(to):
			retire.append(key)
		else:
			_leave(key, dirty)
	var todo: Array = []
	for key: Vector3i in fresh:
		_want[key] = fresh[key]
		if trees.has(key):
			_settle.stay(key)
		elif not _pending.has(key):
			todo.append(key)
	last_listed = fresh.size()
	_rebuild(dirty)
	_settle.flush()
	if not todo.is_empty():
		_grow(todo, _want, retire, _eased())
	elif not retire.is_empty() and not _batches.is_empty():
		# (Their replacements grow in a batch already in flight: they go with its last one.)
		(_batches[-1]["retire"] as Array).append_array(retire)
	elif not retire.is_empty():
		_retire(retire, dirty)
		_rebuild(dirty)


## The keys of `scatter`'s mapped rows by cell (PainterTreeRows.keys_of), listed by each whole sync
## and kept by each sync_cells after it.
func _cell_index(scatter: Node) -> Dictionary:
	var id := scatter.get_instance_id()
	if not _cell_keys.has(id):
		var index := {}
		for cell: Vector2i in scatter.cell_keys():
			index[cell] = PainterTreeRows.keys_of(PainterTreeRows.drawn_rows(scatter, cell))
		_cell_keys[id] = index
	return _cell_keys[id]


## _hide_glb() for the chunk nodes of one cell of `scatter` (rows `by_asset`).
func _hide_cell(scatter: Node, cell: Vector2i, by_asset: Dictionary) -> void:
	for asset_id: String in by_asset:
		if PainterTreeSpecies.species_for(asset_id) == "":
			continue
		_hide_node(scatter.get_cell_node(cell, asset_id))
		for node: Node in scatter.get_growing_nodes(cell, asset_id):
			_hide_node(node)


## Frees every painted node, shows the GLB nodes it hid and forgets the map.
func release() -> void:
	_wait_all()
	_tables_host.release()
	_batches.clear()
	_pending.clear()
	_want = {}
	_cell_keys.clear()
	for key: Vector3i in _held:
		var pivot: Node = _held[key]["pivot"]
		if is_instance_valid(pivot):
			pivot.queue_free()
	_held.clear()
	_settle.clear()
	_burn_materials.clear()
	impostor.release_nodes()
	for scatter in _scatters:
		if (
			is_instance_valid(scatter)
			and scatter.child_entered_tree.is_connected(_on_scatter_child)
		):
			scatter.child_entered_tree.disconnect(_on_scatter_child)
		if is_instance_valid(scatter) and scatter.has_meta(HOST_META):
			scatter.remove_meta(HOST_META)
	for id: int in _hidden:
		var node: Variant = _hidden[id]
		if is_instance_valid(node):
			(node as Node3D).visible = true
	_hidden.clear()
	if _root != null and is_instance_valid(_root):
		# Out of the map at once, so a paint in the same frame makes a fresh root of the same name.
		if _root.get_parent() != null:
			_root.get_parent().remove_child(_root)
		_root.queue_free()
	_root = null
	trees.clear()
	cells.clear()
	bush_cells.clear()
	_rows.clear()
	_free_rows.clear()
	_archetypes.clear()
	_arch_pending.clear()
	_layers.clear()
	_dirty_layers.clear()
	_mass_tex = null
	_tex_layers = 0
	_cell_m = CELL_M
	_bush_cell_m = BUSH_CELL_M
	_impostor_dirty = false
	_map = null
	_doc = null
	_scatters = []
	_lod = -99.0


## Active tree render cell width in meters (10 m < 160 m, 20 m on 160-319 m, 30 m on >= 320 m).
func cell_size_m() -> float:
	return _cell_m


## Number of unique archetypes placed in mass_tex for this painted map.
func archetype_count() -> int:
	return _archetypes.size()


## Number of FORMAT_RGBAF layers allocated in mass_tex (each 256x256 RGBA32F layer = 1.0 MB).
func mass_tex_layers() -> int:
	return _tex_layers


## Total VRAM allocated by mass_tex in megabytes (FORMAT_RGBAF).
func mass_tex_vram_mb() -> float:
	return float(_tex_layers)


## Whether trees are being drawn.
func is_active() -> bool:
	return _map != null


## Whether rows are still growing or waiting to be installed, or the tables have not caught up with
## them (PainterTreeTables: the neighbor shading lags the trees by a few frames).
func is_growing() -> bool:
	return not _batches.is_empty() or _tables_host.is_busy()


## Grows and installs everything pending at once, and builds the tables whole (tests and render
## jobs).
func complete() -> void:
	_wait_all()
	_install_some(INF)
	_tables_host.finish()


## The tables host (tests).
func tables_host() -> PainterTreeTables:
	return _tables_host


## Whether the world-space segment `from -> to` intersects any drawn painted tree or bush volume
## (trunk cylinder + tight crown ellipsoid, spatial-cell culled against `cells` and `bush_cells`).
func occluder_hit(from: Vector3, to: Vector3) -> bool:
	if trees.is_empty() or not is_instance_valid(_root) or not _root.is_inside_tree():
		return false
	var inv := _root.global_transform.affine_inverse()
	var lf := inv * from
	var lt := inv * to
	return (
		PainterTreeRows.occluder_hit_store(
			trees, cells, _cell_m, BOUND_GROW, false, lf, lt, _settle.shrinking
		)
		or PainterTreeRows.occluder_hit_store(
			trees, bush_cells, _bush_cell_m, BOUND_GROW, true, lf, lt, _settle.shrinking
		)
	)


## The materials every cell node draws with (0, 1 block-in; 2..4 the stroke levels).
func materials() -> Array[ShaderMaterial]:
	return _materials


# ---------------------------------------------------------------- events


## A held water landing (TerraBridge._trees_reached, through PaintedTreesView): every tree
## and bush in the world x, z box `box` that `grid` (a WaterGrid: depth_world) now holds in water,
## and that has no stamp yet, starts its give-way (WATER_EASE_S, the header's). Returns the trees
## stamped.
func water_reached(grid: WaterGrid, box: Rect2) -> int:
	if grid == null or not is_instance_valid(_root) or not _root.is_inside_tree():
		return 0
	var now := PainterTreeSettle.clock()
	var to_world := _root.global_transform
	var n := 0
	for bush in [false, true]:
		var store: Dictionary = bush_cells if bush else cells
		var m: float = _bush_cell_m if bush else _cell_m
		var local := to_world.affine_inverse() * Vector3(box.position.x, 0.0, box.position.y)
		var far := to_world.affine_inverse() * Vector3(box.end.x, 0.0, box.end.y)
		var c0 := Vector2i(floori(minf(local.x, far.x) / m), floori(minf(local.z, far.z) / m))
		var c1 := Vector2i(floori(maxf(local.x, far.x) / m), floori(maxf(local.z, far.z) / m))
		for cx in range(c0.x, c1.x + 1):
			for cz in range(c0.y, c1.y + 1):
				var cell: Dictionary = store.get(Vector2i(cx, cz), {})
				for key: Vector3i in cell.get("keys", {}):
					var t: Dictionary = trees[key]
					var row: int = t["row"]
					if _settle.shrinking(row):
						continue
					var depth: float = grid.depth_world(to_world * (t["pos"] as Vector3))
					if depth < ScatterHide.DEPTH_M:
						continue
					_settle.water(row, now + water_delay(depth))
					n += 1
	if n > 0 and _tree_tex != null:
		_settle.flush()
	return n


## The seconds a tree the held water reaches at `depth` meters waits before it gives way: 0 at
## WATER_STAGGER_DEPTH and deeper, WATER_STAGGER_S where the water only just covers it.
static func water_delay(depth: float) -> float:
	var deep := clampf(
		(depth - ScatterHide.DEPTH_M) / (WATER_STAGGER_DEPTH - ScatterHide.DEPTH_M), 0.0, 1.0
	)
	return WATER_STAGGER_S * (1.0 - deep)


## The share of its size a tree keeps `since` seconds after its stamp (the shaders'
## live_tree_keep): 1 before, easing to 0 over WATER_EASE_S (PainterTreeSettle.keep).
static func water_keep(since: float) -> float:
	return PainterTreeSettle.keep(since)


## The settle's stamps (tests).
func settle() -> PainterTreeSettle:
	return _settle


## Writes `stamp` into row `row`'s stamp float (PainterTreeSettle; uploaded by upload_table).
func put_stamp(row: int, stamp: float) -> void:
	if row * PainterTreePack.TREE_W * 4 + WATER_TEXEL < _tree_data.size():
		_tree_data[row * PainterTreePack.TREE_W * 4 + WATER_TEXEL] = stamp


## Writes the ghost stamp `stamp` into row `row` (PainterTreeSettle.ghosts; upload_table sends it).
func put_ghost(row: int, stamp: float) -> void:
	if row * PainterTreePack.TREE_W * 4 + GHOST_TEXEL < _tree_data.size():
		_tree_data[row * PainterTreePack.TREE_W * 4 + GHOST_TEXEL] = stamp


## Uploads the tree table whole (a stamp changed).
func upload_table() -> void:
	if _tree_tex != null:
		_tree_tex.update(_tree_image())


## Sets the materials' water_clock (0: no stamp stands, the shaders skip it).
func set_clock(seconds: float) -> void:
	_set_all(WATER_CLOCK, seconds)


## Erases the leaving tree of `key` once its shrink has run, unless a landing or an event wants it
## again; true when it went (its cell joins `dirty`).
func erase_left(key: Vector3i, dirty: Dictionary) -> bool:
	if _want.has(key) or _held.has(key) or not trees.has(key):
		return false
	_erase_tree(key, dirty)
	return true


## Rebuilds the cells of `dirty` and the tables (the settle's erasures).
func rebuild_cells(dirty: Dictionary) -> void:
	_rebuild(dirty)


## Whether a landing's changes ease (a drawn root, and a landing of a live Water stroke or its
## release: WaterGrid.plants_on or handed(); a map's build is not eased).
func _eased() -> bool:
	return _landing_animated and is_instance_valid(_root) and _root.is_inside_tree()


## A landing dropped the tree of `key`: it shrinks out (eased) or goes now.
func _leave(key: Vector3i, dirty: Dictionary) -> void:
	if _eased():
		_settle.leave(key)
	else:
		_erase_tree(key, dirty)


# Event actors: the trees a terrain event takes, burns and lets go (the header's "Event actors").


## Hands the painted tree standing at `position` (a scatter row's place, map frame) to an event:
## the tree leaves its cell's nodes and is drawn by its own five under a pivot added to `parent`
## (a node in the map frame) that the event moves, so no pack is rebuilt and the other trees of the
## cell are untouched. `burning` draws it with the burn shaders (set_burn). The actor is
## {"key", "pivot", "nodes", "burning"}, or {} when no painted tree stands there (not grown yet, a
## species the look leaves as a GLB, a level not painted): the event then keeps its own stand-in.
func take(position: Vector3, parent: Node3D, burning: bool) -> Dictionary:
	var key := PainterTreeSpecies.key_of(position)
	if _map == null or _root == null or not trees.has(key) or _held.has(key):
		return {}
	var t: Dictionary = trees[key]
	var set_of := _materials
	if burning:
		if _burn_materials.is_empty():
			_make_burn_materials()
		set_of = _burn_materials
	var pivot := Node3D.new()
	pivot.name = "PainterEventTree"
	pivot.position = t["pos"]
	var nodes := _make_nodes([key], t["bush"], true, set_of, "PainterEvent")
	for node: Node in nodes:
		if node != null:
			pivot.add_child(node)
	var actor := {"key": key, "pivot": pivot, "nodes": nodes, "burning": burning}
	_held[key] = actor
	parent.add_child(pivot)
	_rebuild_cell(bush_cells if t["bush"] else cells, t["cell"], t["bush"])
	if not t["bush"] and impostor.enabled and impostor.has_any_atlas():
		sync_impostor()
	return actor


## Sets the burn of a burning actor (take): 0 green, the leaves catch from the foot up as it
## rises, gone by about 1.4 and the wood charred, FireSweep.burn_progress's scale.
func set_burn(actor: Dictionary, value: float) -> void:
	if not actor.get("burning", false):
		return
	for node: Node in actor["nodes"]:
		if node != null and is_instance_valid(node):
			(node as GeometryInstance3D).set_instance_shader_parameter(&"burn", value)


## Lets an event's tree go: its pivot is freed and, when its row left the scatter meanwhile (the
## event's change landed) the tree is erased now, else it stands in its cell again (an event that
## was refused or undone).
func drop(actor: Dictionary) -> void:
	drop_all([actor])


## drop() for every actor of `actors` with one rebuild of the tables (an event lets go of all its
## trees at once).
func drop_all(actors: Array) -> void:
	var dirty := {}
	for actor: Dictionary in actors:
		var key: Vector3i = actor["key"]
		if not _held.has(key):
			continue
		_held.erase(key)
		var pivot: Node = actor["pivot"]
		if is_instance_valid(pivot):
			if pivot.get_parent() != null:
				pivot.get_parent().remove_child(pivot)
			pivot.queue_free()
		if not trees.has(key):
			continue
		var t: Dictionary = trees[key]
		if _map != null and not _want.has(key) and not _pending.has(key):
			_erase_tree(key, dirty)
		else:
			dirty[PainterTrees._dirty_key(t["cell"], t["bush"])] = true
	if not dirty.is_empty():
		_rebuild(dirty)


## The burn material set: a copy of each of the five materials with the burn variant of the shader.
func _make_burn_materials() -> void:
	for k in _materials.size():
		var source := _materials[k]
		var m := source.duplicate() as ShaderMaterial
		m.shader = load(PainterTrees.shader_path(k < 2, _bare, true)) as Shader
		for meta: StringName in source.get_meta_list():
			m.set_meta(meta, source.get_meta(meta))
		_burn_materials.append(m)


## Shows the stroke levels of `nodes` (a cell's or an actor's five, see _make_nodes) that `lod`
## draws. A cell whose every tree an event holds keeps its entry with no nodes (take rebuilds it
## empty until drop_all), so a zoom change mid-event finds fewer than five.
static func _show_levels(nodes: Array, lod: float) -> void:
	for k in range(2, mini(nodes.size(), 5)):
		if is_instance_valid(nodes[k]):
			(nodes[k] as Node3D).visible = PainterTrees.level_shown(lod, k - 2)


## How many trees events hold now. Read by tests.
func held_count() -> int:
	return _held.size()


## Every mapped tree row of `scatters` as key -> {"pos", "species", "asset", "cx", "seed"}, and a
## bush's also "box" (PainterTreeBush.box_of; a bush whose asset has not resolved is left out)
## (pure in the rows, the document and the resolved meshes); `glb` adds a GLB map's rows.
static func wanted(scatters: Array, doc: MapDocument, glb := {}) -> Dictionary:
	return PainterTreeRows.wanted(scatters, doc, glb)


## The document's biome density (0..1) at the sample nearest `p`, 0.5 without one.
static func density_at(doc: MapDocument, p: Vector3) -> float:
	return PainterTreeRows.density_at(doc, p)


# ---------------------------------------------------------------- materials


func _make_materials() -> void:
	var stroke := load(STROKE_SHADER) as Shader
	var block := load(BLOCKIN_SHADER) as Shader
	var values: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(UNIFORMS))
	_uniforms = values
	var field := Image.create(1, 1, false, Image.FORMAT_RGBA8)
	# Inert: a collector that ever reaches a tree material hands on this, never the tree shader.
	var placeholder := StandardMaterial3D.new()
	for k in 2 + LEVELS:
		var m := ShaderMaterial.new()
		m.shader = block if k < 2 else stroke
		var own: Dictionary = values["block" if k < 2 else "stroke"]
		for uniform_name: String in own:
			m.set_shader_parameter(uniform_name, str_to_var(own[uniform_name]))
		if k < 2:
			m.set_shader_parameter(&"kind10", float(k))
			if k == 1:
				# The limbs: a stem stands in its own crown's shadow, and the crowns' cool tint
				# would turn brown bark maroon; a neutral step keeps it brown.
				m.set_shader_parameter(&"cast_tint", BARK_CAST_TINT)
		else:
			m.set_shader_parameter(&"pass10", float(k - 2))
			m.set_shader_parameter(&"brushes", PainterTreeBrushes.texture())
		# The shaders' field map (paths, patches under the crowns) has no source in tt-sim: a
		# neutral texel, so no tree mark reads a field that is not there.
		m.set_shader_parameter(&"field16", ImageTexture.create_from_image(field))
		m.set_meta(META, true)
		m.set_meta(WindFoliage.META_STAND_IN, placeholder)
		_materials.append(m)
	fast_material = PainterTreeFast.make_material(_materials[0])
	_tree_data.resize(_tree_cap * PainterTreePack.TREE_W * 4)
	_tree_tex = ImageTexture.create_from_image(_tree_image())
	_set_all(&"tree_tex", _tree_tex)


## Sets a uniform on every tree material and on its ghost's glass wash (PainterTreeSettle.set_param,
## the one write path once a material is built, so a wash never disagrees with its base).
func _set_all(uniform_name: StringName, value: Variant) -> void:
	for m in _all_materials():
		PainterTreeSettle.set_param(m, uniform_name, value)


## The material set and the burning set (empty before the first burning tree).
func _all_materials() -> Array[ShaderMaterial]:
	var all: Array[ShaderMaterial] = []
	all.append_array(_materials)
	all.append_array(_burn_materials)
	if fast_material != null:
		all.append(fast_material)
	if impostor.material != null:
		all.append(impostor.material)
	return all


# ---------------------------------------------------------------- the GLB nodes


func _hide_glb() -> void:
	for scatter in _scatters:
		if is_instance_valid(scatter):
			for child in scatter.get_children():
				_hide_node(child)


func _hide_node(node: Node) -> void:
	if not is_instance_valid(node) or not node is MultiMeshInstance3D or _map == null:
		return
	if PainterTreeSpecies.species_for(str(node.name)) == "" or not (node as Node3D).visible:
		return
	(node as Node3D).visible = false
	_hidden[node.get_instance_id()] = node


func _on_scatter_child(node: Node) -> void:
	# (A chunk node may be named after add_child: look once it is in place.)
	_hide_node.call_deferred(node)


# ---------------------------------------------------------------- growing


## Grows the trees of `keys` (entries of `want`) on the pool; `retire`: the trees they replace
## (the header's swap); `ease`: they grow out of their feet once installed (PainterTreeSettle).
func _grow(keys: Array, want: Dictionary, retire: Array = [], ease := false) -> void:
	var camera := _map.get_viewport().get_camera_3d() if _map.is_inside_tree() else null
	var at := (
		Vector2(camera.global_position.x, camera.global_position.z) if camera else Vector2.ZERO
	)
	keys.sort_custom(
		func(a: Vector3i, b: Vector3i) -> bool:
			var pa: Vector3 = want[a]["pos"]
			var pb: Vector3 = want[b]["pos"]
			return (
				Vector2(pa.x, pa.z).distance_squared_to(at)
				< Vector2(pb.x, pb.z).distance_squared_to(at)
			)
	)
	var jobs: Array = []
	var arch_keys: Array[String] = []
	var arch_specs: Array = []
	for key: Vector3i in keys:
		var w: Dictionary = want[key]
		var spec := PainterTreeArchetypes.spec_for(w)
		var arch_key: String = spec["key"]
		if not _archetypes.has(arch_key) and not _arch_pending.has(arch_key):
			var cached := PainterTreeArchetypes.cached(arch_key)
			if not cached.is_empty():
				_commit_archetype(arch_key, cached)
			else:
				# (Architecture cache is filled on the main thread before any worker reads it.)
				if not bool(spec["bush"]):
					PainterTreeSpecies.architecture(w["species"])
				_arch_pending[arch_key] = true
				arch_keys.append(arch_key)
				arch_specs.append(spec)
		jobs.append({"w": w, "arch_key": arch_key, "basis": spec["basis"]})
		_pending[key] = true
	var arch_out: Array = []
	arch_out.resize(arch_specs.size())
	var arch_groups: Array[int] = []
	for start in range(0, arch_specs.size(), GROW_CHUNK):
		var n := mini(GROW_CHUNK, arch_specs.size() - start)
		arch_groups.append(
			WorkerThreadPool.add_group_task(_grow_arch_job.bind(start, arch_specs, arch_out), n)
		)
	var arch_waited: Array[bool] = []
	arch_waited.resize(arch_groups.size())
	(
		_batches
		. append(
			{
				"keys": keys,
				"jobs": jobs,
				"arch_keys": arch_keys,
				"arch_out": arch_out,
				"arch_groups": arch_groups,
				"arch_waited": arch_waited,
				"arch_next": 0,
				"next": 0,
				"retire": retire.duplicate(),
				"ease": ease,
			}
		)
	)
	_queue_step()


## One unique archetype grown and packed on a worker: reads only its spec, writes only its slot.
static func _grow_arch_job(i: int, start: int, specs: Array, out: Array) -> void:
	out[start + i] = PainterTreeArchetypes.grow_and_pack(specs[start + i])


func _queue_step() -> void:
	if _step_queued:
		return
	_step_queued = true
	(Engine.get_main_loop() as SceneTree).process_frame.connect(_step, CONNECT_ONE_SHOT)


func _step() -> void:
	_step_queued = false
	if _map == null:
		return
	_install_some(INSTALL_MS * 1000.0)
	if not _batches.is_empty():
		_queue_step()


## Installs the grown trees whose archetypes have finished, nearest first, for about `budget_us`
## of this frame; a row erased or moved meanwhile (not in the last sync's rows) is dropped. A
## batch that swaps moved rows (its "retire") waits until its archetypes have grown, then installs
## whole and erases the trees it replaces in the same frame, past the budget.
func _install_some(budget_us: float) -> void:
	var t0 := Time.get_ticks_usec()
	var dirty := {}
	while not _batches.is_empty():
		var b: Dictionary = _batches[0]
		var arch_keys: Array[String] = b["arch_keys"]
		var arch_next: int = b["arch_next"]
		while arch_next < arch_keys.size():
			var achunk := arch_next / GROW_CHUNK
			if not b["arch_waited"][achunk]:
				if not WorkerThreadPool.is_group_task_completed(b["arch_groups"][achunk]):
					break
				WorkerThreadPool.wait_for_group_task_completion(b["arch_groups"][achunk])
				b["arch_waited"][achunk] = true
			var ak := arch_keys[arch_next]
			var packed: Dictionary = b["arch_out"][arch_next]
			PainterTreeArchetypes.store(ak, packed)
			_commit_archetype(ak, packed)
			b["arch_out"][arch_next] = null
			arch_next += 1
			b["arch_next"] = arch_next
		if arch_next < arch_keys.size():
			break
		var keys: Array = b["keys"]
		var next: int = b["next"]
		if next >= keys.size():
			_retire(b["retire"], dirty)
			_batches.pop_front()
			continue
		var swap := not (b["retire"] as Array).is_empty()
		if not swap and Time.get_ticks_usec() - t0 >= budget_us:
			break
		var key: Vector3i = keys[next]
		_pending.erase(key)
		if _want.has(key) and not trees.has(key):
			var job: Dictionary = b["jobs"][next]
			var arch: Dictionary = _archetypes[job["arch_key"]]
			_install_tree(key, job["w"], job["arch_key"], job["basis"], arch, dirty)
			if b["ease"]:
				_settle.arrive(trees[key]["row"])
		b["next"] = next + 1
	_rebuild(dirty)
	_settle.flush()


## Commits a packed archetype into this host's mass_tex layer pool once.
func _commit_archetype(arch_key: String, d: Dictionary) -> void:
	_arch_pending.erase(arch_key)
	if _archetypes.has(arch_key):
		return
	var need: int = d["texels"]
	var layer := -1
	for l in _layers.size():
		if int(_layers[l]["used"]) + need <= PainterTreePack.LAYER_TEXELS:
			layer = l
			break
	if layer < 0:
		layer = _layers.size()
		_layers.append({"used": 0, "arches": []})
	var base: int = _layers[layer]["used"]
	(_layers[layer]["arches"] as Array).append(arch_key)
	_layers[layer]["used"] = base + need
	_dirty_layers[layer] = true
	_archetypes[arch_key] = {"d": d, "layer": layer, "base": base, "texels": need}


## Erases the trees of `keys` a swap replaced (still drawn, no longer wanted, not an event's).
func _retire(keys: Array, dirty: Dictionary) -> void:
	for key: Vector3i in keys:
		if trees.has(key) and not _want.has(key) and not _held.has(key):
			_leave(key, dirty)


## Waits for every chunk in flight (release() and complete()).
func _wait_all() -> void:
	for b: Dictionary in _batches:
		for k in (b["arch_groups"] as Array).size():
			if not b["arch_waited"][k]:
				WorkerThreadPool.wait_for_group_task_completion(b["arch_groups"][k])
				b["arch_waited"][k] = true


func _install_tree(
	key: Vector3i,
	w: Dictionary,
	arch_key: String,
	basis: Basis,
	arch: Dictionary,
	dirty: Dictionary
) -> void:
	var p: Vector3 = w["pos"]
	var d: Dictionary = arch["d"]
	var row: int = _free_rows.pop_back() if not _free_rows.is_empty() else _new_row()
	var e := _rows[row]
	e["hue"] = (PainterTreeSpecies._vnoise(p.x / 11.0 + 40.0, p.z / 11.0 + 40.0) - 0.5) * 0.75
	e["value"] = (PainterTreeSpecies._vnoise(p.x / 11.0 + 90.0, p.z / 11.0 + 7.0) - 0.5) * 0.09
	e["moss"] = smoothstep(0.55, 1.0, float((w["cx"] as Dictionary)["age"]))
	e["layer"] = int(arch["layer"])
	e["base"] = int(arch["base"])
	e["texels"] = int(arch["texels"])
	e["d"] = d
	_write_row(row)
	var bush := bool(d.get("bush", false))
	var cell_m := _bush_cell_m if bush else _cell_m
	var cell := Vector2i(floori(p.x / cell_m), floori(p.z / cell_m))
	var store := bush_cells if bush else cells
	if not store.has(cell):
		store[cell] = {"keys": {}, "nodes": []}
	store[cell]["keys"][key] = true
	dirty[_dirty_key(cell, bush)] = true
	trees[key] = {
		"row": row,
		"d": d,
		"pos": p,
		"basis": basis,
		"cell": cell,
		"species": w["species"],
		"bush": bush,
		"seed": int(w["seed"]),
		"arch_key": arch_key,
	}
	_tables_host.note(key)


## Moves the drawn tree of `old` to key `to` at `pos` (the same XZ: its cell, row, grown shape and
## seed stay); its cell redraws, and the tables' next whole pass places its occluder (a patch now
## would drop its neighbors' crowns for a few frames).
func _move_tree(old: Vector3i, to: Vector3i, pos: Vector3, dirty: Dictionary) -> void:
	# (A copy: a tables pass in flight reads the old entry from its shallow copy of the trees.)
	var t: Dictionary = (trees[old] as Dictionary).duplicate()
	trees.erase(old)
	t["pos"] = pos
	trees[to] = t
	var keys: Dictionary = (bush_cells if t["bush"] else cells)[t["cell"]]["keys"]
	keys.erase(old)
	keys[to] = true
	dirty[_dirty_key(t["cell"], t["bush"])] = true


func _erase_tree(key: Vector3i, dirty: Dictionary) -> void:
	var t: Dictionary = trees[key]
	var row: int = t["row"]
	var e := _rows[row]
	# Shared archetype slices remain resident in mass_tex until release(), so erasing a tree never
	# dirties or re-uploads mass_tex.
	e["layer"] = -1
	e["texels"] = 0
	e["d"] = null
	_free_rows.append(row)
	_settle.forget(key, row)
	put_stamp(row, 0.0)
	var bush: bool = t["bush"]
	((bush_cells if bush else cells)[t["cell"]]["keys"] as Dictionary).erase(key)
	dirty[_dirty_key(t["cell"], bush)] = true
	trees.erase(key)


## A dirty set's key: a tree cell as itself, a bush cell as (x, z, 1).
static func _dirty_key(cell: Vector2i, bush: bool) -> Variant:
	return Vector3i(cell.x, cell.y, 1) if bush else cell


func _new_row() -> int:
	_rows.append({"layer": -1, "texels": 0, "base": 0})
	if _rows.size() > _tree_cap:
		_tree_cap *= 2
		_tree_data.resize(_tree_cap * PainterTreePack.TREE_W * 4)
		_tree_tex = ImageTexture.create_from_image(_tree_image())
		_set_all(&"tree_tex", _tree_tex)
	return _rows.size() - 1


# ---------------------------------------------------------------- the tables and the cells


## Uploads the changed layers and the tree table, rebuilds the row map and the occluders, and
## rebuilds the `dirty` cells. Defers impostor rebuilds until streaming batches settle (O(N) once
## per settled batch instead of O(N^2) per 2 ms install frame).
func _rebuild(dirty: Dictionary) -> void:
	var settle_impostor := _impostor_dirty and _batches.is_empty()
	if dirty.is_empty() and _dirty_layers.is_empty() and not _tree_dirty and not settle_impostor:
		return
	var touched := not dirty.is_empty() or not _dirty_layers.is_empty() or _tree_dirty
	if touched:
		_flush()
		_tables()
		for k: Variant in dirty:
			if k is Vector3i:
				_rebuild_cell(bush_cells, Vector2i(k.x, k.y), true)
			else:
				_rebuild_cell(cells, k, false)
		impostor.mark_dirty()
		_impostor_dirty = true
	if _impostor_dirty and _batches.is_empty():
		_impostor_dirty = false
		if impostor.enabled and impostor.has_any_atlas():
			sync_impostor()
	if touched:
		changed.emit()


## Ensures the impostor material holds current uniforms, rebuilds its MultiMesh, and applies zoom.
func sync_impostor() -> void:
	if impostor.material == null and not _materials.is_empty():
		impostor.ensure_material(_materials[0])
		if _tree_tex != null:
			impostor.material.set_shader_parameter(&"tree_tex", _tree_tex)
		if _tables_host.row_map != null:
			impostor.material.set_shader_parameter(&"row_map", _tables_host.row_map)
		if _tables_host.occ_tex != null:
			impostor.material.set_shader_parameter(&"occ_tex", _tables_host.occ_tex)
	impostor.rebuild(self, _root, _bare)
	var fade_active := CanopyFade.live() or _settle.has_ghosts()
	impostor.update_zoom(self, _camera(), _lod_now(), fade_active)


func _camera() -> Camera3D:
	return _map.get_viewport().get_camera_3d() if _map != null and _map.is_inside_tree() else null


func _layer_image(l: int) -> Image:
	var buf := PackedFloat32Array()
	if l < _layers.size():
		for arch_key: String in _layers[l]["arches"]:
			var arch: Dictionary = _archetypes[arch_key]
			buf.append_array((arch["d"] as Dictionary)["data"])
	buf.resize(PainterTreePack.LAYER_TEXELS * 4)
	return Image.create_from_data(
		PainterTreePack.W, PainterTreePack.W, false, Image.FORMAT_RGBAF, buf.to_byte_array()
	)


func _write_row(row: int) -> void:
	var e := _rows[row]
	var r := PainterTreePack.tree_row(
		e["d"], e["layer"], e["base"], row, e["hue"], e["value"], 0.0, e["moss"]
	)
	var w := row * PainterTreePack.TREE_W * 4
	for k in r.size():
		_tree_data[w + k] = r[k]
	_tree_data[w + WATER_TEXEL] = _settle.stamps.get(row, 0.0)
	_tree_data[w + GHOST_TEXEL] = _settle.ghosts.get(row, 0.0)
	_tree_dirty = true


func _tree_image() -> Image:
	return Image.create_from_data(
		PainterTreePack.TREE_W, _tree_cap, false, Image.FORMAT_RGBAF, _tree_data.to_byte_array()
	)


func _flush() -> void:
	if not _dirty_layers.is_empty():
		if _layers.size() > _tex_layers or _mass_tex == null:
			# Bounded by the archetype pool (typically 2-6 FORMAT_RGBAF layers = 2-6 MB flat,
			# independent of tree instance count).
			_tex_layers = maxi(_layers.size() + 1, 2)
			var images: Array[Image] = []
			for l in _tex_layers:
				images.append(_layer_image(l))
			_mass_tex = Texture2DArray.new()
			_mass_tex.create_from_images(images)
			_set_all(&"mass_tex", _mass_tex)
		else:
			for l: int in _dirty_layers:
				_mass_tex.update_layer(_layer_image(l), l)
		_dirty_layers.clear()
	if _tree_dirty:
		_tree_tex.update(_tree_image())
		_tree_dirty = false


## The row map (each tree's role rows and its eight nearest crowns) and the occluder table: the new
## trees' lines now, the whole tables on a worker (PainterTreeTables).
func _tables() -> void:
	_tables_host.update(maxi(_tree_cap, _rows.size()))


func _bind_tables(row_map: ImageTexture, occ_tex: ImageTexture) -> void:
	_set_all(&"row_map", row_map)
	_set_all(&"occ_tex", occ_tex)


## The slots of tree data `d` a stroke node runs now: every slot in a bare season, else the live
## prefix (the rest are roots the shader's burial test kills).
func _slot_units(d: Dictionary) -> int:
	return int(d["n_slots"]) if _bare else int(d["n_live"])


## Makes the stroke levels' instances of every cell again (the slot counts changed, not the trees).
func _restroke() -> void:
	for bush in [false, true]:
		var store: Dictionary = bush_cells if bush else cells
		var per_slot := BUSH_SLOT_PER_INST if bush else PainterTreePack.SLOT_PER_INST
		for cell: Vector2i in store:
			var c: Dictionary = store[cell]
			var nodes: Array = c["nodes"]
			if nodes.size() < 5:
				continue
			var buf := PackedFloat32Array()
			for key: Vector3i in c["keys"]:
				if _held.has(key):
					continue
				var t: Dictionary = trees[key]
				var basis: Basis = t.get("basis", Basis.IDENTITY)
				var xf := Transform3D(basis, t["pos"])
				PainterTreePack.add_instances(buf, xf, t["row"], _slot_units(t["d"]), per_slot)
			for k in range(2, 5):
				if nodes[k] != null and is_instance_valid(nodes[k]):
					var mm: MultiMesh = (nodes[k] as MultiMeshInstance3D).multimesh
					mm.instance_count = buf.size() / 16
					MultiMeshCpu.set_buffer(mm, buf)


## Rebuilds the nodes of `cell` in `store` (cells, or bush_cells when `bush`: smaller blocks, no
## limb ribbon, its slot left null).
func _rebuild_cell(store: Dictionary, cell: Vector2i, bush: bool) -> void:
	var c: Dictionary = store.get(cell, {})
	if c.is_empty():
		return
	for node: Node in c["nodes"]:
		if is_instance_valid(node):
			if node.get_parent() != null:
				node.get_parent().remove_child(node)
			node.queue_free()
	c["nodes"] = []
	var keys: Dictionary = c["keys"]
	if keys.is_empty() or _root == null:
		store.erase(cell)
		return
	# A tree an event holds (take) is drawn by its own nodes, not by the cell's.
	var live: Array = []
	for key: Vector3i in keys:
		if not _held.has(key):
			live.append(key)
	if live.is_empty():
		return
	var name_stem := "%s_%d_%d" % ["PainterBush" if bush else "PainterTree", cell.x, cell.y]
	var made := _make_nodes(live, bush, false, _materials, name_stem)
	for node: Node in made:
		if node != null:
			_root.add_child(node)
	c["nodes"] = made


## The five nodes (block ellipsoids, limbs, stroke levels 0..2; null where a bush has none) that
## draw the trees `keys` with `materials`, and for a cell (an event's tree keeps the one full-shader
## node) the masses' shadow twin. Instances stand at the trees' places, or at the origin when
## `local` (an event's tree: its pivot node stands at the place and moves it).
func _make_nodes(
	keys: Array, bush: bool, local: bool, materials: Array[ShaderMaterial], name_stem: String
) -> Array:
	var per_ell := BUSH_ELL_PER_INST if bush else PainterTreePack.ELL_PER_INST
	var per_slot := BUSH_SLOT_PER_INST if bush else PainterTreePack.SLOT_PER_INST
	var bufs: Array[PackedFloat32Array] = [
		PackedFloat32Array(), PackedFloat32Array(), PackedFloat32Array()
	]
	var box := AABB()
	var first := true
	for key: Vector3i in keys:
		var t: Dictionary = trees[key]
		var d: Dictionary = t["d"]
		var basis: Basis = t.get("basis", Basis.IDENTITY)
		var xf := Transform3D(basis, Vector3.ZERO if local else t["pos"])
		var row: int = t["row"]
		PainterTreePack.add_instances(bufs[0], xf, row, int(d["n_ell"]), per_ell)
		PainterTreePack.add_instances(
			bufs[1], xf, row, int(d["n_seg"]), PainterTreePack.SEG_PER_INST
		)
		PainterTreePack.add_instances(bufs[2], xf, row, _slot_units(d), per_slot)
		var b := PainterTreePack.transformed_aabb(d["aabb"], xf)
		box = b if first else box.merge(b)
		first = false
	# A tree that falls sweeps a sphere of its own height round its foot.
	var reach := BOUND_GROW if not local else maxf(box.size.y, 4.0)
	var meshes: Array[Mesh] = [
		PainterTreeMeshes.block(per_ell, bush),
		null if bush else PainterTreeMeshes.ribbon(),
		PainterTreeMeshes.strokes(0, per_slot),
		PainterTreeMeshes.strokes(1, per_slot),
		PainterTreeMeshes.strokes(2, per_slot)
	]
	var nodes: Array = []
	for k in meshes.size():
		if meshes[k] == null:
			nodes.append(null)
			continue
		var node := MultiMeshInstance3D.new()
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_custom_data = true
		mm.mesh = meshes[k]
		var buf: PackedFloat32Array = bufs[mini(k, 2)]
		mm.instance_count = buf.size() / 16
		# Readable on the CPU: the first avatar shade ray after a load walks every node
		# (AvatarShadeCache), and a buffer-only MultiMesh answered it with a GPU readback.
		MultiMeshCpu.set_buffer(mm, buf)
		node.multimesh = mm
		node.material_override = materials[k]
		node.custom_aabb = box.grow(reach)
		node.name = "%s_%d" % [name_stem, k]
		node.set_meta(META, true)
		node.cast_shadow = (
			GeometryInstance3D.SHADOW_CASTING_SETTING_ON
			if k < 2
			else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		)
		if k >= 2:
			node.visible = level_shown(_lod_now(), k - 2)
		nodes.append(node)
	if not local and fast_material != null and nodes[0] != null:
		PainterTreeFast.split_masses(nodes, fast_material, materials[0], name_stem, META)
	return nodes


# ---------------------------------------------------------------- stroke levels


## Whether stroke level `level` shows at `lod`.
static func level_shown(lod: float, level: int) -> bool:
	return absf(clampf(lod, 0.0, 2.0) - float(level)) < 0.999


## The stroke level for an orthographic camera of `size` meters.
static func lod_for(size: float) -> float:
	return 1.0 - log(maxf(size, 0.01) / HOME_SIZE) / log(2.0)


func _lod_now() -> float:
	if _map == null or not _map.is_inside_tree():
		return 1.0
	var camera := _map.get_viewport().get_camera_3d()
	if camera == null or camera.projection != Camera3D.PROJECTION_ORTHOGONAL:
		return 1.0
	return lod_for(camera.size)


func _watch() -> void:
	if _watching:
		return
	_watching = true
	(Engine.get_main_loop() as SceneTree).process_frame.connect(_on_frame)


func _on_frame() -> void:
	if _map == null:
		_watching = false
		(Engine.get_main_loop() as SceneTree).process_frame.disconnect(_on_frame)
		return
	var ghosting := _settle.has_ghosts()
	PainterTreeFast.follow_fade(fast_material, _bare, ghosting)
	for m in _materials:
		PainterTreeSettle.glass(m, ghosting)
	PainterTreeSettle.glass(fast_material, ghosting)
	if get_meta(&"water_version", -1) != CanopyFade.water_version:
		# The Water stroke's trail (CanopyFade.water_params).
		set_meta(&"water_version", CanopyFade.water_version)
		var params := CanopyFade.water_params()
		for key: StringName in params:
			_set_all(key, params[key])
	var fade_active := CanopyFade.live() or ghosting
	var cam := _camera()
	if impostor.enabled and impostor.prepare_for_camera(self, _map, cam, _bare, fade_active):
		sync_impostor()
	var lod := _lod_now()
	var want_imp := impostor.should_activate(cam, fade_active)
	if is_equal_approx(lod, _lod) and want_imp == impostor.active:
		return
	_lod = lod
	for m in _materials:
		PainterTreeSettle.set_param(m, &"lod_level", lod)
	if fast_material != null:
		PainterTreeSettle.set_param(fast_material, &"lod_level", lod)
	for store: Dictionary in [cells, bush_cells]:
		for cell: Vector2i in store:
			_show_levels(store[cell]["nodes"], lod)
	for key: Vector3i in _held:
		_show_levels(_held[key]["nodes"], lod)
	if impostor.enabled or impostor.active:
		impostor.update_zoom(self, cam, lod, fade_active)
