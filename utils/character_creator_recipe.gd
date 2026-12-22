class_name CharacterCreatorRecipe
extends RefCounted

## Pure tabletop miniature recipe, simplified macro-slider mapper, and archetype
## catalog for MPFB2 characters (format 2, engine "mpfb2").
##
## Coexists beside AvatarRecipe (format 1) inside TokenPlacement, TokenState,
## AvatarLibrary, and BoardToken.avatar_recipe. Zero runtime references to
## CharacterAssembler or addons/character_creator/ so it remains pure data/math
## and can be loaded lazily by path without growing the startup script graph.

const FORMAT := 2
const ENGINE := "mpfb2"
const DEFAULT_ARCHETYPE := "paladin"
const DEFAULT_STANCE := "battlewait01"
const DEFAULT_BASE_STYLE := "stone"

## Sculpted miniature round plinth dimensions (meters). Wide enough to keep all stances'
## boots solidly inside the beveled rim on both the creator turntable and tabletop board.
const BASE_DIAMETER_M := 1.02
const BASE_HEIGHT_M := 0.060

## Immutable miniature proportions & stylized eye baseline.
## ALWAYS stamped last in resolve_morphs(); no slider or raw JSON can alter them.
const LOCKED_MINI_DEFAULTS: Dictionary = {
	"style_miniature": 1.0,
	"head_large": 0.25,
	"eyes_stylized": 0.90,
	"eye_size_large": 0.30,
}

## Seven concise archetype & body-type macro sliders (zero granular body-part sliders).
const SLIDER_DEFS: Array[Dictionary] = [
	{
		"id": "build",
		"label": "Build",
		"low_label": "Slender",
		"high_label": "Heavy",
		"min": -1.0,
		"max": 1.0,
		"default": 0.0,
		"step": 0.05,
		"focus": "body",
	},
	{
		"id": "stature",
		"label": "Stature",
		"low_label": "Short",
		"high_label": "Tall",
		"min": -1.0,
		"max": 1.0,
		"default": 0.0,
		"step": 0.05,
		"focus": "body",
	},
	{
		"id": "power",
		"label": "Power",
		"low_label": "Lithe",
		"high_label": "Heroic",
		"min": 0.0,
		"max": 1.0,
		"default": 0.25,
		"step": 0.05,
		"focus": "body",
	},
	{
		"id": "frame",
		"label": "Frame",
		"low_label": "Feminine",
		"high_label": "Masculine",
		"min": -1.0,
		"max": 1.0,
		"default": 0.0,
		"step": 0.05,
		"focus": "body",
	},
	{
		"id": "lineage",
		"label": "Lineage",
		"low_label": "Elven",
		"mid_label": "Human",
		"high_label": "Stout",
		"min": -1.0,
		"max": 1.0,
		"default": 0.0,
		"step": 0.05,
		"focus": "face",
	},
	{
		"id": "age",
		"label": "Age",
		"low_label": "Youthful",
		"high_label": "Seasoned",
		"min": -1.0,
		"max": 1.0,
		"default": 0.0,
		"step": 0.05,
		"focus": "face",
	},
	{
		"id": "demeanor",
		"label": "Demeanor",
		"low_label": "Fierce",
		"high_label": "Warm",
		"min": -1.0,
		"max": 1.0,
		"default": 0.0,
		"step": 0.05,
		"focus": "face",
	},
]

