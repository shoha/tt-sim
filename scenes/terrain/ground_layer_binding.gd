class_name GroundLayerBinding
extends RefCounted

## The index ground's binding (ground layers card G3, docs/systems/authored_terrain.md): what
## AuthoredTerrain's ground material reads, kept in step with its MapDocument. Split out of
## AuthoredTerrain so that class keeps its nodes; the rules are GroundLayers' (the layer list
## and the routing table), the textures GroundLayerArrays', the shader's LAYERS section says
## how they are read.
##
## Per map it binds:
##   - the layer arrays: every surface the map uses, the base at layer 0, in a stable order
##     for the session (a surface first used mid-session appends; painting never rebinds),
##     compacted at the next build(); build() also binds the `reserve` surfaces after the map's
##     own, ahead of their first use, as many as the arrays' capacity step already holds;
##   - the routing table by biome slot (biome_rules, biome_extra, accent_params): each biome's
##     ground, cliff, scree, water bed, shore and accent layers. Row 0 is the base, which takes
##     the rules and accents of the most covered painted biome on the base surface (else the
##     palette's first biome on it), and a biome on the base surface draws as the base: the
##     slot table's rules, kept so the look is unchanged;
##   - the four index maps, the document's own bytes (biome slots and density, R8; the paint
##     entries' index and weight planes, RGBA8), replaced whole on every update: a native copy
##     of each, no per-sample GDScript;
##   - per layer its tile size and flags, and the paint index -> layer table.
## No surface or accent is dropped for want of a layer below GroundLayers.MAX_LAYERS (64); past
## it a surface falls back to the nearest by mean albedo and an accent is dropped, each with
## one warning.
##
## The broad edge (the two-scale edge's wide tint, BROAD EDGE in the shader; card G4) is one
## tint map, GroundBroadTint's: per biome slot and per painted surface a tint (mean colour and
## weight; no slot limit), the premultiplied tint per sample in a CPU mirror (tint_mirror),
## box-filtered into broad_texture, and per layer its colour and painted tint weight
## (layer_tint) for the shader to take away the pixel's own components. An edit recomputes the
## mirror over its rectangle and refilters it whole (native); a table change that recolours a
## component already drawn (a layer list compacted, a biome's ground replaced) recomputes it
## whole.

## A held Paint stroke's settled write (TerraBridge.land_held_paint, card terraform-p3-surfaces):
## the document's planes now equal what these maps, the tint and the zone maps took from
## held_surfaces during the stroke, so no ground_edited follows; only readers of the document's own
## planes have work (PainterSurfaces' path slots: it connects while it reads held_surfaces).
signal held_written

## Rows of the shader's routing table and its accent entries.
const ROWS := GroundLayers.MAX_BIOMES
const ACCENT_ENTRIES := GroundLayers.MAX_BIOMES * GroundLayers.ACCENTS_PER_BIOME
## biome_rules' ground for a row that draws as the base (row 0, a biome on the base surface).
const AS_BASE := -1
const INDEX_MAPS: PackedStringArray = [
	"biome_slots_map", "biome_density_map", "paint_index_map", "paint_weight_map"
]

var document: MapDocument = null
var material: ShaderMaterial = null
var palette_root: String = PaletteLibrary.DEFAULT_ROOT
var arrays := GroundLayerArrays.new()
## Surfaces build() binds ahead of their first use (AuthoredTerrain.fire_surfaces: a fire's op
## brings them to a map at once, on every peer, and binding them there read their textures back
## in one frame). Only those the map's own capacity step holds are bound (with_reserve), so a
## reserve never grows the arrays; GroundLayers.extend keeps them for the session.
var reserve := PackedStringArray()
## GroundLayers.extend() of the current list, GroundLayers.routing() over it, and the inputs
## both were computed from (gather_inputs()).
var table: Dictionary = {}
var routing: Dictionary = {}
var inputs: Dictionary = {}
## The broad tint (see the header): per biome slot (0: none) and per document surface its
## GroundBroadTint.component(), the CPU mirror (RGBAF, one texel per sample) and the map.
var biome_tints := PackedColorArray()
var paint_tints := PackedColorArray()
var tint_mirror: Image = null
var broad_texture: ImageTexture = null
## Microseconds the last broad refresh took, and the last update_region()'s retable (0 when none
## ran) and index maps.
var last_broad_usec: int = 0
var last_retable_usec: int = 0
var last_index_usec: int = 0

