class_name GroundClipmapPlan
extends RefCounted

## The geometry of the ground clipmap (docs/systems/ground_clipmap.md), pure
## functions with no scene: which levels a map and a view need, which tiles a level holds, and the
## next strip to bake. GroundClipmap (scenes/terrain/) drives it; the shader reads the result
## (CLIPMAP in shaders/authored_ground.gdshaderinc).
##
## MODEL: level l is a toroidal window of WINDOW_PX square texels at D0 / 2^l texels per meter, so
## it spans extent_m(l) meters, cut into TILES x TILES tiles of TILE_PX texels on the world grid
## (tile (i, j) covers [i, i + 1) x [j, j + 1) times tile_m(l)). A tile's texels live at slot
## (i mod TILES, j mod TILES); moving the window only rebakes the tiles that enter it. The
## coarsest level that spans the whole map is static (its block never moves); finer levels follow
## the view's focus. `valid` is the rectangle of tiles baked (a Rect2i in tile units, empty while
## nothing is), always a sub-rectangle of the level's target block, and grows one strip at a time:
## a column of tiles as tall as the block, or a row as wide, so it stays a rectangle.

enum Kind { COLUMN, ROW }

const CLIP_LEVELS := 7
## Maximum clipmap levels resident simultaneously ([finest, finest + 1, top] <= 96 MB VRAM).
const MAX_RESIDENT_LEVELS := 3
const WINDOW_PX := 2048
const TILE_PX := 256
const TILES := 8
## Tiles along a strip that one draw covers (the strip viewports are TILE_PX x PART_TILES tiles):
## a strip is drawn in parts(), so the viewports are half a window long and no frame draws more
## than half a strip.
const PART_TILES := 4
## Texels one part renders: both passes of TILE_PX x PART_TILES tiles.
const PART_TEXELS := 2 * TILE_PX * TILE_PX * PART_TILES
## Texels per meter of level 0 (a 10.24 m window).
const D0 := 200.0
## The shader's lod bias and the density margin for choosing the finest level a view needs.
const LOD_BIAS := 0.0
## Tiles of hysteresis before a following level re-centers.
const RECENTER_TILES := 0.75


## Texels per meter of level `l`.
static func density(l: int) -> float:
	return D0 / pow(2.0, l)


## Meters spanned by one window of level `l`.
static func extent_m(l: int) -> float:
	return WINDOW_PX / density(l)


## Meters per tile of level `l`.
static func tile_m(l: int) -> float:
	return TILE_PX / density(l)


## The coarsest level for a map `map_extent_m` across: the first whose window holds the map with
## one tile to spare (it is static), else the last level (which then follows the view too).
static func top_level(map_extent_m: float) -> int:
	for l in CLIP_LEVELS:
		if extent_m(l) >= map_extent_m + tile_m(l):
			return l
	return CLIP_LEVELS - 1


## True when level `l` spans the whole map and so never moves.
static func is_static(l: int, map_extent_m: float) -> bool:
	return extent_m(l) >= map_extent_m + tile_m(l)


## The finest level a view needs: the shader floors log2(footprint x D0) + LOD_BIAS, and the
## footprint of the densest ground on screen is 1 / `px_per_m` meters. Clamped to [0, top].
static func finest_level(px_per_m: float, top: int) -> int:
	if px_per_m <= 0.0:
		return top
	var lod := log(D0 / px_per_m) / log(2.0) + LOD_BIAS
	return clampi(int(floor(maxf(lod, 0.0))), 0, top)


