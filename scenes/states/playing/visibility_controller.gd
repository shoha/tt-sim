class_name VisibilityController
extends Node

## Live Play Dynamic Visibility & Fog of War controller.
##
## Wires `TTVisibilityNative` (`VisibilityNative`, with GDScript fallback), `FowField`, and
## `MapOccluders` into live Play mode with zero breaking impact on existing maps:
##   - Defaults to OFF (`enabled = false`) on every map: 0 GPU cost and 0 CPU cost when idle.
##   - Dirty-flagged recompute: updates only on token move, door toggle, vision change, map edit,
##     or GM brush stroke (never per frame at rest).
##   - Enforces GM vs Player perspective: Players (and GM in "Preview as Player") see strict
##     unexplored shroud, explored memory glaze, and only non-allied tokens currently in LoS;
##     GMs see dimmed fog and keep full map & token control (unseen enemies softly dimmed).
##   - Provides a modal GM Reveal / Hide Fog brush with compact explored-bitset serialization
##     and XOR delta sync for P2P and late joiners (`FowSyncCodec`).

signal enabled_changed(enabled: bool)
signal preview_as_player_changed(previewing: bool)
signal default_vision_radius_changed(radius_m: float)
signal brush_mode_changed(mode: int)
signal brush_toggled(active: bool)
signal fow_updated(stats: Dictionary)

enum BrushMode { NONE = 0, REVEAL = 1, HIDE = 2 }

## Re-exported hit kind for 3D terrain ridge occlusion (`MapOccluders.HIT_TERRAIN`).
const HIT_TERRAIN := MapOccluders.HIT_TERRAIN

const OVERLAY_SHADER_PATH := "res://shaders/fow_overlay.gdshader"
const OVERLAY_RENDER_PRIORITY := 12
const MIN_VISION_RADIUS_M := 3.0
const MAX_VISION_RADIUS_M := 60.0
const MIN_BRUSH_RADIUS_M := 0.75
const MAX_BRUSH_RADIUS_M := 15.0
const DEFAULT_BRUSH_RADIUS_M := 3.0
const TOKEN_CHEST_HEIGHT_M := 1.1
const RAYCAST_LENGTH := 1000.0
const BRUSH_RING_SEGMENTS := 36

## Fog of War defaults to OFF on every map so existing maps/tests/renders are completely unaffected.
var enabled: bool = false
## GM-only toggle: renders shroud and hides unseen enemy tokens exactly as Players experience it.
var preview_as_player: bool = false
## Default vision reach in meters for tokens whose `vision_radius_m < 0.0`.
var default_vision_radius_m: float = FowField.DEFAULT_VISION_RADIUS
## Active GM manual fog brush mode (`BrushMode.NONE`, `REVEAL`, or `HIDE`).
var brush_mode: int = BrushMode.NONE
## Radius of the GM Reveal / Hide fog brush in meters.
var brush_radius_m: float = DEFAULT_BRUSH_RADIUS_M
## Active `FowField` child node (created on setup, configured on map load).
var fow: FowField = null

var _own_fow: FowField = null
var _occluders := MapOccluders.new()
var _camera: Camera3D = null
var _world_viewport: SubViewport = null
var _game_map: GameMapBase = null
var _level_data: LevelData = null
var _map_instance: Node3D = null
var _map_doc: MapDocument = null
var _building_views: Array[BuildingView] = []
var _room_view: RoomView = null
var _map_bounds := Rect2(-32.0, -32.0, 64.0, 64.0)

var _overlay_mesh: MeshInstance3D = null
var _overlay_mat: ShaderMaterial = null
var _building_skip_mask_tex: ImageTexture = null
var _brush_canvas: CanvasLayer = null
var _brush_draw: Control = null

var _dirty: bool = false
var _occluders_dirty: bool = true
var _recompute_count: int = 0
var _tracked_tokens: Dictionary = {}  # instance_id -> BoardToken
var _allied_ids: Dictionary = {}

var _brush_dragging: bool = false
var _brush_stroke_floor: int = -1
var _brush_stroke_reveal: bool = true
var _brush_pre_stroke_bits := PackedByteArray()
var _brush_cursor_world := Vector3.INF
var _brush_cursor_dirty: bool = false


func _ready() -> void:
	set_process(false)


func _exit_tree() -> void:
	_disconnect_autoload_signals()
	_disconnect_all_tokens()
	_free_overlays()


## Wires this controller to `game_map`, creates its `FowField`, and connects autoload listeners.
func setup(game_map: GameMapBase, cam: Camera3D = null, viewport: SubViewport = null) -> void:
	_game_map = game_map
	_camera = (
		cam if cam != null else (game_map.get(&"camera_node") as Camera3D if game_map else null)
	)
	_world_viewport = (
		viewport
		if viewport != null
		else (game_map.get(&"world_viewport") as SubViewport if game_map else null)
	)
	if _own_fow == null or not is_instance_valid(_own_fow):
		_own_fow = FowField.new()
		_own_fow.name = "FowField"
		add_child(_own_fow)
		_own_fow.setup_dynamic(_map_bounds, 1, FowField.DEFAULT_RESOLUTION)
	fow = _own_fow
	_connect_autoload_signals()
	_setup_brush_overlay()


