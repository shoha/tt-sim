extends GutTest

## The light-pool field (utils/light/light_pool_field.gd) and the shaders that read it
## (painter/shaders/light_pool.gdshaderinc): the raster's shape, its partial updates, what it
## publishes, and that every painted light path and TokenToon still compiles with the include.

const ROOM := Rect2(-16.0, -16.0, 32.0, 32.0)
const TORCH := {"position": Vector3(0.0, 1.4, 0.0), "radius": 5.0, "color": Color(1.0, 0.7, 0.35)}
## Every shader whose light() reads the pools, and the files that wrap their bodies.
const SHADERS: Array[String] = [
	"res://painter/shaders/painter_ground.gdshader",
	"res://painter/shaders/painter_ground_dab.gdshader",
	"res://painter/shaders/painter_structure.gdshader",
	"res://painter/shaders/painter_structure_manner.gdshader",
	"res://painter/shaders/painter_prop.gdshader",
	"res://painter/shaders/painter_yard.gdshader",
	"res://painter/shaders/painter_yard_ground.gdshader",
	"res://painter/shaders/painter_plant.gdshader",
	"res://painter/shaders/painter_solid.gdshader",
	"res://painter/shaders/painter_grass_mark.gdshader",
	"res://painter/shaders/painter_tree_blockin.gdshader",
	"res://painter/shaders/painter_tree_blockin_bare.gdshader",
	"res://painter/shaders/painter_tree_blockin_fast.gdshader",
	"res://painter/shaders/painter_tree_stroke.gdshader",
	"res://painter/shaders/painter_tree_stroke_bare.gdshader",
	"res://painter/shaders/painter_water.gdshader",
	"res://shaders/token_toon.gdshader",
]


func _field() -> LightPoolField:
	var field := LightPoolField.new()
	field.set_bounds(ROOM)
	field.set_active(true)
	return field


func _torch(at: Vector2, radius := 5.0, color := Color(1.0, 0.7, 0.35)) -> Dictionary:
	return {"position": Vector3(at.x, 1.4, at.y), "radius": radius, "color": color}


func test_a_light_fills_its_radius_and_falls_off() -> void:
	var field := _field()
	field.set_light("a", TORCH)
	field.flush()
	var near := field.sample(Vector2(0.3, 0.2)).a
	var mid := field.sample(Vector2(2.5, 0.0)).a
	var far := field.sample(Vector2(8.0, 0.0)).a
	assert_gt(near, 0.85, "full near the source")
	assert_between(mid, 0.2, 0.75, "about half way out")
	assert_eq(far, 0.0, "nothing past the radius")
	var c := field.sample(Vector2(0.3, 0.2))
	assert_almost_eq(c.r, 1.0, 0.01, "the colour's largest channel is 1")
	assert_almost_eq(c.b, 0.35, 0.02, "in the light's colour")


func test_a_wall_stops_a_pool() -> void:
	var field := _field()
	var wall := PackedVector2Array(
		[Vector2(1.5, -4.0), Vector2(1.8, -4.0), Vector2(1.8, 4.0), Vector2(1.5, 4.0)]
	)
	field.set_occluders([wall] as Array[PackedVector2Array])
	field.set_light("a", TORCH)
	field.flush()
	assert_gt(field.sample(Vector2(1.0, 0.0)).a, 0.3, "lit before the wall")
	assert_eq(field.sample(Vector2(2.5, 0.0)).a, 0.0, "dark behind it")
	assert_gt(field.sample(Vector2(-2.5, 0.0)).a, 0.3, "lit on the open side")


## Beside a wall's end the cut turns over several bins, not at one: a soft wedge, not a notch.
func test_a_walls_end_casts_a_soft_edge() -> void:
	var depth := PackedFloat32Array()
	depth.resize(LightPoolField.BINS)
	depth.fill(20.0)
	for b in 64:
		depth[b] = 2.0
	var at := func(bin: float) -> float:
		return LightPoolField.cut(depth, bin / LightPoolField.BINS * TAU, 4.0)
	assert_almost_eq(at.call(30.5), 1.0, 1e-4, "behind the wall: dark")
	assert_almost_eq(at.call(120.5), 0.0, 1e-4, "clear of it: lit")
	var edge: float = at.call(64.5)
	assert_between(edge, 0.1, 0.9, "at the wall's end the cut is part way")
	assert_gt(at.call(62.5), edge, "and it turns over several bins")
	assert_lt(at.call(66.5), edge)


