extends GutTest

## Pebble (scenes/ui/primitives/pebble.gd): the 40 px pill, its kinds and their variations, the
## words centered by cap height, min and max width with the ellipsis keeping the layout, the
## count and chevron slots, silent setters, and the variations' looks in both themes (a pebble
## at rest keeps its shape; the ghost is an outline; the contact shadow is small).

var _root: Control


func before_each() -> void:
	_root = Control.new()
	_root.theme = ThemeColors.paper_theme()
	_root.size = Vector2(1000, 400)
	add_child_autofree(_root)


func _pebble(text: String, icon := "", kind := Pebble.Kind.QUIET) -> Pebble:
	var pebble := Pebble.make(text, icon, kind)
	_root.add_child(pebble)
	pebble.size = pebble.get_combined_minimum_size()
	return pebble


func test_a_pebble_is_forty_tall_and_fits_its_words() -> void:
	var pebble := _pebble("Settings", "adjustments")
	assert_eq(pebble.get_combined_minimum_size().y, Pebble.HEIGHT)
	assert_false(pebble.is_cut())
	var words := pebble.words_label()
	assert_gt(words.position.x, Pebble.PAD + Pebble.ICON, "the words stand after the icon")
	assert_eq(pebble.theme_type_variation, &"Pebble")


## Round 2's gallery: a Primary and a Picked pebble cut their words ("Start pl...") once _draw gave
## the words their bolder variation, since the label emits theme_changed before its font cache
## updates; the pebble refits after it (deferred).
func test_bolder_words_never_cut_once_drawn() -> void:
	var row := HBoxContainer.new()
	_root.add_child(row)
	var pebbles: Array[Pebble] = []
	for kind in [Pebble.Kind.PRIMARY, Pebble.Kind.PICKED, Pebble.Kind.QUIET]:
		var pebble := Pebble.make("Start play", "player-play", kind)
		row.add_child(pebble)
		pebbles.append(pebble)
	await wait_process_frames(4)
	for pebble in pebbles:
		var words := pebble.words_label()
		var font := words.get_theme_font(&"font")
		var px := words.get_theme_font_size(&"font_size")
		var need := font.get_string_size(pebble.words, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x
		assert_false(pebble.is_cut(), "%s keeps its words" % words.theme_type_variation)
		assert_gte(words.size.x + 0.5, need, "%s: the label fits" % words.theme_type_variation)


func test_kinds_pick_their_variations() -> void:
	var pebble := _pebble("Open")
	var expected := {
		Pebble.Kind.PRIMARY: &"PebblePrimary",
		Pebble.Kind.PICKED: &"PebblePicked",
		Pebble.Kind.GHOST: &"PebbleGhost",
		Pebble.Kind.DESK: &"PebbleQuiet",
		Pebble.Kind.QUIET: &"Pebble",
	}
	for kind: Pebble.Kind in expected:
		pebble.kind = kind
		assert_eq(pebble.theme_type_variation, expected[kind])


func test_words_center_on_the_pebble_by_cap_height() -> void:
	var pebble := _pebble("Host a room")
	var words := pebble.words_label()
	var font := words.get_theme_font(&"font")
	var px := words.get_theme_font_size(&"font_size")
	var cap_mid := words.position.y + font.get_ascent(px) - Pebble.CAP * px * 0.5
	assert_almost_eq(cap_mid, Pebble.HEIGHT * 0.5, 0.6, "capitals' middle on the pebble's middle")


func test_max_width_cuts_the_words_with_an_ellipsis_and_keeps_the_layout() -> void:
	var pebble := _pebble("A very long player name that will never fit")
	var natural := pebble.get_combined_minimum_size().x
	pebble.max_width = 160.0
	assert_eq(pebble.get_combined_minimum_size().x, 160.0, "the layout holds at the cap")
	assert_true(pebble.is_cut())
	assert_eq(pebble.words_label().text_overrun_behavior, TextServer.OVERRUN_TRIM_ELLIPSIS)
	assert_eq(pebble.tooltip_text, pebble.words, "the whole name moves to the tooltip")
	assert_lt(160.0, natural)
	pebble.min_width = 200.0
	pebble.max_width = 0.0
	pebble.words = "Ok"
	assert_eq(pebble.get_combined_minimum_size().x, 200.0, "min width holds a short word")
	assert_eq(pebble.tooltip_text, "", "nothing cut, no tooltip")


func test_count_and_chevron_slots_widen_the_pebble() -> void:
	var pebble := _pebble("Tokens")
	var bare := pebble.get_combined_minimum_size().x
	pebble.count = 12
	var counted := pebble.get_combined_minimum_size().x
	assert_gt(counted, bare + Pebble.GAP)
	pebble.chevron = true
	assert_eq(pebble.get_combined_minimum_size().x, counted + Pebble.CHEVRON + Pebble.GAP)
	pebble.count = -1
	assert_false(pebble.get_node("Count").visible)


func test_an_icon_alone_is_a_round_pebble() -> void:
	var pebble := _pebble("", "x", Pebble.Kind.GHOST)
	assert_eq(pebble.get_combined_minimum_size(), Vector2(Pebble.HEIGHT, Pebble.HEIGHT))


func test_setters_are_silent() -> void:
	var pebble := _pebble("Leave")
	watch_signals(pebble)
	pebble.kind = Pebble.Kind.PICKED
	pebble.words = "Stay"
	pebble.count = 3
	assert_signal_not_emitted(pebble, "pressed")
	assert_signal_not_emitted(pebble, "toggled")


func test_the_variations_keep_a_pebble_at_rest_and_a_small_contact_shadow() -> void:
	for theme: Theme in [ThemeColors.paper_theme(), ThemeColors.glass_theme()]:
		for variation: StringName in [&"Pebble", &"PebblePrimary", &"PebblePicked", &"PebbleQuiet"]:
			var rest := theme.get_stylebox("normal", variation) as StyleBoxFlat
			assert_eq(rest.corner_radius_top_left, 20, "%s is a pill" % variation)
			assert_lte(rest.shadow_size, 4, "%s: a tight contact shadow, no halo" % variation)
			# The one disabled form (round 3): hollow, flat, only the pebble's faint rim.
			var off := theme.get_stylebox("disabled", variation) as StyleBoxFlat
			assert_eq(off.border_width_top, 2, "%s disabled keeps the pebble's rim" % variation)
			assert_eq(off.border_color, ThemeColors.PEBBLE_SHADOW, "%s: the faint rim" % variation)
			assert_false(off.draw_center, "%s disabled has no fill" % variation)
			assert_eq(off.shadow_size, 0, "%s disabled is flat" % variation)
			var hover := theme.get_stylebox("hover", variation) as StyleBoxFlat
			assert_ne(hover.bg_color, rest.bg_color, "%s answers the pointer" % variation)
		var ghost := theme.get_stylebox("normal", &"PebbleGhost") as StyleBoxFlat
		assert_eq(ghost.bg_color.a, 0.0, "the ghost has no fill at rest")
		assert_eq(ghost.border_width_top, 2, "but its outline is seen")
		assert_eq(ghost.border_color, ThemeColors.TRACK_INK, "a firm outline (3:1)")
		var ghost_off := theme.get_stylebox("disabled", &"PebbleGhost") as StyleBoxFlat
		assert_eq(ghost_off.border_color, ThemeColors.PEBBLE_SHADOW, "disabled: the faint rim")
		var quiet_hover := theme.get_stylebox("hover", &"Pebble") as StyleBoxFlat
		assert_eq(quiet_hover.bg_color, ThemeColors.PARCHMENT_PRESS, "a clear hover step")
		var picked := theme.get_color("font_color", &"PebbleWordsOn")
		assert_eq(picked, ThemeColors.SHEET, "cream words on the ink pick")