## Six tabletop miniature archetype templates.
const ARCHETYPE_DEFS: Array[Dictionary] = [
	{
		"id": "paladin",
		"label": "Paladin",
		"description": "Heroic armored champion with royal circlet, plate cuirass, and cloak.",
		"sliders":
		{
			"build": 0.15,
			"stature": 0.25,
			"power": 0.85,
			"frame": 0.45,
			"lineage": 0.0,
			"age": 0.10,
			"demeanor": -0.15,
		},
		"garments":
		{
			"hair": "hair_short_crop",
			"head": "circlet_royal",
			"torso": "tunic_basic",
			"legs": "trousers_basic",
			"armor": "cuirass_plate",
			"shoulders": "pauldrons_heroic",
			"outer": "cloak_traveler",
			"feet": "boots_leather",
		},
		"colors":
		{
			"skin": "#d1a687",
			"eyes": "#3d85db",
			"hair": "#47301c",
			"primary": "#28478a",
			"secondary": "#2a3b68",
			"accent": "#e0b842",
			"metal": "#8f99a8",
			"leather": "#4a2e1c",
		},
		"stance": "pose_heroic",
		"base_style": "stone",
	},
	{
		"id": "archmage",
		"label": "Elven Archmage",
		"description": "Slender arcane scholar with elven features, wizard hat, and flowing robe.",
		"sliders":
		{
			"build": -0.45,
			"stature": 0.50,
			"power": 0.10,
			"frame": -0.35,
			"lineage": -0.95,
			"age": 0.20,
			"demeanor": 0.15,
		},
		"garments":
		{
			"hair": "hair_long_flowing",
			"head": "hat_wizard",
			"torso": "robe_archmage",
			"feet": "boots_leather",
		},
		"colors":
		{
			"skin": "#ebd4c2",
			"eyes": "#8f57e6",
			"hair": "#d6d1c7",
			"primary": "#3d2470",
			"secondary": "#8a2e9e",
			"accent": "#e0b33d",
			"metal": "#d9b343",
			"leather": "#33243d",
		},
		"stance": "cast_spell",
		"base_style": "brass",
	},
	{
		"id": "stout_dwarf",
		"label": "Stout Dwarf",
		"description": "Broad-shouldered dwarven vanguard with full beard and forged armor.",
		"sliders":
		{
			"build": 0.55,
			"stature": -0.55,
			"power": 0.80,
			"frame": 0.75,
			"lineage": 0.95,
			"age": 0.35,
			"demeanor": -0.45,
		},
		"garments":
		{
			"facial_hair": "beard_full",
			"torso": "tunic_basic",
			"legs": "trousers_basic",
			"armor": "cuirass_plate",
			"shoulders": "pauldrons_heroic",
			"hands": "bracers_armored",
			"feet": "boots_leather",
		},
		"colors":
		{
			"skin": "#cc997a",
			"eyes": "#bd7a2e",
			"hair": "#943d1a",
			"primary": "#702924",
			"secondary": "#3d342e",
			"accent": "#c28a3d",
			"metal": "#5c575c",
			"leather": "#3b2417",
		},
		"stance": "battlewait01",
		"base_style": "stone",
	},
	{
		"id": "tavern_bard",
		"label": "Tavern Bard",
		"description":
		"Warm, charismatic minstrel in crimson tunic, pleated skirt, and flowing auburn hair.",
		"sliders":
		{
			"build": -0.15,
			"stature": 0.05,
			"power": 0.25,
			"frame": -0.25,
			"lineage": -0.15,
			"age": -0.25,
			"demeanor": 0.75,
		},
		"garments":
		{
			"hair": "hair_long_flowing",
			"torso": "tunic_basic",
			"legs": "dress_pleated",
			"feet": "boots_leather",
		},
		"colors":
		{
			"skin": "#d6a88a",
			"eyes": "#529e5c",
			"hair": "#943d1a",
			"primary": "#8f2938",
			"secondary": "#245738",
			"accent": "#e0b842",
			"metal": "#d1a342",
			"leather": "#522e1a",
		},
		"stance": "pose_relaxed",
		"base_style": "wood",
	},
	{
		"id": "woodland_ranger",
		"label": "Woodland Ranger",
		"description": "Nimble frontier tracker in pine cloak, armored bracers, and boots.",
		"sliders":
		{
			"build": -0.25,
			"stature": 0.20,
			"power": 0.50,
			"frame": -0.10,
			"lineage": -0.60,
			"age": 0.0,
			"demeanor": -0.10,
		},
		"garments":
		{
			"hair": "hair_ponytail",
			"torso": "tunic_basic",
			"legs": "trousers_basic",
			"outer": "cloak_traveler",
			"hands": "bracers_armored",
			"feet": "boots_leather",
		},
		"colors":
		{
			"skin": "#c99a78",
			"eyes": "#4a8c52",
			"hair": "#3b2618",
			"primary": "#2e5434",
			"secondary": "#38472e",
			"accent": "#b88c42",
			"metal": "#61665e",
			"leather": "#422a18",
		},
		"stance": "battlewait01",
		"base_style": "wood",
	},
	{
		"id": "scifi_scout",
		"label": "Sci-Fi Scout",
		"description": "Sleek recon operative in tactical trench coat, visor, and bracers.",
		"sliders":
		{
			"build": -0.30,
			"stature": 0.15,
			"power": 0.45,
			"frame": 0.0,
			"lineage": 0.0,
			"age": -0.15,
			"demeanor": -0.20,
		},
		"garments":
		{
			"hair": "hair_short_crop",
			"accessory": "visor_scifi",
			"torso": "tunic_basic",
			"legs": "trousers_basic",
			"outer": "coat_tactical",
			"hands": "bracers_armored",
			"feet": "boots_leather",
		},
		"colors":
		{
			"skin": "#bd8f70",
			"eyes": "#2ecce6",
			"hair": "#1f242e",
			"primary": "#212633",
			"secondary": "#2e3342",
			"accent": "#24c7f0",
			"metal": "#333845",
			"leather": "#1f2430",
		},
		"stance": "idle",
		"base_style": "stone",
	},
]

