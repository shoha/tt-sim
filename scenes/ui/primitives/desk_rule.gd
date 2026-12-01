class_name DeskRule
extends RefCounted

## The desk rule (docs/UI_TASTE.md, 2026-11-30, "coordinator ruling from the critic"; THEME_GUIDE
## "UI Primitives"): only a Desk pebble, a Primary pebble, a quiet Pebble, a picked pebble, a
## KeyChip and a SeatDisc may sit on the desk's wood. Measured on both woods (the lightest #D0A46E
## and the lit grain #C8915E, UI mix card 2 round 2): ink on lit wood tops out at 4.75:1, so a
## Ghost pebble's words fell to 3.98, its rim to 1.54, and switch and slider tracks to 1.91; those
## kinds stand on a sheet (SheetPanel) or a plate laid on the desk instead.
##
## violations() walks what a desk holds: layout containers are see-through (their children sit on
## the wood), a panel that paints its own surface (a SheetPanel, a Plate) ends the walk there, and
## every other control is judged by its kind. A desk screen asserts it is empty in its test. Pure.

## Pebble kinds allowed on the wood (a Ghost is not).
const PEBBLE_KINDS: Array[int] = [
	Pebble.Kind.QUIET, Pebble.Kind.PRIMARY, Pebble.Kind.PICKED, Pebble.Kind.DESK
]


## Whether `control` may sit directly on the desk's wood.
static func allowed(control: Control) -> bool:
	if control is Pebble:
		return (control as Pebble).kind in PEBBLE_KINDS
	return control is KeyChip or control is SeatDisc


## One line per control laid on the wood under `desk` that the rule does not allow (its path from
## the desk and its class); empty when the desk keeps the rule.
static func violations(desk: Control) -> PackedStringArray:
	var out := PackedStringArray()
	for child in desk.get_children():
		if child is Control:
			_judge(desk, child as Control, out)
	return out


## Marks every Pebble laid on the wood under `desk` (the same walk as violations()) as on the
## desk, so a disabled one keeps its paper plate (Pebble.on_desk, ruling 1 round 4). A desk screen
## calls it once its controls are laid out; returns how many it marked.
static func mark(desk: Control) -> int:
	var marked := 0
	for child in desk.get_children():
		if child is Control:
			marked += _mark(child as Control)
	return marked


static func _mark(control: Control) -> int:
	if control is Pebble:
		(control as Pebble).on_desk = true
		return 1
	if _is_surface(control) or not _is_layout(control):
		return 0
	var marked := 0
	for child in control.get_children():
		if child is Control:
			marked += _mark(child as Control)
	return marked


static func _judge(desk: Control, control: Control, out: PackedStringArray) -> void:
	if not control.visible or allowed(control):
		return
	if _is_surface(control):
		return
	if _is_layout(control):
		for child in control.get_children():
			if child is Control:
				_judge(desk, child as Control, out)
		return
	if not _is_control_kind(control):
		return
	var kind: String = control.get_class()
	if control is Pebble:
		kind = "Pebble %s" % Pebble.Kind.keys()[(control as Pebble).kind]
	out.append("%s (%s)" % [desk.get_path_to(control), kind])


## Something the player acts on (the rule's subject): words and pictures on the wood are the desk
## layout's to measure, not a control kind.
static func _is_control_kind(control: Control) -> bool:
	return (
		control is BaseButton
		or control is Range
		or control is LineEdit
		or control is TextEdit
		or control is SegmentPills
	)


## A panel with its own fill: what it holds sits on that, not on the wood.
static func _is_surface(control: Control) -> bool:
	return control is SheetPanel or control is Plate


## A container or a bare Control that only lays out its children (SegmentPills is a control of
## its own: its segments' 2 px track rims were 1.9:1 on lit wood).
static func _is_layout(control: Control) -> bool:
	if control is PanelContainer or control is SegmentPills:
		return false
	return control is Container or control.get_class() == "Control"
