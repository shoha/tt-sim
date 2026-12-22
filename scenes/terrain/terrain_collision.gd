class_name TerrainCollision
extends Node3D

## The collision of an AuthoredTerrain: the document's height grid cut into square
## HeightMapShape3D tiles, one StaticBody3D each, so a height edit rebuilds only the tiles whose
## samples it changed. Jolt rebuilds a heightfield in time proportional to its samples: the whole
## 391 x 391 grid of a 320 ft map took 11.4 ms headless (6.7-7.2 ms in the running game at every
## stroke end, carve and undo), a 33 x 33 tile 0.10 ms
## (docs/history/performance_log.md "Collision tiles").
##
## Layout (tile_starts). A tile is `size` x `size` quads, one sample more each way, square because
## Jolt builds a heightfield only for a square shape (any other falls back to a slower triangle
## mesh). Neighboring tiles share their border samples, and the last tile on an axis starts where
## it ends on the map edge, overlapping its neighbor when the grid is not a multiple of the tile.
## A shared or overlapping sample holds the same height in every tile that has it, so a ray on a
## border hits the same triangles whichever tile answers. The tile is TILE_QUADS, or the shorter
## side of a smaller map.
##
## This node carries TerrainMeshBuilder.collision_transform (the sample step on X and Z); each tile
## body sits at its tile's center in grid units, so every sample lands on its document position, as
## with one shape over the whole grid. Bodies are on layer 1 / mask 1 with input_ray_pickable off,
## like the StaticBody3Ds GlbUtils makes for a map GLB. Separate bodies rather than one body of
## many shapes: Jolt rebuilds a body's compound shape on every shape change, which made four tile
## updates in a 49-tile body cost twice as much as in four bodies.
##
## The worker build. A held core stroke's release refills its tiles
## through flush_async(): a worker cuts the marked tiles' heights from a snapshot of the document's
## (the derive's ground, which TerraBridge.land_held has just written), and the tiles land on later
## frames within LAND_BUDGET_USEC, each tile's old shape kept, and answering rays, until its new
## data replaces it. Jolt builds a heightfield when its shape's data is set on a body (on the main
## thread: a probe of 16 tiles, 0.07 to 0.12 ms each whether the shape was made on a worker), so the
## landing is spread rather than moved; the worker takes the cut. Anything that reads or refills the
## tiles at once (flush(), build(), finish()) lands a job in flight first, never waiting for a task
## that has not run (finish() then cuts on this thread, the same bytes).

## Tile side in quads (8 m at the 0.25 m sample step on maps < 200 m). Measured per update:
## 32 quads 0.10 ms, 64 quads 0.35 ms; on maps >= 200 m (LARGE_MAP_EXTENT_M) scaling to 64 quads
## cuts Jolt broadphase static bodies 4x (4,096 -> 1,024 at 512 m).
const TILE_QUADS := 32
const LARGE_TILE_QUADS := 64
const LARGE_MAP_EXTENT_M := 200.0
## Fallback quad threshold when extent_m is omitted (200 m @ 0.25 m = 800 quads).
const LARGE_MAP_QUADS := 800
const TILE_PREFIX := "CollisionTile"
## Main-thread microseconds a frame of the worker build's landing may spend setting tiles (at least
## one tile a frame).
const LAND_BUDGET_USEC := 1500

## Tiles the last landing frame set, and tiles flush_async() handed to its worker (tests, probes).
var last_landed: int = 0
var last_async_tiles: int = 0

## Grid columns and rows the tiles are laid out for (Vector2i.ZERO before the first build).
var _grid: Vector2i = Vector2i.ZERO
var _size: int = 0
var _starts_x: PackedInt32Array = PackedInt32Array()
var _starts_z: PackedInt32Array = PackedInt32Array()
## Tile (i, j) -> its shape, i along X, j along Z.
var _shapes: Dictionary[Vector2i, HeightMapShape3D] = {}
var _bodies: Array[StaticBody3D] = []
## Tiles marked for the next flush().
var _dirty: Dictionary[Vector2i, bool] = {}
## The worker build in flight (flush_async), or {}: {"task", "tiles", "heights" (the snapshot),
## "columns", "size", "starts_x", "starts_z", "out" (tile -> heights, filled by the worker only)}.
var _job: Dictionary = {}
## Cut tiles waiting for a landing frame: tile -> heights.
var _landing: Dictionary = {}


func _ready() -> void:
	set_process(not (_job.is_empty() and _landing.is_empty()))


func _process(_delta: float) -> void:
	_land(LAND_BUDGET_USEC)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and not _job.is_empty():
		# Freed with the worker still cutting: the session's reaper lets the task go once it is done.
		TerraSession.park_task(int(_job.task))


## The tile side in quads for a grid of `columns` x `rows` samples (scaling 32 -> 64 on maps
## with side >= LARGE_MAP_EXTENT_M, cutting 512 m Jolt bodies 4x from 4,096 to 1,024).
static func tile_size(columns: int, rows: int, extent_m: Vector2 = Vector2.ZERO) -> int:
	var max_side_m := maxf(extent_m.x, extent_m.y)
	var large := (
		max_side_m >= LARGE_MAP_EXTENT_M
		if max_side_m > 0.0
		else maxi(columns, rows) - 1 >= LARGE_MAP_QUADS
	)
	var base := LARGE_TILE_QUADS if large else TILE_QUADS
	return maxi(mini(base, mini(columns, rows) - 1), 1)


