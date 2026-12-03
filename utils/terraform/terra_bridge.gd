class_name TerraBridge
extends RefCounted
## The bridge from the terraforming core to today's map document (card terraform-p2-bridge;
## docs/systems/terraform.md "The bridge"): whenever a TerraSession's derive lands, the derived
## ground H2 is written into MapDocument.heights at the document's samples (every second derive
## sample), so the game's own consumers (chunks, collision, skirt, shade field, scatter, tokens)
## build from the derive unchanged. With the switch on, on a map with a terrain section, nothing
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
## document (card terraform-p3-held; _held_heights): the grid, the shade field, the brush and the
## snap read the derive, and land_held() writes the stroke's heights once, natively, at its end.
##
## Water (card terraform-p2-bridge-water). The derive's water records and falls become today's
## bodies and pond mask (TerraWaterBridge.bodies; water_of), written only when their signature
## (TerraWaterBridge.signature) changes and never on a held frame, so a sculpt stroke that moves
## no water costs one hash at its release. The load swaps them in with the heights (swap_water,
## before the water is built); a landing hands the changed region to the authoring editor's
## WaterEditor.land_external (the wet dressing, the surface, wet rocks, the followers and the
## regrowth, as a carve lands; its record is last_water_record) or, without an editor, refreshes
## the map's dressing and AuthoredWater itself. A body list past a cap is refused (warned, the
## document's water left as it was), never truncated. The bodies are the document's record (the
## crossings, structures and the save read them); what draws and plays is the derive's WL itself
## (card terraform-p3-water): every land() hands the derive to the painted field
## (PainterWaterField.follow, held frames too) and every settled one, and the load's swap_water,
## to the water to play on (TerraWaterBodies: collision and zones per tile, in both looks), so
## AuthoredWater builds no per-body collision on such a map.
##
## Never blocking (card terraform-p2-river-release; at once a river release cost 81-108 ms of one
## frame). With an authoring editor the landing is spread: the written rect goes to the height
## queue within the frame budgets (HeightEditor.work(), drained by its step()), and the water
## conversion (TerraWaterBridge.bodies and region, about 30 ms at 320 ft) runs on a worker over a
## snapshot (_start_water), written and handed to land_external by step() once the task is done
## and the water editor computes nothing on its own worker (a sculpt release's wet dressing refresh,
## which the landing would otherwise wait for; card perf-first-use).
## TerraEditor lands a gesture's ground only after both (its _ground_busy), so everything lands in
## stage order; finish_water() lands a conversion at once (finish_work, the load), and a bridge
## freed meanwhile parks its task with TerraSession's reaper. Without an editor (play, tests of
## the bridge alone) the water is converted and landed at once, as before.
##
## Plants in new water (card terraform-p3-arrival, part 2). The scatter keeps its plants out of the
## document's water, which the spread landing writes 0.5 to 1.5 s after the derive's water drew;
## so the landing that starts a conversion also hides the editor's scatter rows standing in the
## derive's water at once, under the stroke's held preview (ScatterHide over TerraWaterBodies'
## levels, _hide_wet; round 5: waiting for the water, a tree standing in the channel cast a hard
## teal shadow on the carve for half a second), and step() shows the ones
## the regeneration kept once the conversion, the water editor's landing and the scatter's
## regeneration are all done (_show_hidden). `hide_wet` false is the old behaviour.
##
## The bed under new water (round 5; the critic on round 4: the first water sat on uncut lawn, since
## the ground draws its bed and shore from the document's wet dressing, which the water editor
## writes 0.3 to 0.5 s after the conversion). The conversion's worker also computes the dressing of
## the samples the landing moved, grown by the shore's reach, from the derived levels
## (WaterDressing.block: compute()'s bytes for the same water); its landing writes that into the
## document's dressing and the ground's texture before land_external (_draw_bed), so the carved bed
## and its shore draw from that frame and the water arrives over them, and the water editor's
## dressing later replaces it with the same bytes for the same water (its record keeps the dressing
## from before the bed: land_external's `prior`; the derive's WL and the bodies' levels differ a
## little along banks and at the ends). The painted water follows the landing only then (so no new
## water draws over ground without its bed), and the stroke's preview waits for it
## (water_waiting). On a session that runs the Painted stages (wet_derived(); card
## terraform-p3-shore-and-rock) the derive's wet stage is the dressing's one writer instead: the
## conversion skips the GDScript bed, the landing copies the derive's (land_wet, which marks the bed
## frame the same way) and the water editor's jobs leave the dressing alone.

