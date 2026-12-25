extends RefCounted

## Board Mood lighting/stage presets, curated swatch textures, and "Surprise me"
## generator for the MPFB2 Character Creator modal.
##
## Loaded lazily by path from mpfb2_character_creator.gd and its preview/panes helpers
## so neither addons/character_creator/ nor the creator UI enters the startup script graph.

const DEFAULT_MOOD := &"summer"

const MOOD_ORDER: Array[StringName] = [&"summer", &"dusk", &"tavern"]

## Board Mood definitions tuned to harmonize with tt-sim's Painted Look (Linear tonemap,
## OKLCH shade/lit contrast, figure_ambient override, and studio_softbox_sky reflections).
const MOODS: Dictionary = {
	&"summer":
	{
		"id": &"summer",
		"label": "Summer",
		"icon": "sun",
		"tooltip": "Sunlit summer meadow lighting",
		"bg_center": "#b6ccc2",
		"bg_edge": "#445c55",
		"sun_color": "#fff5dc",
		"sun_energy": 1.32,
		"sun_azimuth_deg": 35.0,
		"sun_elevation_deg": 44.0,
		"fill_color": "#b4d2f2",
		"fill_energy": 0.38,
		"fill_azimuth_deg": -125.0,
		"fill_elevation_deg": 20.0,
		"rim_color": "#ffeac4",
		"rim_energy": 0.44,
		"rim_azimuth_deg": -150.0,
		"rim_elevation_deg": 26.0,
		"ambient_color": "#89a3b2",
		"ambient_energy": 0.58,
		"plinth_top": "#6d8859",
		"plinth_rim": "#495748",
		"floor_shadow": "#1f2e28",
		"sky_zenith": "#406078",
		"sky_horizon": "#b6ccc2",
		"sky_ground": "#4b5c49",
		"key_box_color": "#fff4df",
		"key_box_energy": 4.8,
		"fill_box_color": "#b8d7ff",
		"fill_box_energy": 2.4,
		"rim_box_color": "#fff7e6",
		"rim_box_energy": 4.6,
		"shade_tint": Vector4(0.32, 0.36, 0.72, 0.48),
		"lit_tint": Vector4(1.06, 1.00, 0.84, 0.22),
		"shade_floor": 0.48,
	},
	&"dusk":
	{
		"id": &"dusk",
		"label": "Dusk",
		"icon": "sunset",
		"tooltip": "Golden-hour twilight over violet shadows",
		"bg_center": "#9a6c7a",
		"bg_edge": "#26203b",
		"sun_color": "#ffac64",
		"sun_energy": 1.38,
		"sun_azimuth_deg": 62.0,
		"sun_elevation_deg": 19.0,
		"fill_color": "#7c84cf",
		"fill_energy": 0.46,
		"fill_azimuth_deg": -110.0,
		"fill_elevation_deg": 24.0,
		"rim_color": "#ffd099",
		"rim_energy": 0.58,
		"rim_azimuth_deg": -145.0,
		"rim_elevation_deg": 18.0,
		"ambient_color": "#78679e",
		"ambient_energy": 0.54,
		"plinth_top": "#5b536e",
		"plinth_rim": "#342f47",
		"floor_shadow": "#18132b",
		"sky_zenith": "#252042",
		"sky_horizon": "#9b6b78",
		"sky_ground": "#2d283d",
		"key_box_color": "#ffba7a",
		"key_box_energy": 5.2,
		"fill_box_color": "#8b92e0",
		"fill_box_energy": 2.6,
		"rim_box_color": "#ffd9ad",
		"rim_box_energy": 5.2,
		"shade_tint": Vector4(0.34, 0.22, 0.62, 0.60),
		"lit_tint": Vector4(1.16, 0.84, 0.56, 0.28),
		"shade_floor": 0.45,
	},
	&"tavern":
	{
		"id": &"tavern",
		"label": "Tavern",
		"icon": "flame",
		"tooltip": "Warm candlelit hearth firelight",
		"bg_center": "#8a5638",
		"bg_edge": "#231918",
		"sun_color": "#ffbd72",
		"sun_energy": 1.30,
		"sun_azimuth_deg": 26.0,
		"sun_elevation_deg": 30.0,
		"fill_color": "#d67c3e",
		"fill_energy": 0.44,
		"fill_azimuth_deg": -95.0,
		"fill_elevation_deg": 12.0,
		"rim_color": "#7e94c2",
		"rim_energy": 0.42,
		"rim_azimuth_deg": -155.0,
		"rim_elevation_deg": 34.0,
		"ambient_color": "#875c42",
		"ambient_energy": 0.50,
		"plinth_top": "#6b4c36",
		"plinth_rim": "#3d291d",
		"floor_shadow": "#1a100c",
		"sky_zenith": "#241918",
		"sky_horizon": "#885436",
		"sky_ground": "#2b1d15",
		"key_box_color": "#ffc680",
		"key_box_energy": 5.0,
		"fill_box_color": "#e68f4c",
		"fill_box_energy": 2.5,
		"rim_box_color": "#94aad6",
		"rim_box_energy": 4.2,
		"shade_tint": Vector4(0.28, 0.20, 0.46, 0.54),
		"lit_tint": Vector4(1.18, 0.88, 0.52, 0.30),
		"shade_floor": 0.44,
	},
}

