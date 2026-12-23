class_name SculptBrush
extends BrushMode

## The Sculpt tool's mode (SculptTool): an LMB drag runs the picked tile's operation
## (sculpt_op(): Raise, Smooth, Flatten, Tier, Terrace, Soften, Ramp and Cliff) through the
## terrain core (AuthoringEditor.begin_height_stroke, TerraSculpt).
##
## Dab tiles (Raise, Smooth, Flatten, Tier, Terrace, Soften): Ctrl at press lowers (Raise) or cuts
## a tier down (Tier); Shift at press smooths whichever dab tile is picked.
## Ramp (kind 21): two-point drag locking start (y0) to end (y1) with live LineRibbon grade
## preview, Shift+wheel width stepping, and Linear / S-curve profile toggle.
## Cliff (kind 22): LineGesture spline drag with live LineRibbon + perpendicular drop-side
## indicators, Q / E flipping the drop side, Shift+wheel width stepping, and height/crispness/scree
## controls.

signal params_changed

const RAISE_TINT := Color(1.0, 0.86, 0.62)
const LOWER_TINT := Color(0.66, 0.78, 1.0)
const SMOOTH_TINT := Color(0.86, 0.96, 0.9)
const RAMP_TINT := ThemeColors.OCHRE_LIGHT
const CLIFF_TINT := ThemeColors.EMBER
const STAMP_TINT := Color(0.95, 0.80, 0.48)
const ERODE_TINT := Color(0.76, 0.86, 0.96)
const RAMP_HUE := {"tint": ThemeColors.OCHRE_DEEP, "glow": ThemeColors.OCHRE_LIGHT}
const CLIFF_HUE := {"tint": ThemeColors.PERSIMMON, "glow": ThemeColors.EMBER}

const MIN_RAMP_WIDTH := 1.0
const MAX_RAMP_WIDTH := 12.0
const RAMP_WIDTH_STEP := 0.25
const MIN_RAMP_LENGTH := 0.5

const MIN_CLIFF_WIDTH := 2.0
const MAX_CLIFF_WIDTH := 12.0
const CLIFF_WIDTH_STEP := 0.5
const DROP_TICK_SPACING_M := 2.0

const MIN_STAMP_RADIUS := 2.0
const MAX_STAMP_RADIUS := 28.0
const STAMP_RADIUS_STEP := 1.0
const STAMP_ROTATE_STEP := PI / 12.0
const STAMP_DRAG_ROTATE_M := 0.35
const STAMP_LABELS := ["Knoll", "Mesa", "Crater", "Ridge", "Ravine"]

## The tile picked: HeightBrush ops, Terrace, Soften, Ramp, Cliff, Stamp or Erode.
var tile: int = HeightBrush.RAISE

## Brush falloff curve (HeightBrush.FALLOFF_*) and deterministic FBM noise jitter (0..1).
var falloff_profile: int = HeightBrush.FALLOFF_SOFT
var noise_amount: float = 0.0

## Ramp parameters (world meters; curve 0 = Linear, 1 = S-curve).
var ramp_width: float = 3.0
var ramp_bank: float = 2.0
var ramp_curve: int = 0

## Cliff parameters (world meters; drop_side +1 = left of travel, -1 = right of travel).
var cliff_drop_height: float = 3.0
var cliff_width: float = 5.0
var cliff_drop_side: float = 1.0
var cliff_crispness: float = 0.75
var cliff_scree: float = 0.5

## Landform Stamp parameters (TerraSculpt.STAMP_*).
var stamp_kind: int = TerraSculpt.STAMP_KNOLL
var stamp_radius: float = 8.0
var stamp_height: float = 3.5
var stamp_angle: float = 0.0

## Erosion brush parameters (kind 23).
var erode_talus_deg: float = 36.0
var erode_hydraulic: float = 0.5

## The dab stroke in progress: its operation (-1: none) and target (world Y; tier level for Tier).
var _stroke_op: int = -1
var _stroke_target_y: float = 0.0
var _stroke_level: int = 0
## Tier readout while hovering, recomputed when sample, radius or Ctrl change.
var _tier_hover: Dictionary = {}

## Active two-point Ramp drag state.
var _ramp_dragging: bool = false
var _ramp_start: Vector3 = Vector3.ZERO
var _ramp_end: Vector3 = Vector3.ZERO

## Active Cliff spline drag state.
var _cliff_gesture := LineGesture.new()
var _cliff_high_y: float = 0.0

## Active click-drag-rotate Landform Stamp state.
var _stamp_dragging: bool = false
var _stamp_center: Vector3 = Vector3.ZERO


