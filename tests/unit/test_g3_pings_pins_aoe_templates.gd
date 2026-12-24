extends GutTest

## Comprehensive G3 unit tests:
##   1. Exact 3D containment math for CONE, CUBE/BOX, width-carrying LINE/RAY, SPHERE, CYLINDER
##   2. VolumeOverlay 3D geometry for all 5 AoE shapes
##   3. Persistent / Pinned Spell Zones (<= 32 cap, survive closing Measure, remove/clear)
##   4. One-click GM Batch Damage / Heal (with Half-on-Save) + FoW & GM-hidden token protection
##   5. Networked Live (~12 Hz) & Pinned AoE sync, late_joiner_connected & hostile payload rejection
##   6. Shared Networked Pings (rate limit, bounds clamp, GM beacon, anti-spoof, hostile payloads)
##   7. Map Annotations & Numbered Room/Trap Pins (<= 128 cap, persistence, gm_only stripping)
##   8. UI cards width (<= 480 px), card exclusivity, and clean teardown (0 orphans)

const PLAY_SCENE := preload("res://scenes/states/playing/gameplay_menu.tscn")
const NETWORK_MANAGER_SCRIPT := preload("res://autoloads/network_manager.gd")

var _saved_connection_state: NetworkManager.ConnectionState = NetworkManager.ConnectionState.OFFLINE
var _saved_role: NetworkManager.PlayerRole = NetworkManager.PlayerRole.PLAYER
var _saved_name: String = "Player"


func before_each() -> void:
	_saved_connection_state = NetworkManager._connection_state
	_saved_role = NetworkManager.get_local_role()
	_saved_name = NetworkManager.get_player_name()


func after_each() -> void:
	NetworkManager._connection_state = _saved_connection_state
	NetworkManager.set_player_role(_saved_role)
	NetworkManager.set_player_name(_saved_name)
	(NetworkManager.get("_players") as Dictionary).clear()
	GameState.clear_all_tokens()


func _make_board_token(
	token_name: String, net_id: String, pos: Vector3, max_hp: int = 40, vis_to_players: bool = true
) -> BoardToken:
	var token := BoardToken.new()
	token._factory_created = true
	token.token_name = token_name
	token.network_id = net_id
	token.max_health = max_hp
	token.current_health = max_hp
	token.is_alive = true
	token.is_visible_to_players = vis_to_players
	var body := RigidBody3D.new()
	body.name = "RigidBody3D"
	token.add_child(body)
	token.rigid_body = body
	add_child_autofree(token)
	body.global_position = pos
	if GameState.has_authority():
		GameState.register_token_from_board_token(token)
	else:
		GameState.set_token_state(net_id, TokenState.from_board_token(token))
	return token


func _make_hostile_packet(kind: int, payload: Dictionary) -> PackedByteArray:
	var raw := var_to_bytes(payload)
	var out := PackedByteArray()
	out.resize(TacticalSyncCodec.HEADER_BYTES)
	out.encode_u8(0, TacticalSyncCodec.FORMAT)
	out.encode_u8(1, kind)
	out.encode_u32(2, raw.size())
	out.append_array(raw.compress(TacticalSyncCodec.COMPRESSION))
	return out


func _hostile_aoe_live(spec_overrides: Dictionary) -> PackedByteArray:
	var s := {
		"shape": 0,
		"origin": [0.0, 0.0, 0.0],
		"radius": 5.0,
		"yaw": 0.0,
		"angle_deg": 53.13,
		"width": 1.5,
		"height": 3.0,
		"anchored_edge": true,
	}
	s.merge(spec_overrides, true)
	return _make_hostile_packet(
		TacticalSyncCodec.AoeKind.LIVE, {"peer": 2, "name": "X", "active": true, "spec": s}
	)


func _hostile_pin_upsert(pin_overrides: Dictionary) -> PackedByteArray:
	var p := {
		"id": "p1",
		"pos": [0.0, 0.0, 0.0],
		"title": "A",
		"body": "",
		"category": "room",
		"number": 0,
		"gm_only": false,
		"author_peer": 1,
		"author_name": "X",
	}
	p.merge(pin_overrides, true)
	return _make_hostile_packet(TacticalSyncCodec.MapPinKind.UPSERT, {"pin": p})


# =============================================================================
# 1. EXACT 3D CONTAINMENT MATH (SPHERE, CYLINDER, CONE, CUBE, RAY)
# =============================================================================


func test_aoe_3d_containment_sphere_and_cylinder() -> void:
	var sphere := AoeTemplate.make_spec(AoeTemplate.Shape.SPHERE, Vector3(2.0, 1.0, -3.0), 5.0)
	assert_true(AoeTemplate.contains_point(sphere, Vector3(2.0, 1.0, -3.0)), "sphere center")
	assert_true(AoeTemplate.contains_point(sphere, Vector3(7.0, 1.0, -3.0)), "sphere XZ edge")
	assert_true(AoeTemplate.contains_point(sphere, Vector3(2.0, 6.0, -3.0)), "sphere top edge")
	assert_false(AoeTemplate.contains_point(sphere, Vector3(7.2, 1.0, -3.0)), "sphere outside XZ")
	assert_false(AoeTemplate.contains_point(sphere, Vector3(2.0, 6.5, -3.0)), "sphere outside Y")

	var cyl := AoeTemplate.make_spec(
		AoeTemplate.Shape.CYLINDER, Vector3.ZERO, 4.0, 0.0, 53.13, 1.5, 10.0
	)
	assert_true(AoeTemplate.contains_point(cyl, Vector3(3.9, 0.0, 0.0)), "cylinder ground inside")
	assert_true(AoeTemplate.contains_point(cyl, Vector3(0.0, 9.5, 0.0)), "cylinder elevated inside")
	assert_false(AoeTemplate.contains_point(cyl, Vector3(4.2, 0.0, 0.0)), "cylinder outside XZ")
	assert_false(AoeTemplate.contains_point(cyl, Vector3(0.0, 10.5, 0.0)), "cylinder above top")


