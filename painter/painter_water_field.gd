class_name PainterWaterField
extends TerraWaterView

## The painted look's water SURFACE: one WaterField of the map's document drawn as one mesh
## (WaterFieldMesh, painter_water.gdshader's field branch) in place of AuthoredWater's surface mesh
## and the curtains of its falls. Owned by PainterWater, which makes one per painted map
## (docs/systems/water_field.md "Drawing it", docs/history/painter_log.md "Water").
##
## Draw only. Gameplay (WaterSurface, zones, walkability, the ripple registry) keeps reading
## AuthoredWater's own data, so its meshes are still built; here the
## surface mesh is hidden while the field draws (the falls mesh stays: its mist is the one part of
## a fall the field does not draw) and shown again on release(). The field mesh is a child of the
## map root, not of AuthoredWater, because AuthoredWater.apply() frees its children on every edit.
##
## Edits. Three things change what the field draws, and each redoes only a dirty rect
## (WaterField.update, equal to a full build bit for bit):
## - a water edit: AuthoredWater.refreshed fires; each body's signature (and the pond mask's
##   samples) is compared with the last one, and the rects of the changed bodies, as they were
##   (kept per body) and as they are (WaterField.rect_of_bodies), are redone;
## - a ground edit: AuthoredTerrain.ground_edited(rect) near water, redone for that rect; away
##   from water only the field's copy of the heights is taken (_take_ground), so a later
##   update that reads them sees what a full build would (the dressing refresh does not mark the
##   whole grid after every water or height edit).
## Ground edits arrive in bursts, so rects are merged and redone once the burst pauses (a frame with
## no edit, at most FLUSH_WAIT frames on: a water landing's three edits flush once). The mesh is
## rebuilt whole from the field after an update (about 50 ms on a 245 x 245 grid: GDScript over the
## field's arrays); an update that changed nothing builds nothing.
##
## A held sculpt stroke (AuthoredTerrain.stroke_held). Its flushes run on a WorkerThreadPool task
## over a clone of the field and a copy-on-write snapshot of the document, with the mesh arrays and
## texture images; the result lands on the first frame after the task completes (to_mesh and the
## texture upload stay here), and the next flush, held or not, waits for it. The main thread never
## waits on an unfinished task: an update that cannot wait (a small water edit, a probe) drops the
## job and redoes its rect with its own. The stroke's end edits its whole rect once more, so what
## lands after a stroke is the synchronous result (updating on the main thread costs 14 to 20 ms
## every fourth held frame).
##
## A water landing. Its document takes the new bodies and the carve in one frame, so the ground
## flush that follows also redoes the changed bodies' rect and notes their signatures; the swap's
## refreshed signal then finds nothing changed (otherwise the field would be updated twice per
## landing, about 95 ms each on a second river, over the same inputs). A flush or water edit over
## ASYNC_SAMPLES or more runs on the worker path above, held or not, and lands a few frames later
## with the bytes a synchronous update gives.
##
## From the derive (docs/systems/terraform.md "Water from the derive"). On a map with a
## TerraSession whose bridge it can follow (a section map with a session, found by name), the
## field is a TerraWaterField's (`source`), filled from the derive's water level WL instead of from
## the document's bodies, and drawn as one mesh per tile of PainterWaterTiles.TILE cells. It is the
## session's water view: it implements TerraWaterView, the seam the terrain model calls it through,
## so the model never names this class. Its edit triggers are the derive's landings: the bridge
## calls follow() on every land(), settled or held, so the water follows a held stroke; the
## document's water and ground signals are not read. follow() takes what moved
## (TerraWaterField.take, main thread) and redoes it on a worker over the snapshot, with the touched
## tiles' meshes and the textures; the result lands on a later frame, and a follow meanwhile waits
## for it (merged into one); a held one lands in its own frame (the lockstep below). While it
## draws, AuthoredWater makes no surface or falls mesh (set_drawn false; true again on detach, so
## Classic draws its own), and the water to play on is the derive's too (TerraWaterBodies, outside
## the painter, so Classic has it). On a map without a session nothing of this runs.
##
## The lockstep: every frame of a held live stroke draws the ground and the water of the same
## derive. A held landing (TerraBridge.land) puts the derive's ground on the displaced grid at
## once, while the water redoes it on a worker; landed whenever that worker finished, the new carve
## would show under the last derive's water for a frame or two: a scoop down a forming fall's face,
## a dry notch at a pool's end, a bank edge that waits for its water. So the held follow's worker
## update is joined before the draw: the job starts at the landing, so it runs beside the rest of
## the frame, and the late Joiner (TerraWaterLive) calls join(), which waits for what is left of it
## and installs it in the same frame. A held derive done by the end of a frame's draw lands then
## (TerraWaterLive.Joiner _after_draw), so its follow's job overlaps the next frame's process
## instead of starting at the next frame's held send about a millisecond before the join. A job
## still in flight when the next held landing comes is landed first (_lock_before_held), so the
## follows never queue behind one another. A held landing that brings or moves a forming fall runs
## its update on the worker like any held follow (on the main thread, the whole job and two clones
## of the field made the held frame's p95, 10 to 13 ms of a landing).
##
## The pairing log. TerraBridge stamps every land() with a sequence number (land_seq) and notes
## the ground's (ground_seq, every landing writes the ground); this field notes the landing its
## drawn field equals (TerraBridge.water_seq): a job's own landing, or the newest landing when
## nothing more is queued behind it (a landing that moved no water leaves the field equal to it).
## A frame whose two stamps differ drew ground and water of different derives.
##
## Water arriving: a settled follow that brings new water or raises a level times its rise on the
## worker (PainterWaterArrival.arrive, over the update's changed rect, from the water clock when it
## was taken), and the per-sample texture lands with the tiles; a held follow starts nothing and
## shows what it changed at once (PainterWaterArrival.hold). The shader draws per pixel what has
## come so far on the clock: new water's edge travels across its bed, old water's surface rises
## from its level. waiting() tells the stroke's preview and the wet hide when the first new water
## shows.

## Emitted whenever the water surface or live flow finishes installing (lets PainterSurfaces
## refresh water_level_map after live TerraSession worker updates land with zero race).
signal field_updated

## The mesh's custom bounds margin: a surface is never above its tallest sample.
const MARGIN_M := 0.5
## A ground edit within this many samples of water redoes the field there (the bank hold and the
## buried rings read the ground up to a few samples out).
const GROUND_REACH := 8
## The lowest depth the textures hold: a buried or dry sample must not drag a bicubic fetch of the
## waterline down by meters.
const DEPTH_FLOOR := -0.3
## The most frames a ground edit near water waits for its flush while edits keep coming (a stroke
## beside water redoes the field every FLUSH_WAIT frames, not every frame).
const FLUSH_WAIT := 4
## A flush or water edit whose rect holds at least this many samples runs on a worker, as a held
## stroke's does (about 3 ms of update per thousand samples: a river's landing redoes about 32
## thousand); a smaller one runs at once.
const ASYNC_SAMPLES := 4096
## The longest (ms of real time) waiting() holds after a settled follow lands: a water clock that
## stops (Engine.time_scale 0) never keeps a stroke's preview, or the plants in its water, longer.
const WAIT_CAP_MS := 1500
## How long (s of the water clock) after its first new sample draws waiting() holds on: the first
## sample is a speck, so the preview and the plants go once the water reads as a patch (else a
## frame of bare bed with only that speck in it shows).
const SHOWN_S := 0.1

