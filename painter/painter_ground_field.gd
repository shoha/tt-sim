class_name PainterGroundField
extends RefCounted

## PainterSurfaces' keeper of what the painted ground's FORM is lit from, for one authored
## terrain (docs/history/painter_log.md "Ground shading"):
##   the shading field (GroundShadeField): the normal, slope, convexity and nearest steep face
##   painter_ground.gdshader reads in place of the mesh's, baked from the document's heights and
##   kept current per edit: AuthoredTerrain.ground_edited marks a rectangle, and the next sync()
##   (PainterSurfaces' zone rebuild, once that frame) redoes only the heights that changed in it;
##   the terrain's shadow caster: back faces only while painted (TerrainBackCaster), put back on
##   release().
## Events, never a poll: it follows the terrain's own signals from the first sync() to release().
##
## The worker update. An edit's rect of ASYNC_SAMPLES samples or more (a
## river landing's, about 30000 samples: 44 ms of the landing frame) runs GroundShadeField.update()
## on a WorkerThreadPool task over a clone() of the field and a copy of the heights; the field and
## its texture stay as they were until the frame that finds the task completed adopts the clone
## (polled once a frame while it runs). Edits meanwhile wait in the dirty rect and follow at the
## landing, so the settled field equals the synchronous updates bit for bit (each stage is a pure
## function of the heights: GroundShadeField's header). As GroundZoneMaps' worker build, the main
## thread never waits for a task that has not completed: finish() redoes the job's update here, and
## release() or the predelete abandons it, reaped once it has completed.

## The samples of a dirty rect from which the update runs on a worker (about 6 ms of GDScript here;
## a held stroke's every-third-frame rect, about 2100 samples, stays synchronous).
const ASYNC_SAMPLES := 4096
## The landform map (GroundFormMap) is rebuilt on a worker while the ground is edited, at most this
## often (ms, from one build's start to the next); the last edit's rebuild follows on a frame once
## the wait has passed. The main thread only copies the heights and uploads the small texture.
const FORM_EVERY_MS := 150

## Minimum frame interval between PainterBuildings + PainterVillage retones during consecutive-frame
## same-mood sun elevation dragging, with a trailing settle flush once dragging pauses.
const SCRUB_AUX_FRAMES := 6
const SCRUB_AUX_SETTLE_S := 0.05

## The tasks let go of before they completed, waited for once each has (_reap()); process wide.
static var _abandoned := PackedInt64Array()

## Shade copies from the derive that changed texels (tests, probes).
var last_copied := 0
## Whole updates from the document's heights (tests, probes).
var whole_updates := 0
## The last pour field's rebake, in microseconds (probes).
var last_pour_usec := 0

var _field := GroundShadeField.new()
var _form := GroundFormMap.new()
## The heights changed since the form was last built, and when its last build started (msec).
var _form_dirty := true
var _form_at := 0
## The next build runs now on this thread (a new terrain: its first frame has its form).
var _form_now := true
## The worker build in flight: its task id (-1 for none) and its job (GroundFormMap.job()).
var _form_task := -1
var _form_job: Dictionary = {}
var _terrain: AuthoredTerrain = null
var _dirty := Rect2i()
## The heights may have changed anywhere (a new terrain, a rebuild): the next sync() compares all.
var _whole := true
## The worker update in flight: its task id (-1 for none) and its job ({"field" clone, "doc"
## snapshot, "rect"}; only the worker touches the clone until the task completes).
var _task := -1
var _job: Dictionary = {}
## The materials the field was last bound to (the landing's catch-up rebinds them).
var _materials: Array = []
## The terrain's displaced grid while the field is fed from the derive (fed()), else null.
var _grid: GroundGrid = null
## The last pour's field before its carve (_on_pour).
var _pour: GroundShadeField = null
## Coalesced WorkerThreadPool tree-tone bake state for same-mood/same-bare sun elevation scrubs.
var _tree_tone_key: Array = []
var _tree_tone_task: int = -1
var _tree_tone_out: Dictionary = {}
var _tree_tone_next: Array = []
var _tree_tone_target: PainterTrees = null
## Throttled building/village retone state for continuous same-mood sun elevation scrubs.
var _aux_key: Array = []
var _aux_frame: int = -1000
var _aux_gen: int = 0
var _aux_pending: Array = []


## Brings the field up to `terrain`'s document and binds it to `materials` (the ground's). While a
## worker update runs, the edits wait for its landing (_on_frame).
func sync(terrain: AuthoredTerrain, materials: Array) -> void:
	if terrain != _terrain:
		release()
		_terrain = terrain
		terrain.ground_edited.connect(_on_ground_edited)
		terrain.child_entered_tree.connect(_on_terrain_child)
		terrain.set_back_caster(true)
	_feed(terrain.ground_grid)
	_materials = materials
	var doc := terrain.document
	if _task >= 0 and not _field.matches(doc):
		_cancel()
	if _task < 0:
		_bring_up(doc)
	_bind()


## True while the field takes its texels from the derive (fed by the terrain's GroundGrid).
func fed() -> bool:
	return _grid != null and is_instance_valid(_grid)


