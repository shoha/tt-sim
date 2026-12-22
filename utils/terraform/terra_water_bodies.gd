class_name TerraWaterBodies
extends Node3D
## The water to play on, from the derive (docs/systems/terraform.md "Water from the derive"). On
## a section map with a session the water's collision and its zones
## come from the derive's water level WL in both looks, and AuthoredWater builds none of its
## per-body surfaces or zones (AuthoredWater.derived). The node sits at the map root's origin,
## beside the TerraSession, so play under Classic has it as much as under Painted (the painted
## field is the look only).
##
## The model. Per tile of TILE cells of the document grid: one StaticBody3D on WaterSurface.LAYER
## (WaterSurface.make_body: the grid, the measure, the drag ruler and the float rule find it as
## they found AuthoredWater's surfaces) whose faces are the tile's wet cells at WL, a cell being
## wet where WL stands over the ground H2 at all four corners; no FLOATS_META, so WaterSurface's
## depth rule decides (a token floats, WaterSurface.DRAFT_M under WL, where the water is
## FLOAT_DEPTH_M deep or more, and stands on the bed elsewhere). And per tile one WaterZone per
## level its wet cells hold (WL is one level per reach and per pond; levels within LEVEL_STEP_M are
## one), over those cells' bounds, so a token in the lower reach is under that reach's surface.
## A chute's ramp is the exception: there WL follows the chute's line from the upper level to the
## lower, so its sloped cells are one zone per tile whose slabs step down the ramp, one per level
## (WaterZone.create_for_footprint's `levels`), not a zone per LEVEL_STEP_M (cut, _zones_of).
##
## Landings. TerraBridge.land (settled only: a held stroke's water is the painted field's look)
## and the load's swap_water call follow(): the document-grid H2 and WL of the last follow take
## the derive's in place (TerraDerive.write_doc, a native compare) and say where they moved; the
## tiles that rect reaches are cut on a WorkerThreadPool task from snapshots, and land on later
## frames within LAND_BUDGET_USEC and LAND_FACES (at least one tile a frame), each tile's old body
## and zones answering until replaced (TerrainCollision.flush_async's pattern).
## A follow while a cut runs is merged into the next one, started when it
## lands. A tile whose faces and zones did not change keeps its nodes (a replaced zone would
## splash the tokens in it again).

## The node's name under the map root.
const NODE_NAME := "TerraWaterBodies"
## Cells per tile side (8 m at the 0.25 m sample step, as TerrainCollision.TILE_QUADS). The water
## view's surface tiles read this one, so a landing's tiles are the same cells in both.
const TILE := 32
## Main-thread microseconds, and faces (triangles), a landing frame may spend setting tiles (at
## least one tile a frame): Jolt builds a concave shape on the main thread when its faces are set.
const LAND_BUDGET_USEC := 1500
const LAND_FACES := 4096
## Wet cells whose highest corner levels lie within this are one zone's.
const LEVEL_STEP_M := 0.05
## A wet cell whose corners' WL spans more than SLOPE_EPS_M and less than SLOPE_MAX_M is sloped: on
## a chute's ramp, or in the band where two reaches meet; a fall's lip spans a fall (TerraCore's
## FALL_MIN, 0.75 m) or more.
const SLOPE_EPS_M := 0.001
const SLOPE_MAX_M := 0.75
## A dry cell's level key.
const NO_KEY := -2147483648

## Tiles the last landing frame set, tiles handed to the last cut, and tiles landed in all (tests,
## benches).
var last_landed := 0
var last_cut := 0
var landed := 0

## The document-grid H2 and WL of the last follow, the grid's shape.
var _h := PackedFloat32Array()
var _wl := PackedFloat32Array()
var _grid := Vector2i.ZERO
var _origin := Vector2.ZERO
var _step := Vector2.ONE
## The cut in flight ({"task", "tiles", "h", "wl", "grid", "origin", "step", "out"}), or {}; the
## tiles followed while it ran (cut when it lands).
var _job: Dictionary = {}
var _pending_tiles: Dictionary = {}
## Cut tiles waiting for a landing frame: tile -> cut().
var _landing: Dictionary = {}
## Per tile: its StaticBody3D, its zones and the cut they were made from.
var _bodies: Dictionary = {}
var _zones: Dictionary = {}
var _cuts: Dictionary = {}