## Tasks of dropped jobs, waited for (at once) once they have completed (GroundZoneMaps' rule:
## the main thread never waits on an unfinished task).
static var _abandoned: PackedInt64Array = PackedInt64Array()
## The lockstep's joins (join()): microseconds spent waiting for the worker, one per landing joined
## (the measuring job).
static var join_waits := PackedInt32Array()
## The newest landing followed: what the field equals once its queued work has landed.
static var _lock_tail := -1

## The field, null until a map is attached.
var field: WaterField = null
## The mesh node, null when the map has no water (or nothing is attached).
var node: MeshInstance3D = null
## Milliseconds of the last build: {"field": ms, "mesh": ms}.
var timings: Dictionary = {}
## The last build's counts: {"vertices", "triangles"}.
var counts: Dictionary = {}
## The derive's water when the map has a TerraSession to follow (see the header; `field` is its
## field), else null.
var source: TerraWaterField = null
## Follows of the source that landed (benches, tests).
var landings := 0
## The rises of new water under way (source mode; see the header).
var arrival := PainterWaterArrival.new()
## Latest active flow bytes (RG8 or RGBA8) and grid size for floating debris advection, plus a
## monotonic revision bumped on every field/flow update.
var flow_bytes := PackedByteArray()
var flow_size := Vector2i.ZERO
var flow_revision := 0

var _map: Node3D = null
var _terrain: AuthoredTerrain = null
var _water: AuthoredWater = null
var _material: Material = null
var _signatures: Dictionary = {}
var _rects: Dictionary = {}
var _pond_mask: PackedByteArray = PackedByteArray()
var _dirty: Rect2i = Rect2i()
var _flush_queued: bool = false
## The frames of the first and the latest ground edit merged into _dirty.
var _dirty_since: int = 0
var _dirty_last: int = 0
## The field textures (fld_a, fld_b, fld_arr) and their sparse RGBA16F tile pool (PainterWaterPack).
var _pack := PainterWaterPack.new()
## Live river flow texture uploaded from TerraWaterField.flow onto water_flow_map in source mode.
var _tex_flow: ImageTexture = null
## A worker update in flight (a held stroke's _start_job, a follow's _start_source_job) and its
## WorkerThreadPool task, -1 when none. The two threads share no dictionary
## (concurrent inserts into one lose keys and corrupt reads). `_job` is the INPUT, this thread's:
## filled before the launch and read-only from then on (a later write errors instead of racing).
## The task reads its own shallow copy of it and writes only `_out`, the OUTPUT, which this thread
## reads once the task has completed (_land_job). An abandoned task keeps writing into its own
## output, which nobody reads.
var _job: Dictionary = {}
var _out: Dictionary = {}
var _task: int = -1
## Time.get_ticks_msec() when the last settled follow landed (waiting()'s cap).
var _settled_msec := 0
## The rects _take_ground took on the field while the job ran: taken again on its clone at landing.
var _job_takes: Rect2i = Rect2i()
## The source's per-tile meshes, the session, and a follow taken while a job was in flight
## ({"snap", "rect"}, started when that job lands).
var _tiles: PainterWaterTiles = null
var _session: TerraSession = null
var _next: Dictionary = {}
## Double-buffered spare worker buffers (retired >= 1 frame ago with refcount 1) synced only over
## `_spare_dirty` so held/settled follows avoid ~350 MB/frame COW churn on 512 m maps.
var _spare_source: TerraWaterField = null
var _spare_arrival: PainterWaterArrival = null
var _spare_dirty: Rect2i = Rect2i()
var _spare_retired_frame: int = -1
## Cached live-flow upload signature so non-river edits skip redundant wrap & GPU texture upload.
var _flow_uploaded := false
var _flow_obs_hash := 0
var _flow_river_ids := PackedInt32Array()
## The derive's fall records at the last follow (lands_now; PainterFallLanding.records).
var _falls := PackedFloat32Array()


## Draws the water of `map` (a map root with an AuthoredTerrain and an AuthoredWater) with
## `material` (the shared painted water material). False, drawing nothing, when the map has no
## authored terrain (a Blender map: its water planes keep the shader's depth-buffer path).
func attach(map: Node3D, material: Material) -> bool:
	detach()
	_map = map
	_material = material
	_terrain = map.get_node_or_null(^"AuthoredTerrain") as AuthoredTerrain
	if _terrain == null or _terrain.document == null:
		return false
	if not _terrain.ground_edited.is_connected(_on_ground_edited):
		_terrain.ground_edited.connect(_on_ground_edited)
	_bind_water(map.get_node_or_null(NodePath(AuthoredWater.NODE_NAME)) as AuthoredWater)
	if _water == null:
		# The map's first water is made later (an authoring edit on a dry map): wait for its node.
		map.child_entered_tree.connect(_on_map_child)
	_bind_session(map)
	if _session != null and _water != null:
		_water.set_drawn(false)
	_rebuild_all()
	_apply_visibility()
	return true


## Takes the map's TerraSession as the field's source when its bridge can be followed
## (TerraBridge.set_water_view; see the header).
func _bind_session(map: Node3D) -> void:
	var session := map.get_node_or_null(^"TerraSession") as TerraSession
	var bridge := session.bridge if session != null else null
	if bridge == null:
		return
	_session = session
	bridge.set_water_view(self)


func _bind_water(water: AuthoredWater) -> void:
	_water = water
	if water != null and not water.refreshed.is_connected(_on_water_refreshed):
		water.refreshed.connect(_on_water_refreshed)


func _on_map_child(child: Node) -> void:
	if child is AuthoredWater and _water == null:
		_bind_water(child as AuthoredWater)
		_map.child_entered_tree.disconnect(_on_map_child)
		if _session != null:
			_water.set_drawn(false)


## Stops drawing: frees the mesh, shows AuthoredWater's own surface and lets go of the map. A worker
## update in flight is dropped, never waited for.
func detach() -> void:
	_cancel_job()
	if _map != null and is_instance_valid(_map):
		if _map.child_entered_tree.is_connected(_on_map_child):
			_map.child_entered_tree.disconnect(_on_map_child)
	if _water != null and is_instance_valid(_water):
		if _water.refreshed.is_connected(_on_water_refreshed):
			_water.refreshed.disconnect(_on_water_refreshed)
		if _session != null:
			# Classic draws the map's water again with AuthoredWater's own meshes.
			_water.set_drawn(true)
		var old := _water.get_mesh_instance()
		if old != null:
			old.visible = true
	if _terrain != null and is_instance_valid(_terrain):
		if _terrain.ground_edited.is_connected(_on_ground_edited):
			_terrain.ground_edited.disconnect(_on_ground_edited)
	_free_node()
	_arrival_off()
	_clear_flow()
	if _session != null and is_instance_valid(_session) and _session.bridge != null:
		var bridge := _session.bridge
		if bridge.water_view() == self:
			bridge.set_water_view(null)
	_session = null
	source = null
	_spare_source = null
	_spare_arrival = null
	_spare_dirty = Rect2i()
	_spare_retired_frame = -1
	_tiles = null
	_next = {}
	field = null
	_pack.unbind(_material)
	_pack.clear()
	_signatures.clear()
	_rects.clear()
	_pond_mask = PackedByteArray()
	_dirty = Rect2i()
	_map = null
	_terrain = null
	_water = null
	_material = null


func _notification(what: int) -> void:
	# Static only: the instance's own methods are gone by now.
	if what == NOTIFICATION_PREDELETE and _task >= 0:
		_abandon(_task)
		_task = -1


