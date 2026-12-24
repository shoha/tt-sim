class_name PainterOcclusion
extends RefCounted

## The painted ground's contact occlusion (docs/history/painter_log.md "Grounding").
##
## The sun's shadow darkens the ground only along the sun's direction, so under a crown, round a
## trunk, a rock, a wall or a token's feet the ground would stay as bright as the open meadow and
## everything would read as set on top of the landscape. This host writes the footprints of what
## stands on the ground into a small field the painted ground shader reads with one fetch:
##   r  POOL, the broad shade under and round a crown, a bush, a rock, a house;
##   g  CORE, the tight seam at a trunk's foot, a rock's or a wall's base (a soil tone).
## The field is built on the CPU once per change (the painted trees' install, the scatter's
## applied cells, a structure added or removed, a ground edit), never per frame, at TEXEL_M a
## texel over the map's extent: each footprint is a coverage in [0, 1] whose 0.5 contour is the
## footprint's nominal edge (`cover`), the texels take the maximum. The shader thresholds it
## through the ground's own brush noise, so a pool is a flat stroke-edged shape in the ground's
## deeper shade, not a blur (the painter's ground is flat shapes with firm wandering edges).
## The pool shows ONLY where the ground is in shade: what stands on the ground shuts out the sky,
## not the sun, so the pool deepens each cast shadow at its root and the sunlit ground beside a
## trunk stays lit (a pool there, centered on the trunk while the shadow runs away from the sun,
## reads as a second light). The seam stays in the sun too, lighter, and the shader reads the field
## a little toward the sun so the seam leans to the shadow's side.
## Every pool follows its thing's own shape: a crown's disc, also for the
## trees the painter does not grow (acacia, palm, dead tree: scatter solids by their bark); a rock's
## or a log's rounded box; a building's own plan (PainterFootprint: its walls' feet, never its yard
## or its roof's overhang) as a rounded rectangle whose reach grows with its size and height. The
## yard's skirt and path (painter_yard_ground) read the field too, so the shade at a wall's foot
## shows through the wash laid over it.
## A scatter solid's footprint is each of its BODIES' own: a mesh of three stones is three islands
## (`islands`: stones side by side stay apart though their boxes overlap, only a body mostly inside
## another is part of it, `nested`), each with a seam and a pool no wider than itself
## (`solid_reach`), so a scatter of stones is small marks at the stones, not one oval three times
## the stones' size. A solid's footprint also carries the height of its foot (b, a: the foot's
## height times a weight, and the weight, one over its vertical reach), and the ground shows the
## mark only within that reach of the foot: the field is a plan view, and under stones at a
## cliff's edge the mark would run down the wall. A footprint too small for the field to hold
## (under half a texel) is not drawn at all: its cast shadow and its darker foot ground it.
## On an authored terrain only structures and tokens write into the field: every scatter body and
## a tree's trunk is a site (PainterSites, a dab of its own foot), and a crown and a bush leave
## nothing, grounded by their cast shadows. The pools and seams of trees, bushes and larger bodies
## are a GLB map's.
## Tokens are the only moving things: their feet discs go in a small uniform array refreshed
## when one moved (one pass over the token group a frame, no field rebuild).
## Base gradients (the second half of the look): a trunk, a rock or a log is a step darker over
## its lowest meter, so it grows out of the ground (`base_dark`, in the tree block-in and the
## selector), which the shaders take as a uniform.
##
## MANAGED BY: PainterSurfaces (painter/painter_surfaces.gd). Classic never loads this file.

## Meters a field texel covers on maps up to MAX_SIDE texels across (a stone's own mark is about
## half a meter across, which a half-meter texel cannot place or keep apart from its neighbor's).
## Larger maps (e.g. 512 m) scale texel_m up so the field never exceeds MAX_SIDE x MAX_SIDE.
const TEXEL_M := 0.25
const MAX_SIDE := 1024
## The field's channels: the pool, the seam, the foot's height times its weight, the weight.
const CHANNELS := 4
const POOL_CH := 0
const CORE_CH := 1
const FOOT_CH := 2
## A scatter solid's seam and pool reach (meters past its body): at most these, and at most
## SEAM_BODY and POOL_BODY of the body's narrower half, so a mark is never wider than its stone.
const SEAM_M := 0.22
const SEAM_BODY := 0.5
const POOL_BODY := 1.0
## Seconds of quiet before a changed map's field is rebuilt (growth installs trees every frame).
const REBUILD_DELAY_S := 0.3
## A change is baked whole, not by its dirty rects, when more than MAX_DIRTY footprints changed or
## their rects hold more than FULL_SHARE of the field (a level load, the trees' growth).
const MAX_DIRTY := 48
const FULL_SHARE := 0.3
## A footprint (a mark) is an Array of floats, sorted as such: its shape (DISC or BOX), a disc's
## channel, world x and z, a box's turn and half extents, the pool's reach (a disc's radius), the
## seam's reach, the corners' rounding and the foot (its height times its weight, the weight).
## A small stone is no footprint (PainterSites has the model): a mark
## its size is a texel or two of this field, so it is a SITE instead, a few flat triangles on the
## ground under it (PainterDabs, synced after every rebuild of the field).
const DISC := 0.0
const BOX := 1.0
## Maximum tracked tokens in the O(1) spatial tile grid (1-based index stored in RGBA8 bytes).
const MAX_TOKENS := 255
## Legacy uniform-array capacity kept for PainterGrassMarks and non-grid fallback.
const LEGACY_MAX_TOKENS := 32
## Tile size (meters) and slot count per tile of the spatial token index grid (`tok_grid`, stored
## as 2 adjacent RGBA8 texels per tile so texture width is 2 * gw).
const TOK_TILE_M := 2.0
const TOK_SLOTS := 8
const TOK_GRID_MAX_DIM := 256
## Meters of empty field kept round the map's extent. The shader samples the field with a clamped
## edge, so a footprint cut by the field's last row (a tree near the map's edge) would be repeated
## outward as a thin dark streak running off the map; the margin holds
## every footprint whole (a big crown's disc reaches about 4 m) and leaves the edge row empty.
const EDGE_PAD_M := 8.0
## A scatter solid taller than this (meters) and than TREE_SLENDER of its crown's half width is a
## tree (a dead tree carries no leaf surface to tell it by): a crown's disc, not a box.
const TREE_M := 2.0
const TREE_SLENDER := 1.6
## The seam at a building's walls (meters past them): 0.3 reads as nothing at zoom 16 through the
## yard's wash.
const WALL_SEAM_M := 0.45
## A trunk's seam: TRUNK_SEAM_M plus TRUNK_SEAM_K of the tree's height (meters, its nominal
## radius). It shows in the sun too, so it is a small dab at the foot; at 0.55 m + 5 % it is a
## meter-wide disc that reads as a gray plate beside the trunk.
const TRUNK_SEAM_M := 0.3
const TRUNK_SEAM_K := 0.025
## A tree whose trunk is not known (PainterTreePack's "foot", PainterBodies.trunk_of) takes
## TRUNK_SHARE of its height as its trunk's radius.
const TRUNK_SHARE := 0.025
## Large canopy macro-AO shade domes on authored terrain (POOL_CH only, reduced weight so the
## ground shader's brush threshold breaks the dome softly; small trees and bushes keep none).
const CANOPY_POOL_MIN_HALF_M := 1.5
const CANOPY_POOL_MIN_HEIGHT_M := 4.0
const CANOPY_POOL_RADIUS_SCALE := 0.72
const CANOPY_POOL_MAX_RADIUS_M := 4.2
const CANOPY_POOL_WEIGHT := 0.62
## The yard's ground (PainterBuildings' stand-in of `dressing_ground`), which reads the pool too.
const YARD_KEY := "dressing_ground"
## The sheet's numbers read here (all DEFAULT_NUMBERS).
const POOL := "occ-pool"
const CORE := "occ-core"
const DARK := "occ-dark"
const SOIL := "occ-soil"
const COOL := "occ-cool"
const SHADE := "occ-shade"
const BASE := "base-dark"
const TOKEN_CONTACT := "pool-token-contact"
const TOKEN_CAST := "pool-token-cast"
const TOKEN_SEAT := "token-seat"

