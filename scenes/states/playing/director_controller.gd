# gdlint:disable=max-public-methods
class_name DirectorController
extends Node

## Play-mode Director's Cut controller: Camera Bookmarks, Synced Eye-View Reveals ("Show Table"),
## and Encounter Scene Beats ("Table Presets").
##
## Features:
##   - Captures, renames, updates, deletes, and jumps smoothly between up to 32 named camera poses
##     across all 3 Play lenses (`OrbitView`, `PerspectiveOrbitView`, `EyeView` + `EyeGlide`).
##   - GM "Show Table" smoothly glides every opted-in Player (using `EyeGlide` when entering
##     `EyeView`, or smooth damped pose interpolation in `OrbitView`/`PerspectiveOrbitView`),
##     instantly interruptible at any moment by player input or Esc, with a persisted
##     "Allow GM Camera Pull" preference and "Return to Tabletop" quick action.
##   - Encounter Scene Beats bundle mood/season/sun/sky/weather + V3 `AudioManager`/
##     `AmbienceDirector` music/ambience + optional camera bookmark + optional hidden ambush token
##     reveal (`reveal_token_ids`, updating FoW & G2 Initiative cleanly).
##   - Additive controller RPCs + existing `broadcast_visual_settings` (zero `VersionGate.PROTOCOL`
##     or `NetworkGameSync` edits), with strict GM-only sender authority (`sender_id == 1`) and
##     strict codec validation on every untrusted packet.

signal bookmarks_changed
signal beats_changed
signal pull_preference_changed(allow: bool)
signal transition_state_changed(active: bool)
signal transition_interrupted
signal camera_pull_applied(pose: Dictionary)
signal camera_pull_declined(pose: Dictionary)
signal scene_beat_played(beat: Dictionary, revealed_token_ids: Array[String])

const SETTINGS_SECTION := "director"
const SETTINGS_ALLOW_PULL_KEY := "allow_gm_camera_pull"

var bookmarks: CameraBookmarks = CameraBookmarks.new()
var beats: SceneBeats = SceneBeats.new()
## Player comfort preference: when false, remote GM "Show Table" pulls are declined cleanly.
var allow_gm_camera_pull: bool = true

var _game_map: GameMap = null
var _level_data: LevelData = null
var _transition_active: bool = false
var _eye_glide_owned: bool = false
var _is_remote_pull: bool = false
var _transition: Dictionary = {}
var _pre_pull_pose: Dictionary = {}
var _has_pre_pull_pose: bool = false
var _active_music_override: String = ""
var _active_beat_label: String = ""


func _ready() -> void:
	set_process(false)
	_load_preferences()
	if not bookmarks.changed.is_connected(_on_bookmarks_changed):
		bookmarks.changed.connect(_on_bookmarks_changed)
	if not beats.changed.is_connected(_on_beats_changed):
		beats.changed.connect(_on_beats_changed)
	if not NetworkManager.late_joiner_connected.is_connected(_on_late_joiner_connected):
		NetworkManager.late_joiner_connected.connect(_on_late_joiner_connected)


func _exit_tree() -> void:
	set_process(false)
	if NetworkManager.late_joiner_connected.is_connected(_on_late_joiner_connected):
		NetworkManager.late_joiner_connected.disconnect(_on_late_joiner_connected)


func setup(game_map: GameMap) -> void:
	_game_map = game_map


## Loads persisted camera bookmarks and custom Scene Beats from `level_data`.
func on_map_loaded(level_data: LevelData) -> void:
	_stop_transition_internal(false, true)
	_level_data = level_data
	_has_pre_pull_pose = false
	_pre_pull_pose = {}
	_active_music_override = ""
	_active_beat_label = ""
	if level_data != null:
		bookmarks.load_from_array(level_data.camera_bookmarks)
		beats.load_from_array(level_data.scene_beats)
	else:
		bookmarks.clear()
		beats.clear_custom()


## Writes bookmarks and custom Scene Beats back onto `level_data` for local map persistence.
func sync_to_level_data(level_data: LevelData = null) -> void:
	var target := level_data if level_data != null else _level_data
	if target == null:
		return
	target.camera_bookmarks = bookmarks.to_serialized_array()
	target.scene_beats = beats.to_serialized_array()


## Resets transient director state when a map unloads.
func on_map_clearing() -> void:
	_stop_transition_internal(false, true)
	_level_data = null
	_has_pre_pull_pose = false
	_pre_pull_pose = {}
	_active_music_override = ""
	_active_beat_label = ""
	bookmarks.clear()
	beats.clear_custom()


## Updates the Player "Allow GM Camera Pull" preference and persists it in Paths.SETTINGS_PATH.
func set_allow_gm_camera_pull(allow: bool, persist: bool = true) -> void:
	if allow_gm_camera_pull == allow:
		return
	allow_gm_camera_pull = allow
	if not allow and _is_remote_pull and is_transitioning():
		interrupt_transition(true)
	if persist:
		_save_preferences()
	pull_preference_changed.emit(allow_gm_camera_pull)


