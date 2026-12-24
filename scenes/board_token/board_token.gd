class_name BoardToken
extends Node3D

## Represents a PC or NPC token on the game board.
## Manages entity data like health, visibility, status, and visual feedback.
## Separated from interaction logic (BoardTokenController) and drag mechanics (DraggableToken).
##
## @warning Do not create with BoardToken.new() - use BoardTokenFactory instead.
## This class requires its scene structure to function properly.
##
## Runtime Scene Tree Structure (built by BoardTokenFactory):
## BoardToken (Node3D) - this script
## ├── Draggable3D (DraggableToken)
## │   └── RigidBody3D
## │       ├── CollisionShape3D
## │       ├── SelectionGlow (SelectionGlowRenderer) - hover/selection highlight
## │       ├── Model Scene (Armature, etc.)
## │       └── AnimationTree
## └── BoardTokenController
##
## HIGHLIGHT SYSTEM:
## Tokens can be visually highlighted via set_highlighted(bool). This shows/hides
## a glowing disc beneath the token using SelectionGlowRenderer. By default,
## BoardTokenController triggers this on mouse hover, but it can also be used
## for selection, targeting, or other visual states.
##
##   token.set_highlighted(true)           # Show glow
##   token.set_highlighted(false)          # Hide glow
##   token.set_highlight_color(Color.RED)  # Change glow color
##
## Usage:
##   Use BoardTokenFactory.create_from_scene() or BoardTokenFactory.create_from_config()
##   to create properly configured BoardToken instances.

# Signals for game state changes
signal health_changed(new_health: int, max_health: int, old_health: int)
signal died
signal revived
signal token_visibility_changed(is_visible: bool)
signal vision_changed
signal status_effect_added(effect: String)
signal status_effect_removed(effect: String)
signal transform_changed  # Emitted for any position/rotation/scale change
signal transform_updated  # Emitted during continuous manipulation (drag/rotate/scale)
signal highlight_changed(is_highlighted: bool)
signal token_landed(drop_height: float)  # Emitted when a locally-dragged token settles

## Godot group name for all active board tokens — used for efficient tree queries
const GROUP_NAME := "board_tokens"

# Spawn/removal animation constants
const SPAWN_ANIM_DURATION: float = 0.25
const REMOVAL_ANIM_DURATION: float = 0.2

# Network identification - stable unique ID for network synchronization
@export var network_id: String = ""

# Entity identification
@export var token_name: String = "Token"
@export var is_player_controlled: bool = false
@export var character_id: String = ""

# Health and status
@export var max_health: int = 100
@export var current_health: int = 100
@export var is_alive: bool = true

# Visibility and game state
@export var is_visible_to_players: bool = true
@export var is_hidden_from_gm: bool = false
## Per-token vision radius in meters (< 0.0 inherits the table default; 0.0 is blind).
@export var vision_radius_m: float = -1.0
## Darkvision radius override in meters (> 0.0 guarantees at least this vision reach).
@export var darkvision_radius_m: float = 0.0

# Status effects (could be expanded to a proper status effect system)
@export var status_effects: Array[String] = []

# Asset identification — set by BoardTokenFactory, used for network state capture
var pack_id: String = ""
var asset_id: String = ""
var variant_id: String = "default"
## An avatar token's recipe (AvatarTokenFactory builds the figure from it); empty for a pack
## token. Set it through AvatarTokenFactory.set_recipe, which rebuilds the figure.
var avatar_recipe: Dictionary = {}

# Selection/highlight state
var is_highlighted: bool = false

# Reference to child rigid body (set by BoardTokenFactory)
var rigid_body: RigidBody3D

## Set to true by BoardTokenFactory - detects improper instantiation
var _factory_created: bool = false

## Ordered stack of active highlight colors (one entry per add_highlight() call, LIFO).
## Lets remove_highlight() restore whichever color the next-remaining highlight should show
## instead of always resetting to the default (see MEMORY.md SelectionGlowRenderer notes).
var _highlight_colors: Array[Color] = []

