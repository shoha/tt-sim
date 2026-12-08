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
## Card canopy-water C: the shaders' TREE_CUTAWAY_R (the window's front over the radius), and the
## water dressing's bed byte from which a sample counts as water (rest_points).
const CUTAWAY_R := 1.3
const REST_BED := 128
## canopy-rest: the trail starts thinning past this many points (of the shaders' 32), and a
## thinned point slides onto its neighbours' chord over TRAIL_SLIDE_S before it goes.
const TRAIL_SOFT_CAP := 24
const TRAIL_SLIDE_S := 0.5
## Round 12: probe_rest's modes (rest_mode), C' and D's lantern.
const REST_CLEAR := 0
const REST_LANTERN := 1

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

## Card canopy-water. A river or pond drawn through a forest vanished under the canopy once the pen
## lifted, because the cutaway closed about 0.45 s after the release (water audit 1203). A, linger
## (ON by default; the owner approved it on 2026-12-03, board 169: "Good"): while a Water stroke
## is held the cutaway opens along its TRAIL (the centres the pressed brush passed, `trail_step_m`
## apart, its current centre last; the shaders' trail_across measures to the trail's segments,
## same soft oval), stays open
## `linger_hold_s` after the release, then closes over `linger_close_s`. Every opening eases at the
## close's rate: the window's envelope (`_trail_open`) and each point's own open share (the trail's
## w), so a point the pen jumps to opens over linger_close_s, never in one frame (critic r1 P1-1). A
## close starts only once the window has been unwanted for `linger_debounce_s`, and a press within
## the linger goes on the same trail, as a new piece (P1-2's blink).
## C, probe_rest (with A; an unfinished spike, OFF by default, still in progress): after the hold
## the window settles over `rest_settle_s` to a thin one along the released water itself, found in
## the document's water (rest_points: each
## trail point moved into the water's cross-section, `rest_share` of its width, in its middle;
## `rest_near`, off since round 6, slides it against a shore instead: on the river it lost the
## winding stream and on the pond it left a thin bar; round 7 widened the share from 0.4 to
## 0.55, since v5's river stream was 0.32 of the new water against v3's 0.61), and stays while
## the Water tool is
## active (`water_tool`, set by the brush tool each frame); with another tool or in play it
## closes softly. Each point keeps
## the ring radius it was drawn with, and a rested piece keeps its window when a new stroke
## starts (round 4: a press used to resize and re-open every rested window). painter_trees
## pushes the trail whenever `water_version` moves (water_params).
## Round 12: probe_rest's two answers. REST_CLEAR is C' (the settled water clears whole crowns, the
## gate's disc fixed at each crown's top). REST_LANTERN is D, the hover lantern: nothing clears at
## rest (the trail closes as A's); while the Water tool is up the soft cutaway window follows the
## cursor without a press (the steady window, drawn as one more trail piece while a trail shows), so
## the author sees the water wherever they point, and it eases shut when the tool is put away
## (REST_CLEAR and REST_LANTERN, with the constants above).
static var linger := true
static var probe_rest := false
static var rest_mode := REST_CLEAR
static var rest_near := false
static var trail_step_m := 1.5
static var linger_hold_s := 3.0
static var linger_close_s := 1.5
static var linger_debounce_s := 0.3
static var rest_settle_s := 1.5
static var rest_share := 0.55
static var water_tool := false
static var water_doc: MapDocument = null
static var water_version := 0
## The trail: (centre, open share 0 to 1 of the point's own radius) per point, a piece's first
## point stored as -1 - share.
static var _trail := PackedVector4Array()
## Per trail point: (its own ring radius, the share it opens to, 1 once rested else 0).
static var _trail_meta := PackedVector3Array()
## The largest ring radius on the trail, published while it shows; trail_points scales each
## point's share by its own radius over this one, so a new radius resizes no earlier window.
static var _trail_r := 0.0
## C: the rest window, (centre, open share) per trail point, empty until found; its settle 0 to 1.
static var _rest := PackedVector4Array()
static var _rest_t := 0.0
## A's envelope, 0 to 1 (linear; published as a smoothstep), the seconds the hold still keeps it
## open, the seconds it has been unwanted, and whether the next press starts a new piece.
static var _trail_open := 0.0
static var _linger_left := 0.0
static var _unwanted_s := 0.0
static var _let_go_s := 0.0
static var _piece := false
## Whether the brush is pressed (a hover window under the lantern is asked but not pressed; with
## the lantern off it is the same as an asked window).
static var _press := false
## D: the lantern as the trail draws it (a piece's lone first point, share already scaled; w 0 when
## none) and the factor every real trail point's share takes beside it.
static var _lamp := Vector4.ZERO
static var _trail_k := 1.0


