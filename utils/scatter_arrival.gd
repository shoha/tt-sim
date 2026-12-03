class_name ScatterArrival
extends RefCounted

## How scatter arrives under a brush and how it leaves: the motion of AuthoredScatter's grow-in
## (a cell's new rows) and of ScatterShrink's shrink-out (its removed rows). The user's pick from
## the brushland feel probe, "STAGED + LIFE" (review board item brushland-motion, 2026-10-20;
## docs/systems/scatter.md "Arrival motion").
##
## Staged. A species waits by its palette size class before it starts: large at once, then
## medium, small and ground cover STAGE_STEP apart, so the painted thing arrives first and the
## floor answers it. Only a brush landing is staged (one that carries its brush centre,
## ScatterRegen "Brush centres"); a direct rebuild (a prop placed or removed, an undo of props)
## starts at once, so a rock the Place tool puts down shows under the cursor straight away.
##
## Life. A plant grows with a back-out ease that peaks about 10 percent over full size, each
## instance after a ripple delay of RIPPLE_SECONDS_PER_M per metre from the brush centre (at most
## RIPPLE_MAX_SECONDS). Each wind instance works its size out in the shader
## (wind_foliage_grow.gdshaderinc) from two per-node instance uniforms, so the ripple costs the
## CPU one uniform write per node per frame, as the plain grow-in did. Rocks, whose materials have
## no such uniform, drop in from above and rebound, each instance through its own MultiMesh
## transform after its own delay; a grow node holds a few rocks, so that is a few transform writes
## a frame while they fall. Shrink-outs are staged the same way: plants swell a little and
## collapse, rippling, and rocks hop and sink.
##
## No restart. A row's stage and ripple delays are fixed when it first appears: new rows get their
## own grow node and tween, and a later landing that keeps them leaves that node running
## (AuthoredScatter._refresh_growing), so the provisional landings a held brush brings about
## every ScatterRegen.LIVE_INTERVAL_MSEC never start a row over. A row removed mid-arrival shrinks
## from the size (or height) it had reached (as_shown).
##
## Each peer animates its own rebuilds from its own landings; nothing here is networked.

