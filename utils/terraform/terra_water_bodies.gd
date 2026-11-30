class_name TerraWaterBodies
extends Node3D
## The water to play on, from the derive (card terraform-p3-water; docs/systems/terraform.md
## "Water from the derive"). On a section map under the switch the water's collision and its zones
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
##
## Landings. TerraBridge.land (settled only: a held stroke's water is the painted field's look)
## and the load's swap_water call follow(): the document-grid H2 and WL of the last follow take
## the derive's in place (TerraDerive.write_doc, a native compare) and say where they moved; the
## tiles that rect reaches are cut on a WorkerThreadPool task from snapshots, and land on later
## frames within LAND_BUDGET_USEC and LAND_FACES (at least one tile a frame), each tile's old body
## and zones answering until replaced (TerrainCollision.flush_async's pattern, card
## terraform-p3-followers). A follow while a cut runs is merged into the next one, started when it
## lands. A tile whose faces and zones did not change keeps its nodes (a replaced zone would
## splash the tokens in it again).

## The node's name under the map root.
const NODE_NAME := "TerraWaterBodies"
## Cells per tile side (8 m at the 0.25 m sample step, TerrainCollision.TILE_QUADS and
## PainterWaterTiles.TILE alike).
const TILE := 32
## Main-thread microseconds, and faces (triangles), a landing frame may spend setting tiles (at
## least one tile a frame): Jolt builds a concave shape on the main thread when its faces are set.
const LAND_BUDGET_USEC := 1500
const LAND_FACES := 4096
## Wet cells whose highest corner levels lie within this are one zone's.
const LEVEL_STEP_M := 0.05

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
## sample rect followed while it ran (cut when it lands).
var _job: Dictionary = {}
var _pending := Rect2i()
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
## since the last follow is cut on a worker (see the header). Returns the sample rect that moved
## (the whole grid on the first follow), empty when nothing did.
func follow(derive: Object, doc: MapDocument) -> Rect2i:
	var grid := Vector2i(doc.samples_x(), doc.samples_z())
	var rect := Rect2i()
	if grid != _grid or _h.size() != grid.x * grid.y or _wl.size() != _h.size():
		_clear()
		_grid = grid
		_origin = doc.sample_to_world(Vector2.ZERO)
		_step = doc.sample_step()
		_h = derive.call("doc_heights")
		_wl = derive.call("doc_water")
		rect = Rect2i(Vector2i.ZERO, grid)
	else:
		var moved_h: Rect2i = derive.call("write_doc", "H2", Rect2i(), _h)
		var moved_wl: Rect2i = derive.call("write_doc", "WL", Rect2i(), _wl)
		rect = MaskBrush.merge_rect(moved_h, moved_wl)
	if not rect.has_area():
		return rect
	_pending = MaskBrush.merge_rect(_pending, rect)
	if _job.is_empty():
		_start()
	return rect


## The document-grid H2 and WL of the last follow, shared (read them on the main thread before the
## next follow): {"h", "wl", "grid" (Vector2i), "origin" (map XZ of sample 0), "step"}; ScatterHide
## reads where the water stands from them.
func levels() -> Dictionary:
	return {"h": _h, "wl": _wl, "grid": _grid, "origin": _origin, "step": _step}


## True while a cut runs or cut tiles wait to land.
func is_building() -> bool:
	return not (_job.is_empty() and _landing.is_empty() and not _pending.has_area())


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
		if _pending.has_area():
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
## of grid `grid` whose sample (0, 0) is at world `origin`, `step` apart.
static func cut(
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
	var faces := PackedVector3Array()
	faces.resize(cells.get_area() * 6)
	var n := 0
	var groups := {}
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
			var key := roundi(top / LEVEL_STEP_M)
			var g: Array = groups.get(key, [])
			if g.is_empty():
				groups[key] = [Rect2i(x, z, 1, 1), top]
			else:
				g[0] = (g[0] as Rect2i).merge(Rect2i(x, z, 1, 1))
				g[1] = maxf(g[1], top)
	faces.resize(n)
	var zones: Array[Dictionary] = []
	var keys := groups.keys()
	keys.sort()
	for key: int in keys:
		var g: Array = groups[key]
		var r: Rect2i = g[0]
		var at := origin + Vector2(r.position) * step
		zones.append({"level": g[1], "rect": Rect2(at, Vector2(r.size) * step)})
	return {"faces": faces, "zones": zones}


## Starts the cut of the followed rect on a worker.
func _start() -> void:
	var job := _new_job()
	last_cut = (job["tiles"] as Array).size()
	job["task"] = WorkerThreadPool.add_task(
		TerraWaterBodies._cut_job.bind(job), false, "TerraWaterBodies"
	)
	_job = job
	set_process(true)


## A cut of the followed rect over snapshots of the kept arrays (copy-on-write: the next follow's
## write_doc copies them, the worker never sees it).
func _new_job() -> Dictionary:
	var job := {
		"tiles": tiles_of(_grid, _pending),
		"h": _h.duplicate(),
		"wl": _wl.duplicate(),
		"grid": _grid,
		"origin": _origin,
		"step": _step,
		"out": {},
	}
	_pending = Rect2i()
	return job


static func _cut_job(job: Dictionary) -> void:
	_cut_into(job, job["out"])


static func _cut_into(job: Dictionary, out: Dictionary) -> void:
	for tile: Vector2i in job["tiles"]:
		out[tile] = cut(job["h"], job["wl"], job["grid"], job["origin"], job["step"], tile)


## One landing frame: a finished cut joins the landing (and the rect followed meanwhile starts its
## own), then tiles are set until `budget_usec` or LAND_FACES is spent (at least one; negative:
## all).
func _land(budget_usec: int) -> void:
	if not _job.is_empty() and WorkerThreadPool.is_task_completed(int(_job.task)):
		WorkerThreadPool.wait_for_task_completion(int(_job.task))
		_landing.merge(_job["out"], true)
		_job = {}
		if _pending.has_area():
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
			var name_k := "Zone_%d_%d_%d" % [tile.x, tile.y, k]
			var zone := WaterZone.create_for_footprint(name_k, spec["level"], rects)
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
	_pending = Rect2i()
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
