extends GutTest

## The Otherworld realms follow the clock (docs/systems/painter.md "Families and tints"): each
## realm resolves the five keyframes of a day, neither holds its light still, the time control
## shows on a realm map, Ember's key keeps to the lower sky (key-max), and every other mood
## resolves exactly the tones it did before the realms took the clock (DIGESTS, one md5 per mood
## of its tones at ELEVATIONS, key-max left out: the sheet's no-change default for it is new).

const REALMS: Array[String] = ["otherworld.ember", "otherworld.fey"]
const DAY: Array[String] = ["night", "blue", "dusk", "low", "high"]
const ELEVATIONS: Array[float] = [
	-10.0, -8.0, -4.0, -0.5, 0.0, 0.6, 1.25, 3.0, 6.0, 9.0, 16.0, 24.0, 40.0, 58.0, 60.0, 70.0
]
## Taken from the sheet as it stood before the realms took the clock.
const DIGESTS := {
	"autumn": "519ebf147c7885acf0d969251b3164d1",
	"dusk": "34427d24579cde1dc1cf5a8cc0798dd3",
	"editing": "604094e61faec59aa51311ed95b1adf6",
	"enclosed_provisional": "acaa1dca5e6fc19c0d4d7218682c66aa",
	"grimdark": "5cb0529a6f245f5bd2abfbfba5f2477d",
	"summer": "66555219464e8eeec167b1de225062c9",
	"winter": "3debbabcafb46fc4fb37e0365859c35d",
}


## The md5 of every resolved tone and number of [param mood] at ELEVATIONS but key-max.
static func digest(compiled: Dictionary, mood: String) -> String:
	var s := ""
	for e: float in ELEVATIONS:
		var tones := PainterSheet.tones(compiled, mood, e)
		var names: Array = tones.keys()
		names.sort()
		for name: String in names:
			if name == "key-max":
				continue
			s += "%s=%s;" % [name, str(tones[name])]
	return s.md5_text()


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


## Wherever the key changes side in one step (PainterScene.key_rotation()), nothing shows its light:
## the lit amount is 0, and every painted surface that steps by the key reads that amount
## (key_lit), so buildings and crowns go to their shade through the blue hour as the ground does.
func test_the_key_changes_side_only_where_nothing_shows_it() -> void:
	var core := PainterSheet.load_sheet(RenderStyle.DEFAULT_SHEET)
	for mood: String in ["summer", "otherworld.ember", "otherworld.fey"]:
		var last := Vector3.INF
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
			if last != Vector3.INF and rad_to_deg(dir.angle_to(last)) > 3.0:
				assert_eq(PainterScene.key_lit_in(core, mood, el), 0.0, "%s at %d min" % [mood, minute])
			last = dir
	for path: String in [
		"res://painter/shaders/painter_structure.gdshader",
		"res://painter/shaders/painter_structure_manner.gdshader",
		"res://painter/shaders/painter_yard.gdshader",
		"res://painter/shaders/painter_yard_ground.gdshader",
		"res://painter/shaders/painter_prop.gdshader",
		"res://painter/shaders/painter_tree.gdshaderinc",
	]:
		assert_string_contains(FileAccess.get_file_as_string(path), "uniform float key_lit", path)


func test_every_other_mood_resolves_as_before() -> void:
	var core := PainterSheet.load_sheet(RenderStyle.DEFAULT_SHEET)
	for mood: String in DIGESTS:
		assert_eq(digest(core, mood), DIGESTS[mood], "%s is unchanged" % mood)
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