## The first sample of each tile along an axis of `quads` quads, tiles of `size` quads: every
## `size` quads, the last one moved back to end on the edge.
static func tile_starts(quads: int, size: int) -> PackedInt32Array:
	var starts := PackedInt32Array()
	var at := 0
	while at + size < quads:
		starts.append(at)
		at += size
	starts.append(maxi(quads - size, 0))
	return starts


## Indexes of the starts whose tiles hold a sample in [first, last] (a tile holds `size` + 1).
static func touching(
	starts: PackedInt32Array, size: int, first: int, last: int
) -> PackedInt32Array:
	var out := PackedInt32Array()
	for i in starts.size():
		if starts[i] <= last and starts[i] + size >= first:
			out.append(i)
	return out


## The heights of the tile whose first sample is (x0, z0), `size` + 1 samples a side, row by row,
## with samples set in 1-bit `hole_mask` (empty = no holes) replaced by NAN for Jolt heightfield
## cutouts. Masking only the dirty tile (1,089 samples) avoids scanning the whole map on flush().
static func cut(
	heights: PackedFloat32Array,
	columns: int,
	x0: int,
	z0: int,
	size: int,
	hole_mask: PackedByteArray = PackedByteArray()
) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	var side := size + 1
	var max_idx := (z0 + size) * columns + x0 + size
	var has_holes := (
		not hole_mask.is_empty() and max_idx >= 0 and hole_mask.size() >= (max_idx >> 3) + 1
	)
	if not has_holes:
		for z in side:
			var row := (z0 + z) * columns + x0
			out.append_array(heights.slice(row, row + side))
		return out
	out.resize(side * side)
	for z in side:
		var row := (z0 + z) * columns + x0
		var dst_row := z * side
		for x in side:
			var idx := row + x
			if ((hole_mask[idx >> 3] >> (idx & 7)) & 1) != 0:
				out[dst_row + x] = NAN
			else:
				out[dst_row + x] = heights[idx]
	return out


## Lays the tiles out for `doc` (again only when its grid size changed) and fills every tile.
func build(doc: MapDocument) -> void:
	_drop()  # Every tile is refilled from the newer heights.
	var grid := Vector2i(doc.samples_x(), doc.samples_z())
	var want_size := tile_size(grid.x, grid.y, doc.extent_m())
	if grid != _grid or want_size != _size:
		_layout(grid, doc.extent_m())
	transform = TerrainMeshBuilder.collision_transform(doc)
	var heights := TerrainMeshBuilder.collision_heights(doc)
	var holes := doc.hole_mask if doc.has_holes() else PackedByteArray()
	for tile in _shapes:
		_fill(tile, heights, holes)
	_dirty.clear()


## Marks the tiles holding any sample of `rect` (document samples) for the next flush(). A
## stroke marks each dab's rectangle, so a long or bent stroke marks only the tiles it crossed.
func mark(rect: Rect2i) -> void:
	var area := rect.intersection(Rect2i(Vector2i.ZERO, _grid))
	if not area.has_area():
		return
	for j in touching(_starts_z, _size, area.position.y, area.end.y - 1):
		for i in touching(_starts_x, _size, area.position.x, area.end.x - 1):
			_dirty[Vector2i(i, j)] = true


## Refills the marked tiles from `doc`'s heights (every tile when the grid size changed since the
## layout) and clears the marks. Returns the number of tiles refilled.
func flush(doc: MapDocument) -> int:
	if Vector2i(doc.samples_x(), doc.samples_z()) != _grid:
		build(doc)
		return _shapes.size()
	finish()  # An older worker build lands first, so these newer heights win.
	var heights := TerrainMeshBuilder.collision_heights(doc)
	var holes := doc.hole_mask if doc.has_holes() else PackedByteArray()
	var count := _dirty.size()
	for tile in _dirty:
		_fill(tile, heights, holes)
	_dirty.clear()
	return count


## flush() on a worker (see the header): the marked tiles are cut from a snapshot of `doc`'s heights
## on a WorkerThreadPool task and land on the frames after, within LAND_BUDGET_USEC each; until a
## tile lands its old shape stays and answers rays. A build still in flight lands first. Returns the
## tiles handed to the worker (0 with none marked; a grid of another size builds whole at once).
func flush_async(doc: MapDocument) -> int:
	if Vector2i(doc.samples_x(), doc.samples_z()) != _grid:
		build(doc)
		return _shapes.size()
	finish()
	last_async_tiles = _dirty.size()
	if _dirty.is_empty():
		return 0
	var tiles: Array[Vector2i] = []
	tiles.assign(_dirty.keys())
	_dirty.clear()
	var job := {
		"tiles": tiles,
		"heights": TerrainMeshBuilder.collision_heights(doc).duplicate(),
		"holes": doc.hole_mask.duplicate() if doc.has_holes() else PackedByteArray(),
		"columns": _grid.x,
		"size": _size,
		"starts_x": _starts_x,
		"starts_z": _starts_z,
		"out": {},
	}
	job["task"] = WorkerThreadPool.add_task(
		TerrainCollision._cut_job.bind(job), false, "TerrainCollision"
	)
	_job = job
	set_process(true)
	return tiles.size()


