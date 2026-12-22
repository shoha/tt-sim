class_name AnimationCatalog
extends RefCounted

## Loads assets/animations/animation_manifest.json and extracts the proportion-safe
## AnimationLibrary from assets/animations/character_animations.glb (pelvis position
## scaled via Skeleton3D.motion_scale; all 52 child bones strictly rotation-only).

const DEFAULT_MANIFEST_PATH := "res://assets/animations/animation_manifest.json"
const DEFAULT_GLB_PATH := "res://assets/animations/character_animations.glb"

var manifest_path: String = DEFAULT_MANIFEST_PATH
var glb_path: String = DEFAULT_GLB_PATH
var manifest: Dictionary = {}
var library: AnimationLibrary

var _clips_by_id: Dictionary = {}     # clip_id (String) -> Dictionary metadata
var _animation_ids: PackedStringArray = []
var _pose_ids: PackedStringArray = []
var _all_clip_ids: PackedStringArray = []


func load_catalog(
	p_manifest_path: String = DEFAULT_MANIFEST_PATH,
	p_glb_path: String = ""
) -> Error:
	manifest_path = p_manifest_path
	manifest = {}
	library = null
	_clips_by_id.clear()
	_animation_ids = PackedStringArray()
	_pose_ids = PackedStringArray()
	_all_clip_ids = PackedStringArray()

	if not FileAccess.file_exists(p_manifest_path):
		push_error("AnimationCatalog: manifest not found: %s" % p_manifest_path)
		return ERR_FILE_NOT_FOUND

	var text := FileAccess.get_file_as_string(p_manifest_path)
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		push_error("AnimationCatalog: failed to parse manifest JSON: %s" % p_manifest_path)
		return ERR_PARSE_ERROR
	manifest = parsed as Dictionary

	var resolved_glb := p_glb_path.strip_edges()
	if resolved_glb.is_empty():
		resolved_glb = str(manifest.get("glb_path", DEFAULT_GLB_PATH)).strip_edges()
	if resolved_glb.is_empty():
		resolved_glb = DEFAULT_GLB_PATH
	glb_path = resolved_glb

	var anim_scene := CharacterAssembler.load_glb_scene(glb_path)
	if anim_scene == null:
		push_error("AnimationCatalog: failed to load animations GLB: %s" % glb_path)
		return ERR_CANT_OPEN

	var src_ap := _find_first_animation_player(anim_scene)
	if src_ap == null:
		anim_scene.free()
		push_error("AnimationCatalog: GLB has no AnimationPlayer: %s" % glb_path)
		return ERR_INVALID_DATA

	# Index clip metadata from manifest.
	var raw_clips: Variant = manifest.get("clips", [])
	if raw_clips is Array:
		for entry_v in (raw_clips as Array):
			if not (entry_v is Dictionary):
				continue
			var entry := (entry_v as Dictionary).duplicate(true)
			var cid := str(entry.get("id", "")).strip_edges()
			if cid.is_empty():
				continue
			_clips_by_id[cid] = entry

	# Extract every animation from the GLB into a standalone AnimationLibrary.
	var extracted := AnimationLibrary.new()
	var glb_clips := src_ap.get_animation_list()
	for raw_name in glb_clips:
		var cname := String(raw_name)
		if cname == "RESET":
			continue
		var src_anim := src_ap.get_animation(cname)
		if src_anim == null:
			continue
		var dup := src_anim.duplicate(true) as Animation
		if _clips_by_id.has(cname):
			var info: Dictionary = _clips_by_id[cname]
			dup.loop_mode = Animation.LOOP_LINEAR if bool(info.get("loop", false)) else Animation.LOOP_NONE
		extracted.add_animation(StringName(cname), dup)

	anim_scene.free()

	if extracted.get_animation_list().is_empty():
		push_error("AnimationCatalog: no animations found in GLB: %s" % glb_path)
		return ERR_INVALID_DATA

	library = extracted

	# Build deterministic ordered lists (manifest order first, then any extra GLB clips).
	var seen: Dictionary = {}
	if raw_clips is Array:
		for entry_v in (raw_clips as Array):
			if not (entry_v is Dictionary):
				continue
			var cid := str((entry_v as Dictionary).get("id", "")).strip_edges()
			if cid.is_empty() or not library.has_animation(StringName(cid)) or seen.has(cid):
				continue
			seen[cid] = true
			_all_clip_ids.append(cid)
			if str((entry_v as Dictionary).get("category", "animation")) == "pose":
				_pose_ids.append(cid)
			else:
				_animation_ids.append(cid)

	var extra_names := library.get_animation_list()
	extra_names.sort()
	for sn in extra_names:
		var cid := String(sn)
		if seen.has(cid):
			continue
		seen[cid] = true
		_all_clip_ids.append(cid)
		if cid.begins_with("pose_"):
			_pose_ids.append(cid)
		else:
			_animation_ids.append(cid)

	return OK


