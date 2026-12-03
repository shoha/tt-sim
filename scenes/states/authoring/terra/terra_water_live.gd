class_name TerraWaterLive
extends RefCounted
## Live water (card water-tiles-build, W2a; docs/systems/terraform.md "Live water"): a held Water
## stroke carves its bed and fills with water under the pen every frame, as Tiny Glade does, and
## the release changes nothing on screen. On in the game (`on`, AuthoringEditor.create with
## spread_presses); tests and the play side take the release path (TerraWaterTools).
##
## River. The press opens a TerraEditor gesture and HeightEditor's external stroke, as a held
## Sculpt stroke does (TerraSculpt). Every frame whose line moved sends the line as drawn (the
## gesture's line ended at the pointer) as one held edit of a drawn river (kind 18,
## TerraWaterTools.drawn_river_data): the first an `add`, each later one a `replace`, pipelined
## (TerraBridge.held with lag). The derive conditions the line in its tip window and keeps every
## level more than 12 m behind the tip where it was (card water-data-model's laws), so the water
## behind the pen never moves. Until the line is StrokePath.MIN_LENGTH_M long the stroke is a pool
## of the brush's width at the press (a drawn river over a stub), so water shows at once.
##
## Pond. Each frame's capsule joins the stroke's capsules (TerraWaterTools.with_capsule), and every
## flush that grew them sends the dabbed pond (kind 19: the depth, then the capsules) whole: a new
## pond's `add`, then `replace`, or a `replace` of the dabbed pond pressed inside (its capsules and
## the stroke's). A press inside a generator's outline pond (kind 5) is not live: the release path
## traces and merges it.
##
## Landing. TerraBridgeLive draws each held landing from the derive's tiles in the frame it lands:
## the carve (GroundGrid), the water (WaterGrid, kind 7, in the painted water's own material) and
## the bed (GroundGrid's wet layers, kind 6). The painted water (PainterWaterField) follows the held
## landings as for any held stroke; where it has drawn a sample the grid steps aside, so the water
## is one painted water before, during and after the release. With `join` the derive the brush
## started this frame lands in the same frame (a late Joiner node); without it, on the next.
##
## Release. The last line goes out, the pipelined derive is taken, and the derive's water is
## converted to bodies on a worker over a snapshot with the external stroke still open. With
## `defer` (the game) the release frame does none of the ground work (W2d: it cost 20-25 ms at
## 320 ft against 11 ms held): step() takes the held derive on the first frame it is done, without
## waiting, lands the wet dressing on the next and then starts the conversion; nothing new is
## drawn meanwhile (the held landing's tiles show the stroke as drawn), and the gesture is recorded
## a frame after the external stroke ends. Once the conversion is done
## (step()), the bodies are written, then the external stroke ends (the heights into the document,
## followers, the wet dressing, the regeneration) and the gesture is recorded. The plants standing
## in the new water stay gone (ScatterHide.drop_all). The water grid goes once the painted water has
## drawn everything (DROP_FRAMES after it is idle), which shows nothing new.
##
## Timings. Every held frame appends its costs to `frames` (main thread, microseconds) for the
## measuring job (docs/research/2026-12-01-water-tiles-build in the suite).

const RIVER_LABEL := TerraWaterTools.RIVER_LABEL
const POND_LABEL := TerraWaterTools.POND_LABEL
## Frames the water grid outlives the painted water's catching up after a release.
const DROP_FRAMES := 2
## The pool's stub (map metres) before the pointer has moved.
const POOL_STUB_M := 0.1
## The press's pool grows in (card fall-handover-ground round 8; with `front`): its width and its
## carve's depth start at POOL_GROW_MIN of theirs and reach them POOL_GROW_S after the press (12
## frames at 50 fps), so the pool and its basin open together instead of landing whole.
const POOL_GROW_S := 0.25
const POOL_GROW_MIN := 0.3

## The held derive cost past which the Joiner lets it land on the next frame (W2b, at the Joiner).
const JOIN_MAX_USEC := 5000

