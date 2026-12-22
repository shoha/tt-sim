class_name PainterPathPresence
extends RefCounted

## Which painted surfaces of a map document are painted anywhere, kept up to date without a pass
## over every sample: PainterGroundPaths.bind needs the slot weight planes only when two or more
## path slots are painted; with one or none it binds `path_only` alone, and learning which slots
## those are would cost a GDScript pass over every sample's four entries on every frame of a path
## stroke (42 ms at 320 ft).
##
## The model. `counts[j]` is the number of (sample, entry) pairs whose index byte is j and whose
## weight byte is above 0 (index bytes 0..255; an index past the document's slots counts but maps
## to no slot). update() compares the document's weights with its own copy of the last ones row by
## row (native slice compares), and in each row that differs finds the first and last differing
## byte of each plane by halving (more slice compares), then subtracts the old entries and adds the
## new ones over that span alone. A new document, a resize or a first call starts from an all-zero
## copy, so a map with little paint counts little. The answer equals the pass it replaces exactly:
## the same pairs counted, by any writer, since every byte that changed is in a span.
##
## The spans an update found are handed on: the path slot map
## (PainterPathSlotMap, `slot_map` here) redoes its weight planes, blur and slot bytes over those
## rows alone. `updates` counts the updates, so the slot map knows whether it saw every one.

## A plane row shorter than this is scanned byte by byte rather than halved further.
const SCAN_BYTES := 32

## Painted pairs per index byte (256 entries).
var counts := PackedInt32Array()
## The number of update() calls so far.
var updates: int = 0
## The slot map kept beside the counts (PainterGroundPaths.bind keeps it in step).
var slot_map := PainterPathSlotMap.new()
## The weights the counts are of (a copy), and the document they belong to.
var _copy := PackedByteArray()
var _doc_id: int = 0
var _sx: int = 0
var _sz: int = 0


func _init() -> void:
	counts.resize(256)


## Brings the counts up to `doc`'s surface weights (MapDocument header: an index plane, then a
## weight plane, four bytes a sample each). When `dirty_rect` has an area and this instance already
## holds `doc` at the same grid size, only rows and columns inside `dirty_rect` are compared and
## copied in place into `_copy` (eliminating 33.6 MB whole-map comparisons and copies on 512 m
## maps). Returns the changed spans (row_spans()) measured from the last weights.
func update(doc: MapDocument, dirty_rect := Rect2i()) -> PackedInt32Array:
	updates += 1
	var sx := doc.samples_x()
	var sz := doc.samples_z()
	var weights := doc.surface_weights
	if weights.size() != sx * sz * MapDocument.SURFACE_BYTES:
		_reset(doc, sx, sz, 0)
		return PackedInt32Array()
	var same_doc := (
		doc.get_instance_id() == _doc_id
		and sx == _sx
		and sz == _sz
		and _copy.size() == weights.size()
	)
	if not same_doc:
		_reset(doc, sx, sz, weights.size())
	var n4 := sx * sz * MapDocument.SURFACE_CHANNELS
	if same_doc and dirty_rect.has_area() and dirty_rect.get_area() * 4 < sx * sz * 3:
		var spans := row_spans_rect(weights, _copy, sx, sz, dirty_rect)
		if spans.is_empty():
			return spans
		for s in range(0, spans.size(), 3):
			var first := spans[s + 1]
			var last := spans[s + 2]
			_count(_copy, n4, first, last, -1)
			_count(weights, n4, first, last, 1)
			for i in range(first, last):
				_copy[i] = weights[i]
				_copy[n4 + i] = weights[n4 + i]
		return spans
	if weights == _copy:
		return PackedInt32Array()
	var spans := row_spans(weights, _copy, sx, sz)
	for s in range(0, spans.size(), 3):
		_count(_copy, n4, spans[s + 1], spans[s + 2], -1)
		_count(weights, n4, spans[s + 1], spans[s + 2], 1)
	_copy = weights.duplicate()
	return spans


## Like row_spans(), restricted to sample rectangle `rect` (clipped to `sx` x `sz`): scans only the
## rows and column byte slices overlapping `rect` in both planes. Pure.
static func row_spans_rect(
	a: PackedByteArray, b: PackedByteArray, sx: int, sz: int, rect: Rect2i
) -> PackedInt32Array:
	var clipped := rect.intersection(Rect2i(0, 0, sx, sz))
	var out := PackedInt32Array()
	if not clipped.has_area():
		return out
	var n4 := sx * sz * MapDocument.SURFACE_CHANNELS
	var row := sx * MapDocument.SURFACE_CHANNELS
	var col_lo := clipped.position.x * MapDocument.SURFACE_CHANNELS
	var col_hi := clipped.end.x * MapDocument.SURFACE_CHANNELS
	for r in range(clipped.position.y, clipped.end.y):
		var at := r * row
		var seg_lo := at + col_lo
		var seg_hi := at + col_hi
		var span := _span(a, b, seg_lo, seg_hi)
		var weight_span := _span(a, b, n4 + seg_lo, n4 + seg_hi)
		if span.x < 0 and weight_span.x < 0:
			continue
		var lo := seg_hi
		var hi := seg_lo - 1
		if span.x >= 0:
			lo = mini(lo, span.x)
			hi = maxi(hi, span.y)
		if weight_span.x >= 0:
			lo = mini(lo, weight_span.x - n4)
			hi = maxi(hi, weight_span.y - n4)
		var first := lo - lo % MapDocument.SURFACE_CHANNELS
		var last := hi - hi % MapDocument.SURFACE_CHANNELS + MapDocument.SURFACE_CHANNELS
		out.append_array([r, first, last])
	return out


