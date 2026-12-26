class_name CharacterCreatorRecipe
extends RefCounted

## Pure tabletop miniature recipe, simplified macro-slider mapper, and catalog facade
## for MPFB2 characters (format 2, engine "mpfb2").
##
## Coexists beside AvatarRecipe (format 1) inside TokenPlacement, TokenState,
## AvatarLibrary, and BoardToken.avatar_recipe. Archetype definitions and catalog
## tables live in utils/mpfb2/{character_archetypes,character_catalog_data}.gd and
## rigid prop metadata is scanned dynamically from assets/props/*/*.json via PropCatalog.

const FORMAT := 2
const ENGINE := "mpfb2"
const DEFAULT_ARCHETYPE := "paladin"
const DEFAULT_STANCE := "battlewait01"
const DEFAULT_BASE_STYLE := "none"
const DEFAULT_FACE_STYLE := CharacterCatalogData.DEFAULT_FACE_STYLE
const GARMENT_CATALOG_PATH := "res://addons/character_creator/garment_catalog.gd"
const PROP_CATALOG_PATH := "res://addons/character_creator/prop_catalog.gd"

## Sculpted miniature round plinth dimensions (meters). Wide enough to keep all stances'
## boots solidly inside the beveled rim on both the creator turntable and tabletop board.
const BASE_DIAMETER_M := 1.02
const BASE_HEIGHT_M := 0.060

## Immutable miniature proportions & stylized eye baseline.
## ALWAYS stamped last in resolve_morphs(); no slider or raw JSON can alter them.
const LOCKED_MINI_DEFAULTS: Dictionary = {
	"style_miniature": 1.0,
	"head_large": 0.72,
	"eyes_stylized": 1.0,
	"eye_size_large": 0.85,
}

## Seven concise archetype & body-type macro sliders (zero granular body-part sliders).
const SLIDER_DEFS: Array[Dictionary] = [
	{
		"id": "build",
		"label": "Build",
		"low_label": "Slender",
		"high_label": "Heavy",
		"min": -1.0,
		"max": 1.0,
		"default": 0.0,
		"step": 0.05,
		"focus": "body",
	},
	{
		"id": "stature",
		"label": "Stature",
		"low_label": "Short",
		"high_label": "Tall",
		"min": -1.0,
		"max": 1.0,
		"default": 0.0,
		"step": 0.05,
		"focus": "body",
	},
	{
		"id": "power",
		"label": "Power",
		"low_label": "Lithe",
		"high_label": "Heroic",
		"min": 0.0,
		"max": 1.0,
		"default": 0.25,
		"step": 0.05,
		"focus": "body",
	},
	{
		"id": "frame",
		"label": "Frame",
		"low_label": "Feminine",
		"high_label": "Masculine",
		"min": -1.0,
		"max": 1.0,
		"default": 0.0,
		"step": 0.05,
		"focus": "body",
	},
	{
		"id": "lineage",
		"label": "Lineage",
		"low_label": "Elven",
		"mid_label": "Human",
		"high_label": "Stout",
		"min": -1.0,
		"max": 1.0,
		"default": 0.0,
		"step": 0.05,
		"focus": "face",
	},
	{
		"id": "age",
		"label": "Age",
		"low_label": "Youthful",
		"high_label": "Seasoned",
		"min": -1.0,
		"max": 1.0,
		"default": 0.0,
		"step": 0.05,
		"focus": "face",
	},
	{
		"id": "demeanor",
		"label": "Demeanor",
		"low_label": "Fierce",
		"high_label": "Warm",
		"min": -1.0,
		"max": 1.0,
		"default": 0.0,
		"step": 0.05,
		"focus": "face",
	},
]

## Public facade constants delegated from split data modules (zero caller rewrites).
const ARCHETYPE_DEFS: Array[Dictionary] = CharacterArchetypes.ARCHETYPE_DEFS
const WARDROBE_SLOTS: Array[Dictionary] = CharacterCatalogData.WARDROBE_SLOTS
const PROSTHETIC_SLOT_IDS: PackedStringArray = CharacterCatalogData.PROSTHETIC_SLOT_IDS
const PROSTHETIC_MASK_PATHS: Dictionary = CharacterCatalogData.PROSTHETIC_MASK_PATHS
const PROP_SLOTS: Array[Dictionary] = CharacterCatalogData.PROP_SLOTS
const FACE_MARK_DEFS: Array[Dictionary] = CharacterCatalogData.FACE_MARK_DEFS
const FACE_STYLES: Array[Dictionary] = CharacterCatalogData.FACE_STYLES
const STANCE_DEFS: Array[Dictionary] = CharacterCatalogData.STANCE_DEFS
const BASE_STYLE_DEFS: Array[Dictionary] = CharacterCatalogData.BASE_STYLE_DEFS
const COLOR_SLOTS: Array[Dictionary] = CharacterCatalogData.COLOR_SLOTS
const MATERIAL_COLOR_ROLES: Dictionary = CharacterCatalogData.MATERIAL_COLOR_ROLES
const GARMENT_MATERIALS: Dictionary = CharacterCatalogData.GARMENT_MATERIALS

static var _garment_catalog_cache: RefCounted = null
static var _prop_catalog_cache: RefCounted = null