## The sorted, deduplicated set of clipmap levels to hold resident for a view at `finest` on a map
## whose coarsest level is `top`, bounded by `cap` (clamped to MAX_RESIDENT_LEVELS = 3, <= 96 MB
## VRAM flat): `[finest, finest + 1, top]` so close zoom keeps full detail while static L5/L6
## covers the full map up to 573 m. Pure.
static func resident_levels(
	finest: int, top: int, cap: int = MAX_RESIDENT_LEVELS
) -> PackedInt32Array:
	var t := clampi(top, 0, CLIP_LEVELS - 1)
	var f := clampi(finest, 0, t)
	var limit := mini(cap, MAX_RESIDENT_LEVELS) if cap > 0 else MAX_RESIDENT_LEVELS
	if limit <= 1 or f == t:
		return PackedInt32Array([t])
	if limit == 2 or f + 1 >= t:
		return PackedInt32Array([f, t])
	return PackedInt32Array([f, f + 1, t])


## The block of tiles a level should hold for a view focused at `focus` (map-frame meters).
## `current` is the block it holds now (empty to choose fresh); the block only moves when the
## focus is more than RECENTER_TILES from its center, so it does not flap on a tile boundary.
static func target_block(l: int, focus: Vector2, current: Rect2i) -> Rect2i:
	var ts := tile_m(l)
	var center := Vector2i(int(floor(focus.x / ts + 0.5)), int(floor(focus.y / ts + 0.5)))
	if current.size == Vector2i(TILES, TILES):
		var held := Vector2(current.position + Vector2i(TILES / 2, TILES / 2))
		var off := (focus / ts - held).abs()
		if off.x <= RECENTER_TILES and off.y <= RECENTER_TILES:
			return current
	return Rect2i(center - Vector2i(TILES / 2, TILES / 2), Vector2i(TILES, TILES))


## The fixed block of a static level: centered on the map's center.
static func static_block(l: int, map_center: Vector2) -> Rect2i:
	var ts := tile_m(l)
	var center := Vector2i(int(floor(map_center.x / ts + 0.5)), int(floor(map_center.y / ts + 0.5)))
	return Rect2i(center - Vector2i(TILES / 2, TILES / 2), Vector2i(TILES, TILES))


## The subset of static_block() whose tiles intersect `bounds` (grown by a 2-texel filter margin
## so edge sampling never reads an unbaked tile). Culls out-of-bounds static border columns/rows
## while returning the full block when `bounds` is empty. Pure.
static func static_active_block(l: int, map_center: Vector2, bounds: Rect2) -> Rect2i:
	var block := static_block(l, map_center)
	if not bounds.has_area():
		return block
	var ts := tile_m(l)
	var grown := bounds.grow(2.0 / density(l))
	var lo := Vector2i(floori(grown.position.x / ts), floori(grown.position.y / ts))
	var hi := Vector2i(floori(grown.end.x / ts), floori(grown.end.y / ts))
	var active := Rect2i(lo, hi - lo + Vector2i.ONE).intersection(block)
	return active if active.has_area() else block


## `valid` cut to `target` (what stays correct when the block moves); empty if nothing does.
static func clip_valid(valid: Rect2i, target: Rect2i) -> Rect2i:
	var cut := valid.intersection(target)
	if cut.size.x <= 0 or cut.size.y <= 0:
		return Rect2i()
	return cut