## Grouped wardrobe slots covering all 17 synced garments for the creator UI.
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

## Curated painterly color slots & swatches for the creator UI.
const COLOR_SLOTS: Array[Dictionary] = [
	{
		"id": "skin",
		"label": "Skin",
		"default": "#d6ab8c",
		"swatches": ["#f2dfd0", "#ebd4c2", "#d6ab8c", "#c69270", "#9c6748", "#6b432e", "#b5c4b0"],
	},
	{
		"id": "eyes",
		"label": "Eyes",
		"default": "#4a84c4",
		"swatches": ["#4a84c4", "#529e5c", "#bd7a2e", "#8f57e6", "#5e3d28", "#2ecce6", "#c4453d"],
	},
	{
		"id": "hair",
		"label": "Hair & Brows",
		"default": "#47301c",
		"swatches": ["#1f242e", "#47301c", "#7c4724", "#943d1a", "#c99c4a", "#d6d1c7", "#4f3269"],
	},
	{
		"id": "primary",
		"label": "Primary Outfit",
		"default": "#28478a",
		"swatches": ["#28478a", "#702924", "#2e5434", "#3d2470", "#8f2938", "#4d453b", "#212633"],
	},
	{
		"id": "secondary",
		"label": "Cloak & Trousers",
		"default": "#384052",
		"swatches": ["#384052", "#245738", "#4a3b2c", "#662945", "#8a2e9e", "#3d342e", "#2b3d59"],
	},
	{
		"id": "accent",
		"label": "Trim & Accent",
		"default": "#e0b842",
		"swatches": ["#e0b842", "#c28a3d", "#c94c4c", "#24c7f0", "#d4d0c5", "#5cb874", "#b569d6"],
	},
	{
		"id": "metal",
		"label": "Armor Metal",
		"default": "#8f99a8",
		"swatches": ["#8f99a8", "#5c575c", "#c29b48", "#333845", "#a36c45", "#76877e", "#b8c2cf"],
	},
	{
		"id": "leather",
		"label": "Leather & Boots",
		"default": "#4a2e1c",
		"swatches": ["#4a2e1c", "#6b3e24", "#2e2018", "#33243d", "#1f2430", "#7d5a3b", "#8c5a32"],
	},
]

## Semantic material-name -> color-slot map covering all 17 garments.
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
	"CuirassSteel": "metal",
	"PauldronArmor": "metal",
	"BracerPlate": "metal",
	"VisorFrame": "metal",
	"BootsLeather": "leather",
	"TrousersBelt": "leather",
	"DressBelt": "leather",
	"CuirassStraps": "leather",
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


## True when `data` is an MPFB2 character creator recipe Dictionary.
static func is_mpfb2_recipe(data: Variant) -> bool:
	if not data is Dictionary:
		return false
	var d := data as Dictionary
	return String(d.get("engine", "")) == ENGINE


## Default MPFB2 character recipe (Paladin archetype).
static func default_recipe() -> Dictionary:
	return from_archetype(DEFAULT_ARCHETYPE)


## Builds a normalized MPFB2 recipe from one of the 6 archetype templates.
## Falls back to DEFAULT_ARCHETYPE when `archetype_id` is unknown.
static func from_archetype(archetype_id: String) -> Dictionary:
	var arch := archetype_def(archetype_id)
	if arch.is_empty():
		arch = archetype_def(DEFAULT_ARCHETYPE)
	return normalized(
		{
			"format": FORMAT,
			"engine": ENGINE,
			"archetype": String(arch.get("id", DEFAULT_ARCHETYPE)),
			"sliders": (arch.get("sliders", {}) as Dictionary).duplicate(true),
			"garments": (arch.get("garments", {}) as Dictionary).duplicate(true),
			"colors": (arch.get("colors", {}) as Dictionary).duplicate(true),
			"garment_material_tints": {},
			"stance": String(arch.get("stance", DEFAULT_STANCE)),
			"base_style": String(arch.get("base_style", DEFAULT_BASE_STYLE)),
		}
	)


