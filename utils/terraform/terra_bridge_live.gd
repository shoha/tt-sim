class_name TerraBridgeLive
extends RefCounted
## The bridge's side of live water (card water-tiles-build, W2a; TerraWaterLive), split out of
## TerraBridge, which is at its line cap; every function takes the bridge.
##
## A held landing of a live stroke (follow()) draws the carve, the water and the bed from the
## derive's tiles in the frame it lands, with no whole-map work: the ground's heights as for any
## held stroke (GroundGrid.upload), the water from the tiles whose WL changed (WaterGrid.upload,
## TerraDerive.tile_bytes kind 7, the derive's wl_rect) and the bed from the derive's own wet
## dressing WD (GroundGrid.upload_wet, kind 6, read by the painted ground in place of its whole-map
## texture). The painted water follows the landing too (TerraBridge.land's held follow), and the
## grid draws in the painted water's own material, stepping aside wherever it has drawn. No water
## collision is built while the stroke is held, and the plants are hidden from the derive's WL over
## its changed rect (written into the stroke's own copy of the document-grid levels, write_doc over
## that rect only).
##
## The release (convert_start(), convert_land()): the derive's water converted to bodies on a
## worker (TerraBridge._convert over a snapshot), then written into the document (_apply_water).
##
## The pen-to-pixel log (events, while `log_events`): every landing that showed a carve, water or
## bed notes the frame of the pointer sample its derive was started from (TerraBridge.live_flight)
## and its own frame; the painted water notes its installs.

## The pointer frame of the held derive landing now (TerraBridge.land), read by the painted water's
## follow for its log; -1 outside a live landing.
static var landing_sample := -1
## The pen-to-pixel log's switch (the measuring job) and its entries: {"ev": "carve" | "water" |
## "bed", "sample", "frame"}.
static var log_events := false
static var events: Array[Dictionary] = []


## Logs that `ev` showed this frame for the pointer sample of frame `sample` (nothing for -1).
static func note(ev: String, sample: int) -> void:
	if sample < 0 or not log_events:
		return
	events.append({"ev": ev, "sample": sample, "frame": Engine.get_process_frames()})


## The press of a live stroke: the water grid (in the painted water's material when it draws) and
## the ground's wet layers made whole once, and the stroke's own copy of the document-grid levels
## (for the plant hide).
static func prepare(bridge: TerraBridge) -> void:
	if bridge == null or bridge.session == null:
		return
	var derive := bridge.session.settled_derive()
	var terrain := bridge._terrain()
	if derive == null or terrain == null:
		return
	var t0 := Time.get_ticks_usec()
	var view := bridge.water_view()
	var painted: Material = view.get("_material") if view != null else null
	WaterGrid.attach(terrain, derive, painted)
	if terrain.ground_grid != null:
		terrain.ground_grid.upload_wet(Rect2i(), derive)
		terrain.ground_grid.set_wet_tiles(true)
	bridge.session.take_live_water()
	var root := bridge.session.get_parent() as Node3D
	if root != null:
		var lv := TerraWaterBodies.of(root).levels()
		bridge.live_levels = lv.duplicate()
		bridge.live_levels["h"] = (lv.h as PackedFloat32Array).duplicate()
		bridge.live_levels["wl"] = (lv.wl as PackedFloat32Array).duplicate()
	bridge.live_usec = {"prepare": Time.get_ticks_usec() - t0}


## A held landing of a live stroke (see the header); `heights` the document rect its carve moved.
## Costs into bridge.live_usec.
static func follow(bridge: TerraBridge, heights: Rect2i) -> void:
	var sample := bridge.live_flight
	if heights.has_area():
		note("carve", sample)
	_follow_tiles(bridge, sample, true)


## A settled landing: the water grid (while it stands) and the ground's wet layers follow it too.
static func settle(bridge: TerraBridge) -> void:
	_follow_tiles(bridge, -1, false)


## The water grid goes and the ground reads its whole-map wet dressing again (a release once the
## painted water has drawn it all, TerraWaterLive._drop_step).
static func drop(bridge: TerraBridge) -> void:
	var terrain := bridge._terrain()
	if terrain == null:
		return
	var grid := WaterGrid.of(terrain)
	if grid != null:
		grid.queue_free()


