class_name MorphRigController
extends RefCounted

## Drives synchronized blend shape weights across the base body and all equipped
## garment MeshInstance3D nodes, updates Skeleton3D bone rest poses linearly from
## rig_morph_deltas.json, and recomputes Skin inverse bind poses for every bound mesh.

var skeleton: Skeleton3D
var morph_manifest: Dictionary = {}
var rig_deltas: Dictionary = {}

var _morph_defs: Dictionary = {}        # morph_id -> Dictionary manifest entry
var _rig_morph_deltas: Dictionary = {}  # morph_id -> Dictionary (bone_name -> { "origin": Vector3, "head": Vector3, "quat": Quaternion })
var _neutral_rests: Array[Transform3D] = []
var _neutral_global_heads: Array[Vector3] = []
var _bone_topo_order: PackedInt32Array = PackedInt32Array()
var _pelvis_bone_idx: int = -1
var _neutral_pelvis_y: float = 0.0
var _morph_weights: Dictionary = {}     # morph_id -> float
var _bound_meshes: Array[MeshInstance3D] = []


func load_metadata(morph_manifest_path: String, rig_deltas_path: String) -> Error:
	_morph_defs.clear()
	_rig_morph_deltas.clear()

	var manifest_v := _read_json(morph_manifest_path)
	if not (manifest_v is Dictionary):
		push_error("MorphRigController: failed to load morph manifest: %s" % morph_manifest_path)
		return ERR_CANT_OPEN
	morph_manifest = manifest_v as Dictionary

	for entry_v in morph_manifest.get("morphs", []):
		if entry_v is Dictionary:
			var entry := entry_v as Dictionary
			var mid := str(entry.get("id", ""))
			if not mid.is_empty():
				_morph_defs[mid] = entry

	var deltas_v := _read_json(rig_deltas_path)
	if not (deltas_v is Dictionary):
		push_error("MorphRigController: failed to load rig deltas: %s" % rig_deltas_path)
		return ERR_CANT_OPEN
	rig_deltas = deltas_v as Dictionary

	var raw_morphs: Variant = rig_deltas.get("morphs", {})
	if raw_morphs is Dictionary:
		for mid in (raw_morphs as Dictionary).keys():
			var bone_map_v: Variant = raw_morphs[mid]
			if not (bone_map_v is Dictionary):
				continue
			var parsed_bones: Dictionary = {}
			for bname in (bone_map_v as Dictionary).keys():
				var binfo: Variant = bone_map_v[bname]
				if not (binfo is Dictionary):
					continue
				var bdict := binfo as Dictionary
				var entry_d: Dictionary = {}
				if bdict.has("rest_origin_delta"):
					var arr: Array = bdict["rest_origin_delta"]
					if arr.size() >= 3:
						entry_d["origin"] = Vector3(float(arr[0]), float(arr[1]), float(arr[2]))
				if bdict.has("head_delta"):
					var harr: Array = bdict["head_delta"]
					if harr.size() >= 3:
						entry_d["head"] = Vector3(float(harr[0]), float(harr[1]), float(harr[2]))
				if bdict.has("rest_quat_delta"):
					var qarr: Array = bdict["rest_quat_delta"]
					if qarr.size() >= 4:
						entry_d["quat"] = Quaternion(float(qarr[0]), float(qarr[1]), float(qarr[2]), float(qarr[3])).normalized()
				if not entry_d.is_empty():
					parsed_bones[str(bname)] = entry_d
			if not parsed_bones.is_empty():
				_rig_morph_deltas[str(mid)] = parsed_bones

	return OK


func bind_skeleton(p_skeleton: Skeleton3D) -> void:
	skeleton = p_skeleton
	_neutral_rests.clear()
	_neutral_global_heads.clear()
	_bone_topo_order = PackedInt32Array()
	if skeleton == null:
		return
	var bone_count := skeleton.get_bone_count()
	_neutral_rests.resize(bone_count)
	_neutral_global_heads.resize(bone_count)
	for bi in range(bone_count):
		_neutral_rests[bi] = skeleton.get_bone_rest(bi)
		_neutral_global_heads[bi] = skeleton.get_bone_global_rest(bi).origin

	_pelvis_bone_idx = skeleton.find_bone("pelvis")
	_neutral_pelvis_y = (
		_neutral_global_heads[_pelvis_bone_idx].y
		if _pelvis_bone_idx >= 0 and _pelvis_bone_idx < bone_count
		else 0.0
	)
	skeleton.motion_scale = 1.0

	# Build topological order (parents before children) for exact global-rest reconstruction.
	var visited: Array[bool] = []
	visited.resize(bone_count)
	visited.fill(false)
	var order: Array[int] = []
	while order.size() < bone_count:
		var progressed := false
		for bi in range(bone_count):
			if visited[bi]:
				continue
			var p := skeleton.get_bone_parent(bi)
			if p < 0 or visited[p]:
				visited[bi] = true
				order.append(bi)
				progressed = true
		if not progressed:
			for bi in range(bone_count):
				if not visited[bi]:
					visited[bi] = true
					order.append(bi)
			break
	_bone_topo_order = PackedInt32Array(order)