const SURPRISE_NAMES: Array[String] = [
	"Aldric",
	"Lyra",
	"Thrain",
	"Pip",
	"Rowan",
	"Vex",
	"Seraphina",
	"Bram",
	"Elara",
	"Kael",
	"Maren",
	"Orin",
	"Talia",
	"Garrick",
	"Nyx",
	"Cedric",
	"Freya",
	"Soren",
]

const SWATCH_PX := 26
const SWATCH_RADIUS := 6.0
const SWATCH_RIM_PX := 1.5

static var _swatch_cache: Dictionary = {}


## Mood configuration dictionary for `mood_id` (falls back to Summer).
static func mood_def(mood_id: StringName) -> Dictionary:
	if MOODS.has(mood_id):
		return MOODS[mood_id] as Dictionary
	return MOODS[DEFAULT_MOOD] as Dictionary


## Ambient override color (ambient_color * ambient_energy) for `mood_id`.
static func ambient_override_color(mood_id: StringName) -> Color:
	var m := mood_def(mood_id)
	var base := Color.html(String(m.ambient_color))
	var energy := float(m.ambient_energy)
	return Color(base.r * energy, base.g * energy, base.b * energy, 1.0)


## Matte gouache mood shade/lit override parameters for `mood_id`.
static func gouache_mood_params(mood_id: StringName) -> Dictionary:
	var m := mood_def(mood_id)
	return {
		"shade_tint": m.get("shade_tint", Vector4(0.32, 0.36, 0.72, 0.48)) as Vector4,
		"lit_tint": m.get("lit_tint", Vector4(1.06, 1.00, 0.84, 0.22)) as Vector4,
		"shade_floor": float(m.get("shade_floor", 0.48)),
	}


## Radial gradient backdrop texture matching `mood_id`.
static func backdrop_texture(mood_id: StringName) -> GradientTexture2D:
	var m := mood_def(mood_id)
	var center := Color.html(String(m.bg_center))
	var edge := Color.html(String(m.bg_edge))
	var grad := Gradient.new()
	grad.set_color(0, center)
	grad.set_color(1, edge)
	grad.add_point(0.48, center.lerp(edge, 0.45))
	var tex := GradientTexture2D.new()
	tex.gradient = grad
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.42)
	tex.fill_to = Vector2(1.18, 1.08)
	tex.width = 128
	tex.height = 128
	return tex


## Soft floor contact shadow radial texture for `mood_id`.
static func floor_shadow_texture(mood_id: StringName) -> GradientTexture2D:
	var m := mood_def(mood_id)
	var tint := Color.html(String(m.floor_shadow))
	var grad := Gradient.new()
	grad.set_color(0, Color(tint.r, tint.g, tint.b, 0.42))
	grad.set_color(1, Color(tint.r, tint.g, tint.b, 0.0))
	grad.add_point(0.55, Color(tint.r, tint.g, tint.b, 0.22))
	var tex := GradientTexture2D.new()
	tex.gradient = grad
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(1.0, 0.5)
	tex.width = 64
	tex.height = 64
	return tex


