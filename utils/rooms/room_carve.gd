class_name RoomCarve
extends RefCounted
## The rock of one floor as a height cache on the terrain's derive grid: the pure kernel part of
## the rock model (docs/systems/rooms.md). RoomGround reads it from and writes it to the map's
## terrain document; this class never touches a document.
##
## The model. A floor is a block of rock from its base up to its ceiling. Every height here is
## relative to the floor's base (0 is the floor's own ground, the ceiling is the block's top),
## never a world Y, so the block can sit under any floor. One height per sample, so there are no
## overhangs. Carving lowers the rock toward a floor height; filling raises it back toward a top.
##
## Kernels:
## - fill(top): the whole grid at `top`, the starting block.
## - carve_box: an axis-aligned box of half size `half`, every sample inside set to the floor (or,
##   with `fill`, raised to the top): walls as steep as one grid step allows.
## - carve_soft: the cave brush, a faceted round of radius `radius` (FACETS bold planes in plan),
##   its wall sloping over the outer RIM_SHARE of the radius and its floor uneven by FLOOR_BUMP_M;
##   with `fill` a dome of rock put back. The facets come from the dab's seed, so a dab is the
##   same on every peer.
## Each kernel returns the sample rect it touched, so the caller rewrites only those tiles.
##
## Storage. The cache is cut into TILE-sample tiles; raster(tx, ty) is a tile as a sculpt raster
## (terrain kind 9: header [x0, z0, sx, sz, nx, nz, 1], then nx * nz heights), and
## load_raster() reads one back. The derive adds a raster's samples to the ground, so a raster of
## rock heights over ground at the floor's base stands the rock on the floor.

## The derive tile edge, in samples (the sculpt raster's largest edge).
const TILE := 64
## The terrain kind the rock is stored in (the sculpt raster).
const SCULPT := 9
## The sculpt raster's header length.
const HEADER := 7
## The share of a cave dab's radius its sloping wall takes.
const RIM_SHARE := 0.4
## The cave floor's unevenness, meters either way.
const FLOOR_BUMP_M := 0.12
## The planes of a cave dab's outline.
const FACETS := 7
## A soft dab's reach past its radius: the longest facet corner (1.08) with a margin.
const SOFT_REACH := 1.15

## The derive grid: samples per axis, step in meters, sample 0's map position.
var size := Vector2i.ZERO
var step := Vector2.ZERO
var origin := Vector2.ZERO

var _h := PackedFloat32Array()
var _noise := FastNoiseLite.new()


## A cache over a derive grid of `grid_size` samples spanning `extent` meters centred on the map's
## origin (TerraCore.grid_for), all at the floor (0).
static func for_grid(grid_size: Vector2i, extent: Vector2) -> RoomCarve:
	var c := RoomCarve.new()
	c.size = grid_size
	c.step = Vector2(extent.x / (grid_size.x - 1), extent.y / (grid_size.y - 1))
	c.origin = -extent * 0.5
	c._h.resize(grid_size.x * grid_size.y)
	c._h.fill(0.0)
	c._noise.seed = 7
	c._noise.frequency = 0.9
	return c


## Tiles per axis.
func tiles() -> Vector2i:
	return Vector2i(ceili(size.x / float(TILE)), ceili(size.y / float(TILE)))


## The tile index (ty * tiles().x + tx) of tile (tx, ty).
func tile_index(tx: int, ty: int) -> int:
	return ty * tiles().x + tx


## Every tile index, in order.
func all_tiles() -> PackedInt32Array:
	var out := PackedInt32Array()
	var nt := tiles()
	for t in nt.x * nt.y:
		out.append(t)
	return out


## The tile indices sample rect `r` meets.
func tiles_of(r: Rect2i) -> PackedInt32Array:
	var out := PackedInt32Array()
	if r.size.x <= 0 or r.size.y <= 0:
		return out
	var nt := tiles()
	for ty in range(r.position.y / TILE, mini((r.end.y - 1) / TILE, nt.y - 1) + 1):
		for tx in range(r.position.x / TILE, mini((r.end.x - 1) / TILE, nt.x - 1) + 1):
			out.append(ty * nt.x + tx)
	return out


## The sample rect of tile index `t`.
func tile_rect(t: int) -> Rect2i:
	var nt := tiles()
	var i0 := (t % nt.x) * TILE
	var j0 := (t / nt.x) * TILE
	return Rect2i(i0, j0, mini(TILE, size.x - i0), mini(TILE, size.y - j0))


## The map position of derive sample (i, j).
func sample_xz(i: int, j: int) -> Vector2:
	return origin + Vector2(i * step.x, j * step.y)


## The rock's height above the floor's base at derive sample (i, j) (clamped to the grid).
func height_rel(i: int, j: int) -> float:
	return _h[clampi(j, 0, size.y - 1) * size.x + clampi(i, 0, size.x - 1)]


## The rock's height above the base at map point `xz` (nearest sample).
func height_at(xz: Vector2) -> float:
	var g := ((xz - origin) / step).round()
	return height_rel(int(g.x), int(g.y))


## Sets every sample to `top`: the starting block of rock. Returns the whole grid's rect.
func fill(top: float) -> Rect2i:
	_h.fill(top)
	return Rect2i(Vector2i.ZERO, size)


## Sets every sample within `width` map meters of the grid's edge to the floor: the rim the rock
## stops short of, so the ground drops at the map's edge and the ink draws it.
func clear_rim(width: float) -> void:
	var n := Vector2i(ceili(width / step.x), ceili(width / step.y)).max(Vector2i.ONE)
	for j in size.y:
		for i in size.x:
			if i < n.x or j < n.y or i >= size.x - n.x or j >= size.y - n.y:
				_h[j * size.x + i] = 0.0


