class_name AoeZonesSync
extends Node

## Child component of MeasureTool that owns:
##   - Persistent / Pinned Spell Zones (<= 32 cap, survive closing Measure) and their
##     world-space VolumeOverlay visuals
##   - Remote peers' live AoE targeting previews and their VolumeOverlay visuals
##   - Throttled (~12 Hz) live AoE preview sync, reliable pinned zone sync, strict
##     TacticalSyncCodec validation, client-to-host relay, and late_joiner_connected catch-up

signal pinned_zones_changed(zones: Array[Dictionary])

const LIVE_SYNC_INTERVAL_S: float = 0.083
const CLIENT_LIVE_MIN_INTERVAL_S: float = 0.06
const CLIENT_RELIABLE_MAX_PER_WINDOW: int = 8
const CLIENT_RELIABLE_WINDOW_S: float = 4.0

var _camera: Camera3D = null
var _world_viewport: SubViewport = null
var _overlay_parent: Node = null

var _grid_cell_size: float = LevelData.DEFAULT_GRID_CELL_SIZE
var _display_unit: String = LevelData.DEFAULT_DISPLAY_UNIT
var _display_unit_per_cell: float = LevelData.DEFAULT_DISPLAY_UNIT_PER_CELL

var _pinned_zones: Array[Dictionary] = []
var _pinned_overlays: Dictionary = {}  # zone_id -> VolumeOverlay
var _pinned_seq: int = 0

var _remote_live: Dictionary = {}  # peer_id -> {overlay, spec, name}
var _last_live_send_s: float = -10.0
var _live_sent_active: bool = false
var _client_live_times: Dictionary = {}  # sender_id -> last timestamp (s)
var _client_reliable_times: Dictionary = {}  # sender_id -> Array[float] timestamps (s)


func _ready() -> void:
	set_process(false)
	_connect_network_signals()


func _exit_tree() -> void:
	_disconnect_network_signals()
	_clear_pinned_overlays()
	_clear_remote_live_overlays()


func setup(cam: Camera3D, viewport: SubViewport, overlay_parent: Node) -> void:
	_camera = cam
	_world_viewport = viewport
	_overlay_parent = overlay_parent
	_refresh_pinned_overlays()


func configure(grid_cell_size: float, display_unit: String, display_unit_per_cell: float) -> void:
	_grid_cell_size = grid_cell_size
	_display_unit = display_unit
	_display_unit_per_cell = display_unit_per_cell
	_refresh_pinned_overlays()


func on_map_clearing() -> void:
	clear_pinned_zones(false)
	_clear_remote_live_overlays()
	_client_live_times.clear()
	_client_reliable_times.clear()
	_live_sent_active = false


func local_peer_id() -> int:
	return _local_peer_id()


func is_late_joiner_connected() -> bool:
	return NetworkManager.late_joiner_connected.is_connected(_on_late_joiner_connected)


# ============================================================================
# Persistent / Pinned Spell Zones (<= 32 cap)
# ============================================================================


func pin_zone(
	spec: Dictionary,
	label: String = "",
	tint: String = AoeTemplate.DEFAULT_TINT,
	broadcast: bool = true,
	zone_id: String = "",
	owner_peer: int = -1
) -> Dictionary:
	if spec.is_empty():
		return {}
	var clean_id := zone_id.strip_edges().left(AoeTemplate.MAX_ID_LEN)
	if clean_id.is_empty():
		_pinned_seq += 1
		clean_id = "zone_%d_%d" % [Time.get_ticks_msec(), _pinned_seq]
	var existing_idx := _find_pinned_index(clean_id)
	if existing_idx < 0 and _pinned_zones.size() >= AoeTemplate.MAX_PINNED_ZONES:
		UIManager.show_warning(
			"Pinned spell zone limit reached (%d max)." % AoeTemplate.MAX_PINNED_ZONES
		)
		return {}
	var peer := owner_peer if owner_peer >= 0 else _local_peer_id()
	var zone := {
		"id": clean_id,
		"label":
		label.replace("\r", " ").replace("\n", " ").strip_edges().left(AoeTemplate.MAX_LABEL_LEN),
		"tint": AoeTemplate.sanitize_tint(tint),
		"owner_peer": peer,
		"spec": spec.duplicate(true),
	}
	if existing_idx >= 0:
		_pinned_zones[existing_idx] = zone
	else:
		_pinned_zones.append(zone)
	_show_pinned_overlay(zone)
	pinned_zones_changed.emit(get_pinned_zones())
	if broadcast:
		_send_aoe_reliable(TacticalSyncCodec.encode_aoe_pin_upsert(zone))
	return zone.duplicate(true)


