class_name WaterGrid
extends Node3D

## A live Water stroke's water (card water-tiles-build, W2a; TerraWaterLive), drawn from the
## derive's tile layers as GroundGrid draws the ground: one static grid mesh per derive tile (a
## vertex at every second derive sample, its global sample in UV and its tile in UV2.x), displaced
## in the vertex shader to the level in a Texture2DArray with a layer per tile (TerraDerive
## .tile_bytes kind 7, 66 x 66 RGF: level and depth). A landing re-uploads only the layers of the
## tiles whose WL changed (upload(), from the derive's wl_rect) and shows a tile's mesh only while
## the derive says it holds water (tile_has_water), so a held stroke's water draws in the frame its
## derive lands, with no whole-map work. The meshes are made the first time their tile is wet. The
## same layers collapse the plants standing in the water (shaders/live_water_hide.gdshaderinc,
## global uniforms on while the grid stands; W2b), so the hold hides no plant on the CPU.
##
## The material. Under the painted look the tiles draw with the painted water's own material
## (painter_water.gdshader, `wg_on` per instance): the same palette, strokes and clock as the
## painted water, which a held stroke's landings also follow (PainterWaterField, on a worker, a few
## frames behind). Wherever the painted water already draws a sample (its field texture holds
## water there) the grid discards it, so the stroke is one water: the grid only leads it at the tip.
## With the lockstep (PainterWaterLockstep) the painted water lands every held frame's derive in
## that frame, so the grid draws only on a frame whose painted water is behind the ground (`behind`,
## checked after every other node's process: the press's first landing, before the lockstep's
## Joiner runs, and a settled landing's frames until its job lands; card river-jag). Drawn on every
## held frame, where the derive's level held water a little past the painted field's shore, the
## grid drew a sliver ring cut on the field's sample grid, its triangles a vertex every second
## sample, with the depth buffer's white lap on it: the held river's jagged white edge the owner saw
## (2026-12-09), gone once the stroke settled and the grid went. Hidden, its layers still land
## (the plants' give-way and depth_at read them).
## Without a painted material (Classic) the tiles take shaders/water_grid.gdshader's flat wash.
## TerraBridgeLive drives it.

const NAME := "WaterGrid"
const TILE_PREFIX := "WaterTile"
const TILE := 64
const APRON := TILE + 2
const KIND_WATER := 7
const SHADER := "res://shaders/water_grid.gdshader"
## The painted water material's per-instance switch and its uniforms (painter_water.gdshader).
const ON_UNIFORM := &"wg_on"
const LAYERS_UNIFORM := &"wg_layers"
const TILES_X_UNIFORM := &"wg_tiles_x"
## How far above and below a tile's ground its AABB reaches (the water stands within it).
const AABB_PAD_M := 20.0
## The grid's process priority: after the lockstep's Joiner (900) and every install of the painted
## water, so `behind` reads the frame as it will draw.
const PROCESS_LAST := 1000
## The plants' collapse globals (shaders/live_water_hide.gdshaderinc; project.godot shader_globals):
## on from the grid's attach until it is freed, or, once the grid has handed them over at the
## release's drop (hand_plants), until the finished scatter has taken over (release_plants).
const PLANT_HIDE := &"live_water"
const PLANT_HIDE_B := &"live_water_b"
const PLANT_HIDE_TEX := &"live_water_tex"
## How long the give-way takes to let go at the hand-over's release (live_water_b.y eased from 1 to
## 0 by release_ease), so the plants it still bends unfold as they folded instead of in one frame
## (critic round 6), and as calmly as the painted trees grow back (card tree-settle round 19).
const RELEASE_FADE_S := 0.8
## The most one frame advances the fade's own clock: a slow frame (the finished scatter's swap
## lands on the hand-over's frames) moves the plants no further than this, so the fade runs a
## little longer instead of jumping (tree-settle round 19).
const RELEASE_MAX_STEP_S := 0.05

