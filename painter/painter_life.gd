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
## Mist. Life round 10 (the reassessment, after nine rounds tuned one design) keeps four designs
## side by side, picked by [member mist_mode]:
## - MIST_PROBE (0): the spike's ribbons exactly (probes/atmo.gd "life", the look the owner liked):
##   MIST_MAX broad flat ribbons over the lowest ground samples of the map (a MIST_GRID ray grid
##   over the map's own bounds, mist_grid(), its MIST_LOWS lowest hits, the probe's own random
##   draws), PROBE_HEIGHT over whatever a downward ray first meets, mixed toward the hour's haze
##   lifted MIST_LIFT of the way to white (painter_mist_probe.gdshader).
## - MIST_VOLUME (1): a FogVolume over each water (fog_boxes(): FOG_HEIGHT from its surface up,
##   FOG_SPILL past its banks), its density a slow drifting noise (painter_mist_fog.gdshader); the
##   environment's volumetric fog is switched on while it shows and put back after.
## - MIST_PAINTED (2): no geometry; the water's and the ground's shaders lift toward a cool white
##   under a few large soft drifting blobs (painter_life_mist.gdshaderinc), the ground only by its
##   wet line, so the mist lies over the water and a little onto the banks.
## - MIST_WISPS (3): round 9's added cool-white wisps (painter_mist.gdshader) on the ribbons
##   turned MIST_TURN, deepened MIST_DEEPEN and hung MIST_HEIGHT.
## The sheet's mist-amount sets its strength while the sun stands east of noon, dusk-mist-amount
## after, so it fades with the hour.
##
## Both draw nothing under a perspective camera (the eye view). Motion runs on [member clock],
## advanced each frame or pinned by a render job's film (clock_override).

const MOTE_SHADER := "res://painter/shaders/painter_mote.gdshader"
const MIST_SHADER := "res://painter/shaders/painter_mist.gdshader"
const MIST_PROBE_SHADER := "res://painter/shaders/painter_mist_probe.gdshader"
const MIST_FOG_SHADER := "res://painter/shaders/painter_mist_fog.gdshader"
const NODE_NAME := "PainterLife"
## The mist's designs (mist_mode); below MIST_PROBE no mist is drawn (the motes stay).
const MIST_PROBE := 0
const MIST_VOLUME := 1
const MIST_PAINTED := 2
const MIST_WISPS := 3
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
## The spike's mist: the most ribbons, the ray grid over the map (cells per side), how many of its
## lowest hits the ribbons spread over, their height over a ray's first hit (metres) and the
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
## The probe's own ribbon height over the first hit (MIST_PROBE), metres.
const PROBE_HEIGHT := 0.35
## Life round 9 (the critic: bands cut at the waterline): the ribbons hang higher, turn more and
## run deeper than the probe's, and the shader feathers them where the bank rises through them, so
## the mist lies over the water and spills a little onto the banks (MIST_WISPS).
const MIST_HEIGHT := 0.7
const MIST_TURN := 4.0
const MIST_DEEPEN := 2.2
const MIST_RAY_UP := 4.0
const MIST_RAY_DOWN := 0.5
## How far the mist's colour is mixed from the hour's haze toward white (the spike's 0.55), the
## opacity per unit of the sheet's amount (the spike's 0.5 at the morning's 0.64), and the most of
## the amount the sheet can ask for.
const MIST_LIFT := 0.55
## The mist is light added to the frame (life round 9; mixed toward the warm haze it read as a
## lilac sheen over the blue water): a cool white taking MIST_HUE of the hour's lifted haze, so
## it brightens the water without draining its blue.
const MIST_COOL := Color(0.74, 0.86, 1.0)
const MIST_HUE := 0.15
## The power the mist's amount is eased by before it sets the opacity (1 is the sheet's own fade).
const MIST_TAIL := 0.6
const MIST_OPACITY := 0.5 / 0.64
const MIST_MAX_AMOUNT := 0.8
## Life round 11 (the critic: a faint lilac cast at 7:00): the colour of MIST_PROBE's ribbons and
## MIST_PAINTED's paint, the lifted haze taken MIST_WARM of the way on to a cream white, so it stays
## luminous and warm and never leans lilac or grey.
const MIST_CREAM := Color(1.0, 0.97, 0.86)
const MIST_WARM := 0.6
## mist_edge 1 (life round 11, an A/B for the owner): the ribbons EDGE_RISE metres higher, faded out
## over EDGE_FEATHER metres of depth as the ground behind them comes up to meet them, so the mist
## spills a metre or three onto the banks and thins where they rise, where at 0 the bank cuts the
## flat ribbon in a hard line at the waterline.
const EDGE_RISE := 0.5
const EDGE_FEATHER := 1.4
## MIST_VOLUME: the fog box's height over the water and its reach past the water's box (metres),
## the fog's density (extinction per metre) per unit of the eased amount, and the light it adds of
## its own per unit of its colour, so it reads luminous rather than grey. Round 11: a thin layer
## hugging the water (it was 1.2 m), its density swept by fog_scale.
const FOG_HEIGHT := 0.6
const FOG_SPILL := 1.5
const FOG_DENSITY := 0.9
const FOG_GLOW := 0.25
## The environment's volumetric fog keys MIST_VOLUME sets while it shows (and puts back after).
const FOG_ENV := [
	"volumetric_fog_enabled",
	"volumetric_fog_density",
	"volumetric_fog_length",
	"volumetric_fog_detail_spread",
	"volumetric_fog_ambient_inject",
	"volumetric_fog_sky_affect",
]
## MIST_PAINTED: the lift toward the mist's colour at full cover per unit of the eased amount.
const PAINT_LIFT := 0.75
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
## The mist's design (MIST_PROBE, MIST_VOLUME, MIST_PAINTED, MIST_WISPS; below 0 none), a switch
## for side-by-side looks (life round 10); takes effect at the next draw().
static var mist_mode := MIST_PROBE
## The mist's edge on the banks (life round 11): 0 the waterline (the default), 1 feathered
## (EDGE_RISE, EDGE_FEATHER). A switch for side-by-side looks; takes effect at the next draw().
static var mist_edge := 0
## MIST_VOLUME's density sweep (life round 11): FOG_DENSITY is multiplied by this.
static var fog_scale := 1.0