func register_mesh(mesh_inst: MeshInstance3D) -> void:
	if mesh_inst == null:
		return
	if not _bound_meshes.has(mesh_inst):
		_bound_meshes.append(mesh_inst)
	_apply_all_blend_shapes_to_mesh(mesh_inst)
	_update_skin_inverse_binds_for_mesh(mesh_inst)


func unregister_mesh(mesh_inst: MeshInstance3D) -> void:
	_bound_meshes.erase(mesh_inst)


func get_morph_ids() -> PackedStringArray:
	var ids: PackedStringArray = []
	var keys: Array = _morph_defs.keys()
	keys.sort()
	for k in keys:
		ids.append(str(k))
	return ids


func get_morph_weight(morph_id: String) -> float:
	return float(_morph_weights.get(morph_id, 0.0))


func get_all_morph_weights() -> Dictionary:
	return _morph_weights.duplicate()


func set_morph(morph_id: String, weight: float) -> void:
	var clamped := _clamp_weight(morph_id, weight)
	_morph_weights[morph_id] = clamped
	_apply_blend_shape_to_all_meshes(morph_id, clamped)
	if _rig_morph_deltas.has(morph_id):
		update_rig()


func set_morphs(weights: Dictionary, reset_unspecified: bool = false) -> void:
	if reset_unspecified:
		for mid in _morph_weights.keys():
			_morph_weights[mid] = 0.0
		for mid in _morph_defs.keys():
			_morph_weights[mid] = float((_morph_defs[mid] as Dictionary).get("default", 0.0))

	for mid in weights.keys():
		var key := str(mid)
		_morph_weights[key] = _clamp_weight(key, float(weights[mid]))

	for mesh_inst in _bound_meshes:
		if is_instance_valid(mesh_inst):
			_apply_all_blend_shapes_to_mesh(mesh_inst)

	update_rig()


func reset_morphs() -> void:
	set_morphs({}, true)


