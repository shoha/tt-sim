extends Node

## Validation bridge for AI agent self-evaluation.
## Listens on TCP localhost and accepts commands for screenshot capture,
## game state queries, and input injection.
## Only activates when launched with: godot --path . -- --validation-bridge
## Not an autoload itself: autoloads/validation_bridge_loader.gd adds it on that flag, so
## release exports, which exclude this folder, start without it.
##
## The script names no game class (TokenState, CameraController, DrawerContainer) as a type:
## loading it compiles the script graph of every class it names, and naming CameraController and
## DrawerContainer held the loader for 5.3 s of a 12 s start (measured windowed, port open at
## 11.8 s against 5.0 s without them). Values from the game are read untyped and drawers are
## recognised by their script's global name.

const PORT: int = 7777
const HOST: String = "127.0.0.1"
const SCENE_TREE_MAX_DEPTH: int = 3
const SCENE_TREE_MAX_CHILDREN: int = 20
## Frames a step_until will advance before giving up, when the caller does not say.
const STEP_UNTIL_DEFAULT_MAX_FRAMES: int = 300

var _server: TCPServer = null
var _client: StreamPeerTCP = null
var _buffer: String = ""
var _processing: bool = false
var _active: bool = false
var _frozen: bool = false
var _prefreeze_time_scale: float = 1.0


func _ready() -> void:
	if not "--validation-bridge" in OS.get_cmdline_user_args():
		return
	# Keep polling while the SceneTree is paused. Entering the pause overlay sets
	# get_tree().paused = true (scenes/root.gd), which stops _process on every node using
	# the default inherited process mode -- including this one. The bridge would then stop
	# servicing its socket for as long as the game was paused, so every command after an
	# Escape keypress timed out and the bridge looked hung. That made the entire pause menu,
	# and the settings screen behind it, untestable through this harness.
	process_mode = Node.PROCESS_MODE_ALWAYS
	_active = true
	_server = TCPServer.new()
	var err := _server.listen(PORT, HOST)
	if err != OK:
		push_error(
			"ValidationBridge: Failed to listen on %s:%d: %s" % [HOST, PORT, error_string(err)]
		)
		return
	print("ValidationBridge: Listening on %s:%d" % [HOST, PORT])


func _process(_delta: float) -> void:
	if not _active or _processing:
		return
	_poll_server()


# ---------------------------------------------------------------------------
# TCP server
# ---------------------------------------------------------------------------


func _poll_server() -> void:
	if _server.is_connection_available():
		var new_client := _server.take_connection()
		if _client != null:
			_client.disconnect_from_host()
			_resume_after_client_loss()
		_client = new_client
		_buffer = ""
		print("ValidationBridge: Client connected")

	if _client == null:
		return

	_client.poll()
	if _client.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		_client = null
		_buffer = ""
		_resume_after_client_loss()
		return

	var available := _client.get_available_bytes()
	if available <= 0:
		return

	var result := _client.get_data(available)
	if result[0] != OK:
		return

	_buffer += (result[1] as PackedByteArray).get_string_from_utf8()
	_try_process_command()


## Lifts a freeze that the departing client left behind.
##
## Engine.time_scale = 0.0 outlives the connection that set it. Without this, an agent that crashed,
## timed out, or simply exited between "freeze" and "resume" leaves the game stopped for good:
## physics never ticks again, and the next agent to connect sees a world where nothing moves and
## no command explains why. Scoping the freeze to the session that asked for it is the
## only state the bridge can safely assume a disconnected client no longer wants. The print is
## deliberate -- a silent time-scale change is exactly the kind of invisible state that made this
## worth fixing.
func _resume_after_client_loss() -> void:
	if not _frozen:
		return
	Engine.time_scale = _prefreeze_time_scale
	_frozen = false
	print(
		"ValidationBridge: Client lost while frozen; time resumed at scale %s" % Engine.time_scale
	)


func _try_process_command() -> void:
	var newline_idx := _buffer.find("\n")
	if newline_idx == -1:
		return

	var line := _buffer.substr(0, newline_idx)
	_buffer = _buffer.substr(newline_idx + 1)

	var json := JSON.new()
	if json.parse(line) != OK:
		_send_response({"ok": false, "error": "Invalid JSON: %s" % json.get_error_message()})
		return

	var cmd: Dictionary = json.data
	_processing = true
	# _handle_command is async but called without await intentionally.
	# The coroutine starts, suspends at its first await, and resumes on a later frame.
	# The _processing flag (checked in _process) prevents re-entry while the command
	# is in flight. _handle_command sets _processing = false when it completes.
	_handle_command(cmd)


