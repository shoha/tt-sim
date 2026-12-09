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
## The switch is the native one (TerraDerive.set_river_profile, process-wide, off by default):
## set_enabled() flips it from a render job or a probe.

## The foam a full pool carries at its centre (the field's energy, 0..1).
const POOL_WHITE := 0.95


## Turns the native continuous river model on or off for every derive in this process.
static func set_enabled(on: bool) -> void:
	var derive: Object = ClassDB.instantiate("TerraDerive")
	if derive != null:
		derive.call("set_river_profile", on)


## Whether the native continuous river model is on.
static func enabled() -> bool:
	var derive: Object = ClassDB.instantiate("TerraDerive")
	return derive != null and bool(derive.call("river_profile"))


## Card river-snap: whether the snapped fall is on (the environment variable TT_RIVER_SNAP, read
## by the native side at start; it acts on profile rivers only). A snapped fall is decided whole in
## the derive, so its picture pours in over time (PainterFallLanding) as the reach model's does.
static func snap() -> bool:
	return enabled() and OS.get_environment("TT_RIVER_SNAP") != ""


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
