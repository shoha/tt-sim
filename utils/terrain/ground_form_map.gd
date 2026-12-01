class_name GroundFormMap
extends RefCounted

## The painted ground's LANDFORM (card look-relief): the slope of a MapDocument's heights at two
## landform scales, what painter_ground.gdshader reads the broad light and shade of a hill from (its
## sides as two masses). The shading field (GroundShadeField) carries the form at the brush's scale;
## this carries it where a hollow a bush wide or a pebble of a bump does not show.
##
## One RGBA half-float texel per about TEXEL_M metres over the same square of the map as the shading
## field (its texels' outer edges), so the shader reads both with one UV and this with ONE fetch:
##   rg  the slope (dh/dx, dh/dz) of the heights low-passed to TEXEL_M texels, read one texel either
##       side (about 12 m across): a bank, a riser, a tier's step;
##   ba  the slope of the heights low-passed to COARSE_M texels, read the same way on the fine grid:
##       a whole hill's side as one plane.
## The low passes are Image.resize's Lanczos (native), which widens its kernel by the downscale (a
## one-sample spike spreads over one coarse texel); the coarse heights come back to the fine grid by
## cubic resize. The slopes are central differences in GDScript over the small fine grid (about
## 1600 texels for a 160 m map).
##
## The coarse pass runs on the fine heights less their least-squares plane, which is added back
## after (card look-relief-polish). The resizes clamp at the map's edge, and a 45 m map has only
## four coarse texels: a plane tilted 0.02 read 0.022 in the middle but 0.002 to 0.005 at the edge
## texels, so the ground within a coarse texel of the border took a phantom swell (the soft cool and
## dark patches at the edges of an authored map, which is built on a tilt). The resizes are linear,
## so a hill's or a pond's own coarse slope is what it was; only the plane now reads its grade
## everywhere. (Carrying the heights past the edge by an odd reflection fixed the plane too, but it
## doubled a pond's slope at a near edge, and the coarse grid's new phase moved a hill's slope by up
## to half.)
##
## Pure data: form_image() is a pure function of the heights, so a worker can build it from a copy
## (job(), run()) while the main thread keeps the texture; nothing here touches the scene tree.

## The fine texel's size in metres.
const TEXEL_M := 4.0
## The coarse landform's texel in metres (whole hills).
const COARSE_M := 12.0

var _image: Image = null
var _texture: ImageTexture = null


## Builds the form of `doc`'s heights now (on this thread).
func build(doc: MapDocument) -> void:
	adopt(form_image(doc.heights, doc.samples_x(), doc.samples_z(), doc.extent_m()))


## Takes a form image made elsewhere (a worker's run()); the texture object stays the same where
## the size does, so the materials it is bound to follow.
func adopt(image: Image) -> void:
	_image = image
	if _texture == null:
		return
	if _texture.get_size() == Vector2(_image.get_size()):
		_texture.update(_image)
	else:
		_texture.set_image(_image)


## The form image the texture was last given (tests, probes); null before the first build.
func image() -> Image:
	return _image


## The form texture (RGBAH), updated in place by build() and adopt(); null before the first.
func texture() -> ImageTexture:
	if _texture == null and _image != null:
		_texture = ImageTexture.create_from_image(_image)
	return _texture


## A worker's job for `doc`: a copy of its heights (or of `heights`, the same grid's: a held
## stroke's live ones) and its sizes (the copy is the main thread's only cost, a memcpy).
static func job(doc: MapDocument, heights := PackedFloat32Array()) -> Dictionary:
	var source := heights if heights.size() == doc.heights.size() else doc.heights
	return {
		"heights": source.duplicate(),
		"w": doc.samples_x(),
		"d": doc.samples_z(),
		"ext": doc.extent_m(),
	}


## The worker's half: builds the job's form image into job["image"] (any thread; it reads only
## the job).
static func run(form_job: Dictionary) -> void:
	form_job["image"] = form_image(
		form_job["heights"], form_job["w"], form_job["d"], form_job["ext"]
	)


## The slopes of `heights` (w x d samples over `ext` metres) at the two landform scales as an
## RGBAH image of about TEXEL_M metres per texel (at least 2 x 2).
static func form_image(heights: PackedFloat32Array, w: int, d: int, ext: Vector2) -> Image:
	var fw := maxi(2, roundi(ext.x / TEXEL_M))
	var fd := maxi(2, roundi(ext.y / TEXEL_M))
	var fine := Image.create_from_data(w, d, false, Image.FORMAT_RF, heights.to_byte_array())
	fine.resize(fw, fd, Image.INTERPOLATE_LANCZOS)
	var hf := fine.get_data().to_float32_array()
	var tx := ext.x / fw
	var tz := ext.y / fd
	var hc := _coarse_heights(hf, fw, fd, ext)
	var out := PackedFloat32Array()
	out.resize(fw * fd * 4)
	for z in fd:
		var z0 := maxi(z - 1, 0)
		var z1 := mini(z + 1, fd - 1)
		var sz := 1.0 / ((z1 - z0) * tz)
		for x in fw:
			var x0 := maxi(x - 1, 0)
			var x1 := mini(x + 1, fw - 1)
			var sx := 1.0 / ((x1 - x0) * tx)
			var i := (z * fw + x) * 4
			out[i] = (hf[z * fw + x1] - hf[z * fw + x0]) * sx
			out[i + 1] = (hf[z1 * fw + x] - hf[z0 * fw + x]) * sz
			out[i + 2] = (hc[z * fw + x1] - hc[z * fw + x0]) * sx
			out[i + 3] = (hc[z1 * fw + x] - hc[z0 * fw + x]) * sz
	var img := Image.create_from_data(fw, fd, false, Image.FORMAT_RGBAF, out.to_byte_array())
	img.convert(Image.FORMAT_RGBAH)
	return img


## The fine heights `hf` (fw x fd texels over `ext` metres) low-passed to about COARSE_M, on the
## fine grid: their least-squares plane taken off, Lanczos down, cubic back up, the plane put back.
static func _coarse_heights(
	hf: PackedFloat32Array, fw: int, fd: int, ext: Vector2
) -> PackedFloat32Array:
	# The plane h = c + a u + b v over texel offsets (u, v) from the grid's middle: on a regular grid
	# the offsets are orthogonal, so each grade is its own ratio.
	var mu := (fw - 1) * 0.5
	var mv := (fd - 1) * 0.5
	var su := 0.0
	var sv := 0.0
	var suu := 0.0
	var svv := 0.0
	var sh := 0.0
	for z in fd:
		var v := z - mv
		for x in fw:
			var u := x - mu
			var h := hf[z * fw + x]
			su += u * h
			sv += v * h
			suu += u * u
			svv += v * v
			sh += h
	var a := su / suu
	var b := sv / svv
	var c := sh / (fw * fd)
	var res := PackedFloat32Array()
	res.resize(fw * fd)
	for z in fd:
		for x in fw:
			res[z * fw + x] = hf[z * fw + x] - (c + a * (x - mu) + b * (z - mv))
	var img := Image.create_from_data(fw, fd, false, Image.FORMAT_RF, res.to_byte_array())
	img.resize(
		maxi(2, roundi(ext.x / COARSE_M)), maxi(2, roundi(ext.y / COARSE_M)), Image.INTERPOLATE_LANCZOS
	)
	img.resize(fw, fd, Image.INTERPOLATE_CUBIC)
	var hc := img.get_data().to_float32_array()
	for z in fd:
		for x in fw:
			hc[z * fw + x] += c + a * (x - mu) + b * (z - mv)
	return hc
