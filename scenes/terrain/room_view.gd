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
## The cutaway (docs/systems/rooms.md "The cutaway"). Each run is drawn from two meshes built once,
## whole and the stub, and a ghost: the whole mesh again in room_wall_ghost.gdshader. Which side of
## a run stands whole is a per-fragment question the wall shaders ask of one small texture of every
## run's sides (room_wall.gdshaderinc), so the meshes never change with the view: every frame the
## view reads the camera's forward vector, and when it has moved asks RoomCutaway which sides stand
## whole and writes the answer into that texture. A side that changes fades over `fade_s` in place:
## the part above the stub goes between solid and the ghost, the stub never moves. A whole side
## keeps its corner and ends in a closed, shaded end a little way along the cut side. The ghost is
## drawn only: it casts no shadow, has no collision, and nothing reads it, so picking (LightFloor
## asks RoomCutaway) and the light's occluders (the runs' own, whatever the view) never see it.

const NODE_NAME := "RoomView"
const MASONRY_RECIPE := "res://procgen/recipes/room_wall_masonry.json"
const PLASTER_RECIPE := "res://procgen/recipes/room_wall_plaster.json"
const WALL_SHADER := "res://shaders/room_wall.gdshader"
const GHOST_SHADER := "res://shaders/room_wall_ghost.gdshader"
const GHOST_DEPTH_SHADER := "res://shaders/room_wall_ghost_depth.gdshader"
## The ghosts' sorting offset: drawn after the scene's other see-through things (flames, marks,
## rings), which the ghost's depth pass would hide behind it otherwise.
const GHOST_SORT := 100.0
## Each generator surface kind's own lit tone (sRGB) and pattern (room_wall.gdshader).
const WALL_KINDS := {
	"masonry": [Color(0.56, 0.52, 0.49), 1],
	"stone": [Color(0.60, 0.57, 0.53), 0],
	"plaster": [Color(0.80, 0.74, 0.62), 2],
	"wood": [Color(0.36, 0.25, 0.17), 3],
}
## The ghost's strengths (room_wall_ghost.gdshader's ghost_look: fill opacity, top opacity, top's
## darkening toward the ink, and the height over the floor a dissolving ghost fades out by, 0 for a
## ghost drawn whole), indexed by `ghost_strength`: A faint, B, C the top only, D one flat tone that
## dissolves upward from the stub.
const GHOST_LOOKS: Array[Vector4] = [
	Vector4(0.10, 0.30, 0.45, 0.0),
	Vector4(0.22, 0.45, 0.4, 0.0),
	Vector4(0.03, 0.55, 0.25, 0.0),
	Vector4(0.12, 0.0, 0.0, 2.0),
]
## The cache holds at most this many wall meshes; past it, it starts over.
const CACHE_MAX := 400
## The most one frame advances the fades' clock (seconds).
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
## Which of GHOST_LOOKS the ghost draws with. A temporary choice for the owner's pick.
var ghost_strength := 3
## Seconds a side takes to fade between whole and cut. A temporary choice for the owner's pick.
var fade_s := 0.2

var _plan: RoomPlan = null
var _held := false
## The rock read once while held, or null.
var _held_rock: RoomCarve = null
var _rock_sig := 0
var _recipes := {}
var _cache := {}
var _wall_mats := {}
var _ghost_mats := {}
var _walls: Node3D = null
var _ghosts: Node3D = null
## Every run's sides for the wall shaders (room_wall.gdshaderinc's room_sides).
var _sides_img: Image = null
var _sides_tex: ImageTexture = null
## The stub's height over the floor's base (RoomLook.STUB_M).
var _stub := RoomLook.STUB_M
## The view the sides stand for (RoomCutaway.view_of); INF until the first read.
var _view := Vector3(INF, 0.0, 0.0)
var _cutaway: RoomCutaway = null
## Per run of `runs`: {"target": PackedByteArray (1 whole), "from": PackedFloat32Array (the share
## standing when its fade began), "t0": PackedFloat32Array (the fade's start in seconds; -1
## settled)}.
var _sides: Array[Dictionary] = []
var _fading := false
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
	_ghosts = Node3D.new()
	_ghosts.name = "Ghosts"
	add_child(_ghosts)