## Seconds between one size class's start and the next's (large, medium, small, ground).
const STAGE_STEP := 0.12
## The ripple: seconds of delay per metre from the brush centre (about 17 m/s), and the longest.
const RIPPLE_SECONDS_PER_M := 0.06
const RIPPLE_MAX_SECONDS := 0.35
## Seconds one plant instance takes to grow in (the back ease needs a little longer than a cubic
## for its overshoot to read) and to swell and collapse. At least half a second each (card
## release-rock-wet): what a released stroke changes settles in calmly, and at 0.42 / 0.3 s a
## bush's first frames carried most of its change (a pop in a 70 fps film).
const LIFE_GROW_SECONDS := 0.6
const LIFE_SHRINK_SECONDS := 0.55
## A settle's shrink (card water-ring round 4): while a released Water stroke's give-way still holds
## the plants (WaterGrid.plants_on), the instances the finished scatter drops ease out over this
## long without the swell (shaders/wind_foliage_grow.gdshaderinc, grow_clock.y below -SETTLE_MARK),
## so a tuft the held rule kept goes as the held ones went instead of collapsing in two frames.
const SETTLE_SHRINK_SECONDS := 0.55
const SETTLE_MARK := 100.0
## A settle's recede (card water-ring-recede): each dropped instance waits by its reach to the water
## (water_reach, the held bed's edge), SETTLE_STAGGER_SECONDS over SETTLE_REACH_STEP *
## SETTLE_REACH_STEPS metres, nearest first, instead of rippling from the brush centre (whose lip
## tufts all sat near RIPPLE_MAX_SECONDS and went together). Mirrored by GROW_REACH_* in
## wind_foliage_grow.gdshaderinc.
const SETTLE_STAGGER_SECONDS := 0.4
const SETTLE_REACH_STEP := 0.5
const SETTLE_REACH_STEPS := 8
const SETTLE_REACH_BED := 0.3
## The back ease's constant: about 10 percent past full size. Mirrored by GROW_BACK in
## wind_foliage_grow.gdshaderinc.
const BACK := 1.70158
## A rock's drop: its height times ROCK_DROP_FRACTION within the bounds, over ROCK_DROP_SECONDS,
## the last ROCK_SETTLE share of which is a rebound of ROCK_REBOUND of the drop. The rock grows
## from nothing to its size over the first ROCK_GROW_SHARE of the drop (rock_size), so it never
## shows whole in one frame: a boulder that appeared at its drop height was the largest single-
## frame change after a water stroke's release (card release-rock-wet, f_confluence +0.32 s).
const ROCK_DROP_FRACTION := 0.6
const ROCK_DROP_MIN_M := 0.3
const ROCK_DROP_MAX_M := 1.2
const ROCK_DROP_SECONDS := 0.6
const ROCK_SETTLE := 0.35
const ROCK_REBOUND := 0.08
const ROCK_GROW_SHARE := 0.8
## A rock's leave: it sinks into the ground over ROCK_SINK_SECONDS by a sine ease, no hop (the
## 0.3 s back ease read as the boulder vanishing, card release-rock-wet c_river_fall).
const ROCK_SINK_SECONDS := 0.6
const WAVE_UNIFORM := &"grow_wave"
const CLOCK_UNIFORM := &"grow_clock"
const GROW_UNIFORM := &"grow"
## A re-seat (card release-rock-wet round 2): an instance that stays (same row key) but whose row a
## landing changed, a tree or bush the settled landing moved onto the carved ground, or a rock the
## keeper turns into a prop bedded lower (RockKeeper), eases from its old transform to its new one
## over RESEAT_SECONDS by a smoothstep instead of jumping in one frame (f_confluence's boulder at
## +0.32 s and c_river_fall's crown and bushes at +0.24 s, 6 to 8k pixels in one 70 fps frame). Only
## the large and medium stages (trees, shrubs, boulders): ground cover is many rows a frame and a
## small step there does not read. At most RESEAT_MAX instances per asset and cell; the rest snap.
const RESEAT_SECONDS := 0.6
const RESEAT_MAX_STAGE := 1
const RESEAT_MAX := 256
const _SIZE_CLASSES := ["large", "medium", "small", "ground"]
const _HIDDEN := Basis(Vector3.ZERO, Vector3.ZERO, Vector3.ZERO)

## For measurement and side-by-side films only: today's motion before this one (everything at
## once, a cubic ease over AuthoredScatter.grow_seconds, rocks rising out of the ground).
static var classic: bool = false
## True while a released Water stroke's give-way holds the plants (WaterGrid.plants_on, which sets
## it): the shrinks started then are a settle's (SETTLE_SHRINK_SECONDS). Set from WaterGrid so this
## class names nothing beyond utils (the start-up script graph).
static var settling: bool = false


## A species' stage from its palette size class: large 0, medium 1, small 2, ground 3; an
## unknown class counts as medium.
static func stage_of(size_class: String) -> int:
	var found := _SIZE_CLASSES.find(size_class)
	return found if found >= 0 else 1


## The stage of a palette asset (stage_of its manifest size class).
static func stage_for(asset_id: String, root: String) -> int:
	return stage_of(String(PaletteLibrary.asset(asset_id, root).get("size_class", "")))


## Seconds a species of `stage` waits on a brush landing before it starts.
static func stage_delay(stage: int) -> float:
	return 0.0 if classic else float(maxi(stage, 0)) * STAGE_STEP


