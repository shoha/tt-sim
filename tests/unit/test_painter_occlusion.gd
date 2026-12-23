extends GutTest
## PainterOcclusion: the footprint raster, the sheet's grounding numbers.

const MOODS: Array[String] = ["summer", "dusk", "grimdark", "winter", "autumn"]

const POOL := PainterOcclusion.POOL_CH
const CORE := PainterOcclusion.CORE_CH


## An empty field `cells` texels square whose first corner is at (-4, -4): 8 m at 32 texels.
func _field(host: PainterOcclusion, cells: int = 32) -> PackedFloat32Array:
	host.lay_out(Vector2(-4.0, -4.0), Vector2i(cells, cells))
	var field := PackedFloat32Array()
	field.resize(cells * cells * PainterOcclusion.CHANNELS)
	return field


## Writes `marks` into `field`.
func _lay(host: PainterOcclusion, field: PackedFloat32Array, marks: Array) -> void:
	for mark: Array in marks:
		host._draw(field, mark)


## A box's mark in one channel (0 the pool, 1 the seam).
func _box(
	ch: int, x: float, z: float, yaw: float, half: Vector2, reach: float, corner := 0.0
) -> Array:
	var reaches := Vector2(-1.0, -1.0)
	reaches[ch] = reach
	return PainterOcclusion.box(x, z, yaw, half, reaches, corner)


## Forty marks over the 8 m field (discs and footed boxes that overlap), the same for one seed.
func _marks(seed_value: int) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var marks: Array = []
	for k in 40:
		var x := rng.randf_range(-3.5, 3.5)
		var z := rng.randf_range(-3.5, 3.5)
		if k % 3 == 0:
			marks.append(PainterOcclusion.disc(k % 2, x, z, rng.randf_range(0.2, 1.2)))
			continue
		var half := Vector2(rng.randf_range(0.1, 0.6), rng.randf_range(0.1, 0.6))
		var reach := PainterOcclusion.solid_reach(half)
		var foot := Vector2(rng.randf_range(0.0, 3.0), rng.randf_range(1.0, 4.0))
		var yaw := rng.randf_range(0.0, TAU)
		var corner := minf(half.x, half.y)
		marks.append(PainterOcclusion.box(x, z, yaw, half, Vector2(reach.y, reach.x), corner, foot))
	return marks


func test_a_partial_update_equals_a_whole_bake_bit_for_bit() -> void:
	var origin := Vector2(-12.0, -12.0)
	var size := Vector2i(96, 96)
	var host := PainterOcclusion.new()
	var marks := _marks(7)
	assert_eq(host.update(origin, size, marks.duplicate()), 96 * 96, "the first bake is whole")
	# One mark moves, one goes, one comes: a rock dragged, one removed, one placed.
	var edited := marks.duplicate()
	var moved: Array = (edited[5] as Array).duplicate()
	assert_eq(moved[0], PainterOcclusion.BOX)
	moved[2] = float(moved[2]) + 0.6
	edited[5] = moved
	edited.remove_at(20)
	edited.append(PainterOcclusion.box(1.0, -2.0, 0.4, Vector2(0.3, 0.2), Vector2(0.2, 0.1), 0.2))
	var texels := host.update(origin, size, edited.duplicate())
	assert_between(texels, 1, 96 * 96 / 3, "only the changed marks' rects are baked")
	var whole := PainterOcclusion.new()
	whole.update(origin, size, edited.duplicate())
	assert_true(host._data.to_byte_array() == whole._data.to_byte_array(), "bit for bit")
	# And back again: what the dropped marks left is wiped.
	host.update(origin, size, marks.duplicate())
	var first := PainterOcclusion.new()
	first.update(origin, size, marks.duplicate())
	assert_true(host._data.to_byte_array() == first._data.to_byte_array(), "and back")


func test_nothing_is_baked_when_no_footprint_moved_whatever_their_order() -> void:
	var origin := Vector2(-4.0, -4.0)
	var size := Vector2i(32, 32)
	var host := PainterOcclusion.new()
	var marks := _marks(11)
	host.update(origin, size, marks.duplicate())
	var before := host._data.duplicate()
	assert_eq(host.update(origin, size, marks.duplicate()), 0, "the same marks: nothing baked")
	var turned := marks.duplicate()
	turned.reverse()
	assert_eq(host.update(origin, size, turned), 0, "collected in another order: still nothing")
	var other := PainterOcclusion.new()
	var again := marks.duplicate()
	again.reverse()
	other.update(origin, size, again)
	assert_true(other._data == before, "the field does not depend on the order")
	# Many moved, or the layout changed: a whole bake.
	assert_eq(host.update(origin, size, _marks(12)), 32 * 32, "everything moved: whole")
	assert_eq(host.update(origin, Vector2i(40, 40), _marks(12)), 40 * 40, "a new layout: whole")


func test_rects_that_meet_are_joined() -> void:
	var rects: Array[Rect2i] = [
		Rect2i(0, 0, 4, 4), Rect2i(10, 10, 2, 2), Rect2i(3, 3, 4, 4), Rect2i(6, 6, 5, 5), Rect2i()
	]
	var joined := PainterOcclusion.joined(rects)
	assert_eq(joined.size(), 1, "a chain of rects that meet is one")
	assert_eq(joined[0], Rect2i(0, 0, 12, 12))


## Channel `ch` of the texel that holds world (x, z).
func _at(
	host: PainterOcclusion, field: PackedFloat32Array, x: float, z: float, ch: int = 0
) -> float:
	var i := int((x - host._origin.x) / PainterOcclusion.TEXEL_M)
	var j := int((z - host._origin.y) / PainterOcclusion.TEXEL_M)
	return field[(j * host._size.x + i) * PainterOcclusion.CHANNELS + ch]


func test_cover_is_half_at_the_reach() -> void:
	assert_eq(PainterOcclusion.cover(0.0, 1.0), 1.0)
	assert_almost_eq(PainterOcclusion.cover(1.0, 1.0), 0.5, 0.001)
	assert_eq(PainterOcclusion.cover(1.6, 1.0), 0.0)
	# A small footprint falls off over a texel, not over a share of its own reach.
	assert_almost_eq(PainterOcclusion.cover(0.1, 0.1), 0.5, 0.001)
	assert_gt(PainterOcclusion.cover(0.2, 0.1), 0.0, "still held half a texel past its reach")
	assert_eq(PainterOcclusion.cover(0.1 + 0.5 * PainterOcclusion.TEXEL_M, 0.1), 0.0)


func test_disc_covers_its_middle_and_stops_past_its_reach() -> void:
	var host := PainterOcclusion.new()
	var field := _field(host)
	host._disc(field, POOL, 0.0, 0.0, 1.0)
	assert_eq(_at(host, field, 0.25, 0.25), 1.0)
	assert_gt(_at(host, field, 0.75, 0.25), 0.4)
	assert_eq(_at(host, field, 3.25, 0.25), 0.0)
	assert_eq(_at(host, field, 0.25, 0.25, CORE), 0.0, "the other channel is untouched")


