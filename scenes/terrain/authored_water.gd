class_name AuthoredWater
extends Node3D

## The authored water of a map (MapDocument.water_bodies) as nodes, at the map origin with
## an identity transform (the frame of the flow map and the mesh's UVs):
##
## - one merged surface mesh, WaterMeshBuilder.MESH_NAME (`AuthoredWater-water`), so
##   WaterGlbUtils.process_water_meshes() gives it the shared water material like a Blender
##   plane; the document's flow map (MapDocument.water_flow) rides as its surface material's
##   emission texture, where process_water_meshes() looks for one. No shadow, and exempt
##   from the bounds walks (Constants.BOUNDS_EXEMPT_META) like the ground skirt, so the
##   camera and reflection probe measure the ground, not a surface tucked under its banks;
## - per body a surface StaticBody3D on WaterSurface.LAYER (grid, measure, drag ruler and the
##   float rule find the surface there; the terrain layer still sees the bed) and a
##   WaterZone with the body's level and footprint (WaterZone.create_for_footprint), so
##   bodies at different levels detect tokens under their own surface;
## - the waterfalls: one MeshInstance3D, WaterFallMesh.MESH_NAME
##   (`AuthoredWater-falls`, a name that deliberately does not end in `-water`, so
##   process_water_meshes() leaves it alone), holding every fall's curtain, foam ring and
##   mist (WaterFallMesh, built with the surface by WaterMeshBuilder.build). No shadow, no
##   collision (tokens land on the face or in the pool as on a Tier face), bounds-exempt, its
##   custom_aabb grown for the packed mist quads. Its material is the one shared
##   fall_material() on shaders/waterfall.gdshader at FALLS_RENDER_PRIORITY:
##   strictly above the water material's and below GridOverlay.RENDER_PRIORITY, because at
##   an equal priority the water (alpha 1) paints over the curtain entirely.
##   WaterGlbUtils.apply_water_settings() forwards the palette and motion keys the falls
##   shader shares with the water's onto it, so the Water pane restyles falls live; the Water
##   tool warms it as it opens (warm_fall_material(), as the Bridge tool warms the crossing
##   materials) and the first-launch graphics warm-up draws a falls sample (warmup_samples()).
##
## `levels` and `wet` (per document sample) are what the grid's ground field raises to
## (GroundHeightField); `version` changes with every rebuild.
##
## Authoring edits (the carve, the water tool) call request_refresh(document): the mesh
## geometry and the flow bake (about 0.3 s on a 200 ft map) run on a worker thread from a
## snapshot of the document, and the result is swapped in on the main thread (the baked flow
## is written into the document, which ships it). A request while one runs is queued; only
## the newest queued one runs. Summary: docs/systems/water.md (Authored water at runtime).
##
## A section map with a session (a TerraSession beside this node, `derived`): the water to play
## on is the derive's WL (TerraWaterBodies, beside it), so apply() makes no per-body surface
## collision and no zone, in either look. While the painted field draws the derive's water
## (PainterWaterField's source, which sets `drawn` false) no surface or falls mesh is made either;
## Classic (`drawn` true) keeps both, so its look does not change. The levels, the flow map and the
## river exits are made in both.

signal refreshed

const NODE_NAME := "AuthoredWater"
## Loaded by path so scenes/terrain/ keeps zero painter/ script or preload edges (test_boot_graph).
const WATER_SHADER_PATH := "res://painter/shaders/painter_water.gdshader"
const FALLS_SHADER_PATH := "res://painter/shaders/painter_waterfall.gdshader"
## The falls material's render priority: above the shared water material (0) so the water
## never paints over the curtain, below the grid (GridOverlay.RENDER_PRIORITY) and the
## submerged-token marker (SubmergedMarker.RENDER_PRIORITY), which draw over it.
const FALLS_RENDER_PRIORITY := 1
## The warm-up maps' channel (warmup_document, warmup_falls_document): its half-width, how deep
## it is cut into the ground, and how far its water stands below the ground beside it.
const WARMUP_CHANNEL_HALF_M := 1.5
const WARMUP_CHANNEL_DEPTH_M := 1.0
const WARMUP_FREEBOARD_M := 0.2

static var _fall_material: ShaderMaterial = null
## _keep_carrier_shader()'s material.
static var _carrier_keeper: StandardMaterial3D = null

