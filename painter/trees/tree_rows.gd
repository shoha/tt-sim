class_name PainterTreeRows
extends RefCounted

## The painted trees' pure halves (docs/history/painter_log.md "Trees"), split from PainterTrees:
## the
## LISTING of the scatters' tree rows a sync draws (wanted(), whole or one landed cell at a time)
## and the TABLES of the drawn trees (the row map's role rows and eight
## nearest crowns, and the occluder table). Nothing here holds state; PainterTrees uploads.

## Tight crown ellipsoid shrink against raw leaf-box half-extents (trims empty box corners and
## wispy outer stroke tips so open-clearing avatars near a tree are never falsely occluded).
const OCCLUDER_CROWN_SCALE_XZ := 0.75
const OCCLUDER_CROWN_SCALE_Y := 0.80
## Trunk cylinder radius scale & bounds (meters).
const OCCLUDER_TRUNK_SCALE := 1.10
const OCCLUDER_TRUNK_MIN_R := 0.14
const OCCLUDER_TRUNK_MAX_R := 0.70


## Spatial-cell segment occlusion query over a tree or bush cell store (`cells` / `bush_cells`).
static func occluder_hit_store(
	trees: Dictionary,
	store: Dictionary,
	cell_m: float,
	pad: float,
	bush: bool,
	lf: Vector3,
	lt: Vector3,
	is_shrinking: Callable = Callable()
) -> bool:
	if store.is_empty():
		return false
	var min_x := minf(lf.x, lt.x) - pad
	var max_x := maxf(lf.x, lt.x) + pad
	var min_z := minf(lf.z, lt.z) - pad
	var max_z := maxf(lf.z, lt.z) + pad
	var c0 := Vector2i(floori(min_x / cell_m), floori(min_z / cell_m))
	var c1 := Vector2i(floori(max_x / cell_m), floori(max_z / cell_m))
	var has_shrink := is_shrinking.is_valid()
	for cx in range(c0.x, c1.x + 1):
		for cz in range(c0.y, c1.y + 1):
			var cell: Dictionary = store.get(Vector2i(cx, cz), {})
			for key: Vector3i in cell.get("keys", {}):
				var t: Dictionary = trees[key]
				if has_shrink and bool(is_shrinking.call(int(t["row"]))):
					continue
				var bval: Variant = t.get("basis")
				var basis: Basis = bval if bval is Basis else Basis.IDENTITY
				if occluder_hit_tree(t["d"], t["pos"], bush, lf, lt, basis):
					return true
	return false


## Whether local-space segment `lf -> lt` hits a drawn painted tree or bush's real volume:
## tight crown ellipsoid plus (for trees) vertical trunk cylinder, rejecting empty AABB corners
## and open air below the canopy. Supports per-instance archetype `basis` (yaw, lean, uniform
## scale). Pure.
static func occluder_hit_tree(
	d: Dictionary, pos: Vector3, bush: bool, lf: Vector3, lt: Vector3, basis: Basis = Basis.IDENTITY
) -> bool:
	var box: AABB = d.get("aabb", AABB())
	if not box.has_volume():
		return false
	var af := lf - pos
	var at := lt - pos
	if basis != Basis.IDENTITY:
		var inv_b := basis.inverse()
		af = inv_b * af
		at = inv_b * at
	if box.intersects_segment(af, at) == null:
		return false
	var has_crown := bool(d.get("has_crown", false))
	var crown_c: Vector3 = d.get("crown_c", Vector3.ZERO)
	if has_crown:
		var crown_r: Vector3 = d.get("crown_r", Vector3.ZERO)
		if crown_r.x > 0.01 and crown_r.y > 0.01 and crown_r.z > 0.01:
			var tight_r := Vector3(
				crown_r.x * OCCLUDER_CROWN_SCALE_XZ,
				crown_r.y * OCCLUDER_CROWN_SCALE_Y,
				crown_r.z * OCCLUDER_CROWN_SCALE_XZ
			)
			if _segment_hits_ellipsoid(af, at, crown_c, tight_r):
				return true
	if not bush:
		var foot: Vector3 = d.get("foot", Vector3.ZERO)
		var has_foot := foot.z > 0.0
		var trunk_r := (
			clampf(foot.z * OCCLUDER_TRUNK_SCALE, OCCLUDER_TRUNK_MIN_R, OCCLUDER_TRUNK_MAX_R)
			if has_foot
			else OCCLUDER_TRUNK_MIN_R
		)
		var trunk_x := foot.x if has_foot else 0.0
		var trunk_z := foot.y if has_foot else 0.0
		var y_min := box.position.y
		var y_max := crown_c.y if has_crown else box.end.y
		if (
			y_max > y_min
			and _segment_hits_cylinder_y(af, at, trunk_x, trunk_z, y_min, y_max, trunk_r)
		):
			return true
	return false