## Crisp rounded-square painted swatch ImageTexture cached by hex color.
static func swatch_texture(hex_color: String) -> ImageTexture:
	var key := hex_color.strip_edges().to_lower()
	if _swatch_cache.has(key):
		return _swatch_cache[key] as ImageTexture
	var fill := Color.html(key) if Color.html_is_valid(key) else Color.WHITE
	var rim := fill.darkened(0.36)
	var img := Image.create(SWATCH_PX, SWATCH_PX, false, Image.FORMAT_RGBA8)
	var half := float(SWATCH_PX) * 0.5
	var extent := half - 1.0
	var inner := extent - SWATCH_RADIUS
	for y in SWATCH_PX:
		for x in SWATCH_PX:
			var px := absf(float(x) + 0.5 - half) - inner
			var py := absf(float(y) + 0.5 - half) - inner
			var outside := Vector2(maxf(px, 0.0), maxf(py, 0.0)).length()
			var inside := minf(maxf(px, py), 0.0)
			var dist := outside + inside - SWATCH_RADIUS
			if dist > 0.75:
				img.set_pixel(x, y, Color(0.0, 0.0, 0.0, 0.0))
			elif dist > -SWATCH_RIM_PX:
				var alpha := clampf(0.75 - dist, 0.0, 1.0)
				var rim_mix := clampf((dist + SWATCH_RIM_PX) / SWATCH_RIM_PX, 0.0, 1.0)
				var c := fill.lerp(rim, rim_mix)
				img.set_pixel(x, y, Color(c.r, c.g, c.b, alpha))
			else:
				img.set_pixel(x, y, fill)
	var tex := ImageTexture.create_from_image(img)
	_swatch_cache[key] = tex
	return tex


