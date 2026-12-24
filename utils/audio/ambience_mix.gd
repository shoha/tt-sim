class_name AmbienceMix
extends RefCounted

## Pure soundscape model backing `AmbienceDirector`: computes deterministic environmental bed
## gains, music mood selection, spatial 3D water/waterfall anchor extraction & camera attenuation
## (across `OrbitView`, `PerspectiveOrbitView`, and `EyeView`), EyeView ground surface footstep
## classification, and token animation SFX mapping. Zero SceneTree, player, or painter-internal
## dependencies (reads only `RenderStyle`, `MapDocument`, `WaterField`, `MapWaterIO`, `WaterBody`,
## `WaterSurface`, `BallisticWaterfall`, `WaterZone`, `Crossing`, and `ProceduralSoundBank`).

const MAX_WATER_ANCHORS := 4
const SILENT_GAIN := 0.001
const AUTHORING_GAIN_SCALE := 0.55

const WATER_ANCHOR_SPACING_M := 8.0
const EYE_RIVER_FULL_M := 3.5
const EYE_RIVER_REACH_M := 24.0
const EYE_FALL_FULL_M := 6.0
const EYE_FALL_REACH_M := 44.0
const ORBIT_FULL_SHARE := 0.45
const ORBIT_REACH_SHARE := 1.05
const ORBIT_FULL_MIN_M := 3.0
const ORBIT_REACH_MIN_M := 10.0

const ENCLOSED_PRESETS: Array[String] = [
	"indoor_neutral",
	"dungeon_dark",
	"dungeon_crypt",
	"cave",
	"tavern",
]

const HEARTH_PRESETS: Array[String] = [
	"tavern",
	"indoor_neutral",
]

const CAVE_PRESETS: Array[String] = [
	"cave",
	"dungeon_dark",
	"dungeon_crypt",
]


