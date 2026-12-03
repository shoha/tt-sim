class_name TerraWaterField
extends RefCounted
## The water field from the derive (card terraform-p3-water; the production form of spike
## terraform-s2-cpu's TerraPaintedWater, 74cc9c1c; docs/systems/terraform.md "Water from the
## derive"): a WaterField whose INPUTS come from the derive's water level WL, ground H2, water
## records and fall records instead of from the bridged document's bodies, finished by WaterField's
## own passes (the buried rings, depth, slopes and white, the exact waterline), so it draws through
## PainterWaterField and painter_water.gdshader as today's field does.
##
## The model. Per document sample (the derive's even samples): the surface is WL where WL stands
## over the ground (a reach's level, on a chute's ramp the chute's line, a pond's level), DRY
## elsewhere. Each river of water_records() (its downstream line, its carve's level line "chute",
## its half width and depth) gets an arc table the way WaterFieldStroke.table makes one: the surface
## along the arc is the level line (a chute eases down its ramp, as WL does there), and below a
## fall record's lip it follows WaterCarve.fall_shape, today's soft lip (the water curves over and
## down, never a step); the riffle white, the brink and face core, the foot foam and the foot
## coordinate are WaterFieldStroke.table's formulas over the record's drop. The native fill
## (TerraDerive.water_fill) writes the river's surface, owner, flow coordinate, lateral, foot and
## white on the samples its course raster holds (native water_raster, as RiverProfile.field's).
## The field's spill and calm stay 0 (the derive's carve holds every level), its events empty.
##
## Threads. snapshot() copies what the fill reads (H2 and WL at the document's samples, the
## records) on the main thread; update_from() then reads only the snapshot and this object's
## field, so it runs on a worker while the derive goes on.
##
## Landings (PainterWaterField.follow). take() keeps the document-grid H2 and WL of the last take
## and writes the derive's into them in place (TerraDerive.write_doc, a native compare of the
## grid), so it says where the ground or the level moved; a river whose record moved (its line, its
## chute, its width or depth) or a fall that moved adds the stretch that moved, grown by the reach
## its white and foot carry downstream (TAIL_M), since a fall's drop moves the foam below it where
## neither H2 nor WL moved. A rect update over that equals a whole build (test_terra_water_follow).

## Points of a river's line within this of a fall record's midpoint name its step.
const FALL_MATCH_M := 1.0
## How far a moved stretch of a river (or a moved fall) reaches round it: the fall's foot, its
## foam's decay and the riffle white's carry downstream.
const TAIL_M := 6.0
## A bank sample is the river's where its WL stands within this of the river's own surface.
const OWN_LEVEL_M := 0.35
## The flow map's speed scale (the spike's).
const FLOW_SPEED := 0.8
## A riffle's white at its step (card water-data-model W1g; WaterFieldStroke.RIFFLE_WHITE, 0.6, on
## the document path). The shader whitens where its world blob noise stands over 1 - energy^1.3: at
## 0.6 (0.52 after the power) the step sat on the noise's median, so a step drew one slab where the
## noise ran high and two to four specks where it ran low, on a straight as on a bend (a clock sweep
## of one straight 4 % step: one slab, then two or three pieces). At 0.9 the step itself is white
## whatever the noise, and its carried tail (RIFFLE_CARRY_M) breaks into the blobs as it fades.
const RIFFLE_WHITE := 0.9
## A held landing's share of the way a river's level falls toward the derive's (card
## fall-handover-ground round 8; held_level): 0.12 a frame closes 95 % of a fall in about 24 frames,
## half a second, so a reach the tip window re-solves lower drains instead of dropping in one frame.
const HELD_EASE := 0.12
## The most a held landing raises a sample's white water (energy) or curtain share (steep): white
## grows in over at least 8 frames (round 8: a switch's chute streaked the pool's front in one).
const WHITE_GROW := 0.12

## The held rules above on (the default) or off (a held landing shows the derive's own levels and
## white, as a settled one does): the switch of an in-run A/B (round 9).
static var held_rules := true
## Which held rules run while held_rules is on, for a bisection (round 11): 1 the eased arc tables,
## 2 the head pool's WL hold, 4 the white's grow.
static var held_parts := 7

