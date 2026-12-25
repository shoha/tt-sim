class_name AuthoredScatter
extends Node3D

## The palette scatter of an authored map (map.ttmap rows), built as chunked
## MultiMeshInstance3D children of this node and rebuilt one 10 m cell at a time while a
## brush paints. Play-time loading builds the same nodes with build_all(), so authoring and
## play cannot drift apart. Design: docs/ARCHITECTURE.md "Authored scatter".
##
## Why a Node3D child of the map root and not a RefCounted helper: it owns the chunk nodes
## (freeing it frees them, and nothing else has to track them), it needs the SceneTree for
## the grow-in tweens and for polling worker jobs in _process, and its lifetime is exactly
## the map's, so a map torn down mid-job waits for its workers in _exit_tree instead of
## leaving results for nodes that no longer exist. It sits directly under LevelMap with an
## identity transform, so rows (map frame) land where the GLB scatter path would put them
## and every load-time walk that only sees LevelMap (store_wind_materials,
## FoliageDensityController.apply) still finds it.
##
## Species. Each palette asset id is resolved once per instance (PaletteLibrary.resolve,
## then WindFoliage.apply_material with the level's foliage overrides) and its mesh and
## materials are kept for the session. Rebuilding a cell never creates a material, so the
## foliage AA shader swap and wind re-tuning done at load stay
## valid. A species first painted mid-session is new, though: species_added carries its
## wind materials, and the owner hands them to GameMap.adopt_foliage_materials() (AA
## variant) and LevelEnvironmentManager.add_wind_materials() (wind
## re-tuning), the same bookkeeping load-time materials get.
##
## Cells. One MultiMeshInstance3D per (asset id, cell), named
## `<asset stem>_MultiMesh_c<x>_<z>` (always suffixed, unlike the GLB path's single-cell
## species), so a rebuild never renames a neighbor. Instances are ordered by a hash of the
## instance itself seeded by that name (ScatterRows.instance_order), not by their index, so the
## prefix the zoom-keyed ground thinning draws (FoliageDensityController) keeps the same
## instances when others are added or removed. A row's identity
## is its X, Z and scale (ScatterRows.row_keys), so a height edit that moves Y keeps it the
## same instance; move_rows() rewrites moved instances in place.
##
## Grow-in. set_cells() with animation splits each rebuilt cell: rows that were already
## there stay in the cell's node untouched, and rows that are new go to a temporary
## `..._grow<n>` node that grows in and is then merged back. The motion is ScatterArrival's:
## staged by size class on a brush landing, plants overshooting a little and rippling out from
## the brush center the landing carries (through per-node instance uniforms every wind shader
## variant reads), rocks dropping in through their own instance transforms. Instances an
## animated rebuild removes shrink away (ScatterShrink); an unanimated rebuild (a prop being
## rotated or scaled in place) replaces them at once.
##
## Brushes. attach_document() plus request_region(rect) regenerate the cells a painted
## rectangle can affect (ScatterRegen: the cells it touches plus each species' relation
## halo) on WorkerThreadPool from a copy of the document's masks, and apply finished jobs
## on the main thread, latest request wins per cell, newest and nearest the brush first within
## a per-frame budget (ScatterApply). A rebuild leaves an asset whose rows did not change
## alone, and a grow-in merges into its cell's node with the asset's other grow-ins
## (MERGE_BATCH), not one rebuild each. A biome's asset scenes load on
## background threads as soon as it is registered (prepare_biome), species resolve one per
## frame as they arrive, and a finished job waits for its species rather than loading them
## on the spot. rows_by_asset() gives the current rows back in the document's form for
## saving.

## Emitted when a species with wind is resolved, with the wind ShaderMaterials it created.
## After load, these need GameMap.adopt_foliage_materials() and
## LevelEnvironmentManager.add_wind_materials().
signal species_added(materials: Array[ShaderMaterial])
## Emitted after set_cells() (and so after every applied brush job) with the cells rebuilt.
signal cells_applied(cells: Array[Vector2i])

const NODE_INFIX := "_MultiMesh"
## FoliageDensityController, by path so the play code stays off the start-up graph (boot2).
const DENSITY_CONTROLLER := "res://scenes/states/playing/foliage_density_controller.gd"
## Node metadata caching whether a chunk holds tiny ground-cover scatter (pebbles, flowers, litter,
## sprigs, small ferns) before PainterGrassMarks can swap multimesh.mesh.
const META_TINY_GROUND_COVER := &"is_tiny_ground_cover_chunk"
## Node metadata caching solid chunk classification before PainterSurfaces swaps surface materials.
const META_OVERVIEW_SOLID := &"is_overview_solid_chunk"
const META_SMALL_SOLID := &"is_small_overview_solid_chunk"
const GROWING_INFIX := "_grow"
## The held give-way's per-node sand ring clear (shaders/live_water_hide.gdshaderinc).
const SHORE_CLEAR_UNIFORM := &"live_shore_clear"
## How long a new instance takes to grow in. Long enough to read as growth rather than a
## pop at the game camera, short enough that a stroke does not trail a wave behind it.
const GROW_SECONDS := 0.35
## At most this many regeneration jobs at once, never over half the cores: the pool runs
## low-priority tasks on 0.3 of its threads (7 of 24), so 6 leaves one for GLB loads.
const MAX_JOBS := 6
## Species resolved per frame by _process (_warm_species;
## docs/history/performance_log.md "Authored scatter").
const SPECIES_PER_FRAME := 1
## Finished grow-ins of one asset in one cell that wait to be merged into its settled node
## together while others are still growing (each merge rebuilds the node).
const MERGE_BATCH := 3
## Every instance joins it.
const GROUP := &"authored_scatter"

