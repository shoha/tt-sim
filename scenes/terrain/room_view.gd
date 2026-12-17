class_name RoomView
extends Node3D

## Draws a map's enclosed floor (docs/systems/rooms.md "The look"): the built walls along the
## plan's wall runs, the room cut every painted ground reads, and the occluders that stop the light
## pools. RoomLook holds the model; this node follows the document and builds. The floors are the
## Painted ground's own (RoomGround's floor paint coats), so this view draws none.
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
## this view sets at the stub (RoomLook.STUB_M over the floor's base); a map without a floor sets
## it off and draws exactly as without rooms.
##
## The cutaway. Every frame the view reads the camera's forward vector; when it has moved, it asks
## RoomCutaway which sides of each wall run stand whole and which are cut to the stub. A side that
## changes eases over EASE_S: its piece draws the whole mesh sunk into the floor by the share of
## the drop still to go (the wall shader's `sink`), and when the ease ends the piece is redrawn
## with its settled mesh (whole, or the generator's stub). Both meshes are cached, so a turn builds
## a piece's meshes once. The light's occluders are the runs' own, whatever the view.

const NODE_NAME := "RoomView"
const MASONRY_RECIPE := "res://procgen/recipes/room_wall_masonry.json"
const PLASTER_RECIPE := "res://procgen/recipes/room_wall_plaster.json"
const WALL_SHADER := "res://shaders/room_wall.gdshader"
## Each generator surface kind's own lit tone (sRGB) and pattern (room_wall.gdshader).
const WALL_KINDS := {
	"masonry": [Color(0.56, 0.52, 0.49), 1],
	"stone": [Color(0.60, 0.57, 0.53), 0],
	"plaster": [Color(0.80, 0.74, 0.62), 2],
	"wood": [Color(0.36, 0.25, 0.17), 3],
}
## The cache holds at most this many wall meshes; past it, it starts over.
const CACHE_MAX := 400
## Seconds a side takes to rise to whole or sink to the stub.
const EASE_S := 0.3
## The most one frame advances the moves' clock (seconds).
const MAX_STEP_S := 1.0 / 30.0
## How far the view (RoomCutaway.view_of) must move before the sides are asked again.
const VIEW_STEP := 0.01

## The map document followed.
var doc: MapDocument = null
## The wall runs drawn (RoomPlan.derive()'s, broken where the rock was carved).
var runs: Array[Dictionary] = []
## The light's occluders of the current floor (RoomLook.wall_occluders and rock_outline).
var occluders: Array[PackedVector2Array] = []
## The last rebuild's milliseconds and counts: {"derive", "walls", "built", "occluders", "total"}.
var last_build: Dictionary = {}

var _plan: RoomPlan = null
var _held := false
## The rock read once while held, or null.
var _held_rock: RoomCarve = null
var _rock_sig := 0
var _recipes := {}
var _cache := {}
var _wall_mats := {}
var _walls: Node3D = null
## The stub's height over the floor's base (RoomLook.STUB_M).
var _stub := RoomLook.STUB_M
## The view the sides stand for (RoomCutaway.view_of); INF until the first read.
var _view := Vector3(INF, 0.0, 0.0)
var _cutaway: RoomCutaway = null
## Per run of `runs`: {"target": PackedByteArray (1 whole), "from": PackedFloat32Array (the share
## standing when its move began), "t0": PackedFloat32Array (the move's start in seconds; -1
## settled)}.
var _sides: Array[Dictionary] = []
## The pieces on their way: [MeshInstance3D, run index, a side of the piece, the drop in meters].
var _moving: Array = []
var _clock := 0.0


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


func _ready() -> void:
	var session := get_parent().get_node_or_null(NodePath(TerraSession.NODE_NAME)) as TerraSession
	if session != null:
		session.settled.connect(_on_settled)
	rebuild()


func _exit_tree() -> void:
	RenderingServer.global_shader_parameter_set(&"room_cut", Vector4.ZERO)


func _process(delta: float) -> void:
	# A frame counts at most MAX_STEP_S, so the hitch of a first mesh build skips no move.
	_clock += minf(delta, MAX_STEP_S)
	if doc != null and doc.rooms != _plan:
		rebuild()
	if _plan == null:
		return
	var v := _camera_view()
	if v.distance_to(_view) > VIEW_STEP:
		look_from(v)
	if not _moving.is_empty():
		_advance()


## Stands each side whole or as a stub for view `v` (RoomCutaway.view_of): a side that changes
## starts its eased move. Returns how many sides changed.
func look_from(v: Vector3) -> int:
	_view = v
	if _plan == null or _cutaway == null:
		return 0
	var now := _now()
	var changed := 0
	for ri in runs.size():
		var st := _sides[ri]
		var want := _cutaway.whole_sides(runs[ri], v, _whole_h(runs[ri]))
		var target: PackedByteArray = st["target"]
		var from: PackedFloat32Array = st["from"]
		var t0: PackedFloat32Array = st["t0"]
		for k in want.size():
			if want[k] == target[k]:
				continue
			from[k] = _share(st, k, now)
			t0[k] = now
			target[k] = want[k]
			changed += 1
	if changed > 0:
		_build_walls()
	return changed


## Per run of `runs`, its sides as they stand: 1 whole, 0 the stub, between on the way.
func standing() -> Array[PackedFloat32Array]:
	var now := _now()
	var out: Array[PackedFloat32Array] = []
	for st in _sides:
		var row := PackedFloat32Array()
		for k in (st["target"] as PackedByteArray).size():
			row.append(_share(st, k, now))
		out.append(row)
	return out