## ScatterHide, by path: AuthoredScatter is on the start-up graph and holds it untyped.
const SCATTER_HIDE := "res://utils/scatter_hide.gd"

## The wet dressing from the derive's wet stage on a session that runs the Painted stages (land_wet;
## card terraform-p3-shore-and-rock). False is the GDScript WaterDressing as before (an A/B switch
## for looks and benches).
static var derive_wet := true
## Debug only (card live-fall-steady, the release bisect): the layers a live stroke's release skips
## while it ends (`live_ending`, from TerraWaterLive._release to its _finish), a bitmask: 1 the
## ground grid's upload and shade, 2 the painted water's follow (the falls' curtains and foam), 4
## the water to play on and the grid tiles' settle, 8 the wet dressing and the paint, 16 the
## release frame's finish_held. 0 (the default) skips none.
static var debug_release_skip := 0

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
## Live water (TerraWaterLive, TerraBridgeLive): `live_hold` while a live stroke is held (its
## landings draw from the derive's tiles; the plants hidden stay hidden); `live_usec` the last held
## landing's costs; `live_flight` the frame of the pointer sample whose held derive is in flight (or
## last derived), for the pen-to-pixel log; `live_wet` the document samples the stroke's landings
## moved the water of (the release's plant hide, TerraBridgeLive.drop).
var live_hold := false
## True from a live stroke's release until its end (TerraWaterLive._release to _finish).
var live_ending := false
var live_hid := false
var live_usec: Dictionary = {}
var live_flight := -1
var live_wet := Rect2i()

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
## The painted water drawn from this session's derive (PainterWaterField.follow; card
## terraform-p3-water), held weakly, or null.
var _water_view: WeakRef = null
## True when a settled landing's painted water waits for its bed (_land_job follows it).
var _follow_due := false


## Attaches the bridge to `p_session` (session.bridge is set) and, when given, the authoring
## editor whose height queue takes the written rects (an AuthoringEditor; set_editor() later).
func attach(p_session: TerraSession, editor: Object = null) -> void:
	session = p_session
	session.bridge = self
	set_editor(editor)
	if not session.settled.is_connected(_on_settled):
		session.settled.connect(_on_settled)


## The authoring editor the written rects go to (an AuthoringEditor), or null for the terrain.
func set_editor(editor: Object) -> void:
	_editor = weakref(editor) if editor != null else null
	_tell_water_editor()


## Replaces the whole document height array with the settled derive's (TerraDerive.doc_heights)
## and forgets the changed rect. Only before the terrain is built (see the header). False while
## the session is not ready.
func swap_heights() -> bool:
	var derive := session.settled_derive() if session != null else null
	if derive == null:
		return false
	session.doc.heights = derive.call("doc_heights")
	session.take_changed()
	swap_surfaces(session.doc, derive)
	session.take_paint_changed()
	return true


