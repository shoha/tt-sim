class_name CharacterCatalogData
extends RefCounted

## Static catalog, slot, swatch, face-mark, and material-role tables for MPFB2 recipes.
## Separated from utils/character_creator_recipe.gd to keep core recipe logic compact
## and allow parallel Wave 10 lanes to register rigid props dynamically via PropCatalog.
## Loaded only from CharacterCreatorRecipe (lazy-loaded by path; +0 boot_graph scripts).

## Grouped wardrobe slots covering synced skinned garments.
const WARDROBE_SLOTS: Array[Dictionary] = [
	{
		"id": "hair",
		"label": "Hair",
		"optional": true,
		"items":
		[
			{"id": "hair_short_crop", "label": "Short Crop"},
			{"id": "hair_long_flowing", "label": "Long Flowing"},
			{"id": "hair_ponytail", "label": "High Ponytail"},
		],
	},
	{
		"id": "facial_hair",
		"label": "Facial Hair",
		"optional": true,
		"items":
		[
			{"id": "beard_full", "label": "Full Beard"},
		],
	},
	{
		"id": "head",
		"label": "Headgear",
		"optional": true,
		"items":
		[
			{"id": "hat_wizard", "label": "Wizard Hat"},
			{"id": "circlet_royal", "label": "Royal Circlet"},
		],
	},
	{
		"id": "accessory",
		"label": "Accessory",
		"optional": true,
		"items":
		[
			{"id": "visor_scifi", "label": "Sci-Fi Visor"},
		],
	},
	{
		"id": "torso",
		"label": "Outfit",
		"optional": true,
		"items":
		[
			{"id": "tunic_basic", "label": "Tunic"},
			{"id": "robe_archmage", "label": "Archmage Robe"},
		],
	},
	{
		"id": "legs",
		"label": "Bottoms",
		"optional": true,
		"items":
		[
			{"id": "trousers_basic", "label": "Trousers"},
			{"id": "dress_pleated", "label": "Pleated Skirt"},
		],
	},
	{
		"id": "armor",
		"label": "Armor",
		"optional": true,
		"items":
		[
			{"id": "cuirass_plate", "label": "Plate Cuirass"},
		],
	},
	{
		"id": "shoulders",
		"label": "Shoulders",
		"optional": true,
		"items":
		[
			{"id": "pauldrons_heroic", "label": "Heroic Pauldrons"},
		],
	},
	{
		"id": "hands",
		"label": "Wrists",
		"optional": true,
		"items":
		[
			{"id": "bracers_armored", "label": "Armored Bracers"},
		],
	},
	{
		"id": "outer",
		"label": "Cloak & Coat",
		"optional": true,
		"items":
		[
			{"id": "cloak_traveler", "label": "Traveler Cloak"},
			{"id": "coat_tactical", "label": "Tactical Coat"},
		],
	},
	{
		"id": "feet",
		"label": "Footwear",
		"optional": true,
		"items":
		[
			{"id": "boots_leather", "label": "Leather Boots"},
		],
	},
]

## Rigid 1-bone prop slot definitions (items are merged dynamically from PropCatalog).
const PROP_SLOTS: Array[Dictionary] = [
	{"id": "weapon_main", "label": "Main Hand", "optional": true},
	{"id": "weapon_offhand", "label": "Off-Hand", "optional": true},
	{"id": "back_item", "label": "Back & Packs", "optional": true},
	{"id": "head", "label": "Headgear Props", "optional": true},
	{"id": "face_accessory", "label": "Face Accessories", "optional": true},
	{"id": "head_feature", "label": "Horns & Features", "optional": true},
]

const VALID_PROP_SLOT_IDS: PackedStringArray = [
	"weapon_main",
	"weapon_offhand",
	"back_item",
	"head",
	"face_accessory",
	"head_feature",
	"hip_item",
]

## Zero-geometry UV2 face detail marks (1..8 index matches face_marks_atlas.png 4x2 grid).
const FACE_MARK_DEFS: Array[Dictionary] = [
	{"id": "scar_eye", "label": "Eye Scar", "index": 1, "default_color": "#b0564e"},
	{"id": "scar_cheek", "label": "Cheek Scar", "index": 2, "default_color": "#b0564e"},
	{"id": "freckles", "label": "Freckles", "index": 3, "default_color": "#8c563a"},
	{"id": "blush_rosy", "label": "Rosy Blush", "index": 4, "default_color": "#d46a60"},
	{"id": "warpaint_stripes", "label": "Tribal Paint", "index": 5, "default_color": "#b63c34"},
	{"id": "warpaint_arcane", "label": "Arcane Rune", "index": 6, "default_color": "#6458d8"},
	{"id": "beauty_mark", "label": "Beauty Mark", "index": 7, "default_color": "#422b24"},
	{"id": "nose_bandage", "label": "Nose Bandage", "index": 8, "default_color": "#efe4ce"},
]

