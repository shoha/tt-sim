extends GutTest

## Content-library surfaces: SurfaceBake / SurfaceReader / SurfaceStore metadata and the library
## bindings (utils/library/). Verifies surface.json validation, PNG/WebP header checks, SurfaceIds,
## hostile surface folder checks, BiomeCompiler surface resolution, LibraryRegistry serving and
## clearing, LibraryBindings defaults and overrides, and pure-module isolation.

const FIXTURE := "res://tests/fixtures/library_surfaces"
const ROOT := "user://test_surface_store"
const LIBRARY := ROOT + "/surf"
const BASE := ROOT + "/base"
const SETTINGS := ROOT + "/settings.cfg"
const FIXTURE_FILES: Array[String] = [
	"library.json",
	"assets/catalog.json",
	"biomes/meadow.json",
	"surfaces/lilac/surface.json",
	"surfaces/slate/surface.json",
	"surfaces/boards/surface.json",
]
const PURE_MODULES: Array[String] = [
	"surface_bake", "surface_reader", "library_bindings", "library_ids"
]

var _saved_settings_path: String = ""
var _saved_official: String = ""


func before_all() -> void:
	_saved_settings_path = LibraryRegistry.settings_path
	_saved_official = LibraryRegistry.official_root
	LibraryRegistry.settings_path = SETTINGS
	LibraryRegistry.official_root = ROOT + "/no_official"
	_write_base()
	_copy_fixture()


func after_all() -> void:
	LibraryRegistry.settings_path = _saved_settings_path
	LibraryRegistry.official_root = _saved_official
	LibraryRegistry.clear()
	PaletteLibrary.clear_cache()
	_remove_tree(ROOT)


func before_each() -> void:
	LibraryRegistry.clear()
	PaletteLibrary.clear_cache()
	SurfaceStore.clear_libraries()


# ---- fixtures ----


func _write_text(path: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(text)
	file.close()


func _copy_fixture() -> void:
	for relative in FIXTURE_FILES:
		_write_text(
			LIBRARY.path_join(relative), FileAccess.get_file_as_string(FIXTURE.path_join(relative))
		)
	var mesh := ArrayMesh.new()
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array(
		[Vector3(0, 0, 0), Vector3(0.5, 0, 0.2), Vector3(0, 2, 0.1)]
	)
	arrays[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.BACK, Vector3.BACK, Vector3.BACK])
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, StandardMaterial3D.new())
	var root := Node3D.new()
	root.name = "Root"
	var node := MeshInstance3D.new()
	node.name = "Tree_Oak_v0_LOD0"
	node.mesh = mesh
	root.add_child(node)
	node.owner = root
	var document := GLTFDocument.new()
	var state := GLTFState.new()
	document.append_from_scene(root, state)
	DirAccess.make_dir_recursive_absolute(LIBRARY.path_join("assets/tree"))
	document.write_to_filesystem(state, LIBRARY.path_join("assets/tree/Tree_Oak_v0.glb"))
	root.free()


func _write_base() -> void:
	var surfaces := {}
	for name in ["grass", "grass_meadow", "flagstone"]:
		surfaces[name] = {
			"albedo": "",
			"normal": "",
			"orm": "",
			"height": "",
			"tile_m": 2.0,
			"kind": name,
			"role": "built" if name == "flagstone" else "ground",
		}
	var document := {
		"format": 1,
		"palette_version": "base",
		"surfaces": surfaces,
		"biomes":
		[
			{
				"id": "forest_summer_s1",
				"biome": "forest",
				"season": "summer",
				"seed": 1,
				"name": "Forest",
				"ground_surface": "grass",
				"species":
				[
					{
						"key": "oak",
						"kind": "tree",
						"size_class": "large",
						"density_per_m2": 0.01,
						"assets": ["forest_summer_s1/Oak"],
					}
				],
			}
		],
		"assets":
		{
			"forest_summer_s1/Oak":
			{
				"file": "assets/forest_summer_s1/Oak.glb",
				"node": "Oak",
				"wind_category": "tree",
				"size_class": "large",
				"dimensions_m": [5, 7, 5],
			}
		},
	}
	_write_text(BASE.path_join("palette.json"), JSON.stringify(document))


