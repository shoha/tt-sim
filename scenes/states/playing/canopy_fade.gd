class_name CanopyFade
extends RefCounted

## The canopy fades that remain: the brush window and the cut (authoring tools) and the eye
## view's near fade. The view-centre window (the crowns standing in front of the ground at the
## view centre dissolving over a soft round window in the middle of the screen; Settings > Canopy
## fade, default off) was removed on 2026-11-16 (owner decision, review board d_canopy): the token
## ghost and the map pins carry the find-a-covered-token job, and the window was a discard that kept
## the painted crown masses off their discard-free shader whenever it was on. The camera's global
## shader parameters (canopy_fade_view, the brush, the cut, the eye) are written here once a frame
## by publish() and reach every tree material at once.
##
## The eye view (a perspective camera, EyeView): publish() takes the eye (EyeCanopy has the
## maths): a near fade thins every crown within a few metres of the eye, and the same global
## carries the eye to the token ghost's range fade.
##
## The camera's near plane stands clear of every canopy (CameraController
## _hold_near_plane_over_canopies), so a dense forest fills the frame close to the ground; the
## near fade (eye view) and the brush window (authoring) are what open it.
##
## The brush window: a map brush whose mode `fades` (BrushTool, BrushMode.fade_focus) opens
## the canopy over its ring by the same law, card by card with the trunks kept, in a soft
## round window of the ring's reach (set_brush; the shader's canopy_brush). It grows from
## the ring's centre over BRUSH_OPEN_S and, once let go (clear_brush), closes back in from
## its edge over BRUSH_CLOSE_S, so the crowns grow back rather than pop. It used to be a
## token entry of a per-token occlusion fade (removed 2026-11-15), whose per-pixel screen door
## dithered whole trees, trunks included, so a cleared ring's neighbours read as half erased.
##
## The cut (set_cut; the shader's canopy_cut): one authoring piece (the Village tool's picked
## piece) clears every tree part, trunks and stems included, round it: a soft disc on the ground
## round the piece and the soft column between it and the camera. The brush window keeps a
## bush's stems by design, which left a picked barrel standing among bare stems
## (villages5b, 2026-11-03). It opens and closes over the brush window's times. Off while no
## mode asks for it (BrushMode.fade_cut), so play never sees it.

## Global shader parameters (project.godot [shader_globals]).
## xyz the camera's back axis (the shaders' mark of the camera's own pass).
const GLOBAL_VIEW := &"canopy_fade_view"
const GLOBAL_BRUSH := &"canopy_brush"
const GLOBAL_CUT := &"canopy_cut"
## xyz the eye, w the map scale in the eye view, 0 otherwise (EyeCanopy).
const GLOBAL_EYE := &"canopy_eye"
## The map scale while the eye view's near grass is on, 0 otherwise (EyeCanopy GRASS_*).
const GLOBAL_EYE_GRASS := &"eye_grass"
## How long the brush window takes to open and to close, in seconds.
const BRUSH_OPEN_S := 0.15
const BRUSH_CLOSE_S := 0.4
## How long an open window takes to close before it opens at a new place it hops to (set_brush):
## the hop's whole ease is this and BRUSH_OPEN_S, about 0.4 s, never a one-frame jump.
const BRUSH_HOP_S := 0.25
## The most the steady window's ease moves in one frame (step_steady), so it spans at least 14
## frames however long a frame takes: the press costs two or three long frames (30, 60 and 41 ms in
## round 16's b_pond film), which fed whole into the ease opened the cutaway half way in one frame.
const STEADY_MAX_STEP := 1.0 / 14.0
## The cut's shape, as the shader's CANOPY_CUT_* (tests pin the pair): leaf cards are full inside
## CUT_INNER of the radius, bark is full out to the radius and gone by CUT_BARK times it, and the
## column to the camera starts CUT_BEHIND_M behind the piece (docs/systems/villages.md quotes
## 0.6 and 1.5).
const CUT_INNER := 0.6
const CUT_BARK := 1.5
const CUT_BEHIND_M := 0.5

