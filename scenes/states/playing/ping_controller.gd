class_name PingController
extends Node

## Shared Networked Pings & GM Focus Beacons for Play mode.
##
## Gestures (never conflict with Alt+Left camera orbit, MMB camera pan, token rotation,
## modal tools, or LineEdit/TextEdit text input):
##   - Short Alt+Left-Click or Middle-Click on empty ground: expanding painted gouache
##     pulse ring + sender name tag (~2.5 s), broadcast over P2P.
##   - Short Shift+Alt+Left-Click (GM only): golden Focus Beacon (~3.5 s) with vertical
##     spire + subtle camera focus nudge on receiving peers.
##
## Security & performance:
##   - Strictly validated via TacticalSyncCodec.decode_ping() (finite bounds <= 4096 m).
##   - Per-peer sliding-window rate limit (max 3 pings / 3.0 s, >= 0.25 s apart).
##   - Host attaches authoritative sender_peer & name and strips beacon=false on non-GM peers.
##   - Zero idle CPU: _process() ticks only while at least one ping ring is animating.

signal ping_spawned(ping: Dictionary)
signal focus_beacon_received(world_pos: Vector3, sender_name: String)

const PING_DURATION_S: float = 2.5
const BEACON_DURATION_S: float = 3.5
const RING_SEGMENTS: int = 36
const PING_MIN_RADIUS_M: float = 0.25
const PING_MAX_RADIUS_M: float = 2.6
const BEACON_MAX_RADIUS_M: float = 4.2
const BEACON_SPIRE_HEIGHT_M: float = 5.5
const FLOOR_LIFT_M: float = 0.05
const RAYCAST_LENGTH: float = 1000.0

## Short-click vs drag thresholds (so Alt+Drag orbits and MMB+Drag pans uninterrupted).
const CLICK_MAX_DURATION_MS: int = 300
const CLICK_MAX_MOVE_PX: float = 6.0

## Per-peer rate limiting & active cap.
const MAX_PINGS_PER_WINDOW: int = 3
const RATE_WINDOW_S: float = 3.0
const MIN_PING_INTERVAL_S: float = 0.25
const MAX_ACTIVE_PINGS: int = 24

var _camera: Camera3D = null
var _world_viewport: SubViewport = null
var _overlay_parent: Node = null
var _map_bounds: Rect2 = Rect2()
var _has_map_bounds: bool = false

var _canvas_layer: CanvasLayer = null
var _draw_control: Control = null

## Active animating pings: Array[Dictionary]
var _active_pings: Array[Dictionary] = []
## Per-peer sliding-window timestamps (peer_id -> Array[float] in seconds)
var _peer_ping_times: Dictionary = {}

## Short-click gesture tracking (Alt+LMB and MMB)
var _alt_armed: bool = false
var _alt_press_pos: Vector2 = Vector2.ZERO
var _alt_press_ms: int = 0
var _alt_press_shift: bool = false

var _mmb_armed: bool = false
var _mmb_press_pos: Vector2 = Vector2.ZERO
var _mmb_press_ms: int = 0
var _mmb_press_shift: bool = false


func _ready() -> void:
	set_process(false)
	process_priority = 2
	if not NetworkManager.player_left.is_connected(_on_player_left):
		NetworkManager.player_left.connect(_on_player_left)


func _exit_tree() -> void:
	if NetworkManager.player_left.is_connected(_on_player_left):
		NetworkManager.player_left.disconnect(_on_player_left)
	if is_instance_valid(_canvas_layer):
		_canvas_layer.queue_free()
	_canvas_layer = null
	_draw_control = null


## Initializes camera, SubViewport, and screen-space overlay parent.
func setup(cam: Camera3D, viewport: SubViewport, overlay_parent: Node) -> void:
	_camera = cam
	_world_viewport = viewport
	_overlay_parent = overlay_parent
	if overlay_parent != null and not is_instance_valid(_canvas_layer):
		var created: Dictionary = MapOverlayUtils.create_overlay(
			overlay_parent, Constants.LAYER_MEASURE_OVERLAY, _on_draw
		)
		_canvas_layer = created["canvas_layer"]
		_draw_control = created["draw_control"]


