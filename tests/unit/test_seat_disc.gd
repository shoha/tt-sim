extends GutTest

## SeatColors and SeatDisc (scenes/ui/primitives/seat_colors.gd, seat_disc.gd): a stable
## color per seat, each apart from the sunflower and from ink by a fixed OKLab distance, its
## initial in ink or cream at 4.5:1 or more.


func test_each_seat_has_a_stable_color_that_wraps() -> void:
	var n := SeatColors.count()
	assert_eq(n, 6)
	for seat in n:
		assert_eq(SeatColors.of(seat), ThemeColors.SEATS[seat])
		assert_eq(SeatColors.of(seat + n), SeatColors.of(seat), "wraps")
	assert_eq(SeatColors.of(-1), ThemeColors.SEATS[n - 1])


func test_seat_colors_stand_apart_from_sunflower_and_ink() -> void:
	for seat in SeatColors.count():
		var color := SeatColors.of(seat)
		var sun := SeatColors.oklab_distance(color, ThemeColors.SUNFLOWER)
		var ink := SeatColors.oklab_distance(color, ThemeColors.INK)
		gut.p("seat %d %s: sunflower %.3f, ink %.3f" % [seat, color.to_html(false), sun, ink])
		assert_gte(sun, SeatColors.MIN_APART, "seat %d from sunflower" % seat)
		assert_gte(ink, SeatColors.MIN_APART, "seat %d from ink" % seat)


func test_every_initial_reads_four_and_a_half_to_one() -> void:
	for seat in SeatColors.count():
		var fill := SeatColors.of(seat)
		var on := SeatColors.initial_on(fill)
		assert_gte(SeatColors.contrast(on, fill), SeatColors.TEXT_CONTRAST, "seat %d" % seat)


func test_oklab_and_contrast_match_known_values() -> void:
	assert_almost_eq(SeatColors.oklab(Color.WHITE).x, 1.0, 0.001)
	assert_almost_eq(SeatColors.contrast(Color.BLACK, Color.WHITE), 21.0, 0.01)
	assert_eq(SeatColors.initial_of("  marigold"), "M")
	assert_eq(SeatColors.initial_of(""), "?")


func test_the_disc_draws_its_seat_and_initial() -> void:
	var disc := SeatDisc.make("Rowan", 2)
	disc.theme = ThemeColors.glass_theme()
	add_child_autofree(disc)
	assert_eq(disc.initial, "R")
	assert_eq(disc.fill_color(), ThemeColors.SEATS[2])
	assert_eq(disc.get_combined_minimum_size(), Vector2(SeatDisc.DIAMETER, SeatDisc.DIAMETER))
	assert_gte(SeatColors.contrast(disc.initial_color(), disc.fill_color()), 4.5)