## Returns a copy of the archetype definition for `archetype_id`, or empty if not found.
static func archetype_def(archetype_id: String) -> Dictionary:
	for entry in ARCHETYPE_DEFS:
		if String(entry.get("id", "")) == archetype_id:
			return entry.duplicate(true)
	return {}


## Returns a copy of the slider definition for `slider_id`, or empty if not found.
static func slider_def(slider_id: String) -> Dictionary:
	for entry in SLIDER_DEFS:
		if String(entry.get("id", "")) == slider_id:
			return entry.duplicate(true)
	return {}


## Returns a copy of the base style definition for `base_style_id`, or stone if unknown.
static func base_style_def(base_style_id: String) -> Dictionary:
	for entry in BASE_STYLE_DEFS:
		if String(entry.get("id", "")) == base_style_id:
			return entry.duplicate(true)
	for entry in BASE_STYLE_DEFS:
		if String(entry.get("id", "")) == DEFAULT_BASE_STYLE:
			return entry.duplicate(true)
	return BASE_STYLE_DEFS[0].duplicate(true)


## Height of the sculpted round base plinth in meters (0.0 for "none").
static func base_height_m(base_style_id: String) -> float:
	return 0.0 if base_style_id == "none" else BASE_HEIGHT_M


## True when `stance_id` matches a supported tabletop stance or animation.
static func is_valid_stance(stance_id: String) -> bool:
	for entry in STANCE_DEFS:
		if String(entry.get("id", "")) == stance_id:
			return true
	return false


## True when `stance_id` is a static tabletop pose clip.
static func is_pose_stance(stance_id: String) -> bool:
	for entry in STANCE_DEFS:
		if String(entry.get("id", "")) == stance_id:
			return bool(entry.get("is_pose", false))
	return false


## Normalizes `recipe` to the canonical format-2 / engine-"mpfb2" JSON shape.
## Strips any unauthorized morph override fields and clamps all 7 macro sliders.
static func normalized(recipe: Dictionary) -> Dictionary:
	var archetype := String(recipe.get("archetype", DEFAULT_ARCHETYPE)).strip_edges()
	if archetype_def(archetype).is_empty():
		archetype = DEFAULT_ARCHETYPE

	var raw_sliders: Dictionary = (
		recipe.get("sliders", {}) as Dictionary if recipe.get("sliders") is Dictionary else {}
	)
	var sliders: Dictionary = {}
	for def in SLIDER_DEFS:
		var sid := String(def.id)
		sliders[sid] = _clamp_slider(raw_sliders.get(sid, def.default), def)

	var garments: Dictionary = {}
	var raw_garments: Variant = recipe.get("garments", {})
	if raw_garments is Dictionary:
		var slot_keys: Array = (raw_garments as Dictionary).keys()
		slot_keys.sort()
		for slot_v in slot_keys:
			var slot := String(slot_v).strip_edges()
			var gid := String((raw_garments as Dictionary)[slot_v]).strip_edges()
			if not slot.is_empty() and not gid.is_empty():
				garments[slot] = gid

	var raw_colors: Dictionary = (
		recipe.get("colors", {}) as Dictionary if recipe.get("colors") is Dictionary else {}
	)
	var colors: Dictionary = {}
	for cdef in COLOR_SLOTS:
		var cid := String(cdef.id)
		var fallback := Color.html(String(cdef.default))
		colors[cid] = color_to_hex(parse_color(raw_colors.get(cid, null), fallback))

	var mat_tints: Dictionary = {}
	var raw_mat_tints: Variant = recipe.get("garment_material_tints", {})
	if raw_mat_tints is Dictionary:
		var gids: Array = (raw_mat_tints as Dictionary).keys()
		gids.sort()
		for gid_v in gids:
			var sub_v: Variant = (raw_mat_tints as Dictionary)[gid_v]
			if not sub_v is Dictionary:
				continue
			var sub_out: Dictionary = {}
			var mnames: Array = (sub_v as Dictionary).keys()
			mnames.sort()
			for mname_v in mnames:
				var mname := String(mname_v).strip_edges()
				if mname.is_empty():
					continue
				var c := parse_color((sub_v as Dictionary)[mname_v], Color.WHITE)
				sub_out[mname] = color_to_hex(c)
			if not sub_out.is_empty():
				mat_tints[String(gid_v)] = sub_out

	var stance := String(recipe.get("stance", DEFAULT_STANCE)).strip_edges()
	if not is_valid_stance(stance):
		stance = DEFAULT_STANCE

	var base_style := String(recipe.get("base_style", DEFAULT_BASE_STYLE)).strip_edges()
	var valid_base := false
	for bdef in BASE_STYLE_DEFS:
		if String(bdef.id) == base_style:
			valid_base = true
			break
	if not valid_base:
		base_style = DEFAULT_BASE_STYLE

	return {
		"format": FORMAT,
		"engine": ENGINE,
		"archetype": archetype,
		"sliders": sliders,
		"garments": garments,
		"colors": colors,
		"garment_material_tints": mat_tints,
		"stance": stance,
		"base_style": base_style,
	}