## Replaces `doc`'s painted surfaces with `derive`'s paint planes at the document samples and its
## surface table (card terraform-p2-paint-path): surface_ids is the terrain document's table,
## surface_weights the planes (empty while the table is). Only before the terrain is built.
static func swap_surfaces(doc: MapDocument, derive: RefCounted) -> void:
	var terra := doc.terra as TerraDoc
	if terra == null:
		return
	doc.surface_ids = terra.surfaces.duplicate()
	if terra.surfaces.is_empty():
		doc.surface_weights = PackedByteArray()
	else:
		doc.surface_weights = derive.call("doc_surfaces", Rect2i())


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
## the derive's thread, landing on the next frame (TerraSession "Pipelined held frames"; card
## terraform-p3-held-path). Without it a pipelined derive still in flight is waited for and taken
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
	TerraBridgeLive.landing_sample = live_flight if live else -1
	if not editing:
		_follow_water(is_held)
	if live:
		TerraBridgeLive.follow(self, rect)
		live_usec["land_start"] = t_land
	elif not is_held and not release_skips(4):
		TerraBridgeLive.settle(self)
	var wet := Rect2i()
	if not is_held:
		wet = _follow_bodies() if not release_skips(4) else Rect2i()
		# The derive's own dressing, before the water lands (so its bed draws from this frame).
		if not release_skips(8):
			_derive_dressing()
	if release_skips(8):
		pass
	elif not (is_held and _land_held_paint()):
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
				# The plants standing in it go now, under the stroke's held preview (round 5: kept to
				# the bed's frame, a tree in the channel cast a hard teal shadow on the carve).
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


## True when a live stroke's release is ending and debug_release_skip holds `bit` (debug only).
func release_skips(bit: int) -> bool:
	return live_ending and live_hold and (debug_release_skip & bit) != 0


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
## after (card perf-first-use: landed at once, the first sculpt release that moved a forest map's
## water made one frame of 174-389 ms, all of it that wait).
func _water_computing() -> bool:
	var editor := _editor_now()
	var water: WaterEditor = editor.get("water") if editor != null else null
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
	# The displaced grid (GroundGrid) takes the derive's tiles that changed, heights and rule
	# fields, before (and whether or not) the document's heights are written.
	var terrain := _terrain()
	var grid := terrain.ground_grid if terrain != null else null
	var fields := session.take_fields_changed()
	var shade := session.take_shade_changed()
	if grid != null and not release_skips(1):
		grid.upload(changed, fields, derive)  # Its own timers: last_upload_usec, last_layers.
		grid.shade(shade, derive)
	if not changed.has_area():
		return Rect2i()
	var doc := session.doc
	if doc.heights.size() != doc.sample_count():
		push_warning("TerraBridge: the document's heights are not its grid's")
		return Rect2i()
	# The tight rect whose bits differ, written in place natively (TerraDerive.write_doc; packed
	# arrays are shared by reference, so the document's own array and every holder of it).
	var started := Time.get_ticks_usec()
	var rect: Rect2i = derive.call("write_doc", "H2", TerraBridge.doc_rect(changed), doc.heights)
	last_write_usec = Time.get_ticks_usec() - started
	if not rect.has_area():
		return rect
	last_samples = rect.get_area()
	landings += 1
	return rect


## A held frame's heights when the authoring editor's external stroke is fed from the derive (card
## terraform-p3-held): nothing is written into MapDocument.heights and nothing is queued. The
## displaced grid takes the changed tiles, the shade field the changed texels (GroundGrid.shade),
## `heights` the stroke's live heights and its snap (HeightEditor.external_derived) and the skirt
## an edge edit's vertices (TerrainSkirt.follow_derive, card terraform-p3-followers); the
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
	grid.upload(changed, session.take_fields_changed(), derive)
	grid.shade(session.take_shade_changed(), derive)
	var started := Time.get_ticks_usec()
	var rect := Rect2i()
	if changed.has_area():
		rect = heights.external_derived(TerraBridge.doc_rect(changed), derive, land_held)
		# An edit on the map's edge: the skirt follows from the derive's own (card
		# terraform-p3-followers; the chunks' path refreshes it from the document every frame).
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
	var written: Rect2i = derive.call("write_doc", "H2", rect, session.doc.heights)
	last_land_usec = Time.get_ticks_usec() - started
	if written.has_area():
		landings += 1
	if session.catch_up():
		var terrain := _terrain()
		if terrain != null and terrain.ground_grid != null:
			terrain.ground_grid.upload(Rect2i(), session.take_fields_changed(), derive)
	# The stroke's dressing (the wet stage runs on held frames too), before its plants regrow.
	land_wet()
	return true


