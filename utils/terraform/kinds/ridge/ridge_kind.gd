extends RefCounted
## The ridge (built-in kind 2): [height, width, profile, x0, z0, x1, z1, ...], a rise along a
## polyline (a valley below zero), added to the composed height as height * (1 - d^2 / w^2)^profile
## within the width of the nearest segment. Kernel: native/src/kinds/terra_kind_ridge.cpp.

const Layout := preload("res://utils/terraform/kinds/kind_layout.gd")

const NAME := "ridge"
const ID := 2
const STAGE := "compose"
const SHAPE := "stamp"
const HEADER := 3
const STRIDE := 2
const MIN_ITEMS := 2
const LABEL := "Ridge or valley"
const DEFAULTS := {"height": 2.0, "width": 6.0, "profile": 1.5}
## Profile flags for Landform Stamps (backward-compatible: >= 0 keeps legacy power curve).
const PROFILE_SMOOTH := 1.5
const PROFILE_CREST := -1.0
const PROFILE_RAVINE := -2.0


## Packs an oriented Ridge or Ravine stamp centered at `center`, rotated by `angle_rad` with
## spine half-length `half_len` and half-width `width`. Pure.
static func stamp_data(
	center: Vector2,
	angle_rad: float,
	half_len: float,
	width: float,
	height: float,
	profile: float = PROFILE_CREST
) -> PackedFloat32Array:
	var dir := Vector2(cos(angle_rad), sin(angle_rad)) * maxf(half_len, 0.5)
	var a := center - dir
	var b := center + dir
	return PackedFloat32Array([height, maxf(width, 0.25), profile, a.x, a.y, b.x, b.y])


## Human label for a ridge primitive's profile ("Ravine stamp", "Ridge stamp", "Valley", "Ridge").
static func profile_label(data: PackedFloat32Array) -> String:
	if data.size() >= 3:
		var prof := data[2]
		if prof <= -1.5:
			return "Ravine stamp"
		if prof < -0.5:
			return "Ridge stamp"
		if data[0] < 0.0:
			return "Valley"
	return "Ridge"


## True when `data` is a ridge of at least two points with a positive width.
static func validate(data: PackedFloat32Array) -> bool:
	return Layout.fits(data, HEADER, STRIDE, MIN_ITEMS) and Layout.positive(data, [1])


## The world box a ridge changes: its points grown by the width.
static func bounds(data: PackedFloat32Array) -> Rect2:
	return Layout.line_bounds(data, HEADER, data[1])


static func describe() -> String:
	return "A rise along a line, or below zero a valley: a range of hills or a river's vale."
