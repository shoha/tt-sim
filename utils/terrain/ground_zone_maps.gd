class_name GroundZoneMaps
extends RefCounted

## The ground's zone classification for one map document, kept current per edit (the native derive
## computes the same bytes; docs/history/painter_log.md "Zone maps"): the zone map (RGBA8: r meadow
## share, g path, b rock, a shore), the char map (R8, the scorched ground's share; only when the
## document names an ash surface) and the biome zone map (RGBA8: r dry, g ash, b earth; only when
## a biome paints in one of those roles). One texel per height sample, each blurred ZONE_BLUR
## samples.
##
## The model. A texel is a pure function of two things: the PLAN, the whole-map inputs every texel
## reads alike (the grid's size, the roles' channel tables, the base surface's role, which arrays
## the document has, the dominant dry biome: plan()), and the samples within ZONE_BLUR of it (the
## blur's three taps). So an edit of the samples in a rectangle changes only the texels in that
## rectangle grown by ZONE_BLUR, and those read only the samples within ZONE_BLUR of them: update()
## recomputes that region from the samples around it and writes it into the kept images, while a
## changed plan (a new surface or biome, a dominant biome won or lost, a new size) rebuilds whole.
## The region functions are the whole build too (build() is the region of the whole grid), so a
## partial update equals the whole rebuild bit for bit (test_ground_zone_maps.gd).
##
## Textures. One ImageTexture per map, shared by every material that reads it (the ground and the
## skirt), updated in place (ImageTexture.update uploads the whole image: Godot 4.7 has no partial
## upload); a new one only when the size or format changes (another map) or a map appears.
##
## The worker build. A whole build of a 200 ft map is about 60 ms of
## GDScript (the zone map's sample loop about 36, the blur 12, the byte writes 8), which stalled
## the frame of a map's first water (its plan changes: the shore reads the dressing). build_async()
## runs the same region functions over a snapshot of the document (copies of the four sample arrays
## it reads, so later edits never reach the workers) on a WorkerThreadPool group task, one task per
## band of full-width rows (a region is the whole build over its rows, and the bands' bytes
## concatenate into the whole image's),
## and the kept images and textures stay as they were until poll() lands the result on a later
## frame. The caller keeps every edit that arrives meanwhile and updates its rect after the landing,
## so the settled maps equal a synchronous build of the document bit for bit.
##
## The main thread never blocks on a band task that has not run. Waiting for the group in
## finish(), cancel() and the predelete would last as long as every pool thread is taken (4.0 s
## measured under a 4 s hold of the pool), and on a 4-core CI runner a test that closes its map
## with the build still in flight (not landed in three frames) would stall until the job was
## killed. So a build that has not completed is abandoned, never waited for: finish() builds the
## snapshot on the main thread itself (the same functions, so the same bytes) and cancel() just
## lets go; an abandoned group is waited for, as Godot needs once per group, only after it has
## completed (_reap(), polled once a frame while any is left).
##
## The worker update. An edit's rect of ASYNC_SAMPLES or more on the
## maps' plan (a river landing's, 31 ms on the main thread) runs the same way over its rows alone
## (update_async()), and its landing blits the region into the kept images: the bytes update() would
## have written when it started.

## The zone map's blur radius in samples (no sample step of the masks reaches the screen).
const ZONE_BLUR := 1
## How far a biome's painted density pulls a sample to its role.
const BIOME_PULL := 1.5
## The share of the grid an edit's rect must cover before wants_whole() sends it to the worker
## (an update of a rect that size costs about a whole build).
const WORKER_SHARE := 0.5
## The samples (the rect grown by the blur) from which an edit's update runs on a worker
## (wants_worker(), update_async()): about 6 ms of GDScript on the main thread (a held stroke's
## every-third-frame rect, about 2100 samples, stays synchronous).
const ASYNC_SAMPLES := 4096
## The worker build's row bands, one pool task each: at least BAND_ROWS rows a band, at most
## MAX_BANDS bands (a 200 ft map: 8 bands of about 25 rows, so the build takes about an eighth of
## its single-thread time on a machine with the threads free).
const BAND_ROWS := 16
const MAX_BANDS := 8

## The group tasks let go of before they completed (cancel(), finish(), the predelete), waited for
## once each has (_reap()); process wide, since a maps object may be gone by then.
static var _abandoned := PackedInt64Array()
## Per-MapDocument tiled upload sinks (GroundGrid registers itself while attached so dirty-tile
## Texture2DArray.update_layer() replaces whole-map ImageTexture.update() without coupling utils/
## to scenes/terrain/ground_grid.gd).
static var _tiled_sinks: Dictionary = {}