## Whether every scatter body is a site (PainterSites.site_radius: a dab from its own foot, nothing
## in the field). Set by rebuild(): true on an authored terrain, false on a GLB map.
var all_sites := false
## Which of the two looks is on (the comparison probe switches them; both on is the shipped one).
var ground_on := true
var base_on := true
## World meters per texel of the current field (`TEXEL_M` on maps up to 240 m, scaled at 512 m).
var texel_m := TEXEL_M

var _surfaces: PainterSurfaces = null
var _map: Node3D = null
var _origin := Vector2.ZERO
var _size := Vector2i.ZERO
var _tex: ImageTexture = null
var _queued := false
var _tokens := PackedVector4Array()
## The tokens' cast shadows under the pools (PoolTokenShadows), in _tokens' order.
var _casts := PackedVector4Array()
## The tokens' bodies on the floor (PoolTokenShadows.body_of), in _tokens' order.
var _tok_bodies := PackedVector4Array()
var _tok_grid_tex: ImageTexture = null
var _tok_data_tex: ImageTexture = null
var _token_bounds: Dictionary = {}
var _watching := false
var _numbers: Dictionary = {}
var _count := 0
## A scatter mesh's bodies (islands()), by the mesh's instance id.
var _bodies: Dictionary = {}
## A scatter mesh's triangles and its small bodies' plan sections (_feet_of), by the same id.
var _soups: Dictionary = {}
var _feet: Dictionary = {}
## A scatter tree mesh's trunk (trunk_of), by the mesh's instance id.
var _trunks: Dictionary = {}
## The field's floats (CHANNELS a texel), the sorted marks it was baked from, and the texel window
## the rasterizers may write (the whole field, or one dirty rect).
var _data := PackedFloat32Array()
var _marks: Array = []
var _win := Rect2i()
## The small stones' dabs (their meshes) and the sites the last rebuild found.
var _dabs := PainterDabs.new()
var _site_count := 0
## A scatter multimesh's marks by its node's id: [its transform, its buffer, its mesh's id, its
## marks, its footprints, its sites]. A multimesh nothing moved in is not walked again.
var _held: Dictionary = {}
## The last rebuild (stats()).
var _last: Dictionary = {}


## Starts following `map` for `surfaces` (a PainterSurfaces); `numbers` is read by retone().
func bind(surfaces: PainterSurfaces, map: Node3D) -> void:
	_surfaces = surfaces
	_map = map
	_watch()
	queue()


## Forgets the map and clears the ground's field and tokens.
func release() -> void:
	_map = null
	_tex = null
	_tokens = PackedVector4Array()
	_casts = PackedVector4Array()
	_tok_bodies = PackedVector4Array()
	_tok_grid_tex = null
	_tok_data_tex = null
	_token_bounds.clear()
	_bodies.clear()
	_soups.clear()
	_feet.clear()
	_trunks.clear()
	_held.clear()
	_marks = []
	_data = PackedFloat32Array()
	_site_count = 0
	_dabs.clear()
	_clear_ground()
	_surfaces = null


## The number of footprints in the last field (tests and the notes).
func footprints() -> int:
	return _count


## The small stones' dabs (tests and the probes).
func dabs() -> PainterDabs:
	return _dabs


## An edit of the terrain's samples in `rect` (none: a new terrain): the dabs standing there are
## laid on the ground again at the next rebuild.
func ground_edited(rect: Rect2i) -> void:
	_dabs.mark(rect)


## The last rebuild (tests, the notes and the edit-cost probe): `texels` rewritten (0: no footprint
## had moved, nothing was baked or uploaded), `whole` (a full bake), `marks`, and the milliseconds
## of its three parts, `collect_ms`, `bake_ms` and `upload_ms`.
func stats() -> Dictionary:
	return _last


## Whether a rebuild is asked for and has not run yet (the field and the dabs may lag the map).
## Read by tests and the net scenarios.
func is_queued() -> bool:
	return _queued


## Asks for a rebuild of the field after REBUILD_DELAY_S of quiet.
func queue() -> void:
	if _queued or _map == null:
		return
	_queued = true
	var tree := Engine.get_main_loop() as SceneTree
	tree.create_timer(REBUILD_DELAY_S).timeout.connect(rebuild)


## Sets the look's tones from the sheet (the mood's numbers at the sun's height).
func retone(sheet: Dictionary, mood: String, elevation: float) -> void:
	_numbers.clear()
	for key: String in [
		POOL, CORE, DARK, SOIL, COOL, SHADE, BASE, TOKEN_CONTACT, TOKEN_CAST, TOKEN_SEAT
	]:
		_numbers[key] = PainterSheet.number(sheet, mood, key, elevation)
	_apply()


## Switches the ground look and the base gradients (the comparison sheet's modes).
func set_mode(ground: bool, base: bool) -> void:
	ground_on = ground
	base_on = base
	_apply()


func _apply() -> void:
	if _surfaces == null or _numbers.is_empty():
		return
	var cool: float = _numbers[COOL]
	var tint := Vector4(1.0 - cool, 1.0, 1.0 - cool * 0.35, _numbers[SHADE])
	var gk := 1.0 if ground_on else 0.0
	var tk := 1.0 if (ground_on or base_on) else 0.0
	var k := Vector4(
		float(_numbers[POOL]) * gk, float(_numbers[CORE]) * gk, _numbers[DARK], _numbers[SOIL]
	)
	for material: ShaderMaterial in _surfaces.ground_materials():
		material.set_shader_parameter(&"occ_k", k)
		material.set_shader_parameter(&"occ_tint", tint)
		var ring := Vector2(float(_numbers[CORE]), float(_numbers[POOL])) * tk
		material.set_shader_parameter(&"tok_k", ring)
		material.set_shader_parameter(
			&"tok_pool", Vector2(_numbers[TOKEN_CONTACT], _numbers[TOKEN_CAST])
		)
		material.set_shader_parameter(&"tok_seat", float(_numbers[TOKEN_SEAT]))
	var yard := _yard_material()
	if yard != null:
		yard.set_shader_parameter(&"occ_k", k)
		yard.set_shader_parameter(&"occ_tint", tint)
	var base := float(_numbers[BASE]) * (1.0 if base_on else 0.0)
	for material: ShaderMaterial in _surfaces.base_materials():
		material.set_shader_parameter(&"base_dark", base)


