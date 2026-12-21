class_name PainterStateReset
extends RefCounted

## Puts every piece of painter-related process-wide state back to what a fresh process holds.
## Painted is the default look, so any script that applies a level environment without clearing it
## leaves the two shared water materials on the painter's shaders, a painted ground in
## FireLook.glow_mirrors and the painted flags of the fire variants and the token ghost set; which
## scripts ran before another depends on the shard count (CI runs 2 shards, the local gate 8) and
## on the order. The guarantee is structural: the GUT pre-run hook (tests/gut_pre_run.gd, named by
## every tests/.gutconfig*.json) calls classic() before every test script, so a new or reordered
## script starts from the fresh state whatever ran before it. A test that wants Painted sets it
## itself; one that wants Classic needs nothing.
##
## The inventory (what a test can leave behind that the painter reads or writes), each with its
## fresh value:
##   - the shared water and fall materials (WaterGlbUtils.water_material and
##     AuthoredWater.fall_material): the Classic shaders, none of PainterWater's marks and none of
##     its tone uniforms;
##   - FireLook.glow_mirrors (a painted ground mirrors the fire bake): empty;
##   - FireVariants.painted and TokenGhost.painted (set by LevelEnvironmentManager): false;
##   - TokenToon.painted (the Settings token shading): TokenToon.DEFAULT_PAINTED;
##   - RenderStyle.choice (the Settings look): RenderStyle.DEFAULT_CHOICE;
##   - FoliageLight.last_sun (the published sun every light gate reads): LAST_SUN_FRESH;
##   - FoliageDensityController.fraction (the ground-cover thinning a zoomed-out level camera sets;
##     left thinned, a later test_authored_scatter sees 14 of 20 drawn): 1.0;
##   - StructureGeometry.manner_records (set while PainterBuildings has a map painted, cleared by
##     its release(); a painted environment freed without it leaves every later build_one
##     returning manner records): false;
##   - PainterSheet's parsed-sheet cache: emptied;
##   - SunShadowQuality's last tier (it skips a set to the same tier, which would race the warm-up):
##     forgotten, so it reads the project setting again.
## Not here: PainterWarmup (a no-op while headless, `available()`), PainterSurfaces and
## PainterScene (instances a level environment manager owns, freed with it), RenderingServer's
## global shader parameters (no test reads them back) and the settings statics a test pins and
## restores itself (ShadowCascades.current and the like), which production code also writes when
## a test applies settings.
##
## The inventory above is what production code leaves behind as a side effect (any test that
## applies a level environment sets most of it), so a script that leaves it is logged and reset,
## not failed. SWITCHES below are different: statics that only a test changes (an A/B path, a test
## hook, a cap or a scratch root), so a script that leaves one changed has a bug. The pre-run hook
## remembers their values before the first script, and after each script it names every switch
## left changed with the script that left it, puts it back, and the post-run hook fails the run
## (tests/gut_pre_run.gd, tests/gut_post_run.gd).

const CLASSIC_WATER := "res://shaders/water.gdshader"
const CLASSIC_FALL := "res://shaders/waterfall.gdshader"
## FoliageLight.last_sun in a process that has published no sun.
const LAST_SUN_FRESH := Vector4(0.0, 1.0, 0.0, 1.0)
## The LevelManager autoload's script, which has no class name: its static levels_dir is watched
## through the script, as the class rows are.
const LEVEL_MANAGER := preload("res://autoloads/level_manager.gd")

## The watched switches: [class, static property]. Add a row when a test starts setting a static
## that production code never writes (one line); the test still restores it itself (save in
## before_all or before_each, restore in after_all or after_each), and the guard only proves it did.
## A static that production code also writes (a setting's `current`, UiMotion.user_reduce,
## PainterFallLanding.pour_s, which a snapped fall's landing sets) does not belong here: a test that
## drives that code would read as a leak.
static var switches: Array = [
	[StructureGeometry, "textured"],
	[WallGeometry, "textured"],
	[VillageProps, "touchable"],
	[StructureRecipes, "procgen_fallback"],
	[StructureRecipes, "resolver"],
	[ScatterNative, "force_gdscript"],
	[ScatterNative, "force_gdscript_chunks"],
	[ScatterNative, "force_gdscript_fields"],
	[ScatterNative, "force_gdscript_wfield"],
	[TerraCore, "native_missing_for_tests"],
	[TerraCore, "native_version_override_for_tests"],
	[TerraBridge, "handover_cap_usec"],
	[PainterWaterPack, "verify"],
	[PainterLife, "clock_override"],
	[DriverSliceClips, "fist_goal"],
	[DriverSliceClips, "foot_ik"],
	[DevFeatures, "avatars"],
	[AssetThumbnails, "cap"],
	[LibraryPartialThumbs, "byte_cap"],
	[LibraryPartialThumbs, "library_cap"],
	[LibraryImporter, "limits"],
	[LibraryImporter, "incoming_override"],
	[LibraryInstall, "make_dir_override"],
	[LibraryInstall, "rename_override"],
	[LibraryFromHost, "auto_delta_limit"],
	[LibraryImportFlow, "serve_palette"],
	[LibraryPaths, "extra_anchors"],
	[LibraryRegistry, "official_root"],
	[LibraryRegistry, "user_root"],
	[LibraryRegistry, "settings_path"],
	[SafeDelete, "max_entries"],
	[SurfaceBake, "compressor"],
	[SurfaceCache, "root"],
	[SurfaceCache, "shipped_root"],
	[HeightEditor, "snap_eps_m"],
	[AvatarLibrary, "directory"],
	[AuthoringAutosave, "directory"],
	[UiPreferences, "settings_path"],
	[ImportSources, "path"],
	[LibraryPlays, "path"],
	[LEVEL_MANAGER, "levels_dir"],
	[IdleThrottle, "focus_source"],
]

