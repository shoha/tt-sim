class_name TerraWaterField
extends RefCounted
## The water field from the derive (docs/systems/terraform.md "Water from the
## derive"): a WaterField whose INPUTS come from the derive's water level WL, ground H2, water
## records and fall records instead of from the bridged document's bodies, finished by WaterField's
## own passes (the buried rings, depth, slopes and white, the exact waterline), so it draws through
## the water view (TerraWaterView) as a document field does.
##
## The model. Per document sample (the derive's even samples): the surface is WL where WL stands
## over the ground (a reach's level, on a chute's ramp the chute's line, a pond's level), DRY
## elsewhere. Each river of water_records() (its downstream line, its carve's level line "chute",
## its half width and depth) gets an arc table the way WaterFieldStroke.table makes one: the surface
## along the arc is the level line (a chute eases down its ramp, as WL does there), and below a
## fall record's lip it follows WaterCarve.fall_shape, the soft lip (the water curves over and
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
## Landings (TerraWaterView.follow). take() keeps the document-grid H2 and WL of the last take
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
## The flow map's speed scale.
const FLOW_SPEED := 0.8
## A riffle's white at its step (WaterFieldStroke.RIFFLE_WHITE, 0.6, on
## the document path). The shader whitens where its world blob noise stands over 1 - energy^1.3: at
## 0.6 (0.52 after the power) the step sits on the noise's median, so a step draws one slab where
## the noise runs high and two to four specks where it runs low, on a straight as on a bend (a
## clock sweep of one straight 4 % step: one slab, then two or three pieces). At 0.9 the step
## itself is white whatever the noise, and its carried tail (RIFFLE_CARRY_M) breaks into the
## blobs as it fades.
const RIFFLE_WHITE := 0.9
## A forming fall's front (front(); the native fall_front's FALL_FRONT_BACK_M
## and FALL_FRONT_EDGE_M): the painted curtain and the carve under it stand whole behind it.
const FRONT_BACK_M := 0.5
const FRONT_EDGE_M := 0.25
## How many takes after a forming fall or a moved fall record held landings
## still draw in their own frame (fall_forming).
const FORMING_HOLD := 6
## Sentinel rect meaning no dirty hint was supplied to take() (scan the full grid).
const FULL_SCAN := Rect2i(-1, -1, -1, -1)

## The field: WaterField's arrays, filled from the derive.
var field := WaterField.new()
## The flow map, RG8 over the field's grid: the owning segment's direction (128, 128 still).
var flow := PackedByteArray()
## Milliseconds by part of the last update: {"tables", "fill", "derive", "shore", "total"}.
var timings := {}
## The rivers of the last update: {"id", "points", "arc", "hw", "depth", "widths", "total",
## "table", "steps"} each.
var rivers: Array[Dictionary] = []
## True when the last take() holds a fall still forming, or the one before it did: the water view's
## follow draws such a held landing in its own frame, so the curtain grows with the carve under it
## (on the worker it lags the carve by a frame and a bare pit flashes).
var fall_forming := false
## Takes left in which a held landing still draws in its own frame.
var _form_hold := 0

## take()'s base (main thread only; kept at refcount 1 so write_doc mutates in place without COW):
## the document-grid H2 and WL, the water records and falls of the last take.
var _h := PackedFloat32Array()
var _wl := PackedFloat32Array()
var _records: Dictionary = {}
var _falls := PackedFloat32Array()
## The worker/field copy of WL paired with field.ground, patched incrementally in update_from().
var _work_wl := PackedFloat32Array()


## A copy that shares nothing writable with this one (WaterField.clone for the field; the rivers
## are replaced whole by each update, so shared), for an update on a worker. `_h` and `_wl` stay on
## the main-thread instance (transferred via keep_take_base on install) so write_doc never triggers
## a full-grid COW copy on the main thread.
func clone() -> TerraWaterField:
	var c := TerraWaterField.new()
	c.field = field.clone()
	c.flow = flow.duplicate()
	c.rivers = rivers
	c.timings = timings.duplicate()
	c._work_wl = _work_wl
	c._records = _records
	c._falls = _falls
	c._form_hold = _form_hold
	c.fall_forming = fall_forming
	return c


## Moves the main-thread take() base from `other` onto this installed clone so _h and _wl stay at
## refcount 1 and never roll back past a take() made while a worker job ran.
func keep_take_base(other: TerraWaterField) -> void:
	_h = other._h
	_wl = other._wl
	_records = other._records
	_falls = other._falls
	_form_hold = other._form_hold
	fall_forming = other.fall_forming
	other._h = PackedFloat32Array()
	other._wl = PackedFloat32Array()


## Coalesces two consecutive take() snapshots when a follow arrives while a worker job is in flight,
## keeping every H2/WL row-band patch in chronological order.
static func merge_snap(prev: Dictionary, next: Dictionary) -> Dictionary:
	if prev.is_empty() or next.has("h"):
		return next
	var out := next.duplicate()
	if prev.has("h"):
		out["h"] = prev["h"]
		out["wl"] = prev["wl"]
	var patches: Array[Dictionary] = []
	for p: Dictionary in prev.get("patches", []):
		patches.append(p)
	for p: Dictionary in next.get("patches", []):
		patches.append(p)
	out["patches"] = patches
	return out