## The images now (null for a map the plan has none of; zone is null before the first build).
var zone: Image = null
var char_map: Image = null
var biome: Image = null
## The region the last update() wrote (grid coordinates), the whole grid after a build (probes).
var last_rect := Rect2i()
## Whether the last call rebuilt whole (tests, probes).
var last_whole := false
## How many whole builds ran (tests, probes: a first water on a map builds once; a worker build
## counts when it lands).
var builds := 0
## How many worker builds were started (probes: the frames between a start and its landing).
var async_starts := 0
## Total sample-array bytes snapshotted by the last _start() worker job (tests/probes: verifies
## small incremental updates copy only the dirty source rect instead of 58.8 MB whole arrays).
var last_snapshot_bytes := 0
## Optional direct tiled upload sink (overrides static registry; useful in isolated unit tests).
var tiled_sink := Callable()
## Upload telemetry: whole-map ImageTexture.update() counts/bytes vs dirty-tile sink delegations.
var whole_uploads := 0
var whole_upload_bytes := 0
var tile_uploads := 0
## True leaves the water dressing's shore out of the zone map's shore channel: set while the
## ground reads the dressing live from the derive's wet tiles (GroundGrid.wet_tiles), whose
## zone_shore takes max(zone a, the tiles' blurred shore) in the frame the water lands. With the
## dressing in the map, a water that went (an undo of the map's only river) would leave the old
## shore as a pale sand sheet over the channel until the whole rebuild its changed plan needs
## landed, two frames on: a max can raise the shore, never lower it. Out of the map, the shore
## follows the tiles alone, and water coming or going does not change the plan. Part of the plan
## (_plan_of).
var wet_live := false

var _plan: Dictionary = {}
var _doc_id := 0
var _zone_texture: ImageTexture = null
var _char_texture: ImageTexture = null
var _biome_texture: ImageTexture = null
## The worker build in flight (build_async): its task id (-1 for none) and the job it fills
## ({"doc" snapshot, "plan", then "zone", "char", "biome"}; only the worker touches it until the
## task completes).
var _task := -1
var _job: Dictionary = {}


## Registers a tiled upload sink `sink(zone, char_map, biome, dirty_rect)` for `doc` (GroundGrid).
static func register_tiled_sink(doc: MapDocument, sink: Callable) -> void:
	if doc != null and sink.is_valid():
		_tiled_sinks[doc.get_instance_id()] = sink


## Unregisters a tiled upload sink for `doc_id` if owned by `owner` (or unconditionally if null).
static func unregister_tiled_sink(doc_id: int, owner: Object = null) -> void:
	if not _tiled_sinks.has(doc_id):
		return
	var cur: Callable = _tiled_sinks[doc_id]
	if owner == null or cur.get_object() == owner:
		_tiled_sinks.erase(doc_id)


## Rebuilds every map of `doc` whole and uploads them (a worker build in flight is dropped: this
## one is newer). `keep_doc` preserves `_doc_id` when rebuilding from a worker snapshot (finish()).
func build(doc: MapDocument, plan_now: Dictionary = {}, keep_doc := false) -> void:
	cancel()
	if not keep_doc:
		_doc_id = doc.get_instance_id()
	var p := plan_now if not plan_now.is_empty() else _plan_of(doc)
	var grid := Rect2i(0, 0, p["sx"], p["sz"])
	zone = _image_of(grid, Image.FORMAT_RGBA8, zone_region(doc, p, grid))
	char_map = (
		_image_of(grid, Image.FORMAT_R8, char_region(doc, p, grid)) if p["char_any"] else null
	)
	biome = (
		_image_of(grid, Image.FORMAT_RGBA8, biome_region(doc, p, grid))
		if p["biome_present"]
		else null
	)
	_plan = p
	last_rect = grid
	last_whole = true
	builds += 1
	_upload(grid)


## Brings the maps up to `doc` after an edit of the samples in `rect` (grid coordinates, the
## ground_edited rectangle: it covers every sample changed since the last call); rebuilds whole
## when the plan changed or nothing was built yet. A worker build in flight lands first (finish()),
## so `rect` then covers the samples changed since build_async().
func update(doc: MapDocument, rect: Rect2i) -> void:
	finish()
	var p := _plan_of(doc)
	if zone == null or p != _plan or ZONE_BLUR != 1 or mini(p["sx"], p["sz"]) < 2:
		# The region form relies on the three-tap blur (FieldBlur.box at radius 1 on a field
		# at least two samples wide), whose every output reads only its neighbors; a wider radius
		# or a narrower field takes the running sum.
		build(doc, p)
		return
	var grid := Rect2i(0, 0, p["sx"], p["sz"])
	_write_region(doc, p, rect.grow(ZONE_BLUR).intersection(grid))


## update() of `rect` with the painted surfaces read from `planes` instead of the document's (a
## held paint stroke on the terrain core, whose document planes wait for the stroke's settled
## write): `planes` gives the planes of a document rect (TerraDerive
## .doc_surfaces' form, an empty rect for the whole map; empty when it cannot now). A change that
## builds whole starts the worker build over a snapshot holding the whole planes `planes` gives
## (building() then; the caller watches it). False, with nothing written, when a build is in flight
## or `planes` gave nothing: the caller keeps the edit.
func update_from(doc: MapDocument, rect: Rect2i, planes: Callable) -> bool:
	if building():
		return false
	if wants_whole(doc, rect) or ZONE_BLUR != 1:
		var whole: PackedByteArray = planes.call(Rect2i())
		if whole.is_empty():
			return false
		build_async(doc, whole)
		return true
	var grid := Rect2i(0, 0, _plan["sx"], _plan["sz"])
	var out := rect.grow(ZONE_BLUR).intersection(grid)
	var block: PackedByteArray = planes.call(_source(_plan, out))
	if not out.has_area() or block.is_empty():
		return false
	_write_region(doc, _plan, out, block)
	return true


