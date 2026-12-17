class_name RoomGround
extends RefCounted
## The part of the rooms model that talks to the map's terrain document (docs/systems/rooms.md
## "Rock and cut"): where a floor's rock and its room cut live as terrain primitives, and the
## session edits that keep them true. Pure: it reads documents and returns edits; RoomEditor
## applies them through TerraEditor inside one history group, and mirror() applies them at load.
##
## Two sets of sculpt rasters (terrain kind 9), one raster per derive tile, each named by the
## plan (RoomPlan.rock_ids and cut_ids, tile index -> primitive id), so neither is ever confused
## with a folded-sculpt raster of the same kind:
## - The rock: each sample the rock's height above the floor's base. Authored: fill and the carve
##   kernels write it (RoomCarve), and a cave carved there stays carved whatever the plan does.
## - The room cut: one raster per tile the plan's holes (RoomPlan.holes: the rooms and corridors
##   grown by their walls' half thickness) reach, each sample minus the rock's height inside a
##   hole and 0 outside it. The derive adds both, so inside a hole the ground stands at the floor's
##   base and elsewhere the rock stands. Derived from the plan and the rock, never edited: moving,
##   resizing or deleting a room re-derives the cut, and the rock comes back where the room was
##   because the rock rasters never held the room.
##
## Which tiles carry a cut depends on the plan alone, so a rock edit rewrites the cut tiles it
## touches in place (replace edits, ids kept, no change to the plan record), while a plan edit
## re-derives the whole set as one splice whose new ids the plan records.
##
## The floors' paint: one paint coat (terrain kind 8) per floor of RoomPlan.floors() (a room group,
## or a corridor's piece outside every group), named by RoomPlan.floor_ids (floor index -> id),
## laying the floor's record surface on the samples inside its polygon at full weight. Derived
## from the plan in the same splice as the cut, so a floor of any surface is the Painted ground's
## own drawing of that surface (its pattern, tones, contact shadows and the pools' room paint), and
## undo, redo, a peer's ops and a load re-derive it with the cut. The coats are separate primitives
## from the author's own Paint strokes: adding or deleting a room never changes the author's
## coats, and an author's stroke painted later over a floor stays on top of it until the next plan
## edit re-lays that floor. A floor surface the document's surface table lacks is appended to it
## (mirror_change's "surfaces").

## The terrain kind both sets are stored in (the sculpt raster).
const SCULPT := RoomCarve.SCULPT
## The terrain kind the floors' paint is stored in (the paint coat).
const PAINT := TerraCore.PAINT
## A floor coat's exposure: past full cover wherever a dab reaches (MaskBrush.amount saturates).
const FLOOR_SECONDS := 60.0
## A floor coat's dab radius, in sample rows: one capsule per sample row inside the polygon,
## reaching no neighbouring row, so the paint's edge is the polygon's to within a sample.
const FLOOR_RADIUS_ROWS := 0.55
## Rock at least this high over the base keeps plants off (a cave carved to the floor does not).
const STANDING_M := 0.05
## The board's rim (map meters) the fill leaves at the base, so the ink's own edge line and
## hatching draw the map's edge; no plant grows there either.
const RIM_M := 0.5


## The derive grid of `doc` as an empty carve cache (all at the floor).
static func grid_of(doc: MapDocument) -> RoomCarve:
	var gd := TerraCore.grid_for(doc)
	return RoomCarve.for_grid(gd["size"], gd["extent"])


## The rock of `plan` as `doc`'s terrain document holds it: a cache with every rock raster the
## plan names loaded (a sample under none is at the floor). A named id that is missing, muted or
## not a raster of this grid is skipped.
static func rock_of(doc: MapDocument, plan: RoomPlan) -> RoomCarve:
	var carve := grid_of(doc)
	var terra := doc.terra as TerraDoc
	if terra == null or plan == null:
		return carve
	for t: int in plan.rock_ids:
		var p := terra.find(plan.rock_ids[t])
		if _usable(p):
			carve.load_raster(p["data"])
	return carve


## The rock's standing height above the floor's base at map point `xz`: the rock less the room
## cut, 0 inside a room or corridor (and its walls), NAN on a map without a floor.
static func standing_at(doc: MapDocument, xz: Vector2) -> float:
	var plan := doc.rooms as RoomPlan
	if plan == null:
		return NAN
	for h in plan.holes():
		if Geometry2D.is_point_in_polygon(xz, h):
			return 0.0
	return rock_of(doc, plan).height_at(xz)


## What a scatter regeneration needs to keep plants off `doc`'s rock (ScatterRegen.snapshot reads
## it on the main thread and run() hands it to off_rock() on a worker): {"holes": the plan's holes,
## "rock": the rock as a cache, "inner": the board less RIM_M}, or {} on a map without a floor.
static func scatter_keep(doc: MapDocument) -> Dictionary:
	var plan := doc.rooms as RoomPlan
	if plan == null:
		return {}
	var extent := doc.extent_m()
	return {
		"holes": plan.holes(),
		"rock": rock_of(doc, plan),
		"inner": Rect2(-extent * 0.5, extent).grow(-RIM_M),
	}