func _remove_tree(path: String) -> void:
	if LibraryPaths.verify(path) != "":
		return
	var dir := DirAccess.open(path)
	if dir == null:
		return
	for sub in dir.get_directories():
		_remove_tree(path.path_join(sub))
	for file_name in dir.get_files():
		dir.remove(file_name)
	DirAccess.remove_absolute(path)


func _read_fixture_sources() -> Dictionary:
	var sources := LibraryRegistry.read_sources(LIBRARY)
	assert_false(sources.has("error"), "the fixture copy is a folder")
	return sources


# ---- PNG / WebP headers and surface.json ----


func test_png_and_webp_headers_read_valid_bytes_and_refuse_hostile_bytes() -> void:
	var image := Image.create(16, 16, false, Image.FORMAT_RGBA8)
	image.fill(Color(0.3, 0.5, 0.2, 1.0))
	var png_bytes := image.save_png_to_buffer()
	var png_header := SurfaceBake.png_header(png_bytes)
	assert_true(png_header["ok"])
	assert_eq([png_header["width"], png_header["height"], png_header["bit_depth"]], [16, 16, 8])
	assert_false(SurfaceBake.png_header(PackedByteArray())["ok"], "empty")
	assert_false(SurfaceBake.png_header(png_bytes.slice(0, 20))["ok"], "truncated")
	var wrong := png_bytes.duplicate()
	wrong[0] = 0
	assert_false(SurfaceBake.png_header(wrong)["ok"], "bad signature")
	var webp_bytes := image.save_webp_to_buffer(false, 1.0)
	var webp_header := SurfaceBake.webp_header(webp_bytes, webp_bytes.size())
	assert_true(webp_header["ok"])
	assert_eq([webp_header["width"], webp_header["height"]], [16, 16])
	assert_false(SurfaceBake.webp_header(PackedByteArray())["ok"], "empty webp")
	assert_false(SurfaceBake.webp_header(webp_bytes, webp_bytes.size() - 1)["ok"], "truncated webp")


func test_surface_json_fields_ranges_and_hostile_text() -> void:
	var ok := SurfaceBake.check_info(
		(
			'{"label": "Crystal sand", "kind": "sand", "role": "ground", "tile_m": 4.0,'
			+ ' "albedo_mean_linear": [0.3, 0.2, 0.2]}'
		),
		"crystal_sand"
	)
	assert_true(ok["ok"])
	assert_eq(ok["info"]["label"], "Crystal sand")
	assert_eq(ok["info"]["albedo_mean_linear"], [0.3, 0.2, 0.2])
	var bare := SurfaceBake.check_info('{"tile_m": 2}', "crystal_sand")
	assert_true(bare["ok"])
	assert_eq(bare["info"]["label"], "Crystal sand", "the name prettified")
	assert_eq(bare["info"]["role"], "ground")
	assert_eq((bare["warnings"] as Array).size(), 1, "no role is a warning")
	for text in [
		"",
		"[]",
		"not json",
		'{"role": "ground"}',
		'{"tile_m": 0}',
		'{"tile_m": 20000}',
		'{"tile_m": "4"}',
		'{"tile_m": null}',
		'{"tile_m": true}',
	]:
		assert_false(SurfaceBake.check_info(text, "x")["ok"], "refused: " + text)
	var odd := SurfaceBake.check_info(
		'{"tile_m": 2, "role": "lava", "albedo_mean_linear": [2, 0, 0], "extra": 1, "label": 5}',
		"x"
	)
	assert_true(odd["ok"], "bad optional fields degrade to warnings")
	assert_eq(odd["info"]["role"], "ground")
	assert_false(odd["info"].has("albedo_mean_linear"))
	assert_eq(odd["info"]["label"], "X", "a non-string label falls back")
	assert_eq((odd["warnings"] as Array).size(), 3)
	var painted := SurfaceBake.check_info(
		(
			'{"tile_m": 2, "role": "built", "paint": {"role": "floor", "kind": "chequer",'
			+ ' "tones": [[0.4, 0.1, 0.07], [0.7, 0.65, 0.6]], "scale_m": 0.7}}'
		),
		"x"
	)
	assert_true(painted["ok"])
	assert_eq(painted["info"]["paint"]["kind"], "chequer", "a stated paint is kept")
	assert_eq((painted["info"]["paint"]["tones"] as Array).size(), 2)
	var entry := SurfaceBake.palette_entry("x", painted["info"])
	assert_eq(entry["paint"], painted["info"]["paint"], "and carried into the palette")
	for block in [
		'"floor"',
		'{"role": "wall", "kind": "x", "tones": [[0, 0, 0]], "scale_m": 1}',
		'{"role": "floor", "kind": "", "tones": [[0, 0, 0]], "scale_m": 1}',
		'{"role": "floor", "kind": "x", "tones": [], "scale_m": 1}',
		'{"role": "floor", "kind": "x", "tones": [[0, 0, 2]], "scale_m": 1}',
		'{"role": "floor", "kind": "x", "tones": [[0, 0, 0]], "scale_m": 0}',
		'{"role": "floor", "kind": "x", "tones": [[0, 0, 0]], "scale_m": 17}',
		'{"role": "floor", "kind": "x", "tones": [[0, 0, 0]], "scale_m": 1, "hue": 2}',
	]:
		var checked := SurfaceBake.check_info(
			'{"tile_m": 2, "role": "built", "paint": %s}' % block, "x"
		)
		assert_true(checked["ok"], "a bad paint block is only a warning: " + block)
		assert_false(checked["info"].has("paint"), "and is dropped: " + block)
	var big := '{"tile_m": 2, "label": "%s"}' % "a".repeat(SurfaceBake.MAX_INFO_BYTES)
	assert_false(SurfaceBake.check_info(big, "x")["ok"], "over the byte cap")