## Clears lazy catalog caches (used by tests scanning custom scratch directories).
static func clear_catalog_caches() -> void:
	_garment_catalog_cache = null
	_prop_catalog_cache = null


## True when `data` is an MPFB2 character creator recipe Dictionary.
static func is_mpfb2_recipe(data: Variant) -> bool:
	if not data is Dictionary:
		return false
	var d := data as Dictionary
	return String(d.get("engine", "")) == ENGINE


## Default MPFB2 character recipe (Paladin archetype).
static func default_recipe() -> Dictionary:
	return from_archetype(DEFAULT_ARCHETYPE)


## Builds a normalized MPFB2 recipe from one of the archetype templates.
## Falls back to DEFAULT_ARCHETYPE when `archetype_id` is unknown.
static func from_archetype(archetype_id: String) -> Dictionary:
	var arch := archetype_def(archetype_id)
	if arch.is_empty():
		arch = archetype_def(DEFAULT_ARCHETYPE)
	return normalized(
		{
			"format": FORMAT,
			"engine": ENGINE,
			"archetype": String(arch.get("id", DEFAULT_ARCHETYPE)),
			"sliders": (arch.get("sliders", {}) as Dictionary).duplicate(true),
			"garments": (arch.get("garments", {}) as Dictionary).duplicate(true),
			"props": (arch.get("props", {}) as Dictionary).duplicate(true),
			"face_style": String(arch.get("face_style", DEFAULT_FACE_STYLE)),
			"face_mark": String(arch.get("face_mark", "")),
			"colors": (arch.get("colors", {}) as Dictionary).duplicate(true),
			"garment_material_tints": {},
			"prop_material_tints": {},
			"stance": String(arch.get("stance", DEFAULT_STANCE)),
			"base_style": String(arch.get("base_style", DEFAULT_BASE_STYLE)),
		}
	)


## Returns a copy of the archetype definition for `archetype_id`, or empty if not found.
static func archetype_def(archetype_id: String) -> Dictionary:
	for entry in ARCHETYPE_DEFS:
		if String(entry.get("id", "")) == archetype_id:
			return entry.duplicate(true)
	return {}


## Returns a copy of the slider definition for `slider_id`, or empty if not found.
static func slider_def(slider_id: String) -> Dictionary:
	for entry in SLIDER_DEFS:
		if String(entry.get("id", "")) == slider_id:
			return entry.duplicate(true)
	return {}


## Returns a copy of the base style definition for `base_style_id`, or default if unknown.
static func base_style_def(base_style_id: String) -> Dictionary:
	for entry in BASE_STYLE_DEFS:
		if String(entry.get("id", "")) == base_style_id:
			return entry.duplicate(true)
	for entry in BASE_STYLE_DEFS:
		if String(entry.get("id", "")) == DEFAULT_BASE_STYLE:
			return entry.duplicate(true)
	return BASE_STYLE_DEFS[0].duplicate(true)


## Height of the sculpted round base plinth in meters (0.0 for "none").
static func base_height_m(base_style_id: String) -> float:
	return 0.0 if base_style_id == "none" else BASE_HEIGHT_M


## True when `stance_id` matches a supported tabletop stance or animation.
static func is_valid_stance(stance_id: String) -> bool:
	for entry in STANCE_DEFS:
		if String(entry.get("id", "")) == stance_id:
			return true
	return false


## True when `stance_id` is a static tabletop pose clip.
static func is_pose_stance(stance_id: String) -> bool:
	for entry in STANCE_DEFS:
		if String(entry.get("id", "")) == stance_id:
			return bool(entry.get("is_pose", false))
	return false


## Returns the 1-based shader atlas index (`face_state.w % 32`) for `face_mark_id`, or `0` if none.
static func face_mark_index(face_mark_id: String) -> int:
	var fid := face_mark_id.strip_edges()
	if fid.is_empty():
		return 0
	for entry in FACE_MARK_DEFS:
		if String(entry.get("id", "")) == fid:
			return int(entry.get("index", 0))
	return 0


## Returns a copy of the face mark definition for `face_mark_id`, or empty if not found.
static func face_mark_def(face_mark_id: String) -> Dictionary:
	var fid := face_mark_id.strip_edges()
	if fid.is_empty():
		return {}
	for entry in FACE_MARK_DEFS:
		if String(entry.get("id", "")) == fid:
			return entry.duplicate(true)
	return {}


## Canonical valid H4 face style ID (`"minimal_mini"`, `"graphic_cel"`, `"sculpted_iconic"`),
## defaulting missing or unknown values to `DEFAULT_FACE_STYLE` (`"minimal_mini"`).
static func normalize_face_style(face_style_id: String) -> String:
	var fid := face_style_id.strip_edges().to_lower()
	for entry in FACE_STYLES:
		if String(entry.get("id", "")) == fid:
			return fid
	return DEFAULT_FACE_STYLE


## Returns the 0-based `Texture2DArray` layer index (`0..2`) for `face_style_id` (default `0`).
static func face_style_index(face_style_id: String) -> int:
	var fid := normalize_face_style(face_style_id)
	for entry in FACE_STYLES:
		if String(entry.get("id", "")) == fid:
			return int(entry.get("layer", 0))
	return 0


