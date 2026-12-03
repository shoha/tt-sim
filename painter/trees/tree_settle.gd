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
## - the brush window reaching it (brush: a brush whose mode fades the canopy), a ghost stamp;
## - a landing that drops its row (leave(): the finished scatter over a released stroke, an erase
##   brush, a swap's old tree), a shrink after which the tree is erased;
## - a landing that brings a new row (arrive(): the finished scatter's new trees, a paint brush, a
##   swap's new tree), a grow from the foot.
## A change of direction starts from the size the tree has reached (since_for), so a tree a landing
## brings back while it leaves, or that leaves while it grows, never jumps. A tree whose row is in
## both states is not touched: a kept tree finishes its own grow-back.
##
## The brush window (card tree-settle) shows the author the ground under the brush as a ghost: it
## leaves every tree where it stands, and a tree the window reaches fades in place, trunk and crown
## together, to a faint pale wash of itself over GHOST_EASE_S, on its own ghost stamp (texel 6 w,
## PainterTrees.GHOST_TEXEL, signed as the shrink's: above 0 fading since that second, below 0
## coming back since minus it), and comes back the same way once the window leaves it. Nothing
## moves, so the window reads as a calm veil rather than trees dying (rounds 2 and 3 ducked trees
## into their feet instead: a hidden tree flashed into view as the one before it went). The wash is
## true translucency (glass, round 5): a next pass draws it once, an even TREE_GLASS_ALPHA (0.5) of
## itself, each screen pixel claiming stencil value 2 (GLASS_STENCIL) so overlapping strokes and
## crowns take one wash. Round 14 cross-fades the passes by one ordered dither (tree_glass_pixel):
## over the ease the camera pass dithers a ghosted tree out pixel by pixel, instead of dropping it
## whole, and the wash draws exactly the pixels it gave up. A material with no glass variant (bare,
## burning) keeps round 3's screen dither.

## Round 16 (a probe, the owner picks; docs/systems/terraform.md "The brush window's modes"): which
## brush window the trees show while a press is held (window_mode). HOLE is the window before card
## tree-settle (crowns open by pieces over kept trunks; brush_duck off), GHOST the ghost wash above
## with A's crown selection (crown_depth), CUTAWAY (B) every tree part fading per pixel in a soft
## screen disc round the brush (the shaders' tree_cutaway), PARTING (C) the trees leaning out of the
## camera's line to the brush (tree_part). B and C ease a strength the CPU publishes (window_ease).
enum WindowMode { HOLE, GHOST, CUTAWAY, PARTING }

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
## The held water's regrow (round 19, _regrow): once the give-way lets go, the trees it shrank grow
## back by depth, the shallowest at once and the deepest this much later, each over
## PainterTrees.WATER_EASE_S, so the release's trees rise over about 0.8 s, the length of
## WaterGrid.RELEASE_FADE_S, instead of all starting in one frame (round 18's film: a 44k px lurch
## in three frames on the river, brisk pairs on the pond).
const REGROW_STAGGER_S := 0.35
## A row the finished scatter drops by the water's own rule leaves on its own slower ease (round 21:
## the new shore's wetness takes the tree density to 0 on rows up to about 2 m from the water,
## outside the held water, so they stand through the hold and go once the scatter lands; round 20's
## film showed two such crowns on the held water's 0.45 s shrink as one 20k px bell). From the size
## it has, keep()'s curve stretched over LEAVE_EASE_S (no speed at either end), each leave starting
## LEAVE_STAGGER_S after the last, nearest the brush window's last centre first, so two crowns never
## shrink together. The CPU re-stamps such a row every frame (leave_keep, stamp_for, tick); a row
## already shrinking in the held water keeps its own shrink. The stagger puts the next crown's
## fastest fall (a third of the ease in) past the last one's (tree-swap, 2026-12-03: at 0.3 s two
## pond-shore oaks overlapped into an 11k px peak).
const LEAVE_EASE_S := 0.95
const LEAVE_STAGGER_S := 0.5
## The ghost's glass passes (glass): drawn after the water and every other transparent surface.
const GLASS_PRIORITY := 100
## The stencil value both glass passes read and write (stencil_mode read, write,
## compare_not_equal), so a pixel takes one wash however many strokes and ghosted crowns cover
## it. Godot's stencil_mode has no mask, so this is a whole value, not a bit: the only other user
## is TokenGhost.GROUND_STENCIL (1), which the ground writes in the opaque pass and the token
## ghost's line pass reads at render_priority 8, before these passes (GLASS_PRIORITY) overwrite
## it. Shaders cannot read this constant; test_tree_settle checks that the two glass shaders use
## it and that nothing else does.
const GLASS_STENCIL := 2
const GLASS_BLOCK_SHADER := "res://painter/shaders/painter_tree_blockin_glass.gdshader"
const GLASS_STROKE_SHADER := "res://painter/shaders/painter_tree_stroke_glass.gdshader"
## The two glass shaders, held for the whole run (PainterWarmup compiles them at load): a ghost's
## passes come and go, and a shader no material holds is freed and compiled again at its next load,
## which cost round 5 a 190 ms frame at every ghost start.
const GLASS_BLOCK := preload("res://painter/shaders/painter_tree_blockin_glass.gdshader")
const GLASS_STROKE := preload("res://painter/shaders/painter_tree_stroke_glass.gdshader")