## The next strip to bake toward `target`, or {} when `valid` is the whole block. A job is
## {kind, tile (the column or row index), span (the block's tile range along the strip),
## after (valid once it is baked)}, plus {from, count} when `target` is smaller than TILES along
## the strip (a culled static block) and {cols} when `max_cols >= 2` pairs two non-wrapping
## adjacent columns into one wide cold-fill strip. Columns first, then rows; nearer center first.
static func next_job(valid: Rect2i, target: Rect2i, max_cols: int = 1) -> Dictionary:
	if not target.has_area():
		return {}
	var v := clip_valid(valid, target)
	@warning_ignore("integer_division")
	var center := target.position + Vector2i(target.size.x / 2, target.size.y / 2)
	if v.size.x <= 0:
		var cols := (
			2
			if (
				max_cols >= 2
				and center.x + 1 < target.end.x
				and posmod(center.x, TILES) < TILES - 1
			)
			else 1
		)
		var job := {
			"kind": Kind.COLUMN,
			"tile": center.x,
			"span": target.position.y,
			"after": Rect2i(center.x, target.position.y, cols, target.size.y),
		}
		if cols > 1:
			job["cols"] = cols
		if target.size.y != TILES:
			job["from"] = target.position.y
			job["count"] = target.size.y
		return job
	if v.size.x < target.size.x:
		var left := v.position.x - 1
		var right := v.end.x
		var take_left := left >= target.position.x
		if take_left and right < target.end.x:
			take_left = absi(left - center.x) <= absi(right - center.x)
		var cols := 1
		var tile := left if take_left else right
		if max_cols >= 2:
			if take_left and left - 1 >= target.position.x and posmod(left - 1, TILES) < TILES - 1:
				tile = left - 1
				cols = 2
			elif not take_left and right + 1 < target.end.x and posmod(right, TILES) < TILES - 1:
				cols = 2
		var after := Rect2i(
			v.position.x - (cols if take_left else 0), v.position.y, v.size.x + cols, v.size.y
		)
		var col_job := {
			"kind": Kind.COLUMN, "tile": tile, "span": target.position.y, "after": after
		}
		if cols > 1:
			col_job["cols"] = cols
		if target.size.y != TILES:
			col_job["from"] = target.position.y
			col_job["count"] = target.size.y
		return col_job
	if v.size.y < target.size.y:
		var up := v.position.y - 1
		var down := v.end.y
		var take_up := up >= target.position.y
		if take_up and down < target.end.y:
			take_up = absi(up - center.y) <= absi(down - center.y)
		var tile_row := up if take_up else down
		var after_row := Rect2i(
			v.position.x, v.position.y - (1 if take_up else 0), v.size.x, v.size.y + 1
		)
		var row_job := {
			"kind": Kind.ROW, "tile": tile_row, "span": target.position.x, "after": after_row
		}
		if target.size.x != TILES:
			row_job["from"] = target.position.x
			row_job["count"] = target.size.x
		return row_job
	return {}


## Picks the next {level, job} across held `levels` (coarsest incomplete level first), projecting
## an in-flight window blit (`inflight_level`, `inflight_after`) so pipelining can render the next
## strip while the previous strip blits. Returns {} when all held levels are complete. Pure.
static func next_job_for_levels(
	levels: Array, inflight_level: int = -1, inflight_after: Rect2i = Rect2i(), max_cols: int = 1
) -> Dictionary:
	for l in range(CLIP_LEVELS - 1, -1, -1):
		var lv: Variant = levels[l]
		if lv == null:
			continue
		var valid: Rect2i = (
			clip_valid(inflight_after, lv.target)
			if l == inflight_level and inflight_after.has_area()
			else lv.valid
		)
		var job := next_job(valid, lv.target, max_cols)
		if not job.is_empty():
			return {"level": l, "job": job}
	return {}


## True when `job` still addresses a valid tile and span inside `target` (guards a pipelined
## strip render if the camera retargeted before its blit). Pure.
static func job_matches_target(job: Dictionary, target: Rect2i) -> bool:
	if job.is_empty() or not target.has_area():
		return false
	var tile: int = job.tile
	if job.kind == Kind.COLUMN:
		var cols := int(job.get("cols", 1))
		return (
			tile >= target.position.x
			and tile + cols <= target.end.x
			and job.span == target.position.y
		)
	return tile >= target.position.y and tile < target.end.y and job.span == target.position.x


## True when a queued patch `job` still lies inside `valid` and matches `target`'s strip origin.
static func patch_job_valid(job: Dictionary, valid: Rect2i, target: Rect2i) -> bool:
	if valid.size.x <= 0 or valid.size.y <= 0:
		return false
	var tile: int = job.tile
	var column: bool = job.kind == Kind.COLUMN
	var inside := (
		tile >= valid.position.x and tile < valid.end.x
		if column
		else tile >= valid.position.y and tile < valid.end.y
	)
	var along: int = target.position.y if column else target.position.x
	return inside and job.span == along


