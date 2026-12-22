class_name MaterialLibrary
extends RefCounted

## Reusable tactile PBR material library for CharacterAssembler.
## Loads deterministic tileable PBR maps from res://assets/materials/ and applies
## authentic surface presets (cloth_linen, cloth_velvet, leather, metal_steel,
## metal_gold, scifi_tech, hair, visor_glass) plus facial eye/lash/brow craft,
## while preserving user albedo tinting and Realistic PBR vs Stylized Painterly mode.

const MATERIALS_DIR := "res://assets/materials"
const EYE_LIVING_SHADER_PATH := "res://addons/character_creator/shaders/eye_living.gdshader"
const EYE_TEARLINE_SHADER_PATH := "res://addons/character_creator/shaders/eye_tearline.gdshader"
const HAIR_CARDS_SHADER_PATH := "res://addons/character_creator/shaders/hair_cards.gdshader"
const GARMENT_PAINTED_SHADER_PATH := "res://addons/character_creator/shaders/garment_painted.gdshader"

const SHADING_REALISTIC := CharacterRecipe.SHADING_REALISTIC
const SHADING_STYLIZED := CharacterRecipe.SHADING_STYLIZED
const SHADING_TTSIM_PAINTED := CharacterRecipe.SHADING_TTSIM_PAINTED
const DEFAULT_SHADING_MODE := SHADING_TTSIM_PAINTED

const PRESET_CLOTH_LINEN := "cloth_linen"
const PRESET_CLOTH_VELVET := "cloth_velvet"
const PRESET_LEATHER := "leather"
const PRESET_METAL_STEEL := "metal_steel"
const PRESET_METAL_GOLD := "metal_gold"
const PRESET_SCIFI_TECH := "scifi_tech"
const PRESET_HAIR := "hair"
const PRESET_HAIR_CARDS := "hair_cards"
const PRESET_VISOR_GLASS := "visor_glass"

const ALL_PRESETS: PackedStringArray = [
	PRESET_CLOTH_LINEN,
	PRESET_CLOTH_VELVET,
	PRESET_LEATHER,
	PRESET_METAL_STEEL,
	PRESET_METAL_GOLD,
	PRESET_SCIFI_TECH,
	PRESET_HAIR,
	PRESET_VISOR_GLASS,
]

static var _tex_cache: Dictionary = {}  # res_path (String) -> Texture2D


