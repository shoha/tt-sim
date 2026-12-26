class_name CharacterCatalogData
extends RefCounted

## Static catalog, slot, swatch, face-mark, and material-role tables for MPFB2 recipes.
## Separated from utils/character_creator_recipe.gd to keep core recipe logic compact.
## Existing 47 garments stay registered here for 100% backward compatibility while
## GarmentCatalog and PropCatalog scan assets/{garments,props}/*/*.json lazily so
## Wave 12A/12B/13 additions register with zero edits to this file (+0 boot_graph scripts).

## Grouped wardrobe slots covering all 47 synced skinned garments.
const WARDROBE_SLOTS: Array[Dictionary] = [
	{
		"id": "hair",
		"label": "Hair",
		"optional": true,
		"items":
		[
			{"id": "hair_short_crop", "label": "Short Crop"},
			{"id": "hair_long_flowing", "label": "Long Flowing"},
			{"id": "hair_ponytail", "label": "High Ponytail", "tall_crown": true},
			{"id": "hair_braids_twin", "label": "Twin Braids"},
			{"id": "hair_bob_pageboy", "label": "Pageboy Bob"},
			{"id": "hair_top_bun", "label": "Scholar Top Bun", "tall_crown": true},
			{"id": "hair_mohawk", "label": "Barbarian Mohawk", "tall_crown": true},
			{"id": "hair_wavy_long", "label": "Long Wavy Locks"},
			{"id": "hair_curly_afro", "label": "Sculpted Afro", "tall_crown": true},
			{"id": "hair_side_swept", "label": "Side-Swept"},
			{"id": "hair_shaved_buzz", "label": "Close Buzzcut"},
		],
	},
	{
		"id": "facial_hair",
		"label": "Facial Hair",
		"optional": true,
		"items":
		[
			{"id": "beard_full", "label": "Full Beard"},
			{"id": "beard_braided_dwarf", "label": "Braided Beard"},
			{"id": "beard_goatee", "label": "Trimmed Goatee"},
			{"id": "beard_handlebar", "label": "Handlebar"},
			{"id": "beard_stubble", "label": "Stubble"},
		],
	},
	{
		"id": "head",
		"label": "Headgear",
		"optional": true,
		"items":
		[
			{
				"id": "hat_wizard",
				"label": "Wizard Hat",
				"hair_mode": "tuck",
				"aesthetic_tags": ["outfits"],
			},
			{
				"id": "circlet_royal",
				"label": "Royal Circlet",
				"hair_mode": "keep",
				"aesthetic_tags": ["outfits", "armor"],
			},
			{
				"id": "hood_ranger",
				"label": "Ranger Hood",
				"hair_mode": "hood_front",
				"aesthetic_tags": ["cloaks_boots", "outfits"],
			},
		],
	},
	{
		"id": "accessory",
		"label": "Visor",
		"optional": true,
		"items":
		[
			{"id": "visor_scifi", "label": "Sci-Fi Visor", "aesthetic_tags": ["scifi"]},
		],
	},
	{
		"id": "torso",
		"label": "Torso",
		"optional": true,
		"items":
		[
			{"id": "tunic_basic", "label": "Basic Tunic", "aesthetic_tags": ["outfits"]},
			{"id": "robe_archmage", "label": "Archmage Robe", "aesthetic_tags": ["outfits"]},
			{"id": "jerkin_ranger", "label": "Ranger Jerkin", "aesthetic_tags": ["outfits"]},
			{"id": "doublet_bard", "label": "Bard Doublet", "aesthetic_tags": ["outfits"]},
			{"id": "shirt_villager", "label": "Villager Shirt", "aesthetic_tags": ["outfits"]},
			{
				"id": "coat_noble",
				"label": "Noble Coat",
				"aesthetic_tags": ["outfits", "cloaks_boots"],
			},
			{"id": "wrap_monk", "label": "Monk Gi Wrap", "aesthetic_tags": ["outfits"]},
			{
				"id": "flightsuit_scifi",
				"label": "Sci-Fi Flightsuit",
				"aesthetic_tags": ["outfits", "armor"],
			},
		],
	},
	{
		"id": "legs",
		"label": "Bottoms",
		"optional": true,
		"items":
		[
			{"id": "trousers_basic", "label": "Trousers", "aesthetic_tags": ["outfits"]},
			{"id": "dress_pleated", "label": "Pleated Skirt", "aesthetic_tags": ["outfits"]},
			{"id": "kilt_highland", "label": "Highland Kilt", "aesthetic_tags": ["outfits"]},
			{"id": "greaves_armored", "label": "Armored Greaves", "aesthetic_tags": ["armor"]},
		],
	},
	{
		"id": "armor",
		"label": "Armor",
		"optional": true,
		"items":
		[
			{"id": "cuirass_plate", "label": "Plate Cuirass", "aesthetic_tags": ["armor"]},
			{
				"id": "armor_chainmail_tabard",
				"label": "Chainmail Tabard",
				"aesthetic_tags": ["armor"],
			},
			{
				"id": "armor_leather_brigandine",
				"label": "Leather Brigandine",
				"aesthetic_tags": ["armor"],
			},
			{
				"id": "harness_barbarian",
				"label": "Barbarian Harness",
				"aesthetic_tags": ["armor"],
			},
		],
	},
	{
		"id": "shoulders",
		"label": "Shoulders",
		"optional": true,
		"items":
		[
			{"id": "pauldrons_heroic", "label": "Heroic Pauldrons", "aesthetic_tags": ["armor"]},
			{
				"id": "mantle_fur_barbarian",
				"label": "Fur Mantle",
				"aesthetic_tags": ["armor", "cloaks_boots"],
			},
			{
				"id": "scarf_adventurer",
				"label": "Adventurer Scarf",
				"aesthetic_tags": ["outfits", "cloaks_boots"],
			},
		],
	},
	{
		"id": "hands",
		"label": "Wrists & Gloves",
		"optional": true,
		"items":
		[
			{"id": "bracers_armored", "label": "Armored Bracers", "aesthetic_tags": ["armor"]},
			{
				"id": "gloves_gauntlets",
				"label": "Gauntlets",
				"aesthetic_tags": ["armor", "outfits"],
			},
		],
	},
	{
		"id": "outer",
		"label": "Cloaks & Coats",
		"optional": true,
		"items":
		[
			{"id": "cloak_traveler", "label": "Traveler Cloak", "aesthetic_tags": ["cloaks_boots"]},
			{
				"id": "cape_short_shoulder",
				"label": "Shoulder Cape",
				"aesthetic_tags": ["cloaks_boots"],
			},
			{
				"id": "coat_tactical",
				"label": "Tactical Coat",
				"aesthetic_tags": ["cloaks_boots", "outfits"],
			},
		],
	},
	{
		"id": "feet",
		"label": "Footwear",
		"optional": true,
		"items":
		[
			{
				"id": "boots_leather",
				"label": "Leather Boots",
				"aesthetic_tags": ["cloaks_boots", "outfits"],
			},
			{
				"id": "sandals_traveler",
				"label": "Traveler Sandals",
				"aesthetic_tags": ["cloaks_boots", "outfits"],
			},
			{
				"id": "sabatons_plate",
				"label": "Plate Sabatons",
				"aesthetic_tags": ["cloaks_boots", "armor"],
			},
		],
	},
	{
		"id": "prosthetic_arm_r",
		"label": "Right Arm Prosthetic",
		"optional": true,
		"assistive_aid": true,
		"items":
		[
			{"id": "prosthetic_arm_hook_r", "label": "Wood & Iron Hook"},
			{"id": "prosthetic_arm_steel_r", "label": "Forged Steel"},
			{"id": "prosthetic_arm_clockwork_r", "label": "Clockwork Brass"},
			{"id": "prosthetic_arm_bionic_r", "label": "Carbon Bionic"},
		],
	},
	{
		"id": "prosthetic_arm_l",
		"label": "Left Arm Prosthetic",
		"optional": true,
		"assistive_aid": true,
		"items":
		[
			{"id": "prosthetic_arm_hook_l", "label": "Wood & Iron Hook"},
			{"id": "prosthetic_arm_steel_l", "label": "Forged Steel"},
			{"id": "prosthetic_arm_clockwork_l", "label": "Clockwork Brass"},
			{"id": "prosthetic_arm_bionic_l", "label": "Carbon Bionic"},
		],
	},
	{
		"id": "prosthetic_leg_r",
		"label": "Right Leg Prosthetic",
		"optional": true,
		"assistive_aid": true,
		"items":
		[
			{"id": "prosthetic_leg_peg_r", "label": "Carved Peg Leg"},
			{"id": "prosthetic_leg_steel_r", "label": "Forged Steel"},
			{"id": "prosthetic_leg_clockwork_r", "label": "Clockwork Brass"},
			{"id": "prosthetic_leg_blade_r", "label": "Running Blade"},
		],
	},
	{
		"id": "prosthetic_leg_l",
		"label": "Left Leg Prosthetic",
		"optional": true,
		"assistive_aid": true,
		"items":
		[
			{"id": "prosthetic_leg_peg_l", "label": "Carved Peg Leg"},
			{"id": "prosthetic_leg_steel_l", "label": "Forged Steel"},
			{"id": "prosthetic_leg_clockwork_l", "label": "Clockwork Brass"},
			{"id": "prosthetic_leg_blade_l", "label": "Running Blade"},
		],
	},
]