## The node under map root `root`, made there when missing.
static func of(root: Node3D) -> TerraWaterBodies:
	var node := root.get_node_or_null(NODE_NAME) as TerraWaterBodies
	if node == null:
		node = TerraWaterBodies.new()
		node.name = NODE_NAME
		root.add_child(node)
	return node


func _ready() -> void:
	set_process(is_building())


func _process(_delta: float) -> void:
	_land(LAND_BUDGET_USEC)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and not _job.is_empty():
		# Freed with the worker still cutting: the session's reaper lets the task go once it is done.
		TerraSession.park_task(int(_job.task))


## A landing of `derive` (main thread, the derive idle) over `doc`'s grid: what moved in H2 or WL
## since the last follow is cut on a worker (see the header). When `dirty_h2` and `dirty_wl`
## (document sample rects) are provided, only those rects are scanned instead of the whole grid;
## when no sample in the moved rect is wet and none of its tiles hold water, no cut job starts.
## Returns the sample rect that moved (the whole grid on the first follow), empty when nothing did
## or no water tile is affected.
func follow(
	derive: TerraDeriveFace, doc: MapDocument, dirty_h2: Variant = null, dirty_wl: Variant = null
) -> Rect2i:
	var grid := Vector2i(doc.samples_x(), doc.samples_z())
	var rect := Rect2i()
	if grid != _grid or _h.size() != grid.x * grid.y or _wl.size() != _h.size():
		_clear()
		_grid = grid
		_origin = doc.sample_to_world(Vector2.ZERO)
		_step = doc.sample_step()
		_h = derive.doc_heights()
		_wl = derive.doc_water()
		rect = Rect2i(Vector2i.ZERO, grid)
	elif dirty_h2 is Rect2i and dirty_wl is Rect2i:
		var rh: Rect2i = dirty_h2
		var rwl: Rect2i = dirty_wl
		var moved_h: Rect2i = derive.write_doc("H2", rh, _h) if rh.has_area() else Rect2i()
		var moved_wl: Rect2i = derive.write_doc("WL", rwl, _wl) if rwl.has_area() else Rect2i()
		rect = MaskBrush.merge_rect(moved_h, moved_wl)
	else:
		var moved_h: Rect2i = derive.write_doc("H2", Rect2i(), _h)
		var moved_wl: Rect2i = derive.write_doc("WL", Rect2i(), _wl)
		rect = MaskBrush.merge_rect(moved_h, moved_wl)
	if not rect.has_area():
		return rect
	var candidates := tiles_of(_grid, rect)
	var wet_tiles := _filter_wet_tiles(derive, candidates)
	if wet_tiles.is_empty():
		return Rect2i()
	for tile in wet_tiles:
		_pending_tiles[tile] = true
	if _job.is_empty():
		_start()
	return rect


## Filters candidate tiles to those that either already hold water state (and must be updated or
## cleared) or overlap a derive tile where `derive.tile_has_water(t)` is true (with a direct
## sample check fallback when derive tile geometry is unavailable). Works for both TILE = 64 and
## TILE = 128 derive grids.
func _filter_wet_tiles(derive: TerraDeriveFace, candidates: Array[Vector2i]) -> Array[Vector2i]:
	var in_flight: Array = _job.get("tiles", [])
	var g: Dictionary = derive.grid() if derive != null else {}
	var dw := int(g.get("w", 0))
	var dh := int(g.get("h", 0))
	var dtx := derive.tiles_x() if derive != null else 0
	var dty := derive.tiles_y() if derive != null else 0
	var dt := _derive_tile_side(dw, dh, dtx, dty)
	var out: Array[Vector2i] = []
	for tile in candidates:
		if (
			_bodies.has(tile)
			or _zones.has(tile)
			or _landing.has(tile)
			or _cuts.has(tile)
			or _pending_tiles.has(tile)
			or tile in in_flight
		):
			out.append(tile)
			continue
		if dt > 0:
			if _derive_tile_wet(derive, tile, dw, dh, dtx, dty, dt):
				out.append(tile)
		elif _tile_has_wet_sample(tile):
			out.append(tile)
	return out


