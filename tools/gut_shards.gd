extends SceneTree

## Runs a GUT config's scripts split across several Godot processes at once, for a full run
## in a fraction of the serial time:
##
##   godot --headless --path <project> --script res://tools/gut_shards.gd -- [-n=<shards>]
##       [-gconfig=<config, default tests/.gutconfig.json>] [--write-times]
##
## Each shard is an ordinary GUT command-line run on a disjoint list of scripts, with its own
## config, engine log and JUnit file under user://gut_shards/, and its own test data root
## (Paths.gut_data_root keys it by process id), so no two shards write the same store. The
## default shard count is half the logical processors, at most MAX_DEFAULT_SHARDS.
##
## Scripts are dealt longest first onto the shard with the least time so far. The weights are
## the per-script times of the last sharded run on this machine (user://gut_shards/times.json)
## or, on a clean machine such as CI, the committed table tests/gut_times.json, which lists the
## scripts of a second or more and weighs every other script at its "*" entry. `--write-times`
## rewrites that table from this run. Inside a shard the scripts keep the serial run's
## (alphabetical) order unless `--order=reverse|rotated` asks for a hostile one. One script never
## splits, so the longest script bounds the wall time.
##
## `--part=<i>/<k>` deals the scripts onto shards times k shards and runs only part i's share of
## them (every k-th shard from the i-th), so k machines each run 1/k of one deal: CI's two test
## legs. `--slowest=<count>` prints that many of the run's slowest scripts after the totals.
##
## When every shard has exited, the runner prints one line per shard, each failing test with
## its first message, and the totals, then exits 1 when a shard failed, crashed or hung. A
## shard still running after HANG_S is killed and counts as failed. Killing the runner itself
## leaves its shards running: stop them by process id.
##
## Two runners must not overlap: every worktree without its own user folder shares user://, so a
## second run overwrites the first one's shard files and the tests' fixed scratch folders, and
## the first reports a cluster of failures that are nobody's (as in test_surface_store).
## A runner therefore writes LOCK_FILE with the time, refreshes it every LOCK_REFRESH_S and
## removes it at the end; a runner that finds one younger than LOCK_LIVE_S refuses to start
## (exit 2) instead of corrupting the other. A killed runner's lock goes stale by itself.

const OUT_DIR := "user://gut_shards/"
const LOCK_FILE := "user://gut_shards/runner.lock"
const LOCK_REFRESH_S := 5.0
const LOCK_LIVE_S := 20.0
const TIMES_FILE := "user://gut_shards/times.json"
const COMMITTED_TIMES := "res://tests/gut_times.json"
const DEFAULT_CONFIG := "res://tests/.gutconfig.json"
const GUT_CMDLN := "res://addons/gut/gut_cmdln.gd"
const MAX_DEFAULT_SHARDS := 8
## The committed table names the scripts at or above this many seconds.
const COMMIT_MIN_S := 1.0
## Run orders inside a shard (`--order=`): the serial run's, and two hostile ones.
const ORDER_ALPHABETICAL := "alphabetical"
const ORDER_REVERSE := "reverse"
const ORDER_ROTATED := "rotated"
const POLL_S := 0.2
const POLL_FPS := 10
const HANG_S := 900.0
## Lines of a crashed shard's log the runner prints.
const CRASH_TAIL_LINES := 40
## Keys copied from the base config into every shard's config.
const CONFIG_KEYS := [
	"prefix", "suffix", "pre_run_script", "post_run_script", "log_level", "double_strategy"
]
const NativeSyncGuard := preload("res://tools/native_sync_guard.gd")