func _init() -> void:
	fades = true


## The operation a Sculpt press makes with tile `tile_op` picked and Ctrl / Shift held at the
## press: Shift smooths from dab tiles; Ctrl lowers with Raise and cuts with Tier; Ramp and Cliff
## keep their own line gestures. Pure.
static func sculpt_op(tile_op: int, ctrl: bool, shift: bool) -> int:
	if tile_op == TerraSculpt.RAMP or tile_op == TerraSculpt.CLIFF or tile_op == TerraSculpt.STAMP:
		return tile_op
	if shift:
		return HeightBrush.SMOOTH
	match tile_op:
		HeightBrush.RAISE, HeightBrush.LOWER:
			return HeightBrush.LOWER if ctrl else HeightBrush.RAISE
		HeightBrush.TIER, HeightBrush.TIER_CUT:
			return HeightBrush.TIER_CUT if ctrl else HeightBrush.TIER
		HeightBrush.FLATTEN:
			return HeightBrush.FLATTEN
		TerraSculpt.TERRACE, TerraSculpt.SOFTEN, TerraSculpt.ERODE:
			return tile_op
	return HeightBrush.SMOOTH


## A height (meters above base ground) in the level's display units, signed: "+5 ft", "0 ft". Pure.
static func format_elevation(
	height_m: float, cell_m: float, per_cell: float, label: String
) -> String:
	var value := roundi(ScaleUtils.world_to_display(height_m, cell_m, per_cell))
	if value == 0:
		return "0 %s" % label
	return "%+d %s" % [value, label]


## The readout under the ring for a Tier stroke ("Tier 1  +5 ft"; level 0 reads "Ground"). Pure.
static func tier_readout(
	level: int, height_m: float, cell_m: float, per_cell: float, label: String
) -> String:
	var title := "Ground" if level == 0 else "Tier %d" % level
	return "%s  %s" % [title, format_elevation(height_m, cell_m, per_cell, label)]


## Ramp preview readout showing profile, endpoints, grade % and length. Pure.
static func ramp_readout(
	start: Vector3,
	end: Vector3,
	curve: int,
	dragging: bool,
	width_m: float,
	cell_m: float,
	per_cell: float,
	label: String
) -> String:
	var profile := "S-curve" if curve == 1 else "Linear"
	if not dragging:
		return "Ramp (%s)  %.1f m" % [profile, width_m]
	var horiz := Vector2(start.x, start.z).distance_to(Vector2(end.x, end.z))
	var rise := end.y - start.y
	var grade_pct := roundi(absf(rise) / maxf(horiz, 0.01) * 100.0) if horiz >= 0.1 else 0
	var length_disp := roundi(ScaleUtils.world_to_display(horiz, cell_m, per_cell))
	return (
		"Ramp (%s)  %s -> %s  %d%%  %d %s"
		% [
			profile,
			format_elevation(start.y, cell_m, per_cell, label),
			format_elevation(end.y, cell_m, per_cell, label),
			grade_pct,
			length_disp,
			label,
		]
	)


## Cliff preview readout showing drop height, active drop side and drawn length. Pure.
static func cliff_readout(
	drop_height_m: float,
	drop_side: float,
	length_m: float,
	cell_m: float,
	per_cell: float,
	label: String
) -> String:
	var side_word := "Left" if drop_side >= 0.0 else "Right"
	var drop_disp := roundi(ScaleUtils.world_to_display(drop_height_m, cell_m, per_cell))
	var base := "Cliff  -%d %s  Drop: %s (Q/E)" % [drop_disp, label, side_word]
	if length_m <= 0.0:
		return base
	var len_disp := roundi(ScaleUtils.world_to_display(length_m, cell_m, per_cell))
	return "%s  %d %s" % [base, len_disp, label]


## Stepped Ramp width (clamped). Pure.
static func stepped_ramp_width(from: float, steps: int) -> float:
	return clampf(snappedf(from + RAMP_WIDTH_STEP * steps, 0.05), MIN_RAMP_WIDTH, MAX_RAMP_WIDTH)


## Stepped Cliff width (clamped). Pure.
static func stepped_cliff_width(from: float, steps: int) -> float:
	return clampf(snappedf(from + CLIFF_WIDTH_STEP * steps, 0.1), MIN_CLIFF_WIDTH, MAX_CLIFF_WIDTH)


## Stepped Landform Stamp radius (clamped). Pure.
static func stepped_stamp_radius(from: float, steps: int) -> float:
	return clampf(
		snappedf(from + STAMP_RADIUS_STEP * steps, 0.25), MIN_STAMP_RADIUS, MAX_STAMP_RADIUS
	)


