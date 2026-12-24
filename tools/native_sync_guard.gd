extends RefCounted

## Shared startup staleness guard for CLI runners (`gut_shards.gd` and `render_jobs/run.gd`).
## Uses only Godot built-ins (no autoloads or game class_names) so `--script` launchers compile
## cleanly before autoloads exist.

const ALL_NATIVE_CLASSES: Array[StringName] = [
	&"TerraDerive",
	&"TTScatterNative",
	&"TTMannerNative",
	&"TTMapCodecNative",
	&"TTVisibilityNative",
	&"TTWaterBodiesNative",
	&"TTTreeTablesNative",
	&"TTFireNative",
]
const FIX_COMMAND := "python3 tools/native_sync.py --build"
const TERRA_CORE_SOURCE := "res://utils/terraform/terra_core.gd"
const SYNC_SCRIPT_REL := "tools/native_sync.py"
const GDEXT_REL := "native/tt_scatter.gdextension"
const NATIVE_BIN_REL := "native/bin"


## True when running inside a CI environment where native/bin/ comes from downloaded artifacts.
static func is_ci_env() -> bool:
	return (
		not OS.get_environment("CI").is_empty()
		or not OS.get_environment("GITHUB_ACTIONS").is_empty()
	)


## Pure evaluation of `tools/native_sync.py --check --json` output.
## Returns {"action": "ok" | "warn" | "fail", "message": String}.
static func evaluate_stamp_check(check: Dictionary, is_ci: bool) -> Dictionary:
	var status := String(check.get("status", ""))
	var fix := String(check.get("fix_command", FIX_COMMAND))
	if status == "fresh" or status.is_empty():
		return {"action": "ok", "message": ""}
	if status == "missing":
		var has_gdext := bool(check.get("gdextension_present", false))
		var has_bin := bool(check.get("binary_present", false))
		if has_gdext and not has_bin:
			var expected := String(check.get("expected_lib", NATIVE_BIN_REL))
			return {
				"action": "fail",
				"message":
				"%s exists without compiled library (%s). Run: %s" % [GDEXT_REL, expected, fix],
			}
		return {"action": "ok", "message": ""}
	if status == "stale":
		var reason := String(check.get("reason", "stale"))
		if reason == "missing_stamp":
			if is_ci:
				return {"action": "ok", "message": ""}
			return {
				"action": "warn",
				"message": "native/bin/ has no .build_stamp (binary may be stale). Run: %s" % fix,
			}
		var built := String(check.get("built_sha256", "")).left(12)
		var current := String(check.get("current_sha256", "")).left(12)
		var built_label := built if not built.is_empty() else "none"
		return {
			"action": "fail",
			"message":
			(
				(
					"native library is out of date (%s: built=%s, source=%s). "
					+ "Run: %s (or set TT_SKIP_NATIVE_SYNC=1 to bypass)."
				)
				% [reason, built_label, current, fix]
			),
		}
	return {"action": "ok", "message": ""}


## Extracts `const NATIVE_VERSION := "..."` from TerraCore's source text without compiling it.
static func expected_terra_version_from_source(source_text: String) -> String:
	var rx := RegEx.create_from_string('(?m)^const\\s+NATIVE_VERSION\\s*:=\\s*"([^"]+)"')
	var found := rx.search(source_text)
	return found.get_string(1) if found != null else ""


## Pure evaluation of the loaded native classes in ClassDB and TerraDerive's live version string.
static func evaluate_live_classes(
	present_classes: Array[StringName], terra_loaded_version: String, terra_expected_version: String
) -> Dictionary:
	if present_classes.is_empty():
		return {"action": "ok", "message": ""}
	var missing := PackedStringArray()
	for cls_name in ALL_NATIVE_CLASSES:
		if not present_classes.has(cls_name):
			missing.append(String(cls_name))
	if not missing.is_empty():
		return {
			"action": "fail",
			"message":
			(
				"loaded native library is incomplete (missing: %s). Rebuild with: %s"
				% [", ".join(missing), FIX_COMMAND]
			),
		}
	if not terra_expected_version.is_empty() and terra_loaded_version != terra_expected_version:
		return {
			"action": "fail",
			"message":
			(
				"loaded TerraDerive is out of date (%s, expected %s). Rebuild with: %s"
				% [terra_loaded_version, terra_expected_version, FIX_COMMAND]
			),
		}
	return {"action": "ok", "message": ""}


## Checks the live ClassDB for partial/stale native extension loads.
static func check_live_classes() -> Dictionary:
	var present: Array[StringName] = []
	for cls_name in ALL_NATIVE_CLASSES:
		if ClassDB.class_exists(cls_name):
			present.append(cls_name)
	if present.is_empty():
		return {"action": "ok", "message": ""}
	var loaded_terra := ""
	if present.has(&"TerraDerive"):
		var probe: Object = ClassDB.instantiate(&"TerraDerive")
		if probe != null:
			loaded_terra = String(probe.call(&"version"))
	var expected_terra := ""
	if FileAccess.file_exists(TERRA_CORE_SOURCE):
		expected_terra = expected_terra_version_from_source(
			FileAccess.get_file_as_string(TERRA_CORE_SOURCE)
		)
	return evaluate_live_classes(present, loaded_terra, expected_terra)


## Runs both live ClassDB and source-hash stamp checks. Prints warnings/errors prefixed by
## `prefix` and returns {"action": "ok" | "warn" | "fail", "message": String}.
static func check_project(prefix: String) -> Dictionary:
	if OS.get_environment("TT_SKIP_NATIVE_SYNC") == "1":
		return {"action": "ok", "message": ""}

	var live := check_live_classes()
	if String(live.get("action", "ok")) == "fail":
		printerr("%s: ERROR: %s" % [prefix, String(live.get("message", ""))])
		return live

	var project_root := ProjectSettings.globalize_path("res://")
	var has_bin := DirAccess.dir_exists_absolute(project_root.path_join(NATIVE_BIN_REL))
	var has_gdext := FileAccess.file_exists("res://" + GDEXT_REL)
	if not has_bin and not has_gdext:
		return {"action": "ok", "message": ""}

	var script_path := project_root.path_join(SYNC_SCRIPT_REL)
	if not FileAccess.file_exists(script_path):
		return {"action": "ok", "message": ""}

	var parsed := _run_sync_check(script_path, project_root)
	if parsed.is_empty():
		return {"action": "ok", "message": ""}

	var verdict := evaluate_stamp_check(parsed, is_ci_env())
	var action := String(verdict.get("action", "ok"))
	if action == "fail":
		printerr("%s: ERROR: %s" % [prefix, String(verdict.get("message", ""))])
	elif action == "warn":
		printerr("%s: WARNING: %s" % [prefix, String(verdict.get("message", ""))])
	return verdict


static func _run_sync_check(script_path: String, project_root: String) -> Dictionary:
	var candidates := PackedStringArray(["python3", "python"])
	var args := PackedStringArray([script_path, "--check", "--json", "--repo-root", project_root])
	for candidate in candidates:
		var output := []
		var exit_code := OS.execute(candidate, args, output, false)
		if exit_code < 0:
			continue
		var joined := "\n".join(PackedStringArray(output)).strip_edges()
		if joined.is_empty():
			continue
		var parsed: Variant = JSON.parse_string(joined)
		if parsed is Dictionary:
			return parsed as Dictionary
	return {}
