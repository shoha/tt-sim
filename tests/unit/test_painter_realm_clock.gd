extends GutTest

## The Otherworld realms follow the clock (docs/systems/painter.md "Families and tints"): each
## realm resolves the five keyframes of a day, neither holds its light still, the time control
## shows on a realm map, Ember's key keeps to the lower sky (key-max), and outside the realms the
## key follows the sun to the top of the sky and the editing light stays held.

const REALMS: Array[String] = ["otherworld.ember", "otherworld.fey"]
const DAY: Array[String] = ["night", "blue", "dusk", "low", "high"]
const ELEVATIONS: Array[float] = [
	-10.0, -8.0, -4.0, -0.5, 0.0, 0.6, 1.25, 3.0, 6.0, 9.0, 16.0, 24.0, 40.0, 58.0, 60.0, 70.0
]
const OTHER_MOODS: Array[String] = [
	"autumn", "dusk", "editing", "enclosed_provisional", "grimdark", "summer", "winter"
]


func test_each_realm_resolves_a_whole_day_and_keeps_the_clock() -> void:
	var core := PainterSheet.load_sheet(RenderStyle.DEFAULT_SHEET)
	for mood: String in REALMS:
		var names: Array = (core[mood] as Array).map(func(f: Dictionary) -> String: return f["name"])
		assert_eq(names, DAY, "%s has five keyframes" % mood)
		assert_false(PainterSheet.is_still(core, mood), "%s follows the clock" % mood)
		assert_eq(PainterSheet.clock_elevation(core, mood, -20.0), -20.0, mood)
		assert_eq(PainterSheet.number(core, mood, "moon-el", -8.0), 35.0, "%s has a moon" % mood)
		var noon := PainterSheet.tone_lch(core, mood, "sky", 60.0)
		var night := PainterSheet.tone_lch(core, mood, "sky", -8.0)
		assert_lt(night.x, noon.x, "%s: the night sky is darker than noon's" % mood)


func test_the_realms_keep_their_character_at_every_hour() -> void:
	var core := PainterSheet.load_sheet(RenderStyle.DEFAULT_SHEET)
	for e: float in ELEVATIONS:
		var ember := PainterSheet.tone_lch(core, "otherworld.ember", "ground", e)
		var fey := PainterSheet.tone_lch(core, "otherworld.fey", "ground", e)
		assert_lt(ember.x, fey.x - 0.15, "Ember is darker than Fey at %s" % e)
		assert_lt(PainterSheet.tone_lch(core, "otherworld.ember", "sky", e).x, 0.4, "no day sky")
		assert_gt(fey.x, 0.55, "Fey is never dark, even at %s" % e)


func test_embers_key_keeps_to_the_lower_sky() -> void:
	var core := PainterSheet.load_sheet(RenderStyle.DEFAULT_SHEET)
	assert_eq(PainterSheet.number(core, "otherworld.ember", "key-max", 60.0), 24.0)
	assert_eq(PainterSheet.number(core, "otherworld.fey", "key-max", 60.0), 90.0)
	var scene := PainterScene.new()
	var env := Environment.new()
	var sun := DirectionalLight3D.new()
	sun.rotation = Vector3(-deg_to_rad(60.0), deg_to_rad(120.0), 0.0)
	assert_true(scene.take(env, sun, RenderStyle.DEFAULT_SHEET, "otherworld.ember", 60.0))
	assert_almost_eq(sun.rotation.x, -deg_to_rad(24.0), 1e-4, "the key rakes at noon")
	assert_almost_eq(sun.rotation.y, deg_to_rad(120.0), 1e-4, "on the sun's azimuth")
	scene.release()
	assert_true(scene.take(env, sun, RenderStyle.DEFAULT_SHEET, "otherworld.fey", 60.0))
	assert_almost_eq(sun.rotation.x, -deg_to_rad(60.0), 1e-4, "Fey's key follows the sun up")
	scene.release()
	sun.free()


## The realms' day and summer's blend: a minute apart, no color role moves by more than COLOR_STEP
## in any sRGB channel and no number by more than NUMBER_STEP (a hue or a turn in degrees by
## HUE_STEP). Summer's lit-hue turns 10.6 degrees in its fastest minute (4.25 h), Fey's 6.7.
func test_the_realms_day_has_no_step() -> void:
	const COLOR_STEP := 0.05
	const NUMBER_STEP := 0.06
	const HUE_STEP := 12.0
	var core := PainterSheet.load_sheet(RenderStyle.DEFAULT_SHEET)
	for mood: String in ["summer", "otherworld.ember", "otherworld.fey"]:
		var prev := {}
		var worst := 0.0
		var what := ""
		for minute in 24 * 60 + 1:
			var h := minute / 60.0
			var tones := PainterSheet.tones(core, mood, DefaultSun.settings_for_time(h).elevation_degrees)
			for name: String in tones:
				if not prev.has(name):
					continue
				var d := 0.0
				var bound := NUMBER_STEP
				if tones[name] is Color:
					var a: Color = tones[name]
					var b: Color = prev[name]
					d = maxf(maxf(absf(a.r - b.r), absf(a.g - b.g)), absf(a.b - b.b))
					bound = COLOR_STEP
				else:
					d = absf(float(tones[name]) - float(prev[name]))
					if name.ends_with("-hue") or name.ends_with("-turn") or name.ends_with("-min"):
						bound = HUE_STEP
				if d / bound > worst:
					worst = d / bound
					what = "%s %s at %.2f h: %.4f" % [mood, name, h, d]
			prev = tones
		gut.p("largest step against its bound: %s (%.2f of it)" % [what, worst])
		assert_lt(worst, 1.0, what)


