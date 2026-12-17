class_name PainterLife
extends Node3D

## Life in the painted air: motes that catch the sun and a morning mist lying on the water, drawn
## only under Painted in the table view.
## LevelEnvironmentManager makes one beside the WorldEnvironment on the first Painted draw
## (loaded by path, like the PainterScene), places it over the map at each fit (place()) and
## draws the hour's amounts at each take (draw()); outside Painted it hides the node.
##
## Motes. Billboards (one MultiMesh, painter_mote.gdshader, MOTE_DENSITY per square meter) a little
## above the ground over the map, soft discs of mixed size; every one is lit by the
## sun alone (the light() pass takes the shadowed attenuation), so it shows only where it catches
## the sun, fades in the shade and takes the hour's sun color times the sheet's `mote` role (a warm
## gold dust by day, a realm's sparks or glow). Each drifts down the wind (the
## global wind_dir: its sway scale and the player's motion scale set how far) over a life of
## several seconds, fading in and out, and a slow large noise gathers the shown ones into patches,
## so the air never holds an even field. The sheet's mote-amount is the share of them that show,
## its mote-size a factor on their size (a realm's few large soft glows).
##
## Mist. The probe's ribbons exactly (tools/render_jobs/probes/atmo.gd "life"): MIST_MAX broad
## flat ribbons over the lowest ground samples of the map (a MIST_GRID ray grid over the map's own
## bounds, mist_grid(), its MIST_LOWS lowest hits, the probe's own random draws), PROBE_HEIGHT over
## whatever a downward ray first meets, in the hour's haze lifted toward a warm cream
## (mist_color(), painter_mist_probe.gdshader), raised EDGE_RISE and feathered onto the banks
## (EDGE_FEATHER). They draw after the water (MIST_PRIORITY). The sheet's mist-amount sets their
## opacity while the sun stands east of noon, dusk-mist-amount after, so the mist fades with the
## hour.
##
## Both draw nothing under a perspective camera (the eye view). Motion runs on [member clock],
## advanced each frame or pinned by a render job's film (clock_override).

const MOTE_SHADER := "res://painter/shaders/painter_mote.gdshader"
const MIST_SHADER := "res://painter/shaders/painter_mist_probe.gdshader"
const NODE_NAME := "PainterLife"
## Motes per square meter of the map, and the fewest and most laid. A fixed 360 over an 88 m map
## leaves one or two in the home view (about 400 m2 of ground); the probe's 0.12 per m2, all
## shown, reads as a bit intense. 0.13 thinned by the sheet's share and the patches shows about
## half the probe's.
const MOTE_DENSITY := 0.13
const MOTE_MIN := 200
const MOTE_MAX := 6000
## A mote's height band above the ground, meters.
const MOTE_LOW := 0.2
const MOTE_HIGH := 2.2
## The mote shader's own smallest and largest disc, meters; the sheet's mote-size scales both.
const MOTE_SMALL := 0.11
const MOTE_LARGE := 0.28
## The probe's mist: the most ribbons, the ray grid over the map (cells per side), how many of its
## lowest hits the ribbons spread over, their height over a ray's first hit (meters) and the
## ray's reach above and below the low sample.
const MIST_MAX := 18
const MIST_GRID := 28
const MIST_LOWS := 40
## The probe's random seed, the motes it draws before the ribbons (PROBE_MOTE_DRAWS draws each,
## skipped here so the ribbons' draws are the probe's) and its cull margin.
const MIST_SEED := 7
const PROBE_MOTES := 900
const PROBE_MOTE_DRAWS := 7
const MIST_CULL_MARGIN := 200.0
## The probe's own ribbon height over the first hit, meters.
const PROBE_HEIGHT := 0.35
const MIST_RAY_UP := 4.0
const MIST_RAY_DOWN := 0.5
## How far the mist's color is mixed from the hour's haze toward white (the probe's 0.55), the
## opacity per unit of the sheet's amount (the probe's 0.5 at the morning's 0.64), and the most of
## the amount the sheet can ask for.
const MIST_LIFT := 0.55
const MIST_OPACITY := 0.5 / 0.64
const MIST_MAX_AMOUNT := 0.8
## The lifted haze is taken MIST_WARM of the way on to a cream white (the haze alone casts a faint
## lilac at 7:00), so the mist stays luminous and warm and never leans lilac or gray.
const MIST_CREAM := Color(1.0, 0.97, 0.86)
const MIST_WARM := 0.6
## The ribbons' edge on the banks (feathered onto the bank): EDGE_RISE meters higher, faded out
## over EDGE_FEATHER meters of depth as the ground behind them comes up to meet them, so the mist
## spills a meter or three onto the banks and thins where they rise. Flat and unfeathered, the
## bank would cut each ribbon in a hard line.
const EDGE_RISE := 0.5
const EDGE_FEATHER := 1.4
## The mist's render priority: after the water (priority 0). The water is drawn per 32-cell tile,
## each its own transparent instance sorted against the one ribbon MultiMesh, so at priority 0 every
## tile nearer the camera than the ribbons' center would draw over them and cut the mist in a
## straight line at the tile's seam.
const MIST_PRIORITY := 1
## The clock wraps here (seconds), so the shaders' float time keeps its precision.
const CLOCK_WRAP := 3600.0
## Physics frames to wait before the rays (bodies added this frame are not in the space yet), and
## how long (frames) and how often a placing that found little ground waits and tries again.
const SETTLE_FRAMES := 2
const RETRY_FRAMES := 30
const RETRIES := 20
## How far a mote's drift and bob may carry it past the map's bounds (the cull margin), meters.
const DRIFT_MARGIN := 8.0