static func get_preset_config(preset_id: String) -> Dictionary:
	match preset_id:
		PRESET_CLOTH_LINEN:
			return {
				"albedo": "%s/cloth_linen_albedo.png" % MATERIALS_DIR,
				"normal": "%s/cloth_linen_normal.png" % MATERIALS_DIR,
				"roughness_tex": "%s/cloth_linen_roughness.png" % MATERIALS_DIR,
				"uv_scale": Vector3(8.5, 8.5, 8.5),
				"normal_scale": 0.22,
				"roughness": 1.0,  # Multiplied by roughness_tex (0.84-0.96)
				"metallic": 0.0,
				"specular": 0.22,
				"rim_enabled": true,
				"rim": 0.20,
				"rim_tint": 0.55,
				"anisotropy_enabled": false,
				"clearcoat_enabled": false,
			}
		PRESET_CLOTH_VELVET:
			return {
				"albedo": "%s/cloth_velvet_albedo.png" % MATERIALS_DIR,
				"normal": "%s/cloth_velvet_normal.png" % MATERIALS_DIR,
				"roughness_tex": "%s/cloth_velvet_roughness.png" % MATERIALS_DIR,
				"uv_scale": Vector3(14.0, 14.0, 14.0),
				"normal_scale": 0.30,
				"roughness": 1.0,  # Multiplied by roughness_tex (0.78-0.92)
				"metallic": 0.0,
				"specular": 0.24,
				"rim_enabled": true,
				"rim": 0.36,
				"rim_tint": 0.65,
				"anisotropy_enabled": false,
				"clearcoat_enabled": false,
			}
		PRESET_LEATHER:
			return {
				"albedo": "%s/leather_albedo.png" % MATERIALS_DIR,
				"normal": "%s/leather_normal.png" % MATERIALS_DIR,
				"roughness_tex": "%s/leather_roughness.png" % MATERIALS_DIR,
				"uv_scale": Vector3(6.0, 6.0, 6.0),
				"normal_scale": 0.28,
				"roughness": 1.0,  # Multiplied by roughness_tex (0.48-0.64 stylized satin leather)
				"metallic": 0.0,
				"specular": 0.34,
				"rim_enabled": false,
				"anisotropy_enabled": false,
				"clearcoat_enabled": true,
				"clearcoat": 0.04,
				"clearcoat_roughness": 0.55,
			}
		PRESET_METAL_STEEL:
			return {
				"albedo": "%s/metal_steel_albedo.png" % MATERIALS_DIR,
				"normal": "%s/metal_steel_normal.png" % MATERIALS_DIR,
				"roughness_tex": "%s/metal_steel_roughness.png" % MATERIALS_DIR,
				"uv_scale": Vector3(7.5, 7.5, 7.5),
				"normal_scale": 0.30,
				"roughness": 1.0,  # Multiplied by roughness_tex (0.18-0.36)
				"metallic": 0.94,
				"specular": 0.65,
				"rim_enabled": false,
				"anisotropy_enabled": true,
				"anisotropy": 0.36,
				"clearcoat_enabled": false,
			}
		PRESET_METAL_GOLD:
			return {
				"albedo": "%s/metal_gold_albedo.png" % MATERIALS_DIR,
				"normal": "%s/metal_gold_normal.png" % MATERIALS_DIR,
				"roughness_tex": "%s/metal_gold_roughness.png" % MATERIALS_DIR,
				"uv_scale": Vector3(8.0, 8.0, 8.0),
				"normal_scale": 0.28,
				"roughness": 1.0,  # Multiplied by roughness_tex (0.18-0.34)
				"metallic": 0.96,
				"specular": 0.70,
				"rim_enabled": false,
				"anisotropy_enabled": true,
				"anisotropy": 0.32,
				"clearcoat_enabled": false,
			}
		PRESET_SCIFI_TECH:
			return {
				"albedo": "%s/scifi_tech_albedo.png" % MATERIALS_DIR,
				"normal": "%s/scifi_tech_normal.png" % MATERIALS_DIR,
				"roughness_tex": "%s/leather_roughness.png" % MATERIALS_DIR,
				"uv_scale": Vector3(8.5, 8.5, 8.5),
				"normal_scale": 0.26,
				"roughness": 1.0,  # Matte tactical leather/polymer (roughness floor >= 0.50, zero snakeskin gloss!)
				"metallic": 0.08,
				"specular": 0.28,
				"rim_enabled": false,
				"anisotropy_enabled": false,
				"clearcoat_enabled": false,
			}
		PRESET_HAIR:
			return {
				"albedo": "%s/hair_strands_albedo.png" % MATERIALS_DIR,
				"normal": "%s/hair_strands_normal.png" % MATERIALS_DIR,
				"roughness_tex": "%s/hair_strands_roughness.png" % MATERIALS_DIR,
				"uv_scale": Vector3(4.5, 2.2, 4.5),
				"normal_scale": 0.50,
				"roughness": 1.0,  # Multiplied by roughness_tex (0.38-0.58)
				"metallic": 0.0,
				"specular": 0.32,
				"rim_enabled": true,
				"rim": 0.14,
				"rim_tint": 0.65,
				"anisotropy_enabled": true,
				"anisotropy": 0.44,
				"clearcoat_enabled": false,
			}
		PRESET_VISOR_GLASS:
			return {
				"albedo": "",
				"normal": "",
				"roughness_tex": "",
				"uv_scale": Vector3.ONE,
				"normal_scale": 0.0,
				"roughness": 0.06,
				"metallic": 0.25,
				"specular": 0.85,
				"rim_enabled": false,
				"anisotropy_enabled": false,
				"clearcoat_enabled": true,
				"clearcoat": 1.0,
				"clearcoat_roughness": 0.04,
			}
		_:
			return {}


