class_name FowField
extends Node

## Two-tier hybrid Line-of-Sight & Fog-of-War controller per floor:
##   1. Exact C++ 2D angular-sweep visibility polygons (`VisibilityNative.visibility_polygon_2d`)
##      for each observer on its floor + exact 3D-projected cross-floor atrium visibility polygons
##      (`VisibilityNative.project_opening_visibility_2d`) through upper-floor `slab_openings[]`.
##   2. Synchronous GPU triangle-fan rasterization (`RenderingServer.canvas_item_add_triangle_array`
##      on demand-driven `SubViewport`s with `UPDATE_ONCE`) into per-floor `fow_visible` (cleared
##      per update) and `fow_explored` (persistent accumulation via `CLEAR_MODE_ONCE -> NEVER`),
##      zero GPU cost on idle frames and `< 0.3 ms` GPU on observer move / door toggle.
##   3. Exact 3D eye-to-target segment LoS (`VisibilityNative.test_los_3d`) for token/target sight
##      across floors, balconies, parapets, windows, and toggleable doors.
##
## STRICT DECOUPLING INVARIANT: This class has NO knowledge of camera cutaway (`view_floor`) or
## roof visibility. Toggling cutaway or hiding the roof never triggers recompute or touches
## `fow_visible` or `fow_explored`.

const DEFAULT_RESOLUTION := 256
const DEFAULT_VISION_RADIUS := 18.0
const EYE_HEIGHT_M := 1.5

var bounds := Rect2(-16.0, -16.0, 32.0, 32.0)
var resolution := DEFAULT_RESOLUTION
var floor_count := 0
var revision := 0

var _plan: BuildingPlan = null
## Observers: Array of {"id": String, "pos": Vector3, "floor": int, "radius": float, "eye_h": float}
var _observers: Array[Dictionary] = []
## Exact CPU visibility polygons per floor (Array[Array[PackedVector2Array]]).
var _vis_polys: Array[Array] = []
## Last submitted visibility polygons per floor (for exact collision-free dirty detection).
var _last_vis_polys: Array[Array] = []
## Persistent CPU history of all visibility polygons ever seen on each floor.
var _exp_polys: Array[Array] = []
## Cached authoritative 3D wall quads and floor slabs (rebuilt only on plan.revision change).
var _cached_plan_rev := -1
var _wall_quads_3d := PackedFloat32Array()
var _slabs_3d: Array = []

## Per-floor GPU SubViewports & canvas items (drawn synchronously via RenderingServer).
var _vis_vps: Array[SubViewport] = []
var _exp_vps: Array[SubViewport] = []
var _vis_nodes: Array[Node2D] = []
var _exp_nodes: Array[Node2D] = []
var _exp_needs_clear: Array[bool] = []
var _exp_dirty_for_draw: Array[bool] = []
var _exp_flushed: Array[bool] = []
var _exp_pending_fans: Array[Array] = []
var _last_cpu_ms := 0.0
var _update_count := 0


func _enter_tree() -> void:
	_connect_post_draw()


func _exit_tree() -> void:
	if RenderingServer.frame_post_draw.is_connected(_on_frame_post_draw):
		RenderingServer.frame_post_draw.disconnect(_on_frame_post_draw)


func _connect_post_draw() -> void:
	if not RenderingServer.frame_post_draw.is_connected(_on_frame_post_draw):
		RenderingServer.frame_post_draw.connect(_on_frame_post_draw)


## Called after each frame renders: disarms pending GPU clear flags and marks accumulated
## explored fans as baked into `fow_explored` so the next frame's recompute can start fresh.
func _on_frame_post_draw() -> void:
	for fi in mini(_exp_dirty_for_draw.size(), _exp_vps.size()):
		if not _exp_dirty_for_draw[fi]:
			continue
		_exp_dirty_for_draw[fi] = false
		_exp_needs_clear[fi] = false
		_exp_flushed[fi] = true
		_exp_pending_fans[fi].clear()
		if is_instance_valid(_exp_vps[fi]):
			_exp_vps[fi].render_target_clear_mode = SubViewport.CLEAR_MODE_NEVER


