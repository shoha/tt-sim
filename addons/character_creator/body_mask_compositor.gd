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
const FACE_MARKS_PATH := "res://assets/materials/face_marks_atlas.png"
const FACE_ATLAS_GRID := Vector2(4.0, 2.0)
const FACE_MARKS_GRID := MaterialLibrary.FACE_MARKS_GRID
const FACE_STATE_STYLE_STRIDE := MaterialLibrary.FACE_STATE_STYLE_STRIDE
const FACE_MARKS_COUNT := MaterialLibrary.FACE_MARKS_COUNT

var resolution: int = DEFAULT_RESOLUTION
var composite_image: Image
var composite_texture: ImageTexture
var _active_masks: Dictionary = {}  # garment_id (String) -> Image (custom programmatic masks)
var _active_mask_paths: Dictionary = {}  # garment_id (String) -> String (cached file mask paths)
var _bound_material: ShaderMaterial
var _bound_mesh: MeshInstance3D
var _base_albedo_tex: Texture2D
var _shading_mode: String = CharacterRecipe.SHADING_TTSIM_PAINTED
var _cutout_enabled: bool = true
var _skin_color: Color = CharacterRecipe.DEFAULT_SKIN_COLOR
var _face_eye_color: Color = CharacterRecipe.DEFAULT_EYE_COLOR
var _face_brow_color: Color = CharacterRecipe.DEFAULT_EYEBROW_COLOR
var _face_tile: Vector2 = Vector2.ZERO
var _face_arcane_glow: float = 0.0
var _face_mark_index: int = 0
var _face_style_index: int = 0
var _face_mark_color: Color = Color(0.659, 0.267, 0.220, 1.0)
var _material_is_shared: bool = false
var _batch_depth: int = 0
var _dirty: bool = false
var _last_combo_key: String = ""
var _uses_shared_texture: bool = false


func _init(p_resolution: int = DEFAULT_RESOLUTION) -> void:
	resolution = maxi(p_resolution, 16)
	rebuild()


## Builds a `body_cutout.gdshader` ShaderMaterial configured with static textures, cutout
## state, and shading flags (per-token tints and expressions live in instance uniforms).
static func build_body_shader_material(
	shading_mode: String, cutout_enabled: bool, cutout_tex: Texture2D, albedo_tex: Texture2D = null
) -> ShaderMaterial:
	var shader := MaterialLibrary.load_shader(BODY_CUTOUT_SHADER_PATH)
	var mat := ShaderMaterial.new()
	mat.shader = shader
	mat.resource_name = "BaseBodyCutoutMaterial"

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

	# Bind shared 3-layer 4x2 2D painted face atlas & R/G/B tint mask Texture2DArrays on UV2
	# (0 = minimal_mini, 1 = graphic_cel, 2 = sculpted_iconic; +0 extra draw calls).
	var face_atlas := MaterialLibrary.get_face_atlas_array()
	var face_mask := MaterialLibrary.get_face_mask_array()
	mat.set_shader_parameter("face_atlas_enabled", face_atlas != null)
	if face_atlas != null:
		mat.set_shader_parameter("face_atlas_tex", face_atlas)
	if face_mask != null:
		mat.set_shader_parameter("face_atlas_mask", face_mask)
	mat.set_shader_parameter("face_atlas_grid", FACE_ATLAS_GRID)

	# Bind optional 4x4 2D painted gouache face detail marks decal atlas on UV2 (16 marks).
	var face_marks := MaterialLibrary.load_texture(FACE_MARKS_PATH)
	mat.set_shader_parameter("face_marks_enabled", face_marks != null)
	if face_marks != null:
		mat.set_shader_parameter("face_marks_tex", face_marks)
	mat.set_shader_parameter("face_marks_grid", FACE_MARKS_GRID)

	if cutout_tex != null:
		mat.set_shader_parameter("cutout_mask", cutout_tex)
	mat.set_shader_parameter("cutout_threshold", 0.5)
	mat.set_shader_parameter("cutout_enabled", cutout_enabled)

	var norm := CharacterRecipe.normalize_shading_mode(shading_mode)
	var is_painted := norm == CharacterRecipe.SHADING_TTSIM_PAINTED
	var is_stylized := norm == CharacterRecipe.SHADING_STYLIZED or is_painted
	mat.set_shader_parameter("stylized_shading", is_stylized)
	mat.set_shader_parameter("ttsim_painted", is_painted)
	return mat