## Builds a harmonious random MPFB2 miniature recipe starting from a random archetype
## with varied sliders, curated painterly colors (all 10 skin swatches), expanded wardrobe,
## props, and face marks while strictly enforcing the Ethical Randomizer Policy:
## NEVER auto-rolls mobility, assistive, or medical aids (any item declaring `assistive_aid: true`
## or occupying an assistive slot is always intentional player choice).
## Always returns CharacterCreatorRecipe.normalized() so locked defaults stay immutable.
static func surprise_recipe(
	rng: RandomNumberGenerator, prop_catalog: RefCounted = null, garment_catalog: RefCounted = null
) -> Dictionary:
	var arch_idx := rng.randi_range(0, CharacterCreatorRecipe.ARCHETYPE_DEFS.size() - 1)
	var arch: Dictionary = CharacterCreatorRecipe.ARCHETYPE_DEFS[arch_idx]
	var out := CharacterCreatorRecipe.from_archetype(String(arch.id))

	var sliders: Dictionary = (out.sliders as Dictionary).duplicate(true)
	for def in CharacterCreatorRecipe.SLIDER_DEFS:
		var sid := String(def.id)
		var lo := float(def.min)
		var hi := float(def.max)
		var step := float(def.step)
		var base_v := float(sliders.get(sid, def.default))
		var jitter := rng.randf_range(-0.45, 0.45)
		var stepped := snappedf(clampf(base_v + jitter, lo, hi), step)
		sliders[sid] = stepped
	out["sliders"] = sliders

	var colors: Dictionary = (out.colors as Dictionary).duplicate(true)
	for cdef in CharacterCreatorRecipe.COLOR_SLOTS:
		var cid := String(cdef.id)
		var swatches: Array = cdef.get("swatches", [])
		if not swatches.is_empty():
			colors[cid] = String(swatches[rng.randi_range(0, swatches.size() - 1)])

	var garments: Dictionary = (out.garments as Dictionary).duplicate(true)
	var props: Dictionary = (out.props as Dictionary).duplicate(true)
	# Ethical Randomizer Policy: strip any assistive items inherited from an archetype template.
	_strip_assistive_entries(garments, props, prop_catalog, garment_catalog)

	var wardrobe_by_slot := _non_assistive_wardrobe_ids_by_slot(garment_catalog)
	var prop_ids_by_slot := _non_assistive_prop_ids_by_slot(prop_catalog)

	# Vary hair across all non-assistive hairstyles (incl. coily/protective + occasional bald).
	var hair_ids: Array[String] = wardrobe_by_slot.get("hair", [])
	if not hair_ids.is_empty():
		if rng.randf() < 0.10:
			garments.erase("hair")
		else:
			garments["hair"] = hair_ids[rng.randi_range(0, hair_ids.size() - 1)]

	# Vary optional facial hair on masculine or stout frames.
	var beard_ids: Array[String] = wardrobe_by_slot.get("facial_hair", [])
	if not beard_ids.is_empty():
		if float(sliders.get("frame", 0.0)) > 0.15 and rng.randf() < 0.45:
			garments["facial_hair"] = beard_ids[rng.randi_range(0, beard_ids.size() - 1)]
		elif rng.randf() < 0.35:
			garments.erase("facial_hair")

	# Vary outer cloak/cape/coat and occasional headgear (never stacking garments.head + props.head).
	var outer_ids: Array[String] = wardrobe_by_slot.get("outer", [])
	if not outer_ids.is_empty() and rng.randf() < 0.35:
		garments["outer"] = outer_ids[rng.randi_range(0, outer_ids.size() - 1)]

	if rng.randf() < 0.40:
		garments.erase("head")
		props.erase("head")
		var head_g: Array[String] = wardrobe_by_slot.get("head", [])
		var head_p: Array[String] = prop_ids_by_slot.get("head", [])
		var roll := rng.randf()
		if roll < 0.25 and not head_g.is_empty():
			garments["head"] = head_g[rng.randi_range(0, head_g.size() - 1)]
		elif roll < 0.65 and not head_p.is_empty():
			props["head"] = head_p[rng.randi_range(0, head_p.size() - 1)]

	# Coherent non-assistive weapon + off-hand roll (respects two_handed off-hand clearing).
	var main_ids: Array[String] = prop_ids_by_slot.get("weapon_main", [])
	var off_ids: Array[String] = prop_ids_by_slot.get("weapon_offhand", [])
	if not main_ids.is_empty() and rng.randf() < 0.70:
		var chosen_main := main_ids[rng.randi_range(0, main_ids.size() - 1)]
		props["weapon_main"] = chosen_main
		if CharacterCreatorRecipe.is_two_handed_prop(chosen_main, prop_catalog):
			props.erase("weapon_offhand")
		elif not off_ids.is_empty() and rng.randf() < 0.55:
			props["weapon_offhand"] = off_ids[rng.randi_range(0, off_ids.size() - 1)]
		else:
			props.erase("weapon_offhand")

	# Occasional non-assistive back item, face accessory, ear jewelry, head feature, and face mark.
	var back_ids: Array[String] = prop_ids_by_slot.get("back_item", [])
	if not back_ids.is_empty() and rng.randf() < 0.40:
		props["back_item"] = back_ids[rng.randi_range(0, back_ids.size() - 1)]
	var face_acc_ids: Array[String] = prop_ids_by_slot.get("face_accessory", [])
	if not face_acc_ids.is_empty() and rng.randf() < 0.25:
		garments.erase("accessory")
		props["face_accessory"] = face_acc_ids[rng.randi_range(0, face_acc_ids.size() - 1)]
	var ear_acc_ids: Array[String] = prop_ids_by_slot.get("ear_accessory", [])
	if not ear_acc_ids.is_empty() and rng.randf() < 0.18:
		props["ear_accessory"] = ear_acc_ids[rng.randi_range(0, ear_acc_ids.size() - 1)]
	var feat_ids: Array[String] = prop_ids_by_slot.get("head_feature", [])
	if not feat_ids.is_empty() and rng.randf() < 0.18:
		props["head_feature"] = feat_ids[rng.randi_range(0, feat_ids.size() - 1)]

	var non_aid_marks: Array[Dictionary] = []
	for mdef in CharacterCreatorRecipe.FACE_MARK_DEFS:
		if not bool(mdef.get("assistive_aid", false)):
			non_aid_marks.append(mdef)
	if rng.randf() < 0.35 and not non_aid_marks.is_empty():
		var mdef: Dictionary = non_aid_marks[rng.randi_range(0, non_aid_marks.size() - 1)]
		out["face_mark"] = String(mdef["id"])
		var def_col := String(mdef.get("default_color", "")).strip_edges()
		if not def_col.is_empty():
			colors["face_mark"] = def_col
	else:
		out["face_mark"] = ""

	# Favor the locked tabletop default (minimal_mini) while sampling graphic_cel & sculpted_iconic.
	var style_roll := rng.randf()
	if style_roll < 0.55:
		out["face_style"] = "minimal_mini"
	elif style_roll < 0.85:
		out["face_style"] = "graphic_cel"
	else:
		out["face_style"] = "sculpted_iconic"

	_strip_assistive_entries(garments, props, prop_catalog, garment_catalog)
	out["colors"] = colors
	out["garments"] = garments
	out["props"] = props

	var stance_idx := rng.randi_range(0, CharacterCreatorRecipe.STANCE_DEFS.size() - 1)
	out["stance"] = String(CharacterCreatorRecipe.STANCE_DEFS[stance_idx].id)
	out["base_style"] = CharacterCreatorRecipe.DEFAULT_BASE_STYLE

	return CharacterCreatorRecipe.normalized(out, prop_catalog)


