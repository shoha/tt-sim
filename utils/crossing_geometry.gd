class_name CrossingGeometry
extends RefCounted

## The geometry of a map document's crossings (MapDocument.crossings, Crossing), pure: mesh
## arrays, collision triangles and the deck heights the grid lies on, built from the crossings'
## fields and the document's ground alone, so every peer builds the same crossing. Safe on any
## thread (no Node, no resource the renderer owns): AuthoredLoadPrep runs build() on a worker
## during a load, AuthoredCrossings makes the nodes from its output. Summary:
## docs/systems/crossings.md.
##
## The meshes come from the shared procgen module: build_one() hands each crossing to
## ProcgenCrossing, which evaluates the kind's structure recipe (plank bridge, stepping stones,
## stone arch, ford; procgen/recipes/) and returns its surfaces, collision and top in the map
## frame. This class keeps the model every other system reads without building a mesh: the
## deck curve (deck_y), the frame (point, local_of), the grid's deck field, the scatter's
## clearance and the stepping stones' layout the bridge brush previews.
##
## Frame. Everything is in the map frame (the document's), under a node at the map origin with
## an identity transform, like AuthoredWater. Along a crossing, u runs from its start anchor
## (u = 0) to its end anchor (u = span), v across it (to the left of the start-to-end
## direction), y up.
##
## Kinds. A plank bridge and a stone arch have a deck (Crossing.is_deck()): their walking
## surface follows deck_y(), a quadratic through the three levels, and the grid lies on it.
## Stepping stones and a ford have none: the grid lies on the water over them, and their
## collision is their own triangles.

## How far a plank bridge's walking surface stands over the bank ground at an anchor: the
## sill (flush with the ground), a 0.14 m stringer and a 0.06 m plank stacked, as the plank
## recipe builds them. CrossingPlacement sets a plank crossing's end levels to the ground plus
## this.
const DECK_ABOVE_BANK_M := 0.14 + 0.06
## The grid's deck field reaches this far past the deck's edges and ends, over a sample, so the
## grid shader's triangles along a deck's edge have a deck height at every corner
## (GroundHeightField's deck texture).
const DECK_FIELD_PAD_M := 0.3
## Stepping stones: the first and last stand at least this far inside the anchors, and a
## stone's top stands at least this far over the ground under it.
const STONE_END_GAP_M := 0.55
const STONE_ABOVE_GROUND_M := 0.06
## The deck field and heights outside every deck.
const NONE := -INF
## Plants keep off a crossing (clearance()): its footprint grown by CLEAR_MARGIN_M across and
## CLEAR_ANCHOR_M past each anchor (the bank landings), fading back in over CLEAR_SOFT_M.
const CLEAR_MARGIN_M := 0.35
const CLEAR_ANCHOR_M := 0.9
const CLEAR_SOFT_M := 0.5
## Trees (and shrubs and rocks, less) keep this much further back, so a trunk never crowds a
## landing and a canopy does not hide the deck: a pine 1.5 m off a forest bridge's landing hid
## its end and the token on it in play, and bushes grew over a landing. Canopies still frame a
## crossing.
const CLEAR_TREE_M := 1.2
const CLEAR_SHRUB_M := 0.6


# --- the whole document --------------------------------------------------------------


## Everything AuthoredCrossings needs for `doc`: {"crossings": [one Dictionary per crossing:
## "id", "kind", "style", "wood" (mesh arrays, [] for none), "stone" (mesh arrays, [] for
## none; a stone arch's masonry and a ford's marker stones too), "paving" (mesh arrays, an
## arch's deck slab, [] for none), "gravel" (mesh arrays, a ford's bar and landings, [] for
## none), "collision" (PackedVector3Array triangles), "top" (highest walking surface, map
## Y)], "deck": the deck field (deck_field(), empty without a deck crossing)}. Pure.
static func build(doc: MapDocument) -> Dictionary:
	var out: Array = []
	for crossing in doc.crossings:
		out.append(build_one(doc, crossing))
	return {"crossings": out, "deck": deck_field(doc, doc.crossings)}


