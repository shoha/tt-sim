class_name GroundClipmapStrips
extends RefCounted

## The ground clipmap's strip viewports (GroundClipmap's bake): a column and a
## row viewport per bake pass, each TILE_PX by GroundClipmapPlan.PART_TILES tiles, sharing one
## World3D per pass and pooling only the terrain chunk/tile meshes whose XZ bounds intersect the
## active strip part (painter_ground_bake.gdshader; pass 0 lit albedo + AO, pass 1 shade + AO).
## A strip's part is drawn by pointing both passes' cameras at it and rendering once; GroundClipmap
## then copies the drawn texels into its windows.
##
## A 3D viewport costs its render target plus the renderer's buffers (a strip-sized one measured
## 12 MB at 256 x 2048 and 6 MB at 256 x 1024, 2 MB of it the target; clipmap4), so the viewports
## are half a window long and live only while strips are drawn: make() when a job needs them,
## free_all() when the clipmap has been idle (GroundClipmap.STRIPS_IDLE_S). They are not the
## record of what is baked (the windows are), so making them again needs no rebake; they copy the
## live material when made, and sync_inputs() brings an older copy up to it before a patch.

## Loaded by path so scenes/terrain/ keeps zero painter/ script or preload edges (test_boot_graph).
const PAINTED_BAKE_SHADER_PATH := "res://painter/shaders/painter_ground_bake.gdshader"
## The edge of the warm-up's strip viewport, in pixels.
const WARM_PX := 64
## World-meter padding when culling source terrain tiles into a strip part's camera rect.
const TILE_PAD_M := 0.02

## [kind][pass] -> SubViewport, empty while not made.
var viewports: Array = []
var materials: Array[ShaderMaterial] = []
## Pooled MeshInstance3D nodes across both bake passes (lazily grown only to visible strip tiles).
var copies: Array[MeshInstance3D] = []
## Microseconds the last make() took on the CPU (materials, viewports, source tile index).
var last_make_usec: int = 0
## Times make() ran.
var makes: int = 0

var _worlds: Array[World3D] = []
var _holders: Array[Node3D] = []
var _pools: Array = []
var _active_counts := PackedInt32Array([0, 0])
var _src_nodes: Array[MeshInstance3D] = []
var _src_rects: Array[Rect2] = []
var _hold_all: bool = false
var _kind_rects: Array[Rect2] = [Rect2(), Rect2()]


## True while the viewports exist.
func is_made() -> bool:
	return not viewports.is_empty()


## Number of pooled MeshInstance3D nodes currently visible across both bake passes.
func active_copy_count() -> int:
	return _active_counts[0] + _active_counts[1]


## Makes the four viewports (sharing one World3D per pass) as children of `owner` and indexes
## `terrain`'s ground tiles without cloning all tile nodes up front; with `measure`, GPU timing is
## on for them.
func make(
	owner: Node,
	terrain: AuthoredTerrain,
	measure: bool,
	source_material: ShaderMaterial = null,
	bake_shader: Shader = null
) -> void:
	free_all()
	var started := Time.get_ticks_usec()
	var source: ShaderMaterial = (
		source_material if source_material != null else terrain.get_material()
	)
	if source == null:
		return
	var shader: Shader = bake_shader
	if shader == null:
		shader = load(PAINTED_BAKE_SHADER_PATH) as Shader
	if shader == null:
		return
	_index_sources(terrain)
	for p in 2:
		var mat := source.duplicate() as ShaderMaterial
		mat.shader = shader
		mat.render_priority = 0
		mat.set_shader_parameter("bake_pass", p)
		materials.append(mat)
		_worlds.append(World3D.new())
		_pools.append([])
	var px := GroundClipmapPlan.TILE_PX
	var long_px := GroundClipmapPlan.TILE_PX * GroundClipmapPlan.PART_TILES
	for kind in 2:
		var size := Vector2i(long_px, px)
		if kind == GroundClipmapPlan.Kind.COLUMN:
			size = Vector2i(px, long_px)
		var pair: Array = []
		for p in 2:
			var vp := _viewport("ClipStrip%d%d" % [kind, p], size, _worlds[p])
			if kind == 0:
				var holder := Node3D.new()
				holder.name = "StripPoolP%d" % p
				vp.add_child(holder)
				_holders.append(holder)
			owner.add_child(vp)
			(vp.get_child(0) as Camera3D).current = true
			pair.append(vp)
		viewports.append(pair)
	set_measure(measure)
	makes += 1
	last_make_usec = Time.get_ticks_usec() - started


