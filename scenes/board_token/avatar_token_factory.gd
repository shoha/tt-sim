class_name AvatarTokenFactory
extends RefCounted

## Builds avatar tokens: board tokens whose model is a figure AvatarKit assembles from a
## recipe (docs/ASSET_PIPELINE.md section 10 "Recipe") and the kit every client ships under
## res://assets/avatar_kit/, so nothing is downloaded and a peer needs only the recipe.
##
## An avatar token is an ordinary BoardToken (same rigid body, drag, controller and glow,
## assembled by BoardTokenFactory._assemble_token) with:
## - `avatar_recipe` set (BoardToken.is_avatar) and empty pack ids; the recipe rides along
##   wherever a pack token's ids do (TokenPlacement, TokenState, level.json, the host's
##   state sync, undo);
## - an AvatarTokenView under the rigid body holding the figure and drawing it baked into one
##   static mesh (AvatarFigureBake; hidden fade and shade);
## - its own collision capsule round the figure's posed body core (AvatarExtent), which
##   sizes the selection glow, the drag height and the landing.
##
## The kit is loaded once per session (kit()). A recipe naming what this kit lacks still
## builds: AvatarRecipe falls back per slot and AvatarKit prints each fallback.
##
## For the builder: set_recipe(token, recipe) rebuilds a placed token's figure and capsule
## in place; LevelPlayController.set_avatar_recipe also syncs GameState and the network.

const DEFAULT_NAME := "Avatar"
const MPFB2_ENGINE := "mpfb2"
const MPFB2_RECIPE_PATH := "res://utils/character_creator_recipe.gd"
const MPFB2_VIEW_PATH := "res://scenes/board_token/mpfb2_token_view.gd"
const MPFB2_VIEW_NAME := "Mpfb2View"

static var _kit: AvatarKit = null
static var _kit_tried := false


## Whether `recipe` targets the MPFB2 character creator engine (format 2) rather than AvatarKit.
static func is_mpfb2(recipe: Dictionary) -> bool:
	return String(recipe.get("engine", "")) == MPFB2_ENGINE


## The session's avatar kit, loaded on first use; null when the kit is missing or broken.
static func kit() -> AvatarKit:
	if not _kit_tried:
		_kit_tried = true
		_kit = AvatarKit.load_kit()
		if _kit == null:
			push_error("AvatarTokenFactory: the avatar kit did not load")
	return _kit


## A token showing the figure `recipe` describes, named `token_name` (DEFAULT_NAME when
## empty), with a fresh network id; null when there is no kit.
static func create(recipe: Dictionary, token_name: String = "") -> BoardToken:
	if is_mpfb2(recipe):
		return _create_mpfb2(recipe, token_name)
	var avatar_kit := kit()
	if avatar_kit == null:
		return null
	var normalized := AvatarRecipe.normalized(recipe)
	var figure := avatar_kit.build_figure(normalized)
	var view := AvatarTokenView.new()
	view.set_figure(figure)

	# The same body as every token (BoardTokenFactory._build_rigid_body): no gravity, layer 2
	# so drag rays (layer 1) miss it, no collisions, rotation set only by code.
	var rb := RigidBody3D.new()
	rb.name = "RigidBody3D"
	rb.gravity_scale = 0.0
	rb.collision_layer = 2
	rb.collision_mask = 0
	rb.axis_lock_angular_x = true
	rb.axis_lock_angular_y = true
	rb.axis_lock_angular_z = true
	var collision := CollisionShape3D.new()
	collision.name = "CollisionShape3D"
	collision.shape = _capsule_for(avatar_kit, figure)
	rb.add_child(collision)
	rb.add_child(view)

	var token := BoardTokenFactory._assemble_token(rb, collision)
	token.avatar_recipe = normalized
	token.network_id = BoardTokenFactory._generate_network_id()
	token.token_name = token_name if not token_name.is_empty() else DEFAULT_NAME
	token.name = token.token_name
	return token


## A token for a level placement that carries a recipe (TokenPlacement.is_avatar), with the
## placement's id as its network id and the placement's transform and stats applied.
static func create_from_placement(placement: TokenPlacement) -> BoardToken:
	var token := create(placement.avatar_recipe, placement.token_name)
	if token == null:
		return null
	token.network_id = placement.placement_id
	token.set_meta("placement_id", placement.placement_id)
	placement.apply_to_token(token)
	return token


## Gives `token`'s figure `recipe`, rebuilding only what changed: new colors or face cells
## swap the parts' materials (AvatarKit.apply_look), a new stance re-poses the skeleton
## (apply_stance) and re-sizes the capsule, and new parts or proportions build a new figure.
## A changed capsule resizes the glow and drag height; the transform, hidden fade and
## everything else are kept. Returns false for a token that is not an avatar or when there
## is no kit. Local only: callers that need the change saved and synced use
## LevelPlayController.set_avatar_recipe. New parts or colors re-dress the token ghost.
static func set_recipe(token: BoardToken, recipe: Dictionary) -> bool:
	var done := _apply_recipe(token, recipe)
	if done:
		TokenGhost.dress(token)
	return done


