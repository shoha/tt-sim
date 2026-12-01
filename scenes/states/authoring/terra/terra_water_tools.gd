class_name TerraWaterTools
extends RefCounted
## The Water tool on terrain primitives (card terraform-p2-water; docs/systems/terraform.md
## "Tools"): with the terraforming core active, a river release, a pond stroke and a water erase
## are each one TerraEditor gesture of river (kind 4) and pond (kind 5) edits, and the derive does
## the rest: levels found downhill, the bed carved, an uphill stroke flipped, ends joined at the
## receiver's level, falls of FALL_MIN or more and riffles under it, a line over a rise cut
## through. The bridge writes the derived water and WaterEditor.land_external dresses it (wet
## dressing, AuthoredWater, wet rocks, the crossing follow, regrowth); its record becomes the
## gesture's water side (TerraEditor._land keeps it, undo and redo apply its props rows).
## Part of TerraEditor (`TerraEditor.water_tools`), split out by tool as each card adds its own.
##
## River. The drawn line (WaterBrush: smoothed, through_rises) in map XZ, one `add` of a drawn
## river (kind 18, card water-data-model: [width, depth, flow, x, z...], drawn_river_data() and
## flow_sign()) with the brush's width and the tile's depth (WaterBody.DEPTH_M): the derive
## conditions the line itself (within half a half-width) and builds its reaches from the pressed end
## by the generators' grammar (kind 4's falls, chutes and riffles), so the live build (W2) can hold
## it. Points past the map edge are kept: the bridge makes them
## the course into the haze (`beyond`). Before the add, the caps: the reaches the derive could make
## of it (reach_bound()) must fit MapDocument.MAX_RIVERS beside today's, since the bridge refuses a
## whole set over a cap and would leave the water as it was. The release's hints
## (WaterEditor.last_hints, which the Water tool toasts) are the off plan's end decisions at its
## ends (end_hints()).
##
## Pond (card water-data-model). The stroke's capsules are the pond: a press inside a dabbed pond
## (kind 19), or a stroke that touches one, appends its dabs to it (it keeps its depth); else one
## `add` of a new dabbed pond with the stroke's depth. The derive keeps the pond's signed distance,
## so the release costs no trace. A press inside a generator's outline pond (kind 5) extends that
## one as before: the dabs traced on release (PondOutline.trace) and merged into its outline, the
## trace on a worker with use_worker (step(), finish_traced(); TerraEditor.has_work() holds until
## its gesture opens, and a press, an undo or a redo opens it first).
##
## Erase (Ctrl, either tile). The rivers the stroke touches (their derived lines, within the half
## width) are removed whole, with every river whose water ends in one of them (recv_river, followed
## upstream); a dabbed pond it touches takes the stroke's dabs dry (an append of negative radii,
## its erased bite), or is removed when the stroke covers all of it (dry_or_removed()); an outline
## pond is clipped (`replace`) or removed when less than PondOutline.MIN_AREA_M2 is left. Levels
## settle to the new rims in the derive. The carve goes with the river (the bed is the river's: a
## deliberate change from today's, which kept it).

## Refusals (the brush toasts them; WaterBrush's words).
const FULL := WaterBrush.FULL
const NOTHING := WaterBrush.NOTHING
const REFUSED := "The terrain core refused that water."
## The labels of the gestures.
const RIVER_LABEL := "Carve river"
const POND_LABEL := "Paint pond"
const ERASE_LABEL := "Erase water"
## The derive's flat-reach rule (terraform.md "Flat reaches", native/src/terra_stages.h), for
## reach_bound(): a reach is at least MIN_REACH_M long but the head's and the tail's (a section's
## end that cannot merge), and reaches step by at least REACH_DEAD_BAND_M, which the 5 cm level
## lattice (LEVEL_QUANTUM_M) may round down by one step.
const MIN_REACH_M := 6.0
const REACH_DEAD_BAND_M := 0.5
const LEVEL_QUANTUM_M := 0.05
## A drawn river's flow sign is decided once its ends differ by at least this in ground height
## (flow_sign(); the probe water-live-data's rule); under it the derive compares the ends itself.
## The derive lets the ground overrule a stored sign only past FLOW_GUARD_M (terra_stages.h).
const FLOW_DECIDE_M := 0.15
## A pond or erase stroke's frames merge into one capsule while the merged one stays within this
## share of the brush radius of the frames' capsules (with_capsule()): 2 %, 6 cm on a 3 m brush, a
## quarter of the document's 0.25 m sample step.
const MERGE_SHARE := 0.02
## A frame's capsule continues the last one when it starts within this of its end (map metres: the
## floats are stored at single precision), and adds nothing when it also ends there.
const LINK_M := 0.001

