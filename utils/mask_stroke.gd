class_name MaskStroke
extends RefCounted

## One stroke of the Biome, Thin / Clear or Fire brush on a MapDocument: applies MaskBrush's
## rules to the document's masks in place, sample by sample, and records what it changed so
## the stroke can be undone, redone or canceled.
##
## Masks written. Paint and thin write biome_slots / biome_density; on a document that
## dresses a map.glb (has_base_map) every mode but FIRE also writes erase_mask, so painting a
## biome over Blender scatter replaces it by the same contest as over another biome, and
## thinning thins it (MaskBrush header). FIRE writes fire_mask alone, its intensity
## approaching `target` (0 puts fire out). A mask the stroke needs and the document lacks is
## allocated (a new array, never a resize in place, since worker jobs may hold the old one).
##
## Paint filter. With `only_slots` set (one byte per slot value, 1 = may be painted over),
## paint touches only samples whose owner is listed or already its own biome: the Fire tool
## paints the burnt forest only where forest stood (FireEditor).
##
## Working values. Densities and thin amounts are tracked as floats for the samples the
## stroke touched (initialized from the bytes on first touch), and written back as bytes
## after every dab. Accumulating in bytes would stall wherever one frame's step rounds to
## nothing, which is exactly the soft rim a dwelling brush is meant to fill in.
##
## Diffs. Before a stroke first writes a sample of a BLOCK x BLOCK block of the grid, it
## copies that block of every mask it writes. finish() pairs those copies with the blocks'
## final bytes and compresses both (ZSTD; masks compress well), so history holds only the
## touched blocks, never whole documents. apply_diff() puts either side back. Undo and redo
## return the sample rectangle they touched, for the terrain and scatter updates.
##
## Changed rectangles. Every dab grows `pending` by the samples whose bytes actually
## changed; the owner takes it once per frame (take_pending()) to update the ground and
## regenerate scatter, which coalesces every dab of a frame into one request.

## Diff block edge in samples (10 m at the default 0.25 m spacing, one scatter cell).
const BLOCK := 40
## Sparse working tile edge in samples (4 m at 0.25 m spacing): finer than BLOCK so a local
## brush stroke allocates < 25 KB even when centered on a tile corner.
const WORK_TILE := 16
const SLOTS := &"biome_slots"
const DENSITY := &"biome_density"
const ERASE := &"erase_mask"
const FIRE := &"fire_mask"
const COMPRESSION := FileAccess.COMPRESSION_ZSTD
## Weight steps of the per-dab amount table (see _amount_table).
const AMOUNT_STEPS := 256

var doc: MapDocument = null
var mode: int = MaskBrush.PAINT
## Biome slot the paint mode writes (index into biome_ids + 1); 0 in thin and clear.
var slot: int = 0
## Target density (0..1) paint approaches; in FIRE the intensity (0..1 of 255).
var target: float = 1.0
## Paint only over these owners (see the header); empty = everywhere. Size MAX_BIOMES + 1.
var only_slots := PackedByteArray()
## Samples changed since the last take_pending().
var pending: Rect2i = Rect2i()
## Samples changed during the whole stroke.
var changed: Rect2i = Rect2i()

var _writes_biomes: bool = false
var _writes_erase: bool = false
var _writes_fire: bool = false
## Sparse per-tile working state: tile index -> {"w", "n", "loaded", "values", "challengers",
## "thinned", "noise"}. Only WORK_TILE x WORK_TILE tiles touched by dab() and only arrays this
## stroke actually writes are allocated (challengers allocated lazily on first biome contest).
var _work: Dictionary = {}
## block Vector2i -> {"rect": Rect2i, mask name -> PackedByteArray before the stroke}.
var _before: Dictionary = {}
var _ids_before := PackedStringArray()
## Mask names that were empty before this stroke allocated them.
var _allocated: Array[StringName] = []
var _work_tiles_x: int = 0