## The re-seat's pairs: for each instance i of a settled node (`order`: instance -> row index of
## `rows`, `keys` their row keys) whose key `from_rows` also holds with a different row, [i, the old
## row, the new row]; keys in `skip` (hidden in water) are left alone. At most RESEAT_MAX. Pure.
static func reseat_pairs(
	order: PackedInt32Array,
	keys: PackedInt64Array,
	rows: PackedFloat32Array,
	from_rows: PackedFloat32Array,
	skip: Callable = Callable()
) -> Array:
	var pairs: Array = []
	if classic or from_rows.size() < MapDocument.ROW_STRIDE:
		return pairs
	var from_at := {}
	var from_keys := ScatterRows.row_keys(from_rows.to_byte_array().to_int32_array())
	for r in from_keys.size():
		from_at[from_keys[r]] = r
	for i in order.size():
		var key := keys[order[i]]
		if not from_at.has(key) or (skip.is_valid() and skip.call(key)):
			continue
		var a := PropRows.row_at(from_rows, from_at[key])
		var b := PropRows.row_at(rows, order[i])
		if a == b:
			continue
		pairs.append([i, a, b])
		if pairs.size() >= RESEAT_MAX:
			break
	return pairs


## The row between old row `a` and new row `b` at share `t` of the re-seat (smoothstep): position
## and scale interpolated, rotation slerped, the rest (the row's identity) b's. Pure.
static func reseat_row(
	a: PackedFloat32Array, b: PackedFloat32Array, t: float
) -> PackedFloat32Array:
	var s := clampf(t, 0.0, 1.0)
	s = s * s * (3.0 - 2.0 * s)
	var out := b.duplicate()
	for k in [0, 1, 2, 7]:
		out[k] = lerpf(a[k], b[k], s)
	var qa := Quaternion(a[3], a[4], a[5], a[6])
	var qb := Quaternion(b[3], b[4], b[5], b[6])
	if qa.length_squared() > 0.0 and qb.length_squared() > 0.0:
		var q := qa.normalized().slerp(qb.normalized(), s)
		out[3] = q.x
		out[4] = q.y
		out[5] = q.z
		out[6] = q.w
	return out


## Eases the settled instances of `asset_id` in `cell` of AuthoredScatter `scatter` from where
## `from_rows` drew them (same row keys) to their rows now, over RESEAT_SECONDS: RockKeeper's kept
## rocks, moved from the scatter into the props at their bedded seat. Only large and medium species,
## only inside the tree. A rebuild or free of the node mid-ease ends it (the rebuild draws the rows
## as they are, so an undo lands exactly). Not for the scatter's own staying rows: tree_settle eases
## those, and a second writer slid a birch for 0.6 s (round 3 film). Returns the instances eased.
static func reseat(
	scatter: Node, cell: Vector2i, asset_id: String, from_rows: PackedFloat32Array
) -> int:
	if from_rows.is_empty() or not scatter.is_inside_tree():
		return 0
	var nodes: Dictionary = scatter.get("_nodes")
	var node: MultiMeshInstance3D = nodes.get(cell, {}).get(asset_id)
	var cells: Dictionary = scatter.get("_cells")
	var rows: PackedFloat32Array = cells.get(cell, {}).get(asset_id, PackedFloat32Array())
	var orders: Dictionary = scatter.get("_orders")
	var order: PackedInt32Array = orders.get(cell, {}).get(asset_id, PackedInt32Array())
	if node == null or node.multimesh == null or rows.is_empty():
		return 0
	if order.size() != node.multimesh.instance_count:
		return 0
	if stage_for(asset_id, String(scatter.get("palette_root"))) > RESEAT_MAX_STAGE:
		return 0
	var keys := ScatterRows.row_keys(rows.to_byte_array().to_int32_array())
	var hidden: Object = scatter.get("hidden")
	var skip := Callable()
	if hidden != null:
		skip = func(key: int) -> bool: return hidden.call("has_key", cell, asset_id, key)
	var pairs := reseat_pairs(order, keys, rows, from_rows, skip)
	if pairs.is_empty():
		return 0
	var multimesh := node.multimesh
	reseat_write(multimesh, pairs, 0.0)
	# The step holds the node by id, not by reference: an undo or a rebuild may free it mid-ease, and
	# a lambda whose captured node is freed raises an engine error on every later call.
	var node_id := node.get_instance_id()
	var step := func(t: float) -> void:
		var live := instance_from_id(node_id) as MultiMeshInstance3D
		if live != null and live.multimesh == multimesh:
			reseat_write(multimesh, pairs, t)
	scatter.create_tween().tween_method(step, 0.0, 1.0, RESEAT_SECONDS)
	return pairs.size()