## The field: WaterField's arrays, filled from the derive.
var field := WaterField.new()
## The flow map, RG8 over the field's grid: the owning segment's direction (128, 128 still).
var flow := PackedByteArray()
## Milliseconds by part of the last update: {"tables", "fill", "derive", "shore", "total"}.
var timings := {}
## The rivers of the last update: {"id", "points", "arc", "hw", "depth", "widths", "total",
## "table", "steps"} each.
var rivers: Array[Dictionary] = []
## A held stroke's shown levels (card fall-handover-ground round 8; see update_from): per river id
## its eased arc table's level, and per document sample of a held river's head pool the WL shown.
## Replaced whole by each update (so a clone shares them), emptied by a settled one.
var held_tables: Dictionary = {}
var held_heads: Dictionary = {}

## take()'s base: the document-grid H2 and WL, the water records and falls of the last take.
var _h := PackedFloat32Array()
var _wl := PackedFloat32Array()
var _records: Dictionary = {}
var _falls := PackedFloat32Array()


## A copy that shares nothing writable with this one (PainterWaterField.clone_field for the field;
## the rivers are replaced whole by each update, so shared), for an update on a worker.
func clone() -> TerraWaterField:
	var c := TerraWaterField.new()
	c.field = PainterWaterField.clone_field(field)
	c.flow = flow.duplicate()
	c.rivers = rivers
	c.held_tables = held_tables
	c.held_heads = held_heads
	c.timings = timings.duplicate()
	return c


## What moved in `derive` (main thread, the derive idle) since the last take() over `doc`'s grid:
## {"snap": snapshot()'s form, its arrays copies of the kept ones; "rect": the document samples
## to redo (the whole grid on the first take), empty when nothing moved; "usec"}. `held`: a held
## stroke's landing (the snapshot says so, and update_from eases its levels).
func take(derive: Object, doc: MapDocument, held := false) -> Dictionary:
	var started := Time.get_ticks_usec()
	var grid := Rect2i(Vector2i.ZERO, Vector2i(doc.samples_x(), doc.samples_z()))
	var records: Dictionary = derive.call("water_records")
	var falls: PackedFloat32Array = derive.call("falls")
	var rect := Rect2i()
	if _h.size() != grid.get_area() or _wl.size() != grid.get_area():
		_h = derive.call("doc_heights")
		_wl = derive.call("doc_water")
		rect = grid
	else:
		var moved_h: Rect2i = derive.call("write_doc", "H2", Rect2i(), _h)
		var moved_wl: Rect2i = derive.call("write_doc", "WL", Rect2i(), _wl)
		rect = MaskBrush.merge_rect(moved_h, moved_wl)
		if records != _records or falls != _falls:
			var moved := _moved_rivers(_records, records, _falls, falls, field)
			rect = MaskBrush.merge_rect(rect, moved.intersection(grid))
	_records = records
	_falls = falls
	var snap := {
		"h": _h.duplicate(),
		"wl": _wl.duplicate(),
		"records": records,
		"falls": falls,
		"derive": derive,
		"held": held,
	}
	return {"snap": snap, "rect": rect, "usec": Time.get_ticks_usec() - started}


## The document samples whose river outputs may move between records `was` and `now` (and falls
## `was_falls`, `now_falls`) over field `f`'s grid: per river, the stretch of points whose line or
## chute moved (the whole river when it is new, gone, or its width, depth or point count moved), and
## each moved fall's point, grown by the river's reach and TAIL_M.
static func _moved_rivers(
	was: Dictionary,
	now: Dictionary,
	was_falls: PackedFloat32Array,
	now_falls: PackedFloat32Array,
	f: WaterField
) -> Rect2i:
	var before := {}
	for r: Dictionary in was.get("rivers", []):
		before[int(r["id"])] = r
	var after := {}
	for r: Dictionary in now.get("rivers", []):
		after[int(r["id"])] = r
	var out := Rect2i()
	for id: int in before.keys() + after.keys():
		var a: Dictionary = before.get(id, {})
		var b: Dictionary = after.get(id, {})
		if a == b:
			continue
		for r: Dictionary in [a, b]:
			if r.is_empty():
				continue
			var other: Dictionary = b if r == a else a
			out = MaskBrush.merge_rect(out, _moved_stretch(r, other, f))
	if was_falls != now_falls:
		for falls: PackedFloat32Array in [was_falls, now_falls]:
			for j in range(0, falls.size() - 6, 7):
				var at := Vector2(falls[j], falls[j + 1])
				out = MaskBrush.merge_rect(out, _cells_of(at, at, TAIL_M + 2.0, f))
	return out


