extends Node

## Centralized UI management for overlays and app state access.
##
## Provides:
## - Access to current app state (so any component can query it)
## - Overlay tracking (for things like Level Editor that respond to ESC)
## - Centralized ESC key handling for closing overlays and pause toggle
## - Confirmation dialogs
## - Toast notifications
## - Scene transitions
## - Input hints
## - Interface size (InterfaceSize): the root window's content_scale_factor, applied at
##   startup and on every window resize

## Local mirrors of Root.State (scenes/root.gd), kept as plain ints rather than
## a preloaded reference to Root's script. Root's script eagerly preloads all
## of its scenes (title screen, game map, pause overlay, etc.), so importing
## it here would make this always-loaded autoload pull that whole scene graph
## in at engine startup. Update these if Root.State is ever reordered.
const ROOT_STATE_PLAYING := 3
const ROOT_STATE_PAUSED := 4

# Preload scene resources at script load time
const CONFIRMATION_DIALOG_SCENE := preload("res://scenes/ui/confirmation_dialog.tscn")
## Loaded on first open_settings() so SettingsMenu and its helpers stay off the start-up graph.
const SETTINGS_MENU_SCENE_PATH := "res://scenes/ui/settings_menu.tscn"
const TOAST_CONTAINER_SCENE := preload("res://scenes/ui/toast_container.tscn")
const TRANSITION_OVERLAY_SCENE := preload("res://scenes/ui/transition_overlay.tscn")
const INPUT_HINTS_SCENE := preload("res://scenes/ui/input_hints.tscn")
const DOWNLOAD_QUEUE_SCENE := preload("res://scenes/ui/download_queue.tscn")
const HELP_OVERLAY_SCENE := preload("res://scenes/ui/help_overlay.tscn")

## The toast kinds, named after ToastContainer.ToastType, which owns their meaning.
const TOAST_INFO := ToastContainer.ToastType.INFO
const TOAST_SUCCESS := ToastContainer.ToastType.SUCCESS
const TOAST_WARNING := ToastContainer.ToastType.WARNING
const TOAST_ERROR := ToastContainer.ToastType.ERROR

## Whether the last press came from a pointer (a mouse button or a touch) rather than a key or a
## pad (_input). A sheet opened by a pointer press takes its keyboard focus without the ring, which
## shows on the first key or pad press (SettingsMenu). True at start:
## the title is met with the pointer.
var last_press_pointer := true

var _overlay_stack: Array[Control] = []

## Cached current state (updated via EventBus.state_changed).
## Values match RootScript.State enum (TITLE_SCREEN=0, ..., PLAYING=3, PAUSED=4).
var _current_state: int = -1

# Persistent UI components
var _toast_container: ToastContainer = null
var _transition_overlay: Node = null
var _input_hints: Node = null
var _download_queue: Node = null
var _help_overlay: AnimatedCanvasLayerPanel = null
var _help_closing: bool = false

## The player's Interface size: InterfaceSize.AUTO or a fixed percent (UiPreferences).
var _interface_size: int = InterfaceSize.AUTO


func _ready() -> void:
	# Process input even when game is paused (for ESC to unpause)
	process_mode = Node.PROCESS_MODE_ALWAYS

	# Listen for state changes via the EventBus (no Root import needed)
	EventBus.state_changed.connect(_on_state_changed)
	# A slider draws its knob lit for the pointer and for focus alike; the focus ring is drawn
	# round a focused slider apart from that (SliderFocus), so hover is never focus.
	get_viewport().gui_focus_changed.connect(SliderFocus.on_focus_changed)

	UiMotion.user_reduce = UiPreferences.load_reduce_motion()
	_interface_size = UiPreferences.load_interface_size()
	get_tree().root.size_changed.connect(apply_interface_size)
	apply_interface_size()
	add_pad_accept_and_back()

	call_deferred("_setup_ui_components")


