class_name Dice3DTray
extends Node3D

## Terrain-colliding 3D painted dice tray for Play mode.
##
## Launches procedural faceted gouache-styled 3D dice (`Dice3DMeshes`: d4, d6, d8, d10, d12, d20)
## when rolling from G2's Dice Roller, simulating deterministic seeded trajectories that:
##   - Bounce and clatter against the real 3D terrain heightfield & slopes
##   - Trigger `WaterRippleRegistry` splashes (and `SplashBurst` particles) upon hitting water
##   - Align cleanly to the authoritative rolled face value from `DiceRoller` upon settling
##   - Enforce a strict `<= 12` concurrent dice cap (evicting oldest dice cleanly)
##   - Fade out smoothly after settling with ZERO persistent physics cost and ZERO `_process`
##     ticks when idle (`set_process(false)`).

signal dice_launched(count: int)
signal die_settled(sides: int, value: int, world_pos: Vector3)
signal die_splashed(world_pos: Vector3)
signal tray_idle

enum DieState { ROLLING, SETTLED, FADING }

const NODE_NAME := "Dice3DTray"
const MAX_CONCURRENT_DICE := 12
const GRAVITY_M_S2 := 24.0
const RESTITUTION := 0.44
const TANGENT_FRICTION := 0.76
const AIR_DRAG := 0.12
const WATER_DRAG := 0.55
const SETTLE_SPEED_M_S := 0.42
const SETTLE_VERTICAL_M_S := 0.55
const MAX_ROLL_TIME_S := 2.4
const SETTLE_HOLD_S := 3.5
const FADE_OUT_S := 0.8
const SPLASH_RIPPLE_S := 1.1
const NORMAL_EPS_M := 0.25
const LAUNCH_HEIGHT_M := 3.2
const DEFAULT_BOUNDS_HALF_M := 14.0

## Optional terrain height query `func(world_xz: Vector2) -> float`.
var height_fn: Callable = Callable()
## Optional water query `func(world_xz: Vector2) -> Dictionary` (`{"wet": bool, "level_y": float}`).
var water_fn: Callable = Callable()
## Soft tabletop bounds in world XZ so tossed dice bounce inward instead of leaving the map.
var bounds_rect: Rect2 = Rect2(
	-DEFAULT_BOUNDS_HALF_M,
	-DEFAULT_BOUNDS_HALF_M,
	DEFAULT_BOUNDS_HALF_M * 2.0,
	DEFAULT_BOUNDS_HALF_M * 2.0
)
## Total water splashes triggered since tray creation (or last `clear()`).
var splash_count: int = 0

var _game_map: GameMap = null
var _active_dice: Array[Dictionary] = []
var _splash_nodes: Array[Dictionary] = []  # [{"node": Node3D, "id": int, "age": float}]
var _active_bursts: Array[Node] = []
var _settled_ids: int = 0


func _init() -> void:
	name = NODE_NAME


func _ready() -> void:
	set_process(false)
	set_physics_process(false)


func _exit_tree() -> void:
	clear()


## Binds this tray to `game_map` so terrain height, water surfaces, and map bounds are read live.
func setup(game_map: GameMap) -> void:
	_game_map = game_map
	height_fn = _default_height_at
	water_fn = _default_water_at
	_sync_bounds_from_map()


## True when zero dice and zero transient splash nodes are active (`_process` is disabled).
func is_idle() -> bool:
	return _active_dice.is_empty() and _splash_nodes.is_empty()


## Number of 3D dice currently live in the tray (always `<= MAX_CONCURRENT_DICE`).
func active_dice_count() -> int:
	return _active_dice.size()


## Number of transient water ripple nodes currently registered with `WaterRippleRegistry`.
func active_splash_count() -> int:
	return _splash_nodes.size()


