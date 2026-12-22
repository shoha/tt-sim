extends GutTest

## The painted look's scene host through LevelEnvironmentManager (PainterScene, docs/systems/
## painter.md): Painted takes the sun's color and energy, the sky, the ambient light, the tonemap,
## glow and SSAO from the sheet and keeps the level's sun direction; it follows the sun and the
## preset; and leaving it restores every Environment and DirectionalLight3D property exactly.

var _root: Node3D = null


func before_each() -> void:
	_root = Node3D.new()


func after_each() -> void:
	_root.free()


func _manager(preset: String = "outdoor_day", elevation: float = 50.0) -> LevelEnvironmentManager:
	var level := LevelData.new()
	level.environment_preset = preset
	level.visual_settings.sun.mode = "on"
	level.visual_settings.sun.elevation_degrees = elevation
	level.visual_settings.sun.azimuth_degrees = 120.0
	var manager := LevelEnvironmentManager.new()
	manager.apply_level_environment(level, _root)
	return manager


## Every stored property of `target` (what a save would write), by name.
static func _props(target: Object) -> Dictionary:
	var out := {}
	for prop: Dictionary in target.get_property_list():
		if int(prop["usage"]) & PROPERTY_USAGE_STORAGE:
			out[prop["name"]] = target.get(prop["name"])
	return out


func test_painted_takes_the_light_from_the_sheet_and_keeps_the_suns_direction() -> void:
	var manager := _manager()
	var sun := manager.get_sun_light()
	var expected_dir := DefaultSun.settings_for_time(12.0)
	expected_dir.mode = "on"
	expected_dir.elevation_degrees = 50.0
	expected_dir.azimuth_degrees = 120.0
	var env := manager.get_world_environment().environment
	var sheet := PainterSheet.load_sheet("core")
	assert_eq(env.tonemap_mode, Environment.TONE_MAPPER_LINEAR)
	assert_eq(env.tonemap_exposure, 1.0)
	assert_false(env.glow_enabled)
	assert_false(env.ssao_enabled)
	assert_eq(env.background_mode, Environment.BG_SKY)
	assert_true(
		env.sky.sky_material.has_meta(EyeSky.PAINTED_LOOK_SKY_META), "the painted sky is on"
	)
	var ambient := PainterSheet.tone(sheet, "summer", "ambient", 50.0)
	assert_true(env.ambient_light_color.is_equal_approx(ambient))
	assert_true(sun.light_color.is_equal_approx(PainterSheet.tone(sheet, "summer", "sun", 50.0)))
	assert_almost_eq(
		sun.light_energy, PainterSheet.number(sheet, "summer", "sun-energy", 50.0), 1e-5
	)
	assert_eq(sun.shadow_blur, PainterScene.SHADOW_BLUR)
	assert_almost_eq(sun.rotation_degrees.x, -50.0, 1e-3, "the level's sun elevation stays")
	assert_almost_eq(sun.rotation_degrees.y, 120.0, 1e-3, "the level's sun azimuth stays")
	assert_eq(manager.get_render_style()["mood"], "summer")


## The key's aim is the level's sun unless a sheet sets key-min or moon-el.
func test_the_key_is_raised_at_a_low_sun_and_turned_to_the_moon_at_night() -> void:
	# Down to SWING_FROM the key is the raised sun, from SWING_TO it is the moon, and between them
	# it swings round the sky (half way: a quarter turn, half way up from key-min to moon-el).
	var dusk := Vector3(0.0, deg_to_rad(210.0), 0.0)
	var last_sun := PainterScene.key_rotation(dusk, PainterScene.SWING_FROM, 9.0, 35.0)
	assert_almost_eq(last_sun.x, deg_to_rad(-9.0), 1e-5, "at the swing's start: the raised sun")
	assert_almost_eq(last_sun.y, dusk.y, 1e-5, "on the sun's azimuth")
	var mid_el := (PainterScene.SWING_FROM + PainterScene.SWING_TO) * 0.5
	var mid := PainterScene.key_rotation(dusk, mid_el, 9.0, 35.0)
	assert_almost_eq(mid.x, deg_to_rad(-22.0), 1e-4, "half way up")
	assert_almost_eq(mid.y, deg_to_rad(300.0), 1e-4, "a quarter turn round")
	var first_moon := PainterScene.key_rotation(dusk, PainterScene.SWING_TO, 9.0, 35.0)
	assert_almost_eq(first_moon.x, deg_to_rad(-35.0), 1e-5, "at the swing's end: the moon")
	assert_almost_eq(first_moon.y, deg_to_rad(30.0), 1e-5, "on the far side of the sky")
	var sun := Vector3(deg_to_rad(-3.8), deg_to_rad(203.0), 0.0)
	assert_eq(PainterScene.key_rotation(sun, 3.8, 0.0, 0.0), sun, "off: the level's sun")
	var raised := PainterScene.key_rotation(sun, 3.8, 9.0, 35.0)
	assert_almost_eq(raised.x, deg_to_rad(-9.0), 1e-5, "raised to key-min")
	assert_almost_eq(raised.y, sun.y, 1e-5, "same azimuth")
	var high := Vector3(deg_to_rad(-48.0), 1.0, 0.0)
	assert_eq(PainterScene.key_rotation(high, 48.0, 9.0, 35.0), high, "a high sun stays")
	var capped := PainterScene.key_rotation(high, 48.0, 9.0, 35.0, 24.0)
	assert_almost_eq(capped.x, deg_to_rad(-24.0), 1e-5, "held down to key-max")
	assert_almost_eq(capped.y, high.y, 1e-5, "on the sun's azimuth")
	var night := Vector3(deg_to_rad(7.5), deg_to_rad(270.0), 0.0)
	assert_eq(PainterScene.key_rotation(night, -7.5, 9.0, 0.0), night, "no moon: the sun below")
	var moon := PainterScene.key_rotation(night, -7.5, 9.0, 35.0)
	assert_almost_eq(moon.x, deg_to_rad(-35.0), 1e-5, "the moon stands at moon-el")
	assert_almost_eq(moon.y, deg_to_rad(90.0), 1e-5, "on the far side of the sky")


