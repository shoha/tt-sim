class_name FireLights
extends Node3D

## The persistent fire's lights (FireField; V2 overhaul):
##   - Under the Painted look (LightPoolField Mode.ENCLOSED or V1's merged open-sky dusk/night
##     Mode.OUTDOOR), pushes up to MAX_POOL_LIGHTS (16) highest-priority visible fire clusters into
##     LightPoolField.shared() (`POOL_PREFIX = "fire:"`, radius 5.0..12.0 m scaled by intensity,
##     kind = "fire"). All 13 Painted shaders + tokens + caves receive real occluder-aware warm
##     flickering firelight with ZERO shadow maps and ZERO per-frame CPU rasterization.
##   - Discarded open-sky OmniLight3D nodes are never enabled under Painted look (`painted_active`),
##     eliminating wasted Mobile light-loop cost.
##   - Under Classic look (no LightPoolField and no Painted surfaces mirrored), retains up to 4
##     shadowless OmniLight3D nodes (`shadow_enabled = false`) gated by FireLook.light_gate().

const NODE_NAME := "FireLights"
const RANGE_M := 8.0
const DECAY := 1.4
const RISE_SHARE := 0.7
const RISE_M := Vector2(1.4, 2.4)
const NONE := Vector2i(2147483647, 2147483647)
const POOL_PREFIX := "fire:"
const POOL_RADIUS_M := 6.5
## Intensity-scaled outdoor/enclosed fire pool radius (meters): 5.0 m campfire -> 12.0 m blaze.
const POOL_RADIUS_RANGE := Vector2(5.0, 12.0)
## Up to 16 prioritized active fire clusters in LightPoolField (0 shadow maps).
const MAX_POOL_LIGHTS := 16
const POOL_GATE_STEP := 0.1

var _lights: Array[OmniLight3D] = []
var _cells: Array[Vector2i] = []
var _energy := PackedFloat32Array()
## Up to MAX_POOL_LIGHTS clusters tracked for LightPoolField (even beyond the 4 Classic omnis).
var _pool_clusters: Array[Dictionary] = []
var _shown := false
var _clock := 0.0
var _pool_gate := -1.0
var _pool_mode_laid := -1


func _init() -> void:
	name = NODE_NAME
	_energy.resize(FireClusters.MAX_LIGHTS)
	for slot in FireClusters.MAX_LIGHTS:
		var light := OmniLight3D.new()
		light.name = "FireLight%d" % slot
		light.omni_range = RANGE_M
		light.omni_attenuation = DECAY
		light.shadow_enabled = false
		light.light_color = FireLook.LIGHT_COLOR
		light.light_specular = 0.0
		light.light_bake_mode = Light3D.BAKE_DISABLED
		light.visible = false
		add_child(light)
		_lights.append(light)
		_cells.append(NONE)


## Intensity-scaled pool radius (5.0..12.0 m) for a cluster of `size_m2` square meters of flame.
static func pool_radius_for(size_m2: float) -> float:
	var share := clampf(sqrt(maxf(size_m2, 0.0) / FireLook.LIGHT_FULL_SIZE), 0.0, 1.0)
	return lerpf(POOL_RADIUS_RANGE.x, POOL_RADIUS_RANGE.y, share)


## Stands lights over `clusters` (largest first, up to MAX_POOL_LIGHTS for LightPoolField and
## up to FireClusters.MAX_LIGHTS for Classic OmniLight3Ds).
func place(clusters: Array[Dictionary]) -> void:
	_pool_clusters = clusters.slice(0, MAX_POOL_LIGHTS)
	var omni_clusters := clusters.slice(0, FireClusters.MAX_LIGHTS)
	var wanted: Array[Vector2i] = []
	for cluster: Dictionary in omni_clusters:
		wanted.append(cluster["cell"])
	var slots := FireClusters.keep_slots(_cells, wanted)
	for slot in _lights.size():
		var k := slots[slot]
		_cells[slot] = NONE if k < 0 else wanted[k]
		_lights[slot].visible = _shown and k >= 0
		if k < 0:
			continue
		var cluster: Dictionary = omni_clusters[k]
		var at: Vector3 = cluster["at"]
		var rise := clampf(float(cluster["top"]) * RISE_SHARE, RISE_M.x, RISE_M.y)
		_lights[slot].position = at + Vector3(0.0, rise, 0.0)
		_energy[slot] = FireLook.light_energy(float(cluster["size"]))
	_pool_gate = -1.0
	_pool_mode_laid = -1
	if pools_wanted() and is_inside_tree():
		_sync_pools()


