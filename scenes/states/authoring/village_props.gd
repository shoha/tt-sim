class_name VillageProps
extends RefCounted

## The furnishing half of the Village tool's brush (VillageBrush owns one): which standing piece
## the pointer is over, which is picked, and the gestures that edit it (docs/systems/villages.md
## section 14). Hover a piece and it is outlined; click picks it; drag moves it and the release
## pins it where it is put (refused over water, a steep bank, a house, a bridge, another piece, or
## off its own plaza, lot or street: VillagePieceHome); Q and E turn it, R shows another draw of it
## (both pin it); Swap cycles the props that belong in that kind of place; Delete or Remove takes it
## away; Back lets a pinned piece go back to its rule. Swap, Back and Remove are in the pane and
## beside the picked piece's ring (VillagePieceButtons). The
## record is SettlementEditor's (remove_furnishing, pin_furnishing, swap_furnishing,
## unpin_furnishing, restore_furnishings: one history entry each), the rules VillageFurnishings'. A
## piece is found by its slot name, so it stays picked through the rebuilds an edit causes.

## A press on a piece, not yet dragged; and dragged past a click's distance.
const GESTURE_PICK := &"prop_pick"
const GESTURE_MOVE := &"prop_move"
## The words beside the cursor.
const HOVER := "Drag to move this piece, click to pick it"
const HOVER_FIELD := "Click to pick this piece, Delete removes it"
const HOVER_PICKED := "Drag to move it, Q and E turn it, Delete removes it"
const MOVE_HINT := "Release to put it here"
## A piece's drawn center stands this share of its radius above its foot; the pointer reaches it
## within its drawn size plus this many pixels.
const DRAWN_CENTER := 0.8
## The carried piece's ghost, and the same where the place is refused (GeometryInstance3D
## transparency: 0 opaque, 1 gone).
const GHOST_FADE := 0.55
const GHOST_REFUSED_FADE := 0.68
## The faint copies a Put back would stand, while the pointer is over its button.
const RESTORE_FADE := 0.6
const PICK_PAD_PX := 10.0
## The toast a removal leaves, and the button on it.
const REMOVED_TOAST := "Removed %s"
const PUT_BACK_WORDS := "Put back"
## The pill's text size: the body size, since the caption's 14 falls under the floor on a 720p
## window once the interface scales down (it falls to 13).
const PILL_PX := 16

## Test seam: the plaza and field tests, whose coordinates are chosen on bare ground, set it false
## so a stall there does not take the press. False leaves every piece untouchable; the game keeps
## it true.
static var touchable: bool = true

## The picked piece (a village and a slot name), the one under the pointer, and the held gesture.
var village: int = -1
var slot: String = ""
var hover_village: int = -1
var hover_slot: String = ""
var gesture: StringName = &""
## The name of the piece the last removal took ("barrel"), for the toast and tests.
var last_removed: String = ""
## The pieces a Put back would restore, drawn as faint ghosts while the pointer is over its button
## ({"item", "y", "normal", "ref"} rows), and their meshes.
var restoring: Array[Dictionary] = []

var _pad_m: float = 0.0
var _ghost: MeshInstance3D = null
var _ghost_layer: AuthoredSettlements = null
var _hidden_doc: MapDocument = null
var _hidden_slot: String = ""
var _restore_ghosts: Array[MeshInstance3D] = []
## Removal toast tag -> [village, slot], until its piece is back (_dismiss_returned).
var _removal_toasts: Dictionary = {}
var _over_building: bool = false
var _camera: Camera3D = null
var _pointer: Vector2 = Vector2.ZERO
var _blocks: Callable = Callable()
var _press_at: Vector2 = Vector2.ZERO
var _offset: Vector2 = Vector2.ZERO
var _dest: Vector2 = Vector2.ZERO
var _reason: StringName = &""
var _plans: Array[PackedVector2Array] = []
var _rows: Array[Dictionary] = []
## Where the carried piece belongs (VillagePieceHome.of), made when the move starts.
var _home: Dictionary = {}
var _info: Dictionary = {}


## The layer that stands the furnishings of `editor`'s map, or null.
static func layer_of(editor: AuthoringEditor) -> AuthoredSettlements:
	if editor == null or not is_instance_valid(editor.map_root):
		return null
	return editor.map_root.get_node_or_null(AuthoredSettlements.NODE_NAME) as AuthoredSettlements