## What moved in `derive` (main thread, the derive idle) since the last take() over `doc`'s grid:
## {"snap": snapshot()'s form (full arrays on first take, else compact row-band patches); "rect":
## the document samples to redo (the whole grid on the first take), empty when nothing moved;
## "usec"}. `h2_rect` and `wl_rect` (document samples; FULL_SCAN when omitted) bound the H2/WL
## scan so held strokes never scan or duplicate the whole map on the main thread.
func take(
	derive: TerraDeriveFace, doc: MapDocument, h2_rect := FULL_SCAN, wl_rect := FULL_SCAN
) -> Dictionary:
	var started := Time.get_ticks_usec()
	var nx := doc.samples_x()
	var nz := doc.samples_z()
	var grid := Rect2i(Vector2i.ZERO, Vector2i(nx, nz))
	var records: Dictionary = derive.water_records()
	var falls: PackedFloat32Array = derive.falls()
	var rect := Rect2i()
	var full := _h.size() != grid.get_area() or _wl.size() != grid.get_area()
	var moved_h := Rect2i()
	var moved_wl := Rect2i()
	if full:
		_h = derive.doc_heights()
		_wl = derive.doc_water()
		rect = grid
	else:
		if h2_rect.size.x < 0:
			moved_h = derive.write_doc("H2", Rect2i(), _h)
		elif h2_rect.has_area():
			moved_h = derive.write_doc("H2", h2_rect.intersection(grid), _h)
		if wl_rect.size.x < 0:
			moved_wl = derive.write_doc("WL", Rect2i(), _wl)
		elif wl_rect.has_area():
			moved_wl = derive.write_doc("WL", wl_rect.intersection(grid), _wl)
		rect = MaskBrush.merge_rect(moved_h, moved_wl)
		if records != _records or falls != _falls:
			var moved := _moved_rivers(_records, records, _falls, falls, field)
			rect = MaskBrush.merge_rect(rect, moved.intersection(grid))
	# A fall record that comes, goes or moves (the first record as the weight turns 1, its lip
	# settling) is drawn in its own frame too, for FORMING_HOLD takes: on the worker its larger
	# rect would land 2 or 3 frames after the carve, a bare pit under a thin lip.
	var forming := _forming(records)
	if forming or (falls != _falls and TerraRiverProfile.active()):
		_form_hold = FORMING_HOLD
	elif _form_hold > 0:
		_form_hold -= 1
	_records = records
	_falls = falls
	fall_forming = forming or _form_hold > 0
	var snap := {
		"records": records,
		"falls": falls,
		"derive": derive,
	}
	if full:
		snap["h"] = _h.duplicate()
		snap["wl"] = _wl.duplicate()
	else:
		var patches: Array[Dictionary] = []
		if moved_h.has_area() or moved_wl.has_area():
			var patch := {}
			if moved_h.has_area():
				patch["h_rect"] = moved_h
				patch["h_band"] = _h.slice(moved_h.position.y * nx, moved_h.end.y * nx)
			if moved_wl.has_area():
				patch["wl_rect"] = moved_wl
				patch["wl_band"] = _wl.slice(moved_wl.position.y * nx, moved_wl.end.y * nx)
			patches.append(patch)
		snap["patches"] = patches
	return {"snap": snap, "rect": rect, "usec": Time.get_ticks_usec() - started}


## Whether a profile river of `records` (water_records) holds a fall still
## forming (a weight under 1). Pure.
static func _forming(records: Dictionary) -> bool:
	for r: Dictionary in records.get("rivers", []):
		for w in r.get("fall_w", PackedFloat32Array()):
			if w < 1.0:
				return true
	return false


## The document samples whose river outputs may move between records `was` and `now` (and falls
## `was_falls`, `now_falls`) over field `f`'s grid: per river, the stretch of points whose line,
## chute, widths or fall data moved (the whole river only when it is new, gone, or its width, depth
## or mode moved), and each fall record that changed, grown by the river's reach and TAIL_M.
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
	var seen := {}
	for id: int in before.keys() + after.keys():
		if seen.has(id):
			continue
		seen[id] = true
		var a: Dictionary = before.get(id, {})
		var b: Dictionary = after.get(id, {})
		if a == b:
			continue
		if a.is_empty():
			out = MaskBrush.merge_rect(out, _moved_stretch(b, a, f))
		elif b.is_empty():
			out = MaskBrush.merge_rect(out, _moved_stretch(a, b, f))
		else:
			out = MaskBrush.merge_rect(out, _moved_pair(a, b, f))
	if was_falls != now_falls:
		out = MaskBrush.merge_rect(out, _moved_falls(was_falls, now_falls, TAIL_M + 2.0, f))
	return out


