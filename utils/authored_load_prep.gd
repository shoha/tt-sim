class_name AuthoredLoadPrep
extends RefCounted

## The pure data an authored map's load needs before it can make its nodes, computed on
## worker threads while the main thread waits under the loading screen for the ground
## textures (MapSourceLoader._create_authored_root_async). Before P4b-0 all of it ran on the
## main thread inside two frames of the load (the wet dressing 114 ms, the water mesh 85 ms,
## the rule fields 24 ms, the skirt 33 ms and the chunk arrays on a 150 ft badlands map with
## five water bodies); the main thread now only makes the nodes and resources from it.
##
## Parts, one task each, reading the document only (no Node, no texture or other resource
## the renderer owns, so also safe under the headless dummy renderer, whose textures are not
## thread-safe: GlbUtils.threaded_loads_safe). Each task writes its own Dictionary; finish()
## merges them on the main thread:
##   DRESSING         WaterDressing.field_of (AuthoredTerrain stores it in the document)
##   WATER            WaterMeshBuilder.build (AuthoredWater's geometry, the waterfalls'
##                    included), only with water
##   FLOW             WaterFlowBaker.refreshed: {} when the stored flow map is fresh (its stamp
##                    matches), else the flow baked again (a level written without one, saved
##                    by an older build or edited outside the editor); the loader stores it in
##                    the document (WaterFlowBaker.store) before the water's nodes. Only with
##                    water or a stored flow
##   FIELDS, CHUNKS   TerrainMeshBuilder.grid_fields, then every chunk's mesh arrays with them
##   SKIRT            RiverExitMesh.skirt_parts: the skirt's arrays, and the channel and
##                    water of the rivers that leave the map (P6-1)
##   CROSSINGS        CrossingGeometry.build (AuthoredCrossings' geometry), only with crossings
##   WALLS            WallGeometry.build (AuthoredWalls' geometry), only with walls
##   STRUCTURES       StructureGeometry.build (AuthoredStructures' geometry), only with structures,
##                    with the decor library info, the plant plans and the keys
##                    (StructureLoadInfo.prepare)
## Summary: docs/ARCHITECTURE.md Map Loading Flow.

const DRESSING := "dressing"
const WATER := "water"
const FLOW := "flow"
const FIELDS := "fields"
const CHUNKS := "chunks"
const SKIRT := "skirt"
const CROSSINGS := "crossings"
const WALLS := "walls"
const STRUCTURES := "structures"

var _tasks: PackedInt64Array = PackedInt64Array()
var _outs: Array[Dictionary] = []


## Starts the tasks for `doc`, which must not change until finish(). With `with_ground` false
## (a map whose ground is drawn by GroundGrid from a TerraSession's derive, which provides its own
## rule fields and wet dressing), skips DRESSING, FIELDS and CHUNKS.
static func start(doc: MapDocument, with_ground: bool = true) -> AuthoredLoadPrep:
	var prep := AuthoredLoadPrep.new()
	var parts: Array[String] = [SKIRT]
	if with_ground:
		parts = [DRESSING, FIELDS, SKIRT]
	if not doc.water_bodies.is_empty():
		parts.append(WATER)
	if _needs_flow(doc):
		parts.append(FLOW)
	if not doc.crossings.is_empty():
		parts.append(CROSSINGS)
	if not doc.walls.is_empty():
		parts.append(WALLS)
	if not doc.structures.is_empty():
		parts.append(STRUCTURES)
		StructureRecipes.ensure_served()
	# A worker reads the decor library's GLBs only where threaded loads are safe (not the dummy
	# renderer).
	var with_info := GlbUtils.threaded_loads_safe()
	for part in parts:
		var out := {}
		prep._outs.append(out)
		prep._tasks.append(
			WorkerThreadPool.add_task(
				func() -> void: work(doc, part, out, with_info), false, "AuthoredLoadPrep " + part
			)
		)
	return prep


## True when every task has finished.
func is_done() -> bool:
	for task in _tasks:
		if not WorkerThreadPool.is_task_completed(task):
			return false
	return true


## Waits for every task and returns the parts merged ({} after the first call).
func finish() -> Dictionary:
	for task in _tasks:
		WorkerThreadPool.wait_for_task_completion(task)
	_tasks = PackedInt64Array()
	var merged := {}
	for out in _outs:
		merged.merge(out)
	_outs.clear()
	return merged


## Everything start() and finish() would give, on the calling thread (tests).
static func compute(doc: MapDocument, with_ground: bool = true) -> Dictionary:
	var out := {}
	if not doc.structures.is_empty():
		StructureRecipes.ensure_served()
	for part in [DRESSING, FIELDS, SKIRT, WATER, FLOW, CROSSINGS, WALLS, STRUCTURES]:
		if not with_ground and (part == DRESSING or part == FIELDS):
			continue
		if part == WATER and doc.water_bodies.is_empty():
			continue
		if part == FLOW and not _needs_flow(doc):
			continue
		if part == CROSSINGS and doc.crossings.is_empty():
			continue
		if part == WALLS and doc.walls.is_empty():
			continue
		if part == STRUCTURES and doc.structures.is_empty():
			continue
		work(doc, part, out)
	return out


## One part (see the header) into `out`. Touches no Node.
static func work(doc: MapDocument, part: String, out: Dictionary, with_info: bool = true) -> void:
	match part:
		DRESSING:
			out[DRESSING] = WaterDressing.field_of(doc)
		WATER:
			out[WATER] = WaterMeshBuilder.build(doc)
		FLOW:
			out[FLOW] = WaterFlowBaker.refreshed(doc)
		CROSSINGS:
			out[CROSSINGS] = CrossingGeometry.build(doc)
		WALLS:
			out[WALLS] = WallGeometry.build(doc)
		STRUCTURES:
			out[STRUCTURES] = StructureLoadInfo.prepare(doc, PaletteLibrary.DEFAULT_ROOT, with_info)
		FIELDS:
			var fields := TerrainMeshBuilder.grid_fields(doc)
			var chunks := {}
			for cell in TerrainMeshBuilder.chunk_cells(doc):
				chunks[cell] = TerrainMeshBuilder.build_chunk_arrays(doc, cell, fields)
			out[FIELDS] = fields
			out[CHUNKS] = chunks
		SKIRT:
			out[SKIRT] = RiverExitMesh.skirt_parts(
				doc,
				AuthoredTerrain.skirt_width_m(),
				AuthoredTerrain.SKIRT_FADE_M,
				AuthoredTerrain.SKIRT_WOBBLE
			)


## True when the load checks the flow map: the document has water or a stored flow.
static func _needs_flow(doc: MapDocument) -> bool:
	return not doc.water_bodies.is_empty() or not doc.water_flow.is_empty()
