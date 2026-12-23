class_name PainterMannerPieces
extends RefCounted

## Per-piece manner GPU data texture (`piece_tex`, RGBA32F, filter_nearest): packs every piece's
## frame metadata into 2 RGBA32F texels (8 floats) so vertex CUSTOM0 carries only (piece_id,
## cavity_or_shade, wash_edge_sd, floor_flag) and painter_structure_manner.gdshader stays well
## under macOS Metal's 31-varying ceiling.
##
## Texel layout at fixed width TEX_WIDTH (512 texels = 256 pieces per row):
##   slot 0: sentinel "no record" [0, 0, 0, 0.5,  0, 0, 0, 0]
##   slot s (s >= 1):
##     texel (2*s & 511, 2*s >> 9)     = ((+/-)u_len, v_len, code + course_m, taper16 + accent_frac)
##     texel ((2*s & 511) + 1, 2*s>>9) = (course_m, taper, frame_kind, wrap_u)

const TEX_WIDTH := 512
const TEXELS_PER_PIECE := 2
const FLOATS_PER_PIECE := 8
const PIECES_PER_ROW := TEX_WIDTH / TEXELS_PER_PIECE

const FRAME_PLANAR := 0
const FRAME_CYLINDRICAL := 1
const FRAME_CONICAL := 2
const FRAME_PROFILE := 3


## Frame kind constant for manner record `rec`. Pure.
static func frame_kind_of(rec: Dictionary) -> int:
	match str(rec.get("frame", "")):
		"cylindrical":
			return FRAME_CYLINDRICAL
		"conical":
			return FRAME_CONICAL
		"profile":
			return FRAME_PROFILE
	match str(rec.get("kind", "")):
		"roof_round":
			return FRAME_CONICAL
		"roof_profile":
			return FRAME_PROFILE
	return FRAME_PLANAR


## Packs one manner record `rec` and its code_and_accent `zw` into 8 floats (2 RGBA32F texels).
## Pure.
static func pack_record(rec: Dictionary, zw: Vector2) -> PackedFloat32Array:
	var code_int := floorf(zw.x + 0.01)
	var course_m := maxf(zw.x - code_int, 0.0)
	var taper := floorf(zw.y) / 16.0
	var fk := frame_kind_of(rec)
	var wrap_u := 1.0 if (fk == FRAME_CYLINDRICAL or fk == FRAME_CONICAL) else 0.0
	var ul := float(rec.get("u_len", 0.0))
	return PackedFloat32Array(
		[
			-ul if wrap_u > 0.5 else ul,
			float(rec.get("v_len", 0.0)),
			zw.x,
			zw.y,
			course_m,
			taper,
			float(fk),
			wrap_u,
		]
	)


## Packs raw piece floats into 2 RGBA32F texels (snow blankets, strips, thatch fringe). Pure.
static func pack_raw(
	u_len: float,
	v_len: float,
	code: float,
	accent: float,
	course_m: float = 0.0,
	taper: float = 0.0,
	frame_kind: int = FRAME_PLANAR,
	wrap_u: float = 0.0
) -> PackedFloat32Array:
	return PackedFloat32Array(
		[u_len, v_len, code, accent, course_m, taper, float(frame_kind), wrap_u]
	)


## Piece code for 1-based `piece_id` in `pieces` (0 when absent or invalid). Pure.
static func piece_code(pieces: PackedFloat32Array, piece_id: int) -> int:
	if piece_id <= 0:
		return 0
	var off := (piece_id - 1) * FLOATS_PER_PIECE + 2
	return int(floorf(pieces[off] + 0.01)) if off < pieces.size() else 0


## Builds a standalone RGBA32F ImageTexture holding slot 0 sentinel followed by `pieces` (for
## per-structure usage and unit tests).
static func make_texture(pieces: PackedFloat32Array) -> ImageTexture:
	var full := _sentinel()
	if not pieces.is_empty():
		full.append_array(pieces)
	var slots := full.size() / FLOATS_PER_PIECE
	var rows := maxi(1, ceili(float(slots) / float(PIECES_PER_ROW)))
	var img := _image_from(full, rows)
	return ImageTexture.create_from_image(img)