## The standing pieces of village `id` ({"item", "y", ...} rows).
static func rows_of(editor: AuthoringEditor, id: int) -> Array[Dictionary]:
	var layer := layer_of(editor)
	return layer.standing(id) if layer != null else ([] as Array[Dictionary])


## Whether a piece is picked, or under the pointer.
func has_picked() -> bool:
	return slot != ""


func has_hover() -> bool:
	return hover_slot != ""


## The picked piece's placement ({} when none stands), or village `id`'s piece `piece`.
func item(editor: AuthoringEditor, id: int = -2, piece: String = "") -> Dictionary:
	var want_village := village if id == -2 else id
	var want_slot := slot if piece == "" else piece
	for row in rows_of(editor, want_village):
		if str(row["item"]["slot"]) == want_slot:
			return row["item"]
	return {}


## The picked piece's whole standing row ({"item", "y", "normal", "ref"}), or {} when none stands.
func picked_row(editor: AuthoringEditor) -> Dictionary:
	if slot == "":
		return {}
	var layer := layer_of(editor)
	return layer.standing_row(village, slot) if layer != null else {}


## Where the held move would put the piece (map XZ), the reason that place is refused (&"" none),
## and whether a move is held.
func destination() -> Vector2:
	return _dest


func refusal() -> StringName:
	return _reason if gesture == GESTURE_MOVE else &""


func moving() -> bool:
	return gesture == GESTURE_MOVE


## Lets go of the picked piece (not a held gesture).
func drop() -> void:
	village = -1
	slot = ""
	_info = {}


## Lets go of everything: the pick, the hover and a held gesture.
func clear() -> void:
	reset()
	drop()
	_drop_restore_ghosts()
	hover_village = -1
	hover_slot = ""


## Drops a held gesture.
func reset() -> void:
	gesture = &""
	_reason = &""
	_plans = []
	_rows = []
	_home = {}
	_free_ghost()


## Carries a translucent copy of the dragged piece at map point `at` (ground height `y`, the
## original's when NAN), so the player sees what is being carried; fainter where the place is
## refused. Built on the first call of a move and freed when the gesture ends.
func _carry_ghost(editor: AuthoringEditor, at: Vector2, y: float) -> void:
	var layer := layer_of(editor)
	var row := {}
	for candidate in _rows:
		if str(candidate["item"]["slot"]) == slot:
			row = candidate
	if layer == null or row.is_empty():
		return
	if _ghost == null or not is_instance_valid(_ghost):
		_ghost = layer.ghost_of(row, GHOST_FADE)
		layer.add_child(_ghost)
		# The real piece steps out of the street's baked cell while its ghost is carried, so the
		# one that moves is the only one drawn; the place it left is the calm ring.
		_ghost_layer = layer
		_hidden_doc = editor.document
		_hidden_slot = slot
		layer.hidden[slot] = true
		layer.refresh(editor.document)
	var moved: Dictionary = (row["item"] as Dictionary).duplicate()
	moved["position"] = at
	var height := float(row["y"]) if is_nan(y) else y
	_ghost.transform = SettlementBake.transform_of(moved, height, row["normal"])
	_ghost.transparency = GHOST_REFUSED_FADE if _reason != &"" else GHOST_FADE


func _free_ghost() -> void:
	if _ghost != null and is_instance_valid(_ghost):
		_ghost.get_parent().remove_child(_ghost)
		_ghost.free()
	_ghost = null
	_unhide()


## Lets the carried piece back into its street's baked cell.
func _unhide() -> void:
	if _hidden_slot == "":
		return
	if is_instance_valid(_ghost_layer) and _ghost_layer.hidden.erase(_hidden_slot):
		if _hidden_doc != null:
			_ghost_layer.refresh(_hidden_doc)
	_hidden_slot = ""
	_hidden_doc = null
	_ghost_layer = null


func _drop_restore_ghosts() -> void:
	for ghost in _restore_ghosts:
		if is_instance_valid(ghost):
			ghost.get_parent().remove_child(ghost)
			ghost.free()
	_restore_ghosts = []
	restoring = []