func _initialize() -> void:
	# The runner only polls its shards: uncapped, its idle frames would spin a core.
	Engine.max_fps = POLL_FPS
	var native_guard := NativeSyncGuard.check_project("gut_shards")
	if String(native_guard.get("action", "ok")) == "fail":
		quit(2)
		return
	var opts := parse_args(OS.get_cmdline_user_args(), OS.get_processor_count())
	var base := _read_json(str(opts.config))
	if base.is_empty():
		printerr("gut_shards: cannot read the config %s" % opts.config)
		quit(2)
		return
	var scripts := collect_scripts(base)
	var times := _read_json(TIMES_FILE)
	if times.is_empty():
		times = _read_json(COMMITTED_TIMES)
	var parts := int(opts.parts)
	var dealt := partition(scripts, times, int(opts.shards) * parts)
	var shards := part_of(dealt, int(opts.part), parts)
	if parts > 1:
		var share := [opts.part, parts, shards.size(), dealt.size()]
		print("gut_shards: part %d of %d, %d of %d shards" % share)
	for shard: Dictionary in shards:
		shard.scripts = ordered(shard.scripts, str(opts.order))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	if FileAccess.file_exists(LOCK_FILE):
		var held := FileAccess.get_file_as_string(LOCK_FILE)
		if lock_is_live(held, Time.get_unix_time_from_system()):
			printerr(
				(
					(
						"gut_shards: another sharded run holds %s (%s); two runs overwrite each "
						+ "other's files in the shared user folder. Wait for it, or delete the file "
						+ "if no run is alive."
					)
					% [ProjectSettings.globalize_path(LOCK_FILE), held.strip_edges()]
				)
			)
			quit(2)
			return
	_touch_lock()
	var start_ms := Time.get_ticks_msec()
	for i in shards.size():
		_start_shard(shards[i], i, base)
	await _wait_for(shards)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(LOCK_FILE))
	var wall_s := (Time.get_ticks_msec() - start_ms) / 1000.0
	var ok := _report(shards, wall_s)
	var measured := {}
	for shard: Dictionary in shards:
		measured.merge(shard.get("result", {}).get("times", {}), true)
	_write_json(TIMES_FILE, times.merged(measured, true))
	for line in slowest(measured, int(opts.slowest)):
		print(line)
	# A part's run measured only its share, so it never rewrites the whole table.
	if opts.write_times and ok and parts == 1:
		_write_json(COMMITTED_TIMES, committed_table(measured))
	quit(0 if ok else 1)


## The shards of part `part` (1-based) of `parts`: every parts-th shard of `shards` from the
## part's own index, so each part gets one of the heaviest shards' first picks. All of them when
## `parts` is 1 or `part` is out of range.
static func part_of(shards: Array, part: int, parts: int) -> Array:
	if parts <= 1 or part < 1 or part > parts:
		return shards
	var out := []
	for i in range(part - 1, shards.size(), parts):
		out.append(shards[i])
	return out


## The `count` slowest scripts of `times` (path to seconds), one line each, under a heading; empty
## when `count` is 0.
static func slowest(times: Dictionary, count: int) -> PackedStringArray:
	var out := PackedStringArray()
	if count <= 0:
		return out
	var items := []
	for path in times:
		items.append([float(times[path]), str(path)])
	items.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])
	out.append("slowest %d scripts:" % mini(count, items.size()))
	for item in items.slice(0, count):
		out.append("%8.1f s  %s" % [item[0], item[1]])
	return out


## `scripts` (a shard's, alphabetical) in the run order `order` names: ORDER_ALPHABETICAL as is,
## ORDER_REVERSE last to first, ORDER_ROTATED starting from the middle (the second half, then the
## first). The hostile orders are for proving that no script depends on what ran before it
## (painter-test-reset); an unknown name leaves the order alone.
static func ordered(scripts: PackedStringArray, order: String) -> PackedStringArray:
	var out := PackedStringArray()
	match order:
		ORDER_REVERSE:
			for i in range(scripts.size() - 1, -1, -1):
				out.append(scripts[i])
		ORDER_ROTATED:
			var half := int(scripts.size() / 2.0)
			out.append_array(scripts.slice(half))
			out.append_array(scripts.slice(0, half))
		_:
			out = scripts
	return out


## The options after `--`: `-n=<shards>` (default half of `processors`, at most
## MAX_DEFAULT_SHARDS), `-gconfig=<path>` (a relative path is under res://), `--order=<name>` (see
## ordered), `--part=<i>/<k>` (see part_of; a malformed one runs everything), `--slowest=<count>`
## and `--write-times`.
static func parse_args(args: PackedStringArray, processors: int) -> Dictionary:
	var opts := {
		"shards": clampi(int(processors / 2.0), 1, MAX_DEFAULT_SHARDS),
		"config": DEFAULT_CONFIG,
		"write_times": false,
		"order": ORDER_ALPHABETICAL,
		"part": 1,
		"parts": 1,
		"slowest": 0,
	}
	for arg in args:
		if arg.begins_with("-n="):
			opts.shards = maxi(1, int(arg.substr(3)))
		elif arg.begins_with("--part="):
			var fraction := arg.substr(7).split("/")
			var part := int(fraction[0]) if fraction.size() == 2 else 0
			var parts := int(fraction[1]) if fraction.size() == 2 else 0
			if parts >= 1 and part >= 1 and part <= parts:
				opts.part = part
				opts.parts = parts
		elif arg.begins_with("--slowest="):
			opts.slowest = maxi(0, int(arg.substr(10)))
		elif arg.begins_with("--order="):
			opts.order = arg.substr(8)
		elif arg.begins_with("-gconfig="):
			var path := arg.substr(9)
			var absolute := path.contains("://") or path.is_absolute_path()
			opts.config = path if absolute else "res://" + path
		elif arg == "--write-times":
			opts.write_times = true
	return opts


