class_name WaterBrush
extends BrushMode

## The Water tool's mode (phase 4, P4-4; WaterTool): what a Water press does (a river's line,
## a pond stroke, an erase), the width rule, and the previews drawn under the ring. BrushTool
## routes the tool's press, frames, release and cancel to it (the BrushMode hooks at the end of
## this file), and a refused press or release emits the brush's `refused` with the reason. What
## the water does to the map is WaterEditor's.
##
## River: the line tool's gesture (LineGesture, shared with Fire's Line, card F5e): the press
## starts the line, every frame records the pointer's ground point at the gesture's spacing for
## the river's width, the line ends where the pointer was let go and is Chaikin-smoothed for the
## preview and the carve, and the chip reads "River  Waist  40 ft". The release carves it
## (WaterEditor.carve_river, first point upstream), and the line stays, as a veil of water, until
## the carve (on a worker) lands. The ribbon is the line tool's (LineRibbon) in the river's hue
## (ribbon_style(): RIBBON_HUE over the fill every line tool shares); its gradient and chevrons
## show the way the water will really run (flow_line(): a line drawn uphill is reversed, as the
## plan reverses it, WaterFallPlan.orient, P4c-5). Pond: the press starts a pond stroke (a press
## inside a pond extends it) whose dabs BrushTool paints like the Biome brush's, the dab growing
## with dwell (POND_DWELL_GROW); the painted dabs preview its area. Ctrl at the press (either
## tile): an erase stroke, whose touched river reaches are previewed (they go whole) as the line
## tool's erase ribbon (LineRibbon.ERASE_STYLE: salmon edge and chevrons on ink, no wash), the
## water it removes showing through untouched, and the chip reads "Erase water  40 ft", the
## length of those reaches.
## The width is the brush size, never below the depth class's narrowest channel
## (radius_for()). A river may be drawn on past the map edge (P6-1): where the pointer leaves
## the ground there (the skirt has no collision), it meets the level of the last ground the
## line touched (hit_past_edge()), and the carve keeps those points as the river's course into
## the skirt (WaterEditor.carve_river).
## With the terrain core active (TerraEditor.active()), the release goes to
## TerraWaterTools.add_river (one river primitive) through TerraEditor.carve_river, and the pond
## and erase dabs, through AuthoringEditor's stroke routes, into TerraWaterTools' scratch capsule
## list, traced on release (PondOutline); the previews are the same.
## A released stroke's preview (a river's veil, a pond's dabs) stays until its water draws
## (landing(): on primitives the painted water's first new sample, TerraEditor.water_waiting), so
## the release never shows a frame with neither (card terraform-p3-arrival round 4: a pond's dabs
## went on the release and the water drew two frames later). On terrain primitives the carved bed
## takes over instead (card arrival-preview): the preview fades over it from the frame it draws
## (bed_share()), and the water then arrives over the bed from its head (PainterWaterArrival).
## A pond's dabs are drawn as one soft-edged shape laid on the ground in the water's luminous
## shallow blue (_draw_pond()); released, it dissolves from its outline in onto the first pool
## (pond_cover()) instead of fading. A released river's line turns into the same veil along its
## course (river_shape(), _draw_river()), which dissolves from its banks in onto its centre line
## as the water enters at the head, so the two brushes hand over to their water alike.

enum Shape { RIVER, POND }

## The ring's colour, the river ribbon's glow: light lake, the fire's ember in blue.
const TINT := ThemeColors.LAKE_LIGHT
## A river point is recorded once the pointer's ground point is this far (metres) from the
## last; the shortest line a release carves (StrokePath's, which every line shape shares).
## The brush's process priority while a live stroke lands in its own frame (TerraWaterLive.join).
const LIVE_PRIORITY := -100
const RIVER_DECIMATE_M := StrokePath.DECIMATE_M
const RIVER_MIN_LENGTH_M := StrokePath.MIN_LENGTH_M
## The pond dab's growth with dwell (1 + POND_DWELL_GROW at BrushTool.DWELL_MAX).
const POND_DWELL_GROW := 0.35
## The river's hue over the line tool's look (LineRibbon.lay_style): the band and its edge in
## lake, the glow in light lake, the ring's colour; the fire line's LAY_HUE in blue (card F5h,
## user 2026-10-18: every width, alpha, edge, glow, ink, cap, chevron and fill one, only the hue
## differing). The fill rises from upstream to downstream, so the gradient shows the flow too.
## An erase is the line tool's one erase (LineRibbon.ERASE_STYLE, no wash): even a low salmon
## wash, the water's complement, greyed the river (F5g).
const RIBBON_HUE := {"tint": ThemeColors.LAKE, "glow": ThemeColors.LAKE_LIGHT}
## The erase's chip: "Erase water", with the length of the rivers it will remove while a stroke
## touches any ("Erase water  40 ft", the line tool's erase pattern, as "Put out fire  40 ft").
const ERASE_TEXT := "Erase water"
## Refusal reasons (BrushTool.refused).
const NO_CARVE := (
	"Rivers and ponds carve the map's own ground: not on a Blender map."
	+ " Ctrl+drag erases water."
)
const NOTHING := "There is no water here to erase."
const FULL := "The map holds as much water as it can. Erase some to make room."
const IN_WATER := "That line lies in water already. Draw it from dry ground."
const DEPTH_LABELS: Array[String] = ["Ankle", "Waist", "Deep"]
## A pond preview's grid (m) and the soft edge inside its outline (m); its fill, a luminous
## shallow-water blue (lake shallow), opaque enough that the ground barely shows through: a
## translucent lake over the tan bed mixed to grey (round 6: light lake lit at 1.5 a pale mint
## sticker, lake at 0.36 lit at 1.2 a dull sage veil and a grey-taupe film over the sand).
const POND_CELL_M := 0.4
const POND_SOFT_M := 0.7
const POND_COLOR := ThemeColors.LAKE_SHALLOW
const POND_ALPHA := 0.75
## A released pond's preview dissolves rather than fading: its cover shrinks from the outline in
## over POND_FADE_S once the bed draws, its front wobbled by soft blobs POND_BLOB_M across
## (POND_BLOB_SHARE of the order), each point going from veil to bare bed over POND_DISSOLVE of the
## order, so no frame lays a thin veil over the whole bed. Round 7's probe: the same colour faded by
## alpha still went grey over the bed for three frames, a dissolve by blobs alone read as scattered
## patches; this one gathers onto the first pool as it forms. A released river's preview is the
## same veil (river_shape()) and dissolves the same way (card arrival-river-preview): its old
## line-tool ribbon in lake, faded by alpha over the new sand channel, showed a grey-blue film.
const POND_FADE_S := 0.2
const POND_BLOB_M := 2.0
const POND_BLOB_SHARE := 0.35
const POND_DISSOLVE := 0.25
## The pointer over water (surface_hit()): water this much over the ground covers it, and a
## surface point within this of the level it was solved for stands on it; up to this many moves
## to a higher surface, and this many samples down the ray past a lower one.
const SURFACE_MIN_M := 0.02
const SURFACE_TRIES := 4
const SURFACE_MARCH := 8
## Held frames over which a live river's moved points ease in once its line is a river (_held_line).
const ROUTE_EASE_FRAMES := 8