## Off: rows go and come in one frame as before (the films' before half; the water give-way keeps
## its own switch, PainterTrees.water_ease).
static var settle_ease := true
## Prints each eased landing's kept, left and arrived trees (the films' diagnosis).
static var log_settle := false
## The ghost drawn as true translucency (glass, round 5); off keeps round 3's screen dither.
static var ghost_glass := true
## The brush window the trees show (round 17: the cutaway, the critic's pick; the ghost and the
## parting stay behind this switch until the owner answers).
static var window_mode := WindowMode.CUTAWAY
## A's selection: a tree joins the ghost when its crown covers the ring on screen (crown_depth), not
## only by its foot and stem (duck_depth); off is round 15's selection.
static var crown_select := true
## Base material instance id -> its glass wash pass: built at the material's first ghost and
## kept, so a later ghost start copies no material (_glass_pass).
static var _glass_cache: Dictionary = {}

## row -> the signed stamp (see the header).
var stamps: Dictionary = {}
## row -> the signed ghost stamp (see the header).
var ghosts: Dictionary = {}
## row -> the seconds its held-water shrink waited behind the deepest trees (0 deepest,
## PainterTrees.WATER_STAGGER_S shallowest): it grows back once the give-way lets go (_regrow).
var _water: Dictionary = {}
## row -> tree key: reached by the brush window (it comes back once the window leaves it).
var _duck: Dictionary = {}
## tree key -> true: shrinking out, erased once its shrink has run.
var _leaving: Dictionary = {}
## The window's last ground centre (its regrow order after it is let go).
var _centre := Vector3.ZERO
## tree key -> [start second (INF while queued), size at the leave]: a slow leave (LEAVE_EASE_S).
var _exit: Dictionary = {}
## Slow leaves waiting for their start (_assign, at the next tick).
var _queue: Array[Vector3i] = []
## The earliest second the next slow leave may start.
var _next_leave := 0.0
## The last logged count of trees the window reaches by foot, by crown, by crown only (log_settle).
var _census := Vector3i.ZERO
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


## The share of its size a slow leave keeps at clock `now`: `k0` (its size at the leave) until
## `start`, then k0 times keep()'s curve stretched over LEAVE_EASE_S, 0 from its end. Pure.
static func leave_keep(start: float, k0: float, now: float) -> float:
	var u := clampf((now - start) / LEAVE_EASE_S, 0.0, 1.0)
	return k0 * pow(1.0 - u, 3.0) * (1.0 + 3.0 * u)