func _handle_command(cmd: Dictionary) -> void:
	var response: Dictionary
	match cmd.get("cmd", ""):
		"screenshot":
			await RenderingServer.frame_post_draw
			response = _cmd_screenshot(cmd)
		"type":
			response = await _cmd_type(cmd)
		"state":
			response = _cmd_state()
		"input":
			response = await _cmd_input(cmd)
		"wait":
			response = await _cmd_wait(cmd)
		"freeze":
			response = _cmd_freeze()
		"resume":
			response = _cmd_resume()
		"step":
			response = await _cmd_step(cmd)
		"eval":
			response = _cmd_eval(cmd)
		"step_until":
			response = await _cmd_step_until(cmd)
		"controls":
			response = _cmd_controls(cmd)
		_:
			response = {"ok": false, "error": "Unknown command: %s" % cmd.get("cmd", "")}
	_send_response(response)
	_processing = false


func _send_response(response: Dictionary) -> void:
	if _client == null or _client.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		return
	var json_str := JSON.stringify(response) + "\n"
	_client.put_data(json_str.to_utf8_buffer())


# ---------------------------------------------------------------------------
# Screenshot
# ---------------------------------------------------------------------------


## Without `path` the PNG comes back base64 in the reply. With an absolute `path` inside the user
## data folder or the OS temp folder (BridgeTyping.screenshot_path_error is the policy) the PNG is
## written there and the reply carries only the path, size and byte count, so a look loop can read
## downscaled copies or probe pixels without paying image tokens for each capture.
func _cmd_screenshot(cmd: Dictionary = {}) -> Dictionary:
	var out_path: String = str(cmd.get("path", ""))
	if cmd.has("path"):
		var reason := BridgeTyping.screenshot_path_error(
			out_path, BridgeTyping.default_roots(), OS.get_name() == "Windows"
		)
		if not reason.is_empty():
			return {"ok": false, "error": "Screenshot path rejected: %s" % reason}
	var image := get_viewport().get_texture().get_image()
	if image == null:
		return {"ok": false, "error": "Failed to capture viewport"}
	if cmd.has("path"):
		var norm := BridgeTyping.normalize_path(out_path)
		DirAccess.make_dir_recursive_absolute(norm.get_base_dir())
		var err := image.save_png(norm)
		if err != OK:
			return {"ok": false, "error": "Could not write %s (%s)" % [norm, error_string(err)]}
		var written := FileAccess.open(norm, FileAccess.READ)
		var size := written.get_length() if written != null else 0
		return {
			"ok": true,
			"path": norm,
			"width": image.get_width(),
			"height": image.get_height(),
			"bytes": size,
		}
	var png_buffer := image.save_png_to_buffer()
	var base64_str := Marshalls.raw_to_base64(png_buffer)
	return {
		"ok": true,
		"width": image.get_width(),
		"height": image.get_height(),
		"png_base64": base64_str,
	}


# ---------------------------------------------------------------------------
# State snapshot
# ---------------------------------------------------------------------------


## Reports `frozen` and `time_scale` alongside the world state so a connecting agent can tell a
## stopped clock from a broken game. A frozen world looks identical to a hung one from the outside:
## tokens never move and every step_until runs to its frame cap. Naming the freeze in the snapshot
## every agent already takes first is what makes that diagnosable without knowing to ask.
func _cmd_state() -> Dictionary:
	return {
		"ok": true,
		"frozen": _frozen,
		"time_scale": Engine.time_scale,
		"app_state": _get_app_state(),
		"tokens": _get_tokens(),
		"ui": _get_ui_state(),
		"camera": _get_camera_state(),
		"viewport": _get_viewport_state(),
		"scene_tree": _get_scene_tree(get_tree().current_scene, 0, SCENE_TREE_MAX_DEPTH),
	}


