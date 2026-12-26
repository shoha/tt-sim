class_name GarmentCatalog
extends RefCounted

## Discovers and loads skinned garment manifests under assets/garments/<id>/<id>.json.
## Mirrors PropCatalog so Wave 12A/12B/13 lanes drop new garment folders into
## assets/garments/ with zero edits to central tables; GarmentCatalog scans,
## normalizes, and exposes metadata (display_name, slot, material_roles,
## aesthetic_tags, hair_mode, tall_crown, flowing, proxy_silhouette, assistive_aid).

const DEFAULT_GARMENTS_DIR := "res://assets/garments"
const DEFAULT_PROXY_SILHOUETTE_TRIS := 240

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
	var mask_only := bool(manifest.get("mask_only", false))
	if gid.is_empty() or slot.is_empty() or (glb_path.is_empty() and not mask_only):
		push_warning("GarmentCatalog: skipping invalid manifest (missing id, slot, or glb_path)")
		return false

	var is_prosthetic := Mpfb2LimbCuller.is_prosthetic_slot(slot)
	var normalized := manifest.duplicate(true)
	normalized["id"] = gid
	normalized["display_name"] = str(manifest.get("display_name", gid))
	normalized["slot"] = slot
	normalized["layer"] = int(manifest.get("layer", 1))
	normalized["mask_mode"] = str(manifest.get("mask_mode", "conservative"))
	normalized["fit_mode"] = str(manifest.get("fit_mode", "fitted"))
	normalized["glb_path"] = glb_path
	normalized["mask_only"] = mask_only
	var raw_mask_path := str(manifest.get("mask_path", "")).strip_edges()
	if raw_mask_path.is_empty() and is_prosthetic and String(normalized["mask_mode"]) != "none":
		raw_mask_path = Mpfb2LimbCuller.mask_path_for_slot(slot)
	normalized["mask_path"] = raw_mask_path
	normalized["hair_mode"] = str(manifest.get("hair_mode", "keep")).strip_edges().to_lower()
	normalized["flowing"] = bool(manifest.get("flowing", false))
	normalized["assistive_aid"] = bool(manifest.get("assistive_aid", false)) or is_prosthetic
	normalized["skip_finger_grip"] = bool(manifest.get("skip_finger_grip", false))
	var raw_ps: Variant = manifest.get("proxy_silhouette", false)
	var ps_enabled := false
	var ps_tris := 0
	if raw_ps is int or raw_ps is float:
		ps_tris = maxi(int(raw_ps), 0)
		ps_enabled = ps_tris > 0
	else:
		ps_enabled = bool(raw_ps)
		ps_tris = (
			maxi(int(manifest.get("proxy_silhouette_tris", DEFAULT_PROXY_SILHOUETTE_TRIS)), 0)
			if ps_enabled
			else 0
		)
	normalized["proxy_silhouette"] = ps_enabled
	normalized["proxy_silhouette_tris"] = ps_tris
	if not (normalized.get("morphs", null) is Array):
		normalized["morphs"] = []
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
	var clean_replaced: Array[String] = []
	var raw_rb: Variant = manifest.get("replaces_bones", [])
	if raw_rb is Array:
		var seen_rb: Dictionary = {}
		for b_v in raw_rb as Array:
			var bname := str(b_v).strip_edges()
			if not bname.is_empty() and not seen_rb.has(bname):
				seen_rb[bname] = true
				clean_replaced.append(bname)
	normalized["replaces_bones"] = clean_replaced
	var tags_arr: Array = normalized["aesthetic_tags"]
	normalized["tall_crown"] = bool(manifest.get("tall_crown", tags_arr.has("tall_crown")))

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


func is_assistive_aid(garment_id: String) -> bool:
	if not _garments_by_id.has(garment_id):
		return false
	return bool((_garments_by_id[garment_id] as Dictionary).get("assistive_aid", false))


func is_flowing(garment_id: String) -> bool:
	if not _garments_by_id.has(garment_id):
		return false
	return bool((_garments_by_id[garment_id] as Dictionary).get("flowing", false))


func is_tall_crown(garment_id: String) -> bool:
	if not _garments_by_id.has(garment_id):
		return false
	return bool((_garments_by_id[garment_id] as Dictionary).get("tall_crown", false))


func get_hair_mode(garment_id: String) -> String:
	if not _garments_by_id.has(garment_id):
		return "keep"
	return str((_garments_by_id[garment_id] as Dictionary).get("hair_mode", "keep"))


func get_proxy_silhouette_tris(garment_id: String) -> int:
	if not _garments_by_id.has(garment_id):
		return 0
	return int((_garments_by_id[garment_id] as Dictionary).get("proxy_silhouette_tris", 0))


func get_replaces_bones(garment_id: String) -> PackedStringArray:
	if not _garments_by_id.has(garment_id):
		return PackedStringArray()
	var gm := _garments_by_id[garment_id] as Dictionary
	var info := Mpfb2LimbCuller.collect_replaced_bones_from_manifests(
		{String(gm.get("slot", "")): gm}
	)
	return info["bones"] as PackedStringArray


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