## Starts a stroke of `stroke_mode` on `document`. Paint needs `biome_id`, which is added to
## the document's biome list on its first use. Returns null when paint cannot add another
## biome (MapDocument.MAX_BIOMES).
static func begin(document: MapDocument, stroke_mode: int, biome_id: String = "") -> MaskStroke:
	var stroke := MaskStroke.new()
	stroke.doc = document
	stroke.mode = stroke_mode
	stroke._ids_before = document.biome_ids.duplicate()
	var count := document.sample_count()
	if stroke_mode == MaskBrush.PAINT:
		var index := document.biome_ids.find(biome_id)
		if index < 0:
			if biome_id == "" or document.biome_ids.size() >= MapDocument.MAX_BIOMES:
				return null
			var ids := document.biome_ids.duplicate()
			ids.append(biome_id)
			document.biome_ids = ids
			index = ids.size() - 1
		stroke.slot = index + 1
		stroke._writes_biomes = true
	elif stroke_mode == MaskBrush.FIRE:
		stroke._writes_fire = true
	else:
		stroke._writes_biomes = (
			document.biome_slots.size() == count and document.biome_density.size() == count
		)
	stroke._writes_erase = document.has_base_map and stroke_mode != MaskBrush.FIRE
	if stroke._writes_fire:
		stroke._ensure_mask(FIRE)
	if stroke._writes_biomes:
		stroke._ensure_mask(SLOTS)
		stroke._ensure_mask(DENSITY)
	if stroke._writes_erase:
		stroke._ensure_mask(ERASE)
	stroke._work_tiles_x = ceili(float(document.samples_x()) / WORK_TILE)
	return stroke


## Bytes currently allocated for this stroke's sparse working buffers (tests, probes).
func working_bytes() -> int:
	var total := 0
	for block: Dictionary in _work.values():
		total += (block.loaded as PackedByteArray).size()
		total += (block.values as PackedFloat32Array).size() * 4
		total += (block.challengers as PackedFloat32Array).size() * 4
		total += (block.thinned as PackedFloat32Array).size() * 4
		total += (block.noise as PackedFloat32Array).size() * 4
	return total


## True when the stroke writes anything at all (thin on an unpainted map without a base
## writes nothing).
func writes_anything() -> bool:
	return _writes_biomes or _writes_erase or _writes_fire


func _ensure_mask(mask: StringName) -> void:
	var current: PackedByteArray = doc.get(mask)
	if current.size() == doc.sample_count():
		return
	var fresh := PackedByteArray()
	fresh.resize(doc.sample_count())
	doc.set(mask, fresh)
	_allocated.append(mask)


