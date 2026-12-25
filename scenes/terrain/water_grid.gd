class_name WaterGrid
extends Node3D

## A live Water stroke's water (TerraWaterLive), drawn from the
## derive's tile layers as GroundGrid draws the ground: one static grid mesh per derive tile (a
## vertex at every second derive sample, its global sample in UV and its tile in UV2.x), displaced
## in the vertex shader to the level in a Texture2DArray with a layer per tile (TerraDerive
## .tile_bytes kind 7, 130 x 130 RGF: level and depth). A landing re-uploads only the layers of the
## tiles whose WL changed (upload(), from the derive's wl_rect) and shows a tile's mesh only while
## the derive says it holds water (tile_has_water), so a held stroke's water draws in the frame its
## derive lands, with no whole-map work. The meshes are made the first time their tile is wet. The
## same layers collapse the plants standing in the water (shaders/live_water_hide.gdshaderinc,
## global uniforms on while the grid stands), so the hold hides no plant on the CPU.
##
## The material. Under the painted look the tiles draw with the painted water's own material
## (painter_water.gdshader, `wg_on` per instance): the same palette, strokes and clock as the
## painted water, which a held stroke's landings also follow (the session's TerraWaterView, on a
## worker, a few frames behind). Wherever the painted water already draws a sample (its field
## texture holds water there) the grid discards it, so the stroke is one water: the grid only leads
## it at the tip. With the lockstep (TerraWaterView.join) the painted water lands every held frame's
## derive in that frame, so the grid draws only on a frame whose painted water is behind the ground
## (`behind`, checked after every other node's process: the press's first landing, before the
## lockstep's Joiner runs, and a settled landing's frames until its job lands). Drawn on every
## held frame, where the derive's level holds water a little past the painted field's shore, the
## grid would draw a sliver ring cut on the field's sample grid, its triangles a vertex every
## second sample, with the depth buffer's white lap on it: a jagged white edge on the held river,
## gone once the stroke settles and the grid goes. Hidden, its layers still land (the plants'
## give-way and depth_at read them).
## Without a painted material (Classic) the tiles take shaders/water_grid.gdshader's flat wash.
## TerraBridge drives it.

const NAME := "WaterGrid"
const TILE_PREFIX := "WaterTile"
const TILE := 128
const APRON := TILE + 2
const KIND_WATER := 7
## The painted water material's per-instance switch and its uniforms (painter_water.gdshader).
const ON_UNIFORM := &"wg_on"
const TILE_UNIFORM := &"wg_tile"
const LAYERS_UNIFORM := &"wg_layers"
const TILES_X_UNIFORM := &"wg_tiles_x"
## Sparse layer-pool sizing: layer 0 holds the tx x ty tile-to-slot LUT; layers 1..cap-1 hold
## only wet tiles (tile_has_water == true). Grows by 2x on demand, capped at Metal's 2,048 limit.
const INITIAL_POOL_LAYERS := 16
const MAX_POOL_LAYERS := 2048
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
## and as calmly as the painted trees grow back.
const RELEASE_FADE_S := 0.8
## The most one frame advances the fade's own clock: a slow frame (the finished scatter's swap
## lands on the hand-over's frames) moves the plants no further than this, so the fade runs a
## little longer instead of jumping.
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
## One sparse layer pool kept from grid to grid. live_water_tex is a global texture, and setting
## a global texture marks every scatter plant material dirty. Layer 0 holds the tx x ty tile-to-
## slot LUT (0 = dry, >= 1 = wet layer index); layers 1..capacity-1 hold ONLY wet tiles.
static var _shared: Texture2DArray = null:
	set(value):
		_shared = value
		if value == null:
			_clear_sparse_pool()
## Retained empty for legacy teardown callers; sparse CPU images live in _shared_wet (wet only).
static var _shared_images: Array[Image] = []
static var _shared_wet: Dictionary[int, Image] = {}
static var _shared_slots: Dictionary[int, int] = {}
static var _shared_free := PackedInt32Array()
static var _shared_next_slot := 1
static var _shared_capacity := 0
static var _shared_tx := 0
static var _shared_ty := 0
static var _shared_lut := PackedFloat32Array()
## The instance id of the derive the shared layers follow (follows()).
static var _shared_owner := 0
## The array live_water_tex was last set to.
static var _global_layers: Texture2DArray = null