## Binds the loaded map's geometry, document, and bounds; FoW remains OFF by default unless
## already enabled (e.g. by an incoming host sync packet).
func on_map_loaded(
	level_data: LevelData, map_instance: Node3D, map_doc: MapDocument = null
) -> void:
	_level_data = level_data
	_map_instance = map_instance
	_map_doc = map_doc
	_discover_map_views()
	_map_bounds = _compute_map_bounds()
	_configure_fow_field()
	_occluders_dirty = true
	extract_occluders()
	_sync_existing_tokens()
	if enabled:
		_sync_overlay_uniforms()
		mark_dirty()
	else:
		_set_overlay_visible(false)
		_restore_all_token_visibility()


## Tears down map-bound state cleanly when a level unloads (zero leaked references or orphans).
func on_map_clearing() -> void:
	set_brush_mode(BrushMode.NONE)
	_disconnect_all_tokens()
	_restore_all_token_visibility()
	_level_data = null
	_map_instance = null
	_map_doc = null
	_building_views.clear()
	_room_view = null
	_building_skip_mask_tex = null
	if _overlay_mat != null:
		_overlay_mat.set_shader_parameter("fow_vis", null)
		_overlay_mat.set_shader_parameter("fow_exp", null)
		_overlay_mat.set_shader_parameter("fow_skip_mask", null)
		_overlay_mat.set_shader_parameter("fow_skip_on", 0.0)
	if is_instance_valid(_own_fow):
		_own_fow.reset_explored()
		fow = _own_fow
	_occluders.clear()
	_allied_ids.clear()
	enabled = false
	preview_as_player = false
	_dirty = false
	_occluders_dirty = true
	_set_overlay_visible(false)
	set_process(false)


# =============================================================================
# PUBLIC CONTROLS (GM & API)
# =============================================================================


## Enables or disables Dynamic Fog of War. Defaults to OFF on all maps.
func set_enabled(on: bool, broadcast := true) -> void:
	if enabled == on:
		return
	enabled = on
	if not enabled:
		set_brush_mode(BrushMode.NONE)
		_set_overlay_visible(false)
		_restore_all_token_visibility()
		_dirty = false
		set_process(false)
	else:
		_ensure_overlay_mesh()
		_configure_fow_field()
		_occluders_dirty = true
		mark_dirty()
		recompute_now()
	enabled_changed.emit(enabled)
	if broadcast and NetworkManager.is_networked() and NetworkManager.is_host():
		_broadcast_full_sync()


## Toggles GM "Preview as Player" mode (hides unseen enemies and renders opaque player shroud).
func set_preview_as_player(previewing: bool) -> void:
	if preview_as_player == previewing:
		return
	preview_as_player = previewing
	if enabled:
		_sync_overlay_uniforms()
		_apply_token_visibility()
	preview_as_player_changed.emit(preview_as_player)


## Sets the table default vision radius in meters (for tokens without a per-token override).
func set_default_vision_radius(radius_m: float, broadcast := true) -> void:
	var clamped := clampf(radius_m, MIN_VISION_RADIUS_M, MAX_VISION_RADIUS_M)
	if is_equal_approx(default_vision_radius_m, clamped):
		return
	default_vision_radius_m = clamped
	default_vision_radius_changed.emit(default_vision_radius_m)
	if enabled:
		mark_dirty()
	if broadcast and NetworkManager.is_networked() and NetworkManager.is_host():
		_broadcast_sync_bytes(FowSyncCodec.encode_settings(enabled, default_vision_radius_m))


## Sets the GM Reveal / Hide manual fog brush radius in meters.
func set_brush_radius(radius_m: float) -> void:
	brush_radius_m = clampf(radius_m, MIN_BRUSH_RADIUS_M, MAX_BRUSH_RADIUS_M)
	if _brush_draw != null:
		_brush_draw.queue_redraw()


## Arms or disarms the modal GM Reveal / Hide fog brush.
func set_brush_mode(mode: int) -> void:
	if brush_mode == mode:
		return
	if _brush_dragging:
		_finish_brush_stroke()
	var was_active := brush_mode != BrushMode.NONE
	brush_mode = mode
	var now_active := brush_mode != BrushMode.NONE
	_brush_cursor_world = Vector3.INF
	if now_active:
		if not enabled:
			set_enabled(true)
		set_process(true)
	elif not _dirty:
		set_process(false)
	if _brush_draw != null:
		_brush_draw.queue_redraw()
	brush_mode_changed.emit(brush_mode)
	if was_active != now_active:
		brush_toggled.emit(now_active)


## True while the modal GM Reveal / Hide fog brush is active (GameMap modal tool contract).
func is_brush_active() -> bool:
	return brush_mode != BrushMode.NONE


## True while a GM fog brush stroke drag is in progress.
func is_brush_dragging() -> bool:
	return _brush_dragging


## Exits the modal GM fog brush (GameMap modal tool contract).
func deactivate_brush() -> void:
	set_brush_mode(BrushMode.NONE)


## Resets explored fog across every floor and recomputes live vision from active observers.
func reset_explored(broadcast := true) -> void:
	if fow == null:
		return
	fow.reset_explored()
	if enabled:
		recompute_now()
	if broadcast and NetworkManager.is_networked() and NetworkManager.is_host():
		_broadcast_full_sync()


## Reveals the entire map's explored fog across every floor.
func reveal_all(broadcast := true) -> void:
	if fow == null:
		return
	fow.reveal_all(-1)
	if enabled:
		_sync_overlay_uniforms()
		_apply_token_visibility()
	if broadcast and NetworkManager.is_networked() and NetworkManager.is_host():
		_broadcast_full_sync()


