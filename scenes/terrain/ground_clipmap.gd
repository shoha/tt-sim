class_name GroundClipmap
extends Node

## The ground clipmap on an authored map (behind a flag; design and numbers:
## docs/systems/ground_clipmap.md). AuthoredTerrain owns one,
## as a child, while AuthoredTerrain.set_clipmap(true) is on. The geometry (levels, tiles, the
## next strip) is GroundClipmapPlan; the shader's read is CLIPMAP in authored_ground.gdshaderinc.
##
## It bakes the layer-blended ground top-down into a pyramid of toroidal windows (two RGBA8
## textures each: lit albedo + AO, then normal + roughness) and binds them to the map's ground
## material; the ground shader reads them where a level covers a pixel and keeps the layer blend
## elsewhere. Windows are written a strip at a time: a strip viewport (GroundClipmapStrips)
## renders the chunk meshes (the real ground shader, GROUND_BAKE_OUT, a copy of the map's
## material) over a part of one column or row of tiles (PART_TILES of them), and the next frame a
## 2D draw copies it into the level's window (CLEAR_MODE_NEVER, blend off, so the part overwrites
## whatever its slots held). One part per two frames, coarsest level first, so a fresh map is
## covered top-down within about two seconds and a pan only pays for the tiles that enter. A
## level's rectangle of baked tiles reaches the shader one frame after a strip's last part is
## drawn. The strip viewports are made when a strip is due and freed after STRIPS_IDLE_S without
## one (their 3D buffers are most of the clipmap's memory past the windows).
##
## Levels exist only from the finest one the view needs (from the screen's texels per meter, read
## every frame) up to the map's coarsest; a level the view stopped needing goes after
## RELEASE_S. The bake follows the ground. A brush or zone edit (AuthoredTerrain.ground_edited)
## and a restamp of the ground look's grass masses (GroundLookBake.masses_restamped) mark their
## rectangle: at once the ground shader draws the layer blend inside it (clip_hole, the live
## ground, so the edit shows in the next frame), and once the edit has been quiet for
## EDIT_QUIET_S the touched tiles are rebaked (patch_jobs) and the hole closes. A palette or look
## change, a sun change, or anything else that changes the ground material, rebakes every level
## (invalidate()).

const NODE_NAME := "GroundClipmap"
## The strip copy: a 2D draw with blending off (an overwrite).
const BLIT_SHADER := preload("res://shaders/ground_clipmap_blit.gdshader")
## Seconds a level stays after the view stopped needing it.
const RELEASE_S := 4.0
## Seconds the ground must stay unchanged before a rebake starts (a look's uniforms bind a frame
## after its bake).
const SETTLE_S := 0.4
## Seconds an edited rectangle must stay unedited (and the terrain's height work done) before its
## tiles rebake; a stroke's dabs keep the hole open and are rebaked once.
const EDIT_QUIET_S := 0.25
## Meters the hole grows past an edit (a sample step is added): the bake's filtering reaches.
const HOLE_PAD_M := 0.15
## Seconds without a strip to draw before the strip viewports are freed (made again on demand).
const STRIPS_IDLE_S := 2.0
## Edits covering this share of the grid or more rebake everything.
const WHOLE_SHARE := 0.5
## Minimum shading-normal Y required for a chunk/tile to use the lean clipmap shader (0.01 above
## the shader's clip_steep_cos = 0.72 so no interpolated fragment falls below the cliff cutoff).
const LEAN_STEEP_COS := 0.73
## Maximum screen texel density (px/m) for lean chunk routing (10% below clip_d0 / clip_near = 400
## so close zoom / Eye View falls back cleanly to live detail through the combined shader).
const LEAN_NEAR_PX_PER_M := GroundClipmapPlan.D0 / 0.5 * 0.9
## Minimum share of clip_top density for lean chunk routing so extreme zoom-out uses combined fade.
const LEAN_FAR_FACTOR := 0.65
## Extra meter padding around clip_hole when dropping adjacent chunks from lean to combined.
const LEAN_HOLE_PAD_M := 0.25
## Extra meter padding around terrain holes (MapDocument.hole_mask) so hole-bearing and adjacent
## rim chunks stay on the combined clipmap shader (never lean) and fall back cleanly to live
## shading where baked mipmap/bilinear taps touch transparent hole texels.
const LEAN_TERRAIN_HOLE_PAD_M := 1.0
## Minimum uncached tile batch size to offload steepness computation to WorkerThreadPool.
const STEEP_WORKER_MIN := 8
## Bytes of one level: two RGBA8 windows.
const LEVEL_BYTES := 2 * GroundClipmapPlan.WINDOW_PX * GroundClipmapPlan.WINDOW_PX * 4
## The command-line flags that turn the clipmap on and off for a run.
const FLAG := "--ground-clipmap"
const NO_FLAG := "--no-ground-clipmap"
## Whether Painted maps get the clipmap without a flag (Play and Authoring; Ground detail Off
## disables it in both).
const ON_BY_DEFAULT := true

var terrain: AuthoredTerrain = null
## Kept in authoring and with Ground detail off (a render job or a test attached it).
var forced: bool = false
## Whether the map's ground reads the windows (the clip shader) or draws the layer blend as ever;
## a measurement toggles it while the windows stay baked.
var read: bool = true:
	set(value):
		read = value
		_chunks_dirty = true
		_sync_shader()
		_sync_chunk_materials()
## When true and an override target supplies a lean fast material (no live fallback compiled in),
## route flat settled chunks outside clip_hole onto it to avoid Metal VGPR register pressure.
var fast_read: bool = true:
	set(value):
		fast_read = value
		_chunks_dirty = true
		_sync_shader()
		_sync_chunk_materials()
## Strips baked since the node was made, and the cost of the last one's submission (usec).
var jobs_done: int = 0
var last_job_usec: int = 0
## Texels the strip viewports have rendered (both passes of every part drawn), for measurement.
var texels_baked: int = 0
## Bumped when the ground changed and every level is being rebaked.
var rebakes: int = 0
## Count of TerrainMeshBuilder.rect_min_normal_y evaluations performed (diagnostics / tests).
var steep_evals: int = 0
## With measure on, the GPU milliseconds the last strip cost (its two strip viewports and two
## window draws), the sum over all strips, and the part read in this frame (0 in most frames).
var measure: bool = false:
	set(value):
		measure = value
		_measure_all()
