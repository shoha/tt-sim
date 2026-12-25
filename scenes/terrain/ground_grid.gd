class_name GroundGrid
extends Node3D

## The authored ground drawn as a displaced grid (docs/systems/authored_terrain.md "Current
## path"). On a map with a terrain
## section and a terraforming session, AuthoredTerrain draws its ground with this node
## instead of CPU-built chunk meshes (AuthoredTerrain.use_grid): one static grid mesh per derive
## tile (128 x 128 derive samples, a vertex at every second one, the document's resolution), whose
## UV holds each vertex's global derive sample. The vertex shader (shaders/ground_grid.gdshaderinc,
## in the Classic ground's include, the painted ground's body and the back-face caster) moves each
## vertex to its height and normal from the derive's tiles, held in Texture2DArrays with a
## layer per tile: the heights (TerraDerive.tile_bytes kind 4, 130 x 130 RGBAF: H2, then the level
## of the water that carved the sample and the ground before the carve, which the painted ground's
## gorge walls read) and the rule fields the chunks carried in UV2 (kind 5,
## 66 x 66 RGF on the document grid), plus tiled SHD (kind 8) and ZN/ZC/Z2 (kinds 9-11).
##
## A landing (TerraBridge.heights_only: a held frame or a settle) re-uploads only the layers of the
## tiles whose heights or rule fields changed (upload(): Image.create_from_data and
## Texture2DArray.update_layer, about 15 us a layer) and moves those tiles' custom AABBs to the
## derive's min and max over their vertices (TerraDerive.tile_range at stride 2), so no vertex is
## written on the CPU, no settling rebuild is needed and every bound is exact at once. The meshes'
## own AABBs stay flat: the bounds walks read height_range() and world_bounds() instead
## (the tiles carry Constants.BOUNDS_EXEMPT_META). A tile flatter than FLAT_M casts nothing, as a
## flat chunk does (AuthoredTerrain.chunk_shadow_casting).
##
## Every material that draws a tile takes the grid's uniforms (bind()): the terrain's own (Classic,
## whichever variant GroundClipmap or the look sets, and its bake copies), the painted ground's
## (PainterSurfaces) and the grid's back-face caster (TerrainBackCaster, the Painted look's
## shadows). The textures are shared by reference, so a layer upload reaches every one of them.

## The derive's shade texels changed over a document rect (shade(); read `derive` only in the call).
signal shade_changed(rect: Rect2i, derive: TerraDeriveFace)
## The live wet dressing layers changed over document rect `rect` (upload_wet() during water edits).
signal wet_changed(rect: Rect2i)
## A pouring fall's carve reveal began (reveal() with gr_on true: `xz` its record, `r` its region)
## or ended (`on` false). PainterGroundField lights the unrevealed ground from its form before the
## carve.
signal pour_changed(on: bool, xz: Vector2, r: float)

const NAME := "GroundGrid"
const TILE_PREFIX := "GridTile"
## Derive samples per tile side, and the uploaded layer's side with its one-sample apron.
const TILE := 128
const APRON := TILE + 2
## The rule fields' layer side (document samples, with an apron).
const FIELDS_APRON := TILE / 2 + 2
const KIND_HEIGHTS := 4
const KIND_FIELDS := 5
## The wet dressing per tile (66 x 66 RGBA8, document grid; live water).
const KIND_WET := 6
## Document-grid shade texels (66 x 66 RGBA16F, TerraDerive kind 8).
const KIND_SHADE := 8
## Document-grid zone map (66 x 66 RGBA8, TerraDerive kind 9 or GroundZoneMaps).
const KIND_ZONE := 9
## Document-grid char map (66 x 66 R8, TerraDerive kind 10 or GroundZoneMaps).
const KIND_CHAR := 10
## Document-grid biome zone map (66 x 66 RGBA8, GroundZoneMaps).
const KIND_BIOME := 11
## The held shore's tap offset in samples (held_shore): sqrt(2 / 3), the 3 x 3 box's deviation.
const SHORE_TAP := 0.816
## AuthoredTerrain.FLAT_CHUNK_M: a tile flatter than this casts nothing.
const FLAT_M := 0.02
const CASTER_SHADER := "res://painter/shaders/painter_terrain_caster.gdshader"

## The layers the global live_wet_tex was last set to (_bind_plant_wet).
static var _plant_wet: Texture2DArray = null

## A fed held stroke's live heights (HeightEditor.external_derived: the document's grid, the
## derive's heights the document takes at the stroke's end), shared by reference while the stroke
## is held, else empty. The painted ground's landform map reads them in place of the document's
## (PainterGroundField), so the carve's broad shade lands with the stroke, not after its release.
var live_heights := PackedFloat32Array()
## Layers uploaded since build (both kinds) and the microseconds and layers of the last upload().
var layers_uploaded := 0
var last_upload_usec := 0
var last_layers := 0
## Dirty-tile upload telemetry for tiled SHD and ZN/ZC/Z2 layers.
var shade_layers_uploaded := 0
var shade_upload_bytes := 0
var zone_layers_uploaded := 0
var zone_upload_bytes := 0

