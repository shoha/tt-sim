class_name GroundFormMap
extends RefCounted

## The painted ground's LANDFORM (card look-relief): a MapDocument's heights low-passed to one
## texel per about TEXEL_M metres, what painter_ground.gdshader reads the broad light and shade of a
## hill from (its sides as two masses, and at a low sun the hill's cast shade across a valley). The
## shading field (GroundShadeField) carries the form at the brush's scale; this carries it at the
## landform's, where a hollow a bush wide or a pebble of a bump does not show.
##
## One half-float texel (r: height, metres) over the same square of the map as the shading field
## (its texels' outer edges), so the shader reads both with one UV. The low pass is Image.resize's
## Lanczos, which widens its kernel by the downscale (a one-sample spike spreads over one coarse
## texel): native, about 2.2 ms for the largest grid (641 x 641 samples, measured 2026-11-30).
## Pure data: the texture is made on first use, and nothing here touches the scene tree.

## The texel's size in metres.
const TEXEL_M := 4.0

var _image: Image = null
var _texture: ImageTexture = null


## Builds the form of `doc`'s heights.
func build(doc: MapDocument) -> void:
	_image = form_image(doc)
	if _texture == null:
		return
	if _texture.get_size() == Vector2(_image.get_size()):
		_texture.update(_image)
	else:
		_texture.set_image(_image)


## The form texture (RH), updated in place by build(); null before the first build.
func texture() -> ImageTexture:
	if _texture == null and _image != null:
		_texture = ImageTexture.create_from_image(_image)
	return _texture


## The low-passed heights of `doc` as an RH image of about TEXEL_M metres per texel (at least
## 2 x 2).
static func form_image(doc: MapDocument) -> Image:
	var w := doc.samples_x()
	var d := doc.samples_z()
	var ext := doc.extent_m()
	var img := Image.create_from_data(w, d, false, Image.FORMAT_RF, doc.heights.to_byte_array())
	img.resize(
		maxi(2, roundi(ext.x / TEXEL_M)), maxi(2, roundi(ext.y / TEXEL_M)), Image.INTERPOLATE_LANCZOS
	)
	img.convert(Image.FORMAT_RH)
	return img
