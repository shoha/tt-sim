class_name PainterGroundField
extends RefCounted

## PainterSurfaces' keeper of what the painted ground's FORM is lit from, for one authored
## terrain (card painter-ground-robust; docs/systems/painter.md "Ground shading"):
##   the shading field (GroundShadeField): the normal, slope, convexity and nearest steep face
##   painter_ground.gdshader reads in place of the mesh's, baked from the document's heights and
##   kept current per edit: AuthoredTerrain.ground_edited marks a rectangle, and the next sync()
##   (PainterSurfaces' zone rebuild, once that frame) redoes only the heights that changed in it;
##   the terrain's shadow caster: back faces only while painted (TerrainBackCaster), put back on
##   release().
## Events, never a poll: it follows the terrain's own signals from the first sync() to release().
##
## The worker update (card painter-land-frame). An edit's rect of ASYNC_SAMPLES samples or more (a
## river landing's, about 30000 samples: 44 ms of the landing frame) runs GroundShadeField.update()
## on a WorkerThreadPool task over a clone() of the field and a copy of the heights; the field and
## its texture stay as they were until the frame that finds the task completed adopts the clone
## (polled once a frame while it runs). Edits meanwhile wait in the dirty rect and follow at the
## landing, so the settled field equals the synchronous updates bit for bit (each stage is a pure
## function of the heights: GroundShadeField's header). As PainterZoneMaps' worker build, the main
## thread never waits for a task that has not completed: finish() redoes the job's update here, and
## release() or the predelete abandons it, reaped once it has completed (card painter-edit-hitch4b).

## The samples of a dirty rect from which the update runs on a worker (about 6 ms of GDScript here;
## a held stroke's every-third-frame rect, about 2100 samples, stays synchronous).
const ASYNC_SAMPLES := 4096
## The landform map (GroundFormMap) is rebuilt on a worker while the ground is edited, at most this
## often (ms, from one build's start to the next); the last edit's rebuild follows on a frame once
## the wait has passed. The main thread only copies the heights and uploads the small texture.
const FORM_EVERY_MS := 150

## The tasks let go of before they completed, waited for once each has (_reap()); process wide.
static var _abandoned := PackedInt64Array()

## Shade copies from the derive that changed texels (tests, probes).
var last_copied := 0
## Whole updates from the document's heights (tests, probes).
var whole_updates := 0
## Card river-snap3: the last pour field's rebake, in microseconds (probes).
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
## Card river-snap3: the last pour's field before its carve (_on_pour).
var _pour: GroundShadeField = null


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
## stops (null): the switch-on ground (card terraform-p3-held). Then only a whole bake or update
## reads the document (a new terrain or rebuild, where the document equals the derive); every edit
## after that copies the stage's texels by region (copy_texels), so the stages' intermediates are
## never mixed with copied texels.
func _feed(grid: GroundGrid) -> void:
	if grid == _grid and (grid == null or is_instance_valid(grid)):
		return
	if fed() and _grid.shade_changed.is_connected(_on_shade):
		_grid.shade_changed.disconnect(_on_shade)
		_grid.pour_changed.disconnect(_on_pour)
	_grid = grid
	if grid != null:
		grid.shade_changed.connect(_on_shade)
		grid.pour_changed.connect(_on_pour)
		_whole = true


## Card river-snap3: a snapped fall's carve is revealed with its pour (GroundGrid.reveal), but the
## shading field is the derive's, carve and all: the pool's rim lit as a pale ridge on the grass and
## the notch shaded the face under the lip before the water reached them. While it pours, the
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


## Follows what is dirty (the whole grid, or the dirty rect: on a worker when it is large and
## `worker` allows).
func _bring_up(doc: MapDocument, worker: bool = true) -> void:
	if not _field.matches(doc):
		_field.bake(doc)
	elif _whole:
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
	for material: ShaderMaterial in _materials:
		# Not `field_map`: that name is the village fields' (painter_field.gdshaderinc).
		material.set_shader_parameter(&"shade_map", _field.texture())
		material.set_shader_parameter(&"shade_present", true)
		material.set_shader_parameter(&"form_map", form)
		material.set_shader_parameter(&"form_present", form != null)


## The landform map follows the heights (card look-relief round 2: off the main thread). A new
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


## Lands the landform map's worker build in flight now, waiting for it if it has not completed
## (tests, and a caller that needs the form now); false when none was in flight. Edits since its
## start follow on a frame.
func finish_form() -> bool:
	if _form_task < 0:
		return false
	WorkerThreadPool.wait_for_task_completion(_form_task)
	_form.adopt(_form_job["image"])
	_form_task = -1
	_form_job = {}
	if _form_dirty:
		_watch_form()
	else:
		_unwatch_form()
	return true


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
	if left.is_empty() and tree != null and tree.process_frame.is_connected(PainterGroundField._reap):
		tree.process_frame.disconnect(PainterGroundField._reap)


func _on_ground_edited(rect: Rect2i) -> void:
	_dirty = _dirty.merge(rect) if _dirty.has_area() else rect
	_form_dirty = true


func _on_terrain_child(node: Node) -> void:
	# The skirt is built last by every AuthoredTerrain.build(): the heights may be new. Not while fed:
	# a build frees the grid first (so a build's skirt finds the field unfed), and the other re-add, a
	# water swap's (apply_river_exits), changes no height. A fed field keeps no copy of the heights the
	# derive moved, so a whole update there redid every texel the derive had changed from the document:
	# 35 to 44 ms of deferred work in a river release's swap frame on a 320 ft map, under both water
	# looks (card terraform-p3-falls).
	if str(node.name) == AuthoredTerrain.SKIRT_NAME and not fed():
		_whole = true
		_form_dirty = true