## Stamp preview readout showing landform preset, radius, height and rotation angle. Pure.
static func stamp_readout(
	kind: int,
	radius_m: float,
	height_m: float,
	angle_rad: float,
	cell_m: float,
	per_cell: float,
	label: String
) -> String:
	var name_str: String = STAMP_LABELS[clampi(kind, 0, STAMP_LABELS.size() - 1)]
	var signed_h := -absf(height_m) if kind == TerraSculpt.STAMP_RAVINE else absf(height_m)
	var deg := roundi(rad_to_deg(angle_rad))
	return (
		"%s  %.1f m  %s  %d° (Q/E)"
		% [name_str, radius_m, format_elevation(signed_h, cell_m, per_cell, label), deg]
	)


## Starts the stroke or line gesture of the picked tile and modifiers.
func press(brush: BrushTool) -> bool:
	var editor := brush.editor
	var op := sculpt_op(tile, brush.press_ctrl, brush.press_shift)
	editor.terra.sculpt.finish_end()
	editor.terra.sculpt.falloff_profile = falloff_profile
	editor.terra.sculpt.noise_amount = noise_amount
	editor.terra.sculpt.erode_talus_deg = erode_talus_deg
	editor.terra.sculpt.erode_hydraulic = erode_hydraulic
	if op == TerraSculpt.RAMP:
		var reason := editor.terra.refusal()
		if reason != "":
			brush.refused.emit(reason)
			return false
		var y0 := editor.ground_height_at(brush.hit)
		_ramp_start = Vector3(brush.hit.x, y0, brush.hit.z)
		_ramp_end = _ramp_start
		_ramp_dragging = true
		return false
	if op == TerraSculpt.CLIFF:
		var reason := editor.terra.refusal()
		if reason != "":
			brush.refused.emit(reason)
			return false
		_cliff_high_y = editor.ground_height_at(brush.hit)
		_cliff_gesture.begin(brush.hit)
		return false
	if op == TerraSculpt.STAMP:
		var reason := editor.terra.refusal()
		if reason != "":
			brush.refused.emit(reason)
			return false
		_stamp_center = brush.hit
		_stamp_dragging = true
		return false
	var target_y := 0.0
	_stroke_level = 0
	if op == HeightBrush.FLATTEN:
		target_y = editor.ground_height_at(brush.hit)
	elif HeightBrush.is_tier(op):
		var tier := editor.tier_target(brush.hit, brush.get_radius(), op == HeightBrush.TIER_CUT)
		target_y = tier.y
		_stroke_level = tier.level
	if not editor.begin_height_stroke(op, target_y):
		if editor.terra.last_refusal != "":
			brush.refused.emit(editor.terra.last_refusal)
		return false
	_stroke_op = op
	_stroke_target_y = target_y
	return true


func took_press() -> bool:
	return _ramp_dragging or _cliff_gesture.drawing or _stamp_dragging


func frame(brush: BrushTool) -> void:
	if _ramp_dragging and brush.hit != Vector3.INF and brush.editor != null:
		var y1 := brush.editor.ground_height_at(brush.hit)
		_ramp_end = Vector3(brush.hit.x, y1, brush.hit.z)
	elif _cliff_gesture.drawing:
		_cliff_gesture.track(brush.hit, cliff_width * 0.5)
	elif _stamp_dragging and brush.hit != Vector3.INF:
		var d := Vector2(brush.hit.x - _stamp_center.x, brush.hit.z - _stamp_center.z)
		if d.length() >= STAMP_DRAG_ROTATE_M:
			stamp_angle = atan2(d.y, d.x)
			params_changed.emit()


func end(brush: BrushTool) -> void:
	_stroke_op = -1
	if _ramp_dragging:
		_ramp_dragging = false
		var span := Vector2(_ramp_start.x, _ramp_start.z).distance_to(
			Vector2(_ramp_end.x, _ramp_end.z)
		)
		if span >= MIN_RAMP_LENGTH and brush.editor != null:
			brush.editor.terra.sculpt.add_ramp(
				_ramp_start, _ramp_end, ramp_width, ramp_bank, ramp_curve
			)
	if _cliff_gesture.drawing:
		var line := _cliff_gesture.finish()
		if not line.is_empty() and brush.editor != null:
			brush.editor.terra.sculpt.add_cliff(
				line,
				_cliff_high_y,
				cliff_drop_height,
				cliff_width,
				cliff_drop_side,
				cliff_crispness,
				cliff_scree
			)
	if _stamp_dragging:
		_stamp_dragging = false
		if brush.editor != null:
			brush.editor.terra.sculpt.add_stamp(
				stamp_kind, _stamp_center, stamp_radius, stamp_height, stamp_angle
			)