## Whether D's lantern is on: probe_rest in REST_LANTERN mode (the window then eases shut by itself
## once the tool is put away, so this does not read water_tool).
static func lantern() -> bool:
	return probe_rest and rest_mode == REST_LANTERN


## Opens the brush window over the ground point `centre` with radius `radius` (metres in the
## view plane), or moves it there while it is open. `press` false is a hover (D's lantern): it opens
## the window but never draws the trail, and ends a held stroke as a release does.
static func set_brush(centre: Vector3, radius: float, press: bool = true) -> void:
	var now := radius > 0.0 and (press or not lantern())
	if now and linger and water_tool:
		_trail_add(centre, radius)
	elif _press and _trail.size() > 0:
		_release_trail()
	_press = now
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
	if _press and _trail.size() > 0:
		_release_trail()
	_press = false
	_brush_asked = Vector4.ZERO
	_brush_hop = Vector4.ZERO


## A: the hold runs from the release; a press again goes on as a new piece.
static func _release_trail() -> void:
	_linger_left = linger_hold_s
	_let_go_s = 0.0
	_piece = true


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
	_trail.clear()
	_trail_meta.clear()
	_trail_r = 0.0
	_rest.clear()
	_trail_open = 0.0
	_linger_left = 0.0
	_unwanted_s = 0.0
	_piece = false
	_press = false
	_lamp = Vector4.ZERO
	_trail_k = 1.0
	water_version += 1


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
		var lamp := brush if lantern() else Vector4.ZERO
		var lamp_s := strength
		var was_lamp := _lamp
		_lamp = Vector4.ZERO
		_trail_k = 1.0
		if linger and _trail.size() > 0:
			# A: the trail's own envelope, at the ring's radius at its head, replaces the steady window.
			step_trail(seconds)
			if _trail.size() > 0:
				var head := _trail[_trail.size() - 1]
				brush = Vector4(head.x, head.y, head.z, _trail_r)
				strength = smoothstep(0.0, 1.0, _trail_open)
				if lamp.w > 0.0 and lamp_s > 0.0:
					brush = _light_trail(brush, strength, lamp, lamp_s)
					strength = maxf(strength, lamp_s)
		if _lamp != was_lamp:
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


## D: joins the lantern `lamp` (the steady window, strength `lamp_s`) to the showing trail, whose
## window is `brush` at strength `trail_s`: the published window takes the larger radius and
## strength, and each share is rescaled so every piece keeps its own size (the cutaway's front is
## the radius times the square root of the strength). Sets _lamp and _trail_k; returns the window.
static func _light_trail(brush: Vector4, trail_s: float, lamp: Vector4, lit: float) -> Vector4:
	var lamp_s := lit
	var r := maxf(brush.w, lamp.w)
	var s := maxf(trail_s, lamp_s)
	_trail_k = brush.w / r * sqrt(trail_s / s)
	var share := lamp.w / r * sqrt(lamp_s / s)
	_lamp = trail_point(Vector3(lamp.x, lamp.y, lamp.z), share, true)
	return Vector4(brush.x, brush.y, brush.z, r)