func _ready() -> void:
	var session := get_parent().get_node_or_null(NodePath(TerraSession.NODE_NAME)) as TerraSession
	if session != null:
		session.settled.connect(_on_settled)
	rebuild()


func _exit_tree() -> void:
	RenderingServer.global_shader_parameter_set(&"room_cut", Vector4.ZERO)


func _process(delta: float) -> void:
	# A frame counts at most MAX_STEP_S, so the hitch of a first mesh build skips no fade.
	_clock += minf(delta, MAX_STEP_S)
	if doc != null and doc.rooms != _plan:
		rebuild()
	if _plan == null:
		return
	var v := _camera_view()
	if v.distance_to(_view) > VIEW_STEP:
		look_from(v)
	if _fading:
		_advance()


## Stands each side whole or cut for view `v` (RoomCutaway.view_of): a side that changes starts
## its fade. Returns how many sides changed.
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
		_fading = true
		_write_states()
	return changed


## Per run of `runs`, its sides as they stand: 1 whole, 0 cut (the ghost), between on a fade.
func standing() -> Array[PackedFloat32Array]:
	var now := _now()
	var out: Array[PackedFloat32Array] = []
	for st in _sides:
		var row := PackedFloat32Array()
		for k in (st["target"] as PackedByteArray).size():
			row.append(_share(st, k, now))
		out.append(row)
	return out


## The share of side `k` of run state `st` standing at `now` (1 whole, 0 cut).
func _share(st: Dictionary, k: int, now: float) -> float:
	var target := float((st["target"] as PackedByteArray)[k])
	var t0: float = (st["t0"] as PackedFloat32Array)[k]
	if t0 < 0.0:
		return target
	var f := smoothstep(0.0, 1.0, clampf((now - t0) / fade_s, 0.0, 1.0))
	return lerpf((st["from"] as PackedFloat32Array)[k], target, f)


## True while a side is on its fade.
func is_fading() -> bool:
	return _fading


## One frame of the fades: the sides' shares written, and the fades that ended settled.
func _advance() -> void:
	var now := _now()
	var any := false
	for st in _sides:
		var t0: PackedFloat32Array = st["t0"]
		for k in t0.size():
			if t0[k] < 0.0:
				continue
			if now - t0[k] >= fade_s:
				t0[k] = -1.0
			else:
				any = true
	_fading = any
	_write_states()


## The view's own clock (seconds of process time): a fade runs in frames' time, so a paused or
## slowed game fades the walls with it.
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
	_fading = false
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


## Draws each run as its whole mesh, its stub mesh and its ghost (see the header), and writes the
## sides' texture. Builds the meshes not cached yet. Returns how many were evaluated.
func _build_walls() -> int:
	var keep := {}
	var built := 0
	_write_sides()
	for ri in runs.size():
		var run := runs[ri]
		var whole_h := _whole_h(run)
		var stub_h := _stub_h(run)
		var count := (_sides[ri]["target"] as PackedByteArray).size()
		var meshes: Array[ArrayMesh] = []
		for h in [stub_h, whole_h]:
			var key := RoomLook.cache_key(run, h)
			var mesh: ArrayMesh = _cache.get(key)
			if mesh == null:
				mesh = _wall_mesh(run, h)
				if _cache.size() >= CACHE_MAX:
					_cache.clear()
				_cache[key] = mesh
				built += 1
			meshes.append(mesh)
		var names := ["%d_stub" % ri, "%d_whole" % ri, "%d_ghost" % ri]
		for part in 3:
			var holder := _ghosts if part == 2 else _walls
			var mi := holder.get_node_or_null(NodePath(names[part])) as MeshInstance3D
			if mi == null:
				mi = MeshInstance3D.new()
				mi.name = names[part]
				holder.add_child(mi)
			mi.mesh = meshes[mini(part, 1)]
			if part == 2:
				mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				mi.sorting_offset = GHOST_SORT
				for s in mi.mesh.get_surface_count():
					mi.set_surface_override_material(s, _ghost_mat(mi.mesh.surface_get_name(s)))
			else:
				mi.set_instance_shader_parameter(&"part", part)
				mi.set_instance_shader_parameter(
					&"thick_m", float(RoomPlan.THICKNESS.get(run.get("wall", "masonry"), 0.6))
				)
			mi.set_instance_shader_parameter(&"run_row", ri)
			mi.set_instance_shader_parameter(&"side_count", count)
			mi.set_instance_shader_parameter(&"cut_y", _plan.base_y + stub_h)
			mi.set_instance_shader_parameter(&"top_y", _plan.base_y + whole_h)
			keep[mi] = true
	for holder: Node3D in [_walls, _ghosts]:
		for mi: Node in holder.get_children():
			if not keep.has(mi):
				mi.name = "gone"
				mi.queue_free()
	return built