## Why the last op refused ("" when it did not, or made nothing silently).
var last_refusal := ""
## The last river add's {"reach_bound"}, for tests (the derive conditions a drawn river itself).
var last_river: Dictionary = {}
## True: a pond or erase release traces its outline on a worker and opens its gesture on a later
## frame (the game: AuthoringEditor.create with spread_presses). False (tests, the play side): in
## the release.
var use_worker := false

var _owner: WeakRef = null
## The stroke in progress: {"kind": "pond" or "erase", "dabs": capsules (PondOutline.DAB floats
## each, map XZ), "depth", "target": pond id pressed inside, or -1}, or {}.
var _stroke: Dictionary = {}
## The release whose outline traces on a worker (use_worker): {"task", "stroke", "removed" (an
## erase's rivers, read at the release), "result" ({"outline"} once done)}, or {}.
var _traced: Dictionary = {}


func _init(terra: TerraEditor = null) -> void:
	_owner = weakref(terra) if terra != null else null


func _terra() -> TerraEditor:
	return _owner.get_ref() as TerraEditor if _owner != null else null


# ============================================================================
# River
# ============================================================================


## A river release (TerraEditor.river): `line` world XZ, `half_widths` world metres (one for all
## points works), depth class `depth`. The new primitive's id, or -1 (last_refusal says why; ""
## for a line too short to carve, which makes nothing).
func add_river(line: PackedVector2Array, half_widths: PackedFloat32Array, depth: int) -> int:
	last_refusal = ""
	last_river = {}
	var te := _terra()
	var e := te._editor()
	te.prepare_gesture()
	var scale := e.map_scale()
	var points := PackedVector2Array()
	var widths := PackedFloat32Array()
	for i in line.size():
		points.append(e.to_map_xz(Vector3(line[i].x, 0.0, line[i].y)))
		var w := half_widths[mini(i, half_widths.size() - 1)] if not half_widths.is_empty() else 1.0
		widths.append(clampf(w / scale, WaterBody.MIN_HALF_WIDTH_M, WaterBody.MAX_HALF_WIDTH_M))
	if points.size() < 2 or StrokePath.line_length(points) < StrokePath.MIN_LENGTH_M:
		e.water.last_refusal = WaterEditor.REFUSED_SHORT
		return -1
	var ground_of := WaterBrush.ground_reader(e)
	var ground := PackedFloat32Array()
	for p in line:
		ground.append(float(ground_of.call(p)))
	var bound := reach_bound(points, ground)
	if not fits(e.document, bound, 0):
		last_refusal = FULL
		return -1
	# The drawn river (kind 18): the line as drawn with its flow sign; the derive conditions it.
	last_river = {"reach_bound": bound}
	# Read before the add, as the off plan reads the water beside the stroke without its own.
	var hints := end_hints(e.document, points, widths, ground)
	var flow := flow_sign(ground)
	var data := drawn_river_data(points, widths, WaterBody.DEPTH_M[clampi(depth, 0, 2)], flow)
	te.begin_gesture()
	var id := te.edit({"op": "add", "kind": TerraCore.RIVER_DRAWN, "data": data})
	if id < 0:
		te.end_gesture(RIVER_LABEL)
		last_refusal = REFUSED
		return -1
	te.end_gesture(RIVER_LABEL)
	e.water.last_refusal = &""
	e.water.last_hints = hints
	return id


