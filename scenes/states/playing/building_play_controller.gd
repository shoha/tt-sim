class_name BuildingPlayController
extends Node

## Play-mode controller for enterable multi-story buildings (`BuildingView` + `cutaway_floor`)
## and clickable synced swinging doors.
##
## Responsibilities:
##   1. Floor Switcher HUD Pill (auto-shown only when the loaded map contains enterable buildings,
##      strictly <= 480 px, ThemeColors-only, 0 ShadowGutter violations) + `PageUp`/`PageDown`
##      (and `[`/`]` when idle) guarded against BOTH viewport and root-Window `LineEdit`/`TextEdit`
##      focus. Drives `BuildingView.cutaway_floor`, multi-deck `GridOverlay` stack, and orthogonal
##      upper-floor `BoardToken` cutaway hiding — NEVER triggering `FowField.recompute()`.
##   2. Clickable Swinging Doors (hover affordance chip + click or `E` near a controlled token):
##      smoothly animates door leaf, live-recomputes `FloorLightPools` + `FowField` in < 1 ms,
##      and syncs over P2P via additive `visual_settings["building_doors"]` + self-contained
##      `_rpc_client_door_toggle` + `late_joiner_connected` catch-up + GM-only door lock control.

signal cutaway_floor_changed(floor_idx: int)
signal door_toggled(building_id: int, portal_id: String, is_open: bool, locked: bool)
signal door_refused(building_id: int, portal_id: String, reason: String)

const HUD_EDGE := 16.0
const PILL_MAX_WIDTH := 280.0
const DOOR_INTERACT_REACH_M := 3.2
const DOOR_PICK_HALF_THICK_M := 0.34
const CLIENT_DOOR_MIN_INTERVAL_S := 0.15

## Active Play floor cutaway (`0` = 1F, `1` = 2F, ..., `max_floor_count()` = Roof/Exterior).
var cutaway_floor: int = 2
var hud_layer: CanvasLayer = null
var floor_pill: PanelContainer = null
var floor_tabs: SegmentedTabs = null
## Currently hovered door descriptor (`{"building_id", "portal_id", "label", "world_pos", ...}`),
## or `{}` when pointer is not over a door.
var hovered_door: Dictionary = {}
## Optional direct VisibilityController binding (auto-resolved from `_game_map` when unset).
var visibility_controller: VisibilityController = null
## Optional test/host seam (`func(screen_pos: Vector2) -> bool`): overrides visible-token hit test.
var token_under_pointer: Callable = Callable()

var _game_map: GameMap = null
var _camera: Camera3D = null
var _world_viewport: SubViewport = null
var _level_data: LevelData = null
var _map_instance: Node3D = null
var _map_doc: MapDocument = null
var _building_manager: BuildingManager = null
var _building_views: Array[BuildingView] = []

var _overlay_canvas: CanvasLayer = null
var _overlay_draw: Control = null
var _hover_pointer := Vector2.INF
var _hover_dirty := false
var _last_cam_basis := Basis()
var _tracked_tokens: Dictionary = {}  # instance_id -> BoardToken
var _token_floor_cache: Dictionary = {}  # instance_id -> last observed floor index
var _client_door_times: Dictionary = {}  # peer_id -> last toggle time (s)


func _ready() -> void:
	set_process(false)


func _exit_tree() -> void:
	_disconnect_autoload_signals()
	_disconnect_all_tokens()
	_free_ui()


## Wires this controller to `game_map`, creates the auto-shown Floor Switcher HUD pill and door
## hover overlay, and connects autoload listeners.
func setup(game_map: GameMap, cam: Camera3D = null, viewport: SubViewport = null) -> void:
	_game_map = game_map
	_camera = (cam if cam != null else (game_map.camera_node if game_map != null else null))
	_world_viewport = (
		viewport if viewport != null else (game_map.world_viewport if game_map != null else null)
	)
	_build_hud_pill()
	_build_hover_overlay()
	_connect_autoload_signals()


## Discovers mounted enterable buildings on the loaded map, configures the Floor Switcher pill,
## and syncs initial grid decks and token cutaway state.
func on_map_loaded(
	level_data: LevelData, map_instance: Node3D, map_doc: MapDocument = null
) -> void:
	_level_data = level_data
	_map_instance = map_instance
	_map_doc = map_doc
	_discover_buildings()
	_sync_tracked_tokens()
	hovered_door = {}
	_hover_dirty = false
	if has_buildings():
		var max_f := max_floor_count()
		if _building_manager != null:
			cutaway_floor = clampi(_building_manager.cutaway_floor, 0, max_f)
		else:
			cutaway_floor = clampi(_building_views[0].view_floor, 0, max_f)
		_rebuild_floor_tabs(max_f)
		if is_instance_valid(floor_pill):
			floor_pill.visible = true
			_layout_pill()
		_sync_grid_decks()
		_apply_token_cutaway()
		if _camera != null and is_instance_valid(_camera):
			_last_cam_basis = _camera.global_basis
			_apply_camera_cutaway(_camera)
		set_process(true)
	else:
		if is_instance_valid(floor_pill):
			floor_pill.visible = false
		_restore_all_token_cutaway()
		set_process(false)
	if is_instance_valid(_overlay_draw):
		_overlay_draw.queue_redraw()