var _heights: Texture2DArray = null
var _fields: Texture2DArray = null
## Tiled shade field (RGBA16F, 66 x 66 per tile) and zone/char/biome arrays owned by GroundGrid.
var _shade: Texture2DArray = null
var _zone: Texture2DArray = null
var _char: Texture2DArray = null
var _biome: Texture2DArray = null
## Live water: the wet dressing's layers (upload_wet), whether the bound materials read them in
## place of their whole-map water_weights (set_wet_tiles; on from a live stroke's press), and those
## materials.
var _wet: Texture2DArray = null
var _wet_on := false
var _wet_bound: Array[ShaderMaterial] = []
## The image each layer holds now, per kind (the bytes the law test compares).
var _height_images: Array[Image] = []
var _field_images: Array[Image] = []
var _shade_images: Array[Image] = []
var _zone_images: Array[Image] = []
var _char_images: Array[Image] = []
var _biome_images: Array[Image] = []
## Document instance id registered with GroundZoneMaps' tiled sink (0 when detached).
var _doc_id := 0
var _caster: ShaderMaterial = null
var _tiles: Dictionary[int, MeshInstance3D] = {}
## Per tile: Vector2(min, max) of its vertices' heights (tile_range at stride 2).
var _ranges := PackedVector2Array()
## Per tile: 1 where water stands in it (TerraDerive.tile_has_water, kept with _ranges).
var _wet_tiles := PackedByteArray()
## The lowest standing water surface (map frame; INF for none): lowest_water() at the build and at
## every landing that moved heights.
var _water_low := INF
var _back := false
var _tx := 0
var _ty := 0
var _w := 0
var _h := 0
var _step := Vector2.ONE
var _origin := Vector2.ZERO


## A grid for `derive` (a TerraDerive whose Painted stages are on: the rule fields), every tile
## drawn with `material` (the terrain's ground material, which bind() points at the grid).
static func create(derive: TerraDeriveFace, material: ShaderMaterial) -> GroundGrid:
	var grid := GroundGrid.new()
	grid.name = NAME
	grid._build(derive, material)
	return grid


## Draws `terrain`'s ground (built without chunks: AuthoredTerrain.build's with_chunks false) with a
## grid on `derive`, bound to the terrain's material, added as its child and set as
## terrain.ground_grid (an earlier grid is freed). The terrain keeps collision, skirt and layers.
static func attach(terrain: AuthoredTerrain, derive: TerraDeriveFace) -> GroundGrid:
	if terrain.ground_grid != null:
		terrain.ground_grid.free()
	var grid := create(derive, terrain.get_material())
	if terrain.document != null:
		grid._doc_id = terrain.document.get_instance_id()
		GroundZoneMaps.register_tiled_sink(
			terrain.document, Callable(grid, &"_on_zone_maps_update")
		)
	terrain.ground_grid = grid
	terrain.add_child(grid)
	return grid


## The meshes that draw `terrain`'s ground, by key: its grid's tiles (Vector2i(tile, -1)) or its
## chunks (their cells). What the clipmap's bake copies.
static func ground_nodes(terrain: AuthoredTerrain) -> Dictionary:
	var out := {}
	if terrain.ground_grid != null:
		var tiles := terrain.ground_grid.tiles()
		for t in tiles:
			out[Vector2i(t, -1)] = tiles[t]
		return out
	for cell in terrain.chunk_cells():
		out[cell] = terrain.get_chunk(cell)
	return out


## Points `material` at `grid`'s textures (ground_grid on and every grid uniform), or turns the grid
## off on it when `grid` is null (a material reused for a map drawn by chunks).
static func bind(material: ShaderMaterial, grid: GroundGrid) -> void:
	if material == null:
		return
	var on := grid != null and grid._heights != null
	material.set_shader_parameter(&"ground_grid", on)
	if not on:
		material.set_shader_parameter(&"grid_wd_on", false)
		material.set_shader_parameter(&"grid_wd", null)
		material.set_shader_parameter(&"grid_shd_on", false)
		material.set_shader_parameter(&"grid_zn_on", false)
		material.set_shader_parameter(&"grid_zc_on", false)
		material.set_shader_parameter(&"grid_z2_on", false)
		return
	material.set_shader_parameter(&"grid_h2", grid._heights)
	material.set_shader_parameter(&"grid_rf", grid._fields)
	material.set_shader_parameter(&"grid_tiles_x", grid._tx)
	material.set_shader_parameter(&"grid_size", Vector2i(grid._w, grid._h))
	material.set_shader_parameter(&"grid_step", grid._step)
	material.set_shader_parameter(&"grid_origin", grid._origin)
	material.set_shader_parameter(&"grid_wd", grid._wet)
	material.set_shader_parameter(&"grid_wd_on", grid._wet_on and grid._wet != null)
	material.set_shader_parameter(&"grid_shd", grid._shade)
	material.set_shader_parameter(&"grid_shd_on", grid._shade != null)
	material.set_shader_parameter(&"grid_zn", grid._zone)
	material.set_shader_parameter(&"grid_zn_on", grid._zone != null)
	material.set_shader_parameter(&"grid_zc", grid._char)
	material.set_shader_parameter(&"grid_zc_on", grid._char != null)
	material.set_shader_parameter(&"grid_z2", grid._biome)
	material.set_shader_parameter(&"grid_z2_on", grid._biome != null)
	if not grid._wet_bound.has(material):
		grid._wet_bound.append(material)


