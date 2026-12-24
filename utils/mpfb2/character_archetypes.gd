class_name CharacterArchetypes
extends RefCounted

## Curated tabletop miniature archetype templates for MPFB2 CharacterCreatorRecipe.
## Kept separate from utils/character_creator_recipe.gd so recipe logic stays compact
## and future Wave 10 archetypes can be added cleanly without growing the core script.
## Loaded only from CharacterCreatorRecipe (lazy-loaded by path; +0 boot_graph scripts).

const ARCHETYPE_DEFS: Array[Dictionary] = [
	{
		"id": "paladin",
		"label": "Paladin",
		"description": "Heroic armored champion with royal circlet, plate cuirass, and cloak.",
		"sliders":
		{
			"build": 0.15,
			"stature": 0.10,
			"power": 0.80,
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
		"props": {},
		"face_mark": "",
		"colors":
		{
			"skin": "#e0ae88",
			"eyes": "#2d7be0",
			"hair": "#5c3b22",
			"primary": "#3864b4",
			"secondary": "#435d8f",
			"accent": "#e8c04e",
			"metal": "#98a8bc",
			"leather": "#6e462a",
			"wood": "#7a4e2d",
			"face_mark": "#a84438",
		},
		"stance": "pose_heroic",
		"base_style": "none",
	},
	{
		"id": "archmage",
		"label": "Elven Archmage",
		"description": "Slender arcane scholar with elven features, wizard hat, and flowing robe.",
		"sliders":
		{
			"build": -0.45,
			"stature": 0.40,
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
		"props": {},
		"face_mark": "",
		"colors":
		{
			"skin": "#ecc5a8",
			"eyes": "#8b4ee8",
			"hair": "#ddd6c8",
			"primary": "#5b3f8c",
			"secondary": "#8c4a8a",
			"accent": "#e8bc4a",
			"metal": "#e2b84a",
			"leather": "#543d5e",
			"wood": "#6b4832",
			"face_mark": "#7a58c8",
		},
		"stance": "cast_spell",
		"base_style": "none",
	},
	{
		"id": "stout_dwarf",
		"label": "Stout Dwarf",
		"description": "Broad-shouldered dwarven vanguard with full beard and forged armor.",
		"sliders":
		{
			"build": 0.50,
			"stature": -0.50,
			"power": 0.75,
			"frame": 0.70,
			"lineage": 0.90,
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
		"props": {},
		"face_mark": "",
		"colors":
		{
			"skin": "#d8a07c",
			"eyes": "#c97e28",
			"hair": "#a84820",
			"primary": "#9c4338",
			"secondary": "#5c4d42",
			"accent": "#d99d44",
			"metal": "#7c777c",
			"leather": "#643e28",
			"wood": "#754b2c",
			"face_mark": "#9c3e34",
		},
		"stance": "battlewait01",
		"base_style": "none",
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
		"props": {},
		"face_mark": "",
		"colors":
		{
			"skin": "#e2b18d",
			"eyes": "#3fa856",
			"hair": "#a44a22",
			"primary": "#b8444a",
			"secondary": "#3e7852",
			"accent": "#ecc24e",
			"metal": "#d8aa4c",
			"leather": "#744428",
			"wood": "#8a5832",
			"face_mark": "#c8685c",
		},
		"stance": "pose_relaxed",
		"base_style": "none",
	},
	{
		"id": "woodland_ranger",
		"label": "Woodland Ranger",
		"description": "Nimble frontier tracker in pine cloak, armored bracers, and boots.",
		"sliders":
		{
			"build": -0.25,
			"stature": 0.15,
			"power": 0.50,
			"frame": -0.10,
			"lineage": -0.55,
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
		"props": {},
		"face_mark": "",
		"colors":
		{
			"skin": "#d49f79",
			"eyes": "#459e4f",
			"hair": "#4f321e",
			"primary": "#47784c",
			"secondary": "#566844",
			"accent": "#d6a44c",
			"metal": "#828a80",
			"leather": "#684428",
			"wood": "#6e4c2e",
			"face_mark": "#587446",
		},
		"stance": "battlewait01",
		"base_style": "none",
	},
	{
		"id": "scifi_scout",
		"label": "Sci-Fi Scout",
		"description": "Sleek recon operative in tactical trench coat, visor, and bracers.",
		"sliders":
		{
			"build": -0.25,
			"stature": 0.10,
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
		"props": {},
		"face_mark": "",
		"colors":
		{
			"skin": "#cc9a76",
			"eyes": "#38cde6",
			"hair": "#353d4f",
			"primary": "#3c4b66",
			"secondary": "#4c5870",
			"accent": "#40d0f0",
			"metal": "#6e7c94",
			"leather": "#464d60",
			"wood": "#5d4c42",
			"face_mark": "#3e8eb0",
		},
		"stance": "idle",
		"base_style": "none",
	},
]