## The field's per-tile surface host (null outside derive source mode).
func tiles() -> PainterWaterTiles:
	return _tiles


## Whether the field is attached to a map.
func is_attached() -> bool:
	return field != null


## Redoes the field over `rect` (sample coordinates) now and rebuilds the mesh when it changed
## (tests, probes; the signals queue this once per frame). A held stroke's worker update in flight
## is dropped, and its rect redone here with this one.
func update_rect(rect: Rect2i) -> void:
	if field == null or _terrain == null or source != null:
		return
	if _task >= 0:
		rect = _merge(rect, _job["rect"])
		_cancel_job()
	var t0 := Time.get_ticks_usec()
	var changed := field.update(_terrain.document, rect)
	timings["field"] = (Time.get_ticks_usec() - t0) / 1000.0
	if changed.has_area():
		_build_mesh()


## Redoes the whole field and mesh (a probe's switch changes what a build makes).
func rebuild() -> void:
	if _terrain != null:
		_rebuild_all()


## Whether a worker update is in flight (TerraWaterView.updating; tests).
func updating() -> bool:
	return _task >= 0


## Non-blocking lockstep join (TerraWaterView.join): installs the held follow immediately when
## its worker task has completed, and returns without blocking when the worker is still running
## (WaterGrid covers live water while TerraBridge.painted_behind() is true).
func join() -> void:
	if _task < 0 or bool(_job.get("settled", false)):
		return
	if not WorkerThreadPool.is_task_completed(_task):
		return
	var t0 := Time.get_ticks_usec()
	_land_job()
	join_waits.append(Time.get_ticks_usec() - t0)


## The shared painted water material this field draws with, which the live water grid draws in too
## (TerraWaterView.grid_material); null until attached.
func grid_material() -> Material:
	return _material


## True while the new water of a settled follow is not drawn yet: its update in flight or queued,
## or its first sample's level still under the bed on the water clock (PainterWaterArrival.first_t)
## or drawn less than SHOWN_S ago, at most WAIT_CAP_MS after it landed. The stroke's preview and
## the hide of the plants standing in it wait for this (TerraBridge.water_waiting), so a release
## never draws a frame with neither the preview nor the water.
func waiting() -> bool:
	if _task >= 0 and bool(_job.get("settled", false)):
		return true
	if bool(_next.get("settled", false)):
		return true
	if Time.get_ticks_msec() - _settled_msec > WAIT_CAP_MS:
		return false
	return arrival.first_t + SHOWN_S > _clock()


## Lands the worker update in flight now (tests, probes): its result when the task has completed,
## else the same update of the same snapshot on this thread (the task is abandoned, never waited
## for); false when none was in flight.
func finish_update() -> bool:
	if _task < 0:
		return false
	if WorkerThreadPool.is_task_completed(_task):
		_land_job()
		return true
	# An input and an output of their own (the input's copies come from the job's, read-only): the
	# abandoned task still writes into its own output.
	var redo := {"doc": _job["doc"], "rect": _job["rect"]}
	var out := {}
	if _job.has("source"):
		for key: String in ["snap", "settled", "instant", "now", "sample", "seq"]:
			redo[key] = _job[key]
		redo["source"] = source.clone()
		redo["arrival"] = arrival.clone()
		_cancel_job()
		PainterWaterField._run_source_job(redo, out)
	else:
		redo["field"] = field.clone()
		_cancel_job()
		PainterWaterField._run_job(redo, out)
	_install_job(out.merged(redo))
	return true


## A landing of the map's derive (TerraBridge.land, settled or held; main thread, the derive idle):
## what moved since the last (TerraWaterField.take) is redone on a worker (_start_source_job), or,
## while one runs, merged into the follow that starts when it lands. A settled one (`held` false)
## times the rise of its new water (see the header); a merge of held and settled follows is settled.
## `at_once` (a history step's landing): updated on this thread and drawn in
## this frame, every sample it moved at its level (PainterWaterArrival.at_once), so a redo's water
## comes with its carve and an undo's goes with it.
func follow(
	derive: TerraDeriveFace,
	held := false,
	at_once := false,
	h2_rect := TerraWaterField.FULL_SCAN,
	wl_rect := TerraWaterField.FULL_SCAN
) -> void:
	if source == null or _terrain == null or derive == null:
		return
	var took := source.take(derive, _terrain.document, h2_rect, wl_rect)
	timings["take"] = int(took["usec"]) / 1000.0
	var rect: Rect2i = took["rect"]
	var seen := _falls
	_falls = PainterFallLanding.records(took)
	_lock_followed(TerraBridge.land_seq, rect.has_area())
	if not rect.has_area():
		return
	if at_once:
		# No pour either: the fall is back whole, as the undo took it whole.
		_land_now(took["snap"], _merge(rect, _next.get("rect", Rect2i())), true)
		return
	# A held landing that brings a new fall (or moves a forming one) draws in its own frame.
	if held and (_falls.size() > seen.size() or source.get("fall_forming") == true):
		PainterFallLanding.landed(_map, _material, _falls, seen)
		# A live stroke's landing: the Joiner installs the worker's job in the same frame, so the
		# main thread does not run it whole (_forming_joined).
		if not _forming_joined():
			_land_now(took["snap"], _merge(rect, _next.get("rect", Rect2i())))
			return
	if held:
		_lock_before_held()  # Lockstep: the Joiner lands this one in its frame.
	if _task >= 0:
		var merged_snap := TerraWaterField.merge_snap(_next.get("snap", {}), took["snap"])
		_next = {
			"snap": merged_snap,
			"rect": _merge(rect, _next.get("rect", Rect2i())),
			"settled": not held or bool(_next.get("settled", false)),
			"sample": TerraBridge.landing_sample,
		}
		return
	# Live water: the pointer frame this water shows (TerraBridge's pen-to-pixel log).
	_start_source_job(took["snap"], rect, not held, TerraBridge.landing_sample)


## The held follow whose derive brings a new fall: updated on this thread,
## the job in flight landed first, so the carve and the live grid (TerraBridge.land, this frame)
## and the curtain and foot pool show in one frame; on the worker the grid would draw a jagged pool
## with no curtain for a frame or two.
## `at_once`: a history step's (follow()).
func _land_now(snap: Dictionary, rect: Rect2i, at_once := false) -> void:
	var queued_snap: Dictionary = _next.get("snap", {})
	_next = {}
	if _task >= 0:
		_land_job()
	if not queued_snap.is_empty():
		snap = TerraWaterField.merge_snap(queued_snap, snap)
	_start_source_job(snap, rect, false, TerraBridge.landing_sample, at_once)
	finish_update()


func _rebuild_all() -> void:
	_cancel_job()
	if _session != null:
		_rebuild_source()
		return
	var doc := _terrain.document
	var t0 := Time.get_ticks_usec()
	field = WaterField.build(doc)
	timings["field"] = (Time.get_ticks_usec() - t0) / 1000.0
	_remember(doc)
	_build_mesh()


## The mesh of the field's current state, replacing the node's.
func _build_mesh() -> void:
	var t0 := Time.get_ticks_usec()
	var built := WaterFieldMesh.build(field)
	if not _install_mesh(built, t0):
		_clear_flow()
		flow_revision += 1
		field_updated.emit()
		return
	var t1 := Time.get_ticks_usec()
	_pack.take(PainterWaterPack.pack(field, DEPTH_FLOOR), field, _material, true)
	_sync_document_flow(_terrain.document)
	flow_revision += 1
	field_updated.emit()
	timings["textures"] = (Time.get_ticks_usec() - t1) / 1000.0


