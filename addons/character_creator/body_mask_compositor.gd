class_name BodyMaskCompositor
extends RefCounted

## Composites active garment UV0 cutout mask PNGs (max/OR blend) into a single
## ImageTexture and binds it to body_cutout.gdshader on the base body material.
##
## Mask convention: WHITE (>= 0.5) hides covered base-body skin; BLACK (0.0) keeps skin visible.

const DEFAULT_RESOLUTION := 512
const BODY_CUTOUT_SHADER_PATH := "res://addons/character_creator/shaders/body_cutout.gdshader"
const FACE_ATLAS_PATH := "res://assets/materials/face_atlas_2d.png"
const FACE_ATLAS_MASK_PATH := "res://assets/materials/face_atlas_2d_mask.png"
const FACE_ATLAS_GRID := Vector2(4.0, 2.0)

var resolution: int = DEFAULT_RESOLUTION
var composite_image: Image
var composite_texture: ImageTexture
var _active_masks: Dictionary = {}  # garment_id (String) -> Image (custom programmatic masks)
var _active_mask_paths: Dictionary = {}  # garment_id (String) -> String (cached file mask paths)
var _bound_material: ShaderMaterial
var _batch_depth: int = 0
var _dirty: bool = false
var _last_combo_key: String = ""
var _uses_shared_texture: bool = false


func _init(p_resolution: int = DEFAULT_RESOLUTION) -> void:
	resolution = maxi(p_resolution, 16)
	rebuild()


func create_body_material(
	skin_color: Color = CharacterRecipe.DEFAULT_SKIN_COLOR, base_material: Material = null
) -> ShaderMaterial:
	var shader := MaterialLibrary.load_shader(BODY_CUTOUT_SHADER_PATH)
	var mat := ShaderMaterial.new()
	mat.shader = shader
	mat.resource_name = "BaseBodyCutoutMaterial"

	var albedo_tex: Texture2D = null

	if base_material is StandardMaterial3D:
		var std := base_material as StandardMaterial3D
		albedo_tex = std.albedo_texture

	mat.set_shader_parameter("skin_color", skin_color)
	mat.set_shader_parameter("has_albedo_texture", albedo_tex != null)
	if albedo_tex != null:
		mat.set_shader_parameter("albedo_texture", albedo_tex)

	# Bind 2K Cycles-baked painterly 3-zone facial warmth & warm-tinted cavity AO.
	var face_detail := MaterialLibrary.load_texture(
		"%s/skin_3zone_albedo.png" % MaterialLibrary.MATERIALS_DIR
	)
	if face_detail == null:
		face_detail = MaterialLibrary.load_texture(
			"%s/skin_face_detail.png" % MaterialLibrary.MATERIALS_DIR
		)
	mat.set_shader_parameter("has_face_detail_texture", face_detail != null)
	if face_detail != null:
		mat.set_shader_parameter("face_detail_texture", face_detail)

	var cavity_ao := MaterialLibrary.load_texture(
		"%s/skin_cavity_ao.png" % MaterialLibrary.MATERIALS_DIR
	)
	mat.set_shader_parameter("has_cavity_ao_texture", cavity_ao != null)
	if cavity_ao != null:
		mat.set_shader_parameter("cavity_ao_texture", cavity_ao)

	# Bind production 4x2 2D painted gouache/ink face atlas & R/G/B tint masks on UV2.
	var face_atlas := MaterialLibrary.load_texture(FACE_ATLAS_PATH)
	var face_mask := MaterialLibrary.load_texture(FACE_ATLAS_MASK_PATH)
	mat.set_shader_parameter("face_atlas_enabled", face_atlas != null)
	if face_atlas != null:
		mat.set_shader_parameter("face_atlas_tex", face_atlas)
	if face_mask != null:
		mat.set_shader_parameter("face_atlas_mask", face_mask)
	mat.set_shader_parameter("face_atlas_grid", FACE_ATLAS_GRID)
	mat.set_shader_parameter("face_atlas_tile", Vector2.ZERO)
	mat.set_shader_parameter("face_eye_color", CharacterRecipe.DEFAULT_EYE_COLOR)
	mat.set_shader_parameter("face_brow_color", CharacterRecipe.DEFAULT_EYEBROW_COLOR)
	mat.set_shader_parameter("face_arcane_glow", 0.0)

	mat.set_shader_parameter("cutout_mask", composite_texture)
	mat.set_shader_parameter("cutout_threshold", 0.5)
	mat.set_shader_parameter("cutout_enabled", true)
	mat.set_shader_parameter("stylized_shading", true)
	mat.set_shader_parameter("ttsim_painted", true)

	_bound_material = mat
	return mat