## River primitive data for conditioned `points` (map XZ) with half-widths `widths`: the widest
## half-width as the width (the kind has one), `depth_m`, then the points. Pure.
static func river_data(
	points: PackedVector2Array, widths: PackedFloat32Array, depth_m: float
) -> PackedFloat32Array:
	var hw := WaterBody.MIN_HALF_WIDTH_M
	for w in widths:
		hw = maxf(hw, w)
	var data := PackedFloat32Array([2.0 * hw, depth_m])
	for p in points:
		data.append_array([p.x, p.y])
	return data


## Drawn river primitive data (kind 18) for `points` as drawn (map XZ) with half-widths `widths`:
## the widest half-width as the width, `depth_m`, the flow sign `flow` (flow_sign()), then the
## points. Pure.
static func drawn_river_data(
	points: PackedVector2Array, widths: PackedFloat32Array, depth_m: float, flow: int
) -> PackedFloat32Array:
	var data := river_data(points, widths, depth_m)
	data.insert(2, float(signi(flow)))
	return data


## The flow sign of a line drawn over ground heights `ground` (one per point, drawn order): +1 when
## its start stands at least FLOW_DECIDE_M over its end (drawn downstream), -1 when under it by as
## much, else 0 (the derive compares the ends itself). Pure.
static func flow_sign(ground: PackedFloat32Array) -> int:
	if ground.size() < 2:
		return 0
	var drop := ground[0] - ground[ground.size() - 1]
	if drop >= FLOW_DECIDE_M:
		return 1
	return -1 if drop <= -FLOW_DECIDE_M else 0


## The most reaches the derive can make of a river along `points` (map XZ) over ground heights
## `ground` (map metres, one per point): no more than one per MIN_REACH_M of length plus the
## shorter head and tail, nor than one per smallest step (REACH_DEAD_BAND_M less a lattice step)
## of the running drop plus a fall and the end. Pure.
static func reach_bound(points: PackedVector2Array, ground: PackedFloat32Array) -> int:
	var by_length := floori(StrokePath.line_length(points) / MIN_REACH_M) + 2
	if ground.size() != points.size() or ground.is_empty():
		return by_length
	var lo := ground[0]
	var hi := ground[0]
	for h in ground:
		lo = minf(lo, h)
		hi = maxf(hi, h)
	return mini(by_length, floori((hi - lo) / (REACH_DEAD_BAND_M - LEVEL_QUANTUM_M)) + 2)


## The hints a river released along `points` (map XZ as drawn, half-widths `widths`, ground heights
## `ground`, map metres, one per point) raises on `doc` as it stands before the add (card
## terraform-p2-gaps, GAP-W1): the off plan's end decisions (WaterPorts.end_decision, worded by
## WaterHints.plan_hints) at the two ends in flow order (a line drawn uphill is turned round,
## WaterFallPlan.is_uphill, as the derive turns it), the head's level its ground and the tail's the
## lowest ground along the line (water is only lowered). So a head kept above a lower pond, or an
## end kept short of other water, is said as with the switch off. An end past the map edge says
## nothing (it runs on into the haze). The off plan's quiet note rise_removed is not raised: the
## derive's cut through a rise is silent by design (WaterHints: a cut is not said). Pure.
static func end_hints(
	doc: MapDocument,
	points: PackedVector2Array,
	widths: PackedFloat32Array,
	ground: PackedFloat32Array
) -> Array[Dictionary]:
	var none: Array[Dictionary] = []
	if points.size() < 2 or ground.size() != points.size() or widths.is_empty():
		return none
	var flow := points.duplicate()
	var sizes := widths.duplicate()
	var heights := ground.duplicate()
	if WaterFallPlan.is_uphill(ground):
		flow.reverse()
		sizes.reverse()
		heights.reverse()
	var lowest := heights[0]
	for h in heights:
		lowest = minf(lowest, h)
	var ports: GDScript = load(WaterEdit.PORTS_PATH)
	var half := doc.extent_m() * 0.5
	var ends: Array[Dictionary] = []
	for head: bool in [true, false]:
		var i := 0 if head else flow.size() - 1
		var at := flow[i]
		if absf(at.x) > half.x or absf(at.y) > half.y:
			ends.append({})
			continue
		var hw := sizes[mini(i, sizes.size() - 1)]
		var level := heights[0] if head else lowest
		ends.append(ports.end_decision(doc, at, level, hw, head, PackedInt32Array()))
	return load(WaterEdit.HINTS_PATH).plan_hints(PackedVector2Array(), {}, ends[0], ends[1])