## The motion clock, seconds (wraps at CLOCK_WRAP).
var clock := 0.0
## The amounts the last draw() took (the share of motes shown, the mist's strength).
var mote_amount := 0.0
var mist_amount := 0.0
## The map's world bounds and ground range (lowest, highest) the last place() took.
var bounds := AABB()
var ground := Vector2.ZERO
## How many low ground samples the last placing spread the mist over, how many ribbons it laid and
## where (each ribbon's world centre; a headless MultiMesh keeps no transforms to read back).
var water_cells := 0
var ribbons := 0
var mist_origins := PackedVector3Array()
## The ground's materials MIST_PAINTED paints into (PainterSurfaces.ground_materials(), handed in
## by LevelEnvironmentManager before each draw).
var grounds: Array = []

var _motes: MultiMeshInstance3D = null
var _mist: MultiMeshInstance3D = null
var _mote_material := ShaderMaterial.new()
var _mist_material := ShaderMaterial.new()
var _probe_material := ShaderMaterial.new()
var _fog_material := ShaderMaterial.new()
var _fogs: Array[FogVolume] = []
var _probe_layout := false
var _env: Environment = null
var _env_saved := {}
var _painted: Array[ShaderMaterial] = []
var _paint_lift := 0.0
var _wait := 0
var _tries := 0


func _init() -> void:
	name = NODE_NAME
	top_level = true
	_mote_material.shader = load(MOTE_SHADER)
	_mist_material.shader = load(MIST_SHADER)
	_probe_material.shader = load(MIST_PROBE_SHADER)
	_fog_material.shader = load(MIST_FOG_SHADER)
	# Added light drawn after the water (life round 9), so the water's blend never covers it.
	_mist_material.render_priority = 1
	set_physics_process(false)


