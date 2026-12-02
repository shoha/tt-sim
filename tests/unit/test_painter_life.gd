extends GutTest

## Painted's life in the air (PainterLife, card look-atmosphere life round 1): the sheet's
## mote-amount, mist-amount and dusk-mist-amount by the hour, a mist colour that is a light and
## never a grey, and a node that draws only under Painted (LevelEnvironmentManager).

var _saved_choice: int = RenderStyle.DEFAULT_CHOICE
var _root: Node3D = null


func before_each() -> void:
	_saved_choice = RenderStyle.choice
	RenderStyle.choice = RenderStyle.CHOICE_CLASSIC
	_root = Node3D.new()


func after_each() -> void:
	RenderStyle.choice = _saved_choice
	PainterLife.enabled = true
	_root.free()


func _elevation(hour: float) -> float:
	return DefaultSun.settings_for_time(hour).elevation_degrees


## The three keys are sheet numbers every mood resolves, within their ranges.
func test_life_keys_are_sheet_numbers() -> void:
	for key in ["mote-amount", "mist-amount", "dusk-mist-amount"]:
		assert_true(PainterSheet.DEFAULT_NUMBERS.has(key), key)
	var sheet := PainterSheet.load_sheet("core")
	for mood in PainterSheet.MOODS:
		for elevation: float in [-10.0, 0.0, 3.0, 20.0, 60.0]:
			for morning: bool in [true, false]:
				var amounts := PainterLife.life_amounts(sheet, mood, elevation, morning)
				var at := "%s at %s" % [mood, elevation]
				assert_between(amounts.x, 0.0, 1.0, at)
				assert_between(amounts.y, 0.0, PainterLife.MIST_MAX_AMOUNT, at)
	assert_eq(PainterLife.life_amounts(sheet, "no-such-mood", 20.0, true), Vector2.ZERO)


## Summer: the most motes in the low morning and late afternoon sun, few at noon, none at night;
## the mist thick at 7:00, thin by 10:00, gone by noon, none in the afternoon and a faint return at
## dusk.
func test_life_follows_the_hour() -> void:
	var sheet := PainterSheet.load_sheet("core")
	var at := func(hour: float) -> Vector2:
		return PainterLife.life_amounts(sheet, "summer", _elevation(hour), hour < 12.0)
	var seven: Vector2 = at.call(7.0)
	var ten: Vector2 = at.call(10.0)
	var noon: Vector2 = at.call(12.5)
	var three: Vector2 = at.call(15.0)
	var dusk: Vector2 = at.call(18.5)
	var night: Vector2 = at.call(23.0)
	assert_gt(seven.x, 0.8, "motes in the morning light")
	assert_gt(dusk.x, 0.5, "motes in the late light")
	assert_lt(noon.x, seven.x * 0.5, "few at noon")
	assert_gt(noon.x, 0.0, "a few at noon")
	assert_eq(night.x, 0.0, "none at night")
	assert_gt(seven.y, 0.3, "the morning's mist")
	assert_lt(ten.y, seven.y * 0.5, "thinning by mid-morning")
	assert_almost_eq(noon.y, 0.0, 0.01, "gone by noon")
	assert_almost_eq(three.y, 0.0, 0.01, "none in the afternoon")
	assert_between(dusk.y, 0.01, seven.y * 0.5, "a faint return at dusk")
	for hour: float in [7.0, 18.5]:
		var lch := PainterSheet.lch_of_color(PainterLife.mist_color(sheet, "summer", _elevation(hour)))
		var haze := PainterSheet.tone_lch(sheet, "summer", "haze", _elevation(hour))
		assert_gt(lch.x, haze.x, "the mist is lighter than the hour's haze")


## The mist finds the water from the zones' own slabs (a zone is on no collision layer, so a ray
## never finds it): each box's top is the surface. The motes scale with the map's area.
func test_water_boxes_and_mote_count() -> void:
	var tiles: Array[Rect2] = [Rect2(-4, -3, 8, 6), Rect2(10, 0, 2, 2)]
	var zone := WaterZone.create_for_footprint("Pond", 1.5, tiles)
	_root.add_child(zone)
	add_child(_root)
	var boxes := PainterLife.water_boxes(_root)
	remove_child(_root)
	assert_eq(boxes.size(), 2, "one box per slab")
	if boxes.size() == 2:
		assert_almost_eq(boxes[0].end.y, 1.5, 1e-4, "the top is the surface")
		assert_almost_eq(boxes[0].position.x, -4.0, 1e-4)
		assert_almost_eq(boxes[0].end.z, 3.0, 1e-4)
	assert_eq(PainterLife.water_boxes(null).size(), 0)
	assert_eq(PainterLife.mote_count(AABB(Vector3.ZERO, Vector3(88, 6, 88))), roundi(88 * 88 * 0.13))
	assert_eq(PainterLife.mote_count(AABB()), PainterLife.MOTE_MIN, "the fewest")
	assert_eq(PainterLife.mote_count(AABB(Vector3.ZERO, Vector3(900, 1, 900))), PainterLife.MOTE_MAX)