## Microseconds the last prepare_step() took.
var last_prep_usec: int = 0
## While a Paint stroke on the terrain core holds (card terraform-p3-surfaces; TerraBridge sets it
## and clears it at the stroke's settled write): the paint planes of a document rect as the derive
## has them (TerraDerive.doc_surfaces' form, an empty rect for the whole map; empty while it is
## busy), since the document's wait for that write. Followers of AuthoredTerrain.ground_edited that
## read the planes read them from here meanwhile (PainterSurfaces' zone maps). Invalid otherwise.
var held_surfaces := Callable()

var _tint_stale: bool = true
## Surfaces waiting to be bound ahead of their first use (prepare()), the first one being
## uploaded: `_prep_kinds` of its maps are in the arrays at layer `_prep_at`.
var _prep_queue := PackedStringArray()
## Built surfaces whose mean colour prepare() warms after the uploads.
var _tint_queue := PackedStringArray()
var _prep_kinds: int = 0
var _prep_at: int = -1
var _index: Dictionary = {}
var _index_images: Dictionary = {}
var _planned_biomes := PackedStringArray()
var _planned_surfaces := PackedStringArray()
var _planned_water: bool = false
var _warned: Dictionary = {}


## Binds everything for `doc` on `ground` from palette `root` from scratch (a compacted list).
func build(doc: MapDocument, ground: ShaderMaterial, root: String, water: bool) -> void:
	document = doc
	material = ground
	palette_root = root
	table = {}
	arrays = GroundLayerArrays.new()
	biome_tints = PackedColorArray()
	paint_tints = PackedColorArray()
	_index.clear()
	_warned.clear()
	_prep_queue.clear()
	_prep_kinds = 0
	retable(water)
	upload_index()
	_build_broad()
	material.set_shader_parameter("layer_grid_origin", -doc.extent_m() * 0.5)
	material.set_shader_parameter("layer_grid_step", doc.sample_step())


## True when the document's biomes, painted surfaces or water changed since the last table.
func needs_retable(water: bool) -> bool:
	return (
		document.biome_ids != _planned_biomes
		or document.surface_ids != _planned_surfaces
		or water != _planned_water
	)


## Brings the bindings up to the document after an edit of the samples in `rect` (clipped to
## the grid): the tables first when needs_retable(), then the index maps (whole) and the
## broad tint of `rect` (whole when the tables recoloured a component already drawn). True when
## the tint was rebuilt whole, so the ground may have changed outside `rect` too (a retable only
## appends layers and routes each sample as before, so nothing else draws differently).
func update_region(rect: Rect2i, water: bool) -> bool:
	var start := Time.get_ticks_usec()
	last_retable_usec = 0
	if needs_retable(water):
		retable(water)
		last_retable_usec = Time.get_ticks_usec() - start
	start = Time.get_ticks_usec()
	upload_index()
	last_index_usec = Time.get_ticks_usec() - start
	var size := Vector2i(document.samples_x(), document.samples_z())
	if _tint_stale or tint_mirror == null or tint_mirror.get_size() != size:
		_build_broad()
		return true
	if rect.has_area():
		_update_broad(rect)
	return false