## Window and viewport geometry, plus which Control the GUI currently considers hovered.
##
## Reported because `window/stretch/aspect="expand"` makes the viewport size depend on the
## window's aspect ratio, so viewport coordinates and window pixels are NOT interchangeable
## unless the two happen to agree. Every performance measurement and every injected click
## depends on knowing which space it is working in, and not reporting it has now caused a
## wrong conclusion in three separate sessions. `hovered_control` is the ground truth for
## whether an injected click actually landed on the Control the caller aimed at.
func _get_viewport_state() -> Dictionary:
	var viewport := get_viewport()
	var visible_size := viewport.get_visible_rect().size
	var hovered := viewport.gui_get_hovered_control()
	return {
		"window_size": [get_window().size.x, get_window().size.y],
		"viewport_size": [int(visible_size.x), int(visible_size.y)],
		"mouse_position": [viewport.get_mouse_position().x, viewport.get_mouse_position().y],
		"hovered_control": hovered.get_path() if hovered != null else "",
	}


func _get_app_state() -> String:
	var root_scene := get_tree().current_scene
	if root_scene == null or not root_scene.has_method("get_current_state"):
		return "UNKNOWN"
	var state_value: int = root_scene.get_current_state()
	# Root.State values; 2 is retired (was LOBBY_CLIENT, before ROOM replaced both lobbies), and so
	# is 6 (WARMING_UP: the first-launch warm-up runs behind the title since 2026-11-09).
	var state_names := ["TITLE_SCREEN", "ROOM", "", "PLAYING", "PAUSED", "AUTHORING"]
	if state_value >= 0 and state_value < state_names.size() and state_names[state_value] != "":
		return state_names[state_value]
	return "UNKNOWN(%d)" % state_value


func _get_tokens() -> Array:
	var tokens := []
	for network_id: String in GameState.get_all_token_states():
		var ts = GameState.get_token_state(network_id)
		if ts == null:
			continue
		(
			tokens
			. append(
				{
					"network_id": network_id,
					"name": ts.token_name,
					"position": _vec3_to_dict(ts.position),
					"rotation": _vec3_to_dict(ts.rotation),
					"visible": ts.is_visible_to_players,
					"health": ts.current_health,
					"max_health": ts.max_health,
					"alive": ts.is_alive,
				}
			)
		)
	return tokens


func _get_ui_state() -> Dictionary:
	var result := {}
	var root_scene := get_tree().current_scene
	if root_scene == null:
		return result

	for node in _find_drawers(root_scene):
		result[str(node.name)] = {"open": node.is_open}

	var pause_overlay := root_scene.find_child("PauseOverlay", true, false)
	if pause_overlay:
		result["PauseOverlay"] = {"visible": pause_overlay.visible}

	return result


func _find_drawers(node: Node) -> Array[Node]:
	var found: Array[Node] = []
	_find_drawers_recursive(node, found)
	return found


func _find_drawers_recursive(node: Node, found: Array[Node]) -> void:
	if node.get_script() != null and node.get_script().get_global_name() == &"DrawerContainer":
		found.append(node)
	for child in node.get_children():
		_find_drawers_recursive(child, found)


func _get_camera_state() -> Dictionary:
	var root_scene := get_tree().current_scene
	if root_scene == null:
		return {}
	var game_map := root_scene.find_child("GameMap", true, false)
	if game_map == null:
		return {}
	var camera: Camera3D = game_map.get("camera_node")
	var holder: Node3D = game_map.get("cameraholder_node")
	if camera == null:
		return {}
	var pos: Vector3 = holder.global_position if holder else camera.global_position
	var state := {
		"position": _vec3_to_dict(pos),
		"zoom": camera.size if camera.projection == Camera3D.PROJECTION_ORTHOGONAL else 0.0,
		"view_mode": "orbit",
		"yaw": 0.0,
		"pitch": 0.0,
		"fov": 0.0,
	}
	# The active view mode, the yaw and pitch scalars and the lens (0 for an orthographic view);
	# "zoom" is the Camera3D's size for an orthographic view and 0 under a perspective one, where
	# the size is stale and "fov" is the zoom.
	var controller = game_map.call("get_camera_controller")
	if controller != null:
		var mode = controller.view_mode()
		state["view_mode"] = String(mode.mode_name())
		state["yaw"] = controller.current_yaw()
		state["pitch"] = controller.current_pitch()
		state["fov"] = mode.fov_deg()
	return state