## Fast shared-prefix comparison for two revisions `a` and `b` of one river: compares their common
## prefix once (no per-point function calls) and bounds only the moved/added/removed stretch.
@warning_ignore("integer_division")
static func _moved_pair(a: Dictionary, b: Dictionary, f: WaterField) -> Rect2i:
	if (
		a.get("hw") != b.get("hw")
		or a.get("depth") != b.get("depth")
		or bool(a.get("profile", false)) != bool(b.get("profile", false))
	):
		return MaskBrush.merge_rect(_moved_stretch(a, {}, f), _moved_stretch(b, {}, f))
	var pa: PackedFloat32Array = a.get("pts", PackedFloat32Array())
	var pb: PackedFloat32Array = b.get("pts", PackedFloat32Array())
	var na := pa.size() / 2
	var nb := pb.size() / 2
	if na == 0 or nb == 0:
		return MaskBrush.merge_rect(_moved_stretch(a, {}, f), _moved_stretch(b, {}, f))
	var common := mini(na, nb)
	var la: PackedFloat32Array = a.get("chute", PackedFloat32Array())
	var lb: PackedFloat32Array = b.get("chute", PackedFloat32Array())
	var wa: PackedFloat32Array = a.get("widths", PackedFloat32Array())
	var wb: PackedFloat32Array = b.get("widths", PackedFloat32Array())
	var fwa: PackedFloat32Array = a.get("fall_weight", PackedFloat32Array())
	var fwb: PackedFloat32Array = b.get("fall_weight", PackedFloat32Array())
	var pla: PackedFloat32Array = a.get("pool", PackedFloat32Array())
	var plb: PackedFloat32Array = b.get("pool", PackedFloat32Array())
	var has_l := la.size() >= common and lb.size() >= common
	var has_w := wa.size() >= common and wb.size() >= common
	var has_fw := fwa.size() >= common and fwb.size() >= common
	var has_pl := pla.size() >= common and plb.size() >= common
	var k0 := common
	var k1 := -1
	if (
		(not has_l and (not la.is_empty() or not lb.is_empty()))
		or (not has_w and (not wa.is_empty() or not wb.is_empty()))
		or (not has_fw and (not fwa.is_empty() or not fwb.is_empty()))
		or (not has_pl and (not pla.is_empty() or not plb.is_empty()))
	):
		k0 = 0
		k1 = common - 1
	else:
		for k in common:
			var k2 := k * 2
			if (
				pa[k2] != pb[k2]
				or pa[k2 + 1] != pb[k2 + 1]
				or (has_l and la[k] != lb[k])
				or (has_w and wa[k] != wb[k])
				or (has_fw and fwa[k] != fwb[k])
				or (has_pl and pla[k] != plb[k])
			):
				if k < k0:
					k0 = k
				k1 = k
	var ka0 := k0
	var ka1 := k1
	var kb0 := k0
	var kb1 := k1
	if na > nb:
		ka0 = mini(ka0, nb)
		ka1 = na - 1
		kb0 = mini(kb0, nb - 1)
		kb1 = maxi(kb1, nb - 1)
	elif nb > na:
		kb0 = mini(kb0, na)
		kb1 = nb - 1
		ka0 = mini(ka0, na - 1)
		ka1 = maxi(ka1, na - 1)
	if a.get("tip_held") != b.get("tip_held"):
		ka0 = mini(ka0, na - 1)
		ka1 = maxi(ka1, na - 1)
		kb0 = mini(kb0, nb - 1)
		kb1 = maxi(kb1, nb - 1)
	var hw := float(a.get("hw", 1.0))
	var out := _moved_own_falls(a, b, wa, wb, hw, f)
	if ka1 >= 0:
		out = MaskBrush.merge_rect(
			out, _span_cells(pa, wa, hw, maxi(ka0 - 1, 0), mini(ka1 + 1, na - 1), f)
		)
	if kb1 >= 0:
		out = MaskBrush.merge_rect(
			out, _span_cells(pb, wb, hw, maxi(kb0 - 1, 0), mini(kb1 + 1, nb - 1), f)
		)
	return out


static func _span_cells(
	pts: PackedFloat32Array, widths: PackedFloat32Array, hw: float, k0: int, k1: int, f: WaterField
) -> Rect2i:
	var lo := Vector2(pts[k0 * 2], pts[k0 * 2 + 1])
	var hi := lo
	var wide := hw
	var wn := widths.size()
	for k in range(k0, k1 + 1):
		var p := Vector2(pts[k * 2], pts[k * 2 + 1])
		lo = lo.min(p)
		hi = hi.max(p)
		if k < wn and widths[k] > wide:
			wide = widths[k]
	return _cells_of(lo, hi, wide + WaterGeometry.RIVER_BANK_M + TAIL_M, f)


## Cells round each 7-float fall record in `a` or `b` not identically present in the other.
static func _moved_falls(
	a: PackedFloat32Array, b: PackedFloat32Array, reach: float, f: WaterField
) -> Rect2i:
	var out := Rect2i()
	for pair: Array in [[a, b], [b, a]]:
		var src: PackedFloat32Array = pair[0]
		var ref: PackedFloat32Array = pair[1]
		for j in range(0, src.size() - 6, 7):
			if _has_fall_record(ref, src, j):
				continue
			var at := Vector2(src[j], src[j + 1])
			out = MaskBrush.merge_rect(out, _cells_of(at, at, reach, f))
	return out


static func _find_fall_record(list: PackedFloat32Array, src: PackedFloat32Array, at: int) -> int:
	var idx := 0
	for j in range(0, list.size() - 6, 7):
		var same := true
		for k in 7:
			if list[j + k] != src[at + k]:
				same = false
				break
		if same:
			return idx
		idx += 1
	return -1


static func _has_fall_record(list: PackedFloat32Array, src: PackedFloat32Array, at: int) -> bool:
	return _find_fall_record(list, src, at) >= 0


static func _at_diff(a: PackedFloat32Array, b: PackedFloat32Array, k: int) -> bool:
	var in_a := k < a.size()
	var in_b := k < b.size()
	if in_a != in_b:
		return true
	return in_a and a[k] != b[k]


