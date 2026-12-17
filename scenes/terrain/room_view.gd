class_name RoomView
extends Node3D

## Draws a map's enclosed floor (docs/systems/rooms.md "The look"): the built walls along the
## plan's wall runs, the floors whose surface the ground does not draw, the room cut every painted
## ground reads, and the occluders that stop the light pools. RoomLook holds the model; this node
## follows the document and builds.
##
## Following. The view holds the map's document and rebuilds whenever `doc.rooms` is another
## RoomPlan than the one it built (every plan edit, its undo and redo, a peer's live edit and a load
## put a new plan in the document), and when the terrain session settles with the floor's rock
## rasters changed (a cave carved or filled back). Each rebuild re-derives the plan; a wall run's
## mesh is cached under RoomLook.cache_key, so an edit rebuilds only the runs it changed.
##
## Held. While the Rooms tool holds a drag (hold(true), from RoomEditor.begin_held) a rebuild
## reads the rock once and keeps it, and leaves the light's occluders as they were: the rock
## outline is the slow part of a rebuild (about 40 ms) and the rock cannot change under a drag.
## hold(false) rebuilds in full.
##
## The ink top is the Painted ground's own (room_ink.gdshaderinc), driven by the `room_cut` global
## this view sets; a map without a floor sets it off and draws exactly as without rooms.

const NODE_NAME := "RoomView"
const MASONRY_RECIPE := "res://procgen/recipes/room_wall_masonry.json"
const PLASTER_RECIPE := "res://procgen/recipes/room_wall_plaster.json"
const WALL_SHADER := "res://shaders/room_wall.gdshader"
const FLOOR_SHADER := "res://shaders/room_floor.gdshader"
## Each generator surface kind's own lit tone (sRGB) and pattern (room_wall.gdshader).
const WALL_KINDS := {
	"masonry": [Color(0.56, 0.52, 0.49), 1],
	"stone": [Color(0.60, 0.57, 0.53), 0],
	"plaster": [Color(0.80, 0.74, 0.62), 2],
	"wood": [Color(0.36, 0.25, 0.17), 3],
}
## A floor mesh stands this far over the floor's base, above the ground it covers.
const FLOOR_LIFT_M := 0.012
## The cache holds at most this many wall meshes; past it, it starts over.
const CACHE_MAX := 400

## The map document followed.
var doc: MapDocument = null
## The world height the cut is drawn at; INF: the floor's ceiling.
var cut_y := INF
## The surface the map's ground draws under the floor (its dominant biome's); a floor of this
## surface takes no mesh.
var ground_surface := ""
## The wall runs drawn (RoomPlan.derive()'s, broken where the rock was carved).
var runs: Array[Dictionary] = []
## The light's occluders of the current floor (RoomLook.wall_occluders and rock_outline).
var occluders: Array[PackedVector2Array] = []
## The last rebuild's milliseconds and counts: {"derive", "walls", "built", "floors", "occluders",
## "total"}.
var last_build: Dictionary = {}

var _plan: RoomPlan = null
var _held := false
## The rock read once while held, or null.
var _held_rock: RoomCarve = null
var _rock_sig := 0
var _recipes := {}
var _cache := {}
var _wall_mats := {}
var _floor_mats := {}
var _walls: Node3D = null
var _floors: MeshInstance3D = null


## A view following `document`.
static func create(document: MapDocument) -> RoomView:
	var view := RoomView.new()
	view.name = NODE_NAME
	view.doc = document
	return view


func _init() -> void:
	_walls = Node3D.new()
	_walls.name = "Walls"
	add_child(_walls)
	_floors = MeshInstance3D.new()
	_floors.name = "Floors"
	_floors.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_floors)


func _ready() -> void:
	var session := get_parent().get_node_or_null(NodePath(TerraSession.NODE_NAME)) as TerraSession
	if session != null:
		session.settled.connect(_on_settled)
	rebuild()


func _exit_tree() -> void:
	RenderingServer.global_shader_parameter_set(&"room_cut", Vector4.ZERO)


func _process(_delta: float) -> void:
	if doc != null and doc.rooms != _plan:
		rebuild()


## Starts or ends a held drag's rebuilds (see the header); ending one rebuilds in full.
func hold(on: bool) -> void:
	if on == _held:
		return
	_held = on
	_held_rock = null
	if not on:
		rebuild()


## True while a held drag's rebuilds run (hold).
func is_held() -> bool:
	return _held