## Computes deterministic environmental bed targets (0..1), thunder trigger state, wind pitch,
## camera presence, and target `BUS_MUSIC` mood from a read-only snapshot dictionary. Pure.
static func compute_mix_targets(state: Dictionary) -> Dictionary:
	var mood := str(state.get("mood", RenderStyle.DEFAULT_MOOD))
	var preset := str(state.get("preset", ""))
	var is_enclosed := (
		bool(state.get("is_enclosed", false))
		or mood == RenderStyle.ENCLOSED_MOOD
		or ENCLOSED_PRESETS.has(preset)
	)
	var has_hearth := bool(state.get("has_hearth", false)) or HEARTH_PRESETS.has(preset)
	var is_cave := CAVE_PRESETS.has(preset) or (is_enclosed and not has_hearth)
	var elevation_deg := float(state.get("elevation_deg", 45.0))
	var time_of_day := float(state.get("time_of_day", DefaultSun.DEFAULT_TIME_OF_DAY))
	var rain := clampf(float(state.get("rain_intensity", 0.0)), 0.0, 1.0)
	var snow := clampf(float(state.get("snow_intensity", 0.0)), 0.0, 1.0)
	var wind_dial := clampf(float(state.get("wind_intensity", 0.0)), 0.0, 1.0)
	var wind_mps := maxf(float(state.get("wind_speed_mps", 1.5)), 0.0)
	var near_cave := clampf(float(state.get("near_cave_factor", 0.0)), 0.0, 1.0)
	var cam_mode: StringName = state.get("camera_mode", &"orbit")
	var cam_dist := maxf(float(state.get("camera_distance", 14.0)), 0.0)
	var authoring := bool(state.get("authoring", false))

	var cam_presence := 1.0
	if cam_mode == &"perspective_orbit":
		cam_presence = lerpf(0.88, 0.56, smoothstep(14.0, 110.0, cam_dist))
	elif cam_mode != &"eye":
		cam_presence = lerpf(0.78, 0.48, smoothstep(14.0, 95.0, cam_dist))
	var master_scale := cam_presence * (AUTHORING_GAIN_SCALE if authoring else 1.0)

	var is_night := (
		preset == "outdoor_night"
		or elevation_deg <= 3.0
		or (elevation_deg <= 8.0 and (time_of_day < 5.5 or time_of_day >= 20.5))
	)
	var dusk_weight := 0.0
	if mood == "dusk" or preset == "outdoor_sunset":
		dusk_weight = 1.0
	elif elevation_deg > 2.0 and elevation_deg < 18.0:
		dusk_weight = clampf(1.0 - absf(elevation_deg - 9.0) / 8.0, 0.0, 1.0)

	var night_weight := 0.0
	if is_night:
		night_weight = 1.0
	elif elevation_deg < 10.0:
		night_weight = clampf((10.0 - elevation_deg) / 8.0, 0.0, 0.65)

	var day_weight := 0.0 if is_night else clampf((elevation_deg - 6.0) / 14.0, 0.0, 1.0)
	var wind_norm := maxf(wind_dial, clampf((wind_mps - 1.5) / 12.5, 0.0, 1.0))
	var outdoor_scale := 0.0 if is_enclosed else (1.0 - near_cave * 0.65)

	var wind_gain := (0.10 + 0.90 * pow(wind_norm, 0.85)) * outdoor_scale * master_scale
	var rain_gain := (pow(rain, 0.78) * outdoor_scale * master_scale) if rain > 0.001 else 0.0
	var storm_raw := maxf((rain - 0.35) / 0.65, rain * 0.65 + wind_norm * 0.55 - 0.35)
	if mood == "grimdark" and (rain > 0.2 or wind_norm > 0.5):
		storm_raw = maxf(storm_raw, 0.45)
	var storm_drive := clampf(storm_raw, 0.0, 1.0) if not is_enclosed else 0.0
	var storm_gain := storm_drive * outdoor_scale * master_scale

	var cold_damp := 0.20 if (mood == RenderStyle.SEASON_WINTER or preset == "arctic") else 1.0
	var realm_damp := 0.25 if (mood == "grimdark" or preset == "hell") else 1.0
	var forest_boost := 1.15 if preset == "forest" else 1.0
	var weather_quiet := (1.0 - rain * 0.75) * (1.0 - snow * 0.85) * (1.0 - storm_drive * 0.80)
	var forest_gain := (
		clampf(day_weight * cold_damp * realm_damp * weather_quiet * forest_boost, 0.0, 1.0)
		* outdoor_scale
		* master_scale
		* 0.75
	)
	var night_cold := 0.15 if (mood == RenderStyle.SEASON_WINTER or preset == "arctic") else 1.0
	var night_gain := (
		maxf(night_weight, dusk_weight * 0.35)
		* night_cold
		* (1.0 - snow * 0.85)
		* (1.0 - rain * 0.70)
		* outdoor_scale
		* master_scale
		* 0.72
	)
	var cave_gain := 0.0
	if is_cave:
		cave_gain = 0.85 * master_scale
	elif near_cave > 0.01:
		cave_gain = near_cave * 0.80 * master_scale
	var hearth_gain := (0.82 * master_scale) if (is_enclosed and has_hearth) else 0.0

	var music_mood := _resolve_music_mood(
		mood, preset, is_enclosed, has_hearth, is_night, dusk_weight, storm_drive, near_cave
	)
	return {
		"beds":
		{
			ProceduralSoundBank.ENV_WIND: clampf(wind_gain, 0.0, 1.0),
			ProceduralSoundBank.ENV_RAIN: clampf(rain_gain, 0.0, 1.0),
			ProceduralSoundBank.ENV_STORM: clampf(storm_gain, 0.0, 1.0),
			ProceduralSoundBank.ENV_FOREST_DAY: clampf(forest_gain, 0.0, 1.0),
			ProceduralSoundBank.ENV_NIGHT: clampf(night_gain, 0.0, 1.0),
			ProceduralSoundBank.ENV_CAVE: clampf(cave_gain, 0.0, 1.0),
			ProceduralSoundBank.ENV_HEARTH: clampf(hearth_gain, 0.0, 1.0),
		},
		"thunder_active": (not is_enclosed) and storm_drive >= 0.38,
		"thunder_intensity": storm_drive,
		"music_mood": music_mood,
		"camera_presence": cam_presence,
		"wind_pitch": clampf(0.88 + 0.28 * wind_norm, 0.85, 1.22),
	}


