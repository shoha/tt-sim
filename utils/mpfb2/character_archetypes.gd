class_name CharacterArchetypes
extends RefCounted

## Curated tabletop miniature archetype templates (19 total) for MPFB2 CharacterCreatorRecipe.
## Combines the 12 core archetypes with 7 inclusive global, elder, prosthetic, and wheelchair
## heroes across Fantasy, Folk, and Sci-Fi genres.
## Loaded only from CharacterCreatorRecipe (lazy-loaded by path; +0 boot_graph scripts).

const ARCHETYPE_DEFS: Array[Dictionary] = [
	{
		"id": "paladin",
		"label": "Paladin",
		"genre": "fantasy",
		"description":
		"Heroic armored champion with royal circlet, plate cuirass, longsword, and heater shield.",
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
		"props":
		{
			"weapon_main": "sword_longsword",
			"weapon_offhand": "shield_heater_knight",
		},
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
		"genre": "fantasy",
		"description":
		"Slender arcane scholar with elven features, wizard hat, robe, and crystal staff.",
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
		"props":
		{
			"weapon_main": "staff_arcane",
		},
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
		"genre": "fantasy",
		"description":
		"Broad-shouldered dwarven vanguard with braided beard, forged plate, and battleaxe.",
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
			"hair": "hair_short_crop",
			"facial_hair": "beard_braided_dwarf",
			"torso": "tunic_basic",
			"legs": "trousers_basic",
			"armor": "cuirass_plate",
			"shoulders": "pauldrons_heroic",
			"hands": "bracers_armored",
			"feet": "boots_leather",
		},
		"props":
		{
			"weapon_main": "axe_battleaxe",
		},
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
		"genre": "folk",
		"description":
		"Charismatic minstrel in crimson bard doublet, pleated skirt, and feathered cap.",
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
			"torso": "doublet_bard",
			"legs": "dress_pleated",
			"feet": "boots_leather",
		},
		"props":
		{
			"head": "hat_feathered_cap",
		},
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
		"genre": "fantasy",
		"description":
		"Nimble frontier tracker with ranger hood, pine cloak, recurve longbow, and quiver.",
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
			"head": "hood_ranger",
			"torso": "tunic_basic",
			"legs": "trousers_basic",
			"outer": "cloak_traveler",
			"hands": "bracers_armored",
			"feet": "boots_leather",
		},
		"props":
		{
			"weapon_main": "bow_longbow",
			"back_item": "quiver_arrows",
		},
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
		"genre": "scifi",
		"description":
		"Sleek recon operative in paneled flightsuit, tactical coat, visor, and pulse carbine.",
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
			"torso": "flightsuit_scifi",
			"legs": "trousers_basic",
			"outer": "coat_tactical",
			"hands": "bracers_armored",
			"feet": "boots_leather",
		},
		"props":
		{
			"weapon_main": "blaster_carbine",
		},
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
	{
		"id": "shadow_rogue",
		"label": "Shadow Rogue",
		"genre": "fantasy",
		"description":
		"Agile nocturnal cutthroat with ranger hood, domino mask, brigandine, and twin daggers.",
		"sliders":
		{
			"build": -0.30,
			"stature": -0.05,
			"power": 0.45,
			"frame": -0.15,
			"lineage": -0.45,
			"age": -0.10,
			"demeanor": -0.35,
		},
		"garments":
		{
			"hair": "hair_side_swept",
			"head": "hood_ranger",
			"torso": "jerkin_ranger",
			"legs": "trousers_basic",
			"armor": "armor_leather_brigandine",
			"hands": "gloves_gauntlets",
			"feet": "boots_leather",
		},
		"props":
		{
			"weapon_main": "dagger_curved",
			"weapon_offhand": "offhand_dagger",
			"face_accessory": "mask_bandit_domino",
		},
		"face_mark": "",
		"colors":
		{
			"skin": "#d8a582",
			"eyes": "#3fa856",
			"hair": "#353d4f",
			"primary": "#3c4b66",
			"secondary": "#5c4d42",
			"accent": "#d95b54",
			"metal": "#6e7c94",
			"leather": "#4e392a",
			"wood": "#593822",
			"face_mark": "#a84438",
		},
		"stance": "combat_idle",
		"base_style": "none",
	},
	{
		"id": "battle_cleric",
		"label": "Battle Cleric",
		"genre": "fantasy",
		"description":
		"Stalwart temple healer in chainmail tabard, shoulder cape, flanged mace, and round shield.",
		"sliders":
		{
			"build": 0.20,
			"stature": 0.15,
			"power": 0.65,
			"frame": 0.20,
			"lineage": 0.10,
			"age": 0.25,
			"demeanor": 0.30,
		},
		"garments":
		{
			"hair": "hair_top_bun",
			"torso": "tunic_basic",
			"legs": "greaves_armored",
			"armor": "armor_chainmail_tabard",
			"outer": "cape_short_shoulder",
			"feet": "sabatons_plate",
		},
		"props":
		{
			"weapon_main": "mace_flanged",
			"weapon_offhand": "shield_round_wood",
		},
		"face_mark": "scar_cheek",
		"colors":
		{
			"skin": "#b37856",
			"eyes": "#c97e28",
			"hair": "#353d4f",
			"primary": "#9c4338",
			"secondary": "#ded8c8",
			"accent": "#e8c04e",
			"metal": "#98a8bc",
			"leather": "#6e462a",
			"wood": "#7a4e2d",
			"face_mark": "#a84438",
		},
		"stance": "battlewait01",
		"base_style": "none",
	},
	{
		"id": "wild_barbarian",
		"label": "Wild Barbarian",
		"genre": "fantasy",
		"description":
		"Fierce highland berserker with fur mantle, tartan kilt, mohawk, warpaint, and greatsword.",
		"sliders":
		{
			"build": 0.55,
			"stature": 0.45,
			"power": 0.95,
			"frame": 0.75,
			"lineage": 0.25,
			"age": 0.15,
			"demeanor": -0.70,
		},
		"garments":
		{
			"hair": "hair_mohawk",
			"facial_hair": "beard_stubble",
			"legs": "kilt_highland",
			"armor": "harness_barbarian",
			"shoulders": "mantle_fur_barbarian",
			"hands": "bracers_armored",
			"feet": "boots_leather",
		},
		"props":
		{
			"weapon_main": "sword_greatsword",
		},
		"face_mark": "warpaint_stripes",
		"colors":
		{
			"skin": "#d49f79",
			"eyes": "#38cde6",
			"hair": "#a84820",
			"primary": "#9c4338",
			"secondary": "#6b5442",
			"accent": "#d99d44",
			"metal": "#7c777c",
			"leather": "#4e392a",
			"wood": "#593822",
			"face_mark": "#3864b4",
		},
		"stance": "combat_idle",
		"base_style": "none",
	},
	{
		"id": "town_villager",
		"label": "Town Villager",
		"genre": "folk",
		"description":
		"Warm hearthside wayfarer with linen shirt, pageboy bob, bedroll pack, and trail lantern.",
		"sliders":
		{
			"build": 0.05,
			"stature": -0.10,
			"power": 0.10,
			"frame": -0.35,
			"lineage": 0.0,
			"age": -0.20,
			"demeanor": 0.80,
		},
		"garments":
		{
			"hair": "hair_bob_pageboy",
			"torso": "shirt_villager",
			"legs": "trousers_basic",
			"shoulders": "scarf_adventurer",
			"feet": "boots_leather",
		},
		"props":
		{
			"back_item": "pack_adventurer_bedroll",
			"weapon_offhand": "offhand_lantern",
		},
		"face_mark": "freckles",
		"colors":
		{
			"skin": "#ecc5a8",
			"eyes": "#6b472e",
			"hair": "#87502a",
			"primary": "#6e6254",
			"secondary": "#3e7852",
			"accent": "#d99d44",
			"metal": "#ba7e52",
			"leather": "#855232",
			"wood": "#9a6638",
			"face_mark": "#8c563a",
		},
		"stance": "wave",
		"base_style": "none",
	},
	{
		"id": "wandering_monk",
		"label": "Wandering Monk",
		"genre": "folk",
		"description":
		"Lithe martial ascetic in crossed gi wrap, traveler sandals, eye scar, and leaf spear.",
		"sliders":
		{
			"build": -0.35,
			"stature": 0.15,
			"power": 0.60,
			"frame": 0.10,
			"lineage": -0.10,
			"age": 0.05,
			"demeanor": 0.10,
		},
		"garments":
		{
			"hair": "hair_shaved_buzz",
			"torso": "wrap_monk",
			"legs": "trousers_basic",
			"feet": "sandals_traveler",
		},
		"props":
		{
			"weapon_main": "spear_leaf",
		},
		"face_mark": "scar_eye",
		"colors":
		{
			"skin": "#d49f79",
			"eyes": "#6b472e",
			"hair": "#353d4f",
			"primary": "#b8444a",
			"secondary": "#6b5442",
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
		"id": "arcane_alchemist",
		"label": "Arcane Alchemist",
		"genre": "fantasy",
		"description":
		"Tiefling scholar with swept horns, spectacles, noble coat, satchel, grimoire, and wand.",
		"sliders":
		{
			"build": -0.25,
			"stature": 0.05,
			"power": 0.15,
			"frame": -0.30,
			"lineage": -0.35,
			"age": -0.05,
			"demeanor": 0.45,
		},
		"garments":
		{
			"hair": "hair_braids_twin",
			"torso": "coat_noble",
			"legs": "trousers_basic",
			"feet": "boots_leather",
		},
		"props":
		{
			"head_feature": "horns_tiefling_swept",
			"face_accessory": "glasses_round",
			"back_item": "satchel_alchemist",
			"weapon_main": "wand_crystal",
			"weapon_offhand": "offhand_spellbook",
		},
		"face_mark": "warpaint_arcane",
		"colors":
		{
			"skin": "#a8ba9e",
			"eyes": "#c97e28",
			"hair": "#6b488a",
			"primary": "#47784c",
			"secondary": "#8c4a8a",
			"accent": "#e8c04e",
			"metal": "#ba7e52",
			"leather": "#543d5e",
			"wood": "#7a4e2d",
			"face_mark": "#6458d8",
		},
		"stance": "idle_proud",
		"base_style": "none",
	},
	{
		"id": "desert_wayfarer",
		"label": "Desert Wayfarer",
		"genre": "folk",
		"description":
		"Sun-weathered caravan guide in keffiyeh, embroidered kaftan, draped sirwal, and curved blade.",
		"sliders":
		{
			"build": -0.10,
			"stature": 0.15,
			"power": 0.50,
			"frame": 0.30,
			"lineage": 0.0,
			"age": 0.10,
			"demeanor": 0.25,
		},
		"garments":
		{
			"hair": "hair_short_crop",
			"head": "head_keffiyeh",
			"torso": "torso_kaftan",
			"legs": "legs_sirwal",
			"feet": "sandals_traveler",
		},
		"props":
		{
			"weapon_main": "dagger_curved",
		},
		"face_mark": "",
		"colors":
		{
			"skin": "#8a583b",
			"eyes": "#6b472e",
			"hair": "#353d4f",
			"primary": "#ded8c8",
			"secondary": "#8c3b32",
			"accent": "#e8c04e",
			"metal": "#bcc7d6",
			"leather": "#6e462a",
			"wood": "#7a4e2d",
			"face_mark": "#8c563a",
		},
		"stance": "pose_heroic",
		"base_style": "none",
	},
	{
		"id": "archivist_scholar",
		"label": "Archivist Scholar",
		"genre": "folk",
		"description":
		"Studious lorekeeper with draped hijab, square spectacles, flowing robe, satchel, and grimoire.",
		"sliders":
		{
			"build": -0.15,
			"stature": 0.0,
			"power": 0.15,
			"frame": -0.45,
			"lineage": 0.0,
			"age": 0.05,
			"demeanor": 0.60,
		},
		"garments":
		{
			"hair": "hair_wavy_long",
			"head": "head_hijab",
			"torso": "torso_hanfu",
			"legs": "trousers_basic",
			"feet": "boots_leather",
		},
		"props":
		{
			"face_accessory": "glasses_square",
			"weapon_offhand": "offhand_spellbook",
			"back_item": "satchel_alchemist",
		},
		"face_mark": "",
		"colors":
		{
			"skin": "#b37856",
			"eyes": "#6b472e",
			"hair": "#353d4f",
			"primary": "#2f6b78",
			"secondary": "#ded8c8",
			"accent": "#e8c04e",
			"metal": "#d8aa4c",
			"leather": "#6e462a",
			"wood": "#7a4e2d",
			"face_mark": "#8c563a",
		},
		"stance": "idle_proud",
		"base_style": "none",
	},
	{
		"id": "silver_sage",
		"label": "Silver-Haired Sage",
		"genre": "fantasy",
		"description":
		"Seasoned elder mystic with silver locs, kimono, pleated hakama, laugh lines, and cane.",
		"sliders":
		{
			"build": 0.05,
			"stature": 0.05,
			"power": 0.20,
			"frame": 0.20,
			"lineage": 0.0,
			"age": 0.85,
			"demeanor": 0.55,
		},
		"garments":
		{
			"hair": "hair_locs_short",
			"torso": "torso_kimono",
			"legs": "legs_hakama",
			"feet": "sandals_traveler",
		},
		"props":
		{
			"weapon_main": "aid_walking_cane",
		},
		"face_mark": "laugh_lines_age",
		"colors":
		{
			"skin": "#3b2318",
			"eyes": "#c97e28",
			"hair": "#ddd6c8",
			"primary": "#4a3d6e",
			"secondary": "#476a5c",
			"accent": "#e8c04e",
			"metal": "#e2b84a",
			"leather": "#4e392a",
			"wood": "#8a5832",
			"face_mark": "#24140d",
		},
		"stance": "pose_relaxed",
		"base_style": "none",
	},
	{
		"id": "hearthstrider",
		"label": "Hearthstrider",
		"genre": "folk",
		"description":
		"Trail-savvy wayfarer with beaded box braids, woven poncho, vitiligo, and warm brass lantern.",
		"sliders":
		{
			"build": 0.15,
			"stature": 0.10,
			"power": 0.35,
			"frame": -0.25,
			"lineage": 0.0,
			"age": -0.05,
			"demeanor": 0.75,
		},
		"garments":
		{
			"hair": "hair_box_braids",
			"torso": "shirt_villager",
			"legs": "trousers_basic",
			"outer": "outer_poncho",
			"feet": "boots_leather",
		},
		"props":
		{
			"weapon_offhand": "offhand_lantern",
		},
		"face_mark": "vitiligo_face",
		"colors":
		{
			"skin": "#5b3724",
			"eyes": "#6b472e",
			"hair": "#241d1c",
			"primary": "#c45a38",
			"secondary": "#4a5c6e",
			"accent": "#e8c04e",
			"metal": "#e2b84a",
			"leather": "#5c3b22",
			"wood": "#7a4e2d",
			"face_mark": "#d6ad92",
		},
		"stance": "wave",
		"base_style": "none",
	},
	{
		"id": "clockwork_artificer",
		"label": "Clockwork Artificer",
		"genre": "fantasy",
		"description":
		"Guild artificer with clockwork brass arm, brass goggles, workshop tunic, and lantern.",
		"sliders":
		{
			"build": 0.05,
			"stature": 0.0,
			"power": 0.30,
			"frame": -0.10,
			"lineage": 0.0,
			"age": 0.15,
			"demeanor": 0.55,
		},
		"garments":
		{
			"hair": "hair_side_swept",
			"torso": "tunic_basic",
			"legs": "trousers_basic",
			"feet": "boots_leather",
			"prosthetic_arm_r": "prosthetic_arm_clockwork_r",
		},
		"props":
		{
			"face_accessory": "goggles_artificer",
			"weapon_offhand": "offhand_lantern",
		},
		"face_mark": "",
		"colors":
		{
			"skin": "#d49f79",
			"eyes": "#c97e28",
			"hair": "#4f321e",
			"primary": "#246e70",
			"secondary": "#4f463c",
			"accent": "#e8b846",
			"metal": "#98a8bc",
			"leather": "#6e462a",
			"wood": "#7a4e2d",
			"face_mark": "#8c563a",
		},
		"stance": "idle_proud",
		"base_style": "none",
	},
	{
		"id": "swift_strider",
		"label": "Swift Strider",
		"genre": "folk",
		"description":
		"Agile trail courier with afro puffs, carbon running blade, traveler tunic, and stride.",
		"sliders":
		{
			"build": -0.20,
			"stature": 0.15,
			"power": 0.55,
			"frame": -0.20,
			"lineage": 0.0,
			"age": -0.15,
			"demeanor": 0.65,
		},
		"garments":
		{
			"hair": "hair_afro_puffs",
			"torso": "tunic_basic",
			"legs": "trousers_basic",
			"feet": "boots_leather",
			"prosthetic_leg_l": "prosthetic_leg_blade_l",
		},
		"props": {},
		"face_mark": "",
		"colors":
		{
			"skin": "#3b2318",
			"eyes": "#c97e28",
			"hair": "#241d1c",
			"primary": "#cf8b2e",
			"secondary": "#2f3644",
			"accent": "#f0c040",
			"metal": "#98a8bc",
			"leather": "#4e392a",
			"wood": "#7a4e2d",
			"face_mark": "#24140d",
		},
		"stance": "pose_heroic",
		"base_style": "none",
	},
	{
		"id": "arcane_navigator",
		"label": "Arcane Navigator",
		"genre": "fantasy",
		"description":
		"Arcane navigator in a clockwork brass chair with turban, spectacles, kaftan, wand, and book.",
		"sliders":
		{
			"build": 0.0,
			"stature": 0.05,
			"power": 0.25,
			"frame": -0.15,
			"lineage": 0.0,
			"age": 0.20,
			"demeanor": 0.55,
		},
		"garments":
		{
			"hair": "hair_wavy_long",
			"head": "head_turban",
			"torso": "torso_kaftan",
			"legs": "trousers_basic",
			"feet": "boots_leather",
		},
		"props":
		{
			"mobility_chair": "chair_clockwork_brass",
			"face_accessory": "glasses_round",
			"weapon_main": "wand_crystal",
			"weapon_offhand": "offhand_spellbook",
		},
		"face_mark": "",
		"colors":
		{
			"skin": "#b37856",
			"eyes": "#c97e28",
			"hair": "#353d4f",
			"primary": "#6e2c52",
			"secondary": "#1e6b70",
			"accent": "#eab842",
			"metal": "#d8aa4c",
			"leather": "#5c3a24",
			"wood": "#7a4e2d",
			"face_mark": "#8c563a",
		},
		"stance": "idle_proud",
		"base_style": "none",
	},
]