## Tears down map-bound state cleanly when a level unloads (zero leaked tokens or orphans).
func on_map_clearing() -> void:
	_restore_all_token_cutaway()
	_disconnect_all_tokens()
	_level_data = null
	_map_instance = null
	_map_doc = null
	_building_manager = null
	_building_views.clear()
	hovered_door = {}
	_hover_pointer = Vector2.INF
	_hover_dirty = false
	_client_door_times.clear()
	if is_instance_valid(floor_pill):
		floor_pill.visible = false
	if is_instance_valid(_overlay_draw):
		_overlay_draw.queue_redraw()
	set_process(false)


## True when the currently loaded map holds at least one enterable `BuildingView`.
func has_buildings() -> bool:
	return not _building_views.is_empty()


## Highest floor count across mounted buildings (0 when none).
func max_floor_count() -> int:
	var highest := 0
	for bv in _building_views:
		if is_instance_valid(bv) and bv.plan != null:
			highest = maxi(highest, bv.plan.floor_count())
	return highest


# =============================================================================
# FLOOR SWITCHER (`cutaway_floor`)
# =============================================================================


## Switches visual cutaway floor (`0` = 1F, `1` = 2F, ..., `max_floor_count()` = Roof) across
## all enterable buildings, updates multi-deck `GridOverlay`, and hides upper-floor tokens.
## Strictly visual: NEVER triggers `FowField.recompute()` or reveals fog.
func set_cutaway_floor(floor_idx: int) -> void:
	if not has_buildings():
		return
	var max_f := max_floor_count()
	var clamped := clampi(floor_idx, 0, max_f)
	cutaway_floor = clamped
	if is_instance_valid(_building_manager):
		_building_manager.set_cutaway_floor(clamped)
	else:
		for bv in _building_views:
			if is_instance_valid(bv) and bv.plan != null:
				bv.cutaway_floor = mini(clamped, bv.plan.floor_count())
	_select_floor_tab(clamped, max_f)
	_sync_grid_decks()
	_apply_token_cutaway()
	hovered_door = {}
	if is_instance_valid(_overlay_draw):
		_overlay_draw.queue_redraw()
	cutaway_floor_changed.emit(cutaway_floor)


## Steps the cutaway floor up (`+1`) or down (`-1`), clamped to `[0, max_floor_count()]`.
func step_floor(delta: int) -> void:
	if has_buildings():
		set_cutaway_floor(cutaway_floor + delta)


# =============================================================================
# INPUT HANDLING & TEXT-INPUT FOCUS GUARD
# =============================================================================


## Handles Play floor-switcher hotkeys (`PageUp`/`PageDown`, `[`/`]`, `E`) and clickable doors.
## Returns true when the event was consumed.
func handle_input(event: InputEvent) -> bool:
	if not has_buildings() or AnimatedCanvasLayerPanel.any_open():
		return false
	if event is InputEventKey and event.pressed and not event.echo:
		if _is_text_input_focused():
			return false
		var key := event as InputEventKey
		if key.ctrl_pressed or key.alt_pressed or key.meta_pressed:
			return false
		if key.keycode == KEY_PAGEUP or key.keycode == KEY_BRACKETRIGHT:
			step_floor(1)
			return true
		if key.keycode == KEY_PAGEDOWN or key.keycode == KEY_BRACKETLEFT:
			step_floor(-1)
			return true
		if key.keycode == KEY_E:
			return interact_nearest_door()
		return false
	if event is InputEventMouseMotion:
		_hover_pointer = (event as InputEventMouseMotion).position
		_hover_dirty = true
		return false
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index != MOUSE_BUTTON_LEFT or not mb.pressed:
			return false
		if _is_pointer_blocked(mb.position):
			return false
		var hit := pick_door_at_screen(mb.position)
		if hit.is_empty():
			return false
		var bid := int(hit["building_id"])
		var pid := String(hit["portal_id"])
		if mb.shift_pressed and NetworkManager.has_gm_access():
			set_door_locked(bid, pid, not bool(hit["locked"]), true)
		else:
			request_toggle_door(bid, pid, true)
		return true
	return false


## True when any `LineEdit` or `TextEdit` holds keyboard focus — checks BOTH the local viewport
## AND the root `Window` (`get_tree().root`) so dialogs/overlays never leak hotkeys.
func _is_text_input_focused() -> bool:
	var vp := get_viewport()
	if vp != null:
		var f := vp.gui_get_focus_owner()
		if f is LineEdit or f is TextEdit:
			return true
	var root_win := get_tree().root if is_inside_tree() else null
	if root_win != null and root_win != vp:
		var rf := root_win.gui_get_focus_owner()
		if rf is LineEdit or rf is TextEdit:
			return true
	return false


func _is_pointer_blocked(screen_pos := Vector2.INF) -> bool:
	if _game_map != null:
		if _game_map.is_mouse_over_gui():
			return true
		if _game_map.drag_and_drop_node != null and _game_map.drag_and_drop_node.is_dragging():
			return true
		if screen_pos != Vector2.INF and _game_map._is_mouse_over_visible_token(screen_pos):
			return true
	if screen_pos != Vector2.INF and token_under_pointer.is_valid():
		if bool(token_under_pointer.call(screen_pos)):
			return true
	return false