## Water level per document sample (WaterGeometry.DRY where no water), and 1 where wet.
var levels: PackedFloat32Array = PackedFloat32Array()
var wet: PackedByteArray = PackedByteArray()
## Changes with every apply(), so a cached composition of `levels` knows it is stale.
var version: int = 0
## Microseconds of the last refresh's worker parts and its main-thread swap.
var last_build_usec: int = 0
var last_bake_usec: int = 0
var last_swap_usec: int = 0
## The last swap's parts in microseconds: "free", "mesh", "bodies" (the surfaces' concave
## shapes), "zones", "materials" (process_water_meshes), "exits" (apply_river_exits).
var last_swap_parts: Dictionary = {}
## True on a section map with a session: no per-body collision or zone (see the header).
var derived: bool = false
## False while the painted field draws this map's water from the derive: no surface or falls mesh
## (set_drawn).
var drawn: bool = true

var _document: MapDocument = null
var _task: int = -1
var _work: Dictionary = {}
var _pending: MapDocument = null
var _pending_bake: bool = true


## The water of `doc` with the document's own flow map: the nodes now, from `built`
## (WaterMeshBuilder.build(doc), which a loader's worker ran: AuthoredLoadPrep, whose FLOW part
## also rebaked a missing or stale flow) or, when that is empty, from a build on the calling
## thread, which also rebakes a missing or stale flow there (WaterFlowBaker.ensure). `is_derived`:
## a section map with a session (see the header).
static func create(
	doc: MapDocument, built: Dictionary = {}, is_derived: bool = false
) -> AuthoredWater:
	var water := AuthoredWater.new()
	water.name = NODE_NAME
	water.derived = is_derived
	water._document = doc
	if built.is_empty():
		WaterFlowBaker.ensure(doc)
	var geometry := built if not built.is_empty() else WaterMeshBuilder.build(doc)
	water.apply(geometry, doc.water_flow, doc.water_flow_size)
	return water


## The graphics warm-up's water map: 20 x 20 cells, flat, with a straight channel carved
## WARMUP_CHANNEL_DEPTH_M deep along X (|x| <= 10 m, |z| <= WARMUP_CHANNEL_HALF_M) and a
## waist-deep river in it.
static func warmup_document() -> MapDocument:
	var doc := MapDocument.create_flat(Vector2i(20, 20), "", "", 0)
	var heights := doc.heights.duplicate()
	for z in doc.samples_z():
		for x in doc.samples_x():
			var p := doc.sample_to_world(Vector2(x, z))
			if absf(p.x) <= 10.0 and absf(p.y) <= WARMUP_CHANNEL_HALF_M:
				heights[doc.sample_index(x, z)] = -WARMUP_CHANNEL_DEPTH_M
	doc.heights = heights
	var line := PackedVector2Array([Vector2(-10, 0), Vector2(0, 0), Vector2(10, 0)])
	var widths := PackedFloat32Array([1.5, 1.5, 1.5])
	var level := -WARMUP_FREEBOARD_M
	doc.water_bodies.append(WaterBody.river(1, line, widths, WaterBody.Depth.WAIST, level))
	return doc


## The graphics warm-up's falls map: 20 x 20 cells, the ground one tier high over the far half
## (z < 0) and one tier low over the near half, so the face between the two sample rows at the
## brink stands far steeper than WaterFalls.FALL_FACE_SLOPE, with a channel cut along Z
## (|x| <= WARMUP_CHANNEL_HALF_M) and two waist reaches in it joined at the brink, each at its
## ground's channel level: one fall, so WaterMeshBuilder.build() makes a curtain, a ring and mist
## with the real vertex layout. Built by hand: the warm-up needs only a fall's mesh, not a whole
## river's course.
static func warmup_falls_document() -> MapDocument:
	var doc := MapDocument.create_flat(Vector2i(20, 20), "", "", 0)
	var high := doc.tier_height_m
	var heights := doc.heights.duplicate()
	var brink_z := 0.0
	for z in doc.samples_z():
		for x in doc.samples_x():
			var p := doc.sample_to_world(Vector2(x, z))
			var ground := high if p.y < 0.0 else -high
			if p.y < 0.0:
				brink_z = p.y
			if absf(p.x) <= WARMUP_CHANNEL_HALF_M:
				ground -= WARMUP_CHANNEL_DEPTH_M
			heights[doc.sample_index(x, z)] = ground
	doc.heights = heights
	var lip := Vector2(0, brink_z)
	var widths := PackedFloat32Array([1.0, 1.0])
	var upper := PackedVector2Array([Vector2(0, -10), lip])
	var lower := PackedVector2Array([lip, Vector2(0, 10)])
	var bodies: Array[WaterBody] = [
		WaterBody.river(1, upper, widths, WaterBody.Depth.WAIST, high - WARMUP_FREEBOARD_M),
		WaterBody.river(2, lower, widths, WaterBody.Depth.WAIST, -high - WARMUP_FREEBOARD_M),
	]
	doc.water_bodies = bodies
	return doc


