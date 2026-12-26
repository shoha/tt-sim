extends MultiMeshInstance3D

## Viewport-scoped MultiMesh batch for MPFB2 board-token ground contact shadows
## (`base_style == "none"`). Collapses 40–100+ individual `ContactShadowBlob`
## `MeshInstance3D` draw calls into ONE shared `MultiMeshInstance3D` draw call
## per board viewport, with per-instance alpha modulation via `use_colors = true`
## (GM-Hidden fade, visibility, drag-lift hiding) and dirty-flagged updates that
## disable `_process()` completely while all tokens are stationary.
##
## Loaded lazily by path from `mpfb2_token_view.gd` (no `class_name` so it never
## enters the startup boot graph). Automatically detaches and frees itself when
## its last registered token leaves or on map unload / cache teardown (`0` orphans).

const NODE_NAME := "Mpfb2ContactShadowBatch"
const META := &"mpfb2_contact_shadow_batch"
const BASE_PLINTH_PATH := "res://utils/mpfb2/mpfb2_base_plinth.gd"
const CONTACT_SHADOW_Y_M := 0.008
const SLOPE_CLEARANCE_Y_M := 0.012
const MIN_CAPACITY := 16
const HIDDEN_TRANSPARENCY := 0.6
const SEATED_SHADOW_SCALE := Vector3(1.05, 1.0, 1.15)

static var _base_plinth_script: Variant = null
static var _live_batches: Array[WeakRef] = []

## view_instance_id (int) -> {"view": WeakRef, "active": bool, "opacity": float}
var _entries: Dictionary = {}
var _viewport_ref: WeakRef = null
var _dirty := false
var _flush_count := 0
var _disposed := false
var _last_transforms: Array[Transform3D] = []
var _last_colors := PackedColorArray()


func _init() -> void:
	name = NODE_NAME
	process_priority = 50
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	custom_aabb = AABB(Vector3(-1000.0, -1000.0, -1000.0), Vector3(2000.0, 2000.0, 2000.0))
	visible = false
	set_process(false)


func _exit_tree() -> void:
	_clear_viewport_meta()


## Returns the shared contact-shadow batch for `viewport`, creating and attaching it on demand.
static func for_viewport(viewport: Viewport) -> MultiMeshInstance3D:
	if viewport == null or not is_instance_valid(viewport):
		return null
	var existing := find_for_viewport(viewport)
	if existing != null:
		return existing
	if _base_plinth_script == null:
		_base_plinth_script = load(BASE_PLINTH_PATH)
	var batch: MultiMeshInstance3D = (
		load("res://scenes/board_token/mpfb2_contact_shadow_batch.gd").new()
	)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = _base_plinth_script.call("contact_shadow_mesh")
	mm.instance_count = MIN_CAPACITY
	mm.visible_instance_count = 0
	batch.multimesh = mm
	batch.material_override = _base_plinth_script.call("contact_shadow_material")
	batch.set("_viewport_ref", weakref(viewport))
	viewport.set_meta(META, batch)
	_live_batches.append(weakref(batch))
	if viewport.is_node_ready():
		viewport.add_child(batch)
	else:
		_attach_if_alive.call_deferred(viewport, batch)
	return batch


## Returns the existing contact-shadow batch for `viewport`, or null if none is active.
static func find_for_viewport(viewport: Viewport) -> MultiMeshInstance3D:
	if viewport == null or not is_instance_valid(viewport) or not viewport.has_meta(META):
		return null
	var v: Variant = viewport.get_meta(META)
	if v is MultiMeshInstance3D and is_instance_valid(v):
		return v as MultiMeshInstance3D
	viewport.remove_meta(META)
	return null


## Detaches and frees the contact-shadow batch for `viewport` (called on map unload).
static func clear_for_viewport(viewport: Viewport) -> void:
	var batch := find_for_viewport(viewport)
	if batch != null:
		_dispose_batch(batch)


## Detaches and frees all live batches and releases cached script references.
static func clear_all() -> void:
	var snapshot := _live_batches.duplicate()
	_live_batches.clear()
	for ref in snapshot:
		var obj: Variant = ref.get_ref() if ref != null else null
		if obj is MultiMeshInstance3D and is_instance_valid(obj):
			_dispose_batch(obj as MultiMeshInstance3D)
	_base_plinth_script = null


static func _dispose_batch(batch: MultiMeshInstance3D) -> void:
	if batch == null or not is_instance_valid(batch):
		return
	batch.call(&"prepare_dispose")
	batch.multimesh = null
	batch.material_override = null
	if batch.get_parent() == null:
		batch.free()
	else:
		batch.queue_free()


static func _attach_if_alive(viewport: Viewport, batch: MultiMeshInstance3D) -> void:
	if (
		viewport == null
		or not is_instance_valid(viewport)
		or batch == null
		or not is_instance_valid(batch)
	):
		return
	if bool(batch.get("_disposed")) or batch.get_parent() != null:
		return
	viewport.add_child(batch)