static func _sentinel() -> PackedFloat32Array:
	return PackedFloat32Array([0.0, 0.0, 0.0, 0.5, 0.0, 0.0, 0.0, 0.0])


static func _image_from(data: PackedFloat32Array, rows: int) -> Image:
	var padded := data.duplicate()
	var needed := rows * TEX_WIDTH * 4
	if padded.size() < needed:
		padded.resize(needed)
	return Image.create_from_data(
		TEX_WIDTH, rows, false, Image.FORMAT_RGBAF, padded.to_byte_array()
	)


## Shared growing RGBA32F atlas owned by PainterMannerHost so every structure shares the same
## ShaderMaterial per part key while indexing its own slice via `instance uniform int piece_base`.
## Supports contiguous free-list slot reclamation on building edit/delete and dirty-flagged
## batched GPU uploads (one tex.update()/set_image() per flush instead of O(B^2) whole-atlas
## uploads during large-town loads).
class Atlas:
	var _data := PackedFloat32Array()
	var _rows := 1
	var _texture: ImageTexture = null
	## Sorted, coalesced free slot spans: Vector2i(start_slot, slot_count) with start_slot >= 1.
	var _free: Array[Vector2i] = []
	var _free_slots := 0
	var _dirty := false
	var _batch_depth := 0
	var _flush_scheduled := false
	var _uploads := 0

	func _init() -> void:
		_data = PainterMannerPieces._sentinel()

	func texture() -> ImageTexture:
		if _texture == null:
			_texture = ImageTexture.create_from_image(PainterMannerPieces._image_from(_data, _rows))
			_dirty = false
			_uploads += 1
		elif _dirty and _batch_depth == 0:
			flush()
		return _texture

	## Begins a batch of append()/release() edits; GPU upload is deferred until the outermost
	## end_batch() or an explicit flush() / texture() call. Reentrant.
	func begin_batch() -> void:
		_batch_depth += 1

	## Ends a batch; uploads once if any slots changed while batched.
	func end_batch() -> void:
		if _batch_depth > 0:
			_batch_depth -= 1
		if _batch_depth == 0 and _dirty:
			flush()

	## Uploads the atlas to the GPU at most once if dirty. Returns true when an upload occurred.
	func flush() -> bool:
		_flush_scheduled = false
		if not _dirty:
			return false
		var total_slots := _data.size() / FLOATS_PER_PIECE
		var need_rows := maxi(1, ceili(float(total_slots) / float(PIECES_PER_ROW)))
		if _texture == null:
			if need_rows > _rows:
				_rows = maxi(need_rows, _rows * 2)
			_texture = ImageTexture.create_from_image(PainterMannerPieces._image_from(_data, _rows))
		elif need_rows > _rows:
			_rows = maxi(need_rows, _rows * 2)
			_texture.set_image(PainterMannerPieces._image_from(_data, _rows))
		else:
			_texture.update(PainterMannerPieces._image_from(_data, _rows))
		_dirty = false
		_uploads += 1
		return true

	## Appends `pieces` (1-based piece entries, FLOATS_PER_PIECE floats each), reclaiming a
	## contiguous free span first when available, and returns the `piece_base` instance uniform
	## offset (`slot = piece_id + piece_base`). Defers GPU upload inside a batch or coalesces
	## unbatched calls on the same frame into one flush.
	func append(pieces: PackedFloat32Array) -> int:
		if pieces.is_empty():
			return 0
		var need := pieces.size() / FLOATS_PER_PIECE
		if need <= 0:
			return 0
		var start_slot := _claim_free(need)
		if start_slot > 0:
			var base_f := start_slot * FLOATS_PER_PIECE
			for i in need * FLOATS_PER_PIECE:
				_data[base_f + i] = pieces[i]
		else:
			start_slot = _data.size() / FLOATS_PER_PIECE
			_data.append_array(pieces)
		_dirty = true
		if _batch_depth == 0:
			_schedule_flush()
		return start_slot - 1

	## Reclaims `piece_count` slots previously returned at `piece_base` (`start_slot = piece_base + 1`)
	## into the coalesced free-list, trimming any trailing free block off `_data`. Guards against
	## duplicate or overlapping releases and returns true only when slots were actually reclaimed.
	func release(piece_base: int, piece_count: int) -> bool:
		if piece_count <= 0 or piece_base < 0:
			return false
		var start_slot := piece_base + 1
		var total_slots := _data.size() / FLOATS_PER_PIECE
		if start_slot < 1 or start_slot + piece_count > total_slots:
			return false
		var span := Vector2i(start_slot, piece_count)
		var insert_at := 0
		while insert_at < _free.size() and _free[insert_at].x < span.x:
			insert_at += 1
		# Reject overlapping or duplicate releases so `_free_slots` and live slots never alias.
		if insert_at > 0:
			var before := _free[insert_at - 1]
			if before.x + before.y > span.x:
				return false
		if insert_at < _free.size():
			var after := _free[insert_at]
			if span.x + span.y > after.x:
				return false
		_free.insert(insert_at, span)
		_free_slots += piece_count
		# Coalesce with predecessor and successor.
		if insert_at > 0:
			var prev := _free[insert_at - 1]
			if prev.x + prev.y == _free[insert_at].x:
				_free[insert_at - 1] = Vector2i(prev.x, prev.y + _free[insert_at].y)
				_free.remove_at(insert_at)
				insert_at -= 1
		if insert_at + 1 < _free.size():
			var cur := _free[insert_at]
			var nxt := _free[insert_at + 1]
			if cur.x + cur.y == nxt.x:
				_free[insert_at] = Vector2i(cur.x, cur.y + nxt.y)
				_free.remove_at(insert_at + 1)
		# Shrink tail if the last free span reaches the end of `_data`.
		if not _free.is_empty():
			var last := _free[_free.size() - 1]
			if last.x + last.y == total_slots:
				_data.resize(last.x * FLOATS_PER_PIECE)
				_free_slots -= last.y
				_free.remove_at(_free.size() - 1)
		return true

	func _claim_free(need: int) -> int:
		# Best-fit contiguous span keeps fragmentation minimal across repeated edits.
		var best_idx := -1
		var best_len := 1 << 30
		for i in _free.size():
			var span := _free[i]
			if span.y >= need and span.y < best_len:
				best_len = span.y
				best_idx = i
				if best_len == need:
					break
		if best_idx < 0:
			return -1
		var chosen := _free[best_idx]
		if chosen.y == need:
			_free.remove_at(best_idx)
		else:
			_free[best_idx] = Vector2i(chosen.x + need, chosen.y - need)
		_free_slots -= need
		return chosen.x

	func _schedule_flush() -> void:
		if _flush_scheduled:
			return
		_flush_scheduled = true
		if Engine.get_main_loop() != null:
			Callable(self, "flush").call_deferred()
		else:
			flush()

	func slot_count() -> int:
		return _data.size() / FLOATS_PER_PIECE

	func live_slot_count() -> int:
		return slot_count() - _free_slots

	func free_slot_count() -> int:
		return _free_slots

	func upload_count() -> int:
		return _uploads

	func reset_upload_count() -> void:
		_uploads = 0

	func clear() -> void:
		_data = PainterMannerPieces._sentinel()
		_rows = 1
		_free.clear()
		_free_slots = 0
		_dirty = false
		_flush_scheduled = false
		if _texture != null:
			_texture.set_image(PainterMannerPieces._image_from(_data, _rows))
			_uploads += 1
