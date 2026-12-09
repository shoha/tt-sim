class_name TerraRiverProfile
extends RefCounted
## Spike river-profile (2026-12-08; docs/research/2026-12-08-smooth-terraform/approaches.md A1 with
## A5's idea for the curtain): the painted field's side of the continuous drawn-river model in
## native/src/terra_river_profile.cpp. A profile river makes no fall record; its record carries a
## fall weight and a pool weight per point of its line ("fall_weight", "pool"), and the field's arc
## table draws the curtain and the foot's foam from them, so a fall's look grows in with its weight
## instead of appearing with a record.
##
## The switch is the native one (TerraDerive.set_river_profile, process-wide, off by default):
## set() flips it from a render job or a probe.

## The foam a full pool carries at its centre (the field's energy, 0..1).
const POOL_WHITE := 0.95
## The curtain's core at a weight of 1 (the face core's top, WaterFieldStroke.FACE_TOP, at 0).
const CORE_FULL := 1.0


## Turns the native continuous river model on or off for every derive in this process.
static func set_enabled(on: bool) -> void:
	var derive: Object = ClassDB.instantiate("TerraDerive")
	if derive != null:
		derive.call("set_river_profile", on)


## Whether the native continuous river model is on.
static func enabled() -> bool:
	var derive: Object = ClassDB.instantiate("TerraDerive")
	return derive != null and bool(derive.call("river_profile"))


## Adds the curtain core and the pool foam of profile record `rec` to `river`'s arc table (the one
## TerraWaterField.table made from its level line). Every value is a max of the weights read at the
## table's arc, so it is as continuous as they are.
static func paint_table(river: Dictionary, rec: Dictionary) -> void:
	var fw: PackedFloat32Array = rec.get("fall_weight", PackedFloat32Array())
	var pool: PackedFloat32Array = rec.get("pool", PackedFloat32Array())
	var arc: PackedFloat32Array = river["arc"]
	if fw.size() != arc.size() or pool.size() != arc.size() or arc.size() < 2:
		return
	var table: Dictionary = river["table"]
	var core: PackedFloat32Array = table["core"]
	var en: PackedFloat32Array = table["energy"]
	var ts := WaterFieldStroke.TABLE_STEP
	var k := 1
	for t in core.size():
		var s := t * ts
		while k < arc.size() - 1 and arc[k] < s:
			k += 1
		var span := maxf(arc[k] - arc[k - 1], 1e-6)
		var u := clampf((s - arc[k - 1]) / span, 0.0, 1.0)
		var w := lerpf(fw[k - 1], fw[k], u)
		var p := lerpf(pool[k - 1], pool[k], u)
		core[t] = maxf(core[t], w * lerpf(WaterFieldStroke.FACE_TOP, CORE_FULL, w))
		en[t] = maxf(en[t], p * POOL_WHITE)
	table["core"] = core
	table["energy"] = en