var last_job_ms: float = 0.0
var bake_ms_total: float = 0.0
var frame_bake_ms: float = 0.0
## Edits rebaked in part (hole closed), the msec the last one took from the edit to the closed
## hole, and a measurement switch that keeps the hole open (the stale windows show).
var patches_done: int = 0
var last_patch_msec: int = 0
var hole_off: bool = false:
	set(value):
		hole_off = value
		_chunks_dirty = true
		_bind_hole()
		_sync_chunk_materials()

var _dirty := Rect2()  # map-frame meters, valid while _has_dirty
var _has_dirty: bool = false
var _dirty_quiet: float = 0.0
var _dirty_since_msec: int = 0
var _patch: Array = []  # of {level, job} waiting
var _patching: bool = false
var _blit_material := ShaderMaterial.new()
var _levels: Array = []  # of Level, null where the level is not held
var _strips := GroundClipmapStrips.new()
var _parts: Array[Vector2i] = []  # the job's draws (GroundClipmapPlan.parts)
var _part: int = 0
var _idle_s: float = 0.0
var _signature: Array = []
var _geom_signature: Array = []
var _settle: float = 0.0
var _stage: int = 0  # 0 idle, 1 a strip is drawing, 2 a window is drawing
var _job: Dictionary = {}
var _job_level: int = -1
var _commit_level: int = -1
var _blit_job: Dictionary = {}
var _blit_last: bool = true
var _blit_drawn: int = -1
var _render_bank: int = 0
var _cold_fill: bool = false
var _bind_dirty: bool = true
var _top: int = 0
var _map_extent: float = 0.0
var _finest: int = 0
var _cam_y: float = 100.0
var _focus := Vector2.ZERO
var _px_per_m: float = 0.0
## Optional override target (e.g. Painted ground material + bake/clip/plain shaders + optional lean
## fast material) so one GroundClipmap serves whichever look is active without naming painter/.
var _override_material: ShaderMaterial = null
var _override_fast_material: ShaderMaterial = null
var _override_bake: Shader = null
var _override_clip: Shader = null
var _override_plain: Shader = null
var _override_version: Callable = Callable()
var _override_busy: Callable = Callable()
## Count of actual GPU draws (RenderingServer.frame_post_draw) and the count when _stage armed
## UPDATE_ONCE: prevents advancing through strips as "baked" when macOS WindowServer pauses draws.
var _drawn_count: int = 0
var _stage_drawn: int = -1
## Cached per-chunk/tile minimum normal Y (key -> float), hole presence (key -> bool),
## currently-lean node map (id -> node), and dirty flag so steady-state frames do zero routing.
var _chunk_steep: Dictionary = {}
var _chunk_holes: Dictionary = {}
var _had_terrain_holes: bool = false
var _fast_chunks: Dictionary = {}
var _chunks_dirty: bool = true
var _view_lean_ok: bool = false
## Cached flat ground node tables so steady-state frames avoid per-frame GroundGrid.ground_nodes().
var _nodes_dirty: bool = true
var _nodes_grid_id: int = -1
var _node_keys: Array = []
var _node_meshes: Array[MeshInstance3D] = []
var _node_rects: Array[Rect2] = []
var _node_tile_ids := PackedInt32Array()
var _grid_connected: GroundGrid = null
## Background WorkerThreadPool steepness precompute state (0 ms main-thread cost on 512 m maps).
var _steep_job: Dictionary = {}
var _steep_gen: int = 0


## One held level: its two window viewports, the tiles baked and the block it is heading for.
class Level:
	extends RefCounted
	var index: int = 0
	var is_static: bool = false
	var windows: Array[SubViewport] = []
	var sprites: Array = []  # [pass] -> [Sprite2D, Sprite2D]
	var valid := Rect2i()
	var target := Rect2i()
	var unused_s: float = 0.0


## True when a terrain being built gets a clipmap: the command line asks (FLAG), or it is on by
## default and the Ground detail setting is not Off (NO_FLAG says no either way).
static func flag_on() -> bool:
	var args := OS.get_cmdline_user_args()
	if args.has(FLAG):
		return true
	if args.has(NO_FLAG):
		return false
	return ON_BY_DEFAULT and GroundClipmapSetting.current != GroundClipmapSetting.OFF


## The clipmap of `terrain`, or null while it has none.
static func of(terrain_node: AuthoredTerrain) -> GroundClipmap:
	return terrain_node.get_node_or_null(NODE_NAME) as GroundClipmap


## Gives `terrain_node` a clipmap (the existing one if it has one); null on a headless run, which
## has no renderer to bake with.
static func attach(terrain_node: AuthoredTerrain, forced: bool = false) -> GroundClipmap:
	if DisplayServer.get_name() == "headless":
		return null
	var existing := of(terrain_node)
	if existing != null:
		return existing
	var made := GroundClipmap.new()
	made.terrain = terrain_node
	made.forced = forced
	terrain_node.add_child(made)
	return made


## Takes the clipmap off `terrain_node`: the plain shaders return and the windows are freed.
static func detach(terrain_node: AuthoredTerrain) -> void:
	var existing := of(terrain_node)
	if existing != null:
		existing.free()


## True when the clipmap is suppressed for `node` (Ground detail Off, or inside an authoring
## GameMap) unless forced on from the command line.
static func suppressed_for(node: Node) -> bool:
	if OS.get_cmdline_user_args().has(FLAG):
		return false
	if GroundClipmapSetting.current == GroundClipmapSetting.OFF:
		return true
	return GroundClipmapStrips.is_authoring_tree(node)


## Bytes of one level: two RGBA8 windows.
static func memory_bytes(levels: int) -> int:
	return levels * LEVEL_BYTES


func _init() -> void:
	name = NODE_NAME


func _ready() -> void:
	name = NODE_NAME
	_blit_material.shader = BLIT_SHADER
	_levels.resize(GroundClipmapPlan.CLIP_LEVELS)
	_levels.fill(null)
	_invalidate_state()
	_wire_terrain(true)
	if not RenderingServer.frame_post_draw.is_connected(_on_frame_drawn):
		RenderingServer.frame_post_draw.connect(_on_frame_drawn)