## A held paint frame from the terrain core (card terraform-p3-surfaces): the paint planes of the
## samples in `rect` (clipped to the grid by the caller) as `block` (TerraDerive.doc_surfaces of
## `rect`: the rect's index rows, then its weight rows) written into the kept paint index and weight
## maps by region and uploaded, and the broad tint of `rect` from the same bytes; the document's
## planes are not read, so they may lag until the stroke's settled write, which update_region()
## then lands as before. The bindings end as update_region() over the document holding `block` at
## `rect` would leave them (test_terra_surface_law.gd). False, with nothing changed, when this
## cannot stand for update_region(): a rect off the grid, a table to re-plan (the water as last
## planned: water lands at a settled write, through update_region), a tint to rebuild whole, or maps
## not yet painted (the caller then writes the document and updates as before).
func update_paint_block(rect: Rect2i, block: PackedByteArray) -> bool:
	var size := Vector2i(document.samples_x(), document.samples_z())
	var area := rect.size.x * rect.size.y * MapDocument.SURFACE_CHANNELS
	var index: Image = _index_images.get("paint_index_map")
	var weight: Image = _index_images.get("paint_weight_map")
	if (
		not rect.has_area()
		or not Rect2i(Vector2i.ZERO, size).encloses(rect)
		or block.size() != area * 2
		or needs_retable(_planned_water)
		or not document.has_surface_entries()
		or index == null
		or weight == null
		or index.get_size() != size
		or _tint_stale
		or tint_mirror == null
		or tint_mirror.get_size() != size
	):
		return false
	var start := Time.get_ticks_usec()
	last_retable_usec = 0
	var whole := Rect2i(Vector2i.ZERO, rect.size)
	var w := rect.size.x
	var h := rect.size.y
	var fmt := Image.FORMAT_RGBA8
	var index_rows := Image.create_from_data(w, h, false, fmt, block.slice(0, area))
	var weight_rows := Image.create_from_data(w, h, false, fmt, block.slice(area))
	index.blit_rect(index_rows, whole, rect.position)
	weight.blit_rect(weight_rows, whole, rect.position)
	(_index["paint_index_map"] as ImageTexture).update(index)
	(_index["paint_weight_map"] as ImageTexture).update(weight)
	material.set_shader_parameter("paint_present", 1)
	last_index_usec = Time.get_ticks_usec() - start
	start = Time.get_ticks_usec()
	var plane := GroundBroadTint.tint_plane(document, biome_tints, paint_tints, rect, block)
	var region := GroundBroadTint.plane_image(rect.size, plane)
	tint_mirror.blit_rect(region, whole, rect.position)
	broad_texture.update(GroundBroadTint.broad_image(tint_mirror))
	last_broad_usec = Time.get_ticks_usec() - start
	return true


## The tight rect inside `rect` whose planes `block` (update_paint_block's form) differ from the
## kept paint maps, or an empty rect when none do: a derive's changed rect is whole tiles (a coat's
## first frame re-ran tiles it left equal, 12 ms of tint and 38 ms of zone maps over them), so a
## held frame lands only the samples that moved. `rect` itself when the maps are not kept.
func paint_changed(rect: Rect2i, block: PackedByteArray) -> Rect2i:
	var index: Image = _index_images.get("paint_index_map")
	var weight: Image = _index_images.get("paint_weight_map")
	if index == null or weight == null or not Rect2i(Vector2i.ZERO, index.get_size()).encloses(rect):
		return rect
	var kept := index.get_region(rect).get_data() + weight.get_region(rect).get_data()
	if kept == block:
		return Rect2i()
	var row := rect.size.x * MapDocument.SURFACE_CHANNELS
	var area := row * rect.size.y
	var lo := row
	var hi := -1
	var z0 := -1
	var z1 := -1
	for z in rect.size.y:
		for at in [z * row, area + z * row]:
			if block.slice(at, at + row) == kept.slice(at, at + row):
				continue
			var first := 0
			while block[at + first] == kept[at + first]:
				first += 1
			var last := row - 1
			while block[at + last] == kept[at + last]:
				last -= 1
			lo = mini(lo, first)
			hi = maxi(hi, last)
			z0 = z if z0 < 0 else z0
			z1 = z
	@warning_ignore("integer_division")
	var x0 := lo / MapDocument.SURFACE_CHANNELS
	@warning_ignore("integer_division")
	var x1 := hi / MapDocument.SURFACE_CHANNELS + 1
	return Rect2i(rect.position.x + x0, rect.position.y + z0, x1 - x0, z1 - z0 + 1)