## Fallback two-handed weapon IDs (dynamic PropCatalog manifests also declare `two_handed: true`).
const TWO_HANDED_PROP_IDS: PackedStringArray = [
	"sword_greatsword",
	"axe_greataxe",
	"battleaxe_great",
	"polearm_halberd",
	"spear_leaf",
	"bow_longbow",
	"staff_arcane",
	"blaster_carbine",
	"rifle_scifi",
]

## Fallback headgear hair_mode rules (manifests on disk take precedence when present).
const HEADGEAR_HAIR_MODES: Dictionary = {
	"circlet_royal": "keep",
	"crown_flower": "keep",
	"hat_wizard": "keep",
	"hat_wide_brim": "tuck",
	"hat_tricorn": "tuck",
	"hat_feathered_cap": "tuck",
	"hood_ranger": "hide",
	"helm_open_sallet": "hide",
	"helm_horned_viking": "hide",
}

## Hairstyles with tall crowns suppressed when headgear declares `hair_mode == "tuck"`.
const TALL_CROWN_HAIR_IDS: PackedStringArray = [
	"hair_ponytail",
	"hair_mohawk",
	"hair_top_bun",
	"hair_curly_afro",
]

## Tabletop stances & idle animations exposed in the creator UI.
const STANCE_DEFS: Array[Dictionary] = [
	{"id": "battlewait01", "label": "Tabletop Ready", "is_pose": false},
	{"id": "idle", "label": "Idle", "is_pose": false},
	{"id": "idle_proud", "label": "Heroic Idle", "is_pose": false},
	{"id": "combat_idle", "label": "Combat Ready", "is_pose": false},
	{"id": "pose_heroic", "label": "Heroic Stance", "is_pose": true},
	{"id": "pose_relaxed", "label": "Relaxed", "is_pose": true},
	{"id": "cast_spell", "label": "Cast Spell", "is_pose": false},
	{"id": "wave", "label": "Wave", "is_pose": false},
	{"id": "victory", "label": "Victory", "is_pose": false},
]

## Sculpted miniature round base plinth options (1.02 m bottom dia x 0.060 m tall).
const BASE_STYLE_DEFS: Array[Dictionary] = [
	{
		"id": "none",
		"label": "None",
		"color": "#000000",
		"rim_color": "#000000",
		"metallic": 0.0,
		"roughness": 1.0,
	},
	{
		"id": "stone",
		"label": "Slate Stone",
		"color": "#585a60",
		"rim_color": "#3d3f46",
		"metallic": 0.05,
		"roughness": 0.86,
	},
	{
		"id": "wood",
		"label": "Warm Walnut",
		"color": "#5e3e28",
		"rim_color": "#3e2718",
		"metallic": 0.0,
		"roughness": 0.72,
	},
	{
		"id": "brass",
		"label": "Burnished Brass",
		"color": "#9b7a3c",
		"rim_color": "#6b5124",
		"metallic": 0.78,
		"roughness": 0.34,
	},
]