## The same-frame landing (see the header), taken only while the last held derive cost at most
## JOIN_MAX_USEC, and only when the derive is done by the Joiner's turn (TerraBridgeLive.join).
static var join := true
## True: the Joiner waits for a busy derive (W2b's join, the measuring job's A/B); false: it never
## waits (the game, card perf-held-river).
static var join_wait := false
## True (card fall-handover-ground round 6): until the line is a river the pool stays the press's
## own stub (POOL_STUB_M), never stretched to the pointer. Stretched, its level followed the lowest
## ground the stub reached, so the press's pool drained step by step as the hand moved downhill
## (1.35 to 0.30 m over five frames on the tier fall) and its last frame flooded the dip the river
## then drained. False: the stub runs from the press to the pointer (the A/B).
static var stub_fixed := true
## The held flow front's speed, map metres a second (card fall-handover-ground round 7,
## TerraFlowFront; with `front`): the held send cuts the line at a front that advances this fast
## from the press, so the carve and the water reveal together behind it and a fast hand never lands
## a reach in one frame. 0: the line as drawn (the A/B).
static var front_m_s := 4.0
## The front's follow (round 11, TerraFlowFront.advance's `lag`, seconds): it closes its gap to the
## pen within about this, so it trails a hand by the hand's speed times this (about 1.3 m at 6 m/s)
## rather than by more each second. At 4 m/s alone the front trailed a 6 m/s hand by 7 m at the
## release and the derive's record trailed the front by another 3 to 4 m, so the tier fall's water
## stayed at the head pool for 2.6 s of a 3.6 s hold. 0: the fixed speed alone (the A/B).
static var front_lag_s := 0.2

## True: a Water press on an active core is live (the game). False: the release path.
var on := false
## True: the release's ground work runs over the frames after it (see the header; the game).
## False: all of it in the release frame (tests, as before).
var defer := false
## True: a held river reveals behind the flow front (front_m_s; the game). False: each held frame
## sends the line to the pointer (tests, as before).
var front := false
## One entry per held frame sent (see the header), and the release's costs.
var frames: Array[Dictionary] = []
var last_end_usec: Dictionary = {}
## Microseconds the Joiner waited for each held derive, and each of its landings' whole cost.
var join_waits := PackedInt32Array()
var join_usec := PackedInt32Array()
## Held derives the Joiner left to the next frame since the press, still busy at its turn.
var join_skips := 0

var _owner: WeakRef = null
## "river", "pond" or "" (none); `_ending` while the release's conversion runs.
var _kind := ""
var _ending := false
## The primitive the stroke edits (-1: not yet), its depth class, the last data sent.
var _id := -1
var _depth := 1
var _sent := PackedFloat32Array()
## River: the flow sign once decided (0: not yet).
var _flow := 0
## Pond: the stroke's capsules, their merge run, the data before the stroke (the depth, and the
## capsules of the dabbed pond pressed inside) and whether the capsules grew since the last send.
var _dabs := PackedFloat32Array()
var _run: Dictionary = {}
var _base := PackedFloat32Array()
var _grew := false
## The release's conversion in flight ({"task", "result"}), or {}.
var _convert: Dictionary = {}
## A deferred release's next frame (`defer`): 1 take the held derive, 2 the wet dressing and the
## conversion's start, 3 the gesture's record (of the ground `_record`); 0 none.
var _release_step := 0
var _record: Dictionary = {}
var _t0 := 0
var _press := Vector2.ZERO
## Frames left before the release drops the water grid (-1: none), and the Joiner node.
var _drop_frames := -1
## True when the drop to come ends a release (the plants keep giving way until the finished scatter
## takes over, TerraBridgeLive.drop), false when it ends a cancelled stroke.
var _released := false
var _joiner: Node = null
## The flow front (map metres along the line from the press), and a release waiting for it to reach
## the line's end ({"line", "w"} while the front catches up, see end_river; {} none).
var _front_m := 0.0
var _catch: Dictionary = {}


func _init(terra: TerraEditor = null) -> void:
	_owner = weakref(terra) if terra != null else null


func _terra() -> TerraEditor:
	return _owner.get_ref() as TerraEditor if _owner != null else null


## True while a live river is being drawn.
func is_drawing() -> bool:
	return _kind == "river" and not _ending


## True while a live pond stroke takes capsules.
func is_stroking() -> bool:
	return _kind == "pond" and not _ending


## True while the release's conversion runs or the water grid waits to go (TerraEditor.has_work).
func is_ending() -> bool:
	return _ending or _drop_frames >= 0