func test_a_footprint_at_the_maps_edge_leaves_the_fields_rim_empty() -> void:
	# The ground reads the field with a clamped edge: a footprint that reached the last row was
	# repeated outward as a streak down the screen.
	var host := PainterOcclusion.new()
	var extent := Vector2(49.0, 49.0)
	var layout := PainterOcclusion.field_layout(extent)
	host.lay_out(layout.position, Vector2i(roundi(layout.size.x), roundi(layout.size.y)))
	var field := PackedFloat32Array()
	field.resize(host._size.x * host._size.y * PainterOcclusion.CHANNELS)
	# A big crown's pool (nominal radius 4 m) standing on the map's far edge.
	host._disc(field, POOL, 0.0, extent.y * 0.5, 4.0)
	assert_gt(_at(host, field, 0.0, extent.y * 0.5), 0.9, "the disc is drawn at the edge")
	assert_gt(_at(host, field, 0.0, extent.y * 0.5 + 4.0), 0.3, "and carries on past it")
	var worst := 0.0
	var step := PainterOcclusion.CHANNELS
	for i in host._size.x:
		worst = maxf(worst, field[((host._size.y - 1) * host._size.x + i) * step])
		worst = maxf(worst, field[i * step])
	for j in host._size.y:
		worst = maxf(worst, field[j * host._size.x * step])
		worst = maxf(worst, field[(j * host._size.x + host._size.x - 1) * step])
	assert_eq(worst, 0.0, "no footprint reaches the rim the clamped edge would repeat")


func test_disc_keeps_the_maximum_of_two() -> void:
	var host := PainterOcclusion.new()
	var field := _field(host)
	host._disc(field, POOL, 0.0, 0.0, 1.0)
	var before := _at(host, field, 0.25, 0.25)
	host._disc(field, POOL, 0.5, 0.0, 0.3)
	assert_eq(_at(host, field, 0.25, 0.25), before)


func test_box_follows_its_turn() -> void:
	var host := PainterOcclusion.new()
	var field := _field(host)
	# A long box (half 2 by 0.25) along x: its far end is covered, the same distance off axis is not.
	host._draw(field, _box(POOL, 0.0, 0.0, 0.0, Vector2(2.0, 0.25), 0.3))
	assert_eq(_at(host, field, 1.75, 0.2), 1.0)
	assert_eq(_at(host, field, 0.2, 1.75), 0.0)
	var turned := _field(host)
	host._draw(turned, _box(POOL, 0.0, 0.0, PI * 0.5, Vector2(2.0, 0.25), 0.3))
	assert_eq(_at(host, turned, 0.2, 1.75), 1.0)
	assert_eq(_at(host, turned, 1.75, 0.2), 0.0)


func test_a_rounded_box_cuts_its_corners() -> void:
	var host := PainterOcclusion.new()
	var square := _field(host)
	host._draw(square, _box(POOL, 0.0, 0.0, 0.0, Vector2(2.0, 1.5), 0.1))
	var rounded := _field(host)
	host._draw(rounded, _box(POOL, 0.0, 0.0, 0.0, Vector2(2.0, 1.5), 0.1, 1.5))
	# The texel at (1.8, 1.3) is inside the square box, outside its corner rounded by 1.5 m.
	assert_eq(_at(host, square, 1.8, 1.3), 1.0)
	assert_lt(_at(host, rounded, 1.8, 1.3), 0.5, "the rounded corner is cut")
	assert_eq(_at(host, rounded, 1.8, 0.2), 1.0, "the box's end on its axis is still covered")


func test_a_tree_the_painter_does_not_grow_gets_a_round_pool() -> void:
	var host := PainterOcclusion.new()
	var field := _field(host)
	# Its foot at the origin, its crown's middle 1 m along x: the pool is a disc round (0.5, 0).
	var marks: Array = []
	var sites: Array = []
	host._tree(marks, sites, Vector3.ZERO, Vector3(1.0, 3.0, 0.0), 2.0, 6.0, 0.2)
	_lay(host, field, marks)
	assert_eq(_at(host, field, 0.3, 0.3), 1.0)
	var along := _at(host, field, 1.8, 0.1)
	var across := _at(host, field, 0.6, 1.3)
	assert_gt(along, 0.0)
	assert_almost_eq(along, across, 0.001, "as far along as across: round, not a box")
	# A GLB map (no heightfield for a dab) keeps the trunk's seam disc in the field.
	assert_true(sites.is_empty())
	assert_gt(_at(host, field, 0.1, 0.1, CORE), 0.5, "a seam at the trunk's foot")
	assert_eq(_at(host, field, 1.3, 0.3, CORE), 0.0, "the seam stays at the foot, under the pool")


func test_a_trunk_is_a_site_of_its_own_radius_and_leaves_no_seam_in_the_field() -> void:
	# On an authored terrain a trunk's foot is a site of its own radius with no CORE seam in the
	# field; large canopy crowns write a soft, reduced-weight macro-AO dome into POOL_CH while
	# small saplings write nothing into the field.
	var host := PainterOcclusion.new()
	host.all_sites = true
	var field := _field(host)
	var marks: Array = []
	var sites: Array = []
	host._tree(marks, sites, Vector3(0.5, 5.0, -0.5), Vector3(1.5, 8.0, -0.5), 2.0, 6.0, 0.22)
	assert_eq(sites.size(), 1, "the trunk is a site")
	var site: Array = sites[0]
	assert_almost_eq(float(site[PainterSites.X]), 0.5, 1.0e-5)
	assert_almost_eq(float(site[PainterSites.Z]), -0.5, 1.0e-5)
	assert_almost_eq(float(site[PainterSites.RADIUS]), 0.22, 1.0e-5, "the trunk's radius")
	assert_almost_eq(float(site[PainterSites.AT]), 5.0, 1.0e-5, "standing at its foot")
	assert_true(bool(site[PainterSites.UPRIGHT]))
	assert_eq(marks.size(), 1, "large canopy writes one soft macro-AO pool disc")
	_lay(host, field, marks)
	assert_eq(_at(host, field, 0.5, -0.5, CORE), 0.0, "the field holds no trunk seam")
	assert_between(
		_at(host, field, 1.0, -0.5, POOL),
		0.4,
		PainterOcclusion.CANOPY_POOL_WEIGHT + 0.01,
		"large canopy writes a reduced-weight soft macro-AO pool"
	)
	var small_marks: Array = []
	var small_sites: Array = []
	host._tree(
		small_marks, small_sites, Vector3(0.5, 5.0, -0.5), Vector3(0.6, 6.5, -0.5), 0.9, 2.5, 0.08
	)
	assert_true(small_marks.is_empty(), "small trees/saplings write no canopy pool")
	# Its outline on level ground: the foot is the trunk's own disc, not FOOT_SHARE of it.
	var grid := _grid(9, 0.0)
	grid.fill(5.0)
	var own := PainterSites.outline(site, grid, 9, 9, Vector2(0.5, 0.5), Vector2(2.0, 2.0))
	assert_eq(own.size(), PainterSites.OUTLINE_FLOATS)
	assert_almost_eq(own[2], 0.22, 1.0e-5, "the foot is the trunk's disc")
	assert_almost_eq(own[3], 0.22, 1.0e-5, "and the mark's radius the trunk's")
	# A tree whose trunk is not known still gets a site, by its height.
	sites.clear()
	host._tree(marks, sites, Vector3.ZERO, Vector3(1.0, 3.0, 0.0), 2.0, 8.0, 0.0)
	var guessed := PainterOcclusion.TRUNK_SHARE * 8.0
	assert_almost_eq(float(sites[0][PainterSites.RADIUS]), guessed, 1.0e-5, "by its height")