## Palette root species are resolved from.
var palette_root: String = PaletteLibrary.DEFAULT_ROOT
## The level's foliage overrides ("<category>_sway_speed" ...), baked into each species'
## wind material when it is resolved.
var foliage_overrides: Dictionary = {}
## Unused (zoom-keyed ground thinning does the job of a primitive budget): nothing reads it.
## Kept only so the many tests that still assign it compile.
var budget: int = -1
## Seconds the staged arrival and shrink-out are given; 0 builds new instances in place (no
## animation).
var grow_seconds: float = GROW_SECONDS
## Microseconds of the last set_cells() call and of the last worker job, for measurement.
var last_apply_usec: int = 0
var last_worker_usec: int = 0
## Draw each species once, invisibly, as it resolves (PipelineWarmer); off to measure.
var warm_pipelines: bool = true
## Let live requests show provisional results; off to measure against latest-wins alone.
var live_applies: bool = true
## Skip unchanged assets and batch grow-in merges (the class comment); off to measure the full
## rebuild.
var lean_rebuild: bool = true
## Test hook: the regeneration jobs in flight at most, in place of half the cores (MAX_JOBS at
## most); 0 holds every job back, as a pool too busy to start one would. -1: the default.
var dispatch_limit: int = -1
## Which finished jobs land each frame (coalesced, nearest first, within a budget).
var landing: ScatterApply = ScatterApply.new()
## Props (AuthoredProps) whose rocks regeneration grows no twin inside (RockKeep.blockers_of),
## read when a cell is requested (ScatterRegen "Blockers").
var blocker_source: AuthoredScatter = null
## The grass-mass anchors of the rows (ScatterMass: compact per-(cell, asset) parallel
## PackedFloat32Array (dx, dz) store, with legacy flat Dictionary compatibility): merged from each
## applied job on the main thread, set from a level's anchors entry by MapSourceLoader after
## begin_build(), saved through ScatterMass.anchors_entry(), and handed to every MultiMesh this
## node builds. clear() resets it to an empty compact store.
var mass_anchors: Dictionary = ScatterMass.new_compact()
## Integer multiple of 10 m regen cells merged into one render MultiMesh cell (1 = 10 m below
## 160 m, 2 = 20 m on 160-319 m maps, 3 = 30 m on >= 320 m maps). Keeps 10 m brush regen
## granularity intact while cutting foliage scene nodes 4x-9x on large maps.
var render_cell_factor: int = 1
## Macro render MultiMesh factor for sparse non-wind solids (rocks, boulders, stumps, logs):
## 1 (< 160 m), 4 (40 m on 160-319 m), 6 (60 m on >= 320 m). Cuts solid nodes 4x on 512 m maps.
var solid_render_cell_factor: int = 1
## Rows drawn collapsed where new water stands until their regeneration lands: a ScatterHide that
## TerraBridge makes on its first hide (by path, so the start-up graph holds no ScatterHide), or
## null. TerraBridge hides and shows the rows; the painted trees read its shown_rows.
var hidden: Variant = null

## asset id -> {"mesh", "wind_category", "stem", "materials", "by_shader", "height", "stage"},
## or {} for an id that did not resolve (its rows are kept, nothing is built).
var _species: Dictionary = {}
## cell -> brush center (Vector2, map XZ) of the landing rebuild_cells() is applying, else empty.
var _centers: Dictionary = {}
## cell -> {asset id -> PackedFloat32Array}: the rows every node of the cell is built from.
var _cells: Dictionary = {}
## cell -> {asset id -> PackedInt64Array}: row_keys of those rows, kept with them.
var _keys: Dictionary = {}
## cell -> {asset id -> MultiMeshInstance3D}: the settled node of each asset in the cell.
var _nodes: Dictionary = {}
## cell -> {asset id -> Array of {"node", "keys", "tween"}}: instances still growing in.
var _growing: Dictionary = {}
## cell -> {asset id -> PackedInt32Array}: for each instance of the settled node, in
## instance order, the index of its row in _cells, so move_rows() can rewrite single
## instances in place.
var _orders: Dictionary = {}
var _grow_serial: int = 0
var _document: MapDocument = null
var _regen: ScatterRegen = null
## In-flight jobs: {"id": WorkerThreadPool task id, "job": Dictionary, "result": Dictionary}.
var _jobs: Array[Dictionary] = []
## Jobs done on the worker, waiting for their species ("needs": asset ids) to resolve.
var _finished: Array[Dictionary] = []
## asset id -> resource path of a threaded load started by prepare_biome().
var _loading: Dictionary = {}
## Nodes whose MultiMesh the current set_cells() built, which get their visible count when it
## finishes. Untyped: a node freed later in the same rebuild must not break the loop that skips it.
var _touched: Array = []
## True between begin_build() and end_build(): set_cells() skips the visible-count pass.
var _budget_deferred: bool = false
## render_cell -> {regen_cell: true}: occupied 10 m cells inside each macro render cell (when
## render_cell_factor > 1), so aggregating a render chunk is O(factor^2), never O(total cells).
var _render_subcells: Dictionary = {}
## solid_render_cell -> {regen_cell: true}: occupied 10 m cells inside each macro solid cell.
var _solid_render_subcells: Dictionary = {}
## Created on first use (never in a headless run, so tests see no extra child).
var _warmer: PipelineWarmer = null


## A new, empty instance named for the scene tree; add it under LevelMap before building
## with animation (tweens need the tree).
static func create(
	root: String = PaletteLibrary.DEFAULT_ROOT, overrides: Dictionary = {}
) -> AuthoredScatter:
	var scatter := AuthoredScatter.new()
	scatter.name = "AuthoredScatter"
	scatter.palette_root = root
	scatter.foliage_overrides = overrides
	return scatter


## The name of the settled node of `asset_id` in `cell`.
static func node_name_for(asset_id: String, cell: Vector2i) -> String:
	return asset_id.validate_node_name() + NODE_INFIX + ScatterChunker.cell_suffix(cell)


## A stable identity per row from its X, Z and scale, never its Y or rotation, so a height
## edit keeps every instance the same one (ScatterRows.row_keys).
static func row_keys(bits: PackedInt32Array) -> PackedInt64Array:
	return ScatterRows.row_keys(bits)


## Rows per asset regrouped by 10 m cell: cell -> {asset id -> PackedFloat32Array}.
static func rows_by_cell_of(asset_rows: Dictionary) -> Dictionary:
	var by_cell := {}
	for asset_id in asset_rows:
		var split := ScatterRegen.split_by_cell(asset_rows[asset_id])
		for cell in split:
			if not by_cell.has(cell):
				by_cell[cell] = {}
			by_cell[cell][asset_id] = split[cell]
	return by_cell


func _ready() -> void:
	set_process(false)
	add_to_group(GROUP)
	# Species resolved off-tree (the play-time load) are warmed once the map is installed.
	_warm_resolved.call_deferred()


func _warm_resolved() -> void:
	for asset_id: String in _species:
		if _mapped_tree_kind(asset_id) == 0:
			_warm(_species[asset_id])


## Draws a resolved species once, invisibly, so its draw-time pipelines compile now.
func _warm(species: Dictionary) -> void:
	if species.is_empty() or not warm_pipelines or not PipelineWarmer.available(self):
		return
	if _warmer == null:
		_warmer = PipelineWarmer.new()
		_warmer.name = "PipelineWarmer"
		add_child(_warmer)
	_warmer.warm(species.mesh, String(species.stem), String(species.wind_category))


func _exit_tree() -> void:
	# A task handed to WorkerThreadPool must be waited on; the results are dropped (stop them).
	for entry in _jobs:
		(entry.cancel as Semaphore).post()
	for entry in _jobs:
		WorkerThreadPool.wait_for_task_completion(entry.id)
	_jobs.clear()
	_finished.clear()
	# Collect threaded loads nobody resolved, so the loader releases them.
	for path in _loading.values():
		ResourceLoader.load_threaded_get(path)
	_loading.clear()


func _process(_delta: float) -> void:
	if _regen != null:
		var usec := landing.collect(_jobs, _finished, _regen)
		last_worker_usec = usec if usec >= 0 else last_worker_usec
	_warm_species()
	if _regen != null:
		landing.land(self, _finished, _regen)
		_dispatch_jobs()
	if not is_regenerating() and _loading.is_empty():
		set_process(false)


## Builds every cell of a whole map's rows (asset id -> flat rows, MapDocument.scatter's
## form) with no animation, replacing whatever was built. The play-time load path.
func build_all(asset_rows: Dictionary) -> void:
	clear()
	set_cells(rows_by_cell_of(asset_rows), false)


