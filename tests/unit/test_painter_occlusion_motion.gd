extends GutTest

## PainterOcclusion's rebuild while a scatter instance moves in its own node (a grow-in, a
## shrink-out, a rock sinking away: ScatterShrink, AuthoredScatter.is_growing). Nothing asks for a
## rebuild when such a motion ends, so a rebuild that read the instances mid-motion must ask for
## the next one itself; else the dabs keep a rock's foot half under the ground until an unrelated
## change rebuilds them, and two peers that caught the motion at different moments draw different
## ground (the enet_live_edits scenario's mesh_vertices mismatch after a forest clear).

const STATE := {"sheet": "core", "mood": "summer", "elevation": 45.0}


func before_each() -> void:
	PainterSheet.clear_cache()


func test_a_rebuild_during_a_shrink_asks_for_another_and_one_after_it_does_not() -> void:
	var container := Node3D.new()
	add_child_autofree(container)
	var map := Node3D.new()
	map.name = "LevelMap"
	container.add_child(map)
	var doc := MapDocument.create_flat(Vector2i(12, 12), "grass_meadow", "test", 3)
	map.add_child(AuthoredTerrain.create(doc))
	var surfaces := PainterSurfaces.new()
	assert_true(surfaces.paint(map, STATE))
	var occlusion := surfaces.occlusion()
	var was := ScatterShrink.running
	ScatterShrink.running = 0
	occlusion.rebuild()
	assert_false(occlusion.is_queued(), "nothing moves: the rebuild asks for no other")
	ScatterShrink.running = 1
	occlusion.rebuild()
	var queued_while_moving := occlusion.is_queued()
	ScatterShrink.running = 0
	assert_true(queued_while_moving, "a shrink runs: the rebuild asks for the next one")
	occlusion.rebuild()
	assert_false(occlusion.is_queued(), "the motion ended: the last rebuild asks for no other")
	ScatterShrink.running = was
	surfaces.release()