## Recomputes the layer list (appending to the bound one), the routing table and the broad
## tints, and binds them. Returns true when the arrays were created anew.
func retable(water: bool) -> bool:
	inputs = gather_inputs(document, palette_root, water)
	var surfaces := PaletteLibrary.surfaces(palette_root)
	var root := palette_root
	var role_of := func(surface: String) -> String:
		return String(surfaces.get(surface, {}).get("role", "ground"))
	var color_of := func(surface: String) -> Variant:
		return GroundPalette.surface_mean_albedo(surface, root)
	var previous: PackedStringArray = table.get("layers", PackedStringArray())
	table = GroundLayers.extend(previous, GroundLayers.wanted(inputs), role_of, color_of)
	if previous.is_empty():
		table = with_reserve(table, reserve)
	_warn_overflow()
	routing = GroundLayers.routing(inputs, table)
	var layer_names: PackedStringArray = table.layers
	var recreated := arrays.sync(layer_names, palette_root)
	if recreated:
		arrays.bind(material)
	var flags := GroundLayers.layer_flags(layer_names, role_of)
	flags.resize(GroundLayers.MAX_LAYERS)
	material.set_shader_parameter("layer_flags", flags)
	var tile_of := func(surface: String) -> Variant: return surfaces.get(surface, {}).get("tile_m")
	material.set_shader_parameter("layer_tile_m", padded_tiles(layer_names, tile_of))
	material.set_shader_parameter(
		"paint_layer",
		GroundLayers.painted_layers(table, inputs.get("painted", PackedStringArray()))
	)
	var tables := shader_tables(
		routing, inputs.get("as_base", PackedByteArray()), document.map_seed
	)
	for uniform in tables:
		material.set_shader_parameter(uniform, tables[uniform])
	material.set_shader_parameter("accent_noise", GroundAccents.noise_texture())
	GroundAccents.bind_edge(material, document.extent_m() * 0.5)
	_plan_tints(role_of)
	_planned_biomes = document.biome_ids.duplicate()
	_planned_surfaces = document.surface_ids.duplicate()
	_planned_water = water
	return recreated


## The palette surface of each layer, in layer order (the base first).
func layers() -> PackedStringArray:
	return table.get("layers", PackedStringArray())


## Queues palette surfaces an edit is about to bring (a picked Paint tile, biome, Water tool or
## Dress kit) to be bound ahead of their first use, one map per prepare_step(): the edit's
## retable then finds their layers in place and sets only uniforms, where it read four images
## and uploaded them in its own frame (19 ms per surface, perfaudit authfirst). A prepared layer
## is appended like a `reserve` one: nothing routes to it until the document uses the surface,
## so the ground draws exactly as before, and the next build() compacts it away if unused.
## Surfaces already bound, unavailable, or past the arrays' capacity step are left to the edit.
##
## A built surface's mean colour (GroundBroadTint.mean_color: a read back of its albedo, about
## 10 ms at 1024) is warmed the same way, one a step once the uploads are done (card
## painter-path-first): the first dab's retable reads it for the broad tint's table in its frame.
func prepare(surfaces: PackedStringArray) -> void:
	var bound := layers()
	var library := PaletteLibrary.surfaces(palette_root)
	for surface in surfaces:
		if surface == "" or not GroundPalette.surface_available(surface, palette_root):
			continue
		if not (surface in bound or surface in _prep_queue):
			_prep_queue.append(surface)
		var built := String(library.get(surface, {}).get("role", "")) == "built"
		if built and not surface in _tint_queue:
			_tint_queue.append(surface)


## True while prepare() has surfaces left to upload or colours left to warm.
func is_preparing() -> bool:
	return not _prep_queue.is_empty() or not _tint_queue.is_empty()


## Uploads one map of the first queued surface (see prepare()); binds the surface once its last
## map is in. Returns is_preparing() after the step.
func prepare_step() -> bool:
	var started := Time.get_ticks_usec()
	var bound := layers()
	while not _prep_queue.is_empty() and _prep_queue[0] in bound:
		_prep_queue.remove_at(0)
		_prep_kinds = 0
	if _prep_queue.is_empty() and not _tint_queue.is_empty():
		GroundBroadTint.mean_color(_tint_queue[0], palette_root)
		_tint_queue.remove_at(0)
		last_prep_usec = Time.get_ticks_usec() - started
		return is_preparing()
	if _prep_queue.is_empty() or material == null:
		return false
	if overflowed() or arrays.layers != bound or bound.size() >= arrays.capacity:
		# No room below the capacity step (the edit recreates the arrays) or a list the arrays do
		# not hold: the edit binds these as it always did.
		_prep_queue.clear()
		_prep_kinds = 0
		return false
	if _prep_at != bound.size():
		# A retable appended layers since the uploads began: they took this slot.
		_prep_at = bound.size()
		_prep_kinds = 0
	var surface := _prep_queue[0]
	if not arrays.upload_ahead(surface, GroundLayerArrays.KINDS[_prep_kinds], palette_root):
		_prep_queue.remove_at(0)
		_prep_kinds = 0
	else:
		_prep_kinds += 1
		if _prep_kinds == GroundLayerArrays.KINDS.size():
			arrays.adopt(surface)
			var names := bound.duplicate()
			names.append(surface)
			table["layers"] = names
			_prep_queue.remove_at(0)
			_prep_kinds = 0
	last_prep_usec = Time.get_ticks_usec() - started
	return is_preparing()


