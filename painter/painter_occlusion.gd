class_name PainterOcclusion
extends RefCounted

## The painted ground's contact occlusion (docs/history/painter_log.md "Grounding").
##
## The sun's shadow darkens the ground only along the sun's direction, so under a crown, round a
## trunk, a rock, a wall or a token's feet the ground would stay as bright as the open meadow and
## everything would read as set on top of the landscape. This host writes the footprints of what
## stands on the ground into a small field the painted ground shader reads with one fetch:
##   r  POOL, the broad shade under and round a crown, a bush, a rock, a house;
##   g  CORE, the tight seam at a trunk's foot, a rock's or a wall's base (a soil tone).
## The field is built on the CPU once per change (the painted trees' install, the scatter's
## applied cells, a structure added or removed, a ground edit), never per frame, at TEXEL_M a
## texel over the map's extent: each footprint is a coverage in [0, 1] whose 0.5 contour is the
## footprint's nominal edge (`cover`), the texels take the maximum. The shader thresholds it
## through the ground's own brush noise, so a pool is a flat stroke-edged shape in the ground's
## deeper shade, not a blur (the painter's ground is flat shapes with firm wandering edges).
## The pool shows ONLY where the ground is in shade: what stands on the ground shuts out the sky,
## not the sun, so the pool deepens each cast shadow at its root and the sunlit ground beside a
## trunk stays lit (a pool there, centered on the trunk while the shadow runs away from the sun,
## reads as a second light). The seam stays in the sun too, lighter, and the shader reads the field
## a little toward the sun so the seam leans to the shadow's side.
## Every pool follows its thing's own shape: a crown's disc, also for the
## trees the painter does not grow (acacia, palm, dead tree: scatter solids by their bark); a rock's
## or a log's rounded box; a building's own plan (PainterFootprint: its walls' feet, never its yard
## or its roof's overhang) as a rounded rectangle whose reach grows with its size and height. The
## yard's skirt and path (painter_yard_ground) read the field too, so the shade at a wall's foot
## shows through the wash laid over it.
## A scatter solid's footprint is each of its BODIES' own: a mesh of three stones is three islands
## (`islands`: stones side by side stay apart though their boxes overlap, only a body mostly inside
## another is part of it, `nested`), each with a seam and a pool no wider than itself
## (`solid_reach`), so a scatter of stones is small marks at the stones, not one oval three times
## the stones' size. A solid's footprint also carries the height of its foot (b, a: the foot's
## height times a weight, and the weight, one over its vertical reach), and the ground shows the
## mark only within that reach of the foot: the field is a plan view, and under stones at a
## cliff's edge the mark would run down the wall. A footprint too small for the field to hold
## (under half a texel) is not drawn at all: its cast shadow and its darker foot ground it.
## On an authored terrain only structures and tokens write into the field: every scatter body and
## a tree's trunk is a site (PainterSites, a dab of its own foot), and a crown and a bush leave
## nothing, grounded by their cast shadows. The pools and seams of trees, bushes and larger bodies
## are a GLB map's.
## Tokens are the only moving things: their feet discs go in a small uniform array refreshed
## when one moved (one pass over the token group a frame, no field rebuild).
## Base gradients (the second half of the look): a trunk, a rock or a log is a step darker over
## its lowest meter, so it grows out of the ground (`base_dark`, in the tree block-in and the
## selector), which the shaders take as a uniform.
##
## MANAGED BY: PainterSurfaces (painter/painter_surfaces.gd). Classic never loads this file.

## Meters a field texel covers on maps up to MAX_SIDE texels across (a stone's own mark is about
## half a meter across, which a half-meter texel cannot place or keep apart from its neighbor's).
## Larger maps (e.g. 512 m) scale texel_m up so the field never exceeds MAX_SIDE x MAX_SIDE.
const TEXEL_M := 0.25
const MAX_SIDE := 1024
## The field's channels: the pool, the seam, the foot's height times its weight, the weight.
const CHANNELS := 4
const POOL_CH := 0
const CORE_CH := 1
const FOOT_CH := 2
## A scatter solid's seam and pool reach (meters past its body): at most these, and at most
## SEAM_BODY and POOL_BODY of the body's narrower half, so a mark is never wider than its stone.
const SEAM_M := 0.22
const SEAM_BODY := 0.5
const POOL_BODY := 1.0
## Seconds of quiet before a changed map's field is rebuilt (growth installs trees every frame).
const REBUILD_DELAY_S := 0.3
## A change is baked whole, not by its dirty rects, when more than MAX_DIRTY footprints changed or
## their rects hold more than FULL_SHARE of the field (a level load, the trees' growth).
const MAX_DIRTY := 48
const FULL_SHARE := 0.3
## A footprint (a mark) is an Array of floats, sorted as such: its shape (DISC or BOX), a disc's
## channel, world x and z, a box's turn and half extents, the pool's reach (a disc's radius), the
## seam's reach, the corners' rounding and the foot (its height times its weight, the weight).
## A small stone is no footprint (PainterSites has the model): a mark
## its size is a texel or two of this field, so it is a SITE instead, a few flat triangles on the
## ground under it (PainterDabs, synced after every rebuild of the field).
const DISC := 0.0
const BOX := 1.0
## Maximum tracked tokens in the O(1) spatial tile grid (1-based index stored in RGBA8 bytes).
const MAX_TOKENS := 255
## Legacy uniform-array capacity kept for PainterGrassMarks and non-grid fallback.
const LEGACY_MAX_TOKENS := 32
## Tile size (meters) and slot count per tile of the spatial token index grid (`tok_grid`, stored
## as 2 adjacent RGBA8 texels per tile so texture width is 2 * gw).
const TOK_TILE_M := 2.0
const TOK_SLOTS := 8
const TOK_GRID_MAX_DIM := 256
## Meters of empty field kept round the map's extent. The shader samples the field with a clamped
## edge, so a footprint cut by the field's last row (a tree near the map's edge) would be repeated
## outward as a thin dark streak running off the map; the margin holds
## every footprint whole (a big crown's disc reaches about 4 m) and leaves the edge row empty.
const EDGE_PAD_M := 8.0
## A scatter solid taller than this (meters) and than TREE_SLENDER of its crown's half width is a
## tree (a dead tree carries no leaf surface to tell it by): a crown's disc, not a box.
const TREE_M := 2.0
const TREE_SLENDER := 1.6
## The seam at a building's walls (meters past them): 0.3 reads as nothing at zoom 16 through the
## yard's wash.
const WALL_SEAM_M := 0.45
## A trunk's seam: TRUNK_SEAM_M plus TRUNK_SEAM_K of the tree's height (meters, its nominal
## radius). It shows in the sun too, so it is a small dab at the foot; at 0.55 m + 5 % it is a
## meter-wide disc that reads as a gray plate beside the trunk.
const TRUNK_SEAM_M := 0.3
const TRUNK_SEAM_K := 0.025
## A tree whose trunk is not known (PainterTreePack's "foot", PainterBodies.trunk_of) takes
## TRUNK_SHARE of its height as its trunk's radius.
const TRUNK_SHARE := 0.025
## Large canopy macro-AO shade domes on authored terrain (POOL_CH only, reduced weight so the
## ground shader's brush threshold breaks the dome softly; small trees and bushes keep none).
const CANOPY_POOL_MIN_HALF_M := 1.5
const CANOPY_POOL_MIN_HEIGHT_M := 4.0
const CANOPY_POOL_RADIUS_SCALE := 0.72
const CANOPY_POOL_MAX_RADIUS_M := 4.2
const CANOPY_POOL_WEIGHT := 0.62
## The yard's ground (PainterBuildings' stand-in of `dressing_ground`), which reads the pool too.
const YARD_KEY := "dressing_ground"
## The sheet's numbers read here (all DEFAULT_NUMBERS).
const POOL := "occ-pool"
const CORE := "occ-core"
const DARK := "occ-dark"
const SOIL := "occ-soil"
const COOL := "occ-cool"
const SHADE := "occ-shade"
const BASE := "base-dark"
const TOKEN_CONTACT := "pool-token-contact"
const TOKEN_CAST := "pool-token-cast"
const TOKEN_SEAT := "token-seat"
const _SCATTER_SIGS: Array[StringName] = [
	&"cells_applied", &"species_added", &"child_entered_tree", &"child_exiting_tree"
]
const _STRUCT_SIGS: Array[StringName] = [&"child_entered_tree", &"child_exiting_tree"]

