class_name PropertyRow
extends VBoxContainer

## One editable property: label | [check] [colour] | slider | value chip. The
## chip is an inline LineEdit (commit on Enter or focus loss) instead of a
## SpinBox, which recovers about 40 px per row. [member overridden] tints the
## label accent and enables right-click reset. [member ticks] draws small
## muted icons or words under the slider at given values (time of day markers).
##
## [member stacked] puts the label on a line of its own with the value at that line's end
## (the chip, or with [member show_readout] a plain readout shown at all times) and the
## slider the row's full width under it: a drawer is too narrow for a label beside its
## slider (2026-10-10 once-over: the Sun pane's time of day had about 200 px of slider and
## its markers clumped). The Visuals drawer's slider rows are stacked. A stacked row's check
## ([member show_check], the toggle variant: Fog, Glow) and colour swatch end the label's line
## too, so its slider starts on the same edge as its neighbours', and the row keeps
## STACKED_ROW_GAP under itself so rows read apart. The check there is CheckInline, no taller
## than the label, so a toggle row has a plain row's pitch; while it is off the slider takes no
## input and is drawn off (SliderOff), so a switched-off effect never shows a live value.

signal value_changed(value: float)
signal color_changed(color: Color)
signal toggled(on: bool)
signal reset_requested

const CHIP_WIDTH := 56.0
const CHIP_WIDTH_FORMATTED := 100.0
const TICK_SIZE := 14.0
const TICKS_HEIGHT := 16.0
const OVERRIDE_TOOLTIP := "Overridden. Right-click to reset to the preset value."
## The label column of a row on a sheet (Settings), so every tab's controls line up on one
## edge. A drawer row keeps the narrower label_min_width.
const SHEET_LABEL_WIDTH := 184.0
## The least gap between two words under the slider (tick labels and end hints).
const TICK_LABEL_GAP := 8.0
## What a stacked row adds under itself: one spacing step (UI_TASTE S1) more between rows
## than between a row's own lines, which sit flush (2026-10-10 round 2: at a 24 px pitch a
## hint line sat as close to the next label as to its own slider).
const STACKED_ROW_GAP := 8.0
## A colour swatch's width, and the rim of the button left round its colour.
const SWATCH_WIDTH := 28.0
const SWATCH_RIM := 3.0
## The fill's corner radius: the button's (the themes' RADIUS_CONTROL, 10) less the rim, so the
## colour's corners nest inside the button's.
const SWATCH_FILL_RADIUS := 7

@export var label: String = "":
	set(value):
		label = value
		if _label:
			_label.text = value
@export var show_slider: bool = true
@export var show_color: bool = false
@export var show_check: bool = false
## The check's own words ("On"), so it says what it turns (W7); "" for a bare check.
@export var check_text: String = "":
	set(value):
		check_text = value
		if _check:
			_check.text = value
@export var min_value: float = 0.0:
	set(value):
		min_value = value
		_sync_range()
@export var max_value: float = 1.0:
	set(value):
		max_value = value
		_sync_range()
@export var step: float = 0.01:
	set(value):
		step = value
		_sync_range()
@export var value: float = 0.0:
	set(new_value):
		value = new_value
		_sync_range()
@export var exp_edit: bool = false:
	set(value):
		exp_edit = value
		_sync_range()
@export var allow_greater: bool = false
@export var allow_lesser: bool = false
@export var editable: bool = true:
	set(value):
		editable = value
		_sync_range()
@export var overridden: bool = false:
	set(value):
		overridden = value
		_refresh_override()
## The label on its own line above a full-width slider (see the class header). Set before
## the row is added.
@export var stacked: bool = false
## Stacked rows only: show the formatted value at the end of the label's line at all times,
## not only with the values toggle (the chip takes its place while values show).
@export var show_readout: bool = false
## Each entry: {"value": float, "icon": String} or {"value": float, "label": String}; a word
## is centred on its value and kept inside the slider's span.
@export var ticks: Array[Dictionary] = []:
	set(value):
		ticks = value
		_refresh_ticks()