func bind_material(mat: ShaderMaterial) -> void:
	_bound_material = mat
	if _bound_material != null and composite_texture != null:
		_bound_material.set_shader_parameter("cutout_mask", composite_texture)


func set_skin_color(color: Color) -> void:
	if _bound_material != null:
		_bound_material.set_shader_parameter("skin_color", color)


func set_face_eye_color(color: Color) -> void:
	if _bound_material != null:
		_bound_material.set_shader_parameter("face_eye_color", color)


func set_face_brow_color(color: Color) -> void:
	if _bound_material != null:
		_bound_material.set_shader_parameter("face_brow_color", color)


func set_face_atlas_tile(tile: Vector2) -> void:
	if _bound_material != null:
		_bound_material.set_shader_parameter("face_atlas_tile", tile)


func set_face_arcane_glow(glow: float) -> void:
	if _bound_material != null:
		_bound_material.set_shader_parameter("face_arcane_glow", clampf(glow, 0.0, 1.5))


func set_stylized_shading(enabled: bool) -> void:
	if _bound_material != null:
		_bound_material.set_shader_parameter("stylized_shading", enabled)


func set_ttsim_painted(enabled: bool) -> void:
	if _bound_material != null:
		_bound_material.set_shader_parameter("ttsim_painted", enabled)


func set_shading_mode(mode: String) -> void:
	var norm := CharacterRecipe.normalize_shading_mode(mode)
	var is_painted := norm == CharacterRecipe.SHADING_TTSIM_PAINTED
	var is_stylized := norm == CharacterRecipe.SHADING_STYLIZED or is_painted
	set_stylized_shading(is_stylized)
	set_ttsim_painted(is_painted)


func set_cutout_enabled(enabled: bool) -> void:
	if _bound_material != null:
		_bound_material.set_shader_parameter("cutout_enabled", enabled)


func begin_batch() -> void:
	_batch_depth += 1


func end_batch() -> void:
	if _batch_depth > 0:
		_batch_depth -= 1
	if _batch_depth == 0 and _dirty:
		_dirty = false
		rebuild()


func get_mask_combo_key() -> String:
	return _last_combo_key


func set_mask_from_path(garment_id: String, mask_path: String) -> bool:
	if mask_path.is_empty():
		remove_mask(garment_id)
		return false

	var img := Mpfb2AssetCache.get_mask_image(mask_path, resolution)
	if img == null or img.is_empty():
		push_warning(
			(
				"BodyMaskCompositor: failed to load mask '%s' for garment '%s'"
				% [mask_path, garment_id]
			)
		)
		return false

	_active_masks.erase(garment_id)
	_active_mask_paths[garment_id] = mask_path
	_request_rebuild()
	return true


func set_mask_image(garment_id: String, image: Image) -> void:
	if image == null or image.is_empty():
		remove_mask(garment_id)
		return
	_active_mask_paths.erase(garment_id)
	_active_masks[garment_id] = _normalize_mask(image)
	_request_rebuild()


func remove_mask(garment_id: String) -> void:
	var removed_custom := _active_masks.erase(garment_id)
	var removed_path := _active_mask_paths.erase(garment_id)
	if removed_custom or removed_path:
		_request_rebuild()


func clear_masks() -> void:
	var had_any := not _active_masks.is_empty() or not _active_mask_paths.is_empty()
	_active_masks.clear()
	_active_mask_paths.clear()
	if had_any or composite_texture == null:
		_request_rebuild()


func get_active_mask_ids() -> PackedStringArray:
	var merged: Dictionary = {}
	for k in _active_masks.keys():
		merged[str(k)] = true
	for k in _active_mask_paths.keys():
		merged[str(k)] = true
	var ids: PackedStringArray = []
	var keys: Array = merged.keys()
	keys.sort()
	for k in keys:
		ids.append(str(k))
	return ids


