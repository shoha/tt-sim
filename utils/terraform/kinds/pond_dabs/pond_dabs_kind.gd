extends RefCounted
## The dabbed pond (built-in kind 19, card water-data-model): [depth, ax, az, bx, bz, r, ...], the
## brush's capsules in the order they were laid, grown by append while a stroke is held. A dab with
## a negative radius is dry (an erase): a point holds water when the last dab over it is wet. The
## derive keeps the pond's signed distance per sample between derives, so an append recarves only
## around its dab; an undo is the replace with the dabs from before (a truncate), which rebuilds the
## distance whole. Kind 5 is the generators' outline. Water is one graph solve, so its code is
## native/src/terra_water.cpp, not a kind file.

const Layout := preload("res://utils/terraform/kinds/kind_layout.gd")

const NAME := "pond_dabs"
const ID := 19
const STAGE := "water_solve"
const SHAPE := "water"
const HEADER := 1
const STRIDE := 5
const MIN_ITEMS := 1
const LABEL := "Pond (dabbed)"
const DEFAULTS := {"depth": 0.6}


## True when `data` holds a depth and at least one whole capsule.
static func validate(data: PackedFloat32Array) -> bool:
	return Layout.fits(data, HEADER, STRIDE, MIN_ITEMS)


## The world box a dabbed pond changes: every capsule (wet or dry) grown by the basin's reach.
static func bounds(data: PackedFloat32Array) -> Rect2:
	var lo := Vector2(1e30, 1e30)
	var hi := Vector2(-1e30, -1e30)
	var k := HEADER
	while k + STRIDE <= data.size():
		var r := absf(data[k + 4]) + Layout.POND_REACH_M
		var a := Vector2(data[k], data[k + 1])
		var b := Vector2(data[k + 2], data[k + 3])
		lo = Vector2(minf(lo.x, minf(a.x, b.x) - r), minf(lo.y, minf(a.y, b.y) - r))
		hi = Vector2(maxf(hi.x, maxf(a.x, b.x) + r), maxf(hi.y, maxf(a.y, b.y) + r))
		k += STRIDE
	return Rect2(lo, hi - lo)


static func describe() -> String:
	return "Still water wherever the brush laid it, up to its lowest rim; a dry dab erases."
