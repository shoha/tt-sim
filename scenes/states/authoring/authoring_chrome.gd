class_name AuthoringChrome
extends RefCounted

## What the map tools' frame is made of, apart from the panes: the material of the drawer and
## rail (paper or glass), the actions in the pill and their words, and the keys the frame
## answers. AuthoringPanel builds the frame from these and AuthoringController answers its keys;
## they are here so the two hubs stay short and the words are in one place (docs/UI_SYSTEMS.md
## "Map building chrome").

## The rail is one column of seven tools, each a 48 px disc with its word under it and its key in a
## chip beside it (IconRail.discs; radius 24), in a parchment capsule that stands still beside
## the card (DrawerContainer.rail_detached). RAIL_GROUP_GAP is the extra step between its three
## runs (Land, Shape, Make). RAIL_RADIUS rounds the capsule only so far that the top and bottom key
## chips stay KeyChip.FLOOR or more inside its corners (a full capsule's curve cut them).
const RAIL_ITEM_SIZE := 48.0
const RAIL_GROUP_GAP := 10.0
const RAIL_RADIUS := 28
## The pebbles over the board stand EDGE px in from the window's edge: the map's name top left,
## the actions top right. The rail and the card start below the name pebble.
const EDGE := 16.0
const RAIL_TOP := EDGE + Pebble.HEIGHT + EDGE
## The soft word after the map's name in its pebble ("Building" would read as the Build tool).
const NAME_MODE_WORD := "editing"
## The Save pebble's words, and the dot between them while there is anything to save.
const SAVE_WORD := "Save"
const UNSAVED_JOIN := "  ·  "

## Keys that other things already own, which a rail tool's letter must never be (a test checks the
## seven descriptors' shortcuts against it): WASD, C (camera reset), M, G, R, Q, E, V and O are the
## camera, the measure tool and the brush's own keys (docs/UI_SYSTEMS.md "Map building chrome" has
## the final list: B Biome, P Place, T Terrain, K Paint, H Water, U Build, F Fire). T is the token
## roster's too, but the roster is the play state's drawer and is not up while building.
const TAKEN_LETTERS: Array[Key] = [
	KEY_W, KEY_A, KEY_S, KEY_D, KEY_C, KEY_M, KEY_G, KEY_R, KEY_Q, KEY_E, KEY_V, KEY_O
]

## The card's opacity while a brush is down on the board (it steps back, the stroke shows).
const STROKE_DIM := 0.3

## The word under Save while there is anything to save (with the dot): the cue says it in text.
const UNSAVED_WORD := "Unsaved"

const ACTION_UNDO := &"undo"
const ACTION_REDO := &"redo"
const ACTION_SAVE := &"save_map"
const ACTION_LEAVE := &"leave_authoring"
const ACTION_TOKENS := &"tokens"
const ACTION_TEMPLATES := &"templates"
const ACTION_REMIX := &"remix_seed"
const ACTION_EXPORT := &"export_map"
const ACTION_ATMOSPHERE := &"atmosphere"
const ACTION_CONTOURS := &"contours"
const ACTION_CUTAWAY := &"cutaway"
const ACTION_MEASURE := &"measure"
const ACTION_SETTINGS := &"settings"

## The actions top right (AuthoringActions), apart from the tools, one pebble each with its word;
## each one's tooltip says its key.
const ACTION_ITEMS: Array[Dictionary] = [
	{"id": ACTION_UNDO, "icon": "arrow-back-up", "word": "Undo", "tooltip": "Undo (Ctrl+Z)"},
	{"id": ACTION_REDO, "icon": "arrow-forward-up", "word": "Redo", "tooltip": "Redo (Ctrl+Y)"},
	{"id": ACTION_SAVE, "icon": "device-floppy", "word": "Save", "tooltip": "Save map (Ctrl+S)"},
	{
		"id": ACTION_LEAVE,
		"icon": "door-exit",
		# The word under the door, so it is not read as a share arrow.
		"word": "Leave",
		"tooltip": "Leave map building (Esc)"
	},
]
## Quiet bottom-right utility pebbles while building: Tokens, Remix Seed, Atmosphere, Contours,
## Cutaway, Measure (synced with M), and live Settings.
const UTILITY_ITEMS: Array[Dictionary] = [
	{
		"id": ACTION_TOKENS,
		"icon": "users",
		"word": "Tokens",
		"tooltip": "Stage encounter tokens: place, hide for ambush, edit HP, duplicate or remove",
	},
	{
		"id": ACTION_TEMPLATES,
		"icon": "sparkles",
		"word": "Templates",
		"tooltip": "Generate an encounter diorama or 5-room dungeon template (undoable)",
	},
	{
		"id": ACTION_REMIX,
		"icon": "rotate-clockwise",
		"word": "Remix",
		"tooltip": "Remix map seed: regenerate scatter while preserving sculpted and built layers",
	},
	{
		"id": ACTION_EXPORT,
		"icon": "download",
		"word": "Export",
		"tooltip": "Export Universal VTT (.dd2vtt), top-down battlemap PNG, or diorama postcard",
	},
	{
		"id": ACTION_ATMOSPHERE,
		"icon": "section-sky",
		"word": "Atmosphere",
		"tooltip": "Adjust season, time of day, weather, and sky",
	},
	{
		"id": ACTION_CONTOURS,
		"icon": "map",
		"word": "Contours",
		"tooltip": "Cycle live GPU elevation contours and slope overlay (authoring only)",
	},
	{
		"id": ACTION_CUTAWAY,
		"icon": "contrast",
		"word": "Cutaway",
		"tooltip": "Hide cave and overhang roofs without modifying terrain",
	},
	{
		"id": ACTION_MEASURE,
		"icon": "ruler-measure",
		"word": "Measure",
		"tooltip": "Measure distances (M). Tab changes the shape, right click ends it",
	},
	{
		"id": ACTION_SETTINGS,
		"icon": "settings",
		"word": "Settings",
		"tooltip": "Open Settings",
	},
]