## Sets a pouring fall's carve reveal (the gr_* uniforms of shaders/ground_grid.gdshaderinc, card
## river-snapground) on every material that draws the tiles: `values` by uniform name. Display only.
func reveal(values: Dictionary) -> void:
	for material in _wet_bound:
		if is_instance_valid(material):
			for key: StringName in values:
				material.set_shader_parameter(key, values[key])
	if values.has(&"gr_on"):
		pour_changed.emit(
			bool(values[&"gr_on"]), values.get(&"gr_xz", Vector2.ZERO), values.get(&"gr_r", 0.0)
		)


## Re-uploads the wet dressing's layer of every tile document rect `rect`
## touches from `derive` (made whole on the first call). Once made, every landing keeps them up to
## date (TerraBridge._follow_tiles, has_wet), so a press uploads only what changed since the
## last landing. Returns the layers uploaded.
func upload_wet(rect: Rect2i, derive: TerraDeriveFace) -> int:
	if _wet == null:
		var images: Array[Image] = []
		for t in _tx * _ty:
			images.append(_wet_image(derive, t))
		_wet = Texture2DArray.new()
		_wet.create_from_images(images)
		for m in _wet_bound:
			m.set_shader_parameter(&"grid_wd", _wet)
		_bind_plant_wet()
		if rect.has_area():
			wet_changed.emit(rect)
		return images.size()
	var tiles := _tiles_in(rect.grow(1) if rect.has_area() else rect, TILE / 2)
	for t in tiles:
		_wet.update_layer(_wet_image(derive, t), t)
	if rect.has_area() and not tiles.is_empty():
		wet_changed.emit(rect)
	return tiles.size()


## True once the wet layers are made (they then follow every landing).
func has_wet() -> bool:
	return _wet != null


## The wet dressing's layers made from `derive` at map load (PainterWaterWarm) and the plants'
## global pointed at them, so the first press makes no array and sets no global texture.
func prime_wet(derive: TerraDeriveFace) -> void:
	if _wet == null and derive != null:
		upload_wet(Rect2i(), derive)


## The bound materials read the wet dressing from upload_wet()'s layers (`on`) or from their
## whole-map texture.
func set_wet_tiles(on: bool) -> void:
	if on == _wet_on:
		return  # every press asks again; a set parameter rebuilds the material's uniform set
	_wet_on = on
	for m in _wet_bound:
		m.set_shader_parameter(&"grid_wd_on", on and _wet != null)
	_bind_plant_wet()


## The plants' held give-way reads the same layers (the global live_wet_tex in
## shaders/live_water_hide.gdshaderinc, read only while the live water's grid is on): bound once
## at the press or when the layers are first made, refilled in place by upload_wet.
## Set only when the layers change: setting a global texture, even to the same array, marks every
## plant material that reads it dirty (WaterGrid._shared).
func _bind_plant_wet() -> void:
	if _wet != null and _wet != _plant_wet:
		RenderingServer.global_shader_parameter_set(&"live_wet_tex", _wet)
		_plant_wet = _wet


func _exit_tree() -> void:
	if _doc_id != 0:
		GroundZoneMaps.unregister_tiled_sink(_doc_id, self)
		_doc_id = 0
	if WaterGrid.handed():
		WaterGrid.release_plants()  # the map closed: no handed-over live give-way outlives it


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _doc_id != 0:
		GroundZoneMaps.unregister_tiled_sink(_doc_id, self)
		_doc_id = 0


## True when this grid owns the tiled SHD (RGBA16F) Texture2DArray layers.
func has_shade() -> bool:
	return _shade != null


## True when this grid owns the tiled ZN (RGBA8) Texture2DArray layers.
func has_zones() -> bool:
	return _zone != null


## Sets a shader parameter on every valid bound material (pruning freed entries).
func _set_bound_param(param: StringName, value: Variant) -> void:
	var kept: Array[ShaderMaterial] = []
	for m in _wet_bound:
		if is_instance_valid(m):
			m.set_shader_parameter(param, value)
			kept.append(m)
	_wet_bound = kept


## Re-uploads dirty SHD (RGBA16F) tile layers touching document rect `rect` directly from `derive`.
## Returns the number of dirty layers uploaded.
func upload_shade(rect: Rect2i, derive: TerraDeriveFace) -> int:
	if derive == null:
		return 0
	if _shade == null:
		_build_shade(derive)
		return _shade_images.size()
	var dirty_tiles := _tiles_in(rect.grow(1) if rect.has_area() else rect, TILE / 2)
	var bytes_per_layer := FIELDS_APRON * FIELDS_APRON * 8
	for t in dirty_tiles:
		var img := _image(derive, t, KIND_SHADE)
		_shade_images[t] = img
		_shade.update_layer(img, t)
		shade_layers_uploaded += 1
		shade_upload_bytes += bytes_per_layer
	return dirty_tiles.size()


