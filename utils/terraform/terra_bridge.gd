class_name TerraBridge
extends RefCounted
## The bridge from the terraforming core to the map document (docs/systems/terraform.md "The
## bridge"): whenever a TerraSession's derive lands, the derived
## ground H2 is written into MapDocument.heights at the document's samples (every second derive
## sample), so the game's own consumers (chunks, collision, skirt, shade field, scatter, tokens)
## build from the derive unchanged. On a map with a terrain section and a session, nothing
## else writes those heights (the bridge law, test_terra_bridge_law.gd).
##
## How. The session says where its derives changed H2 (take_changed(), derive samples); the
## bridge halves that rect to document samples, asks the derive for the tight rect whose bits
## differ (TerraDerive.doc_heights_diff: a strided compare in C++) and writes that rect row by
## row into the document's array in place, the per-sample cost of today's sculpt dab. The whole
## array is swapped (swap_heights) only before the terrain is built (a new map, the load), since
## AuthoredTerrain and the painter keep references to it. The written rect then goes to the
## authoring editor's height queue (HeightEditor.external_rect while a gesture holds, else
## queue_heights and work) or, without an editor, straight to the map's AuthoredTerrain (chunks
## and collision).
##
## When. A held frame calls held(edit): TerraSession.apply_held derives synchronously when
## nothing is in flight, then land(true) writes the heights only. Every other edit goes through
## TerraSession.apply (async); its `settled` lands with land(false), heights then water. Under
## the displaced grid a held frame of the authoring editor's stroke writes nothing into the
## document (_held_heights): the grid, the shade field, the brush and the
## snap read the derive, and land_held() writes the stroke's heights once, natively, at its end.
##
## Water. The derive's water records and falls become the document's
## bodies and pond mask (TerraWaterBridge.bodies; water_of), written only when their signature
## (TerraWaterBridge.signature) changes and never on a held frame, so a sculpt stroke that moves
## no water costs one hash at its release. The load swaps them in with the heights (swap_water,
## before the water is built); a landing hands the changed region to the authoring editor's
## WaterEditor.land_external (the wet dressing, the surface, wet rocks, the followers and the
## regrowth, as a carve lands; its record is last_water_record) or, without an editor, refreshes
## the map's dressing and AuthoredWater itself. A body list past a cap is refused (warned, the
## document's water left as it was), never truncated. The bodies are the document's record (the
## crossings, structures and the save read them); what draws and plays is the derive's WL
## itself: every land() hands the derive to the water view (TerraWaterView.follow, held frames
## too) and every settled one, and the load's swap_water,
## to the water to play on (TerraWaterBodies: collision and zones per tile, in both looks), so
## AuthoredWater builds no per-body collision on such a map.
##
## Never blocking (landed at once, a river release costs 81-108 ms of one
## frame). With an authoring editor the landing is spread: the written rect goes to the height
## queue within the frame budgets (HeightEditor.work(), drained by its step()), and the water
## conversion (TerraWaterBridge.bodies and region, about 30 ms at 320 ft) runs on a worker over a
## snapshot (_start_water), written and handed to land_external by step() once the task is done
## and the water editor computes nothing on its own worker (a sculpt release's wet dressing refresh,
## which the landing would otherwise wait for).
## TerraEditor lands a gesture's ground only after both (its _ground_busy), so everything lands in
## stage order; finish_water() lands a conversion at once (finish_work, the load), and a bridge
## freed meanwhile parks its task with TerraSession's reaper. Without an editor (play, tests of
## the bridge alone) the water is converted and landed at once.
##
## Plants in new water. The scatter keeps its plants out of the
## document's water, which the spread landing writes 0.5 to 1.5 s after the derive's water drew;
## so the landing that starts a conversion also hides the editor's scatter rows standing in the
## derive's water at once, under the stroke's held preview (ScatterHide over TerraWaterBodies'
## levels, _hide_wet; waiting for the water, a tree standing in the channel would cast a hard
## teal shadow on the carve for half a second), and step() shows the ones
## the regeneration kept once the conversion, the water editor's landing and the scatter's
## regeneration are all done (_show_hidden). `hide_wet` false turns the hiding off.
##
## The bed under new water (the ground draws its bed and shore from the document's wet dressing,
## which the water editor writes 0.3 to 0.5 s after the conversion; without the bed the first
## water would sit on uncut lawn). The conversion's worker also computes the dressing of
## the samples the landing moved, grown by the shore's reach, from the derived levels
## (WaterDressing.block: compute()'s bytes for the same water); its landing writes that into the
## document's dressing and the ground's texture before land_external (_draw_bed), so the carved bed
## and its shore draw from that frame and the water arrives over them, and the water editor's
## dressing later replaces it with the same bytes for the same water (its record keeps the dressing
## from before the bed: land_external's `prior`; the derive's WL and the bodies' levels differ a
## little along banks and at the ends). The painted water follows the landing only then (so no new
## water draws over ground without its bed), and the stroke's preview waits for it
## (water_waiting). On a session that runs the Painted stages (wet_derived()) the derive's wet
## stage is the dressing's one writer instead: the
## conversion skips the GDScript bed, the landing copies the derive's (land_wet, which marks the bed
## frame the same way) and the water editor's jobs leave the dressing alone.
##
## Live water (TerraWaterLive drives it; the "Live water" section at the end). A held landing of a
## live stroke (follow()) draws the carve, the water and the bed from the derive's tiles in the
## frame it lands, with no whole-map work: the ground's heights as for any held stroke
## (GroundGrid.upload), the water from the tiles whose WL changed (WaterGrid.upload,
## TerraDerive.tile_bytes kind 7, the derive's wl_rect) and the bed from the derive's own wet
## dressing WD (GroundGrid.upload_wet, kind 6, read by the painted ground in place of its whole-map
## texture). The painted water follows the landing too (land()'s held follow), and the grid draws
## in the painted water's own material, stepping aside wherever it has drawn. No water collision is
## built while the stroke is held, and no plant is hidden on the CPU: the plants standing in the
## water collapse in their own shaders from the grid's layers (WaterGrid,
## shaders/live_water_hide.gdshaderinc), and the stroke's wet rect is kept for the release (drop()).
## The painted ground's shore role takes the wet dressing's bed and shore from the same kind 6
## layers (painter_ground_body's zone_shore), so the sand lands with the bed, not at the release.
## The release (convert_start(), convert_land()): the derive's water converted to bodies on a
## worker (_convert over a snapshot), then written into the document (_apply_water). The
## pen-to-pixel log (events, while `log_events`): every landing that showed a carve, water or bed
## notes the frame of the pointer sample its derive was started from (live_flight) and its own
## frame; the painted water notes its installs.

## ScatterHide, by path: AuthoredScatter is on the start-up graph and holds it untyped.
const SCATTER_HIDE := "res://utils/scatter/scatter_hide.gd"
## The bridge's meta that holds the session stage of a pending undo or redo (settle()).
const HISTORY_META := &"history_stage"
## Maximum height-write log entries retained for TerraEditor's dirty-rect diffs before falling
## back to a whole-map diff.
const MAX_HEIGHT_LOG := 256

## Test seam: a headless test on a slow runner raises it, since its stepped frames can take longer
## than the cap on wall-clock time; the game keeps 3 s. How long the handover (hand_over) waits for
## the finished scatter's work to start before it gives the plants back anyway.
static var handover_cap_usec := 3000000