## True when `doc`'s water (today's bodies, the derived reaches) can take `rivers` more river
## reaches and `ponds` more ponds within MapDocument's caps.
static func fits(doc: MapDocument, rivers: int, ponds: int) -> bool:
	var reaches := 0
	for body in doc.water_bodies:
		if body.is_river():
			reaches += 1
	var bodies := doc.water_bodies.size() + rivers + ponds
	return reaches + rivers <= MapDocument.MAX_RIVERS and bodies <= MapDocument.MAX_WATER_BODIES


# ============================================================================
# Pond and erase strokes
# ============================================================================


## A pond press of depth class `depth` at world point `hit` (TerraEditor.begin_pond): inside a pond
## it extends that one. False with last_refusal FULL when a new pond would pass the caps.
func begin_pond(depth: int, hit: Vector3) -> bool:
	last_refusal = ""
	var te := _terra()
	var e := te._editor()
	te.prepare_gesture()
	var target := pond_at(te.session().terra, e.to_map_xz(hit))
	if target < 0 and not fits(e.document, 0, 1):
		last_refusal = FULL
		return false
	_stroke = {"kind": "pond", "dabs": PackedFloat32Array(), "depth": depth, "target": target}
	return true


## An erase press (TerraEditor.begin_water_erase): false with last_refusal NOTHING when the
## document holds no water primitive.
func begin_erase() -> bool:
	last_refusal = ""
	var te := _terra()
	te.prepare_gesture()
	for p: Dictionary in te.session().terra.prims:
		if TerraCore.is_water(int(p.kind)):
			_stroke = {"kind": "erase", "dabs": PackedFloat32Array(), "depth": 0, "target": -1}
			return true
	last_refusal = NOTHING
	return false


## True while a pond or erase stroke is in progress.
func is_stroking() -> bool:
	return not _stroke.is_empty()


## One frame's capsule of the stroke (world points, world radius), kept as few capsules
## (with_capsule()).
func dab(from: Vector3, to: Vector3, radius: float) -> void:
	if _stroke.is_empty():
		return
	var e := _terra()._editor()
	var a := e.to_map_xz(from)
	var b := e.to_map_xz(to)
	# A packed array read from a Dictionary is a copy: change it and store it back.
	var dabs: PackedFloat32Array = _stroke.dabs
	_stroke.run = with_capsule(dabs, _stroke.get("run", {}), a, b, radius / e.map_scale())
	_stroke.dabs = dabs