## True when `prop_id` is two-handed (declared in its manifest or fallback table).
static func is_two_handed_prop(prop_id: String, prop_catalog: RefCounted = null) -> bool:
	var pid := prop_id.strip_edges()
	if pid.is_empty():
		return false
	var cat := prop_catalog if prop_catalog != null else _get_prop_catalog()
	if cat != null and bool(cat.call("has_prop", pid)):
		var manifest: Dictionary = cat.call("get_prop", pid)
		return bool(manifest.get("two_handed", false))
	return CharacterCatalogData.TWO_HANDED_PROP_IDS.has(pid)


## Resolves active headgear `hair_mode` (`"keep"`, `"tuck"`, `"hood_front"`, or `"hide"`).
static func resolve_hair_mode(
	recipe: Dictionary, prop_catalog: RefCounted = null, garment_catalog: RefCounted = null
) -> String:
	var head_ids: PackedStringArray = []
	var props: Variant = recipe.get("props", {})
	if props is Dictionary:
		for slot_k in ["head", "head_feature"]:
			var pid := String((props as Dictionary).get(slot_k, "")).strip_edges()
			if not pid.is_empty():
				head_ids.append(pid)
	var garments: Variant = recipe.get("garments", {})
	if garments is Dictionary:
		for slot_g in ["head", "outer"]:
			var gid := String((garments as Dictionary).get(slot_g, "")).strip_edges()
			if not gid.is_empty():
				head_ids.append(gid)

	var pcat := prop_catalog if prop_catalog != null else _get_prop_catalog()
	var gcat := garment_catalog if garment_catalog != null else _get_garment_catalog()
	var mode := "keep"
	for hid in head_ids:
		var item_mode := ""
		if pcat != null and bool(pcat.call("has_prop", hid)):
			var manifest: Dictionary = pcat.call("get_prop", hid)
			item_mode = String(manifest.get("hair_mode", "keep")).strip_edges().to_lower()
		elif gcat != null and bool(gcat.call("has_garment", hid)):
			var gmanifest: Dictionary = gcat.call("get_garment", hid)
			item_mode = String(gmanifest.get("hair_mode", "keep")).strip_edges().to_lower()
		elif CharacterCatalogData.HEADGEAR_HAIR_MODES.has(hid):
			item_mode = String(CharacterCatalogData.HEADGEAR_HAIR_MODES[hid])
		if item_mode == "hide":
			return "hide"
		if item_mode == "hood_front":
			mode = "hood_front"
		elif item_mode == "tuck" and mode == "keep":
			mode = "tuck"
	return mode


## True when `hair_id` declares `tall_crown: true` in its manifest or fallback list.
static func is_tall_crown_hair(hair_id: String, garment_catalog: RefCounted = null) -> bool:
	var hid := hair_id.strip_edges()
	if hid.is_empty():
		return false
	var gcat := garment_catalog if garment_catalog != null else _get_garment_catalog()
	if gcat != null and bool(gcat.call("has_garment", hid)):
		return bool(gcat.call("is_tall_crown", hid))
	return CharacterCatalogData.TALL_CROWN_HAIR_IDS.has(hid)


## True when `garment_id` is a flowing garment (manifest `flowing: true` or fallback list).
static func is_flowing_garment(garment_id: String, garment_catalog: RefCounted = null) -> bool:
	var gid := garment_id.strip_edges()
	if gid.is_empty():
		return false
	var gcat := garment_catalog if garment_catalog != null else _get_garment_catalog()
	if gcat != null and bool(gcat.call("has_garment", gid)):
		if bool(gcat.call("is_flowing", gid)):
			return true
	return CharacterCatalogData.FLOWING_GARMENT_IDS.has(gid)


## True when `item_id` exists in the lazy `GarmentCatalog` (or legacy `WARDROBE_SLOTS`).
static func is_skinned_garment(item_id: String, garment_catalog: RefCounted = null) -> bool:
	var gid := item_id.strip_edges()
	if gid.is_empty():
		return false
	var gcat := garment_catalog if garment_catalog != null else _get_garment_catalog()
	if gcat != null and bool(gcat.call("has_garment", gid)):
		return true
	return GARMENT_MATERIALS.has(gid)


## True when `slot_id` is one of the 4 skinned single-sided L/R prosthetic garment slots.
static func is_prosthetic_slot(slot_id: String) -> bool:
	return PROSTHETIC_SLOT_IDS.has(slot_id.strip_edges().to_lower())


## Shared 512x512 L8 UV0 cutout mask path for prosthetic `slot_id`, or `""` if not prosthetic.
static func prosthetic_mask_path_for_slot(slot_id: String) -> String:
	return String(PROSTHETIC_MASK_PATHS.get(slot_id.strip_edges().to_lower(), ""))


## True when `recipe` equips a wheelchair in `props.mobility_chair`.
static func has_mobility_chair(recipe: Dictionary) -> bool:
	var props: Variant = recipe.get("props", {})
	if not (props is Dictionary):
		return false
	return not String((props as Dictionary).get("mobility_chair", "")).strip_edges().is_empty()


