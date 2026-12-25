class_name CharacterRecipe
extends Resource

## Serializable character recipe storing morph weights, equipped garments by slot,
## garment material tints, skin color, and preset metadata.

const SCHEMA_VERSION := 1
const DEFAULT_SKIN_COLOR := Color(0.878, 0.682, 0.533, 1.0)
const DEFAULT_EYE_COLOR := Color(0.36, 0.56, 0.78, 1.0)
const DEFAULT_EYEBROW_COLOR := Color(0.18, 0.13, 0.09, 1.0)
const SHADING_REALISTIC := "realistic"
const SHADING_STYLIZED := "stylized"
const SHADING_TTSIM_PAINTED := "ttsim_painted"
const DEFAULT_FACE_STYLE := "minimal_mini"

@export var preset_name: String = "default"
@export var skin_color: Color = DEFAULT_SKIN_COLOR
@export var eye_color: Color = DEFAULT_EYE_COLOR
@export var eyebrow_color: Color = DEFAULT_EYEBROW_COLOR
@export var shading_mode: String = SHADING_TTSIM_PAINTED
@export var face_style: String = DEFAULT_FACE_STYLE
@export var morph_weights: Dictionary = {}
@export var equipped_garments: Dictionary = {}
@export var garment_tints: Dictionary = {}
@export var garment_material_tints: Dictionary = {}
@export var equipped_props: Dictionary = {}
@export var prop_material_tints: Dictionary = {}
@export var face_mark: String = ""
@export var face_mark_color: Color = Color(0.659, 0.267, 0.220, 1.0)
@export var sliders: Dictionary = {}


func set_morph(morph_id: String, weight: float) -> void:
	morph_weights[morph_id] = weight


func get_morph(morph_id: String, default_val: float = 0.0) -> float:
	if morph_weights.has(morph_id):
		return float(morph_weights[morph_id])
	return default_val


func equip_garment(slot: String, garment_id: String) -> void:
	if garment_id.is_empty():
		equipped_garments.erase(slot)
	else:
		equipped_garments[slot] = garment_id


func unequip_slot(slot: String) -> void:
	equipped_garments.erase(slot)


func set_garment_tint(garment_id: String, color: Color) -> void:
	garment_tints[garment_id] = color


func get_garment_tint(garment_id: String, default_color: Color = Color.WHITE) -> Color:
	if garment_tints.has(garment_id):
		return _parse_color(garment_tints[garment_id], default_color)
	return default_color


func set_garment_material_tint(garment_id: String, material_name: String, color: Color) -> void:
	if (
		not garment_material_tints.has(garment_id)
		or not (garment_material_tints[garment_id] is Dictionary)
	):
		garment_material_tints[garment_id] = {}
	(garment_material_tints[garment_id] as Dictionary)[material_name] = color


func get_garment_material_tints(garment_id: String) -> Dictionary:
	var out: Dictionary = {}
	if garment_material_tints.has(garment_id) and garment_material_tints[garment_id] is Dictionary:
		var raw: Dictionary = garment_material_tints[garment_id]
		for mat_name in raw.keys():
			out[str(mat_name)] = _parse_color(raw[mat_name], Color.WHITE)
	return out


func duplicate_recipe() -> CharacterRecipe:
	return CharacterRecipe.from_dict(to_dict())