## Test seam: a render job's film and tests pin the clock here, seconds; below 0 (the game) the
## node keeps its own.
static var clock_override := -1.0

## The motion clock, seconds (wraps at CLOCK_WRAP).
var clock := 0.0
## The amounts the last draw() took (the share of motes shown, the mist's strength).
var mote_amount := 0.0
var mist_amount := 0.0
## The map's world bounds and ground range (lowest, highest) the last place() took.
var bounds := AABB()
var ground := Vector2.ZERO
## How many low ground samples the last placing spread the mist over, how many ribbons it laid and
## where (each ribbon's world center; a headless MultiMesh keeps no transforms to read back).
var water_cells := 0
var ribbons := 0
var mist_origins := PackedVector3Array()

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
	_mist_material.render_priority = MIST_PRIORITY
	_mist_material.set_shader_parameter(&"rise", EDGE_RISE)
	_mist_material.set_shader_parameter(&"feather", EDGE_FEATHER)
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
	_replace()


## Draws the hour's life in [param mood] of sheet [param sheet_id] for a sun [param elevation]
## degrees up, [param morning] while it stands east of noon: the sheet's amounts (life_amounts()),
## the mist in the hour's air (mist_color()). Hidden when neither shows.
func draw(sheet_id: String, mood: String, elevation: float, morning: bool) -> void:
	var sheet: Dictionary = PainterSheet.load_sheet(sheet_id)
	var amounts := life_amounts(sheet, mood, elevation, morning)
	mote_amount = amounts.x
	mist_amount = amounts.y
	_mote_material.set_shader_parameter(&"amount", mote_amount)
	visible = mote_amount > 0.0 or mist_amount > 0.0
	if sheet.has(mood):
		_mist_material.set_shader_parameter(&"mist_color", mist_color(sheet, mood, elevation))
		_mote_material.set_shader_parameter(
			&"tint", PainterSheet.tone(sheet, mood, "mote", elevation)
		)
		var size := maxf(PainterSheet.number(sheet, mood, "mote-size", elevation), 0.0)
		_mote_material.set_shader_parameter(&"small", MOTE_SMALL * size)
		_mote_material.set_shader_parameter(&"large", MOTE_LARGE * size)
	_mist_material.set_shader_parameter(&"amount", mist_amount * MIST_OPACITY)
	if _mist != null:
		_mist.visible = mist_amount > 0.0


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


## The mist's color: the sheet's haze (the hour's far air) mixed MIST_LIFT of the way to white,
## then MIST_WARM of the way on to MIST_CREAM, so the mist is a luminous warm white with a hint of
## the hour. Pure.
static func mist_color(sheet: Dictionary, mood: String, elevation: float) -> Color:
	var haze := PainterSheet.color_of_lch(PainterSheet.tone_lch(sheet, mood, "haze", elevation))
	return haze.lerp(Color.WHITE, MIST_LIFT).lerp(MIST_CREAM, MIST_WARM)


func _replace() -> void:
	_tries = 0
	_wait = SETTLE_FRAMES
	set_physics_process(true)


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
	# The ground rays pass through the water (a zone is on no layer), so a mote over a pond is
	# lifted onto its surface: under it, it would never show.
	var waters := water_boxes(get_tree().current_scene)
	for i in count:
		var x := rng.randf_range(bounds.position.x, bounds.end.x)
		var z := rng.randf_range(bounds.position.z, bounds.end.z)
		var y := _ray_y(space, x, z, top, bottom)
		if is_nan(y):
			y = lerpf(ground.x, ground.y, 0.5)
		else:
			hits += 1
		y = maxf(y, _water_top(waters, x, z, y))
		y += rng.randf_range(MOTE_LOW, MOTE_HIGH)
		motes.set_instance_transform(i, Transform3D(Basis.IDENTITY, Vector3(x, y, z)))
		# Phase, life length, size and the rank the sheet's amount shows up to.
		var rank := (float(i) + 0.5) / float(count)
		motes.set_instance_custom_data(i, Color(rng.randf(), rng.randf(), rng.randf(), rank))
	_motes = _put(_motes, motes, _mote_material, DRIFT_MARGIN)
	_mist = _put(_mist, _ribbons(space), _mist_material, MIST_CULL_MARGIN)
	_mist.visible = mist_amount > 0.0
	return hits * 2 >= count