## Curated warm sunlit storybook gouache color slots & 7 swatches each for the creator UI.
const COLOR_SLOTS: Array[Dictionary] = [
	{
		"id": "skin",
		"label": "Skin",
		"default": "#e0ae88",
		"swatches": ["#ecc5a8", "#e2b18d", "#e0ae88", "#d49f79", "#b37856", "#7c4f36", "#a8ba9e"],
	},
	{
		"id": "eyes",
		"label": "Eyes",
		"default": "#2d7be0",
		"swatches": ["#2d7be0", "#3fa856", "#c97e28", "#8b4ee8", "#6b472e", "#38cde6", "#cc4c44"],
	},
	{
		"id": "hair",
		"label": "Hair & Brows",
		"default": "#5c3b22",
		"swatches": ["#353d4f", "#5c3b22", "#87502a", "#a84820", "#d6a852", "#ddd6c8", "#6b488a"],
	},
	{
		"id": "primary",
		"label": "Primary Outfit",
		"default": "#3864b4",
		"swatches": ["#3864b4", "#9c4338", "#47784c", "#5b3f8c", "#b8444a", "#6e6254", "#3c4b66"],
	},
	{
		"id": "secondary",
		"label": "Cloak & Trousers",
		"default": "#435d8f",
		"swatches": ["#435d8f", "#3e7852", "#6b5442", "#824262", "#8c4a8a", "#5c4d42", "#4c5870"],
	},
	{
		"id": "accent",
		"label": "Trim & Accent",
		"default": "#e8c04e",
		"swatches": ["#e8c04e", "#d99d44", "#d95b54", "#40d0f0", "#ded8c8", "#64c47d", "#c278e0"],
	},
	{
		"id": "metal",
		"label": "Armor Metal",
		"default": "#98a8bc",
		"swatches": ["#98a8bc", "#7c777c", "#e2b84a", "#6e7c94", "#ba7e52", "#828a80", "#bcc7d6"],
	},
	{
		"id": "leather",
		"label": "Leather & Boots",
		"default": "#6e462a",
		"swatches": ["#6e462a", "#855232", "#4e392a", "#543d5e", "#464d60", "#916b48", "#a16c40"],
	},
	{
		"id": "wood",
		"label": "Wood & Haft",
		"default": "#7a4e2d",
		"swatches": ["#7a4e2d", "#9a6638", "#593822", "#b3824c", "#4c3f34", "#8a422b", "#6c5d48"],
	},
	{
		"id": "face_mark",
		"label": "Face Mark",
		"default": "#a84438",
		"swatches": ["#a84438", "#d46a60", "#8c563a", "#3864b4", "#6458d8", "#efe4ce", "#3b2822"],
	},
]

## Semantic material-name -> color-slot map covering garments & pilot rigid props.
## Props may also declare `material_roles` directly in their <id>.json manifest.
const MATERIAL_COLOR_ROLES: Dictionary = {
	"HairShortCrop": "hair",
	"HairLongFlowing": "hair",
	"HairPonytail": "hair",
	"BeardHair": "hair",
	"TunicCloth": "primary",
	"RobeFabric": "primary",
	"DressFabric": "primary",
	"CoatShell": "primary",
	"WizardHatFelt": "primary",
	"TrousersCloth": "secondary",
	"CloakFabric": "secondary",
	"RobeSash": "secondary",
	"HairTie": "secondary",
	"PackBedroll": "secondary",
	"TunicTrim": "accent",
	"TunicBuckle": "accent",
	"RobeTrim": "accent",
	"WizardHatBand": "accent",
	"CloakClasp": "accent",
	"CoatTrim": "accent",
	"CuirassTrim": "accent",
	"PauldronTrim": "accent",
	"BracerTrim": "accent",
	"BootsBuckle": "accent",
	"CircletGold": "accent",
	"CircletGem": "accent",
	"VisorLens": "accent",
	"SwordGuard": "accent",
	"ShieldBoss": "accent",
	"PackBuckles": "accent",
	"CuirassSteel": "metal",
	"PauldronArmor": "metal",
	"BracerPlate": "metal",
	"VisorFrame": "metal",
	"SwordBlade": "metal",
	"ShieldRim": "metal",
	"BootsLeather": "leather",
	"TrousersBelt": "leather",
	"DressBelt": "leather",
	"CuirassStraps": "leather",
	"SwordGrip": "leather",
	"ShieldStraps": "leather",
	"PackLeather": "leather",
	"ShieldWood": "wood",
}

## Maps garment_id -> material names belonging to that garment for semantic tint expansion.
const GARMENT_MATERIALS: Dictionary = {
	"beard_full": ["BeardHair"],
	"boots_leather": ["BootsLeather", "BootsBuckle"],
	"bracers_armored": ["BracerPlate", "BracerTrim"],
	"circlet_royal": ["CircletGold", "CircletGem"],
	"cloak_traveler": ["CloakFabric", "CloakClasp"],
	"coat_tactical": ["CoatShell", "CoatTrim"],
	"cuirass_plate": ["CuirassSteel", "CuirassTrim", "CuirassStraps"],
	"dress_pleated": ["DressFabric", "DressBelt"],
	"hair_long_flowing": ["HairLongFlowing"],
	"hair_ponytail": ["HairPonytail", "HairTie"],
	"hair_short_crop": ["HairShortCrop"],
	"hat_wizard": ["WizardHatFelt", "WizardHatBand"],
	"pauldrons_heroic": ["PauldronArmor", "PauldronTrim"],
	"robe_archmage": ["RobeFabric", "RobeTrim", "RobeSash"],
	"trousers_basic": ["TrousersCloth", "TrousersBelt"],
	"tunic_basic": ["TunicCloth", "TunicTrim", "TunicBuckle"],
	"visor_scifi": ["VisorFrame", "VisorLens"],
}
