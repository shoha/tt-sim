class_name TerraRiverProfile
extends RefCounted
## The painted field's side of the continuous drawn-river model in
## native/src/terra_river_profile.cpp. A profile river's falls are records, each with a weight (how
## far the fall has formed, "fall_w" beside its own records "own_falls"), and the field's arc table
## draws the brink, curtain and foot from them scaled by that weight (TerraWaterField.table), so a
## fall's look grows in with its weight. The record also carries a pool weight per point of its line
## ("pool"), whose foam this adds.
##
## Every drawn river the native derive solves is this model, and every fall it finds is a snapped
## fall (decided whole in one derive: its brink, run and pool are a template the later stroke does
## not move), on every peer alike since both are the native library's. There is no GDScript
## derive: without the native library a map has no terrain session and no drawn river is solved
## (TerraCore.native_available()). The reach model (native/src/terra_water.cpp) solves only the
## generators' rivers (kind 4).

## The foam a full pool carries at its center (the field's energy, 0..1).
const POOL_WHITE := 0.95


## Whether drawn rivers take this model and its snapped falls: true wherever the native class
## exists, so true wherever a terrain session can run; false only where the library is missing
## and no derive runs at all. A snapped fall is decided whole in the derive, so its picture pours
## in over time (PainterFallLanding) as a reach model fall does.
static func active() -> bool:
	return ClassDB.class_exists(TerraCore.CLASS_NAME)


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
