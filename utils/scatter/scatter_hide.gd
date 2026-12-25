class_name ScatterHide
extends RefCounted
## Scatter rows hidden where new water stands (docs/systems/terraform.md "Water arriving"). On a
## map with a terrain session a river or pond
## lands in the derive's water level WL about 0.1 s after its release, but the scatter keeps its
## plants out of water only through the document's water (bodies, pond mask, wet dressing), which
## the water editor writes and the scatter regenerates from 0.5 to 1.5 s later; meanwhile the
## arriving water played under standing grass and trees. So TerraBridge.land, on the landing that
## starts the water's conversion, hands the derive's levels to hide_wet(), which draws every row
## standing in water at least DEPTH_M deep collapsed (its settled instance's basis zeroed in place,
## as move_rows rewrites one; the Painted look's grass marks are those instances) and lists it
## hidden; cells_applied then names the cells, and the painted trees and bushes, which read the
## rows less the hidden ones (shown_rows), go on the same frame. The rows stay the document's
## (saved as they are). Once the water has landed and the scatter's regeneration with it,
## TerraBridge calls show_all(), which draws the rows the regeneration kept as they were (it takes
## the others out itself). Nothing here runs on a map without a session.
##
## The state is one per AuthoredScatter (its `hidden`), keyed by the rows' identities (row_keys),
## so a rebuilt node collapses its hidden rows again (reapply), a height edit's move_rows keeps
## them collapsed, and a regeneration that removes a hidden row neither shrinks it in view nor
## keeps it listed (prune). A grow-in under way keeps its instances until it merges (0.35 s). Like
## ScatterRefresh, it reads the scatter's cells, nodes, orders and keys directly.

## Water at least this deep over a row's sample hides it: a bank's film keeps its plants until
## the regeneration decides them, so a row the regeneration keeps rarely blinks.
const DEPTH_M := 0.05
## The basis a hidden instance is drawn with (every vertex at its origin: no fragment, no shadow).
const COLLAPSED := Basis(Vector3.ZERO, Vector3.ZERO, Vector3.ZERO)

## Settled instances the last hide_wet() collapsed (tests: one per GLB-backed row it hid outside a
## grow-in).
var last_collapsed := 0
## Procedural Painted tree/bush rows the last hide_wet() hid via shown_rows() + cells_applied
## (no Classic MultiMesh node to collapse).
var last_painted := 0
## Engine.get_process_frames() of the last hide_wet() that hid rows (hid_now).
var hid_frame := -1

## cell -> {asset id -> {row key -> true}}: the rows hidden now.
var _rows: Dictionary = {}


## How many rows are hidden now.
func count() -> int:
	var n := 0
	for cell: Vector2i in _rows:
		for asset_id: String in _rows[cell]:
			n += (_rows[cell][asset_id] as Dictionary).size()
	return n


## True when no row is hidden.
func is_empty() -> bool:
	return _rows.is_empty()


## Hides the rows of `scatter` standing in `wet`'s water (wet_rows, or deep_rows when `wet` holds
## "deep"; `wet` also holds "world", the map XZ rect of its "rect"): their settled instances
## collapse now and cells_applied names their cells. Returns how many rows it newly hid.
func hide_wet(scatter: AuthoredScatter, wet: Dictionary) -> int:
	last_collapsed = 0
	last_painted = 0
	var world: Rect2 = wet["world"]
	var size := ScatterChunker.CHUNK_SIZE_WORLD_UNITS
	var cells: Array[Vector2i] = []
	var n := 0
	for cell: Vector2i in scatter._cells:
		if not Rect2(Vector2(cell) * size, Vector2(size, size)).intersects(world):
			continue
		var by_asset: Dictionary = scatter._cells[cell]
		var hit := 0
		for asset_id: String in by_asset:
			var rows: PackedFloat32Array = by_asset[asset_id]
			var at := (
				deep_rows(rows, world, wet["deep"]) if wet.has("deep") else wet_rows(rows, wet)
			)
			if at.is_empty():
				continue
			var keys := _keys_of(scatter, cell, asset_id, rows)
			if not _rows.has(cell):
				_rows[cell] = {}
			if not _rows[cell].has(asset_id):
				_rows[cell][asset_id] = {}
			var held: Dictionary = _rows[cell][asset_id]
			var flags := PackedByteArray()
			flags.resize(keys.size())
			var added := 0
			for r in at:
				if not held.has(keys[r]):
					held[keys[r]] = true
					flags[r] = 1
					added += 1
			hit += added
			if RenderStyle.tree_species_kind(asset_id) != 0:
				last_painted += added
			else:
				last_collapsed += _apply_node(scatter, cell, asset_id, rows, flags, true)
		if hit > 0:
			cells.append(cell)
			n += hit
	if not cells.is_empty():
		scatter.cells_applied.emit(cells)
	if n > 0:
		hid_frame = Engine.get_process_frames()
	return n