static func resolve_preset_id(material_name: String, manifest: Dictionary = {}) -> String:
	## Resolves a surface preset from explicit manifest["material_types"] first,
	## then falls back to smart material-name inference for existing garments.
	var explicit_types: Variant = manifest.get("material_types", {})
	if explicit_types is Dictionary and (explicit_types as Dictionary).has(material_name):
		var chosen := str((explicit_types as Dictionary)[material_name]).strip_edges().to_lower()
		if chosen == PRESET_HAIR_CARDS or ALL_PRESETS.has(chosen):
			return chosen

	var n := material_name.strip_edges().to_lower()
	if n.is_empty():
		return ""

	# Hair & facial hair
	if "hair" in n or "beard" in n:
		if "tie" in n or "band" in n:
			return PRESET_CLOTH_VELVET
		return PRESET_HAIR

	# Visor glass & gems
	if "lens" in n or "glass" in n or "gem" in n or "crystal" in n:
		return PRESET_VISOR_GLASS

	# Sci-fi / tactical polymer & visor frames
	if "visor" in n or "scifi" in n or "tactical" in n or "coatshell" in n or "tech" in n or "carbon" in n:
		return PRESET_SCIFI_TECH

	# Gold / brass trims, buckles, clasps, circlets
	if "gold" in n or "circlet" in n or "buckle" in n or "clasp" in n or "brass" in n:
		return PRESET_METAL_GOLD
	if "trim" in n:
		if "cuirass" in n or "pauldron" in n or "bracer" in n or "robe" in n or "armor" in n:
			return PRESET_METAL_GOLD
		if "coat" in n:
			return PRESET_LEATHER
		return PRESET_CLOTH_VELVET

	# Brushed / forged steel armor
	if "steel" in n or "plate" in n or "armor" in n or "pauldron" in n or "bracer" in n or "cuirass" in n or "metal" in n or "iron" in n:
		return PRESET_METAL_STEEL

	# Pebbled leather (boots, belts, straps, gloves)
	if "leather" in n or "boot" in n or "belt" in n or "strap" in n or "glove" in n:
		return PRESET_LEATHER

	# Heavy velvet / wool / felt (robes, cloaks, wizard hats, dresses, sashes)
	if "velvet" in n or "robe" in n or "cloak" in n or "felt" in n or "wizard" in n or "dress" in n or "sash" in n or "wool" in n:
		return PRESET_CLOTH_VELVET

	# Woven linen / cotton (tunics, trousers, shirts, generic cloth)
	if "linen" in n or "tunic" in n or "trouser" in n or "cloth" in n or "fabric" in n or "shirt" in n:
		return PRESET_CLOTH_LINEN

	return PRESET_CLOTH_LINEN


static func apply_preset_to_material(mat: StandardMaterial3D, preset_id: String, stylized: bool = false) -> bool:
	if mat == null:
		return false
	var cfg := get_preset_config(preset_id)
	if cfg.is_empty():
		return false

	# Preserve original tint (albedo_color) so user & default garment colors stay intact!
	var preserved_albedo := mat.albedo_color

	var albedo_path := str(cfg.get("albedo", ""))
	if not albedo_path.is_empty():
		var atex := load_texture(albedo_path)
		if atex != null:
			mat.albedo_texture = atex

	var normal_path := str(cfg.get("normal", ""))
	if not normal_path.is_empty():
		var ntex := load_texture(normal_path)
		if ntex != null:
			mat.normal_enabled = true
			mat.normal_texture = ntex
			mat.normal_scale = float(cfg.get("normal_scale", 0.5))

	var rough_path := str(cfg.get("roughness_tex", ""))
	if not rough_path.is_empty():
		var rtex := load_texture(rough_path)
		if rtex != null:
			mat.roughness_texture = rtex
			mat.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED

	mat.albedo_color = preserved_albedo
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	mat.uv1_triplanar = false
	mat.uv1_scale = cfg.get("uv_scale", Vector3.ONE)
	mat.roughness = float(cfg.get("roughness", 0.8))
	mat.metallic = float(cfg.get("metallic", 0.0))
	mat.metallic_specular = float(cfg.get("specular", 0.5))

	mat.rim_enabled = bool(cfg.get("rim_enabled", false))
	if mat.rim_enabled:
		mat.rim = float(cfg.get("rim", 0.25))
		mat.rim_tint = float(cfg.get("rim_tint", 0.5))

	mat.anisotropy_enabled = bool(cfg.get("anisotropy_enabled", false))
	if mat.anisotropy_enabled:
		mat.anisotropy = float(cfg.get("anisotropy", 0.4))

	mat.clearcoat_enabled = bool(cfg.get("clearcoat_enabled", false))
	if mat.clearcoat_enabled:
		mat.clearcoat = float(cfg.get("clearcoat", 0.2))
		mat.clearcoat_roughness = float(cfg.get("clearcoat_roughness", 0.3))

	# Record PBR baseline metadata so Realistic <-> Stylized toggling is lossless
	mat.set_meta("material_preset", preset_id)
	mat.set_meta("base_roughness", mat.roughness)
	mat.set_meta("base_metallic", mat.metallic)
	mat.set_meta("base_normal_scale", mat.normal_scale)
	mat.set_meta("base_rim_enabled", mat.rim_enabled)
	mat.set_meta("base_rim", mat.rim)
	mat.set_meta("base_rim_tint", mat.rim_tint)
	mat.set_meta("base_anisotropy_enabled", mat.anisotropy_enabled)

	apply_shading_mode_to_material(mat, stylized)
	return true