## Pad A accepts and pad B goes back, as Enter and Esc do: Godot's default ui_accept and
## ui_cancel carry no pad button. Added once at start,
## for every device, so every control's Accept and Back take them. Safe to call again.
static func add_pad_accept_and_back() -> void:
	for pair: Array in [[&"ui_accept", JOY_BUTTON_A], [&"ui_cancel", JOY_BUTTON_B]]:
		var event := InputEventJoypadButton.new()
		event.device = -1
		event.button_index = pair[1]
		if not InputMap.action_has_event(pair[0], event):
			InputMap.action_add_event(pair[0], event)


func _on_state_changed(_old_state: int, new_state: int) -> void:
	_current_state = new_state


func _setup_ui_components() -> void:
	# Create persistent UI components
	_toast_container = TOAST_CONTAINER_SCENE.instantiate()
	add_child(_toast_container)

	_transition_overlay = TRANSITION_OVERLAY_SCENE.instantiate()
	add_child(_transition_overlay)

	_input_hints = INPUT_HINTS_SCENE.instantiate()
	add_child(_input_hints)

	_download_queue = DOWNLOAD_QUEUE_SCENE.instantiate()
	add_child(_download_queue)


func _input(event: InputEvent) -> void:
	if event.is_pressed() and not event.is_echo():
		last_press_pointer = event is InputEventMouseButton or event is InputEventScreenTouch


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		_prune_overlays()
		# Priority 1: Close overlays (like Level Editor)
		if _overlay_stack.size() > 0:
			_close_top_overlay()
			get_viewport().set_input_as_handled()
		# Priority 2: Toggle pause if playing
		elif _current_state == ROOT_STATE_PLAYING:
			EventBus.pause_requested.emit()
			get_viewport().set_input_as_handled()
		elif _current_state == ROOT_STATE_PAUSED:
			EventBus.resume_requested.emit()
			get_viewport().set_input_as_handled()


func _close_top_overlay() -> void:
	_prune_overlays()
	if _overlay_stack.size() > 0:
		var overlay = _overlay_stack.pop_back()
		if not is_instance_valid(overlay):
			return
		# request_close() first: overlays that may need to prompt (unsaved changes)
		# own the decision. Then animate_out, then close, then just hide. Duck-typed on
		# purpose: any Control registers (panels, dialogs, a bare backdrop), so no one
		# base class names these methods.
		if overlay.has_method("request_close"):
			overlay.request_close()
		elif overlay.has_method("animate_out"):
			overlay.animate_out()
		elif overlay.has_method("close"):
			overlay.close()
		else:
			overlay.hide()


## Get current app state (updated via EventBus.state_changed).
func get_current_state() -> int:
	return _current_state


# --- Overlay Management ---


func _prune_overlays() -> void:
	for i in range(_overlay_stack.size() - 1, -1, -1):
		if not is_instance_valid(_overlay_stack[i]):
			_overlay_stack.remove_at(i)


## Register an overlay (like Level Editor) for ESC handling
func register_overlay(overlay: Control) -> void:
	_prune_overlays()
	if not is_instance_valid(overlay):
		return
	if overlay not in _overlay_stack:
		_overlay_stack.push_back(overlay)


## Unregister an overlay
func unregister_overlay(overlay: Control) -> void:
	_prune_overlays()
	var idx = _overlay_stack.find(overlay)
	if idx >= 0:
		_overlay_stack.remove_at(idx)


## Check if any overlay is open
func has_open_overlay() -> bool:
	_prune_overlays()
	return _overlay_stack.size() > 0


## Get the number of open overlays. Read by tests: the Escape route's depth.
func get_overlay_count() -> int:
	_prune_overlays()
	return _overlay_stack.size()


# --- Confirmation Dialog ---


## Show a confirmation dialog and return it for await. `confirm_sound` names the sound
## the confirm button plays (AudioManager.play), for example &"leave_game".
func show_confirmation(
	title: String,
	message: String,
	confirm_text: String = "Confirm",
	cancel_text: String = "Cancel",
	confirm_callback: Callable = Callable(),
	cancel_callback: Callable = Callable(),
	confirm_style: String = "Primary",
	confirm_sound: StringName = &"confirm"
) -> Node:
	var dialog = CONFIRMATION_DIALOG_SCENE.instantiate()
	get_tree().root.add_child(dialog)
	dialog.setup(
		title,
		message,
		confirm_text,
		cancel_text,
		confirm_callback,
		cancel_callback,
		confirm_style,
		confirm_sound
	)
	return dialog