@export var label_min_width: float = 96.0
## Short words drawn under the slider's ends ("Dim" ... "Blazing"). Either
## may be empty; the strip shows when any hint or tick exists.
@export var hint_low: String = "":
	set(value):
		hint_low = value
		_refresh_strip()
@export var hint_high: String = "":
	set(value):
		hint_high = value
		_refresh_strip()
## The end words in the CaptionStrong font (Urbanist 700), set before the row enters the tree: the
## tool cards' sliders, where the soft words must reach 4.5:1 at 720 (ui-mix-build r5).
@export var strong_hints: bool = false
## Show the numeric chip. Off by default: the drawer's values toggle flips
## every row at once. Never shows on a sliderless row.
@export var values_visible: bool = false:
	set(value):
		values_visible = value
		_refresh_chip_visibility()
## Optional (float) -> String used for the chip text and slider tooltip
## ("14:30", "143 deg SE", "1.52 m (5 ft)"). Typing into the chip still
## parses a plain number in the row's native unit.
var formatter: Callable = Callable():
	set(value):
		formatter = value
		_sync_range()
		_sync_chip_width()

var color: Color:
	get:
		return _picker.color if _picker else Color.WHITE
	set(new_color):
		if _picker:
			_picker.color = new_color

var checked: bool:
	get:
		return _check.button_pressed if _check else false
	set(on):
		if _check:
			_check.set_pressed_no_signal(on)
			_refresh_slider_state()

var _row: HBoxContainer
## Stacked rows: the label's line (label, readout, chip) over _row.
var _head: HBoxContainer
var _readout: Label
var _label: Label
var _check: CheckBox
var _picker: ColorPickerButton
## The colour swatch's fill (_draw_swatch_fill), its colour set at each draw.
var _swatch_box: StyleBoxFlat
var _slider: HSlider
var _chip: LineEdit
var _ticks: Control
var _tick_textures: Array[Texture2D] = []
var _syncing: bool = false
var _hint_font: Font
var _hint_font_size: int = 12


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_theme_constant_override("separation", 0)
	_build_row()
	_build_ticks()
	if stacked:
		_build_gap()
	_sync_range()
	_refresh_override()
	_refresh_ticks()
	_refresh_slider_state()


func set_value_no_signal(new_value: float) -> void:
	_syncing = true
	value = new_value
	_syncing = false


func set_color_no_signal(new_color: Color) -> void:
	if _picker:
		_picker.color = new_color


## Where a colour swatch of `swatch_size` shows its colour: the swatch inset by SWATCH_RIM, so the
## button's rim and a thread of its paper frame the colour. Pure.
static func swatch_fill_rect(swatch_size: Vector2) -> Rect2:
	var rim := Vector2(SWATCH_RIM, SWATCH_RIM)
	return Rect2(rim, (swatch_size - rim * 2.0).max(Vector2.ZERO))


## Paints the set colour into the swatch inside its rim, rounded to sit inside the button's corners.
func _draw_swatch_fill() -> void:
	_swatch_box.bg_color = _picker.color
	_picker.draw_style_box(_swatch_box, swatch_fill_rect(_picker.size))


func set_checked_no_signal(on: bool) -> void:
	if _check:
		_check.set_pressed_no_signal(on)
		_refresh_slider_state()


## Whether the slider takes input: the row is editable and, on a toggle row, its check is on.
func slider_live() -> bool:
	return editable and (_check == null or _check.button_pressed)


## Whether this is a toggle row switched off: its slider is drawn off and its words take the
## off ink (strip_color).
func is_off() -> bool:
	return editable and _check != null and not _check.button_pressed


## The ink of the words and marks under the slider: the soft caption ink, or while the row is off
## the one "off" ink every card uses (TEXT_OFF's paper token, INK_OFF, as the disabled Drop bridge
## tile's words: 6.4:1 on the card's raised parchment, 5.4 on the parchment). A faded soft ink
## read 2.5:1 and below at 720 (critic r9 P1; UI_TASTE C6, G7).
func strip_color() -> Color:
	if is_off():
		return ThemeColors.PAPER_ROLES[ThemeColors.TEXT_OFF]
	return ThemeColors.of(_ticks, ThemeColors.TEXT_SOFT)