## The palette surfaces build() binds as layers for `doc` from palette `root` with `water` and
## the `reserved` surfaces, in layer order, reading no texture: what a load bakes ahead
## (AuthoredTerrain.layer_surfaces, SurfaceStore.prebake). Past MAX_LAYERS the fallbacks are
## picked without mean colours (those read the albedo), so a plan there may differ from build's.
static func planned_layers(
	doc: MapDocument, root: String, water: bool, reserved: PackedStringArray
) -> PackedStringArray:
	var surfaces := PaletteLibrary.surfaces(root)
	var role_of := func(surface: String) -> String:
		return String(surfaces.get(surface, {}).get("role", "ground"))
	var no_color := func(_surface: String) -> Variant: return null
	var wanted := GroundLayers.wanted(gather_inputs(doc, root, water))
	var planned := GroundLayers.extend(PackedStringArray(), wanted, role_of, no_color)
	return with_reserve(planned, reserved).get("layers", PackedStringArray())


## `from_table` (GroundLayers.extend) with the surfaces of `reserved` it lacks appended, as many
## as its capacity step (GroundLayers.capacity) still holds, so the arrays keep their size. Pure.
static func with_reserve(from_table: Dictionary, reserved: PackedStringArray) -> Dictionary:
	var names: PackedStringArray = from_table.get("layers", PackedStringArray()).duplicate()
	var fallbacks: Dictionary = from_table.get("fallbacks", {})
	var room := GroundLayers.capacity(maxi(names.size(), 1)) - names.size()
	for surface in reserved:
		if room <= 0:
			break
		if surface == "" or surface in names or fallbacks.has(surface):
			continue
		names.append(surface)
		room -= 1
	var out := from_table.duplicate()
	out["layers"] = names
	return out


## The layer drawing `surface` (its fallback's past MAX_LAYERS), or -1.
func layer_of(surface: String) -> int:
	return GroundLayers.layer_of(table, surface)


## The layer document surface index `index` draws as, or -1.
func painted_layer(index: int) -> int:
	var painted: PackedStringArray = inputs.get("painted", PackedStringArray())
	return layer_of(painted[index]) if index >= 0 and index < painted.size() else -1


## True when a surface fell back or an accent was dropped (past MAX_LAYERS).
func overflowed() -> bool:
	return (
		not (table.get("fallbacks", {}) as Dictionary).is_empty()
		or not ((table.get("dropped", PackedStringArray()) as PackedStringArray).is_empty())
	)


## Replaces the four index maps with the document's current bytes (see the header).
func upload_index() -> void:
	var size := Vector2i(document.samples_x(), document.samples_z())
	var count := size.x * size.y
	var slots := document.biome_slots
	var density := document.biome_density
	var biomes := slots.size() == count and density.size() == count
	if not biomes:
		slots = _zeros(count)
		density = slots
	_set_map("biome_slots_map", size, Image.FORMAT_R8, slots)
	_set_map("biome_density_map", size, Image.FORMAT_R8, density)
	var painted := document.has_surface_entries()
	var index_plane := document.surface_plane(MapDocument.SURFACE_INDEX_PLANE)
	var weight_plane := document.surface_plane(MapDocument.SURFACE_WEIGHT_PLANE)
	if not painted:
		index_plane = _zeros(count * MapDocument.SURFACE_CHANNELS)
		weight_plane = index_plane
	_set_map("paint_index_map", size, Image.FORMAT_RGBA8, index_plane)
	_set_map("paint_weight_map", size, Image.FORMAT_RGBA8, weight_plane)
	var any_biome := biomes and not document.biome_ids.is_empty() and slots.count(0) != count
	material.set_shader_parameter("biome_present", 1 if any_biome else 0)
	material.set_shader_parameter("paint_present", 1 if painted else 0)


