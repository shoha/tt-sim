class_name IconRail
extends BoxContainer

## Single-select strip of IconButtons. Set [member vertical] for a side rail. With
## [member auto_select] the rail selects on click; a host that must decide first (a drawer that
## has to open) turns it off and calls [method select] itself.
##
## The pick is the mix's one rule for small controls: an ink pebble with a cream glyph (the
## IconButtonActive variation on the button), and for a labelled item the whole item (icon and
## word) on ink with a cream word. The rail draws that ink chip behind the item and slides it
## between items, so it is not a laid-out child. Its place is read from the selected item's
## laid-out rect, so it is recomputed after every sort of the rail's children
## ([signal Container.sort_children]), not on [signal Control.resized]: a rail resizes before it
## sorts, and a selection made before the first sort reads every item at x = 0. No stripe or
## underline: round 3 showed a pick four ways (a wash, a side stripe, an underline, a fill).

signal item_pressed(id: StringName)
signal selection_changed(id: StringName)
## pick_look changed (a host whose own chrome follows the look restyles it: the Settings header's
## rule).
signal pick_look_changed(look: int)

## How a labelled horizontal rail marks its picked item (the Settings sections; UI mix card 2
## round 4, ruling 13, the owner on board item 97: "needs a better treatment"), offered side by
## side for the owner to pick:
## - PILL (A): the ink pill round icon and word, cream on it (the small controls' pick).
## - TAB (B): the ink pill as a folder tab, its foot square and run down onto an ink rule under
##   the whole rail, so the picked section is joined to the content it shows.
## - WELL (C): a sunken well of the inset fill with its top shade and an ink edge, icon and word
##   staying ink, and an ink tick under the word.
enum PickLook { PILL, TAB, WELL }

## How every tab strip in the game marks its pick: the Settings sections (SettingsMenu.SECTION_PICK)
## and the asset browser's kinds (strip_variation on its TabContainer), so the owner's choice
## applies to both (round 4c). TAB, the ink folder tab on its rule, is the default.
const STRIP_PICK := PickLook.TAB

const ITEM_SIZE := 36.0
const ITEM_GAP := 4
## Between the labelled items of a horizontal rail (the Settings tabs): the labels are
## wider than their icons, so ITEM_GAP left about 4 px between two words.
const LABEL_GAP := 24
## The room kept under a horizontal rail's labels (where an underline stood), so the chip has
## a little air under the word.
const INDICATOR_THICKNESS := 3.0
## The extra step between two groups of items (add_gap): with ITEM_GAP either side it reads as a
## break, where one ITEM_GAP reads as a neighbour.
const GROUP_GAP := 8.0
## How far the chip of a labelled item reaches past its word each side.
const LABEL_CHIP_PAD := 8.0
## The chip's corner radius (the theme's control radius).
const CHIP_RADIUS := 10
## TAB: the rule under the rail the picked tab runs down onto.
const TAB_RULE := 2.0
## WELL: the inner top shade's depth, and the ink tick under the word (its width and height, and
## its gap above the well's foot).
const WELL_SHADE := 3
## WELL: the well's ink edge, its width and the ink's strength (about 5.7:1 on the sheet at 0.8).
const WELL_EDGE := 2
const WELL_EDGE_INK := 0.8
const TICK_SIZE := Vector2(16.0, 3.0)
const TICK_FOOT := 4.0
## TAB: the clear band kept between a focus ring's foot and the rule, so the ring never crosses it.
const TAB_RING_CLEAR := 3.0
## Discs (the map tools' rail, UI mix card 4): the room left of a disc, the step from the disc to
## its key chip, the room the chip is given (its design width), the word's gap under the disc and
## its line. The chip itself stands KeyChip.CLEAR inside its cell's top-right corner.
const DISC_SIDE := 14.0
const DISC_KEY_GAP := 6.0
const DISC_KEY_W := 24.0
const DISC_WORD_GAP := 2.0
const DISC_WORD_H := 20.0
## A resting disc's rim and its contact shadow (the mix's pebble rim, drop and alpha).
const DISC_RIM := 1.5
const DISC_SHADOW_DROP := 2.0
const DISC_SHADOW_ALPHA := 0.24