func test_a_scatter_trees_trunk_is_read_from_its_lowest_ring() -> void:
	# A trunk of radius 0.3 at (0.4, -0.2) and a crown far above it: the ring is the trunk's.
	var trunk := CylinderMesh.new()
	trunk.top_radius = 0.3
	trunk.bottom_radius = 0.3
	trunk.height = 4.0
	trunk.radial_segments = 32
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.append_from(trunk, 0, Transform3D(Basis(), Vector3(0.4, 2.0, -0.2)))
	var crown := Transform3D(Basis().scaled(Vector3.ONE * 3.0), Vector3(0, 5, 0))
	st.append_from(SphereMesh.new(), 0, crown)
	var ring := PainterBodies.trunk_of(st.commit())
	assert_almost_eq(ring.x, 0.4, 0.02)
	assert_almost_eq(ring.y, -0.2, 0.02)
	assert_almost_eq(ring.z, 0.3, 0.03, "the trunk's radius at the ground")
	assert_eq(PainterBodies.trunk_of(BoxMesh.new()), Vector3.ZERO, "not an ArrayMesh: unknown")


func test_a_small_stone_takes_a_mark_of_its_own_size_at_its_foots_height() -> void:
	var host := PainterOcclusion.new()
	var field := _field(host)
	# A stone 1.4 m by 1 m: the field holds its mark, about its own size, at its foot's height.
	var marks: Array = []
	var none: Array = []
	host._solid(marks, none, Vector3(1.0, 5.3, 0.0), 0.0, Vector3(0.7, 0.3, 0.5))
	assert_eq(marks[0][0], PainterOcclusion.BOX)
	_lay(host, field, marks)
	assert_gt(_at(host, field, 0.95, 0.1, CORE), 0.9, "a seam under the stone")
	assert_eq(_at(host, field, 0.95, 1.2, CORE), 0.0, "none half a meter off the stone")
	var weight := _at(host, field, 0.95, 0.1, PainterOcclusion.FOOT_CH + 1)
	assert_gt(weight, 0.0, "the mark knows its height")
	var foot := _at(host, field, 0.95, 0.1, PainterOcclusion.FOOT_CH) / weight
	assert_between(foot, 5.0, 5.3, "between the stone's underside and its middle")
	assert_lt(1.0 / weight, 0.6, "and reaches about the stone's own size up and down")
	# A log as thin as a stone is still a box: a round dab cannot follow it.
	var log_marks: Array = []
	host._solid(log_marks, none, Vector3.ZERO, 0.0, Vector3(0.4, 0.15, 0.15))
	assert_eq(log_marks[0][0], PainterOcclusion.BOX)
	# A grain leaves no mark at all.
	var grain: Array = []
	host._solid(grain, none, Vector3.ZERO, 0.0, Vector3(0.03, 0.03, 0.03))
	assert_true(grain.is_empty(), "no mark at all")
	assert_true(none.is_empty(), "and none of them is a site")


func test_small_stones_are_sites_and_leave_the_field_alone() -> void:
	var host := PainterOcclusion.new()
	var field := _field(host)
	# Two stones 0.5 m across and 0.6 m apart, their feet at 5 m, and a pebble beside the second.
	var marks: Array = []
	var sites: Array = []
	host._solid(marks, sites, Vector3(-0.3, 5.15, 0.0), 0.0, Vector3(0.25, 0.15, 0.25))
	host._solid(marks, sites, Vector3(0.3, 5.15, 0.0), 0.0, Vector3(0.25, 0.15, 0.25))
	host._solid(marks, sites, Vector3(0.7, 5.05, 0.0), 0.0, Vector3(0.1, 0.05, 0.1))
	assert_true(marks.is_empty(), "no footprint: the field is what it is without them")
	assert_eq(sites.size(), 3, "three sites")
	_lay(host, field, marks)
	var empty := PackedFloat32Array()
	empty.resize(field.size())
	assert_true(field == empty, "nothing written")
	var site: Array = sites[0]
	assert_eq(site.size(), PainterSites.SITE_FLOATS)
	assert_almost_eq(float(site[2]), 0.25, 1.0e-5, "its radius")
	assert_almost_eq(float(site[3]), 5.075, 1.0e-4, "between the stone's underside and its middle")
	assert_between(float(site[4]), 0.15, 0.3, "and reaches about the stone's own size up and down")


## A terrain's heights, `n` samples square and half a meter apart about the origin, rising `slope`
## meters a meter along x, and `drop` meters lower past x = 0.5.
func _grid(n: int, slope: float, drop := 0.0) -> PackedFloat32Array:
	var grid := PackedFloat32Array()
	grid.resize(n * n)
	for j in n:
		for i in n:
			var x := i * 0.5 - (n - 1) * 0.25
			grid[j * n + i] = slope * x - (drop if x > 0.5 else 0.0)
	return grid


## An empty custom array (PainterSites.append_dab's CUSTOM3).
func _customs() -> PackedFloat32Array:
	return PackedFloat32Array()


func test_a_dab_is_a_patch_of_the_terrains_own_surface() -> void:
	var n := 17
	var step := Vector2(0.5, 0.5)
	var half := Vector2(4.0, 4.0)
	# Ground that is no plane anywhere: a slope of 0.3 with every other sample 0.2 m up.
	var grid := _grid(n, 0.3)
	for k in grid.size():
		grid[k] += 0.2 * ((k % n + k / n) % 2)
	var vertices := PackedVector3Array()
	var uvs := PackedVector2Array()
	var custom := _customs()
	var indices := PackedInt32Array()
	var foot := ScatterGenerator.triangle_height(grid, n, n, (Vector2(0.6, -1.1) + half) / step)
	var site := PainterSites.site(0.6, -1.1, 0.2, foot, 0.1)
	var own := PainterSites.outline(site, grid, n, n, step, half)
	assert_eq(own.size(), PainterSites.OUTLINE_FLOATS, "an outline")
	var count := PainterSites.append_dab(
		own, site, grid, n, n, step, half, vertices, uvs, custom, indices, 6
	)
	assert_gt(count, 0, "a patch")
	assert_eq(vertices.size(), count)
	var off := 0
	var lowest := Vector2(INF, INF)
	var highest := Vector2(-INF, -INF)
	for i in count:
		var v := vertices[i]
		var on := ScatterGenerator.triangle_height(grid, n, n, (Vector2(v.x, v.z) + half) / step)
		if absf(v.y - on) > 1.0e-5:
			off += 1
		lowest = lowest.min(Vector2(v.x, v.z))
		highest = highest.max(Vector2(v.x, v.z))
		assert_eq(uvs[i], Vector2(v.x, v.z))
		assert_eq(custom[i * 4], PainterSites.BASE, "a dab's vertex")
		assert_eq(custom[i * 4 + 3], 7.0, "its stone's slot, plus one")
	assert_eq(off, 0, "every vertex lies on the terrain's surface: no lift")
	assert_eq(custom.size(), count * 4, "four floats a vertex")
	# The patch is the square the mark can reach, no more: cut, not whole cells.
	var far := PainterSites.reach(own)
	assert_almost_eq(lowest.x, own[0] - far, 1.0e-5, "cut at the reach")
	assert_almost_eq(lowest.y, own[1] - far, 1.0e-5)
	assert_almost_eq(highest.x, own[0] + far, 1.0e-5)
	assert_almost_eq(highest.y, own[1] + far, 1.0e-5)
	# The terrain's winding (front faces up: a cross product pointing down), and every triangle
	# inside one of the terrain's own (its middle is on the surface too).
	var wrong := 0
	var apart := 0
	for t in indices.size() / 3:
		var a := vertices[indices[t * 3]]
		var b := vertices[indices[t * 3 + 1]]
		var c := vertices[indices[t * 3 + 2]]
		if (b - a).cross(c - a).y >= 0.0:
			wrong += 1
		var mid := (a + b + c) / 3.0
		var on := ScatterGenerator.triangle_height(
			grid, n, n, (Vector2(mid.x, mid.z) + half) / step
		)
		if absf(mid.y - on) > 1.0e-5:
			apart += 1
	assert_eq(wrong, 0, "every triangle faces up")
	assert_eq(apart, 0, "every triangle is coplanar with the ground under it")
	assert_gt(indices.size(), 0)


