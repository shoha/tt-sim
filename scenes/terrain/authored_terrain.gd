# gdlint:disable=max-public-methods
class_name AuthoredTerrain
extends Node3D

## The ground of a map authored in tt-sim, built from a MapDocument: one MeshInstance3D per
## 10 m chunk (ScatterChunker cells, so sculpting and scatter regeneration share keys), the
## collision for every terrain raycast (TerrainCollision: square HeightMapShape3D tiles, one
## StaticBody3D each), and one ground ShaderMaterial that tiles the document's base_surface from
## the palette.
##
## The geometry rules (which samples a chunk owns, shared border vertices, normals across
## chunk borders, the collision transform) are pure functions in TerrainMeshBuilder; this
## node only owns the nodes and the material.
##
## Collision sits on default layer 1 / mask 1 with input_ray_pickable off, exactly like the
## StaticBody3Ds GlbUtils makes for a Blender-made map, so token drag, the drop indicator,
## DragPlaceController and MeasureTool all hit it unchanged. The tiles are scaled by the
## document's real sample step (see TerrainMeshBuilder.collision_transform), so every sample
## lands on its document world position.
##
## Sculpting edits doc.heights in place and hands the changed sample rectangle to
## queue_heights(). process_heights() then rewrites only the edited vertex rows of each chunk in
## place within a per-frame budget (surface_update_vertex_region over a CPU copy of the chunk's
## vertex stream, TerrainMeshBuilder.chunk_vertex_mirror; docs/history/performance_log.md
## "Sculpting"); after
## settle_heights() (stroke end, undo) it rebuilds each edited chunk once more so the mesh's own
## AABB, which the bounds walks read, is exact again. On a map with a session `ground_grid`
## (GroundGrid) draws the ground from the derive's tiles instead, and no chunk is built or queued.
## update_collision_region() pushes an edit's heights into the collision tiles it touched
## (update_collision() into all); refresh_skirt() follows an edit on the map edge.
##
## Ground layers. Every surface
## the map uses is a layer of the ground's Texture2DArrays, the base at layer 0, and the
## shader finds the few around each pixel from the document's own index maps (biome slots
## and density, the painted surfaces' top-4 entries) and a routing table per biome
## (GroundLayerBinding binds it all; GroundLayers holds the rules, TerrainRules and the
## shader the automatic dressing). A brush edits the document in place, then calls
## update_ground_region() with the changed sample rectangle, which replaces the index maps
## (native copies) and the broad edge's tint there (GroundBroadTint). A biome or surface first
## painted mid-session appends a layer and sets uniforms; the material is never rebuilt. The
## broad tint's CPU mirror (get_broad_tint()) is kept for tests.
##
## Wet dressing. On a map with water the ground also draws each biome's water bed
## and wet shore where MapDocument.water_dressing says (WaterDressing: bed, shore, wet line
## per sample; build() computes it, the editor recomputes it after a water or height edit and
## calls refresh_water_dressing()), as rule surfaces like cliff and scree, and paths yield to
## the bed. The field is one RGBA8 ImageTexture (water_weights), replaced whole.
##
## Rule fields. The automatic dressing reads two per-vertex fields (curvature and
## steepness nearby, TerrainRules.sample_fields) carried in the chunks' UV2. They are kept
## for the whole grid (get_rule_fields()); settle_heights() recomputes them
## CURVATURE_RADIUS_M around everything edited since the last settle, and the settling
## rebuild carries them into the chunks (mid-stroke only the vertices move).
## River exits: rivers leaving the map run on into the skirt (RiverExitMesh, SkirtExits;
## apply_river_exits()). The opaque skirt's fade follows the environment (SkirtBackdrop).
## Ground look: when a biome of the map carries a ground_look, a
## GroundLookBake child bakes its zones and painted light and binds the ground, the skirt and the
## biome's grass; build() rebakes, a re-tabling update_ground_region() re-plans (ground_look()).
## The ground and the skirt draw the plain shaders (no look code at all) until the bake binds a
## look, which swaps in the looked twins (set_looked); losing the last looked biome swaps back.

## The ground a brush or zone edit changed, in grid samples (the rectangle the edit passed;
## queue_heights and settle_heights add the rule fields' reach; a whole-grid rect for an edit
## with none). The ground clipmap (GroundClipmap) rebakes just that part.
signal ground_edited(sample_rect: Rect2i)

const CHUNK_NAME_PREFIX := "TerrainChunk"
const COLLISION_NAME := "TerrainCollision"
const SKIRT_NAME := "TerrainSkirt"
const GROUND_SHADER := preload("res://shaders/authored_ground.gdshader")
const SKIRT_SHADER := preload("res://shaders/authored_ground_skirt.gdshader")
## The same with the GROUND LOOK path compiled in (bound by set_looked).
const GROUND_LOOKED_SHADER := preload("res://shaders/authored_ground_looked.gdshader")
const SKIRT_LOOKED_SHADER := preload("res://shaders/authored_ground_skirt_looked.gdshader")
## The skirt's inner ring (TerrainSkirt, the mesh's second surface): the skirt shaders with the
## shadow reception back, so a caster at the map edge shadows the ground just beyond it.
const SKIRT_RING_SHADER := preload("res://shaders/authored_ground_skirt_ring.gdshader")
const SKIRT_RING_LOOKED_SHADER := preload(
	"res://shaders/authored_ground_skirt_ring_looked.gdshader"
)
## The ground's and the skirt's render_priority (GroundPalette.build_ground_material; the skirt
## duplicates it). Above the foliage's 0, so the opaque passes sort the ground after the foliage
## and the depth pre-pass runs the ground's fragment only where no card already covers it: 1.39
## -> 1.09 ms pre-pass at the 100 ft forest's home view, 1080p, pixel-identical
## (docs/history/performance_log.md "Ground pre-pass").
const GROUND_RENDER_PRIORITY := 1
## The skirt fades out this far past the map edge (skirt_fade_m), the distance stretched
## by up to +-SKIRT_WOBBLE with noise; the ring is wide enough for the longest stretch.
const SKIRT_FADE_M := 24.0
const SKIRT_WOBBLE := 0.45
## Half height of the skirt's culling box (in-place edge edits move it without rebuilding).
const SKIRT_AABB_HALF_HEIGHT_M := 200.0
## A chunk whose heights span no more than this is flat and casts no shadow
## (chunk_shadow_casting).
const FLAT_CHUNK_M := 0.02
## The palette maps of a ground surface, keyed as in the palette, and the ground shader's
## layer array of each (GroundLayerArrays).
const LAYER_MAPS := GroundLayerArrays.UNIFORMS
## Main-thread time a frame gives prepared layers' uploads (prepare_surfaces) before it stops;
## one map (a raw-cache read and one layer upload) always goes.
const PREP_BUDGET_USEC := 4000
## Set on a ground material built without palette textures (its layers take the neutral earth
## of GroundLayerArrays.DEFAULTS).
const FALLBACK_META := &"authored_ground_fallback"

