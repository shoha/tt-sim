extends AnimatedCanvasLayerPanel

## Full-screen overlay showing all keyboard shortcuts.
## Triggered by F1. Uses InputProfile.label() for device-aware key labels.
## Built programmatically from a data array for easy maintenance. Each map tool's rows (its
## name with its shortcut, what it is for, its own gestures) come from its ToolDescriptor
## through ToolRegistry: authoring tools between the shared Map building rows, play tools
## after the Tools rows.

## The list scrolls up and down only: each row's description wraps inside the dialog's width, so
## no row is cut at the right edge and there is no sideways scroll (UI_TASTE G9, T6). The dialog
## is 720 px wide, which fits the 1280x720 canvas and keeps most rows to one line.
## A row of a tool the open map shows greyed (ToolRegistry.OFF_ROW) draws its key off: a hollow
## chip (KeyChipOff) and a soft word (BodyOff), as the rail draws the tool itself.

## Key caps line up in a column wide enough for the longest shortcut label.
const CHIP_MIN_WIDTH := 140
## The list's least size: the dialog's width (less its padding) and a height that fits 720p.
const LIST_MIN_SIZE := Vector2(700, 400)
## ToolRegistry.OFF_ROW, the third element of a greyed tool's row.
const OFF_ROW := &"off"

var header: MenuHeader
## The scrolling list (vertical only).
var scroll: ScrollContainer


func _unhandled_input(event: InputEvent) -> void:
	var is_f1: bool = (
		event.is_action_pressed("help_toggle")
		or (
			event is InputEventKey
			and (event as InputEventKey).pressed
			and not (event as InputEventKey).echo
			and (event as InputEventKey).keycode == KEY_F1
		)
	)
	if event.is_action_pressed("ui_cancel") or is_f1:
		UIManager.close_help()
		get_viewport().set_input_as_handled()


func _on_panel_ready() -> void:
	var panel: PanelContainer = get_node("CenterContainer/PanelContainer")
	scroll = ScrollContainer.new()
	scroll.custom_minimum_size = LIST_MIN_SIZE
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	panel.add_child(scroll)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 24)
	margin.add_theme_constant_override("margin_right", 24)
	margin.add_theme_constant_override("margin_top", 20)
	margin.add_theme_constant_override("margin_bottom", 20)
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 4)
	vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	margin.add_child(vbox)

	header = MenuHeader.new()
	header.name = "Header"
	vbox.add_child(header)
	header.setup("Keyboard shortcuts", "", true)
	header.close_requested.connect(_on_close_requested)

	var sections := _get_shortcut_data()
	for section in sections:
		_add_section(vbox, section.header, section.entries)

	UiActions.spacer(8, vbox)

	var close_label := Label.new()
	close_label.text = "Press F1 or Escape to close"
	close_label.theme_type_variation = &"Caption"
	close_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox.add_child(close_label)

	# Register as overlay (cast to Control for type compatibility)
	UIManager.register_overlay($ColorRect as Control)


func _on_close_requested() -> void:
	UIManager.close_help()


func _exit_tree() -> void:
	var backdrop := get_node_or_null("ColorRect") as Control
	if backdrop != null:
		UIManager.unregister_overlay(backdrop)
	super._exit_tree()


func _on_before_animate_out() -> void:
	UIManager.unregister_overlay($ColorRect as Control)


func _on_after_animate_out() -> void:
	UIManager.on_help_overlay_closed()
	queue_free()