## Scrubbing the time of day across sunset and sunrise in small steps, under every mood: nothing
## the board shows steps. The lit amount, the key's energy and its shadows fade; the key's
## direction turns by at most MAX_SWING_DEG a step (its swing, about 13.5 degrees a minute) and by
## at most MAX_TURN_DEG while its shadows show (over half opacity: the painted cast step at
## attenuation 0.3 to 0.5 draws a fainter one as none), so no cast shadow is seen sweeping (a key
## that jumps 136 degrees at the horizon flips every crown's lit side in one frame).
func test_scrubbing_the_time_across_the_horizon_never_jumps_the_key() -> void:
	const STEP_H := 0.05
	const MAX_TURN_DEG := 6.0
	const MAX_SWING_DEG := 45.0
	const MAX_ENERGY := 0.08
	const MAX_LIT := 0.16
	const MAX_SHADOW := 0.45
	for preset: String in ["outdoor_day", "outdoor_sunset", "outdoor_overcast", "arctic", "desert"]:
		var manager := _manager(preset)
		var sun := manager.get_sun_light()
		for span: Vector2 in [Vector2(17.0, 21.5), Vector2(2.5, 8.0)]:
			var worst := Vector4.ZERO
			var last := {}
			var low := INF
			for i in int(roundf((span.y - span.x) / STEP_H)) + 1:
				var settings := DefaultSun.settings_for_time(span.x + i * STEP_H)
				manager.apply_sun_settings(settings)
				var now := {
					"dir": Basis.from_euler(sun.rotation).z,
					"energy": sun.light_energy,
					"shadow": sun.shadow_opacity,
					"lit": PainterScene.key_lit(settings.elevation_degrees),
				}
				if settings.elevation_degrees > 0.0:
					low = minf(low, rad_to_deg(asin((now["dir"] as Vector3).y)))
				if not last.is_empty():
					var shadows: bool = maxf(now["shadow"], last["shadow"]) > 0.5
					var turn := rad_to_deg((now["dir"] as Vector3).angle_to(last["dir"]))
					assert_lt(turn, MAX_SWING_DEG, "%s at %.2f h" % [preset, span.x + i * STEP_H])
					worst.x = maxf(worst.x, turn if shadows else 0.0)
					worst.y = maxf(worst.y, absf(now["energy"] - last["energy"]))
					worst.z = maxf(worst.z, absf(now["lit"] - last["lit"]))
					worst.w = maxf(worst.w, absf(now["shadow"] - last["shadow"]))
				last = now
			var what := (
				"%s %s: worst step %.2f deg with shadows, %.3f energy, %.3f lit, %.3f shadow"
				% [preset, span, worst.x, worst.y, worst.z, worst.w]
			)
			gut.p(what)
			assert_lt(worst.x, MAX_TURN_DEG, what)
			assert_lt(worst.y, MAX_ENERGY, what)
			assert_lt(worst.z, MAX_LIT, what)
			assert_lt(worst.w, MAX_SHADOW, what)
			assert_gt(low, 8.9, "%s: the key never stands under key-min while the sun is up" % what)
		manager.clear()