## Direct C++ native ZN (kind 9, RGBA8) and ZC (kind 10, R8) dirty-tile upload API for callers
## reading TerraDerive's native zone stage directly (biome-free maps, bypassing GroundZoneMaps
## GDScript loops); live GroundZoneMaps updates use upload_zone_images() via its tiled sink.
## Returns total layers uploaded.
func upload_zones_from_derive(zn_rect: Rect2i, zc_rect: Rect2i, derive: TerraDeriveFace) -> int:
	if derive == null:
		return 0
	var count := 0
	if zn_rect.has_area():
		if _zone == null:
			_zone_images.clear()
			for t in _tx * _ty:
				_zone_images.append(_image(derive, t, KIND_ZONE))
			_zone = Texture2DArray.new()
			_zone.create_from_images(_zone_images)
			_set_bound_param(&"grid_zn", _zone)
			_set_bound_param(&"grid_zn_on", true)
			var n := _zone_images.size()
			zone_layers_uploaded += n
			zone_upload_bytes += n * FIELDS_APRON * FIELDS_APRON * 4
			count += n
		else:
			for t in _tiles_in(zn_rect.grow(1), TILE / 2):
				var img := _image(derive, t, KIND_ZONE)
				_zone_images[t] = img
				_zone.update_layer(img, t)
				zone_layers_uploaded += 1
				zone_upload_bytes += FIELDS_APRON * FIELDS_APRON * 4
				count += 1
	if zc_rect.has_area():
		if _char == null:
			_char_images.clear()
			for t in _tx * _ty:
				_char_images.append(_image(derive, t, KIND_CHAR))
			_char = Texture2DArray.new()
			_char.create_from_images(_char_images)
			_set_bound_param(&"grid_zc", _char)
			_set_bound_param(&"grid_zc_on", true)
			var n := _char_images.size()
			zone_layers_uploaded += n
			zone_upload_bytes += n * FIELDS_APRON * FIELDS_APRON
			count += n
		else:
			for t in _tiles_in(zc_rect.grow(1), TILE / 2):
				var img := _image(derive, t, KIND_CHAR)
				_char_images[t] = img
				_char.update_layer(img, t)
				zone_layers_uploaded += 1
				zone_upload_bytes += FIELDS_APRON * FIELDS_APRON
				count += 1
	return count


## Uploads dirty tile layers for zone (RGBA8), char (R8), and biome (RGBA8) maps from CPU Images,
## replacing whole-map ImageTexture.update() with per-tile Texture2DArray.update_layer().
func upload_zone_images(
	zone_img: Image, char_img: Image, biome_img: Image, dirty_rect: Rect2i = Rect2i()
) -> int:
	var doc_w := (_w - 1) / 2 + 1
	var doc_h := (_h - 1) / 2 + 1
	var full := Rect2i(0, 0, doc_w, doc_h)
	var rect := dirty_rect.grow(1).intersection(full) if dirty_rect.has_area() else full
	var dirty_tiles := _tiles_in(rect, TILE / 2)
	var uploaded := 0
	uploaded += _sync_image_array(
		zone_img, dirty_tiles, 4, &"_zone", &"_zone_images", &"grid_zn", &"grid_zn_on"
	)
	uploaded += _sync_image_array(
		char_img, dirty_tiles, 1, &"_char", &"_char_images", &"grid_zc", &"grid_zc_on"
	)
	uploaded += _sync_image_array(
		biome_img, dirty_tiles, 4, &"_biome", &"_biome_images", &"grid_z2", &"grid_z2_on"
	)
	return uploaded


func _on_zone_maps_update(
	zone_img: Image, char_img: Image, biome_img: Image, dirty_rect: Rect2i
) -> void:
	upload_zone_images(zone_img, char_img, biome_img, dirty_rect)


func _sync_image_array(
	src: Image,
	dirty_tiles: PackedInt32Array,
	bpp: int,
	tex_prop: StringName,
	imgs_prop: StringName,
	tex_uniform: StringName,
	on_uniform: StringName
) -> int:
	var tex: Texture2DArray = get(tex_prop)
	var imgs: Array[Image] = get(imgs_prop)
	if src == null:
		if tex != null:
			set(tex_prop, null)
			imgs.clear()
			_set_bound_param(tex_uniform, null)
			_set_bound_param(on_uniform, false)
		return 0
	var bytes_per_layer := FIELDS_APRON * FIELDS_APRON * bpp
	if tex == null:
		imgs.clear()
		for t in _tx * _ty:
			imgs.append(_tile_from_image(src, t, _tx))
		tex = Texture2DArray.new()
		tex.create_from_images(imgs)
		set(tex_prop, tex)
		_set_bound_param(tex_uniform, tex)
		_set_bound_param(on_uniform, true)
		zone_layers_uploaded += imgs.size()
		zone_upload_bytes += imgs.size() * bytes_per_layer
		return imgs.size()
	for t in dirty_tiles:
		var tile_img := _tile_from_image(src, t, _tx)
		imgs[t] = tile_img
		tex.update_layer(tile_img, t)
		zone_layers_uploaded += 1
		zone_upload_bytes += bytes_per_layer
	return dirty_tiles.size()


