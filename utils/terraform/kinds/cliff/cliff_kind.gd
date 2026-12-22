extends RefCounted
## Cliff / escarpment spline primitive (kind 22):
## [high_y, drop_height, width, drop_side, crispness, scree, x0, z0, x1, z1, ...]
## in map-frame meters. drop_side is +1 (left of travel) or -1 (right of travel).
## Kernel: native/src/kinds/terra_kind_cliff.cpp.

const Layout := preload("res://utils/terraform/kinds/kind_layout.gd")

const NAME := "cliff"
const ID := 22
const STAGE := "compose"
const SHAPE := "stamp"
const HEADER := 6
const STRIDE := 2
const MIN_ITEMS := 2
const LABEL := "Cliff"
const DEFAULTS := {
	"drop_height": 3.0,
	"width": 5.0,
	"drop_side": 1.0,
	"crispness": 0.75,
	"scree": 0.5,
}


## True when `data` holds the 6-float header and at least 2 finite (x, z) points with valid ranges.
static func validate(data: PackedFloat32Array) -> bool:
	if not Layout.fits(data, HEADER, STRIDE, MIN_ITEMS):
		return false
	if not (data[1] > 0.0 and data[2] > 0.0):
		return false
	if data[3] != -1.0 and data[3] != 1.0:
		return false
	if data[4] < 0.0 or data[4] > 1.0:
		return false
	return data[5] >= 0.0 and data[5] <= 1.0


## World box of the cliff polyline grown by `width`.
static func bounds(data: PackedFloat32Array) -> Rect2:
	if data.size() < HEADER + MIN_ITEMS * STRIDE:
		return Rect2()
	return Layout.line_bounds(data, HEADER, maxf(0.0, data[2]))


## Packs a cliff primitive's float array in map-frame meters.
static func pack(
	line: PackedVector2Array,
	high_y: float,
	drop_height: float,
	width: float,
	drop_side: float,
	crispness: float,
	scree: float
) -> PackedFloat32Array:
	var out := PackedFloat32Array(
		[
			high_y,
			maxf(0.25, drop_height),
			maxf(0.5, width),
			1.0 if drop_side >= 0.0 else -1.0,
			clampf(crispness, 0.0, 1.0),
			clampf(scree, 0.0, 1.0),
		]
	)
	for pt in line:
		out.append(pt.x)
		out.append(pt.y)
	return out


static func describe() -> String:
	return "Carve a directional cliff or escarpment along a spline with rock face and scree foot."