## Captures the live camera pose across Ortho, Perspective Tabletop, or Street EyeView.
func capture_current_pose(
	label: String = "View", transition_sec: float = CameraBookmarks.DEFAULT_TRANSITION_S
) -> Dictionary:
	var cam_ctrl := _camera_controller()
	if cam_ctrl == null:
		return {}
	var vm := cam_ctrl.view_mode()
	var mode := CameraBookmarks.MODE_ORTHO
	var target := Vector3.ZERO
	var eye_pos := Vector3.ZERO
	var yaw := CameraRig.wrap_deg(cam_ctrl.current_yaw())
	var pitch := cam_ctrl.current_pitch()
	var ortho_size := CameraBookmarks.DEFAULT_ORTHO_SIZE
	var distance := CameraBookmarks.DEFAULT_DISTANCE
	var fov := EyeRig.FOV_DEFAULT

	if vm == cam_ctrl.eye:
		mode = CameraBookmarks.MODE_EYE
		var foot := cam_ctrl.eye.foot()
		eye_pos = cam_ctrl.eye.eye_position()
		target = Vector3(foot.x, eye_pos.y - EyeRig.EYE_HEIGHT_M, foot.y)
		pitch = clampf(pitch, EyeRig.PITCH_MIN, EyeRig.PITCH_MAX)
		ortho_size = cam_ctrl.orbit_view().target_zoom
		distance = CameraBookmarks.MIN_DISTANCE
		fov = EyeRig.clamp_lens(cam_ctrl.eye.fov_deg())
	elif vm == cam_ctrl.perspective_orbit_view():
		mode = CameraBookmarks.MODE_PERSPECTIVE
		var pov := cam_ctrl.perspective_orbit_view()
		var holder := _game_map.cameraholder_node.global_position
		target = Vector3(holder.x, _ground_y(Vector2(holder.x, holder.z)), holder.z)
		eye_pos = _game_map.camera_node.global_position if _game_map.camera_node != null else target
		pitch = clampf(pitch, CameraRig.MIN_PITCH, CameraRig.TOP_DOWN_PITCH)
		ortho_size = pov.target_zoom
		distance = pov.current_distance()
		fov = PerspectiveOrbitView.FOV_DEG
	else:
		mode = CameraBookmarks.MODE_ORTHO
		var orbit := cam_ctrl.orbit_view()
		var piv := cam_ctrl.view().pivot()
		target = Vector3(piv.x, _ground_y(Vector2(piv.x, piv.z)), piv.z)
		eye_pos = _game_map.camera_node.global_position if _game_map.camera_node != null else target
		pitch = clampf(pitch, CameraRig.MIN_PITCH, CameraRig.TOP_DOWN_PITCH)
		ortho_size = orbit.target_zoom
		distance = PerspectiveOrbitView.distance_for_size(ortho_size)
		fov = EyeRig.FOV_DEFAULT

	var checked := (
		CameraBookmarks
		. sanitize_bookmark(
			{
				"id": "pose",
				"label": label,
				"mode": mode,
				"target": target,
				"eye_pos": eye_pos,
				"yaw": yaw,
				"pitch": pitch,
				"ortho_size": ortho_size,
				"distance": distance,
				"fov": fov,
				"transition_sec": transition_sec,
			},
			false
		)
	)
	return checked["bookmark"] if bool(checked["ok"]) else {}


## GM: captures the current camera pose as a new named bookmark (<= 32 cap).
func capture_bookmark(
	label: String = "", transition_sec: float = CameraBookmarks.DEFAULT_TRANSITION_S
) -> Dictionary:
	if not NetworkManager.has_gm_access():
		return {}
	var clean_label := label.strip_edges()
	if clean_label.is_empty():
		clean_label = "Shot %d" % (bookmarks.count() + 1)
	var pose := capture_current_pose(clean_label, transition_sec)
	if pose.is_empty():
		return {}
	pose["id"] = ""
	var stored := bookmarks.add_bookmark(pose)
	if not stored.is_empty():
		sync_to_level_data()
	return stored


## GM: updates an existing bookmark's pose (and optionally label) to the live camera view.
func update_bookmark_to_current(bookmark_id: String, new_label: String = "") -> Dictionary:
	if not NetworkManager.has_gm_access():
		return {}
	var existing := bookmarks.get_bookmark(bookmark_id)
	if existing.is_empty():
		return {}
	var lbl := (
		new_label.strip_edges()
		if not new_label.strip_edges().is_empty()
		else String(existing.get("label", "View"))
	)
	var pose := capture_current_pose(
		lbl, float(existing.get("transition_sec", CameraBookmarks.DEFAULT_TRANSITION_S))
	)
	if pose.is_empty():
		return {}
	pose.erase("id")
	var updated := bookmarks.update_bookmark(bookmark_id, pose)
	if not updated.is_empty():
		sync_to_level_data()
	return updated