## A square-brush dab: the box of half size `half` around `at` lowered to `floor_rel` (with
## `fill`, raised to `top_rel`). Returns the sample rect it touched.
func carve_box(
	at: Vector2, half: Vector2, floor_rel: float, fill_back: bool, top_rel: float
) -> Rect2i:
	var r := _rect_around(at, half)
	for j in range(r.position.y, r.end.y):
		var z := origin.y + j * step.y
		if absf(z - at.y) > half.y:
			continue
		for i in range(r.position.x, r.end.x):
			var x := origin.x + i * step.x
			if absf(x - at.x) > half.x:
				continue
			var k := j * size.x + i
			_h[k] = maxf(_h[k], top_rel) if fill_back else minf(_h[k], floor_rel)
	return r


## A cave-brush dab of radius `radius` around `at` down to `floor_rel` (with `fill`, a dome up to
## `top_rel`), its facets from `seed`. Returns the sample rect it touched.
func carve_soft(
	at: Vector2, radius: float, floor_rel: float, fill_back: bool, top_rel: float, seed: int
) -> Rect2i:
	var r := _rect_around(at, Vector2.ONE * radius * SOFT_REACH)
	var facets := _facets(seed)
	for j in range(r.position.y, r.end.y):
		var z := origin.y + j * step.y
		for i in range(r.position.x, r.end.x):
			var x := origin.x + i * step.x
			var d := Vector2(x, z) - at
			var t := d.length() / (radius * _facet_scale(facets, d.angle()))
			if t >= 1.0:
				continue
			var k := j * size.x + i
			if fill_back:
				# A dome: rock put back stands as a round mass, not a cone.
				_h[k] = maxf(_h[k], floor_rel + (top_rel - floor_rel) * sqrt(1.0 - t * t))
			else:
				var wall := clampf((t - (1.0 - RIM_SHARE)) / RIM_SHARE, 0.0, 1.0)
				var bump := _noise.get_noise_2d(x, z) * FLOOR_BUMP_M
				_h[k] = minf(_h[k], floor_rel + bump + (top_rel - floor_rel) * wall)
	return r


## The sculpt raster of tile index `t`: its header and the cache's heights.
func raster(t: int) -> PackedFloat32Array:
	var r := tile_rect(t)
	var x0 := sample_xz(r.position.x, r.position.y)
	var data := PackedFloat32Array([x0.x, x0.y, step.x, step.y, r.size.x, r.size.y, 1])
	for j in r.size.y:
		var row := (r.position.y + j) * size.x + r.position.x
		data.append_array(_h.slice(row, row + r.size.x))
	return data


## The tile index sculpt raster `data` covers, or -1 when it is not one tile of this grid (another
## grid's step, off the tile corners, two layers, or the wrong size).
func tile_of_raster(data: PackedFloat32Array) -> int:
	if data.size() < HEADER or int(data[6]) != 1:
		return -1
	if not is_equal_approx(data[2], step.x) or not is_equal_approx(data[3], step.y):
		return -1
	var i0 := roundi((data[0] - origin.x) / step.x)
	var j0 := roundi((data[1] - origin.y) / step.y)
	if i0 < 0 or j0 < 0 or i0 % TILE != 0 or j0 % TILE != 0 or i0 >= size.x or j0 >= size.y:
		return -1
	var t := tile_index(i0 / TILE, j0 / TILE)
	var r := tile_rect(t)
	if int(data[4]) != r.size.x or int(data[5]) != r.size.y:
		return -1
	return t


## Writes sculpt raster `data` (one tile of this grid, tile_of_raster()) into the cache. False,
## and nothing changed, when it is not one.
func load_raster(data: PackedFloat32Array) -> bool:
	var t := tile_of_raster(data)
	if t < 0:
		return false
	var r := tile_rect(t)
	for j in r.size.y:
		for i in r.size.x:
			_h[(r.position.y + j) * size.x + r.position.x + i] = data[HEADER + j * r.size.x + i]
	return true


## The sample rect within `reach` of `at`, clamped to the grid.
func _rect_around(at: Vector2, reach: Vector2) -> Rect2i:
	var lo := ((at - reach - origin) / step).floor()
	var hi := ((at + reach - origin) / step).ceil()
	var r := Rect2i(Vector2i(lo), Vector2i(hi - lo) + Vector2i.ONE)
	return r.intersection(Rect2i(Vector2i.ZERO, size))


## FACETS radii, 0.82 to 1.08 of the dab's, from `seed`: the corners of its outline.
func _facets(seed: int) -> PackedFloat32Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = 9173 + seed * 31
	var out := PackedFloat32Array()
	for k in FACETS:
		out.append(rng.randf_range(0.82, 1.08))
	return out


## The outline's radius share at `angle`: straight between corners, so each side is one plane.
func _facet_scale(facets: PackedFloat32Array, angle: float) -> float:
	var u := fposmod(angle / TAU, 1.0) * FACETS
	var k := int(u) % FACETS
	var f := u - floorf(u)
	var a := Vector2.from_angle(TAU * k / FACETS) * facets[k]
	var b := Vector2.from_angle(TAU * (k + 1) / FACETS) * facets[(k + 1) % FACETS]
	# The polygon's edge along the ray at this angle: the chord between the two corners.
	var dir := Vector2.from_angle(angle)
	var e := b - a
	var den := dir.x * e.y - dir.y * e.x
	if absf(den) < 1e-6:
		return lerpf(facets[k], facets[(k + 1) % FACETS], f)
	return (a.x * e.y - a.y * e.x) / den
