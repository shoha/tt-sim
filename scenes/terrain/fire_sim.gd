class_name FireSim
extends RefCounted

## Optional deterministic 4 Hz cellular fire spread, fuel burnout, char progression, and
## rain/water auto-douse simulator (V2 overhaul).
##
## Operates on a compact 2.0 m cellular grid (<= 256 x 256 = 65 KB on 512 m maps) using pure
## C++17 FireNative.step_spread() (with bit-identical GDScript fallback), seeded strictly by
## `doc.map_seed` and `tick_index` so host, peers, and late joiners stay bit-identical.

const CELL_M := 2.0
const MAX_SIDE := 256
const TICK_HZ := 4.0
const STEP_S := 0.25
const DEFAULT_FUEL := 210

var grid_size := Vector2i.ZERO
var tick_index: int = 0
var fire := PackedByteArray()
var char_progress := PackedByteArray()
var fuel := PackedByteArray()
var wet := PackedByteArray()
var active_cells: int = 0


## Initializes the cellular grid from `doc` (deriving initial fire from `fire_mask`, natural
## water/cliff firebreaks from `water_dressing` + `heights`, and combustible fuel everywhere else).
func init_from_document(doc: MapDocument) -> void:
	tick_index = 0
	active_cells = 0
	if doc == null:
		grid_size = Vector2i.ZERO
		fire = PackedByteArray()
		char_progress = PackedByteArray()
		fuel = PackedByteArray()
		wet = PackedByteArray()
		return
	var extent := doc.extent_m()
	grid_size = Vector2i(
		clampi(ceili(extent.x / CELL_M), 4, MAX_SIDE), clampi(ceili(extent.y / CELL_M), 4, MAX_SIDE)
	)
	var n := grid_size.x * grid_size.y
	fire = PackedByteArray()
	fire.resize(n)
	char_progress = PackedByteArray()
	char_progress.resize(n)
	fuel = PackedByteArray()
	fuel.resize(n)
	wet = PackedByteArray()
	wet.resize(n)
	var sx := doc.samples_x()
	var sz := doc.samples_z()
	var has_mask := doc.fire_mask.size() == sx * sz
	var has_water := doc.water_dressing.size() == sx * sz * 4
	var has_heights := doc.heights.size() == sx * sz
	var sample_step := doc.sample_step()
	for z in grid_size.y:
		var vz := (float(z) + 0.5) / float(grid_size.y)
		var mz := clampi(roundi(vz * float(sz - 1)), 0, sz - 1)
		var row := z * grid_size.x
		for x in grid_size.x:
			var vx := (float(x) + 0.5) / float(grid_size.x)
			var mx := clampi(roundi(vx * float(sx - 1)), 0, sx - 1)
			var si := mz * sx + mx
			var idx := row + x
			var is_wet := has_water and doc.water_dressing[si * 4 + 3] >= FireField.WET_LINE_MIN
			var is_steep := false
			if has_heights and sx >= 2 and sz >= 2:
				var ny := ScatterGenerator.vertex_normal(doc.heights, sx, sz, mx, mz, sample_step).y
				is_steep = ny < FireField.STEEP_NORMAL_Y
			if is_wet:
				wet[idx] = 255
				fuel[idx] = 0
				fire[idx] = 0
			elif is_steep:
				wet[idx] = 0
				fuel[idx] = 0
				fire[idx] = 0
			else:
				wet[idx] = 0
				fuel[idx] = DEFAULT_FUEL
				var f := doc.fire_mask[si] if has_mask else 0
				fire[idx] = f
				if f >= FireField.EMBER_MIN:
					char_progress[idx] = 72
					active_cells += 1


## Advances one deterministic simulation tick (`dt`, `wind` in map XZ, `rain_intensity` 0..1),
## writes changed cells back onto `doc.fire_mask` and `char_mask_out`, and returns the changed
## sample Rect2i on `doc` (empty if nothing changed).
func step(
	doc: MapDocument,
	char_mask_out: PackedByteArray,
	dt: float,
	wind: Vector2,
	rain_intensity: float
) -> Dictionary:
	if doc == null or grid_size.x <= 0 or grid_size.y <= 0:
		return {"changed_sample_rect": Rect2i(), "char_mask": char_mask_out, "active_cells": 0}
	var res := FireNative.step_spread(
		fire,
		char_progress,
		fuel,
		wet,
		grid_size,
		doc.map_seed,
		tick_index,
		dt,
		wind,
		rain_intensity
	)
	tick_index += 1
	fire = res["fire"]
	char_progress = res["char_progress"]
	fuel = res["fuel"]
	active_cells = int(res["active_cells"])
	var changed_grid: Rect2i = res["changed_rect"]
	if not changed_grid.has_area():
		return {
			"changed_sample_rect": Rect2i(),
			"char_mask": char_mask_out,
			"active_cells": active_cells,
		}
	var sx := doc.samples_x()
	var sz := doc.samples_z()
	var sample_n := sx * sz
	var mask: PackedByteArray = (
		doc.fire_mask.duplicate() if doc.fire_mask.size() == sample_n else PackedByteArray()
	)
	if mask.size() != sample_n:
		mask.resize(sample_n)
	var ch: PackedByteArray = (
		char_mask_out.duplicate() if char_mask_out.size() == sample_n else PackedByteArray()
	)
	if ch.size() != sample_n:
		ch.resize(sample_n)
	var gx0 := changed_grid.position.x
	var gz0 := changed_grid.position.y
	var gx1 := changed_grid.end.x
	var gz1 := changed_grid.end.y
	var x0 := clampi(floori(float(gx0) / float(grid_size.x) * float(sx)), 0, sx - 1)
	var z0 := clampi(floori(float(gz0) / float(grid_size.y) * float(sz)), 0, sz - 1)
	var x1 := clampi(ceili(float(gx1) / float(grid_size.x) * float(sx)), 1, sx)
	var z1 := clampi(ceili(float(gz1) / float(grid_size.y) * float(sz)), 1, sz)
	var has_water := doc.water_dressing.size() == sample_n * 4
	for z in range(z0, z1):
		var gz := clampi(
			floori((float(z) + 0.5) / float(sz) * float(grid_size.y)), 0, grid_size.y - 1
		)
		var srow := z * sx
		var grow := gz * grid_size.x
		for x in range(x0, x1):
			var si := srow + x
			if has_water and doc.water_dressing[si * 4 + 3] >= FireField.WET_LINE_MIN:
				mask[si] = 0
				continue
			var gx := clampi(
				floori((float(x) + 0.5) / float(sx) * float(grid_size.x)), 0, grid_size.x - 1
			)
			var gidx := grow + gx
			mask[si] = fire[gidx]
			ch[si] = maxi(ch[si], char_progress[gidx])
	doc.fire_mask = mask
	return {
		"changed_sample_rect": Rect2i(x0, z0, x1 - x0, z1 - z0),
		"char_mask": ch,
		"active_cells": active_cells,
	}