func _process(_delta: float) -> void:
	if not has_buildings():
		set_process(false)
		return
	if _camera != null and is_instance_valid(_camera):
		var cb := _camera.global_basis
		if cb != _last_cam_basis:
			_last_cam_basis = cb
			_apply_camera_cutaway(_camera)
	if cutaway_floor < max_floor_count():
		_poll_remote_token_floors()
	if _hover_dirty:
		_hover_dirty = false
		var next_hover := (
			{} if _is_pointer_blocked(_hover_pointer) else pick_door_at_screen(_hover_pointer)
		)
		if (
			int(next_hover.get("building_id", -1)) != int(hovered_door.get("building_id", -1))
			or String(next_hover.get("portal_id", "")) != String(hovered_door.get("portal_id", ""))
		):
			hovered_door = next_hover
			if is_instance_valid(_overlay_draw):
				_overlay_draw.queue_redraw()


# =============================================================================
# CLICKABLE SWINGING DOORS (PICKING, INTERACTION, GM LOCK & P2P SYNC)
# =============================================================================


## Analytical ray-to-door hit test at screen coordinate `screen_pos`.
## Returns a door descriptor Dictionary, or `{}`.
func pick_door_at_screen(screen_pos: Vector2) -> Dictionary:
	if _camera == null or not is_instance_valid(_camera) or screen_pos == Vector2.INF:
		return {}
	var vp_pos := screen_pos
	if _game_map != null and is_instance_valid(_game_map.viewport_container):
		var crect := _game_map.viewport_container.get_global_rect()
		if crect.size.x > 1.0 and crect.size.y > 1.0 and _world_viewport != null:
			var rel := (screen_pos - crect.position) / crect.size
			vp_pos = rel * Vector2(_world_viewport.size)
	var ray_origin := _camera.project_ray_origin(vp_pos)
	var ray_dir := _camera.project_ray_normal(vp_pos)
	return pick_door_from_ray(ray_origin, ray_dir)


## Pure analytical 3D ray intersection against all currently visible door portals across mounted
## `BuildingView`s (tests both doorway frame and open swinging leaf).
func pick_door_from_ray(ray_origin: Vector3, ray_dir: Vector3) -> Dictionary:
	if ray_dir.length_squared() < 1e-8:
		return {}
	var map_xform := _map_xform()
	var inv := map_xform.affine_inverse()
	var local_origin := inv * ray_origin
	var dir := (inv.basis * ray_dir).normalized()
	var best_t := INF
	var best: Dictionary = {}
	var vc := _active_visibility_controller()
	var enforce_fow := vc != null and vc.enabled and vc.is_player_perspective()
	for bv in _building_views:
		if not is_instance_valid(bv) or bv.plan == null:
			continue
		for p: Dictionary in bv.plan.door_portals():
			var fi := int(p.get("floor", 0))
			if fi > bv.view_floor:
				continue
			if not bv.roof_hidden and not bool(p.get("exterior", false)):
				continue
			if enforce_fow and not _is_door_known_in_fow(p, vc):
				continue
			var f := bv.plan.get_floor(fi)
			if f.is_empty():
				continue
			var fy := float(f["floor_y"])
			var head := float(p.get("head_y", 2.2))
			var pa: Vector2 = p["a"]
			var pb: Vector2 = p["b"]
			var t_hit := _ray_hit_door_segment(local_origin, dir, pa, pb, fy, fy + head)
			if bool(p.get("open", false)):
				var swung := _swung_door_end(pa, pb)
				var t_leaf := _ray_hit_door_segment(local_origin, dir, pa, swung, fy, fy + head)
				if t_leaf < t_hit:
					t_hit = t_leaf
			if t_hit < best_t:
				best_t = t_hit
				var mid := (pa + pb) * 0.5
				best = {
					"building_id": bv.building_id,
					"portal_id": String(p["id"]),
					"label": String(p.get("label", p["id"])),
					"world_pos": map_xform * Vector3(mid.x, fy + head * 0.55, mid.y),
					"floor": fi,
					"open": bool(p.get("open", false)),
					"locked": bool(p.get("locked", false)),
					"view": bv,
				}
	return best


## Finds the closest door portal within `max_dist_m` of `world_pos`
## on a matching or currently visible floor.
func find_nearest_door(world_pos: Vector3, max_dist_m := DOOR_INTERACT_REACH_M) -> Dictionary:
	var best_d2 := max_dist_m * max_dist_m
	var best: Dictionary = {}
	var map_xform := _map_xform()
	var local_pos := map_xform.affine_inverse() * world_pos
	var pos_xz := Vector2(local_pos.x, local_pos.z)
	var vc := _active_visibility_controller()
	var enforce_fow := vc != null and vc.enabled and vc.is_player_perspective()
	for bv in _building_views:
		if not is_instance_valid(bv) or bv.plan == null:
			continue
		for p: Dictionary in bv.plan.door_portals():
			var fi := int(p.get("floor", 0))
			if fi > bv.view_floor:
				continue
			if not bv.roof_hidden and not bool(p.get("exterior", false)):
				continue
			if enforce_fow and not _is_door_known_in_fow(p, vc):
				continue
			var f := bv.plan.get_floor(fi)
			if f.is_empty():
				continue
			var fy := float(f["floor_y"])
			if absf(local_pos.y - fy) > 2.2:
				continue
			var mid := (Vector2(p["a"]) + Vector2(p["b"])) * 0.5
			var d2 := pos_xz.distance_squared_to(mid)
			if d2 <= best_d2:
				best_d2 = d2
				best = {
					"building_id": bv.building_id,
					"portal_id": String(p["id"]),
					"label": String(p.get("label", p["id"])),
					"world_pos":
					map_xform * Vector3(mid.x, fy + float(p.get("head_y", 2.2)) * 0.55, mid.y),
					"floor": fi,
					"open": bool(p.get("open", false)),
					"locked": bool(p.get("locked", false)),
					"view": bv,
				}
	return best