## Writes the texels of the region `out` (grid coordinates) of `doc` on plan `p`, the maps' own
## plan, into the kept images and uploads them; `block`, when given, the planes of the samples
## `out` reads (update_from).
func _write_region(
	doc: MapDocument, p: Dictionary, out: Rect2i, block := PackedByteArray(), keep_doc := false
) -> void:
	if not keep_doc:
		_doc_id = doc.get_instance_id()
	last_whole = false
	last_rect = out
	if not out.has_area():
		return
	_blit(zone, Image.FORMAT_RGBA8, zone_region(doc, p, out, block), out)
	if char_map != null:
		_blit(char_map, Image.FORMAT_R8, char_region(doc, p, out, block), out)
	if biome != null:
		_blit(biome, Image.FORMAT_RGBA8, biome_region(doc, p, out), out)
	_upload(out)


## Whether bringing the maps up to `doc` after an edit of `rect` costs a whole build: nothing is
## built yet, the plan changed (update() would rebuild whole), or `rect` grown by the blur covers
## WORKER_SHARE of the grid or more.
func wants_whole(doc: MapDocument, rect: Rect2i) -> bool:
	var p := _plan_of(doc)
	if zone == null or p != _plan:
		return true
	var grid := Rect2i(0, 0, p["sx"], p["sz"])
	var out := rect.grow(ZONE_BLUR).intersection(grid)
	return out.get_area() >= int(grid.get_area() * WORKER_SHARE)


## Starts a whole build of `doc` as it is now on a worker (the class header's "The worker build");
## the kept images and textures stay until poll() or finish() lands it. A build already in flight
## is dropped first (cancel()).
## `weights`, when given, stands for the document's surface weights in the snapshot (update_from).
func build_async(doc: MapDocument, weights := PackedByteArray()) -> void:
	var p := _plan_of(doc)
	_start(doc, p, Rect2i(0, 0, p["sx"], p["sz"]), true, weights)


## Whether update() of `rect` is large enough to run on a worker (update_async()): the region grown
## by the blur holds ASYNC_SAMPLES samples or more, and the maps are built on the same plan (else
## the update is a whole build: wants_whole()).
func wants_worker(doc: MapDocument, rect: Rect2i) -> bool:
	var p := _plan_of(doc)
	if zone == null or p != _plan:
		return false
	var out := rect.grow(ZONE_BLUR).intersection(Rect2i(0, 0, p["sx"], p["sz"]))
	return out.get_area() >= ASYNC_SAMPLES


## update() of `rect` on a worker (a river landing's rect costs 31 ms of its frame): the region
## functions run over a snapshot of `doc` as it is now, and poll() or
## finish() blits the result into the kept images on a later frame, the bytes update() would have
## written now. The caller keeps the edits that arrive meanwhile, as for build_async(). A plan that
## differs from the maps' builds whole, synchronously (update()).
func update_async(doc: MapDocument, rect: Rect2i) -> void:
	var p := _plan_of(doc)
	if zone == null or p != _plan:
		update(doc, rect)
		return
	var out := rect.grow(ZONE_BLUR).intersection(Rect2i(0, 0, p["sx"], p["sz"]))
	if not out.has_area():
		cancel()
		return
	_start(doc, p, out, false)


## Starts the worker job over the region `out` of `doc` on plan `p` (`whole`: a whole build).
func _start(
	doc: MapDocument, p: Dictionary, out: Rect2i, whole: bool, weights := PackedByteArray()
) -> void:
	cancel()
	_doc_id = doc.get_instance_id()
	# For an incremental update covering less than half the grid, snapshot only the source rect
	# (`out` grown by ZONE_BLUR) into local grid coordinates instead of duplicating all 58.8 MB
	# of 512 m sample arrays on every worker update.
	var snapshot := MapDocument.new()
	var work_plan := p
	var work_out := out
	var src := _source(p, out)
	var compact := (
		not whole and weights.is_empty() and src.has_area() and src.get_area() * 2 < int(p["n"])
	)
	if compact:
		var sliced := _slice_inputs(doc, p, src)
		snapshot.biome_slots = sliced["slots"]
		snapshot.biome_density = sliced["density"]
		snapshot.surface_weights = sliced["weights"]
		snapshot.water_dressing = sliced["wet"]
		work_plan = p.duplicate()
		work_plan["sx"] = src.size.x
		work_plan["sz"] = src.size.y
		work_plan["n"] = src.size.x * src.size.y
		work_out = Rect2i(out.position - src.position, out.size)
	else:
		if p["has_biomes"] or p["biome_present"]:
			snapshot.biome_slots = doc.biome_slots.duplicate()
			snapshot.biome_density = doc.biome_density.duplicate()
		if p["has_surfaces"]:
			snapshot.surface_weights = (
				weights if not weights.is_empty() else doc.surface_weights.duplicate()
			)
		if p["has_wet"]:
			snapshot.water_dressing = doc.water_dressing.duplicate()
	last_snapshot_bytes = (
		snapshot.biome_slots.size()
		+ snapshot.biome_density.size()
		+ snapshot.surface_weights.size()
		+ snapshot.water_dressing.size()
	)
	@warning_ignore("integer_division")
	var count := clampi(out.size.y / BAND_ROWS, 1, MAX_BANDS)
	var bands: Array[Dictionary] = []
	for k in count:
		bands.append({})
	_job = {
		"doc": snapshot,
		"plan": p,
		"work_plan": work_plan,
		"work_out": work_out,
		"bands": bands,
		"out": out,
		"whole": whole,
	}
	async_starts += 1
	# The script's static function, not a method of this object: the task never calls into a maps
	# object that was freed meanwhile (the predelete abandons it). High priority: a frame waits on
	# it.
	var run := GroundZoneMaps._run_band.bind(_job)
	_task = WorkerThreadPool.add_group_task(run, count, -1, true, "GroundZoneMaps.build_async")