static func _strip_assistive_entries(
	garments: Dictionary, props: Dictionary, prop_catalog: RefCounted, garment_catalog: RefCounted
) -> void:
	for gslot_v in garments.keys():
		var gslot := String(gslot_v)
		var gid := String(garments[gslot_v])
		if (
			CharacterCreatorRecipe.is_assistive_slot(gslot)
			or CharacterCreatorRecipe.is_assistive_garment(gid, garment_catalog)
		):
			garments.erase(gslot_v)
	for pslot_v in props.keys():
		var pslot := String(pslot_v)
		var pid := String(props[pslot_v])
		if (
			CharacterCreatorRecipe.is_assistive_slot(pslot)
			or CharacterCreatorRecipe.is_assistive_prop(pid, prop_catalog)
		):
			props.erase(pslot_v)


static func _non_assistive_wardrobe_ids_by_slot(garment_catalog: RefCounted) -> Dictionary:
	var out: Dictionary = {}
	for sdef in CharacterCreatorRecipe.wardrobe_slots_with_items(garment_catalog):
		var sid := String(sdef["id"])
		if CharacterCreatorRecipe.is_assistive_slot(sid):
			continue
		var ids: Array[String] = []
		for item_v in sdef.get("items", []):
			var item := item_v as Dictionary
			var gid := String(item.get("id", ""))
			if (
				not gid.is_empty()
				and not bool(item.get("assistive_aid", false))
				and not CharacterCreatorRecipe.is_assistive_garment(gid, garment_catalog)
			):
				ids.append(gid)
		out[sid] = ids
	return out


static func _non_assistive_prop_ids_by_slot(prop_catalog: RefCounted) -> Dictionary:
	var out: Dictionary = {}
	for ps in CharacterCreatorRecipe.prop_slots_with_items(prop_catalog):
		var sid := String(ps["id"])
		if CharacterCreatorRecipe.is_assistive_slot(sid):
			continue
		var ids: Array[String] = []
		for item_v in ps.get("items", []):
			var item := item_v as Dictionary
			var pid := String(item.get("id", ""))
			if (
				not pid.is_empty()
				and not bool(item.get("assistive_aid", false))
				and not CharacterCreatorRecipe.is_assistive_prop(pid, prop_catalog)
			):
				ids.append(pid)
		out[sid] = ids
	return out


## Picks a warm tabletop character name for Surprise me / fresh characters.
static func pick_name(rng: RandomNumberGenerator) -> String:
	return SURPRISE_NAMES[rng.randi_range(0, SURPRISE_NAMES.size() - 1)]
