extends RefCounted

## Render-job probe (`call` op) for the cliffs look card (card look-cliffs): saves the open
## authoring map as a test level, so the look rounds can load it with `--saved`, and deletes those
## levels when the card is done. The rock role's painted planes need no switch: they are the
## ground shader's rock look (`painter_ground_body.gdshaderinc`). Jobs: the look notes' `jobs/`
## folder, docs/research/2026-11-09-prototypes/compare/look_cliffs/ in the suite. step.action:
##   save {folder, replace}   saves the open authoring map as a PREFIX test level.
##   cleanup                  deletes every PREFIX level.

const PREFIX := "_look-cliffs_"


static func run(base: Node, step: Dictionary) -> String:
	match String(step.get("action", "")):
		"save":
			return _save(base, String(step.get("folder", "")), bool(step.get("replace", false)))
		"cleanup":
			return _cleanup()
	return "unknown action %s" % step.get("action", "")


static func _save(base: Node, folder: String, replace: bool) -> String:
	var ctrl: AuthoringController = base.get("_authoring_controller")
	if ctrl == null or not folder.begins_with(PREFIX):
		return "no authoring controller, or not a %s folder" % PREFIX
	ctrl.call("_sync_document")
	var path := LevelManager.folder_path(folder)
	if DirAccess.dir_exists_absolute(path):
		if not replace:
			return "folder %s exists; not touching it (replace: true overwrites)" % folder
		LevelManager.delete_level_folder(path)
	DirAccess.make_dir_recursive_absolute(path)
	var saved := ctrl.level.duplicate(true) as LevelData
	saved.level_name = folder
	saved.level_folder = folder
	var ok := AuthoringController.write_level(saved, ctrl.document, null)
	return "saved %s: %s" % [folder, str(ok)]


## Deletes every PREFIX level, nothing else.
static func _cleanup() -> String:
	var dir := DirAccess.open(LevelManager.levels_dir)
	if dir == null:
		return "no levels folder"
	var removed := PackedStringArray()
	for folder in dir.get_directories():
		if folder.begins_with(PREFIX):
			LevelManager.delete_level_folder(LevelManager.folder_path(folder))
			removed.append(folder)
	return "removed %d: %s" % [removed.size(), str(removed)]
