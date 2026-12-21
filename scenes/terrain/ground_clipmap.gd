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
const BAKE_SHADER := GroundClipmapStrips.BAKE_SHADER
const BAKE_LOOKED_SHADER := GroundClipmapStrips.BAKE_LOOKED_SHADER
## The strip copy: a 2D draw with blending off (an overwrite).
const BLIT_SHADER := preload("res://shaders/ground_clipmap_blit.gdshader")
## The map ground with the clipmap's read compiled in, plain and looked.
const CLIP_SHADER := preload("res://shaders/authored_ground_clip.gdshader")
const CLIP_LOOKED_SHADER := preload("res://shaders/authored_ground_clip_looked.gdshader")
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
## Bytes of one level: two RGBA8 windows.
const LEVEL_BYTES := 2 * GroundClipmapPlan.WINDOW_PX * GroundClipmapPlan.WINDOW_PX * 4
## The command-line flags that turn the clipmap on and off for a run (on in authoring too).
const FLAG := "--ground-clipmap"
const NO_FLAG := "--no-ground-clipmap"
## Whether a map the player plays gets the clipmap without a flag (the Ground detail setting,
## GroundClipmapSetting, can still turn it off). Authoring never does: the editor needs the
## live ground, and the clipmap there is only for tests (FLAG).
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
var _look: GroundLookBake = null  # the look whose restamps are connected
var _signature: Array = []
var _settle: float = 0.0
var _stage: int = 0  # 0 idle, 1 a strip is drawing, 2 a window is drawing
var _job: Dictionary = {}
var _job_level: int = -1
var _commit_level: int = -1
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
	var at: Node = node
	while at != null:
		# By method: GameMap is found without naming it (it would pull the play web into this script).
		if at.has_method("setup_authoring"):
			return bool(at.get("authoring_mode"))
		at = at.get_parent()
	return false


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
	if terrain != null and not terrain.ground_edited.is_connected(_on_edited):
		terrain.ground_edited.connect(_on_edited)
	if not RenderingServer.frame_post_draw.is_connected(_on_frame_drawn):
		RenderingServer.frame_post_draw.connect(_on_frame_drawn)


func _exit_tree() -> void:
	if RenderingServer.frame_post_draw.is_connected(_on_frame_drawn):
		RenderingServer.frame_post_draw.disconnect(_on_frame_drawn)
	if terrain != null and is_instance_valid(terrain):
		terrain.ground_edited.disconnect(_on_edited)
	if _look != null and is_instance_valid(_look):
		_look.masses_restamped.disconnect(_on_restamped)
	_look = null
	_restore_fast_chunks()
	_unbind()
	read = false


func _on_frame_drawn() -> void:
	_drawn_count += 1


## True when this clipmap should not run: the player turned Ground detail off, Classic is gated
## while Painted draws without a Painted target, or the map is in authoring, unless forced on.
func _suppressed() -> bool:
	if forced or OS.get_cmdline_user_args().has(FLAG):
		return false
	if GroundClipmapSetting.current == GroundClipmapSetting.OFF:
		return true
	if (
		not has_override_target()
		and terrain != null
		and is_instance_valid(terrain)
		and terrain.is_painted_ground()
	):
		return true
	return suppressed_for(self)


## True once the node has made a window or a strip.
func _allocated() -> bool:
	return _strips.is_made() or _levels.any(func(lv: Variant) -> bool: return lv != null)


## How many strip viewports exist now (4 while strips are drawn, 0 once idle), for measurement.
## Read by tests.
func strip_viewport_count() -> int:
	return _strips.viewports.size() * 2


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
	var nodes := GroundGrid.ground_nodes(terrain)
	for key: Variant in nodes:
		var mi: MeshInstance3D = nodes[key]
		if mi == null or mi.mesh == null:
			continue
		if _override_fast_material != null and mi.material_override == _override_fast_material:
			lean += 1
		else:
			combined += 1
	return {"lean": lean, "combined": combined, "total": lean + combined}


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


