extends GutTest

## The start-up compiles every script the autoloads and the main scene name, and everything those
## name: about 7.7 ms a script in an exported pack, nearly all of the
## time before the title. This walks that graph from the sources, as tools/boot_graph.gd does
## (class_name references with comments and strings stripped, preloads, extends paths, scene and
## resource ext_resources), and fails when it grows past LIMIT_SCRIPTS: a new class_name reference
## from start-up code to play, authoring or procgen code pulls its whole web into every launch.
## When it fails, run tools/boot_graph.gd (--show=<script> names who brought it in) and load the
## new part on first use (OnDemand, StructureProcgen) instead. When it shrinks, lower the limit.

## The limit is the graph's measured size (812 scripts when play, authoring and procgen code
## were in it; 341 with that code loaded on first use): the start-up names no board token, game map,
## table (LevelPlayController), authoring editor or procgen evaluator, settlement, prop or
## ornament class; Root makes the table when a session or a map first needs it
## (Root._ensure_table), and StructureProcgen loads the procgen parts on the first build.
## Small scripts are in the graph on purpose, each naming nothing outside it or only scripts
## already in it:
## - IdleThrottle: a 130-line Node Root adds after the title is up; LoadPacing and the Settings
##   graphics helper name it (one script, no web behind it).
## - GroundClipmapSetting: a 40-line constants class the Settings graphics helper names, kept
##   apart so the clipmap's own scripts are not in the start-up graph.
## - RenderStyle: the Look row's 140-line constants and resolver class, which LevelData and the
##   Settings graphics helper name; the rest of painter/ loads on first use.
## - SettingsTokenPins: the Settings row's helper, as the other graphics rows have; TokenMarkers
##   and the pin code load by path.
## - SunShadowQuality: the shadow tier's 45-line setter, which Settings names at start-up.
## - RiverProfile: the river's profile WaterCarve reads (WaterCarve is in the graph already).
## - WaterFallFrames: the fall frames the water build derives once for the surface and the
##   curtains; it names only WaterFallMesh and WaterCarve, which WaterMeshBuilder already brings in.
## - LibraryPartialThumbs: the asset pictures a host-sent library carries, which LibraryPartial
##   names; it names only LibraryPartial, LibraryIds, SurfaceStore and SurfaceBake.
## - FocusRingStyle: the mix's offset double focus ring, a 60-line StyleBox script both generated
##   themes embed, so the project theme compiles it at start-up.
## - PickRingStyle, SwitchHoverStyle and SliderFocus: the pick ring inside a tile's or card's
##   edge and the switch's hover pill (two short StyleBox scripts the generated themes embed),
##   and the slider's focus ring overlay UIManager hooks to the viewport's focus.
## - PickRingOverlay and PlaceholderPicture: the pick ring drawn over a tile's or card's picture,
##   and the picture a tile with none shows; each names only primitives the graph already holds.
## - SwatchFrame: the Paint swatches' round frame, which names only ThemeColors and
##   PickRingOverlay.
## - LibraryScanStamp: the sizes and stamp LibraryRegistry keeps of a scanned folder; it names
##   only LibraryRegistry.
## - TerraDocBase: the terrain document's abstract start-up face, which types MapDocument.terra
##   and names only MapDocument (docs/systems/lazy_loading.md); typing the field as TerraDoc
##   instead would compile 459 more scripts.
## - SurfacePaint: the shape of a surface's stated paint, which SurfaceBake and PaletteSurfaces
##   check a surface.json and a palette with; it names nothing.
## GameMapBase (the room drawer's face of the map, which asks whether a tool claims Tab) and
## NetworkGameSyncBase (NetworkManager's start-up face of NetworkGameSync, loaded when
## multiplayer starts) are abstract seam bases that name nothing outside the start-up graph.
## StartupSettings, NewMapSpec and WindFoliagePresets hold pure start-up constants and helpers
## so SettingsMenu, NewMap/landforms, AppMenu/LevelEditor and the scatter/water/structure
## generation webs compile on demand rather than before the first frame.
const LIMIT_SCRIPTS := 360
## Headroom ceiling guarding the reclaimed start-up script graph against accidental re-coupling.
const RECLAIMED_CEILING := 315
## The seam bases (docs/systems/lazy_loading.md): abstract scripts on the start-up graph that a
## lazily loaded class extends. Each may add only itself to the graph.
const SEAM_BASES: Array[String] = [
	"res://utils/terraform/terra_doc_base.gd",
	"res://scenes/states/playing/game_map_base.gd",
	"res://autoloads/network_game_sync_base.gd",
]
## Lazy-loaded subsystem roots that must stay outside the start-up script graph.
const LAZY_SUBSYSTEM_ROOTS: Array[String] = [
	"res://scenes/ui/settings_menu.gd",
	"res://scenes/ui/settings_menu.tscn",
	"res://scenes/ui/settings_quality_base.gd",
	"res://utils/new_map.gd",
	"res://utils/starting_landform.gd",
	"res://autoloads/network_game_sync.gd",
	"res://scenes/ui/app_menu.tscn",
	"res://scenes/ui/app_menu_controller.gd",
	"res://scenes/level_editor/level_editor.gd",
	"res://utils/terrain/terrain_mesh_builder.gd",
	"res://utils/water/water_flow_baker.gd",
	"res://utils/water/water_mesh_builder.gd",
	"res://utils/scatter/scatter_generator.gd",
	"res://utils/authored_scatter.gd",
	"res://utils/structure/structure_geometry.gd",
	"res://utils/village/village_boundary.gd",
	"res://utils/foliage/foliage_scatter_regen.gd",
	"res://utils/scatter/scatter_glb_utils.gd",
]
## The play scripts that exist to hold the painted look, path -> why it may name it
## (test_the_model_and_play_code_name_no_painter_class).
const LOOK_ENTRY_POINTS: Dictionary = {
	"res://scenes/states/playing/level_environment_manager.gd":
	"makes the look by path and holds it",
	"res://scenes/states/playing/painted_look_base.gd":
	"the look's face, which PaintedLook extends",
	"res://scenes/states/playing/painted_warmup_base.gd": "the warm-up's face",
}