func test_aoe_3d_containment_cone_5e_and_configurable_angle() -> void:
	# 53.13 deg D&D 5e cone along +X of length 10 m:
	# at x=10, half-width = 10 * tan(26.565 deg) ~= 5.0 m.
	var cone_x := AoeTemplate.make_spec(
		AoeTemplate.Shape.CONE, Vector3.ZERO, 10.0, 0.0, AoeTemplate.DEFAULT_CONE_ANGLE_DEG
	)
	assert_true(AoeTemplate.contains_point(cone_x, Vector3.ZERO), "cone apex included")
	assert_true(AoeTemplate.contains_point(cone_x, Vector3(10.0, 0.0, 4.9)), "cone far edge inside")
	assert_true(AoeTemplate.contains_point(cone_x, Vector3(6.0, 0.0, -2.9)), "cone mid-left inside")
	assert_true(
		AoeTemplate.contains_point(cone_x, Vector3(8.0, 3.5, 0.0)), "cone 3D elevation inside"
	)
	assert_false(
		AoeTemplate.contains_point(cone_x, Vector3(10.0, 0.0, 5.2)), "cone lateral outside"
	)
	assert_false(AoeTemplate.contains_point(cone_x, Vector3(-0.5, 0.0, 0.0)), "behind cone apex")
	assert_false(AoeTemplate.contains_point(cone_x, Vector3(10.3, 0.0, 0.0)), "past cone length")
	assert_false(AoeTemplate.contains_point(cone_x, Vector3(4.0, 3.0, 0.0)), "flying above 3D cone")

	# Configurable 90 deg cone along +Z (yaw = PI/2): at z=10, half-width = 10 * tan(45 deg) = 10.0 m.
	var wide_cone := AoeTemplate.make_spec(
		AoeTemplate.Shape.CONE, Vector3.ZERO, 10.0, PI * 0.5, 90.0
	)
	assert_true(AoeTemplate.contains_point(wide_cone, Vector3(9.5, 0.0, 10.0)), "90 deg cone wider")
	assert_false(AoeTemplate.contains_point(wide_cone, Vector3(10.5, 0.0, 10.0)), "90 deg outside")


func test_aoe_3d_containment_cube_edge_and_center_anchored() -> void:
	# Edge-anchored 6 m cube along +X: x in [0, 6], z in [-3, 3], y in [0, 6].
	var edge_cube := AoeTemplate.make_spec(
		AoeTemplate.Shape.CUBE, Vector3.ZERO, 6.0, 0.0, 53.13, 1.5, -1.0, true
	)
	assert_true(AoeTemplate.contains_point(edge_cube, Vector3(0.0, 0.0, 0.0)), "cube edge origin")
	assert_true(
		AoeTemplate.contains_point(edge_cube, Vector3(5.9, 5.9, 2.9)), "cube far upper corner"
	)
	assert_false(AoeTemplate.contains_point(edge_cube, Vector3(-0.2, 0.0, 0.0)), "behind edge cube")
	assert_false(AoeTemplate.contains_point(edge_cube, Vector3(6.2, 0.0, 0.0)), "past edge cube")
	assert_false(
		AoeTemplate.contains_point(edge_cube, Vector3(3.0, 0.0, 3.2)), "lateral outside cube"
	)
	assert_false(AoeTemplate.contains_point(edge_cube, Vector3(3.0, 6.2, 0.0)), "above cube roof")

	# Center-anchored 6 m cube rotated 45 deg: x/z along local axes in [-3, 3].
	var center_cube := AoeTemplate.make_spec(
		AoeTemplate.Shape.CUBE, Vector3.ZERO, 6.0, PI * 0.25, 53.13, 1.5, -1.0, false
	)
	assert_true(
		AoeTemplate.contains_point(center_cube, Vector3(-2.0, 1.0, -2.0)), "center cube back"
	)
	assert_true(
		AoeTemplate.contains_point(center_cube, Vector3(2.0, 5.5, 2.0)), "center cube front"
	)
	assert_false(AoeTemplate.contains_point(center_cube, Vector3(4.5, 0.0, 0.0)), "rotated outside")


func test_aoe_3d_containment_width_carrying_ray() -> void:
	# 20 m x 3 m ray aimed along +Z (yaw = PI/2), height 3 m.
	var ray := AoeTemplate.make_spec(
		AoeTemplate.Shape.RAY, Vector3(1.0, 0.0, 2.0), 20.0, PI * 0.5, 53.13, 3.0, 3.0
	)
	assert_true(AoeTemplate.contains_point(ray, Vector3(1.0, 0.0, 2.0)), "ray start")
	assert_true(
		AoeTemplate.contains_point(ray, Vector3(2.4, 1.5, 18.0)), "ray inside width & height"
	)
	assert_true(AoeTemplate.contains_point(ray, Vector3(-0.4, 2.9, 22.0)), "ray far left top edge")
	assert_false(
		AoeTemplate.contains_point(ray, Vector3(2.7, 0.0, 10.0)), "ray outside lateral width"
	)
	assert_false(AoeTemplate.contains_point(ray, Vector3(1.0, 0.0, 1.8)), "behind ray origin")
	assert_false(AoeTemplate.contains_point(ray, Vector3(1.0, 0.0, 22.2)), "past ray end")
	assert_false(AoeTemplate.contains_point(ray, Vector3(1.0, 3.3, 10.0)), "above ray height")


# =============================================================================
# 2. VOLUME OVERLAY 3D GEOMETRY FOR CONE, CUBE, RAY
# =============================================================================


func test_volume_overlay_builds_geometry_for_cone_cube_and_ray() -> void:
	assert_eq(VolumeOverlay.Shape.CONE, 2)
	assert_eq(VolumeOverlay.Shape.CUBE, 3)
	assert_eq(VolumeOverlay.Shape.RAY, 4)

	var overlay := VolumeOverlay.new()
	add_child_autofree(overlay)
	overlay.setup(null, null, null)

	var cone_spec := AoeTemplate.make_spec(AoeTemplate.Shape.CONE, Vector3(1.0, 0.0, 2.0), 9.0, 0.3)
	overlay.show_spec(cone_spec, "30 ft cone", false, ThemeColors.EMBER)
	assert_gt(overlay._wire_mesh.get_surface_count(), 0, "cone wireframe built")
	assert_gt(overlay._cone_mesh.get_surface_count(), 0, "cone fill mesh built")

	var cube_spec := AoeTemplate.make_spec(
		AoeTemplate.Shape.CUBE, Vector3(2.0, 0.0, 0.0), 6.0, 0.0, 53.13, 1.5, -1.0, true
	)
	overlay.show_spec(cube_spec, "20 ft cube", false, ThemeColors.LAKE_LIGHT)
	assert_almost_eq(overlay._fill_instance.position.x, 5.0, 0.001, "edge cube centers at +L/2")
	assert_almost_eq(overlay._fill_instance.position.y, 3.0, 0.001, "cube sits on floor")

	var ray_spec := AoeTemplate.make_spec(
		AoeTemplate.Shape.RAY, Vector3.ZERO, 12.0, 0.0, 53.13, 1.524, 3.0
	)
	overlay.show_spec(ray_spec, "40 ft ray", false, ThemeColors.MINT)
	assert_almost_eq(overlay._fill_instance.position.x, 6.0, 0.001, "ray centers at +L/2")
	assert_almost_eq(overlay._box_mesh.size.x, 1.524, 0.001, "ray fill carries exact beam width")

	overlay.clear()
	assert_false(overlay.is_processing(), "cleared VolumeOverlay stops processing")


# =============================================================================
# 3. PERSISTENT / PINNED SPELL ZONES & <= 32 CAP
# =============================================================================