## Scatter rows `rows` (asset id -> MapDocument.scatter's flat rows) less the rows standing on rock
## (standing_at's rule over `keep`, scatter_keep()'s, at least STANDING_M high) or on the board's
## rim. Plants are cleared from rock, not hidden: the regeneration never makes them, so the document
## saves none and a room drawn later grows its own. Pure; `rows` is not changed.
static func off_rock(keep: Dictionary, rows: Dictionary) -> Dictionary:
	if keep.is_empty():
		return rows
	var holes: Array = keep["holes"]
	var boxes: Array[Rect2] = []
	for h: PackedVector2Array in holes:
		var box := Rect2(h[0], Vector2.ZERO) if not h.is_empty() else Rect2()
		for q in h:
			box = box.expand(q)
		boxes.append(box)
	var rock: RoomCarve = keep["rock"]
	var inner: Rect2 = keep["inner"]
	var stride := MapDocument.ROW_STRIDE
	var out := {}
	for asset_id: String in rows:
		var flat: PackedFloat32Array = rows[asset_id]
		var kept := PackedFloat32Array()
		for r in flat.size() / stride:
			var p := Vector2(flat[r * stride], flat[r * stride + 2])
			if inner.has_point(p) and not _on_rock(p, holes, boxes, rock):
				kept.append_array(flat.slice(r * stride, (r + 1) * stride))
		if not kept.is_empty():
			out[asset_id] = kept
	return out


static func _on_rock(p: Vector2, holes: Array, boxes: Array[Rect2], rock: RoomCarve) -> bool:
	for k in holes.size():
		if boxes[k].has_point(p) and Geometry2D.is_point_in_polygon(p, holes[k]):
			return false
	return rock.height_at(p) >= STANDING_M


## The rock rasters `carve` holds, per tile index, for every tile of the grid.
static func rock_rasters(carve: RoomCarve) -> Dictionary[int, PackedFloat32Array]:
	var out: Dictionary[int, PackedFloat32Array] = {}
	for t in carve.all_tiles():
		out[t] = carve.raster(t)
	return out


## The room cut rasters of `plan` over rock `carve`, per tile index, for every tile the plan's
## holes reach (see the header).
static func cut_rasters(plan: RoomPlan, carve: RoomCarve) -> Dictionary[int, PackedFloat32Array]:
	var out: Dictionary[int, PackedFloat32Array] = {}
	if plan == null:
		return out
	# Each hole is filled by scanlines: per sample row, the spans between the outline's crossings
	# (sorted, taken in pairs) are inside. A sample on the outline counts as inside. Every tile a
	# hole's box meets gets a raster, at 0 where no hole covers it. Measured on a map of ten rooms
	# (tests/unit/test_room_tool.gd, a held drag's step): 39 ms a step testing every sample of every
	# box with Geometry2D.is_point_in_polygon and walking each tile whole, 18 ms by spans.
	for h in plan.holes():
		var box := _sample_box(carve, h)
		for t in carve.tiles_of(box):
			if not out.has(t):
				out[t] = _zero_raster(carve, t)
		var n := h.size()
		for j in range(box.position.y, box.end.y):
			var z := carve.origin.y + j * carve.step.y
			var xs := PackedFloat32Array()
			for e in n:
				var a := h[e]
				var b := h[(e + 1) % n]
				if (a.y <= z) != (b.y <= z):
					xs.append(a.x + (z - a.y) * (b.x - a.x) / (b.y - a.y))
			xs.sort()
			for k in range(0, xs.size() - 1, 2):
				var i0 := maxi(box.position.x, ceili((xs[k] - carve.origin.x) / carve.step.x))
				var i1 := mini(box.end.x - 1, floori((xs[k + 1] - carve.origin.x) / carve.step.x))
				_cut_span(out, carve, j, i0, i1)
	return out


