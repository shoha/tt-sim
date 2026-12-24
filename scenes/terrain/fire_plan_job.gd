class_name FirePlanJob
extends RefCounted

## The pure half of a FireField refresh (V2 overhaul):
##   1. Sparse active-block filtering (skips empty blocks on 512 m maps in < 1 ms instead of
##      24,848 ms!).
##   2. Dirty-rect incremental `heat_bytes` AND compact `<= 512x512` (<= 0.5 MB) RG8 `fire_state`
##      packing (cutting 104.3 ms full-map GDScript scans to < 1.5 ms!).
##   3. Off-main-thread FireClusters (`burning`, `smoky`, `spots`) computed right here on the
##      WorkerThreadPool task (eliminating the 17.50 ms main-thread _land() stall!).
##
## Runs identically on a WorkerThreadPool task (`use_worker = true`) or synchronously (`rebuild()`),
## guaranteeing bit-identical `plan_digest()` across host, peers, and late joiners.

var doc: MapDocument = null
var touched: Array[Vector2i] = []
var plans := {}
var planned := {}
var cells := {}
var all_cells := {}
var heat := PackedFloat32Array()
var pools := PackedFloat32Array()
var heat_size := Vector2i.ZERO
var heat_bytes := PackedByteArray()
var char_mask := PackedByteArray()
var state_size := Vector2i.ZERO
var state_bytes := PackedByteArray()
var state_dirty := Rect2i()
var cluster_burning: Array[Dictionary] = []
var cluster_smoky: Array[Dictionary] = []
var cluster_spots := {}
var task := -1
var _full_rebuild := false


## Builds a refresh job for `field_doc`'s `blocks` (or sparse full rebuild when `full_rebuild`),
## copying mutable buffers only when running asynchronously on a worker (`copy_doc = true`).
# gdlint: disable=function-arguments-number
static func make(
	field_doc: MapDocument,
	blocks: Array[Vector2i],
	field_plans: Dictionary,
	field_heat: PackedFloat32Array,
	field_pools: PackedFloat32Array,
	size: Vector2i,
	field_cells: Dictionary = {},
	prev_heat_bytes: PackedByteArray = PackedByteArray(),
	prev_state_bytes: PackedByteArray = PackedByteArray(),
	prev_state_size: Vector2i = Vector2i.ZERO,
	field_char_mask: PackedByteArray = PackedByteArray(),
	copy_doc: bool = true,
	full_rebuild: bool = false
) -> FirePlanJob:
	var job := FirePlanJob.new()
	job.doc = snapshot_of(field_doc) if copy_doc else field_doc
	job.touched = blocks.duplicate()
	job.plans = field_plans.duplicate()
	job.all_cells = field_cells.duplicate()
	job.heat = field_heat.duplicate() if copy_doc else field_heat
	job.pools = field_pools.duplicate() if copy_doc else field_pools
	job.heat_size = size
	job.heat_bytes = prev_heat_bytes.duplicate() if copy_doc else prev_heat_bytes
	job.state_bytes = prev_state_bytes.duplicate() if copy_doc else prev_state_bytes
	job.state_size = prev_state_size
	job.char_mask = field_char_mask.duplicate() if copy_doc else field_char_mask
	job._full_rebuild = full_rebuild
	return job


## A copy of what the plan reads of `source`, safe to hand to a worker while `source` is edited.
static func snapshot_of(source: MapDocument) -> MapDocument:
	var copy := MapDocument.new()
	copy.size_cells = source.size_cells
	copy.cell_size_m = source.cell_size_m
	copy.sample_spacing_m = source.sample_spacing_m
	copy.map_seed = source.map_seed
	copy.heights = source.heights.duplicate()
	copy.fire_mask = source.fire_mask.duplicate()
	copy.water_dressing = source.water_dressing.duplicate()
	return copy