## Configures the FoW field for `plan` over world XZ `world_bounds`.
func setup(
	plan: BuildingPlan,
	world_bounds := Rect2(-16.0, -16.0, 32.0, 32.0),
	tex_resolution := DEFAULT_RESOLUTION
) -> void:
	_connect_post_draw()
	_clear_viewports()
	_plan = plan
	bounds = world_bounds
	resolution = maxi(32, tex_resolution)
	floor_count = maxi(1, plan.floor_count())
	_cached_plan_rev = -1
	_vis_polys.clear()
	_last_vis_polys.clear()
	_exp_polys.clear()
	_exp_needs_clear.clear()
	_exp_dirty_for_draw.clear()
	_exp_flushed.clear()
	_exp_pending_fans.clear()
	for fi in floor_count:
		_vis_polys.append([])
		_last_vis_polys.append([])
		_exp_polys.append([])
		_exp_needs_clear.append(true)
		_exp_dirty_for_draw.append(true)
		_exp_flushed.append(false)
		_exp_pending_fans.append([])
		_create_floor_viewports(fi)
	_sync_plan_3d()


## Replaces the active player observer list and recomputes visibility + FoW.
func set_observers(observers: Array[Dictionary]) -> Dictionary:
	_observers.clear()
	for obs in observers:
		var pos: Vector3 = obs.get("pos", Vector3.ZERO)
		var fi := int(obs.get("floor", _plan.floor_index_for_y(pos.y) if _plan != null else 0))
		(
			_observers
			. append(
				{
					"id": String(obs.get("id", "obs")),
					"pos": pos,
					"floor": fi,
					"radius": float(obs.get("radius", DEFAULT_VISION_RADIUS)),
					"eye_h": float(obs.get("eye_h", EYE_HEIGHT_M)),
				}
			)
		)
	return recompute()


## Moves or adds one observer by `id` and recomputes visibility + FoW.
func set_observer(
	id: String, pos: Vector3, floor_idx: int, radius := DEFAULT_VISION_RADIUS, eye_h := EYE_HEIGHT_M
) -> Dictionary:
	var rec := {
		"id": id,
		"pos": pos,
		"floor": floor_idx,
		"radius": radius,
		"eye_h": eye_h,
	}
	var found := false
	for i in _observers.size():
		if String(_observers[i]["id"]) == id:
			_observers[i] = rec
			found = true
			break
	if not found:
		_observers.append(rec)
	return recompute()


## Resets explored fog on every floor (clears GPU explored SubViewports on next render).
func reset_explored() -> void:
	for fi in floor_count:
		_exp_polys[fi].clear()
		_last_vis_polys[fi] = []
		_exp_pending_fans[fi].clear()
		_exp_needs_clear[fi] = true
		_exp_dirty_for_draw[fi] = true
		_exp_flushed[fi] = false
		if fi < _exp_vps.size():
			RenderingServer.canvas_item_clear(_exp_nodes[fi].get_canvas_item())
			_exp_vps[fi].render_target_clear_mode = SubViewport.CLEAR_MODE_ONCE
			_exp_vps[fi].render_target_update_mode = SubViewport.UPDATE_ONCE