func _process(delta: float) -> void:
	clock = clock_override if clock_override >= 0.0 else fmod(clock + delta, CLOCK_WRAP)
	_mote_material.set_shader_parameter(&"clock", clock)
	_mist_material.set_shader_parameter(&"clock", clock)
	_probe_material.set_shader_parameter(&"clock", clock)
	_fog_material.set_shader_parameter(&"clock", clock)
	for material in _painted:
		material.set_shader_parameter(&"life_mist", Vector4(_paint_lift, clock, 0.0, 0.0))


func _physics_process(_delta: float) -> void:
	_wait -= 1
	if _wait > 0:
		return
	set_physics_process(false)
	if not _place_now() and _tries < RETRIES:
		_tries += 1
		_wait = RETRY_FRAMES
		set_physics_process(true)


func _notification(what: int) -> void:
	# Hidden (outside Painted) or gone: the environment's fog and the surfaces' mist are put back.
	var hidden := what == NOTIFICATION_VISIBILITY_CHANGED and not is_visible_in_tree()
	if hidden or what == NOTIFICATION_EXIT_TREE:
		_set_volumetric(false)
		_paint_surfaces(0.0, Color.WHITE)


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
## the mist in the hour's air (mist_color()) by mist_mode. Hidden when neither shows or life is
## switched off.
func draw(sheet_id: String, mood: String, elevation: float, morning: bool) -> void:
	var sheet: Dictionary = PainterSheet.load_sheet(sheet_id)
	var amounts := life_amounts(sheet, mood, elevation, morning) if enabled else Vector2.ZERO
	mote_amount = amounts.x
	mist_amount = amounts.y
	_mote_material.set_shader_parameter(&"amount", mote_amount)
	visible = mote_amount > 0.0 or mist_amount > 0.0
	# The ribbons' layout differs between the probe's and round 9's: lay them again on a switch.
	if _mist != null and (mist_mode == MIST_PROBE) != _probe_layout:
		_replace()
	# The sheet's amount eased by MIST_TAIL (life round 9), so a faint trace lasts to mid-morning
	# and the mist reads as burning off rather than gone by 10:00.
	var eased := MIST_MAX_AMOUNT * pow(mist_amount / MIST_MAX_AMOUNT, MIST_TAIL)
	var cool := MIST_COOL
	var warm := MIST_CREAM
	if sheet.has(mood):
		cool = mist_color(sheet, mood, elevation)
		var haze := PainterSheet.color_of_lch(PainterSheet.tone_lch(sheet, mood, "haze", elevation))
		warm = haze.lerp(Color.WHITE, MIST_LIFT).lerp(MIST_CREAM, MIST_WARM)
		_probe_material.set_shader_parameter(&"mist_color", warm)
		_mist_material.set_shader_parameter(&"mist_color", cool)
	_probe_material.set_shader_parameter(&"amount", mist_amount * MIST_OPACITY)
	_probe_material.set_shader_parameter(&"rise", EDGE_RISE if mist_edge == 1 else 0.0)
	_probe_material.set_shader_parameter(&"feather", EDGE_FEATHER if mist_edge == 1 else 0.0)
	_mist_material.set_shader_parameter(&"amount", eased * MIST_OPACITY)
	_fog_material.set_shader_parameter(&"density", eased * FOG_DENSITY * fog_scale)
	_fog_material.set_shader_parameter(&"albedo", cool)
	_fog_material.set_shader_parameter(&"emission", cool * FOG_GLOW)
	var mode := mist_mode if visible and eased > 0.0 else -1
	if _mist != null:
		_mist.visible = mode == MIST_PROBE or mode == MIST_WISPS
		_mist.material_override = _probe_material if mode == MIST_PROBE else _mist_material
	for fog in _fogs:
		fog.visible = mode == MIST_VOLUME
	_set_volumetric(mode == MIST_VOLUME)
	_paint_surfaces(eased * PAINT_LIFT if mode == MIST_PAINTED else 0.0, warm)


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