## Follows `grid`'s shade texels (the derive's shade stage) instead of the document's heights, or
## stops (null): the ground of a map with a session. Then only a whole bake or update reads the
## document (a new terrain or rebuild, where the document equals the derive); every edit after
## that copies the stage's texels by region (copy_texels), so the stages' intermediates are never
## mixed with copied texels.
func _feed(grid: GroundGrid) -> void:
	if grid == _grid and (grid == null or is_instance_valid(grid)):
		return
	if fed() and _grid.shade_changed.is_connected(_on_shade):
		_grid.shade_changed.disconnect(_on_shade)
		_grid.pour_changed.disconnect(_on_pour)
	_grid = grid
	_field.tiled_only = fed() and _grid.has_shade()
	if grid != null:
		grid.shade_changed.connect(_on_shade)
		grid.pour_changed.connect(_on_pour)
		_whole = true


## A snapped fall's carve is revealed with its pour (GroundGrid.reveal), but the shading field is
## the derive's, carve and all: the pool's rim would light as a pale ridge on the grass and the
## notch would shade the face under the lip before the water reached them. While it pours, the
## ground reads `shade_pre` (this field rebaked from the document, still the ground before the held
## stroke, over the fall's region) where the reveal has not reached (painter_ground_body's
## shade_field). Bound once per pour; the materials keep it until the next.
func _on_pour(on: bool, xz: Vector2, r: float) -> void:
	if not on or not is_instance_valid(_terrain) or _terrain.document == null:
		return
	var doc := _terrain.document
	if not _field.matches(doc):
		return
	var s := doc.sample_step()
	var lo := ((xz - Vector2.ONE * (r + 1.0) + doc.extent_m() * 0.5) / s).floor()
	var hi := ((xz + Vector2.ONE * (r + 1.0) + doc.extent_m() * 0.5) / s).ceil()
	var rect := Rect2i(Vector2i(lo), Vector2i(hi - lo) + Vector2i.ONE)
	var started := Time.get_ticks_usec()
	_pour = _field.restaged(doc, rect)
	last_pour_usec = Time.get_ticks_usec() - started
	for material: ShaderMaterial in _materials:
		if is_instance_valid(material):
			material.set_shader_parameter(&"shade_pre", _pour.texture())


## The derive's shade texels changed over document rect `rect` (GroundGrid.shade, while `derive` is
## free): copied in place and uploaded now, so the stroke's relief stays live.
func _on_shade(rect: Rect2i, derive: TerraDeriveFace) -> void:
	if _task >= 0 or _whole or not is_instance_valid(_terrain):
		return  # The landing or the whole update brings the field up from the document instead.
	if _field.matches(_terrain.document) and _field.copy_texels(derive, rect).has_area():
		if not (fed() and _grid.has_shade()):
			_field.upload()
		last_copied += 1
		_form_dirty = true
		_bring_up_form()


## Stops following the terrain and gives it its own shadow casting back (a worker update in flight
## is abandoned, never waited for).
func release() -> void:
	_cancel()
	_feed(null)
	if is_instance_valid(_terrain):
		_terrain.ground_edited.disconnect(_on_ground_edited)
		_terrain.child_entered_tree.disconnect(_on_terrain_child)
		_terrain.set_back_caster(false)
	_terrain = null
	_dirty = Rect2i()
	_whole = true
	_materials = []
	_form_dirty = true
	_form_now = true
	if _form_task >= 0:
		_abandon(_form_task)
	_form_task = -1
	_form_job = {}
	_unwatch_form()
	cancel_tree_tone()
	_tree_tone_key = []
	cancel_scrub_aux()
	_aux_key = []


## The field itself (tests and probes).
func field() -> GroundShadeField:
	return _field


## Whether a worker update is in flight (tests, probes).
func updating() -> bool:
	return _task >= 0


## Lands the worker update in flight now and follows the edits that waited for it (tests, and a
## caller that needs the field now): the task's clone when it has completed, else the same update
## on this thread (the task is abandoned); false when none was in flight.
func finish() -> bool:
	if _task < 0:
		return false
	if WorkerThreadPool.is_task_completed(_task):
		_land()
	else:
		var job := _job
		_cancel()
		_field.update(job["doc"], job["rect"])
	if is_instance_valid(_terrain) and _terrain.document != null:
		_bring_up(_terrain.document, false)
	return true


## How many abandoned tasks wait to be reaped (tests).
static func abandoned_count() -> int:
	return _abandoned.size()


func _notification(what: int) -> void:
	if what != NOTIFICATION_PREDELETE:
		return
	# Only static functions here: the object's own methods fail in a RefCounted's predelete.
	if _task >= 0:
		_abandon(_task)
	if _form_task >= 0:
		_abandon(_form_task)
	if _tree_tone_task >= 0:
		_abandon(_tree_tone_task)