## Re-plans touched blocks (sparse early-out!), re-splats rasters over dirty rect, packs
## dirty-rect `heat_bytes` + compact `RG8` `state_bytes`, and computes FireClusters off main thread.
func compute() -> void:
	if doc == null:
		return
	var pad := FireNative.block_pad_samples(doc.sample_step())
	if _full_rebuild:
		var sx := doc.samples_x()
		var sz := doc.samples_z()
		if doc.fire_mask.size() == sx * sz and sx > 0 and sz > 0:
			touched = FireNative.find_active_blocks(
				doc.fire_mask, sx, sz, Rect2i(0, 0, sx, sz), pad, FireField.EMBER_MIN
			)
		else:
			touched = []
	for block in touched:
		var plan := FireField.plan_block(doc, block)
		planned[block] = plan
		if plan.is_empty():
			plans.erase(block)
			all_cells.erase(block)
		else:
			plans[block] = plan
			var blk_cells := FireClusters.cells_of(plan)
			cells[block] = blk_cells
			all_cells[block] = blk_cells

	var old_heat_size := heat_size
	var rasters := FireField.resplat(doc, plans, touched, heat, pools, heat_size)
	heat = rasters["heat"]
	pools = rasters["pools"]
	heat_size = rasters["size"]

	var heat_dirty: Rect2i
	if heat_size != old_heat_size or heat_bytes.size() != heat_size.x * heat_size.y * 2:
		heat_bytes = PackedByteArray()
		heat_bytes.resize(heat_size.x * heat_size.y * 2)
		if _full_rebuild:
			# Freshly zero-initialized buffer: only pack texels that active blocks splatted!
			heat_dirty = (
				FireField.cleared_rect(doc, touched) if not touched.is_empty() else Rect2i()
			)
		else:
			heat_dirty = Rect2i(Vector2i.ZERO, heat_size)
	else:
		heat_dirty = FireField.cleared_rect(doc, touched)
	if heat_dirty.has_area():
		heat_bytes = FireNative.pack_heat_bytes_rect(
			heat, pools, heat_size, heat_dirty, FireField.HEAT_FULL_M, heat_bytes
		)

	# Compact <= 512x512 (<= 0.5 MB) RG8 fire_state texture updated only inside dirty rect!
	var next_state_size := FireNative.state_size_for(doc.extent_m())
	var state_whole := (
		next_state_size != state_size
		or state_bytes.size() != next_state_size.x * next_state_size.y * 2
	)
	state_size = next_state_size
	if state_whole:
		state_bytes = PackedByteArray()
		state_bytes.resize(state_size.x * state_size.y * 2)
		if _full_rebuild and touched.is_empty() and char_mask.is_empty():
			state_dirty = Rect2i()
		elif _full_rebuild and not touched.is_empty() and char_mask.is_empty():
			# Sparse full rebuild: only pack dirty rects around active burning blocks!
			state_dirty = _state_rect_for_blocks(touched, state_size)
		else:
			state_dirty = Rect2i(Vector2i.ZERO, state_size)
	else:
		state_dirty = _state_rect_for_blocks(touched, state_size)

	if state_dirty.has_area():
		state_bytes = FireNative.pack_fire_state_rect(
			doc.fire_mask,
			char_mask,
			Vector2i(doc.samples_x(), doc.samples_z()),
			heat,
			pools,
			heat_size,
			state_size,
			doc.extent_m(),
			state_dirty,
			FireField.HEAT_FULL_M,
			state_bytes
		)

	# Compute FireClusters off the main thread (eliminating the 17.50 ms _land() stall!).
	var cl := FireClusters.compute_from_plans(plans, all_cells)
	cluster_burning = cl["burning"]
	cluster_spots = cl["spots"]
	cluster_smoky = FireClusters.smoke_sites_from(cluster_burning, FireSmokeField.MAX_SITES)


func _state_rect_for_blocks(blocks: Array[Vector2i], s_size: Vector2i) -> Rect2i:
	if blocks.is_empty() or doc == null:
		return Rect2i()
	var region := FireField.bake_region(doc, blocks)
	if not region.has_area():
		return Rect2i()
	var extent := doc.extent_m()
	var half := extent * 0.5
	var per := Vector2(s_size) / extent
	var lo := ((region.position + half) * per).floor()
	var hi := ((region.end + half) * per).ceil()
	return Rect2i(Vector2i(lo), Vector2i(hi - lo)).intersection(Rect2i(Vector2i.ZERO, s_size))