func to_dict() -> Dictionary:
	var sorted_morphs: Dictionary = {}
	var morph_keys: Array = morph_weights.keys()
	morph_keys.sort()
	for k in morph_keys:
		sorted_morphs[str(k)] = float(morph_weights[k])

	var sorted_garments: Dictionary = {}
	var slot_keys: Array = equipped_garments.keys()
	slot_keys.sort()
	for s in slot_keys:
		sorted_garments[str(s)] = str(equipped_garments[s])

	var sorted_tints: Dictionary = {}
	var tint_keys: Array = garment_tints.keys()
	tint_keys.sort()
	for gid in tint_keys:
		var c: Color = _parse_color(garment_tints[gid], Color.WHITE)
		sorted_tints[str(gid)] = _color_to_array(c)

	var sorted_mat_tints: Dictionary = {}
	var mat_gid_keys: Array = garment_material_tints.keys()
	mat_gid_keys.sort()
	for gid in mat_gid_keys:
		if not (garment_material_tints[gid] is Dictionary):
			continue
		var raw_map: Dictionary = garment_material_tints[gid]
		var mat_names: Array = raw_map.keys()
		mat_names.sort()
		var sub: Dictionary = {}
		for mname in mat_names:
			sub[str(mname)] = _color_to_array(_parse_color(raw_map[mname], Color.WHITE))
		if not sub.is_empty():
			sorted_mat_tints[str(gid)] = sub

	var normalized_shading := normalize_shading_mode(shading_mode)

	var sorted_props: Dictionary = {}
	var prop_slot_keys: Array = equipped_props.keys()
	prop_slot_keys.sort()
	for ps in prop_slot_keys:
		var pid := str(equipped_props[ps])
		if not pid.is_empty():
			sorted_props[str(ps)] = pid

	var sorted_prop_tints: Dictionary = {}
	var pt_keys: Array = prop_material_tints.keys()
	pt_keys.sort()
	for pid in pt_keys:
		if not (prop_material_tints[pid] is Dictionary):
			continue
		var raw_pm: Dictionary = prop_material_tints[pid]
		var mnames: Array = raw_pm.keys()
		mnames.sort()
		var sub: Dictionary = {}
		for mname in mnames:
			sub[str(mname)] = _color_to_array(_parse_color(raw_pm[mname], Color.WHITE))
		if not sub.is_empty():
			sorted_prop_tints[str(pid)] = sub

	var out := {
		"schema_version": SCHEMA_VERSION,
		"preset_name": preset_name,
		"skin_color": _color_to_array(skin_color),
		"eye_color": _color_to_array(eye_color),
		"eyebrow_color": _color_to_array(eyebrow_color),
		"shading_mode": normalized_shading,
		"morph_weights": sorted_morphs,
		"equipped_garments": sorted_garments,
		"garment_tints": sorted_tints,
		"garment_material_tints": sorted_mat_tints,
	}
	if not sorted_props.is_empty():
		out["equipped_props"] = sorted_props
	if not sorted_prop_tints.is_empty():
		out["prop_material_tints"] = sorted_prop_tints
	if not face_mark.is_empty():
		out["face_mark"] = face_mark
		out["face_mark_color"] = _color_to_array(face_mark_color)
	out["face_style"] = (
		face_style.strip_edges().to_lower()
		if not face_style.strip_edges().is_empty()
		else DEFAULT_FACE_STYLE
	)
	if not sliders.is_empty():
		out["sliders"] = sliders.duplicate(true)
	return out


func to_json(indent: String = "\t") -> String:
	return JSON.stringify(to_dict(), indent, true)


func save_json(path: String) -> Error:
	var dir_path := path.get_base_dir()
	if not dir_path.is_empty():
		var abs_dir := ProjectSettings.globalize_path(dir_path)
		if not DirAccess.dir_exists_absolute(abs_dir):
			var mk_err := DirAccess.make_dir_recursive_absolute(abs_dir)
			if mk_err != OK:
				return mk_err

	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(to_json() + "\n")
	file.close()
	return OK