## Each switch's value when remember_switches() ran, by its label ("Class.property").
static var _remembered: Dictionary = {}


## Every item of the inventory back to its fresh value. Idempotent and cheap (a few property
## writes; the two materials are made on first use, as any test that reads them would).
static func classic() -> void:
	_restore(WaterGlbUtils.water_material(), load(CLASSIC_WATER) as Shader)
	_restore(AuthoredWater.fall_material(), load(CLASSIC_FALL) as Shader)
	FireLook.glow_mirrors.clear()
	FireVariants.painted = false
	TokenGhost.painted = false
	TokenToon.painted = TokenToon.DEFAULT_PAINTED
	RenderStyle.choice = RenderStyle.DEFAULT_CHOICE
	FoliageLight.last_sun = LAST_SUN_FRESH
	FoliageDensityController.fraction = 1.0
	StructureGeometry.manner_records = false
	PainterSheet.clear_cache()
	PainterTreeImpostor.clear_cache()
	PainterFields.reset()
	PainterAir.clear_globals()
	SunShadowQuality.reset()


## The items of the inventory that are not at their fresh value, by name (empty when the state is
## fresh). The pre-run hook logs it before it resets, so a script that leaks shows up in the run.
static func dirty() -> PackedStringArray:
	var out := PackedStringArray()
	_note(out, "water material", _material_dirty(WaterGlbUtils.water_material(), CLASSIC_WATER))
	_note(out, "fall material", _material_dirty(AuthoredWater.fall_material(), CLASSIC_FALL))
	_note(out, "FireLook.glow_mirrors", not FireLook.glow_mirrors.is_empty())
	_note(out, "FireVariants.painted", FireVariants.painted)
	_note(out, "TokenGhost.painted", TokenGhost.painted)
	_note(out, "TokenToon.painted", TokenToon.painted != TokenToon.DEFAULT_PAINTED)
	_note(out, "RenderStyle.choice", RenderStyle.choice != RenderStyle.DEFAULT_CHOICE)
	_note(out, "FoliageLight.last_sun", FoliageLight.last_sun != LAST_SUN_FRESH)
	_note(out, "FoliageDensityController.fraction", FoliageDensityController.fraction != 1.0)
	_note(out, "StructureGeometry.manner_records", StructureGeometry.manner_records)
	_note(
		out,
		"SunShadowQuality",
		SunShadowQuality.current() != int(ProjectSettings.get_setting(SunShadowQuality.SETTING))
	)
	return out


## Records every switch's current value as the one each script must leave. The pre-run hook calls
## it once, before the first script.
static func remember_switches() -> void:
	_remembered.clear()
	for row: Array in switches:
		_remembered[switch_label(row)] = _copy((row[0] as Object).get(row[1]))


## "Class.property: remembered -> now" for each switch that differs from its remembered value;
## empty when none does or nothing was remembered.
static func changed_switches() -> PackedStringArray:
	var out := PackedStringArray()
	for row: Array in switches:
		var label := switch_label(row)
		if not _remembered.has(label):
			continue
		var now: Variant = (row[0] as Object).get(row[1])
		if not _same(now, _remembered[label]):
			out.append("%s: %s -> %s" % [label, str(_remembered[label]), str(now)])
	return out


## Puts every switch back to its remembered value.
static func restore_switches() -> void:
	for row: Array in switches:
		var label := switch_label(row)
		if _remembered.has(label):
			(row[0] as Object).set(row[1], _copy(_remembered[label]))


## "Class.property" for a row of `switches`.
static func switch_label(row: Array) -> String:
	var owner: Object = row[0]
	var name := str(owner)
	if owner is Script:
		name = String((owner as Script).get_global_name())
		if name == "":
			name = (owner as Script).resource_path.get_file().get_basename().to_pascal_case()
	return "%s.%s" % [name, row[1]]


## A container is held by copy, so a test that edits it in place shows as a change.
static func _copy(value: Variant) -> Variant:
	if value is Array or value is Dictionary:
		return value.duplicate(true)
	return value


static func _same(a: Variant, b: Variant) -> bool:
	if typeof(a) != typeof(b):
		return false
	return a == b


static func _note(out: PackedStringArray, name: String, is_dirty: bool) -> void:
	if is_dirty:
		out.append(name)


static func _material_dirty(material: ShaderMaterial, classic_path: String) -> bool:
	if material.shader == null or material.shader.resource_path != classic_path:
		return true
	if material.has_meta(PainterWater.META):
		return true
	for uniform in PainterWater.tone_uniforms():
		if material.get_shader_parameter(uniform) != null:
			return true
	return false


static func _restore(material: ShaderMaterial, classic_shader: Shader) -> void:
	material.shader = classic_shader
	material.remove_meta(PainterWater.META)
	for uniform in PainterWater.tone_uniforms():
		material.set_shader_parameter(uniform, null)