var _classes: Dictionary = {}
var _strings := RegEx.create_from_string(
	'"""[\\s\\S]*?"""|"(?:[^"\\\\\\n]|\\\\.)*"|\'(?:[^\'\\\\\\n]|\\\\.)*\''
)
var _idents := RegEx.create_from_string("\\b[A-Z][A-Za-z0-9_]*\\b")
var _preloads := RegEx.create_from_string('preload\\(\\s*"([^"]+)"\\s*\\)')
var _extends := RegEx.create_from_string('(?m)^extends\\s+"([^"]+)"')
var _ext_res := RegEx.create_from_string('\\[ext_resource[^\\]]*?path="([^"]+)"')


func test_the_start_up_script_graph_stays_within_its_limit() -> void:
	var seen := _walk("")
	var scripts := seen.keys().filter(func(p: String) -> bool: return p.ends_with(".gd")).size()
	assert_gt(scripts, 100, "the walk found the autoloads' graph")
	assert_lte(
		scripts,
		LIMIT_SCRIPTS,
		(
			(
				"the start-up now compiles %d scripts, over the limit of %d (measured 2026-11-09): see"
				+ " this file's header"
			)
			% [scripts, LIMIT_SCRIPTS]
		)
	)
	gut.p("start-up script graph: %d scripts (limit %d)" % [scripts, LIMIT_SCRIPTS])
	# The painted look: the Settings helper and LevelData name RenderStyle, which names
	# nothing else; the sheet and the scene host load by path on the first Painted level.
	var painter := seen.keys().filter(
		func(p: String) -> bool: return p.begins_with("res://painter/")
	)
	assert_eq(painter, ["res://painter/render_style.gd"], "the start-up compiles only RenderStyle")


## A seam base is on the start-up graph and names nothing that is not already there: cutting the
## edges out of it leaves the graph whole. A type added to a base, in a hint or a call, would bring
## its web into every launch; it belongs in the class that extends it.
func test_seam_bases_add_only_themselves() -> void:
	var whole := _walk("")
	for base in SEAM_BASES:
		assert_true(whole.has(base), "%s is on the start-up graph" % base)
		var cut := _walk(base)
		var added := whole.keys().filter(func(p: String) -> bool: return not cut.has(p))
		assert_eq(added, [], "%s adds only itself to the start-up graph" % base)
	var doc: GDScript = load("res://utils/terraform/terra_doc.gd")
	assert_eq(doc.get_base_script().resource_path, SEAM_BASES[0], "TerraDoc extends its base")
	var game_sync: GDScript = load("res://autoloads/network_game_sync.gd")
	assert_eq(
		game_sync.get_base_script().resource_path, SEAM_BASES[2], "NetworkGameSync extends its base"
	)