func _exit_tree() -> void:
	_poll_steep_task(true)
	if RenderingServer.frame_post_draw.is_connected(_on_frame_drawn):
		RenderingServer.frame_post_draw.disconnect(_on_frame_drawn)
	_wire_grid(null)
	_wire_terrain(false)
	_restore_fast_chunks()
	_unbind()
	read = false


func _wire_terrain(on: bool) -> void:
	if terrain == null or not is_instance_valid(terrain):
		return
	for pair: Array in [
		[terrain.ground_edited, _on_edited],
		[terrain.child_entered_tree, _on_terrain_child_changed],
		[terrain.child_exiting_tree, _on_terrain_child_changed],
	]:
		var sig: Signal = pair[0]
		var cb: Callable = pair[1]
		if on and not sig.is_connected(cb):
			sig.connect(cb)
		elif not on and sig.is_connected(cb):
			sig.disconnect(cb)
	if on:
		_wire_grid(terrain.ground_grid)


func _on_frame_drawn() -> void:
	_drawn_count += 1


func _on_terrain_child_changed(node: Node) -> void:
	if node == self:
		return
	_nodes_dirty = true
	if node is GroundGrid:
		_wire_grid(terrain.ground_grid if is_instance_valid(terrain) else null)


func _wire_grid(grid: GroundGrid) -> void:
	if grid == _grid_connected:
		return
	var pairs := [[&"shade_changed", _on_grid_shade], [&"wet_changed", _on_edited]]
	pairs.append([&"pour_changed", _on_grid_pour])
	if _grid_connected != null and is_instance_valid(_grid_connected):
		for p: Array in pairs:
			if _grid_connected.is_connected(p[0], p[1]):
				_grid_connected.disconnect(p[0], p[1])
	_grid_connected = grid if grid != null and is_instance_valid(grid) else null
	if _grid_connected != null:
		for p: Array in pairs:
			if not _grid_connected.is_connected(p[0], p[1]):
				_grid_connected.connect(p[0], p[1])


## True when this clipmap should not run: Ground detail is Off, or no Painted look target is
## attached (untargeted Classic clipmaps remain suppressed in Authoring).
func _suppressed() -> bool:
	if forced or OS.get_cmdline_user_args().has(FLAG):
		return false
	if GroundClipmapSetting.current == GroundClipmapSetting.OFF:
		return true
	if has_override_target():
		return false
	if terrain != null and is_instance_valid(terrain):
		return true
	return suppressed_for(self)


## True once the node has made a window or a strip.
func _allocated() -> bool:
	return _strips.is_made() or _levels.any(func(lv: Variant) -> bool: return lv != null)


## How many strip viewports exist now (4 standard, 6 during pipelined cold fill, 0 once idle).
## Read by tests.
func strip_viewport_count() -> int:
	return _strips.viewport_count()


## Retargets this clipmap onto `material` with its own bake, clip and plain shaders (and optional
## invalidation version callable, worker-busy callable, and lean settled-chunk material). Passing
## null restores the terrain's own Classic material.
func set_target(
	material: ShaderMaterial,
	bake_shader: Shader = null,
	clip_shader: Shader = null,
	plain_shader: Shader = null,
	version_fn: Callable = Callable(),
	busy_fn: Callable = Callable(),
	fast_material: ShaderMaterial = null
) -> void:
	if (
		material == _override_material
		and fast_material == _override_fast_material
		and bake_shader == _override_bake
		and clip_shader == _override_clip
		and plain_shader == _override_plain
	):
		_override_version = version_fn
		_override_busy = busy_fn
		return
	var prev_read := read
	_restore_fast_chunks()
	_unbind()
	read = false
	_override_material = material
	_override_fast_material = fast_material
	_override_bake = bake_shader
	_override_clip = clip_shader
	_override_plain = plain_shader
	_override_version = version_fn
	_override_busy = busy_fn
	_signature = []
	_settle = SETTLE_S
	_cold_fill = false
	if material == null:
		_geom_signature = []
		_steep_gen += 1
		_chunk_steep.clear()
		_chunk_holes.clear()
	_chunks_dirty = true
	_clear_edit()
	_invalidate_state()
	_strips.free_all()
	read = prev_read


## True while an external look target (such as Painted ground) owns this clipmap.
func has_override_target() -> bool:
	return _override_material != null


## Counts how many terrain ground nodes currently use the lean vs combined material.
func chunk_routing_stats() -> Dictionary:
	var lean := 0
	var combined := 0
	if terrain == null or not is_instance_valid(terrain):
		return {"lean": 0, "combined": 0, "total": 0}
	_ensure_nodes()
	for mi: MeshInstance3D in _node_meshes:
		if not is_instance_valid(mi) or mi.mesh == null:
			continue
		if _override_fast_material != null and mi.material_override == _override_fast_material:
			lean += 1
		else:
			combined += 1
	return {"lean": lean, "combined": combined, "total": lean + combined}


func _ensure_nodes() -> void:
	var has_terrain := terrain != null and is_instance_valid(terrain)
	var grid: GroundGrid = terrain.ground_grid if has_terrain else null
	var grid_id := grid.get_instance_id() if grid != null and is_instance_valid(grid) else 0
	if has_terrain and not _nodes_dirty and grid_id == _nodes_grid_id:
		return
	_nodes_dirty = false
	_nodes_grid_id = grid_id
	_node_keys.clear()
	_node_meshes.clear()
	_node_rects.clear()
	_node_tile_ids = PackedInt32Array()
	if not has_terrain:
		return
	_wire_grid(grid if grid_id != 0 else null)
	if grid_id != 0:
		var tiles := grid.tiles()
		for t: int in tiles:
			_push_node(Vector2i(t, -1), tiles[t], t)
		return
	for cell: Vector2i in terrain.chunk_cells():
		_push_node(cell, terrain.get_chunk(cell), -1)


func _push_node(key: Variant, mi: MeshInstance3D, tile_id: int) -> void:
	if mi != null and mi.mesh != null:
		_node_keys.append(key)
		_node_meshes.append(mi)
		_node_rects.append(_node_xz_rect(mi))
		_node_tile_ids.append(tile_id)