## True while a worker build's tiles have not all landed (flush_async).
func is_building() -> bool:
	return not (_job.is_empty() and _landing.is_empty())


## Lands the worker build in flight now, every tile: waits for its task only once it has completed,
## else cuts the tiles on this thread from the same snapshot and lets the task go (its reaper waits
## for it). False when nothing was in flight.
func finish() -> bool:
	if not is_building():
		return false
	if not _job.is_empty() and not WorkerThreadPool.is_task_completed(int(_job.task)):
		var job := _job
		_job = {}
		TerraSession.park_task(int(job.task))
		var out := {}
		_cut_into(job, out)
		_landing.merge(out, true)
	_land(-1)
	return true


## The worker's body (any thread): the job's tiles cut from its snapshot into its "out".
static func _cut_job(job: Dictionary) -> void:
	_cut_into(job, job["out"])


static func _cut_into(job: Dictionary, out: Dictionary) -> void:
	var heights: PackedFloat32Array = job["heights"]
	var holes: PackedByteArray = job.get("holes", PackedByteArray())
	var starts_x: PackedInt32Array = job["starts_x"]
	var starts_z: PackedInt32Array = job["starts_z"]
	for tile: Vector2i in job["tiles"]:
		out[tile] = cut(
			heights, job["columns"], starts_x[tile.x], starts_z[tile.y], job["size"], holes
		)


## One landing frame: once the worker is done its tiles join the landing, and tiles are set until
## `budget_usec` is spent (at least one; negative: all). Stops polling when nothing is left.
func _land(budget_usec: int) -> void:
	if not _job.is_empty() and WorkerThreadPool.is_task_completed(int(_job.task)):
		WorkerThreadPool.wait_for_task_completion(int(_job.task))
		_landing.merge(_job["out"], true)
		_job = {}
	var started := Time.get_ticks_usec()
	last_landed = 0
	for tile: Vector2i in _landing.keys():
		if last_landed > 0 and budget_usec >= 0 and Time.get_ticks_usec() - started >= budget_usec:
			break
		_shapes[tile].map_data = _landing[tile]
		_landing.erase(tile)
		last_landed += 1
	set_process(is_building())


## Forgets a worker build (a whole refill or a new layout supersedes it): its task goes to the
## reaper, its cut tiles are dropped.
func _drop() -> void:
	if not _job.is_empty():
		TerraSession.park_task(int(_job.task))
	_job = {}
	_landing.clear()
	set_process(false)


## The tile bodies (for ray exclusion lists).
func bodies() -> Array[StaticBody3D]:
	return _bodies


func tile_count() -> int:
	return _shapes.size()


## The height (meters) a tile's shape holds at document sample (x, z), from the first tile that
## has it, or NAN outside the grid (tests and probes: the bridge's collision check).
func height_at_sample(x: int, z: int) -> float:
	if x < 0 or z < 0 or x >= _grid.x or z >= _grid.y:
		return NAN
	var i := touching(_starts_x, _size, x, x)[0]
	var j := touching(_starts_z, _size, z, z)[0]
	var data := _shapes[Vector2i(i, j)].map_data
	return data[(z - _starts_z[j]) * (_size + 1) + (x - _starts_x[i])]


func _layout(grid: Vector2i, extent_m: Vector2 = Vector2.ZERO) -> void:
	for body in _bodies:
		remove_child(body)
		body.queue_free()
	_bodies.clear()
	_shapes.clear()
	_dirty.clear()
	_grid = grid
	_size = tile_size(grid.x, grid.y, extent_m)
	_starts_x = tile_starts(grid.x - 1, _size)
	_starts_z = tile_starts(grid.y - 1, _size)
	var half := Vector2(grid - Vector2i.ONE) * 0.5
	for j in _starts_z.size():
		for i in _starts_x.size():
			var body := StaticBody3D.new()
			body.name = "%s_%d_%d" % [TILE_PREFIX, i, j]
			body.input_ray_pickable = false
			body.position = Vector3(
				_starts_x[i] + _size * 0.5 - half.x, 0.0, _starts_z[j] + _size * 0.5 - half.y
			)
			var shape := HeightMapShape3D.new()
			shape.map_width = _size + 1
			shape.map_depth = _size + 1
			var collision := CollisionShape3D.new()
			collision.shape = shape
			body.add_child(collision)
			add_child(body)
			_bodies.append(body)
			_shapes[Vector2i(i, j)] = shape


func _fill(
	tile: Vector2i, heights: PackedFloat32Array, holes: PackedByteArray = PackedByteArray()
) -> void:
	_shapes[tile].map_data = cut(
		heights, _grid.x, _starts_x[tile.x], _starts_z[tile.y], _size, holes
	)