## Synchronizes document-mode flow bytes (RGBA8 Bridson obstacle-wrapped when obstacles exist, else
## the document's RG8 flow) onto water_flow_map and flow_bytes for debris advection.
func _sync_document_flow(doc: MapDocument) -> void:
	if doc == null or not WaterFlowBaker.has_river(doc):
		_clear_flow()
		return
	var obs := WaterFlowBaker.collect_obstacles(doc)
	if not obs.is_empty():
		var sz := WaterFlowBaker.resolution_for(doc.extent_m())
		var rgba := WaterFlowBaker.bake_rgba8(doc, sz)
		if rgba.size() == sz.x * sz.y * 4:
			flow_bytes = rgba
			flow_size = sz
			_upload_flow(WaterFlowBaker.to_image(rgba, sz), true)
			if node != null:
				node.set_instance_shader_parameter(WaterGlbUtils.FLOW_PRESENT_PARAM, true)
			return
	if not doc.water_flow.is_empty() and doc.water_flow_size.x > 0 and doc.water_flow_size.y > 0:
		flow_bytes = doc.water_flow
		flow_size = doc.water_flow_size
		_upload_flow(WaterFlowBaker.to_image(doc.water_flow, doc.water_flow_size), false)
		if node != null:
			node.set_instance_shader_parameter(WaterGlbUtils.FLOW_PRESENT_PARAM, true)
	else:
		_clear_flow()


## Puts `built` (WaterFieldMesh.build of the field) on the node; `t0` is when its build started.
## False, freeing the node, when the field holds no water.
func _install_mesh(built: Dictionary, t0: int) -> bool:
	counts = {"vertices": built.vertices, "triangles": built.triangles}
	var mesh := WaterFieldMesh.to_mesh(built, _material)
	if mesh == null:
		_free_node()
		return false
	var aabb: AABB = built.aabb
	mesh.custom_aabb = aabb.grow(MARGIN_M)
	if node == null:
		node = MeshInstance3D.new()
		node.name = WaterFieldMesh.MESH_NAME
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.set_meta(Constants.BOUNDS_EXEMPT_META, true)
		_map.add_child(node)
	node.set_instance_shader_parameter(
		WaterGlbUtils.FLOW_PRESENT_PARAM, not _terrain.document.water_flow.is_empty()
	)
	node.mesh = mesh
	timings["mesh"] = (Time.get_ticks_usec() - t0) / 1000.0
	return true


func _free_node() -> void:
	if _tiles != null:
		_tiles.free_all()
		node = null
		return
	if node != null and is_instance_valid(node):
		node.get_parent().remove_child(node)
		node.free()
	node = null


## The old surface shows only while the field does not draw it.
func _apply_visibility() -> void:
	if _water != null and is_instance_valid(_water):
		var old := _water.get_mesh_instance()
		if old != null:
			old.visible = node == null


func _on_water_refreshed() -> void:
	if source != null:
		# The derive's landings redo the field (follow); AuthoredWater's rebuilt surface stays hidden.
		_apply_visibility()
		return
	if field == null:
		return
	var doc := _terrain.document
	var rect := _changed_rect(doc)
	_remember(doc)
	if rect.has_area():
		if _dirty.has_area():
			# A ground flush still waiting is redone with this rect (its callback finds nothing).
			rect = _merge(rect, _dirty)
			_dirty = Rect2i()
		_redo(rect)
	_apply_visibility()


## The sample rect a water edit changed: the changed bodies' areas as they were (kept in _rects)
## and as they are, and the pond mask's changed samples' bodies. Empty when nothing changed.
func _changed_rect(doc: MapDocument) -> Rect2i:
	var ids := {}
	var now := {}
	for body in doc.water_bodies:
		now[body.id] = body
		if not _signatures.has(body.id) or _signatures[body.id] != _signature(body):
			ids[body.id] = true
	for id: int in _signatures:
		if not now.has(id):
			ids[id] = true
	var mask := doc.pond_mask
	if mask != _pond_mask:
		var same := mask.size() == _pond_mask.size()
		for i in mask.size():
			var was := _pond_mask[i] if same else 0
			if mask[i] != was:
				ids[int(mask[i])] = true
				ids[int(was)] = true
	var rect := Rect2i()
	var bodies: Array[WaterBody] = []
	for id: int in ids:
		if _rects.has(id):
			rect = _merge(rect, _rects[id])
		if now.has(id):
			bodies.append(now[id])
	if not bodies.is_empty():
		rect = _merge(rect, WaterField.rect_of_bodies(doc, bodies))
	return rect


## Notes each body's signature, the area it covers and the pond mask, for the next edit.
func _remember(doc: MapDocument) -> void:
	_signatures.clear()
	_rects.clear()
	for body in doc.water_bodies:
		_signatures[body.id] = _signature(body)
		var one: Array[WaterBody] = [body]
		_rects[body.id] = WaterField.rect_of_bodies(doc, one)
	_pond_mask = doc.pond_mask.duplicate()


static func _signature(body: WaterBody) -> int:
	return [body.kind, body.depth, body.level_m, body.speed, body.points, body.half_widths].hash()


static func _merge(a: Rect2i, b: Rect2i) -> Rect2i:
	if not a.has_area():
		return b
	if not b.has_area():
		return a
	return a.merge(b)


func _on_ground_edited(sample_rect: Rect2i) -> void:
	if field == null or source != null or not sample_rect.has_area():
		return
	var near := sample_rect.grow(GROUND_REACH).intersection(Rect2i(Vector2i.ZERO, field.size))
	if not _has_water(near):
		# Nothing to redo, but the field's ground copy follows: a later update near here reads it.
		_take_ground(field, _terrain.document, near)
		if _task >= 0:
			_job_takes = _merge(_job_takes, near)
		return
	_dirty = _merge(_dirty, sample_rect.grow(WaterField.RING_MARGIN))
	var frame := Engine.get_process_frames()
	_dirty_last = frame
	if not _flush_queued:
		_flush_queued = true
		_dirty_since = frame
		_queue_flush()


## Takes `doc`'s heights into `f`'s copy of the ground over `rect` (inside the grid) without
## redoing anything: an edit away from water, whose samples a later update reads as unchanged
## inputs, so the field stays what a full build gives. A rect over an eighth of the grid takes the
## whole copy (one array copy beats the per-sample loop).
static func _take_ground(f: WaterField, doc: MapDocument, rect: Rect2i) -> void:
	var heights := doc.heights
	if heights.size() != f.ground.size():
		return
	if rect.get_area() * 8 > heights.size():
		f.ground = heights.duplicate()
		return
	var ground := f.ground
	for z in range(rect.position.y, rect.end.y):
		var row := z * f.size.x
		for i in range(row + rect.position.x, row + rect.end.x):
			ground[i] = heights[i]
	f.ground = ground


func _queue_flush() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null:
		tree.process_frame.connect(_flush_dirty, CONNECT_ONE_SHOT)