## Extracts tile `t` (FIELDS_APRON x FIELDS_APRON with 1-sample clamped apron) from whole-map
## document image `src` using native Image.blit_rect().
static func _tile_from_image(src: Image, t: int, tx: int) -> Image:
	var w := src.get_width()
	var h := src.get_height()
	var doc_tile := TILE / 2
	var ox := (t % tx) * doc_tile - 1
	var oy := (t / tx) * doc_tile - 1
	var dst := Image.create_empty(FIELDS_APRON, FIELDS_APRON, false, src.get_format())
	var sx0 := maxi(ox, 0)
	var sy0 := maxi(oy, 0)
	var sx1 := mini(ox + FIELDS_APRON, w)
	var sy1 := mini(oy + FIELDS_APRON, h)
	if sx1 > sx0 and sy1 > sy0:
		dst.blit_rect(src, Rect2i(sx0, sy0, sx1 - sx0, sy1 - sy0), Vector2i(sx0 - ox, sy0 - oy))
	if ox < 0:
		dst.blit_rect(dst, Rect2i(1, 0, 1, FIELDS_APRON), Vector2i(0, 0))
	if ox + FIELDS_APRON > w and sx1 > sx0:
		var last_x := sx1 - ox - 1
		for lx in range(last_x + 1, FIELDS_APRON):
			dst.blit_rect(dst, Rect2i(last_x, 0, 1, FIELDS_APRON), Vector2i(lx, 0))
	if oy < 0:
		dst.blit_rect(dst, Rect2i(0, 1, FIELDS_APRON, 1), Vector2i(0, 0))
	if oy + FIELDS_APRON > h and sy1 > sy0:
		var last_y := sy1 - oy - 1
		for ly in range(last_y + 1, FIELDS_APRON):
			dst.blit_rect(dst, Rect2i(0, last_y, FIELDS_APRON, 1), Vector2i(0, ly))
	return dst


## Packs the grid's current tiled SHD images back into a flat whole-map RGBAH byte buffer (for
## GroundShadeField parity initialization without running GDScript GroundShadeField.bake()).
func copy_shade_bytes(doc_w: int, doc_h: int) -> PackedByteArray:
	if _shade_images.is_empty() or doc_w <= 0 or doc_h <= 0:
		return PackedByteArray()
	var whole := Image.create_empty(doc_w, doc_h, false, Image.FORMAT_RGBAH)
	var doc_tile := TILE / 2
	for t in _shade_images.size():
		var ox := (t % _tx) * doc_tile
		var oy := (t / _tx) * doc_tile
		var cw := mini(doc_tile, doc_w - ox)
		var ch := mini(doc_tile, doc_h - oy)
		if cw > 0 and ch > 0:
			whole.blit_rect(_shade_images[t], Rect2i(1, 1, cw, ch), Vector2i(ox, oy))
	return whole.get_data()


## True while the bound materials read the wet dressing's layers (a settled landing keeps them up).
func wet_tiles() -> bool:
	return _wet_on and _wet != null


## The ground shader's shore role while it reads the wet layers (zone_shore in
## painter_ground_body.gdshaderinc), as its CPU twin: max(r, g) of the wet dressing `wet` (RGBA8
## per document sample, `sx` by `sz`) read bilinearly at four taps (+-SHORE_TAP, +-SHORE_TAP)
## samples about the continuous sample `s` (centers at integers), averaged. The taps have the
## variance of the zone map's 3 x 3 box (GroundZoneMaps.zone_region, ZONE_BLUR 1), so the held
## sand lands where the finished sand will and the zone rebuild after the release moves no edge.
static func held_shore(wet: PackedByteArray, sx: int, sz: int, s: Vector2) -> float:
	var sum := 0.0
	for k in 4:
		var o := Vector2(float(k & 1), float(k >> 1)) * (2.0 * SHORE_TAP) - Vector2.ONE * SHORE_TAP
		sum += _shore_bilinear(wet, sx, sz, s + o)
	return sum * 0.25


## max(r, g) / 255 of `wet` read bilinearly at continuous sample `s`, clamped to the grid.
static func _shore_bilinear(wet: PackedByteArray, sx: int, sz: int, s: Vector2) -> float:
	var c := s.clamp(Vector2.ZERO, Vector2(sx - 1, sz - 1))
	var x0 := mini(int(floor(c.x)), sx - 2)
	var z0 := mini(int(floor(c.y)), sz - 2)
	var f := c - Vector2(x0, z0)
	var v := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	for k in 4:
		var i := ((z0 + (k >> 1)) * sx + x0 + (k & 1)) * 4
		v[k] = maxf(wet[i], wet[i + 1]) / 255.0
	return lerpf(lerpf(v[0], v[1], f.x), lerpf(v[2], v[3], f.x), f.y)


func _wet_image(derive: TerraDeriveFace, t: int) -> Image:
	var bytes: PackedByteArray = derive.tile_bytes(t, KIND_WET)
	return Image.create_from_data(FIELDS_APRON, FIELDS_APRON, false, Image.FORMAT_RGBA8, bytes)


## Every tile's node, by tile index (a tile with no area has none).
func tiles() -> Dictionary[int, MeshInstance3D]:
	return _tiles


## The derive's tiles per axis. Read by tests.
func tile_counts() -> Vector2i:
	return Vector2i(_tx, _ty)


## The bytes layer `tile` of `kind` holds now; empty for none.
## Read by tests: they compare it with the derive's own tile bytes.
func layer_bytes(tile: int, kind: int) -> PackedByteArray:
	var images: Array[Image]
	match kind:
		KIND_HEIGHTS:
			images = _height_images
		KIND_FIELDS:
			images = _field_images
		KIND_SHADE:
			images = _shade_images
		KIND_ZONE:
			images = _zone_images
		KIND_CHAR:
			images = _char_images
		KIND_BIOME:
			images = _biome_images
		_:
			return PackedByteArray()
	if tile < 0 or tile >= images.size():
		return PackedByteArray()
	return images[tile].get_data()