## Applies `seconds` of exposure (already weighted by any dwell gain) along the capsule of
## `radius` around `from`-`to` (document-local XZ meters). Each sample is weighted by the
## falloff of its distance to the segment. Returns true when any byte changed.
func dab(from: Vector2, to: Vector2, radius: float, seconds: float) -> bool:
	if radius <= 0.0 or seconds <= 0.0 or not writes_anything():
		return false
	var rect := MaskBrush.capsule_rect(doc, from, to, radius)
	if not rect.has_area():
		return false
	_capture_blocks(rect)
	var steps := _amount_table(seconds)
	var width := doc.samples_x()
	var step := doc.sample_step()
	var origin := -doc.extent_m() * 0.5
	var segment := to - from
	var length_sq := segment.length_squared()
	var radius_sq := radius * radius
	var slots := doc.biome_slots
	var density := doc.biome_density
	var erase := doc.erase_mask
	var fire := doc.fire_mask
	var burning := _writes_fire
	var allowed := only_slots
	var gated := mode == MaskBrush.PAINT and allowed.size() == MapDocument.MAX_BIOMES + 1
	var biomes := _writes_biomes
	var erasing := _writes_erase
	var painting := mode == MaskBrush.PAINT
	var reach := MaskBrush.CLEAR_REACH if mode == MaskBrush.CLEAR else 1.0
	var mine := slot
	var goal := target
	var levels := float(MaskBrush.ERASE_LEVELS)
	var threshold := MapDocument.ERASE_THRESHOLD
	var lut_top := float(AMOUNT_STEPS - 1)
	var low := Vector2i(rect.end)
	var high := Vector2i(-1, -1)
	@warning_ignore("integer_division")
	var first_tile := Vector2i(rect.position.x / WORK_TILE, rect.position.y / WORK_TILE)
	@warning_ignore("integer_division")
	var last_tile := Vector2i((rect.end.x - 1) / WORK_TILE, (rect.end.y - 1) / WORK_TILE)
	# Everything per sample is inlined, iterated per sparse WORK_TILE x WORK_TILE tile so working
	# buffers stay tiny with one dictionary lookup per tile rather than per sample.
	for tz in range(first_tile.y, last_tile.y + 1):
		var ty0 := tz * WORK_TILE
		var z0 := maxi(rect.position.y, ty0)
		var z1 := mini(rect.end.y, ty0 + WORK_TILE)
		for tx in range(first_tile.x, last_tile.x + 1):
			var tx0 := tx * WORK_TILE
			var x0 := maxi(rect.position.x, tx0)
			var x1 := mini(rect.end.x, tx0 + WORK_TILE)
			var work := _work_tile(tx, tz)
			var tile_w: int = work.w
			var values: PackedFloat32Array = work.values
			var challengers: PackedFloat32Array = work.challengers
			var thinned: PackedFloat32Array = work.thinned
			var loaded: PackedByteArray = work.loaded
			var noise: PackedFloat32Array = work.noise
			for z in range(z0, z1):
				var pz := origin.y + z * step.y - from.y
				var row := z * width
				var lrow := (z - ty0) * tile_w - tx0
				for x in range(x0, x1):
					var px := origin.x + x * step.x - from.x
					var along := 0.0
					if length_sq > 0.0:
						along = clampf((px * segment.x + pz * segment.y) / length_sq, 0.0, 1.0)
					var dx := px - segment.x * along
					var dz := pz - segment.y * along
					var t_sq := (dx * dx + dz * dz) / radius_sq
					if t_sq >= 1.0:
						continue
					var a: float = steps[int((1.0 - t_sq) * (1.0 - t_sq) * lut_top)]
					if a <= 0.0:
						continue
					var i := row + x
					if gated and slots[i] != mine and allowed[slots[i]] == 0:
						continue
					var li := lrow + x
					if loaded[li] == 0:
						loaded[li] = 1
						if biomes:
							values[li] = density[i] / 255.0
						if burning:
							values[li] = fire[i] / 255.0
						if erasing:
							thinned[li] = MaskBrush.erase_amount(erase[i])
							noise[li] = MaskBrush.sample_noise(doc.map_seed, i)
					var touched := false
					if burning:
						var heat: float = values[li] + (goal - values[li]) * a
						values[li] = heat
						var heat_byte := clampi(roundi(heat * 255.0), 0, 255)
						if heat_byte != fire[i]:
							fire[i] = heat_byte
							touched = true
					if biomes:
						var owner := slots[i]
						var value: float = values[li]
						var new_slot := owner
						if not painting:
							value *= 1.0 - a
						elif owner == mine or owner == 0 or value <= 0.0:
							value += (goal - value) * a
							new_slot = mine
						else:
							value *= 1.0 - a
							if challengers.is_empty():
								challengers.resize(int(work.n))
								work.challengers = challengers
							var grown: float = challengers[li] + (goal - challengers[li]) * a
							challengers[li] = grown
							if grown >= value:
								value = grown
								new_slot = mine
						values[li] = value
						var byte := clampi(roundi(value * 255.0), 0, 255)
						if byte == 0:
							new_slot = 0
						if byte != density[i] or new_slot != owner:
							density[i] = byte
							slots[i] = new_slot
							touched = true
					if erasing and erase[i] <= threshold:
						var amount_now: float = thinned[li] + (1.0 - thinned[li]) * a
						thinned[li] = amount_now
						var erased_byte := clampi(roundi(amount_now * levels), 0, threshold)
						if amount_now >= noise[li] * reach:
							erased_byte = MaskBrush.ERASED
						if erased_byte != erase[i]:
							erase[i] = erased_byte
							touched = true
					if touched:
						low = low.min(Vector2i(x, z))
						high = high.max(Vector2i(x, z))
	if high.x < 0:
		return false
	var dirty := Rect2i(low, high - low + Vector2i.ONE)
	pending = MaskBrush.merge_rect(pending, dirty)
	changed = MaskBrush.merge_rect(changed, dirty)
	return true