## True when `slot_id` is reserved for mobility, prosthetic, or medical assistive aids.
static func is_assistive_slot(slot_id: String) -> bool:
	var sid := slot_id.strip_edges().to_lower()
	return CharacterCatalogData.ASSISTIVE_SLOT_IDS.has(sid) or sid.begins_with("aid_")


## True when `prop_id` is a mobility, assistive, or medical aid (manifest `assistive_aid: true`,
## assistive slot, or explicit assistive ID prefix). Used by Ethical Randomizer policy.
static func is_assistive_prop(prop_id: String, prop_catalog: RefCounted = null) -> bool:
	var pid := prop_id.strip_edges()
	if pid.is_empty():
		return false
	var pcat := prop_catalog if prop_catalog != null else _get_prop_catalog()
	if pcat != null and bool(pcat.call("has_prop", pid)):
		var manifest: Dictionary = pcat.call("get_prop", pid)
		if bool(manifest.get("assistive_aid", false)):
			return true
		if is_assistive_slot(String(manifest.get("slot", ""))):
			return true
	var low := pid.to_lower()
	return (
		low.begins_with("aid_")
		or low.begins_with("blindfold")
		or low.begins_with("wheelchair")
		or low.begins_with("prosthetic_")
	)


## True when `garment_id` is an assistive or prosthetic garment (manifest `assistive_aid: true`
## or assistive slot). Used by Ethical Randomizer policy.
static func is_assistive_garment(garment_id: String, garment_catalog: RefCounted = null) -> bool:
	var gid := garment_id.strip_edges()
	if gid.is_empty():
		return false
	var gcat := garment_catalog if garment_catalog != null else _get_garment_catalog()
	if gcat != null and bool(gcat.call("has_garment", gid)):
		var manifest: Dictionary = gcat.call("get_garment", gid)
		if bool(manifest.get("assistive_aid", false)):
			return true
		if is_assistive_slot(String(manifest.get("slot", ""))):
			return true
	var low := gid.to_lower()
	return low.begins_with("aid_") or low.begins_with("prosthetic_")


## True when equipped headgear requires hiding `hair_id` completely (`"hide"`, or `"tuck"` on
## tall crowns). `"hood_front"` keeps the hair garment so `Mpfb2HoodHairClipper` preserves bangs.
static func should_hide_hair(
	recipe: Dictionary,
	hair_id: String = "",
	prop_catalog: RefCounted = null,
	garment_catalog: RefCounted = null
) -> bool:
	var hid := hair_id.strip_edges()
	if hid.is_empty():
		var garments: Variant = recipe.get("garments", {})
		if garments is Dictionary:
			hid = String((garments as Dictionary).get("hair", "")).strip_edges()
	if hid.is_empty():
		return false
	var mode := resolve_hair_mode(recipe, prop_catalog, garment_catalog)
	if mode == "hide":
		return true
	if mode == "tuck":
		return is_tall_crown_hair(hid, garment_catalog)
	return false


## Returns merged wardrobe slot definitions populated dynamically from `GarmentCatalog`
## (`assets/garments/*/*.json`), preserving canonical slot order and curated Wave 10 item order
## while automatically appending any newly added garments with zero central table edits.
static func wardrobe_slots_with_items(garment_catalog: RefCounted = null) -> Array[Dictionary]:
	var gcat := garment_catalog if garment_catalog != null else _get_garment_catalog()
	var out: Array[Dictionary] = []
	var seen_slots: Dictionary = {}

	for slot_def in WARDROBE_SLOTS:
		var sid := String(slot_def["id"])
		seen_slots[sid] = true
		var entry := {
			"id": sid,
			"label": String(slot_def.get("label", sid.capitalize())),
			"optional": bool(slot_def.get("optional", true)),
			"assistive_aid": bool(slot_def.get("assistive_aid", is_assistive_slot(sid))),
			"items": _merge_wardrobe_slot_items(sid, slot_def.get("items", []) as Array, gcat),
		}
		out.append(entry)

	if gcat != null:
		var extra_slots: PackedStringArray = gcat.call("get_slots")
		for sid in extra_slots:
			if seen_slots.has(sid):
				continue
			seen_slots[sid] = true
			(
				out
				. append(
					{
						"id": sid,
						"label": sid.replace("_", " ").capitalize(),
						"optional": true,
						"assistive_aid": is_assistive_slot(sid),
						"items": _merge_wardrobe_slot_items(sid, [], gcat),
					}
				)
			)
	return out


static func _merge_wardrobe_slot_items(
	slot_id: String, static_items: Array, gcat: RefCounted
) -> Array[Dictionary]:
	var items: Array[Dictionary] = []
	var manifest_by_id: Dictionary = {}
	var manifest_order: Array[String] = []
	if gcat != null:
		var raw_list: Array = gcat.call("get_garments_for_slot", slot_id)
		for g_v in raw_list:
			var gm := g_v as Dictionary
			var gid := String(gm.get("id", ""))
			if not gid.is_empty():
				manifest_by_id[gid] = gm
				manifest_order.append(gid)

	var seen: Dictionary = {}
	for s_v in static_items:
		var sitem := s_v as Dictionary
		var gid := String(sitem.get("id", ""))
		if gid.is_empty():
			continue
		seen[gid] = true
		if manifest_by_id.has(gid):
			var gm := manifest_by_id[gid] as Dictionary
			items.append(_wardrobe_item_from_manifest(gm, String(sitem.get("label", ""))))
		else:
			items.append(sitem.duplicate(true))

	for gid in manifest_order:
		if seen.has(gid):
			continue
		seen[gid] = true
		items.append(_wardrobe_item_from_manifest(manifest_by_id[gid] as Dictionary, ""))
	return items