## The mist's grid follows the map's own bounds (life round 8): on the probe's 88 m map centred on
## the world origin it is the probe's grid; on a 100 x 60 m map whose corner is the origin a pond
## near the far corner gets every ribbon (the probe's square about the origin never reached it).
func test_mist_follows_the_map_bounds() -> void:
	var n := PainterLife.MIST_GRID
	var probe_map := AABB(Vector3(-45.72, -7.55, -45.72), Vector3(91.44, 7.55, 91.44))
	var square := PainterLife.mist_grid(probe_map)
	assert_eq(square.size(), n * n)
	var first := lerpf(-44.0, 44.0, 0.5 / float(n))
	var near := Vector2(1e-5, 1e-5)
	assert_almost_eq(square[0], Vector2(first, first), near, "the probe's grid on its map")
	var last := lerpf(-44.0, 44.0, (float(n) - 0.5) / float(n))
	assert_almost_eq(square[n * n - 1], Vector2(last, last), near)
	var map := AABB(Vector3(0, -3, 0), Vector3(100, 4, 60))
	var inside := true
	for at in PainterLife.mist_grid(map):
		inside = inside and map.has_point(Vector3(at.x, 0.0, at.y))
	assert_true(inside, "the grid covers the map")
	# Flat ground at 0 in four slabs round a 30 x 22 m hole near the far corner, and under it all a
	# pond bed 2 m down.
	var slabs: Array[Rect2] = [
		Rect2(0, 0, 100, 35), Rect2(0, 35, 65, 25), Rect2(95, 35, 5, 25), Rect2(65, 57, 30, 3)
	]
	slabs.append(Rect2(0, 0, 100, 60))
	var body := StaticBody3D.new()
	for k in slabs.size():
		var box := BoxShape3D.new()
		box.size = Vector3(slabs[k].size.x, 1.0, slabs[k].size.y)
		var collider := CollisionShape3D.new()
		collider.shape = box
		var top := -2.0 if k == slabs.size() - 1 else 0.0
		collider.position = Vector3(slabs[k].get_center().x, top - 0.5, slabs[k].get_center().y)
		body.add_child(collider)
	_root.add_child(body)
	var life := PainterLife.new()
	_root.add_child(life)
	add_child(_root)
	life.place(map, Vector2(-2.0, 0.0))
	await wait_physics_frames(PainterLife.SETTLE_FRAMES + 4)
	remove_child(_root)
	assert_eq(life.ribbons, PainterLife.MIST_MAX)
	assert_eq(life.mist_origins.size(), life.ribbons)
	var pond := Rect2(65, 35, 30, 22)
	var over := 0
	for at in life.mist_origins:
		if pond.has_point(Vector2(at.x, at.z)):
			over += 1
	assert_eq(over, life.ribbons, "every ribbon over the pond: %s" % str(life.mist_origins))


## The life node draws under Painted and hides outside it; the debug switch zeroes it.
func test_life_draws_only_under_painted() -> void:
	var level := LevelData.new()
	level.environment_preset = "outdoor_day"
	level.visual_settings.sun.mode = "on"
	level.visual_settings.sun.elevation_degrees = 15.0
	level.visual_settings.sun.time_of_day = 7.0
	var manager := LevelEnvironmentManager.new()
	manager.apply_level_environment(level, _root)
	manager.set_valley_ground(Vector2(0.0, 6.0), AABB(Vector3(-20, 0, -20), Vector3(40, 6, 40)))
	manager.apply_render_style()
	assert_null(manager.get("_life"), "no life under Classic")
	RenderStyle.choice = RenderStyle.CHOICE_PAINTED
	manager.apply_render_style()
	var life: PainterLife = manager.get("_life")
	assert_not_null(life, "Painted makes the life")
	if life == null:
		return
	var applied: Dictionary = manager.get("_painter").get("applied")
	var sheet := PainterSheet.load_sheet(String(applied["sheet"]))
	var want := PainterLife.life_amounts(
		sheet, String(applied["mood"]), float(applied["elevation"]), true
	)
	assert_almost_eq(life.mote_amount, want.x, 1e-6, "the sheet's motes")
	assert_almost_eq(life.mist_amount, want.y, 1e-6, "the sheet's mist")
	assert_eq(life.visible, want.x > 0.0 or want.y > 0.0)
	assert_eq(life.bounds.size, Vector3(40, 6, 40), "placed over the map")
	PainterLife.enabled = false
	manager.apply_render_style()
	assert_eq(life.mote_amount, 0.0, "switched off")
	assert_false(life.visible)
	PainterLife.enabled = true
	RenderStyle.choice = RenderStyle.CHOICE_CLASSIC
	manager.apply_render_style()
	assert_false(life.visible, "hidden outside Painted")
