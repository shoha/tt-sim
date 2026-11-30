class_name PainterBankMap
extends RefCounted

## Where a graded path moved the ground, for the painted ground's earth banks (card look-banks,
## round 3; docs/systems/painter.md "Earth banks"): an R8 texture on the zone map's grid (the
## document's samples), 1 over a path's grade (its tread and its shoulder: the half width plus
## SHOULDER_M, the derive's PATH_SHOULDER, and MARGIN_M more for the shading field's blur), fading
## to 0 past it. painter_ground.gdshader paints ground that would be rock as earth only where it
## reads past a half: the cut and the fill a path made, never a riser, a cliff or a gorge wall that
## a painted road merely runs beside. (Round 2 inferred the bank from its steepness and a path share
## nearby; a dirt road painted along a tier's foot defeated that, and no threshold of the steepness
## kept both the riser rock and the path's cut earth.)
##
## The paths are the terrain document's unmuted path primitives (kind 6, TerraDoc), so only the
## terrain core makes banks: with it off a drawn path is a Paint stroke and grades nothing. The mask
## follows the path's line rather than the derive's arrays (Hp - H1 is the exact cut, but no texture
## the ground reads carries it, and copying two whole arrays per landing costs more than the line):
## all the ground within the grade's reach is ground the path moved, except where it already lay at
## the path's level, which is flat and never a bank.
##
## Stamped, not measured per sample: a soft disc of the reach's radius every STAMP_M along each
## path (Image.blend_rect, native), accumulated as paint (1 - (1 - a)^n), so a long path costs about
## a millisecond. Rebuilt only when the paths or the grid change (sync()); the ground and the skirt
## share the texture.

## The derive's shoulder (terra_kind_path.cpp PATH_SHOULDER): the grade blends into the ground over
## this many metres past the half width.
const SHOULDER_M := 1.2
## Metres past the shoulder the mask still covers: the shading field is blurred, so a bank's lip
## reads steep a little beyond the ground the path moved.
const MARGIN_M := 0.4
## The width (m) of the mask's soft edge, inside its reach.
const FADE_M := 0.6
## The stamps' spacing along a path (m) and each one's paint at its middle.
const STAMP_M := 0.25
const STAMP_PAINT := 0.3
## The sun's elevations (degrees) between which the banks' warm colour comes in (bank_warm): under
## the first the dusk takes the earth's own shade (main's mauve-taupe sat in the light; the kept
## warm hue was a wine-red, the most saturated mass in frame), by the second the day's.
const WARM_FROM := 2.0
const WARM_TO := 14.0

## The texture (null while the map has no path), and the inputs it was made from.
var _texture: ImageTexture = null
var _key: Array = []


## Brings the mask up to `doc`'s paths and binds it to `materials` (the ground's and the skirt's).
func sync(doc: MapDocument, materials: Array) -> void:
	var paths := paths_of(doc.terra as TerraDoc)
	var key: Array = [doc.samples_x(), doc.samples_z(), doc.extent_m(), paths]
	if key != _key:
		_key = key
		var size := Vector2i(doc.samples_x(), doc.samples_z())
		var img := mask_image(paths, size, -doc.extent_m() * 0.5, doc.sample_step())
		if img == null:
			_texture = null
		elif _texture != null and Vector2i(_texture.get_size()) == size:
			_texture.update(img)
		else:
			_texture = ImageTexture.create_from_image(img)
	for material: ShaderMaterial in materials:
		material.set_shader_parameter(&"bank_map", _texture)
		material.set_shader_parameter(&"bank_present", _texture != null)


## The texture (tests, probes), or null.
func texture() -> ImageTexture:
	return _texture


## The floats of every unmuted path primitive of `terra` (copies: a kept reference would follow the
## document's own array), in document order; empty for none or no terrain document. Pure.
static func paths_of(terra: TerraDoc) -> Array[PackedFloat32Array]:
	var out: Array[PackedFloat32Array] = []
	if terra == null:
		return out
	for p: Dictionary in terra.prims:
		if int(p["kind"]) == TerraCore.PATH and (int(p["flags"]) & TerraDoc.MUTED) == 0:
			var data: PackedFloat32Array = p["data"]
			out.append(data.duplicate())
	return out


## The mask of `paths` (path floats: width, surface, x0, z0, ...) on a grid of `size` samples, the
## first at `origin` (map XZ) and `step` apart: an R8 image, or null for no path. Pure.
static func mask_image(
	paths: Array[PackedFloat32Array], size: Vector2i, origin: Vector2, step: Vector2
) -> Image:
	if paths.is_empty() or size.x <= 0 or size.y <= 0:
		return null
	var img := Image.create(size.x, size.y, false, Image.FORMAT_RGBA8)
	img.fill(Color.BLACK)
	var brushes := {}
	for data in paths:
		if data.size() < 6:
			continue
		var reach := data[0] * 0.5 + SHOULDER_M + MARGIN_M
		if not brushes.has(reach):
			brushes[reach] = _brush(reach, step)
		var brush: Image = brushes[reach]
		var whole := Rect2i(Vector2i.ZERO, brush.get_size())
		var half := brush.get_size() / 2
		var last := data.size() - 4
		for i in range(2, last + 1, 2):
			var a := Vector2(data[i], data[i + 1])
			var b := Vector2(data[i + 2], data[i + 3])
			var n := maxi(1, ceili(a.distance_to(b) / STAMP_M))
			# Each segment stamps its start; the line's last point is stamped once, by the last.
			for k in n + (1 if i == last else 0):
				var p := a.lerp(b, float(k) / n)
				var at := Vector2i(roundi((p.x - origin.x) / step.x), roundi((p.y - origin.y) / step.y))
				img.blend_rect(brush, whole, at - half)
	img.convert(Image.FORMAT_R8)
	return img


## The share of the banks' warm colour at a sun `elevation` (degrees): 0 at dusk, 1 by day. Pure.
static func warmth(elevation: float) -> float:
	return smoothstep(WARM_FROM, WARM_TO, elevation)


## A white disc of radius `reach` (m) on a grid `step` apart, its paint STAMP_PAINT out to FADE_M
## inside its edge and fading to none there.
static func _brush(reach: float, step: Vector2) -> Image:
	var r := Vector2i(ceili(reach / step.x), ceili(reach / step.y))
	var img := Image.create(2 * r.x + 1, 2 * r.y + 1, false, Image.FORMAT_RGBA8)
	for y in img.get_height():
		for x in img.get_width():
			var d := Vector2((x - r.x) * step.x, (y - r.y) * step.y).length()
			var a := STAMP_PAINT * (1.0 - smoothstep(reach - FADE_M, reach, d))
			img.set_pixel(x, y, Color(1.0, 1.0, 1.0, a))
	return img