var document: MapDocument = null
var palette_root: String = PaletteLibrary.DEFAULT_ROOT
## True while a sculpt stroke is held (HeightEditor sets it). A follower of ground_edited may then
## refresh less often or off the main thread: the stroke's end edits the whole stroke once more
## (settle_heights() emits its rule-field rect), and that edit is followed exactly, at once.
var stroke_held: bool = false
## Microseconds, for measurement, of the last update_ground_region() call, its broad refresh,
## the last process_heights() call (and chunks it updated), the last refresh_skirt(), and the
## rule fields the last settle_heights() recomputed.
var last_biome_update_usec: int = 0
var last_broad_update_usec: int = 0
var last_heights_usec: int = 0
var last_heights_chunks: int = 0
var last_skirt_usec: int = 0
var last_fields_usec: int = 0
var height_version: int = 0  ## Bumped per height texture refresh (GroundHeightField follows).
## The displaced grid drawing the ground in place of chunks (GroundGrid.attach), or null.
var ground_grid: GroundGrid = null

var _material: ShaderMaterial = null
var _back_caster := false
var _chunks: Dictionary[Vector2i, MeshInstance3D] = {}
var _collision: TerrainCollision = null
## The ground's layers, index maps, routing and broad edge.
var _layers := GroundLayerBinding.new()
## The wet dressing texture (MapDocument.water_dressing; WaterDressing), null without water.
var _water_texture: ImageTexture = null
## The dressing bytes last uploaded to _water_texture, for refresh_water_dressing()'s changed
## rect (the document's array itself: a packed array copies on write, so this one stays as bound).
var _bound_dressing := PackedByteArray()
## Whole-grid rule fields: {"curvature", "steep"} (TerrainMeshBuilder.grid_fields).
var _fields: Dictionary = {}
## cell -> chunk mesh arrays a loader's worker built (AuthoredLoadPrep), used once each.
var _prepared_chunks: Dictionary = {}
## Samples whose rule fields height edits have made stale, recomputed by settle_heights().
var _fields_dirty: Rect2i = Rect2i()
## Ground textures loading on background threads (warm_biome_surface), held once loaded.
var _warmer := TerrainSurfaceWarmer.new()
## cell -> TerrainMeshBuilder.chunk_vertex_mirror() of chunks edited in place.
var _mirrors: Dictionary = {}
## cell -> Rect2i of samples waiting for an in-place update, in queue order.
var _dirty_heights: Dictionary = {}
## Cells edited in place since the last settle_heights().
var _edited: Dictionary = {}
## Cells waiting for their settling rebuild.
var _settling: Dictionary = {}
var _skirt_dirty: bool = false
## The skirt's material, made once per build() so a sculpt refresh reuses it.
var _skirt_material: ShaderMaterial = null
## The inner ring's material (TerrainSkirt.ring_material), kept in step with _skirt_material.
var _skirt_ring_material: ShaderMaterial = null
## TerrainMeshBuilder.skirt_vertex_mirror() once the edge is first edited, and the samples
## waiting for refresh_skirt().
var _skirt_mirror: Dictionary = {}
var _skirt_rect: Rect2i = Rect2i()
## SkirtExits.channel_mirror() of the exits' patch once the edge is first edited ({} before).
var _channel_mirror: Dictionary = {}
## RiverExitMesh.build() of the skirt now ({} when no river leaves the map).
var _exits: Dictionary = {}
## cell -> Vector2(lowest, highest) height of the chunk (grown only by in-place updates,
## exact after a rebuild).
var _chunk_heights: Dictionary = {}
## get_height_texture(), and whether height edits made it stale since settle_heights().
var _height_texture: ImageTexture = null
var _height_texture_stale: bool = false
## The ground look's bake, made once the map first has a biome with a look (null before).
var _look_bake: GroundLookBake = null
## True while this terrain defers Classic PBR ground machinery (GroundLayerBinding texture arrays,
## GroundLookBake, GroundClipmap) because Painted overrides the chunks and skirt.
var _painted_only: bool = false
## True once Classic ground layers are bound on `_material` (lazily built on switch to Classic).
var _classic_ground_ready: bool = false


func _ready() -> void:
	set_process(false)


## A terrain for `doc`, fully built: every chunk, the collision body and the material.
## With `with_chunks` false the chunk meshes are left for the caller to build with
## rebuild_chunks() (the play-time load spreads them over frames: about 0.8 ms each, 49 on
## a 200 ft map). `prepared` is AuthoredLoadPrep's worker output (the wet dressing, rule
## fields, skirt and chunk arrays); whatever it lacks is computed here.
static func create(
	doc: MapDocument,
	root: String = PaletteLibrary.DEFAULT_ROOT,
	with_chunks: bool = true,
	prepared: Dictionary = {},
	painted_only: bool = false
) -> AuthoredTerrain:
	var terrain := AuthoredTerrain.new()
	terrain.name = "AuthoredTerrain"
	terrain.build(doc, root, with_chunks, prepared, painted_only)
	return terrain


## Resource paths of every palette texture build() binds for `doc` (GroundPalette, where
## the palette helpers live), the fire's reserved surfaces included.
static func texture_paths(
	doc: MapDocument, root: String = PaletteLibrary.DEFAULT_ROOT
) -> PackedStringArray:
	return GroundPalette.texture_paths(
		doc, root, fire_surfaces(doc, root, not doc.water_bodies.is_empty())
	)


## The palette surfaces build() will bind as ground layers for `doc`
## (GroundLayerBinding.planned_layers: the map's own, then the fire's reserved ones the arrays'
## capacity step holds): what a load bakes ahead (SurfaceStore.prebake). Water counts from the
## water bodies too, since the wet dressing that decides it in build() may not be computed yet.
static func layer_surfaces(
	doc: MapDocument, root: String = PaletteLibrary.DEFAULT_ROOT
) -> PackedStringArray:
	var water := not doc.water_bodies.is_empty() or not doc.water_dressing.is_empty()
	return GroundLayerBinding.planned_layers(doc, root, water, fire_surfaces(doc, root, water))