## The cells of river record `r` that moved against `other` (the same river's other record, {} when
## it has none): see _moved_rivers.
static func _moved_stretch(r: Dictionary, other: Dictionary, f: WaterField) -> Rect2i:
	var pts: PackedFloat32Array = r.get("pts", PackedFloat32Array())
	var line: PackedFloat32Array = r.get("chute", PackedFloat32Array())
	var n := pts.size() / 2
	if n == 0:
		return Rect2i()
	var reach := float(r.get("hw", 1.0)) + WaterGeometry.RIVER_BANK_M + TAIL_M
	var k0 := 0
	var k1 := n - 1
	var o_pts: PackedFloat32Array = other.get("pts", PackedFloat32Array())
	var o_line: PackedFloat32Array = other.get("chute", PackedFloat32Array())
	var same_shape: bool = (
		not other.is_empty()
		and o_pts.size() == pts.size()
		and o_line.size() == line.size()
		and other.get("hw") == r.get("hw")
		and other.get("depth") == r.get("depth")
	)
	if same_shape:
		k0 = n
		k1 = -1
		for k in n:
			var moved := pts[k * 2] != o_pts[k * 2] or pts[k * 2 + 1] != o_pts[k * 2 + 1]
			if moved or (k < line.size() and line[k] != o_line[k]):
				k0 = mini(k0, k)
				k1 = maxi(k1, k)
		if k1 < 0:
			return Rect2i()
		k0 = maxi(k0 - 1, 0)
		k1 = mini(k1 + 1, n - 1)
	var lo := Vector2(pts[k0 * 2], pts[k0 * 2 + 1])
	var hi := lo
	for k in range(k0, k1 + 1):
		var p := Vector2(pts[k * 2], pts[k * 2 + 1])
		lo = lo.min(p)
		hi = hi.max(p)
	return _cells_of(lo, hi, reach, f)


## The document samples of world box `lo`..`hi` grown by `reach` metres on field `f`'s grid.
static func _cells_of(lo: Vector2, hi: Vector2, reach: float, f: WaterField) -> Rect2i:
	var a := ((lo - Vector2(reach, reach) - f.origin) / f.step).floor()
	var b := ((hi + Vector2(reach, reach) - f.origin) / f.step).ceil()
	return Rect2i(Vector2i(a), Vector2i(b - a) + Vector2i.ONE)


## The field of `derive`'s water over `doc`'s grid (a full build on this thread).
static func build(derive: Object, doc: MapDocument) -> TerraWaterField:
	var t := TerraWaterField.new()
	var took := t.take(derive, doc)
	t.update_from(took["snap"], doc, took["rect"])
	return t


## What update_from() reads of `derive` (main thread, the derive idle): {"h", "wl" (the document
## grid's ground and water level), "records" (water_records()), "falls" (falls()), "derive"}.
static func snapshot(derive: Object) -> Dictionary:
	return {
		"h": derive.call("doc_heights"),
		"wl": derive.call("doc_water"),
		"records": derive.call("water_records"),
		"falls": derive.call("falls"),
		"derive": derive,
	}