## False holds the eye view's near fade and the ghost's range fade off (EyeCanopy), the way the
## orbit view has them; on by default. A switch for render probes (before and after stills).
static var eye_fade_enabled := true
## False holds the eye view's near grass off (EyeCanopy GRASS_*: thinned, softened tufts near the
## eye); on by default. A switch for render probes (before and after stills, the cost A/B).
static var eye_grass_enabled := true
## False lets the brush window jump to a far new centre in one frame, as before card tree-settle (a
## switch for the films' before half).
static var hop_ease := true
## True: a brush opens its window only while a press is held, never on hover (card tree-settle
## round 16, every window mode); false is the window before it (the films' "today" half).
static var held_only := true

static var _last_view := Vector4(INF, INF, INF, INF)
static var _last_brush := Vector4(INF, INF, INF, INF)
static var _last_eye := Vector4(INF, INF, INF, INF)
static var _last_eye_grass := INF
## The brush window asked for: (ground centre, radius in metres), w 0 when let go; the last
## centre and radius stay while it closes.
static var _brush_asked := Vector4.ZERO
static var _brush_window := Vector4.ZERO
## How far the window is open, 0 to 1.
static var _brush_open := 0.0
## The window a hop waits to open (set_brush), w 0 when none.
static var _brush_hop := Vector4.ZERO
static var _last_cut := Vector4(INF, INF, INF, INF)
## The cut asked for and the last one held while it closes, as the brush window's.
static var _cut_asked := Vector4.ZERO
static var _cut_window := Vector4.ZERO
static var _cut_open := 0.0
## The steady window of the cutaway and parting modes (step_steady): where it shows (centre, full
## radius) and how far it has eased in, 0 to 1.
static var _shown := Vector4.ZERO
static var _shown_open := 0.0

## Card canopy-water (a probe: two options for the owner, both off by default). A river or pond
## drawn through a forest vanished under the canopy once the pen lifted, because the cutaway closed
## about 0.45 s after the release (water audit 1203). Both options read the stroke's TRAIL: the
## centres the pressed brush passed, `trail_step_m` apart, its current centre last (`_trail`,
## (centre, radius)). A, probe_linger: the cutaway opens along the whole trail (the shaders'
## tree_cutaway measures to the trail's segments instead of the brush's centre, same soft
## oval), stays open
## `linger_hold_s` after the release, then closes over `linger_close_s`.
## B, probe_canopy: the released trail stays as lasting water (`_ways`), and the trees whose crowns
## overhang it lean and shrink their crowns away from it (the shaders' tree_make_way), the nearest
## first, from `way_delay_s` after the release, on the give-way's ease.
## painter_trees pushes the uniforms whenever `water_version` moves (water_params).
static var probe_linger := false
static var probe_canopy := false
static var trail_step_m := 1.5
static var linger_hold_s := 3.0
static var linger_close_s := 1.5
static var way_delay_s := 0.6
static var water_version := 0
static var _trail := PackedVector4Array()
## A's strength, 0 to 1 (linear; published as a smoothstep) and the seconds it still holds open.
static var _trail_open := 0.0
static var _linger_left := 0.0
## B: (x, z, half width, start second), the half width negative on a stroke's first point.
static var _ways := PackedVector4Array()
static var _way_clock := 0.0
static var _way_until := 0.0


## Opens the brush window over the ground point `centre` with radius `radius` (metres in the
## view plane), or moves it there while it is open.
static func set_brush(centre: Vector3, radius: float) -> void:
	if radius > 0.0 and (probe_linger or probe_canopy):
		_trail_add(centre, radius, _brush_asked.w <= 0.0)
	_brush_asked = Vector4(centre.x, centre.y, centre.z, maxf(radius, 0.0))
	if _brush_asked.w <= 0.0:
		return
	if hop_ease and _brush_open > 0.0 and hops(_brush_window, _brush_asked):
		_brush_hop = _brush_asked
		return
	_brush_hop = Vector4.ZERO
	_brush_window = _brush_asked


## Lets the brush window close (it shrinks back over BRUSH_CLOSE_S).
static func clear_brush() -> void:
	if _brush_asked.w > 0.0 and _trail.size() > 0:
		_trail_release()
	_brush_asked = Vector4.ZERO
	_brush_hop = Vector4.ZERO