## What the painted ground shows across sunset and sunrise, in DefaultSun steps under every mood:
## its lit planes (the shade mixed toward the lit tone by the lit amount) and its shade move by no
## more than MAX_TONE (OKLab) a step, and after the dusk key (19:30) the meadow never shows a
## green (between a gold dusk key and a blue key the hue must not take the short way round the
## wheel, or 19:30 reads as a green afternoon with teal shadows), but in Fey, whose meadow is mint.
## MAX_TONE allows the half-hour cross-fade into the blue hour (the whole lit-to-shade contrast,
## up to about 0.45, over ten steps of a smoothstep: 0.085 to 0.12 measured) and fails a step of a
## third of that contrast or more.
func test_scrubbing_the_time_moves_the_ground_one_way_with_no_step() -> void:
	const STEP_H := 0.05
	const MAX_TONE := 0.14
	const GREEN := Vector2(120.0, 190.0)
	var core := PainterSheet.load_sheet("core")
	for mood: String in PainterSheet.MOODS:
		for span: Vector2 in [Vector2(17.0, 21.5), Vector2(2.5, 8.0)]:
			var worst := Vector2.ZERO
			var green := ""
			var last := {}
			for i in int(roundf((span.y - span.x) / STEP_H)) + 1:
				var hour_el := DefaultSun.settings_for_time(span.x + i * STEP_H).elevation_degrees
				# What every reader takes: an enclosed or held mood holds its key's elevation.
				var el := PainterSheet.clock_elevation(core, mood, hour_el)
				var now := {}
				for role: String in ["ground", "grass"]:
					var ramp := PainterTones.ramp(core, mood, role, el, role + "-")
					var lit := PainterSheet.oklab_of(PainterSheet.lch_of_color(ramp[2]))
					var shd := PainterSheet.oklab_of(PainterSheet.lch_of_color(ramp[0]))
					var shown := shd.lerp(lit, PainterScene.key_lit_in(core, mood, el))
					now[role] = [shown, shd]
					var hue := fposmod(rad_to_deg(atan2(shown.z, shown.y)), 360.0)
					var chroma := Vector2(shown.y, shown.z).length()
					var after_dusk := el < PainterScene.SUN_FADE and el > -6.0
					# Grimdark has no meadow green to lose; Fey's meadow is mint at every hour (one of its
					# three anchor colors), its night blue kept in the shade and the sky.
					var exempt := mood == "grimdark" or mood == "otherworld.fey"
					if not exempt and after_dusk and chroma > 0.05:
						if hue > GREEN.x and hue < GREEN.y and green == "":
							green = "%s at %.2f deg: hue %.0f chroma %.3f" % [role, el, hue, chroma]
					if not last.is_empty():
						worst.x = maxf(worst.x, (shown as Vector3).distance_to(last[role][0]))
						worst.y = maxf(worst.y, (shd as Vector3).distance_to(last[role][1]))
				last = now
			var what := "%s %s: worst step %.3f lit, %.3f shade" % [mood, span, worst.x, worst.y]
			gut.p(what)
			assert_lt(worst.x, MAX_TONE, what)
			assert_lt(worst.y, MAX_TONE, what)
			assert_eq(green, "", "%s %s: no green meadow after the dusk key" % [mood, span])


## The blue hour's lit amount: 1 by day and night, 0 across a hold that holds the key's change of
## side, one way down and one way up, the whole of it inside about an hour of DefaultSun and clear
## of 18.5 h and 23 h; a sheet that does not aim the key has none.
func test_the_blue_hour_fades_the_lit_amount_through_zero() -> void:
	assert_eq(PainterScene.key_lit(30.0), 1.0, "day")
	assert_eq(PainterScene.key_lit(-8.0), 1.0, "night")
	assert_eq(PainterScene.key_lit(0.0), 0.0, "the horizon is in the hold")
	assert_eq(PainterScene.key_lit(PainterScene.KEY_SWITCH + 0.01), 0.0, "held before the switch")
	assert_eq(PainterScene.key_lit(PainterScene.KEY_SWITCH - 0.01), 0.0, "and after it")
	var last := 1.0
	for i in 101:
		var lit := PainterScene.key_lit(2.0 - i * 0.02)
		assert_true(lit <= last + 1e-6, "falls only, toward the hold (%.2f)" % (2.0 - i * 0.02))
		last = lit
	for i in 101:
		var lit := PainterScene.key_lit(-0.2 - i * 0.02)
		assert_true(lit >= last - 1e-6, "rises only, past the hold (%.2f)" % (-0.2 - i * 0.02))
		last = lit
	var span := PainterScene.SUN_FADE + PainterScene.BLUE_HOLD + PainterScene.MOON_FADE
	assert_true(span <= 3.0, "about an hour of DefaultSun (2.5 degrees an hour): %.2f deg" % span)
	for h: float in [18.5, 23.0, 1.0, 7.0]:
		var el := DefaultSun.settings_for_time(h).elevation_degrees
		assert_eq(PainterScene.key_lit(el), 1.0, "%.1f h (%.2f deg) stands outside it" % [h, el])
	assert_eq(
		PainterScene.key_lit_in({}, "summer", 0.0), 1.0, "no key-min or moon-el: no blue hour"
	)
	var core := PainterSheet.load_sheet("core")
	assert_eq(PainterScene.key_lit_in(core, "summer", 0.0), 0.0, "core aims the key")
	assert_almost_eq(PainterScene.key_shadow(0.0), 0.0, 1e-6, "no shadows in the hold")
	assert_almost_eq(PainterScene.key_shadow(PainterScene.KEY_SHADOW), 1.0, 1e-6, "back by then")