## Redoes the merged rect once the edits pause: a frame with no ground edit since the last one, or
## FLUSH_WAIT frames after the first. A water landing edits the ground three frames running (the
## carve, the settle, the dressing refresh), each frame already holding the zone maps' update;
## one flush after them replaces three in those frames.
##
## While a sculpt stroke is held (AuthoredTerrain.stroke_held) the update runs on a worker over a
## snapshot and lands a few frames later (_start_job); the next one waits for it. The stroke's end
## edits its whole rect once more (settle_heights), and that flush, not held, runs here once the job
## in flight has landed, so what lands after the stroke is the synchronous result.
func _flush_dirty() -> void:
	var frame := Engine.get_process_frames()
	var held := _held()
	# A job in flight lands first (a frame or two), held or not: the stroke's end then redoes only
	# what changed since, instead of dropping the job and redoing its rect too.
	if (frame - _dirty_last < 2 and frame - _dirty_since < FLUSH_WAIT) or _task >= 0:
		_queue_flush()
		return
	_flush_queued = false
	var rect := _dirty
	_dirty = Rect2i()
	if field == null or not rect.has_area():
		return
	# A water landing's ground edits arrive with its bodies already in the document: redo their rect
	# here too, so the refreshed signal of the swap that follows finds nothing left to redo.
	var doc := _terrain.document
	var bodies := _changed_rect(doc)
	if bodies.has_area():
		rect = _merge(rect, bodies)
		_remember(doc)
	if held:
		_start_job(rect)
	else:
		_redo(rect)


## Redoes `rect` now when it holds fewer than ASYNC_SAMPLES samples, else on a worker like a held
## stroke's flush (a job in flight is dropped and its rect redone with this one).
func _redo(rect: Rect2i) -> void:
	if rect.get_area() < ASYNC_SAMPLES:
		update_rect(rect)
		return
	if _task >= 0:
		rect = _merge(rect, _job["rect"])
		_cancel_job()
	_start_job(rect)


func _held() -> bool:
	return _terrain != null and is_instance_valid(_terrain) and _terrain.stroke_held


## Starts the update of `rect` on a worker: a clone of the field (WaterField.clone) over a snapshot
## of the document (_snapshot; the water bodies are shared, and a held sculpt stroke never edits
## them), polled once a frame until it lands.
func _start_job(rect: Rect2i) -> void:
	var doc := _terrain.document
	_job = {"doc": _snapshot(doc), "rect": rect, "field": field.clone()}
	_job_takes = Rect2i()
	_launch(PainterWaterField._run_job, "PainterWaterField.update")


## Puts `run` (a worker half, the script's static function: the task never calls into this object,
## which may be freed first) on a worker over `_job`, frozen read-only first, with a fresh output
## `_out`, polled once a frame until it lands. The task gets its own shallow copy of the input: a
## read of a read-only dictionary goes through its one shared scratch slot, so two threads must
## never read the same one.
func _launch(run: Callable, label: String) -> void:
	_job.make_read_only()
	_out = {}
	_task = WorkerThreadPool.add_task(run.bind(_job.duplicate(), _out), true, label)
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null and not tree.process_frame.is_connected(_poll_job):
		tree.process_frame.connect(_poll_job)


## What WaterField.update() reads of `doc` (the grid, the heights, the pond mask, the water bodies
## and the seed), copied: packed arrays copy-on-write, so a later edit never reaches the copy.
## Nothing else is shared, so a stroke's edits of the scatter rows meanwhile copy nothing.
static func _snapshot(doc: MapDocument) -> MapDocument:
	var s := MapDocument.new()
	s.map_seed = doc.map_seed
	s.size_cells = doc.size_cells
	s.cell_size_m = doc.cell_size_m
	s.sample_spacing_m = doc.sample_spacing_m
	s.tier_height_m = doc.tier_height_m
	s.heights = doc.heights.duplicate()
	s.pond_mask = doc.pond_mask.duplicate()
	# Copies (a few bodies, cheap): a water edit or its undo lands while a release's job runs.
	var bodies: Array[WaterBody] = []
	for body in doc.water_bodies:
		bodies.append(body.copy())
	s.water_bodies = bodies
	return s


## The worker's half: the update of `job`'s field clone, then the mesh arrays and the texture images
## of the result, into `out` (any thread; it reads only `job` and writes only `out` and the clone).
static func _run_job(job: Dictionary, out: Dictionary) -> void:
	var f: WaterField = job["field"]
	var t0 := Time.get_ticks_usec()
	var changed := f.update(job["doc"], job["rect"])
	out["ms"] = (Time.get_ticks_usec() - t0) / 1000.0
	out["changed"] = changed
	if changed.has_area():
		out["built"] = WaterFieldMesh.build(f)
		out["images"] = PainterWaterPack.pack(f, DEPTH_FLOOR)


func _poll_job() -> void:
	if _task >= 0 and not WorkerThreadPool.is_task_completed(_task):
		return
	_unwatch_job()
	if _task >= 0:
		_land_job()


func _unwatch_job() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null and tree.process_frame.is_connected(_poll_job):
		tree.process_frame.disconnect(_poll_job)


## Lands the completed job (the wait returns at once: callers check first).
func _land_job() -> void:
	WorkerThreadPool.wait_for_task_completion(_task)
	# The task has completed: its output is this thread's now (merged into a writable copy).
	var job := _out.merged(_job)
	_task = -1
	_job = {}
	_out = {}
	_unwatch_job()
	_install_job(job)


## Takes `job`'s field as the field (the edits away from water made meanwhile taken again on it)
## and its mesh and textures when the update changed anything.
func _install_job(job: Dictionary) -> void:
	if job.has("source"):
		_install_source_job(job)
		return
	field = job["field"]
	if _job_takes.has_area():
		_take_ground(field, _terrain.document, _job_takes)
	_job_takes = Rect2i()
	timings["field"] = job["ms"]
	var changed: Rect2i = job["changed"]
	if not changed.has_area():
		return
	var t0 := Time.get_ticks_usec()
	var drawn := _install_mesh(job["built"], t0)
	var t1 := Time.get_ticks_usec()
	_pack.take(job["images"], field, _material, drawn)
	if drawn:
		_sync_document_flow(_terrain.document)
	else:
		_clear_flow()
	flow_revision += 1
	field_updated.emit()
	timings["textures"] = (Time.get_ticks_usec() - t1) / 1000.0
	_apply_visibility()


## Drops the job in flight, if any, without waiting for it; its task is reaped once it completes.
func _cancel_job() -> void:
	_unwatch_job()
	if _task >= 0:
		_abandon(_task)
	_task = -1
	_job = {}
	_out = {}
	_job_takes = Rect2i()


## The whole field from the session's settled derive, on this thread (the attach, rebuild()); an
## empty one while the session is not ready, which its first landing (follow) fills whole.
func _rebuild_source() -> void:
	_next = {}
	_free_node()
	_arrival_off()
	_clear_flow()
	_pack.unbind(_material)
	_pack.clear()
	_spare_source = null
	_spare_arrival = null
	_spare_dirty = Rect2i()
	_spare_retired_frame = -1
	source = TerraWaterField.new()
	field = source.field
	if _tiles == null:
		_tiles = PainterWaterTiles.new()
	var derive: TerraDeriveFace = _session.settled_derive() if is_instance_valid(_session) else null
	if derive == null:
		return
	_session.take_water_view_changed()
	var took := source.take(derive, _terrain.document)
	var job := {
		"doc": _shape(_terrain.document, source.rivers, took["snap"]),
		"source": source,
		"snap": took["snap"],
		"rect": took["rect"],
	}
	var out := {}
	PainterWaterField._run_source_job(job, out)
	_install_source_job(out.merged(job))