func test_pinned_spell_zones_survive_deactivate_and_enforce_32_cap() -> void:
	var tool := MeasureTool.new()
	add_child_autofree(tool)

	var spec := AoeTemplate.make_spec(AoeTemplate.Shape.SPHERE, Vector3(3.0, 0.0, 4.0), 4.5)
	tool.activate()
	var z1 := tool.pin_zone(spec, "Spirit Guardians", "mint", false)
	assert_false(z1.is_empty(), "pinned zone created")
	assert_eq(String(z1["label"]), "Spirit Guardians")
	assert_eq(String(z1["tint"]), "mint")

	# Closing Measure must NEVER wipe pinned spell zones!
	tool.deactivate()
	assert_false(tool.is_active(), "measure tool deactivated")
	assert_eq(tool.pinned_zone_count(), 1, "pinned zone survives closing Measure")

	# Fill up to exact cap (32) and verify 33rd is refused cleanly.
	for i in range(1, AoeTemplate.MAX_PINNED_ZONES):
		var z := tool.pin_zone(spec, "Zone %d" % i, "gold", false)
		assert_false(z.is_empty(), "zone %d within cap" % i)
	assert_eq(tool.pinned_zone_count(), AoeTemplate.MAX_PINNED_ZONES, "reaches cap of 32")

	var overflow := tool.pin_zone(spec, "Zone 33", "crimson", false)
	assert_true(overflow.is_empty(), "33rd pinned zone rejected")
	assert_eq(tool.pinned_zone_count(), AoeTemplate.MAX_PINNED_ZONES, "cap stays strictly 32")

	assert_true(tool.remove_pinned_zone(String(z1["id"]), false), "removes individual zone")
	assert_eq(tool.pinned_zone_count(), AoeTemplate.MAX_PINNED_ZONES - 1)

	tool.clear_pinned_zones(false)
	assert_eq(tool.pinned_zone_count(), 0, "clear all empties pinned zones")


# =============================================================================
# 4. GM BATCH DAMAGE / HEAL & FOW / GM-HIDDEN TOKEN SECURITY
# =============================================================================


func test_gm_batch_damage_heal_half_on_save_and_fow_hidden_rules() -> void:
	NetworkManager._connection_state = NetworkManager.ConnectionState.OFFLINE
	NetworkManager.set_player_role(NetworkManager.PlayerRole.GM)

	var vc := VisibilityController.new()
	add_child_autofree(vc)
	vc.setup(null)

	var tool := MeasureTool.new()
	add_child_autofree(tool)
	tool.set_visibility_controller(vc)

	var vis_goblin := _make_board_token("Goblin A", "gob_a", Vector3(2.0, 0.0, 0.0), 40, true)
	var vis_orc := _make_board_token("Orc B", "orc_b", Vector3(3.0, 0.0, 1.0), 50, true)
	var gm_hidden := _make_board_token("Ambush Spy", "spy_c", Vector3(1.5, 0.0, 0.0), 30, false)
	var fow_hidden := _make_board_token("Shadow Lurker", "lurk_d", Vector3(2.5, 0.0, 0.0), 30, true)
	var outside := _make_board_token("Bystander", "by_e", Vector3(20.0, 0.0, 0.0), 40, true)
	fow_hidden.set_fow_visibility(false, false)

	var fireball := AoeTemplate.make_spec(AoeTemplate.Shape.SPHERE, Vector3(2.0, 0.0, 0.0), 6.0)

	# 1) Player perspective MUST NOT see FoW-hidden or GM-hidden tokens in AoE queries,
	#    and MUST be refused from invoking batch damage/heal.
	NetworkManager._connection_state = NetworkManager.ConnectionState.JOINED
	NetworkManager.set_player_role(NetworkManager.PlayerRole.PLAYER)
	var player_hits := tool.get_tokens_in_spec(fireball, true)
	assert_eq(player_hits.size(), 2, "Player only sees 2 visible enemies (never FoW/GM hidden)")
	assert_false(player_hits.has(gm_hidden), "Player cannot probe GM-hidden token")
	assert_false(player_hits.has(fow_hidden), "Player cannot probe FoW-hidden token")

	var refused := tool.apply_batch_health_delta(28, false, false, fireball, true)
	assert_eq(String(refused["refused"]), "gm_only", "Player refused batch damage")
	assert_eq(int(refused["applied"]), 0, "Zero tokens mutated by Player")
	assert_eq(vis_goblin.current_health, 40)

	# 2) GM Preview-as-Player also hides FoW/GM-hidden tokens in AoE target count.
	NetworkManager._connection_state = NetworkManager.ConnectionState.HOSTING
	NetworkManager.set_player_role(NetworkManager.PlayerRole.GM)
	vc.set_preview_as_player(true)
	assert_eq(tool.get_tokens_in_spec(fireball, true).size(), 2, "Preview-as-Player respects FoW")
	vc.set_preview_as_player(false)

	# 3) GM batch damage (full -28 HP, default excludes GM-hidden/FoW-hidden tokens).
	var dmg := tool.apply_batch_health_delta(28, false, false, fireball, false)
	assert_eq(int(dmg["applied"]), 2, "GM damages the 2 visible enemies in fireball")
	assert_eq(vis_goblin.current_health, 12, "Goblin A: 40 - 28 = 12")
	assert_eq(vis_orc.current_health, 22, "Orc B: 50 - 28 = 22")
	assert_eq(gm_hidden.current_health, 30, "GM-hidden staged spy untouched by default")
	assert_eq(fow_hidden.current_health, 30, "FoW-hidden token untouched by default")
	assert_eq(outside.current_health, 40, "Outside bystander untouched")
	assert_eq(
		GameState.get_token_state("gob_a").current_health, 12, "GameState synced for Goblin A"
	)

	# 4) GM Half-on-Save damage (27 -> floor(13.5) = 13 -> Goblin A drops to 0 and dies!).
	var half := tool.apply_batch_health_delta(27, false, true, fireball, false)
	assert_eq(int(half["effective_amount"]), 13, "Half-on-Save rounds down 27 -> 13")
	assert_eq(vis_goblin.current_health, 0, "Goblin A downed at 0 HP")
	assert_false(vis_goblin.is_alive, "Goblin A marked dead")
	assert_eq(vis_orc.current_health, 9, "Orc B: 22 - 13 = 9")

	# 5) GM batch heal (+12 HP revives Goblin A and heals Orc B).
	var healed := tool.apply_batch_health_delta(12, true, false, fireball, false)
	assert_eq(int(healed["applied"]), 2, "GM heals both tokens in area")
	assert_true(vis_goblin.is_alive, "Goblin A revived by batch heal")
	assert_eq(vis_goblin.current_health, 12, "Goblin A revived at 12 HP")
	assert_eq(vis_orc.current_health, 21, "Orc B healed 9 + 12 = 21 HP")

	# 6) Explicit GM include_hidden = true reaches GM-hidden tokens when requested.
	var dmg_hidden := tool.apply_batch_health_delta(5, false, false, fireball, true)
	assert_eq(int(dmg_hidden["applied"]), 4, "GM explicit include_hidden covers hidden tokens too")
	assert_eq(gm_hidden.current_health, 25)