static func create_garment_painted_material(
	preset_id: String,
	albedo_color: Color = Color.WHITE,
	base_albedo_tex: Texture2D = null,
	overrides: Dictionary = {}
) -> ShaderMaterial:
	var shader := load(GARMENT_PAINTED_SHADER_PATH) as Shader
	var smat := ShaderMaterial.new()
	smat.shader = shader
	smat.set_shader_parameter("albedo_color", albedo_color)
	smat.set_shader_parameter("stylized_shading", true)
	smat.set_shader_parameter("ttsim_painted", true)

	var base_preset := preset_id
	if preset_id == "plinth_stone":
		base_preset = PRESET_CLOTH_LINEN
	elif preset_id == "plinth_wood":
		base_preset = PRESET_LEATHER
	elif preset_id == "plinth_brass":
		base_preset = PRESET_METAL_GOLD

	var cfg := get_preset_config(base_preset)
	var atex: Texture2D = base_albedo_tex
	var ntex: Texture2D = null
	var rtex: Texture2D = null
	var uv_scale := Vector3.ONE
	var nscale := 0.0
	var rough := 0.82
	var metal := 0.0
	var spec_val := 0.30

	if not cfg.is_empty():
		var albedo_path := str(cfg.get("albedo", ""))
		if atex == null and not albedo_path.is_empty() and not preset_id.begins_with("plinth_"):
			atex = load_texture(albedo_path)
		var normal_path := str(cfg.get("normal", ""))
		if not normal_path.is_empty():
			ntex = load_texture(normal_path)
		var rough_path := str(cfg.get("roughness_tex", ""))
		if not rough_path.is_empty() and not preset_id.begins_with("plinth_"):
			rtex = load_texture(rough_path)
		uv_scale = cfg.get("uv_scale", Vector3.ONE)
		nscale = float(cfg.get("normal_scale", 0.25))
		rough = float(cfg.get("roughness", 0.82))
		metal = float(cfg.get("metallic", 0.0))
		spec_val = float(cfg.get("specular", 0.32))

	# Per-family boutique hand-painted miniature calibration:
	# matte velvet/linen cloth, satin pebbled leather, gleaming brushed steel & burnished gold!
	var spec_strength := 0.16
	var glass_mode := 0.0
	var rim_strength := 0.22
	var rim_tint := 0.48
	var tint_strength := 0.30
	var warm_shade := Vector3(0.50, 0.26, 0.92)
	var cool_shade := Vector3(0.14, 0.24, 0.90)

	match preset_id:
		PRESET_CLOTH_LINEN:
			spec_strength = 0.14
			rim_strength = 0.24
			rim_tint = 0.46
			tint_strength = 0.36
		PRESET_CLOTH_VELVET:
			spec_strength = 0.18
			rim_strength = 0.32
			rim_tint = 0.56
			tint_strength = 0.38
		PRESET_LEATHER:
			spec_strength = 0.50
			rim_strength = 0.20
			rim_tint = 0.42
			tint_strength = 0.34
		PRESET_METAL_STEEL:
			spec_strength = 0.90
			rim_strength = 0.16
			rim_tint = 0.65
			tint_strength = 0.32
			warm_shade = Vector3(0.32, 0.24, 0.90)
			cool_shade = Vector3(0.14, 0.24, 0.94)
		PRESET_METAL_GOLD:
			spec_strength = 1.02
			rim_strength = 0.18
			rim_tint = 0.68
			tint_strength = 0.32
			warm_shade = Vector3(0.56, 0.22, 0.80)
		PRESET_SCIFI_TECH:
			spec_strength = 0.44
			rim_strength = 0.22
			rim_tint = 0.48
			tint_strength = 0.34
		PRESET_VISOR_GLASS:
			spec_strength = 1.25
			glass_mode = 1.0
			rim_strength = 0.26
			rim_tint = 0.75
			tint_strength = 0.22
		"plinth_stone":
			uv_scale = Vector3(4.0, 4.0, 4.0)
			nscale = 0.18
			rough = 0.86
			metal = 0.05
			spec_strength = 0.16
			rim_strength = 0.28
			tint_strength = 0.34
		"plinth_wood":
			uv_scale = Vector3(3.5, 3.5, 3.5)
			nscale = 0.18
			rough = 0.66
			metal = 0.0
			spec_strength = 0.38
			rim_strength = 0.28
			tint_strength = 0.32
		"plinth_brass":
			uv_scale = Vector3(4.5, 4.5, 4.5)
			nscale = 0.20
			rough = 0.34
			metal = 0.82
			spec_strength = 0.98
			rim_strength = 0.28
			rim_tint = 0.68
			tint_strength = 0.32
			warm_shade = Vector3(0.56, 0.22, 0.80)
		"mouth_interior":
			atex = null
			ntex = null
			rtex = null
			nscale = 0.0
			rough = 0.78
			metal = 0.0
			spec_strength = 0.10
			rim_strength = 0.0
			tint_strength = 0.20

	if overrides.has("roughness"):
		rough = float(overrides["roughness"])
	if overrides.has("metallic"):
		metal = float(overrides["metallic"])
	if overrides.has("spec_strength"):
		spec_strength = float(overrides["spec_strength"])
	if overrides.has("rim_strength"):
		rim_strength = float(overrides["rim_strength"])

	smat.set_shader_parameter("use_albedo_tex", atex != null)
	if atex != null:
		smat.set_shader_parameter("albedo_tex", atex)
	smat.set_shader_parameter("use_normal_tex", ntex != null and nscale > 0.0)
	if ntex != null and nscale > 0.0:
		smat.set_shader_parameter("normal_tex", ntex)
	smat.set_shader_parameter("normal_scale", nscale)
	smat.set_shader_parameter("use_roughness_tex", rtex != null)
	if rtex != null:
		smat.set_shader_parameter("roughness_tex", rtex)
	smat.set_shader_parameter("uv1_scale", uv_scale)
	smat.set_shader_parameter("roughness_value", rough)
	smat.set_shader_parameter("metallic_value", metal)
	smat.set_shader_parameter("specular_value", spec_val)
	smat.set_shader_parameter("spec_strength", spec_strength)
	smat.set_shader_parameter("glass_mode", glass_mode)
	smat.set_shader_parameter("rim_strength", rim_strength)
	smat.set_shader_parameter("rim_tint", rim_tint)
	smat.set_shader_parameter("tint_strength", tint_strength)
	smat.set_shader_parameter("warm_shade", warm_shade)
	smat.set_shader_parameter("cool_shade", cool_shade)
	smat.set_meta("material_preset", preset_id)
	return smat


