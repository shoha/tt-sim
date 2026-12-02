class_name PainterTreeSettle
extends RefCounted
## The painted trees' eased changes (cards tree-giveway-ease and tree-settle;
## docs/systems/painter.md "Trees settle"):
## no tree swaps, appears or vanishes in one frame. Each tree's row in the tree
## table carries one stamp (texel 7 w, PainterTrees.WATER_TEXEL) that the shaders' live_tree_keep
## reads on the trees' own clock (the materials' water_clock, set each frame while a stamp stands, 0
## otherwise, which also keeps the shaders' check off): above 0 the tree has shrunk into its foot
## since that second, below 0 it has grown out of its foot since minus that second, each over
## PainterTrees.WATER_EASE_S (keep(): a soft start and a long soft tail, the last part of the height
## moving the least).
##
## Four things stamp a tree:
## - the held water reaching it (water_reached: deepest first), a shrink that grows back once the
##   give-way lets go (the release's fade, an undo, a cancel: WaterGrid.plants_on drops);
## - the brush window reaching it (brush: a brush whose mode fades the canopy), by window_mode;
## - a landing that drops its row (leave(): the finished scatter over a released stroke, an erase
##   brush, a swap's old tree), a shrink after which the tree is erased;
## - a landing that brings a new row (arrive(): the finished scatter's new trees, a paint brush, a
##   swap's new tree), a grow from the foot.
## A change of direction starts from the size the tree has reached (since_for), so a tree a landing
## brings back while it leaves, or that leaves while it grows, never jumps. A tree whose row is in
## both states is not touched: a kept tree finishes its own grow-back.
##
## The brush window (card tree-settle round 3) shows the author the ground under the brush. Its
## default, "ghost", leaves every tree where it stands: a tree the window reaches fades in place,
## trunk and crown together, to a faint pale silhouette over GHOST_EASE_S, on its own ghost stamp
## (texel 6 w, PainterTrees.GHOST_TEXEL, signed as the shrink's: above 0 fading since that second,
## below 0 coming back since minus it), and comes back the same way once the window leaves it.
## Nothing moves, so the window reads as a calm veil rather than trees dying. "shrink" ducks the
## tree into its foot as round 2 did, but in order: the trees farthest from the camera start first
## and the nearest come back first (ORDER_S across the window), so no hidden tree flashes into view;
## "shrink_r2" is round 2's duck, every tree at once (the films' left panel).

## The brush window's law (brush, duck_depth): a tree ducks once its depth reaches DUCK_IN and grows
## back once it falls under DUCK_OUT (no flicker at the ring's edge). Its foot inside the ring's
## disc, or a point DUCK_UP metres up its stem in the column from the ring to the camera (from
## DUCK_AHEAD_M ahead of the ring, full DUCK_FULL_M on), full inside DUCK_INNER of the radius; trees
## up to DUCK_REACH_M beyond the radius are tested (a stem point 6 m up, seen from a low camera).
const DUCK_IN := 0.5
const DUCK_OUT := 0.25
const DUCK_UP: Array[float] = [1.5, 3.5, 6.0]
const DUCK_AHEAD_M := 0.3
const DUCK_FULL_M := 1.2
const DUCK_INNER := 0.25
const DUCK_REACH_M := 11.0
## The ghost's fade, in and out (the shaders' TREE_GHOST_EASE_S, which a test pins).
const GHOST_EASE_S := 0.2
## The shrink window's order: the spread of start times across the window, back to front on the
## way down and front to back on the way up, over the depth ORDER_SPAN_M either side of the centre.
const ORDER_S := 0.25
const ORDER_SPAN_M := 8.0
const WINDOW_GHOST := "ghost"
const WINDOW_SHRINK := "shrink"
const WINDOW_SHRINK_R2 := "shrink_r2"

