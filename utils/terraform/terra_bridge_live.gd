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
## collision is built while the stroke is held, and no plant is hidden on the CPU: the plants
## standing in the water collapse in their own shaders from the grid's layers (WaterGrid,
## shaders/live_water_hide.gdshaderinc), and the stroke's wet rect is kept for the release (drop()).
## The painted ground's shore role takes the wet dressing's bed and shore from the same kind 6
## layers (painter_ground_body's zone_shore), so the sand lands with the bed, not at the release.
##
## The release (convert_start(), convert_land()): the derive's water converted to bodies on a
## worker (TerraBridge._convert over a snapshot), then written into the document (_apply_water).
##
## The pen-to-pixel log (events, while `log_events`): every landing that showed a carve, water or
## bed notes the frame of the pointer sample its derive was started from (TerraBridge.live_flight)
## and its own frame; the painted water notes its installs.

## The scatter's meta that holds a WeakRef to the painted trees' host (PainterTrees.HOST_META).
const PAINTED_TREES_META := &"painter_trees_host"
## The bridge's meta that holds the session stage of a pending undo or redo (settle()).
const HISTORY_META := &"history_stage"

## How long the handover (hand_over) waits for the finished scatter's work to start before it gives
## the plants back anyway. A var, not a const: a headless test on a slow runner raises it, since
## its stepped frames can take longer than the cap on wall-clock time.
static var handover_cap_usec := 3000000

## The pointer frame of the held derive landing now (TerraBridge.land), read by the painted water's
## follow for its log; -1 outside a live landing.
static var landing_sample := -1
## The pairing log (card river-lockstep, PainterWaterLockstep): every land() is numbered
## (`land_seq`), the ground shows the newest (`ground_seq`: every landing writes it in its frame)
## and the painted water notes the landing its drawn field equals (`water_seq`). A frame whose two
## differ draws ground and water of different derives.
static var land_seq := 0
static var ground_seq := 0
static var water_seq := 0
## The pen-to-pixel log's switch (the measuring job) and its entries: {"ev": "carve" | "water" |
## "bed", "sample", "frame"}.
static var log_events := false
static var events: Array[Dictionary] = []
## The handover's wait (hand_over): true once the finished scatter's work (a regeneration or its
## shrinks) has been seen since the drop, and the drop's microseconds. The regeneration that takes
## the stroke's plants out starts a few frames AFTER the drop (measured 2026-12-01, card
## water-giveway-2: drop at R+0.07 s, nothing settling, the first shrinks at R+0.19 s), so a
## handover that only waited for "nothing running" let the grass back for a second.
static var _handover_seen := false
static var _handover_usec := 0
## True from a press that found no settled derive (prepare) until a landing while the stroke is held
## makes its grid (_follow_tiles); every press sets it.
static var _attach_due := false


## A landing (TerraBridge.land, its heights written): numbered for the pairing log, and `sample`
## (the pointer frame of a live held landing, else -1) for the painted water's follow.
static func landed(sample: int) -> void:
	landing_sample = sample
	land_seq += 1
	ground_seq = land_seq


## Whether the painted water draws an older landing than the ground does (the pairing log): the
## live WaterGrid under the painted look draws only then (card river-jag, WaterGrid's header).
static func painted_behind() -> bool:
	return water_seq < ground_seq


## Logs that `ev` showed this frame for the pointer sample of frame `sample` (nothing for -1).
static func note(ev: String, sample: int) -> void:
	if sample < 0 or not log_events:
		return
	events.append({"ev": ev, "sample": sample, "frame": Engine.get_process_frames()})


## The press of a live stroke: the water grid (in the painted water's material when it draws) and
## the ground's wet layers made whole once, and the stroke's own copy of the document-grid levels
## (for the plant hide). A press made while a derive is in flight (a gesture, undo or peer op
## landing just before it, or any work pending ahead of it: no settled derive) gets its grid at the
## first landing, held or settled, that comes while the stroke is held (_follow_tiles,
## `_attach_due`), so the press never waits for the worker. None comes once the stroke's release or
## cancel has turned live_hold off, so never after its drop.
static func prepare(bridge: TerraBridge) -> void:
	if bridge == null or bridge.session == null:
		return
	var derive := bridge.session.settled_derive()
	var terrain := bridge._terrain()
	_attach_due = derive == null or terrain == null
	if _attach_due:
		return
	var t0 := Time.get_ticks_usec()
	# What landed since the last landing was followed (held frames of another tool) goes into the
	# kept layers first, so the attach finds them up to date (card river-press).
	var live := bridge.session.take_live_water()
	WaterGrid.follow_shared(live.wl, derive)
	var ground: GroundGrid = terrain.get("ground_grid")
	if ground != null and ground.has_wet():
		ground.upload_wet(live.wd, derive)
	_attach(bridge, derive, terrain)
	bridge.live_wet = Rect2i()
	bridge.live_usec = {"prepare": Time.get_ticks_usec() - t0}