## Place tiles' icons by words in the species key (the first match wins), so an oak, a birch and a
## pine are three pictures; a kind's icon (AuthoringPanel.PLACE_ICONS) is the fallback.
const PLACE_KEY_ICONS: Array[Dictionary] = [
	{"words": ["fern"], "icon": "fern"},
	{"words": ["stump"], "icon": "stump"},
	{"words": ["log", "deadfall"], "icon": "log"},
	{"words": ["sapling", "seedling", "sprout"], "icon": "plant"},
	{"words": ["bush", "shrub", "thicket", "bramble"], "icon": "bush"},
	{"words": ["pine", "spruce", "fir", "larch", "cedar", "hemlock"], "icon": "christmas-tree"},
	{"words": ["boulder"], "icon": "stone"},
	{"words": ["outcrop", "crag"], "icon": "mountain"},
	{"words": ["scree", "stones", "cobble"], "icon": "stepping-stones"},
	{"words": ["stone", "pebble"], "icon": "pebbles"},
	{"words": ["rock", "slab"], "icon": "rock"},
	{"words": ["birch", "aspen", "willow", "poplar", "maple", "alder"], "icon": "leaf"},
	{"words": ["cactus", "agave"], "icon": "cactus"},
]


## The icon of a Place tile for species `key` (e.g. "dwarf_pine"); `fallback` when no word fits.
static func place_icon(key: String, fallback: String) -> String:
	var lowered := key.to_lower()
	for entry in PLACE_KEY_ICONS:
		for word: String in entry["words"]:
			if lowered.contains(word):
				return String(entry["icon"])
	return fallback


## A wrapped caption line saying a pane's gestures (the pane's lead: two lines at most).
static func help_label(label_name: String, text: String) -> Label:
	var label := Label.new()
	label.name = label_name
	label.text = text
	label.theme_type_variation = &"Caption"
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size = Vector2(1, 0)
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return label


## The rest of a pane's help behind a "More" foldout, closed: the lead above it says enough to
## start.
static func more_foldout(foldout_name: String, text: String) -> Foldout:
	var foldout := Foldout.new()
	foldout.name = foldout_name
	foldout.title = "More"
	# A soft word on the card in the control words' weight, 700: 4.5:1 at 720 Auto where 600
	# reads 4.36.
	foldout.title_variation = &"CaptionStrong"
	foldout.add_child(help_label(foldout_name + "Text", text))
	return foldout


## The theme leaf the map tools wear: the glass leaf, whose surface is the pebble's parchment
## (#DBD0B3), one paper tone for the rail, the tool's card and the pebbles over the board.
static func surface_theme() -> Theme:
	return ThemeColors.glass_theme()


## The height the drawer's panel wants for the pane on show: what its margin needs (the name
## field, the pane's head, the stack) with the stack's share swapped for the pane's own height,
## because the pane scrolls inside the stack and the stack asks for none. 0 with no pane.
static func panel_height(margin: Control, stack: Control, pane: Control) -> float:
	if pane == null:
		return 0.0
	var rest := margin.get_combined_minimum_size().y - stack.get_combined_minimum_size().y
	return rest + pane.get_combined_minimum_size().y


## The tooltip of an Undo or Redo item: its verb, the edit it acts on and its key when it can act
## ("Undo Raise (Ctrl+Z)"), else that there is nothing to do ("Nothing to undo").
static func history_tip(verb: String, key: String, can_act: bool, label: String) -> String:
	if not can_act:
		return "Nothing to %s" % verb.to_lower()
	var what := "" if label == "" else " %s" % label
	return "%s%s (%s)" % [verb, what, key]


## The Save item's tooltip: whether there is anything to save, and its key.
static func save_tip(dirty: bool) -> String:
	if dirty:
		return "Save map: unsaved changes (Ctrl+S)"
	return "Save map: all changes saved (Ctrl+S)"


## True for a press of Ctrl+S (the Save item's key, as the biome designer's).
static func is_save_key(event: InputEvent) -> bool:
	if not event is InputEventKey:
		return false
	var key := event as InputEventKey
	return key.pressed and not key.echo and key.ctrl_pressed and key.keycode == KEY_S