## Slices only `src` from `doc`'s active sample arrays into compact local-grid PackedByteArrays.
static func _slice_inputs(doc: MapDocument, p: Dictionary, src: Rect2i) -> Dictionary:
	var sx: int = p["sx"]
	var sz: int = p["sz"]
	var need_biomes: bool = p["has_biomes"] or p["biome_present"]
	var slots := doc.biome_slots if need_biomes else PackedByteArray()
	var density := doc.biome_density if need_biomes else PackedByteArray()
	var weights := doc.surface_weights if p["has_surfaces"] else PackedByteArray()
	var wet := doc.water_dressing if p["has_wet"] else PackedByteArray()
	if TerraCore.open_core_available():
		var native_slice := TerraCore.open_slice_zone_inputs(
			sx, sz, src, slots, density, weights, wet
		)
		if not native_slice.is_empty():
			return native_slice
	return {
		"slots": _slice_rect_gd(slots, sx, 1, src) if need_biomes else PackedByteArray(),
		"density": _slice_rect_gd(density, sx, 1, src) if need_biomes else PackedByteArray(),
		"weights":
		_slice_weights_gd(weights, sx, sz, src) if p["has_surfaces"] else PackedByteArray(),
		"wet": _slice_rect_gd(wet, sx, 4, src) if p["has_wet"] else PackedByteArray(),
	}


static func _slice_rect_gd(
	whole: PackedByteArray, sx: int, bps: int, src: Rect2i
) -> PackedByteArray:
	if whole.is_empty():
		return PackedByteArray()
	var out := PackedByteArray()
	var row_bytes := src.size.x * bps
	for z in range(src.position.y, src.end.y):
		var start := (z * sx + src.position.x) * bps
		out.append_array(whole.slice(start, start + row_bytes))
	return out


static func _slice_weights_gd(
	whole: PackedByteArray, sx: int, sz: int, src: Rect2i
) -> PackedByteArray:
	if whole.is_empty():
		return PackedByteArray()
	var plane := sx * sz * 4
	var row_bytes := src.size.x * 4
	var indices := PackedByteArray()
	var wts := PackedByteArray()
	for z in range(src.position.y, src.end.y):
		var start := (z * sx + src.position.x) * 4
		indices.append_array(whole.slice(start, start + row_bytes))
		wts.append_array(whole.slice(plane + start, plane + start + row_bytes))
	indices.append_array(wts)
	return indices


## Whether a worker build is in flight (started and not landed yet).
func building() -> bool:
	return _task >= 0


## Lands the worker build when its task has completed: swaps in its images, uploads them and
## returns true; false while it runs or when none is in flight.
func poll() -> bool:
	if _task < 0 or not WorkerThreadPool.is_group_task_completed(_task):
		return false
	return _land()


## Lands the worker build in flight now (tests, and a caller that needs the maps now): its result
## when the task has completed, else a build of the same snapshot on this thread (the task is
## abandoned, never waited for: the class header); false when none is in flight.
func finish() -> bool:
	if _task < 0:
		return false
	if WorkerThreadPool.is_group_task_completed(_task):
		return _land()
	var job := _job
	cancel()
	if job["whole"]:
		build(job["doc"], job["plan"], true)
	else:
		var work_plan: Dictionary = job.get("work_plan", job["plan"])
		var work_out: Rect2i = job.get("work_out", job["out"])
		var dst_out: Rect2i = job["out"]
		last_whole = false
		last_rect = dst_out
		if dst_out.has_area():
			_blit(zone, Image.FORMAT_RGBA8, zone_region(job["doc"], work_plan, work_out), dst_out)
			if char_map != null:
				_blit(
					char_map, Image.FORMAT_R8, char_region(job["doc"], work_plan, work_out), dst_out
				)
			if biome != null:
				_blit(
					biome,
					Image.FORMAT_RGBA8,
					biome_region(job["doc"], work_plan, work_out),
					dst_out
				)
			_upload(dst_out)
	return true


## Drops the worker build in flight, if any, without waiting for it (the map closed or a
## synchronous build supersedes it); its task is reaped once it completes.
func cancel() -> void:
	if _task >= 0:
		_abandon(_task)
	_task = -1
	_job = {}


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _task >= 0:
		_abandon(_task)
		_task = -1


## How many abandoned group tasks wait to be reaped (tests).
static func abandoned_count() -> int:
	return _abandoned.size()


static func _abandon(task: int) -> void:
	_abandoned.append(task)
	_reap()
	if _abandoned.is_empty():
		return
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null and not tree.process_frame.is_connected(_reap):
		tree.process_frame.connect(_reap)


