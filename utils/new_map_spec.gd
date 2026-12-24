class_name NewMapSpec
extends RefCounted

## Pure size, edge-feather and dressing bounds shared between the title screen, map import,
## ground accents and NewMap. Kept apart from NewMap so the starting landform generators and
## proving ground compile only when a map is actually created.

## Map size choices for random Any-size draws; one grid cell is 5 ft (20, 30, 40 cells).
const SIZES_FT: Array[int] = [100, 150, 200]
## Large map preset for 512 m (336 cells = 1,680 ft, within MAX_SIZE_CELLS = 384).
const SIZE_512M_FT := 1680
## Ready-to-pick map size presets shown in NewMapDialog and NewMapCard.
const PRESET_SIZES_FT: Array[int] = [100, 150, 200, 300, 400, SIZE_512M_FT]
const DEFAULT_SIZE_FT := 100
const FEET_PER_CELL := 5.0
const RECOMMENDED_MAX_FT := SIZE_512M_FT
const MAX_FT := MapDocument.MAX_SIZE_CELLS * 5
const MIN_FT := MapDocument.MIN_SIZE_CELLS * 5
## Name of a map created in authoring until the author names it.
const DEFAULT_NAME := "Untitled map"
## The cover's edge-feather bounds (meters / share of the shorter half extent).
const EDGE_FEATHER_SHARE := 0.25
const EDGE_FEATHER_MIN_M := 3.0
const EDGE_FEATHER_MAX_M := 12.0


static func cells_for_feet(feet: int) -> int:
	return roundi(float(feet) / FEET_PER_CELL)


## The size in cells of a map `width_ft` by `depth_ft` (whole squares, rounded); a depth of 0
## or less means a square map.
static func size_cells(width_ft: int, depth_ft: int = 0) -> Vector2i:
	var depth := depth_ft if depth_ft > 0 else width_ft
	return Vector2i(cells_for_feet(width_ft), cells_for_feet(depth))


## Why a map `width_ft` by `depth_ft` (0: square) cannot be made, in one sentence, or "" when
## it can: each side, in whole 5 ft squares, must be MIN_FT to MAX_FT.
static func size_error(width_ft: int, depth_ft: int = 0) -> String:
	if MapDocument.size_in_range(size_cells(width_ft, depth_ft)):
		return ""
	return "A map side must be %d to %d ft." % [MIN_FT, MAX_FT]


## The depth (meters) of the cover's edge feather on a map of half extent `half`.
static func edge_feather_m(half: Vector2) -> float:
	return clampf(minf(half.x, half.y) * EDGE_FEATHER_SHARE, EDGE_FEATHER_MIN_M, EDGE_FEATHER_MAX_M)


## The size in cells of the dressing document over geometry spanning `local_bounds`: centered
## on the origin, reaching the farthest geometry on each axis, in whole even cells, within
## MapDocument's size limits. Pure.
static func dressing_cells(
	local_bounds: AABB, cell_size_m: float = LevelData.DEFAULT_GRID_CELL_SIZE
) -> Vector2i:
	var reach := Vector2(
		maxf(absf(local_bounds.position.x), absf(local_bounds.end.x)),
		maxf(absf(local_bounds.position.z), absf(local_bounds.end.z))
	)
	return Vector2i(_even_cells(reach.x, cell_size_m), _even_cells(reach.y, cell_size_m))


static func _even_cells(half_extent_m: float, cell_size_m: float) -> int:
	var cells := ceili(2.0 * half_extent_m / cell_size_m)
	cells += cells % 2
	return clampi(cells, 2, MapDocument.MAX_SIZE_CELLS)


## A fresh map seed. Kept within 31 bits: the ground shader's breakup seed and FastNoiseLite
## both take a 32-bit int, and MapDocumentIO writes the seed as a JSON number.
static func random_seed() -> int:
	return randi() & 0x7fffffff


## Display label for a map size preset ("512 m" for SIZE_512M_FT, else "%d ft"). Pure.
static func size_label(feet: int) -> String:
	return "512 m" if feet == SIZE_512M_FT else "%d ft" % feet


## Parses a typed seed: -1 for none (empty), -2 for anything other than a 31-bit non-negative int.
## Validates digits and length before calling to_int() so huge numbers never trigger C++ overflow
## errors and signed forms like "-0" or "+5" are rejected cleanly.
static func parse_seed(text: String) -> int:
	var trimmed := text.strip_edges()
	if trimmed == "":
		return -1
	if trimmed.length() > 10:
		return -2
	for i in trimmed.length():
		var code := trimmed.unicode_at(i)
		if code < 48 or code > 57:
			return -2
	var value := trimmed.to_int()
	return value if value >= 0 and value <= 0x7fffffff else -2
