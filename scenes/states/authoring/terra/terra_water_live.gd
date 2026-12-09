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
## of the brush's width at the press (a drawn river over a stub), so water shows at once, and a
## release before then keeps that pool (card river-gesture: what the held stroke showed stays).
##
## Redraw (card river-merge, TerraRiverMerge). A river pressed inside a drawn river edits that river
## instead: each held frame replaces it with the line so far spliced in (`_merged`), so a stroke
## along a river never draws a second river over it, held or settled.
##
## Look-ahead (card held-today, the owner's board 174 note: the held river never drops at a ledge
## the finished river bridges). A gap narrower than GAP_M between two raised grounds (a Sculpt Tier
## outline's) is bridged by the derive, but while the pen is in it its far rim is not on the line
## yet, so the held solve saw a lone step and showed a fall the finished river does not have. Each
## held frame's data therefore asks the derive (the flow slot, AHEAD_TAG) to read the ground
## AHEAD_M past the pen along the line's end direction for the gap fill only: the reach is never
## carved, never a level, and moves with the pen. With no rim ahead nothing changes, so a real
## fall appears exactly when it did. The release sends the line as drawn, without the tag.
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

## The held derive cost past which the Joiner lets it land on the next frame (W2b, at the Joiner).
const JOIN_MAX_USEC := 5000
## The look-ahead's reach past the pen (map metres, see the header): GAP_M (terra_stages.h) and
## half a metre, so the far rim of any gap the derive bridges is in view from the gap's near edge.
const AHEAD_M := 4.5
## The drawn river's flow slot at or under this tags a held frame's look-ahead (terra_stages.h
## AHEAD_TAG: the reach is AHEAD_TAG less the slot).
const AHEAD_TAG := -100.0
## The least pen travel (map metres) from the press that gives the pool's line a direction to look
## ahead along.
const AHEAD_DIR_M := 0.5

## True: held frames ask for the look-ahead (the game); false: today's held line (the film's A/B).
static var look_ahead := true

## The same-frame landing (see the header), taken only while the last held derive cost at most
## JOIN_MAX_USEC, and only when the derive is done by the Joiner's turn (TerraBridgeLive.join).
static var join := true
## True: the Joiner waits for a busy derive (W2b's join, the measuring job's A/B); false: it never
## waits (the game, card perf-held-river).
static var join_wait := false

