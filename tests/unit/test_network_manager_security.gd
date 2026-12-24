extends GutTest

## Regression tests for NetworkManager trust-boundary and rate-limiting fixes.
##
## NetworkManager is a live autoload (not a doubled instance -- GUT's stub()/double()
## only works on instances you construct yourself, see test_asset_manager_needs_download.gd
## for the established precedent on this constraint), so these tests drive it directly
## and restore its state in after_each(). is_host()-gated code paths are exercised by
## setting _connection_state directly rather than through a real Steam/multiplayer
## connection -- is_host() is a pure state-enum check (see NetworkManager.is_host()),
## not dependent on an actual peer. The client transform RPC and its rate limit live on
## the GameSync child (NetworkGameSync), reached as NetworkManager.game_sync.


func after_each() -> void:
	NetworkManager._connection_state = NetworkManager.ConnectionState.OFFLINE
	NetworkManager._players.clear()
	NetworkManager._current_level_dict.clear()
	NetworkManager.game_sync.reset()


## Patch the late-joiner snapshot with a visual-settings broadcast, the way
## NetworkGameSync.broadcast_visual_settings() does.
func _patch_snapshot(net_settings: Dictionary) -> void:
	NetworkManager.update_level_snapshot(
		func(level_dict: Dictionary) -> Dictionary:
			return LevelVisualState.patch_level_dict(level_dict, net_settings)
	)


## Player info as a same-version client sends it; the host rejects info without a
## matching version and protocol before any other check runs (see VersionGate).
func _info(fields: Dictionary) -> Dictionary:
	var info := fields.duplicate()
	info[VersionGate.PLAYER_INFO_KEY] = UpdateVersion.get_current()
	info[VersionGate.PLAYER_INFO_PROTOCOL_KEY] = VersionGate.PROTOCOL
	return info


func test_client_supplied_role_is_ignored_when_hosting() -> void:
	NetworkManager._connection_state = NetworkManager.ConnectionState.HOSTING
	# Simulate a malicious/buggy client claiming GM in its player-info payload.
	NetworkManager._rpc_send_player_info(
		_info({"name": "Evil", "role": NetworkManager.PlayerRole.GM})
	)
	var stored: Dictionary = NetworkManager._players.values()[0]
	assert_eq(
		stored.get("role"),
		NetworkManager.PlayerRole.PLAYER,
		"Client-asserted role must never be trusted -- only the host assigns GM"
	)


func test_client_supplied_name_is_still_accepted_when_hosting() -> void:
	NetworkManager._connection_state = NetworkManager.ConnectionState.HOSTING
	NetworkManager._rpc_send_player_info(
		_info({"name": "Legit Name", "role": NetworkManager.PlayerRole.GM})
	)
	var stored: Dictionary = NetworkManager._players.values()[0]
	assert_eq(stored.get("name"), "Legit Name", "Display name is legitimately client-controlled")


func test_player_info_always_has_a_role_key() -> void:
	NetworkManager._connection_state = NetworkManager.ConnectionState.HOSTING
	# A payload with no role field at all (or a garbage one) must still resolve to a
	# real role, never store whatever the client happened to send (or omit).
	NetworkManager._rpc_send_player_info(_info({"name": "NoRoleField"}))
	var stored: Dictionary = NetworkManager._players.values()[0]
	assert_has(stored, "role", "Stored player info must always include a resolved role key")
	assert_eq(stored.get("role"), NetworkManager.PlayerRole.PLAYER, "Default role must be PLAYER")


func test_player_info_from_a_different_version_is_rejected_when_hosting() -> void:
	NetworkManager._connection_state = NetworkManager.ConnectionState.HOSTING
	watch_signals(NetworkManager)
	NetworkManager._rpc_send_player_info(
		{"name": "Stale", VersionGate.PLAYER_INFO_KEY: UpdateVersion.get_current() + "-other"}
	)
	assert_true(NetworkManager._players.is_empty(), "A mismatched client must never be admitted")
	assert_signal_not_emitted(NetworkManager, "player_joined")
	assert_engine_error(1, "the host logs one warning per rejected peer")


func test_player_info_without_a_version_is_rejected_when_hosting() -> void:
	# A client from before the version gate sends only name and role.
	NetworkManager._connection_state = NetworkManager.ConnectionState.HOSTING
	NetworkManager._rpc_send_player_info({"name": "Old", "role": NetworkManager.PlayerRole.PLAYER})
	assert_true(NetworkManager._players.is_empty(), "A client reporting no version is rejected")
	assert_engine_error(1, "the host logs one warning per rejected peer")


func test_player_info_from_another_protocol_is_rejected_when_hosting() -> void:
	# A dev build of the same version with another wire format.
	NetworkManager._connection_state = NetworkManager.ConnectionState.HOSTING
	var info := _info({"name": "Other build"})
	info[VersionGate.PLAYER_INFO_PROTOCOL_KEY] = VersionGate.PROTOCOL + 1
	NetworkManager._rpc_send_player_info(info)
	assert_true(NetworkManager._players.is_empty(), "A client on another protocol is rejected")
	assert_engine_error(1, "the host logs one warning per rejected peer")