## True: a live river's held frames send the line through_rises() as the release does (card
## fall-handover-ground), so the held carve stands where the finished one will. False: the line as
## drawn (before it: the release moved the points on a rise and re-carved the river in one frame).
## Only for A/B looks (tools/render_jobs); never set by the game.
static var held_through_rises := true
## Held frames since the line became a river, to ROUTE_EASE_FRAMES (_held_line; the pool zeroes it).
static var _route_frames := 0

## The tile (Shape), the depth class a stroke makes (WaterBody.Depth) and a river's flow
## speed (WaterBody speed).
var shape: int = Shape.RIVER
var depth: int = WaterBody.Depth.WAIST
var speed: float = WaterBody.DEFAULT_SPEED
## The river line being drawn (the line tool's gesture).
var gesture := LineGesture.new()
## True while a river is being drawn (the gesture's).
var drawing: bool:
	get:
		return gesture.drawing
	set(value):
		gesture.drawing = value
## The river's recorded points (world XZ; the gesture's).
var river: PackedVector2Array:
	get:
		return gesture.points
## The last river's smoothed line and half-width, drawn as a veil while its carve computes.
var held := PackedVector2Array()
var held_radius: float = 0.0
## Pond stroke dabs painted so far, for the preview: Vector3(x, z, radius) world.
var pond_dabs := PackedVector3Array()
## The last pond stroke's dabs, drawn on after its release until its water draws (landing()).
var held_dabs := PackedVector3Array()
## Engine.get_process_frames() of the last release (a river's carve, a pond's end).
var released_frame := -1
## The river's fill (LineRibbon.FILLS; the firefeat_line_tool job shows "even" beside the
## default to compare), the fire line's always the same.
var fill: String = LineRibbon.FILL
## What the last held frame's line cost (_held_line: the ground read at its new points and the
## pass through_rises makes), microseconds; read by the render-job probes.
var held_usec := 0

var _refusal: String = ""
## The held river's ground reader (ground_reader()), made once per stroke: the document a held
## stroke reads is the one its release reads (the carve is written into it at the stroke's end).
var _live_ground := Callable()
## The last held line (world XZ) and the ground the reader gave under each of its points
## (held_ground(): a frame reads only the points that moved, the tip).
var _held_points := PackedVector2Array()
var _held_ground := PackedFloat32Array()
## The pond preview's shape (pond_shape()) and the dabs it was built from ([count, first, last]).
var _pond_shape: Dictionary = {}
var _pond_key: Array = []
## The held river's veil (river_shape()) and the line it was built from ([count, first, last,
## half-width]).
var _river_shape: Dictionary = {}
var _river_key: Array = []
## What the last carved river's conditioning wants said (WaterHints.toast_text), or "".
var _hint: String = ""
## Live water: the pointer's last ground point, where a live pond's next capsule starts.
var _live_last := Vector3.INF


func _init() -> void:
	fades = true


## The river's ribbon style: its hue (RIBBON_HUE) over the line tool's fill `fill`, the fire
## line's with only the hue changed.
func ribbon_style() -> Dictionary:
	return LineRibbon.lay_style(RIBBON_HUE, fill)


## The river half-width or pond brush radius for brush size `brush_size` and depth class
## `depth_class`: never below the narrowest channel that reaches the class's depth
## (WaterCarve.min_half_width: ankle 0.44 m, waist 1.33 m, deep 2.96 m) nor past the widest
## river (WaterBody.MAX_HALF_WIDTH_M). Pure.
static func radius_for(brush_size: float, depth_class: int) -> float:
	var narrowest := maxf(WaterCarve.min_half_width(depth_class), WaterBody.MIN_HALF_WIDTH_M)
	return clampf(brush_size, narrowest, WaterBody.MAX_HALF_WIDTH_M)


## The river line's decimation by distance (StrokePath.decimate). Pure.
static func decimate(points: PackedVector2Array, p: Vector2, spacing: float) -> PackedVector2Array:
	return StrokePath.decimate(points, p, spacing)


## A drawn river line smoothed for carving and preview (StrokePath.smooth_line: two Chaikin
## passes that keep both ends, so a shaky hand reads as a meander). Pure.
static func smooth_line(points: PackedVector2Array) -> PackedVector2Array:
	return StrokePath.smooth_line(points)


## The recorded line ended at the pointer's last point (StrokePath.with_tip). Pure.
static func with_tip(
	points: PackedVector2Array, tip: Vector2, spacing: float
) -> PackedVector2Array:
	return StrokePath.with_tip(points, tip, spacing)


## The line a release carves now (the gesture's line()).
func carve_line() -> PackedVector2Array:
	return gesture.line()