## The map ground's shader for the look and `read`: the clip variant while it reads the windows,
## else the plain one (AuthoredTerrain.set_looked puts the plain ones back on a look change, so
## this runs every frame).
func _sync_shader() -> void:
	var mat := _target_material()
	if mat == null:
		return
	if mat.shader != null and mat.shader.resource_path.is_empty():
		return  # a measurement's own shader (the render-job rig); leave it
	var want: Shader = null
	if _override_material != null:
		want = _override_clip if read else _override_plain
	else:
		var looked := terrain.is_looked()
		want = AuthoredTerrain.ground_shader(false, looked)
		if read:
			want = CLIP_LOOKED_SHADER if looked else CLIP_SHADER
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
	if _stage != 0 or _settle > 0.0 or _has_dirty:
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
	frame_bake_ms = 0.0
	if _stage == 2:
		if DisplayServer.get_name() != "headless" and _drawn_count <= _stage_drawn:
			return
		_finish_window()
	elif _stage == 1:
		if DisplayServer.get_name() != "headless" and _drawn_count <= _stage_drawn:
			return
		_blit()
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
	_release_idle(delta)


## Frees the strip viewports once nothing has been drawn for STRIPS_IDLE_S (not while measuring).
func _release_idle(delta: float) -> void:
	if _stage != 0 or _patching or _has_dirty or measure:
		_idle_s = 0.0
		return
	_idle_s += delta
	if _idle_s >= STRIPS_IDLE_S and _strips.is_made():
		_strips.free_all()


# ---- the ground the bake reads ----


## A signature of what the bake reads; when it changes the levels are emptied and rebuilt after
## the ground has stayed still for SETTLE_S.
func _watch_ground(delta: float) -> void:
	var mat := _target_material()
	var chunks := 0
	var nodes := GroundGrid.ground_nodes(terrain)
	for cell: Vector2i in nodes:
		var mi: MeshInstance3D = nodes[cell]
		if mi != null and mi.mesh != null:
			chunks += 1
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
		var look := terrain.ground_look()
		if look != _look:
			if _look != null and is_instance_valid(_look):
				_look.masses_restamped.disconnect(_on_restamped)
			_look = look
			if look != null:
				look.masses_restamped.connect(_on_restamped)
		# Brush, zone and sculpt edits and mass restamps are not in it: they arrive as rectangles (a
		# rebuilt chunk is a new mesh, which a patch picks up; the count changes while a map loads).
		sig = [
			mat.get_instance_id(),
			chunks,
			look.bakes if look != null else -1,
			mat.get_shader_parameter("look_present"),
		]
	if sig != _signature:
		_signature = sig
		_settle = SETTLE_S
		_chunk_steep.clear()
		_chunk_holes.clear()
		_chunks_dirty = true
		_clear_edit()
		_invalidate_state()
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
	for lv: Level in _levels:
		if lv != null:
			lv.valid = Rect2i()
	_bind_dirty = true
	_chunks_dirty = true


# ---- edits ----


## An edit of the grid samples `rect` (AuthoredTerrain.ground_edited): the ground shows the live
## blend over its rectangle from now on and the tiles under it rebake once it has been quiet.
func _on_edited(rect: Rect2i) -> void:
	var doc := terrain.document
	if doc == null or not rect.has_area():
		return
	var share := float(rect.get_area()) / float(maxi(doc.samples_x() * doc.samples_z(), 1))
	if share >= WHOLE_SHARE:
		invalidate()
		return
	var step := doc.sample_step()
	_mark(MaskBrush.sample_rect_to_world(doc, rect).grow(maxf(step.x, step.y) + HOLE_PAD_M))