func _get_scene_tree(node: Node, depth: int, max_depth: int) -> Dictionary:
	if node == null:
		return {}
	var result := {
		"name": str(node.name),
		"type": node.get_class(),
	}
	if depth < max_depth:
		var children := []
		var child_nodes := node.get_children()
		var limit := mini(child_nodes.size(), SCENE_TREE_MAX_CHILDREN)
		for i in range(limit):
			children.append(_get_scene_tree(child_nodes[i], depth + 1, max_depth))
		if child_nodes.size() > SCENE_TREE_MAX_CHILDREN:
			(
				children
				. append(
					{
						"name": "... (%d more)" % (child_nodes.size() - SCENE_TREE_MAX_CHILDREN),
						"type": "truncated",
					}
				)
			)
		result["children"] = children
	elif node.get_child_count() > 0:
		result["child_count"] = node.get_child_count()
	return result


# ---------------------------------------------------------------------------
# Input injection
# ---------------------------------------------------------------------------


func _cmd_input(cmd: Dictionary) -> Dictionary:
	var input_type: String = cmd.get("type", "")
	match input_type:
		"click":
			var button_str: String = cmd.get("button", "left")
			var button := _parse_mouse_button(button_str)
			await _inject_click(cmd.get("x", 0.0), cmd.get("y", 0.0), button)
		"drag":
			await _inject_drag(
				cmd.get("x1", 0.0),
				cmd.get("y1", 0.0),
				cmd.get("x2", 0.0),
				cmd.get("y2", 0.0),
			)
		"key":
			_inject_key(cmd.get("key", ""))
		"scroll":
			_inject_scroll(cmd.get("x", 0.0), cmd.get("y", 0.0), cmd.get("delta", 1.0))
		"click_control":
			var query: String = cmd.get("query", "")
			if query.is_empty():
				return {"ok": false, "error": "click_control requires a non-empty 'query'"}
			var matches := BridgeInspector.find_matches(get_tree().root, query, true)
			if matches.is_empty():
				return {"ok": false, "error": "No visible Control matches '%s'" % query}
			if matches.size() > 1:
				var paths: Array = matches.map(
					func(entry: Dictionary) -> String: return entry["path"]
				)
				return {
					"ok": false,
					"error": "'%s' is ambiguous" % query,
					"matches": paths,
				}
			var center: Array = matches[0]["center"]
			var target := _canvas_to_injected_point(Vector2(float(center[0]), float(center[1])))
			var target_button := _parse_mouse_button(cmd.get("button", "left"))
			await _inject_click(target.x, target.y, target_button)
		_:
			return {"ok": false, "error": "Unknown input type: %s" % input_type}
	await _advance_one_step()
	await _advance_one_step()
	return {"ok": true}


## Converts a Control's reported center into the space injected mouse events are actually read in.
##
## These are two different spaces and the gap between them is silent. BridgeInspector reports rects
## and centers from `Control.get_global_rect()`, which is canvas space -- the 1920x1080-based space
## `window/stretch/mode="canvas_items"` lays the UI out in. An event pushed through
## `Input.parse_input_event`, by contrast, goes through `get_final_transform().affine_inverse()`
## before GUI dispatch, exactly as a real mouse event from the OS does, so its position is read as
## WINDOW pixels. With `window/stretch/aspect="expand"` the two diverge whenever the window is not
## the base size: a 1278x1360 window produces a 1920x2043 viewport, a factor of 0.6656, so clicking
## a reported center of (960, 1057) arrived at (1442, 1588) in canvas space and missed the Control
## completely -- while still answering `{"ok": true}`, because click_control only ever verified that
## it FOUND the Control, never that the click landed. That is the same silent-wrong-answer shape as
## step_until's old truthiness bug, and it defeated the entire reason click_control exists.
##
## `get_final_transform()` is the engine's own canvas-to-window mapping, so this is exact rather
## than a hand-computed size ratio, and it is the identity when window and viewport agree -- the
## matched case is unchanged.
##
## Not covered: a CanvasLayer that sets its own transform. `get_final_transform()` carries the
## stretch and the root canvas transform, not a layer's. No layer in this project sets one, and the
## center BridgeInspector reports would already be wrong for such a layer independently of this.
func _canvas_to_injected_point(point: Vector2) -> Vector2:
	return get_viewport().get_final_transform() * point