## The index map behind `uniform` (one of INDEX_MAPS), or null. Do not modify.
func index_texture(uniform: String) -> ImageTexture:
	return _index.get(uniform)


## The image last uploaded to index map `uniform` (headless runs cannot read a texture's
## updates back), or null. Do not modify.
func index_image(uniform: String) -> Image:
	return _index_images.get(uniform)


## The routing table as the shader's uniforms: "biome_rules" and "biome_extra" (ROWS ivec4s
## each, flattened: (ground, cliff, scree, bed) and (shore, accent layers 0-2), -1 for none,
## AS_BASE as the ground of row 0 and of a biome flagged in `as_base`), "accent_params"
## (ACCENT_ENTRIES Vector4s, GroundAccents.row_params per row) and "accent_present". Pure.
static func shader_tables(
	the_routing: Dictionary, as_base: PackedByteArray, map_seed: int
) -> Dictionary:
	var rules := PackedInt32Array()
	rules.resize(ROWS * 4)
	rules.fill(-1)
	var extra := rules.duplicate()
	var params := PackedVector4Array()
	params.resize(ACCENT_ENTRIES)
	var present := 0
	var ground: PackedInt32Array = the_routing.get("ground", PackedInt32Array())
	var entries: Array = the_routing.get("accent_entries", [])
	for row in mini(ground.size(), ROWS):
		var drawn_as_base := row == 0 or (row - 1 < as_base.size() and as_base[row - 1] != 0)
		rules[row * 4] = AS_BASE if drawn_as_base else ground[row]
		rules[row * 4 + 1] = (the_routing.cliff as PackedInt32Array)[row]
		rules[row * 4 + 2] = (the_routing.scree as PackedInt32Array)[row]
		rules[row * 4 + 3] = (the_routing.bed as PackedInt32Array)[row]
		extra[row * 4] = (the_routing.shore as PackedInt32Array)[row]
		var row_entries: Array = entries[row] if row < entries.size() else []
		var row_params := GroundAccents.row_params(row_entries, map_seed)
		for i in row_params.size():
			extra[row * 4 + 1 + i] = int(row_entries[i].layer)
			params[row * GroundLayers.ACCENTS_PER_BIOME + i] = row_params[i]
			present = 1
	return {
		"biome_rules": rules,
		"biome_extra": extra,
		"accent_params": params,
		"accent_present": present,
	}


## Per-layer tile sizes for `layer_names` padded to MAX_LAYERS (GroundLayers.layer_tiles).
static func padded_tiles(
	layer_names: PackedStringArray, tile_of: Callable
) -> PackedFloat32Array:
	var tiles := GroundLayers.layer_tiles(layer_names, tile_of)
	var size := tiles.size()
	tiles.resize(GroundLayers.MAX_LAYERS)
	for j in range(size, tiles.size()):
		tiles[j] = GroundLayers.DEFAULT_TILE_M
	return tiles


## The broad tints for `grounds` (per document biome its ground, "" for none or one drawn as
## the base) and `painted` (per document surface, "" for one not drawable): {"biome" (by biome
## slot, slot 0 untinted), "paint" (by document surface; only role built tints, at
## GroundBroadTint.TRAMPLE_WEIGHT)} as GroundBroadTint.component() Colors, and "layer"
## (MAX_LAYERS Vector4s: per layer drawing a tinted surface its colour, and as w its painted
## tint weight). `layer_of` maps a surface to its layer, `color_of` to its mean colour. Pure.
static func tint_tables(
	grounds: PackedStringArray,
	painted: PackedStringArray,
	role_of: Callable,
	layer_of_surface: Callable,
	color_of: Callable
) -> Dictionary:
	var biomes := PackedColorArray([Color(0, 0, 0, 0)])
	var paints := PackedColorArray()
	var per_layer := PackedVector4Array()
	per_layer.resize(GroundLayers.MAX_LAYERS)
	for surface in grounds:
		var tint := GroundBroadTint.component(surface, 1.0, color_of)
		biomes.append(tint)
		var layer: int = layer_of_surface.call(surface) if surface != "" else -1
		if layer >= 0 and layer < per_layer.size():
			per_layer[layer] = Vector4(tint.r, tint.g, tint.b, per_layer[layer].w)
	for surface in painted:
		var built := surface != "" and String(role_of.call(surface)) == "built"
		var weight := GroundBroadTint.TRAMPLE_WEIGHT if built else 0.0
		var tint := GroundBroadTint.component(surface, weight, color_of)
		paints.append(tint)
		var layer: int = layer_of_surface.call(surface) if built else -1
		if layer >= 0 and layer < per_layer.size():
			per_layer[layer] = Vector4(tint.r, tint.g, tint.b, weight)
	return {"biome": biomes, "paint": paints, "layer": per_layer}