## Every test script a GUT config names: its `tests` list and the matching files under its
## `dirs` (recursing when `include_subdirs` is set), sorted and without repeats.
static func collect_scripts(config: Dictionary) -> PackedStringArray:
	var found := {}
	for path in config.get("tests", []):
		found[str(path)] = true
	var prefix := str(config.get("prefix", "test_"))
	var suffix := str(config.get("suffix", ".gd"))
	var recurse := bool(config.get("include_subdirs", false))
	for dir in config.get("dirs", []):
		_scan(str(dir), prefix, suffix, recurse, found)
	var out := PackedStringArray(found.keys())
	out.sort()
	return out


static func _scan(dir: String, prefix: String, suffix: String, recurse: bool, found: Dictionary):
	for file in DirAccess.get_files_at(dir):
		if file.begins_with(prefix) and file.ends_with(suffix):
			found[dir.path_join(file)] = true
	if recurse:
		for sub in DirAccess.get_directories_at(dir):
			_scan(dir.path_join(sub), prefix, suffix, recurse, found)


## `scripts` dealt onto `count` shards, longest first onto the lightest shard, weighed by
## `times` (script path to seconds; a script it lacks weighs its "*" entry, else the median).
## Each shard is a dictionary with its sorted `scripts` and its total `weight`; empty shards
## are dropped.
static func partition(scripts: PackedStringArray, times: Dictionary, count: int) -> Array:
	var fallback := float(times.get("*", _median(times.values())))
	var weighted := []
	for path in scripts:
		weighted.append([float(times.get(path, fallback)), path])
	weighted.sort_custom(
		func(a: Array, b: Array) -> bool: return a[0] > b[0] or (a[0] == b[0] and a[1] < b[1])
	)
	var shards := []
	for i in maxi(1, count):
		shards.append({"scripts": PackedStringArray(), "weight": 0.0})
	for item in weighted:
		var best := 0
		for i in range(1, shards.size()):
			if shards[i].weight < shards[best].weight:
				best = i
		shards[best].scripts.append(item[1])
		shards[best].weight += item[0]
	var out := []
	for shard in shards:
		if not shard.scripts.is_empty():
			shard.scripts.sort()
			out.append(shard)
	return out


## True when the text of a lock file ("<unix time> <process id>") is younger than LOCK_LIVE_S at
## `now`; an unreadable or future-dated text is not live (a leftover is never a reason to refuse
## forever).
static func lock_is_live(text: String, now: float) -> bool:
	var stamp := text.strip_edges().get_slice(" ", 0)
	if not stamp.is_valid_float():
		return false
	var age := now - stamp.to_float()
	return age >= 0.0 and age < LOCK_LIVE_S


## Writes the lock file with the time now and this process id.
func _touch_lock() -> void:
	var file := FileAccess.open(LOCK_FILE, FileAccess.WRITE)
	if file != null:
		file.store_string("%.0f %d" % [Time.get_unix_time_from_system(), OS.get_process_id()])
		file.close()


## The committed weights from a run's per-script `times`: each script at or above
## COMMIT_MIN_S to a tenth of a second, and "*", the mean of the rest to a hundredth.
static func committed_table(times: Dictionary) -> Dictionary:
	var table := {}
	var rest := 0.0
	var rest_count := 0
	for path in times:
		var seconds := float(times[path])
		if path == "*":
			continue
		if seconds >= COMMIT_MIN_S:
			table[path] = snappedf(seconds, 0.1)
		else:
			rest += seconds
			rest_count += 1
	table["*"] = snappedf(rest / maxi(rest_count, 1), 0.01)
	return table


static func _median(values: Array) -> float:
	if values.is_empty():
		return 1.0
	var sorted := values.map(func(v) -> float: return float(v))
	sorted.sort()
	return sorted[int(sorted.size() / 2.0)]


