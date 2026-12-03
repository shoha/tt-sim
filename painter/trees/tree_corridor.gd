class_name PainterTreeCorridor
extends RefCounted

## Card canopy-water round 2 (a probe, off by default): the riparian corridor. A river or pond drawn
## through a forest vanished under the canopy once the pen lifted, because the bank trees between
## the water and the camera hide it (round 1: leaning the overhanging crowns does not reach them).
## A real stream's banks read differently: the tall trees thin out within about a tree height of
## the water, the few that stay are smaller, the shrubs stay, and light reaches the water. So, while
## `enabled`, the painted trees' listing (PainterTreeRows.want_rows) takes most tall trees within
## the corridor of every body of water off the map and lowers the few it keeps; bushes stay. The
## corridor is measured on the ground, so it is the same from every camera angle.
##
## The corridor's half width is REACH_M (about one tree height) from the bed's edge, varied along
## the water by a value noise (WIDTH_VARY over NOISE_M), so its edge wanders. Within it a tree's
## hash keeps it with a share rising from BANK_KEEP at the bank to 1 at the corridor's edge (a few
## trees stand by the water and the edge is soft), and a kept tree is lowered to as little as
## LOW_SCALE of its size near the bank. A lowered row is listed under a key LOW_NUDGE_M
## aside, so the full-size tree leaves and the lower one grows in (a drawn tree is never
## resized in place).
##
## Persistence: the corridor is derived, not stored. It is a pure function of the map's
## saved water (MapDocument.water_dressing, its bed channel), the row's position and its
## key's hash, so every listing (a map's build, a reload, a landing) draws the same
## corridor, the way the scatter's own water rule drops the rows that stand in the water.
## Nothing new is saved.
##
## A landing re-lists the cells around the landed ones (PainterTrees.sync_cells,
## RELIST_RINGS), and the trees it drops leave through PainterTreeSettle's slow leave, the
## bank first, the whole corridor within SPAN_S (PainterTreeSettle._assign).

const REACH_M := 7.0
const WIDTH_VARY := 0.4
const NOISE_M := 12.0
const BANK_KEEP := 0.12
const LOW_SCALE := 0.55
const SPAN_S := 2.5
## A sample whose bed weight reaches this is water.
const BED_WATER := 0.5
## The search: rings RING_M apart, DIRS directions on each (every other ring turned half a step).
const RING_M := 1.5
const DIRS := 12
const LOW_NUDGE_M := 0.02
## How many rings of scatter cells round a landing's cells it re-lists.
const RELIST_RINGS := 2

static var enabled := false
## key -> distance to the water (metres) of the rows the corridor dropped: the settle's order.
static var dropped: Dictionary = {}
## Rows dropped and lowered since reset_counts (the probe's count).
static var dropped_n := 0
static var lowered_n := 0


## Clears the probe's counts.
static func reset_counts() -> void:
	dropped_n = 0
	lowered_n = 0


## What the corridor does to the tree row at `p` (map frame) of key `key` in `doc`: 1.0 leaves it,
## 0.0 drops it (recorded in `dropped`), a share between lowers it to that share of its scale.
static func judge(doc: MapDocument, p: Vector3, key: Vector3i) -> float:
	var w := half_width(p)
	var d := water_distance(doc, p, w)
	if d >= w:
		return 1.0
	var t := d / w
	var keep := lerpf(BANK_KEEP, 1.0, smoothstep(0.45, 1.0, t))
	if hash_of(key) >= keep:
		dropped[key] = d
		dropped_n += 1
		return 0.0
	var low := lerpf(LOW_SCALE, 1.0, smoothstep(0.35, 1.0, t))
	if low < 0.98:
		lowered_n += 1
		return low
	return 1.0


## The corridor's half width at `p`: REACH_M varied by the value noise. Pure.
static func half_width(p: Vector3) -> float:
	var n := value_noise(p.x / NOISE_M, p.z / NOISE_M)
	return REACH_M * (1.0 + WIDTH_VARY * (2.0 * n - 1.0))


## The distance (metres, in RING_M steps) from `p` to the nearest water sample of `doc` (bed weight
## at least BED_WATER), searched out to `reach`; INF when none lies within. Pure in the document.
static func water_distance(doc: MapDocument, p: Vector3, reach: float) -> float:
	var field := doc.water_dressing
	if doc.sample_count() <= 0 or field.size() != doc.sample_count() * WaterDressing.CHANNELS:
		return INF
	var s0 := doc.world_to_sample(Vector2(p.x, p.z))
	var step: Vector2 = doc.sample_step()
	if _bed(doc, field, s0) >= BED_WATER:
		return 0.0
	var ring := 1
	while ring * RING_M <= reach + 0.001:
		var r := ring * RING_M
		var turn := 0.5 * float(ring % 2)
		for i in DIRS:
			var a := TAU * (float(i) + turn) / DIRS
			if _bed(doc, field, s0 + Vector2(cos(a), sin(a)) * r / step) >= BED_WATER:
				return r
		ring += 1
	return INF


## A row's hash in 0..1 from its key (independent of its seed's other uses). Pure.
static func hash_of(key: Vector3i) -> float:
	var h: int = absi((key.x * 2654435761) ^ (key.z * 40503) ^ (key.y * 977)) % 100003
	return float(h) / 100003.0


## A smooth value noise in 0..1 (hashed integer lattice, smoothstep blend). Pure.
static func value_noise(x: float, z: float) -> float:
	var xi := floorf(x)
	var zi := floorf(z)
	var ux := smoothstep(0.0, 1.0, x - xi)
	var uz := smoothstep(0.0, 1.0, z - zi)
	var a := lerpf(_lattice(xi, zi), _lattice(xi + 1.0, zi), ux)
	var b := lerpf(_lattice(xi, zi + 1.0), _lattice(xi + 1.0, zi + 1.0), ux)
	return lerpf(a, b, uz)


## The scatter cells `cells` with RELIST_RINGS rings of their neighbours, each once.
static func grown_cells(cells: Array[Vector2i]) -> Array[Vector2i]:
	var seen := {}
	for c: Vector2i in cells:
		for dx in range(-RELIST_RINGS, RELIST_RINGS + 1):
			for dz in range(-RELIST_RINGS, RELIST_RINGS + 1):
				seen[c + Vector2i(dx, dz)] = true
	var out: Array[Vector2i] = []
	out.assign(seen.keys())
	return out


static func _lattice(x: float, z: float) -> float:
	return fposmod(sin(x * 127.1 + z * 311.7) * 43758.5453, 1.0)


static func _bed(doc: MapDocument, field: PackedByteArray, s: Vector2) -> float:
	var x := clampi(roundi(s.x), 0, doc.samples_x() - 1)
	var z := clampi(roundi(s.y), 0, doc.samples_z() - 1)
	return field[doc.sample_index(x, z) * WaterDressing.CHANNELS] / 255.0