## Skinned single-sided L/R prosthetic garment slots (Wave 12B).
const PROSTHETIC_SLOT_IDS: PackedStringArray = [
	"prosthetic_arm_l",
	"prosthetic_arm_r",
	"prosthetic_leg_l",
	"prosthetic_leg_r",
]

## Shared 512x512 L8 UV0 cutout masks for single-sided L/R prosthetics (0% pairwise overlap).
const PROSTHETIC_MASK_PATHS: Dictionary = {
	"prosthetic_arm_l": "res://assets/materials/prosthetic_masks/mask_cutout_arm_l.png",
	"prosthetic_arm_r": "res://assets/materials/prosthetic_masks/mask_cutout_arm_r.png",
	"prosthetic_leg_l": "res://assets/materials/prosthetic_masks/mask_cutout_leg_l.png",
	"prosthetic_leg_r": "res://assets/materials/prosthetic_masks/mask_cutout_leg_r.png",
}

## Rigid 1-bone prop slot definitions (items are merged dynamically from PropCatalog).
const PROP_SLOTS: Array[Dictionary] = [
	{"id": "weapon_main", "label": "Main Hand", "optional": true},
	{"id": "weapon_offhand", "label": "Off-Hand", "optional": true},
	{"id": "back_item", "label": "Back & Packs", "optional": true},
	{"id": "head", "label": "Headgear Props", "optional": true},
	{"id": "face_accessory", "label": "Face Accessories", "optional": true},
	{"id": "ear_accessory", "label": "Ear & Hearing", "optional": true},
	{"id": "head_feature", "label": "Horns & Features", "optional": true},
	{"id": "aid_body", "label": "Body & Medical Gear", "optional": true},
	{"id": "aid_crutch_r", "label": "Right Crutch", "optional": true},
	{"id": "aid_crutch_l", "label": "Left Crutch", "optional": true},
	{"id": "mobility_chair", "label": "Mobility Chair", "optional": true, "assistive_aid": true},
]