## Adds capsule `a`-`b` of radius `r` (map XZ) to stroke capsules `dabs` (PondOutline.DAB floats
## each) in place, as few capsules as the stroke's shape allows (card water-data-model W1d: a brush
## lays one capsule a frame, 355 for a 5 m pond stroke held a second at its end, and the derive and
## the bridge's mask paid for each, so the release's water landed about 1 s after its carve). `run`
## is what the last capsule stands for ({"joints": the frames' points it merged, "r_min": their
## least radius}, {} at the start); returns it after the add. A capsule inside the last adds
## nothing; one that holds the last (the pond brush's dab grows while it dwells) takes its place;
## one that continues the last (it starts at the last's end, within LINK_M) extends it, at the
## larger radius, while every point the last stood for (its joints and end) stays within MERGE_SHARE
## of the radius of the longer line less the spread of the radii, so the pond's edge moves by at
## most MERGE_SHARE of the radius. Pure but for `dabs`.
static func with_capsule(
	dabs: PackedFloat32Array, run: Dictionary, a: Vector2, b: Vector2, r: float
) -> Dictionary:
	var n := dabs.size()
	if n >= PondOutline.DAB:
		var la := Vector2(dabs[n - 5], dabs[n - 4])
		var lb := Vector2(dabs[n - 3], dabs[n - 2])
		var lr := dabs[n - 1]
		if _inside(a, b, r, la, lb, lr):
			return run
		if _inside(la, lb, lr, a, b, r):
			dabs[n - 5] = a.x
			dabs[n - 4] = a.y
			dabs[n - 3] = b.x
			dabs[n - 2] = b.y
			dabs[n - 1] = r
			return {"joints": PackedVector2Array(), "r_min": r}
		if a.distance_to(lb) <= LINK_M:
			var r_min := minf(float(run.get("r_min", lr)), r)
			var r_max := maxf(lr, r)
			var room := r_max * MERGE_SHARE - (r_max - r_min)
			var joints: PackedVector2Array = run.get("joints", PackedVector2Array())
			var merged := room >= 0.0
			for p: Vector2 in joints + PackedVector2Array([lb]):
				merged = merged and _off_segment(p, la, b) <= room
			if merged:
				dabs[n - 3] = b.x
				dabs[n - 2] = b.y
				dabs[n - 1] = r_max
				var out := joints.duplicate()
				out.append(lb)
				return {"joints": out, "r_min": r_min}
	dabs.append_array([a.x, a.y, b.x, b.y, r])
	return {"joints": PackedVector2Array(), "r_min": r}


## True when capsule `a`-`b` of radius `r` lies inside capsule `c`-`d` of radius `s` (within
## LINK_M): both its ends are (a capsule's distance to a segment is convex along it).
static func _inside(a: Vector2, b: Vector2, r: float, c: Vector2, d: Vector2, s: float) -> bool:
	return _off_segment(a, c, d) + r <= s + LINK_M and _off_segment(b, c, d) + r <= s + LINK_M


## The distance from `p` to segment `a`-`b`.
static func _off_segment(p: Vector2, a: Vector2, b: Vector2) -> float:
	return Geometry2D.get_closest_point_to_segment(p, a, b).distance_to(p)


## Ends the stroke: one gesture (see the header). True when it changed anything; with use_worker,
## true when it may (its gesture opens once the trace is done: step(), finish_traced()).
func end_stroke() -> bool:
	var stroke := _stroke
	_stroke = {}
	if stroke.is_empty():
		return false
	var te := _terra()
	var dabs: PackedFloat32Array = stroke.dabs
	var target := int(stroke.target)
	if stroke.kind == "pond" and (target < 0 or not _outline_pond(te.session().terra, target)):
		# A dabbed pond: its dabs are the primitive, no trace.
		return _land_edits(dab_pond_edits(te.session().terra, stroke), POND_LABEL)
	# The rivers an erase takes are read now, from the derive as it has settled at the release.
	var removed: Array[int] = []
	if stroke.kind != "pond":
		removed = erased_by(te.session(), dabs)
	if not use_worker:
		return _land(stroke, removed, PondOutline.trace(dabs))
	var result := {}
	var task := WorkerThreadPool.add_task(
		func() -> void: result["outline"] = PondOutline.trace(dabs), false, "Pond outline"
	)
	_traced = {"task": task, "stroke": stroke, "removed": removed, "result": result}
	return true


## True while a release's outline is tracing on its worker (TerraEditor.has_work).
func is_tracing() -> bool:
	return not _traced.is_empty()


## One frame (TerraEditor.step): opens the traced release's gesture once its worker is done.
func step() -> void:
	if not _traced.is_empty() and WorkerThreadPool.is_task_completed(int(_traced.task)):
		finish_traced()


## Opens the traced release's gesture now, waiting for its worker: before anything that reads the
## document's primitives or the history (a press, an undo or a redo, TerraEditor.finish_work), so
## it lands in its place, as a release traced in its own frame does.
func finish_traced() -> void:
	if _traced.is_empty():
		return
	var traced := _traced
	_traced = {}
	WorkerThreadPool.wait_for_task_completion(int(traced.task))
	var outline: PackedVector2Array = (traced.result as Dictionary).get(
		"outline", PackedVector2Array()
	)
	_land(traced.stroke, traced.removed, outline)