## Vector2(min, max) of tile `tile`'s vertex heights (map frame), as its AABB holds them.
## Read by tests.
func tile_span(tile: int) -> Vector2:
	return _ranges[tile] if tile >= 0 and tile < _ranges.size() else Vector2.ZERO


## The lowest and highest ground height over every tile (map frame): exact at every landing.
func height_range() -> Vector2:
	if _tiles.is_empty():
		return Vector2.ZERO
	var span := Vector2(INF, -INF)
	for t in _tiles:
		span.x = minf(span.x, _ranges[t].x)
		span.y = maxf(span.y, _ranges[t].y)
	return span


## The ground range the painted valley air settles in (map frame): height_range() with the tiles
## where water stands and the tiles next to them (wet_reach) left out of the low. A carved pond or
## river bed then leaves the whole map's air where it was, while a sculpt of the dry ground still
## moves it. Vector2.ZERO for no tiles.
func air_range() -> Vector2:
	return air_span(
		_ranges, PackedInt32Array(_tiles.keys()), wet_reach(_wet_tiles, _tx), _water_low
	)


## The lows behind the valley air's relief (map frame): air_lows() over every tile with
## air_range()'s wet flags. Read at each refit (an edit's settle), never per frame.
func relief_lows() -> Vector2:
	return air_lows(_ranges, PackedInt32Array(_tiles.keys()), wet_reach(_wet_tiles, _tx))


## Vector2(the lowest dry tile's low; the median of the dry tiles' lows) over tiles [param tiles]
## with per-tile ranges [param ranges] and wet flags [param wet] (as air_span: carved beds and, with
## wet_reach, their shoulders count in neither). How far the second sits above the first says
## whether the dry land is a valley (the typical ground well above its floor) or a flat meadow
## beside a raised landform (the median on the floor). A painted river never makes a flat meadow a
## valley (a carved bed would arm the full air for the next raised hill).
## Vector2.ZERO for no dry tiles. Pure.
static func air_lows(
	ranges: PackedVector2Array, tiles: PackedInt32Array, wet: PackedByteArray
) -> Vector2:
	var dry := PackedFloat32Array()
	for t in tiles:
		if t >= wet.size() or wet[t] == 0:
			dry.append(ranges[t].x)
	if dry.is_empty():
		return Vector2.ZERO
	dry.sort()
	return Vector2(dry[0], dry[int(dry.size() * 0.5)])


## The tile lows behind air_range() for MapViewFit.log_range: the plain low, the lowest dry tile's,
## the lowest tile's away from water (wet_reach), the 5th percentile of the dry tiles' lows, and the
## wet and near-water tile counts.
func air_report() -> String:
	var near := wet_reach(_wet_tiles, _tx)
	var plain := INF
	var dry := INF
	var away := INF
	var lows := PackedFloat32Array()
	var counts := Vector2i.ZERO
	for t in _tiles:
		plain = minf(plain, _ranges[t].x)
		counts += Vector2i(_wet_tiles[t], near[t])
		if _wet_tiles[t] == 0:
			dry = minf(dry, _ranges[t].x)
			lows.append(_ranges[t].x)
		if near[t] == 0:
			away = minf(away, _ranges[t].x)
	lows.sort()
	var p5 := lows[int(lows.size() * 0.05)] if not lows.is_empty() else INF
	return (
		"plain %.3f dry %.3f away %.3f p5 %.3f wet %d near %d of %d"
		% [plain, dry, away, p5, counts.x, counts.y, _tiles.size()]
	)


## Per tile: 1 where water stands in it or in one of its eight neighbors, from per-tile wet flags
## [param wet] on a grid [param tiles_x] tiles wide. A river's carve lowers its banks past the tile
## the water stands in (measured: a dry tile beside a waist river dipped 0.23 m), so the tiles next
## to water are left out of the air's low with it. Pure.
static func wet_reach(wet: PackedByteArray, tiles_x: int) -> PackedByteArray:
	var out := wet.duplicate()
	if tiles_x <= 0:
		return out
	var rows := ceili(wet.size() / float(tiles_x))
	for t in wet.size():
		if wet[t] == 0:
			continue
		var tx := t % tiles_x
		var ty := t / tiles_x
		for y in range(maxi(ty - 1, 0), mini(ty + 2, rows)):
			for x in range(maxi(tx - 1, 0), mini(tx + 2, tiles_x)):
				if y * tiles_x + x < out.size():
					out[y * tiles_x + x] = 1
	return out