static func _segment_hits_ellipsoid(
	lf: Vector3, lt: Vector3, center: Vector3, radii: Vector3
) -> bool:
	var inv_r := Vector3(
		1.0 / maxf(radii.x, 0.05), 1.0 / maxf(radii.y, 0.05), 1.0 / maxf(radii.z, 0.05)
	)
	var o := (lf - center) * inv_r
	var v := (lt - lf) * inv_r
	var vv := v.length_squared()
	var t := clampf(-o.dot(v) / vv, 0.0, 1.0) if vv > 1e-8 else 0.0
	return (o + v * t).length_squared() <= 1.0


static func _segment_hits_cylinder_y(
	lf: Vector3, lt: Vector3, cx: float, cz: float, y_min: float, y_max: float, radius: float
) -> bool:
	var d := lt - lf
	var t0 := 0.0
	var t1 := 1.0
	if absf(d.y) < 1e-6:
		if lf.y < y_min or lf.y > y_max:
			return false
	else:
		var ta := (y_min - lf.y) / d.y
		var tb := (y_max - lf.y) / d.y
		t0 = maxf(0.0, minf(ta, tb))
		t1 = minf(1.0, maxf(ta, tb))
		if t0 > t1:
			return false
	var o := Vector2(lf.x - cx, lf.z - cz)
	var v := Vector2(d.x, d.z)
	var vv := v.length_squared()
	var tc := clampf(-o.dot(v) / vv, t0, t1) if vv > 1e-8 else t0
	return (o + v * tc).length_squared() <= radius * radius


## Every mapped tree row of `scatters` as key -> {"pos", "species", "asset", "cx", "seed"}, and a
## bush's also "box" (PainterTreeBush.box_of; a bush whose asset has not resolved is left out)
## (pure in the rows, the document and the resolved meshes); `glb` adds a GLB map's rows.
static func wanted(scatters: Array, doc: MapDocument, glb := {}) -> Dictionary:
	var out := PainterGlbMap.wanted(glb, doc)
	for scatter in scatters:
		# A hidden scatter (the eye view's rim in the orbit view) draws nothing, painted or not.
		if not is_instance_valid(scatter) or not scatter.visible:
			continue
		want_rows(out, drawn_by_asset(scatter), scatter, doc)
	return out


## The rows `scatter` draws in `cell` (asset id -> flat rows): an AuthoredScatter's less those it
## hides where new water stands (ScatterHide.shown_rows), else its rows.
static func drawn_rows(scatter: Node, cell: Vector2i) -> Dictionary:
	var hidden: ScatterHide = scatter.get(&"hidden") as ScatterHide
	return hidden.shown_rows(scatter, cell) if hidden != null else scatter.cell_rows(cell)


## drawn_rows() of every cell, in rows_by_asset()'s form.
static func drawn_by_asset(scatter: Node) -> Dictionary:
	var hidden: ScatterHide = scatter.get(&"hidden") as ScatterHide
	return hidden.shown_by_asset(scatter) if hidden != null else scatter.rows_by_asset()


