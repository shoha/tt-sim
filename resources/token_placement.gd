class_name TokenPlacement
extends Resource

## Represents a placed token in a level definition (static, design-time data).
## Stores the asset identity, position, and custom stats used when spawning.
##
## Relationship to TokenState:
##   TokenPlacement is level-design data — it lives inside LevelData and is
##   saved/loaded with the level file.  It uses placement_id as its unique key.
##   TokenState is runtime network-sync data — it lives inside GameState and
##   tracks the live in-game state of each token (position, health, etc.).
##   When a level loads, each TokenPlacement spawns a BoardToken, and the token's
##   TokenState comes from it (TokenState.from_board_token) for network synchronization.

## Asset identification (pack-based system)
@export var pack_id: String = ""
@export var asset_id: String = ""
@export var variant_id: String = "default"

## An avatar token's recipe (docs/ASSET_PIPELINE.md section 10 "Recipe"), built from the
## kit every client ships, so no asset ids are needed; empty for a pack token. A placement
## is an avatar exactly when this is set (is_avatar). Kept as the author wrote it, not
## resolved, so a client with a newer kit shows the parts this one fell back from.
@export var avatar_recipe: Dictionary = {}

## Transform data
@export var position: Vector3 = Vector3.ZERO
@export var rotation_y: float = 0.0
@export var scale: Vector3 = Vector3.ONE

## Token properties (overrides defaults if set)
@export_group("Token Properties")
@export var token_name: String = ""
@export var is_player_controlled: bool = false
@export var max_health: int = 100
@export var current_health: int = 100

## Visibility
@export_group("Visibility")
@export var is_visible_to_players: bool = true
@export var vision_radius_m: float = -1.0
@export var darkvision_radius_m: float = 0.0

## Status effects
@export_group("Status")
@export var status_effects: Array[String] = []
@export var is_alive: bool = true

## Unique identifier for this placement (also used as network_id)
@export var placement_id: String = ""


func _init() -> void:
	placement_id = _generate_id()


static func _generate_id() -> String:
	return str(Time.get_unix_time_from_system()) + "_" + str(randi() % 10000)


## Create a TokenPlacement from an existing BoardToken
static func from_board_token(
	token: Node3D, pack: String, asset: String, variant: String = "default"
) -> TokenPlacement:
	var placement = TokenPlacement.new()
	placement.pack_id = pack
	placement.asset_id = asset
	placement.variant_id = variant
	placement.sync_from_board_token(token)
	return placement


## Whether this placement is an avatar token (it carries a recipe, not pack asset ids).
func is_avatar() -> bool:
	return not avatar_recipe.is_empty()


## Copy the live token's transform and stats into this placement. Leaves the
## asset ids and placement_id alone. This is the single place that knows which
## BoardToken fields a placement persists; the in-play save path uses it too.
## An avatar token's recipe is copied too: unlike the asset ids it can change live
## (AvatarTokenFactory.set_recipe).
func sync_from_board_token(token: Node3D) -> void:
	if token.is_avatar():
		avatar_recipe = token.avatar_recipe.duplicate(true)
	# Read position from rigid_body since that's what gets moved during gameplay
	var rigid_body: Node3D = token.get_rigid_body()
	if rigid_body:
		position = rigid_body.global_position
		rotation_y = rigid_body.rotation.y
		scale = rigid_body.scale
	else:
		position = token.global_position
		rotation_y = token.rotation.y
		scale = token.scale

	token_name = token.token_name
	is_player_controlled = token.is_player_controlled
	max_health = token.max_health
	current_health = token.current_health
	is_visible_to_players = token.is_visible_to_players
	vision_radius_m = token.vision_radius_m
	darkvision_radius_m = token.darkvision_radius_m
	status_effects = token.status_effects.duplicate()
	is_alive = token.is_alive


## Apply this placement's properties to a BoardToken
## Note: Positions the rigid_body since that's what the drag system moves
func apply_to_token(token: Node3D) -> void:
	# The rigid_body is what gets moved during gameplay, so position it
	var rigid_body = token.get_rigid_body()
	if rigid_body:
		rigid_body.position = position
		rigid_body.rotation.y = rotation_y
		rigid_body.scale = scale
	else:
		token.position = position
		token.rotation.y = rotation_y
		token.scale = scale

	if token_name != "":
		token.token_name = token_name
	token.is_player_controlled = is_player_controlled
	token.max_health = max_health
	token.current_health = current_health
	token.is_alive = is_alive
	# Restore status effects
	token.status_effects = status_effects.duplicate()
	# Use the setter to ensure visibility visuals are updated
	token.set_visible_to_players(is_visible_to_players)
	token.vision_radius_m = vision_radius_m
	token.darkvision_radius_m = darkvision_radius_m


## Convert to dictionary for network transmission (and level.json). "avatar_recipe" is
## written only for an avatar, so a pack token's entry is what it always was.
func to_dict() -> Dictionary:
	var out := {
		"placement_id": placement_id,
		"pack_id": pack_id,
		"asset_id": asset_id,
		"variant_id": variant_id,
		"position": SerializationUtils.vec3_to_dict(position),
		"rotation_y": rotation_y,
		"scale": SerializationUtils.vec3_to_dict(scale),
		"token_name": token_name,
		"is_player_controlled": is_player_controlled,
		"max_health": max_health,
		"current_health": current_health,
		"is_visible_to_players": is_visible_to_players,
		"status_effects": status_effects.duplicate(),
		"is_alive": is_alive,
	}
	if is_avatar():
		out["avatar_recipe"] = avatar_recipe.duplicate(true)
	if vision_radius_m >= 0.0:
		out["vision_radius_m"] = vision_radius_m
	if darkvision_radius_m > 0.0:
		out["darkvision_radius_m"] = darkvision_radius_m
	return out


## Create from dictionary (for network reception)
static func from_dict(data: Dictionary) -> TokenPlacement:
	var placement = TokenPlacement.new()
	var pid = data.get("placement_id", "")
	placement.placement_id = pid if pid != "" else _generate_id()
	placement.pack_id = data.get("pack_id", "")
	placement.asset_id = data.get("asset_id", "")
	placement.variant_id = data.get("variant_id", "default")
	var recipe: Variant = data.get("avatar_recipe", {})
	if recipe is Dictionary:
		placement.avatar_recipe = AvatarRecipe.normalized(recipe)

	placement.position = SerializationUtils.dict_to_vec3(data.get("position", {}))
	placement.rotation_y = data.get("rotation_y", 0.0)
	placement.scale = SerializationUtils.dict_to_vec3(data.get("scale", {}), Vector3.ONE)

	placement.token_name = data.get("token_name", "")
	placement.is_player_controlled = data.get("is_player_controlled", false)
	placement.max_health = data.get("max_health", 100)
	placement.current_health = data.get("current_health", 100)
	placement.is_visible_to_players = data.get("is_visible_to_players", true)
	placement.vision_radius_m = float(data.get("vision_radius_m", -1.0))
	placement.darkvision_radius_m = float(data.get("darkvision_radius_m", 0.0))

	# Handle typed array conversion for status_effects
	var effects_data = data.get("status_effects", [])
	placement.status_effects.clear()
	for effect in effects_data:
		placement.status_effects.append(str(effect))

	placement.is_alive = data.get("is_alive", true)

	return placement