func _clear_ground() -> void:
	if _surfaces == null:
		return
	var zero := PackedVector4Array()
	zero.resize(LEGACY_MAX_TOKENS)
	for material: ShaderMaterial in _surfaces.ground_materials():
		material.set_shader_parameter(&"occ_present", false)
		material.set_shader_parameter(&"tok_n", 0)
		material.set_shader_parameter(&"tok", zero)
		material.set_shader_parameter(&"tok_cast", zero)
		material.set_shader_parameter(&"tok_body", zero)
		material.set_shader_parameter(&"tok_grid_present", false)
		material.set_shader_parameter(&"tok_grid", null)
		material.set_shader_parameter(&"tok_data", null)
	var yard := _yard_material()
	if yard != null:
		yard.set_shader_parameter(&"occ_present", false)
	for material: ShaderMaterial in _surfaces.base_materials():
		material.set_shader_parameter(&"base_dark", 0.0)


## The yard ground's stand-in (one shared by every structure), null before a yard was painted.
func _yard_material() -> ShaderMaterial:
	var holder: PainterBuildings = _surfaces.buildings() if _surfaces != null else null
	if holder == null:
		return null
	return holder.material_of(YARD_KEY)


# ---------------------------------------------------------------- the field


## Brings the field up to date with the map's trees, scatter solids and structures, and hands it
## to the ground, in three parts. The footprints are collected as marks (a scatter multimesh that
## nothing moved in is not walked again). The marks are compared with the last bake's (`update`):
## when none moved nothing is baked or uploaded, when a few moved only their rects are baked, and
## otherwise (a level load, the trees' growth) the whole field. A changed field is uploaded. The
## small stones found on the way (the sites) go to their dabs (PainterDabs.sync: the new ones and
## those on edited ground are built). Pure CPU, GDScript, debounced (REBUILD_DELAY_S), never per
## frame; docs/history/painter_log.md "Grounding" has the measured cost of each kind of edit.
func rebuild() -> void:
	_queued = false
	if _map == null or _surfaces == null:
		return
	var extent := _surfaces.map_extent()
	if extent.x <= 0.0 or extent.y <= 0.0:
		return
	var t0 := Time.get_ticks_usec()
	var step := field_step(extent)
	var layout := field_layout(extent)
	_follow_pools(layout, step)
	_count = 0
	var marks: Array = []
	var sites: Array = []
	var terrain := _map.get_node_or_null(^"AuthoredTerrain") as AuthoredTerrain
	if all_sites != (terrain != null):
		all_sites = terrain != null
		_held.clear()
	_add_trees(marks, sites)
	_add_solids(marks, sites)
	_add_structures(marks)
	var t1 := Time.get_ticks_usec()
	var size := Vector2i(roundi(layout.size.x), roundi(layout.size.y))
	var texels := update(layout.position, size, marks, step)
	var t2 := Time.get_ticks_usec()
	if texels > 0 or _tex == null:
		_upload()
	_hand_over()
	_apply()
	var t3 := Time.get_ticks_usec()
	_site_count = sites.size()
	var built := _dabs.sync(_map, terrain, _surfaces.dab_material(), sites)
	_last = {
		"run": int(_last.get("run", 0)) + 1,
		"texels": texels,
		"whole": texels == size.x * size.y,
		"marks": marks.size(),
		"sites": _site_count,
		"dabs_built": built,
		"collect_ms": (t1 - t0) / 1000.0,
		"bake_ms": (t2 - t1) / 1000.0,
		"upload_ms": (t3 - t2) / 1000.0,
		"dabs_ms": (Time.get_ticks_usec() - t3) / 1000.0,
		"dabs_parts": _dabs.parts,
	}
	# A scatter instance growing in, shrinking or sinking away moves in its own node, and nothing
	# asks for a rebuild when it stops: this one read it mid-motion (a rock's foot half under the
	# ground), so the next, REBUILD_DELAY_S on, reads it again, until nothing moves.
	if _scatter_moving():
		queue()


## Points the shared light pools (LightPoolField) at this map: the contact field's rect, and its
## walls and structures as what stops a pool (collected only when the pools have sources). The
## shared field outlives a map, so the callable holds weak references: a lambda that captured the
## nodes themselves errors when called after they are freed, whatever it checks inside.
func _follow_pools(layout: Rect2, step: float = TEXEL_M) -> void:
	var map_ref: WeakRef = weakref(_map)
	var holder := _surfaces.buildings()
	var structures: Node = holder._structures if holder != null else null
	var structures_ref: WeakRef = weakref(structures) if structures != null else null
	LightPoolField.shared().set_map(
		Rect2(layout.position, layout.size * step),
		func() -> Array[PackedVector2Array]:
			var map := map_ref.get_ref() as Node3D
			if map == null:
				return [] as Array[PackedVector2Array]
			var held: Node = structures_ref.get_ref() as Node if structures_ref != null else null
			return LightPoolOccluders.of_map(map, held)
	)


## Whether any scatter instance is in a grow-in or a shrink-out (ScatterShrink) now.
func _scatter_moving() -> bool:
	if ScatterShrink.running > 0:
		return true
	for scatter: Node in _surfaces.scatters():
		if is_instance_valid(scatter) and scatter.has_method("is_growing") and scatter.is_growing():
			return true
	return false


## Bakes `marks` into the field laid out at `origin`, `size` texels across, and returns the texels
## it rewrote: none when no mark moved since the last bake, the rects of the marks that did when
## they are few, the whole field when its layout changed or too much did. The marks are sorted
## first and a texel is one function of the marks that cover it, taken in that order, so a partial
## bake equals a whole one bit for bit and the order the footprints were collected in is nothing.
func update(origin: Vector2, size: Vector2i, marks: Array, step: float = TEXEL_M) -> int:
	marks.sort()
	var eff_step := maxf(step, TEXEL_M)
	var whole := (
		origin != _origin
		or size != _size
		or not is_equal_approx(eff_step, texel_m)
		or _data.size() != size.x * size.y * CHANNELS
	)
	var dirty: Array[Rect2i] = []
	if not whole:
		if marks == _marks:
			return 0
		dirty = _changed(marks)
		var area := 0
		for rect: Rect2i in dirty:
			area += rect.get_area()
		whole = area > FULL_SHARE * size.x * size.y
	lay_out(origin, size, eff_step)
	_marks = marks
	if whole:
		_data = PackedFloat32Array()
		_data.resize(size.x * size.y * CHANNELS)
		_data.fill(0.0)
		for mark: Array in marks:
			_draw(_data, mark)
		return size.x * size.y
	var texels := 0
	for rect: Rect2i in dirty:
		_win = rect
		_wipe(rect)
		# The marks that may reach the rect, by a bound no smaller than their own (the rasterizers
		# keep to the window).
		var lo := _origin + Vector2(rect.position) * texel_m
		var hi := _origin + Vector2(rect.end) * texel_m
		for mark: Array in marks:
			var x: float = mark[2]
			var z: float = mark[3]
			var reach: float = mark[5] + mark[6] + 1.5 * maxf(mark[7], mark[8]) + texel_m
			if x + reach < lo.x or x - reach > hi.x or z + reach < lo.y or z - reach > hi.y:
				continue
			_draw(_data, mark)
		texels += rect.get_area()
	_win = Rect2i(Vector2i.ZERO, size)
	return texels


