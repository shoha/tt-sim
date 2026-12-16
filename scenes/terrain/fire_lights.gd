class_name FireLights
extends Node3D

## The persistent fire's lights (FireField; docs/systems/fire.md "The lights"): at most
## FireClusters.MAX_LIGHTS shared OmniLight3D, no shadows, range RANGE_M, in the flames' warm
## color (FireLook.LIGHT_COLOR), over the largest burning clusters (FireClusters.lights), each a
## little above its cluster's centroid. They carry the fire at dusk and night only: their
## energy follows FireLook.light_gate of the published sun
## (FoliageLight.last_sun, written whenever the level's sun changes), and they are hidden while
## the gate is 0, so by day they cost nothing.
##
## place() runs when blocks re-plan; a cluster already lit keeps its light
## (FireClusters.keep_slots), so a re-plan moves only the lights whose clusters changed. Per
## frame, a slow flicker (FireLook.flicker) is the only work: one energy set per light shown.
##
## The game itself adds no other omni light to a play scene (only a Blender map's own
## KHR_lights_punctual lamps can), so these four fit the Mobile renderer's eight omni lights per
## mesh beside up to four of a map's.
##
## Under the Painted look and an enclosed mood (pools_wanted) each lit cluster is a light pool
## instead (LightPoolField, ids POOL_PREFIX and the slot, kind "fire", POOL_RADIUS_M), its strength
## the light's energy share times the gate, and the omni lights stay hidden: the pool lights the
## ground, walls, rocks, plants and tokens in the board's one language. Under an open-sky mood the
## omni lights burn as in Classic and no pool is laid.
## The gate is taken in steps of POOL_GATE_STEP, so a sunset re-rasters the pools a few times, not
## every frame.

const NODE_NAME := "FireLights"
## How far a light reaches (meters) and its falloff (OmniLight3D.omni_attenuation; 1 is the
## inverse distance). Broad and flat, measured in the harness's night with the ambient cut
## (outdoor_night, lights on against off, pixel probes): at range 7 and falloff 1 a light only
## warms the logs right under it, a low strong light blows out a yellow patch under itself, and
## range 12 at falloff 0.5 washes the ash, rock and logs across the burn warm, the read of the
## fire as the scene's light. The burn's char and ash move strongly out to 8 m, but range 12's
## window, (1 - (d / range)^4)^2, leaves 2 % of the light at 11 m, so the green beyond the burn's
## edge (10 m and more from a light) never moves; range 20 keeps the near field (within 4 m the
## window is above 0.99) and leaves an attenuation of 0.24 at 11 m (0.016 at range 12): green
## ground 8-11 m out warms, canopies near the burn take a lit fire side, with no blown patch. But
## at range 20 the light still holds 0.08 at 16 m, and night reads as a dim sunset, everything
## brown-orange. Four falloffs compared at the home blaze's light (lights on against off, at 2
## to 16 m): range 15 with a decay of 0.75 and energy 18 (FireLook.LIGHT_ENERGY) keeps the near
## field (0.97 of range 20's light at 4 m), the burn's edge at 11 m about 0.44 of it, 13 m 0.2
## and nothing from 15 m, so the firelit pool falls off to the night's green within a few trunk
## lengths of the burn. The fires are bigger and fewer, with their own glowing pools on the
## ground (fire_glow.gdshaderinc), so the light does not have to carry the burn: range 8 with a
## decay of 1.4 (energy unchanged) keeps the warmth under and round each fire and leaves the
## char between fires dark.
const RANGE_M := 8.0
const DECAY := 1.4
## A light stands this share of its cluster's tallest flame above the cluster's centroid,
## within RISE_M (high enough to reach past the burn's edge without a hot spot under it).
const RISE_SHARE := 0.7
const RISE_M := Vector2(1.4, 2.4)
## An empty slot's cell.
const NONE := Vector2i(2147483647, 2147483647)
## The fire's light pools: their ids' prefix, their radius (meters) and the gate's step.
const POOL_PREFIX := "fire:"
const POOL_RADIUS_M := 6.5
const POOL_GATE_STEP := 0.1

var _lights: Array[OmniLight3D] = []
## Each slot's cluster cell (NONE: unused) and its energy before the gate and flicker.
var _cells: Array[Vector2i] = []
var _energy := PackedFloat32Array()
var _shown := false
var _clock := 0.0
## The gate the pools were last laid with (-1: none laid).
var _pool_gate := -1.0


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


## Stands the lights over `clusters` (FireClusters.lights; document meters, this node's frame),
## a cluster already lit keeping its light.
func place(clusters: Array[Dictionary]) -> void:
	var wanted: Array[Vector2i] = []
	for cluster in clusters:
		wanted.append(cluster["cell"])
	var slots := FireClusters.keep_slots(_cells, wanted)
	for slot in _lights.size():
		var k := slots[slot]
		_cells[slot] = NONE if k < 0 else wanted[k]
		_lights[slot].visible = _shown and k >= 0
		if k < 0:
			continue
		var cluster := clusters[k]
		var at: Vector3 = cluster["at"]
		var rise := clampf(float(cluster["top"]) * RISE_SHARE, RISE_M.x, RISE_M.y)
		_lights[slot].position = at + Vector3(0.0, rise, 0.0)
		_energy[slot] = FireLook.light_energy(float(cluster["size"]))
	_pool_gate = -1.0


## Whether the clusters are pools rather than omni lights: Painted under an enclosed mood only
## (LightPoolField.is_active).
static func pools_wanted() -> bool:
	return FireVariants.painted and LightPoolField.shared().is_active()


## Lays the lit clusters as light pools at gate `gate` (none while pools are not wanted or not in
## a tree).
func _lay_pools(gate: float) -> void:
	_pool_gate = gate
	var records := {}
	if pools_wanted() and is_inside_tree() and gate > 0.0:
		for slot in _lights.size():
			if _cells[slot] == NONE:
				continue
			records[POOL_PREFIX + str(slot)] = {
				"position": _lights[slot].global_position,
				"radius": POOL_RADIUS_M,
				"color": FireLook.LIGHT_COLOR,
				"strength": _energy[slot] / FireLook.LIGHT_ENERGY * gate,
				"kind": "fire",
			}
	LightPoolField.shared().set_lights(POOL_PREFIX, records)


func _exit_tree() -> void:
	LightPoolField.shared().set_lights(POOL_PREFIX, {})
	_pool_gate = -1.0


## Lights in use (over a cluster), shown or not.
func count() -> int:
	return _cells.size() - _cells.count(NONE)


## The lights, for probes and tests.
func lights() -> Array[OmniLight3D]:
	return _lights


func _process(delta: float) -> void:
	_clock += delta
	var gate := FireLook.light_gate(FoliageLight.last_sun)
	var pooled := pools_wanted()
	var stepped := snappedf(gate, POOL_GATE_STEP) if pooled else 0.0
	if stepped != _pool_gate:
		_lay_pools(stepped)
	var shown := gate > 0.0 and not pooled
	if shown != _shown:
		_shown = shown
		for slot in _lights.size():
			_lights[slot].visible = shown and _cells[slot] != NONE
	if not shown:
		return
	for slot in _lights.size():
		if _cells[slot] != NONE:
			_lights[slot].light_energy = _energy[slot] * gate * FireLook.flicker(_clock, slot)