## Abandoned async bake tasks reaped once completed (main thread never blocks on dropped work).
static var _abandoned: PackedInt64Array = PackedInt64Array()

## Whether every scatter body is a site (PainterSites.site_radius: a dab from its own foot, nothing
## in the field). Set by rebuild(): true on an authored terrain, false on a GLB map.
var all_sites := false
## Which of the two looks is on (the comparison probe switches them; both on is the shipped one).
var ground_on := true
var base_on := true
## World meters per texel of the current field (`TEXEL_M` on maps up to 240 m, scaled at 512 m).
var texel_m := TEXEL_M

var _surfaces: PainterSurfaces = null
var _map: Node3D = null
var _origin := Vector2.ZERO
var _size := Vector2i.ZERO
var _tex: ImageTexture = null
var _queued := false
var _tokens := PackedVector4Array()
## The tokens' cast shadows under the pools (PoolTokenShadows), in _tokens' order.
var _casts := PackedVector4Array()
## The tokens' bodies on the floor (PoolTokenShadows.body_of), in _tokens' order.
var _tok_bodies := PackedVector4Array()
var _tok_grid_tex: ImageTexture = null
var _tok_data_tex: ImageTexture = null
var _token_bounds: Dictionary = {}
var _watching := false
var _numbers: Dictionary = {}
var _count := 0
## A scatter mesh's bodies (islands()), by the mesh's instance id.
var _bodies: Dictionary = {}
## A scatter mesh's triangles and its small bodies' plan sections (_feet_of), by the same id.
var _soups: Dictionary = {}
var _feet: Dictionary = {}
## A scatter tree mesh's trunk (trunk_of), by the mesh's instance id.
var _trunks: Dictionary = {}
## The field's floats (CHANNELS a texel), the sorted marks it was baked from, and the texel window
## the rasterizers may write (the whole field, or one dirty rect).
var _data := PackedFloat32Array()
var _marks: Array = []
var _marks_flat := PackedFloat32Array()
var _last_rgbah := PackedByteArray()
var _win := Rect2i()
## The small stones' dabs (their meshes) and the sites the last rebuild found.
var _dabs := PainterDabs.new()
var _site_count := 0
## A scatter multimesh's marks by its node's id. A multimesh nothing moved in is not walked again.
var _held: Dictionary = {}
## Revision counters & contributor watchers so no-op rebuilds skip find_children & mm.buffer reads.
var _rev_trees := 0
var _rev_solids := 0
var _rev_structs := 0
var _queue_gen := 0
var _dabs_dirty := true
var _solids_check_buffers := true
var _last_sig: Array = []
var _watched_nodes: Dictionary = {}
var _watched_trees: WeakRef = null
var _task := -1
var _task_in: Dictionary = {}
var _task_out: Dictionary = {}
## The last rebuild (stats()).
var _last: Dictionary = {}


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _task >= 0:
		_abandon(_task)
		_task = -1


## Starts following `map` for `surfaces` (a PainterSurfaces); `numbers` is read by retone().
func bind(surfaces: PainterSurfaces, map: Node3D) -> void:
	_surfaces = surfaces
	_map = map
	_watch()
	_watch_contributors()
	queue()


## Forgets the map and clears the ground's field and tokens.
func release() -> void:
	_queued = false
	_queue_gen += 1
	_cancel_task()
	_unwatch_contributors()
	_map = null
	_tex = null
	_tokens = PackedVector4Array()
	_casts = PackedVector4Array()
	_tok_bodies = PackedVector4Array()
	_tok_grid_tex = null
	_tok_data_tex = null
	_token_bounds.clear()
	_bodies.clear()
	_soups.clear()
	_feet.clear()
	_trunks.clear()
	_held.clear()
	_marks = []
	_marks_flat = PackedFloat32Array()
	_last_rgbah = PackedByteArray()
	_data = PackedFloat32Array()
	_last_sig = []
	_dabs_dirty = true
	_solids_check_buffers = true
	_site_count = 0
	_dabs.clear()
	_clear_ground()
	_surfaces = null


## The number of footprints in the last field (tests and the notes).
func footprints() -> int:
	return _count


## The small stones' dabs (tests and the probes).
func dabs() -> PainterDabs:
	return _dabs


## An edit of the terrain's samples in `rect` (none: a new terrain): the dabs standing there are
## laid on the ground again at the next rebuild.
func ground_edited(rect: Rect2i) -> void:
	_dabs.mark(rect)
	_dabs_dirty = true
	_solids_check_buffers = true
	_rev_solids += 1


## The last rebuild (tests, the notes and the edit-cost probe): `texels` rewritten (0: no footprint
## had moved, nothing was baked or uploaded), `whole` (a full bake), `marks`, and the milliseconds
## of its three parts, `collect_ms`, `bake_ms` and `upload_ms`.
func stats() -> Dictionary:
	return _last


## Whether a rebuild is asked for or baking asynchronously on a worker (read by tests & net sync).
func is_queued() -> bool:
	return _queued or _task >= 0


## Whether an async WorkerThreadPool bake is currently in flight.
func is_updating() -> bool:
	return _task >= 0


## Asks for an async rebuild of the field after REBUILD_DELAY_S of quiet.
func queue() -> void:
	if _queued or _map == null:
		return
	_queued = true
	_queue_gen += 1
	var gen := _queue_gen
	var tree := Engine.get_main_loop() as SceneTree
	tree.create_timer(REBUILD_DELAY_S).timeout.connect(_on_rebuild_timer.bind(gen))


func _on_rebuild_timer(gen: int) -> void:
	if not _queued or gen != _queue_gen:
		return
	rebuild_async()