## Waits for each abandoned group task that has completed (at once: it has), keeps the rest, and
## stops polling when none is left.
static func _reap() -> void:
	var left := PackedInt64Array()
	for task in _abandoned:
		if WorkerThreadPool.is_group_task_completed(task):
			WorkerThreadPool.wait_for_group_task_completion(task)
		else:
			left.append(task)
	_abandoned = left
	if not left.is_empty():
		return
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null and tree.process_frame.is_connected(_reap):
		tree.process_frame.disconnect(_reap)


## Lands the completed worker build (the wait returns at once: poll() and finish() check first).
func _land() -> bool:
	WorkerThreadPool.wait_for_group_task_completion(_task)
	var job := _job
	_task = -1
	_job = {}
	var p: Dictionary = job["plan"]
	var grid := Rect2i(0, 0, p["sx"], p["sz"])
	# The region's row bands in order: their bytes concatenate into the region's.
	var maps: Array = []
	for key: String in ["zone", "char", "biome"]:
		var bytes := PackedByteArray()
		for band: Dictionary in job["bands"]:
			if band[key] != null:
				bytes.append_array(band[key])
		maps.append(bytes)
	if not job["whole"]:
		# update_async(): the maps are on the job's plan (a build or a plan change since cancels it).
		var out: Rect2i = job["out"]
		last_whole = false
		last_rect = out
		_blit(zone, Image.FORMAT_RGBA8, maps[0], out)
		if char_map != null:
			_blit(char_map, Image.FORMAT_R8, maps[1], out)
		if biome != null:
			_blit(biome, Image.FORMAT_RGBA8, maps[2], out)
		_upload(out)
		return true
	zone = _image_of(grid, Image.FORMAT_RGBA8, maps[0])
	char_map = _image_of(grid, Image.FORMAT_R8, maps[1]) if p["char_any"] else null
	biome = _image_of(grid, Image.FORMAT_RGBA8, maps[2]) if p["biome_present"] else null
	_plan = p
	last_rect = Rect2i(0, 0, p["sx"], p["sz"])
	last_whole = true
	builds += 1
	_upload(grid)
	return true


## The workers' half of build_async() and update_async(): band `index` of the job's snapshot (rows
## of the job's region, the whole grid for a build, the bands splitting them evenly), each map's
## bytes over it as the region functions make them, into the band's own dictionary (no two workers
## write one object).
@warning_ignore("integer_division")
static func _run_band(index: int, job: Dictionary) -> void:
	var doc: MapDocument = job["doc"]
	var p: Dictionary = job.get("work_plan", job["plan"])
	var bands: Array[Dictionary] = job["bands"]
	var region: Rect2i = job.get("work_out", job["out"])
	var rows := region.size.y
	var top := region.position.y + rows * index / bands.size()
	var bottom := region.position.y + rows * (index + 1) / bands.size()
	var out := Rect2i(region.position.x, top, region.size.x, bottom - top)
	var band := bands[index]
	band["zone"] = zone_region(doc, p, out, PackedByteArray(), false)
	band["char"] = (char_region(doc, p, out, PackedByteArray(), false) if p["char_any"] else null)
	band["biome"] = biome_region(doc, p, out, false) if p["biome_present"] else null


## The zone map's texture (null before the first build).
func zone_texture() -> ImageTexture:
	return _zone_texture


## The char map's texture, null when the document names no ash surface.
func char_texture() -> ImageTexture:
	return _char_texture


## The biome zone map's texture, null when no biome paints in its roles.
func biome_texture() -> ImageTexture:
	return _biome_texture


func _active_sink() -> Callable:
	if tiled_sink.is_valid():
		return tiled_sink
	if _doc_id != 0 and _tiled_sinks.has(_doc_id):
		var s: Callable = _tiled_sinks[_doc_id]
		if s.is_valid():
			return s
		_tiled_sinks.erase(_doc_id)
	return Callable()


func _upload(dirty_rect := Rect2i()) -> void:
	var sink := _active_sink()
	if sink.is_valid():
		_zone_texture = null
		_char_texture = null
		_biome_texture = null
		sink.call(zone, char_map, biome, dirty_rect)
		tile_uploads += 1
		return
	var bytes := 0
	if zone != null:
		bytes += zone.get_data().size()
	if char_map != null:
		bytes += char_map.get_data().size()
	if biome != null:
		bytes += biome.get_data().size()
	_zone_texture = _uploaded(_zone_texture, zone)
	_char_texture = _uploaded(_char_texture, char_map)
	_biome_texture = _uploaded(_biome_texture, biome)
	if bytes > 0:
		whole_uploads += 1
		whole_upload_bytes += bytes


## `texture` updated in place with `image`, or a new one when the size or format differs; null
## for no image.
static func _uploaded(texture: ImageTexture, image: Image) -> ImageTexture:
	if image == null:
		return null
	if (
		texture != null
		and texture.get_size() == Vector2(image.get_size())
		and texture.get_format() == image.get_format()
	):
		texture.update(image)
		return texture
	return ImageTexture.create_from_image(image)


static func _image_of(rect: Rect2i, format: Image.Format, bytes: PackedByteArray) -> Image:
	return Image.create_from_data(rect.size.x, rect.size.y, false, format, bytes)


## Writes `bytes` (a `format` image of `rect`'s size) into `target` at `rect`.
static func _blit(
	target: Image, format: Image.Format, bytes: PackedByteArray, rect: Rect2i
) -> void:
	target.blit_rect(
		_image_of(rect, format, bytes), Rect2i(Vector2i.ZERO, rect.size), rect.position
	)