## The cells of river record `r` that moved against `other` (the same river's other record, {} when
## it has none): compares the shared point prefix even when point counts differ so appending points
## to a held river dirties only the growing tip instead of the whole river.
@warning_ignore("integer_division")
static func _moved_stretch(r: Dictionary, other: Dictionary, f: WaterField) -> Rect2i:
	var pts: PackedFloat32Array = r.get("pts", PackedFloat32Array())
	var line: PackedFloat32Array = r.get("chute", PackedFloat32Array())
	var n := pts.size() / 2
	if n == 0:
		return Rect2i()
	var widths: PackedFloat32Array = r.get("widths", PackedFloat32Array())
	var wide := float(r.get("hw", 1.0))
	var k0 := 0
	var k1 := n - 1
	var out := Rect2i()
	var o_pts: PackedFloat32Array = other.get("pts", PackedFloat32Array())
	var o_line: PackedFloat32Array = other.get("chute", PackedFloat32Array())
	var same_params: bool = (
		not other.is_empty()
		and other.get("hw") == r.get("hw")
		and other.get("depth") == r.get("depth")
		and bool(other.get("profile", false)) == bool(r.get("profile", false))
	)
	if same_params:
		var m := o_pts.size() / 2
		var common := mini(n, m)
		var o_widths: PackedFloat32Array = other.get("widths", PackedFloat32Array())
		var fw: PackedFloat32Array = r.get("fall_weight", PackedFloat32Array())
		var o_fw: PackedFloat32Array = other.get("fall_weight", PackedFloat32Array())
		var pool: PackedFloat32Array = r.get("pool", PackedFloat32Array())
		var o_pool: PackedFloat32Array = other.get("pool", PackedFloat32Array())
		k0 = n
		k1 = -1
		for k in common:
			var moved := pts[k * 2] != o_pts[k * 2] or pts[k * 2 + 1] != o_pts[k * 2 + 1]
			if not moved:
				moved = _at_diff(line, o_line, k) or _at_diff(widths, o_widths, k)
			if not moved:
				moved = _at_diff(fw, o_fw, k) or _at_diff(pool, o_pool, k)
			if moved:
				k0 = mini(k0, k)
				k1 = maxi(k1, k)
		if n > m:
			k0 = mini(k0, m)
			k1 = n - 1
		elif n < m:
			k0 = mini(k0, n - 1)
			k1 = maxi(k1, n - 1)
		if r.get("tip_held") != other.get("tip_held"):
			k0 = mini(k0, n - 1)
			k1 = maxi(k1, n - 1)
		out = _moved_own_falls(r, other, widths, o_widths, wide, f)
		if k1 < 0:
			return out
		k0 = maxi(k0 - 1, 0)
		k1 = mini(k1 + 1, n - 1)
	var lo := Vector2(pts[k0 * 2], pts[k0 * 2 + 1])
	var hi := lo
	for k in range(k0, k1 + 1):
		var p := Vector2(pts[k * 2], pts[k * 2 + 1])
		lo = lo.min(p)
		hi = hi.max(p)
		if k < widths.size():
			wide = maxf(wide, widths[k])
	var reach := wide + WaterGeometry.RIVER_BANK_M + TAIL_M
	return MaskBrush.merge_rect(out, _cells_of(lo, hi, reach, f))


static func _moved_own_falls(
	r: Dictionary,
	other: Dictionary,
	widths: PackedFloat32Array,
	other_widths: PackedFloat32Array,
	wide: float,
	f: WaterField
) -> Rect2i:
	var own_falls: PackedFloat32Array = r.get("own_falls", PackedFloat32Array())
	var o_own_falls: PackedFloat32Array = other.get("own_falls", PackedFloat32Array())
	var fall_w: PackedFloat32Array = r.get("fall_w", PackedFloat32Array())
	var o_fall_w: PackedFloat32Array = other.get("fall_w", PackedFloat32Array())
	if own_falls == o_own_falls and fall_w == o_fall_w:
		return Rect2i()
	for w in widths:
		wide = maxf(wide, w)
	for w in other_widths:
		wide = maxf(wide, w)
	var reach := wide + WaterGeometry.RIVER_BANK_M + TAIL_M
	var out := Rect2i()
	if own_falls != o_own_falls:
		out = MaskBrush.merge_rect(out, _moved_falls(own_falls, o_own_falls, reach, f))
	var idx := 0
	for j in range(0, own_falls.size() - 6, 7):
		var o_idx := _find_fall_record(o_own_falls, own_falls, j)
		if o_idx >= 0:
			var in_a := idx < fall_w.size()
			var in_b := o_idx < o_fall_w.size()
			if in_a != in_b or (in_a and fall_w[idx] != o_fall_w[o_idx]):
				var at := Vector2(own_falls[j], own_falls[j + 1])
				out = MaskBrush.merge_rect(out, _cells_of(at, at, reach, f))
		idx += 1
	return out