## Lands an in-flight async occlusion bake synchronously (tests, probes); false when idle.
func finish_rebuild() -> bool:
	if _task < 0:
		return false
	_land_task()
	return true


## Number of dropped async tasks waiting to be reaped (tests).
static func abandoned_count() -> int:
	return _abandoned.size()


## Sets the look's tones from the sheet (the mood's numbers at the sun's height).
func retone(sheet: Dictionary, mood: String, elevation: float) -> void:
	_numbers.clear()
	for key: String in [
		POOL, CORE, DARK, SOIL, COOL, SHADE, BASE, TOKEN_CONTACT, TOKEN_CAST, TOKEN_SEAT
	]:
		_numbers[key] = PainterSheet.number(sheet, mood, key, elevation)
	_apply()


## Switches the ground look and the base gradients (the comparison sheet's modes).
func set_mode(ground: bool, base: bool) -> void:
	ground_on = ground
	base_on = base
	_apply()


func _apply() -> void:
	if _surfaces == null or _numbers.is_empty():
		return
	var cool: float = _numbers[COOL]
	var tint := Vector4(1.0 - cool, 1.0, 1.0 - cool * 0.35, _numbers[SHADE])
	var gk := 1.0 if ground_on else 0.0
	var tk := 1.0 if (ground_on or base_on) else 0.0
	var k := Vector4(
		float(_numbers[POOL]) * gk, float(_numbers[CORE]) * gk, _numbers[DARK], _numbers[SOIL]
	)
	for material: ShaderMaterial in _surfaces.ground_materials():
		material.set_shader_parameter(&"occ_k", k)
		material.set_shader_parameter(&"occ_tint", tint)
		var ring := Vector2(float(_numbers[CORE]), float(_numbers[POOL])) * tk
		material.set_shader_parameter(&"tok_k", ring)
		material.set_shader_parameter(
			&"tok_pool", Vector2(_numbers[TOKEN_CONTACT], _numbers[TOKEN_CAST])
		)
		material.set_shader_parameter(&"tok_seat", float(_numbers[TOKEN_SEAT]))
	var yard := _yard_material()
	if yard != null:
		yard.set_shader_parameter(&"occ_k", k)
		yard.set_shader_parameter(&"occ_tint", tint)
	var base := float(_numbers[BASE]) * (1.0 if base_on else 0.0)
	for material: ShaderMaterial in _surfaces.base_materials():
		material.set_shader_parameter(&"base_dark", base)


func _clear_ground() -> void:
	if _surfaces == null:
		return
	var zero := PackedVector4Array()
	zero.resize(LEGACY_MAX_TOKENS)
	for material: ShaderMaterial in _surfaces.ground_materials():
		material.set_shader_parameter(&"occ_present", false)
		material.set_shader_parameter(&"tok_n", 0)
		material.set_shader_parameter(&"tok", zero)
		material.set_shader_parameter(&"tok_cast", zero)
		material.set_shader_parameter(&"tok_body", zero)
		material.set_shader_parameter(&"tok_grid_present", false)
		material.set_shader_parameter(&"tok_grid", null)
		material.set_shader_parameter(&"tok_data", null)
	var yard := _yard_material()
	if yard != null:
		yard.set_shader_parameter(&"occ_present", false)
	for material: ShaderMaterial in _surfaces.base_materials():
		material.set_shader_parameter(&"base_dark", 0.0)


## The yard ground's stand-in (one shared by every structure), null before a yard was painted.
func _yard_material() -> ShaderMaterial:
	var holder: PainterBuildings = _surfaces.buildings() if _surfaces != null else null
	if holder == null:
		return null
	return holder.material_of(YARD_KEY)


# ---------------------------------------------------------------- the field


## Brings the field up to date synchronously (direct callers & tests), using the revision-stamped
## no-op fast path and pure C++17 occlusion_core when active.
func rebuild() -> void:
	_queued = false
	_queue_gen += 1
	_cancel_task()
	_rebuild_impl(false)


## Debounced async rebuild (called by queue()'s timer): runs the < 0.1 ms revision no-op check on
## the main thread and offloads C++17 rasterization + RGBAH packing onto WorkerThreadPool.
func rebuild_async() -> void:
	_queued = false
	_queue_gen += 1
	_rebuild_impl(true)


func _set_last(
	texels: int,
	whole: bool,
	mark_n: int,
	built: int,
	c_ms: float,
	b_ms: float,
	u_ms: float,
	d_ms: float
) -> void:
	_last = {
		"run": int(_last.get("run", 0)) + 1,
		"texels": texels,
		"whole": whole,
		"marks": mark_n,
		"sites": _site_count,
		"dabs_built": built,
		"collect_ms": c_ms,
		"bake_ms": b_ms,
		"upload_ms": u_ms,
		"dabs_ms": d_ms,
		"dabs_parts": _dabs.parts,
	}


func _rebuild_impl(use_worker: bool) -> void:
	if _map == null or _surfaces == null:
		return
	var extent := _surfaces.map_extent()
	if extent.x <= 0.0 or extent.y <= 0.0:
		return
	var t0 := Time.get_ticks_usec()
	_watch_contributors()
	var terrain := _map.get_node_or_null(^"AuthoredTerrain") as AuthoredTerrain
	var sites_mode := terrain != null
	var moving := _scatter_moving()
	var sig := _contributor_sig(extent, sites_mode)
	if _tex != null and _task < 0 and not _dabs_dirty and not moving and sig == _last_sig:
		@warning_ignore("integer_division")
		var mn := _marks_flat.size() / 12 if not _marks_flat.is_empty() else _marks.size()
		_set_last(0, false, mn, 0, (Time.get_ticks_usec() - t0) / 1000.0, 0.0, 0.0, 0.0)
		return
	var step := field_step(extent)
	var layout := field_layout(extent)
	_follow_pools(layout, step)
	_count = 0
	var marks: Array = []
	var sites: Array = []
	if all_sites != sites_mode:
		all_sites = sites_mode
		_held.clear()
	_add_trees(marks, sites)
	_add_solids(marks, sites)
	_add_structures(marks)
	_solids_check_buffers = false
	var t1 := Time.get_ticks_usec()
	var size := Vector2i(roundi(layout.size.x), roundi(layout.size.y))
	var dabs_t0 := Time.get_ticks_usec()
	_site_count = sites.size()
	var built := _dabs.sync(_map, terrain, _surfaces.dab_material(), sites)
	var dabs_ms := (Time.get_ticks_usec() - dabs_t0) / 1000.0
	_dabs_dirty = false
	if use_worker and WaterBodiesNative.occlusion_active():
		_start_bake_task(
			layout.position, size, step, marks, sig, (t1 - t0) / 1000.0, built, dabs_ms
		)
		return
	var texels := update(layout.position, size, marks, step, true)
	var t2 := Time.get_ticks_usec()
	if texels > 0 or _tex == null:
		_upload()
	_hand_over()
	_apply()
	var t3 := Time.get_ticks_usec()
	_last_sig = sig
	_set_last(
		texels,
		texels == size.x * size.y,
		marks.size(),
		built,
		(t1 - t0) / 1000.0,
		(t2 - t1) / 1000.0,
		(t3 - t2) / 1000.0,
		dabs_ms
	)
	if moving:
		queue()