## Sets the active map's XZ world bounds so outgoing and incoming pings stay clamped inside.
func set_map_bounds(bounds: Rect2) -> void:
	if bounds.size.x > 0.5 and bounds.size.y > 0.5:
		_map_bounds = bounds
		_has_map_bounds = true
	else:
		_has_map_bounds = false


## Clears active pings and map bounds when unloading a level.
func on_map_clearing() -> void:
	_active_pings.clear()
	_peer_ping_times.clear()
	_has_map_bounds = false
	_cancel_gestures()
	set_process(false)
	if _draw_control != null:
		_draw_control.queue_redraw()


# ============================================================================
# Gesture Tracking (Alt+Click & Middle-Click, Zero Conflict with Orbit / Pan)
# ============================================================================


## Observes mouse button / motion events BEFORE camera orbit/pan to recognize short-click
## Alt+LMB (or Shift+Alt+LMB) and Middle-Click taps without stealing drags.
## Never consumes the initial press so Alt+Drag orbit and MMB pan stay 100% intact.
func observe_input(
	event: InputEvent, over_gui: bool, blocked: bool, over_token: bool = false
) -> bool:
	if blocked:
		_cancel_gestures()
		return false

	if event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if _alt_armed and mm.position.distance_to(_alt_press_pos) > CLICK_MAX_MOVE_PX:
			_alt_armed = false
		if _mmb_armed and mm.position.distance_to(_mmb_press_pos) > CLICK_MAX_MOVE_PX:
			_mmb_armed = false
		return false

	if event is not InputEventMouseButton:
		return false

	var mb := event as InputEventMouseButton
	if mb.button_index == MOUSE_BUTTON_LEFT:
		if mb.pressed:
			var alt_chord := mb.alt_pressed and not mb.ctrl_pressed and not mb.meta_pressed
			if alt_chord and not over_gui:
				_alt_armed = true
				_alt_press_pos = mb.position
				_alt_press_ms = Time.get_ticks_msec()
				_alt_press_shift = mb.shift_pressed
			else:
				_alt_armed = false
			return false
		if _alt_armed:
			_alt_armed = false
			var elapsed := Time.get_ticks_msec() - _alt_press_ms
			if (
				not over_gui
				and elapsed <= CLICK_MAX_DURATION_MS
				and mb.position.distance_to(_alt_press_pos) <= CLICK_MAX_MOVE_PX
			):
				var want_beacon := _alt_press_shift and NetworkManager.has_gm_access()
				return trigger_ping_under_cursor(want_beacon)
		return false

	if mb.button_index == MOUSE_BUTTON_MIDDLE:
		if mb.pressed:
			if not over_gui and not over_token:
				_mmb_armed = true
				_mmb_press_pos = mb.position
				_mmb_press_ms = Time.get_ticks_msec()
				_mmb_press_shift = mb.shift_pressed
			else:
				_mmb_armed = false
			return false
		if _mmb_armed:
			_mmb_armed = false
			var elapsed := Time.get_ticks_msec() - _mmb_press_ms
			if (
				not over_gui
				and elapsed <= CLICK_MAX_DURATION_MS
				and mb.position.distance_to(_mmb_press_pos) <= CLICK_MAX_MOVE_PX
			):
				var want_beacon := _mmb_press_shift and NetworkManager.has_gm_access()
				return trigger_ping_under_cursor(want_beacon)
		return false

	return false


func _cancel_gestures() -> void:
	_alt_armed = false
	_mmb_armed = false


## Raycasts under the current viewport mouse position and emits a local + networked ping.
func trigger_ping_under_cursor(beacon: bool = false) -> bool:
	var hit := _raycast_ground()
	if hit == Vector3.INF:
		return false
	return send_ping(hit, beacon)


# ============================================================================
# Public Ping API, Rate Limiting & P2P Sync
# ============================================================================