## GM: renames an existing bookmark.
func rename_bookmark(bookmark_id: String, new_label: String) -> bool:
	if not NetworkManager.has_gm_access():
		return false
	if bookmarks.rename_bookmark(bookmark_id, new_label):
		sync_to_level_data()
		return true
	return false


## GM: removes an existing bookmark.
func delete_bookmark(bookmark_id: String) -> bool:
	if not NetworkManager.has_gm_access():
		return false
	if bookmarks.remove_bookmark(bookmark_id):
		sync_to_level_data()
		return true
	return false


## Smoothly jumps (or snaps when `smooth == false`) the local camera to `bookmark_id`.
func jump_to_bookmark(bookmark_id: String, smooth: bool = true) -> bool:
	var bm := bookmarks.get_bookmark(bookmark_id)
	if bm.is_empty():
		return false
	return apply_pose(bm, smooth, false)


## Jumps locally to the 0-based bookmark slot (used by 1-9 quick-jump hotkeys).
func jump_to_bookmark_index(index: int, smooth: bool = true) -> bool:
	var bm := bookmarks.get_at(index)
	if bm.is_empty():
		return false
	return apply_pose(bm, smooth, false)


## GM "Show Table": smoothly glides the local camera AND broadcasts the validated pull packet
## to every remote peer. Strictly refuses non-GM callers.
func broadcast_pull(pose: Dictionary, smooth: bool = true) -> bool:
	if not NetworkManager.has_gm_access():
		return false
	var checked := CameraBookmarks.sanitize_bookmark(pose, false)
	if not bool(checked["ok"]):
		return false
	var clean_pose: Dictionary = checked["bookmark"]
	if not smooth:
		clean_pose["transition_sec"] = 0.0
	var packet := CameraBookmarks.encode_pull_packet(clean_pose)
	if packet.is_empty():
		return false
	apply_pose(clean_pose, smooth, false)
	if NetworkManager.is_networked() and NetworkManager.is_host() and _can_rpc():
		_rpc_camera_pull.rpc(packet)
	return true


## GM "Show Table" for a saved bookmark by ID.
func broadcast_pull_bookmark(bookmark_id: String, smooth: bool = true) -> bool:
	if not NetworkManager.has_gm_access():
		return false
	var bm := bookmarks.get_bookmark(bookmark_id)
	if bm.is_empty():
		return false
	return broadcast_pull(bm, smooth)