## Off: rows go and come in one frame as before (the films' before half; the water give-way keeps
## its own switch, PainterTrees.water_ease).
static var settle_ease := true
## Prints each eased landing's kept, left and arrived trees (the films' diagnosis).
static var log_settle := false
## The brush window's look: WINDOW_GHOST (the default), WINDOW_SHRINK or WINDOW_SHRINK_R2.
static var window_mode := WINDOW_GHOST

## row -> the signed stamp (see the header).
var stamps: Dictionary = {}
## row -> the signed ghost stamp (see the header).
var ghosts: Dictionary = {}
## row -> true: a held-water shrink (it grows back once the give-way lets go).
var _water: Dictionary = {}
## row -> tree key: reached by the brush window (it comes back once the window leaves it).
var _duck: Dictionary = {}
## tree key -> true: shrinking out, erased once its shrink has run.
var _leaving: Dictionary = {}
## The window's last ground centre (its regrow order after it is let go).
var _centre := Vector3.ZERO
var _ticking := false
var _dirty := false
var _host: WeakRef = null


func _init(host: Object) -> void:
	_host = weakref(host)


## The share of its size a tree keeps `since` seconds into a shrink: 1 before, 0 from
## PainterTrees.WATER_EASE_S, (1 - t)^3 (1 + 3 t): no speed at either end and a long tail (round 1's
## smoothstep spent its last 40 percent in three frames once the water cut the foot).
static func keep(since: float) -> float:
	var t := clampf(since / PainterTrees.WATER_EASE_S, 0.0, 1.0)
	return pow(1.0 - t, 3.0) * (1.0 + 3.0 * t)


## The seconds into a shrink at which keep() is `k` (bisection; keep falls monotonically).
static func since_for(k: float) -> float:
	var lo := 0.0
	var hi := 1.0
	for i in 24:
		var mid := (lo + hi) * 0.5
		if keep(mid * PainterTrees.WATER_EASE_S) > k:
			lo = mid
		else:
			hi = mid
	return (lo + hi) * 0.5 * PainterTrees.WATER_EASE_S


## The share a stamp `stamp` keeps at clock `now` (the shaders' live_tree_keep for a stamped tree).
static func keep_at(stamp: float, now: float) -> float:
	if stamp > 0.0:
		return keep(now - stamp)
	if stamp < 0.0:
		return 1.0 - keep(now + stamp)
	return 1.0