## The surfaces a fire's change brings to `doc` at once (FireSweep.plan_for: the palette's
## burnt forest biome's ground, cliff, scree and accent surfaces, its water bed and shore on a
## map with water, and the ash), drawable ones other than the base; none of the biome's when it
## would draw as the base. build() binds them ahead of their first use
## (GroundLayerBinding.reserve) and texture_paths() loads them with the map's own, because a
## fire's op reaches every peer with nothing armed: binding them there read three surfaces'
## textures from disk and back from the GPU in one frame (78 ms on a fresh 200 ft map, 55 ms
## of it the layer arrays' sync, 27 to 36 ms with the textures already loaded).
static func fire_surfaces(doc: MapDocument, root: String, water: bool) -> PackedStringArray:
	return GroundPalette.fire_surfaces(doc, root, water)


## Builds (or rebuilds from scratch) everything for `doc`; the chunk meshes only with
## `with_chunks` (see create(), and `prepared` there).
func build(
	doc: MapDocument,
	root: String = PaletteLibrary.DEFAULT_ROOT,
	with_chunks: bool = true,
	prepared: Dictionary = {},
	painted_only: bool = false
) -> void:
	document = doc
	palette_root = root
	_painted_only = painted_only
	_classic_ground_ready = not painted_only
	for chunk in _chunks.values():
		chunk.free()
	if ground_grid != null:
		ground_grid.free()
	ground_grid = null
	if _look_bake != null:
		_look_bake.unbind()
		_look_bake.free()
		_look_bake = null
	GroundClipmap.detach(self)
	_chunks.clear()
	_mirrors.clear()
	_dirty_heights.clear()
	_edited.clear()
	_settling.clear()
	_chunk_heights.clear()
	_skirt_dirty = false
	_fields_dirty = Rect2i()
	_skirt_material = null
	_skirt_ring_material = null
	if _classic_ground_ready:
		_material = GroundPalette.build_ground_material(doc.base_surface, doc.map_seed, root)
	else:
		_material = _make_deferred_material(doc.map_seed)
	# The wet dressing first: whether the map has water decides the layer list.
	if prepared.has(AuthoredLoadPrep.DRESSING):
		doc.water_dressing = prepared[AuthoredLoadPrep.DRESSING]
	else:
		WaterDressing.refresh(doc)
	_layers = GroundLayerBinding.new()
	_layers.document = doc
	_layers.material = _material
	_layers.palette_root = root
	if _classic_ground_ready:
		_layers.reserve = fire_surfaces(doc, root, _has_water())
		_layers.build(doc, _material, root, _has_water())
	_bind_water_dressing()
	_fields = prepared.get(AuthoredLoadPrep.FIELDS, {})
	if _fields.is_empty():
		_fields = TerrainMeshBuilder.grid_fields(doc)
	_prepared_chunks = prepared.get(AuthoredLoadPrep.CHUNKS, {}).duplicate()
	if with_chunks:
		rebuild_chunks(TerrainMeshBuilder.chunk_cells(doc))
	update_collision()
	_build_skirt(prepared.get(AuthoredLoadPrep.SKIRT, {}))
	_refresh_height_texture()
	if _classic_ground_ready:
		_sync_ground_look(true)
		if GroundClipmap.flag_on():
			GroundClipmap.attach(self)


## True while Classic PBR ground machinery is deferred because Painted draws the ground.
func is_painted_ground() -> bool:
	return _painted_only and not _classic_ground_ready


## Switches Classic PBR ground machinery off (Painted active) or lazily materializes it (Classic).
func set_painted_only(on: bool) -> void:
	_painted_only = on
	if on:
		var cm := GroundClipmap.of(self)
		if cm != null and not cm.has_override_target():
			GroundClipmap.detach(self)
		if _look_bake != null:
			_look_bake.unbind()
			_look_bake.free()
			_look_bake = null
			set_looked(false)
		_release_classic_layers()
	else:
		ensure_classic_ground()


## Lazily binds Classic PBR ground layers, skirt tables, look bake and clipmap when Classic takes
## over a terrain built under Painted mode. No-op when Classic ground is already ready.
func ensure_classic_ground() -> void:
	if _classic_ground_ready or document == null or _material == null:
		return
	_classic_ground_ready = true
	var surface: Dictionary = PaletteLibrary.surfaces(palette_root).get(
		SurfaceStore.runtime_name(document.base_surface), {}
	)
	if GroundPalette.load_texture(palette_root, surface.get("albedo", "")) == null:
		_material.set_meta(FALLBACK_META, true)
	elif _material.has_meta(FALLBACK_META):
		_material.remove_meta(FALLBACK_META)
	var held_cb := _layers.held_surfaces if _layers != null else Callable()
	_layers = GroundLayerBinding.new()
	_layers.held_surfaces = held_cb
	_layers.reserve = fire_surfaces(document, palette_root, _has_water())
	_layers.build(document, _material, palette_root, _has_water())
	_bind_water_dressing()
	if _skirt_material != null:
		for uniform in [
			"layer_grid_origin", "layer_grid_step", "layer_tint", "broad_present", "broad_tint_map"
		]:
			_skirt_material.set_shader_parameter(uniform, _material.get_shader_parameter(uniform))
	_sync_skirt_tables()
	_sync_ground_look(true)
	if GroundClipmap.flag_on():
		GroundClipmap.attach(self)


func _make_deferred_material(map_seed: int) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = GROUND_SHADER
	material.render_priority = GROUND_RENDER_PRIORITY
	material.set_shader_parameter("breakup_seed", map_seed & 0x7fffffff)
	return material


func _release_classic_layers() -> void:
	if not _classic_ground_ready:
		return
	_classic_ground_ready = false
	var held_cb := _layers.held_surfaces if _layers != null else Callable()
	_layers = GroundLayerBinding.new()
	_layers.document = document
	_layers.material = _material
	_layers.palette_root = palette_root
	_layers.held_surfaces = held_cb
	var clear_uniforms: Array = GroundLayerArrays.UNIFORMS.values()
	clear_uniforms.append_array(Array(GroundLayerBinding.INDEX_MAPS))
	clear_uniforms.append_array(
		["broad_tint_map", "look_tex_0", "look_tex_1", "look_tex_2", "look_tex_3", "look_steep"]
	)
	for mat in [_material, _skirt_material, _skirt_ring_material]:
		if mat == null:
			continue
		for uniform in clear_uniforms:
			mat.set_shader_parameter(uniform, null)
		for flag in ["look_present", "biome_present", "paint_present", "broad_present"]:
			mat.set_shader_parameter(flag, 0)