## The pointer frame of the held derive landing now (land()), read by the painted water's follow
## for its log; -1 outside a live landing.
static var landing_sample := -1
## The pairing log (the lockstep, TerraWaterView.join): every land() is numbered (`land_seq`), the
## ground shows the newest (`ground_seq`: every landing writes it in its frame) and the water view
## notes the landing its drawn field equals (`water_seq`). A frame whose two differ draws ground
## and water of different derives.
static var land_seq := 0
static var ground_seq := 0
static var water_seq := 0
## The pen-to-pixel log's switch (the measuring job) and its entries: {"ev": "carve" | "water" |
## "bed", "sample", "frame"}.
static var log_events := false
static var events: Array[Dictionary] = []
## The handover's wait (hand_over): true once the finished scatter's work (a regeneration or its
## shrinks) has been seen since the drop, and the drop's microseconds. The regeneration that takes
## the stroke's plants out starts a few frames AFTER the drop (measured: drop at R+0.07 s,
## nothing settling, the first shrinks at R+0.19 s), so a handover that only waited for "nothing
## running" would let the grass back for a second.
static var _handover_seen := false
static var _handover_usec := 0
## True from a press that found no settled derive (prepare) until a landing while the stroke is held
## makes its grid (_follow_tiles); every press sets it.
static var _attach_due := false

## Microseconds and samples of the last land(), by part (the held-stroke budget's timers): the
## native diff, the row writes, the queue, and the samples written.
var last_diff_usec := 0
var last_write_usec := 0
var last_queue_usec := 0
var last_samples := 0
## Landings that wrote heights (tests).
var landings := 0
## Landings that wrote water, and the microseconds of the last one's conversion and write.
var water_landings := 0
var last_water_usec := 0
## Why the last water conversion was refused (a cap), or "".
var last_water_error := ""
## The record of the last water landing (WaterEditor.land_external fills it as it finishes:
## "water_before", "water_after", the dressing, props, kept rocks, followers, "region",
## "landed"), for the gesture whose edit moved the water; {} before any.
var last_water_record: Dictionary = {}
## Landings that wrote paint bytes, and the microseconds of the last one's read and write.
var paint_landings := 0
var last_paint_usec := 0
## Microseconds of the last held frame's session edit (TerraSession.apply_held: the synchronous
## derive when the session was free).
var last_held_usec := 0
## Microseconds the last held() or finish_held() spent taking a pipelined held derive (its wait).
var last_take_usec := 0
## Microseconds of the last fed held frame's live heights and snap (_held_heights), and of the last
## stroke end's document write (land_held).
var last_follow_usec := 0
var last_land_usec := 0
## Hide the scatter rows standing in new water on its landing (the header; an A/B switch).
var hide_wet := true
## Rows the last _hide_wet() hid and its microseconds; true while hidden rows wait to be shown.
var last_hidden := 0
var last_hide_usec := 0
var hiding := false
## Microseconds the last landing's bed took on the conversion's worker (WaterDressing.block).
var last_bed_usec := 0
## Microseconds of the last land_wet() that moved the dressing (the derive's WD copied, uploaded).
var last_wet_usec := 0
## Engine.get_process_frames() of the last settled land() (a released stroke's derive has landed
## once this reaches the release's frame; TerraEditor.water_waiting).
var settled_frame := -1
## Engine.get_process_frames() and Time.get_ticks_msec() of the last _draw_bed() that drew a bed (a
## released stroke's preview gives way to it, WaterBrush.held_strength).
var bed_frame := -1
var bed_msec := 0
## Live water (TerraWaterLive, the "Live water" section): `live_hold` while a live stroke is held
## (its landings draw from the derive's tiles; the plants hidden stay hidden); `live_usec` the last
## held landing's costs; `live_flight` the frame of the pointer sample whose held derive is in
## flight (or last derived), for the pen-to-pixel log; `live_wet` the document samples the stroke's
## landings moved the water of (the release's plant hide, drop()).
var live_hold := false
var live_hid := false
var live_usec: Dictionary = {}
var live_flight := -1
var live_wet := Rect2i()

## Monotonic counter incremented on every write to MapDocument.heights, paired with _height_log
## entries of [seq, doc_rect] so TerraEditor._land() diffs only dirty samples.
var height_seq := 0

var session: TerraSession = null
var _editor: WeakRef = null
## TerraWaterBridge.signature of the water last written (or refused).
var _water_sig := PackedByteArray()
## The water conversion on its worker (_start_water), or {}: {"task", "result"}.
var _water_job: Dictionary = {}
## True when the last surfaces_only() rewrote MapDocument.surface_ids.
var _ids_moved := false
## The document rect held paint frames landed from the derive's planes (_land_held_paint), whose
## document bytes wait for the next surfaces_only(), and the terrain whose ground binding serves the
## planes meanwhile (GroundLayerBinding.held_surfaces).
var _held_paint := Rect2i()
var _held_terrain: WeakRef = null
## The water view drawn from this session's derive (TerraWaterView.follow), held weakly, or null.
var _water_view: WeakRef = null
## True when a settled landing's painted water waits for its bed (_land_job follows it).
var _follow_due := false
## True once land_wet() has synced MapDocument.water_dressing from native WD (the first call
## after set_painted() replaces any GDScript WaterDressing bytes left outside WD's non-zero rect).
var _wet_synced := false
var _height_log: Array[Array] = []
var _height_log_dropped := 0


## Attaches the bridge to `p_session` (session.bridge is set) and, when given, the authoring
## editor whose height queue takes the written rects (an AuthoringEditor; set_editor() later).
func attach(p_session: TerraSession, editor: AuthoringEditor = null) -> void:
	session = p_session
	session.bridge = self
	set_editor(editor)
	if not session.settled.is_connected(_on_settled):
		session.settled.connect(_on_settled)


## The authoring editor the written rects go to (an AuthoringEditor), or null for the terrain.
func set_editor(editor: AuthoringEditor) -> void:
	_editor = weakref(editor) if editor != null else null
	_tell_water_editor()


## Replaces the whole document height array with the settled derive's (TerraDerive.doc_heights)
## and forgets the changed rect. Only before the terrain is built (see the header). False while
## the session is not ready.
func swap_heights() -> bool:
	var derive := session.settled_derive() if session != null else null
	if derive == null:
		return false
	session.doc.heights = derive.doc_heights()
	session.doc.hole_mask = derive.doc_hole_bits()
	_note_heights(Rect2i(0, 0, session.doc.samples_x(), session.doc.samples_z()))
	session.take_changed()
	session.take_holes_changed()
	swap_surfaces(session.doc, derive)
	session.take_paint_changed()
	return true


## Records that document samples `rect` were written into MapDocument.heights.
func _note_heights(rect: Rect2i) -> void:
	if not rect.has_area():
		return
	height_seq += 1
	_height_log.append([height_seq, rect])
	if _height_log.size() > MAX_HEIGHT_LOG:
		var oldest: Array = _height_log.pop_front()
		_height_log_dropped = int(oldest[0])


## The union of document height rects written since `since_seq` (exclusive). Returns the whole
## document grid when `since_seq` is negative or predates pruned log entries.
func heights_rect_since(since_seq: int, doc: MapDocument) -> Rect2i:
	if since_seq < 0 or since_seq < _height_log_dropped:
		return Rect2i(0, 0, doc.samples_x(), doc.samples_z())
	var out := Rect2i()
	for entry: Array in _height_log:
		if int(entry[0]) > since_seq:
			out = MaskBrush.merge_rect(out, entry[1] as Rect2i)
	return out


## Drops height-write log entries up to and including `min_seq` once no landing needs them.
func prune_height_log(min_seq: int) -> void:
	while not _height_log.is_empty() and int(_height_log[0][0]) <= min_seq:
		var oldest: Array = _height_log.pop_front()
		_height_log_dropped = int(oldest[0])