## Applies `pose` across Ortho, Perspective Tabletop, or EyeView (using EyeGlide when smoothly
## descending from Tabletop into EyeView).
func apply_pose(pose: Dictionary, smooth: bool = true, is_remote_pull: bool = false) -> bool:
	var cam_ctrl := _camera_controller()
	if cam_ctrl == null:
		return false
	var checked := CameraBookmarks.sanitize_bookmark(pose, false)
	if not bool(checked["ok"]):
		return false
	var clean: Dictionary = checked["bookmark"]
	if not is_transitioning():
		var snap := capture_current_pose("Pre-Pull", 0.6)
		if not snap.is_empty():
			_pre_pull_pose = snap
			_has_pre_pull_pose = true

	_stop_transition_internal(false, true)

	var dur := (
		0.0
		if (not smooth or UiMotion.reduced())
		else clampf(
			float(clean.get("transition_sec", CameraBookmarks.DEFAULT_TRANSITION_S)),
			CameraBookmarks.MIN_TRANSITION_S,
			CameraBookmarks.MAX_TRANSITION_S
		)
	)
	var mode := String(clean["mode"])
	var target: Vector3 = clean["target"]
	var eye_pos: Vector3 = clean["eye_pos"]
	var yaw := float(clean["yaw"])
	var pitch := float(clean["pitch"])
	var ortho_size := float(clean["ortho_size"])
	var fov := float(clean["fov"])

	if mode == CameraBookmarks.MODE_EYE:
		var foot := Vector2(eye_pos.x, eye_pos.z)
		if eye_pos.is_zero_approx() and not target.is_zero_approx():
			foot = Vector2(target.x, target.z)
		if cam_ctrl.view_mode() != cam_ctrl.eye:
			cam_ctrl.set_view_mode(cam_ctrl.eye)
			if dur > 0.0 and EyeGlide.allowed():
				cam_ctrl.eye.begin_glide_to_pose(foot, yaw, pitch, fov, dur)
				_eye_glide_owned = true
				_is_remote_pull = is_remote_pull
				set_process(true)
				transition_state_changed.emit(true)
			else:
				cam_ctrl.eye.set_pose_immediate(foot, yaw, pitch, fov)
			return true
		if dur <= 0.0:
			cam_ctrl.eye.set_pose_immediate(foot, yaw, pitch, fov)
			return true
		if cam_ctrl.eye.is_view_gliding() or cam_ctrl.eye.is_leaving():
			cam_ctrl.eye.set_pose_immediate(
				cam_ctrl.eye.foot(),
				cam_ctrl.current_yaw(),
				cam_ctrl.current_pitch(),
				cam_ctrl.eye.fov_deg()
			)
		var start_foot := cam_ctrl.eye.foot()
		var start_yaw := cam_ctrl.current_yaw()
		_begin_pose_transition(
			{
				"mode": CameraBookmarks.MODE_EYE,
				"duration": dur,
				"elapsed": 0.0,
				"start_xz": start_foot,
				"end_xz": foot,
				"start_yaw": start_yaw,
				"delta_yaw": CameraRig.shortest_turn(start_yaw, yaw),
				"start_pitch": cam_ctrl.current_pitch(),
				"end_pitch": pitch,
				"start_fov": cam_ctrl.eye.fov_deg(),
				"end_fov": fov,
			},
			is_remote_pull
		)
		return true

	# Target is tabletop ("ortho" or "perspective").
	if cam_ctrl.view_mode() == cam_ctrl.eye and cam_ctrl.eye.is_view_gliding():
		cam_ctrl.eye.glide.end()
	var target_vm: ViewMode = cam_ctrl.orbit_view()
	if mode == CameraBookmarks.MODE_PERSPECTIVE:
		target_vm = cam_ctrl.perspective_orbit_view()
	if cam_ctrl.view_mode() != target_vm:
		cam_ctrl.set_view_mode(target_vm)
	var dest_xz := Vector2(target.x, target.z)
	var dest_zoom := clampf(ortho_size, cam_ctrl.min_zoom, cam_ctrl.max_zoom)
	if dur <= 0.0:
		cam_ctrl.set_yaw_now(yaw)
		cam_ctrl.set_pitch_now(pitch)
		cam_ctrl.frame_ground(dest_xz, dest_zoom)
		cam_ctrl.finish_zoom()
		cam_ctrl.view_mode().clamp_to_bounds()
		return true

	var start_pivot := cam_ctrl.view().pivot()
	var start_yaw_t := cam_ctrl.current_yaw()
	var start_zoom := (
		cam_ctrl.perspective_orbit_view().current_zoom()
		if target_vm == cam_ctrl.perspective_orbit_view()
		else cam_ctrl.orbit_view().target_zoom
	)
	_begin_pose_transition(
		{
			"mode": mode,
			"duration": dur,
			"elapsed": 0.0,
			"start_xz": Vector2(start_pivot.x, start_pivot.z),
			"end_xz": dest_xz,
			"start_yaw": start_yaw_t,
			"delta_yaw": CameraRig.shortest_turn(start_yaw_t, yaw),
			"start_pitch": cam_ctrl.current_pitch(),
			"end_pitch": pitch,
			"start_zoom": start_zoom,
			"end_zoom": dest_zoom,
		},
		is_remote_pull
	)
	return true


## Returns cleanly from EyeView or an active pull back to the tabletop view.
func return_to_tabletop(smooth: bool = true) -> bool:
	var cam_ctrl := _camera_controller()
	if cam_ctrl == null:
		return false
	if is_transitioning():
		_stop_transition_internal(false, true)
	if cam_ctrl.view_mode() == cam_ctrl.eye:
		if cam_ctrl.eye.is_view_gliding():
			cam_ctrl.eye.glide.end()
		cam_ctrl.view().leave_street(smooth)
		return true
	if _has_pre_pull_pose and String(_pre_pull_pose.get("mode", "")) != CameraBookmarks.MODE_EYE:
		var back := _pre_pull_pose.duplicate(true)
		_has_pre_pull_pose = false
		_pre_pull_pose = {}
		return apply_pose(back, smooth, false)
	cam_ctrl.view_mode().reset_home()
	return true


## True while a Director's Cut camera transition or owned EyeGlide reveal is actively running.
func is_transitioning() -> bool:
	if _transition_active:
		return true
	if _eye_glide_owned:
		var cam_ctrl := _camera_controller()
		if cam_ctrl != null and cam_ctrl.eye != null and cam_ctrl.eye.is_view_gliding():
			return true
	return false


## Immediately interrupts any active camera glide/pull so the player regains manual control.
func interrupt_transition(return_to_tabletop_if_eye_glide: bool = false) -> bool:
	if not is_transitioning():
		return false
	var was_eye_glide := _eye_glide_owned
	_stop_transition_internal(true, false)
	if was_eye_glide:
		var cam_ctrl := _camera_controller()
		if cam_ctrl != null and cam_ctrl.eye != null:
			if return_to_tabletop_if_eye_glide:
				cam_ctrl.eye.glide.end()
				if cam_ctrl.view_mode() == cam_ctrl.eye:
					if _has_pre_pull_pose:
						cam_ctrl.set_yaw_now(
							float(_pre_pull_pose.get("yaw", cam_ctrl.current_yaw()))
						)
					cam_ctrl.set_view_mode(cam_ctrl.tabletop_view())
			elif cam_ctrl.eye.is_view_gliding():
				cam_ctrl.eye.skip_view_glide()
	transition_interrupted.emit()
	return true


