class_name TokenAnimationLod
extends Node

## Advances pack tokens' animations at a level of detail.
##
## Every animated pack token runs an AnimationTree (BoardTokenAnimationTree) whose idle loop is
## decoration, yet blending and posing its skeleton every frame costs 15-20 us of main-thread
## CPU per token per frame, 8.3 ms at 500 tokens, plus the renderer's skin update. One manager
## per viewport (for_viewport) owns those mixers, switched to the manual callback mode, and
## advances each one by the time that has passed since its last step:
## - every frame while the token is highlighted (selected or hovered), being dragged, or within
##   FULL_HOLD_S of a state change (touch: damage, down, back up), so what a player handles or a
##   reaction they trigger moves at the full frame rate;
## - at IDLE_HZ otherwise, staggered (each mixer starts at its own phase, so a crowd does not all
##   step on one frame) while the token's sphere of CULL_RADIUS_M is inside the camera frustum;
## - not at all off screen: the pose holds, and resumes from there when the token comes back.
## A mixer is posed once the moment it is registered (an advance of 0 s) and takes its first real
## step on its first due frame whether it is on screen or not: until a skeleton is posed the
## renderer skins it with identity matrices, so the mesh draws its raw bind pose, and a pack model
## whose bind pose differs from every clip would show it (Venusaur's vines run 3.9 m out of its
## mouth in the bind pose, and its bind-pose legs sink into a slope where the token ghost outlines
## them as a pale patch at its feet; a token placed or loaded off screen would keep that pose
## until it came into view, and for the frames before its first step).
## Time is conserved: a step carries the whole interval since the last, so a 30 Hz idle runs at
## its real speed, only sampled less often. The rates are constants (30 Hz on screen, paused
## off screen). The model's own AnimationPlayer (the tree's animation source) and the scene's
## Dummy player play nothing, so they go manual too.

const NODE_NAME := "TokenAnimationLod"
const META := &"token_animation_lod"
## Idle on-screen tokens step at this rate.
const IDLE_HZ := 30.0
## Full rate for this long after touch() (a reaction clip and its blend back to idle).
const FULL_HOLD_S := 2.0
## The sphere round a token's origin tested against the frustum (a large beast's half-size).
const CULL_RADIUS_M := 1.5
## Deterministic mesh LOD hysteresis thresholds: Home Ortho (13.85) uses LOD1; Close Ortho
## (<= 8.5) and Eye View (<= 12 m) keep full LOD0.
const MESH_LOD1_ORTHO_SIZE := 10.0
const MESH_LOD0_ORTHO_SIZE := 8.5
const MESH_LOD0_PERSP_DIST_M := 12.0
const MESH_LOD1_PERSP_DIST_M := 15.0

## Per entry, in parallel: the tree, its token (may be null), the time since its last step,
## the time (msec) until which it runs at full rate, an optional Skeleton3D switched to MANUAL
## modifier processing with the mixer, an optional Callable(delta, is_full) invoked on step,
## and an optional Callable(lod_level) invoked when the camera crosses the mesh LOD threshold.
var _mixers: Array[AnimationMixer] = []
var _sources: Array = []  # [AnimationMixer] the players the tree reads, made manual with it
var _tokens: Array[BoardToken] = []
var _skeletons: Array[Skeleton3D] = []
var _step_hooks: Array = []
var _mesh_lod_hooks: Array = []
var _mesh_lods := PackedInt32Array()
var _since := PackedFloat32Array()
var _full_until := PackedInt64Array()
var _full := PackedByteArray()  # 1 while the entry runs at full rate
var _stepped := PackedByteArray()  # 1 once the entry has taken a step (its first is never culled)
var _phase := 0.0


func _init() -> void:
	name = NODE_NAME
	process_priority = -10


## The manager of `viewport` (made and added on first use).
static func for_viewport(viewport: Viewport) -> TokenAnimationLod:
	var lod := _of(viewport)
	if lod == null:
		lod = TokenAnimationLod.new()
		viewport.set_meta(META, lod)
		viewport.add_child.call_deferred(lod)
	return lod