## Recomputes exact 2D per-floor visibility polygons, 3D cross-floor atrium projections, and
## submits exact star-shaped triangle fans synchronously to the GPU `SubViewport`s (`UPDATE_ONCE`).
func recompute() -> Dictionary:
	var t0 := Time.get_ticks_usec()
	if _plan == null:
		return {"ms": 0.0, "polygons": 0}
	_sync_plan_3d()

	var floor_segs: Array[PackedVector2Array] = []
	var floor_fans: Array[Array] = []
	for fi in floor_count:
		floor_segs.append(_plan.occluder_segments_2d(fi, false))
		_vis_polys[fi] = []
		floor_fans.append([])

	var total_polys := 0
	for obs in _observers:
		var fi := clampi(int(obs["floor"]), 0, floor_count - 1)
		var pos: Vector3 = obs["pos"]
		var orig2 := Vector2(pos.x, pos.z)
		var rad := float(obs["radius"])
		var poly := VisibilityNative.visibility_polygon_2d(orig2, rad, floor_segs[fi])
		if poly.size() >= 3:
			_vis_polys[fi].append(poly)
			floor_fans[fi].append({"center": orig2, "poly": poly, "star": true})
			total_polys += 1
			if fi > 0:
				var f_dict := _plan.get_floor(fi)
				var openings: Array = f_dict.get("slab_openings", [])
				if not openings.is_empty():
					var slab_y := float(f_dict["floor_y"])
					var lower_y := float(_plan.get_floor(fi - 1).get("floor_y", 0.0))
					var eye := _observer_eye(obs)
					var proj := VisibilityNative.project_opening_visibility_2d(
						eye, slab_y, lower_y, rad, poly, openings, floor_segs[fi - 1]
					)
					for pp: PackedVector2Array in proj:
						if pp.size() >= 3:
							_vis_polys[fi - 1].append(pp)
							floor_fans[fi - 1].append({"center": pp[0], "poly": pp, "star": false})
							total_polys += 1

	# Synchronously populate GPU triangle arrays ONLY on floors whose visibility changed.
	# Pending explored fans and CLEAR_MODE_ONCE are preserved across same-frame recomputes until
	# `_on_frame_post_draw()` confirms the GPU has actually rendered them.
	var dirty_floors := 0
	for fi in floor_count:
		if fi >= _vis_vps.size():
			continue
		var fans: Array = floor_fans[fi]
		var poly_changed := _vis_polys[fi] != _last_vis_polys[fi]
		if not poly_changed and (not _exp_needs_clear[fi] or _exp_dirty_for_draw[fi]):
			continue
		_last_vis_polys[fi] = _vis_polys[fi].duplicate()
		dirty_floors += 1
		RenderingServer.canvas_item_clear(_vis_nodes[fi].get_canvas_item())
		_append_fans_to_canvas(_vis_nodes[fi].get_canvas_item(), fans)
		_vis_vps[fi].render_target_update_mode = SubViewport.UPDATE_ONCE

		var exp_ci := _exp_nodes[fi].get_canvas_item()
		if _exp_flushed[fi]:
			RenderingServer.canvas_item_clear(exp_ci)
			_exp_pending_fans[fi].clear()
			_exp_flushed[fi] = false
		if poly_changed:
			_exp_polys[fi].append_array(_vis_polys[fi])
			var new_fans: Array = []
			for fan: Dictionary in fans:
				if not _has_pending_poly(_exp_pending_fans[fi], fan["poly"]):
					_exp_pending_fans[fi].append(fan)
					new_fans.append(fan)
			_append_fans_to_canvas(exp_ci, new_fans)
		_exp_vps[fi].render_target_clear_mode = (
			SubViewport.CLEAR_MODE_ONCE if _exp_needs_clear[fi] else SubViewport.CLEAR_MODE_NEVER
		)
		_exp_dirty_for_draw[fi] = true
		_exp_vps[fi].render_target_update_mode = SubViewport.UPDATE_ONCE

	_last_cpu_ms = (Time.get_ticks_usec() - t0) / 1000.0
	_update_count += 1
	revision += 1
	return {
		"ms": _last_cpu_ms,
		"polygons": total_polys,
		"dirty_floors": dirty_floors,
		"revision": revision,
	}


## Exact 3D eye-to-target segment LoS check from `eye` to `target` against the building's
## authoritative wall quads and floor slabs (respecting `slab_openings[]`, parapets, open/closed
## doors, and windows). Completely independent of camera cutaway or roof hide.
func test_los_3d(eye: Vector3, target: Vector3) -> Dictionary:
	_sync_plan_3d()
	return VisibilityNative.test_los_3d(eye, target, _wall_quads_3d, _slabs_3d)