## Redoes the field inside `dirty` (document samples) and what the rings and the shore reach from
## it, from `snap` (snapshot()) over `doc`'s grid; returns the sample rect whose outputs may have
## changed. Reads only `snap`, `doc`'s grid shape and this field, so it runs on any thread.
##
## A held landing (`snap.held`, card fall-handover-ground round 8) shows the derive's levels eased.
## The tip window re-solves every level within 12 m of the tip each frame, and on a short line that
## reaches the press's pool: on the tier fall it alternated between a chute from the pool's level
## straight down into the dip (its whole length riffle white, the pool's surface a white slab) and
## the whole head at 0.65 to 0.95 m under the pool (the pool drained in one frame), while the
## settled river keeps the pool at its level and starts down beyond it. So, held: a river's head
## pool (its first half width of arc, and the WL of the samples that close to its first point)
## never falls, and every other level falls by HELD_EASE of the way a frame (held_level); rises
## show at once (the arrival eases them). The riffle white is taken from the eased level, so a pool
## held flat stays blue and a chute's white grows in with its slope. A settled landing shows the
## derive's own and forgets the held levels.
func update_from(snap: Dictionary, doc: MapDocument, dirty: Rect2i) -> Rect2i:
	var t0 := Time.get_ticks_usec()
	var f := field
	var grid := Rect2i(Vector2i.ZERO, Vector2i(doc.samples_x(), doc.samples_z()))
	var h: PackedFloat32Array = snap.get("h", PackedFloat32Array())
	var wl: PackedFloat32Array = snap.get("wl", PackedFloat32Array())
	if h.size() != grid.size.x * grid.size.y or wl.size() != h.size():
		return Rect2i()
	var rect := dirty.intersection(grid)
	if f._fit(doc) or flow.size() != h.size() * 2:
		rect = grid
		flow.resize(h.size() * 2)
		flow.fill(128)
	if not rect.has_area():
		return Rect2i()
	f.ground = h
	var held := held_rules and bool(snap.get("held", false))
	rivers = _rivers_of(
		snap.get("records", {}),
		snap.get("falls", PackedFloat32Array()),
		held_tables if held and held_parts & 1 else {}
	)
	if held:
		var tables := {}
		for river in rivers:
			tables[river["id"]] = river["table"]["level"]
		if held_parts & 2:
			wl = _hold_heads(wl, h, rect)
		held_tables = tables
	else:
		held_tables = {}
		held_heads = {}
	var t1 := Time.get_ticks_usec()
	var list := []
	f._foot_rects = []
	for river in rivers:
		var ras := _raster(river, rect)
		if ras.is_empty():
			continue
		var table: Dictionary = river["table"]
		if table["has_fall"]:
			f._foot_rects.append(ras["cells"])
		for key: String in ["points", "arc", "hw", "id"]:
			ras[key] = river[key]
		for key: String in ["level", "energy", "core", "foot"]:
			ras[key] = table[key]
		list.append(ras)
	var out: Dictionary = (snap["derive"] as Object).call("water_fill", rect, list, _fill_args(h, wl))
	if out.has("error"):
		push_warning("TerraWaterField: " + String(out["error"]))
		return Rect2i()
	f._base = out["base"]
	f._raw = f._base.duplicate()
	f.flow_u = out["flow_u"]
	f.lateral = out["lateral"]
	f._foot_raw = out["foot_raw"]
	f._stroke_energy = out["energy"]
	f.owner = out["owner"]
	flow = out["flow"]
	f.foot = WaterFieldNative.foot_seams(f, rect.grow(1).intersection(grid))
	var t2 := Time.get_ticks_usec()
	var inner := rect.grow(WaterField.RING_MARGIN).intersection(grid)
	var old_white: Array[PackedFloat32Array] = []
	if held and held_parts & 4 and f.energy.size() == h.size() and f.steep.size() == h.size():
		old_white = [f.energy.duplicate(), f.steep.duplicate()]
	f._derive(inner)
	if not old_white.is_empty():
		f.energy = grown(old_white[0], f.energy, inner, f.size.x, WHITE_GROW)
		f.steep = grown(old_white[1], f.steep, inner, f.size.x, WHITE_GROW)
	var t3 := Time.get_ticks_usec()
	var outer := inner.grow(WaterField.SHORE_MARGIN).intersection(grid)
	f._shore(outer)
	var t4 := Time.get_ticks_usec()
	timings = {
		"tables": (t1 - t0) / 1000.0,
		"fill": (t2 - t1) / 1000.0,
		"derive": (t3 - t2) / 1000.0,
		"shore": (t4 - t3) / 1000.0,
		"total": (t4 - t0) / 1000.0,
	}
	return outer