static func _wardrobe_item_from_manifest(gm: Dictionary, label_override: String) -> Dictionary:
	var gid := String(gm.get("id", ""))
	var slot := String(gm.get("slot", ""))
	var label := (
		label_override if not label_override.is_empty() else String(gm.get("display_name", gid))
	)
	return {
		"id": gid,
		"label": label,
		"hair_mode": String(gm.get("hair_mode", "keep")),
		"tall_crown": bool(gm.get("tall_crown", false)),
		"flowing": bool(gm.get("flowing", false)),
		"proxy_silhouette": bool(gm.get("proxy_silhouette", false)),
		"assistive_aid": bool(gm.get("assistive_aid", false)) or is_assistive_slot(slot),
		"replaces_bones": (gm.get("replaces_bones", []) as Array).duplicate(),
		"aesthetic_tags": (gm.get("aesthetic_tags", []) as Array).duplicate(),
	}


## Returns merged prop slot definitions populated dynamically from `PropCatalog` (`assets/props/`).
static func prop_slots_with_items(prop_catalog: RefCounted = null) -> Array[Dictionary]:
	var cat := prop_catalog if prop_catalog != null else _get_prop_catalog()
	var out: Array[Dictionary] = []
	for slot_def in PROP_SLOTS:
		var entry := slot_def.duplicate(true)
		var sid := String(entry["id"])
		var items: Array[Dictionary] = []
		if cat != null:
			var props_for_slot: Array = cat.call("get_props_for_slot", sid)
			for p_v in props_for_slot:
				var pm := p_v as Dictionary
				(
					items
					. append(
						{
							"id": String(pm.get("id", "")),
							"label": String(pm.get("display_name", pm.get("id", ""))),
							"two_handed": bool(pm.get("two_handed", false)),
							"hair_mode": String(pm.get("hair_mode", "keep")),
							"assistive_aid":
							bool(pm.get("assistive_aid", false)) or is_assistive_slot(sid),
							"aesthetic_tags": (pm.get("aesthetic_tags", []) as Array).duplicate(),
						}
					)
				)
		entry["items"] = items
		out.append(entry)
	return out


## Normalizes `recipe` to the canonical format-2 / engine-"mpfb2" JSON shape.
## Preserves 100% backward compatibility for pre-Wave-10 recipes lacking `props`/`face_mark`/`wood`,
## strips unauthorized morph override fields, clamps all 7 sliders, and clears `weapon_offhand`
## whenever a two-handed `weapon_main` prop is equipped.
static func normalized(recipe: Dictionary, prop_catalog: RefCounted = null) -> Dictionary:
	var archetype := String(recipe.get("archetype", DEFAULT_ARCHETYPE)).strip_edges()
	if archetype_def(archetype).is_empty():
		archetype = DEFAULT_ARCHETYPE

	var raw_sliders: Dictionary = (
		recipe.get("sliders", {}) as Dictionary if recipe.get("sliders") is Dictionary else {}
	)
	var sliders: Dictionary = {}
	for def in SLIDER_DEFS:
		var sid := String(def.id)
		sliders[sid] = _clamp_slider(raw_sliders.get(sid, def.default), def)

	var garments := _normalize_slot_map(recipe.get("garments", {}), PackedStringArray())
	var props := _normalize_slot_map(
		recipe.get("props", {}), CharacterCatalogData.VALID_PROP_SLOT_IDS
	)
	# Legacy migration: promote ear-slot props (e.g. earrings_hoop) saved under face_accessory
	# into ear_accessory so glasses/masks + earrings/hearing aids combine simultaneously.
	var face_acc := String(props.get("face_accessory", ""))
	if not face_acc.is_empty():
		var promote_to_ear := CharacterCatalogData.LEGACY_FACE_TO_EAR_PROP_IDS.has(face_acc)
		if not promote_to_ear:
			var pcat := prop_catalog if prop_catalog != null else _get_prop_catalog()
			if pcat != null and bool(pcat.call("has_prop", face_acc)):
				var pm: Dictionary = pcat.call("get_prop", face_acc)
				promote_to_ear = String(pm.get("slot", "")) == "ear_accessory"
		if promote_to_ear:
			props.erase("face_accessory")
			if not props.has("ear_accessory"):
				props["ear_accessory"] = face_acc

	# Forearm crutch & hand mutual-exclusion rules:
	# - aid_crutch_r coexists with aid_crutch_l OR weapon_offhand, clearing right weapon_main.
	# - aid_crutch_l coexists with aid_crutch_r OR 1H weapon_main, clearing weapon_offhand & 2H main.
	if props.has("aid_crutch_r"):
		props.erase("weapon_main")
	if props.has("aid_crutch_l"):
		props.erase("weapon_offhand")
		var mw_l := String(props.get("weapon_main", ""))
		if not mw_l.is_empty() and is_two_handed_prop(mw_l, prop_catalog):
			props.erase("weapon_main")

	var main_weapon := String(props.get("weapon_main", ""))
	if not main_weapon.is_empty() and is_two_handed_prop(main_weapon, prop_catalog):
		props.erase("weapon_offhand")
	if props.has("head"):
		garments.erase("head")
	if props.has("face_accessory"):
		garments.erase("accessory")

	var face_style := normalize_face_style(String(recipe.get("face_style", DEFAULT_FACE_STYLE)))

	var face_mark := String(recipe.get("face_mark", "")).strip_edges()
	if face_mark_index(face_mark) <= 0:
		face_mark = ""

	var raw_colors: Dictionary = (
		recipe.get("colors", {}) as Dictionary if recipe.get("colors") is Dictionary else {}
	)
	var colors: Dictionary = {}
	for cdef in COLOR_SLOTS:
		var cid := String(cdef.id)
		var fallback := Color.html(String(cdef.default))
		colors[cid] = color_to_hex(parse_color(raw_colors.get(cid, null), fallback))

	var mat_tints := _normalize_material_tints(recipe.get("garment_material_tints", {}))
	var prop_tints := _normalize_material_tints(recipe.get("prop_material_tints", {}))

	var stance := String(recipe.get("stance", DEFAULT_STANCE)).strip_edges()
	if not is_valid_stance(stance):
		stance = DEFAULT_STANCE

	var base_style := String(recipe.get("base_style", DEFAULT_BASE_STYLE)).strip_edges()
	var valid_base := false
	for bdef in BASE_STYLE_DEFS:
		if String(bdef.id) == base_style:
			valid_base = true
			break
	if not valid_base:
		base_style = DEFAULT_BASE_STYLE

	return {
		"format": FORMAT,
		"engine": ENGINE,
		"archetype": archetype,
		"sliders": sliders,
		"garments": garments,
		"props": props,
		"face_style": face_style,
		"face_mark": face_mark,
		"colors": colors,
		"garment_material_tints": mat_tints,
		"prop_material_tints": prop_tints,
		"stance": stance,
		"base_style": base_style,
	}