func get_animation_library() -> AnimationLibrary:
	return library


func count() -> int:
	return _all_clip_ids.size()


func has_clip(clip_id: String) -> bool:
	return library != null and library.has_animation(StringName(clip_id))


func get_clip_info(clip_id: String) -> Dictionary:
	if _clips_by_id.has(clip_id):
		return (_clips_by_id[clip_id] as Dictionary).duplicate(true)
	return {}


func get_all_clips() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for cid in _all_clip_ids:
		if _clips_by_id.has(cid):
			out.append((_clips_by_id[cid] as Dictionary).duplicate(true))
		else:
			out.append({
				"id": cid,
				"display_name": cid,
				"category": "pose" if cid.begins_with("pose_") else "animation",
				"loop": false,
			})
	return out


func get_all_clip_ids() -> PackedStringArray:
	return _all_clip_ids.duplicate()


func get_animation_ids() -> PackedStringArray:
	return _animation_ids.duplicate()


func get_pose_ids() -> PackedStringArray:
	return _pose_ids.duplicate()


func is_pose(clip_id: String) -> bool:
	if _clips_by_id.has(clip_id):
		return str((_clips_by_id[clip_id] as Dictionary).get("category", "animation")) == "pose"
	return clip_id.begins_with("pose_")


func is_looping(clip_id: String) -> bool:
	if _clips_by_id.has(clip_id):
		return bool((_clips_by_id[clip_id] as Dictionary).get("loop", false))
	return false


func get_default_animation() -> String:
	return str(manifest.get("default_animation", "idle"))


func get_neutral_pelvis_y() -> float:
	return float(manifest.get("neutral_pelvis_y", 0.87389))


func is_pelvis_translation_enabled() -> bool:
	return bool(manifest.get("pelvis_translation_enabled", false))


func get_implied_speed_mps(clip_id: String) -> float:
	if _clips_by_id.has(clip_id):
		return float((_clips_by_id[clip_id] as Dictionary).get("implied_speed_mps", 0.0))
	return 0.0


func get_stride_length_m(clip_id: String) -> float:
	if _clips_by_id.has(clip_id):
		return float((_clips_by_id[clip_id] as Dictionary).get("stride_length_m", 0.0))
	return 0.0


func get_contact_windows(clip_id: String) -> Dictionary:
	if _clips_by_id.has(clip_id):
		var cw: Variant = (_clips_by_id[clip_id] as Dictionary).get("contact_windows", {})
		if cw is Dictionary:
			return (cw as Dictionary).duplicate(true)
	return {}


func is_one_shot(clip_id: String) -> bool:
	if _clips_by_id.has(clip_id):
		return bool((_clips_by_id[clip_id] as Dictionary).get("is_one_shot", false))
	return not is_looping(clip_id) and not is_pose(clip_id)


func get_hitstop_frames(clip_id: String) -> int:
	if _clips_by_id.has(clip_id):
		return int((_clips_by_id[clip_id] as Dictionary).get("hitstop_frames", 0))
	return 0


func get_hitstop_norm_t(clip_id: String) -> float:
	if _clips_by_id.has(clip_id):
		return float((_clips_by_id[clip_id] as Dictionary).get("hitstop_norm_t", 0.0))
	return 0.0


func get_ref_leg_length_m(clip_id: String) -> float:
	if _clips_by_id.has(clip_id):
		return float((_clips_by_id[clip_id] as Dictionary).get("ref_leg_length_m", 0.802))
	return float(manifest.get("ref_leg_length_m", 0.802))


static func _find_first_animation_player(root: Node) -> AnimationPlayer:
	if root is AnimationPlayer:
		return root as AnimationPlayer
	for child in root.get_children():
		var found := _find_first_animation_player(child)
		if found != null:
			return found
	return null