## Lazy-loaded UI, networking, landform and map-generation subsystems stay off the start-up graph
## with headroom below RECLAIMED_CEILING.
func test_reclaimed_lazy_subsystems_stay_off_boot_graph() -> void:
	var seen := _walk("")
	var scripts := seen.keys().filter(func(p: String) -> bool: return p.ends_with(".gd")).size()
	assert_lte(
		scripts,
		RECLAIMED_CEILING,
		(
			"start-up graph (%d) exceeded reclaimed headroom ceiling (%d)"
			% [scripts, RECLAIMED_CEILING]
		)
	)
	for path in LAZY_SUBSYSTEM_ROOTS:
		assert_false(seen.has(path), "%s stays off the start-up graph" % path)


## LevelEnvironmentManager loads with every level, Classic ones included, and reaches the painted
## look only through PaintedLookBase and PaintedWarmupBase, made by path on the first Painted check:
## nothing it names reaches the look's own scripts, the life or the warm-up.
func test_the_level_environment_names_no_painted_look_script() -> void:
	var manager := "res://scenes/states/playing/level_environment_manager.gd"
	var reached := _closure([manager], "")
	assert_true(reached.has("res://scenes/states/playing/painted_look_base.gd"), "the look's base")
	assert_true(reached.has("res://scenes/states/playing/painted_warmup_base.gd"), "the warm-up's")
	for path: String in [
		LevelEnvironmentManager.PAINTED_LOOK,
		LevelEnvironmentManager.PAINTED_WARMUP,
		"res://painter/painter_life.gd",
		"res://painter/painter_warmup.gd",
	]:
		assert_false(reached.has(path), "the level environment does not reach %s" % path)


## The model (utils/), the authoring code that drives it, the play code (the events, the camera, the
## eye) and the terrain's nodes reach the painted look only through its seam bases (TerraWaterView,
## PaintedTreesView, PaintedBuildingsView, PaintedLookBase, PaintedWarmupBase): no script there
## names a painter class in code but RenderStyle, the look setting, and the look's own entry points
## (LOOK_ENTRY_POINTS). A name in a comment is not an edge (_deps strips comments).
func test_the_model_and_play_code_name_no_painter_class() -> void:
	_closure([] as Array[String], "")  # fills the class table _deps reads
	var scripts: Array[String] = []
	_scripts_under("res://utils", scripts)
	_scripts_under("res://scenes/states/authoring", scripts)
	_scripts_under("res://scenes/states/playing", scripts)
	_scripts_under("res://scenes/terrain", scripts)
	var named: Array[String] = []
	for path in scripts:
		if LOOK_ENTRY_POINTS.has(path):
			continue
		for dep in _deps(path):
			if dep.begins_with("res://painter/") and dep != "res://painter/render_style.gd":
				named.append("%s -> %s" % [path, dep])
	assert_gt(scripts.size(), 100, "the walk found the scripts")
	assert_eq(
		named, [] as Array[String], "no model, authoring or play script names a painter class"
	)
	var bridge := _deps("res://utils/terraform/terra_bridge.gd")
	assert_true(
		bridge.has("res://utils/terraform/terra_water_view.gd"), "the bridge names the seam"
	)
	var trees: GDScript = load("res://painter/trees/painter_trees.gd")
	assert_eq(trees.get_base_script(), PaintedTreesView, "the painted trees extend their seam")
	var buildings: GDScript = load("res://painter/painter_buildings.gd")
	assert_eq(buildings.get_base_script(), PaintedBuildingsView, "the buildings extend theirs")


func _scripts_under(dir_path: String, into: Array[String]) -> void:
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return
	for sub in dir.get_directories():
		_scripts_under(dir_path.path_join(sub), into)
	for file_name in dir.get_files():
		if file_name.ends_with(".gd"):
			into.append(dir_path.path_join(file_name))