## True while the plants' globals are on (tests; the render server's copy is not readable headless).
static var plants_on := false
## The layers a dropped grid handed the plants' give-way over on (hand_plants), kept alive here
## until release_plants() or the next grid's attach; null otherwise.
static var _handed_layers: Texture2DArray = null
## live_water_b as last set on (its y the strength the release's fade eases).
static var _plant_b := Vector4.ZERO
## The release's fade on its own clock (release_plants, _fade_step): the strength it eases from,
## its length, the seconds it has run (below 0 when no fade runs), the microseconds of its start
## and of its last step, and a generation that retires the step a stopped fade still has queued.
## Not a Tween: a Tween made during a frame counts that frame's whole delta, time that passed before
## it existed (a 0.5 s tween made after a 300 ms frame ended 0.38 s later), so the release's first
## frame jumped by a hitch's length.
static var _fade_from := 0.0
static var _fade_s := 0.0
static var _fade_t := -1.0
static var _fade_start_usec := 0
static var _fade_usec := 0
static var _fade_gen := 0
## The handed layers a release's fade still reads, kept alive until it ends.
static var _fading_layers: Texture2DArray = null
## One layer array kept from grid to grid (card river-press). live_water_tex is a global texture,
## and setting a global texture (a new array, or the same one again) marks every material that
## reads it dirty: every scatter plant's (live_water_hide), whose uniform sets were then rebuilt in
## the two frames after each press (frame setup 2.5 and 13.6 ms, draws 18 and 29 ms, card
## river-hitch). A new grid with the same tile count refills this array in place (only the layers
## whose bytes differ) and the global is set only when the array itself changes (a new map).
## `reuse` false restores the old way (a new array per grid; the measuring job's A/B).
static var reuse := true
static var _shared: Texture2DArray = null
## The image each shared layer holds (the grid standing on the array writes it through _images).
static var _shared_images: Array[Image] = []
## The instance id of the derive the shared layers follow (follows()).
static var _shared_owner := 0
## The array live_water_tex was last set to.
static var _global_layers: Texture2DArray = null

## Layers uploaded since build, and the microseconds and layers of the last upload().
var layers_uploaded := 0
var last_upload_usec := 0
var last_layers := 0
## When set, the grid draws only on a frame this returns true for (TerraBridgeLive._attach: the
## painted water is behind the ground; see the header). Empty: always.
var behind := Callable()

var _layers: Texture2DArray = null
## The image each layer holds now (the bytes the grid law compares).
var _images: Array[Image] = []
var _material: ShaderMaterial = null
## True when _material is the painted water's (shared: its tiles set ON_UNIFORM per instance).
var _painted := false
var _tiles: Dictionary[int, MeshInstance3D] = {}
var _tx := 0
var _ty := 0
var _w := 0
var _h := 0
var _step := Vector2.ONE
var _origin := Vector2.ZERO
## True once hand_plants() gave the plants' globals away: freeing the grid leaves them on.
var _handed := false
## The terrain's transform (map frame to world) as read at the attach.
var _to_world := Transform3D()


## A water grid for `derive` added under `terrain` (an earlier one there is freed), drawn with
## `painted` (the painted water's material) when given, else its own flat wash.
## `behind` (see the var) is set before the first frame draws.
static func attach(
	terrain: Node3D, derive: RefCounted, painted: Material = null, behind := Callable()
) -> WaterGrid:
	var old := terrain.get_node_or_null(NAME)
	if old != null:
		old.free()
	var grid := WaterGrid.new()
	grid.name = NAME
	grid.behind = behind
	grid.process_priority = PROCESS_LAST
	grid._build(derive, painted as ShaderMaterial)
	terrain.add_child(grid)
	grid._set_plant_hide(true)
	return grid


## The water grid under `terrain`, or null.
static func of(terrain: Node3D) -> WaterGrid:
	return terrain.get_node_or_null(NAME) as WaterGrid if terrain != null else null


## A landing: re-uploads the layer of every tile `wl_rect` (derive samples) touches and shows the
## wet ones. Returns the layers uploaded.
func upload(wl_rect: Rect2i, derive: RefCounted) -> int:
	var started := Time.get_ticks_usec()
	var tiles := _tiles_in(wl_rect.grow(1) if wl_rect.has_area() else wl_rect)
	for t in tiles:
		_images[t] = _image(derive, t)
		_layers.update_layer(_images[t], t)
		_show(t, bool(derive.call("tile_has_water", t)), derive)
	layers_uploaded += tiles.size()
	last_layers = tiles.size()
	last_upload_usec = Time.get_ticks_usec() - started
	return tiles.size()