## Writes the re-seat's `pairs` (reseat_pairs) into `multimesh` at share `t`.
static func reseat_write(multimesh: MultiMesh, pairs: Array, t: float) -> void:
	for pair: Array in pairs:
		var row := reseat_row(pair[1], pair[2], t)
		multimesh.set_instance_transform(pair[0], ScatterRows.row_transform(row, 0))


## The ripple delay of an instance `distance` metres from the brush centre.
static func ripple_delay(distance: float) -> float:
	return minf(maxf(distance, 0.0) * RIPPLE_SECONDS_PER_M, RIPPLE_MAX_SECONDS)


## The back-out ease (0 at 0, about 1.1 at its peak, 1 at 1), the GDScript twin of the shader's.
static func back_out(t: float) -> float:
	var u := clampf(t, 0.0, 1.0) - 1.0
	return 1.0 + (BACK + 1.0) * u * u * u + BACK * u * u


## A settle's shrink at `t` (0..1 of SETTLE_SHRINK_SECONDS): the size whose square eases from 1 to 0
## by a smoothstep, so it starts at the size the held give-way left (no swell) and its last frames
## take the least; the GDScript twin of wind_foliage_grow.gdshaderinc's settle branch.
static func settle_out(t: float) -> float:
	var u := clampf(t, 0.0, 1.0)
	return sqrt(1.0 - u * u * (3.0 - 2.0 * u))


## A dropping rock's height above its bed at `t` (0..1 of ROCK_DROP_SECONDS): a fall that speeds
## up from `drop`, then a small rebound that settles at 0.
static func drop_height(t: float, drop: float) -> float:
	var fall := 1.0 - ROCK_SETTLE
	t = clampf(t, 0.0, 1.0)
	if t < fall:
		var u := t / fall
		return drop * (1.0 - u * u)
	return drop * ROCK_REBOUND * sin(PI * (t - fall) / ROCK_SETTLE)


## A dropping rock's size at `t` (0..1 of ROCK_DROP_SECONDS): a smoothstep from 0 to 1 over the
## first ROCK_GROW_SHARE of the drop, so its first frame shows a speck, not the whole rock.
static func rock_size(t: float) -> float:
	return smoothstep(0.0, ROCK_GROW_SHARE, t)


## How far a rock `height` metres tall drops in.
static func drop_of(height: float) -> float:
	return clampf(height * ROCK_DROP_FRACTION, ROCK_DROP_MIN_M, ROCK_DROP_MAX_M)


## The world point instances of `parent` (a node whose children they are, rows local to it)
## ripple from: `centre` as a landing carries it (Vector2, `parent`'s XZ), a world Vector3 as is,
## or, for null, the centroid of `transforms`.
static func origin_of(parent: Node3D, transforms: Array[Transform3D], centre: Variant) -> Vector3:
	if centre is Vector3:
		return centre
	var local := Vector3.ZERO
	if centre is Vector2:
		local = Vector3(centre.x, 0.0, centre.y)
	else:
		for xform in transforms:
			local += xform.origin
		local /= maxf(float(transforms.size()), 1.0)
	var world := _to_world(parent) * local
	return Vector3(world.x, 0.0, world.z)


