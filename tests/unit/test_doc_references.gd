extends GutTest

## Reference docs describe the system as it is, so every repo path and every class they name
## must exist. A rename or a deletion that leaves a doc pointing at nothing fails here instead of
## sending a reader to a dead end. Each failure prints as
## `doc:line: `token` (path or class) not found`.
##
## What is checked, in the docs listed in CHECKED_DOCS (fenced code blocks are skipped):
## - Paths: a backticked token that starts with a top-level folder of the repo (TOP_FOLDERS) or
##   `res://`. It passes when the file or folder exists. A trailing `:line`, `::member` or `#anchor`
##   is dropped. A token with a glob, a `<placeholder>`, a `...` or a `{brace set}` passes when the
##   folder part before it exists. A token under IGNORED_PLACES (built or fetched places) always
##   passes. A token under UNTRACKED_FOLDERS passes when it names a folder; a FILE there fails,
##   because a reader of a checkout cannot open it.
## - Links: a Markdown link target that is not a URL or a bare anchor passes when the file exists
##   relative to the doc's folder or to the repo root.
## - Classes: a backticked token that is one PascalCase identifier with at least two humps
##   (`LibraryRegistry`), or any PascalCase identifier followed by a member (`Paths.user_root`,
##   `Paths.user_root()`). ALL-CAPS tokens (constants, enum values) and file names (`Foo.gd`) are
##   skipped, and so is a one-hump word with no member (`Godot`, `Markdown`): prose, not a class.
##   The identifier passes when it is a global script class, an engine class, a built-in type, an
##   autoload, one of KNOWN_NAMES, the CamelCase name of a script or scene file (`AssetStreamer`
##   for asset_streamer.gd, which has no class_name), an enum or inner class declared in a script,
##   or a quoted name a script or scene uses (a node or theme variation such as `LevelMap`). The
##   member is not checked. The declaration and quoted-name index reads the scripts once, on the
##   first token that needs it (about a second).
##
## CURRENT_PATH_DOCS are system docs held to the same rules for their "## Current path" block
## only (the line range from that heading to the next "## "), since the rest of each mixes
## reference text with dated logs that rightly name things since removed.
##
## The build logs under docs/history/ are in neither list: a log records the work of its time and
## may name paths and classes that no longer exist.
##
## To hold another doc to this test, add its path to CHECKED_DOCS and fix what it prints; the
## doc's description of the system must then stay free of dated logs.

const CHECKED_DOCS := [
	"res://README.md",
	"res://AGENTS.md",
	"res://CLAUDE.md",
	"res://docs/README.md",
	"res://docs/GLOSSARY.md",
	"res://docs/ARCHITECTURE.md",
	"res://docs/CONVENTIONS.md",
	"res://docs/TESTING.md",
	"res://docs/CI.md",
	"res://docs/VALIDATION_BRIDGE.md",
	"res://docs/NETWORKING.md",
	"res://docs/MAP_AUTHORING.md",
	"res://docs/systems/README.md",
	"res://docs/systems/lazy_loading.md",
	"res://tools/README.md",
]

## System docs held to the test for their "## Current path" block only: the rest of each doc
## mixes reference text with dated logs.
const CURRENT_PATH_DOCS := [
	"res://docs/systems/authored_terrain.md",
	"res://docs/systems/painter.md",
	"res://docs/systems/scatter.md",
	"res://docs/systems/structures.md",
	"res://docs/systems/terraform.md",
	"res://docs/systems/water.md",
]

const TOP_FOLDERS := [
	"autoloads/",
	"scenes/",
	"utils/",
	"resources/",
	"painter/",
	"themes/",
	"tests/",
	"tools/",
	"docs/",
	"native/",
	"shaders/",
	"assets/",
	"libraries/",
	"addons/",
	".github/",
	".claude/",
	".cursor/",
]

## Gitignored folders a doc may name as a folder, but never cite a file in: a reader of a checkout
## cannot open it.
const UNTRACKED_FOLDERS := {
	"docs/plans/": "gitignored planning notes and card handoffs",
	"docs/superpowers/": "gitignored planning workspace",
}

## Built or fetched places docs name, so a clean checkout lacks them.
const IGNORED_PLACES := {
	"native/bin/": "built native library, copied into a checkout",
	"native/godot-cpp/": "git submodule, empty until fetched",
	"tools/mcp/dist/": "compiled bridge server, built by npm",
	"tools/mcp/node_modules/": "npm dependencies of the bridge server",
	"tools/render_jobs/local/": "gitignored one-use render jobs",
	"tools/render_jobs/out/": "render job output",
}