## Layers uploaded since build, and the microseconds and layers of the last upload().
var layers_uploaded := 0
var last_upload_usec := 0
var last_layers := 0
## When set, the grid draws only on a frame this returns true for (TerraBridge._attach: the
## painted water is behind the ground; see the header). Empty: always.
var behind := Callable()

var _layers: Texture2DArray = null
## Active wet tile index -> uploaded RGF Image (reference to _shared_wet).
var _wet_images: Dictionary[int, Image] = {}
var _material: ShaderMaterial = null
## True when _material is the painted water's (shared: its tiles set ON_UNIFORM per instance).
var _painted := false
var _tiles: Dictionary[int, MeshInstance3D] = {}
## Shared flat unit ArrayMesh per Vector2i(dx_samples, dz_samples) (freed with this grid).
var _unit_meshes: Dictionary = {}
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
	terrain: Node3D, derive: TerraDeriveFace, painted: Material = null, behind := Callable()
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


## A landing: re-uploads the sparse layer of every wet tile `wl_rect` (derive samples) touches,
## reclaims any tile that dried out, and allocates/frees mesh nodes only for wet tiles.
func upload(wl_rect: Rect2i, derive: TerraDeriveFace) -> int:
	var started := Time.get_ticks_usec()
	var tiles := _tiles_in(wl_rect.grow(1) if wl_rect.has_area() else wl_rect)
	var prev_shared := _shared
	var uploaded := _sync_shared_tiles(tiles, derive)
	if _shared != prev_shared and _shared != null:
		_layers = _shared
		_wet_images = _shared_wet
		if _material != null and _material.get_shader_parameter(LAYERS_UNIFORM) != _layers:
			_material.set_shader_parameter(LAYERS_UNIFORM, _layers)
		if plants_on and _layers != _global_layers:
			RenderingServer.global_shader_parameter_set(PLANT_HIDE_TEX, _layers)
			_global_layers = _layers
	for t in tiles:
		_show(t, derive.tile_has_water(t), derive)
	layers_uploaded += uploaded
	last_layers = uploaded
	last_upload_usec = Time.get_ticks_usec() - started
	return uploaded


## Tiles drawn now (tests, the probe's log).
func shown() -> int:
	var n := 0
	for t in _tiles:
		n += 1 if _tiles[t].visible else 0
	return n


## Number of allocated MeshInstance3D tile nodes (sparse: equals wet tiles only).
func allocated_tile_nodes() -> int:
	return _tiles.size()


## Number of unique shared unit ArrayMesh resources cached by this grid.
func shared_mesh_count() -> int:
	return _unit_meshes.size()


## Active wet tile count currently resident in the sparse GPU layer pool.
static func active_wet_layers() -> int:
	return _shared_slots.size()


## Total layers currently allocated in the sparse GPU Texture2DArray (layer 0 LUT + wet slots).
static func allocated_pool_layers() -> int:
	return _shared_capacity


## Sparse 1-based layer slot for tile `t`, or 0 when dry.
static func slot_of_tile(t: int) -> int:
	return int(_shared_slots.get(t, 0))


## Total CPU bytes held by wet tile Images in the sparse pool (0 on dry maps).
static func mirror_memory_bytes() -> int:
	var total := 0
	for img: Image in _shared_wet.values():
		if img != null:
			total += img.get_data_size()
	return total


## Clears the shared sparse pool and global bindings (tests and clean teardown).
static func reset_shared() -> void:
	_handed_layers = null
	_fading_layers = null
	_global_layers = null
	_shared = null
	RenderingServer.global_shader_parameter_set(PLANT_HIDE_TEX, null)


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


## The layer of wet tile `t` as uploaded (tests: the kind 7 bytes as an RGF image), or null when
## tile `t` is dry (sparse pool allocates no layer or CPU image for dry tiles).
func layer(t: int) -> Image:
	return _wet_images.get(t, null)