## How far from outline `own`'s center its mark ends along `dir`, for a sun whose plan direction
## away from it is `away` and whose levelness is `level`.
func _ends(own: PackedFloat32Array, dir: Vector2, away: Vector2, level: float) -> float:
	var d := 0.0
	while (
		d < 3.0
		and PainterSites.value(own, own[0] + dir.x * d, own[1] + dir.y * d, away, level) > 0.0
	):
		d += 0.002
	return d


func test_a_dab_shows_a_third_of_a_stone_away_from_the_sun_and_a_sliver_elsewhere() -> void:
	var n := 17
	var step := Vector2(0.5, 0.5)
	var half := Vector2(4.0, 4.0)
	var grid := _grid(n, 0.0)
	for r: float in [0.1, 0.2, 0.3, 0.44]:
		var site := PainterSites.site(0.6, -1.1, r, 0.0, 0.5 * r)
		var own := PainterSites.outline(site, grid, n, n, step, half)
		var foot := own[2]
		assert_almost_eq(foot, PainterSites.FOOT_SHARE * r, 1.0e-5, "an unmeasured stone's foot")
		assert_true(own == PainterSites.outline(site, grid, n, n, step, half), "one function")
		assert_gt(PainterSites.value(own, own[0], own[1], Vector2.ZERO, 0.0), 0.0, "inside")
		var far := PainterSites.reach(own) - PainterSites.MARGIN_M
		for b in 8:
			var away := Vector2.RIGHT.rotated(TAU * b / 8.0)
			for level: float in [0.3, 1.0]:
				var shaded := _ends(own, away, away, level)
				var lit := _ends(own, -away, away, level)
				var across := _ends(own, away.orthogonal(), away, level)
				assert_between(
					shaded - foot, 0.5 * r, 0.85 * r, "a third of the stone, shaded side"
				)
				assert_lt(lit - foot, 0.1 * r, "a sliver toward the sun (r %.2f)" % r)
				assert_lt(across - foot, 0.1 * r, "a sliver across the sun's line (r %.2f)" % r)
				assert_lt(shaded, far, "inside the reach")
		# A sun overhead: the sliver all round.
		assert_lt(_ends(own, Vector2.RIGHT, Vector2.ZERO, 0.0) - foot, 0.1 * r)


## A stone as a frustum's side wall, 16 sides: `low` in radius at its underside (y = 0) and `high`
## at its top (y = 1), three corners a triangle.
func _frustum(low: float, high: float) -> PackedVector3Array:
	var out := PackedVector3Array()
	for k in 16:
		var a := Vector2.RIGHT.rotated(TAU * k / 16.0)
		var b := Vector2.RIGHT.rotated(TAU * (k + 1) / 16.0)
		out.append(Vector3(a.x * low, 0.0, a.y * low))
		out.append(Vector3(b.x * low, 0.0, b.y * low))
		out.append(Vector3(a.x * high, 1.0, a.y * high))
		out.append(Vector3(b.x * low, 0.0, b.y * low))
		out.append(Vector3(b.x * high, 1.0, b.y * high))
		out.append(Vector3(a.x * high, 1.0, a.y * high))
	return out


func test_a_stones_foot_is_measured_where_it_meets_the_ground() -> void:
	var box := AABB(Vector3(-0.5, 0.0, -0.5), Vector3.ONE)
	var sections := PainterSites.feet(_frustum(0.3, 0.5), box)
	assert_eq(sections.size(), PainterSites.SLICES * PainterSites.SLICE_FLOATS)
	for s in PainterSites.SLICES:
		var at := s * PainterSites.SLICE_FLOATS
		var want := 0.3 + 0.2 * (PainterSites.SLICE_FIRST + PainterSites.SLICE_STEP * s)
		assert_between(sections[at + 2], 0.97 * want, want + 1.0e-4, "the section's radius there")
		assert_almost_eq(sections[at], 0.0, 0.01, "centered")
		assert_almost_eq(sections[at + 3], 0.0, 0.01, "and round")
	assert_true(PainterSites.feet(PackedVector3Array(), box).is_empty(), "no triangles: none")
	# The stone 0.4 m across and tall, turned, a quarter of its height sunk in level ground.
	var n := 17
	var step := Vector2(0.5, 0.5)
	var half := Vector2(4.0, 4.0)
	var plain := PainterSites.site(0.6, -1.1, 0.2, 0.0, 0.2)
	var site := PainterSites.measured(plain, 0.2, 0.7, 0.4, true, sections)
	assert_almost_eq(float(site[PainterSites.BOTTOM]), -0.1, 1.0e-5, "its underside")
	var own := PainterSites.outline(site, _grid(n, 0.0), n, n, step, half)
	assert_almost_eq(own[2], (0.3 + 0.2 * 0.25) * 0.4, 0.005, "the section at the ground's height")
	assert_lt(own[2], PainterSites.FOOT_SHARE * 0.2, "narrower than its box")
	assert_almost_eq(own[3], 0.2, 1.0e-5, "the stone's radius beside it")
	# The same stone as deep in ground rising 0.5 along x: an upright stone that widens upward
	# meets the ground further out uphill.
	var slope := _grid(n, 0.5)
	var on_slope := PainterSites.site(0.6, -1.1, 0.2, 0.3, 0.2)
	var tilted := PainterSites.outline(
		PainterSites.measured(on_slope, 0.2, 0.7, 0.4, true, sections), slope, n, n, step, half
	)
	assert_gt(tilted[4], 0.008, "wider uphill")
	assert_almost_eq(tilted[5], 0.0, 0.003, "and not across the slope")
	var laid := PainterSites.outline(
		PainterSites.measured(on_slope, 0.2, 0.7, 0.4, false, sections), slope, n, n, step, half
	)
	assert_almost_eq(laid[4], 0.0, 0.003, "a stone laid along the slope: its own section")