## The fill's constants and arrays (TerraDerive.water_fill).
func _fill_args(h: PackedFloat32Array, wl: PackedFloat32Array) -> Dictionary:
	var f := field
	return {
		"size": f.size,
		"origin": f.origin,
		"step": f.step,
		"h": h,
		"wl": wl,
		"base": f._base,
		"flow_u": f.flow_u,
		"lateral": f.lateral,
		"foot_raw": f._foot_raw,
		"energy": f._stroke_energy,
		"owner": f.owner,
		"flow": flow,
		"ts": WaterFieldStroke.TABLE_STEP,
		"own": OWN_LEVEL_M,
		"fade": WaterField.LATERAL_FADE,
		"drop_k": WaterField.FLOW_DROP_K,
		"speed": FLOW_SPEED,
		"bank": WaterGeometry.RIVER_BANK_M,
		"hold": WaterField.BANK_HOLD_M,
		"dry": WaterGeometry.DRY,
		"no_flow_u": WaterField.NO_FLOW_U,
		"no_foot": WaterFieldStroke.NO_FOOT,
	}


## The level a held landing shows for a sample (pure; update_from's held levels): `y` the derive's,
## `was` the one shown before. Rises, dry water and a sample that was dry show `y` (`wet` false when
## either is dry); a fall is held (`hold`, a head pool) or closes `a` of the way.
static func held_level(y: float, was: float, wet: bool, hold: bool, a: float) -> float:
	if not wet or y >= was:
		return y
	return was if hold else was + (y - was) * a


## `now` with each sample of `rect` (a grid `stride` samples wide) raised at most `step` over `was`
## (pure; a held landing's white grows in). Falls show at once.
static func grown(
	was: PackedFloat32Array, now: PackedFloat32Array, rect: Rect2i, stride: int, step: float
) -> PackedFloat32Array:
	for z in range(rect.position.y, rect.end.y):
		var row := z * stride
		if now.slice(row + rect.position.x, row + rect.end.x) == was.slice(
			row + rect.position.x, row + rect.end.x
		):
			continue
		for i in range(row + rect.position.x, row + rect.end.x):
			if now[i] > was[i] + step:
				now[i] = was[i] + step
	return now


## A held river's arc table level `lev` eased against the one shown before, `prev` (pure): over
## `prev`'s length, and held flat at its last level over the first `hold_n` entries (the head pool,
## which the switch from the press's stub finds two entries long), see held_level.
static func held_levels(
	lev: PackedFloat32Array, prev: PackedFloat32Array, hold_n: int, a: float
) -> PackedFloat32Array:
	if prev.is_empty():
		return lev
	var out := lev.duplicate()
	for t in mini(out.size(), maxi(prev.size(), hold_n)):
		out[t] = held_level(lev[t], prev[mini(t, prev.size() - 1)], true, t < hold_n, a)
	return out


## `wl` (document-grid WL) with the head pools of the rivers held last frame never falling (see
## update_from): the samples inside `rect` within a half width (and a sample) of a held river's
## first point keep the level shown before while they stay wet. Notes what it shows in held_heads.
func _hold_heads(
	wl: PackedFloat32Array, h: PackedFloat32Array, rect: Rect2i
) -> PackedFloat32Array:
	var f := field
	var out := wl
	var copied := false
	var heads := held_heads.duplicate()
	for river in rivers:
		if not held_tables.has(river["id"]):
			continue
		var head: Vector2 = (river["points"] as PackedVector2Array)[0]
		var r: float = float(river["hw"]) + f.step.x
		var cells := _cells_of(head, head, r, f).intersection(rect)
		for z in range(cells.position.y, cells.end.y):
			for x in range(cells.position.x, cells.end.x):
				if (f.origin + Vector2(x, z) * f.step).distance_to(head) > r:
					continue
				var i := z * f.size.x + x
				var y := out[i]
				if held_heads.has(i):
					var was: float = held_heads[i]
					var kept := held_level(y, was, y > h[i] and was > h[i], true, 0.0)
					if kept != y:
						if not copied:
							out = out.duplicate()
							copied = true
						out[i] = kept
						y = kept
				heads[i] = y
	held_heads = heads
	return out