## The GroundLayers inputs for `doc` (see GroundLayers.wanted), surfaces the palette at `root`
## cannot draw left out, plus "as_base": per document biome 1 when it draws as the base (its
## ground is the base surface or missing; its own rules and accents are then blanked, the base
## row carries them as the slot table did). `biome_ids`, when given, stands for the document's
## biome list (AuthoredTerrain.prepare_biome: the list after a biome's first dab; a biome past
## the document's own has no coverage yet).
static func gather_inputs(
	doc: MapDocument, root: String, water: bool, biome_ids := PackedStringArray()
) -> Dictionary:
	var ids := biome_ids if not biome_ids.is_empty() else doc.biome_ids
	var available := func(surface: String) -> bool:
		return surface != "" and GroundPalette.surface_available(surface, root)
	var pick := func(biome: Dictionary, key: String) -> String:
		var surface: String = biome.get(key, "")
		return surface if available.call(surface) else ""
	var grounds := PackedStringArray()
	var cliffs := PackedStringArray()
	var screes := PackedStringArray()
	var beds := PackedStringArray()
	var shores := PackedStringArray()
	var accents: Array = []
	for biome_id in ids.slice(0, GroundLayers.MAX_BIOMES - 1):
		var biome := PaletteLibrary.biome(biome_id, root)
		grounds.append(pick.call(biome, "ground_surface"))
		cliffs.append(pick.call(biome, "cliff_surface"))
		screes.append(pick.call(biome, "scree_surface"))
		beds.append(pick.call(biome, "water_bed_surface"))
		shores.append(pick.call(biome, "shore_surface"))
		accents.append(GroundAccents.drawable(biome.get("ground_accents", []), available))
	var base := doc.base_surface
	# The coverage (a walk over every sample: about 20 ms on a 320 ft map) decides only between
	# two or more biomes on the base surface, so it is counted only then.
	var base_grounds: Array[int] = []
	for b in grounds.size():
		if grounds[b] == base:
			base_grounds.append(b)
	var base_biome := base_grounds[0] if not base_grounds.is_empty() else -1
	if base_grounds.size() > 1:
		var coverage := GroundLayerTable.biome_coverage(
			doc.biome_slots, doc.biome_density, grounds.size()
		)
		for b in base_grounds:
			if coverage[b] > coverage[base_biome]:
				base_biome = b
	var base_rules := PackedStringArray()
	var base_accents: Array = []
	if base_biome >= 0:
		var b := base_biome
		base_rules = PackedStringArray([cliffs[b], screes[b], beds[b], shores[b]])
		base_accents = accents[b]
	else:
		base_rules = GroundPalette.base_rule_surfaces(base, root)
		base_rules.append_array(GroundPalette.base_water_surfaces(base, root))
		for i in base_rules.size():
			if not available.call(base_rules[i]):
				base_rules[i] = ""
		base_accents = GroundAccents.drawable(GroundAccents.base_accents(base, root), available)
	var as_base := PackedByteArray()
	for b in grounds.size():
		var on_base := grounds[b] == "" or grounds[b] == base
		as_base.append(1 if on_base else 0)
		if on_base:
			grounds[b] = ""
			cliffs[b] = ""
			screes[b] = ""
			beds[b] = ""
			shores[b] = ""
			accents[b] = []
	var painted := PackedStringArray()
	for surface in doc.surface_ids:
		painted.append(surface if available.call(surface) else "")
	return {
		"base": base,
		"painted": painted,
		"biome_ground": grounds,
		"biome_cliff": cliffs,
		"biome_scree": screes,
		"biome_bed": beds,
		"biome_shore": shores,
		"water": water,
		"base_rules": base_rules,
		"biome_accents": accents,
		"base_accents": base_accents,
		"as_base": as_base,
	}