const VALID_PROP_SLOT_IDS: PackedStringArray = [
	"weapon_main",
	"weapon_offhand",
	"back_item",
	"head",
	"face_accessory",
	"ear_accessory",
	"head_feature",
	"aid_body",
	"aid_crutch_r",
	"aid_crutch_l",
	"mobility_chair",
	"hip_item",
]

## Slots reserved exclusively for mobility, prosthetic, or medical assistive aids.
## Ethical randomizer policy: surprise_recipe() NEVER populates these slots.
const ASSISTIVE_SLOT_IDS: PackedStringArray = [
	"aid_body",
	"aid_crutch_r",
	"aid_crutch_l",
	"mobility_chair",
	"prosthetic_arm_l",
	"prosthetic_arm_r",
	"prosthetic_leg_l",
	"prosthetic_leg_r",
]

## Legacy face_accessory prop IDs migrated cleanly into ear_accessory on load.
const LEGACY_FACE_TO_EAR_PROP_IDS: PackedStringArray = [
	"earrings_hoop",
	"aid_hearing_aids",
	"aid_cochlear_implant",
]

## Zero-geometry UV2 face detail marks (1..16 index matches face_marks_atlas.png 4x4 grid).
const FACE_MARK_DEFS: Array[Dictionary] = [
	{"id": "scar_eye", "label": "Eye Scar", "index": 1, "default_color": "#b0564e"},
	{"id": "scar_cheek", "label": "Cheek Scar", "index": 2, "default_color": "#b0564e"},
	{"id": "freckles", "label": "Freckles", "index": 3, "default_color": "#8c563a"},
	{"id": "blush_rosy", "label": "Rosy Blush", "index": 4, "default_color": "#d46a60"},
	{"id": "warpaint_stripes", "label": "Tribal Paint", "index": 5, "default_color": "#b63c34"},
	{"id": "warpaint_arcane", "label": "Arcane Rune", "index": 6, "default_color": "#6458d8"},
	{"id": "beauty_mark", "label": "Beauty Mark", "index": 7, "default_color": "#422b24"},
	{"id": "nose_bandage", "label": "Nose Bandage", "index": 8, "default_color": "#efe4ce"},
	{"id": "vitiligo_face", "label": "Vitiligo", "index": 9, "default_color": "#f0ddd0"},
	{"id": "birthmark_cheek", "label": "Birthmark", "index": 10, "default_color": "#945a4c"},
	{"id": "scar_burn_temple", "label": "Temple Scar", "index": 11, "default_color": "#a85c52"},
	{
		"id": "cultural_bindi_tilak",
		"label": "Bindi / Tilak",
		"index": 12,
		"default_color": "#b8322a"
	},
	{"id": "cultural_kohl_dots", "label": "Kohl Dots", "index": 13, "default_color": "#362824"},
	{
		"id": "cultural_henna_brows",
		"label": "Henna Filigree",
		"index": 14,
		"default_color": "#7e3d24"
	},
	{"id": "freckles_heavy", "label": "Full Freckles", "index": 15, "default_color": "#844e34"},
	{"id": "laugh_lines_age", "label": "Laugh Lines", "index": 16, "default_color": "#2c1810"},
]