## Sends a shared ping (or GM focus beacon) at `world_pos`.
## Returns true if accepted (within rate limit & finite), false if rate-limited or invalid.
func send_ping(world_pos: Vector3, beacon: bool = false) -> bool:
	if not (is_finite(world_pos.x) and is_finite(world_pos.y) and is_finite(world_pos.z)):
		return false
	var peer_id := _local_peer_id()
	var now_s := Time.get_ticks_msec() / 1000.0
	if not check_and_record_rate(peer_id, now_s):
		return false
	var clamped := clamp_to_bounds(world_pos)
	var is_beacon := beacon and NetworkManager.has_gm_access()
	var sender_name := NetworkManager.get_player_name()
	var color_idx := posmod(peer_id, ThemeColors.SEATS.size())
	_spawn_local_ping(clamped, is_beacon, peer_id, sender_name, color_idx)

	if NetworkManager.is_networked() and _can_rpc():
		var bytes := TacticalSyncCodec.encode_ping(
			clamped, is_beacon, peer_id, sender_name, color_idx
		)
		if NetworkManager.is_host():
			_rpc_receive_ping.rpc(bytes)
		elif NetworkManager.is_client() and multiplayer.get_unique_id() != 1:
			_rpc_client_ping.rpc_id(1, bytes)
	return true


## Clamps `pos` to both `TacticalSyncCodec.MAX_COORD_M` and active `_map_bounds` (when set).
func clamp_to_bounds(pos: Vector3) -> Vector3:
	var out := AoeTemplate.clamp_vec3(pos)
	if _has_map_bounds:
		out.x = clampf(out.x, _map_bounds.position.x, _map_bounds.end.x)
		out.z = clampf(out.z, _map_bounds.position.y, _map_bounds.end.y)
	return out


## Sliding-window rate limiter per peer. Returns true if allowed (and records `now_s`).
func check_and_record_rate(peer_id: int, now_s: float) -> bool:
	var stamps: Array = _peer_ping_times.get(peer_id, [])
	var fresh: Array[float] = []
	for t_v: Variant in stamps:
		var t := float(t_v)
		if now_s - t <= RATE_WINDOW_S and now_s >= t:
			fresh.append(t)
	if fresh.size() >= MAX_PINGS_PER_WINDOW:
		_peer_ping_times[peer_id] = fresh
		return false
	if not fresh.is_empty() and (now_s - fresh[fresh.size() - 1]) < MIN_PING_INTERVAL_S:
		_peer_ping_times[peer_id] = fresh
		return false
	fresh.append(now_s)
	_peer_ping_times[peer_id] = fresh
	return true


## Applies an untrusted ping packet received from the host (client side or tests).
func receive_sync_bytes(bytes: PackedByteArray) -> bool:
	var decoded := TacticalSyncCodec.decode_ping(bytes)
	if String(decoded.get("problem", "")) != "":
		push_warning("PingController: refused ping packet: %s" % decoded["problem"])
		return false
	var data: Dictionary = decoded["data"]
	var sender_peer := int(data["sender_peer"])
	# Client already spawned its own ping locally for 0-latency feedback (host is always peer 1,
	# while real clients always hold unique_id > 1).
	if NetworkManager.is_client() and sender_peer > 1 and sender_peer == _local_peer_id():
		return true
	var pos := clamp_to_bounds(data["position"] as Vector3)
	var is_beacon := bool(data["beacon"])
	var sender_name := String(data["sender_name"])
	var color_idx := int(data["color_idx"])
	_spawn_local_ping(pos, is_beacon, sender_peer, sender_name, color_idx)
	if is_beacon:
		focus_beacon_received.emit(pos, sender_name)
	return true


## Host-side validation, rate limiting, anti-spoof override & relay for client pings.
func receive_client_sync_bytes(
	sender_id: int, bytes: PackedByteArray, now_override_s: float = -1.0
) -> bool:
	if not NetworkManager.is_host():
		return false
	var decoded := TacticalSyncCodec.decode_ping(bytes)
	if String(decoded.get("problem", "")) != "":
		push_warning(
			"PingController: refused client ping from %d: %s" % [sender_id, decoded["problem"]]
		)
		return false
	var now_s := now_override_s if now_override_s >= 0.0 else Time.get_ticks_msec() / 1000.0
	if not check_and_record_rate(sender_id, now_s):
		return false
	var data: Dictionary = decoded["data"]
	var pos := clamp_to_bounds(data["position"] as Vector3)
	# Non-GM clients can never forge a GM Focus Beacon or spoof another peer's identity.
	var is_sender_gm := _is_peer_gm(sender_id)
	var is_beacon := bool(data["beacon"]) and is_sender_gm
	var sender_name := _peer_display_name(sender_id)
	var color_idx := posmod(sender_id, ThemeColors.SEATS.size())
	_spawn_local_ping(pos, is_beacon, sender_id, sender_name, color_idx)
	if is_beacon:
		focus_beacon_received.emit(pos, sender_name)
	if _can_rpc():
		var relay := TacticalSyncCodec.encode_ping(
			pos, is_beacon, sender_id, sender_name, color_idx
		)
		_rpc_receive_ping.rpc(relay)
	return true


