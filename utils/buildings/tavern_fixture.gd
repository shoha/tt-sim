class_name TavernFixture
extends RefCounted

## Two-story enterable medieval tavern BuildingPlan fixture ("The Hearth & Gallery"):
## - Floor 0 (y = 0.0, h = 3.2 m): main hall + stone hearth + taproom alcove + back storeroom
##   behind toggleable door ("door_storeroom") + toggleable front double door ("door_front") +
##   interior stairwell + 4 exterior windows spawning automatic daylight shafts.
## - Floor 1 (y = 3.2, h = 3.0 m): open balcony overlooking the main hall via `slab_openings[]`
##   (atrium + stairwell) with 1.0 m timber balustrade + 2 private upstairs guest rooms behind
##   toggleable doors ("door_guest_south", "door_guest_north") + 4 exterior windows + independent
##   Floor 1 lamps (zero cross-floor bleed).
## - Roof (base_y = 6.2, ridge_y = 8.8 m): pitched gabled roof with chimney.

const FLOOR0_Y := 0.0
const FLOOR0_H := 3.2
const FLOOR1_Y := 3.2
const FLOOR1_H := 3.0
const ROOF_BASE_Y := 6.2
const ROOF_RIDGE_Y := 8.8

const HALL_OBSERVER_POS := Vector3(-1.0, 0.0, 0.5)
const BALCONY_OBSERVER_POS := Vector3(-0.5, 3.2, 2.2)
const EYE_HEIGHT_M := 1.5
const TARGET_CHEST_M := 1.1

## Reference target positions for cross-floor LoS & door-toggle verification:
const TARGET_ATRIUM_FLOOR0 := Vector3(-1.5, 0.0, -1.6)
const TARGET_UNDER_SOUTH_SLAB := Vector3(-0.5, 0.0, 3.6)
const TARGET_UNDER_WEST_SLAB := Vector3(-5.8, 0.0, 2.4)
const TARGET_STOREROOM_FLOOR0 := Vector3(4.8, 0.0, 0.0)
const TARGET_OUTSIDE_SOUTH_YARD := Vector3(0.0, 0.0, 8.2)
const TARGET_GUEST_SOUTH_FLOOR1 := Vector3(5.0, 3.2, 3.2)