## Determines the derive grid's tile side (64 or 128 derive samples) from its dimensions and tile
## counts; -1 if unknown so callers fall back to scanning document samples.
static func _derive_tile_side(dw: int, dh: int, dtx: int, dty: int) -> int:
	if dw < 2 or dh < 2 or dtx < 1 or dty < 1:
		return -1
	for side: int in [64, 128]:
		if ceili(float(dw) / float(side)) == dtx and ceili(float(dh) / float(side)) == dty:
			return side
	return -1


## True when any derive tile overlapping document water-body tile `tile` reports tile_has_water().
static func _derive_tile_wet(
	derive: TerraDeriveFace, tile: Vector2i, dw: int, dh: int, dtx: int, dty: int, dt: int
) -> bool:
	var x0 := clampi(tile.x * TILE * 2, 0, dw - 1)
	var z0 := clampi(tile.y * TILE * 2, 0, dh - 1)
	var x1 := clampi((tile.x + 1) * TILE * 2, x0, dw - 1)
	var z1 := clampi((tile.y + 1) * TILE * 2, z0, dh - 1)
	@warning_ignore("integer_division")
	var tx0 := clampi(x0 / dt, 0, dtx - 1)
	@warning_ignore("integer_division")
	var tz0 := clampi(z0 / dt, 0, dty - 1)
	@warning_ignore("integer_division")
	var tx1 := clampi(x1 / dt, tx0, dtx - 1)
	@warning_ignore("integer_division")
	var tz1 := clampi(z1 / dt, tz0, dty - 1)
	for tz in range(tz0, tz1 + 1):
		var row := tz * dtx
		for tx in range(tx0, tx1 + 1):
			if derive.tile_has_water(row + tx):
				return true
	return false


## Direct dry-tile predicate on `_h` / `_wl` over the inclusive corners of `tile`.
func _tile_has_wet_sample(tile: Vector2i) -> bool:
	var cells := Rect2i(tile * TILE, Vector2i(TILE, TILE)).intersection(
		Rect2i(0, 0, maxi(_grid.x - 1, 0), maxi(_grid.y - 1, 0))
	)
	if not cells.has_area():
		return false
	var nx := _grid.x
	for z in range(cells.position.y, cells.end.y + 1):
		var row := z * nx
		for x in range(cells.position.x, cells.end.x + 1):
			var i := row + x
			if _wl[i] > _h[i]:
				return true
	return false


## The document-grid H2 and WL of the last follow, shared (read them on the main thread before the
## next follow): {"h", "wl", "grid" (Vector2i), "origin" (map XZ of sample 0), "step"}; ScatterHide
## reads where the water stands from them.
func levels() -> Dictionary:
	return {"h": _h, "wl": _wl, "grid": _grid, "origin": _origin, "step": _step}


## True while a cut runs or cut tiles wait to land.
func is_building() -> bool:
	return not (_job.is_empty() and _landing.is_empty() and _pending_tiles.is_empty())


## Lands everything followed now (the load, tests): a cut in flight is waited for only once it has
## completed, else cut again on this thread from the same snapshots (its task goes to the reaper).
func finish() -> void:
	while is_building():
		if not _job.is_empty():
			var job := _job
			_job = {}
			if WorkerThreadPool.is_task_completed(int(job.task)):
				WorkerThreadPool.wait_for_task_completion(int(job.task))
				_landing.merge(job["out"], true)
			else:
				TerraSession.park_task(int(job.task))
				var out := {}
				_cut_into(job, out)
				_landing.merge(out, true)
		if not _pending_tiles.is_empty():
			var job := _new_job()
			_cut_into(job, job["out"])
			_landing.merge(job["out"], true)
		_land(-1)


## The tile bodies (ray exclusion lists, tests).
func bodies() -> Array[StaticBody3D]:
	var out: Array[StaticBody3D] = []
	for tile: Vector2i in _bodies:
		out.append(_bodies[tile])
	return out


## The zones over every tile (tests).
func zones() -> Array[WaterZone]:
	var out: Array[WaterZone] = []
	for tile: Vector2i in _zones:
		for zone: WaterZone in _zones[tile]:
			out.append(zone)
	return out


## The cell rects (document cells) of the tiles sample rect `rect` reaches: a sample is a corner of
## the four cells round it.
static func tiles_of(grid: Vector2i, rect: Rect2i) -> Array[Vector2i]:
	var cells := Rect2i(0, 0, maxi(grid.x - 1, 0), maxi(grid.y - 1, 0))
	var hit := rect.grow(1).intersection(cells)
	var out: Array[Vector2i] = []
	if not hit.has_area():
		return out
	var t0 := hit.position / TILE
	var t1 := (hit.end - Vector2i.ONE) / TILE
	for tz in range(t0.y, t1.y + 1):
		for tx in range(t0.x, t1.x + 1):
			out.append(Vector2i(tx, tz))
	return out


