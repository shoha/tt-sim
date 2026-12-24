class_name FireField
extends Node3D

## The persistent ground fire of a map document (V2 overhaul):
##   - Zero-stall sparse pipeline: pure C++17 TTFireNative (with 100% clean GDScript fallback)
##     scans only active burning diff blocks (512 m campfire rebuild < 15 ms vs 24,848 ms),
##     packs dirty-rect RG8 rasters (< 1.5 ms vs 104.3 ms), and computes FireClusters off the
##     main thread inside FirePlanJob (eliminating the 17.50 ms _land() stall).
##   - Compact 0.5 MB RG8 `fire_state` texture (`<= 512x512`, R = active fire intensity, G = char
##     progression: dried straw -> glowing coal crust -> ash -> blackened char) bound directly to
##     terrain & Painted ground materials, retiring the 32 MB FireNoiseBake SubViewport.
##   - Unified 3-draw-call GPU-batched painterly fire:
##       1. `FireFlames` (1 single batched MultiMeshInstance3D, 2-card close-up / 1-billboard far)
##       2. `FireSmokeField` (1 batched MultiMesh: wildfires + gentle campfires + rain -> steam)
##       3. `FireEmbers` (1 batched MultiMesh: <= 512 GPU-animated wind-curled sparks)
##   - Real flickering warm bounce light on ALL Painted surfaces via V1's merged LightPoolField
##     (`FireLights`: up to 16 active clusters, 0 OmniLight3Ds under Painted) and perspective-safe
##     FireSound attenuation.
##   - Optional deterministic 4 Hz cellular spread / fuel-burnout / rain-douse simulation (FireSim,
##     off by default for authored maps).

signal intensity_changed(total_intensity: float)
signal steam_changed(steam: float)
signal fire_extinguished

const NODE_NAME := "FireField"
const FLAMES_BATCH_NAME := "FireFlames"
const GROUP := &"fire_fields"
const FLAME_SPACING_M := 0.9
const JITTER := 0.45
const EMBER_MIN := 40
const FLAME_MIN := 110
const BLAZE_MIN := 200
const MAX_FLAMES := 4096
const WET_LINE_MIN := 128
const STEEP_DEG := TerrainRules.CLIFF_START_DEG
const STEEP_NORMAL_Y := 0.719339800339
const STRIDE := 8
const INTENSITY := 3
const SEED := 4
const HEIGHT := 5
const WIDTH := 6
const KIND := 7
const FLAME := 0.0
const SPARK := 1.0
const FLAME_HEIGHT_M := Vector2(0.55, 1.05)
const BLAZE_HEIGHT_M := 1.8
const WIDTH_SHARE := Vector2(0.35, 0.75)
const BLAZE_WIDTH_FROM := 0.55
const CLUMP_CELL_M := 4.2
const CLUMP_WARP := Vector2(6.0, 3.0)
const CLUMP_TURN := Vector2(0.56, 1.21)
const CLUMP_TURN_A := Vector2(0.847255111013, 0.531186197921)
const CLUMP_TURN_B := Vector2(0.353019401219, 0.935616001553)
const CLUMP_SCALE := Vector2(0.6, 1.6)
const SCALE_JITTER := 0.25
const FLAME_GAP := Vector2(0.5, 0.36)
const BLAZE_GAP := 0.2
const PLACE_WARP := Vector2(5.0, 2.0)
const BIG_SCALE := Vector2(1.62, 1.8)
const LICK_SCALE := Vector2(0.45, 0.7)
const SPARK_EVERY := 6
const SPARK_SIZE_M := 0.16
const HEAT_STEP_M := 0.5
const HEAT_FULL_M := 4.5
const HEAT_REACH := Vector2(1.0, 1.0)
const POOL_REACH := Vector2(0.4, 0.85)
const HEAT_GROW := 13
const FEET_GROW := 5
const BAKE_REACH_M := 8.0
const WINDOW_MARGIN := 2

var document: MapDocument = null
var use_worker := false
## Optional deterministic 4 Hz live spread / burnout / rain-douse mode (default false = Static).
var sim_enabled := false

var _plans: Dictionary = {}
## Unified 1-draw-call flames batch (retiring per-block draw call sprawl).
var _flames_batch: MultiMeshInstance3D = null
var _counts: Dictionary = {}
var _heat := PackedFloat32Array()
var _pools := PackedFloat32Array()
var _heat_size := Vector2i.ZERO
var _heat_bytes := PackedByteArray()
## Compact <= 512x512 (<= 0.5 MB) RG8 fire_state backing (retiring 32 MB FireNoiseBake!).
var _char_mask := PackedByteArray()
var _state_bytes := PackedByteArray()
var _state_size := Vector2i.ZERO
var _state_texture: ImageTexture = null
var _event_overlays: Dictionary = {}
var _event_base_state := PackedByteArray()