## Follows what is dirty (the whole grid, or the dirty rect: on a worker when it is large and
## `worker` allows).
func _bring_up(doc: MapDocument, worker: bool = true) -> void:
	var tiled_shd := fed() and _grid.has_shade()
	_field.tiled_only = tiled_shd
	if not _field.matches(doc):
		if (
			tiled_shd
			and _field.init_bytes(doc, _grid.copy_shade_bytes(doc.samples_x(), doc.samples_z()))
		):
			pass
		else:
			_field.bake(doc)
	elif _whole:
		if (
			tiled_shd
			and _field.init_bytes(doc, _grid.copy_shade_bytes(doc.samples_x(), doc.samples_z()))
		):
			pass
		else:
			_field.update(doc, Rect2i(0, 0, _field.width, _field.depth))
			whole_updates += 1
	elif fed():
		pass  # Fed: the derive's texels came in by region (_on_shade); the marks are not needed.
	elif worker and _dirty.get_area() >= ASYNC_SAMPLES:
		_start(doc, _dirty)
	elif _dirty.has_area():
		_field.update(doc, _dirty)
	_whole = false
	_dirty = Rect2i()


func _bind() -> void:
	_bring_up_form()
	var form := _form.texture()
	var tiled_shd := fed() and _grid.has_shade()
	var shade_tex: ImageTexture = null if tiled_shd else _field.texture()
	for material: ShaderMaterial in _materials:
		# Not `field_map`: that name is the village fields' (painter_field.gdshaderinc).
		material.set_shader_parameter(&"shade_map", shade_tex)
		material.set_shader_parameter(&"shade_present", true)
		material.set_shader_parameter(&"form_map", form)
		material.set_shader_parameter(&"form_present", form != null)


## The landform map follows the heights (off the main thread). A new
## terrain's first build runs here, so its first frame has its form; after that each build runs on
## a WorkerThreadPool task over a copy of the heights (GroundFormMap.job()), started once the edits
## have made it dirty and FORM_EVERY_MS has passed since the last start, and the frame that finds it
## completed takes its image (the texture object stays the same, so the bound materials follow).
## Polled once a frame while a build runs or waits; the main thread never waits for a task that has
## not completed (release() abandons it, reaped once it has).
func _bring_up_form() -> void:
	if _form_task >= 0:
		if not WorkerThreadPool.is_task_completed(_form_task):
			_watch_form()
			return
		WorkerThreadPool.wait_for_task_completion(_form_task)
		_form.adopt(_form_job["image"])
		_form_task = -1
		_form_job = {}
	if not _form_dirty or not is_instance_valid(_terrain) or _terrain.document == null:
		_unwatch_form()
		return
	var now := Time.get_ticks_msec()
	if _form_now or _form.texture() == null:
		_form.build(_terrain.document)
		_form_now = false
	elif now - _form_at < FORM_EVERY_MS:
		_watch_form()
		return
	else:
		# A fed held stroke's live heights while it is held (the document waits for its end), so the
		# carve's landform shade lands during the hold and the release changes nothing (W2e).
		var live := _grid.live_heights if fed() else PackedFloat32Array()
		_form_job = GroundFormMap.job(_terrain.document, live)
		# The script's static function: the task never calls into this object.
		_form_task = WorkerThreadPool.add_task(
			GroundFormMap.run.bind(_form_job), false, "GroundFormMap.build"
		)
		_watch_form()
	_form_at = now
	_form_dirty = false
	if _form_task < 0:
		_unwatch_form()


## Whether a worker build of the landform map is in flight (tests, probes).
func building_form() -> bool:
	return _form_task >= 0


## The landform map (tests and probes).
func form() -> GroundFormMap:
	return _form


func _watch_form() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null and not tree.process_frame.is_connected(_bring_up_form):
		tree.process_frame.connect(_bring_up_form)


func _unwatch_form() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null and tree.process_frame.is_connected(_bring_up_form):
		tree.process_frame.disconnect(_bring_up_form)


## Starts the worker update of `rect` over a clone of the field and a copy of `doc`'s heights.
func _start(doc: MapDocument, rect: Rect2i) -> void:
	_field.texture()  # Made now: the clone has none, and the landing uploads into this one.
	var snapshot := MapDocument.new()
	snapshot.size_cells = doc.size_cells
	snapshot.cell_size_m = doc.cell_size_m
	snapshot.sample_spacing_m = doc.sample_spacing_m
	snapshot.heights = doc.heights.duplicate()
	_job = {"field": _field.clone(), "doc": snapshot, "rect": rect}
	# The script's static function: the task never calls into this object, which may be freed first.
	_task = WorkerThreadPool.add_task(
		PainterGroundField._run.bind(_job), true, "PainterGroundField.update"
	)
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null and not tree.process_frame.is_connected(_on_frame):
		tree.process_frame.connect(_on_frame)


## The worker's half: the update on the job's clone (any thread; it reads only the job).
static func _run(job: Dictionary) -> void:
	var f: GroundShadeField = job["field"]
	job["changed"] = f.update(job["doc"], job["rect"])