## Configures adaptive render MultiMesh chunking for a map of maximum horizontal extent `extent_m`
## (10 m < 160 m, 20 m on 160-319 m, 30 m on >= 320 m; sparse solids 40 m / 60 m) while keeping
## 10 m brush regen cells intact.
func configure_for_extent(extent_m: float) -> void:
	render_cell_factor = ScatterChunker.render_cell_factor_for_extent(extent_m)
	solid_render_cell_factor = ScatterChunker.solid_render_cell_factor_for_extent(extent_m)


## Configures adaptive render chunking from `doc`'s extent.
func configure_for_document(doc: MapDocument) -> void:
	if doc == null:
		return
	var ext := doc.extent_m()
	configure_for_extent(maxf(ext.x, ext.y))


## Width of one render MultiMesh cell in world meters.
func render_cell_size_m() -> float:
	return ScatterChunker.CHUNK_SIZE_WORLD_UNITS * float(render_cell_factor)


## Render MultiMesh cell factor used by `asset_id` (macro solid factor for non-tiny non-wind
## solids on large maps, else `render_cell_factor`).
func render_cell_factor_for_asset(asset_id: String = "") -> int:
	if solid_render_cell_factor > render_cell_factor and not asset_id.is_empty():
		var sp: Variant = _species.get(asset_id)
		if sp is Dictionary and bool((sp as Dictionary).get("overview_solid", false)):
			return solid_render_cell_factor
	return render_cell_factor


## Maps a 10 m brush regen cell to its enclosing render MultiMesh cell (for `asset_id` when given).
func render_cell_for(cell: Vector2i, asset_id: String = "") -> Vector2i:
	return ScatterChunker.render_cell_for(cell, render_cell_factor_for_asset(asset_id))


## Occupied 10 m regen cells inside render cell `rcell`, in deterministic sorted order.
func sub_cells_of(rcell: Vector2i, asset_id: String = "") -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var factor := render_cell_factor_for_asset(asset_id)
	if factor <= 1:
		if _cells.has(rcell):
			out.append(rcell)
		return out
	var table: Dictionary = (
		_solid_render_subcells if factor > render_cell_factor else _render_subcells
	)
	var subs: Dictionary = table.get(rcell, {})
	if subs.is_empty():
		return out
	var raw := subs.keys()
	raw.sort()
	out.assign(raw)
	return out


## Combined rows of `asset_id` across all occupied 10 m sub-cells inside render cell `rcell`.
func render_cell_rows(rcell: Vector2i, asset_id: String) -> PackedFloat32Array:
	if render_cell_factor_for_asset(asset_id) <= 1:
		return _cells.get(rcell, {}).get(asset_id, PackedFloat32Array())
	var subs := sub_cells_of(rcell, asset_id)
	if subs.is_empty():
		return PackedFloat32Array()
	if subs.size() == 1:
		return _cells.get(subs[0], {}).get(asset_id, PackedFloat32Array())
	var joined := PackedFloat32Array()
	for sub: Vector2i in subs:
		var part: PackedFloat32Array = _cells.get(sub, {}).get(asset_id, PackedFloat32Array())
		if not part.is_empty():
			joined.append_array(part)
	return joined


## Replaces the instances of exactly the given cells (cell -> {asset id ->
## PackedFloat32Array}; an asset missing from a cell's dictionary, or a cell with an empty
## one, is removed) and leaves every other cell's nodes untouched, then sets the visible
## counts of the nodes it built (ground thinning). With `animate`, instances new to a cell grow
## in and the rest stay put; without, the cell is rebuilt in place.
func set_cells(rows_by_cell: Dictionary, animate: bool = true) -> void:
	var started := Time.get_ticks_usec()
	var cells: Array[Vector2i] = []
	cells.assign(rows_by_cell.keys())
	rebuild_cells(rows_by_cell, animate)
	finish_cells(cells, started)


## set_cells() without the visible-count pass or the signal, for ScatterApply, which lands one
## result at a time against its frame budget; finish_cells() ends it.
## `centers`: the job's brush center per cell (ScatterRegen "Brush centers"), which stages the
## arrival and ripples it from there (ScatterArrival).
func rebuild_cells(
	rows_by_cell: Dictionary, animate: bool = true, centers: Dictionary = {}
) -> void:
	var grow := animate and grow_seconds > 0.0 and is_inside_tree()
	_centers = centers
	if render_cell_factor <= 1 and solid_render_cell_factor <= 1:
		for cell in rows_by_cell:
			_rebuild_cell(cell, rows_by_cell[cell], grow)
	else:
		_rebuild_cells_macro(rows_by_cell, grow)
	_centers = {}


## Macro-chunked rebuild (render_cell_factor > 1 or solid_render_cell_factor > 1): updates 10 m
## regen cells in `_cells`, then rebuilds each affected render MultiMesh cell ONCE across its
## occupied sub-cells (30 m for grass/flora, 60 m for sparse solids on 512 m maps).
func _rebuild_cells_macro(rows_by_cell: Dictionary, grow: bool) -> void:
	var touched_render: Dictionary = {}
	var old_render_rows: Dictionary = {}
	var old_render_keys: Dictionary = {}
	var use_solid := solid_render_cell_factor > render_cell_factor
	for cell: Vector2i in rows_by_cell:
		var base_rcell := render_cell_for(cell)
		var solid_rcell := (
			ScatterChunker.render_cell_for(cell, solid_render_cell_factor)
			if use_solid
			else base_rcell
		)
		if _centers.has(cell):
			if not _centers.has(base_rcell):
				_centers[base_rcell] = _centers[cell]
			if use_solid and not _centers.has(solid_rcell):
				_centers[solid_rcell] = _centers[cell]
		var old_sub: Dictionary = _cells.get(cell, {})
		var fresh: Dictionary = rows_by_cell[cell]
		var kept := {}
		for asset_id in fresh:
			var rows: PackedFloat32Array = fresh[asset_id]
			if rows.size() >= MapDocument.ROW_STRIDE:
				kept[asset_id] = rows
		var changed_assets := {}
		for source in [old_sub, kept]:
			for asset_id in source:
				changed_assets[asset_id] = true
		for asset_id in changed_assets:
			if use_solid and _mapped_tree_kind(str(asset_id)) == 0 and not _species.has(asset_id):
				_species_for(str(asset_id))
			var rcell := render_cell_for(cell, str(asset_id))
			var prev_r: PackedFloat32Array = old_sub.get(asset_id, PackedFloat32Array())
			var next_r: PackedFloat32Array = kept.get(asset_id, PackedFloat32Array())
			if (
				lean_rebuild
				and prev_r == next_r
				and (_keys.get(rcell, {}) as Dictionary).has(asset_id)
			):
				continue
			if not touched_render.has(rcell):
				touched_render[rcell] = {}
				old_render_rows[rcell] = {}
				old_render_keys[rcell] = (_keys.get(rcell, {}) as Dictionary).duplicate()
			if not (old_render_rows[rcell] as Dictionary).has(asset_id):
				old_render_rows[rcell][asset_id] = render_cell_rows(rcell, str(asset_id))
			touched_render[rcell][asset_id] = true
		if kept.is_empty():
			_cells.erase(cell)
			_erase_subcell(_render_subcells, base_rcell, cell)
			if use_solid:
				_erase_subcell(_solid_render_subcells, solid_rcell, cell)
		else:
			_cells[cell] = kept
			_note_subcell(_render_subcells, base_rcell, cell)
			if use_solid:
				_note_subcell(_solid_render_subcells, solid_rcell, cell)

	for rcell: Vector2i in touched_render:
		var dirty_assets: Dictionary = touched_render[rcell]
		for source in [_nodes.get(rcell, {}), _growing.get(rcell, {})]:
			for asset_id in source:
				if render_cell_rows(rcell, str(asset_id)).is_empty():
					if not (old_render_rows[rcell] as Dictionary).has(asset_id):
						old_render_rows[rcell][asset_id] = PackedFloat32Array()
					dirty_assets[asset_id] = true
		if not _keys.has(rcell):
			_keys[rcell] = {}
		var old_keys_map: Dictionary = old_render_keys[rcell]
		for asset_id in dirty_assets:
			var old_rows: PackedFloat32Array = old_render_rows[rcell].get(
				asset_id, PackedFloat32Array()
			)
			_rebuild_asset(rcell, asset_id, old_rows, old_keys_map.get(asset_id), grow)
		if (_keys[rcell] as Dictionary).is_empty():
			_keys.erase(rcell)

	if hidden != null:
		for cell: Vector2i in rows_by_cell:
			hidden.prune(self, cell)