## The air's range over tiles [param tiles] with per-tile ranges [param ranges] (min, max) and wet
## flags [param wet] (1 where water stands, or near it: wet_reach): the high is every tile's, the
## low the lowest dry tile's. Water surfaces do not count while any tile is dry: a river's level
## sits most of a meter below its banks (measured: a waist river 0.8 m, a pond 0.1 m), so the
## ground beyond its banks is the better floor. With every tile wet the low is the lowest standing
## water surface [param water_low], or the plain low when that is INF. Vector2.ZERO for no tiles.
## Pure.
static func air_span(
	ranges: PackedVector2Array, tiles: PackedInt32Array, wet: PackedByteArray, water_low: float
) -> Vector2:
	if tiles.is_empty():
		return Vector2.ZERO
	var span := Vector2(INF, -INF)
	var dry_low := INF
	for t in tiles:
		span.x = minf(span.x, ranges[t].x)
		span.y = maxf(span.y, ranges[t].y)
		if t >= wet.size() or wet[t] == 0:
			dry_low = minf(dry_low, ranges[t].x)
	var low := dry_low if is_finite(dry_low) else water_low
	if is_finite(low):
		span.x = clampf(low, span.x, span.y)
	return span


## The lowest standing water surface in [param derive]'s water records (map frame; INF for none):
## every pond's level and every river's lowest level along its line.
static func lowest_water(derive: TerraDeriveFace) -> float:
	if derive == null:
		return INF
	var records: Dictionary = derive.water_records()
	var low := INF
	for pond: Dictionary in records.get("ponds", []):
		var level := float(pond.get("level", INF))
		if is_finite(level):
			low = minf(low, level)
	for river: Dictionary in records.get("rivers", []):
		var levels: PackedFloat32Array = river.get("level", PackedFloat32Array())
		for v in levels:
			if is_finite(v):
				low = minf(low, v)
	return low


## The ground's box in world space: the map's XZ and height_range() (the bounds walks read it in
## place of the tiles' flat mesh AABBs).
func world_bounds() -> AABB:
	var span := height_range()
	var low := Vector3(_origin.x, span.x, _origin.y)
	var size := Vector3((_w - 1) * _step.x, span.y - span.x, (_h - 1) * _step.y)
	return global_transform * AABB(low, size) if is_inside_tree() else AABB(low, size)


## Casts the tiles' shadows with their back faces only (TerrainBackCaster, the Painted look) or by
## themselves.
func set_back_caster(on: bool) -> void:
	_back = on
	for t in _tiles:
		_cast(t)


## A landing: re-uploads the height layer of every tile `h2_rect` (derive samples) touches and the
## rule-field layer of every tile `fields_rect` (document samples) touches, from `derive`, and
## bounds the tiles whose heights moved. Returns the layers uploaded.
func upload(h2_rect: Rect2i, fields_rect: Rect2i, derive: TerraDeriveFace) -> int:
	var started := Time.get_ticks_usec()
	var layers := 0
	# Grown by the apron: a sample on a tile's border is also in its neighbor's layer.
	for t in _tiles_in(h2_rect.grow(1) if h2_rect.has_area() else h2_rect, TILE):
		_set_layer(derive, t, KIND_HEIGHTS)
		_bound(t, derive)
		layers += 1
	if layers > 0:
		_water_low = lowest_water(derive)
	for t in _tiles_in(fields_rect.grow(1) if fields_rect.has_area() else fields_rect, TILE / 2):
		_set_layer(derive, t, KIND_FIELDS)
		layers += 1
	layers_uploaded += layers
	last_layers = layers
	last_upload_usec = Time.get_ticks_usec() - started
	return layers


## A landing's shade texels: the derive's SHD changed over document rect `rect`; uploads dirty
## SHD tile layers onto GroundGrid's grid_shd Texture2DArray first, then notifies
## PainterGroundField (which keeps its CPU bytes and GroundFormMap current without a whole-map
## ImageTexture.update()).
func shade(rect: Rect2i, derive: TerraDeriveFace) -> void:
	if rect.has_area():
		upload_shade(rect, derive)
		shade_changed.emit(rect, derive)


func _build(derive: TerraDeriveFace, material: ShaderMaterial) -> void:
	var g: Dictionary = derive.grid()
	_w = int(g.w)
	_h = int(g.h)
	_step = g.step
	_origin = g.origin
	_tx = derive.tiles_x()
	_ty = derive.tiles_y()
	_ranges.resize(_tx * _ty)
	_wet_tiles.resize(_tx * _ty)
	_water_low = lowest_water(derive)
	for t in _tx * _ty:
		_height_images.append(_image(derive, t, KIND_HEIGHTS))
		_field_images.append(_image(derive, t, KIND_FIELDS))
	_heights = Texture2DArray.new()
	_heights.create_from_images(_height_images)
	_fields = Texture2DArray.new()
	_fields.create_from_images(_field_images)
	_build_shade(derive)
	_caster = ShaderMaterial.new()
	_caster.shader = load(CASTER_SHADER) as Shader
	bind(material, self)
	bind(_caster, self)
	for t in _tx * _ty:
		var tile := _make_tile(t, material)
		if tile != null:
			_tiles[t] = tile
			_bound(t, derive)


func _build_shade(derive: TerraDeriveFace) -> void:
	if _tx * _ty <= 0:
		return
	var probe := derive.tile_bytes(0, KIND_SHADE)
	if probe.size() != FIELDS_APRON * FIELDS_APRON * 8:
		return
	_shade_images.clear()
	_shade_images.append(
		Image.create_from_data(FIELDS_APRON, FIELDS_APRON, false, Image.FORMAT_RGBAH, probe)
	)
	for t in range(1, _tx * _ty):
		_shade_images.append(_image(derive, t, KIND_SHADE))
	_shade = Texture2DArray.new()
	_shade.create_from_images(_shade_images)
	_set_bound_param(&"grid_shd", _shade)
	_set_bound_param(&"grid_shd_on", true)