## Shows (`on`) or clears the faint copies of the pieces village `id`'s Put back would restore: the
## removed pieces planned again where their rules put them. Drawn while the pointer is over the
## button, so a removal is never a mystery.
func preview_restore(editor: AuthoringEditor, id: int, on: bool) -> void:
	_drop_restore_ghosts()
	var layer := layer_of(editor)
	var held := editor.document.settlement(id) if on else null
	if layer == null or held == null or held.removed.is_empty():
		return
	restoring = layer.rows_if_restored(editor.document, held, held.removed)
	for row in restoring:
		var ghost := layer.ghost_of(row, RESTORE_FADE)
		layer.add_child(ghost)
		_restore_ghosts.append(ghost)


## Tells the next hover or press what the camera sees: a piece is under the pointer by where it is
## DRAWN (screen distance to its center against its drawn size), and not when a building stands
## between the camera and it (`blocks` is BrushTool.structure_blocks). Without a camera (the unit
## tests) a piece is found by the ground point under the pointer instead.
func set_view(camera: Camera3D, pointer: Vector2, blocks: Callable) -> void:
	_camera = camera
	_pointer = pointer
	_blocks = blocks


## The piece drawn under the pointer among `all` ({"item", "village"} rows, each with its row's
## "y"): the nearest in drawn size, skipping any a building hides.
func _pick_drawn(all: Array[Dictionary]) -> Dictionary:
	var best := {}
	var best_score := INF
	var eye := _camera.global_position
	var right := _camera.global_transform.basis.x
	for entry in all:
		var item: Dictionary = entry["item"]
		var at: Vector2 = item["position"]
		var radius := VillageFurnishings.drawn_radius(item)
		var center := Vector3(at.x, float(entry["y"]) + radius * DRAWN_CENTER, at.y)
		if _camera.is_position_behind(center):
			continue
		var screen := _camera.unproject_position(center)
		var size_px := absf(_camera.unproject_position(center + right * radius).x - screen.x)
		var reach_m := maxf(radius * VillageFurnishings.PICK_SHARE, VillageFurnishings.PICK_FLOOR_M)
		var reach_px := size_px / maxf(radius, 0.01) * reach_m + PICK_PAD_PX
		var score := screen.distance_to(_pointer) / reach_px
		if score > 1.0 or score >= best_score:
			continue
		if _blocks.is_valid() and bool(_blocks.call(eye, center)):
			continue
		best = entry
		best_score = score
	return best


## Finds the piece under map point `p` (`pad_m` meters of extra reach from the camera) among every
## village's standing pieces. Sets hover_village and hover_slot, or clears them.
func hover(editor: AuthoringEditor, p: Vector2, pad_m: float = 0.0) -> void:
	_pad_m = pad_m
	var all: Array[Dictionary] = []
	if not touchable:
		hover_village = -1
		hover_slot = ""
		return
	for settlement in editor.document.settlements:
		for row in rows_of(editor, settlement.id):
			if VillageFurnishings.is_center_piece(settlement.kit, str(row["item"]["slot"])):
				continue
			all.append({"item": row["item"], "village": settlement.id, "y": row["y"]})
	var found := _pick_drawn(all) if _camera != null else VillageFurnishings.pick(all, p, pad_m)
	hover_village = int(found.get("village", -1))
	hover_slot = str(found["item"]["slot"]) if not found.is_empty() else ""


## A press at map point `p`: picks the piece under it and starts the gesture. False over none.
func press(editor: AuthoringEditor, p: Vector2) -> bool:
	hover(editor, p, _pad_m)
	if hover_slot == "":
		return false
	village = hover_village
	slot = hover_slot
	var held := item(editor)
	if held.is_empty():
		drop()
		return false
	gesture = GESTURE_PICK
	_press_at = p
	_over_building = false
	_offset = (held["position"] as Vector2) - p
	_dest = held["position"]
	_reason = &""
	return true