static func _resolve_music_mood(
	mood: String,
	preset: String,
	is_enclosed: bool,
	has_hearth: bool,
	is_night: bool,
	dusk_weight: float,
	storm_drive: float,
	near_cave: float
) -> StringName:
	if mood == "editing" or preset == "bright_editor":
		return &""
	if (
		storm_drive >= 0.45
		or (mood == "grimdark" and not is_enclosed)
		or preset == "swamp"
		or preset == "hell"
	):
		return ProceduralSoundBank.MOOD_STORM
	if is_enclosed:
		return ProceduralSoundBank.MOOD_DUSK if has_hearth else ProceduralSoundBank.MOOD_NIGHT
	if is_night or near_cave >= 0.65:
		return ProceduralSoundBank.MOOD_NIGHT
	if (
		dusk_weight >= 0.45
		or mood == "dusk"
		or mood == RenderStyle.SEASON_AUTUMN
		or mood == "otherworld.fey"
		or preset == "ethereal"
	):
		return ProceduralSoundBank.MOOD_DUSK
	return ProceduralSoundBank.MOOD_DAY


## Extracts spatial water & waterfall anchor candidates (`{"id", "kind", "at", "strength"}`) from
## BallisticWaterfall nodes/records, live WaterField, MapDocument.water_bodies, and WaterZone nodes.
static func collect_water_anchors(
	doc: MapDocument, map_root: Node3D, water_field: WaterField = null
) -> Array[Dictionary]:
	var anchors: Array[Dictionary] = []
	var map_xform := (
		map_root.global_transform
		if map_root != null and is_instance_valid(map_root) and map_root.is_inside_tree()
		else Transform3D.IDENTITY
	)
	var fall_positions: Array[Vector3] = []
	if map_root != null and is_instance_valid(map_root):
		var falls: Array[Node] = []
		collect_nodes_of_class(map_root, BallisticWaterfall, falls)
		for idx in falls.size():
			var wf := falls[idx] as BallisticWaterfall
			var local_pos := wf.impact_pos.lerp(wf.brink_pos, 0.25)
			var world_pos := (
				wf.global_transform * local_pos if wf.is_inside_tree() else map_xform * local_pos
			)
			var drop := maxf(wf.brink_pos.y - wf.plunge_y, 0.5)
			var strength := clampf(sqrt(wf.brink_width * drop / 8.0), 0.35, 1.0)
			(
				anchors
				. append(
					{
						"id": "bwf_node_%d" % idx,
						"kind": &"waterfall",
						"at": world_pos,
						"strength": strength,
					}
				)
			)
			fall_positions.append(world_pos)

	if doc != null:
		for rec in MapWaterIO.ballistic_waterfalls_of(doc):
			var b_arr: Array = rec.get("brink", [])
			if b_arr.size() != 3:
				continue
			var brink := Vector3(float(b_arr[0]), float(b_arr[1]), float(b_arr[2]))
			var plunge_y := float(rec.get("plunge_y", brink.y - 1.5))
			var world_pos := map_xform * Vector3(brink.x, lerpf(plunge_y, brink.y, 0.25), brink.z)
			if _near_any(world_pos, fall_positions, 2.5):
				continue
			var width := maxf(float(rec.get("brink_width", 2.0)), 0.4)
			var drop := maxf(brink.y - plunge_y, 0.5)
			(
				anchors
				. append(
					{
						"id": "bwf_rec_%d" % int(rec.get("id", anchors.size())),
						"kind": &"waterfall",
						"at": world_pos,
						"strength": clampf(sqrt(width * drop / 8.0), 0.35, 1.0),
					}
				)
			)
			fall_positions.append(world_pos)

	if water_field != null and water_field.size.x > 0 and water_field.size.y > 0:
		_collect_field_anchors(water_field, map_xform, fall_positions, anchors)
	elif doc != null and not doc.water_bodies.is_empty():
		_collect_document_water_anchors(doc, map_xform, fall_positions, anchors)

	if anchors.is_empty() and map_root != null and is_instance_valid(map_root):
		var zones: Array[Node] = []
		collect_nodes_of_class(map_root, WaterZone, zones)
		for idx in mini(zones.size(), 16):
			var z := zones[idx] as WaterZone
			var pos := z.global_position if z.is_inside_tree() else map_xform * z.position
			anchors.append({"id": "wzone_%d" % idx, "kind": &"river", "at": pos, "strength": 0.45})

	return anchors