## Tracks the last value passed to set_interactive() for lock-release restoration.
var _is_interactive: bool = false
## Purely local Fog-of-War perspective state (never synced or saved): hides unseen enemies for
## Players (and Preview as Player) and softly dims unseen enemies for the GM without mutating
## `is_visible_to_players`.
var _fow_hidden: bool = false
var _fow_gm_dimmed: bool = false
## Purely local multi-story building cutaway state (never synced or saved): hides tokens standing
## on building floors above the active cutaway floor without touching FoW or GM hide state.
var _cutaway_hidden: bool = false

## peer_id currently holding the drag lock on this token, or 0 if free.
var _drag_locked_by: int = 0

# References to child components (set by BoardTokenFactory)
var _dragging_object: DraggableToken
var _token_controller: BoardTokenController
var _selection_glow: SelectionGlowRenderer

# Spawn/removal animation state
var _spawn_tween: Tween
var _removal_tween: Tween
var _spawn_target_scale: Vector3 = Vector3.ONE
# True between hold_for_pop_in() and the pop-in that follows it: the token waits at near-zero scale.
var _pop_in_held := false


func _enter_tree() -> void:
	if not _factory_created:
		push_error("BoardToken: Use BoardTokenFactory.create_from_scene(), not .new()")
	add_to_group(GROUP_NAME)


func _exit_tree() -> void:
	remove_from_group(GROUP_NAME)


## Set interpolation target (called by network sync on clients)
## Delegates to DraggableToken for smooth movement with lean effects
func set_interpolation_target(p_position: Vector3, p_rotation: Vector3, p_scale: Vector3) -> void:
	if _dragging_object:
		_dragging_object.set_network_target(p_position, p_rotation, p_scale)
	elif rigid_body:
		# Fallback if no draggable component
		rigid_body.global_position = p_position
		rigid_body.global_rotation = p_rotation
		rigid_body.scale = p_scale


## Directly set transform without interpolation (for initial placement or host)
func set_transform_immediate(p_position: Vector3, p_rotation: Vector3, p_scale: Vector3) -> void:
	if _dragging_object:
		_dragging_object.set_transform_immediate(p_position, p_rotation, p_scale)
	elif rigid_body:
		if rigid_body.is_inside_tree():
			rigid_body.global_position = p_position
			rigid_body.global_rotation = p_rotation
		else:
			rigid_body.position = p_position
			rigid_body.rotation = p_rotation
		rigid_body.scale = p_scale


# Health management
func take_damage(amount: int) -> void:
	if not is_alive:
		return

	var old_health: int = current_health
	current_health = max(0, current_health + amount)
	var depleted: bool = current_health == 0 and old_health > 0
	# Flip is_alive before health_changed so a single listener (TokenSpawner's
	# GameState sync) sees the final state. `died` is kept as public API with no
	# listener today -- visuals run off health_changed.
	if depleted:
		is_alive = false
	health_changed.emit(current_health, max_health, old_health)
	if depleted:
		died.emit()


func heal(amount: int) -> void:
	# A downed token comes back through revive() so is_alive, `revived` and the
	# health signal all fire together. This is what the context menu's heal and
	# GameplayActionHistory's undo-of-a-killing-blow both rely on.
	if not is_alive:
		if amount > 0:
			revive(amount)
		return

	var old_health = current_health
	current_health = min(max_health, current_health + amount)
	health_changed.emit(current_health, max_health, old_health)


func set_max_health(new_max: int) -> void:
	var old_health = current_health
	var was_full: bool = current_health == max_health
	max_health = new_max
	if was_full:
		current_health = max_health
	health_changed.emit(current_health, max_health, old_health)


func revive(health_amount: int = -1) -> void:
	if is_alive:
		return

	var old_health = current_health
	is_alive = true
	if health_amount < 0:
		current_health = max_health
	else:
		current_health = min(health_amount, max_health)

	# is_alive is already true above so a single listener (TokenSpawner's
	# GameState sync) sees the final state on health_changed. `revived` is kept
	# as public API with no listener today -- visuals run off health_changed.
	health_changed.emit(current_health, max_health, old_health)
	revived.emit()