## The line the ribbon previews for a river drawn along `line` (world XZ): reversed when the
## stroke runs uphill (WaterFallPlan.is_uphill on the ground `ground_of` reads at its two ends,
## the plan's own reader, ground_reader()), since the water will run the other way; a flat or
## gently rising stroke keeps its drawn direction, as the plan keeps it. Pure.
static func flow_line(line: PackedVector2Array, ground_of: Callable) -> PackedVector2Array:
	if line.size() < 2:
		return line.duplicate()
	var ends := PackedFloat32Array([ground_of.call(line[0]), ground_of.call(line[-1])])
	return WaterFallPlan.orient(line, PackedFloat32Array(), ends)[0]


## The ground the preview orients by, at a world XZ point: the plan's reader
## (WaterEdit.water_ground_at: under existing water, that water's level plus the freeboard),
## so the ribbon and the carve agree on which way a stroke runs.
static func ground_reader(editor: AuthoringEditor) -> Callable:
	# WaterGeometry.water_ground_reader: the same values, each river smoothed once per reader, not
	# per point (a release's through_rises() asks every point of the line).
	var ground_of := WaterGeometry.water_ground_reader(editor.document)
	return func(xz: Vector2) -> float:
		return ground_of.call(editor.to_map_xz(Vector3(xz.x, 0.0, xz.y)))


## A drawn river `line` (world XZ) with its points on a rise moved to where the author pointed
## once the rise is cut (card painter-water-cut). The pointer's ray met the top of the rise, short
## of where it meets the ground the cut leaves, so the river as carved swerved away from the line
## on the screen at every wall (by the wall's height in a 45 degree view). Each point standing
## over the lowest ground upstream of it (in the flow's direction, flow_line(); `ground_of` the
## plan's reader) by more than half WaterCarve.CUT_FROM_M moves along its ray's ground track
## (`slant_of`: BrushTool.ray_slant, world XZ per metre of height at a world point) by that rise,
## in full from CUT_FROM_M; `scale` is world metres per map metre. A line over ground that only
## descends, or seen from above, is returned as it is. Pure.
static func through_rises(
	line: PackedVector2Array, ground_of: Callable, slant_of: Callable, scale: float = 1.0
) -> PackedVector2Array:
	if line.size() < 2 or not slant_of.is_valid():
		return line.duplicate()
	var ground := PackedFloat32Array()
	for p in line:
		ground.append(ground_of.call(p))
	return rises_moved(line, ground, slant_of, scale)


## The ground under each point of `line` (world XZ; `ground_of`), reusing `ground`, read under
## `points` (the line a frame before), over the prefix whose points did not move: a held line grows
## at its tip, so a frame reads only its new points. Pure.
static func held_ground(
	line: PackedVector2Array,
	points: PackedVector2Array,
	ground: PackedFloat32Array,
	ground_of: Callable
) -> PackedFloat32Array:
	var keep := 0
	var most := mini(mini(points.size(), ground.size()), line.size())
	while keep < most and points[keep] == line[keep]:
		keep += 1
	var out := ground.slice(0, keep)
	for i in range(keep, line.size()):
		out.append(ground_of.call(line[i]))
	return out


## through_rises() over the ground already read under each point of `line` (`ground`, one per
## point). Pure.
static func rises_moved(
	line: PackedVector2Array, ground: PackedFloat32Array, slant_of: Callable, scale: float = 1.0
) -> PackedVector2Array:
	var out := line.duplicate()
	var count := line.size()
	if count < 2 or ground.size() != count or not slant_of.is_valid():
		return out
	var uphill := WaterFallPlan.is_uphill(ground)
	var low := INF
	for k in count:
		var i := count - 1 - k if uphill else k
		low = minf(low, ground[i])
		var rise := (ground[i] - low) * scale
		var share := smoothstep(0.5 * WaterCarve.CUT_FROM_M, WaterCarve.CUT_FROM_M, rise)
		if share > 0.0:
			var slant: Vector2 = slant_of.call(Vector3(line[i].x, ground[i] * scale, line[i].y))
			out[i] = line[i] + slant * rise * share
	return out


## The length of a polyline (metres; StrokePath.line_length). Pure.
static func line_length(points: PackedVector2Array) -> float:
	return StrokePath.line_length(points)


## The readout under the ring: "River  Waist  40 ft" while a river is drawn (`length_m` > 0,
## in the level's units; LineGesture.chip), "River  Waist" or "Pond  Deep" otherwise. Pure.
static func readout(
	shape_id: int, depth_class: int, length_m: float, cell_m: float, per_cell: float, label: String
) -> String:
	var title := "River" if shape_id == Shape.RIVER else "Pond"
	var text := "%s  %s" % [title, DEPTH_LABELS[clampi(depth_class, 0, 2)]]
	return LineGesture.chip(text, length_m, cell_m, per_cell, label)


## The width now for brush size `brush_radius` (radius_for()).
func radius(brush_radius: float) -> float:
	return radius_for(brush_radius, depth)


## A Water press at world point `hit` (Ctrl held: erase). Returns true when a pond or erase
## stroke began (BrushTool dabs it); false otherwise: a river line began (`drawing`), or the
## press was refused, with the reason in the return of refusal().
func begin(editor: AuthoringEditor, erase: bool, hit: Vector3) -> bool:
	# The terrain core's refusal first: the switch off on a primitives map.
	_refusal = editor.terra.refusal()
	if _refusal != "":
		return false
	held_dabs = PackedVector3Array()
	if erase:
		if not editor.terra.erase_water_begin():
			_refusal = editor.terra.last_refusal if editor.terra.last_refusal != "" else NOTHING
			return false
		return true
	if not editor.water.can_carve():
		_refusal = NO_CARVE
		return false
	var pond := shape == Shape.POND
	if editor.terra.water_live.begin("pond" if pond else "river", depth, hit):
		# Live water (TerraWaterLive): the stroke is made as it is drawn, no preview. Both shapes
		# are line gestures here: frame() feeds a pond its capsules itself.
		pond_dabs = PackedVector3Array()
		held = PackedVector2Array()
		_live_last = hit
		gesture.begin(hit)
		return false
	if shape == Shape.POND:
		if not editor.terra.paint_pond_begin(depth, hit):
			_refusal = editor.terra.last_refusal if editor.terra.last_refusal != "" else FULL
			return false
		pond_dabs = PackedVector3Array()
		return true
	gesture.begin(hit)
	held = PackedVector2Array()
	return false