func _build(derive: TerraDeriveFace, painted: ShaderMaterial = null) -> void:
	var g := derive.grid()
	_w = int(g.w)
	_h = int(g.h)
	_step = g.step
	_origin = g.origin
	_tx = derive.tiles_x()
	_ty = derive.tiles_y()
	_build_layers(derive)
	_painted = painted != null and painted.shader != null
	if _painted:
		_material = painted
	else:
		_material = ShaderMaterial.new()
		_material.shader = load(WaterGlbUtils.WATER_SHADER_PATH) as Shader
	# Set only on change: a set parameter rebuilds the (painted water's) material's uniform set.
	if _material.get_shader_parameter(LAYERS_UNIFORM) != _layers:
		_material.set_shader_parameter(LAYERS_UNIFORM, _layers)
	if _material.get_shader_parameter(TILES_X_UNIFORM) != _tx:
		_material.set_shader_parameter(TILES_X_UNIFORM, _tx)
	for t: int in _shared_slots:
		_show(t, true, derive)


## The layers from `derive`: the shared sparse array, as the landings have kept it, or refilled
## when it follows another derive.
func _build_layers(derive: TerraDeriveFace) -> void:
	if not follows(derive):
		_fill_shared(derive)
	_layers = _shared
	_wet_images = _shared_wet


static func _clear_sparse_pool() -> void:
	_shared_images.clear()
	_shared_wet.clear()
	_shared_slots.clear()
	_shared_free = PackedInt32Array()
	_shared_next_slot = 1
	_shared_capacity = 0
	_shared_tx = 0
	_shared_ty = 0
	_shared_lut = PackedFloat32Array()
	_shared_owner = 0


static func _pool_capacity(need: int) -> int:
	var cap := INITIAL_POOL_LAYERS
	var target := maxi(need, 2)
	while cap < target and cap < MAX_POOL_LAYERS:
		cap <<= 1
	return mini(cap, MAX_POOL_LAYERS)


static func _lut_set(t: int, slot: int) -> void:
	if _shared_tx <= 0:
		return
	var lx := t % _shared_tx
	var ly := t / _shared_tx
	if lx >= 0 and ly >= 0 and lx < APRON and ly < APRON:
		_shared_lut[(ly * APRON + lx) * 2] = float(slot)


static func _lut_image() -> Image:
	if _shared_lut.size() != APRON * APRON * 2:
		_shared_lut.resize(APRON * APRON * 2)
		_shared_lut.fill(0.0)
	return Image.create_from_data(
		APRON, APRON, false, Image.FORMAT_RGF, _shared_lut.to_byte_array()
	)


static func _alloc_slot() -> int:
	if not _shared_free.is_empty():
		var last := _shared_free.size() - 1
		var slot := _shared_free[last]
		_shared_free.resize(last)
		return slot
	if _shared_next_slot < _shared_capacity:
		var slot := _shared_next_slot
		_shared_next_slot += 1
		return slot
	return 0


static func _grow_shared_pool(need: int) -> void:
	var new_cap := _pool_capacity(need)
	if new_cap <= _shared_capacity and _shared != null:
		return
	var empty_img := Image.create_empty(APRON, APRON, false, Image.FORMAT_RGF)
	var imgs: Array[Image] = []
	imgs.resize(new_cap)
	imgs.fill(empty_img)
	imgs[0] = _lut_image()
	for t: int in _shared_slots:
		var s := _shared_slots[t]
		var img: Image = _shared_wet.get(t, null)
		if s > 0 and s < new_cap and img != null:
			imgs[s] = img
	var grown := Texture2DArray.new()
	grown.create_from_images(imgs)
	_shared = grown
	_shared_capacity = new_cap
	if _global_layers != null:
		RenderingServer.global_shader_parameter_set(PLANT_HIDE_TEX, _shared)
		_global_layers = _shared