## Called from GameMap._input() while `is_transitioning()` is true.
## Consumes Escape (stopping a pull cleanly without also opening Pause); interrupts on any
## manual camera pan/orbit/zoom/walk input while letting that input pass through cleanly.
func handle_interrupt_input(event: InputEvent, over_gui: bool = false) -> bool:
	if not is_transitioning():
		return false
	if event is InputEventKey:
		var key := event as InputEventKey
		if not key.pressed or key.echo:
			return false
		if key.keycode == KEY_ESCAPE:
			interrupt_transition(true)
			return true
		if (
			key.is_action_pressed("camera_move_forward")
			or key.is_action_pressed("camera_move_backward")
			or key.is_action_pressed("camera_move_left")
			or key.is_action_pressed("camera_move_right")
			or key.is_action_pressed("camera_reset")
			or key.keycode in [KEY_Q, KEY_E, KEY_O, KEY_V, KEY_F9]
		):
			interrupt_transition(false)
			return false
		return false
	if over_gui:
		return false
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if (
			mb.pressed
			and (
				mb.button_index
				in [
					MOUSE_BUTTON_MIDDLE,
					MOUSE_BUTTON_RIGHT,
					MOUSE_BUTTON_WHEEL_UP,
					MOUSE_BUTTON_WHEEL_DOWN,
				]
			)
		):
			interrupt_transition(false)
			return false
		if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT and mb.alt_pressed:
			interrupt_transition(false)
			return false
	if event is InputEventPanGesture:
		interrupt_transition(false)
		return false
	return false


## Handles bare `1-9` quick-jump bookmark hotkeys, strictly guarded against root-Window
## LineEdit/TextEdit focus and open modal sheets (`AnimatedCanvasLayerPanel.any_open()`).
func try_handle_hotkey(event: InputEventKey) -> bool:
	if event == null or not event.pressed or event.echo:
		return false
	if event.ctrl_pressed or event.alt_pressed or event.meta_pressed or event.shift_pressed:
		return false
	if event.keycode < KEY_1 or event.keycode > KEY_9:
		return false
	if AnimatedCanvasLayerPanel.any_open():
		return false
	if _is_text_input_focused():
		return false
	if not NetworkManager.has_gm_access():
		return false
	var idx := event.keycode - KEY_1
	if idx < 0 or idx >= bookmarks.count():
		return false
	return jump_to_bookmark_index(idx, true)


## Advances an active pose transition deterministically by `delta` seconds.
func advance_transition(delta: float) -> void:
	var cam_ctrl := _camera_controller()
	if cam_ctrl == null:
		_stop_transition_internal(false)
		return
	if _eye_glide_owned:
		if cam_ctrl.eye == null or not cam_ctrl.eye.is_view_gliding():
			_eye_glide_owned = false
			_is_remote_pull = false
			set_process(false)
			transition_state_changed.emit(false)
		return
	if not _transition_active:
		set_process(false)
		return

	var dur := maxf(float(_transition.get("duration", 0.001)), 0.001)
	var elapsed := float(_transition.get("elapsed", 0.0)) + maxf(delta, 0.0)
	_transition["elapsed"] = elapsed
	var raw_t := clampf(elapsed / dur, 0.0, 1.0)
	var q := smoothstep(0.0, 1.0, raw_t)

	var mode := String(_transition.get("mode", CameraBookmarks.MODE_ORTHO))
	var xz: Vector2 = (_transition["start_xz"] as Vector2).lerp(_transition["end_xz"] as Vector2, q)
	var yaw := float(_transition["start_yaw"]) + float(_transition["delta_yaw"]) * q
	var pitch := lerpf(float(_transition["start_pitch"]), float(_transition["end_pitch"]), q)

	if mode == CameraBookmarks.MODE_EYE:
		var fov := lerpf(float(_transition["start_fov"]), float(_transition["end_fov"]), q)
		cam_ctrl.eye.set_pose_immediate(xz, yaw, pitch, fov)
	else:
		var zoom := lerpf(float(_transition["start_zoom"]), float(_transition["end_zoom"]), q)
		cam_ctrl.set_yaw_now(yaw)
		cam_ctrl.set_pitch_now(pitch)
		cam_ctrl.frame_ground(xz, zoom)
		cam_ctrl.finish_zoom()
		cam_ctrl.view_mode().clamp_to_bounds()

	if raw_t >= 1.0:
		_stop_transition_internal(false)


func _process(delta: float) -> void:
	advance_transition(delta)


# =============================================================================
# ENCOUNTER SCENE BEATS
# =============================================================================


## Counts currently GM-hidden tokens on the live board (for Capture Beat checkbox label).
func count_hidden_tokens() -> int:
	return _collect_hidden_token_ids().size()


