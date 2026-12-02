class_name PainterLife
extends Node3D

## Life in the painted air (card look-atmosphere, life round 1; board item 115): motes that catch
## the sun and a morning mist lying on the water, drawn only under Painted in the table view.
## LevelEnvironmentManager makes one beside the WorldEnvironment on the first Painted draw
## (loaded by path, like the PainterScene), places it over the map at each fit (place()) and
## draws the hour's amounts at each take (draw()); outside Painted it hides the node.
##
## Motes. Billboards (one MultiMesh, painter_mote.gdshader, MOTE_DENSITY per square metre) a little
## above the ground over the map, soft discs of mixed size; every one is lit by the
## sun alone (the light() pass takes the shadowed attenuation), so it shows only where it catches
## the sun, fades in the shade and takes the hour's sun colour. Each drifts down the wind (the
## global wind_dir: its sway scale and the player's motion scale set how far) over a life of
## several seconds, fading in and out, and a slow large noise gathers the shown ones into patches,
## so the air never holds an even field. The sheet's mote-amount is the share of them that show.
##
## Mist. Broad flat ribbons (painter_mist.gdshader) a little above the water, placed where a
## WaterZone's slab covers ground no higher than its surface (water_boxes()). Mixed toward the
## hour's air colour lifted almost to white with a trace of its hue, the ribbon's shape as its
## alpha, so it lies as a soft pale body lighter than the water, never a grey film (life round 4:
## added light only read as a faint wash; round 5: the ribbons lay above the drawn water and drew
## after it, but a cream mix over the light blue pond and a thin alpha profile hid them). The
## sheet's mist-amount sets its opacity while the sun stands east of noon and dusk-mist-amount after.
##
## Both draw nothing under a perspective camera (the eye view). Motion runs on [member clock],
## advanced each frame or pinned by a render job's film (clock_override).

const MOTE_SHADER := "res://painter/shaders/painter_mote.gdshader"
const MIST_SHADER := "res://painter/shaders/painter_mist.gdshader"
const NODE_NAME := "PainterLife"
## Motes per square metre of the map, and the fewest and most laid. Life round 3: a fixed 360
## over an 88 m map left one or two in the home view (about 400 m2 of ground); the probe's 0.12
## per m2, all shown, read as "a bit intense" (owner, 2026-12-01). 0.13 thinned by the sheet's
## share and the patches shows about half the probe's.
const MOTE_DENSITY := 0.13
const MOTE_MIN := 200
const MOTE_MAX := 6000
## A mote's height band above the ground, metres.
const MOTE_LOW := 0.2
const MOTE_HIGH := 2.2
## The most mist ribbons, their least spacing and their height over the water, metres.
const MIST_MAX := 18
const MIST_SPACING := 3.0
const MIST_HEIGHT := 0.3
## The ray grid that looks for water, cells per side.
const WATER_GRID := 26
## How far the mist's OKLCH lightness is lifted from the air's toward white, its least and most
## chroma (round 5: the morning haze's own chroma mixed a cream that barely lifted the pond), and
## the most of it the sheet can ask for (an opacity since life round 4).
const MIST_LIFT := 0.8
const MIST_MIN_CHROMA := 0.025
const MIST_MAX_CHROMA := 0.035
const MIST_MAX_AMOUNT := 0.8
## The clock wraps here (seconds), so the shaders' float time keeps its precision.
const CLOCK_WRAP := 3600.0
## Physics frames to wait before the rays (bodies added this frame are not in the space yet), and
## how long (frames) and how often a placing that found little ground waits and tries again.
const SETTLE_FRAMES := 2
const RETRY_FRAMES := 30
const RETRIES := 20
## How far a mote's drift and bob may carry it past the map's bounds (the cull margin), metres.
const DRIFT_MARGIN := 8.0

## Life on (the default) or off: a debug switch for side-by-side looks (render jobs).
static var enabled := true
## A render job's film pins the clock here, seconds; below 0 the node keeps its own.
static var clock_override := -1.0

## The motion clock, seconds (wraps at CLOCK_WRAP).
var clock := 0.0
## The amounts the last draw() took (the share of motes shown, the mist's strength).
var mote_amount := 0.0
var mist_amount := 0.0
## The map's world bounds and ground range (lowest, highest) the last place() took.
var bounds := AABB()
var ground := Vector2.ZERO
## How many grid cells the last placing found water in, and how many ribbons it laid.
var water_cells := 0
var ribbons := 0

var _motes: MultiMeshInstance3D = null
var _mist: MultiMeshInstance3D = null
var _mote_material := ShaderMaterial.new()
var _mist_material := ShaderMaterial.new()
var _wait := 0
var _tries := 0


func _init() -> void:
	name = NODE_NAME
	top_level = true
	_mote_material.shader = load(MOTE_SHADER)
	_mist_material.shader = load(MIST_SHADER)
	# After the painted water (blend_mix), so the added light lies over it wherever it sorts.
	_mist_material.render_priority = 1
	set_physics_process(false)