## Frees the viewports (the next make() starts over from the live ground).
func free_all() -> void:
	for pair: Array in viewports:
		for vp: SubViewport in pair:
			vp.queue_free()
	viewports.clear()
	materials.clear()
	copies.clear()
	_worlds.clear()
	_holders.clear()
	_pools.clear()
	_active_counts = PackedInt32Array([0, 0])
	_src_nodes.clear()
	_src_rects.clear()
	_hold_all = false
	_kind_rects = [Rect2(), Rect2()]


## Brings the bake materials and source tile index up to the live ground: the uniforms of
## `source_material` (or `terrain`'s material when null) and the chunks'/tiles' current meshes.
func sync_inputs(terrain: AuthoredTerrain, source_material: ShaderMaterial = null) -> void:
	var source: ShaderMaterial = (
		source_material if source_material != null else terrain.get_material()
	)
	if source == null or source.shader == null or materials.is_empty():
		return
	for u: Dictionary in materials[0].shader.get_shader_uniform_list():
		var uniform_name := String(u.name)
		if uniform_name.begins_with("clip_") or uniform_name == "bake_pass":
			continue
		var value: Variant = source.get_shader_parameter(uniform_name)
		for mat in materials:
			mat.set_shader_parameter(uniform_name, value)
	_index_sources(terrain)


## Points both passes' cameras of `kind` at `rect` (map-frame meters, a part's PART_TILES tiles)
## from height `cam_y`, populates pooled strip nodes intersecting `rect`, and with `draw` renders
## once in this frame's draw.
func frame(kind: int, rect: Rect2, cam_y: float, draw: bool) -> void:
	_kind_rects[kind] = rect
	_sync_pool(rect)
	var center := rect.get_center()
	for vp: SubViewport in viewports[kind]:
		var cam := vp.get_child(0) as Camera3D
		cam.size = rect.size.y
		cam.position = Vector3(center.x, cam_y, center.y)
		if draw:
			vp.render_target_update_mode = SubViewport.UPDATE_ONCE


## Conservative O(1) lower bound on tile steepness from GroundGrid's 3x3 tile height spans:
## if the entire 3x3 neighborhood spans <= 0.5 * min_step, every sample normal has ny >= 0.816.
static func tile_flat_bound(grid: GroundGrid, tile_id: int, min_step: float) -> bool:
	var c := grid.tile_counts()
	if c.x <= 0 or c.y <= 0 or tile_id < 0:
		return false
	var tiles := grid.tiles()
	var cx := tile_id % c.x
	var cz := tile_id / c.x
	var lo := INF
	var hi := -INF
	for dz in range(maxi(cz - 1, 0), mini(cz + 2, c.y)):
		for dx in range(maxi(cx - 1, 0), mini(cx + 2, c.x)):
			var nt := dz * c.x + dx
			if tiles.has(nt):
				var span := grid.tile_span(nt)
				lo = minf(lo, span.x)
				hi = maxf(hi, span.y)
	return hi >= lo and hi - lo <= min_step * 0.5


## Resolves flat GroundGrid tiles in O(1) into `chunk_steep` and returns indices still needing
## exact normal-Y evaluation.
static func collect_steep_pending(
	terrain: AuthoredTerrain,
	node_keys: Array,
	node_tile_ids: PackedInt32Array,
	chunk_steep: Dictionary
) -> Array[int]:
	var pending: Array[int] = []
	if terrain == null or terrain.document == null:
		return pending
	var step := terrain.document.sample_step()
	var min_step := minf(step.x, step.y)
	var grid := terrain.ground_grid
	for i in node_keys.size():
		var key: Variant = node_keys[i]
		if chunk_steep.has(key):
			continue
		if (
			grid != null
			and node_tile_ids[i] >= 0
			and tile_flat_bound(grid, node_tile_ids[i], min_step)
		):
			chunk_steep[key] = 1.0
		else:
			pending.append(i)
	return pending


## Returns a detached height-buffer snapshot safe for WorkerThreadPool reads even if native
## TerraDerive.write_doc() mutates doc.heights in place on the main thread.
static func snapshot_heights(doc: MapDocument) -> PackedFloat32Array:
	return TerrainMeshBuilder.collision_heights(doc).duplicate()