## Injects a click at a window-space position.
##
## Callers passing raw coordinates (the "click", "drag" and "scroll" input types) are supplying
## window pixels, NOT the canvas-space coordinates BridgeInspector reports. That contract is
## unchanged here deliberately -- scripts in the wild compensate for it by hand, and silently
## redefining their coordinate space would break them. click_control is the path that converts.
##
## Sends a mouse-motion event first and puts a frame boundary between press and release,
## rather than firing press+release back to back. Both matter for Control nodes: Godot's GUI
## dispatch establishes which control is hovered from mouse motion, and BaseButton only
## emits `pressed` when it saw the press and the release as distinct events. Without them,
## events injected here still reach `_input`/`_unhandled_input` -- so key shortcuts and
## 3D-world clicks worked -- while buttons, checkboxes and other Controls silently ignored
## every click. That cost three separate measurement sessions before it was tracked down.
##
## _inject_drag already had the frame boundary, which is why drags sometimes worked where
## clicks never did.
##
## _inject_drag's own asymmetry was different: unlike _inject_click above, it never called
## flush_buffered_events at all, so its events were left to agile input flushing's own
## delivery point instead of the frame boundaries awaited here. The hypothesis was that this
## explained drags succeeding only intermittently; a 10-iteration before/after measurement in
## this environment did not bear that out (0/10 both ways), so a second cause is still open.
## The flush call stays regardless -- unflushed injected events are nondeterministic on their
## own terms, independent of whether they were the drag's actual failure mode.
func _inject_click(x: float, y: float, button: MouseButton = MOUSE_BUTTON_LEFT) -> void:
	var pos := Vector2(x, y)

	var motion := InputEventMouseMotion.new()
	motion.position = pos
	motion.global_position = pos
	Input.parse_input_event(motion)
	Input.flush_buffered_events()
	await _advance_one_step()

	var press := InputEventMouseButton.new()
	press.button_index = button
	press.pressed = true
	press.position = pos
	press.global_position = pos
	Input.parse_input_event(press)
	Input.flush_buffered_events()
	await _advance_one_step()

	var release := InputEventMouseButton.new()
	release.button_index = button
	release.pressed = false
	release.position = pos
	release.global_position = pos
	Input.parse_input_event(release)
	Input.flush_buffered_events()


## Accepts "Z", "Escape", or a modifier chord such as "Ctrl+Z" / "Shift+Alt+F".
## Parse a key string such as "Z", "Ctrl+Z" or "Shift+Alt+F" into its keycode and
## modifier flags. Returns {"keycode": Key, "ctrl": bool, "shift": bool, "alt": bool},
## with keycode == KEY_NONE when the final segment is not a key name. Static and pure
## so the chord grammar is testable without a live bridge and socket.
static func _parse_key_chord(key_string: String) -> Dictionary:
	var parts := key_string.split("+", false)
	var key_name: String = parts[parts.size() - 1] if parts.size() > 0 else key_string
	var chord := {
		"keycode": OS.find_keycode_from_string(key_name),
		"ctrl": false,
		"shift": false,
		"alt": false,
	}
	for i in range(parts.size() - 1):
		match parts[i].to_lower():
			"ctrl", "control":
				chord["ctrl"] = true
			"shift":
				chord["shift"] = true
			"alt":
				chord["alt"] = true
			_:
				push_warning("ValidationBridge: Unknown modifier: %s" % parts[i])
	return chord


func _inject_key(key_string: String) -> void:
	var chord := _parse_key_chord(key_string)
	var keycode: Key = chord["keycode"]
	if keycode == KEY_NONE:
		push_warning("ValidationBridge: Unknown key: %s" % key_string)
		return
	var ctrl: bool = chord["ctrl"]
	var shift: bool = chord["shift"]
	var alt: bool = chord["alt"]
	var press := InputEventKey.new()
	press.keycode = keycode
	press.ctrl_pressed = ctrl
	press.shift_pressed = shift
	press.alt_pressed = alt
	press.pressed = true
	Input.parse_input_event(press)

	var release := InputEventKey.new()
	release.keycode = keycode
	release.ctrl_pressed = ctrl
	release.shift_pressed = shift
	release.alt_pressed = alt
	release.pressed = false
	Input.parse_input_event(release)


