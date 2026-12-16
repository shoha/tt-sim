extends GutTest

## The guarantee that painter state does not leak between test scripts: PainterStateReset names
## and restores every item, and the GUT pre-run hook runs it before each script. The second half
## is proven for real, not by reading the hook: a child GUT process runs
## fixtures/state_isolation/leaker.gd (which leaves the state painted) and then checker.gd (which
## assumes it fresh), once with the repo's pre-run hook, where it passes, and once without, where
## it must fail (else the leaker would prove nothing). A script written later is covered by the
## same hook, so it needs no change of its own. The state guard is proven the same way:
## switch_leaker.gd leaves a watched switch changed, and the run must fail naming the script and
## the switch.

const FIXTURES := "res://tests/fixtures/state_isolation/"
const PRE_RUN_HOOK := "res://tests/gut_pre_run.gd"
const POST_RUN_HOOK := "res://tests/gut_post_run.gd"
const SCRATCH := "user://painter_isolation_probe/"


func after_each() -> void:
	PainterStateReset.classic()


func test_classic_restores_every_item_it_names() -> void:
	WaterGlbUtils.water_material().shader = load("res://painter/shaders/painter_water.gdshader")
	AuthoredWater.fall_material().set_meta(PainterWater.META, true)
	FireLook.glow_mirrors.append(ShaderMaterial.new())
	FireVariants.painted = true
	TokenGhost.painted = true
	TokenToon.painted = not TokenToon.DEFAULT_PAINTED
	RenderStyle.choice = RenderStyle.CHOICE_CLASSIC
	FoliageLight.last_sun = Vector4(1.0, 0.0, 0.0, 0.3)
	FoliageDensityController.fraction = 0.5
	StructureGeometry.manner_records = true
	SunShadowQuality.set_quality(RenderingServer.SHADOW_QUALITY_HARD)
	var leaked := PainterStateReset.dirty()
	for item in [
		"water material",
		"fall material",
		"FireLook.glow_mirrors",
		"FireVariants.painted",
		"TokenGhost.painted",
		"TokenToon.painted",
		"RenderStyle.choice",
		"FoliageLight.last_sun",
		"FoliageDensityController.fraction",
		"StructureGeometry.manner_records",
		"SunShadowQuality"
	]:
		assert_has(leaked, item, "dirty() names %s" % item)
	PainterStateReset.classic()
	assert_eq(PainterStateReset.dirty(), PackedStringArray(), "fresh after classic()")
	PainterStateReset.classic()
	assert_eq(PainterStateReset.dirty(), PackedStringArray(), "and again: idempotent")


func test_a_leaking_script_does_not_reach_the_next_one_with_the_hook() -> void:
	var run := _run_pair(true)
	assert_eq(run.code, 0, "leaker then checker passes with the pre-run hook:\n%s" % run.output)
	assert_true(
		run.output.contains("painter state left by leaker.gd"),
		"the leak is named with the script that left it"
	)


func test_the_same_pair_fails_without_the_hook() -> void:
	var run := _run_pair(false)
	assert_ne(run.code, 0, "without the hook the checker sees the leak:\n%s" % run.output)


func test_every_switch_names_a_static_that_exists() -> void:
	for row: Array in PainterStateReset.switches:
		assert_true(
			row[1] in (row[0] as Object), "%s exists" % PainterStateReset.switch_label(row)
		)


func test_a_switch_left_changed_is_named_and_put_back() -> void:
	if PainterStateReset.changed_switches().size() > 0 or not _remembered():
		pending("needs the pre-run hook's remembered switches and none changed")
		return
	var was := StructureGeometry.textured
	StructureGeometry.textured = not was
	var changed := PainterStateReset.changed_switches()
	PainterStateReset.restore_switches()
	assert_eq(changed.size(), 1, "one switch changed: %s" % [changed])
	assert_true(changed[0].begins_with("StructureGeometry.textured: "), changed[0])
	assert_eq(StructureGeometry.textured, was, "restore_switches puts it back")
	assert_eq(PainterStateReset.changed_switches(), PackedStringArray())


func test_a_script_that_leaves_a_switch_fails_the_run_and_is_named() -> void:
	var run := _run_scripts([FIXTURES + "switch_leaker.gd", FIXTURES + "checker.gd"], true)
	assert_ne(run.code, 0, "a switch left changed fails the run:\n%s" % run.output)
	assert_true(
		run.output.contains("[state guard] switch_leaker.gd left StructureGeometry.textured"),
		"the guard names the script and the switch:\n%s" % run.output
	)


## True when the pre-run hook remembered the switches in this process (a GUI run may not have).
func _remembered() -> bool:
	var row: Array = PainterStateReset.switches[0]
	var was: Variant = (row[0] as Object).get(row[1])
	(row[0] as Object).set(row[1], not was)
	var seen := PainterStateReset.changed_switches().size() == 1
	(row[0] as Object).set(row[1], was)
	return seen


## Runs leaker.gd then checker.gd in one child GUT process; {code, output}.
func _run_pair(with_hook: bool) -> Dictionary:
	return _run_scripts([FIXTURES + "leaker.gd", FIXTURES + "checker.gd"], with_hook)


## Runs `scripts` in order in one child GUT process, with or without the pre-run hook; {code,
## output}.
func _run_scripts(scripts: Array, with_hook: bool) -> Dictionary:
	DirAccess.make_dir_recursive_absolute(SCRATCH)
	var config := {
		"dirs": [],
		"tests": scripts,
		"post_run_script": POST_RUN_HOOK,
		"log_level": 1,
		"should_exit": true,
		"should_exit_on_success": true,
	}
	if with_hook:
		config["pre_run_script"] = PRE_RUN_HOOK
	var path := SCRATCH + ("hook.json" if with_hook else "no_hook.json")
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(JSON.stringify(config))
	file.close()
	var output := []
	var args := PackedStringArray(
		[
			"--headless",
			"--path",
			ProjectSettings.globalize_path("res://"),
			"--script",
			"res://addons/gut/gut_cmdln.gd",
			"--",
			"-gconfig=" + ProjectSettings.globalize_path(path),
		]
	)
	var code := OS.execute(OS.get_executable_path(), args, output, true)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SCRATCH))
	return {"code": code, "output": "".join(output)}