## One crossing's parts (see build()), built by its kind's procgen recipe
## (ProcgenCrossing.parts_of). A crossing without a span, or whose recipe is missing or fails,
## has no meshes, no collision and a top of NONE.
static func build_one(doc: MapDocument, crossing: Crossing) -> Dictionary:
	var parts := {
		"id": crossing.id,
		"kind": crossing.kind,
		"style": crossing.style,
		"wood": [],
		"stone": [],
		"paving": [],
		"gravel": [],
		"collision": PackedVector3Array(),
		"top": NONE,
	}
	if crossing.span_m() <= 0.0:
		return parts
	parts.merge(ProcgenCrossing.parts_of(doc, crossing), true)
	return parts


# --- the deck ------------------------------------------------------------------------


## The walking surface's height at fraction `t` (0 at the start anchor, 1 at the end) of a
## crossing whose levels are `levels` (start, middle, end): the quadratic through them (a
## Bezier whose control point puts the middle level at t = 0.5). Pure.
static func deck_y(levels: Vector3, t: float) -> float:
	var control := 2.0 * levels.y - 0.5 * (levels.x + levels.z)
	var s := 1.0 - t
	return s * s * levels.x + 2.0 * s * t * control + t * t * levels.z


## Map XYZ of the point `u` along and `v` across `crossing` at height `y`.
static func point(crossing: Crossing, u: float, v: float, y: float) -> Vector3:
	var d := crossing.direction()
	var left := Vector2(-d.y, d.x)
	var p := crossing.start + d * u + left * v
	return Vector3(p.x, y, p.y)


## (u along, v across) of map point `p` in `crossing`'s frame.
static func local_of(crossing: Crossing, p: Vector2) -> Vector2:
	var d := crossing.direction()
	var rel := p - crossing.start
	return Vector2(rel.dot(d), rel.dot(Vector2(-d.y, d.x)))


## The deck field of `crossings` over `doc`'s sample grid: per sample the highest deck
## walking surface (plank or arch, Crossing.is_deck()) over it (its nearest point along the
## span), within DECK_FIELD_PAD_M past the deck's edges and ends, NONE elsewhere; empty when
## no crossing has a deck. The grid's ground field raises to it
## (GroundHeightField.raise_to_decks). Pure.
static func deck_field(doc: MapDocument, crossings: Array[Crossing]) -> PackedFloat32Array:
	return deck_field_add(doc, PackedFloat32Array(), crossings)


## `field` (a deck field of `doc`, or empty for none) with the decks of `crossings` added:
## deck_field() of every deck in `field` and in `crossings`, the same values, since a sample
## keeps the highest deck over it. AuthoredCrossings adds a placed deck this way instead of
## re-rasterizing every deck on the map. Pure; `field` is not changed.
static func deck_field_add(
	doc: MapDocument, field: PackedFloat32Array, crossings: Array[Crossing]
) -> PackedFloat32Array:
	var out := field.duplicate()
	var columns := doc.samples_x()
	var rows := doc.samples_z()
	# local_of(crossing, doc.sample_to_world(Vector2(x, z))) inline, the grid read once.
	var step := doc.sample_step()
	var half_extent := doc.extent_m() * 0.5
	for crossing in crossings:
		var span := crossing.span_m()
		if not crossing.is_deck() or span <= 0.0:
			continue
		if out.is_empty():
			out.resize(columns * rows)
			out.fill(NONE)
		var half := crossing.width_m * 0.5 + DECK_FIELD_PAD_M
		var box := Rect2(crossing.start, Vector2.ZERO).expand(crossing.end).grow(half)
		var first := Vector2i(doc.world_to_sample(box.position).floor())
		var last := Vector2i(doc.world_to_sample(box.end).ceil())
		var d := crossing.direction()
		var left := Vector2(-d.y, d.x)
		var start := crossing.start
		for z in range(maxi(first.y, 0), mini(last.y + 1, rows)):
			for x in range(maxi(first.x, 0), mini(last.x + 1, columns)):
				var rel := Vector2(x, z) * step - half_extent - start
				var uv := Vector2(rel.dot(d), rel.dot(left))
				if absf(uv.y) > half or uv.x < -DECK_FIELD_PAD_M or uv.x > span + DECK_FIELD_PAD_M:
					continue
				var y := deck_y(crossing.levels, clampf(uv.x / span, 0.0, 1.0))
				var at := z * columns + x
				out[at] = maxf(out[at], y)
	return out