func test_local_player_info_reports_the_game_version() -> void:
	assert_eq(
		NetworkManager._local_player_info.get(VersionGate.PLAYER_INFO_KEY),
		UpdateVersion.get_current(),
		"Clients must send their version so the host can enforce the same-version rule"
	)
	assert_eq(
		NetworkManager._local_player_info.get(VersionGate.PLAYER_INFO_PROTOCOL_KEY),
		VersionGate.PROTOCOL,
		"and their network protocol"
	)


## NOTE: emit_count is wrapped in an Array, not a plain int -- GDScript lambdas capture
## local variables by value, so a lambda mutating a captured `int` directly would silently
## mutate its own copy. Arrays/Dictionaries are reference types, so `counts[0] += 1` inside
## the lambda is visible to the test function afterward.
func test_rate_limit_drops_rapid_repeat_transform_updates() -> void:
	NetworkManager._connection_state = NetworkManager.ConnectionState.HOSTING
	var game_sync := NetworkManager.game_sync as NetworkGameSync
	var counts := [0]
	var counter := func(_sender_id, _network_id, _pos, _rot, _scl): counts[0] += 1
	game_sync.client_token_transform_received.connect(counter)

	game_sync._rpc_client_token_transform("rate_test_token", [1, 0, 0], [0, 0, 0], [1, 1, 1])
	game_sync._rpc_client_token_transform("rate_test_token", [2, 0, 0], [0, 0, 0], [1, 1, 1])

	game_sync.client_token_transform_received.disconnect(counter)
	assert_eq(
		counts[0],
		1,
		"Second update within CLIENT_TRANSFORM_RATE_LIMIT must be dropped, not relayed"
	)


func test_rate_limit_allows_update_after_interval_elapses() -> void:
	NetworkManager._connection_state = NetworkManager.ConnectionState.HOSTING
	var game_sync := NetworkManager.game_sync as NetworkGameSync
	var counts := [0]
	var counter := func(_sender_id, _network_id, _pos, _rot, _scl): counts[0] += 1
	game_sync.client_token_transform_received.connect(counter)

	game_sync._rpc_client_token_transform("rate_test_token_2", [1, 0, 0], [0, 0, 0], [1, 1, 1])
	# Simulate time passing past CLIENT_TRANSFORM_RATE_LIMIT by directly backdating the
	# throttle entry, rather than an actual sleep (keeps the test fast and deterministic).
	game_sync._client_transform_throttle["rate_test_token_2"] = 0.0
	game_sync._rpc_client_token_transform("rate_test_token_2", [2, 0, 0], [0, 0, 0], [1, 1, 1])

	game_sync.client_token_transform_received.disconnect(counter)
	assert_eq(counts[0], 2, "Update after the rate-limit interval elapses must be relayed")


func test_rate_limit_tracks_tokens_independently() -> void:
	NetworkManager._connection_state = NetworkManager.ConnectionState.HOSTING
	var game_sync := NetworkManager.game_sync as NetworkGameSync
	var counts := [0]
	var counter := func(_sender_id, _network_id, _pos, _rot, _scl): counts[0] += 1
	game_sync.client_token_transform_received.connect(counter)

	game_sync._rpc_client_token_transform("token_a", [1, 0, 0], [0, 0, 0], [1, 1, 1])
	game_sync._rpc_client_token_transform("token_b", [1, 0, 0], [0, 0, 0], [1, 1, 1])

	game_sync.client_token_transform_received.disconnect(counter)
	assert_eq(counts[0], 2, "Rate limit must be per-token, not global")


func test_transform_rpc_is_ignored_when_not_hosting() -> void:
	NetworkManager._connection_state = NetworkManager.ConnectionState.OFFLINE
	var game_sync := NetworkManager.game_sync as NetworkGameSync
	var counts := [0]
	var counter := func(_sender_id, _network_id, _pos, _rot, _scl): counts[0] += 1
	game_sync.client_token_transform_received.connect(counter)

	game_sync._rpc_client_token_transform("token_c", [1, 0, 0], [0, 0, 0], [1, 1, 1])

	game_sync.client_token_transform_received.disconnect(counter)
	assert_eq(counts[0], 0, "Only the host should ever process a client transform RPC")


func test_late_joiner_snapshot_reflects_live_visual_settings_edit() -> void:
	NetworkManager._connection_state = NetworkManager.ConnectionState.HOSTING
	NetworkManager._current_level_dict = {
		"level_folder": "sectest_level", "light_intensity_scale": 1.0, "environment_preset": ""
	}

	_patch_snapshot({"light_intensity_scale": 0.4, "environment_preset": "night"})

	assert_eq(
		NetworkManager._current_level_dict["environment_preset"],
		"night",
		"A live visual-settings edit must update the snapshot late joiners receive"
	)


func test_patch_current_level_dict_is_noop_with_no_active_level() -> void:
	NetworkManager._current_level_dict.clear()
	_patch_snapshot({"environment_preset": "night"})
	assert_true(
		NetworkManager._current_level_dict.is_empty(),
		"Patching with no active level must not fabricate a level snapshot"
	)


func test_get_current_level_folder_reflects_active_level() -> void:
	NetworkManager._current_level_dict = {"level_folder": "sectest_dungeon"}
	assert_eq(NetworkManager.get_current_level_folder(), "sectest_dungeon")


func test_get_current_level_folder_empty_when_no_level_active() -> void:
	NetworkManager._current_level_dict.clear()
	assert_eq(NetworkManager.get_current_level_folder(), "")