## Starts the update of `rect` from `snap` (TerraWaterField.take) on a worker over a spare buffer
## (synced over `_spare_dirty` when uniquely owned and retired on an earlier frame, else cloned),
## polled once a frame until it lands (_install_source_job). Keeps exact INPUT_KEYS in `_job`.
func _start_source_job(
	snap: Dictionary, rect: Rect2i, settled: bool, sample: int, at_once := false
) -> void:
	var work_src := _acquire_worker_source()
	var work_arr := _acquire_worker_arrival()
	var doc_shape := _shape(_terrain.document, source.rivers, snap)
	if _flow_uploaded:
		(
			work_src
			. set_meta(
				&"_flow_cache",
				{
					"obs_hash": _flow_obs_hash,
					"size": flow_size,
					"river_ids": _flow_river_ids,
				}
			)
		)
	_job = {
		"snap": snap,
		"doc": doc_shape,
		"rect": rect,
		"source": work_src,
		"arrival": work_arr,
		"settled": settled,
		"instant": at_once,
		"now": _clock(),
		"sample": sample,
		"seq": TerraBridge.land_seq,
		"band": _pack.can_band(source.field.size),
	}
	_job_takes = Rect2i()
	_launch(PainterWaterField._run_source_job, "PainterWaterField.follow")


func _acquire_worker_source() -> TerraWaterField:
	var frame := Engine.get_process_frames()
	if (
		_spare_source != null
		and _spare_retired_frame < frame
		and _spare_source.field.size == source.field.size
		and _spare_source.flow.size() == source.flow.size()
		and _spare_source.get_reference_count() == 1
		and _spare_source.field.get_reference_count() == 1
		and WaterBodiesNative.tile_merge_active()
	):
		var s := _spare_source
		_spare_source = null
		s.rivers = source.rivers
		s._records = source._records
		s._falls = source._falls
		s._form_hold = source._form_hold
		s.fall_forming = source.fall_forming
		s.timings = source.timings.duplicate()
		s.set_meta(&"_sync_from", source)
		s.set_meta(&"_sync_rect", _spare_dirty)
		return s
	return source.clone()


func _acquire_worker_arrival() -> PainterWaterArrival:
	var frame := Engine.get_process_frames()
	if (
		_spare_arrival != null
		and _spare_retired_frame < frame
		and _spare_arrival.size == arrival.size
		and _spare_arrival.data.size() == arrival.data.size()
		and _spare_arrival.get_reference_count() == 1
		and WaterBodiesNative.tile_merge_active()
	):
		var a := _spare_arrival
		_spare_arrival = null
		a.end_t = arrival.end_t
		a.first_t = arrival.first_t
		a.ghosts = arrival.ghosts.duplicate()
		a.base_t = arrival.base_t
		a.set_meta(&"_sync_from", arrival)
		a.set_meta(&"_sync_rect", _spare_dirty.grow(1))
		return a
	return arrival.clone()


## The worker's half of a follow (any thread; it reads only `job` and writes only `out` and the
## job's buffers): syncs spare buffer over dirty rect when reused, runs the source's update, then
## builds touched tile meshes, sparse RGBA16F field/arrival tiles, and capped (<= 512) live flow.
static func _run_source_job(job: Dictionary, out: Dictionary) -> void:
	var src: TerraWaterField = job["source"]
	var arr: PainterWaterArrival = job.get("arrival")
	var flow_cache: Dictionary = (
		src.get_meta(&"_flow_cache") if src.has_meta(&"_flow_cache") else {}
	)
	if src.has_meta(&"_flow_cache"):
		src.remove_meta(&"_flow_cache")
	var t0 := Time.get_ticks_usec()
	var old_depth := PackedFloat32Array()
	var old_ew := PackedFloat32Array()
	if src.has_meta(&"_sync_from"):
		var prev_src: TerraWaterField = src.get_meta(&"_sync_from")
		var sync_rect: Rect2i = src.get_meta(&"_sync_rect")
		src.remove_meta(&"_sync_from")
		src.remove_meta(&"_sync_rect")
		if sync_rect.has_area():
			src.field.sync_rect_from(prev_src.field, sync_rect)
			WaterBodiesNative.copy_field_rect(prev_src.flow, src.flow, src.field.size, sync_rect, 2)
			WaterBodiesNative.copy_field_rect(
				prev_src._work_wl, src._work_wl, src.field.size, sync_rect, 1
			)
		old_depth = prev_src.field.depth
		old_ew = prev_src.field.ew
	elif not bool(job.get("instant", false)):
		old_depth = src.field.depth.duplicate()
		old_ew = src.field.ew.duplicate()
	if arr != null and arr.has_meta(&"_sync_from"):
		var prev_arr: PainterWaterArrival = arr.get_meta(&"_sync_from")
		var arr_sync: Rect2i = arr.get_meta(&"_sync_rect")
		arr.remove_meta(&"_sync_from")
		arr.remove_meta(&"_sync_rect")
		if arr_sync.has_area() and arr.size.x > 0 and arr.size.y > 0:
			WaterBodiesNative.copy_field_rect(prev_arr.data, arr.data, arr.size, arr_sync, 2)
	var changed := src.update_from(job["snap"], job["doc"], job["rect"])
	var t1 := Time.get_ticks_usec()
	out["ms"] = (t1 - t0) / 1000.0
	out["changed"] = changed
	out["sync_rect"] = _sync_rect_of(changed, job["rect"], job["snap"], src.field.size)
	if not changed.has_area():
		return
	var now := float(job.get("now", 0.0))
	var arr_moved := false
	if arr != null:
		var was_playing := arr.playing(now)
		var had_arrival := arr.end_t != PainterWaterArrival.NONE_T
		arr_moved = was_playing
		if job.get("instant", false):
			arr_moved = arr.at_once(src.field.size, changed) or arr_moved
		elif job.get("settled", false):
			arr_moved = arr.arrive(old_depth, old_ew, src.field, changed, now) > 0 or arr_moved
		else:
			arr_moved = arr.hold(old_depth, old_ew, src.field, changed, now) or arr_moved
		if arr_moved and (not had_arrival or absf(now - arr.base_t) > 512.0):
			arr.base_t = floorf(now)
		out["arrival_ms"] = (Time.get_ticks_usec() - t1) / 1000.0
	t1 = Time.get_ticks_usec()
	# Water going out stays drawn while it sinks: ghosts patched in, then out.
	var saved := arr.patch(src.field) if arr != null else {}
	var reach := arr.reach(changed) if arr != null else changed
	var tiles := PainterWaterTiles.tiles_of(src.field, reach)
	out["tiles"] = tiles
	out["built"] = WaterFieldNative.mesh_tiles(WaterFieldNative.instance(), src.field, tiles)
	var t2 := Time.get_ticks_usec()
	# Dirty tiles only: the tiles the change reaches, grown by one for ghost neighbors.
	var band := reach.grow(1) if job.get("band", false) else Rect2i()
	out["images"] = PainterWaterPack.pack(src.field, DEPTH_FLOOR, band)
	if arr != null and arr_moved:
		var is_whole_pack := not bool(job.get("band", false))
		var arr_rect := Rect2i() if is_whole_pack else reach.grow(1)
		var target_tiles: Variant = null
		if is_whole_pack:
			var active_tiles: Array[Vector2i] = []
			active_tiles.assign((out["images"]["tiles"] as Dictionary).keys())
			target_tiles = active_tiles
		out["arrival_tiles"] = PainterWaterPack.pack_arrival(
			arr, arr_rect, arr.base_t, target_tiles
		)
	var has_flow := (
		not src.rivers.is_empty() and src.flow.size() == src.field.size.x * src.field.size.y * 2
	)
	out["has_flow"] = has_flow
	if has_flow:
		_pack_live_flow(src, job.get("doc"), changed, flow_cache, out)
	PainterWaterArrival.restore(src.field, saved)
	var t3 := Time.get_ticks_usec()
	out["worker_ms"] = {
		"update": out["ms"],
		"arrival": out.get("arrival_ms", 0.0),
		"tiles": (t2 - t1) / 1000.0,
		"pack": (t3 - t2) / 1000.0,
		"u_tables": src.timings.get("tables", 0.0),
		"u_fill": src.timings.get("fill", 0.0),
		"u_derive": src.timings.get("derive", 0.0),
		"u_shore": src.timings.get("shore", 0.0),
		"start_us": t0,
		"end_us": t3,
	}