## Flat faces fade with the ground through the blue hour: a roof plane or wall would cross the
## swinging key's terminator all at once, so structures, manner pieces, yards and props take the
## lit amount as key_lit (0 at the horizon, 1 by day), while tree crowns read the aim alone.
func test_flat_faces_fade_through_the_blue_hour_and_crowns_do_not() -> void:
	var sheet := PainterSheet.load_sheet("core")
	for el: float in [0.0, 30.0]:
		var want := PainterScene.key_lit_in(sheet, "summer", el)
		var buildings := PainterBuildings.new()
		buildings.applied = {"sheet": "core", "mood": "summer", "elevation": el}
		var plain := "res://painter/shaders/painter_structure.gdshader"
		for path: String in [PainterMannerHost.SHADER, plain]:
			var material := ShaderMaterial.new()
			material.shader = load(path) as Shader
			buildings._tone(material, PainterBuildings.kind_of("roof_tile"), sheet)
			assert_eq(
				material.get_shader_parameter(&"key_lit"), want, "%s at %.0f deg" % [path, el]
			)
		var village := PainterVillage.new()
		village.applied = {"sheet": "core", "mood": "summer", "elevation": el}
		var prop := ShaderMaterial.new()
		prop.shader = load(PainterVillage.PROP_SHADER) as Shader
		village._tone_prop(prop, sheet)
		assert_eq(prop.get_shader_parameter(&"key_lit"), want, "a prop at %.0f deg" % el)
	assert_eq(PainterScene.key_lit_in(sheet, "summer", 0.0), 0.0, "the horizon is in the hold")
	var tree := FileAccess.get_file_as_string("res://painter/shaders/painter_tree.gdshaderinc")
	assert_false(tree.contains("key_lit"), "crowns read the key's aim alone")


func test_a_level_apply_marks_its_world_stale_for_the_warm_up() -> void:
	# PainterWarmup's pipelines belong to a world: the first Painted check after a level's apply asks
	# for a run over the new one (a headless run never reaches it, so the flag stays set here).
	var manager := LevelEnvironmentManager.new()
	assert_false(manager._world_stale, "nothing applied yet")
	manager.apply_level_environment(LevelData.new(), _root)
	assert_true(manager._world_stale, "the level's world is new")


## The valley air's tone and strength come from the sheet by the sun's height (every mood
## resolves both), the air is never gray, and its height fog fits the ground's spread.
func test_valley_air_follows_the_sheet_by_the_hour() -> void:
	var sheet := PainterSheet.load_sheet("core")
	for mood in PainterSheet.MOODS:
		for elevation: float in [-10.0, 0.0, 3.0, 20.0, 60.0]:
			var at := "%s at %s" % [mood, elevation]
			var amount := PainterScene.valley_air_amount(sheet, mood, elevation)
			assert_between(amount, 0.0, PainterScene.VALLEY_MAX_AMOUNT, at)
			var color := PainterScene.valley_air_color(sheet, mood, elevation)
			assert_gt(PainterSheet.lch_of_color(color).y, PainterScene.VALLEY_MIN_CHROMA - 0.01, at)
	var hour := func(h: float) -> float: return DefaultSun.settings_for_time(h).elevation_degrees
	var early: float = hour.call(7.0)
	var morning := PainterSheet.lch_of_color(PainterScene.valley_air_color(sheet, "summer", early))
	var afternoon := PainterSheet.lch_of_color(
		PainterScene.valley_air_color(sheet, "summer", hour.call(15.0))
	)
	var dusk := PainterSheet.lch_of_color(PainterScene.valley_air_color(sheet, "summer", 1.25))
	var night := PainterSheet.lch_of_color(PainterScene.valley_air_color(sheet, "summer", -10.0))
	assert_between(morning.z, 50.0, 110.0, "a warm cream morning")
	assert_between(afternoon.z, 60.0, 120.0, "a light gold afternoon")
	assert_between(dusk.z, 270.0, 320.0, "a blue-violet dusk")
	assert_between(night.z, 220.0, 290.0, "a cool blue night")
	var thick := PainterScene.valley_air_amount(sheet, "summer", hour.call(7.0))
	assert_gt(thick, PainterScene.valley_air_amount(sheet, "summer", hour.call(15.0)), "morning")
	assert_lt(PainterScene.valley_air_amount(sheet, "summer", -10.0), 0.15, "a faint night")
	var fog := PainterScene.valley_fog(0.3, Vector2(0.0, 10.0))
	assert_almost_eq(fog.x, 10.0 * PainterScene.VALLEY_TOP, 1e-5, "the top")
	assert_almost_eq(1.0 - exp(-fog.x * fog.y), 0.3, 1e-4, "the lowest ground takes the amount")
	assert_ne(PainterScene.valley_fog(0.3, Vector2(1.0, 1.2)), Vector2.ZERO, "a flat map has air")
	assert_eq(PainterScene.valley_fog(0.0, Vector2(1.0, 1.2)), Vector2.ZERO, "no amount, no air")