static func _note_subcell(table: Dictionary, rcell: Vector2i, cell: Vector2i) -> void:
	if not table.has(rcell):
		table[rcell] = {}
	table[rcell][cell] = true


static func _erase_subcell(table: Dictionary, rcell: Vector2i, cell: Vector2i) -> void:
	if table.has(rcell):
		(table[rcell] as Dictionary).erase(cell)
		if (table[rcell] as Dictionary).is_empty():
			table.erase(rcell)


## The brush center of `cell` in the landing being applied (Vector2, map XZ), or null.
func landing_center(cell: Vector2i) -> Variant:
	return _centers.get(cell)


## Ends rebuild_cells() of `cells`: sets the visible counts of the nodes it built, records the
## time since `started_usec` as last_apply_usec and emits cells_applied.
func finish_cells(cells: Array[Vector2i], started_usec: int) -> void:
	_apply_density()
	last_apply_usec = Time.get_ticks_usec() - started_usec
	cells_applied.emit(cells)


## True when every asset id in `ids` has resolved (a finished job waits for its species).
func species_ready(ids: Array) -> bool:
	for asset_id in ids:
		if _mapped_tree_kind(str(asset_id)) != 0:
			continue
		if not _species.has(asset_id):
			return false
	return true


## Moves instances of `asset_id` in `cell` in place: `rows` replaces the cell's rows of that
## asset and must hold the same rows in the same order (only their Y and rotation may
## differ, as after a height edit), and `moved` lists the indices of the rows that changed.
## Only those instances' transforms are rewritten, in every node that draws them; nothing is
## rebuilt, nothing grows or shrinks, and the density budget's visible counts stay as they
## are. Returns false (and changes nothing) when the rows do not match the cell's, so the
## caller can fall back to set_cells().
@warning_ignore("integer_division")
func move_rows(
	cell: Vector2i, asset_id: String, rows: PackedFloat32Array, moved: PackedInt32Array
) -> bool:
	var asset_rows: Dictionary = _cells.get(cell, {})
	var current: PackedFloat32Array = asset_rows.get(asset_id, PackedFloat32Array())
	if current.is_empty() or current.size() != rows.size():
		return false
	asset_rows[asset_id] = rows
	if moved.is_empty():
		return true
	if _mapped_tree_kind(asset_id) != 0 or (_species.get(asset_id, {}) as Dictionary).is_empty():
		return true
	var stride := MapDocument.ROW_STRIDE
	var factor := render_cell_factor_for_asset(asset_id)
	var rcell := render_cell_for(cell, asset_id)
	var rrows := rows
	var row_offset := 0
	if factor > 1:
		for sub: Vector2i in sub_cells_of(rcell, asset_id):
			if sub == cell:
				break
			var part: PackedFloat32Array = _cells.get(sub, {}).get(asset_id, PackedFloat32Array())
			row_offset += part.size() / stride
		rrows = render_cell_rows(rcell, asset_id)
	var flags := PackedByteArray()
	flags.resize(rrows.size() / stride)
	for r in moved:
		var idx := row_offset + r
		if idx >= 0 and idx < flags.size():
			flags[idx] = 1
	var node: MultiMeshInstance3D = _nodes.get(rcell, {}).get(asset_id)
	var order: PackedInt32Array = _orders.get(rcell, {}).get(asset_id, PackedInt32Array())
	if node != null and node.multimesh != null and order.size() == node.multimesh.instance_count:
		var multimesh := node.multimesh
		for i in order.size():
			var r := order[i]
			if r < flags.size() and flags[r] != 0:
				multimesh.set_instance_transform(i, ScatterRows.row_transform(rrows, r))
		if hidden != null:
			hidden.reapply(self, rcell, asset_id)
	var entries: Array = _growing.get(rcell, {}).get(asset_id, [])
	if not entries.is_empty():
		var keys := row_keys(rrows.to_byte_array().to_int32_array())
		for entry in entries:
			var indices := PackedInt32Array()
			for i in keys.size():
				if (entry.keys as Dictionary).has(keys[i]):
					indices.append(i)
			var growing_node: MultiMeshInstance3D = entry.node
			var visible_count := growing_node.multimesh.visible_instance_count
			growing_node.multimesh = ScatterGlbUtils.build_multimesh(
				growing_node.multimesh.mesh,
				_ordered_transforms(asset_id, rcell, rrows, keys, indices),
				mass_anchors
			)
			growing_node.multimesh.visible_instance_count = visible_count
	return true


## Frees every node and forgets every row (resolved species are kept).
func clear() -> void:
	for cell in _growing.keys():
		for asset_id in (_growing[cell] as Dictionary).keys():
			for entry in _growing[cell][asset_id]:
				_free_growing(entry)
	_growing.clear()
	for cell in _nodes:
		for node in (_nodes[cell] as Dictionary).values():
			_free_node(node)
	_nodes.clear()
	_orders.clear()
	_cells.clear()
	_keys.clear()
	_render_subcells.clear()
	_solid_render_subcells.clear()
	mass_anchors = ScatterMass.new_compact()
	if hidden != null:
		hidden.clear()


## Finishes every grow-in now (tests, and before anything reads the settled nodes).
func complete_growth() -> void:
	for cell in _growing.keys():
		for asset_id in (_growing[cell] as Dictionary).keys():
			for entry in (_growing[cell][asset_id] as Array).duplicate():
				_finish_growth(cell, asset_id, entry)


func is_growing() -> bool:
	return not _growing.is_empty()