func _start_shard(shard: Dictionary, index: int, base: Dictionary) -> void:
	var config := {"dirs": [], "tests": Array(shard.scripts), "include_subdirs": false}
	for key in CONFIG_KEYS:
		if base.has(key):
			config[key] = base[key]
	config["should_exit"] = true
	config["should_exit_on_success"] = true
	var stem := ProjectSettings.globalize_path(OUT_DIR).path_join("shard_%d" % index)
	shard["config"] = stem + ".json"
	shard["log"] = stem + ".log"
	shard["junit"] = stem + ".xml"
	for path in [shard.log, shard.junit]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
	_write_json(shard.config, config)
	var args := PackedStringArray(
		[
			"--headless",
			"--path",
			ProjectSettings.globalize_path("res://"),
			"--log-file",
			shard.log,
			"--script",
			GUT_CMDLN,
			"--",
			"-gconfig=" + shard.config,
			"-gjunit_xml_file=" + shard.junit,
		]
	)
	shard["start_ms"] = Time.get_ticks_msec()
	shard["pid"] = OS.create_process(OS.get_executable_path(), args)


## Wait until every shard has exited, recording each one's wall time; kill a hung one.
func _wait_for(shards: Array) -> void:
	var touched_ms := Time.get_ticks_msec()
	while true:
		if (Time.get_ticks_msec() - touched_ms) / 1000.0 >= LOCK_REFRESH_S:
			_touch_lock()
			touched_ms = Time.get_ticks_msec()
		var running := 0
		for shard: Dictionary in shards:
			if shard.has("wall_s"):
				continue
			var elapsed := (Time.get_ticks_msec() - int(shard.start_ms)) / 1000.0
			if int(shard.pid) > 0 and OS.is_process_running(int(shard.pid)):
				if elapsed < HANG_S:
					running += 1
					continue
				OS.kill(int(shard.pid))
				shard["killed"] = true
			shard["wall_s"] = elapsed
			shard["exit"] = OS.get_process_exit_code(int(shard.pid))
		if running == 0:
			return
		await create_timer(POLL_S).timeout


## Print each shard's line, the failing tests and the totals; true when every shard passed.
func _report(shards: Array, wall_s: float) -> bool:
	var ok := true
	var totals := {"tests": 0, "failing": 0, "pending": 0, "asserts": 0}
	var failures := PackedStringArray()
	var summed_s := 0.0
	for i in shards.size():
		var shard: Dictionary = shards[i]
		var result := read_junit(str(shard.junit))
		shard["result"] = result
		summed_s += float(shard.wall_s)
		for key in totals:
			totals[key] += int(result.get(key, 0))
		failures.append_array(result.get("failures", PackedStringArray()))
		var killed: bool = shard.get("killed", false)
		var passed: bool = int(shard.exit) == 0 and not killed and result.has("tests")
		# GUT drops a script that does not parse and still exits 0 (two scripts with 14 tests
		# went unnoticed for days), so a dropped script fails its shard.
		var dropped := ignored_scripts(str(shard.log))
		for dropped_line in dropped:
			failures.append("not run (GUT ignored the script): " + dropped_line)
		passed = passed and dropped.is_empty()
		# A script that left a watched switch changed fails its shard through the post-run hook's
		# exit code; its guard lines name the script and the switch.
		for leak_line in guard_lines(str(shard.log)):
			failures.append(leak_line)
		ok = ok and passed
		var line := (
			"shard %d: %d scripts, %d tests, %d failing, %d pending, %.1f s, exit %d"
			% [
				i + 1,
				shard.scripts.size(),
				int(result.get("tests", 0)),
				int(result.get("failing", 0)),
				int(result.get("pending", 0)),
				float(shard.wall_s),
				int(shard.exit),
			]
		)
		var factor := timing_factor(str(shard.log))
		if not factor.is_empty():
			line += ", timing factor " + factor
		if killed:
			line += ", killed after %d s" % int(HANG_S)
		var crash := crashed(int(shard.exit), killed, result)
		if not passed:
			line += ", log " + str(shard.log)
		if crash:
			line += ", CRASHED (exit 0x%08X)" % (int(shard.exit) & 0xFFFFFFFF)
		print(line)
		if not passed:
			_keep_failed_log(str(shard.log), i + 1, crash)
	for line in failures:
		print("FAILED " + line)
	print(
		(
			"gut_shards: %d tests, %d failing, %d pending, %d asserts; %s in %.1f s wall (%.1f s summed)"
			% [
				totals.tests,
				totals.failing,
				totals.pending,
				totals.asserts,
				"passed" if ok else "FAILED",
				wall_s,
				summed_s,
			]
		)
	)
	return ok


## True when a shard ended without a verdict: killed, or an exit code that is neither GUT's pass
## (0) nor its failure (1), or no JUnit file. A crash of the engine (an access violation is exit
## 0xC0000005, -1073741819 as a signed code) lands here.
static func crashed(exit_code: int, killed: bool, result: Dictionary) -> bool:
	return killed or exit_code not in [0, 1] or not result.has("tests")