# ---------------------------------------------------------------- the whole-map inputs


## The whole-map inputs of `doc`'s maps (pure): {"sx", "sz", "n", "base" (the zone map's value of
## an untouched sample), the biome and surface roles' channels and targets, "has_biomes",
## "has_surfaces", "has_wet", "surface_char" (1 per ash surface), "char_any", "biome_targets"
## (each biome's channel in the biome zone map), "dominant" (_dominant_channel), "biome_present"}.
## Two plans compare equal exactly when every texel reads the same constants. `wet_out` drops the
## water dressing from the shore channel (has_wet false; wet_live).
static func plan(doc: MapDocument, wet_out := false) -> Dictionary:
	var sx := doc.samples_x()
	var sz := doc.samples_z()
	var n := sx * sz
	var slots := doc.biome_slots
	var density := doc.biome_density
	var biome_targets := PackedInt32Array()
	var biome_any := false
	var biome_channel := PackedInt32Array()
	var biome_target := PackedFloat32Array()
	for id in doc.biome_ids:
		var role := GroundRoles.biome_role(id)
		var channel := GroundRoles.index(role) - GroundRoles.BIOME_ROLES_FROM
		biome_targets.append(channel if channel >= 0 and channel < 3 else -1)
		biome_any = biome_any or channel >= 0
		_role_channel(role, biome_channel, biome_target)
	var dominant := _dominant_channel(biome_targets, slots)
	var base_role := GroundRoles.surface_role(doc.base_surface)
	if base_role == "shore" and slots.size() > 0 and dominant >= 0:
		base_role = "meadow"
	var surface_channel := PackedInt32Array()
	var surface_target := PackedFloat32Array()
	var surface_char := PackedByteArray()
	var char_any := false
	for id in doc.surface_ids:
		var role := GroundRoles.surface_role(id)
		_role_channel(role, surface_channel, surface_target)
		surface_char.append(1 if role == "char" else 0)
		char_any = char_any or role == "char"
	var has_biomes := slots.size() == n and density.size() == n
	# `wet_out`: the dressing's shore is read live by the ground instead (wet_live).
	return {
		"sx": sx,
		"sz": sz,
		"n": n,
		"base": _mix_role(Vector4.ZERO, base_role, 1.0),
		"biome_channel": biome_channel,
		"biome_target": biome_target,
		"surface_channel": surface_channel,
		"surface_target": surface_target,
		"has_biomes": has_biomes,
		"has_surfaces": doc.surface_weights.size() == n * MapDocument.SURFACE_BYTES,
		"has_wet": doc.water_dressing.size() == n * 4 and not wet_out,
		"surface_char": surface_char,
		"char_any": char_any,
		"biome_targets": biome_targets,
		"dominant": dominant,
		"biome_present": biome_any and has_biomes,
	}


## This object's plan of `doc`: plan() with the dressing's shore left out while wet_live.
func _plan_of(doc: MapDocument) -> Dictionary:
	return plan(doc, wet_live)


## The biome zone map's channel (0 dry, 1 ash, 2 earth) of the map's dominant dry biome, -1 when
## none: the dry biome whose cells are at least a quarter of the map and more than any other
## biome's. `targets` is the channel of each biome slot (-1 for a biome that is none of them),
## `slots` the document's biome_slots. Such a map's whole ground paints in that role (a savanna is
## straw everywhere, not in patches). The cells are counted natively (PackedByteArray.count).
static func _dominant_channel(targets: PackedInt32Array, slots: PackedByteArray) -> int:
	var any_dry := false
	for t in targets:
		if t >= 0:
			any_dry = true
			break
	if not any_dry or slots.is_empty():
		return -1
	var counts := PackedInt32Array()
	counts.resize(targets.size() + 1)
	for k in counts.size():
		counts[k] = slots.count(k)
	var best := -1
	var best_count := 0
	var other := 0
	for k in targets.size():
		if targets[k] >= 0 and counts[k + 1] > best_count:
			best = targets[k]
			best_count = counts[k + 1]
	for k in targets.size():
		if targets[k] != best:
			other = maxi(other, counts[k + 1])
	if best >= 0 and best_count * 4 >= slots.size() and best_count > other:
		return best
	return -1


## Whether `doc`'s ground is painted by one dry biome throughout (_dominant_channel): the zone map
## then drops the base surface's shore (a savanna or badlands map's base is sand). Read by tests:
## the plan's dominant biome.
static func has_dominant_dry(doc: MapDocument) -> bool:
	return doc.biome_slots.size() > 0 and int(plan(doc)["dominant"]) >= 0


## Appends the channel (0 r .. 3 a, -1 for a role the zone map has no channel for) and the value a
## ground role pulls its channel to (_mix_role's table), for the sample loop.
static func _role_channel(
	role: String, channels: PackedInt32Array, targets: PackedFloat32Array
) -> void:
	match role:
		"meadow":
			channels.append(0)
			targets.append(1.0)
		"floor":
			channels.append(0)
			targets.append(0.0)
		"path":
			channels.append(1)
			targets.append(1.0)
		"rock":
			channels.append(2)
			targets.append(1.0)
		"shore":
			channels.append(3)
			targets.append(1.0)
		_:
			channels.append(-1)
			targets.append(0.0)