## True when any active observer currently has exact 3D LoS to `target_pos` (within its vision
## radius). Used for authoritative enemy token visibility.
func is_target_visible_3d(target_pos: Vector3) -> bool:
	_sync_plan_3d()
	for obs in _observers:
		var eye := _observer_eye(obs)
		if eye.distance_to(target_pos) > float(obs["radius"]):
			continue
		var res := VisibilityNative.test_los_3d(eye, target_pos, _wall_quads_3d, _slabs_3d)
		if bool(res.get("visible", false)):
			return true
	return false


func _observer_eye(obs: Dictionary) -> Vector3:
	var pos: Vector3 = obs["pos"]
	var fi := clampi(int(obs["floor"]), 0, maxi(0, floor_count - 1))
	var f_dict := _plan.get_floor(fi) if _plan != null else {}
	var floor_y := float(f_dict.get("floor_y", pos.y))
	return Vector3(pos.x, floor_y + float(obs["eye_h"]), pos.z)


## Exact CPU query: true when `xz` on `floor_idx` is currently inside any active visibility polygon.
func is_visible_2d(floor_idx: int, xz: Vector2) -> bool:
	if floor_idx < 0 or floor_idx >= _vis_polys.size():
		return false
	for poly: PackedVector2Array in _vis_polys[floor_idx]:
		if VisibilityNative.point_in_polygon_2d(xz, poly, false):
			return true
	return false


## Exact CPU query: true when `xz` on `floor_idx` has ever been explored.
func is_explored_2d(floor_idx: int, xz: Vector2) -> bool:
	if floor_idx < 0 or floor_idx >= _exp_polys.size():
		return false
	for poly: PackedVector2Array in _exp_polys[floor_idx]:
		if VisibilityNative.point_in_polygon_2d(xz, poly, false):
			return true
	return false


## Returns the GPU ViewportTexture of `fow_visible` for `floor_idx`.
func get_visible_texture(floor_idx: int) -> Texture2D:
	if floor_idx < 0 or floor_idx >= _vis_vps.size():
		return null
	return _vis_vps[floor_idx].get_texture()


## Returns the GPU ViewportTexture of `fow_explored` for `floor_idx`.
func get_explored_texture(floor_idx: int) -> Texture2D:
	if floor_idx < 0 or floor_idx >= _exp_vps.size():
		return null
	return _exp_vps[floor_idx].get_texture()


## Shader rect mapping world XZ to FoW UV: (origin.x, origin.y, 1/width, 1/height).
func shader_rect() -> Vector4:
	return Vector4(
		bounds.position.x,
		bounds.position.y,
		1.0 / maxf(bounds.size.x, 1e-3),
		1.0 / maxf(bounds.size.y, 1e-3)
	)


## Returns exact current visibility polygons on `floor_idx` (for tests and debug verification).
func visible_polygons(floor_idx: int) -> Array:
	if floor_idx < 0 or floor_idx >= _vis_polys.size():
		return []
	return _vis_polys[floor_idx]


## Schedules a GPU SubViewport redraw on floor `floor_idx` (or all floors when `floor_idx < 0`)
## without recomputing CPU visibility (used by GPU-only A/B measurements).
func trigger_gpu_redraw_once(floor_idx := -1) -> void:
	for fi in _vis_vps.size():
		if floor_idx >= 0 and fi != floor_idx:
			continue
		_vis_vps[fi].render_target_update_mode = SubViewport.UPDATE_ONCE
		_exp_vps[fi].render_target_update_mode = SubViewport.UPDATE_ONCE


## Last CPU recompute duration (ms).
func last_cpu_ms() -> float:
	return _last_cpu_ms