## BootPrecompile's roots exist and are listed once: a renamed script would make the worker skip
## its door silently, and the first map would compile it instead.
func test_the_precompile_roots_are_current() -> void:
	var seen := {}
	for path in BootPrecompile.ROOTS:
		assert_true(ResourceLoader.exists(path), "%s exists" % path)
		assert_false(seen.has(path), "%s is listed once" % path)
		seen[path] = true
	assert_true(seen.has("res://scenes/states/playing/game_map.tscn"), "the map scene is a root")
	assert_true(
		seen.has("res://scenes/states/authoring/authoring_controller.gd"), "authoring is a root"
	)
	# The water scripts that load by path (WaterWarm.PATHS) are roots each, so none is compiled in a
	# stroke's frame.
	for path in WaterWarm.PATHS:
		assert_true(seen.has(path), "%s is a root" % path)


## WaterWarm.warm() (called when a map opens) leaves every water script that loads by path
## compiled and in the cache, so the first river add loads none; a second call finds them all and
## loads nothing.
func test_water_warm_leaves_the_lazy_water_scripts_compiled() -> void:
	WaterWarm.warm()
	for path in WaterWarm.PATHS:
		assert_true(ResourceLoader.has_cached(path), "%s is cached after warm()" % path)
	assert_eq(WaterWarm.warm(), 0, "a second warm() loads nothing")
	assert_lt(
		float(WaterWarm.last_usec),
		TimingBudget.limit(5000.0),
		"and costs next to nothing (%s)" % TimingBudget.describe(5000.0)
	)


## WaterWarm.PATHS names every script WaterEdit loads by path: a new *_PATH constant left out
## would compile in a stroke's frame again.
func test_water_warm_covers_every_lazy_path() -> void:
	var source := FileAccess.get_file_as_string("res://utils/water/water_edit.gd")
	var consts := RegEx.create_from_string('(?m)^const [A-Z_]+_PATH := "(res://[^"]+\\.gd)"')
	var found := 0
	for m in consts.search_all(source):
		found += 1
		assert_true(WaterWarm.PATHS.has(m.get_string(1)), "%s is warmed" % m.get_string(1))
	assert_eq(found, WaterWarm.PATHS.size(), "every warmed path is one of WaterEdit's")


## A window close while the worker runs is held back (auto_accept_quit off), so the engine does not
## tear the scripts down under a compile (measured: an access violation on 5 of 6 early quits).
func test_a_close_request_waits_for_the_worker() -> void:
	var precompile := BootPrecompile.new()
	add_child_autofree(precompile)
	var release := Semaphore.new()
	precompile._thread = Thread.new()
	precompile._thread.start(func() -> void: release.wait())
	assert_true(get_tree().auto_accept_quit, "the engine quits on a close request by default")
	precompile.notification(Node.NOTIFICATION_WM_CLOSE_REQUEST)
	var held := not get_tree().auto_accept_quit
	get_tree().auto_accept_quit = true
	assert_true(held, "the close request is held back while the worker runs")
	assert_true(precompile._stop, "and the worker is told to stop")
	release.post()
	precompile._thread.wait_to_finish()
	precompile.set_process(false)


## Root starts a first launch's warm-up on first_loaded: it comes once, also when the precompile
## is stopped before its worker started (Root then loads what is left itself). The stopped node
## frees itself in its next frame, so the count is kept outside it.
func test_first_loaded_comes_once_even_when_stopped_early() -> void:
	var precompile := BootPrecompile.new()
	precompile.first = PackedStringArray(["res://utils/on_demand.gd"])
	var sent: Array[int] = []
	precompile.first_loaded.connect(func() -> void: sent.append(1))
	add_child(precompile)
	precompile.finish()
	await wait_process_frames(3)
	assert_eq(sent.size(), 1, "first_loaded came once")
	assert_false(is_instance_valid(precompile), "the stopped precompile freed itself")


## The worker counts each path it is past, cached ones included: what first_loaded waits on.
func test_the_worker_counts_the_paths_it_is_past() -> void:
	var precompile: BootPrecompile = autofree(BootPrecompile.new())
	precompile._run(PackedStringArray(["res://utils/on_demand.gd", "res://utils/boot_trace.gd"]))
	assert_eq(precompile._passed, 2)