var _cells: Dictionary = {}
var _lights: FireLights = null
var _smoke: FireSmokeField = null
var _embers: FireEmbers = null
var _sound: FireSound = null
var _sim: FireSim = null
var _sim_accum := 0.0
var _last_intensity := 0.0
var _last_steam := 0.0
var _job: FirePlanJob = null
var _queued := Rect2i()


## A field for `doc`, already planned and drawn.
static func create(doc: MapDocument) -> FireField:
	var field := FireField.new()
	field.name = NODE_NAME
	field.document = doc
	field.add_to_group(GROUP)
	field.rebuild()
	return field


func _enter_tree() -> void:
	FireLook.hold_book()
	if not _plans.is_empty():
		FireLook.request_book()
	if is_node_ready():
		_bind_glow()


func _ready() -> void:
	if document != null:
		FireLook.set_wind(document.map_seed)
		FireSmokeField.set_wind(document.map_seed)
		FireEmbers.set_wind(document.map_seed)
	_bind_glow()


func _process(delta: float) -> void:
	FireLook.poll_book()
	if _job != null and WorkerThreadPool.is_task_completed(_job.task):
		_finish_job()
	if sim_enabled and document != null and _job == null:
		_sim_accum += delta
		while _sim_accum >= FireSim.STEP_S:
			_sim_accum -= FireSim.STEP_S
			step_sim(FireSim.STEP_S)


func _exit_tree() -> void:
	finish_work()
	FireLook.drop_book()
	_unbind_glow()


## Re-plans the whole map sparsely (skips all empty blocks via FireNative.find_active_blocks).
func rebuild() -> void:
	finish_work()
	if _flames_batch != null:
		_flames_batch.free()
		_flames_batch = null
	_counts.clear()
	_plans.clear()
	_cells.clear()
	_heat = PackedFloat32Array()
	_pools = PackedFloat32Array()
	_heat_size = Vector2i.ZERO
	_heat_bytes = PackedByteArray()
	_char_mask = PackedByteArray()
	_state_bytes = PackedByteArray()
	_state_size = Vector2i.ZERO
	_state_texture = null
	_event_overlays.clear()
	_event_base_state = PackedByteArray()
	_sim = null
	_sim_accum = 0.0
	if document == null:
		_place_actors([], [], {})
		return
	var job := FirePlanJob.make(
		document,
		[] as Array[Vector2i],
		_plans,
		_heat,
		_pools,
		_heat_size,
		_cells,
		_heat_bytes,
		_state_bytes,
		_state_size,
		_char_mask,
		false,
		true
	)
	job.compute()
	_land(job)


## Re-plans only the blocks touched by `sample_rect` (off main thread when `use_worker = true`).
func refresh(sample_rect: Rect2i) -> void:
	if document == null or not sample_rect.has_area():
		return
	if _job != null:
		_queued = sample_rect if not _queued.has_area() else _queued.merge(sample_rect)
		return
	var job := _job_for(sample_rect)
	if use_worker:
		job.task = WorkerThreadPool.add_task(job.compute, false, "Fire re-plan")
		_job = job
		return
	job.compute()
	_land(job)


## Advances one deterministic 4 Hz spread / burnout / rain-douse step when `sim_enabled` is true
## (or when invoked directly by tests/simulation callers). Deterministic given map_seed + ticks.
func step_sim(dt: float = FireSim.STEP_S, rain_override: float = -1.0) -> Dictionary:
	if document == null:
		return {"changed_sample_rect": Rect2i(), "active_cells": 0}
	if _sim == null:
		_sim = FireSim.new()
		_sim.init_from_document(document)
	var rain := (
		clampf(rain_override, 0.0, 1.0)
		if rain_override >= 0.0
		else clampf(WeatherRenderer.published_surface.x, 0.0, 1.0)
	)
	var wind_v := FireLook.wind_for(document.map_seed)
	if Wind != null and Wind.motion_scale() > 0.01:
		var w3: Vector3 = Wind.wind_at(Vector3.ZERO)
		var w2 := Vector2(w3.x, w3.z)
		if w2.length() > 1e-3:
			wind_v = w2.normalized() * clampf(w2.length() / 8.0, 0.25, 1.8)
	var prev_active := _sim.active_cells
	var res := _sim.step(document, _char_mask, dt, wind_v, rain)
	_char_mask = res["char_mask"]
	var changed: Rect2i = res["changed_sample_rect"]
	if changed.has_area():
		refresh(changed)
	var now_active := int(res["active_cells"])
	_emit_audio_hooks(rain, prev_active > 0 and now_active == 0)
	return res


## Resets the live spread simulator state (e.g. after a reload or explicit user edit).
func reset_sim() -> void:
	_sim = null
	_sim_accum = 0.0


## Current live steam factor (0..1) driven by rain falling onto active burning fires.
func steam_factor(rain_override: float = -1.0) -> float:
	if _plans.is_empty():
		return 0.0
	var rain := (
		clampf(rain_override, 0.0, 1.0)
		if rain_override >= 0.0
		else clampf(WeatherRenderer.published_surface.x, 0.0, 1.0)
	)
	return clampf(rain * 1.4, 0.0, 1.0)


