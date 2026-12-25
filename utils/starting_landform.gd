class_name StartingLandform
extends RefCounted

## The landform a new map opens with. A recipe is a pure function of the flat new document
## and the seed: it returns what it draws, never writing heights or water. Its shape is a list
## of form hints (a trough, a hill, a crown, plateaus, a cut, a lake), its water the river
## lines it draws ("rivers": [{"line", "half_width", "depth"}], upstream first) and its
## crossings placers (Callables run on the derived document, each returning its report line:
## a crossing needs the water as the terrain core derives it). LandformPrims turns the hints
## and lines into terrain primitives, derives them, and then runs the placers. The stage
## (where the glade goes), the glade, open ground and the wood come back beside them. No
## history entry: a new map starts clean.
##
## No sameness. A landform is a shape plus a small palette of features,
## and the seed draws from the palette: not every valley has a river, not every river a
## crossing, and a dry draw is a complete map on its own. The shape varies too (heading,
## offset, bend) within bounds that keep the recipe recognisable, so siblings read as the
## same place drawn again. The recipe bodies are LandformRecipes (the Valley), LandformHilltop,
## LandformTerraces, LandformLakeshore and LandformGorge; this class holds the kinds, the
## seeded frame and the shared steps every recipe composes: outline distance
## fields (a warped disc, a rounded box) and the tier inset HeightBrush.tier_goal wants, so a
## recipe's plateau is the Sculpt tool's own terrace, a line clipped to the map and wobbled, a
## crossing placed (or spanned between chosen anchors) on the derived water and given an id, a
## surface painted along a line. A big or long map grows past the recipe's one place
## (LandformGrowth): the recipes turn and widen their shapes on it, and LandformPrims adds the
## extras growth draws on the derived ground.
##
## Seeds. Every draw comes from a RandomNumberGenerator seeded from the map seed xor one
## constant per feature (stream()), so the frame, the
## feature draws, the river's wobble, the tributary and the crossing each have their own
## stream and a change in one feature's draw does not shuffle the others.

const FLAT := "flat"
const VALLEY := "valley"
const HILLTOP := "hilltop"
const TERRACES := "terraces"
const LAKESHORE := "lakeshore"
const GORGE := "gorge"
## Every kind, in tile order.
const KINDS: Array[String] = [FLAT, VALLEY, HILLTOP, TERRACES, LAKESHORE, GORGE]
## Tile names and the captions under them. A caption describes the landform, not the draw,
## so an author is not promised a ford this seed did not draw.
const NAMES := {
	FLAT: "Flat",
	VALLEY: "Valley",
	HILLTOP: "Hilltop",
	TERRACES: "Terraces",
	LAKESHORE: "Lakeshore",
	GORGE: "Gorge",
}
const CAPTIONS := {
	FLAT: "Level ground, yours to shape",
	VALLEY: "A broad valley; often a river runs down it",
	HILLTOP: "A rounded hill, often with a rock-lipped crown",
	TERRACES: "Tiers stepping down across the map",
	LAKESHORE: "A deep lake over one corner, its shore the stage",
	GORGE: "A ravine with rock walls winding across the map",
}
const DEFAULT := VALLEY

## Feature streams (stream()): one constant per feature.
const STREAM_FRAME := 0x1F3A5
const STREAM_FEATURES := 0x2B7E1
const STREAM_RIVER := 0x3C9D7
const STREAM_TRIBUTARY := 0x4D1E3
## The Hilltop's and the Lakeshore's setting (a stream of its own, so their seeds do not read
## alike): the wood (LandformPlacement.wood) and, on a wide map, where the hill or lake stands.
const STREAM_SETTING := 0x6F4A3