## Selects up to `MAX_WATER_ANCHORS` (4) loudest water/waterfall anchors for the active camera
## mode (`&"orbit"`, `&"perspective_orbit"`, `&"eye"`). Pure.
static func pick_water_anchors(
	candidates: Array[Dictionary],
	camera_mode: StringName,
	eye_pos: Vector3,
	forward_axis: Vector3,
	view_m: float,
	pivot_pos: Vector3
) -> Array[Dictionary]:
	var heard: Array[Dictionary] = []
	var axis := forward_axis.normalized() if forward_axis.length_squared() > 1e-6 else Vector3.DOWN
	for item in candidates:
		var at: Vector3 = item["at"]
		var kind: StringName = item.get("kind", &"river")
		var strength := clampf(float(item.get("strength", 0.6)), 0.0, 1.0)
		var atten := 0.0
		if camera_mode == &"eye":
			var dist := eye_pos.distance_to(at)
			var full := EYE_FALL_FULL_M if kind == &"waterfall" else EYE_RIVER_FULL_M
			var reach := EYE_FALL_REACH_M if kind == &"waterfall" else EYE_RIVER_REACH_M
			atten = 1.0 - smoothstep(full, reach, dist)
		elif camera_mode == &"perspective_orbit":
			# Use horizontal XZ distance so elevated waterfalls/rivers centered in the tabletop
			# view are never silenced by CameraHolder standing at y = 0.
			var dist_pivot := Vector2(pivot_pos.x, pivot_pos.z).distance_to(Vector2(at.x, at.z))
			var radius_mult := 1.35 if kind == &"waterfall" else 1.0
			var full := maxf(ORBIT_FULL_SHARE * view_m, ORBIT_FULL_MIN_M) * radius_mult
			var reach := maxf(ORBIT_REACH_SHARE * view_m, ORBIT_REACH_MIN_M) * radius_mult
			var zoom_damp := lerpf(1.0, 0.55, smoothstep(24.0, 110.0, view_m))
			atten = (1.0 - smoothstep(full, reach, dist_pivot)) * zoom_damp
		else:
			if not is_finite(view_m):
				atten = 1.0
			else:
				var off := at - eye_pos
				var aside := (off - axis * off.dot(axis)).length()
				var radius_mult := 1.25 if kind == &"waterfall" else 1.0
				var full := maxf(ORBIT_FULL_SHARE * view_m, ORBIT_FULL_MIN_M) * radius_mult
				var reach := maxf(ORBIT_REACH_SHARE * view_m, ORBIT_REACH_MIN_M) * radius_mult
				var zoom_damp := lerpf(1.0, 0.50, smoothstep(24.0, 95.0, view_m))
				atten = (1.0 - smoothstep(full, reach, aside)) * zoom_damp
		var gain := strength * atten
		if gain > SILENT_GAIN:
			heard.append({"id": str(item["id"]), "kind": kind, "at": at, "gain": gain})
	var order: Array = range(heard.size())
	order.sort_custom(
		func(a: int, b: int) -> bool:
			var ga: float = heard[a]["gain"]
			var gb: float = heard[b]["gain"]
			return (ga > gb) if not is_equal_approx(ga, gb) else (a < b)
	)
	var out: Array[Dictionary] = []
	for k in mini(MAX_WATER_ANCHORS, order.size()):
		out.append(heard[order[k]])
	return out


## Classifies a ground surface / crossing / wading state into one of the four EyeView footstep
## sounds (`footstep_water`, `footstep_wood`, `footstep_stone`, `footstep_grass`). Pure.
static func classify_surface_sound(
	surface_id: String, in_water: bool = false, on_wood: bool = false, on_stone: bool = false
) -> StringName:
	if in_water:
		return ProceduralSoundBank.FOOTSTEP_WATER
	if on_wood:
		return ProceduralSoundBank.FOOTSTEP_WOOD
	if on_stone:
		return ProceduralSoundBank.FOOTSTEP_STONE
	var lowered := surface_id.to_lower()
	for kw in ["wood", "plank", "board", "timber", "deck"]:
		if lowered.contains(kw):
			return ProceduralSoundBank.FOOTSTEP_WOOD
	for kw in [
		"stone",
		"rock",
		"cobble",
		"flagstone",
		"brick",
		"slate",
		"gravel",
		"cliff",
		"pave",
		"tile",
		"masonry",
	]:
		if lowered.contains(kw):
			return ProceduralSoundBank.FOOTSTEP_STONE
	return ProceduralSoundBank.FOOTSTEP_GRASS