func _process(delta: float) -> void:
	clock = clock_override if clock_override >= 0.0 else fmod(clock + delta, CLOCK_WRAP)
	_mote_material.set_shader_parameter(&"clock", clock)
	_mist_material.set_shader_parameter(&"clock", clock)


func _physics_process(_delta: float) -> void:
	_wait -= 1
	if _wait > 0:
		return
	set_physics_process(false)
	if not _place_now() and _tries < RETRIES:
		_tries += 1
		_wait = RETRY_FRAMES
		set_physics_process(true)


## Places the motes and the mist over the map's world [param map_bounds] with its ground
## [param span] (lowest, highest), SETTLE_FRAMES physics frames later (the rays need the map's
## bodies in the space). Nothing when both are as last placed.
func place(map_bounds: AABB, span: Vector2) -> void:
	if map_bounds.is_equal_approx(bounds) and span.is_equal_approx(ground) and _motes != null:
		return
	bounds = map_bounds
	ground = span
	_tries = 0
	_wait = SETTLE_FRAMES
	set_physics_process(true)


## Draws the hour's life in [param mood] of sheet [param sheet_id] for a sun [param elevation]
## degrees up, [param morning] while it stands east of noon: the sheet's amounts (life_amounts()),
## the mist in the hour's air (mist_color()). Hidden when neither shows or life is switched off.
func draw(sheet_id: String, mood: String, elevation: float, morning: bool) -> void:
	var sheet: Dictionary = PainterSheet.load_sheet(sheet_id)
	var amounts := life_amounts(sheet, mood, elevation, morning) if enabled else Vector2.ZERO
	mote_amount = amounts.x
	mist_amount = amounts.y
	_mote_material.set_shader_parameter(&"amount", mote_amount)
	_mist_material.set_shader_parameter(&"amount", mist_amount)
	if sheet.has(mood):
		_mist_material.set_shader_parameter(&"mist_color", mist_color(sheet, mood, elevation))
	visible = mote_amount > 0.0 or mist_amount > 0.0


## Vector2(the share of motes shown, the mist's strength) for [param mood] of [param sheet] at a
## sun [param elevation] degrees up: the sheet's mote-amount (0 to 1) and, by [param morning], its
## mist-amount or dusk-mist-amount (0 to MIST_MAX_AMOUNT). Zero for a mood the sheet lacks. Pure.
static func life_amounts(
	sheet: Dictionary, mood: String, elevation: float, morning: bool
) -> Vector2:
	if not sheet.has(mood):
		return Vector2.ZERO
	var motes := PainterSheet.number(sheet, mood, "mote-amount", elevation)
	var key := "mist-amount" if morning else "dusk-mist-amount"
	var mist := PainterSheet.number(sheet, mood, key, elevation)
	return Vector2(clampf(motes, 0.0, 1.0), clampf(mist, 0.0, MIST_MAX_AMOUNT))


## The mist's colour: the sheet's haze (the hour's far air, cool where the valley-air is warm; a
## cream valley-air mixed over blue water read as a faint wash, life round 4) lifted MIST_LIFT of
## the way to white
## in lightness, its chroma held between MIST_MIN_CHROMA and MIST_MAX_CHROMA, so the mist is a
## pale light with the hour's hue, never a grey and never a cream. Pure.
static func mist_color(sheet: Dictionary, mood: String, elevation: float) -> Color:
	var lch := PainterSheet.tone_lch(sheet, mood, "haze", elevation)
	var lift := lerpf(lch.x, 1.0, MIST_LIFT)
	var chroma := clampf(lch.y, MIST_MIN_CHROMA, MIST_MAX_CHROMA)
	return PainterSheet.color_of_lch(Vector3(lift, chroma, lch.z))


# Lays the motes and the ribbons; false when most rays found no ground (the map not in yet).
func _place_now() -> bool:
	if not is_inside_tree() or bounds.size.x <= 0.0 or bounds.size.z <= 0.0:
		return true
	var space := get_world_3d().direct_space_state
	var rng := RandomNumberGenerator.new()
	rng.seed = 115
	var top := maxf(bounds.end.y, ground.y) + 50.0
	var bottom := minf(bounds.position.y, ground.x) - 50.0
	var motes := MultiMesh.new()
	motes.transform_format = MultiMesh.TRANSFORM_3D
	motes.use_custom_data = true
	motes.mesh = QuadMesh.new()
	var count := mote_count(bounds)
	motes.instance_count = count
	var hits := 0
	for i in count:
		var x := rng.randf_range(bounds.position.x, bounds.end.x)
		var z := rng.randf_range(bounds.position.z, bounds.end.z)
		var y := _ray_y(space, x, z, top, bottom)
		if is_nan(y):
			y = lerpf(ground.x, ground.y, 0.5)
		else:
			hits += 1
		y += rng.randf_range(MOTE_LOW, MOTE_HIGH)
		motes.set_instance_transform(i, Transform3D(Basis.IDENTITY, Vector3(x, y, z)))
		# Phase, life length, size and the rank the sheet's amount shows up to.
		var rank := (float(i) + 0.5) / float(count)
		motes.set_instance_custom_data(i, Color(rng.randf(), rng.randf(), rng.randf(), rank))
	_motes = _put(_motes, motes, _mote_material)
	_mist = _put(_mist, _ribbons(space, rng, top, bottom), _mist_material)
	return hits * 2 >= count