## Tile `tile`'s water (any thread): {"faces": its wet cells' triangles at WL (world, the map
## frame), "zones": [{"level", "rect" (world XZ)}] one per level}, from document-grid `h` and `wl`
## of grid `grid` whose sample (0, 0) is at world `origin`, `step` apart. Runs in pure C++17 via
## WaterBodiesNative when available, with a bit-exact GDScript fallback.
static func cut(
	h: PackedFloat32Array,
	wl: PackedFloat32Array,
	grid: Vector2i,
	origin: Vector2,
	step: Vector2,
	tile: Vector2i
) -> Dictionary:
	if WaterBodiesNative.active():
		var native := WaterBodiesNative.cut_tile(h, wl, grid, origin, step, tile, TILE)
		if not native.is_empty():
			return native
	return cut_gdscript(h, wl, grid, origin, step, tile)


## Reference GDScript implementation of cut() (used when native is absent or forced off, and for
## native-vs-GDScript parity tests). Skips dry tiles before allocating working arrays.
static func cut_gdscript(
	h: PackedFloat32Array,
	wl: PackedFloat32Array,
	grid: Vector2i,
	origin: Vector2,
	step: Vector2,
	tile: Vector2i
) -> Dictionary:
	var cells := Rect2i(tile * TILE, Vector2i(TILE, TILE)).intersection(
		Rect2i(0, 0, maxi(grid.x - 1, 0), maxi(grid.y - 1, 0))
	)
	if not cells.has_area():
		return {"faces": PackedVector3Array(), "zones": [] as Array[Dictionary]}
	var any_wet := false
	for z in range(cells.position.y, cells.end.y + 1):
		var row := z * grid.x
		for x in range(cells.position.x, cells.end.x + 1):
			var idx := row + x
			if wl[idx] > h[idx]:
				any_wet = true
				break
		if any_wet:
			break
	if not any_wet:
		return {"faces": PackedVector3Array(), "zones": [] as Array[Dictionary]}
	var faces := PackedVector3Array()
	faces.resize(cells.get_area() * 6)
	var n := 0
	# Per tile cell: its level key (NO_KEY dry), its highest corner and whether it is sloped.
	var keys := PackedInt32Array()
	keys.resize(cells.get_area())
	keys.fill(NO_KEY)
	var tops := PackedFloat32Array()
	tops.resize(cells.get_area())
	var sloped := PackedByteArray()
	sloped.resize(cells.get_area())
	for z in range(cells.position.y, cells.end.y):
		var r0 := z * grid.x
		var r1 := r0 + grid.x
		var z0 := origin.y + z * step.y
		var z1 := z0 + step.y
		for x in range(cells.position.x, cells.end.x):
			var a := r0 + x
			var c := r1 + x
			var la := wl[a]
			var lb := wl[a + 1]
			var lc := wl[c]
			var ld := wl[c + 1]
			if not (la > h[a] and lb > h[a + 1] and lc > h[c] and ld > h[c + 1]):
				continue
			var x0 := origin.x + x * step.x
			var x1 := x0 + step.x
			var pa := Vector3(x0, la, z0)
			var pb := Vector3(x1, lb, z0)
			var pc := Vector3(x0, lc, z1)
			var pd := Vector3(x1, ld, z1)
			faces[n] = pa
			faces[n + 1] = pb
			faces[n + 2] = pc
			faces[n + 3] = pb
			faces[n + 4] = pd
			faces[n + 5] = pc
			n += 6
			var top := maxf(maxf(la, lb), maxf(lc, ld))
			var span := top - minf(minf(la, lb), minf(lc, ld))
			var i := (z - cells.position.y) * cells.size.x + x - cells.position.x
			keys[i] = roundi(top / LEVEL_STEP_M)
			tops[i] = top
			sloped[i] = 1 if span > SLOPE_EPS_M and span < SLOPE_MAX_M else 0
	faces.resize(n)
	if n == 0:
		return {"faces": faces, "zones": [] as Array[Dictionary]}
	return {"faces": faces, "zones": _zones_of(cells, keys, tops, sloped, origin, step)}