## GraphicsWarmup samples: the merged water surface of warmup_document() and the falls of
## warmup_falls_document(), built by WaterMeshBuilder as a real map's are, each on a bare
## ShaderMaterial of its shader.
static func warmup_samples() -> Array[Dictionary]:
	var water_shader := load(WATER_SHADER_PATH) as Shader
	var falls_shader := load(FALLS_SHADER_PATH) as Shader
	var samples: Array[Dictionary] = [
		{
			"name": "water",
			"primitive": Mesh.PRIMITIVE_TRIANGLES,
			"arrays": WaterMeshBuilder.build(warmup_document())["arrays"],
			"material": GraphicsWarmup.material_for(water_shader),
			"multimesh": false,
			"flags": WaterFallFrames.FORMAT,
		},
		{
			"name": "falls",
			"primitive": Mesh.PRIMITIVE_TRIANGLES,
			"arrays": WaterMeshBuilder.build(warmup_falls_document())["falls"],
			"material": GraphicsWarmup.material_for(falls_shader),
			"multimesh": false,
			"flags": WaterFallFrames.FORMAT,
		},
	]
	return samples


func _ready() -> void:
	set_process(_task >= 0)


func _exit_tree() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
	_pending = null


## True when the map has any water surface.
func has_water() -> bool:
	return get_node_or_null(NodePath(WaterMeshBuilder.MESH_NAME)) != null


## The merged surface mesh, or null with no water.
func get_mesh_instance() -> MeshInstance3D:
	return get_node_or_null(NodePath(WaterMeshBuilder.MESH_NAME)) as MeshInstance3D


## The waterfalls mesh (curtains, foam rings, mist), or null with no fall.
func get_falls_instance() -> MeshInstance3D:
	return get_node_or_null(NodePath(WaterFallMesh.MESH_NAME)) as MeshInstance3D


## Replaces every child with the water `built` (WaterMeshBuilder.build()) and flow map
## `flow` (RG8, `flow_size` texels; empty for none). Tokens a replaced zone held are released
## quietly; the new zone picks them up again.
func apply(built: Dictionary, flow: PackedByteArray, flow_size: Vector2i) -> void:
	var t := Time.get_ticks_usec()
	for child in get_children():
		if child is WaterZone:
			(child as WaterZone).release_bodies()
		remove_child(child)
		child.free()
	levels = built.get("levels", PackedFloat32Array())
	wet = built.get("wet", PackedByteArray())
	version += 1
	last_swap_parts["free"] = Time.get_ticks_usec() - t
	t = Time.get_ticks_usec()
	var arrays: Array = built.get("arrays", [])
	if drawn and not arrays.is_empty():
		add_child(_surface_mesh(arrays, flow, flow_size))
	var falls: Array = built.get("falls", [])
	if drawn and not falls.is_empty():
		add_child(_falls_mesh(falls, built.get("falls_aabb", AABB())))
	last_swap_parts["mesh"] = Time.get_ticks_usec() - t
	var bodies_usec := 0
	var zones_usec := 0
	for body: Dictionary in built.get("bodies", []) if not derived else []:
		t = Time.get_ticks_usec()
		add_child(WaterSurface.make_body("Surface_%d" % body.id, body.faces, body.floats))
		bodies_usec += Time.get_ticks_usec() - t
		t = Time.get_ticks_usec()
		var zone := WaterZone.create_for_footprint("Zone_%d" % body.id, body.level, body.tiles)
		if zone != null:
			add_child(zone)
		zones_usec += Time.get_ticks_usec() - t
	last_swap_parts["bodies"] = bodies_usec
	last_swap_parts["zones"] = zones_usec


static func _surface_mesh(
	arrays: Array, flow: PackedByteArray, flow_size: Vector2i
) -> MeshInstance3D:
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, WaterFallFrames.FORMAT)
	# Only a carrier: process_water_meshes() lifts the emission texture onto the shared water
	# material and overrides this one.
	var material := StandardMaterial3D.new()
	if flow_size.x > 0 and flow_size.y > 0 and flow.size() == flow_size.x * flow_size.y * 2:
		material.emission_texture = ImageTexture.create_from_image(
			WaterFlowBaker.to_image(flow, flow_size)
		)
		_keep_carrier_shader(material.emission_texture)
	mesh.surface_set_material(0, material)
	var instance := MeshInstance3D.new()
	instance.name = WaterMeshBuilder.MESH_NAME
	instance.mesh = mesh
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	instance.set_meta(Constants.BOUNDS_EXEMPT_META, true)
	instance.set_meta(WaterGlbUtils.AUTHORED_META, true)
	return instance