## Names that are real but that a headless run cannot resolve: the product name, and classes the
## native library registers.
const KNOWN_NAMES := {
	"TTSim": "the product and export name",
	"TerraDerive": "native terrain core class, registered by the native library",
	"SteamAlt": "name of the Sandboxie box the Steam test pair runs in (external tool)",
	"OpenFilePath": "Sandboxie configuration key (external tool)",
}

## Folders whose scripts and scenes the lookups read: file names, enums, inner classes
## (`State` in `Root.State`) and quoted names (a node or theme variation the code names).
const SCRIPT_ROOTS := [
	"res://autoloads",
	"res://scenes",
	"res://utils",
	"res://resources",
	"res://painter",
	"res://themes",
	"res://tools",
	"res://addons/validation_bridge",
]

const FILE_EXTENSIONS := [
	"gd",
	"tscn",
	"tres",
	"md",
	"json",
	"gdshader",
	"glb",
	"png",
	"cfg",
	"txt",
	"cpp",
	"rs",
	"yml",
	"sh",
	"ps1",
	"mdc",
]

var _class_pattern := RegEx.new()
var _code_pattern := RegEx.new()
var _link_pattern := RegEx.new()
var _classes := {}
## Snake-case base names of every script and scene under SCRIPT_ROOTS: a doc may call a script
## by its CamelCase name (`AssetStreamer` for asset_streamer.gd) when it has no class_name.
var _file_names := {}
## Enum and inner class names declared in those scripts, built on the first lookup that needs it.
var _declared := {}
var _declared_built := false


func before_all() -> void:
	_code_pattern.compile("`([^`\\n]+)`")
	_link_pattern.compile("\\]\\(([^)\\s]+)")
	_class_pattern.compile("^([A-Z][A-Za-z0-9]*)((?:\\.[A-Za-z_][A-Za-z0-9_]*)*)(?:\\(.*\\))?$")
	for entry in ProjectSettings.get_global_class_list():
		_classes[String(entry["class"])] = true
	for index in Variant.Type.TYPE_MAX:
		_classes[type_string(index)] = true
	for property in ProjectSettings.get_property_list():
		var setting := String(property["name"])
		if setting.begins_with("autoload/"):
			_classes[setting.trim_prefix("autoload/")] = true
	for known in KNOWN_NAMES:
		_classes[known] = true
	for root in SCRIPT_ROOTS:
		_index_files(root)
	_index_files("res://tests")


func _index_files(folder: String) -> void:
	var dir := DirAccess.open(folder)
	if dir == null:
		return
	for file_name in dir.get_files():
		if file_name.ends_with(".gd") or file_name.ends_with(".tscn"):
			_file_names[file_name.get_basename()] = true
	for sub in dir.get_directories():
		_index_files(folder.path_join(sub))


func _index_declarations(folder: String, pattern: RegEx) -> void:
	var dir := DirAccess.open(folder)
	if dir == null:
		return
	for file_name in dir.get_files():
		if file_name.ends_with(".gd") or file_name.ends_with(".tscn"):
			var text := FileAccess.get_file_as_string(folder.path_join(file_name))
			for hit in pattern.search_all(text):
				_declared[hit.get_string(1) + hit.get_string(2)] = true
	for sub in dir.get_directories():
		_index_declarations(folder.path_join(sub), pattern)


## Every failure in one doc as "doc:line: `token` (path or class) not found". A non-empty
## `section` limits the scan to the lines under the "## <section>" heading, up to the next "## ".
func scan_doc(doc: String, section := "") -> PackedStringArray:
	var failures := PackedStringArray()
	var text := FileAccess.get_file_as_string(doc)
	var in_fence := false
	var in_section := section.is_empty()
	var line_number := 0
	for line in text.split("\n"):
		line_number += 1
		if not section.is_empty() and not in_fence and line.begins_with("## "):
			in_section = line.trim_prefix("## ").strip_edges() == section
		if not in_section:
			continue
		if line.strip_edges().begins_with("```"):
			in_fence = not in_fence
			continue
		if in_fence:
			continue
		var bad: Array = []
		for hit in _code_pattern.search_all(line):
			var token := hit.get_string(1).strip_edges()
			if _is_path_token(token):
				if not _path_exists(token):
					bad.append(token)
			elif _is_class_token(token) and not _class_known(token):
				bad.append(token)
		for hit in _link_pattern.search_all(line):
			var target := hit.get_string(1)
			if not _link_exists(doc, target):
				bad.append(target)
		for token in bad:
			failures.append("%s:%d: `%s` (path or class) not found" % [doc, line_number, token])
	return failures


func _is_path_token(token: String) -> bool:
	if token.begins_with("res://"):
		return true
	for folder in TOP_FOLDERS:
		if token.begins_with(folder):
			return true
	return false