## The primary ShaderMaterial currently driven by this clipmap (override target or terrain's own).
func _target_material() -> ShaderMaterial:
	if _override_material != null:
		return _override_material
	if terrain == null or not is_instance_valid(terrain):
		return null
	return terrain.get_material()


## Every ShaderMaterial that receives clip_* uniforms (both combined and lean when overridden).
func _target_materials() -> Array[ShaderMaterial]:
	var out: Array[ShaderMaterial] = []
	if _override_material != null:
		out.append(_override_material)
		if _override_fast_material != null and _override_fast_material != _override_material:
			out.append(_override_fast_material)
		return out
	if terrain != null and is_instance_valid(terrain) and terrain.get_material() != null:
		out.append(terrain.get_material())
	return out


## The map ground's shader for `read`: the clip variant while it reads the windows, else the plain
## one.
func _sync_shader() -> void:
	var mat := _target_material()
	if mat == null or _override_material == null:
		return
	if mat.shader != null and mat.shader.resource_path.is_empty():
		return  # a measurement's own shader (the render-job rig); leave it
	var want: Shader = _override_clip if read else _override_plain
	if want != null and mat.shader != want:
		mat.shader = want


## Rebakes everything once the ground has settled (the caller edited what the bake read).
func invalidate() -> void:
	_signature = []
	_settle = SETTLE_S


## The levels held, finest first.
func held_levels() -> Array[int]:
	var out: Array[int] = []
	for l in _levels.size():
		if _levels[l] != null:
			out.append(l)
	return out


## The baked rectangle of level `l` in tiles (empty before anything is baked).
func valid_tiles(l: int) -> Rect2i:
	var lv: Level = _levels[l]
	return lv.valid if lv != null else Rect2i()


## True when every held level is fully baked and nothing is drawing.
func is_settled() -> bool:
	if _stage != 0 or _commit_level >= 0 or not _job.is_empty() or _settle > 0.0 or _has_dirty:
		return false
	for lv: Level in _levels:
		if lv != null and (lv.valid != lv.target or lv.target.size.x <= 0):
			return false
	return true


func _process(delta: float) -> void:
	# Every frame until anything is made (an authoring map's terrain attaches one on build: the
	# check must go before it binds its shader or makes a window, which a check every 30 frames
	# would let it do first), then every 30 (the Ground detail setting turned Off).
	var check := not _allocated() or Engine.get_process_frames() % 30 == 0
	if check and _suppressed():
		queue_free()
		return
	if terrain == null or terrain.document == null or _target_material() == null:
		return
	_sync_shader()
	_poll_steep_task(false)
	frame_bake_ms = 0.0
	var drawn_wait := DisplayServer.get_name() != "headless"
	if _commit_level >= 0:
		if drawn_wait and _drawn_count <= _blit_drawn:
			return
		if _finish_window():
			return
	if not _job.is_empty() and _commit_level < 0:
		if drawn_wait and _drawn_count <= _stage_drawn:
			return
		_blit()
		if (
			not _job.is_empty()
			or (_commit_level >= 0 and not _strips.can_pipeline(GroundClipmapPlan.Kind.COLUMN))
		):
			return
	_watch_ground(delta)
	if not _view():
		return
	_hold_levels(delta)
	var lean_ok := _view_allows_lean()
	if lean_ok != _view_lean_ok:
		_view_lean_ok = lean_ok
		_chunks_dirty = true
	if _settle > 0.0:
		if _bind_dirty:
			_bind()
		if _chunks_dirty:
			_sync_chunk_materials()
		return
	_retarget()
	_tick_edit(delta)
	if _bind_dirty:
		_bind()
	if _chunks_dirty:
		_sync_chunk_materials()
	_start_job()
	if _cold_fill and is_settled():
		_cold_fill = false
	_release_idle(delta)


## Frees the strip viewports once nothing has been drawn for STRIPS_IDLE_S (not while measuring).
func _release_idle(delta: float) -> void:
	if (
		_stage != 0
		or _commit_level >= 0
		or not _job.is_empty()
		or _patching
		or _has_dirty
		or measure
	):
		_idle_s = 0.0
		return
	_idle_s += delta
	if _idle_s >= STRIPS_IDLE_S and _strips.is_made():
		_strips.free_all()


# ---- the ground the bake reads ----


## A signature of what the bake reads; when it changes the levels are emptied and rebuilt after
## the ground has stayed still for SETTLE_S. Terrain slope/hole caches clear only when geometry
## identity changes, never on lighting, mood, or sun scrubs.
func _watch_ground(delta: float) -> void:
	var mat := _target_material()
	_ensure_nodes()
	var chunks := _node_meshes.size()
	var doc := terrain.document
	var geom_sig: Array = [
		doc.get_instance_id() if doc != null else 0,
		doc.samples_x() if doc != null else 0,
		doc.samples_z() if doc != null else 0,
		_nodes_grid_id,
		chunks,
	]
	if geom_sig != _geom_signature:
		_geom_signature = geom_sig
		_steep_gen += 1
		_chunk_steep.clear()
		_chunk_holes.clear()
		_chunks_dirty = true
		if DisplayServer.get_name() != "headless" and _override_fast_material != null:
			_dispatch_steep(
				GroundClipmapStrips.collect_steep_pending(
					terrain, _node_keys, _node_tile_ids, _chunk_steep
				)
			)
	var sig: Array
	if _override_material != null:
		var ver: Variant = _override_version.call() if _override_version.is_valid() else 0
		sig = [
			mat.get_instance_id(),
			chunks,
			ver,
			mat.get_shader_parameter(&"field_present"),
			mat.get_shader_parameter(&"stroke_dir"),
		]
	else:
		sig = [mat.get_instance_id(), chunks]
	if sig != _signature:
		var initial := (
			_signature.is_empty()
			and rebakes == 0
			and not GroundClipmapStrips.is_authoring_tree(self)
			and not _ground_busy()
		)
		_signature = sig
		_chunks_dirty = true
		_clear_edit()
		_invalidate_state()
		if initial:
			_settle = 0.0
			_cold_fill = DisplayServer.get_name() != "headless"
			_restart_strips()
			rebakes += 1
		else:
			_settle = SETTLE_S
			_cold_fill = false
			return
	if _settle > 0.0:
		_settle -= delta
		if _settle <= 0.0:
			_settle = 0.0
			_chunks_dirty = true
			_restart_strips()
			rebakes += 1