## Dispatches a background WorkerThreadPool steepness task for `indices` of `terrain`'s document.
static func start_steep_task(
	terrain: AuthoredTerrain,
	node_keys: Array,
	node_rects: Array[Rect2],
	indices: Array[int],
	gen: int
) -> Dictionary:
	if terrain == null or terrain.document == null or indices.is_empty():
		return {}
	var doc := terrain.document
	var keys: Array = []
	var rects: Array[Rect2] = []
	for idx: int in indices:
		keys.append(node_keys[idx])
		rects.append(node_rects[idx])
	var cfg := {
		"dims": Vector2i(doc.samples_x(), doc.samples_z()),
		"step": doc.sample_step(),
		"half": doc.extent_m() * 0.5,
		"span": TerrainMeshBuilder.NORMAL_SPAN,
		"eps": TerrainMeshBuilder.EDGE_EPSILON_SAMPLES,
	}
	return GroundClipmapPlan.start_steep_task(snapshot_heights(doc), cfg, keys, rects, gen)


## Pass `p` of the `kind` strip, as the windows' sprites read it.
func texture(kind: int, p: int) -> Texture2D:
	return (viewports[kind][p] as SubViewport).get_texture()


## Every viewport's update mode (measurement holds them drawing).
func set_update(mode: SubViewport.UpdateMode) -> void:
	_hold_all = mode == SubViewport.UPDATE_ALWAYS
	for pair: Array in viewports:
		for vp: SubViewport in pair:
			vp.render_target_update_mode = mode


## Map-frame XZ rectangle of a terrain ground node, honoring per-instance custom_aabb (shared
## GroundGrid meshes) and non-identity node transforms.
static func node_xz_rect(mi: MeshInstance3D) -> Rect2:
	var aabb := mi.custom_aabb if mi.custom_aabb != AABB() else mi.get_aabb()
	if mi.transform != Transform3D.IDENTITY:
		aabb = mi.transform * aabb
	return Rect2(aabb.position.x, aabb.position.z, aabb.size.x, aabb.size.z)


func _index_sources(terrain: AuthoredTerrain) -> void:
	_src_nodes.clear()
	_src_rects.clear()
	if terrain == null or not is_instance_valid(terrain):
		return
	if terrain.ground_grid != null:
		for mi: MeshInstance3D in terrain.ground_grid.tiles().values():
			if mi != null and mi.mesh != null:
				_src_nodes.append(mi)
				_src_rects.append(node_xz_rect(mi))
		return
	for cell: Vector2i in terrain.chunk_cells():
		var mi := terrain.get_chunk(cell)
		if mi != null and mi.mesh != null:
			_src_nodes.append(mi)
			_src_rects.append(node_xz_rect(mi))


func _sync_pool(rect: Rect2) -> void:
	if _holders.size() < 2:
		return
	var visible_idx := PackedInt32Array()
	if _hold_all:
		var r0 := _kind_rects[0].grow(TILE_PAD_M) if _kind_rects[0].has_area() else Rect2()
		var r1 := _kind_rects[1].grow(TILE_PAD_M) if _kind_rects[1].has_area() else Rect2()
		for i in _src_rects.size():
			var sr: Rect2 = _src_rects[i]
			if (
				(r0.has_area() and sr.intersects(r0, true))
				or (r1.has_area() and sr.intersects(r1, true))
			):
				visible_idx.append(i)
	else:
		var padded := rect.grow(TILE_PAD_M)
		for i in _src_rects.size():
			if _src_rects[i].intersects(padded, true):
				visible_idx.append(i)
	var needed := visible_idx.size()
	for p in 2:
		var pool: Array = _pools[p]
		var holder: Node3D = _holders[p]
		var mat: ShaderMaterial = materials[p]
		var out_k := 0
		for j in needed:
			var src: MeshInstance3D = _src_nodes[visible_idx[j]]
			if not is_instance_valid(src) or src.mesh == null:
				continue
			var mi: MeshInstance3D
			if out_k < pool.size():
				mi = pool[out_k]
			else:
				mi = MeshInstance3D.new()
				mi.material_override = mat
				mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				holder.add_child(mi)
				pool.append(mi)
				copies.append(mi)
			if mi.mesh != src.mesh:
				mi.mesh = src.mesh
			if mi.transform != src.transform:
				mi.transform = src.transform
			if mi.custom_aabb != src.custom_aabb:
				mi.custom_aabb = src.custom_aabb
			var src_tile: Variant = src.get_instance_shader_parameter(&"grid_tile")
			if src_tile != null:
				if mi.get_instance_shader_parameter(&"grid_tile") != src_tile:
					mi.set_instance_shader_parameter(&"grid_tile", src_tile)
			elif mi.get_instance_shader_parameter(&"grid_tile") != null:
				mi.set_instance_shader_parameter(&"grid_tile", Vector4.ZERO)
			if not mi.visible:
				mi.visible = true
			out_k += 1
		for k in range(out_k, _active_counts[p]):
			(pool[k] as MeshInstance3D).visible = false
		_active_counts[p] = out_k


