class_name TerraRig
extends RefCounted
## A map with the terrain corpus loaded through MapSourceLoader and an authoring editor over it, as
## authoring and the play side make one (test_terra_editor, test_terra_live_edits), or any flat test
## document given a terrain section (over()), the fixture of every test that sculpts, paints or
## paves: the ground tools run only on a map with a section. With the native library the map has a
## TerraSession and its bridge, whose editor is this rig's.

const CELLS := Vector2i(24, 24)
const MAX_FRAMES := 900
## How long settle waits, in seconds of wall time, for every rig to be idle.
const SETTLE_S := 20.0

var root: Node3D = null
var doc: MapDocument = null
var corpus: TerraCorpus = null
var editor: AuthoringEditor = null
var history: AuthoringHistory = null


## The corpus map under `parent` (in the tree, so the session polls), `with_section` false for the
## same flat map without its terrain section; `with_scatter` gives it an empty AuthoredScatter (the
## corpus paints no biome, so the load makes none) for a test to paint.
static func build(parent: Node, with_section := true, with_scatter := false) -> TerraRig:
	var rig := TerraRig.new()
	rig.corpus = TerraCorpus.build(CELLS)
	rig.doc = MapDocument.create_flat(CELLS, "grass", "v", 3)
	if with_section:
		rig.doc.terra = rig.corpus.terra
	rig.root = await MapSourceLoader.new(parent.get_tree()).build_async("", rig.doc)
	if with_scatter and rig.root.get_node_or_null(MapSourceLoader.SCATTER_NODE) == null:
		var scatter := AuthoredScatter.create()
		scatter.name = MapSourceLoader.SCATTER_NODE
		rig.root.add_child(scatter)
	rig._edit_under(parent)
	return rig


## Gives a flat test document a terrain section: one plane at the document's center height, derived
## in full, with the document's heights, surfaces and water (none: a plane holds no water) swapped
## for the derive's and the derived record made, so the load's check matches. The document's other
## features stay as they are. False without the native library.
static func give_section(doc: MapDocument) -> bool:
	if doc == null or doc.heights.is_empty() or not TerraCore.native_available():
		return false
	var terra := TerraDoc.new()
	var center := (doc.samples_z() / 2) * doc.samples_x() + doc.samples_x() / 2
	terra.add(TerraCore.PLANE, PackedFloat32Array([doc.heights[center], 0.0, 0.0]))
	var derive := TerraCache.derive_for(terra, doc)
	if derive == null:
		return false
	doc.heights = derive.doc_heights()
	terra.derived = TerraCache.make_record(terra, doc, derive)
	doc.terra = terra
	TerraBridge.swap_surfaces(doc, derive)
	var water := TerraBridge.water_of(derive, doc)
	if not water.has("error"):
		doc.water_bodies = water["bodies"]
		doc.pond_mask = water["pond_mask"]
		doc.water_flow = PackedByteArray()
		doc.water_flow_size = Vector2i.ZERO
	return true


## `doc` loaded as authoring loads a map under `parent` (in the tree), with an authoring editor
## over it: a document without a terrain section first gets one (give_section), so any flat test
## document becomes a map whose ground tools run on the core. Both scatter nodes exist
## (MapSourceLoader.separate_props), each with no budget cap and no grow-in, so a test's rows show
## at once. Null without the native library: a caller marks its test pending first
## (TerraCore.native_available()). Its `corpus` is null.
static func over(parent: Node, doc: MapDocument) -> TerraRig:
	if doc.terra == null and not give_section(doc):
		return null
	var rig := TerraRig.new()
	rig.doc = doc
	var loader := MapSourceLoader.new(parent.get_tree())
	loader.separate_props = true
	rig.root = await loader.build_async("", doc)
	if rig.root == null:
		return null
	for node_name in [MapSourceLoader.SCATTER_NODE, MapSourceLoader.PROPS_NODE]:
		var scatter := rig.root.get_node_or_null(NodePath(node_name)) as AuthoredScatter
		if scatter != null:
			scatter.budget = 1_000_000_000
			scatter.grow_seconds = 0.0
	rig._edit_under(parent)
	return rig


## Frees the map of every rig in `rigs` still alive and empties the list (a test's after_each).
static func free_all(rigs: Array) -> void:
	for rig: TerraRig in rigs:
		if is_instance_valid(rig.root):
			rig.root.free()
	rigs.clear()


## The map saved at `path` reopened through the real load path (MapSourceLoader.load_async) under
## `parent`, with an authoring editor over it, as an author reopening it gets; null when it does
## not load. Its `corpus` is null.
static func open(parent: Node, path: String) -> TerraRig:
	var rig := TerraRig.new()
	var loader := MapSourceLoader.new(parent.get_tree())
	rig.root = await loader.load_async("", path)
	if rig.root == null:
		return null
	rig.doc = loader.document
	rig._edit_under(parent)
	return rig


func _edit_under(parent: Node) -> void:
	parent.add_child(root)
	var scatter := root.get_node_or_null(MapSourceLoader.SCATTER_NODE) as AuthoredScatter
	if scatter != null:
		scatter.attach_document(doc)
	history = AuthoringHistory.new()
	editor = AuthoringEditor.create(doc, root, history)