func _image(derive: TerraDeriveFace, t: int, kind: int) -> Image:
	var bytes: PackedByteArray = derive.tile_bytes(t, kind)
	match kind:
		KIND_HEIGHTS:
			return Image.create_from_data(APRON, APRON, false, Image.FORMAT_RGBAF, bytes)
		KIND_SHADE:
			return Image.create_from_data(
				FIELDS_APRON, FIELDS_APRON, false, Image.FORMAT_RGBAH, bytes
			)
		KIND_ZONE:
			return Image.create_from_data(
				FIELDS_APRON, FIELDS_APRON, false, Image.FORMAT_RGBA8, bytes
			)
		KIND_CHAR:
			return Image.create_from_data(FIELDS_APRON, FIELDS_APRON, false, Image.FORMAT_R8, bytes)
		_:
			return Image.create_from_data(
				FIELDS_APRON, FIELDS_APRON, false, Image.FORMAT_RGF, bytes
			)


func _set_layer(derive: TerraDeriveFace, t: int, kind: int) -> void:
	var image := _image(derive, t, kind)
	if kind == KIND_HEIGHTS:
		_height_images[t] = image
		_heights.update_layer(image, t)
	else:
		_field_images[t] = image
		_fields.update_layer(image, t)


## The tiles `rect` touches on a grid of `side` samples a tile (none for an empty rect).
func _tiles_in(rect: Rect2i, side: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	if not rect.has_area():
		return out
	var t0 := Vector2i(
		clampi(rect.position.x / side, 0, _tx - 1), clampi(rect.position.y / side, 0, _ty - 1)
	)
	var t1 := Vector2i(
		clampi((rect.end.x - 1) / side, 0, _tx - 1), clampi((rect.end.y - 1) / side, 0, _ty - 1)
	)
	for ty in range(t0.y, t1.y + 1):
		for tx in range(t0.x, t1.x + 1):
			out.append(ty * _tx + tx)
	return out


## The tile's static grid: a vertex at every second derive sample of [128 tx, 128 tx + 128] per
## axis (clipped at the grid), its global derive sample in UV; the map position is only the flat
## start (the shader replaces it). Null for a tile with no area (last column of a 128 k + 1 grid).
func _make_tile(t: int, material: ShaderMaterial) -> MeshInstance3D:
	var i0 := (t % _tx) * TILE
	var j0 := (t / _tx) * TILE
	var i1 := mini(i0 + TILE, _w - 1)
	var j1 := mini(j0 + TILE, _h - 1)
	if i1 <= i0 or j1 <= j0:
		return null
	var columns := (i1 - i0) / 2 + 1
	var rows := (j1 - j0) / 2 + 1
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	vertices.resize(columns * rows)
	normals.resize(columns * rows)
	uvs.resize(columns * rows)
	for row in rows:
		var gz := mini(j0 + row * 2, j1)
		for column in columns:
			var gx := mini(i0 + column * 2, i1)
			var i := row * columns + column
			vertices[i] = Vector3(_origin.x + gx * _step.x, 0.0, _origin.y + gz * _step.y)
			normals[i] = Vector3.UP
			uvs[i] = Vector2(gx, gz)
	var indices := PackedInt32Array()
	indices.resize((columns - 1) * (rows - 1) * 6)
	var k := 0
	for row in rows - 1:
		for column in columns - 1:
			var a := row * columns + column
			indices[k] = a
			indices[k + 1] = a + 1
			indices[k + 2] = a + columns
			indices[k + 3] = a + 1
			indices[k + 4] = a + columns + 1
			indices[k + 5] = a + columns
			k += 6
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	# Zeros the shader replaces: the chunks' vertex layout (PainterWarmup.LAYOUT_GROUND), so the
	# tiles draw on the pipelines PainterWarmup compiled for them.
	var fields := PackedVector2Array()
	fields.resize(uvs.size())
	arrays[Mesh.ARRAY_TEX_UV2] = fields
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, material)
	var node := MeshInstance3D.new()
	node.name = "%s%d" % [TILE_PREFIX, t]
	node.mesh = mesh
	node.set_meta(Constants.BOUNDS_EXEMPT_META, true)
	add_child(node)
	return node


## The tile's custom AABB from the derive's min and max over its vertices, and its casting.
func _bound(t: int, derive: TerraDeriveFace) -> void:
	var node: MeshInstance3D = _tiles.get(t, null)
	if node == null:
		return
	var span := derive.tile_range(t, 2)
	_ranges[t] = span
	_wet_tiles[t] = 1 if derive.tile_has_water(t) else 0
	var flat := node.mesh.get_aabb()
	(node.mesh as ArrayMesh).custom_aabb = AABB(
		Vector3(flat.position.x, span.x, flat.position.z),
		Vector3(flat.size.x, span.y - span.x, flat.size.z)
	)
	_cast(t)


func _cast(t: int) -> void:
	var casting := (
		GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		if _ranges[t].y - _ranges[t].x > FLAT_M
		else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	)
	TerrainBackCaster.apply(_tiles[t], casting, _back, _caster)