## The probe's tree uniforms (card canopy-water): A's trail as drawn (trail_points) while
## linger is on, padded to the shaders' 32.
static func water_params() -> Dictionary:
	var trail := trail_points() if linger else PackedVector4Array()
	var trail_n := trail.size()
	trail.resize(32)
	var rest := trail_rest() if linger else PackedFloat32Array()
	var rest_on := 0.0
	for w in rest:
		rest_on = maxf(rest_on, w)
	rest.resize(32)
	var rest_at := trail_rest_at() if linger else PackedVector4Array()
	rest_at.resize(32)
	return {
		&"canopy_trail": trail,
		&"canopy_trail_n": float(trail_n),
		&"canopy_trail_rest": rest,
		&"canopy_rest_at": rest_at,
		&"canopy_rest_on": rest_on,
	}


## Card canopy-rest: each trail point's rest weight as the shaders read it (canopy_trail_rest): 1
## for a rested point, the settle's smoothstep for a point settling onto the water, 0 while live.
## A rested segment opens whole crowns (tree_rest_gate) where a live one cuts a band.
static func trail_rest() -> PackedFloat32Array:
	var out := PackedFloat32Array()
	var e := smoothstep(0.0, 1.0, _rest_t) if _rest.size() == _trail.size() else 0.0
	for i in _trail.size():
		var rested := i < _trail_meta.size() and _trail_meta[i].z > 0.5
		out.append(1.0 if rested else e)
	return out


## Round 10: each trail point's rested water as the shaders read it (canopy_rest_at): the centre
## its window settles to (the rest target while C settles, so the gate stays put; the point itself
## once rested) and, in w, the water's half width there in metres (the rest share's window over
## rest_share; 0 where the point found no water).
static func trail_rest_at() -> PackedVector4Array:
	var out := PackedVector4Array()
	var settling := _rest.size() == _trail.size()
	for i in _trail.size():
		var p := _rest[i] if settling else _trail[i]
		var share := p.w if settling else open_of(p)
		var radius := _trail_meta[i].x if i < _trail_meta.size() else 0.0
		var half := share * CUTAWAY_R * radius / maxf(rest_share, 0.01)
		out.append(Vector4(p.x, p.y, p.z, half))
	return out


## The shaders' tree_rest_gate (painter_tree.gdshaderinc) on the CPU, for tests; keep the two in
## step (round 11: the crown's upper part on screen). The gate of a tree whose foot
## is `origin` and height scale `scale`, over `trail` (trail_point; only its piece starts are read)
## with rest weights `rest` (trail_rest) and rested water `rest_at` (trail_rest_at), `back` the
## camera's back axis, `reach` the brush radius (the depth gate's span), `strength` the window's and
## `crown_shape` the tree's crown in local metres (the shader's tree_rest_crown: radius, lowest
## and highest centre of its disc; the default is a tree without a box). Pure.
static func rest_gate(
	origin: Vector3,
	scale: float,
	trail: PackedVector4Array,
	rest: PackedFloat32Array,
	rest_at: PackedVector4Array,
	back: Vector3,
	reach: float,
	strength: float = 1.0,
	crown_shape: Vector3 = Vector3(1.5, 4.5, 4.5)
) -> float:
	const OVER := 0.5
	const SOFT := 0.25
	const LEAD := 0.6
	var up_p := Vector3.UP - back * back.y
	var radius := crown_shape.x * scale
	var crown := origin + Vector3(0.0, crown_shape.z * scale, 0.0)
	var gate := 0.0
	for i in mini(mini(trail.size(), rest.size()), rest_at.size()):
		var ia := i if is_start(trail[i]) else maxi(i - 1, 0)
		var ra := rest_at[ia]
		var a := Vector3(ra.x, ra.y, ra.z)
		var ab := Vector3(rest_at[i].x, rest_at[i].y, rest_at[i].z) - a
		var ab_p := ab - back * ab.dot(back)
		var t := clampf((crown - a).dot(ab_p) / maxf(ab_p.dot(ab_p), 1.0e-6), 0.0, 1.0)
		var w := lerpf(rest[ia], rest[i], t)
		var span := lerpf(ra.w, rest_at[i].w, t)
		if w <= 0.001 or span <= 0.001:
			continue
		var d := origin - (a + ab * t)
		var d_p := d - back * d.dot(back)
		var h := -d_p.dot(up_p) / maxf(up_p.dot(up_p), 1.0e-6)
		d.y += clampf(h, crown_shape.y * scale, crown_shape.z * scale)
		var ahead := d.dot(back)
		var across := (d - back * ahead).length()
		var edge := span + OVER * radius
		var g := 1.0 - smoothstep(edge - SOFT, edge + SOFT, across)
		gate = maxf(gate, g * smoothstep(-reach, 0.0, ahead) * smoothstep(0.0, LEAD, w))
	return gate * smoothstep(0.0, 1.0, strength)