func _bake_args(
	origin: Vector2, size: Vector2i, step: float, marks: Array, pack_rgbah: bool
) -> Dictionary:
	return {
		"origin": origin,
		"size": size,
		"texel_m": maxf(step, TEXEL_M),
		"prev_origin": _origin,
		"prev_size": _size,
		"prev_texel_m": texel_m,
		"prev_marks": _marks_flat,
		"new_marks": pack_marks_flat(marks),
		"pack_rgbah": pack_rgbah,
		"force_pack_rgbah": pack_rgbah and _tex == null,
	}


func _start_bake_task(
	origin: Vector2,
	size: Vector2i,
	step: float,
	marks: Array,
	sig: Array,
	collect_ms: float,
	dabs_built: int,
	dabs_ms: float
) -> void:
	_cancel_task()
	_task_in = _bake_args(origin, size, step, marks, true)
	_task_in["data"] = _data.duplicate()
	_task_in["meta"] = [sig, marks.size(), collect_ms, dabs_built, dabs_ms]
	_task_in.make_read_only()
	_task_out = {}
	_task = WorkerThreadPool.add_task(
		PainterOcclusion._run_bake_task.bind(_task_in.duplicate(), _task_out),
		true,
		"PainterOcclusion.bake"
	)
	_watch_task(true)


static func _run_bake_task(job: Dictionary, out: Dictionary) -> void:
	var t0 := Time.get_ticks_usec()
	var work_data: PackedFloat32Array = job["data"]
	out["res"] = WaterBodiesNative.bake_occlusion(job, work_data)
	out["data"] = work_data
	out["bake_ms"] = (Time.get_ticks_usec() - t0) / 1000.0


func _watch_task(on: bool) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return
	if on and not tree.process_frame.is_connected(_poll_task):
		tree.process_frame.connect(_poll_task)
	elif not on and tree.process_frame.is_connected(_poll_task):
		tree.process_frame.disconnect(_poll_task)


func _poll_task() -> void:
	if _task >= 0 and not WorkerThreadPool.is_task_completed(_task):
		return
	_watch_task(false)
	if _task >= 0:
		_land_task()


func _land_task() -> void:
	WorkerThreadPool.wait_for_task_completion(_task)
	var job := _task_in
	var out := _task_out
	_task = -1
	_task_in = {}
	_task_out = {}
	_watch_task(false)
	if _map == null or _surfaces == null:
		return
	var res: Dictionary = out.get("res", {})
	var meta: Array = job["meta"]
	lay_out(job["origin"], job["size"], float(job["texel_m"]))
	_data = out.get("data", _data)
	_marks_flat = res.get("sorted_marks", PackedFloat32Array())
	_marks = []
	_last_rgbah = res.get("rgbah", PackedByteArray())
	var texels := int(res.get("texels", 0))
	var t0 := Time.get_ticks_usec()
	if texels > 0 or _tex == null:
		_upload()
	_hand_over()
	_apply()
	_last_sig = meta[0]
	_set_last(
		texels,
		bool(res.get("whole", false)),
		int(meta[1]),
		int(meta[3]),
		float(meta[2]),
		float(out.get("bake_ms", 0.0)),
		(Time.get_ticks_usec() - t0) / 1000.0,
		float(meta[4])
	)
	if _scatter_moving():
		queue()


func _cancel_task() -> void:
	_watch_task(false)
	if _task >= 0:
		_abandon(_task)
	_task = -1
	_task_in = {}
	_task_out = {}


static func _abandon(task: int) -> void:
	_abandoned.append(task)
	_reap_abandoned()
	var tree := Engine.get_main_loop() as SceneTree
	if not _abandoned.is_empty() and tree != null:
		if not tree.process_frame.is_connected(PainterOcclusion._reap_abandoned):
			tree.process_frame.connect(PainterOcclusion._reap_abandoned)


static func _reap_abandoned() -> void:
	var left := PackedInt64Array()
	for task in _abandoned:
		if WorkerThreadPool.is_task_completed(task):
			WorkerThreadPool.wait_for_task_completion(task)
		else:
			left.append(task)
	_abandoned = left
	var tree := Engine.get_main_loop() as SceneTree
	if left.is_empty() and tree != null:
		if tree.process_frame.is_connected(PainterOcclusion._reap_abandoned):
			tree.process_frame.disconnect(PainterOcclusion._reap_abandoned)


func _on_solids_dirty(_a: Variant = null) -> void:
	_solids_check_buffers = true
	_rev_solids += 1


func _on_trees_dirty() -> void:
	_rev_trees += 1


func _on_structs_dirty(_node: Node = null) -> void:
	_rev_structs += 1


static func _wire_sigs(node: Node, sigs: Array[StringName], cb: Callable, on: bool) -> void:
	for s in sigs:
		if not node.has_signal(s):
			continue
		if on and not node.is_connected(s, cb):
			node.connect(s, cb)
		elif not on and node.is_connected(s, cb):
			node.disconnect(s, cb)


func _watch_contributors() -> void:
	if _surfaces == null:
		return
	var thost := _surfaces.trees()
	var cur: Object = _watched_trees.get_ref() if _watched_trees != null else null
	if thost != null and cur != thost:
		if cur != null and cur.changed.is_connected(_on_trees_dirty):
			cur.changed.disconnect(_on_trees_dirty)
		if not thost.changed.is_connected(_on_trees_dirty):
			thost.changed.connect(_on_trees_dirty)
		_watched_trees = weakref(thost)
		_rev_trees += 1
	for scatter: Node in _surfaces.scatters():
		if is_instance_valid(scatter) and not _watched_nodes.has(scatter.get_instance_id()):
			_watched_nodes[scatter.get_instance_id()] = [
				weakref(scatter), _SCATTER_SIGS, _on_solids_dirty
			]
			_wire_sigs(scatter, _SCATTER_SIGS, _on_solids_dirty, true)
			_rev_solids += 1
	var bhost := _surfaces.buildings()
	var structs: Node = bhost._structures if bhost != null else null
	if (
		structs != null
		and is_instance_valid(structs)
		and not _watched_nodes.has(structs.get_instance_id())
	):
		_watched_nodes[structs.get_instance_id()] = [
			weakref(structs), _STRUCT_SIGS, _on_structs_dirty
		]
		_wire_sigs(structs, _STRUCT_SIGS, _on_structs_dirty, true)
		_rev_structs += 1


func _unwatch_contributors() -> void:
	var thost: Object = _watched_trees.get_ref() if _watched_trees != null else null
	if thost != null and thost.changed.is_connected(_on_trees_dirty):
		thost.changed.disconnect(_on_trees_dirty)
	_watched_trees = null
	for entry: Array in _watched_nodes.values():
		var node := (entry[0] as WeakRef).get_ref() as Node
		if node != null:
			_wire_sigs(node, entry[1], entry[2], false)
	_watched_nodes.clear()