func _invalidate_state() -> void:
	_stage = 0
	_job = {}
	_job_level = -1
	_commit_level = -1
	_blit_job = {}
	for lv: Level in _levels:
		if lv != null:
			lv.valid = Rect2i()
	_bind_dirty = true
	_chunks_dirty = true


func _ground_busy() -> bool:
	return (
		terrain.stroke_held
		or terrain.held_surfaces.is_valid()
		or terrain.has_height_work()
		or terrain.has_unsettled_chunks()
		or (_override_busy.is_valid() and bool(_override_busy.call()))
	)


# ---- edits ----


## An edit of the grid samples `rect` (AuthoredTerrain.ground_edited): the ground shows the live
## blend over its rectangle from now on and the tiles under it rebake once it has been quiet.
func _on_edited(rect: Rect2i) -> void:
	var doc := terrain.document
	if doc == null or not rect.has_area():
		return
	var share := float(rect.get_area()) / float(maxi(doc.samples_x() * doc.samples_z(), 1))
	if share >= WHOLE_SHARE:
		_steep_gen += 1
		_chunk_steep.clear()
		_chunk_holes.clear()
		invalidate()
		return
	var step := doc.sample_step()
	_mark(MaskBrush.sample_rect_to_world(doc, rect).grow(maxf(step.x, step.y) + HOLE_PAD_M))


## Live GroundGrid shade landing (held Terra sculpt and water strokes before release): opens
## clip_hole immediately so Authoring edits show live ground on frame 0 with zero lag.
func _on_grid_shade(rect: Rect2i, _derive: TerraDeriveFace) -> void:
	_on_edited(rect)


## Pouring waterfall carve reveal: keeps the reveal disc on live ground while active.
func _on_grid_pour(on: bool, xz: Vector2, r: float) -> void:
	if on and r > 0.0:
		var pad := r + HOLE_PAD_M
		_mark(Rect2(xz - Vector2(pad, pad), Vector2(pad * 2.0, pad * 2.0)))


## Opens the hole over `world` (map-frame meters) and restarts the quiet before its patch.
func _mark(world: Rect2) -> void:
	if not _has_dirty:
		_dirty_since_msec = Time.get_ticks_msec()
	_dirty = _dirty.merge(world) if _has_dirty else world
	_has_dirty = true
	_patch.clear()
	_patching = false
	_dirty_quiet = EDIT_QUIET_S
	_invalidate_chunk_steep(_dirty)
	_chunks_dirty = true
	_bind_hole()
	_sync_chunk_materials()


## Forgets the marked edit: a whole rebake follows or the ground is gone.
func _clear_edit() -> void:
	var prev_dirty := _dirty
	var had_dirty := _has_dirty
	_has_dirty = false
	_patch.clear()
	_patching = false
	if had_dirty:
		_invalidate_chunk_steep(prev_dirty)
	_chunks_dirty = true
	_bind_hole()
	_sync_chunk_materials()


## Counts the quiet after the last edit (not while the terrain still moves chunks) and then
## plans the patch strips.
func _tick_edit(delta: float) -> void:
	if not _has_dirty or _patching:
		return
	if _ground_busy():
		_dirty_quiet = EDIT_QUIET_S
		return
	_dirty_quiet -= delta
	if _dirty_quiet > 0.0:
		return
	_strips.sync_inputs(terrain, _override_material)
	for l in GroundClipmapPlan.CLIP_LEVELS:
		var lv: Level = _levels[l]
		if lv == null:
			continue
		for job in GroundClipmapPlan.patch_jobs(l, lv.target, lv.valid, _dirty):
			_patch.append({"level": l, "job": job})
	_patching = true


## The patch's last strip is baked: the windows hold the live ground, so the hole closes.
func _end_patch() -> void:
	patches_done += 1
	last_patch_msec = Time.get_ticks_msec() - _dirty_since_msec
	_clear_edit()


## The hole as the shader's uniform (empty with no edit pending, or while hole_off).
func _bind_hole() -> void:
	var hole := Vector4(1.0e9, 1.0e9, -1.0e9, -1.0e9)
	if _has_dirty and not hole_off:
		hole = Vector4(_dirty.position.x, _dirty.position.y, _dirty.end.x, _dirty.end.y)
	for mat: ShaderMaterial in _target_materials():
		mat.set_shader_parameter("clip_hole", hole)


# ---- the view ----


## The focus on the ground (map frame, meters) and the screen's texels per meter there; false
## without a camera. The densest ground is at the bottom of the screen, so the finer of two rays.
func _view() -> bool:
	var vp := get_viewport()
	var cam := vp.get_camera_3d() if vp != null else null
	if cam == null:
		return false
	var heights := terrain.height_range()
	_cam_y = heights.y + 60.0
	var info := GroundClipmapPlan.view_focus_density(
		cam, vp.get_visible_rect(), terrain.global_transform, (heights.x + heights.y) * 0.5
	)
	if not bool(info.found):
		return false
	_focus = info.focus
	_px_per_m = info.px_per_m
	return true