## Replaces `doc`'s painted surfaces with `derive`'s paint planes at the document samples and its
## surface table: surface_ids is the terrain document's table,
## surface_weights the planes (empty while the table is). Only before the terrain is built.
static func swap_surfaces(doc: MapDocument, derive: TerraDeriveFace) -> void:
	var terra := doc.terra as TerraDoc
	if terra == null or terra.surfaces.is_empty():
		return
	doc.surface_ids = terra.surfaces.duplicate()
	doc.surface_weights = derive.doc_surfaces(Rect2i())


## Writes the settled derive's water into the document (bodies and pond mask, water_of) with no
## landing: the load, before AuthoredLoadPrep builds the water from it. False while the session
## is not ready or when the conversion is refused (a cap; the document's water is left).
func swap_water() -> bool:
	finish_water()
	_write_water()
	_follow_bodies()
	return session != null and session.is_ready() and last_water_error == ""


## A held frame of a gesture: the edit through TerraSession.apply_held and, when it derived at
## once, land(true). With `lag`, on a stroke fed from the derive (_fed_heights), the frame before's
## pipelined derive lands first once done (else this edit queues behind it) and this one starts on
## the derive's thread, landing on the next frame (TerraSession "Pipelined held frames").
## Without it a pipelined derive still in flight is waited for and taken
## first, and lands with this edit's (one landing: the session keeps the union of their rects).
## Returns the edit's id, or -1 when refused.
func held(edit: Dictionary, lag := false) -> int:
	var started := Time.get_ticks_usec()
	var took := session.take_held(not lag)
	last_take_usec = Time.get_ticks_usec() - started
	if took and lag:
		land(true)
	started = Time.get_ticks_usec()
	var was := session.held_pending()
	var id := session.apply_held(edit, lag and _fed_heights() != null)
	last_held_usec = Time.get_ticks_usec() - started
	if id >= 0 and (session.is_ready() or (not was and session.held_pending())):
		live_flight = Engine.get_process_frames()
	if id >= 0 and session.is_ready():
		land(true)
	return id


## Lands a pipelined held frame still in flight at once (waiting for its derive) and derives what
## queued behind it, so the session is ready on return (a stroke's end or cancel; held()). The
## stroke's wet dressing lands then too (land_wet: held frames leave it), so the plants its release
## regrows read the shore its ground has, whether its settled derive has landed yet or not.
## `ending` false lands only the frame (a test standing in for the next held frame's lag): the
## wet dressing waits for the stroke's end, as on held frames.
func finish_held(ending := true) -> void:
	var started := Time.get_ticks_usec()
	if session != null and session.take_held(true):
		last_take_usec = Time.get_ticks_usec() - started
		session.derive_told()
		land(true)
	if ending:
		land_wet()


## Writes what the landed derives changed into the document: the heights (heights_only) and,
## unless `is_held`, the water when its signature moved (water_of), then lands it: with an
## authoring editor the conversion runs on a worker and lands from step() (see the header).
## Returns the document rect of the heights written.
func land(is_held: bool) -> Rect2i:
	var t_land := Time.get_ticks_usec()
	if not is_held:
		settled_frame = Engine.get_process_frames()
	var fed := _fed_heights() if is_held else null
	var rect := heights_only() if fed == null else _held_heights(fed)
	if rect.has_area() and fed == null:
		_queue(rect, is_held)
	var editing := not is_held and _editor_now() != null
	var live := is_held and live_hold
	TerraBridge.landed(live_flight if live else -1)
	if not editing:
		_follow_water(is_held)
	if live:
		follow(rect)
		live_usec["land_start"] = t_land
	elif not is_held:
		settle()
	var wet := Rect2i()
	if not is_held:
		wet = _follow_bodies()
		# The derive's own dressing, before the water lands (so its bed draws from this frame).
		_derive_dressing()
	if not (is_held and _land_held_paint()):
		var painted := surfaces_only()
		if _ids_moved and session.painted_on():
			# A new surface table moves the Painted plan's inputs (the zone map's surfaces).
			session.set_painted()
		if painted.has_area() or _ids_moved:
			_land_paint(painted, is_held)
	if not is_held:
		if editing:
			_start_water(wet)
			if water_pending():
				# The painted water follows once the bed is drawn (_land_job), so no new water is
				# drawn over ground that does not show its bed yet.
				_follow_due = true
				# The plants standing in it go now, under the stroke's held preview (kept to
				# the bed's frame, a tree in the channel would cast a hard teal shadow on the carve).
				_hide_wet(wet)
			else:
				_follow_water(false)
		else:
			var water := _write_water()
			if not water.is_empty():
				_land_water(water)
	if live_usec.has("land_start"):
		live_usec["land"] = Time.get_ticks_usec() - int(live_usec["land_start"])
	return rect


## True while a water conversion runs on its worker (land(); step() or finish_water() lands it).
func water_pending() -> bool:
	return not _water_job.is_empty()


## One frame (TerraEditor.step): lands the water conversion once its worker has finished and the
## water editor's own worker has too (_water_computing). Never waits.
func step() -> void:
	_show_hidden()
	if _water_job.is_empty() or not WorkerThreadPool.is_task_completed(int(_water_job.task)):
		return
	if _water_computing():
		return
	_land_job()


## True while the authoring editor's water editor computes on its worker (WaterEditor.is_computing:
## a sculpt release's wet dressing refresh, about 390 ms at 320 ft), which a landing would wait for
## (_land_water finishes the water editor's work first); the conversion lands on the first frame
## after (landed at once, the first sculpt release that moved a forest map's
## water makes one frame of 174-389 ms, all of it that wait).
func _water_computing() -> bool:
	var editor := _editor_now()
	var water: WaterEditor = editor.water if editor != null else null
	return water != null and water.is_computing()


## Lands the water conversion in flight at once, waiting for its worker (TerraEditor.finish_work,
## the next stage's land(), the load).
func finish_water() -> void:
	if not _water_job.is_empty():
		_land_job()


## The heights half of land(): diffs the changed rect and writes the tight rect into
## MapDocument.heights in place. Returns the document rect written (empty when nothing differed or
## the session is not ready).
func heights_only() -> Rect2i:
	last_diff_usec = 0
	last_write_usec = 0
	last_queue_usec = 0
	last_samples = 0
	var derive := session.settled_derive() if session != null else null
	if derive == null:
		return Rect2i()
	var changed := session.take_changed()
	var holes_changed := session.take_holes_changed()
	# The displaced grid (GroundGrid) takes the derive's tiles that changed, heights and rule
	# fields, before (and whether or not) the document's heights are written.
	var terrain := _terrain()
	var grid := terrain.ground_grid if terrain != null else null
	var fields := session.take_fields_changed()
	var shade := session.take_shade_changed()
	session.take_zone_changed()
	if grid != null:
		grid.upload(session.take_grid_changed(), fields, derive)  # Own timers: last_upload_usec.
		grid.shade(shade, derive)
	var doc := session.doc
	var hole_doc_rect := Rect2i()
	if holes_changed.has_area():
		doc.hole_mask = derive.doc_hole_bits()
		hole_doc_rect = TerraBridge.doc_rect(holes_changed)
	if not changed.has_area():
		return hole_doc_rect
	if doc.heights.size() != doc.sample_count():
		push_warning("TerraBridge: the document's heights are not its grid's")
		return hole_doc_rect
	# The tight rect whose bits differ, written in place natively (TerraDerive.write_doc; packed
	# arrays are shared by reference, so the document's own array and every holder of it).
	var started := Time.get_ticks_usec()
	var rect: Rect2i = derive.write_doc("H2", TerraBridge.doc_rect(changed), doc.heights)
	last_write_usec = Time.get_ticks_usec() - started
	if not rect.has_area():
		return hole_doc_rect
	last_samples = rect.get_area()
	landings += 1
	_note_heights(rect)
	return rect.merge(hole_doc_rect) if hole_doc_rect.has_area() else rect