func _get_shortcut_data() -> Array:
	var tools: Array = [
		[InputProfile.label(&"measure"), "Toggle measure tool"],
		[InputProfile.label(&"grid"), "Toggle grid overlay"],
		[InputProfile.label(&"cycle_mode"), "Cycle measure mode"],
		[InputProfile.label(&"snap_token"), "Snap a measure point to a token"],
		["Right-click / Esc", "Undo the last point; with none left, stop measuring"],
	]
	# The GM's live brushes are map-building tools, whose rows are under Map building; a tool
	# that exists only in play lists its own rows here.
	# The play events and the tool registry are loaded here, when the overlay is built, so the
	# title does not compile them (perf audit boot2).
	var play_events: Variant = load("res://scenes/states/playing/events/play_events.gd")
	var tool_registry: Variant = load("res://scenes/states/authoring/tool_registry.gd")
	var tool_descriptor: Variant = load("res://scenes/states/authoring/tools/tool_descriptor.gd")
	tools.append([play_events.HELP_KEYS, play_events.HELP_TEXT])
	for tool in tool_registry.tools(tool_descriptor.PLAY):
		if not tool.exists_in(tool_descriptor.AUTHORING):
			tools.append_array(tool.help_rows())
	var building: Array = [
		[
			"New map",
			"Pick a size, a biome and a landform; the seed draws the water and the way across",
		],
		["Left-drag", "Paint, thin, place, sculpt or lay a surface (hold still to build)"],
		[
			"Ctrl + left-drag",
			"Clear, lower (Raise), cut a tier down (Tier), erase paint or water",
		],
	]
	# While a map is open in authoring, its tools as that map offers them (MapOffer).
	var host: Node = null
	if is_inside_tree():
		host = get_tree().get_first_node_in_group(&"authoring_controller")
	var offer: Variant = host.get("offer") if host != null else null
	building.append_array(tool_registry.help_rows(tool_descriptor.AUTHORING, offer))
	(
		building
		. append_array(
			[
				[
					"Shift + scroll / [ ]",
					"Brush size (Place: resize the prop under the cursor; Bridge: its width)",
				],
				[
					InputProfile.label(&"brush_shape"),
					"The brush's other shape: Water's river or pond, Fire's area or line",
				],
				["Right-click / Esc", "Cancel the stroke in progress"],
				["Right-click", "Remove a prop, or put the brush down"],
				["Delete", "Remove the prop under the cursor"],
				["Ctrl+Z / Ctrl+Y", "Undo / redo a stroke"],
				["Ctrl+S", "Save the map"],
			]
		)
	)
	return [
		{
			"header": "Navigation",
			"entries":
			[
				[InputProfile.label(&"wasd"), "Pan camera"],
				[InputProfile.label(&"zoom"), "Zoom"],
				["Q / E", "Turn the view a quarter (also in the compass card, top right)"],
				["[ / ]", "Turn the view too, while no brush is out (a brush's size otherwise)"],
				["Alt + Q / E", "Turn the view while a brush is out (Q / E turn the brush)"],
				[
					"Alt + left-drag",
					"Tilt and orbit the view (up and down tilts, sideways turns freely)"
				],
				["O", "Top-down view; press again to go back (also the gauge in the compass card)"],
				[
					"Shift + V",
					"Perspective tabletop view; press again for orthographic (also in the compass card)"
				],
				["V", "Step down to street view and back (play only)"],
				[
					InputProfile.label(&"reset_camera"),
					"Reset camera (position, zoom, turn and tilt)"
				],
			],
		},
		{
			"header": "Tokens",
			"entries":
			[
				["Left-drag", "Move token"],
				["Double-click", "Center the camera on a token"],
				["Right-click", "Actions (rename, duplicate, remove)"],
				[InputProfile.label(&"rotate"), "Rotate token"],
				[InputProfile.label(&"scale"), "Scale token"],
				[InputProfile.label(&"reset_transform"), "Reset rotation & scale"],
				["Shift while dragging", "Free move (bypass grid snap)"],
			],
		},
		{"header": "Tools", "entries": tools},
		{"header": "Map building", "entries": building},
		{
			"header": "General",
			"entries":
			[
				[InputProfile.label(&"pause"), "Pause / close menu"],
				["Ctrl+Z / Ctrl+Y", "Undo / redo last action"],
				["F1", "Toggle this help"],
			],
		},
	]


func _add_section(parent: VBoxContainer, header_text: String, entries: Array) -> void:
	UiActions.spacer(6, parent)

	var section_header := Label.new()
	section_header.text = header_text
	section_header.theme_type_variation = &"SectionHeader"
	parent.add_child(section_header)

	for entry in entries:
		var off: bool = entry.size() > 2 and entry[2] == OFF_ROW
		var row := _create_shortcut_row(entry[0], entry[1], off)
		parent.add_child(row)


func _create_shortcut_row(key_text: String, action_text: String, off: bool) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 12)

	var chip := PanelContainer.new()
	chip.theme_type_variation = &"KeyChipOff" if off else &"KeyChip"
	chip.custom_minimum_size = Vector2(CHIP_MIN_WIDTH, 0)
	chip.size_flags_vertical = Control.SIZE_SHRINK_BEGIN

	var key_label := Label.new()
	key_label.text = key_text
	key_label.theme_type_variation = &"BodyOff" if off else &"Body"
	chip.add_child(key_label)
	row.add_child(chip)

	var action_label := Label.new()
	action_label.text = action_text
	action_label.theme_type_variation = &"Body"
	action_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	action_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(action_label)

	return row