func _hold_levels(delta: float) -> void:
	var ext := terrain.document.extent_m()
	_map_extent = maxf(ext.x, ext.y)
	_top = GroundClipmapPlan.top_level(_map_extent)
	_finest = GroundClipmapPlan.finest_level(_px_per_m, _top)
	var cap := GroundClipmapSetting.current
	var max_resident := (
		mini(cap, GroundClipmapPlan.MAX_RESIDENT_LEVELS)
		if cap > 0
		else GroundClipmapPlan.MAX_RESIDENT_LEVELS
	)
	var wanted := GroundClipmapPlan.resident_levels(_finest, _top, max_resident)
	# First age and expire non-wanted levels past RELEASE_S.
	for l in GroundClipmapPlan.CLIP_LEVELS:
		var lv: Level = _levels[l]
		if lv == null:
			continue
		if wanted.has(l):
			lv.unused_s = 0.0
		else:
			lv.unused_s += delta
			if lv.unused_s >= RELEASE_S:
				_free_level(l)
				_bind_dirty = true
	# Allocate newly wanted levels while strictly enforcing <= max_resident (<= 96 MB VRAM flat)
	# by evicting the least-recently-used non-wanted level before allocating a replacement.
	for l in wanted:
		if _levels[l] != null:
			continue
		while held_levels().size() >= max_resident:
			var evict := GroundClipmapPlan.pick_eviction(_levels, wanted, _finest)
			if evict < 0:
				break
			_free_level(evict)
			_bind_dirty = true
		_levels[l] = _make_level(l)
		_bind_dirty = true
		if measure:
			_measure_all()


func _retarget() -> void:
	var ext := terrain.document.extent_m()
	var bounds := Rect2(-ext * 0.5, ext)
	for l in GroundClipmapPlan.CLIP_LEVELS:
		var lv: Level = _levels[l]
		if lv == null:
			continue
		var target := (
			GroundClipmapPlan.static_active_block(l, Vector2.ZERO, bounds)
			if lv.is_static
			else GroundClipmapPlan.target_block(l, _focus, lv.target)
		)
		if target != lv.target:
			lv.target = target
			_chunks_dirty = true
			var kept := GroundClipmapPlan.clip_valid(lv.valid, target)
			if kept != lv.valid:
				lv.valid = kept
				_bind_dirty = true


# ---- strips ----


## The next strip: the coarsest incomplete level first, so the map is always covered by the
## widest level before the finer ones fill. When pipelining a window blit (`_commit_level >= 0`),
## projects `_blit_job.after` and renders the next COLUMN strip into the alternate bank on the
## same frame.
func _start_job() -> void:
	if not _job.is_empty():
		return
	var pipelining := _commit_level >= 0
	var proj := _blit_job.after as Rect2i if pipelining and _blit_last else Rect2i()
	var max_cols := _strips.col_tiles if _strips.is_made() else (2 if _cold_fill else 1)
	var pick := GroundClipmapPlan.next_job_for_levels(
		_levels, _commit_level if pipelining else -1, proj, max_cols
	)
	if not pick.is_empty():
		var next_job: Dictionary = pick.job
		if pipelining and not _strips.can_pipeline(int(next_job.kind)):
			return
		_begin_job(int(pick.level), next_job, 1 - _render_bank if pipelining else 0)
		return
	if _patching and not pipelining:
		_start_patch_job()


## Starts strip `job` of level `l`: the strip viewports made if they were freed, its parts planned
## and the first drawn into `bank`. False when there is no ground to make them from.
func _begin_job(l: int, job: Dictionary, bank: int = 0) -> bool:
	if not _strips.is_made():
		var tiles := GroundClipmapPlan.TILES if _cold_fill else GroundClipmapPlan.PART_TILES
		_strips.make(self, terrain, measure, _override_material, _override_bake, tiles, _cold_fill)
		if not _strips.is_made():
			return false
	_job = job
	_job_level = l
	_render_bank = bank
	_parts = GroundClipmapPlan.parts(
		int(job.get("from", job.span)),
		int(job.get("count", GroundClipmapPlan.TILES)),
		_strips.part_tiles
	)
	_part = 0
	_render_part()
	_stage = 2 if _commit_level >= 0 else 1
	_stage_drawn = _drawn_count
	return true


## The next strip of the edit's patch; a strip whose tile left the window (the block moved) or
## was never baked is dropped. The patch ends with its last strip.
func _start_patch_job() -> void:
	while not _patch.is_empty():
		var item: Dictionary = _patch.pop_front()
		var lv: Level = _levels[item.level]
		var job: Dictionary = item.job
		if lv == null or not GroundClipmapPlan.patch_job_valid(job, lv.valid, lv.target):
			continue
		job.after = lv.valid
		if _begin_job(item.level, job):
			return
	_end_patch()


## Draws the job's current part: both passes' cameras on `_strips.part_tiles` tiles, once.
func _render_part() -> void:
	var started := Time.get_ticks_usec()
	var part: Vector2i = _parts[_part]
	var rect := GroundClipmapPlan.strip_rect(
		_job_level, _job.kind, _job.tile, part.x, _strips.part_tiles, _strips.col_tiles
	)
	_strips.frame(_job.kind, rect, _cam_y, true, _render_bank)
	texels_baked += _strips.part_texels(_job.kind)
	last_job_usec = Time.get_ticks_usec() - started


## The part is drawn: copy its tiles into the level's two windows, overlapping the next part's
## strip render into the alternate bank when pipelining is available.
func _blit() -> void:
	var lv: Level = _levels[_job_level] if _job_level >= 0 else null
	if (
		lv == null
		or not _strips.is_made()
		or not GroundClipmapPlan.job_matches_target(_job, lv.target)
	):
		_job = {}
		_job_level = -1
		_stage = 2 if _commit_level >= 0 else 0
		return
	var kind: int = _job.kind
	var bank := _render_bank
	if measure:
		last_job_ms = _strips.gpu_ms(kind, bank)
		frame_bake_ms += last_job_ms
		bake_ms_total += last_job_ms
	_strips.blit_window(
		lv.windows, lv.sprites, kind, _job.tile, _parts[_part], bank, int(_job.get("cols", 1))
	)
	_commit_level = _job_level
	_blit_job = _job
	_blit_last = _part + 1 >= _parts.size()
	_blit_drawn = _drawn_count
	_stage = 2
	if _blit_last:
		_job = {}
		_job_level = -1
	elif _strips.can_pipeline(kind):
		_part += 1
		_render_bank = 1 - bank
		_render_part()
		_stage_drawn = _drawn_count
	else:
		_stage_drawn = -1