static func _sync_rect_of(
	changed: Rect2i, req_rect: Rect2i, snap: Dictionary, grid_size: Vector2i
) -> Rect2i:
	var r := _merge(changed, req_rect)
	for p: Dictionary in snap.get("patches", []):
		if p.has("h_rect"):
			r = _merge(r, p["h_rect"])
		if p.has("wl_rect"):
			r = _merge(r, p["wl_rect"])
	if not r.has_area():
		return Rect2i()
	return r.grow(1).intersection(Rect2i(Vector2i.ZERO, grid_size))


static func _river_ids_of(rivers: Array[Dictionary]) -> PackedInt32Array:
	var ids := PackedInt32Array()
	ids.resize(rivers.size())
	for k in rivers.size():
		ids[k] = int(rivers[k].get("id", 0))
	return ids


static func _rivers_meet_rect(rivers: Array[Dictionary], f: WaterField, rect: Rect2i) -> bool:
	var changed_world := Rect2(
		f.origin + Vector2(rect.position) * f.step, Vector2(rect.size) * f.step
	)
	for r: Dictionary in rivers:
		var pts: PackedVector2Array = r.get("points", PackedVector2Array())
		if pts.is_empty():
			continue
		var lo := pts[0]
		var hi := pts[0]
		for p in pts:
			lo = lo.min(p)
			hi = hi.max(p)
		var pad := float(r.get("hw", 2.0)) + WaterGeometry.RIVER_BANK_M + 10.0
		var box := Rect2(lo - Vector2(pad, pad), (hi - lo) + Vector2(pad * 2.0, pad * 2.0))
		if box.intersects(changed_world, true):
			return true
	return false


static func _pack_live_flow(
	src: TerraWaterField,
	doc_shape: Variant,
	changed: Rect2i,
	flow_cache: Dictionary,
	out: Dictionary
) -> void:
	var obs := PackedFloat32Array()
	if doc_shape is MapDocument and (doc_shape as MapDocument).has_meta(&"flow_obstacles"):
		obs = (doc_shape as MapDocument).get_meta(&"flow_obstacles") as PackedFloat32Array
	var obs_hash := hash(obs)
	var river_ids := _river_ids_of(src.rivers)
	var target_sz := WaterFlowBaker.live_flow_size(src.field.size)
	out["flow_obs_hash"] = obs_hash
	out["flow_river_ids"] = river_ids
	if (
		not flow_cache.is_empty()
		and int(flow_cache.get("obs_hash", -1)) == obs_hash
		and Vector2i(flow_cache.get("size", Vector2i.ZERO)) == target_sz
		and (flow_cache.get("river_ids", PackedInt32Array()) as PackedInt32Array) == river_ids
		and not _rivers_meet_rect(src.rivers, src.field, changed)
	):
		out["flow_unchanged"] = true
		return
	var rg_bytes := src.flow
	var f_origin := src.field.origin
	var f_step := src.field.step
	var f_shore := src.field.shore
	if target_sz != src.field.size:
		rg_bytes = WaterFlowBaker.downsample_flow_rg8(src.flow, src.field.size, target_sz)
		var span := Vector2(src.field.size.x - 1, src.field.size.y - 1) * src.field.step
		f_step = span / Vector2(target_sz)
		f_origin = src.field.origin + f_step * 0.5
		if not obs.is_empty():
			f_shore = WaterFlowBaker.downsample_shore_sdf(
				src.field.shore, src.field.size, target_sz
			)
	if not obs.is_empty():
		var wrapped := WaterFlowBaker.wrap_flow_rgba8(
			rg_bytes, target_sz, f_origin, f_step, obs, f_shore
		)
		if wrapped.size() == target_sz.x * target_sz.y * 4:
			out["flow_bytes"] = wrapped
			out["flow_size"] = target_sz
			out["flow_image"] = WaterFlowBaker.to_image(wrapped, target_sz)
			out["flow_has_obstacles"] = true
			return
	out["flow_bytes"] = rg_bytes
	out["flow_size"] = target_sz
	out["flow_image"] = WaterFlowBaker.to_image(rg_bytes, target_sz)
	out["flow_has_obstacles"] = false


## Takes a follow's source and field, puts the touched tiles' meshes on their nodes and uploads the
## textures; then starts the follow that waited for it, if any.
func _install_source_job(job: Dictionary) -> void:
	var prev := source
	var prev_arr := arrival
	source = job["source"]
	if prev != null and prev != source:
		source.keep_take_base(prev)
		_spare_source = prev
	field = source.field
	if job.has("arrival"):
		arrival = job["arrival"]
		if prev_arr != null and prev_arr != arrival:
			_spare_arrival = prev_arr
	var sync_rect: Rect2i = job.get("sync_rect", job.get("changed", Rect2i()))
	if prev != null and prev != source:
		_spare_dirty = sync_rect
		_spare_retired_frame = Engine.get_process_frames()
	if bool(job.get("settled", false)):
		_settled_msec = Time.get_ticks_msec()
	landings += 1
	timings["field"] = job["ms"]
	timings["worker"] = job.get("worker_ms", {})
	var changed: Rect2i = job["changed"]
	if changed.has_area():
		var t0 := Time.get_ticks_usec()
		var has_flow := bool(job.get("has_flow", not source.rivers.is_empty()))
		var any := _tiles.install(_map, job["tiles"], job["built"], _material, has_flow, MARGIN_M)
		node = _tiles.holder if any else null
		counts = {"vertices": _tiles.vertices, "triangles": _tiles.triangles}
		timings["mesh"] = (Time.get_ticks_usec() - t0) / 1000.0
		var t1 := Time.get_ticks_usec()
		_pack.take(job["images"], field, _material, any)
		if any:
			if job.has("arrival_tiles"):
				_upload_arrival(job["arrival_tiles"])
			if has_flow:
				if not bool(job.get("flow_unchanged", false)) and job.has("flow_image"):
					flow_bytes = job.get("flow_bytes", PackedByteArray())
					flow_size = job.get("flow_size", field.size)
					_upload_flow(job["flow_image"], bool(job.get("flow_has_obstacles", false)))
					_flow_uploaded = true
					_flow_obs_hash = int(job.get("flow_obs_hash", 0))
					_flow_river_ids = job.get("flow_river_ids", PackedInt32Array())
			else:
				_clear_flow()
		else:
			_clear_flow()
		flow_revision += 1
		field_updated.emit()
		timings["textures"] = (Time.get_ticks_usec() - t1) / 1000.0
	_apply_visibility()
	TerraBridge.note("water", int(job.get("sample", -1)))
	if not _next.is_empty() and _task < 0:
		var next := _next
		_next = {}
		_start_source_job(
			next["snap"],
			next["rect"],
			bool(next.get("settled", false)),
			int(next.get("sample", -1)),
		)
	_lock_installed(int(job.get("seq", -1)))


