extends GutTest

## Every render-job script compiles. The probes (tools/render_jobs/probes) and the job runner's
## own scripts name the game's classes and members directly, and nothing else in the gate loads
## them: a renamed or deleted member would otherwise break a probe unseen until someone runs
## its job.

const FOLDERS: Array[String] = ["res://tools/render_jobs", "res://tools/render_jobs/probes"]


func _scripts() -> PackedStringArray:
	var out := PackedStringArray()
	for folder in FOLDERS:
		for file in DirAccess.get_files_at(folder):
			if file.get_extension() == "gd":
				out.append(folder.path_join(file))
	return out


func test_every_render_job_script_compiles() -> void:
	var paths := _scripts()
	assert_gt(paths.size(), 100, "the probes folder is where this test looks")
	var broken := PackedStringArray()
	for path in paths:
		var script := load(path) as GDScript
		if script == null or not script.can_instantiate():
			broken.append(path)
	assert_eq(", ".join(broken), "", "render-job scripts that do not compile")