## Lowers the cut to world height `y` (INF: the ceiling) and rebuilds the walls at it.
func set_cut(y: float) -> void:
	cut_y = y
	rebuild()


## The room cut this view publishes (RoomLook.cut_of; zero without a floor).
func cut() -> Vector4:
	var plan := _plan
	return RoomLook.cut_of(plan.floor_span(), cut_y) if plan != null else Vector4.ZERO


## Re-derives the document's plan and rebuilds what changed. Returns last_build.
func rebuild() -> Dictionary:
	var t0 := Time.get_ticks_usec()
	_plan = doc.rooms as RoomPlan if doc != null else null
	RenderingServer.global_shader_parameter_set(&"room_cut", cut())
	if _plan == null:
		runs = []
		_build_walls()
		_floors.mesh = null
		_set_occluders([])
		last_build = {"total": 0.0}
		return last_build
	var derived := _plan.derive()
	var rock := _held_rock if _held_rock != null else _rock()
	if _held:
		_held_rock = rock
	else:
		_rock_sig = _rock_signature()
	var t1 := Time.get_ticks_usec()
	var plan := _plan
	var top := plan.ceiling_m * RoomLook.CARVED_SHARE
	var carved := func(p: Vector2) -> bool: return rock != null and rock.height_at(p) < top
	runs = RoomLook.break_runs(derived["runs"], carved)
	var built := _build_walls()
	var t2 := Time.get_ticks_usec()
	_floors.mesh = _floor_mesh(derived["floors"])
	var t3 := Time.get_ticks_usec()
	var outs := RoomLook.wall_occluders(runs)
	if _held:
		outs = occluders
	elif rock != null:
		var holes: Array = derived["holes"]
		var standing := func(p: Vector2) -> float:
			for h: PackedVector2Array in holes:
				if Geometry2D.is_point_in_polygon(p, h):
					return 0.0
			return rock.height_at(p)
		outs.append_array(RoomLook.rock_outline(plan.board, standing, top))
	_set_occluders(outs)
	var t4 := Time.get_ticks_usec()
	last_build = {
		"derive": (t1 - t0) / 1000.0,
		"walls": (t2 - t1) / 1000.0,
		"built": built,
		"floors": (t3 - t2) / 1000.0,
		"occluders": (t4 - t3) / 1000.0,
		"total": (t4 - t0) / 1000.0,
	}
	return last_build


## The floor's rock as the terrain document holds it, or null when the floor has none.
func _rock() -> RoomCarve:
	if _plan.rock_ids.is_empty() or doc.terra == null:
		return null
	return RoomGround.rock_of(doc, _plan)


## A hash of the floor's rock rasters as the document holds them.
func _rock_signature() -> int:
	var terra := doc.terra as TerraDoc
	if terra == null or _plan == null:
		return 0
	var parts: Array = []
	for t: int in _plan.rock_ids:
		var p := terra.find(_plan.rock_ids[t])
		parts.append(hash(p.get("data", PackedFloat32Array())))
	return hash(parts)


func _on_settled() -> void:
	if _plan != null and not _held and _rock_signature() != _rock_sig:
		rebuild()


func _set_occluders(outs: Array[PackedVector2Array]) -> void:
	if outs == occluders:
		return
	occluders = outs
	LightPoolField.shared().occluders_changed()


## Builds the wall runs not already drawn at their height. Returns how many were evaluated.
func _build_walls() -> int:
	var keep := {}
	var built := 0
	for run in runs:
		var h := RoomLook.wall_height(float(run["height"]), _plan.base_y, cut().y)
		var key := RoomLook.cache_key(run, h)
		keep[key] = true
		if _walls.has_node(NodePath(key)):
			continue
		var mesh: ArrayMesh = _cache.get(key)
		if mesh == null:
			mesh = _wall_mesh(run, h)
			if _cache.size() >= CACHE_MAX:
				_cache.clear()
			_cache[key] = mesh
			built += 1
		var mi := MeshInstance3D.new()
		mi.name = key
		mi.mesh = mesh
		_walls.add_child(mi)
	for mi in _walls.get_children():
		if not keep.has(String(mi.name)):
			mi.name = "gone"
			mi.queue_free()
	return built


func _recipe(style: String) -> PlantGraphDocument:
	var path := PLASTER_RECIPE if style == "plaster" else MASONRY_RECIPE
	if not _recipes.has(path):
		_recipes[path] = ProcgenCrossing.load_recipe(path)
	return _recipes[path]