## The current rows in MapDocument.scatter's form (asset id -> flat rows, cells in sorted
## order), for saving.
func rows_by_asset() -> Dictionary[String, PackedFloat32Array]:
	var cells := _cells.keys()
	cells.sort()
	var pieces := {}
	for cell in cells:
		for asset_id in _cells[cell]:
			if not pieces.has(asset_id):
				pieces[asset_id] = []
			pieces[asset_id].append(_cells[cell][asset_id])
	var flat: Dictionary[String, PackedFloat32Array] = {}
	for asset_id in pieces:
		var joined := PackedFloat32Array()
		for rows in pieces[asset_id]:
			joined.append_array(rows)
		flat[asset_id] = joined
	return flat


## The cells that hold rows now (any order).
func cell_keys() -> Array:
	return _cells.keys()


## The rows of one cell (asset id -> flat rows), or {}.
func cell_rows(cell: Vector2i) -> Dictionary:
	return _cells.get(cell, {})


## The settled node of `asset_id` in `cell` (or its enclosing render cell), or null.
func get_cell_node(cell: Vector2i, asset_id: String) -> MultiMeshInstance3D:
	return _nodes.get(render_cell_for(cell, asset_id), {}).get(asset_id)


## The temporary nodes of `asset_id` in `cell` (or its enclosing render cell) still growing in.
func get_growing_nodes(cell: Vector2i, asset_id: String) -> Array[MultiMeshInstance3D]:
	var nodes: Array[MultiMeshInstance3D] = []
	for entry in _growing.get(render_cell_for(cell, asset_id), {}).get(asset_id, []):
		nodes.append(entry.node)
	return nodes


## The wind ShaderMaterials of a resolved species, or [] (unknown, unresolved or no wind).
func species_materials(asset_id: String) -> Array[ShaderMaterial]:
	var materials: Array[ShaderMaterial] = []
	materials.assign(_species.get(asset_id, {}).get("materials", []))
	return materials


## Starts brush regeneration against `doc`, whose biome masks the brush edits in place.
## Registers every biome it paints; request_region() registers biomes added later.
func attach_document(doc: MapDocument) -> void:
	_document = doc
	configure_for_document(doc)
	_regen = ScatterRegen.for_document(doc)
	_regen.whole_leads = ScatterNative.active()  # lead jobs grow the ground cover too
	_regen.built_surfaces = PackedStringArray(
		PaletteLibrary.surfaces_with_role("built", palette_root)
	)
	_regen.cliff_surfaces = PackedStringArray(
		PaletteLibrary.surfaces_with_role("cliff", palette_root)
	)
	# Read at each request, never at dispatch (ScatterRegen "Blockers").
	_regen.blocker_reader = func() -> PackedFloat32Array:
		return RockKeep.blockers_of(blocker_source)
	_register_biomes()


## Queues regeneration of everything the density samples inside `rect` (world XZ) can
## change. Returns at once; results appear over the next frames. `live`: a brush stroke in
## progress, whose cells show their trees, shrubs and rocks while the brush is still down
## (ScatterRegen "Live cells"); the rows they settle on are the same.
func request_region(rect: Rect2, live: bool = false) -> void:
	if _regen == null:
		push_warning("AuthoredScatter: request_region() before attach_document()")
		return
	_register_biomes()
	_regen.request_region(rect, live and live_applies)
	_regen.cancel_stale(_jobs)
	_dispatch_jobs()
	set_process(true)


## True while regeneration is queued, running, or finished but waiting for its species.
func is_regenerating() -> bool:
	return (
		not _jobs.is_empty()
		or not _finished.is_empty()
		or (_regen != null and _regen.has_pending())
	)


## The scheduler, for tests and measurement.
func get_regen() -> ScatterRegen:
	return _regen


## Starts loading every asset of a biome on background threads, so the first dab of it
## does not stall the main thread on GLB loads (about 0.5 to 1.5 s for a whole biome,
## measured). Called for every biome the document paints; call it as soon as a biome is
## chosen for the brush to get ahead of the first dab. Species are then resolved a couple
## per frame as their loads finish (see _warm_species).
func prepare_biome(biome_id: String) -> void:
	for rule in PaletteLibrary.species(biome_id, palette_root):
		for asset_id in rule.get("assets", []):
			_request_asset(asset_id)
	if not _loading.is_empty():
		set_process(true)


## Every resolved species as asset id -> {"mesh", "wind_category", "height", "flower"} (ids
## that failed to resolve are left out). The meshes are the ones every cell node draws, so a
## material set on one of their surfaces shows in every cell, built now or later (the Painted
## look's stand-ins, PainterSurfaces).
func resolved_species() -> Dictionary:
	var out := {}
	for asset_id: String in _species:
		var record: Dictionary = _species[asset_id]
		if record.has("mesh"):
			out[asset_id] = {
				"mesh": record["mesh"],
				"wind_category": record.get("wind_category", ""),
				"height": record.get("height", 1.0),
				"flower": record.get("flower", false),
			}
	return out


## How many species have been resolved (including ids that failed to).
func resolved_species_count() -> int:
	return _species.size()


## Starts background loads for the given palette asset ids, like prepare_biome() does for
## a biome's assets. The play-time load knows its ids from the document rows, and calls
## this before building so build_all()'s species resolution never loads a GLB on the main
## thread (0.9 to 2.1 s cold for a whole biome, measured).
func prepare_assets(asset_ids: Array) -> void:
	for asset_id in asset_ids:
		_request_asset(asset_id)
	if not _loading.is_empty() and is_inside_tree():
		set_process(true)


## True while an asset started by prepare_assets() or prepare_biome() is still loading or
## loaded but not yet resolved.
func has_prepared_species() -> bool:
	return not _loading.is_empty()


## Resolves prepared species whose background loads have finished, until `budget_usec`
## of main-thread time is spent (at least one, so progress is guaranteed; one species
## costs up to about 10 ms). The play-time load calls it once per frame. Returns how many
## species it resolved.
func resolve_prepared(budget_usec: int) -> int:
	var start := Time.get_ticks_usec()
	var resolved := 0
	for asset_id in _loading.keys():
		if resolved > 0 and Time.get_ticks_usec() - start >= budget_usec:
			break
		if not _asset_loading(asset_id):
			_species_for(asset_id)
			resolved += 1
	return resolved


## Collects every background load still outstanding without resolving it. A scatter that
## is freed outside the tree (a load abandoned mid-way) never runs _exit_tree, so its
## owner calls this first.
func release_prepared() -> void:
	for path in _loading.values():
		ResourceLoader.load_threaded_get(path)
	_loading.clear()


## Starts a build spread over several calls: clears everything, then build_cells() adds
## cells without a visible-count pass each time, and end_build() does it once. The play-time
## load builds this way so a painted 200 ft map (about 100 ms of MultiMesh building) does not
## stall one frame.
func begin_build() -> void:
	clear()
	_budget_deferred = true


## Adds the given cells (cell -> {asset id -> flat rows}) between begin_build() and
## end_build(), with no animation.
func build_cells(rows_by_cell: Dictionary) -> void:
	set_cells(rows_by_cell, false)


## Ends a begin_build() build: sets the visible count of every settled node once.
func end_build() -> void:
	_budget_deferred = false
	_touched.clear()
	for per_asset: Dictionary in _nodes.values():
		for node in per_asset.values():
			_size_node(node)