static func _apply_recipe(token: BoardToken, recipe: Dictionary) -> bool:
	var mpfb2_view := mpfb2_view_of(token)
	if mpfb2_view != null:
		return _apply_mpfb2_recipe(token, mpfb2_view, recipe)
	if is_mpfb2(recipe):
		return false
	var view := view_of(token)
	var avatar_kit := kit()
	if view == null or avatar_kit == null:
		return false
	var normalized := AvatarRecipe.normalized(recipe)
	var built: Dictionary = view.figure.get_meta("avatar_recipe", {}) if view.figure != null else {}
	var fresh := avatar_kit.resolve(normalized)
	token.avatar_recipe = normalized
	var reshaped: bool = (
		built.is_empty() or fresh.parts != built.parts or fresh.proportions != built.proportions
	)
	if reshaped:
		view.set_figure(avatar_kit.build_figure(normalized))
	else:
		# Only what changed: colors and face are material swaps, a stance is a new pose
		# (and a new capsule, below); neither touches the meshes or skins.
		if fresh.colors != built.colors or fresh.face != built.face:
			avatar_kit.apply_look(view.figure, normalized)
		if fresh.stance == built.stance:
			view.refresh_mesh()
			return true
		avatar_kit.apply_stance(view.figure, normalized)
		view.refresh_mesh()
	var collision := _collision_of(token)
	var capsule := _capsule_for(avatar_kit, view.figure)
	if collision != null and collision.shape != capsule:
		collision.shape = capsule
		# Before it enters the tree the glow sizes itself from the same node (deferred).
		if token.get_selection_glow() and token.is_inside_tree():
			token.get_selection_glow().update_size_from_collision(collision)
		if token.get_dragging_object():
			token.get_dragging_object().update_height_offset()
	return true


## The token's AvatarTokenView, or null for a pack or MPFB2 token.
static func view_of(token: BoardToken) -> AvatarTokenView:
	if token == null or token.rigid_body == null:
		return null
	return token.rigid_body.get_node_or_null(AvatarTokenView.NODE_NAME) as AvatarTokenView


## The token's lazy-loaded Mpfb2View node, or null for a pack or AvatarKit token.
static func mpfb2_view_of(token: BoardToken) -> Node3D:
	if token == null or token.rigid_body == null:
		return null
	return token.rigid_body.get_node_or_null(MPFB2_VIEW_NAME) as Node3D


static func _create_mpfb2(recipe: Dictionary, token_name: String) -> BoardToken:
	var mpfb2_recipe: Variant = load(MPFB2_RECIPE_PATH)
	var mpfb2_view_script: Variant = load(MPFB2_VIEW_PATH)
	if mpfb2_recipe == null or mpfb2_view_script == null:
		push_error("AvatarTokenFactory: MPFB2 token modules failed to load")
		return null

	var normalized: Dictionary = mpfb2_recipe.normalized(recipe)
	var view: Node3D = mpfb2_view_script.new()
	if not view.apply_recipe(normalized):
		view.free()
		return null

	var rb := RigidBody3D.new()
	rb.name = "RigidBody3D"
	rb.gravity_scale = 0.0
	rb.collision_layer = 2
	rb.collision_mask = 0
	rb.axis_lock_angular_x = true
	rb.axis_lock_angular_y = true
	rb.axis_lock_angular_z = true

	var collision := CollisionShape3D.new()
	collision.name = "CollisionShape3D"
	collision.shape = view.collision_shape()
	rb.add_child(collision)
	rb.add_child(view)

	var anim_player: AnimationPlayer = view.animation_player()
	if anim_player != null:
		var anim_tree := BoardTokenAnimationTreeFactory.create()
		anim_tree.anim_player = anim_player
		rb.add_child(anim_tree)
		view.bind_animation_tree(anim_tree)

	var token := BoardTokenFactory._assemble_token(rb, collision)
	token.avatar_recipe = normalized
	token.network_id = BoardTokenFactory._generate_network_id()
	token.token_name = token_name if not token_name.is_empty() else DEFAULT_NAME
	token.name = token.token_name
	return token


static func _apply_mpfb2_recipe(
	token: BoardToken, mpfb2_view: Node3D, recipe: Dictionary
) -> bool:
	if not is_mpfb2(recipe):
		return false
	var mpfb2_recipe: Variant = load(MPFB2_RECIPE_PATH)
	if mpfb2_recipe == null:
		return false
	var normalized: Dictionary = mpfb2_recipe.normalized(recipe)
	if not mpfb2_view.apply_recipe(normalized):
		return false
	token.avatar_recipe = normalized
	var collision := _collision_of(token)
	var capsule: Shape3D = mpfb2_view.collision_shape()
	if collision != null and collision.shape != capsule:
		collision.shape = capsule
		if token.get_selection_glow() and token.is_inside_tree():
			token.get_selection_glow().update_size_from_collision(collision)
		if token.get_dragging_object():
			token.get_dragging_object().update_height_offset()
	return true


static func _collision_of(token: BoardToken) -> CollisionShape3D:
	for child in token.rigid_body.get_children():
		if child is CollisionShape3D:
			return child
	return null


## The figure's capsule, shared with every figure of the same size (AvatarExtent).
static func _capsule_for(avatar_kit: AvatarKit, figure: Node3D) -> Shape3D:
	var size := AvatarExtent.capsule(avatar_kit, figure)
	return AvatarExtent.capsule_shape(size.radius, size.height)