## Lays the field out: its first texel's corner (world x, z), its size in texels, its world step
## per texel, and the whole of it open to the rasterizers.
func lay_out(origin: Vector2, size: Vector2i, step: float = TEXEL_M) -> void:
	_origin = origin
	_size = size
	texel_m = maxf(step, TEXEL_M)
	_win = Rect2i(Vector2i.ZERO, size)


## A disc's mark: channel `ch`, nominal radius `r` (meters) at world (x, z), optional peak
## coverage `weight` in (0, 1] (stored in slot 9; 0 or 1 means full coverage).
static func disc(ch: int, x: float, z: float, r: float, weight := 1.0) -> Array:
	return [DISC, float(ch), x, z, 0.0, 0.0, 0.0, r, 0.0, clampf(weight, 0.0, 1.0), 0.0, 0.0]


## A box's mark: half extents `half` in its own x and z, turned by `yaw` about +y at world (x, z),
## its corners rounded by `corner` meters, grown by `reach` (x the pool's, y the seam's, a negative
## one for none), with its `foot` (the foot's height times its weight, the weight; zero for none).
static func box(
	x: float,
	z: float,
	yaw: float,
	half: Vector2,
	reach: Vector2,
	corner: float,
	foot := Vector2.ZERO
) -> Array:
	return [BOX, 0.0, x, z, yaw, half.x, half.y, reach.x, reach.y, corner, foot.x, foot.y]


## The texel rects of the marks that `marks` adds to or drops from the last bake's, joined where
## they meet; the whole field when more than MAX_DIRTY changed.
func _changed(marks: Array) -> Array[Rect2i]:
	var before := {}
	for mark: Array in _marks:
		before[mark] = true
	var after := {}
	var rects: Array[Rect2i] = []
	for mark: Array in marks:
		after[mark] = true
		if not before.has(mark):
			rects.append(_span(mark))
	for mark: Array in _marks:
		if not after.has(mark):
			rects.append(_span(mark))
	if rects.size() > MAX_DIRTY:
		return [Rect2i(Vector2i.ZERO, _size)]
	return joined(rects)


## `rects` with every two that meet made one, and those without area dropped.
static func joined(rects: Array[Rect2i]) -> Array[Rect2i]:
	var out: Array[Rect2i] = []
	for rect: Rect2i in rects:
		if not rect.has_area():
			continue
		var grown := rect
		var k := out.size() - 1
		while k >= 0:
			if out[k].intersects(grown):
				grown = grown.merge(out[k])
				out.remove_at(k)
				k = out.size()
			k -= 1
		out.append(grown)
	return out


## The field's texels a mark may write (a rect without area: none).
func _span(mark: Array) -> Rect2i:
	if mark[0] == DISC:
		var r: float = mark[7]
		return _texels(mark[2], mark[3], r + soft(r, texel_m), r + soft(r, texel_m))
	return _box_span(
		mark[2],
		mark[3],
		mark[4],
		Vector2(mark[5], mark[6]),
		far_of(Vector2(mark[7], mark[8]), texel_m)
	)


## Writes a mark into `data` (the window's texels of it).
func _draw(data: PackedFloat32Array, mark: Array) -> void:
	if mark[0] == DISC:
		var weight: float = mark[9] if mark[9] > 0.0 else 1.0
		_disc(data, int(mark[1]), mark[2], mark[3], mark[7], weight)
	else:
		_boxes(
			data,
			mark[2],
			mark[3],
			mark[4],
			Vector2(mark[5], mark[6]),
			Vector2(mark[7], mark[8]),
			mark[9],
			Vector2(mark[10], mark[11])
		)


func _wipe(rect: Rect2i) -> void:
	var count := rect.size.x * CHANNELS
	for j in range(rect.position.y, rect.end.y):
		var at := (j * _size.x + rect.position.x) * CHANNELS
		for k in count:
			_data[at + k] = 0.0


## The field as a texture: floats as written, then half floats (one native pass each).
func _upload() -> void:
	var image := Image.create_from_data(
		_size.x, _size.y, false, Image.FORMAT_RGBAF, _data.to_byte_array()
	)
	image.convert(Image.FORMAT_RGBAH)
	if _tex == null or _tex.get_size() != Vector2(_size) or _tex.get_format() != image.get_format():
		_tex = ImageTexture.create_from_image(image)
	else:
		_tex.update(image)


## Hands the field to the ground's materials and the yard's (also one made since the last bake).
func _hand_over() -> void:
	var targets := _surfaces.ground_materials()
	var yard := _yard_material()
	if yard != null:
		targets.append(yard)
	for material: ShaderMaterial in targets:
		material.set_shader_parameter(&"occ_map", _tex)
		material.set_shader_parameter(&"occ_origin", _origin)
		material.set_shader_parameter(&"occ_step", texel_m)
		material.set_shader_parameter(&"occ_present", true)


## World meters per field texel for a map `extent` meters across: `TEXEL_M` up to `MAX_SIDE`
## texels per axis, scaling smoothly above so 512 m maps stay capped at `MAX_SIDE x MAX_SIDE`.
static func field_step(extent: Vector2) -> float:
	var pad := Vector2(EDGE_PAD_M, EDGE_PAD_M)
	var span := extent + pad * 2.0
	return maxf(TEXEL_M, maxf(span.x, span.y) / float(MAX_SIDE))


## The field's layout for a map `extent` meters across: position the world (x, z) of its first
## texel's corner, size its width and height in texels (the extent plus EDGE_PAD_M on every side,
## capped at MAX_SIDE per axis via field_step()).
static func field_layout(extent: Vector2) -> Rect2:
	var pad := Vector2(EDGE_PAD_M, EDGE_PAD_M)
	var span := extent + pad * 2.0
	var step := field_step(extent)
	var cells := Vector2(
		mini(ceili(span.x / step - 1e-4), MAX_SIDE), mini(ceili(span.y / step - 1e-4), MAX_SIDE)
	)
	return Rect2(-extent * 0.5 - pad, cells)