## A frame while the worker update runs: once it has completed, the field takes it and the edits
## that waited follow (which may start the next one).
func _on_frame() -> void:
	if _task >= 0 and not WorkerThreadPool.is_task_completed(_task):
		return
	_unwatch()
	if _task < 0:
		return
	_land()
	if is_instance_valid(_terrain) and _terrain.document != null:
		_bring_up(_terrain.document)
		_bind()


## Takes the completed task's clone (the wait returns at once: the callers check first).
func _land() -> void:
	WorkerThreadPool.wait_for_task_completion(_task)
	var job := _job
	_task = -1
	_job = {}
	_unwatch()
	var changed: Rect2i = job.get("changed", Rect2i())
	if changed.has_area():
		_field.adopt(job["field"])


## Drops the worker update in flight, if any, without waiting for it; its task is reaped once it
## completes. The rect it was following is dirty again.
func _cancel() -> void:
	if _task < 0:
		return
	var rect: Rect2i = _job["rect"]
	_dirty = _dirty.merge(rect) if _dirty.has_area() else rect
	_abandon(_task)
	_task = -1
	_job = {}
	_unwatch()


func _unwatch() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null and tree.process_frame.is_connected(_on_frame):
		tree.process_frame.disconnect(_on_frame)


static func _abandon(task: int) -> void:
	_abandoned.append(task)
	_reap()
	var tree := Engine.get_main_loop() as SceneTree
	if not _abandoned.is_empty() and tree != null:
		if not tree.process_frame.is_connected(PainterGroundField._reap):
			tree.process_frame.connect(PainterGroundField._reap)


## Waits for each abandoned task that has completed (at once: it has), keeps the rest, and stops
## polling when none is left.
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
		and tree.process_frame.is_connected(PainterGroundField._reap)
	):
		tree.process_frame.disconnect(PainterGroundField._reap)


func _on_ground_edited(rect: Rect2i) -> void:
	_dirty = _dirty.merge(rect) if _dirty.has_area() else rect
	_form_dirty = true


func _on_terrain_child(node: Node) -> void:
	# The skirt is built last by every AuthoredTerrain.build(): the heights may be new. Not while fed:
	# a build frees the grid first (so a build's skirt finds the field unfed), and the other re-add, a
	# water swap's (apply_river_exits), changes no height. A fed field keeps no copy of the heights the
	# derive moved, so a whole update there would redo every texel the derive had changed from the
	# document: 35 to 44 ms of deferred work in a river release's swap frame on a 320 ft map, under
	# both water looks.
	if str(node.name) == AuthoredTerrain.SKIRT_NAME and not fed():
		_whole = true
		_form_dirty = true