## How many motes a map of world [param map_bounds] holds: MOTE_DENSITY per square meter of its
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


# The highest water surface of [param waters] over (x, z) whose box reaches down to [param y],
# else y. Pure.
static func _water_top(waters: Array[AABB], x: float, z: float, y: float) -> float:
	var out := y
	for box in waters:
		var inside := x >= box.position.x and x <= box.end.x and z >= box.position.z
		if inside and z <= box.end.z and y <= box.end.y and y >= box.position.y - 1.0:
			out = maxf(out, box.end.y)
	return out


## The mist's ray grid over world [param map_bounds]: MIST_GRID by MIST_GRID cell centers (x, z),
## row by row along x, over SPAN of the map's half-extent about its center. Pure.
static func mist_grid(map_bounds: AABB) -> PackedVector2Array:
	# The probe's 44 m half-square on its 91.44 m (300 ft) map, kept as a share of any map's
	# half-extent so the probe's look stays (its map's bounds are +-45.72, not +-44).
	# Center and half are snapped to a millimeter, so on the probe's map the grid is its grid,
	# value for value, and each t stays in double precision as the probe took it.
	const SPAN := 44.0 / 45.72
	var center := map_bounds.get_center()
	var cx := snappedf(center.x, 0.001)
	var cz := snappedf(center.z, 0.001)
	var hx := snappedf(map_bounds.size.x * 0.5 * SPAN, 0.001)
	var hz := snappedf(map_bounds.size.z * 0.5 * SPAN, 0.001)
	var out := PackedVector2Array()
	var n := MIST_GRID
	for iz in n:
		for ix in n:
			var tx := (float(ix) + 0.5) / float(n)
			var tz := (float(iz) + 0.5) / float(n)
			out.append(Vector2(lerpf(cx - hx, cx + hx, tx), lerpf(cz - hz, cz + hz, tz)))
	return out


# The probe's mist ribbons, its code as it is (tools/render_jobs/probes/atmo.gd Rig
# _sample_ground() and _build_life()) on the map's own grid (mist_grid()):
# rays from 400 m down to -400 m on layer 1, their MIST_LOWS lowest hits, MIST_MAX ribbons spread
# evenly over them (neighbors a grid cell apart, so they overlap), each PROBE_HEIGHT over the
# first thing a short downward ray meets there (bodies and areas of every layer). The random draws
# are the probe's: seed MIST_SEED, its PROBE_MOTES motes' PROBE_MOTE_DRAWS draws each skipped (a
# randf_range is one randf), then per ribbon its turn, length and width, and after the ray its
# phase and drift.
func _ribbons(space: PhysicsDirectSpaceState3D) -> MultiMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = MIST_SEED
	for i in PROBE_MOTES * PROBE_MOTE_DRAWS:
		rng.randf()
	var points: Array[Vector3] = []
	for at in mist_grid(bounds):
		var query := PhysicsRayQueryParameters3D.create(
			Vector3(at.x, 400.0, at.y), Vector3(at.x, -400.0, at.y), 1
		)
		var hit := space.intersect_ray(query)
		if not hit.is_empty():
			points.append(Vector3(hit["position"]))
	points.sort_custom(func(a: Vector3, b: Vector3) -> bool: return a.y < b.y)
	var lows: Array = points.slice(0, mini(MIST_LOWS, points.size()))
	water_cells = lows.size()
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	var plane := PlaneMesh.new()
	plane.size = Vector2(1.0, 1.0)
	mm.mesh = plane
	mm.instance_count = mini(lows.size(), MIST_MAX)
	ribbons = mm.instance_count
	mist_origins.resize(ribbons)
	for i in mm.instance_count:
		var at: Vector3 = lows[i * lows.size() / maxi(mm.instance_count, 1)]
		var basis := Basis(Vector3.UP, rng.randf_range(-0.4, 0.4)).scaled(
			Vector3(rng.randf_range(7.0, 11.0), 1.0, rng.randf_range(2.2, 3.4))
		)
		var probe := PhysicsRayQueryParameters3D.create(
			at + Vector3(0.0, MIST_RAY_UP, 0.0), at - Vector3(0.0, MIST_RAY_DOWN, 0.0), 0xFFFFFFFF
		)
		probe.collide_with_areas = true
		var top := space.intersect_ray(probe)
		var surface := at.y
		if not top.is_empty():
			surface = clampf(Vector3(top["position"]).y, at.y, at.y + 3.0)
		var origin := Vector3(at.x, surface + PROBE_HEIGHT, at.z)
		mm.set_instance_transform(i, Transform3D(basis, origin))
		mist_origins[i] = origin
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
	node: MultiMeshInstance3D, mm: MultiMesh, material: ShaderMaterial, margin: float
) -> MultiMeshInstance3D:
	if node == null:
		node = MultiMeshInstance3D.new()
		node.material_override = material
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.extra_cull_margin = margin
		add_child(node)
	node.multimesh = mm
	return node