## The extent the recipes' meters are written for (150 ft); size_scale() is 0.8 / 1.0 / 1.2
## at 100 / 150 / 200 ft.
const REFERENCE_EXTENT_M := 45.72
## The fixed camera's horizontal look direction in map XZ (game_map.tscn's Camera3D stands
## at +x, +z and looks along (-1, -1) at a 45 degree yaw, pitched 21.6 degrees down), and the
## direction from a feature toward the camera. A recipe that puts a stage "facing the
## camera" or a wall "where the camera sees it" composes with these, never with +z alone
## (a recipe that assumed the camera looked along -z would put a hill's "camera" shoulder half
## round its side and run a gorge heading of 45 degrees straight along the view).
const VIEW := Vector2(-0.70710678, -0.70710678)
const NEAR := Vector2(0.70710678, 0.70710678)
## A clipped line is walked this finely to find where it meets the map edge.
const CLIP_STEP_M := 0.25
## The wavelength of a river's wobble along its course.
const WOBBLE_WAVE_M := 14.0
## A crossing is drawn this far either side of the water's centerline (CrossingPlacement
## searches SEARCH_M further for the banks).
const CROSSING_DRAW_M := 3.5


## Runs the recipe for `kind` on `doc` (a flat document of the map's size) with `seed_value`.
## Returns {"stage": Vector2 (map XZ meters, where the glade goes), "report": String (what
## was drawn, with any refusal in plain words), "form": [hints], "rivers": [{"line",
## "half_width", "depth"}], "crossings": [Callable(doc) -> String]}, and optionally "glade"
## (a line glade for NewMap.paint_starting_cover; the Valley's floor), "clearings", "open",
## "keepout" and "wood". The document's heights and water are left as they are; only a dry
## wash is painted into it. FLAT and an unknown kind return no form. `biome_id` is the
## starting biome (the crossing's style and the dry wash's surface).
static func apply(
	doc: MapDocument,
	kind: String,
	seed_value: int,
	biome_id: String = "",
	root: String = PaletteLibrary.DEFAULT_ROOT,
	skip_wash_paint: bool = false
) -> Dictionary:
	var shaped := {}
	match kind:
		VALLEY:
			shaped = LandformRecipes.valley(doc, seed_value, biome_id, root, skip_wash_paint)
		HILLTOP:
			shaped = LandformHilltop.hilltop(doc, seed_value, biome_id)
		TERRACES:
			shaped = LandformTerraces.terraces(doc, seed_value, biome_id)
		LAKESHORE:
			shaped = LandformLakeshore.lakeshore(doc, seed_value, biome_id)
		GORGE:
			shaped = LandformGorge.gorge(doc, seed_value, biome_id, root, skip_wash_paint)
		_:
			return {"stage": Vector2.ZERO, "report": "flat"}
	return shaped


## The generator of one feature's draws: seeded from `seed_value` xor the feature's stream
## constant.
static func stream(seed_value: int, feature: int) -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	rng.seed = (seed_value ^ feature) & 0x7fffffffffffffff
	return rng


## The map's half extent (meters; maps are square, the smaller axis otherwise).
static func half_extent(doc: MapDocument) -> float:
	return minf(doc.extent_m().x, doc.extent_m().y) * 0.5


## How the recipes' depths and falls scale with the map: 0.8 at 100 ft, 1.0 at 150, 1.2 at
## 200, about 1.68 at 320 (NewMap.MAX_FT; big maps grow through LandformGrowth), so a landform
## keeps its proportions without a small map becoming a pit. A map that is not square scales by
## its smaller side, the one half_extent() composes on.
static func size_scale(doc: MapDocument) -> float:
	return clampf(0.4 + 0.6 * 2.0 * half_extent(doc) / REFERENCE_EXTENT_M, 0.5, 1.7)


## One of eight headings (45 degree steps) as a unit direction.
static func heading(rng: RandomNumberGenerator) -> Vector2:
	var angle := rng.randi_range(0, 7) * PI / 4.0
	return Vector2(cos(angle), sin(angle))


## The nearest point of polyline `points` to `p`: Vector3(distance, arc length at it, the
## segment index). A single point is its own polyline.
static func nearest_on(points: PackedVector2Array, p: Vector2) -> Vector3:
	if points.size() < 2:
		return Vector3(p.distance_to(points[0]) if not points.is_empty() else INF, 0.0, 0.0)
	var best := Vector3(INF, 0.0, 0.0)
	var walked := 0.0
	for k in points.size() - 1:
		var a := points[k]
		var b := points[k + 1]
		var q := Geometry2D.get_closest_point_to_segment(p, a, b)
		var d := p.distance_to(q)
		if d < best.x:
			best = Vector3(d, walked + a.distance_to(q), float(k))
		walked += a.distance_to(b)
	return best