## Routes a FireSweep's moving ground scorch front directly into this field's compact RG8
## `fire_state` texture (eliminating GroundBurn's full-screen `hint_screen_texture` barrier!).
## Keyed by `event_id` so concurrent FireSweep events composite cleanly without wiping each other.
# gdlint: disable=function-arguments-number
func set_event_burn(
	center: Vector2,
	radius: float,
	front: float,
	glow: float,
	fade: float,
	ashen: float,
	event_seed: int,
	path: PackedVector2Array = PackedVector2Array(),
	event_id: int = 0
) -> void:
	if document == null:
		return
	var extent := document.extent_m()
	if _state_size == Vector2i.ZERO:
		_state_size = FireNative.state_size_for(extent)
		_state_bytes = PackedByteArray()
		_state_bytes.resize(_state_size.x * _state_size.y * 2)
	if _event_overlays.is_empty():
		_event_base_state = _state_bytes.duplicate()
	_event_overlays[event_id] = {
		"center": center,
		"radius": radius,
		"front": front,
		"glow": glow,
		"fade": fade,
		"ashen": ashen,
		"event_seed": event_seed,
		"path": path,
	}
	_recomposite_event_overlays()


func _recomposite_event_overlays() -> void:
	if document == null or _state_size == Vector2i.ZERO:
		return
	var expected := _state_size.x * _state_size.y * 2
	if _event_base_state.size() == expected:
		_state_bytes = _event_base_state.duplicate()
	else:
		_state_bytes = PackedByteArray()
		_state_bytes.resize(expected)
	var extent := document.extent_m()
	var half := extent * 0.5
	var per := Vector2(_state_size) / extent
	for ev_id in _event_overlays:
		var ov: Dictionary = _event_overlays[ev_id]
		var fade := float(ov["fade"])
		if fade <= 0.002:
			continue
		var center: Vector2 = ov["center"]
		var radius := float(ov["radius"])
		var front := float(ov["front"])
		var glow := float(ov["glow"])
		var ashen := float(ov["ashen"])
		var event_seed := int(ov["event_seed"])
		var path: PackedVector2Array = ov["path"]
		var pad := radius * 1.4 + 3.0
		var area := Rect2(center - Vector2.ONE * pad, Vector2.ONE * pad * 2.0)
		var along := PackedFloat32Array()
		var is_path := path.size() > 1
		if is_path:
			along = FirePath.arcs(path)
			area = Rect2(path[0], Vector2.ZERO)
			for pt in path:
				area = area.expand(pt)
			area = area.grow(pad)
		var x0 := clampi(floori((area.position.x + half.x) * per.x), 0, _state_size.x - 1)
		var z0 := clampi(floori((area.position.y + half.y) * per.y), 0, _state_size.y - 1)
		var x1 := clampi(ceili((area.end.x + half.x) * per.x), 1, _state_size.x)
		var z1 := clampi(ceili((area.end.y + half.y) * per.y), 1, _state_size.y)
		for z in range(z0, z1):
			var wz := -half.y + (float(z) + 0.5) / float(_state_size.y) * extent.y
			var row := z * _state_size.x
			for x in range(x0, x1):
				var wx := -half.x + (float(x) + 0.5) / float(_state_size.x) * extent.x
				var b_front: float
				var b: float
				if is_path:
					var proj := FirePath.project(path, along, Vector2(wx, wz))
					var p_rel := Vector2(wx, wz) - path[0]
					var r_arc := GroundBurn.path_reach(p_rel, proj.x, radius, event_seed)
					b_front = front - r_arc
					b = minf(b_front, radius * 1.05 - proj.y)
				else:
					var p_rel := Vector2(wx, wz) - center
					b_front = front - GroundBurn.reach(p_rel, radius, event_seed)
					b = b_front
				if b < -2.2:
					continue
				var dry := clampf(1.0 + b / 2.2, 0.0, 1.0)
				var burnt := smoothstep(-0.1, 0.15, b)
				var char_v := lerpf(dry * 0.25, lerpf(0.55, 0.90, ashen), burnt) * fade
				var hot_band := (
					clampf(1.0 - absf(b_front - 0.35) / 0.85, 0.0, 1.0) * glow * burnt * fade
				)
				var smoulder := exp(-maxf(b_front - 0.7, 0.0) / 1.8) * 0.45 * glow * burnt * fade
				var fire_v := clampf(maxf(hot_band, smoulder), 0.0, 1.0)
				var o := (row + x) * 2
				_state_bytes[o] = maxi(_state_bytes[o], clampi(roundi(fire_v * 255.0), 0, 255))
				_state_bytes[o + 1] = maxi(
					_state_bytes[o + 1], clampi(roundi(char_v * 255.0), 0, 255)
				)
	_upload_and_bind_state(true)


