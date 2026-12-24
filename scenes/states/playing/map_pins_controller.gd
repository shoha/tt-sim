class_name MapPinsController
extends Node

## 3D Floating Map Annotations & Numbered Room/Trap Pins for Play mode.
##
## Features:
##   - Categories: Room, Trap, Clue, Quest, Secret (optional number badge 1..999)
##   - Hard cap <= 128 pins (`TacticalSyncCodec.MAX_MAP_PINS`)
##   - Floats cleanly above terrain with tether stem, hover chip, and clickable detail card
##   - Persists alongside map state in `LevelData.map_pins`
##   - P2P synced with STRICT server/GM-side stripping of `gm_only` pins before Player
##     broadcast and on `late_joiner_connected` catch-up (Players never receive secret pins)

signal pins_changed(pins: Array[Dictionary])
signal placing_toggled(active: bool)
signal pin_selected(pin: Dictionary)
signal pin_edit_requested(pin: Dictionary)
signal pin_focus_requested(world_pos: Vector3)

const MAX_PINS: int = TacticalSyncCodec.MAX_MAP_PINS
const PIN_FLOAT_HEIGHT_M: float = 1.35
const PIN_RADIUS_PX: float = 13.0
const PIN_HOVER_RADIUS_PX: float = 15.0
const HIT_RADIUS_PX: float = 18.0
const CARD_WIDTH_PX: float = 296.0
const RAYCAST_LENGTH: float = 1000.0
const CLIENT_RELIABLE_MAX_PER_WINDOW: int = 8
const CLIENT_RELIABLE_WINDOW_S: float = 4.0

const CATEGORY_LABELS := {
	"room": "Room",
	"trap": "Trap",
	"clue": "Clue",
	"quest": "Quest",
	"secret": "Secret",
}
const CATEGORY_GLYPHS := {
	"room": "R",
	"trap": "!",
	"clue": "?",
	"quest": "★",
	"secret": "S",
}

var _camera: Camera3D = null
var _world_viewport: SubViewport = null
var _overlay_parent: Node = null
var _visibility_controller: VisibilityController = null
var _level_data: LevelData = null

## All stored pins (GM holds shared + gm_only; Players only ever hold shared pins).
var _pins: Array[Dictionary] = []
var _pin_seq: int = 0
var _pins_visible: bool = true
var _client_reliable_times: Dictionary = {}  # sender_id -> Array[float] timestamps (s)

## Placement mode state
var _placing: bool = false
var _draft: Dictionary = {
	"title": "",
	"body": "",
	"category": "room",
	"number": 1,
	"gm_only": false,
}
var _cursor_world: Vector3 = Vector3.INF
var _cursor_dirty: bool = false

## Hover & clicked detail card state
var _hovered_id: String = ""
var _selected_id: String = ""
var _needs_redraw: bool = false
var _last_view_key: Array = []

var _canvas_layer: CanvasLayer = null
var _draw_control: Control = null
var _detail_card: PanelContainer = null
var _card_header_label: Label = null
var _card_badge_label: Label = null
var _card_body_label: Label = null
var _card_author_label: Label = null
var _card_gm_toggle: Button = null
var _card_edit_btn: Button = null
var _card_delete_btn: Button = null


func _ready() -> void:
	set_process(false)
	process_priority = 1
	_connect_network_signals()


func _exit_tree() -> void:
	_disconnect_network_signals()
	if is_instance_valid(_canvas_layer):
		_canvas_layer.queue_free()
	_canvas_layer = null
	_draw_control = null
	_detail_card = null


## Initializes camera, SubViewport, and screen-space overlay parent.
func setup(cam: Camera3D, viewport: SubViewport, overlay_parent: Node) -> void:
	_camera = cam
	_world_viewport = viewport
	_overlay_parent = overlay_parent
	if overlay_parent != null and not is_instance_valid(_canvas_layer):
		var created: Dictionary = MapOverlayUtils.create_overlay(
			overlay_parent, Constants.LAYER_DRAG_RULER, _on_draw
		)
		_canvas_layer = created["canvas_layer"]
		_draw_control = created["draw_control"]


## Binds VisibilityController so GM Preview-as-Player hides `gm_only` pins consistently.
func set_visibility_controller(vc: VisibilityController) -> void:
	_visibility_controller = vc