## Makes the shared sparse pool hold `derive`'s wet tiles only: refills in place when capacity
## suffices (preserving `live_water_tex` identity so plant uniform sets do not rebuild), else
## allocates a compact power-of-two Texture2DArray. Returns wet layers written.
static func _fill_shared(derive: TerraDeriveFace) -> int:
	var tx := derive.tiles_x()
	var ty := derive.tiles_y()
	var total := tx * ty
	var wet_ids := PackedInt32Array()
	var fresh_wet: Dictionary[int, Image] = {}
	for t in total:
		if derive.tile_has_water(t):
			wet_ids.append(t)
			fresh_wet[t] = _image(derive, t)
	var need := mini(wet_ids.size() + 1, MAX_POOL_LAYERS)
	if _shared != null and _shared_capacity >= need:
		var dims_changed := _shared_tx != tx or _shared_ty != ty
		if dims_changed:
			_shared_tx = tx
			_shared_ty = ty
			_shared_lut.resize(APRON * APRON * 2)
			_shared_lut.fill(0.0)
			_shared_wet.clear()
			_shared_slots.clear()
			_shared_free = PackedInt32Array()
			_shared_next_slot = 1
		var lut_dirty := dims_changed
		var stale: Array[int] = []
		for old_t: int in _shared_slots:
			if not fresh_wet.has(old_t):
				stale.append(old_t)
		for old_t in stale:
			var old_slot := _shared_slots[old_t]
			_shared_slots.erase(old_t)
			_shared_wet.erase(old_t)
			_shared_free.append(old_slot)
			_lut_set(old_t, 0)
			lut_dirty = true
		var written := 0
		for t in wet_ids:
			var img := fresh_wet[t]
			if _shared_slots.has(t):
				var s := _shared_slots[t]
				var prev_img: Image = _shared_wet.get(t, null)
				if prev_img == null or prev_img.get_data() != img.get_data():
					_shared_wet[t] = img
					_shared.update_layer(img, s)
					written += 1
			else:
				var s := _alloc_slot()
				if s <= 0:
					continue
				_shared_slots[t] = s
				_shared_wet[t] = img
				_lut_set(t, s)
				_shared.update_layer(img, s)
				lut_dirty = true
				written += 1
		if lut_dirty:
			_shared.update_layer(_lut_image(), 0)
		_shared_owner = derive.get_instance_id()
		return written
	var cap := _pool_capacity(need)
	_shared_tx = tx
	_shared_ty = ty
	_shared_lut.resize(APRON * APRON * 2)
	_shared_lut.fill(0.0)
	_shared_wet.clear()
	_shared_slots.clear()
	_shared_free = PackedInt32Array()
	_shared_next_slot = 1
	var empty_img := Image.create_empty(APRON, APRON, false, Image.FORMAT_RGF)
	var imgs: Array[Image] = []
	imgs.resize(cap)
	imgs.fill(empty_img)
	for t in wet_ids:
		if _shared_next_slot >= cap:
			break
		var s := _shared_next_slot
		_shared_next_slot += 1
		var img := fresh_wet[t]
		_shared_slots[t] = s
		_shared_wet[t] = img
		_lut_set(t, s)
		imgs[s] = img
	imgs[0] = _lut_image()
	var tex := Texture2DArray.new()
	tex.create_from_images(imgs)
	_shared = tex
	_shared_capacity = cap
	_shared_owner = derive.get_instance_id()
	return _shared_slots.size()


## Incrementally syncs `tiles` in the shared sparse pool from `derive`: reclaims newly-dry slots
## first, grows capacity only if active wet tiles overflow, uploads only wet tiles, and updates
## the Layer-0 LUT when any slot mapping changed. Returns count of wet or transitioned tiles.
static func _sync_shared_tiles(tiles: PackedInt32Array, derive: TerraDeriveFace) -> int:
	if _shared == null or tiles.is_empty():
		return 0
	var wet_list := PackedInt32Array()
	var lut_dirty := false
	var touched := 0
	for t in tiles:
		if derive.tile_has_water(t):
			wet_list.append(t)
		elif _shared_slots.has(t):
			var old_slot := _shared_slots[t]
			_shared_slots.erase(t)
			_shared_wet.erase(t)
			_shared_free.append(old_slot)
			_lut_set(t, 0)
			lut_dirty = true
			touched += 1
	var newly_wet := 0
	for t in wet_list:
		if not _shared_slots.has(t):
			newly_wet += 1
	var avail := _shared_free.size() + (_shared_capacity - _shared_next_slot)
	if newly_wet > avail:
		_grow_shared_pool(_shared_slots.size() + newly_wet + 1)
	for t in wet_list:
		var slot: int
		if _shared_slots.has(t):
			slot = _shared_slots[t]
		else:
			slot = _alloc_slot()
			if slot <= 0:
				continue
			_shared_slots[t] = slot
			_lut_set(t, slot)
			lut_dirty = true
		var img := _image(derive, t)
		_shared_wet[t] = img
		_shared.update_layer(img, slot)
		touched += 1
	if lut_dirty:
		_shared.update_layer(_lut_image(), 0)
	return touched