## Types `text` into a LineEdit or TextEdit the way a keyboard does (see BridgeTyping for the
## model): focus the field, optionally select all and delete (`clear`), send one key press and
## release per character, optionally press Enter (`submit`). The field is `control` (node path,
## node name, text or placeholder text, or a label that sits before the field) or, when omitted, the
## one that has focus. Replies with the field's resulting text and whether (and how often)
## `text_changed` and `text_submitted` fired. TextEdit has no `text_submitted`, so that stays false.
func _cmd_type(cmd: Dictionary) -> Dictionary:
	var target := BridgeTyping.resolve_target(get_tree().root, str(cmd.get("control", "")))
	if not target["ok"]:
		return target
	var field: Control = target["control"]
	if not BridgeTyping.is_editable(field):
		return {"ok": false, "error": "%s is not editable" % field.get_path()}
	if not field.has_focus():
		field.grab_focus()
	await _advance_one_step()
	if not field.has_focus():
		return {"ok": false, "error": "%s did not take focus" % field.get_path()}

	var watch := BridgeTyping.TypeWatch.new(field)
	if bool(cmd.get("clear", false)):
		field.call(&"select_all")
		_send_key_pairs(BridgeTyping.key_pair(KEY_BACKSPACE))
	else:
		BridgeTyping.caret_to_end(field)
	_send_key_pairs(BridgeTyping.key_events_for_text(str(cmd.get("text", ""))))
	if bool(cmd.get("submit", false)):
		_send_key_pairs(BridgeTyping.key_pair(KEY_ENTER))
	await _advance_one_step()
	await _advance_one_step()
	watch.stop()
	if not is_instance_valid(field):
		return {"ok": true, "note": "the field was freed while typing (a submit handler closed it)"}
	return {
		"ok": true,
		"control": str(field.get_path()),
		"type": field.get_class(),
		"text": BridgeTyping.text_of(field),
		"text_changed": watch.changed > 0,
		"text_changed_count": watch.changed,
		"text_submitted": watch.submitted > 0,
		"text_submitted_count": watch.submitted,
		"has_focus": field.has_focus(),
	}


## Sends key events one at a time, flushing after each so a handler that reads the field between
## characters (a search box filtering as you type) sees every intermediate state.
func _send_key_pairs(events: Array[InputEventKey]) -> void:
	for event in events:
		Input.parse_input_event(event)
		Input.flush_buffered_events()


func _inject_scroll(x: float, y: float, delta: float) -> void:
	var pos := Vector2(x, y)
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_WHEEL_UP if delta > 0.0 else MOUSE_BUTTON_WHEEL_DOWN
	event.pressed = true
	event.position = pos
	event.global_position = pos
	event.factor = absf(delta)
	Input.parse_input_event(event)
	# A real wheel notch arrives as a press and a release. A press alone leaves the viewport's
	# GUI mouse focus held by the Control under the cursor (its button mask never clears), so
	# every later click went to that Control instead of the one clicked.
	var release := event.duplicate() as InputEventMouseButton
	release.pressed = false
	Input.parse_input_event(release)


func _inject_drag(x1: float, y1: float, x2: float, y2: float) -> void:
	var from := Vector2(x1, y1)
	var to := Vector2(x2, y2)

	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.position = from
	press.global_position = from
	Input.parse_input_event(press)
	Input.flush_buffered_events()

	await _advance_one_step()

	var steps := 10
	for i in range(steps + 1):
		var t := float(i) / float(steps)
		var pos := from.lerp(to, t)
		var motion := InputEventMouseMotion.new()
		motion.position = pos
		motion.global_position = pos
		motion.relative = (to - from) / float(steps)
		motion.button_mask = MOUSE_BUTTON_MASK_LEFT
		Input.parse_input_event(motion)
		Input.flush_buffered_events()
		if i < steps:
			await _advance_one_step()

	var release := InputEventMouseButton.new()
	release.button_index = MOUSE_BUTTON_LEFT
	release.pressed = false
	release.position = to
	release.global_position = to
	Input.parse_input_event(release)
	Input.flush_buffered_events()


# ---------------------------------------------------------------------------
# Deterministic time control
# ---------------------------------------------------------------------------


