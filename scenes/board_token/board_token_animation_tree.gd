class_name BoardTokenAnimationTree
extends Node3D

## Animation tree component for BoardToken.
##
## Wraps an AnimationNodeStateMachine inside an AnimationNodeBlendTree +
## AnimationNodeTimeScale so tokens support smooth crossfades across idle, damage,
## collapse, revive, and optional one-shot emotes, plus per-character cadence scaling
## and brief local combat hitstop without disturbing builtin pack tokens.
##
## @warning Do not create with .new() - use BoardTokenAnimationTreeFactory instead.
## This class requires its scene structure to function properly.

## Emitted whenever the animation tree travels to a state (`damage01`, `down01`, `battlewait01`,
## `emote01`) so listeners like `Mpfb2TokenView` can react on the trigger frame without coupling.
signal state_requested(state_name: StringName)

## The idle clip the state machine starts in (and the model's clip of that name loops).
const IDLE := &"battlewait01"
const PLAYBACK_PARAM := &"parameters/StateMachine/playback"
const TIME_SCALE_PARAM := &"parameters/TimeScale/scale"
const HITSTOP_SCALE := 0.05
const DEFAULT_HITSTOP_S := 0.033

@export var anim_player: AnimationPlayer

## Set to true by BoardTokenAnimationTreeFactory - detects improper instantiation
var _factory_created: bool = false
var _board_token: BoardToken
var _state_machine: AnimationNodeStateMachinePlayback
## The viewport's TokenAnimationLod, which steps the tree while it is in the tree.
var _lod: TokenAnimationLod = null
var _manual_skeleton: Skeleton3D = null
var _lod_step_hook: Callable = Callable()
var _lod_mesh_hook: Callable = Callable()
var _cadence_scale: float = 1.0
var _hitstop_remaining_s: float = 0.0
var _pending_hitstop_delay_s: float = -1.0
var _pending_hitstop_dur_s: float = DEFAULT_HITSTOP_S

@onready var tree: AnimationTree = $AnimationTree


func _enter_tree() -> void:
	if not _factory_created:
		push_error(
			"BoardTokenAnimationTree: Use BoardTokenAnimationTreeFactory.create(), not .new()"
		)
	# _ready registers the first time; a token moved to a new parent registers again here.
	if is_node_ready():
		_register_lod()


func _ready() -> void:
	set_process(false)
	if anim_player:
		# Set the animation player path
		tree.anim_player = tree.get_path_to(anim_player)

		# A glTF clip carries no loop flag, so a model's idle would play once and freeze. The clip
		# is shared by every token of the model (one cached scene), and setting loop_mode emits
		# `changed` even when the value is the same, which makes every mixer playing the clip
		# drop its caches and rebuild them on its next process: written once, by the first token.
		var idle := anim_player.get_animation(IDLE) if anim_player.has_animation(IDLE) else null
		if idle != null and idle.loop_mode != Animation.LOOP_LINEAR:
			idle.loop_mode = Animation.LOOP_LINEAR
		var down := (
			anim_player.get_animation(&"down01") if anim_player.has_animation(&"down01") else null
		)
		if down != null and down.loop_mode != Animation.LOOP_LINEAR:
			down.loop_mode = Animation.LOOP_LINEAR

		# Set root_node to the model scene (AnimationPlayer's parent) where animation tracks are
		# valid. Animation tracks target paths like "Armature/Skeleton3D:bone" relative to this root.
		var model_root = anim_player.get_parent()
		if model_root:
			tree.root_node = tree.get_path_to(model_root)

		# Ensure the tree is active
		tree.active = true
		tree.set(TIME_SCALE_PARAM, _cadence_scale)
		_ensure_state_machine()
		_init_state_machine.call_deferred()
	else:
		push_warning("BoardTokenAnimationTree: anim_player not set")
	_connect_to_board_token()
	_register_lod()


## Sets playback cadence multiplier (driven by MotionProfile on MPFB2 tokens; 1.0 default).
func set_cadence_scale(scale: float) -> void:
	_cadence_scale = clampf(scale, 0.55, 1.75)
	if tree != null and _hitstop_remaining_s <= 0.0:
		tree.set(TIME_SCALE_PARAM, _cadence_scale)


## Returns the configured playback cadence multiplier.
func get_cadence_scale() -> float:
	return _cadence_scale


## Triggers a brief local hitstop (drops TimeScale near zero for ~33 ms, then restores cadence).
func trigger_hitstop(duration_s: float = DEFAULT_HITSTOP_S) -> void:
	if tree == null or not tree.active:
		return
	_hitstop_remaining_s = maxf(_hitstop_remaining_s, clampf(duration_s, 0.015, 0.066))
	tree.set(TIME_SCALE_PARAM, _cadence_scale * HITSTOP_SCALE)
	touch_lod()
	set_process(true)


## Travels cleanly into the optional one-shot `emote01` state (auto-crossfading back to idle).
func play_emote(hitstop_frames: int = 0, hitstop_norm_t: float = 0.30) -> bool:
	if anim_player == null or not anim_player.has_animation(&"emote01"):
		return false
	var sm := _ensure_state_machine()
	if sm == null:
		return false
	touch_lod()
	sm.travel(&"emote01")
	state_requested.emit(&"emote01")
	if hitstop_frames > 0:
		var clip := anim_player.get_animation(&"emote01")
		if clip != null and clip.length > 0.1:
			var norm_t := clampf(hitstop_norm_t, 0.05, 0.95) if hitstop_norm_t > 0.0 else 0.30
			_pending_hitstop_delay_s = (clip.length * norm_t) / maxf(_cadence_scale, 0.55)
			_pending_hitstop_dur_s = clampf(float(hitstop_frames) * 0.0165, 0.028, 0.045)
			set_process(true)
	return true