static func apply_garment_materials(
	mi: MeshInstance3D,
	manifest: Dictionary = {},
	stylized: bool = false,
	shading_mode: String = ""
) -> int:
	if mi == null or mi.mesh == null:
		return 0
	var mode := shading_mode
	if mode.is_empty():
		mode = SHADING_STYLIZED if stylized else SHADING_REALISTIC
	var is_painted := (mode == SHADING_TTSIM_PAINTED)
	var is_stylized := (mode == SHADING_STYLIZED or is_painted)
	var count := 0
	for surf_idx in range(mi.mesh.get_surface_count()):
		var mat := mi.get_surface_override_material(surf_idx)
		if mat == null:
			mat = mi.mesh.surface_get_material(surf_idx)
			if mat != null:
				mat = mat.duplicate() as Material
				mat.resource_name = mi.mesh.surface_get_material(surf_idx).resource_name
				mi.set_surface_override_material(surf_idx, mat)
		if mat is StandardMaterial3D:
			var std := mat as StandardMaterial3D
			var preset := resolve_preset_id(std.resource_name, manifest)
			if preset == PRESET_HAIR_CARDS:
				var smat := create_hair_cards_material(std.albedo_color, is_stylized, "hair", is_painted)
				smat.resource_name = std.resource_name
				mi.set_surface_override_material(surf_idx, smat)
				count += 1
			elif is_painted and not preset.is_empty():
				var pmat := create_garment_painted_material(preset, std.albedo_color, std.albedo_texture)
				pmat.resource_name = std.resource_name
				var gid := str(manifest.get("id", ""))
				if gid in ["cloak_traveler", "robe_archmage", "dress_pleated", "coat_tactical"]:
					pmat.set_shader_parameter("inertia_hem_weight", 0.85)
				mi.set_surface_override_material(surf_idx, pmat)
				count += 1
			elif not preset.is_empty():
				if apply_preset_to_material(std, preset, is_stylized):
					count += 1
	return count


static func create_eye_living_material(
	iris_color: Color = CharacterRecipe.DEFAULT_EYE_COLOR,
	stylized: bool = true,
	ttsim_painted: bool = true
) -> ShaderMaterial:
	var shader := load(EYE_LIVING_SHADER_PATH) as Shader
	var smat := ShaderMaterial.new()
	smat.shader = shader
	smat.resource_name = "EyeLiving"
	smat.set_shader_parameter("iris_color", iris_color)
	smat.set_shader_parameter("stylized_shading", stylized)
	smat.set_shader_parameter("ttsim_painted", ttsim_painted)
	smat.set_shader_parameter("gaze_offset", Vector2.ZERO)
	smat.set_meta("material_preset", "eye_living")
	return smat