func _contributor_sig(extent: Vector2, sites_mode: bool) -> Array:
	var thost := _surfaces.trees()
	var s_ids: Array = []
	for sc: Node in _surfaces.scatters():
		if is_instance_valid(sc):
			s_ids.append(sc.get_instance_id())
	var st_sig: Array = []
	var bhost := _surfaces.buildings()
	var structs: Node = bhost._structures if bhost != null else null
	if structs != null and is_instance_valid(structs):
		for child: Node in structs.get_children():
			var root := child as Node3D
			if root != null and root.is_inside_tree():
				st_sig.append([root.get_instance_id(), root.global_transform])
	return [
		extent,
		sites_mode,
		_rev_trees,
		thost.trees.size() if thost != null else 0,
		_rev_solids,
		s_ids,
		_surfaces.solid_meshes(),
		_rev_structs,
		st_sig,
	]


## Points the shared light pools (LightPoolField) at this map: the contact field's rect, and its
## walls and structures as what stops a pool (collected only when the pools have sources). The
## shared field outlives a map, so the callable holds weak references: a lambda that captured the
## nodes themselves errors when called after they are freed, whatever it checks inside.
func _follow_pools(layout: Rect2, step: float = TEXEL_M) -> void:
	var map_ref: WeakRef = weakref(_map)
	var holder := _surfaces.buildings()
	var structures: Node = holder._structures if holder != null else null
	var structures_ref: WeakRef = weakref(structures) if structures != null else null
	LightPoolField.shared().set_map(
		Rect2(layout.position, layout.size * step),
		func() -> Array[PackedVector2Array]:
			var map := map_ref.get_ref() as Node3D
			if map == null:
				return [] as Array[PackedVector2Array]
			var held: Node = structures_ref.get_ref() as Node if structures_ref != null else null
			return LightPoolOccluders.of_map(map, held)
	)


## Whether any scatter instance is in a grow-in or a shrink-out (ScatterShrink) now.
func _scatter_moving() -> bool:
	if ScatterShrink.running > 0:
		return true
	for scatter: Node in _surfaces.scatters():
		if is_instance_valid(scatter) and scatter.has_method("is_growing") and scatter.is_growing():
			return true
	return false


## Packs Array-of-12-float marks into a flat PackedFloat32Array for pure C++17 occlusion_core.
static func pack_marks_flat(marks: Array) -> PackedFloat32Array:
	return WaterBodiesNative.pack_occlusion_marks(marks)


## Bakes `marks` into the field laid out at `origin`, `size` texels across, and returns the texels
## it rewrote: none when no mark moved since the last bake, the rects of the marks that did when
## they are few, the whole field when its layout changed or too much did. Uses pure C++17
## occlusion_core via WaterBodiesNative when active, with an exact GDScript fallback.
func update(
	origin: Vector2, size: Vector2i, marks: Array, step: float = TEXEL_M, pack_rgbah: bool = false
) -> int:
	var eff_step := maxf(step, TEXEL_M)
	if WaterBodiesNative.occlusion_active():
		var res := WaterBodiesNative.bake_occlusion(
			_bake_args(origin, size, eff_step, marks, pack_rgbah), _data
		)
		if not res.is_empty():
			lay_out(origin, size, eff_step)
			_marks_flat = res["sorted_marks"]
			_marks = []
			_last_rgbah = res["rgbah"]
			return int(res["texels"])
	_marks_flat = PackedFloat32Array()
	_last_rgbah = PackedByteArray()
	var gd := WaterBodiesNative.bake_occlusion_gdscript(
		origin, size, eff_step, marks, _origin, _size, texel_m, _marks, _data
	)
	lay_out(origin, size, eff_step)
	_marks = marks
	_data = gd["data"]
	return int(gd["texels"])


## Lays the field out: its first texel's corner (world x, z), its size in texels, its world step
## per texel, and the whole of it open to the rasterizers.
func lay_out(origin: Vector2, size: Vector2i, step: float = TEXEL_M) -> void:
	_origin = origin
	_size = size
	texel_m = maxf(step, TEXEL_M)
	_win = Rect2i(Vector2i.ZERO, size)


## A disc's mark: channel `ch`, nominal radius `r` (meters) at world (x, z), optional peak
## coverage `weight` in (0, 1] (stored in slot 9; 0 or 1 means full coverage).
static func disc(ch: int, x: float, z: float, r: float, weight := 1.0) -> Array:
	return [DISC, float(ch), x, z, 0.0, 0.0, 0.0, r, 0.0, clampf(weight, 0.0, 1.0), 0.0, 0.0]


## A box's mark: half extents `half` in its own x and z, turned by `yaw` about +y at world (x, z),
## its corners rounded by `corner` meters, grown by `reach` (x the pool's, y the seam's, a negative
## one for none), with its `foot` (the foot's height times its weight, the weight; zero for none).
static func box(
	x: float,
	z: float,
	yaw: float,
	half: Vector2,
	reach: Vector2,
	corner: float,
	foot := Vector2.ZERO
) -> Array:
	return [BOX, 0.0, x, z, yaw, half.x, half.y, reach.x, reach.y, corner, foot.x, foot.y]


## `rects` with every two that meet made one, and those without area dropped.
static func joined(rects: Array[Rect2i]) -> Array[Rect2i]:
	return WaterBodiesNative.join_occlusion_rects(rects)


## Writes a mark into `data` (the window's texels of it).
func _draw(data: PackedFloat32Array, mark: Array) -> void:
	WaterBodiesNative.raster_occlusion_mark(data, _origin, _size, texel_m, _win, mark)


## The field as a texture: uses pre-packed C++17 RGBAH bytes directly when available (zero 16 MB
## copy & conversion on main thread), falling back to RGBAF -> RGBAH conversion otherwise.
func _upload() -> void:
	var expected_bytes := _size.x * _size.y * CHANNELS * 2
	var image: Image
	if _last_rgbah.size() == expected_bytes:
		image = Image.create_from_data(_size.x, _size.y, false, Image.FORMAT_RGBAH, _last_rgbah)
	else:
		image = Image.create_from_data(
			_size.x, _size.y, false, Image.FORMAT_RGBAF, _data.to_byte_array()
		)
		image.convert(Image.FORMAT_RGBAH)
	if _tex == null or _tex.get_size() != Vector2(_size) or _tex.get_format() != image.get_format():
		_tex = ImageTexture.create_from_image(image)
	else:
		_tex.update(image)


## Hands the field to the ground's materials and the yard's (also one made since the last bake).
func _hand_over() -> void:
	var targets := _surfaces.ground_materials()
	var yard := _yard_material()
	if yard != null:
		targets.append(yard)
	for material: ShaderMaterial in targets:
		material.set_shader_parameter(&"occ_map", _tex)
		material.set_shader_parameter(&"occ_origin", _origin)
		material.set_shader_parameter(&"occ_step", texel_m)
		material.set_shader_parameter(&"occ_present", true)


## World meters per field texel for a map `extent` meters across: `TEXEL_M` up to `MAX_SIDE`
## texels per axis, scaling smoothly above so 512 m maps stay capped at `MAX_SIDE x MAX_SIDE`.
static func field_step(extent: Vector2) -> float:
	var pad := Vector2(EDGE_PAD_M, EDGE_PAD_M)
	var span := extent + pad * 2.0
	return maxf(TEXEL_M, maxf(span.x, span.y) / float(MAX_SIDE))