## Valley air under Painted: the air pass (PainterAir, in the WorldEnvironment's compositor) takes
## the sheet's valley-air tone and amount over the ground's spread, plus the far darks by the
## sheet's far-air-amount; the fog stays Classic's; the debug switch and leaving Painted zero both
## amounts; the Environment is restored exactly.
func test_valley_air_settles_in_the_hollows_and_clears_on_unload() -> void:
	var manager := _manager("outdoor_day", 20.0)
	var world := manager.get_world_environment()
	var env := world.environment
	env.fog_height_density = 0.0
	env.fog_enabled = false
	manager.set_valley_ground(Vector2(-2.0, 8.0))
	manager.apply_render_style()
	assert_false(env.fog_enabled, "the valley air is no fog")
	assert_almost_eq(env.fog_height_density, 0.0, 1e-6)
	var effects: Array = world.compositor.compositor_effects if world.compositor != null else []
	var air: PainterAir = effects[0] if not effects.is_empty() else null
	assert_not_null(air, "the air pass is in the compositor")
	if air != null:
		var applied: Dictionary = (manager.get_painter() as PaintedLook).scene.applied
		var sheet := PainterSheet.load_sheet(String(applied["sheet"]))
		var mood := String(applied["mood"])
		var el := float(applied["elevation"])
		var tone := PainterSheet.lch_of_color(PainterScene.valley_air_color(sheet, mood, el))
		assert_almost_eq(air.air, PainterScene.lab_of_lch(tone), Vector3.ONE * 1e-5, "the tone")
		var amount := PainterScene.valley_air_amount(sheet, mood, el)
		assert_gt(amount, 0.0)
		assert_almost_eq(air.share, amount, 1e-4, "the lowest ground takes the sheet's amount")
		assert_almost_eq(air.top, -2.0 + 10.0 * PainterScene.VALLEY_TOP, 1e-4)
		var far := PainterScene.far_air_amount(sheet, mood, el)
		assert_gt(far, 0.0)
		assert_almost_eq(air.darks, far, 1e-6, "the far darks take the sheet's amount")
		var noon := PainterScene.far_air_amount(sheet, "summer", 48.0)
		assert_gt(noon, 0.5, "the far darks read as depth by day")
		assert_lt(PainterScene.far_air_amount(sheet, "summer", 3.8), noon * 0.5, "a hint at dusk")
		assert_almost_eq(air.knee, PainterScene.DARKS_KNEE, 1e-6)
		assert_almost_eq(air.ground_mid, 3.0, 1e-6)
		assert_true(air.is_drawing())
	manager.clear()
	if air != null:
		assert_false(air.is_drawing(), "on clear the pass draws nothing")


## An edit that moves the ground's range (a map's first river carves below its lowest ground) eases
## the valley air to it over GROUND_EASE_S; a fit (eased false) sets it at once (an unsmoothed
## jump re-tones the whole view in one frame: 222 pops).
func test_an_edit_eases_the_valley_air_to_its_new_ground() -> void:
	var manager := _manager("outdoor_day", 20.0)
	var world := manager.get_world_environment()
	world.environment.fog_height_density = 0.0
	manager.set_valley_ground(Vector2(-2.0, 8.0))
	manager.apply_render_style()
	var look := manager.get_painter() as PaintedLook
	var painter: PainterScene = look.scene if look != null else null
	var air: PainterAir = painter.air if painter != null else null
	assert_not_null(air, "the air pass is made")
	if air != null:
		var old_top := -2.0 + 10.0 * PainterScene.VALLEY_TOP
		var new_top := -4.0 + 12.0 * PainterScene.VALLEY_TOP
		manager.set_valley_ground(Vector2(-4.0, 8.0), AABB(), true)
		assert_true(painter.easing_ground(), "an edit's new range eases")
		assert_almost_eq(air.top, old_top, 1e-4, "nothing moves in the edit's own frame")
		await wait_seconds(PainterScene.GROUND_EASE_S * 0.5)
		assert_between(air.top, new_top + 0.05, old_top - 0.05, "half way it is between")
		await wait_seconds(PainterScene.GROUND_EASE_S * 0.5 + 0.2)
		assert_false(painter.easing_ground())
		assert_almost_eq(air.top, new_top, 1e-4, "it arrives at the new range")
		assert_almost_eq(air.ground_mid, 2.0, 1e-4)
		manager.set_valley_ground(Vector2(-2.0, 8.0))
		assert_false(painter.easing_ground(), "a fit is not eased")
		assert_almost_eq(air.top, old_top, 1e-4, "a fit sets the range at once")
		# The ease's per-frame cost: one valley-air redraw (the only work it adds to a frame).
		var t0 := Time.get_ticks_usec()
		for i in 200:
			painter.call("_draw_ground", Vector2(-4.0 + 0.01 * (i % 2), 8.0))
		gut.p("valley air redraw: %.1f us per frame" % ((Time.get_ticks_usec() - t0) / 200.0))
	manager.clear()


## The valley air's defaults: golden light on lit ground with the light haze in front, stronger.
func test_air_defaults_are_the_owners_pick() -> void:
	var air := PainterAir.new()
	assert_eq(air.mode, 4, "golden light on lit ground with the light haze in front of it")
	assert_eq(air.strength, 1.75, "the stronger amount")
	assert_eq(air.gold_chroma, 0.16, "the gold's chroma cap (card bank-gold)")
	assert_eq(air.relief, 1.0, "the full air until a fit sends the map's relief")