## The crowns' baked palette moves continuously with the clock: no shade, middle or lit tone of a
## tree's leaf row steps by more than COLOR_STEP (OKLab distance) between two clock minutes. Fey's
## dawn lit-hue sweeps past the
## point opposite its lilac leaf, where a hue turned the short way round flipped a crown's lit side
## from sky blue (#67bceb) to salmon (#ec9883) in one minute (PainterTones.lit_turn mixes the hues
## as OKLab vectors instead). Sampled over the hours where the realms' lit hues move fastest.
func test_the_crowns_colour_has_no_step() -> void:
	const COLOR_STEP := 0.06
	var core := PainterSheet.load_sheet(RenderStyle.DEFAULT_SHEET)
	var windows := {"otherworld.fey": [5.5, 7.0], "otherworld.ember": [4.0, 5.0], "summer": [4.0, 7.0]}
	var rows: Array[int] = []
	var table := PainterTreeTones.row_table()
	for species: String in table:
		if not PainterTreeSpecies.is_bush(species) and (table[species] as Dictionary).has("leaf"):
			var r := int(table[species]["leaf"])
			for v in PainterTreeTones.VARIANTS:
				rows.append(r * PainterTreeTones.VARIANTS + v)
	var lab_of := func(c: Color) -> Vector3:
		return PainterSheet.oklab_of(PainterSheet.lch_of_color(c))
	for mood: String in windows:
		var prev: Image = null
		var worst := 0.0
		var what := ""
		var h: float = windows[mood][0]
		while h <= float(windows[mood][1]):
			var el := DefaultSun.settings_for_time(h).elevation_degrees
			var pal: Image = PainterTreeTones.bake(core, mood, el)["palette"]
			if prev != null:
				for y in rows:
					for x in [0, pal.get_width() / 2, pal.get_width() - 1]:
						var a := pal.get_pixel(x, y)
						var b := prev.get_pixel(x, y)
						var d: float = (lab_of.call(a) as Vector3).distance_to(lab_of.call(b))
						if d > worst:
							worst = d
							what = "%s row %d tone %d at %.2f h: #%s -> #%s" % [
								mood, y, x, h, b.to_html(false), a.to_html(false)
							]
			prev = pal
			h += 1.0 / 60.0
		gut.p("largest crown step: %s (%.3f)" % [what, worst])
		assert_lt(worst, COLOR_STEP, what)


## Fey's valley air turns slowly through the whole day: between two clock minutes its OKLab a, b
## move by less than AIR_STEP. PainterAir shows the air's hue at nearly one strength whatever its
## amount, so a fast turn of the hue is a fast turn of the whole meadow. Straight from the night's
## mint-silver (h168) to the dusk's rose-lilac (h345) in the twenty minutes of sunrise, the hue
## swept through a blue at 0.0137 a minute and drew the largest frame of the day.
func test_feys_valley_air_turns_slowly() -> void:
	const AIR_STEP := 0.006
	var core := PainterSheet.load_sheet(RenderStyle.DEFAULT_SHEET)
	var prev := Vector3.INF
	var worst := 0.0
	var what := ""
	for minute in 24 * 60 + 1:
		var h := minute / 60.0
		var el := DefaultSun.settings_for_time(h).elevation_degrees
		var lab := PainterSheet.oklab_of(PainterSheet.tone_lch(core, "otherworld.fey", "valley-air", el))
		if prev != Vector3.INF:
			var d := Vector2(lab.y, lab.z).distance_to(Vector2(prev.y, prev.z))
			if d > worst:
				worst = d
				what = "%.2f h el %.2f: %.4f" % [h, el, d]
		prev = lab
	gut.p("largest valley-air step: %s" % what)
	assert_lt(worst, AIR_STEP, what)