## Toggles the hovered door (if any) or the nearest door to a locally controlled token (`E` key).
func interact_nearest_door() -> bool:
	var target := hovered_door
	if target.is_empty():
		var tok := _pick_controlled_token()
		if tok != null:
			target = find_nearest_door(_token_world_pos(tok))
	if target.is_empty():
		return false
	request_toggle_door(int(target["building_id"]), String(target["portal_id"]), true)
	return true


## Requests toggling door `portal_id` on `building_id`. Enforces GM lock locally AND on Host,
## sends client RPC when joined, or applies immediately + broadcasts when solo/Host.
func request_toggle_door(building_id: int, portal_id: String, animate: bool = true) -> Dictionary:
	var bv := _find_view(building_id)
	if bv == null or bv.plan == null:
		return {}
	var p := bv.plan.get_portal(portal_id)
	if p.is_empty() or String(p.get("kind", "")) != BuildingPlan.PORTAL_DOOR:
		return {}
	var vc := _active_visibility_controller()
	if (
		vc != null
		and vc.enabled
		and vc.is_player_perspective()
		and not _is_door_known_in_fow(p, vc)
	):
		door_refused.emit(building_id, portal_id, "unexplored")
		return {"refused": true, "reason": "unexplored"}
	if bool(p.get("locked", false)) and not NetworkManager.has_gm_access():
		var label := String(p.get("label", portal_id))
		door_refused.emit(building_id, portal_id, "locked")
		UIManager.show_info("%s is locked by the GM." % label)
		return {"refused": true, "reason": "locked"}
	if NetworkManager.is_networked() and NetworkManager.is_client():
		if multiplayer.multiplayer_peer != null:
			_rpc_client_door_toggle.rpc_id(1, building_id, portal_id)
		return {"sent_to_host": true}
	var next_open := not bool(p.get("open", false))
	return apply_door_state(building_id, portal_id, next_open, -1, animate, true)


## GM-only: sets GM lock on door `portal_id` of `building_id` (refused for non-GM peers).
func set_door_locked(
	building_id: int, portal_id: String, locked: bool, broadcast: bool = true
) -> bool:
	if not NetworkManager.has_gm_access():
		door_refused.emit(building_id, portal_id, "gm_only")
		return false
	var bv := _find_view(building_id)
	if bv == null or bv.plan == null:
		return false
	var p := bv.plan.get_portal(portal_id)
	if p.is_empty() or String(p.get("kind", "")) != BuildingPlan.PORTAL_DOOR:
		return false
	apply_door_state(
		building_id, portal_id, bool(p.get("open", false)), 1 if locked else 0, false, broadcast
	)
	return true


## Applies authoritative door open/locked state, animating the door leaf and recomputing
## `FloorLightPools` + `FowField` in one < 1 ms pass.
func apply_door_state(
	building_id: int,
	portal_id: String,
	is_open: bool,
	locked_arg: int = -1,
	animate: bool = false,
	broadcast: bool = false
) -> Dictionary:
	var bv := _find_view(building_id)
	if bv == null or bv.plan == null or bv.plan.get_portal(portal_id).is_empty():
		return {}
	var vc := (
		visibility_controller
		if is_instance_valid(visibility_controller)
		else (_game_map.visibility_controller if _game_map != null else null)
	)
	var vc_active := vc != null and vc.enabled
	var t0 := Time.get_ticks_usec()
	var stats: Dictionary = {}
	if is_instance_valid(_building_manager) and _building_manager.view_of(building_id) == bv:
		stats = _building_manager.set_door_state(
			building_id, portal_id, is_open, locked_arg, animate, not vc_active
		)
	else:
		if locked_arg >= 0:
			bv.set_door_locked(portal_id, locked_arg > 0)
		stats = bv.set_door_open(portal_id, is_open, animate, not vc_active)
	if vc_active:
		var t_fow := Time.get_ticks_usec()
		vc.notify_building_door_changed()
		stats["los_fow_cpu_ms"] = (Time.get_ticks_usec() - t_fow) / 1000.0
	stats["total_cpu_ms"] = (Time.get_ticks_usec() - t0) / 1000.0
	var locked_now := bv.plan.is_door_locked(portal_id)
	if (
		int(hovered_door.get("building_id", -1)) == building_id
		and String(hovered_door.get("portal_id", "")) == portal_id
	):
		hovered_door["open"] = is_open
		hovered_door["locked"] = locked_now
		if is_instance_valid(_overlay_draw):
			_overlay_draw.queue_redraw()
	door_toggled.emit(building_id, portal_id, is_open, locked_now)
	if broadcast and NetworkManager.is_networked() and NetworkManager.is_host():
		broadcast_doors_sync()
	return stats


## Encodes all mounted building door open/locked states into a compact zstd packet.
func encode_doors_sync() -> PackedByteArray:
	var entries: Array[Dictionary] = []
	for bv in _building_views:
		if not is_instance_valid(bv) or bv.plan == null:
			continue
		for p: Dictionary in bv.plan.door_portals():
			(
				entries
				. append(
					{
						"b": bv.building_id,
						"p": String(p["id"]),
						"o": bool(p.get("open", false)),
						"l": bool(p.get("locked", false)),
					}
				)
			)
	return BuildingCatalog.encode_door_sync(entries)