static func build() -> BuildingPlan:
	var plan := BuildingPlan.new()
	plan.name = "two_story_tavern"
	plan.footprint = _rect_poly(-7.0, -5.0, 7.0, 5.0)
	plan.roof = {
		"base_y": ROOF_BASE_Y,
		"ridge_y": ROOF_RIDGE_Y,
		"overhang": 0.65,
		"axis": "x",
		"chimney": Vector2(-2.0, -4.5),
	}

	var atrium_opening := _rect_poly(-3.8, -3.8, 2.6, 1.8)
	var stair_opening := _rect_poly(-6.8, -4.8, -4.4, -1.2)

	var floor0 := {
		"index": 0,
		"floor_y": FLOOR0_Y,
		"ceiling_h": FLOOR0_H,
		"slab_thickness": 0.22,
		"slab_outline": _rect_poly(-7.0, -5.0, 7.0, 5.0),
		"slab_openings": [] as Array[PackedVector2Array],
		"rooms":
		[
			{
				"id": "main_hall",
				"name": "Main Hall",
				"outline": _rect_poly(-7.0, -5.0, 3.0, 5.0),
				"surface": "tavern_planks",
				"interior": true,
			},
			{
				"id": "storeroom",
				"name": "Back Storeroom",
				"outline": _rect_poly(3.0, -5.0, 7.0, 5.0),
				"surface": "flagstone",
				"interior": true,
			},
		],
		"walls":
		[
			# Exterior shell (clockwise around footprint)
			_wall(
				"f0_north", Vector2(-7.0, -5.0), Vector2(7.0, -5.0), FLOOR0_H, 0.45, true, "masonry"
			),
			_wall(
				"f0_east", Vector2(7.0, -5.0), Vector2(7.0, 5.0), FLOOR0_H, 0.45, true, "masonry"
			),
			_wall(
				"f0_south", Vector2(7.0, 5.0), Vector2(-7.0, 5.0), FLOOR0_H, 0.45, true, "masonry"
			),
			_wall(
				"f0_west", Vector2(-7.0, 5.0), Vector2(-7.0, -5.0), FLOOR0_H, 0.45, true, "masonry"
			),
			# Interior partition separating Main Hall from Storeroom (with toggleable door)
			_wall(
				"f0_part_store",
				Vector2(3.0, -5.0),
				Vector2(3.0, 5.0),
				FLOOR0_H,
				0.30,
				false,
				"plaster"
			),
			# Low stair side divider (under stairwell landing)
			_wall(
				"f0_stair_wall",
				Vector2(-4.4, -4.8),
				Vector2(-4.4, -2.2),
				FLOOR0_H,
				0.25,
				false,
				"wood"
			),
		],
		"lights":
		[
			{
				"id": "f0_hearth",
				"xz": Vector2(-2.0, -4.1),
				"radius": 6.8,
				"color": Color(1.0, 0.62, 0.24),
				"strength": 1.0,
				"kind": "hearth",
			},
			{
				"id": "f0_hall_lamp",
				"xz": Vector2(-0.5, 0.4),
				"radius": 5.4,
				"color": Color(1.0, 0.78, 0.42),
				"strength": 0.90,
				"kind": "lamp",
			},
			{
				"id": "f0_taproom_sconce",
				"xz": Vector2(-5.4, 3.6),
				"radius": 4.2,
				"color": Color(1.0, 0.72, 0.36),
				"strength": 0.78,
				"kind": "torch",
			},
		],
		"stairs":
		{
			"rect": Rect2(-6.8, -4.8, 2.4, 3.6),
			"from_y": FLOOR0_Y,
			"to_y": FLOOR1_Y,
			"direction": Vector2(0.0, -1.0),
		},
	}

	var floor1 := {
		"index": 1,
		"floor_y": FLOOR1_Y,
		"ceiling_h": FLOOR1_H,
		"slab_thickness": 0.22,
		"slab_outline": _rect_poly(-7.0, -5.0, 7.0, 5.0),
		"slab_openings": [atrium_opening, stair_opening] as Array[PackedVector2Array],
		"rooms":
		[
			{
				"id": "balcony_south",
				"name": "South Balcony",
				"outline": _rect_poly(-7.0, 1.8, 3.0, 5.0),
				"surface": "tavern_planks",
				"interior": true,
			},
			{
				"id": "balcony_west",
				"name": "West Gallery",
				"outline": _rect_poly(-7.0, -1.2, -3.8, 1.8),
				"surface": "tavern_planks",
				"interior": true,
			},
			{
				"id": "balcony_north",
				"name": "North Catwalk",
				"outline": _rect_poly(-4.4, -5.0, 3.0, -3.8),
				"surface": "tavern_planks",
				"interior": true,
			},
			{
				"id": "guest_south",
				"name": "South Guest Room",
				"outline": _rect_poly(3.0, 0.0, 7.0, 5.0),
				"surface": "tavern_planks",
				"interior": true,
			},
			{
				"id": "guest_north",
				"name": "North Guest Room",
				"outline": _rect_poly(3.0, -5.0, 7.0, 0.0),
				"surface": "tavern_planks",
				"interior": true,
			},
		],
		"walls":
		[
			# Upper exterior half-timber/plaster shell
			_wall(
				"f1_north", Vector2(-7.0, -5.0), Vector2(7.0, -5.0), FLOOR1_H, 0.40, true, "plaster"
			),
			_wall(
				"f1_east", Vector2(7.0, -5.0), Vector2(7.0, 5.0), FLOOR1_H, 0.40, true, "plaster"
			),
			_wall(
				"f1_south", Vector2(7.0, 5.0), Vector2(-7.0, 5.0), FLOOR1_H, 0.40, true, "plaster"
			),
			_wall(
				"f1_west", Vector2(-7.0, 5.0), Vector2(-7.0, -5.0), FLOOR1_H, 0.40, true, "plaster"
			),
			# Guest room wing partitions
			_wall(
				"f1_part_wing",
				Vector2(3.0, -5.0),
				Vector2(3.0, 5.0),
				FLOOR1_H,
				0.28,
				false,
				"plaster"
			),
			_wall(
				"f1_part_mid",
				Vector2(3.0, 0.0),
				Vector2(7.0, 0.0),
				FLOOR1_H,
				0.28,
				false,
				"plaster"
			),
			# Atrium 1.0 m timber balustrades (low parapets: pass 2D eye-height LoS, tested in 3D)
			_wall(
				"f1_rail_s",
				Vector2(-3.8, 1.8),
				Vector2(2.6, 1.8),
				1.0,
				0.14,
				false,
				"balustrade",
				false
			),
			_wall(
				"f1_rail_w",
				Vector2(-3.8, -3.8),
				Vector2(-3.8, 1.8),
				1.0,
				0.14,
				false,
				"balustrade",
				false
			),
			_wall(
				"f1_rail_n",
				Vector2(-3.8, -3.8),
				Vector2(2.6, -3.8),
				1.0,
				0.14,
				false,
				"balustrade",
				false
			),
			_wall(
				"f1_rail_e",
				Vector2(2.6, -3.8),
				Vector2(2.6, 1.8),
				1.0,
				0.14,
				false,
				"balustrade",
				false
			),
		],
		"lights":
		[
			{
				"id": "f1_balcony_lamp",
				"xz": Vector2(-5.2, 3.2),
				"radius": 5.5,
				"color": Color(1.0, 0.80, 0.45),
				"strength": 0.92,
				"kind": "lamp",
			},
			{
				"id": "f1_guest_s_lamp",
				"xz": Vector2(5.1, 2.6),
				"radius": 4.2,
				"color": Color(1.0, 0.68, 0.50),
				"strength": 0.88,
				"kind": "torch",
			},
		],
	}

	plan.floors = [floor0, floor1]
	plan.portals = [
		# Floor 0 Doors
		_door("door_front", 0, Vector2(-1.0, 5.0), Vector2(1.0, 5.0), false, true, "Front Door"),
		_door(
			"door_storeroom",
			0,
			Vector2(3.0, -0.75),
			Vector2(3.0, 0.75),
			false,
			false,
			"Storeroom Door"
		),
		# Floor 0 Exterior Windows (automatic daylight shafts under summer open-sky mood)
		_window("win_f0_south_w", 0, Vector2(-5.2, 5.0), Vector2(-3.4, 5.0), Vector2(0.0, -1.0)),
		_window("win_f0_south_e", 0, Vector2(4.2, 5.0), Vector2(5.8, 5.0), Vector2(0.0, -1.0)),
		_window("win_f0_west", 0, Vector2(-7.0, 0.4), Vector2(-7.0, 2.4), Vector2(1.0, 0.0)),
		_window("win_f0_east", 0, Vector2(7.0, -2.8), Vector2(7.0, -1.0), Vector2(-1.0, 0.0)),
		# Floor 1 Doors
		_door(
			"door_guest_south",
			1,
			Vector2(3.0, 2.6),
			Vector2(3.0, 3.9),
			false,
			false,
			"South Guest Door"
		),
		_door(
			"door_guest_north",
			1,
			Vector2(3.0, -4.7),
			Vector2(3.0, -3.9),
			false,
			false,
			"North Guest Door"
		),
		# Floor 1 Exterior Windows
		_window("win_f1_south", 1, Vector2(-2.6, 5.0), Vector2(-0.6, 5.0), Vector2(0.0, -1.0)),
		_window("win_f1_west", 1, Vector2(-7.0, 0.8), Vector2(-7.0, 2.6), Vector2(1.0, 0.0)),
		_window("win_f1_east_s", 1, Vector2(7.0, 1.8), Vector2(7.0, 3.4), Vector2(-1.0, 0.0)),
		_window("win_f1_east_n", 1, Vector2(7.0, -3.4), Vector2(7.0, -1.8), Vector2(-1.0, 0.0)),
		# Stair portal connecting Floor 0 <-> Floor 1
		{
			"id": "stair_main",
			"kind": BuildingPlan.PORTAL_STAIR,
			"floor": 0,
			"to_floor": 1,
			"a": Vector2(-5.6, -1.2),
			"b": Vector2(-5.6, -4.6),
			"sill_y": 0.0,
			"head_y": FLOOR0_H,
			"open": true,
			"exterior": false,
			"inward": Vector2(0.0, -1.0),
			"label": "Main Stairwell",
		},
	]
	return plan


