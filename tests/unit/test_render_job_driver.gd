extends GutTest
## The render jobs' screen driver (tools/render_jobs/driver.gd, spike fall-driver): a stroke with
## `"driver": "screen"` moves the pointer as a hand does, so `hand_along` never shows the pointer
## going back along the stroke where the projected path climbs back up the screen.


func test_the_screen_driver_never_moves_back_up_the_screen() -> void:
	var driver: Script = load("res://tools/render_jobs/driver.gd")
	var last := -INF
	var shown := []
	for x: float in [0.0, 10.0, 20.0, 15.0, 12.0, 25.0, 24.0, 30.0]:
		var along: float = driver.hand_along(Vector2(x, 5.0), Vector2.ZERO, Vector2(1, 0), last)
		if not is_nan(along):
			last = along
			shown.append(along)
	assert_eq(shown, [0.0, 10.0, 20.0, 25.0, 30.0], "held where the path goes back")
	# A projected world line that runs down the screen and back up it where it climbs a bank the
	# camera cannot see: every pointer the driver shows lies on along the stroke from the last.
	var dir := Vector2(0.6, 0.8)
	var prev := -INF
	var held := 0
	for i in 40:
		var screen := Vector2(i * 6.0, i * 8.0 - 120.0 * sin(i * 0.4))
		var along: float = driver.hand_along(screen, Vector2(100, 50), dir, prev)
		if is_nan(along):
			held += 1
			continue
		assert_gte(along, prev, "the pointer never moves back along the stroke")
		prev = along
	assert_gt(held, 0, "the climbs back up the screen are held")
	assert_gt(prev, 100.0, "and the pointer still runs on down the screen")