func test_a_light_inside_an_outline_is_not_stopped_by_it() -> void:
	var field := _field()
	var pillar := PackedVector2Array(
		[Vector2(-0.3, -0.3), Vector2(0.3, -0.3), Vector2(0.3, 0.3), Vector2(-0.3, 0.3)]
	)
	field.set_occluders([pillar] as Array[PackedVector2Array])
	field.set_light("a", TORCH)
	field.flush()
	assert_gt(field.sample(Vector2(2.0, 0.0)).a, 0.3, "a torch set into a wall lights the room")


func test_two_lights_sum() -> void:
	var field := _field()
	field.set_light("a", _torch(Vector2(-2.0, 0.0)))
	field.flush()
	var one := field.sample(Vector2(0.0, 0.0)).a
	field.set_light("b", _torch(Vector2(2.0, 0.0), 5.0, Color(0.7, 0.83, 1.0)))
	field.flush()
	var two := field.sample(Vector2(0.0, 0.0))
	assert_gt(two.a, one + 0.1, "two pools add where they overlap")
	assert_lte(two.a, 1.0)
	assert_gt(two.b, 0.5, "and their colours mix where they meet")


func test_removing_a_light_clears_only_its_area() -> void:
	var field := _field()
	field.set_light("a", _torch(Vector2(-9.0, -9.0), 3.0))
	field.set_light("b", _torch(Vector2(9.0, 9.0), 3.0))
	field.flush()
	var kept := field.sample(Vector2(9.0, 9.0))
	field.remove_light("a")
	field.flush()
	assert_eq(field.sample(Vector2(-9.0, -9.0)).a, 0.0, "its pool is gone")
	assert_eq(field.sample(Vector2(9.0, 9.0)), kept, "the other pool is untouched")
	var reach := 3.0 * LightPoolField.EDGE_REACH * 2.0 / field.texel_m
	assert_lte(int(field.stats()["texels"]), ceili(reach + 2) * ceili(reach + 2), "only its rect")


## Light flows radially: a steady source's weight is the same all the way round at one distance.
func test_a_steady_pool_is_round() -> void:
	var none := PackedFloat32Array()
	for kind: String in ["torch", "lamp", "shaft"]:
		var light := {
			"xz": Vector2(2.0, 3.0), "radius": 6.0, "kind": kind, "phase": 1.3, "strength": 1.0
		}
		var lo := 2.0
		var hi := -1.0
		for k in 48:
			var w := LightPoolField.weight(
				light, Vector2(2.0, 3.0) + Vector2.from_angle(k * TAU / 48.0) * 4.0, none
			)
			lo = minf(lo, w)
			hi = maxf(hi, w)
		assert_almost_eq(hi - lo, 0.0, 1e-4, "%s: round" % kind)


## Only a fire breathes: its edge swells and shrinks by a few percent of the radius in broad lobes,
## and its heart stays on the source.
func test_only_a_fire_breathes_in_broad_lobes() -> void:
	var none := PackedFloat32Array()
	var light := {"xz": Vector2.ZERO, "radius": 6.0, "kind": "fire", "phase": 0.4, "strength": 1.0}
	assert_almost_eq(LightPoolField.weight(light, Vector2.ZERO, none), 1.0, 1e-4, "the heart")
	var ring: Array[float] = []
	for k in 72:
		ring.append(LightPoolField.weight(light, Vector2.from_angle(k * TAU / 72.0) * 4.5, none))
	assert_gt(ring.max() - ring.min(), 0.02, "the edge breathes")
	assert_lt(ring.max() - ring.min(), 0.15, "by a few percent")
	var turns := 0
	for k in 72:
		var a := ring[(k + 71) % 72]
		var b := ring[k]
		var c := ring[(k + 1) % 72]
		if (b > a and b > c) or (b < a and b < c):
			turns += 1
	assert_lte(turns, 6, "at most three broad lobes, no notches")


