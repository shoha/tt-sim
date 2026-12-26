extends RefCounted

## Lazy-loaded builders for the Hair & Face, Clothing, and Gear panes of the
## MPFB2 Character Creator modal:
## - Hair & Face: Face Style pills, Hair (17) with Short/Long/Coily & Braids filter pills,
##   Facial Hair (5), Horns & Features (3), Face Accessories (10 + Visor), Ear & Hearing (3),
##   and Face Marks (16)
## - Clothing: SegmentPills sub-filter (All, Outfits, World & Folk, Armor, Cloaks & Boots) over
##   Torso, Bottoms, Armor, Shoulders, Wrists & Gloves, Cloaks & Coats, unified Headgear, Footwear
## - Gear: SegmentPills sub-filter (All, Melee, Ranged, Arcane, Sci-Fi, Mobility & Aids) over
##   Main Hand (16), Off-Hand (8, auto-disabled with badge on 2H weapons), Back & Packs (7),
##   Mobility Chair (3 animated wheelchairs), Body & Medical Gear, bilateral Forearm Crutches,
##   and single-sided L/R Arm & Leg Prosthetics
##
## Loaded lazily by path from mpfb2_character_creator.gd (+0 boot_graph scripts; 0 theme bypasses).

const TILE_COLUMNS := 3
const COMPACT_TILE_SIZE := Vector2(88, 34)

const HAIR_FILTERS := [
	[&"all", "All", "Show all hairstyles"],
	[&"short", "Short", "Show short crops, buzzcuts, bobs, and receding cuts"],
	[&"long", "Long", "Show long flowing, wavy, braids, ponytails, and buns"],
	[
		&"coily_braids",
		"Coily & Braids",
		"Show coily, protective, locs, cornrows, and braided styles"
	],
]

const HAIR_FILTER_TAGS: Dictionary = {
	"hair_short_crop": ["short"],
	"hair_shaved_buzz": ["short"],
	"hair_bob_pageboy": ["short"],
	"hair_side_swept": ["short"],
	"hair_mohawk": ["short"],
	"hair_receding": ["short"],
	"hair_long_flowing": ["long"],
	"hair_wavy_long": ["long"],
	"hair_ponytail": ["long"],
	"hair_top_bun": ["long"],
	"hair_braids_twin": ["long", "coily_braids"],
	"hair_curly_afro": ["coily_braids"],
	"hair_cornrows": ["short", "coily_braids"],
	"hair_locs_short": ["short", "coily_braids"],
	"hair_locs_long": ["long", "coily_braids"],
	"hair_box_braids": ["long", "coily_braids"],
	"hair_afro_puffs": ["coily_braids"],
}

const CLOTHING_SLOT_ORDER: Array[String] = [
	"torso",
	"legs",
	"armor",
	"shoulders",
	"hands",
	"outer",
	"head",
	"feet",
]

const CLOTHING_FILTERS := [
	[&"all", "All", "Show all clothing, armor, headgear, and footwear"],
	[&"outfits", "Outfits", "Show tunics, coats, bottoms, and everyday wear"],
	[&"world_folk", "World & Folk", "Show global cultural, modest, and folk outfits and headwear"],
	[&"armor", "Armor", "Show plate, mail, brigandine, helms, and gauntlets"],
	[&"cloaks_boots", "Cloaks & Boots", "Show cloaks, capes, hoods, scarves, and footwear"],
]

const GEAR_FILTERS := [
	[&"all", "All", "Show every weapon, off-hand, back item, and mobility aid"],
	[&"melee", "Melee", "Show swords, axes, polearms, daggers, and shields"],
	[&"ranged", "Ranged", "Show bows, carbines, and arrow quivers"],
	[&"arcane", "Arcane", "Show staves, wands, orbs, grimoires, and arcane packs"],
	[&"scifi", "Sci-Fi", "Show energy sabers and tactical pulse carbines"],
	[
		&"mobility_aids",
		"Mobility & Aids",
		"Show mobility chairs, walking canes, crutches, prosthetics, and medical body gear"
	],
]

const MOBILITY_CHAIR_LABELS: Dictionary = {
	"chair_wood_iron": "Wood & Iron Chair",
	"chair_clockwork_brass": "Clockwork Brass Chair",
	"chair_all_terrain": "All-Terrain Chair",
}

const RIGID_HEADGEAR_TAGS: Dictionary = {
	"helm_open_sallet": ["armor"],
	"helm_horned_viking": ["armor"],
	"hat_wide_brim": ["outfits", "cloaks_boots"],
	"hat_tricorn": ["outfits"],
	"hat_feathered_cap": ["outfits"],
	"crown_flower": ["outfits"],
}