## Maps the 7 macro sliders to clamped MPFB2 morph weights in [0.0, 1.0], then
## unconditionally applies LOCKED_MINI_DEFAULTS last so they can never be altered.
static func resolve_morphs(recipe: Dictionary) -> Dictionary:
	var raw_sliders: Dictionary = (
		recipe.get("sliders", {}) as Dictionary if recipe.get("sliders") is Dictionary else {}
	)
	var s := {}
	for def in SLIDER_DEFS:
		var sid := String(def.id)
		s[sid] = _clamp_slider(raw_sliders.get(sid, def.default), def)

	var morphs: Dictionary = {}

	# 1. Build (-1 Slender <-> +1 Heavy)
	var build := float(s["build"])
	if build < 0.0:
		_add_morph(morphs, "weight_thin", absf(build) * 0.85)
	elif build > 0.0:
		_add_morph(morphs, "weight_heavy", build * 0.75)
		_add_morph(morphs, "waist_wide", build * 0.35)

	# 2. Stature (-1 Short <-> +1 Tall)
	var stature := float(s["stature"])
	if stature < 0.0:
		_add_morph(morphs, "height_short", absf(stature) * 0.80)
	elif stature > 0.0:
		_add_morph(morphs, "height_tall", stature * 0.65)
		_add_morph(morphs, "legs_long", stature * 0.25)

	# 3. Power (0 Lithe <-> +1 Heroic)
	var power := float(s["power"])
	if power > 0.0:
		_add_morph(morphs, "muscle", power * 0.80)
		_add_morph(morphs, "shoulders_wide", power * 0.45)
		_add_morph(morphs, "style_heroic", power * 0.50)
		_add_morph(morphs, "hands_feet_large", power * 0.20)

	# 4. Frame (-1 Feminine <-> +1 Masculine)
	var frame := float(s["frame"])
	if frame < 0.0:
		var f := absf(frame)
		_add_morph(morphs, "gender_feminine", f * 0.90)
		_add_morph(morphs, "hips_wide", f * 0.30)
		_add_morph(morphs, "lips_full", f * 0.25)
	elif frame > 0.0:
		_add_morph(morphs, "gender_masculine", frame * 0.90)
		_add_morph(morphs, "shoulders_wide", frame * 0.25)
		_add_morph(morphs, "jaw_stylized", frame * 0.30)
		_add_morph(morphs, "brow_heavy", frame * 0.25)

	# 5. Lineage (-1 Elven <-> 0 Human <-> +1 Stout)
	var lineage := float(s["lineage"])
	if lineage < 0.0:
		var elf := absf(lineage)
		_add_morph(morphs, "ears_pointed_elf", elf * 0.95)
		_add_morph(morphs, "cheekbones_high", elf * 0.65)
		_add_morph(morphs, "chin_pointed", elf * 0.45)
		_add_morph(morphs, "eye_tilt_up", elf * 0.35)
		_add_morph(morphs, "brow_arched", elf * 0.35)
	elif lineage > 0.0:
		_add_morph(morphs, "style_stout_dwarf", lineage * 0.90)
		_add_morph(morphs, "nose_wide", lineage * 0.55)
		_add_morph(morphs, "brow_heavy", lineage * 0.55)
		_add_morph(morphs, "chin_prominent", lineage * 0.35)

	# 6. Age (-1 Youthful <-> +1 Seasoned)
	var age := float(s["age"])
	if age < 0.0:
		var young := absf(age)
		_add_morph(morphs, "age_younger", young * 0.75)
		_add_morph(morphs, "face_round", young * 0.30)
	elif age > 0.0:
		_add_morph(morphs, "age_older", age * 0.80)
		_add_morph(morphs, "face_gaunt", age * 0.25)

	# 7. Demeanor (-1 Fierce <-> +1 Warm)
	var demeanor := float(s["demeanor"])
	if demeanor < 0.0:
		var fierce := absf(demeanor)
		_add_morph(morphs, "expr_scowl", fierce * 0.65)
		_add_morph(morphs, "brow_heavy", fierce * 0.25)
	elif demeanor > 0.0:
		_add_morph(morphs, "expr_smile", demeanor * 0.65)
		_add_morph(morphs, "brow_arched", demeanor * 0.30)

	# Clamp every computed morph weight into [0.0, 1.0].
	for mid in morphs.keys():
		morphs[mid] = clampf(float(morphs[mid]), 0.0, 1.0)

	# ALWAYS enforce locked miniature defaults last — strictly immutable.
	for locked_id in LOCKED_MINI_DEFAULTS.keys():
		morphs[String(locked_id)] = float(LOCKED_MINI_DEFAULTS[locked_id])

	return morphs