## The lit step's hue turn has no side flip: a target hue moved past the point opposite the role's
## hue moves the lit colour (as OKLab a, b) by a small step, and up to 90 degrees away the chroma
## is kept whole.
func test_the_lit_turn_is_continuous_through_the_opposite_hue() -> void:
	var lab := func(t: Vector2) -> Vector2: return Vector2.from_angle(deg_to_rad(t.x)) * t.y
	var before: Vector2 = lab.call(PainterTones.lit_turn(318.0, 138.5, 0.45))
	var after: Vector2 = lab.call(PainterTones.lit_turn(318.0, 137.5, 0.45))
	assert_lt(before.distance_to(after), 0.05, "%s -> %s" % [before, after])
	assert_almost_eq(PainterTones.lit_turn(140.0, 95.0, 0.3).y, 1.0, 1e-6)
	assert_almost_eq(PainterTones.lit_turn(140.0, 50.0, 0.45).y, 1.0, 1e-6)


## The key's aim (PainterScene.key_rotation()) never steps: per clock minute it turns by at most
## MAX_TURN_DEG in each of the three clock moods, so through each hand-over the lit side of every
## crown travels round it instead of flipping. Crowns read the aim alone (no lit amount fades them
## to their shade), and the key stands at least key-min up at every minute, so a crown always shows
## a lit side and a shade side. Flat faces (structures, manner pieces, yards, props) cross the
## swinging terminator all at once, so they read the lit amount: wherever the aim turns more than
## 3 degrees a minute it is at most FLAT_LIT, and they show their shade tone.
func test_the_key_swings_and_never_flips() -> void:
	const MAX_TURN_DEG := 15.0
	const FLAT_LIT := 0.16
	var core := PainterSheet.load_sheet(RenderStyle.DEFAULT_SHEET)
	for mood: String in ["summer", "otherworld.ember", "otherworld.fey"]:
		var last := Vector3.INF
		var worst := 0.0
		var lowest := INF
		for minute in 24 * 60 + 1:
			var s := DefaultSun.settings_for_time(minute / 60.0)
			var el := s.elevation_degrees
			var base := Vector3(-deg_to_rad(el), deg_to_rad(s.azimuth_degrees), 0.0)
			var rot := PainterScene.key_rotation(
				base,
				el,
				PainterSheet.number(core, mood, "key-min", el),
				PainterSheet.number(core, mood, "moon-el", el),
				PainterSheet.number(core, mood, "key-max", el)
			)
			var dir := Basis.from_euler(rot).z
			lowest = minf(lowest, rad_to_deg(asin(dir.y)))
			if last != Vector3.INF:
				var turn := rad_to_deg(dir.angle_to(last))
				worst = maxf(worst, turn)
				if turn > 3.0:
					assert_lt(
						PainterScene.key_lit_in(core, mood, el),
						FLAT_LIT,
						"%s at %d min: flat faces are near their shade" % [mood, minute]
					)
			last = dir
		gut.p("%s: the key turns at most %.2f deg a minute, at least %.1f up" % [mood, worst, lowest])
		assert_lt(worst, MAX_TURN_DEG, mood)
		assert_gt(lowest, 8.9, "%s: the key is never lower than key-min" % mood)
	for path: String in [
		"res://painter/shaders/painter_structure.gdshader",
		"res://painter/shaders/painter_structure_manner.gdshader",
		"res://painter/shaders/painter_yard.gdshader",
		"res://painter/shaders/painter_yard_ground.gdshader",
		"res://painter/shaders/painter_prop.gdshader",
	]:
		assert_string_contains(FileAccess.get_file_as_string(path), "uniform float key_lit", path)
	var tree := "res://painter/shaders/painter_tree.gdshaderinc"
	assert_false(FileAccess.get_file_as_string(tree).contains("key_lit"), tree)
	var trees := "res://painter/trees/painter_trees.gd"
	assert_false(FileAccess.get_file_as_string(trees).contains("key_lit"), trees)


func test_outside_the_realms_the_key_follows_the_sun_to_the_top() -> void:
	var core := PainterSheet.load_sheet(RenderStyle.DEFAULT_SHEET)
	for mood: String in OTHER_MOODS:
		assert_eq(PainterSheet.number(core, mood, "key-max", 60.0), 90.0, mood)
	assert_true(PainterSheet.is_still(core, "editing"), "the editing light stays held")


func test_the_time_control_shows_on_a_realm_map() -> void:
	var open := {"style": RenderStyle.PAINTED, "sheet": "", "mood": ""}
	var manager := LevelEnvironmentManager.new()
	var seen: Array[bool] = []
	manager.painted_look_changed.connect(
		func(_state: Dictionary) -> void: seen.append(manager.has_clock(open))
	)
	var was := RenderStyle.choice
	RenderStyle.choice = RenderStyle.CHOICE_PAINTED
	manager.set("_preset", "hell")
	manager.set_look(open)
	manager.set("_preset", "ethereal")
	manager.apply_render_style()
	manager.set("_preset", "bright_editor")
	manager.apply_render_style()
	assert_eq(seen, [true, true, false], "Ember and Fey show it, the editing light hides it")
	manager.clear()
	RenderStyle.choice = was