static func create_eye_tearline_material(ttsim_painted: bool = true) -> ShaderMaterial:
	var shader := load(EYE_TEARLINE_SHADER_PATH) as Shader
	var smat := ShaderMaterial.new()
	smat.shader = shader
	smat.resource_name = "EyeTearLine"
	smat.set_shader_parameter("ttsim_painted", ttsim_painted)
	smat.set_meta("material_preset", "eye_tearline")
	return smat


static func create_hair_cards_material(
	hair_color: Color = Color(0.28, 0.16, 0.09, 1.0),
	stylized: bool = true,
	card_kind: String = "hair",
	ttsim_painted: bool = true
) -> ShaderMaterial:
	var shader := load(HAIR_CARDS_SHADER_PATH) as Shader
	var smat := ShaderMaterial.new()
	smat.shader = shader
	smat.set_shader_parameter("hair_color", hair_color)
	smat.set_shader_parameter("stylized_shading", stylized)
	smat.set_shader_parameter("ttsim_painted", ttsim_painted)

	match card_kind:
		"eyelashes":
			smat.resource_name = "Eyelashes"
			var lash_alb := load_texture("%s/eyelashes_card_albedo.png" % MATERIALS_DIR)
			var lash_alp := load_texture("%s/eyelashes_card_alpha.png" % MATERIALS_DIR)
			if lash_alb != null:
				smat.set_shader_parameter("hair_albedo_tex", lash_alb)
			if lash_alp != null:
				smat.set_shader_parameter("hair_alpha_tex", lash_alp)
			smat.set_shader_parameter("has_hair_normal_tex", false)
			smat.set_shader_parameter("has_hair_ao_id_tex", false)
			smat.set_shader_parameter("use_root_tip_gradient", false)
			smat.set_shader_parameter("roughness_value", 0.88)
			smat.set_shader_parameter("specular_value", 0.10)
			smat.set_shader_parameter("alpha_scissor_threshold", 0.30)
			smat.set_shader_parameter("alpha_aa_edge", 0.22)
			smat.set_shader_parameter("alpha_mip_boost", 0.35)
			smat.set_shader_parameter("primary_strength", 0.03)
			smat.set_shader_parameter("secondary_strength", 0.05)
			smat.set_shader_parameter("backlit_rim_strength", 0.04)
			smat.set_shader_parameter("painted_rim_strength", 0.02)
			smat.set_meta("material_preset", "eyelashes_card")
		"eyebrows":
			smat.resource_name = "Eyebrows"
			var brow_alb := load_texture("%s/eyebrows_card_albedo.png" % MATERIALS_DIR)
			var brow_alp := load_texture("%s/eyebrows_card_alpha.png" % MATERIALS_DIR)
			if brow_alb != null:
				smat.set_shader_parameter("hair_albedo_tex", brow_alb)
			if brow_alp != null:
				smat.set_shader_parameter("hair_alpha_tex", brow_alp)
			smat.set_shader_parameter("has_hair_normal_tex", false)
			smat.set_shader_parameter("has_hair_ao_id_tex", false)
			smat.set_shader_parameter("use_root_tip_gradient", false)
			smat.set_shader_parameter("roughness_value", 0.88)
			smat.set_shader_parameter("specular_value", 0.10)
			smat.set_shader_parameter("alpha_scissor_threshold", 0.30)
			smat.set_shader_parameter("alpha_aa_edge", 0.22)
			smat.set_shader_parameter("alpha_mip_boost", 0.32)
			smat.set_shader_parameter("primary_strength", 0.03)
			smat.set_shader_parameter("secondary_strength", 0.06)
			smat.set_shader_parameter("backlit_rim_strength", 0.04)
			smat.set_shader_parameter("painted_rim_strength", 0.03)
			smat.set_meta("material_preset", "eyebrows_card")
		_:
			smat.resource_name = "HairCards"
			var h_alb := load_texture("%s/hair_card_albedo.png" % MATERIALS_DIR)
			var h_alp := load_texture("%s/hair_card_alpha.png" % MATERIALS_DIR)
			var h_nrm := load_texture("%s/hair_card_normal.png" % MATERIALS_DIR)
			var h_ao := load_texture("%s/hair_card_ao_id.png" % MATERIALS_DIR)
			if h_alb != null:
				smat.set_shader_parameter("hair_albedo_tex", h_alb)
			if h_alp != null:
				smat.set_shader_parameter("hair_alpha_tex", h_alp)
			smat.set_shader_parameter("has_hair_normal_tex", h_nrm != null)
			if h_nrm != null:
				smat.set_shader_parameter("hair_normal_tex", h_nrm)
			smat.set_shader_parameter("has_hair_ao_id_tex", h_ao != null)
			if h_ao != null:
				smat.set_shader_parameter("hair_ao_id_tex", h_ao)
			smat.set_shader_parameter("alpha_scissor_threshold", 0.38)
			smat.set_shader_parameter("alpha_aa_edge", 0.22)
			smat.set_shader_parameter("alpha_mip_boost", 0.42 if ttsim_painted else 0.28)
			smat.set_shader_parameter("use_root_tip_gradient", true)
			smat.set_shader_parameter("inertia_tip_weight", 1.0)
			smat.set_meta("material_preset", "hair_cards")

	return smat