## A's envelope, 0 to 1 (linear). For tests.
static func trail_open() -> float:
	return _trail_open


## The ring radius published while the trail shows (the largest on it). For tests.
static func trail_radius() -> float:
	return _trail_r


## The trail as the shaders draw it: during C's settle each point eased from the trail toward its
## rest (centre and open share on a smoothstep of the settle), a piece's first point kept marked,
## and each share scaled by the point's own radius over the published one (trail_radius).
static func trail_points() -> PackedVector4Array:
	var settled := _settled()
	if _trail_r <= 0.0 or _trail_meta.size() != settled.size():
		return settled
	var out := PackedVector4Array()
	for i in settled.size():
		var p := settled[i]
		var share := open_of(p) * _trail_meta[i].x / _trail_r * _trail_k
		out.append(trail_point(Vector3(p.x, p.y, p.z), share, is_start(p)))
	if _lamp != Vector4.ZERO and out.size() < 32:
		# D: the lantern, one more piece of a lone point.
		out.append(_lamp)
	return out


## The trail with C's settle applied, each share still of the point's own radius.
static func _settled() -> PackedVector4Array:
	if _rest.size() != _trail.size():
		return _trail
	var e := smoothstep(0.0, 1.0, _rest_t)
	var out := PackedVector4Array()
	for i in _trail.size():
		var p := _trail[i]
		var q := _rest[i]
		var at := Vector3(p.x, p.y, p.z).lerp(Vector3(q.x, q.y, q.z), e)
		out.append(trail_point(at, lerpf(open_of(p), q.w, e), is_start(p)))
	return out


## A trail point at `at` open `open` (0 to 1), marked as a piece's first point when `start`. Pure.
static func trail_point(at: Vector3, open: float, start: bool) -> Vector4:
	var o := clampf(open, 0.0, 1.0)
	return Vector4(at.x, at.y, at.z, -1.0 - o if start else o)


## A trail point's open share, 0 to 1. Pure.
static func open_of(point: Vector4) -> float:
	return -point.w - 1.0 if point.w < -0.5 else point.w


## Whether a trail point starts a piece (no segment joins it to the point before). Pure.
static func is_start(point: Vector4) -> bool:
	return point.w < -0.5


## Adds the pressed Water brush's centre to the trail: a new point once the brush is
## `trail_step_m` past the one before the head, else the head follows the brush, so the trail
## always ends at the ring. A point keeps the head's open share while the pen glides on, takes
## the share of the point before when the head comes back near it, and starts at 0 (then opens
## at the close's rate) when the pen hopped further than the ring. A press after a release goes
## on as a new piece, unless it comes back within linger_debounce_s where the pen let go.
## Halves the points past 32, keeping the pieces' ends.
static func _trail_add(centre: Vector3, radius: float) -> void:
	if _trail.is_empty():
		_rest.clear()
		_trail_meta.clear()
		_piece = false
		_trail_r = radius
		_trail.append(trail_point(centre, 1.0, false))
		_trail_meta.append(Vector3(radius, 1.0, 0.0))
		water_version += 1
		return
	_trail_r = maxf(_trail_r, radius)
	var fresh := _piece
	if _piece:
		_piece = false
		if not _rest.is_empty():
			_bake_rest()
	var n := _trail.size()
	var head := _trail[n - 1]
	var hop := Vector3(head.x, head.y, head.z).distance_to(centre) > radius
	var before := _trail[n - 2] if n >= 2 and not is_start(head) else Vector4.INF
	var near_before := is_finite(before.x)
	if near_before:
		near_before = Vector3(before.x, before.y, before.z).distance_to(centre) < trail_step_m
	var own := Vector3(radius, 1.0, 0.0)
	if fresh and (hop or _let_go_s >= linger_debounce_s):
		_trail.append(trail_point(centre, 0.0, true))
		_trail_meta.append(own)
	elif near_before:
		var keep := open_of(before) if hop else open_of(head)
		_trail[n - 1] = trail_point(centre, keep, is_start(head))
		_trail_meta[n - 1] = own
	else:
		if hop:
			_trail_fill(Vector3(head.x, head.y, head.z), centre, radius)
		_trail.append(trail_point(centre, 0.0 if hop else open_of(head), false))
		_trail_meta.append(own)
	_mark_leaving()
	_halve_trail()
	water_version += 1