## Loads persisted pins from `level_data` when a map finishes loading.
func on_map_loaded(level_data: LevelData) -> void:
	_level_data = level_data
	_pins.clear()
	_hovered_id = ""
	_selected_id = ""
	_hide_detail_card()
	if level_data != null and not level_data.map_pins.is_empty():
		var is_player_view := not NetworkManager.has_gm_access()
		for raw in level_data.map_pins:
			if _pins.size() >= MAX_PINS:
				break
			var normalized := _normalize_pin_dict(raw)
			if normalized.is_empty():
				continue
			if is_player_view and bool(normalized["gm_only"]):
				continue
			_pins.append(normalized)
	_sync_processing()
	_needs_redraw = true
	pins_changed.emit(get_visible_pins())


## Writes all pins back onto `level_data.map_pins` for local map persistence.
func sync_to_level_data(level_data: LevelData = null) -> void:
	var target := level_data if level_data != null else _level_data
	if target == null:
		return
	var serialized: Array[Dictionary] = []
	for p in _pins:
		var pos: Vector3 = p["position"]
		(
			serialized
			. append(
				{
					"id": String(p["id"]),
					"position": {"x": pos.x, "y": pos.y, "z": pos.z},
					"title": String(p["title"]),
					"body": String(p["body"]),
					"category": String(p["category"]),
					"number": int(p["number"]),
					"gm_only": bool(p["gm_only"]),
					"author_name": String(p["author_name"]),
				}
			)
		)
	target.map_pins = serialized


## Tears down map-bound pins cleanly on level unload.
func on_map_clearing() -> void:
	set_placing_mode(false)
	_pins.clear()
	_client_reliable_times.clear()
	_level_data = null
	_hovered_id = ""
	_selected_id = ""
	_hide_detail_card()
	set_process(false)
	if _draw_control != null:
		_draw_control.queue_redraw()
	pins_changed.emit([])


# ============================================================================
# Public API (Placement, CRUD, Visibility)
# ============================================================================


func is_placing() -> bool:
	return _placing


func set_placing_mode(active: bool) -> void:
	if _placing == active:
		return
	_placing = active
	_cursor_world = Vector3.INF
	if _placing:
		_hide_detail_card()
		(
			UIManager
			. set_tool_hints(
				[
					{"key": "Click", "action": "Drop pin"},
					{"key": "Esc", "action": "Done"},
				]
			)
		)
	else:
		UIManager.clear_tool_hints()
	_sync_processing()
	_needs_redraw = true
	placing_toggled.emit(_placing)


func cancel_placing() -> void:
	set_placing_mode(false)


## Sets the draft pin properties used when clicking on the map in placement mode.
func set_draft(title: String, body: String, category: String, number: int, gm_only: bool) -> void:
	var cat := category if TacticalSyncCodec.PIN_CATEGORIES.has(category) else "room"
	var allow_gm := gm_only and NetworkManager.has_gm_access()
	_draft = {
		"title": title.strip_edges().left(TacticalSyncCodec.MAX_PIN_TITLE_LEN),
		"body": body.strip_edges().left(TacticalSyncCodec.MAX_PIN_BODY_LEN),
		"category": cat,
		"number": clampi(number, 0, TacticalSyncCodec.MAX_PIN_NUMBER),
		"gm_only": allow_gm,
	}


func get_draft() -> Dictionary:
	return _draft.duplicate()


func set_pins_visible(shown: bool) -> void:
	if _pins_visible == shown:
		return
	_pins_visible = shown
	if not shown:
		_hide_detail_card()
	_needs_redraw = true
	if _draw_control != null:
		_draw_control.queue_redraw()


func are_pins_visible() -> bool:
	return _pins_visible


## True when local view must hide `gm_only` pins (non-GM client OR GM Preview-as-Player).
func is_player_perspective() -> bool:
	if not NetworkManager.has_gm_access():
		return true
	if _visibility_controller != null and is_instance_valid(_visibility_controller):
		return _visibility_controller.is_player_perspective()
	return false


## Adds or updates a pin. Enforces `<= 128` cap, coordinate/string caps, and strict
## GM-only broadcasting rules (Players NEVER receive `gm_only: true` pins).
func upsert_pin(pin_data: Dictionary, broadcast: bool = true) -> Dictionary:
	var normalized := _normalize_pin_dict(pin_data)
	if normalized.is_empty():
		return {}
	# Non-GM users can never create gm_only pins.
	if not NetworkManager.has_gm_access():
		normalized["gm_only"] = false
	var pid := String(normalized["id"])
	var idx := _find_pin_index(pid)
	if idx < 0 and _pins.size() >= MAX_PINS:
		UIManager.show_warning("Map pin limit reached (%d max)." % MAX_PINS)
		return {}

	var was_public := false
	if idx >= 0:
		was_public = not bool(_pins[idx].get("gm_only", false))
		_pins[idx] = normalized
	else:
		_pins.append(normalized)

	sync_to_level_data()
	_sync_processing()
	_needs_redraw = true
	if _selected_id == pid:
		_populate_detail_card(normalized)
	pins_changed.emit(get_visible_pins())

	if broadcast:
		_broadcast_pin_change(normalized, was_public)
	return normalized.duplicate(true)