## A toggle row's slider is drawn off (SliderOff) and takes no input while its check is off, so
## a switched-off effect never shows a live value. Its words under the slider (Fog's Thin and
## Thick) take the off ink with it (strip_color), so no part of the off slider stays in full ink.
func _refresh_slider_state() -> void:
	if _slider == null:
		return
	var live := slider_live()
	_slider.editable = live
	_slider.theme_type_variation = &"SliderOff" if is_off() else &""
	if _ticks:
		_ticks.queue_redraw()
	if _chip:
		_chip.editable = live


## Lay out a sheet's label-and-control [param row] as a property row: the label in the
## SHEET_LABEL_WIDTH column and the PropertyRow gap (16 px) to its control. The label no
## longer expands, so the control sits on the shared edge rather than at the row's end.
static func fit_sheet_row(row: HBoxContainer) -> void:
	if row.get_child_count() == 0 or not row.get_child(0) is Label:
		return
	row.theme_type_variation = &"PropertyRow"
	var row_label := row.get_child(0) as Label
	row_label.custom_minimum_size.x = SHEET_LABEL_WIDTH
	row_label.size_flags_horizontal = Control.SIZE_FILL


## Put [param control] where the slider would go (for an OptionButton row).
## Hides the slider and chip. The label stands at its words' width and the control takes the
## rest of the line, so a dropdown ellipsizes only a name that does not fit the row.
func set_control(control: Control) -> void:
	_label.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	_label.custom_minimum_size.x = 0.0
	_label.size_flags_horizontal = Control.SIZE_FILL
	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_row.add_child(control)
	_row.move_child(control, _slider.get_index())
	show_slider = false
	_slider.visible = false
	_chip.visible = false


func _build_row() -> void:
	# A row with no slider has nothing to stack.
	stacked = stacked and show_slider
	if stacked:
		_head = _line("Head")
	_row = _line("Row")

	_label = Label.new()
	_label.name = "Label"
	_label.text = label
	_label.theme_type_variation = &"Body"
	_label.custom_minimum_size = Vector2(0.0 if stacked else label_min_width, 0)
	_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_label.mouse_filter = Control.MOUSE_FILTER_STOP
	_label.gui_input.connect(_on_label_gui_input)
	if stacked:
		_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_head.add_child(_label)
		_readout = Label.new()
		_readout.name = "Readout"
		# The numeric role: the value ticks while its slider drags, so its figures are tabular.
		_readout.theme_type_variation = &"Numeric"
		_readout.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		_readout.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_head.add_child(_readout)
	else:
		_row.add_child(_label)

	if show_check:
		_check = CheckBox.new()
		_check.name = "Check"
		_check.text = check_text
		_check.toggled.connect(_on_check_toggled)
		# At the end of the label's line, a check no taller than the label (CheckInline).
		if stacked:
			_check.theme_type_variation = &"CheckInline"

	if show_color:
		_picker = ColorPickerButton.new()
		_picker.name = "Color"
		_picker.custom_minimum_size = Vector2(SWATCH_WIDTH, 0)
		_picker.color_changed.connect(_on_color_changed)
		# The set colour fills the swatch inside its rim, drawn over the button: the picker's own
		# colour rect sits inside Button's 14 px side pads, which leave it no width at 28 px, so the
		# swatch showed an empty pill (ui-play-polish-3 r2 P1-a). The picker redraws on every colour.
		_swatch_box = StyleBoxFlat.new()
		_swatch_box.set_corner_radius_all(SWATCH_FILL_RADIUS)
		_picker.draw.connect(_draw_swatch_fill)

	# Beside the label, the check and swatch sit before the slider; stacked, they end the
	# label's line, so the slider starts on the same edge as every other row's.
	if not stacked:
		_add_switches(_row)

	_slider = HSlider.new()
	_slider.name = "Slider"
	_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_slider.value_changed.connect(_on_slider_value_changed)
	_slider.item_rect_changed.connect(_sync_ticks_rect)
	_row.add_child(_slider)

	_chip = LineEdit.new()
	_chip.name = "Value"
	_chip.theme_type_variation = &"ValueChip"
	_chip.alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_chip.context_menu_enabled = false
	_chip.text_submitted.connect(_on_chip_submitted)
	_chip.focus_exited.connect(_commit_chip)
	(_head if stacked else _row).add_child(_chip)
	_sync_chip_width()
	if stacked:
		_add_switches(_head)

	if not show_slider:
		_slider.visible = false
		# The label takes the line, so a colour row's swatch ends it on the edge a stacked row's
		# swatch ends on (Ambient's) and its words are never cut short (critic r4: "Shallows col...").
		if not show_check:
			_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_refresh_chip_visibility()