## A hop inside a held stroke: shut points every trail_step_m (at most 8) from the head to `to`,
## so the window opens along the jump at the close's rate. Round 6: with only the hopped point,
## the segment from the open head drew its share down the whole jump in one frame (v4's b_pond
## f166 to f167, a 36k frame against main's 13k).
static func _trail_fill(from: Vector3, to: Vector3, radius: float) -> void:
	var count := mini(floori(from.distance_to(to) / maxf(trail_step_m, 0.1)), 8)
	for k in range(1, count):
		_trail.append(trail_point(from.lerp(to, float(k) / count), 0.0, false))
		_trail_meta.append(Vector3(radius, 1.0, 0.0))


## C: freezes the rest window as drawn now: each point takes its settled place and share and
## keeps it (rested), so a new stroke neither resizes nor re-opens it.
static func _bake_rest() -> void:
	_trail = _settled()
	for i in mini(_trail.size(), _trail_meta.size()):
		_trail_meta[i] = Vector3(_trail_meta[i].x, open_of(_trail[i]), 1.0)
	_rest.clear()


## Halves the trail past 32 points (every other point, keeping each piece's ends), the live
## points first, so a rested window changes only when the rested points alone pass 32.
static func _halve_trail() -> void:
	for all: bool in [false, true]:
		if _trail.size() <= 32:
			return
		var kept := PackedVector4Array()
		var meta := PackedVector3Array()
		var last := _trail.size() - 1
		for i in last + 1:
			var keep := i == last or i % 2 == 0 or is_start(_trail[i]) or is_start(_trail[i + 1])
			if keep or (not all and _trail_meta[i].z > 0.5):
				kept.append(_trail[i])
				meta.append(_trail_meta[i])
		_trail = kept
		_trail_meta = meta
	while _trail.size() > 32:
		_trail.remove_at(0)
		_trail_meta.remove_at(0)


## Card canopy-rest (round 8): the trail thins BEFORE it fills. Past TRAIL_SOFT_CAP points (and with
## none already leaving, no settle running) every other interior point is marked to leave (meta z
## -1 - progress for a live point, 2 + progress for a rested one, which stays rested), the live ones
## first, the rested ones only when no live point can go. _slide then moves each onto the chord
## between its neighbours over TRAIL_SLIDE_S and drops it there, where it no longer changes the
## window. The old halving dropped them in one frame, and every chord cut the outside of a curved
## stroke's window: on b_pond (C) a's rested river held room, so the pond's live points halved twice
## mid-hold (critic r7's f207 and f269 crown steps; A halved once, its f268 1.6k step).
static func _mark_leaving() -> void:
	if _trail.size() <= TRAIL_SOFT_CAP or not _rest.is_empty():
		return
	for m: Vector3 in _trail_meta:
		if m.z < -0.5 or m.z > 1.5:
			return
	for rested: bool in [false, true]:
		var marked := false
		for i in range(1, _trail.size() - 1):
			var meta := _trail_meta[i]
			if i % 2 == 0 or is_start(_trail[i]) or is_start(_trail[i + 1]):
				continue
			if (meta.z > 0.5) != rested:
				continue
			_trail_meta[i] = Vector3(meta.x, meta.y, 2.0 if rested else -1.0)
			marked = true
		if marked:
			return