## Opens a live stroke of `kind` ("river" or "pond") of depth class `depth` pressed at world point
## `hit`. False when it is not live (`on` off, the core inactive, a press inside an outline pond, a
## new water over the caps): the release path takes the stroke.
func begin(kind: String, depth: int, hit: Vector3) -> bool:
	var te := _terra()
	if not on or te == null or not te.active() or _ending:
		return false
	var e := te._editor()
	te.prepare_gesture()
	_press = e.to_map_xz(hit)
	_id = -1
	_base = PackedFloat32Array([WaterBody.DEPTH_M[clampi(depth, 0, 2)]])
	if kind == "pond":
		var target := TerraWaterTools.pond_at(te.session().terra, _press)
		if target >= 0 and int(te.session().terra.find(target).kind) != TerraCore.POND_DABS:
			return false
		if target >= 0:
			_id = target
			_base = te.session().terra.find(target).data
	if _id < 0 and not TerraWaterTools.fits(e.document, 1 if kind == "river" else 0, 1):
		return false
	_kind = kind
	_depth = depth
	_sent = PackedFloat32Array()
	_flow = 0
	_dabs = PackedFloat32Array()
	_run = {}
	_grew = false
	_front_m = 0.0
	_catch = {}
	frames.clear()
	_t0 = Time.get_ticks_msec()
	te.begin_gesture()
	e.heights.begin_external(false)
	_bridge_set("live_hold", true)
	_drop_frames = -1
	join_waits = PackedInt32Array()
	join_usec = PackedInt32Array()
	join_skips = 0
	TerraBridgeLive.prepare(te.session().bridge as TerraBridge)
	if join and (_joiner == null or not is_instance_valid(_joiner)):
		_joiner = Joiner.new()
		_joiner.name = "WaterLiveJoiner"
		_joiner.set("live", self)
		_joiner.process_priority = 900
		(Engine.get_main_loop() as SceneTree).root.add_child(_joiner)
	return true


## The same-frame landing's late node (see `join`): after every other node's process, it takes the
## held derive the brush started this frame if it is done, and lands it before the draw.
class Joiner:
	extends Node
	var live: TerraWaterLive = null

	func _process(_delta: float) -> void:
		if live == null or not TerraWaterLive.join:
			return
		if not (live.is_drawing() or live.is_stroking() or not live._catch.is_empty()):
			return
		# W2b's decision: the join's wait is the derive's time on the frame's critical path, so it
		# joins only while the stroke's derive is cheap (a river's 3 ms: 9.6 ms frames against 6.7 a
		# frame later, and one frame less to the pixel); a dearer one (a pond's 9 ms: 19.0 ms frames
		# against 5.7) lands on the next frame, as with `join` off.
		if not live.frames.is_empty():
			var stages: Dictionary = live.frames[live.frames.size() - 1].get("derive", {})
			if int(stages.get("total", 0)) > JOIN_MAX_USEC:
				return
		var s := live._terra().session() if live._terra() != null else null
		if s == null or s.bridge == null:
			return
		# A derive still busy lands on the next frame instead of waiting (card perf-held-river).
		var t0 := Time.get_ticks_usec()
		var waited := TerraBridgeLive.join(s.bridge as TerraBridge, TerraWaterLive.join_wait)
		if waited == -2:
			live.join_skips += 1
		elif waited >= 0:
			live.join_waits.append(waited)
			live.join_usec.append(Time.get_ticks_usec() - t0)


## One frame of a live river: `line` the gesture's line (world XZ) ended at the pointer,
## `half_width` world metres. Sends it when it moved (see the header).
func river_frame(line: PackedVector2Array, half_width: float) -> void:
	if not is_drawing() or not _ground_ready():
		return
	_send_front(line, half_width)


## Sends `line` (world XZ) cut at the flow front, which advances one frame first (`front`;
## TerraFlowFront), when the data moved. True once the front stands at the line's end.
func _send_front(line: PackedVector2Array, half_width: float) -> bool:
	var t0 := Time.get_ticks_usec()
	var shown := line
	var reached := true
	if front and front_m_s > 0.0 and line.size() >= 2:
		var scale := _terra()._editor().map_scale()
		var length := StrokePath.line_length(line) / scale
		var tree := Engine.get_main_loop() as SceneTree
		var dt := minf(tree.root.get_process_delta_time(), 0.1) if tree != null else 0.0
		_front_m = TerraFlowFront.advance(_front_m, length, front_m_s, dt, front_lag_s)
		reached = _front_m >= length - 1e-4
		shown = TerraFlowFront.cut(line, _front_m * scale)
	var data := river_data(shown, half_width)
	if not data.is_empty() and data != _sent:
		_send(data, TerraCore.RIVER_DRAWN, Time.get_ticks_usec() - t0, shown.size())
	return reached