## Returns a copy of currently animating pings (for tests/inspection).
func get_active_pings() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for p in _active_pings:
		out.append(p.duplicate())
	return out


func _spawn_local_ping(
	pos: Vector3, beacon: bool, sender_peer: int, sender_name: String, color_idx: int
) -> void:
	while _active_pings.size() >= MAX_ACTIVE_PINGS:
		_active_pings.remove_at(0)
	var ping := {
		"position": pos,
		"beacon": beacon,
		"sender_peer": sender_peer,
		"sender_name": sender_name if sender_name != "" else "Player",
		"color_idx": posmod(color_idx, ThemeColors.SEATS.size()),
		"age": 0.0,
		"duration": BEACON_DURATION_S if beacon else PING_DURATION_S,
	}
	_active_pings.append(ping)
	set_process(true)
	AudioManager.play(&"tick")
	if _draw_control != null:
		_draw_control.queue_redraw()
	ping_spawned.emit(ping.duplicate())


func _process(delta: float) -> void:
	if _active_pings.is_empty():
		set_process(false)
		return
	var keep: Array[Dictionary] = []
	for p in _active_pings:
		var next_age := float(p["age"]) + delta
		if next_age < float(p["duration"]):
			p["age"] = next_age
			keep.append(p)
	_active_pings = keep
	if _draw_control != null:
		_draw_control.queue_redraw()
	if _active_pings.is_empty():
		set_process(false)


# ============================================================================
# Painted Gouache Pulse Ring & Beacon Drawing
# ============================================================================


func _on_draw() -> void:
	if _active_pings.is_empty() or _camera == null or _draw_control == null:
		return
	for p in _active_pings:
		_draw_one_ping(p)


func _draw_one_ping(p: Dictionary) -> void:
	var pos: Vector3 = p["position"]
	var age := float(p["age"])
	var duration := float(p["duration"])
	var is_beacon := bool(p["beacon"])
	var t := clampf(age / maxf(duration, 0.001), 0.0, 1.0)
	var seat_col := ThemeColors.SEATS[int(p["color_idx"])]
	var ring_col := ThemeColors.SUNFLOWER if is_beacon else seat_col
	var max_r := BEACON_MAX_RADIUS_M if is_beacon else PING_MAX_RADIUS_M

	# Primary expanding painted pulse ring (ease-out expansion, smooth fade-out)
	var ease_t := 1.0 - pow(1.0 - t, 3.0)
	var alpha := clampf(1.0 - smoothstep(0.65, 1.0, t), 0.0, 1.0)
	var primary_r := lerpf(PING_MIN_RADIUS_M, max_r, ease_t)
	_draw_world_ring(pos, primary_r, ring_col, alpha, 3.0 if is_beacon else 2.4)

	# Lagging gouache echo ripple
	if t > 0.14:
		var t2 := clampf((t - 0.14) / 0.86, 0.0, 1.0)
		var ease_t2 := 1.0 - pow(1.0 - t2, 2.5)
		var alpha2 := clampf(1.0 - smoothstep(0.55, 1.0, t2), 0.0, 1.0) * 0.72
		var echo_r := lerpf(PING_MIN_RADIUS_M, max_r * 0.82, ease_t2)
		_draw_world_ring(pos, echo_r, ring_col, alpha2, 2.0)

	# GM Focus Beacon vertical spire + golden crown pulse
	if is_beacon:
		var spire_top := pos + Vector3.UP * (BEACON_SPIRE_HEIGHT_M * (0.4 + 0.6 * (1.0 - t)))
		var seg := CameraRig.screen_segment(_camera, pos + Vector3.UP * FLOOR_LIFT_M, spire_top)
		if seg.size() == 2:
			_draw_control.draw_line(
				seg[0], seg[1], AoeTemplate.with_alpha(ThemeColors.INK, alpha * 0.75), 5.0, true
			)
			_draw_control.draw_line(
				seg[0],
				seg[1],
				AoeTemplate.with_alpha(ThemeColors.SUNFLOWER, alpha * 0.9),
				2.5,
				true
			)

	# Center dot + sender name chip
	var center_sp: Variant = CameraRig.screen_of(_camera, pos + Vector3.UP * FLOOR_LIFT_M)
	if center_sp == null:
		return
	var cp := center_sp as Vector2
	var dot_r := 6.5 if is_beacon else 5.0
	_draw_control.draw_circle(cp, dot_r + 2.0, AoeTemplate.with_alpha(ThemeColors.INK, alpha))
	_draw_control.draw_circle(cp, dot_r, AoeTemplate.with_alpha(ring_col, alpha))

	var tag := "★ %s · Focus" % String(p["sender_name"]) if is_beacon else String(p["sender_name"])
	var chip_sz := MapOverlayUtils.chip_size(_draw_control, tag)
	var at := cp + Vector2(-chip_sz.x * 0.5, -chip_sz.y - 14.0)
	at.x = clampf(at.x, 8.0, maxf(8.0, _draw_control.size.x - chip_sz.x - 8.0))
	at.y = clampf(at.y, 8.0, maxf(8.0, _draw_control.size.y - chip_sz.y - 8.0))
	MapOverlayUtils.draw_chip(
		_draw_control, at, tag, AoeTemplate.with_alpha(ThemeColors.INK, alpha)
	)


