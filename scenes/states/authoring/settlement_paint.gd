class_name SettlementPaint
extends RefCounted

## Lays the strokes SettlementGround planned as paint coats of the terrain core
## (TerraPaint.lay_coats: one gesture in the caller's group, so a Dress is one Ctrl+Z), and takes
## them back: unlay() removes the coats equal to a record's strokes (TerraPaint.unlay_coats), so
## Clear and a re-dress remove exactly the dressing's paint. Summary: docs/systems/settlements.md
## "Ground".
##
## Where the ground is not the core's (TerraEditor.active false: a map without a terrain section,
## refused by TerraEditor.refusal), neither lays or takes back anything: the settlement is placed
## and cleared without paving. A Blender map's dressing offers no village tool
## (VillageTool.works_on).


## Lays `strokes` (SettlementGround.plan's, in order) on `editor`'s ground as coats inside the
## caller's history group. Returns the number of history entries recorded (0 or 1).
static func lay(editor: AuthoringEditor, strokes: Array[Dictionary]) -> int:
	if not editor.terra.active():
		# Ground that cannot be edited (TerraEditor.refusal) takes no paving: the village stands.
		return 0
	return 1 if editor.terra.paint.lay_coats(strokes, "Pave") > 0 else 0


## Takes back the coats of `strokes` (a record's `ground`) from `editor`'s ground inside the
## caller's history group. Returns 1 when it changed anything, else 0.
static func unlay(editor: AuthoringEditor, strokes: Array[Dictionary]) -> int:
	if not editor.terra.active():
		return 0
	return editor.terra.paint.unlay_coats(strokes, "Take back paving")