## Synchronizes a token view's contact shadow between the shared board MultiMesh batch
## (for board tokens with `base_style == "none"`) and an isolated local MeshInstance3D
## (for Character Creator / thumbnail SubViewports).
static func sync_view(
	view: Node3D,
	base_style_id: String,
	has_plinth: bool,
	is_dragging: bool,
	is_hidden: bool,
	keep_live_morphs: bool,
	has_board_token: bool
) -> void:
	var want_shadow := (not has_plinth) and (not is_dragging) and base_style_id == "none"
	var use_batch := (
		view.is_inside_tree()
		and not keep_live_morphs
		and has_board_token
		and view.get_viewport() != null
	)
	var cur_blob := view.get("contact_shadow_blob") as MeshInstance3D
	if use_batch:
		if cur_blob != null and is_instance_valid(cur_blob):
			if cur_blob.get_parent() != null:
				cur_blob.get_parent().remove_child(cur_blob)
			cur_blob.free()
			view.set("contact_shadow_blob", null)
		if has_plinth or base_style_id != "none":
			detach_view(view)
			return
		var target_batch := for_viewport(view.get_viewport())
		var prev_batch := view.get("_shadow_batch") as MultiMeshInstance3D
		if prev_batch != target_batch:
			detach_view(view)
			view.set("_shadow_batch", target_batch)
		if target_batch != null and is_instance_valid(target_batch):
			var opacity := (1.0 - HIDDEN_TRANSPARENCY) if is_hidden else 1.0
			target_batch.call(&"update_entry", view, want_shadow, opacity)
			target_batch.call(&"mark_transform_dirty", view)
		return

	detach_view(view)
	if not has_plinth and base_style_id == "none" and (keep_live_morphs or view.is_inside_tree()):
		if cur_blob == null or not is_instance_valid(cur_blob):
			if _base_plinth_script == null:
				_base_plinth_script = load(BASE_PLINTH_PATH)
			cur_blob = _base_plinth_script.call("make_contact_shadow")
			view.add_child(cur_blob)
			view.set("contact_shadow_blob", cur_blob)
	if cur_blob != null and is_instance_valid(cur_blob):
		cur_blob.visible = want_shadow
		cur_blob.scale = _shadow_scale_for(view)
		cur_blob.transparency = HIDDEN_TRANSPARENCY if is_hidden else 0.0


## Detaches `view` from any active contact-shadow batch.
static func detach_view(view: Node3D) -> void:
	var prev_batch := view.get("_shadow_batch") as MultiMeshInstance3D
	if prev_batch != null and is_instance_valid(prev_batch):
		prev_batch.call(&"unregister", view)
	view.set("_shadow_batch", null)


## Reports whether `view`'s contact shadow is currently active (batched or local).
static func view_has_shadow(
	view: Node3D, base_style_id: String, has_plinth: bool, is_dragging: bool
) -> bool:
	if has_plinth or is_dragging or base_style_id != "none":
		return false
	var batch := view.get("_shadow_batch") as MultiMeshInstance3D
	if batch != null and is_instance_valid(batch):
		return view.is_visible_in_tree() if view.is_inside_tree() else true
	var blob := view.get("contact_shadow_blob") as MeshInstance3D
	if blob != null and is_instance_valid(blob):
		return blob.visible
	return true


## Registers or updates `view`'s contact shadow state in this batch.
func update_entry(view: Node3D, active: bool, opacity: float) -> void:
	if _disposed or view == null or not is_instance_valid(view):
		return
	var vid := view.get_instance_id()
	var clamped := clampf(opacity, 0.0, 1.0)
	if _entries.has(vid):
		var rec := _entries[vid] as Dictionary
		if bool(rec["active"]) == active and is_equal_approx(float(rec["opacity"]), clamped):
			return
		rec["active"] = active
		rec["opacity"] = clamped
		_mark_dirty()
		return
	_entries[vid] = {
		"view": weakref(view),
		"active": active,
		"opacity": clamped,
	}
	_mark_dirty()


## Marks the batch dirty after `view` moved, scaled, rotated, or changed visibility/ground slope.
func mark_transform_dirty(view: Node3D) -> void:
	if _disposed or view == null:
		return
	if _entries.has(view.get_instance_id()):
		_mark_dirty()


## Removes `view` from this batch, hiding the MultiMesh cleanly when empty.
func unregister(view: Node3D) -> void:
	if _disposed or view == null:
		return
	var vid := view.get_instance_id()
	if not _entries.has(vid):
		return
	_entries.erase(vid)
	if _entries.is_empty():
		_dirty = false
		set_process(false)
		visible = false
		_last_transforms.clear()
		_last_colors.clear()
		if multimesh != null:
			multimesh.visible_instance_count = 0
		return
	_mark_dirty()


## Clears internal state and viewport metadata right before external static teardown frees `self`.
func prepare_dispose() -> void:
	_disposed = true
	_dirty = false
	_entries.clear()
	set_process(false)
	visible = false
	if multimesh != null:
		multimesh.visible_instance_count = 0
	_clear_viewport_meta()


