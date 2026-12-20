class_name GroundClipmapStrips
extends RefCounted

## The ground clipmap's strip viewports (GroundClipmap's bake): a column and a
## row viewport per bake pass, each TILE_PX by GroundClipmapPlan.PART_TILES tiles, holding a copy
## of every chunk mesh on a copy of the map's ground material with the bake shader
## (authored_ground_bake*.gdshader, the ground include with GROUND_BAKE_OUT; pass 0 lit albedo and
## AO, pass 1 normal and roughness). A strip's part is drawn by pointing both passes' cameras at
## it and rendering once; GroundClipmap then copies the drawn texels into its windows.
##
## A 3D viewport costs its render target plus the renderer's buffers (a strip-sized one measured
## 12 MB at 256 x 2048 and 6 MB at 256 x 1024, 2 MB of it the target; clipmap4), so the viewports
## are half a window long and live only while strips are drawn: make() when a job needs them,
## free_all() when the clipmap has been idle (GroundClipmap.STRIPS_IDLE_S). They are not the
## record of what is baked (the windows are), so making them again needs no rebake; they copy the
## live material when made, and sync_inputs() brings an older copy up to it before a patch.

const BAKE_SHADER := preload("res://shaders/authored_ground_bake.gdshader")
const BAKE_LOOKED_SHADER := preload("res://shaders/authored_ground_bake_looked.gdshader")
## Loaded by path so scenes/terrain/ keeps zero painter/ script or preload edges (test_boot_graph).
const PAINTED_BAKE_SHADER_PATH := "res://painter/shaders/painter_ground_bake.gdshader"
## The edge of the warm-up's strip viewport, in pixels.
const WARM_PX := 64

## [kind][pass] -> SubViewport, empty while not made.
var viewports: Array = []
var materials: Array[ShaderMaterial] = []
var copies: Array[MeshInstance3D] = []
## Microseconds the last make() took on the CPU (materials, viewports, chunk copies).
var last_make_usec: int = 0
## Times make() ran.
var makes: int = 0


## True while the viewports exist.
func is_made() -> bool:
	return not viewports.is_empty()


## Makes the four viewports as children of `owner` from `terrain`'s chunks and the current state
## of `source_material` (or `terrain`'s own material when null), shaded by `bake_shader` (or the
## Classic bake shader when null); with `measure`, GPU timing is on for them.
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
		var look_present: Variant = source.get_shader_parameter("look_present")
		var looked: bool = look_present != null and int(look_present) != 0
		shader = BAKE_LOOKED_SHADER if looked else BAKE_SHADER
	for p in 2:
		var mat := source.duplicate() as ShaderMaterial
		mat.shader = shader
		mat.render_priority = 0
		mat.set_shader_parameter("bake_pass", p)
		materials.append(mat)
	var px := GroundClipmapPlan.TILE_PX
	var long_px := GroundClipmapPlan.TILE_PX * GroundClipmapPlan.PART_TILES
	for kind in 2:
		var size := Vector2i(long_px, px)
		if kind == GroundClipmapPlan.Kind.COLUMN:
			size = Vector2i(px, long_px)
		var pair: Array = []
		for p in 2:
			var vp := _viewport("ClipStrip%d%d" % [kind, p], size)
			# The chunks, or the displaced grid's tiles on a map with a session (the bake's copy of
			# the material holds the grid's uniforms, so its vertex() displaces them the same way).
			var nodes := GroundGrid.ground_nodes(terrain)
			for cell: Vector2i in nodes:
				var src: MeshInstance3D = nodes[cell]
				if src == null or src.mesh == null:
					continue
				var mi := MeshInstance3D.new()
				mi.mesh = src.mesh
				mi.material_override = materials[p]
				mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				vp.add_child(mi)
				mi.set_meta("cell", cell)
				copies.append(mi)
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


## Brings the copies up to the live ground: the uniforms of `source_material` (or `terrain`'s
## material when null: its textures are shared, but arrays and scalars were copied) and the chunks'
## current meshes (a rebuilt chunk is a new mesh).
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
	var nodes := GroundGrid.ground_nodes(terrain)
	for mi: MeshInstance3D in copies:
		var src: MeshInstance3D = nodes.get(mi.get_meta("cell"), null)
		if src != null and src.mesh != null and mi.mesh != src.mesh:
			mi.mesh = src.mesh


## Points both passes' cameras of `kind` at `rect` (map-frame meters, a part's PART_TILES tiles)
## from height `cam_y`, and with `draw` renders them once in this frame's draw.
func frame(kind: int, rect: Rect2, cam_y: float, draw: bool) -> void:
	var center := rect.get_center()
	for vp: SubViewport in viewports[kind]:
		var cam := vp.get_child(0) as Camera3D
		cam.size = rect.size.y
		cam.position = Vector3(center.x, cam_y, center.y)
		if draw:
			vp.render_target_update_mode = SubViewport.UPDATE_ONCE


## Pass `p` of the `kind` strip, as the windows' sprites read it.
func texture(kind: int, p: int) -> Texture2D:
	return (viewports[kind][p] as SubViewport).get_texture()


## Every viewport's update mode (measurement holds them drawing).
func set_update(mode: SubViewport.UpdateMode) -> void:
	for pair: Array in viewports:
		for vp: SubViewport in pair:
			vp.render_target_update_mode = mode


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
	var shaders: Array[Shader] = [BAKE_SHADER, BAKE_LOOKED_SHADER]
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


static func _viewport(vp_name: String, size: Vector2i) -> SubViewport:
	var vp := SubViewport.new()
	vp.name = vp_name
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