## Builds Tab 3 (Hair & Face): Face Style SegmentPills (Minimalist, Graphic Cel, Iconic),
## Hair (17) with Short/Long/Coily & Braids filter pills, Facial Hair (5), Horns & Features (3),
## Face Accessories (10 rigid + Sci-Fi Visor), Ear & Hearing (3), and Face Marks (16).
static func build_hair_face_pane(
	on_face_style: Callable,
	on_garment: Callable,
	on_prop: Callable,
	on_face_accessory: Callable,
	on_face_mark: Callable,
) -> Dictionary:
	var pane := _pane_box("HairFacePane")
	pane.add_child(_title_row("Hair & Face"))
	pane.add_child(
		_caption("Pick a painted face style, hair, horns, eyewear, hearing aids, and marks.")
	)

	var style_field := VBoxContainer.new()
	style_field.name = "FaceStyleField"
	style_field.theme_type_variation = &"BoxContainerTight"
	style_field.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style_heading := Label.new()
	style_heading.name = "Label"
	style_heading.text = "Face Style"
	style_heading.theme_type_variation = &"BodyState"
	style_field.add_child(style_heading)

	var style_pills := SegmentPills.new()
	style_pills.name = "FaceStylePills"
	for sdef in CharacterCreatorRecipe.FACE_STYLES:
		style_pills.add_segment(
			StringName(String(sdef.id)), String(sdef.label), String(sdef.description)
		)
	style_pills.select(StringName(CharacterCreatorRecipe.DEFAULT_FACE_STYLE))
	style_pills.segment_selected.connect(
		func(id: StringName) -> void:
			AudioManager.play(&"tick")
			on_face_style.call(String(id))
	)
	style_field.add_child(style_pills)
	pane.add_child(style_field)

	pane.add_child(HSeparator.new())

	var garment_by_slot := _wardrobe_slots_by_id()
	var prop_by_slot := _prop_slots_by_id()
	var garment_rows: Dictionary = {}
	var prop_rows: Dictionary = {}
	var hair_filter_pills: SegmentPills = null

	for sid in ["hair", "facial_hair"]:
		if garment_by_slot.has(sid):
			var sdef: Dictionary = garment_by_slot[sid]
			var items: Array = sdef.get("items", []) as Array
			var built := _build_slot_section(
				pane,
				sid,
				String(sdef.label),
				items,
				func(id: String) -> void: on_garment.call(sid, id)
			)
			var tiles := built["tiles"] as TileRow
			garment_rows[sid] = tiles
			if sid == "hair":
				var field := built["field"] as VBoxContainer
				hair_filter_pills = _filter_pills("HairFilterPills", HAIR_FILTERS)
				field.add_child(hair_filter_pills)
				field.move_child(hair_filter_pills, 1)
				hair_filter_pills.segment_selected.connect(
					func(fid: StringName) -> void:
						AudioManager.play(&"tick")
						_apply_hair_filter(tiles, items, fid)
				)

	pane.add_child(HSeparator.new())

	if prop_by_slot.has("head_feature"):
		var hf_def: Dictionary = prop_by_slot["head_feature"]
		var built_hf := _build_slot_section(
			pane,
			"head_feature",
			"Horns & Features",
			hf_def.get("items", []) as Array,
			func(id: String) -> void: on_prop.call("head_feature", id)
		)
		prop_rows["head_feature"] = built_hf["tiles"]

	var face_items: Array[Dictionary] = []
	if prop_by_slot.has("face_accessory"):
		for item_v in (prop_by_slot["face_accessory"] as Dictionary).get("items", []):
			face_items.append(item_v as Dictionary)
	if garment_by_slot.has("accessory"):
		for item_v in (garment_by_slot["accessory"] as Dictionary).get("items", []):
			face_items.append(item_v as Dictionary)
	var built_face := _build_slot_section(
		pane,
		"face_accessory",
		"Face Accessories",
		face_items,
		func(id: String) -> void: on_face_accessory.call(id)
	)

	if prop_by_slot.has("ear_accessory"):
		var ear_items: Array = (
			(prop_by_slot["ear_accessory"] as Dictionary).get("items", []) as Array
		)
		if not ear_items.is_empty():
			var built_ear := _build_slot_section(
				pane,
				"ear_accessory",
				"Ear & Hearing",
				ear_items,
				func(id: String) -> void: on_prop.call("ear_accessory", id)
			)
			prop_rows["ear_accessory"] = built_ear["tiles"]

	pane.add_child(HSeparator.new())

	var mark_items: Array[Dictionary] = []
	for mdef in CharacterCreatorRecipe.FACE_MARK_DEFS:
		mark_items.append({"id": String(mdef.id), "label": String(mdef.label)})
	var built_marks := _build_slot_section(
		pane, "face_mark", "Face Marks", mark_items, func(id: String) -> void: on_face_mark.call(id)
	)

	return {
		"pane": pane,
		"face_style_pills": style_pills,
		"hair_filter_pills": hair_filter_pills,
		"garment_rows": garment_rows,
		"prop_rows": prop_rows,
		"face_accessory_tiles": built_face["tiles"],
		"face_mark_tiles": built_marks["tiles"],
	}