func _register_biomes() -> void:
	for biome_id in _document.biome_ids:
		if not _regen.has_biome(biome_id):
			_regen.set_biome(biome_id, PaletteLibrary.species(biome_id, palette_root))
			prepare_biome(biome_id)


func _request_asset(asset_id: String) -> void:
	if _mapped_tree_kind(asset_id) != 0:
		return
	if _species.has(asset_id) or _loading.has(asset_id):
		return
	var entry := PaletteLibrary.asset(asset_id, palette_root)
	if entry.is_empty() or String(entry.get("file", "")) == "":
		return
	var path := palette_root.path_join(entry.file)
	# Only imported scenes load on a thread (never headless); a raw GLB resolves in place.
	if not GlbUtils.threaded_loads_safe() or not ResourceLoader.exists(path, "PackedScene"):
		return
	if ResourceLoader.load_threaded_request(path, "PackedScene") == OK:
		_loading[asset_id] = path


func _asset_loading(asset_id: String) -> bool:
	var path: String = _loading.get(asset_id, "")
	if path == "":
		return false
	return ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_IN_PROGRESS


## Resolves up to SPECIES_PER_FRAME species whose loads are done: first those finished
## jobs are waiting for, then preloaded ones, so resolution cost is spread over frames.
func _warm_species() -> void:
	var left := SPECIES_PER_FRAME
	for entry in _finished:
		for asset_id in entry.needs:
			if left == 0:
				return
			if _mapped_tree_kind(str(asset_id)) != 0:
				continue
			if not _species.has(asset_id) and not _asset_loading(asset_id):
				_species_for(asset_id)
				left -= 1
	for asset_id in _loading.keys():
		if left == 0:
			return
		if _mapped_tree_kind(str(asset_id)) != 0:
			continue
		if not _asset_loading(asset_id):
			_species_for(asset_id)
			left -= 1


func _dispatch_jobs() -> void:
	var limit := clampi(OS.get_processor_count() >> 1, 1, MAX_JOBS)
	if dispatch_limit >= 0:
		limit = dispatch_limit
	var batch: Array[Dictionary] = []
	var union_window := Rect2()
	var need_water_dist := false
	var any_live := false
	var group_factor := render_cell_factor if render_cell_factor > 1 else 1
	var max_cells := (
		group_factor * group_factor
		if group_factor > 1
		else (4 if _regen.pending_count() >= 16 else ScatterRegen.DEFAULT_CELLS_PER_JOB)
	)
	while _jobs.size() + batch.size() < limit and _regen.has_pending():
		var job := _regen.take_job(max_cells, -1, group_factor)
		if job.is_empty():  # only cells the brush is still on, their lead jobs out
			break
		batch.append(job)
		if bool(job.get("lead", false)):
			any_live = true
		var w := ScatterRegen.work_window(job.work)
		if w.has_area():
			union_window = w if not union_window.has_area() else union_window.merge(w)
		if not need_water_dist and ScatterRegen.work_needs_water_dist(job.work):
			need_water_dist = true
	if batch.is_empty():
		return
	# Bulk non-live regeneration without water_dist shares one zero-copy COW full snapshot
	# (0.0 ms vs per-job GDScript row slicing). Live/local or water_dist jobs stay cropped so
	# active brush edits never trigger full-map COW copies or full-map distance grids.
	var shared_snapshot: MapDocument = null
	if not any_live and not need_water_dist and (_regen.pending_count() > 16 or batch.size() >= 4):
		shared_snapshot = ScatterRegen.snapshot(_document, Rect2(), false)
	else:
		var shared_rect := (
			ScatterRegen.crop_rect_for(_document, union_window)
			if union_window.has_area()
			else Rect2i()
		)
		if batch.size() == 1 or (shared_rect.has_area() and shared_rect.get_area() <= 65536):
			shared_snapshot = ScatterRegen.snapshot(_document, union_window, need_water_dist)
	for job in batch:
		var snapshot := shared_snapshot
		if snapshot == null:
			snapshot = ScatterRegen.snapshot(
				_document,
				ScatterRegen.work_window(job.work),
				ScatterRegen.work_needs_water_dist(job.work)
			)
		# The blockers its cell's request read (ScatterRegen "Blockers"), not today's props.
		var blockers: PackedFloat32Array = job.get("blockers", PackedFloat32Array())
		var work: Dictionary = RockKeep.with_blockers(job.work, blockers)
		var result := {}
		var cancel := Semaphore.new()
		var task := func() -> void: result.merge(ScatterRegen.run(snapshot, work, cancel))
		var id := WorkerThreadPool.add_task(task, false, "AuthoredScatter regeneration")
		_jobs.append({"id": id, "job": job, "result": result, "cancel": cancel})


func _rebuild_cell(cell: Vector2i, fresh: Dictionary, grow: bool) -> void:
	var old: Dictionary = _cells.get(cell, {})
	var old_keys: Dictionary = _keys.get(cell, {})
	var kept := {}
	for asset_id in fresh:
		var rows: PackedFloat32Array = fresh[asset_id]
		if rows.size() >= MapDocument.ROW_STRIDE:
			kept[asset_id] = rows
	_cells[cell] = kept
	_keys[cell] = {}
	var assets := {}
	for source in [old, kept, _nodes.get(cell, {}), _growing.get(cell, {})]:
		for asset_id in source:
			assets[asset_id] = true
	for asset_id in assets:
		var old_rows: PackedFloat32Array = old.get(asset_id, PackedFloat32Array())
		# Rows that did not change leave every node of the asset as it is.
		var same: bool = old_rows == kept.get(asset_id, PackedFloat32Array())
		if lean_rebuild and old_keys.has(asset_id) and same:
			_keys[cell][asset_id] = old_keys[asset_id]
		else:
			_rebuild_asset(cell, asset_id, old_rows, old_keys.get(asset_id), grow)
	if hidden != null:
		hidden.prune(self, cell)
	if kept.is_empty():
		_cells.erase(cell)
		_keys.erase(cell)