## The document samples whose river outputs moved between the rivers `was` and `now` (_rivers_of)
## over field `f`'s grid: per river of both with one id, compares the shared prefix of points,
## tables, widths and steps so growing a river dirties only the changed tail and any upstream table
## cells that actually moved. A river only one of them holds is the record compare's (take()). Pure.
static func _tables_moved(was: Array[Dictionary], now: Array[Dictionary], f: WaterField) -> Rect2i:
	var before := {}
	for r in was:
		before[int(r["id"])] = r
	var out := Rect2i()
	for r in now:
		var o: Dictionary = before.get(int(r["id"]), {})
		if o.is_empty():
			continue
		var pts: PackedVector2Array = r["points"]
		var arc: PackedFloat32Array = r["arc"]
		var o_pts: PackedVector2Array = o["points"]
		var o_arc: PackedFloat32Array = o["arc"]
		var wide := float(r["hw"])
		for w in r["widths"] as PackedFloat32Array:
			wide = maxf(wide, w)
		for w in o["widths"] as PackedFloat32Array:
			wide = maxf(wide, w)
		var reach := wide + WaterGeometry.RIVER_BANK_M + 1.0
		var p_common := mini(pts.size(), o_pts.size())
		var k_diff := p_common
		for k in p_common:
			if pts[k] != o_pts[k]:
				k_diff = k
				break
		if k_diff == 0:
			out = MaskBrush.merge_rect(out, _arc_cells(pts, arc, 0.0, INF, reach, f))
			out = MaskBrush.merge_rect(out, _arc_cells(o_pts, o_arc, 0.0, INF, reach, f))
			continue
		if k_diff < pts.size() or k_diff < o_pts.size():
			var s_tail := arc[maxi(k_diff - 2, 0)]
			out = MaskBrush.merge_rect(out, _arc_cells(pts, arc, s_tail, INF, reach, f))
			out = MaskBrush.merge_rect(out, _arc_cells(o_pts, o_arc, s_tail, INF, reach, f))
		var ta: Dictionary = r["table"]
		var tb: Dictionary = o["table"]
		var ts := WaterFieldStroke.TABLE_STEP
		var s0 := INF
		var s1 := -INF
		for key: String in ["level", "energy", "core", "foot"]:
			var a: PackedFloat32Array = ta[key]
			var b: PackedFloat32Array = tb[key]
			if a == b:
				continue
			var common_t := mini(a.size(), b.size())
			for i in common_t:
				if a[i] != b[i]:
					s0 = minf(s0, (i - 1) * ts)
					s1 = maxf(s1, (i + 1) * ts)
			if a.size() != b.size():
				s0 = minf(s0, maxf((common_t - 1) * ts, 0.0))
				s1 = maxf(s1, maxi(a.size(), b.size()) * ts)
		var wa: PackedFloat32Array = r["widths"]
		var wb: PackedFloat32Array = o["widths"]
		if wa != wb:
			for k in mini(wa.size(), wb.size()):
				if wa[k] != wb[k]:
					s0 = minf(s0, arc[k] - 1.0)
					s1 = maxf(s1, arc[k] + 1.0)
		if (
			r["steps"] != o["steps"]
			or r.get("step_w") != o.get("step_w")
			or r.get("lips") != o.get("lips")
		):
			out = MaskBrush.merge_rect(out, _steps_moved(r, o, reach, f))
		var r_drape: bool = r.has("lips") and (r["lips"] as PackedFloat32Array).is_empty()
		var o_drape: bool = o.has("lips") and (o["lips"] as PackedFloat32Array).is_empty()
		if r.get("tip_held") != o.get("tip_held") or r_drape != o_drape:
			out = MaskBrush.merge_rect(
				out, _arc_cells(pts, arc, maxf(arc[-1] - TAIL_M, 0.0), INF, reach, f)
			)
		if s1 >= s0:
			out = MaskBrush.merge_rect(out, _arc_cells(pts, arc, s0, s1, reach, f))
			if k_diff < o_pts.size():
				out = MaskBrush.merge_rect(out, _arc_cells(o_pts, o_arc, s0, s1, reach, f))
	return out


static func _steps_moved(r: Dictionary, o: Dictionary, reach: float, f: WaterField) -> Rect2i:
	var out := Rect2i()
	var sa: Array[Vector4] = r["steps"]
	var sb: Array[Vector4] = o["steps"]
	var wa: PackedFloat32Array = r.get("step_w", PackedFloat32Array())
	var wb: PackedFloat32Array = o.get("step_w", PackedFloat32Array())
	var la: PackedFloat32Array = r.get("lips", PackedFloat32Array())
	var lb: PackedFloat32Array = o.get("lips", PackedFloat32Array())
	for i in maxi(sa.size(), sb.size()):
		var in_a := i < sa.size()
		var in_b := i < sb.size()
		var same := in_a and in_b and sa[i] == sb[i] and not _at_diff(wa, wb, i)
		if same:
			var has_la := i * 6 + 5 < la.size()
			var has_lb := i * 6 + 5 < lb.size()
			if has_la != has_lb:
				same = false
			elif has_la:
				for q in 6:
					if la[i * 6 + q] != lb[i * 6 + q]:
						same = false
						break
		if same:
			continue
		if in_a:
			var st := sa[i]
			out = MaskBrush.merge_rect(
				out, _arc_cells(r["points"], r["arc"], st.x - TAIL_M, st.y + TAIL_M, reach, f)
			)
		if in_b:
			var st := sb[i]
			out = MaskBrush.merge_rect(
				out, _arc_cells(o["points"], o["arc"], st.x - TAIL_M, st.y + TAIL_M, reach, f)
			)
	return out


## The cells of the stretch `s0`..`s1` of arc along `pts` (arcs `arc`), grown by `reach` meters.
static func _arc_cells(
	pts: PackedVector2Array,
	arc: PackedFloat32Array,
	s0: float,
	s1: float,
	reach: float,
	f: WaterField
) -> Rect2i:
	s0 = clampf(s0, 0.0, arc[-1])
	s1 = clampf(s1, s0, arc[-1])
	var lo := _at_arc(pts, arc, s0)
	var hi := lo.max(_at_arc(pts, arc, s1))
	lo = lo.min(_at_arc(pts, arc, s1))
	for k in pts.size():
		if arc[k] >= s0 and arc[k] <= s1:
			lo = lo.min(pts[k])
			hi = hi.max(pts[k])
	return _cells_of(lo, hi, reach, f)


## The document samples of world box `lo`..`hi` grown by `reach` meters on field `f`'s grid.
static func _cells_of(lo: Vector2, hi: Vector2, reach: float, f: WaterField) -> Rect2i:
	var a := ((lo - Vector2(reach, reach) - f.origin) / f.step).floor()
	var b := ((hi + Vector2(reach, reach) - f.origin) / f.step).ceil()
	return Rect2i(Vector2i(a), Vector2i(b - a) + Vector2i.ONE)


## The field of `derive`'s water over `doc`'s grid (a full build on this thread).
static func build(derive: TerraDeriveFace, doc: MapDocument) -> TerraWaterField:
	var t := TerraWaterField.new()
	var took := t.take(derive, doc)
	t.update_from(took["snap"], doc, took["rect"])
	return t


## What update_from() reads of `derive` (main thread, the derive idle): {"h", "wl" (the document
## grid's ground and water level), "records" (water_records()), "falls" (falls()), "derive"}.
static func snapshot(derive: TerraDeriveFace) -> Dictionary:
	return {
		"h": derive.doc_heights(),
		"wl": derive.doc_water(),
		"records": derive.water_records(),
		"falls": derive.falls(),
		"derive": derive,
	}


