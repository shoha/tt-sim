extends RefCounted
## Thermal & hydraulic erosion brush (kind 23): dabs [cx, cz, radius, strength, talus, hydraulic].
## Relaxes slopes steeper than `talus_deg` (~36 deg default scree fans) and carves shallow
## deterministic hydraulic rills when `hydraulic > 0`, bit-exact across TILE=128 seams.
## Kernel: native/src/kinds/terra_kind_erode.cpp.

const Layout := preload("res://utils/terraform/kinds/kind_layout.gd")

const NAME := "erode"
const ID := 23
const STAGE := "compose"
const SHAPE := "stamp"
const HEADER := 0
const STRIDE := 6
const MIN_ITEMS := 1
const LABEL := "Erosion"
const DEFAULT_TALUS_DEG := 36.0
const DEFAULT_HYDRAULIC := 0.5
const MIN_TALUS_DEG := 15.0
const MAX_TALUS_DEG := 65.0
const MAX_STRENGTH := 4.0
const DEFAULTS := {
	"radius": 3.5,
	"strength": 1.0,
	"talus_deg": DEFAULT_TALUS_DEG,
	"hydraulic": DEFAULT_HYDRAULIC,
}


## Dabs of one held frame from `from` to `to` (map XZ) with brush `radius`, `seconds` exposure,
## `talus_deg` (15..65) and `hydraulic` rill share (0..1). Pure.
static func capsule_dabs(
	from: Vector2,
	to: Vector2,
	radius: float,
	seconds: float,
	talus_deg: float = DEFAULT_TALUS_DEG,
	hydraulic: float = DEFAULT_HYDRAULIC
) -> PackedFloat32Array:
	var tdeg := clampf(talus_deg, MIN_TALUS_DEG, MAX_TALUS_DEG)
	var hy := clampf(hydraulic, 0.0, 1.0)
	var amount := clampf(seconds * 2.5, 0.01, MAX_STRENGTH)
	var out := PackedFloat32Array()
	for p: Array in Layout.capsule_points(from, to, radius, radius * 0.35):
		var c: Vector2 = p[0]
		var str_val := clampf(amount * float(p[1]), 0.005, MAX_STRENGTH)
		out.append_array(PackedFloat32Array([c.x, c.y, radius, str_val, tdeg, hy]))
	return out


## True when `data` holds at least one erosion dab with positive radius/strength, talus_deg in
## (0, 80] and hydraulic in [0, 1].
static func validate(data: PackedFloat32Array) -> bool:
	if not (
		Layout.fits(data, HEADER, STRIDE, MIN_ITEMS)
		and Layout.item_positive(data, HEADER, STRIDE, 2)
		and Layout.item_positive(data, HEADER, STRIDE, 3)
	):
		return false
	for i in Layout.items(data, HEADER, STRIDE):
		var k := HEADER + i * STRIDE
		if data[k + 3] > MAX_STRENGTH:
			return false
		if data[k + 4] <= 0.0 or data[k + 4] > 80.0:
			return false
		if data[k + 5] < 0.0 or data[k + 5] > 1.0:
			return false
	return true


## The world box an erosion stroke changes: its dabs' discs.
static func bounds(data: PackedFloat32Array) -> Rect2:
	return Layout.dab_bounds(data, STRIDE)


static func describe() -> String:
	return "Relaxes steep faces into natural talus scree and carves shallow hydraulic rills."
