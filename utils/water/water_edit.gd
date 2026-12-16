class_name WaterEdit
extends RefCounted

## Helpers over a MapDocument's water model (water_bodies), pure: whole-model snapshots for
## history (model_of, model_bytes), the line resampling the terrain core's river add and the
## landforms use (resample, RESAMPLE_M), the rivers' bounds, and the by-path script constants
## (*_PATH) of the water scripts the start-up graph leaves out (WaterWarm compiles them ahead of
## their first use). The terrain core plans and carves every river and pond a player draws
## (TerraWaterBridge); summary: docs/systems/water.md.

## Spacing of a river's control points (meters): a drawn line arrives with a point per frame, and
## the reaches, the erase and the flow bake cost per point.
const RESAMPLE_M := 2.0
## The end decisions and the hints of a river add load by path on first use: named as classes here
## they would join the start-up script graph (test_boot_graph).
const PORTS_PATH := "res://utils/water/water_ports.gd"
const HINTS_PATH := "res://utils/water/water_hints.gd"
const COMPRESSION := FileAccess.COMPRESSION_ZSTD


## A copy of `doc`'s water model for history: {"bodies": Array[WaterBody] (deep copies),
## "pond_mask": the mask ZSTD-compressed (a mask is mostly zeros), "pond_size": its length}.
static func model_of(doc: MapDocument) -> Dictionary:
	var bodies: Array[WaterBody] = []
	for body in doc.water_bodies:
		bodies.append(body.copy())
	var mask := doc.pond_mask
	var packed := mask.compress(COMPRESSION) if not mask.is_empty() else PackedByteArray()
	return {"bodies": bodies, "pond_mask": packed, "pond_size": mask.size()}


## Bytes a model_of() copy holds (for the history budget): the compressed mask and the
## rivers' points and widths.
static func model_bytes(model: Dictionary) -> int:
	var total: int = (model.get("pond_mask", PackedByteArray()) as PackedByteArray).size()
	for body: WaterBody in model.get("bodies", []):
		total += 64 + body.points.size() * 12 + (body.beyond.size() + body.beyond_up.size()) * 8
	return total


## `points` (with one half-width per point in `widths`) resampled every `spacing` meters of
## arc length, keeping both ends. [PackedVector2Array, PackedFloat32Array].
static func resample(
	points: PackedVector2Array, widths: PackedFloat32Array, spacing: float = RESAMPLE_M
) -> Array:
	var out_points := PackedVector2Array()
	var out_widths := PackedFloat32Array()
	if points.is_empty():
		return [out_points, out_widths]
	var sizes := widths
	if sizes.size() != points.size():
		sizes = PackedFloat32Array()
		sizes.resize(points.size())
		sizes.fill(widths[0] if not widths.is_empty() else WaterBody.MIN_HALF_WIDTH_M)
	var total := 0.0
	for i in points.size() - 1:
		total += points[i].distance_to(points[i + 1])
	if total <= 1e-6:
		return [PackedVector2Array([points[0]]), PackedFloat32Array([sizes[0]])]
	var count := maxi(1, roundi(total / spacing))
	var interval := total / count
	var segment := 0
	var walked := 0.0
	for n in count + 1:
		var target := minf(n * interval, total)
		while segment < points.size() - 2:
			var step_length := points[segment].distance_to(points[segment + 1])
			if walked + step_length >= target:
				break
			walked += step_length
			segment += 1
		var length := points[segment].distance_to(points[segment + 1])
		var t := clampf((target - walked) / length, 0.0, 1.0) if length > 1e-9 else 0.0
		out_points.append(points[segment].lerp(points[segment + 1], t))
		out_widths.append(lerpf(sizes[segment], sizes[segment + 1], t))
	return [out_points, out_widths]


## The map XZ bounds of every river of `bodies` grown by its widest half-width plus the
## bank (the area its water and dressing can reach), merged; empty with no river.
static func rivers_bounds(bodies: Array[WaterBody], pad: float) -> Rect2:
	var out := Rect2()
	var any := false
	for body in bodies:
		if not body.is_river() or body.points.is_empty():
			continue
		var widest := 0.0
		for w in body.half_widths:
			widest = maxf(widest, w)
		var box := WaterGeometry.bounds(body.points, widest + pad)
		out = box if not any else out.merge(box)
		any = true
	return out