## Builds the grow-in of `entry` (AuthoredScatter's growing entry: "node" and an empty "tween")
## for `species` (its record: "mesh", "height", "stage"), whose new instances are `transforms`
## (instance order, local to the node's parent). `centre`: the landing's brush centre (Vector2)
## or null for a direct rebuild, which is not staged. `seconds`: the classic grow-in's length.
static func grow_in(
	entry: Dictionary,
	species: Dictionary,
	transforms: Array[Transform3D],
	centre: Variant,
	seconds: float
) -> void:
	var node: MultiMeshInstance3D = entry.node
	var tween: Tween = entry.tween
	var by_shader: bool = species.get("by_shader", ScatterShrink.shrinks_by_shader(species.mesh))
	if classic:
		var tallest := 0.0
		for xform in transforms:
			tallest = maxf(tallest, xform.basis.get_scale().y)
		var rise := _rise.bind(node, by_shader, maxf(float(species.height) * tallest, 0.05))
		rise.call(0.0)
		tween.tween_method(rise, 0.0, 1.0, seconds).set_trans(Tween.TRANS_CUBIC).set_ease(
			Tween.EASE_OUT
		)
		return
	var delay := stage_delay(int(species.get("stage", 1))) if centre != null else 0.0
	var parent := node.get_parent() as Node3D
	var at := origin_of(parent, transforms, centre)
	entry["arrival"] = {"delay": delay, "at": at}
	if by_shader:
		var span := LIFE_GROW_SECONDS + _ripple_span(parent, transforms, at)
		node.set_instance_shader_parameter(WAVE_UNIFORM, _wave(at))
		_clock(0.0, node, LIFE_GROW_SECONDS)
		if delay > 0.0:
			tween.tween_interval(delay)
		tween.tween_method(_clock.bind(node, LIFE_GROW_SECONDS), 0.0, span, span)
		return
	var drop := {"node": node, "at": at, "delay": delay, "height": float(species.height)}
	_rebase(drop, transforms)
	entry.arrival["drop"] = drop
	_drop_frame(0.0, drop)
	var total: float = drop.longest + ROCK_DROP_SECONDS
	tween.tween_method(_drop_frame.bind(drop), 0.0, total, total)


## Takes the rocks of `entry` from `transforms` (at rest, instance order) after AuthoredScatter
## rebuilt its node's MultiMesh from them (rows left it) and puts them back where the drop has
## them, so none shows at rest for a frame. Their delays follow from where they stand, so a kept
## rock carries on from where it was.
static func refreshed(entry: Dictionary, transforms: Array[Transform3D]) -> void:
	var drop: Dictionary = entry.get("arrival", {}).get("drop", {})
	if not drop.is_empty():
		_rebase(drop, transforms)
		_drop_frame(float(drop.get("clock", 0.0)), drop)


## `transforms` of instances leaving `entry`'s grow-in mid-arrival as they stand now: a plant
## scaled to the size it reached, a rock lifted to the height it is at. One that has not appeared
## yet is left out. `parent` is the node's parent, `by_shader` and `height` the species'.
static func as_shown(
	entry: Dictionary,
	parent: Node3D,
	transforms: Array[Transform3D],
	by_shader: bool,
	height: float
) -> Array[Transform3D]:
	var arrival: Dictionary = entry.arrival
	var tween: Tween = entry.get("tween")
	var elapsed := tween.get_total_elapsed_time() if tween != null and tween.is_valid() else INF
	var clock := elapsed - float(arrival.delay)
	var at: Vector3 = arrival.at
	var to_world := _to_world(parent)
	var shown: Array[Transform3D] = []
	for xform in transforms:
		var world := to_world * xform.origin
		var ripple := ripple_delay(Vector2(world.x - at.x, world.z - at.z).length())
		if clock < ripple:
			continue
		var out := xform
		if by_shader:
			var size := back_out((clock - ripple) / LIFE_GROW_SECONDS)
			out.basis = xform.basis * size
		else:
			var t := (clock - ripple) / ROCK_DROP_SECONDS
			out.origin.y += drop_height(t, drop_of(height * xform.basis.get_scale().y))
			out.basis = xform.basis * rock_size(t)
		shown.append(out)
	return shown