## Show each item's tooltip text as a caption under its icon.
@export var show_labels: bool = false
## Select an item when it is clicked. Off: the host calls select().
@export var auto_select: bool = true
## Draw the indicator on the end edge (right or bottom) instead of the start.
@export var indicator_at_end: bool = true
## Each item's side, a square: ITEM_SIZE, or larger for a rail whose host has the room (the
## authoring rail's 46 px items give a 43 px target at 720p).
@export var item_size: float = ITEM_SIZE
## The map tools' rail: every item a parchment pebble with the larger glyph (RailIcon), the
## picked one the ink pebble (RailIconActive).
@export var chip: bool = false
## Let the items take keyboard and gamepad focus (set before the items are added). Off for the
## drawers' rails, whose panes a key already steps; on for a sheet's section rail (Settings), so
## Tab and the arrows reach it.
@export var focusable: bool = false
## How a labelled horizontal rail marks its pick (PickLook); a vertical or unlabelled rail always
## draws the pill.
@export var pick_look: PickLook = PickLook.PILL:
	set(value):
		pick_look = value
		for id: StringName in _buttons:
			(_buttons[id] as IconButton).quiet_pick = _well()
			_paint_word(id)
		queue_redraw()
		pick_look_changed.emit(value)
## The strip is one keyboard stop (UI_TASTE I2, T-S5; set before the items are added, with
## focusable): Tab reaches the picked item alone, and the arrow keys along the strip move the pick
## and the focus. Off, every item is its own stop.
@export var one_stop: bool = false
## The map tools' rail in the mix (a vertical rail; set before the items are added): each item a
## disc (the sheet's paper on a rim) with its word under it, the picked one an ink disc with a
## cream glyph and its word in ink, and its key a KeyChip placed inside the item's cell by
## KeyChip.place_inside, so it stands clear of the rail's edge (the owner's note on board item 80:
## the mock's chips sat tangent to the rail). The rail draws the discs; the buttons are bare glyphs.
@export var discs: bool = false

var selected: StringName = &""

var _buttons: Dictionary = {}
var _items: Dictionary = {}
## Items tinted by set_item_active(), kept through selection changes (id -> true).
var _held_active: Dictionary = {}
var _indicator_tween: Tween
## Where the running slide ends, so a re-sort mid-slide can tell a moved item.
var _indicator_goal: float = -1.0
var _indicator_pos: float = -1.0:
	set(value):
		_indicator_pos = value
		queue_redraw()


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var gap := LABEL_GAP if show_labels and not vertical else ITEM_GAP
	add_theme_constant_override("separation", gap)
	sort_children.connect(_on_children_sorted)


## The TabContainer variation that draws `look` on a native tab strip (the asset browser's
## kinds): "" for the pill (the theme's own), TabContainerFolder or TabContainerWell.
static func strip_variation(look: PickLook) -> StringName:
	match look:
		PickLook.TAB:
			return &"TabContainerFolder"
		PickLook.WELL:
			return &"TabContainerWell"
	return &""


func add_item(id: StringName, icon_name: String, tooltip: String = "") -> IconButton:
	var button := IconButton.new()
	button.name = String(id)
	button.icon_name = icon_name
	button.tooltip_text = tooltip
	button.custom_minimum_size = Vector2(item_size, item_size)
	button.rail_glyph = chip or discs
	button.pebble = chip and not discs
	button.heavy_glyph = not chip and not discs
	# A labelled item is one tab (icon and word on one chip): its focus ring goes outside the
	# whole item, drawn here, not round the glyph inside the chip (UI mix card 2 round 3).
	button.tab_item = show_labels and not chip and not discs
	button.quiet_pick = _well()
	button.focus_mode = Control.FOCUS_ALL if focusable else Control.FOCUS_NONE
	if focusable and one_stop:
		button.gui_input.connect(_on_item_input.bind(id))
	if button.tab_item:
		button.focus_entered.connect(queue_redraw)
		button.focus_exited.connect(queue_redraw)
	button.set_meta("ui_silent", true)
	button.pressed.connect(_on_item_pressed.bind(id))
	var item: Control = button
	if discs:
		item = _disc_cell(id, button, tooltip)
	elif show_labels:
		var column := VBoxContainer.new()
		column.name = String(id) + "Item"
		column.mouse_filter = Control.MOUSE_FILTER_IGNORE
		column.alignment = BoxContainer.ALIGNMENT_CENTER
		column.add_theme_constant_override("separation", 0)
		column.add_child(button)
		var label := Label.new()
		label.name = "Word"
		label.text = tooltip
		label.theme_type_variation = &"RailLabel"
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		column.add_child(label)
		if not vertical and indicator_at_end:
			# Room for the underline under the label, so it clears the descenders.
			var underline_room := Control.new()
			underline_room.name = "UnderlineRoom"
			underline_room.mouse_filter = Control.MOUSE_FILTER_IGNORE
			underline_room.custom_minimum_size = Vector2(0, INDICATOR_THICKNESS + 4.0)
			column.add_child(underline_room)
		item = column
	add_child(item)
	_buttons[id] = button
	_items[id] = item
	_sync_stops()
	return button