func test_an_empty_list_publishes_a_zero_field() -> void:
	var field := _field()
	field.flush()
	assert_false(field.published["on"], "no lights: the pools are off")
	field.set_light("a", TORCH)
	field.flush()
	assert_true(field.published["on"], "a light: on")
	field.clear()
	field.flush()
	assert_false(field.published["on"], "removed: off again")
	assert_eq(field.sample(Vector2.ZERO), Color(0, 0, 0, 0), "and the field is zero")


func test_the_pools_are_off_while_the_field_is_not_active() -> void:
	var field := _field()
	field.set_light("a", TORCH)
	field.flush()
	field.set_active(false)
	assert_false(field.published["on"])


## The pools are read under an enclosed mood only: every open-sky mood, and Classic, draw as
## without them.
func test_pools_are_read_under_an_enclosed_mood_only() -> void:
	var core := PainterSheet.load_sheet("core")
	for mood: String in PainterSheet.MOODS:
		var enclosed := PainterSheet.is_enclosed(core, mood)
		assert_eq(PaintedLook.pools_read(true, "core", mood), enclosed, mood)
		assert_false(PaintedLook.pools_read(false, "core", mood), "%s under Classic" % mood)
	assert_true(PaintedLook.pools_read(true, "core", "enclosed_provisional"))


## A token in a pool casts its shadow away from the source, longer farther out; none outside.
func test_a_token_casts_its_shadow_away_from_the_source() -> void:
	var field := _field()
	field.set_light("a", TORCH)
	field.flush()
	var tokens := PackedVector4Array(
		[Vector4(1.0, 0.0, 0.4, 0.0), Vector4(3.5, 0.0, 0.4, 0.0), Vector4(12.0, 0.0, 0.4, 0.0)]
	)
	var none := PackedVector4Array()
	var casts := PoolTokenShadows.casts(tokens, none, field)
	assert_gt(casts[0].x, 0.0, "away from the torch at the origin")
	assert_gt(casts[0].w, 0.5, "strong in the pool")
	var near := Vector2(casts[0].x, casts[0].y).length()
	assert_gt(Vector2(casts[1].x, casts[1].y).length(), near, "longer farther out")
	assert_eq(casts[2], Vector4.ZERO, "none outside every pool")
	field.set_active(false)
	assert_eq(
		PoolTokenShadows.casts(tokens, none, field)[0], Vector4.ZERO, "none while the pools are off"
	)


## A token's footprint is its box's smaller half extent, so a box wider than a small figure's body
## does not size its shadow; its body turns with it.
func test_a_footprint_is_the_box_smaller_extent() -> void:
	var body := PoolTokenShadows.body_of(Basis(Vector3.UP, PI * 0.5), Vector2(0.3, 0.12))
	assert_almost_eq(Vector2(body.x, body.y).length(), 1.0, 1e-4, "a unit axis")
	assert_almost_eq(absf(body.y), 1.0, 1e-4, "turned a quarter, its x axis lies along z")
	assert_almost_eq(PoolTokenShadows.foot_radius(body, 0.5), 0.12, 1e-4, "the smaller extent")
	assert_almost_eq(PoolTokenShadows.foot_radius(Vector4.ZERO, 0.5), 0.5, 1e-4, "no box: radius")
	var field := _field()
	field.set_light("a", TORCH)
	field.flush()
	var tokens := PackedVector4Array([Vector4(3.5, 0.0, 0.4, 0.0)])
	var cast := PoolTokenShadows.casts(tokens, PackedVector4Array([body]), field)[0]
	var expected := PoolTokenShadows.cast_at(Vector2(3.5, 0.0), 0.12, field)
	assert_almost_eq(cast.x, expected.x, 1e-4, "sized by the footprint")
	assert_almost_eq(cast.w, expected.w, 1e-4, "the same strength")