## Builds or incrementally updates the compact (<= 256 px) dilated waterline height grid used for
## wet-bank darkening (`water_level_map`, FORMAT_RF). Uses sparse frontier dilation (bit-identical
## to full-grid H+V passes) and updates only the local dirty halo on live water edits.
@warning_ignore("integer_division")
static func update_water_level_grid(
	cache: Dictionary,
	sx: int,
	sz: int,
	step: Vector2,
	levels: PackedFloat32Array,
	wf_w: PackedFloat32Array,
	heights: PackedFloat32Array,
	dirty_rect: Rect2i = Rect2i()
) -> Dictionary:
	var n := sx * sz
	if sx < 2 or sz < 2 or levels.size() != n:
		cache.clear()
		return {"any": false}
	var stride := maxi(1, ceili(float(maxi(sx, sz)) / 256.0))
	var nx := maxi(2, ceili(float(sx) / float(stride)))
	var nz := maxi(2, ceili(float(sz) / float(stride)))
	var dilate_passes := maxi(4, ceili(1.5 / maxf(minf(step.x, step.y) * float(stride), 0.25)))
	var has_h := heights.size() == n
	var has_wf_w := wf_w.size() == n
	var dry_cut := WaterGeometry.DRY * 0.5
	var can_inc := (
		dirty_rect.has_area()
		and Vector2i(cache.get("size", Vector2i.ZERO)) == Vector2i(nx, nz)
		and int(cache.get("stride", 0)) == stride
		and int(cache.get("passes", 0)) == dilate_passes
		and (cache.get("raw", PackedFloat32Array()) as PackedFloat32Array).size() == nx * nz
		and (cache.get("grid", PackedFloat32Array()) as PackedFloat32Array).size() == nx * nz
	)
	if can_inc:
		var tx0 := clampi(dirty_rect.position.x / stride, 0, nx - 1)
		var tz0 := clampi(dirty_rect.position.y / stride, 0, nz - 1)
		var tx1 := clampi((dirty_rect.end.x - 1) / stride + 1, tx0, nx - 1)
		var tz1 := clampi((dirty_rect.end.y - 1) / stride + 1, tz0, nz - 1)
		if (tx1 - tx0 + 1) * (tz1 - tz0 + 1) * 2 < nx * nz:
			var raw: PackedFloat32Array = cache["raw"]
			var grid: PackedFloat32Array = cache["grid"]
			var wet_n: int = cache.get("wet_n", 0)
			for j in range(tz0, tz1 + 1):
				var src_row := mini(j * stride, sz - 1) * sx
				var dst_row := j * nx
				for i in range(tx0, tx1 + 1):
					var idx := dst_row + i
					var old_wet := raw[idx] > -900.0
					var at := src_row + mini(i * stride, sx - 1)
					var nv := -1000.0
					if (wf_w[at] if has_wf_w else levels[at]) > dry_cut:
						var lv := levels[at]
						if not has_h or lv > heights[at] - 0.05:
							nv = lv
					raw[idx] = nv
					var new_wet := nv > -900.0
					if new_wet != old_wet:
						wet_n += 1 if new_wet else -1
			cache["wet_n"] = wet_n
			if wet_n <= 0:
				grid.fill(-1000.0)
				return {"any": false}
			var rx0 := maxi(0, tx0 - 2 * dilate_passes)
			var rz0 := maxi(0, tz0 - 2 * dilate_passes)
			var rx1 := mini(nx - 1, tx1 + 2 * dilate_passes)
			var rz1 := mini(nz - 1, tz1 + 2 * dilate_passes)
			var sw := rx1 - rx0 + 1
			var sh := rz1 - rz0 + 1
			var sub := PackedFloat32Array()
			sub.resize(sw * sh)
			var frontier := PackedInt32Array()
			for j in sh:
				var srow := (rz0 + j) * nx + rx0
				var drow := j * sw
				for i in sw:
					var v := raw[srow + i]
					sub[drow + i] = v
					if v > -900.0:
						frontier.append(drow + i)
			if not frontier.is_empty():
				_dilate_water_level_frontier(sub, sw, sh, dilate_passes, frontier)
			var ax0 := maxi(0, tx0 - dilate_passes)
			var az0 := maxi(0, tz0 - dilate_passes)
			var ax1 := mini(nx - 1, tx1 + dilate_passes)
			var az1 := mini(nz - 1, tz1 + dilate_passes)
			for j in range(az0, az1 + 1):
				var drow := j * nx
				var srow := (j - rz0) * sw - rx0
				for i in range(ax0, ax1 + 1):
					grid[drow + i] = sub[srow + i]
			return {"any": true, "nx": nx, "nz": nz, "grid": grid}
	var raw_full := PackedFloat32Array()
	raw_full.resize(nx * nz)
	raw_full.fill(-1000.0)
	var wet_cells := PackedInt32Array()
	for j in nz:
		var src_row := mini(j * stride, sz - 1) * sx
		var dst_row := j * nx
		for i in nx:
			var at := src_row + mini(i * stride, sx - 1)
			if (wf_w[at] if has_wf_w else levels[at]) > dry_cut:
				var lv := levels[at]
				if not has_h or lv > heights[at] - 0.05:
					raw_full[dst_row + i] = lv
					wet_cells.append(dst_row + i)
	if wet_cells.is_empty():
		cache.clear()
		return {"any": false}
	var grid_full := raw_full.duplicate()
	_dilate_water_level_frontier(grid_full, nx, nz, dilate_passes, wet_cells)
	cache["size"] = Vector2i(nx, nz)
	cache["stride"] = stride
	cache["passes"] = dilate_passes
	cache["raw"] = raw_full
	cache["grid"] = grid_full
	cache["wet_n"] = wet_cells.size()
	return {"any": true, "nx": nx, "nz": nz, "grid": grid_full}


@warning_ignore("integer_division")
static func _dilate_water_level_frontier(
	grid: PackedFloat32Array, nx: int, nz: int, passes: int, initial_wet: PackedInt32Array
) -> void:
	var total := nx * nz
	var tmp := grid.duplicate()
	var frontier := initial_wet
	for _pass in passes:
		var h_new := PackedInt32Array()
		var v_sources := PackedInt32Array()
		for idx: int in frontier:
			var v := grid[idx]
			var i := idx % nx
			v_sources.append(idx)
			if i > 0:
				var l := idx - 1
				if grid[l] <= -900.0:
					if tmp[l] <= -900.0:
						h_new.append(l)
					if v > tmp[l]:
						tmp[l] = v
			if i + 1 < nx:
				var r := idx + 1
				if grid[r] <= -900.0:
					if tmp[r] <= -900.0:
						h_new.append(r)
					if v > tmp[r]:
						tmp[r] = v
		for idx: int in h_new:
			grid[idx] = tmp[idx]
			v_sources.append(idx)
		var next_frontier := h_new
		var h_count := h_new.size()
		for idx: int in v_sources:
			var tv := tmp[idx]
			var u := idx - nx
			if u >= 0 and tmp[u] <= -900.0:
				if grid[u] <= -900.0:
					next_frontier.append(u)
				if tv > grid[u]:
					grid[u] = tv
			var d := idx + nx
			if d < total and tmp[d] <= -900.0:
				if grid[d] <= -900.0:
					next_frontier.append(d)
				if tv > grid[d]:
					grid[d] = tv
		for k in range(h_count, next_frontier.size()):
			var idx := next_frontier[k]
			tmp[idx] = grid[idx]
		frontier = next_frontier
		if frontier.is_empty():
			break