## True when the shared sparse layers hold `derive`'s water as of its last landing: filled from
## it and kept up by every landing since (follow_shared).
static func follows(derive: TerraDeriveFace) -> bool:
	return (
		_shared != null
		and derive != null
		and _shared_owner == derive.get_instance_id()
		and _shared_tx == derive.tiles_x()
		and _shared_ty == derive.tiles_y()
	)


## A landing while no grid stands (TerraBridge._follow_tiles, prepare): re-uploads the shared
## sparse layers of every tile `wl_rect` (derive samples) touches, as upload() does for a standing
## grid. Nothing when they follow another derive. Returns the layers uploaded.
static func follow_shared(wl_rect: Rect2i, derive: TerraDeriveFace) -> int:
	if not wl_rect.has_area() or not follows(derive):
		return 0
	var tx := derive.tiles_x()
	var ty := derive.tiles_y()
	var r := wl_rect.grow(1)
	var t0 := Vector2i(
		clampi(r.position.x / TILE, 0, tx - 1), clampi(r.position.y / TILE, 0, ty - 1)
	)
	var t1 := Vector2i(
		clampi((r.end.x - 1) / TILE, 0, tx - 1), clampi((r.end.y - 1) / TILE, 0, ty - 1)
	)
	var tiles := PackedInt32Array()
	for y in range(t0.y, t1.y + 1):
		for x in range(t0.x, t1.x + 1):
			tiles.append(y * tx + x)
	return _sync_shared_tiles(tiles, derive)


## The water's layers made at map load from `derive` (PainterWaterWarm) and the plants' global
## pointed at them while the give-way is off, so the first press refills them in place and sets no
## global texture.
static func prime(derive: TerraDeriveFace, painted: Material = null) -> void:
	if derive == null:
		return
	_fill_shared(derive)
	var mat := painted as ShaderMaterial
	if mat != null and mat.shader != null and mat.get_shader_parameter(LAYERS_UNIFORM) != _shared:
		mat.set_shader_parameter(LAYERS_UNIFORM, _shared)
		mat.set_shader_parameter(TILES_X_UNIFORM, derive.tiles_x())
	if _shared != _global_layers:
		RenderingServer.global_shader_parameter_set(PLANT_HIDE_TEX, _shared)
		_global_layers = _shared


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		_unit_meshes.clear()
		if not _handed:
			_set_plant_hide(false)


## Hands the plants' give-way over (TerraBridge.drop): the globals stay on this grid's layers,
## as they are now, after the grid is freed, until release_plants() or the next grid's attach.
func hand_plants() -> void:
	_handed = true
	_handed_layers = _layers


## True while a dropped grid's give-way is handed over (between the drop and the swap).
static func handed() -> bool:
	return _handed_layers != null


## Turns the plants' give-way off: the finished scatter has taken over (TerraBridge.hand_over,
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
## so the plants unfold from rest and settle (a quad ease-out starts at full speed). Pure.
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
	if _layers != _global_layers:
		RenderingServer.global_shader_parameter_set(PLANT_HIDE_TEX, _layers)
		_global_layers = _layers
	RenderingServer.global_shader_parameter_set(PLANT_HIDE, Vector4(o.x, o.z, per_m.x, per_m.y))
	_plant_b = Vector4(_tx, 1.0, _w, _h)
	RenderingServer.global_shader_parameter_set(PLANT_HIDE_B, _plant_b)


## Whether the layers as uploaded hold water at least ScatterHide.DEPTH_M deep at the derive sample
## nearest map point `at`: the plants' collapse rule (live_water_hide), asked on the CPU at the
## release (TerraBridge.drop).
func deep_at(at: Vector2) -> bool:
	return depth_at(at) >= ScatterHide.DEPTH_M