## Resolves the EyeView footstep sound at world XZ `foot_xz` and height `foot_y` from live
## WaterField, MapDocument (crossings, rooms, caves, painted surfaces, base surface), and
## optional physics water surface check. Pure when `space` is null.
static func sample_footstep_surface(
	foot_xz: Vector2,
	foot_y: float,
	doc: MapDocument,
	water_field: WaterField = null,
	space: PhysicsDirectSpaceState3D = null
) -> StringName:
	if doc != null:
		for crossing in doc.crossings:
			if _point_on_crossing(foot_xz, crossing):
				if crossing.kind == Crossing.Kind.PLANK:
					return ProceduralSoundBank.FOOTSTEP_WOOD
				if crossing.kind == Crossing.Kind.STONES or crossing.kind == Crossing.Kind.ARCH:
					return ProceduralSoundBank.FOOTSTEP_STONE
				if crossing.kind == Crossing.Kind.FORD:
					return ProceduralSoundBank.FOOTSTEP_WATER
	if _is_wading_water(foot_xz, foot_y, doc, water_field, space):
		return ProceduralSoundBank.FOOTSTEP_WATER
	var surface_name := ""
	var on_stone := false
	if doc != null:
		surface_name = _dominant_surface_at(doc, foot_xz)
		if surface_name.is_empty():
			surface_name = doc.base_surface
		if doc.rooms != null or near_cave_factor(doc, foot_xz) >= 0.75:
			on_stone = true
	if on_stone and classify_surface_sound(surface_name) == ProceduralSoundBank.FOOTSTEP_WOOD:
		return ProceduralSoundBank.FOOTSTEP_WOOD
	return classify_surface_sound(surface_name, false, false, on_stone)


## Maps a `BoardTokenAnimationTree.state_requested` state name to its procedural one-shot SFX ID,
## or `&""` for silent states (`battlewait01`). Pure.
static func sfx_for_token_state(state_name: StringName) -> StringName:
	match state_name:
		&"damage01":
			return ProceduralSoundBank.TOKEN_DAMAGE
		&"down01", &"down01_start":
			return ProceduralSoundBank.TOKEN_DOWN
		&"emote01":
			return ProceduralSoundBank.TOKEN_EMOTE
		_:
			return &""


## Keeps existing water slot assignments stable across camera repicks (FireClusters.keep_slots).
static func assign_water_slots(
	current_ids: Array[String], picked: Array[Dictionary]
) -> PackedInt32Array:
	var slots := PackedInt32Array()
	slots.resize(current_ids.size())
	slots.fill(-1)
	var claimed := {}
	for slot in current_ids.size():
		if current_ids[slot].is_empty():
			continue
		for k in picked.size():
			if not claimed.has(k) and str(picked[k]["id"]) == current_ids[slot]:
				slots[slot] = k
				claimed[k] = true
				break
	for k in picked.size():
		if claimed.has(k):
			continue
		for slot in current_ids.size():
			if slots[slot] < 0:
				slots[slot] = k
				claimed[k] = true
				break
	return slots


## Proximity factor (0..1) of world XZ `xz` to any authored cave mouth on `doc`. Pure.
static func near_cave_factor(doc: MapDocument, xz: Vector2) -> float:
	if doc == null or doc.caves.is_empty():
		return 0.0
	var best := 0.0
	for cave in doc.caves:
		var c: Variant = cave.get("center", Vector2.ZERO)
		var center := Vector2.ZERO
		if c is Vector2:
			center = c
		elif c is Array and (c as Array).size() >= 2:
			center = Vector2(float(c[0]), float(c[1]))
		var radius := maxf(float(cave.get("width", 4.0)), float(cave.get("depth", 4.0))) * 0.75
		best = maxf(best, 1.0 - smoothstep(radius * 0.5, radius * 2.2, xz.distance_to(center)))
	return best


## True when `doc` carries an authored hearth light source. Pure.
static func doc_has_hearth(doc: MapDocument) -> bool:
	if doc == null:
		return false
	for light in doc.lights:
		if str(light.get("kind", "")).to_lower() == "hearth":
			return true
	return false


## Recursively collects all descendants matching `cls` under `root`.
static func collect_nodes_of_class(root: Node, cls: Variant, into: Array[Node]) -> void:
	if root == null or not is_instance_valid(root):
		return
	if is_instance_of(root, cls):
		into.append(root)
	for child in root.get_children():
		collect_nodes_of_class(child, cls, into)


