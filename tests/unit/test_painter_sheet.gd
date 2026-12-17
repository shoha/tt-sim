extends GutTest

## The painted look's sheet (PainterSheet, painter/sheets/core.sheet, docs/systems/painter.md): the
## shipped sheet passes its lint, the lint rejects what it must, the resolver returns a keyframe's
## own tones at its elevation, holds the ends, and blends smoothly in between.

## The largest OKLab change any role may make over one STEP_DEG of sun elevation: about one
## just-noticeable difference, so dragging the time of day never shows a jump. A keyframe pair far
## apart in color over a short span would need more and fails here.
const MAX_STEP_DELTA := 0.02
const STEP_DEG := 0.25

const _MINIMAL_KEY := (
	"sun: oklch(0.9 0.02 90); sky: oklch(0.8 0.08 238); horizon: oklch(0.9 0.04 215);"
	+ " ambient: oklch(0.9 0.04 222); haze: oklch(0.9 0.03 228); ground: var(--meadow);"
	+ " leaf: oklch(0.6 0.1 138); bark: oklch(0.5 0.07 55); stone: oklch(0.7 0.03 80);"
	+ " path: oklch(0.8 0.06 80); roof-clay: oklch(0.55 0.13 33); roof-slate: oklch(0.5 0.04 255);"
	+ " roof-shingle: oklch(0.5 0.06 45); roof-turf: oklch(0.58 0.1 135);"
	+ " roof-thatch: oklch(0.71 0.085 84); sun-energy: 1.0; ambient-energy: 0.5;"
)


func before_each() -> void:
	PainterSheet.clear_cache()


func _sheet(summer_keys: String, extra: String = "") -> String:
	var text := ":world { --meadow: oklch(0.72 0.135 131); %s }\n" % _defaults()
	text += "@mood summer { %s }\n" % summer_keys
	for mood: String in PainterSheet.MOODS:
		if mood != "summer":
			text += "@mood %s { %s }\n" % [mood, _three_keys()]
	return text + extra


## A sheet-wide default for every DEFAULT_ROLES and DEFAULT_NUMBERS entry.
func _defaults() -> String:
	var text := ""
	for role: String in PainterSheet.DEFAULT_ROLES:
		text += "%s: oklch(0.6 0.05 100); " % role
	for prop: String in PainterSheet.DEFAULT_NUMBERS:
		text += "%s: 0.5; " % prop
	return text


func _three_keys() -> String:
	return (
		"@key night -8 { %s } @key low 6 { %s } @key high 60 { %s }"
		% [_MINIMAL_KEY, _MINIMAL_KEY, _MINIMAL_KEY]
	)


func test_the_core_sheet_passes_its_lint_and_has_every_mood() -> void:
	var text := FileAccess.get_file_as_string("res://painter/sheets/core.sheet")
	var errors := PainterSheet.lint(PainterSheet.parse(text))
	assert_eq(errors, PackedStringArray(), "core.sheet lints clean")
	var sheet := PainterSheet.load_sheet("core")
	for mood: String in PainterSheet.MOODS:
		assert_true(sheet.has(mood), "core.sheet has %s" % mood)
		var names: Array = (sheet[mood] as Array).map(func(f: Dictionary) -> String: return f["name"])
		if PainterSheet.is_still(sheet, mood):
			assert_eq(names, ["high"], "%s, enclosed or held, has one keyframe" % mood)
			continue
		for key_name: String in PainterSheet.REQUIRED_KEYS:
			assert_has(names, key_name, "%s has the %s keyframe" % [mood, key_name])