## Why the last begin() or carve() made nothing, or "".
func refusal() -> String:
	return _refusal


## True while `editor`'s Water stroke is live (TerraWaterLive: drawing a river or taking a pond's
## capsules).
static func _live(editor: AuthoringEditor) -> bool:
	if editor == null or editor.terra == null:
		return false
	return editor.terra.water_live.is_drawing() or editor.terra.water_live.is_stroking()


## One frame with the pointer's ground point at `hit` (INF: none), the river `half_width`
## wide: records the line (LineGesture.track), and drops the released stroke's preview (a river's
## veil, a pond's dabs) once it has handed over (holding()).
func track(editor: AuthoringEditor, hit: Vector3, half_width: float) -> void:
	gesture.track(hit, half_width)
	if (held.is_empty() and held_dabs.is_empty()) or holding(editor):
		return
	held = PackedVector2Array()
	held_dabs = PackedVector3Array()


## True while the released stroke's preview is still drawn: on terrain primitives until the bed
## its landing carved has drawn and the preview has faded over it (bed_share()), else, with no bed
## drawn, while landing().
func holding(editor: AuthoringEditor) -> bool:
	if editor != null and editor.terra.active() and _bed_drawn(editor):
		return bed_share(editor) > 0.0
	return landing(editor)


## The released preview's share of its strength (1: whole): from the frame the bed of this release
## draws (TerraBridge.bed_frame, the conversion's landing) down to 0 over `fade_s` (the veil's
## dissolve, a river's and a pond's alike), so the carved bed takes over from the preview and the
## water arrives over the bed from its head (card arrival-preview: held on to the first water, the
## preview read as a grey film over the new bed, and a pond's as water that drained before the real
## water came).
func bed_share(editor: AuthoringEditor, fade_s: float = POND_FADE_S) -> float:
	if editor == null or not editor.terra.active() or not _bed_drawn(editor):
		return 1.0
	var bridge: Object = editor.terra.session().bridge
	var since := (Time.get_ticks_msec() - int(bridge.get("bed_msec"))) / 1000.0
	return clampf(1.0 - since / fade_s, 0.0, 1.0)


## True once the settled landing of the release on `released_frame` has drawn its bed.
func _bed_drawn(editor: AuthoringEditor) -> bool:
	var s := editor.terra.session()
	if s == null or s.bridge == null:
		return false
	var settled := int(s.bridge.get("settled_frame"))
	return settled >= released_frame and int(s.bridge.get("bed_frame")) >= settled


## True while the stroke released on `released_frame` has not drawn its water: on terrain
## primitives until its derive has landed and its new water shows (TerraEditor.water_waiting),
## else while the water editor computes the carve.
func landing(editor: AuthoringEditor) -> bool:
	if editor == null:
		return false
	if editor.terra.active():
		return editor.terra.water_waiting(released_frame)
	return editor.water.is_working()


## Where the pointer ray from `origin` along `direction` (world) meets the height of the last
## point the river line recorded, while a river is being drawn: the line's ground past the
## map edge, where the ray finds no ground (BrushTool asks only then). Vector3.INF otherwise.
func hit_past_edge(origin: Vector3, direction: Vector3) -> Vector3:
	if not drawing or shape != Shape.RIVER or river.is_empty() or absf(direction.y) < 1e-4:
		return Vector3.INF
	var t := (gesture.height - origin.y) / direction.y
	return origin + direction * t if t > 0.0 else Vector3.INF


## The Water tool aims at what the author sees: over water the pointer's ray stops at the water
## surface (the drawn level), not at the bed under it (W1f: a Ctrl bite aimed at a pond's water
## landed 2.4 to 3.6 m along the view, where the ray met the 2 m deep basin's floor).
func hit_surface(
	editor: AuthoringEditor, origin: Vector3, direction: Vector3, ground: Vector3
) -> Vector3:
	var doc := editor.document
	if doc == null or doc.water_bodies.is_empty():
		return ground
	var courses := WaterGeometry.river_courses(doc)
	var level_of := func(at: Vector3) -> float:
		var local := editor.to_map(at)
		var level := WaterGeometry.level_at(doc, Vector2(local.x, local.z), -1, courses)
		if level == WaterGeometry.DRY:
			return -INF
		return editor.to_world(Vector3(local.x, level, local.z)).y
	return surface_hit(origin, direction, ground, level_of)


## Where the ray from `origin` along `direction` first meets water on its way down to the ground
## point `ground` it met: the ray at the water level over `ground` (`level_of`: a world point to
## the water's world height there, -INF dry), moved up to a higher surface it crosses first (a
## reach above a step) or down the ray to the first sample under water when that level stands
## over nothing (a lower reach past a step); `ground` itself when no water covers it. Pure.
static func surface_hit(
	origin: Vector3, direction: Vector3, ground: Vector3, level_of: Callable
) -> Vector3:
	if direction.y > -1e-4:
		return ground
	var level: float = level_of.call(ground)
	if level <= ground.y + SURFACE_MIN_M:
		return ground
	for i in SURFACE_TRIES:
		var at := origin + direction * ((level - origin.y) / direction.y)
		var there: float = level_of.call(at)
		if absf(there - level) <= SURFACE_MIN_M:
			return at
		if there > level:
			level = there
			continue
		# Past this point's water (a lower reach, or a shore): march down the ray to the ground.
		for k in range(1, SURFACE_MARCH + 1):
			var f := float(k) / SURFACE_MARCH
			var p := at.lerp(ground, f)
			var lv: float = level_of.call(p)
			if lv >= p.y:
				# Where the ray reaches that level, but never above the last sample found dry.
				var f_lv := (at.y - lv) / (at.y - ground.y)
				return at.lerp(ground, clampf(f_lv, f - 1.0 / SURFACE_MARCH, f))
		return ground
	return ground