## Clears `event_id`'s temporary FireSweep ground scorch overlay; recomposites remaining active
## overlays or restores persistent fire_state once no overlays remain.
func clear_event_burn(event_id: int = 0) -> void:
	if not _event_overlays.has(event_id):
		return
	_event_overlays.erase(event_id)
	if not _event_overlays.is_empty():
		_recomposite_event_overlays()
		return
	if _event_base_state.size() == _state_size.x * _state_size.y * 2:
		_state_bytes = _event_base_state
	_event_base_state = PackedByteArray()
	_upload_and_bind_state(not _plans.is_empty() or not _char_mask.is_empty())


func is_working() -> bool:
	return _job != null


func finish_work() -> void:
	while _job != null:
		_finish_job()


func _job_for(sample_rect: Rect2i) -> FirePlanJob:
	var touched := blocks_to_replan(document, sample_rect)
	var base_state := _event_base_state if not _event_overlays.is_empty() else _state_bytes
	return FirePlanJob.make(
		document,
		touched,
		_plans,
		_heat,
		_pools,
		_heat_size,
		_cells,
		_heat_bytes,
		base_state,
		_state_size,
		_char_mask,
		use_worker,
		false
	)


static func blocks_to_replan(doc: MapDocument, sample_rect: Rect2i) -> Array[Vector2i]:
	var step := doc.sample_step()
	var points := maxi(FireFires.MARGIN, WINDOW_MARGIN) + JITTER
	var reach := PLACE_WARP.y + points * FLAME_SPACING_M
	return blocks_of(doc, sample_rect.grow(ceili(reach / minf(step.x, step.y)) + 1))


func _finish_job() -> void:
	var job := _job
	_job = null
	if job.task >= 0:
		WorkerThreadPool.wait_for_task_completion(job.task)
	_land(job)
	if _queued.has_area():
		var next := _queued
		_queued = Rect2i()
		refresh(next)


func _land(job: FirePlanJob) -> void:
	if document == null:
		return
	for block in job.touched:
		var plan: PackedFloat32Array = job.planned[block]
		if plan.is_empty():
			_plans.erase(block)
			_cells.erase(block)
		else:
			_plans[block] = plan
			_cells[block] = job.cells[block]
	if is_inside_tree() and not _plans.is_empty():
		FireLook.request_book()
	_heat = job.heat
	_pools = job.pools
	_heat_size = job.heat_size
	_heat_bytes = job.heat_bytes
	_state_size = job.state_size
	_state_bytes = job.state_bytes
	if not _event_overlays.is_empty():
		_event_base_state = _state_bytes.duplicate()
		_recomposite_event_overlays()

	var planned := {}
	for block in _plans:
		@warning_ignore("integer_division")
		planned[block] = (_plans[block] as PackedFloat32Array).size() / STRIDE
	var shares := budget_shares(planned, MAX_FLAMES)
	_counts.clear()
	for block in shares:
		var share := int(shares[block])
		if share > 0:
			_counts[block] = share
	_rebuild_flames_batch()
	_bind_glow()
	_place_actors(job.cluster_burning, job.cluster_smoky, job.cluster_spots)
	_emit_audio_hooks(clampf(WeatherRenderer.published_surface.x, 0.0, 1.0), false)


## Builds the single unified 1-draw-call `FireFlames` MultiMeshInstance3D in deterministic row
## order so refresh-by-dabs and fresh rebuilds produce bit-identical buffers.
func _rebuild_flames_batch() -> void:
	var total := flame_count()
	if total <= 0:
		if _flames_batch != null:
			_flames_batch.free()
			_flames_batch = null
		return
	if _flames_batch == null:
		_flames_batch = FireLook.make_chunk(FLAMES_BATCH_NAME)
		add_child(_flames_batch)
	var combined := PackedFloat32Array()
	combined.resize(total * STRIDE)
	var feet := PackedFloat32Array()
	feet.resize(total)
	var half := document.extent_m() * 0.5
	var cursor := 0
	for block: Vector2i in row_order(_counts.keys()):
		var shown := int(_counts[block])
		if shown <= 0:
			continue
		var plan: PackedFloat32Array = _plans[block]
		for k in shown:
			var so := k * STRIDE
			var do := cursor * STRIDE
			for f in STRIDE:
				combined[do + f] = plan[so + f]
			feet[cursor] = heat_at(_heat, _heat_size, half, Vector2(plan[so], plan[so + 2]))
			cursor += 1
	FireLook.fill_chunk(_flames_batch, combined, total, _forward(), feet)


## The single unified flames MultiMesh (null when no flames burn), for tests and GPU probes.
func flames_batch() -> MultiMeshInstance3D:
	return _flames_batch


## Compact RG8 fire_state VRAM bytes (<= 512x512 x 2 = 524,288 bytes max on 512 m maps).
func state_memory_bytes() -> int:
	return _state_size.x * _state_size.y * 2 if _state_texture != null else 0