# ---- surface ids and names ----


func test_surface_ids_and_references_round_trip() -> void:
	for name in ["crystal_sand", "a", "grass_alpine2"]:
		assert_eq(LibraryIds.surface_problems(name).size(), 0, name)
	for ref in [
		"lib://",
		"lib://core",
		"lib://core/",
		"lib:///x",
		"lib://../x",
		"lib://core/../x",
		"lib://core/a/b",
		"lib://a__b/x",
		"lib://Core/x",
		"lib://core/X",
		"lib://core/con",
		"LIB://core/x",
		"file://core/x",
		"ash",
	]:
		assert_true(LibraryIds.parse_surface_ref(ref).is_empty(), "not a reference: " + ref)
	var parsed := LibraryIds.parse_surface_ref("lib://my-lib/crystal_sand")
	assert_eq(parsed, {"library": "my-lib", "name": "crystal_sand"})
	assert_eq(SurfaceStore.runtime_name("ash"), "ash", "a legacy name stays")
	assert_eq(SurfaceStore.runtime_name("lib://core/ash"), "ash", "core is bare")
	assert_eq(SurfaceStore.runtime_name("lib://mylib/crystal"), "mylib__crystal")
	assert_eq(SurfaceStore.runtime_name("lib://../x"), "lib://../x", "a hostile one is left alone")
	assert_eq(SurfaceStore.ref_of("ash"), "lib://core/ash")
	assert_eq(SurfaceStore.ref_of("mylib__crystal"), "lib://mylib/crystal")
	assert_eq(LibraryIds.surface_ref("core", "ash"), "lib://core/ash")


# ---- the reader ----


func test_the_reader_reads_the_surfaces_folder_from_surface_json_alone() -> void:
	var read := LibraryReader.read(_read_fixture_sources())
	assert_true(read["ok"], str(read["errors"]))
	assert_eq(read["surface_order"], ["boards", "lilac", "slate"])
	assert_eq(read["surfaces"]["slate"]["info"]["role"], "cliff")
	assert_eq(read["warnings"], [], "no warning when PBR maps are omitted")


func test_the_reader_refuses_hostile_surface_folders() -> void:
	var sources := _read_fixture_sources()
	var files: Array = sources["files"]
	var cases := {
		"traversal": files + ["surfaces/../escape/surface.json"],
		"upper case": files + ["surfaces/Rock/surface.json"],
		"double underscore": files + ["surfaces/a__b/surface.json"],
		"device name": files + ["surfaces/con/surface.json"],
		"case twin": files + ["surfaces/lilac/SURFACE.json"],
		"backslash": files + ["surfaces/a\\b/surface.json"],
	}
	for label: String in cases:
		var broken := sources.duplicate()
		broken["files"] = cases[label]
		assert_false(LibraryReader.read(broken)["ok"], label)
	var no_info := sources.duplicate(true)
	(no_info["surfaces"] as Dictionary).erase("slate")
	assert_false(LibraryReader.read(no_info)["ok"], "a surface needs its surface.json")
	var many := sources.duplicate()
	var crowd: Array = files.duplicate()
	for i in SurfaceBake.MAX_SURFACES + 1:
		crowd.append("surfaces/s%d/surface.json" % i)
	many["files"] = crowd
	assert_false(LibraryReader.read(many)["ok"], "over the surface cap")