## Carves the river drawn so far (the release) with half-width `half_width`. Returns false
## when refused (refusal() says why; a line too short to carve is silently dropped). `slant_of`
## (BrushTool.ray_slant; none in a test that gives the line itself) lets the points drawn on a
## rise land where the author pointed once it is cut (through_rises()).
func carve(editor: AuthoringEditor, half_width: float, slant_of: Callable = Callable()) -> bool:
	_refusal = ""
	var line := gesture.finish()
	if line.is_empty():
		return true
	line = through_rises(line, ground_reader(editor), slant_of, editor.map_scale())
	released_frame = Engine.get_process_frames()
	var id := editor.terra.carve_river(line, PackedFloat32Array([half_width]), depth, speed)
	if id < 0 and editor.terra.last_refusal != "":
		_refusal = editor.terra.last_refusal
		return false
	if id < 0:
		var reasons := {
			WaterEditor.REFUSED_NO_CARVE: NO_CARVE,
			WaterEditor.REFUSED_FULL: FULL,
			WaterEditor.REFUSED_IN_WATER: IN_WATER,
		}
		_refusal = reasons.get(editor.water.last_refusal, "")
		if editor.water.last_refusal == WaterEditor.REFUSED_PLAN:
			# The conditioner refused the stroke whole: its hint says why and what to do.
			_refusal = load(WaterEdit.HINTS_PATH).toast_text(editor.water.last_hints)
		return _refusal == ""
	_hint = load(WaterEdit.HINTS_PATH).toast_text(editor.water.last_hints)
	held = flow_line(line, ground_reader(editor))
	held_radius = half_width
	return true


## Keeps a pond stroke's dab at `hit` of `radius` for its preview (a third of the radius
## apart).
func record_dab(hit: Vector3, dab_radius: float) -> void:
	var at := Vector3(hit.x, hit.z, dab_radius)
	if not pond_dabs.is_empty():
		var last := pond_dabs[-1]
		var moved := Vector2(last.x, last.y).distance_to(Vector2(at.x, at.y))
		if moved < dab_radius * 0.33 and absf(last.z - dab_radius) < 0.05:
			return
	pond_dabs.append(at)


## Drops a gesture's state (release or cancel).
func reset() -> void:
	gesture.reset()
	pond_dabs = PackedVector3Array()
	_live_ground = Callable()
	_held_points = PackedVector2Array()
	_held_ground = PackedFloat32Array()


## The readout text now: when `erasing`, ERASE_TEXT with `erased_m`, the length of the rivers
## the stroke will remove (erase_courses(); 0 at rest or with none touched: the label alone),
## else readout() with the line's length while a river is drawn (the gesture's: the line a
## release would carve).
func readout_text(
	erasing: bool, cell_m: float, per_cell: float, label: String, erased_m: float = 0.0
) -> String:
	if erasing:
		return LineGesture.chip(ERASE_TEXT, erased_m, cell_m, per_cell, label)
	return readout(shape, depth, gesture.length(), cell_m, per_cell, label)


## The river reaches the erase stroke in progress on `editor` will remove (they go whole), as
## [course, half-width] pairs: each course its world XZ line, first point upstream, and its
## half-width in metres. Empty with no erase stroke.
static func erase_courses(editor: AuthoringEditor) -> Array:
	var out: Array = []
	for body in editor.water.erase_touched():
		var course := PackedVector2Array()
		for p: Vector2 in WaterGeometry.river_course(body)[0]:
			var world := editor.to_world(Vector3(p.x, 0.0, p.y))
			course.append(Vector2(world.x, world.z))
		out.append([course, body.half_widths[0] * editor.map_scale()])
	return out


## The length of the rivers the erase stroke in progress on `editor` will remove (metres).
static func erased_length(editor: AuthoringEditor) -> float:
	var total := 0.0
	for pair: Array in erase_courses(editor):
		total += StrokePath.line_length(pair[0])
	return total


## The previews under the ring on `cursor` (see the header): the river being drawn up to the
## pointer at `hit` with half-width `half_width`, or the released one's veil whose carve computes;
## with a stroke held (`stroking`), the reaches an erase (`erasing`) will remove, or a pond's dabs;
## after a release, its veil (a river's or a pond's) until it has dissolved over its bed
## (holding()).
func draw(
	cursor: BrushCursor,
	editor: AuthoringEditor,
	hit: Vector3,
	half_width: float,
	stroking: bool,
	erasing: bool
) -> void:
	var ground := LineRibbon.on_ground(cursor.camera, editor)
	if _live(editor):
		return
	if drawing and not river.is_empty():
		var flow := flow_line(gesture.live(hit), ground_reader(editor))
		LineRibbon.draw(cursor, ground, flow, half_width, ribbon_style())
	elif not held.is_empty():
		_draw_river(cursor, editor, bed_share(editor))
	if not stroking:
		_draw_pond(cursor, editor, held_dabs, bed_share(editor) if not held_dabs.is_empty() else 0.0)
		return
	if erasing:
		for pair: Array in erase_courses(editor):
			LineRibbon.draw(cursor, ground, pair[0], pair[1], LineRibbon.ERASE_STYLE)
	elif shape == Shape.POND:
		_draw_pond(cursor, editor, pond_dabs, 1.0)


## A pond stroke's dabs drawn as pond_shape() on the cursor's glow layer at `strength` (1 whole;
## less, a released preview dissolving over its bed: pond_cover()), in the scene's light. The shape
## is built once per set of dabs (a stroke only adds them); a frame only projects its points.
func _draw_pond(
	cursor: BrushCursor, editor: AuthoringEditor, dabs: PackedVector3Array, strength: float
) -> void:
	if dabs.is_empty() or strength <= 0.0:
		return
	var key := [dabs.size(), dabs[0], dabs[-1]]
	if key != _pond_key:
		_pond_key = key
		_pond_shape = pond_shape(dabs, LineRibbon.height_reader(editor))
	_draw_veil(cursor, _pond_shape, strength)