## A held landing of a live stroke (see the header); `heights` the document rect its carve moved.
## Costs into bridge.live_usec.
static func follow(bridge: TerraBridge, heights: Rect2i) -> void:
	var sample := bridge.live_flight
	if heights.has_area():
		note("carve", sample)
	_follow_tiles(bridge, sample, true)


## A settled landing: the water grid (while it stands) and the ground's wet layers follow it too.
## The landing of an undo or a redo (the stage TerraEditor noted in the bridge's HISTORY_META, card
## river-gesture) hands its derive to the painted water now, at once (PainterWaterField.follow
## at_once): its water draws in the frame its carve does, with no arrival. The bridge's own follow
## waits for the water's conversion (the bed) and then replays the fill from upstream, so a redo
## showed the bare channel for about 0.5 s and then filled for 0.6 s; that later follow now finds
## nothing moved.
static func settle(bridge: TerraBridge) -> void:
	_follow_tiles(bridge, -1, false)
	var stage := int(bridge.get_meta(HISTORY_META, -1))
	if stage >= 0 and bridge.session != null and bridge.session.settled_stage() >= stage:
		bridge.remove_meta(HISTORY_META)
		bridge._follow_water(false, true)


## True while the water editor lands the release's water or the scatter regenerates (its pending
## requests included): TerraWaterLive keeps the water grid until both are done.
static func settling(bridge: TerraBridge) -> bool:
	var editor := bridge._editor_now()
	var water: WaterEditor = editor.get("water") if editor != null else null
	var scatter := bridge._scatter()
	return (water != null and water.is_working()) or (scatter != null and scatter.is_regenerating())


## The water grid goes (a release once the painted water has drawn it all, TerraWaterLive
## ._drop_step). The plants its layers collapsed in their shaders are collapsed on the CPU in the
## same frame (TerraBridge._hide_wet by the grid's own rule, WaterGrid.deep_at, over the stroke's
## `live_wet`); the scatter's regeneration has usually taken them out by then (it keeps plants out
## of the water written at the release); the few it kept are dropped once it is done
## (TerraBridge._show_hidden). With `keep_plants` (a released stroke, not a cancelled one) the
## grid's drawing goes but the plants' give-way stays on its layers (WaterGrid.hand_plants) until
## the finished scatter has taken over (hand_over), so what the give-way hid on the bank and the
## sand ring does not come back between the drop and the end of the regeneration's shrinks.
static func drop(bridge: TerraBridge, keep_plants := false) -> void:
	var terrain := bridge._terrain()
	if terrain == null:
		return
	var grid := WaterGrid.of(terrain)
	if grid == null:
		return
	if bridge.live_wet.has_area():
		bridge._hide_wet(bridge.live_wet, {"deep": grid.deep_at})
		bridge.live_hid = bridge.last_hidden > 0 or bridge.live_hid
		bridge.live_usec["drop_hidden"] = bridge.last_hidden
		bridge.live_wet = Rect2i()
	if keep_plants and WaterGrid.plants_on:
		grid.hand_plants()
		_handover_seen = false
		_handover_usec = Time.get_ticks_usec()
	grid.queue_free()


## The handover (TerraWaterLive's frame, only while WaterGrid.handed()): the plants' give-way goes
## off once the finished scatter's regeneration over the stroke has replaced its rows: the shrinks
## it starts for the plants it takes out (ScatterShrink.running) have been seen since the drop and
## are over, and no landing or regeneration is under way (settling). The old rows stand at full
## size in those shrink nodes until they end (measured 2026-12-01, card water-giveway-2 round 4:
## drop at R+0.06 s, a few frames with nothing running, the regeneration's shrinks from R+0.16 s
## to about R+1.2 s), so a handover that took any regeneration for the takeover released in that
## gap and let the grass back over the water for a second. If no shrink starts within
## handover_cap_usec (a stroke through no plants), the give-way goes then, and says so.
static func hand_over(bridge: TerraBridge) -> void:
	if not WaterGrid.handed() or bridge.live_hold or bridge.water_pending():
		return
	if ScatterShrink.running > 0:
		_handover_seen = true
		return
	if settling(bridge):
		return
	if not _handover_seen:
		if Time.get_ticks_usec() - _handover_usec < handover_cap_usec:
			return
		print("TerraBridgeLive.hand_over: no shrinks since the drop; the give-way goes at the cap")
	_handover_seen = false
	WaterGrid.release_plants(WaterGrid.RELEASE_FADE_S)  # unfolds over the fade, not in one frame