## The valley air's relief (one raised hill must not re-tone the whole flat meadow): a flat
## meadow with one 6.5 m hill keeps its median on the floor and takes a little of the air; a
## valley's typical ground well above its floor takes it whole; a flat map none, and a carved river
## bed in a flat meadow (the bed and its shoulders are left out of both lows) none either, so a
## hill raised next still takes only a little. Pure.
func test_valley_air_relief_grows_with_the_typical_ground() -> void:
	var tiles := PackedInt32Array([0, 1, 2, 3, 4])
	var dry := PackedByteArray([0, 0, 0, 0, 0])
	var flat := Vector2(0.0, 0.2)
	var hill := PackedVector2Array([flat, flat, flat, Vector2(2.0, 6.52), flat])
	var lows := GroundGrid.air_lows(hill, tiles, dry)
	assert_eq(lows, Vector2.ZERO, "the hill's median is on the floor")
	var calm := PainterScene.air_relief(lows.y - lows.x, 6.52)
	assert_between(calm, 0.1, 0.25, "a flat meadow beside one hill: a little air")
	var valley := PackedVector2Array(
		[
			Vector2(-2.0, -1.0),
			Vector2(0.5, 1.5),
			Vector2(1.5, 2.5),
			Vector2(2.5, 3.5),
			Vector2(3.0, 6.0)
		]
	)
	lows = GroundGrid.air_lows(valley, tiles, dry)
	assert_eq(lows, Vector2(-2.0, 1.5), "the lowest low and the dry median")
	assert_almost_eq(PainterScene.air_relief(lows.y - lows.x, 8.0), 1.0, 1e-6, "a valley: whole")
	var river := PackedVector2Array([flat, flat, Vector2(-0.3, 0.2), Vector2(-1.2, 0.0), flat])
	lows = GroundGrid.air_lows(river, tiles, PackedByteArray([0, 0, 1, 1, 0]))
	assert_eq(lows, Vector2.ZERO, "the bed and its shoulder count in neither low")
	assert_almost_eq(PainterScene.air_relief(lows.y - lows.x, 0.2), 0.0, 1e-6, "a river: none")
	var after := PainterScene.air_relief(lows.y - lows.x, 6.52)
	assert_almost_eq(after, calm, 1e-6, "a hill raised beside the river: the same little air")
	assert_eq(GroundGrid.air_lows(river, tiles, PackedByteArray([1, 1, 1, 1, 1])), Vector2.ZERO)
	assert_eq(PainterScene.air_relief(0.0, 0.0), 0.0, "a flat map: none")


## The valley air's rule, base plus relief: a flat map has the base air (AIR_BASE_SHARE of the
## strength, the profile at least AIR_MIN_DEPTH deep); a 6.5 m hill raised on it leaves the
## meadow's air (the floor's share times the strength's) within a small bound; a carved river
## alone raises no relief; a valley reaches the full air. Pure.
func test_valley_air_base_plus_relief() -> void:
	var tiles := PackedInt32Array([0, 1, 2, 3, 4])
	var dry := PackedByteArray([0, 0, 0, 0, 0])
	var flat_span := Vector2(0.0, 0.2)
	var flat_fog := PainterScene.valley_fog(0.3, flat_span)
	assert_almost_eq(flat_fog.x, PainterScene.AIR_MIN_DEPTH, 1e-6, "a flat map: the least depth")
	var flat_floor := 1.0 - exp(-flat_fog.x * flat_fog.y)
	assert_almost_eq(flat_floor, 0.3, 1e-5, "a flat map's floor takes the amount")
	assert_eq(PainterScene.air_share(0.0), PainterScene.AIR_BASE_SHARE, "a flat map: the base air")
	assert_almost_eq(PainterScene.air_share(0.0), 0.5, 1e-6, "half the air")
	var flat_air := flat_floor * PainterScene.air_share(0.0)
	# One 6.5 m hill on the flat meadow.
	var hill_span := Vector2(0.0, 6.52)
	var hill_fog := PainterScene.valley_fog(0.3, hill_span)
	var hill_floor := 1.0 - exp(-hill_fog.x * hill_fog.y)
	assert_almost_eq(hill_floor, flat_floor, 1e-5, "the meadow's floor keeps its fog share")
	var flat := Vector2(0.0, 0.2)
	var hill := PackedVector2Array([flat, flat, flat, Vector2(2.0, 6.52), flat])
	var lows := GroundGrid.air_lows(hill, tiles, dry)
	var calm := PainterScene.air_relief(lows.y - lows.x, 6.52)
	var hill_air := hill_floor * PainterScene.air_share(calm)
	assert_between(hill_air / flat_air, 1.0, 1.25, "a hill moves the meadow's air only a little")
	# A carved river alone: the bed and its shoulder count in neither low.
	var river := PackedVector2Array([flat, flat, Vector2(-0.3, 0.2), Vector2(-1.2, 0.0), flat])
	lows = GroundGrid.air_lows(river, tiles, PackedByteArray([0, 0, 1, 1, 0]))
	var river_relief := PainterScene.air_relief(lows.y - lows.x, 0.2)
	assert_almost_eq(river_relief, 0.0, 1e-6, "a river alone raises no relief")
	assert_eq(
		PainterScene.air_share(river_relief), PainterScene.AIR_BASE_SHARE, "a river: base air"
	)
	# A valley reaches the full air.
	assert_almost_eq(PainterScene.air_share(1.0), 1.0, 1e-6, "a valley: the full air")