## A three-way choice: Cancel (also Escape), a Secondary alternate action, and the confirm
## action, in that order along the footer. For "Cancel / Discard / Save and leave".
func show_choice(
	title: String,
	message: String,
	confirm_text: String,
	alternate_text: String,
	cancel_text: String,
	confirm_callback: Callable,
	alternate_callback: Callable,
	cancel_callback: Callable = Callable()
) -> Node:
	var dialog = show_confirmation(
		title, message, confirm_text, cancel_text, confirm_callback, cancel_callback
	)
	dialog.add_alternate_action(alternate_text, alternate_callback)
	return dialog


## Show a danger confirmation (e.g., for delete actions)
func show_danger_confirmation(
	title: String,
	message: String,
	confirm_callback: Callable = Callable(),
	confirm_text: String = "Delete",
	cancel_text: String = "Cancel"
) -> Node:
	return show_confirmation(
		title, message, confirm_text, cancel_text, confirm_callback, Callable(), "Danger"
	)


# --- Toast Notifications ---


## Show a toast notification. `icon` (a Tabler icon name) stands in for the kind's own, in
## the kind's tint: a table event's toast wears the event's icon.
func show_toast(
	message: String,
	type: ToastContainer.ToastType = TOAST_INFO,
	duration: float = 3.0,
	icon: String = ""
) -> void:
	if is_instance_valid(_toast_container):
		_toast_container.show_toast(message, type, duration, "", Callable(), "", icon)


## Show an info toast that offers Undo, for a change undone safely instead of confirmed
## first (UI_TASTE I4: a removed token). Pressing Undo calls `undo` and dismisses the toast.
## `icon` as for show_toast.
func show_undo_toast(message: String, undo: Callable, icon: String = "") -> void:
	if is_instance_valid(_toast_container):
		_toast_container.show_toast(
			message, TOAST_INFO, ToastContainer.ACTION_DURATION, "Undo", undo, "arrow-back-up", icon
		)


## Show an info toast with one action button labeled `action_label` (for example "Keep" on the
## plants received from a host); pressing it calls `action` and dismisses the toast.
## A `tag` lets dismiss_toasts take it down when its subject changes some other way.
func show_action_toast(
	message: String,
	action_label: String,
	action: Callable,
	duration: float = 12.0,
	tag: StringName = &""
) -> void:
	if is_instance_valid(_toast_container):
		_toast_container.show_toast(
			message, TOAST_INFO, duration, action_label, action, "", "", tag
		)


## Fades out the toasts shown with `tag` (show_action_toast).
func dismiss_toasts(tag: StringName) -> void:
	if is_instance_valid(_toast_container):
		_toast_container.dismiss_tag(tag)


## Show an info toast
func show_info(message: String) -> void:
	show_toast(message, TOAST_INFO)


## Show a success toast
func show_success(message: String) -> void:
	show_toast(message, TOAST_SUCCESS)


## Show a warning toast
func show_warning(message: String) -> void:
	show_toast(message, TOAST_WARNING)


## Show an error toast
func show_error(message: String) -> void:
	show_toast(message, TOAST_ERROR)


# --- Scene Transitions ---


## Fade out the screen
func fade_out(duration: float = 0.3) -> void:
	if _transition_overlay:
		await _transition_overlay.fade_out(duration)


## Fade in the screen
func fade_in(duration: float = 0.3) -> void:
	if _transition_overlay:
		await _transition_overlay.fade_in(duration)


## Perform a transition with a callback in the middle
func transition(
	middle_callback: Callable, fade_out_duration: float = 0.3, fade_in_duration: float = 0.3
) -> void:
	if _transition_overlay:
		await _transition_overlay.transition(middle_callback, fade_out_duration, fade_in_duration)