## Batched plant stand-in retoning: computes shared sheet scalars, flower accents, snow ramp, and
## deduplicated (kind, role, crop) ramps once per sun tick across all scatter stand-ins. Bit-exact
## with calling PainterPlantTone.tone() per swap.
static func retone_plants(swaps: Array, sheet: Dictionary, mood: String, elevation: float) -> void:
	if swaps.is_empty():
		return
	var accents := PackedVector3Array()
	accents.resize(PainterFlowerHue.ROLES.size())
	for k in PainterFlowerHue.ROLES.size():
		accents[k] = PainterTones.linear(
			PainterSheet.tone(sheet, mood, PainterFlowerHue.ROLES[k], elevation)
		)
	var fl_head := PainterSheet.number(sheet, mood, "flower-head", elevation)
	var fl_floor := PainterSheet.number(sheet, mood, "flower-floor", elevation)
	var fl_clump := Vector3(
		PainterSheet.number(sheet, mood, "flower-thin", elevation),
		PainterSheet.number(sheet, mood, "flower-bud", elevation),
		PainterSheet.number(sheet, mood, "flower-own", elevation)
	)
	var fl_far := Vector2(
		PainterSheet.number(sheet, mood, "flower-far-lo", elevation),
		PainterSheet.number(sheet, mood, "flower-far-hi", elevation)
	)
	var key_lit := PainterScene.key_lit_in(sheet, mood, elevation)
	var tone_lo := PainterSheet.number(sheet, mood, "tone-lo", elevation)
	var tone_hi := PainterSheet.number(sheet, mood, "tone-hi", elevation)
	var cliff_pull := PainterSheet.number(sheet, mood, "cliff-pull", elevation)
	var rock_pull := 0.5 * (1.0 + cliff_pull)
	var group_freq := PainterSheet.number(sheet, mood, "flower-mix", elevation)
	var keep_grass := PainterSheet.number(sheet, mood, "keep-grass", elevation)
	var keep_freq_grass := PainterSheet.number(sheet, mood, "keep-freq-grass", elevation)
	var keep_flower := PainterSheet.number(sheet, mood, "keep-flower", elevation)
	var keep_freq_flower := PainterSheet.number(sheet, mood, "keep-freq-flower", elevation)
	var keep_litter := PainterSheet.number(sheet, mood, "keep-litter", elevation)
	var frost := PainterSheet.number(sheet, mood, "crown-deposit", elevation)
	var snow := PainterTones.ramp(sheet, mood, "drift", elevation, "ground-")
	var c_frost_lit := PainterTones.linear(snow[2])
	var c_frost_shd := PainterTones.linear(snow[0])
	var bush_ramp: Array = []
	var ramps: Dictionary = {}
	var names := [&"c_shade0", &"c_mid0", &"c_lit0", &"c_shade1", &"c_mid1", &"c_lit1"]
	for swap: Array in swaps:
		var material: ShaderMaterial = swap[3]
		var entry: Dictionary = swap[4]
		var kind := int(entry["kind"])
		var role := str(entry["role"])
		var low := kind in [PainterPlantRoles.KIND_GRASS, PainterPlantRoles.KIND_FLOWER]
		var wood := role in ["bark", PainterPlantRoles.CHARCOAL_ROLE]
		var crop := bool(entry.get("crop", false)) and kind == PainterPlantRoles.KIND_GRASS
		material.set_shader_parameter(&"tuft_blades", crop)
		var ramp: Array
		if kind in [PainterPlantRoles.KIND_CROWN, PainterPlantRoles.KIND_WALL_LEAF]:
			if bush_ramp.is_empty():
				bush_ramp = PainterTones.linear_ramp(
					PainterTreeTones.bush_ramp(sheet, mood, elevation)
				)
			ramp = bush_ramp
		else:
			var rkey: Variant = (
				[kind, role, crop, entry.get("own", Vector3(-1, 0, 0))]
				if crop
				else [low, wood, role]
			)
			if ramps.has(rkey):
				ramp = ramps[rkey]
			else:
				var prefix := "grass-" if low else ("bark-" if wood else "")
				var tone_role := role
				var derived := Vector3(-1.0, 0.0, 0.0)
				if GroundRoles.DERIVED.has(tone_role):
					derived = PainterTones.derived(sheet, mood, tone_role, elevation)
					tone_role = str(GroundRoles.DERIVED[tone_role][0])
				if crop:
					tone_role = "grass"
					derived = PainterFields.crop_lch(
						sheet, mood, elevation, entry.get("own", Vector3(-1, 0, 0))
					)
				ramp = PainterTones.linear_ramp(
					PainterTones.ramp(sheet, mood, tone_role, elevation, prefix, derived)
				)
				ramps[rkey] = ramp
		for i in 6:
			material.set_shader_parameter(names[i], ramp[i])
		material.set_shader_parameter(&"accent", accents)
		material.set_shader_parameter(&"petal_role", int(entry.get("petal", -1)))
		material.set_shader_parameter(&"petal_dab", bool(entry.get("dab", false)))
		material.set_shader_parameter(&"dab_box", entry.get("dab_box", Vector4(0.5, 0.5, 0.5, 0.5)))
		material.set_shader_parameter(&"bloom_centers", entry.get("centers"))
		material.set_shader_parameter(&"fl_head", fl_head)
		material.set_shader_parameter(&"fl_floor", fl_floor)
		material.set_shader_parameter(&"fl_clump", fl_clump)
		material.set_shader_parameter(&"fl_far", fl_far)
		material.set_shader_parameter(&"key_lit", key_lit)
		material.set_shader_parameter(&"tone_lo", tone_lo)
		material.set_shader_parameter(&"tone_hi", tone_hi)
		material.set_shader_parameter(&"solid_pull", 1.0 if wood else rock_pull)
		material.set_shader_parameter(&"group_freq", group_freq)
		var keep := 1.0
		var freq := 0.2
		if kind == PainterPlantRoles.KIND_GRASS:
			keep = keep_grass
			freq = keep_freq_grass
		elif kind == PainterPlantRoles.KIND_FLOWER:
			keep = keep_flower
			freq = keep_freq_flower
		if role == PainterPlantTone.LITTER_ROLE:
			keep = keep_litter
			freq = keep_freq_grass
		if bool(entry.get("crop", false)):
			keep = 1.0
		material.set_shader_parameter(&"keep", keep)
		material.set_shader_parameter(&"keep_freq", freq)
		material.set_shader_parameter(&"frost", frost)
		material.set_shader_parameter(&"c_frost_lit", c_frost_lit)
		material.set_shader_parameter(&"c_frost_shd", c_frost_shd)


