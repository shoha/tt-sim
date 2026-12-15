class_name SettlementPaint
extends RefCounted

## Writes the strokes SettlementGround planned into the map's painted surfaces, as AuthoringEditor's
## own Paint strokes do (SurfaceStroke): the same slots, the same weights, the same history diffs,
## so the paint undoes, redoes, clears plants under a `built` surface and reaches a live-edit peer
## as the ordinary `surface` op. Each run of strokes on one surface is one SurfaceStroke and one
## history entry; SettlementEditor opens a history group round the lot, so a Dress is one Ctrl+Z.
## Summary: docs/systems/settlements.md "Ground".
##
## unlay() is the other direction: it takes back the strokes a record remembers (SettlementUnpaint)
## as one `surface` history entry of the same kind, so Clear and a re-dress remove exactly the
## dressing's paint, in the caller's group, and undo and peers need nothing new.
##
## With the terrain core active the paving is paint coats instead (TerraPaint.lay_coats, one
## gesture in the caller's group), and unlay removes the coats equal to the record's strokes. Where
## TerraEditor.refusal() refuses the ground (a map without a terrain section), neither lays or
## takes back anything: the settlement is placed and cleared without paving.


## Paints `strokes` (SettlementGround.plan's, in order) into `editor`'s document and records each
## run as a history entry (inside the caller's group). Returns the number of entries recorded. The
## ground, scatter and peers follow through AuthoringEditor.apply_surface_diff, the method the
## entry's redo calls.
static func lay(editor: AuthoringEditor, strokes: Array[Dictionary]) -> int:
	if editor.terra.refusal() != "":
		# Ground that cannot be edited (TerraEditor.refusal) takes no paving: the village stands.
		return 0
	if editor.terra.active():
		# The ground is the terrain core's (card terraform-p2-paint-path): the paving is coats.
		return 1 if editor.terra.paint.lay_coats(strokes, "Pave") > 0 else 0
	var recorded := 0
	var run: SurfaceStroke = null
	var surface := ""
	for stroke in strokes:
		if run == null or str(stroke["surface"]) != surface:
			recorded += _finish(editor, run, surface)
			surface = str(stroke["surface"])
			run = SurfaceStroke.begin(editor.document, surface, false)
		if run != null:
			run.dab(stroke["from"], stroke["to"], stroke["radius"], stroke["seconds"])
	recorded += _finish(editor, run, surface)
	return recorded


## Takes back the paint of `strokes` (a record's `ground`) from `editor`'s document and records it
## as one history entry (inside the caller's group). Returns 1 when it changed anything, else 0.
static func unlay(editor: AuthoringEditor, strokes: Array[Dictionary]) -> int:
	if editor.terra.refusal() != "":
		return 0
	if editor.terra.active():
		return editor.terra.paint.unlay_coats(strokes, "Take back paving")
	var diff := SettlementUnpaint.remove(editor.document, strokes)
	if diff.is_empty():
		return 0
	editor.apply_surface_diff(diff, true)
	(
		editor
		. history
		. record(
			{
				"label": "Take back paving",
				"undo": editor.apply_surface_diff.bind(diff, false),
				"redo": editor.apply_surface_diff.bind(diff, true),
				"bytes": int(diff.bytes),
			}
		)
	)
	return 1


## Ends `run`, applies its diff to the ground and records it. 1 when it changed anything.
static func _finish(editor: AuthoringEditor, run: SurfaceStroke, surface: String) -> int:
	if run == null:
		return 0
	var diff := run.finish()
	if diff.is_empty():
		return 0
	editor.apply_surface_diff(diff, true)
	(
		editor
		. history
		. record(
			{
				"label": "Pave " + AuthoringPanel.surface_label(surface).to_lower(),
				"undo": editor.apply_surface_diff.bind(diff, false),
				"redo": editor.apply_surface_diff.bind(diff, true),
				"bytes": int(diff.bytes),
			}
		)
	)
	return 1