## The shrink stamp that draws keep `k` at clock `now` (keep_at(stamp_for(k, now), now) is k; at 0
## exactly the shrink's end, so the tree reads as gone). Pure.
static func stamp_for(k: float, now: float) -> float:
	return now - (PainterTrees.WATER_EASE_S if k <= 0.0 else since_for(k))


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


## Hangs the ghost's glass pass on `base` (a tree material) while `on`, else takes it off: one
## wash, a copy of `base` under the glass shader, that draws the ghosted trees pale over whatever
## stands behind them. Round 11: no depth mask pass before it any more. The mask wrote the nearest
## ghosted depth so a crown read as one even wash, but from some frames of a held pond its depth
## hid a ghosted tree that no wash then drew (the films' pop: a tree gone whole for good); the cost
## of the wash alone is a denser veil where ghosted crowns overlap (r10f). Every uniform write on
## a tree material goes through set_param, so the wash never disagrees with its base. A material
## without a glass variant (bare, burning) keeps the screen dither.
static func glass(base: ShaderMaterial, on: bool) -> void:
	if base == null or base.shader == null:
		return
	var path := base.shader.resource_path
	var want: Shader = null
	if path == PainterTrees.BLOCKIN_SHADER:
		want = GLASS_BLOCK
	elif path == PainterTrees.STROKE_SHADER:
		want = GLASS_STROKE
	if not on or want == null:
		if base.next_pass != null:
			base.next_pass = null
			base.set_shader_parameter(&"ghost_glass", 0.0)
		return
	if base.next_pass != null:
		return
	base.next_pass = _glass_pass(base, want)
	base.set_shader_parameter(&"ghost_glass", 1.0)


## Sets uniform `uniform_name` to `value` on tree material `m` and on its glass wash, hung or kept
## in the cache: the one path for a tree material's uniform writes once it is built, so the wash
## reads what its base reads at every frame, not only from its next ghost start.
static func set_param(m: ShaderMaterial, uniform_name: StringName, value: Variant) -> void:
	m.set_shader_parameter(uniform_name, value)
	var wash: ShaderMaterial = _glass_cache.get(m.get_instance_id())
	if wash != null:
		wash.set_shader_parameter(uniform_name, value)
	var n := m.next_pass as ShaderMaterial
	while n != null:
		if n != wash:
			n.set_shader_parameter(uniform_name, value)
		n = n.next_pass as ShaderMaterial


## The wash pass of `base` under shader `want`: built once per material and kept, and brought
## level with all of `base`'s uniforms at each later ghost start (a write that bypassed set_param,
## such as a material built before its wash, cannot leave it stale).
static func _glass_pass(base: ShaderMaterial, want: Shader) -> ShaderMaterial:
	var id := base.get_instance_id()
	var wash: ShaderMaterial = _glass_cache.get(id)
	if wash != null and wash.shader == want:
		for u: Dictionary in base.shader.get_shader_uniform_list():
			wash.set_shader_parameter(u.name, base.get_shader_parameter(u.name))
		return wash
	wash = base.duplicate() as ShaderMaterial
	wash.shader = want
	wash.render_priority = GLASS_PRIORITY
	for k: int in _glass_cache.keys():
		if not is_instance_id_valid(k):
			_glass_cache.erase(k)
	_glass_cache[id] = wash
	return wash


## A held-water stamp: row `row` shrinks from second `start`, or keeps its running shrink.
func water(row: int, start: float) -> void:
	var now := clock()
	if not _water.has(row):
		_water[row] = clampf(start - now, 0.0, PainterTrees.WATER_STAGGER_S)
	if shrinking(row):
		return
	var k := keep_at(stamps.get(row, 0.0), now)
	_stamp(row, start if k >= 1.0 else now - since_for(k))


## The tree of `key` leaves: a running shrink (the held water's) goes on; a standing tree queues a
## slow leave from the size it has (LEAVE_EASE_S, started by _assign). Erased once its shrink has
## run (tick).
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
		var k0 := keep_at(stamps.get(row, 0.0), now)
		if k0 > 0.0 and not _exit.has(key):
			_exit[key] = [INF, k0]
			_queue.append(key)
		_stamp(row, stamp_for(k0, now))
	_start()