## `v` (r meadow share, g path, b rock, a shore) moved `w` of the way to ground role `role`.
static func _mix_role(v: Vector4, role: String, w: float) -> Vector4:
	match role:
		"meadow":
			v.x = lerpf(v.x, 1.0, w)
		"floor":
			v.x = lerpf(v.x, 0.0, w)
		"path":
			v.y = lerpf(v.y, 1.0, w)
		"rock":
			v.z = lerpf(v.z, 1.0, w)
		"shore":
			v.w = lerpf(v.w, 1.0, w)
	return v


# ---------------------------------------------------------------- the whole maps (pure)
# Read by tests: the whole-map reference the region, worker and edit paths are compared with.


## The zone map of `doc` as an RGBA8 image (pure).
static func zone_image(doc: MapDocument) -> Image:
	var p := plan(doc)
	var grid := Rect2i(0, 0, p["sx"], p["sz"])
	return _image_of(grid, Image.FORMAT_RGBA8, zone_region(doc, p, grid))


## The scorched ground's share per height sample as an R8 image (the `char` role has no channel in
## the zone maps: it is rare, so its map exists only when the document names an ash surface, the
## scar a fire event stamps, and costs nothing else), null when it names none (pure).
## A burnt BIOME is not char: it is the `ash` role of the biome zone map, and the scar lies over
## it. A surface weight is the share.
static func char_image(doc: MapDocument) -> Image:
	var p := plan(doc)
	if not p["char_any"]:
		return null
	var grid := Rect2i(0, 0, p["sx"], p["sz"])
	return _image_of(grid, Image.FORMAT_R8, char_region(doc, p, grid))


## The biome zone map of `doc`: an RGBA8 image, r the share of the dry
## biome's role (savanna straw), g ash (a burnt forest), b earth (the badlands); null when no biome
## of the map paints in one of those roles (the shader then never reads it). Pure.
static func biome_zone_image(doc: MapDocument) -> Image:
	var p := plan(doc)
	if not p["biome_present"]:
		return null
	var grid := Rect2i(0, 0, p["sx"], p["sz"])
	return _image_of(grid, Image.FORMAT_RGBA8, biome_region(doc, p, grid))


# ---------------------------------------------------------------- regions (pure)


## The zone map's bytes over `out` (RGBA8, row by row), from the samples of `out` grown by
## ZONE_BLUR. The document's arrays and the roles' channels are read once, outside the sample loop
## (a property read on the document costs more than the arithmetic it feeds). A channel no sample
## of the region moved off the base is one flat value, and a flat plane blurs to itself (the base
## is 0 or 1, which the three taps keep exactly).
static func zone_region(
	doc: MapDocument, p: Dictionary, out: Rect2i, block := PackedByteArray(), allow_threads := true
) -> PackedByteArray:
	if TerraCore.open_core_available() and out.has_area():
		var local_w := not block.is_empty()
		var native_bytes := TerraCore.open_zone_region(
			p,
			out,
			doc.biome_slots,
			doc.biome_density,
			block if local_w else doc.surface_weights,
			doc.water_dressing,
			local_w,
			allow_threads
		)
		if not native_bytes.is_empty():
			return native_bytes
	var sx: int = p["sx"]
	var n: int = p["n"]
	var src := _source(p, out)
	var w := src.size.x
	var base: Vector4 = p["base"]
	var biome_channel: PackedInt32Array = p["biome_channel"]
	var biome_target: PackedFloat32Array = p["biome_target"]
	var surface_channel: PackedInt32Array = p["surface_channel"]
	var surface_target: PackedFloat32Array = p["surface_target"]
	var has_biomes: bool = p["has_biomes"]
	var has_surfaces: bool = p["has_surfaces"]
	var has_wet: bool = p["has_wet"]
	var slots := doc.biome_slots
	var density := doc.biome_density
	var weights := doc.surface_weights
	var wet := doc.water_dressing
	var biome_count := biome_channel.size()
	var surface_count := surface_channel.size()
	var m := w * src.size.y
	# A block (the source rect's planes, _block_ok) is read by the sample's place in the rect.
	var local := not block.is_empty()
	if local:
		weights = block
		n = m
	var plane_r := PackedFloat32Array()
	var plane_g := PackedFloat32Array()
	var plane_b := PackedFloat32Array()
	var plane_a := PackedFloat32Array()
	plane_r.resize(m)
	plane_g.resize(m)
	plane_b.resize(m)
	plane_a.resize(m)
	var touched := PackedByteArray([0, 0, 0, 0])
	var j := 0
	for z in range(src.position.y, src.end.y):
		for x in range(src.position.x, src.end.x):
			var i := z * sx + x
			var v := base
			if has_biomes:
				var slot := slots[i]
				if slot > 0 and slot <= biome_count:
					var channel := biome_channel[slot - 1]
					if channel >= 0:
						var pull := clampf(density[i] / 255.0 * BIOME_PULL, 0.0, 1.0)
						v[channel] = lerpf(v[channel], biome_target[slot - 1], pull)
						touched[channel] = 1
			if has_surfaces:
				var q := j if local else i
				for e in 4:
					var wt := weights[n * 4 + q * 4 + e] / 255.0
					if wt > 0.0:
						var at := weights[q * 4 + e]
						if at < surface_count and surface_channel[at] >= 0:
							var channel := surface_channel[at]
							v[channel] = lerpf(v[channel], surface_target[at], wt)
							touched[channel] = 1
			if has_wet:
				var shore := maxf(wet[i * 4], wet[i * 4 + 1]) / 255.0
				if shore > v.w:
					v.w = shore
					touched[3] = 1
			plane_r[j] = v.x
			plane_g[j] = v.y
			plane_b[j] = v.z
			plane_a[j] = v.w
			j += 1
	var planes: Array[PackedFloat32Array] = [plane_r, plane_g, plane_b, plane_a]
	var bytes := PackedByteArray()
	bytes.resize(out.size.x * out.size.y * 4)
	for c in 4:
		if touched[c] == 0:
			var flat := clampi(roundi(base[c] * 255.0), 0, 255)
			for k in out.size.x * out.size.y:
				bytes[k * 4 + c] = flat
			continue
		_write(FieldBlur.box(planes[c], w, src.size.y, 1), src, out, bytes, 4, c)
	return bytes