## Builds Tab 4 (Clothing): SegmentPills sub-filter + Torso, Bottoms, Armor, Shoulders,
## Wrists & Gloves, Cloaks & Coats, unified Headgear (skinned + rigid), and Footwear.
static func build_clothing_pane(on_garment: Callable, on_headgear: Callable) -> Dictionary:
	var pane := _pane_box("ClothingPane")
	pane.add_child(_title_row("Clothing"))

	var pills := _filter_pills("ClothingFilterPills", CLOTHING_FILTERS)
	pane.add_child(pills)

	var garment_by_slot := _wardrobe_slots_by_id()
	var prop_by_slot := _prop_slots_by_id()
	var rows: Dictionary = {}
	var headgear_tiles: TileRow = null
	var filter_entries: Array[Dictionary] = []

	for sid in CLOTHING_SLOT_ORDER:
		if sid == "head":
			var head_items: Array[Dictionary] = []
			if garment_by_slot.has("head"):
				for item_v in (garment_by_slot["head"] as Dictionary).get("items", []):
					head_items.append(item_v as Dictionary)
			if prop_by_slot.has("head"):
				for item_v in (prop_by_slot["head"] as Dictionary).get("items", []):
					var item := (item_v as Dictionary).duplicate(true)
					var pid := String(item.get("id", ""))
					if RIGID_HEADGEAR_TAGS.has(pid):
						item["aesthetic_tags"] = RIGID_HEADGEAR_TAGS[pid]
					head_items.append(item)
			var built_head := _build_slot_section(
				pane, "head", "Headgear", head_items, func(id: String) -> void: on_headgear.call(id)
			)
			headgear_tiles = built_head["tiles"] as TileRow
			(
				filter_entries
				. append(
					{
						"field": built_head["field"],
						"tiles": headgear_tiles,
						"items": head_items,
					}
				)
			)
			continue

		if not garment_by_slot.has(sid):
			continue
		var sdef: Dictionary = garment_by_slot[sid]
		var items: Array = sdef.get("items", []) as Array
		var built := _build_slot_section(
			pane, sid, String(sdef.label), items, func(id: String) -> void: on_garment.call(sid, id)
		)
		var tiles := built["tiles"] as TileRow
		rows[sid] = tiles
		(
			filter_entries
			. append(
				{
					"field": built["field"],
					"tiles": tiles,
					"items": items,
				}
			)
		)

	var apply_filter := func(filter_id: StringName) -> void:
		_apply_section_filter(filter_entries, filter_id, false)

	pills.segment_selected.connect(
		func(id: StringName) -> void:
			AudioManager.play(&"tick")
			apply_filter.call(id)
	)

	return {
		"pane": pane,
		"filter_pills": pills,
		"rows": rows,
		"headgear_tiles": headgear_tiles,
		"apply_filter": apply_filter,
	}


