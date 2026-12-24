class_name TokenState
extends Resource

## Runtime state data for a token, designed for network synchronization.
## This resource contains all data needed to represent and sync a token's
## live in-game state. Separated from BoardToken to enable clean network
## state management.
##
## Relationship to TokenPlacement:
##   TokenPlacement is static level-design data (saved in level files).
##   TokenState is dynamic runtime data (managed by GameState for networking).
##   network_id corresponds to TokenPlacement.placement_id for tokens that
##   originated from a level file.
##
## Usage:
##   - GameState maintains a dictionary of TokenState objects
##   - Changes to TokenState emit signals that visuals can observe
##   - Netfox can sync TokenState properties directly
##
## Network Considerations:
##   - All properties are designed to be serializable
##   - The network_id is the unique identifier across host/clients
##   - Changes should go through GameState for proper signal emission

## Unique identifier for network synchronization
## Matches BoardToken.network_id and TokenPlacement.placement_id
@export var network_id: String = ""

## Asset identification (for recreating the token visual)
@export_group("Asset")
@export var pack_id: String = ""
@export var asset_id: String = ""
@export var variant_id: String = "default"
## An avatar token's recipe (TokenPlacement.avatar_recipe); empty for a pack token. A peer
## rebuilds the figure from it and its own kit, so the recipe is all that crosses the wire.
@export var avatar_recipe: Dictionary = {}

## Transform data
@export_group("Transform")
@export var position: Vector3 = Vector3.ZERO
@export var rotation: Vector3 = Vector3.ZERO
@export var scale: Vector3 = Vector3.ONE

## Entity identification
@export_group("Identity")
@export var token_name: String = "Token"
@export var is_player_controlled: bool = false
@export var character_id: String = ""

## Health and combat state
@export_group("Health")
@export var max_health: int = 100
@export var current_health: int = 100
@export var is_alive: bool = true

## Visibility
@export_group("Visibility")
@export var is_visible_to_players: bool = true
@export var is_hidden_from_gm: bool = false
## Per-token vision radius in meters (< 0.0 inherits the table's default vision radius; 0.0 blind).
@export var vision_radius_m: float = -1.0
## Darkvision radius override in meters (> 0.0 guarantees at least this vision reach).
@export var darkvision_radius_m: float = 0.0

## Status effects
@export_group("Status")
@export var status_effects: Array[String] = []


## Create a TokenState from a BoardToken
static func from_board_token(token: Node3D) -> TokenState:
	var state = TokenState.new()
	state.network_id = token.network_id

	# Get asset info from typed properties
	state.pack_id = token.pack_id
	state.asset_id = token.asset_id
	state.variant_id = token.variant_id
	state.avatar_recipe = token.avatar_recipe.duplicate(true)

	# Transform from rigid body (what actually moves)
	# Use global transforms because _sync_parent_position moves rotation to BoardToken
	var rigid_body = token.get_rigid_body()
	if rigid_body:
		state.position = rigid_body.global_position
		state.rotation = rigid_body.global_rotation
		# Not rigid_body.scale: the spawn pop-in tween makes that transient.
		state.scale = token.get_logical_scale()
	else:
		state.position = token.global_position
		state.rotation = token.global_rotation
		state.scale = token.scale

	# Identity
	state.token_name = token.token_name
	state.is_player_controlled = token.is_player_controlled
	state.character_id = token.character_id

	# Health
	state.max_health = token.max_health
	state.current_health = token.current_health
	state.is_alive = token.is_alive

	# Visibility
	state.is_visible_to_players = token.is_visible_to_players
	state.is_hidden_from_gm = token.is_hidden_from_gm
	state.vision_radius_m = token.vision_radius_m
	state.darkvision_radius_m = token.darkvision_radius_m

	# Status
	state.status_effects = token.status_effects.duplicate()

	return state


## Apply this state to a BoardToken
## On clients, uses interpolation for smooth motion
## On host or for initial placement, applies immediately
func apply_to_token(token: Node3D, use_interpolation: bool = true) -> void:
	# A changed recipe rebuilds the figure (the builder edits a placed avatar live).
	if not avatar_recipe.is_empty() and token.avatar_recipe != avatar_recipe:
		var avatar_factory: Variant = load("res://scenes/board_token/avatar_token_factory.gd")
		avatar_factory.set_recipe(token, avatar_recipe)

	# Transform - use interpolation on clients for smooth motion
	if use_interpolation and NetworkManager.is_client():
		token.set_interpolation_target(position, rotation, scale)
	else:
		token.set_transform_immediate(position, rotation, scale)

	# Identity
	token.token_name = token_name
	token.is_player_controlled = is_player_controlled
	token.character_id = character_id

	# Health - emit signal if changed so animations can play
	var old_health = token.current_health
	var health_changed = token.current_health != current_health or token.max_health != max_health
	token.max_health = max_health
	token.current_health = current_health
	token.is_alive = is_alive
	if health_changed:
		token.health_changed.emit(current_health, max_health, old_health)

	# Visibility (use setter to update visuals)
	token.set_visible_to_players(is_visible_to_players)
	token.is_hidden_from_gm = is_hidden_from_gm
	if (
		not is_equal_approx(token.vision_radius_m, vision_radius_m)
		or not is_equal_approx(token.darkvision_radius_m, darkvision_radius_m)
	):
		token.vision_radius_m = vision_radius_m
		token.darkvision_radius_m = darkvision_radius_m
		token.vision_changed.emit()

	# Status effects (use setter when available so local overlays & signals refresh)
	if token.has_method(&"set_status_effects"):
		token.call(&"set_status_effects", status_effects)
	else:
		token.status_effects = status_effects.duplicate()