static func enhance_facial_submesh(
	mi: MeshInstance3D,
	stylized: bool = true,
	shading_mode: String = ""
) -> void:
	## Upgrades Eyes (EyeLiving unified opaque living stylized eye shader),
	## EyeTearLine (wet glossy meniscus shader), MouthInterior (painted shader in
	## tt-sim Painted mode for unified hidden_fade & light_pool), and feathered
	## alpha-card Eyelashes & Eyebrows (hair_cards.gdshader), retiring EyeCornea.
	if mi == null or mi.mesh == null:
		return
	var mode := shading_mode
	if mode.is_empty():
		mode = SHADING_STYLIZED if stylized else SHADING_REALISTIC
	var is_painted := (mode == SHADING_TTSIM_PAINTED)
	var is_stylized := (mode == SHADING_STYLIZED or is_painted)
	for surf_idx in range(mi.mesh.get_surface_count()):
		var mat := mi.get_surface_override_material(surf_idx)
		if mat == null:
			mat = mi.mesh.surface_get_material(surf_idx)
			if mat != null:
				mat = mat.duplicate() as Material
				mat.resource_name = mi.mesh.surface_get_material(surf_idx).resource_name
				mi.set_surface_override_material(surf_idx, mat)
		if mat == null:
			continue
		var mname := mat.resource_name
		match mname:
			"EyeLiving":
				var eye_mat := create_eye_living_material(
					CharacterRecipe.DEFAULT_EYE_COLOR, is_stylized, is_painted
				)
				mi.set_surface_override_material(surf_idx, eye_mat)
			"EyeTearLine":
				var tear_mat := create_eye_tearline_material(is_painted)
				mi.set_surface_override_material(surf_idx, tear_mat)
			"Eyelashes":
				var lash_mat := create_hair_cards_material(
					Color(0.08, 0.06, 0.05, 1.0), is_stylized, "eyelashes", is_painted
				)
				mi.set_surface_override_material(surf_idx, lash_mat)
			"Eyebrows":
				var brow_mat := create_hair_cards_material(
					CharacterRecipe.DEFAULT_EYEBROW_COLOR, is_stylized, "eyebrows", is_painted
				)
				mi.set_surface_override_material(surf_idx, brow_mat)
			"EyeCornea":
				# Retired washed-out 14% white EyeCornea overlay that turned pupils gray!
				mi.visible = false
			_:
				if mat is StandardMaterial3D:
					var std := mat as StandardMaterial3D
					if is_painted and (mname == "MouthCavity" or mname == "MouthTeeth" or mname == "MouthTongue"):
						var mouth_mat := create_garment_painted_material(
							"mouth_interior", std.albedo_color
						)
						mouth_mat.resource_name = mname
						mi.set_surface_override_material(surf_idx, mouth_mat)
					elif mname == "EyeIris":
						var iris_tex := load_texture("%s/eye_iris_albedo.png" % MATERIALS_DIR)
						if iris_tex != null:
							std.albedo_texture = iris_tex
						std.roughness = 0.04
						std.metallic = 0.0
						std.metallic_specular = 1.0
						std.clearcoat_enabled = true
						std.clearcoat = 1.0
						std.clearcoat_roughness = 0.015
						std.set_meta("material_preset", "eye_iris")
						apply_shading_mode_to_material(std, is_stylized)
					elif mname == "EyeSclera":
						var sclera_tex := load_texture("%s/eye_sclera_albedo.png" % MATERIALS_DIR)
						if sclera_tex != null:
							std.albedo_texture = sclera_tex
						std.albedo_color = Color(1.0, 1.0, 1.0, 1.0)
						std.roughness = 0.18
						std.metallic = 0.0
						std.metallic_specular = 0.55
						std.clearcoat_enabled = true
						std.clearcoat = 0.45
						std.clearcoat_roughness = 0.08
						std.set_meta("material_preset", "eye_sclera")
						apply_shading_mode_to_material(std, is_stylized)
					elif mname == "EyePupil":
						std.albedo_color = Color(0.015, 0.015, 0.022, 1.0)
						std.roughness = 0.03
						std.metallic = 0.0
						std.metallic_specular = 1.0
						std.clearcoat_enabled = true
						std.clearcoat = 1.0
						std.clearcoat_roughness = 0.015