## Paints a manual GM Reveal (`reveal = true`) or Hide (`reveal = false`) circle into explored fog.
## When `forced_floor >= 0`, paints strictly on that floor (used during a continuous brush drag so
## crossing a balcony/drop never mutates a different floor than the stroke's baseline bitset).
## Returns true when at least one explored bit changed.
func apply_brush_at(
	world_pos: Vector3, reveal: bool, broadcast := false, forced_floor := -1
) -> bool:
	if fow == null:
		return false
	var floor_idx := forced_floor if forced_floor >= 0 else _floor_for_pos(world_pos)
	var before := fow.get_explored_bitset(floor_idx) if broadcast else PackedByteArray()
	var changed := fow.paint_explored_circle(
		floor_idx, Vector2(world_pos.x, world_pos.z), brush_radius_m, reveal
	)
	if changed:
		if enabled:
			_sync_overlay_uniforms()
			_apply_token_visibility()
		if broadcast and NetworkManager.is_networked() and NetworkManager.is_host():
			_broadcast_delta_sync(floor_idx, before, reveal)
	return changed


## Toggles an enterable BuildingView door and recomputes visibility immediately.
func toggle_door(portal_id: String) -> Dictionary:
	var stats := {}
	for bv in _building_views:
		if (
			is_instance_valid(bv)
			and bv.plan != null
			and not bv.plan.get_portal(portal_id).is_empty()
		):
			stats = bv.toggle_door(portal_id, false, not enabled)
			break
	notify_building_door_changed()
	return stats


## Notifies FoW that an enterable building door opened or closed and recomputes live visibility.
func notify_building_door_changed() -> void:
	_occluders_dirty = true
	if enabled:
		recompute_now()


## Refreshes discovered BuildingViews (e.g. after live map edits or dynamic mounts).
func refresh_building_views() -> void:
	_discover_map_views()
	_configure_fow_field()
	_occluders_dirty = true
	extract_occluders()
	if enabled:
		recompute_now()


## Injects custom 2D/3D occluders (useful for scripted encounters or deterministic unit tests).
func set_custom_occluders(
	segs_2d: PackedVector2Array, quads_3d := PackedFloat32Array(), slabs: Array = []
) -> void:
	_occluders.set_custom(segs_2d, quads_3d, slabs)
	_occluders_dirty = true
	extract_occluders()
	if enabled:
		mark_dirty()


## Extracts live 2D sight segments and 3D wall quads / slabs from the active map.
func extract_occluders() -> void:
	_occluders_dirty = false
	var ground: GroundHeightField = null
	if _game_map != null and _game_map.has_method(&"get_grid_ground"):
		ground = _game_map.call(&"get_grid_ground") as GroundHeightField
	_occluders.rebuild(_map_doc, ground, _building_views, _room_view)
	if fow == null:
		return
	if _building_views.is_empty():
		var per_floor: Array[PackedVector2Array] = [_occluders.segments_2d]
		fow.set_external_occluders(per_floor, _occluders.wall_quads_3d, _occluders.slabs_3d)
	elif _building_views.size() == 1:
		var per_floor: Array[PackedVector2Array] = [_occluders.segments_2d]
		fow.set_external_occluders(
			per_floor, _occluders.outdoor_wall_quads_3d, _occluders.outdoor_slabs_3d
		)
	else:
		var per_floor: Array[PackedVector2Array] = []
		for fi in fow.floor_count:
			var segs := _occluders.segments_2d.duplicate() if fi == 0 else PackedVector2Array()
			for bv in _building_views:
				if is_instance_valid(bv) and bv.plan != null and fi < bv.plan.floor_count():
					segs.append_array(bv.plan.occluder_segments_2d(fi, false))
			per_floor.append(segs)
		fow.set_external_occluders(per_floor, _occluders.wall_quads_3d, _occluders.slabs_3d)


## True when the current local view should enforce strict Player fog & hidden enemy rules.
func is_player_perspective() -> bool:
	return preview_as_player or not NetworkManager.has_gm_access()


## Marks visibility dirty so `_process()` runs one coalesced recompute on the next frame.
func mark_dirty() -> void:
	if not enabled:
		return
	_dirty = true
	set_process(true)


## Number of completed visibility recomputes (proves zero idle recomputation).
func recompute_count() -> int:
	return _recompute_count


## Forces an immediate synchronous visibility recompute (used on toggle, reset, and in tests).
func recompute_now() -> Dictionary:
	_dirty = false
	if not enabled or fow == null:
		return {"ms": 0.0, "polygons": 0}
	if _occluders_dirty:
		extract_occluders()
	var observers := _collect_observers()
	var stats := fow.set_observers(observers)
	_recompute_count += 1
	_sync_overlay_uniforms()
	_apply_token_visibility()
	fow_updated.emit(stats)
	return stats


## Exact 3D line-of-sight test from `eye` to `target` against map wall quads, floor slabs, and
## terrain heightfield ridges (TTVisibilityNative when loaded, GDScript fallback otherwise).
func test_los_3d(eye: Vector3, target: Vector3) -> Dictionary:
	if _occluders_dirty:
		extract_occluders()
	return _occluders.test_los_3d(eye, target)