## Rebuilds the compacted MultiMesh transform + color buffer immediately if dirty.
func flush() -> void:
	if _disposed or not _dirty:
		return
	_dirty = false
	if multimesh == null:
		return

	var dead: Array[int] = []
	var visible_views: Array[Node3D] = []
	var visible_opacities := PackedFloat32Array()

	for vid_v in _entries.keys():
		var vid := int(vid_v)
		var rec := _entries[vid] as Dictionary
		var wref := rec["view"] as WeakRef
		var obj: Variant = wref.get_ref() if wref != null else null
		if not (obj is Node3D and is_instance_valid(obj)):
			dead.append(vid)
			continue
		if not bool(rec["active"]):
			continue
		var opacity := float(rec["opacity"])
		if opacity <= 0.001:
			continue
		var view := obj as Node3D
		if not view.is_inside_tree() or not view.is_visible_in_tree():
			continue
		visible_views.append(view)
		visible_opacities.append(opacity)

	for vid in dead:
		_entries.erase(vid)

	if _entries.is_empty():
		visible = false
		_last_transforms.clear()
		_last_colors.clear()
		multimesh.visible_instance_count = 0
		set_process(false)
		return

	var count := visible_views.size()
	if count > multimesh.instance_count:
		var next_cap := maxi(multimesh.instance_count, MIN_CAPACITY)
		while next_cap < count:
			next_cap *= 2
		multimesh.instance_count = next_cap

	_last_transforms.resize(count)
	_last_colors.resize(count)
	for i in count:
		var view := visible_views[i]
		var xf := _shadow_transform_for(view)
		var col := Color(1.0, 1.0, 1.0, visible_opacities[i])
		multimesh.set_instance_transform(i, xf)
		multimesh.set_instance_color(i, col)
		_last_transforms[i] = xf
		_last_colors[i] = col

	multimesh.visible_instance_count = count
	visible = count > 0
	_flush_count += 1
	set_process(false)


func _process(_delta: float) -> void:
	flush()
	if not _disposed and not _dirty:
		set_process(false)


func _mark_dirty() -> void:
	if _disposed:
		return
	_dirty = true
	if not is_processing():
		set_process(true)


func _clear_viewport_meta() -> void:
	if _viewport_ref == null:
		return
	var vp_obj: Variant = _viewport_ref.get_ref()
	if vp_obj is Viewport and is_instance_valid(vp_obj):
		var vp := vp_obj as Viewport
		if vp.has_meta(META) and vp.get_meta(META) == self:
			vp.remove_meta(META)


static func _shadow_scale_for(view: Node3D) -> Vector3:
	if view != null and view.has_method(&"is_seated") and bool(view.call(&"is_seated")):
		return SEATED_SHADOW_SCALE
	return Vector3.ONE


static func _shadow_transform_for(view: Node3D) -> Transform3D:
	var gx := view.global_transform
	var s_scale := _shadow_scale_for(view)
	var ground_n := Vector3.UP
	var gmod: Variant = view.get("ground_modifier")
	if gmod != null and is_instance_valid(gmod):
		var cn: Variant = gmod.get("cached_ground_normal")
		if cn is Vector3 and (cn as Vector3).y >= 0.7:
			ground_n = (cn as Vector3).normalized()

	if ground_n.distance_squared_to(Vector3.UP) <= 0.0001:
		return gx * Transform3D(Basis.from_scale(s_scale), Vector3(0.0, CONTACT_SHADOW_Y_M, 0.0))

	# On sloped terrain, tilt the quad cleanly onto the sampled ground plane while
	# preserving the token's XZ footprint scale and yaw.
	var sx := gx.basis.x.length() * s_scale.x
	var sy := gx.basis.y.length()
	var sz := gx.basis.z.length() * s_scale.z
	var fwd := gx.basis.z
	var proj_fwd := fwd - ground_n * fwd.dot(ground_n)
	if proj_fwd.length_squared() < 1.0e-5:
		proj_fwd = Vector3.FORWARD - ground_n * Vector3.FORWARD.dot(ground_n)
	proj_fwd = proj_fwd.normalized()
	var right := ground_n.cross(proj_fwd).normalized()
	var tilted := Basis(right * sx, ground_n * sy, proj_fwd * sz)
	return Transform3D(tilted, gx.origin + ground_n * (SLOPE_CLEARANCE_Y_M * maxf(sy, 0.01)))


## Diagnostics for unit tests & benchmarks.
func registered_count() -> int:
	return _entries.size()


func active_shadow_count() -> int:
	return multimesh.visible_instance_count if multimesh != null else 0


func is_dirty() -> bool:
	return _dirty


func flush_count() -> int:
	return _flush_count


func last_transforms() -> Array[Transform3D]:
	return _last_transforms


func last_colors() -> PackedColorArray:
	return _last_colors