## A log as the four side walls of a box `length` by `wide` meters and 1 m tall, turned `turn`
## about the vertical in its mesh, three corners a triangle.
func _log(length: float, wide: float, turn: float) -> PackedVector3Array:
	var out := PackedVector3Array()
	var corners: Array[Vector2] = [
		Vector2(-length, -wide),
		Vector2(length, -wide),
		Vector2(length, wide),
		Vector2(-length, wide)
	]
	for k in 4:
		var a := (corners[k] * 0.5).rotated(turn)
		var b := (corners[(k + 1) % 4] * 0.5).rotated(turn)
		out.append(Vector3(a.x, 0.0, a.y))
		out.append(Vector3(b.x, 0.0, b.y))
		out.append(Vector3(a.x, 1.0, a.y))
		out.append(Vector3(b.x, 0.0, b.y))
		out.append(Vector3(b.x, 1.0, b.y))
		out.append(Vector3(a.x, 1.0, a.y))
	return out


func test_every_body_is_a_site_on_an_authored_terrain_and_a_box_only_without_one() -> void:
	var host := PainterOcclusion.new()
	var marks: Array = []
	var sites: Array = []
	# A boulder 2 m across and a log 3 m by 0.5 m: boxes in the field where no dab can be laid.
	host._solid(marks, sites, Vector3(0.0, 5.5, 0.0), 0.0, Vector3(1.0, 0.6, 1.0))
	host._solid(marks, sites, Vector3(4.0, 5.2, 0.0), 0.3, Vector3(1.5, 0.25, 0.25))
	assert_eq(marks.size(), 2, "a GLB map's boulder and log keep their footprints")
	assert_true(sites.is_empty())
	marks.clear()
	host.all_sites = true
	host._solid(marks, sites, Vector3(0.0, 5.5, 0.0), 0.0, Vector3(1.0, 0.6, 1.0))
	host._solid(marks, sites, Vector3(4.0, 5.2, 0.0), 0.3, Vector3(1.5, 0.25, 0.25))
	host._solid(marks, sites, Vector3(8.0, 5.0, 0.0), 0.0, Vector3(0.05, 0.05, 0.05))
	assert_true(marks.is_empty(), "on an authored terrain no body writes into the field")
	assert_eq(sites.size(), 2, "the boulder and the log are sites; a pebble too small is none")
	assert_almost_eq(float(sites[0][2]), 1.0, 1.0e-5, "a round body's radius")
	assert_almost_eq(float(sites[1][2]), 0.25, 1.0e-5, "a long body's is its half width")
	assert_eq(PainterSites.radius(Vector2(1.0, 1.0)), 0.0, "a GLB map's limit stands")
	assert_eq(PainterSites.site_radius(Vector2(1.0, 1.0), true), 1.0)


func test_a_log_is_a_strip_whatever_its_box_and_its_mark_moves_by_its_width() -> void:
	# A log 3 m long and 0.5 m wide lying 35 degrees askew in its mesh: its box is fat.
	var turn := deg_to_rad(35.0)
	var soup := _log(3.0, 0.5, turn)
	var box := AABB(soup[0], Vector3.ZERO)
	for p: Vector3 in soup:
		box = box.expand(p)
	assert_lt(box.size.x, PainterSites.ASPECT * box.size.z, "its box is not a long one")
	var sections := PainterSites.feet(soup, box)
	assert_eq(sections.size(), PainterSites.SLICES * PainterSites.SLICE_FLOATS)
	var line := Vector2(sections[PainterSites.AXIS], sections[PainterSites.AXIS + 1])
	var along := Vector2.RIGHT.rotated(turn)
	assert_almost_eq(absf(line.normalized().dot(along)), 1.0, 0.01, "its sections lie along it")
	assert_between(sections[2], 0.7 * 0.25, 0.2501, "a section's radius is half its width")
	assert_almost_eq(line.length() + sections[2], 1.5, 0.01, "and its line half its length")
	var round := PainterSites.feet(_frustum(0.3, 0.5), AABB(Vector3(-0.5, 0.0, -0.5), Vector3.ONE))
	assert_eq(round[PainterSites.AXIS], 0.0, "a round body has no line")
	assert_eq(round[PainterSites.AXIS + 1], 0.0)
	# On level ground: the outline's radius is the log's half width, and the mark's away part is
	# a third of that width whichever way the sun stands to the log.
	var n := 33
	var step := Vector2(0.5, 0.5)
	var half := Vector2(8.0, 8.0)
	var r := PainterSites.body_radius(Vector2(box.size.x, box.size.z) * 0.5)
	var plain := PainterSites.site(0.5, -1.0, r, 0.0, 0.5)
	var site := PainterSites.measured(plain, 0.5, 0.0, 1.0, true, sections)
	var own := PainterSites.outline(site, _grid(n, 0.0), n, n, step, half)
	assert_between(own[3], 0.7 * 0.25, 0.2501, "the mark's radius is the log's half width")
	var axis := Vector2(own[10], own[11])
	assert_almost_eq(axis.length() + own[2], 1.5, 0.02, "the foot is a strip the log's length")
	var across := axis.normalized().orthogonal()
	var foot := own[2]
	var shaded := _ends(own, across, across, 0.3)
	assert_between(shaded - foot, 0.5 * own[3], 0.85 * own[3], "a third of its WIDTH, shaded side")
	assert_lt(_ends(own, -across, across, 0.3) - foot, 0.1 * own[3], "a sliver toward the sun")
	var end := _ends(own, axis.normalized(), axis.normalized(), 0.3)
	assert_between(end - 1.5, 0.5 * own[3], 0.85 * own[3], "past its end by its width's share")
	assert_lt(_ends(own, across, axis.normalized(), 0.3) - foot, 0.1 * own[3], "a sliver beside it")
	assert_lt(shaded, PainterSites.round_reach(own), "inside the patch's reach of the line")
	# Its patch is the ground near the strip, not the square round its length.
	var vertices := PackedVector3Array()
	var uvs := PackedVector2Array()
	var custom := _customs()
	var indices := PackedInt32Array()
	PainterSites.append_dab(
		own, site, _grid(n, 0.0), n, n, step, half, vertices, uvs, custom, indices
	)
	var area := 0.0
	for t in range(0, indices.size(), 3):
		var a := vertices[indices[t]]
		area += 0.5 * (vertices[indices[t + 1]] - a).cross(vertices[indices[t + 2]] - a).length()
	var reach := PainterSites.reach(own)
	assert_lt(area, 0.6 * 4.0 * reach * reach, "well under the square of its reach")
	for v: Vector3 in vertices:
		var d := Vector2(v.x - own[0], v.z - own[1])
		d -= axis * clampf(d.dot(axis) / axis.length_squared(), -1.0, 1.0)
		assert_lt(d.length(), PainterSites.round_reach(own) + 1.5, "near the strip")