## A held frame's heights when the authoring editor's external stroke is fed from the derive:
## nothing is written into MapDocument.heights and nothing is queued. The
## displaced grid takes the changed tiles, the shade field the changed texels (GroundGrid.shade),
## `heights` the stroke's live heights and its snap (HeightEditor.external_derived) and the skirt
## an edge edit's vertices (TerrainSkirt.follow_derive); the
## document is written once, at the stroke's end (land_held). Returns the document rect of the live
## heights written (last_follow_usec times that part).
func _held_heights(heights: HeightEditor) -> Rect2i:
	last_diff_usec = 0
	last_write_usec = 0
	last_queue_usec = 0
	last_samples = 0
	var derive := session.settled_derive()
	var changed := session.take_changed()
	var terrain := _terrain()
	var grid := terrain.ground_grid
	grid.upload(session.take_grid_changed(), session.take_fields_changed(), derive)
	grid.shade(session.take_shade_changed(), derive)
	session.take_zone_changed()
	var started := Time.get_ticks_usec()
	var rect := Rect2i()
	if changed.has_area():
		rect = heights.external_derived(TerraBridge.doc_rect(changed), derive, land_held)
		# An edit on the map's edge: the skirt follows from the derive's own (the
		# chunks' path refreshes it from the document every frame).
		TerrainSkirt.follow_derive(terrain, rect, derive)
	last_follow_usec = Time.get_ticks_usec() - started
	return rect


## The end of a fed held stroke (HeightEditor.end_external): the derive's heights over document
## rect `rect` written into MapDocument.heights in place, once, for the readers that follow (the
## collision, the followers, scatter, save); the rule fields the held frames deferred derive now and
## go to the grid. False, and nothing written, while the session is busy (the stroke's live heights
## are copied instead).
func land_held(rect: Rect2i) -> bool:
	var derive := session.settled_derive() if session != null else null
	if derive == null:
		return false
	var started := Time.get_ticks_usec()
	var written: Rect2i = derive.write_doc("H2", rect, session.doc.heights)
	last_land_usec = Time.get_ticks_usec() - started
	if written.has_area():
		landings += 1
		_note_heights(written)
	if session.catch_up():
		var terrain := _terrain()
		if terrain != null and terrain.ground_grid != null:
			terrain.ground_grid.upload(Rect2i(), session.take_fields_changed(), derive)
	# The stroke's dressing (the wet stage runs on held frames too), before its plants regrow.
	land_wet()
	return true


## Copies the derive's wet dressing (WD, its wet stage) into
## MapDocument.water_dressing and the ground's texture (AuthoredTerrain.refresh_water_dressing)
## where it moved since the last call. While wet_derived() the derive is the dressing's one writer:
## WaterDressing.refresh is not run on such a map (the water editor's jobs keep the document's,
## WaterEditor.derived_dressing), so the shore is the ground table's rows wherever the water came
## from. The document's field stays empty while nothing is wet or near water, as WaterDressing's.
## A settled landing and a stroke's end (finish_held, land_held) call it, not held frames (the
## GDScript dressing waited for the release too), and the load once the Painted stages are on.
## Returns the document rect that moved (last_wet_usec times it).
func land_wet() -> Rect2i:
	var rect := session.take_wet_changed() if session != null else Rect2i()
	var derive := session.settled_derive() if session != null else null
	if not wet_derived():
		return Rect2i()
	_tell_water_editor()
	if not rect.has_area() or derive == null:
		return Rect2i()
	var started := Time.get_ticks_usec()
	var doc := session.doc
	var size := doc.samples_x() * doc.samples_z() * WaterDressing.CHANNELS
	var block: PackedByteArray = derive.painted_bytes("WD", rect)
	var dry := block.count(0) == block.size()
	var terrain := _terrain()
	if not _wet_synced or doc.water_dressing.size() != size:
		if dry and doc.water_dressing.size() != size:
			_wet_synced = true
			return Rect2i()
		var whole: PackedByteArray = derive.painted_bytes("WD", Rect2i())
		if dry and whole.count(0) == whole.size():
			whole = PackedByteArray()
		doc.water_dressing = whole
		_wet_synced = true
		if terrain != null:
			terrain.refresh_water_dressing()
	else:
		var written: Rect2i = derive.write_doc("WD", rect, doc.water_dressing)
		if not written.has_area():
			last_wet_usec = Time.get_ticks_usec() - started
			return Rect2i()
		if dry and doc.water_dressing.count(0) == size:
			doc.water_dressing = PackedByteArray()
			if terrain != null:
				terrain.refresh_water_dressing()
		elif terrain != null:
			terrain.refresh_water_dressing(written)
	if not dry:
		# The bed under new water draws from this frame (a released stroke's preview gives way).
		bed_frame = Engine.get_process_frames()
		bed_msec = Time.get_ticks_msec()
	last_wet_usec = Time.get_ticks_usec() - started
	return rect


## The authoring editor's HeightEditor when a held frame is fed from the derive: an external
## stroke is in progress on a ground the displaced grid draws, with the Painted stages on; else null
## (the document is written every frame: no editor, chunks, or no stroke).
func _fed_heights() -> HeightEditor:
	var editor := _editor_now()
	var terrain := _terrain()
	if editor == null or terrain == null or terrain.ground_grid == null or not session.painted_on():
		return null
	var heights: HeightEditor = editor.heights
	return heights if heights != null and heights.is_external() else null


## The paint half of land(): the surface table into
## MapDocument.surface_ids when it moved, then the paint planes over the document rect the landed
## derives changed (TerraSession.take_paint_changed, halved), written row by row in place
## (SurfaceStroke.write_block skips the rows already equal), held frames' rects that landed from the
## derive's planes (_held_paint) included. Returns the document rect whose bytes changed (empty when
## none); _ids_moved says whether the table did.
func surfaces_only() -> Rect2i:
	_ids_moved = false
	var derive := session.settled_derive() if session != null else null
	if derive == null or session.terra == null:
		return Rect2i()
	var doc := session.doc
	var table := session.terra.surfaces
	if doc.surface_ids != table:
		doc.surface_ids = table.duplicate()
		_ids_moved = true
	var changed := MaskBrush.merge_rect(
		TerraBridge.doc_rect(session.take_paint_changed()), _held_paint
	)
	_held_paint = Rect2i()
	_end_held_surfaces()
	if table.is_empty() and doc.surface_weights.is_empty():
		return Rect2i()
	if doc.surface_weights.size() != doc.sample_count() * MapDocument.SURFACE_BYTES:
		# The first paint of the map: the whole planes (a new array, as SurfaceStroke.begin does).
		# Only the changed rect is handed on: every other sample is unpainted. Handing on
		# the whole grid would redo the broad tint over every sample, 60-90 ms of GDScript at 320 ft
		# (the held paint's 72-99 ms frames).
		doc.surface_weights = derive.doc_surfaces(Rect2i())
		return changed
	if not changed.has_area():
		return Rect2i()
	var started := Time.get_ticks_usec()
	var bytes: PackedByteArray = derive.doc_surfaces(changed)
	var before := SurfaceStroke.read_block(doc, doc.surface_weights, changed)
	if bytes == before:
		return Rect2i()
	SurfaceStroke.write_block(doc, doc.surface_weights, changed, bytes)
	last_paint_usec = Time.get_ticks_usec() - started
	paint_landings += 1
	return changed