## Returns the cached 3D wall quads (stride-7 floats) extracted from the active map.
func wall_quads_3d() -> PackedFloat32Array:
	if _occluders_dirty:
		extract_occluders()
	return _occluders.wall_quads_3d


## Returns the cached 3D horizontal floor/roof slabs extracted from the active map.
func slabs_3d() -> Array:
	if _occluders_dirty:
		extract_occluders()
	return _occluders.slabs_3d


# =============================================================================
# COMPACT P2P / LATE-JOINER SYNC
# =============================================================================


## Encodes the full Fog of War state + explored bitsets into a compact zstd-compressed packet.
func encode_sync_full() -> PackedByteArray:
	if fow == null:
		return PackedByteArray()
	return FowSyncCodec.encode_full(enabled, default_vision_radius_m, fow.serialize_explored())


## Encodes a compact directional delta for `floor_idx` between `prev_bits` and current bits.
func encode_sync_delta(
	floor_idx: int, prev_bits: PackedByteArray, reveal: bool = true
) -> PackedByteArray:
	if fow == null:
		return PackedByteArray()
	return FowSyncCodec.encode_delta(
		floor_idx, prev_bits, fow.get_explored_bitset(floor_idx), reveal
	)


## Applies an untrusted compact FoW sync packet (`FULL`, `DELTA`, or `SETTINGS`) from the host.
## Never resizes GPU SubViewports or mutates a `BuildingView`-owned `FowField`'s dimensions from
## network input: a `FULL` packet whose resolution, floor count, or bounds do not match the active
## map's `fow` is rejected cleanly. Returns true when valid and applied.
func apply_sync_bytes(bytes: PackedByteArray) -> bool:
	var decoded := FowSyncCodec.decode(bytes)
	if String(decoded.get("problem", "")) != "":
		push_warning("VisibilityController: refused sync packet: %s" % decoded["problem"])
		return false
	var kind := int(decoded["kind"])
	var data: Dictionary = decoded["data"]
	match kind:
		FowSyncCodec.Kind.FULL:
			if fow == null:
				return false
			var explored: Dictionary = data["explored"]
			var res := int(explored["resolution"])
			var b: Rect2 = explored["bounds"]
			var floors: Array = explored["floors"]
			if (
				fow.resolution != res
				or fow.floor_count != floors.size()
				or not fow.bounds.is_equal_approx(b)
			):
				push_warning(
					(
						"VisibilityController: refused FULL sync with mismatched field "
						+ (
							"(got res=%d floors=%d, want res=%d floors=%d)"
							% [res, floors.size(), fow.resolution, fow.floor_count]
						)
					)
				)
				return false
			if (
				_building_views.size() == 1
				and is_instance_valid(_building_views[0])
				and _building_views[0].fow == null
			):
				var ensured := _building_views[0].ensure_fow()
				if ensured != null:
					fow = ensured
			if not fow.deserialize_explored(explored):
				return false
			default_vision_radius_m = float(data["default_radius_m"])
			default_vision_radius_changed.emit(default_vision_radius_m)
			set_enabled(bool(data["enabled"]), false)
			if enabled:
				recompute_now()
			return true
		FowSyncCodec.Kind.DELTA:
			if fow == null:
				return false
			var fi := int(data["floor"])
			var op := int(data["op"])
			var base_bits := fow.get_explored_bitset(fi)
			var merged := FowSyncCodec.apply_directional_delta(base_bits, data["mask"], op)
			if merged.is_empty():
				return false
			fow.set_explored_bitset(fi, merged)
			if enabled:
				_sync_overlay_uniforms()
				_apply_token_visibility()
			return true
		FowSyncCodec.Kind.SETTINGS:
			set_default_vision_radius(float(data["default_radius_m"]), false)
			set_enabled(bool(data["enabled"]), false)
			return true
	return false


# =============================================================================
# MODAL BRUSH INPUT HANDLING
# =============================================================================


## Processes input while the GM Reveal / Hide fog brush is active. Returns true when consumed.
func handle_input(event: InputEvent) -> bool:
	if brush_mode == BrushMode.NONE:
		return false
	if event is InputEventKey and event.pressed and not event.echo:
		var key := event as InputEventKey
		if key.keycode == KEY_ESCAPE:
			set_brush_mode(BrushMode.NONE)
			return true
		if key.keycode == KEY_BRACKETLEFT:
			set_brush_radius(brush_radius_m - 0.5)
			return true
		if key.keycode == KEY_BRACKETRIGHT:
			set_brush_radius(brush_radius_m + 0.5)
			return true
		return false
	if event is InputEventMouseMotion:
		_brush_cursor_dirty = true
		return false
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
			set_brush_mode(BrushMode.NONE)
			return true
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				var hit := _raycast_ground()
				if hit == Vector3.INF:
					return false
				_start_brush_stroke(hit)
				return true
			if _brush_dragging:
				_finish_brush_stroke()
				return true
	return false


func _start_brush_stroke(hit: Vector3) -> void:
	_brush_cursor_world = hit
	_brush_dragging = true
	_brush_stroke_floor = _floor_for_pos(hit)
	_brush_stroke_reveal = brush_mode == BrushMode.REVEAL
	_brush_pre_stroke_bits = (
		fow.get_explored_bitset(_brush_stroke_floor) if fow != null else PackedByteArray()
	)
	apply_brush_at(hit, _brush_stroke_reveal, false, _brush_stroke_floor)
	if _brush_draw != null:
		_brush_draw.queue_redraw()