## The paint coats of `plan`'s floors on `carve`'s sample grid, per floor index (floors()'s order;
## a floor reaching no sample has none), each [surface slot, then one capsule dab per sample row
## inside the polygon]. `slots` maps a surface name to its slot of the surface table.
static func floor_coats(
	plan: RoomPlan, carve: RoomCarve, slots: Dictionary
) -> Dictionary[int, PackedFloat32Array]:
	var out: Dictionary[int, PackedFloat32Array] = {}
	if plan == null:
		return out
	var radius := carve.step.y * FLOOR_RADIUS_ROWS
	var floors := plan.floors()
	for k in floors.size():
		var poly: PackedVector2Array = floors[k]["polygon"]
		var surface := String(floors[k]["surface"])
		if poly.size() < 3 or not slots.has(surface):
			continue
		var data := PackedFloat32Array([float(slots[surface])])
		var box := _sample_box(carve, poly)
		var n := poly.size()
		for j in range(box.position.y, box.end.y):
			var z := carve.origin.y + j * carve.step.y
			var xs := PackedFloat32Array()
			for e in n:
				var a := poly[e]
				var b := poly[(e + 1) % n]
				if (a.y <= z) != (b.y <= z):
					xs.append(a.x + (z - a.y) * (b.x - a.x) / (b.y - a.y))
			xs.sort()
			for s in range(0, xs.size() - 1, 2):
				var i0 := maxi(box.position.x, ceili((xs[s] - carve.origin.x) / carve.step.x))
				var i1 := mini(box.end.x - 1, floori((xs[s + 1] - carve.origin.x) / carve.step.x))
				if i1 < i0:
					continue
				var x0 := carve.origin.x + i0 * carve.step.x
				var x1 := carve.origin.x + i1 * carve.step.x
				data.append_array(PackedFloat32Array([x0, z, x1, z, radius, FLOOR_SECONDS]))
		if data.size() > 1:
			out[k] = data
	return out


## The surface table `terra` needs for `plan`'s floors: its own names with every floor surface it
## lacks appended (empty when there is no room for them), and each floor surface's slot in it.
static func floor_table(terra: TerraDoc, plan: RoomPlan) -> Dictionary:
	var names := terra.surfaces.duplicate()
	var slots := {}
	if plan != null:
		for f in plan.floors():
			var surface := String(f["surface"])
			if surface == "" or slots.has(surface):
				continue
			var at := names.find(surface)
			if at < 0:
				if names.size() >= TerraDoc.MAX_SURFACES:
					continue
				names.append(surface)
				at = names.size() - 1
			slots[surface] = at
	return {"names": names, "slots": slots}


## Tile `t`'s raster header with every sample at 0.
static func _zero_raster(carve: RoomCarve, t: int) -> PackedFloat32Array:
	var data := carve.raster(t)
	var header := data.slice(0, RoomCarve.HEADER)
	data.fill(0.0)
	for k in RoomCarve.HEADER:
		data[k] = header[k]
	return data


## Sets samples `i0` to `i1` (inclusive) of row `j` in the cut rasters `out` to minus the rock.
static func _cut_span(
	out: Dictionary[int, PackedFloat32Array], carve: RoomCarve, j: int, i0: int, i1: int
) -> void:
	var i := i0
	while i <= i1:
		var t := carve.tile_index(i / RoomCarve.TILE, j / RoomCarve.TILE)
		var r := carve.tile_rect(t)
		var end := mini(i1, r.end.x - 1)
		var data: PackedFloat32Array = out[t]
		out[t] = PackedFloat32Array()
		var row := RoomCarve.HEADER + (j - r.position.y) * r.size.x - r.position.x
		for x in range(i, end + 1):
			data[row + x] = -carve.height_rel(x, j)
		out[t] = data
		i = end + 1