## Shuts the brush, steady and cut windows at once, with no ease, and makes the next publish push
## them again. The windows are static, so they outlive a map and a test: a window left part open
## eases shut only as later frames step it (one STEADY_MAX_STEP a frame for the steady window).
static func reset_windows() -> void:
	_brush_asked = Vector4.ZERO
	_brush_window = Vector4.ZERO
	_brush_hop = Vector4.ZERO
	_brush_open = 0.0
	_cut_asked = Vector4.ZERO
	_cut_window = Vector4.ZERO
	_cut_open = 0.0
	_shown = Vector4.ZERO
	_shown_open = 0.0
	_last_brush = Vector4(INF, INF, INF, INF)
	_last_cut = Vector4(INF, INF, INF, INF)


## Whether a window open at `from` would jump to reach `to` (centre, radius): its centre moves
## further than the larger radius (a new stroke elsewhere, a scripted cursor), not a brush gliding
## on. Pure.
static func hops(from: Vector4, to: Vector4) -> bool:
	var d := Vector3(to.x - from.x, to.y - from.y, to.z - from.z).length()
	return d > maxf(from.w, to.w)


## Whether the brush window is asked for (it may still be opening); the painted trees' duck
## (PainterTreeSettle.brush) reads it each frame.
static func brush_asked() -> Vector4:
	return _brush_asked


## The camera's back axis as last published (the brush window's column), zero before any.
static func view_back() -> Vector3:
	if not is_finite(_last_view.x):
		return Vector3.ZERO
	return Vector3(_last_view.x, _last_view.y, _last_view.z)


## The brush window after `seconds` more of opening or closing: (centre, radius scaled by how
## far it is open), zero once shut. Advances the window's state.
static func step_brush(seconds: float) -> Vector4:
	if _brush_hop.w > 0.0:
		# A hop: the window closes where it stands over BRUSH_HOP_S, then opens at the new place.
		_brush_open = clampf(_brush_open - maxf(seconds, 0.0) / BRUSH_HOP_S, 0.0, 1.0)
		if _brush_open <= 0.0:
			_brush_window = _brush_hop
			_brush_hop = Vector4.ZERO
		return scaled(_brush_window, _brush_open)
	_brush_open = opened(_brush_open, _brush_asked.w > 0.0, seconds)
	return scaled(_brush_window, _brush_open)


## The steady window (PainterTreeSettle.window_mode cutaway and parting) after `seconds` more:
## (centre, full radius) while it shows, zero once shut. Its strength (steady_strength) eases in
## over `in_s` and out over `out_s`, never more than STEADY_MAX_STEP a frame; it follows a gliding
## brush, and at a far new place (a hop) it eases out where it stands before it opens there, so it
## never jumps. Advances its state.
static func step_steady(seconds: float, in_s: float, out_s: float) -> Vector4:
	var asked := _brush_asked
	if asked.w > 0.0 and (_shown_open <= 0.0 or not hops(_shown, asked)):
		_shown = asked
	var opening := asked.w > 0.0 and _shown == asked
	var rate := 1.0 / maxf(in_s if opening else out_s, 0.001)
	var step := minf(rate * maxf(seconds, 0.0), STEADY_MAX_STEP)
	_shown_open = clampf(_shown_open + (step if opening else -step), 0.0, 1.0)
	return _shown if _shown_open > 0.0 else Vector4.ZERO


## The steady window's strength, 0 to 1 (a smoothstep of its ease, so no frame carries more than
## 1.5 / (frames of the ease) of the change).
static func steady_strength() -> float:
	return smoothstep(0.0, 1.0, _shown_open)


## How far out the cutaway's disc edge stands at strength `strength`, as a share of its full radius:
## sqrt, so the open area (front squared) grows and shrinks with the eased strength and each frame
## opens or closes a thin band at the edge (card tree-settle round 18; the shader's tree_cutaway
## computes `front = r * sqrt(s)`, a test pins the pair). Pure.
static func cutaway_front(strength: float) -> float:
	return sqrt(clampf(strength, 0.0, 1.0))


## Cuts every tree part (trunks and stems too) round the ground point `centre` out to `radius`
## metres, or moves the cut there while it is held; a radius of 0 lets it close.
static func set_cut(centre: Vector3, radius: float) -> void:
	_cut_asked = Vector4(centre.x, centre.y, centre.z, maxf(radius, 0.0))
	if _cut_asked.w > 0.0:
		_cut_window = _cut_asked


