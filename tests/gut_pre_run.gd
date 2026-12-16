extends GutHookScript

## GUT's pre-run hook, named by every tests/.gutconfig*.json beside the post-run one. GUT has no
## per-script hook, but its `start_script` signal fires before each script's instance is made (and
## before its before_all), and this hook, which GUT runs once before the first script, connects to
## it. Each script therefore starts from the fresh painter state (PainterStateReset.classic) no
## matter which scripts ran before it in the process: shard count, order and a leaking test do not
## matter, and a script written tomorrow is covered without being touched.
##
## It also lets every script edit maps without a terrain section through the editor
## (TerraEditor.sectionless_edits_for_tests), as the tests of the document-editing code need; the
## game refuses those edits, and the scripts that test the refusal clear the flag themselves and
## set it back. The flag is a watched switch, so a script that leaves it cleared is named.
##
## Between two scripts it also checks what the finished one left (check_finished):
##   - painter state a level environment sets as a side effect (PainterStateReset.dirty): a line
##     names the items and the script, and the reset puts them back;
##   - a watched switch (PainterStateReset.switches, statics only a test changes) left changed: a
##     "[state guard]" line names the switch and the script, the switch is put back, and the
##     post-run hook (tests/gut_post_run.gd) fails the run. The sharded runner prints those lines
##     with the failing tests.

const GUARD := "[state guard]"

## The guard lines of this run, one per switch a script left changed.
var leaks := PackedStringArray()
var _running := ""


func run() -> void:
	PainterStateReset.classic()
	TerraEditor.sectionless_edits_for_tests = true
	PainterStateReset.remember_switches()
	gut.start_script.connect(_on_start_script)


## Checks what the script that ran last left behind and puts it back. The post-run hook calls it
## once more for the last script of the run.
func check_finished() -> void:
	if _running == "":
		return
	var leaked := PainterStateReset.dirty()
	if not leaked.is_empty():
		# print, not gut.logger.info: GUT's own info lines are off at the runs' log level.
		print("[gut_pre_run] painter state left by %s: %s" % [_running, ", ".join(leaked)])
	for change in PainterStateReset.changed_switches():
		var line := (
			"%s %s left %s; restore it in its after_each or after_all" % [GUARD, _running, change]
		)
		leaks.append(line)
		print(line)
	PainterStateReset.restore_switches()
	PainterStateReset.classic()


func _on_start_script(script) -> void:
	check_finished()
	_running = script.get_filename_and_inner()