# Visibility management
func set_visible_to_players(is_visible_value: bool) -> void:
	is_visible_to_players = is_visible_value
	token_visibility_changed.emit(is_visible_value)
	_update_visibility_visuals()
	# A token hidden from players has no ghost (the GM already sees it dithered).
	TokenGhost.dress(self)


func toggle_visibility() -> void:
	set_visible_to_players(not is_visible_to_players)


# Status effect management
func has_status_effect(effect: String) -> bool:
	return TokenStatus.has_effect(status_effects, effect)


func add_status_effect(effect: String) -> bool:
	var norm := TokenStatus.normalize_effect(effect)
	if norm.is_empty() or status_effects.size() >= TokenStatus.MAX_EFFECTS_PER_TOKEN:
		return false
	if TokenStatus.has_effect(status_effects, norm):
		return false
	status_effects.append(norm)
	status_effect_added.emit(norm)
	return true


func remove_status_effect(effect: String) -> bool:
	var target := TokenStatus.normalize_effect(effect).to_lower()
	if target.is_empty():
		return false
	for i in status_effects.size():
		if status_effects[i].to_lower() == target:
			var removed := status_effects[i]
			status_effects.remove_at(i)
			status_effect_removed.emit(removed)
			return true
	return false


func toggle_status_effect(effect: String) -> bool:
	if has_status_effect(effect):
		remove_status_effect(effect)
		return false
	return add_status_effect(effect)


func set_status_effects(effects: Array) -> void:
	var next := TokenStatus.normalize_list(effects)
	if next == status_effects:
		return
	var prev := status_effects.duplicate()
	status_effects = next
	for old_eff in prev:
		if not TokenStatus.has_effect(status_effects, old_eff):
			status_effect_removed.emit(old_eff)
	for new_eff in status_effects:
		if not TokenStatus.has_effect(prev, new_eff):
			status_effect_added.emit(new_eff)


## Sets per-token vision radius in meters (< 0.0 inherits default vision radius; 0.0 = blind).
func set_vision_radius(radius_m: float) -> void:
	var clamped := -1.0 if radius_m < 0.0 else clampf(radius_m, 0.0, 200.0)
	if is_equal_approx(vision_radius_m, clamped):
		return
	vision_radius_m = clamped
	vision_changed.emit()


## Sets per-token darkvision override in meters (0.0 disables darkvision override).
func set_darkvision_radius(radius_m: float) -> void:
	var clamped := clampf(radius_m, 0.0, 200.0)
	if is_equal_approx(darkvision_radius_m, clamped):
		return
	darkvision_radius_m = clamped
	vision_changed.emit()


## Local-only Fog of War visibility override applied by VisibilityController. Does not touch
## `is_visible_to_players` (the GM's saved manual hide state).
func set_fow_visibility(visible_in_fow: bool, gm_dimmed: bool = false) -> void:
	var next_hidden := not visible_in_fow
	var next_dimmed := visible_in_fow and gm_dimmed
	if _fow_hidden == next_hidden and _fow_gm_dimmed == next_dimmed:
		return
	_fow_hidden = next_hidden
	_fow_gm_dimmed = next_dimmed
	_update_visibility_visuals()
	TokenGhost.dress(self)


## True when local Fog of War currently hides this token from the active perspective.
func is_hidden_by_fow() -> bool:
	return _fow_hidden


## True when Fog of War currently hides this token from Players — either directly hidden
## (`_fow_hidden` in Player / Preview-as-Player view) or dimmed on the GM's host view
## (`_fow_gm_dimmed` when outside allied Player sight).
func is_fow_unseen_by_players() -> bool:
	return _fow_hidden or _fow_gm_dimmed