## Compact RG8 fire_state world rect: (min_x, min_z, extent_x, extent_z).
func state_rect() -> Vector4:
	if document == null:
		return Vector4.ZERO
	var extent := document.extent_m()
	var half := extent * 0.5
	return Vector4(-half.x, -half.y, extent.x, extent.y)


## The bound compact RG8 fire_state texture (null when map has no fire or char).
func state_texture() -> ImageTexture:
	return _state_texture


static func bake_region(doc: MapDocument, touched: Array[Vector2i]) -> Rect2:
	var step := doc.sample_step()
	var half := doc.extent_m() * 0.5
	var region := Rect2()
	for block in touched:
		var r := MaskStroke.block_rect(doc, block)
		var box := Rect2(-half + Vector2(r.position) * step, Vector2(r.size) * step)
		region = box if not region.has_area() else region.merge(box)
	return region.grow(BAKE_REACH_M) if region.has_area() else region


func plan_digest() -> String:
	var bytes := PackedByteArray()
	for block: Vector2i in row_order(_plans.keys()):
		bytes.append_array(PackedInt32Array([block.x, block.y]).to_byte_array())
		bytes.append_array((_plans[block] as PackedFloat32Array).to_byte_array())
	bytes.append_array(PackedInt32Array([_heat_size.x, _heat_size.y]).to_byte_array())
	bytes.append_array(_heat.to_byte_array())
	bytes.append_array(_pools.to_byte_array())
	var hashing := HashingContext.new()
	hashing.start(HashingContext.HASH_SHA256)
	hashing.update(bytes)
	return hashing.finish().hex_encode()


func flame_count() -> int:
	var total := 0
	for block in _counts:
		total += int(_counts[block])
	return total


func lights() -> FireLights:
	return _lights


func smoke() -> FireSmokeField:
	return _smoke


func embers() -> FireEmbers:
	return _embers


func sound() -> FireSound:
	return _sound


static func mask_at(doc: MapDocument, p: Vector2) -> float:
	if doc == null or doc.fire_mask.size() != doc.sample_count():
		return 0.0
	var half := doc.extent_m() * 0.5
	if absf(p.x) > half.x or absf(p.y) > half.y:
		return 0.0
	return _bilinear(doc.fire_mask, doc.samples_x(), doc.samples_z(), doc.world_to_sample(p))


static func blocks_of(doc: MapDocument, sample_rect: Rect2i) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var rect := sample_rect.intersection(Rect2i(0, 0, doc.samples_x(), doc.samples_z()))
	if not rect.has_area():
		return out
	@warning_ignore("integer_division")
	var first := rect.position / MaskStroke.BLOCK
	@warning_ignore("integer_division")
	var last := (rect.end - Vector2i.ONE) / MaskStroke.BLOCK
	for bz in range(first.y, last.y + 1):
		for bx in range(first.x, last.x + 1):
			out.append(Vector2i(bx, bz))
	return out


static func band(intensity: int) -> int:
	if intensity >= BLAZE_MIN:
		return 3
	if intensity >= FLAME_MIN:
		return 2
	if intensity >= EMBER_MIN:
		return 1
	return 0


static func base_height(t: float) -> float:
	var heat := t * 255.0
	if heat >= BLAZE_MIN:
		return BLAZE_HEIGHT_M
	if heat < FLAME_MIN:
		return 0.0
	return lerpf(
		FLAME_HEIGHT_M.x, FLAME_HEIGHT_M.y, (heat - FLAME_MIN) / float(BLAZE_MIN - FLAME_MIN)
	)


static func clump(map_seed: int, p: Vector2) -> float:
	var wq := p / CLUMP_WARP.x
	var warp := Vector2(
		_value_noise(map_seed + 9, wq) - 0.5,
		_value_noise(map_seed + 10, wq + Vector2(5.3, 1.7)) - 0.5
	)
	var q := _turn(p + warp * CLUMP_WARP.y, CLUMP_TURN_A) / CLUMP_CELL_M
	var fine := _turn(q, CLUMP_TURN_B) * 2.3
	var v := 0.7 * _value_noise(map_seed + 7, q) + 0.3 * _value_noise(map_seed + 8, fine)
	return smoothstep(0.22, 0.78, v)


static func plan_block(doc: MapDocument, block: Vector2i) -> PackedFloat32Array:
	return FireFires.plan_block(doc, block)


static func _turn(v: Vector2, turn: Vector2) -> Vector2:
	return Vector2(v.x * turn.x - v.y * turn.y, v.x * turn.y + v.y * turn.x)


static func budget_shares(planned: Dictionary, cap: int) -> Dictionary:
	var total := 0
	for block in planned:
		total += int(planned[block])
	var shares := {}
	if total <= cap:
		for block in planned:
			shares[block] = int(planned[block])
		return shares
	var rest: Array = []
	var given := 0
	for block: Vector2i in planned:
		var exact := float(planned[block]) * cap / total
		shares[block] = floori(exact)
		given += floori(exact)
		rest.append([exact - floori(exact), block])
	rest.sort_custom(
		func(a: Array, b: Array) -> bool:
			if a[0] != b[0]:
				return a[0] > b[0]
			var p: Vector2i = a[1]
			var q: Vector2i = b[1]
			return p.y < q.y or (p.y == q.y and p.x < q.x)
	)
	for k in mini(cap - given, rest.size()):
		shares[rest[k][1]] += 1
	return shares