## GM: captures the current map's atmosphere, sun, sky, weather, plus selected audio track,
## optional camera bookmark, and optional currently-hidden ambush tokens as a named Scene Beat.
func capture_beat(
	label: String,
	music_track: String = SceneBeats.MUSIC_AUTO,
	bookmark_id: String = "",
	include_hidden_tokens: bool = false,
	sfx_cue: String = SceneBeats.SFX_NONE,
	show_table_camera: bool = true
) -> Dictionary:
	if not NetworkManager.has_gm_access():
		return {}
	var clean_label := label.strip_edges()
	if clean_label.is_empty():
		clean_label = "Beat %d" % (beats.custom_count() + 1)
	var ld := _active_level_data()
	var hidden_ids: Array[String] = []
	if include_hidden_tokens:
		hidden_ids = _collect_hidden_token_ids()
	var candidate := SceneBeats.capture_from_level(
		ld, clean_label, music_track, bookmark_id, hidden_ids, sfx_cue, show_table_camera
	)
	var stored := beats.add_beat(candidate)
	if not stored.is_empty():
		sync_to_level_data()
	return stored


## GM: deletes a custom Scene Beat by ID (built-in presets are protected and return false).
func delete_beat(beat_id: String) -> bool:
	if not NetworkManager.has_gm_access():
		return false
	if beats.remove_beat(beat_id):
		sync_to_level_data()
		return true
	return false


## GM one-click "Play Beat": atomically applies visuals + weather, crossfades V3 audio/music,
## reveals any listed GM-hidden ambush tokens (updating FoW & G2 Initiative cleanly), and
## optionally glides the table camera to the beat's linked bookmark.
func play_beat(beat_id: String, smooth_camera: bool = true) -> Dictionary:
	if not NetworkManager.has_gm_access():
		return {"ok": false, "problem": "GM access required", "revealed_token_ids": []}
	var beat := beats.get_beat(beat_id)
	if beat.is_empty():
		return {"ok": false, "problem": "Scene beat not found", "revealed_token_ids": []}

	# 1. Atmosphere, sun, sky, weather (local apply + P2P visual_settings broadcast).
	var lpc := _level_play_controller()
	var ld := _active_level_data()
	var state := SceneBeats.build_visual_state(ld, beat)
	if lpc != null and lpc.has_active_level() and lpc.active_level_data != null:
		state.apply_to_level_data(lpc.active_level_data)
		lpc.apply_visual_state(state)
	elif ld != null:
		state.apply_to_level_data(ld)
		if _game_map != null:
			_game_map.apply_weather_overrides(state.weather.to_dict(), state.look)
	elif _game_map != null:
		_game_map.apply_weather_overrides(state.weather.to_dict(), state.look)
	if NetworkManager.is_networked() and NetworkManager.is_host():
		NetworkManager.game_sync.broadcast_visual_settings(state.to_broadcast_dict())

	# 2. V3 AudioManager / AmbienceDirector music crossfade & optional thunder cue.
	var label := String(beat.get("label", "Scene Beat"))
	var music_track := String(beat.get("music_track", SceneBeats.MUSIC_AUTO))
	var sfx_cue := String(beat.get("sfx_cue", SceneBeats.SFX_NONE))
	_active_music_override = music_track
	_active_beat_label = label
	_apply_beat_audio(music_track, sfx_cue, true)
	if NetworkManager.is_networked() and NetworkManager.is_host() and _can_rpc():
		var cue_packet := SceneBeats.encode_cue_packet(label, music_track, sfx_cue, true)
		if not cue_packet.is_empty():
			_rpc_scene_beat_cue.rpc(cue_packet)

	# 3. Reveal GM-hidden ambush tokens, refreshing FoW & G2 Initiative cleanly.
	var revealed := _reveal_beat_tokens(beat.get("reveal_token_ids", []))

	# 4. Optional linked camera bookmark jump / Show Table reveal.
	var bm_id := String(beat.get("bookmark_id", ""))
	if not bm_id.is_empty():
		var bm := bookmarks.get_bookmark(bm_id)
		if not bm.is_empty():
			if bool(beat.get("show_table_camera", true)):
				broadcast_pull(bm, smooth_camera)
			else:
				apply_pose(bm, smooth_camera, false)

	scene_beat_played.emit(beat, revealed)
	return {"ok": true, "beat_id": beat_id, "revealed_token_ids": revealed}


# =============================================================================
# HARDENED P2P RPCS (STRICT GM AUTHORITY: sender_id == 1)
# =============================================================================