## The document's water as `derive` solves it on `doc`'s grid (TerraWaterBridge.bodies):
## {"bodies", "pond_mask"}, or {"error"} past a cap.
static func water_of(derive: TerraDeriveFace, doc: MapDocument) -> Dictionary:
	return TerraWaterBridge.bodies(derive.water_records(), derive.falls(), doc)


## The document samples (a, b) whose derive samples (2a, 2b) lie in `derive_rect`.
static func doc_rect(derive_rect: Rect2i) -> Rect2i:
	if not derive_rect.has_area():
		return Rect2i()
	var a0 := (derive_rect.position.x + 1) >> 1
	var b0 := (derive_rect.position.y + 1) >> 1
	var a1 := ((derive_rect.end.x - 1) >> 1) + 1
	var b1 := ((derive_rect.end.y - 1) >> 1) + 1
	return Rect2i(a0, b0, maxi(a1 - a0, 0), maxi(b1 - b0, 0))


## The water view that follows this session's derive (a TerraWaterView, which sets itself on attach;
## null to let go): every land(), settled or held, hands it the derive (_follow_water).
func set_water_view(view: TerraWaterView) -> void:
	_water_view = weakref(view) if view != null else null


## The water view set_water_view() holds, or null.
func water_view() -> TerraWaterView:
	return _water_view.get_ref() as TerraWaterView if _water_view != null else null


## Hands the landed derive to the water view (TerraWaterView.follow: what moved is redone on a
## worker; a held frame's derive too, so the water follows a held stroke). `is_held`: only a
## settled landing's new water arrives; `at_once`: an undo's or redo's.
func _follow_water(is_held: bool, at_once := false) -> void:
	var view := water_view()
	var derive := session.settled_derive() if session != null else null
	if view != null and derive != null:
		var dirty := session.take_water_view_changed()
		var h2 := TerraBridge.doc_rect(dirty["h2"])
		var wl := TerraBridge.doc_rect(dirty["wl"])
		view.follow(derive, is_held, at_once, h2, wl)


## Hands the settled derive to the water to play on (TerraWaterBodies under the session's map root,
## made there on the first landing): what moved in H2 or WL is cut on a
## worker and lands over the next frames. Nothing for a session outside a 3D map root (tests of the
## session alone). Returns the document samples whose H2 or WL moved.
func _follow_bodies() -> Rect2i:
	var derive := session.settled_derive() if session != null else null
	if derive == null or not is_instance_valid(session):
		return Rect2i()
	var root := session.get_parent() as Node3D
	if root == null:
		return Rect2i()
	var moved := session.take_bodies_changed()
	return TerraWaterBodies.of(root).follow(
		derive, session.doc, TerraBridge.doc_rect(moved.h2), TerraBridge.doc_rect(moved.wl)
	)


## Hides the editor's scatter rows standing in the derive's water within `rect` (document samples
## whose H2 or WL this landing moved; ScatterHide.hide_wet over TerraWaterBodies' levels) on this
## frame, until _show_hidden().
func _hide_wet(rect: Rect2i, levels: Dictionary = {}) -> void:
	var scatter := _scatter()
	var root := session.get_parent() as Node3D
	if not hide_wet or scatter == null or root == null or not rect.has_area():
		return
	var started := Time.get_ticks_usec()
	if scatter.hidden == null:
		scatter.hidden = (load(SCATTER_HIDE) as GDScript).new()
	# `levels`: a live stroke's rule (drop()), else the water to play on's.
	var wet := levels.duplicate() if not levels.is_empty() else TerraWaterBodies.of(root).levels()
	wet["rect"] = rect
	wet["world"] = MaskBrush.sample_rect_to_world(session.doc, rect)
	last_hidden = scatter.hidden.hide_wet(scatter, wet)
	last_hide_usec = Time.get_ticks_usec() - started
	hiding = hiding or not scatter.hidden.is_empty()


## True while a landing's new water is not drawn yet: its bed not drawn (the conversion in flight,
## _land_job) or the water view's first new sample not yet shown (TerraWaterView.waiting), or
## without painted water while the water editor lands it. A released stroke's preview stays until
## then (WaterBrush.landing).
func water_waiting() -> bool:
	var view := water_view()
	if view != null:
		return water_pending() or view.waiting()
	var editor := _editor_now()
	var water: WaterEditor = editor.water if editor != null else null
	return water != null and water.is_working()


## Writes a landing's bed (`bed`: {"rect", "bytes": WaterDressing.block, "wet"}, the conversion's)
## into the document's wet dressing and the ground's texture (AuthoredTerrain
## .refresh_water_dressing), so the carved bed and its shore draw from this frame, under water that
## is still on its way; the water editor's dressing replaces it with the same bytes when it lands.
## Nothing when the block is empty, or holds no wet sample on a map without a dressing.
func _draw_bed(bed: Dictionary) -> void:
	var block: PackedByteArray = bed.get("bytes", PackedByteArray())
	var rect: Rect2i = bed.get("rect", Rect2i())
	var doc := session.doc if session != null else null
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
	var terrain := _terrain()
	if terrain != null:
		terrain.refresh_water_dressing()
	bed_frame = Engine.get_process_frames()
	bed_msec = Time.get_ticks_msec()


## Shows the rows _hide_wet() hid once nothing that decides them is under way (the conversion, the
## water editor's landing, the scatter's regeneration) and never in a hide's frame (hid_now). The
## rows the regeneration kept are drawn again; it took out the rest.
func _show_hidden() -> void:
	if not hiding or water_pending() or live_hold or ScatterHide.hid_now(_scatter()):
		return
	var editor := _editor_now()
	var water: WaterEditor = editor.water if editor != null else null
	var scatter := _scatter()
	if (water != null and water.is_working()) or (scatter != null and scatter.is_regenerating()):
		return
	hiding = false
	if scatter != null and scatter.hidden != null:
		# A live stroke's: the rows standing in its new water are dropped, never shown again.
		if live_hid:
			scatter.hidden.drop_all(scatter)
		else:
			scatter.hidden.show_all(scatter)
	live_hid = false


## The authoring editor's scatter, or null.
func _scatter() -> AuthoredScatter:
	var editor := _editor_now()
	# A Variant: the editor's scatter may be a freed node, which a typed local would refuse.
	var scatter: Variant = editor.scatter if editor != null else null
	return scatter as AuthoredScatter if is_instance_valid(scatter) else null


## True when this session's derive writes the wet dressing (land_wet): its Painted stages run.
func wet_derived() -> bool:
	return session != null and is_instance_valid(session) and session.painted_on()


## A settled landing's wet dressing: the derive's (land_wet) while wet_derived().
func _derive_dressing() -> void:
	_tell_water_editor()
	if wet_derived():
		land_wet()


## Tells the authoring editor's water editor whether its jobs leave the document's dressing to the
## derive (WaterEditor.derived_dressing = wet_derived()): on the editor's attach, every settled
## landing and every land_wet.
func _tell_water_editor() -> void:
	var editor := _editor_now()
	var water: WaterEditor = editor.water if editor != null else null
	if water != null:
		water.derived_dressing = wet_derived()


func _on_settled() -> void:
	land(false)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and not _water_job.is_empty():
		# Abandoned (the map closed): the session's reaper lets the task go once it completes.
		TerraSession.park_task(int(_water_job.task))


func _editor_now() -> AuthoringEditor:
	return _editor.get_ref() as AuthoringEditor if _editor != null else null