## The char map's bytes over `out` (R8), as zone_region reads its region.
static func char_region(
	doc: MapDocument, p: Dictionary, out: Rect2i, block := PackedByteArray(), allow_threads := true
) -> PackedByteArray:
	if TerraCore.open_core_available() and out.has_area():
		var local_w := not block.is_empty()
		var native_bytes := TerraCore.open_char_region(
			p, out, block if local_w else doc.surface_weights, local_w, allow_threads
		)
		if not native_bytes.is_empty():
			return native_bytes
	var sx: int = p["sx"]
	var n: int = p["n"]
	var src := _source(p, out)
	var surface_char: PackedByteArray = p["surface_char"]
	var weights := doc.surface_weights
	var has_surfaces: bool = p["has_surfaces"]
	var plane := PackedFloat32Array()
	plane.resize(src.size.x * src.size.y)
	var local := not block.is_empty()
	if local:
		weights = block
		n = src.size.x * src.size.y
	var j := 0
	for z in range(src.position.y, src.end.y):
		for x in range(src.position.x, src.end.x):
			var i := j if local else z * sx + x
			var v := 0.0
			if has_surfaces:
				for e in 4:
					var wt := weights[n * 4 + i * 4 + e] / 255.0
					var at := weights[i * 4 + e]
					if wt > 0.0 and at < surface_char.size() and surface_char[at] == 1:
						v = maxf(v, wt)
			plane[j] = v
			j += 1
	var bytes := PackedByteArray()
	bytes.resize(out.size.x * out.size.y)
	_write(FieldBlur.box(plane, src.size.x, src.size.y, 1), src, out, bytes, 1, 0)
	return bytes


## The biome zone map's bytes over `out` (RGBA8, a 0), as zone_region reads its region.
static func biome_region(
	doc: MapDocument, p: Dictionary, out: Rect2i, allow_threads := true
) -> PackedByteArray:
	if TerraCore.open_core_available() and out.has_area():
		var native_bytes := TerraCore.open_biome_region(
			p, out, doc.biome_slots, doc.biome_density, allow_threads
		)
		if not native_bytes.is_empty():
			return native_bytes
	var sx: int = p["sx"]
	var src := _source(p, out)
	var targets: PackedInt32Array = p["biome_targets"]
	var dominant: int = p["dominant"]
	var slots := doc.biome_slots
	var density := doc.biome_density
	var m := src.size.x * src.size.y
	var planes: Array[PackedFloat32Array] = []
	for c in 3:
		var plane := PackedFloat32Array()
		plane.resize(m)
		planes.append(plane)
	var j := 0
	for z in range(src.position.y, src.end.y):
		for x in range(src.position.x, src.end.x):
			var i := z * sx + x
			var slot := slots[i]
			var own := -1
			if slot > 0 and slot <= targets.size():
				own = targets[slot - 1]
			if own >= 0 and own != dominant:
				planes[own][j] = clampf(density[i] / 255.0 * BIOME_PULL, 0.0, 1.0)
			elif dominant >= 0 and (own == dominant or slot == 0):
				# The map's own dry biome paints the whole ground, not only where its scatter is dense.
				planes[dominant][j] = 1.0
			j += 1
	var bytes := PackedByteArray()
	bytes.resize(out.size.x * out.size.y * 4)
	for c in 3:
		_write(FieldBlur.box(planes[c], src.size.x, src.size.y, 1), src, out, bytes, 4, c)
	return bytes


## The samples `out`'s texels read: `out` grown by ZONE_BLUR, inside the grid.
static func _source(p: Dictionary, out: Rect2i) -> Rect2i:
	return out.grow(ZONE_BLUR).intersection(Rect2i(0, 0, p["sx"], p["sz"]))


## Writes the blurred `plane` (over `src`) into channel `c` of `bytes` (over `out`, `stride` bytes a
## texel), each value as a byte.
static func _write(
	plane: PackedFloat32Array, src: Rect2i, out: Rect2i, bytes: PackedByteArray, stride: int, c: int
) -> void:
	var w := src.size.x
	var k := c
	for z in range(out.position.y, out.end.y):
		var row := (z - src.position.y) * w - src.position.x
		for x in range(out.position.x, out.end.x):
			bytes[k] = clampi(roundi(plane[row + x] * 255.0), 0, 255)
			k += stride