## Tiles drawn now (tests, the probe's log).
func shown() -> int:
	var n := 0
	for t in _tiles:
		n += 1 if _tiles[t].visible else 0
	return n


## Draws this frame only while `behind` says the painted water is behind the ground (see the
## header); the tiles keep their own wet visibility under it.
func _process(_delta: float) -> void:
	if behind.is_valid():
		var on := bool(behind.call())
		if visible != on:
			visible = on


## Whether the tiles draw with the painted water's material (tests).
func is_painted() -> bool:
	return _painted


## The layer of tile `t` as uploaded (tests: the kind 7 bytes as an RGF image), or null.
func layer(t: int) -> Image:
	return _images[t] if t >= 0 and t < _images.size() else null


func _build(derive: RefCounted, painted: ShaderMaterial = null) -> void:
	var g: Dictionary = derive.call("grid")
	_w = int(g.w)
	_h = int(g.h)
	_step = g.step
	_origin = g.origin
	_tx = int(derive.call("tiles_x"))
	_ty = int(derive.call("tiles_y"))
	_build_layers(derive)
	_painted = painted != null and painted.shader != null
	if _painted:
		_material = painted
	else:
		_material = ShaderMaterial.new()
		_material.shader = load(SHADER) as Shader
	# Set only on change: a set parameter rebuilds the (painted water's) material's uniform set.
	if _material.get_shader_parameter(LAYERS_UNIFORM) != _layers:
		_material.set_shader_parameter(LAYERS_UNIFORM, _layers)
	if _material.get_shader_parameter(TILES_X_UNIFORM) != _tx:
		_material.set_shader_parameter(TILES_X_UNIFORM, _tx)
	for t in _tx * _ty:
		if bool(derive.call("tile_has_water", t)):
			_show(t, true, derive)


## The layers from `derive` (`reuse`: the shared array, as the landings have kept it, or refilled
## when it follows another derive), else a new array.
func _build_layers(derive: RefCounted) -> void:
	if reuse:
		if not follows(derive):
			_fill_shared(derive)
		_layers = _shared
		_images = _shared_images
		return
	_images.clear()
	for t in _tx * _ty:
		_images.append(_image(derive, t))
	_layers = Texture2DArray.new()
	_layers.create_from_images(_images)


## Makes the shared layers hold `derive`'s water (see `reuse`): refilled in place where a layer's
## bytes changed when the tile count matches, else made new. Returns the layers written.
static func _fill_shared(derive: RefCounted) -> int:
	var n := int(derive.call("tiles_x")) * int(derive.call("tiles_y"))
	var fresh: Array[Image] = []
	for t in n:
		fresh.append(_image(derive, t))
	if _shared != null and _shared_images.size() == n:
		var written := 0
		for t in n:
			if fresh[t].get_data() != _shared_images[t].get_data():
				_shared_images[t] = fresh[t]
				_shared.update_layer(fresh[t], t)
				written += 1
		_shared_owner = derive.get_instance_id()
		return written
	_shared = Texture2DArray.new()
	_shared.create_from_images(fresh)
	_shared_images = fresh
	_shared_owner = derive.get_instance_id()
	return n


## True when the shared layers hold `derive`'s water as of its last landing: filled from it and
## kept up by every landing since (follow_shared). A session keeps one derive for its life.
static func follows(derive: RefCounted) -> bool:
	return (
		reuse
		and _shared != null
		and derive != null
		and _shared_owner == derive.get_instance_id()
		and _shared_images.size() == int(derive.call("tiles_x")) * int(derive.call("tiles_y"))
	)