## The field's layout for a map `extent` meters across: position the world (x, z) of its first
## texel's corner, size its width and height in texels (the extent plus EDGE_PAD_M on every side,
## capped at MAX_SIDE per axis via field_step()).
static func field_layout(extent: Vector2) -> Rect2:
	var pad := Vector2(EDGE_PAD_M, EDGE_PAD_M)
	var span := extent + pad * 2.0
	var step := field_step(extent)
	var cells := Vector2(
		mini(ceili(span.x / step - 1e-4), MAX_SIDE), mini(ceili(span.y / step - 1e-4), MAX_SIDE)
	)
	return Rect2(-extent * 0.5 - pad, cells)


## The painted trees and bushes: a pool under the crown's projection (center halfway from the
## trunk to the crown's middle), and the trunk's foot (a site on an authored terrain, `_tree`).
## A bush is `_bush`: nothing on an authored terrain.
func _add_trees(marks: Array, sites: Array) -> void:
	var host := _surfaces.trees()
	if host == null:
		return
	var trees: Dictionary = host.trees
	for key: Vector3i in trees:
		var t: Dictionary = trees[key]
		var p: Vector3 = t["pos"]
		var basis: Basis = t.get("basis", Basis.IDENTITY)
		var inst_scale := basis.x.length()
		var box: AABB = (t["d"] as Dictionary)["aabb"]
		var half := maxf(box.size.x, box.size.z) * 0.5 * inst_scale
		var mid := basis * box.get_center()
		_count += 1
		if bool(t["bush"]):
			_bush(marks, p.x + mid.x, p.z + mid.z, half)
			continue
		# The trunk's foot and radius from the stem's first point (PainterTreePack's "foot").
		var foot: Vector3 = (t["d"] as Dictionary).get("foot", Vector3.ZERO)
		var foot_off := basis * Vector3(foot.x, 0.0, foot.y)
		_tree(
			marks,
			sites,
			Vector3(p.x + foot_off.x, p.y, p.z + foot_off.z),
			Vector3(p.x + mid.x, p.y, p.z + mid.z),
			half,
			box.size.y * inst_scale,
			foot.z * inst_scale
		)


## Rocks, logs and stumps of the scatter: each body of the mesh (`islands`) a box rounded by its
## narrower half (a stone round, a log a capsule), a pool round it and a seam at its foot, neither
## wider than the body (`solid_reach`), shown only near the height of its foot. A tree the painter
## does not grow (its mesh carries a leaf surface beside its bark, or it is tall and slender:
## TREE_M) gets a crown's disc.
func _add_solids(marks: Array, sites: Array) -> void:
	var meshes := _surfaces.solid_meshes()
	var held := {}
	if not meshes.is_empty():
		var check_buf := _solids_check_buffers or _scatter_moving()
		for scatter: Node in _surfaces.scatters():
			if not is_instance_valid(scatter):
				continue
			_collect_solid_nodes(scatter, meshes, check_buf, held, marks, sites)
	_held = held


func _collect_solid_nodes(
	parent: Node, meshes: Dictionary, check_buf: bool, held: Dictionary, marks: Array, sites: Array
) -> void:
	for child: Node in parent.get_children():
		if child is MultiMeshInstance3D:
			var mmi := child as MultiMeshInstance3D
			var mm := mmi.multimesh
			if mm == null or mm.mesh == null or not meshes.has(mm.mesh.get_instance_id()):
				continue
			var id := mm.mesh.get_instance_id()
			var mm_id := mm.get_instance_id()
			var inst_n := mm.instance_count
			var to_world := mmi.global_transform
			var nid := mmi.get_instance_id()
			var was: Array = _held.get(nid, [])
			var same: bool = (
				not was.is_empty()
				and was[0] == to_world
				and was[1] == mm_id
				and was[2] == id
				and int(was[4]) == inst_n
			)
			var buffer := PackedFloat32Array()
			if same and check_buf:
				buffer = mm.buffer
				same = not (was[6] as PackedFloat32Array).is_empty() and was[6] == buffer
			if not same:
				if buffer.is_empty() and check_buf:
					buffer = mm.buffer
				var own_sites: Array = []
				var own := _solids_of(mm, to_world, bool(meshes[id]), own_sites)
				was = [to_world, mm_id, id, own, inst_n, own_sites, buffer]
			held[nid] = was
			marks.append_array(was[3])
			sites.append_array(was[5])
			_count += int(was[4])
		elif child.get_child_count() > 0:
			_collect_solid_nodes(child, meshes, check_buf, held, marks, sites)


## The marks of one scatter multimesh whose node stands at `to_world`; its small stones go to
## `sites` (PainterSites.site()).
func _solids_of(mm: MultiMesh, to_world: Transform3D, leafy: bool, sites: Array) -> Array:
	var out: Array = []
	var id := mm.mesh.get_instance_id()
	var box := mm.mesh.get_aabb()
	if not _bodies.has(id):
		_bodies[id] = PainterBodies.islands(mm.mesh)
	var bodies: Array[AABB] = _bodies[id]
	for i in mm.instance_count:
		var xf := to_world * mm.get_instance_transform(i)
		var scale := Vector3(xf.basis.x.length(), xf.basis.y.length(), xf.basis.z.length())
		var whole := Vector2(box.size.x * scale.x, box.size.z * scale.z) * 0.5
		var height := box.size.y * scale.y
		if leafy or (height > TREE_M and height > TREE_SLENDER * maxf(whole.x, whole.y)):
			if not _trunks.has(id):
				_trunks[id] = PainterBodies.trunk_of(mm.mesh)
			var ring: Vector3 = _trunks[id]
			var at := xf * Vector3(ring.x, box.position.y, ring.y)
			var r := ring.z * sqrt(scale.x * scale.z)
			_tree(out, sites, at, xf * box.get_center(), maxf(whole.x, whole.y), height, r)
			continue
		var yaw := atan2(xf.basis.x.z, xf.basis.x.x)
		var upright := xf.basis.y.y > 0.98 * scale.y
		for b in bodies.size():
			var body := bodies[b]
			var half3 := body.size * scale * 0.5
			var foot := PackedFloat32Array()
			if PainterSites.site_radius(Vector2(half3.x, half3.z), all_sites) > 0.0:
				foot = _feet_of(mm.mesh, b, body)
			_solid(
				out,
				sites,
				xf * body.get_center(),
				yaw,
				half3,
				foot,
				Vector2(sqrt(scale.x * scale.z), 1.0 if upright else 0.0)
			)
	return out