## A release waiting for the flow front (end_river): one more held frame of the front; once it
## stands at the line's end, the release goes on as end_river's.
func _catch_step() -> void:
	var line: PackedVector2Array = _catch.line
	var w := float(_catch.w)
	if not _send_front(line, w):
		return
	_catch = {}
	_ending = false
	end_river(line, w)


## One frame's capsule of a live pond (world points, world radius).
func dab(from: Vector3, to: Vector3, radius: float) -> void:
	if not is_stroking():
		return
	var e := _terra()._editor()
	var n := _dabs.size()
	var last := _dabs.duplicate()
	_run = TerraWaterTools.with_capsule(
		_dabs, _run, e.to_map_xz(from), e.to_map_xz(to), radius / e.map_scale()
	)
	_grew = _grew or _dabs.size() != n or _dabs != last


## One frame of a live pond (TerraEditor.flush): the capsules go out when they grew.
func flush(whole := false) -> void:
	if not is_stroking() or not _ground_ready():
		return
	# The press's pond grows in as a river's pool does (round 11; with `front`): its new capsules'
	# radii from POOL_GROW_MIN of theirs over POOL_GROW_S, a send each frame until they stand whole.
	# `whole` (the release): the capsules as drawn, so a quick tap keeps its whole pond.
	var age := (Time.get_ticks_msec() - _t0) / 1000.0
	var growing := front and not whole and age < POOL_GROW_S + 0.1
	if not _grew and not growing and not whole:
		return
	_grew = false
	var data := _base + (grown_dabs(_dabs, pool_share(age)) if growing else _dabs)
	if data.size() < 1 + PondOutline.DAB or data == _sent:
		return
	_send(data, TerraCore.POND_DABS, 0, _dabs.size() / PondOutline.DAB)


## Ends a live river with its final `line` and `half_width` (WaterBrush.end). True when it made a
## river.
func end_river(line: PackedVector2Array, half_width: float) -> bool:
	if not is_drawing():
		return false
	# The front still short of the pen (`front`, the game's deferred release): the release waits while
	# it finishes (step(), _catch_step), so the last reach flows in rather than landing at once.
	if front and defer and _id >= 0 and _ground_ready() and not _send_front(line, half_width):
		_catch = {"line": line, "w": half_width}
		_ending = true
		return true
	if _ground_ready():
		var t0 := Time.get_ticks_usec()
		var data := river_data(line, half_width)
		if not data.is_empty() and data != _sent:
			_send(data, TerraCore.RIVER_DRAWN, Time.get_ticks_usec() - t0, line.size(), false)
	return _release()


## Ends a live pond stroke (TerraEditor.end_stroke): the last capsules sent.
func end_pond() -> bool:
	if not is_stroking():
		return false
	flush(true)
	return _release()


## Abandons the live stroke: its edits are taken back as an undo would.
func cancel() -> void:
	if _kind == "" or _ending:
		return
	var te := _terra()
	var e := te._editor()
	_kind = ""
	e.heights.ending_external()
	te.finish_held()
	var record := e.heights.end_external()
	_bridge_set("live_hold", false)
	var inverse := te.abandon_gesture()
	if not inverse.is_empty():
		te.apply_edits(inverse, record, false)
	_drop_frames = DROP_FRAMES
	_released = false


## One frame (TerraEditor.step): ends the release once its conversion is done.
func step() -> void:
	_drop_step()
	if not _catch.is_empty():
		_catch_step()
		return
	if _release_step > 0:
		_release_frame()
		return
	if not _ending or _convert.is_empty():
		return
	if not WorkerThreadPool.is_task_completed(int(_convert.task)):
		return
	_finish()


## The share of its width and depth the press's pool has `elapsed_s` seconds after the press
## (POOL_GROW_S; pure, smooth).
static func pool_share(elapsed_s: float) -> float:
	return lerpf(POOL_GROW_MIN, 1.0, smoothstep(0.0, POOL_GROW_S, elapsed_s))


## `dabs` (PondOutline.DAB floats each) with each radius `share` of its own (pure).
static func grown_dabs(dabs: PackedFloat32Array, share: float) -> PackedFloat32Array:
	var out := dabs.duplicate()
	for i in range(PondOutline.DAB - 1, out.size(), PondOutline.DAB):
		out[i] *= share
	return out