func remove_pinned_zone(zone_id: String, broadcast: bool = true) -> bool:
	var idx := _find_pinned_index(zone_id)
	if idx < 0:
		return false
	# Keep client UI in sync with host authority: non-GM clients may only remove their own zones.
	if broadcast and NetworkManager.is_client() and not NetworkManager.has_gm_access():
		if int(_pinned_zones[idx].get("owner_peer", 0)) != _local_peer_id():
			return false
	_pinned_zones.remove_at(idx)
	var overlay: VolumeOverlay = _pinned_overlays.get(zone_id) as VolumeOverlay
	_pinned_overlays.erase(zone_id)
	if is_instance_valid(overlay):
		overlay.queue_free()
	pinned_zones_changed.emit(get_pinned_zones())
	if broadcast:
		_send_aoe_reliable(TacticalSyncCodec.encode_aoe_pin_remove(zone_id))
	return true


func clear_pinned_zones(broadcast: bool = true) -> void:
	if _pinned_zones.is_empty() and _pinned_overlays.is_empty():
		return
	if broadcast and NetworkManager.is_networked() and not NetworkManager.has_gm_access():
		return
	_pinned_zones.clear()
	_clear_pinned_overlays()
	pinned_zones_changed.emit(get_pinned_zones())
	if broadcast:
		_send_aoe_reliable(TacticalSyncCodec.encode_aoe_pin_clear())


func get_pinned_zones() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for z in _pinned_zones:
		out.append(z.duplicate(true))
	return out


func pinned_zone_count() -> int:
	return _pinned_zones.size()


# ============================================================================
# Throttled (~12 Hz) Live Preview Sync & P2P Validation / Relay
# ============================================================================


func broadcast_live_preview(spec: Dictionary, active: bool, force: bool) -> void:
	if not NetworkManager.is_networked():
		return
	if not active and not _live_sent_active:
		return
	var now := Time.get_ticks_msec() / 1000.0
	if active and not force and (now - _last_live_send_s) < LIVE_SYNC_INTERVAL_S:
		return
	_last_live_send_s = now
	_live_sent_active = active
	if active and spec.is_empty():
		return
	var bytes := TacticalSyncCodec.encode_aoe_live(
		_local_peer_id(), NetworkManager.get_player_name(), active, spec
	)
	if bytes.is_empty() or not _can_rpc():
		return
	if NetworkManager.is_host():
		if active:
			_rpc_receive_aoe_live.rpc(bytes)
		else:
			_rpc_receive_aoe_reliable.rpc(bytes)
	elif NetworkManager.is_client() and _can_rpc_host():
		if active:
			_rpc_client_aoe_live.rpc_id(1, bytes)
		else:
			_rpc_client_aoe_reliable.rpc_id(1, bytes)


func receive_sync_bytes(bytes: PackedByteArray) -> bool:
	var decoded := TacticalSyncCodec.decode_aoe(bytes)
	if String(decoded.get("problem", "")) != "":
		push_warning("AoeZonesSync: refused AoE sync packet: %s" % decoded["problem"])
		return false
	var kind := int(decoded["kind"])
	var data: Dictionary = decoded["data"]
	match kind:
		TacticalSyncCodec.AoeKind.LIVE:
			var peer_id := int(data["peer"])
			if NetworkManager.is_client() and peer_id > 1 and peer_id == _local_peer_id():
				return true
			if bool(data["active"]):
				_apply_remote_live(peer_id, String(data["name"]), data["spec"] as Dictionary)
			else:
				_clear_remote_live_for_peer(peer_id)
			return true
		TacticalSyncCodec.AoeKind.PIN_UPSERT:
			var z: Dictionary = data["zone"]
			return not (
				pin_zone(
					z["spec"] as Dictionary,
					String(z["label"]),
					String(z["tint"]),
					false,
					String(z["id"]),
					int(z["owner_peer"])
				)
				. is_empty()
			)
		TacticalSyncCodec.AoeKind.PIN_REMOVE:
			remove_pinned_zone(String(data["id"]), false)
			return true
		TacticalSyncCodec.AoeKind.PIN_CLEAR:
			clear_pinned_zones(false)
			return true
		TacticalSyncCodec.AoeKind.SNAPSHOT:
			clear_pinned_zones(false)
			for z: Dictionary in data["zones"]:
				pin_zone(
					z["spec"] as Dictionary,
					String(z["label"]),
					String(z["tint"]),
					false,
					String(z["id"]),
					int(z["owner_peer"])
				)
			return true
	return false