## Extracts standard 3D die specs (`[{"sides": int, "value": int, "crit": bool, "fumble": bool}]`)
## from a `DiceRoller.roll()` entry dictionary, capped to `MAX_CONCURRENT_DICE` (12).
## Kept dice are prioritized first; `d100` maps cleanly to two percentile `d10` dice.
static func extract_dice_specs(entry: Dictionary) -> Array[Dictionary]:
	var specs: Array[Dictionary] = []
	var terms: Variant = entry.get("terms", [])
	if not terms is Array:
		return specs
	var is_crit := bool(entry.get("is_crit", false))
	var is_fumble := bool(entry.get("is_fumble", false))
	var dropped_backup: Array[Dictionary] = []

	for t_var: Variant in terms as Array:
		if not t_var is Dictionary:
			continue
		var term: Dictionary = t_var
		if String(term.get("kind", "")) != "dice":
			continue
		var sides := int(term.get("sides", 0))
		var rolls: Variant = term.get("rolls", [])
		var kept: Variant = term.get("kept", [])
		if not rolls is Array:
			continue
		var r_arr := rolls as Array
		var k_arr := kept as Array if kept is Array else []
		for i in r_arr.size():
			var val := int(r_arr[i])
			var is_kept := i >= k_arr.size() or bool(k_arr[i])
			var target := specs if is_kept else dropped_backup
			if sides == 100:
				var tens := ((val - 1) / 10) + 1
				var ones := ((val - 1) % 10) + 1
				target.append({"sides": 10, "value": tens, "crit": false, "fumble": false})
				target.append({"sides": 10, "value": ones, "crit": false, "fumble": false})
			elif Dice3DMeshes.is_supported(sides):
				var die_crit := is_crit and sides == 20 and val == 20
				var die_fumble := is_fumble and sides == 20 and val == 1
				(
					target
					. append(
						{
							"sides": sides,
							"value": clampi(val, 1, sides),
							"crit": die_crit,
							"fumble": die_fumble,
						}
					)
				)

	if specs.size() < MAX_CONCURRENT_DICE:
		for extra in dropped_backup:
			if specs.size() >= MAX_CONCURRENT_DICE:
				break
			specs.append(extra)
	if specs.size() > MAX_CONCURRENT_DICE:
		specs = specs.slice(0, MAX_CONCURRENT_DICE)
	return specs


## Launches 3D painted dice for a `DiceRoller.roll()` entry dictionary around `origin` using a
## deterministic seed (derived from `entry["id"]` when `roll_seed < 0`). Returns dice launched.
func launch_roll_entry(
	entry: Dictionary, origin: Vector3 = Vector3.ZERO, roll_seed: int = -1
) -> int:
	var specs := extract_dice_specs(entry)
	if specs.is_empty():
		return 0
	var resolved_seed := roll_seed
	if resolved_seed < 0:
		resolved_seed = _hash_seed(String(entry.get("id", "roll")))
	return launch_specs(specs, origin, resolved_seed)