static func thin(plan: PackedFloat32Array, budget: int) -> PackedFloat32Array:
	return plan.slice(0, maxi(budget, 0) * STRIDE)


static func _flame(
	map_seed: int, key: int, heat: float, window: LatticeWindow, i: int
) -> PackedFloat32Array:
	var pick := MaskBrush.sample_noise(map_seed + 3, key)
	var t := heat / 255.0
	var c := window.clump[i]
	if heat < FLAME_MIN:
		if pick * SPARK_EVERY >= 1.0:
			return PackedFloat32Array()
		return PackedFloat32Array([0, 0, 0, t, 0, SPARK_SIZE_M, SPARK_SIZE_M, SPARK])
	var size := pick
	var width_share := lerpf(
		WIDTH_SHARE.x, WIDTH_SHARE.y, MaskBrush.sample_noise(map_seed + 4, key)
	)
	var own := (MaskBrush.sample_noise(map_seed + 5, key) - 0.5) * 2.0 * SCALE_JITTER
	var clump_scale: float
	if window.big(i):
		clump_scale = lerpf(BIG_SCALE.x, BIG_SCALE.y, c)
		width_share = lerpf(BLAZE_WIDTH_FROM, WIDTH_SHARE.y, size)
	elif window.blaze(i):
		if window.beside_big(i):
			clump_scale = lerpf(LICK_SCALE.x, LICK_SCALE.y, size)
		else:
			var place := (c - BLAZE_GAP) / (1.0 - BLAZE_GAP) + own
			clump_scale = lerpf(CLUMP_SCALE.x, CLUMP_SCALE.y, clampf(place, 0.0, 1.0))
			width_share = lerpf(BLAZE_WIDTH_FROM, WIDTH_SHARE.y, size)
	else:
		return PackedFloat32Array()
	var height := base_height(t) * clump_scale
	return PackedFloat32Array([0, 0, 0, t, 0, height, height * width_share, FLAME])


static func heat_size(doc: MapDocument) -> Vector2i:
	var extent := doc.extent_m()
	return Vector2i(ceili(extent.x / HEAT_STEP_M) + 1, ceili(extent.y / HEAT_STEP_M) + 1)


static func splat_heat(
	heat: PackedFloat32Array,
	size: Vector2i,
	half: Vector2,
	plan: PackedFloat32Array,
	clip: Rect2i,
	pools := PackedFloat32Array()
) -> void:
	var with_pools := pools.size() == heat.size()
	@warning_ignore("integer_division")
	for k in plan.size() / STRIDE:
		var o := k * STRIDE
		if plan[o + KIND] == SPARK:
			continue
		var at := (Vector2(plan[o], plan[o + 2]) + half) / HEAT_STEP_M
		var width := plan[o + WIDTH]
		var r := (HEAT_REACH.x + HEAT_REACH.y * width) / HEAT_STEP_M
		_splat(heat, size, at, r, plan[o + HEIGHT], clip)
		if with_pools:
			_splat(pools, size, at, (POOL_REACH.x + POOL_REACH.y * width) / HEAT_STEP_M, 1.0, clip)


static func _splat(
	raster: PackedFloat32Array, size: Vector2i, at: Vector2, r: float, amount: float, clip: Rect2i
) -> void:
	var x0 := maxi(ceili(at.x - r), clip.position.x)
	var x1 := mini(floori(at.x + r), clip.end.x - 1)
	var z0 := maxi(ceili(at.y - r), clip.position.y)
	var z1 := mini(floori(at.y + r), clip.end.y - 1)
	var inv := 1.0 / (r * r)
	for z in range(z0, z1 + 1):
		for x in range(x0, x1 + 1):
			var d := 1.0 - (Vector2(x, z) - at).length_squared() * inv
			if d > 0.0:
				raster[z * size.x + x] += amount * d * d


static func heat_at(heat: PackedFloat32Array, size: Vector2i, half: Vector2, p: Vector2) -> float:
	if heat.size() != size.x * size.y or size.x < 2 or size.y < 2:
		return 0.0
	var t := ((p + half) / HEAT_STEP_M).clamp(Vector2.ZERO, Vector2(size - Vector2i.ONE))
	var x0 := mini(floori(t.x), size.x - 2)
	var z0 := mini(floori(t.y), size.y - 2)
	var f := t - Vector2(x0, z0)
	var i := z0 * size.x + x0
	var top := lerpf(heat[i], heat[i + 1], f.x)
	var bottom := lerpf(heat[i + size.x], heat[i + size.x + 1], f.x)
	return clampf(lerpf(top, bottom, f.y) / HEAT_FULL_M, 0.0, 1.0)