## Waits for a trace in flight and drops it (the map goes away).
func release() -> void:
	if not _traced.is_empty():
		WorkerThreadPool.wait_for_task_completion(int(_traced.task))
	_traced = {}


## The release's gesture from `stroke`'s outline `outline` (PondOutline.trace of its dabs) and an
## erase's `removed` rivers (erased_by). True when it changed anything.
func _land(stroke: Dictionary, removed: Array[int], outline: PackedVector2Array) -> bool:
	var te := _terra()
	var s := te.session() if te != null else null
	if s == null:
		return false
	var changes := (
		pond_edits(s.terra, stroke, outline)
		if stroke.kind == "pond"
		else erase_edits(s.terra, removed, outline, stroke.dabs)
	)
	return _land_edits(changes, POND_LABEL if stroke.kind == "pond" else ERASE_LABEL)


## Applies `changes` as one gesture labelled `label`. True when it changed anything.
func _land_edits(changes: Array[Dictionary], label: String) -> bool:
	var te := _terra()
	if changes.is_empty() or te == null or te.session() == null:
		return false
	te.begin_gesture()
	for change: Dictionary in changes:
		if te.edit(change) < 0:
			push_warning("TerraWaterTools: the session refused a %s edit" % change.op)
	var g := te.end_gesture(label)
	return not g.is_empty()


## True when primitive `id` of `terra` is an outline pond (kind 5).
static func _outline_pond(terra: TerraDoc, id: int) -> bool:
	return int(terra.find(id).get("kind", -1)) == TerraCore.POND


## Abandons the stroke (nothing was applied yet).
func cancel_stroke() -> void:
	_stroke = {}


## The edits a pond stroke `stroke` makes on `terra` (see the header): [] when it painted nothing.
static func pond_changes(terra: TerraDoc, stroke: Dictionary) -> Array[Dictionary]:
	var target := int(stroke.target)
	if target < 0 or not _outline_pond(terra, target):
		return dab_pond_edits(terra, stroke)
	return pond_edits(terra, stroke, PondOutline.trace(stroke.dabs))


