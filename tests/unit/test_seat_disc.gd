extends GutTest

## SeatColours and SeatDisc (scenes/ui/primitives/seat_colours.gd, seat_disc.gd): a stable
## colour per seat, each apart from the sunflower and from ink by a fixed OKLab distance, its
## initial in ink or cream at 4.5:1 or more.


func test_each_seat_has_a_stable_colour_that_wraps() -> void:
	var n := SeatColours.count()
	assert_eq(n, 6)
	for seat in n:
		assert_eq(SeatColours.of(seat), ThemeColors.SEATS[seat])
		assert_eq(SeatColours.of(seat + n), SeatColours.of(seat), "wraps")
	assert_eq(SeatColours.of(-1), ThemeColors.SEATS[n - 1])


func test_seat_colours_stand_apart_from_sunflower_and_ink() -> void:
	for seat in SeatColours.count():
		var colour := SeatColours.of(seat)
		var sun := SeatColours.oklab_distance(colour, ThemeColors.SUNFLOWER)
		var ink := SeatColours.oklab_distance(colour, ThemeColors.INK)
		gut.p("seat %d %s: sunflower %.3f, ink %.3f" % [seat, colour.to_html(false), sun, ink])
		assert_gte(sun, SeatColours.MIN_APART, "seat %d from sunflower" % seat)
		assert_gte(ink, SeatColours.MIN_APART, "seat %d from ink" % seat)


func test_every_initial_reads_four_and_a_half_to_one() -> void:
	for seat in SeatColours.count():
		var fill := SeatColours.of(seat)
		var on := SeatColours.initial_on(fill)
		assert_gte(SeatColours.contrast(on, fill), SeatColours.TEXT_CONTRAST, "seat %d" % seat)


func test_oklab_and_contrast_match_known_values() -> void:
	assert_almost_eq(SeatColours.oklab(Color.WHITE).x, 1.0, 0.001)
	assert_almost_eq(SeatColours.contrast(Color.BLACK, Color.WHITE), 21.0, 0.01)
	assert_eq(SeatColours.initial_of("  marigold"), "M")
	assert_eq(SeatColours.initial_of(""), "?")


func test_the_disc_draws_its_seat_and_initial() -> void:
	var disc := SeatDisc.make("Rowan", 2)
	disc.theme = ThemeColors.glass_theme()
	add_child_autofree(disc)
	assert_eq(disc.initial, "R")
	assert_eq(disc.fill_colour(), ThemeColors.SEATS[2])
	assert_eq(disc.get_combined_minimum_size(), Vector2(SeatDisc.DIAMETER, SeatDisc.DIAMETER))
	assert_gte(SeatColours.contrast(disc.initial_colour(), disc.fill_colour()), 4.5)