# =============================================================================
# 5. NETWORKED AOE SYNC, LATE JOINER & HOSTILE PAYLOADS
# =============================================================================


func test_aoe_sync_codec_rejects_hostile_inputs_and_roundtrips_valid() -> void:
	# Valid live + snapshot round-trip.
	var spec := AoeTemplate.make_spec(
		AoeTemplate.Shape.CONE, Vector3(4.0, 0.5, -2.0), 9.0, 1.2, 60.0
	)
	var live_bytes := TacticalSyncCodec.encode_aoe_live(7, "Aria", true, spec)
	var live_dec := TacticalSyncCodec.decode_aoe(live_bytes)
	assert_eq(String(live_dec["problem"]), "", "valid live AoE decodes cleanly")
	assert_eq(int(live_dec["kind"]), TacticalSyncCodec.AoeKind.LIVE)
	assert_almost_eq(float((live_dec["data"]["spec"] as Dictionary)["angle_deg"]), 60.0, 0.001)

	var zone := {"id": "z_web", "label": "Web", "tint": "mint", "owner_peer": 1, "spec": spec}
	var snap_bytes := TacticalSyncCodec.encode_aoe_snapshot([zone])
	var snap_dec := TacticalSyncCodec.decode_aoe(snap_bytes)
	assert_eq(String(snap_dec["problem"]), "", "valid snapshot decodes cleanly")
	assert_eq((snap_dec["data"]["zones"] as Array).size(), 1)

	# Hostile payloads MUST be refused cleanly without crashing.
	var bad_packets: Array[PackedByteArray] = [
		PackedByteArray(),
		PackedByteArray([1, 1, 0]),
		_hostile_aoe_live({"shape": 99}),
		_hostile_aoe_live({"origin": [NAN, 0.0, 0.0]}),
		_hostile_aoe_live({"origin": [5000.0, 0.0, 0.0]}),
		_hostile_aoe_live({"radius": INF}),
		_make_hostile_packet(
			TacticalSyncCodec.AoeKind.LIVE, {"peer": 2, "name": "X", "active": "yes", "spec": {}}
		),
		_hostile_aoe_live({"origin": ["bad", 0.0, 0.0]}),
	]
	# Oversized snapshot (> 32 zones)
	var too_many: Array = []
	for i in 35:
		(
			too_many
			. append(
				{
					"id": "z_%d" % i,
					"label": "Z",
					"tint": "gold",
					"owner_peer": 1,
					"spec":
					{
						"shape": 0,
						"origin": [0.0, 0.0, 0.0],
						"radius": 3.0,
						"yaw": 0.0,
						"angle_deg": 53.13,
						"width": 1.5,
						"height": 3.0,
						"anchored_edge": true,
					},
				}
			)
		)
	bad_packets.append(
		_make_hostile_packet(TacticalSyncCodec.AoeKind.SNAPSHOT, {"zones": too_many})
	)

	for idx in bad_packets.size():
		var res := TacticalSyncCodec.decode_aoe(bad_packets[idx])
		assert_ne(String(res["problem"]), "", "hostile AoE packet %d rejected" % idx)


func test_aoe_host_client_relay_and_late_joiner_signal_lifecycle() -> void:
	NetworkManager._connection_state = NetworkManager.ConnectionState.HOSTING
	NetworkManager.set_player_role(NetworkManager.PlayerRole.GM)
	(NetworkManager.get("_players") as Dictionary)[7] = {
		"name": "Bram", "role": NetworkManager.PlayerRole.PLAYER
	}

	var tool := MeasureTool.new()
	add_child(tool)
	assert_true(tool.is_late_joiner_connected(), "MeasureTool connects to late_joiner_connected")

	# Client sends a live preview -> host overrides spoofed name with authoritative "Bram".
	var spec := AoeTemplate.make_spec(AoeTemplate.Shape.RAY, Vector3(1.0, 0.0, 1.0), 10.0, 0.0)
	var client_live := TacticalSyncCodec.encode_aoe_live(999, "SpoofedGM", true, spec)
	assert_true(
		tool.receive_client_sync_bytes(7, client_live), "host accepts valid client live AoE"
	)
	var live_map := tool.get_remote_live_previews()
	assert_true(live_map.has(7), "tracked under authoritative sender peer 7")
	assert_eq(String(live_map[7]["name"]), "Bram", "authoritative name enforced")

	# Client cannot clear all zones or remove GM-owned zone.
	var gm_zone := tool.pin_zone(spec, "GM Fog Cloud", "lake", false, "gm_z1", 1)
	assert_false(gm_zone.is_empty())
	assert_false(
		tool.receive_client_sync_bytes(7, TacticalSyncCodec.encode_aoe_pin_remove("gm_z1")),
		"client cannot remove GM zone"
	)
	assert_false(
		tool.receive_client_sync_bytes(7, TacticalSyncCodec.encode_aoe_pin_clear()),
		"client cannot clear all pinned zones"
	)
	assert_eq(tool.pinned_zone_count(), 1, "GM zone still intact")

	# Clean disconnect on _exit_tree.
	var zones_sync: AoeZonesSync = tool._zones_sync
	tool.free()
	assert_false(
		NetworkManager.late_joiner_connected.is_connected(
			Callable(zones_sync, &"_on_late_joiner_connected")
		),
		"MeasureTool disconnects late_joiner_connected on exit"
	)


# =============================================================================
# 6. SHARED NETWORKED PINGS (RATE LIMIT, BOUNDS, BEACON, ANTI-SPOOF, HOSTILE)
# =============================================================================