## Computes the camera's ground focus (map-frame XZ) and screen texels/meter (`px_per_m`) at
## `y_ref` over `rect`, returning {"found": bool, "focus": Vector2, "px_per_m": float}. Pure.
static func view_focus_density(
	cam: Camera3D, rect: Rect2, terrain_xform: Transform3D, y_ref: float
) -> Dictionary:
	var to_local := terrain_xform.affine_inverse()
	var best := 0.0
	var focus := Vector2.ZERO
	var found := false
	for frac: float in [0.5, 0.9]:
		var at := Vector2(rect.size.x * 0.5, rect.size.y * frac)
		var from := to_local * cam.project_ray_origin(at)
		var dir := (to_local.basis * cam.project_ray_normal(at)).normalized()
		if absf(dir.y) < 1e-4:
			continue
		var t := (y_ref - from.y) / dir.y
		if t <= 0.0:
			continue
		var p := from + dir * t
		if not found:
			focus = Vector2(p.x, p.z)
			found = true
		var world_p := terrain_xform * p
		var flat := Vector3(dir.x, 0.0, dir.z)
		if flat.length() < 1e-4:
			continue
		var right := terrain_xform.basis * flat.normalized().cross(Vector3.UP)
		if right.length_squared() < 1e-8:
			continue
		var c := cam.unproject_position(world_p)
		var across := cam.unproject_position(world_p + right * 0.5).distance_to(c) * 2.0
		best = maxf(best, across)
	return {"found": found, "focus": focus, "px_per_m": best}


## The strips that rebake what `world` (a rectangle in map-frame meters, an edit) changed in
## level `l`: the columns (or the rows, whichever are fewer) of tiles over the part of `valid`
## it touches, each covering only the touched tiles along it (`from`, `count`), so a patch draws
## the edit's tiles and no others (not a strip as long as the block).
## Each job is {kind, tile, span (the block's first tile along the strip), from, count, after:
## valid}; [] when the edit touches no baked tile of the level.
static func patch_jobs(l: int, block: Rect2i, valid: Rect2i, world: Rect2) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var ts := tile_m(l)
	var lo := Vector2i((world.position / ts).floor())
	var hi := Vector2i((world.end / ts).floor())
	var touched := Rect2i(lo, hi - lo + Vector2i.ONE).intersection(valid.intersection(block))
	if touched.size.x <= 0 or touched.size.y <= 0:
		return out
	if touched.size.x <= touched.size.y:
		for tx in range(touched.position.x, touched.end.x):
			(
				out
				. append(
					{
						"kind": Kind.COLUMN,
						"tile": tx,
						"span": block.position.y,
						"from": touched.position.y,
						"count": touched.size.y,
						"after": valid,
					}
				)
			)
	else:
		for ty in range(touched.position.y, touched.end.y):
			(
				out
				. append(
					{
						"kind": Kind.ROW,
						"tile": ty,
						"span": block.position.x,
						"from": touched.position.x,
						"count": touched.size.x,
						"after": valid,
					}
				)
			)
	return out


## The draws of a strip covering tiles `from` .. `from + count - 1` along it: Vector2i(first
## tile, tiles) runs of at most `max_part` (defaults to PART_TILES), in order.
static func parts(from: int, count: int, max_part: int = PART_TILES) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var step := clampi(max_part, 1, TILES)
	var at := from
	while at < from + count:
		var n := mini(step, from + count - at)
		out.append(Vector2i(at, n))
		at += n
	return out