## The rivers of `records` (water_records()) with their fall steps from `falls` (falls()) and
## arc tables; `held` (river id: level shown) eases a held stroke's (table()'s `prev`).
static func _rivers_of(
	records: Dictionary, falls: PackedFloat32Array, held: Dictionary = {}
) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for r: Dictionary in records.get("rivers", []):
		var raw: PackedFloat32Array = r.get("pts", PackedFloat32Array())
		var line: PackedFloat32Array = r.get("chute", PackedFloat32Array())
		if raw.size() < 4 or line.size() * 2 != raw.size():
			continue
		var pts := PackedVector2Array()
		var arc := PackedFloat32Array()
		for k in raw.size() / 2:
			pts.append(Vector2(raw[k * 2], raw[k * 2 + 1]))
			arc.append(0.0 if k == 0 else arc[k - 1] + pts[k].distance_to(pts[k - 1]))
		var hw := float(r.get("hw", 1.0))
		var widths := PackedFloat32Array()
		widths.resize(pts.size())
		widths.fill(hw)
		var river := {
			"id": int(r["id"]),
			"points": pts,
			"arc": arc,
			"hw": hw,
			"depth": float(r.get("depth", 0.5)),
			"widths": widths,
			"total": arc[-1],
		}
		river["steps"] = _steps(river, falls)
		river["table"] = table(
			river, line, river["steps"], held.get(river["id"], PackedFloat32Array())
		)
		out.append(river)
	return out


## The fall steps of `river`: Vector4(lip arc, foot arc, top, bottom) per fall record on its line
## (the record's step lies between line points k - 1 and k; the lip is that segment's middle, where
## WL steps and the bridge splits the reaches, the foot the lip plus WaterCarve.fall_foot of the
## drop).
static func _steps(river: Dictionary, falls: PackedFloat32Array) -> Array[Vector4]:
	var pts: PackedVector2Array = river["points"]
	var arc: PackedFloat32Array = river["arc"]
	var depth: float = river["depth"]
	var out: Array[Vector4] = []
	for j in range(0, falls.size() - 6, 7):
		var at := Vector2(falls[j], falls[j + 1])
		var best := INF
		var k_best := -1
		for k in range(1, pts.size()):
			var d := ((pts[k] + pts[k - 1]) * 0.5).distance_to(at)
			if d < best:
				best = d
				k_best = k
		if k_best > 0 and best < FALL_MATCH_M:
			var top := falls[j + 4]
			var bottom := falls[j + 5]
			var lip := (arc[k_best - 1] + arc[k_best]) * 0.5
			out.append(Vector4(lip, lip + WaterCarve.fall_foot(top - bottom, depth), top, bottom))
	return out