func _finish_brush_stroke() -> void:
	if not _brush_dragging:
		return
	var fi := _brush_stroke_floor
	var reveal := _brush_stroke_reveal
	var before := _brush_pre_stroke_bits
	_brush_dragging = false
	_brush_stroke_floor = -1
	_brush_pre_stroke_bits = PackedByteArray()
	if (
		fi >= 0
		and not before.is_empty()
		and NetworkManager.is_networked()
		and NetworkManager.is_host()
	):
		_broadcast_delta_sync(fi, before, reveal)


func _process(_delta: float) -> void:
	if _brush_cursor_dirty and brush_mode != BrushMode.NONE:
		_brush_cursor_dirty = false
		var hit := _raycast_ground()
		_brush_cursor_world = hit
		if _brush_dragging and hit != Vector3.INF:
			apply_brush_at(hit, _brush_stroke_reveal, false, _brush_stroke_floor)
		if _brush_draw != null:
			_brush_draw.queue_redraw()
	if _dirty:
		recompute_now()
	if not _dirty and brush_mode == BrushMode.NONE:
		set_process(false)


# =============================================================================
# OBSERVERS & TOKEN VISIBILITY FILTERING
# =============================================================================


func _collect_observers() -> Array[Dictionary]:
	_allied_ids.clear()
	var tokens := _board_tokens()
	var allied := _select_allied_tokens(tokens)
	var observers: Array[Dictionary] = []
	for token in allied:
		_allied_ids[token.get_instance_id()] = true
		var eff_radius := effective_vision_radius(token)
		if eff_radius <= 1e-3:
			continue
		var pos := _token_world_pos(token)
		var scale_y := clampf(token.get_logical_scale().y, 0.5, 3.0)
		var obs_id := token.network_id if token.network_id != "" else str(token.get_instance_id())
		(
			observers
			. append(
				{
					"id": obs_id,
					"pos": pos,
					"floor": _floor_for_pos(pos),
					"radius": eff_radius,
					"eye_h": clampf(FowField.EYE_HEIGHT_M * scale_y, 0.6, 4.0),
				}
			)
		)
	return observers


## Computes a token's effective vision radius in meters (default radius or per-token override,
## extended by darkvision when larger).
func effective_vision_radius(token: BoardToken) -> float:
	var base := token.vision_radius_m if token.vision_radius_m >= 0.0 else default_vision_radius_m
	return maxf(base, token.darkvision_radius_m)


func _select_allied_tokens(tokens: Array[BoardToken]) -> Array[BoardToken]:
	var allied: Array[BoardToken] = []
	var is_client_view := not NetworkManager.has_gm_access()
	for token in tokens:
		if not token.is_alive:
			continue
		if is_client_view and not token.is_visible_to_players:
			continue
		# Shared party vision union on both host and clients: any player-controlled token or token
		# granted CONTROL to any player peer contributes to the party's live sight & explored fog.
		var is_allied := token.is_player_controlled
		if not is_allied:
			is_allied = (not (
				GameState
				. get_peers_with_permission(token.network_id, TokenPermissions.Permission.CONTROL)
				. is_empty()
			))
		if is_allied:
			allied.append(token)
	if allied.is_empty() and not is_client_view:
		for token in tokens:
			if token.is_alive and token.is_visible_to_players:
				allied.append(token)
	return allied


func _apply_token_visibility() -> void:
	if not enabled or fow == null:
		_restore_all_token_visibility()
		return
	var player_view := is_player_perspective()
	var changed_roster := false
	for token in _board_tokens():
		var was_hidden := token.is_hidden_by_fow()
		if _allied_ids.has(token.get_instance_id()):
			token.set_fow_visibility(true, false)
		else:
			var pos := _token_world_pos(token)
			var fi := _floor_for_pos(pos)
			var vis_2d := fow.is_visible_2d(fi, Vector2(pos.x, pos.z))
			var seen := vis_2d and _is_pos_visible_3d(pos + Vector3(0.0, TOKEN_CHEST_HEIGHT_M, 0.0))
			if player_view:
				token.set_fow_visibility(seen, false)
			else:
				token.set_fow_visibility(true, not seen)
		if token.is_hidden_by_fow() != was_hidden:
			changed_roster = true
	if changed_roster:
		_refresh_play_plates()


func _is_pos_visible_3d(target_pos: Vector3) -> bool:
	if _occluders.wall_quads_3d.is_empty() and _occluders.slabs_3d.is_empty():
		return true
	return fow.is_target_visible_3d(target_pos)


func _restore_all_token_visibility() -> void:
	var changed := false
	for token in _board_tokens():
		if token.is_hidden_by_fow():
			changed = true
		token.set_fow_visibility(true, false)
	if changed:
		_refresh_play_plates()


func _refresh_play_plates() -> void:
	if _game_map == null or not is_instance_valid(_game_map):
		return
	var gmenu := _game_map.get(&"gameplay_menu") as Node
	if gmenu == null:
		return
	var menu := gmenu.get_node_or_null("GameplayMenu")
	if menu != null and menu.has_method(&"_refresh_plates"):
		menu.call(&"_refresh_plates")


# =============================================================================
# OVERLAY SHADER & BRUSH CURSOR
# =============================================================================