func rebuild() -> ImageTexture:
	_dirty = false
	# Fast path: when all active masks come from file paths (all normal garment equips),
	# reuse the cached composited Image & ImageTexture shared across spawns.
	if _active_masks.is_empty():
		var paths := PackedStringArray()
		for p in _active_mask_paths.values():
			paths.append(String(p))
		var cached := Mpfb2AssetCache.get_composite_mask(paths, resolution)
		_last_combo_key = String(cached["key"])
		composite_image = cached["image"] as Image
		composite_texture = cached["texture"] as ImageTexture
		_uses_shared_texture = true
		if _bound_material != null:
			_bound_material.set_shader_parameter("cutout_mask", composite_texture)
		return composite_texture

	var pixel_count := resolution * resolution
	var out_bytes := PackedByteArray()
	out_bytes.resize(pixel_count)
	out_bytes.fill(0)

	var path_keys: Array = _active_mask_paths.keys()
	path_keys.sort()
	for k in path_keys:
		var mask_img := Mpfb2AssetCache.get_mask_image(String(_active_mask_paths[k]), resolution)
		if mask_img == null:
			continue
		var src_bytes := mask_img.get_data()
		if src_bytes.size() != pixel_count:
			continue
		for i in range(pixel_count):
			var sv := src_bytes[i]
			if sv > out_bytes[i]:
				out_bytes[i] = sv

	var keys: Array = _active_masks.keys()
	keys.sort()
	for k in keys:
		var mask_img: Image = _active_masks[k]
		var src_bytes := mask_img.get_data()
		if src_bytes.size() != pixel_count:
			continue
		for i in range(pixel_count):
			var sv := src_bytes[i]
			if sv > out_bytes[i]:
				out_bytes[i] = sv

	_last_combo_key = ""
	composite_image = Image.create_from_data(
		resolution, resolution, false, Image.FORMAT_L8, out_bytes
	)

	if composite_texture == null or _uses_shared_texture:
		composite_texture = ImageTexture.create_from_image(composite_image)
		_uses_shared_texture = false
	else:
		composite_texture.update(composite_image)

	if _bound_material != null:
		_bound_material.set_shader_parameter("cutout_mask", composite_texture)

	return composite_texture


func _request_rebuild() -> void:
	if _batch_depth > 0:
		_dirty = true
		return
	rebuild()


func get_masked_pixel_ratio(threshold: float = 0.5) -> float:
	if composite_image == null or composite_image.is_empty():
		return 0.0
	var bytes := composite_image.get_data()
	if bytes.is_empty():
		return 0.0
	var cutoff := int(round(clampf(threshold, 0.0, 1.0) * 255.0))
	var hidden := 0
	for b in bytes:
		if b >= cutoff:
			hidden += 1
	return float(hidden) / float(bytes.size())


func build_inverted_alpha_image(skin_color: Color, threshold: float = 0.5) -> Image:
	## Builds an RGBA8 albedo+alpha image for glTF export where masked pixels have alpha=0
	## and visible pixels have rgb=skin_color, alpha=255.
	var r_byte := int(round(clampf(skin_color.r, 0.0, 1.0) * 255.0))
	var g_byte := int(round(clampf(skin_color.g, 0.0, 1.0) * 255.0))
	var b_byte := int(round(clampf(skin_color.b, 0.0, 1.0) * 255.0))
	var cutoff := int(round(clampf(threshold, 0.0, 1.0) * 255.0))

	var mask_bytes := composite_image.get_data() if composite_image != null else PackedByteArray()
	var pixel_count := resolution * resolution
	var rgba := PackedByteArray()
	rgba.resize(pixel_count * 4)

	for i in range(pixel_count):
		var o := i * 4
		rgba[o] = r_byte
		rgba[o + 1] = g_byte
		rgba[o + 2] = b_byte
		var hidden := i < mask_bytes.size() and mask_bytes[i] >= cutoff
		rgba[o + 3] = 0 if hidden else 255

	return Image.create_from_data(resolution, resolution, false, Image.FORMAT_RGBA8, rgba)


func _normalize_mask(src: Image) -> Image:
	var img := src.duplicate() as Image
	if img.is_compressed():
		img.decompress()
	if img.get_width() != resolution or img.get_height() != resolution:
		img.resize(resolution, resolution, Image.INTERPOLATE_BILINEAR)
	if img.get_format() != Image.FORMAT_L8:
		img.convert(Image.FORMAT_L8)
	return img


static func _load_mask_image(mask_path: String) -> Image:
	var abs_path := ProjectSettings.globalize_path(mask_path)
	if FileAccess.file_exists(abs_path):
		var img := Image.load_from_file(abs_path)
		if img != null and not img.is_empty():
			return img
	if ResourceLoader.exists(mask_path):
		var res := ResourceLoader.load(mask_path)
		if res is Texture2D:
			return (res as Texture2D).get_image()
		if res is Image:
			return res as Image
	return null