## Moves each leaving point (_mark_leaving) `seconds` further onto the chord between its
## neighbours, its share toward theirs interpolated there, and drops the points that arrived. True
## when anything moved.
static func _slide(seconds: float) -> bool:
	var moved := false
	var gone: Array[int] = []
	for i in range(1, mini(_trail.size(), _trail_meta.size()) - 1):
		var m := _trail_meta[i]
		var rested := m.z > 1.5
		if not rested and m.z > -0.5:
			continue
		var was := m.z - 2.0 if rested else -m.z - 1.0
		var now := minf(was + seconds / TRAIL_SLIDE_S, 1.0)
		var p := _trail[i]
		var a := _trail[i - 1]
		var b := _trail[i + 1]
		var at := Vector3(p.x, p.y, p.z)
		var from := Vector3(a.x, a.y, a.z)
		var to := Vector3(b.x, b.y, b.z)
		var la := at.distance_to(from)
		var t := la / maxf(la + at.distance_to(to), 0.001)
		var k := (now - was) / maxf(1.0 - was, 0.001)
		var share := lerpf(open_of(p), lerpf(open_of(a), open_of(b), t), k)
		_trail[i] = trail_point(at.lerp(from.lerp(to, t), k), share, false)
		_trail_meta[i] = Vector3(m.x, m.y, 2.0 + now if rested else -1.0 - now)
		moved = true
		if now >= 1.0:
			gone.append(i)
	gone.reverse()
	for i in gone:
		_trail.remove_at(i)
		_trail_meta.remove_at(i)
	return moved


## A's (and C's) state after `seconds` more. The envelope opens at the close's rate while the
## window is wanted (a Water stroke held, the hold after its release, C's rest while the Water tool
## stays) and closes at that rate once it has been unwanted for linger_debounce_s; until the rest,
## each point's own share opens at the same rate. At the hold's end C finds the rest window in
## water_doc (rest_points) and settles to it over rest_settle_s. At most STEADY_MAX_STEP a frame;
## the trail is dropped once shut.
static func step_trail(seconds: float) -> void:
	var dt := maxf(seconds, 0.0)
	var step := minf(dt / maxf(linger_close_s, 0.001), STEADY_MAX_STEP)
	var pressed := _press and water_tool
	_let_go_s = 0.0 if pressed else _let_go_s + dt
	if not pressed and _linger_left > 0.0:
		_linger_left -= dt
		if _linger_left <= 0.0 and probe_rest and rest_mode == REST_CLEAR and water_tool:
			_rest = _rest_for_trail()
			_rest_t = 0.0
	var resting := not _rest.is_empty()
	var wanted := pressed or _linger_left > 0.0 or (resting and water_tool)
	_unwanted_s = 0.0 if wanted else _unwanted_s + dt
	var was := _trail_open
	if wanted:
		_trail_open = minf(_trail_open + step, 1.0)
	elif _unwanted_s >= linger_debounce_s:
		_trail_open = maxf(_trail_open - step, 0.0)
	var moved := _trail_open != was
	if resting and _rest_t < 1.0:
		_rest_t = minf(_rest_t + dt / maxf(rest_settle_s, 0.001), 1.0)
		moved = true
	elif not resting:
		# Each point opens toward its own share: 1 while live, its frozen one once rested.
		for i in mini(_trail.size(), _trail_meta.size()):
			var p := _trail[i]
			var to := _trail_meta[i].y
			if open_of(p) < to:
				var share := minf(open_of(p) + step, to)
				_trail[i] = trail_point(Vector3(p.x, p.y, p.z), share, is_start(p))
				moved = true
		moved = _slide(dt) or moved
	if _trail_open <= 0.0 and not pressed:
		_trail.clear()
		_trail_meta.clear()
		_trail_r = 0.0
		_rest.clear()
		moved = true
	if moved:
		water_version += 1


