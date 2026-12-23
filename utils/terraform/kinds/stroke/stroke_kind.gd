extends RefCounted
## The sculpt stroke (built-in kind 3): dabs [cx, cz, radius, strength, mode], mode 0 raise, 1
## lower, 2 smooth. Raise and lower add (1 - d^2 / r^2)^2 * strength (meters) to the composed
## height; smooth adds it (seconds of exposure) to the weight the smooth stage reads. A held stroke
## appends dabs, capsule_dabs() per frame. Kernel: native/src/kinds/terra_kind_stroke.cpp.

const Layout := preload("res://utils/terraform/kinds/kind_layout.gd")

const NAME := "stroke"
const ID := 3
const STAGE := "compose"
const SHAPE := "stamp"
const HEADER := 0
const STRIDE := 5
const MIN_ITEMS := 1
const LABEL := "Sculpt"
const DEFAULTS := {"radius": 2.5, "strength": 0.12, "mode": 0}
## The largest mode (smooth).
const MAX_MODE := 2
## Raise, lower and smooth, the modes.
const RAISE := 0
const LOWER := 1
const SMOOTH := 2


## The dabs of one held frame, HeightStroke.dab's capsule from `from` to `to` (world XZ) of
## `radius` with `seconds` of exposure, as point dabs at most radius / 4 apart
## (Layout.capsule_points): raise and lower carry HeightBrush.raise_speed(radius) x seconds meters,
## smooth the seconds (the smooth stage approaches the local mean by 1 - exp(-4 x exposure), as
## HeightBrush SMOOTH), each times its share. Optional `falloff`, `noise` (0..1) and `seed_tag`
## (0..47) pack into dab `mode`; defaults (Soft, 0.0, 0) produce exact legacy 0, 1, 2 values.
static func capsule_dabs(
	from: Vector2,
	to: Vector2,
	radius: float,
	seconds: float,
	mode: int,
	falloff: int = HeightBrush.FALLOFF_SOFT,
	noise: float = 0.0,
	seed_tag: int = 0
) -> PackedFloat32Array:
	var amount := seconds if mode == SMOOTH else HeightBrush.raise_speed(radius) * seconds
	var packed_mode := HeightBrush.pack_stroke_mode(mode, falloff, noise, seed_tag)
	var out := PackedFloat32Array()
	for p: Array in Layout.capsule_points(from, to, radius, radius * 0.25):
		var c: Vector2 = p[0]
		out.append_array(
			PackedFloat32Array([c.x, c.y, radius, amount * float(p[1]), float(packed_mode)])
		)
	return out


## True when `data` holds at least one dab, each with a positive radius and a valid packed mode
## (base_mode 0..2, falloff 0..3, noise_pct 0..100, seed_tag 0..47).
static func validate(data: PackedFloat32Array) -> bool:
	if not (
		Layout.fits(data, HEADER, STRIDE, MIN_ITEMS)
		and Layout.item_positive(data, HEADER, STRIDE, 2)
	):
		return false
	for i in Layout.items(data, HEADER, STRIDE):
		if not HeightBrush.is_valid_stroke_mode(data[HEADER + i * STRIDE + 4]):
			return false
	return true


## The world box a stroke changes: its dabs' discs.
static func bounds(data: PackedFloat32Array) -> Rect2:
	return Layout.dab_bounds(data, STRIDE)


static func describe() -> String:
	return "Raise, lower or smooth the ground under the brush."