## Maps the 7 macro sliders to clamped MPFB2 morph weights in [0.0, 1.0], then
## unconditionally applies LOCKED_MINI_DEFAULTS last so they can never be altered.
static func resolve_morphs(recipe: Dictionary) -> Dictionary:
	var raw_sliders: Dictionary = (
		recipe.get("sliders", {}) as Dictionary if recipe.get("sliders") is Dictionary else {}
	)
	var s := {}
	for def in SLIDER_DEFS:
		var sid := String(def.id)
		s[sid] = _clamp_slider(raw_sliders.get(sid, def.default), def)

	var morphs: Dictionary = {}
	var lineage := float(s["lineage"])
	var stout_t := maxf(lineage, 0.0)
	var elf_t := maxf(-lineage, 0.0)

	var build := float(s["build"])
	if build < 0.0:
		_add_morph(morphs, "weight_thin", absf(build) * 0.85)
	elif build > 0.0:
		_add_morph(morphs, "weight_heavy", build * 0.75)
		_add_morph(morphs, "waist_wide", build * 0.35)

	var stature := float(s["stature"])
	if stature < 0.0:
		_add_morph(morphs, "height_short", absf(stature) * 0.80 * (1.0 - 0.55 * stout_t))
	elif stature > 0.0:
		_add_morph(morphs, "height_tall", stature * 0.65)
		_add_morph(morphs, "legs_long", stature * 0.25)

	var power := float(s["power"])
	var shoulder_scale := 1.0 - 0.55 * stout_t
	if power > 0.0:
		_add_morph(morphs, "muscle", power * 0.80)
		_add_morph(morphs, "shoulders_wide", power * 0.38 * shoulder_scale)
		_add_morph(morphs, "style_heroic", power * 0.45 * (1.0 - 0.45 * stout_t))
		_add_morph(morphs, "hands_feet_large", power * 0.14 * (1.0 - 0.85 * stout_t))

	var frame := float(s["frame"])
	if frame < 0.0:
		var f := absf(frame)
		_add_morph(morphs, "gender_feminine", f * 0.90)
		_add_morph(morphs, "hips_wide", f * 0.30)
		_add_morph(morphs, "lips_full", f * 0.25)
	elif frame > 0.0:
		_add_morph(morphs, "gender_masculine", frame * 0.90)
		_add_morph(morphs, "shoulders_wide", frame * 0.20 * shoulder_scale)
		_add_morph(morphs, "jaw_stylized", frame * 0.30)
		_add_morph(morphs, "brow_heavy", frame * 0.25)

	if elf_t > 0.0:
		_add_morph(morphs, "ears_pointed_elf", elf_t * 0.95)
		_add_morph(morphs, "cheekbones_high", elf_t * 0.65)
		_add_morph(morphs, "chin_pointed", elf_t * 0.45)
		_add_morph(morphs, "eye_tilt_up", elf_t * 0.35)
		_add_morph(morphs, "brow_arched", elf_t * 0.35)
		_add_morph(morphs, "weight_thin", elf_t * 0.20 * (1.0 - maxf(build, 0.0)))
		_add_morph(morphs, "legs_long", elf_t * 0.10 * (1.0 - maxf(-stature, 0.0)))
	elif stout_t > 0.0:
		_add_morph(morphs, "style_stout_dwarf", stout_t * 0.90)
		_add_morph(morphs, "nose_wide", stout_t * 0.55)
		_add_morph(morphs, "brow_heavy", stout_t * 0.55)
		_add_morph(morphs, "chin_prominent", stout_t * 0.35)

	var age := float(s["age"])
	if age < 0.0:
		var young := absf(age)
		_add_morph(morphs, "age_younger", young * 0.75)
		_add_morph(morphs, "face_round", young * 0.30)
	elif age > 0.0:
		_add_morph(morphs, "age_older", age * 0.80)
		_add_morph(morphs, "face_gaunt", age * 0.25)

	var demeanor := float(s["demeanor"])
	if demeanor < 0.0:
		var fierce := absf(demeanor)
		_add_morph(morphs, "expr_scowl", fierce * 0.65)
		_add_morph(morphs, "brow_heavy", fierce * 0.25)
	elif demeanor > 0.0:
		_add_morph(morphs, "expr_smile", demeanor * 0.65)
		_add_morph(morphs, "brow_arched", demeanor * 0.30)

	for mid in morphs.keys():
		morphs[mid] = clampf(float(morphs[mid]), 0.0, 1.0)
	for locked_id in LOCKED_MINI_DEFAULTS.keys():
		morphs[String(locked_id)] = float(LOCKED_MINI_DEFAULTS[locked_id])
	return morphs