## Copies the derive's wet dressing (WD, its wet stage; card terraform-p3-shore-and-rock) into
## MapDocument.water_dressing and the ground's texture (AuthoredTerrain.refresh_water_dressing)
## where it moved since the last call. While wet_derived() the derive is the dressing's one writer:
## WaterDressing.refresh is not run on such a map (the water editor's jobs keep the document's,
## WaterEditor.derived_dressing), so the shore is the ground table's rows wherever the water came
## from. The document's field stays empty while nothing is wet or near water, as WaterDressing's.
## A settled landing and a stroke's end (finish_held, land_held) call it, not held frames (the
## GDScript dressing waited for the release too), and the load once the Painted stages are on.
## Returns the document rect that moved (last_wet_usec times it).
func land_wet() -> Rect2i:
	if release_skips(8):
		return Rect2i()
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
	var block: PackedByteArray = derive.call("painted_bytes", "WD", rect)
	var dry := block.count(0) == block.size()
	if doc.water_dressing.size() != size and dry:
		return Rect2i()
	var whole: PackedByteArray = derive.call("painted_bytes", "WD", Rect2i())
	if dry and whole.count(0) == whole.size():
		whole = PackedByteArray()
	doc.water_dressing = whole
	var terrain := _terrain()
	if terrain != null:
		terrain.refresh_water_dressing()
	if not dry:
		# The bed under new water draws from this frame (a released stroke's preview gives way).
		bed_frame = Engine.get_process_frames()
		bed_msec = Time.get_ticks_msec()
	last_wet_usec = Time.get_ticks_usec() - started
	return rect


## The authoring editor's HeightEditor when a held frame is fed from the derive: an external
## stroke is in progress on a ground the displaced grid draws, with the Painted stages on; else null
## (the document is written every frame, as before: no editor, chunks, or no stroke).
func _fed_heights() -> HeightEditor:
	var editor := _editor_now()
	var terrain := _terrain()
	if editor == null or terrain == null or terrain.ground_grid == null or not session.painted_on():
		return null
	var heights: HeightEditor = editor.get("heights")
	return heights if heights != null and heights.is_external() else null


## The paint half of land() (card terraform-p2-paint-path): the surface table into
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
		# Only the changed rect is handed on: every other sample is unpainted, as before. Handing on
		# the whole grid redid the broad tint over every sample, 60-90 ms of GDScript at 320 ft (card
		# terraform-p3-surfaces: the held paint's 72-99 ms frames).
		doc.surface_weights = derive.call("doc_surfaces", Rect2i())
		return changed
	if not changed.has_area():
		return Rect2i()
	var started := Time.get_ticks_usec()
	var bytes: PackedByteArray = derive.call("doc_surfaces", changed)
	var before := SurfaceStroke.read_block(doc, doc.surface_weights, changed)
	if bytes == before:
		return Rect2i()
	SurfaceStroke.write_block(doc, doc.surface_weights, changed, bytes)
	last_paint_usec = Time.get_ticks_usec() - started
	paint_landings += 1
	return changed


## The document's water as `derive` solves it on `doc`'s grid (TerraWaterBridge.bodies):
## {"bodies", "pond_mask"}, or {"error"} past a cap.
static func water_of(derive: RefCounted, doc: MapDocument) -> Dictionary:
	return TerraWaterBridge.bodies(derive.call("water_records"), derive.call("falls"), doc)


## The document samples (a, b) whose derive samples (2a, 2b) lie in `derive_rect`.
static func doc_rect(derive_rect: Rect2i) -> Rect2i:
	if not derive_rect.has_area():
		return Rect2i()
	var a0 := (derive_rect.position.x + 1) >> 1
	var b0 := (derive_rect.position.y + 1) >> 1
	var a1 := ((derive_rect.end.x - 1) >> 1) + 1
	var b1 := ((derive_rect.end.y - 1) >> 1) + 1
	return Rect2i(a0, b0, maxi(a1 - a0, 0), maxi(b1 - b0, 0))


