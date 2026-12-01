class_name SettingsChrome
extends RefCounted

## Two small signs the Settings sheet gives about itself, beside its cards (SettingsSession loads
## this by path and calls refresh() whenever the controls change):
##
## - "More below": a tab with a card below the list's foot says so at the footer's left, a
##   plain down chevron and words (a flat ghost pebble, no rim), which scrolls a page when pressed;
##   it fades out once the scroll has reached the end. It keeps its place in the footer whether
##   shown or not, so nothing jumps as the scroll moves. The list reaches down to the footer on
##   every section, and the card its foot cuts fades under a MoreBelowFade band (_build_fade).
## - A small-text warning on the Text size card: a fixed size picked on a window so small that the
##   caption would draw under InterfaceSize.CAPTION_FLOOR_PX physical px (100% on a 720p window
##   draws 9). Auto never lands there.

const MORE_TEXT := "More below"
const SMALL_TEXT := "Text is very small at this window size. Auto picks a readable size."
## How much of the list one press of More below scrolls.
const PAGE_SHARE := 0.75
## The least of a cut card's top the list's foot leaves showing, and how far into the card above
## the foot lands instead when it would fall short of that (logical px; fit_foot). A line too short
## for FOOT_CUT (About's 18 px caption lines in Urbanist) is cut FOOT_MIN_SHOWN under its top, if
## that still hides FOOT_MIN_HIDDEN of it.
const FOOT_MIN_SHOWN := 8.0
const FOOT_CUT := 12.0
const FOOT_MIN_HIDDEN := 4.0

var _menu: SettingsMenu
var _more: Pebble
var _warning: Label
var _tween: Tween
## The alpha the running fade heads for.
var _more_goal := -1.0
## The room under the list while fit_foot lifts its foot (shown only then).
var _foot_room: Control


func _init(menu: SettingsMenu) -> void:
	_menu = menu


func start() -> void:
	_build_more()
	_build_warning()
	_build_fade()
	_build_foot_room()
	refresh()


## A bare Control between the list and the footer, hidden while the list runs down to the footer.
## Shown, it takes the box's row gap as well as its own height, so it lifts the foot by at least
## that gap.
func _build_foot_room() -> void:
	var footer := _menu.footer
	var box := footer.get_parent()
	_foot_room = Control.new()
	_foot_room.name = "ListFootRoom"
	_foot_room.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_foot_room.visible = false
	box.add_child(_foot_room)
	box.move_child(_foot_room, footer.get_index())


## Keeps a card's top under the band at every window height (ui-mix-polish r3: the fixed geometry
## of r2 held at 720p and 1080p only). Where the foot of the full list, at the top of its scroll,
## would fall in the gap between two cards or less than FOOT_MIN_SHOWN into a card, the list ends
## FOOT_CUT into the card above instead (foot_trim). It reads local places that the room under the
## list never moves (the footer's, the list's top), so a read never sees its own change.
func fit_foot() -> void:
	var tabs := _menu.tab_container
	var tab := _current()
	var bleed := tabs.get_parent() as Control
	var box := _menu.footer.get_parent() as Control
	if _foot_room == null or tab == null or bleed == null or bleed.get_parent() != box:
		return
	var gap := float(box.get_theme_constant(&"separation"))
	var panel := tabs.get_theme_stylebox(&"panel")
	var inset := panel.get_margin(SIDE_BOTTOM) if panel else 0.0
	var top := bleed.position.y + tabs.position.y + tab.position.y
	var reach := gap + float(bleed.get_theme_constant(&"margin_bottom")) + inset
	var full := _menu.footer.position.y - reach - top
	var trim := foot_trim(card_spans(tab), full, gap) if tab.is_visible_in_tree() else 0.0
	var room := maxf(trim - gap, 0.0)
	if _foot_room.visible != (trim > 0.0) or absf(_foot_room.custom_minimum_size.y - room) > 0.25:
		_foot_room.custom_minimum_size.y = room
		_foot_room.visible = trim > 0.0


## How far to lift the foot of a list `full` px tall whose shown cards stand at `spans` (top and
## foot, in order) so it cuts a card with at least FOOT_MIN_SHOWN of its top showing: 0 when it
## does already or nothing passes the foot; else the foot lands FOOT_CUT into the last card above
## (or, in a line shorter than FOOT_CUT + FOOT_MIN_SHOWN, FOOT_MIN_SHOWN under its top), lifted at
## least `least` px (the room under the list costs the box's row gap). Walking past a short line to
## the card above it lifted About's foot 55 px at 984p, 140% (a whole 72 px card); cutting the line
## keeps every lift under FOOT_MIN_SHOWN + the card gap + FOOT_CUT. Pure.
static func foot_trim(spans: Array[Vector2], full: float, least: float) -> float:
	var below := false
	for span in spans:
		if span.y > full + 0.5:
			below = true
			if span.x + FOOT_MIN_SHOWN <= full:
				return 0.0
	if not below:
		return 0.0
	for k in range(spans.size() - 1, -1, -1):
		var span := spans[k]
		if span.y > full + 0.5:
			continue
		var hide := minf(FOOT_CUT, span.y - span.x - FOOT_MIN_SHOWN)
		if hide < FOOT_MIN_HIDDEN:
			continue
		var trim := maxf(full - span.y + hide, least)
		if full - trim + 0.01 >= span.x + FOOT_MIN_SHOWN:
			return trim
	return 0.0