func test_a_large_bodys_whole_cells_share_their_corners() -> void:
	var n := 33
	var step := Vector2(0.25, 0.25)
	var half := Vector2(4.0, 4.0)
	var grid := _grid(n, 0.3)
	for k in grid.size():
		grid[k] += 0.05 * ((k % n + k / n) % 3)
	var site := PainterSites.site(0.1, -0.2, 1.0, 0.0, 0.6)
	var own := PainterSites.outline(site, grid, n, n, step, half)
	var vertices := PackedVector3Array()
	var uvs := PackedVector2Array()
	var custom := _customs()
	var indices := PackedInt32Array()
	PainterSites.append_dab(own, site, grid, n, n, step, half, vertices, uvs, custom, indices, 2)
	# A whole cell is two triangles (its corners 0 1 3, then 1 2 3); the corners they use are one
	# vertex a sample, shared with the whole cells beside it (not four a cell).
	var whole := 0
	var corners := {}
	var places := {}
	for t in range(0, indices.size() - 3, 3):
		var a := vertices[indices[t]]
		var b := vertices[indices[t + 1]]
		var c := vertices[indices[t + 2]]
		if not (is_equal_approx(b.x - a.x, step.x) and is_equal_approx(c.z - a.z, step.y)):
			continue
		if indices[t + 3] != indices[t + 1] or indices[t + 5] != indices[t + 2]:
			continue
		whole += 1
		for k: int in [t, t + 1, t + 2, t + 4]:
			corners[indices[k]] = true
			places[vertices[indices[k]]] = true
	assert_gt(whole, 100, "a 1 m body's patch is mostly whole cells")
	assert_lt(corners.size(), 2 * whole, "its whole cells share their corners")
	assert_eq(corners.size(), places.size(), "one vertex a corner's place")
	# Shared, a corner is the sample itself: on the ground, with its own loss and the slot.
	for i in vertices.size():
		var v := vertices[i]
		var on := ScatterGenerator.triangle_height(grid, n, n, (Vector2(v.x, v.z) + half) / step)
		assert_almost_eq(v.y, on, 1.0e-5)
		assert_eq(uvs[i], Vector2(v.x, v.z))
		assert_eq(custom[i * 4 + 3], 3.0)


func test_a_dab_ends_at_a_ledge_and_a_stone_off_the_ground_has_none() -> void:
	var n := 17
	var vertices := PackedVector3Array()
	var uvs := PackedVector2Array()
	var custom := _customs()
	var indices := PackedInt32Array()
	var step := Vector2(0.5, 0.5)
	var half := Vector2(4.0, 4.0)
	# The ground drops 3 m past x = 0.5; the stone stands 0.2 m before the edge.
	var site := PainterSites.site(0.3, 0.0, 0.2, 0.0, 0.1)
	var grid := _grid(n, 0.0, 3.0)
	var own := PainterSites.outline(site, grid, n, n, step, half)
	PainterSites.append_dab(own, site, grid, n, n, step, half, vertices, uvs, custom, indices)
	var below := 0
	for i in vertices.size():
		if vertices[i].y < -0.5:
			below += 1
			assert_gt(custom[i * 4 + 1], 3.0, "the value is lost down the face")
	assert_gt(below, 0, "some of the patch lies past the edge")
	# A stone whose foot is 5 m above this ground (it stands on something else).
	var before := vertices.size()
	var high := PainterSites.site(-2.0, 0.0, 0.2, 5.0, 0.1)
	var none := PainterSites.outline(high, grid, n, n, step, half)
	assert_true(none.is_empty(), "no outline")
	assert_eq(
		PainterSites.append_dab(none, high, grid, n, n, step, half, vertices, uvs, custom, indices),
		0
	)
	assert_eq(vertices.size(), before, "nothing added")


