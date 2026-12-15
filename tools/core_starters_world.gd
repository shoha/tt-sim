extends RefCounted

## The second part of the core library's starter set (tools/export_core_structures_run.gd): the
## courtyards, the toon town, the style range, the world and fantasy styles, the round and
## polygonal plans and the ruins. Data only, in index order; core_starters_town.gd holds the
## first part, and the entries' keys are described on its STARTERS.

const STARTERS: Array[Dictionary] = [
	# Courtyards (courtyard_rows): wings round a paved yard,
	# from the styles' own size (default 14 by 12 m, least side 9 m, since procgen shows the plain
	# building under 9 by 8 m). Each is `regional` (a street's lots never pick one; the Building
	# tool does), the style's tags give `inn` and `farm`. The pin is the default rectangle
	# (StructurePlacement.pin_plan: a row whose least side is over 4 m).
	{
		"id": "coaching_inn",
		"bundle": "coaching_inn",
		"seed": 0,
		"name": "Coaching inn",
		"family": "courtyard",
		"variant": "Galleried inn round a yard",
	},
	{
		"id": "siheyuan",
		"bundle": "siheyuan",
		"seed": 0,
		"name": "Siheyuan",
		"family": "courtyard",
		"variant": "Courtyard house",
	},
	{
		"id": "hof_farm",
		"bundle": "hof_farm",
		"seed": 0,
		"name": "Hof farmstead",
		"family": "courtyard",
		"variant": "Barns round a yard",
	},
	# The bright toon town (procgen docs/toon_styles.md): eight
	# styles, each `regional` (a street's lots never pick one; the Building tool does). The lab
	# and the lighthouse are round styles: `_round_style_spec` reads their polygon from
	# ProcgenRecipesToon.footprint, so they are listed with the plan kind "round" and `sides`.
	{
		"id": "toon_clinic",
		"bundle": "toon_clinic",
		"seed": 0,
		"name": "Toon clinic",
		"family": "toon",
		"variant": "Coral hip roof, round sign",
	},
	{
		"id": "toon_shop",
		"bundle": "toon_shop",
		"seed": 0,
		"name": "Toon shop",
		"family": "toon",
		"variant": "Blue gable, board sign",
	},
	{
		"id": "toon_gym",
		"bundle": "toon_gym",
		"seed": 0,
		"name": "Toon gym",
		"family": "toon",
		"variant": "Wide orange hip, dome cap",
	},
	{
		"id": "toon_lab",
		"bundle": "toon_lab",
		"seed": 0,
		"name": "Toon laboratory",
		"family": "toon",
		"variant": "Round, dome roof",
	},
	{
		"id": "toon_cafe",
		"bundle": "toon_cafe",
		"seed": 0,
		"name": "Toon cafe",
		"family": "toon",
		"variant": "Half-hip, veranda, disc sign",
	},
	{
		"id": "toon_cottage",
		"bundle": "toon_cottage",
		"seed": 0,
		"name": "Toon cottage",
		"family": "toon",
		"variant": "Steep red gable, porch",
	},
	{
		"id": "toon_lighthouse",
		"bundle": "toon_lighthouse",
		"seed": 0,
		"name": "Toon lighthouse",
		"family": "toon",
		"variant": "Round, striped, lantern",
	},
	{
		"id": "toon_hall",
		"bundle": "toon_hall",
		"seed": 0,
		"name": "Toon town hall",
		"family": "toon",
		"variant": "Hip roof, corner dome tower",
	},
	# The style range (procgen docs/style_range.md and
	# architecture_styles.md section 8), all `regional`. The windmills are round styles (their polygon
	# comes from ProcgenRecipesToon.footprint, `sides` 12 and 8); StructureSails turns their sails.
	{
		"id": "windmill_tower",
		"bundle": "windmill_tower",
		"seed": 0,
		"name": "Windmill tower",
		"family": "windmill",
		"variant": "Plaster tower, dome cap, four sails",
	},
	{
		"id": "windmill_dutch",
		"bundle": "windmill_dutch",
		"seed": 0,
		"name": "Dutch windmill",
		"family": "windmill",
		"variant": "Brick octagon, thatched cone",
	},
	{
		"id": "flemish_stepped",
		"bundle": "flemish_stepped",
		"seed": 0,
		"name": "Flemish stepped gable",
		"family": "townhouse",
		"variant": "Cream plaster, crow steps",
	},
	{
		"id": "hanseatic",
		"bundle": "hanseatic",
		"seed": 0,
		"name": "Hanseatic merchant house",
		"family": "townhouse",
		"variant": "Dark brick, tall stepped gable",
	},
	{
		"id": "porthole_cafe",
		"bundle": "porthole_cafe",
		"seed": 0,
		"name": "Porthole cafe",
		"family": "toon",
		"variant": "Round windows, cool glass",
	},
	{
		"id": "lantern_cottage",
		"bundle": "lantern_cottage",
		"seed": 0,
		"name": "Lantern cottage",
		"family": "toon",
		"variant": "Octagon windows, warm glass",
	},
	{
		"id": "toon_clinic_wing",
		"bundle": "toon_clinic_wing",
		"seed": 0,
		"name": "Toon clinic with wing",
		"family": "toon",
		"variant": "Hip wing, gabled porch",
	},
	{
		"id": "toon_gym_lobby",
		"bundle": "toon_gym_lobby",
		"seed": 0,
		"name": "Toon gym with lobby",
		"family": "toon",
		"variant": "Lower lobby block, dome cap",
	},
	{
		"id": "toon_gym_court",
		"bundle": "toon_gym_court",
		"seed": 0,
		"name": "Toon gym court",
		"family": "toon",
		"variant": "Pent canopy, stepped parapet",
	},
	{
		"id": "ivy_manor",
		"bundle": "ivy_manor",
		"seed": 0,
		"name": "Ivy manor",
		"family": "house",
		"variant": "Stone, ivy and flower boxes",
	},
	{
		"id": "bartizan_keep",
		"bundle": "bartizan_keep",
		"seed": 0,
		"name": "Bartizan keep",
		"family": "castle",
		"variant": "Crenellated, corner turrets, banners",
		# The "keep" facade style written out with arrow slits (a symbol's `slit: true` makes a
		# dark recess in a pale stone surround, ProcgenGlazing and ProcgenOpeningTrim): one rhythm
		# for every face: a slit in each bay, low ones (`slit_low`) on the ground floor and taller
		# ones (`slit`) above, evenly spaced and centered on the bays; the door has a low slit each
		# side, and the front's dressed arched windows keep their bays (the bays between them are
		# slits instead of blank wall).
		"style_patch":
		{
			"facade":
			{
				"name": "keep",
				"floors": "auto",
				"floor_height_target": 3.0,
				"ground_floor_height": 3.4,
				"bay_width": 2.4,
				"symbols":
				{
					"door": {"kind": "door", "head": "round"},
					"slit": {"kind": "window", "width": 0.36, "height": 2.0, "sill": 1.2, "slit": true},
					"slit_low":
					{"kind": "window", "width": 0.36, "height": 1.4, "sill": 0.9, "slit": true},
					"arch_window":
					{"kind": "window", "width": 0.7, "height": 1.35, "sill": 0.75, "head": "round"},
					"blank": {"kind": "blank"},
				},
				"patterns":
				{
					"front":
					{
						"ground":
						[
							{"size": "~1", "symbol": "slit_low"},
							{"size": "~1.3", "symbol": "door"},
							{"size": "~1", "symbol": "slit_low"},
						],
						"upper":
						[
							{
								"repeat":
								[
									{"size": "~bay", "symbol": "arch_window"},
									{"size": "~bay", "symbol": "slit"},
								]
							}
						],
					},
					"side":
					{
						"ground": [{"repeat": [{"size": "~bay", "symbol": "slit_low"}]}],
						"upper": [{"repeat": [{"size": "~bay", "symbol": "slit"}]}],
					},
					"back":
					{
						"ground": [{"repeat": [{"size": "~bay", "symbol": "slit_low"}]}],
						"upper": [{"repeat": [{"size": "~bay", "symbol": "slit"}]}],
					},
				},
			},
		},
	},
	{
		"id": "chapel_rose",
		"bundle": "chapel_rose",
		"seed": 0,
		"name": "Rose window chapel",
		"family": "hall",
		"variant": "Buttresses, rose window, finials",
	},
	# The world and fantasy styles (procgen docs/world_styles.md), all
	# `regional`. Round ones (yurt, tulou, trullo, wizard_tower, mushroom_cottage, crystal_spire) read
	# their polygon through `_round_style_spec`; the fantasy family holds the six invented ones.
	{
		"id": "yurt",
		"bundle": "yurt",
		"seed": 0,
		"name": "Yurt",
		"family": "roundhouse",
		"variant": "Felt wall, low cone, crown",
	},
	{
		"id": "tulou",
		"bundle": "tulou",
		"seed": 0,
		"name": "Tulou",
		"family": "roundhouse",
		"variant": "Rammed-earth ring, tiled roof",
		# The style's browns (#6B5646 ...) made the roof ring one more brown on the brown wall; a
		# dark gray-blue tile (the Hakka roofs) separates it.
		"style_patch": {"palette": {"roof": ["#7E858C", "#6E767E", "#8D9298"]}},
	},
	{
		"id": "trullo",
		"bundle": "trullo",
		"seed": 0,
		"name": "Trullo",
		"family": "roundhouse",
		"variant": "White drum, gray stone cone",
	},
	{
		"id": "blackhouse",
		"bundle": "blackhouse",
		"seed": 0,
		"name": "Blackhouse",
		"family": "cottage",
		"variant": "Low stone, hip thatch",
	},
	{
		"id": "riad",
		"bundle": "riad",
		"seed": 0,
		"name": "Riad",
		"family": "courtyard",
		"variant": "Arched wings round a paved yard",
	},
	{
		"id": "sahel_mosque",
		"bundle": "sahel_mosque",
		"seed": 0,
		"name": "Sahel mosque",
		"family": "temple",
		"variant": "Stepped adobe, wood spikes",
	},
	{
		"id": "stave_church",
		"bundle": "stave_church",
		"seed": 0,
		"name": "Stave church",
		"family": "temple",
		"variant": "Tar boards, shingle, spired tower",
		# Tar-dark, but a step lighter than the style's #3E2D20 and #2E2A28: those render black.
		"style_patch":
		{
			"palette":
			{
				"wall": ["#6B4A33", "#5E412D", "#785639"],
				"roof": ["#4E4640", "#5A4C42", "#6A5848"],
			},
		},
	},
	{
		"id": "wizard_tower",
		"bundle": "wizard_tower",
		"seed": 0,
		"name": "Wizard tower",
		"family": "fantasy",
		"variant": "Tapered, banded, pointed hat",
		"style_patch": {"stone_tone": "grey"},
	},
	{
		"id": "mushroom_cottage",
		"bundle": "mushroom_cottage",
		"seed": 0,
		"name": "Mushroom cottage",
		"family": "fantasy",
		"variant": "Cream stalk, bright dome cap",
	},
	{
		"id": "treehouse",
		"bundle": "treehouse",
		"seed": 0,
		"name": "Treehouse",
		"family": "fantasy",
		"variant": "Hut on posts, deck and ladder",
	},
	{
		"id": "elven_hall",
		"bundle": "elven_hall",
		"seed": 0,
		"name": "Elven hall",
		"family": "fantasy",
		"variant": "Pale hall, upswept roof, gold trim",
	},
	{
		"id": "dwarven_gatehall",
		"bundle": "dwarven_gatehall",
		"seed": 0,
		"name": "Dwarven gatehall",
		"family": "fantasy",
		"variant": "Dark stone, fat towers, bronze bands",
		# The style's blue-grays (#585D68 to #767A80) render near black under the game's light; one
		# step lighter keeps the bronze bands and the gate reading.
		"style_patch":
		{
			"stone_tone": "grey",
			# The flat roof, deck and merlons are kind `stone` (modeled stone, drawn near black); as
			# slate they take the roof palette and the style roof light.
			"roof_kind": "slate",
			"palette":
			{
				"wall": ["#8E939C", "#80858F", "#989CA2", "#7A808C"],
				"roof": ["#6A707A", "#767C84"],
			},
		},
	},
	{
		"id": "crystal_spire",
		"bundle": "crystal_spire",
		"seed": 0,
		"name": "Crystal spire",
		"family": "fantasy",
		"variant": "Pale obelisk, luminous cone",
		# Plaster, not the style's masonry: the game's stone texture turned the pale lavender wall
		# tones (#DDF2F6 and kin) into a brick brown; plaster takes them as painted.
		"style_patch": {"wall_kind": "plaster"},
	},
	{
		"id": "ruined_chapel",
		"bundle": "ruined_chapel",
		"seed": 0,
		"name": "Overgrown chapel ruin",
		"family": "ruin",
		"variant": "Rose chapel, moss and ivy",
		"expose_add": ["ruin"],
	},
	# Two more world styles (procgen docs/world_styles.md section 5),
	# both regional rectangles: a long street house with a porch canopy and a pale hip-roofed lodge.
	{
		"id": "moorish_souk",
		"bundle": "moorish_souk",
		"seed": 0,
		"name": "Moorish souk house",
		"family": "house",
		"variant": "Flat roof, arched windows, porch canopy",
	},
	{
		"id": "ice_lodge",
		"bundle": "ice_lodge",
		"seed": 0,
		"name": "Ice lodge",
		"family": "fantasy",
		"variant": "Pale blue hip roof, glass",
		# Plaster, not the style's boards: the planks' texture turned the near-white wall tones into
		# a brown timber; plaster takes them as painted, a cool pale wall under the blue roof.
		"style_patch": {"wall_kind": "plaster"},
	},
	# Round and polygonal plans: each is a regular polygon
	# (plan kind "round", the index entry's `sides` key), built by ProcgenRecipesRound. `round` says
	# how: {"kind": a ProcgenRecipesRound kind, "shape": a tower's roof shape} or {"make": the options
	# of ProcgenRecipesRound.make, with "sides", "radius", "radius_min" and "radius_max"}; a kind's
	# sides and radius ranges are ProcgenRecipesRound.info's, and any key of the table overrides
	# them. The index sizes are diameters (2 * radius). Adding a round structure is one entry.
	{
		"id": "roundhouse",
		"round": {"kind": "roundhouse"},
		"name": "Thatched roundhouse",
		"family": "roundhouse",
		"variant": "Thatched",
		"tags": ["house", "stone", "thatch", "roundhouse"],
		"expose": ["height", "roof_pitch", "overhang", "fringe", "finial", "textured", "wonk"],
	},
	{
		"id": "round_hut",
		"round": {"kind": "hut"},
		"name": "Round timber hut",
		"family": "roundhouse",
		"variant": "Timber hut",
		"tags": ["house", "timber", "hut", "roundhouse"],
		"expose": ["height", "roof_pitch", "overhang"],
	},
	{
		"id": "watchtower",
		"round": {"kind": "tower", "shape": "pyramid"},
		"name": "Stone watchtower",
		"family": "tower",
		"variant": "Square, pyramid roof",
		"tags": ["tower", "stone", "watchtower"],
		"expose": ["height", "floors", "roof_pitch", "overhang", "textured"],
	},
	{
		"id": "tower_hex",
		"round": {"kind": "tower", "shape": "cone", "sides": 6, "radius": 2.6, "radius_min": 2.0},
		"name": "Hex tower",
		"family": "tower",
		"variant": "Hexagonal, cone roof",
		"tags": ["tower", "stone", "cone"],
		"expose": ["height", "floors", "roof_pitch", "overhang", "textured", "finial"],
	},
	{
		"id": "dome_hall",
		"round":
		{
			"make":
			{
				"walls": "stone",
				"style": "round_hall",
				"shape": "dome",
				"height": [3.4, 2.4, 6.0],
				"pitch": [50.0, 30.0, 70.0],
				"overhang": 0.3,
				"trim": ["sills", "door_frame", "step", "cornice"],
				"glazing": true,
			},
			"sides": 10,
			"radius": 4.6,
			"radius_min": 3.4,
			"radius_max": 7.0,
		},
		"name": "Domed hall",
		"family": "hall",
		"variant": "Stone, dome",
		"tags": ["hall", "stone", "dome"],
		"expose": ["height", "roof_pitch", "overhang", "textured"],
	},
	# Ruins (styles integration 2): a style drawn with a `ruin` amount (ProcgenRuin: a ragged skyline,
	# standing doorways and gables, rubble, moss). The family is "ruin", the tag `ruin` keeps a
	# street's lots off them (StreetSplit.RUIN_TAG), and `ruin` is exposed as a slider.
	{
		"id": "ruin_cottage",
		"bundle": "slate_house",
		"seed": 1,
		"overrides": {"ruin": 0.55, "moss": 0.8},
		"name": "Ruined stone cottage",
		"family": "ruin",
		"variant": "Cottage",
		"tags_add": ["ruin", "cottage"],
		"tags_drop": ["chimney", "trim"],
		"expose_add": ["ruin"],
		"style_patch": {"size": {"default": [6, 4.5], "max_area": 70.0}},
	},
	{
		"id": "ruin_chapel",
		"bundle": "slate_house",
		"seed": 2,
		"overrides": {"ruin": 0.45, "moss": 0.9},
		"name": "Ruined chapel",
		"family": "ruin",
		"variant": "Chapel, gables standing",
		"tags_add": ["ruin", "chapel"],
		"tags_drop": ["chimney", "trim"],
		"expose_add": ["ruin"],
		"style_patch":
		{
			"defaults": {"height": [4.8, 5.4], "roof_pitch": [46, 52], "wonk": 0.3, "textured": 1},
			"size": {"default": [9, 5.5], "min_side": 4.0, "max_side": 14.0, "max_area": 110.0},
		},
	},
	{
		"id": "ruin_townhouse",
		"bundle": "canal_house",
		"seed": 1,
		"overrides": {"ruin": 0.5, "moss": 0.7},
		"name": "Ruined townhouse",
		"family": "ruin",
		"variant": "Townhouse, brick",
		"tags_add": ["ruin", "townhouse"],
		"tags_drop": ["trim", "quoins"],
		"expose_add": ["ruin"],
	},
	{
		"id": "ruin_barn",
		"bundle": "barn",
		"seed": 3,
		"overrides": {"ruin": 0.6, "moss": 0.5},
		"name": "Ruined barn",
		"family": "ruin",
		"variant": "Barn, timber",
		"tags_add": ["ruin", "barn"],
		"expose_add": ["ruin"],
	},
	{
		"id": "ruin_tower",
		"round":
		{
			"make":
			{
				"walls": "stone",
				"style": "tower",
				"shape": "cone",
				"height": [7.0, 3.0, 12.0],
				"pitch": [52.0, 30.0, 75.0],
				"overhang": 0.4,
				"floors": true,
				"trim": ["sills", "door_frame", "step", "cornice"],
				"ruin": 0.55,
				"moss": 0.8,
			},
			"sides": 8,
			"radius": 2.6,
			"radius_min": 2.0,
			"radius_max": 4.0,
		},
		"name": "Ruined tower",
		"family": "ruin",
		"variant": "Tower, octagon",
		"tags": ["ruin", "tower", "stone"],
		"expose": ["height", "floors", "roof_pitch", "ruin"],
	},
]