## Gives a new map's document a terrain section (switch on; NewMapBuild, on its worker): one
## plane at the document's centre height, derived in full, and the whole height array and the
## water (none: the plane holds no water primitive) swapped for the derive's before any terrain
## is built, with the derived record made so the load's check matches. Until card
## terraform-p2-landforms the landform's own heights and water are not carried over (its other
## features stay in the document as they are). Returns false without the library.
static func seed_new_map(doc: MapDocument) -> bool:
	if doc == null or doc.heights.is_empty() or not TerraCore.native_available():
		return false
	var terra := TerraDoc.new()
	var centre := (doc.samples_z() / 2) * doc.samples_x() + doc.samples_x() / 2
	terra.add(TerraCore.PLANE, PackedFloat32Array([doc.heights[centre], 0.0, 0.0]))
	var derive := TerraCache.derive_for(terra, doc)
	if derive == null:
		return false
	doc.heights = derive.call("doc_heights")
	terra.derived = TerraCache.make_record(terra, doc, derive)
	doc.terra = terra
	swap_surfaces(doc, derive)
	var water := water_of(derive, doc)
	if not water.has("error"):
		doc.water_bodies = water["bodies"]
		doc.pond_mask = water["pond_mask"]
		doc.water_flow = PackedByteArray()
		doc.water_flow_size = Vector2i.ZERO
	return true


## The painted water that follows this session's derive (PainterWaterField, which sets itself on
## attach; null to let go): every land(), settled or held, hands it the derive (_follow_water).
func set_water_view(view: Object) -> void:
	_water_view = weakref(view) if view != null else null


## The painted water set_water_view() holds, or null.
func water_view() -> Object:
	return _water_view.get_ref() if _water_view != null else null


## Hands the landed derive to the painted water (PainterWaterField.follow: what moved is redone on
## a worker; a held frame's derive too, so the water follows a held stroke). `is_held`: only a
## settled landing's new water arrives (card terraform-p3-arrival).
func _follow_water(is_held: bool) -> void:
	if release_skips(2):
		return
	var view := water_view()
	var derive := session.settled_derive() if session != null else null
	if view != null and derive != null:
		view.call("follow", derive, is_held)


## Hands the settled derive to the water to play on (TerraWaterBodies under the session's map root,
## made there on the first landing; card terraform-p3-water): what moved in H2 or WL is cut on a
## worker and lands over the next frames. Nothing for a session outside a 3D map root (tests of the
## session alone). Returns the document samples whose H2 or WL moved.
func _follow_bodies() -> Rect2i:
	var derive := session.settled_derive() if session != null else null
	if derive == null or not is_instance_valid(session):
		return Rect2i()
	var root := session.get_parent() as Node3D
	if root == null:
		return Rect2i()
	return TerraWaterBodies.of(root).follow(derive, session.doc)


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
	# `levels`: a live stroke's rule (TerraBridgeLive.drop), else the water to play on's.
	var wet := levels.duplicate() if not levels.is_empty() else TerraWaterBodies.of(root).levels()
	wet["rect"] = rect
	wet["world"] = MaskBrush.sample_rect_to_world(session.doc, rect)
	last_hidden = scatter.hidden.hide_wet(scatter, wet)
	last_hide_usec = Time.get_ticks_usec() - started
	hiding = hiding or not scatter.hidden.is_empty()


## True while a landing's new water is not drawn yet: its bed not drawn (the conversion in flight,
## _land_job) or the painted water's first new sample not yet shown (PainterWaterField.waiting), or
## without painted water while the water editor lands it. A released stroke's preview stays until
## then (WaterBrush.landing).
func water_waiting() -> bool:
	var view := water_view()
	if view != null:
		return water_pending() or bool(view.call("waiting"))
	var editor := _editor_now()
	var water: WaterEditor = editor.get("water") if editor != null else null
	return water != null and water.is_working()


func _draw_bed(bed: Dictionary) -> void:
	TerraBridgeLive.draw_bed(self, bed)