## The held river's line drawn as river_shape() at `strength`, as _draw_pond() draws a pond's: built
## once per held line, dissolving over its bed (pond_cover()).
func _draw_river(cursor: BrushCursor, editor: AuthoringEditor, strength: float) -> void:
	if held.size() < 2 or strength <= 0.0:
		return
	var key := [held.size(), held[0], held[-1], held_radius]
	if key != _river_key:
		_river_key = key
		_river_shape = river_shape(held, held_radius, LineRibbon.height_reader(editor))
	_draw_veil(cursor, _river_shape, strength)


## A veil (pond_shape(), river_shape()) on the cursor's glow layer at `strength`, each point's cover
## pond_cover() of its order, in the scene's light; a frame only projects its points.
static func _draw_veil(cursor: BrushCursor, veil: Dictionary, strength: float) -> void:
	var at: PackedVector3Array = veil.get("points", PackedVector3Array())
	if at.is_empty():
		return
	var light := LineRibbon.light_of({}, FoliageLight.last_sun)
	var order: PackedFloat32Array = veil.order
	var points := PackedVector2Array()
	points.resize(at.size())
	var colors: PackedColorArray = (veil.colors as PackedColorArray).duplicate()
	for k in at.size():
		points[k] = cursor.camera.unproject_position(at[k])
		var cover := pond_cover(strength, order[k])
		var lit := colors[k] * (light * cover)
		lit.a = colors[k].a * cover
		colors[k] = lit
	var item := cursor.glow_item()
	RenderingServer.canvas_item_add_triangle_array(
		item if item.is_valid() else cursor.canvas.get_canvas_item(), veil.indices, points, colors
	)


## How much of a released pond preview still stands at a point whose dissolve order is `order`
## (pond_shape(): 0 on the outline, 1 the last to go) at `strength` (1 whole, 0 gone): the cover
## goes from 1 to 0 over POND_DISSOLVE of the order as its front passes. Pure.
static func pond_cover(strength: float, order: float) -> float:
	var front := (1.0 - strength) * (1.0 + POND_DISSOLVE)
	return smoothstep(front - POND_DISSOLVE, front, order)


## A soft blob noise in 0..1 at world XZ `p`, POND_BLOB_M across (value noise, smoothed). Pure.
static func pond_blob(p: Vector2) -> float:
	var g := p / POND_BLOB_M
	var c := g.floor()
	var f := g - c
	f = f * f * (Vector2(3.0, 3.0) - 2.0 * f)
	var top := lerpf(_lattice(c.x, c.y), _lattice(c.x + 1.0, c.y), f.x)
	var bottom := lerpf(_lattice(c.x, c.y + 1.0), _lattice(c.x + 1.0, c.y + 1.0), f.x)
	return lerpf(top, bottom, f.y)


## pond_blob()'s value at lattice point (`x`, `z`), in 0..1.
static func _lattice(x: float, z: float) -> float:
	var h := sin(x * 127.1 + z * 311.7) * 43758.5453
	return h - floorf(h)


## A pond stroke's dabs (Vector3(x, z, radius) world) as one shape: their union on a POND_CELL_M
## grid, each point on the ground (`height_of`: LineRibbon.height_reader) lifted 5 cm, filled
## evenly to a soft edge POND_SOFT_M inside its outline in POND_COLOR at POND_ALPHA, premultiplied
## for the glow layer, and each point's dissolve order (pond_cover(): its depth inside the outline
## as a share of the deepest, wobbled by pond_blob()): {"points": world, "colors", "order",
## "indices"}. Each disc used to be drawn flat at its centre's height and faintly filled, so the
## overlaps piled up into an airbrushed haze that ran off the ground on a slope (card
## arrival-preview). Pure but for `height_of`.
static func pond_shape(dabs: PackedVector3Array, height_of: Callable) -> Dictionary:
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for d in dabs:
		lo = lo.min(Vector2(d.x - d.z, d.y - d.z))
		hi = hi.max(Vector2(d.x + d.z, d.y + d.z))
	var nx := int(ceil((hi.x - lo.x) / POND_CELL_M)) + 1
	var nz := int(ceil((hi.y - lo.y) / POND_CELL_M)) + 1
	# Per grid point: how far inside the outline it lies (m), the deepest any disc puts it.
	var inner := PackedFloat32Array()
	inner.resize(nx * nz)
	for d in dabs:
		var i0 := maxi(0, int(floor((d.x - d.z - lo.x) / POND_CELL_M)))
		var i1 := mini(nx - 1, int(ceil((d.x + d.z - lo.x) / POND_CELL_M)))
		var j0 := maxi(0, int(floor((d.y - d.z - lo.y) / POND_CELL_M)))
		var j1 := mini(nz - 1, int(ceil((d.y + d.z - lo.y) / POND_CELL_M)))
		for j in range(j0, j1 + 1):
			for i in range(i0, i1 + 1):
				var p := lo + Vector2(i, j) * POND_CELL_M
				var c := d.z - p.distance_to(Vector2(d.x, d.y))
				inner[j * nx + i] = maxf(inner[j * nx + i], c)
	return _veil(inner, lo, Vector2i(nx, nz), height_of, POND_SOFT_M)