## Add the check and the colour swatch, those the row has, to `line`.
func _add_switches(line: HBoxContainer) -> void:
	for control: Control in [_check, _picker]:
		if control != null:
			line.add_child(control)


## One line of the row (the stacked label's line, or the controls), added under the last.
func _line(line_name: String) -> HBoxContainer:
	var line := HBoxContainer.new()
	line.name = line_name
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	line.add_theme_constant_override("separation", 6)
	add_child(line)
	return line


func _build_ticks() -> void:
	_ticks = Control.new()
	_ticks.name = "Ticks"
	_ticks.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ticks.custom_minimum_size = Vector2(0, TICKS_HEIGHT)
	_ticks.visible = false
	_ticks.draw.connect(_on_ticks_draw)
	add_child(_ticks)
	_hint_font = _label.get_theme_font("font")
	if strong_hints:
		_hint_font = _label.get_theme_font("font", &"CaptionStrong")
	_hint_font_size = _label.get_theme_font_size("font_size") - 2


## The space a stacked row keeps under its last line: one spacing step more between rows
## than inside one, so a hint line reads with its own slider, not the next row's label.
func _build_gap() -> void:
	var gap := Control.new()
	gap.name = "Gap"
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	gap.custom_minimum_size = Vector2(0, STACKED_ROW_GAP)
	add_child(gap)


func _sync_range() -> void:
	if not is_node_ready():
		return
	# Assigning min_value/max_value/step on a Range can silently re-clamp its
	# current internal value and re-emit value_changed (e.g. when the
	# slider's prior value sits outside the incoming range) before we reach
	# set_value_no_signal below. Guard the whole block so that reentrant
	# signal delivery is a no-op instead of overwriting `value`.
	_syncing = true
	_slider.min_value = min_value
	_slider.max_value = max_value
	_slider.step = step
	_slider.exp_edit = exp_edit
	_slider.set_value_no_signal(clampf(value, min_value, max_value))
	_syncing = false
	_refresh_slider_state()
	_chip.text = _display(value)
	if _readout:
		_readout.text = _display(value)
	_slider.tooltip_text = _display(value) if show_slider else ""
	_ticks.queue_redraw()


func _decimals() -> int:
	if step <= 0.0:
		return 2
	return clampi(int(ceil(-log(step) / log(10.0) - 0.0001)), 0, 4)


func _format(number: float) -> String:
	# String.num() trims trailing zeros even with an explicit decimals count
	# (e.g. num(2.5, 2) == "2.5", not "2.50"), which does not match the fixed
	# decimal-width the chip needs. "%.*f" always pads to the given width and
	# drops the trailing "." when decimals is 0.
	return "%.*f" % [_decimals(), number]


func _display(number: float) -> String:
	if formatter.is_valid():
		return String(formatter.call(number))
	return _format(number)


func _refresh_chip_visibility() -> void:
	if _chip:
		_chip.visible = values_visible and show_slider
	if _readout:
		_readout.visible = show_readout and not _chip.visible


## Formatted values ("1.52 m (5.0 ft)") need more room than the plain
## fixed-decimal chip.
func _sync_chip_width() -> void:
	if not _chip:
		return
	_chip.custom_minimum_size = Vector2(
		CHIP_WIDTH_FORMATTED if formatter.is_valid() else CHIP_WIDTH, 0
	)


func _strip_visible() -> bool:
	return not ticks.is_empty() or not hint_low.is_empty() or not hint_high.is_empty()


func _refresh_strip() -> void:
	if not _ticks:
		return
	_ticks.visible = _strip_visible()
	_ticks.queue_redraw()