## How far a tree has faded `since` seconds into its ghost: 0 before, 1 from GHOST_EASE_S, a
## smoothstep (the shaders' live_tree_ghost).
static func ghost_level(since: float) -> float:
	var t := clampf(since / GHOST_EASE_S, 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


## How far a ghost stamp `stamp` has faded its tree at clock `now`, 0 (as drawn) to 1.
static func ghost_at(stamp: float, now: float) -> float:
	if stamp > 0.0:
		return ghost_level(now - stamp)
	if stamp < 0.0:
		return 1.0 - ghost_level(now + stamp)
	return 0.0


## The seconds into a fade at which ghost_level() is `g` (bisection; it rises monotonically).
static func ghost_since(g: float) -> float:
	var lo := 0.0
	var hi := 1.0
	for i in 24:
		var mid := (lo + hi) * 0.5
		if ghost_level(mid * GHOST_EASE_S) < g:
			lo = mid
		else:
			hi = mid
	return (lo + hi) * 0.5 * GHOST_EASE_S


## How near the camera a tree whose foot is world `at` stands in a window centred on `centre`,
## 0 (ORDER_SPAN_M behind the centre or more) to 1 (that far in front), for a camera whose back
## axis is `back`. Pure.
static func front_of(at: Vector3, centre: Vector3, back: Vector3) -> float:
	return clampf(0.5 + (at - centre).dot(back) / (2.0 * ORDER_SPAN_M), 0.0, 1.0)


## One landing's trees as a log line: of the rows its cells held (`old` keys) and hold now (`fresh`
## key -> row), how many are kept, how many leave and how many arrive, and the species and place of
## each that leaves or arrives (`trees`: the host's drawn trees), so a release's swap can be read.
static func describe(old: Array, fresh: Dictionary, trees: Dictionary) -> String:
	var kept := 0
	var left := PackedStringArray()
	for key: Vector3i in old:
		if fresh.has(key):
			kept += 1
		elif trees.has(key):
			var p: Vector3 = trees[key]["pos"]
			left.append("%s@%.1f,%.1f" % [trees[key]["species"], p.x, p.z])
	var came := PackedStringArray()
	for key: Vector3i in fresh:
		if not old.has(key):
			var p: Vector3 = fresh[key]["pos"]
			came.append("%s@%.1f,%.1f" % [fresh[key]["species"], p.x, p.z])
	return (
		"PainterTreeSettle: f%d kept %d, left %d [%s], arrived %d [%s]"
		% [
			Engine.get_process_frames(),
			kept,
			left.size(),
			" ".join(left),
			came.size(),
			" ".join(came),
		]
	)


## The trees' clock: seconds since the engine started.
static func clock() -> float:
	return Time.get_ticks_usec() / 1e6


## True when row `row` is shrinking (water or leave).
func shrinking(row: int) -> bool:
	return stamps.get(row, 0.0) > 0.0


## True when row `row` is fading to its ghost or stands as one.
func ghosting(row: int) -> bool:
	return ghosts.get(row, 0.0) > 0.0


## True while any ghost stamp stands (the camera masses keep the full shader, which holds the
## ghost's dither).
func has_ghosts() -> bool:
	return not ghosts.is_empty()


## A held-water stamp: row `row` shrinks from second `start`, or keeps its running shrink.
func water(row: int, start: float) -> void:
	_water[row] = true
	if shrinking(row):
		return
	var now := clock()
	var k := keep_at(stamps.get(row, 0.0), now)
	_stamp(row, start if k >= 1.0 else now - since_for(k))


## The tree of `key` leaves: it shrinks from the size it has (a running shrink goes on) and is
## erased once the shrink has run (tick).
func leave(key: Vector3i) -> void:
	var host := _host.get_ref() as PainterTrees
	if host == null or not host.trees.has(key):
		return
	var row: int = host.trees[key]["row"]
	_water.erase(row)
	_duck.erase(row)
	_leaving[key] = true
	if not shrinking(row):
		var now := clock()
		_stamp(row, now - since_for(keep_at(stamps.get(row, 0.0), now)))
	_start()


## The tree of `key` is wanted again while it leaves: it grows back from the size it has.
func stay(key: Vector3i) -> void:
	if not _leaving.has(key):
		return
	_leaving.erase(key)
	var host := _host.get_ref() as PainterTrees
	if host != null and host.trees.has(key):
		_grow_from(host.trees[key]["row"], clock())


## A new tree in row `row` grows out of its foot from now (as drawn: the brush window ghosts it
## again on the next frame if it stands inside).
func arrive(row: int) -> void:
	_water.erase(row)
	_duck.erase(row)
	_put_ghost(row, 0.0)
	_stamp(row, -clock())
	_start()


## Forgets row `row` of the tree `key` (erased).
func forget(key: Vector3i, row: int) -> void:
	stamps.erase(row)
	ghosts.erase(row)
	_water.erase(row)
	_duck.erase(row)
	_leaving.erase(key)


## Forgets everything (the host's release).
func clear() -> void:
	stamps.clear()
	ghosts.clear()
	_water.clear()
	_duck.clear()
	_leaving.clear()


## How deep the brush window `window` (ground centre, radius; CanopyFade.brush_asked) reaches a tree
## whose foot is world `origin`, 0 to 1, for a camera whose back axis is `back` (the header's law,
## DUCK_*). Pure.
static func duck_depth(origin: Vector3, window: Vector4, back: Vector3) -> float:
	var r := window.w
	if r <= 0.0:
		return 0.0
	var o := origin - Vector3(window.x, window.y, window.z)
	var d := 1.0 - smoothstep(r * DUCK_INNER, r, Vector2(o.x, o.z).length())
	for up: float in DUCK_UP:
		var p := o + Vector3(0.0, up, 0.0)
		var ahead := p.dot(back)
		var across := (p - back * ahead).length()
		var column := smoothstep(DUCK_AHEAD_M, DUCK_AHEAD_M + DUCK_FULL_M, ahead)
		d = maxf(d, column * (1.0 - smoothstep(r * DUCK_INNER, r, across)))
	return d


## Each frame (the host's _on_frame): every tree the brush window `window`
## (CanopyFade.brush_asked, w 0 when let go) reaches fades to its ghost or ducks into its foot
## (window_mode) on its own stamp, and each it leaves comes back the same way, so neither the
## ring's sweep nor a hop to a new stroke changes a tree in one frame (a tree the held water or a
## landing holds keeps that). `to_world`: the trees' map frame; `back`: the camera's back axis.
func brush(to_world: Transform3D, window: Vector4, back: Vector3) -> void:
	var host := _host.get_ref() as PainterTrees
	if host == null or (window.w <= 0.0 and _duck.is_empty() and ghosts.is_empty()):
		return
	var now := clock()
	var inside := {}
	var front := {}
	if window.w > 0.0:
		_centre = Vector3(window.x, window.y, window.z)
		var reach := window.w + DUCK_REACH_M
		var c := to_world.affine_inverse() * _centre
		for bush: bool in [false, true]:
			var store: Dictionary = host.bush_cells if bush else host.cells
			var m: float = PainterTrees.BUSH_CELL_M if bush else PainterTrees.CELL_M
			for cx in range(floori((c.x - reach) / m), floori((c.x + reach) / m) + 1):
				for cz in range(floori((c.z - reach) / m), floori((c.z + reach) / m) + 1):
					var cell: Dictionary = store.get(Vector2i(cx, cz), {})
					for key: Vector3i in cell.get("keys", {}):
						var row: int = host.trees[key]["row"]
						var at := to_world * (host.trees[key]["pos"] as Vector3)
						var need := DUCK_OUT if _duck.has(row) else DUCK_IN
						if duck_depth(at, window, back) >= need:
							inside[row] = key
							front[row] = front_of(at, _centre, back)
	if window_mode == WINDOW_GHOST:
		_brush_ghost(inside, now)
	else:
		_brush_shrink(to_world, inside, front, back, now)
	flush()


## The ghost window's frame (brush): the rows `inside` fade to their ghost, every other ghost comes
## back (a row a landing took off the window's list too).
func _brush_ghost(inside: Dictionary, now: float) -> void:
	for row: int in _duck.keys():
		if not inside.has(row):
			_duck.erase(row)
	for row: int in ghosts.keys():
		if ghosting(row) and not inside.has(row):
			var g := ghost_at(ghosts[row], now)
			_put_ghost(row, -(now - ghost_since(1.0 - g)))
	for row: int in inside:
		_duck[row] = inside[row]
		if not ghosting(row):
			_put_ghost(row, now - ghost_since(ghost_at(ghosts.get(row, 0.0), now)))


## The shrink window's frame (brush): the rows `inside` duck into their foot, back to front by
## `front` (row -> front_of; WINDOW_SHRINK_R2: all at once), and each the window leaves grows back
## front to back.
func _brush_shrink(
	to_world: Transform3D, inside: Dictionary, front: Dictionary, back: Vector3, now: float
) -> void:
	var host := _host.get_ref() as PainterTrees
	var ordered := window_mode == WINDOW_SHRINK
	for row: int in _duck.keys():
		if inside.has(row):
			continue
		var key: Vector3i = _duck[row]
		_duck.erase(row)
		if not _water.has(row) and not _leaving.has(key):
			var wait := 0.0
			if ordered and host.trees.has(key):
				var at := to_world * (host.trees[key]["pos"] as Vector3)
				wait = ORDER_S * (1.0 - front_of(at, _centre, back))
			_grow_from(row, now, wait)
	for row: int in inside:
		if _leaving.has(inside[row]):
			continue
		_duck[row] = inside[row]
		if not shrinking(row):
			var k := keep_at(stamps.get(row, 0.0), now)
			var wait: float = ORDER_S * front[row] if ordered and k >= 1.0 else 0.0
			_stamp(row, now + wait - since_for(k))


## How many trees the brush window reaches now (tests).
func ducked_count() -> int:
	return _duck.size()


## How many trees are leaving now (tests).
func leaving_count() -> int:
	return _leaving.size()


## Uploads the tree table when a stamp changed since the last upload and keeps the clock running.
func flush() -> void:
	var host := _host.get_ref() as PainterTrees
	if host == null or not _dirty:
		return
	_dirty = false
	host.upload_table()
	if not stamps.is_empty() or not ghosts.is_empty():
		host.set_clock(clock())
	_start()


func _stamp(row: int, stamp: float) -> void:
	stamps[row] = stamp
	var host := _host.get_ref() as PainterTrees
	if host != null:
		host.put_stamp(row, stamp)
	_dirty = true


func _put_ghost(row: int, stamp: float) -> void:
	if stamp == 0.0:
		if not ghosts.has(row):
			return
		ghosts.erase(row)
	else:
		ghosts[row] = stamp
	var host := _host.get_ref() as PainterTrees
	if host != null:
		host.put_ghost(row, stamp)
	_dirty = true


## Row `row` grows back from the size it has; a tree that is gone waits `wait` seconds first (the
## shrink window's order; a tree part way down turns at once, so it never jumps).
func _grow_from(row: int, now: float, wait: float = 0.0) -> void:
	var k := keep_at(stamps.get(row, 0.0), now)
	if k >= 1.0:
		stamps.erase(row)
		var host := _host.get_ref() as PainterTrees
		if host != null:
			host.put_stamp(row, 0.0)
		_dirty = true
		return
	_stamp(row, -(now + (wait if k <= 0.0 else 0.0) - since_for(1.0 - k)))


func _start() -> void:
	if _ticking or (stamps.is_empty() and ghosts.is_empty()):
		return
	_ticking = true
	Engine.get_main_loop().process_frame.connect(tick, CONNECT_ONE_SHOT)


## Each frame while a stamp stands: the held water's shrinks grow back once its give-way lets go,
## the leaving trees whose shrink has run are erased, the finished grows and ghosts are cleared, and
## the materials' clock follows (0 once no stamp stands).
func tick() -> void:
	_ticking = false
	var host := _host.get_ref() as PainterTrees
	if host == null or not host.is_active():
		return
	var now := clock()
	if not _water.is_empty() and (not WaterGrid.plants_on or WaterGrid.strength() < 1.0):
		for row: int in _water:
			if stamps.has(row) and not _duck.has(row):
				_grow_from(row, now)
		_water.clear()
	var dirty := {}
	for key: Vector3i in _leaving.keys():
		if not host.trees.has(key):
			_leaving.erase(key)
			continue
		var row: int = host.trees[key]["row"]
		if keep_at(stamps.get(row, 0.0), now) > 0.0:
			continue
		if host.erase_left(key, dirty):
			continue
		_leaving.erase(key)
		_grow_from(row, now)
	for row: int in stamps.keys():
		var stamp: float = stamps[row]
		if stamp < 0.0 and now + stamp >= PainterTrees.WATER_EASE_S:
			stamps.erase(row)
			host.put_stamp(row, 0.0)
			_dirty = true
	for row: int in ghosts.keys():
		var g: float = ghosts[row]
		if g < 0.0 and now + g >= GHOST_EASE_S:
			_put_ghost(row, 0.0)
	host.rebuild_cells(dirty)
	if _dirty:
		_dirty = false
		host.upload_table()
	host.set_clock(now if not (stamps.is_empty() and ghosts.is_empty()) else 0.0)
	if log_settle and not dirty.is_empty():
		print("PainterTreeSettle: erased left trees, %d stamps stand" % stamps.size())
	_start()