## Keeps a failed shard's log where the next run does not delete it
## (user://gut_shards/failed_shard_<n>.log, overwritten by the next failure of that shard
## number) and, for a crash, prints its last CRASH_TAIL_LINES lines: the test GUT started last
## and the engine's backtrace are there (an intermittent crash would be lost if the next run
## removed the log).
func _keep_failed_log(log_path: String, number: int, crash: bool) -> void:
	if not FileAccess.file_exists(log_path):
		return
	var kept := ProjectSettings.globalize_path(OUT_DIR).path_join("failed_shard_%d.log" % number)
	DirAccess.copy_absolute(log_path, kept)
	if crash:
		print("--- last %d lines of %s ---" % [CRASH_TAIL_LINES, kept])
		for line in tail_lines(FileAccess.get_file_as_string(log_path), CRASH_TAIL_LINES):
			print(line)
		print("--- end of log ---")


## The last `count` non-empty lines of `text`.
static func tail_lines(text: String, count: int) -> PackedStringArray:
	var lines := PackedStringArray()
	for line in text.split("\n"):
		if not line.strip_edges().is_empty():
			lines.append(line.trim_suffix("\r"))
	return lines.slice(maxi(0, lines.size() - count))


## The factor a shard's TimingBudget measured (tests/unit/timing_budget.gd prints one
## "TimingBudget: calibration ..., factor <x>" line per process), as printed; empty when the log
## has none (no timed test ran in that shard).
static func timing_factor(log_path: String) -> String:
	if not FileAccess.file_exists(log_path):
		return ""
	for line in FileAccess.get_file_as_string(log_path).split("\n"):
		if line.begins_with("TimingBudget:") and ", factor " in line:
			return line.get_slice(", factor ", 1).strip_edges()
	return ""


## The "Ignoring script ..." lines of a shard's GUT log (a script that failed to parse); empty when
## the log is missing or has none.
static func ignored_scripts(log_path: String) -> PackedStringArray:
	var out := PackedStringArray()
	if not FileAccess.file_exists(log_path):
		return out
	for line in FileAccess.get_file_as_string(log_path).split("\n"):
		if "Ignoring script" in line:
			out.append(line.strip_edges())
	return out


## The "[state guard]" lines of a shard's GUT log (tests/gut_pre_run.gd prints one per switch a
## script left changed), each once; empty when the log is missing or has none.
static func guard_lines(log_path: String) -> PackedStringArray:
	var out := PackedStringArray()
	if not FileAccess.file_exists(log_path):
		return out
	for line in FileAccess.get_file_as_string(log_path).split("\n"):
		var at := line.find("[state guard]")
		if at >= 0:
			var trimmed := line.substr(at).strip_edges()
			if not out.has(trimmed):
				out.append(trimmed)
	return out


## A GUT JUnit file's counts (`tests`, `failing`, `pending`, `asserts`), its `failures` (one
## "script::test: message" line each) and its per-script `times`; empty when it is missing.
static func read_junit(path: String) -> Dictionary:
	var parser := XMLParser.new()
	if not FileAccess.file_exists(path) or parser.open(path) != OK:
		return {}
	var out := {
		"tests": 0,
		"failing": 0,
		"pending": 0,
		"asserts": 0,
		"failures": PackedStringArray(),
		"times": {},
	}
	var script := ""
	var test := ""
	var in_failure := false
	while parser.read() == OK:
		var kind := parser.get_node_type()
		if kind == XMLParser.NODE_ELEMENT:
			var tag := parser.get_node_name()
			in_failure = tag == "failure"
			if tag == "testsuite":
				script = "res://" + parser.get_named_attribute_value_safe("name")
				out.times[script] = float(parser.get_named_attribute_value_safe("time"))
			elif tag == "testcase":
				test = parser.get_named_attribute_value_safe("name")
				out.tests += 1
				out.asserts += int(parser.get_named_attribute_value_safe("assertions"))
				var status := parser.get_named_attribute_value_safe("status")
				if status == "fail":
					out.failing += 1
				elif status == "pending":
					out.pending += 1
		elif kind == XMLParser.NODE_CDATA and in_failure:
			var message := parser.get_node_data().strip_edges().replace("\n", " ")
			out.failures.append("%s::%s: %s" % [script, test, message.left(300)])
			in_failure = false
	return out


static func _read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed if parsed is Dictionary else {}


static func _write_json(path: String, data: Dictionary) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify(data, "\t", true) + "\n")