## The width of a disc rail's cell for discs `item_size` across: the room left of the disc, the
## disc, the step to the key chip, the chip's room and its clearance. Pure.
static func disc_cell_width(disc_size: float) -> float:
	return DISC_SIDE + disc_size + DISC_KEY_GAP + DISC_KEY_W + KeyChip.CLEAR


## A disc item's cell: the bare glyph button at the disc's place and its word centred under it. The
## cell is a plain Control (not a container), so the key chip placed in it keeps its place.
func _disc_cell(id: StringName, button: IconButton, word: String) -> Control:
	var cell := Control.new()
	cell.name = String(id) + "Item"
	cell.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cell.custom_minimum_size = Vector2(
		disc_cell_width(item_size), item_size + DISC_WORD_GAP + DISC_WORD_H
	)
	cell.size = cell.custom_minimum_size
	# The rail draws the disc (rest or ink); the button keeps its glyph colours and focus ring.
	for state: StringName in [&"normal", &"hover", &"pressed", &"hover_pressed", &"disabled"]:
		button.add_theme_stylebox_override(state, StyleBoxEmpty.new())
	button.position = Vector2(DISC_SIDE, 0.0)
	button.size = Vector2(item_size, item_size)
	button.pivot_offset = button.size * 0.5
	cell.add_child(button)
	var label := Label.new()
	label.name = "Word"
	label.text = word
	label.theme_type_variation = &"RailLabel"
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# A word that grows later (the picked word's weight) grows both ways, so it stays centred.
	label.grow_horizontal = Control.GROW_DIRECTION_BOTH
	label.minimum_size_changed.connect(_place_word.bind(label))
	cell.add_child(label)
	_place_word(label)
	return cell


## Centres a disc's word under its disc, a disc and its side room wide (wider for a long word).
## Only in the tree: outside it a Control keeps the minimum size it first measured
## (update_minimum_size does nothing there), and the size is clamped to that, so a word set after
## its long tooltip while the drawer filled the rail kept the tooltip's width and stood right of
## its disc, "Fire" under the card (round 2's captures). The rail places every word again on each
## sort (_on_children_sorted), the first one after it enters the tree included.
func _place_word(label: Label) -> void:
	if not label.is_inside_tree():
		return
	label.update_minimum_size()
	var least := label.get_combined_minimum_size()
	label.size = Vector2(maxf(item_size + DISC_SIDE * 2.0, least.x), maxf(DISC_WORD_H, least.y))
	label.position = Vector2(
		DISC_SIDE + item_size * 0.5 - label.size.x * 0.5, item_size + DISC_WORD_GAP
	)


## Every disc's word placed under its disc again (_place_word).
func _place_words() -> void:
	for item: Control in _items.values():
		var word := item.get_node_or_null(^"Word") as Label
		if word != null:
			_place_word(word)


## A blank step between two groups of items, `height` px (a vertical rail) or wide (a horizontal
## one), on top of the usual gap. Proximity says which items belong together (S2).
func add_gap(step: float = GROUP_GAP) -> Control:
	var gap := Control.new()
	gap.name = "Gap%d" % get_child_count()
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	gap.custom_minimum_size = Vector2(0, step) if vertical else Vector2(step, 0)
	add_child(gap)
	return gap


## A gap that also draws the theme's rule across it (a VSeparator in a horizontal rail, an
## HSeparator in a vertical one), `step` px wide or tall: it sets one group of items apart as a
## line, where a blank gap is only proximity.
func add_divider(step: float = GROUP_GAP) -> Control:
	var rule: Control = HSeparator.new() if vertical else VSeparator.new()
	rule.name = "Divider%d" % get_child_count()
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rule.custom_minimum_size = Vector2(0, step) if vertical else Vector2(step, 0)
	add_child(rule)
	return rule