## The water's depth in the sparse layers as uploaded at the derive sample nearest map point `at`
## (0 off the grid or on any dry tile without an allocated layer).
func depth_at(at: Vector2) -> float:
	var s := Vector2i(((at - _origin) / _step).round())
	if s.x < 0 or s.y < 0 or s.x >= _w or s.y >= _h:
		return 0.0
	var t := s / TILE
	var img: Image = _wet_images.get(t.y * _tx + t.x, null)
	if img == null:
		return 0.0
	return img.get_pixel(s.x - t.x * TILE + 1, s.y - t.y * TILE + 1).g


## depth_at() for world point `p` (the painted trees' give-way: the shaders'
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


static func _image(derive: TerraDeriveFace, t: int) -> Image:
	var bytes: PackedByteArray = derive.tile_bytes(t, KIND_WATER)
	return Image.create_from_data(APRON, APRON, false, Image.FORMAT_RGF, bytes)


func _show(t: int, wet: bool, derive: TerraDeriveFace) -> void:
	if not wet:
		var dead: MeshInstance3D = _tiles.get(t, null)
		if dead != null:
			_tiles.erase(t)
			if dead.get_parent() == self:
				remove_child(dead)
			dead.free()
		return
	var slot := int(_shared_slots.get(t, 0))
	if slot <= 0:
		return
	if not _tiles.has(t):
		var node := _make_tile(t)
		if node == null:
			return
		_tiles[t] = node
	var tile: MeshInstance3D = _tiles[t]
	var i0 := (t % _tx) * TILE
	var j0 := (t / _tx) * TILE
	var i1 := mini(i0 + TILE, _w - 1)
	var j1 := mini(j0 + TILE, _h - 1)
	var x0 := _origin.x + i0 * _step.x
	var z0 := _origin.y + j0 * _step.y
	tile.visible = true
	tile.set_instance_shader_parameter(TILE_UNIFORM, Vector4(x0, z0, float(slot), 1.0))
	var span := derive.tile_range(t, 2)
	tile.custom_aabb = AABB(
		Vector3(x0, span.x - AABB_PAD_M, z0),
		Vector3((i1 - i0) * _step.x, span.y - span.x + 2.0 * AABB_PAD_M, (j1 - j0) * _step.y)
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


## Shared flat unit grid mesh for a wet tile spanning `dx x dz` derive samples (reused across all
## wet tiles of the same size; per-instance `wg_tile` provides map origin and sparse layer slot).
func _get_unit_mesh(dx: int, dz: int) -> ArrayMesh:
	var key := Vector2i(dx, dz)
	var cached: Variant = _unit_meshes.get(key, null)
	if cached != null:
		return cached as ArrayMesh
	var columns := dx / 2 + 1
	var rows := dz / 2 + 1
	var vcount := columns * rows
	var vertices := PackedVector3Array()
	var uvs := PackedVector2Array()
	var tile_uv := PackedVector2Array()
	vertices.resize(vcount)
	uvs.resize(vcount)
	tile_uv.resize(vcount)
	for row in rows:
		var lz := mini(row * 2, dz)
		var z_m := lz * _step.y
		var base := row * columns
		for column in columns:
			var lx := mini(column * 2, dx)
			var i := base + column
			vertices[i] = Vector3(lx * _step.x, 0.0, z_m)
			uvs[i] = Vector2(lx, lz)
	var indices := PackedInt32Array()
	indices.resize((columns - 1) * (rows - 1) * 6)
	var k := 0
	for row in rows - 1:
		var r0 := row * columns
		for column in columns - 1:
			var a := r0 + column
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
	_unit_meshes[key] = mesh
	return mesh


## Creates one sparse wet tile MeshInstance3D backed by the shared unit mesh; null for zero area.
func _make_tile(t: int) -> MeshInstance3D:
	var i0 := (t % _tx) * TILE
	var j0 := (t / _tx) * TILE
	var i1 := mini(i0 + TILE, _w - 1)
	var j1 := mini(j0 + TILE, _h - 1)
	if i1 <= i0 or j1 <= j0:
		return null
	var node := MeshInstance3D.new()
	node.name = "%s%d" % [TILE_PREFIX, t]
	node.mesh = _get_unit_mesh(i1 - i0, j1 - j0)
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.set_meta(Constants.BOUNDS_EXEMPT_META, true)
	add_child(node)
	if _painted:
		node.set_instance_shader_parameter(ON_UNIFORM, true)
	return node