func _ensure_overlay_mesh() -> void:
	if is_instance_valid(_overlay_mesh):
		return
	if _camera == null or not is_instance_valid(_camera):
		return
	var shader := load(OVERLAY_SHADER_PATH) as Shader
	if shader == null:
		return
	_overlay_mat = ShaderMaterial.new()
	_overlay_mat.shader = shader
	_overlay_mat.render_priority = OVERLAY_RENDER_PRIORITY
	var quad := QuadMesh.new()
	quad.size = Vector2(2.0, 2.0)
	quad.flip_faces = true
	_overlay_mesh = MeshInstance3D.new()
	_overlay_mesh.name = "FowOverlay"
	_overlay_mesh.mesh = quad
	_overlay_mesh.extra_cull_margin = 16384.0
	_overlay_mesh.material_override = _overlay_mat
	_overlay_mesh.visible = false
	_camera.add_child(_overlay_mesh)


func _set_overlay_visible(shown: bool) -> void:
	if is_instance_valid(_overlay_mesh):
		_overlay_mesh.visible = shown
	for bv in _building_views:
		if is_instance_valid(bv):
			bv.set_fow_enabled(shown)


func _has_yard_building() -> bool:
	for bv in _building_views:
		if is_instance_valid(bv) and bv.has_yard():
			return true
	return false


func _rebuild_building_skip_mask() -> void:
	_building_skip_mask_tex = null
	if fow == null or _building_views.is_empty() or _has_yard_building():
		return
	var res := fow.resolution
	var texel_m := maxf(fow.bounds.size.x, fow.bounds.size.y) / float(maxi(res, 1))
	if texel_m <= 0.0:
		return
	var grid_sz := Vector2i(res, res)
	var step_x := fow.bounds.size.x / float(res)
	var step_z := fow.bounds.size.y / float(res)
	var bytes := PackedByteArray()
	bytes.resize(res * res)
	bytes.fill(0)
	for bv in _building_views:
		if not is_instance_valid(bv) or bv.plan == null or bv.plan.footprint.size() < 3:
			continue
		var r := bv.plan.bounds_2d()
		var x0 := clampi(floori((r.position.x - fow.bounds.position.x) / step_x) - 1, 0, res)
		var z0 := clampi(floori((r.position.y - fow.bounds.position.y) / step_z) - 1, 0, res)
		var x1 := clampi(ceili((r.end.x - fow.bounds.position.x) / step_x) + 1, 0, res)
		var z1 := clampi(ceili((r.end.y - fow.bounds.position.y) / step_z) + 1, 0, res)
		for j in range(z0, z1):
			var pz := fow.bounds.position.y + (float(j) + 0.5) * step_z
			for i in range(x0, x1):
				var px := fow.bounds.position.x + (float(i) + 0.5) * step_x
				if bv.plan.is_inside_footprint(Vector2(px, pz)):
					bytes[j * res + i] = 255
	var img := Image.create_from_data(grid_sz.x, grid_sz.y, false, Image.FORMAT_L8, bytes)
	_building_skip_mask_tex = ImageTexture.create_from_image(img)


func _sync_overlay_uniforms() -> void:
	if fow == null:
		return
	# Only a standalone BuildingView carrying its own SummerYard replaces FowOverlay whole-map;
	# outdoor-mounted enterable buildings render their own per-floor FoW while FowOverlay shades
	# the surrounding outdoor terrain and discards inside building footprints via fow_skip_mask.
	var use_building_shader := _has_yard_building()
	_set_overlay_visible(enabled and not use_building_shader)
	for bv in _building_views:
		if is_instance_valid(bv):
			bv.set_fow_enabled(enabled)
			bv.sync_shader_bindings(fow)
	if not enabled or use_building_shader:
		return
	_ensure_overlay_mesh()
	if _overlay_mat == null:
		return
	if not _building_views.is_empty() and _building_skip_mask_tex == null:
		_rebuild_building_skip_mask()
	_overlay_mat.set_shader_parameter("fow_vis", fow.get_visible_texture(0))
	_overlay_mat.set_shader_parameter("fow_exp", fow.get_explored_texture(0))
	_overlay_mat.set_shader_parameter("fow_rect", fow.shader_rect())
	_overlay_mat.set_shader_parameter("gm_mode", 0.0 if is_player_perspective() else 1.0)
	var skip_on := not _building_views.is_empty() and _building_skip_mask_tex != null
	_overlay_mat.set_shader_parameter("fow_skip_mask", _building_skip_mask_tex if skip_on else null)
	_overlay_mat.set_shader_parameter("fow_skip_on", 1.0 if skip_on else 0.0)
	_overlay_mesh.visible = true


func _setup_brush_overlay() -> void:
	if _game_map == null or is_instance_valid(_brush_canvas):
		return
	var created: Dictionary = MapOverlayUtils.create_overlay(
		_game_map, Constants.LAYER_MEASURE_OVERLAY, _on_brush_draw
	)
	_brush_canvas = created["canvas_layer"]
	_brush_draw = created["draw_control"]


