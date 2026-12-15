extends GutTest

## The file size cap, measured in code lines. A script may be long because it explains itself:
## a class header that states the model and a doc comment per function are the repo's house
## style, and a limit that counted them would push authors to cut the explanation or to split a
## file into satellites that take their parent as an argument. So the cap counts code only: a
## line that is not blank and whose stripped text does not start with "#". (A line inside a
## multi-line string counts as code.)
##
## gdlint's max-file-lines counts every line and has no code-only option, so .gdlintrc keeps it
## as a plain ceiling on total lines and this test holds the real limit. A file near the limit
## is split by responsibility into pieces that each own a part of the model.
##
## Pure file reading, no scene tree; it belongs to the full run only, not to a named subset.

## The most code lines one script may hold.
const LIMIT := 1000
## The folders the cap covers, scanned recursively for .gd files.
const ROOTS := [
	"res://autoloads",
	"res://scenes",
	"res://utils",
	"res://resources",
	"res://painter",
	"res://themes",
	"res://tools",
	"res://tests/unit",
]
## Folders under a root the cap leaves out: git ignores them, so they hold one checkout's own
## scratch scripts and a file there must not fail another checkout's run.
const UNTRACKED := ["res://tools/render_jobs/local"]
## How many of the largest files the headroom report prints.
const REPORT_COUNT := 5

## The measurement, taken once: [path, code lines] largest first.
var _rows: Array = []


## The code lines in a script's text: not blank, and not starting with "#" once stripped.
static func count_code_lines(text: String) -> int:
	var count := 0
	for line in text.split("\n"):
		var stripped := line.strip_edges()
		if not stripped.is_empty() and not stripped.begins_with("#"):
			count += 1
	return count


## Every .gd path under a folder, recursively.
func _collect(dir_path: String, into: PackedStringArray) -> void:
	if dir_path in UNTRACKED:
		return
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return
	for sub in dir.get_directories():
		_collect(dir_path.path_join(sub), into)
	for file_name in dir.get_files():
		if file_name.ends_with(".gd"):
			into.append(dir_path.path_join(file_name))


func before_all() -> void:
	_rows = _measure_all()


## [path, code lines] for every covered script, largest first.
func _measure_all() -> Array:
	var paths := PackedStringArray()
	for root in ROOTS:
		_collect(root, paths)
	var rows: Array = []
	for path in paths:
		var file := FileAccess.open(path, FileAccess.READ)
		if file == null:
			continue
		rows.append([path, count_code_lines(file.get_as_text())])
	rows.sort_custom(func(a: Array, b: Array) -> bool: return a[1] > b[1])
	return rows


func test_counts_code_and_not_comments_or_blanks() -> void:
	var text := "extends Node\n\n## doc\n# note\n\tvar a := 1  # trailing\n\t# indented\n\r\nvar b\r\n"
	assert_eq(count_code_lines(text), 3)


func test_scan_finds_scripts() -> void:
	assert_gt(_rows.size(), 100, "the scan found the project's scripts")


func test_scan_leaves_out_untracked_folders() -> void:
	var found := PackedStringArray()
	for row in _rows:
		var path: String = row[0]
		for folder: String in UNTRACKED:
			if path.begins_with(folder + "/"):
				found.append(path)
	assert_eq(found.size(), 0, "scanned under an untracked folder: %s" % ", ".join(found))


func test_no_script_exceeds_the_code_line_limit() -> void:
	var over := 0
	for row in _rows:
		if row[1] <= LIMIT:
			break
		over += 1
		var path: String = row[0]
		fail_test(
			(
				"%s has %d code lines (limit %d): split it by responsibility"
				% [path.trim_prefix("res://"), row[1], LIMIT]
			)
		)
	if over == 0:
		pass_test("every script is within %d code lines" % LIMIT)


func test_report_the_largest_scripts() -> void:
	for i in mini(REPORT_COUNT, _rows.size()):
		var path: String = _rows[i][0]
		gut.p("code lines %5d  %s" % [_rows[i][1], path.trim_prefix("res://")])
	assert_gt(_rows.size(), 0)