## Host: broadcasts all building door states over additive `visual_settings["building_doors"]`.
func broadcast_doors_sync() -> void:
	if not NetworkManager.is_networked() or not NetworkManager.is_host() or not has_buildings():
		return
	var packet := encode_doors_sync()
	if not packet.is_empty():
		NetworkManager.game_sync.broadcast_visual_settings({"building_doors": packet})


## Applies additive `"building_doors"` sync packet received via `visual_settings_received`.
func apply_visual_settings_sync(settings: Dictionary) -> bool:
	if not settings.has("building_doors"):
		return false
	var raw: Variant = settings["building_doors"]
	if not raw is PackedByteArray:
		push_warning("BuildingPlayController: refused non-byte building_doors payload")
		return false
	var decoded := BuildingCatalog.decode_door_sync(raw as PackedByteArray)
	if not bool(decoded["ok"]):
		push_warning(
			"BuildingPlayController: refused door sync packet: %s" % String(decoded["problem"])
		)
		return false
	for item: Dictionary in decoded["doors"]:
		var bid := int(item["b"])
		var pid := String(item["p"])
		var bv := _find_view(bid)
		if bv == null or bv.plan == null or bv.plan.get_portal(pid).is_empty():
			continue
		var want_open := bool(item["o"])
		var want_locked := bool(item["l"])
		if bv.plan.is_door_open(pid) != want_open or bv.plan.is_door_locked(pid) != want_locked:
			apply_door_state(bid, pid, want_open, 1 if want_locked else 0, true, false)
	return true


## Host-side validation & execution of a client door toggle RPC. Refuses unknown peers, rate-limit
## bursts, invalid/OOB payloads, and GM-locked doors!
func handle_client_door_toggle(sender_id: int, building_id: Variant, portal_id: Variant) -> bool:
	if not NetworkManager.is_host():
		return false
	if not NetworkManager.get_players().has(sender_id):
		return false
	var now := Time.get_ticks_msec() / 1000.0
	var last := float(_client_door_times.get(sender_id, -10.0))
	if now - last < CLIENT_DOOR_MIN_INTERVAL_S:
		return false
	var bid_v: Variant = MapDocumentIO._integer(building_id, 0, BuildingCatalog.MAX_ID)
	if bid_v == null or not portal_id is String:
		return false
	var bid := int(bid_v)
	var pid := String(portal_id)
	if pid.is_empty() or pid.length() > BuildingCatalog.MAX_ID_LEN:
		return false
	var bv := _find_view(bid)
	if bv == null or bv.plan == null:
		return false
	var p := bv.plan.get_portal(pid)
	if p.is_empty() or String(p.get("kind", "")) != BuildingPlan.PORTAL_DOOR:
		return false
	var vc := _active_visibility_controller()
	if (
		vc != null
		and vc.enabled
		and not _is_peer_gm(sender_id)
		and not _is_door_known_in_fow(p, vc)
	):
		door_refused.emit(bid, pid, "unexplored")
		return false
	if bool(p.get("locked", false)):
		door_refused.emit(bid, pid, "locked")
		return false
	_client_door_times[sender_id] = now
	apply_door_state(bid, pid, not bool(p.get("open", false)), -1, true, true)
	return true


## Host-side guard: non-GM clients are NEVER permitted to lock or unlock doors.
func handle_client_door_lock(
	_sender_id: int, _building_id: Variant, _portal_id: Variant, _locked: Variant
) -> bool:
	return false


@rpc("any_peer", "reliable")
func _rpc_client_door_toggle(building_id: int, portal_id: String) -> void:
	handle_client_door_toggle(multiplayer.get_remote_sender_id(), building_id, portal_id)


# =============================================================================
# HUD PILL & HOVER AFFORDANCE OVERLAY
# =============================================================================


func _build_hud_pill() -> void:
	if is_instance_valid(hud_layer):
		return
	hud_layer = CanvasLayer.new()
	hud_layer.name = "BuildingFloorHudLayer"
	hud_layer.layer = Constants.LAYER_GAMEPLAY_MENU
	add_child(hud_layer)

	floor_pill = PanelContainer.new()
	floor_pill.name = "FloorSwitcherPill"
	floor_pill.theme = ThemeColors.glass_theme()
	floor_pill.theme_type_variation = &"PlayCard"
	floor_pill.visible = false
	floor_pill.add_to_group(InputHints.FLOORS)
	hud_layer.add_child(floor_pill)

	var margin := MarginContainer.new()
	margin.name = "FloorPillMargin"
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.theme_type_variation = &"DrawerMargin"
	floor_pill.add_child(margin)

	var row := HBoxContainer.new()
	row.name = "FloorPillRow"
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.theme_type_variation = &"BoxContainerSnug"
	margin.add_child(row)

	var lbl := Label.new()
	lbl.name = "FloorPillLabel"
	lbl.text = "Floor"
	lbl.theme_type_variation = &"Caption"
	row.add_child(lbl)

	floor_tabs = SegmentedTabs.new()
	floor_tabs.name = "FloorSwitcherTabs"
	floor_tabs.tab_selected.connect(_on_floor_tab_selected)
	row.add_child(floor_tabs)

	floor_pill.resized.connect(_layout_pill)
	var win := get_window()
	if win != null and not win.size_changed.is_connected(_layout_pill):
		win.size_changed.connect(_layout_pill)