static func _rect_poly(x0: float, z0: float, x1: float, z1: float) -> PackedVector2Array:
	return PackedVector2Array([Vector2(x0, z0), Vector2(x1, z0), Vector2(x1, z1), Vector2(x0, z1)])


static func _wall(
	id: String,
	a: Vector2,
	b: Vector2,
	height: float,
	thickness: float,
	exterior: bool,
	style: String,
	blocks_sight := true
) -> Dictionary:
	return {
		"id": id,
		"a": a,
		"b": b,
		"height": height,
		"thickness": thickness,
		"exterior": exterior,
		"style": style,
		"blocks_sight": blocks_sight,
	}


static func _door(
	id: String, floor_idx: int, a: Vector2, b: Vector2, is_open: bool, exterior: bool, label: String
) -> Dictionary:
	return {
		"id": id,
		"kind": BuildingPlan.PORTAL_DOOR,
		"floor": floor_idx,
		"to_floor": floor_idx,
		"a": a,
		"b": b,
		"sill_y": 0.0,
		"head_y": 2.2,
		"open": is_open,
		"exterior": exterior,
		"inward": Vector2.ZERO,
		"label": label,
	}


static func _window(
	id: String, floor_idx: int, a: Vector2, b: Vector2, inward: Vector2
) -> Dictionary:
	return {
		"id": id,
		"kind": BuildingPlan.PORTAL_WINDOW,
		"floor": floor_idx,
		"to_floor": floor_idx,
		"a": a,
		"b": b,
		"sill_y": 1.0,
		"head_y": 2.35,
		"open": true,
		"exterior": true,
		"inward": inward,
		"label": id,
	}
