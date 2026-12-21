class_name GarmentCatalog
extends RefCounted

## Discovers and loads garment manifests under assets/garments/<id>/<id>.json.
## Gracefully handles 0 garments or N garments.

const DEFAULT_GARMENTS_DIR := "res://assets/garments"

var garments_dir: String = DEFAULT_GARMENTS_DIR
var _garments_by_id: Dictionary = {}
var _garments_by_slot: Dictionary = {}


func load_catalog(root_dir: String = DEFAULT_GARMENTS_DIR) -> int:
	garments_dir = root_dir
	_garments_by_id.clear()
	_garments_by_slot.clear()

	var dir := DirAccess.open(root_dir)
	if dir == null:
		return 0

	var subdirs: PackedStringArray = []
	dir.list_dir_begin()
	var entry := dir.get_next()
	while not entry.is_empty():
		if not entry.begins_with(".") and dir.current_is_dir():
			subdirs.append(entry)
		entry = dir.get_next()
	dir.list_dir_end()

	subdirs.sort()

	for subdir in subdirs:
		var folder_path := root_dir.path_join(subdir)
		var manifest_path := folder_path.path_join(subdir + ".json")
		if not FileAccess.file_exists(manifest_path):
			manifest_path = _find_first_json(folder_path)
		if manifest_path.is_empty():
			continue

		var manifest := _read_manifest(manifest_path)
		if not manifest.is_empty():
			register_manifest(manifest)

	return _garments_by_id.size()


func register_manifest(manifest: Dictionary) -> bool:
	var gid := str(manifest.get("id", "")).strip_edges()
	var slot := str(manifest.get("slot", "")).strip_edges()
	var glb_path := str(manifest.get("glb_path", "")).strip_edges()
	if gid.is_empty() or slot.is_empty() or glb_path.is_empty():
		push_warning("GarmentCatalog: skipping invalid manifest (missing id, slot, or glb_path)")
		return false

	var normalized := manifest.duplicate(true)
	normalized["id"] = gid
	normalized["display_name"] = str(manifest.get("display_name", gid))
	normalized["slot"] = slot
	normalized["layer"] = int(manifest.get("layer", 1))
	normalized["mask_mode"] = str(manifest.get("mask_mode", "conservative"))
	normalized["fit_mode"] = str(manifest.get("fit_mode", "fitted"))
	normalized["glb_path"] = glb_path
	normalized["mask_path"] = str(manifest.get("mask_path", ""))
	if not (normalized.get("morphs", null) is Array):
		normalized["morphs"] = []
	if not (normalized.get("tint_materials", null) is Array):
		normalized["tint_materials"] = []
	if not (normalized.get("default_colors", null) is Dictionary):
		normalized["default_colors"] = {}
	if not (normalized.get("aesthetic_tags", null) is Array):
		normalized["aesthetic_tags"] = []

	_garments_by_id[gid] = normalized

	if not _garments_by_slot.has(slot):
		_garments_by_slot[slot] = []
	var slot_list: Array = _garments_by_slot[slot]
	for i in range(slot_list.size()):
		if str((slot_list[i] as Dictionary).get("id", "")) == gid:
			slot_list[i] = normalized
			return true
	slot_list.append(normalized)
	return true


func count() -> int:
	return _garments_by_id.size()


func has_garment(garment_id: String) -> bool:
	return _garments_by_id.has(garment_id)


func get_garment(garment_id: String) -> Dictionary:
	if _garments_by_id.has(garment_id):
		return (_garments_by_id[garment_id] as Dictionary).duplicate(true)
	return {}


func get_garments_for_slot(slot: String) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if not _garments_by_slot.has(slot):
		return result
	for entry in _garments_by_slot[slot]:
		result.append((entry as Dictionary).duplicate(true))
	return result


func get_all_garments() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var ids: Array = _garments_by_id.keys()
	ids.sort()
	for gid in ids:
		result.append((_garments_by_id[gid] as Dictionary).duplicate(true))
	return result


func get_slots() -> PackedStringArray:
	var slots: PackedStringArray = []
	var keys: Array = _garments_by_slot.keys()
	keys.sort()
	for k in keys:
		slots.append(str(k))
	return slots


static func _find_first_json(folder_path: String) -> String:
	var dir := DirAccess.open(folder_path)
	if dir == null:
		return ""
	var candidates: PackedStringArray = []
	dir.list_dir_begin()
	var entry := dir.get_next()
	while not entry.is_empty():
		if not dir.current_is_dir() and entry.get_extension().to_lower() == "json":
			candidates.append(entry)
		entry = dir.get_next()
	dir.list_dir_end()
	if candidates.is_empty():
		return ""
	candidates.sort()
	return folder_path.path_join(candidates[0])


static func _read_manifest(path: String) -> Dictionary:
	var text := FileAccess.get_file_as_string(path)
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		push_warning("GarmentCatalog: failed to parse manifest JSON: %s" % path)
		return {}
	return parsed as Dictionary