static func apply_shading_mode_to_shader_material(
	smat: ShaderMaterial,
	stylized: bool,
	ttsim_painted: bool = false
) -> void:
	if smat == null or smat.shader == null:
		return
	var mname := smat.resource_name
	smat.set_shader_parameter("ttsim_painted", ttsim_painted)
	if mname == "EyeTearLine":
		return
	smat.set_shader_parameter("stylized_shading", stylized)


static func apply_shading_mode_to_material(std: StandardMaterial3D, stylized: bool) -> void:
	if std == null:
		return
	if std.resource_name == "EyeCornea" or std.resource_name == "EyeTearLine" or std.resource_name == "EyePupil":
		return
	if not std.has_meta("base_roughness"):
		std.set_meta("base_roughness", std.roughness)
	if not std.has_meta("base_metallic"):
		std.set_meta("base_metallic", std.metallic)
	if not std.has_meta("base_normal_scale"):
		std.set_meta("base_normal_scale", std.normal_scale)
	if not std.has_meta("base_rim_enabled"):
		std.set_meta("base_rim_enabled", std.rim_enabled)
	if not std.has_meta("base_rim"):
		std.set_meta("base_rim", std.rim)
	if not std.has_meta("base_rim_tint"):
		std.set_meta("base_rim_tint", std.rim_tint)
	if not std.has_meta("base_anisotropy_enabled"):
		std.set_meta("base_anisotropy_enabled", std.anisotropy_enabled)

	var base_rough := float(std.get_meta("base_roughness"))
	var base_metal := float(std.get_meta("base_metallic"))
	var base_nscale := float(std.get_meta("base_normal_scale"))
	var preset := str(std.get_meta("material_preset", ""))

	if stylized:
		std.diffuse_mode = BaseMaterial3D.DIFFUSE_TOON
		std.specular_mode = BaseMaterial3D.SPECULAR_TOON
		std.rim_enabled = true
		std.rim = 0.36
		std.rim_tint = 0.42
		if std.normal_enabled:
			std.normal_scale = base_nscale * 0.55
		# Keep metals gleaming and eyes crisp even in Stylized Painterly mode!
		if preset == PRESET_METAL_STEEL or preset == PRESET_METAL_GOLD:
			std.metallic = base_metal * 0.85
			std.roughness = clampf(base_rough * 1.10, 0.0, 1.0)
		elif preset == "eye_living" or preset == "eye_iris" or preset == "eye_sclera" or preset == PRESET_VISOR_GLASS:
			std.roughness = base_rough
		else:
			std.roughness = clampf(maxf(base_rough, 0.68), 0.0, 1.0)
	else:
		std.diffuse_mode = BaseMaterial3D.DIFFUSE_BURLEY
		std.specular_mode = BaseMaterial3D.SPECULAR_SCHLICK_GGX
		std.roughness = base_rough
		std.metallic = base_metal
		if std.normal_enabled:
			std.normal_scale = base_nscale
		std.rim_enabled = bool(std.get_meta("base_rim_enabled"))
		std.rim = float(std.get_meta("base_rim"))
		std.rim_tint = float(std.get_meta("base_rim_tint"))
		std.anisotropy_enabled = bool(std.get_meta("base_anisotropy_enabled"))


static func load_texture(res_path: String) -> Texture2D:
	if res_path.is_empty():
		return null
	if _tex_cache.has(res_path):
		return _tex_cache[res_path] as Texture2D

	var tex: Texture2D = null
	if ResourceLoader.exists(res_path):
		var loaded := ResourceLoader.load(res_path)
		if loaded is Texture2D:
			tex = loaded as Texture2D
	if tex == null:
		var abs_path := ProjectSettings.globalize_path(res_path)
		if FileAccess.file_exists(abs_path):
			var img := Image.load_from_file(abs_path)
			if img != null and not img.is_empty():
				img.generate_mipmaps()
				tex = ImageTexture.create_from_image(img)
	if tex != null:
		_tex_cache[res_path] = tex
	return tex
