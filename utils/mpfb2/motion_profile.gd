extends RefCounted

## Deterministic 7-macro-slider physical mass & motion parameterization for MPFB2 miniatures.
##
## Derived purely from CharacterCreatorRecipe's 7 sliders (`build`, `power`, `stature`,
## `lineage`, `age`, `frame`, `demeanor`) so every miniature inherits physical weight,
## spring resonance, landing compression, breathing cadence, and clip speed automatically.
## Loaded lazily by path (no `class_name`) so it never enters the startup boot graph.

const MASS_MIN := 0.55
const MASS_MAX := 1.85
const AGILITY_MIN := 0.72
const AGILITY_MAX := 1.25
const SPRING_HZ_LIGHT := 4.4
const SPRING_HZ_HEAVY := 2.4
const DAMPING_LIGHT := 0.80
const DAMPING_HEAVY := 0.58
const LANDING_DROP_MIN_M := 0.025
const LANDING_DROP_MAX_M := 0.085
const BREATH_HZ_LIGHT := 0.27
const BREATH_HZ_HEAVY := 0.18
const CADENCE_MIN := 0.80
const CADENCE_MAX := 1.18


## Computes a deterministic motion profile Dictionary from a normalized MPFB2 recipe or
## slider Dictionary (`{build, power, stature, lineage, age, frame, demeanor}`).
static func from_recipe(recipe_or_sliders: Dictionary) -> Dictionary:
	var sliders: Dictionary = recipe_or_sliders
	if recipe_or_sliders.has("sliders") and recipe_or_sliders["sliders"] is Dictionary:
		sliders = recipe_or_sliders["sliders"] as Dictionary

	var build := clampf(float(sliders.get("build", 0.0)), -1.0, 1.0)
	var stature := clampf(float(sliders.get("stature", 0.0)), -1.0, 1.0)
	var power := clampf(float(sliders.get("power", 0.25)), 0.0, 1.0)
	var frame := clampf(float(sliders.get("frame", 0.0)), -1.0, 1.0)
	var lineage := clampf(float(sliders.get("lineage", 0.0)), -1.0, 1.0)
	var age := clampf(float(sliders.get("age", 0.0)), -1.0, 1.0)
	var demeanor := clampf(float(sliders.get("demeanor", 0.0)), -1.0, 1.0)

	var mass_index := clampf(
		(
			1.0
			+ 0.35 * build
			+ 0.22 * power
			+ 0.25 * maxf(lineage, 0.0)
			- 0.18 * maxf(-lineage, 0.0)
			+ 0.10 * stature
			+ 0.05 * frame
		),
		MASS_MIN,
		MASS_MAX
	)
	var mass_t := clampf(inverse_lerp(MASS_MIN, MASS_MAX, mass_index), 0.0, 1.0)

	var agility := clampf(
		1.0 / sqrt(mass_index) - 0.08 * maxf(age, 0.0) + 0.06 * maxf(-age, 0.0),
		AGILITY_MIN,
		AGILITY_MAX
	)
	var spring_hz := lerpf(SPRING_HZ_LIGHT, SPRING_HZ_HEAVY, mass_t)
	var damping_zeta := lerpf(DAMPING_LIGHT, DAMPING_HEAVY, mass_t)
	var landing_drop_m := clampf(0.046 * mass_index, LANDING_DROP_MIN_M, LANDING_DROP_MAX_M)
	var breath_hz := lerpf(BREATH_HZ_LIGHT, BREATH_HZ_HEAVY, mass_t)
	var stature_t := clampf((stature + 1.0) * 0.5, 0.0, 1.0)
	var cadence_scale := clampf(agility * lerpf(1.06, 0.90, stature_t), CADENCE_MIN, CADENCE_MAX)
	var breath_depth_scale := lerpf(0.92, 1.08, clampf((demeanor + 1.0) * 0.5, 0.0, 1.0))
	var bulk := clampf(maxf(build, 0.0) * 0.55 + maxf(lineage, 0.0) * 0.55, 0.0, 1.0)
	var posture_adduct_scale := lerpf(1.0, 0.25, bulk)

	return {
		"mass_index": mass_index,
		"agility": agility,
		"spring_hz": spring_hz,
		"damping_zeta": damping_zeta,
		"landing_drop_m": landing_drop_m,
		"breath_hz": breath_hz,
		"cadence_scale": cadence_scale,
		"breath_depth_scale": breath_depth_scale,
		"posture_adduct_scale": posture_adduct_scale,
	}


## Neutral default motion profile when no sliders are provided.
static func default_profile() -> Dictionary:
	return from_recipe({})