func test_ping_controller_rate_limit_bounds_clamp_and_anti_spoof() -> void:
	NetworkManager._connection_state = NetworkManager.ConnectionState.HOSTING
	NetworkManager.set_player_role(NetworkManager.PlayerRole.GM)
	(NetworkManager.get("_players") as Dictionary)[5] = {
		"name": "Kira", "role": NetworkManager.PlayerRole.PLAYER
	}

	var pings := PingController.new()
	add_child_autofree(pings)
	pings.set_map_bounds(Rect2(-20.0, -15.0, 40.0, 30.0))

	# Bounds clamping works cleanly.
	var clamped := pings.clamp_to_bounds(Vector3(100.0, 2.0, -90.0))
	assert_almost_eq(clamped.x, 20.0, 0.001, "X clamped to map max")
	assert_almost_eq(clamped.z, -15.0, 0.001, "Z clamped to map min")

	# Sliding-window rate limit: 3 pings allowed inside 3 s, 4th rejected, allowed after window.
	var forged := TacticalSyncCodec.encode_ping(Vector3(5.0, 0.0, 5.0), true, 1, "FakeGM", 0)
	assert_true(pings.receive_client_sync_bytes(5, forged, 10.0), "1st ping accepted")
	assert_false(pings.receive_client_sync_bytes(5, forged, 10.1), "too-fast ping (<0.25s) dropped")
	assert_true(pings.receive_client_sync_bytes(5, forged, 10.4), "2nd ping accepted")
	assert_true(pings.receive_client_sync_bytes(5, forged, 10.8), "3rd ping accepted")
	assert_false(pings.receive_client_sync_bytes(5, forged, 11.2), "4th ping in 3s window dropped")
	assert_true(
		pings.receive_client_sync_bytes(5, forged, 13.5), "ping accepted after window passes"
	)

	# Anti-spoof verification: non-GM client beacon forced false, name forced to "Kira".
	var active := pings.get_active_pings()
	assert_eq(active.size(), 4, "exactly 4 accepted pings active")
	assert_false(bool(active[0]["beacon"]), "non-GM client cannot forge GM Focus Beacon")
	assert_eq(String(active[0]["sender_name"]), "Kira", "host enforces authoritative sender name")
	assert_eq(int(active[0]["sender_peer"]), 5)

	# Aging past PING_DURATION_S (2.5 s) clears pings and stops _process() (0 idle CPU).
	pings._process(PingController.PING_DURATION_S + 0.1)
	assert_eq(pings.get_active_pings().size(), 0, "expired pings cleaned up")
	assert_false(pings.is_processing(), "PingController stops _process() when idle")

	# Hostile ping codec checks.
	var bad_pings: Array[PackedByteArray] = [
		PackedByteArray(),
		_make_hostile_packet(
			TacticalSyncCodec.PingKind.PULSE,
			{"pos": [NAN, 0.0, 0.0], "beacon": false, "peer": 1, "name": "A", "color": 0}
		),
		_make_hostile_packet(
			TacticalSyncCodec.PingKind.PULSE,
			{"pos": [5000.0, 0.0, 0.0], "beacon": false, "peer": 1, "name": "A", "color": 0}
		),
		_make_hostile_packet(
			TacticalSyncCodec.PingKind.PULSE,
			{"pos": [0.0, 0.0, 0.0], "beacon": "true", "peer": 1, "name": "A", "color": 0}
		),
		_make_hostile_packet(
			TacticalSyncCodec.PingKind.PULSE,
			{"pos": [0.0, 0.0, 0.0], "beacon": false, "peer": -1, "name": "A", "color": 0}
		),
		_make_hostile_packet(
			TacticalSyncCodec.PingKind.PULSE,
			{
				"pos": [0.0, 0.0, 0.0],
				"beacon": false,
				"peer": 1,
				"name": "A".repeat(100),
				"color": 0
			}
		),
	]
	for idx in bad_pings.size():
		var dec := TacticalSyncCodec.decode_ping(bad_pings[idx])
		assert_ne(String(dec["problem"]), "", "hostile ping packet %d rejected" % idx)


func test_ping_gesture_ignores_orbit_drag_and_triggers_only_on_short_click() -> void:
	var pings := PingController.new()
	add_child_autofree(pings)

	# Simulate Alt+Left press -> drag 40 px -> release: must NOT arm/fire a ping!
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.alt_pressed = true
	press.position = Vector2(200, 200)
	pings.observe_input(press, false, false, false)
	assert_true(pings._alt_armed, "Alt+LMB press arms short-click candidate")

	var drag := InputEventMouseMotion.new()
	drag.position = Vector2(240, 200)
	pings.observe_input(drag, false, false, false)
	assert_false(pings._alt_armed, "Dragging > 6 px disarms ping so Alt+Drag orbits uninterrupted")


# =============================================================================
# 7. MAP PINS (<= 128 CAP, STRICT GM_ONLY STRIPPING, PERSISTENCE, HOSTILE)
# =============================================================================


func test_map_pins_strict_gm_only_stripping_cap_and_level_persistence() -> void:
	NetworkManager._connection_state = NetworkManager.ConnectionState.HOSTING
	NetworkManager.set_player_role(NetworkManager.PlayerRole.GM)
	(NetworkManager.get("_players") as Dictionary)[9] = {
		"name": "Nora", "role": NetworkManager.PlayerRole.PLAYER
	}

	var ctrl := MapPinsController.new()
	add_child_autofree(ctrl)
	var level := LevelData.new()
	ctrl.on_map_loaded(level)

	var room_pin := ctrl.add_pin(
		Vector3(1.0, 0.0, 2.0), "Entry Hall", "Torches flicker.", "room", 1, false, false
	)
	var trap_pin := ctrl.add_pin(
		Vector3(4.0, 0.0, 3.0), "Poison Dart Trap", "DC 15 Dex save", "trap", 2, true, false
	)
	var secret_pin := ctrl.add_pin(
		Vector3(-3.0, 0.0, 5.0), "Hidden Vault", "Behind bookcase", "secret", 3, true, false
	)

	assert_eq(ctrl.pin_count(), 3, "GM stores all 3 pins")
	assert_eq(ctrl.get_visible_pins().size(), 3, "GM sees all 3 pins")

	# 1) STRICT server/GM-side stripping BEFORE encoding Player broadcast / late-joiner snapshot!
	assert_true(
		TacticalSyncCodec.encode_pin_upsert_for_players(trap_pin).is_empty(),
		"encode_pin_upsert_for_players refuses gm_only pin"
	)
	var player_snap := ctrl.encode_sync_snapshot_for_players()
	var decoded := TacticalSyncCodec.decode_pins(player_snap)
	assert_eq(String(decoded["problem"]), "", "Player snapshot valid")
	var wire_pins: Array = decoded["data"]["pins"]
	assert_eq(wire_pins.size(), 1, "ONLY the 1 shared pin reaches the wire for Players")
	assert_eq(String(wire_pins[0]["id"]), String(room_pin["id"]))
	assert_false(bool(wire_pins[0]["gm_only"]))

	# 2) LevelData persistence keeps ALL pins locally, while NetworkManager.with_map_hashes()
	#    strictly strips every gm_only pin before broadcasting level_dict to clients!
	var saved_dict := level.to_dict()
	assert_eq((saved_dict.get("map_pins", []) as Array).size(), 3, "local save keeps GM-only pins")
	var reloaded := LevelData.from_dict(saved_dict)
	assert_eq(reloaded.map_pins.size(), 3, "reloaded level restores all 3 pins")

	var net_level_dict: Dictionary = NETWORK_MANAGER_SCRIPT.with_map_hashes(saved_dict)
	var net_pins: Array = net_level_dict.get("map_pins", [])
	assert_eq(net_pins.size(), 1, "broadcast level_dict strips all gm_only pins")
	assert_eq(String(net_pins[0]["title"]), "Entry Hall")

	# 3) Non-GM client attempting to overwrite/delete a gm_only pin is strictly rejected;
	#    client upsert forces gm_only=false and attaches authoritative author_peer/name.
	var attack_upsert := (
		TacticalSyncCodec
		. encode_client_pin_upsert(
			{
				"id": String(secret_pin["id"]),
				"position": Vector3.ZERO,
				"title": "Hacked",
				"body": "",
				"category": "room",
				"number": 0,
				"gm_only": true,
				"author_peer": 1,
				"author_name": "GM",
			}
		)
	)
	assert_false(
		ctrl.receive_client_sync_bytes(9, attack_upsert), "client cannot overwrite GM-only pin"
	)
	assert_false(
		ctrl.receive_client_sync_bytes(
			9, TacticalSyncCodec.encode_pin_remove(String(trap_pin["id"]))
		),
		"client cannot delete GM-only pin"
	)
	assert_false(
		ctrl.receive_client_sync_bytes(9, TacticalSyncCodec.encode_pin_clear()),
		"client cannot clear all pins"
	)

	var client_note := (
		TacticalSyncCodec
		. encode_client_pin_upsert(
			{
				"id": "p_nora_1",
				"position": Vector3(2.0, 0.0, 2.0),
				"title": "Suspect Tracks",
				"body": "Heading north",
				"category": "clue",
				"number": 0,
				"gm_only": true,
				"author_peer": 1,
				"author_name": "Spoof",
			}
		)
	)
	assert_true(ctrl.receive_client_sync_bytes(9, client_note), "client shared pin accepted")
	var found_nora := {}
	for p in ctrl.get_all_pins():
		if String(p["id"]) == "p_nora_1":
			found_nora = p
	assert_false(bool(found_nora.get("gm_only", true)), "client pin forced gm_only=false")
	assert_eq(int(found_nora.get("author_peer", 0)), 9, "authoritative peer attached")
	assert_eq(String(found_nora.get("author_name", "")), "Nora", "authoritative name attached")

	# 4) Cap <= 128 enforced cleanly.
	ctrl.clear_pins(false)
	for i in MapPinsController.MAX_PINS:
		var added := ctrl.add_pin(
			Vector3(float(i), 0.0, 0.0), "Pin %d" % i, "", "room", i + 1, false, false
		)
		assert_false(added.is_empty(), "pin %d within 128 cap" % i)
	assert_eq(ctrl.pin_count(), MapPinsController.MAX_PINS)
	var over := ctrl.add_pin(Vector3.ZERO, "Pin 129", "", "room", 129, false, false)
	assert_true(over.is_empty(), "129th pin rejected")
	assert_eq(ctrl.pin_count(), MapPinsController.MAX_PINS)

	# 5) Hostile map pin payloads rejected cleanly.
	var bad_pins: Array[PackedByteArray] = [
		PackedByteArray(),
		_hostile_pin_upsert({"id": ""}),
		_hostile_pin_upsert({"pos": [NAN, 0.0, 0.0]}),
		_hostile_pin_upsert({"pos": [0.0, 0.0, 5000.0]}),
		_hostile_pin_upsert({"category": "hacked"}),
		_hostile_pin_upsert({"number": 5000}),
		_hostile_pin_upsert({"title": "A".repeat(200), "number": 1}),
		_hostile_pin_upsert({"gm_only": "no", "number": 1}),
	]
	for idx in bad_pins.size():
		var dec := TacticalSyncCodec.decode_pins(bad_pins[idx])
		assert_ne(String(dec["problem"]), "", "hostile pin packet %d rejected" % idx)