## Builds Tab 5 (Gear): SegmentPills sub-filter + Main Hand, Off-Hand (auto-disabled with badge
## when 2H weapon is equipped), Back & Packs, assistive props, and skinned L/R prosthetics.
static func build_gear_pane(on_prop: Callable, on_garment: Callable = Callable()) -> Dictionary:
	var pane := _pane_box("GearPane")
	pane.add_child(_title_row("Gear"))

	var pills := _filter_pills("GearFilterPills", GEAR_FILTERS)
	pane.add_child(pills)

	var prop_by_slot := _prop_slots_by_id()
	var garment_by_slot := _wardrobe_slots_by_id()
	var prop_rows: Dictionary = {}
	var garment_rows: Dictionary = {}
	var filter_entries: Array[Dictionary] = []
	var offhand_badge: Label = null
	var offhand_item_ids: Array[String] = []

	for spec in [
		["weapon_main", "Main Hand", false],
		["weapon_offhand", "Off-Hand", false],
		["back_item", "Back & Packs", false],
		["mobility_chair", "Mobility Chair", true],
		["aid_body", "Body & Medical Gear", true],
		["aid_crutch_r", "Right Crutch", true],
		["aid_crutch_l", "Left Crutch", true],
	]:
		var sid := String(spec[0])
		var title := String(spec[1])
		var hide_if_empty := bool(spec[2])
		var items: Array = (
			(prop_by_slot[sid] as Dictionary).get("items", []) as Array
			if prop_by_slot.has(sid)
			else []
		)
		if hide_if_empty and items.is_empty():
			continue
		var built := _build_slot_section(
			pane, sid, title, items, func(id: String) -> void: on_prop.call(sid, id), true
		)
		var tiles := built["tiles"] as TileRow
		var field := built["field"] as VBoxContainer
		prop_rows[sid] = tiles
		if sid == "weapon_offhand":
			offhand_badge = Label.new()
			offhand_badge.name = "OffHandTwoHandedBadge"
			offhand_badge.text = "Two-handed weapon equipped"
			offhand_badge.theme_type_variation = &"Caption"
			offhand_badge.visible = false
			field.add_child(offhand_badge)
			field.move_child(offhand_badge, 1)
			for item_v in items:
				offhand_item_ids.append(String((item_v as Dictionary).get("id", "")))
		(
			filter_entries
			. append(
				{
					"field": field,
					"tiles": tiles,
					"items": items,
				}
			)
		)

	if on_garment.is_valid():
		for pspec in [
			["prosthetic_arm_r", "Right Arm Prosthetic"],
			["prosthetic_arm_l", "Left Arm Prosthetic"],
			["prosthetic_leg_r", "Right Leg Prosthetic"],
			["prosthetic_leg_l", "Left Leg Prosthetic"],
		]:
			var psid := String(pspec[0])
			var ptitle := String(pspec[1])
			var pitems: Array = (
				(garment_by_slot[psid] as Dictionary).get("items", []) as Array
				if garment_by_slot.has(psid)
				else []
			)
			if pitems.is_empty():
				continue
			var pbuilt := _build_slot_section(
				pane, psid, ptitle, pitems, func(id: String) -> void: on_garment.call(psid, id)
			)
			var ptiles := pbuilt["tiles"] as TileRow
			garment_rows[psid] = ptiles
			(
				filter_entries
				. append(
					{
						"field": pbuilt["field"],
						"tiles": ptiles,
						"items": pitems,
					}
				)
			)

	var apply_filter := func(filter_id: StringName) -> void:
		_apply_section_filter(filter_entries, filter_id, true)

	pills.segment_selected.connect(
		func(id: StringName) -> void:
			AudioManager.play(&"tick")
			apply_filter.call(id)
	)

	return {
		"pane": pane,
		"filter_pills": pills,
		"prop_rows": prop_rows,
		"garment_rows": garment_rows,
		"offhand_badge": offhand_badge,
		"offhand_item_ids": offhand_item_ids,
		"apply_filter": apply_filter,
	}


## Syncs Off-Hand disabled state & badge label when `two_handed_locked` changes.
static func sync_offhand_lock(
	offhand_tiles: TileRow,
	offhand_badge: Label,
	offhand_item_ids: Array,
	two_handed_locked: bool,
) -> void:
	if offhand_badge != null:
		offhand_badge.visible = two_handed_locked
	if offhand_tiles == null:
		return
	offhand_tiles.set_tile_disabled(&"", two_handed_locked)
	for id_v in offhand_item_ids:
		var pid := String(id_v)
		offhand_tiles.set_tile_disabled(StringName(pid), two_handed_locked)
		if two_handed_locked:
			offhand_tiles.set_tile_tooltip(StringName(pid), "Two-handed weapon equipped")
		else:
			var label := _prop_label(pid)
			offhand_tiles.set_tile_tooltip(StringName(pid), label)


static func _build_slot_section(
	pane: VBoxContainer,
	slot_id: String,
	label: String,
	items: Array,
	on_pick: Callable,
	annotate_two_handed: bool = false,
) -> Dictionary:
	var field := VBoxContainer.new()
	field.name = slot_id.capitalize().replace(" ", "") + "Field"
	field.theme_type_variation = &"BoxContainerTight"
	field.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var heading := Label.new()
	heading.name = "Label"
	heading.text = label
	heading.theme_type_variation = &"BodyState"
	field.add_child(heading)

	var tiles := TileRow.new()
	tiles.name = slot_id.capitalize().replace(" ", "") + "Tiles"
	tiles.columns = TILE_COLUMNS
	tiles.one_line_labels = true
	tiles.tile_min_size = COMPACT_TILE_SIZE
	tiles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tiles.add_tile(&"", "None", "", "No %s" % label.to_lower())

	for item_v in items:
		var item := item_v as Dictionary
		var item_id := String(item.get("id", ""))
		var full_label := String(item.get("label", item_id))
		var item_label := (
			String(MOBILITY_CHAIR_LABELS.get(item_id, full_label))
			if slot_id == "mobility_chair"
			else full_label
		)
		var tip := full_label
		if annotate_two_handed and bool(item.get("two_handed", false)):
			tip = "%s (Two-Handed)" % full_label
		tiles.add_tile(StringName(item_id), item_label, "", tip)

	tiles.selection_changed.connect(func(id: StringName) -> void: on_pick.call(String(id)))
	field.add_child(tiles)
	pane.add_child(field)
	return {"field": field, "tiles": tiles}