## The shared ground material.
func get_material() -> ShaderMaterial:
	return _material


## Whether the chunks cast their shadow with their back faces only (TerrainBackCaster): the
## Painted look's way, set by PainterSurfaces while it paints this terrain.
func set_back_caster(on: bool) -> void:
	_back_caster = on
	if ground_grid != null:
		ground_grid.set_back_caster(on)
	for cell in _chunks:
		var chunk := _chunks[cell]
		TerrainBackCaster.apply(chunk, TerrainBackCaster.casting(chunk), on)


## The skirt's material (a duplicate of the ground's, made by build()), or null.
func get_skirt_material() -> ShaderMaterial:
	return _skirt_material


## The inner ring's material (the skirt's second surface and the river channel patch), or null.
## It follows the skirt's material uniform for uniform (sync_skirt_ring()). Read by tests.
func get_skirt_ring_material() -> ShaderMaterial:
	return _skirt_ring_material


## Copies the skirt material's uniforms onto the ring's, after code that wrote them to the skirt
## alone (GroundLookBake's tables). The terrain's own syncs call it themselves.
func sync_skirt_ring() -> void:
	if _skirt_material != null and _skirt_ring_material != null:
		TerrainSkirt.sync_ring(_skirt_material, _skirt_ring_material)


## The ground look's bake (GroundLookBake), or null while no biome of the map carries a look.
func ground_look() -> GroundLookBake:
	return _look_bake


## The ground shader for the skirt (`skirt`) or the map, with the look path (`looked`) or not.
static func ground_shader(skirt: bool, looked: bool) -> Shader:
	if skirt:
		return SKIRT_LOOKED_SHADER if looked else SKIRT_SHADER
	return GROUND_LOOKED_SHADER if looked else GROUND_SHADER


## The shader for the skirt's inner ring, with the look path (`looked`) or not.
static func ring_shader(looked: bool) -> Shader:
	return SKIRT_RING_LOOKED_SHADER if looked else SKIRT_RING_SHADER


## True while the ground draws the looked shader (set_looked).
func is_looked() -> bool:
	return _material != null and _material.shader.resource_path.contains("_looked")


## Binds the looked shaders (`looked`) or the plain ones on the ground and the skirt, keeping
## every uniform. GroundLookBake calls it with the tables it binds, so the variant follows the
## map's looked biomes on every peer (each rebuilds and re-plans from its own document). A
## ground clipmap (GroundClipmap) puts its own variant back the frame after.
func set_looked(looked: bool) -> void:
	if _material != null and _material.shader != ground_shader(false, looked):
		_material.shader = ground_shader(false, looked)
	if _skirt_material != null and _skirt_material.shader != ground_shader(true, looked):
		_skirt_material.shader = ground_shader(true, looked)
	if _skirt_ring_material != null and _skirt_ring_material.shader != ring_shader(looked):
		_skirt_ring_material.shader = ring_shader(looked)
		sync_skirt_ring()


## Bakes the ground look again from the palette's looks as they are now (the biome designer
## edits a biome's look in place): one GPU pass per looked biome, no map rebuild.
func refresh_ground_look() -> void:
	_sync_ground_look(true)


## Brings the ground look up to the document (see GroundLookBake.sync); makes its node when a
## biome with a look first appears. Nothing at all for a map whose biomes carry none.
func _sync_ground_look(rebake: bool) -> void:
	if not _classic_ground_ready:
		return
	if _look_bake == null:
		if not GroundLookBake.has_look(document, palette_root):
			return
		_look_bake = GroundLookBake.new()
		_look_bake.terrain = self
		add_child(_look_bake)
	_look_bake.sync(rebake)


## The ground skirt: the base surface continued past the map edge, fading into the backdrop
## (see SKIRT in shaders/authored_ground.gdshaderinc), so a zoomed-out view shows the map
## dissolving into the background instead of a cut rectangle; the rivers that leave the map
## run on in it (SkirtExits children; see the header). Decoration only: no
## collision, no shadow casting, and Constants.BOUNDS_EXEMPT_META keeps it out of the pan
## bounds and the reflection probe. Rebuilt by build(); a height edit on the map edge
## refreshes its geometry (refresh_skirt(); its inner edge copies the boundary heights).
func get_skirt() -> MeshInstance3D:
	return get_node_or_null(SKIRT_NAME) as MeshInstance3D


## Ring width for the skirt: the longest noise-stretched fade plus a margin.
static func skirt_width_m() -> float:
	return SKIRT_FADE_M / (1.0 - SKIRT_WOBBLE) + 2.0


## Builds the skirt node from `parts` (RiverExitMesh.skirt_parts(): the skirt's arrays and
## the river exits; computed here when empty), its material made once per build().
func _build_skirt(parts: Dictionary = {}) -> void:
	var old := get_skirt()
	if old != null:
		old.free()
	if _skirt_material == null:
		_skirt_material = TerrainSkirt.material(
			_material, _layers, document, SKIRT_FADE_M, SKIRT_WOBBLE
		)
	if _skirt_ring_material == null:
		_skirt_ring_material = TerrainSkirt.ring_material(
			_skirt_material, is_looked(), TerrainSkirt.ring_edge_m(skirt_width_m())
		)
	if parts.is_empty():
		parts = RiverExitMesh.skirt_parts(document, skirt_width_m(), SKIRT_FADE_M, SKIRT_WOBBLE)
	_exits = parts.get("exits", {})
	var mesh := TerrainSkirt.mesh(
		parts.skirt, _skirt_material, _skirt_ring_material, int(parts.get("ring_split", 0))
	)
	_skirt_mirror = parts.get("mirror", {})  # Built with the parts; refresh_skirt() needs it.
	_channel_mirror = {}
	_skirt_rect = Rect2i()
	var skirt := SkirtExits.decoration(SKIRT_NAME, mesh)
	SkirtExits.decorate(
		skirt, _exits, _skirt_material, document, SKIRT_FADE_M, SKIRT_WOBBLE, _skirt_ring_material
	)
	_sync_skirt_water()
	add_child(skirt)


## Rebuilds the skirt, keeping its material, with `parts` (RiverExitMesh.skirt_parts() from
## AuthoredWater's refresh worker; {} when no river leaves the map) when either has an exit.
func apply_river_exits(parts: Dictionary) -> void:
	if _exits.is_empty() and (parts.get("exits", {}) as Dictionary).is_empty():
		return
	_build_skirt(parts)


