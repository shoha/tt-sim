class_name PainterFallLanding
extends Node

## How a held river's new waterfall lands on screen: the pour (card fall-pour, the owner's
## pick on board 185 from the fall-land options). The derive lands the whole fall (the carve,
## the curtain and the foot pool) in one frame (PainterWaterField.follow, _land_now); this
## eases the PICTURE of the water only. The painted water shader (fl_* uniforms of
## painter_water.gdshader) draws nothing of the curtain below a front that runs down the face
## from the lip over `pour_s`, with white at its ragged leading edge, so the fall reads as
## water pouring over the brink onto the bare carved face rather than as a glassy sheet that
## whitens later. The foot pool's water and its foam ring open out from the foot over BLOOM_S
## as the front arrives (card fall-form: water shown at once stood detached below the bare
## face). One node per landing, freed when done.
##
## The water field's fall bookkeeping lives here too (records, new_fall): the field keeps the
## last records and calls landed().

## The front falls slower at the lip and faster at the foot (front_y): its speed at the lip
## as a share of the mean. Card fall-form raised it from 0.5: the slow start held the white front
## at the lip as a band over the bare face for a third of the pour.
const LIP_SPEED := 0.75
## Metres under the fall's top the front starts from.
const LIP_M := 0.2
## The pool's foam ring blooms over this long, starting as the front comes within BLOOM_LEAD
## of the foot (a share of pour_s).
const BLOOM_S := 0.3
const BLOOM_LEAD := 0.15
## Metres the front runs past the foot before the landing ends (soft edge and noise cleared).
const CLEAR_M := 0.7
## Metres around a fall's record its region reaches beyond the drop (lip to foot pool).
const MARGIN_M := 2.5
## Card river-snap: a snapped fall's pour, gravity-like (it starts slow from the river's own surface
## and gathers speed down the face) and a little quicker than the reach model's.
const SNAP_POUR_S := 0.35
const SNAP_LIP_SPEED := 0.6
const SNAP_MIN_DROP_M := 0.45
## Card river-snapground: a snapped fall's region beyond the drop (MARGIN_M for the reach model).
const SNAP_MARGIN_M := 4.5
## Card river-snap3: what rule SNAP_EXIT adds to that region (its straight exit, native
## SNAP_EXIT_HW half widths of a 1.4 m river, plus its bank).
const SNAP_EXIT_M := 3.5

## Seconds from the landing until the front reaches the fall's foot (owner, board 185: "slow
## down the pour a bit so it actually reads"; fall-land had 0.18). A static var so a film can
## compare durations.
static var pour_s := 0.45
## The front's speed at the lip in use (LIP_SPEED, or SNAP_LIP_SPEED for a snapped fall).
static var lip_speed := LIP_SPEED

var _t0_usec := 0
var _material: ShaderMaterial = null
## Card river-snapground: a snapped fall's ground grid, whose carve is revealed with the pour (the
## gr_* uniforms, GroundGrid.reveal: a carved sample shows its new ground only where the pour's
## water is drawn), so no bare notch or basin shows before the water. Null when not snapped.
var _grid: GroundGrid = null
var _fall := {}


## How many falls the derive of `took` (TerraWaterField.take) holds (7 floats each in falls()).
static func falls_in(took: Dictionary) -> int:
	var snap: Dictionary = took.get("snap", {})
	return (snap.get("falls", PackedFloat32Array()) as PackedFloat32Array).size() / 7


## The fall records (TerraDerive.falls(), 7 floats each) of a take (TerraWaterField.take). Pure.
static func records(took: Dictionary) -> PackedFloat32Array:
	return (took.get("snap", {}) as Dictionary).get("falls", PackedFloat32Array())


## Starts the pour of the first fall in `now` that `before` did not hold (records as above), under
## `map`, on the painted water `material`. Does nothing when no new fall is found.
static func landed(
	map: Node3D, material: Material, now: PackedFloat32Array, before: PackedFloat32Array
) -> void:
	if map == null or not map.is_inside_tree() or not material is ShaderMaterial:
		return
	# Spike river-sketch3: a profile river's fall grows down its face with the pen (its front,
	# TerraWaterField.front); a timed pour over it would bare the carved face behind it.
	# Card river-snap: a snapped fall lands whole in one derive, so it pours like the reach model's.
	if TerraRiverProfile.enabled() and not TerraRiverProfile.snap():
		return
	if TerraRiverProfile.snap():
		pour_s = SNAP_POUR_S
		lip_speed = SNAP_LIP_SPEED
	var fall := new_fall(now, before)
	if fall.is_empty():
		return
	# A profile river's weightless step record (a 0.24 m step on wig) is no fall to pour.
	if TerraRiverProfile.snap() and float(fall["top"]) - float(fall["bot"]) < SNAP_MIN_DROP_M:
		return
	# Card river-snapground: a snapped fall's pool spills past MARGIN_M (a sliver of pool and its
	# basin showed ahead of the curtain on c and wig), so its pour and carve reveal reach further.
	if TerraRiverProfile.snap():
		fall["r"] = SNAP_MARGIN_M + float(fall["top"]) - float(fall["bot"])
		# Card river-snap3: rule SNAP_EXIT's straight exit leaves the pool beyond that; its water and
		# trench showed ahead of the curtain as a detached block, so they bloom with the pool.
		if TerraRiverProfile.snap_rule(TerraRiverProfile.SNAP_EXIT):
			fall["r"] = float(fall["r"]) + SNAP_EXIT_M
	for old in map.get_children():
		if old is PainterFallLanding:
			# The new pour takes over the uniforms; the old one must not switch them off.
			(old as PainterFallLanding)._material = null
			(old as PainterFallLanding)._grid = null
			old.name = "FallLandingDone"
			old.queue_free()
	var node := PainterFallLanding.new()
	node.name = "FallLanding"
	node._fall = fall
	node._material = material as ShaderMaterial
	if TerraRiverProfile.snap():
		node._grid = ground_grid(map)
	map.add_child(node)
	node._begin()