## Takes over `mixer` (the token's AnimationTree), `sources` (the players it reads, which play
## nothing themselves), and optional `skeleton` (switched to MODIFIER_CALLBACK_MODE_PROCESS_MANUAL
## so SkeletonModifier3D passes run strictly when the mixer steps) + `step_hook(delta, is_full)`.
## `token` decides its rate (null: idle rules only). The mixer and skeleton are posed at once so
## the skeleton never reaches the renderer in its bind pose (see the header).
func register(
	mixer: AnimationMixer,
	token: BoardToken,
	sources: Array = [],
	skeleton: Skeleton3D = null,
	step_hook: Callable = Callable(),
	mesh_lod_hook: Callable = Callable()
) -> void:
	if _mixers.has(mixer):
		set_entry_skeleton(mixer, skeleton, step_hook, mesh_lod_hook)
		return
	_mixers.append(mixer)
	_sources.append(sources)
	_tokens.append(token)
	_skeletons.append(skeleton)
	_step_hooks.append(step_hook)
	_mesh_lod_hooks.append(mesh_lod_hook)
	_mesh_lods.append(-1)
	# The golden-ratio sequence spreads the phases evenly whatever the count.
	_phase = fmod(_phase + 0.618034, 1.0)
	_since.append(_phase / IDLE_HZ)
	_full_until.append(0)
	_full.append(0)
	_stepped.append(0)
	_set_manual(_mixers.size() - 1, true)
	if mixer.is_inside_tree():
		mixer.advance(0.0)
		if step_hook.is_valid():
			step_hook.call(0.0, true)
		if skeleton != null and is_instance_valid(skeleton) and skeleton.is_inside_tree():
			skeleton.advance(0.0)


## Updates the manual Skeleton3D, pre-advance step hook, and optional mesh LOD hook bound to an
## already-registered mixer.
func set_entry_skeleton(
	mixer: AnimationMixer,
	skeleton: Skeleton3D,
	step_hook: Callable = Callable(),
	mesh_lod_hook: Callable = Callable()
) -> void:
	var i := _mixers.find(mixer)
	if i < 0:
		return
	var prev_skel := _skeletons[i]
	if prev_skel != skeleton and prev_skel != null and is_instance_valid(prev_skel):
		prev_skel.modifier_callback_mode_process = Skeleton3D.MODIFIER_CALLBACK_MODE_PROCESS_IDLE
	_skeletons[i] = skeleton
	_step_hooks[i] = step_hook
	_mesh_lod_hooks[i] = mesh_lod_hook
	_mesh_lods[i] = -1
	if skeleton != null and is_instance_valid(skeleton):
		skeleton.modifier_callback_mode_process = Skeleton3D.MODIFIER_CALLBACK_MODE_PROCESS_MANUAL
		if step_hook.is_valid():
			step_hook.call(0.0, true)
		if skeleton.is_inside_tree():
			skeleton.advance(0.0)


## Hands `mixer` (and any bound Skeleton3D) back its own processing and forgets it.
func unregister(mixer: AnimationMixer) -> void:
	var i := _mixers.find(mixer)
	if i < 0:
		return
	_set_manual(i, false)
	_mixers.remove_at(i)
	_sources.remove_at(i)
	_tokens.remove_at(i)
	_skeletons.remove_at(i)
	_step_hooks.remove_at(i)
	_mesh_lod_hooks.remove_at(i)
	_mesh_lods.remove_at(i)
	_since.remove_at(i)
	_full_until.remove_at(i)
	_full.remove_at(i)
	_stepped.remove_at(i)


## Full rate for `mixer` for FULL_HOLD_S from now (a state change), from the next frame.
func touch(mixer: AnimationMixer) -> void:
	var i := _mixers.find(mixer)
	if i >= 0:
		_full_until[i] = Time.get_ticks_msec() + int(FULL_HOLD_S * 1000.0)
		_full[i] = 1


## The number of mixers managed (tests, probes).
func count() -> int:
	return _mixers.size()


## The viewport's live manager, or null (a null meta default still errors, so has_meta first).
static func _of(viewport: Viewport) -> TokenAnimationLod:
	if not viewport.has_meta(META):
		return null
	var lod: Variant = viewport.get_meta(META)
	return lod as TokenAnimationLod if is_instance_valid(lod) else null


func _process(delta: float) -> void:
	step(delta, get_viewport().get_camera_3d() if is_inside_tree() else null)