## True: a Water press on an active core is live (the game). False: the release path.
var on := false
## True: the release's ground work runs over the frames after it (see the header; the game).
## False: all of it in the release frame (tests, as before).
var defer := false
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
## River pressed inside a drawn river (card river-merge): that river's data before the stroke, the
## stroke editing it (`_id`) while it runs along it; empty for a new river.
var _into := PackedFloat32Array()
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
	# Card river-merge: a river pressed inside a drawn river edits that river (see `_into`).
	_into = PackedFloat32Array()
	if kind == "river" and TerraRiverMerge.on:
		# (The brush's width is not known at the press: the least river's half-width stands in.)
		var target := TerraRiverMerge.river_at(
			te.session().terra, _press, WaterBody.MIN_HALF_WIDTH_M
		)
		if target >= 0:
			_id = target
			_into = te.session().terra.find(target).data
	# Card fall-combine: a held river's fall level and front never reverse while held (the native
	# memory, cleared here and on the release). Not for a merging stroke: its held river is a
	# settled one whose fall is already there.
	TerraCore.set_held_hold(kind == "river" and _into.is_empty())
	_sent = PackedFloat32Array()
	_dabs = PackedFloat32Array()
	_run = {}
	_grew = false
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

	func _enter_tree() -> void:
		if not RenderingServer.frame_post_draw.is_connected(_after_draw):
			RenderingServer.frame_post_draw.connect(_after_draw)

	func _exit_tree() -> void:
		if RenderingServer.frame_post_draw.is_connected(_after_draw):
			RenderingServer.frame_post_draw.disconnect(_after_draw)

	## Card river-perf: once the frame is drawn, a held derive that is done lands now (never
	## waited for), so the painted water's job for it runs through the next frame's process and
	## the lockstep join finds it done or nearly. It shows in the same frame as before: the next.
	func _after_draw() -> void:
		if live == null or not TerraWaterLive.join or not PainterWaterLockstep.early:
			return
		if not (live.is_drawing() or live.is_stroking()):
			return
		var s := live._terra().session() if live._terra() != null else null
		if s != null and s.bridge != null:
			TerraBridgeLive.join(s.bridge as TerraBridge, false)

	func _process(_delta: float) -> void:
		if live == null or not TerraWaterLive.join:
			return
		if not (live.is_drawing() or live.is_stroking()):
			return
		_land_derive()
		# Lockstep (card river-lockstep): the painted water of the landing the ground shows lands
		# in this frame too, whichever frame's call landed it (this join or the brush's held send).
		var s := live._terra().session() if live._terra() != null else null
		var bridge := s.bridge as TerraBridge if s != null else null
		var view: Object = bridge.water_view() if bridge != null else null
		if view is PainterWaterField:
			PainterWaterLockstep.join(view as PainterWaterField)

	func _land_derive() -> void:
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
	var t0 := Time.get_ticks_usec()
	# A merging stroke's data is the merge alone (card river-speed: the plain line was built too).
	var data := (
		river_data(line, half_width, look_ahead) if _into.is_empty() else _merged(line, half_width)
	)
	if data.is_empty() or data == _sent:
		return
	_send(data, TerraCore.RIVER_DRAWN, Time.get_ticks_usec() - t0, line.size())


## A merging stroke's data (see `_into`): the river it was pressed in with the line spliced in;
## empty while the line is too short to say anything (the river stays as it was). A line that
## leaves the river (a branch drawn from inside it) puts the river back as it was and goes on as
## a new river of its own.
func _merged(line: PackedVector2Array, half_width: float) -> PackedFloat32Array:
	var data := river_data(line, half_width)
	var points := TerraRiverMerge.points_of(data)
	if StrokePath.line_length(points) < StrokePath.MIN_LENGTH_M:
		return PackedFloat32Array()
	var merged := TerraRiverMerge.merge_into(_into, points, data[0] * 0.5)
	if not merged.is_empty():
		return merged
	if not _sent.is_empty():
		_send(_into, TerraCore.RIVER_DRAWN, 0, 0)
	_into = PackedFloat32Array()
	_id = -1
	_sent = PackedFloat32Array()
	TerraCore.set_held_hold(true)
	return river_data(line, half_width, look_ahead)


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
func flush() -> void:
	if not is_stroking() or not _grew or not _ground_ready():
		return
	_grew = false
	var data := _base + _dabs
	if data.size() < 1 + PondOutline.DAB or data == _sent:
		return
	_send(data, TerraCore.POND_DABS, 0, _dabs.size() / PondOutline.DAB)


## Ends a live river with its final `line` and `half_width` (WaterBrush.end). True when it made a
## river. A river already held lands as held (keeps_held): the final line (the gesture's finished,
## rise-routed line) would re-solve the whole river, and its carve landed over a held fall in the
## release frame and hid the fall's water for about 0.3 s (card live-fall-steady).
func end_river(line: PackedVector2Array, half_width: float) -> bool:
	if not is_drawing():
		return false
	if not _into.is_empty():
		# A merging stroke keeps its last held merge (as a held river does, below); a click inside
		# a river changes nothing.
		if _sent.is_empty() and _ground_ready():
			# (Its first line long enough comes at the release: a merge, or a new river when it
			# left the river already.)
			var merged := _merged(line, half_width)
			if not merged.is_empty():
				merged[2] = maxf(merged[2], 1.0)
				_send(merged, TerraCore.RIVER_DRAWN, 0, line.size(), false)
		if _sent.is_empty():
			_id = -1
		return _release()
	if keeps_held():
		if _sent[2] <= AHEAD_TAG:
			# The held data asked for the look-ahead: the release sends the same line without it,
			# so the record is the line as drawn (where the look-ahead decided nothing the derive
			# solves it the same, and lands nothing new).
			var plain := _sent.duplicate()
			plain[2] = 1.0
			_send(plain, TerraCore.RIVER_DRAWN, 0, (plain.size() - 3) / 2, false)
		_merge()
		return _release()
	if _ground_ready():
		var t0 := Time.get_ticks_usec()
		var data := river_data(line, half_width)
		if not data.is_empty() and data != _sent:
			_send(data, TerraCore.RIVER_DRAWN, Time.get_ticks_usec() - t0, line.size(), false)
	_merge()
	return _release()