## An enclosed mood is a declared kind: `enclosed: 1` in its :world, exactly one `high` keyframe.
func test_an_enclosed_mood_takes_one_high_keyframe() -> void:
	var one := ":world { enclosed: 1; } @key high 50 { %s }" % _MINIMAL_KEY
	var errors := PainterSheet.lint(PainterSheet.parse(_sheet(one)))
	assert_eq(errors, PackedStringArray(), "one high keyframe lints clean")
	var three := ":world { enclosed: 1; } " + _three_keys()
	errors = PainterSheet.lint(PainterSheet.parse(_sheet(three)))
	assert_true(
		Array(errors).has("summer: an enclosed or held mood has one keyframe, high"),
		"three are refused"
	)
	var held := ":world { held: 1; } " + _three_keys()
	errors = PainterSheet.lint(PainterSheet.parse(_sheet(held)))
	assert_true(
		Array(errors).has("summer: an enclosed or held mood has one keyframe, high"),
		"a held mood takes one too"
	)
	errors = PainterSheet.lint(PainterSheet.parse(_sheet("@key high 50 { %s }" % _MINIMAL_KEY)))
	assert_true(Array(errors).has("summer: missing keyframe night"), "an open-sky mood needs three")


## The moods of core.sheet that follow the clock: every mood but the enclosed and held ones.
func _open_sky(sheet: Dictionary) -> Array[String]:
	var out: Array[String] = []
	for mood: String in PainterSheet.MOODS:
		if not PainterSheet.is_still(sheet, mood):
			out.append(mood)
	return out


## Every mood's key stands at least 9 degrees up by day (dusk 13, against a barcode of long trunk
## shadows; the overcast grimdark 22, so its low sun's shadows stay as short and quiet as the
## day's) and comes from a moon 35 degrees up by night, at every sun.
func test_the_core_sheet_raises_the_key_and_lights_the_night_from_a_moon() -> void:
	var core := PainterSheet.load_sheet("core")
	var key_min := {"dusk": 13.0, "grimdark": 22.0}
	assert_eq(_open_sky(core).size(), 7, "the five open-sky moods and the two realms")
	for mood: String in _open_sky(core):
		for elevation: float in [-8.0, -0.5, 2.0, 3.8, 30.0]:
			var want: float = key_min.get(mood, 9.0)
			assert_eq(PainterSheet.number(core, mood, "key-min", elevation), want, mood)
			assert_eq(PainterSheet.number(core, mood, "moon-el", elevation), 35.0, mood)


## Where the lit amount is 0 (PainterScene.key_lit(), the horizon) the board shows the shade
## tones, mostly the blue keyframe's: the ground's shade there is darker than the low sun's and
## blue (a darker violet-blue than dusk's), one way from dusk to night.
func test_the_blue_keyframes_sit_in_the_blue_hour_and_darken_the_shade() -> void:
	var core := PainterSheet.load_sheet("core")
	for mood: String in ["summer", "dusk"]:
		var names: Array = (core[mood] as Array).map(func(f: Dictionary) -> String: return f["name"])
		assert_has(names, "blue", mood)
		var low: Color = PainterTones.ramp(core, mood, "ground", 4.0, "ground-")[0]
		var blue: Color = PainterTones.ramp(core, mood, "ground", 0.0, "ground-")[0]
		assert_lt(blue.get_luminance(), low.get_luminance(), "%s: a darker shade than dusk's" % mood)
		assert_gt(blue.b, blue.g, "%s: the blue hour's shade is blue" % mood)
		assert_lt(PainterScene.key_lit(-0.25), 0.01, "the hold is at the blue key")


## Under the moon each mood's moonlit ground stays a night value: its lit step no more than a
## small lift over the role (a lift of 0.14 reads as a pale mint day), and a moon bright enough to
## light a token (sun-energy at least 0.75).
func test_every_night_key_keeps_the_moonlit_ground_a_night_value() -> void:
	var core := PainterSheet.load_sheet("core")
	for mood: String in _open_sky(core):
		for prefix: String in ["ground-", "grass-"]:
			var lift := PainterSheet.number(core, mood, prefix + "lit-lift", -8.0)
			assert_lte(lift, 0.08, "%s %slit-lift at night" % [mood, prefix])
		assert_gte(PainterSheet.number(core, mood, "sun-energy", -8.0), 0.75, mood)


