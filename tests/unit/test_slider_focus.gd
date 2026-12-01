extends GutTest

## SliderFocus (scenes/ui/primitives/slider_focus.gd) and the slider's and switch's states (UI mix
## card 2 round 3): hover is never focus. The pointer's answer is in the theme (a larger knob, a
## pill round the switch), and a focused slider gets the double ring outside it from SliderFocus.

var _root: Control


func before_each() -> void:
	_root = Control.new()
	_root.theme = ThemeColors.paper_theme()
	add_child_autofree(_root)


func test_a_focused_slider_draws_the_ring_and_a_blurred_one_does_not() -> void:
	var slider := HSlider.new()
	slider.focus_mode = Control.FOCUS_ALL
	_root.add_child(slider)
	slider.grab_focus()
	var ring := slider.get_node_or_null(SliderFocus.NODE_NAME) as SliderFocus
	if ring == null:
		# The root viewport's hook (UIManager) attaches it; attach by hand where it is not running.
		ring = SliderFocus.attach(slider)
	assert_true(ring.is_lit(), "lit while focused")
	assert_true(ring.ring_style() is FocusRingStyle, "the theme's double ring")
	slider.release_focus()
	assert_false(ring.is_lit(), "dark once focus leaves")
	assert_eq(SliderFocus.attach(slider), ring, "one ring per slider")


func test_the_knob_under_the_pointer_has_no_focus_ring() -> void:
	var slider := HSlider.new()
	_root.add_child(slider)
	var rest := slider.get_theme_icon(&"grabber")
	var lit := slider.get_theme_icon(&"grabber_highlight")
	assert_gt(lit.get_width(), rest.get_width(), "the pointer grows the knob")
	assert_lt(lit.get_width(), 32, "no halo: the double ring is focus only")


func test_the_switch_answers_the_pointer_and_sits_flush_right() -> void:
	var toggle := CheckButton.new()
	_root.add_child(toggle)
	assert_true(toggle.get_theme_stylebox(&"hover") is SwitchHoverStyle)
	assert_true(toggle.get_theme_stylebox(&"hover_pressed") is SwitchHoverStyle)
	assert_eq(toggle.get_theme_stylebox(&"normal").content_margin_right, 0.0, "flush right")