## With TerraRiverMerge.on, a released river that runs along a drawn river merges into it (see
## TerraRiverMerge): the stroke's primitive removed and the old river's line replaced, as held
## edits of the stroke's own gesture, so the release lands the merged river.
func _merge() -> void:
	if not TerraRiverMerge.on or _id < 0 or _sent.size() < 7:
		return
	var te := _terra()
	var points := TerraRiverMerge.points_of(_sent)
	var merge := TerraRiverMerge.merge_of(te.session().terra, points, _sent[0] * 0.5, _id)
	if merge.is_empty():
		return
	TerraCore.set_held_hold(false)
	te.edit({"op": "remove", "id": _id}, true, false)
	te.edit({"op": "replace", "id": int(merge.id), "data": merge.data}, true, false)


## True when the release keeps the river as held (end_river): a held edit was sent.
func keeps_held() -> bool:
	return _id >= 0 and not _sent.is_empty()


## Ends a live pond stroke (TerraEditor.end_stroke): the last capsules sent.
func end_pond() -> bool:
	if not is_stroking():
		return false
	flush()
	return _release()


## Abandons the live stroke: its edits are taken back as an undo would.
func cancel() -> void:
	if _kind == "" or _ending:
		return
	var te := _terra()
	var e := te._editor()
	_kind = ""
	TerraCore.set_held_hold(false)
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
	if _release_step > 0:
		_release_frame()
		return
	if not _ending or _convert.is_empty():
		return
	if not WorkerThreadPool.is_task_completed(int(_convert.task)):
		return
	_finish()


## The drawn river's data (kind 18) for `line` (world XZ) `half_width` wide: the line as drawn,
## or the pool at the press while it is shorter than StrokePath.MIN_LENGTH_M (see the header). The
## drawn order is the flow (card river-direction): the press is the source, held or settled. With
## `ahead` (a held frame, `look_ahead`) a line past the pool asks the derive for the look-ahead.
func river_data(line: PackedVector2Array, half_width: float, ahead := false) -> PackedFloat32Array:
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
		if _press.distance_to(tip) < POOL_STUB_M:
			tip = _press + Vector2(POOL_STUB_M, 0.0)
		# The pool's line keeps the look-ahead once the pen has a direction (AHEAD_DIR_M): the
		# film's first-ledge drop was here, the pool's level sinking 1.30 to 0.65 m over 0.3 s
		# into a gap whose far rim the 2 m pool line never reached.
		ahead = ahead and _press.distance_to(tip) >= AHEAD_DIR_M
		points = PackedVector2Array([_press, tip])
		widths = PackedFloat32Array([w, w])
	var data := TerraWaterTools.drawn_river_data(points, widths, depth_m)
	if ahead:
		data[2] = AHEAD_TAG - AHEAD_M
	return data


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
	TerraCore.set_held_hold(false)
	e.heights.ending_external()
	if defer and _id >= 0 and not _sent.is_empty():
		_ending = true
		_release_step = 1
		last_end_usec = {
			"frame": Engine.get_process_frames(), "release": Time.get_ticks_usec() - t0
		}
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