## A precompile stopped at a door goes on behind the open map (otherwise a session's first stone
## wall compiles the procgen structure doors in its place frame, about 1.2 s): resume() takes
## only the roots left, one precompile at a time, and starts none once every root is loaded.
func test_resume_goes_on_with_the_roots_left() -> void:
	var rest := BootPrecompile.left()
	for path in rest:
		assert_true(BootPrecompile.ROOTS.has(path), "%s is a root" % path)
		assert_false(ResourceLoader.has_cached(path), "%s is not loaded" % path)
	if not rest.is_empty() and BootPrecompile.current == null:
		var precompile := BootPrecompile.resume(self)
		assert_not_null(precompile, "a precompile over what is left")
		if precompile != null:
			assert_eq(precompile.roots, rest, "only the roots left")
			assert_null(BootPrecompile.resume(self), "one at a time")
			# Stopped before its worker starts: the compile is not this test's.
			precompile.finish()
			await wait_process_frames(3)
	for path in rest:
		load(path)
	assert_eq(BootPrecompile.left(), PackedStringArray(), "every root is loaded")
	assert_null(BootPrecompile.resume(self), "nothing left: no precompile")


## Settlement.KIND_NAMES copies procgen's list so the resource does not name ProcgenSettlement.
func test_settlement_kind_names_follow_procgen() -> void:
	assert_eq(Settlement.KIND_NAMES, ProcgenSettlement.NAMES, "the copy follows procgen's kits")


## Pure start-up specs stay in lockstep with the lazily loaded classes that mirror them.
func test_extracted_boot_specs_match_lazy_owners() -> void:
	var boundary_script: Variant = load("res://utils/village/village_boundary.gd")
	assert_eq(Settlement.BOUNDARY_KINDS, boundary_script.KINDS, "boundary kinds match")
	var scatter_plan: Variant = load("res://utils/scatter/scatter_plan.gd")
	assert_eq(PaletteValidator.MASS_FIELDS, scatter_plan.MASS_FIELDS, "mass fields match")
	assert_eq(PaletteValidator.MASS_ARRAYS, scatter_plan.MASS_ARRAYS, "mass arrays match")
	var flow_baker: Variant = load("res://utils/water/water_flow_baker.gd")
	assert_eq(MapWaterIO.FLOW_STAMP_LENGTH, flow_baker.STAMP_LENGTH, "flow stamp length matches")
	var flow_bytes := PackedByteArray([128, 128, 128, 128, 128, 128, 128, 128])
	var img_io := MapWaterIO.flow_to_image(flow_bytes, Vector2i(2, 2))
	var img_baker: Image = flow_baker.to_image(flow_bytes, Vector2i(2, 2))
	assert_eq(img_io.get_size(), img_baker.get_size(), "flow image size matches")
	assert_eq(img_io.get_format(), img_baker.get_format(), "flow image format matches")
	assert_eq(img_io.get_data(), img_baker.get_data(), "flow image data matches")
	assert_eq(WindFoliagePresets.PRESETS, WindFoliage.PRESETS, "wind presets match")
	var new_map: Variant = load("res://utils/new_map.gd")
	assert_eq(NewMapSpec.SIZES_FT, new_map.SIZES_FT, "new map sizes match")
	assert_eq(
		NewMapSpec.edge_feather_m(Vector2(30.0, 20.0)),
		new_map.edge_feather_m(Vector2(30.0, 20.0)),
		"edge feather matches"
	)
	var sample_box := AABB(Vector3(-10.0, 0.0, -8.0), Vector3(20.0, 4.0, 16.0))
	assert_eq(
		NewMapSpec.dressing_cells(sample_box, 1.5),
		new_map.dressing_cells(sample_box, 1.5),
		"dressing cells match"
	)
	var decor_script: Variant = load("res://utils/structure/structure_decor.gd")
	assert_eq(LibraryContracts.DECOR_MOUNT_KINDS, decor_script.MOUNT_KINDS, "decor mounts match")
	var settings_script: Variant = load("res://scenes/ui/settings_menu.gd")
	assert_eq(
		StartupSettings.DEFAULT_SHADOW_QUALITY,
		settings_script.DEFAULT_SHADOW_QUALITY,
		"default shadow quality matches"
	)
	assert_eq(
		StartupSettings.sanitize_rendering_method("gl_compatibility"),
		settings_script.sanitize_rendering_method("gl_compatibility"),
		"renderer sanitize matches"
	)