## Convenience creator generating a fresh id and local author attribution.
func add_pin(
	world_pos: Vector3,
	title: String,
	body: String = "",
	category: String = "room",
	number: int = 0,
	gm_only: bool = false,
	broadcast: bool = true
) -> Dictionary:
	_pin_seq += 1
	var pid := "pin_%d_%d" % [Time.get_ticks_msec(), _pin_seq]
	return upsert_pin(
		{
			"id": pid,
			"position": world_pos,
			"title": title,
			"body": body,
			"category": category,
			"number": number,
			"gm_only": gm_only,
			"author_peer": _local_peer_id(),
			"author_name": NetworkManager.get_player_name(),
		},
		broadcast
	)


## Removes a pin by id. Returns true when removed.
func remove_pin(pin_id: String, broadcast: bool = true) -> bool:
	var idx := _find_pin_index(pin_id)
	if idx < 0:
		return false
	var removed := _pins[idx]
	_pins.remove_at(idx)
	if _selected_id == pin_id:
		_selected_id = ""
		_hide_detail_card()
	if _hovered_id == pin_id:
		_hovered_id = ""
	sync_to_level_data()
	_sync_processing()
	_needs_redraw = true
	pins_changed.emit(get_visible_pins())
	if broadcast:
		if NetworkManager.is_host():
			# Only notify clients if the pin was actually visible to Players.
			if not bool(removed.get("gm_only", false)):
				_send_pins_to_clients(TacticalSyncCodec.encode_pin_remove(pin_id))
		elif NetworkManager.is_client():
			_send_pins_to_host(TacticalSyncCodec.encode_pin_remove(pin_id))
	return true


## Clears every pin (GM only when networked).
func clear_pins(broadcast: bool = true) -> void:
	if _pins.is_empty():
		return
	if NetworkManager.is_networked() and not NetworkManager.has_gm_access() and broadcast:
		return
	_pins.clear()
	_hovered_id = ""
	_selected_id = ""
	_hide_detail_card()
	sync_to_level_data()
	_sync_processing()
	_needs_redraw = true
	pins_changed.emit([])
	if broadcast and NetworkManager.is_host():
		_send_pins_to_clients(TacticalSyncCodec.encode_pin_clear())


## Returns all pins stored locally (GM holds shared + gm_only).
func get_all_pins() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for p in _pins:
		out.append(p.duplicate(true))
	return out


## Returns pins visible to the local perspective (strictly excludes `gm_only` in Player view).
func get_visible_pins() -> Array[Dictionary]:
	var player_view := is_player_perspective()
	var out: Array[Dictionary] = []
	for p in _pins:
		if player_view and bool(p.get("gm_only", false)):
			continue
		out.append(p.duplicate(true))
	return out


func pin_count() -> int:
	return _pins.size()


## Returns the exact wire snapshot sent to Players (strictly strips all `gm_only` pins).
func encode_sync_snapshot_for_players() -> PackedByteArray:
	return TacticalSyncCodec.encode_pins_snapshot_for_players(_pins)


## Returns the ThemeColors token for a pin category (zero raw Color literals).
static func category_color(category: String) -> Color:
	match category:
		"trap":
			return ThemeColors.REFUSAL_RED
		"clue":
			return ThemeColors.SUNFLOWER
		"quest":
			return ThemeColors.PINE
		"secret":
			return ThemeColors.PERSIMMON
		_:
			return ThemeColors.LAKE


# ============================================================================
# Input Handling (Placing Mode & Clicking / Hovering Pins on the Board)
# ============================================================================


## Handles modal placement input while `is_placing()` is true. Returns true when consumed.
func handle_placing_input(event: InputEvent) -> bool:
	if not _placing:
		return false
	if event is InputEventKey and event.pressed and not event.echo:
		if (event as InputEventKey).keycode == KEY_ESCAPE:
			set_placing_mode(false)
			return true
		return false
	if event is InputEventMouseMotion:
		_cursor_dirty = true
		return false
	if event is InputEventMouseButton and event.pressed:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_RIGHT:
			set_placing_mode(false)
			return true
		if mb.button_index == MOUSE_BUTTON_LEFT:
			var hit := _raycast_ground()
			if hit == Vector3.INF:
				return false
			_place_draft_pin_at(hit)
			return true
	return false