func _warn_overflow() -> void:
	var fallbacks: Dictionary = table.get("fallbacks", {})
	for surface in fallbacks:
		if not _warned.has(surface):
			_warned[surface] = true
			push_warning(
				(
					"AuthoredTerrain: more than %d ground layer surfaces; '%s' is drawn as '%s'"
					% [GroundLayers.MAX_LAYERS, surface, fallbacks[surface]]
				)
			)
	for surface in table.get("dropped", PackedStringArray()):
		if not _warned.has("accent:" + surface):
			_warned["accent:" + surface] = true
			push_warning("AuthoredTerrain: ground accent '%s' did not fit the layers" % surface)


func _set_map(uniform: String, size: Vector2i, format: Image.Format, data: PackedByteArray) -> void:
	var image := Image.create_from_data(size.x, size.y, false, format, data)
	_index_images[uniform] = image
	var texture: ImageTexture = _index.get(uniform)
	if texture != null and Vector2i(texture.get_size()) == size and texture.get_format() == format:
		texture.update(image)
		return
	texture = ImageTexture.create_from_image(image)
	_index[uniform] = texture
	material.set_shader_parameter(uniform, texture)


static func _zeros(count: int) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(count)
	return out


## Recomputes the broad tints and binds them; marks the mirror stale when a component already
## drawn changed colour or weight (see the header).
func _plan_tints(role_of: Callable) -> void:
	var drawn := layers()
	var root := palette_root
	var layer_of_surface := func(surface: String) -> int: return layer_of(surface)
	var color_of := func(surface: String) -> Color:
		var layer := layer_of(surface)
		return GroundBroadTint.mean_color(drawn[layer] if layer >= 0 else surface, root)
	var tables := tint_tables(
		inputs.get("biome_ground", PackedStringArray()),
		inputs.get("painted", PackedStringArray()),
		role_of,
		layer_of_surface,
		color_of
	)
	var biomes: PackedColorArray = tables.biome
	var paints: PackedColorArray = tables.paint
	# A painted surface list that only lost trailing slots (MapDocument.trim_unused_surfaces: no
	# sample weighs them) leaves every drawn tint as it was, so the mirror stays: clearing a map's
	# last dressing rebuilt it whole for nothing, about 70 ms on a 300 ft map (hitches3).
	var kept := mini(paints.size(), paint_tints.size())
	if (
		biomes.slice(0, biome_tints.size()) != biome_tints
		or paints.slice(0, kept) != paint_tints.slice(0, kept)
	):
		_tint_stale = true
	biome_tints = biomes
	paint_tints = paints
	var present := 0
	for tint in biomes + paints:
		if tint.a > 0.0:
			present = 1
	material.set_shader_parameter("layer_tint", tables.layer)
	material.set_shader_parameter("broad_present", present)


func _build_broad() -> void:
	var start := Time.get_ticks_usec()
	var size := Vector2i(document.samples_x(), document.samples_z())
	var plane := GroundBroadTint.tint_plane(
		document, biome_tints, paint_tints, Rect2i(Vector2i.ZERO, size)
	)
	tint_mirror = GroundBroadTint.plane_image(size, plane)
	broad_texture = ImageTexture.create_from_image(GroundBroadTint.broad_image(tint_mirror))
	material.set_shader_parameter("broad_tint_map", broad_texture)
	_tint_stale = false
	last_broad_usec = Time.get_ticks_usec() - start


func _update_broad(rect: Rect2i) -> void:
	var start := Time.get_ticks_usec()
	var plane := GroundBroadTint.tint_plane(document, biome_tints, paint_tints, rect)
	var region := GroundBroadTint.plane_image(rect.size, plane)
	tint_mirror.blit_rect(region, Rect2i(Vector2i.ZERO, rect.size), rect.position)
	broad_texture.update(GroundBroadTint.broad_image(tint_mirror))
	last_broad_usec = Time.get_ticks_usec() - start