## A held river's line (world XZ, first point upstream) at half-width `radius` as the pond's veil
## (pond_shape()) along its course: the band within `radius` of the line, round at both ends, on
## the same grid and ground, filled to a soft edge (POND_SOFT_M, at most half the half-width so a
## brook's veil still reaches POND_ALPHA on its centre line) in POND_COLOR at POND_ALPHA, and each
## point's dissolve order its depth inside the band as a share of the half-width, wobbled by
## pond_blob(): it dissolves from both banks in onto the centre line (pond_cover()). The probe
## for this (card arrival-river-preview) also tried the veil drawing back from its tail toward
## the head: it reversed the motion just as the water set out from the head, and mottled
## mid-fade. Empty arrays for a line under two points. Pure but for `height_of`.
static func river_shape(
	line: PackedVector2Array, radius: float, height_of: Callable
) -> Dictionary:
	if line.size() < 2 or radius <= 0.0:
		return _veil(PackedFloat32Array(), Vector2.ZERO, Vector2i.ZERO, height_of, 1.0)
	var pad := Vector2(radius, radius)
	var lo := line[0] - pad
	var hi := line[0] + pad
	for p in line:
		lo = lo.min(p - pad)
		hi = hi.max(p + pad)
	var nx := int(ceil((hi.x - lo.x) / POND_CELL_M)) + 1
	var nz := int(ceil((hi.y - lo.y) / POND_CELL_M)) + 1
	# Per grid point: how far inside the band it lies (m), the nearest segment's say.
	var inner := PackedFloat32Array()
	inner.resize(nx * nz)
	for s in line.size() - 1:
		var a := line[s]
		var seg := line[s + 1] - a
		var span := seg.length()
		var i0 := maxi(0, int(floor((minf(a.x, a.x + seg.x) - radius - lo.x) / POND_CELL_M)))
		var i1 := mini(nx - 1, int(ceil((maxf(a.x, a.x + seg.x) + radius - lo.x) / POND_CELL_M)))
		var j0 := maxi(0, int(floor((minf(a.y, a.y + seg.y) - radius - lo.y) / POND_CELL_M)))
		var j1 := mini(nz - 1, int(ceil((maxf(a.y, a.y + seg.y) + radius - lo.y) / POND_CELL_M)))
		for j in range(j0, j1 + 1):
			for i in range(i0, i1 + 1):
				var p := lo + Vector2(i, j) * POND_CELL_M
				var t := clampf((p - a).dot(seg) / maxf(span * span, 1e-8), 0.0, 1.0)
				var c := radius - p.distance_to(a + seg * t)
				inner[j * nx + i] = maxf(inner[j * nx + i], c)
	return _veil(inner, lo, Vector2i(nx, nz), height_of, minf(POND_SOFT_M, 0.5 * radius))


## The veil pond_shape() and river_shape() share, from `inner` (per point of a `size` grid of
## POND_CELL_M cells from `lo`, world XZ: how far inside the outline it lies, m): every cell with a
## corner inside, each point on the ground lifted 5 cm, at POND_ALPHA in to a soft edge `soft_m`
## inside the outline, and its dissolve order its depth as a share of the deepest, wobbled by
## pond_blob().
static func _veil(
	inner: PackedFloat32Array,
	lo: Vector2,
	size: Vector2i,
	height_of: Callable,
	soft_m: float
) -> Dictionary:
	var nx := size.x
	var nz := size.y
	var deepest := 0.001
	for c in inner:
		deepest = maxf(deepest, c)
	var slot := PackedInt32Array()
	slot.resize(nx * nz)
	slot.fill(-1)
	var points := PackedVector3Array()
	var colors := PackedColorArray()
	var order := PackedFloat32Array()
	var indices := PackedInt32Array()
	for j in nz - 1:
		for i in nx - 1:
			var corners: Array[Vector2i] = [
				Vector2i(i, j), Vector2i(i + 1, j), Vector2i(i + 1, j + 1), Vector2i(i, j + 1)
			]
			var quad := PackedInt32Array()
			var any := 0.0
			for at in corners:
				quad.append(at.y * nx + at.x)
				any += maxf(inner[quad[-1]], 0.0)
			if any <= 0.0:
				continue
			for n in 4:
				var k := quad[n]
				if slot[k] >= 0:
					continue
				slot[k] = points.size()
				var world := lo + Vector2(corners[n]) * POND_CELL_M
				var p := Vector3(world.x, 0.0, world.y)
				p.y = float(height_of.call(p)) + 0.05
				points.append(p)
				var a := POND_ALPHA * smoothstep(0.0, 1.0, clampf(inner[k] / soft_m, 0.0, 1.0))
				colors.append(Color(POND_COLOR * a, a))
				var depth_share := clampf(inner[k] / deepest, 0.0, 1.0)
				order.append(lerpf(depth_share, pond_blob(world), POND_BLOB_SHARE))
			indices.append_array(
				[slot[quad[0]], slot[quad[1]], slot[quad[2]], slot[quad[0]], slot[quad[2]], slot[quad[3]]]
			)
	return {"points": points, "colors": colors, "order": order, "indices": indices}


# ============================================================================
# BrushMode hooks
# ============================================================================


## A brook may be narrower than the other brushes allow.
func min_radius() -> float:
	return WaterBody.MIN_HALF_WIDTH_M


## The water radius (a Ctrl erase keeps the plain brush size), a pond's growing with dwell.
func stroke_radius(brush: BrushTool) -> float:
	if _erasing(brush):
		return brush.get_radius()
	var width := radius(brush.get_radius())
	if brush.stroking and shape == Shape.POND:
		width *= 1.0 + POND_DWELL_GROW * clampf(brush.dwell / BrushTool.DWELL_MAX, 0.0, 1.0)
	return width


## A pond or erase stroke for the brush to dab, or a river's line; a refusal says why.
func press(brush: BrushTool) -> bool:
	if begin(brush.editor, brush.press_ctrl, brush.hit):
		return true
	if refusal() != "":
		brush.refused.emit(refusal())
	return false


## True when the press began a river's line.
func took_press() -> bool:
	return drawing


func frame(brush: BrushTool) -> void:
	track(brush.editor, brush.hit, radius(brush.get_radius()))
	if drawing and _live(brush.editor):
		# The early brush: with the same-frame landing it resolves the pointer and starts the
		# derive before every other node, so the late Joiner can land it before the draw.
		brush.process_priority = LIVE_PRIORITY if TerraWaterLive.join else 1
		var live := brush.editor.terra.water_live
		if live.is_stroking():
			if brush.hit != Vector3.INF:
				live.dab(_live_last, brush.hit, radius(brush.get_radius()))
				_live_last = brush.hit
			live.flush()
		else:
			live.river_frame(_held_line(brush), radius(brush.get_radius()))