## The painted trees and bushes: a pool under the crown's projection (center halfway from the
## trunk to the crown's middle), and the trunk's foot (a site on an authored terrain, `_tree`).
## A bush is `_bush`: nothing on an authored terrain.
func _add_trees(marks: Array, sites: Array) -> void:
	var host := _surfaces.trees()
	if host == null:
		return
	var trees: Dictionary = host.trees
	for key: Vector3i in trees:
		var t: Dictionary = trees[key]
		var p: Vector3 = t["pos"]
		var basis: Basis = t.get("basis", Basis.IDENTITY)
		var inst_scale := basis.x.length()
		var box: AABB = (t["d"] as Dictionary)["aabb"]
		var half := maxf(box.size.x, box.size.z) * 0.5 * inst_scale
		var mid := basis * box.get_center()
		_count += 1
		if bool(t["bush"]):
			_bush(marks, p.x + mid.x, p.z + mid.z, half)
			continue
		# The trunk's foot and radius from the stem's first point (PainterTreePack's "foot").
		var foot: Vector3 = (t["d"] as Dictionary).get("foot", Vector3.ZERO)
		var foot_off := basis * Vector3(foot.x, 0.0, foot.y)
		_tree(
			marks,
			sites,
			Vector3(p.x + foot_off.x, p.y, p.z + foot_off.z),
			Vector3(p.x + mid.x, p.y, p.z + mid.z),
			half,
			box.size.y * inst_scale,
			foot.z * inst_scale
		)


## Rocks, logs and stumps of the scatter: each body of the mesh (`islands`) a box rounded by its
## narrower half (a stone round, a log a capsule), a pool round it and a seam at its foot, neither
## wider than the body (`solid_reach`), shown only near the height of its foot. A tree the painter
## does not grow (its mesh carries a leaf surface beside its bark, or it is tall and slender:
## TREE_M) gets a crown's disc.
func _add_solids(marks: Array, sites: Array) -> void:
	var meshes := _surfaces.solid_meshes()
	var held := {}
	if not meshes.is_empty():
		for scatter: Node in _surfaces.scatters():
			if not is_instance_valid(scatter):
				continue
			for node: Node in scatter.find_children("*", "MultiMeshInstance3D", true, false):
				var mm := (node as MultiMeshInstance3D).multimesh
				if mm == null or mm.mesh == null or not meshes.has(mm.mesh.get_instance_id()):
					continue
				# The multimesh's marks as they were, unless it moved or its instances did.
				var id := mm.mesh.get_instance_id()
				var to_world := (node as Node3D).global_transform
				var buffer := mm.buffer
				var was: Array = _held.get(node.get_instance_id(), [])
				if was.is_empty() or was[0] != to_world or was[1] != buffer or was[2] != id:
					var own_sites: Array = []
					var own := _solids_of(mm, to_world, bool(meshes[id]), own_sites)
					was = [to_world, buffer, id, own, mm.instance_count, own_sites]
				held[node.get_instance_id()] = was
				marks.append_array(was[3])
				sites.append_array(was[5])
				_count += int(was[4])
	_held = held


## The marks of one scatter multimesh whose node stands at `to_world`; its small stones go to
## `sites` (PainterSites.site()).
func _solids_of(mm: MultiMesh, to_world: Transform3D, leafy: bool, sites: Array) -> Array:
	var out: Array = []
	var id := mm.mesh.get_instance_id()
	var box := mm.mesh.get_aabb()
	if not _bodies.has(id):
		_bodies[id] = PainterBodies.islands(mm.mesh)
	var bodies: Array[AABB] = _bodies[id]
	for i in mm.instance_count:
		var xf := to_world * mm.get_instance_transform(i)
		var scale := Vector3(xf.basis.x.length(), xf.basis.y.length(), xf.basis.z.length())
		var whole := Vector2(box.size.x * scale.x, box.size.z * scale.z) * 0.5
		var height := box.size.y * scale.y
		if leafy or (height > TREE_M and height > TREE_SLENDER * maxf(whole.x, whole.y)):
			if not _trunks.has(id):
				_trunks[id] = PainterBodies.trunk_of(mm.mesh)
			var ring: Vector3 = _trunks[id]
			var at := xf * Vector3(ring.x, box.position.y, ring.y)
			var r := ring.z * sqrt(scale.x * scale.z)
			_tree(out, sites, at, xf * box.get_center(), maxf(whole.x, whole.y), height, r)
			continue
		var yaw := atan2(xf.basis.x.z, xf.basis.x.x)
		var upright := xf.basis.y.y > 0.98 * scale.y
		for b in bodies.size():
			var body := bodies[b]
			var half3 := body.size * scale * 0.5
			var foot := PackedFloat32Array()
			if PainterSites.site_radius(Vector2(half3.x, half3.z), all_sites) > 0.0:
				foot = _feet_of(mm.mesh, b, body)
			_solid(
				out,
				sites,
				xf * body.get_center(),
				yaw,
				half3,
				foot,
				Vector2(sqrt(scale.x * scale.z), 1.0 if upright else 0.0)
			)
	return out


## The plan sections of body `b` (`body`, one of islands()) of a scatter mesh (PainterSites.feet),
## made the first time a stone that small is seen: the mesh's triangles whose middle lies in the
## body's box, cut at a few heights.
func _feet_of(mesh: Mesh, b: int, body: AABB) -> PackedFloat32Array:
	var id := mesh.get_instance_id()
	if not _feet.has(id):
		_feet[id] = {}
	var known: Dictionary = _feet[id]
	if known.has(b):
		return known[b]
	if not _soups.has(id):
		_soups[id] = PainterBodies.soup(mesh)
	var soup: PackedVector3Array = _soups[id]
	var inside := body.grow(0.01)
	var own := PackedVector3Array()
	for t in range(0, soup.size() - 2, 3):
		if inside.has_point((soup[t] + soup[t + 1] + soup[t + 2]) / 3.0):
			own.append(soup[t])
			own.append(soup[t + 1])
			own.append(soup[t + 2])
	known[b] = PainterSites.feet(own, body)
	return known[b]


## One body of a scatter solid: its middle `c` (world), its turn and its half size (meters). On an
## authored terrain a body is no mark in the field: it goes to `sites`, with its measured foot
## when `sections` holds its body's (PainterSites.feet; `stand` is then its plan scale and 1 for an
## upright one). On a GLB map only a small stone does; a larger body keeps its box in the field.
func _solid(
	marks: Array,
	sites: Array,
	c: Vector3,
	yaw: float,
	half3: Vector3,
	sections := PackedFloat32Array(),
	stand := Vector2.ONE
) -> void:
	var half := Vector2(half3.x, half3.z)
	var corner := minf(half.x, half.y)
	if all_sites or PainterSites.holds(half):
		# Its own mark, as geometry (PainterDabs), from its own foot.
		var r := PainterSites.site_radius(half, all_sites)
		if r > 0.0:
			var plain := PainterSites.site(c.x, c.z, r, c.y - 0.5 * half3.y, half3.y)
			if sections.is_empty():
				sites.append(plain)
			else:
				sites.append(
					PainterSites.measured(plain, half3.y, yaw, stand.x, stand.y > 0.5, sections)
				)
		return
	var reach := solid_reach(half)
	if corner + reach.x < 0.5 * TEXEL_M:
		return
	# The ground a bedded stone stands on lies between its underside and about its middle: the
	# mark shows within half the body's height and its seam's reach of that. (With the body's
	# width added it would still run half a meter down the wall under stones on a ledge.)
	var up := 0.5 * half3.y + reach.x
	var foot := Vector2((c.y - 0.5 * half3.y) / up, 1.0 / up)
	marks.append(box(c.x, c.z, yaw, half, Vector2(reach.y, reach.x), corner, foot))


