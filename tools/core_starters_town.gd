extends RefCounted

## The first part of the core library's starter set (tools/export_core_structures_run.gd): the
## houses, the street houses, the architecture styles, the framing, porch and stilt looks. Data
## only, in index order; core_starters_world.gd holds the rest.

## The thatched cottages' `fringe` (meters).
const THATCH_FRINGE_M := 0.35

## The starters. `recipe` says how ProcgenRecipes.building makes the document (every recipe is
## glazed and exposes the `ridge` choice; the keys are `roof`, `walls`, `style`, `trim` ("" or the
## set's name: "townhouse" or "cottage"), `furniture`, and the interface defaults `height`,
## `chimneys`, `ridge` and `window_width` where they differ from the builder's). A starter's
## default ridge is 0 (the plan's longer side) unless its recipe says otherwise, so the first five
## keep the pins they had before `ridge` existed (their recipe files gain only the interface entry).
const STARTERS: Array[Dictionary] = [
	{
		"id": "stone_house",
		"recipe": {"roof": "gable", "walls": "stone", "style": "", "trim": "", "furniture": []},
		"name": "Stone house",
		"family": "house",
		"variant": "Stone",
		"tags": ["house", "stone", "gable"],
		"max_side_m": 12.0,
		"max_area_m2": 100.0,
		"expose": ["height", "roof_pitch", "ridge"],
	},
	{
		"id": "cottage",
		"recipe":
		{
			"roof": "gable",
			"walls": "timber",
			"style": "cottage",
			"trim": "",
			"furniture": [],
			"fringe": THATCH_FRINGE_M
		},
		"name": "Cottage",
		"family": "cottage",
		"variant": "Timber",
		"tags": ["house", "timber", "gable"],
		"expose": ["height", "floors", "roof_pitch", "ridge"],
	},
	{
		"id": "cottage_chimneyed",
		"recipe":
		{
			"roof": "gable",
			"walls": "timber",
			"style": "cottage",
			"trim": "cottage",
			"furniture": ["chimneys"],
			"fringe": THATCH_FRINGE_M
		},
		"name": "Cottage with chimney",
		"family": "cottage",
		"variant": "Timber, chimney",
		"tags": ["house", "timber", "gable", "chimney", "shutters"],
		"expose": ["height", "floors", "roof_pitch", "chimneys", "ridge"],
	},
	{
		"id": "townhouse",
		"recipe":
		{
			"roof": "gable",
			"walls": "stone",
			"style": "townhouse",
			"trim": "",
			"furniture": [],
			"height": 5.2
		},
		"name": "Townhouse",
		"family": "townhouse",
		"variant": "Plain",
		"tags": ["house", "stone", "gable", "townhouse"],
		"min_side_m": 3.0,
		"max_side_m": 16.0,
		"max_area_m2": 150.0,
		"expose": ["height", "floors", "roof_pitch", "ridge"],
	},
	{
		"id": "townhouse_trimmed",
		"recipe":
		{
			"roof": "gable",
			"walls": "stone",
			"style": "townhouse",
			"trim": "townhouse",
			"furniture": [],
			"height": 5.2
		},
		"name": "Townhouse, trimmed",
		"family": "townhouse",
		"variant": "Trimmed",
		"tags": ["house", "stone", "gable", "townhouse", "trim", "quoins"],
		"min_side_m": 3.0,
		"max_side_m": 16.0,
		"max_area_m2": 150.0,
		"expose": ["height", "floors", "roof_pitch", "ridge"],
	},
	# The street split's widening: the roofs, walls and chimneys a street's species draw that the
	# five above cannot show.
	{
		"id": "townhouse_timber",
		"recipe":
		{
			"roof": "gable",
			"walls": "timber",
			"style": "townhouse",
			"trim": "townhouse",
			"furniture": [],
			"height": 5.2
		},
		"name": "Timber townhouse",
		"family": "townhouse",
		"variant": "Timber",
		"tags": ["house", "timber", "gable", "townhouse", "trim", "quoins"],
		"min_side_m": 3.0,
		"max_side_m": 16.0,
		"max_area_m2": 150.0,
		"expose": ["height", "floors", "roof_pitch", "ridge"],
	},
	{
		"id": "townhouse_chimneyed",
		"recipe":
		{
			"roof": "gable",
			"walls": "stone",
			"style": "townhouse",
			"trim": "townhouse",
			"furniture": ["end_chimneys"],
			"height": 5.2,
			"chimneys": 2
		},
		"name": "Townhouse with chimneys",
		"family": "townhouse",
		"variant": "Chimneys",
		"tags": ["house", "stone", "gable", "townhouse", "trim", "quoins", "chimney"],
		"min_side_m": 3.0,
		"max_side_m": 16.0,
		"max_area_m2": 150.0,
		"expose": ["height", "floors", "roof_pitch", "chimneys", "ridge"],
	},
	{
		"id": "townhouse_end",
		"recipe":
		{
			"roof": "gable",
			"walls": "stone",
			"style": "townhouse",
			"trim": "townhouse",
			"furniture": ["end_chimneys"],
			"height": 5.2,
			"chimneys": 2,
			"ridge": 2
		},
		"name": "Terrace-end house",
		"family": "townhouse",
		"variant": "Gable to the front",
		"tags": ["house", "stone", "gable", "townhouse", "trim", "quoins", "chimney", "end"],
		"min_side_m": 3.0,
		"max_side_m": 20.0,
		"max_area_m2": 180.0,
		"expose": ["height", "floors", "roof_pitch", "chimneys", "ridge"],
	},
	{
		"id": "townhouse_flat",
		"recipe":
		{
			"roof": "flat",
			"walls": "stone",
			"style": "townhouse",
			"trim": "townhouse",
			"furniture": [],
			"height": 5.2
		},
		"name": "Flat-roofed townhouse",
		"family": "townhouse",
		"variant": "Flat roof",
		"tags": ["house", "stone", "flat", "townhouse", "trim", "quoins"],
		"min_side_m": 3.0,
		"max_side_m": 16.0,
		"max_area_m2": 150.0,
		"expose": ["height", "floors"],
	},
	{
		"id": "townhouse_hip",
		"recipe":
		{
			"roof": "hip",
			"walls": "stone",
			"style": "townhouse",
			"trim": "townhouse",
			"furniture": ["end_chimneys"],
			"height": 5.2,
			"chimneys": 2
		},
		"name": "Hip-roof townhouse",
		"family": "townhouse",
		"variant": "Hip roof",
		"tags": ["house", "stone", "hip", "townhouse", "trim", "quoins", "chimney"],
		"min_side_m": 3.0,
		"max_side_m": 16.0,
		"max_area_m2": 150.0,
		"expose": ["height", "floors", "roof_pitch", "chimneys", "ridge"],
	},
	{
		"id": "cottage_hip",
		"recipe":
		{
			"roof": "hip",
			"walls": "timber",
			"style": "cottage",
			"trim": "cottage",
			"furniture": ["chimneys"]
		},
		"name": "Hip-roof cottage",
		"family": "cottage",
		"variant": "Timber, hip roof",
		"tags": ["house", "timber", "hip", "chimney", "shutters"],
		"expose": ["height", "floors", "roof_pitch", "chimneys", "ridge"],
	},
	{
		"id": "house_hip",
		"recipe":
		{
			"roof": "hip",
			"walls": "stone",
			"style": "",
			"trim": "",
			"furniture": [],
			"window_width": 0.9
		},
		"name": "Stone house, hip roof",
		"family": "house",
		"variant": "Stone, hip roof",
		"tags": ["house", "stone", "hip"],
		"max_side_m": 12.0,
		"max_area_m2": 100.0,
		"expose": ["height", "roof_pitch", "window_width", "ridge"],
	},
	{
		"id": "house_flat",
		"recipe":
		{
			"roof": "flat",
			"walls": "stone",
			"style": "",
			"trim": "",
			"furniture": [],
			"window_width": 0.9
		},
		"name": "Stone house, flat roof",
		"family": "house",
		"variant": "Stone, flat roof",
		"tags": ["house", "stone", "flat"],
		"max_side_m": 12.0,
		"max_area_m2": 100.0,
		"expose": ["height", "window_width"],
	},
	# Architecture styles: each starter is one seeded draw of a procgen building
	# style (`procgen/recipes/building_styles/<bundle>.json`, ProcgenBuildingStyles.draw with `seed`,
	# `overrides` over the draw). The style supplies the default size, the tags (culture among them),
	# the exposed controls and the palette hints (written on the recipe's Output node); a starter
	# names only the id, the label and family and the seed.
	{
		"id": "villa_stucco",
		"bundle": "mediterranean_villa",
		"seed": 3,
		"name": "Stucco villa",
		"family": "house",
		"variant": "Stucco villa",
	},
	{
		"id": "adobe_house",
		"bundle": "adobe_house",
		"seed": 2,
		"name": "Adobe house",
		"family": "house",
		"variant": "Adobe",
	},
	{
		"id": "slate_house",
		"bundle": "slate_house",
		"seed": 0,
		"name": "Slate-roofed stone house",
		"family": "house",
		"variant": "Slate roof",
	},
	{
		"id": "alpine_chalet",
		"bundle": "alpine_chalet",
		"seed": 0,
		"name": "Alpine chalet",
		"family": "house",
		"variant": "Alpine chalet",
	},
	{
		"id": "thatched_cottage",
		"bundle": "thatched_cottage",
		"seed": 3,
		"name": "Thatched cottage",
		"family": "cottage",
		"variant": "Thatched",
	},
	{
		"id": "log_cabin",
		"bundle": "log_cabin",
		"seed": 2,
		"name": "Log cabin",
		"family": "cottage",
		"variant": "Log cabin",
	},
	{
		"id": "turf_longhouse",
		"bundle": "turf_longhouse",
		"seed": 1,
		"name": "Turf-roof longhouse",
		"family": "cottage",
		"variant": "Turf longhouse",
	},
	{
		"id": "brick_terrace",
		"bundle": "brick_terrace",
		"seed": 0,
		"name": "Brick terrace house",
		"family": "townhouse",
		"variant": "Brick, slate roof",
	},
	{
		"id": "canal_house",
		"bundle": "canal_house",
		"seed": 0,
		"name": "Canal house",
		"family": "townhouse",
		"variant": "Brick, gable to the street",
	},
	{
		"id": "barn",
		"bundle": "barn",
		"seed": 2,
		"name": "Barn",
		"family": "farm",
		"variant": "Barn",
	},
	# The stacked, jettied and flat-roof-kit styles. A starter may
	# also name `style_patch` (a dictionary deep-merged over the style file's, arrays replaced),
	# `kit_index` (the style's kit patch number, always drawn) and `tags_add` / `expose_add`.
	{
		"id": "tudor_townhouse",
		"bundle": "tudor_townhouse",
		"seed": 0,
		"name": "Tudor townhouse",
		"family": "townhouse",
		"variant": "Tudor, jettied",
		"tags_add": ["english", "jetty", "beams"],
	},
	{
		"id": "pueblo",
		"bundle": "pueblo",
		"seed": 0,
		"name": "Pueblo",
		"family": "house",
		"variant": "Pueblo, stepped",
	},
	{
		"id": "adobe_parapet",
		"bundle": "adobe_house",
		"seed": 5,
		"kit_index": 1,
		"name": "Adobe house, parapet",
		"family": "house",
		"variant": "Adobe, parapet",
		"tags_add": ["parapet"],
	},
	{
		"id": "adobe_rounded",
		"bundle": "adobe_house",
		"seed": 6,
		"kit_index": 2,
		"name": "Adobe house, rounded",
		"family": "house",
		"variant": "Adobe, vigas",
		"tags_add": ["parapet", "vigas", "rounded"],
	},
	# Profile roofs, towers, battlements, stepped gables and arched openings. The footprint is the
	# main building's; a tower attached to a corner or side stands outside it
	# (docs/systems/structures.md "Styles 3").
	{
		"id": "gambrel_barn",
		"bundle": "gambrel_barn",
		"seed": 1,
		"name": "Gambrel barn",
		"family": "farm",
		"variant": "Gambrel roof",
	},
	{
		"id": "mansard_townhouse",
		"bundle": "mansard_townhouse",
		"seed": 0,
		"name": "Mansard townhouse",
		"family": "townhouse",
		"variant": "Mansard, slate",
	},
	{
		"id": "dutch_canal_house",
		"bundle": "dutch_canal_house",
		"seed": 0,
		"kit_index": 0,
		"name": "Dutch gable house",
		"family": "townhouse",
		"variant": "Stepped gable",
		"tags_add": ["stepped_gable"],
	},
	{
		"id": "dutch_bell_house",
		"bundle": "dutch_canal_house",
		"seed": 1,
		"kit_index": 2,
		"name": "Dutch bell-gable house",
		"family": "townhouse",
		"variant": "Bell gable",
		"tags_add": ["bell_gable"],
		"tags_drop": ["stepped_gable"],
	},
	{
		"id": "minka",
		"bundle": "minka",
		"seed": 0,
		"name": "Minka",
		"family": "house",
		"variant": "Thatched, upswept hip",
	},
	{
		"id": "half_hip_cottage",
		"bundle": "half_hip_cottage",
		"seed": 0,
		"name": "Half-hip cottage",
		"family": "cottage",
		"variant": "Jerkinhead, tile",
	},
	{
		"id": "saltbox_house",
		"bundle": "saltbox_house",
		"seed": 0,
		"name": "Saltbox house",
		"family": "cottage",
		"variant": "Catslide, shingle",
	},
	{
		"id": "chapel",
		"bundle": "chapel",
		"seed": 0,
		"name": "Chapel",
		"family": "hall",
		"variant": "Bell tower, spire",
	},
	{
		"id": "market_hall",
		"bundle": "market_hall",
		"seed": 0,
		"name": "Market hall",
		"family": "hall",
		"variant": "Arcaded, hip roof",
	},
	{
		"id": "chinese_hall",
		"bundle": "chinese_hall",
		"seed": 0,
		"name": "Chinese hall",
		"family": "hall",
		"variant": "Upswept hip, tile",
	},
	{
		"id": "pagoda_tower",
		"bundle": "pagoda_tower",
		"seed": 0,
		"name": "Pagoda",
		"family": "tower",
		"variant": "Tiered, upswept",
	},
	{
		"id": "castle_keep",
		"bundle": "castle_keep",
		"seed": 0,
		"name": "Castle keep",
		"family": "castle",
		"variant": "Corner turrets, battlements",
	},
	{
		"id": "gatehouse",
		"bundle": "gatehouse",
		"seed": 0,
		"name": "Gatehouse",
		"family": "castle",
		"variant": "Twin towers, arched gate",
	},
	# Half-timber framing: the Framing node's four looks.
	# Each is a draw of `half_timber` or `tudor_framed` with the framing pattern pinned in a
	# `style_patch` (arrays replace), so the four differ by pattern, stud spacing and plaster tone.
	{
		"id": "half_timber_house",
		"bundle": "half_timber",
		"seed": 0,
		"name": "Half-timber house",
		"family": "house",
		"variant": "Half-timber, braces",
		"style_patch":
		{
			"framing": {"pattern": [["braces", 1]], "stud_spacing": [[0.0, 1]]},
			"palette": {"wall": ["#F2DDA2", "#EDD596"]},
		},
	},
	{
		"id": "tudor_framed",
		"bundle": "tudor_framed",
		"seed": 0,
		"name": "Framed Tudor townhouse",
		"family": "townhouse",
		"variant": "Tudor, jettied, cross-braced",
		"tags_add": ["english"],
		"style_patch":
		{
			"framing": {"pattern": [["cross", 1]], "stud_spacing": [[0.0, 1]]},
			"palette": {"wall": ["#F0D9A0", "#EBD08E"]},
		},
	},
	{
		"id": "herringbone_cottage",
		"bundle": "half_timber",
		"seed": 3,
		"name": "Herringbone cottage",
		"family": "cottage",
		"variant": "Ochre plaster, herringbone",
		"style_patch":
		{
			"framing": {"pattern": [["herringbone", 1]], "stud_spacing": [[0.0, 1]]},
			"palette": {"wall": ["#E0B25C", "#D9A64E", "#E6BE70"]},
		},
	},
	{
		"id": "close_studded_house",
		"bundle": "half_timber",
		"seed": 5,
		"name": "Close-studded house",
		"family": "house",
		"variant": "Close studding, panels",
		"style_patch":
		{
			"framing": {"pattern": [["panels", 1]], "stud_spacing": [[0.6, 1]]},
			"palette": {"wall": ["#F5E8B8", "#F2E2AE"]},
		},
	},
	# Porches, galleries and dormers: the Gallery and
	# Dormer nodes' looks, each pinned in a `style_patch` so the draw always has the feature.
	{
		"id": "porch_cottage",
		"bundle": "porch_cottage",
		"seed": 0,
		"name": "Porch cottage",
		"family": "cottage",
		"variant": "Porch over the door",
		"style_patch":
		{
			"gallery": {"span": [["door", 1]], "roof": [["pent", 1]], "rail": [["balusters", 1]]},
			"dormers": [[{"form": "gable", "side": "front"}, 1]],
		},
	},
	{
		"id": "veranda_cottage",
		"bundle": "porch_cottage",
		"seed": 2,
		"name": "Veranda cottage",
		"family": "cottage",
		"variant": "Veranda along the front",
		"style_patch":
		{
			"gallery": {"span": [["front", 1]], "roof": [["pent", 1]], "rail": [["panel", 1]]},
			"dormers": [[false, 1]],
		},
	},
	{
		"id": "inn_gallery",
		"bundle": "inn_gallery",
		"seed": 0,
		"name": "Galleried inn",
		"family": "inn",
		"variant": "Upper gallery",
		"tags_add": ["english"],
		"style_patch": {"palette": {"wall": ["#F0E2BC", "#EAD8A8", "#F2E6C6"]}},
	},
	{
		"id": "dormered_house",
		"bundle": "dormered_house",
		"seed": 0,
		"name": "Dormered house",
		"family": "house",
		"variant": "Dormers on a steep roof",
		"tags_add": ["french"],
		"style_patch":
		{
			# A wide, tall dormer (width 1.5, wall 1.2 m): the 1.08 m default read as a slit.
			"dormers": {"form": [["gable", 1]], "side": "front", "width": 1.5, "wall_height": 1.2},
			# Warm creams: the shaded face of a pale gray plaster reads mauve (as the framed houses').
			"palette": {"wall": ["#EEDDB4", "#E9D4A6", "#F0E2BC"]},
		},
	},
	# Houses on stilts: a raised floor on piles or
	# staddles with a stair or ladder to the door. Each is `regional` (the styles' own culture
	# tags are none of a street's region tags, and the stabbur is also `farm`), so a street split
	# never picks one; the Building tool offers them.
	{
		"id": "stilt_house",
		"bundle": "stilt_house",
		"seed": 0,
		"name": "Stilt house",
		"family": "stilt_house",
		"variant": "Raised on posts, veranda deck",
	},
	{
		"id": "lake_dwelling",
		"bundle": "lake_dwelling",
		"seed": 0,
		"name": "Lake dwelling",
		"family": "stilt_house",
		"variant": "Reed thatch over the water",
	},
	{
		"id": "stabbur",
		"bundle": "stabbur",
		"seed": 0,
		"name": "Stabbur granary",
		"family": "granary",
		"variant": "Log granary on stone staddles",
	},
]
