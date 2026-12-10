class_name TerraRiverProfile
extends RefCounted
## Spike river-profile (2026-12-08; docs/research/2026-12-08-smooth-terraform/approaches.md A1 with
## A5's idea for the curtain): the painted field's side of the continuous drawn-river model in
## native/src/terra_river_profile.cpp. Spike river-sketch: a profile river's falls are records
## again, each with a weight (how far the fall has formed, "fall_w" beside its own records
## "own_falls"), and the field's arc table draws 190's brink, curtain and foot from them scaled by
## that weight (TerraWaterField.table), so a fall's look grows in with its weight. The record also
## carries a pool weight per point of its line ("pool"), whose foam this adds.
##
## The switch is the native one (TerraDerive.set_river_profile, process-wide). Card river-ship
## (owner, board 223): the profile and the snapped fall's SNAP_DEFAULT are the game's default, on
## every peer alike since both are the native library's; the environment variables
## TT_RIVER_PROFILE=0 and TT_RIVER_SNAP=0 turn them off at start for A/B films, and set_enabled() /
## set_snap() flip them from a render job, a test or a probe.

## The foam a full pool carries at its centre (the field's energy, 0..1).
const POOL_WHITE := 0.95
## Card river-snap2: the snapped fall's switches (native terra_stages.h SNAP_*, the same bits).
## SNAP_ON the snapped fall; each rule adds to it: SNAP_EDGE the brink on the ledge's edge line
## nearest the deciding pen point (pinned, card river-snap3), SNAP_POOL one fall per ledge with a
## pool sized by its drop, SNAP_FREEZE nothing of a decided fall follows the pen, SNAP_EXIT a
## straight exit from the pool, SNAP_TIMED every arriving water revealed on a timer
## (PainterWaterArrival, held frames too). SNAP_DEFAULT is the default (as TT_RIVER_SNAP=1).
const SNAP_ON := 1
const SNAP_EDGE := 2
const SNAP_POOL := 4
const SNAP_FREEZE := 8
const SNAP_EXIT := 16
const SNAP_TIMED := 32
const SNAP_BARE := 64
const SNAP_DEFAULT := SNAP_ON | SNAP_EDGE | SNAP_POOL | SNAP_FREEZE

## The cached switches (snap_flags), -1 until read.
static var _snap_flags := -1


## Turns the native continuous river model on or off for every derive in this process.
static func set_enabled(on: bool) -> void:
	var derive: Object = ClassDB.instantiate("TerraDerive")
	if derive != null:
		derive.call("set_river_profile", on)


## Whether the native continuous river model is on.
static func enabled() -> bool:
	var derive: Object = ClassDB.instantiate("TerraDerive")
	return derive != null and bool(derive.call("river_profile"))


## Card river-snap: whether the snapped fall is on (it acts on profile rivers only). A snapped fall
## is decided whole in the derive, so its picture pours in over time (PainterFallLanding) as the
## reach model's does.
static func snap() -> bool:
	return enabled() and snap_flags() & SNAP_ON != 0


## Card river-snap2: whether snap rule `bit` (SNAP_*) is on, with the snapped fall and the profile.
static func snap_rule(bit: int) -> bool:
	return snap() and snap_flags() & bit != 0


## Card river-snap2: the snapped fall's switches, a bit mask of SNAP_* (0 off), process-wide in the
## native derive, SNAP_DEFAULT unless the environment variable TT_RIVER_SNAP sets it at start (0
## off, 1 SNAP_DEFAULT, 64 the snapped fall alone, any other number its rules); tests and probes
## set it here, as given. Read once and kept.
static func snap_flags() -> int:
	if _snap_flags < 0:
		var derive: Object = ClassDB.instantiate("TerraDerive")
		_snap_flags = int(derive.call("river_snap")) if derive != null else 0
	return _snap_flags


## Sets the snapped fall's switches (SNAP_* bits; any rule turns SNAP_ON on, 0 turns all off).
static func set_snap(flags: int) -> void:
	var derive: Object = ClassDB.instantiate("TerraDerive")
	if derive != null:
		derive.call("set_river_snap", flags)
	_snap_flags = -1


## Adds the pool foam of profile record `rec` to `river`'s arc table (the one
## TerraWaterField.table made from its level line and weighted steps). Every value is a max of the
## pool weights read at the table's arc, so it is as continuous as they are.
static func paint_table(river: Dictionary, rec: Dictionary) -> void:
	var pool: PackedFloat32Array = rec.get("pool", PackedFloat32Array())
	var arc: PackedFloat32Array = river["arc"]
	if pool.size() != arc.size() or arc.size() < 2:
		return
	var table: Dictionary = river["table"]
	var en: PackedFloat32Array = table["energy"]
	var ts := WaterFieldStroke.TABLE_STEP
	var k := 1
	for t in en.size():
		var s := t * ts
		while k < arc.size() - 1 and arc[k] < s:
			k += 1
		var span := maxf(arc[k] - arc[k - 1], 1e-6)
		var u := clampf((s - arc[k - 1]) / span, 0.0, 1.0)
		var p := lerpf(pool[k - 1], pool[k], u)
		en[t] = maxf(en[t], p * POOL_WHITE)
	table["energy"] = en