## The tree of `key` is wanted again while it leaves: it grows back from the size it has.
func stay(key: Vector3i) -> void:
	if not _leaving.has(key):
		return
	_leaving.erase(key)
	_exit.erase(key)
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
	_exit.erase(key)


## Forgets everything (the host's release).
func clear() -> void:
	stamps.clear()
	ghosts.clear()
	_water.clear()
	_duck.clear()
	_leaving.clear()
	_exit.clear()
	_queue.clear()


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


## How deep the brush window `window` reaches a tree by its crown (round 16, A): the crown's sphere
## (world centre `crown`, radius `crown_r`) against the column from the ring to the camera whose
## back axis is `back`: full once the sphere covers the ring's middle, 0 once it clears the ring or
## stands behind it. Pure.
static func crown_depth(crown: Vector3, crown_r: float, window: Vector4, back: Vector3) -> float:
	var r := window.w
	if r <= 0.0 or crown_r <= 0.0:
		return 0.0
	var o := crown - Vector3(window.x, window.y, window.z)
	var ahead := o.dot(back)
	var across := (o - back * ahead).length()
	var front := smoothstep(-r, 0.0, ahead)
	return front * (1.0 - smoothstep(crown_r + r * DUCK_INNER, crown_r + r, across))


## The strength ease (in, out seconds) of a mode with a steady window (CanopyFade.step_steady):
## the cutaway in 0.3 s and out 0.45 s, the parting 0.3 s each way; zero for the others.
static func window_ease(mode: WindowMode) -> Vector2:
	match mode:
		WindowMode.CUTAWAY:
			return Vector2(0.3, 0.45)
		WindowMode.PARTING:
			return Vector2(0.3, 0.3)
	return Vector2.ZERO


## Each frame (the host's _on_frame): every tree the brush window `window`
## (CanopyFade.brush_asked, w 0 when let go) reaches fades to its ghost on its own stamp, and each
## it leaves comes back the same way, so neither the
## ring's sweep nor a hop to a new stroke changes a tree in one frame (a tree the held water or a
## landing holds keeps that). `to_world`: the trees' map frame; `back`: the camera's back axis.
func brush(to_world: Transform3D, window: Vector4, back: Vector3) -> void:
	var host := _host.get_ref() as PainterTrees
	if host == null or (window.w <= 0.0 and _duck.is_empty() and ghosts.is_empty()):
		return
	var now := clock()
	var inside := {}
	# The other modes walk the trees only to log the census (the diagnosis of round 16).
	if window.w > 0.0 and (window_mode == WindowMode.GHOST or log_settle):
		_centre = Vector3(window.x, window.y, window.z)
		var reach := window.w + DUCK_REACH_M
		var c := to_world.affine_inverse() * _centre
		var census := Vector3i.ZERO
		for bush: bool in [false, true]:
			var store: Dictionary = host.bush_cells if bush else host.cells
			var m: float = PainterTrees.BUSH_CELL_M if bush else PainterTrees.CELL_M
			for cx in range(floori((c.x - reach) / m), floori((c.x + reach) / m) + 1):
				for cz in range(floori((c.z - reach) / m), floori((c.z + reach) / m) + 1):
					var cell: Dictionary = store.get(Vector2i(cx, cz), {})
					for key: Vector3i in cell.get("keys", {}):
						var tree: Dictionary = host.trees[key]
						var row: int = tree["row"]
						var pos: Vector3 = tree["pos"]
						var need := DUCK_OUT if _duck.has(row) else DUCK_IN
						var foot := duck_depth(to_world * pos, window, back) >= need
						var d: Dictionary = tree.get("d", {})
						var cr: Vector3 = d.get("crown_r", Vector3.ZERO)
						var crown_at: Vector3 = to_world * (pos + d.get("crown_c", Vector3.ZERO))
						var wide := maxf(cr.x, cr.z) * to_world.basis.get_scale().x
						var crowned := crown_depth(crown_at, wide, window, back) >= need
						census += Vector3i(int(foot), int(crowned), int(crowned and not foot))
						if foot or (crown_select and crowned):
							inside[row] = key
		if log_settle and census != _census:
			_census = census
			print("brush window: foot law %d, crown law %d, crown only %d" % [census.x, census.y, census.z])
	elif _census != Vector3i.ZERO:
		_census = Vector3i.ZERO
	if window_mode != WindowMode.GHOST:
		inside.clear()
	_brush_ghost(inside, now)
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