func _place_draft_pin_at(hit: Vector3) -> Dictionary:
	var raw_title := String(_draft.get("title", ""))
	var title := raw_title.strip_edges()
	var cat := String(_draft.get("category", "room"))
	var num := int(_draft.get("number", 0))
	var body := String(_draft.get("body", ""))
	var gm_only := bool(_draft.get("gm_only", false))
	if title.is_empty():
		title = (
			"%s %d" % [String(CATEGORY_LABELS.get(cat, "Pin")), num]
			if num > 0
			else String(CATEGORY_LABELS.get(cat, "Pin"))
		)
	# Advance draft BEFORE add_pin() emits pins_changed so MapPinsPane immediately
	# displays the incremented number and cleared title without a 1-click lag.
	var prev_draft := _draft.duplicate()
	if num > 0 and num < TacticalSyncCodec.MAX_PIN_NUMBER:
		_draft["number"] = num + 1
	_draft["title"] = ""
	var added := add_pin(hit, title, body, cat, num, gm_only, true)
	if added.is_empty():
		_draft = prev_draft
	else:
		AudioManager.play(&"tick")
	return added


## Handles hover and left-click selection of floating 3D pins during normal play.
## Returns true only if a left-click hit a pinhead and opened its detail card.
func handle_board_input(event: InputEvent, over_gui: bool) -> bool:
	if not _pins_visible or _pins.is_empty():
		return false
	if event is InputEventMouseMotion:
		if over_gui:
			if _hovered_id != "":
				_hovered_id = ""
				_needs_redraw = true
			return false
		var hit_id := _hit_test_pin((event as InputEventMouseMotion).position)
		if hit_id != _hovered_id:
			_hovered_id = hit_id
			_needs_redraw = true
		return false
	if event is InputEventMouseButton and event.pressed and not over_gui:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT and not mb.alt_pressed:
			var hit_id := _hit_test_pin(mb.position)
			if hit_id != "":
				select_pin(hit_id)
				return true
			if _detail_card != null and _detail_card.visible:
				_selected_id = ""
				_hide_detail_card()
	return false


## Selects `pin_id` and displays its floating detail card.
func select_pin(pin_id: String) -> void:
	var idx := _find_pin_index(pin_id)
	if idx < 0:
		return
	var pin := _pins[idx]
	if is_player_perspective() and bool(pin.get("gm_only", false)):
		return
	_selected_id = pin_id
	if _detail_card == null and _canvas_layer != null:
		_create_detail_card()
	_populate_detail_card(pin)
	_position_detail_card(pin)
	if _detail_card != null:
		_detail_card.visible = true
	_needs_redraw = true
	pin_selected.emit(pin.duplicate(true))


# ============================================================================
# P2P Sync (Strict GM-Side `gm_only` Stripping & Validation)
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


func _on_player_left(peer_id: int, _info: Dictionary) -> void:
	_client_reliable_times.erase(peer_id)


func _on_late_joiner_connected(peer_id: int) -> void:
	if not NetworkManager.is_host() or not NetworkManager.is_networked():
		return
	var bytes := encode_sync_snapshot_for_players()
	if not bytes.is_empty() and _can_rpc_peer(peer_id):
		_rpc_receive_pins.rpc_id(peer_id, bytes)


func _broadcast_pin_change(pin: Dictionary, was_public: bool) -> void:
	if not NetworkManager.is_networked():
		return
	if NetworkManager.is_host():
		if bool(pin.get("gm_only", false)):
			# Secret/GM-only pin: NEVER send to Players; if it was previously shared, remove it!
			if was_public:
				_send_pins_to_clients(TacticalSyncCodec.encode_pin_remove(String(pin["id"])))
		else:
			_send_pins_to_clients(TacticalSyncCodec.encode_pin_upsert_for_players(pin))
	elif NetworkManager.is_client():
		_send_pins_to_host(TacticalSyncCodec.encode_client_pin_upsert(pin))