static func _collect_field_anchors(
	field: WaterField,
	map_xform: Transform3D,
	fall_positions: Array[Vector3],
	anchors: Array[Dictionary]
) -> void:
	var nx := field.size.x
	var nz := field.size.y
	var stride := maxi(1, int(ceilf(float(maxi(nx, nz)) / 128.0)))
	var fall_cells := {}
	var river_cells := {}
	for z in range(0, nz, stride):
		for x in range(0, nx, stride):
			var idx := z * nx + x
			if idx >= field.depth.size() or field.depth[idx] <= 0.03:
				continue
			var wx := field.origin.x + float(x) * field.step.x
			var wz := field.origin.y + float(z) * field.step.y
			var wy := field.w[idx] if idx < field.w.size() else 0.0
			var world_pos := map_xform * Vector3(wx, wy, wz)
			var steep_v := field.steep[idx] if idx < field.steep.size() else 0.0
			var energy_v := field.energy[idx] if idx < field.energy.size() else 0.0
			var cell := Vector2i(
				int(floor(wx / WATER_ANCHOR_SPACING_M)), int(floor(wz / WATER_ANCHOR_SPACING_M))
			)
			if steep_v >= 0.35 or energy_v >= 0.65:
				if not _near_any(world_pos, fall_positions, 2.5):
					var strength := clampf(maxf(steep_v, energy_v), 0.45, 1.0)
					if not fall_cells.has(cell) or strength > float(fall_cells[cell]["strength"]):
						fall_cells[cell] = {
							"id": "wf_fall_%d_%d" % [cell.x, cell.y],
							"kind": &"waterfall",
							"at": world_pos,
							"strength": strength,
						}
			elif idx < field.flow_u.size() and field.flow_u[idx] > WaterField.NO_FLOW_U * 0.5:
				var strength := clampf(0.45 + 0.45 * energy_v, 0.40, 0.90)
				if not river_cells.has(cell) or strength > float(river_cells[cell]["strength"]):
					river_cells[cell] = {
						"id": "wf_river_%d_%d" % [cell.x, cell.y],
						"kind": &"river",
						"at": world_pos,
						"strength": strength,
					}
	for cell in fall_cells:
		anchors.append(fall_cells[cell])
	for cell in river_cells:
		anchors.append(river_cells[cell])


static func _collect_document_water_anchors(
	doc: MapDocument,
	map_xform: Transform3D,
	fall_positions: Array[Vector3],
	anchors: Array[Dictionary]
) -> void:
	# 1. Stepped waterfalls between joined river reaches (WaterFalls.drops).
	for drop in WaterFalls.drops(doc.water_bodies):
		var lip: Vector2 = drop["lip"]
		var top_y := float(drop["top"])
		var bot_y := float(drop["bottom"])
		var world_pos := map_xform * Vector3(lip.x, lerpf(bot_y, top_y, 0.3), lip.y)
		if _near_any(world_pos, fall_positions, 2.5):
			continue
		var drop_m := maxf(top_y - bot_y, 0.5)
		var width_m := maxf(float(drop.get("half_width", 1.5)) * 2.0, 0.6)
		(
			anchors
			. append(
				{
					"id": "doc_fall_%d_%d" % [int(drop["upper_index"]), int(drop["lower_index"])],
					"kind": &"waterfall",
					"at": world_pos,
					"strength": clampf(sqrt(width_m * drop_m / 8.0), 0.40, 1.0),
				}
			)
		)
		fall_positions.append(world_pos)

	# 2. Flowing river segments along control polylines.
	for body in doc.water_bodies:
		if not body.is_river() or body.points.size() < 2:
			continue
		var accum := WATER_ANCHOR_SPACING_M
		var seg_idx := 0
		for i in range(body.points.size() - 1):
			var a := body.points[i]
			var b := body.points[i + 1]
			var seg_len := a.distance_to(b)
			if seg_len < 0.01:
				continue
			var hw := body.half_widths[i] if i < body.half_widths.size() else 1.5
			var strength := clampf(
				0.38 + 0.22 * clampf(hw / 3.0, 0.0, 1.0) + 0.25 * clampf(body.speed, 0.0, 1.5),
				0.35,
				0.92
			)
			var d := 0.0
			while d < seg_len:
				if accum >= WATER_ANCHOR_SPACING_M:
					var p := a.lerp(b, d / seg_len)
					var world_pos := map_xform * Vector3(p.x, body.level_m, p.y)
					if not _near_any(world_pos, fall_positions, 3.0):
						(
							anchors
							. append(
								{
									"id": "doc_river_%d_%d" % [body.id, seg_idx],
									"kind": &"river",
									"at": world_pos,
									"strength": strength,
								}
							)
						)
						seg_idx += 1
					accum = 0.0
				var step := minf(WATER_ANCHOR_SPACING_M - accum, seg_len - d)
				d += maxf(step, 0.25)
				accum += step