## Where a strip's tiles `first` .. `first + count - 1` along it land in the window, as 1 or 2
## pieces (a run that wraps the torus splits): each {src: Rect2i in strip texels, the strip's
## first texel being tile `first`'s, dst: Vector2i in window texels}. `kind`, the strip's `tile`
## index along its short axis (`cols` adjacent columns when kind == COLUMN, non-wrapping on X).
static func blits(
	kind: int, tile: int, first: int, count: int = TILES, cols: int = 1
) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var short_slot := posmod(tile, TILES) * TILE_PX
	var slot := posmod(first, TILES)
	var head := mini(TILES - slot, count)
	# Tiles first .. first + head - 1 fit before the wrap; the rest start at slot 0.
	var pieces := [[0, slot, head]]
	if head < count:
		pieces.append([head, 0, count - head])
	var col_px := TILE_PX * maxi(cols, 1)
	for p: Array in pieces:
		var src_from: int = p[0] * TILE_PX
		var dst_from: int = p[1] * TILE_PX
		var run_px: int = p[2] * TILE_PX
		if kind == Kind.COLUMN:
			out.append(
				{"src": Rect2i(0, src_from, col_px, run_px), "dst": Vector2i(short_slot, dst_from)}
			)
		else:
			out.append(
				{"src": Rect2i(src_from, 0, run_px, TILE_PX), "dst": Vector2i(dst_from, short_slot)}
			)
	return out


## The world rectangle (position, size in meters) of `count` tiles of a strip of level `l` from
## tile `first` along it: a part's camera frames PART_TILES (or viewport's `cols` x `count`).
static func strip_rect(
	l: int, kind: int, tile: int, first: int, count: int = PART_TILES, cols: int = 1
) -> Rect2:
	var ts := tile_m(l)
	if kind == Kind.COLUMN:
		return Rect2(Vector2(tile, first) * ts, Vector2(maxi(cols, 1), count) * ts)
	return Rect2(Vector2(first, tile) * ts, Vector2(count, 1) * ts)


## `valid` (tiles) as the shader's rectangle: (min x, min z, max x, max z) in meters, cut to
## `bounds` (the map's rectangle, for a static level) when it is not empty.
static func valid_rect_m(l: int, valid: Rect2i, bounds: Rect2) -> Vector4:
	if valid.size.x <= 0 or valid.size.y <= 0:
		return Vector4(1.0e9, 1.0e9, -1.0e9, -1.0e9)
	var ts := tile_m(l)
	var r := Rect2(Vector2(valid.position) * ts, Vector2(valid.size) * ts)
	if bounds.size.x > 0.0:
		r = r.intersection(bounds)
		if r.size.x <= 0.0 or r.size.y <= 0.0:
			return Vector4(1.0e9, 1.0e9, -1.0e9, -1.0e9)
	return Vector4(r.position.x, r.position.y, r.end.x, r.end.y)


## Builds the per-level shader uniform arrays ({valid, info, tex_a, tex_b}) for GroundClipmap.
static func build_bind_arrays(levels: Array, bounds: Rect2) -> Dictionary:
	var valid := PackedVector4Array()
	var info := PackedVector4Array()
	var tex_a: Array[Texture2D] = []
	var tex_b: Array[Texture2D] = []
	for l in CLIP_LEVELS:
		var lv: Variant = levels[l]
		var tile := tile_m(l)
		var texel := 1.0 / density(l)
		if lv == null:
			valid.append(valid_rect_m(l, Rect2i(), Rect2()))
			info.append(Vector4(1.0 / extent_m(l), tile, 0.0, 0.0))
			tex_a.append(null)
			tex_b.append(null)
			continue
		valid.append(valid_rect_m(l, lv.valid, bounds if lv.is_static else Rect2()))
		var fade := texel if lv.is_static else tile * 0.5
		info.append(Vector4(1.0 / extent_m(l), fade, texel * 2.0, 0.0))
		tex_a.append((lv.windows[0] as SubViewport).get_texture())
		tex_b.append((lv.windows[1] as SubViewport).get_texture())
	return {"valid": valid, "info": info, "tex_a": tex_a, "tex_b": tex_b}