## Client-side application of an untrusted pin sync packet from the Host.
func receive_sync_bytes(bytes: PackedByteArray) -> bool:
	var decoded := TacticalSyncCodec.decode_pins(bytes)
	if String(decoded.get("problem", "")) != "":
		push_warning("MapPinsController: refused pins packet: %s" % decoded["problem"])
		return false
	var kind := int(decoded["kind"])
	var data: Dictionary = decoded["data"]
	match kind:
		TacticalSyncCodec.MapPinKind.UPSERT:
			var p: Dictionary = data["pin"]
			# Defense in depth: clients never accept gm_only pins even if misrouted.
			if not NetworkManager.has_gm_access() and bool(p.get("gm_only", false)):
				return false
			return not upsert_pin(p, false).is_empty()
		TacticalSyncCodec.MapPinKind.REMOVE:
			remove_pin(String(data["id"]), false)
			return true
		TacticalSyncCodec.MapPinKind.CLEAR:
			clear_pins(false)
			return true
		TacticalSyncCodec.MapPinKind.SNAPSHOT:
			_pins.clear()
			_hovered_id = ""
			_selected_id = ""
			_hide_detail_card()
			for raw_p: Dictionary in data["pins"]:
				if not NetworkManager.has_gm_access() and bool(raw_p.get("gm_only", false)):
					continue
				if _pins.size() >= MAX_PINS:
					break
				_pins.append(raw_p.duplicate(true))
			_sync_processing()
			_needs_redraw = true
			pins_changed.emit(get_visible_pins())
			return true
	return false


## Host-side validation, authorization, and relay for an untrusted client pin packet.
## Players may add/edit/remove their own shared (`gm_only = false`) pins, but can NEVER
## create `gm_only` pins, overwrite/delete a `gm_only` pin, or clear all pins.
func receive_client_sync_bytes(
	sender_id: int, bytes: PackedByteArray, now_override_s: float = -1.0
) -> bool:
	if not NetworkManager.is_host():
		return false
	var decoded := TacticalSyncCodec.decode_pins(bytes)
	if String(decoded.get("problem", "")) != "":
		push_warning(
			(
				"MapPinsController: refused client pins packet from %d: %s"
				% [sender_id, decoded["problem"]]
			)
		)
		return false
	var now_s := now_override_s if now_override_s >= 0.0 else Time.get_ticks_msec() / 1000.0
	var kind := int(decoded["kind"])
	var data: Dictionary = decoded["data"]
	match kind:
		TacticalSyncCodec.MapPinKind.UPSERT:
			if not _check_client_reliable_rate(sender_id, now_s):
				return false
			var p: Dictionary = (data["pin"] as Dictionary).duplicate(true)
			# Strictly refuse any forged gm_only=true packet from a non-GM client instead of
			# silently downgrading and broadcasting it to all players.
			if bool(p.get("gm_only", false)):
				return false
			var pid := String(p["id"])
			var existing_idx := _find_pin_index(pid)
			if existing_idx >= 0:
				var existing := _pins[existing_idx]
				if bool(existing.get("gm_only", false)):
					return false
				if int(existing.get("author_peer", 0)) != sender_id:
					return false
			elif _pins.size() >= MAX_PINS:
				return false
			p["gm_only"] = false
			p["author_peer"] = sender_id
			p["author_name"] = _peer_display_name(sender_id)
			var saved := upsert_pin(p, false)
			if saved.is_empty():
				return false
			_send_pins_to_clients(TacticalSyncCodec.encode_pin_upsert_for_players(saved))
			return true
		TacticalSyncCodec.MapPinKind.REMOVE:
			if not _check_client_reliable_rate(sender_id, now_s):
				return false
			var pid := String(data["id"])
			var idx := _find_pin_index(pid)
			if idx < 0:
				return false
			var existing := _pins[idx]
			if bool(existing.get("gm_only", false)):
				return false
			if int(existing.get("author_peer", 0)) != sender_id:
				return false
			remove_pin(pid, true)
			return true
		TacticalSyncCodec.MapPinKind.CLEAR, TacticalSyncCodec.MapPinKind.SNAPSHOT:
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


func _send_pins_to_clients(bytes: PackedByteArray) -> void:
	if bytes.is_empty() or not NetworkManager.is_host() or not _can_rpc():
		return
	_rpc_receive_pins.rpc(bytes)


func _send_pins_to_host(bytes: PackedByteArray) -> void:
	if bytes.is_empty() or not NetworkManager.is_client() or not _can_rpc_host():
		return
	_rpc_client_pins.rpc_id(1, bytes)


@rpc("authority", "reliable")
func _rpc_receive_pins(bytes: PackedByteArray) -> void:
	if not NetworkManager.is_host():
		receive_sync_bytes(bytes)


@rpc("any_peer", "reliable")
func _rpc_client_pins(bytes: PackedByteArray) -> void:
	var sender_id := multiplayer.get_remote_sender_id()
	if NetworkManager.get_players().has(sender_id):
		receive_client_sync_bytes(sender_id, bytes)


# ============================================================================
# Per-Frame Drawing & Hover / Detail Card
# ============================================================================


func _sync_processing() -> void:
	var active := _placing or not _pins.is_empty()
	set_process(active)