# =============================================================================
# 8. UI WIDTH (<= 480 PX), CARD EXCLUSIVITY & CLEAN TEARDOWN
# =============================================================================


func test_play_hud_pins_card_and_measure_hud_card_fit_width_and_exclusivity() -> void:
	assert_lte(PlayHud.PINS_W, 480.0, "PinsCard width strictly <= 480 px")
	assert_lte(MeasureHudCard.CARD_W, 480.0, "MeasureHudCard width strictly <= 480 px")

	var play := PLAY_SCENE.instantiate()
	add_child_autofree(play)
	var menu := play.get_node("GameplayMenu")
	var hud := menu.get("hud") as PlayHud
	hud.visible = true
	hud.set_gm(true)
	await wait_process_frames(2)

	assert_not_null(hud.pins_pebble, "PlayHud exposes PinsPebble")
	menu.call(&"_on_pins_pressed")
	await wait_process_frames(2)
	assert_true(hud.pins_card.visible, "PinsCard opens on click")
	assert_lte(hud.pins_card.get_combined_minimum_size().x, 480.0, "PinsCard min width <= 480 px")
	assert_eq(hud.pins_pebble.kind, Pebble.Kind.PICKED, "Pins pebble reads picked while open")

	# Opening Fog card closes Pins card (one play card at a time).
	menu.call(&"_on_fow_pressed")
	await wait_process_frames(2)
	assert_false(hud.pins_card.visible, "opening Fog closes Pins card")
	assert_true(hud.fow_card.visible, "Fog card opens")
	menu.call(&"_on_fow_pressed")

	# MeasureHudCard fits within <= 480 px.
	var mcard := MeasureHudCard.new()
	add_child_autofree(mcard)
	mcard.visible = true
	mcard.sync_state(MeasureTool.Mode.CONE, 53.13, 1.524, true, true, 3, true, [])
	await wait_process_frames(2)
	assert_lte(mcard.get_combined_minimum_size().x, 480.0, "MeasureHudCard min width <= 480 px")


func test_gm_beacon_emits_focus_and_map_pins_lifecycle_and_preview_as_player() -> void:
	# GM Focus Beacon emits focus_beacon_received cleanly on client receive.
	NetworkManager._connection_state = NetworkManager.ConnectionState.JOINED
	NetworkManager.set_player_role(NetworkManager.PlayerRole.PLAYER)
	var pings := PingController.new()
	add_child_autofree(pings)
	watch_signals(pings)
	var beacon_bytes := TacticalSyncCodec.encode_ping(Vector3(7.0, 0.0, -4.0), true, 1, "GM", 0)
	assert_true(pings.receive_sync_bytes(beacon_bytes), "client accepts GM focus beacon")
	assert_signal_emitted_with_parameters(
		pings, "focus_beacon_received", [Vector3(7.0, 0.0, -4.0), "GM"]
	)

	# MapPinsController connects & disconnects late_joiner_connected and honors Preview-as-Player.
	NetworkManager._connection_state = NetworkManager.ConnectionState.HOSTING
	NetworkManager.set_player_role(NetworkManager.PlayerRole.GM)
	var vc := VisibilityController.new()
	add_child_autofree(vc)
	vc.setup(null)
	var pins := MapPinsController.new()
	add_child(pins)
	pins.set_visibility_controller(vc)
	assert_true(
		NetworkManager.late_joiner_connected.is_connected(pins._on_late_joiner_connected),
		"MapPinsController connects late_joiner_connected"
	)
	var pub := pins.add_pin(Vector3.ZERO, "Gate", "", "room", 1, false, false)
	var sec := pins.add_pin(
		Vector3(3.0, 0.0, 0.0), "Secret Door", "DC 18", "secret", 2, true, false
	)
	assert_eq(pins.get_visible_pins().size(), 2, "GM sees both shared & secret pins")
	vc.set_preview_as_player(true)
	assert_eq(pins.get_visible_pins().size(), 1, "Preview-as-Player hides gm_only pins")
	assert_eq(String(pins.get_visible_pins()[0]["id"]), String(pub["id"]))
	vc.set_preview_as_player(false)

	# Flipping secret pin gm_only true -> false reveals it in Player snapshot.
	var revealed := sec.duplicate(true)
	revealed["gm_only"] = false
	pins.upsert_pin(revealed, false)
	var snap_after := TacticalSyncCodec.decode_pins(pins.encode_sync_snapshot_for_players())
	assert_eq(
		(snap_after["data"]["pins"] as Array).size(), 2, "revealed pin enters Player snapshot"
	)

	pins.free()
	assert_false(
		NetworkManager.late_joiner_connected.is_connected(
			Callable(pins, &"_on_late_joiner_connected")
		),
		"MapPinsController disconnects late_joiner_connected on _exit_tree"
	)