## The windows were drawn last frame: commit the strip if its last part just blitted, or start
## the next part on the non-pipelined path. Returns true when a new non-pipelined part was armed.
func _finish_window() -> bool:
	var lv: Level = _levels[_commit_level] if _commit_level >= 0 else null
	if measure and lv != null and not _blit_job.is_empty():
		var ms := 0.0
		for vp: SubViewport in lv.windows:
			ms += _gpu_ms(vp)
		last_job_ms += ms
		frame_bake_ms += ms
		bake_ms_total += ms
	if lv != null and not _blit_job.is_empty() and _blit_last:
		lv.valid = GroundClipmapPlan.clip_valid(_blit_job.after, lv.target)
		_bind_dirty = true
		jobs_done += 1
	_commit_level = -1
	_blit_job = {}
	if _stage_drawn < 0 and not _job.is_empty() and _part + 1 < _parts.size() and _strips.is_made():
		_part += 1
		_render_part()
		_stage = 1
		_stage_drawn = _drawn_count
		return true
	_stage = 1 if not _job.is_empty() else 0
	return false


# ---- levels, viewports, materials ----


func _gpu_ms(vp: SubViewport) -> float:
	return RenderingServer.viewport_get_measured_render_time_gpu(vp.get_viewport_rid())


## Measurement only: draws every strip and window each frame (or stops), so their GPU times
## read out; a viewport drawn once never has its timing collected by the renderer. The windows
## repeat their last blit, the strips their last camera.
func hold_drawing(on: bool) -> void:
	measure = on
	var mode := SubViewport.UPDATE_ALWAYS if on else SubViewport.UPDATE_DISABLED
	for lv: Level in _levels:
		if lv != null:
			for vp in lv.windows:
				vp.render_target_update_mode = mode
	if on and not _strips.is_made():
		_strips.make(self, terrain, true, _override_material, _override_bake)
	_strips.set_update(mode)


## Measurement only: points the `kind` strip cameras at the center part of the center column (or
## row) of level `l`'s block. The world rectangle it shows is strip_world_rect().
func place_strip(l: int, kind: int) -> void:
	var lv: Level = _levels[l]
	if lv == null or not _strips.is_made():
		return
	_strips.frame(kind, strip_world_rect(l, kind), _cam_y, false)


## The world rectangle (meters) of the center part of `kind` on level `l` (empty if not held).
func strip_world_rect(l: int, kind: int) -> Rect2:
	var lv: Level = _levels[l]
	if lv == null:
		return Rect2()
	var half := Vector2i(GroundClipmapPlan.TILES / 2, GroundClipmapPlan.TILES / 2)
	var center := lv.target.position + half
	var back := GroundClipmapPlan.PART_TILES / 2
	if kind == GroundClipmapPlan.Kind.COLUMN:
		return GroundClipmapPlan.strip_rect(l, kind, center.x, center.y - back)
	return GroundClipmapPlan.strip_rect(l, kind, center.y, center.x - back)


## The measured GPU ms of the held drawing: {column: both passes of a column part, row: the same
## for a row part, windows: all levels' windows}. Needs hold_drawing(true) for a few frames.
func drawing_cost_ms() -> Dictionary:
	var cost := {
		"column": _strips.gpu_ms(GroundClipmapPlan.Kind.COLUMN),
		"row": _strips.gpu_ms(GroundClipmapPlan.Kind.ROW),
		"windows": 0.0,
	}
	for lv: Level in _levels:
		if lv != null:
			for vp in lv.windows:
				cost["windows"] += _gpu_ms(vp)
	return cost


## Switches GPU timing on every viewport the node owns (measure).
func _measure_all() -> void:
	for lv: Level in _levels:
		if lv != null:
			for vp in lv.windows:
				RenderingServer.viewport_set_measure_render_time(vp.get_viewport_rid(), measure)
	_strips.set_measure(measure)


func _make_level(l: int) -> Level:
	var lv := Level.new()
	lv.index = l
	lv.is_static = GroundClipmapPlan.is_static(l, _map_extent) and l == _top
	var built := GroundClipmapStrips.make_windows(self, l, _blit_material)
	lv.windows = built.windows
	lv.sprites = built.sprites
	return lv


func _free_level(l: int) -> void:
	var lv: Level = _levels[l]
	if lv == null:
		return
	for vp in lv.windows:
		vp.queue_free()
	_levels[l] = null
	if _job_level == l:
		_job = {}
		_job_level = -1
	if _commit_level == l:
		_commit_level = -1
		_blit_job = {}
	_stage = 2 if _commit_level >= 0 else (1 if not _job.is_empty() else 0)


## The ground changed whole: sync existing strip materials/inputs in place when already allocated
## (avoiding 4-SubViewport reallocation churn) and empty every level to rebake cleanly.
func _restart_strips() -> void:
	if _strips.is_made():
		_strips.sync_inputs(terrain, _override_material)
	for lv: Level in _levels:
		if lv != null:
			lv.valid = Rect2i()
	_bind_dirty = true


# ---- the ground material ----


## Hands the windows, the baked rectangles and the level constants to the map's ground materials.
func _bind() -> void:
	_bind_dirty = false
	_chunks_dirty = true
	var mats := _target_materials()
	if mats.is_empty():
		return
	var bounds := Rect2(-terrain.document.extent_m() * 0.5, terrain.document.extent_m())
	var packed := GroundClipmapPlan.build_bind_arrays(_levels, bounds)
	var tex_a: Array[Texture2D] = packed.tex_a
	var tex_b: Array[Texture2D] = packed.tex_b
	for mat: ShaderMaterial in mats:
		for l in GroundClipmapPlan.CLIP_LEVELS:
			mat.set_shader_parameter("clip_a%d" % l, tex_a[l])
			mat.set_shader_parameter("clip_b%d" % l, tex_b[l])
		mat.set_shader_parameter("clip_valid", packed.valid)
		mat.set_shader_parameter("clip_info", packed.info)
		mat.set_shader_parameter("clip_d0", GroundClipmapPlan.D0)
		mat.set_shader_parameter("clip_top", _top)


func _unbind() -> void:
	var mats := _target_materials()
	if mats.is_empty():
		return
	var empty := GroundClipmapPlan.valid_rect_m(0, Rect2i(), Rect2())
	var empty_arr := PackedVector4Array()
	for _l in GroundClipmapPlan.CLIP_LEVELS:
		empty_arr.append(empty)
	for mat: ShaderMaterial in mats:
		mat.set_shader_parameter("clip_valid", empty_arr)
		mat.set_shader_parameter("clip_hole", empty)
		for l in GroundClipmapPlan.CLIP_LEVELS:
			mat.set_shader_parameter("clip_a%d" % l, null)
			mat.set_shader_parameter("clip_b%d" % l, null)