## Number of recomputes executed so far (proves camera cutaway / roof toggles trigger 0 updates).
func update_count() -> int:
	return _update_count


static func _has_pending_poly(pending: Array, poly: PackedVector2Array) -> bool:
	for fan: Dictionary in pending:
		if fan["poly"] == poly:
			return true
	return false


func _append_fans_to_canvas(ci_rid: RID, fans: Array) -> void:
	if fans.is_empty():
		return
	var sx := float(resolution) / maxf(bounds.size.x, 1e-4)
	var sz := float(resolution) / maxf(bounds.size.y, 1e-4)
	var ox := bounds.position.x
	var oz := bounds.position.y
	var verts := PackedVector2Array()
	var indices := PackedInt32Array()
	var colors := PackedColorArray()
	for fan: Dictionary in fans:
		var poly: PackedVector2Array = fan["poly"]
		var n := poly.size()
		if n < 3:
			continue
		var base := verts.size()
		if bool(fan["star"]):
			var c: Vector2 = fan["center"]
			verts.append(Vector2((c.x - ox) * sx, (c.y - oz) * sz))
			colors.append(Color.WHITE)
			for i in n:
				verts.append(Vector2((poly[i].x - ox) * sx, (poly[i].y - oz) * sz))
				colors.append(Color.WHITE)
			for i in n:
				indices.append(base)
				indices.append(base + 1 + i)
				indices.append(base + 1 + ((i + 1) % n))
		else:
			var tri := Geometry2D.triangulate_polygon(poly)
			if tri.size() >= 3:
				for i in n:
					verts.append(Vector2((poly[i].x - ox) * sx, (poly[i].y - oz) * sz))
					colors.append(Color.WHITE)
				for idx in tri:
					indices.append(base + idx)
	if not indices.is_empty():
		RenderingServer.canvas_item_add_triangle_array(ci_rid, indices, verts, colors)


func _sync_plan_3d() -> void:
	if _plan == null or _cached_plan_rev == _plan.revision:
		return
	_cached_plan_rev = _plan.revision
	_wall_quads_3d = _plan.wall_quads_3d()
	_slabs_3d = _plan.slabs_3d(true)


func _create_floor_viewports(floor_idx: int) -> void:
	var vis_vp := _make_vp("FowVis_F%d" % floor_idx, SubViewport.CLEAR_MODE_ALWAYS)
	var vis_node := Node2D.new()
	vis_node.name = "Canvas"
	vis_vp.add_child(vis_node)
	add_child(vis_vp)
	_vis_vps.append(vis_vp)
	_vis_nodes.append(vis_node)

	var exp_vp := _make_vp("FowExp_F%d" % floor_idx, SubViewport.CLEAR_MODE_ONCE)
	var exp_node := Node2D.new()
	exp_node.name = "Canvas"
	exp_vp.add_child(exp_node)
	add_child(exp_vp)
	_exp_vps.append(exp_vp)
	_exp_nodes.append(exp_node)


func _make_vp(vp_name: String, clear_mode: SubViewport.ClearMode) -> SubViewport:
	var vp := SubViewport.new()
	vp.name = vp_name
	vp.size = Vector2i(resolution, resolution)
	vp.disable_3d = true
	vp.transparent_bg = true
	vp.use_hdr_2d = false
	vp.msaa_2d = Viewport.MSAA_DISABLED
	vp.canvas_item_default_texture_filter = Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_LINEAR
	vp.render_target_clear_mode = clear_mode
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	return vp


func _clear_viewports() -> void:
	for vp in _vis_vps:
		if is_instance_valid(vp):
			if vp.get_parent() != null:
				vp.get_parent().remove_child(vp)
			vp.queue_free()
	for vp in _exp_vps:
		if is_instance_valid(vp):
			if vp.get_parent() != null:
				vp.get_parent().remove_child(vp)
			vp.queue_free()
	_vis_vps.clear()
	_exp_vps.clear()
	_vis_nodes.clear()
	_exp_nodes.clear()