## Redoes the field inside `dirty` (document samples) and what the rings and the shore reach from
## it, from `snap` (snapshot()) over `doc`'s grid; returns the sample rect whose outputs may have
## changed. Reads only `snap`, `doc`'s grid shape and this field, so it runs on any thread.
func update_from(snap: Dictionary, doc: MapDocument, dirty: Rect2i) -> Rect2i:
	var t0 := Time.get_ticks_usec()
	var f := field
	var nx := doc.samples_x()
	var nz := doc.samples_z()
	var count := nx * nz
	var grid := Rect2i(Vector2i.ZERO, Vector2i(nx, nz))
	var h: PackedFloat32Array = snap["h"] if snap.has("h") else f.ground
	var wl: PackedFloat32Array = snap["wl"] if snap.has("wl") else _work_wl
	if h.size() != count or wl.size() != count:
		return Rect2i()
	var patches: Array = snap.get("patches", [])
	if not patches.is_empty():
		f.ground = PackedFloat32Array()
		_work_wl = PackedFloat32Array()
		for p: Dictionary in patches:
			if p.has("h_band"):
				var pr: Rect2i = p["h_rect"]
				var band: PackedFloat32Array = p["h_band"]
				var z0 := pr.position.y
				for z in range(z0, pr.end.y):
					var drow := z * nx
					var srow := (z - z0) * nx
					for x in range(pr.position.x, pr.end.x):
						h[drow + x] = band[srow + x]
			if p.has("wl_band"):
				var pr: Rect2i = p["wl_rect"]
				var band: PackedFloat32Array = p["wl_band"]
				var z0 := pr.position.y
				for z in range(z0, pr.end.y):
					var drow := z * nx
					var srow := (z - z0) * nx
					for x in range(pr.position.x, pr.end.x):
						wl[drow + x] = band[srow + x]
	_work_wl = wl
	var rect := dirty.intersection(grid)
	if f._fit(doc) or flow.size() != h.size() * 2:
		rect = grid
		flow.resize(h.size() * 2)
		flow.fill(128)
	if not rect.has_area():
		f.ground = h
		return Rect2i()
	f.ground = h
	var was := rivers
	rivers = _rivers_of(snap.get("records", {}), snap.get("falls", PackedFloat32Array()))
	# What a river's own outputs moved (its table, widths or steps) is redone
	# too, wherever along it that is; the record compare of take() reaches only TAIL_M round a moved
	# point, and a profile river's table moves past it (a fall's foam, a level held up the line).
	if rect != grid:
		rect = MaskBrush.merge_rect(rect, _tables_moved(was, rivers, f).intersection(grid))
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
			_cut_face_banks(ras, river)
		for key: String in ["points", "arc", "hw", "id"]:
			ras[key] = river[key]
		# A profile river's falls, so the fill reads its table in the brink frame.
		ras["lips"] = river.get("lips", PackedFloat32Array())
		# Before its first fall record a profile river's cap pours over a face.
		ras["drape"] = river.has("lips") and (ras["lips"] as PackedFloat32Array).is_empty()
		# But not where the ground ahead holds the tip's level (a bridged gap).
		ras["drape_w"] = 1.0 - float(river.get("tip_held", 0.0))
		# And a forming fall's face pours ahead of its front (the weights, per lip).
		ras["lip_w"] = river.get("step_w", PackedFloat32Array())
		for key: String in ["level", "energy", "core", "foot"]:
			ras[key] = table[key]
		list.append(ras)
	var out: Dictionary = (snap["derive"] as TerraDeriveFace).water_fill(
		rect, list, _fill_args(h, wl)
	)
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
	f._derive(inner)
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


## The rivers of `records` (water_records()) with their fall steps from `falls` (falls()) and
## arc tables.
static func _rivers_of(records: Dictionary, falls: PackedFloat32Array) -> Array[Dictionary]:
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
		# A profile river's cross-section widens at a fall's plunge pool.
		var own: PackedFloat32Array = r.get("widths", PackedFloat32Array())
		if own.size() == pts.size():
			widths = own
		var river := {
			"id": int(r["id"]),
			"points": pts,
			"arc": arc,
			"hw": hw,
			"depth": float(r.get("depth", 0.5)),
			"widths": widths,
			"total": arc[-1],
		}
		if bool(r.get("profile", false)):
			# A profile river's records carry how far each fall has formed.
			river["steps"] = _steps(river, r.get("own_falls", PackedFloat32Array()), true)
			river["step_w"] = r.get("fall_w", PackedFloat32Array())
			river["lips"] = _lips(river, r.get("own_falls", PackedFloat32Array()))
			river["tip_held"] = float(r.get("tip_held", 0.0))
		else:
			river["steps"] = _steps(river, falls)
		river["table"] = table(river, line, river["steps"])
		if bool(r.get("profile", false)):
			TerraRiverProfile.paint_table(river, r)
		out.append(river)
	return out


## The fall steps of `river`: Vector4(lip arc, foot arc, top, bottom) per fall record on its line
## (the record's step lies between line points k - 1 and k; the lip is that segment's middle, where
## WL steps and the bridge splits the reaches, the foot the lip plus WaterCarve.fall_foot of the
## drop). With `slide` (a profile river, whose record sits anywhere along its
## segment so the lip moves continuously) the lip is the record's own arc on the segment.
static func _steps(river: Dictionary, falls: PackedFloat32Array, slide := false) -> Array[Vector4]:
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
			if slide:
				d = Geometry2D.get_closest_point_to_segment(at, pts[k - 1], pts[k]).distance_to(at)
			if d < best:
				best = d
				k_best = k
		if k_best > 0 and best < FALL_MATCH_M:
			var top := falls[j + 4]
			var bottom := falls[j + 5]
			var lip := (arc[k_best - 1] + arc[k_best]) * 0.5
			if slide:
				var on := Geometry2D.get_closest_point_to_segment(at, pts[k_best - 1], pts[k_best])
				lip = arc[k_best - 1] + on.distance_to(pts[k_best - 1])
			out.append(Vector4(lip, lip + WaterCarve.fall_foot(top - bottom, depth), top, bottom))
	return out


