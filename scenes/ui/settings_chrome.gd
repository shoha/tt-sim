class_name SettingsChrome
extends RefCounted

## Two small signs the Settings sheet gives about itself, beside its cards (SettingsSession loads
## this by path and calls refresh() whenever the controls change):
##
## - "More below": a tab with a card below the list's foot says so at the footer's left, a
##   quiet ghost pebble with a down chevron (the mix's footer), which scrolls a page when pressed;
##   it fades out once the scroll has reached the end. It keeps its place in the footer whether
##   shown or not, so nothing jumps as the scroll moves. The list's height is snapped to whole
##   cards (SettingsMenu._snap_list), so no sliver of a card stands over the footer.
## - A small-text warning on the Text size card: a fixed size picked on a window so small that the
##   caption would draw under InterfaceSize.CAPTION_FLOOR_PX physical px (100% on a 720p window
##   draws 9). Auto never lands there.

const MORE_TEXT := "More below"
const SMALL_TEXT := "Text is very small at this window size. Auto picks a readable size."
## How much of the list one press of More below scrolls.
const PAGE_SHARE := 0.75

var _menu: SettingsMenu
var _more: Pebble
var _warning: Label
var _tween: Tween


func _init(menu: SettingsMenu) -> void:
	_menu = menu


func start() -> void:
	_build_more()
	_build_warning()
	_build_fade()
	refresh()


## A card the list's foot cuts (any tab but Display, whose height the sheet snaps to) fades under
## a MoreBelowFade band in the sheet's colour, so it reads as continuing, not as a sliver.
func _build_fade() -> void:
	var fade := MoreBelowFade.new()
	fade.source = _current
	fade.band_role = ThemeColors.PANE
	_menu.tab_container.get_parent().add_child(fade)


## Re-reads the scroll position and the Text size choice.
func refresh() -> void:
	_update_more()
	_update_warning()


## Whether a shown card of the visible tab ends below the list's foot (read from the cards, not
## the scroll bar, whose range can lag a layout: r2 showed More below on Interface's three cards).
func more_below() -> bool:
	var tab := _current()
	if tab == null or not tab.is_visible_in_tree():
		return false
	var foot := tab.get_global_rect().end.y
	for child in tab.get_node(^"Margin/Content").get_children():
		var block := child as Control
		if block and block.visible and block.get_global_rect().end.y > foot + 1.0:
			return true
	return false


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
	var on := more_below()
	_more.mouse_filter = Control.MOUSE_FILTER_STOP if on else Control.MOUSE_FILTER_IGNORE
	var wanted := 1.0 if on else 0.0
	if is_equal_approx(_more.modulate.a, wanted):
		return
	if _tween:
		_tween.kill()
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