## Lets the cut close (it shrinks back over BRUSH_CLOSE_S).
static func clear_cut() -> void:
	_cut_asked = Vector4.ZERO


## Whether any tree fade shows now: the brush or the cut last published with a w above 0
## (nothing published yet is not live). Only authoring raises either, so play never does. The
## painted trees' discard-free crown masses read it, because only the full shader fades
## (painter-perf-blockin).
static func live() -> bool:
	for window: Vector4 in [_last_brush, _last_cut]:
		if is_finite(window.w) and window.w > 0.0:
			return true
	return false


## Whether the cut is asked for (it may still be opening). For tests.
static func cut_asked() -> Vector4:
	return _cut_asked


## The cut after `seconds` more of opening or closing, as step_brush. Advances its state.
static func step_cut(seconds: float) -> Vector4:
	_cut_open = opened(_cut_open, _cut_asked.w > 0.0, seconds)
	return scaled(_cut_window, _cut_open)


## How far a window that was `open` (0 to 1) is open `seconds` later, opening over BRUSH_OPEN_S
## while `opening`, else closing over BRUSH_CLOSE_S. Pure.
static func opened(open: float, opening: bool, seconds: float) -> float:
	var rate := 1.0 / (BRUSH_OPEN_S if opening else BRUSH_CLOSE_S)
	return clampf(open + (rate if opening else -rate) * maxf(seconds, 0.0), 0.0, 1.0)


## The window `window` (centre, radius) with its radius eased by how far it is `open`; zero once
## shut. Pure.
static func scaled(window: Vector4, open: float) -> Vector4:
	if open <= 0.0:
		return Vector4.ZERO
	return Vector4(window.x, window.y, window.z, window.w * smoothstep(0.0, 1.0, open))


## Writes the fade's globals for `camera`: the brush window and the cut `seconds` on, the camera's
## back axis (the shaders' mark of the camera's own pass) and, for a perspective camera, the eye
## view's globals. Only pushes values that changed.
static func publish(camera: Camera3D, seconds: float = 0.0) -> void:
	var brush := step_brush(seconds)
	var ease := PainterTreeSettle.window_ease(PainterTreeSettle.window_mode)
	var strength := 0.0
	if ease != Vector2.ZERO:
		# The cutaway and the parting canopy: the window at its full radius, its strength eased
		# (canopy_fade_view.w).
		brush = step_steady(seconds, ease.x, ease.y)
		strength = steady_strength()
		if probe_linger and _trail.size() > 0:
			# A: the trail holds the window open past the release, the ring's radius at its last point.
			_step_linger(seconds)
			if _trail_open > 0.0:
				brush = _trail[_trail.size() - 1]
				strength = maxf(strength, smoothstep(0.0, 1.0, _trail_open))
	if probe_canopy:
		_way_clock += maxf(seconds, 0.0)
		if _way_clock <= _way_until + maxf(seconds, 0.0):
			water_version += 1
	if brush != _last_brush:
		_last_brush = brush
		RenderingServer.global_shader_parameter_set(GLOBAL_BRUSH, brush)
	var cut := step_cut(seconds)
	if cut != _last_cut:
		_last_cut = cut
		RenderingServer.global_shader_parameter_set(GLOBAL_CUT, cut)
	var back := camera.global_basis.z.normalized()
	if camera.projection == Camera3D.PROJECTION_PERSPECTIVE:
		_publish_eye(camera)
	else:
		_push_eye(Vector4.ZERO)
		_push_eye_grass(0.0)
	# w: the steady window's strength (0 in the other modes).
	_push_view(Vector4(back.x, back.y, back.z, strength))


## The probes' tree uniforms (card canopy-water): A's trail while probe_linger is on, B's lasting
## water and its clock, each array padded to the shaders' size (32 and 64).
static func water_params() -> Dictionary:
	var trail := _trail.duplicate() if probe_linger else PackedVector4Array()
	var trail_n := trail.size()
	trail.resize(32)
	var ways := _ways.duplicate()
	var ways_n := ways.size()
	ways.resize(64)
	return {
		&"canopy_trail": trail,
		&"canopy_trail_n": float(trail_n),
		&"canopy_ways": ways,
		&"canopy_ways_n": float(ways_n),
		&"canopy_way_clock": _way_clock,
	}