## The rows where surface weights `a` and `b` (the same size, `sx` x `sz` samples) differ in either
## plane, as triples: the row, then the first and the end (exclusive) index-plane byte of the
## samples that differ there (whole samples: an entry's index and weight sit at the same offset in
## their planes). Rows found by native slice compares, the span inside one by halving. Pure.
static func row_spans(a: PackedByteArray, b: PackedByteArray, sx: int, sz: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	var n4 := sx * sz * MapDocument.SURFACE_CHANNELS
	var row := sx * MapDocument.SURFACE_CHANNELS
	for r in sz:
		var at := r * row
		var span := _span(a, b, at, at + row)
		var weight_span := _span(a, b, n4 + at, n4 + at + row)
		if span.x < 0 and weight_span.x < 0:
			continue
		var lo := at + row
		var hi := at - 1
		if span.x >= 0:
			lo = mini(lo, span.x)
			hi = maxi(hi, span.y)
		if weight_span.x >= 0:
			lo = mini(lo, weight_span.x - n4)
			hi = maxi(hi, weight_span.y - n4)
		var first := lo - lo % MapDocument.SURFACE_CHANNELS
		var last := hi - hi % MapDocument.SURFACE_CHANNELS + MapDocument.SURFACE_CHANNELS
		out.append_array([r, first, last])
	return out


## The slots of `ids` (PainterGroundPaths.slots) whose weight plane would hold any value
## (PainterGroundPaths._planes: the base surface's slot always, a painted surface's slot when
## any pair of its index is painted), in slot order. Call update() first.
func painted_slots(doc: MapDocument, ids: PackedStringArray) -> PackedInt32Array:
	var seen := PackedByteArray()
	seen.resize(ids.size())
	var base_slot := ids.find(doc.base_surface)
	if base_slot >= 0:
		seen[base_slot] = 1
	var has_surfaces := (
		doc.surface_weights.size()
		== doc.samples_x() * doc.samples_z() * MapDocument.SURFACE_BYTES
	)
	if has_surfaces:
		for j in doc.surface_ids.size():
			if j < counts.size() and counts[j] > 0:
				var k := ids.find(doc.surface_ids[j])
				if k >= 0:
					seen[k] = 1
	var out := PackedInt32Array()
	for k in seen.size():
		if seen[k] == 1:
			out.append(k)
	return out


## Whether the counts are of `doc` (its last update() was of that document).
func holds(doc: MapDocument) -> bool:
	return _doc_id == doc.get_instance_id() and _sx == doc.samples_x() and _sz == doc.samples_z()


## The weights the counts are of (its own copy; read only).
func last_weights() -> PackedByteArray:
	return _copy


func _reset(doc: MapDocument, sx: int, sz: int, size: int) -> void:
	_doc_id = doc.get_instance_id()
	_sx = sx
	_sz = sz
	counts.fill(0)
	_copy = PackedByteArray()
	_copy.resize(size)


## The first and last byte in [lo, hi) where `x` and `y` differ, as Vector2i, or (-1, -1) where
## they are the same.
static func _span(x: PackedByteArray, y: PackedByteArray, lo: int, hi: int) -> Vector2i:
	if x.slice(lo, hi) == y.slice(lo, hi):
		return Vector2i(-1, -1)
	# Invariant: [a, b) holds a difference; halve toward the first one, then toward the last.
	var a := lo
	var b := hi
	while b - a > SCAN_BYTES:
		var mid := (a + b) >> 1
		if x.slice(a, mid) != y.slice(a, mid):
			b = mid
		else:
			a = mid
	var first := a
	while x[first] == y[first]:
		first += 1
	a = first
	b = hi
	while b - a > SCAN_BYTES:
		var mid := (a + b) >> 1
		if x.slice(mid, b) != y.slice(mid, b):
			a = mid
		else:
			b = mid
	var last := b - 1
	while x[last] == y[last]:
		last -= 1
	return Vector2i(first, last)


## Adds `sign` to counts for every painted pair of `bytes` from index-plane byte `first` to `last`
## (exclusive; whole samples), whose weights sit `n4` bytes further on.
func _count(bytes: PackedByteArray, n4: int, first: int, last: int, sign: int) -> void:
	for i in range(first, last):
		if bytes[n4 + i] > 0:
			counts[bytes[i]] += sign