## A scatter solid's reaches (meters past a body of half size `half`): x the seam's, y the pool's.
## Each is its old fixed reach, capped by the body's narrower half, so a boulder keeps its seam
## and a small stone's mark is about the stone's size.
static func solid_reach(half: Vector2) -> Vector2:
	var corner := minf(half.x, half.y)
	return Vector2(
		minf(SEAM_M, SEAM_BODY * corner), minf(0.45 + 0.35 * half.length(), POOL_BODY * corner)
	)


## A tree, as the painted trees' (_add_trees), its trunk's foot at `foot` of radius `trunk_r`
## (meters; 0 when unknown), its crown's middle at `crown`. On an authored terrain the foot is a
## site under the one contact rule (PainterSites.trunk: the trunk's disc grown by a sliver, a third
## of it away from the sun) and the tree writes NOTHING into the field: the cast shadow grounds
## the tree, and a crown pool would show only as a deeper oval inside the shade, detached from the
## trunk under a low sun. On a GLB map, which has no heightfield to lay a dab on, it keeps the
## field's pool (a disc under the crown's projection, centered halfway from the foot to the
## crown's middle) and the seam disc at the foot.
func _tree(
	marks: Array,
	sites: Array,
	foot: Vector3,
	crown: Vector3,
	half: float,
	height: float,
	trunk_r: float
) -> void:
	if all_sites:
		var r := trunk_r if trunk_r > 0.0 else TRUNK_SHARE * height
		sites.append(PainterSites.trunk(foot.x, foot.z, r, foot.y))
		if half >= CANOPY_POOL_MIN_HALF_M and height >= CANOPY_POOL_MIN_HEIGHT_M:
			var dome_r := minf(half * CANOPY_POOL_RADIUS_SCALE + 0.35, CANOPY_POOL_MAX_RADIUS_M)
			marks.append(
				disc(
					POOL_CH,
					(foot.x + crown.x) * 0.5,
					(foot.z + crown.z) * 0.5,
					dome_r,
					CANOPY_POOL_WEIGHT
				)
			)
		return
	marks.append(
		disc(POOL_CH, (foot.x + crown.x) * 0.5, (foot.z + crown.z) * 0.5, half * 0.5 + 0.5)
	)
	marks.append(disc(CORE_CH, foot.x, foot.z, trunk_seam(height)))


## A painted bush whose plan's middle is at world (x, z), `half` meters across its wider half. On an
## authored terrain it writes NOTHING into the field and is no site (a pool, its own disc grown a
## third, would read as a ring round the bush in its shade, and the bush has no stem to mark; its
## own cast shadow grounds it, as a boulder's and a tree's do). On a GLB map
## it keeps that pool and a seam disc just inside its plan.
func _bush(marks: Array, x: float, z: float, half: float) -> void:
	if all_sites:
		return
	marks.append(disc(POOL_CH, x, z, half * 1.35))
	marks.append(disc(CORE_CH, x, z, half * 0.95))


## The nominal radius (meters) of the seam at the foot of a trunk `height` meters tall.
static func trunk_seam(height: float) -> float:
	return TRUNK_SEAM_M + TRUNK_SEAM_K * height


## Structures: each one's own plan (PainterFootprint: its walls' feet, a rounded rectangle), a pool
## reaching a little past its walls (more for a larger, taller one) and a seam at them.
func _add_structures(marks: Array) -> void:
	var holder := _surfaces.buildings()
	if holder == null:
		return
	var structures := holder._structures
	if structures == null or not is_instance_valid(structures):
		return
	for child: Node in structures.get_children():
		var root := child as Node3D
		if root == null or not root.is_inside_tree():
			continue
		var plan := PainterFootprint.of_structure(root)
		if plan.is_empty():
			continue
		var c: Vector2 = plan["center"]
		var half: Vector2 = plan["half"]
		var yaw: float = plan["yaw"]
		var corner: float = plan["corner"]
		var reach := PainterFootprint.reach(half, float(plan["height"]), String(root.name))
		_count += 1
		marks.append(box(c.x, c.y, yaw, half, Vector2(reach, WALL_SEAM_M), corner))


## Half the width (meters) of the band a footprint of `reach` falls off over: 0.45 of the reach,
## and at least half a texel, so a small mark's edge is still held by the field.
static func soft(reach: float, step: float = TEXEL_M) -> float:
	return maxf(0.45 * reach, 0.5 * step)


## The coverage `d` meters from a footprint whose nominal reach is `reach`: 1 inside, 0.5 at the
## reach, 0 past the band (`soft`).
static func cover(d: float, reach: float, step: float = TEXEL_M) -> float:
	var band := soft(reach, step)
	return 1.0 - smoothstep(reach - band, reach + band, d)


## The further edge (meters past the body) of a box's two bands (`reach`: x the pool's, y the
## seam's, a negative one has none).
static func far_of(reach: Vector2, step: float = TEXEL_M) -> float:
	var far := -INF
	if reach.x >= 0.0:
		far = reach.x + soft(reach.x, step)
	if reach.y >= 0.0:
		far = maxf(far, reach.y + soft(reach.y, step))
	return far


## The field's texels within `ex` and `ez` meters of world (x, z); a rect without area for none.
func _texels(x: float, z: float, ex: float, ez: float) -> Rect2i:
	var i0 := maxi(0, floori((x - ex - _origin.x) / texel_m))
	var i1 := mini(_size.x - 1, floori((x + ex - _origin.x) / texel_m))
	var j0 := maxi(0, floori((z - ez - _origin.y) / texel_m))
	var j1 := mini(_size.y - 1, floori((z + ez - _origin.y) / texel_m))
	return Rect2i(i0, j0, maxi(i1 - i0 + 1, 0), maxi(j1 - j0 + 1, 0))


## The texels of a box turned by `yaw` whose bands end `far` meters past it: its own extent along
## the world's axes, grown by that.
func _box_span(x: float, z: float, yaw: float, half: Vector2, far: float) -> Rect2i:
	var cs := absf(cos(yaw))
	var sn := absf(sin(yaw))
	return _texels(x, z, cs * half.x + sn * half.y + far, sn * half.x + cs * half.y + far)