func test_stray_files_in_surfaces_are_warnings() -> void:
	var sources := _read_fixture_sources()
	var files: Array = sources["files"].duplicate()
	files.append("surfaces/boards/notes.txt")
	files.append("surfaces/loose.png")
	files.append("surfaces/boards/deep/albedo.png")
	sources["files"] = files
	var read := LibraryReader.read(sources)
	assert_true(read["ok"], str(read["errors"]))
	var text := "\n".join(read["warnings"])
	assert_string_contains(text, "unexpected file 'notes.txt'")
	assert_string_contains(text, "one folder per surface")


func test_a_biome_def_says_library_and_anything_else_warns() -> void:
	var errors: Array[String] = []
	var warnings: Array[String] = []
	var def: Dictionary = JSON.parse_string(
		FileAccess.get_file_as_string(FIXTURE.path_join("biomes/meadow.json"))
	)
	assert_true(LibraryReader.check_biome(def, "meadow.json", errors, warnings), str(errors))
	assert_eq(warnings, [], "library is supported")
	def.erase("surfaces")
	assert_true(LibraryReader.check_biome(def, "meadow.json", errors, warnings))
	assert_eq(warnings, [], "omitting surfaces defaults to library")
	for bad: Variant in ["legacy", "elsewhere", 3, null, ["library"]]:
		def["surfaces"] = bad
		var found: Array[String] = []
		assert_true(LibraryReader.check_biome(def, "meadow.json", errors, found), str(bad))
		assert_eq(found.size(), 1, "warned, treated as library: " + str(bad))
		assert_string_contains(found[0], "treated as 'library'")


# ---- the compiler ----


func _compile_fixture(mutate: Callable = Callable()) -> Dictionary:
	var sources := _read_fixture_sources()
	if mutate.is_valid():
		mutate.call(sources)
	var read := LibraryReader.read(sources)
	assert_true(read["ok"], str(read["errors"]))
	return BiomeCompiler.compile(
		read, {"folder": LIBRARY, "surfaces": PaletteLibrary.get_palette(BASE)["surfaces"]}
	)


func test_a_library_biome_resolves_its_surfaces_by_name() -> void:
	var compiled := _compile_fixture()
	assert_eq(
		(compiled["warnings"] as Array).filter(func(w: String) -> bool: return "surface" in w), []
	)
	assert_eq(compiled["palette_warnings"], [])
	var biome: Dictionary = compiled["palette"]["biomes"][0]
	assert_eq(biome["id"], "surf__meadow_summer_s1")
	assert_eq(biome["ground_surface"], "surf__lilac")
	assert_eq(biome["cliff_surface"], "surf__slate")
	assert_eq(biome["scree_surface"], "surf__lilac", "a lib:// reference to the library's own")
	assert_eq(biome["ground_accents"][0]["surface"], "grass_meadow", "a legacy name stays")
	assert_eq(biome["path_surfaces"], ["surf__boards", "flagstone"])
	var table: Dictionary = compiled["palette"]["surfaces"]
	assert_true(table.has("grass") and table.has("surf__lilac"), "base table plus the library's")
	assert_eq(table["surf__slate"]["role"], "cliff")
	assert_eq(table["surf__lilac"]["tile_m"], 3.0)
	assert_eq((compiled["surfaces"] as Dictionary).keys().size(), 3)
	assert_eq(compiled["surfaces"]["surf__boards"]["name"], "boards")