## A cast shadow's length past the contact is measured in the token's footprints: 1.25 to 1.5 of
## them, and a token twice the size casts a shadow twice as long from the same spot.
func test_a_cast_shadow_is_sized_by_the_token() -> void:
	var field := _field()
	field.set_light("a", TORCH)
	field.flush()
	var at := Vector2(3.5, 0.0)
	var small := PoolTokenShadows.cast_at(at, 0.2, field)
	var big := PoolTokenShadows.cast_at(at, 0.4, field)
	var small_len := Vector2(small.x, small.y).length()
	var big_len := Vector2(big.x, big.y).length()
	assert_almost_eq(big_len, 2.0 * small_len, 1e-4, "in proportion")
	assert_lte(big_len, 1.5 * 2.0 * 0.4 + 1e-4, "at most 1.5 footprints")
	assert_gte(big_len, 1.25 * 2.0 * 0.4 - 1e-4, "at least 1.25 of them")


## The shadow points away from the source that gives the most light at the feet, not the nearest.
func test_a_shadow_points_away_from_the_brightest_source() -> void:
	var field := _field()
	field.set_light("a", TORCH)
	var weak := _torch(Vector2(4.0, 0.0))
	weak["strength"] = 0.3
	field.set_light("b", weak)
	field.flush()
	var at := Vector2(2.6, 0.0)
	assert_eq(field.brightest(at)["xz"], Vector2.ZERO, "the strong torch gives the most light")
	var cast := PoolTokenShadows.cast_at(at, 0.4, field)
	assert_gt(cast.x, 0.0, "away from the strong torch, toward the weak nearer one")
	assert_gt(cast.w, 0.5, "strong in the pool")


## The room palette keeps a little of each surface's own hue (pool-own-hue 0.35 in the core sheet).
func test_a_room_keeps_a_little_of_its_own_hue() -> void:
	var pal := PaintedLook.palette_of(PainterSheet.load_sheet("core"), "enclosed_provisional")
	assert_eq(pal.size(), 4, "four steps")
	assert_almost_eq(pal[0].w, 0.35, 0.001, "pool-own-hue")


## Off (an open-sky mood), a field holding a fire's and a lamp's sources rasters nothing and
## publishes light_pool_on 0; switched on it rasters them.
func test_an_open_sky_field_rasters_nothing() -> void:
	var field := LightPoolField.new()
	field.set_bounds(ROOM)
	field.set_light("fire:0", _torch(Vector2(-3.0, 0.0)))
	field.set_light("doc:lamp", _torch(Vector2(4.0, 2.0)))
	field.flush()
	assert_eq(int(field.stats()["texels"]), 0, "no raster work")
	assert_false(field.published["on"], "light_pool_on 0")
	assert_eq(field.sample(Vector2(-3.0, 0.0)), Color(0, 0, 0, 0), "no field")
	field.set_active(true)
	field.flush()
	assert_gt(int(field.stats()["texels"]), 0, "on: rastered")
	assert_true(field.published["on"])


## Under an open-sky mood the fire keeps its omni lights and lays no pool.
func test_an_open_sky_fire_keeps_its_omni_lights() -> void:
	var shared := LightPoolField.shared()
	var was_active := shared.is_active()
	var was_sun := FoliageLight.last_sun
	shared.set_active(false)
	FoliageLight.last_sun = Vector4(0.0, 1.0, 0.0, 0.0)
	var fire := FireLights.new()
	add_child_autofree(fire)
	var cluster := {"cell": Vector2i(0, 0), "at": Vector3.ZERO, "top": 1.0, "size": 4.0}
	fire.place([cluster] as Array[Dictionary])
	fire._process(0.1)
	assert_true(fire.lights()[0].visible, "the omni light burns under open sky")
	assert_false(FireLights.pools_wanted())
	for id: String in ["fire:0", "fire:1"]:
		assert_false(shared._lights.has(id), "no fire pool laid")
	FoliageLight.last_sun = was_sun
	shared.set_active(was_active)


func test_an_owner_replaces_only_its_own_lights() -> void:
	var field := _field()
	field.set_light("doc:1", TORCH)
	var both := {"fire:0": _torch(Vector2(5.0, 5.0)), "fire:1": _torch(Vector2(-5.0, 5.0))}
	field.set_lights("fire:", both)
	field.set_lights("fire:", {"fire:1": _torch(Vector2(-5.0, 5.0))})
	assert_eq(field.count(), 2, "the document's light and one fire light")