func receive_client_sync_bytes(
	sender_id: int, bytes: PackedByteArray, now_override_s: float = -1.0
) -> bool:
	if not NetworkManager.is_host():
		return false
	var decoded := TacticalSyncCodec.decode_aoe(bytes)
	if String(decoded.get("problem", "")) != "":
		push_warning(
			"AoeZonesSync: refused client AoE packet from %d: %s" % [sender_id, decoded["problem"]]
		)
		return false
	var kind := int(decoded["kind"])
	var data: Dictionary = decoded["data"]
	var sender_name := _peer_display_name(sender_id)
	var now_s := now_override_s if now_override_s >= 0.0 else Time.get_ticks_msec() / 1000.0
	match kind:
		TacticalSyncCodec.AoeKind.LIVE:
			var active := bool(data["active"])
			if active:
				var prev := float(_client_live_times.get(sender_id, -10.0))
				if now_s - prev < CLIENT_LIVE_MIN_INTERVAL_S:
					return false
				_client_live_times[sender_id] = now_s
				_apply_remote_live(sender_id, sender_name, data["spec"] as Dictionary)
			else:
				if not _remote_live.has(sender_id):
					return false
				_clear_remote_live_for_peer(sender_id)
			var relay := TacticalSyncCodec.encode_aoe_live(
				sender_id, sender_name, active, data["spec"] as Dictionary
			)
			if _can_rpc() and not relay.is_empty():
				if active:
					_rpc_receive_aoe_live.rpc(relay)
				else:
					_rpc_receive_aoe_reliable.rpc(relay)
			return true
		TacticalSyncCodec.AoeKind.PIN_UPSERT:
			if not _check_client_reliable_rate(sender_id, now_s):
				return false
			var z: Dictionary = data["zone"]
			var zid := String(z["id"])
			var existing_idx := _find_pinned_index(zid)
			if (
				existing_idx >= 0
				and int(_pinned_zones[existing_idx].get("owner_peer", 0)) != sender_id
			):
				return false
			var saved := pin_zone(
				z["spec"] as Dictionary,
				String(z["label"]),
				String(z["tint"]),
				false,
				zid,
				sender_id
			)
			if saved.is_empty():
				return false
			_send_aoe_reliable(TacticalSyncCodec.encode_aoe_pin_upsert(saved))
			return true
		TacticalSyncCodec.AoeKind.PIN_REMOVE:
			if not _check_client_reliable_rate(sender_id, now_s):
				return false
			var zid := String(data["id"])
			var idx := _find_pinned_index(zid)
			if idx < 0:
				return false
			if int(_pinned_zones[idx].get("owner_peer", 0)) != sender_id:
				return false
			remove_pinned_zone(zid, true)
			return true
		TacticalSyncCodec.AoeKind.PIN_CLEAR:
			return false
	return false


func _check_client_reliable_rate(peer_id: int, now_s: float) -> bool:
	var stamps: Array = _client_reliable_times.get(peer_id, [])
	var fresh: Array[float] = []
	for t_v: Variant in stamps:
		var t := float(t_v)
		if now_s - t <= CLIENT_RELIABLE_WINDOW_S and now_s >= t:
			fresh.append(t)
	if fresh.size() >= CLIENT_RELIABLE_MAX_PER_WINDOW:
		_client_reliable_times[peer_id] = fresh
		return false
	fresh.append(now_s)
	_client_reliable_times[peer_id] = fresh
	return true


func get_remote_live_previews() -> Dictionary:
	var out := {}
	for pid: int in _remote_live:
		out[pid] = {
			"name": String(_remote_live[pid].get("name", "")),
			"spec": (_remote_live[pid].get("spec", {}) as Dictionary).duplicate(true),
		}
	return out


# ============================================================================
# Overlay & Network Internals
# ============================================================================


func _connect_network_signals() -> void:
	if not NetworkManager.late_joiner_connected.is_connected(_on_late_joiner_connected):
		NetworkManager.late_joiner_connected.connect(_on_late_joiner_connected)
	if not NetworkManager.player_left.is_connected(_on_player_left):
		NetworkManager.player_left.connect(_on_player_left)


func _disconnect_network_signals() -> void:
	if NetworkManager.late_joiner_connected.is_connected(_on_late_joiner_connected):
		NetworkManager.late_joiner_connected.disconnect(_on_late_joiner_connected)
	if NetworkManager.player_left.is_connected(_on_player_left):
		NetworkManager.player_left.disconnect(_on_player_left)


func _on_late_joiner_connected(peer_id: int) -> void:
	if not NetworkManager.is_host() or not NetworkManager.is_networked():
		return
	if _pinned_zones.is_empty():
		return
	var bytes := TacticalSyncCodec.encode_aoe_snapshot(_pinned_zones)
	if not bytes.is_empty() and _can_rpc_peer(peer_id):
		_rpc_receive_aoe_reliable.rpc_id(peer_id, bytes)


func _on_player_left(peer_id: int, _info: Dictionary) -> void:
	_clear_remote_live_for_peer(peer_id)
	_client_live_times.erase(peer_id)
	_client_reliable_times.erase(peer_id)