## True in the frame a hide_wet() of `scatter` hid rows: TerraBridge's show or drop waits for the
## next frame then. A live stroke's water grid drop collapses its drowned
## rows (8.5-11.2 ms at 320 ft) and the drop then rebuilt their cells without them (drop_all, 8.6-15
## ms) in the same frame, 30-34 ms; the rows stay collapsed meanwhile, so nothing shows the wait.
static func hid_now(scatter: AuthoredScatter) -> bool:
	return (
		scatter != null
		and scatter.hidden != null
		and int(scatter.hidden.get("hid_frame")) == Engine.get_process_frames()
	)


## Shows every hidden row of `scatter` still in its cells as it is (its own transform) and
## forgets them; cells_applied names their cells. Returns how many rows it showed.
func show_all(scatter: AuthoredScatter) -> int:
	var cells: Array[Vector2i] = []
	var n := 0
	for cell: Vector2i in _rows:
		var by_asset: Dictionary = scatter._cells.get(cell, {})
		for asset_id: String in _rows[cell]:
			var rows: PackedFloat32Array = by_asset.get(asset_id, PackedFloat32Array())
			var keys := _keys_of(scatter, cell, asset_id, rows)
			var flags := flags_of(rows, keys, _rows[cell][asset_id])
			_apply_node(scatter, cell, asset_id, rows, flags, false)
			n += flags.count(1)
		cells.append(cell)
	_rows.clear()
	if not cells.is_empty():
		scatter.cells_applied.emit(cells)
	return n


## Live water (TerraBridge._show_hidden after a live stroke): takes every hidden row out of
## `scatter`'s cells (rebuilt
## in place without them, no grow-in) and forgets them, so a live stroke's release never draws its
## drowned plants again. Returns how many rows it dropped.
func drop_all(scatter: AuthoredScatter) -> int:
	var n := count()
	var cells := {}
	for cell: Vector2i in _rows:
		if scatter._cells.has(cell):
			cells[cell] = shown_rows(scatter, cell)
	_rows.clear()
	if not cells.is_empty():
		scatter.set_cells(cells, false)
	return n


## Collapses the hidden rows of `asset_id` in render cell `cell` in its settled node again (a
## rebuilt node, or a height edit's move_rows).
func reapply(scatter: AuthoredScatter, cell: Vector2i, asset_id: String) -> void:
	var factor := scatter.render_cell_factor_for_asset(asset_id)
	if factor > 1:
		var held_all := {}
		for sub: Vector2i in scatter.sub_cells_of(cell, asset_id):
			var sub_held: Dictionary = _rows.get(sub, {}).get(asset_id, {})
			if not sub_held.is_empty():
				held_all.merge(sub_held)
		if held_all.is_empty():
			return
		var rrows := scatter.render_cell_rows(cell, asset_id)
		var rkeys: PackedInt64Array = scatter._keys.get(cell, {}).get(asset_id, PackedInt64Array())
		if rkeys.size() * MapDocument.ROW_STRIDE != rrows.size():
			rkeys = AuthoredScatter.row_keys(rrows.to_byte_array().to_int32_array())
		var rflags := flags_of(rrows, rkeys, held_all)
		_apply_render_node(scatter, cell, asset_id, rrows, rflags, true)
		return
	var held: Dictionary = _rows.get(cell, {}).get(asset_id, {})
	if held.is_empty():
		return
	var rows: PackedFloat32Array = scatter._cells.get(cell, {}).get(asset_id, PackedFloat32Array())
	var flags := flags_of(rows, _keys_of(scatter, cell, asset_id, rows), held)
	_apply_node(scatter, cell, asset_id, rows, flags, true)


## Forgets the hidden rows of `cell` that its rows no longer hold (after a rebuild of the cell).
func prune(scatter: AuthoredScatter, cell: Vector2i) -> void:
	if not _rows.has(cell):
		return
	var by_asset: Dictionary = scatter._cells.get(cell, {})
	for asset_id: String in (_rows[cell] as Dictionary).keys():
		var rows: PackedFloat32Array = by_asset.get(asset_id, PackedFloat32Array())
		var held: Dictionary = _rows[cell][asset_id]
		var kept := {}
		for key in _keys_of(scatter, cell, asset_id, rows):
			if held.has(key):
				kept[key] = true
		if kept.is_empty():
			_rows[cell].erase(asset_id)
		else:
			_rows[cell][asset_id] = kept
	if (_rows[cell] as Dictionary).is_empty():
		_rows.erase(cell)