## Returns the underlying state machine playback object (initializing lazily if needed).
func get_playback() -> AnimationNodeStateMachinePlayback:
	return _ensure_state_machine()


## Returns the currently active state name in the state machine (empty when inactive).
func get_current_state() -> StringName:
	var sm := _ensure_state_machine()
	if sm == null:
		return &""
	return sm.get_current_node()


## Requests full-rate TokenAnimationLod stepping for FULL_HOLD_S (reactions, emotes, inertia).
func touch_lod() -> void:
	if is_instance_valid(_lod) and tree != null:
		_lod.touch(tree)


## Couples `skel` (in MODIFIER_CALLBACK_MODE_PROCESS_MANUAL), an optional pre-advance
## `step_hook(delta, is_full)`, and an optional `mesh_lod_hook(lod_level)` to this tree's
## TokenAnimationLod cadence.
func bind_manual_skeleton(
	skel: Skeleton3D, step_hook: Callable = Callable(), mesh_lod_hook: Callable = Callable()
) -> void:
	_manual_skeleton = skel
	_lod_step_hook = step_hook
	_lod_mesh_hook = mesh_lod_hook
	if is_instance_valid(_lod) and tree != null:
		_lod.set_entry_skeleton(tree, _manual_skeleton, _lod_step_hook, _lod_mesh_hook)


func _process(delta: float) -> void:
	if tree == null or not is_instance_valid(tree):
		set_process(false)
		return
	if _hitstop_remaining_s > 0.0:
		_hitstop_remaining_s -= delta
		if _hitstop_remaining_s <= 0.0:
			_hitstop_remaining_s = 0.0
			tree.set(TIME_SCALE_PARAM, _cadence_scale)
			if _pending_hitstop_delay_s < 0.0:
				set_process(false)
		return
	if _pending_hitstop_delay_s >= 0.0:
		_pending_hitstop_delay_s -= delta
		if _pending_hitstop_delay_s <= 0.0:
			_pending_hitstop_delay_s = -1.0
			trigger_hitstop(_pending_hitstop_dur_s)
	else:
		set_process(false)


## Hands the tree (and the players it reads, which play nothing themselves) to the viewport's
## animation level of detail (TokenAnimationLod).
func _register_lod() -> void:
	if anim_player == null or tree == null:
		return
	_lod = TokenAnimationLod.for_viewport(get_viewport())
	var sources: Array = [anim_player]
	var dummy := tree.get_node_or_null("Dummy")
	if dummy is AnimationMixer:
		sources.append(dummy)
	_lod.register(tree, _board_token, sources, _manual_skeleton, _lod_step_hook, _lod_mesh_hook)


func _ensure_state_machine() -> AnimationNodeStateMachinePlayback:
	if _state_machine != null:
		return _state_machine
	if tree == null:
		return null
	_state_machine = tree.get(PLAYBACK_PARAM) as AnimationNodeStateMachinePlayback
	if _state_machine == null:
		_state_machine = tree.get(&"parameters/playback") as AnimationNodeStateMachinePlayback
	return _state_machine


func _init_state_machine() -> void:
	var sm := _ensure_state_machine()
	if sm != null and sm.get_current_node() == &"":
		sm.start(&"battlewait01")


func _exit_tree() -> void:
	set_process(false)
	if is_instance_valid(_lod):
		_lod.unregister(tree)
	_lod = null
	if _board_token and is_instance_valid(_board_token):
		if _board_token.health_changed.is_connected(_on_health_changed):
			_board_token.health_changed.disconnect(_on_health_changed)


func _connect_to_board_token() -> void:
	_board_token = _find_ancestor_board_token()
	if not _board_token:
		push_warning("BoardTokenAnimationTree: No BoardToken ancestor found.")
		return

	_board_token.health_changed.connect(_on_health_changed)


func _find_ancestor_board_token() -> BoardToken:
	var node = get_parent()
	while node:
		if node is BoardToken:
			return node
		node = node.get_parent()
	return null


func _on_health_changed(new_health: int, _max_health: int, previous_health: int) -> void:
	var sm := _ensure_state_machine()
	if not sm:
		push_warning("BoardTokenAnimationTree: No state machine found.")
		return

	# A reaction plays at the full frame rate, however idle the token was.
	touch_lod()
	if new_health == 0:
		if anim_player != null and anim_player.has_animation(&"down01"):
			sm.travel(&"down01")
			state_requested.emit(&"down01")
		elif anim_player != null and anim_player.has_animation(&"damage01"):
			sm.travel(&"damage01")
			state_requested.emit(&"damage01")
	elif previous_health > new_health:
		if anim_player != null and anim_player.has_animation(&"damage01"):
			sm.travel(&"damage01")
			state_requested.emit(&"damage01")
	else:
		sm.travel(&"battlewait01")
		state_requested.emit(&"battlewait01")
