extends RefCounted
## The drawn river (built-in kind 18, card water-data-model): [width, depth, flow, x0, z0, ...], the
## pointer's line as the Water tool recorded it, with the flow sign the tool decided once (+1: the
## drawn order runs downstream, -1: against it, 0: from the ground at its ends). The derive
## conditions the line natively (a windowed smoother whose prefix is pinned, curls cut out, chords
## held within half a half-width), builds its reaches from the end the author pressed on, and lets
## the ground overrule the stored sign only when its ends contradict it by more than half a metre;
## so a held stroke and its release send the same primitive, and a growing tip never moves the
## water behind it. Kind 4 is the generators' finished course. Water is one graph solve, so its
## code is native/src/terra_water.cpp, not a kind file.

const Layout := preload("res://utils/terraform/kinds/kind_layout.gd")

const NAME := "river_drawn"
const ID := 18
const STAGE := "water_solve"
const SHAPE := "water"
const HEADER := 3
const STRIDE := 2
const MIN_ITEMS := 2
const LABEL := "River (drawn)"
const DEFAULTS := {"width": 2.5, "depth": 0.5, "flow": 0.0}


## True when `data` is a drawn river of at least two points with a positive width.
static func validate(data: PackedFloat32Array) -> bool:
	return Layout.fits(data, HEADER, STRIDE, MIN_ITEMS) and Layout.positive(data, [0])


## The world box a drawn river changes: its points grown by three quarters of the width (the
## conditioned line stays within half a half-width of the drawn one) and the carve's reach.
static func bounds(data: PackedFloat32Array) -> Rect2:
	return Layout.line_bounds(data, HEADER, data[0] * 0.75 + Layout.CARVE_REACH_M)


static func describe() -> String:
	return "Water along the line as drawn, smoothed as it lands, cutting its own bed and falls."