## The current river exits' geometry (RiverExitMesh.build(); {} when none). Do not modify.
func river_exits() -> Dictionary:
	return _exits


func _sync_skirt_water() -> void:
	if _skirt_material != null:
		var channel := not _exits.is_empty() and _has_water()
		SkirtExits.sync_water(_skirt_material, _material, channel)
		sync_skirt_ring()


## Brings the skirt's geometry up to the current boundary heights (a sculpt edit on the map
## edge), keeping its node and its material: no material is duplicated, so the ground's
## uniforms and the shader's compiled pipelines stay as they are. Only the boundary samples
## queue_heights() marked are rewritten, in place (surface_update_vertex_region over a
## CPU copy of the vertex stream, TerrainMeshBuilder.skirt_vertex_mirror): with its rings
## the whole skirt took about 11 ms to rebuild, every frame of a stroke on the edge. The
## triangles and UVs never change (they depend on XZ only).
func refresh_skirt() -> void:
	var started := Time.get_ticks_usec()
	_skirt_dirty = false
	var skirt := get_skirt()
	if skirt == null or _skirt_material == null:
		_build_skirt()
		return
	var width := skirt_width_m()
	if _skirt_mirror.is_empty():
		_skirt_mirror = TerrainMeshBuilder.skirt_vertex_mirror(document, width, SKIRT_FADE_M)
	TerrainSkirt.update_in_place(
		skirt.mesh as ArrayMesh, _skirt_mirror, document, _skirt_rect, width, SKIRT_FADE_M
	)
	# The exits' patch follows over the same samples (its touched columns only).
	var channel := skirt.get_node_or_null(NodePath(SkirtExits.CHANNEL_NAME)) as MeshInstance3D
	if channel != null:
		if _channel_mirror.is_empty():
			_channel_mirror = SkirtExits.channel_mirror(_exits, document)
		SkirtExits.update_channel_in_place(
			channel.mesh as ArrayMesh,
			_channel_mirror,
			_exits,
			document,
			_skirt_rect,
			width,
			SKIRT_FADE_M
		)
	_skirt_rect = Rect2i()
	last_skirt_usec = Time.get_ticks_usec() - started


## The palette surface of each ground layer, in layer order (the base first).
func ground_layers() -> PackedStringArray:
	return _layers.layers()


## The ground's binding (layer list, routing, index maps, broad edge). Do not modify.
func layer_binding() -> GroundLayerBinding:
	return _layers


## The broad edge's CPU tint mirror (GroundBroadTint.tint_plane: RGBAF, one texel per sample,
## premultiplied color and weight). Do not modify.
func get_broad_tint() -> Image:
	return _layers.tint_mirror


## The whole-grid rule fields {"curvature", "steep"} the chunks carry in UV2
## (TerrainRules.sample_fields). Do not modify.
func get_rule_fields() -> Dictionary:
	return _fields


## Brings the ground up to the document's biome masks and painted surfaces after an edit of
## the samples in `sample_rect` (sample coordinates, position = first sample, size in
## samples; clipped to the grid): the index maps are replaced whole (the document's bytes,
## native copies) and the broad edge's tint recomputed over the rectangle. Call it after
## every mask or paint edit with a rectangle covering every sample changed since the last
## call. A biome or painted surface added to the document since the last call first gets its
## layers (appended; only uniforms and new array layers are set). An empty `sample_rect` re-plans
## the tables alone (a Paint stroke's end, after its dabs refreshed their own samples): it emits
## ground_edited over the whole grid only when that rebuilt the broad tint whole, since otherwise
## no sample draws differently (the ground clipmap then patches the stroke alone).
func update_ground_region(sample_rect: Rect2i) -> void:
	var start := Time.get_ticks_usec()
	var grid := Rect2i(0, 0, document.samples_x(), document.samples_z())
	if not _classic_ground_ready:
		last_broad_update_usec = 0
		last_biome_update_usec = Time.get_ticks_usec() - start
		if sample_rect.has_area():
			ground_edited.emit(sample_rect.intersection(grid))
		return
	var retabled := _layers.needs_retable(_has_water())
	var whole := _layers.update_region(sample_rect.intersection(grid), _has_water())
	if retabled:
		_sync_skirt_tables()
		_sync_ground_look(false)
	last_broad_update_usec = _layers.last_broad_usec
	last_biome_update_usec = Time.get_ticks_usec() - start
	if whole:
		ground_edited.emit(grid)
	elif sample_rect.has_area():
		ground_edited.emit(sample_rect.intersection(grid))


## Brings the ground's wet dressing up to the document's water_dressing (WaterDressing
## .refresh(), which the caller runs after a water or height edit): re-tables the layers when
## the map gains or loses water (the bed and shore surfaces are layers only with water) and
## uploads the field (the whole texture: about 0.25 MB on a 200 ft map). ground_edited marks only
## the samples whose dressing bytes changed since the last upload (WaterDressing.changed_rect),
## nothing when none did (a raise far from water), and the whole grid after a re-table: every
## listener grows the rect by what its texels read around a sample.
func refresh_water_dressing() -> void:
	var grid := Rect2i(0, 0, document.samples_x(), document.samples_z())
	var changed := WaterDressing.changed_rect(
		_bound_dressing, document.water_dressing, grid.size.x, grid.size.y
	)
	if not _classic_ground_ready:
		var toggled := _bound_dressing.is_empty() != document.water_dressing.is_empty()
		if toggled or changed.has_area():
			_bind_water_dressing()
		_sync_skirt_water()
		if toggled:
			ground_edited.emit(grid)
		elif changed.has_area():
			ground_edited.emit(changed)
		return
	var retabled := _layers.needs_retable(_has_water())
	if retabled:
		update_ground_region(Rect2i())
	if retabled or changed.has_area():
		_bind_water_dressing()
	_sync_skirt_water()
	if retabled:
		ground_edited.emit(grid)
	elif changed.has_area():
		ground_edited.emit(changed)


## The skirt follows the ground's layer arrays and its edge surface after a re-table.
func _sync_skirt_tables() -> void:
	if _skirt_material != null:
		GroundAccents.sync_skirt(_skirt_material, _material)
		TerrainSkirt.sync_ground(_skirt_material, document, _layers)
		_sync_skirt_water()


## The wet dressing texture (WaterDressing layout), or null with no water. Do not modify.
func get_water_texture() -> ImageTexture:
	return _water_texture