## Lazy-loaded doors instantiate cleanly on demand and keep their runtime contracts intact.
func test_lazy_loaded_boot_doors_roundtrip() -> void:
	# SettingsMenu opens on demand through UIManager.
	var settings := UIManager.open_settings()
	assert_not_null(settings, "UIManager.open_settings instantiates SettingsMenu")
	assert_eq(settings.get_script().resource_path, "res://scenes/ui/settings_menu.gd")
	if settings.has_method(&"_cleanup_overlay"):
		settings.call(&"_cleanup_overlay")
	settings.queue_free()
	await wait_process_frames(2)

	# NetworkManager.game_sync creates /root/NetworkManager/GameSync on first access.
	var sync := NetworkManager.game_sync
	assert_not_null(sync, "NetworkManager.game_sync instantiates on demand")
	assert_true(sync is NetworkGameSyncBase, "game_sync extends its seam base")
	assert_eq(str(sync.get_path()), "/root/NetworkManager/GameSync")

	# AppMenu scene instantiates cleanly with its controller.
	var app_menu := (load("res://scenes/ui/app_menu.tscn") as PackedScene).instantiate()
	add_child_autofree(app_menu)
	var app_ctrl := app_menu.get_node_or_null("AppMenu")
	assert_not_null(app_ctrl, "AppMenu controller exists")
	assert_true(app_ctrl.has_method(&"open_level_editor"))
	assert_true(app_ctrl.has_method(&"hide_editor_button"))

	# GraphicsWarmup.sample_sources resolves all five owners lazily.
	var sources := GraphicsWarmup.sample_sources()
	assert_eq(sources.size(), 5, "all five warm-up sample sources resolve")
	for source in sources:
		assert_true(source.is_valid(), "warm-up sample callable is valid")

	# FoliageLibrary.regenerate_sync delegates cleanly to FoliageScatterRegen.
	var empty_report := FoliageLibrary.regenerate_sync(MapDocument.new())
	assert_false(bool(empty_report.get("regenerated", true)), "empty doc regenerates nothing")


## The scripts and resources reached from the autoloads and the main scene; the edges out of
## `cut` (a path, or "" for none) are not followed, though `cut` itself is reached.
func _walk(cut: String) -> Dictionary:
	var roots: Array[String] = []
	for prop: Dictionary in ProjectSettings.get_property_list():
		var key := String(prop["name"])
		if key.begins_with("autoload/"):
			roots.append(_path(String(ProjectSettings.get_setting(key)).trim_prefix("*")))
	roots.append(_path(String(ProjectSettings.get_setting("application/run/main_scene"))))
	return _closure(roots, cut)


## The scripts and resources reached from `roots`, not following the edges out of `cut`.
func _closure(roots: Array[String], cut: String) -> Dictionary:
	if _classes.is_empty():
		for entry: Dictionary in ProjectSettings.get_global_class_list():
			_classes[String(entry["class"])] = String(entry["path"])
	var seen := {}
	var stack: Array[String] = roots
	while not stack.is_empty():
		var at: String = stack.pop_back()
		if seen.has(at):
			continue
		seen[at] = true
		if at == cut:
			continue
		for dep in _deps(at):
			if not seen.has(dep):
				stack.append(dep)
	return seen


func _path(path: String) -> String:
	if path.begins_with("uid://"):
		var id := ResourceUID.text_to_id(path)
		return ResourceUID.get_id_path(id) if ResourceUID.has_id(id) else path
	return path


func _deps(path: String) -> Array[String]:
	var out: Array[String] = []
	var text := FileAccess.get_file_as_string(path)
	if path.ends_with(".gd"):
		for m in _preloads.search_all(text):
			out.append(_path(m.get_string(1)))
		for m in _extends.search_all(text):
			out.append(_path(m.get_string(1)))
		var lines := _strings.sub(text, '""', true).split("\n")
		for i in lines.size():
			var hash_at := lines[i].find("#")
			if hash_at >= 0:
				lines[i] = lines[i].substr(0, hash_at)
		for m in _idents.search_all("\n".join(lines)):
			var target: String = _classes.get(m.get_string(), "")
			if target != "" and target != path:
				out.append(target)
	elif path.ends_with(".tscn") or path.ends_with(".tres"):
		for m in _ext_res.search_all(text):
			var dep := _path(m.get_string(1))
			if dep.get_extension() in ["gd", "tscn", "tres"]:
				out.append(dep)
	return out