## Whether clusters are laid as LightPoolField pools: true in BOTH Mode.ENCLOSED (mode 1) and
## V1's merged open-sky dusk/night Mode.OUTDOOR (mode 2).
static func pools_wanted() -> bool:
	return LightPoolField.shared().is_active()


## Whether the Painted look is active (in which case OmniLight3D nodes are discarded by all
## Painted shaders and MUST remain hidden).
static func painted_active() -> bool:
	return LightPoolField.shared().is_active() or not FireLook.glow_mirrors.is_empty()


## Number of pool clusters currently tracked (up to MAX_POOL_LIGHTS = 16).
func pool_count() -> int:
	return _pool_clusters.size()


func _sync_pools() -> void:
	var field := LightPoolField.shared()
	var current_mode := field.mode()
	if not field.is_active():
		if _pool_gate != 0.0 or _pool_mode_laid != current_mode:
			_lay_pools(0.0, current_mode)
		return
	# In Mode.OUTDOOR (mode 2), light_pool_outdoor.x already smoothly fades pools with sun
	# elevation on the GPU, so laying fire pools at gate=1.0 avoids per-sunset CPU re-rasters!
	var gate := (
		1.0
		if field.is_outdoor()
		else snappedf(FireLook.light_gate(FoliageLight.last_sun), POOL_GATE_STEP)
	)
	if gate != _pool_gate or current_mode != _pool_mode_laid:
		_lay_pools(gate, current_mode)


func _lay_pools(gate: float, laid_mode: int) -> void:
	_pool_gate = gate
	_pool_mode_laid = laid_mode
	var records := {}
	if pools_wanted() and is_inside_tree() and gate > 0.0:
		for slot in _pool_clusters.size():
			var cluster := _pool_clusters[slot]
			var at: Vector3 = cluster["at"]
			var rise := clampf(float(cluster.get("top", 1.0)) * RISE_SHARE, RISE_M.x, RISE_M.y)
			var world_pos := global_transform * (at + Vector3(0.0, rise, 0.0))
			var sz := float(cluster["size"])
			var strength := clampf(
				FireLook.light_energy(sz) / FireLook.LIGHT_ENERGY * gate, 0.0, 1.0
			)
			records[POOL_PREFIX + str(slot)] = {
				"position": world_pos,
				"radius": pool_radius_for(sz),
				"color": FireLook.LIGHT_COLOR,
				"strength": strength,
				"kind": "fire",
			}
	LightPoolField.shared().set_lights(POOL_PREFIX, records)


func _exit_tree() -> void:
	LightPoolField.shared().set_lights(POOL_PREFIX, {})
	_pool_gate = -1.0
	_pool_mode_laid = -1


## Classic OmniLight3D slots in use (over a cluster), shown or not.
func count() -> int:
	return _cells.size() - _cells.count(NONE)


## The Classic OmniLight3D nodes (always shadow_enabled = false, always hidden under Painted).
func lights() -> Array[OmniLight3D]:
	return _lights


func _process(delta: float) -> void:
	_clock += delta
	_sync_pools()
	var gate := FireLook.light_gate(FoliageLight.last_sun)
	# Never enable OmniLight3Ds under Painted look (all Painted shaders discard non-directional
	# lights; LightPoolField handles real warm bounce light in Mode.ENCLOSED & Mode.OUTDOOR).
	var shown := gate > 0.0 and not painted_active()
	if shown != _shown:
		_shown = shown
		for slot in _lights.size():
			_lights[slot].visible = shown and _cells[slot] != NONE
	if not shown:
		return
	for slot in _lights.size():
		if _cells[slot] != NONE:
			_lights[slot].light_energy = _energy[slot] * gate * FireLook.flicker(_clock, slot)