## Whether the document's wet dressing gained or lost its field since the last upload (the first
## water on a map, or the last one gone) and refresh_water_dressing() has not run yet: that refresh
## re-tables the layers and marks the whole grid, so a follower of ground_edited that reads the
## dressing can wait for it rather than rebuild whole now and again then.
func water_dressing_pending() -> bool:
	return document != null and document.water_dressing.size() != _bound_dressing.size()


func _has_water() -> bool:
	return document != null and not document.water_dressing.is_empty()


func _bind_water_dressing() -> void:
	var field := document.water_dressing
	var size := Vector2i(document.samples_x(), document.samples_z())
	_bound_dressing = field
	if field.size() != size.x * size.y * WaterDressing.CHANNELS:
		_water_texture = null
		_material.set_shader_parameter("water_present", 0)
		_material.set_shader_parameter("water_weights", null)
		return
	var image := Image.create_from_data(size.x, size.y, false, Image.FORMAT_RGBA8, field)
	if _water_texture != null and Vector2i(_water_texture.get_size()) == size:
		_water_texture.update(image)
	else:
		_water_texture = ImageTexture.create_from_image(image)
	_material.set_shader_parameter("water_weights", _water_texture)
	_material.set_shader_parameter("water_present", 1)


## Starts loading the surface textures of palette biome `biome_id` (ground, cliff, scree,
## accents) on background threads, so the first dab that gives one a slot binds cached
## textures instead of loading them on the main thread (21 to 25 ms for a new surface,
## measured). Harmless for surfaces already bound or the base.
func warm_biome_surface(biome_id: String) -> void:
	if not _classic_ground_ready:
		return
	var biome := PaletteLibrary.biome(biome_id, palette_root)
	var bound := ground_layers()
	var names := GroundAccents.surface_names(biome.get("ground_accents", []))
	var keys := ["ground_surface", "cliff_surface", "scree_surface"]
	if _has_water():
		keys.append_array(["water_bed_surface", "shore_surface"])
	for key in keys:
		names.append(biome.get(key, ""))
	for surface_name: String in names:
		if surface_name == "" or surface_name == document.base_surface or bound.has(surface_name):
			continue
		warm_surface(surface_name)


## Starts loading the textures of palette surface `surface_name` on background threads
## (see warm_biome_surface; the Paint tool warms a surface when its tile is picked).
func warm_surface(surface_name: String) -> void:
	if not _classic_ground_ready:
		return
	_warmer.request(palette_root, surface_name)
	if not _warmer.is_idle():
		set_process(true)


## Binds the ground layers of palette surfaces `surfaces` ahead of their first use, a few maps
## per frame (GroundLayerBinding.prepare: the first dab, landing or Dress that brings one then
## sets only uniforms). Harmless for surfaces already bound, the base or unavailable ones.
func prepare_surfaces(surfaces: PackedStringArray) -> void:
	if not _classic_ground_ready or _layers == null:
		return
	_layers.prepare(surfaces)
	if _layers.is_preparing():
		set_process(true)


## Prepares the layers the map's first water brings (each biome's water bed and shore and the
## base's; prepare_surfaces), when the map has none yet: the Water tool calls it when picked.
func prepare_water() -> void:
	if not _classic_ground_ready or _layers == null or document == null or _has_water():
		return
	_prepare_wanted(GroundLayerBinding.gather_inputs(document, palette_root, true))


## Prepares exactly the layers the first dab of palette biome `biome_id` brings
## (GroundLayers.wanted of the document's biome list with the biome added: its ground, rules and
## drawable accents, none for a biome drawn as the base), so a prepare never binds a layer the
## stroke does not use. Nothing when the map already has the biome. The biome pick calls it.
func prepare_biome(biome_id: String) -> void:
	if (
		not _classic_ground_ready
		or _layers == null
		or document == null
		or biome_id == ""
		or biome_id in document.biome_ids
	):
		return
	var ids := document.biome_ids.duplicate()
	ids.append(biome_id)
	_prepare_wanted(GroundLayerBinding.gather_inputs(document, palette_root, _has_water(), ids))


## prepare_surfaces() for every surface GroundLayers.wanted(`inputs`) names.
func _prepare_wanted(inputs: Dictionary) -> void:
	var wants := GroundLayers.wanted(inputs)
	var names: PackedStringArray = wants.get("surfaces", PackedStringArray()).duplicate()
	names.append_array(wants.get("accents", PackedStringArray()))
	prepare_surfaces(names)


## Collects finished warm-up loads, holding each texture until the node goes, so the
## resource cache keeps it for the layer bind; uploads prepared layers within PREP_BUDGET_USEC
## a frame (at least one map).
func _process(_delta: float) -> void:
	_warmer.collect()
	var started := Time.get_ticks_usec()
	while _layers != null and _layers.prepare_step():
		if Time.get_ticks_usec() - started >= PREP_BUDGET_USEC:
			break
	if _warmer.is_idle() and (_layers == null or not _layers.is_preparing()):
		set_process(false)


func _exit_tree() -> void:
	_warmer.release()


## Rebuilds the ground layers from scratch, as every load does, when the session's list ran
## past GroundLayers.MAX_LAYERS (a fresh, compacted list may hold every surface again).
## Called on save. Returns true when it rebuilt (the whole ground is edited: a clipmap rebakes).
func replan_ground_layers() -> bool:
	if not _classic_ground_ready or not _layers.overflowed():
		return false
	_layers.build(document, _material, palette_root, _has_water())
	_sync_skirt_tables()
	ground_edited.emit(Rect2i(0, 0, document.samples_x(), document.samples_z()))
	return true


## The broad edge's tint map (see GroundBroadTint.broad_image). Do not modify. Read by tests.
func get_broad_texture() -> ImageTexture:
	return _layers.broad_texture


## Every chunk cell that currently has a mesh.
func chunk_cells() -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	cells.assign(_chunks.keys())
	return cells


## The chunk node for `cell`, or null.
func get_chunk(cell: Vector2i) -> MeshInstance3D:
	return _chunks.get(cell, null)


## The collision's tile bodies (TerrainCollision), empty before build(). Read by tests.
func get_collision_bodies() -> Array[StaticBody3D]:
	return _collision.bodies() if _collision != null else [] as Array[StaticBody3D]