## Launches an explicit array of `[{"sides": int, "value": int, "crit"?: bool, "fumble"?: bool}]`
## deterministically from `roll_seed`. Enforces `<= MAX_CONCURRENT_DICE` strictly.
func launch_specs(
	specs: Array[Dictionary], origin: Vector3 = Vector3.ZERO, roll_seed: int = 1
) -> int:
	if specs.is_empty():
		return 0
	_sync_bounds_from_map()
	var filtered: Array[Dictionary] = []
	for s in specs:
		var sides := int(s.get("sides", 0))
		if Dice3DMeshes.is_supported(sides):
			filtered.append(s)
		if filtered.size() >= MAX_CONCURRENT_DICE:
			break
	if filtered.is_empty():
		return 0

	# Evict oldest dice first so active count never exceeds MAX_CONCURRENT_DICE.
	var excess := (_active_dice.size() + filtered.size()) - MAX_CONCURRENT_DICE
	while excess > 0 and not _active_dice.is_empty():
		_remove_die_at(0)
		excess -= 1

	var rng := RandomNumberGenerator.new()
	rng.seed = (roll_seed ^ 0x4D1CE3D) & 0x7fffffff
	var base_dir_angle := rng.randf_range(0.0, TAU)
	var base_dir := Vector2(cos(base_dir_angle), sin(base_dir_angle))
	var base_perp := Vector2(-base_dir.y, base_dir.x)

	var clamped_origin := Vector2(
		clampf(origin.x, bounds_rect.position.x + 1.5, bounds_rect.end.x - 1.5),
		clampf(origin.z, bounds_rect.position.y + 1.5, bounds_rect.end.y - 1.5)
	)
	var count := filtered.size()
	for i in count:
		var spec := filtered[i]
		var sides := int(spec["sides"])
		var value := clampi(int(spec.get("value", 1)), 1, sides)
		var is_crit := bool(spec.get("crit", false))
		var is_fumble := bool(spec.get("fumble", false))
		var radius := Dice3DMeshes.die_radius(sides)

		var spread := (float(i) - float(count - 1) * 0.5) * 0.65
		var start_xz := (
			clamped_origin
			- base_dir * rng.randf_range(1.8, 3.0)
			+ base_perp * (spread + rng.randf_range(-0.25, 0.25))
		)
		start_xz.x = clampf(start_xz.x, bounds_rect.position.x + 0.6, bounds_rect.end.x - 0.6)
		start_xz.y = clampf(start_xz.y, bounds_rect.position.y + 0.6, bounds_rect.end.y - 0.6)
		var ground_y := _sample_height(start_xz)
		var start_pos := Vector3(
			start_xz.x,
			ground_y + LAUNCH_HEIGHT_M + rng.randf_range(0.0, 0.9) + float(i) * 0.08,
			start_xz.y
		)

		var toss_speed := rng.randf_range(3.2, 5.4)
		var lateral := rng.randf_range(-1.1, 1.1)
		var vel := Vector3(
			base_dir.x * toss_speed + base_perp.x * lateral,
			rng.randf_range(1.4, 2.8),
			base_dir.y * toss_speed + base_perp.y * lateral
		)
		var ang_vel := Vector3(
			rng.randf_range(-13.0, 13.0), rng.randf_range(-9.0, 9.0), rng.randf_range(-13.0, 13.0)
		)
		var init_q := Quaternion.from_euler(
			Vector3(rng.randf_range(0.0, TAU), rng.randf_range(0.0, TAU), rng.randf_range(0.0, TAU))
		)
		var final_yaw := rng.randf_range(0.0, TAU)

		var mesh_node := MeshInstance3D.new()
		_settled_ids += 1
		mesh_node.name = "Die3D_d%d_%d" % [sides, _settled_ids]
		mesh_node.mesh = Dice3DMeshes.get_mesh(sides)
		var mat := Dice3DMeshes.make_material(sides, is_crit, is_fumble)
		mesh_node.material_override = mat
		mesh_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		mesh_node.position = start_pos
		mesh_node.basis = Basis(init_q)
		add_child(mesh_node)

		(
			_active_dice
			. append(
				{
					"node": mesh_node,
					"material": mat,
					"sides": sides,
					"value": value,
					"radius": radius,
					"pos": start_pos,
					"vel": vel,
					"ang_vel": ang_vel,
					"rot": init_q,
					"final_yaw": final_yaw,
					"target_rot": Quaternion.IDENTITY,
					"state": DieState.ROLLING,
					"age": 0.0,
					"state_t": 0.0,
					"bounces": 0,
					"splashed": false,
				}
			)
		)

	set_process(true)
	dice_launched.emit(count)
	return count


## Immediately clears all active dice, unregisters all water ripple emitters, and idles the tray.
func clear() -> void:
	for i in range(_active_dice.size() - 1, -1, -1):
		_remove_die_at(i)
	var had_splashes := not _splash_nodes.is_empty()
	for i in range(_splash_nodes.size() - 1, -1, -1):
		_remove_splash_at(i)
	for burst in _active_bursts:
		if is_instance_valid(burst):
			burst.queue_free()
	_active_bursts.clear()
	if had_splashes:
		WaterRippleRegistry.flush_disturbances(true)
	splash_count = 0
	set_process(false)