## The mist's colour: MIST_COOL taking MIST_HUE of the sheet's haze (the hour's far air) mixed
## MIST_LIFT of the way to white, so the mist is a cool luminous white with a hint of the hour.
## Pure.
static func mist_color(sheet: Dictionary, mood: String, elevation: float) -> Color:
	var haze := PainterSheet.color_of_lch(PainterSheet.tone_lch(sheet, mood, "haze", elevation))
	return MIST_COOL.lerp(haze.lerp(Color.WHITE, MIST_LIFT), MIST_HUE)


## MIST_VOLUME's fog boxes over [param waters] (water_boxes()): each FOG_HEIGHT tall from its
## water's surface and FOG_SPILL past its sides, boxes that overlap merged into one (so their
## densities never stack). Pure.
static func fog_boxes(waters: Array[AABB]) -> Array[AABB]:
	var out: Array[AABB] = []
	for box in waters:
		var slab := AABB(
			Vector3(box.position.x - FOG_SPILL, box.end.y, box.position.z - FOG_SPILL),
			Vector3(box.size.x + FOG_SPILL * 2.0, FOG_HEIGHT, box.size.z + FOG_SPILL * 2.0)
		)
		var merged := false
		for i in out.size():
			if out[i].intersects(slab):
				out[i] = out[i].merge(slab)
				merged = true
				break
		if not merged:
			out.append(slab)
	return out


func _replace() -> void:
	_tries = 0
	_wait = SETTLE_FRAMES
	set_physics_process(true)


# Lays the motes, the ribbons and the fog boxes; false when most rays found no ground (the map not
# in yet).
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
	# lifted onto its surface: under it, it would never show (life round 9).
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
	_mist.visible = mist_mode == MIST_PROBE or mist_mode == MIST_WISPS
	_mist.material_override = _probe_material if _probe_layout else _mist_material
	_build_fogs(waters)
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


# The highest water surface of [param waters] over (x, z) whose box reaches down to [param y],
# else y. Pure.
static func _water_top(waters: Array[AABB], x: float, z: float, y: float) -> float:
	var out := y
	for box in waters:
		var inside := x >= box.position.x and x <= box.end.x and z >= box.position.z
		if inside and z <= box.end.z and y <= box.end.y and y >= box.position.y - 1.0:
			out = maxf(out, box.end.y)
	return out


## The mist's ray grid over world [param map_bounds]: MIST_GRID by MIST_GRID cell centres (x, z),
## row by row along x, over SPAN of the map's half-extent about its centre. Pure.
static func mist_grid(map_bounds: AABB) -> PackedVector2Array:
	# The probe's 44 m half-square on its 91.44 m (300 ft) map, kept as a share of any map's
	# half-extent so the probe's look stays (life round 8: its map's bounds are +-45.72, not +-44).
	# Centre and half are snapped to a millimetre, so on the probe's map the grid is its grid,
	# value for value, and each t stays in double precision as the probe took it.
	const SPAN := 44.0 / 45.72
	var centre := map_bounds.get_center()
	var cx := snappedf(centre.x, 0.001)
	var cz := snappedf(centre.z, 0.001)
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
# _sample_ground() and _build_life(), life round 7) on the map's own grid (mist_grid(), round 8):
# rays from 400 m down to -400 m on layer 1, their MIST_LOWS lowest hits, MIST_MAX ribbons spread
# evenly over them (neighbours a grid cell apart, so they overlap), each over the first thing a
# short downward ray meets there (bodies and areas of every layer): PROBE_HEIGHT and the probe's
# turn and depth in MIST_PROBE, round 9's otherwise. The random draws are the probe's: seed
# MIST_SEED, its PROBE_MOTES motes' PROBE_MOTE_DRAWS draws each skipped (a randf_range is one
# randf), then per ribbon its turn, length and width, and after the ray its phase and drift.
func _ribbons(space: PhysicsDirectSpaceState3D) -> MultiMesh:
	_probe_layout = mist_mode == MIST_PROBE
	var turn := 1.0 if _probe_layout else MIST_TURN
	var deepen := 1.0 if _probe_layout else MIST_DEEPEN
	var height := PROBE_HEIGHT if _probe_layout else MIST_HEIGHT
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
		var basis := Basis(Vector3.UP, rng.randf_range(-0.4, 0.4) * turn).scaled(
			Vector3(rng.randf_range(7.0, 11.0), 1.0, rng.randf_range(2.2, 3.4) * deepen)
		)
		var probe := PhysicsRayQueryParameters3D.create(
			at + Vector3(0.0, MIST_RAY_UP, 0.0), at - Vector3(0.0, MIST_RAY_DOWN, 0.0), 0xFFFFFFFF
		)
		probe.collide_with_areas = true
		var top := space.intersect_ray(probe)
		var surface := at.y
		if not top.is_empty():
			surface = clampf(Vector3(top["position"]).y, at.y, at.y + 3.0)
		var origin := Vector3(at.x, surface + height, at.z)
		mm.set_instance_transform(i, Transform3D(basis, origin))
		mist_origins[i] = origin
		mm.set_instance_custom_data(i, Color(rng.randf(), rng.randf(), 0.0, 0.0))
	return mm