static func _near_any(pos: Vector3, existing: Array[Vector3], radius: float) -> bool:
	var r2 := radius * radius
	for other in existing:
		if pos.distance_squared_to(other) <= r2:
			return true
	return false


static func _point_on_crossing(xz: Vector2, crossing: Crossing) -> bool:
	var ab := crossing.end - crossing.start
	var len_sq := ab.length_squared()
	if len_sq <= 1e-6:
		return false
	var t := clampf((xz - crossing.start).dot(ab) / len_sq, 0.0, 1.0)
	var closest := crossing.start + ab * t
	return xz.distance_to(closest) <= maxf(crossing.width_m * 0.55, 0.6)


static func _is_wading_water(
	foot_xz: Vector2,
	foot_y: float,
	doc: MapDocument,
	water_field: WaterField,
	space: PhysicsDirectSpaceState3D
) -> bool:
	if water_field != null and water_field.size.x > 0 and water_field.size.y > 0:
		var sx := roundi((foot_xz.x - water_field.origin.x) / maxf(water_field.step.x, 0.001))
		var sz := roundi((foot_xz.y - water_field.origin.y) / maxf(water_field.step.y, 0.001))
		if sx >= 0 and sz >= 0 and sx < water_field.size.x and sz < water_field.size.y:
			var idx := sz * water_field.size.x + sx
			if idx < water_field.depth.size() and water_field.depth[idx] > 0.03:
				return true
	if doc != null:
		var sample := doc.world_to_sample(foot_xz).round()
		var sx := int(sample.x)
		var sz := int(sample.y)
		if sx >= 0 and sz >= 0 and sx < doc.samples_x() and sz < doc.samples_z():
			var idx := doc.sample_index(sx, sz)
			if doc.pond_mask.size() == doc.sample_count() and doc.pond_mask[idx] > 0:
				return true
		for body in doc.water_bodies:
			if (
				body.is_river()
				and _near_river_body(foot_xz, body)
				and body.level_m >= foot_y - 0.15
			):
				return true
	if space != null:
		var hit := WaterSurface.water_below(
			space, Vector3(foot_xz.x, foot_y, foot_xz.y), foot_y + WaterSurface.CAST_CLEARANCE_M
		)
		if not hit.is_empty() and float(hit["y"]) >= foot_y - 0.15:
			return true
	return false


static func _near_river_body(xz: Vector2, body: WaterBody) -> bool:
	for i in range(body.points.size() - 1):
		var a := body.points[i]
		var b := body.points[i + 1]
		var ab := b - a
		var len_sq := ab.length_squared()
		if len_sq <= 1e-6:
			continue
		var t := clampf((xz - a).dot(ab) / len_sq, 0.0, 1.0)
		var hw := body.half_widths[i] if i < body.half_widths.size() else 1.5
		if xz.distance_to(a + ab * t) <= hw:
			return true
	return false


static func _dominant_surface_at(doc: MapDocument, foot_xz: Vector2) -> String:
	if not doc.has_surface_entries():
		return ""
	var sample := doc.world_to_sample(foot_xz).round()
	var sx := int(sample.x)
	var sz := int(sample.y)
	if sx < 0 or sz < 0 or sx >= doc.samples_x() or sz >= doc.samples_z():
		return ""
	var idx := doc.sample_index(sx, sz)
	var count := doc.sample_count()
	var weight_off := count * MapDocument.SURFACE_CHANNELS + idx * MapDocument.SURFACE_CHANNELS
	var index_off := idx * MapDocument.SURFACE_CHANNELS
	if doc.surface_weights[weight_off] < 96:
		return ""
	var slot := doc.surface_weights[index_off]
	return doc.surface_ids[slot] if (slot >= 0 and slot < doc.surface_ids.size()) else ""