## The share of side `k` of run state `st` standing at `now` (1 whole, 0 the stub).
static func _share(st: Dictionary, k: int, now: float) -> float:
	var target := float((st["target"] as PackedByteArray)[k])
	var t0: float = (st["t0"] as PackedFloat32Array)[k]
	if t0 < 0.0:
		return target
	var f := smoothstep(0.0, 1.0, clampf((now - t0) / EASE_S, 0.0, 1.0))
	return lerpf((st["from"] as PackedFloat32Array)[k], target, f)


## The draw label of side `k`: 0 the stub, 1 whole, above 1 one move (sides that began together
## from the same share toward the same end share it).
static func _label(st: Dictionary, k: int) -> int:
	var t0: float = (st["t0"] as PackedFloat32Array)[k]
	var target := int((st["target"] as PackedByteArray)[k])
	if t0 < 0.0:
		return target
	return 2 + (hash([t0, (st["from"] as PackedFloat32Array)[k], target]) & 0x3fffffff)


## One frame of the moves: each moving piece's sink, and the pieces whose move ended redrawn.
func _advance() -> void:
	var now := _now()
	var ended := false
	for m: Array in _moving:
		var st := _sides[int(m[1])]
		var k := int(m[2])
		var mi := m[0] as MeshInstance3D
		if now - (st["t0"] as PackedFloat32Array)[k] >= EASE_S:
			ended = true
			continue
		if is_instance_valid(mi):
			mi.set_instance_shader_parameter(&"sink", (1.0 - _share(st, k, now)) * float(m[3]))
	if not ended:
		return
	for st in _sides:
		var t0: PackedFloat32Array = st["t0"]
		for k in t0.size():
			if t0[k] >= 0.0 and now - t0[k] >= EASE_S:
				t0[k] = -1.0
	_build_walls()


## The view's own clock (seconds of process time): a move runs in frames' time, so a paused or
## slowed game moves the walls with it.
func _now() -> float:
	return _clock


## The view of the viewport's camera (RoomCutaway.view_of); straight down without one.
func _camera_view() -> Vector3:
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	if cam == null:
		return Vector3.ZERO
	return RoomCutaway.view_of(-cam.global_basis.z)


## The height run `run` stands at whole, and as a stub (meters).
func _whole_h(run: Dictionary) -> float:
	return RoomLook.wall_height(float(run["height"]), _plan.base_y, _plan.floor_span().y)


func _stub_h(run: Dictionary) -> float:
	return RoomLook.wall_height(float(run["height"]), _plan.base_y, _plan.base_y + _stub)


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


## The room cut this view publishes (RoomLook.cut_of at the stub; zero without a floor).
func cut() -> Vector4:
	var plan := _plan
	return RoomLook.cut_of(plan.floor_span(), _stub) if plan != null else Vector4.ZERO


## Re-derives the document's plan and rebuilds what changed. Returns last_build.
func rebuild() -> Dictionary:
	var t0 := Time.get_ticks_usec()
	_plan = doc.rooms as RoomPlan if doc != null else null
	RenderingServer.global_shader_parameter_set(&"room_cut", cut())
	if _plan == null:
		runs = []
		_sides = []
		_cutaway = null
		_build_walls()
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
	_settle_sides(derived["holes"])
	var built := _build_walls()
	var t2 := Time.get_ticks_usec()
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
		"occluders": (t4 - t2) / 1000.0,
		"total": (t4 - t0) / 1000.0,
	}
	return last_build


## Every side of `runs` stood at once for the camera's view over the floor outlines `holes`.
func _settle_sides(holes: Array) -> void:
	_cutaway = RoomCutaway.new(holes)
	_view = _camera_view()
	_sides = []
	for run in runs:
		var target := _cutaway.whole_sides(run, _view, _whole_h(run))
		var from := PackedFloat32Array()
		var t0 := PackedFloat32Array()
		from.resize(target.size())
		t0.resize(target.size())
		t0.fill(-1.0)
		_sides.append({"target": target, "from": from, "t0": t0})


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


## Draws each run as its pieces of sides in one state (RoomCutaway.pieces): a settled piece at its
## height, a moving one whole and sunk by the share of its drop still to go. Builds the meshes not
## cached yet. Returns how many were evaluated.
func _build_walls() -> int:
	var keep := {}
	var built := 0
	var now := _now()
	_moving = []
	for ri in runs.size():
		var run := runs[ri]
		var st := _sides[ri]
		var whole_h := _whole_h(run)
		var drop := whole_h - _stub_h(run)
		var labels := PackedInt32Array()
		var side_of := {}
		for k in (st["target"] as PackedByteArray).size():
			labels.append(_label(st, k))
			side_of[labels[k]] = k
		for piece: Dictionary in RoomCutaway.pieces(run, labels):
			var label := int(piece["label"])
			var h := whole_h - drop if label == 0 else whole_h
			var key := RoomLook.cache_key(piece["run"], h)
			keep[key] = true
			var mi := _walls.get_node_or_null(NodePath(key)) as MeshInstance3D
			if mi == null:
				var mesh: ArrayMesh = _cache.get(key)
				if mesh == null:
					mesh = _wall_mesh(piece["run"], h)
					if _cache.size() >= CACHE_MAX:
						_cache.clear()
					_cache[key] = mesh
					built += 1
				mi = MeshInstance3D.new()
				mi.name = key
				mi.mesh = mesh
				_walls.add_child(mi)
			var sink := 0.0
			if label > 1:
				var k := int(side_of[label])
				sink = (1.0 - _share(st, k, now)) * drop
				_moving.append([mi, ri, k, drop])
			mi.set_instance_shader_parameter(&"sink", sink)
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