## WaterFieldStroke.table's arrays for a derived river: {"level", "energy", "core", "foot",
## "has_fall"} every TABLE_STEP of arc. The level is the carve's level line `line` (per point),
## and from each fall's lip WaterCarve.fall_shape's bank (today's soft lip) down to the lower level.
## `prev`: a held stroke's level shown last frame (held_levels; the riffle white reads the eased
## level).
static func table(
	river: Dictionary,
	line: PackedFloat32Array,
	steps: Array[Vector4],
	prev := PackedFloat32Array()
) -> Dictionary:
	var ts := WaterFieldStroke.TABLE_STEP
	var count := int(ceil(float(river["total"]) / ts)) + 1
	var lev := PackedFloat32Array()
	var en := PackedFloat32Array()
	var core := PackedFloat32Array()
	var foot := PackedFloat32Array()
	lev.resize(count)
	en.resize(count)
	core.resize(count)
	foot.resize(count)
	foot.fill(WaterFieldStroke.NO_FOOT)
	var arc: PackedFloat32Array = river["arc"]
	var depth: float = river["depth"]
	var k := 1
	for t in count:
		var s := t * ts
		while k < arc.size() - 1 and arc[k] < s:
			k += 1
		var span := maxf(arc[k] - arc[k - 1], 1e-6)
		lev[t] = lerpf(line[k - 1], line[k], clampf((s - arc[k - 1]) / span, 0.0, 1.0))
	var v0 := WaterFallMesh.V0_BASE + WaterFallMesh.V0_PER_SPEED * 1.0
	for st in steps:
		var lip := st.x
		var drop := st.z - st.w
		# The soft lip: up to the lip the upper level (the line's lerp over the step's segment would
		# start down before it), from it the bank of the carve's fall shape down to the lower level.
		var back := mini(int(floor(lip / ts)), count - 1)
		while back >= 0 and lev[back] < st.z:
			lev[back] = st.z
			back -= 1
		for t in range(maxi(int(floor(lip / ts)), 0), count):
			var x := t * ts - lip
			if x < 0.0:
				continue
			if x > st.y - lip:
				break
			lev[t] = WaterCarve.fall_shape(x, st.z, st.w, depth).x
		var land := maxf(v0 * sqrt(2.0 * drop / WaterFieldStroke.G), st.y - st.x)
		var decay := WaterFieldStroke.FOOT_DECAY_M + WaterFieldStroke.FOOT_DECAY_PER_DROP * drop
		var strength := clampf(drop, 0.6, 1.0)
		var face_m := maxf(st.y - lip, 0.5)
		var kk := clampf(drop / WaterFieldStroke.FOOT_DROP_REF, WaterFieldStroke.FOOT_SCALE_MIN, 1.0)
		for t in count:
			var x := t * ts - lip
			if x <= 0.0:
				var brink := smoothstep(-WaterFieldStroke.BRINK_M, 0.0, x)
				core[t] = maxf(core[t], brink * WaterFieldStroke.BRINK_PEAK * strength)
			elif x <= land:
				var build := smoothstep(0.0, WaterFieldStroke.FACE_RAMP * face_m, x)
				core[t] = maxf(core[t], strength * lerpf(WaterFieldStroke.FACE_TOP, 1.0, build))
			else:
				en[t] = maxf(en[t], exp(-(x - land) / decay) * strength)
			var real := t * ts - st.y
			var d := real / kk
			var none := foot[t] > WaterFieldStroke.NO_FOOT * 0.5
			if absf(real) < WaterFieldStroke.FOOT_RANGE_M and (none or absf(d) < absf(foot[t])):
				foot[t] = d
	if not prev.is_empty():
		lev = held_levels(lev, prev, int(ceil(float(river["hw"]) / ts)) + 1, HELD_EASE)
	var carry := int(WaterFieldStroke.RIFFLE_CARRY_M / ts)
	var rs := WaterFieldStroke.RIFFLE_SLOPE
	for from in range(1, count - 1):
		var e := smoothstep(rs.x, rs.y, absf(lev[from + 1] - lev[from - 1]) / (2.0 * ts))
		e *= RIFFLE_WHITE
		if e <= 0.0 or _on_face(from * ts, steps):
			continue
		for c in mini(carry, count - 1 - from) + 1:
			en[from + c] = maxf(en[from + c], e * (1.0 - float(c) / float(carry + 1)))
	return {"level": lev, "energy": en, "core": core, "foot": foot, "has_fall": not steps.is_empty()}


## Whether arc `s` lies on a fall's face (its own white is the core's, not a riffle's).
static func _on_face(s: float, steps: Array[Vector4]) -> bool:
	for st in steps:
		if s >= st.x and s <= st.y:
			return true
	return false


## The river's course raster over its cells inside `clip` (native water_raster, as
## RiverProfile.field's): {"cells", "distance", "along"}, or {} when it misses `clip`.
func _raster(river: Dictionary, clip: Rect2i) -> Dictionary:
	var f := field
	var reach: float = float(river["hw"]) + WaterGeometry.RIVER_BANK_M
	var pts: PackedVector2Array = river["points"]
	var lo := pts[0]
	var hi := pts[0]
	for p in pts:
		lo = lo.min(p)
		hi = hi.max(p)
	var a := ((lo - Vector2(reach, reach) - f.origin) / f.step).floor()
	var b := ((hi + Vector2(reach, reach) - f.origin) / f.step).ceil()
	var cells := Rect2i(Vector2i(a), Vector2i(b - a) + Vector2i.ONE).intersection(clip)
	if not cells.has_area():
		return {}
	var raster: Dictionary = ScatterNative.wfield_instance().call(
		"water_raster",
		{
			"points": pts,
			"widths": river["widths"],
			"arc": river["arc"],
			"rect": cells,
			"origin": f.origin,
			"step": f.step,
			"grid": f.size,
			"reach": reach,
			"total": river["total"],
			"run_off": Vector2i.ZERO,
		}
	)
	return {"cells": cells, "distance": raster["distance"], "along": raster["along"]}