## A profile river's lips for the fill's brink frame, six floats per step of
## `river["steps"]` (the same records, matched as _steps(slide)): lip arc, foot arc, the line's
## point at the lip (x, z) and the record's facing (x, z, unit). Near a fall the fill reads the
## table at the lip arc plus the distance past the lip along the facing, so the curtain's top runs
## along the ledge; by the arc alone it would run across the bent tip of a held line, a diagonal
## step a sample wide that draws as white and blue teeth at the brink's side while the fall
## forms. Pure.
static func _lips(river: Dictionary, falls: PackedFloat32Array) -> PackedFloat32Array:
	var pts: PackedVector2Array = river["points"]
	var arc: PackedFloat32Array = river["arc"]
	var steps: Array[Vector4] = river["steps"]
	var out := PackedFloat32Array()
	var i := 0
	for j in range(0, falls.size() - 6, 7):
		var at := Vector2(falls[j], falls[j + 1])
		var best := INF
		for k in range(1, pts.size()):
			var on := Geometry2D.get_closest_point_to_segment(at, pts[k - 1], pts[k])
			best = minf(best, on.distance_to(at))
		if best >= FALL_MATCH_M or i >= steps.size():
			continue
		var st := steps[i]
		i += 1
		var lip := _at_arc(pts, arc, st.x)
		var face := Vector2(falls[j + 2], falls[j + 3]).normalized()
		if face == Vector2.ZERO:
			face = (_at_arc(pts, arc, st.x + 0.5) - lip).normalized()
		out.append_array(PackedFloat32Array([st.x, st.y, lip.x, lip.y, face.x, face.y]))
	return out


## WaterFieldStroke.table's arrays for a derived river: {"level", "energy", "core", "foot",
## "has_fall"} every TABLE_STEP of arc. The level is the carve's level line `line` (per point),
## and from each fall's lip WaterCarve.fall_shape's bank (today's soft lip) down to the lower level.
static func table(river: Dictionary, line: PackedFloat32Array, steps: Array[Vector4]) -> Dictionary:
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
	var weights: PackedFloat32Array = river.get("step_w", PackedFloat32Array())
	for i in steps.size():
		var st := steps[i]
		# A forming fall's look (lip shape, white, foot ring) scales by its weight, and stands
		# behind its front (front(), the carve's own
		# fall_front), which runs down the face with the weight: the curtain grows down the face with
		# the cut under it, and the foot's pool and ring come as the front reaches the foot.
		var w_raw := weights[i] if i < weights.size() else 1.0
		var lip := st.x
		var run := st.y - st.x
		var fw := front(st.y, lip, run, w_raw)
		var drop := st.z - st.w
		# The soft lip: up to the lip the upper level (the line's lerp over the step's segment would
		# start down before it), from it the bank of the carve's fall shape down to the lower level.
		# The level's shape blends by the weight along the whole fall (the carve's line
		# does the same); by the front it would step from the upper level down to the line in one
		# cell, a wall of water walking down the face while the fall forms (the forming box).
		var g := clampf(w_raw, 0.0, 1.0)
		var back := mini(int(floor(lip / ts)), count - 1)
		while back >= 0 and lev[back] < st.z:
			lev[back] = lerpf(lev[back], st.z, g)
			back -= 1
		for t in range(maxi(int(floor(lip / ts)), 0), count):
			var x := t * ts - lip
			if x < 0.0:
				continue
			if x > st.y - lip:
				break
			var shaped := WaterCarve.fall_shape(x, st.z, st.w, depth).x
			lev[t] = lerpf(lev[t], shaped, g)
		var land := maxf(v0 * sqrt(2.0 * drop / WaterFieldStroke.G), st.y - st.x)
		var decay := WaterFieldStroke.FOOT_DECAY_M + WaterFieldStroke.FOOT_DECAY_PER_DROP * drop
		var strength := clampf(drop, 0.6, 1.0)
		var face_m := maxf(st.y - lip, 0.5)
		var kk := clampf(
			drop / WaterFieldStroke.FOOT_DROP_REF, WaterFieldStroke.FOOT_SCALE_MIN, 1.0
		)
		kk = maxf(kk * fw, 1e-3)
		for t in count:
			var x := t * ts - lip
			if x <= 0.0:
				var brink := smoothstep(-WaterFieldStroke.BRINK_M, 0.0, x)
				var at := strength * front(t * ts, lip, run, w_raw)
				core[t] = maxf(core[t], brink * WaterFieldStroke.BRINK_PEAK * at)
			elif x <= land:
				var build := smoothstep(0.0, WaterFieldStroke.FACE_RAMP * face_m, x)
				var at := strength * front(t * ts, lip, run, w_raw)
				core[t] = maxf(core[t], at * lerpf(WaterFieldStroke.FACE_TOP, 1.0, build))
			else:
				en[t] = maxf(en[t], exp(-(x - land) / decay) * strength * fw)
			var real := t * ts - st.y
			var d := real / kk
			var none := foot[t] > WaterFieldStroke.NO_FOOT * 0.5
			if absf(real) < WaterFieldStroke.FOOT_RANGE_M and (none or absf(d) < absf(foot[t])):
				foot[t] = d
	var carry := int(WaterFieldStroke.RIFFLE_CARRY_M / ts)
	var rs := WaterFieldStroke.RIFFLE_SLOPE
	for from in range(1, count - 1):
		var e := smoothstep(rs.x, rs.y, absf(lev[from + 1] - lev[from - 1]) / (2.0 * ts))
		e *= RIFFLE_WHITE
		if e <= 0.0 or _on_face(from * ts, steps):
			continue
		for c in mini(carry, count - 1 - from) + 1:
			en[from + c] = maxf(en[from + c], e * (1.0 - float(c) / float(carry + 1)))
	return {
		"level": lev, "energy": en, "core": core, "foot": foot, "has_fall": not steps.is_empty()
	}