## Returns lightweight inspection snapshots of all active dice (for UI & deterministic tests).
func active_dice_info() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for d in _active_dice:
		var node := d["node"] as MeshInstance3D
		var die_basis := node.basis if is_instance_valid(node) else Basis(d["rot"] as Quaternion)
		var local_up := Dice3DMeshes.up_direction_for_value(int(d["sides"]), int(d["value"]))
		var world_up := (die_basis * local_up).normalized()
		(
			out
			. append(
				{
					"sides": int(d["sides"]),
					"value": int(d["value"]),
					"state": int(d["state"]),
					"pos": d["pos"] as Vector3,
					"bounces": int(d["bounces"]),
					"splashed": bool(d["splashed"]),
					"world_up": world_up,
				}
			)
		)
	return out


func _process(delta: float) -> void:
	step(minf(delta, 0.05))


## Advances the deterministic dice & splash simulation by `dt` seconds. Automatically disables
## `_process` and emits `tray_idle` when all dice & splashes have finished.
func step(dt: float) -> void:
	if dt <= 0.0:
		return
	var splashes_changed := _step_splashes(dt)
	for i in range(_active_dice.size() - 1, -1, -1):
		var d := _active_dice[i]
		var state := int(d["state"])
		match state:
			DieState.ROLLING:
				_step_rolling_die(d, dt)
			DieState.SETTLED:
				d["state_t"] = float(d["state_t"]) + dt
				if float(d["state_t"]) >= SETTLE_HOLD_S:
					d["state"] = DieState.FADING
					d["state_t"] = 0.0
					var mat := d["material"] as StandardMaterial3D
					if mat != null:
						mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			DieState.FADING:
				d["state_t"] = float(d["state_t"]) + dt
				var frac := clampf(float(d["state_t"]) / FADE_OUT_S, 0.0, 1.0)
				var mat := d["material"] as StandardMaterial3D
				if mat != null:
					var col := mat.albedo_color
					col.a = 1.0 - frac
					mat.albedo_color = col
				if frac >= 1.0:
					_remove_die_at(i)
	if splashes_changed or not _splash_nodes.is_empty():
		WaterRippleRegistry.flush_disturbances()
	if is_idle():
		set_process(false)
		tray_idle.emit()