## Advances the managed mixers for a frame of `delta` seen through `camera` (null: every token
## counts as on screen). Returns how many stepped (tests, probes).
func step(delta: float, camera: Camera3D) -> int:
	var period := 1.0 / IDLE_HZ
	var now := Time.get_ticks_msec()
	var planes: Array[Plane] = []
	var stepped := 0
	var is_ortho := camera != null and camera.projection == Camera3D.PROJECTION_ORTHOGONAL
	var ortho_lod := -1
	if is_ortho:
		if camera.size >= MESH_LOD1_ORTHO_SIZE:
			ortho_lod = 1
		elif camera.size <= MESH_LOD0_ORTHO_SIZE:
			ortho_lod = 0
	var cam_pos := camera.global_position if camera != null else Vector3.ZERO
	var lod0_d2 := MESH_LOD0_PERSP_DIST_M * MESH_LOD0_PERSP_DIST_M
	var lod1_d2 := MESH_LOD1_PERSP_DIST_M * MESH_LOD1_PERSP_DIST_M

	for i in _mixers.size():
		if camera != null:
			var lod_hook: Variant = _mesh_lod_hooks[i]
			if lod_hook is Callable and (lod_hook as Callable).is_valid():
				var cur_lod := _mesh_lods[i]
				var want_lod := cur_lod
				if is_ortho:
					if ortho_lod >= 0:
						want_lod = ortho_lod
					elif cur_lod < 0:
						want_lod = 0
				else:
					var tok := _tokens[i]
					if tok != null and is_instance_valid(tok) and tok.rigid_body != null:
						var d2 := tok.rigid_body.global_position.distance_squared_to(cam_pos)
						if d2 <= lod0_d2:
							want_lod = 0
						elif d2 >= lod1_d2:
							want_lod = 1
						elif cur_lod < 0:
							want_lod = 0
					elif cur_lod < 0:
						want_lod = 0
				if want_lod != cur_lod and want_lod >= 0:
					_mesh_lods[i] = want_lod
					(lod_hook as Callable).call(want_lod)

		var since := _since[i] + delta
		# An idle token is looked at only when due: step when the next frame would overshoot
		# the period by more than half a frame, so 60 fps steps every second frame rather than
		# every third. Whether it should run at full rate is asked then (a hover or a drag
		# starts at most one period late), and every frame while it does.
		if _full[i] == 0 and since + delta * 0.5 < period:
			_since[i] = since
			continue
		var mixer := _mixers[i]
		if not is_instance_valid(mixer):
			continue
		var full := _full_until[i] > now or _wants_full(_tokens[i])
		_full[i] = 1 if full else 0
		# A mixer's first step is never culled: an off-screen token takes its idle pose (its
		# state machine travels to the idle clip a frame after it is made) and then holds it.
		if not full and camera != null and _stepped[i] == 1:
			if planes.is_empty():
				planes = camera.get_frustum()
			if not _on_screen(mixer, _tokens[i], planes):
				_since[i] = 0.0
				continue
		mixer.advance(since)
		var hook: Variant = _step_hooks[i]
		if hook is Callable and (hook as Callable).is_valid():
			(hook as Callable).call(since, full)
		var skel := _skeletons[i]
		if skel != null and is_instance_valid(skel) and skel.is_inside_tree():
			skel.advance(since)
		_since[i] = 0.0
		_stepped[i] = 1
		stepped += 1
	return stepped


static func _wants_full(token: BoardToken) -> bool:
	if token == null or not is_instance_valid(token):
		return false
	if token.is_highlighted:
		return true
	var drag := token.get_dragging_object()
	return drag != null and drag.is_being_dragged()


static func _on_screen(mixer: AnimationMixer, token: BoardToken, planes: Array[Plane]) -> bool:
	var at: Vector3
	if token != null and is_instance_valid(token) and token.rigid_body != null:
		at = token.rigid_body.global_position
	else:
		var parent := mixer.get_parent() as Node3D
		if parent == null or not parent.is_inside_tree():
			return true
		at = parent.global_position
	for plane in planes:
		if plane.distance_to(at) > CULL_RADIUS_M:
			return false
	return true


func _set_manual(i: int, manual: bool) -> void:
	var mode := (
		AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
		if manual
		else AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_IDLE
	)
	if is_instance_valid(_mixers[i]):
		_mixers[i].callback_mode_process = mode
	for source in _sources[i]:
		if is_instance_valid(source):
			(source as AnimationMixer).callback_mode_process = mode
	var skel := _skeletons[i]
	if skel != null and is_instance_valid(skel):
		skel.modifier_callback_mode_process = (
			Skeleton3D.MODIFIER_CALLBACK_MODE_PROCESS_MANUAL
			if manual
			else Skeleton3D.MODIFIER_CALLBACK_MODE_PROCESS_IDLE
		)