func cancel(_brush: BrushTool) -> void:
	_stroke_op = -1
	_ramp_dragging = false
	_cliff_gesture.reset()
	_stamp_dragging = false


func step(brush: BrushTool, steps: int) -> void:
	if tile == TerraSculpt.RAMP:
		ramp_width = stepped_ramp_width(ramp_width, steps)
		params_changed.emit()
		brush.redraw()
		return
	if tile == TerraSculpt.CLIFF:
		cliff_width = stepped_cliff_width(cliff_width, steps)
		params_changed.emit()
		brush.redraw()
		return
	if tile == TerraSculpt.STAMP:
		stamp_radius = stepped_stamp_radius(stamp_radius, steps)
		params_changed.emit()
		brush.redraw()
		return
	super.step(brush, steps)


func rotates() -> bool:
	return tile == TerraSculpt.CLIFF or tile == TerraSculpt.STAMP


func rotate(brush: BrushTool, steps: int) -> void:
	if tile == TerraSculpt.CLIFF:
		cliff_drop_side = -cliff_drop_side
		params_changed.emit()
		brush.redraw()
		return
	if tile == TerraSculpt.STAMP:
		stamp_angle = wrapf(stamp_angle + STAMP_ROTATE_STEP * float(steps), -PI, PI)
		params_changed.emit()
		brush.redraw()


func stroke_radius(brush: BrushTool) -> float:
	if tile == TerraSculpt.RAMP:
		return ramp_width * 0.5
	if tile == TerraSculpt.CLIFF:
		return cliff_width * 0.5
	if tile == TerraSculpt.STAMP:
		return stamp_radius
	return super.stroke_radius(brush)


func cursor_tint(brush: BrushTool) -> Color:
	match _cursor_op(brush):
		HeightBrush.RAISE, HeightBrush.TIER:
			return RAISE_TINT
		HeightBrush.LOWER, HeightBrush.TIER_CUT:
			return LOWER_TINT
		HeightBrush.FLATTEN:
			return BrushCursor.PLACE_TINT
		TerraSculpt.TERRACE:
			return RAISE_TINT.lerp(SMOOTH_TINT, 0.5)
		TerraSculpt.SOFTEN:
			return BrushCursor.PLACE_TINT.lerp(LOWER_TINT, 0.5)
		TerraSculpt.RAMP:
			return RAMP_TINT
		TerraSculpt.CLIFF:
			return CLIFF_TINT
		TerraSculpt.STAMP:
			return STAMP_TINT
		TerraSculpt.ERODE:
			return ERODE_TINT
	return SMOOTH_TINT


func cursor_text(brush: BrushTool) -> String:
	var op := _cursor_op(brush)
	if op == TerraSculpt.RAMP:
		return ramp_readout(
			_ramp_start,
			_ramp_end,
			ramp_curve,
			_ramp_dragging,
			ramp_width,
			brush.unit_cell_m,
			brush.unit_per_cell,
			brush.unit_label
		)
	if op == TerraSculpt.CLIFF:
		return cliff_readout(
			cliff_drop_height,
			cliff_drop_side,
			_cliff_gesture.length(),
			brush.unit_cell_m,
			brush.unit_per_cell,
			brush.unit_label
		)
	if op == TerraSculpt.STAMP:
		return stamp_readout(
			stamp_kind,
			stamp_radius,
			stamp_height,
			stamp_angle,
			brush.unit_cell_m,
			brush.unit_per_cell,
			brush.unit_label
		)
	if op == TerraSculpt.ERODE:
		return "Erode  %d°  %d%% rills" % [roundi(erode_talus_deg), roundi(erode_hydraulic * 100.0)]
	if HeightBrush.is_tier(op):
		var level := _stroke_level if _stroke_op >= 0 else _hover_tier_level(brush, op)
		var tier_m := (
			brush.editor.document.tier_height_m if brush.editor != null else brush.unit_cell_m
		)
		return tier_readout(
			level,
			HeightBrush.tier_height(level, tier_m),
			brush.unit_cell_m,
			brush.unit_per_cell,
			brush.unit_label
		)
	if op == HeightBrush.FLATTEN:
		var y := _stroke_target_y if _stroke_op >= 0 else brush.hit.y
		return (
			"Flatten  "
			+ format_elevation(y, brush.unit_cell_m, brush.unit_per_cell, brush.unit_label)
		)
	return ""