## The key of an item in its top-left corner ("B"): empty text takes it away. The tooltip says the
## same with the tool's name; the corner makes the key learnable without hovering.
func set_item_key(id: StringName, text: String) -> void:
	var button: Button = _buttons.get(id)
	if button == null:
		return
	if discs:
		_set_disc_key(_items[id] as Control, text)
		return
	var label := button.get_node_or_null("ItemKey") as Label
	if label == null:
		if text.is_empty():
			return
		label = Label.new()
		label.name = "ItemKey"
		label.theme_type_variation = &"RailKeyActive" if button.get("active") else &"RailKey"
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		label.set_anchors_preset(Control.PRESET_TOP_LEFT)
		label.offset_left = 5.0
		label.offset_top = 1.0
		button.add_child(label)
	label.text = text
	label.visible = not text.is_empty()


## A disc item's key: a KeyChip (named ItemKey) in the cell's top-right corner, placed inside it
## with KeyChip.CLEAR to spare by KeyChip.place_inside, beside the disc, clear of the rail's edge.
func _set_disc_key(cell: Control, text: String) -> void:
	var chip := cell.get_node_or_null(^"ItemKey") as KeyChip
	if chip == null:
		if text.is_empty():
			return
		chip = KeyChip.make(text)
		chip.name = "ItemKey"
		cell.add_child(chip)
		# Placed once the chip has its theme (a rail is filled before it enters the tree), and again
		# when its size follows a theme change.
		var place := func() -> void: chip.place_inside(cell, CORNER_TOP_RIGHT)
		if chip.is_node_ready():
			place.call()
		else:
			chip.ready.connect(place, CONNECT_ONE_SHOT)
		chip.minimum_size_changed.connect(
			func() -> void:
				if chip.is_node_ready():
					place.call()
		)
	chip.text = text
	chip.visible = not text.is_empty()


## The word under a labelled item, when it is not its tooltip (a disc's "Paint" under a tooltip
## that also says the key and what the tool does).
func set_item_word(id: StringName, text: String) -> void:
	if _items.has(id):
		var word := (_items[id] as Control).get_node_or_null(^"Word") as Label
		if word != null:
			word.text = text
			_place_word(word)


## The key chip of a disc item (a test measures its clearance), or null.
func item_key_chip(id: StringName) -> KeyChip:
	if not _items.has(id):
		return null
	return (_items[id] as Control).get_node_or_null(^"ItemKey") as KeyChip


func has_item(id: StringName) -> bool:
	return _buttons.has(id)


func select(id: StringName) -> void:
	if id == selected:
		return
	if not id.is_empty() and not _buttons.has(id):
		push_warning("IconRail: unknown item %s" % id)
		return
	# The pick moves first: the word left behind is painted against the new pick, else it keeps the
	# picked cream and vanishes on the parchment (ui-mix-settings r2).
	var was := selected
	selected = id
	if _buttons.has(was):
		_buttons[was].active = _held_active.has(was)
		_paint_word(was)
	if _buttons.has(id):
		_buttons[id].active = true
		_paint_word(id)
	_sync_stops()
	_animate_indicator()
	selection_changed.emit(id)


## A labelled item's word: cream on the ink chip while the item is picked or held on (ink in the
## WELL look), else the rail's caption.
func _paint_word(id: StringName) -> void:
	var word := (_items[id] as Control).get_node_or_null(^"Word") as Label
	if word != null:
		var on := id == selected or _held_active.has(id)
		# The well and a disc's word stay ink (the pick is the well or the disc, not the word's box).
		var picked := &"RailLabelPicked" if _well() or discs else &"RailLabelActive"
		word.theme_type_variation = picked if on else &"RailLabel"


## Whether the pick is the sunken well (a labelled horizontal rail in PickLook.WELL).
func _well() -> bool:
	return pick_look == PickLook.WELL and show_labels and not vertical and not chip


## Whether the pick is the folder tab (a labelled horizontal rail in PickLook.TAB).
func _tab() -> bool:
	return pick_look == PickLook.TAB and show_labels and not vertical and not chip


func deselect() -> void:
	select(&"")


func set_badge(id: StringName, on: bool) -> void:
	if _buttons.has(id):
		_buttons[id].badge = on


func set_enabled(id: StringName, on: bool) -> void:
	if _buttons.has(id):
		_buttons[id].disabled = not on