## Appends the shrink-out of `node` (ScatterShrink's temporary node, `transforms` its instances)
## to `tween`, after `delay` seconds: wind instances swell a little and collapse, rippling out from
## `centre` (origin_of's forms); the others hop and sink `depth` metres.
static func shrink_out(
	tween: Tween,
	node: MultiMeshInstance3D,
	by_shader: bool,
	transforms: Array[Transform3D],
	centre: Variant,
	delay: float,
	depth: float
) -> void:
	var parent := node.get_parent() as Node3D
	var at := origin_of(parent, transforms, centre)
	if by_shader:
		var life := settle_shrink_seconds()
		var span := life + (SETTLE_STAGGER_SECONDS if settling else _ripple_span(parent, transforms, at))
		var mark := -(life + SETTLE_MARK) if settling else -life
		node.set_instance_shader_parameter(WAVE_UNIFORM, settle_wave() if settling else _wave(at))
		_clock(0.0, node, mark)
		if delay > 0.0:
			tween.tween_interval(delay)
		tween.tween_method(_clock.bind(node, mark), 0.0, span, span)
		return
	var centroid := origin_of(parent, transforms, null)
	var wait := delay + ripple_delay(Vector2(centroid.x - at.x, centroid.z - at.z).length())
	if wait > 0.0:
		tween.tween_interval(wait)
	(
		tween
		. tween_method(_sink.bind(node, depth), 1.0, 0.0, ROCK_SINK_SECONDS)
		. set_trans(Tween.TRANS_SINE)
		. set_ease(Tween.EASE_IN_OUT)
	)


## The seconds one wind instance takes to shrink out now: SETTLE_SHRINK_SECONDS while a released
## Water stroke's give-way holds the plants (a settle), LIFE_SHRINK_SECONDS otherwise.
static func settle_shrink_seconds() -> float:
	return SETTLE_SHRINK_SECONDS if settling else LIFE_SHRINK_SECONDS


## A settle's grow_wave: z the seconds of wait per metre of reach, w the longest wait (xy unused).
static func settle_wave() -> Vector4:
	var reach := SETTLE_REACH_STEP * SETTLE_REACH_STEPS
	return Vector4(0.0, 0.0, SETTLE_STAGGER_SECONDS / reach, SETTLE_STAGGER_SECONDS)


## Seconds a dropped instance `reach` metres from the water waits in a settle (nearest first).
static func settle_delay(reach: float) -> float:
	var wave := settle_wave()
	return minf(maxf(reach, 0.0) * wave.z, wave.w)


## The GDScript twin of wind_foliage_grow.gdshaderinc's grow_water_reach: the metres from `p`
## (world xz) to where `bed_at` (Callable(Vector2) -> float, the wet dressing's bed weight) reaches
## SETTLE_REACH_BED along the four axes, in SETTLE_REACH_STEP rings, the crossing found between two
## rings; SETTLE_REACH_STEP * SETTLE_REACH_STEPS when none does.
static func water_reach(p: Vector2, bed_at: Callable) -> float:
	var prev: float = bed_at.call(p)
	if prev >= SETTLE_REACH_BED:
		return 0.0
	for k in range(1, SETTLE_REACH_STEPS + 1):
		var r := k * SETTLE_REACH_STEP
		var m := 0.0
		for d: Vector2 in [Vector2(r, 0.0), Vector2(-r, 0.0), Vector2(0.0, r), Vector2(0.0, -r)]:
			m = maxf(m, float(bed_at.call(p + d)))
		if m >= SETTLE_REACH_BED:
			var back := clampf((m - SETTLE_REACH_BED) / maxf(m - prev, 1e-3), 0.0, 1.0)
			return r - SETTLE_REACH_STEP * back
		prev = m
	return SETTLE_REACH_STEP * SETTLE_REACH_STEPS