func draw_cursor(brush: BrushTool, cursor: BrushCursor) -> void:
	var live := brush.editor != null and brush.editor.can_sculpt()
	if _ramp_dragging and brush.editor != null:
		var line := PackedVector2Array(
			[Vector2(_ramp_start.x, _ramp_start.z), Vector2(_ramp_end.x, _ramp_end.z)]
		)
		if line[0].distance_to(line[1]) >= 0.1:
			var ground := LineRibbon.on_ground(cursor.camera, brush.editor)
			var style := LineRibbon.lay_style(RAMP_HUE, LineRibbon.FILL)
			LineRibbon.draw(cursor, ground, line, ramp_width * 0.5, style)
	elif _cliff_gesture.drawing and brush.editor != null:
		var line := _cliff_gesture.live(brush.hit)
		if line.size() >= 2:
			var ground := LineRibbon.on_ground(cursor.camera, brush.editor)
			var style := LineRibbon.lay_style(CLIFF_HUE, LineRibbon.FILL)
			LineRibbon.draw(cursor, ground, line, cliff_width * 0.35, style)
			_draw_drop_side_ticks(cursor, ground, line, cliff_width * 0.65, cliff_drop_side)
	elif tile == TerraSculpt.STAMP and brush.editor != null and brush.hit != Vector3.INF:
		var center := _stamp_center if _stamp_dragging else brush.hit
		var ground := LineRibbon.on_ground(cursor.camera, brush.editor)
		var dir := Vector2(cos(stamp_angle), sin(stamp_angle)) * (stamp_radius * 0.9)
		var c2 := Vector2(center.x, center.z)
		var a := ground.call(c2 - dir) as Vector2
		var b := ground.call(c2 + dir) as Vector2
		var ink := ThemeColors.INK
		ink.a = BrushCursor.INK_ALPHA
		cursor.canvas.draw_line(a, b, ink, 5.0, true)
		cursor.canvas.draw_line(a, b, STAMP_TINT, 2.4, true)
	cursor.draw_ring(brush, cursor_tint(brush), cursor_text(brush), live)


## Draws perpendicular hatch ticks pointing from the cliff scarp crest toward the active drop side.
static func _draw_drop_side_ticks(
	cursor: BrushCursor, ground: Callable, line: PackedVector2Array, reach: float, drop_side: float
) -> void:
	var canvas := cursor.canvas
	var ink := ThemeColors.INK
	ink.a = BrushCursor.INK_ALPHA
	var side_sign := 1.0 if drop_side >= 0.0 else -1.0
	var walked := 0.0
	var next_at := DROP_TICK_SPACING_M * 0.5
	for i in range(line.size() - 1):
		var a := line[i]
		var b := line[i + 1]
		var seg := b - a
		var seg_len := seg.length()
		if seg_len < 1e-4:
			continue
		var dir := seg / seg_len
		var left_n := Vector2(-dir.y, dir.x) * side_sign
		while next_at <= walked + seg_len:
			var t := (next_at - walked) / seg_len
			var p0 := a.lerp(b, t)
			var p1 := p0 + left_n * reach
			var s0: Vector2 = ground.call(p0)
			var s1: Vector2 = ground.call(p1)
			var tip_a: Vector2 = ground.call(p1 - left_n * (reach * 0.28) + dir * (reach * 0.22))
			var tip_b: Vector2 = ground.call(p1 - left_n * (reach * 0.28) - dir * (reach * 0.22))
			var pts := PackedVector2Array([s0, s1])
			var head := PackedVector2Array([tip_a, s1, tip_b])
			canvas.draw_polyline(pts, ink, 5.0, true)
			canvas.draw_polyline(pts, CLIFF_TINT, 2.4, true)
			canvas.draw_polyline(head, ink, 4.5, true)
			canvas.draw_polyline(head, CLIFF_TINT, 2.2, true)
			next_at += DROP_TICK_SPACING_M
		walked += seg_len


func _cursor_op(brush: BrushTool) -> int:
	if _stroke_op >= 0:
		return _stroke_op
	return sculpt_op(tile, brush.ctrl, brush.shift)


func _hover_tier_level(brush: BrushTool, op: int) -> int:
	var editor := brush.editor
	if editor == null:
		return 0
	var at := editor.document.world_to_sample(editor.to_map_xz(brush.hit)).round()
	var key := [at, brush.get_radius(), op]
	if _tier_hover.get("key") != key:
		var tier := editor.tier_target(brush.hit, brush.get_radius(), op == HeightBrush.TIER_CUT)
		_tier_hover = {"key": key, "level": tier.level}
	return int(_tier_hover.level)