func _step_rolling_die(d: Dictionary, dt: float) -> void:
	var pos: Vector3 = d["pos"]
	var vel: Vector3 = d["vel"]
	var ang_vel: Vector3 = d["ang_vel"]
	var rot: Quaternion = d["rot"]
	var radius := float(d["radius"])
	var age := float(d["age"]) + dt
	d["age"] = age

	# Gravity + air drag.
	vel.y -= GRAVITY_M_S2 * dt
	var drag := maxf(0.0, 1.0 - AIR_DRAG * dt)
	vel.x *= drag
	vel.z *= drag
	pos += vel * dt

	# Soft inward tabletop rim bounce so dice never fall off the map edge.
	if pos.x < bounds_rect.position.x + radius:
		pos.x = bounds_rect.position.x + radius
		vel.x = absf(vel.x) * 0.65
	elif pos.x > bounds_rect.end.x - radius:
		pos.x = bounds_rect.end.x - radius
		vel.x = -absf(vel.x) * 0.65
	if pos.z < bounds_rect.position.y + radius:
		pos.z = bounds_rect.position.y + radius
		vel.z = absf(vel.z) * 0.65
	elif pos.z > bounds_rect.end.y - radius:
		pos.z = bounds_rect.end.y - radius
		vel.z = -absf(vel.z) * 0.65

	var xz := Vector2(pos.x, pos.z)
	var ground_y := _sample_height(xz)
	var ground_n := _sample_normal(xz)

	# Water splash impact check (both while descending through water surface & hitting wet bed).
	var water := _sample_water(xz)
	var is_wet := bool(water.get("wet", false))
	var water_y := float(water.get("level_y", -INF))
	if is_wet and pos.y - radius <= water_y:
		if not bool(d["splashed"]):
			d["splashed"] = true
			_trigger_water_splash(Vector3(pos.x, water_y, pos.z))
		var w_drag := maxf(0.0, 1.0 - WATER_DRAG * dt * 4.0)
		vel *= w_drag
		ang_vel *= w_drag

	# Terrain heightfield collision & slope bounce.
	var on_ground := false
	if pos.y - radius <= ground_y:
		pos.y = ground_y + radius
		on_ground = true
		var vn := vel.dot(ground_n)
		if vn < -0.15:
			d["bounces"] = int(d["bounces"]) + 1
			vel -= (1.0 + RESTITUTION) * vn * ground_n
			var v_tangent := vel - vel.dot(ground_n) * ground_n
			vel = vel.dot(ground_n) * ground_n + v_tangent * TANGENT_FRICTION
			# Impart realistic rolling spin from tangential impact.
			ang_vel = ang_vel * 0.58 + ground_n.cross(v_tangent) * 1.4
		else:
			if vn < 0.0:
				vel -= vn * ground_n
			vel *= maxf(0.0, 1.0 - 5.5 * dt)
			ang_vel *= maxf(0.0, 1.0 - 6.0 * dt)

	# Integrate tumbling rotation; smoothly steer toward target rolled face as die slows down.
	var ang_speed := ang_vel.length()
	if ang_speed > 1e-4:
		rot = (Quaternion(ang_vel / ang_speed, ang_speed * dt) * rot).normalized()

	var target_basis := Dice3DMeshes.basis_for_rolled_value(
		int(d["sides"]), int(d["value"]), ground_n, float(d["final_yaw"])
	)
	var target_q := target_basis.get_rotation_quaternion().normalized()
	var horiz_speed := Vector2(vel.x, vel.z).length()
	if int(d["bounces"]) >= 1 and horiz_speed < 2.2:
		var steer := clampf((2.2 - horiz_speed) / 2.2, 0.0, 1.0)
		rot = rot.slerp(target_q, clampf(dt * (4.0 + 10.0 * steer), 0.0, 1.0)).normalized()

	var should_settle := (
		age >= MAX_ROLL_TIME_S
		or (
			on_ground
			and int(d["bounces"]) >= 1
			and horiz_speed <= SETTLE_SPEED_M_S
			and absf(vel.y) <= SETTLE_VERTICAL_M_S
		)
	)
	if should_settle:
		pos.y = ground_y + radius
		vel = Vector3.ZERO
		ang_vel = Vector3.ZERO
		rot = target_q
		d["target_rot"] = target_q
		d["state"] = DieState.SETTLED
		d["state_t"] = 0.0
		die_settled.emit(int(d["sides"]), int(d["value"]), pos)

	d["pos"] = pos
	d["vel"] = vel
	d["ang_vel"] = ang_vel
	d["rot"] = rot

	var node := d["node"] as MeshInstance3D
	if is_instance_valid(node):
		node.position = pos
		node.basis = Basis(rot).orthonormalized()


func _trigger_water_splash(world_pos: Vector3) -> void:
	splash_count += 1
	var emitter := Node3D.new()
	emitter.name = "DiceSplashRipple_%d" % splash_count
	emitter.position = world_pos
	add_child(emitter)
	var rid := emitter.get_instance_id()
	WaterRippleRegistry.register(rid, emitter)
	WaterRippleRegistry.flush_disturbances()
	_splash_nodes.append({"node": emitter, "id": rid, "age": 0.0})
	if is_inside_tree():
		var burst := SplashBurst.create_at(world_pos, true)
		add_child(burst)
		_active_bursts.append(burst)
	die_splashed.emit(world_pos)


func _step_splashes(dt: float) -> bool:
	var changed := false
	for i in range(_splash_nodes.size() - 1, -1, -1):
		var s := _splash_nodes[i]
		s["age"] = float(s["age"]) + dt
		if float(s["age"]) >= SPLASH_RIPPLE_S:
			_remove_splash_at(i)
			changed = true
	for i in range(_active_bursts.size() - 1, -1, -1):
		if not is_instance_valid(_active_bursts[i]):
			_active_bursts.remove_at(i)
	return changed


func _remove_die_at(idx: int) -> void:
	var d := _active_dice[idx]
	var node := d["node"] as Node
	if is_instance_valid(node):
		node.queue_free()
	_active_dice.remove_at(idx)


func _remove_splash_at(idx: int) -> void:
	var s := _splash_nodes[idx]
	var rid := int(s["id"])
	WaterRippleRegistry.unregister(rid)
	var node := s["node"] as Node
	if is_instance_valid(node):
		node.queue_free()
	_splash_nodes.remove_at(idx)