## The ground look restamped the grass masses over `world_rect` (world XZ meters): the bake there
## changed, as an edit's would (the look bake's own texel of filtering added).
func _on_restamped(world_rect: Rect2) -> void:
	var doc := terrain.document
	if doc == null or not world_rect.has_area():
		return
	var a := terrain.to_local(Vector3(world_rect.position.x, 0.0, world_rect.position.y))
	var b := terrain.to_local(Vector3(world_rect.end.x, 0.0, world_rect.end.y))
	var local := Rect2(Vector2(a.x, a.z), Vector2.ZERO).expand(Vector2(b.x, b.z))
	var ext := doc.extent_m()
	if local.get_area() >= WHOLE_SHARE * ext.x * ext.y:
		invalidate()
		return
	_mark(local.grow(1.0 / GroundLookBake.TEXELS_PER_M + HOLE_PAD_M))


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
	if terrain.has_height_work() or terrain.has_unsettled_chunks():
		_dirty_quiet = EDIT_QUIET_S
		return
	if _override_busy.is_valid() and bool(_override_busy.call()):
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
	var rect := vp.get_visible_rect()
	var heights := terrain.height_range()
	var y_ref := (heights.x + heights.y) * 0.5
	_cam_y = heights.y + 60.0
	var to_local := terrain.global_transform.affine_inverse()
	var best := 0.0
	var found := false
	for frac in [0.5, 0.9]:
		var at := Vector2(rect.size.x * 0.5, rect.size.y * frac)
		var from := to_local * cam.project_ray_origin(at)
		var dir := (to_local.basis * cam.project_ray_normal(at)).normalized()
		if absf(dir.y) < 1e-4:
			continue
		var t := (y_ref - from.y) / dir.y
		if t <= 0.0:
			continue
		var p := from + dir * t
		if not found:
			_focus = Vector2(p.x, p.z)
			found = true
		var world_p := terrain.to_global(p)
		var flat := Vector3(dir.x, 0.0, dir.z)
		if flat.length() < 1e-4:
			continue
		var right := terrain.global_transform.basis * flat.normalized().cross(Vector3.UP)
		if right.length_squared() < 1e-8:
			continue
		var c := cam.unproject_position(world_p)
		var across := cam.unproject_position(world_p + right * 0.5).distance_to(c) * 2.0
		best = maxf(best, across)
	_px_per_m = best
	return found


func _hold_levels(delta: float) -> void:
	var ext := terrain.document.extent_m()
	_map_extent = maxf(ext.x, ext.y)
	_top = GroundClipmapPlan.top_level(_map_extent)
	_finest = GroundClipmapPlan.finest_level(_px_per_m, _top)
	var cap := GroundClipmapSetting.current
	if cap > 0:
		_finest = maxi(_finest, _top - cap + 1)  # the setting's level cap: the sharpest go first
	for l in GroundClipmapPlan.CLIP_LEVELS:
		var wanted := l >= _finest and l <= _top
		var lv: Level = _levels[l]
		if wanted:
			if lv == null:
				_levels[l] = _make_level(l)
				_bind_dirty = true
				if measure:
					_measure_all()
			else:
				lv.unused_s = 0.0
		elif lv != null:
			lv.unused_s += delta
			if lv.unused_s >= RELEASE_S:
				_free_level(l)
				_bind_dirty = true


func _retarget() -> void:
	for l in GroundClipmapPlan.CLIP_LEVELS:
		var lv: Level = _levels[l]
		if lv == null:
			continue
		var target: Rect2i
		if lv.is_static:
			target = GroundClipmapPlan.static_block(l, Vector2.ZERO)
		else:
			target = GroundClipmapPlan.target_block(l, _focus, lv.target)
		if target != lv.target:
			lv.target = target
			_chunks_dirty = true
			var kept := GroundClipmapPlan.clip_valid(lv.valid, target)
			if kept != lv.valid:
				lv.valid = kept
				_bind_dirty = true


# ---- strips ----


## The next strip: the coarsest incomplete level first, so the map is always covered by the
## widest level before the finer ones fill.
func _start_job() -> void:
	if _stage != 0:
		return  # a strip's next part is drawing
	for l in range(GroundClipmapPlan.CLIP_LEVELS - 1, -1, -1):
		var lv: Level = _levels[l]
		if lv == null:
			continue
		var job := GroundClipmapPlan.next_job(lv.valid, lv.target)
		if job.is_empty():
			continue
		_begin_job(l, job)
		return
	if _patching:
		_start_patch_job()


## Starts strip `job` of level `l`: the strip viewports made if they were freed, its parts planned
## and the first drawn. False when there is no ground to make them from.
func _begin_job(l: int, job: Dictionary) -> bool:
	if not _strips.is_made():
		_strips.make(self, terrain, measure, _override_material, _override_bake)
		if not _strips.is_made():
			return false
	_job = job
	_job_level = l
	_parts = GroundClipmapPlan.parts(
		int(job.get("from", job.span)), int(job.get("count", GroundClipmapPlan.TILES))
	)
	_part = 0
	_render_part()
	_stage = 1
	_stage_drawn = _drawn_count
	return true