func _draw_world_ring(
	center: Vector3, radius_m: float, color: Color, alpha: float, width_px: float
) -> void:
	if alpha <= 0.01:
		return
	var pts := PackedVector2Array()
	for i in RING_SEGMENTS + 1:
		var ang := (float(i) / float(RING_SEGMENTS)) * TAU
		var wp := center + Vector3(cos(ang) * radius_m, FLOOR_LIFT_M, sin(ang) * radius_m)
		var sp: Variant = CameraRig.screen_of(_camera, wp)
		if sp != null:
			pts.append(sp as Vector2)
	if pts.size() < 2:
		return
	_draw_control.draw_polyline(
		pts, AoeTemplate.with_alpha(ThemeColors.INK, alpha * 0.8), width_px + 2.2, true
	)
	_draw_control.draw_polyline(pts, AoeTemplate.with_alpha(color, alpha), width_px, true)


# ============================================================================
# RPCs & Helpers
# ============================================================================

@rpc("authority", "reliable")
func _rpc_receive_ping(bytes: PackedByteArray) -> void:
	if not NetworkManager.is_host():
		receive_sync_bytes(bytes)


@rpc("any_peer", "reliable")
func _rpc_client_ping(bytes: PackedByteArray) -> void:
	var sender_id := multiplayer.get_remote_sender_id()
	if NetworkManager.get_players().has(sender_id):
		receive_client_sync_bytes(sender_id, bytes)


func _on_player_left(peer_id: int, _info: Dictionary) -> void:
	_peer_ping_times.erase(peer_id)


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


func _local_peer_id() -> int:
	if NetworkManager.is_networked() and NetPeers.is_live(multiplayer):
		var uid := multiplayer.get_unique_id()
		if NetworkManager.is_client() and uid == 1:
			return 0
		return uid
	return 1 if NetworkManager.has_gm_access() else 0


func _peer_display_name(peer_id: int) -> String:
	var info: Variant = NetworkManager.get_players().get(peer_id, {})
	if info is Dictionary:
		var n := String((info as Dictionary).get("name", "")).strip_edges()
		if n != "":
			return n.left(TacticalSyncCodec.MAX_SENDER_NAME_LEN)
	return "Player"


func _is_peer_gm(peer_id: int) -> bool:
	var info: Variant = NetworkManager.get_players().get(peer_id, {})
	if info is Dictionary:
		return (
			int((info as Dictionary).get("role", NetworkManager.PlayerRole.PLAYER))
			== NetworkManager.PlayerRole.GM
		)
	return peer_id == 1


func _can_rpc() -> bool:
	return is_inside_tree() and NetPeers.is_live(multiplayer)