func _sample_height(xz: Vector2) -> float:
	if height_fn.is_valid():
		var h := float(height_fn.call(xz))
		if is_finite(h):
			return h
	return 0.0


func _sample_normal(xz: Vector2) -> Vector3:
	var h_l := _sample_height(xz + Vector2(-NORMAL_EPS_M, 0.0))
	var h_r := _sample_height(xz + Vector2(NORMAL_EPS_M, 0.0))
	var h_d := _sample_height(xz + Vector2(0.0, -NORMAL_EPS_M))
	var h_u := _sample_height(xz + Vector2(0.0, NORMAL_EPS_M))
	var n := Vector3(h_l - h_r, 2.0 * NORMAL_EPS_M, h_d - h_u)
	return n.normalized() if n.length_squared() > 1e-6 else Vector3.UP


func _sample_water(xz: Vector2) -> Dictionary:
	if water_fn.is_valid():
		var res: Variant = water_fn.call(xz)
		if res is Dictionary:
			return res as Dictionary
	return {"wet": false, "level_y": -INF}


func _default_height_at(xz: Vector2) -> float:
	if not is_instance_valid(_game_map):
		return 0.0
	var field := _game_map.get_grid_ground()
	if field != null and field.is_valid():
		return field.world_height_at(xz)
	var lpc := _game_map.get_level_play_controller()
	if lpc != null and lpc.loaded_map_document != null:
		return WaterGeometry.ground_at(lpc.loaded_map_document, _world_to_doc_xz(xz, lpc))
	return 0.0


func _default_water_at(xz: Vector2) -> Dictionary:
	if not is_instance_valid(_game_map):
		return {"wet": false, "level_y": -INF}
	var lpc := _game_map.get_level_play_controller()
	if lpc == null or lpc.loaded_map_document == null:
		return {"wet": false, "level_y": -INF}
	var doc := lpc.loaded_map_document
	if doc.water_bodies.is_empty():
		return {"wet": false, "level_y": -INF}
	var local_xz := _world_to_doc_xz(xz, lpc)
	if not WaterGeometry.is_wet_at(doc, local_xz):
		return {"wet": false, "level_y": -INF}
	var lvl := WaterGeometry.level_at(doc, local_xz)
	if not is_finite(lvl):
		return {"wet": false, "level_y": -INF}
	var world_y := lvl
	if is_instance_valid(lpc.loaded_map_instance):
		world_y = (
			(lpc.loaded_map_instance.global_transform * Vector3(local_xz.x, lvl, local_xz.y)).y
		)
	return {"wet": true, "level_y": world_y}


func _world_to_doc_xz(xz: Vector2, lpc: LevelPlayController) -> Vector2:
	if lpc != null and is_instance_valid(lpc.loaded_map_instance):
		var local := (
			lpc.loaded_map_instance.global_transform.affine_inverse() * Vector3(xz.x, 0.0, xz.y)
		)
		return Vector2(local.x, local.z)
	return xz


func _sync_bounds_from_map() -> void:
	if not is_instance_valid(_game_map):
		return
	var lpc := _game_map.get_level_play_controller()
	if lpc != null and lpc.loaded_map_document != null:
		var ext := lpc.loaded_map_document.extent_m()
		if ext.x > 2.0 and ext.y > 2.0:
			var half := ext * 0.5
			if is_instance_valid(lpc.loaded_map_instance):
				var origin := lpc.loaded_map_instance.global_position
				var sc := lpc.loaded_map_instance.global_transform.basis.get_scale()
				half = Vector2(half.x * maxf(sc.x, 0.01), half.y * maxf(sc.z, 0.01))
				bounds_rect = Rect2(Vector2(origin.x - half.x, origin.z - half.y), half * 2.0)
			else:
				bounds_rect = Rect2(-half, ext)


static func _hash_seed(text: String) -> int:
	var h := 2166136261
	for i in text.length():
		h = ((h ^ text.unicode_at(i)) * 16777619) & 0x7fffffff
	return maxi(1, h)