func _rebuild_floor_tabs(max_floors: int) -> void:
	if not is_instance_valid(floor_tabs):
		return
	var parent := floor_tabs.get_parent()
	if parent == null:
		return
	parent.remove_child(floor_tabs)
	floor_tabs.free()
	floor_tabs = SegmentedTabs.new()
	floor_tabs.name = "FloorSwitcherTabs"
	for fi in range(max_floors):
		floor_tabs.add_tab(
			StringName("f%d" % fi),
			"%dF" % (fi + 1),
			"View floor %d interior (PageDown / PageUp)" % (fi + 1)
		)
	floor_tabs.add_tab(&"roof", "Roof", "Show full building roof & exterior (PageUp)")
	floor_tabs.tab_selected.connect(_on_floor_tab_selected)
	parent.add_child(floor_tabs)
	_select_floor_tab(cutaway_floor, max_floors)
	_layout_pill()


func _select_floor_tab(floor_idx: int, max_floors: int) -> void:
	if not is_instance_valid(floor_tabs):
		return
	if floor_idx >= max_floors:
		floor_tabs.select(&"roof")
	else:
		floor_tabs.select(StringName("f%d" % clampi(floor_idx, 0, maxi(0, max_floors - 1))))


func _on_floor_tab_selected(tab_id: StringName) -> void:
	var max_f := max_floor_count()
	if tab_id == &"roof":
		set_cutaway_floor(max_f)
	else:
		var s := String(tab_id)
		if s.begins_with("f"):
			set_cutaway_floor(int(s.substr(1)))


func _layout_pill() -> void:
	if not is_instance_valid(floor_pill):
		return
	var vp := get_viewport()
	if vp == null:
		return
	var canvas := vp.get_visible_rect().size
	var sz := floor_pill.get_combined_minimum_size()
	sz.x = minf(sz.x, PILL_MAX_WIDTH)
	floor_pill.size = sz
	floor_pill.position = Vector2(HUD_EDGE, maxf(HUD_EDGE, canvas.y - HUD_EDGE - sz.y))


func _build_hover_overlay() -> void:
	if _game_map == null or is_instance_valid(_overlay_canvas):
		return
	var created: Dictionary = MapOverlayUtils.create_overlay(
		_game_map, Constants.LAYER_MEASURE_OVERLAY, _on_door_overlay_draw
	)
	_overlay_canvas = created["canvas_layer"]
	_overlay_draw = created["draw_control"]


func _on_door_overlay_draw() -> void:
	if hovered_door.is_empty() or _camera == null or not is_instance_valid(_camera):
		return
	var wp: Vector3 = hovered_door["world_pos"]
	var sp: Variant = CameraRig.screen_of(_camera, wp)
	if sp == null:
		return
	var locked := bool(hovered_door.get("locked", false))
	var is_open := bool(hovered_door.get("open", false))
	var label := String(hovered_door.get("label", "Door"))
	var ring_col := ThemeColors.REFUSAL_RED if locked else ThemeColors.SUNFLOWER
	var pt := sp as Vector2
	_overlay_draw.draw_arc(pt, 12.0, 0.0, TAU, 24, ThemeColors.INK, 4.0, true)
	_overlay_draw.draw_arc(pt, 12.0, 0.0, TAU, 24, ring_col, 2.2, true)
	var hint := ""
	if locked and not NetworkManager.has_gm_access():
		hint = "%s · Locked" % label
	elif locked:
		hint = "%s · Locked (Shift+Click unlock)" % label
	elif NetworkManager.has_gm_access():
		hint = "%s · %s (E) · Shift+Click lock" % [label, "Close" if is_open else "Open"]
	else:
		hint = "%s · Click or E to %s" % [label, "close" if is_open else "open"]
	var chip_sz := MapOverlayUtils.chip_size(_overlay_draw, hint)
	MapOverlayUtils.draw_chip(
		_overlay_draw, pt + Vector2(-chip_sz.x * 0.5, -chip_sz.y - 16.0), hint
	)


func _free_ui() -> void:
	var win := get_window()
	if win != null and win.size_changed.is_connected(_layout_pill):
		win.size_changed.disconnect(_layout_pill)
	if is_instance_valid(hud_layer):
		hud_layer.queue_free()
	hud_layer = null
	floor_pill = null
	floor_tabs = null
	if is_instance_valid(_overlay_canvas):
		_overlay_canvas.queue_free()
	_overlay_canvas = null
	_overlay_draw = null


# =============================================================================
# INTERNALS: DISCOVERY, GRID DECKS, TOKEN CUTAWAY, MATH & SIGNALS
# =============================================================================


func _discover_buildings() -> void:
	_building_manager = null
	_building_views.clear()
	if not is_instance_valid(_map_instance):
		return
	_building_manager = BuildingManager.of_map(_map_instance)
	if _building_manager != null:
		_building_views = _building_manager.building_views()
		return
	_walk_views(_map_instance)


func _walk_views(node: Node) -> void:
	if node is BuildingView:
		_building_views.append(node as BuildingView)
	for child in node.get_children():
		_walk_views(child)


func _find_view(building_id: int) -> BuildingView:
	for bv in _building_views:
		if is_instance_valid(bv) and bv.building_id == building_id:
			return bv
	return null