## A landing while no grid stands (TerraBridgeLive._follow_tiles, prepare): re-uploads the shared
## layers of every tile `wl_rect` (derive samples) touches, as upload() does for a standing grid.
## Nothing when they follow another derive. Returns the layers uploaded.
static func follow_shared(wl_rect: Rect2i, derive: RefCounted) -> int:
	if not wl_rect.has_area() or not follows(derive):
		return 0
	var tx := int(derive.call("tiles_x"))
	var ty := int(derive.call("tiles_y"))
	var r := wl_rect.grow(1)
	var t0 := Vector2i(clampi(r.position.x / TILE, 0, tx - 1), clampi(r.position.y / TILE, 0, ty - 1))
	var t1 := Vector2i(
		clampi((r.end.x - 1) / TILE, 0, tx - 1), clampi((r.end.y - 1) / TILE, 0, ty - 1)
	)
	var n := 0
	for y in range(t0.y, t1.y + 1):
		for x in range(t0.x, t1.x + 1):
			var t := y * tx + x
			_shared_images[t] = _image(derive, t)
			_shared.update_layer(_shared_images[t], t)
			n += 1
	return n


## The water's layers made at map load from `derive` (PainterWaterWarm, card river-press) and the
## plants' global pointed at them while the give-way is off, so the first press refills them in
## place and sets no global texture.
static func prime(derive: RefCounted, painted: Material = null) -> void:
	if not reuse or derive == null:
		return
	_fill_shared(derive)
	var mat := painted as ShaderMaterial
	if mat != null and mat.shader != null and mat.get_shader_parameter(LAYERS_UNIFORM) != _shared:
		mat.set_shader_parameter(LAYERS_UNIFORM, _shared)
		mat.set_shader_parameter(TILES_X_UNIFORM, int(derive.call("tiles_x")))
	if _shared != _global_layers:
		RenderingServer.global_shader_parameter_set(PLANT_HIDE_TEX, _shared)
		_global_layers = _shared


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and not _handed:
		_set_plant_hide(false)


## Hands the plants' give-way over (TerraBridgeLive.drop): the globals stay on this grid's layers,
## as they are now, after the grid is freed, until release_plants() or the next grid's attach.
func hand_plants() -> void:
	_handed = true
	_handed_layers = _layers


## True while a dropped grid's give-way is handed over (between the drop and the swap).
static func handed() -> bool:
	return _handed_layers != null


## Turns the plants' give-way off: the finished scatter has taken over (TerraBridgeLive.hand_over,
## which fades it out over `seconds`, RELEASE_FADE_S), an undo, or the map closing (at once). The
## flags drop at once; the shader's strength (live_water_b.y, which every per-vertex rule mixes
## toward 1 by) eases to 0, one global set per frame, and the handed layers stay bound until it is
## there (freed, the global would read an empty texture and let every plant go in one frame).
static func release_plants(seconds := 0.0) -> void:
	plants_on = false
	ScatterArrival.settling = false
	var layers := _handed_layers
	_handed_layers = null
	_stop_fade()
	var tree := Engine.get_main_loop() as SceneTree
	if seconds <= 0.0 or tree == null or _plant_b.y <= 0.0:
		_set_strength(0.0)
		return
	_fading_layers = layers
	_fade_from = _plant_b.y
	_fade_s = seconds
	_fade_t = 0.0
	_fade_start_usec = Time.get_ticks_usec()
	_fade_usec = _fade_start_usec
	_fade_next(tree)


## The share of its starting strength the release's fade keeps `u` (0 to 1) of the way through:
## (1 - u)^3 (1 + 3 u), PainterTreeSettle.keep's curve, no speed at either end and a long soft tail,
## so the plants unfold from rest and settle (round 4's quad ease-out started at full speed). Pure.
static func release_ease(u: float) -> float:
	var t := clampf(u, 0.0, 1.0)
	return pow(1.0 - t, 3.0) * (1.0 + 3.0 * t)


## The give-way's strength now (live_water_b.y as last set): 1 while held, easing to 0 over a
## release's fade, 0 off.
static func strength() -> float:
	return _plant_b.y


## True while a release's fade is running.
static func fading() -> bool:
	return _fade_t >= 0.0


## Time.get_ticks_usec() at the running (or last) release fade's start, its clock's zero (tests).
static func fade_started_usec() -> int:
	return _fade_start_usec


## Queues the fade's next step on the next frame (a connection made during process_frame's
## emission is not called in it).
static func _fade_next(tree: SceneTree) -> void:
	var gen := _fade_gen
	tree.process_frame.connect(func() -> void: _fade_step(gen), CONNECT_ONE_SHOT)


