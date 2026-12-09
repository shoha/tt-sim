class_name PainterWaterPack
extends RefCounted
## The painted water field's two textures and their packing (split out of PainterWaterField, card
## river-perf). Shade spike (S1): the field's channels as two RGBAF textures over the sample grid,
## sampled per fragment (bicubic) so the shore, the depth tint and the white read smooth fields
## instead of per-vertex attributes on the 0.25 m grid. `fld_a` = (depth, energy, shore, steep) with
## the buried and dry samples' depth held at the depth floor; `fld_b` = (flow coordinate
## premultiplied by its weight, weight, foot coordinate times its weight, weight), filtered bilinear
## and divided back in the shader (WaterFieldNative.pack_textures).
##
## Bands. A follow changes a small rect of a large grid, but packing the whole grid on the worker
## (two 16-byte texels a sample, copied three times into images) was the largest part of the held
## follow's job, which the lockstep join waits for every held frame. So this object keeps the CPU
## images of the textures (the whole pack of the field as last installed), a follow's worker packs
## only the rows its change reaches (pack() with a rect: whole rows, so each buffer is one slice),
## and take() blits that band into the images before the upload. The images then equal the whole
## pack of the field, texel for texel (`verify` checks it on every band). The upload itself stays
## whole (ImageTexture has no partial update in Godot 4.7; about 0.7 ms on the 320 ft grid).

## True: a follow whose images hold a whole pack of the field's size packs a band (the game).
## False: every follow packs the whole grid, as before (the A/B).
static var bands := true
## True: every band taken is compared with the whole pack of the same field (the measuring job,
## tests); `checked` counts them and `mismatches` those that differed.
static var verify := false
static var checked := 0
static var mismatches := 0

var tex_a: ImageTexture = null
var tex_b: ImageTexture = null
var _img_a: Image = null
var _img_b: Image = null


## Whether a follow of a field of `size` may pack a band: the images hold a whole pack of that size.
func can_band(size: Vector2i) -> bool:
	return bands and _img_a != null and _img_a.get_width() == size.x and _img_a.get_height() == size.y


## Forgets the images (a rebuild, the detach): the next pack is whole.
func clear() -> void:
	_img_a = null
	_img_b = null


## The packed images of `f` (any thread): {"a", "b"} over the whole grid, or, when `rect` has area,
## over the rows it spans, with "z0" its first row.
static func pack(f: WaterField, depth_floor: float, rect := Rect2i()) -> Dictionary:
	var nx := f.size.x
	if not rect.has_area():
		var whole := WaterFieldNative.pack_textures(f, depth_floor)
		return {"a": _image(nx, f.size.y, whole.a), "b": _image(nx, f.size.y, whole.b)}
	var z0 := clampi(rect.position.y, 0, f.size.y)
	var z1 := clampi(rect.end.y, z0, f.size.y)
	var band := WaterFieldNative.pack_rows(f, depth_floor, z0, z1)
	var out := {"a": _image(nx, z1 - z0, band.a), "b": _image(nx, z1 - z0, band.b), "z0": z0}
	if verify:
		out["whole"] = pack(f, depth_floor)
	return out


static func _image(nx: int, nz: int, data: PackedFloat32Array) -> Image:
	if nz < 1:
		return null
	return Image.create_from_data(nx, nz, false, Image.FORMAT_RGBAF, data.to_byte_array())


## Takes `packed` (pack() of `f`) into the images, a band blitted into them; then, when `upload`,
## puts the textures and the grid's frame on `material`. A band without whole images to go into is
## dropped (can_band() said no first, so only a stale job brings one).
func take(packed: Dictionary, f: WaterField, material: Material, upload: bool) -> void:
	if not packed.has("z0"):
		_img_a = packed.a
		_img_b = packed.b
	elif can_band(f.size) and packed.a != null:
		var a: Image = packed.a
		var at := Vector2i(0, int(packed.z0))
		_img_a.blit_rect(a, Rect2i(Vector2i.ZERO, a.get_size()), at)
		_img_b.blit_rect(packed.b, Rect2i(Vector2i.ZERO, a.get_size()), at)
		if packed.has("whole"):
			_check(packed.whole)
	if upload and _img_a != null:
		_upload(f, material)


## The band check: the images against `whole`, the worker's whole pack of the same field (bit for
## bit, the arrival's ghosts patched in as for the band).
func _check(whole: Dictionary) -> void:
	checked += 1
	var a: Image = whole.a
	var b: Image = whole.b
	if a.get_data() != _img_a.get_data() or b.get_data() != _img_b.get_data():
		mismatches += 1


func _upload(f: WaterField, material: Material) -> void:
	if material == null or not (material is ShaderMaterial):
		return
	var sm := material as ShaderMaterial
	tex_a = fill(tex_a, _img_a)
	tex_b = fill(tex_b, _img_b)
	sm.set_shader_parameter(&"fld_a", tex_a)
	sm.set_shader_parameter(&"fld_b", tex_b)
	sm.set_shader_parameter(&"fld_origin", f.origin)
	sm.set_shader_parameter(&"fld_inv_step", Vector2.ONE / f.step)
	sm.set_shader_parameter(&"fld_dim", Vector2(f.size.x, f.size.y))


## `img` into `tex` (updated in place when the size matches, else a new texture).
static func fill(tex: ImageTexture, img: Image) -> ImageTexture:
	if tex != null and tex.get_width() == img.get_width() and tex.get_height() == img.get_height():
		tex.update(img)
		return tex
	return ImageTexture.create_from_image(img)