func _process(_delta: float) -> void:
	if _camera != null:
		var key := CameraRig.view_key(_camera)
		if key != _last_view_key:
			_last_view_key = key
			_needs_redraw = true
	if _cursor_dirty and _placing:
		_cursor_dirty = false
		_cursor_world = _raycast_ground()
		_needs_redraw = true
	if _needs_redraw:
		_needs_redraw = false
		if _draw_control != null:
			_draw_control.queue_redraw()
		if _detail_card != null and _detail_card.visible and _selected_id != "":
			var idx := _find_pin_index(_selected_id)
			if idx >= 0:
				_position_detail_card(_pins[idx])


func _on_draw() -> void:
	if _camera == null or _draw_control == null:
		return
	if _pins_visible:
		var visible_pins := get_visible_pins()
		for p in visible_pins:
			var pid := String(p["id"])
			_draw_pin(p, pid == _hovered_id or pid == _selected_id, false)
		if _hovered_id != "" and _hovered_id != _selected_id:
			var idx := _find_pin_index(_hovered_id)
			if idx >= 0:
				_draw_hover_chip(_pins[idx])
	if _placing and _cursor_world != Vector3.INF:
		var preview := _draft.duplicate()
		preview["position"] = _cursor_world
		_draw_pin(preview, true, true)


func _draw_pin(pin: Dictionary, highlighted: bool, is_preview: bool) -> void:
	var ground: Vector3 = pin["position"]
	var top := ground + Vector3.UP * PIN_FLOAT_HEIGHT_M
	var base_sp: Variant = CameraRig.screen_of(_camera, ground)
	var head_sp: Variant = CameraRig.screen_of(_camera, top)
	if head_sp == null:
		return
	var hp := head_sp as Vector2
	var alpha := 0.65 if is_preview else 1.0
	var fill_col := AoeTemplate.with_alpha(
		category_color(String(pin.get("category", "room"))), alpha
	)
	var ink_col := AoeTemplate.with_alpha(ThemeColors.INK, alpha)
	var paper_col := AoeTemplate.with_alpha(ThemeColors.PAPER, alpha)

	if base_sp != null:
		var bp := base_sp as Vector2
		_draw_control.draw_circle(bp, 3.5, AoeTemplate.with_alpha(ThemeColors.INK, alpha * 0.65))
		_draw_control.draw_line(bp, hp, ink_col, 3.5, true)
		_draw_control.draw_line(bp, hp, paper_col, 1.5, true)

	var r := PIN_HOVER_RADIUS_PX if highlighted else PIN_RADIUS_PX
	if bool(pin.get("gm_only", false)):
		_draw_control.draw_arc(hp, r + 5.0, 0.0, TAU, 20, ink_col, 2.0, true)
	_draw_control.draw_circle(hp, r + 2.5, ink_col)
	_draw_control.draw_circle(hp, r + 1.0, paper_col)
	_draw_control.draw_circle(hp, r - 1.0, fill_col)

	var num := int(pin.get("number", 0))
	var glyph := (
		str(num)
		if num > 0
		else String(CATEGORY_GLYPHS.get(String(pin.get("category", "room")), "P"))
	)
	var font := _draw_control.get_theme_font(&"font", &"Caption")
	var fsize := _draw_control.get_theme_font_size(&"font_size", &"Caption")
	var tsize := font.get_string_size(glyph, HORIZONTAL_ALIGNMENT_CENTER, -1, fsize)
	var text_col := ink_col if String(pin.get("category", "room")) == "clue" else paper_col
	var baseline := hp + Vector2(-tsize.x * 0.5, font.get_ascent(fsize) * 0.36)
	_draw_control.draw_string(font, baseline, glyph, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, text_col)


func _draw_hover_chip(pin: Dictionary) -> void:
	var top: Vector3 = (pin["position"] as Vector3) + Vector3.UP * PIN_FLOAT_HEIGHT_M
	var sp: Variant = CameraRig.screen_of(_camera, top)
	if sp == null:
		return
	var num := int(pin.get("number", 0))
	var title := String(pin.get("title", "")).strip_edges()
	var cat_lbl := String(CATEGORY_LABELS.get(String(pin.get("category", "room")), "Pin"))
	var prefix := "#%d · " % num if num > 0 else ""
	var gm_tag := " [GM]" if bool(pin.get("gm_only", false)) else ""
	var text := "%s%s (%s)%s" % [prefix, title if title != "" else cat_lbl, cat_lbl, gm_tag]
	var sz := MapOverlayUtils.chip_size(_draw_control, text)
	var at := (sp as Vector2) + Vector2(-sz.x * 0.5, -sz.y - 22.0)
	at.x = clampf(at.x, 8.0, maxf(8.0, _draw_control.size.x - sz.x - 8.0))
	at.y = clampf(at.y, 8.0, maxf(8.0, _draw_control.size.y - sz.y - 8.0))
	MapOverlayUtils.draw_chip(_draw_control, at, text)