func test_measure_tool_never_hijacks_focused_line_edit_keys() -> void:
	var tool := MeasureTool.new()
	add_child_autofree(tool)
	tool.activate()
	tool.set_mode(MeasureTool.Mode.CONE)

	var edit := LineEdit.new()
	add_child_autofree(edit)
	edit.grab_focus()
	await wait_process_frames(1)

	for kc: Key in [KEY_TAB, KEY_P, KEY_ESCAPE, KEY_BRACKETLEFT, KEY_BRACKETRIGHT]:
		var ev := InputEventKey.new()
		ev.keycode = kc
		ev.pressed = true
		assert_false(
			tool.handle_input(ev),
			"MeasureTool must not hijack key %d while LineEdit has focus" % kc
		)
	assert_true(tool.is_active(), "Esc in LineEdit did not close MeasureTool")
	assert_eq(tool._mode, MeasureTool.Mode.CONE, "Tab in LineEdit did not cycle mode")


# =============================================================================
# 9. PR #41 REVIEW REGRESSION TESTS (FINDINGS #1-#9)
# =============================================================================


func test_review_pinned_zone_hijack_id_cap_cone_angle_and_client_desync() -> void:
	# Finding #3: Cone MAX_CONE_ANGLE_DEG < 180, wire rejects 180, overlay bounds vertices.
	assert_lt(AoeTemplate.MAX_CONE_ANGLE_DEG, 180.0, "max cone angle strictly below 180 deg")
	var bad_cone := _make_hostile_packet(
		TacticalSyncCodec.AoeKind.LIVE,
		{
			"peer": 2,
			"name": "X",
			"active": true,
			"spec":
			{
				"shape": AoeTemplate.Shape.CONE,
				"origin": [0.0, 0.0, 0.0],
				"radius": 10.0,
				"yaw": 0.0,
				"angle_deg": 180.0,
				"width": 1.5,
				"height": 3.0,
				"anchored_edge": true,
			},
		}
	)
	assert_ne(String(TacticalSyncCodec.decode_aoe(bad_cone)["problem"]), "", "180 deg rejected")
	var ov := VolumeOverlay.new()
	add_child_autofree(ov)
	ov.setup(null, null, null)
	ov.show_spec(
		{
			"shape": VolumeOverlay.Shape.CONE,
			"origin": Vector3.ZERO,
			"radius": 10.0,
			"angle_deg": 180.0
		},
		"Cone",
		false
	)
	for v: Vector3 in ov._cone_mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]:
		assert_lt(v.length(), 100.0, "clamped cone vertices stay finite and bounded")

	# Finding #2: Codec rejects raw oversized & whitespace-padded IDs before stripping.
	var padded_aoe := _make_hostile_packet(
		TacticalSyncCodec.AoeKind.PIN_REMOVE, {"id": " ".repeat(60) + "z1"}
	)
	var space_aoe := _make_hostile_packet(TacticalSyncCodec.AoeKind.PIN_REMOVE, {"id": " z1 "})
	var space_pin := _make_hostile_packet(TacticalSyncCodec.MapPinKind.REMOVE, {"id": " p1 "})
	assert_ne(String(TacticalSyncCodec.decode_aoe(padded_aoe)["problem"]), "", "long pad refused")
	assert_ne(String(TacticalSyncCodec.decode_aoe(space_aoe)["problem"]), "", "edge space refused")
	assert_ne(String(TacticalSyncCodec.decode_pins(space_pin)["problem"]), "", "pin pad refused")

	# Finding #1: Non-GM client cannot hijack GM pinned zone via PIN_UPSERT with same id.
	NetworkManager._connection_state = NetworkManager.ConnectionState.HOSTING
	NetworkManager.set_player_role(NetworkManager.PlayerRole.GM)
	(NetworkManager.get("_players") as Dictionary)[7] = {
		"name": "Bram", "role": NetworkManager.PlayerRole.PLAYER
	}
	var tool := MeasureTool.new()
	add_child_autofree(tool)
	var spec := AoeTemplate.make_spec(AoeTemplate.Shape.SPHERE, Vector3.ZERO, 5.0)
	tool.pin_zone(spec, "GM Web", "mint", false, "gm_zone_1", 1)
	var hijack := TacticalSyncCodec.encode_aoe_pin_upsert(
		{"id": "gm_zone_1", "label": "Stolen", "tint": "crimson", "owner_peer": 7, "spec": spec}
	)
	assert_false(tool.receive_client_sync_bytes(7, hijack, 10.0), "client cannot hijack GM zone")
	assert_eq(String(tool.get_pinned_zones()[0]["label"]), "GM Web", "GM zone untouched")
	assert_eq(int(tool.get_pinned_zones()[0]["owner_peer"]), 1, "GM ownership preserved")

	# Finding #4: Client refuses unauthorized local remove/clear & MeasureHudCard hides controls.
	NetworkManager._connection_state = NetworkManager.ConnectionState.JOINED
	NetworkManager.set_player_role(NetworkManager.PlayerRole.PLAYER)
	tool.pin_zone(spec, "My Zone", "gold", false, "p_zone_2", 7)
	assert_false(tool.remove_pinned_zone("gm_zone_1", true), "client refused removing GM zone")
	tool.clear_pinned_zones(true)
	assert_eq(tool.pinned_zone_count(), 2, "client refused clearing all zones")
	var mcard := MeasureHudCard.new()
	add_child_autofree(mcard)
	mcard.sync_state(
		MeasureTool.Mode.SPHERE, 53.13, 1.524, true, true, 0, false, tool.get_pinned_zones(), 7
	)
	assert_false(mcard.clear_zones_button.visible, "Clear All hidden for non-GM client")
	assert_eq(mcard.zones_list.get_child(0).get_child_count(), 1, "no Remove button on GM zone")
	assert_eq(mcard.zones_list.get_child(1).get_child_count(), 2, "Remove shown on own zone")