## Follows the pointer to map point `p` while a gesture is held: a press dragged past a click's
## distance on a movable piece becomes a move, and the place it would go is judged each time it
## changes.
func track(
	editor: AuthoringEditor, p: Vector2, ground_y: float = NAN, over_building: bool = false
) -> void:
	var held := item(editor)
	if held.is_empty():
		reset()
		return
	var field := VillageFurnishings.is_field_piece(slot)
	if gesture == GESTURE_PICK and not field and VillagePlazas.is_move(_press_at, p):
		gesture = GESTURE_MOVE
		_plans = VillageFieldGround.footprints(editor.document)
		_rows = rows_of(editor, village)
		_home = VillagePieceHome.of(editor.document, editor.document.settlement(village), slot)
	if gesture != GESTURE_MOVE:
		return
	var at := VillagePlazas.moved_to(p, _offset)
	if at.is_equal_approx(_dest) and over_building == _over_building:
		return
	_dest = at
	_over_building = over_building
	if over_building:
		# The pointer is on a roof or wall: the ground the brush ray reaches is behind it, hidden,
		# so the place the piece would go is the building, and a building is refused.
		_reason = VillageFurnishings.BUILDING
		_carry_ghost(editor, at, ground_y)
		return
	if at.is_equal_approx(held["position"]):
		_reason = &""
		_carry_ghost(editor, at, ground_y)
		return
	_reason = VillageFurnishings.problem(
		editor.document,
		village,
		_rows,
		slot,
		str(held["prop"]),
		float(held["scale"]),
		at,
		_plans,
		_home
	)
	_carry_ghost(editor, at, ground_y)


## The release: a move pins the piece at its new place unless that place is refused. Returns the
## words of a refusal to toast, or "".
func end(editor: AuthoringEditor) -> String:
	var message := ""
	if gesture == GESTURE_MOVE:
		var held := item(editor)
		if _reason != &"":
			message = VillageFurnishings.reason_text(_reason)
		elif not held.is_empty() and not _dest.is_equal_approx(held["position"]):
			var moved := held.duplicate()
			moved["position"] = _dest
			message = _pin(editor, village, slot, SettlementPlan.pin_of(moved))
	reset()
	return message


# --- the edits (one history entry each; a returned string is a refusal's words) ---------------


## The piece an edit acts on: a key acts on the one under the pointer, else the picked one; a pane
## button (`hovered_first` false) on the picked one.
func _target(hovered_first: bool = true) -> Array:
	if hovered_first and hover_slot != "":
		return [hover_village, hover_slot]
	if slot != "":
		return [village, slot]
	return [hover_village, hover_slot]


## Takes the target piece away (Delete, the pane's Remove).
func remove(editor: AuthoringEditor, hovered_first: bool = true) -> String:
	var target := _target(hovered_first)
	if str(target[1]) == "":
		return ""
	var gone_village := int(target[0])
	var gone_slot := str(target[1])
	var gone := item(editor, gone_village, gone_slot)
	if editor.settlements.remove_furnishing(gone_village, gone_slot):
		if gone_village == village and gone_slot == slot:
			drop()
		hover_slot = ""
		hover_village = -1
		if not gone.is_empty():
			_tell_removed(editor, gone_village, gone_slot, str(gone["prop"]))
		return ""
	return VillageFurnishings.reason_text(editor.settlements.last_refusal)


## Tells the author which piece went, with a way back (a removal leaves no mark on a busy street):
## a toast "Removed barrel" with a "Put back" that puts that one piece back.
func _tell_removed(editor: AuthoringEditor, id: int, gone_slot: String, prop: String) -> void:
	last_removed = VillageFurnishings.label_of(prop).to_lower()
	var back := func() -> void:
		if is_instance_valid(editor) and is_instance_valid(editor.settlements):
			editor.settlements.restore_furnishing(id, gone_slot)
	var tag := StringName("village_removed:%d:%s" % [id, gone_slot])
	_removal_toasts[tag] = [id, gone_slot]
	UIManager.show_action_toast(
		REMOVED_TOAST % last_removed, PUT_BACK_WORDS, back, ToastContainer.ACTION_DURATION, tag
	)


## Takes down each removal toast whose piece is no longer removed (it came back by the pane's
## Put back, an undo, a redo or a peer's edit) or can no longer come back (its village is gone, or
## a re-dress forgot the removal). Called every frame by sync.
func _dismiss_returned(editor: AuthoringEditor) -> void:
	for tag: StringName in _removal_toasts.keys():
		var gone: Array = _removal_toasts[tag]
		var held := editor.document.settlement(int(gone[0]))
		if held == null or not held.removed.has(str(gone[1])):
			UIManager.dismiss_toasts(tag)
			_removal_toasts.erase(tag)


## Turns the target piece `steps` notches (a notch is 15 degrees), pinning it.
func turn(editor: AuthoringEditor, steps: int) -> String:
	var target := _target()
	var held := item(editor, int(target[0]), str(target[1]))
	if held.is_empty() or VillageFurnishings.is_field_piece(str(held["slot"])):
		return ""
	var turned := held.duplicate()
	turned["yaw"] = float(held["yaw"]) + steps * VillageFurnishings.TURN_STEP
	return _pin(editor, int(target[0]), str(held["slot"]), SettlementPlan.pin_of(turned))