## The settled derive's water records and falls, with their signature, when it moved since the
## water last written ({} when unchanged or not ready); the signature is taken as written.
func _moved_water() -> Dictionary:
	var derive := session.settled_derive() if session != null else null
	if derive == null:
		return {}
	var doc := session.doc
	var records: Dictionary = derive.water_records()
	var falls: PackedFloat32Array = derive.falls()
	var sig := TerraWaterBridge.signature(records, falls, doc.terra as TerraDoc)
	if sig == _water_sig:
		return {}
	_water_sig = sig
	return {"records": records, "falls": falls}


## Converts and writes the settled derive's water when its signature moved, on this thread:
## {"region": the document samples the water changed over, "before": the water model before
## (WaterEdit.model_of)} or {} when nothing was written (unchanged, refused or not ready).
func _write_water() -> Dictionary:
	var started := Time.get_ticks_usec()
	var moved := _moved_water()
	if moved.is_empty():
		return {}
	var result := {}
	TerraBridge._convert(moved.records, moved.falls, session.doc, result)
	return _apply_water(result, Time.get_ticks_usec() - started)


## land()'s water with an authoring editor: the conversion of _write_water() on a worker over a
## snapshot (WaterMeshBuilder.snapshot, the terrain section copied), landed by step(). A conversion
## still in flight lands first, so the water lands in stage order (TerraEditor holds the next stage
## while one is pending, so this rarely waits). The same task computes the bed under the water over
## `wet` (the document samples whose H2 or WL moved; WaterDressing.block over them grown by the
## shore's reach, from TerraWaterBodies' derived levels), which _land_job draws.
func _start_water(wet := Rect2i()) -> void:
	finish_water()
	var moved := _moved_water()
	if moved.is_empty():
		return
	var doc := session.doc
	var snap := WaterMeshBuilder.snapshot(doc)
	snap.terra = (doc.terra as TerraDoc).duplicate() if doc.terra is TerraDoc else null
	var result := {}
	var bed := {}
	var root := session.get_parent() as Node3D
	# With the Painted stages the derive's dressing drew the bed already (land_wet).
	if wet.has_area() and root != null and not wet_derived():
		var levels := TerraWaterBodies.of(root).levels()
		var inner := wet.grow(WaterDressing._pad(doc.sample_step()))
		# The dressing's noise reads the seed, which the snapshot does not copy.
		snap.map_seed = doc.map_seed
		# Copies: the next landing writes the derived arrays in place while the worker reads.
		bed = {
			"doc": snap,
			"h": (levels["h"] as PackedFloat32Array).duplicate(),
			"wl": (levels["wl"] as PackedFloat32Array).duplicate(),
			"rect": inner.intersection(Rect2i(0, 0, doc.samples_x(), doc.samples_z())),
		}
	var run := TerraBridge._convert.bind(moved.records, moved.falls, snap, result, bed)
	_water_job = {
		"task": WorkerThreadPool.add_task(run, false, "TerraBridge water"), "result": result
	}


## The conversion (pure, any thread): TerraWaterBridge.bodies of `records` and `falls` on `doc`'s
## grid and section and the region/sub-rects it changes against `doc`'s water (ignoring pure
## pond-ID renumbering), into `out` ({"bodies", "pond_mask", "region", "rects", "usec"} or
## {"error", "usec"}); with `bed` ({"doc", "h", "wl", "rect"}) also out["bed"]: {"rect", "bytes":
## WaterDressing.block over it, "wet": a sample of it is wet}.
static func _convert(
	records: Dictionary, falls: PackedFloat32Array, doc: MapDocument, out: Dictionary, bed := {}
) -> void:
	var started := Time.get_ticks_usec()
	var water := TerraWaterBridge.bodies(records, falls, doc)
	if not water.has("error"):
		var diff := WaterMeshBuilder.changed_water_region(
			doc, doc.water_bodies, doc.pond_mask, water["bodies"], water["pond_mask"]
		)
		water["region"] = diff["region"]
		water["rects"] = diff["rects"]
	out.merge(water)
	out["usec"] = Time.get_ticks_usec() - started
	if bed.is_empty():
		return
	var t1 := Time.get_ticks_usec()
	var rect: Rect2i = bed["rect"]
	var bytes := WaterDressing.block(bed["doc"], bed["h"], bed["wl"], rect)
	var any_wet := false
	for i in range(WaterDressing.CHANNELS - 1, bytes.size(), WaterDressing.CHANNELS):
		if bytes[i] == 255:
			any_wet = true
			break
	out["bed"] = {"rect": rect, "bytes": bytes, "wet": any_wet}
	out["bed_usec"] = Time.get_ticks_usec() - t1


## Waits for the worker's conversion (done by now from step()), writes it and lands it with its
## bed; the painted water follows the landing that waited for it (_follow_due).
func _land_job() -> void:
	var job := _water_job
	_water_job = {}
	WorkerThreadPool.wait_for_task_completion(int(job.task))
	if session == null or not is_instance_valid(session):
		return
	var result: Dictionary = job.result
	last_bed_usec = int(result.get("bed_usec", 0))
	var water := _apply_water(result, int(result.get("usec", 0)))
	if not water.is_empty():
		water["bed"] = result.get("bed", {})
		_land_water(water)
	if _follow_due:
		_follow_due = false
		_follow_water(false)


## Writes a conversion `result` (_convert) into the document; `usec` its cost so far. The
## _write_water() return.
func _apply_water(result: Dictionary, usec: int) -> Dictionary:
	if result.has("error"):
		last_water_error = String(result["error"])
		push_warning("TerraBridge: the derived water is refused: %s" % last_water_error)
		return {}
	var started := Time.get_ticks_usec()
	last_water_error = ""
	var doc := session.doc
	var bodies: Array[WaterBody] = result["bodies"]
	var mask: PackedByteArray = result["pond_mask"]
	var before := WaterEdit.model_of(doc)
	doc.water_bodies = bodies
	doc.pond_mask = mask
	water_landings += 1
	last_water_usec = usec + Time.get_ticks_usec() - started
	return {"region": result["region"], "rects": result.get("rects", []), "before": before}


## Lands water _write_water() wrote: the authoring editor's WaterEditor.land_external (its
## record is last_water_record), else the map's dressing, ground layers and AuthoredWater.
func _land_water(water: Dictionary) -> void:
	var editor := _editor_now()
	var region: Rect2i = water["region"]
	var rects: Array[Rect2i] = []
	rects.assign(water.get("rects", []))
	if editor != null:
		var water_editor: WaterEditor = editor.water
		# An earlier landing's dressing lands first (as land_external would), so it does not write
		# over this one's bed; the edit's record keeps the dressing from before the bed.
		water_editor.finish_work()
		last_water_record = {"water_before": water["before"]}
		var prior := session.doc.water_dressing
		_draw_bed(water.get("bed", {}))
		water_editor.land_external(region, last_water_record, prior, rects)
		return
	if session == null or not is_instance_valid(session) or session.get_parent() == null:
		return
	var doc := session.doc
	if not wet_derived():
		doc.water_dressing = WaterDressing.refresh(doc)
		var terrain := _terrain()
		if terrain != null:
			terrain.refresh_water_dressing()
	var root := session.get_parent() as Node3D
	if root != null and (not doc.water_bodies.is_empty() or root.has_node(AuthoredWater.NODE_NAME)):
		WaterEditor.refresh_authored_water(root, doc)