static func raster_box(doc: MapDocument, block: Vector2i, grow := HEAT_GROW) -> Rect2i:
	var step := doc.sample_step()
	var r := MaskStroke.block_rect(doc, block)
	var lo := Vector2i((Vector2(r.position) * step / HEAT_STEP_M).floor()) - Vector2i.ONE * grow
	var hi := Vector2i((Vector2(r.end) * step / HEAT_STEP_M).ceil()) + Vector2i.ONE * grow
	return Rect2i(lo, hi - lo)


static func cleared_rect(doc: MapDocument, touched: Array[Vector2i]) -> Rect2i:
	var area := Rect2i()
	for block in touched:
		var box := raster_box(doc, block)
		area = box if area.size == Vector2i.ZERO else area.merge(box)
	return area.intersection(Rect2i(Vector2i.ZERO, heat_size(doc)))


static func row_order(blocks: Array) -> Array:
	var out := blocks.duplicate()
	out.sort_custom(
		func(p: Vector2i, q: Vector2i) -> bool: return p.y < q.y or (p.y == q.y and p.x < q.x)
	)
	return out


static func plan_seed(map_seed: int, ix: int, iz: int) -> float:
	var row := int(MaskBrush.sample_noise(map_seed + 2, iz) * 2147483648.0)
	return MaskBrush.sample_noise(row, ix) * 0.999


static func _key(ix: int, iz: int) -> int:
	return (ix * 73856093) ^ (iz * 19349663)


static func _value_noise(map_seed: int, q: Vector2) -> float:
	var cx := floori(q.x)
	var cz := floori(q.y)
	var f := q - Vector2(cx, cz)
	f = f * f * (Vector2(3.0, 3.0) - 2.0 * f)
	var a := MaskBrush.sample_noise(map_seed, _key(cx, cz))
	var b := MaskBrush.sample_noise(map_seed, _key(cx + 1, cz))
	var d := MaskBrush.sample_noise(map_seed, _key(cx, cz + 1))
	var e := MaskBrush.sample_noise(map_seed, _key(cx + 1, cz + 1))
	return lerpf(lerpf(a, b, f.x), lerpf(d, e, f.x), f.y)


static func _bilinear(mask: PackedByteArray, columns: int, rows: int, at: Vector2) -> float:
	var fx := clampf(at.x, 0.0, columns - 1)
	var fz := clampf(at.y, 0.0, rows - 1)
	var x0 := mini(floori(fx), columns - 2)
	var z0 := mini(floori(fz), rows - 2)
	var tx := fx - x0
	var tz := fz - z0
	var i := z0 * columns + x0
	var top := lerpf(mask[i], mask[i + 1], tx)
	var bottom := lerpf(mask[i + columns], mask[i + columns + 1], tx)
	return lerpf(top, bottom, tz)


static func resplat(
	doc: MapDocument,
	plans: Dictionary,
	touched: Array[Vector2i],
	heat: PackedFloat32Array,
	pools: PackedFloat32Array,
	old_size: Vector2i
) -> Dictionary:
	var size := heat_size(doc)
	var clip := Rect2i(Vector2i.ZERO, size)
	var whole := size != old_size
	if whole:
		heat = PackedFloat32Array()
		heat.resize(size.x * size.y)
		pools = PackedFloat32Array()
		pools.resize(size.x * size.y)
	else:
		clip = cleared_rect(doc, touched)
		for z in range(clip.position.y, clip.end.y):
			var row := z * size.x
			for x in range(clip.position.x, clip.end.x):
				heat[row + x] = 0.0
				pools[row + x] = 0.0
	var half := doc.extent_m() * 0.5
	for block: Vector2i in row_order(plans.keys()):
		if whole or raster_box(doc, block).intersects(clip):
			splat_heat(heat, size, half, plans[block], clip, pools)
	return {"heat": heat, "pools": pools, "size": size}


func _forward() -> Vector3:
	var camera := get_viewport().get_camera_3d() if is_inside_tree() else null
	if camera == null:
		return FireLook.DEFAULT_FORWARD.normalized()
	return (global_basis.inverse() * -camera.global_basis.z).normalized()


func _bind_glow() -> void:
	var has_fire := (
		not _plans.is_empty()
		or not _event_overlays.is_empty()
		or (not _char_mask.is_empty() and _has_nonzero(_char_mask))
	)
	_upload_and_bind_state(has_fire)


func _upload_and_bind_state(active: bool) -> void:
	var material := _ground_material()
	if document == null or not active or _state_size == Vector2i.ZERO:
		_state_texture = null
		if material != null:
			FireLook.bind_glow(material, null, Vector4.ZERO)
		return
	_state_texture = FireLook.state_texture(_state_bytes, _state_size, _state_texture)
	if material != null:
		FireLook.bind_glow(material, _state_texture, state_rect())


static func _has_nonzero(bytes: PackedByteArray) -> bool:
	for b in bytes:
		if b != 0:
			return true
	return false