## What plants may keep at map point `p` beside `crossings` (ScatterGround): 0 on a
## crossing's footprint (its deck, posts or stones, and CLEAR_ANCHOR_M of bank past each
## anchor), 1 from CLEAR_SOFT_M beyond it, smooth between. Pure; cheap per point (a few
## multiplies per crossing).
## `extra` widens the whole footprint (trees CLEAR_TREE_M, shrubs CLEAR_SHRUB_M).
static func clearance(crossings: Array[Crossing], p: Vector2, extra: float = 0.0) -> float:
	var keep := 1.0
	var anchor := CLEAR_ANCHOR_M + extra
	for crossing in crossings:
		var span := crossing.span_m()
		if span <= 0.0:
			continue
		var uv := local_of(crossing, p)
		var half := crossing.width_m * 0.5 + CLEAR_MARGIN_M + extra
		var du := maxf(maxf(-anchor - uv.x, uv.x - span - anchor), 0.0)
		var dv := maxf(absf(uv.y) - half, 0.0)
		keep = minf(keep, smoothstep(0.0, CLEAR_SOFT_M, Vector2(du, dv).length()))
	return keep


## The map rectangle clearance() reads for `crossing` (its footprint and fade).
static func clear_bounds(crossing: Crossing) -> Rect2:
	var reach := (
		crossing.width_m * 0.5 + CLEAR_MARGIN_M + CLEAR_SOFT_M + CLEAR_ANCHOR_M + CLEAR_TREE_M
	)
	return Rect2(crossing.start, Vector2.ZERO).expand(crossing.end).grow(reach)


# --- stepping stones ----------------------------------------------------------------


## Where `crossing`'s stones stand, as the bridge brush previews them: one Dictionary per stone
## {"at": Vector2 map XZ, "radius", "aspect" (length over breadth of its outline), "yaw"
## (radians), "top" (map Y of its top), "bed" (map Y of the ground under it), "seed" (int, its
## outline)}. One stride (the document's grid cell) apart along the span, centered on it, at
## least STONE_END_GAP_M inside each anchor, each nudged a little across and along the line;
## the stepping stones recipe places its stones by the same rule. Pure and deterministic.
static func stone_layout(doc: MapDocument, crossing: Crossing) -> Array[Dictionary]:
	var stones: Array[Dictionary] = []
	var span := crossing.span_m()
	if span <= 0.0:
		return stones
	var stride := doc.cell_size_m
	var room := maxf(span - 2.0 * STONE_END_GAP_M, 0.0)
	var count := floori(room / stride) + 1
	# Every peer draws the same stream: the map seed, the crossing's id and kind.
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([doc.map_seed, crossing.id, crossing.kind])
	var d := crossing.direction()
	for k in count:
		var u := span * 0.5 + (k - (count - 1) * 0.5) * stride + rng.randf_range(-0.08, 0.08)
		var zig := (0.09 if k % 2 == 0 else -0.09) + rng.randf_range(-0.06, 0.06)
		var at := crossing.start + d * u + Vector2(-d.y, d.x) * zig
		var bed := WaterGeometry.ground_at(doc, at)
		var top := maxf(crossing.levels.y, bed + STONE_ABOVE_GROUND_M)
		top += rng.randf_range(-0.02, 0.02)
		(
			stones
			. append(
				{
					"at": at,
					"radius": crossing.width_m * 0.5 * rng.randf_range(0.84, 1.14),
					"aspect": rng.randf_range(1.0, 1.35),
					"yaw": atan2(d.y, d.x) + rng.randf_range(-0.6, 0.6),
					"top": top,
					"bed": bed,
					"seed": rng.randi(),
				}
			)
		)
	return stones