## Stops game time by zeroing Engine.time_scale.
##
## At a time scale of 0.0 no physics ticks accumulate, so _physics_process stops being called
## outright, and _process receives a delta of 0.0. Tweens, SceneTreeTimers and AnimationPlayers all
## run on scaled time and therefore stop with it. Rendering continues, so screenshots still work and
## `await get_tree().process_frame` still resolves -- which is what lets the bridge keep injecting
## input and answering commands while the world is held still.
##
## The pre-freeze scale is remembered rather than assumed to be 1.0, so freezing does not quietly
## discard a time scale the game set for itself. A non-positive scale is never recorded, though:
## if something else had already zeroed Engine.time_scale before freeze ran, later lifting the
## freeze back to that same 0.0 would leave get_tree().physics_frame never firing, hanging
## _advance_physics_frames (and therefore "step") forever. Falling back to 1.0 keeps
## _prefreeze_time_scale always liftable.
func _cmd_freeze() -> Dictionary:
	if not _frozen:
		_prefreeze_time_scale = Engine.time_scale if Engine.time_scale > 0.0 else 1.0
		Engine.time_scale = 0.0
		_frozen = true
	return {"ok": true, "frozen": true, "restored_time_scale": _prefreeze_time_scale}


func _cmd_resume() -> Dictionary:
	if _frozen:
		Engine.time_scale = _prefreeze_time_scale
		_frozen = false
	return {"ok": true, "frozen": false, "time_scale": Engine.time_scale}


## Advances game time by an exact number of physics frames, then restores the freeze.
##
## Accepts either `frames` (exact) or `seconds` (converted at the project's tick rate). Stepping
## while not frozen is allowed and simply advances real time, so a caller does not have to freeze
## first for the command to mean something.
func _cmd_step(cmd: Dictionary) -> Dictionary:
	var ticks := Engine.physics_ticks_per_second
	var frames: int = int(cmd.get("frames", 0))
	if frames <= 0:
		frames = BridgeTimeControl.frames_for_duration(float(cmd.get("seconds", 0.0)), ticks)
	if frames <= 0:
		return {"ok": false, "error": "step requires a positive 'frames' or 'seconds'"}
	frames = mini(frames, BridgeTimeControl.MAX_STEP_FRAMES)
	await _advance_physics_frames(frames)
	return {
		"ok": true,
		"frames": frames,
		"seconds": BridgeTimeControl.duration_for_frames(frames, ticks),
		"frozen": _frozen,
	}


## Runs exactly `frames` physics frames, holding the freeze open around them.
##
## What this guarantees is exact: `frames` physics ticks means `_physics_process` state advances
## by exactly `frames / physics_ticks_per_second` of game time, independent of host framerate.
## `_process`-driven state (Tweens, camera-zoom smoothing, and the like) is not covered by that
## guarantee -- it advances by whatever wall-clock time these `frames` physics ticks happened to
## take on this host, which varies with framerate. A step is still far more controlled than a bare
## wait for that kind of state, just not frame-rate independent for it.
##
## The time scale must be lifted before awaiting: at a scale of 0.0 the physics accumulator never
## fills, so `get_tree().physics_frame` would never fire and the await would hang forever. This is
## also why `_cmd_freeze` refuses to record a non-positive `_prefreeze_time_scale` -- restoring a
## scale of 0.0 here would reproduce the same hang.
##
## A large `frames` value blocks the bridge's socket for roughly that much real time --
## `BridgeTimeControl.MAX_STEP_FRAMES` (6000) is about 100 real seconds at the default 60 Hz tick
## rate -- with `_processing` held throughout, so a client that times out mid-step leaves the
## bridge partway through the step rather than aborting it.
func _advance_physics_frames(frames: int) -> void:
	var was_frozen := _frozen
	if was_frozen:
		Engine.time_scale = _prefreeze_time_scale
	for _i in range(frames):
		await get_tree().physics_frame
	if was_frozen:
		Engine.time_scale = 0.0


## One unit of progress between injected input events.
##
## While frozen this is a single physics frame of game time; otherwise it is a rendered frame, which
## is what the injectors did before time control existed. Routing both injectors through here is
## what makes a drag reproducible: the motion sequence advances the world by a fixed amount between
## events instead of by however long the host took to render.
func _advance_one_step() -> void:
	if _frozen:
		await _advance_physics_frames(1)
	else:
		await get_tree().process_frame