## True when the row with `key` of `asset_id` in 10 m cell `cell` is hidden.
func has_key(cell: Vector2i, asset_id: String, key: int) -> bool:
	return _rows.has(cell) and (_rows[cell].get(asset_id, {}) as Dictionary).has(key)


## True when `key` of `asset_id` is hidden in any 10 m sub-cell of render cell `rcell`
## (checks all factor x factor sub-cell coordinates, including sub-cells just emptied by regen).
func has_key_in_render_cell(
	scatter: AuthoredScatter, rcell: Vector2i, asset_id: String, key: int
) -> bool:
	var factor := scatter.render_cell_factor_for_asset(asset_id)
	if factor <= 1:
		return has_key(rcell, asset_id, key)
	var base_x := rcell.x * factor
	var base_z := rcell.y * factor
	for dz in factor:
		for dx in factor:
			if has_key(Vector2i(base_x + dx, base_z + dz), asset_id, key):
				return true
	return false


## The rows of `cell` of `scatter` as drawn (asset id -> flat rows): its rows less the hidden ones
## (the scatter's own dictionary when the cell hides none).
func shown_rows(scatter: AuthoredScatter, cell: Vector2i) -> Dictionary:
	var by_asset: Dictionary = scatter._cells.get(cell, {})
	if not _rows.has(cell):
		return by_asset
	var stride := MapDocument.ROW_STRIDE
	var out := {}
	for asset_id: String in by_asset:
		var rows: PackedFloat32Array = by_asset[asset_id]
		var held: Dictionary = _rows[cell].get(asset_id, {})
		if held.is_empty():
			out[asset_id] = rows
			continue
		var flags := flags_of(rows, _keys_of(scatter, cell, asset_id, rows), held)
		var kept := PackedFloat32Array()
		for r in flags.size():
			if flags[r] == 0:
				kept.append_array(rows.slice(r * stride, (r + 1) * stride))
		if not kept.is_empty():
			out[asset_id] = kept
	return out


## rows_by_asset() as drawn: every cell's shown_rows(), in the same form and order.
func shown_by_asset(scatter: AuthoredScatter) -> Dictionary:
	if _rows.is_empty():
		return scatter.rows_by_asset()
	var cells := scatter._cells.keys()
	cells.sort()
	var flat := {}
	for cell: Vector2i in cells:
		var by_asset := shown_rows(scatter, cell)
		for asset_id: String in by_asset:
			var joined: PackedFloat32Array = flat.get(asset_id, PackedFloat32Array())
			joined.append_array(by_asset[asset_id])
			flat[asset_id] = joined
	return flat


## Forgets every hidden row (the scatter's clear()).
func clear() -> void:
	_rows.clear()


## The indices of the rows of `rows` (MapDocument.scatter's flat form) whose nearest sample of
## `wet` holds water at least DEPTH_M deep. `wet`: {"h", "wl" (the document-grid H2 and WL,
## TerraWaterBodies.levels), "grid" (Vector2i samples), "origin" (map XZ of sample 0), "step"
## (meters per sample), "rect" (the samples to test, Rect2i)}. Pure.
static func wet_rows(rows: PackedFloat32Array, wet: Dictionary) -> PackedInt32Array:
	var out := PackedInt32Array()
	var h: PackedFloat32Array = wet["h"]
	var wl: PackedFloat32Array = wet["wl"]
	var nx: int = (wet["grid"] as Vector2i).x
	var rect: Rect2i = wet["rect"]
	var origin: Vector2 = wet["origin"]
	var step: Vector2 = wet["step"]
	var inv_x := 1.0 / step.x
	var inv_z := 1.0 / step.y
	var x0 := rect.position.x
	var z0 := rect.position.y
	var x1 := rect.end.x
	var z1 := rect.end.y
	var stride := MapDocument.ROW_STRIDE
	var b := 0
	for r in rows.size() / stride:
		var a := roundi((rows[b] - origin.x) * inv_x)
		var c := roundi((rows[b + 2] - origin.y) * inv_z)
		b += stride
		if a < x0 or a >= x1 or c < z0 or c >= z1:
			continue
		var i := c * nx + a
		if wl[i] - h[i] >= DEPTH_M:
			out.append(r)
	return out


