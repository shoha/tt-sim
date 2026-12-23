extends RefCounted
## The hill (built-in kind 1): [cx, cz, height, radius, profile], a round rise added to the composed
## height, height * (1 - d^2 / r^2)^profile inside the radius (a negative height is a hollow).
## Kernel: native/src/kinds/terra_kind_hill.cpp.

const Layout := preload("res://utils/terraform/kinds/kind_layout.gd")

const NAME := "hill"
const ID := 1
const STAGE := "compose"
const SHAPE := "stamp"
const HEADER := 5
const STRIDE := 0
const MIN_ITEMS := 0
const LABEL := "Hill"
const DEFAULTS := {"height": 3.0, "radius": 8.0, "profile": 2.0}
## Profile flags for Landform Stamps (backward-compatible: >= 0 keeps legacy power curve).
const PROFILE_KNOLL := 2.0
const PROFILE_MESA := -1.0
const PROFILE_CRATER := -2.0


## Packs a Knoll, Mesa or Crater stamp primitive at map XZ `center`. Pure.
static func stamp_data(
	center: Vector2, height: float, radius: float, profile: float = PROFILE_KNOLL
) -> PackedFloat32Array:
	return PackedFloat32Array([center.x, center.y, height, maxf(radius, 0.25), profile])


## Human label for a hill primitive's profile ("Mesa stamp", "Crater stamp", or "Hill"). Pure.
static func profile_label(data: PackedFloat32Array) -> String:
	if data.size() >= 5:
		var prof := data[4]
		if prof <= -1.5:
			return "Crater stamp"
		if prof < -0.5:
			return "Mesa stamp"
	return "Hill"


## True when `data` is a hill with a positive radius.
static func validate(data: PackedFloat32Array) -> bool:
	return Layout.fits(data, HEADER, STRIDE, MIN_ITEMS) and Layout.positive(data, [3])


## The world box a hill changes: its disc.
static func bounds(data: PackedFloat32Array) -> Rect2:
	var r := data[3]
	return Rect2(data[0] - r, data[1] - r, 2.0 * r, 2.0 * r)


static func describe() -> String:
	return "A round rise (or, below zero, a hollow) with a soft shoulder."