## The point `s` meters of arc along polyline `points` (clamped to its ends) and the unit
## direction of the segment there: {"point": Vector2, "dir": Vector2}.
static func along(points: PackedVector2Array, s: float) -> Dictionary:
	var walked := 0.0
	for k in points.size() - 1:
		var length := points[k].distance_to(points[k + 1])
		var dir := (points[k + 1] - points[k]).normalized()
		if s <= walked + length or k == points.size() - 2:
			var t := clampf((s - walked) / maxf(length, 1e-6), 0.0, 1.0)
			return {"point": points[k].lerp(points[k + 1], t), "dir": dir}
		walked += length
	return {"point": points[0] if not points.is_empty() else Vector2.ZERO, "dir": Vector2.RIGHT}


## A rounded hill's profile: 1 at the center, a cosine fall to 0 at t = 1 (distance over
## radius) and beyond, with no crease at the foot.
static func bump(t: float) -> float:
	if t >= 1.0:
		return 0.0
	return 0.5 * (1.0 + cos(PI * maxf(t, 0.0)))


## A low-frequency smooth noise seeded from `rng` (one wave per `wave` meters) for warping
## an outline: a shore, a crown, a terrace edge.
static func warp_noise(rng: RandomNumberGenerator, wave: float) -> FastNoiseLite:
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.seed = rng.randi() & 0x7fffffff
	noise.frequency = 1.0 / wave
	return noise


## The signed distance of `p` inside a disc of `radius` about `center` (positive inside)
## whose outline is pushed in and out by up to `warp` of the radius by `noise` read around
## the circle (periodic, so the shore has no seam). Null noise: a plain disc.
static func disc_distance(
	p: Vector2, center: Vector2, radius: float, noise: FastNoiseLite, warp: float
) -> float:
	var offset := p - center
	var r := radius
	if noise != null and warp > 0.0:
		var angle := offset.angle()
		# The noise read on a circle of the disc's size, so the warp has about two waves of
		# detail per quarter turn whatever the radius.
		var ring := radius * 0.5
		r *= 1.0 + warp * noise.get_noise_2d(ring * cos(angle), ring * sin(angle))
	return r - offset.length()


## True when `p` lies on the map at least `margin` meters inside its edge.
static func inside(doc: MapDocument, p: Vector2, margin: float) -> bool:
	var half := doc.extent_m() * 0.5 - Vector2(margin, margin)
	return absf(p.x) <= half.x and absf(p.y) <= half.y


## `p` moved onto the map at least `margin` inside its edge.
static func clamped(doc: MapDocument, p: Vector2, margin: float) -> Vector2:
	var half := doc.extent_m() * 0.5 - Vector2(margin, margin)
	return p.clamp(-half, half)


## The run of polyline `points` that lies on the map at least `margin` inside its edge,
## resampled every `spacing` meters with both ends kept (the first and last points sit
## within CLIP_STEP_M of the margin line). Empty when the line misses the map.
static func map_line(
	doc: MapDocument, points: PackedVector2Array, margin: float, spacing: float
) -> PackedVector2Array:
	var total := 0.0
	for k in points.size() - 1:
		total += points[k].distance_to(points[k + 1])
	var fine := PackedVector2Array()
	var steps := maxi(1, ceili(total / CLIP_STEP_M))
	for n in steps + 1:
		var p: Vector2 = along(points, total * n / steps).point
		if inside(doc, p, margin):
			fine.append(p)
		elif not fine.is_empty():
			break
	if fine.size() < 2:
		return PackedVector2Array()
	var widths := PackedFloat32Array()
	widths.resize(fine.size())
	widths.fill(1.0)
	return WaterEdit.resample(fine, widths, spacing)[0]


## `points` pushed across their course by a smooth seeded wobble of up to `amplitude`
## meters (one noise wave per WOBBLE_WAVE_M of arc), kept `margin` inside the map.
static func wobbled(
	doc: MapDocument, points: PackedVector2Array, amplitude: float, rng: RandomNumberGenerator
) -> PackedVector2Array:
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.seed = rng.randi() & 0x7fffffff
	noise.frequency = 1.0 / WOBBLE_WAVE_M
	var phase := rng.randf_range(0.0, 1000.0)
	var out := PackedVector2Array()
	var arc := 0.0
	for i in points.size():
		if i > 0:
			arc += points[i - 1].distance_to(points[i])
		var prev := points[maxi(i - 1, 0)]
		var next := points[mini(i + 1, points.size() - 1)]
		var dir := (next - prev).normalized()
		var normal := Vector2(-dir.y, dir.x)
		var push := amplitude * noise.get_noise_1d(arc + phase)
		out.append(clamped(doc, points[i] + normal * push, 0.3))
	return out


