class_name PainterTreeArchetypes
extends RefCounted
## Bounded Tree Archetype Pool for PainterTrees: quantizes (species, age_tier, openness_tier,
## variant) into at most 16 grown archetypes per tree species (and 12 per bush species) so
## mass_tex stays ~4-6 MB flat (FORMAT_RGBAF) whether a map holds 200 or 15,000 trees, while
## every instance retains its own deterministic yaw, lean, uniform scale, position, and OKLCH
## hue/value/moss tint in tree_tex and its MultiMesh transform.

## Tree quantization: 2 age tiers x 2 openness tiers x 4 variants = 16 archetypes per species.
const AGE_CENTERS: Array[float] = [0.36, 0.76]
const AGE_SPLIT := 0.55
const OPEN_CENTERS: Array[float] = [0.28, 0.72]
const OPEN_SPLIT := 0.50
const VARIANTS := 4
const MAX_ARCHETYPES_PER_SPECIES := 16

## Bush quantization: 2 radius tiers x 2 aspect tiers x 3 variants = 12 archetypes per bush species.
const BUSH_RADIUS_CENTERS: Array[float] = [0.65, 1.20]
const BUSH_RADIUS_SPLIT := 0.90
const BUSH_ASPECT_CENTERS: Array[float] = [0.55, 0.90]
const BUSH_ASPECT_SPLIT := 0.75
const BUSH_VARIANTS := 3

## Per-instance transform variation bounds (uniform scale keeps shader normals exact without edits).
const MAX_LEAN_RAD := 0.045
const SCALE_MIN := 0.78
const SCALE_MAX := 1.18
const BUSH_SCALE_MIN := 0.55
const BUSH_SCALE_MAX := 1.50

## Process-wide CPU cache of packed archetypes (arch_key -> packed Dictionary). Main-thread only;
## cleared by PainterStateReset.reset() between test scripts.
static var _cache: Dictionary = {}


## Clears the process-wide packed archetype cache (tests / PainterStateReset).
static func clear_cache() -> void:
	_cache.clear()


## Returns the cached packed dictionary for `arch_key`, or {} on miss.
static func cached(arch_key: String) -> Dictionary:
	return _cache.get(arch_key, {})


## Stores a packed archetype dictionary in the process-wide cache.
static func store(arch_key: String, packed: Dictionary) -> void:
	_cache[arch_key] = packed


## Number of archetypes currently in the process-wide cache (tests/diagnostics).
static func cache_size() -> int:
	return _cache.size()


## Quantizes a wanted row `w` into its shared archetype spec plus its unique per-instance Basis
## (yaw, lean, uniform scale):
##   {"key", "species", "bush", "cx", "box", "arch_seed", "basis", "scale"}.
static func spec_for(w: Dictionary) -> Dictionary:
	var species: String = w["species"]
	var row_seed: int = int(w["seed"])
	var yaw := _h01(row_seed, 101) * TAU
	if PainterTreeSpecies.is_bush(species):
		var box: Dictionary = w["box"]
		var r: Vector3 = box["r"]
		var rx := maxf(r.x, 0.12)
		var ry := maxf(r.y, 0.10)
		var aspect := ry / rx
		var size_tier := 0 if rx < BUSH_RADIUS_SPLIT else 1
		var aspect_tier := 0 if aspect < BUSH_ASPECT_SPLIT else 1
		var variant := absi(row_seed) % BUSH_VARIANTS
		var arch_rx := BUSH_RADIUS_CENTERS[size_tier]
		var arch_ry := maxf(arch_rx * BUSH_ASPECT_CENTERS[aspect_tier], 0.10)
		var arch_box := {
			"c": arch_ry * 0.92,
			"r": Vector3(arch_rx, arch_ry, arch_rx),
		}
		var scale := clampf(rx / arch_rx, BUSH_SCALE_MIN, BUSH_SCALE_MAX)
		var basis := Basis(Vector3.UP, yaw).scaled(Vector3(scale, scale, scale))
		var arch_key := "%s:b%d:%d:%d" % [species, size_tier, aspect_tier, variant]
		return {
			"key": arch_key,
			"species": species,
			"bush": true,
			"cx": {},
			"box": arch_box,
			"arch_seed": _arch_seed(species, size_tier, aspect_tier, variant),
			"basis": basis,
			"scale": scale,
		}

	var cx: Dictionary = w["cx"]
	var age := clampf(float(cx.get("age", 0.5)), 0.0, 1.0)
	var openness := clampf(float(cx.get("openness", 0.5)), 0.0, 1.0)
	var age_tier := 0 if age < AGE_SPLIT else 1
	var open_tier := 0 if openness < OPEN_SPLIT else 1
	var variant := absi(row_seed) % VARIANTS
	var arch_age := AGE_CENTERS[age_tier]
	var arch_open := OPEN_CENTERS[open_tier]
	var age_ratio := (
		PainterTreeGrowth.height_factor(age) / maxf(PainterTreeGrowth.height_factor(arch_age), 0.1)
	)
	var jitter := 0.93 + 0.14 * _h01(row_seed, 104)
	var scale := clampf(age_ratio * jitter, SCALE_MIN, SCALE_MAX)
	var lean_x := (_h01(row_seed, 102) - 0.5) * 2.0 * MAX_LEAN_RAD
	var lean_z := (_h01(row_seed, 103) - 0.5) * 2.0 * MAX_LEAN_RAD
	var basis := Basis.from_euler(Vector3(lean_x, yaw, lean_z)).scaled(Vector3(scale, scale, scale))
	var arch_key := "%s:%d:%d:%d" % [species, age_tier, open_tier, variant]
	return {
		"key": arch_key,
		"species": species,
		"bush": false,
		"cx": {"age": arch_age, "openness": arch_open},
		"box": {},
		"arch_seed": _arch_seed(species, age_tier, open_tier, variant),
		"basis": basis,
		"scale": scale,
	}


## Grows and packs one archetype spec on any thread (pure once species architecture is warmed).
static func grow_and_pack(spec: Dictionary) -> Dictionary:
	var species: String = spec["species"]
	var arch_seed: int = int(spec["arch_seed"])
	if bool(spec["bush"]):
		var d := PainterTreePack.pack_bush(
			PainterTreeBush.masses(spec["box"], arch_seed), arch_seed
		)
		d["bush"] = true
		return d
	var masses := PainterTreeGrowth.tree(
		PainterTreeSpecies.architecture(species),
		spec["cx"],
		arch_seed,
		PainterTreeSpecies.is_conifer(species)
	)
	return PainterTreePack.pack(masses, arch_seed, 3.0, PainterTreeSpecies.wide())


## Deterministic cross-platform seed for an archetype bucket.
static func _arch_seed(species: String, t0: int, t1: int, variant: int) -> int:
	var sh := 2166136261
	for i in species.length():
		sh = ((sh ^ species.unicode_at(i)) * 16777619) & 0x7fffffff
	var h: int = (
		(sh * 73856093)
		^ ((t0 + 1) * 19349663)
		^ ((t1 + 7) * 83492791)
		^ ((variant + 13) * 265443576)
	)
	return (absi(h) % 1000000007) + 1


## Pure deterministic integer hash in [0, 1] from row seed and salt.
static func _h01(row_seed: int, salt: int) -> float:
	var h: int = (row_seed * 374761393 + salt * 668265263) & 0x7fffffff
	h = ((h ^ (h >> 13)) * 1274126177) & 0x7fffffff
	return float(h % 10007) / 10006.0