func _rebuild_asset(
	cell: Vector2i, asset_id: String, old_rows: PackedFloat32Array, cached: Variant, grow: bool
) -> void:
	if _mapped_tree_kind(asset_id) != 0:
		var kept_rows := render_cell_rows(cell, asset_id)
		if not kept_rows.is_empty():
			_keys[cell][asset_id] = row_keys(kept_rows.to_byte_array().to_int32_array())
		else:
			_keys[cell].erase(asset_id)
		return
	var species := _species_for(asset_id)
	if species.is_empty():
		return
	var rows := render_cell_rows(cell, asset_id)
	if not grow and not rows.is_empty() and not _growing.get(cell, {}).has(asset_id):
		# Nothing grows or shrinks (the load): keys, order and buffer in one call, native or not.
		var built := ScatterRows.chunk(
			rows,
			null,
			node_name_for(asset_id, cell),
			mass_anchors,
			null,
			sub_cells_of(cell, asset_id),
			asset_id
		)
		_keys[cell][asset_id] = built.keys
		_place_settled(cell, asset_id, built)
		return
	var keys := row_keys(rows.to_byte_array().to_int32_array())
	if not rows.is_empty():
		_keys[cell][asset_id] = keys
	else:
		_keys[cell].erase(asset_id)
	var present := {}
	for key in keys:
		present[key] = true
	var was_growing := {}
	for entry in _growing.get(cell, {}).get(asset_id, []):
		was_growing.merge(entry.keys)
	var old_list := PackedInt64Array()
	if grow:
		# Instances a rebuild removes shrink away instead of vanishing (ScatterShrink); those
		# still growing in, from the size they had reached.
		# `cached`: the old rows' keys, kept with them (null when not kept).
		old_list = cached if cached != null else row_keys(old_rows.to_byte_array().to_int32_array())
		var growing: Array = _growing.get(cell, {}).get(asset_id, [])
		ScatterShrink.start_growing(
			self, species, cell, growing, old_rows, old_list, present, grow_seconds, mass_anchors
		)
	var growing_keys := _refresh_growing(cell, asset_id, rows, keys, present)
	var old_keys := {}
	if grow:
		var removed := PackedInt32Array()
		for i in old_list.size():
			old_keys[old_list[i]] = true
			var key := old_list[i]
			# (A row hidden in new water is gone already: no shrink brings it back.)
			var gone: bool = (
				hidden != null and hidden.has_key_in_render_cell(self, cell, asset_id, key)
			)
			if not (present.has(key) or was_growing.has(key) or gone):
				removed.append(i)
		ScatterShrink.start_rows(self, species, cell, old_rows, removed, grow_seconds, mass_anchors)
	var settled := PackedInt32Array()
	var fresh := PackedInt32Array()
	for i in keys.size():
		if growing_keys.has(keys[i]):
			continue
		if grow and not old_keys.has(keys[i]):
			fresh.append(i)
		else:
			settled.append(i)
	# Growth first, so a cell whose instances are all new keeps its settled node (empty
	# until the merge) rather than freeing it and naming a new one.
	if not fresh.is_empty():
		_start_growth(cell, asset_id, rows, keys, fresh)
	_set_settled(cell, asset_id, rows, keys, settled)


## Drops rows that left the cell from its growing nodes (freeing a node left empty and
## rebuilding one that lost some), keeping every surviving grow-in running from where it
## is. Returns the keys still growing.
func _refresh_growing(
	cell: Vector2i,
	asset_id: String,
	rows: PackedFloat32Array,
	keys: PackedInt64Array,
	present: Dictionary
) -> Dictionary:
	var growing_keys := {}
	var entries: Array = _growing.get(cell, {}).get(asset_id, [])
	for entry in entries.duplicate():
		var entry_keys: Dictionary = entry.keys
		var surviving := {}
		for key in entry_keys:
			if present.has(key):
				surviving[key] = true
		if surviving.is_empty():
			_free_growing(entry)
			entries.erase(entry)
			continue
		if surviving.size() != entry_keys.size():
			entry.keys = surviving
			var indices := PackedInt32Array()
			for i in keys.size():
				if surviving.has(keys[i]):
					indices.append(i)
			var node: MultiMeshInstance3D = entry.node
			var kept := _ordered_transforms(asset_id, cell, rows, keys, indices)
			node.multimesh = ScatterGlbUtils.build_multimesh(
				node.multimesh.mesh, kept, mass_anchors
			)
			ScatterArrival.refreshed(entry, kept)  # dropping rocks stay where their drop has them
			_touched.append(node)
		growing_keys.merge(surviving)
	if entries.is_empty():
		_erase_growing(cell, asset_id)
	return growing_keys


## Builds (or rebuilds, or frees) the settled node of an asset in a cell from the rows at
## `indices`; its visible count follows at finish_cells() (or, for a grow-in merge, at once).
func _set_settled(
	cell: Vector2i,
	asset_id: String,
	rows: PackedFloat32Array,
	keys: PackedInt64Array,
	indices: PackedInt32Array
) -> void:
	var node: MultiMeshInstance3D = _nodes.get(cell, {}).get(asset_id)
	var growing: bool = _growing.get(cell, {}).has(asset_id)
	if indices.is_empty() and not (growing and node != null):
		if node != null:
			_free_node(node)
			_nodes[cell].erase(asset_id)
			if (_nodes[cell] as Dictionary).is_empty():
				_nodes.erase(cell)
			_orders.get(cell, {}).erase(asset_id)
		return
	var built := ScatterRows.chunk(
		rows,
		indices,
		node_name_for(asset_id, cell),
		mass_anchors,
		keys,
		sub_cells_of(cell, asset_id),
		asset_id
	)
	_place_settled(cell, asset_id, built)


## Builds (or rebuilds) a settled node from chunk data (ScatterRows.chunk), keeping the order
## for move_rows().
func _place_settled(cell: Vector2i, asset_id: String, built: Dictionary) -> void:
	var node: MultiMeshInstance3D = _nodes.get(cell, {}).get(asset_id)
	if not _orders.has(cell):
		_orders[cell] = {}
	_orders[cell][asset_id] = built.order
	var sp: Dictionary = _species[asset_id]
	var mesh: Mesh = node.multimesh.mesh if node != null else sp.mesh
	var multimesh := ScatterGlbUtils.multimesh_from_chunk(mesh, built, mass_anchors)
	if node == null:  # never empty here: _set_settled frees an emptied node it does not keep
		var suffix := ScatterChunker.cell_suffix(cell)
		node = ScatterGlbUtils.chunk_node(self, multimesh, sp.stem, sp.wind_category, suffix)
		ScatterGround.set_live_rules(node, sp)
		_tag_chunk_node(node, sp)
		if not _nodes.has(cell):
			_nodes[cell] = {}
		_nodes[cell][asset_id] = node
	else:
		node.multimesh = multimesh
	if hidden != null:
		hidden.reapply(self, cell, asset_id)
	_touched.append(node)


func _start_growth(
	cell: Vector2i,
	asset_id: String,
	rows: PackedFloat32Array,
	keys: PackedInt64Array,
	indices: PackedInt32Array
) -> void:
	var species: Dictionary = _species[asset_id]
	_grow_serial += 1
	var transforms := _ordered_transforms(asset_id, cell, rows, keys, indices)
	var node := _new_chunk_node(asset_id, cell, GROWING_INFIX + str(_grow_serial), transforms)
	var entry_keys := {}
	for i in indices:
		entry_keys[keys[i]] = true
	_touched.append(node)
	var entry := {"node": node, "keys": entry_keys, "tween": create_tween()}
	ScatterArrival.grow_in(entry, species, transforms, _centers.get(cell))
	(entry.tween as Tween).tween_callback(_finish_growth.bind(cell, asset_id, entry))
	if not _growing.has(cell):
		_growing[cell] = {}
	if not _growing[cell].has(asset_id):
		_growing[cell][asset_id] = []
	_growing[cell][asset_id].append(entry)