## A river a recipe draws: `line` (map XZ, upstream first) with one half-width and a depth
## class, as LandformPrims makes it a river primitive. The derive cuts its bed and solves its
## levels and falls; nothing is planned or carved here.
static func river(
	line: PackedVector2Array, half_width: float, depth: WaterBody.Depth
) -> Dictionary:
	return {"line": line, "half_width": half_width, "depth": depth}


## `line` resampled every WaterEdit.RESAMPLE_M of arc, both ends kept: the spacing of a river's
## course, which a recipe's crossing search walks two points either side of a candidate.
static func fine(line: PackedVector2Array) -> PackedVector2Array:
	var widths := PackedFloat32Array()
	widths.resize(line.size())
	widths.fill(1.0)
	return WaterEdit.resample(line, widths)[0]


## A crossing of `kind` drawn across the water at `at` (a point on the water's centerline
## running along `direction`), placed by CrossingPlacement and appended to `doc.crossings`
## with the id CrossingEditor.add would give it. {"crossing": Crossing or null, "refusal":
## StringName} as place() returns it; a refused line leaves the document as it was.
static func place_crossing(
	doc: MapDocument, at: Vector2, direction: Vector2, kind: Crossing.Kind, style: String
) -> Dictionary:
	var normal := Vector2(-direction.y, direction.x) * CROSSING_DRAW_M
	var placed := CrossingPlacement.place(doc, at - normal, at + normal, kind, -1.0, style)
	var crossing: Crossing = placed.crossing
	if crossing == null:
		return placed
	var crossing_id := doc.next_crossing_id()
	if crossing_id < 0:
		return {"crossing": null, "refusal": &"full"}
	crossing.id = crossing_id
	var problem := MapCrossingIO.crossing_problem(crossing, doc.extent_m())
	if problem != "":
		return {"crossing": null, "refusal": StringName(problem)}
	doc.crossings.append(crossing)
	return placed


## A crossing of `kind` standing on two chosen anchors `a` and `b` (map XZ, dry ground)
## over the water between them, for a span CrossingPlacement.place cannot find by itself: an
## arch from rim to rim of a ravine, whose waterline anchors would stand on the floor beside
## the stream. The levels are CrossingPlacement.levels_for's over the highest water level
## along the span; refused as place() refuses (&"no_bank" when an anchor is wet or off the
## map, &"no_water" without water between them, &"fall" near a fall, &"long" over
## Crossing.MAX_SPAN_M) and appended to `doc.crossings` with the id CrossingEditor.add would
## give it. {"crossing": Crossing or null, "refusal": StringName}.
static func span_crossing(
	doc: MapDocument, a: Vector2, b: Vector2, kind: Crossing.Kind, style: String
) -> Dictionary:
	if not inside(doc, a, 0.0) or not inside(doc, b, 0.0):
		return {"crossing": null, "refusal": &"no_bank"}
	if WaterGeometry.is_wet_at(doc, a) or WaterGeometry.is_wet_at(doc, b):
		return {"crossing": null, "refusal": &"no_bank"}
	var span := a.distance_to(b)
	if span > Crossing.MAX_SPAN_M:
		return {"crossing": null, "refusal": CrossingPlacement.REFUSED_LONG}
	var water := -INF
	var steps := maxi(2, ceili(span / 0.25))
	for n in steps + 1:
		var p := a.lerp(b, float(n) / steps)
		if WaterGeometry.is_wet_at(doc, p):
			water = maxf(water, WaterGeometry.level_at(doc, p))
	if water == -INF:
		return {"crossing": null, "refusal": CrossingPlacement.REFUSED_NO_WATER}
	var width: float = Crossing.DEFAULT_WIDTH_M[kind]
	if CrossingPlacement.fall_near(doc, a, b, width):
		return {"crossing": null, "refusal": &"fall"}
	var crossing := Crossing.new()
	crossing.kind = kind
	crossing.start = a
	crossing.end = b
	crossing.style = style
	crossing.width_m = width
	crossing.levels = CrossingPlacement.levels_for(
		kind, WaterGeometry.ground_at(doc, a), WaterGeometry.ground_at(doc, b), water, span
	)
	var crossing_id := doc.next_crossing_id()
	if crossing_id < 0:
		return {"crossing": null, "refusal": &"full"}
	crossing.id = crossing_id
	var problem := MapCrossingIO.crossing_problem(crossing, doc.extent_m())
	if problem != "":
		return {"crossing": null, "refusal": StringName(problem)}
	doc.crossings.append(crossing)
	return {"crossing": crossing, "refusal": &""}