func test_the_dabs_host_builds_what_changed_and_nothing_else() -> void:
	var doc := MapDocument.create_flat(Vector2i(20, 20), "grass", "test", 7)
	var map := Node3D.new()
	add_child_autofree(map)
	var terrain := AuthoredTerrain.new()
	terrain.name = "AuthoredTerrain"
	terrain.document = doc
	map.add_child(terrain)
	var material := ShaderMaterial.new()
	var dabs := PainterDabs.new()
	var outside := doc.extent_m().x
	var sites: Array = [
		PainterSites.site(1.0, 1.0, 0.2, 0.0, 0.1),
		PainterSites.site(-3.0, -3.0, 0.15, 0.0, 0.1),
		PainterSites.site(outside, 0.0, 0.2, 0.0, 0.1),
	]
	assert_eq(dabs.sync(map, terrain, material, sites), 3, "the first sync builds every site")
	assert_eq(dabs.counts(), Vector2i(3, 2), "the two on the map have a dab")
	var holder := dabs.holder()
	assert_eq(holder.get_child_count(), 2, "one mesh a cell")
	var node := holder.get_child(0) as MeshInstance3D
	assert_gt(node.mesh.surface_get_array_len(0), 8, "a patch of the terrain's samples")
	assert_true(node.mesh.surface_get_format(0) & Mesh.ARRAY_FORMAT_CUSTOM3 != 0, "with the slots")
	assert_eq(node.mesh.surface_get_format(0) & Mesh.ARRAY_FORMAT_CUSTOM0, 0, "not the lobes")
	var lobes := material.get_shader_parameter(PainterDabs.LOBES_PARAM) as ImageTexture
	assert_not_null(lobes, "the stones' outlines are a texture of the dabs' shader")
	var first := PainterSites.outline(
		sites[0],
		TerrainMeshBuilder.collision_heights(doc),
		doc.samples_x(),
		doc.samples_z(),
		doc.sample_step(),
		doc.extent_m() * 0.5
	)
	var texel := lobes.get_image().get_pixel(0, 0)
	assert_almost_eq(texel.r, first[0], 1.0e-5, "slot 0: the first stone's outline")
	assert_almost_eq(texel.b, first[2], 1.0e-5, "its foot's radius")
	assert_almost_eq(texel.a, first[3], 1.0e-5, "and the stone's")
	assert_eq(node.material_override, material, "drawn with the material it is handed")
	assert_eq(node.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
	# The same sites again (a rebuild of the field for anything else, the sun turning): nothing.
	assert_eq(dabs.sync(map, terrain, material, sites.duplicate()), 0, "nothing built")
	assert_eq(dabs.uploaded, 2, "and nothing uploaded")
	# The ground is edited under the first stone alone.
	var at := doc.world_to_sample(Vector2(1.0, 1.0))
	var heights := doc.heights.duplicate()
	heights[floori(at.y) * doc.samples_x() + floori(at.x)] += 0.02
	doc.heights = heights
	dabs.mark(Rect2i(Vector2i(floori(at.x), floori(at.y)), Vector2i(1, 1)))
	assert_eq(dabs.sync(map, terrain, material, sites.duplicate()), 1, "that stone's dab alone")
	assert_eq(dabs.uploaded, 3, "its cell alone")
	# One stone goes and one comes.
	sites.remove_at(1)
	sites.append(PainterSites.site(1.5, 1.2, 0.2, 0.0, 0.1))
	assert_eq(dabs.sync(map, terrain, material, sites), 1, "the new stone alone")
	assert_eq(dabs.counts(), Vector2i(3, 2))
	var taken := dabs.lobe_image().get_pixel(PainterDabs.LOBE_TEXELS, 0)
	assert_almost_eq(taken.g, 1.2, 1.0e-5, "in the slot freed")
	assert_eq(dabs.built, 5)
	# The terrain built again on the same heights: nothing; on new heights: everything.
	dabs.mark(Rect2i())
	assert_eq(dabs.sync(map, terrain, material, sites), 0, "the same heights: nothing")
	heights = doc.heights.duplicate()
	for k in heights.size():
		heights[k] += 0.01
	doc.heights = heights
	dabs.mark(Rect2i())
	assert_eq(dabs.sync(map, terrain, material, sites), 3, "new heights: every site")
	dabs.clear()
	assert_null(dabs.holder(), "cleared")


func test_the_dabs_host_finds_an_edit_by_cell_and_a_moved_stone_by_its_turn() -> void:
	var doc := MapDocument.create_flat(Vector2i(40, 40), "grass", "test", 7)
	var map := Node3D.new()
	add_child_autofree(map)
	var terrain := AuthoredTerrain.new()
	terrain.name = "AuthoredTerrain"
	terrain.document = doc
	map.add_child(terrain)
	var material := ShaderMaterial.new()
	var dabs := PainterDabs.new()
	# Stones in two cells of dabs, 18 m apart.
	var sites: Array = [
		PainterSites.site(-9.0, 1.0, 0.2, 0.0, 0.1),
		PainterSites.site(-8.0, 1.5, 0.15, 0.0, 0.1),
		PainterSites.site(9.0, 1.0, 0.2, 0.0, 0.1),
	]
	assert_eq(dabs.sync(map, terrain, material, sites), 3)
	assert_eq(dabs.uploaded, 2, "two cells")
	# The ground is edited round the third stone: it alone is looked up and laid again.
	var at := doc.world_to_sample(Vector2(9.0, 1.0))
	var heights := doc.heights.duplicate()
	heights[floori(at.y) * doc.samples_x() + floori(at.x)] += 0.02
	doc.heights = heights
	dabs.mark(Rect2i(Vector2i(floori(at.x), floori(at.y)), Vector2i(2, 2)))
	assert_eq(dabs.sync(map, terrain, material, sites.duplicate()), 1, "the stone on the edit")
	assert_eq(dabs.uploaded, 3, "its cell alone")
	# The second stone's foot moves (the ground under it, set again): the same place, its turn.
	var again := sites.duplicate()
	again[1] = PainterSites.site(-8.0, 1.5, 0.15, 0.02, 0.1)
	assert_eq(dabs.sync(map, terrain, material, again), 1, "the stone that changed")
	assert_eq(dabs.uploaded, 4)
	assert_eq(dabs.counts(), Vector2i(3, 3))
	assert_eq(dabs.outlines().size(), 3)
	dabs.clear()


func test_a_boulder_keeps_its_seam_and_a_stone_gets_one_its_size() -> void:
	var boulder := PainterOcclusion.solid_reach(Vector2(1.0, 1.0))
	assert_almost_eq(boulder.x, PainterOcclusion.SEAM_M, 0.001)
	assert_almost_eq(boulder.y, 0.45 + 0.35 * sqrt(2.0), 0.001)
	var stone := PainterOcclusion.solid_reach(Vector2(0.2, 0.3))
	assert_almost_eq(stone.x, 0.1, 0.001, "half its narrower half")
	assert_almost_eq(stone.y, 0.2, 0.001, "and a pool no wider than the stone")


func test_a_mesh_of_three_stones_is_three_islands() -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for at: Vector3 in [Vector3(0, 0, 0), Vector3(1.0, 0, 0.2), Vector3(0.4, 0, 1.1)]:
		_tetra(st, at, 0.2)
	# A shell inside the first stone: the same footprint, not a fourth.
	_tetra(st, Vector3(0.02, 0, 0.02), 0.1)
	var bodies := PainterBodies.islands(st.commit())
	assert_eq(bodies.size(), 3)
	for body: AABB in bodies:
		assert_lt(maxf(body.size.x, body.size.z), 0.5, "each its own stone's size")
	var one := SurfaceTool.new()
	one.begin(Mesh.PRIMITIVE_TRIANGLES)
	_tetra(one, Vector3.ZERO, 1.0)
	assert_eq(PainterBodies.islands(one.commit()).size(), 1)
	assert_eq(PainterBodies.islands(BoxMesh.new()).size(), 1, "not an ArrayMesh: its box")


func test_stones_set_side_by_side_stay_apart_though_their_boxes_overlap() -> void:
	# The core library's stone cluster: five stones whose boxes overlap at the corners. Joined on
	# any overlap they were one box, and its mark a meter-wide oval round the group.
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for at: Vector3 in [Vector3(0, 0, 0), Vector3(0.5, 0, 0.5), Vector3(0.5, 0, -0.1)]:
		_tetra(st, at, 0.3)
	var bodies := PainterBodies.islands(st.commit())
	assert_eq(bodies.size(), 3)
	for body: AABB in bodies:
		assert_almost_eq(body.size.x, 0.6, 0.001, "each its own stone's box")
	var a := Rect2(0.0, 0.0, 1.0, 1.0)
	assert_false(PainterBodies.nested(a, Rect2(0.8, 0.8, 1.0, 1.0)), "a corner's overlap")
	assert_false(PainterBodies.nested(a, Rect2(2.0, 0.0, 1.0, 1.0)), "apart")
	assert_true(PainterBodies.nested(a, Rect2(0.2, 0.2, 0.4, 0.4)), "a shell inside")
	assert_true(PainterBodies.nested(a, Rect2(0.7, 0.2, 0.5, 0.4)), "a chip, more in than out")
	assert_true(PainterBodies.nested(a, Rect2(0.5, 0.0, 0.0, 1.0)), "a flat sheet inside")


## A tetrahedron of half size `r` standing at `at`, as four unshared triangles (a flat-shaded mesh).
func _tetra(st: SurfaceTool, at: Vector3, r: float) -> void:
	var p := [
		at + Vector3(-r, 0, -r),
		at + Vector3(r, 0, -r),
		at + Vector3(0, 0, r),
		at + Vector3(0, r, 0)
	]
	for face: Array in [[0, 1, 2], [0, 1, 3], [1, 2, 3], [2, 0, 3]]:
		for k: int in face:
			st.add_vertex(p[k])


func test_a_trunk_seam_is_a_small_dab_that_grows_with_the_tree() -> void:
	# It shows in the sun too, so it stays well under a meter for a common tree (a meter-wide seam
	# reads as a gray plate beside the trunk).
	assert_lt(PainterOcclusion.trunk_seam(10.0), 0.6)
	assert_gt(PainterOcclusion.trunk_seam(20.0), PainterOcclusion.trunk_seam(4.0))
	var sapling := PainterOcclusion.trunk_seam(2.0)
	assert_gt(sapling, PainterOcclusion.TEXEL_M * 0.5, "a sapling still has one")


func test_a_rectangle_fits_its_own_turned_rectangle_with_soft_corners() -> void:
	var turn := deg_to_rad(30.0)
	var u := Vector2(cos(turn), sin(turn))
	var v := Vector2(-u.y, u.x)
	var points := PackedVector2Array()
	for s: Vector2 in [Vector2(-3, -2), Vector2(3, -2), Vector2(3, 2), Vector2(-3, 2)]:
		points.append(Vector2(10, 5) + u * s.x + v * s.y)
	var fit := PainterFootprint.fit(points)
	var half: Vector2 = fit["half"]
	assert_almost_eq((fit["center"] as Vector2).distance_to(Vector2(10, 5)), 0.0, 0.001)
	assert_almost_eq(maxf(half.x, half.y), 3.0, 0.001)
	assert_almost_eq(minf(half.x, half.y), 2.0, 0.001)
	assert_almost_eq(sin(2.0 * (float(fit["yaw"]) - turn)), 0.0, 0.001, "its own turn")
	assert_almost_eq(float(fit["corner"]), PainterFootprint.MIN_CORNER_M, 0.001)


func test_a_round_plan_fits_a_disc() -> void:
	var points := PackedVector2Array()
	for i in 24:
		points.append(Vector2.from_angle(TAU * i / 24.0) * 3.0)
	var fit := PainterFootprint.fit(points)
	var half: Vector2 = fit["half"]
	assert_almost_eq(half.x, half.y, 0.15)
	assert_gt(float(fit["corner"]), 0.95 * minf(half.x, half.y), "rounded about right round")
	var hexagon := PackedVector2Array()
	for i in 6:
		hexagon.append(Vector2.from_angle(TAU * i / 6.0) * 2.6)
	var hex := PainterFootprint.fit(hexagon)
	var hex_half: Vector2 = hex["half"]
	assert_gt(
		float(hex["corner"]), 0.85 * minf(hex_half.x, hex_half.y), "a hex tower is about round"
	)
	assert_true(PainterFootprint.fit(PackedVector2Array([Vector2.ZERO, Vector2.ONE])).is_empty())


func test_a_structure_footprint_is_its_walls_feet_not_its_roof_or_yard() -> void:
	var root := Node3D.new()
	add_child_autofree(root)
	# Walls 6 by 4 at x 10, z 0 up to 2.5 m; a roof 1 m wider each side from 2.5 to 4 m.
	var faces := PackedVector3Array()
	for y: float in [0.0, 2.5]:
		faces.append_array(_ring(Vector2(10, 0), Vector2(3, 2), y))
	for y: float in [2.5, 4.0]:
		faces.append_array(_ring(Vector2(10, 0), Vector2(4, 3), y))
	var body := StaticBody3D.new()
	body.name = "Collision"
	var collision := CollisionShape3D.new()
	collision.name = "CollisionShape3D"
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(faces)
	collision.shape = shape
	body.add_child(collision)
	root.add_child(body)
	# The yard's skirt, 14 m across: left out.
	var yard := MeshInstance3D.new()
	yard.name = "dressing_ground"
	var plane := PlaneMesh.new()
	plane.size = Vector2(14, 14)
	yard.mesh = plane
	root.add_child(yard)
	var plan := PainterFootprint.of_structure(root)
	var half: Vector2 = plan["half"]
	assert_almost_eq((plan["center"] as Vector2).distance_to(Vector2(10, 0)), 0.0, 0.001)
	assert_almost_eq(maxf(half.x, half.y), 3.0, 0.001, "the walls, not the roof's overhang")
	assert_almost_eq(minf(half.x, half.y), 2.0, 0.001)
	assert_almost_eq(float(plan["height"]), 4.0, 0.001)
	# Without collision the meshes' bounds stand in, still without the yard.
	root.remove_child(body)
	body.free()
	var walls := MeshInstance3D.new()
	walls.name = "wall_plaster"
	var box := BoxMesh.new()
	box.size = Vector3(6, 2.5, 4)
	walls.mesh = box
	walls.position = Vector3(10, 1.25, 0)
	root.add_child(walls)
	var bounds := PainterFootprint.of_structure(root)
	var bounds_half: Vector2 = bounds["half"]
	assert_almost_eq(maxf(bounds_half.x, bounds_half.y), 3.0, 0.001, "the yard is left out")


func test_a_pool_reaches_further_for_a_larger_taller_building_and_differs_by_structure() -> void:
	var hut := PainterFootprint.reach(Vector2(2.5, 2.0), 4.0, "Structure_1")
	var barn := PainterFootprint.reach(Vector2(5.0, 3.5), 8.0, "Structure_1")
	assert_gt(barn, hut, "a barn's pool reaches further than a hut's")
	var spread := PainterFootprint.REACH_SPREAD
	for key in ["Structure_1", "Structure_2", "Structure_3"]:
		var r := PainterFootprint.reach(Vector2(2.5, 2.0), 4.0, key)
		assert_between(
			r,
			PainterFootprint.REACH_MIN_M * (1.0 - spread),
			PainterFootprint.REACH_MAX_M * (1.0 + spread)
		)
	var a := PainterFootprint.reach(Vector2(2.5, 2.0), 4.0, "Structure_1")
	var b := PainterFootprint.reach(Vector2(2.5, 2.0), 4.0, "Structure_2")
	assert_ne(a, b, "two huts of one plan are not the same")


## The four sides of a box (half extents `half` round `center`) at height `y` as two triangles each
## (only the vertices matter to the footprint).
func _ring(center: Vector2, half: Vector2, y: float) -> PackedVector3Array:
	var out := PackedVector3Array()
	for s: Vector2 in [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1)]:
		out.append(Vector3(center.x + s.x * half.x, y, center.y + s.y * half.y))
	for s: Vector2 in [Vector2(-1, -1), Vector2(1, 1), Vector2(-1, 1)]:
		out.append(Vector3(center.x + s.x * half.x, y, center.y + s.y * half.y))
	return out