## A tile's zones from its cells' level keys, highest corners and sloped flags (see cut()): one
## flat zone per level key, except that a 4-connected run of sloped cells holding two keys or more
## (a chute's ramp) is one zone of its own, {"level" (its highest), "rect" (its bounds), "steps"
## ([{"level", "rect"}] one per key, sorted)}, so a ramp is not split into a zone per LEVEL_STEP_M.
## A run of one key (the band where two reaches meet) joins that key's flat zone.
static func _zones_of(
	cells: Rect2i,
	keys: PackedInt32Array,
	tops: PackedFloat32Array,
	sloped: PackedByteArray,
	origin: Vector2,
	step: Vector2
) -> Array[Dictionary]:
	var w := cells.size.x
	var ramp := PackedInt32Array()
	ramp.resize(keys.size())
	ramp.fill(-1)
	var ramps: Array[Dictionary] = []
	for i in keys.size():
		if sloped[i] == 0 or ramp[i] != -1:
			continue
		var run := PackedInt32Array([i])
		ramp[i] = ramps.size()
		var head := 0
		var levels := {}
		while head < run.size():
			var j := run[head]
			head += 1
			_group_cell(levels, keys[j], tops[j], cells.position + Vector2i(j % w, j / w))
			for nb: int in [
				j - w, j + w, j - 1 if j % w > 0 else -1, j + 1 if j % w < w - 1 else -1
			]:
				if nb >= 0 and nb < keys.size() and sloped[nb] == 1 and ramp[nb] == -1:
					ramp[nb] = ramp[i]
					run.append(nb)
		if levels.size() < 2:
			for j in run:
				ramp[j] = -2
		ramps.append(levels)
	var flat := {}
	for i in keys.size():
		if keys[i] != NO_KEY and ramp[i] < 0:
			_group_cell(flat, keys[i], tops[i], cells.position + Vector2i(i % w, i / w))
	var zones: Array[Dictionary] = []
	var order := flat.keys()
	order.sort()
	for key: int in order:
		zones.append(_zone_spec(flat[key], origin, step))
	for levels: Dictionary in ramps:
		if levels.size() < 2:
			continue
		order = levels.keys()
		order.sort()
		var steps: Array[Dictionary] = []
		var bound := Rect2i()
		var top := -INF
		for key: int in order:
			var g: Array = levels[key]
			steps.append(_zone_spec(g, origin, step))
			bound = g[0] if bound.size == Vector2i.ZERO else bound.merge(g[0])
			top = maxf(top, g[1])
		var spec := _zone_spec([bound, top], origin, step)
		spec["steps"] = steps
		zones.append(spec)
	return zones


## Adds cell `cell` (document cells) of level key `key` and highest corner `top` to `groups`
## (key -> [Rect2i bounds, highest top]).
static func _group_cell(groups: Dictionary, key: int, top: float, cell: Vector2i) -> void:
	var g: Array = groups.get(key, [])
	if g.is_empty():
		groups[key] = [Rect2i(cell, Vector2i.ONE), top]
	else:
		g[0] = (g[0] as Rect2i).merge(Rect2i(cell, Vector2i.ONE))
		g[1] = maxf(g[1], top)


## {"level", "rect" (world XZ)} of group `g` ([Rect2i document cells, level]).
static func _zone_spec(g: Array, origin: Vector2, step: Vector2) -> Dictionary:
	var r: Rect2i = g[0]
	return {
		"level": g[1], "rect": Rect2(origin + Vector2(r.position) * step, Vector2(r.size) * step)
	}


## Starts the cut of the followed rect on a worker.
func _start() -> void:
	var job := _new_job()
	last_cut = (job["tiles"] as Array).size()
	job["task"] = WorkerThreadPool.add_task(
		TerraWaterBodies._cut_job.bind(job), false, "TerraWaterBodies"
	)
	_job = job
	set_process(true)


## A cut of the followed tiles over snapshots of the kept arrays (copy-on-write: the next follow's
## write_doc copies them, the worker never sees it).
func _new_job() -> Dictionary:
	var tiles: Array[Vector2i] = []
	tiles.assign(_pending_tiles.keys())
	_pending_tiles.clear()
	return {
		"tiles": tiles,
		"h": _h.duplicate(),
		"wl": _wl.duplicate(),
		"grid": _grid,
		"origin": _origin,
		"step": _step,
		"out": {},
	}