## The index of the point of `course` where it runs straightest among `candidates` (the
## turning angle over the two points either side), or -1 with no candidates.
static func straightest(course: PackedVector2Array, candidates: PackedInt32Array) -> int:
	var best := -1
	var least := INF
	for i in candidates:
		if i < 2 or i > course.size() - 3:
			continue
		var before := (course[i] - course[i - 2]).normalized()
		var after := (course[i + 2] - course[i]).normalized()
		var turn := absf(before.angle_to(after))
		if turn < least:
			least = turn
			best = i
	return best


## straightest() among the `candidates` of `course` that lie under water in `doc`
## (WaterGeometry.is_wet_at, the test CrossingPlacement walks a crossing's line with), so a
## crossing is never drawn where the derived water left the course dry (the crossing would refuse
## `no_water`). -1 when no candidate is wet.
static func straightest_wet(
	doc: MapDocument, course: PackedVector2Array, candidates: PackedInt32Array
) -> int:
	var courses := WaterGeometry.river_courses(doc)
	var wet := PackedInt32Array()
	for i in candidates:
		if WaterGeometry.is_wet_at(doc, course[i], -1, courses):
			wet.append(i)
	return straightest(course, wet)


## Paints `surface` into `doc`'s surface weights along polyline `points`: full weight within
## `width` / 2 of the line, falling to nothing over `soft` meters (the probe's path paint).
## Returns the samples painted; 0 when the document has no slot for the surface.
static func paint_line(
	doc: MapDocument, surface: String, points: PackedVector2Array, width: float, soft: float
) -> int:
	var slot := doc.ensure_surface(surface)
	if slot < 0 or points.size() < 2:
		return 0
	var half_width := width * 0.5
	var painted := 0
	var box := Rect2(points[0], Vector2.ZERO)
	for p in points:
		box = box.expand(p)
	box = box.grow(half_width + soft)
	if not doc.surface_slot_ok(slot):
		return 0
	var sx := doc.samples_x()
	var sz := doc.samples_z()
	var step := doc.sample_step()
	var origin := doc.extent_m() * 0.5
	if TerraCore.open_core_available():
		var native_painted := (
			TerraCore
			. open_paint_line(
				{
					"sx": sx,
					"sz": sz,
					"step": step,
					"half": origin,
					"box": box,
					"points": points,
					"half_width": half_width,
					"soft": soft,
					"slot": slot,
					"allow_threads": true,
				},
				doc.surface_weights
			)
		)
		if native_painted >= 0:
			return native_painted
	var count := doc.sample_count()
	var lo := doc.world_to_sample(box.position).floor()
	var hi := doc.world_to_sample(box.end).ceil()
	var z0 := maxi(int(lo.y) - 1, 0)
	var z1 := mini(int(hi.y) + 2, sz)
	var x0 := maxi(int(lo.x) - 1, 0)
	var x1 := mini(int(hi.x) + 2, sx)
	for z in range(z0, z1):
		for x in range(x0, x1):
			var p := Vector2(x, z) * step - origin
			if not box.has_point(p):
				continue
			var d := nearest_on(points, p).x - half_width
			if d >= soft:
				continue
			var t := clampf(1.0 - d / maxf(soft, 1e-3), 0.0, 1.0) if d > 0.0 else 1.0
			var value := roundi(255.0 * t * t * (3.0 - 2.0 * t))
			var i := z * sx + x
			if value > doc.surface_weight_in(i, slot, count):
				doc.set_surface_weight_in(i, slot, value, count)
				painted += 1
	return painted