## Keeps one carrier material with a flow texture alive for the session, its shader built. A
## BaseMaterial3D's generated shader is shared by every material with its feature set and
## freed with the last of them, so without a keeper each refresh frees the old carrier with its
## shader and the new carrier builds it again in surface_set_material: 14 ms of the swap's
## main-thread frame on a new map, every refresh (an erase's frame costs 29-30 ms; a level
## loaded from disk has a carrier kept alive by its load and pays 0.3 ms).
static func _keep_carrier_shader(texture: Texture2D) -> void:
	if _carrier_keeper != null:
		return
	_carrier_keeper = StandardMaterial3D.new()
	_carrier_keeper.emission_texture = texture
	_carrier_keeper.get_rid()


## Builds the flow carrier's shader now (_keep_carrier_shader with a one-texel texture), so
## the first refresh with a river pays no shader build either (the Water tool calls it as it
## opens, with warm_fall_material()). Idempotent.
static func warm_flow_carrier() -> void:
	if _carrier_keeper == null:
		var texel := Image.create(1, 1, false, Image.FORMAT_RG8)
		_keep_carrier_shader(ImageTexture.create_from_image(texel))


## The waterfalls node (see the header): `arrays` from WaterFallMesh.from_frames with its bounds
## `aabb` (grown for the packed mist) as the mesh's custom AABB.
static func _falls_mesh(arrays: Array, aabb: AABB) -> MeshInstance3D:
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, WaterFallFrames.FORMAT)
	if aabb.has_volume() or aabb.has_surface():
		mesh.custom_aabb = aabb
	mesh.surface_set_material(0, fall_material())
	var instance := MeshInstance3D.new()
	instance.name = WaterFallMesh.MESH_NAME
	instance.mesh = mesh
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	instance.set_meta(Constants.BOUNDS_EXEMPT_META, true)
	return instance


## The one falls material every falls mesh shares (see the header), made on first use.
static func fall_material() -> ShaderMaterial:
	if _fall_material == null:
		_fall_material = ShaderMaterial.new()
		_fall_material.shader = load(FALLS_SHADER_PATH) as Shader
		_fall_material.render_priority = FALLS_RENDER_PRIORITY
	return _fall_material


## Makes the falls material now, its shader built, so the first fall drawn costs its
## geometry alone (the Water tool calls it as it opens, as the Bridge tool warms the crossing
## materials). Idempotent: the same material every time.
static func warm_fall_material() -> ShaderMaterial:
	var material := fall_material()
	material.get_rid()
	return material


## The refresh entry for authoring tools after an edit to the document's water or to the
## ground under it (the carve, the water tool): the AuthoredWater under map root `root`
## (AuthoringEditor.map_root; created there if missing) rebuilds from `doc`
## (request_refresh()). Returns the node.
static func refresh_map(root: Node3D, doc: MapDocument, bake: bool = true) -> AuthoredWater:
	var water := root.get_node_or_null(NODE_NAME) as AuthoredWater
	if water == null:
		water = AuthoredWater.new()
		water.name = NODE_NAME
		water.derived = root.has_node(^"TerraSession")
		root.add_child(water)
	water.request_refresh(doc, bake)
	return water


## Whether the surface and falls meshes are made (see the header): false frees them now, true
## rebuilds them from the document on a worker (request_refresh, no bake). PainterWaterField sets it
## false while it draws the derive's water and true again as it lets the map go.
func set_drawn(on: bool) -> void:
	if on == drawn:
		return
	drawn = on
	if not on:
		for mesh in [get_mesh_instance(), get_falls_instance()]:
			if mesh != null:
				remove_child(mesh)
				mesh.free()
	elif _document != null and is_inside_tree():
		request_refresh(_document, not WaterFlowBaker.is_fresh(_document))


## Rebuilds the water from `doc` (see the header): geometry and, with `bake`, the flow map on
## a worker thread; the swap follows on a later frame (refreshed). Needs to be in the tree.
func request_refresh(doc: MapDocument, bake: bool = true) -> void:
	_document = doc
	var snapshot := WaterMeshBuilder.snapshot(doc)
	if _task >= 0:
		_pending_bake = bake if _pending == null else (_pending_bake or bake)
		_pending = snapshot
		return
	_start(snapshot, bake)


## True while a refresh is running or queued.
func is_refreshing() -> bool:
	return _task >= 0 or _pending != null


