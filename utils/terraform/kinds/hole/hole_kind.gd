extends RefCounted
## Terrain hole polygon cutout (kind 20):
## [erase_flag, x0, z0, x1, z1, x2, z2, ...] in map-frame meters.
## erase_flag < 0.5 cuts a hole (HM = 1); erase_flag >= 0.5 restores solid ground (HM = 0)
## in document order. Kernel: native/src/kinds/terra_kind_hole.cpp.

const Layout := preload("res://utils/terraform/kinds/kind_layout.gd")

const NAME := "hole"
const ID := 20
const STAGE := "holes"
const SHAPE := "stamp"
const HEADER := 1
const STRIDE := 2
const MIN_ITEMS := 3
const LABEL := "Hole"
const DEFAULTS := {"erase": 0.0}
const MARGIN_M := 0.25


## True when `data` holds an erase flag (0 or 1) and at least 3 finite (x, z) vertices.
static func validate(data: PackedFloat32Array) -> bool:
	if not Layout.fits(data, HEADER, STRIDE, MIN_ITEMS):
		return false
	return data[0] >= 0.0 and data[0] <= 1.0


## World box of the hole polygon vertices grown by MARGIN_M.
static func bounds(data: PackedFloat32Array) -> Rect2:
	if data.size() < HEADER + MIN_ITEMS * STRIDE:
		return Rect2()
	var x0 := INF
	var z0 := INF
	var x1 := -INF
	var z1 := -INF
	for i in Layout.items(data, HEADER, STRIDE):
		var px := data[HEADER + i * STRIDE]
		var pz := data[HEADER + i * STRIDE + 1]
		x0 = minf(x0, px)
		z0 = minf(z0, pz)
		x1 = maxf(x1, px)
		z1 = maxf(z1, pz)
	return Rect2(
		x0 - MARGIN_M, z0 - MARGIN_M, (x1 - x0) + 2.0 * MARGIN_M, (z1 - z0) + 2.0 * MARGIN_M
	)


static func describe() -> String:
	return "Cut a closed polygon hole in the terrain heightfield for caves and overhangs."