## Hands the written rect on: the authoring editor's queue (an external stroke's frame while one
## is held), else the map's AuthoredTerrain directly (chunks now, collision at the release).
func _queue(rect: Rect2i, is_held: bool) -> void:
	var started := Time.get_ticks_usec()
	var editor := _editor_now()
	if editor != null:
		var heights: HeightEditor = editor.heights
		if heights.is_external():
			heights.external_rect(rect)
		else:
			heights.queue_heights(rect)
			# Within the frame budgets; HeightEditor.step() drains the rest, and TerraEditor lands
			# the gesture's ground only once it has (landed at once it is
			# 40-59 ms of one frame).
			heights.work()
	else:
		var terrain := _terrain()
		if terrain != null:
			terrain.queue_heights(rect)
			terrain.mark_collision(rect)
			terrain.process_heights(-1)
			if not is_held:
				terrain.flush_collision()
				terrain.settle_heights()
	last_queue_usec = Time.get_ticks_usec() - started


## Hands a paint landing on: the authoring editor's Paint tool (TerraPaint.land: the ground's weight
## maps, and the scatter once released), else the map's AuthoredTerrain's weight maps.
func _land_paint(rect: Rect2i, is_held: bool) -> void:
	var editor := _editor_now()
	var terra: TerraEditor = editor.terra if editor != null else null
	if terra != null and terra.paint != null:
		terra.paint.land(rect, is_held)
		return
	var terrain := _terrain()
	if terrain != null:
		terrain.update_ground_region(rect.grow(1) if rect.has_area() else Rect2i())


## A held frame's paint from the derive's own planes: the rect the
## frame's derive changed is read from TerraDerive.doc_surfaces and handed to the Paint tool
## (TerraPaint.land_held: the ground's paint maps, broad tint and zone maps by region), with no
## document write; it waits in _held_paint for the next settled write (surfaces_only), and the
## ground binding's held_surfaces serves the planes meanwhile. False when this frame writes the
## document: no editor Paint tool or terrain, a surface table the document does not have
## yet, a map painted nowhere yet, or a ground that cannot take the block.
func _land_held_paint() -> bool:
	var derive := session.settled_derive() if session != null else null
	var editor := _editor_now()
	var terra: TerraEditor = editor.terra if editor != null else null
	var paint: TerraPaint = terra.paint if terra != null else null
	var terrain: AuthoredTerrain = editor.terrain if editor != null else null
	if derive == null or paint == null or session.terra == null or not is_instance_valid(terrain):
		return false
	var doc := session.doc
	if doc.surface_ids != session.terra.surfaces or not doc.has_surface_entries():
		return false
	var changed := TerraBridge.doc_rect(session.take_paint_changed())
	if not changed.has_area():
		return true
	var started := Time.get_ticks_usec()
	var block: PackedByteArray = derive.doc_surfaces(changed)
	last_paint_usec = Time.get_ticks_usec() - started
	_held_paint = MaskBrush.merge_rect(_held_paint, changed)
	terrain.held_surfaces = _held_block
	_held_terrain = weakref(terrain)
	if not paint.land_held(changed, block):
		return false
	paint_landings += 1
	return true


## The end of a held Paint stroke (TerraPaint.end_stroke), now when the session is free (while a
## derive runs, its landing writes it): the held frames' rect (_held_paint) into the document
## (surfaces_only). The painted zone maps hold those planes already, so only the document's
## readers hear of it (AuthoredTerrain.held_surfaces_written: the path slots); a
## re-landing (_land_paint) would redo the zone maps over the stroke's whole rect, 9
## to 14 ms of the release frame. A frame the held path did not land (its
## derive came late) lands that way first; when it cannot, or the surface table moved, the whole
## rect lands as a settled landing does.
func land_held_paint() -> void:
	if not _held_paint.has_area() or session == null or not session.is_ready():
		return
	var shown := _land_held_paint()
	var terrain: AuthoredTerrain = _held_terrain.get_ref() if _held_terrain != null else null
	var held := _held_paint
	var painted := surfaces_only()
	if shown and not _ids_moved and is_instance_valid(terrain) and held.encloses(painted):
		if painted.has_area():
			terrain.held_surfaces_written.emit()
		return
	if _ids_moved and session.painted_on():
		# A new surface table moves the Painted plan's inputs (the zone map's surfaces).
		session.set_painted()
	if painted.has_area() or _ids_moved:
		_land_paint(painted, false)


## The planes of document rect `rect` as the settled derive has them (an empty rect: the whole
## map), or empty while a derive runs: AuthoredTerrain.held_surfaces during a held stroke.
func _held_block(rect: Rect2i) -> PackedByteArray:
	if session == null or not is_instance_valid(session):
		return PackedByteArray()
	var derive := session.settled_derive()
	return derive.doc_surfaces(rect) if derive != null else PackedByteArray()


## The settled write has the held frames' planes: the terrain's followers read the document again.
func _end_held_surfaces() -> void:
	var terrain: AuthoredTerrain = _held_terrain.get_ref() if _held_terrain != null else null
	_held_terrain = null
	if is_instance_valid(terrain):
		terrain.held_surfaces = Callable()


func _terrain() -> AuthoredTerrain:
	if session == null or not is_instance_valid(session) or session.get_parent() == null:
		return null
	return session.get_parent().get_node_or_null(^"AuthoredTerrain") as AuthoredTerrain


# Live water: a live stroke's landings drawn from the derive's tiles (the header's "Live water").


## A landing (land(), its heights written): numbered for the pairing log, and `sample` (the pointer
## frame of a live held landing, else -1) for the painted water's follow.
static func landed(sample: int) -> void:
	landing_sample = sample
	land_seq += 1
	ground_seq = land_seq


## Whether the painted water draws an older landing than the ground does (the pairing log): the
## live WaterGrid under the painted look draws only then (WaterGrid's header).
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
func prepare() -> void:
	if session == null:
		return
	var derive := session.settled_derive()
	var terrain := _terrain()
	_attach_due = derive == null or terrain == null
	if _attach_due:
		return
	if not derive.has_intermediates():
		derive.restore_intermediates()
	var t0 := Time.get_ticks_usec()
	# What landed since the last landing was followed (held frames of another tool) goes into the
	# kept layers first, so the attach finds them up to date.
	var live := session.take_live_water()
	WaterGrid.follow_shared(live.wl, derive)
	var ground := terrain.ground_grid
	if ground != null and ground.has_wet():
		ground.upload_wet(live.wd, derive)
	_attach(derive, terrain)
	live_wet = Rect2i()
	live_usec = {"prepare": Time.get_ticks_usec() - t0}


## A held landing of a live stroke (see the header); `heights` the document rect its carve moved.
## Costs into live_usec.
func follow(heights: Rect2i) -> void:
	var sample := live_flight
	if heights.has_area():
		note("carve", sample)
	_follow_tiles(sample, true)


## A settled landing: the water grid (while it stands) and the ground's wet layers follow it too.
## The landing of an undo or a redo (the stage TerraEditor noted in the bridge's HISTORY_META) hands
## its derive to the water view now, at once (TerraWaterView.follow at_once): its water draws in the
## frame its carve does, with no arrival. The bridge's own follow waits for the water's conversion
## (the bed) and then replays the fill from upstream (about 0.5 s of bare channel, then 0.6 s of
## filling, for a redo followed only that way); that later follow finds nothing moved.
func settle() -> void:
	_follow_tiles(-1, false)
	var stage := int(get_meta(HISTORY_META, -1))
	if stage >= 0 and session != null and session.settled_stage() >= stage:
		remove_meta(HISTORY_META)
		_follow_water(false, true)