static func from_dict(data: Dictionary) -> CharacterRecipe:
	var recipe := CharacterRecipe.new()
	recipe.preset_name = str(data.get("preset_name", "default"))
	recipe.skin_color = _parse_color(data.get("skin_color", null), DEFAULT_SKIN_COLOR)
	recipe.eye_color = _parse_color(data.get("eye_color", null), DEFAULT_EYE_COLOR)
	recipe.eyebrow_color = _parse_color(data.get("eyebrow_color", null), DEFAULT_EYEBROW_COLOR)
	recipe.shading_mode = normalize_shading_mode(
		str(data.get("shading_mode", SHADING_TTSIM_PAINTED))
	)

	var raw_morphs: Variant = data.get("morph_weights", {})
	if raw_morphs is Dictionary:
		var keys: Array = (raw_morphs as Dictionary).keys()
		keys.sort()
		for k in keys:
			recipe.morph_weights[str(k)] = float(raw_morphs[k])

	var raw_garments: Variant = data.get("equipped_garments", {})
	if raw_garments is Dictionary:
		var keys: Array = (raw_garments as Dictionary).keys()
		keys.sort()
		for k in keys:
			var gid := str(raw_garments[k])
			if not gid.is_empty():
				recipe.equipped_garments[str(k)] = gid

	var raw_tints: Variant = data.get("garment_tints", {})
	if raw_tints is Dictionary:
		var keys: Array = (raw_tints as Dictionary).keys()
		keys.sort()
		for k in keys:
			recipe.garment_tints[str(k)] = _parse_color(raw_tints[k], Color.WHITE)

	var raw_mat_tints: Variant = data.get("garment_material_tints", {})
	if raw_mat_tints is Dictionary:
		var gids: Array = (raw_mat_tints as Dictionary).keys()
		gids.sort()
		for gid in gids:
			var sub_v: Variant = raw_mat_tints[gid]
			if not (sub_v is Dictionary):
				continue
			var sub_map: Dictionary = {}
			var mnames: Array = (sub_v as Dictionary).keys()
			mnames.sort()
			for mname in mnames:
				sub_map[str(mname)] = _parse_color(sub_v[mname], Color.WHITE)
			if not sub_map.is_empty():
				recipe.garment_material_tints[str(gid)] = sub_map

	var raw_props: Variant = data.get("equipped_props", {})
	if raw_props is Dictionary:
		var pkeys: Array = (raw_props as Dictionary).keys()
		pkeys.sort()
		for k in pkeys:
			var pid := str(raw_props[k])
			if not pid.is_empty():
				recipe.equipped_props[str(k)] = pid
		# Legacy migration: promote saved face_accessory "earrings_hoop" into ear_accessory.
		if str(recipe.equipped_props.get("face_accessory", "")) == "earrings_hoop":
			recipe.equipped_props.erase("face_accessory")
			if not recipe.equipped_props.has("ear_accessory"):
				recipe.equipped_props["ear_accessory"] = "earrings_hoop"

	var raw_prop_tints: Variant = data.get("prop_material_tints", {})
	if raw_prop_tints is Dictionary:
		var pids: Array = (raw_prop_tints as Dictionary).keys()
		pids.sort()
		for pid in pids:
			var sub_v: Variant = raw_prop_tints[pid]
			if not (sub_v is Dictionary):
				continue
			var sub_map: Dictionary = {}
			var mnames: Array = (sub_v as Dictionary).keys()
			mnames.sort()
			for mname in mnames:
				sub_map[str(mname)] = _parse_color(sub_v[mname], Color.WHITE)
			if not sub_map.is_empty():
				recipe.prop_material_tints[str(pid)] = sub_map

	recipe.face_style = str(data.get("face_style", DEFAULT_FACE_STYLE)).strip_edges().to_lower()
	if recipe.face_style.is_empty():
		recipe.face_style = DEFAULT_FACE_STYLE
	recipe.face_mark = str(data.get("face_mark", ""))
	recipe.face_mark_color = _parse_color(
		data.get("face_mark_color", null), Color(0.659, 0.267, 0.220, 1.0)
	)
	var raw_sliders: Variant = data.get("sliders", {})
	if raw_sliders is Dictionary:
		recipe.sliders = (raw_sliders as Dictionary).duplicate(true)

	return recipe


static func from_json(json_text: String) -> CharacterRecipe:
	var parsed: Variant = JSON.parse_string(json_text)
	if not (parsed is Dictionary):
		push_error("CharacterRecipe.from_json: invalid JSON root (expected Object)")
		return null
	return from_dict(parsed as Dictionary)


static func load_json(path: String) -> CharacterRecipe:
	if not FileAccess.file_exists(path):
		push_error("CharacterRecipe.load_json: file not found: %s" % path)
		return null
	var text := FileAccess.get_file_as_string(path)
	return from_json(text)


static func normalize_shading_mode(raw: String) -> String:
	var m := raw.strip_edges().to_lower()
	if m == SHADING_TTSIM_PAINTED:
		return SHADING_TTSIM_PAINTED
	if m == SHADING_STYLIZED:
		return SHADING_STYLIZED
	if m == SHADING_REALISTIC:
		return SHADING_REALISTIC
	return SHADING_TTSIM_PAINTED


static func _color_to_array(c: Color) -> Array[float]:
	return [c.r, c.g, c.b, c.a]


static func _parse_color(value: Variant, fallback: Color) -> Color:
	if value is Color:
		return value as Color
	if value is String:
		var s := (value as String).strip_edges()
		if not s.is_empty() and Color.html_is_valid(s):
			return Color.html(s)
		return fallback
	if value is Array:
		var arr := value as Array
		if arr.size() >= 4:
			return Color(float(arr[0]), float(arr[1]), float(arr[2]), float(arr[3]))
		if arr.size() == 3:
			return Color(float(arr[0]), float(arr[1]), float(arr[2]), 1.0)
	if value is Dictionary:
		var d := value as Dictionary
		if d.has("r") and d.has("g") and d.has("b"):
			return Color(float(d["r"]), float(d["g"]), float(d["b"]), float(d.get("a", 1.0)))
	return fallback