## Returns (lazily allocating) the sparse working arrays for tile (`tx`, `tz`).
func _work_tile(tx: int, tz: int) -> Dictionary:
	var index := tz * _work_tiles_x + tx
	var existing: Variant = _work.get(index)
	if existing is Dictionary:
		return existing
	var x0 := tx * WORK_TILE
	var y0 := tz * WORK_TILE
	var tw := mini(WORK_TILE, doc.samples_x() - x0)
	var th := mini(WORK_TILE, doc.samples_z() - y0)
	var n := tw * th
	var loaded := PackedByteArray()
	loaded.resize(n)
	var values := PackedFloat32Array()
	if _writes_biomes or _writes_fire:
		values.resize(n)
	var thinned := PackedFloat32Array()
	var noise := PackedFloat32Array()
	if _writes_erase:
		thinned.resize(n)
		noise.resize(n)
	var tile := {
		"w": tw,
		"n": n,
		"loaded": loaded,
		"values": values,
		"challengers": PackedFloat32Array(),
		"thinned": thinned,
		"noise": noise,
	}
	_work[index] = tile
	return tile


## MaskBrush.amount() for `seconds` at AMOUNT_STEPS evenly spaced weights, index 0 = weight
## 0; one exp() per entry instead of one per sample.
func _amount_table(seconds: float) -> PackedFloat32Array:
	var clearing := mode == MaskBrush.CLEAR or (mode == MaskBrush.FIRE and target <= 0.0)
	var rate := MaskBrush.RATE * (MaskBrush.CLEAR_GAIN if clearing else 1.0)
	var table := PackedFloat32Array()
	table.resize(AMOUNT_STEPS)
	for q in AMOUNT_STEPS:
		table[q] = MaskBrush.amount(float(q) / float(AMOUNT_STEPS - 1), seconds, rate)
	return table


## Captures the "before" bytes of every diff block `rect` overlaps that this stroke has not
## captured yet.
func _capture_blocks(rect: Rect2i) -> void:
	@warning_ignore("integer_division")
	var first := Vector2i(rect.position.x / BLOCK, rect.position.y / BLOCK)
	@warning_ignore("integer_division")
	var last := Vector2i((rect.end.x - 1) / BLOCK, (rect.end.y - 1) / BLOCK)
	for bz in range(first.y, last.y + 1):
		for bx in range(first.x, last.x + 1):
			var block := Vector2i(bx, bz)
			if _before.has(block):
				continue
			var block_area := block_rect(doc, block)
			var entry := {"rect": block_area}
			for mask in _written_masks():
				entry[mask] = read_block(doc.get(mask), doc.samples_x(), block_area)
			_before[block] = entry


func _written_masks() -> Array[StringName]:
	var masks: Array[StringName] = []
	if _writes_biomes:
		masks.append_array([SLOTS, DENSITY])
	if _writes_erase:
		masks.append(ERASE)
	if _writes_fire:
		masks.append(FIRE)
	return masks


## The rectangle changed since the last call (empty when nothing changed), then forgets it.
func take_pending() -> Rect2i:
	var rect := pending
	pending = Rect2i()
	return rect


## Ends the stroke: the diff history keeps, or {} when the stroke changed nothing (the
## document is then exactly as before, biome list included). A diff is {"blocks": Array of
## {"rect", "before": {mask: compressed}, "after": {mask: compressed}}, "ids_before",
## "ids_after", "allocated": Array[StringName], "rect": Rect2i (every block), "bytes": int}.
func finish() -> Dictionary:
	_work.clear()
	if not changed.has_area():
		_restore_list_and_allocations()
		return {}
	var blocks: Array[Dictionary] = []
	var whole := Rect2i()
	var total := 0
	for block in _before:
		var entry: Dictionary = _before[block]
		var rect: Rect2i = entry.rect
		var before := {}
		var after := {}
		for mask in _written_masks():
			var old: PackedByteArray = entry[mask]
			var now := read_block(doc.get(mask), doc.samples_x(), rect)
			if now == old:
				continue
			before[mask] = old.compress(COMPRESSION)
			after[mask] = now.compress(COMPRESSION)
			total += before[mask].size() + after[mask].size()
		if before.is_empty():
			continue
		blocks.append({"rect": rect, "before": before, "after": after})
		whole = MaskBrush.merge_rect(whole, rect)
	return {
		"blocks": blocks,
		"ids_before": _ids_before,
		"ids_after": doc.biome_ids.duplicate(),
		"allocated": _allocated.duplicate(),
		"rect": whole,
		"bytes": total,
	}