static func _apply_section_filter(
	entries: Array[Dictionary], filter_id: StringName, is_gear: bool
) -> void:
	var key := String(filter_id)
	for entry in entries:
		var field := entry["field"] as Control
		var tiles := entry["tiles"] as TileRow
		var items: Array = entry["items"] as Array
		var matched := 0
		for item_v in items:
			var item := item_v as Dictionary
			var item_id := String(item.get("id", ""))
			var ok := key == "all" or _item_matches_filter(item, key, is_gear)
			tiles.set_tile_visible(StringName(item_id), ok)
			if ok:
				matched += 1
		tiles.set_tile_visible(&"", true)
		field.visible = (key == "all") or (matched > 0)


static func _apply_hair_filter(tiles: TileRow, items: Array, filter_id: StringName) -> void:
	var key := String(filter_id)
	for item_v in items:
		var item := item_v as Dictionary
		var item_id := String(item.get("id", ""))
		var ok := key == "all" or _hair_matches_filter(item, item_id, key)
		tiles.set_tile_visible(StringName(item_id), ok)
	tiles.set_tile_visible(&"", true)


static func _hair_matches_filter(item: Dictionary, item_id: String, filter_key: String) -> bool:
	var tags: Array = item.get("aesthetic_tags", []) as Array
	if tags.has(filter_key):
		return true
	if HAIR_FILTER_TAGS.has(item_id):
		return (HAIR_FILTER_TAGS[item_id] as Array).has(filter_key)
	return false


static func _item_matches_filter(item: Dictionary, filter_key: String, is_gear: bool) -> bool:
	var tags: Array = item.get("aesthetic_tags", []) as Array
	if tags.has(filter_key):
		return true
	if not is_gear:
		if filter_key == "world_folk":
			return tags.has("world") or tags.has("folk")
		return false
	match filter_key:
		"melee":
			return tags.has("shield") or tags.has("paladin") or tags.has("cleric")
		"ranged":
			return tags.has("archer") or tags.has("ranger")
		"arcane":
			return (
				tags.has("mage") or tags.has("alchemist") or tags.has("warlock") or tags.has("fey")
			)
		"mobility_aids":
			return (
				tags.has("mobility_aids")
				or tags.has("medical")
				or tags.has("aid_body")
				or bool(item.get("assistive_aid", false))
			)
		_:
			return false


static func _wardrobe_slots_by_id() -> Dictionary:
	var out: Dictionary = {}
	for sdef in CharacterCreatorRecipe.wardrobe_slots_with_items():
		out[String(sdef.id)] = sdef
	return out


static func _prop_slots_by_id() -> Dictionary:
	var out: Dictionary = {}
	for pdef in CharacterCreatorRecipe.prop_slots_with_items():
		out[String(pdef.id)] = pdef
	return out


static func _prop_label(prop_id: String) -> String:
	for pdef in CharacterCreatorRecipe.prop_slots_with_items():
		for item_v in pdef.get("items", []):
			var item := item_v as Dictionary
			if String(item.get("id", "")) == prop_id:
				return String(item.get("label", prop_id))
	return prop_id


static func _filter_pills(node_name: String, specs: Array) -> SegmentPills:
	var pills := SegmentPills.new()
	pills.name = node_name
	for spec in specs:
		pills.add_segment(spec[0] as StringName, String(spec[1]), String(spec[2]))
	pills.select(&"all")
	return pills


static func _pane_box(node_name: String) -> VBoxContainer:
	var pane := VBoxContainer.new()
	pane.name = node_name
	pane.theme_type_variation = &"BoxContainerSnug"
	pane.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return pane


static func _title_row(title: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.name = "TitleRow"
	row.theme_type_variation = &"BoxContainerSnug"
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var label := Label.new()
	label.name = "Title"
	label.text = title
	label.theme_type_variation = &"H3"
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(label)
	return row


static func _caption(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.theme_type_variation = &"Caption"
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return label