## The plan sections of body `b` (`body`, one of islands()) of a scatter mesh (PainterSites.feet),
## made the first time a stone that small is seen: the mesh's triangles whose middle lies in the
## body's box, cut at a few heights.
func _feet_of(mesh: Mesh, b: int, body: AABB) -> PackedFloat32Array:
	var id := mesh.get_instance_id()
	if not _feet.has(id):
		_feet[id] = {}
	var known: Dictionary = _feet[id]
	if known.has(b):
		return known[b]
	if not _soups.has(id):
		_soups[id] = PainterBodies.soup(mesh)
	var soup: PackedVector3Array = _soups[id]
	var inside := body.grow(0.01)
	var own := PackedVector3Array()
	for t in range(0, soup.size() - 2, 3):
		if inside.has_point((soup[t] + soup[t + 1] + soup[t + 2]) / 3.0):
			own.append(soup[t])
			own.append(soup[t + 1])
			own.append(soup[t + 2])
	known[b] = PainterSites.feet(own, body)
	return known[b]


## One body of a scatter solid: its middle `c` (world), its turn and its half size (meters). On an
## authored terrain a body is no mark in the field: it goes to `sites`, with its measured foot
## when `sections` holds its body's (PainterSites.feet; `stand` is then its plan scale and 1 for an
## upright one). On a GLB map only a small stone does; a larger body keeps its box in the field.
func _solid(
	marks: Array,
	sites: Array,
	c: Vector3,
	yaw: float,
	half3: Vector3,
	sections := PackedFloat32Array(),
	stand := Vector2.ONE
) -> void:
	var half := Vector2(half3.x, half3.z)
	var corner := minf(half.x, half.y)
	if all_sites or PainterSites.holds(half):
		# Its own mark, as geometry (PainterDabs), from its own foot.
		var r := PainterSites.site_radius(half, all_sites)
		if r > 0.0:
			var plain := PainterSites.site(c.x, c.z, r, c.y - 0.5 * half3.y, half3.y)
			if sections.is_empty():
				sites.append(plain)
			else:
				sites.append(
					PainterSites.measured(plain, half3.y, yaw, stand.x, stand.y > 0.5, sections)
				)
		return
	var reach := solid_reach(half)
	if corner + reach.x < 0.5 * TEXEL_M:
		return
	# The ground a bedded stone stands on lies between its underside and about its middle: the
	# mark shows within half the body's height and its seam's reach of that. (With the body's
	# width added it would still run half a meter down the wall under stones on a ledge.)
	var up := 0.5 * half3.y + reach.x
	var foot := Vector2((c.y - 0.5 * half3.y) / up, 1.0 / up)
	marks.append(box(c.x, c.z, yaw, half, Vector2(reach.y, reach.x), corner, foot))


## A scatter solid's reaches (meters past a body of half size `half`): x the seam's, y the pool's.
## Each is its old fixed reach, capped by the body's narrower half, so a boulder keeps its seam
## and a small stone's mark is about the stone's size.
static func solid_reach(half: Vector2) -> Vector2:
	var corner := minf(half.x, half.y)
	return Vector2(
		minf(SEAM_M, SEAM_BODY * corner), minf(0.45 + 0.35 * half.length(), POOL_BODY * corner)
	)


## A tree, as the painted trees' (_add_trees), its trunk's foot at `foot` of radius `trunk_r`
## (meters; 0 when unknown), its crown's middle at `crown`. On an authored terrain the foot is a
## site under the one contact rule (PainterSites.trunk: the trunk's disc grown by a sliver, a third
## of it away from the sun) and the tree writes NOTHING into the field: the cast shadow grounds
## the tree, and a crown pool would show only as a deeper oval inside the shade, detached from the
## trunk under a low sun. On a GLB map, which has no heightfield to lay a dab on, it keeps the
## field's pool (a disc under the crown's projection, centered halfway from the foot to the
## crown's middle) and the seam disc at the foot.
func _tree(
	marks: Array,
	sites: Array,
	foot: Vector3,
	crown: Vector3,
	half: float,
	height: float,
	trunk_r: float
) -> void:
	if all_sites:
		var r := trunk_r if trunk_r > 0.0 else TRUNK_SHARE * height
		sites.append(PainterSites.trunk(foot.x, foot.z, r, foot.y))
		if half >= CANOPY_POOL_MIN_HALF_M and height >= CANOPY_POOL_MIN_HEIGHT_M:
			var dome_r := minf(half * CANOPY_POOL_RADIUS_SCALE + 0.35, CANOPY_POOL_MAX_RADIUS_M)
			marks.append(
				disc(
					POOL_CH,
					(foot.x + crown.x) * 0.5,
					(foot.z + crown.z) * 0.5,
					dome_r,
					CANOPY_POOL_WEIGHT
				)
			)
		return
	marks.append(
		disc(POOL_CH, (foot.x + crown.x) * 0.5, (foot.z + crown.z) * 0.5, half * 0.5 + 0.5)
	)
	marks.append(disc(CORE_CH, foot.x, foot.z, trunk_seam(height)))


## A painted bush whose plan's middle is at world (x, z), `half` meters across its wider half. On an
## authored terrain it writes NOTHING into the field and is no site (a pool, its own disc grown a
## third, would read as a ring round the bush in its shade, and the bush has no stem to mark; its
## own cast shadow grounds it, as a boulder's and a tree's do). On a GLB map
## it keeps that pool and a seam disc just inside its plan.
func _bush(marks: Array, x: float, z: float, half: float) -> void:
	if all_sites:
		return
	marks.append(disc(POOL_CH, x, z, half * 1.35))
	marks.append(disc(CORE_CH, x, z, half * 0.95))


## The nominal radius (meters) of the seam at the foot of a trunk `height` meters tall.
static func trunk_seam(height: float) -> float:
	return TRUNK_SEAM_M + TRUNK_SEAM_K * height


## Structures: each one's own plan (PainterFootprint: its walls' feet, a rounded rectangle), a pool
## reaching a little past its walls (more for a larger, taller one) and a seam at them.
func _add_structures(marks: Array) -> void:
	var holder := _surfaces.buildings()
	if holder == null:
		return
	var structures := holder._structures
	if structures == null or not is_instance_valid(structures):
		return
	for child: Node in structures.get_children():
		var root := child as Node3D
		if root == null or not root.is_inside_tree():
			continue
		var plan := PainterFootprint.of_structure(root)
		if plan.is_empty():
			continue
		var c: Vector2 = plan["center"]
		var half: Vector2 = plan["half"]
		var yaw: float = plan["yaw"]
		var corner: float = plan["corner"]
		var reach := PainterFootprint.reach(half, float(plan["height"]), String(root.name))
		_count += 1
		marks.append(box(c.x, c.y, yaw, half, Vector2(reach, WALL_SEAM_M), corner))


## Half the width (meters) of the band a footprint of `reach` falls off over: 0.45 of the reach,
## and at least half a texel, so a small mark's edge is still held by the field.
static func soft(reach: float, step: float = TEXEL_M) -> float:
	return maxf(0.45 * reach, 0.5 * step)


## The coverage `d` meters from a footprint whose nominal reach is `reach`: 1 inside, 0.5 at the
## reach, 0 past the band (`soft`).
static func cover(d: float, reach: float, step: float = TEXEL_M) -> float:
	var band := soft(reach, step)
	return 1.0 - smoothstep(reach - band, reach + band, d)