## Local-only upper-floor cutaway hide state applied by BuildingPlayController. Does not touch
## `is_visible_to_players` or Fog of War state.
func set_cutaway_hidden(hidden: bool) -> void:
	if _cutaway_hidden == hidden:
		return
	_cutaway_hidden = hidden
	_update_visibility_visuals()
	TokenGhost.dress(self)


## True when local multi-story floor cutaway currently hides this token.
func is_hidden_by_cutaway() -> bool:
	return _cutaway_hidden


func _update_visibility_visuals() -> void:
	# Apply visual feedback when visibility is toggled
	# GM sees hidden tokens as semi-transparent, players don't see them at all
	if rigid_body:
		if _fow_hidden or _cutaway_hidden:
			rigid_body.visible = false
			rigid_body.input_ray_pickable = false
		elif is_visible_to_players:
			# Visible to everyone (or softly dimmed for GM when outside player FoW)
			rigid_body.visible = true
			_set_mesh_transparency(rigid_body, 0.55 if _fow_gm_dimmed else 1.0)
			# The player-side hide branch below clears input_ray_pickable; re-derive it
			# from the permission state so a re-shown token can be hovered again.
			set_interactive(_is_interactive)
		elif NetworkManager.has_gm_access():
			# GM/local: show as semi-transparent so they can still see and interact
			rigid_body.visible = true
			_set_mesh_transparency(rigid_body, 0.4)
			set_interactive(_is_interactive)
		else:
			# Player: completely hidden (also disable ray picking so invisible tokens can't be hovered)
			rigid_body.visible = false
			rigid_body.input_ray_pickable = false
	if _dragging_object:
		_dragging_object.refresh_resting_elevation()


# Highlight/selection management


## Add one highlight layer. The glow stays visible until all layers are removed.
## Layers are tracked LIFO: removing a layer restores whichever color the
## next-remaining layer wants, instead of clobbering an existing highlight color.
func add_highlight(color: Color = SelectionGlowRenderer.DEFAULT_GLOW_COLOR) -> void:
	_highlight_colors.append(color)
	set_highlight_color(color)
	if not is_highlighted:
		is_highlighted = true
		_update_highlight_visuals()
		highlight_changed.emit(is_highlighted)


## Remove one highlight layer. Glow hides only when the last layer is removed;
## otherwise the color reverts to whatever the next-remaining layer set.
func remove_highlight() -> void:
	if not _highlight_colors.is_empty():
		_highlight_colors.remove_at(_highlight_colors.size() - 1)
	if _highlight_colors.is_empty():
		if is_highlighted:
			set_highlight_color(SelectionGlowRenderer.DEFAULT_GLOW_COLOR)
			is_highlighted = false
			_update_highlight_visuals()
			highlight_changed.emit(is_highlighted)
	else:
		set_highlight_color(_highlight_colors[-1])


## Boolean convenience wrapper for add/remove_highlight (backwards-compatible).
func set_highlighted(highlighted: bool) -> void:
	if highlighted:
		add_highlight()
	else:
		remove_highlight()


func _update_highlight_visuals() -> void:
	if _selection_glow:
		if is_highlighted:
			_selection_glow.show_glow()
		else:
			_selection_glow.hide_glow()
	# The token ghost's rim turns gold while the token is selected or hovered.
	TokenGhost.dress(self)


## Set the highlight glow color
func set_highlight_color(color: Color) -> void:
	if _selection_glow:
		_selection_glow.set_glow_color(color)


## Whether this is an avatar token (it carries a recipe, not pack asset ids).
func is_avatar() -> bool:
	return not avatar_recipe.is_empty()


## Sets the alpha of the token's meshes (1.0 opaque, TokenToon.HIDDEN_ALPHA for the GM's view of a
## hidden token).
func set_mesh_alpha(alpha: float) -> void:
	if rigid_body:
		_set_mesh_transparency(rigid_body, alpha)