func create_body_material(
	skin_color: Color = CharacterRecipe.DEFAULT_SKIN_COLOR,
	base_material: Material = null,
	target_mesh: MeshInstance3D = null
) -> ShaderMaterial:
	_skin_color = skin_color
	_base_albedo_tex = null
	if base_material is StandardMaterial3D:
		_base_albedo_tex = (base_material as StandardMaterial3D).albedo_texture
	_bound_mesh = target_mesh
	_refresh_bound_material()
	_push_all_instance_params()
	return _bound_material


func bind_mesh(mi: MeshInstance3D) -> void:
	_bound_mesh = mi
	if _bound_mesh != null and is_instance_valid(_bound_mesh) and _bound_material != null:
		_bound_mesh.set_surface_override_material(0, _bound_material)
	_push_all_instance_params()


func get_bound_material() -> ShaderMaterial:
	return _bound_material


func bind_material(mat: ShaderMaterial) -> void:
	_bound_material = mat
	_material_is_shared = mat != null and bool(mat.get_meta("shared_immutable", false))
	if _bound_material != null and not _material_is_shared and composite_texture != null:
		_bound_material.set_shader_parameter("cutout_mask", composite_texture)


func set_skin_color(color: Color) -> void:
	var changed := not _skin_color.is_equal_approx(color)
	_skin_color = color
	if _bound_mesh != null and is_instance_valid(_bound_mesh):
		if changed or _bound_mesh.get_instance_shader_parameter(&"skin_color") == null:
			_bound_mesh.set_instance_shader_parameter(&"skin_color", color)


func set_face_eye_color(color: Color) -> void:
	var changed := not _face_eye_color.is_equal_approx(color)
	_face_eye_color = color
	if _bound_mesh != null and is_instance_valid(_bound_mesh):
		if changed or _bound_mesh.get_instance_shader_parameter(&"face_eye_color") == null:
			_bound_mesh.set_instance_shader_parameter(&"face_eye_color", color)


func set_face_brow_color(color: Color) -> void:
	var changed := not _face_brow_color.is_equal_approx(color)
	_face_brow_color = color
	if _bound_mesh != null and is_instance_valid(_bound_mesh):
		if changed or _bound_mesh.get_instance_shader_parameter(&"face_brow_color") == null:
			_bound_mesh.set_instance_shader_parameter(&"face_brow_color", color)


func set_face_atlas_tile(tile: Vector2) -> void:
	if _face_tile.is_equal_approx(tile):
		return
	_face_tile = tile
	_push_face_state()


func set_face_arcane_glow(glow: float) -> void:
	var clamped := clampf(glow, 0.0, 1.5)
	if absf(_face_arcane_glow - clamped) <= 0.0005:
		return
	_face_arcane_glow = clamped
	_push_face_state()


func set_face_mark(mark_index: int, color: Color) -> void:
	var clamped_idx := clampi(mark_index, 0, FACE_MARKS_COUNT)
	_face_mark_index = clamped_idx
	set_face_mark_color(color)
	_push_face_state()


func set_face_style(style_index: int) -> void:
	var clamped_idx := clampi(style_index, 0, 2)
	if _face_style_index == clamped_idx and _bound_mesh != null and is_instance_valid(_bound_mesh):
		var cur: Variant = _bound_mesh.get_instance_shader_parameter(&"face_state")
		if (
			cur is Vector4
			and int(round((cur as Vector4).w)) / FACE_STATE_STYLE_STRIDE == clamped_idx
		):
			return
	_face_style_index = clamped_idx
	_push_face_state()