## The painted trees the landing's water reached start their eased give-way (card tree-giveway-ease,
## PainterTrees.water_reached over the derive samples `wl`, the whole grid when empty). Found by the
## scatter's meta, so this script never names the painter's classes; nothing under Classic.
static func _trees_reached(bridge: TerraBridge, water: WaterGrid, wl: Rect2i) -> void:
	var scatter := bridge._scatter()
	if water == null or scatter == null or not scatter.has_meta(PAINTED_TREES_META):
		return
	var ref: Variant = scatter.get_meta(PAINTED_TREES_META)
	var host: Object = (ref as WeakRef).get_ref() if ref is WeakRef else null
	if host != null:
		host.call(&"water_reached", water, water.world_rect(wl))


## The landing (see the header); `held` also grows the stroke's wet rect (`live_wet`).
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
	# A held stroke whose press found no settled derive (prepare): its first landing, held or
	# settled, makes the grid and the wet layers whole from this derive (a grid a released stroke
	# left standing is replaced), so this landing's rects are drawn already. Never once the stroke
	# has ended: live_hold goes off at its release or cancel, before its drop.
	var fresh := _attach_due and bridge.live_hold
	if fresh:
		_attach_due = false
		water = _attach(bridge, derive, terrain)
		bridge.live_wet = Rect2i()
		note("water", sample)
		_trees_reached(bridge, water, Rect2i())
	elif wl.has_area() and water != null:
		layers += water.upload(wl, derive)
		note("water", sample)
		_trees_reached(bridge, water, wl)
	elif water == null:
		layers += WaterGrid.follow_shared(wl, derive)  # the kept layers follow (card river-press)
	var t1 := Time.get_ticks_usec()
	var ground := terrain.ground_grid
	if not fresh and wd.has_area() and ground != null and (held or ground.has_wet()):
		layers += ground.upload_wet(wd, derive)
		note("bed", sample)
	var t2 := Time.get_ticks_usec()
	var wet := TerraBridge.doc_rect(wl) if wl.has_area() else Rect2i()
	if held and wet.has_area():
		bridge.live_wet = bridge.live_wet.merge(wet) if bridge.live_wet.has_area() else wet
	bridge.live_usec = {
		"water": t1 - t0,
		"bed": t2 - t1,
		"rect": wet.get_area(),
		"layers": layers,
	}


## The water grid (in the painted water's material when it draws) and the ground's wet layers, made
## whole from `derive`: the press's (prepare) or a late press's first held landing (_follow_tiles).
## A give-way still handed over from the last stroke passes to the new grid (WaterGrid.attach).
static func _attach(bridge: TerraBridge, derive: RefCounted, terrain: Node3D) -> WaterGrid:
	var view := bridge.water_view()
	var painted: Material = view.get("_material") if view != null else null
	# The painted water draws the water of every frame it has caught up with (WaterGrid header).
	var behind := Callable() if painted == null else painted_behind
	var grid := WaterGrid.attach(terrain, derive, painted, behind)
	var ground: GroundGrid = terrain.get("ground_grid")
	if ground != null:
		ground.upload_wet(Rect2i(), derive)
		ground.set_wet_tiles(true)
	return grid


## The press's textures made at map load (card river-press, PainterWaterWarm): the water grid's
## layers and the ground's wet layers from the settled derive, with the plants' two global textures
## pointed at them. A global texture set marks every plant material dirty (two frames of uniform
## set rebuilds after each press, card river-hitch); made here, the press refills them in place.
static func prime(bridge: TerraBridge) -> void:
	if bridge == null or bridge.session == null:
		return
	var derive := bridge.session.settled_derive()
	var terrain := bridge._terrain()
	if derive == null or terrain == null:
		return
	var view := bridge.water_view()
	WaterGrid.prime(derive, view.get("_material") if view != null else null)
	var ground: GroundGrid = terrain.get("ground_grid")
	if ground != null:
		ground.prime_wet(derive)


## The same-frame landing (TerraWaterLive.join): takes the held derive the brush started earlier in
## this frame and lands it before the draw, only if it is done; a derive still busy stays for the
## next frame's held send, as without the join (-2). `wait` waits for it instead (W2b's join, kept
## for the measuring job's A/B: it cost the held frame 3.4-5.3 ms of waiting, card perf-held-river).
## Returns the microseconds waited (-1: none in flight).
static func join(bridge: TerraBridge, wait := false) -> int:
	var session := bridge.session
	if session == null or not session.held_pending():
		return -1
	var t0 := Time.get_ticks_usec()
	var busy := bool(session._derive.call("is_busy"))
	if busy and not wait:
		return -2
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