## The indices of the rows of `rows` inside map XZ rect `world` for which `deep` (map XZ ->
## bool, a live stroke's rule: WaterGrid.deep_at, the plants' shader collapse asked on the CPU) is
## true.
static func deep_rows(rows: PackedFloat32Array, world: Rect2, deep: Callable) -> PackedInt32Array:
	var out := PackedInt32Array()
	var stride := MapDocument.ROW_STRIDE
	for r in rows.size() / stride:
		var at := Vector2(rows[r * stride], rows[r * stride + 2])
		if world.has_point(at) and bool(deep.call(at)):
			out.append(r)
	return out


## The instance transform of hidden row `r` of `rows`: collapsed at the row's own origin, so the
## node's bounds stay as they were. Pure.
static func collapsed(rows: PackedFloat32Array, r: int) -> Transform3D:
	var b := r * MapDocument.ROW_STRIDE
	return Transform3D(COLLAPSED, Vector3(rows[b], rows[b + 1], rows[b + 2]))


## One byte per row of `rows` (with `keys`, their row_keys): 1 where the row's key is in `held`
## (key -> true). Pure.
static func flags_of(
	rows: PackedFloat32Array, keys: PackedInt64Array, held: Dictionary
) -> PackedByteArray:
	var flags := PackedByteArray()
	flags.resize(rows.size() / MapDocument.ROW_STRIDE)
	if keys.size() != flags.size():
		return flags
	for r in keys.size():
		if held.has(keys[r]):
			flags[r] = 1
	return flags


## The row keys of `asset_id` in 10 m cell `cell` (the scatter's, or made from `rows` when it
## holds none that fit them or when macro render chunking keys `_keys` by render cell).
static func _keys_of(
	scatter: AuthoredScatter, cell: Vector2i, asset_id: String, rows: PackedFloat32Array
) -> PackedInt64Array:
	if scatter.render_cell_factor_for_asset(asset_id) <= 1:
		var keys: PackedInt64Array = scatter._keys.get(cell, {}).get(asset_id, PackedInt64Array())
		if keys.size() * MapDocument.ROW_STRIDE == rows.size():
			return keys
	return AuthoredScatter.row_keys(rows.to_byte_array().to_int32_array())


## Rewrites the instances of the settled node of `asset_id` in 10 m cell `cell` whose row is
## flagged in `flags`: collapsed when `hide`, else the row's own transform.
static func _apply_node(
	scatter: AuthoredScatter,
	cell: Vector2i,
	asset_id: String,
	rows: PackedFloat32Array,
	flags: PackedByteArray,
	hide: bool
) -> int:
	if scatter.render_cell_factor_for_asset(asset_id) <= 1:
		return _apply_render_node(scatter, cell, asset_id, rows, flags, hide)
	var keys := _keys_of(scatter, cell, asset_id, rows)
	var wanted := {}
	for r in flags.size():
		if flags[r] != 0 and r < keys.size():
			wanted[keys[r]] = true
	if wanted.is_empty():
		return 0
	var rcell := scatter.render_cell_for(cell, asset_id)
	var rrows := scatter.render_cell_rows(rcell, asset_id)
	var rkeys: PackedInt64Array = scatter._keys.get(rcell, {}).get(asset_id, PackedInt64Array())
	if rkeys.size() * MapDocument.ROW_STRIDE != rrows.size():
		rkeys = AuthoredScatter.row_keys(rrows.to_byte_array().to_int32_array())
	var rflags := flags_of(rrows, rkeys, wanted)
	return _apply_render_node(scatter, rcell, asset_id, rrows, rflags, hide)


static func _apply_render_node(
	scatter: AuthoredScatter,
	rcell: Vector2i,
	asset_id: String,
	rows: PackedFloat32Array,
	flags: PackedByteArray,
	hide: bool
) -> int:
	var node: MultiMeshInstance3D = scatter._nodes.get(rcell, {}).get(asset_id)
	if node == null or node.multimesh == null:
		return 0
	var order: PackedInt32Array = scatter._orders.get(rcell, {}).get(asset_id, PackedInt32Array())
	var multimesh := node.multimesh
	if order.size() != multimesh.instance_count:
		return 0
	var n := 0
	for i in order.size():
		var r := order[i]
		if r < flags.size() and flags[r] != 0:
			var t := collapsed(rows, r) if hide else ScatterRows.row_transform(rows, r)
			multimesh.set_instance_transform(i, t)
			n += 1
	return n