## The grid that draws `map`'s authored ground, or null (a GLB map, or chunks).
static func ground_grid(map: Node3D) -> GroundGrid:
	var terrain := map.get_node_or_null(^"AuthoredTerrain") as AuthoredTerrain
	return terrain.ground_grid if terrain != null else null


## The region of the first record of `now` with no record of `before` within a metre of it:
## {"xz", "dir": Vector2 (zero when the record holds none), "top", "bot", "r"}; empty when `now`
## holds no new record. Pure.
static func new_fall(now: PackedFloat32Array, before: PackedFloat32Array) -> Dictionary:
	for k in range(0, now.size() - 6, 7):
		var xz := Vector2(now[k], now[k + 1])
		var seen := false
		for j in range(0, before.size() - 6, 7):
			if Vector2(before[j], before[j + 1]).distance_to(xz) < 1.0:
				seen = true
				break
		if seen:
			continue
		var dir := Vector2(now[k + 2], now[k + 3])
		dir = dir.normalized() if dir.length() > 0.5 and dir.length() < 1.5 else Vector2.ZERO
		var top := now[k + 4]
		var bot := now[k + 5]
		return {"xz": xz, "dir": dir, "top": top, "bot": bot, "r": MARGIN_M + (top - bot)}
	return {}


## The height of the pour's front `age` seconds after the landing of a fall from `top` to `bot`: the
## lip at 0 (LIP_M under it: the brink's own water stays drawn), the foot at pour_s (slow at the
## lip, quicker as it falls), then on down. Pure.
static func front_y(top: float, bot: float, age: float) -> float:
	var k := maxf(age, 0.0) / pour_s
	var lip := top - LIP_M
	return lip + (bot - lip) * k * (lip_speed + (1.0 - lip_speed) * k)


## How far the foot's foam ring has bloomed (0 to 1) `age` seconds after the landing. Pure.
static func bloom(age: float) -> float:
	return clampf((age - pour_s * (1.0 - BLOOM_LEAD)) / BLOOM_S, 0.0, 1.0)


## Whether the pour of a fall from `top` to `bot` is over `age` seconds after the landing. Pure.
static func done(top: float, bot: float, age: float) -> bool:
	return bloom(age) >= 1.0 and front_y(top, bot, age) <= bot - CLEAR_M


func _begin() -> void:
	_t0_usec = Time.get_ticks_usec()
	var xz: Vector2 = _fall["xz"]
	var dir: Vector2 = _fall["dir"]
	_material.set_shader_parameter(&"fl_on", true)
	_material.set_shader_parameter(&"fl_xz", xz)
	_material.set_shader_parameter(&"fl_foot", xz + dir * 0.5)
	_material.set_shader_parameter(&"fl_r", float(_fall["r"]))
	_material.set_shader_parameter(&"fl_bot", float(_fall["bot"]))
	if _grid != null:
		_grid.reveal(
			{
				&"gr_on": true,
				&"gr_xz": xz,
				&"gr_foot": xz + dir * 0.5,
				&"gr_r": float(_fall["r"]),
				&"gr_bot": float(_fall["bot"]),
			}
		)
	_step(0.0)


func _process(_delta: float) -> void:
	_step((Time.get_ticks_usec() - _t0_usec) / 1e6)


func _step(age: float) -> void:
	var top: float = _fall["top"]
	var bot: float = _fall["bot"]
	_material.set_shader_parameter(&"fl_front", front_y(top, bot, age))
	_material.set_shader_parameter(&"fl_bloom", bloom(age))
	if _grid != null and is_instance_valid(_grid):
		_grid.reveal({&"gr_front": front_y(top, bot, age), &"gr_bloom": bloom(age)})
	if done(top, bot, age):
		_end()
		queue_free()


func _end() -> void:
	if _material != null:
		_material.set_shader_parameter(&"fl_on", false)
		_material = null
	if _grid != null and is_instance_valid(_grid):
		_grid.reveal({&"gr_on": false})
	_grid = null


func _exit_tree() -> void:
	_end()