func _send_aoe_reliable(bytes: PackedByteArray) -> void:
	if bytes.is_empty() or not NetworkManager.is_networked() or not _can_rpc():
		return
	if NetworkManager.is_host():
		_rpc_receive_aoe_reliable.rpc(bytes)
	elif NetworkManager.is_client() and _can_rpc_host():
		_rpc_client_aoe_reliable.rpc_id(1, bytes)


func _show_pinned_overlay(zone: Dictionary) -> void:
	if _camera == null or _world_viewport == null:
		return
	var zid := String(zone.get("id", ""))
	if zid.is_empty():
		return
	var overlay: VolumeOverlay = _pinned_overlays.get(zid) as VolumeOverlay
	if not is_instance_valid(overlay):
		overlay = VolumeOverlay.new()
		add_child(overlay)
		overlay.setup(_camera, _world_viewport, _overlay_parent)
		_pinned_overlays[zid] = overlay
	var spec: Dictionary = zone.get("spec", {})
	var text := AoeTemplate.format_readout(
		spec, _grid_cell_size, _display_unit_per_cell, _display_unit, String(zone.get("label", ""))
	)
	var tint := AoeTemplate.tint_color(String(zone.get("tint", AoeTemplate.DEFAULT_TINT)))
	overlay.show_spec(spec, text, false, tint)


func _refresh_pinned_overlays() -> void:
	for zone in _pinned_zones:
		_show_pinned_overlay(zone)


func _clear_pinned_overlays() -> void:
	for zid: String in _pinned_overlays.keys():
		var overlay: VolumeOverlay = _pinned_overlays[zid] as VolumeOverlay
		if is_instance_valid(overlay):
			overlay.queue_free()
	_pinned_overlays.clear()


func _apply_remote_live(peer_id: int, sender_name: String, spec: Dictionary) -> void:
	var entry: Dictionary = _remote_live.get(peer_id, {})
	var overlay: VolumeOverlay = entry.get("overlay") as VolumeOverlay
	if _camera != null and _world_viewport != null and not is_instance_valid(overlay):
		overlay = VolumeOverlay.new()
		add_child(overlay)
		overlay.setup(_camera, _world_viewport, _overlay_parent)
	entry["overlay"] = overlay
	entry["spec"] = spec.duplicate(true)
	entry["name"] = sender_name
	_remote_live[peer_id] = entry
	if is_instance_valid(overlay):
		var seat_col := ThemeColors.SEATS[posmod(peer_id, ThemeColors.SEATS.size())]
		var readout := AoeTemplate.format_readout(
			spec, _grid_cell_size, _display_unit_per_cell, _display_unit, sender_name
		)
		overlay.show_spec(spec, readout, true, seat_col)


func _clear_remote_live_for_peer(peer_id: int) -> void:
	if not _remote_live.has(peer_id):
		return
	var entry: Dictionary = _remote_live[peer_id]
	var overlay: VolumeOverlay = entry.get("overlay") as VolumeOverlay
	if is_instance_valid(overlay):
		overlay.queue_free()
	_remote_live.erase(peer_id)


func _clear_remote_live_overlays() -> void:
	for peer_id: int in _remote_live.keys():
		var entry: Dictionary = _remote_live[peer_id]
		var overlay: VolumeOverlay = entry.get("overlay") as VolumeOverlay
		if is_instance_valid(overlay):
			overlay.queue_free()
	_remote_live.clear()


func _find_pinned_index(zone_id: String) -> int:
	for i in _pinned_zones.size():
		if String(_pinned_zones[i].get("id", "")) == zone_id:
			return i
	return -1


@rpc("authority", "unreliable")
func _rpc_receive_aoe_live(bytes: PackedByteArray) -> void:
	if not NetworkManager.is_host():
		receive_sync_bytes(bytes)


@rpc("authority", "reliable")
func _rpc_receive_aoe_reliable(bytes: PackedByteArray) -> void:
	if not NetworkManager.is_host():
		receive_sync_bytes(bytes)


@rpc("any_peer", "unreliable")
func _rpc_client_aoe_live(bytes: PackedByteArray) -> void:
	var sender_id := multiplayer.get_remote_sender_id()
	if NetworkManager.get_players().has(sender_id):
		receive_client_sync_bytes(sender_id, bytes)


@rpc("any_peer", "reliable")
func _rpc_client_aoe_reliable(bytes: PackedByteArray) -> void:
	var sender_id := multiplayer.get_remote_sender_id()
	if NetworkManager.get_players().has(sender_id):
		receive_client_sync_bytes(sender_id, bytes)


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


func _can_rpc() -> bool:
	return is_inside_tree() and NetPeers.is_live(multiplayer)


func _can_rpc_host() -> bool:
	return _can_rpc() and multiplayer.get_unique_id() != 1


func _can_rpc_peer(peer_id: int) -> bool:
	return _can_rpc() and (peer_id in multiplayer.get_peers())