func test_a_missing_surface_or_undeclared_dependency_warns() -> void:
	var missing := _compile_fixture(
		func(sources: Dictionary) -> void:
			sources["biomes"]["meadow.json"] = String(sources["biomes"]["meadow.json"]).replace(
				'"slate"', '"granite"'
			)
	)
	var text := "\n".join(missing["warnings"])
	assert_string_contains(
		text, "surface 'granite' is not in the library's surfaces/ or the palette"
	)
	assert_true("\n".join(missing["palette_warnings"]).length() > 0, "the validator blanks it too")
	var other := _compile_fixture(
		func(sources: Dictionary) -> void:
			sources["biomes"]["meadow.json"] = String(sources["biomes"]["meadow.json"]).replace(
				'"lib://surf/lilac"', '"lib://elsewhere/sand"'
			)
	)
	assert_string_contains(
		"\n".join(other["warnings"]), "names a library this one does not depend on"
	)
	var core := _compile_fixture(
		func(sources: Dictionary) -> void:
			sources["biomes"]["meadow.json"] = String(sources["biomes"]["meadow.json"]).replace(
				'"lib://surf/lilac"', '"lib://core/grass"'
			)
	)
	assert_eq(core["palette"]["biomes"][0]["scree_surface"], "grass", "core names are bare")


# ---- the registry and surface metadata ----


func _serve() -> Dictionary:
	LibraryRegistry.set_dev_override(LIBRARY)
	var result := LibraryRegistry.apply(BASE)
	assert_true(result["ok"], str(result["errors"]) + str(result["error"]))
	return result


func test_the_registry_serves_library_surface_metadata() -> void:
	_serve()
	var surfaces := PaletteLibrary.surfaces(BASE)
	assert_true(surfaces.has("surf__lilac") and surfaces.has("grass"), "added beside the base's")
	assert_eq(PaletteLibrary.surfaces_with_role("cliff", BASE), ["surf__slate"])
	assert_true(SurfaceStore.is_library_surface("surf__lilac"))
	assert_true(SurfaceStore.is_library_surface("lib://surf/lilac"))
	assert_false(SurfaceStore.is_library_surface("grass"))
	assert_eq(SurfaceStore.label_of("surf__slate"), "Slate")
	assert_eq(SurfaceStore.label_of("lib://surf/slate"), "Slate")
	assert_eq(AuthoringPanel.surface_label("surf__boards"), "Boards")
	assert_eq(
		AuthoringPanel.surface_label("cliff_basalt"), "Cliff basalt", "no label: the id spelled out"
	)
	assert_eq(SurfaceStore.info_of("surf__slate")["role"], "cliff")
	assert_eq(SurfaceStore.info_of("surf__nothing"), {})


func test_an_unregistered_path_is_not_loaded_via_resource_loader() -> void:
	var root := FIXTURE
	assert_null(SurfaceStore.texture(root, ""))
	assert_null(SurfaceStore.texture(root, "thumbnails/none.jpg"))
	assert_false(SurfaceStore.available(root, "thumbnails/none.jpg"))
	assert_false(SurfaceStore.available(root, ""))


func test_clearing_the_registry_forgets_surfaces_and_bindings() -> void:
	_serve()
	assert_true(SurfaceStore.is_library_surface("surf__lilac"))
	assert_eq(LibraryBindings.paint_default(), "surf__boards")
	LibraryRegistry.clear()
	assert_false(SurfaceStore.is_library_surface("surf__lilac"))
	assert_eq(LibraryBindings.paint_default(), "dirt_road_packed")
	assert_eq(SurfaceStore.label_of("surf__boards"), "")


func test_a_failed_apply_serves_no_surfaces() -> void:
	_serve()
	LibraryRegistry.set_dev_override(ROOT + "/no_such_library")
	var result := LibraryRegistry.apply(BASE)
	assert_false(result["ok"])
	assert_false(SurfaceStore.is_library_surface("surf__lilac"), "the earlier library is dropped")
	assert_eq(LibraryBindings.fire_ash_surface(), "ash")


# ---- bindings ----


func test_bindings_default_to_the_values_the_code_used_to_hold() -> void:
	assert_eq(LibraryBindings.fire_burnt_biome(), FireSweep.BURNT_BIOME)
	assert_eq(LibraryBindings.fire_ash_surface(), FireSweep.ASH)
	assert_eq(LibraryBindings.fire_ash_fallback(), FireSweep.ASH_FALLBACK)
	assert_eq(LibraryBindings.crossing_planks(), AuthoredCrossings.WOOD_SURFACE)
	assert_eq(LibraryBindings.crossing_moss(), AuthoredCrossings.MOSS_SURFACE)
	assert_eq(LibraryBindings.crossing_gravel(), AuthoredCrossings.DEFAULT_GRAVEL_SURFACE)
	assert_eq(LibraryBindings.crossing_stone_default(), AuthoredCrossings.DEFAULT_STONE_SURFACE)
	assert_eq(LibraryBindings.crossing_paving(), AuthoredCrossings.DEFAULT_PAVING_SURFACE)
	assert_eq(LibraryBindings.paint_default(), AuthoringPanel.DEFAULT_PAINT_SURFACE)
	assert_eq(
		LibraryBindings.water_defaults(), PackedStringArray(PaletteLibrary.DEFAULT_WATER_SURFACES)
	)
	assert_eq(LibraryBindings.default_biome(), NewMapDialog.DEFAULT_BIOME)
	assert_eq(LibraryBindings.value("no.such.key"), "")