## The next strip of the edit's patch; a strip whose tile left the window (the block moved) or
## was never baked is dropped. The patch ends with its last strip.
func _start_patch_job() -> void:
	while not _patch.is_empty():
		var item: Dictionary = _patch.pop_front()
		var lv: Level = _levels[item.level]
		var job: Dictionary = item.job
		if lv == null or lv.valid.size.x <= 0 or lv.valid.size.y <= 0:
			continue
		var tile: int = job.tile
		var column: bool = job.kind == GroundClipmapPlan.Kind.COLUMN
		var inside := (
			tile >= lv.valid.position.x and tile < lv.valid.end.x
			if column
			else tile >= lv.valid.position.y and tile < lv.valid.end.y
		)
		var along: int = lv.target.position.y if column else lv.target.position.x
		if not inside or job.span != along:
			continue
		job.after = lv.valid
		if _begin_job(item.level, job):
			return
	_end_patch()


## Draws the job's current part: both passes' cameras on its PART_TILES tiles, rendered once.
func _render_part() -> void:
	var started := Time.get_ticks_usec()
	var part: Vector2i = _parts[_part]
	var rect := GroundClipmapPlan.strip_rect(_job_level, _job.kind, _job.tile, part.x)
	_strips.frame(_job.kind, rect, _cam_y, true)
	texels_baked += GroundClipmapPlan.PART_TEXELS
	last_job_usec = Time.get_ticks_usec() - started


## The part is drawn: copy its tiles into the level's two windows.
func _blit() -> void:
	var lv: Level = _levels[_job_level]
	if lv == null or not _strips.is_made():
		_stage = 0
		return
	var kind: int = _job.kind
	if measure:
		# The strips drew last frame; a timing is only readable the frame after its draw.
		last_job_ms = _strips.gpu_ms(kind)
		frame_bake_ms += last_job_ms
		bake_ms_total += last_job_ms
	var part: Vector2i = _parts[_part]
	var pieces := GroundClipmapPlan.blits(kind, _job.tile, part.x, part.y)
	for p in 2:
		var tex := _strips.texture(kind, p)
		var pair: Array = lv.sprites[p]
		for i in 2:
			var sprite: Sprite2D = pair[i]
			sprite.visible = i < pieces.size()
			if sprite.visible:
				sprite.texture = tex
				sprite.region_rect = Rect2(pieces[i].src)
				sprite.position = Vector2(pieces[i].dst)
		lv.windows[p].render_target_update_mode = SubViewport.UPDATE_ONCE
	_commit_level = _job_level
	_stage = 2
	_stage_drawn = _drawn_count


## The windows were drawn last frame: the next part draws, or after the last the strip's tiles
## count as baked.
func _finish_window() -> void:
	_stage = 0
	var lv: Level = _levels[_commit_level] if _commit_level >= 0 else null
	if measure and lv != null and not _job.is_empty():
		# The windows drew last frame (the strips the frame before, read in _blit).
		var ms := 0.0
		for vp: SubViewport in lv.windows:
			ms += _gpu_ms(vp)
		last_job_ms += ms
		frame_bake_ms += ms
		bake_ms_total += ms
	if lv != null and not _job.is_empty() and _part + 1 < _parts.size() and _strips.is_made():
		_part += 1
		_render_part()
		_stage = 1
		_stage_drawn = _drawn_count
		return
	if lv != null and not _job.is_empty():
		lv.valid = GroundClipmapPlan.clip_valid(_job.after, lv.target)
		# The job's after was computed from the valid rectangle when it started; a retarget since
		# may have cut it, and clip_valid keeps it inside the block.
		_bind_dirty = true
		jobs_done += 1
	_job = {}
	_commit_level = -1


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
	for p in 2:
		var vp := SubViewport.new()
		vp.name = "ClipL%dP%d" % [l, p]
		vp.size = Vector2i(GroundClipmapPlan.WINDOW_PX, GroundClipmapPlan.WINDOW_PX)
		vp.disable_3d = true
		vp.transparent_bg = true
		vp.render_target_clear_mode = SubViewport.CLEAR_MODE_NEVER
		vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
		vp.canvas_item_default_texture_filter = Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_NEAREST
		var pair: Array = []
		for i in 2:
			var sprite := Sprite2D.new()
			sprite.centered = false
			sprite.region_enabled = true
			sprite.visible = false
			sprite.material = _blit_material
			vp.add_child(sprite)
			pair.append(sprite)
		lv.sprites.append(pair)
		add_child(vp)
		lv.windows.append(vp)
	return lv