## Check if currently transitioning
func is_transitioning() -> bool:
	return _transition_overlay and _transition_overlay.is_transitioning()


# --- Input Hints ---


## Set input hints to display
func set_hints(hints: Array) -> void:
	if _input_hints:
		_input_hints.set_hints(hints)


## Clear all input hints
func clear_hints() -> void:
	if _input_hints:
		_input_hints.clear_hints()


## Add a single input hint
func add_hint(key: String, action: String) -> void:
	if _input_hints:
		_input_hints.add_hint(key, action)


## Swap the hint on `old_key` for one on `new_key` in place (InputHints.replace_hint)
func replace_hint(old_key: String, new_key: String, action: String) -> void:
	if _input_hints:
		_input_hints.replace_hint(old_key, new_key, action)


## The caption of the base hint on `key`, "" when there is none (InputHints.action_for).
func hint_action(key: String) -> String:
	return _input_hints.action_for(key) if _input_hints else ""


## Remove an input hint
func remove_hint(key: String) -> void:
	if _input_hints:
		_input_hints.remove_hint(key)


## The camera is at the street (the eye view) or back in the orbit view: swap the play base hints
## to that view's (InputHints.set_street).
func set_street_hints(on: bool, brush_owns_keys: bool = false) -> void:
	if _input_hints:
		_input_hints.set_street(on, brush_owns_keys)


## Whether the base hints are the street's (the camera is at the eye). Read by tests.
func is_street_hints() -> bool:
	return _input_hints != null and _input_hints.is_street()


## Lay an active tool's own hints over the base ones (InputHints.set_tool_hints): they lead,
## the camera keys step out and Help stays.
func set_tool_hints(hints: Array) -> void:
	if _input_hints:
		_input_hints.set_tool_hints(hints)


## Drop the tool's hints: the base hints return in their own order.
func clear_tool_hints() -> void:
	if _input_hints:
		_input_hints.clear_tool_hints()


# --- Interface Size ---


## The player's Interface size choice: InterfaceSize.AUTO or a percent from 90 to 150.
func get_interface_size() -> int:
	return _interface_size


## Save an Interface size choice and apply it at once (Settings > Graphics).
func set_interface_size(choice: int) -> void:
	_interface_size = InterfaceSize.sanitize(choice)
	UiPreferences.save_interface_size(_interface_size)
	apply_interface_size()


## Scale the Control layer for the choice on the window's current size. Runs at startup and
## on every resize, since Auto follows the window. A headless run (GUT, the compile check)
## keeps 1.0: it has no real window, and tests lay out on the 1920x1080 canvas.
func apply_interface_size() -> void:
	if DisplayServer.get_name() == "headless":
		return
	InterfaceSize.apply(get_tree().root, _interface_size)


# --- Settings Menu ---


## Open the settings menu (SettingsMenu, loaded on demand).
func open_settings() -> Node:
	var settings := (load(SETTINGS_MENU_SCENE_PATH) as PackedScene).instantiate()
	get_tree().root.add_child(settings)
	return settings


## Open the help overlay (F1)
func open_help() -> void:
	# Guard against a rapid re-press landing while the previous instance is
	# still fading out (its animate_out() tween hasn't finished/freed it yet).
	if _help_closing:
		return
	if _help_overlay and is_instance_valid(_help_overlay):
		return
	_help_overlay = HELP_OVERLAY_SCENE.instantiate()
	get_tree().root.add_child(_help_overlay)


## Close the help overlay
func close_help() -> void:
	if _help_closing:
		return
	if _help_overlay and is_instance_valid(_help_overlay):
		_help_closing = true
		_help_overlay.animate_out()


## Called by the help overlay itself once its close animation finishes
## (see HelpOverlay._on_after_animate_out()). Clears tracking state so
## open_help() can create a fresh instance again.
func on_help_overlay_closed() -> void:
	_help_overlay = null
	_help_closing = false


## Toggle the help overlay
func toggle_help() -> void:
	if _help_overlay and is_instance_valid(_help_overlay):
		close_help()
	else:
		open_help()