## The drawn river's data (kind 18) for `line` (world XZ) `half_width` wide: the line as drawn,
## or the pool at the press while it is shorter than StrokePath.MIN_LENGTH_M (see the header). The
## flow sign is decided once, from the ground the stroke started from at its ends.
func river_data(line: PackedVector2Array, half_width: float) -> PackedFloat32Array:
	var e := _terra()._editor()
	var w := clampf(
		half_width / e.map_scale(), WaterBody.MIN_HALF_WIDTH_M, WaterBody.MAX_HALF_WIDTH_M
	)
	var points := PackedVector2Array()
	var widths := PackedFloat32Array()
	for p in line:
		points.append(e.to_map_xz(Vector3(p.x, 0.0, p.y)))
		widths.append(w)
	var depth_m: float = WaterBody.DEPTH_M[clampi(_depth, 0, 2)]
	if points.size() < 2 or StrokePath.line_length(points) < StrokePath.MIN_LENGTH_M:
		var tip := points[points.size() - 1] if not points.is_empty() else _press
		# Coherent (stub_fixed): the pool stays the press's own, never reaching toward the pointer.
		if stub_fixed or _press.distance_to(tip) < POOL_STUB_M:
			tip = _press + Vector2(POOL_STUB_M, 0.0)
		points = PackedVector2Array([_press, tip])
		# The press's pool grows in (with the front, the game's held stroke): its width and its
		# carve's depth from POOL_GROW_MIN of theirs to all over POOL_GROW_S, a send each frame.
		if front and not _ending:
			var g := pool_share((Time.get_ticks_msec() - _t0) / 1000.0)
			w = maxf(w * g, WaterBody.MIN_HALF_WIDTH_M)
			depth_m *= g
		widths = PackedFloat32Array([w, w])
		return TerraWaterTools.drawn_river_data(points, widths, depth_m, 0)
	if _flow == 0:
		var ground_of := WaterBrush.ground_reader(e)
		_flow = TerraWaterTools.flow_sign(
			PackedFloat32Array(
				[float(ground_of.call(line[0])), float(ground_of.call(line[line.size() - 1]))]
			)
		)
	return TerraWaterTools.drawn_river_data(points, widths, depth_m, _flow)


# ============================================================================
# Internals
# ============================================================================


## True once the external stroke has begun (it waits for the ground work before it, as Sculpt's).
func _ground_ready() -> bool:
	var e := _terra()._editor()
	return e.heights.is_external() or e.heights.begin_external(false)


## Sends `data` as the stroke's held edit (add, then replace; `lag` pipelines it) and logs the
## frame's costs (`prep_usec`: the line's data; `n` points or capsules).
func _send(data: PackedFloat32Array, kind: int, prep_usec: int, n: int, lag := true) -> void:
	var te := _terra()
	var s := te.session()
	var change := (
		{"op": "add", "kind": kind, "data": data, "flags": 0}
		if _id < 0
		else {"op": "replace", "id": _id, "data": data}
	)
	var t := Time.get_ticks_usec()
	var out := te.edit(change, true, lag and _id >= 0)
	var edit_usec := Time.get_ticks_usec() - t
	if out < 0:
		return
	if _id < 0:
		_id = out
	_sent = data
	var bridge: Object = s.bridge
	var stages: Dictionary = s.last_held_stages.get("usec", {})
	(
		frames
		. append(
			{
				"ms": Time.get_ticks_msec() - _t0,
				"frame": Engine.get_process_frames(),
				"n": n,
				"floats": data.size(),
				"prep": prep_usec,
				"edit": edit_usec,
				"take": int(bridge.get("last_take_usec")),
				"held": int(bridge.get("last_held_usec")),
				"live": (bridge.get("live_usec") as Dictionary).duplicate(),
				"derive": stages.duplicate(),
			}
		)
	)


## The release (see the header): the pipelined derive taken, the conversion started on a worker.
func _release() -> bool:
	var te := _terra()
	var e := te._editor()
	var t0 := Time.get_ticks_usec()
	e.heights.ending_external()
	if defer and _id >= 0 and not _sent.is_empty():
		_ending = true
		_release_step = 1
		last_end_usec = {"frame": Engine.get_process_frames(), "release": Time.get_ticks_usec() - t0}
		return true
	te.finish_held()
	var t1 := Time.get_ticks_usec()
	last_end_usec = {"finish_held": t1 - t0, "frame": Engine.get_process_frames()}
	if _id < 0 or _sent.is_empty():
		_kind = ""
		var record := e.heights.end_external()
		_bridge_set("live_hold", false)
		te.end_gesture(RIVER_LABEL, record, false)
		_drop_frames = DROP_FRAMES
		return false
	_ending = true
	_convert = TerraBridgeLive.convert_start(te.session().bridge as TerraBridge)
	last_end_usec["convert_start"] = Time.get_ticks_usec() - t1
	if _convert.is_empty():
		_finish()
	return true