func test_review_forged_gm_only_rate_limits_fow_ping_and_batch_guards() -> void:
	NetworkManager._connection_state = NetworkManager.ConnectionState.HOSTING
	NetworkManager.set_player_role(NetworkManager.PlayerRole.GM)
	(NetworkManager.get("_players") as Dictionary)[8] = {
		"name": "Tarin", "role": NetworkManager.PlayerRole.PLAYER
	}

	# Finding #5a/c: Forged gm_only=true rejected; reliable pin & AoE RPCs rate-limited & cleaned.
	var pins := MapPinsController.new()
	add_child_autofree(pins)
	var forged_gm := _make_hostile_packet(
		TacticalSyncCodec.MapPinKind.UPSERT,
		{
			"pin":
			{
				"id": "p_forged",
				"pos": [1.0, 0.0, 1.0],
				"title": "Secret",
				"body": "",
				"category": "secret",
				"number": 0,
				"gm_only": true,
				"author_peer": 8,
				"author_name": "Tarin",
			}
		}
	)
	assert_false(pins.receive_client_sync_bytes(8, forged_gm, 20.0), "forged gm_only rejected")
	assert_eq(pins.pin_count(), 0, "forged gm_only pin never stored")
	for i in MapPinsController.CLIENT_RELIABLE_MAX_PER_WINDOW:
		var pkt := TacticalSyncCodec.encode_client_pin_upsert(
			{
				"id": "p_ok_%d" % i,
				"position": Vector3.ZERO,
				"title": "P",
				"body": "",
				"category": "room",
				"number": i,
				"gm_only": false,
				"author_peer": 8,
				"author_name": "Tarin"
			}
		)
		assert_true(pins.receive_client_sync_bytes(8, pkt, 30.0 + i * 0.1), "pin %d within cap" % i)
	var over_pin := TacticalSyncCodec.encode_client_pin_upsert(
		{
			"id": "p_over",
			"position": Vector3.ZERO,
			"title": "P",
			"body": "",
			"category": "room",
			"number": 9,
			"gm_only": false,
			"author_peer": 8,
			"author_name": "Tarin"
		}
	)
	assert_false(pins.receive_client_sync_bytes(8, over_pin, 31.0), "9th pin in 4s rate-limited")
	pins._on_player_left(8, {})
	assert_true(pins.receive_client_sync_bytes(8, over_pin, 31.1), "rate state cleared on leave")

	# Finding #5b/c: AoeZonesSync ignores inactive LIVE without prior active & rate-limits reliable.
	var tool := MeasureTool.new()
	add_child_autofree(tool)
	var live_off := TacticalSyncCodec.encode_aoe_live(8, "Tarin", false)
	assert_false(tool.receive_client_sync_bytes(8, live_off, 10.0), "idle LIVE(false) not relayed")
	var spec := AoeTemplate.make_spec(AoeTemplate.Shape.SPHERE, Vector3.ZERO, 4.0)
	assert_true(
		tool.receive_client_sync_bytes(
			8, TacticalSyncCodec.encode_aoe_live(8, "Tarin", true, spec), 10.5
		)
	)
	assert_true(tool.receive_client_sync_bytes(8, live_off, 11.0), "active LIVE(false) clears")
	for i in AoeZonesSync.CLIENT_RELIABLE_MAX_PER_WINDOW:
		var zp := TacticalSyncCodec.encode_aoe_pin_upsert(
			{"id": "z_%d" % i, "label": "Z", "tint": "gold", "owner_peer": 8, "spec": spec}
		)
		assert_true(tool.receive_client_sync_bytes(8, zp, 40.0 + i * 0.1), "zone %d allowed" % i)
	var over_z := TacticalSyncCodec.encode_aoe_pin_upsert(
		{"id": "z_over", "label": "Z", "tint": "gold", "owner_peer": 8, "spec": spec}
	)
	assert_false(tool.receive_client_sync_bytes(8, over_z, 41.0), "9th zone in 4s rate-limited")

	# Finding #6: FoW/GM-hidden tokens invisible to Player MMB token check.
	var hid := _make_board_token("Hidden", "h_mmb", Vector3.ZERO, 20, false)
	var fow_t := _make_board_token("FowTok", "f_mmb", Vector3.ZERO, 20, true)
	fow_t.set_fow_visibility(false, false)
	assert_false(GameMap._is_token_visible_to_viewer(hid, true), "Player MMB skips GM-hidden")
	assert_false(GameMap._is_token_visible_to_viewer(fow_t, true), "Player MMB skips FoW-hidden")
	assert_true(GameMap._is_token_visible_to_viewer(hid, false), "GM view still sees GM-hidden")

	# Finding #7 & #9: Include GM-hidden checkbox updates count; dead tokens skipped on batch dmg;
	# zero-length AoE clears overlay.
	var dead_tok := _make_board_token("Corpse", "dead_1", Vector3(1.0, 0.0, 0.0), 20, true)
	dead_tok.take_damage(-20)
	assert_false(dead_tok.is_alive)
	var dmg_dead := tool.apply_batch_health_delta(10, false, false, spec, false)
	assert_eq(int(dmg_dead["applied"]), 0, "batch damage skips already-dead token")

	var ov_parent := Node.new()
	add_child_autofree(ov_parent)
	tool.setup(null, null, ov_parent)
	tool.activate()
	tool.set_mode(MeasureTool.Mode.SPHERE)
	tool._volume_center = Vector3.ZERO
	tool._volume_radius = 4.0
	tool._has_locked_volume = true
	tool._sync_hud_card()
	var card := tool.get_hud_card()
	assert_eq(
		card.target_count_label.text, "1 token in area", "only live/dead visible token counted"
	)
	card.include_hidden_check.button_pressed = true
	assert_eq(
		card.target_count_label.text,
		"3 tokens in area",
		"toggling include_hidden recounts immediately"
	)
	tool._has_locked_volume = false
	tool._volume_radius = 0.0
	tool._volume_overlay._is_showing = true
	tool._do_redraw()
	assert_false(tool._volume_overlay._is_showing, "zero-length AoE clears volume overlay")

	# Finding #8: MapPinsController advances draft before emitting pins_changed so Pane syncs at once.
	var pane := MapPinsPane.new()
	add_child_autofree(pane)
	pins.set_draft("Guardroom", "Note", "room", 1, false)
	var seen := {"num": 0, "title": "stale"}
	pins.pins_changed.connect(
		func(vis: Array[Dictionary]) -> void:
			pane.sync_state(vis, true, true, true, pins.get_draft())
			seen["num"] = int(pane.number_spin.value)
			seen["title"] = pane.title_edit.text
	)
	pins.set_placing_mode(true)
	var dropped := pins._place_draft_pin_at(Vector3.ZERO)
	assert_false(dropped.is_empty(), "draft pin placed")
	assert_eq(int(dropped["number"]), 1, "dropped pin carries original number 1")
	assert_eq(int(seen["num"]), 2, "MapPinsPane number spin updates immediately on pin drop")
	assert_eq(String(seen["title"]), "", "MapPinsPane title edit clears immediately on pin drop")
	await wait_process_frames(1)