## Reverts everything the stroke wrote (a canceled stroke). Returns the sample rectangle to
## refresh.
func revert() -> Rect2i:
	_work.clear()
	for block in _before:
		var entry: Dictionary = _before[block]
		for mask in _written_masks():
			var bytes: PackedByteArray = doc.get(mask)
			write_block(bytes, doc.samples_x(), entry.rect, entry[mask])
	_restore_list_and_allocations()
	var rect := changed
	changed = Rect2i()
	pending = Rect2i()
	return rect


func _restore_list_and_allocations() -> void:
	doc.biome_ids = _ids_before.duplicate()
	for mask in _allocated:
		doc.set(mask, PackedByteArray())


## Puts one side of a finish() diff back into `document` (`redo` true: the stroke's result;
## false: the state before it). Returns the sample rectangle it touched.
static func apply_diff(document: MapDocument, diff: Dictionary, redo: bool) -> Rect2i:
	var allocated: Array = diff.get("allocated", [])
	if redo:
		for mask in allocated:
			var fresh := PackedByteArray()
			fresh.resize(document.sample_count())
			document.set(mask, fresh)
	var side := "after" if redo else "before"
	for block in diff.get("blocks", []):
		var rect: Rect2i = block.rect
		var source: Dictionary = block[side]
		for mask in source:
			var bytes: PackedByteArray = document.get(mask)
			if bytes.size() != document.sample_count():
				continue
			var packed: PackedByteArray = source[mask]
			var raw := packed.decompress(rect.size.x * rect.size.y, COMPRESSION)
			write_block(bytes, document.samples_x(), rect, raw)
	document.biome_ids = (diff.ids_after if redo else diff.ids_before).duplicate()
	if not redo:
		for mask in allocated:
			document.set(mask, PackedByteArray())
	return diff.get("rect", Rect2i())


## The masks finish() diff `diff` writes: those it allocates and those either side of any block
## holds (a live op carries one side), each once. Pure.
static func masks_of(diff: Dictionary) -> Array[StringName]:
	var out: Array[StringName] = []
	var named: Array = diff.get("allocated", []).duplicate()
	for block: Dictionary in diff.get("blocks", []):
		for side in ["before", "after"]:
			named.append_array((block.get(side, {}) as Dictionary).keys())
	for mask: Variant in named:
		if not StringName(mask) in out:
			out.append(StringName(mask))
	return out


## The grid rectangle of diff block `block`, clipped to the document.
static func block_rect(document: MapDocument, block: Vector2i) -> Rect2i:
	var rect := Rect2i(block * BLOCK, Vector2i(BLOCK, BLOCK))
	return rect.intersection(Rect2i(0, 0, document.samples_x(), document.samples_z()))


## The bytes of `rect` of a row-major grid `width` samples wide, row by row.
static func read_block(bytes: PackedByteArray, width: int, rect: Rect2i) -> PackedByteArray:
	var out := PackedByteArray()
	for z in range(rect.position.y, rect.end.y):
		var start := z * width + rect.position.x
		out.append_array(bytes.slice(start, start + rect.size.x))
	return out


## Writes read_block() output back into `bytes` (in place).
static func write_block(
	bytes: PackedByteArray, width: int, rect: Rect2i, block: PackedByteArray
) -> void:
	var source := 0
	for z in range(rect.position.y, rect.end.y):
		var start := z * width + rect.position.x
		for x in rect.size.x:
			bytes[start + x] = block[source + x]
		source += rect.size.x