## Tint an item as active without selecting it (footer toggles, the Events item while a brush
## is out). The tint holds through select() and deselect(): a drawer that closes deselects its
## rail, which cleared it before (the 2a critic: a tinted Events item showed nothing).
func set_item_active(id: StringName, on: bool) -> void:
	if on:
		_held_active[id] = true
	else:
		_held_active.erase(id)
	queue_redraw()
	if _buttons.has(id):
		_buttons[id].active = on or id == selected
		_paint_word(id)


## A word under an item's icon ("Unsaved" on Save): empty text takes it away. The word is
## the cue, so it does not rest on colour alone (UI_TASTE C7).
func set_item_caption(id: StringName, text: String) -> void:
	var button: Button = _buttons.get(id)
	if button == null:
		return
	var label := button.get_node_or_null("ItemCaption") as Label
	if label == null:
		if text.is_empty():
			return
		label = Label.new()
		label.name = "ItemCaption"
		label.theme_type_variation = &"RailNote"
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		label.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
		label.offset_top = -18.0
		# A pixel of room each side, so the word does not touch the rail's edge.
		label.offset_left = 1.0
		label.offset_right = -1.0
		label.offset_bottom = 0.0
		button.add_child(label)
	label.text = text
	label.visible = not text.is_empty()


## Update an item's tooltip in place (e.g. a footer toggle whose meaning
## flips with its state).
func set_item_tooltip(id: StringName, text: String) -> void:
	if _buttons.has(id):
		_buttons[id].tooltip_text = text


func set_item_visible(id: StringName, item_visible: bool) -> void:
	if _items.has(id):
		_items[id].visible = item_visible


func is_item_visible(id: StringName) -> bool:
	return _items.has(id) and _items[id].visible


## Gives the item's button keyboard focus (when the rail is focusable and the item shows), without
## its ring when [param hide_ring] (a sheet opened with the pointer).
func grab_item_focus(id: StringName, hide_ring: bool = false) -> void:
	if focusable and _buttons.has(id) and is_item_visible(id):
		(_buttons[id] as Control).grab_focus(hide_ring)


## Under one_stop only the picked item is a Tab stop; the rest take focus from a click alone.
func _sync_stops() -> void:
	if not focusable:
		return
	for id: StringName in _buttons:
		var stop := not one_stop or id == selected or selected.is_empty()
		(_buttons[id] as Control).focus_mode = Control.FOCUS_ALL if stop else Control.FOCUS_CLICK


## Under one_stop the arrow keys along the strip move the pick and the focus to the next shown item,
## wrapping at the ends (a tab list's keys, UI_TASTE I2).
func _on_item_input(event: InputEvent, id: StringName) -> void:
	var back := &"ui_up" if vertical else &"ui_left"
	var ahead := &"ui_down" if vertical else &"ui_right"
	var step := 0
	if event.is_action_pressed(back, true):
		step = -1
	elif event.is_action_pressed(ahead, true):
		step = 1
	if step == 0:
		return
	var shown: Array[StringName] = []
	for other: StringName in _buttons:
		if is_item_visible(other):
			shown.append(other)
	var at := shown.find(id)
	if at < 0:
		return
	var next := shown[posmod(at + step, shown.size())]
	(_buttons[id] as Control).accept_event()
	if auto_select:
		_on_item_pressed(next)
	grab_item_focus(next)


func _on_item_pressed(id: StringName) -> void:
	if auto_select and id != selected:
		select(id)
		AudioManager.play(&"tick")
	item_pressed.emit(id)


## The items have their final rects now. Snap the indicator onto the selected
## item, or retarget a slide that is still running so it lands there.
func _on_children_sorted() -> void:
	if discs:
		_place_words()
	if not _buttons.has(selected):
		return
	var target := _indicator_target()
	if _indicator_tween and _indicator_tween.is_valid() and _indicator_tween.is_running():
		if not is_equal_approx(target, _indicator_goal):
			_slide_indicator_to(target)
		return
	_indicator_pos = target


func _indicator_target() -> float:
	# The chip's centre (a disc's is above its cell's, which holds the word too).
	var centre := _chip_of(_items[selected] as Control).get_center()
	return centre.y if vertical else centre.x


func _animate_indicator() -> void:
	if _indicator_tween and _indicator_tween.is_valid():
		_indicator_tween.kill()
	if not _buttons.has(selected):
		_indicator_pos = -1.0
		return
	var target := _indicator_target()
	if _indicator_pos < 0.0:
		_indicator_pos = target
		return
	_slide_indicator_to(target)