static func _cut_job(job: Dictionary) -> void:
	_cut_into(job, job["out"])


static func _cut_into(job: Dictionary, out: Dictionary) -> void:
	var tiles: Array = job["tiles"]
	if tiles.is_empty():
		return
	if WaterBodiesNative.active():
		var batch := WaterBodiesNative.cut_tiles(
			job["h"], job["wl"], job["grid"], job["origin"], job["step"], tiles, TILE
		)
		if not batch.is_empty():
			out.merge(batch, true)
			return
	for tile: Vector2i in tiles:
		out[tile] = cut_gdscript(job["h"], job["wl"], job["grid"], job["origin"], job["step"], tile)


## One landing frame: a finished cut joins the landing (and the tiles followed meanwhile start
## their own), then tiles are set until `budget_usec` or LAND_FACES is spent (at least one;
## negative: all).
func _land(budget_usec: int) -> void:
	if not _job.is_empty() and WorkerThreadPool.is_task_completed(int(_job.task)):
		WorkerThreadPool.wait_for_task_completion(int(_job.task))
		_landing.merge(_job["out"], true)
		_job = {}
		if not _pending_tiles.is_empty():
			_start()
	var started := Time.get_ticks_usec()
	var faces := 0
	last_landed = 0
	for tile: Vector2i in _landing.keys():
		var over := Time.get_ticks_usec() - started >= budget_usec or faces >= LAND_FACES * 3
		if last_landed > 0 and budget_usec >= 0 and over:
			break
		var piece: Dictionary = _landing[tile]
		_landing.erase(tile)
		faces += (piece["faces"] as PackedVector3Array).size()
		_set_tile(tile, piece)
		last_landed += 1
		landed += 1
	set_process(is_building())


## Puts cut `piece` on tile `tile`: its body's faces set in place (made when missing, freed when
## dry), its zones replaced only when they moved.
func _set_tile(tile: Vector2i, piece: Dictionary) -> void:
	var was: Dictionary = _cuts.get(tile, {})
	var faces: PackedVector3Array = piece["faces"]
	var body: StaticBody3D = _bodies.get(tile)
	if faces.is_empty():
		if body != null:
			remove_child(body)
			body.free()
			_bodies.erase(tile)
	elif body == null:
		body = WaterSurface.make_body("Surface_%d_%d" % [tile.x, tile.y], faces, null)
		add_child(body)
		_bodies[tile] = body
	elif faces != was.get("faces", PackedVector3Array()):
		var shape := (body.get_child(0) as CollisionShape3D).shape as ConcavePolygonShape3D
		shape.set_faces(faces)
	if piece["zones"] != was.get("zones", []):
		for zone: WaterZone in _zones.get(tile, []):
			zone.release_bodies()
			remove_child(zone)
			zone.free()
		var made: Array[WaterZone] = []
		var k := 0
		for spec: Dictionary in piece["zones"]:
			var rects: Array[Rect2] = [spec["rect"]]
			var levels := PackedFloat32Array()
			if spec.has("steps"):
				rects.clear()
				for s: Dictionary in spec["steps"]:
					rects.append(s["rect"])
					levels.append(s["level"])
			var name_k := "Zone_%d_%d_%d" % [tile.x, tile.y, k]
			var zone := WaterZone.create_for_footprint(name_k, spec["level"], rects, levels)
			k += 1
			if zone != null:
				add_child(zone)
				made.append(zone)
		if made.is_empty():
			_zones.erase(tile)
		else:
			_zones[tile] = made
	if faces.is_empty() and (piece["zones"] as Array).is_empty():
		_cuts.erase(tile)
	else:
		_cuts[tile] = piece


## Forgets every tile (a grid of another shape): bodies and zones freed, a cut in flight dropped.
func _clear() -> void:
	if not _job.is_empty():
		TerraSession.park_task(int(_job.task))
	_job = {}
	_pending_tiles.clear()
	_landing.clear()
	for tile: Vector2i in _zones:
		for zone: WaterZone in _zones[tile]:
			zone.release_bodies()
	for child in get_children():
		remove_child(child)
		child.free()
	_bodies.clear()
	_zones.clear()
	_cuts.clear()
	set_process(false)