## Writes every run's sides into the wall shaders' texture: two rows per run, each side's ends and
## how much it stands (room_wall.gdshaderinc's header).
func _write_sides() -> void:
	var width := 1
	for run in runs:
		width = maxi(width, (run["points"] as PackedVector2Array).size())
	var height := maxi(runs.size() * 2, 2)
	_sides_img = Image.create_empty(width, height, false, Image.FORMAT_RGBAF)
	for ri in runs.size():
		var pts: PackedVector2Array = runs[ri]["points"]
		var count := (_sides[ri]["target"] as PackedByteArray).size()
		for k in count:
			var a := pts[k]
			var b := pts[(k + 1) % pts.size()]
			_sides_img.set_pixel(k, ri * 2, Color(a.x, a.y, b.x, b.y))
	_write_states(false)
	if _sides_tex == null or _sides_tex.get_size() != Vector2(width, height):
		_sides_tex = ImageTexture.create_from_image(_sides_img)
		for m: ShaderMaterial in _wall_mats.values() + _ghost_mats.values():
			m.set_shader_parameter("room_sides", _sides_tex)
	else:
		_sides_tex.update(_sides_img)


## Writes how much each side stands now into the sides' texture, and uploads it when `upload`.
func _write_states(upload: bool = true) -> void:
	if _sides_img == null:
		return
	var now := _now()
	for ri in runs.size():
		var st := _sides[ri]
		var closed := 1.0 if bool(runs[ri]["closed"]) else 0.0
		for k in (st["target"] as PackedByteArray).size():
			_sides_img.set_pixel(k, ri * 2 + 1, Color(_share(st, k, now), closed, 0.0, 0.0))
	if upload and _sides_tex != null:
		_sides_tex.update(_sides_img)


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
		var s := mesh.get_surface_count() - 1
		mesh.surface_set_name(s, surface.kind)
		mesh.surface_set_material(s, _wall_mat(surface.kind))
	return mesh


func _wall_mat(kind: String) -> ShaderMaterial:
	if not _wall_mats.has(kind):
		_wall_mats[kind] = _kind_mat(kind, WALL_SHADER)
	var mat: ShaderMaterial = _wall_mats[kind]
	mat.set_shader_parameter("foot_y", _plan.base_y)
	return mat


## The ghost's material of surface kind `kind`: the depth pass, its next pass the colour.
func _ghost_mat(kind: String) -> ShaderMaterial:
	if not _ghost_mats.has(kind):
		var depth := _kind_mat(kind, GHOST_DEPTH_SHADER)
		depth.next_pass = _kind_mat(kind, GHOST_SHADER)
		_ghost_mats[kind] = depth
		_ghost_mats[kind + ":colour"] = depth.next_pass
	var mat: ShaderMaterial = _ghost_mats[kind]
	var colour := mat.next_pass as ShaderMaterial
	mat.set_shader_parameter("foot_y", _plan.base_y)
	colour.set_shader_parameter("foot_y", _plan.base_y)
	colour.set_shader_parameter(
		"ghost_look", GHOST_LOOKS[clampi(ghost_strength, 0, GHOST_LOOKS.size() - 1)]
	)
	return mat


func _kind_mat(kind: String, shader: String) -> ShaderMaterial:
	var spec: Array = WALL_KINDS.get(kind, WALL_KINDS["stone"])
	var m := ShaderMaterial.new()
	m.shader = load(shader)
	m.set_shader_parameter("tone", spec[0])
	m.set_shader_parameter("pattern", spec[1])
	m.set_shader_parameter("room_sides", _sides_tex)
	m.set_shader_parameter("corner_m", RoomCutaway.CORNER_M)
	return m