## Convert to a dictionary for network transmission. "avatar_recipe" is sent only for an
## avatar token, so a pack token's payload is unchanged.
func to_dict() -> Dictionary:
	var out := {
		"network_id": network_id,
		"pack_id": pack_id,
		"asset_id": asset_id,
		"variant_id": variant_id,
		"position": SerializationUtils.vec3_to_dict(position),
		"rotation": SerializationUtils.vec3_to_dict(rotation),
		"scale": SerializationUtils.vec3_to_dict(scale),
		"token_name": token_name,
		"is_player_controlled": is_player_controlled,
		"character_id": character_id,
		"max_health": max_health,
		"current_health": current_health,
		"is_alive": is_alive,
		"is_visible_to_players": is_visible_to_players,
		"is_hidden_from_gm": is_hidden_from_gm,
		"status_effects": status_effects.duplicate(),
	}
	if not avatar_recipe.is_empty():
		out["avatar_recipe"] = avatar_recipe.duplicate(true)
	if vision_radius_m >= 0.0:
		out["vision_radius_m"] = vision_radius_m
	if darkvision_radius_m > 0.0:
		out["darkvision_radius_m"] = darkvision_radius_m
	return out


## Create a TokenState from a dictionary (for network reception)
static func from_dict(data: Dictionary) -> TokenState:
	var state = TokenState.new()
	state.network_id = data.get("network_id", "")
	state.pack_id = data.get("pack_id", "")
	state.asset_id = data.get("asset_id", "")
	state.variant_id = data.get("variant_id", "default")
	var recipe: Variant = data.get("avatar_recipe", {})
	if recipe is Dictionary:
		state.avatar_recipe = AvatarRecipe.normalized(recipe)

	state.position = SerializationUtils.dict_to_vec3(data.get("position", {}))
	state.rotation = SerializationUtils.dict_to_vec3(data.get("rotation", {}))
	state.scale = SerializationUtils.dict_to_vec3(data.get("scale", {}), Vector3.ONE)

	state.token_name = data.get("token_name", "Token")
	state.is_player_controlled = data.get("is_player_controlled", false)
	state.character_id = data.get("character_id", "")
	state.max_health = data.get("max_health", 100)
	state.current_health = data.get("current_health", 100)
	state.is_alive = data.get("is_alive", true)
	state.is_visible_to_players = data.get("is_visible_to_players", true)
	state.is_hidden_from_gm = data.get("is_hidden_from_gm", false)
	state.vision_radius_m = float(data.get("vision_radius_m", -1.0))
	state.darkvision_radius_m = float(data.get("darkvision_radius_m", 0.0))
	# Handle typed array conversion for status_effects with strict untrusted bounds
	# (kept inline rather than naming TokenStatus so TokenState adds zero boot-graph scripts).
	var effects_data: Variant = data.get("status_effects", [])
	state.status_effects.clear()
	if effects_data is Array:
		var seen_effects := {}
		for effect in effects_data as Array:
			if state.status_effects.size() >= 12:
				break
			if not effect is String:
				continue
			var clean := (effect as String).strip_edges()
			if clean.length() > 28:
				clean = clean.substr(0, 28).strip_edges()
			if clean.is_empty():
				continue
			var key := clean.to_lower()
			if seen_effects.has(key):
				continue
			seen_effects[key] = true
			state.status_effects.append(clean)

	return state


## Return a dictionary of properties that differ between this state and another.
## Keys are property names, values are the new values (from `other`).
func diff(other: TokenState) -> Dictionary:
	var changes: Dictionary = {}
	for prop in [
		"position",
		"rotation",
		"scale",
		"token_name",
		"current_health",
		"max_health",
		"is_alive",
		"is_visible_to_players",
		"is_hidden_from_gm",
		"vision_radius_m",
		"darkvision_radius_m",
		"status_effects",
		"avatar_recipe",
	]:
		if get(prop) != other.get(prop):
			changes[prop] = other.get(prop)
	return changes