const DEFAULT_FACE_STYLE := "minimal_mini"

## Selectable H4 planar tabletop 2D face styles (layers 0..2 in MaterialLibrary Texture2DArray).
const FACE_STYLES: Array[Dictionary] = [
	{
		"id": "minimal_mini",
		"label": "Minimalist",
		"description": "Hand-painted tapered walnut-oval mini eyes, gouache brows, and warm smile.",
		"layer": 0,
		"atlas": "res://assets/materials/face_atlas_2d.png",
		"mask": "res://assets/materials/face_atlas_2d_mask.png",
	},
	{
		"id": "graphic_cel",
		"label": "Graphic Cel",
		"description": "Calligraphic winged lashes, multi-layered painted irises, and wedge nose.",
		"layer": 1,
		"atlas": "res://assets/materials/face_atlas_2d_graphic_cel.png",
		"mask": "res://assets/materials/face_atlas_2d_graphic_cel_mask.png",
	},
	{
		"id": "sculpted_iconic",
		"label": "Iconic",
		"description": "Hand-inked storybook woodblock eyes in velvety warm-umber orbital sockets.",
		"layer": 2,
		"atlas": "res://assets/materials/face_atlas_2d_sculpted_iconic.png",
		"mask": "res://assets/materials/face_atlas_2d_sculpted_iconic_mask.png",
	},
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
	"hat_wizard": "tuck",
	"hat_kippah": "keep",
	"hat_wide_brim": "tuck",
	"hat_tricorn": "tuck",
	"hat_feathered_cap": "tuck",
	"hat_kufi": "tuck",
	"hood_ranger": "hood_front",
	"cloak_hooded": "hood_front",
	"helm_open_sallet": "hide",
	"helm_horned_viking": "hide",
	"head_hijab": "hide",
	"head_turban": "hide",
	"head_dastar": "hide",
	"head_keffiyeh": "hide",
	"head_headwrap": "hide",
}

## Hairstyles with tall crowns suppressed when headgear declares `hair_mode == "tuck"`.
const TALL_CROWN_HAIR_IDS: PackedStringArray = [
	"hair_ponytail",
	"hair_mohawk",
	"hair_top_bun",
	"hair_curly_afro",
	"hair_afro_puffs",
]