## Resolves semantic color slots into Color instances (including derived eyebrows).
static func resolve_colors(recipe: Dictionary) -> Dictionary:
	var norm := normalized(recipe)
	var raw: Dictionary = norm.colors
	var out: Dictionary = {}
	for cdef in COLOR_SLOTS:
		var cid := String(cdef.id)
		out[cid] = parse_color(raw.get(cid, null), Color.html(String(cdef.default)))
	var hair_c: Color = out["hair"]
	out["eyebrows"] = hair_c.darkened(0.18)
	return out


## Expands semantic colors + optional explicit garment_material_tints overrides into
## CharacterAssembler's {garment_id -> {material_name -> Color}} dictionary.
static func resolve_garment_material_tints(recipe: Dictionary) -> Dictionary:
	var norm := normalized(recipe)
	var palette := resolve_colors(norm)
	var garments: Dictionary = norm.garments
	var overrides: Dictionary = norm.garment_material_tints
	var out: Dictionary = {}

	for slot in garments.keys():
		var gid := String(garments[slot])
		var mats: Array = GARMENT_MATERIALS.get(gid, [])
		var sub: Dictionary = {}
		for mat_name_v in mats:
			var mat_name := String(mat_name_v)
			var role := String(MATERIAL_COLOR_ROLES.get(mat_name, ""))
			if not role.is_empty() and palette.has(role):
				sub[mat_name] = palette[role] as Color
		if overrides.has(gid) and overrides[gid] is Dictionary:
			var ov: Dictionary = overrides[gid]
			for mat_name_v in ov.keys():
				var mname := String(mat_name_v)
				sub[mname] = parse_color(ov[mat_name_v], Color.WHITE)
		if not sub.is_empty():
			out[gid] = sub
	return out


## Parses a hex string, Color, RGBA Array, or {r, g, b, a} Dictionary into a Color.
static func parse_color(value: Variant, fallback: Color) -> Color:
	if value is Color:
		return value as Color
	if value is String:
		var s := (value as String).strip_edges()
		if not s.is_empty() and Color.html_is_valid(s):
			return Color.html(s)
		return fallback
	if value is Array:
		var arr := value as Array
		if arr.size() >= 4:
			return Color(float(arr[0]), float(arr[1]), float(arr[2]), float(arr[3]))
		if arr.size() == 3:
			return Color(float(arr[0]), float(arr[1]), float(arr[2]), 1.0)
	if value is Dictionary:
		var d := value as Dictionary
		if d.has("r") and d.has("g") and d.has("b"):
			return Color(float(d["r"]), float(d["g"]), float(d["b"]), float(d.get("a", 1.0)))
	return fallback


## Formats a Color as a lowercase #rrggbb hex string.
static func color_to_hex(color: Color) -> String:
	return "#" + color.to_html(false).to_lower()


static func _clamp_slider(value: Variant, def: Dictionary) -> float:
	var min_v := float(def.min)
	var max_v := float(def.max)
	var fallback := float(def.default)
	if not (value is float or value is int):
		return clampf(fallback, min_v, max_v)
	var v := float(value)
	if is_nan(v):
		return clampf(fallback, min_v, max_v)
	return clampf(v, min_v, max_v)


static func _add_morph(morphs: Dictionary, morph_id: String, delta: float) -> void:
	if delta <= 0.0:
		return
	morphs[morph_id] = float(morphs.get(morph_id, 0.0)) + delta