## Writes a disc of nominal radius `r` (meters) at world (x, z) into channel `ch` of `data`
## (CHANNELS floats a texel) scaled by peak `weight`, keeping the maximum, inside the window.
func _disc(data: PackedFloat32Array, ch: int, x: float, z: float, r: float, weight := 1.0) -> void:
	var band := soft(r, texel_m)
	var reach := r + band
	var span := _texels(x, z, reach, reach).intersection(_win)
	var i0 := span.position.x
	var i1 := span.end.x - 1
	var j0 := span.position.y
	var j1 := span.end.y - 1
	var full := maxf(r - band, 0.0)
	var full2 := full * full
	var reach2 := reach * reach
	for j in range(j0, j1 + 1):
		var dz := _origin.y + (j + 0.5) * texel_m - z
		var row := j * _size.x
		for i in range(i0, i1 + 1):
			var dx := _origin.x + (i + 0.5) * texel_m - x
			var d2 := dx * dx + dz * dz
			if d2 >= reach2:
				continue
			var v := (1.0 if d2 <= full2 else 1.0 - smoothstep(r - band, reach, sqrt(d2))) * weight
			var at := (row + i) * CHANNELS
			if v > data[at + ch]:
				data[at + ch] = v


## Writes a box (half extents `half` in its own x, z, turned by `yaw` about +y, its corners rounded
## by `corner` meters, at most its narrower half) at world (x, z) into `data`, inside the window:
## the pool and the seam in one pass over the texels, each grown by its `reach` (x the pool's, y the
## seam's, a negative one writes nothing), keeping the maximum. `foot` (the foot's height times its
## weight, the weight; zero for none) goes with every texel the box raises.
func _boxes(
	data: PackedFloat32Array,
	x: float,
	z: float,
	yaw: float,
	half: Vector2,
	reach: Vector2,
	corner: float,
	foot: Vector2
) -> void:
	var r := clampf(corner, 0.0, minf(half.x, half.y))
	var inner := half - Vector2(r, r)
	var lo := Vector2(reach.x - soft(reach.x, texel_m), reach.y - soft(reach.y, texel_m))
	var hi := Vector2(reach.x + soft(reach.x, texel_m), reach.y + soft(reach.y, texel_m))
	if reach.x < 0.0:
		hi.x = -INF
	if reach.y < 0.0:
		hi.y = -INF
	var far := maxf(hi.x, hi.y)
	var cs := cos(yaw)
	var sn := sin(yaw)
	var span := _box_span(x, z, yaw, half, far).intersection(_win)
	var i0 := span.position.x
	var i1 := span.end.x - 1
	var j0 := span.position.y
	var j1 := span.end.y - 1
	var footed := foot.y > 0.0
	for j in range(j0, j1 + 1):
		var dz := _origin.y + (j + 0.5) * texel_m - z
		var row := j * _size.x
		for i in range(i0, i1 + 1):
			var dx := _origin.x + (i + 0.5) * texel_m - x
			# Into the box's frame (its +x axis at `yaw` from world +x towards +z).
			var lx := absf(dx * cs + dz * sn) - inner.x
			var lz := absf(-dx * sn + dz * cs) - inner.y
			var d := minf(maxf(lx, lz), 0.0) - r
			if lx > 0.0 or lz > 0.0:
				d += sqrt(maxf(lx, 0.0) ** 2 + maxf(lz, 0.0) ** 2)
			if d >= far:
				continue
			var at := (row + i) * CHANNELS
			var wrote := false
			if d < hi.x:
				var v := 1.0 if d <= lo.x else 1.0 - smoothstep(lo.x, hi.x, d)
				if v > data[at + POOL_CH]:
					data[at + POOL_CH] = v
					wrote = true
			if d < hi.y:
				var v := 1.0 if d <= lo.y else 1.0 - smoothstep(lo.y, hi.y, d)
				if v > data[at + CORE_CH]:
					data[at + CORE_CH] = v
					wrote = true
			if wrote and footed:
				data[at + FOOT_CH] = foot.x
				data[at + FOOT_CH + 1] = foot.y


# ---------------------------------------------------------------- tokens


func _watch() -> void:
	if _watching:
		return
	_watching = true
	(Engine.get_main_loop() as SceneTree).process_frame.connect(_on_frame)


func _on_frame() -> void:
	if _map == null or _surfaces == null:
		_watching = false
		(Engine.get_main_loop() as SceneTree).process_frame.disconnect(_on_frame)
		return
	var tree := _map.get_tree()
	if tree == null:
		return
	var now := PackedVector4Array()
	var bodies := PackedVector4Array()
	for node: Node in tree.get_nodes_in_group(BoardToken.GROUP_NAME):
		var token := node as BoardToken
		if token == null or token.rigid_body == null or not token.rigid_body.is_inside_tree():
			continue
		var info := _bounds_of(token)
		if info.is_empty():
			continue
		var gt := token.rigid_body.global_transform
		var c: Vector3 = info["center"]
		var feet := gt * (c - Vector3(0.0, float(info["half_height"]), 0.0))
		var at := gt * c
		now.append(Vector4(at.x, at.z, float(info["radius"]) * 0.7, feet.y))
		bodies.append(PoolTokenShadows.body_of(gt.basis, info.get("half", Vector2.ZERO)))
		if now.size() >= MAX_TOKENS:
			break
	var casts := PoolTokenShadows.casts(now, bodies, LightPoolField.shared())
	if now == _tokens and casts == _casts and bodies == _tok_bodies:
		return
	_tokens = now
	_casts = casts
	_tok_bodies = bodies
	var legacy_n := mini(now.size(), LEGACY_MAX_TOKENS)
	var padded := PackedVector4Array()
	var cast_padded := PackedVector4Array()
	var body_padded := PackedVector4Array()
	padded.resize(LEGACY_MAX_TOKENS)
	cast_padded.resize(LEGACY_MAX_TOKENS)
	body_padded.resize(LEGACY_MAX_TOKENS)
	for i in legacy_n:
		padded[i] = now[i]
		cast_padded[i] = casts[i]
		body_padded[i] = bodies[i]
	var has_grid := not now.is_empty()
	var grid_info := {}
	if has_grid:
		grid_info = pack_token_grid(now, casts, bodies)
		var tw: int = grid_info["tex_size"].x
		var th: int = grid_info["tex_size"].y
		var grid_img := Image.create_from_data(
			tw, th, false, Image.FORMAT_RGBA8, grid_info["grid_bytes"]
		)
		if (
			_tok_grid_tex != null
			and _tok_grid_tex.get_width() == tw
			and _tok_grid_tex.get_height() == th
		):
			_tok_grid_tex.update(grid_img)
		else:
			_tok_grid_tex = ImageTexture.create_from_image(grid_img)
		var data_img := Image.create_from_data(
			3, now.size(), false, Image.FORMAT_RGBAF, grid_info["data_bytes"]
		)
		if _tok_data_tex != null and _tok_data_tex.get_height() == now.size():
			_tok_data_tex.update(data_img)
		else:
			_tok_data_tex = ImageTexture.create_from_image(data_img)
	else:
		_tok_grid_tex = null
		_tok_data_tex = null
	for material: ShaderMaterial in _surfaces.ground_materials():
		material.set_shader_parameter(&"tok", padded)
		material.set_shader_parameter(&"tok_cast", cast_padded)
		material.set_shader_parameter(&"tok_body", body_padded)
		material.set_shader_parameter(&"tok_n", legacy_n)
		material.set_shader_parameter(&"tok_grid_present", has_grid)
		if has_grid:
			material.set_shader_parameter(&"tok_grid", _tok_grid_tex)
			material.set_shader_parameter(&"tok_data", _tok_data_tex)
			material.set_shader_parameter(&"tok_grid_origin", grid_info["origin"])
			material.set_shader_parameter(&"tok_grid_inv_step", grid_info["inv_step"])
		else:
			material.set_shader_parameter(&"tok_grid", null)
			material.set_shader_parameter(&"tok_data", null)