## The further edge (meters past the body) of a box's two bands (`reach`: x the pool's, y the
## seam's, a negative one has none).
static func far_of(reach: Vector2, step: float = TEXEL_M) -> float:
	var far := -INF
	if reach.x >= 0.0:
		far = reach.x + soft(reach.x, step)
	if reach.y >= 0.0:
		far = maxf(far, reach.y + soft(reach.y, step))
	return far


## Writes a disc of nominal radius `r` (meters) at world (x, z) into channel `ch` of `data`
## (CHANNELS floats a texel) scaled by peak `weight`, keeping the maximum, inside the window.
func _disc(data: PackedFloat32Array, ch: int, x: float, z: float, r: float, weight := 1.0) -> void:
	WaterBodiesNative.raster_occlusion_disc(
		data, _origin, _size, texel_m, _win, ch, x, z, r, weight
	)


# ---------------------------------------------------------------- tokens


func _watch() -> void:
	if _watching:
		return
	_watching = true
	(Engine.get_main_loop() as SceneTree).process_frame.connect(_on_frame)


func _on_frame() -> void:
	if _map == null or _surfaces == null:
		_watching = false
		(Engine.get_main_loop() as SceneTree).process_frame.disconnect(_on_frame)
		return
	var tree := _map.get_tree()
	if tree == null:
		return
	var now := PackedVector4Array()
	var bodies := PackedVector4Array()
	for node: Node in tree.get_nodes_in_group(BoardToken.GROUP_NAME):
		var token := node as BoardToken
		if token == null or token.rigid_body == null or not token.rigid_body.is_inside_tree():
			continue
		var info := _bounds_of(token)
		if info.is_empty():
			continue
		var gt := token.rigid_body.global_transform
		var c: Vector3 = info["center"]
		var feet := gt * (c - Vector3(0.0, float(info["half_height"]), 0.0))
		var at := gt * c
		now.append(Vector4(at.x, at.z, float(info["radius"]) * 0.7, feet.y))
		bodies.append(PoolTokenShadows.body_of(gt.basis, info.get("half", Vector2.ZERO)))
		if now.size() >= MAX_TOKENS:
			break
	var casts := PoolTokenShadows.casts(now, bodies, LightPoolField.shared())
	if now == _tokens and casts == _casts and bodies == _tok_bodies:
		return
	_tokens = now
	_casts = casts
	_tok_bodies = bodies
	var legacy_n := mini(now.size(), LEGACY_MAX_TOKENS)
	var padded := PackedVector4Array()
	var cast_padded := PackedVector4Array()
	var body_padded := PackedVector4Array()
	padded.resize(LEGACY_MAX_TOKENS)
	cast_padded.resize(LEGACY_MAX_TOKENS)
	body_padded.resize(LEGACY_MAX_TOKENS)
	for i in legacy_n:
		padded[i] = now[i]
		cast_padded[i] = casts[i]
		body_padded[i] = bodies[i]
	var has_grid := not now.is_empty()
	var grid_info := {}
	if has_grid:
		grid_info = pack_token_grid(now, casts, bodies)
		var gsz: Vector2i = grid_info["tex_size"]
		var grid_img := Image.create_from_data(
			gsz.x, gsz.y, false, Image.FORMAT_RGBA8, grid_info["grid_bytes"]
		)
		_tok_grid_tex = PainterWaterPack.fill(_tok_grid_tex, grid_img)
		var data_img := Image.create_from_data(
			3, now.size(), false, Image.FORMAT_RGBAF, grid_info["data_bytes"]
		)
		_tok_data_tex = PainterWaterPack.fill(_tok_data_tex, data_img)
	else:
		_tok_grid_tex = null
		_tok_data_tex = null
	for material: ShaderMaterial in _surfaces.ground_materials():
		material.set_shader_parameter(&"tok", padded)
		material.set_shader_parameter(&"tok_cast", cast_padded)
		material.set_shader_parameter(&"tok_body", body_padded)
		material.set_shader_parameter(&"tok_n", legacy_n)
		material.set_shader_parameter(&"tok_grid_present", has_grid)
		material.set_shader_parameter(&"tok_grid", _tok_grid_tex if has_grid else null)
		material.set_shader_parameter(&"tok_data", _tok_data_tex if has_grid else null)
		if has_grid:
			material.set_shader_parameter(&"tok_grid_origin", grid_info["origin"])
			material.set_shader_parameter(&"tok_grid_inv_step", grid_info["inv_step"])


## Packs up to MAX_TOKENS tokens into a 2 m spatial tile index grid (2 adjacent RGBA8 texels per
## tile = 8 1-based slots) and a 3 x N RGBA32F data table (col 0 = tok, col 1 = tok_cast, col 2 =
## tok_body). Pure.
static func pack_token_grid(
	tokens: PackedVector4Array, casts: PackedVector4Array, bodies: PackedVector4Array
) -> Dictionary:
	return WaterBodiesNative.pack_token_grid(
		tokens, casts, bodies, MAX_TOKENS, TOK_TILE_M, TOK_SLOTS, TOK_GRID_MAX_DIM
	)


## A token's footprint in its body's space ({center, radius, half_height, half}), cached by the
## body's id (its size is fixed). The footprint is its collision shapes' box in the body's own
## space, as the pin's: a skinned model's mesh bounds are its rest pose's, and Venusaur's read a
## 3.3 m radius centred 2 m off its body, so its shadows fell beside it. `half` is the box's half
## extents along the body's x and z, so the pools' shadows follow a long body as it turns. The mesh
## bounds stand only for a token with no shape.
func _bounds_of(token: BoardToken) -> Dictionary:
	var id := token.rigid_body.get_instance_id()
	if _token_bounds.has(id):
		return _token_bounds[id]
	var box := _body_box(token.rigid_body)
	if box.has_volume():
		# Center and half height in the body's space (placed by its transform each frame); the
		# radius and the half extents in meters, at the body's own scale.
		var basis := token.rigid_body.global_transform.basis
		var half := Vector2(box.size.x * basis.x.length(), box.size.z * basis.z.length()) * 0.5
		var shape := {
			"center": box.get_center(),
			"radius": maxf(half.x, half.y),
			"half_height": box.size.y * 0.5,
			"half": half,
		}
		_token_bounds[id] = shape
		return shape
	var meshes := TokenGhost.meshes_of(token.rigid_body)
	if meshes.is_empty():
		return {}
	var info := TokenGhost.body_bounds(token.rigid_body, meshes)
	if not info.is_empty():
		_token_bounds[id] = info
	return info


## The box of `body`'s collision shapes in the body's own space (empty when it has none).
static func _body_box(body: Node3D) -> AABB:
	var box := AABB()
	var first := true
	var inv := body.global_transform.affine_inverse()
	for node in body.find_children("*", "CollisionShape3D", true, false):
		var shape_node := node as CollisionShape3D
		if shape_node.shape == null or shape_node.disabled or not shape_node.is_inside_tree():
			continue
		var local := (
			(inv * shape_node.global_transform) * TokenMarkers.shape_extent(shape_node.shape)
		)
		box = local if first else box.merge(local)
		first = false
	return box