## Validates and applies an untrusted remote GM "Show Table" camera pull packet.
## Public so unit tests can assert strict sender_id == 1 authority and hostile-packet rejection.
func handle_camera_pull_rpc(sender_id: int, bytes: PackedByteArray) -> bool:
	if sender_id != 1:
		push_warning("DirectorController: refused camera pull from non-GM peer %d" % sender_id)
		return false
	if NetworkManager.is_host():
		push_warning("DirectorController: host refused incoming remote camera pull")
		return false
	if not NetworkManager.is_client():
		push_warning("DirectorController: refused incoming remote camera pull while offline")
		return false
	var decoded := CameraBookmarks.decode_pull_packet(bytes)
	if not bool(decoded["ok"]):
		push_warning(
			(
				"DirectorController: refused invalid camera pull packet: %s"
				% String(decoded["problem"])
			)
		)
		return false
	var pose: Dictionary = decoded["pose"]
	if not allow_gm_camera_pull:
		camera_pull_declined.emit(pose)
		return false
	var ok := apply_pose(pose, true, true)
	if ok:
		camera_pull_applied.emit(pose)
	return ok


## Validates and applies an untrusted remote GM Scene Beat audio cue packet.
## Public so unit tests can assert strict sender_id == 1 authority and hostile-packet rejection.
func handle_scene_beat_cue_rpc(sender_id: int, bytes: PackedByteArray) -> bool:
	if sender_id != 1:
		push_warning("DirectorController: refused scene beat cue from non-GM peer %d" % sender_id)
		return false
	if NetworkManager.is_host():
		push_warning("DirectorController: host refused incoming remote scene beat cue")
		return false
	if not NetworkManager.is_client():
		push_warning("DirectorController: refused incoming remote scene beat cue while offline")
		return false
	var decoded := SceneBeats.decode_cue_packet(bytes)
	if not bool(decoded["ok"]):
		push_warning(
			"DirectorController: refused invalid scene beat cue: %s" % String(decoded["problem"])
		)
		return false
	var cue: Dictionary = decoded["cue"]
	_active_music_override = String(cue["music_track"])
	_active_beat_label = String(cue["label"])
	_apply_beat_audio(String(cue["music_track"]), String(cue["sfx_cue"]), bool(cue["play_sfx"]))
	return true


@rpc("authority", "call_remote", "reliable")
func _rpc_camera_pull(bytes: PackedByteArray) -> void:
	handle_camera_pull_rpc(multiplayer.get_remote_sender_id(), bytes)


@rpc("authority", "call_remote", "reliable")
func _rpc_scene_beat_cue(bytes: PackedByteArray) -> void:
	handle_scene_beat_cue_rpc(multiplayer.get_remote_sender_id(), bytes)


# =============================================================================
# INTERNALS
# =============================================================================


func _can_rpc() -> bool:
	return is_inside_tree() and NetPeers.is_live(multiplayer)


func _can_rpc_peer(peer_id: int) -> bool:
	return _can_rpc() and (peer_id in multiplayer.get_peers())


func _begin_pose_transition(spec: Dictionary, is_remote_pull: bool) -> void:
	_transition = spec
	_transition_active = true
	_eye_glide_owned = false
	_is_remote_pull = is_remote_pull
	set_process(true)
	transition_state_changed.emit(true)


func _stop_transition_internal(was_interrupted: bool, end_eye_glide: bool = false) -> void:
	var was_eye_glide := _eye_glide_owned
	var was_running := _transition_active or _eye_glide_owned
	_transition_active = false
	_eye_glide_owned = false
	_is_remote_pull = false
	_transition = {}
	set_process(false)
	if end_eye_glide and was_eye_glide:
		var cam_ctrl := _camera_controller()
		if cam_ctrl != null and cam_ctrl.eye != null and cam_ctrl.eye.is_view_gliding():
			cam_ctrl.eye.set_pose_immediate(
				cam_ctrl.eye.foot(),
				cam_ctrl.current_yaw(),
				cam_ctrl.current_pitch(),
				cam_ctrl.eye.fov_deg()
			)
	if was_running and not was_interrupted:
		transition_state_changed.emit(false)
	elif was_running and was_interrupted:
		transition_state_changed.emit(false)


func _apply_beat_audio(music_track: String, sfx_cue: String, play_sfx: bool) -> void:
	var ambience := AmbienceDirector.of(_game_map) if _game_map != null else null
	if ambience != null:
		ambience.set_music_mood_override(StringName(music_track))
	elif AudioManager != null:
		if music_track == SceneBeats.MUSIC_NONE:
			AudioManager.stop_music(AudioManager.MUSIC_STOP_FADE_S)
		elif not music_track.is_empty():
			AudioManager.play_music_mood(StringName(music_track), AudioManager.MUSIC_DEFAULT_FADE_S)
	if play_sfx and sfx_cue == SceneBeats.SFX_THUNDER and AudioManager != null:
		AudioManager.play_procedural_sfx(ProceduralSoundBank.SFX_THUNDER, -8.0, 1.0, 0.25)


