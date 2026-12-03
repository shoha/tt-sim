extends GutTest
## A held drawn river keeps its line (card live-fall-steady). While held, a drawn river keeps the
## drawn order as downstream (water_topology's hold_drawn): a mid-stroke flip, when the pen climbed
## a rise, drained the pool above a fall. At the release a river already held lands as held
## (TerraWaterLive.keeps_held): the final line's re-solve moved the carve at a fall by up to 2.35 m
## and the ground hid the fall's white for about 0.3 s. The settled derive decides the direction as
## before; the digests pin that settled output did not move.

## The drawn tributary's header floats (half width, depth, flow) before its x, z pairs.
const HEADER := 3


## The release keeps the held river (end_river sends no final line) once a held edit was sent;
## with nothing held yet the final line is sent as before.
func test_release_keeps_the_held_river() -> void:
	var live := TerraWaterLive.new()
	live._id = 3
	live._sent = PackedFloat32Array([1.0, 2.0, 3.0])
	assert_true(live.keeps_held(), "a held river lands as held")
	live._sent = PackedFloat32Array()
	assert_false(live.keeps_held(), "nothing held yet: the final line is sent")
	live._sent = PackedFloat32Array([1.0])
	live._id = -1
	assert_false(live.keeps_held(), "no held edit: the final line is sent")


## The corpus's drawn tributary, which runs off a hill's flank, drawn backwards (uphill): held, it
## keeps the drawn order; the settled derive after the release flips it as before.
func test_held_river_drawn_uphill_never_flips() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var c := TerraCorpus.build(Vector2i(TerraCorpus.CELLS, TerraCorpus.CELLS), true, true)
	var id := -1
	var data := PackedFloat32Array()
	for p: Dictionary in c.terra.prims:
		if p["kind"] == TerraCore.RIVER_DRAWN:
			id = p["id"]
			data = p["data"]
	assert_true(id >= 0, "the corpus has a drawn river")
	var rev := data.slice(0, HEADER)
	var count := (data.size() - HEADER) / 2
	for k in range(count - 1, -1, -1):
		rev.append(data[HEADER + 2 * k])
		rev.append(data[HEADER + 2 * k + 1])
	var n := c.make_derive()
	n.call("derive_full")
	n.call("set_held", true)
	n.call("set_prim", id, TerraCore.RIVER_DRAWN, rev.slice(0, rev.size() - 2))
	n.call("derive")
	var held := _trib(n)
	n.call("set_held", false)
	n.call("set_prim", id, TerraCore.RIVER_DRAWN, rev)
	n.call("derive")
	var settled := _trib(n)
	gut.p("held flipped %s, settled flipped %s" % [held.get("flipped"), settled.get("flipped")])
	assert_false(held.is_empty() or settled.is_empty(), "the tributary has records")
	assert_false(bool(held.get("flipped", true)), "held: the drawn order stays downstream")
	assert_true(bool(settled.get("flipped", false)), "settled: the river drawn uphill flips")


## The tributary's record (the second river), or {} when it has none yet.
static func _trib(n: RefCounted) -> Dictionary:
	var rivers: Array = n.call("water_records")["rivers"]
	return rivers[1] if rivers.size() > 1 else {}