## Adds the pressed brush's centre to the trail (a new stroke when `fresh`): a new point once the
## brush is `trail_step_m` past the one before the last, else the last point follows the brush, so
## the trail always ends at the ring. Halves the points past 32, keeping the last.
static func _trail_add(centre: Vector3, radius: float, fresh: bool) -> void:
	if fresh:
		_trail.clear()
	var point := Vector4(centre.x, centre.y, centre.z, radius)
	var n := _trail.size()
	var before := _trail[n - 2] if n >= 2 else Vector4.INF
	if n >= 2 and Vector3(before.x, before.y, before.z).distance_to(centre) < trail_step_m:
		_trail[n - 1] = point
	else:
		_trail.append(point)
	if _trail.size() > 32:
		var kept := PackedVector4Array()
		for i in range(0, _trail.size() - 1, 2):
			kept.append(_trail[i])
		kept.append(_trail[_trail.size() - 1])
		_trail = kept
	water_version += 1


## The pen lifted from a stroke with a trail: A holds the trail open, B keeps it as lasting water
## (half width 0.6 of the ring, the first point's negative) whose trees make way from
## `way_delay_s` on.
static func _trail_release() -> void:
	_linger_left = linger_hold_s
	if not probe_canopy:
		return
	var start := _way_clock + way_delay_s
	for i in _trail.size():
		var p := _trail[i]
		_ways.append(Vector4(p.x, p.z, p.w * (-0.6 if i == 0 else 0.6), start))
	while _ways.size() > 64:
		_ways.remove_at(0)
	# The trees' ease (1.2 s) and its stagger (0.5 s) run out before the clock stops moving.
	_way_until = start + 1.8
	water_version += 1


## A's strength after `seconds` more: it follows the pen's ease while pressed, holds for
## `linger_hold_s` after the release, then closes over `linger_close_s` (at most STEADY_MAX_STEP a
## frame); the trail is dropped once shut.
static func _step_linger(seconds: float) -> void:
	var dt := maxf(seconds, 0.0)
	if _brush_asked.w > 0.0:
		_trail_open = _shown_open
		_linger_left = linger_hold_s
		return
	if _linger_left > 0.0:
		_linger_left -= dt
		return
	_trail_open = maxf(_trail_open - minf(dt / maxf(linger_close_s, 0.001), STEADY_MAX_STEP), 0.0)
	if _trail_open <= 0.0:
		_trail.clear()
		water_version += 1


## The eye view's fade (a perspective camera; EyeCanopy has the maths): `canopy_eye` carries the
## eye and the map scale for the near fade and the ghost range.
static func _publish_eye(camera: Camera3D) -> void:
	var scale := map_scale(camera)
	var eye := camera.global_position
	_push_eye(Vector4(eye.x, eye.y, eye.z, scale if eye_fade_enabled else 0.0))
	_push_eye_grass(scale if eye_grass_enabled else 0.0)


## The map's scale (world metres per map metre) as the eye sees it: the "LevelMap" under the
## camera's viewport's MapContainer, 1 with no map or a camera outside the game map.
static func map_scale(camera: Camera3D) -> float:
	var holder := camera.get_parent()
	var viewport := holder.get_parent() if holder != null else null
	var map := viewport.get_node_or_null("MapContainer/LevelMap") as Node3D if viewport else null
	if map == null:
		return 1.0
	return maxf(map.global_transform.basis.get_scale().x, 0.0001)


## Pushes the eye global when it changed (w 0: not the eye view).
static func _push_eye(eye: Vector4) -> void:
	if eye != _last_eye:
		_last_eye = eye
		RenderingServer.global_shader_parameter_set(GLOBAL_EYE, eye)


## Pushes the near grass global when it changed (the map scale, 0: off).
static func _push_eye_grass(scale: float) -> void:
	if scale != _last_eye_grass:
		_last_eye_grass = scale
		RenderingServer.global_shader_parameter_set(GLOBAL_EYE_GRASS, scale)


## Pushes the view global when it changed.
static func _push_view(view: Vector4) -> void:
	if view != _last_view:
		_last_view = view
		RenderingServer.global_shader_parameter_set(GLOBAL_VIEW, view)