## The token as a path under res:// without line, member or anchor suffixes.
func _clean_path(token: String) -> String:
	var path := token.trim_prefix("res://").get_slice(" ", 0)
	for separator in ["::", "#", ":"]:
		path = path.get_slice(separator, 0)
	return path.rstrip(".,;)")


func _path_exists(token: String) -> bool:
	var path := _clean_path(token)
	for place in UNTRACKED_FOLDERS:
		if path.begins_with(place):
			return path.ends_with("/") or path.get_extension().is_empty()
	for place in IGNORED_PLACES:
		if path.begins_with(place):
			return true
	var cut := path.length()
	for mark in ["*", "<", "{", "..."]:
		var at := path.find(mark)
		if at != -1:
			cut = mini(cut, at)
	if cut < path.length():
		path = path.substr(0, cut)
		var slash := path.rfind("/")
		path = path.substr(0, slash) if slash != -1 else ""
		return path.is_empty() or _exists("res://" + path)
	return _exists("res://" + path.trim_suffix("/"))


func _exists(res_path: String) -> bool:
	return FileAccess.file_exists(res_path) or DirAccess.dir_exists_absolute(res_path)


func _link_exists(doc: String, target: String) -> bool:
	if target.contains("://") or target.begins_with("#") or target.begins_with("mailto:"):
		return true
	var path := target.get_slice("#", 0)
	if path.is_empty():
		return true
	var relative := doc.get_base_dir().path_join(path).simplify_path()
	return _exists(relative) or _exists("res://" + path.trim_suffix("/"))


func _is_class_token(token: String) -> bool:
	var found := _class_pattern.search(token)
	if found == null:
		return false
	var members := found.get_string(2)
	if not members.is_empty() and FILE_EXTENSIONS.has(members.get_extension()):
		return false
	var identifier := found.get_string(1)
	if identifier == identifier.to_upper():
		return false
	if members.is_empty():
		return _hump_count(identifier) >= 2
	return true


## Capital letters after the first character: `Painter` has none, `LibraryRegistry` has one.
func _hump_count(word: String) -> int:
	var count := 1
	for index in range(1, word.length()):
		var character := word[index]
		if character != character.to_lower():
			count += 1
	return count


func _class_known(token: String) -> bool:
	var identifier := _class_pattern.search(token).get_string(1)
	if _classes.has(identifier) or ClassDB.class_exists(identifier):
		return true
	if _file_names.has(identifier.to_snake_case()):
		return true
	if not _declared_built:
		_declared_built = true
		var pattern := RegEx.new()
		pattern.compile("(?m)^\\s*(?:enum|class)\\s+([A-Z][A-Za-z0-9_]*)|\"([A-Z][A-Za-z0-9]*)\"")
		for root in SCRIPT_ROOTS:
			_index_declarations(root, pattern)
	return _declared.has(identifier)


func test_the_checked_docs_exist() -> void:
	for doc in CHECKED_DOCS:
		assert_true(FileAccess.file_exists(doc), "%s exists" % doc)


func test_known_names_have_reasons() -> void:
	for known in KNOWN_NAMES:
		assert_false(String(KNOWN_NAMES[known]).is_empty(), known)
	for place in IGNORED_PLACES:
		assert_false(String(IGNORED_PLACES[place]).is_empty(), place)
	for place in UNTRACKED_FOLDERS:
		assert_false(String(UNTRACKED_FOLDERS[place]).is_empty(), place)


func test_the_scan_flags_missing_paths_and_classes() -> void:
	assert_true(_path_exists("docs/ARCHITECTURE.md"))
	assert_true(_path_exists("res://docs/ARCHITECTURE.md:12"))
	assert_true(_path_exists("tests/unit/test_*.gd"))
	assert_true(_path_exists("docs/plans/"))
	assert_false(_path_exists("docs/plans/some-plan.md"))
	assert_false(_path_exists("utils/no_such_file_anywhere.gd"))
	assert_false(_path_exists("utils/nowhere/<name>/x.gd"))
	assert_true(_class_known("LibraryRegistry"))
	assert_true(_class_known("Vector3.ZERO"))
	assert_false(_class_known("NoSuchThingAnywhere"))
	assert_false(_is_class_token("Godot"))
	assert_true(_is_class_token("Paths.user_root()"))
	assert_false(_is_class_token("Foo.gd"))


func test_reference_docs_name_only_existing_paths_and_classes() -> void:
	for doc in CHECKED_DOCS:
		var failures := scan_doc(doc)
		assert_eq(failures.size(), 0, "%s\n%s" % [doc, "\n".join(failures)])


func test_current_path_blocks_name_only_existing_paths_and_classes() -> void:
	for doc in CURRENT_PATH_DOCS:
		var failures := scan_doc(doc, "Current path")
		assert_eq(failures.size(), 0, "%s\n%s" % [doc, "\n".join(failures)])