func _reveal_beat_tokens(raw_ids: Variant) -> Array[String]:
	var revealed: Array[String] = []
	if not raw_ids is Array or (raw_ids as Array).is_empty():
		return revealed
	var wanted := {}
	for raw in raw_ids as Array:
		if raw is String:
			var tid := (raw as String).strip_edges()
			if not tid.is_empty():
				wanted[tid] = true
	if wanted.is_empty():
		return revealed

	var lpc := _level_play_controller()
	var token_map := {}
	if is_inside_tree():
		for node in get_tree().get_nodes_in_group(BoardToken.GROUP_NAME):
			var bt := node as BoardToken
			if bt != null and is_instance_valid(bt) and not bt.is_queued_for_deletion():
				token_map[bt.network_id] = bt

	for tid: String in wanted:
		var token: BoardToken = null
		if lpc != null:
			token = lpc.find_token_by_network_id(tid)
		if token == null:
			token = token_map.get(tid) as BoardToken
		if token == null or not is_instance_valid(token):
			continue
		if not token.is_visible_to_players:
			token.set_visible_to_players(true)
			if GameState.has_token(tid):
				GameState.update_token_property(tid, "is_visible_to_players", true)
			revealed.append(tid)

	if not revealed.is_empty() and _game_map != null:
		if _game_map.visibility_controller != null:
			_game_map.visibility_controller.mark_dirty()
			if _game_map.visibility_controller.enabled:
				_game_map.visibility_controller.recompute_now()
		if _game_map.vtt_hud != null:
			for tid in revealed:
				_game_map.vtt_hud.initiative.set_token_hidden(tid, false)
			_game_map.vtt_hud.refresh_ui()
			_game_map.vtt_hud.broadcast_initiative()

	return revealed


func _collect_hidden_token_ids() -> Array[String]:
	var out: Array[String] = []
	if not is_inside_tree():
		return out
	for node in get_tree().get_nodes_in_group(BoardToken.GROUP_NAME):
		if out.size() >= SceneBeats.MAX_REVEAL_TOKENS:
			break
		var bt := node as BoardToken
		if bt == null or not is_instance_valid(bt) or bt.is_queued_for_deletion():
			continue
		if not bt.is_visible_to_players and not bt.network_id.is_empty():
			out.append(bt.network_id)
	return out


func _is_text_input_focused() -> bool:
	var win := get_window()
	var focused: Control = win.gui_get_focus_owner() if win != null else null
	if focused == null:
		var vp := get_viewport()
		focused = vp.gui_get_focus_owner() if vp != null else null
	return focused is LineEdit or focused is TextEdit


func _camera_controller() -> CameraController:
	if _game_map == null or not is_instance_valid(_game_map):
		return null
	return _game_map.get_camera_controller()


func _level_play_controller() -> LevelPlayController:
	if _game_map == null or not is_instance_valid(_game_map):
		return null
	return _game_map.get_level_play_controller()


func _active_level_data() -> LevelData:
	var lpc := _level_play_controller()
	if lpc != null and lpc.active_level_data != null:
		return lpc.active_level_data
	return _level_data


func _ground_y(at: Vector2) -> float:
	if _game_map == null or not is_instance_valid(_game_map):
		return 0.0
	var field := _game_map.get_grid_ground()
	if field == null or not field.is_valid():
		return 0.0
	return field.world_height_at(at)


func _on_bookmarks_changed() -> void:
	bookmarks_changed.emit()


func _on_beats_changed() -> void:
	beats_changed.emit()


func _on_late_joiner_connected(peer_id: int) -> void:
	if not NetworkManager.is_networked() or not NetworkManager.is_host():
		return
	if _active_music_override.is_empty() or not _can_rpc_peer(peer_id):
		return
	var cue_packet := SceneBeats.encode_cue_packet(
		_active_beat_label if not _active_beat_label.is_empty() else "Scene Beat",
		_active_music_override,
		SceneBeats.SFX_NONE,
		false
	)
	if not cue_packet.is_empty():
		_rpc_scene_beat_cue.rpc_id(peer_id, cue_packet)


func _load_preferences() -> void:
	var config := ConfigFile.new()
	var err := config.load(Paths.SETTINGS_PATH)
	if err != OK:
		if err != ERR_FILE_NOT_FOUND:
			push_warning("DirectorController: could not load settings (%d)" % err)
		return
	allow_gm_camera_pull = bool(config.get_value(SETTINGS_SECTION, SETTINGS_ALLOW_PULL_KEY, true))


func _save_preferences() -> void:
	var config := ConfigFile.new()
	var err := config.load(Paths.SETTINGS_PATH)
	if err != OK and err != ERR_FILE_NOT_FOUND:
		push_warning("DirectorController: could not load settings before save (%d)" % err)
		return
	config.set_value(SETTINGS_SECTION, SETTINGS_ALLOW_PULL_KEY, allow_gm_camera_pull)
	var save_err := config.save(Paths.SETTINGS_PATH)
	if save_err != OK:
		push_warning("DirectorController: could not save settings (%d)" % save_err)