func update_rig() -> void:
	if skeleton == null or not is_instance_valid(skeleton):
		return

	var bone_count := skeleton.get_bone_count()
	if _neutral_rests.size() != bone_count:
		return

	# Accumulate head_delta (global) and rest_origin_delta (fallback) across active rig morphs.
	# Rest orientations stay at neutral.basis because AnimationPlayer plays absolute local bone
	# rotations authored against _neutral_rests; rotating rest.basis via rest_quat_delta would
	# subtract that pitch/roll out of every animated frame (e.g. forward spine hunch on
	# style_miniature + style_stout_dwarf / gender_feminine).
	var bone_origin_deltas: Array[Vector3] = []
	var bone_head_deltas: Array[Vector3] = []
	var has_head_delta: Array[bool] = []
	bone_origin_deltas.resize(bone_count)
	bone_head_deltas.resize(bone_count)
	has_head_delta.resize(bone_count)
	for bi in range(bone_count):
		bone_origin_deltas[bi] = Vector3.ZERO
		bone_head_deltas[bi] = Vector3.ZERO
		has_head_delta[bi] = false

	for mid in _morph_weights.keys():
		var w := float(_morph_weights[mid])
		if is_zero_approx(w):
			continue
		if not _rig_morph_deltas.has(mid):
			continue
		var bmap: Dictionary = _rig_morph_deltas[mid]
		for bname in bmap.keys():
			var bi := skeleton.find_bone(str(bname))
			if bi < 0 or bi >= bone_count:
				continue
			var entry: Dictionary = bmap[bname]
			if entry.has("origin"):
				bone_origin_deltas[bi] += (entry["origin"] as Vector3) * w
			if entry.has("head"):
				bone_head_deltas[bi] += (entry["head"] as Vector3) * w
				has_head_delta[bi] = true

	# Reconstruct rest Transform3D origins in parent-before-child order with neutral rest basis
	# so every joint pivot (including wrists and finger knuckles) lands on the exact morphed
	# mesh head while animation clips evaluate cleanly without hunch or twist drift.
	var updated_global_rests: Array[Transform3D] = []
	updated_global_rests.resize(bone_count)
	for bi in range(bone_count):
		updated_global_rests[bi] = Transform3D.IDENTITY

	for oi in range(_bone_topo_order.size()):
		var bi := _bone_topo_order[oi]
		var neutral := _neutral_rests[bi]
		var updated_basis := neutral.basis.orthonormalized()
		var updated_q := updated_basis.get_rotation_quaternion().normalized()

		var parent_idx := skeleton.get_bone_parent(bi)
		var updated_origin: Vector3
		if has_head_delta[bi] and _neutral_global_heads.size() == bone_count:
			var target_global_head := _neutral_global_heads[bi] + bone_head_deltas[bi]
			if parent_idx >= 0 and parent_idx < bone_count:
				updated_origin = updated_global_rests[parent_idx].affine_inverse() * target_global_head
			else:
				updated_origin = target_global_head
		else:
			updated_origin = neutral.origin + bone_origin_deltas[bi]

		var prev_rest_q := skeleton.get_bone_rest(bi).basis.get_rotation_quaternion().normalized()
		var cur_pose_q := skeleton.get_bone_pose_rotation(bi).normalized()
		var pose_rel_q := (prev_rest_q.inverse() * cur_pose_q).normalized()
		var new_pose_q := (updated_q * pose_rel_q).normalized()

		var updated := Transform3D(updated_basis, updated_origin)
		skeleton.set_bone_rest(bi, updated)
		skeleton.set_bone_pose_position(bi, updated.origin)
		skeleton.set_bone_pose_rotation(bi, new_pose_q)

		if parent_idx >= 0 and parent_idx < bone_count:
			updated_global_rests[bi] = updated_global_rests[parent_idx] * updated
		else:
			updated_global_rests[bi] = updated

	# Proportion-safe pelvis translation scaling: child bones stay strictly rotation-only,
	# while Skeleton3D.motion_scale rescales pelvis TYPE_POSITION_3D tracks by hip height ratio.
	if _pelvis_bone_idx >= 0 and _pelvis_bone_idx < bone_count and _neutral_pelvis_y > 0.01:
		var cur_pelvis_y := updated_global_rests[_pelvis_bone_idx].origin.y
		skeleton.motion_scale = clampf(cur_pelvis_y / _neutral_pelvis_y, 0.25, 2.5)
	else:
		skeleton.motion_scale = 1.0

	# Recompute Skin inverse bind poses for the base body and every equipped garment.
	for mesh_inst in _bound_meshes:
		if is_instance_valid(mesh_inst):
			_update_skin_inverse_binds_for_mesh(mesh_inst)


func get_neutral_bone_rest(bone_idx: int) -> Transform3D:
	if bone_idx >= 0 and bone_idx < _neutral_rests.size():
		return _neutral_rests[bone_idx]
	return Transform3D.IDENTITY


func _clamp_weight(morph_id: String, weight: float) -> float:
	if _morph_defs.has(morph_id):
		var def: Dictionary = _morph_defs[morph_id]
		var min_v := float(def.get("min", 0.0))
		var max_v := float(def.get("max", 1.0))
		return clampf(weight, min_v, max_v)
	return clampf(weight, 0.0, 1.0)


func _apply_blend_shape_to_all_meshes(morph_id: String, weight: float) -> void:
	for mesh_inst in _bound_meshes:
		if not is_instance_valid(mesh_inst) or mesh_inst.mesh == null:
			continue
		var idx := mesh_inst.find_blend_shape_by_name(morph_id)
		if idx >= 0:
			mesh_inst.set_blend_shape_value(idx, weight)


func _apply_all_blend_shapes_to_mesh(mesh_inst: MeshInstance3D) -> void:
	if mesh_inst == null or mesh_inst.mesh == null:
		return
	var bs_count := mesh_inst.get_blend_shape_count()
	for i in range(bs_count):
		var bs_name := String(mesh_inst.mesh.get_blend_shape_name(i))
		var w := float(_morph_weights.get(bs_name, 0.0))
		mesh_inst.set_blend_shape_value(i, w)


func _update_skin_inverse_binds_for_mesh(mesh_inst: MeshInstance3D) -> void:
	if skeleton == null or mesh_inst == null or mesh_inst.skin == null:
		return
	var skin := mesh_inst.skin
	var bind_count := skin.get_bind_count()
	for k in range(bind_count):
		var bi := -1
		var bname := skin.get_bind_name(k)
		if bname != &"":
			bi = skeleton.find_bone(String(bname))
		else:
			bi = skin.get_bind_bone(k)
		if bi >= 0 and bi < skeleton.get_bone_count():
			skin.set_bind_pose(k, skeleton.get_bone_global_rest(bi).affine_inverse())


static func _read_json(path: String) -> Variant:
	if not FileAccess.file_exists(path):
		return null
	var text := FileAccess.get_file_as_string(path)
	return JSON.parse_string(text)