func set_face_mark_color(color: Color) -> void:
	var changed := not _face_mark_color.is_equal_approx(color)
	_face_mark_color = color
	if _bound_mesh != null and is_instance_valid(_bound_mesh):
		if changed or _bound_mesh.get_instance_shader_parameter(&"face_mark_color") == null:
			_bound_mesh.set_instance_shader_parameter(&"face_mark_color", color)


func set_stylized_shading(enabled: bool) -> void:
	var next_mode := (
		CharacterRecipe.SHADING_TTSIM_PAINTED
		if (enabled and _shading_mode == CharacterRecipe.SHADING_TTSIM_PAINTED)
		else (CharacterRecipe.SHADING_STYLIZED if enabled else CharacterRecipe.SHADING_REALISTIC)
	)
	if next_mode != _shading_mode:
		_shading_mode = next_mode
		_refresh_bound_material()


func set_ttsim_painted(enabled: bool) -> void:
	var next_mode := (
		CharacterRecipe.SHADING_TTSIM_PAINTED if enabled else CharacterRecipe.SHADING_STYLIZED
	)
	if next_mode != _shading_mode:
		_shading_mode = next_mode
		_refresh_bound_material()


func set_shading_mode(mode: String) -> void:
	var norm := CharacterRecipe.normalize_shading_mode(mode)
	if norm == _shading_mode and _bound_material != null:
		return
	_shading_mode = norm
	_refresh_bound_material()


func set_cutout_enabled(enabled: bool) -> void:
	if _cutout_enabled == enabled and _bound_material != null:
		return
	_cutout_enabled = enabled
	_refresh_bound_material()


func _refresh_bound_material() -> void:
	if _uses_shared_texture:
		_bound_material = Mpfb2AssetCache.get_shared_body_material(
			_shading_mode, _cutout_enabled, _last_combo_key, composite_texture, _base_albedo_tex
		)
		_material_is_shared = true
	else:
		if _bound_material == null or _material_is_shared:
			_bound_material = build_body_shader_material(
				_shading_mode, _cutout_enabled, composite_texture, _base_albedo_tex
			)
			_material_is_shared = false
		else:
			var norm := CharacterRecipe.normalize_shading_mode(_shading_mode)
			var is_painted := norm == CharacterRecipe.SHADING_TTSIM_PAINTED
			var is_stylized := norm == CharacterRecipe.SHADING_STYLIZED or is_painted
			_bound_material.set_shader_parameter("cutout_mask", composite_texture)
			_bound_material.set_shader_parameter("cutout_enabled", _cutout_enabled)
			_bound_material.set_shader_parameter("stylized_shading", is_stylized)
			_bound_material.set_shader_parameter("ttsim_painted", is_painted)
	if _bound_mesh != null and is_instance_valid(_bound_mesh) and _bound_material != null:
		_bound_mesh.set_surface_override_material(0, _bound_material)


func _push_all_instance_params() -> void:
	if _bound_mesh == null or not is_instance_valid(_bound_mesh):
		return
	_bound_mesh.set_instance_shader_parameter(&"skin_color", _skin_color)
	_bound_mesh.set_instance_shader_parameter(&"face_eye_color", _face_eye_color)
	_bound_mesh.set_instance_shader_parameter(&"face_brow_color", _face_brow_color)
	_bound_mesh.set_instance_shader_parameter(&"face_mark_color", _face_mark_color)
	_push_face_state()


func _push_face_state() -> void:
	if _bound_mesh == null or not is_instance_valid(_bound_mesh):
		return
	var packed_w := float(_face_mark_index + _face_style_index * FACE_STATE_STYLE_STRIDE)
	_bound_mesh.set_instance_shader_parameter(
		&"face_state", Vector4(_face_tile.x, _face_tile.y, _face_arcane_glow, packed_w)
	)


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
		if _bound_material != null or _bound_mesh != null:
			_refresh_bound_material()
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

	if _bound_material != null or _bound_mesh != null:
		_refresh_bound_material()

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