## The golden light's chroma cap: the gold brings no ground past the cap, so a fresh carve's
## already chromatic floor does not go lemon; a meadow under the cap takes the gold whole; ground
## already past the cap keeps its own chroma; the hue still turns; 0 is no cap. Pure.
func test_air_gold_chroma_cap() -> void:
	var meadow := Vector2(-0.05, 0.08)
	var meadow_gold := meadow + Vector2(0.01, 0.04)
	assert_eq(PainterAir.chroma_cap(meadow, meadow_gold, 0.16), meadow_gold, "under the cap: whole")
	var carve := Vector2(-0.03, 0.135)
	var carve_gold := carve + Vector2(0.01, 0.06)
	var held := PainterAir.chroma_cap(carve, carve_gold, 0.16)
	assert_almost_eq(held.length(), 0.16, 1e-5, "the carve's floor stops at the cap")
	assert_almost_eq(held.angle(), carve_gold.angle(), 1e-5, "the gold's hue turn is kept")
	var vivid := Vector2(0.0, 0.2)
	var vivid_gold := vivid + Vector2(0.01, 0.04)
	assert_almost_eq(
		PainterAir.chroma_cap(vivid, vivid_gold, 0.16).length(), 0.2, 1e-5, "past the cap: its own"
	)
	assert_eq(PainterAir.chroma_cap(carve, carve_gold, 0.0), carve_gold, "0 is no cap")
	assert_true(
		PainterAir.GLSL.contains("chroma_cap(lab.yz, lab.yz + tgt"), "the pass caps the gold"
	)


## The air pass's far darks: the screen edges' depths on the ground's middle plane. Pure.
func test_air_edge_depths() -> void:
	# A camera 10 m up looking 45 degrees down: depth grows along -basis.z, height falls by 0.707.
	var ycam := Vector4(10.0, 0.0, 3.0, -0.7071)
	var edges := PainterAir.edge_depths(ycam, 0.0)
	assert_almost_eq(edges.x, (0.0 - 10.0 + 3.0) / -0.7071, 1e-3, "bottom edge nearer")
	assert_almost_eq(edges.y, (0.0 - 10.0 - 3.0) / -0.7071, 1e-3, "top edge further")
	assert_lt(edges.x, edges.y)
	assert_eq(PainterAir.edge_depths(Vector4(10.0, 0.0, 3.0, 0.0), 0.0), Vector2.ZERO, "level")


func test_scene_release_restores_the_environment_and_sun_for_reapply() -> void:
	var scene := PainterScene.new()
	var env := EnvironmentPresets.create_environment("outdoor_day")
	var sun := DirectionalLight3D.new()
	sun.light_color = Color(0.9, 0.85, 0.8)
	sun.light_energy = 1.2
	sun.shadow_blur = 2.0
	sun.shadow_opacity = 0.75
	var env_before := _props(env)
	var sun_before := _props(sun)
	assert_true(scene.take(env, sun, "core", "summer", 50.0))
	assert_ne(_props(env), env_before, "Painted changed the environment")
	scene.release()
	assert_eq(_props(env), env_before, "every Environment property is back")
	assert_eq(_props(sun), sun_before, "every sun property is back")
	assert_false(scene.is_active())
	sun.free()


func test_a_sun_change_under_painted_tracks_the_new_time_of_day() -> void:
	var manager := _manager()
	var sheet := PainterSheet.load_sheet("core")
	var low := DefaultSun.settings_for_time(17.5)
	low.mode = "on"
	manager.apply_sun_settings(low)
	var sun := manager.get_sun_light()
	var want := PainterSheet.tone(sheet, "summer", "sun", low.elevation_degrees)
	assert_true(sun.light_color.is_equal_approx(want), "the sun follows the time of day")
	assert_almost_eq(
		sun.rotation_degrees.x, -low.elevation_degrees, 1e-3, "direction from the level"
	)
	assert_eq(sun.shadow_blur, PainterScene.SHADOW_BLUR)
	manager.clear()


func test_an_indoor_preset_draws_painted_in_enclosed_provisional() -> void:
	var manager := _manager()
	manager.apply_environment_settings("dungeon_dark", {})
	assert_eq(manager.get_render_style()["mood"], RenderStyle.ENCLOSED_MOOD)
	var env := manager.get_world_environment().environment
	assert_eq(env.tonemap_mode, Environment.TONE_MAPPER_LINEAR)
	var sky_mat := env.sky.sky_material as ShaderMaterial
	assert_eq(sky_mat.get_shader_parameter(&"void_on"), 1.0, "enclosed mood draws void sky")
	assert_true(LightPoolField.shared().is_active(), "enclosed mood activates light pools")
	manager.apply_environment_settings("outdoor_sunset", {})
	assert_eq(manager.get_render_style()["mood"], "dusk", "switching back restores open sky")
	assert_eq(sky_mat.get_shader_parameter(&"void_on"), 0.0)
	assert_false(LightPoolField.shared().is_active())
	manager.clear()


func test_the_maps_look_overrides_the_preset_mood() -> void:
	var manager := _manager()
	manager.set_look({"sheet": "", "mood": "winter"})
	assert_eq(manager.get_render_style()["mood"], "winter")
	var sheet := PainterSheet.load_sheet("core")
	var sun := manager.get_sun_light()
	assert_true(sun.light_color.is_equal_approx(PainterSheet.tone(sheet, "winter", "sun", 50.0)))
	manager.set_look({})
	assert_eq(manager.get_render_style()["mood"], "summer", "clearing look returns to preset mood")
	assert_true(sun.light_color.is_equal_approx(PainterSheet.tone(sheet, "summer", "sun", 50.0)))
	manager.clear()