## Shows the target piece as another draw (the next of ProcgenSettlement.VARIANTS), pinning it.
func reroll(editor: AuthoringEditor) -> String:
	var target := _target()
	var held := item(editor, int(target[0]), str(target[1]))
	if held.is_empty() or VillageFurnishings.is_field_piece(str(held["slot"])):
		return ""
	var drawn := held.duplicate()
	drawn["seed"] = (int(held["seed"]) + 1) % ProcgenSettlement.VARIANTS
	return _pin(editor, int(target[0]), str(held["slot"]), SettlementPlan.pin_of(drawn))


## Swaps the picked piece for the next prop that belongs in that kind of place and fits where it
## stands (the pane's Swap, the Swap beside its ring). The piece does not move, so its home is not
## asked again (a piece pinned before homes were bound may stand outside its own).
func swap(editor: AuthoringEditor) -> String:
	var held := item(editor)
	var settlement := editor.document.settlement(village)
	if held.is_empty() or settlement == null:
		return ""
	var choices := VillageFurnishings.swap_choices(settlement.kit, held)
	var rows := rows_of(editor, village)
	var plans := VillageFieldGround.footprints(editor.document)
	var fits := func(prop: String) -> bool:
		return (
			VillageFurnishings.problem(
				editor.document,
				village,
				rows,
				slot,
				prop,
				float(held["scale"]),
				held["position"],
				plans,
				VillagePieceHome.FREE_HOME
			)
			== &""
		)
	var prop := VillageFurnishings.next_choice(choices, str(held["prop"]), fits)
	if prop == "":
		return "Nothing else fits here."
	if editor.settlements.swap_furnishing(village, slot, prop):
		return ""
	return VillageFurnishings.reason_text(editor.settlements.last_refusal)


## Lets the picked pinned piece go back to where its rule puts it (the pane's Put back).
func unpin(editor: AuthoringEditor) -> void:
	if slot != "":
		editor.settlements.unpin_furnishing(village, slot)


## Puts every removed piece of village `id` back.
func restore(editor: AuthoringEditor, id: int) -> void:
	_drop_restore_ghosts()
	editor.settlements.restore_furnishings(id)


func _pin(editor: AuthoringEditor, id: int, piece: String, pin: Dictionary) -> String:
	if editor.settlements.pin_furnishing(id, piece, pin):
		return ""
	return VillageFurnishings.reason_text(editor.settlements.last_refusal)


# --- state kept in step with the document -----------------------------------------------------


## Lets go of a pick an undo or an edit took away, and refreshes what the pane shows of the picked
## piece. Called every frame by VillageBrush.
func sync(editor: AuthoringEditor) -> void:
	_dismiss_returned(editor)
	if slot == "":
		_info = {}
		return
	var held := item(editor)
	if held.is_empty():
		if gesture == &"":
			drop()
		return
	var settlement := editor.document.settlement(village)
	var choices: Array[String] = []
	if settlement != null:
		choices = VillageFurnishings.swap_choices(settlement.kit, held)
	_info = {
		"label": VillageFurnishings.label_of(str(held["prop"])),
		"pinned": bool(held["pinned"]),
		"field": VillageFurnishings.is_field_piece(slot),
		"swappable": choices.size() > 1,
	}


## What the pane shows of the furnishings of village `id` of `doc`: {"picked", "label", "pinned",
## "field", "swappable", "removed" (how many pieces the village has had taken away)}.
func pane_state(doc: MapDocument, id: int) -> Dictionary:
	var held := doc.settlement(id) if id > 0 else null
	var out := {
		"picked": slot != "" and not _info.is_empty() and village == id,
		"label": str(_info.get("label", "")),
		"pinned": bool(_info.get("pinned", false)),
		"field": bool(_info.get("field", false)),
		"swappable": bool(_info.get("swappable", false)),
		"removed": held.removed.size() if held != null else 0,
	}
	return out


## A short string that changes when the pick, the hover or the pane's view of the piece changes.
func signature() -> String:
	return "%d|%s|%s|%s|%s" % [village, slot, str(gesture), var_to_str(_info), hover_slot]