## Synchronous scalar-uniform half of PainterTrees.retone() used during same-mood/same-bare sun
## scrubs while PainterTreeTones.bake() runs off-thread. Returns false when trees are not ready
## for async texture updates (caller falls back to synchronous trees.retone()).
static func apply_tree_scrub_scalars(
	trees: PainterTrees, sheet: Dictionary, mood: String, elevation: float, is_bare: bool
) -> bool:
	if trees == null or not trees.has_method(&"_all_materials"):
		return false
	var ttex: Variant = trees.get(&"_tone_tex")
	if not (ttex is Array) or (ttex as Array).size() < 2:
		return false
	if (ttex as Array)[0] == null or (ttex as Array)[1] == null:
		return false
	var crown_occ := 0.0 if is_bare else 1.0
	var pairs := [
		[&"crown_occ", crown_occ],
		[&"leaf_fall", 1.0 - crown_occ],
		[&"haze_amt17", 0.0],
		[&"haze_col17", PainterSheet.tone(sheet, mood, "haze", elevation)],
		[&"tone_lo", PainterSheet.number(sheet, mood, "tone-lo", elevation)],
		[&"tone_hi", PainterSheet.number(sheet, mood, "tone-hi", elevation)],
		[&"cut_amp", PainterSheet.number(sheet, mood, "cut", elevation)],
		[&"cast_amount", PainterSheet.number(sheet, mood, "tree-cast", elevation)],
		[&"deposit", PainterSheet.number(sheet, mood, "crown-deposit", elevation)],
	]
	var all: Array = trees.call(&"_all_materials")
	for m: ShaderMaterial in all:
		for kv: Array in pairs:
			PainterTreeSettle.set_param(m, kv[0], kv[1])
	return true


## WorkerThreadPool entry point for async PainterTreeTones.bake() during elevation scrubs.
static func run_tree_tone_job(job: Dictionary, out: Dictionary) -> void:
	out["baked"] = PainterTreeTones.bake(job["sheet"], job["mood"], float(job["elevation"]))


## Records the tree-tone key after a synchronous PainterTrees.paint() or retone().
func note_tree_tone_key(sheet_id: String, mood: String, is_bare: bool) -> void:
	cancel_tree_tone()
	_tree_tone_key = [sheet_id, mood, is_bare]


## Updates painted tree tones: runs synchronous PainterTrees.retone() on sheet/mood/bare changes,
## or updates scalar uniforms immediately and offloads PainterTreeTones.bake() onto a coalesced
## WorkerThreadPool task on same-mood/same-bare elevation scrubs.
func retone_trees(
	trees: PainterTrees,
	sheet_id: String,
	sheet: Dictionary,
	mood: String,
	elevation: float,
	is_bare: bool
) -> void:
	var key := [sheet_id, mood, is_bare]
	if key == _tree_tone_key and apply_tree_scrub_scalars(trees, sheet, mood, elevation, is_bare):
		PainterTreeTones.data()
		_tree_tone_target = trees
		if _tree_tone_task >= 0:
			_tree_tone_next = [sheet, mood, elevation]
		else:
			_start_tree_tone_task(sheet, mood, elevation)
		return
	cancel_tree_tone()
	trees.retone(sheet, mood, elevation)
	_tree_tone_key = key


## Lands any in-flight async tree-tone worker bake synchronously (tests & probes).
func finish_tree_tone() -> bool:
	var ran := false
	while _tree_tone_task >= 0:
		_land_tree_tone()
		ran = true
	return ran