## Fallback flowing garments receiving inertia hem sway & supine down01 floor clamping
## (dynamic GarmentCatalog manifests also declare `flowing: true`).
const FLOWING_GARMENT_IDS: PackedStringArray = [
	"cloak_traveler",
	"cape_short_shoulder",
	"robe_archmage",
	"dress_pleated",
	"kilt_highland",
	"coat_tactical",
	"coat_noble",
	"torso_kaftan",
	"torso_kimono",
	"torso_hanfu",
	"outer_poncho",
	"legs_hakama",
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

## Curated warm sunlit storybook gouache color slots (10 skin tones; 7 swatches for other slots).
const COLOR_SLOTS: Array[Dictionary] = [
	{
		"id": "skin",
		"label": "Skin",
		"default": "#e0ae88",
		"swatches":
		[
			"#f2d2bc",
			"#ecc5a8",
			"#e0ae88",
			"#d49f79",
			"#b37856",
			"#8a583b",
			"#5b3724",
			"#3b2318",
			"#a8ba9e",
			"#9eaac4",
		],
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

## Fallback semantic material-name -> color-slot map for the 47 baseline garments.
## GarmentCatalog and PropCatalog manifests declare `material_roles` directly so new
## Wave 12A/12B/13 garments and rigid props require zero entries here.
const MATERIAL_COLOR_ROLES: Dictionary = {
	# Hair & Facial Hair
	"HairShortCrop": "hair",
	"HairLongFlowing": "hair",
	"HairPonytail": "hair",
	"HairBobPageboy": "hair",
	"HairBraidsTwin": "hair",
	"HairCurlyAfro": "hair",
	"HairMohawk": "hair",
	"HairShavedBuzz": "hair",
	"HairSideSwept": "hair",
	"HairTopBun": "hair",
	"HairWavyLong": "hair",
	"HairTie": "secondary",
	"HairBraidsTie": "secondary",
	"HairTopBunTie": "secondary",
	"BeardHair": "hair",
	"BeardBraidedDwarf": "hair",
	"BeardGoatee": "hair",
	"BeardHandlebar": "hair",
	"BeardStubble": "hair",
	"BraidClaspGold": "accent",
	# Skinned Clothing, Armor & Accessories
	"TunicCloth": "primary",
	"TunicTrim": "accent",
	"TunicBuckle": "accent",
	"RobeFabric": "primary",
	"RobeTrim": "accent",
	"RobeSash": "secondary",
	"JerkinLeather": "leather",
	"JerkinTrim": "primary",
	"JerkinBuckle": "accent",
	"DoubletCloth": "primary",
	"DoubletPuff": "secondary",
	"DoubletTrim": "accent",
	"ShirtCloth": "primary",
	"ShirtApron": "secondary",
	"ShirtCord": "leather",
	"NobleCoatFabric": "primary",
	"NobleCoatLapel": "secondary",
	"NobleCoatTrim": "accent",
	"MonkWrapCloth": "primary",
	"MonkSash": "secondary",
	"MonkTrim": "accent",
	"FlightsuitShell": "primary",
	"FlightsuitPanels": "secondary",
	"FlightsuitPiping": "accent",
	"TrousersCloth": "secondary",
	"TrousersBelt": "leather",
	"DressFabric": "primary",
	"DressBelt": "leather",
	"KiltFabric": "secondary",
	"KiltBelt": "leather",
	"KiltHardware": "accent",
	"GreavesCloth": "secondary",
	"GreavesSteel": "metal",
	"GreavesTrim": "accent",
	"CuirassSteel": "metal",
	"CuirassTrim": "accent",
	"CuirassStraps": "leather",
	"TabardCloth": "primary",
	"ChainmailSteel": "metal",
	"TabardTrim": "accent",
	"BrigandineLeather": "leather",
	"BrigandineStraps": "secondary",
	"BrigandineStuds": "accent",
	"HarnessLeather": "leather",
	"HarnessMedallion": "accent",
	"HarnessIron": "metal",
	"PauldronArmor": "metal",
	"PauldronTrim": "accent",
	"MantleFur": "secondary",
	"MantleLeather": "leather",
	"MantleClasp": "accent",
	"ScarfCloth": "secondary",
	"ScarfTrim": "accent",
	"BracerPlate": "metal",
	"BracerTrim": "accent",
	"GauntletPlate": "metal",
	"GauntletLeather": "leather",
	"GauntletTrim": "accent",
	"CloakFabric": "secondary",
	"CloakClasp": "accent",
	"CapeFabric": "secondary",
	"CapeTrim": "accent",
	"CapeClasp": "accent",
	"CoatShell": "primary",
	"CoatTrim": "accent",
	"BootsLeather": "leather",
	"BootsBuckle": "accent",
	"SandalsLeather": "leather",
	"SandalsBuckle": "accent",
	"SabatonsSteel": "metal",
	"SabatonsTrim": "accent",
	"SabatonsLeather": "leather",
	"WizardHatFelt": "primary",
	"WizardHatBand": "accent",
	"CircletGold": "accent",
	"CircletGem": "accent",
	"HoodCloth": "primary",
	"HoodTrim": "leather",
	"VisorFrame": "metal",
	"VisorLens": "accent",
}

## Maps garment_id -> material names belonging to all 47 skinned garments for semantic tinting.
const GARMENT_MATERIALS: Dictionary = {
	"armor_chainmail_tabard": ["TabardCloth", "ChainmailSteel", "TabardTrim"],
	"armor_leather_brigandine": ["BrigandineLeather", "BrigandineStraps", "BrigandineStuds"],
	"beard_braided_dwarf": ["BeardBraidedDwarf", "BraidClaspGold"],
	"beard_full": ["BeardHair"],
	"beard_goatee": ["BeardGoatee"],
	"beard_handlebar": ["BeardHandlebar"],
	"beard_stubble": ["BeardStubble"],
	"boots_leather": ["BootsLeather", "BootsBuckle"],
	"bracers_armored": ["BracerPlate", "BracerTrim"],
	"cape_short_shoulder": ["CapeFabric", "CapeTrim", "CapeClasp"],
	"circlet_royal": ["CircletGold", "CircletGem"],
	"cloak_traveler": ["CloakFabric", "CloakClasp"],
	"coat_noble": ["NobleCoatFabric", "NobleCoatLapel", "NobleCoatTrim"],
	"coat_tactical": ["CoatShell", "CoatTrim"],
	"cuirass_plate": ["CuirassSteel", "CuirassTrim", "CuirassStraps"],
	"doublet_bard": ["DoubletCloth", "DoubletPuff", "DoubletTrim"],
	"dress_pleated": ["DressFabric", "DressBelt"],
	"flightsuit_scifi": ["FlightsuitShell", "FlightsuitPanels", "FlightsuitPiping"],
	"gloves_gauntlets": ["GauntletPlate", "GauntletLeather", "GauntletTrim"],
	"greaves_armored": ["GreavesCloth", "GreavesSteel", "GreavesTrim"],
	"hair_bob_pageboy": ["HairBobPageboy"],
	"hair_braids_twin": ["HairBraidsTwin", "HairBraidsTie"],
	"hair_curly_afro": ["HairCurlyAfro"],
	"hair_long_flowing": ["HairLongFlowing"],
	"hair_mohawk": ["HairMohawk"],
	"hair_ponytail": ["HairPonytail", "HairTie"],
	"hair_shaved_buzz": ["HairShavedBuzz"],
	"hair_short_crop": ["HairShortCrop"],
	"hair_side_swept": ["HairSideSwept"],
	"hair_top_bun": ["HairTopBun", "HairTopBunTie"],
	"hair_wavy_long": ["HairWavyLong"],
	"harness_barbarian": ["HarnessLeather", "HarnessMedallion", "HarnessIron"],
	"hat_wizard": ["WizardHatFelt", "WizardHatBand"],
	"hood_ranger": ["HoodCloth", "HoodTrim"],
	"jerkin_ranger": ["JerkinLeather", "JerkinTrim", "JerkinBuckle"],
	"kilt_highland": ["KiltFabric", "KiltBelt", "KiltHardware"],
	"mantle_fur_barbarian": ["MantleFur", "MantleLeather", "MantleClasp"],
	"pauldrons_heroic": ["PauldronArmor", "PauldronTrim"],
	"robe_archmage": ["RobeFabric", "RobeTrim", "RobeSash"],
	"sabatons_plate": ["SabatonsSteel", "SabatonsTrim", "SabatonsLeather"],
	"sandals_traveler": ["SandalsLeather", "SandalsBuckle"],
	"scarf_adventurer": ["ScarfCloth", "ScarfTrim"],
	"shirt_villager": ["ShirtCloth", "ShirtApron", "ShirtCord"],
	"trousers_basic": ["TrousersCloth", "TrousersBelt"],
	"tunic_basic": ["TunicCloth", "TunicTrim", "TunicBuckle"],
	"visor_scifi": ["VisorFrame", "VisorLens"],
	"wrap_monk": ["MonkWrapCloth", "MonkSash", "MonkTrim"],
}