## One frame of the release's fade: its clock advances by the wall time since its last step (the
## first counts from release_plants), at most RELEASE_MAX_STEP_S, and the strength follows
## release_ease; at the end the strength is 0 and the handed layers go.
static func _fade_step(gen: int) -> void:
	if gen != _fade_gen or _fade_t < 0.0:
		return
	var now := Time.get_ticks_usec()
	var step := minf((now - _fade_usec) / 1e6, RELEASE_MAX_STEP_S)
	_fade_usec = now
	_fade_t = minf(_fade_t + step, _fade_s)
	if _fade_t >= _fade_s:
		_set_strength(0.0)
		_fade_t = -1.0
		_fading_layers = null
		return
	_set_strength(_fade_from * release_ease(_fade_t / _fade_s))
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null:
		_fade_next(tree)


## live_water_b with its strength `s` (0 turns every rule off).
static func _set_strength(s: float) -> void:
	_plant_b.y = s
	var b := _plant_b if s > 0.0 else Vector4.ZERO
	RenderingServer.global_shader_parameter_set(PLANT_HIDE_B, b)


static func _stop_fade() -> void:
	_fade_gen += 1
	_fade_t = -1.0
	_fading_layers = null


## The plants' collapse (shaders/live_water_hide.gdshaderinc) on over this grid's layers, or off.
## The layers are on the derive's map frame; the plants ask in world space, so the terrain's
## transform (a uniform scale and a shift) maps them, read once here.
func _set_plant_hide(on: bool) -> void:
	if not on:
		release_plants()
		return
	plants_on = true
	ScatterArrival.settling = true
	_handed_layers = null  # a new stroke's grid takes a handed-over give-way over
	_stop_fade()  # and one still fading out
	var parent := get_parent() as Node3D
	var to_world := Transform3D()
	if parent != null and parent.is_inside_tree():
		to_world = parent.global_transform
	_to_world = to_world
	var o := to_world * Vector3(_origin.x, 0.0, _origin.y)
	var scale := to_world.basis.get_scale()
	var per_m := Vector2(1.0 / (_step.x * scale.x), 1.0 / (_step.y * scale.z))
	if _layers != _global_layers or not reuse:
		RenderingServer.global_shader_parameter_set(PLANT_HIDE_TEX, _layers)
		_global_layers = _layers
	RenderingServer.global_shader_parameter_set(PLANT_HIDE,Vector4(o.x, o.z, per_m.x, per_m.y))
	_plant_b = Vector4(_tx, 1.0, _w, _h)
	RenderingServer.global_shader_parameter_set(PLANT_HIDE_B, _plant_b)


## Whether the layers as uploaded hold water at least ScatterHide.DEPTH_M deep at the derive sample
## nearest map point `at`: the plants' collapse rule (live_water_hide), asked on the CPU at the
## release (TerraBridgeLive.drop).
func deep_at(at: Vector2) -> bool:
	return depth_at(at) >= ScatterHide.DEPTH_M


## The water's depth in the layers as uploaded at the derive sample nearest map point `at` (0 off
## the grid).
func depth_at(at: Vector2) -> float:
	var s := Vector2i(((at - _origin) / _step).round())
	if s.x < 0 or s.y < 0 or s.x >= _w or s.y >= _h:
		return 0.0
	var t := s / TILE
	var img := _images[t.y * _tx + t.x]
	return img.get_pixel(s.x - t.x * TILE + 1, s.y - t.y * TILE + 1).g


## depth_at() for world point `p` (the painted trees' give-way, card tree-giveway-ease: the shaders'
## live_water_keep sample, asked on the CPU when a landing reaches a tree).
func depth_world(p: Vector3) -> float:
	var m := _to_world.affine_inverse() * p
	return depth_at(Vector2(m.x, m.z))