## Shows the rows _hide_wet() hid once nothing that decides them is under way (the conversion, the
## water editor's landing, the scatter's regeneration) and never in a hide's frame (hid_now). The
## rows the regeneration kept are drawn again; it took out the rest.
func _show_hidden() -> void:
	if not hiding or water_pending() or live_hold or ScatterHide.hid_now(_scatter()):
		return
	var editor := _editor_now()
	var water: WaterEditor = editor.get("water") if editor != null else null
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
	var scatter: Variant = editor.get("scatter") if editor != null else null
	return scatter as AuthoredScatter if is_instance_valid(scatter) else null


## True when this session's derive writes the wet dressing (land_wet): its Painted stages run and
## derive_wet is on.
func wet_derived() -> bool:
	return derive_wet and session != null and is_instance_valid(session) and session.painted_on()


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
	var water: Variant = editor.get("water") if editor != null else null
	if water is WaterEditor:
		(water as WaterEditor).derived_dressing = wet_derived()


func _on_settled() -> void:
	land(false)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and not _water_job.is_empty():
		# Abandoned (the map closed): the session's reaper lets the task go once it completes.
		TerraSession.park_task(int(_water_job.task))


func _editor_now() -> Object:
	return _editor.get_ref() if _editor != null else null


## The settled derive's water records and falls, with their signature, when it moved since the
## water last written ({} when unchanged or not ready); the signature is taken as written.
func _moved_water() -> Dictionary:
	var derive := session.settled_derive() if session != null else null
	if derive == null:
		return {}
	var doc := session.doc
	var records: Dictionary = derive.call("water_records")
	var falls: PackedFloat32Array = derive.call("falls")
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
## grid and section and the region it changes against `doc`'s water, into `out` ({"bodies",
## "pond_mask", "region", "usec"} or {"error", "usec"}); with `bed` ({"doc", "h", "wl", "rect"})
## also out["bed"]: {"rect", "bytes": WaterDressing.block over it, "wet": a sample of it is wet}.
static func _convert(
	records: Dictionary, falls: PackedFloat32Array, doc: MapDocument, out: Dictionary, bed := {}
) -> void:
	var started := Time.get_ticks_usec()
	var water := TerraWaterBridge.bodies(records, falls, doc)
	if not water.has("error"):
		water["region"] = TerraWaterBridge.region(
			doc, doc.water_bodies, doc.pond_mask, water["bodies"], water["pond_mask"]
		)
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
	return {"region": result["region"], "before": before}


## Lands water _write_water() wrote: the authoring editor's WaterEditor.land_external (its
## record is last_water_record), else the map's dressing, ground layers and AuthoredWater.
func _land_water(water: Dictionary) -> void:
	var editor: Object = _editor.get_ref() if _editor != null else null
	var region: Rect2i = water["region"]
	if editor != null:
		var water_editor: WaterEditor = editor.get("water")
		# An earlier landing's dressing lands first (as land_external would), so it does not write
		# over this one's bed; the edit's record keeps the dressing from before the bed.
		water_editor.finish_work()
		last_water_record = {"water_before": water["before"]}
		var prior := session.doc.water_dressing
		_draw_bed(water.get("bed", {}))
		water_editor.land_external(region, last_water_record, prior)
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
		AuthoredWater.refresh_map(root, doc)


## Hands the written rect on: the authoring editor's queue (an external stroke's frame while one
## is held), else the map's AuthoredTerrain directly (chunks now, collision at the release).
func _queue(rect: Rect2i, is_held: bool) -> void:
	var started := Time.get_ticks_usec()
	var editor: Object = _editor.get_ref() if _editor != null else null
	if editor != null:
		var heights: HeightEditor = editor.get("heights")
		if heights.is_external():
			heights.external_rect(rect)
		else:
			heights.queue_heights(rect)
			# Within the frame budgets; HeightEditor.step() drains the rest, and TerraEditor lands
			# the gesture's ground only once it has (card terraform-p2-river-release: at once it was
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
	var editor: Object = _editor_now()
	var terra: Object = editor.get("terra") if editor != null else null
	if terra != null and terra.get("paint") != null:
		terra.get("paint").call("land", rect, is_held)
		return
	var terrain := _terrain()
	if terrain != null:
		terrain.update_ground_region(rect.grow(1) if rect.has_area() else Rect2i())


