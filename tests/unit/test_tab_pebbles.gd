extends GutTest

## TabPebbles (scenes/ui/primitives/tab_pebbles.gd): every tab a pebble, the picked one
## PebblePicked (the ink fill with cream words), the click signal and the silent select().

var _tabs: TabPebbles


func before_each() -> void:
	_tabs = TabPebbles.new()
	_tabs.theme = ThemeColors.glass_theme()
	add_child_autofree(_tabs)
	_tabs.add_tab(&"avatar", "Avatar", "mood-smile")
	_tabs.add_tab(&"core", "Core")
	_tabs.add_tab(&"packs", "My packs")


func test_every_tab_is_a_pebble_and_the_pick_is_the_ink_fill() -> void:
	assert_eq(_tabs.selected, &"avatar")
	assert_eq(_tabs.tab(&"avatar").theme_type_variation, &"PebblePicked")
	assert_eq(_tabs.tab(&"core").theme_type_variation, &"Pebble", "never bare words")
	assert_eq(_tabs.tab(&"core").get_combined_minimum_size().y, Pebble.HEIGHT)


func test_select_is_silent_and_a_click_signals() -> void:
	watch_signals(_tabs)
	_tabs.select(&"core")
	assert_signal_not_emitted(_tabs, "tab_selected")
	assert_eq(_tabs.tab(&"core").kind, Pebble.Kind.PICKED)
	assert_eq(_tabs.tab(&"avatar").kind, Pebble.Kind.QUIET)
	_tabs.tab(&"packs").pressed.emit()
	assert_signal_emitted_with_parameters(_tabs, "tab_selected", [&"packs"])
	assert_eq(_tabs.selected, &"packs")
	_tabs.tab(&"packs").pressed.emit()
	assert_signal_emit_count(_tabs, "tab_selected", 1, "the picked tab does not signal again")