## A live river's held line, as the release would carve it (through_rises(); the ground is read
## only where the line moved: held_ground()); as drawn with `held_through_rises` off. The move
## eases in over ROUTE_EASE_FRAMES once the line is a river: the pool's stub moves nothing and
## can flood a dip the river's moved tip drained in one frame (terraform.md, the press flash).
func _held_line(brush: BrushTool) -> PackedVector2Array:
	var t := Time.get_ticks_usec()
	var line := gesture.line()
	if not held_through_rises or line.size() < 2:
		return line
	if not _live_ground.is_valid():
		_live_ground = ground_reader(brush.editor)
	_held_ground = held_ground(line, _held_points, _held_ground, _live_ground)
	_held_points = line
	var out := rises_moved(line, _held_ground, brush.ray_slant, brush.editor.map_scale())
	var river := StrokePath.line_length(line) / brush.editor.map_scale() >= StrokePath.MIN_LENGTH_M
	_route_frames = mini(_route_frames + 1, ROUTE_EASE_FRAMES) if river else 0
	if river and _route_frames < ROUTE_EASE_FRAMES:
		out = eased_toward(line, out, float(_route_frames) / ROUTE_EASE_FRAMES)
	held_usec = Time.get_ticks_usec() - t
	return out


## `drawn` (world XZ) moved `share` (0..1) of the way to `moved` (the same points routed). Pure.
static func eased_toward(
	drawn: PackedVector2Array, moved: PackedVector2Array, share: float
) -> PackedVector2Array:
	var out := moved.duplicate()
	for i in mini(out.size(), drawn.size()):
		out[i] = drawn[i].lerp(moved[i], share)
	return out


## Keeps a pond stroke's dab for its preview.
func dabbed(brush: BrushTool) -> void:
	if not brush.press_ctrl and shape == Shape.POND:
		record_dab(brush.hit, stroke_radius(brush))


## Carves a river being drawn (a refusal says why).
func end(brush: BrushTool) -> void:
	_hint = ""
	if _live(brush.editor):
		brush.process_priority = 1
		if brush.editor.terra.water_live.is_stroking():
			brush.editor.terra.water_live.end_pond()
		elif drawing:
			var line := gesture.finish()
			if not line.is_empty():
				# The held frames' reader, ground and ease, so the line is exactly the last held one.
				if not _live_ground.is_valid():
					_live_ground = ground_reader(brush.editor)
				var ground := held_ground(line, _held_points, _held_ground, _live_ground)
				var moved := rises_moved(line, ground, brush.ray_slant, brush.editor.map_scale())
				if held_through_rises and _route_frames > 0 and _route_frames < ROUTE_EASE_FRAMES:
					moved = eased_toward(line, moved, float(_route_frames) / ROUTE_EASE_FRAMES)
				brush.editor.terra.water_live.end_river(moved, radius(brush.get_radius()))
			else:
				brush.editor.terra.water_live.cancel()
		reset()
		held_dabs = PackedVector3Array()
		return
	var slant := brush.ray_slant
	if drawing and brush.editor != null and not carve(brush.editor, radius(brush.get_radius()), slant):
		brush.refused.emit(refusal())
	elif _hint != "":
		# The conditioner cut through a rise, kept something as drawn or could not fix it: said,
		# never blocking, and once the stroke has landed (what it says is then true of the map).
		_say_hints(brush, brush.editor.water.river_hints_landed)
	elif shape == Shape.POND and not brush.press_ctrl and brush.editor != null:
		_say_hints(brush, brush.editor.water.pond_hints_landed)
	# A pond's dabs stay drawn until its water does (track() drops them).
	var kept := pond_dabs if shape == Shape.POND and not brush.press_ctrl else PackedVector3Array()
	reset()
	held_dabs = kept
	if not kept.is_empty():
		released_frame = Engine.get_process_frames()


## Says what the edit just made has to say (a river: it cut through a rise, an end was kept as
## drawn; a pond: a head above it, an end a fall above it). The edit is computed on a worker, so
## the words come when it lands (`landed`: WaterEditor.river_hints_landed or pond_hints_landed).
func _say_hints(brush: BrushTool, landed: Signal) -> void:
	var water := brush.editor.water
	var said := func(hints: Array) -> void:
		var text: String = load(WaterEdit.HINTS_PATH).toast_text(hints)
		if text != "":
			brush.refused.emit(text)
	if water.is_working():
		if not landed.is_connected(said):
			landed.connect(said, CONNECT_ONE_SHOT)
	else:
		said.call(water.last_hints)


func cancel(brush: BrushTool) -> void:
	if drawing and brush != null and _live(brush.editor):
		brush.editor.terra.water_live.cancel()
	reset()
	held_dabs = PackedVector3Array()


func has_shapes() -> bool:
	return true


## Tab: River to Pond and back (the pane's tiles follow, BrushTool.shape_toggled).
func toggle_shape(brush: BrushTool) -> bool:
	shape = Shape.POND if shape == Shape.RIVER else Shape.RIVER
	brush.redraw()
	return true


## From the size the ring shows, so a notch always changes it visibly; with Ctrl held (the
## erase ring), the plain brush size.
func step(brush: BrushTool, steps: int) -> void:
	if brush.ctrl:
		super.step(brush, steps)
		return
	brush.set_radius(radius(radius(brush.get_radius()) * pow(BrushTool.RADIUS_STEP, steps)))


## The river's blue, or the erase salmon every brush erases in.
func cursor_tint(brush: BrushTool) -> Color:
	return BrushCursor.CLEAR_TINT if _erasing(brush) else TINT


## The chip (readout_text()), an erase stroke's with the length of the rivers it will remove.
func cursor_text(brush: BrushTool) -> String:
	var erasing := _erasing(brush)
	var erased := 0.0
	if erasing and brush.stroking and brush.editor != null:
		erased = erased_length(brush.editor)
	return readout_text(
		erasing, brush.unit_cell_m, brush.unit_per_cell, brush.unit_label, erased
	)


## The previews (draw()) under the ring.
func draw_cursor(brush: BrushTool, cursor: BrushCursor) -> void:
	if brush.editor != null:
		var width := radius(brush.get_radius())
		var erasing := _erasing(brush)
		draw(cursor, brush.editor, brush.hit, width, brush.stroking, erasing)
	super.draw_cursor(brush, cursor)


## True while Ctrl erases: held at the press during a gesture, else held now.
func _erasing(brush: BrushTool) -> bool:
	return brush.press_ctrl if (brush.stroking or brush.pressed) else brush.ctrl