func _set_mesh_transparency(node: Node, alpha: float) -> void:
	# Recursively find all MeshInstance3D nodes and set their transparency
	for child in node.get_children():
		# An avatar figure's ShaderMaterial has no alpha to set: it dithers instead
		# (AvatarKit.set_hidden_fade, through its view).
		if child is AvatarTokenView:
			(child as AvatarTokenView).set_hidden(alpha < 1.0)
			continue
		if child.name == &"Mpfb2View" and child.has_method(&"set_hidden"):
			child.call(&"set_hidden", alpha < 1.0)
			continue
		if child is MeshInstance3D:
			var mesh_instance := child as MeshInstance3D
			# A painted pack mesh (TokenToon) fades through its blend variant and a `fade`
			# uniform; its other surfaces (not paintable) go through the loop below.
			TokenToon.set_fade(mesh_instance, alpha)
			# Modify transparency on each surface material
			for i in range(mesh_instance.get_surface_override_material_count()):
				var mat = mesh_instance.get_surface_override_material(i)
				if mat == null and mesh_instance.mesh:
					# Get the mesh's material and create an override
					mat = mesh_instance.mesh.surface_get_material(i)
					if mat:
						mat = mat.duplicate()
						mesh_instance.set_surface_override_material(i, mat)
				if mat is StandardMaterial3D:
					var std_mat := mat as StandardMaterial3D
					std_mat.transparency = (
						BaseMaterial3D.TRANSPARENCY_ALPHA
						if alpha < 1.0
						else BaseMaterial3D.TRANSPARENCY_DISABLED
					)
					std_mat.albedo_color.a = alpha
		# Recurse into children
		_set_mesh_transparency(child, alpha)


# Getters for component access
func get_controller_component() -> Node:
	return _token_controller


func get_dragging_object() -> DraggableToken:
	return _dragging_object


func get_rigid_body() -> RigidBody3D:
	return rigid_body


func get_selection_glow() -> SelectionGlowRenderer:
	return _selection_glow


## Sets this token's resting flying/elevation altitude (meters above terrain) and refreshes its
## persistent altitude stem + height badge.
func set_elevation(elevation_m: float) -> void:
	if _dragging_object:
		_dragging_object.set_resting_elevation(elevation_m)


## Current resting altitude above terrain in meters (0.0 when grounded).
func get_resting_altitude() -> float:
	return _dragging_object.get_resting_altitude() if _dragging_object else 0.0


## Enable or disable token interaction (dragging, rotating, scaling).
## In networked games, tokens always remain hoverable (input_ray_pickable stays true)
## so players can right-click for the context menu (e.g., to request control).
## Dragging is gated separately via DraggableToken.dragging_allowed.
func set_interactive(enabled: bool) -> void:
	_is_interactive = enabled
	# Gate drag initiation separately from hover detection
	if _dragging_object:
		_dragging_object.dragging_allowed = enabled and _drag_locked_by == 0

	if rigid_body:
		var hidden_locally := (
			_fow_hidden
			or _cutaway_hidden
			or (not is_visible_to_players and not NetworkManager.has_gm_access())
		)
		if hidden_locally:
			rigid_body.input_ray_pickable = false
		elif NetworkManager.is_networked() and not NetworkManager.is_gm():
			# Players always need hover for context menu access (request control, view info)
			rigid_body.input_ray_pickable = true
		else:
			rigid_body.input_ray_pickable = enabled


## Called when another peer acquires the drag lock on this token.
## Disables dragging for everyone except the lock holder.
func set_drag_lock(locker_peer_id: int) -> void:
	_drag_locked_by = locker_peer_id
	if not _dragging_object:
		return
	var my_peer := NetPeers.local_id(multiplayer, 1)
	if locker_peer_id != my_peer:
		_dragging_object.dragging_allowed = false


## Called when the drag lock on this token is released.
## Restores dragging_allowed to the permission-based state.
func clear_drag_lock() -> void:
	_drag_locked_by = 0
	if _dragging_object:
		_dragging_object.dragging_allowed = _is_interactive