func _cmd_wait(cmd: Dictionary) -> Dictionary:
	var seconds: float = cmd.get("seconds", 0.5)
	if seconds > 0.0:
		# ignore_time_scale = true: a frozen clock must not stall the bridge's own waits. Callers
		# wanting game time to pass should use "step", which is the deterministic option anyway.
		await get_tree().create_timer(seconds, true, false, true).timeout
	else:
		await get_tree().process_frame
	return {"ok": true}


# ---------------------------------------------------------------------------
# Expression evaluation and Control discovery
# ---------------------------------------------------------------------------


## Expressions run against the current scene, so `find_child("GameMap").camera_node.size` and
## similar reach the game's own nodes directly. Falls back to the bridge itself before the first
## scene is up, which keeps `get_tree()` available rather than failing outright.
func _eval_base() -> Object:
	var root_scene := get_tree().current_scene
	return root_scene if root_scene != null else self


func _cmd_eval(cmd: Dictionary) -> Dictionary:
	var text: String = cmd.get("expression", "")
	if text.is_empty():
		return {"ok": false, "error": "eval requires a non-empty 'expression'"}
	return BridgeEval.evaluate(text, _eval_base())


## Advances game time one physics frame at a time until `expression` is truthy.
##
## This is the answer to every "wait 0.5s and hope" in an interaction script: the caller states the
## condition it is actually waiting for, and gets back how much game time it took, or a clear
## `satisfied: false` when the condition never held.
##
## The condition is read from BridgeEval's `truthy` field, which is computed on the raw Variant.
## Re-deriving truthiness from the returned `value` would be wrong: that is the JSON-safe rendering,
## in which `Vector2.ZERO` is the non-empty Dictionary `{"x": 0.0, "y": 0.0}` and therefore truthy,
## the opposite of what GDScript says about the value itself.
func _cmd_step_until(cmd: Dictionary) -> Dictionary:
	var text: String = cmd.get("expression", "")
	if text.is_empty():
		return {"ok": false, "error": "step_until requires a non-empty 'expression'"}

	var max_frames: int = int(cmd.get("max_frames", STEP_UNTIL_DEFAULT_MAX_FRAMES))
	max_frames = clampi(max_frames, 1, BridgeTimeControl.MAX_STEP_FRAMES)

	var ticks := Engine.physics_ticks_per_second
	var frames := 0
	var last: Dictionary = BridgeEval.evaluate(text, _eval_base())
	if not last.get("ok", false):
		return last

	while frames < max_frames and not bool(last.get("truthy", false)):
		await _advance_physics_frames(1)
		frames += 1
		last = BridgeEval.evaluate(text, _eval_base())
		if not last.get("ok", false):
			return last

	return {
		"ok": true,
		"satisfied": bool(last.get("truthy", false)),
		"frames": frames,
		"seconds": BridgeTimeControl.duration_for_frames(frames, ticks),
		"value": last.get("value"),
	}


## Walks from the window root, not the current scene, so dialogs and overlays parented to
## get_tree().root are reported. Those are invisible to _get_scene_tree() and have previously made a
## successful click look like a failed one.
##
## A Godot PopupMenu is a Window, not a Control, so this cannot see popup menu entries and
## click_control cannot click them -- confirmed empirically in Task 4, where injected clicks on an
## OptionButton's popup did not register; navigate those with arrow keys and Enter instead.
##
## `truncated` is reported because BridgeInspector stops walking at MAX_CONTROLS with no marker of
## its own. Without the flag a caller cannot tell a complete list from a cut-off one, so a Control
## that exists but sits past the cap reads as absent from the scene -- a wrong conclusion this
## harness has already drawn once.
func _cmd_controls(cmd: Dictionary) -> Dictionary:
	var visible_only: bool = bool(cmd.get("visible_only", true))
	var controls := BridgeInspector.add_window_points(
		BridgeInspector.collect_controls(get_tree().root, visible_only),
		get_viewport().get_final_transform()
	)
	return {
		"ok": true,
		"controls": controls,
		"truncated": controls.size() >= BridgeInspector.MAX_CONTROLS,
	}


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------


func _vec3_to_dict(v: Vector3) -> Dictionary:
	return {"x": v.x, "y": v.y, "z": v.z}


func _parse_mouse_button(button_name: String) -> MouseButton:
	match button_name:
		"right":
			return MOUSE_BUTTON_RIGHT
		"middle":
			return MOUSE_BUTTON_MIDDLE
		_:
			return MOUSE_BUTTON_LEFT