## Merges finished grow-ins into the cell's settled node: this one, with the asset's others
## that finished before it, once MERGE_BATCH have finished or none is still growing (lean). The
## merged node's visible count is set from its own instance count, as any rebuilt node's.
func _finish_growth(cell: Vector2i, asset_id: String, entry: Dictionary) -> void:
	var entries: Array = _growing.get(cell, {}).get(asset_id, [])
	if not entry in entries:
		return
	entry["done"] = true
	var done := entries.filter(func(e: Dictionary) -> bool: return e.get("done", false))
	if lean_rebuild and done.size() < mini(MERGE_BATCH, entries.size()):
		return  # stays at full size in its own node until the batch merges
	if not lean_rebuild:
		done = [entry]
	for other: Dictionary in done:
		entries.erase(other)
		_free_growing(other)
	if entries.is_empty():
		_erase_growing(cell, asset_id)
	var rows := render_cell_rows(cell, asset_id)
	var keys: PackedInt64Array = _keys.get(cell, {}).get(asset_id, PackedInt64Array())
	if keys.size() * MapDocument.ROW_STRIDE != rows.size():
		keys = row_keys(rows.to_byte_array().to_int32_array())
	var still := {}
	for other in entries:
		still.merge(other.keys)
	var indices := PackedInt32Array()
	for i in keys.size():
		if not still.has(keys[i]):
			indices.append(i)
	_set_settled(cell, asset_id, rows, keys, indices)
	_apply_density()


## A chunk node of this asset in this cell (ScatterGlbUtils.build_chunk, so it matches the
## GLB path's nodes), named with the cell suffix plus `extra`.
func _new_chunk_node(
	asset_id: String, cell: Vector2i, extra: String, transforms: Array[Transform3D]
) -> MultiMeshInstance3D:
	var species: Dictionary = _species[asset_id]
	var node := ScatterGlbUtils.build_chunk(
		self,
		species.mesh,
		species.stem,
		transforms,
		species.wind_category,
		ScatterChunker.cell_suffix(cell) + extra,
		mass_anchors
	)
	if node != null:
		ScatterGround.set_live_rules(node, species)
		_tag_chunk_node(node, species)
	return node


static func _tag_chunk_node(node: MultiMeshInstance3D, species: Dictionary) -> void:
	var tiny: bool = species.get("tiny_ground_cover", false) == true
	node.set_meta(META_TINY_GROUND_COVER, tiny)
	node.set_meta(META_OVERVIEW_SOLID, species.get("overview_solid", false) == true)
	node.set_meta(META_SMALL_SOLID, species.get("small_solid", false) == true)
	if tiny:
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _ordered_transforms(
	asset_id: String,
	cell: Vector2i,
	rows: PackedFloat32Array,
	keys: PackedInt64Array,
	indices: PackedInt32Array
) -> Array[Transform3D]:
	var order := ScatterRows.instance_order(keys, indices, node_name_for(asset_id, cell))
	return ScatterRows.transforms_from_rows(rows, order)


func _free_growing(entry: Dictionary) -> void:
	var tween: Tween = entry.tween
	if tween != null and tween.is_valid():
		tween.kill()
	_free_node(entry.node)


func _erase_growing(cell: Vector2i, asset_id: String) -> void:
	if not _growing.has(cell):
		return
	_growing[cell].erase(asset_id)
	if (_growing[cell] as Dictionary).is_empty():
		_growing.erase(cell)


func _mapped_tree_kind(asset_id: String) -> int:
	return RenderStyle.tree_species_kind(asset_id)


func _free_node(node: Node) -> void:
	if not is_instance_valid(node):
		return
	if node.get_parent() == self:
		remove_child(node)
	node.free()


## The species record of an asset id, resolving it on first use (see the class comment).
func _species_for(asset_id: String) -> Dictionary:
	if _species.has(asset_id):
		return _species[asset_id]
	# Collect a threaded load if one was started (waiting for it if it is still running):
	# holding the scene keeps it in the resource cache while resolve() loads it by path,
	# and a finished threaded load must be collected or it is never released.
	var path: String = _loading.get(asset_id, "")
	@warning_ignore("unused_variable")
	var held: Resource = null
	if path != "":
		_loading.erase(asset_id)
		held = ResourceLoader.load_threaded_get(path)
	var template := PaletteLibrary.resolve(asset_id, palette_root)
	if not template.get("mesh") is Mesh:
		_species[asset_id] = {}
		return {}
	var mesh: Mesh = template.mesh
	var category: String = template.get("wind_category", "")
	WindFoliage.apply_material(
		mesh, category, foliage_overrides, template.get("flower", false) == true
	)
	var materials: Array[ShaderMaterial] = []
	var all_wind := mesh.get_surface_count() > 0
	for i in mesh.get_surface_count():
		var material := mesh.surface_get_material(i)
		if material is ShaderMaterial and material.has_meta("wind_category"):
			materials.append(material)
		else:
			all_wind = false
	var aabb := mesh.get_aabb()
	var aabb_h := maxf(aabb.size.y, 0.0)
	var aabb_fp := maxf(aabb.size.x, aabb.size.z)
	var is_flower: bool = template.get("flower", false) == true
	var tiny_cover := ScatterChunker.is_tiny_ground_cover(
		category, aabb_h, aabb_fp, is_flower, asset_id.get_file()
	)
	var overview_solid := (
		not tiny_cover
		and ScatterChunker.is_scatter_solid(category, aabb_h, aabb_fp, asset_id.get_file())
	)
	var small_solid := (
		overview_solid
		and ScatterChunker.is_small_overview_solid(category, aabb_h, aabb_fp, asset_id.get_file())
	)
	var rule := RockKeep.rule_for_asset(asset_id, palette_root)
	_species[asset_id] = {
		"mesh": mesh,
		"wind_category": category,
		"stem": asset_id.validate_node_name(),
		"materials": materials,
		"by_shader": all_wind,
		"height": maxf(aabb.end.y, 0.0),
		"stage": ScatterArrival.stage_for(asset_id, palette_root),
		"flower": is_flower,
		"tiny_ground_cover": tiny_cover,
		"overview_solid": overview_solid,
		"small_solid": small_solid,
		"shore_clear": ScatterGround.shore_clear_of(rule),
		"shoulder": ScatterGround.shoulder_of(rule),
		"rock": ScatterGround.rock_size_of(asset_id, rule, palette_root),
	}
	if not materials.is_empty():
		species_added.emit(materials)
	# After species_added: its handler may swap the wind shader variant (foliage AA); warm that.
	if _mapped_tree_kind(asset_id) == 0:
		_warm(_species[asset_id])
	return _species[asset_id]


## Sets the visible count of every node a rebuild built (FoliageDensityController.visible_count:
## all of it, except ground cover under the zoom-keyed thinning). Nothing else needs touching:
## the thinning is a function of one node's instance count and the current fraction, and the
## ground thinner re-sizes every ground chunk when the fraction moves.
func _apply_density() -> void:
	if _budget_deferred:
		_touched.clear()
		return
	for node in _touched:
		_size_node(node)
	_touched.clear()


func _size_node(node: Variant) -> void:
	if is_instance_valid(node) and node.multimesh:
		load(DENSITY_CONTROLLER).size_chunk(node)


## Serialized mass-anchor entry for `rows` (keeps TableMover off ScatterMass at start-up).
func mass_anchors_entry(rows: Dictionary) -> Dictionary:
	return ScatterMass.anchors_entry(mass_anchors, rows)