func test_every_mood_has_the_grounding_numbers_in_range() -> void:
	var sheet := PainterSheet.load_sheet("core")
	for mood in MOODS:
		for key in [
			"occ-pool", "occ-core", "occ-dark", "occ-soil", "occ-cool", "occ-shade", "base-dark"
		]:
			var v := PainterSheet.number(sheet, mood, key, 30.0)
			assert_between(v, 0.0, 1.0, "%s %s" % [mood, key])
		assert_eq(
			PainterSheet.number(sheet, "winter", "occ-soil", 30.0), 0.0, "snow bases take no soil"
		)


func test_the_yard_wash_grounds_as_the_ground_does() -> void:
	# The yard wash repeats the ground's contact rule (the pool in the shade only, the seam leaning
	# down-sun); its constants must stay the ground's.
	var ground := _constants("res://painter/shaders/painter_ground_body.gdshaderinc")
	var yard := _constants("res://painter/shaders/painter_yard_ground.gdshader")
	for key in ["SHADE_DEEP", "SEAM_LIT", "SEAM_LEAN_M"]:
		assert_true(ground.has(key), "the ground declares %s" % key)
		assert_eq(yard.get(key, -1.0), ground.get(key, -2.0), "the yard's %s is the ground's" % key)
	var deep := float(ground.get("SHADE_DEEP", 0.0))
	assert_between(deep, 0.5, 1.0, "the pool is a step below the shade")


## The `const float NAME = value;` lines of a shader's source.
func _constants(path: String) -> Dictionary:
	var out := {}
	var rx := RegEx.create_from_string("(?m)^const float (\\w+) = ([0-9.]+);")
	for m in rx.search_all(FileAccess.get_file_as_string(path)):
		out[m.get_string(1)] = float(m.get_string(2))
	return out