func test_a_default_comes_from_the_keyframe_then_the_mood_then_the_sheet() -> void:
	var keys := _three_keys().replace(
		"@key high 60 { ", "@key high 60 { keep-grass: 0.9; floor: oklch(0.3 0.05 100); "
	)
	var mood_world := ":world { keep-flower: 0.2; } "
	var text := _sheet(keys).replace("@mood summer { ", "@mood summer { " + mood_world)
	var parsed := PainterSheet.parse(text)
	assert_eq(PainterSheet.lint(parsed), PackedStringArray())
	var sheet := PainterSheet.compile(parsed)
	assert_almost_eq(PainterSheet.number(sheet, "summer", "keep-grass", 60.0), 0.9, 1e-6)
	assert_almost_eq(PainterSheet.number(sheet, "summer", "keep-grass", -8.0), 0.5, 1e-6)
	assert_almost_eq(PainterSheet.number(sheet, "summer", "keep-flower", -8.0), 0.2, 1e-6)
	assert_almost_eq(PainterSheet.tone_lch(sheet, "summer", "floor", 60.0).x, 0.3, 1e-6)
	assert_almost_eq(PainterSheet.tone_lch(sheet, "dusk", "floor", 60.0).x, 0.6, 1e-6)


func test_the_lint_rejects_an_unknown_or_missing_default() -> void:
	var text := _sheet(_three_keys()).replace("keep-grass: 0.5;", "keep-grass: 0.5; keep-moss: 1;")
	var errors := PainterSheet.lint(PainterSheet.parse(text))
	assert_true(Array(errors).has(":world: unknown default keep-moss"))
	errors = PainterSheet.lint(PainterSheet.parse(_sheet(_three_keys()).replace("cut: 0.5;", "")))
	assert_true(Array(errors).any(func(e: String) -> bool: return e.ends_with("missing cut")))


func test_a_minimal_sheet_lints_clean() -> void:
	assert_eq(PainterSheet.lint(PainterSheet.parse(_sheet(_three_keys()))), PackedStringArray())


func test_the_lint_rejects_an_unknown_role() -> void:
	var keys := _three_keys().replace("sun-energy: 1.0;", "sun-energy: 1.0; glitter: 2;")
	var errors := PainterSheet.lint(PainterSheet.parse(_sheet(keys)))
	assert_true(Array(errors).any(func(e: String) -> bool: return e.contains("unknown role glitter")))


func test_the_lint_rejects_an_unknown_mood() -> void:
	var extra := "@mood spring { @key high 30 { %s } }" % _MINIMAL_KEY
	var errors := PainterSheet.lint(PainterSheet.parse(_sheet(_three_keys(), extra)))
	assert_true(Array(errors).any(func(e: String) -> bool: return e.contains("unknown mood: spring")))


## A minimal sheet whose `otherworld` moods come from one family with two tints, `tints` the tint
## blocks' text.
func _family_sheet(tints: String) -> String:
	var text := ""
	for mood: String in PainterSheet.MOODS:
		if not mood.begins_with("otherworld" + PainterSheet.TINT_MARK):
			text += "@mood %s { %s }\n" % [mood, _three_keys()]
	var family := "@mood otherworld { :world { held: 1; } @key high 40 { %s } %s }\n"
	text += family % [_MINIMAL_KEY, tints]
	return ":world { --meadow: oklch(0.72 0.135 131); %s }\n" % _defaults() + text