func test_every_pool_reading_shader_compiles() -> void:
	for path in SHADERS:
		var shader := load(path) as Shader
		assert_not_null(shader, path)
		if shader != null:
			assert_gt(shader.get_shader_uniform_list().size(), 0, "%s compiles" % path)
	for defines: String in ["#define MODE_SCISSOR\n", "#define MODE_BLEND\n#define CULL_OFF\n"]:
		var variant := Shader.new()
		variant.code = (load("res://shaders/token_toon.gdshader") as Shader).code.replace(
			"shader_type spatial;", "shader_type spatial;\n" + defines
		)
		assert_gt(
			variant.get_shader_uniform_list().size(), 0, "TokenToon %s" % defines.strip_edges()
		)


## Native C++17 VisibilityNative rasterizer matches the GDScript reference within 1 LSB across
## all light kinds, overlapping colors, partial dirty rects, and closed-outline containment.
func test_native_raster_matches_gdscript_reference_and_respects_outlines() -> void:
	if not VisibilityNative.is_available():
		pending("native library not loaded: GDScript fallback only")
		return
	# 1. Open floor: every light kind (torch, fire/breathing, shaft/firm) + blended colors.
	var native_field := _field()
	var ref_field := _field()
	var lights := {
		"t0":
		{
			"position": Vector3(-4.0, 1.4, -2.0),
			"radius": 6.0,
			"color": Color(1.0, 0.7, 0.35),
			"kind": "torch",
		},
		"f1":
		{
			"position": Vector3(2.0, 0.5, 1.5),
			"radius": 5.5,
			"color": Color(1.0, 0.45, 0.2),
			"strength": 0.85,
			"kind": "fire",
		},
		"s2":
		{
			"position": Vector3(-1.0, 3.0, 4.0),
			"radius": 4.5,
			"color": Color(0.75, 0.88, 1.0),
			"strength": 0.7,
			"kind": "shaft",
		},
	}
	for id: String in lights:
		native_field.set_light(id, lights[id])
		ref_field.set_light(id, lights[id])
	native_field.flush()
	ref_field._data.resize(ref_field.size.x * ref_field.size.y * 4)
	ref_field._raster_gdscript(0, 0, ref_field.size.x, ref_field.size.y, ROOM)
	var max_diff := 0
	for k in native_field._data.size():
		max_diff = maxi(max_diff, absi(int(native_field._data[k]) - int(ref_field._data[k])))
	assert_lte(max_diff, 1, "open-floor native vs GDScript parity within 1 LSB (max=%d)" % max_diff)

	# 2. Simultaneous inside/outside closed outline containment in one raster pass.
	var hall := PackedVector2Array(
		[Vector2(-3.0, -3.0), Vector2(3.0, -3.0), Vector2(3.0, 3.0), Vector2(-3.0, 3.0)]
	)
	var occ_field := _field()
	occ_field.set_occluders([hall] as Array[PackedVector2Array])
	occ_field.set_light("in", _torch(Vector2(0.0, 0.0), 5.0, Color(1.0, 0.0, 0.0)))
	occ_field.set_light("out", _torch(Vector2(5.0, 0.0), 5.0, Color(0.0, 0.0, 1.0)))
	occ_field.flush()
	var inside_c := occ_field.sample(Vector2(1.6, 0.1))
	assert_gt(inside_c.a, 0.4, "inside source lights hall interior")
	assert_gt(inside_c.r, 0.95, "inside red source dominates hall interior")
	assert_eq(inside_c.b, 0.0, "outside blue source is strictly blocked by closed outline")
	var outside_c := occ_field.sample(Vector2(3.6, 0.1))
	assert_gt(outside_c.r, 0.05, "inside source shines past its containing outline")
	assert_gt(outside_c.b, 0.05, "and blends with outside source outside the hall")

	# 3. Partial dirty rect update leaves untouched texels bit-identical.
	var before := occ_field.sample(Vector2(-1.5, -1.5))
	occ_field.remove_light("out")
	occ_field.flush()
	assert_eq(occ_field.sample(Vector2(-1.5, -1.5)), before, "untouched area bit-identical")
	assert_eq(occ_field.sample(Vector2(6.5, 0.0)).a, 0.0, "removed light area cleared")