## Rebuilds the meshes of the given chunk cells from the document's current heights,
## leaving every other chunk untouched. Cells outside the map are ignored. Normals read
## neighboring samples across chunk borders, so after a height edit pass every cell whose
## samples are within one sample of the edit (a sculpt brush's dab rect grown by one step).
## The rule fields (UV2) are the ones kept since build() or the last queue_heights(): a
## height edit goes through queue_heights(), which refreshes them.
func rebuild_chunks(cells: Array[Vector2i]) -> void:
	for cell in cells:
		# The chunk now matches the document; a vertex copy kept for in-place edits may not.
		_mirrors.erase(cell)
		_dirty_heights.erase(cell)
		_settling.erase(cell)
		_rebuild_chunk(cell)


func _rebuild_chunk(cell: Vector2i) -> void:
	var mesh: ArrayMesh = null
	if _prepared_chunks.has(cell):
		mesh = TerrainMeshBuilder.mesh_of(_prepared_chunks[cell], _material)
		_prepared_chunks.erase(cell)
	else:
		mesh = TerrainMeshBuilder.build_chunk_mesh(document, cell, _material, _fields)
	if mesh == null:
		var old: MeshInstance3D = _chunks.get(cell, null)
		if old != null:
			TerrainBackCaster.apply(
				old, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, _back_caster
			)
			old.queue_free()
			_chunks.erase(cell)
		_chunk_heights.erase(cell)
		return
	var chunk: MeshInstance3D = _chunks.get(cell, null)
	if chunk == null:
		chunk = MeshInstance3D.new()
		chunk.name = CHUNK_NAME_PREFIX + ScatterChunker.cell_suffix(cell)
		add_child(chunk)
		_chunks[cell] = chunk
	chunk.mesh = mesh
	TerrainBackCaster.apply(chunk, chunk_shadow_casting(mesh), _back_caster)
	var aabb := mesh.get_aabb()
	_chunk_heights[cell] = Vector2(aabb.position.y, aabb.end.y)


## Queues the chunks whose vertices the height samples of `sample_rect` (grid coordinates)
## change: every sample in it, and the samples one step around it, whose normals read
## them. process_heights() does the work. The rule fields (curvature, steepness nearby)
## that read these samples, up to TerrainRules.CURVATURE_RADIUS_M plus a step out, are only
## marked: settle_heights() recomputes them once for the whole edit (per dab they cost 5 to
## 10 ms of a stroke frame). Mid-stroke the cliff follows the live normals; scree and lip
## catch up when the stroke settles, with the plants.
func queue_heights(sample_rect: Rect2i) -> void:
	var grid := Rect2i(0, 0, document.samples_x(), document.samples_z())
	_height_texture_stale = true
	_prepared_chunks.clear()  # Built from the heights before this edit.
	var step := document.sample_step()
	var reach := TerrainRules.radius_samples(minf(step.x, step.y)) + 1
	var fields_rect := sample_rect.grow(reach).intersection(grid)
	if fields_rect.has_area():
		_fields_dirty = MaskBrush.merge_rect(_fields_dirty, fields_rect)
		ground_edited.emit(fields_rect)
	var grown := sample_rect.grow(TerrainMeshBuilder.NORMAL_RADIUS).intersection(grid)
	if not grown.has_area():
		return
	var world := MaskBrush.sample_rect_to_world(document, grown).grow(maxf(step.x, step.y))
	# Under the grid (GroundGrid) no chunk is queued: the bridge uploads the derive's tiles.
	for cell in ScatterGenerator.cells_in_bounds(world) if ground_grid == null else []:
		var rect := TerrainMeshBuilder.chunk_sample_rect(document, cell)
		if rect.size == Vector2i.ZERO:
			continue
		var part := grown.intersection(Rect2i(rect.position, rect.size + Vector2i.ONE))
		if not part.has_area():
			continue
		var queued: Rect2i = _dirty_heights.get(cell, Rect2i())
		_dirty_heights.erase(cell)
		_dirty_heights[cell] = MaskBrush.merge_rect(queued, part)
	if (
		grown.position.x == 0
		or grown.position.y == 0
		or grown.end.x == grid.end.x
		or grown.end.y == grid.end.y
	):
		_skirt_dirty = true
		_skirt_rect = MaskBrush.merge_rect(_skirt_rect, grown)


## Updates queued chunks until `budget_usec` of main-thread time is spent (at least one
## chunk per call, so progress is guaranteed; a negative budget does everything): first the
## in-place vertex updates, then the skirt, then settling rebuilds. Returns true when no
## height work is left.
func process_heights(budget_usec: int = -1) -> bool:
	var started := Time.get_ticks_usec()
	var chunks := 0
	for cell in _dirty_heights.keys():
		if chunks > 0 and budget_usec >= 0 and Time.get_ticks_usec() - started >= budget_usec:
			break
		var part: Rect2i = _dirty_heights[cell]
		_dirty_heights.erase(cell)
		_update_chunk_in_place(cell, part)
		chunks += 1
	var spent := func() -> bool:
		return budget_usec >= 0 and Time.get_ticks_usec() - started >= budget_usec
	if _dirty_heights.is_empty() and _skirt_dirty and not (chunks > 0 and spent.call()):
		refresh_skirt()
	if _dirty_heights.is_empty():
		for cell in _settling.keys():
			if spent.call() and chunks > 0:
				break
			_settling.erase(cell)
			_rebuild_chunk(cell)
			chunks += 1
	last_heights_usec = Time.get_ticks_usec() - started
	last_heights_chunks = chunks
	return not has_height_work()


## True while height updates, a skirt refresh or settling rebuilds are waiting.
func has_height_work() -> bool:
	return not _dirty_heights.is_empty() or _skirt_dirty or not _settling.is_empty()


## True while chunks edited in place still differ from a rebuild (their meshes report the
## AABB they had before the edit); settle_heights() queues their rebuild.
func has_unsettled_chunks() -> bool:
	return not _edited.is_empty() or not _settling.is_empty() or _fields_dirty.has_area()