## A held frame's paint from the derive's own planes (card terraform-p3-surfaces): the rect the
## frame's derive changed is read from TerraDerive.doc_surfaces and handed to the Paint tool
## (TerraPaint.land_held: the ground's paint maps, broad tint and zone maps by region), with no
## document write; it waits in _held_paint for the next settled write (surfaces_only), and the
## ground binding's held_surfaces serves the planes meanwhile. False when this frame writes the
## document as before: no editor Paint tool or terrain, a surface table the document does not have
## yet, a map painted nowhere yet, or a ground that cannot take the block.
func _land_held_paint() -> bool:
	var derive := session.settled_derive() if session != null else null
	var editor: Object = _editor_now()
	var terra: Object = editor.get("terra") if editor != null else null
	var paint: Object = terra.get("paint") if terra != null else null
	var terrain: AuthoredTerrain = editor.get("terrain") if editor != null else null
	if derive == null or paint == null or session.terra == null or not is_instance_valid(terrain):
		return false
	var doc := session.doc
	if doc.surface_ids != session.terra.surfaces or not doc.has_surface_entries():
		return false
	var changed := TerraBridge.doc_rect(session.take_paint_changed())
	if not changed.has_area():
		return true
	var started := Time.get_ticks_usec()
	var block: PackedByteArray = derive.call("doc_surfaces", changed)
	var tight := terrain.layer_binding().paint_changed(changed, block)
	if tight != changed and tight.has_area():
		block = derive.call("doc_surfaces", tight)
	changed = tight
	last_paint_usec = Time.get_ticks_usec() - started
	if not changed.has_area():
		return true
	_held_paint = MaskBrush.merge_rect(_held_paint, changed)
	terrain.layer_binding().held_surfaces = _held_block
	_held_terrain = weakref(terrain)
	if not paint.call("land_held", changed, block):
		return false
	paint_landings += 1
	return true


## The end of a held Paint stroke (TerraPaint.end_stroke), now when the session is free (while a
## derive runs, its landing writes it): the held frames' rect (_held_paint) into the document
## (surfaces_only). The ground's paint maps, its tint and the zone maps hold those planes already,
## so only the document's readers hear of it (GroundLayerBinding.held_written: the path slots); a
## re-landing (_land_paint) redid the ground and the zone maps over the stroke's whole rect, 9 to 14
## ms of the release frame (card terraform-p3-surfaces). A frame the held path did not land (its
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
			terrain.layer_binding().held_written.emit()
		return
	if _ids_moved and session.painted_on():
		# A new surface table moves the Painted plan's inputs (the zone map's surfaces).
		session.set_painted()
	if painted.has_area() or _ids_moved:
		_land_paint(painted, false)


## The planes of document rect `rect` as the settled derive has them (an empty rect: the whole
## map), or empty while a derive runs: GroundLayerBinding.held_surfaces during a held stroke.
func _held_block(rect: Rect2i) -> PackedByteArray:
	if session == null or not is_instance_valid(session):
		return PackedByteArray()
	var derive := session.settled_derive()
	return derive.call("doc_surfaces", rect) if derive != null else PackedByteArray()


## The settled write has the held frames' planes: the terrain's followers read the document again.
func _end_held_surfaces() -> void:
	var terrain: AuthoredTerrain = _held_terrain.get_ref() if _held_terrain != null else null
	_held_terrain = null
	if is_instance_valid(terrain):
		terrain.layer_binding().held_surfaces = Callable()


func _terrain() -> AuthoredTerrain:
	if session == null or not is_instance_valid(session) or session.get_parent() == null:
		return null
	return session.get_parent().get_node_or_null(^"AuthoredTerrain") as AuthoredTerrain