## Picks the non-wanted held level to evict immediately so resident VRAM stays within cap:
## highest unused_s first, tie-broken by farthest from `finest`. `levels` holds entries with
## `unused_s` (or null). Pure.
static func pick_eviction(levels: Array, wanted: PackedInt32Array, finest: int) -> int:
	var best := -1
	var best_unused := -1.0
	var best_dist := -1
	for l in CLIP_LEVELS:
		var lv: Variant = levels[l]
		if lv == null or wanted.has(l):
			continue
		var unused := float(lv.unused_s)
		var dist := absi(l - finest)
		if (
			best < 0
			or unused > best_unused
			or (is_equal_approx(unused, best_unused) and dist > best_dist)
		):
			best = l
			best_unused = unused
			best_dist = dist
	return best


## True when screen density `px_per_m` sits inside the lean clipmap band (neither past `near_px`
## close zoom, more than 1 octave below `finest`, nor below `far_factor` of `top` density). Pure.
static func view_allows_lean(
	px_per_m: float, finest: int, top: int, near_px: float, far_factor: float
) -> bool:
	if px_per_m <= 0.0 or px_per_m >= near_px:
		return false
	if finest > finest_level(px_per_m, top) + 1:
		return false
	return px_per_m > density(top) * far_factor


## True when baked level `l` (`levels[l]` holding `valid`, `target`, `is_static`) safely covers
## world XZ rectangle `rect` within map `bounds` with edge-fade margin. Pure.
static func level_covers_rect(levels: Array, l: int, rect: Rect2, bounds: Rect2) -> bool:
	if l < 0 or l >= levels.size():
		return false
	var lv: Variant = levels[l]
	if lv == null or lv.valid.size.x <= 0 or lv.valid.size.y <= 0:
		return false
	var v4 := valid_rect_m(l, lv.valid, bounds if lv.is_static else Rect2())
	if v4.x >= v4.z or v4.y >= v4.w:
		return false
	var vr := Rect2(v4.x, v4.y, v4.z - v4.x, v4.w - v4.y)
	if lv.is_static and lv.valid == lv.target:
		return vr.grow(0.02).encloses(rect)
	var texel := 1.0 / density(l)
	var margin := 2.0 * texel + (texel if lv.is_static else tile_m(l) * 0.5)
	var safe := vr.grow(-margin)
	return safe.has_area() and safe.encloses(rect)


## True when world XZ rectangle `rect` is covered by the finest target level enclosing it (or a
## coarser fallback level once ready to crossfade). Pure.
static func chunk_covered(levels: Array, finest: int, top: int, rect: Rect2, bounds: Rect2) -> bool:
	var want := top
	for l in range(finest, top + 1):
		var lv: Variant = levels[l]
		if lv == null or lv.target.size.x <= 0:
			continue
		var t4 := valid_rect_m(l, lv.target, bounds if lv.is_static else Rect2())
		if t4.x < t4.z and Rect2(t4.x, t4.y, t4.z - t4.x, t4.w - t4.y).grow(0.02).encloses(rect):
			want = l
			break
	if level_covers_rect(levels, want, rect, bounds):
		return true
	var want_lv: Variant = levels[want] if want < levels.size() else null
	var fade_to_next: bool = want == finest or (want_lv != null and want_lv.valid == want_lv.target)
	if fade_to_next:
		for next_l in range(want + 1, top + 1):
			if levels[next_l] != null and level_covers_rect(levels, next_l, rect, bounds):
				return true
	return false


## Sorts chunk indices `indices` in-place by distance from each `rects[i]` center to `focus`
## (nearest camera center first) so visible ground tiles switch to the lean shader first. Pure.
static func order_by_focus(indices: Array[int], rects: Array[Rect2], focus: Vector2) -> void:
	indices.sort_custom(
		func(a: int, b: int) -> bool:
			return (
				rects[a].get_center().distance_squared_to(focus)
				< rects[b].get_center().distance_squared_to(focus)
			)
	)


