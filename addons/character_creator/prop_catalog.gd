class_name PropCatalog
extends RefCounted

## Discovers and loads rigid 1-bone prop manifests under assets/props/<id>/<id>.json.
## Parallel Wave 10 lanes drop new prop folders into assets/props/ with zero edits
## to central tables; PropCatalog scans and validates them automatically.

const DEFAULT_PROPS_DIR := "res://assets/props"

var props_dir: String = DEFAULT_PROPS_DIR
var _props_by_id: Dictionary = {}
var _props_by_slot: Dictionary = {}


func load_catalog(root_dir: String = DEFAULT_PROPS_DIR) -> int:
	props_dir = root_dir
	_props_by_id.clear()
	_props_by_slot.clear()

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

	return _props_by_id.size()


func register_manifest(manifest: Dictionary) -> bool:
	var pid := str(manifest.get("id", "")).strip_edges()
	var slot := str(manifest.get("slot", "")).strip_edges()
	var bone := str(manifest.get("attach_bone", "")).strip_edges()
	if bone.is_empty() and slot == "mobility_chair":
		bone = "Root"
	var glb_path := str(manifest.get("glb_path", "")).strip_edges()
	if pid.is_empty() or slot.is_empty() or bone.is_empty() or glb_path.is_empty():
		push_warning("PropCatalog: skipping invalid manifest (missing id, slot, bone, or glb_path)")
		return false

	var normalized := manifest.duplicate(true)
	normalized["id"] = pid
	normalized["display_name"] = str(manifest.get("display_name", pid))
	normalized["slot"] = slot
	normalized["attach_bone"] = bone
	normalized["glb_path"] = glb_path
	normalized["anchor_offset"] = _vec3_array(manifest.get("anchor_offset", [0.0, 0.0, 0.0]))
	normalized["anchor_rot_deg"] = _vec3_array(manifest.get("anchor_rot_deg", [0.0, 0.0, 0.0]))
	normalized["grip_style"] = str(manifest.get("grip_style", "none")).strip_edges()
	normalized["two_handed"] = bool(manifest.get("two_handed", false))
	normalized["hair_mode"] = str(manifest.get("hair_mode", "keep")).strip_edges().to_lower()
	normalized["proxy_silhouette"] = bool(
		manifest.get("proxy_silhouette", slot == "mobility_chair")
	)
	normalized["assistive_aid"] = bool(manifest.get("assistive_aid", slot == "mobility_chair"))
	if slot == "mobility_chair":
		normalized["assistive_aid"] = true
		normalized["seat_y"] = float(manifest.get("seat_y", 0.420))
		normalized["seat_z"] = float(manifest.get("seat_z", -0.025))
		normalized["base_seat_half_width"] = float(manifest.get("base_seat_half_width", 0.210))
		normalized["axle_x"] = float(manifest.get("axle_x", 0.270))
		normalized["wheel_r"] = float(manifest.get("wheel_r", 0.270))
		normalized["axle_z"] = float(manifest.get("axle_z", -0.085))
		normalized["footrest_y"] = float(manifest.get("footrest_y", 0.085))
		normalized["footrest_z"] = float(manifest.get("footrest_z", 0.275))
		normalized["backrest_z"] = float(manifest.get("backrest_z", -0.155))
		normalized["armrest_y"] = float(manifest.get("armrest_y", 0.635))
		normalized["wheel_camber_deg"] = float(manifest.get("wheel_camber_deg", 0.0))
		normalized["wheels_in_chair_space"] = bool(manifest.get("wheels_in_chair_space", true))
		if not (normalized.get("part_bones", null) is Dictionary):
			normalized["part_bones"] = {}
	if not (normalized.get("tint_materials", null) is Array):
		normalized["tint_materials"] = []
	if not (normalized.get("material_types", null) is Dictionary):
		normalized["material_types"] = {}
	if not (normalized.get("material_roles", null) is Dictionary):
		normalized["material_roles"] = {}
	if not (normalized.get("default_colors", null) is Dictionary):
		normalized["default_colors"] = {}
	if not (normalized.get("aesthetic_tags", null) is Array):
		normalized["aesthetic_tags"] = []

	_props_by_id[pid] = normalized

	if not _props_by_slot.has(slot):
		_props_by_slot[slot] = []
	var slot_list: Array = _props_by_slot[slot]
	for i in range(slot_list.size()):
		if str((slot_list[i] as Dictionary).get("id", "")) == pid:
			slot_list[i] = normalized
			return true
	slot_list.append(normalized)
	return true


func count() -> int:
	return _props_by_id.size()


func has_prop(prop_id: String) -> bool:
	return _props_by_id.has(prop_id)


func get_prop(prop_id: String) -> Dictionary:
	if _props_by_id.has(prop_id):
		return (_props_by_id[prop_id] as Dictionary).duplicate(true)
	return {}


func get_props_for_slot(slot: String) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if not _props_by_slot.has(slot):
		return result
	for entry in _props_by_slot[slot]:
		result.append((entry as Dictionary).duplicate(true))
	return result


func get_all_props() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var ids: Array = _props_by_id.keys()
	ids.sort()
	for pid in ids:
		result.append((_props_by_id[pid] as Dictionary).duplicate(true))
	return result


func get_slots() -> PackedStringArray:
	var slots: PackedStringArray = []
	var keys: Array = _props_by_slot.keys()
	keys.sort()
	for k in keys:
		slots.append(str(k))
	return slots


func is_assistive_aid(prop_id: String) -> bool:
	if not _props_by_id.has(prop_id):
		return false
	return bool((_props_by_id[prop_id] as Dictionary).get("assistive_aid", false))


static func _vec3_array(raw: Variant) -> Array[float]:
	if raw is Array and (raw as Array).size() >= 3:
		var a := raw as Array
		return [float(a[0]), float(a[1]), float(a[2])]
	return [0.0, 0.0, 0.0]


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
		push_warning("PropCatalog: failed to parse manifest JSON: %s" % path)
		return {}
	return parsed as Dictionary