func _on_brush_draw() -> void:
	if brush_mode == BrushMode.NONE or _brush_cursor_world == Vector3.INF:
		return
	if _camera == null or not is_instance_valid(_camera):
		return
	var ring_col := ThemeColors.MINT if brush_mode == BrushMode.REVEAL else ThemeColors.REFUSAL_RED
	var pts := PackedVector2Array()
	for i in BRUSH_RING_SEGMENTS + 1:
		var ang := (float(i) / float(BRUSH_RING_SEGMENTS)) * TAU
		var wp := (
			_brush_cursor_world
			+ Vector3(cos(ang) * brush_radius_m, 0.05, sin(ang) * brush_radius_m)
		)
		var sp: Variant = CameraRig.screen_of(_camera, wp)
		if sp != null:
			pts.append(sp as Vector2)
	if pts.size() >= 2:
		_brush_draw.draw_polyline(pts, ThemeColors.INK, 4.5, true)
		_brush_draw.draw_polyline(pts, ring_col, 2.2, true)
	var center_sp: Variant = CameraRig.screen_of(_camera, _brush_cursor_world)
	if center_sp != null:
		var label_prefix := "Reveal Fog" if brush_mode == BrushMode.REVEAL else "Hide Fog"
		var text := "%s · %s" % [label_prefix, _format_distance(brush_radius_m)]
		var chip_sz := MapOverlayUtils.chip_size(_brush_draw, text)
		var at := (center_sp as Vector2) + Vector2(-chip_sz.x * 0.5, -chip_sz.y - 16.0)
		MapOverlayUtils.draw_chip(_brush_draw, at, text)


func _free_overlays() -> void:
	if is_instance_valid(_overlay_mesh):
		_overlay_mesh.queue_free()
	_overlay_mesh = null
	_overlay_mat = null
	if is_instance_valid(_brush_canvas):
		_brush_canvas.queue_free()
	_brush_canvas = null
	_brush_draw = null


# =============================================================================
# INTERNALS & SIGNAL WIRING
# =============================================================================


func _connect_autoload_signals() -> void:
	for pair: Array in [
		[GameState.token_added, _on_game_state_tokens_changed],
		[GameState.token_removed, _on_game_state_tokens_changed],
		[GameState.permissions_changed, _on_game_state_tokens_changed],
		[GameState.state_reset, _on_game_state_tokens_changed],
		[GameState.state_batch_complete, _on_game_state_tokens_changed],
		[NetworkManager.late_joiner_connected, _on_late_joiner_connected],
		[NetworkManager.connection_state_changed, _on_connection_changed],
	]:
		var sig := pair[0] as Signal
		var cb := pair[1] as Callable
		if not sig.is_connected(cb):
			sig.connect(cb)


func _disconnect_autoload_signals() -> void:
	for pair: Array in [
		[GameState.token_added, _on_game_state_tokens_changed],
		[GameState.token_removed, _on_game_state_tokens_changed],
		[GameState.permissions_changed, _on_game_state_tokens_changed],
		[GameState.state_reset, _on_game_state_tokens_changed],
		[GameState.state_batch_complete, _on_game_state_tokens_changed],
		[NetworkManager.late_joiner_connected, _on_late_joiner_connected],
		[NetworkManager.connection_state_changed, _on_connection_changed],
	]:
		var sig := pair[0] as Signal
		var cb := pair[1] as Callable
		if sig.is_connected(cb):
			sig.disconnect(cb)


func _on_game_state_tokens_changed(
	_a: Variant = null, _b: Variant = null, _c: Variant = null
) -> void:
	_sync_existing_tokens()
	if enabled:
		mark_dirty()


## Fires after LateJoinerSync has received the client's `table_loaded` report (post clear_level()
## and on_map_loaded()), so the full FoW snapshot lands cleanly on the loaded map.
func _on_late_joiner_connected(_peer_id: int) -> void:
	if enabled and NetworkManager.is_networked() and NetworkManager.is_host():
		_broadcast_full_sync()


func _on_connection_changed(_old_s: int, _new_s: int) -> void:
	if enabled:
		_sync_overlay_uniforms()
		_apply_token_visibility()


## Connects dirty-flagging listeners to `token` (idempotent).
func track_token(token: BoardToken) -> void:
	if not is_instance_valid(token):
		return
	var id := token.get_instance_id()
	if _tracked_tokens.has(id):
		return
	_tracked_tokens[id] = token
	for sig: Signal in [
		token.transform_changed,
		token.transform_updated,
		token.vision_changed,
		token.token_visibility_changed,
		token.died,
		token.revived,
	]:
		if not sig.is_connected(_on_token_changed):
			sig.connect(_on_token_changed)


func _sync_existing_tokens() -> void:
	var live_ids := {}
	for token in _board_tokens():
		live_ids[token.get_instance_id()] = true
		track_token(token)
	for id: int in _tracked_tokens.keys():
		if not live_ids.has(id):
			_disconnect_token_by_id(id)


func _disconnect_all_tokens() -> void:
	for id: int in _tracked_tokens.keys():
		_disconnect_token_by_id(id)
	_tracked_tokens.clear()


func _disconnect_token_by_id(id: int) -> void:
	var raw: Variant = _tracked_tokens.get(id)
	_tracked_tokens.erase(id)
	if not is_instance_valid(raw):
		return
	var token := raw as BoardToken
	if token == null:
		return
	for sig: Signal in [
		token.transform_changed,
		token.transform_updated,
		token.vision_changed,
		token.token_visibility_changed,
		token.died,
		token.revived,
	]:
		if sig.is_connected(_on_token_changed):
			sig.disconnect(_on_token_changed)


func _on_token_changed(_a: Variant = null) -> void:
	if enabled:
		mark_dirty()


func _discover_map_views() -> void:
	_building_views.clear()
	_room_view = null
	if is_instance_valid(_map_instance):
		_walk_map_views(_map_instance)