## Queues a rebuild of every chunk edited in place since the last call (a stroke's end, an undo, a
## landing), which process_heights() runs: the same geometry, the AABB exact again for the bounds
## walks and the shadow casting a flat chunk turns off (a chunk still queued for an in-place update
## skips it). It also brings the rule fields up to date for everything queued since the last call
## (one TerrainRules.sample_fields pass over the edit grown by CURVATURE_RADIUS_M; none under the
## grid, which draws the derive's) and queues the rebuild of every chunk they changed (UV2 carries
## them; kept vertex copies too), and the height texture (get_height_texture()).
func settle_heights() -> void:
	if _height_texture_stale:
		_refresh_height_texture()
	if _fields_dirty.has_area():
		var started := Time.get_ticks_usec()
		var columns := document.samples_x()
		if ground_grid == null:
			TerrainRules.store_fields(
				TerrainRules.sample_fields(
					TerrainMeshBuilder.collision_heights(document),
					columns,
					document.samples_z(),
					document.sample_step(),
					_fields_dirty
				),
				columns,
				_fields.curvature,
				_fields.steep
			)
		for cell in _mirrors:
			TerrainMeshBuilder.write_attribute_region(
				_mirrors[cell], _fields_dirty, _fields, columns
			)
		var world := MaskBrush.sample_rect_to_world(document, _fields_dirty)
		for cell in ScatterGenerator.cells_in_bounds(
			world.grow(maxf(document.sample_step().x, 0.01))
		):
			if _chunks.has(cell):
				_settling[cell] = true
		ground_edited.emit(_fields_dirty)  # The settling rebuild carries the new fields.
		_fields_dirty = Rect2i()
		last_fields_usec = Time.get_ticks_usec() - started
	for cell in _edited:
		_settling[cell] = true
	_edited.clear()
	for cell in _dirty_heights:
		_mirrors.erase(cell)
		if _chunks.has(cell):
			_settling[cell] = true
	_dirty_heights.clear()


## The lowest and highest ground height (Vector2(min, max), map frame) over every chunk:
## exact after a rebuild, and never below the truth during a stroke (in-place edits only
## widen it); the grid's tiles' (exact at every landing) when it draws. Vector2.ZERO for neither.
func height_range() -> Vector2:
	if ground_grid != null:
		return ground_grid.height_range()
	if _chunk_heights.is_empty():
		return Vector2.ZERO
	var span := Vector2(INF, -INF)
	for heights: Vector2 in _chunk_heights.values():
		span.x = minf(span.x, heights.x)
		span.y = maxf(span.y, heights.y)
	return span


## height_range() in world space (the terrain's global transform applied: the level's map
## scale and offset).
func world_height_range() -> Vector2:
	var span := height_range()
	if not is_inside_tree():
		return span
	var low := global_transform * Vector3(0.0, span.x, 0.0)
	var high := global_transform * Vector3(0.0, span.y, 0.0)
	return Vector2(minf(low.y, high.y), maxf(low.y, high.y))


## The heights for the grid overlay (TerrainMeshBuilder.height_image, GridOverlay.set_ground),
## updated in place by build() and settle_heights() (stroke end, cancel, undo, redo).
func get_height_texture() -> ImageTexture:
	if _height_texture == null:
		_refresh_height_texture()
	return _height_texture


func _refresh_height_texture() -> void:
	_height_texture_stale = false
	height_version += 1
	if document == null:
		return
	var image := TerrainMeshBuilder.height_image(document)
	if _height_texture == null or Vector2i(_height_texture.get_size()) != image.get_size():
		_height_texture = ImageTexture.create_from_image(image)
	else:
		_height_texture.update(image)


func _update_chunk_in_place(cell: Vector2i, part: Rect2i) -> void:
	var chunk: MeshInstance3D = _chunks.get(cell, null)
	if chunk == null or not chunk.mesh is ArrayMesh:
		return
	var mesh := chunk.mesh as ArrayMesh
	var mirror: Dictionary = _mirrors.get(cell, {})
	var rect: Rect2i
	var first_row := 0
	var last_row := 0
	var span := Vector2(INF, -INF)
	if mirror.is_empty():
		# First edit of this chunk: the whole stream from the current heights and fields.
		mirror = TerrainMeshBuilder.chunk_vertex_mirror(document, cell, _fields)
		if mirror.is_empty():
			return
		_mirrors[cell] = mirror
		rect = mirror.rect
		last_row = int(mirror.rows) - 1
		span = TerrainMeshBuilder.mirror_span(mirror)
	else:
		rect = mirror.rect
		span = TerrainMeshBuilder.write_vertex_region(document, mirror, part)
		first_row = maxi(part.position.y - rect.position.y, 0)
		last_row = mini(part.end.y - 1 - rect.position.y, int(mirror.rows) - 1)
	var bytes := TerrainMeshBuilder.vertex_rows_bytes(mirror, first_row, last_row)
	mesh.surface_update_vertex_region(0, bytes.position_offset, bytes.positions)
	mesh.surface_update_vertex_region(0, bytes.normal_offset, bytes.normals)
	_edited[cell] = true
	# The mesh keeps its build-time AABB; culling reads the custom one, widened to the new
	# heights (exact again after the settling rebuild).
	var known: Vector2 = _chunk_heights.get(cell, span)
	var widened := Vector2(minf(known.x, span.x), maxf(known.y, span.y))
	_chunk_heights[cell] = widened
	var base := mesh.get_aabb()
	mesh.custom_aabb = AABB(
		Vector3(base.position.x, widened.x, base.position.z),
		Vector3(base.size.x, maxf(widened.y - widened.x, 0.0), base.size.z)
	)
	if widened.y - widened.x > FLAT_CHUNK_M:
		TerrainBackCaster.apply(chunk, GeometryInstance3D.SHADOW_CASTING_SETTING_ON, _back_caster)


## Shadow casting for a chunk mesh: off when the chunk is flat. A flat chunk can only
## shadow itself, and the directional shadow's self-shadowing darkens flat ground about
## 10 % in steps that follow the cascade splits (a horizontal line across a zoomed-out map,
## and a seam against the ground skirt, which casts nothing). A sculpted chunk casts shadows.
static func chunk_shadow_casting(mesh: Mesh) -> GeometryInstance3D.ShadowCastingSetting:
	if mesh.get_aabb().size.y <= FLAT_CHUNK_M:
		return GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return GeometryInstance3D.SHADOW_CASTING_SETTING_ON


## Pushes the document's current heights into every collision tile (TerrainCollision).
func update_collision() -> void:
	if _collision == null:
		_collision = TerrainCollision.new()
		_collision.name = COLLISION_NAME
		add_child(_collision)
	_collision.build(document)


## Marks the collision tiles holding any sample of `sample_rect` (what a height edit changed)
## for flush_collision().
func mark_collision(sample_rect: Rect2i) -> void:
	if _collision != null:
		_collision.mark(sample_rect)


## Pushes the document's heights into the marked collision tiles (every tile before the first
## build or after the grid changed size). Returns the tiles rebuilt.
func flush_collision() -> int:
	if _collision == null:
		update_collision()
		return _collision.tile_count()
	return _collision.flush(document)


## mark_collision(`sample_rect`), then flush_collision().
func update_collision_region(sample_rect: Rect2i) -> int:
	mark_collision(sample_rect)
	return flush_collision()
