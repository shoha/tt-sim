class_name AuthoringActions
extends HBoxContainer

## The map tools' actions top right, the mix's single pebbles (UI mix card 4, board item 80): Undo,
## Redo, Save and Leave, each a Pebble with its icon and its word, standing AuthoringChrome.EDGE in
## from the window's top right corner. They replace the pill that glided beside the rail and the
## card (card ui-authoring3). The pebbles lie on the map, as busy a ground as the desk's wood, so
## they take the desk's rule (Pebble.on_desk): Undo and Redo, off while they have nothing to do, are
## the flat parchment plate with the sheet's off ink (4.5:1 and more on it), not the hollow form,
## whose words and rim the map's dark trees ate (round 2's 720 capture: Redo read "Red"). Save is
## the screen's one sunflower "do" (Pebble.Kind.PRIMARY) while there is anything to save and then
## reads "Save . Unsaved", so the cue is in words, not colour alone (UI_TASTE C7); a saved map's
## Save is a quiet pebble. Leave stands a wider step apart, so a click that aims at Save does not
## leave the map. Ctrl+Z, Ctrl+Y, Ctrl+S and Esc are the controller's and the panel's, unchanged.
## The pebbles take keyboard focus and keep the same tooltips as ever.

## An action was pressed: AuthoringChrome.ACTION_UNDO, REDO, SAVE or LEAVE.
signal action_pressed(id: StringName)

## The step between two pebbles, and the extra step before Leave.
const GAP := 8
const LEAVE_GAP := 8.0

var _pebbles: Dictionary = {}
var _tween: Tween
var _revealed := false


func _init() -> void:
	name = "AuthoringActions"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	# The camera compass stands under the row, right-aligned to it (CameraCompass.SHELF_GROUP).
	add_to_group(CameraCompass.SHELF_GROUP)
	add_theme_constant_override("separation", GAP)
	for item in AuthoringChrome.ACTION_ITEMS:
		var id := StringName(item["id"])
		if id == AuthoringChrome.ACTION_LEAVE:
			var apart := Control.new()
			apart.name = "LeaveGap"
			apart.mouse_filter = Control.MOUSE_FILTER_IGNORE
			apart.custom_minimum_size = Vector2(LEAVE_GAP, 0.0)
			add_child(apart)
		var pebble := Pebble.make(String(item["word"]), String(item["icon"]))
		pebble.name = String(id)
		pebble.hint = String(item["tooltip"])
		pebble.on_desk = true
		if id == AuthoringChrome.ACTION_SAVE:
			# Save is as wide as "Save . Unsaved" from the first frame, its word centred while saved,
			# so the first edit never moves Undo and Redo (round 3: 81 px left at 720).
			pebble.reserve = (
				AuthoringChrome.SAVE_WORD + AuthoringChrome.UNSAVED_JOIN + AuthoringChrome.UNSAVED_WORD
			)
		pebble.set_meta("ui_silent", true)
		pebble.pressed.connect(func() -> void: action_pressed.emit(id))
		add_child(pebble)
		_pebbles[id] = pebble


func _exit_tree() -> void:
	# Leaving map building: the compass goes back to its own corner.
	_revealed = false
	get_tree().call_group_flags(
		SceneTree.GROUP_CALL_DEFERRED, DrawerContainer.WATCHERS, "on_drawers_moved"
	)


## Undo and Redo are live only while they have something to do; their tooltips say what.
func set_history(can_undo: bool, can_redo: bool, undo_tip: String, redo_tip: String) -> void:
	_set_live(AuthoringChrome.ACTION_UNDO, can_undo, undo_tip)
	_set_live(AuthoringChrome.ACTION_REDO, can_redo, redo_tip)


## Save while the map has unsaved changes: the sunflower pebble reading "Save . Unsaved"; a saved
## map's Save is a quiet pebble reading "Save".
func set_dirty(dirty: bool, tip: String) -> void:
	var save := _pebbles[AuthoringChrome.ACTION_SAVE] as Pebble
	save.kind = Pebble.Kind.PRIMARY if dirty else Pebble.Kind.QUIET
	save.words = (
		AuthoringChrome.SAVE_WORD
		+ (AuthoringChrome.UNSAVED_JOIN + AuthoringChrome.UNSAVED_WORD if dirty else "")
	)
	save.hint = tip


## Whether Save reads as unsaved (the sunflower pebble).
func is_dirty_shown() -> bool:
	return (_pebbles[AuthoringChrome.ACTION_SAVE] as Pebble).kind == Pebble.Kind.PRIMARY


## Stands the row with its top-right corner at `top_right` (in the parent's coordinates) and shows
## it while `revealed`, fading over `seconds` (0, or Reduce motion: a cut).
func show_at(top_right: Vector2, revealed: bool, seconds: float) -> void:
	if _tween != null and _tween.is_valid():
		_tween.kill()
	# Anchored at the parent's top right and grown leftwards, so a pebble whose words or theme
	# arrive later (Save . Unsaved) widens the row towards the board, never past the edge.
	var parent := get_parent() as Control
	var parent_width := parent.size.x if parent != null else top_right.x
	set_anchors_preset(Control.PRESET_TOP_RIGHT)
	grow_horizontal = Control.GROW_DIRECTION_BEGIN
	var least := get_combined_minimum_size()
	offset_right = top_right.x - parent_width
	offset_left = offset_right - least.x
	offset_top = top_right.y
	offset_bottom = top_right.y + least.y
	_revealed = revealed
	if is_inside_tree():
		get_tree().call_group(DrawerContainer.WATCHERS, "on_drawers_moved")
	if seconds <= 0.0 or UiMotion.reduced():
		modulate.a = 1.0
		visible = revealed
		return
	if revealed and not visible:
		visible = true
		modulate.a = 0.0
	_tween = create_tween().set_trans(UiMotion.ARRIVE_TRANS).set_ease(Tween.EASE_OUT)
	_tween.tween_property(self, "modulate:a", 1.0 if revealed else 0.0, seconds)
	if not revealed:
		_tween.tween_callback(func() -> void: visible = false)


## The row's rect in canvas units while it is shown, else an empty Rect2: the camera compass
## stands under it (CameraCompass.shelf_rect).
func compass_shelf() -> Rect2:
	if not _revealed or not is_inside_tree():
		return Rect2()
	return Rect2(global_position, size)


## The pebble of action `id` (a test or the bridge clicks it), or null.
func button(id: StringName) -> Button:
	return _pebbles.get(id) as Button


func _set_live(id: StringName, live: bool, tip: String) -> void:
	var pebble := _pebbles[id] as Pebble
	pebble.disabled = not live
	pebble.hint = tip
