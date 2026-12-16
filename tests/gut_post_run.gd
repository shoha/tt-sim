extends GutHookScript

## GUT's post-run hook, named by every tests/.gutconfig*.json: checks the state the last script
## left (the pre-run hook checks every other script when the next one starts) and fails the run
## when any script left a watched switch changed (PainterStateReset.switches), then deletes the
## test data root the run used. A GUT command-line run has its own (Paths.gut_data_root,
## user://_test_roots/gut_<process id>/), so no test writes the real user's levels, settings, asset
## cache or packs; this removes what the tests wrote there once the run is over. It deletes only
## the root the engine arguments name, never the one DATA_ROOT holds when the run ends.


func run() -> void:
	_fail_on_leaked_switches()
	var root := Paths.gut_data_root(OS.get_cmdline_args(), OS.get_process_id())
	if root == "":
		return
	if not Paths.remove_test_data_root(root):
		gut.logger.error("Could not delete the GUT test data root %s" % root)


func _fail_on_leaked_switches() -> void:
	var pre: Object = gut.get_pre_run_script_instance()
	if pre == null or not pre.has_method("check_finished"):
		return
	pre.check_finished()
	var leaks: PackedStringArray = pre.get("leaks")
	if leaks.is_empty():
		return
	for line in leaks:
		gut.logger.error(line)
	set_exit_code(1)