## The scale this token is meant to have. While the pop-in spawn tween is
## running rigid_body.scale is transient (it starts near zero), so state
## snapshots taken mid-tween must report the tween's target instead.
func get_logical_scale() -> Vector3:
	if _pop_in_held or (_spawn_tween and _spawn_tween.is_valid() and _spawn_tween.is_running()):
		return _spawn_target_scale
	return rigid_body.scale if rigid_body else scale


## Keeps the token at near-zero scale until play_spawn_animation() runs, so a batch built behind a
## loading sheet can be popped in later, on a beat, once the table is on screen. The scale it will
## grow to is the current one (get_logical_scale reports it meanwhile).
func hold_for_pop_in() -> void:
	if not rigid_body or _pop_in_held:
		return
	_spawn_target_scale = rigid_body.scale
	rigid_body.scale = Vector3(0.01, 0.01, 0.01)
	_pop_in_held = true


## Play a bouncy pop-in spawn animation.
## delay: seconds to wait before starting (use for staggered batch spawns).
func play_spawn_animation(delay: float = 0.0) -> void:
	if not rigid_body:
		return

	# Remember the intended scale and start at near-zero (a held token already did both)
	if not _pop_in_held:
		_spawn_target_scale = rigid_body.scale
		rigid_body.scale = Vector3(0.01, 0.01, 0.01)
	_pop_in_held = false

	if _spawn_tween and _spawn_tween.is_valid():
		_spawn_tween.kill()

	_spawn_tween = create_tween()
	if delay > 0.0:
		_spawn_tween.tween_interval(delay)
	(
		_spawn_tween
		. tween_property(rigid_body, "scale", _spawn_target_scale, SPAWN_ANIM_DURATION)
		. set_trans(Tween.TRANS_BACK)
		. set_ease(Tween.EASE_OUT)
	)


## Play a shrink-out removal animation, then leave the board and be freed (_finish_removal).
func play_removal_animation() -> void:
	if not rigid_body:
		queue_free()
		return

	# Disable input so the token can't be interacted with during removal
	rigid_body.input_ray_pickable = false

	if _removal_tween and _removal_tween.is_valid():
		_removal_tween.kill()

	_removal_tween = create_tween()
	(
		_removal_tween
		. tween_property(rigid_body, "scale", Vector3(0.01, 0.01, 0.01), REMOVAL_ANIM_DURATION)
		. set_trans(Tween.TRANS_BACK)
		. set_ease(Tween.EASE_IN)
	)
	_removal_tween.tween_callback(_finish_removal)


## The removal tween's end: the token leaves the board at once (hidden, out of the token group,
## no processing) and is freed by the shared spawn queue, so removals that end together (a
## group deleted, a level's tokens going) are freed over frames instead of in one: freeing 500
## pack tokens in one frame took about 100 ms.
func _finish_removal() -> void:
	visible = false
	process_mode = Node.PROCESS_MODE_DISABLED
	remove_from_group(GROUP_NAME)
	TokenSpawnQueue.shared().enqueue(Callable(self, &"free"))


## Asynchronously load a model and upgrade this placeholder token.
## Called when the token enters the tree (for local uncached models) or when
## a downloaded asset becomes available (for remote assets).
## GLB parsing runs entirely on a background thread via GlbUtils, so the
## main thread is never blocked during the load.
func _async_upgrade_placeholder(model_path: String) -> void:
	# Load the model asynchronously (runs on background thread, no main-thread hitch)
	var model = await AssetManager.get_model_instance_from_path(model_path, false)
	if not model:
		push_error("BoardToken: Failed to load model for placeholder upgrade: " + model_path)
		return

	# Validate we're still valid (token might have been freed during async load)
	if not is_instance_valid(self) or not is_inside_tree():
		model.queue_free()
		return

	# Yield one more frame so the model caching / duplicate that just finished
	# doesn't share a frame with the model swap + first-render shader compilation
	await get_tree().process_frame

	# Re-validate after yield (token might have been freed)
	if not is_instance_valid(self) or not is_inside_tree():
		model.queue_free()
		return

	# Perform the fast synchronous swap now that the model is loaded/cached
	BoardTokenFactory.apply_model_upgrade(self, model)