func _map_xform() -> Transform3D:
	if is_instance_valid(_map_instance) and _map_instance.is_inside_tree():
		return _map_instance.global_transform
	return Transform3D.IDENTITY


func _apply_camera_cutaway(cam: Camera3D) -> void:
	if is_instance_valid(_building_manager):
		_building_manager.apply_camera(cam)
		return
	for bv in _building_views:
		if is_instance_valid(bv):
			bv.apply_camera(cam)


func _sync_grid_decks() -> void:
	if _game_map == null:
		return
	var grid := _game_map.get_grid_overlay()
	if grid == null:
		return
	var ground := _game_map.get_grid_ground()
	if is_instance_valid(_building_manager):
		_building_manager.sync_grid_decks(grid, ground)
		return
	if _building_views.size() == 1 and is_instance_valid(_building_views[0]):
		var bv := _building_views[0]
		bv.grid_overlay = grid
		if ground == null and bv.get_ground_field() != null:
			grid.set_ground(bv.get_ground_field())
		bv.set_view_floor(mini(cutaway_floor, bv.plan.floor_count()))


func _apply_token_cutaway() -> void:
	if not has_buildings():
		_restore_all_token_cutaway()
		return
	var max_f := max_floor_count()
	var roof_shown := cutaway_floor >= max_f
	var inv := _map_xform().affine_inverse()
	for token in _board_tokens():
		if roof_shown:
			token.set_cutaway_hidden(false)
			continue
		var pos := inv * _token_world_pos(token)
		var xz := Vector2(pos.x, pos.z)
		var hide := false
		for bv in _building_views:
			if is_instance_valid(bv) and bv.plan != null and bv.plan.is_inside_footprint(xz):
				var tok_fi := bv.plan.floor_index_for_y(pos.y)
				var active_fi := mini(cutaway_floor, bv.plan.floor_count() - 1)
				if tok_fi > active_fi:
					hide = true
				break
		token.set_cutaway_hidden(hide)


func _restore_all_token_cutaway() -> void:
	for token in _board_tokens():
		token.set_cutaway_hidden(false)


func _pick_controlled_token() -> BoardToken:
	var fallback: BoardToken = null
	var my_peer := NetPeers.local_id(multiplayer, 1)
	for token in _board_tokens():
		if not token.is_alive or token.is_hidden_by_cutaway() or token.is_hidden_by_fow():
			continue
		if token.is_highlighted:
			return token
		var mine: bool = (
			token.is_player_controlled
			or bool(
				GameState.has_permission(
					token.network_id, my_peer, TokenPermissions.Permission.CONTROL
				)
			)
		)
		if mine and fallback == null:
			fallback = token
	if fallback == null and NetworkManager.has_gm_access():
		for token in _board_tokens():
			if token.is_alive and not token.is_hidden_by_cutaway():
				return token
	return fallback


func _board_tokens() -> Array[BoardToken]:
	var out: Array[BoardToken] = []
	if not is_inside_tree():
		return out
	for node in get_tree().get_nodes_in_group(BoardToken.GROUP_NAME):
		var tok := node as BoardToken
		if tok != null and is_instance_valid(tok) and not tok.is_queued_for_deletion():
			out.append(tok)
	return out


func _token_world_pos(token: BoardToken) -> Vector3:
	if token.rigid_body != null and is_instance_valid(token.rigid_body):
		return token.rigid_body.global_position
	return token.global_position


func _connect_autoload_signals() -> void:
	for pair: Array in [
		[NetworkManager.late_joiner_connected, _on_late_joiner_connected],
		[NetworkManager.connection_state_changed, _on_connection_changed],
		[GameState.token_added, _on_tokens_changed],
		[GameState.token_removed, _on_tokens_changed],
		[GameState.state_batch_complete, _on_tokens_changed],
	]:
		var sig := pair[0] as Signal
		var cb := pair[1] as Callable
		if not sig.is_connected(cb):
			sig.connect(cb)


func _disconnect_autoload_signals() -> void:
	for pair: Array in [
		[NetworkManager.late_joiner_connected, _on_late_joiner_connected],
		[NetworkManager.connection_state_changed, _on_connection_changed],
		[GameState.token_added, _on_tokens_changed],
		[GameState.token_removed, _on_tokens_changed],
		[GameState.state_batch_complete, _on_tokens_changed],
	]:
		var sig := pair[0] as Signal
		var cb := pair[1] as Callable
		if sig.is_connected(cb):
			sig.disconnect(cb)


func _on_late_joiner_connected(_peer_id: int) -> void:
	if has_buildings() and NetworkManager.is_networked() and NetworkManager.is_host():
		broadcast_doors_sync()


func _on_connection_changed(_old_s: int, new_s: int) -> void:
	if new_s == NetworkManager.ConnectionState.OFFLINE:
		_client_door_times.clear()
	if is_instance_valid(_overlay_draw):
		_overlay_draw.queue_redraw()


func _on_tokens_changed(_a: Variant = null, _b: Variant = null) -> void:
	_sync_tracked_tokens()
	if has_buildings():
		_apply_token_cutaway()


func _sync_tracked_tokens() -> void:
	var live := {}
	for tok in _board_tokens():
		var tid := tok.get_instance_id()
		live[tid] = true
		if not _tracked_tokens.has(tid):
			_tracked_tokens[tid] = tok
			if not tok.transform_changed.is_connected(_on_token_moved):
				tok.transform_changed.connect(_on_token_moved)
			if not tok.transform_updated.is_connected(_on_token_moved):
				tok.transform_updated.connect(_on_token_moved)
	for tid: int in _tracked_tokens.keys():
		if not live.has(tid):
			_disconnect_token(tid)