## Pure thread-safe twin of TerrainMeshBuilder.rect_min_normal_y over plain value inputs (safe on
## WorkerThreadPool without touching MapDocument). Returns minimum shading normal Y in `world_rect`.
static func rect_min_normal_y_from(
	heights: PackedFloat32Array,
	width: int,
	depth: int,
	step: Vector2,
	half: Vector2,
	world_rect: Rect2,
	normal_span: int,
	edge_eps: float
) -> float:
	if heights.size() != width * depth or width < 2 or depth < 2 or not world_rect.has_area():
		return 1.0
	var x0 := clampi(floori((world_rect.position.x + half.x) / step.x - edge_eps), 0, width - 1)
	var x1 := clampi(ceili((world_rect.end.x + half.x) / step.x + edge_eps), 0, width - 1)
	var z0 := clampi(floori((world_rect.position.y + half.y) / step.y - edge_eps), 0, depth - 1)
	var z1 := clampi(ceili((world_rect.end.y + half.y) / step.y + edge_eps), 0, depth - 1)
	var max_grad_sq := 0.0
	for sz in range(z0, z1 + 1):
		var za := maxi(sz - normal_span, 0)
		var zb := mini(sz + normal_span, depth - 1)
		var rm := maxi(sz - 1, 0) * width
		var rp := mini(sz + 1, depth - 1) * width
		var here := sz * width
		var inv_dz := 1.0 / ((zb - za) * step.y)
		for sx in range(x0, x1 + 1):
			var xa := maxi(sx - normal_span, 0)
			var xb := mini(sx + normal_span, width - 1)
			var xm := maxi(sx - 1, 0)
			var xp := mini(sx + 1, width - 1)
			var slope_x := (
				(
					0.5 * (heights[here + xb] - heights[here + xa])
					+ 0.25 * (heights[rm + xb] - heights[rm + xa])
					+ 0.25 * (heights[rp + xb] - heights[rp + xa])
				)
				/ ((xb - xa) * step.x)
			)
			var slope_z := (
				(
					0.5 * (heights[zb * width + sx] - heights[za * width + sx])
					+ 0.25 * (heights[zb * width + xm] - heights[za * width + xm])
					+ 0.25 * (heights[zb * width + xp] - heights[za * width + xp])
				)
				* inv_dz
			)
			max_grad_sq = maxf(max_grad_sq, slope_x * slope_x + slope_z * slope_z)
	return 1.0 / sqrt(1.0 + max_grad_sq)


## Starts a WorkerThreadPool group task computing rect_min_normal_y_from for each rect in `rects`.
## `grid_cfg` holds {"dims": Vector2i, "step": Vector2, "half": Vector2, "span": int, "eps": float}.
static func start_steep_task(
	heights: PackedFloat32Array, grid_cfg: Dictionary, keys: Array, rects: Array[Rect2], gen: int
) -> Dictionary:
	var out: Array = []
	out.resize(rects.size())
	var job := _steep_job.bind(heights, grid_cfg, rects, out)
	return {
		"id": WorkerThreadPool.add_group_task(job, rects.size()),
		"gen": gen,
		"keys": keys,
		"out": out,
	}


static func _steep_job(
	i: int, heights: PackedFloat32Array, cfg: Dictionary, rects: Array[Rect2], out: Array
) -> void:
	var dims: Vector2i = cfg["dims"]
	out[i] = rect_min_normal_y_from(
		heights, dims.x, dims.y, cfg["step"], cfg["half"], rects[i], cfg["span"], cfg["eps"]
	)


## Polls (or blocks on) a task from start_steep_task(). Returns -1 while idle or still running,
## 0 when joined and discarded as stale, or the count of entries written into `dest`.
static func poll_steep_task(
	state: Dictionary, blocking: bool, current_gen: int, dest: Dictionary
) -> int:
	if state.is_empty():
		return -1
	var tid: int = state["id"]
	if not blocking and not WorkerThreadPool.is_group_task_completed(tid):
		return -1
	WorkerThreadPool.wait_for_group_task_completion(tid)
	var written := 0
	if int(state["gen"]) == current_gen:
		var keys: Array = state["keys"]
		var out: Array = state["out"]
		for k in keys.size():
			dest[keys[k]] = float(out[k])
		written = keys.size()
	state.clear()
	return written