## Abandons any in-flight async tree-tone worker task without blocking the main thread.
func cancel_tree_tone() -> void:
	_unwatch_tree_tone()
	_tree_tone_next = []
	_tree_tone_target = null
	if _tree_tone_task >= 0:
		_abandon(_tree_tone_task)
		_tree_tone_task = -1
	_tree_tone_out = {}


func _start_tree_tone_task(sheet: Dictionary, mood: String, elevation: float) -> void:
	_tree_tone_out = {}
	var job := {"sheet": sheet, "mood": mood, "elevation": elevation}
	_tree_tone_task = WorkerThreadPool.add_task(
		PainterGroundField.run_tree_tone_job.bind(job, _tree_tone_out),
		true,
		"PainterTreeTones.bake"
	)
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null and not tree.process_frame.is_connected(_poll_tree_tone):
		tree.process_frame.connect(_poll_tree_tone)


func _poll_tree_tone() -> void:
	if _tree_tone_task >= 0 and not WorkerThreadPool.is_task_completed(_tree_tone_task):
		return
	_unwatch_tree_tone()
	if _tree_tone_task >= 0:
		_land_tree_tone()


func _land_tree_tone() -> void:
	WorkerThreadPool.wait_for_task_completion(_tree_tone_task)
	var baked: Dictionary = _tree_tone_out.get("baked", {})
	_tree_tone_task = -1
	_tree_tone_out = {}
	_unwatch_tree_tone()
	if _tree_tone_target != null and _tree_tone_target.is_active():
		land_tree_tone_images(_tree_tone_target, baked)
	if not _tree_tone_next.is_empty():
		var nxt := _tree_tone_next
		_tree_tone_next = []
		_start_tree_tone_task(nxt[0], nxt[1], float(nxt[2]))


func _unwatch_tree_tone() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null and tree.process_frame.is_connected(_poll_tree_tone):
		tree.process_frame.disconnect(_poll_tree_tone)


## Cancels any pending trailing building/village scrub retone timer.
func cancel_scrub_aux() -> void:
	_aux_gen += 1
	_aux_pending = []


## Paints or throttles `buildings` and `village` during consecutive-frame same-map/same-sheet/
## same-mood sun elevation drags (at most once per SCRUB_AUX_FRAMES frames, with a trailing settle
## flush). First paint, sheet/mood switches, and discrete clicks always run synchronously.
func paint_aux(
	buildings: PainterBuildings,
	village: PainterVillage,
	map: Node3D,
	state: Dictionary,
	same_map: bool
) -> void:
	var key := [str(state.get("sheet", "")), str(state.get("mood", ""))]
	var frame := Engine.get_process_frames()
	if same_map and key == _aux_key and frame - _aux_frame < SCRUB_AUX_FRAMES:
		_aux_pending = [buildings, village, map, state.duplicate()]
		_aux_gen += 1
		var gen := _aux_gen
		var tree := Engine.get_main_loop() as SceneTree
		if tree != null:
			tree.create_timer(SCRUB_AUX_SETTLE_S).timeout.connect(_on_scrub_aux_timer.bind(gen))
		return
	cancel_scrub_aux()
	_aux_key = key
	_aux_frame = frame
	buildings.paint(map, state)
	village.paint(map, state)


## Immediately flushes any pending throttled building/village scrub retone (tests & probes).
func finish_scrub_aux() -> bool:
	if _aux_pending.is_empty():
		return false
	var p := _aux_pending
	cancel_scrub_aux()
	if is_instance_valid(p[2]):
		_aux_frame = Engine.get_process_frames()
		(p[0] as PainterBuildings).paint(p[2], p[3])
		(p[1] as PainterVillage).paint(p[2], p[3])
	return true


func _on_scrub_aux_timer(gen: int) -> void:
	if gen != _aux_gen:
		return
	finish_scrub_aux()


## Uploads completed worker PainterTreeTones.bake() images in place onto trees._tone_tex[0..1].
static func land_tree_tone_images(trees: PainterTrees, baked: Dictionary) -> void:
	if trees == null or baked.is_empty():
		return
	var ttex: Variant = trees.get(&"_tone_tex")
	if not (ttex is Array) or (ttex as Array).size() < 2:
		return
	var imgs: Array[Image] = [baked["palette"], baked["params"]]
	var recreated := false
	for k in 2:
		var t: ImageTexture = (ttex as Array)[k]
		var im := imgs[k]
		if (
			t != null
			and t.get_format() == im.get_format()
			and Vector2i(t.get_size()) == im.get_size()
		):
			t.update(im)
		else:
			(ttex as Array)[k] = ImageTexture.create_from_image(im)
			recreated = true
	if recreated and trees.has_method(&"_all_materials"):
		for m: ShaderMaterial in trees.call(&"_all_materials"):
			PainterTreeSettle.set_param(m, &"palette", (ttex as Array)[0])
			PainterTreeSettle.set_param(m, &"role_params", (ttex as Array)[1])