func _wall_mesh(run: Dictionary, height: float) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	var recipe := _recipe(String(run["wall"]))
	var pts: PackedVector2Array = run["points"]
	if recipe == null or pts.size() < 2:
		return mesh
	var line := PackedVector3Array()
	for p in pts:
		line.append(Vector3(p.x, _plan.base_y, p.y))
	var inputs := ProcgenStructureInputs.new()
	inputs.guide = ProcgenGuide.polyline(line, bool(run["closed"]))
	var openings: Array = []
	for o: Dictionary in run["openings"]:
		openings.append(
			{"at": o["at"], "width": o["width"], "height": minf(float(o["height"]), height)}
		)
	inputs.params = {"height": height, "openings": openings}
	var env := ProcgenEnvironment.new()
	env.ground_height = _plan.base_y
	inputs.env = env
	inputs.seed_value = int(run["key"]) & 0x7fffffff
	var evaluator := StructureProcgen.new_evaluator(recipe.registry)
	var plant: Variant = evaluator.evaluate_structure(recipe, inputs)
	if plant == null:
		push_warning("RoomView: a wall run failed: %s" % str(evaluator.errors))
		return mesh
	var geometry: PlantGeometry = plant["lods"][0]
	for surface in geometry.merged_by_kind():
		var arrays: Array = []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = surface.vertices
		arrays[Mesh.ARRAY_NORMAL] = surface.normals
		arrays[Mesh.ARRAY_TEX_UV] = surface.uvs
		arrays[Mesh.ARRAY_COLOR] = surface.colors
		arrays[Mesh.ARRAY_INDEX] = surface.indices
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.surface_set_material(mesh.get_surface_count() - 1, _wall_mat(surface.kind))
	return mesh


func _wall_mat(kind: String) -> ShaderMaterial:
	if not _wall_mats.has(kind):
		var spec: Array = WALL_KINDS.get(kind, WALL_KINDS["stone"])
		var m := ShaderMaterial.new()
		m.shader = load(WALL_SHADER)
		m.set_shader_parameter("tone", spec[0])
		m.set_shader_parameter("pattern", spec[1])
		_wall_mats[kind] = m
	var mat: ShaderMaterial = _wall_mats[kind]
	mat.set_shader_parameter("foot_y", _plan.base_y)
	return mat


## The floor material of library surface `surface` from its paint block, or null when it states
## none (the ground's own surfaces draw it, or nothing knows its look).
func _floor_mat(surface: String) -> ShaderMaterial:
	if not _floor_mats.has(surface):
		var paint := PaletteLibrary.surface_paint(surface)
		var tones: Array = paint.get("tones", [])
		var m: ShaderMaterial = null
		if not tones.is_empty():
			var t: Array = tones[0]
			m = ShaderMaterial.new()
			m.shader = load(FLOOR_SHADER)
			m.set_shader_parameter("tone", Color(t[0], t[1], t[2]).linear_to_srgb())
			var boards := String(paint.get("kind", "")) in ["planks", "boards"]
			m.set_shader_parameter("pattern", 1 if boards else 0)
			m.set_shader_parameter("plate_m", float(paint.get("scale_m", 0.9)))
		_floor_mats[surface] = m
	return _floor_mats[surface]


func _floor_mesh(floors: Array) -> ArrayMesh:
	var by_surface := {}
	var y := _plan.base_y + FLOOR_LIFT_M
	for f: Dictionary in floors:
		var surface := String(f["surface"])
		if surface == ground_surface or _floor_mat(surface) == null:
			continue
		var poly: PackedVector2Array = f["polygon"]
		var verts: PackedVector3Array = by_surface.get(surface, PackedVector3Array())
		for j in Geometry2D.triangulate_polygon(poly):
			verts.append(Vector3(poly[j].x, y, poly[j].y))
		by_surface[surface] = verts
	var mesh := ArrayMesh.new()
	for s: String in by_surface:
		var verts: PackedVector3Array = by_surface[s]
		var normals := PackedVector3Array()
		normals.resize(verts.size())
		normals.fill(Vector3.UP)
		var arrays: Array = []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = verts
		arrays[Mesh.ARRAY_NORMAL] = normals
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.surface_set_material(mesh.get_surface_count() - 1, _floor_mat(s))
	return mesh if mesh.get_surface_count() > 0 else null