## True while the water editor lands the release's water or the scatter regenerates (its pending
## requests included): TerraWaterLive keeps the water grid until both are done.
func settling() -> bool:
	var editor := _editor_now()
	var water: WaterEditor = editor.water if editor != null else null
	var scatter := _scatter()
	return (water != null and water.is_working()) or (scatter != null and scatter.is_regenerating())


## The water grid goes (a release once the painted water has drawn it all, TerraWaterLive
## ._drop_step). The plants its layers collapsed in their shaders are collapsed on the CPU in the
## same frame (_hide_wet by the grid's own rule, WaterGrid.deep_at, over the stroke's `live_wet`);
## the scatter's regeneration has usually taken them out by then (it keeps plants out of the water
## written at the release); the few it kept are dropped once it is done (_show_hidden). With
## `keep_plants` (a released stroke, not a canceled one) the grid's drawing goes but the plants'
## give-way stays on its layers (WaterGrid.hand_plants) until the finished scatter has taken over
## (hand_over), so what the give-way hid on the bank and the sand ring does not come back between
## the drop and the end of the regeneration's shrinks.
func drop(keep_plants := false) -> void:
	var terrain := _terrain()
	if terrain == null:
		return
	var grid := WaterGrid.of(terrain)
	if grid == null:
		return
	if live_wet.has_area():
		_hide_wet(live_wet, {"deep": grid.deep_at})
		live_hid = last_hidden > 0 or live_hid
		live_usec["drop_hidden"] = last_hidden
		live_wet = Rect2i()
	if keep_plants and WaterGrid.plants_on:
		grid.hand_plants()
		_handover_seen = false
		_handover_usec = Time.get_ticks_usec()
	grid.queue_free()


## The handover (TerraWaterLive's frame, only while WaterGrid.handed()): the plants' give-way goes
## off once the finished scatter's regeneration over the stroke has replaced its rows: the shrinks
## it starts for the plants it takes out (ScatterShrink.running) have been seen since the drop and
## are over, and no landing or regeneration is under way (settling). The old rows stand at full
## size in those shrink nodes until they end (measured: drop at R+0.06 s, a few frames with
## nothing running, the regeneration's shrinks from R+0.16 s to about R+1.2 s), so a handover
## that took any regeneration for the takeover would release in that gap and let the grass back
## over the water for a second. If no shrink starts within
## handover_cap_usec (a stroke through no plants), the give-way goes then, and says so.
func hand_over() -> void:
	if not WaterGrid.handed() or live_hold or water_pending():
		return
	if ScatterShrink.running > 0:
		_handover_seen = true
		return
	if settling():
		return
	if not _handover_seen:
		if Time.get_ticks_usec() - _handover_usec < handover_cap_usec:
			return
		print("TerraBridge.hand_over: no shrinks since the drop; the give-way goes at the cap")
	_handover_seen = false
	WaterGrid.release_plants(WaterGrid.RELEASE_FADE_S)  # unfolds over the fade, not in one frame


## The painted trees the landing's water reached start their eased give-way, in this frame after the
## grid took the landing (PaintedTreesView.water_reached over the derive samples `wl`, the whole
## grid when empty); nothing under Classic, where no view draws the scatter's trees.
func _trees_reached(water: WaterGrid, wl: Rect2i) -> void:
	var scatter := _scatter()
	if water == null or scatter == null:
		return
	var trees := PaintedTreesView.of(scatter)
	if trees != null:
		trees.water_reached(water, water.world_rect(wl))


## The landing (see the header); `held` also grows the stroke's wet rect (`live_wet`).
func _follow_tiles(sample: int, held: bool) -> void:
	var derive := session.settled_derive() if session != null else null
	var terrain := _terrain()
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
	var fresh := _attach_due and live_hold
	if fresh:
		_attach_due = false
		water = _attach(derive, terrain)
		live_wet = Rect2i()
		note("water", sample)
		_trees_reached(water, Rect2i())
	elif wl.has_area() and water != null:
		layers += water.upload(wl, derive)
		note("water", sample)
		_trees_reached(water, wl)
	elif water == null:
		layers += WaterGrid.follow_shared(wl, derive)  # the kept layers follow
	var t1 := Time.get_ticks_usec()
	var ground := terrain.ground_grid
	if not fresh and wd.has_area() and ground != null and (held or ground.has_wet()):
		layers += ground.upload_wet(wd, derive)
		note("bed", sample)
	var t2 := Time.get_ticks_usec()
	var wet := TerraBridge.doc_rect(wl) if wl.has_area() else Rect2i()
	if held and wet.has_area():
		live_wet = live_wet.merge(wet) if live_wet.has_area() else wet
	live_usec = {
		"water": t1 - t0,
		"bed": t2 - t1,
		"rect": wet.get_area(),
		"layers": layers,
	}


## The water grid (in the painted water's material when it draws) and the ground's wet layers, made
## whole from `derive`: the press's (prepare) or a late press's first held landing (_follow_tiles).
## A give-way still handed over from the last stroke passes to the new grid (WaterGrid.attach).
func _attach(derive: TerraDeriveFace, terrain: AuthoredTerrain) -> WaterGrid:
	var view := water_view()
	var painted: Material = view.grid_material() if view != null else null
	# The painted water draws the water of every frame it has caught up with (WaterGrid header).
	# The script's static, so the grid's callable outlives this bridge.
	var behind := Callable() if painted == null else TerraBridge.painted_behind
	var grid := WaterGrid.attach(terrain, derive, painted, behind)
	var ground := terrain.ground_grid
	if ground != null:
		ground.upload_wet(Rect2i(), derive)
		ground.set_wet_tiles(true)
	return grid


## The press's textures made at map load (PainterWaterWarm): the water grid's
## layers and the ground's wet layers from the settled derive, with the plants' two global textures
## pointed at them. A global texture set marks every plant material dirty (two frames of uniform
## set rebuilds after each press); made here, the press refills them in place.
func prime() -> void:
	if session == null:
		return
	var derive := session.settled_derive()
	var terrain := _terrain()
	if derive == null or terrain == null:
		return
	if not derive.has_intermediates():
		derive.restore_intermediates()
	var view := water_view()
	WaterGrid.prime(derive, view.grid_material() if view != null else null)
	var ground := terrain.ground_grid
	if ground != null:
		ground.prime_wet(derive)


## The same-frame landing (TerraWaterLive's Joiner): takes the held derive the brush started
## earlier in this frame and lands it before the draw, only if it is done; a derive still busy stays
## for the next frame's held send (-2). It never waits: waiting cost the held frame 3.4-5.3 ms.
## Returns 0 when it landed, -1 when none is in flight.
func join() -> int:
	if session == null or not session.held_pending():
		return -1
	if session.derive_busy():
		return -2
	if not session.take_held(true):
		return -1
	land(true)
	return 0


## Starts the release's conversion of the settled derive's water on a worker: {"task", "result"},
## or {} when the water did not move (nothing to write).
func convert_start() -> Dictionary:
	var moved := _moved_water()
	if moved.is_empty():
		return {}
	var doc := session.doc
	var snap := WaterMeshBuilder.snapshot(doc)
	snap.terra = (doc.terra as TerraDoc).duplicate() if doc.terra is TerraDoc else null
	var result := {}
	var run := TerraBridge._convert.bind(moved.records, moved.falls, snap, result)
	return {"task": WorkerThreadPool.add_task(run, false, "Live water bodies"), "result": result}


## Writes a finished conversion (convert_start) into the document.
func convert_land(job: Dictionary) -> void:
	WorkerThreadPool.wait_for_task_completion(int(job.task))
	var result: Dictionary = job.result
	_apply_water(result, int(result.get("usec", 0)))