## GPU timing on or off for every viewport.
func set_measure(on: bool) -> void:
	for pair: Array in viewports:
		for vp: SubViewport in pair:
			RenderingServer.viewport_set_measure_render_time(vp.get_viewport_rid(), on)


## The measured GPU milliseconds of both passes of the `kind` strip (0 while not made).
func gpu_ms(kind: int) -> float:
	var ms := 0.0
	if kind < viewports.size():
		for vp: SubViewport in viewports[kind]:
			ms += RenderingServer.viewport_get_measured_render_time_gpu(vp.get_viewport_rid())
	return ms


## The strip bake's pipelines, one small strip viewport each (a bake shader, a bake pass), in the
## strip's own framebuffer format (the same _viewport) with a ground chunk's vertex layout
## (PainterWarmup.LAYOUT_GROUND), not drawing yet: the caller renders them one a frame
## (render_warm), since each compiles a large shader and four in one frame froze the warm-up's
## bar for 1.2 s. The first-launch graphics warm-up adds them, so the pipelines compile there: a
## level's first strip
## draw, a third of a second after the painted look landed, compiled them in one frame of 0.7 to
## 1.2 s on a cold driver cache, after the loading cover had lifted.
## Pixels: none of a map's (their own worlds, freed with the warm-up).
static func warm_viewports() -> Array[SubViewport]:
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, _warm_arrays())
	var shaders: Array[Shader] = []
	var painted_bake := load(PAINTED_BAKE_SHADER_PATH) as Shader
	if painted_bake != null:
		shaders.append(painted_bake)
	var out: Array[SubViewport] = []
	for shader: Shader in shaders:
		for p in 2:
			var stem := shader.resource_path.get_file().get_basename()
			var vp := _viewport("ClipStripWarm_%s_%d" % [stem, p], Vector2i(WARM_PX, WARM_PX))
			var mat := ShaderMaterial.new()
			mat.shader = shader
			mat.render_priority = 0
			mat.set_shader_parameter("bake_pass", p)
			var mi := MeshInstance3D.new()
			mi.mesh = mesh
			mi.material_override = mat
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			vp.add_child(mi)
			var cam := vp.get_child(0) as Camera3D
			cam.current = true
			cam.position = Vector3(0.0, 10.0, 0.0)
			cam.size = 4.0
			out.append(vp)
	return out


## The materials of `warm` (warm_viewports()) in GraphicsWarmup.keep_materials' shape: the session
## keeps them, since a material freed while the engine still specializes its pipelines waits for
## those compiles (0.4 s at the next level load; GraphicsWarmupScreen._finish).
static func warm_samples(warm: Array[SubViewport]) -> Array:
	var out: Array = []
	for vp in warm:
		var mi := vp.get_child(vp.get_child_count() - 1) as MeshInstance3D
		out.append({"material": mi.material_override})
	return out


## Draws warm viewport `index` of warm_viewports() once, in this frame's draw.
static func render_warm(warm: Array[SubViewport], index: int) -> void:
	if index >= 0 and index < warm.size() and is_instance_valid(warm[index]):
		warm[index].render_target_update_mode = SubViewport.UPDATE_ONCE


## One triangle in a ground chunk's vertex layout (PainterWarmup.LAYOUT_GROUND: vertex, normal,
## uv, uv2, index), at the origin.
static func _warm_arrays() -> Array:
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	var uv := PackedVector2Array([Vector2.ZERO, Vector2.RIGHT, Vector2.DOWN])
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3.ZERO, Vector3.RIGHT, Vector3.BACK])
	arrays[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.UP, Vector3.UP, Vector3.UP])
	arrays[Mesh.ARRAY_TEX_UV] = uv
	arrays[Mesh.ARRAY_TEX_UV2] = uv
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2])
	return arrays


static func _viewport(vp_name: String, size: Vector2i, shared_world: World3D = null) -> SubViewport:
	var vp := SubViewport.new()
	vp.name = vp_name
	if shared_world != null:
		vp.world_3d = shared_world
	else:
		vp.own_world_3d = true
	vp.size = size
	vp.transparent_bg = true
	vp.msaa_3d = Viewport.MSAA_DISABLED
	vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	vp.use_taa = false
	vp.use_debanding = false
	vp.positional_shadow_atlas_size = 0
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.keep_aspect = Camera3D.KEEP_HEIGHT
	cam.near = 0.05
	cam.far = 400.0
	cam.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
	var env := Environment.new()
	env.background_mode = Environment.BG_CLEAR_COLOR
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	env.tonemap_exposure = 1.0
	cam.environment = env
	vp.add_child(cam)
	return vp