func session() -> TerraSession:
	return root.get_node_or_null(TerraSession.NODE_NAME) as TerraSession


## True while anything of the map is still working: the editor's height work (the terrain's
## landings included), the session's derive, the scatter's regeneration and grow-in, and the
## structure builds in flight (a press that waited starts its build late; on 4 worker threads
## it can land after the rest).
func busy() -> bool:
	return not busy_parts().is_empty()


## The names of the parts busy() waits on that are still working (empty when idle), for a
## settle that runs out of time to say what it was waiting for.
func busy_parts() -> PackedStringArray:
	var s := session()
	var scatter := root.get_node_or_null(MapSourceLoader.SCATTER_NODE) as AuthoredScatter
	var water := root.get_node_or_null(AuthoredWater.NODE_NAME) as AuthoredWater
	var structures := AuthoredStructures.of_map(root)
	var parts := PackedStringArray()
	if editor.has_height_work():
		parts.append("height work")
	if editor.terra != null and editor.terra.water_tools.is_tracing():
		parts.append("pond trace")
	if editor.water.is_working():
		parts.append("water editor")
	if structures != null and structures.pending_count() > 0:
		parts.append("structure builds")
	if water != null and water.is_refreshing():
		parts.append("water refresh")
	if s != null and not s.is_ready():
		parts.append("derive")
	if scatter != null and scatter.is_regenerating():
		parts.append("scatter regeneration")
	if scatter != null and scatter.is_growing():
		parts.append("scatter grow-in")
	return parts


## Frames, stepping the editor (and `queue`, a peer's LiveEditCodec.Queue, which applies its ops)
## until every rig in `rigs` is idle. False, printing what was still working, past SETTLE_S of wall
## time. The bound is time, not frames: the work runs on pool workers (the water refresh, the
## derive, a pond trace), and on a loaded runner a headless frame keeps its pace while the workers
## starve (a 900-frame bound, about 6.5 s, ran out with the water refresh still working under CPU
## load, where it settles in about 500 frames on an idle machine).
static func settle(tree: SceneTree, rigs: Array, queue: LiveEditCodec.Queue = null) -> bool:
	var deadline := Time.get_ticks_msec() + int(SETTLE_S * 1000.0)
	while true:
		var busy := queue != null and not queue.is_idle()
		for rig: TerraRig in rigs:
			if queue == null or rig.editor != queue.editor:
				rig.editor.step_height_work()
			busy = busy or rig.busy()
		if queue != null:
			queue.step()
		if not busy:
			return true
		if Time.get_ticks_msec() > deadline:
			break
		await tree.process_frame
	var waiting := PackedStringArray()
	if queue != null and not queue.is_idle():
		waiting.append("the peer's queue")
	for i in rigs.size():
		var parts := (rigs[i] as TerraRig).busy_parts()
		if not parts.is_empty():
			waiting.append("rig %d: %s" % [i, ", ".join(parts)])
	print("TerraRig.settle: not settled after %.0f s: %s" % [SETTLE_S, "; ".join(waiting)])
	return false


## Every digest of the settled derive and the document's digest: {"doc", "arrays"}.
func digests() -> Dictionary:
	return {"doc": doc.terra.call("digest_for", doc), "arrays": session().digests()}


## The id of the corpus's `n`th primitive of `kind` (0 the first).
func prim_of(kind: int, n := 0) -> int:
	for p in (doc.terra as TerraDoc).prims:
		if int(p["kind"]) == kind:
			if n == 0:
				return int(p["id"])
			n -= 1
	return -1


## The scripted gesture of both tests, through `editor.terra`: add a stroke and append to it, remove
## a hill, and splice another hill out for a lower one in its place under a new id. Returns the
## gesture.
func scripted_gesture(label := "Terrain test") -> Dictionary:
	var terra := editor.terra
	var t := doc.terra as TerraDoc
	terra.begin_gesture()
	var dab := corpus.dabs([[20.0, 22.0, 3.0, 0.2, 0]])
	var id := terra.edit({"op": "add", "kind": TerraCore.STROKE, "data": dab})
	terra.edit({"op": "append", "id": id, "data": corpus.dabs([[22.0, 23.0, 3.0, 0.2, 0]])})
	terra.edit({"op": "append", "id": id, "data": corpus.dabs([[24.0, 24.0, 3.0, 0.2, 1]])})
	terra.edit({"op": "remove", "id": prim_of(TerraCore.HILL, 1)})
	var hill := prim_of(TerraCore.HILL, 2)
	var data: PackedFloat32Array = (t.find(hill)["data"] as PackedFloat32Array).duplicate()
	data[2] *= 0.5
	var lower := {"id": t.next_id, "kind": TerraCore.HILL, "flags": 0, "data": data}
	var spliced := {
		"op": "splice",
		"remove": [hill],
		"insert": [lower],
		"at": t.index_of(hill),
		"next_id": t.next_id + 1,
	}
	terra.edit(spliced)
	return terra.end_gesture(label)