## The edits a dabbed pond stroke `stroke` makes on `terra`: its dabs appended to the dabbed pond
## it was pressed inside (its target) or else the first one it touches, or one `add` of a new dabbed
## pond of the stroke's depth; [] when it laid no dab. Pure.
static func dab_pond_edits(terra: TerraDoc, stroke: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var dabs: PackedFloat32Array = stroke.dabs
	if dabs.size() < PondOutline.DAB:
		return out
	var target := int(stroke.target)
	if target < 0:
		for p: Dictionary in terra.prims:
			if int(p.kind) == TerraCore.POND_DABS and not TerraDoc.is_muted(p):
				if dabs_touch(p.data, dabs):
					target = int(p.id)
					break
	if target >= 0:
		out.append({"op": "append", "id": target, "data": dabs})
		return out
	var depth_m: float = WaterBody.DEPTH_M[clampi(int(stroke.depth), 0, 2)]
	var data := PackedFloat32Array([depth_m]) + dabs
	out.append({"op": "add", "kind": TerraCore.POND_DABS, "data": data})
	return out


## True when a capsule of `dabs` (PondOutline.DAB floats each, map XZ) meets a wet dab of dabbed
## pond data `pond` (kind 19: the depth, then the dabs). Pure.
static func dabs_touch(pond: PackedFloat32Array, dabs: PackedFloat32Array) -> bool:
	var dab := PondOutline.DAB
	for k in range(1, pond.size() - dab + 1, dab):
		if pond[k + 4] <= 0.0:
			continue
		var a := Vector2(pond[k], pond[k + 1])
		var b := Vector2(pond[k + 2], pond[k + 3])
		for j in range(0, dabs.size() - dab + 1, dab):
			var c := Vector2(dabs[j], dabs[j + 1])
			var d := Vector2(dabs[j + 2], dabs[j + 3])
			var near := Geometry2D.get_closest_points_between_segments(a, b, c, d)
			if near[0].distance_to(near[1]) < pond[k + 4] + absf(dabs[j + 4]):
				return true
	return false


## The edit an erase of capsules `dabs` makes to dabbed pond `p` (a TerraDoc primitive of kind 19):
## its remove when the stroke covers every wet dab's ends and middle (the pond is gone), else the
## append of the stroke's dabs made dry (negative radii: the erased bite). Pure.
static func dry_or_removed(p: Dictionary, dabs: PackedFloat32Array) -> Dictionary:
	var data: PackedFloat32Array = p.data
	var dab := PondOutline.DAB
	var left := false
	for k in range(1, data.size() - dab + 1, dab):
		if data[k + 4] <= 0.0:
			continue
		var a := Vector2(data[k], data[k + 1])
		var b := Vector2(data[k + 2], data[k + 3])
		for at: Vector2 in [a, (a + b) * 0.5, b]:
			if not _covered(at, dabs):
				left = true
				break
		if left:
			break
	if not left:
		return {"op": "remove", "id": int(p.id)}
	var dry := dabs.duplicate()
	for j in range(4, dry.size(), dab):
		dry[j] = -absf(dry[j])
	return {"op": "append", "id": int(p.id), "data": dry}


## True when map point `at` lies inside a capsule of `dabs`.
static func _covered(at: Vector2, dabs: PackedFloat32Array) -> bool:
	var dab := PondOutline.DAB
	for j in range(0, dabs.size() - dab + 1, dab):
		var a := Vector2(dabs[j], dabs[j + 1])
		var b := Vector2(dabs[j + 2], dabs[j + 3])
		if Geometry2D.get_closest_point_to_segment(at, a, b).distance_to(at) < absf(dabs[j + 4]):
			return true
	return false


## pond_changes() with the stroke's dabs already traced to `traced` (PondOutline.trace).
static func pond_edits(
	terra: TerraDoc, stroke: Dictionary, traced: PackedVector2Array
) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var outline := traced
	if outline.is_empty():
		return out
	var depth_m: float = WaterBody.DEPTH_M[clampi(int(stroke.depth), 0, 2)]
	var target := int(stroke.target)
	if target >= 0:
		var old := PondOutline.of_data(terra.find(target).data)
		outline = PondOutline.merged(old, outline)
	for p: Dictionary in terra.prims:
		if int(p.kind) != TerraCore.POND or int(p.id) == target or outline.is_empty():
			continue
		var other := PondOutline.of_data(p.data)
		if PondOutline.overlaps(outline, other):
			outline = PondOutline.clipped(outline, other)
	if outline.size() < 3:
		return out
	var data := PackedFloat32Array([depth_m]) + PondOutline.floats(outline)
	if target >= 0:
		out.append({"op": "replace", "id": target, "data": data})
	else:
		out.append({"op": "add", "kind": TerraCore.POND, "data": data})
	return out


## The edits an erase stroke of capsules `dabs` makes on `s`'s document (see the header): the
## touched rivers and their tributaries removed, the covered ponds clipped or removed.
static func erase_changes(s: TerraSession, dabs: PackedFloat32Array) -> Array[Dictionary]:
	return erase_edits(s.terra, erased_by(s, dabs), PondOutline.trace(dabs), dabs)


## The river primitive ids an erase of capsules `dabs` removes on `s`'s document, by its derive as
## it has settled now (erased_rivers).
static func erased_by(s: TerraSession, dabs: PackedFloat32Array) -> Array[int]:
	var derive := s.settled_derive()
	var records: Array = derive.call("water_records").get("rivers", []) if derive != null else []
	return erased_rivers(s.terra, records, dabs)


## erase_changes() with its rivers `removed` (erased_by) and its dabs `dabs` traced to `cut`.
static func erase_edits(
	terra: TerraDoc, removed: Array[int], cut: PackedVector2Array, dabs := PackedFloat32Array()
) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for id in removed:
		out.append({"op": "remove", "id": id})
	for p: Dictionary in terra.prims:
		if int(p.kind) == TerraCore.POND_DABS and not TerraDoc.is_muted(p):
			if dabs_touch(p.data, dabs):
				out.append(dry_or_removed(p, dabs))
	if cut.is_empty():
		return out
	for p: Dictionary in terra.prims:
		if int(p.kind) != TerraCore.POND:
			continue
		var outline := PondOutline.of_data(p.data)
		if not PondOutline.overlaps(outline, cut):
			continue
		var left := PondOutline.clipped(outline, cut)
		if left.size() < 3:
			out.append({"op": "remove", "id": int(p.id)})
		else:
			var data := PackedFloat32Array([(p.data as PackedFloat32Array)[0]])
			out.append({"op": "replace", "id": int(p.id), "data": data + PondOutline.floats(left)})
	return out


## The river primitive ids an erase of capsules `dabs` removes, in document order: each whose
## line (its derived record in `records`, else its own points) comes within its half-width of a
## capsule, and every river whose record's water ends in one removed (followed upstream). Pure.
static func erased_rivers(terra: TerraDoc, records: Array, dabs: PackedFloat32Array) -> Array[int]:
	var lines := {}
	var into := {}
	for r: Dictionary in records:
		lines[int(r.id)] = [r.pts, float(r.hw)]
		into[int(r.id)] = int(r.get("recv_river", -1))
	var gone := {}
	for p: Dictionary in terra.prims:
		if not TerraCore.is_river(int(p.kind)):
			continue
		var id := int(p.id)
		var data: PackedFloat32Array = p.data
		var head := 3 if int(p.kind) == TerraCore.RIVER_DRAWN else 2
		var line: Array = lines.get(id, [data.slice(head), data[0] * 0.5])
		if _touches(line[0], float(line[1]), dabs):
			gone[id] = true
	var grew := true
	while grew:
		grew = false
		for id: int in into:
			if not gone.has(id) and gone.has(into[id]):
				gone[id] = true
				grew = true
	var out: Array[int] = []
	for p: Dictionary in terra.prims:
		if gone.has(int(p.id)) and TerraCore.is_river(int(p.kind)):
			out.append(int(p.id))
	return out


## The pond primitive that holds water at map point `at` (an outline pond's outline, a dabbed
## pond's last dab over it being wet), or -1.
static func pond_at(terra: TerraDoc, at: Vector2) -> int:
	for p: Dictionary in terra.prims:
		if TerraDoc.is_muted(p):
			continue
		if int(p.kind) == TerraCore.POND:
			if Geometry2D.is_point_in_polygon(at, PondOutline.of_data(p.data)):
				return int(p.id)
		elif int(p.kind) == TerraCore.POND_DABS and _wet_at(p.data, at):
			return int(p.id)
	return -1


## True when the last dab of dabbed pond data `data` over map point `at` is wet.
static func _wet_at(data: PackedFloat32Array, at: Vector2) -> bool:
	var dab := PondOutline.DAB
	var k := data.size() - dab
	while k >= 1:
		var a := Vector2(data[k], data[k + 1])
		var b := Vector2(data[k + 2], data[k + 3])
		if Geometry2D.get_closest_point_to_segment(at, a, b).distance_to(at) < absf(data[k + 4]):
			return data[k + 4] > 0.0
		k -= dab
	return false


## True when the line `flat` (x, z pairs) of half-width `hw` meets a capsule of `dabs`.
static func _touches(flat: PackedFloat32Array, hw: float, dabs: PackedFloat32Array) -> bool:
	var dab := PondOutline.DAB
	for k in range(0, dabs.size() - dab + 1, dab):
		var a := Vector2(dabs[k], dabs[k + 1])
		var b := Vector2(dabs[k + 2], dabs[k + 3])
		var reach := dabs[k + 4] + hw
		for i in range(0, flat.size() - 3, 2):
			var p := Vector2(flat[i], flat[i + 1])
			var q := Vector2(flat[i + 2], flat[i + 3])
			var near := Geometry2D.get_closest_points_between_segments(p, q, a, b)
			if near[0].distance_to(near[1]) <= reach:
				return true
	return false