func test_a_tint_is_a_member_mood_that_overrides_the_family() -> void:
	var tints := (
		"@tint ember { :world { sun: oklch(0.8 0.17 42); keep-grass: 0.1; } }"
		+ " @tint fey { :world { --meadow: oklch(0.8 0.1 165); }"
		+ " @key high { ambient-energy: 0.9; } }"
	)
	var parsed := PainterSheet.parse(_family_sheet(tints))
	assert_eq(PainterSheet.lint(parsed), PackedStringArray(), "a family of two tints lints clean")
	var sheet := PainterSheet.compile(parsed)
	assert_false(sheet.has("otherworld"), "the family itself is no mood")
	var ember := "otherworld.ember"
	var fey := "otherworld.fey"
	assert_true(PainterSheet.is_still(sheet, ember), "a member keeps the family's held light")
	var sun := PainterSheet.tone_lch(sheet, ember, "sun", 40.0)
	assert_almost_eq(sun, Vector3(0.8, 0.17, 42.0), Vector3.ONE * 1e-5, "the tint beats the key")
	assert_almost_eq(PainterSheet.number(sheet, ember, "keep-grass", 40.0), 0.1, 1e-6)
	assert_almost_eq(PainterSheet.tone_lch(sheet, fey, "sun", 40.0).y, 0.02, 1e-6, "family's sun")
	assert_almost_eq(PainterSheet.tone_lch(sheet, fey, "ground", 40.0).z, 165.0, 1e-4, "own token")
	assert_almost_eq(PainterSheet.number(sheet, fey, "ambient-energy", 40.0), 0.9, 1e-6)
	assert_almost_eq(PainterSheet.number(sheet, ember, "ambient-energy", 40.0), 0.5, 1e-6)


func test_the_lint_rejects_an_unknown_tint_property_or_key() -> void:
	var tints := (
		"@tint ember { :world { glitter: 2; } @key low { sun-energy: 1; } }"
		+ " @tint fey { @key high { sparkle: 1; } } @tint brimstone { }"
	)
	var errors := Array(PainterSheet.lint(PainterSheet.parse(_family_sheet(tints))))
	assert_has(errors, "otherworld.ember: the tint sets unknown property glitter")
	assert_has(errors, "otherworld.ember: the tint sets keyframe low the family lacks")
	assert_has(errors, "otherworld.fey.high: the tint sets unknown property sparkle")
	assert_has(errors, "unknown tint: otherworld.brimstone")
	var one := PainterSheet.lint(PainterSheet.parse(_family_sheet("@tint ember { }")))
	assert_has(Array(one), "missing mood: otherworld.fey", "a missing tint is a missing mood")


func test_the_lint_rejects_a_missing_keyframe() -> void:
	var keys := "@key low 6 { %s } @key high 60 { %s }" % [_MINIMAL_KEY, _MINIMAL_KEY]
	var errors := PainterSheet.lint(PainterSheet.parse(_sheet(keys)))
	assert_true(
		Array(errors).any(func(e: String) -> bool: return e == "summer: missing keyframe night")
	)
	assert_false(
		Array(errors).any(func(e: String) -> bool: return e.begins_with("dusk:")),
		"dusk has all three"
	)


func test_the_lint_rejects_a_missing_role_mood_and_misordered_keys() -> void:
	var keys := _three_keys().replace("stone: oklch(0.7 0.03 80);", "").replace("low 6", "low 80")
	var errors := PainterSheet.lint(PainterSheet.parse(_sheet(keys)))
	assert_true(Array(errors).any(func(e: String) -> bool: return e.contains("missing role stone")))
	assert_true(Array(errors).any(func(e: String) -> bool: return e.contains("is not above")))
	var no_winter := _sheet(_three_keys()).replace("@mood winter", "@mood spring")
	errors = PainterSheet.lint(PainterSheet.parse(no_winter))
	assert_true(Array(errors).has("missing mood: winter"))