# One FogVolume per fog box over [param waters] (MIST_VOLUME), shown only in that mode.
func _build_fogs(waters: Array[AABB]) -> void:
	for fog in _fogs:
		fog.queue_free()
	_fogs.clear()
	for box in fog_boxes(waters):
		var fog := FogVolume.new()
		fog.shape = RenderingServer.FOG_VOLUME_SHAPE_BOX
		fog.size = box.size
		fog.material = _fog_material
		fog.position = box.get_center()
		fog.visible = mist_mode == MIST_VOLUME
		add_child(fog)
		_fogs.append(fog)


# Switches the environment's volumetric fog on for MIST_VOLUME (fog volumes only: no global
# density, reaching past the map from the camera, lit by the sky), or puts back what it was.
func _set_volumetric(on: bool) -> void:
	if on and _env_saved.is_empty():
		_env = _find_env()
		if _env == null:
			return
		for key: String in FOG_ENV:
			_env_saved[key] = _env.get(key)
		_env.volumetric_fog_enabled = true
		_env.volumetric_fog_density = 0.0
		_env.volumetric_fog_length = _fog_length()
		_env.volumetric_fog_detail_spread = 1.0
		_env.volumetric_fog_ambient_inject = 1.0
		_env.volumetric_fog_sky_affect = 0.0
	elif not on and not _env_saved.is_empty():
		if is_instance_valid(_env):
			for key: String in _env_saved:
				_env.set(key, _env_saved[key])
		_env_saved = {}


# The WorldEnvironment's environment beside this node, or null.
func _find_env() -> Environment:
	var parent := get_parent()
	if parent == null:
		return null
	for node in parent.get_children():
		if node is WorldEnvironment:
			return (node as WorldEnvironment).environment
	return null


# The volumetric fog's reach: from the camera past the far side of the map, metres.
func _fog_length() -> float:
	var camera := get_viewport().get_camera_3d() if get_viewport() != null else null
	if camera == null:
		return 200.0
	var centre := bounds.get_center()
	return camera.global_position.distance_to(centre) + bounds.size.length() * 0.5 + 10.0


# Paints the mist into the water's and the ground's materials (MIST_PAINTED) at [param lift] in
# [param color]; 0 takes it out of every material it was in.
func _paint_surfaces(lift: float, color: Color) -> void:
	var targets: Array[ShaderMaterial] = []
	if lift > 0.0:
		targets.append(WaterGlbUtils.water_material())
		for material: Variant in grounds:
			if material is ShaderMaterial:
				targets.append(material)
	for material in _painted:
		if not targets.has(material):
			material.set_shader_parameter(&"life_mist", Vector4.ZERO)
	_painted = targets
	_paint_lift = lift
	for material in _painted:
		material.set_shader_parameter(&"life_mist", Vector4(lift, clock, 0.0, 0.0))
		material.set_shader_parameter(&"life_mist_color", color)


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