## A deferred release's frame (`defer`, see the header): the held derive lands once it is done
## (TerraBridge.finish_held without the wet dressing, no wait), then on the next frame the wet
## dressing and the conversion's start.
func _release_frame() -> void:
	var s := _terra().session()
	var bridge := s.bridge as TerraBridge if s != null else null
	var t0 := Time.get_ticks_usec()
	if _release_step == 3:
		_release_step = 0
		var record := _record
		_record = {}
		_end_gesture(record)
		return
	if _release_step == 1:
		if bridge != null and s.held_pending() and bool(s._derive.call("is_busy")):
			return
		if bridge != null:
			bridge.finish_held(false)
		_release_step = 2
		last_end_usec["finish_held"] = Time.get_ticks_usec() - t0
		last_end_usec["finish_frame"] = Engine.get_process_frames()
		return
	_release_step = 0
	if bridge != null:
		bridge.land_wet()
		last_end_usec["wet"] = Time.get_ticks_usec() - t0
		_convert = TerraBridgeLive.convert_start(bridge)
	last_end_usec["convert_start"] = Time.get_ticks_usec() - t0
	if _convert.is_empty():
		_finish()


## The release's end once its conversion is done: bodies written, the painted water's held follow
## of the stroke's last water (no arrival: it is drawn already), the external stroke ended, the
## gesture recorded.
func _finish() -> void:
	var te := _terra()
	var e := te._editor()
	var t0 := Time.get_ticks_usec()
	var bridge := te.session().bridge as TerraBridge
	if not _convert.is_empty():
		TerraBridgeLive.convert_land(bridge, _convert)
		last_end_usec["convert_worker"] = int((_convert.result as Dictionary).get("usec", 0))
	_convert = {}
	bridge._follow_water(true)
	_drop_frames = DROP_FRAMES
	_released = true
	var t1 := Time.get_ticks_usec()
	var record := e.heights.end_external()
	var t2 := Time.get_ticks_usec()
	_bridge_set("live_hold", false)
	last_end_usec.merge({"convert_land": t1 - t0, "external": t2 - t1})
	if defer:
		# (The gesture's record goes on the next frame: 4-7 ms of its own.)
		_record = record
		_release_step = 3
		return
	_end_gesture(record)


## Records the release's gesture from the external stroke's ground `record`: the release is over.
func _end_gesture(record: Dictionary) -> void:
	var t := Time.get_ticks_usec()
	var label := RIVER_LABEL if _kind == "river" else POND_LABEL
	_kind = ""
	_ending = false
	_terra().end_gesture(label, record, false)
	last_end_usec["gesture"] = Time.get_ticks_usec() - t


## After a release, drops the water grid DROP_FRAMES frames after the painted water has drawn the
## stroke's water (no update in flight, nothing waiting).
func _drop_step() -> void:
	if _drop_frames < 0:
		if WaterGrid.handed() and _terra() != null and _terra().session() != null:
			TerraBridgeLive.hand_over(_terra().session().bridge as TerraBridge)
		return
	var te := _terra()
	var s := te.session() if te != null else null
	if s == null or s.bridge == null:
		_drop_frames = -1
		return
	var bridge := s.bridge as TerraBridge
	var view := bridge.water_view()
	var busy := bridge.water_waiting() or (view != null and bool(view.call("updating")))
	# W2b: the grid (and the plants' shader collapse with it) also outlives the scatter's
	# regeneration after the release, which takes the drowned plants out itself, so the drop's CPU
	# hide finds none and the painted trees are not regathered a second time.
	if busy or TerraBridgeLive.settling(bridge):
		_drop_frames = DROP_FRAMES
		return
	_drop_frames -= 1
	if _drop_frames > 0:
		return
	_drop_frames = -1
	TerraBridgeLive.drop(bridge, _released)


func _bridge_set(key: String, value: Variant) -> void:
	var s := _terra().session()
	if s != null and s.bridge != null:
		s.bridge.set(key, value)