func _slide_indicator_to(target: float) -> void:
	if _indicator_tween and _indicator_tween.is_valid():
		_indicator_tween.kill()
	_indicator_goal = target
	_indicator_tween = create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_indicator_tween.tween_property(self, "_indicator_pos", target, Constants.ANIM_PANE_SWAP)


## The ink chip behind the selected item in the rail's own coordinates, where it is drawn now
## (mid-slide too); empty with nothing selected. It is the item's own rect, so a host that keeps
## its items inside its frame keeps the chip there too.
func chip_rect() -> Rect2:
	if _indicator_pos < 0.0 or not _items.has(selected):
		return Rect2()
	var rect := _chip_of(_items[selected] as Control)
	if vertical:
		rect.position.y = _indicator_pos - rect.size.y / 2.0
	else:
		rect.position.x = _indicator_pos - rect.size.x / 2.0
	return rect


## The chip round `item`: its rect, a labelled item's reaching LABEL_CHIP_PAD past its word.
func _chip_of(item: Control) -> Rect2:
	if discs:
		return Rect2(item.position + Vector2(DISC_SIDE, 0.0), Vector2(item_size, item_size))
	var rect := item.get_rect()
	if show_labels and not vertical:
		var pad := _label_pad()
		rect = rect.grow_individual(pad, 0.0, pad, 0.0)
	return rect


## How far a labelled item's chip reaches past its word: LABEL_CHIP_PAD, or for the pill and the
## well in a rail inset in its parent (the Settings sheet's SectionRailMargin) that inset, so the
## first section's fill starts on the title's edge as the browser's tab does while the word stays
## on the content column (round 4c). The folder tab keeps LABEL_CHIP_PAD: it stands that far in
## from the end of its rule.
func _label_pad() -> float:
	if _tab() or get_parent_control() == null:
		return LABEL_CHIP_PAD
	return maxf(LABEL_CHIP_PAD, position.x)


## TAB: the rule's ends in the rail's own x. It runs the whole width of the parent the rail stands
## in (the sheet's column, where its header and footer rules end; round 4c), never less than the
## rail and its chips' reach.
func _rule_span() -> Vector2:
	var from := -LABEL_CHIP_PAD
	var to := size.x + LABEL_CHIP_PAD
	var parent := get_parent_control()
	if parent != null:
		from = minf(from, -position.x)
		to = maxf(to, parent.size.x - position.x)
	return Vector2(from, to)


func _draw() -> void:
	var state := ThemeColors.of(self, ThemeColors.STATE)
	if discs:
		_draw_rest_discs()
	for id: StringName in _held_active:
		if id != selected and _items.has(id) and (_items[id] as Control).visible:
			_draw_chip(_chip_of(_items[id] as Control), state)
	if _tab():
		var span := _rule_span()
		draw_rect(Rect2(span.x, size.y - TAB_RULE, span.y - span.x, TAB_RULE), state)
	var behind := chip_rect()
	if behind.has_area():
		if _tab():
			_draw_tab(behind, state)
		elif _well():
			_draw_well(behind)
		else:
			_draw_chip(behind, state)
	var tab := focused_tab_rect()
	if tab.has_area():
		var ring := get_theme_stylebox(&"focus", &"IconButton")
		if _tab() and _focused_id() == selected and ring is FocusRingStyle:
			# The picked tab stands on the rule: its ring runs outside the tab's top and sides
			# down to the rule, which is its bottom edge, so no edge crosses the ink tab (a
			# closed ring's foot drew its cream gap across the tab; round 4c, crop_focus_720).
			ring = _open_foot(ring as FocusRingStyle)
			tab.end.y = size.y - TAB_RULE
		elif _tab():
			# The ring's foot stops TAB_RING_CLEAR above the rule, so it never crosses or doubles it.
			var reach: float = ring.get(&"expand_margin_bottom") if ring else 0.0
			var foot := size.y - TAB_RULE - TAB_RING_CLEAR - reach
			tab.end.y = minf(tab.end.y, foot)
		draw_style_box(ring, tab)


## The rect of the labelled item whose glyph has visible keyboard focus, in the rail's own
## coordinates (its chip's rect, where the focus ring is drawn outside), or an empty rect.
func focused_tab_rect() -> Rect2:
	var id := _focused_id()
	return _chip_of(_items[id] as Control) if id != &"" else Rect2()