func test_bindings_flatten_hostile_input_into_warnings() -> void:
	var flat := (
		LibraryBindings
		. flatten(
			{
				"fire": {"ash_surface": "ash", "burnt_biome": "../x", "color": "red"},
				"crossings": ["planks"],
				"water": {"bed": 5, "shore": "Mud"},
				"paint": {"default": "a".repeat(100)},
			},
			"temperate_forest"
		)
	)
	assert_eq(flat["values"], {"fire.ash_surface": "ash", "default_biome": "temperate_forest"})
	assert_eq((flat["problems"] as Array).size(), 6)
	assert_eq(LibraryBindings.flatten(null, null)["values"], {})
	assert_eq((LibraryBindings.flatten("fire", null)["problems"] as Array).size(), 1)


func test_the_default_biome_takes_a_local_or_a_runtime_id() -> void:
	var compiled := [{"id": "savanna_summer_s1", "biome": "savanna"}]
	for given in ["savanna", "savanna_summer_s1"]:
		var runtime := LibraryBindings.to_runtime("core", {"default_biome": given}, [], compiled)
		assert_eq(runtime["default_biome"], "savanna_summer_s1", given)
	assert_false(
		LibraryBindings.to_runtime("core", {"default_biome": "tundra"}, [], compiled).has(
			"default_biome"
		),
		"a biome that did not compile binds nothing"
	)
	var own := LibraryBindings.to_runtime(
		"mylib",
		{"paint.default": "sand", "fire.ash_surface": "ash", "fire.burnt_biome": "char"},
		["sand"],
		[]
	)
	assert_eq(own["paint.default"], "mylib__sand", "the library's own surface by runtime name")
	assert_eq(own["fire.ash_surface"], "ash", "any other name as written")
	assert_eq(own["fire.burnt_biome"], "mylib__char", "a biome as its palette field")


func test_a_served_library_overrides_the_defaults() -> void:
	_serve()
	assert_eq(LibraryBindings.fire_ash_surface(), "surf__slate", "the library's own surface")
	assert_eq(LibraryBindings.fire_ash_fallback(), "dirt_peat", "unbound keys keep the default")
	assert_eq(LibraryBindings.paint_default(), "surf__boards")
	assert_eq(LibraryBindings.water_defaults(), PackedStringArray(["surf__lilac", "grass"]))
	assert_eq(LibraryBindings.default_biome(), "surf__meadow_summer_s1")
	var plan := FireSweep.plan_for(PaletteLibrary.biomes(BASE), PaletteLibrary.surfaces(BASE))
	assert_eq(plan["surface"], "surf__slate", "fire lays the library's ash")


# ---- architecture ----


func test_the_pure_modules_touch_no_files_and_the_stores_load_no_resources() -> void:
	var forbidden := ["FileAccess", "DirAccess", "EventBus", "ResourceLoader", "get_tree", "load("]
	for module in PURE_MODULES:
		var code := _code("res://utils/library/%s.gd" % module)
		for word: String in forbidden:
			assert_false(word in code, "%s must not use %s" % [module, word])
	var store := _code("res://utils/library/surface_store.gd")
	for word: String in [
		"preload(", "ClassDB", "set_script", "Script.new", "load_threaded", "EventBus"
	]:
		assert_false(word in store, "surface_store must not use %s" % word)
	assert_false("\tload(" in store or " load(" in store, "surface_store must not call load()")
	assert_false("ResourceLoader" in store, "SurfaceStore never uses ResourceLoader")
	assert_false("DirAccess" in store, "the store lists nothing")


func _code(path: String) -> String:
	var code := ""
	for line in FileAccess.get_file_as_string(path).split("\n"):
		if not line.strip_edges().begins_with("#"):
			code += line + "\n"
	return code