func _free_level(l: int) -> void:
	var lv: Level = _levels[l]
	if lv == null:
		return
	for vp in lv.windows:
		vp.queue_free()
	_levels[l] = null
	if _job_level == l:
		_stage = 0
		_job = {}


## The ground changed whole: the strip viewports go (the next strip makes them from the live
## material; they snapshot its uniforms) and every level is emptied, to be baked again.
func _restart_strips() -> void:
	_strips.free_all()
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
	var valid := PackedVector4Array()
	var info := PackedVector4Array()
	var tex_a: Array[Texture2D] = []
	var tex_b: Array[Texture2D] = []
	for l in GroundClipmapPlan.CLIP_LEVELS:
		var lv: Level = _levels[l]
		var tile := GroundClipmapPlan.tile_m(l)
		var texel := 1.0 / GroundClipmapPlan.density(l)
		if lv == null:
			valid.append(GroundClipmapPlan.valid_rect_m(l, Rect2i(), Rect2()))
			info.append(Vector4(1.0 / GroundClipmapPlan.extent_m(l), tile, 0.0, 0.0))
			tex_a.append(null)
			tex_b.append(null)
			continue
		valid.append(
			GroundClipmapPlan.valid_rect_m(l, lv.valid, bounds if lv.is_static else Rect2())
		)
		var fade := texel if lv.is_static else tile * 0.5
		info.append(Vector4(1.0 / GroundClipmapPlan.extent_m(l), fade, texel * 2.0, 0.0))
		tex_a.append(lv.windows[0].get_texture())
		tex_b.append(lv.windows[1].get_texture())
	for mat: ShaderMaterial in mats:
		for l in GroundClipmapPlan.CLIP_LEVELS:
			mat.set_shader_parameter("clip_a%d" % l, tex_a[l])
			mat.set_shader_parameter("clip_b%d" % l, tex_b[l])
		mat.set_shader_parameter("clip_valid", valid)
		mat.set_shader_parameter("clip_info", info)
		mat.set_shader_parameter("clip_d0", GroundClipmapPlan.D0)
		mat.set_shader_parameter("clip_top", _top)


func _unbind() -> void:
	var mats := _target_materials()
	if mats.is_empty():
		return
	var empty := GroundClipmapPlan.valid_rect_m(0, Rect2i(), Rect2())
	var empty_arr := PackedVector4Array([empty, empty, empty, empty, empty])
	for mat: ShaderMaterial in mats:
		mat.set_shader_parameter("clip_valid", empty_arr)
		mat.set_shader_parameter("clip_hole", empty)
		for l in GroundClipmapPlan.CLIP_LEVELS:
			mat.set_shader_parameter("clip_a%d" % l, null)
			mat.set_shader_parameter("clip_b%d" % l, null)


# ---- per-chunk lean / combined material selection ----


static func _node_xz_rect(mi: MeshInstance3D) -> Rect2:
	var aabb := mi.get_aabb()
	return Rect2(aabb.position.x, aabb.position.z, aabb.size.x, aabb.size.z)


func _view_allows_lean() -> bool:
	if _px_per_m <= 0.0:
		return false
	if _px_per_m >= LEAN_NEAR_PX_PER_M:
		return false
	if _finest > GroundClipmapPlan.finest_level(_px_per_m, _top) + 1:
		return false
	return _px_per_m > GroundClipmapPlan.density(_top) * LEAN_FAR_FACTOR


func _level_covers_rect(l: int, rect: Rect2, bounds: Rect2) -> bool:
	if l < 0 or l >= _levels.size():
		return false
	var lv: Level = _levels[l]
	if lv == null or lv.valid.size.x <= 0 or lv.valid.size.y <= 0:
		return false
	var v4 := GroundClipmapPlan.valid_rect_m(l, lv.valid, bounds if lv.is_static else Rect2())
	if v4.x >= v4.z or v4.y >= v4.w:
		return false
	var vr := Rect2(v4.x, v4.y, v4.z - v4.x, v4.w - v4.y)
	if lv.is_static and lv.valid == lv.target:
		return vr.grow(0.02).encloses(rect)
	var texel := 1.0 / GroundClipmapPlan.density(l)
	var margin := 2.0 * texel + (texel if lv.is_static else GroundClipmapPlan.tile_m(l) * 0.5)
	var safe := vr.grow(-margin)
	return safe.has_area() and safe.encloses(rect)