## The landing (see the header); `held` also hides the plants in the new water.
static func _follow_tiles(bridge: TerraBridge, sample: int, held: bool) -> void:
	var session := bridge.session
	var derive := session.settled_derive() if session != null else null
	var terrain := bridge._terrain()
	if derive == null or terrain == null:
		return
	var live := session.take_live_water()
	var wl: Rect2i = live.wl
	var wd: Rect2i = live.wd
	var t0 := Time.get_ticks_usec()
	var water := WaterGrid.of(terrain)
	var layers := 0
	if wl.has_area() and water != null:
		layers += water.upload(wl, derive)
		note("water", sample)
	var t1 := Time.get_ticks_usec()
	var ground := terrain.ground_grid
	if wd.has_area() and ground != null and (held or ground.wet_tiles()):
		layers += ground.upload_wet(wd, derive)
		note("bed", sample)
	var t2 := Time.get_ticks_usec()
	var wet := TerraBridge.doc_rect(wl) if wl.has_area() else Rect2i()
	if held and wet.has_area() and not bridge.live_levels.is_empty():
		derive.call("write_doc", "H2", wet, bridge.live_levels.h)
		derive.call("write_doc", "WL", wet, bridge.live_levels.wl)
		bridge._hide_wet(wet, bridge.live_levels)
		bridge.live_hid = true
	bridge.live_usec = {
		"water": t1 - t0,
		"bed": t2 - t1,
		"hide": Time.get_ticks_usec() - t2,
		"hidden": bridge.last_hidden if held else 0,
		"rect": wet.get_area(),
		"layers": layers,
	}


## The same-frame landing (TerraWaterLive.join): takes the held derive the brush started earlier in
## this frame, waiting for it, and lands it before the draw. Returns the microseconds waited (-1:
## none in flight).
static func join(bridge: TerraBridge) -> int:
	var session := bridge.session
	if session == null or not session.held_pending():
		return -1
	var t0 := Time.get_ticks_usec()
	var busy := bool(session._derive.call("is_busy"))
	if not session.take_held(true):
		return -1
	var waited := Time.get_ticks_usec() - t0 if busy else 0
	bridge.land(true)
	return waited


## Starts the release's conversion of the settled derive's water on a worker: {"task", "result"},
## or {} when the water did not move (nothing to write).
static func convert_start(bridge: TerraBridge) -> Dictionary:
	var moved := bridge._moved_water()
	if moved.is_empty():
		return {}
	var doc := bridge.session.doc
	var snap := WaterMeshBuilder.snapshot(doc)
	snap.terra = (doc.terra as TerraDoc).duplicate() if doc.terra is TerraDoc else null
	var result := {}
	var run := TerraBridge._convert.bind(moved.records, moved.falls, snap, result)
	return {"task": WorkerThreadPool.add_task(run, false, "Live water bodies"), "result": result}


## Writes a landing's bed (`bed`: {"rect", "bytes": WaterDressing.block, "wet"}, the conversion's)
## into the document's wet dressing and the ground's texture (AuthoredTerrain
## .refresh_water_dressing), so the carved bed and its shore draw from this frame, under water that
## is still on its way (card terraform-p3-arrival round 5); the water editor's dressing replaces it
## with the same bytes when it lands. Nothing when the block is empty, or holds no wet sample on a
## map without a dressing. TerraBridge._draw_bed's body, moved here to keep the bridge under its
## line cap until its split (W2b).
static func draw_bed(bridge: TerraBridge, bed: Dictionary) -> void:
	var block: PackedByteArray = bed.get("bytes", PackedByteArray())
	var rect: Rect2i = bed.get("rect", Rect2i())
	var doc := bridge.session.doc if bridge.session != null else null
	if doc == null or block.size() != rect.get_area() * WaterDressing.CHANNELS or block.is_empty():
		return
	var grid := Vector2i(doc.samples_x(), doc.samples_z())
	var size := grid.x * grid.y * WaterDressing.CHANNELS
	var had := doc.water_dressing.size() == size
	if not had and not bool(bed.get("wet", false)):
		return
	var field := Image.create_empty(grid.x, grid.y, false, Image.FORMAT_RGBA8)
	if had:
		field.set_data(grid.x, grid.y, false, Image.FORMAT_RGBA8, doc.water_dressing)
	var part := Image.create_from_data(rect.size.x, rect.size.y, false, Image.FORMAT_RGBA8, block)
	field.blit_rect(part, Rect2i(Vector2i.ZERO, rect.size), rect.position)
	doc.water_dressing = field.get_data()
	var terrain := bridge._terrain()
	if terrain != null:
		terrain.refresh_water_dressing()
	bridge.bed_frame = Engine.get_process_frames()
	bridge.bed_msec = Time.get_ticks_msec()


## Writes a finished conversion (convert_start) into the document.
static func convert_land(bridge: TerraBridge, job: Dictionary) -> void:
	WorkerThreadPool.wait_for_task_completion(int(job.task))
	var result: Dictionary = job.result
	bridge._apply_water(result, int(result.get("usec", 0)))