func test_the_sky_carries_the_moods_eye_backdrop_but_the_table_view_draws_none() -> void:
	var manager := _manager()
	var material := manager.get_world_environment().environment.sky.sky_material as ShaderMaterial
	var sheet := PainterSheet.load_sheet("core")
	var wanted := PainterBackdrop.uniforms(sheet, "summer", 50.0)
	for key: StringName in wanted:
		var got: Variant = material.get_shader_parameter(key)
		if got is Color:
			assert_true((got as Color).is_equal_approx(wanted[key]), str(key))
		else:
			assert_almost_eq(float(got), float(wanted[key]), 1e-5, str(key))
	assert_ne(material.get_shader_parameter("eye_on"), 1.0, "only EyeSky switches the backdrop on")


func test_the_backdrop_follows_the_mood() -> void:
	var sheet := PainterSheet.load_sheet("core")
	var summer := PainterBackdrop.uniforms(sheet, "summer", 50.0)
	var grim := PainterBackdrop.uniforms(sheet, "grimdark", 27.0)
	var dusk := PainterBackdrop.uniforms(sheet, "dusk", 24.0)
	assert_gt(float(grim[&"cloud_cover"]), float(summer[&"cloud_cover"]), "a gray sky is clouded")
	for mood: Dictionary in [summer, grim, dusk]:
		var far := PainterSheet.lch_of_color(mood[&"hill_far_color"])
		var near := PainterSheet.lch_of_color(mood[&"hill_near_color"])
		assert_lt(far.x, 0.99, "the far range is not white")
		assert_ne(far, near, "the ranges differ")
	var dusk_far := PainterSheet.lch_of_color(dusk[&"hill_far_color"])
	assert_between(dusk_far.z, 250.0, 340.0, "a dusk range is violet")
	var light := PainterSheet.lch_of_color(summer[&"cloud_light_color"])
	var shade := PainterSheet.lch_of_color(summer[&"cloud_shade_color"])
	assert_gt(light.x, shade.x, "a cloud's top is lighter than its underside")
	assert_gt(shade.y, 0.02, "the underside is colored, never gray")


func test_painted_token_tone_globals_follow_season_mood_and_clear_on_release() -> void:
	for name in [
		PainterScene.TOKEN_SHADE_GLOBAL,
		PainterScene.TOKEN_LIT_GLOBAL,
		PainterScene.TOKEN_TONE_GLOBAL,
	]:
		assert_true(ProjectSettings.has_setting("shader_globals/" + String(name)), String(name))

	var sheet := PainterSheet.load_sheet("core")
	for mood: String in PainterSheet.MOODS:
		var el := PainterSheet.clock_elevation(sheet, mood, 40.0)
		var vals := PainterScene.token_tone_values(
			sheet, mood, el, PainterSheet.tones(sheet, mood, el)
		)
		var shd: Vector4 = vals[PainterScene.TOKEN_SHADE_GLOBAL]
		var lit: Vector4 = vals[PainterScene.TOKEN_LIT_GLOBAL]
		var tone: Vector4 = vals[PainterScene.TOKEN_TONE_GLOBAL]
		assert_between(shd.w, 0.30, 0.70, "%s shade pull in range" % mood)
		assert_between(lit.w, 0.05, 0.35, "%s lit lift in range" % mood)
		assert_between(tone.x, 0.40, 0.80, "%s shade floor in range" % mood)
		assert_eq(tone.w, 1.0, "%s active flag set" % mood)

	var winter := PainterScene.token_tone_values(
		sheet, "winter", 24.0, PainterSheet.tones(sheet, "winter", 24.0)
	)
	var dusk := PainterScene.token_tone_values(
		sheet, "dusk", 12.0, PainterSheet.tones(sheet, "dusk", 12.0)
	)
	assert_gt(
		(winter[PainterScene.TOKEN_TONE_GLOBAL] as Vector4).x,
		(dusk[PainterScene.TOKEN_TONE_GLOBAL] as Vector4).x,
		"winter snow keeps a lighter shadow floor than dusk"
	)
	assert_gt(
		(dusk[PainterScene.TOKEN_LIT_GLOBAL] as Vector4).x,
		(winter[PainterScene.TOKEN_LIT_GLOBAL] as Vector4).x,
		"dusk key tint is warmer than crisp winter daylight"
	)

	var manager := _manager("outdoor_day", 50.0)
	var summer_tone: Vector4 = PainterScene.published_token_tones[PainterScene.TOKEN_TONE_GLOBAL]
	assert_almost_eq(summer_tone.w, 1.0, 1e-4, "PainterScene.take publishes active token tone")
	manager.set_look({"sheet": "", "mood": "winter"})
	var winter_live: Vector4 = PainterScene.published_token_tones[PainterScene.TOKEN_TONE_GLOBAL]
	assert_gt(winter_live.x, summer_tone.x, "live winter switch raises shade floor global")
	manager.clear()
	var reset_tone: Vector4 = PainterScene.published_token_tones[PainterScene.TOKEN_TONE_GLOBAL]
	assert_almost_eq(reset_tone.w, 0.0, 1e-4, "release resets token tone active bit")