func _disconnect_all_tokens() -> void:
	for tid: int in _tracked_tokens.keys():
		_disconnect_token(tid)
	_tracked_tokens.clear()
	_token_floor_cache.clear()


func _disconnect_token(tid: int) -> void:
	var tok: Variant = _tracked_tokens.get(tid)
	_tracked_tokens.erase(tid)
	_token_floor_cache.erase(tid)
	if is_instance_valid(tok):
		var bt := tok as BoardToken
		if bt != null:
			if bt.transform_changed.is_connected(_on_token_moved):
				bt.transform_changed.disconnect(_on_token_moved)
			if bt.transform_updated.is_connected(_on_token_moved):
				bt.transform_updated.disconnect(_on_token_moved)


func _on_token_moved() -> void:
	if has_buildings():
		_apply_token_cutaway()


func _poll_remote_token_floors() -> void:
	var inv := _map_xform().affine_inverse()
	var any_changed := false
	for tid: int in _tracked_tokens.keys():
		var raw: Variant = _tracked_tokens.get(tid)
		if not is_instance_valid(raw):
			continue
		var tok := raw as BoardToken
		if tok == null:
			continue
		var pos := inv * _token_world_pos(tok)
		var xz := Vector2(pos.x, pos.z)
		var cur_fi := -1
		for bv in _building_views:
			if is_instance_valid(bv) and bv.plan != null and bv.plan.is_inside_footprint(xz):
				cur_fi = bv.plan.floor_index_for_y(pos.y)
				break
		if int(_token_floor_cache.get(tid, -2)) != cur_fi:
			_token_floor_cache[tid] = cur_fi
			any_changed = true
	if any_changed:
		_apply_token_cutaway()


func _active_visibility_controller() -> VisibilityController:
	if is_instance_valid(visibility_controller):
		return visibility_controller
	if _game_map != null and is_instance_valid(_game_map.visibility_controller):
		return _game_map.visibility_controller
	return null


static func _is_door_known_in_fow(p: Dictionary, vc: VisibilityController) -> bool:
	if vc == null or not vc.enabled or vc.fow == null:
		return true
	var fi := int(p.get("floor", 0))
	var pa: Vector2 = p["a"]
	var pb: Vector2 = p["b"]
	var mid := (pa + pb) * 0.5
	var ab := pb - pa
	if ab.length_squared() < 1e-6:
		return vc.fow.is_visible_2d(fi, mid) or vc.fow.is_explored_2d(fi, mid)
	var normal := Vector2(-ab.y, ab.x).normalized() * 0.45
	var side_a := mid + normal
	var side_b := mid - normal
	return (
		vc.fow.is_visible_2d(fi, side_a)
		or vc.fow.is_visible_2d(fi, side_b)
		or vc.fow.is_explored_2d(fi, side_a)
		or vc.fow.is_explored_2d(fi, side_b)
	)


static func _is_peer_gm(peer_id: int) -> bool:
	if peer_id == 1:
		return true
	var info: Variant = NetworkManager.get_players().get(peer_id)
	if info is Dictionary:
		var role := int((info as Dictionary).get("role", NetworkManager.PlayerRole.PLAYER))
		return role == NetworkManager.PlayerRole.GM
	return false


static func _swung_door_end(pa: Vector2, pb: Vector2) -> Vector2:
	var ab := pb - pa
	var ang := deg_to_rad(BuildingView.DOOR_SWING_DEG)
	var ca := cos(ang)
	var sa := sin(ang)
	return pa + Vector2(ab.x * ca + ab.y * sa, -ab.x * sa + ab.y * ca)


static func _ray_hit_door_segment(
	origin: Vector3, dir: Vector3, pa: Vector2, pb: Vector2, y_min: float, y_max: float
) -> float:
	var ab := pb - pa
	var length := ab.length()
	if length < 0.05:
		return INF
	var ux := ab / length
	var uz := Vector2(-ux.y, ux.x)
	var mid := (pa + pb) * 0.5
	var center := Vector3(mid.x, (y_min + y_max) * 0.5, mid.y)
	var rel := origin - center
	var lo := Vector3(rel.x * ux.x + rel.z * ux.y, rel.y, rel.x * uz.x + rel.z * uz.y)
	var ld := Vector3(dir.x * ux.x + dir.z * ux.y, dir.y, dir.x * uz.x + dir.z * uz.y)
	var half := Vector3(length * 0.5 + 0.12, (y_max - y_min) * 0.5 + 0.08, DOOR_PICK_HALF_THICK_M)
	var tmin := 0.0
	var tmax := 1e6
	for axis in 3:
		var o_a := lo[axis]
		var d_a := ld[axis]
		var h_a := half[axis]
		if absf(d_a) < 1e-7:
			if absf(o_a) > h_a:
				return INF
		else:
			var t0 := (-h_a - o_a) / d_a
			var t1 := (h_a - o_a) / d_a
			if t0 > t1:
				var tmp := t0
				t0 = t1
				t1 = tmp
			tmin = maxf(tmin, t0)
			tmax = minf(tmax, t1)
			if tmin > tmax:
				return INF
	return tmin if tmin >= 0.0 else INF
