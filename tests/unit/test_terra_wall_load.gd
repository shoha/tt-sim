extends GutTest
## Wall pads at load (card terraform-p2-gaps, GAP-B1; docs/systems/terraform.md "Tools"): with the
## switch on, a map opens on the pads its walls want (TerraWallSync.mirror, which
## MapSourceLoader.add_terra_session runs before the session's first derive), so update equals
## build. A stone wall built live across a slope of the corpus map (TerraRig) and saved reopens
## with the live map's heights, digests and MapFingerprint; the same map saved without its pad (as
## the switch off saves a wall: no wall primitive, next_id as before it) opens on the same pad,
## with the same heights, digests and fingerprint. Saved under DIR, removed after each test.

const DIR := "user://_terraform-p2-gaps_/"
const PATH := DIR + "live.ttmap"
const BARE_PATH := DIR + "bare.ttmap"
## The wall: tangential on the north slope of the corpus's west hill (layout metres), as
## test_terra_walls lays it.
const HILL_WALL := [Vector2(10, 9), Vector2(18, 9)]

var _rigs: Array[TerraRig] = []


func before_each() -> void:
	DirAccess.make_dir_recursive_absolute(DIR)


func after_each() -> void:
	TerraCore.switch_override = null
	for rig in _rigs:
		if is_instance_valid(rig.root):
			rig.root.free()
	_rigs.clear()
	for file_name in DirAccess.get_files_at(DIR):
		DirAccess.remove_absolute(DIR + file_name)
	DirAccess.remove_absolute(DIR.trim_suffix("/"))


## The corpus map with a stone wall laid live along HILL_WALL by the Wall tool's own call, landed.
func _live() -> TerraRig:
	TerraCore.switch_override = true
	var rig := await TerraRig.build(self)
	_rigs.append(rig)
	assert_true(await TerraRig.settle(get_tree(), [rig]), "the corpus map loads")
	var a := rig.corpus.at(HILL_WALL[0].x, HILL_WALL[0].y)
	var b := rig.corpus.at(HILL_WALL[1].x, HILL_WALL[1].y)
	var id := rig.editor.walls.place(Wall.Kind.STONE, Vector3(a.x, 0.0, a.y), Vector3(b.x, 0.0, b.y))
	assert_gt(id, 0, "the wall is laid")
	assert_true(await TerraRig.settle(get_tree(), [rig]), "the pad lands")
	assert_eq(TerraWallSync.wall_prims(rig.doc.terra).size(), 1, "the wall's pad")
	return rig


func _open(path: String) -> TerraRig:
	var rig := await TerraRig.open(self, path)
	assert_not_null(rig, "%s loads" % path)
	if rig == null:
		return null
	_rigs.append(rig)
	assert_true(await TerraRig.settle(get_tree(), [rig]), "%s settles" % path)
	return rig


## Asserts `opened` is `live` again: the wall primitives, the heights, the document's digest and
## every derived digest, and the MapFingerprint.
func _assert_same(live: TerraRig, opened: TerraRig, what: String) -> void:
	assert_eq(
		TerraWallSync.wall_prims(opened.doc.terra),
		TerraWallSync.wall_prims(live.doc.terra),
		what + ": the wall primitives"
	)
	assert_eq(opened.doc.heights, live.doc.heights, what + ": the heights")
	assert_eq(opened.digests(), live.digests(), what + ": the document and every digest")
	var drift := MapFingerprint.diff(
		MapFingerprint.of(live.root, live.doc), MapFingerprint.of(opened.root, opened.doc)
	)
	assert_eq(drift, [] as Array[String], what + ": the fingerprints")


func test_a_wall_built_live_reopens_on_its_pad() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var live := await _live()
	assert_eq(MapDocumentIO.write(live.doc, PATH), OK)
	var opened := await _open(PATH)
	if opened == null:
		return
	_assert_same(live, opened, "reopened")


func test_a_wall_saved_without_its_pad_opens_on_the_live_pad() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var live := await _live()
	assert_eq(MapDocumentIO.write(live.doc, PATH), OK)
	# The same map as the switch off saves a wall: no wall primitive, next_id as before the wall.
	var read := MapDocumentIO.read(PATH)
	var bare: MapDocument = read.document
	assert_not_null(bare, "the live map reads back")
	if bare == null:
		return
	var terra := bare.terra as TerraDoc
	var pad: Dictionary = TerraWallSync.wall_prims(terra)[0]
	assert_true(terra.splice([int(pad["id"])], [], terra.prims.size(), int(pad["id"])))
	assert_eq(TerraWallSync.wall_prims(terra).size(), 0, "no pad saved")
	assert_ne(TerraWallSync.sync(bare), {}, "the wall wants its pad")
	assert_eq(MapDocumentIO.write(bare, BARE_PATH), OK)
	var opened := await _open(BARE_PATH)
	if opened == null:
		return
	assert_eq(opened.history.undo_count(), 0, "the pad is not an edit")
	_assert_same(live, opened, "opened without its pad")
	# A wall edit afterwards finds the pads in sync: no splice of its own.
	assert_eq(TerraWallSync.sync(opened.doc), {}, "in sync after the load")
