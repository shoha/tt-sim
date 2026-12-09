class_name WaterFieldHang
extends RefCounted

## Card river-curtain: water that HANGS over lower ground is a face too. WaterField's curtain
## share (steep) reads the surface's slope among wet samples only, so a sheet standing over a face
## before its fall forms (its walls are the mesh's edge drawn down past the buried ring to the
## ground below) had a flat share and drew as clear glass. Where a wet sample meets a sample that
## is not wet, the drop from the wet surface to the other's ground over one step is read as a
## slope on the same STEEP ramp, on both samples. A bank's ring lies at or above the water, so it
## never counts. The native derive (water_field.cpp, "hang") mirrors this.

## Switch: on, or the old curtain share and face look (TT_CURTAIN_OLD=1), for the A/B only.
static var enabled := OS.get_environment("TT_CURTAIN_OLD") != "1"


## The curtain share sample `i` (grid `x`, `z`) of `f` takes from its hang alone (0 when off or
## dry): WaterField._derive starts every sample's share from it.
static func share(f: WaterField, i: int, x: int, z: int) -> float:
	if not enabled or f.w[i] == WaterGeometry.DRY:
		return 0.0
	return smoothstep(WaterField.STEEP.x, WaterField.STEEP.y, at(f, i, x, z))


## The steepest hang at sample `i` (grid `x`, `z`) of `f`: over its four neighbours, where one of
## the pair is wet and the other is not, the wet surface's height over the other's ground per step.
## 0 where no neighbour pairs that way or the water stands under that ground.
static func at(f: WaterField, i: int, x: int, z: int) -> float:
	var best := 0.0
	var wet := f.depth[i] > 0.0
	for k in 4:
		var dx: int = [1, -1, 0, 0][k]
		var dz: int = [0, 0, 1, -1][k]
		var xx := x + dx
		var zz := z + dz
		if xx < 0 or zz < 0 or xx >= f.size.x or zz >= f.size.y:
			continue
		var n := zz * f.size.x + xx
		if f.w[n] == WaterGeometry.DRY or (f.depth[n] > 0.0) == wet:
			continue
		var top := f.w[i] if wet else f.w[n]
		var under := f.ground[n] if wet else f.ground[i]
		best = maxf(best, (top - under) / (f.step.x if dx != 0 else f.step.y))
	return best