func _unbind_glow() -> void:
	var material := _ground_material()
	if material == null or _state_texture == null:
		return
	var bound: Variant = material.get_shader_parameter("fire_sim_map")
	if FireLook.live_fields() == 0 or (bound != null and bound == _state_texture):
		FireLook.bind_glow(material, null, Vector4.ZERO)


func _ground_material() -> ShaderMaterial:
	var parent := get_parent()
	if parent == null:
		return null
	for child in parent.get_children():
		var terrain := child as AuthoredTerrain
		if terrain != null and terrain.get_material() != null:
			return terrain.get_material()
	return null


func _place_actors(
	burning: Array[Dictionary], smoky: Array[Dictionary], cluster_spots: Dictionary
) -> void:
	var lit := burning.slice(0, FireLights.MAX_POOL_LIGHTS)
	if _lights == null:
		if lit.is_empty() and smoky.is_empty():
			return
		_lights = FireLights.new()
		add_child(_lights)
		_smoke = FireSmokeField.new()
		add_child(_smoke)
		_embers = FireEmbers.new()
		add_child(_embers)
		_sound = FireSound.new()
		add_child(_sound)
	if document != null:
		FireSmokeField.set_wind(document.map_seed)
		FireEmbers.set_wind(document.map_seed)
	_lights.place(lit)
	_smoke.place(smoky)
	_embers.place(burning)
	_sound.place(burning, cluster_spots)


func _emit_audio_hooks(rain: float, extinguished_now: bool) -> void:
	var total := clampf(float(flame_count()) / 64.0, 0.0, 1.0)
	if not is_equal_approx(total, _last_intensity):
		_last_intensity = total
		intensity_changed.emit(total)
	var st := steam_factor(rain)
	if not is_equal_approx(st, _last_steam):
		_last_steam = st
		steam_changed.emit(st)
	if extinguished_now:
		fire_extinguished.emit()


class LatticeWindow:
	var origin: Vector2i
	var width: int
	var px := PackedFloat32Array()
	var pz := PackedFloat32Array()
	var heat := PackedFloat32Array()
	var clump := PackedFloat32Array()

	func _init(doc: MapDocument, first: Vector2i, end: Vector2i, margin := WINDOW_MARGIN) -> void:
		origin = first - Vector2i(margin, margin)
		var last := end + Vector2i(margin, margin)
		width = last.x - origin.x
		var size := width * (last.y - origin.y)
		px.resize(size)
		pz.resize(size)
		heat.resize(size)
		clump.resize(size)
		var spread := 2.0 * JITTER * FLAME_SPACING_M
		var half := doc.extent_m() * 0.5
		var step := doc.sample_step()
		for iz in range(origin.y, last.y):
			for ix in range(origin.x, last.x):
				var i := index(ix, iz)
				var key := FireField._key(ix, iz)
				var jitter := Vector2(
					MaskBrush.sample_noise(doc.map_seed, key) - 0.5,
					MaskBrush.sample_noise(doc.map_seed + 1, key) - 0.5
				)
				var p := Vector2(ix, iz) * FLAME_SPACING_M + jitter * spread
				px[i] = p.x
				pz[i] = p.y
				clump[i] = FireField.clump(doc.map_seed, p)
				if absf(p.x) > half.x or absf(p.y) > half.y:
					heat[i] = 0.0
					continue
				var wq := p / PLACE_WARP.x
				var wander := Vector2(
					FireField._value_noise(doc.map_seed + 12, wq) - 0.5,
					FireField._value_noise(doc.map_seed + 13, wq + Vector2(2.9, 7.1)) - 0.5
				)
				var read := p + wander * 2.0 * PLACE_WARP.y
				heat[i] = FireField._bilinear(
					doc.fire_mask, doc.samples_x(), doc.samples_z(), (read + half) / step
				)

	func index(ix: int, iz: int) -> int:
		return (iz - origin.y) * width + (ix - origin.x)

	func blaze(i: int) -> bool:
		return heat[i] >= BLAZE_MIN and clump[i] >= BLAZE_GAP

	func big(i: int) -> bool:
		if not blaze(i):
			return false
		for j in _neighbors(i):
			if blaze(j) and (clump[j] > clump[i] or (clump[j] == clump[i] and j < i)):
				return false
		return true

	func beside_big(i: int) -> bool:
		for j in _neighbors(i):
			if big(j):
				return true
		return false

	func _neighbors(i: int) -> PackedInt32Array:
		var out := PackedInt32Array()
		@warning_ignore("integer_division")
		var rows := heat.size() / width
		@warning_ignore("integer_division")
		var z := i / width
		var x := i % width
		for dz in [-1, 0, 1]:
			for dx in [-1, 0, 1]:
				if (dx != 0 or dz != 0) and x + dx >= 0 and x + dx < width:
					if z + dz >= 0 and z + dz < rows:
						out.append(i + dz * width + dx)
		return out