func test_a_keyframe_resolves_to_its_own_tones_and_the_ends_hold() -> void:
	var sheet := PainterSheet.load_sheet("core")
	var frames: Array = sheet["summer"]
	for frame: Dictionary in frames:
		var at: float = frame["elevation"]
		var want: Vector3 = frame["lch"]["sun"]
		assert_almost_eq(PainterSheet.tone_lch(sheet, "summer", "sun", at), want, Vector3.ONE * 1e-5)
	var night: Vector3 = frames[0]["lch"]["ambient"]
	var high: Vector3 = frames[frames.size() - 1]["lch"]["ambient"]
	var tiny := Vector3.ONE * 1e-5
	assert_almost_eq(PainterSheet.tone_lch(sheet, "summer", "ambient", -60.0), night, tiny)
	assert_almost_eq(PainterSheet.tone_lch(sheet, "summer", "ambient", 89.0), high, tiny)
	var dusk_a := PainterSheet.tone(sheet, "dusk", "sun", 70.0)
	var dusk_b := PainterSheet.tone(sheet, "dusk", "sun", 24.0)
	assert_true(dusk_a.is_equal_approx(dusk_b), "a mood holds its high keyframe above it")


func test_tones_change_smoothly_across_the_sun_elevation() -> void:
	var sheet := PainterSheet.load_sheet("core")
	var worst := 0.0
	var worst_at := ""
	for mood: String in PainterSheet.MOODS:
		for role: String in PainterSheet.COLOR_ROLES:
			var last := PainterSheet.oklab_of(PainterSheet.tone_lch(sheet, mood, role, -20.0))
			var e := -20.0 + STEP_DEG
			while e <= 90.0:
				var now := PainterSheet.oklab_of(PainterSheet.tone_lch(sheet, mood, role, e))
				# The blue hour's cross-fade (the blue key at the horizon to the dusk key at
				# PainterScene.SUN_FADE, half an hour of DefaultSun) is faster than this guard by
				# design; test_painter_scene's scrub test bounds what the board shows there per step.
				var in_cross_fade := e > 0.0 and e - STEP_DEG < PainterScene.SUN_FADE
				var delta := 0.0 if in_cross_fade else now.distance_to(last)
				if delta > worst:
					worst = delta
					worst_at = "%s %s at %.2f" % [mood, role, e]
				last = now
				e += STEP_DEG
		for prop: String in PainterSheet.NUMBER_PROPS:
			var a := PainterSheet.number(sheet, mood, prop, 5.0)
			var b := PainterSheet.number(sheet, mood, prop, 5.0 + STEP_DEG)
			assert_lt(absf(b - a), 0.05, "%s %s moves smoothly" % [mood, prop])
	gut.p("largest step: %.4f OKLab (%s)" % [worst, worst_at])
	assert_lt(
		worst,
		MAX_STEP_DELTA,
		"no jump over %s per %s degrees (worst: %s)" % [MAX_STEP_DELTA, STEP_DEG, worst_at]
	)


func test_hue_blends_the_short_way_and_gray_takes_the_other_hue() -> void:
	var a := Vector3(0.7, 0.1, 350.0)
	var b := Vector3(0.7, 0.1, 30.0)
	assert_almost_eq(PainterSheet.lerp_lch(a, b, 0.5).z, 10.0, 1e-4)
	var gray := Vector3(0.7, 0.0, 200.0)
	assert_almost_eq(PainterSheet.lerp_lch(gray, b, 0.5).z, 30.0, 1e-4)


func test_colors_parse_and_round_trip() -> void:
	var lch := PainterSheet.parse_color("oklch(72% 0.135 131)")
	assert_almost_eq(lch, Vector3(0.72, 0.135, 131.0), Vector3.ONE * 1e-5)
	var color := PainterSheet.color_of_lch(lch)
	var back := PainterSheet.lch_of_color(color)
	assert_almost_eq(back.x, 0.72, 0.005)
	assert_almost_eq(back.z, 131.0, 1.0)
	assert_eq(PainterSheet.parse_color("blue").x, -1.0, "not a color")
	assert_almost_eq(PainterSheet.parse_color("#ffffff").x, 1.0, 1e-3)