## The splice that makes `doc`'s terrain document hold `plan`'s rock (`carve`, or as it stands
## when null), its room cut and its floors' paint coats, with `plan` null removing all three of the
## document's current floor: {"change": the splice, or {} when the document already holds them,
## "plan": a copy of `plan` whose rock_ids, cut_ids and floor_ids name the primitives after the
## splice (null for none), "surfaces": the surface table the coats need when it differs from the
## document's (to be applied before the splice), else empty}. Primitives that already hold the
## wanted floats are kept under their ids; the rest are removed and the wanted ones inserted at the
## end of the document under new ids from next_id.
##
## With `rock_kept` (a held drag's steps: the rock cannot change under one), `carve` is the rock as
## the document already holds it: the rock rasters are neither rebuilt nor compared, only the cut
## is.
static func mirror_change(
	doc: MapDocument, plan: RoomPlan, carve: RoomCarve = null, rock_kept := false
) -> Dictionary:
	var terra := doc.terra as TerraDoc
	var old := doc.rooms as RoomPlan
	var out_plan: RoomPlan = plan.copy() if plan != null else null
	if terra == null:
		return {"change": {}, "plan": out_plan, "surfaces": PackedStringArray()}
	var want_rock: Dictionary[int, PackedFloat32Array] = {}
	var want_cut: Dictionary[int, PackedFloat32Array] = {}
	var want_floor: Dictionary[int, PackedFloat32Array] = {}
	var table := floor_table(terra, plan)
	if plan != null:
		var rock := carve if carve != null else rock_of(doc, plan)
		if not rock_kept and (carve != null or not plan.rock_ids.is_empty()):
			want_rock = rock_rasters(rock)
		want_cut = cut_rasters(plan, rock)
		want_floor = floor_coats(plan, rock, table["slots"])
	var remove: Array = []
	var insert: Array = []
	var next := terra.next_id
	var have_rock: Dictionary[int, int] = {}
	var have_cut: Dictionary[int, int] = {}
	var have_floor: Dictionary[int, int] = {}
	if old != null:
		have_rock = old.rock_ids
		have_cut = old.cut_ids
		have_floor = old.floor_ids
	var ids: Array[Dictionary] = [{}, {}, {}]
	var sets := [
		[have_rock, want_rock, SCULPT], [have_cut, want_cut, SCULPT], [have_floor, want_floor, PAINT]
	]
	if rock_kept:
		ids[0] = have_rock.duplicate()
	for s in range(1 if rock_kept else 0, sets.size()):
		var have: Dictionary[int, int] = sets[s][0]
		var want: Dictionary[int, PackedFloat32Array] = sets[s][1]
		var kind: int = sets[s][2]
		for t: int in have:
			var p := terra.find(have[t])
			if p.is_empty():
				continue
			if want.has(t) and _usable(p, kind) and p["data"] == want[t] and not ids[s].has(t):
				ids[s][t] = have[t]
			else:
				remove.append(have[t])
		var tiles := want.keys()
		tiles.sort()
		for t: int in tiles:
			if ids[s].has(t):
				continue
			insert.append({"id": next, "kind": kind, "flags": 0, "data": want[t]})
			ids[s][t] = next
			next += 1
	if out_plan != null:
		out_plan.rock_ids.assign(ids[0])
		out_plan.cut_ids.assign(ids[1])
		out_plan.floor_ids.assign(ids[2])
	var names: PackedStringArray = table["names"]
	var surfaces := names if names != terra.surfaces else PackedStringArray()
	if remove.is_empty() and insert.is_empty():
		return {"change": {}, "plan": out_plan, "surfaces": surfaces}
	var change := {
		"op": "splice",
		"remove": remove,
		"insert": insert,
		"at": terra.prims.size() - remove.size(),
		"next_id": next,
	}
	return {"change": change, "plan": out_plan, "surfaces": surfaces}


## The session edits that put rock `carve`'s tiles meeting sample rect `r` into the terrain
## document `plan` names rasters of, with the room cut over them re-derived: a replace per rock
## tile the plan names and per cut tile, each under its id. A tile the plan has no rock raster for
## is left out (a carve works on a filled floor).
static func carve_edits(plan: RoomPlan, carve: RoomCarve, r: Rect2i) -> Array:
	var out: Array = []
	var touched := carve.tiles_of(r)
	var cuts := cut_rasters(plan, carve)
	for t in touched:
		if plan.rock_ids.has(t):
			out.append({"op": "replace", "id": plan.rock_ids[t], "data": carve.raster(t)})
		if plan.cut_ids.has(t) and cuts.has(t):
			out.append({"op": "replace", "id": plan.cut_ids[t], "data": cuts[t]})
	return out


## Makes `doc`'s terrain document hold its floor's rock and room cut in place (mirror_change()'s
## splice, and the plan's ids), with no history entry: a map opened whose cut does not match its
## plan opens on the cut the next plan edit would have made. A named rock raster that is missing
## is dropped from the plan. True when it changed the document.
static func mirror(doc: MapDocument) -> bool:
	var plan := doc.rooms as RoomPlan
	var terra := doc.terra as TerraDoc
	if plan == null or terra == null:
		return false
	var m := mirror_change(doc, plan)
	var change: Dictionary = m["change"]
	if change.is_empty():
		doc.rooms = m["plan"]
		return false
	for q: Dictionary in change["insert"]:
		if TerraKinds.problem(int(q["kind"]), q["data"]) != "":
			return false
	var names: PackedStringArray = m["surfaces"]
	if not names.is_empty():
		terra.surfaces = names
	var ok := terra.splice(
		change["remove"], change["insert"], int(change["at"]), int(change["next_id"])
	)
	if ok:
		doc.rooms = m["plan"]
	return ok


## True when primitive `p` is a live primitive of `kind` (the sculpt raster by default).
static func _usable(p: Dictionary, kind := SCULPT) -> bool:
	return not p.is_empty() and int(p["kind"]) == kind and not TerraDoc.is_muted(p)


## The sample rect of `carve`'s grid that holds polygon `poly`'s bounding box.
static func _sample_box(carve: RoomCarve, poly: PackedVector2Array) -> Rect2i:
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for p in poly:
		lo = lo.min(p)
		hi = hi.max(p)
	var a := Vector2i(((lo - carve.origin) / carve.step).floor())
	var b := Vector2i(((hi - carve.origin) / carve.step).ceil())
	var r := Rect2i(a, b - a + Vector2i.ONE)
	return r.intersection(Rect2i(Vector2i.ZERO, carve.size))
