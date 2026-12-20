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
class Atlas:
	var _data := PackedFloat32Array()
	var _rows := 1
	var _texture: ImageTexture = null

	func _init() -> void:
		_data = PainterMannerPieces._sentinel()

	func texture() -> ImageTexture:
		if _texture == null:
			_texture = ImageTexture.create_from_image(PainterMannerPieces._image_from(_data, _rows))
		return _texture

	## Appends `pieces` (1-based piece entries, FLOATS_PER_PIECE floats each) and returns the
	## `piece_base` instance uniform offset (`slot = piece_id + piece_base`).
	func append(pieces: PackedFloat32Array) -> int:
		if pieces.is_empty():
			return 0
		var next_slot := _data.size() / FLOATS_PER_PIECE
		_data.append_array(pieces)
		var total_slots := _data.size() / FLOATS_PER_PIECE
		var need_rows := maxi(1, ceili(float(total_slots) / float(PIECES_PER_ROW)))
		var tex := texture()
		if need_rows > _rows:
			_rows = maxi(need_rows, _rows * 2)
			tex.set_image(PainterMannerPieces._image_from(_data, _rows))
		else:
			tex.update(PainterMannerPieces._image_from(_data, _rows))
		return next_slot - 1

	func slot_count() -> int:
		return _data.size() / FLOATS_PER_PIECE

	func clear() -> void:
		_data = PainterMannerPieces._sentinel()
		_rows = 1
		if _texture != null:
			_texture.set_image(PainterMannerPieces._image_from(_data, _rows))