## C: the rest window for the whole trail (rest_points with each point's own radius, against the
## camera-side shore with rest_near); a point already rested keeps its place and share.
static func _rest_for_trail() -> PackedVector4Array:
	var radii := PackedFloat32Array()
	for m: Vector3 in _trail_meta:
		radii.append(m.x)
	var back := view_back()
	var toward := Vector2(back.x, back.z).normalized() if rest_near else Vector2.ZERO
	var rest := rest_points(water_doc, _trail, radii, toward)
	if rest.size() != _trail.size():
		return rest
	for i in _trail.size():
		if _trail_meta[i].z > 0.5:
			var p := _trail[i]
			rest[i] = Vector4(p.x, p.y, p.z, open_of(p))
	return rest


## C: the rest window for the trail `trail` (points as trail_point), each point's own ring
## radius in `radii`, over the water of `doc`: one (centre, open share of its radius) per
## point. Each point moves into the water's cross-section through it (across its piece, out
## to two radii each side, the wet run nearest the point; wet: a bed weight of at least
## REST_BED), its share the one that draws the window `rest_share` of that width (the
## shaders' front is CUTAWAY_R times the radius). The window sits in the run's middle, slid
## toward the shore facing `toward` (the camera's ground direction; zero for none) by how
## squarely the cross-section faces it, up to its near edge on that shore. A point with no
## water near keeps its place and shuts (share 0). Empty with no document or water dressing.
## Pure.
static func rest_points(
	doc: MapDocument,
	trail: PackedVector4Array,
	radii: PackedFloat32Array,
	toward: Vector2 = Vector2.ZERO
) -> PackedVector4Array:
	var out := PackedVector4Array()
	if doc == null or doc.sample_count() <= 0 or radii.size() != trail.size():
		return out
	var field := doc.water_dressing
	if field.size() != doc.sample_count() * WaterDressing.CHANNELS:
		return out
	var cell: Vector2 = doc.sample_step()
	var h := maxf(minf(cell.x, cell.y) * 0.5, 0.05)
	for i in trail.size():
		var p := trail[i]
		var radius := maxf(radii[i], 0.001)
		var steps := ceili(radius * 2.0 / h)
		var a := p if is_start(p) else trail[maxi(i - 1, 0)]
		var b := p if i + 1 >= trail.size() or is_start(trail[i + 1]) else trail[i + 1]
		var along := Vector2(b.x - a.x, b.z - a.z)
		var side := Vector2.RIGHT
		if along.length() > 0.001:
			side = Vector2(-along.y, along.x).normalized()
		var foot := Vector2(p.x, p.z)
		var near := steps + 1
		for j in range(-steps, steps + 1):
			if absi(j) < absi(near) and _wet(doc, field, foot + side * (j * h)):
				near = j
		if near > steps:
			out.append(Vector4(p.x, p.y, p.z, 0.0))
			continue
		var lo := near
		var hi := near
		while lo > -steps and _wet(doc, field, foot + side * ((lo - 1) * h)):
			lo -= 1
		while hi < steps and _wet(doc, field, foot + side * ((hi + 1) * h)):
			hi += 1
		var half := (hi - lo + 1) * h * 0.5
		var share := clampf(rest_share * half / (CUTAWAY_R * radius), 0.0, 1.0)
		var slide := (half - share * CUTAWAY_R * radius) * side.dot(toward)
		var at := foot + side * ((lo + hi) * 0.5 * h + slide)
		out.append(Vector4(at.x, p.y, at.y, share))
	return out


static func _wet(doc: MapDocument, field: PackedByteArray, xz: Vector2) -> bool:
	var s := doc.world_to_sample(xz)
	var x := clampi(roundi(s.x), 0, doc.samples_x() - 1)
	var z := clampi(roundi(s.y), 0, doc.samples_z() - 1)
	return field[doc.sample_index(x, z) * WaterDressing.CHANNELS] >= REST_BED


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