## Uploads live RG8 or RGBA8 obstacle-wrapped flow directly onto water_flow_map so river edits
## animate immediately and analytical rock/pier bow-wave + V-wake foam activates when obstacles
## are present.
func _upload_flow(img: Image, has_obstacles: bool = false) -> void:
	if not (_material is ShaderMaterial):
		return
	var sm := _material as ShaderMaterial
	_tex_flow = PainterWaterPack.fill(_tex_flow, img)
	_tex_flow.set_meta(WaterGlbUtils.FLOW_OBSTACLES_META, has_obstacles)
	sm.set_shader_parameter(WaterGlbUtils.FLOW_MAP_PARAM, _tex_flow)
	sm.set_shader_parameter(WaterGlbUtils.FLOW_HAS_OBSTACLES_PARAM, has_obstacles)


## Releases the live flow texture from water_flow_map only when this field still owns it (leaving
## any GLB plane's flow map untouched).
func _clear_flow() -> void:
	if _tex_flow != null and _material is ShaderMaterial:
		var sm := _material as ShaderMaterial
		if sm.get_shader_parameter(WaterGlbUtils.FLOW_MAP_PARAM) == _tex_flow:
			sm.set_shader_parameter(WaterGlbUtils.FLOW_MAP_PARAM, null)
			sm.set_shader_parameter(WaterGlbUtils.FLOW_HAS_OBSTACLES_PARAM, false)
	_tex_flow = null
	_flow_uploaded = false
	_flow_obs_hash = 0
	_flow_river_ids = PackedInt32Array()
	flow_bytes = PackedByteArray()
	flow_size = Vector2i.ZERO


## The arrival's sparse RGBA16F tile pool on the material (fld_arr) and its switch on (arr_on).
func _upload_arrival(packed_arr: Dictionary) -> void:
	_pack.take_arrival(packed_arr, arrival.end_t, _material, arrival)


## No arrival drawn (a rebuild, the detach): the shader skips its fetch.
func _arrival_off() -> void:
	arrival = PainterWaterArrival.new()
	if _material is ShaderMaterial:
		(_material as ShaderMaterial).set_shader_parameter(&"arr_on", false)


## The water clock the shader's arrival reads (PainterWater.CLOCK_UNIFORM on the material; 0
## before PainterWater has set it).
func _clock() -> float:
	if not (_material is ShaderMaterial):
		return 0.0
	var v: Variant = (_material as ShaderMaterial).get_shader_parameter(PainterWater.CLOCK_UNIFORM)
	return float(v) if v != null else 0.0


## What TerraWaterField.update_from and Bridson flow wrapping read of `doc`: its grid's shape plus
## a flat copy of static river obstacles filtered to active rivers (never shared with main thread).
static func _shape(
	doc: MapDocument, rivers: Array[Dictionary] = [], snap: Dictionary = {}
) -> MapDocument:
	var s := MapDocument.new()
	s.size_cells = doc.size_cells
	s.cell_size_m = doc.cell_size_m
	s.sample_spacing_m = doc.sample_spacing_m
	var region := Rect2()
	var has_region := false
	for r: Dictionary in rivers:
		var pts: PackedVector2Array = r.get("points", PackedVector2Array())
		if pts.is_empty():
			continue
		var lo := pts[0]
		var hi := pts[0]
		for p in pts:
			lo = lo.min(p)
			hi = hi.max(p)
		var pad := float(r.get("hw", 2.0)) + WaterGeometry.RIVER_BANK_M + 10.0
		var box := Rect2(lo - Vector2(pad, pad), (hi - lo) + Vector2(pad * 2.0, pad * 2.0))
		region = box if not has_region else region.merge(box)
		has_region = true
	for r: Dictionary in (snap.get("records", {}) as Dictionary).get("rivers", []):
		var raw: PackedFloat32Array = r.get("pts", PackedFloat32Array())
		if raw.size() < 2:
			continue
		var lo := Vector2(raw[0], raw[1])
		var hi := lo
		for k in range(2, raw.size() - 1, 2):
			var p := Vector2(raw[k], raw[k + 1])
			lo = lo.min(p)
			hi = hi.max(p)
		var pad := float(r.get("hw", 2.0)) + WaterGeometry.RIVER_BANK_M + 10.0
		var box := Rect2(lo - Vector2(pad, pad), (hi - lo) + Vector2(pad * 2.0, pad * 2.0))
		region = box if not has_region else region.merge(box)
		has_region = true
	for box in WaterFlowBaker.river_bounds(doc, 10.0):
		region = box if not has_region else region.merge(box)
		has_region = true
	var obs := WaterFlowBaker.collect_obstacles(doc, region) if has_region else PackedFloat32Array()
	if not obs.is_empty():
		s.set_meta(&"flow_obstacles", obs)
	return s


static func _abandon(task: int) -> void:
	_abandoned.append(task)
	_reap()
	var tree := Engine.get_main_loop() as SceneTree
	if not _abandoned.is_empty() and tree != null:
		if not tree.process_frame.is_connected(PainterWaterField._reap):
			tree.process_frame.connect(PainterWaterField._reap)


## True when a held forming fall's follow goes to the worker and is joined (a live stroke's
## landing: only those are joined): its job lands in the frame its carve does.
static func _forming_joined() -> bool:
	return TerraBridge.landing_sample >= 0


## The lockstep's note that a follow of landing `seq` begins; `moved` false when it redoes nothing.
func _lock_followed(seq: int, moved: bool) -> void:
	_lock_tail = seq
	if not moved and _task < 0 and _next.is_empty():
		TerraBridge.water_seq = seq


## Non-blocking drain before a held follow: lands a completed job immediately, and never blocks
## on an unfinished worker (letting follow() coalesce into `_next` instead of stalling main thread).
func _lock_before_held() -> void:
	if _task >= 0 and WorkerThreadPool.is_task_completed(_task):
		_land_job()


## A job of landing `seq` installed: the field equals that landing, or the newest one when nothing
## is queued behind it.
func _lock_installed(seq: int) -> void:
	if _next.is_empty() and _task < 0:
		seq = maxi(seq, _lock_tail)
	if seq >= 0:
		TerraBridge.water_seq = seq


## How many dropped tasks wait to be reaped (tests).
static func abandoned_count() -> int:
	return _abandoned.size()


static func _reap() -> void:
	var left := PackedInt64Array()
	for task in _abandoned:
		if WorkerThreadPool.is_task_completed(task):
			WorkerThreadPool.wait_for_task_completion(task)
		else:
			left.append(task)
	_abandoned = left
	var tree := Engine.get_main_loop() as SceneTree
	if (
		left.is_empty()
		and tree != null
		and tree.process_frame.is_connected(PainterWaterField._reap)
	):
		tree.process_frame.disconnect(PainterWaterField._reap)


## Whether any sample of `rect` holds water (the surface's height is set).
func _has_water(rect: Rect2i) -> bool:
	for z in range(rect.position.y, rect.end.y):
		var row := z * field.size.x
		for x in range(rect.position.x, rect.end.x):
			if field.w[row + x] != WaterGeometry.DRY:
				return true
	return false
