class_name PainterTreeSettle
extends RefCounted
## The painted trees' eased changes (cards tree-giveway-ease and tree-settle; docs/systems/painter.md
## "Trees settle"): no tree swaps, appears or vanishes in one frame. Each tree's row in the tree
## table carries one stamp (texel 7 w, PainterTrees.WATER_TEXEL) that the shaders' live_tree_keep
## reads on the trees' own clock (the materials' water_clock, set each frame while a stamp stands, 0
## otherwise, which also keeps the shaders' check off): above 0 the tree has shrunk into its foot
## since that second, below 0 it has grown out of its foot since minus that second, each over
## PainterTrees.WATER_EASE_S (keep(): a soft start and a long soft tail, the last part of the height
## moving the least).
##
## Three things stamp a tree:
## - the held water reaching it (water_reached: deepest first), a shrink that grows back once the
##   give-way lets go (the release's fade, an undo, a cancel: WaterGrid.plants_on drops);
## - a landing that drops its row (leave(): the finished scatter over a released stroke, an erase
##   brush, a swap's old tree), a shrink after which the tree is erased;
## - a landing that brings a new row (arrive(): the finished scatter's new trees, a paint brush, a
##   swap's new tree), a grow from the foot.
## A change of direction starts from the size the tree has reached (since_for), so a tree a landing
## brings back while it leaves, or that leaves while it grows, never jumps. A tree whose row is in
## both states is not touched: a kept tree finishes its own grow-back.

## Off: rows go and come in one frame as before (the films' before half; the water give-way keeps
## its own switch, PainterTrees.water_ease).
static var settle_ease := true
## Prints each eased landing's kept, left and arrived trees (the films' diagnosis).
static var log_settle := false

## row -> the signed stamp (see the header).
var stamps: Dictionary = {}
## row -> true: a held-water shrink (it grows back once the give-way lets go).
var _water: Dictionary = {}
## tree key -> true: shrinking out, erased once its shrink has run.
var _leaving: Dictionary = {}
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


## A new tree in row `row` grows out of its foot from now.
func arrive(row: int) -> void:
	_water.erase(row)
	_stamp(row, -clock())
	_start()


## Forgets row `row` of the tree `key` (erased).
func forget(key: Vector3i, row: int) -> void:
	stamps.erase(row)
	_water.erase(row)
	_leaving.erase(key)


## Forgets everything (the host's release).
func clear() -> void:
	stamps.clear()
	_water.clear()
	_leaving.clear()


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
	if not stamps.is_empty():
		host.set_clock(clock())
	_start()


func _stamp(row: int, stamp: float) -> void:
	stamps[row] = stamp
	var host := _host.get_ref() as PainterTrees
	if host != null:
		host.put_stamp(row, stamp)
	_dirty = true


func _grow_from(row: int, now: float) -> void:
	var k := keep_at(stamps.get(row, 0.0), now)
	if k >= 1.0:
		stamps.erase(row)
		var host := _host.get_ref() as PainterTrees
		if host != null:
			host.put_stamp(row, 0.0)
		_dirty = true
		return
	_stamp(row, -(now - since_for(1.0 - k)))


func _start() -> void:
	if _ticking or stamps.is_empty():
		return
	_ticking = true
	Engine.get_main_loop().process_frame.connect(tick, CONNECT_ONE_SHOT)


## Each frame while a stamp stands: the held water's shrinks grow back once its give-way lets go,
## the leaving trees whose shrink has run are erased, the finished grows are cleared, and the
## materials' clock follows (0 once no stamp stands).
func tick() -> void:
	_ticking = false
	var host := _host.get_ref() as PainterTrees
	if host == null or not host.is_active():
		return
	var now := clock()
	if not _water.is_empty() and (not WaterGrid.plants_on or WaterGrid.strength() < 1.0):
		for row: int in _water:
			if stamps.has(row):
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
	host.rebuild_cells(dirty)
	if _dirty:
		_dirty = false
		host.upload_table()
	host.set_clock(now if not stamps.is_empty() else 0.0)
	if log_settle and not dirty.is_empty():
		print("PainterTreeSettle: erased left trees, %d stamps stand" % stamps.size())
	_start()