## How many motes a map of world [param map_bounds] holds: MOTE_DENSITY per square metre of its
## ground, within MOTE_MIN and MOTE_MAX. Pure.
static func mote_count(map_bounds: AABB) -> int:
	var area := maxf(map_bounds.size.x, 0.0) * maxf(map_bounds.size.z, 0.0)
	return clampi(roundi(area * MOTE_DENSITY), MOTE_MIN, MOTE_MAX)


## The water's surfaces under [param root]: one world box per slab of each WaterZone, its top
## the water's surface (WaterZone hangs its slabs SURFACE_MARGIN above it). Read from the zones
## themselves: a zone is on no collision layer (it only watches tokens), so no ray finds it.
static func water_boxes(root: Node) -> Array[AABB]:
	var out: Array[AABB] = []
	if root == null:
		return out
	for zone in root.find_children("*", "Area3D", true, false):
		if not zone is WaterZone:
			continue
		for shape in zone.find_children("*", "CollisionShape3D", false, false):
			var box := (shape as CollisionShape3D).shape as BoxShape3D
			if box == null:
				continue
			var local := AABB(-box.size * 0.5, box.size)
			var world: AABB = (shape as CollisionShape3D).global_transform * local
			world.size.y -= WaterZone.SURFACE_MARGIN
			out.append(world)
	return out


# The mist ribbons over the water the grid finds (a cell inside a zone's slab whose ground lies
# no higher than the water's surface), MIST_SPACING apart.
func _ribbons(
	space: PhysicsDirectSpaceState3D, rng: RandomNumberGenerator, top: float, bottom: float
) -> MultiMesh:
	var boxes := water_boxes(get_tree().root if is_inside_tree() else null)
	var found: Array[Vector3] = []
	var rows := WATER_GRID if not boxes.is_empty() else 0
	for iz in rows:
		for ix in WATER_GRID:
			var x := lerpf(bounds.position.x, bounds.end.x, (float(ix) + 0.5) / WATER_GRID)
			var z := lerpf(bounds.position.z, bounds.end.z, (float(iz) + 0.5) / WATER_GRID)
			var surface := NAN
			for box in boxes:
				if x >= box.position.x and x <= box.end.x and z >= box.position.z and z <= box.end.z:
					surface = box.end.y if is_nan(surface) else maxf(surface, box.end.y)
			if is_nan(surface):
				continue
			# A spanning water plane (terrain-paint) also covers dry banks standing above it.
			var floor_y := _ray_y(space, x, z, top, bottom)
			if is_nan(floor_y) or floor_y <= surface + 0.02:
				found.append(Vector3(x, surface, z))
	water_cells = found.size()
	for i in range(found.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var swap := found[i]
		found[i] = found[j]
		found[j] = swap
	var picks: Array[Vector3] = []
	for p in found:
		if picks.size() >= MIST_MAX:
			break
		var apart := picks.all(
			func(q: Vector3) -> bool: return Vector2(q.x - p.x, q.z - p.z).length() >= MIST_SPACING
		)
		if apart:
			picks.append(p)
	ribbons = picks.size()
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	var plane := PlaneMesh.new()
	plane.size = Vector2.ONE
	mm.mesh = plane
	mm.instance_count = picks.size()
	for i in picks.size():
		var basis := Basis(Vector3.UP, rng.randf_range(-0.4, 0.4)).scaled(
			Vector3(rng.randf_range(7.0, 11.0), 1.0, rng.randf_range(2.8, 4.2))
		)
		mm.set_instance_transform(i, Transform3D(basis, picks[i] + Vector3.UP * MIST_HEIGHT))
		mm.set_instance_custom_data(i, Color(rng.randf(), rng.randf(), 0.0, 0.0))
	return mm


# The height a straight-down ray at (x, z) first meets the ground (layer 1); NAN for none.
static func _ray_y(
	space: PhysicsDirectSpaceState3D, x: float, z: float, top: float, bottom: float
) -> float:
	var query := PhysicsRayQueryParameters3D.create(Vector3(x, top, z), Vector3(x, bottom, z), 1)
	var hit := space.intersect_ray(query)
	if hit.is_empty():
		return NAN
	return Vector3(hit["position"]).y


func _put(
	node: MultiMeshInstance3D, mm: MultiMesh, material: ShaderMaterial
) -> MultiMeshInstance3D:
	if node == null:
		node = MultiMeshInstance3D.new()
		node.material_override = material
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.extra_cull_margin = DRIFT_MARGIN
		add_child(node)
	node.multimesh = mm
	return node