## The id of the labelled item whose glyph has visible keyboard focus, or an empty name.
func _focused_id() -> StringName:
	for id: StringName in _buttons:
		var button := _buttons[id] as IconButton
		if button.tab_item and button.has_focus(true) and (_items[id] as Control).visible:
			return id
	return &""


## A copy of the focus ring with no bottom edge, square at the foot, reaching no lower than its
## rect: the folder tab's rule draws that edge.
static func _open_foot(ring: FocusRingStyle) -> FocusRingStyle:
	var open := ring.duplicate() as FocusRingStyle
	open.open_bottom = true
	open.expand_margin_bottom = 0.0
	return open


## Discs: every shown item that is not picked or held on, a disc of the sheet's paper (PANE) on
## the rail's parchment, with a thin rim and a small contact shadow.
func _draw_rest_discs() -> void:
	var paper := ThemeColors.of(self, ThemeColors.PANE)
	var rim := ThemeColors.of(self, ThemeColors.EDGE)
	var shadow := ThemeColors.of(self, ThemeColors.SHADOW)
	shadow.a = DISC_SHADOW_ALPHA
	var radius := item_size * 0.5
	for id: StringName in _items:
		var item := _items[id] as Control
		if not item.visible or id == selected or _held_active.has(id):
			continue
		var centre := _chip_of(item).get_center()
		draw_circle(centre + Vector2(0.0, DISC_SHADOW_DROP), radius, shadow, true, -1.0, true)
		draw_circle(centre, radius, paper, true, -1.0, true)
		draw_arc(centre, radius - DISC_RIM * 0.5, 0.0, TAU, 64, rim, DISC_RIM, true)


func _draw_chip(rect: Rect2, state: Color) -> void:
	if discs:
		draw_circle(rect.get_center(), minf(rect.size.x, rect.size.y) * 0.5, state, true, -1.0, true)
		return
	var style := StyleBoxFlat.new()
	style.bg_color = state
	style.anti_aliasing_size = 0.7
	style.set_corner_radius_all(CHIP_RADIUS)
	draw_style_box(style, rect)


## TAB: the chip with its top corners round and its foot square, run down to the rule.
func _draw_tab(rect: Rect2, state: Color) -> void:
	var style := StyleBoxFlat.new()
	style.bg_color = state
	style.anti_aliasing_size = 0.7
	style.corner_radius_top_left = CHIP_RADIUS
	style.corner_radius_top_right = CHIP_RADIUS
	draw_style_box(style, Rect2(rect.position, Vector2(rect.size.x, size.y - rect.position.y)))


## WELL: the inset fill, its inner top shade, and the ink tick under the word.
func _draw_well(rect: Rect2) -> void:
	var well := StyleBoxFlat.new()
	well.bg_color = ThemeColors.of(self, ThemeColors.SURFACE_INSET)
	well.anti_aliasing_size = 0.7
	well.set_corner_radius_all(CHIP_RADIUS)
	draw_style_box(well, rect)
	var shade := StyleBoxFlat.new()
	shade.draw_center = false
	shade.border_color = ThemeColors.of(self, ThemeColors.SHADOW)
	shade.border_width_top = WELL_SHADE
	shade.border_blend = true
	shade.anti_aliasing_size = 0.7
	shade.set_corner_radius_all(CHIP_RADIUS)
	draw_style_box(shade, rect)
	# The well's edge in ink: the pick's cue at rest, without the focus ring (the fill alone is
	# 1.15:1 on the sheet; ui-mix-settings-polish P2-3).
	var edge := StyleBoxFlat.new()
	edge.draw_center = false
	var ink := ThemeColors.of(self, ThemeColors.TEXT)
	ink.a *= WELL_EDGE_INK
	edge.border_color = ink
	edge.set_border_width_all(WELL_EDGE)
	edge.anti_aliasing_size = 0.7
	edge.set_corner_radius_all(CHIP_RADIUS)
	draw_style_box(edge, rect)
	var tick := StyleBoxFlat.new()
	tick.bg_color = ThemeColors.of(self, ThemeColors.TEXT)
	tick.set_corner_radius_all(int(TICK_SIZE.y))
	var at := Vector2(rect.get_center().x - TICK_SIZE.x * 0.5, rect.end.y - TICK_FOOT - TICK_SIZE.y)
	draw_style_box(tick, Rect2(at, TICK_SIZE))