## Waits for every running and queued refresh and swaps each in (tests, the harness).
func finish_refresh() -> void:
	while _task >= 0:
		_finish_task()


func _process(_delta: float) -> void:
	if _task < 0:
		set_process(false)
		return
	if WorkerThreadPool.is_task_completed(_task):
		_finish_task()


func _start(snapshot: MapDocument, bake: bool) -> void:
	var work := {}
	_work = work
	# The exits the skirt has now: the worker reuses every piece of them an edit left alone
	# (RiverExitMesh.build's cache). Read-only on the worker; the swap replaces, never edits it.
	var terrain := _terrain()
	var previous := terrain.river_exits() if terrain != null else {}
	var build_mesh := drawn or not derived
	var do_bake := bake and drawn
	_task = WorkerThreadPool.add_task(
		func() -> void: refresh_work(snapshot, do_bake, work, previous, build_mesh),
		false,
		"AuthoredWater refresh"
	)
	set_process(true)


func _terrain() -> AuthoredTerrain:
	var parent := get_parent()
	return parent.get_node_or_null(^"AuthoredTerrain") as AuthoredTerrain if parent else null


## Worker half of a refresh: WaterMeshBuilder.build() (skipped when `build_mesh` is false on a
## Painted TerraSession map, computing only `levels`/`wet` for GroundHeightField), the ground skirt
## with the rivers and ponds that leave the map (RiverExitMesh.skirt_parts, reusing the pieces of
## `previous`, the skirt's exits before the edit) and, with `bake`, the flow map (none when
## there is no river). Touches no Node; results go into `out`.
static func refresh_work(
	snapshot: MapDocument,
	bake: bool,
	out: Dictionary,
	previous: Dictionary = {},
	build_mesh: bool = true
) -> void:
	var started := Time.get_ticks_usec()
	if build_mesh:
		out["built"] = WaterMeshBuilder.build(snapshot)
	else:
		var lv := WaterGeometry.levels(snapshot)
		out["built"] = {
			"arrays": [],
			"levels": lv,
			"wet": WaterGeometry.wet_mask(snapshot, lv),
			"bodies": [],
			"falls": [],
			"falls_aabb": AABB(),
		}
	out["exits"] = (
		RiverExitMesh.skirt_parts(
			snapshot,
			AuthoredTerrain.skirt_width_m(),
			AuthoredTerrain.SKIRT_FADE_M,
			AuthoredTerrain.SKIRT_WOBBLE,
			previous
		)
		if not previous.is_empty() or RiverExitMesh.has_exits(snapshot)
		else {}
	)
	out["build_usec"] = Time.get_ticks_usec() - started
	out["bake"] = bake
	if not bake:
		return
	started = Time.get_ticks_usec()
	out["flow"] = WaterFlowBaker.baked(snapshot)
	out["bake_usec"] = Time.get_ticks_usec() - started


func _finish_task() -> void:
	WorkerThreadPool.wait_for_task_completion(_task)
	_task = -1
	var work := _work
	_work = {}
	var started := Time.get_ticks_usec()
	last_build_usec = work.get("build_usec", 0)
	if work.get("bake", false):
		last_bake_usec = work.get("bake_usec", 0)
		if _document != null:
			WaterFlowBaker.store(_document, work["flow"])
	else:
		last_bake_usec = 0
		if _document != null and not drawn and not WaterFlowBaker.has_river(_document):
			_document.water_flow = PackedByteArray()
			_document.water_flow_size = Vector2i.ZERO
			_document.water_flow_stamp = ""
	var flow := _document.water_flow if _document != null else PackedByteArray()
	var flow_size := _document.water_flow_size if _document != null else Vector2i.ZERO
	apply(work["built"], flow, flow_size)
	var t := Time.get_ticks_usec()
	var parent := get_parent()
	if drawn:
		# Not while the painted field draws: no mesh of this node's to give the material to.
		WaterGlbUtils.process_water_meshes(parent if parent != null else self)
	last_swap_parts["materials"] = Time.get_ticks_usec() - t
	t = Time.get_ticks_usec()
	# The ground skirt follows the rivers that leave the map.
	var terrain := _terrain()
	if terrain != null:
		terrain.apply_river_exits(work.get("exits", {}))
	last_swap_parts["exits"] = Time.get_ticks_usec() - t
	last_swap_usec = Time.get_ticks_usec() - started
	refreshed.emit()
	if _pending != null:
		var snapshot := _pending
		var bake := _pending_bake
		_pending = null
		_pending_bake = false
		_start(snapshot, bake)