func _walk_map_views(node: Node) -> void:
	if node is BuildingView:
		_building_views.append(node as BuildingView)
	elif node is RoomView:
		_room_view = node as RoomView
	for child in node.get_children():
		_walk_map_views(child)


func _configure_fow_field() -> void:
	_building_skip_mask_tex = null
	if _building_views.size() == 1 and is_instance_valid(_building_views[0]):
		var bv := _building_views[0]
		if bv.fow != null and is_instance_valid(bv.fow):
			fow = bv.fow
			return
		if enabled:
			var prev := fow
			var ensured := bv.ensure_fow()
			if ensured != null:
				if prev != null and prev != ensured:
					ensured.deserialize_explored(prev.serialize_explored())
				fow = ensured
				return
	var max_floors := 1
	for bv in _building_views:
		if is_instance_valid(bv) and bv.plan != null:
			max_floors = maxi(max_floors, bv.plan.floor_count())
	fow = _own_fow
	if fow != null:
		var same_field := (
			fow.bounds.is_equal_approx(_map_bounds)
			and fow.floor_count == max_floors
			and fow.resolution == FowField.DEFAULT_RESOLUTION
			and not fow.get_explored_bitset(0).is_empty()
		)
		if not same_field:
			fow.setup_dynamic(_map_bounds, max_floors, FowField.DEFAULT_RESOLUTION)


func _compute_map_bounds() -> Rect2:
	if _map_doc != null:
		var ext := _map_doc.extent_m()
		if ext.x > 1.0 and ext.y > 1.0:
			return Rect2(-ext * 0.5, ext).grow(1.0)
	if not _building_views.is_empty() and is_instance_valid(_building_views[0]):
		return _building_views[0].world_bounds
	if is_instance_valid(_map_instance):
		var aabb := _mesh_aabb(_map_instance)
		if aabb.size.x > 1.0 and aabb.size.z > 1.0:
			return Rect2(aabb.position.x, aabb.position.z, aabb.size.x, aabb.size.z).grow(2.0)
	return Rect2(-32.0, -32.0, 64.0, 64.0)


func _mesh_aabb(root: Node) -> AABB:
	var box := AABB()
	var has_any := false
	for node in root.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi.get_meta(Constants.BOUNDS_EXEMPT_META, false) or mi.mesh == null:
			continue
		var wb := mi.global_transform * mi.get_aabb()
		box = wb if not has_any else box.merge(wb)
		has_any = true
	return box


func _board_tokens() -> Array[BoardToken]:
	var out: Array[BoardToken] = []
	if not is_inside_tree():
		return out
	for node in get_tree().get_nodes_in_group(BoardToken.GROUP_NAME):
		var token := node as BoardToken
		if token != null and is_instance_valid(token) and not token.is_queued_for_deletion():
			out.append(token)
	return out


func _token_world_pos(token: BoardToken) -> Vector3:
	if token.rigid_body != null and is_instance_valid(token.rigid_body):
		return token.rigid_body.global_position
	return token.global_position


func _floor_for_pos(pos: Vector3) -> int:
	var xz := Vector2(pos.x, pos.z)
	for bv in _building_views:
		if is_instance_valid(bv) and bv.plan != null and bv.plan.is_inside_footprint(xz):
			return bv.plan.floor_index_for_y(pos.y)
	return 0


func _raycast_ground() -> Vector3:
	if _camera == null or _world_viewport == null:
		return Vector3.INF
	var world := _world_viewport.find_world_3d()
	if world == null or world.direct_space_state == null:
		return Vector3.INF
	var mouse := _world_viewport.get_mouse_position()
	var from := _camera.project_ray_origin(mouse)
	var dir := _camera.project_ray_normal(mouse)
	var reach := maxf(RAYCAST_LENGTH, _camera.far)
	var query := PhysicsRayQueryParameters3D.create(from, from + dir * reach)
	query.collision_mask = WaterSurface.WALKABLE_MASK
	var hit := world.direct_space_state.intersect_ray(query)
	if not hit.is_empty():
		return hit["position"] as Vector3
	if absf(dir.y) > 0.001:
		var t := -from.y / dir.y
		if t > 0.0:
			return from + dir * t
	return Vector3.INF


func _format_distance(meters: float) -> String:
	var cell := (
		_level_data.grid_cell_size if _level_data != null else LevelData.DEFAULT_GRID_CELL_SIZE
	)
	var unit := _level_data.display_unit if _level_data != null else LevelData.DEFAULT_DISPLAY_UNIT
	var per_cell := (
		_level_data.display_unit_per_cell
		if _level_data != null
		else LevelData.DEFAULT_DISPLAY_UNIT_PER_CELL
	)
	return ScaleUtils.format_distance(meters, cell, per_cell, unit)


func _broadcast_full_sync() -> void:
	var bytes := encode_sync_full()
	if not bytes.is_empty():
		_broadcast_sync_bytes(bytes)


func _broadcast_delta_sync(floor_idx: int, prev_bits: PackedByteArray, reveal: bool) -> void:
	var bytes := encode_sync_delta(floor_idx, prev_bits, reveal)
	if not bytes.is_empty():
		_broadcast_sync_bytes(bytes)


func _broadcast_sync_bytes(bytes: PackedByteArray) -> void:
	NetworkManager.game_sync.broadcast_visual_settings({"fow_sync": bytes})