## The shown cards of `tab`'s list as (top, foot) down from the list's top, at the top of its
## scroll (the scroll container places its child at minus the scroll).
static func card_spans(tab: ScrollContainer) -> Array[Vector2]:
	var spans: Array[Vector2] = []
	var margin := tab.get_node_or_null(^"Margin") as Control
	var content := tab.get_node_or_null(^"Margin/Content") as Control
	if margin == null or content == null:
		return spans
	var top := margin.position.y + tab.get_v_scroll_bar().value + content.position.y
	for child in content.get_children():
		var block := child as Control
		if block and block.visible:
			spans.append(Vector2(top + block.position.y, top + block.position.y + block.size.y))
	return spans


## A card the list's foot cuts, on any section, fades under a MoreBelowFade band in the sheet's
## colour, so its top shows in the room above the footer and reads as continuing, not as a sliver.
func _build_fade() -> void:
	var fade := MoreBelowFade.new()
	fade.source = _current
	fade.band_role = ThemeColors.PANE
	_menu.tab_container.get_parent().add_child(fade)


## Re-reads the scroll position and the Text size choice.
func refresh() -> void:
	_update_more()
	_update_warning()


## Whether a shown card of the visible tab ends below the list's foot: the content's height from its
## cards' own places in the list, less the scroll, against the list's height. Local places, not
## global rects or the scroll bar: those lag a layout or follow the sheet's open animation (r2
## showed More below on Interface's three cards, r3 on Sound under the pill strip, look A).
func more_below() -> bool:
	return content_below(_current())


## Whether `tab`'s content reaches more than 1 px past its foot at its scroll. Pure on the layout.
static func content_below(tab: ScrollContainer) -> bool:
	if tab == null or not tab.is_visible_in_tree():
		return false
	var margin := tab.get_node(^"Margin") as Control
	var content := tab.get_node(^"Margin/Content") as Control
	var bottom := 0.0
	for child in content.get_children():
		var block := child as Control
		if block and block.visible:
			bottom = maxf(bottom, block.position.y + block.size.y)
	# The scroll container places its child at minus the scroll, so the margin's y holds it already.
	var top := margin.position.y + content.position.y
	return top + bottom > tab.size.y + 1.0


func _current() -> ScrollContainer:
	return _menu.tab_container.get_current_tab_control() as ScrollContainer


## Whether the picked Interface size would draw the caption role under the floor on this window.
func small_text() -> bool:
	var window := Vector2(_menu.get_tree().root.size)
	var choice := _menu.interface_size_option.get_selected_id()
	var factor := (
		InterfaceSize.auto_factor(window) if choice == InterfaceSize.AUTO else choice / 100.0
	)
	var drawn := InterfaceSize.CAPTION_PX * InterfaceSize.window_scale(window) * factor
	return drawn < InterfaceSize.CAPTION_FLOOR_PX - 0.01


func _build_more() -> void:
	var tabs := _menu.tab_container
	_more = Pebble.make(MORE_TEXT, "chevron-down", Pebble.Kind.GHOST)
	_more.name = "MoreBelow"
	# A plain chevron and words, as in the mock: the ghost's rim made it louder than the quiet Reset
	# beside it (P3-7).
	_more.flat = true
	_more.tooltip_text = "Scroll down this section"
	# The scroll follows the keyboard focus, so the pebble is for the pointer alone.
	_more.focus_mode = Control.FOCUS_NONE
	_more.modulate.a = 0.0
	_more.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_more.pressed.connect(_scroll_page)
	var footer := _menu.reset_button.get_parent()
	footer.add_child(_more)
	footer.move_child(_more, 0)
	for tab in tabs.get_children():
		var scroll := tab as ScrollContainer
		if scroll:
			var bar := scroll.get_v_scroll_bar()
			bar.changed.connect(_update_more)
			bar.value_changed.connect(_on_scrolled)
			# A redraw follows every layout that settles the bar (a wrapped line, a freshly shown
			# tab), where a change signal can come while the sizes are still the first guess.
			scroll.draw.connect(_update_more)
			# The list resizing after the strip is built reads again.
			scroll.resized.connect(_update_more)
	tabs.tab_changed.connect(_on_tab_changed)


func _scroll_page() -> void:
	var tab := _current()
	if tab:
		tab.scroll_vertical += int(tab.size.y * PAGE_SHARE)


func _on_scrolled(_value: float) -> void:
	_update_more()


func _on_tab_changed(_index: int) -> void:
	_update_more.call_deferred()


func _update_more() -> void:
	fit_foot()
	var on := more_below()
	_more.mouse_filter = Control.MOUSE_FILTER_STOP if on else Control.MOUSE_FILTER_IGNORE
	var wanted := 1.0 if on else 0.0
	# A fade already heading there runs on: the list redraws every frame while the sheet opens, and
	# a tween restarted each frame never takes a step (r4).
	var fading := _tween != null and _tween.is_running()
	if fading and is_equal_approx(_more_goal, wanted):
		return
	# A fade heading the other way stops, even when the pebble still stands where it is wanted: a
	# sheet opened onto Sound reads "below" while its list is 0 px tall, starts the fade in, then
	# reads "nothing below" in the same frame at alpha 0. Skipping that read left the fade running to
	# 1 with nothing below (r4b; the board shots' "more below false, alpha 1.00").
	if fading:
		_tween.kill()
	_more_goal = wanted
	if is_equal_approx(_more.modulate.a, wanted):
		return
	_tween = _more.create_tween()
	_tween.tween_property(_more, "modulate:a", wanted, UiMotion.fade_s(UiMotion.STATE_S))


func _build_warning() -> void:
	var card: SettingCard = _menu.layout.card_of("InterfaceSize")
	if card == null:
		return
	_warning = Label.new()
	_warning.name = "SmallTextWarning"
	_warning.theme_type_variation = &"CaptionState"
	_warning.text = SMALL_TEXT
	_warning.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	_warning.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_warning.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_warning.visible = false
	card.title_label.get_parent().add_child(_warning)


func _update_warning() -> void:
	if _warning:
		_warning.visible = small_text()