## The world x, z box of derive samples `wl` (the whole grid when empty), grown by one sample.
func world_rect(wl: Rect2i) -> Rect2:
	var r := wl if wl.has_area() else Rect2i(0, 0, _w, _h)
	var lo := _origin + Vector2(r.position - Vector2i.ONE) * _step
	var hi := _origin + Vector2(r.end + Vector2i.ONE) * _step
	var a := _to_world * Vector3(lo.x, 0.0, lo.y)
	var b := _to_world * Vector3(hi.x, 0.0, hi.y)
	var p := Vector2(minf(a.x, b.x), minf(a.z, b.z))
	return Rect2(p, (Vector2(b.x, b.z) - Vector2(a.x, a.z)).abs())


static func _image(derive: RefCounted, t: int) -> Image:
	var bytes: PackedByteArray = derive.call("tile_bytes", t, KIND_WATER)
	return Image.create_from_data(APRON, APRON, false, Image.FORMAT_RGF, bytes)


func _show(t: int, wet: bool, derive: RefCounted) -> void:
	if wet and not _tiles.has(t):
		var node := _make_tile(t)
		if node == null:
			return
		_tiles[t] = node
	var tile: MeshInstance3D = _tiles.get(t, null)
	if tile == null:
		return
	tile.visible = wet
	if wet:
		var span: Vector2 = derive.call("tile_range", t, 2)
		var flat := tile.mesh.get_aabb()
		(tile.mesh as ArrayMesh).custom_aabb = AABB(
			Vector3(flat.position.x, span.x - AABB_PAD_M, flat.position.z),
			Vector3(flat.size.x, span.y - span.x + 2.0 * AABB_PAD_M, flat.size.z)
		)


## The tiles `rect` (derive samples) touches (none for an empty rect).
func _tiles_in(rect: Rect2i) -> PackedInt32Array:
	var out := PackedInt32Array()
	if not rect.has_area():
		return out
	var t0 := Vector2i(
		clampi(rect.position.x / TILE, 0, _tx - 1), clampi(rect.position.y / TILE, 0, _ty - 1)
	)
	var t1 := Vector2i(
		clampi((rect.end.x - 1) / TILE, 0, _tx - 1), clampi((rect.end.y - 1) / TILE, 0, _ty - 1)
	)
	for ty in range(t0.y, t1.y + 1):
		for tx in range(t0.x, t1.x + 1):
			out.append(ty * _tx + tx)
	return out


## The tile's static grid (GroundGrid._make_tile's layout), its tile index in UV2.x; null for a tile
## with no area.
func _make_tile(t: int) -> MeshInstance3D:
	var i0 := (t % _tx) * TILE
	var j0 := (t / _tx) * TILE
	var i1 := mini(i0 + TILE, _w - 1)
	var j1 := mini(j0 + TILE, _h - 1)
	if i1 <= i0 or j1 <= j0:
		return null
	var columns := (i1 - i0) / 2 + 1
	var rows := (j1 - j0) / 2 + 1
	var vertices := PackedVector3Array()
	var uvs := PackedVector2Array()
	var tile_uv := PackedVector2Array()
	vertices.resize(columns * rows)
	uvs.resize(columns * rows)
	tile_uv.resize(columns * rows)
	for row in rows:
		var gz := mini(j0 + row * 2, j1)
		for column in columns:
			var gx := mini(i0 + column * 2, i1)
			var i := row * columns + column
			vertices[i] = Vector3(_origin.x + gx * _step.x, 0.0, _origin.y + gz * _step.y)
			uvs[i] = Vector2(gx, gz)
			tile_uv[i] = Vector2(t, 0.0)
	var indices := PackedInt32Array()
	indices.resize((columns - 1) * (rows - 1) * 6)
	var k := 0
	for row in rows - 1:
		for column in columns - 1:
			var a := row * columns + column
			indices[k] = a
			indices[k + 1] = a + 1
			indices[k + 2] = a + columns
			indices[k + 3] = a + 1
			indices[k + 4] = a + columns + 1
			indices[k + 5] = a + columns
			k += 6
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_TEX_UV2] = tile_uv
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, _material)
	var node := MeshInstance3D.new()
	node.name = "%s%d" % [TILE_PREFIX, t]
	node.mesh = mesh
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.set_meta(Constants.BOUNDS_EXEMPT_META, true)
	add_child(node)
	if _painted:
		node.set_instance_shader_parameter(ON_UNIFORM, true)
	return node
