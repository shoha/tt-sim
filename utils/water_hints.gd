class_name WaterHints
extends RefCounted

## The structured authoring hints of a river add: what a committed river stroke asked of the author
## that the plan did not fix by itself, as records
##   {"kind": StringName, "pos": Vector2 (map XZ), "fixes": Array[StringName], "detail": Dictionary}
## so a tool can show them, a test can count them, and nothing blocks the stroke: a hint is only
## ever said, never required. TerraWaterTools makes them from the end decisions of a river the
## terrain core carved (plan_hints() with WaterPorts' decisions), and the Water tool toasts the
## first one worth saying (toast_text()). A river cut through a rise is not said: the cut is the
## rule, not a surprise.
##
## Kinds:
##  - climb: a STORED stroke climbs (WaterField's `climb` event: a document whose water was written
##    by hand or by another tool);
##  - perched_head: the stroke's head stands above a lower pond or river within snap reach; it was
##    kept (the water would otherwise be cut down to the pond's level);
##  - end_below_water, end_near_water_below: a stroke end at or short of other water at another
##    level, kept as drawn;
##  - end_snapped: a stroke end was moved into the water it stopped short of (join, inflow, fall
##    into, outlet), by `detail.displacement` meters.
## Loaded by path (WaterEdit.HINTS_PATH: naming it would join the start-up script graph,
## test_boot_graph).

## Kinds that are worth a toast (the author may want to act on them), the most telling first.
const SAID: Array[StringName] = [
	&"perched_head",
	&"end_below_water",
	&"end_near_water_below",
]

## The sentence per kind.
const KIND_TEXT := {
	&"climb": "Part of the river stands higher than the water upstream of it.",
	&"perched_head": "The river starts high above a lower pond and was kept as drawn.",
	&"end_below_water": "The river ends below water of another level and was kept as drawn.",
	&"end_near_water_below": "The river stops short of lower water and was kept as drawn.",
	&"end_snapped": "The end of the river was joined to the water beside it.",
}

## The words of a fix action.
const FIX_TEXT := {
	&"carve_fall": "carve a fall",
	&"move_head": "move the head",
	&"keep_spring": "keep it as a spring",
	&"raise_end": "raise the end",
	&"make_outlet": "make it the pond's outlet",
	&"keep": "keep it as drawn",
	&"extend_to_water": "extend the end into the water",
}


## One hint record.
static func make(
	kind: StringName, pos: Vector2, fixes: Array[StringName] = [], detail: Dictionary = {}
) -> Dictionary:
	return {"kind": kind, "pos": pos, "fixes": fixes, "detail": detail}


## The hints of a river's ends: `head` and `tail` are the end decisions of WaterPorts
## (end_decision()). `_course` and `_fit` are not read: the terrain core reports no level fit, and
## TerraWaterTools passes them empty.
static func plan_hints(
	_course: PackedVector2Array, _fit: Dictionary, head: Dictionary, tail: Dictionary
) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for end: Dictionary in [head, tail]:
		var action: StringName = end.get("action", &"none")
		if action == &"flag":
			var kind: StringName = end.kind
			kind = &"perched_head" if kind == &"head_above_water" else kind
			out.append(make(kind, end.target, _typed(end.fixes), {"gap_m": float(end.gap)}))
		elif action != &"none":
			out.append(
				make(
					&"end_snapped",
					end.target,
					[],
					{"action": action, "displacement": float(end.displacement)}
				)
			)
	return out


## The toast for `hints`: the first hint worth saying, its sentence and the fixes as text
## ("... You can carve a fall, move the head or keep it as drawn."); "" when none is.
static func toast_text(hints: Array) -> String:
	for kind in SAID:
		for hint: Dictionary in hints:
			if hint.kind == kind:
				return describe(hint)
	return ""


## One hint as text: its sentence and, when it has fixes, "You can a, b or c."
static func describe(hint: Dictionary) -> String:
	var text: String = KIND_TEXT.get(hint.kind, String(hint.kind))
	var names: Array[String] = []
	for fix: StringName in hint.fixes:
		names.append(String(FIX_TEXT.get(fix, fix)))
	if names.is_empty():
		return text
	var list := names[0]
	if names.size() > 1:
		list = ", ".join(names.slice(0, names.size() - 1)) + " or " + names[-1]
	return "%s You can %s." % [text, list]


static func _typed(fixes: Array) -> Array[StringName]:
	var out: Array[StringName] = []
	for fix in fixes:
		out.append(fix)
	return out