## Resolves semantic color slots into Color instances (including contrast-floored eyebrows).
static func resolve_colors(recipe: Dictionary) -> Dictionary:
	var norm := normalized(recipe)
	var raw: Dictionary = norm.colors
	var out: Dictionary = {}
	for cdef in COLOR_SLOTS:
		var cid := String(cdef.id)
		out[cid] = parse_color(raw.get(cid, null), Color.html(String(cdef.default)))
	out["eyebrows"] = ensure_brow_contrast(out["hair"] as Color, out["skin"] as Color)
	return out


## Enforces a readable luminance contrast floor between eyebrows and skin so pale hair on
## pale skin keeps legible gouache eyebrows while silver hair on deep skin keeps luminous brows.
static func ensure_brow_contrast(hair_color: Color, skin_color: Color) -> Color:
	var brow := hair_color.darkened(0.24)
	var skin_lum := skin_color.get_luminance()
	var brow_lum := brow.get_luminance()
	if absf(skin_lum - brow_lum) < 0.24 and skin_lum >= 0.16:
		var target_lum := maxf(skin_lum * 0.42, 0.08)
		var scale := target_lum / maxf(brow_lum, 0.05)
		brow = Color(
			clampf(brow.r * scale * 0.96, 0.05, 0.55),
			clampf(brow.g * scale * 0.90, 0.04, 0.48),
			clampf(brow.b * scale * 0.92, 0.05, 0.50),
			1.0
		)
	return brow


## Expands semantic colors + manifest `material_roles` + optional explicit `garment_material_tints`
## overrides into CharacterAssembler's {garment_id -> {material_name -> Color}} dictionary.
static func resolve_garment_material_tints(
	recipe: Dictionary, garment_catalog: RefCounted = null
) -> Dictionary:
	var norm := normalized(recipe)
	var palette := resolve_colors(norm)
	var garments: Dictionary = norm.garments
	var overrides: Dictionary = norm.garment_material_tints
	var gcat := garment_catalog if garment_catalog != null else _get_garment_catalog()
	var out: Dictionary = {}

	for slot in garments.keys():
		var gid := String(garments[slot])
		var manifest: Dictionary = (
			gcat.call("get_garment", gid)
			if (gcat != null and bool(gcat.call("has_garment", gid)))
			else {}
		)
		var mats: Array = manifest.get("tint_materials", [])
		if mats.is_empty():
			mats = GARMENT_MATERIALS.get(gid, [])
		var manifest_roles: Dictionary = manifest.get("material_roles", {})
		var sub: Dictionary = {}
		for mat_name_v in mats:
			var mat_name := String(mat_name_v)
			var role := String(manifest_roles.get(mat_name, MATERIAL_COLOR_ROLES.get(mat_name, "")))
			if not role.is_empty() and palette.has(role):
				sub[mat_name] = palette[role] as Color
		if overrides.has(gid) and overrides[gid] is Dictionary:
			var ov: Dictionary = overrides[gid]
			for mat_name_v in ov.keys():
				sub[String(mat_name_v)] = parse_color(ov[mat_name_v], Color.WHITE)
		if not sub.is_empty():
			out[gid] = sub
	return out