func _chunk_covered(rect: Rect2, bounds: Rect2) -> bool:
	var want := _top
	for l in range(_finest, _top + 1):
		var lv: Level = _levels[l]
		if lv == null or lv.target.size.x <= 0:
			continue
		var t4 := GroundClipmapPlan.valid_rect_m(l, lv.target, bounds if lv.is_static else Rect2())
		if t4.x < t4.z and Rect2(t4.x, t4.y, t4.z - t4.x, t4.w - t4.y).grow(0.02).encloses(rect):
			want = l
			break
	if _level_covers_rect(want, rect, bounds):
		return true
	var want_lv: Level = _levels[want] if want < _levels.size() else null
	var fade_to_next := want == _finest or (want_lv != null and want_lv.valid == want_lv.target)
	if fade_to_next and want + 1 <= _top and _level_covers_rect(want + 1, rect, bounds):
		return true
	return false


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
	var nodes := GroundGrid.ground_nodes(terrain)
	for key: Variant in _chunk_steep.keys():
		var mi: MeshInstance3D = nodes.get(key, null)
		if mi == null or mi.mesh == null or _node_xz_rect(mi).intersects(grown, true):
			_chunk_steep.erase(key)
	for key: Variant in _chunk_holes.keys():
		var mi: MeshInstance3D = nodes.get(key, null)
		if mi == null or mi.mesh == null or _node_xz_rect(mi).intersects(grown, true):
			_chunk_holes.erase(key)


func _restore_fast_chunks() -> void:
	if _fast_chunks.is_empty():
		return
	for id: int in _fast_chunks:
		var mi: Variant = _fast_chunks[id]
		if (
			is_instance_valid(mi)
			and _override_fast_material != null
			and (mi as MeshInstance3D).material_override == _override_fast_material
		):
			(mi as MeshInstance3D).material_override = _override_material
	_fast_chunks.clear()


## Assigns the lean clipmap material per chunk/tile when flat, covered by baked levels and clear
## of active edit holes, keeping steep cliffs and edited chunks on the combined fallback material.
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
	var nodes := GroundGrid.ground_nodes(terrain)
	var active_fast := {}
	for key: Variant in nodes:
		var mi: MeshInstance3D = nodes[key]
		if mi == null or mi.mesh == null:
			continue
		var rect := _node_xz_rect(mi)
		var use_lean := false
		if not (hole_active and rect.intersects(hole, true)) and _chunk_covered(rect, bounds):
			var has_terrain_hole := false
			if doc_has_holes:
				if _chunk_holes.has(key):
					has_terrain_hole = bool(_chunk_holes[key])
				else:
					has_terrain_hole = TerrainMeshBuilder.rect_has_holes(
						doc, rect.grow(LEAN_TERRAIN_HOLE_PAD_M)
					)
					_chunk_holes[key] = has_terrain_hole
			if not has_terrain_hole:
				var min_ny: float
				if _chunk_steep.has(key):
					min_ny = float(_chunk_steep[key])
				else:
					min_ny = TerrainMeshBuilder.rect_min_normal_y(doc, rect)
					_chunk_steep[key] = min_ny
				use_lean = min_ny >= LEAN_STEEP_COS
		var id := mi.get_instance_id()
		if use_lean:
			if (
				mi.material_override == _override_material
				or mi.material_override == _override_fast_material
			):
				if mi.material_override != _override_fast_material:
					mi.material_override = _override_fast_material
				active_fast[id] = mi
		elif _fast_chunks.has(id):
			if mi.material_override == _override_fast_material:
				mi.material_override = _override_material
	for id: int in _fast_chunks:
		if not active_fast.has(id):
			var old_mi: Variant = _fast_chunks[id]
			if (
				is_instance_valid(old_mi)
				and (old_mi as MeshInstance3D).material_override == _override_fast_material
			):
				(old_mi as MeshInstance3D).material_override = _override_material
	_fast_chunks = active_fast