## Row `row` grows back from the size it has (a tree part way down turns at once, so it never
## jumps).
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


## Row `row`, whose held-water shrink waited `press_delay` seconds behind the deepest trees, grows
## back as the give-way lets go: a tree fully down waits REGROW_STAGGER_S times its depth share
## (the deepest last), on a grow stamp in the future (keep_at reads 0 until it starts); a tree not
## yet down turns at once from the size it has (_grow_from), so none jumps.
func _regrow(row: int, now: float, press_delay: float) -> void:
	if keep_at(stamps.get(row, 0.0), now) > 0.0:
		_grow_from(row, now)
		return
	_stamp(row, -(now + regrow_wait(press_delay)))


## The seconds after the give-way lets go at which a tree whose shrink waited `press_delay` behind
## the deepest starts to grow back (_regrow's wait for a tree fully down). Pure.
static func regrow_wait(press_delay: float) -> float:
	return REGROW_STAGGER_S * (1.0 - clampf(press_delay / PainterTrees.WATER_STAGGER_S, 0.0, 1.0))


## Gives each queued slow leave its start: nearest the brush window's last centre first, each
## LEAVE_STAGGER_S after the one before (and never before `now`).
func _assign(host: PainterTrees, now: float) -> void:
	if _queue.is_empty():
		return
	var at := Vector2(_centre.x, _centre.z)
	var keys: Array = _queue.filter(
		func(k: Vector3i) -> bool: return _exit.has(k) and host.trees.has(k)
	)
	_queue.clear()
	var gap := LEAVE_STAGGER_S
	if PainterTreeCorridor.enabled:
		# The riparian corridor (card canopy-water round 2): the bank first, outward, the whole
		# queue within its SPAN_S (rows in the water itself count as at the bank).
		var by := PainterTreeCorridor.dropped
		keys.sort_custom(
			func(a: Vector3i, b: Vector3i) -> bool:
				return float(by.get(a, 0.0)) < float(by.get(b, 0.0))
		)
		gap = minf(LEAVE_STAGGER_S, PainterTreeCorridor.SPAN_S / maxf(keys.size(), 1.0))
	else:
		keys.sort_custom(
			func(a: Vector3i, b: Vector3i) -> bool:
				return _ground_at(host, a).distance_to(at) < _ground_at(host, b).distance_to(at)
		)
	for key: Vector3i in keys:
		var start := maxf(now, _next_leave)
		(_exit[key] as Array)[0] = start
		_next_leave = start + gap


static func _ground_at(host: PainterTrees, key: Vector3i) -> Vector2:
	var p: Vector3 = host.trees[key]["pos"]
	return Vector2(p.x, p.z)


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
				_regrow(row, now, _water[row])
		_water.clear()
	var dirty := {}
	_assign(host, now)
	for key: Vector3i in _leaving.keys():
		if not host.trees.has(key):
			_leaving.erase(key)
			_exit.erase(key)
			continue
		var row: int = host.trees[key]["row"]
		if _exit.has(key):
			var e: Array = _exit[key]
			_stamp(row, stamp_for(leave_keep(e[0], e[1], now), now))
		if keep_at(stamps.get(row, 0.0), now) > 0.0:
			continue
		if host.erase_left(key, dirty):
			continue
		_leaving.erase(key)
		_exit.erase(key)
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