static func _to_world(parent: Node3D) -> Transform3D:
	return parent.global_transform if parent != null and parent.is_inside_tree() else Transform3D()


static func _wave(at: Vector3) -> Vector4:
	return Vector4(at.x, at.z, RIPPLE_SECONDS_PER_M, RIPPLE_MAX_SECONDS)


static func _clock(clock: float, node: MultiMeshInstance3D, seconds: float) -> void:
	if is_instance_valid(node):
		node.set_instance_shader_parameter(CLOCK_UNIFORM, Vector2(clock, seconds))


## The classic grow-in at `value` (0..1): the grow uniform, or a rise of `lift` metres.
static func _rise(value: float, node: MultiMeshInstance3D, by_shader: bool, lift: float) -> void:
	if not is_instance_valid(node):
		return
	if by_shader:
		node.set_instance_shader_parameter(GROW_UNIFORM, value)
	else:
		node.position.y = -lift * (1.0 - value)


static func _sink(value: float, node: MultiMeshInstance3D, depth: float) -> void:
	if is_instance_valid(node):
		node.position.y = -depth * (1.0 - value)


## The longest ripple delay among `transforms` (the shader's, on the CPU once per node).
static func _ripple_span(parent: Node3D, transforms: Array[Transform3D], at: Vector3) -> float:
	var to_world := _to_world(parent)
	var farthest := 0.0
	for xform in transforms:
		var world := to_world * xform.origin
		farthest = maxf(farthest, Vector2(world.x - at.x, world.z - at.z).length_squared())
	return ripple_delay(sqrt(farthest))


## Keeps a dropping node's rocks at rest (`transforms`, its MultiMesh's instance order; never read
## back from the MultiMesh) and works out each one's delay (stage plus ripple) and drop;
## `longest` is the latest start.
static func _rebase(drop: Dictionary, transforms: Array[Transform3D]) -> void:
	var node: MultiMeshInstance3D = drop.node
	var multimesh := node.multimesh
	var to_world := _to_world(node.get_parent() as Node3D)
	var at: Vector3 = drop.at
	var base: Array[Transform3D] = []
	var delays := PackedFloat32Array()
	var drops := PackedFloat32Array()
	var longest := 0.0
	for xform in transforms:
		var world := to_world * xform.origin
		var wait: float = drop.delay + ripple_delay(Vector2(world.x - at.x, world.z - at.z).length())
		base.append(xform)
		delays.append(wait)
		drops.append(drop_of(float(drop.height) * xform.basis.get_scale().y))
		longest = maxf(longest, wait)
	var rested := PackedByteArray()
	rested.resize(base.size())
	drop.multimesh = multimesh
	drop.base = base
	drop.delays = delays
	drop.drops = drops
	drop.longest = longest
	drop.rested = rested


## Poses each rock of `drop` `clock` seconds into its arrival: hidden before its delay, then the
## fall and rebound; one at rest is written once and left alone.
static func _drop_frame(clock: float, drop: Dictionary) -> void:
	drop.clock = clock
	var held: Variant = drop.node
	if not is_instance_valid(held) or (held as MultiMeshInstance3D).multimesh != drop.multimesh:
		return  # freed, or rebuilt and not yet refreshed()
	var multimesh: MultiMesh = drop.multimesh
	var base: Array[Transform3D] = drop.base
	var delays: PackedFloat32Array = drop.delays
	var drops: PackedFloat32Array = drop.drops
	# A packed array is copied on read: written back below.
	var rested: PackedByteArray = drop.rested
	for i in base.size():
		if rested[i] != 0:
			continue
		var xform := base[i]
		var t := (clock - delays[i]) / ROCK_DROP_SECONDS
		if clock < delays[i]:
			xform.basis = _HIDDEN
		elif t < 1.0:
			xform.origin.y += drop_height(t, drops[i])
			xform.basis = xform.basis * rock_size(t)
		else:
			rested[i] = 1
		multimesh.set_instance_transform(i, xform)
	drop.rested = rested