## How much of a forming fall stands at arc `s` (0..1), the native fall_front
## (terra_stages.h) with the same numbers: a front from FRONT_BACK_M above the `lip` down to the end
## of its `run` as the weight `w` goes 0 to 1, soft over FRONT_EDGE_M either side; whole at w 1.
## Pure.
static func front(s: float, lip: float, run: float, w: float) -> float:
	if w >= 1.0:
		return 1.0
	var f := lip - FRONT_BACK_M + maxf(w, 0.0) * (run + FRONT_BACK_M + FRONT_EDGE_M)
	var x := minf(s, lip + run)
	return 1.0 - smoothstep(f - FRONT_EDGE_M, f + FRONT_EDGE_M, x)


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
	var raster: Dictionary = (
		ScatterNative
		. wfield_instance()
		. call(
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
	)
	return {"cells": cells, "distance": raster["distance"], "along": raster["along"]}


## On a fall's face only the curtain itself is the river's. The fill's bank rule
## (a sample past the half width holds the river's surface where it stands over dry ground by at
## most BANK_HOLD_M) would lay the face's falling level on the ledge's sides beside the curtain:
## pale sheets standing off its edges that change shape with every held send as the carve under
## them moves (150 to 2200 px of sheet stepping on and off beside the curtain between sends, and
## staying after the stroke). Every sample of `ras` before a step's foot that is not the
## curtain itself (its arc past the lip and within the half width) and lies beside the face (its arc
## past the lip) or past the lip's line (on the outside of a bend at the lip a sample reads the
## reach above and stands the upper level over the face's top: a flap beside the curtain) is moved
## out of the reach, so the fill skips it and the derive's own WL (the pool, or dry ground) stands
## there.
func _cut_face_banks(ras: Dictionary, river: Dictionary) -> void:
	var cells: Rect2i = ras["cells"]
	var dist: PackedFloat32Array = ras["distance"]
	var along: PackedFloat32Array = ras["along"]
	var steps: Array[Vector4] = river["steps"]
	var pts: PackedVector2Array = river["points"]
	var arc: PackedFloat32Array = river["arc"]
	var hw: float = river["hw"]
	var reach := hw + WaterGeometry.RIVER_BANK_M
	var f := field
	var weights: PackedFloat32Array = river.get("step_w", PackedFloat32Array())
	for i in steps.size():
		var st := steps[i]
		# A forming fall cuts its face banks by its weight, the cut band growing
		# outward from the curtain's edge to the reach, and by the fall's front at each sample
		# (front()), as the curtain.
		var w_raw := weights[i] if i < weights.size() else 1.0
		# The face's cells: the line's points over the step's arc (and one either side), grown by the
		# reach.
		var lo := Vector2(INF, INF)
		var hi := -lo
		for k in pts.size():
			var a0 := arc[k - 1] if k > 0 else arc[k]
			var a1 := arc[k + 1] if k + 1 < arc.size() else arc[k]
			if a1 >= st.x and a0 <= st.y:
				lo = lo.min(pts[k])
				hi = hi.max(pts[k])
		if lo.x > hi.x:
			continue
		var a := Vector2i(((lo - Vector2(reach, reach) - f.origin) / f.step).floor())
		var b := Vector2i(((hi + Vector2(reach, reach) - f.origin) / f.step).ceil())
		var box := Rect2i(a, b - a + Vector2i.ONE).intersection(cells)
		var lip := _at_arc(pts, arc, st.x)
		var dir := (_at_arc(pts, arc, minf(st.x + 1.0, st.y)) - lip).normalized()
		for z in range(box.position.y, box.end.y):
			for x in range(box.position.x, box.end.x):
				var k := (z - cells.position.y) * cells.size.x + (x - cells.position.x)
				var s := along[k]
				if dist[k] > reach or s >= st.y or (s > st.x and dist[k] <= hw):
					continue
				var show := front(s, st.x, st.y - st.x, w_raw)
				if show <= 0.0 or (show < 1.0 and dist[k] <= hw + (reach - hw) * (1.0 - show)):
					continue
				# Beside the face (its arc past the lip), or past the lip's line while the sample reads
				# the reach above (the outside of the bend at the lip: the upper level stood over the
				# face's top as a flap beside the curtain).
				var p := f.origin + Vector2(x, z) * f.step
				if s > st.x or (dir != Vector2.ZERO and (p - lip).dot(dir) > 0.0):
					dist[k] = reach + 1.0
	ras["distance"] = dist


## The point of the polyline `pts` (arc lengths `arc`) at arc `s`.
static func _at_arc(pts: PackedVector2Array, arc: PackedFloat32Array, s: float) -> Vector2:
	for k in range(1, pts.size()):
		if arc[k] >= s:
			var span := maxf(arc[k] - arc[k - 1], 1e-6)
			return pts[k - 1].lerp(pts[k], clampf((s - arc[k - 1]) / span, 0.0, 1.0))
	return pts[-1]