# ---- per-chunk lean / combined material selection ----


static func _node_xz_rect(mi: MeshInstance3D) -> Rect2:
	return GroundClipmapStrips.node_xz_rect(mi)


func _view_allows_lean() -> bool:
	return GroundClipmapPlan.view_allows_lean(
		_px_per_m, _finest, _top, LEAN_NEAR_PX_PER_M, LEAN_FAR_FACTOR
	)


func _chunk_covered(rect: Rect2, bounds: Rect2) -> bool:
	return GroundClipmapPlan.chunk_covered(_levels, _finest, _top, rect, bounds)


func _invalidate_chunk_steep(world: Rect2) -> void:
	if (
		(_chunk_steep.is_empty() and _chunk_holes.is_empty())
		or terrain == null
		or not is_instance_valid(terrain)
	):
		return
	var pad := LEAN_TERRAIN_HOLE_PAD_M
	if terrain.document != null:
		var step := terrain.document.sample_step()
		pad = maxf(pad, maxf(step.x, step.y) * float(TerrainMeshBuilder.NORMAL_SPAN + 1) + 0.25)
	var grown := world.grow(pad)
	_ensure_nodes()
	_steep_gen += 1
	for i in _node_keys.size():
		var key: Variant = _node_keys[i]
		if not _chunk_steep.has(key) and not _chunk_holes.has(key):
			continue
		var mi: MeshInstance3D = _node_meshes[i]
		if not is_instance_valid(mi) or mi.mesh == null or _node_rects[i].intersects(grown, true):
			_chunk_steep.erase(key)
			_chunk_holes.erase(key)


func _restore_fast_chunks() -> void:
	for id: int in _fast_chunks:
		_restore_if_fast(_fast_chunks[id])
	_fast_chunks.clear()


func _restore_if_fast(mi: Variant) -> void:
	if (
		is_instance_valid(mi)
		and _override_fast_material != null
		and (mi as MeshInstance3D).material_override == _override_fast_material
	):
		(mi as MeshInstance3D).material_override = _override_material


func _apply_lean_chunk(mi: MeshInstance3D, active_fast: Dictionary) -> void:
	if (
		mi.material_override == _override_material
		or mi.material_override == _override_fast_material
	):
		mi.material_override = _override_fast_material
		active_fast[mi.get_instance_id()] = mi


## Assigns the lean clipmap material per chunk/tile when flat, covered by baked levels and clear
## of active edit holes, evaluating uncached tiles nearest the camera focus first.
func _sync_chunk_materials() -> void:
	_chunks_dirty = false
	if _override_material == null or _override_fast_material == null:
		_restore_fast_chunks()
		return
	if (
		not read
		or not fast_read
		or _settle > 0.0
		or not _view_allows_lean()
		or terrain == null
		or not is_instance_valid(terrain)
		or terrain.document == null
	):
		_restore_fast_chunks()
		return
	var doc := terrain.document
	var doc_has_holes := doc.has_holes()
	if doc_has_holes != _had_terrain_holes:
		_had_terrain_holes = doc_has_holes
		_chunk_holes.clear()
	var bounds := Rect2(-doc.extent_m() * 0.5, doc.extent_m())
	var hole_active := _has_dirty and not hole_off
	var hole := _dirty.grow(LEAN_HOLE_PAD_M) if hole_active else Rect2()
	var step := doc.sample_step()
	var min_step := minf(step.x, step.y)
	var grid := terrain.ground_grid
	_ensure_nodes()
	var active_fast := {}
	var pending: Array[int] = []
	for i in _node_keys.size():
		var mi: MeshInstance3D = _node_meshes[i]
		if not is_instance_valid(mi) or mi.mesh == null:
			continue
		var key: Variant = _node_keys[i]
		var rect: Rect2 = _node_rects[i]
		var use_lean := false
		if not (hole_active and rect.intersects(hole, true)) and _chunk_covered(rect, bounds):
			var has_hole := false
			if doc_has_holes:
				if not _chunk_holes.has(key):
					_chunk_holes[key] = TerrainMeshBuilder.rect_has_holes(
						doc, rect.grow(LEAN_TERRAIN_HOLE_PAD_M)
					)
				has_hole = bool(_chunk_holes[key])
			if not has_hole:
				if _chunk_steep.has(key):
					use_lean = float(_chunk_steep[key]) >= LEAN_STEEP_COS
				elif (
					grid != null
					and _node_tile_ids[i] >= 0
					and GroundClipmapStrips.tile_flat_bound(grid, _node_tile_ids[i], min_step)
				):
					_chunk_steep[key] = 1.0
					use_lean = true
				else:
					pending.append(i)
		if use_lean:
			_apply_lean_chunk(mi, active_fast)
	if not pending.is_empty():
		if DisplayServer.get_name() != "headless" and pending.size() >= STEEP_WORKER_MIN:
			_dispatch_steep(pending)
		else:
			for idx: int in pending:
				var min_ny := TerrainMeshBuilder.rect_min_normal_y(doc, _node_rects[idx])
				steep_evals += 1
				_chunk_steep[_node_keys[idx]] = min_ny
				if min_ny >= LEAN_STEEP_COS:
					_apply_lean_chunk(_node_meshes[idx], active_fast)
	for id: int in _fast_chunks:
		if not active_fast.has(id):
			_restore_if_fast(_fast_chunks[id])
	_fast_chunks = active_fast


func _dispatch_steep(indices: Array[int]) -> void:
	if _steep_job.is_empty() and indices.size() >= STEEP_WORKER_MIN:
		_steep_job = GroundClipmapStrips.start_steep_task(
			terrain, _node_keys, _node_rects, indices, _steep_gen
		)


func _poll_steep_task(blocking: bool) -> void:
	var n := GroundClipmapPlan.poll_steep_task(_steep_job, blocking, _steep_gen, _chunk_steep)
	if n >= 0:
		steep_evals += n
		_chunks_dirty = true
