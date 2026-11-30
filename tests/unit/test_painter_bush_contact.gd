extends GutTest
## PainterOcclusion's painted bushes (card painter-bush-contact): a bush's pool (its own disc
## grown a third) and seam read as a ring round it on the ground, so on an authored terrain a bush
## writes nothing into the contact field and its cast shadow grounds it; a GLB map keeps both.

const POOL := PainterOcclusion.POOL_CH
const CORE := PainterOcclusion.CORE_CH


## The painted trees' host as PainterOcclusion reads it: `trees` by key.
class FakeTrees:
	extends RefCounted
	var trees := {}


## PainterSurfaces as _add_trees reads it: trees().
class FakeSurfaces:
	extends RefCounted
	var host := FakeTrees.new()

	func trees() -> Object:
		return host


## A field 32 texels square whose first corner is at (-4, -4), with `marks` drawn into it.
func _field(host: PainterOcclusion, marks: Array) -> PackedFloat32Array:
	host.lay_out(Vector2(-4.0, -4.0), Vector2i(32, 32))
	var field := PackedFloat32Array()
	field.resize(32 * 32 * PainterOcclusion.CHANNELS)
	for mark: Array in marks:
		host._draw(field, mark)
	return field


## Channel `ch` of the texel that holds world (x, z).
func _at(host: PainterOcclusion, field: PackedFloat32Array, x: float, z: float, ch: int) -> float:
	var i := int((x - host._origin.x) / PainterOcclusion.TEXEL_M)
	var j := int((z - host._origin.y) / PainterOcclusion.TEXEL_M)
	return field[(j * host._size.x + i) * PainterOcclusion.CHANNELS + ch]


## A host whose only tree is one bush 1.6 by 1.2 m standing at (1, -1).
func _host() -> PainterOcclusion:
	var host := PainterOcclusion.new()
	var surfaces := FakeSurfaces.new()
	var box := AABB(Vector3(-0.8, 0.0, -0.6), Vector3(1.6, 1.1, 1.2))
	surfaces.host.trees[Vector3i(1, 0, 1)] = {
		"pos": Vector3(1.0, 5.0, -1.0), "d": {"aabb": box}, "bush": true
	}
	host._surfaces = surfaces
	return host


func test_a_glb_maps_bush_keeps_its_pool_and_seam() -> void:
	var host := _host()
	var marks: Array = []
	var sites: Array = []
	host._add_trees(marks, sites)
	assert_eq(marks.size(), 2, "a pool and a seam")
	assert_true(sites.is_empty())
	var field := _field(host, marks)
	assert_gt(_at(host, field, 1.0, -1.0, POOL), 0.5, "the pool under the bush")
	assert_gt(_at(host, field, 1.0, -1.0, CORE), 0.5, "the seam inside its plan")
	assert_gt(_at(host, field, 1.0, 0.0, POOL), 0.0, "the pool past its plan: its disc grown")


func test_a_bush_on_an_authored_terrain_writes_nothing_into_the_field() -> void:
	var host := _host()
	host.all_sites = true
	var marks: Array = []
	var sites: Array = []
	host._add_trees(marks, sites)
	assert_true(marks.is_empty(), "no mark in the field")
	assert_true(sites.is_empty(), "and no site: a bush has no stem to mark")
	assert_eq(host.footprints(), 1, "the bush is still counted")
	var field := _field(host, marks)
	for p: Vector2 in [Vector2(1.0, -1.0), Vector2(1.0, 0.0), Vector2(0.0, -1.0)]:
		assert_eq(_at(host, field, p.x, p.y, POOL), 0.0, "no pool at %s" % p)
		assert_eq(_at(host, field, p.x, p.y, CORE), 0.0, "no seam at %s" % p)