## Packs up to MAX_TOKENS tokens into a 2 m spatial tile index grid (2 adjacent RGBA8 texels per
## tile = 8 1-based slots) and a 3 x N RGBA32F data table (col 0 = tok, col 1 = tok_cast, col 2 =
## tok_body). Pure.
static func pack_token_grid(
	tokens: PackedVector4Array, casts: PackedVector4Array, bodies: PackedVector4Array
) -> Dictionary:
	var count := mini(tokens.size(), MAX_TOKENS)
	if count <= 0:
		return {}
	var boxes := PackedVector4Array()
	boxes.resize(count)
	var min_x := INF
	var min_z := INF
	var max_x := -INF
	var max_z := -INF
	for i in count:
		var t := tokens[i]
		var c := casts[i] if i < casts.size() else Vector4.ZERO
		var b := bodies[i] if i < bodies.size() else Vector4.ZERO
		var r := maxf(t.z, 0.05)
		var half_max := maxf(b.z, b.w) if b.z > 0.0 else r
		var pad := maxf(maxf(r * 1.6, half_max * 1.85), 0.5) + 0.35
		var ex := t.x + (c.x if c.w > 0.0 else 0.0)
		var ez := t.y + (c.y if c.w > 0.0 else 0.0)
		var x0 := minf(t.x, ex) - pad
		var z0 := minf(t.y, ez) - pad
		var x1 := maxf(t.x, ex) + pad
		var z1 := maxf(t.y, ez) + pad
		boxes[i] = Vector4(x0, z0, x1, z1)
		min_x = minf(min_x, x0)
		min_z = minf(min_z, z0)
		max_x = maxf(max_x, x1)
		max_z = maxf(max_z, z1)
	var ox := floorf(min_x / TOK_TILE_M) * TOK_TILE_M
	var oz := floorf(min_z / TOK_TILE_M) * TOK_TILE_M
	var span_x := maxf(max_x - ox, TOK_TILE_M)
	var span_z := maxf(max_z - oz, TOK_TILE_M)
	var step := maxf(TOK_TILE_M, maxf(span_x, span_z) / float(TOK_GRID_MAX_DIM))
	var inv_step := 1.0 / step
	var gw := clampi(int(ceilf(span_x * inv_step)), 1, TOK_GRID_MAX_DIM)
	var gh := clampi(int(ceilf(span_z * inv_step)), 1, TOK_GRID_MAX_DIM)
	var grid_bytes := PackedByteArray()
	grid_bytes.resize(gw * gh * TOK_SLOTS)
	var data_floats := PackedFloat32Array()
	data_floats.resize(count * 3 * 4)
	for i in count:
		var box := boxes[i]
		var tx0 := clampi(int(floorf((box.x - ox) * inv_step)), 0, gw - 1)
		var tz0 := clampi(int(floorf((box.y - oz) * inv_step)), 0, gh - 1)
		var tx1 := clampi(int(floorf((box.z - ox) * inv_step)), 0, gw - 1)
		var tz1 := clampi(int(floorf((box.w - oz) * inv_step)), 0, gh - 1)
		var slot_id := i + 1
		for tz in range(tz0, tz1 + 1):
			var row := tz * gw
			for tx in range(tx0, tx1 + 1):
				var base := (row + tx) * TOK_SLOTS
				for s in TOK_SLOTS:
					if grid_bytes[base + s] == 0:
						grid_bytes[base + s] = slot_id
						break
		var t := tokens[i]
		var c := casts[i] if i < casts.size() else Vector4.ZERO
		var b := bodies[i] if i < bodies.size() else Vector4.ZERO
		var off := i * 12
		data_floats[off] = t.x
		data_floats[off + 1] = t.y
		data_floats[off + 2] = t.z
		data_floats[off + 3] = t.w
		data_floats[off + 4] = c.x
		data_floats[off + 5] = c.y
		data_floats[off + 6] = c.z
		data_floats[off + 7] = c.w
		data_floats[off + 8] = b.x
		data_floats[off + 9] = b.y
		data_floats[off + 10] = b.z
		data_floats[off + 11] = b.w
	return {
		"origin": Vector2(ox, oz),
		"size": Vector2i(gw, gh),
		"tex_size": Vector2i(gw * 2, gh),
		"inv_step": inv_step,
		"grid_bytes": grid_bytes,
		"data_bytes": data_floats.to_byte_array(),
	}


## A token's footprint in its body's space ({center, radius, half_height, half}), cached by the
## body's id (its size is fixed). The footprint is its collision shapes' box in the body's own
## space, as the pin's: a skinned model's mesh bounds are its rest pose's, and Venusaur's read a
## 3.3 m radius centred 2 m off its body, so its shadows fell beside it. `half` is the box's half
## extents along the body's x and z, so the pools' shadows follow a long body as it turns. The mesh
## bounds stand only for a token with no shape.
func _bounds_of(token: BoardToken) -> Dictionary:
	var id := token.rigid_body.get_instance_id()
	if _token_bounds.has(id):
		return _token_bounds[id]
	var box := _body_box(token.rigid_body)
	if box.has_volume():
		# Center and half height in the body's space (placed by its transform each frame); the
		# radius and the half extents in meters, at the body's own scale.
		var basis := token.rigid_body.global_transform.basis
		var half := Vector2(box.size.x * basis.x.length(), box.size.z * basis.z.length()) * 0.5
		var shape := {
			"center": box.get_center(),
			"radius": maxf(half.x, half.y),
			"half_height": box.size.y * 0.5,
			"half": half,
		}
		_token_bounds[id] = shape
		return shape
	var meshes := TokenGhost.meshes_of(token.rigid_body)
	if meshes.is_empty():
		return {}
	var info := TokenGhost.body_bounds(token.rigid_body, meshes)
	if not info.is_empty():
		_token_bounds[id] = info
	return info


## The box of `body`'s collision shapes in the body's own space (empty when it has none).
static func _body_box(body: Node3D) -> AABB:
	var box := AABB()
	var first := true
	var inv := body.global_transform.affine_inverse()
	for node in body.find_children("*", "CollisionShape3D", true, false):
		var shape_node := node as CollisionShape3D
		if shape_node.shape == null or shape_node.disabled or not shape_node.is_inside_tree():
			continue
		var local := (
			(inv * shape_node.global_transform) * TokenMarkers.shape_extent(shape_node.shape)
		)
		box = local if first else box.merge(local)
		first = false
	return box