## Expands semantic colors + manifest `material_roles` + explicit `prop_material_tints`
## into {prop_id -> {material_name -> Color}} for Mpfb2PropAttacher.
static func resolve_prop_material_tints(
	recipe: Dictionary, prop_catalog: RefCounted = null
) -> Dictionary:
	var norm := normalized(recipe, prop_catalog)
	var palette := resolve_colors(norm)
	var props: Dictionary = norm.props
	var overrides: Dictionary = norm.prop_material_tints
	var cat := prop_catalog if prop_catalog != null else _get_prop_catalog()
	var out: Dictionary = {}

	for slot in props.keys():
		var pid := String(props[slot])
		var manifest: Dictionary = (
			cat.call("get_prop", pid) if (cat != null and bool(cat.call("has_prop", pid))) else {}
		)
		var mats: Array = manifest.get("tint_materials", [])
		var manifest_roles: Dictionary = manifest.get("material_roles", {})
		var sub: Dictionary = {}
		for mat_name_v in mats:
			var mat_name := String(mat_name_v)
			var role := String(manifest_roles.get(mat_name, MATERIAL_COLOR_ROLES.get(mat_name, "")))
			if not role.is_empty() and palette.has(role):
				sub[mat_name] = palette[role] as Color
		if overrides.has(pid) and overrides[pid] is Dictionary:
			var ov: Dictionary = overrides[pid]
			for mat_name_v in ov.keys():
				sub[String(mat_name_v)] = parse_color(ov[mat_name_v], Color.WHITE)
		if not sub.is_empty():
			out[pid] = sub
	return out


## Parses a hex string, Color, RGBA Array, or {r, g, b, a} Dictionary into a Color.
static func parse_color(value: Variant, fallback: Color) -> Color:
	if value is Color:
		return value as Color
	if value is String:
		var s := (value as String).strip_edges()
		if not s.is_empty() and Color.html_is_valid(s):
			return Color.html(s)
		return fallback
	if value is Array:
		var arr := value as Array
		if arr.size() >= 4:
			return Color(float(arr[0]), float(arr[1]), float(arr[2]), float(arr[3]))
		if arr.size() == 3:
			return Color(float(arr[0]), float(arr[1]), float(arr[2]), 1.0)
	if value is Dictionary:
		var d := value as Dictionary
		if d.has("r") and d.has("g") and d.has("b"):
			return Color(float(d["r"]), float(d["g"]), float(d["b"]), float(d.get("a", 1.0)))
	return fallback


## Formats a Color as a lowercase #rrggbb hex string.
static func color_to_hex(color: Color) -> String:
	return "#" + color.to_html(false).to_lower()


static func _get_garment_catalog() -> RefCounted:
	if _garment_catalog_cache != null:
		return _garment_catalog_cache
	if not ResourceLoader.exists(GARMENT_CATALOG_PATH):
		return null
	var script: Variant = load(GARMENT_CATALOG_PATH)
	if script == null:
		return null
	var inst: Variant = script.new()
	if inst is RefCounted:
		(inst as RefCounted).call("load_catalog")
		_garment_catalog_cache = inst as RefCounted
	return _garment_catalog_cache


static func _get_prop_catalog() -> RefCounted:
	if _prop_catalog_cache != null:
		return _prop_catalog_cache
	if not ResourceLoader.exists(PROP_CATALOG_PATH):
		return null
	var script: Variant = load(PROP_CATALOG_PATH)
	if script == null:
		return null
	var inst: Variant = script.new()
	if inst is RefCounted:
		(inst as RefCounted).call("load_catalog")
		_prop_catalog_cache = inst as RefCounted
	return _prop_catalog_cache


static func _normalize_slot_map(raw: Variant, allowed_slots: PackedStringArray) -> Dictionary:
	var out: Dictionary = {}
	if not (raw is Dictionary):
		return out
	var d := raw as Dictionary
	var slot_keys: Array = d.keys()
	slot_keys.sort()
	for slot_v in slot_keys:
		var slot := String(slot_v).strip_edges()
		var item_id := String(d[slot_v]).strip_edges()
		if slot.is_empty() or item_id.is_empty():
			continue
		if not allowed_slots.is_empty() and not allowed_slots.has(slot):
			continue
		out[slot] = item_id
	return out


static func _normalize_material_tints(raw: Variant) -> Dictionary:
	var out: Dictionary = {}
	if not (raw is Dictionary):
		return out
	var d := raw as Dictionary
	var ids: Array = d.keys()
	ids.sort()
	for id_v in ids:
		var sub_v: Variant = d[id_v]
		if not (sub_v is Dictionary):
			continue
		var sub_out: Dictionary = {}
		var mnames: Array = (sub_v as Dictionary).keys()
		mnames.sort()
		for mname_v in mnames:
			var mname := String(mname_v).strip_edges()
			if mname.is_empty():
				continue
			sub_out[mname] = color_to_hex(parse_color((sub_v as Dictionary)[mname_v], Color.WHITE))
		if not sub_out.is_empty():
			out[String(id_v)] = sub_out
	return out


static func _clamp_slider(value: Variant, def: Dictionary) -> float:
	var min_v := float(def.min)
	var max_v := float(def.max)
	var fallback := float(def.default)
	if not (value is float or value is int):
		return clampf(fallback, min_v, max_v)
	var v := float(value)
	if is_nan(v):
		return clampf(fallback, min_v, max_v)
	return clampf(v, min_v, max_v)


static func _add_morph(morphs: Dictionary, morph_id: String, delta: float) -> void:
	if delta <= 0.0:
		return
	morphs[morph_id] = float(morphs.get(morph_id, 0.0)) + delta