## wanted()'s entries for the rows `by_asset` (asset id -> flat rows) of `scatter`, into `out`.
static func want_rows(
	out: Dictionary, by_asset: Dictionary, scatter: Node, doc: MapDocument
) -> void:
	var stride := MapDocument.ROW_STRIDE
	var resolved := {}
	for asset_id: String in by_asset:
		var species := PainterTreeSpecies.species_for(asset_id)
		if species == "":
			continue
		var aabb := AABB()
		if PainterTreeSpecies.is_bush(species):
			if resolved.is_empty():
				resolved = scatter.resolved_species()
			var mesh: Mesh = (resolved.get(asset_id, {}) as Dictionary).get("mesh")
			if mesh != null:
				aabb = mesh.get_aabb()
			else:
				var root_val: Variant = scatter.get(&"palette_root")
				var root := (
					str(root_val)
					if root_val is String and not str(root_val).is_empty()
					else PaletteLibrary.DEFAULT_ROOT
				)
				aabb = PainterTreeSpecies.bush_aabb(asset_id, root)
			if aabb.size == Vector3.ZERO:
				continue
		var rows: PackedFloat32Array = by_asset[asset_id]
		for i in rows.size() / stride:
			var p := Vector3(rows[i * stride], rows[i * stride + 1], rows[i * stride + 2])
			var key := PainterTreeSpecies.key_of(p)
			var scale := rows[i * stride + PainterTreeSpecies.SCALE_AT]
			out[key] = {
				"pos": p,
				"species": species,
				"asset": asset_id,
				"cx": PainterTreeSpecies.context(asset_id, scale, p, density_at(doc, p)),
				"seed": PainterTreeSpecies.seed_of(key)
			}
			if PainterTreeSpecies.is_bush(species):
				out[key]["box"] = PainterTreeBush.box_of(aabb, scale)


## The keys of the mapped rows `by_asset` (one cell of a scatter), wanted() or not (a bush whose
## asset has not resolved is listed too: listing a key nothing draws erases nothing).
static func keys_of(by_asset: Dictionary) -> Array:
	var stride := MapDocument.ROW_STRIDE
	var keys: Array = []
	for asset_id: String in by_asset:
		if PainterTreeSpecies.species_for(asset_id) == "":
			continue
		var rows: PackedFloat32Array = by_asset[asset_id]
		for i in rows.size() / stride:
			keys.append(
				PainterTreeSpecies.key_of(
					Vector3(rows[i * stride], rows[i * stride + 1], rows[i * stride + 2])
				)
			)
	return keys


## True when wanted() rows `was` and `now` (the same XZ) are one tree at two heights: the same
## species, asset, age and bush box, so the drawn tree is moved, not regrown. Pure.
static func same_tree(was: Dictionary, now: Dictionary) -> bool:
	return (
		str(was.get("species", "")) == str(now.get("species", ""))
		and str(was.get("asset", "")) == str(now.get("asset", ""))
		and is_equal_approx(
			float((was.get("cx", {}) as Dictionary).get("age", -1.0)),
			float((now.get("cx", {}) as Dictionary).get("age", -1.0))
		)
		and was.get("box") == now.get("box")
	)


## The document's biome density (0..1) at the sample nearest `p`, 0.5 without one.
static func density_at(doc: MapDocument, p: Vector3) -> float:
	if doc == null or doc.biome_density.size() != doc.sample_count():
		return 0.5
	var s := doc.world_to_sample(Vector2(p.x, p.z))
	var x := clampi(roundi(s.x), 0, doc.samples_x() - 1)
	var z := clampi(roundi(s.y), 0, doc.samples_z() - 1)
	return doc.biome_density[doc.sample_index(x, z)] / 255.0


## The row map (each tree's role rows and its eight nearest crowns within `near_m`, `map_w` floats
## a line) and the occluder table of the drawn `trees` (PainterTrees.trees) over `lines` rows:
## {"rows", "occ"}. Uses pure C++17 TTTreeTablesNative when loaded and version-matched, with exact
## GDScript fallback (tables_gdscript).
static func tables(trees: Dictionary, lines: int, map_w: int, near_m: float) -> Dictionary:
	var native := PainterTreeTablesNative.build_tables_from_trees(trees, lines, map_w, near_m)
	if not native.is_empty():
		return native
	return tables_gdscript(trees, lines, map_w, near_m)


