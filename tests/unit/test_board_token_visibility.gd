extends GutTest

## Tests for BoardToken visibility toggling. The hide path clears
## rigid_body.input_ray_pickable for players; the show path must restore it, otherwise a
## re-shown token can no longer be hovered or right-clicked until something else calls
## set_interactive().


func _make_token() -> BoardToken:
	var token := BoardToken.new()
	token._factory_created = true
	var body := RigidBody3D.new()
	token.add_child(body)
	token.rigid_body = body
	add_child_autofree(token)
	return token


func test_showing_a_token_restores_pickability_for_an_interactive_token() -> void:
	var token := _make_token()
	token.set_interactive(true)
	assert_true(token.rigid_body.input_ray_pickable, "Setup: interactive token is pickable")

	# Simulate the player-side hide branch, which clears pickability directly.
	token.is_visible_to_players = false
	token.rigid_body.visible = false
	token.rigid_body.input_ray_pickable = false

	token.set_visible_to_players(true)

	assert_true(token.rigid_body.visible)
	assert_true(
		token.rigid_body.input_ray_pickable, "Show must restore pickability for interactive tokens"
	)


## A client (a player in a session, no GM access) that receives the GM's hide (TokenState.apply
## calls set_visible_to_players) draws neither the figure nor its pin: the board hides it, as the
## plates do (2026-11-02 verdict: a pin is never a way to learn where a hidden token stands).
func test_a_client_board_hides_a_token_the_gm_hid_and_its_pin() -> void:
	var token := _make_token()
	var was: NetworkManager.ConnectionState = NetworkManager._connection_state
	NetworkManager._connection_state = NetworkManager.ConnectionState.JOINED
	var gm_access := NetworkManager.has_gm_access()
	token.set_visible_to_players(false)
	var body_shown := token.rigid_body.visible
	var pickable := token.rigid_body.input_ray_pickable
	NetworkManager._connection_state = was
	assert_false(gm_access, "Setup: a joined player has no GM access")
	assert_false(body_shown, "the client's board does not draw the hidden figure")
	assert_false(pickable, "nor can it be hovered")
	assert_eq(TokenMarkers.pin_alpha(1.0, false, body_shown, gm_access), 0.0, "and it has no pin")
	# The GM (or solo) keeps it, dithered.
	token.set_visible_to_players(false)
	assert_true(token.rigid_body.visible, "the GM's board still draws it")


func test_showing_a_token_keeps_non_interactive_tokens_unpickable_offline() -> void:
	var token := _make_token()
	token.set_interactive(false)

	token.is_visible_to_players = false
	token.rigid_body.input_ray_pickable = false

	token.set_visible_to_players(true)

	assert_false(
		token.rigid_body.input_ray_pickable,
		"Offline, a non-interactive token stays unpickable after show (matches set_interactive)"
	)