func _hit_test_pin(screen_pos: Vector2) -> String:
	if _camera == null:
		return ""
	var best_id := ""
	var best_d := HIT_RADIUS_PX
	for p in get_visible_pins():
		var top: Vector3 = (p["position"] as Vector3) + Vector3.UP * PIN_FLOAT_HEIGHT_M
		var sp: Variant = CameraRig.screen_of(_camera, top)
		if sp == null:
			continue
		var d := (sp as Vector2).distance_to(screen_pos)
		if d <= best_d:
			best_d = d
			best_id = String(p["id"])
	return best_id


func _create_detail_card() -> void:
	_detail_card = PanelContainer.new()
	_detail_card.name = "MapPinDetailCard"
	_detail_card.theme = ThemeColors.glass_theme()
	_detail_card.theme_type_variation = &"PlayCard"
	_detail_card.custom_minimum_size = Vector2(CARD_WIDTH_PX, 0.0)
	_detail_card.visible = false
	_canvas_layer.add_child(_detail_card)

	var margin := MarginContainer.new()
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.theme_type_variation = &"DrawerMarginRoomy"
	_detail_card.add_child(margin)

	var box := VBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.theme_type_variation = &"BoxContainerSnug"
	margin.add_child(box)

	_card_header_label = Label.new()
	_card_header_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_card_header_label)

	_card_badge_label = Label.new()
	_card_badge_label.theme_type_variation = &"Caption"
	box.add_child(_card_badge_label)

	_card_body_label = Label.new()
	_card_body_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_card_body_label.custom_minimum_size = Vector2(1.0, 0.0)
	box.add_child(_card_body_label)

	_card_author_label = Label.new()
	_card_author_label.theme_type_variation = &"Caption"
	box.add_child(_card_author_label)

	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.theme_type_variation = &"BoxContainerSnug"
	box.add_child(row)

	var focus_btn := Button.new()
	focus_btn.text = "Focus"
	focus_btn.theme_type_variation = &"Secondary"
	focus_btn.pressed.connect(
		func() -> void:
			var idx := _find_pin_index(_selected_id)
			if idx >= 0:
				pin_focus_requested.emit(_pins[idx]["position"] as Vector3)
	)
	row.add_child(focus_btn)

	_card_gm_toggle = Button.new()
	_card_gm_toggle.text = "Reveal"
	_card_gm_toggle.theme_type_variation = &"Secondary"
	_card_gm_toggle.pressed.connect(_on_toggle_selected_gm_only)
	row.add_child(_card_gm_toggle)

	_card_edit_btn = Button.new()
	_card_edit_btn.text = "Edit"
	_card_edit_btn.theme_type_variation = &"Secondary"
	_card_edit_btn.pressed.connect(
		func() -> void:
			var idx := _find_pin_index(_selected_id)
			if idx >= 0:
				pin_edit_requested.emit(_pins[idx].duplicate(true))
	)
	row.add_child(_card_edit_btn)

	_card_delete_btn = Button.new()
	_card_delete_btn.text = "Delete"
	_card_delete_btn.theme_type_variation = &"Secondary"
	_card_delete_btn.pressed.connect(
		func() -> void:
			if _selected_id != "":
				remove_pin(_selected_id, true)
	)
	row.add_child(_card_delete_btn)

	var close_btn := Button.new()
	close_btn.text = "Close"
	close_btn.theme_type_variation = &"Secondary"
	close_btn.pressed.connect(_hide_detail_card)
	row.add_child(close_btn)


func _populate_detail_card(pin: Dictionary) -> void:
	if _detail_card == null:
		return
	var num := int(pin.get("number", 0))
	var title := String(pin.get("title", "")).strip_edges()
	var cat := String(pin.get("category", "room"))
	var cat_lbl := String(CATEGORY_LABELS.get(cat, "Pin"))
	var prefix := "#%d · " % num if num > 0 else ""
	_card_header_label.text = "%s%s" % [prefix, title if title != "" else cat_lbl]
	var gm_only := bool(pin.get("gm_only", false))
	_card_badge_label.text = "%s%s" % [cat_lbl, " · GM only" if gm_only else " · Shared"]
	var body := String(pin.get("body", "")).strip_edges()
	_card_body_label.text = body
	_card_body_label.visible = body != ""
	var author := String(pin.get("author_name", "")).strip_edges()
	_card_author_label.text = "Added by %s" % author if author != "" else ""
	_card_author_label.visible = author != ""

	var is_gm := NetworkManager.has_gm_access()
	var is_owner := int(pin.get("author_peer", 0)) == _local_peer_id()
	_card_gm_toggle.visible = is_gm
	_card_gm_toggle.text = "Reveal" if gm_only else "GM Only"
	_card_edit_btn.visible = is_gm or is_owner
	_card_delete_btn.visible = is_gm or is_owner