func _on_slider_value_changed(new_value: float) -> void:
	if _syncing:
		return
	_syncing = true
	value = new_value
	_syncing = false
	value_changed.emit(new_value)


func _on_chip_submitted(_text: String) -> void:
	_commit_chip()
	_chip.release_focus()


func _commit_chip() -> void:
	var text := _chip.text.strip_edges()
	if not text.is_valid_float():
		_chip.text = _display(value)
		return
	var parsed := text.to_float()
	if not allow_greater:
		parsed = minf(parsed, max_value)
	if not allow_lesser:
		parsed = maxf(parsed, min_value)
	if is_equal_approx(parsed, value):
		_chip.text = _display(value)
		return
	_syncing = true
	value = parsed
	_syncing = false
	value_changed.emit(parsed)


func _on_check_toggled(on: bool) -> void:
	_refresh_slider_state()
	toggled.emit(on)


func _on_color_changed(new_color: Color) -> void:
	color_changed.emit(new_color)


func _refresh_override() -> void:
	if not _label:
		return
	# A value changed from its default is a state, so it reads in the state colour.
	_label.theme_type_variation = &"BodyState" if overridden else &"Body"
	_label.tooltip_text = OVERRIDE_TOOLTIP if overridden else ""


func _on_label_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mouse_event := event as InputEventMouseButton
		if mouse_event.pressed and mouse_event.button_index == MOUSE_BUTTON_RIGHT:
			reset_requested.emit()


func _refresh_ticks() -> void:
	if not _ticks:
		return
	_tick_textures.clear()
	for tick in ticks:
		var icon_name := String(tick.get("icon", ""))
		_tick_textures.append(IconButton.load_icon(icon_name) if icon_name != "" else null)
	_refresh_strip()


func _tick_fraction(tick_value: float) -> float:
	if is_equal_approx(max_value, min_value):
		return 0.0
	return clampf((tick_value - min_value) / (max_value - min_value), 0.0, 1.0)


func _sync_ticks_rect() -> void:
	if _ticks and _ticks.visible:
		_ticks.queue_redraw()


## The formatted value the readout shows (stacked rows; "" otherwise).
func readout_text() -> String:
	return _readout.text if _readout else ""


## The words under the slider in left-to-right order, each {"text", "x"} with x where it
## starts in the row's coordinates: the low hint at the slider's start, each worded tick
## centred on its value but kept inside the slider's span, the high hint ending at the
## slider's end. Read by the strip's draw and by tests that keep the words apart.
func strip_words() -> Array[Dictionary]:
	var words: Array[Dictionary] = []
	if _hint_font == null or _slider == null:
		return words
	var left := _slider.position.x
	var width := _slider.size.x
	if not hint_low.is_empty():
		words.append({"text": hint_low, "x": left})
	for tick in ticks:
		var text := String(tick.get("label", ""))
		if text.is_empty():
			continue
		var text_width := _word_width(text)
		var centre := left + width * _tick_fraction(float(tick.get("value", 0.0)))
		var x := clampf(centre - text_width / 2.0, left, maxf(left, left + width - text_width))
		words.append({"text": text, "x": x})
	if not hint_high.is_empty():
		words.append({"text": hint_high, "x": left + width - _word_width(hint_high)})
	return words


## The width `text` takes under the slider.
func _word_width(text: String) -> float:
	return _hint_font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, _hint_font_size).x


func _on_ticks_draw() -> void:
	var soft := strip_color()
	var left := _slider.position.x
	var width := _slider.size.x
	for i in range(ticks.size()):
		var texture := _tick_textures[i]
		if texture == null:
			continue
		var x := left + width * _tick_fraction(float(ticks[i].get("value", 0.0)))
		var rect := Rect2(x - TICK_SIZE / 2.0, 0.0, TICK_SIZE, TICK_SIZE)
		_ticks.draw_texture_rect(texture, rect, false, soft)
	var baseline := TICK_SIZE - 2.0
	for word in strip_words():
		_ticks.draw_string(
			_hint_font,
			Vector2(float(word.x), baseline),
			String(word.text),
			HORIZONTAL_ALIGNMENT_LEFT,
			-1,
			_hint_font_size,
			soft
		)