## Pure GDScript reference implementation of tables() (also the fallback when the native library
## is absent or version-mismatched).
static func tables_gdscript(trees: Dictionary, lines: int, map_w: int, near_m: float) -> Dictionary:
	var rows := PackedFloat32Array()
	rows.resize(map_w * lines)
	rows.fill(-1.0)
	var occ := PackedFloat32Array()
	occ.resize(lines * 8)
	var grid := {}
	var conifers := {}
	for key: Vector3i in trees:
		var t: Dictionary = trees[key]
		if t["bush"]:
			# (A bush is no tree's neighboring form: the eight a tree lists stay its trees.)
			continue
		var trow: int = t["row"]
		if trow < 0 or trow >= lines:
			continue
		if PainterTreeTones.has_variants(t["species"]):
			conifers[key] = t["pos"]
		var gc := Vector2i(floori(t["pos"].x / 9.0), floori(t["pos"].z / 9.0))
		if not grid.has(gc):
			grid[gc] = []
		grid[gc].append(t)
	# Each conifer's needle variant: its seed's pick, none shared by near trees.
	var variants := PainterConiferVariants.assign(conifers)
	var rad := maxi(2, ceili(near_m / 9.0))
	for key: Vector3i in trees:
		var t: Dictionary = trees[key]
		var p: Vector3 = t["pos"]
		var row: int = t["row"]
		if row < 0 or row >= lines:
			continue
		var line := PainterTreeTones.role_rows(t["species"], int(variants.get(key, 0)))
		for r in line.size():
			rows[row * map_w + r] = float(line[r])
		var near: Array = []
		var gc := Vector2i(floori(p.x / 9.0), floori(p.z / 9.0))
		for dz in range(-rad, rad + 1):
			for dx in range(-rad, rad + 1):
				for q: Dictionary in grid.get(gc + Vector2i(dx, dz), []):
					var dist := (q["pos"] as Vector3).distance_to(p)
					if q != t and dist < near_m:
						near.append(Vector2(dist, float(q["row"])))
		near.sort_custom(
			func(a: Vector2, b: Vector2) -> bool:
				if a.x != b.x:
					return a.x < b.x
				return a.y < b.y
		)
		for k in mini(near.size(), 8):
			rows[row * map_w + 9 + k] = (near[k] as Vector2).y
		var basis_val: Variant = t.get("basis")
		var basis: Basis = basis_val if basis_val is Basis else Basis.IDENTITY
		_occluder(occ, lines, row, p, (t["d"] as Dictionary)["forms"], basis)
	return {"rows": rows, "occ": occ}


static func _occluder(
	occ: PackedFloat32Array,
	lines: int,
	row: int,
	p: Vector3,
	forms: Array,
	basis: Basis = Basis.IDENTITY
) -> void:
	var ow := row * 4
	if forms.is_empty():
		occ[ow] = p.x
		occ[ow + 1] = -50.0
		occ[ow + 2] = p.z
		occ[ow + 3] = 1.0
		for k in 3:
			occ[lines * 4 + ow + k] = 0.1
		return
	var form: Dictionary = forms[0]
	var c: Vector3 = form["c"]
	var r: Vector3 = (form["r"] as Vector3) * 0.85
	if basis != Basis.IDENTITY:
		c = basis * c
		r *= basis.x.length()
	occ[ow] = p.x + c.x
	occ[ow + 1] = p.y + c.y
	occ[ow + 2] = p.z + c.z
	occ[ow + 3] = float(form["kind"])
	occ[lines * 4 + ow] = r.x
	occ[lines * 4 + ow + 1] = r.y
	occ[lines * 4 + ow + 2] = r.z
