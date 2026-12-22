extends RefCounted
## Two-point ramp / slope primitive (kind 21):
## [x0, z0, y0, x1, z1, y1, width, bank_width, curve_mode] in map-frame meters.
## curve_mode: 0 = linear grade, 1 = S-curve (smoothstep).
## Kernel: native/src/kinds/terra_kind_ramp.cpp.

const Layout := preload("res://utils/terraform/kinds/kind_layout.gd")

const NAME := "ramp"
const ID := 21
const STAGE := "compose"
const SHAPE := "stamp"
const HEADER := 9
const STRIDE := 0
const MIN_ITEMS := 0
const LABEL := "Ramp"
const DEFAULTS := {"width": 3.0, "bank_width": 2.0, "curve_mode": 0.0}

const CURVE_LINEAR := 0
const CURVE_SCURVE := 1


## True when `data` holds 9 finite floats with width > 0, bank_width >= 0, and curve_mode 0 or 1.
static func validate(data: PackedFloat32Array) -> bool:
	if not Layout.fits(data, HEADER, STRIDE, MIN_ITEMS):
		return false
	if not (data[6] > 0.0 and data[7] >= 0.0):
		return false
	return data[8] == 0.0 or data[8] == 1.0


## World box of the ramp segment grown by half-width + bank_width.
static func bounds(data: PackedFloat32Array) -> Rect2:
	if data.size() < HEADER:
		return Rect2()
	var reach := maxf(0.0, data[6]) * 0.5 + maxf(0.0, data[7])
	var lo := Vector2(minf(data[0], data[3]) - reach, minf(data[1], data[4]) - reach)
	var hi := Vector2(maxf(data[0], data[3]) + reach, maxf(data[1], data[4]) + reach)
	return Rect2(lo, hi - lo)


## Packs a ramp primitive's float array in map-frame meters.
static func pack(
	start: Vector3, end: Vector3, width: float, bank_width: float, curve_mode: int
) -> PackedFloat32Array:
	return PackedFloat32Array(
		[
			start.x,
			start.z,
			start.y,
			end.x,
			end.z,
			end.y,
			maxf(0.25, width),
			maxf(0.0, bank_width),
			1.0 if curve_mode == CURVE_SCURVE else 0.0,
		]
	)


static func describe() -> String:
	return "Grade a walkable linear or S-curve ramp between two elevations with soft embankments."