func _position_detail_card(pin: Dictionary) -> void:
	if _detail_card == null or _camera == null or _draw_control == null:
		return
	var top: Vector3 = (pin["position"] as Vector3) + Vector3.UP * PIN_FLOAT_HEIGHT_M
	var sp: Variant = CameraRig.screen_of(_camera, top)
	if sp == null:
		_detail_card.visible = false
		return
	var sz := _detail_card.get_combined_minimum_size()
	var pos := (sp as Vector2) + Vector2(22.0, -sz.y * 0.5)
	pos.x = clampf(pos.x, 16.0, maxf(16.0, _draw_control.size.x - sz.x - 16.0))
	pos.y = clampf(pos.y, 16.0, maxf(16.0, _draw_control.size.y - sz.y - 16.0))
	_detail_card.position = pos


func _hide_detail_card() -> void:
	if _detail_card != null:
		_detail_card.visible = false


func _on_toggle_selected_gm_only() -> void:
	if not NetworkManager.has_gm_access() or _selected_id == "":
		return
	var idx := _find_pin_index(_selected_id)
	if idx < 0:
		return
	var updated := _pins[idx].duplicate(true)
	updated["gm_only"] = not bool(updated.get("gm_only", false))
	upsert_pin(updated, true)


# ============================================================================
# Helpers
# ============================================================================


func _normalize_pin_dict(raw: Dictionary) -> Dictionary:
	var pid := String(raw.get("id", "")).strip_edges().left(TacticalSyncCodec.MAX_PIN_ID_LEN)
	if pid.is_empty():
		return {}
	var pos_v: Variant = raw.get("position", null)
	var pos := Vector3.ZERO
	if pos_v is Vector3:
		pos = pos_v as Vector3
		if not (is_finite(pos.x) and is_finite(pos.y) and is_finite(pos.z)):
			return {}
	elif pos_v is Dictionary:
		var pd := pos_v as Dictionary
		var xv: Variant = pd.get("x", null)
		var yv: Variant = pd.get("y", null)
		var zv: Variant = pd.get("z", null)
		if not (
			(xv is float or xv is int) and (yv is float or yv is int) and (zv is float or zv is int)
		):
			return {}
		pos = Vector3(float(xv), float(yv), float(zv))
		if not (is_finite(pos.x) and is_finite(pos.y) and is_finite(pos.z)):
			return {}
	else:
		return {}
	if (
		absf(pos.x) > TacticalSyncCodec.MAX_COORD_M
		or absf(pos.y) > TacticalSyncCodec.MAX_COORD_M
		or absf(pos.z) > TacticalSyncCodec.MAX_COORD_M
	):
		return {}
	var cat := String(raw.get("category", "room"))
	if not TacticalSyncCodec.PIN_CATEGORIES.has(cat):
		cat = "room"
	return {
		"id": pid,
		"position": pos,
		"title":
		String(raw.get("title", "")).replace("\r", " ").replace("\n", " ").strip_edges().left(
			TacticalSyncCodec.MAX_PIN_TITLE_LEN
		),
		"body":
		String(raw.get("body", "")).replace("\r\n", "\n").replace("\r", "\n").strip_edges().left(
			TacticalSyncCodec.MAX_PIN_BODY_LEN
		),
		"category": cat,
		"number": clampi(int(raw.get("number", 0)), 0, TacticalSyncCodec.MAX_PIN_NUMBER),
		"gm_only": bool(raw.get("gm_only", false)),
		"author_peer": maxi(0, int(raw.get("author_peer", 0))),
		"author_name":
		String(raw.get("author_name", "")).strip_edges().left(
			TacticalSyncCodec.MAX_SENDER_NAME_LEN
		),
	}


func _find_pin_index(pin_id: String) -> int:
	for i in _pins.size():
		if String(_pins[i].get("id", "")) == pin_id:
			return i
	return -1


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


func _can_rpc() -> bool:
	return is_inside_tree() and NetPeers.is_live(multiplayer)


func _can_rpc_host() -> bool:
	return _can_rpc() and multiplayer.get_unique_id() != 1


func _can_rpc_peer(peer_id: int) -> bool:
	return _can_rpc() and (peer_id in multiplayer.get_peers())
